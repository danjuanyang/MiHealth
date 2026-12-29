import Foundation
import XCTest
@testable import MiHealth

/// 任务 17：SettingsViewModel 档案保存回退、退出登录清理、通知 / HealthKit 开关持久化与错误映射。
@MainActor
final class SettingsViewModelTests: XCTestCase {
    private let tz = "Asia/Taipei"

    private func makeDefaults() -> UserDefaults {
        let name = "SettingsViewModelTests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    private nonisolated static func makeTransport() -> MiDataMockTransport {
        MiDataMockTransport { _ in
            MiHttpResponse(status: 200, ok: true, headers: [:], setCookies: [], text: "{}", bytes: nil)
        }
    }

    /// 内存库 + mock 调度器 / 通知 / HealthKit 的隔离容器（不触碰真实系统服务）。
    private func makeContainer(
        notifClient: MockNotificationCenterClient = MockNotificationCenterClient(),
        hkClient: MockHealthKitClient = MockHealthKitClient(),
        defaults: UserDefaults? = nil,
        credentials: CredentialStoring = InMemoryCredentialStore()
    ) throws -> AppContainer {
        let db = try HealthDatabase(path: ":memory:")
        let suite = defaults ?? makeDefaults()
        return AppContainer(
            database: db,
            credentials: credentials,
            transport: Self.makeTransport(),
            notifications: NotificationService(client: notifClient, defaults: suite),
            healthKit: HealthKitService(client: hkClient, defaults: suite),
            backgroundSyncScheduler: MockBGTaskScheduler(),
            timeZone: { "Asia/Taipei" }
        )
    }

    /// 旧同步状态样例（已成功同步过，带游标 / 次数），用于验证清空健康指标重置游标。
    private func makeSyncedStatus(ts: Int) -> SyncStatusInfo {
        var status = SyncStatusInfo.empty
        status.lastSyncAt = ts - 3600
        status.lastAttemptAt = ts
        status.lastSyncStatus = .error
        status.lastSyncError = "网络连接失败，请检查网络后重试"
        status.consecutiveFailures = 2
        status.authExpired = false
        return status
    }

    private func sampleBatch(ts: Int, date: String) -> ParsedSyncBatch {
        ParsedSyncBatch(
            heartRate: [HeartRateSample(timestamp: ts, bpm: 72, source: "heart_rate", tzOffsetMin: nil)],
            restingHr: [RestingHrSample(timestamp: ts, date: date, bpm: 55, tzOffsetMin: nil)],
            sleep: [],
            spo2: [SpO2Sample(timestamp: ts, value: 97, tzOffsetMin: nil)],
            steps: [StepsRecord(timestamp: ts, steps: 1200, tzOffsetMin: nil)],
            calories: [CaloriesRecord(timestamp: ts, calories: 80, tzOffsetMin: nil)],
            workouts: [],
            stress: [StressSample(timestamp: ts, value: 30, source: "autonomic", tzOffsetMin: nil)]
        )
    }

    // MARK: - 1. 档案越界字段回退

    func test_saveProfile_outOfRangeFallsBack() async throws {
        let container = try makeContainer()
        let vm = SettingsViewModel()
        await vm.refresh(container: container)
        let defaults = UserProfileSettings.defaultProfile
        XCTAssertEqual(vm.profile.age, defaults.age)
        XCTAssertNil(vm.profile.heightCm)

        // 先写入合法值
        var valid = UserProfilePatch()
        valid.age = 42
        valid.heightCm = .value(175)
        valid.weightKg = .value(68.5)
        valid.customMaxHr = .value(185)
        await vm.saveProfile(valid, container: container)
        XCTAssertEqual(vm.profile.age, 42)
        XCTAssertEqual(vm.profile.heightCm, 175)
        XCTAssertEqual(vm.profile.weightKg ?? 0, 68.5, accuracy: 1e-9)
        XCTAssertEqual(vm.profile.customMaxHr, 185)

        // 越界：age 999、height 50 保留旧值；weight 999 保留旧值；customMaxHr 300 保留旧值
        var invalid = UserProfilePatch()
        invalid.age = 999
        invalid.heightCm = .value(50)
        invalid.weightKg = .value(999)
        invalid.customMaxHr = .value(300)
        await vm.saveProfile(invalid, container: container)
        XCTAssertEqual(vm.profile.age, 42)
        XCTAssertEqual(vm.profile.heightCm, 175)
        XCTAssertEqual(vm.profile.weightKg ?? 0, 68.5, accuracy: 1e-9)
        XCTAssertEqual(vm.profile.customMaxHr, 185)

        let stored = container.store.getUserProfile()
        XCTAssertEqual(stored.age, 42)
        XCTAssertEqual(stored.heightCm, 175)
        XCTAssertEqual(stored.weightKg ?? 0, 68.5, accuracy: 1e-9)
        XCTAssertEqual(stored.customMaxHr, 185)

        // 空值：customMaxHr .null → nil
        var clear = UserProfilePatch()
        clear.customMaxHr = .null
        await vm.saveProfile(clear, container: container)
        XCTAssertNil(vm.profile.customMaxHr)
        XCTAssertNil(container.store.getUserProfile().customMaxHr)
    }

