import Foundation

/// 与原项目 `packages/core/src/sync/engine.ts`、`sync/policy.ts`、`miclient/auth/region.ts` 对应。

// MARK: - 区域探测

public struct DiscoverRegionOptions: Sendable {
    /// 覆盖当前 Unix 秒，用于确定性测试。
    public var nowSec: Int?
    /// 每个分片的 HTTP 超时（毫秒）。
    public var timeoutMs: Int

    public init(nowSec: Int? = nil, timeoutMs: Int = 5_000) {
        self.nowSec = nowSec
        self.timeoutMs = timeoutMs
    }
}

/// 并发探测全部小米区域分片，返回持有用户最新数据的那一个。
///
/// 小米 Passport 登录常把注册地返回为 `cn`，但实际活跃分片可能是 `sg`（且 `cn` 分片里还留着
/// 陈旧的历史记录），因此必须并发探测并取数据最新的分片。
///
/// 与原版的唯一差异：原版在首个「新鲜」分片命中后等待 1 秒宽限期就提前结束，
/// 这里等待全部分片返回（每个分片都有独立超时），结果更确定，代价是最多等待一个超时周期。
public func discoverRegion(
    _ credentials: MiCredentials,
    transport: MiHttpTransport = URLSessionMiHttpTransport(),
    options: DiscoverRegionOptions = DiscoverRegionOptions()
) async -> String {
    let loginRegion = normalizeMiRegion(credentials.region)
    let nowSec = options.nowSec ?? Int(Date().timeIntervalSince1970)

    let results = await withTaskGroup(of: RegionProbe.self) { group -> [RegionProbe] in
        for region in allMiRegions {
            group.addTask {
                var probeCreds = credentials
                probeCreds.region = region
                let client = MiDataClient(
                    credentials: probeCreds,
                    transport: transport,
                    timeoutMs: options.timeoutMs
                )
                do {
                    let latest = try await client.fetchLatest(keys: ["sleep", "heart_rate", "steps"], limit: 3)
                    let maxTime = latest.reduce(0) { max($0, $1.time) }
                    return RegionProbe(region: region, reachable: true, maxTime: maxTime)
                } catch {
                    return RegionProbe(region: region, reachable: false, maxTime: 0)
                }
            }
        }
        var collected: [RegionProbe] = []
        for await result in group {
            collected.append(result)
        }
        return collected
    }

    let withData = results.filter { $0.reachable && $0.maxTime > 0 }
    if !withData.isEmpty {
        let sorted = withData.stableSorted { $0.maxTime > $1.maxTime }
        return sorted[0].region
    }
    // 活跃分片瞬时超时的情况下，绝不迁移到任意的空分片。
    return loginRegion
}

private struct RegionProbe: Sendable {
    var region: String
    var reachable: Bool
    var maxTime: Int
}

// MARK: - 同步引擎

public struct PullSyncOptions: Sendable {
    /// 上次成功同步的 Unix 秒。提供时进入增量模式。
    public var sinceSec: Int?
    /// 已入库的最新心率样本时间戳；早于 `sinceSec` 时把稠密流回溯到它之前 6 小时。
    public var lastHrDataSec: Int?
    /// 已知的手环型号；增量同步时跳过 `/app/v1/source/get_source_list`。
    public var knownDeviceModel: String?
    /// 凭证轮换时立即回调（早于重试），便于即使重试失败也持久化新令牌。
    public var onCredentialsRefreshed: (@Sendable (MiCredentials) async -> Void)?

    public init(
        sinceSec: Int? = nil,
        lastHrDataSec: Int? = nil,
        knownDeviceModel: String? = nil,
        onCredentialsRefreshed: (@Sendable (MiCredentials) async -> Void)? = nil
    ) {
        self.sinceSec = sinceSec
        self.lastHrDataSec = lastHrDataSec
        self.knownDeviceModel = knownDeviceModel
        self.onCredentialsRefreshed = onCredentialsRefreshed
    }
}

public struct PullWithAutoRefreshResult: Sendable {
    public var batch: ParsedSyncBatch
    public var credentials: MiCredentials
    public var credentialsUpdated: Bool

