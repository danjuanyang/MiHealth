import SwiftUI

@main
struct MiHealthApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(model)
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { @MainActor in
                model.refreshTodayIfNeeded()
                model.runDueSyncsIfNeeded()
            }
        }
    }
}
