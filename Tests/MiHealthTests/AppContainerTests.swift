import Foundation
import Combine
import HealthKit
import BackgroundTasks
import XCTest
@testable import MiHealth

/// 可变时钟盒（引用类型，供 `@escaping () -> Int` 闭包读取并在测试中调整）。
private final class MutableClock {
    var now: Int

    init(_ now: Int) {
        self.now = now
    }
}

/// 线程计数盒：后台线程测试跨线程记录计数（避免在并发闭包中直接捕获 var）。
private final class ThreadRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [(isMainThread: Bool, label: String)] = []

    func record(_ label: String) {
        let isMain = Thread.isMainThread
        lock.lock()
        entries.append((isMain, label))
        lock.unlock()
    }

    var snapshot: [(isMainThread: Bool, label: String)] {
        lock.lock(); defer { lock.unlock() }
        return entries
    }
}

/// `PulseDataReader` 记录器：在 `getUserProfile()`（以及其它读取方法）记录调用线程，用于验证异步分析确实离开主线程。
private final class ThreadRecordingReader: PulseDataReader, @unchecked Sendable {
    let recorder = ThreadRecorder()
    private let profile: UserProfileSettings

    init(profile: UserProfileSettings = .defaultProfile) {
        self.profile = profile
    }

    func getUserProfile() -> UserProfileSettings {
        recorder.record("getUserProfile")
        return profile
    }
    func getSleepSessionsByDateRange(_ startDate: String, _ endDate: String) -> [StoredSleepRow] { [] }
    func getRestingHrRange(_ startDate: String, _ endDate: String) -> [String: Int] { [:] }
    func getHeartRateByDateRange(_ startDate: String, _ endDate: String) -> [String: [HeartRateSample]] { [:] }
    func getSpO2ByDateRange(_ startDate: String, _ endDate: String) -> [String: [Int]] { [:] }
    func getSpO2SamplesWithTimestampsByDateRange(_ startDate: String, _ endDate: String) -> [SpO2Sample] { [] }
    func getStressByDateRange(_ startDate: String, _ endDate: String) -> [String: [StressSample]] { [:] }
    func getStepsByDateRange(_ startDate: String, _ endDate: String) -> [String: Int] { [:] }
    func getHourlyStepsByDateRange(_ startDate: String, _ endDate: String) -> [String: [HourlyStep]] { [:] }
    func getCaloriesByDateRange(_ startDate: String, _ endDate: String) -> [String: Int] { [:] }
    func getWorkoutsByDateRange(_ startDate: String, _ endDate: String) -> [StoredWorkoutRow] { [] }
}

/// 任务 14：AppContainer 依赖注入、分析缓存与同步完成串联测试。
@MainActor
final class AppContainerTests: XCTestCase {
    private let tz = "Asia/Taipei"
    /// 2026-06-15 10:30:00 UTC = 2026-06-15 18:30 Asia/Taipei（固定时钟，避免跨小时/午夜偶发）。
    private let fixedNow = 1_781_519_400

    private func makeDefaults() -> UserDefaults {
        let name = "AppContainerTests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    private nonisolated static func makeTransport() -> MiDataMockTransport {
        MiDataMockTransport { _ in
            MiHttpResponse(status: 200, ok: true, headers: [:], setCookies: [], text: "{}", bytes: nil)
        }
    }

    /// 加密空数据 mock 传输（与 `SyncManagerTests.successTransport` 同构，供前台到期同步测试使用）。
    private nonisolated static func makeEncryptedEmptyTransport() -> MiDataMockTransport {
        MiDataMockTransport { req in
            let form = MiDataTestSupport.parseForm(req.body ?? "")
            let signed = MiCrypto.computeSignedNonce(
                ssecurityBase64: MiDataTestSupport.ssecurity, nonceBase64: form["_nonce"] ?? ""
            )
            let url = URL(string: req.url)
            let host = url?.host ?? ""
            let path = url?.path ?? ""
            let result: [String: Any]
            switch path {
            case "/app/v1/data/get_fitness_data_by_time":
                result = ["data_list": [] as [Any], "has_more": false]
            case "/app/v1/data/get_sport_records_by_time":
                result = ["sport_records": [] as [Any], "has_more": false]
            case "/app/v1/source/get_source_list":
                result = ["list": [] as [Any]]
            default:
                result = ["data_list": [] as [Any]]
            }
            // 天气 GET（Open-Meteo）等非小米数据域名直接返回普通 JSON 文本，避免被当作加密响应。
            if !host.contains("xiaomi") && !path.hasPrefix("/app/") {
                return MiHttpResponse(
                    status: 200, ok: true, headers: [:], setCookies: [], text: "{}", bytes: nil
                )
            }
            return MiDataTestSupport.encryptedResponse(
                signedNonce: signed, json: ["code": 0, "result": result]
            )
        }
    }

