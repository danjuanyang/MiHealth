import SwiftUI

@main
@MainActor
struct MiHealthApp: App {
    @StateObject private var container: AppContainer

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
        }
    }
}
