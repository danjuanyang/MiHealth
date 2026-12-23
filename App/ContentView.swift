import SwiftUI

struct ContentView: View {
    @State private var selection = 0

    var body: some View {
        TabView(selection: $selection) {
            PlaceholderPage(
                title: "今日",
                note: "恢复度、身体异常雷达与睡眠摘要将在此接入。"
            )
            .tabItem { Label("今日", systemImage: "heart.fill") }
            .tag(0)

            PlaceholderPage(
                title: "趋势",
                note: "7/30/90 天趋势与多期对比将在此接入。"
            )
            .tabItem { Label("趋势", systemImage: "chart.xyaxis.line") }
            .tag(1)

            PlaceholderPage(
                title: "活动",
                note: "训练负荷、运动记录与体能评估将在此接入。"
            )
            .tabItem { Label("活动", systemImage: "figure.run") }
            .tag(2)

            PlaceholderPage(
                title: "设置",
                note: "小米账号、个人资料与数据备份将在此接入。"
            )
            .tabItem { Label("设置", systemImage: "gearshape") }
            .tag(3)
        }
    }
}

private struct PlaceholderPage: View {
    let title: String
    let note: String

    var body: some View {
        NavigationStack {
            GlassEffectContainer(spacing: 12) {
                VStack(spacing: 12) {
                    Text("M0 骨架")
                        .font(.headline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)

                    VStack(alignment: .leading, spacing: 8) {
                        Text(title)
                            .font(.title2.bold())
                        Text(note)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Button("占位操作") {}
                            .buttonStyle(.glass)
                    }
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassEffect(.regular, in: .rect(cornerRadius: 20))

                    Text("使用 iOS 26 SDK 构建以启用原生 Liquid Glass。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }
                .padding()
            }
            .navigationTitle(title)
        }
    }
}