    private struct Harness {
        let container: AppContainer
        let scheduler: MockBGTaskScheduler
        let notifClient: MockNotificationCenterClient
        let hkClient: MockHealthKitClient
    }

    /// 用内存库 + mock 调度器 / 通知 / HealthKit 构造隔离的容器（不触碰真实系统服务）。
    private func makeHarness(
        db: HealthDatabase? = nil,
        store: MetricStore? = nil,
        creds: CredentialStoring = InMemoryCredentialStore(),
        transport: MiHttpTransport? = nil,
        timeZone: String = "Asia/Taipei",
        now: @escaping () -> Int = { Int(Date().timeIntervalSince1970) }
    ) throws -> Harness {
        // 都未注入时显式使用内存库，避免测试触碰磁盘上的默认数据库。
        var resolvedDatabase = db
        if resolvedDatabase == nil && store == nil {
            resolvedDatabase = try HealthDatabase(path: ":memory:")
        }
        let scheduler = MockBGTaskScheduler()
        let notifClient = MockNotificationCenterClient()
        let hkClient = MockHealthKitClient()
        let defaults = makeDefaults()
        let container = AppContainer(
            database: resolvedDatabase,
            store: store,
            credentials: creds,
            transport: transport ?? Self.makeTransport(),
            notifications: NotificationService(client: notifClient, defaults: defaults),
            healthKit: HealthKitService(client: hkClient, defaults: defaults),
            backgroundSyncScheduler: scheduler,
            timeZone: { timeZone },
            now: now
        )
        return Harness(container: container, scheduler: scheduler, notifClient: notifClient, hkClient: hkClient)
    }

    // MARK: - 1. 空库构建 DailyOverview 不崩溃

    func test_buildDailyOverview_emptyStore_doesNotCrash() async throws {
        let h = try makeHarness()
        let overview = await h.container.buildDailyOverview(for: "2026-06-15")

        XCTAssertEqual(overview.date, "2026-06-15")
        // 空库：无任何分量 → recovery pending、sleep nil、steps 0、雷达校准中。
        XCTAssertNil(overview.recovery.score)
        XCTAssertEqual(overview.recovery.zone, "pending")
        XCTAssertTrue(overview.recovery.notes.contains("awaiting_sleep"))
        XCTAssertNil(overview.sleep.score)
        XCTAssertEqual(overview.sleep.durationMin, 0)
        XCTAssertEqual(overview.steps, 0)
        XCTAssertEqual(overview.activeCalories, 0)
        XCTAssertEqual(overview.healthMonitor.status, .calibrating)
        XCTAssertTrue(overview.workouts.isEmpty)
        XCTAssertNil(overview.hrvMs)
        XCTAssertNil(overview.restingHrBpm)
        XCTAssertEqual(overview.stepGoal, UserProfileSettings.defaultProfile.stepGoal)
    }

    // MARK: - 2. 分析缓存命中与 dataVersion 失效

