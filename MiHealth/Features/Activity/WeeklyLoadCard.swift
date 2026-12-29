import SwiftUI
import Foundation

/// 本周训练负荷卡片：本周有氧分钟进度 + 状态胶囊 + ACWR/TRIMP + 负荷分项网格。
struct WeeklyLoadCard: View {
    let trainingLoad: TrainingLoadSummary?

    var body: some View {
        GlassCard {
            CardTitle(title: "本周训练负荷", systemImage: "gauge.with.dots.needle.50percent")

            if let load = trainingLoad {
                TrainingLoadContent(load: load, aerobicTitle: "有氧分钟")
            } else {
                Text("加载数据后显示本周有氧时长与负荷状态。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// 趋势页训练负荷卡片：与活动页共用同一内容布局与格式。
struct TrainingLoadCard: View {
    let trainingLoad: TrainingLoadSummary

    var body: some View {
        GlassCard {
            CardTitle(title: "训练负荷", systemImage: "gauge.with.dots.needle.50percent")
            TrainingLoadContent(load: trainingLoad, aerobicTitle: "本周有氧")
        }
    }
}

/// 训练负荷卡片共享内容：进度条 + 状态/ACWR/TRIMP + 急性/慢性/佩戴天数网格 + 校准提示。
struct TrainingLoadContent: View {
    let load: TrainingLoadSummary
    let aerobicTitle: String

    var body: some View {
        let goal = max(1, load.weeklyAerobicGoalMin)
        let frac = load.weeklyAerobicMin / goal

        // 有氧分钟进度
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(aerobicTitle)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
            Spacer(minLength: 0)
            Text("\(Int(load.weeklyAerobicMin.rounded())) / \(Int(goal.rounded())) 分")
                .font(.subheadline.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(TodayFormat.progressPercent(frac))
                .font(.caption.monospacedDigit())
                .foregroundStyle(frac >= 1 ? .green : .secondary)
                .lineLimit(1)
        }
        MetricBar(value: frac, color: frac >= 1 ? .green : .blue)

        // 状态胶囊与 ACWR / TRIMP（一行内合理分布）
        HStack(spacing: 8) {
            Text(WorkoutFormat.loadStatusLabel(load.status))
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(WorkoutFormat.loadStatusColor(load.status).opacity(0.18), in: Capsule())
                .foregroundStyle(WorkoutFormat.loadStatusColor(load.status))
                .lineLimit(1)
            Spacer(minLength: 0)
            Text("ACWR \(acwrText(load.acwr))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }

        MetricGrid(columns: 2) {
            MetricTile(label: "急性负荷（7 天）", value: TodayFormat.double(load.acuteTrimp7d, decimals: 1))
            MetricTile(label: "慢性负荷（28 天）", value: TodayFormat.double(load.chronicTrimp28d, decimals: 1))
            MetricTile(label: "佩戴天数", value: "\(load.wornDays) / \(load.activeSpanDays) 天")
            MetricTile(label: "本周 TRIMP", value: TodayFormat.double(load.weeklyTrimpTotal, decimals: 0))
        }

        if load.calibrating {
            Text("校准中：需 28 天内佩戴 ≥ 14 天且近 7 天 ≥ 4 天")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
    }

    private func acwrText(_ acwr: Double?) -> String {
        guard let acwr = acwr, acwr.isFinite else { return "—" }
        return TodayFormat.double(acwr, decimals: 2)
    }
}
