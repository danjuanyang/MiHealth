import Foundation
import Combine

/// 同步阶段（对应参考 `MobileSyncPhase`）。
enum SyncPhase: String, Equatable {
    case quick
    case backfill
    case manual
    case auto
    case background
}

/// 同步进行时状态（对应参考 `MobileSyncState`）。
struct SyncState: Equatable {
    var syncing: Bool = false
    var phase: SyncPhase? = nil
    var days: Int? = nil
}

/// 一次同步结束后的结果快照，供通知 / HealthKit / UI 订阅。
struct SyncOutcome {
    var counts: SyncCounts
    var status: SyncStatusInfo
    var newHealthAlert: HealthMonitorResult?
    var credentialsUpdated: Bool
    /// 本次拉取到的原始批次（供 HealthKit 写入使用；失败或未产生批次时为 nil）。
    var batch: ParsedSyncBatch? = nil
    /// 本次同步对应的本地日期 `YYYY-MM-DD`（供通知去重键使用）。
    var targetDate: String? = nil
}

extension SyncCounts {
    /// 全零计数（失败 / 取消时返回）。
    static let zero = SyncCounts(
        heartRate: 0, restingHr: 0, sleep: 0, spo2: 0, steps: 0,
        calories: 0, workouts: 0, stress: 0, hrvSessionsFound: 0
    )
}

/// 线程安全的同步代数计数器：`cancelPending()` / 账号切换时递增，用于丢弃过期的异步写回。
private final class SyncGeneration: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func current() -> Int {
        lock.lock(); defer { lock.unlock() }
        return value
    }

    func next() -> Int {
        lock.lock(); defer { lock.unlock() }
        value += 1
        return value
    }
}

/// 应用内同步管理器，行为对齐参考 `packages/mobile/src/native/mobileSync.ts` 的 `MobileSyncManager`。
///
/// - `sync(phase:days:)` 串行化：同一时间只执行一个同步任务，并发调用会等待后进行中的任务。
/// - 首次同步：`syncInitial()` 先快速 3 天（quick），再后台 60 天（backfill）建立基线；
///   之后的手动 / 自动 / 后台同步为增量同步（`sinceSec = status.lastSyncAt`）。
/// - 每次状态变更都会写入 `kv_store`，并在完成 / 失败后通过 `onSyncFinished` 回调。
@MainActor
final class SyncManager: ObservableObject {
    /// 参考 `MIN_AUTO_SYNC_GAP_SEC = 5 * 60`：自动同步最小间隔，避免前台轮询过于频繁。
    static let minAutoSyncGapSec = 5 * 60
    static let initialQuickDays = 3
    static let initialBackfillDays = 60
    static let defaultIncrementalDays = 7

    @Published private(set) var syncState = SyncState()
    @Published private(set) var status: SyncStatusInfo
    /// 数据版本号：每次同步完成 / 清库 / 外部设置修改后递增，供界面缓存失效（外部也可 `+= 1`）。
    @Published var dataVersion: Int = 0

    let store: MetricStore
    let credentials: CredentialStoring
    let transport: MiHttpTransport
    var timeZone: () -> String
    /// 当前 Unix 秒（测试可注入固定时钟，保证同秒内的竞态场景可确定复现）。
    var now: () -> Int = { Int(Date().timeIntervalSince1970) }

    /// 供 NotificationService / HealthKitService / UI 订阅的同步完成回调。
    var onSyncFinished: ((SyncOutcome) -> Void)?

    /// 测试注入点：在 `clearLocalData()` 真正清库前调用；抛错可模拟清理失败（验证账号切换回滚）。
    var onBeforeClearForTest: (() throws -> Void)?

    /// 测试注入点：天气 HTTP GET 实现（nil 时由 `fetchOutdoorWorkoutWeather` 走 `URLSession.shared`）。
    var weatherHttpGetJson: WeatherHttpGetJson?

    private let generationBox = SyncGeneration()
    private var inFlight: InFlightSync?
    private var initialSyncTask: Task<Void, Never>?