    func test_analyticsCache_hits_and_invalidatesOnDataVersion() async throws {
        // 固定时钟：today 与缓存小时桶稳定在同一小时，避免真实时钟跨小时 / 午夜偶发。
        let fixed = fixedNow
        let h = try makeHarness(now: { fixed })
        let now = fixed
        let today = TimeUtil.formatDateInTz(now, timeZone: tz)
        XCTAssertEqual(today, "2026-06-15")

        // 第一次：空库 → steps 0，未命中并写入缓存。
        let first = await h.container.buildDailyOverview(for: today)
        XCTAssertEqual(first.steps, 0)
        XCTAssertEqual(h.container.analyticsCache.count, 1)
        XCTAssertEqual(h.container.analyticsCache.missCount, 1)
        XCTAssertEqual(h.container.analyticsCache.hitCount, 0)

        // 第二次：命中缓存。
        let second = await h.container.buildDailyOverview(for: today)
        XCTAssertEqual(second.steps, 0)
        XCTAssertEqual(h.container.analyticsCache.hitCount, 1)
        XCTAssertEqual(h.container.analyticsCache.missCount, 1)

        // 写入步数但不递增 dataVersion：仍命中缓存，返回旧值。
        let batch = ParsedSyncBatch(
            heartRate: [],
            restingHr: [],
            sleep: [],
            spo2: [],
            steps: [StepsRecord(timestamp: now, steps: 1234, tzOffsetMin: nil)],
            calories: [],
            workouts: []
        )
        _ = try h.container.store.upsertBatch(batch, timeZone: tz)
        let stale = await h.container.buildDailyOverview(for: today)
        XCTAssertEqual(stale.steps, 0)
        XCTAssertEqual(h.container.analyticsCache.hitCount, 2)
        XCTAssertEqual(h.container.analyticsCache.missCount, 1)

        // dataVersion 递增 → 缓存失效并重新计算，返回新值。
        h.container.syncManager.bumpDataVersion()
        let fresh = await h.container.buildDailyOverview(for: today)
        XCTAssertEqual(fresh.steps, 1234)
        XCTAssertEqual(h.container.analyticsCache.missCount, 2)
        XCTAssertEqual(h.container.analyticsCache.count, 1)
    }

    // MARK: - 2b. 今日缓存键含小时桶；历史日期不含

    func test_analyticsCache_todayKeyIncludesHourBucket_historyDoesNot() async throws {
        // 2026-06-15 08:00 Asia/Taipei = 2026-06-15 00:00 UTC
        let clock = MutableClock(1_781_481_600)
        let h = try makeHarness(now: { clock.now })
        let today = TimeUtil.formatDateInTz(clock.now, timeZone: tz)
        XCTAssertEqual(today, "2026-06-15")
        let history = "2026-06-10"

        // 08:00 今日首次：miss 1。
        _ = await h.container.buildDailyOverview(for: today)
        XCTAssertEqual(h.container.analyticsCache.missCount, 1)
        XCTAssertEqual(h.container.analyticsCache.hitCount, 0)
        // 同小时再次：hit 1。
        _ = await h.container.buildDailyOverview(for: today)
        XCTAssertEqual(h.container.analyticsCache.hitCount, 1)
        XCTAssertEqual(h.container.analyticsCache.missCount, 1)
        // 10:00 今日：小时桶不同 → miss 2，缓存 2 项。
        clock.now += 2 * 3600
        _ = await h.container.buildDailyOverview(for: today)
        XCTAssertEqual(h.container.analyticsCache.missCount, 2)
        XCTAssertEqual(h.container.analyticsCache.count, 2)
        // 10:00 同小时再次：hit 2。
        _ = await h.container.buildDailyOverview(for: today)
        XCTAssertEqual(h.container.analyticsCache.hitCount, 2)

        // 历史日期：不同小时仍命中同一键（键不含小时）。
        _ = await h.container.buildDailyOverview(for: history)
        XCTAssertEqual(h.container.analyticsCache.missCount, 3)
        _ = await h.container.buildDailyOverview(for: history)
        XCTAssertEqual(h.container.analyticsCache.hitCount, 3)
        clock.now += 3 * 3600
        _ = await h.container.buildDailyOverview(for: history)
        XCTAssertEqual(h.container.analyticsCache.hitCount, 4)
        XCTAssertEqual(h.container.analyticsCache.missCount, 3)
    }

    func test_buildTrends_todayKeyIncludesHourBucket_historyDoesNot() async throws {
        let clock = MutableClock(1_781_481_600) // 2026-06-15 08:00 Asia/Taipei
        let h = try makeHarness(now: { clock.now })
        let today = TimeUtil.formatDateInTz(clock.now, timeZone: tz)
        let history = "2026-06-10"

        _ = await h.container.buildTrends(days: 7, endDate: today)
        XCTAssertEqual(h.container.analyticsCache.missCount, 1)
        _ = await h.container.buildTrends(days: 7, endDate: today)
        XCTAssertEqual(h.container.analyticsCache.hitCount, 1)
        // 跨小时：今日趋势键变化 → miss 2。
        clock.now += 2 * 3600
        _ = await h.container.buildTrends(days: 7, endDate: today)
        XCTAssertEqual(h.container.analyticsCache.missCount, 2)
        XCTAssertEqual(h.container.analyticsCache.count, 2)

        // 历史日期结束：键不含小时，跨小时仍命中。
        _ = await h.container.buildTrends(days: 7, endDate: history)
        XCTAssertEqual(h.container.analyticsCache.missCount, 3)
        clock.now += 3 * 3600
        _ = await h.container.buildTrends(days: 7, endDate: history)
        XCTAssertEqual(h.container.analyticsCache.hitCount, 2)
        XCTAssertEqual(h.container.analyticsCache.missCount, 3)
    }