    // MARK: - 2. stepGoal 修改持久化

    func test_stepGoalPersists() async throws {
        let container = try makeContainer()
        let vm = SettingsViewModel()
        await vm.refresh(container: container)

        var patch = UserProfilePatch()
        patch.stepGoal = 12000
        patch.baseSleepNeedMin = 480
        patch.sex = "female"
        await vm.saveProfile(patch, container: container)

        XCTAssertEqual(vm.profile.stepGoal, 12000)
        XCTAssertEqual(container.store.getUserProfile().stepGoal, 12000)
        XCTAssertEqual(container.store.getUserProfile().baseSleepNeedMin, 480)
        XCTAssertEqual(container.store.getUserProfile().sex, "female")

        // 越界步数目标不生效
        var bad = UserProfilePatch()
        bad.stepGoal = 999999
        await vm.saveProfile(bad, container: container)
        XCTAssertEqual(vm.profile.stepGoal, 12000)
        XCTAssertEqual(container.store.getUserProfile().stepGoal, 12000)

        // 新 ViewModel 刷新后可读回
        let vm2 = SettingsViewModel()
        await vm2.refresh(container: container)
        XCTAssertEqual(vm2.profile.stepGoal, 12000)
        XCTAssertEqual(vm2.profile.baseSleepNeedMin, 480)
    }

    // MARK: - 3. 退出登录清空凭据与健康指标

    func test_logoutClearsCredentialsAndHealthMetrics() async throws {
        let container = try makeContainer()
        let creds = MiCredentials(
            userId: "1234567890",
            ssecurity: "ssec",
            serviceToken: "svc",
            passToken: "pt",
            deviceId: "dev-test",
            region: "sg",
            cUserId: "c1"
        )
        try container.credentials.saveCredentials(creds, persistStableDeviceId: true)
        XCTAssertNotNil(container.credentials.getStableDeviceId())

        let ts = 1_781_519_400
        _ = try container.store.upsertBatch(sampleBatch(ts: ts, date: "2026-06-15"), timeZone: tz)
        var status = SyncStatusInfo.empty
        status.lastSyncAt = ts
        status.lastSyncStatus = .ok
        try container.store.saveSyncStatus(status)
        XCTAssertFalse(container.store.getStepsByDateRange("2026-06-15", "2026-06-15").isEmpty)
        XCTAssertFalse(container.store.getHeartRateByDateRange("2026-06-15", "2026-06-15").isEmpty)

        let vm = SettingsViewModel()
        await vm.refresh(container: container)
        XCTAssertTrue(vm.miConnected)
        XCTAssertEqual(vm.miUserId, "1234567890")
        XCTAssertTrue(vm.miUserId != nil)

        vm.logout(container: container)

        XCTAssertNil(container.credentials.loadCredentials())
        XCTAssertFalse(vm.miConnected)
        XCTAssertNil(vm.miUserId)
        XCTAssertEqual(container.syncManager.status, .empty)
        XCTAssertEqual(try container.store.getSyncStatus(), .empty)
        XCTAssertEqual(container.store.getStepsByDateRange("2026-06-15", "2026-06-15"), [:])
        XCTAssertEqual(container.store.getHeartRateByDateRange("2026-06-15", "2026-06-15"), [:])
        XCTAssertEqual(container.store.getSpO2ByDateRange("2026-06-15", "2026-06-15"), [:])
        XCTAssertEqual(container.store.getStressByDateRange("2026-06-15", "2026-06-15"), [:])
        XCTAssertEqual(container.store.getCaloriesByDateRange("2026-06-15", "2026-06-15"), [:])
        // 退出登录刻意保留稳定 deviceId 供重新登录复用
        XCTAssertEqual(container.credentials.getStableDeviceId(), "dev-test")
        // 个人资料不受退出影响
        XCTAssertEqual(container.store.getUserProfile(), .defaultProfile)
    }