    /// 进行中的同步任务盒（引用类型，供等待者与拥有者安全共享并判等）。
    private final class InFlightSync {
        let task: Task<SyncCounts, Never>

        init(task: Task<SyncCounts, Never>) {
            self.task = task
        }
    }

    init(
        store: MetricStore,
        credentials: CredentialStoring,
        transport: MiHttpTransport,
        timeZone: @escaping () -> String = { TimeZone.current.identifier }
    ) {
        self.store = store
        self.credentials = credentials
        self.transport = transport
        self.timeZone = timeZone
        self.status = (try? store.getSyncStatus()) ?? .empty
    }

    // MARK: - 只读便捷属性

    /// 是否正在同步（含登录后的 quick/backfill 初始同步）。
    var isSyncing: Bool { inFlight != nil }

    func bumpDataVersion() {
        dataVersion += 1
    }

    // MARK: - 登录与账号切换

    /// 完成小米登录：区域发现 → 保存凭据 →（切换账号时）清库 / 失败回滚 → 清空稳定 deviceId
    /// → 记录 lastMiUserId → 重置认证状态 → 非阻塞触发初始同步。
    func completeLogin(_ creds: MiCredentials) async throws -> MiCredentials {
        let discovered = (try? await PassportAuth.discoverRegion(creds, transport: transport)) ?? ""
        let regionSource = discovered.isEmpty ? creds.region : discovered
        let region = normalizeMiRegion(regionSource)
        let saved = MiCredentials(
            userId: creds.userId,
            ssecurity: creds.ssecurity,
            serviceToken: creds.serviceToken,
            passToken: creds.passToken,
            deviceId: creds.deviceId,
            region: region,
            cUserId: creds.cUserId
        )

        let existingCreds = credentials.loadCredentials()
        let prevMiUserId: String? = ((try? store.getLastMiUserId()) ?? nil) ?? existingCreds?.userId
        let switched = prevMiUserId != nil && prevMiUserId != saved.userId

        cancelPending()
        // 先保存新凭据再清库：凭据写入失败时不会抹掉旧账号历史；
        // 切换账号时不把新账号 deviceId 写入稳定 deviceId 键（避免覆盖旧账号 deviceId）。
        try credentials.saveCredentials(saved, persistStableDeviceId: !switched)

        if switched {
            do {
                try await clearLocalData()
            } catch {
                // 清库失败：回滚凭据（旧账号历史仍完整，恢复旧凭据与稳定 deviceId）。
                if let existingCreds = existingCreds {
                    try? credentials.saveCredentials(existingCreds, persistStableDeviceId: true)
                } else {
                    credentials.clearCredentials()
                    credentials.clearStableDeviceId()
                }
                throw error
            }
            // 在 saveCredentials 之后清空旧账号稳定 deviceId，避免被新账号登录立即回写。
            credentials.clearStableDeviceId()
        }

        try? store.setLastMiUserId(saved.userId)
        resetAuthStatus()
        initialSyncTask = Task { @MainActor in
            await self.syncInitial()
        }
        return saved
    }

    /// 清除本地健康数据与同步游标（不清 Keychain 凭据）。旧账号的 `sync_status` / `last_mi_user_id`
    /// 必须显式重置，保证切换账号后新账号首次同步从全量 60 天开始。
    func clearLocalData() async throws {
        try performClearLocalData()
    }

    private func performClearLocalData() throws {
        if let hook = onBeforeClearForTest {
            try hook()
        }
        cancelPending()
        try store.clearHealthMetrics()
        try store.saveSyncStatus(.empty)
        try store.setLastMiUserId(nil)
        status = .empty
        dataVersion += 1
    }

    /// 仅清空本地健康指标并重置同步游标（保留 Keychain 凭据与个人资料）。
    /// 清空 `sync_status` / `last_mi_user_id` 后，下次增量同步会按全量窗口重新拉取历史数据。
    func clearHealthMetricsAndResetCursor() throws {
        cancelPending()
        try store.clearHealthMetrics()
        try store.saveSyncStatus(.empty)
        try store.setLastMiUserId(nil)
        status = .empty
        dataVersion += 1
    }

