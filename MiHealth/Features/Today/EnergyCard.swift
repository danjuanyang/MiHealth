import SwiftUI

/// 能量卡片：总消耗主数字 + 基础代谢 / 活动热量两列指标 + 热量来源 + 步数/目标进度。
struct EnergyCard: View {
    let bmrCalories: Double?
    let activeCalories: Int
    let totalCalories: Double?
    let caloriesSource: CaloriesSource
    let steps: Int
    let stepGoal: Int

    var body: some View {
        GlassCard {
            CardTitle(title: "能量", systemImage: "bolt.fill", trailing: sourceLabel(caloriesSource))

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(totalCalories.map { "\(Int($0.rounded()))" } ?? "—")
                    .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text("千卡 · 总消耗")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }

            MetricGrid(columns: 2) {
                MetricTile(label: "基础代谢", value: kcalText(bmrCalories))
                MetricTile(label: "活动热量", value: "\(activeCalories) kcal")
            }

            Divider()

            let goal = max(1, stepGoal)
            let frac = Double(steps) / Double(goal)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("步数").font(.subheadline.weight(.medium))
                Spacer(minLength: 0)
                Text("\(steps) / \(stepGoal) 步")
                    .font(.subheadline.monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(TodayFormat.progressPercent(frac))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(frac >= 1 ? .green : .secondary)
                    .lineLimit(1)
            }
            MetricBar(value: frac, color: frac >= 1 ? .green : .blue)
        }
    }

    private func kcalText(_ v: Double?) -> String {
        guard let v = v, v.isFinite else { return "—" }
        return "\(Int(v.rounded())) kcal"
    }

    private func sourceLabel(_ source: CaloriesSource) -> String {
        switch source {
        case .heartRate: return "心率估算"
        case .device: return "设备"
        case .none: return "无"
        }
    }
}