    // MARK: - 4. 清空全部数据（含账号）

    func test_clearAllData_clearsCredentialsAndStableDeviceId() async throws {
        let container = try makeContainer()
        let creds = MiCredentials(
            userId: "1234567890", ssecurity: "ssec", serviceToken: "svc",
            passToken: "pt", deviceId: "dev-test", region: "sg", cUserId: nil
        )
        try container.credentials.saveCredentials(creds, persistStableDeviceId: true)
        let ts = 1_781_519_400
        _ = try container.store.upsertBatch(sampleBatch(ts: ts, date: "2026-06-15"), timeZone: tz)

        let vm = SettingsViewModel()
        await vm.refresh(container: container)
        XCTAssertTrue(vm.miConnected)

        vm.clearAllData(container: container)

        XCTAssertNil(container.credentials.loadCredentials())
        XCTAssertNil(container.credentials.getStableDeviceId())
        XCTAssertFalse(vm.miConnected)
        XCTAssertEqual(container.store.getStepsByDateRange("2026-06-15", "2026-06-15"), [:])
        XCTAssertEqual(try container.store.getSyncStatus(), .empty)
    }

    // MARK: - 5. 清空健康指标（保留账号与资料）

    func test_clearHealthMetrics_keepsProfileAndCredentials() async throws {
        let container = try makeContainer()
        let creds = MiCredentials(
            userId: "1234567890", ssecurity: "ssec", serviceToken: "svc",
            passToken: "pt", deviceId: "dev-test", region: "sg", cUserId: nil
        )
        try container.credentials.saveCredentials(creds, persistStableDeviceId: true)
        var patch = UserProfilePatch()
        patch.stepGoal = 10000
        _ = try container.store.saveUserProfile(patch)
        let ts = 1_781_519_400
        _ = try container.store.upsertBatch(sampleBatch(ts: ts, date: "2026-06-15"), timeZone: tz)
        // 预置旧同步游标 / 失败计数 / 上次账号，清空后应一并重置。
        let oldStatus = makeSyncedStatus(ts: ts)
        try container.store.saveSyncStatus(oldStatus)
        try container.store.setLastMiUserId("1234567890")
        container.syncManager.recoverOnLaunch()
        XCTAssertNotEqual(try container.store.getSyncStatus(), .empty)

        let vm = SettingsViewModel()
        await vm.refresh(container: container)
        let before = container.syncManager.dataVersion

        let ok = vm.clearHealthMetrics(container: container)
        XCTAssertTrue(ok)

        XCTAssertEqual(container.store.getStepsByDateRange("2026-06-15", "2026-06-15"), [:])
        XCTAssertNotNil(container.credentials.loadCredentials())
        XCTAssertEqual(container.credentials.loadCredentials()?.userId, "1234567890")
        XCTAssertEqual(container.store.getUserProfile().stepGoal, 10000)
        XCTAssertGreaterThan(container.syncManager.dataVersion, before)
        // 同步游标 / 状态 / 上次账号重置为「未同步」，下次同步会重新拉取历史数据。
        let cleared = try container.store.getSyncStatus()
        XCTAssertEqual(cleared, SyncStatusInfo.empty)
        XCTAssertNil(cleared.lastSyncAt)
        XCTAssertEqual(cleared.lastSyncStatus, .idle)
        XCTAssertEqual(container.syncManager.status, .empty)
        XCTAssertNil(try container.store.getLastMiUserId())
    }

    // MARK: - 6. 通知 / HealthKit 开关持久化