    public init(batch: ParsedSyncBatch, credentials: MiCredentials, credentialsUpdated: Bool) {
        self.batch = batch
        self.credentials = credentials
        self.credentialsUpdated = credentialsUpdated
    }
}

public enum SyncEngineError: Error, CustomStringConvertible {
    case criticalStreamsFailed(names: String, message: String)

    public var description: String {
        switch self {
        case .criticalStreamsFailed(let names, let message):
            return "Mi Fitness sync failed on \(names): \(message)"
        }
    }
}

private let incrementalOverlapSec = 6 * 3600
private let lowFreqMinWindowSec = 2 * 86_400
/// 小米的 `get_fitness_data_by_time` 会在小时边界量化/裁剪 `start_time`，可能丢掉紧随其后的 1–2 小时；
/// 分块接缝与起始查询点各重叠 3 小时即可覆盖最坏情况，同时单块（24h+3h，约 1620 行）仍低于单页约 2200 行上限。
private let chunkBoundaryOverlapSec = 3 * 3600

private let orderedRowStreams = [
    "heart_rate",
    "single_heart_rate",
    "sleep",
    "watch_night_sleep",
    "watch_daytime_sleep",
    "resting_heart_rate",
    "resting_latest",
    "spo2",
    "stress",
    "single_stress",
    "steps",
    "calories",
]

/// 失败即中止整批同步的关键流（与原版 `runStream(..., true)` 一致）。
private let criticalRowStreams: Set<String> = ["heart_rate", "sleep", "watch_night_sleep", "steps"]

/// 本地当天 00:00 的 Unix 秒；按 15 分钟步进，兼容 UTC+X:30 / UTC+X:45 时区。
public func startOfLocalDaySec(nowSec: Int, timeZone: String) -> Int {
    let todayIso = TimeSupport.formatDateInTz(epochSec: nowSec, timeZone: timeZone)
    var cursor = Int((Double(nowSec) / 900.0).rounded(.down)) * 900
    for _ in 0..<112 {
        let prev = cursor - 900
        if TimeSupport.formatDateInTz(epochSec: prev, timeZone: timeZone) != todayIso {
            return cursor
        }
        cursor = prev
    }
    return cursor - 24 * 3600
}

private enum StreamResult: Sendable {
    case rows(name: String, rows: [RawFitnessEntry], error: String?, authExpired: Bool)
    case sport(name: String, records: [RawSportRecord], error: String?, authExpired: Bool)
    case model(name: String, value: String?, error: String?, authExpired: Bool)
}

private func describeError(_ error: Error) -> String {
    if let convertible = error as? CustomStringConvertible {
        return convertible.description
    }
    return String(describing: error)
}

private func runRowsStream(
    _ name: String,
    _ operation: @Sendable () async throws -> [RawFitnessEntry]
) async -> StreamResult {
    do {
        let rows = try await operation()
        return .rows(name: name, rows: rows, error: nil, authExpired: false)
    } catch let error as MiAuthExpiredError {
        return .rows(name: name, rows: [], error: describeError(error), authExpired: true)
    } catch {
        return .rows(name: name, rows: [], error: describeError(error), authExpired: false)
    }
}

