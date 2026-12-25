import SwiftUI
import Charts

struct TrendsView: View {
    @EnvironmentObject var app: AppState
    @State private var range: Int = 7

    var body: some View {
        NavigationStack {
            Group {
                if let r = app.report {
                    let points = Array(r.trend.suffix(range))
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            Picker("范围", selection: $range) {
                                Text("7 天").tag(7)
                                Text("30 天").tag(30)
                            }.pickerStyle(.segmented)

                            VStack(alignment: .leading) {
                                Text("恢复度").font(.headline)
                                Chart(points) { p in
                                    if let score = p.recoveryScore {
                                        LineMark(x: .value("日期", String(p.date.suffix(5))), y: .value("恢复度", score))
                                            .foregroundStyle(Theme.zoneColor(r.recovery.zone))
                                        PointMark(x: .value("日期", String(p.date.suffix(5))), y: .value("恢复度", score))
                                    }
                                }
                                .frame(height: 180)
                            }
                            .padding()
                            .modifier(Theme.GlassCard())

                            VStack(alignment: .leading) {
                                Text("睡眠分数").font(.headline)
                                Chart(points) { p in
                                    if let score = p.sleepScore {
                                        BarMark(x: .value("日期", String(p.date.suffix(5))), y: .value("睡眠", score))
                                    }
                                }
                                .frame(height: 160)
                            }
                            .padding()
                            .modifier(Theme.GlassCard())
                        }
                        .padding()
                    }
                } else {
                    ContentUnavailableView("尚无趋势数据", systemImage: "chart.line.uptrend.xyaxis")
                }
            }
            .navigationTitle("趋势")
        }
    }
}