    func test_notificationsTogglePersists() async throws {
        let suite = makeDefaults()
        let client = MockNotificationCenterClient()
        let container = try makeContainer(notifClient: client, defaults: suite)
        let vm = SettingsViewModel()
        await vm.refresh(container: container)
        XCTAssertFalse(vm.notificationsEnabled)
        XCTAssertFalse(container.notifications.isEnabled)

        await vm.setNotificationsEnabled(true, container: container)
        XCTAssertTrue(container.notifications.isEnabled)
        XCTAssertTrue(vm.notificationsEnabled)
        // 开启时请求系统授权
        XCTAssertEqual(client.authRequests.count, 1)

        // 同一 UserDefaults suite 新建服务仍为开启
        let reloaded = NotificationService(client: MockNotificationCenterClient(), defaults: suite)
        XCTAssertTrue(reloaded.isEnabled)

        await vm.setNotificationsEnabled(false, container: container)
        XCTAssertFalse(container.notifications.isEnabled)
        XCTAssertFalse(vm.notificationsEnabled)
        let offReloaded = NotificationService(client: MockNotificationCenterClient(), defaults: suite)
        XCTAssertFalse(offReloaded.isEnabled)
        // 关闭不会再次请求授权
        XCTAssertEqual(client.authRequests.count, 1)
    }

    func test_healthKitTogglePersists() async throws {
        let suite = makeDefaults()
        let hkClient = MockHealthKitClient()
        let container = try makeContainer(hkClient: hkClient, defaults: suite)
        let vm = SettingsViewModel()
        await vm.refresh(container: container)
        XCTAssertFalse(vm.healthKitEnabled)
        // 未授权 mock（authorizedTypes 为空）→ 未授权
        XCTAssertFalse(vm.healthKitAuthorized)
        XCTAssertTrue(vm.healthDataAvailable)

        // 授权后开启开关：请求授权并刷新授权状态（全部 8 个类型授权才算已授权）。
        hkClient.authorizedTypes = Set(HealthKitService.shareTypes.map { $0.identifier })
        await vm.setHealthKitEnabled(true, container: container)
        XCTAssertTrue(container.healthKit.isEnabled)
        XCTAssertTrue(vm.healthKitEnabled)
        XCTAssertNotNil(hkClient.authRequestedTypes)
        XCTAssertEqual(hkClient.authRequestedTypes, HealthKitService.shareTypes)
        XCTAssertTrue(vm.healthKitAuthorized)

        // 同一 UserDefaults suite 新建服务仍为开启
        let reloaded = HealthKitService(client: MockHealthKitClient(), defaults: suite)
        XCTAssertTrue(reloaded.isEnabled)

        await vm.setHealthKitEnabled(false, container: container)
        XCTAssertFalse(container.healthKit.isEnabled)
        XCTAssertFalse(vm.healthKitEnabled)
        let offReloaded = HealthKitService(client: MockHealthKitClient(), defaults: suite)
        XCTAssertFalse(offReloaded.isEnabled)
    }

    func test_healthKit_unavailableDevice_showsUnavailableState() async throws {
        let hkClient = MockHealthKitClient()
        hkClient.availability = false
        hkClient.authorizedTypes = [HealthKitService.heartRateType.identifier]
        let container = try makeContainer(hkClient: hkClient)
        let vm = SettingsViewModel()
        await vm.refresh(container: container)
        XCTAssertFalse(vm.healthDataAvailable)
        XCTAssertFalse(vm.healthKitAuthorized)

        await vm.setHealthKitEnabled(true, container: container)
        XCTAssertTrue(container.healthKit.isEnabled)
        XCTAssertFalse(vm.healthKitAuthorized)
        // 不可用时不请求授权
        XCTAssertNil(hkClient.authRequestedTypes)
    }