    // MARK: - 3. 趋势查询

    func test_buildTrends_returnsResponse() async throws {
        let fixed = fixedNow
        let h = try makeHarness(now: { fixed })
        let now = fixed
        let today = TimeUtil.formatDateInTz(now, timeZone: tz)

        let response = await h.container.buildTrends(days: 7, endDate: today)
        XCTAssertEqual(response.days, 7)
        XCTAssertEqual(response.points.count, 7)
        XCTAssertEqual(response.points.last?.date, today)
        XCTAssertTrue(response.workouts.isEmpty)
        XCTAssertNil(response.hrvBaselineMean)
        XCTAssertNil(response.rhrBaselineMean)

        // 同参数第二次调用：命中缓存。
        let cached = await h.container.buildTrends(days: 7, endDate: today)
        XCTAssertEqual(cached, response)
        XCTAssertEqual(h.container.analyticsCache.hitCount, 1)
        XCTAssertEqual(h.container.analyticsCache.missCount, 1)

        // 不同参数（天数）不共享缓存项；dataVersion 变化后重新计算。
        _ = await h.container.buildTrends(days: 14, endDate: today)
        XCTAssertEqual(h.container.analyticsCache.missCount, 2)
        XCTAssertEqual(h.container.analyticsCache.count, 2)

        h.container.syncManager.bumpDataVersion()
        _ = await h.container.buildTrends(days: 7, endDate: today)
        XCTAssertEqual(h.container.analyticsCache.missCount, 3)
        XCTAssertEqual(h.container.analyticsCache.count, 1)
    }

    // MARK: - 3b. 异步分析确实离开主线程（I6）

    func test_buildDailyOverviewAsync_runsOnBackgroundThread() async throws {
        let reader = ThreadRecordingReader()
        let result = await buildDailyOverviewAsync(
            db: reader, targetDate: "2026-06-15", timeZone: tz, nowSec: fixedNow
        )
        XCTAssertEqual(result.date, "2026-06-15")
        let entries = reader.recorder.snapshot
        XCTAssertFalse(entries.isEmpty, "应至少调用 getUserProfile 一次")
        XCTAssertTrue(entries.allSatisfy { !$0.isMainThread }, "buildDailyOverviewAsync 应在后台线程执行，实际记录：\(entries.map { $0.isMainThread })")
    }

    func test_buildTrendsAsync_runsOnBackgroundThread() async throws {
        let reader = ThreadRecordingReader()
        let result = await buildTrendsAsync(
            db: reader, days: 7, endDate: "2026-06-15", timeZone: tz, nowSec: fixedNow
        )
        XCTAssertEqual(result.days, 7)
        XCTAssertEqual(result.points.count, 7)
        let entries = reader.recorder.snapshot
        XCTAssertFalse(entries.isEmpty)
        XCTAssertTrue(entries.allSatisfy { !$0.isMainThread }, "buildTrendsAsync 应在后台线程执行，实际记录：\(entries.map { $0.isMainThread })")
    }

    // MARK: - 4. 同步完成回调串联通知 / HealthKit / 后台调度

