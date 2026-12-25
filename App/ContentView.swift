import SwiftUI

struct ContentView: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        TabView {
            TodayView().tabItem { Label("今日", systemImage: "heart.fill") }
            TrendsView().tabItem { Label("趋势", systemImage: "chart.line.uptrend.xyaxis") }
            ActivityView().tabItem { Label("活动", systemImage: "figure.run") }
            SettingsView().tabItem { Label("设置", systemImage: "gearshape") }
        }
        .task { if app.report == nil { await app.sync() } }
    }
}
