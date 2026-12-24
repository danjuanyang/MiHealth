import SwiftUI

/// 根视图：四个标签页（今日 / 趋势 / 活动 / 设置），标签栏使用系统原生 Liquid Glass 样式。
struct ContentView: View {
    @State private var selection = 0

    var body: some View {
        TabView(selection: $selection) {
            NavigationStack {
                TodayView(onGoSettings: { selection = 3 })
            }
            .tabItem { Label(Copy.tabToday, systemImage: "heart.fill") }
            .tag(0)

            NavigationStack {
                TrendsView()
            }
            .tabItem { Label(Copy.tabTrends, systemImage: "chart.xyaxis.line") }
            .tag(1)

            NavigationStack {
                ActivityView()
            }
            .tabItem { Label(Copy.tabActivity, systemImage: "figure.run") }
            .tag(2)

            NavigationStack {
                SettingsView()
            }
            .tabItem { Label(Copy.tabSettings, systemImage: "gearshape") }
            .tag(3)
        }
    }
}