    func test_syncFinished_wiresNotificationHealthKitAndBackgroundSchedule() async throws {
        let h = try makeHarness()
        // init 末尾已按当前间隔提交 1 次后台刷新请求；后续同步完成应再提交 1 次。
        let baseline = h.scheduler.submittedRequests.count
        XCTAssertEqual(baseline, 1)
        h.container.notifications.isEnabled = true
        h.container.healthKit.isEnabled = true
        h.hkClient.availability = true
        h.hkClient.authorizedTypes = [HKQuantityType(.stepCount).identifier]

        var status = SyncStatusInfo.empty
        status.lastSyncStatus = .error
        status.lastSyncError = "同步失败，请稍后重试"
        let batch = ParsedSyncBatch(
            heartRate: [],
            restingHr: [],
            sleep: [],
            spo2: [],
            steps: [StepsRecord(timestamp: 1_765_000_000, steps: 1500, tzOffsetMin: nil)],
            calories: [],
            workouts: []
        )
        let outcome = SyncOutcome(
            counts: .zero,
            status: status,
            newHealthAlert: nil,
            credentialsUpdated: false,
            batch: batch,
            targetDate: "2026-12-29"
        )

        XCTAssertNotNil(h.container.syncManager.onSyncFinished)
        h.container.syncManager.onSyncFinished?(outcome)

        // 回调内异步执行通知 / HealthKit 写入 / 后台调度：轮询等待（有界）。
        for _ in 0..<200 {
            if h.notifClient.snapshotAdded().count >= 1,
               h.hkClient.samples().count >= 1,
               h.scheduler.submittedRequests.count >= baseline + 1 {
                break
            }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }

        XCTAssertEqual(h.notifClient.snapshotAdded().count, 1)
        XCTAssertEqual(h.notifClient.snapshotAdded().first?.content.title, "同步失败")
        XCTAssertEqual(h.hkClient.samples().count, 1)
        XCTAssertEqual(h.scheduler.submittedRequests.count, baseline + 1)
        XCTAssertEqual(h.scheduler.submittedRequests.last?.identifier, BackgroundSync.taskIdentifier)
    }

    // MARK: - 5. 初始化：store 优先 / 复用数据库 / 注册后台任务 / 首次提交后台刷新 / 恢复残留同步状态

    func test_init_resolvesStoreDatabase_registersBackgroundTask_andRecoversStaleStatus() throws {
        let db = try HealthDatabase(path: ":memory:")
        let store = MetricStore(db)
        var stale = SyncStatusInfo.empty
        stale.lastSyncAt = 1_700_000_000
        stale.lastSyncStatus = .syncing
        try store.saveSyncStatus(stale)

        // 只注入 store（不传 database）：复用 store 的底层数据库连接。
        let before = Date()
        let h = try makeHarness(store: store)
        XCTAssertTrue(h.container.store === store)
        XCTAssertTrue(h.container.database === db)
        // 后台任务注册一次。
        XCTAssertEqual(h.scheduler.registeredIdentifiers, [BackgroundSync.taskIdentifier])
        // init 末尾按默认同步间隔（60 分钟）提交 1 次后台刷新请求。
        XCTAssertEqual(h.scheduler.submittedRequests.count, 1)
        let request = try XCTUnwrap(h.scheduler.submittedRequests.first as? BGAppRefreshTaskRequest)
        XCTAssertEqual(request.identifier, BackgroundSync.taskIdentifier)
        let expected = before.addingTimeInterval(60 * 60)
        let earliest = try XCTUnwrap(request.earliestBeginDate)
        XCTAssertEqual(earliest.timeIntervalSince1970, expected.timeIntervalSince1970, accuracy: 120.0)
        // recoverOnLaunch：残留 syncing（有 lastSyncAt）恢复为 ok 并写回磁盘。
        XCTAssertEqual(h.container.syncManager.status.lastSyncStatus, .ok)
        XCTAssertEqual(try store.getSyncStatus().lastSyncStatus, .ok)
    }

    func test_init_bothDatabaseAndStoreProvided_storeTakesPriority() throws {
        let db = try HealthDatabase(path: ":memory:")
        let otherDb = try HealthDatabase(path: ":memory:")
        let store = MetricStore(db)
        let h = try makeHarness(db: otherDb, store: store)
        // store 优先：注入的 store 不被 database 重新构造的 store 覆盖；
        // 且保持不变量 container.database === container.store.database。
        XCTAssertTrue(h.container.store === store)
        XCTAssertTrue(h.container.database === store.database)
        XCTAssertFalse(h.container.database === otherDb)
    }

    func test_init_databaseOnly_buildsStoreOnSameDatabase() async throws {
        let db = try HealthDatabase(path: ":memory:")
        let h = try makeHarness(db: db)
        XCTAssertTrue(h.container.database === db)
        XCTAssertNotNil(h.container.store)
        _ = try h.container.store.saveUserProfile(UserProfilePatch())
        let overview = await h.container.buildDailyOverview(for: "2026-06-15")
        XCTAssertEqual(overview.steps, 0)
    }