    func test_healthKitAuthorized_requiresAllShareTypes() async throws {
        let hkClient = MockHealthKitClient()
        let container = try makeContainer(hkClient: hkClient)
        let vm = SettingsViewModel()

        // 仅授权心率 1 个类型：不视为已授权（授权状态显示未授权）。
        hkClient.authorizedTypes = [HealthKitService.heartRateType.identifier]
        await vm.setHealthKitEnabled(true, container: container)
        XCTAssertTrue(vm.healthKitEnabled)
        XCTAssertFalse(vm.healthKitAuthorized)
        XCTAssertFalse(container.healthKit.isAuthorized)

        // 全部 8 个类型授权后刷新：已授权。
        hkClient.authorizedTypes = Set(HealthKitService.shareTypes.map { $0.identifier })
        await vm.refresh(container: container)
        XCTAssertTrue(vm.healthKitAuthorized)
        XCTAssertTrue(container.healthKit.isAuthorized)
    }

    // MARK: - 7. 错误消息映射

    func test_errorMessage_mapsAuthErrors() {
        let vm = SettingsViewModel()
        let secret = "token=SECRET_TOKEN_123456"

        // 服务端/内部原始文本一律不拼接进界面文案
        let api = vm.errorMessage(for: MiAuthError.api(code: 70016, message: "Internal detail: \(secret)"))
        XCTAssertEqual(api, "小米服务返回错误（错误码 70016），请稍后重试")
        XCTAssertFalse(api.contains("SECRET_TOKEN"))
        XCTAssertFalse(api.contains("Internal detail"))

        let expired = vm.errorMessage(for: MiAuthError.expired(secret))
        XCTAssertEqual(expired, "登录已过期，请重新登录小米账号")
        XCTAssertFalse(expired.contains("SECRET_TOKEN"))

        let network = vm.errorMessage(for: MiAuthError.network(secret))
        XCTAssertEqual(network, "网络连接失败，请检查网络")
        XCTAssertFalse(network.contains("SECRET_TOKEN"))

        let cancelled = vm.errorMessage(for: MiAuthError.cancelled)
        XCTAssertEqual(cancelled, "已取消")

        struct UnexpectedError: Error { let detail: String }
        let other = vm.errorMessage(for: UnexpectedError(detail: secret))
        XCTAssertEqual(other, "操作失败，请稍后重试")
        XCTAssertFalse(other.contains("SECRET_TOKEN"))

        // URLError 也映射为网络提示
        let urlError = vm.errorMessage(for: URLError(.notConnectedToInternet))
        XCTAssertEqual(urlError, "网络连接失败，请检查网络")

        // 静态形式一致
        XCTAssertEqual(SettingsViewModel.mapErrorMessage(for: MiAuthError.cancelled), "已取消")
    }

    // MARK: - 8. 展示格式化辅助

