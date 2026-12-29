import SwiftUI

@main
@MainActor
struct MiHealthApp: App {
    @StateObject private var container: AppContainer
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // 先立即求值再包入 StateObject：`StateObject(wrappedValue:)` 的参数是 @autoclosure，
        // 直接写 `StateObject(wrappedValue: AppContainer())` 会延迟到首次访问时才构造，
        // 导致 BGTaskScheduler.register 晚于启动完成（系统要求必须在启动完成前注册）。
        let created = AppContainer()
        _container = StateObject(wrappedValue: created)
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environmentObject(container)
                .onChange(of: scenePhase) { _, newPhase in
                    // 前台回到活跃：重排后台刷新，并在自动同步到期时执行一次增量同步。
                    if newPhase == .active {
                        Task { await container.foregroundDidBecomeActive() }
                    }
                }
        }
    }
}