    // MARK: - 6. AnalyticsCache 单元行为（LRU 16 项 / 失效）

    func test_analyticsCache_lru_trimsToMaxEntries() {
        let cache = AnalyticsCache()
        XCTAssertEqual(AnalyticsCache.maxEntries, 16)

        for i in 0..<20 {
            cache.set("k\(i)", i)
        }
        XCTAssertEqual(cache.count, 16)
        let evicted0: Int? = cache.get("k0")
        let evicted3: Int? = cache.get("k3")
        XCTAssertNil(evicted0)
        XCTAssertNil(evicted3)
        let kept4: Int? = cache.get("k4")
        XCTAssertEqual(kept4, 4)

        // 访问 k4 刷新其最近使用顺序；插入新项应淘汰最旧的 k5 而非 k4。
        cache.set("k20", 20)
        XCTAssertEqual(cache.count, 16)
        let evicted5: Int? = cache.get("k5")
        let stillKept4: Int? = cache.get("k4")
        let kept20: Int? = cache.get("k20")
        XCTAssertNil(evicted5)
        XCTAssertEqual(stillKept4, 4)
        XCTAssertEqual(kept20, 20)

        cache.invalidate()
        XCTAssertEqual(cache.count, 0)

        cache.prepare(version: 3)
        cache.set("a", 1)
        let aBefore: Int? = cache.get("a")
        XCTAssertEqual(aBefore, 1)
        cache.prepare(version: 3)
        let aSame: Int? = cache.get("a")
        XCTAssertEqual(aSame, 1)
        cache.prepare(version: 4)
        XCTAssertEqual(cache.count, 0)
        let aAfter: Int? = cache.get("a")
        XCTAssertNil(aAfter)
    }

    // MARK: - 7. 前台回到活跃：到期执行一次增量同步；未到期不重复触发（I1）

    private func makeCreds() -> MiCredentials {
        MiCredentials(
            userId: "A", ssecurity: MiDataTestSupport.ssecurity, serviceToken: "svc",
            passToken: "pt", deviceId: "dev", region: "sg", cUserId: nil
        )
    }

    func test_foregroundDidBecomeActive_runsDueIncrementalSync_once() async throws {
        let store = try MetricStore(path: ":memory:")
        // 默认同步间隔 60 分钟；上次成功同步在固定时钟 2 小时前 → 到期。
        var old = SyncStatusInfo.empty
        old.lastSyncAt = fixedNow - 2 * 3600
        old.lastAttemptAt = old.lastSyncAt
        old.lastSyncStatus = .ok
        try store.saveSyncStatus(old)

        let credsStore = InMemoryCredentialStore(creds: makeCreds(), deviceId: "dev")
        let fixed = fixedNow
        let h = try makeHarness(
            store: store,
            creds: credsStore,
            transport: Self.makeEncryptedEmptyTransport(),
            now: { fixed }
        )
        h.container.syncManager.now = { fixed }
        // init 已提交 1 次后台刷新；前台活跃重排 1 次；同步完成回调（handleSyncFinished）再重排 1 次。
        let submitsBefore = h.scheduler.submittedRequests.count
        XCTAssertEqual(submitsBefore, 1)
        let versionBefore = h.container.syncManager.dataVersion

        await h.container.foregroundDidBecomeActive()
        // 同步完成时异步触发 onSyncFinished（通知 / HealthKit / 再重排后台刷新）；等该回调落地后再断言。
        await waitForMainActorAsync { h.scheduler.submittedRequests.count >= submitsBefore + 2 }

        // 到期：执行 auto 增量同步，状态推进到固定时钟对应结果。
        XCTAssertEqual(h.container.syncManager.status.lastSyncStatus, .ok)
        XCTAssertEqual(h.container.syncManager.status.lastSyncAt, fixedNow)
        XCTAssertEqual(h.container.syncManager.status.lastAttemptAt, fixedNow)
        XCTAssertGreaterThan(h.container.syncManager.dataVersion, versionBefore)
        XCTAssertEqual(h.scheduler.submittedRequests.count, submitsBefore + 2)
        XCTAssertEqual(h.scheduler.submittedRequests.last?.identifier, BackgroundSync.taskIdentifier)
        let requestCountAfterFirst = try XCTUnwrap(store.getSyncStatus().lastSyncAt)
        XCTAssertEqual(requestCountAfterFirst, fixedNow)

        // 再次回到活跃：刚同步未到期，不重复同步、不再递增 dataVersion。
        let versionAfterFirst = h.container.syncManager.dataVersion
        let submitsAfterFirst = h.scheduler.submittedRequests.count
        await h.container.foregroundDidBecomeActive()
        await waitForMainActorAsync { h.scheduler.submittedRequests.count >= submitsAfterFirst + 1 }
        XCTAssertEqual(h.container.syncManager.dataVersion, versionAfterFirst)
        XCTAssertEqual(h.container.syncManager.status.lastSyncAt, fixedNow)
        XCTAssertEqual(h.scheduler.submittedRequests.count, submitsAfterFirst + 1)
    }

