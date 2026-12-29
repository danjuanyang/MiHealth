import Foundation
import Combine

/// 分析结果 LRU 缓存（最多 16 项），按 `SyncManager.dataVersion` 失效。
///
/// - `prepare(version:)`：同步数据版本；版本变化时清空全部缓存（下次查询重新计算）。
/// - `DailyOverview` 与 `TrendsResponse` 共用同一缓存，键按 `day|` / `trends|` 前缀区分类型。
/// - 仅在主线程（MainActor）访问。
@MainActor
final class AnalyticsCache {
    static let maxEntries = 16

    private var entries: [String: Any] = [:]
    /// 最近使用顺序（最旧在前，最新在末尾）。
    private var recency: [String] = []

    /// 当前缓存对应的数据版本号；`nil` 表示尚未同步过版本。
    private(set) var version: Int?
    /// 缓存命中 / 未命中计数（供测试与调试断言）。
    private(set) var hitCount = 0
    private(set) var missCount = 0

    var count: Int { entries.count }

    /// 清空全部缓存项（不改变已记录的版本号）。
    func invalidate() {
        entries.removeAll()
        recency.removeAll()
    }

    /// 与当前 `dataVersion` 对齐：版本变化时清空缓存并记录新版本。
    func prepare(version current: Int) {
        if version != current {
            version = current
            invalidate()
        }
    }

    /// 命中则刷新 LRU 顺序并返回值；未命中返回 nil 并累计未命中次数。
    func get<T>(_ key: String) -> T? {
        guard let stored = entries[key] else {
            missCount += 1
            return nil
        }
        hitCount += 1
        if let idx = recency.firstIndex(of: key) {
            recency.remove(at: idx)
            recency.append(key)
        }
        return stored as? T
    }

    /// 写入缓存；超出容量时淘汰最久未使用的一项。
    func set<T>(_ key: String, _ value: T) {
        if let idx = recency.firstIndex(of: key) {
            recency.remove(at: idx)
        }
        entries[key] = value
        recency.append(key)
        while recency.count > Self.maxEntries {
            let oldest = recency.removeFirst()
            entries.removeValue(forKey: oldest)
        }
    }
}

/// 依赖注入容器：组装数据库、凭据、传输、同步与各服务，并向界面暴露分析查询入口。
///
/// 构造后执行 `syncManager.recoverOnLaunch()`、`backgroundSync.register()`，并把
/// `syncManager.onSyncFinished` 串联到通知 / HealthKit 导出 / 后台调度。
/// `init` 不抛错：默认磁盘库打开失败时回退到内存库，避免启动崩溃。
@MainActor
final class AppContainer: ObservableObject {
    let database: HealthDatabase
    let store: MetricStore
    let credentials: CredentialStoring
    let transport: MiHttpTransport
    let syncManager: SyncManager
    let notifications: NotificationService
    let healthKit: HealthKitService
    let backgroundSync: BackgroundSync
    let analyticsCache: AnalyticsCache
    /// 分析查询使用的时区标识闭包（默认当前系统时区，测试可注入固定时区）。
    let timeZone: () -> String
    /// 当前 Unix 秒闭包（默认系统时钟，测试可注入固定时钟以稳定缓存键 / 同步判定）。
    let now: () -> Int
    /// 转发 `syncManager.$dataVersion` 变化到 `objectWillChange` 的订阅。
    private var cancellables = Set<AnyCancellable>()

    init(
        database: HealthDatabase? = nil,
        store: MetricStore? = nil,
        credentials: CredentialStoring? = nil,
        transport: MiHttpTransport? = nil,
        notifications: NotificationService? = nil,
        healthKit: HealthKitService? = nil,
        backgroundSyncScheduler: BGTaskScheduling? = nil,
        timeZone: @escaping () -> String = { TimeZone.current.identifier },
        now: @escaping () -> Int = { Int(Date().timeIntervalSince1970) }
    ) {
        // 保持不变量 container.database === container.store.database：
        // 注入 store 时一律取 store 底层连接（database 参数仅在未注入 store 时生效）；
        // 都未注入时打开默认磁盘库（失败回退内存库）。store 优先于 database。
        let resolvedDatabase: HealthDatabase
        let resolvedStore: MetricStore
        if let injectedStore = store {
            resolvedStore = injectedStore
            resolvedDatabase = injectedStore.database
        } else if let db = database {
            resolvedDatabase = db
            resolvedStore = MetricStore(db)
        } else {
            resolvedDatabase = Self.openDefaultDatabase()
            resolvedStore = MetricStore(resolvedDatabase)
        }
        let resolvedCredentials = credentials ?? KeychainCredentialStore()
        let resolvedTransport = transport ?? URLSessionHttpTransport()
        let resolvedNotifications = notifications ?? NotificationService()
        let resolvedHealthKit = healthKit ?? HealthKitService()
        let manager = SyncManager(
            store: resolvedStore,
            credentials: resolvedCredentials,
            transport: resolvedTransport,
            timeZone: timeZone
        )
        let resolvedBackgroundSync = BackgroundSync(
            syncManager: manager,
            scheduler: backgroundSyncScheduler ?? SystemBGTaskScheduler()
        )
        let cache = AnalyticsCache()

        self.database = resolvedDatabase
        self.store = resolvedStore
        self.credentials = resolvedCredentials
        self.transport = resolvedTransport
        self.syncManager = manager
        self.notifications = resolvedNotifications
        self.healthKit = resolvedHealthKit
        self.backgroundSync = resolvedBackgroundSync
        self.analyticsCache = cache
        self.timeZone = timeZone
        self.now = now

        // 启动恢复与后台任务注册（BackgroundSync.register 内部防重复）。
        manager.recoverOnLaunch()
        resolvedBackgroundSync.register()

        // 同步完成回调：通知 → HealthKit 导出 → 重新调度后台刷新。
        // 回调在 MainActor 上触发，async 工作放入主 actor Task；weak 捕获避免循环引用。
        manager.onSyncFinished = { [weak self] outcome in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                await self.handleSyncFinished(outcome)
            }
        }