/// 拉取一批小米运动健康云端数据并解析为入库结构。
public func pullMiFitnessBatch(
    creds: MiCredentials,
    days: Int,
    timeZone: String,
    transport: MiHttpTransport = URLSessionMiHttpTransport(),
    options: PullSyncOptions = PullSyncOptions(),
    nowSec: Int = Int(Date().timeIntervalSince1970)
) async throws -> ParsedSyncBatch {
    let client = MiDataClient(credentials: creds, transport: transport)
    let fullStartSec = nowSec - days * 86_400

    let isIncremental: Bool = {
        guard let since = options.sinceSec else { return false }
        return since > 0 && since < nowSec
    }()

    let effectiveHrAnchor: Int? = {
        guard isIncremental, let since = options.sinceSec else { return options.sinceSec }
        if let lastHr = options.lastHrDataSec, lastHr > 0, lastHr < since {
            return lastHr
        }
        return since
    }()

    let hrStartSec: Int
    if isIncremental, let anchor = effectiveHrAnchor {
        hrStartSec = max(fullStartSec, anchor - incrementalOverlapSec)
    } else {
        hrStartSec = fullStartSec
    }
    // 增量同步已带 6 小时重叠；全量同步把起始点再提前 3 小时（对齐整点），防止起始日开头被裁掉。
    let hrQueryStartSec: Int
    if isIncremental {
        hrQueryStartSec = hrStartSec
    } else {
        hrQueryStartSec = Int((Double(hrStartSec - chunkBoundaryOverlapSec) / 3600.0).rounded(.down)) * 3600
    }

    let rawHourlyStartSec: Int
    if isIncremental {
        rawHourlyStartSec = max(
            fullStartSec,
            min(startOfLocalDaySec(nowSec: nowSec, timeZone: timeZone), hrStartSec)
        )
    } else {
        rawHourlyStartSec = fullStartSec
    }
    // 小时聚合对齐到本地整点，并提前 3 小时查询，随后丢弃早于对齐点的桶。
    let alignedHourlyStartSec = TimeSupport.floorToLocalHourSec(epochSec: rawHourlyStartSec, timeZone: timeZone)
    let hourlyQueryStartSec = alignedHourlyStartSec - chunkBoundaryOverlapSec

    let lowFreqStartSec: Int
    if isIncremental {
        lowFreqStartSec = max(fullStartSec, min(hrStartSec, nowSec - lowFreqMinWindowSec))
    } else {
        lowFreqStartSec = fullStartSec
    }

    let knownDeviceModel = options.knownDeviceModel
    let useKnownModel = isIncremental && !(knownDeviceModel ?? "").isEmpty

    let results = await withTaskGroup(of: StreamResult.self) { group -> [StreamResult] in
        group.addTask {
            await runRowsStream("heart_rate") {
                try await client.fetchAllByTimeChunked(
                    key: "heart_rate",
                    startSec: hrQueryStartSec,
                    endSec: nowSec,
                    chunkSec: 86_400,
                    concurrency: 4,
                    overlapSec: chunkBoundaryOverlapSec
                )
            }
        }
        group.addTask {
            await runRowsStream("single_heart_rate") {
                try await client.fetchAllByTime(key: "single_heart_rate", startSec: hrQueryStartSec, endSec: nowSec)
            }
        }
        group.addTask {
            await runRowsStream("sleep") {
                try await client.fetchAllByTime(key: "sleep", startSec: lowFreqStartSec, endSec: nowSec)
            }
        }
        group.addTask {
            await runRowsStream("watch_night_sleep") {
                try await client.fetchAllByTime(key: "watch_night_sleep", startSec: lowFreqStartSec, endSec: nowSec)
            }
        }
        group.addTask {
            await runRowsStream("watch_daytime_sleep") {
                try await client.fetchAllByTime(key: "watch_daytime_sleep", startSec: lowFreqStartSec, endSec: nowSec)
            }
        }
        group.addTask {
            await runRowsStream("resting_heart_rate") {
                try await client.fetchAllByTime(key: "resting_heart_rate", startSec: lowFreqStartSec, endSec: nowSec)
            }
        }
        group.addTask {
            await runRowsStream("resting_latest") {
                try await client.fetchLatest(keys: ["resting_heart_rate"], limit: isIncremental ? 7 : max(days + 5, 60))
            }
        }
        group.addTask {
            await runRowsStream("spo2") {
                try await client.fetchAllByTimeChunked(
                    key: "spo2",
                    startSec: hrQueryStartSec,
                    endSec: nowSec,
                    chunkSec: 3 * 86_400,
                    concurrency: 4,
                    overlapSec: chunkBoundaryOverlapSec
                )
            }
        }
        group.addTask {
            await runRowsStream("stress") {
                try await client.fetchAllByTimeChunked(
                    key: "stress",
                    startSec: hrQueryStartSec,
                    endSec: nowSec,
                    chunkSec: 3 * 86_400,
                    concurrency: 4,
                    overlapSec: chunkBoundaryOverlapSec
                )
            }
        }
        group.addTask {
            await runRowsStream("single_stress") {
                try await client.fetchAllByTime(key: "single_stress", startSec: hrQueryStartSec, endSec: nowSec)
            }
        }
        group.addTask {
            await runRowsStream("steps") {
                try await client.fetchAllByTimeChunked(
                    key: "steps",
                    startSec: hourlyQueryStartSec,
                    endSec: nowSec,
                    chunkSec: 3 * 86_400,
                    concurrency: 4,
                    overlapSec: chunkBoundaryOverlapSec
                )
            }
        }
        group.addTask {
            await runRowsStream("calories") {
                try await client.fetchAllByTimeChunked(
                    key: "calories",
                    startSec: hourlyQueryStartSec,
                    endSec: nowSec,
                    chunkSec: 3 * 86_400,
                    concurrency: 4,
                    overlapSec: chunkBoundaryOverlapSec
                )
            }
        }
        group.addTask {
            do {
                let records = try await client.fetchSportRecords(startSec: lowFreqStartSec, endSec: nowSec)
                return .sport(name: "sport_records", records: records, error: nil, authExpired: false)
            } catch let error as MiAuthExpiredError {
                return .sport(name: "sport_records", records: [], error: describeError(error), authExpired: true)
            } catch {
                return .sport(name: "sport_records", records: [], error: describeError(error), authExpired: false)
            }
        }
        group.addTask {
            if useKnownModel {
                return .model(name: "device_model", value: knownDeviceModel, error: nil, authExpired: false)
            }
            do {
                let model = try await client.fetchWearableModel()
                return .model(name: "device_model", value: model, error: nil, authExpired: false)
            } catch let error as MiAuthExpiredError {
                return .model(name: "device_model", value: nil, error: describeError(error), authExpired: true)
            } catch {
                return .model(name: "device_model", value: nil, error: describeError(error), authExpired: false)
            }
        }

        var collected: [StreamResult] = []
        for await result in group {
            collected.append(result)
        }
        return collected
    }

    var rowsByName: [String: [RawFitnessEntry]] = [:]
    var sportRecords: [RawSportRecord] = []
    var errorsByName: [String: String] = [:]
    var authExpiredMessage: String?
    var deviceModel: String?

    for result in results {
        switch result {
        case .rows(let name, let rows, let error, let authExpired):
            rowsByName[name] = rows
            if let error { errorsByName[name] = error }
            if authExpired, authExpiredMessage == nil { authExpiredMessage = error }
        case .sport(let name, let records, let error, let authExpired):
            sportRecords = records
            if let error { errorsByName[name] = error }
            if authExpired, authExpiredMessage == nil { authExpiredMessage = error }
        case .model(_, let value, let error, let authExpired):
            deviceModel = value
            if let error { errorsByName["device_model"] = error }
            if authExpired, authExpiredMessage == nil { authExpiredMessage = error }
        }
    }

    if let authExpiredMessage {
        throw MiAuthExpiredError.expired(authExpiredMessage)
    }

    let criticalFailures = orderedRowStreams.filter { criticalRowStreams.contains($0) && errorsByName[$0] != nil }
    if !criticalFailures.isEmpty {
        let names = criticalFailures.joined(separator: ", ")
        let message = criticalFailures.compactMap { errorsByName[$0] }.first ?? "unknown error"
        throw SyncEngineError.criticalStreamsFailed(names: names, message: message)
    }

    var batch = ParsedSyncBatch()
    batch.heartRate = MiParsers.parseHeartRateSamples(
        (rowsByName["heart_rate"] ?? []) + (rowsByName["single_heart_rate"] ?? [])
    )
    batch.restingHr = MiParsers.parseRestingHeartRateSamples(
        (rowsByName["resting_heart_rate"] ?? []) + (rowsByName["resting_latest"] ?? []),
        timeZone: timeZone
    )
    batch.sleep = MiParsers.parseSleepSessions(
        (rowsByName["sleep"] ?? []) + (rowsByName["watch_night_sleep"] ?? []) + (rowsByName["watch_daytime_sleep"] ?? [])
    )
    batch.spo2 = MiParsers.parseSpO2Samples(rowsByName["spo2"] ?? [])
    batch.stress = MiParsers.parseStressSamples(
        (rowsByName["stress"] ?? []) + (rowsByName["single_stress"] ?? [])
    )
    batch.steps = MiParsers.parseStepsRecords(rowsByName["steps"] ?? [], timeZone: timeZone)
        .filter { $0.timestamp >= alignedHourlyStartSec }
    batch.calories = MiParsers.parseCaloriesRecords(rowsByName["calories"] ?? [], timeZone: timeZone)
        .filter { $0.timestamp >= alignedHourlyStartSec }
    batch.workouts = MiParsers.parseSportRecords(sportRecords)
    batch.deviceModel = deviceModel

    var failed: [(name: String, error: String)] = []
    for name in orderedRowStreams {
        if let error = errorsByName[name] {
            failed.append((name, error))
        }
    }
    if let error = errorsByName["sport_records"] {
        failed.append(("sport_records", error))
    }
    batch.failedStreams = failed

    return batch
}