    func test_foregroundDidBecomeActive_withoutCredentials_orNotDue_isNoopSync() async throws {
        let fixed = fixedNow
        let h = try makeHarness(now: { fixed })
        let submitsBefore = h.scheduler.submittedRequests.count
        let versionBefore = h.container.syncManager.dataVersion
        await h.container.foregroundDidBecomeActive()
        XCTAssertEqual(h.container.syncManager.dataVersion, versionBefore)
        XCTAssertEqual(h.container.syncManager.status.lastSyncStatus, .idle)
        // 仅重排后台刷新 1 次（不触发同步）。
        XCTAssertEqual(h.scheduler.submittedRequests.count, submitsBefore + 1)
        XCTAssertEqual(h.scheduler.submittedRequests.last?.identifier, BackgroundSync.taskIdentifier)
    }

    /// 在 MainActor 上轮询等待异步回调完成（有界，约 1s），避免固定 sleep 的不稳定。
    private func waitForMainActorAsync(_ condition: () -> Bool) async {
        for _ in 0..<200 {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    // MARK: - 8. rescheduleBackgroundRefresh：间隔 0 取消 / 非 0 重新提交（I2）

    func test_rescheduleBackgroundRefresh_zeroIntervalCancels_andNonZeroSubmits() async throws {
        let store = try MetricStore(path: ":memory:")
        let h = try makeHarness(store: store)
        XCTAssertEqual(h.scheduler.submittedRequests.count, 1)
        XCTAssertTrue(h.scheduler.cancelledIdentifiers.isEmpty)

        // 间隔设为 0 → 重排时取消请求且不新增 submit。
        _ = try store.saveUserProfile(UserProfilePatch(syncIntervalMinutes: 0))
        h.container.rescheduleBackgroundRefresh()
        XCTAssertEqual(h.scheduler.submittedRequests.count, 1)
        XCTAssertEqual(h.scheduler.cancelledIdentifiers, [BackgroundSync.taskIdentifier])

        // 间隔改为 90 → 重排新增一次 submit。
        _ = try store.saveUserProfile(UserProfilePatch(syncIntervalMinutes: 90))
        h.container.rescheduleBackgroundRefresh()
        XCTAssertEqual(h.scheduler.submittedRequests.count, 2)
        XCTAssertEqual(h.scheduler.submittedRequests.last?.identifier, BackgroundSync.taskIdentifier)
        let request = try XCTUnwrap(h.scheduler.submittedRequests.last as? BGAppRefreshTaskRequest)
        let earliest = try XCTUnwrap(request.earliestBeginDate)
        let expected = Date().addingTimeInterval(90 * 60)
        XCTAssertEqual(earliest.timeIntervalSince1970, expected.timeIntervalSince1970, accuracy: 120.0)
    }

    // MARK: - 9. dataVersion 变化传播到容器 objectWillChange（I7）

    private final class IntCounter {
        var value = 0
    }

    func test_dataVersionBump_forwardsObjectWillChange() async throws {
        let h = try makeHarness()
        let counter = IntCounter()
        let cancellable = h.container.objectWillChange.sink { _ in
            counter.value += 1
        }
        defer { cancellable.cancel() }

        h.container.syncManager.bumpDataVersion()
        XCTAssertGreaterThanOrEqual(counter.value, 1)
    }
}
