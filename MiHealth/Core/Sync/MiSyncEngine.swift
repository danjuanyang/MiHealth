import Foundation

/// 同步拉取选项，对应参考 `sync/engine.ts` 的 `PullSyncOptions`。
struct PullSyncOptions {
    /// 上次成功同步的 Unix 秒时间戳。
    var sinceSec: Int? = nil
    /// 已存最新心率样本的高水位（Unix 秒）。
    var lastHrDataSec: Int? = nil
    /// 已知的已清洗可穿戴型号 slug；增量同步时跳过 `get_source_list` 请求。
    var knownDeviceModel: String? = nil
    /// passToken 刷新轮换凭据后立即回调（在重试数据拉取之前）。
    var onCredentialsRefreshed: ((MiCredentials) async -> Void)? = nil
}

/// 自动刷新拉取结果，对应参考 `PullWithAutoRefreshResult`。
struct PullWithAutoRefreshResult {
    var batch: ParsedSyncBatch
    var credentials: MiCredentials
    var credentialsUpdated: Bool
}

/// 同步引擎聚合错误（critical 流失败时抛出，消息与参考 `Error.message` 对齐）。
struct MiSyncError: Error, LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// 14 路小米健康云同步引擎，逐行移植参考 `packages/core/src/sync/engine.ts`。
enum MiSyncEngine {
    static let incrementalOverlapSec = 6 * 3600
    static let lowFreqMinWindowSec = 2 * 86_400
    /// 小米 `start_time` 按整点裁剪且可能丢弃起始后 1–2 小时数据，用 3 小时重叠桥接。
    static let chunkBoundaryOverlapSec = 3 * 3600

    /// 结果聚合顺序（与参考 `Promise.all` 解构顺序一致）。
    private static let streamOrder: [String] = [
        "heart_rate", "single_heart_rate", "sleep", "watch_night_sleep",
        "watch_daytime_sleep", "resting_heart_rate", "resting_latest", "spo2",
        "stress", "single_stress", "steps", "calories", "sport_records", "device_model",
    ]

    private struct StreamOutcome: Sendable {
        let name: String
        let critical: Bool
        let errorMessage: String?
        let entries: [RawFitnessEntry]
        let sports: [RawSportRecord]
        let model: String?
    }

    // MARK: - 窗口辅助

    static func startOfLocalDaySec(nowSec: Int, timeZone: String) -> Int {
        let todayIso = TimeUtil.formatDateInTz(nowSec, timeZone: timeZone)
        // 以 15 分钟（900s）步进，支持 UTC+X:30 与 UTC+X:45 时区。
        var cursor = (nowSec / 900) * 900
        for _ in 0..<112 {
            let prev = cursor - 900
            if TimeUtil.formatDateInTz(prev, timeZone: timeZone) != todayIso {
                return cursor
            }
            cursor = prev
        }
        return cursor - 24 * 3600
    }

    private static func floorToWholeHour(_ sec: Int) -> Int {
        // 秒数均为正；JS Math.floor(sec/3600)*3600 等价。
        (sec / 3600) * 3600
    }

    // MARK: - 流执行包装

    /// `MiAuthError.expired` 向上抛（身份过期不应被当作普通流失败吞掉）。
    private static func isAuthExpired(_ error: Error) -> Bool {
        guard let auth = error as? MiAuthError else { return false }
        if case .expired = auth { return true }
        return false
    }

    private static func makeOutcome(
        name: String, critical: Bool, errorMessage: String? = nil,
        entries: [RawFitnessEntry] = [], sports: [RawSportRecord] = [], model: String? = nil
    ) -> StreamOutcome {
        StreamOutcome(
            name: name, critical: critical, errorMessage: errorMessage,
            entries: entries, sports: sports, model: model
        )
    }

    private static func runEntries(
        name: String,
        critical: Bool,
        _ operation: () async throws -> [RawFitnessEntry]
    ) async throws -> StreamOutcome {
        do {
            let value = try await operation()
            return makeOutcome(name: name, critical: critical, entries: value)
        } catch {
            if isAuthExpired(error) { throw error }
            return makeOutcome(name: name, critical: critical, errorMessage: errorMessage(error))
        }
    }

    private static func runSports(
        name: String,
        critical: Bool,
        _ operation: () async throws -> [RawSportRecord]
    ) async throws -> StreamOutcome {
        do {
            let value = try await operation()
            return makeOutcome(name: name, critical: critical, sports: value)
        } catch {
            if isAuthExpired(error) { throw error }
            return makeOutcome(name: name, critical: critical, errorMessage: errorMessage(error))
        }
    }