/// 拉取云端数据；会话过期时用 `passToken` 刷新，全量同步返回空结果时自动探测区域分片。
///
/// - Parameter refreshSession: 登录模块提供的会话刷新实现（M2 剩余部分完成后接入）。
public func pullMiFitnessWithAutoRefresh(
    creds: MiCredentials,
    days: Int,
    timeZone: String,
    transport: MiHttpTransport = URLSessionMiHttpTransport(),
    options: PullSyncOptions = PullSyncOptions(),
    refreshSession: (@Sendable (MiCredentials, MiHttpTransport) async throws -> MiCredentials)? = nil,
    nowSec: Int = Int(Date().timeIntervalSince1970)
) async throws -> PullWithAutoRefreshResult {
    var activeCreds = creds
    var credentialsUpdated = false
    var batch: ParsedSyncBatch

    do {
        batch = try await pullMiFitnessBatch(
            creds: activeCreds,
            days: days,
            timeZone: timeZone,
            transport: transport,
            options: options,
            nowSec: nowSec
        )
    } catch let error as MiAuthExpiredError {
        guard !activeCreds.passToken.isEmpty, let refreshSession else { throw error }
        let refreshed = try await refreshSession(activeCreds, transport)
        // 刷新令牌时保留已知分片，不再探测全部 6 个全球主机。
        var next = refreshed
        next.region = activeCreds.region.isEmpty
            ? await discoverRegion(refreshed, transport: transport)
            : activeCreds.region
        activeCreds = next
        credentialsUpdated = true
        await options.onCredentialsRefreshed?(activeCreds)
        batch = try await pullMiFitnessBatch(
            creds: activeCreds,
            days: days,
            timeZone: timeZone,
            transport: transport,
            options: options,
            nowSec: nowSec
        )
    }

    // 判断当前分片在请求窗口内是否有数据时，排除可能很旧的 `resting_latest` 记录。
    let windowStartSec = nowSec - days * 86_400
    let recentRestingCount = batch.restingHr.filter { $0.timestamp >= windowStartSec }.count
    let recentTotal = batch.heartRate.count
        + batch.sleep.count
        + recentRestingCount
        + batch.spo2.count
        + batch.stress.count
        + batch.steps.count
        + batch.calories.count
        + batch.workouts.count

    // 只有全量同步返回零条记录时才探测其他区域；刚同步过的增量同步 legitimately 可能没有新记录。
    if recentTotal == 0, options.sinceSec == nil {
        let detected = await discoverRegion(activeCreds, transport: transport)
        if normalizeMiRegion(detected) != normalizeMiRegion(activeCreds.region) {
            activeCreds.region = normalizeMiRegion(detected)
            credentialsUpdated = true
            await options.onCredentialsRefreshed?(activeCreds)
            batch = try await pullMiFitnessBatch(
                creds: activeCreds,
                days: days,
                timeZone: timeZone,
                transport: transport,
                options: options,
                nowSec: nowSec
            )
        }
    }

    return PullWithAutoRefreshResult(
        batch: batch,
        credentials: activeCreds,
        credentialsUpdated: credentialsUpdated
    )
}

