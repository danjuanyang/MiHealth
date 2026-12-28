import SwiftUI

struct RootTabView: View {
    var body: some View {
        TabView {
            Tab("今日", systemImage: "heart.text.square") { Text("今日") }
            Tab("趋势", systemImage: "chart.xyaxis.line") { Text("趋势") }
            Tab("活动", systemImage: "figure.run") { Text("活动") }
            Tab("设置", systemImage: "gearshape") { Text("设置") }
        }
    }
}
