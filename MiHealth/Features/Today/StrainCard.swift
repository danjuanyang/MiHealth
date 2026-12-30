import SwiftUI
import Foundation
import Charts

/// 负荷卡片：核心指标 + 五区间横向条 + 心率折线与每小时步数图（Swift Charts）。
struct StrainCard: View {
    let strain: StrainResult
    let heartRateSeries: [HeartRateSeriesPoint]
    let hourlySteps: [HourlyStep]?

    private static let zoneLabels = ["Z1 轻松", "Z2 有氧", "Z3 节奏", "Z4 阈值", "Z5 无氧"]
    private static let zoneColors: [Color] = [.blue, .green, .yellow, .orange, .red]

    var body: some View {
        GlassCard {
            CardTitle(title: "负荷", systemImage: "flame", trailing: "指数 \(TodayFormat.double(strain.strainIndex)) / 21")

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(TodayFormat.percent(strain.strainPct, decimals: 0))
                    .font(.title.weight(.bold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text("TRIMP \(TodayFormat.double(strain.rawTrimp, decimals: 0))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }

            MetricBar(value: strain.strainPct / 100.0, color: .orange)

            // 心率参数（2×2 网格，避免四列挤压换行）
            MetricGrid(columns: 2) {
                MetricTile(label: "峰值心率", value: strain.peakBpm.map { "\(Int($0.rounded())) bpm" } ?? "—")
                MetricTile(label: "平均心率", value: strain.avgBpm.map { "\(Int($0.rounded())) bpm" } ?? "—")
                MetricTile(label: "最大心率", value: "\(Int(strain.maxHrUsed.rounded())) bpm")
                MetricTile(label: "静息心率", value: "\(Int(strain.restingHrUsed.rounded())) bpm")
            }

            Divider()

            // 五区间
            let zones = zoneArray
            let maxZone = max(1.0, zones.map { $0.minutes }.max() ?? 1.0)
            VStack(alignment: .leading, spacing: 5) {
                ForEach(zones.indices, id: \.self) { idx in
                    HStack(spacing: 8) {
                        Text(zones[idx].label)
                            .font(.caption2)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .frame(width: 56, alignment: .leading)
                        MetricBar(value: zones[idx].minutes / maxZone, color: zones[idx].color)
                        Text("\(TodayFormat.double(zones[idx].minutes, decimals: 0)) 分")
                            .font(.caption2.monospacedDigit())
                            .lineLimit(1)
                            .frame(width: 44, alignment: .trailing)
                    }
                }
            }

            if !heartRateSeries.isEmpty {
                Divider()
                Text("心率曲线").font(.subheadline.weight(.medium))
                heartRateChart
            }

            if let steps = hourlySteps, !steps.isEmpty {
                Text("每小时步数").font(.subheadline.weight(.medium))
                hourlyStepsChart(steps)
            }

            Text("离腕超过 15 分钟不计入负荷")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private struct ZoneRow {
        let label: String
        let minutes: Double
        let color: Color
    }

    private var zoneArray: [ZoneRow] {
        let z = strain.zones
        let mins = [z.zone1, z.zone2, z.zone3, z.zone4, z.zone5]
        return mins.enumerated().map { item in
            ZoneRow(label: Self.zoneLabels[item.offset], minutes: item.element, color: Self.zoneColors[item.offset])
        }
    }

    private var heartRateChart: some View {
        Chart {
            ForEach(heartRateSeries.indices, id: \.self) { i in
                LineMark(
                    x: .value("时间", Date(timeIntervalSince1970: Double(heartRateSeries[i].ts))),
                    y: .value("心率", heartRateSeries[i].bpm)
                )
                .foregroundStyle(.red)
                .interpolationMethod(.catmullRom)
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.hour().minute())
            }
        }
        .frame(height: 90)
    }

    private func hourlyStepsChart(_ steps: [HourlyStep]) -> some View {
        Chart {
            ForEach(steps.indices, id: \.self) { i in
                BarMark(
                    x: .value("时间", Date(timeIntervalSince1970: Double(steps[i].ts))),
                    y: .value("步数", steps[i].steps)
                )
                .foregroundStyle(.blue.opacity(0.5))
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.hour().minute())
            }
        }
        .frame(height: 70)
    }
}
