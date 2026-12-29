import SwiftUI
import Foundation

/// 本周训练负荷卡片：本周有氧分钟 vs 目标（150）、本周 TRIMP 总量、ACWR 与负荷状态。
struct WeeklyLoadCard: View {
    let trainingLoad: TrainingLoadSummary?

    var body: some View {
        GlassCard {
            CardTitle(title: "本周训练负荷", systemImage: "gauge.with.dots.needle.50percent")

            if let load = trainingLoad {
                content(load)
            } else {
                Text("加载数据后显示本周有氧时长与负荷状态。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func content(_ load: TrainingLoadSummary) -> some View {
        let goal = max(1, load.weeklyAerobicGoalMin)
        let frac = load.weeklyAerobicMin / goal

        // 有氧分钟进度
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("有氧分钟").font(.subheadline.weight(.medium))
            Spacer(minLength: 0)
            Text("\(Int(load.weeklyAerobicMin.rounded())) / \(Int(goal.rounded())) 分")
                .font(.subheadline.monospacedDigit())
            Text("\(Int(min(999, (frac * 100).rounded())))%")
                .font(.caption.monospacedDigit())
                .foregroundStyle(frac >= 1 ? .green : .secondary)
        }
        MetricBar(value: frac, color: frac >= 1 ? .green : .blue)

        // 状态与 ACWR
        HStack(spacing: 8) {
            Text(WorkoutFormat.loadStatusLabel(load.status))
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(WorkoutFormat.loadStatusColor(load.status).opacity(0.18), in: Capsule())
                .foregroundStyle(WorkoutFormat.loadStatusColor(load.status))
            if let acwr = load.acwr {
                Text("ACWR \(TodayFormat.double(acwr, decimals: 2))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            } else {
                Text("ACWR —")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Text("本周 TRIMP \(TodayFormat.double(load.weeklyTrimpTotal, decimals: 0))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }

        HStack(spacing: 12) {
            statItem("急性负荷（7 天）", TodayFormat.double(load.acuteTrimp7d, decimals: 1))
            statItem("慢性负荷（28 天）", TodayFormat.double(load.chronicTrimp28d, decimals: 1))
            statItem("佩戴天数", "\(load.wornDays) / \(load.activeSpanDays)")
        }

        if load.calibrating {
            Text("正在校准负荷基线：需要 28 天内累计佩戴 ≥ 14 天且近 7 天佩戴 ≥ 4 天。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func statItem(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.caption.monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 趋势页训练负荷卡片：本周有氧进度 + ACWR/状态 + 急性/慢性负荷。
struct TrainingLoadCard: View {
    let trainingLoad: TrainingLoadSummary

    var body: some View {
        GlassCard {
            CardTitle(title: "训练负荷", systemImage: "gauge.with.dots.needle.50percent")

            let goal = max(1, trainingLoad.weeklyAerobicGoalMin)
            let frac = trainingLoad.weeklyAerobicMin / goal

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("本周有氧")
                    .font(.subheadline.weight(.medium))
                Spacer(minLength: 0)
                Text("\(Int(trainingLoad.weeklyAerobicMin.rounded())) / \(Int(goal.rounded())) 分")
                    .font(.subheadline.monospacedDigit())
                Text("\(Int(min(999, (frac * 100).rounded())))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(frac >= 1 ? .green : .secondary)
            }
            MetricBar(value: frac, color: frac >= 1 ? .green : .blue)

            HStack(spacing: 8) {
                Text(WorkoutFormat.loadStatusLabel(trainingLoad.status))
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(
                        WorkoutFormat.loadStatusColor(trainingLoad.status).opacity(0.18),
                        in: Capsule()
                    )
                    .foregroundStyle(WorkoutFormat.loadStatusColor(trainingLoad.status))
                if let acwr = trainingLoad.acwr {
                    Text("ACWR \(TodayFormat.double(acwr, decimals: 2))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    Text("ACWR —")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Text("本周 TRIMP \(TodayFormat.double(trainingLoad.weeklyTrimpTotal, decimals: 0))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                statItem("急性负荷（7 天）", TodayFormat.double(trainingLoad.acuteTrimp7d, decimals: 1))
                statItem("慢性负荷（28 天）", TodayFormat.double(trainingLoad.chronicTrimp28d, decimals: 1))
                statItem("佩戴天数", "\(trainingLoad.wornDays) / \(trainingLoad.activeSpanDays)")
            }

            if trainingLoad.calibrating {
                Text("正在校准负荷基线：需要 28 天内累计佩戴 ≥ 14 天且近 7 天佩戴 ≥ 4 天。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func statItem(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.caption.monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
