import SwiftUI
import Foundation
import Charts

/// 压力卡片：均值/峰值/等级 + 四区间条 + 平衡分 + 压力时间线 + 压力×HRV 关联 + 来源标注。
struct StressCard: View {
    let stress: StressAnalysisResult
    let series: [StressSeriesPoint]
    let correlation: StressHrvCorrelation?

    var body: some View {
        GlassCard {
            CardTitle(
                title: "压力",
                systemImage: "brain.head.profile",
                trailing: sourceLabel(stress.source)
            )

            if stress.sampleCount == 0 && stress.avg == nil {
                Text("暂无压力数据")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(stress.avg.map { "\($0)" } ?? "—")
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                    if let level = stress.level {
                        Text(levelLabel(level))
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(levelColor(level).opacity(0.18), in: Capsule())
                            .foregroundStyle(levelColor(level))
                    }
                    Spacer(minLength: 0)
                    Text("峰值 \(stress.max.map { "\($0)" } ?? "—") · 最低 \(stress.min.map { "\($0)" } ?? "—")")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                // 四区间条
                let pct = stress.zonesPct
                VStack(alignment: .leading, spacing: 5) {
                    zoneRow("放松", pct.relaxed, .green)
                    zoneRow("正常", pct.normal, .blue)
                    zoneRow("中等", pct.moderate, .orange)
                    zoneRow("高压", pct.high, .red)
                }

                HStack(spacing: 8) {
                    Text("压力-恢复平衡")
                        .font(.subheadline.weight(.medium))
                    Text(stress.balanceScore.map { "\($0)" } ?? "—")
                        .font(.subheadline.monospacedDigit())
                    if let bs = stress.balanceStatus {
                        Text(balanceLabel(bs))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(balanceColor(bs))
                    }
                    Spacer(minLength: 0)
                    Text("高压 \(stress.highStressMin) 分 · 放松 \(stress.relaxedMin) 分")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }

                if !series.isEmpty {
                    Divider()
                    Text("压力时间线").font(.subheadline.weight(.medium))
                    stressChart
                }
            }

            if let corr = correlation, corr.pairedDays > 0 {
                Divider()
                Text("高压日隔夜 HRV 平均变化 \(TodayFormat.signedPct(corr.hrvDiffPct))")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(corr.hrvDiffPct < 0 ? .orange : .green)
                Text("配对 \(corr.pairedDays) 天 · 高压 \(corr.highStressDays) 天（≥\(corr.thresholdStress)）/ 平静 \(corr.calmDays) 天 · 高压次日 \(TodayFormat.double(corr.highStressNextHrvAvg)) ms / 平静次日 \(TodayFormat.double(corr.calmNextHrvAvg)) ms")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func zoneRow(_ label: String, _ pct: Int, _ color: Color) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.caption2)
                .frame(width: 32, alignment: .leading)
            MetricBar(value: Double(pct) / 100.0, color: color)
            Text(TodayFormat.intPercent(pct))
                .font(.caption2.monospacedDigit())
                .lineLimit(1)
                .frame(width: 36, alignment: .trailing)
        }
    }

    private var stressChart: some View {
        Chart {
            ForEach(series.indices, id: \.self) { i in
                LineMark(
                    x: .value("时间", Date(timeIntervalSince1970: Double(series[i].ts))),
                    y: .value("压力", series[i].value)
                )
                .foregroundStyle(.purple)
                .interpolationMethod(.catmullRom)
            }
        }
        .chartYScale(domain: 0...100)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.hour().minute())
            }
        }
        .frame(height: 90)
    }

    private func sourceLabel(_ source: StressSource?) -> String {
        switch source {
        case .some(.autonomic): return "自研"
        case .some(.device): return "小米原生"
        default: return "—"
        }
    }

    private func levelLabel(_ level: StressLevel) -> String {
        switch level {
        case .relaxed: return "放松"
        case .normal: return "正常"
        case .moderate: return "中等"
        case .high: return "高压"
        }
    }

    private func levelColor(_ level: StressLevel) -> Color {
        switch level {
        case .relaxed: return .green
        case .normal: return .blue
        case .moderate: return .orange
        case .high: return .red
        }
    }

    private func balanceLabel(_ s: StressBalanceStatus) -> String {
        switch s {
        case .restorative: return "恢复型"
        case .balanced: return "平衡"
        case .strained: return "紧绷"
        }
    }

    private func balanceColor(_ s: StressBalanceStatus) -> Color {
        switch s {
        case .restorative: return .green
        case .balanced: return .blue
        case .strained: return .red
        }
    }
}