    /// 退出登录：取消进行中的同步、清除凭据、清空本地数据并重置状态。
    /// 刻意**保留**稳定 `deviceId`（`mi_device_id_v1`）供重新登录复用（参考 `mobileBackend.ts` 登出只清
    /// `mi_credentials_v1`），避免重新登录时被小米视为新设备。
    func logout() {
        cancelPending()
        credentials.clearCredentials()
        try? performClearLocalData()
        status = .empty
    }

    /// 重新登录成功后清除 `authExpired` 与瞬时失败标记（`buildAuthResetSyncStatus`）。
    private func resetAuthStatus() {
        let prev = (try? store.getSyncStatus()) ?? status
        let next = SyncPolicy.buildAuthResetSyncStatus(prev)
        status = next
        try? store.saveSyncStatus(next)
    }

    // MARK: - 同步入口

    /// 执行一次同步（串行化：并发调用会等待进行中的任务结束后再启动）。
    func sync(phase: SyncPhase, days: Int? = nil) async -> SyncCounts {
        let observedGen = generationBox.current()
        while let existing = inFlight {
            _ = await existing.task.value
            // 拥有者可能尚未清理；若仍是同一个任务盒则代为清理（幂等），避免忙等。
            if inFlight === existing {
                inFlight = nil
                syncState = SyncState()
            }
            if generationBox.current() != observedGen {
                return .zero
            }
        }

        let plan = resolvePlan(phase: phase, explicitDays: days)
        let gen = generationBox.current()
        let task = Task<SyncCounts, Never> { @MainActor in
            await self.executeSync(
                phase: plan.phase, days: plan.days, incremental: plan.incremental, expectedGen: gen
            )
        }
        let box = InFlightSync(task: task)
        inFlight = box
        syncState = SyncState(syncing: true, phase: plan.phase, days: plan.days)
        let result = await task.value
        if inFlight === box {
            inFlight = nil
            syncState = SyncState()
        }
        return result
    }

    /// 登录后的两段式初始同步：快速 3 天 → 全量 60 天回填。
    func syncInitial() async {
        let expectedGen = generationBox.current()
        _ = await sync(phase: .quick, days: Self.initialQuickDays)
        if generationBox.current() != expectedGen { return }
        // quick 失败（含认证过期 / 取消）时不继续回填。
        guard status.lastSyncStatus == .ok else { return }
        guard credentials.loadCredentials() != nil else { return }
        if generationBox.current() != expectedGen { return }
        _ = await sync(phase: .backfill, days: Self.initialBackfillDays)
    }

    /// 等待由 `completeLogin` 触发的初始同步（含 quick + backfill）完成（测试用）。
    func awaitInitialSync() async {
        await initialSyncTask?.value
    }

    /// 手动立即同步（默认：有同步游标时增量，否则全量 60 天）。
    func syncNow() async {
        _ = await sync(phase: .manual)
    }

    /// 计划同步判定：读取用户同步间隔并用 `SyncPolicy.isScheduledSyncDue` 判定是否到期；
    /// 到期则执行一次 auto 同步并返回 true（同步成功时），否则返回 false。
    /// `nowSec` 为 nil 时使用可注入时钟 `now()`（测试可替换为固定时钟）。
    func scheduledSyncIfDue(nowSec: Int? = nil) async -> Bool {
        guard inFlight == nil else { return false }
        guard credentials.loadCredentials() != nil else { return false }
        let profile = store.getUserProfile()
        let intervalMinutes = profile.syncIntervalMinutes
        if intervalMinutes <= 0 { return false }
        let ts = nowSec ?? now()
        let currentStatus = (try? store.getSyncStatus()) ?? status
        let due = SyncPolicy.isScheduledSyncDue(
            intervalMinutes: intervalMinutes,
            lastSyncAt: currentStatus.lastSyncAt,
            lastAttemptAt: currentStatus.lastAttemptAt,
            lastSyncStatus: currentStatus.lastSyncStatus,
            consecutiveFailures: currentStatus.consecutiveFailures,
            authExpired: currentStatus.authExpired,
            nowSec: ts,
            minGapSec: Self.minAutoSyncGapSec
        )
        if !due { return false }
        _ = await sync(phase: .auto, days: Self.defaultIncrementalDays)
        return status.lastSyncStatus == .ok
    }

