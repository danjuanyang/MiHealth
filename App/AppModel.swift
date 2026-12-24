import Foundation
import Observation
import MiHealthCore

/// 应用全局状态模型（@MainActor）：持有本地 SQLite 存储、小米凭证与同步调度，
/// 并向四个标签页提供已计算好的今日 / 趋势数据。
@MainActor
@Observable
final class AppModel {
    // MARK: - 存储与凭证

    let store: HealthStore
    private let keychain: KeychainStore
    private static let credentialAccount = "mi_credentials"
    /// 登录挑战归属标识（本机单一用户，与原项目默认用户 ID 语义一致，跨登录保持不变）。
    private static let authOwnerId = "local"

    private(set) var profile: UserProfileSettings
    private(set) var syncStatus: SyncStatusInfo
    private(set) var credentials: MiCredentials?
    private(set) var miUserId: String?

    var connected: Bool { credentials != nil }

    // MARK: - 日期与数据

    let timeZone: String = TimeZone.current.identifier
    private(set) var todayDate: String
    var selectedDate: String

    private(set) var overview: DailyOverview?
    private(set) var trends: TrendsResponse?
    private(set) var days: Int = 7
    private(set) var trendsLoading = false
    private(set) var overviewLoading = false

    // MARK: - 同步/登录 UI 状态

    /// 是否正在执行任一同步（含后台初始同步）。
    private(set) var isSyncing = false
    /// 两阶段初始同步期间显示的顶部横幅文案（nil 表示不显示）。
    private(set) var syncBanner: String?
    private(set) var loginBusy = false
    private(set) var regionBusy = false
    private(set) var lastSyncMessage: String?
    private(set) var syncError: String?

    // MARK: - 内部调度状态

    private var credEpoch = 0
    private var activeSyncTask: Task<SyncSummary, Error>?
    private var activeSyncToken: UUID?
    private var activeSyncScope: (days: Int, incremental: Bool) = (0, false)
    private var initialSyncUserId: String?
    private var timerTask: Task<Void, Never>?
    private var didRecoverStale = false

    /// 天气粗定位开关状态（SET-04）：仅当用户主动开启时才请求一次粗略位置。
    var weatherBusy = false
    var weatherError: String?

    // MARK: - 初始化

    init() {
        let fm = FileManager.default
        let baseURL = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.temporaryDirectory
        let dir = baseURL.appendingPathComponent("MiHealth", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let dbURL = dir.appendingPathComponent("mihealth.sqlite")
        if let opened = try? HealthStore(path: dbURL.path) {
            store = opened
        } else {
            store = (try? HealthStore.inMemory()) ?? {
                // 极端情况下内存库失败：使用临时文件。
                try! HealthStore(path: NSTemporaryDirectory() + "mihealth-fallback.sqlite")
            }()
        }
        keychain = KeychainStore()
        let nowIso = TimeSupport.todayIso(timeZone: TimeZone.current.identifier)
        todayDate = nowIso
        selectedDate = nowIso
        profile = (try? store.getUserProfile()) ?? defaultUserProfile
        syncStatus = (try? store.getSyncStatus()) ?? emptySyncStatus

        // 读取钥匙串凭证（仅本机、不进入备份）。
        if let raw = try? keychain.get(Self.credentialAccount),
           let data = raw.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(MiCredentials.self, from: data) {
            credentials = decoded
            miUserId = decoded.userId
        } else {
            miUserId = try? store.getLastMiUserId()
        }

        AppModel.setCurrentEpoch(credEpoch)
        recoverStaleSyncIfNeeded()
        reloadOverview()
        reloadTrends()
        startScheduler()
        Task { [weak self] in
            await self?.runDueSyncsIfNeeded()
        }
    }

    // MARK: - 存储读写辅助

    private func recoverStaleSyncIfNeeded() {
        guard !didRecoverStale else { return }
        didRecoverStale = true
        let recovered = SyncPolicy.recoverStaleSyncStatus(prev: syncStatus)
        if recovered != syncStatus {
            syncStatus = recovered
            try? store.saveSyncStatus(recovered)
        }
    }

    private func saveCredentials(_ creds: MiCredentials, persistStableDeviceId: Bool) {
        if let data = try? JSONEncoder().encode(creds), let text = String(data: data, encoding: .utf8) {
            try? keychain.set(text, for: Self.credentialAccount)
        }
        if persistStableDeviceId, !creds.deviceId.isEmpty {
            try? store.setKv("mi_device_id", creds.deviceId)
        }
        if !creds.userId.isEmpty {
            try? store.setLastMiUserId(creds.userId)
        }
        credentials = creds
        miUserId = creds.userId
    }

    private func loadStableDeviceId() -> String? {
        guard let value = try? store.getKv("mi_device_id") else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    // MARK: - 数据计算

    func refreshTodayIfNeeded() {
        let nowIso = TimeSupport.todayIso(timeZone: timeZone)
        if nowIso != todayDate {
            let wasToday = selectedDate == todayDate
            todayDate = nowIso
            if wasToday { selectedDate = nowIso }
        }
    }

    func reloadOverview() {
        refreshTodayIfNeeded()
        let date = selectedDate
        let tz = timeZone
        let nowSec = Int(Date().timeIntervalSince1970)
        let storeRef = store
        overviewLoading = true
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                try? DailyOverviewAnalytics.build(storeRef, targetDate: date, timeZone: tz, nowSec: nowSec)
            }.value
            guard let self else { return }
            self.overviewLoading = false
            if self.selectedDate == date {
                self.overview = result
            }
        }
    }