    private static func runModel(
        name: String,
        critical: Bool,
        _ operation: () async throws -> String?
    ) async throws -> StreamOutcome {
        do {
            let value = try await operation()
            return makeOutcome(name: name, critical: critical, model: value)
        } catch {
            if isAuthExpired(error) { throw error }
            return makeOutcome(name: name, critical: critical, errorMessage: errorMessage(error))
        }
    }

    private static func errorMessage(_ error: Error) -> String {
        if let syncError = error as? MiSyncError { return syncError.message }
        if let retryable = error as? MiRetryableError { return retryable.message }
        if let auth = error as? MiAuthError {
            switch auth {
            case .expired(let msg): return msg
            case .api(let code, let message): return "Mi API error (\(code)): \(message)"
            case .network(let msg): return msg
            case .cancelled: return "Cancelled"
            }
        }
        let nsError = error as NSError
        return (nsError.userInfo[NSLocalizedDescriptionKey] as? String) ?? error.localizedDescription
    }

    // MARK: - 批量拉取

    static func pullMiFitnessBatch(
        creds: MiCredentials,
        days: Int,
        timeZone: String,
        transport: MiHttpTransport,
        transportOptions: PullSyncOptions = .init()
    ) async throws -> ParsedSyncBatch {
        let options = transportOptions
        let client = MiDataClient(credentials: creds, transport: transport)
        let nowSec = Int(Date().timeIntervalSince1970)
        let fullStartSec = nowSec - days * 86_400

        let isIncremental: Bool
        if let since = options.sinceSec, since > 0, since < nowSec {
            isIncremental = true
        } else {
            isIncremental = false
        }

        let effectiveHrAnchor: Int?
        if isIncremental, let lastHr = options.lastHrDataSec, lastHr > 0, let since = options.sinceSec,
           lastHr < since {
            effectiveHrAnchor = lastHr
        } else {
            effectiveHrAnchor = options.sinceSec
        }

        let hrStartSec: Int
        if isIncremental {
            let anchor = effectiveHrAnchor ?? (options.sinceSec ?? nowSec)
            hrStartSec = max(fullStartSec, anchor - incrementalOverlapSec)
        } else {
            hrStartSec = fullStartSec
        }
        // 增量同步自带 6h 重叠；全量同步把起始时间按整点前推 3h，避免首日开头被裁剪。
        let hrQueryStartSec: Int = isIncremental
            ? hrStartSec
            : floorToWholeHour(hrStartSec - chunkBoundaryOverlapSec)

        let rawHourlyStartSec: Int
        if isIncremental {
            let localDayStart = startOfLocalDaySec(nowSec: nowSec, timeZone: timeZone)
            rawHourlyStartSec = max(fullStartSec, min(localDayStart, hrStartSec))
        } else {
            rawHourlyStartSec = fullStartSec
        }
        // 小时汇总对齐本地整点并前推 3h 查询，解析后丢弃早于 aligned 的桶。
        let alignedHourlyStartSec = TimeUtil.floorToLocalHourSec(rawHourlyStartSec, timeZone: timeZone)
        let hourlyQueryStartSec = alignedHourlyStartSec - chunkBoundaryOverlapSec

        let lowFreqStartSec: Int = isIncremental
            ? max(fullStartSec, min(hrStartSec, nowSec - lowFreqMinWindowSec))
            : fullStartSec

        let restingLatestLimit = isIncremental ? 7 : max(days + 5, 60)
        let knownModelOnIncremental: String? = {
            guard isIncremental, let known = options.knownDeviceModel, !known.isEmpty else { return nil }
            return known
        }()

        let outcomes: [StreamOutcome] = try await withThrowingTaskGroup(of: StreamOutcome.self) { group in
            group.addTask {
                try await MiSyncEngine.runEntries(name: "heart_rate", critical: true) {
                    try await client.fetchAllByTimeChunked(
                        "heart_rate", startSec: hrQueryStartSec, endSec: nowSec,
                        chunkSec: 86_400, concurrency: 4, overlapSec: MiSyncEngine.chunkBoundaryOverlapSec
                    )
                }
            }
            group.addTask {
                try await MiSyncEngine.runEntries(name: "single_heart_rate", critical: false) {
                    try await client.fetchAllByTime("single_heart_rate", startSec: hrQueryStartSec, endSec: nowSec)
                }
            }
            group.addTask {
                try await MiSyncEngine.runEntries(name: "sleep", critical: true) {
                    try await client.fetchAllByTime("sleep", startSec: lowFreqStartSec, endSec: nowSec)
                }
            }
            group.addTask {
                try await MiSyncEngine.runEntries(name: "watch_night_sleep", critical: true) {
                    try await client.fetchAllByTime("watch_night_sleep", startSec: lowFreqStartSec, endSec: nowSec)
                }
            }
            group.addTask {
                try await MiSyncEngine.runEntries(name: "watch_daytime_sleep", critical: false) {
                    try await client.fetchAllByTime("watch_daytime_sleep", startSec: lowFreqStartSec, endSec: nowSec)
                }
            }
            group.addTask {
                try await MiSyncEngine.runEntries(name: "resting_heart_rate", critical: false) {
                    try await client.fetchAllByTime("resting_heart_rate", startSec: lowFreqStartSec, endSec: nowSec)
                }
            }
            group.addTask {
                try await MiSyncEngine.runEntries(name: "resting_latest", critical: false) {
                    try await client.fetchLatest(["resting_heart_rate"], limit: restingLatestLimit)
                }
            }
            group.addTask {
                try await MiSyncEngine.runEntries(name: "spo2", critical: false) {
                    try await client.fetchAllByTimeChunked(
                        "spo2", startSec: hrQueryStartSec, endSec: nowSec,
                        chunkSec: 3 * 86_400, concurrency: 4, overlapSec: MiSyncEngine.chunkBoundaryOverlapSec
                    )
                }
            }
            group.addTask {
                try await MiSyncEngine.runEntries(name: "stress", critical: false) {
                    try await client.fetchAllByTimeChunked(
                        "stress", startSec: hrQueryStartSec, endSec: nowSec,
                        chunkSec: 3 * 86_400, concurrency: 4, overlapSec: MiSyncEngine.chunkBoundaryOverlapSec
                    )
                }
            }
            group.addTask {
                try await MiSyncEngine.runEntries(name: "single_stress", critical: false) {
                    try await client.fetchAllByTime("single_stress", startSec: hrQueryStartSec, endSec: nowSec)
                }
            }
            group.addTask {
                try await MiSyncEngine.runEntries(name: "steps", critical: true) {
                    try await client.fetchAllByTimeChunked(
                        "steps", startSec: hourlyQueryStartSec, endSec: nowSec,
                        chunkSec: 3 * 86_400, concurrency: 4, overlapSec: MiSyncEngine.chunkBoundaryOverlapSec
                    )
                }
            }
            group.addTask {
                try await MiSyncEngine.runEntries(name: "calories", critical: false) {
                    try await client.fetchAllByTimeChunked(
                        "calories", startSec: hourlyQueryStartSec, endSec: nowSec,
                        chunkSec: 3 * 86_400, concurrency: 4, overlapSec: MiSyncEngine.chunkBoundaryOverlapSec
                    )
                }
            }
            group.addTask {
                try await MiSyncEngine.runSports(name: "sport_records", critical: false) {
                    try await client.fetchSportRecords(lowFreqStartSec, nowSec)
                }
            }
            group.addTask {
                if let known = knownModelOnIncremental {
                    return MiSyncEngine.makeOutcome(name: "device_model", critical: false, model: known)
                }
                return try await MiSyncEngine.runModel(name: "device_model", critical: false) {
                    try await client.fetchWearableModel()
                }
            }

            var collected: [StreamOutcome] = []
            for try await outcome in group {
                collected.append(outcome)
            }
            let orderIndex: [String: Int] = Dictionary(
                uniqueKeysWithValues: streamOrder.enumerated().map { ($0.element, $0.offset) }
            )
            return collected.sorted { a, b in
                (orderIndex[a.name] ?? Int.max) < (orderIndex[b.name] ?? Int.max)
            }
        }

        let criticalFailures = outcomes.filter { $0.critical && $0.errorMessage != nil }
        if let first = criticalFailures.first {
            let names = criticalFailures.map { $0.name }.joined(separator: ", ")
            let firstMessage = first.errorMessage ?? "unknown error"
            throw MiSyncError(message: "Mi Fitness sync failed on \(names): \(firstMessage)")
        }

        let failedStreams: [FailedStream] = outcomes.compactMap { outcome in
            guard !outcome.critical, let message = outcome.errorMessage,
                  outcome.name != "device_model" else {
                return nil
            }
            return FailedStream(name: outcome.name, error: message)
        }

        var byName: [String: StreamOutcome] = [:]
        for outcome in outcomes { byName[outcome.name] = outcome }
        func entries(_ name: String) -> [RawFitnessEntry] {
            byName[name]?.entries ?? []
        }

        let hrAll = entries("heart_rate") + entries("single_heart_rate")
        let restingAll = entries("resting_heart_rate") + entries("resting_latest")
        let sleepAll = entries("sleep") + entries("watch_night_sleep") + entries("watch_daytime_sleep")
        let stressAll = entries("stress") + entries("single_stress")

        return ParsedSyncBatch(
            heartRate: MiParsers.parseHeartRateSamples(hrAll),
            restingHr: MiParsers.parseRestingHeartRateSamples(restingAll, timeZone: timeZone),
            sleep: MiParsers.parseSleepSessions(sleepAll),
            spo2: MiParsers.parseSpO2Samples(entries("spo2")),
            steps: MiParsers.parseStepsRecords(entries("steps"), timeZone: timeZone)
                .filter { $0.timestamp >= alignedHourlyStartSec },
            calories: MiParsers.parseCaloriesRecords(entries("calories"), timeZone: timeZone)
                .filter { $0.timestamp >= alignedHourlyStartSec },
            workouts: MiParsers.parseSportRecords(byName["sport_records"]?.sports ?? []),
            stress: MiParsers.parseStressSamples(stressAll),
            deviceModel: byName["device_model"]?.model,
            failedStreams: failedStreams
        )
    }