        // 启动时按当前同步间隔提交后台刷新请求（间隔为 0 时取消），保证首次安装 / 冷启动后系统能拉起后台同步。
        resolvedBackgroundSync.scheduleNext(earliest: nil)

        // dataVersion 变化（同步完成 / 清库 / 设置修改）传播到容器 objectWillChange，供直接观察容器的界面刷新。
        // Publisher 在主线程上由 MainActor 修改处同步发出；assumeIsolated 同步转发，保证订阅者立即收到。
        manager.$dataVersion
            .dropFirst()
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.objectWillChange.send()
                }
            }
            .store(in: &cancellables)
    }

    /// 默认磁盘库打开失败时回退到内存库；内存库也失败属极端不可恢复情况。
    private static func openDefaultDatabase() -> HealthDatabase {
        if let db = try? HealthDatabase() {
            return db
        }
        if let memory = try? HealthDatabase(path: ":memory:") {
            return memory
        }
        fatalError("MiHealth: 无法打开本地数据库（磁盘与内存库均失败）")
    }

    // MARK: - 同步完成串联与生命周期

    /// 处理一次同步结果：本地通知、HealthKit 导出（仅当批次非空）、后台刷新重新调度。
    /// 由 `syncManager.onSyncFinished` 在主 actor 上异步调用；测试可直接 `await` 本方法。
    func handleSyncFinished(_ outcome: SyncOutcome) async {
        await notifications.notifyIfNeeded(outcome: outcome, targetDate: outcome.targetDate)
        if let batch = outcome.batch {
            let weightKg = store.getUserProfile().weightKg
            await healthKit.export(batch: batch, weightKg: weightKg)
        }
        backgroundSync.scheduleNext(earliest: nil)
    }

    /// 按当前同步间隔重新提交（或取消）后台刷新请求；`scheduleNext` 幂等，同 identifier 覆盖旧请求。
    /// 调用时机：启动、登录成功、修改同步间隔、前台回到活跃、同步完成、后台任务结束或过期。
    func rescheduleBackgroundRefresh() {
        backgroundSync.scheduleNext(earliest: nil)
    }

    /// 前台回到活跃（scenePhase == .active）：重排后台刷新，并在计划自动同步到期时执行一次增量同步。
    /// 未登录 / 间隔为 0 / 未到期 / 已有同步进行中时 `scheduledSyncIfDue` 自身返回 false。
    func foregroundDidBecomeActive() async {
        rescheduleBackgroundRefresh()
        _ = await syncManager.scheduledSyncIfDue()
    }

    // MARK: - 分析查询（按 dataVersion 失效的 LRU 缓存）

    /// 每日总览（缓存键含日期 / 时区；今日另含当前小时桶，避免跨小时/跨天命中旧结果）。
    func buildDailyOverview(for date: String) async -> DailyOverview {
        let tz = timeZone()
        let version = syncManager.dataVersion
        analyticsCache.prepare(version: version)
        let nowSec = now()
        let nowDate = TimeUtil.formatDateInTz(nowSec, timeZone: tz)
        let key: String
        if date == nowDate {
            let hour = TimeUtil.getLocalHourInTz(nowSec, timeZone: tz)
            key = "day|\(date)|\(tz)|h\(hour)"
        } else {
            key = "day|\(date)|\(tz)"
        }
        let cached: DailyOverview? = analyticsCache.get(key)
        if let cached = cached {
            return cached
        }
        let overview = await buildDailyOverviewAsync(
            db: store, targetDate: date, timeZone: tz, nowSec: nowSec
        )
        // 计算期间若数据版本已变化（另有查询触发了 prepare），不要把旧结果写回缓存。
        if analyticsCache.version == version {
            analyticsCache.set(key, overview)
        }
        return overview
    }

    /// 趋势响应（缓存键含天数 / 结束日期 / 时区；结束日期为今日时另含当前小时桶）。
    func buildTrends(days: Int, endDate: String) async -> TrendsResponse {
        let tz = timeZone()
        let version = syncManager.dataVersion
        analyticsCache.prepare(version: version)
        let nowSec = now()
        let nowDate = TimeUtil.formatDateInTz(nowSec, timeZone: tz)
        let key: String
        if endDate == nowDate {
            let hour = TimeUtil.getLocalHourInTz(nowSec, timeZone: tz)
            key = "trends|\(days)|\(endDate)|\(tz)|h\(hour)"
        } else {
            key = "trends|\(days)|\(endDate)|\(tz)"
        }
        let cached: TrendsResponse? = analyticsCache.get(key)
        if let cached = cached {
            return cached
        }
        let response = await buildTrendsAsync(
            db: store, days: Double(days), endDate: endDate, timeZone: tz, nowSec: nowSec
        )
        if analyticsCache.version == version {
            analyticsCache.set(key, response)
        }
        return response
    }
}