// MARK: - 同步调度策略

public enum SyncPolicy {
    public static let failureBackoffSec: [Int] = [5 * 60, 15 * 60, 60 * 60]

    public static func computeSyncFailureBackoffSec(consecutiveFailures: Int) -> Int {
        let idx = max(0, min(consecutiveFailures - 1, failureBackoffSec.count - 1))
        return failureBackoffSec[idx]
    }

    public struct ScheduledSyncDueParams: Sendable {
        public var intervalMinutes: Int
        public var lastSyncAt: Int?
        public var lastAttemptAt: Int?
        public var lastSyncStatus: SyncStatus
        public var consecutiveFailures: Int
        public var authExpired: Bool
        public var nowSec: Int
        public var minGapSec: Int

        public init(
            intervalMinutes: Int,
            lastSyncAt: Int? = nil,
            lastAttemptAt: Int? = nil,
            lastSyncStatus: SyncStatus = .idle,
            consecutiveFailures: Int = 0,
            authExpired: Bool = false,
            nowSec: Int,
            minGapSec: Int = 0
        ) {
            self.intervalMinutes = intervalMinutes
            self.lastSyncAt = lastSyncAt
            self.lastAttemptAt = lastAttemptAt
            self.lastSyncStatus = lastSyncStatus
            self.consecutiveFailures = consecutiveFailures
            self.authExpired = authExpired
            self.nowSec = nowSec
            self.minGapSec = minGapSec
        }
    }