    func test_displayHelpers() {
        XCTAssertEqual(SettingsViewModel.maskedAccount("1234567890"), "账号 ****7890")
        XCTAssertEqual(SettingsViewModel.maskedAccount("1234"), "账号 ****")
        XCTAssertEqual(SettingsViewModel.maskedAccount(nil), "未登录")

        XCTAssertEqual(SettingsViewModel.regionDisplayName("cn"), "中国大陆")
        XCTAssertEqual(SettingsViewModel.regionDisplayName("sg"), "新加坡")
        XCTAssertEqual(SettingsViewModel.regionDisplayName("us"), "美国")
        XCTAssertEqual(SettingsViewModel.regionDisplayName("de"), "德国")
        XCTAssertEqual(SettingsViewModel.regionDisplayName("ru"), "俄罗斯")
        XCTAssertEqual(SettingsViewModel.regionDisplayName("i2"), "印度")
        XCTAssertEqual(SettingsViewModel.regionDisplayName(""), "未知")

        XCTAssertEqual(SettingsViewModel.syncStatusLabel(.idle), "空闲")
        XCTAssertEqual(SettingsViewModel.syncStatusLabel(.syncing), "同步中")
        XCTAssertEqual(SettingsViewModel.syncStatusLabel(.ok), "正常")
        XCTAssertEqual(SettingsViewModel.syncStatusLabel(.error), "失败")

        // 2026-06-15 10:30:00 UTC = 2026-06-15 18:30 Asia/Taipei
        XCTAssertEqual(SettingsViewModel.formatDateTime(1_781_519_400, timeZone: tz), "2026-06-15 18:30")
        XCTAssertEqual(SettingsViewModel.formatDateTime(nil, timeZone: tz), "—")

        XCTAssertEqual(SettingsViewModel.sleepHoursText(450), "7.5 小时")
        XCTAssertEqual(SettingsViewModel.sleepHoursText(480), "8 小时")
        XCTAssertEqual(SettingsViewModel.sleepHoursText(470), "7.8 小时")

        // 同步阶段描述与按钮文案
        XCTAssertNil(SettingsViewModel.syncPhaseDescription(SyncState()))
        XCTAssertNil(SettingsViewModel.syncPhaseDescription(SyncState(syncing: true, phase: nil, days: nil)))
        XCTAssertEqual(
            SettingsViewModel.syncPhaseDescription(SyncState(syncing: true, phase: .quick, days: 3)),
            "快速同步 3 天"
        )
        XCTAssertEqual(
            SettingsViewModel.syncPhaseDescription(SyncState(syncing: true, phase: .backfill, days: 60)),
            "回填 60 天"
        )
        XCTAssertEqual(
            SettingsViewModel.syncPhaseDescription(SyncState(syncing: true, phase: .manual, days: nil)),
            "手动同步"
        )
        XCTAssertEqual(
            SettingsViewModel.syncPhaseDescription(SyncState(syncing: true, phase: .auto, days: 7)),
            "自动同步"
        )
        XCTAssertEqual(
            SettingsViewModel.syncPhaseDescription(SyncState(syncing: true, phase: .background, days: nil)),
            "后台同步"
        )
        XCTAssertEqual(
            SettingsViewModel.syncButtonTitle(syncing: true, state: SyncState(syncing: true, phase: .backfill, days: 60)),
            "回填 60 天…"
        )
        XCTAssertEqual(
            SettingsViewModel.syncButtonTitle(syncing: true, state: SyncState()),
            "同步中…"
        )
        XCTAssertEqual(
            SettingsViewModel.syncButtonTitle(syncing: false, state: SyncState(syncing: true, phase: .quick, days: 3)),
            "立即同步"
        )
    }

    // MARK: - 12. refresh 读取 syncState

    func test_refresh_readsSyncStateFromSyncManager() async throws {
        let container = try makeContainer()
        let vm = SettingsViewModel()
        // 初始：未同步
        await vm.refresh(container: container)
        XCTAssertEqual(vm.syncState, SyncState())
        XCTAssertEqual(vm.syncState, container.syncManager.syncState)
        XCTAssertNil(SettingsViewModel.syncPhaseDescription(vm.syncState))
        // syncNow 结束后 syncing 复位、syncState 回落到 SyncManager 当前值
        await vm.syncNow(container: container)
        XCTAssertFalse(vm.syncing)
        XCTAssertEqual(vm.syncState, container.syncManager.syncState)
    }

    // MARK: - 9. 天气位置保存与清理（粗粒度）

    func test_weatherToggleWithoutCoords_doesNotEnable_untilLocationSaved() async throws {
        let container = try makeContainer()
        let vm = SettingsViewModel()
        await vm.refresh(container: container)

        // Toggle 开启但无坐标：仅提交 weatherHeatAdjust: true → normalized 因无有效坐标回退为关闭
        await vm.saveProfile(UserProfilePatch(weatherHeatAdjust: true), container: container)
        XCTAssertFalse(vm.profile.weatherHeatAdjust)
        XCTAssertNil(vm.profile.weatherLat)
        XCTAssertNil(vm.profile.weatherLon)
        XCTAssertFalse(container.store.getUserProfile().weatherHeatAdjust)

        // 保存位置（同时提交开启 + 粗粒度坐标 + 时区偏移）后才生效
        let coarseLat = CoarseLocation.roundCoarseCoord(31.23456)
        let coarseLon = CoarseLocation.roundCoarseCoord(121.45678)
        await vm.saveProfile(
            UserProfilePatch(
                weatherHeatAdjust: true,
                weatherLat: .value(coarseLat),
                weatherLon: .value(coarseLon),
                weatherTzOffsetMin: .value(480)
            ),
            container: container
        )
        XCTAssertTrue(vm.profile.weatherHeatAdjust)
        XCTAssertEqual(vm.profile.weatherLat ?? 0, 31.2, accuracy: 1e-9)
        XCTAssertEqual(vm.profile.weatherLon ?? 0, 121.5, accuracy: 1e-9)
        XCTAssertEqual(vm.profile.weatherTzOffsetMin, 480)
        XCTAssertTrue(container.store.getUserProfile().weatherHeatAdjust)
    }

