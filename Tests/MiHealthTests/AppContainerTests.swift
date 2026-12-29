import Foundation
import HealthKit
import XCTest
@testable import MiHealth

/// 任务 14：AppContainer 依赖注入、分析缓存与同步完成串联测试。
@MainActor
final class AppContainerTests: XCTestCase {
    private let tz = "Asia/Taipei"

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
        timeZone: String = "Asia/Taipei"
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
            transport: Self.makeTransport(),
            notifications: NotificationService(client: notifClient, defaults: defaults),
            healthKit: HealthKitService(client: hkClient, defaults: defaults),
            backgroundSyncScheduler: scheduler,
            timeZone: { timeZone }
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
        let h = try makeHarness()
        let now = Int(Date().timeIntervalSince1970)
        let today = TimeUtil.formatDateInTz(now, timeZone: tz)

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

    // MARK: - 3. 趋势查询

    func test_buildTrends_returnsResponse() async throws {
        let h = try makeHarness()
        let now = Int(Date().timeIntervalSince1970)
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

    // MARK: - 4. 同步完成回调串联通知 / HealthKit / 后台调度

    func test_syncFinished_wiresNotificationHealthKitAndBackgroundSchedule() async throws {
        let h = try makeHarness()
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
               h.scheduler.submittedRequests.count >= 1 {
                break
            }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }

        XCTAssertEqual(h.notifClient.snapshotAdded().count, 1)
        XCTAssertEqual(h.notifClient.snapshotAdded().first?.content.title, "同步失败")
        XCTAssertEqual(h.hkClient.samples().count, 1)
        XCTAssertEqual(h.scheduler.submittedRequests.count, 1)
        XCTAssertEqual(h.scheduler.submittedRequests.first?.identifier, BackgroundSync.taskIdentifier)
    }

    // MARK: - 5. 初始化：store 优先 / 复用数据库 / 注册后台任务 / 恢复残留同步状态

    func test_init_resolvesStoreDatabase_registersBackgroundTask_andRecoversStaleStatus() throws {
        let db = try HealthDatabase(path: ":memory:")
        let store = MetricStore(db)
        var stale = SyncStatusInfo.empty
        stale.lastSyncAt = 1_700_000_000
        stale.lastSyncStatus = .syncing
        try store.saveSyncStatus(stale)

        // 只注入 store（不传 database）：复用 store 的底层数据库连接。
        let h = try makeHarness(store: store)
        XCTAssertTrue(h.container.store === store)
        XCTAssertTrue(h.container.database === db)
        // 后台任务注册一次。
        XCTAssertEqual(h.scheduler.registeredIdentifiers, [BackgroundSync.taskIdentifier])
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
}