    /// 取消进行中的同步与初始同步；递增代数使过期结果不再写回。
    func cancelPending() {
        _ = generationBox.next()
        inFlight?.task.cancel()
        inFlight = nil
        initialSyncTask?.cancel()
        initialSyncTask = nil
        syncState = SyncState()
    }

    /// 启动时恢复磁盘上残留的 `syncing` 状态（App 在同步中被系统杀掉）。
    func recoverOnLaunch() {
        let stored = (try? store.getSyncStatus()) ?? .empty
        let fixed = SyncPolicy.recoverStaleSyncStatus(stored)
        if fixed != stored {
            try? store.saveSyncStatus(fixed)
        }
        status = fixed
    }

    // MARK: - 计划

    private func resolvePlan(phase: SyncPhase, explicitDays: Int?) -> (phase: SyncPhase, days: Int, incremental: Bool) {
        let prev = status
        let isFullPhase = phase == .quick || phase == .backfill
        let hasValidCursor = (prev.lastSyncAt ?? 0) > 0 && prev.lastSyncStatus == .ok
        let incremental = isFullPhase ? false : hasValidCursor

        let days: Int
        if let explicit = explicitDays {
            days = min(60, max(1, explicit))
        } else if phase == .quick {
            days = Self.initialQuickDays
        } else if prev.lastSyncAt == nil {
            days = Self.initialBackfillDays
        } else {
            days = Self.defaultIncrementalDays
        }
        return (phase, days, incremental)
    }

    // MARK: - 执行

