import SwiftUI
import Foundation

/// 压力×HRV 关联卡片：高压力日 vs 平静日的次日晨间 HRV 对比、配对天数与阈值。
struct StressHrvCard: View {
    let correlation: StressHrvCorrelation?
    let source: StressSource?

    var body: some View {
        GlassCard {
            CardTitle(
                title: "压力 × HRV 关联",
                systemImage: "brain.head.profile",
                trailing: sourceLabel(source)
            )

            if let corr = correlation, corr.pairedDays > 0 {
                Text("高压力日的次日晨间 HRV 平均变化 \(TodayFormat.signedPct(corr.hrvDiffPct))")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(corr.hrvDiffPct < 0 ? .orange : .green)

                HStack(spacing: 12) {
                    statItem(
                        "高压力日次日",
                        TodayFormat.double(corr.highStressNextHrvAvg) + " ms",
                        detail: "\(corr.highStressDays) 天（压力 ≥\(corr.thresholdStress)）",
                        color: .orange
                    )
                    statItem(
                        "平静日次日",
                        TodayFormat.double(corr.calmNextHrvAvg) + " ms",
                        detail: "\(corr.calmDays) 天",
                        color: .green
                    )
                }

                Text("配对 \(corr.pairedDays) 天 · 压力阈值 \(corr.thresholdStress)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                if corr.hrvDiffPct < 0 {
                    Text("高压力日后第二天 HRV 偏低，提示压力可能影响夜间恢复。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if corr.hrvDiffPct > 0 {
                    Text("高压力日后第二天 HRV 未下降，当前压力对恢复的影响有限。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("高压力日与平静日的次日 HRV 持平。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("暂无足够的压力与隔夜 HRV 配对数据（需要连续多日的压力与睡眠数据）。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func statItem(_ label: String, _ value: String, detail: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(label).font(.caption2).foregroundStyle(.secondary)
            }
            Text(value)
                .font(.headline.monospacedDigit())
                .foregroundStyle(color)
            Text(detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }

    private func sourceLabel(_ source: StressSource?) -> String {
        switch source {
        case .some(.autonomic): return "压力来源：自研"
        case .some(.device): return "压力来源：小米原生"
        default: return "压力来源：—"
        }
    }
}
