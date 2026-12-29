import SwiftUI

struct RootTabView: View {
    var body: some View {
        TabView {
            Tab("今日", systemImage: "heart.text.square") { TodayView() }
            Tab("趋势", systemImage: "chart.xyaxis.line") { TrendsView() }
            Tab("活动", systemImage: "figure.run") { ActivityView() }
            Tab("设置", systemImage: "gearshape") { SettingsView() }
        }
    }
}