    private func executeSync(
        phase: SyncPhase, days: Int, incremental: Bool, expectedGen: Int
    ) async -> SyncCounts {
        guard let creds = credentials.loadCredentials() else {
            return .zero
        }
        let tz = timeZone()
        let attemptAt = now()

        // 兼容旧版本升级：缺失 last_mi_user_id 时回填，避免切换账号未清旧数据。
        if ((try? store.getLastMiUserId()) ?? nil) == nil {
            try? store.setLastMiUserId(creds.userId)
        }

        let prevStatus = (try? store.getSyncStatus()) ?? status
        let sinceSec: Int? = (incremental && (prevStatus.lastSyncAt ?? 0) > 0 && prevStatus.lastSyncStatus == .ok)
            ? prevStatus.lastSyncAt : nil
        let lastHrDataSec: Int? = sinceSec != nil ? ((try? store.getLatestHeartRateTimestamp()) ?? nil) : nil

        // 标记 syncing 并保留 consecutiveFailures / authExpired（避免中途被杀后丢失退避 / 过期标记）。
        var syncingStatus = prevStatus
        syncingStatus.lastSyncStatus = .syncing
        syncingStatus.lastSyncError = nil
        syncingStatus.lastAttemptAt = attemptAt
        guard generationBox.current() == expectedGen else { return .zero }
        status = syncingStatus
        try? store.saveSyncStatus(syncingStatus)

        let credStore = credentials
        let genBox = generationBox
        var options = PullSyncOptions()
        options.sinceSec = sinceSec
        options.lastHrDataSec = lastHrDataSec
        options.knownDeviceModel = prevStatus.deviceModel
        options.onCredentialsRefreshed = { refreshed in
            if genBox.current() == expectedGen {
                try? credStore.saveCredentials(refreshed, persistStableDeviceId: false)
            }
        }

        let result: PullWithAutoRefreshResult
        do {
            result = try await MiSyncEngine.pullMiFitnessWithAutoRefresh(
                creds: creds, days: days, timeZone: tz, transport: transport, options: options
            )
        } catch {
            if Task.isCancelled || generationBox.current() != expectedGen {
                restoreIfCancelled(expectedGen: expectedGen, prevStatus: prevStatus, attemptAt: attemptAt)
                return .zero
            }
            return handleSyncFailure(error, prevStatus: prevStatus, attemptAt: attemptAt, expectedGen: expectedGen)
        }

        if Task.isCancelled || generationBox.current() != expectedGen {
            restoreIfCancelled(expectedGen: expectedGen, prevStatus: prevStatus, attemptAt: attemptAt)
            return .zero
        }

        // 写入批次（upsert 失败按普通同步失败处理）。
        let counts: SyncCounts
        do {
            counts = try store.upsertBatch(result.batch, timeZone: tz)
            try? store.pruneOldData(timeZone: tz)
        } catch {
            return handleSyncFailure(error, prevStatus: prevStatus, attemptAt: attemptAt, expectedGen: expectedGen)
        }

        guard generationBox.current() == expectedGen else {
            restoreIfCancelled(expectedGen: expectedGen, prevStatus: prevStatus, attemptAt: attemptAt)
            return .zero
        }

        let nowDone = now()
        let hasPartialFailures = !result.batch.failedStreams.isEmpty
        // 非 critical 流部分失败时不推进增量游标（下次重试缺失窗口），并累加失败计数以便自动同步退避。
        var doneStatus = prevStatus
        doneStatus.lastSyncAt = hasPartialFailures ? prevStatus.lastSyncAt : nowDone
        doneStatus.lastSyncStatus = .ok
        doneStatus.lastSyncError = nil
        doneStatus.lastAttemptAt = attemptAt
        doneStatus.consecutiveFailures = hasPartialFailures ? prevStatus.consecutiveFailures + 1 : 0
        doneStatus.authExpired = false
        doneStatus.deviceModel = result.batch.deviceModel ?? prevStatus.deviceModel
        doneStatus.lastCounts = counts
        status = doneStatus
        try? store.saveSyncStatus(doneStatus)
        dataVersion += 1

        // 可选天气补全（仅当用户开启天气热应激且坐标合法）；从本地库取近 120 天运动补全；失败忽略。
        await enrichWorkoutWeather(expectedGen: expectedGen)

        // 健康异常雷达（供本地通知判断）。
        let today = TimeUtil.formatDateInTz(nowDone, timeZone: tz)
        var alert: HealthMonitorResult?
        if generationBox.current() == expectedGen {
            let overview = await buildDailyOverviewAsync(
                db: store, targetDate: today, timeZone: tz, nowSec: nowDone
            )
            let monitor = overview.healthMonitor
            if monitor.status == .watch || monitor.status == .alert {
                alert = monitor
            }
        }

        if generationBox.current() == expectedGen {
            let outcome = SyncOutcome(
                counts: counts,
                status: doneStatus,
                newHealthAlert: alert,
                credentialsUpdated: result.credentialsUpdated,
                batch: result.batch,
                targetDate: today
            )
            onSyncFinished?(outcome)
        }
        return counts
    }

    /// 后台补全户外运动天气（对齐参考 `mobileSync.ts` 的 `enrichWorkoutWeather`）：
    /// 从本地库读取近 120 天运动记录（而非仅本批次），覆盖用户后开启天气热应激 / 坐标变更 /
    /// 增量同步窗口无旧运动等场景，使历史运动也能补齐 Open-Meteo 天气。失败静默。
    private func enrichWorkoutWeather(expectedGen: Int) async {
        let profile = store.getUserProfile()
        guard profile.weatherHeatAdjust,
              CoarseLocation.isValidCoarseLocation(profile.weatherLat, profile.weatherLon),
              let lat = profile.weatherLat, let lon = profile.weatherLon else {
            return
        }
        let tz = timeZone()
        let nowSec = now()
        let todayIso = TimeUtil.formatDateInTz(nowSec, timeZone: tz)
        let startDate = TimeUtil.shiftIsoDate(todayIso, -120)
        let rows = store.getWorkoutsByDateRange(startDate, todayIso)
        let workouts = rows.map { $0.workout }
        guard !workouts.isEmpty else { return }
        let location = CoarseWeatherLocation(lat: lat, lon: lon, tzOffsetMin: profile.weatherTzOffsetMin)
        let updates = await fetchOutdoorWorkoutWeather(
            location: location, workouts: workouts, nowSec: nowSec, httpGetJson: weatherHttpGetJson
        )
        guard !updates.isEmpty, generationBox.current() == expectedGen, !Task.isCancelled else { return }
        _ = try? store.updateWorkoutWeather(updates)
    }

