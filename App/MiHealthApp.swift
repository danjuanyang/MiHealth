import SwiftUI

@main
struct MiHealthApp: App {
    @StateObject private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            if appState.isLoggedIn {
                ContentView().environmentObject(appState)
            } else {
                LoginView().environmentObject(appState)
            }
        }
    }
}
