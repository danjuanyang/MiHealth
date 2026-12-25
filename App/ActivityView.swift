import SwiftUI
import Charts

struct ActivityView: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        NavigationStack {
            Group {
                if let r = app.report {
                    let week = Array(r.trend.suffix(7))
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                                card("7 日步数", "\(week.reduce(0) { $0 + $1.steps })")
                                card("7 日活动热量", "\(week.reduce(0) { $0 + $1.activeCalories }) kcal")
                                card("周有氧目标", "\(r.trainingLoad.weeklyAerobicMin) / \(r.trainingLoad.weeklyAerobicGoalMin) 分钟")
                                card("ACWR", r.trainingLoad.acwr.map { String(format: "%.2f", $0) } ?? "校准中")
                            }
                            VStack(alignment: .leading) {
                                Text("近 7 日负荷（%）").font(.headline)
                                Chart(week) { p in
                                    BarMark(x: .value("日期", String(p.date.suffix(5))), y: .value("负荷", p.strainPct))
                                    RuleMark(y: .value("目标上限", p.targetMaxPct))
                                        .foregroundStyle(.orange.opacity(0.6))
                                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                                }
                                .frame(height: 200)
                            }
                            .padding()
                            .modifier(Theme.GlassCard())
                        }
                        .padding()
                    }
                } else {
                    ContentUnavailableView("尚无活动数据", systemImage: "figure.run")
                }
            }
            .navigationTitle("活动")
        }
    }

    private func card(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.headline)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}