    func reloadTrends() {
        refreshTodayIfNeeded()
        let endDate = todayDate
        let tz = timeZone
        let nowSec = Int(Date().timeIntervalSince1970)
        let requestedDays = days
        let storeRef = store
        trendsLoading = true
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                try? TrendsAnalytics.build(storeRef, days: Double(requestedDays), endDate: endDate, timeZone: tz, nowSec: nowSec)
            }.value
            guard let self else { return }
            if self.days == requestedDays {
                self.trendsLoading = false
                self.trends = result
            }
        }
    }

    func selectDate(_ date: String) {
        refreshTodayIfNeeded()
        let target = date > todayDate ? todayDate : date
        guard target != selectedDate else { return }
        selectedDate = target
        reloadOverview()
    }

    func shiftSelectedDate(_ delta: Int) {
        refreshTodayIfNeeded()
        let next = TimeSupport.shiftIsoDate(selectedDate, deltaDays: delta)
        if delta > 0 && next > todayDate { return }
        selectDate(next)
    }

    func setDays(_ newDays: Int) {
        guard days != newDays else { return }
        days = newDays
        reloadTrends()
    }

    func refreshAllAfterDataChange() {
        reloadOverview()
        reloadTrends()
    }

    // MARK: - 个人资料

    func updateProfile(_ patch: UserProfilePatch) throws {
        let updated = try store.saveUserProfile(patch)
        profile = updated
        scheduleTimerTickIfNeeded()
        refreshAllAfterDataChange()
    }

    // MARK: - 同步调度

    private func startScheduler() {
        timerTask?.cancel()
        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                if Task.isCancelled { break }
                await self?.runDueSyncsIfNeeded()
            }
        }
    }

    /// 设定修改后（如自动同步间隔）立即按新周期重排计时。
    private func scheduleTimerTickIfNeeded() {
        // 定时循环每分钟自然重读 profile；无需重建。
    }

    func runDueSyncsIfNeeded() {
        refreshTodayIfNeeded()
        guard connected, !isSyncing, initialSyncUserId == nil else { return }
        let interval = profile.syncIntervalMinutes
        guard interval > 0 else { return }
        let nowSec = Int(Date().timeIntervalSince1970)
        let due = SyncPolicy.isScheduledSyncDue(
            SyncPolicy.ScheduledSyncDueParams(
                intervalMinutes: interval,
                lastSyncAt: syncStatus.lastSyncAt,
                lastAttemptAt: syncStatus.lastAttemptAt,
                lastSyncStatus: syncStatus.lastSyncStatus,
                consecutiveFailures: syncStatus.consecutiveFailures ?? 0,
                authExpired: syncStatus.authExpired ?? false,
                nowSec: nowSec
            )
        )
        guard due else { return }
        Task { [weak self] in
            _ = try? await self?.syncNow(days: 7, incremental: true, userInitiated: false)
        }
    }

    /// 从上次同步点增量拉取（或全量补拉）数据；并发调用按覆盖范围合并。
    @discardableResult
    func syncNow(days requestedDays: Int, incremental: Bool, userInitiated: Bool = true) async throws -> SyncSummary {
        let clampedDays = min(90, max(1, Int(JsMath.round(Double(requestedDays)))))
        let expectedEpoch = credEpoch
        if userInitiated {
            syncError = nil
        }

        // 若有同 epoch 且覆盖范围足够的进行中同步，直接复用。
        if let existing = activeSyncTask {
            let existingCovers = activeSyncScope.days >= clampedDays
                && (!activeSyncScope.incremental || incremental)
            if existingCovers {
                return try await existing.value
            }
            _ = try? await existing.value
        }

        // 等待上一次同步结束（上面已 await）；重新检查登录状态与 epoch。
        guard expectedEpoch == credEpoch, let creds = credentials else {
            throw AuthError.message("Mi Fitness account is not connected.")
        }

        let token = UUID()
        activeSyncToken = token
        let task = Task<SyncSummary, Error> { [weak self] in
            guard let self else { return SyncSummary() }
            return try await self.executeSync(
                creds: creds,
                days: clampedDays,
                incremental: incremental,
                expectedEpoch: expectedEpoch
            )
        }
        activeSyncTask = task
        activeSyncScope = (clampedDays, incremental)
        isSyncing = true
        defer {
            if activeSyncToken == token {
                activeSyncTask = nil
                activeSyncToken = nil
                activeSyncScope = (0, false)
                isSyncing = initialSyncUserId != nil
            }
        }
        do {
            let result = try await task.value
            return result
        } catch {
            if userInitiated {
                syncError = Self.errorMessage(error)
            }
            throw error
        }
    }

    private func executeSync(
        creds: MiCredentials,
        days: Int,
        incremental: Bool,
        expectedEpoch: Int
    ) async throws -> SyncSummary {
        let storeRef = store
        let tz = timeZone
        let attemptAt = Int(Date().timeIntervalSince1970)
        let prevStatus = syncStatus
        let sinceSec: Int? = (incremental && (prevStatus.lastSyncAt ?? 0) > 0 && prevStatus.lastSyncStatus == .ok)
            ? prevStatus.lastSyncAt
            : nil
        let lastHrDataSec: Int? = sinceSec != nil ? (try? storeRef.getLatestHeartRateTimestamp()) : nil

        var syncingStatus = prevStatus
        syncingStatus.lastSyncStatus = .syncing
        syncingStatus.lastSyncError = nil
        syncingStatus.lastAttemptAt = attemptAt
        syncStatus = syncingStatus
        try? storeRef.saveSyncStatus(syncingStatus)
        isSyncing = true

        let epoch = expectedEpoch
        let keychainRef = keychain
        let options = PullSyncOptions(
            sinceSec: sinceSec,
            lastHrDataSec: lastHrDataSec,
            knownDeviceModel: prevStatus.deviceModel,
            onCredentialsRefreshed: { refreshed in
                // 仅当同步未被登出/切换区域/重新登录作废时落盘。
                guard AppModel.currentEpochMatches(epoch) else { return }
                if let data = try? JSONEncoder().encode(refreshed),
                   let text = String(data: data, encoding: .utf8) {
                    try? keychainRef.set(text, for: AppModel.credentialAccount)
                }
                try? storeRef.setLastMiUserId(refreshed.userId)
            }
        )

        do {
            let pull = try await pullMiFitnessWithAutoRefresh(
                creds: creds,
                days: days,
                timeZone: tz,
                options: options,
                refreshSession: { current, transport in
                    try await refreshSession(current, transport)
                },
                nowSec: Int(Date().timeIntervalSince1970)
            )

            guard expectedEpoch == credEpoch else {
                return SyncSummary()
            }

            let batch = pull.batch
            let hrvCount = batch.sleep.filter { $0.avgHrvMs != nil }.count
            var result = SyncSummary()
            result.heartRate = batch.heartRate.count
            result.restingHr = batch.restingHr.count
            result.sleep = batch.sleep.count
            result.spo2 = batch.spo2.count
            result.steps = batch.steps.count
            result.calories = batch.calories.count
            result.workouts = batch.workouts.count
            result.stress = batch.stress.count
            result.hrvSessionsFound = hrvCount

            let nowDone = Int(Date().timeIntervalSince1970)
            let hasPartialFailures = !batch.failedStreams.isEmpty
            var doneStatus = prevStatus
            doneStatus.lastSyncAt = hasPartialFailures ? prevStatus.lastSyncAt : nowDone
            doneStatus.lastSyncStatus = .ok
            doneStatus.lastSyncError = nil
            doneStatus.lastAttemptAt = attemptAt
            doneStatus.consecutiveFailures = hasPartialFailures ? (prevStatus.consecutiveFailures ?? 0) + 1 : 0
            doneStatus.authExpired = false
            doneStatus.deviceModel = batch.deviceModel ?? prevStatus.deviceModel
            var counts = SyncLastCounts()
            counts.heartRate = result.heartRate
            counts.restingHr = result.restingHr
            counts.sleep = result.sleep
            counts.spo2 = result.spo2
            counts.steps = result.steps
            counts.calories = result.calories
            counts.workouts = result.workouts
            counts.stress = result.stress
            doneStatus.lastCounts = counts

            // 提交批次（数据 + 状态）并保留策略清理，放在后台避免阻塞主线程。
            let commitError: String? = await Task.detached(priority: .utility) {
                do {
                    _ = try storeRef.upsertBatch(batch, timeZone: tz)
                    try storeRef.saveSyncStatus(doneStatus)
                    try? storeRef.pruneOldData(timeZone: tz)
                    return nil
                } catch {
                    return Self.errorMessage(error)
                }
            }.value

            if let commitError {
                throw AuthError.message(commitError)
            }

            syncStatus = doneStatus
            if pull.credentialsUpdated {
                let updated = pull.credentials
                saveCredentials(updated, persistStableDeviceId: false)
            }
            AppModel.setCurrentEpoch(expectedEpoch)
            refreshAllAfterDataChange()
            return result
        } catch {
            if expectedEpoch == credEpoch {
                let message = Self.errorMessage(error)
                var errorStatus = prevStatus
                errorStatus.lastSyncStatus = .error
                errorStatus.lastSyncError = message
                errorStatus.lastAttemptAt = attemptAt
                errorStatus.consecutiveFailures = (prevStatus.consecutiveFailures ?? 0) + 1
                errorStatus.authExpired = Self.isAuthExpired(error)
                syncStatus = errorStatus
                try? storeRef.saveSyncStatus(errorStatus)
            }
            throw error
        }
    }

    /// 两阶段初始同步：先快速同步 3 天，再后台补全 60 天基线。
    private func runInitialSync() {
        guard let creds = credentials else { return }
        let userId = creds.userId
        let epoch = credEpoch
        initialSyncUserId = userId
        isSyncing = true
        syncBanner = Copy.syncBannerQuick
        Task { [weak self] in
            guard let self else { return }
            defer {
                if self.initialSyncUserId == userId && self.credEpoch == epoch {
                    self.initialSyncUserId = nil
                    self.isSyncing = self.activeSyncTask != nil
                    self.syncBanner = nil
                }
            }
            do {
                _ = try await self.syncNow(days: 3, incremental: false, userInitiated: false)
            } catch {
                return
            }
            guard self.credEpoch == epoch, self.credentials != nil else { return }
            self.syncBanner = Copy.syncBannerBackfill
            _ = try? await self.syncNow(days: 60, incremental: false, userInitiated: false)
        }
    }

    // MARK: - 登录 / 登出 / 区域切换

    /// 密码登录（含图形验证码挑战）。
    func signIn(email: String, password: String, captcha: PasswordCaptchaAnswer?) async throws -> PasswordLoginOutcome {
        loginBusy = true
        defer { loginBusy = false }
        let existingDeviceId = loadStableDeviceId()
        let challengeStore = defaultAuthChallengeStore
        let scope = AuthSessionScopeOptions(ownerId: AppModel.authOwnerId, store: challengeStore)
        let outcome = try await loginWithPassword(
            email,
            password,
            existingDeviceId,
            captcha,
            nil,
            scope
        )
        if case .success(let creds) = outcome {
            try await completeMiLogin(creds)
        }
        return outcome
    }

    /// 邮箱/短信验证码完成登录。
    func verifyOtp(challengeId: String, code: String) async throws {
        loginBusy = true
        defer { loginBusy = false }
        let challengeStore = defaultAuthChallengeStore
        let scope = AuthSessionScopeOptions(ownerId: AppModel.authOwnerId, store: challengeStore)
        let creds = try await verifyEmailOtp(challengeId, code, nil, scope)
        try await completeMiLogin(creds)
    }

    /// 重新发送或切换验证码通道。
    func resendOtp(challengeId: String, channel: OtpChannel?, captchaCode: String?) async throws -> SendOtpResult {
        loginBusy = true
        defer { loginBusy = false }
        return try await sendOtp(
            challengeId,
            nil,
            SendOtpOptions(
                channel: channel,
                captchaCode: captchaCode,
                ownerId: AppModel.authOwnerId,
                store: defaultAuthChallengeStore
            )
        )
    }

    private func completeMiLogin(_ creds: MiCredentials) async throws {
        let transport = URLSessionMiHttpTransport()
        let region = await discoverRegion(creds, transport: transport)
        var saved = creds
        saved.region = region
        if let data = try? JSONEncoder().encode(saved), let text = String(data: data, encoding: .utf8) {
            try? keychain.set(text, for: Self.credentialAccount)
        }

        let prevMiUserId: String? = (try? store.getLastMiUserId()) ?? nil
        let switched = prevMiUserId != nil
            && !saved.userId.isEmpty
            && prevMiUserId != saved.userId

        invalidateInFlightSync()
        if switched {
            try? store.clearHealthMetrics()
            syncStatus = emptySyncStatus
            try? store.saveSyncStatus(emptySyncStatus)
        }
        saveCredentials(saved, persistStableDeviceId: !switched)
        if switched {
            try? store.setKv("mi_device_id", "")
        }
        let resetStatus = SyncPolicy.buildAuthResetSyncStatus(prev: switched ? emptySyncStatus : syncStatus)
        syncStatus = resetStatus
        try? store.saveSyncStatus(resetStatus)
        lastSyncMessage = Copy.loginSuccessQuickSync
        syncError = nil
        refreshAllAfterDataChange()
        runInitialSync()
    }

    /// 断开小米账号（保留本地健康数据；清除钥匙串凭证）。
    func logout() {
        invalidateInFlightSync()
        _ = cancelAuthChallengesForOwner(AppModel.authOwnerId, store: defaultAuthChallengeStore)
        // 在删除凭证前回填 last_mi_user_id，保证后续换绑不同账号时仍能识别切换。
        let existingLast: String? = (try? store.getLastMiUserId()) ?? nil
        if existingLast == nil, let uid = credentials?.userId, !uid.isEmpty {
            try? store.setLastMiUserId(uid)
        }
        if syncStatus.lastSyncStatus == .syncing {
            var idle = syncStatus
            idle.lastSyncStatus = .idle
            syncStatus = idle
            try? store.saveSyncStatus(idle)
        }
        try? keychain.delete(Self.credentialAccount)
        credentials = nil
        initialSyncUserId = nil
        isSyncing = false
        syncBanner = nil
        syncError = nil
        lastSyncMessage = nil
        miUserId = try? store.getLastMiUserId()
    }

    /// 切换区域节点；会重置增量游标并让下一次同步从新分片全量拉取。
    func changeRegion(_ rawRegion: String) async throws -> String {
        let region = rawRegion.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let current = credentials else {
            throw AuthError.message("Mi Fitness account is not connected.")
        }
        guard allMiRegions.contains(region) else {
            throw AuthError.message("Invalid region. Expected one of: \(allMiRegions.joined(separator: ", "))")
        }
        regionBusy = true
        defer { regionBusy = false }
        invalidateInFlightSync()
        var updated = current
        updated.region = region
        saveCredentials(updated, persistStableDeviceId: false)
        let prevDevice = syncStatus.deviceModel
        let reset = SyncStatusInfo(lastSyncStatus: .idle, deviceModel: prevDevice)
        syncStatus = reset
        try? store.saveSyncStatus(reset)
        let host = miHealthHost(region)
        lastSyncMessage = Copy.fill(Copy.regionUpdatedMsg, ["host": host])
        refreshAllAfterDataChange()
        return host
    }

    /// 清除本地健康缓存（保留小米账号连接）。
    func clearLocalCache() throws {
        try store.clearHealthMetrics()
        syncStatus = emptySyncStatus
        lastSyncMessage = Copy.clearLocalCacheDone
        refreshAllAfterDataChange()
    }

    private func invalidateInFlightSync() {
        credEpoch += 1
        AppModel.setCurrentEpoch(credEpoch)
        activeSyncTask?.cancel()
        activeSyncTask = nil
        activeSyncScope = (0, false)
        initialSyncUserId = nil
        isSyncing = false
        syncBanner = nil
        lastSyncMessage = nil
    }

    // MARK: - 同步结果文案

    func consumeSyncMessage(for result: SyncSummary) {
        lastSyncMessage = Copy.fill(Copy.syncedSummaryMsg, [
            "hr": "\(result.heartRate)",
            "sleep": "\(result.sleep)",
            "hrv": "\(result.hrvSessionsFound)",
            "rhr": "\(result.restingHr)",
            "spo2": "\(result.spo2)",
        ])
    }

    // MARK: - 跨线程 epoch 守卫

    private static let epochLock = NSLock()
    nonisolated(unsafe) private static var sharedEpoch = 0

    nonisolated static func currentEpochMatches(_ epoch: Int) -> Bool {
        epochLock.lock()
        defer { epochLock.unlock() }
        return sharedEpoch == epoch
    }

    nonisolated static func setCurrentEpoch(_ epoch: Int) {
        epochLock.lock()
        sharedEpoch = epoch
        epochLock.unlock()
    }

    // MARK: - 错误辅助

    nonisolated static func errorMessage(_ error: Error) -> String {
        if let auth = error as? AuthError { return auth.message }
        if let expired = error as? MiAuthExpiredError { return expired.message }
        if let engine = error as? SyncEngineError { return engine.description }
        if let http = error as? MiHttpError { return http.description }
        return (error as NSError).localizedDescription
    }

    nonisolated static func isAuthExpired(_ error: Error) -> Bool {
        error is MiAuthExpiredError
    }
}


/// App 侧的同步结果摘要（核心模块的 `SyncResult` 不暴露公开构造器）。
struct SyncSummary: Sendable, Equatable {
    var heartRate = 0
    var restingHr = 0
    var sleep = 0
    var spo2 = 0
    var steps = 0
    var calories = 0
    var workouts = 0
    var stress = 0
    var hrvSessionsFound = 0
}