    /// 判断当前是否应执行一次计划内自动同步（尊重登录过期、同步间隔、崩溃恢复间隔与失败退避）。
    public static func isScheduledSyncDue(_ params: ScheduledSyncDueParams) -> Bool {
        if params.intervalMinutes <= 0 || params.authExpired { return false }
        let intervalSec = max(params.minGapSec, params.intervalMinutes * 60)
        let lastSyncAt = params.lastSyncAt ?? 0
        let sinceSuccess = lastSyncAt > 0 ? params.nowSec - lastSyncAt : Int.max
        if sinceSuccess < intervalSec { return false }

        let effectiveAttempt = params.lastAttemptAt ?? params.lastSyncAt ?? 0
        if params.consecutiveFailures > 0,
           (params.lastSyncStatus == .error || effectiveAttempt > lastSyncAt) {
            let backoffSec = max(params.minGapSec, computeSyncFailureBackoffSec(consecutiveFailures: params.consecutiveFailures))
            if effectiveAttempt > 0, params.nowSec - effectiveAttempt < backoffSec { return false }
            return true
        }

        if lastSyncAt == 0 {
            let initialRetryGap = max(params.minGapSec, failureBackoffSec[0])
            if effectiveAttempt > 0, params.nowSec - effectiveAttempt < initialRetryGap { return false }
            return true
        }

        return true
    }

    /// 重新登录成功后清除 `authExpired` 与失败计数，避免自动同步被永久暂停。
    public static func buildAuthResetSyncStatus(prev: SyncStatusInfo) -> SyncStatusInfo {
        var next = prev
        if prev.lastSyncStatus == .error || prev.lastSyncStatus == .syncing {
            next.lastSyncStatus = (prev.lastSyncAt ?? 0) > 0 ? .ok : .idle
        }
        next.lastSyncError = nil
        next.authExpired = false
        next.consecutiveFailures = 0
        return next
    }

    /// 恢复进程被杀时遗留在磁盘上的 `syncing` 状态。
    public static func recoverStaleSyncStatus(prev: SyncStatusInfo) -> SyncStatusInfo {
        if prev.lastSyncStatus != .syncing { return prev }
        var next = prev
        next.lastSyncStatus = (prev.lastSyncAt ?? 0) > 0 ? .ok : .idle
        return next
    }
}