    // MARK: - 失败处理

    /// 将错误映射为不含凭据 / token 的中文提示（仅错误类别与安全描述）。
    static func userFacingErrorMessage(for error: Error) -> (message: String, expired: Bool) {
        if let auth = error as? MiAuthError {
            switch auth {
            case .expired:
                return ("登录已过期，请重新登录小米账号", true)
            case .api(let code, _):
                return ("小米服务返回错误（code \(code)），请稍后重试", false)
            case .network:
                return ("网络连接失败，请检查网络后重试", false)
            case .cancelled:
                return ("同步已取消", false)
            }
        }
        if error is MiSyncError {
            return ("数据同步失败，请稍后重试", false)
        }
        if error is MiRetryableError {
            return ("网络连接失败，请检查网络后重试", false)
        }
        if let urlError = error as? URLError {
            if urlError.code == .timedOut {
                return ("同步超时，请稍后重试", false)
            }
            return ("网络连接失败，请检查网络后重试", false)
        }
        return ("同步失败，请稍后重试", false)
    }

    private func handleSyncFailure(
        _ error: Error, prevStatus: SyncStatusInfo, attemptAt: Int, expectedGen: Int
    ) -> SyncCounts {
        guard generationBox.current() == expectedGen else {
            restoreIfCancelled(expectedGen: expectedGen, prevStatus: prevStatus, attemptAt: attemptAt)
            return .zero
        }
        let mapped = Self.userFacingErrorMessage(for: error)
        var errStatus = prevStatus
        errStatus.lastSyncStatus = .error
        errStatus.lastSyncError = mapped.message
        errStatus.lastAttemptAt = attemptAt
        errStatus.consecutiveFailures = prevStatus.consecutiveFailures + 1
        errStatus.authExpired = mapped.expired
        status = errStatus
        try? store.saveSyncStatus(errStatus)

        let outcome = SyncOutcome(
            counts: .zero,
            status: errStatus,
            newHealthAlert: nil,
            credentialsUpdated: false,
            batch: nil,
            targetDate: TimeUtil.formatDateInTz(now(), timeZone: timeZone())
        )
        onSyncFinished?(outcome)
        return .zero
    }

    /// 取消 / 账号切换时恢复 `syncing` 状态（仅当磁盘状态仍属于本次尝试，且没有新同步在跑）。
    private func restoreIfCancelled(expectedGen: Int, prevStatus: SyncStatusInfo, attemptAt: Int) {
        // 参考 `mobileSync.ts:434-448` 的 `this.inFlight === null` 守卫：若 `cancelPending()` 后同秒内已启动
        // 新同步（`inFlight != nil`），旧任务被取消后不得把新同步写下的 `syncing`（同 `attemptAt` 秒粒度）
        // 覆盖回旧 `prevStatus`，否则会丢失新同步的状态/游标。
        guard inFlight == nil else { return }
        let current = (try? store.getSyncStatus()) ?? status
        if current.lastSyncStatus == .syncing && current.lastAttemptAt == attemptAt {
            var restored = prevStatus
            if restored.lastSyncStatus == .syncing {
                restored.lastSyncStatus = (restored.lastSyncAt ?? 0) > 0 ? .ok : .idle
            }
            status = restored
            try? store.saveSyncStatus(restored)
        }
    }

}
