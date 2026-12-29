import SwiftUI

/// 能量卡片：基础代谢 + 活动热量 + 总消耗 + 热量来源 + 步数/目标进度。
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
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                Text("千卡 总消耗").font(.caption).foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                energyItem("基础代谢", bmrCalories.map { "\(Int($0.rounded())) kcal" } ?? "—")
                energyItem("活动热量", "\(activeCalories) kcal")
                energyItem("总消耗", totalCalories.map { "\(Int($0.rounded())) kcal" } ?? "—")
            }

            Divider()

            let goal = max(1, stepGoal)
            let frac = Double(steps) / Double(goal)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("步数").font(.subheadline.weight(.medium))
                Spacer(minLength: 0)
                Text("\(steps) / \(stepGoal) 步")
                    .font(.subheadline.monospacedDigit())
                Text("\(Int(min(999.0, (frac * 100).rounded())))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(frac >= 1 ? .green : .secondary)
            }
            MetricBar(value: frac, color: frac >= 1 ? .green : .blue)
        }
    }

    private func energyItem(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.caption.monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sourceLabel(_ source: CaloriesSource) -> String {
        switch source {
        case .heartRate: return "心率估算"
        case .device: return "设备"
        case .none: return "无"
        }
    }
}