    // MARK: - 自动刷新 + 区域探测

    /// 拉取小米健康云指标，支持 passToken 自动刷新与零记录时的区域 shard 自动发现。
    static func pullMiFitnessWithAutoRefresh(
        creds: MiCredentials,
        days: Int,
        timeZone: String,
        transport: MiHttpTransport,
        options: PullSyncOptions = .init()
    ) async throws -> PullWithAutoRefreshResult {
        var activeCreds = creds
        var credentialsUpdated = false
        var batch: ParsedSyncBatch

        do {
            batch = try await pullMiFitnessBatch(
                creds: activeCreds, days: days, timeZone: timeZone, transport: transport,
                transportOptions: options
            )
        } catch {
            if isAuthExpired(error), !activeCreds.passToken.isEmpty {
                let refreshed = try await PassportAuth.refreshSession(activeCreds, transport: transport)
                // 令牌刷新时保留已识别的区域 shard，避免探测全部 6 个全局 host。
                let region: String
                if !activeCreds.region.isEmpty {
                    region = activeCreds.region
                } else {
                    region = try await PassportAuth.discoverRegion(refreshed, transport: transport)
                }
                var next = refreshed
                next.region = region
                activeCreds = next
                credentialsUpdated = true
                if let onRefresh = options.onCredentialsRefreshed {
                    await onRefresh(activeCreds)
                }
                batch = try await pullMiFitnessBatch(
                    creds: activeCreds, days: days, timeZone: timeZone, transport: transport,
                    transportOptions: options
                )
            } else {
                throw error
            }
        }

        // 判定当前区域 shard 在请求窗口内是否有数据（排除无界旧的 resting_latest 记录）。
        let windowStartSec = Int(Date().timeIntervalSince1970) - days * 86_400
        let recentRestingCount = batch.restingHr.filter { $0.timestamp >= windowStartSec }.count
        let recentTotal = batch.heartRate.count
            + batch.sleep.count
            + recentRestingCount
            + batch.spo2.count
            + batch.stress.count
            + batch.steps.count
            + batch.calories.count
            + batch.workouts.count

        // 仅在非增量全量同步且零近期记录时探测其他区域。
        if recentTotal == 0 && options.sinceSec == nil {
            let detected = try await PassportAuth.discoverRegion(activeCreds, transport: transport)
            if normalizeMiRegion(detected) != normalizeMiRegion(activeCreds.region) {
                activeCreds.region = normalizeMiRegion(detected)
                credentialsUpdated = true
                if let onRefresh = options.onCredentialsRefreshed {
                    await onRefresh(activeCreds)
                }
                batch = try await pullMiFitnessBatch(
                    creds: activeCreds, days: days, timeZone: timeZone, transport: transport,
                    transportOptions: options
                )
            }
        }

        return PullWithAutoRefreshResult(
            batch: batch, credentials: activeCreds, credentialsUpdated: credentialsUpdated
        )
    }
}