    func test_weatherLocation_roundsCoarseAndClears() async throws {
        let container = try makeContainer()
        let vm = SettingsViewModel()
        await vm.refresh(container: container)

        let rawLat = 31.23456
        let rawLon = 121.45678
        let expectedLat = CoarseLocation.roundCoarseCoord(rawLat)
        let expectedLon = CoarseLocation.roundCoarseCoord(rawLon)
        await vm.saveProfile(
            UserProfilePatch(
                weatherHeatAdjust: true,
                weatherLat: .value(expectedLat),
                weatherLon: .value(expectedLon),
                weatherTzOffsetMin: .value(480)
            ),
            container: container
        )
        XCTAssertTrue(vm.profile.weatherHeatAdjust)
        XCTAssertEqual(vm.profile.weatherLat ?? 0, expectedLat, accuracy: 1e-9)
        XCTAssertEqual(vm.profile.weatherLon ?? 0, expectedLon, accuracy: 1e-9)
        XCTAssertEqual(vm.profile.weatherTzOffsetMin, 480)

        // 清除位置 → 关闭热应激并清空坐标
        await vm.saveProfile(
            UserProfilePatch(
                weatherHeatAdjust: false,
                weatherLat: .null,
                weatherLon: .null,
                weatherTzOffsetMin: .null
            ),
            container: container
        )
        XCTAssertFalse(vm.profile.weatherHeatAdjust)
        XCTAssertNil(vm.profile.weatherLat)
        XCTAssertNil(vm.profile.weatherLon)
        XCTAssertNil(vm.profile.weatherTzOffsetMin)
    }

    // MARK: - 10. 压力源与同步间隔持久化

    func test_stressSourceAndSyncIntervalPersist() async throws {
        let container = try makeContainer()
        let vm = SettingsViewModel()
        await vm.refresh(container: container)
        XCTAssertEqual(vm.profile.stressSource, "autonomic")

        await vm.saveProfile(UserProfilePatch(stressSource: "device"), container: container)
        XCTAssertEqual(vm.profile.stressSource, "device")
        XCTAssertEqual(container.store.getUserProfile().stressSource, "device")

        // 非法压力源被忽略
        await vm.saveProfile(UserProfilePatch(stressSource: "unknown"), container: container)
        XCTAssertEqual(vm.profile.stressSource, "device")

        await vm.saveProfile(UserProfilePatch(syncIntervalMinutes: 0), container: container)
        XCTAssertEqual(vm.profile.syncIntervalMinutes, 0)
        await vm.saveProfile(UserProfilePatch(syncIntervalMinutes: 99999), container: container)
        XCTAssertEqual(vm.profile.syncIntervalMinutes, 0)
    }

    // MARK: - 11. tableCounts 有序表统计

    func test_tableCounts_reflectsMetricsAndClear() throws {
        let container = try makeContainer()
        let ts = 1_781_519_400
        _ = try container.store.upsertBatch(sampleBatch(ts: ts, date: "2026-06-15"), timeZone: tz)

        let counts = try container.store.tableCounts()
        XCTAssertEqual(counts.map { $0.0 }, Schema.tableNames)
        let map = Dictionary(uniqueKeysWithValues: counts)
        XCTAssertEqual(map["heart_rate_samples"], 1)
        XCTAssertEqual(map["resting_hr_daily"], 1)
        XCTAssertEqual(map["spo2_samples"], 1)
        XCTAssertEqual(map["stress_samples"], 1)
        XCTAssertEqual(map["steps_hourly"], 1)
        XCTAssertEqual(map["calories_hourly"], 1)
        XCTAssertEqual(map["sleep_sessions"], 0)
        XCTAssertEqual(map["workouts"], 0)

        try container.store.clearHealthMetrics()
        let cleared = Dictionary(uniqueKeysWithValues: try container.store.tableCounts())
        for table in Schema.metricTableNames {
            XCTAssertEqual(cleared[table], 0)
        }
    }
}
