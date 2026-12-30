import Foundation
@preconcurrency import BackgroundTasks

/// `BGTaskScheduler` 的最小可注入封装（便于单元测试记录 submit/cancel 调用，不触碰真实调度器）。
protocol BGTaskScheduling {
    @discardableResult
    func register(
        forTaskWithIdentifier identifier: String,
        using queue: DispatchQueue?,
        launchHandler: @escaping (BGTask) -> Void
    ) -> Bool
    func submit(_ request: BGTaskRequest) throws
    func cancel(taskRequestWithIdentifier identifier: String) -> Void
}

/// 真实调度器：包装 `BGTaskScheduler.shared`。
final class SystemBGTaskScheduler: BGTaskScheduling {
    @discardableResult
    func register(
        forTaskWithIdentifier identifier: String,
        using queue: DispatchQueue?,
        launchHandler: @escaping (BGTask) -> Void
    ) -> Bool {
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: identifier, using: queue, launchHandler: launchHandler
        )
    }

    func submit(_ request: BGTaskRequest) throws {
        try BGTaskScheduler.shared.submit(request)
    }

    func cancel(taskRequestWithIdentifier identifier: String) -> Void {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
    }
}

/// 后台任务完成回报协调器：保证 `setTaskCompleted(success:)` 只调用一次（同步完成与超时回调竞争安全）。
@MainActor
private final class BGTaskCoordinator {
    private let task: BGTask
    private(set) var isFinished = false

    init(task: BGTask) {
        self.task = task
    }

    func finish(success: Bool) {
        guard !isFinished else { return }
        isFinished = true
        task.setTaskCompleted(success: success)
    }
}

/// 后台应用刷新任务管理（`BGAppRefreshTask`）。
///
/// - `register()` 必须在 App 启动早期、完成启动前调用一次；重复注册会被系统忽略/异常，内部以防重复标记保护。
/// - 调度标识需与 Info.plist 的 `BGTaskSchedulerPermittedIdentifiers` 一致（`com.mihealth.app.sync`）。
/// - `handle(task:)` 在系统拉起后台任务时调用；测试用 `performScheduledSync()` 覆盖核心逻辑（无需真实 `BGTask`）。
@MainActor
final class BackgroundSync {
    static let taskIdentifier = "com.mihealth.app.sync"

    let syncManager: SyncManager
    private let scheduler: BGTaskScheduling
    private var registered = false
    private var activeTask: Task<Void, Never>?

    init(syncManager: SyncManager, scheduler: BGTaskScheduling = SystemBGTaskScheduler()) {
        self.syncManager = syncManager
        self.scheduler = scheduler
    }

    /// 注册后台刷新任务处理器。只应调用一次；重复调用为 no-op。
    func register() {
        guard !registered else { return }
        registered = true
        scheduler.register(
            forTaskWithIdentifier: Self.taskIdentifier,
            using: nil
        ) { [weak self] task in
            Task { @MainActor [weak self] in
                self?.handle(task: task)
            }
        }
    }

    /// 提交下一次后台刷新请求。`earliest` 为 nil 时按用户同步间隔（`syncIntervalMinutes`）计算；
    /// 同步间隔为 0（关闭自动同步）时取消已提交的请求并不再调度。
    func scheduleNext(earliest: Date? = nil) {
        let intervalMinutes = syncManager.store.getUserProfile().syncIntervalMinutes
        if intervalMinutes <= 0 {
            scheduler.cancel(taskRequestWithIdentifier: Self.taskIdentifier)
            return
        }
        let request = BGAppRefreshTaskRequest(identifier: Self.taskIdentifier)
        request.earliestBeginDate = earliest ?? Date().addingTimeInterval(Double(intervalMinutes) * 60.0)
        do {
            try scheduler.submit(request)
        } catch {
            // 模拟器 / 未授权 / 配额限制时提交失败不影响主流程。
        }
    }

    /// 处理系统拉起的一次后台刷新任务：到期则同步，完成后回报成功/失败并重新调度下一次。
    // `BGTask` / `BGAppRefreshTask` 非 Sendable；`@preconcurrency import BackgroundTasks` 下
    // 由协调器在主线程持有并串行访问，避免跨 actor 捕获告警（Swift 5 语言模式）。
    func handle(task: BGTask) {
        guard task is BGAppRefreshTask else {
            task.setTaskCompleted(success: false)
            return
        }
        activeTask?.cancel()
        let coordinator = BGTaskCoordinator(task: task)
        task.expirationHandler = { [weak self] in
            Task { @MainActor [weak self] in
                coordinator.finish(success: false)
                self?.handleExpiration()
            }
        }
        let work = Task { @MainActor [weak self] in
            guard let self = self else {
                coordinator.finish(success: false)
                return
            }
            let ok = await self.performScheduledSync()
            if !coordinator.isFinished {
                self.scheduleNext(earliest: nil)
                coordinator.finish(success: ok)
            }
        }
        activeTask = work
    }

    /// 后台任务过期处理（可单测，无需构造 `BGTask`）：取消进行中的任务与同步，并按当前间隔重新调度下一次刷新
    /// （间隔为 0 时 `scheduleNext` 会取消请求）。
    func handleExpiration() {
        activeTask?.cancel()
        syncManager.cancelPending()
        scheduleNext(earliest: nil)
    }

    /// 核心后台逻辑（可单测）：若计划同步到期则执行 auto 同步并返回是否成功。
    func performScheduledSync() async -> Bool {
        if Task.isCancelled { return false }
        return await syncManager.scheduledSyncIfDue()
    }
}
