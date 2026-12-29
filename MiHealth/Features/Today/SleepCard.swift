import SwiftUI

/// 睡眠卡片：分数/时长/分期堆叠条/入睡醒来/规律性/心率下降/呼吸/分期时间轴。
struct SleepCard: View {
    let sleep: SleepAnalysisResult
    let stages: [SleepStage]

    var body: some View {
        GlassCard {
            CardTitle(
                title: "睡眠",
                systemImage: "moon.zzz",
                trailing: sleep.hasOvernight ? nil : "无夜间睡眠"
            )

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(sleep.score.map { "\($0)" } ?? "—")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                Text("分").font(.subheadline).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text(TodayFormat.minutes(sleep.durationMin))
                    .font(.title3.weight(.semibold))
                Text("/ 需求 \(TodayFormat.minutes(sleep.sleepNeedMin))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            // 分期堆叠条与图例
            VStack(alignment: .leading, spacing: 6) {
                SegmentBar(segments: [
                    .init(id: 3, value: Double(sleep.deepMin), color: .indigo),
                    .init(id: 4, value: Double(sleep.remMin), color: .purple),
                    .init(id: 2, value: Double(sleep.lightMin), color: .blue.opacity(0.55)),
                    .init(id: 5, value: Double(sleep.awakeMin), color: .orange.opacity(0.8)),
                ])
                HStack(spacing: 8) {
                    LegendDot(color: .indigo, label: "深睡", value: "\(sleep.deepMin) 分")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    LegendDot(color: .purple, label: "REM", value: "\(sleep.remMin) 分")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    LegendDot(color: .blue.opacity(0.55), label: "浅睡", value: "\(sleep.lightMin) 分")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    LegendDot(color: .orange.opacity(0.8), label: "清醒", value: "\(sleep.awakeMin) 分")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            // 核心指标网格
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], alignment: .leading, spacing: 8) {
                infoItem("主夜间时长", TodayFormat.minutes(sleep.primaryDurationMin))
                infoItem("睡眠效率", TodayFormat.intPercent(sleep.efficiency))
                infoItem("恢复性睡眠", TodayFormat.intPercent(sleep.restorativePct))
                infoItem("睡眠债", sleep.debtMin > 0 ? TodayFormat.minutes(sleep.debtMin) : "无")
                infoItem("入睡", TodayFormat.clock(sleep.bedtimeTs, tzOffsetMin: sleep.tzOffsetMin))
                infoItem("醒来", TodayFormat.clock(sleep.wakeTimeTs, tzOffsetMin: sleep.tzOffsetMin))
                infoItem("入睡潜伏期", sleep.sleepLatencyMin.map { "\($0) 分" } ?? "—")
                infoItem("觉醒次数", sleep.awakeningsCount.map { "\($0) 次" } ?? "—")
            }

            if sleep.napMin > 0 || sleep.napCreditMin > 0 {
                Text("日间午睡 \(sleep.napMin) 分 · 折抵睡眠债 \(sleep.napCreditMin) 分")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            if !stages.isEmpty {
                Divider()
                Text("睡眠分期").font(.subheadline.weight(.medium))
                SleepStagesChart(stages: stages)
            }

            // 规律性
            if let reg = sleep.regularity {
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text("规律性").font(.subheadline.weight(.medium))
                        Text(regularityLabel(reg.status))
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(regularityColor(reg.status).opacity(0.18), in: Capsule())
                            .foregroundStyle(regularityColor(reg.status))
                        Spacer(minLength: 0)
                        Text("指数 \(reg.score)").font(.caption).foregroundStyle(.secondary)
                    }
                    Text("入睡波动 ±\(reg.bedtimeStdMin) 分 · 醒来波动 ±\(reg.wakeTimeStdMin) 分"
                         + (reg.socialJetlagMin.map { " · 社交时差 \($0) 分" } ?? ""))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            // 夜间心率下降
            if let dip = sleep.hrDip {
                HStack(spacing: 6) {
                    Text("夜间心率下降").font(.subheadline.weight(.medium))
                    Text(hrDipLabel(dip.status))
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.teal.opacity(0.15), in: Capsule())
                        .foregroundStyle(.teal)
                    Spacer(minLength: 0)
                    Text("最低 \(dip.nadirBpm) bpm · 睡眠 \(TodayFormat.intPercent(dip.nadirPct)) 处")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }

            // 呼吸
            if sleep.breathRate != nil || sleep.breathStatus != nil {
                HStack(spacing: 6) {
                    Text("夜间呼吸").font(.subheadline.weight(.medium))
                    if let bs = sleep.breathStatus {
                        Text(breathLabel(bs))
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(breathColor(bs).opacity(0.18), in: Capsule())
                            .foregroundStyle(breathColor(bs))
                    }
                    Spacer(minLength: 0)
                    Text(breathDetail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
        }
    }

    private var breathDetail: String {
        var parts: [String] = []
        if let rate = sleep.breathRate {
            parts.append("\(TodayFormat.double(rate)) 次/分")
        }
        if let q = sleep.breathQuality {
            parts.append("质量 \(q)")
        }
        if let base = sleep.breathRateBaseline {
            parts.append("基线 \(TodayFormat.double(base))")
        }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    private func infoItem(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(value)
                .font(.caption.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func regularityLabel(_ s: SleepRegularityStatus) -> String {
        switch s {
        case .consistent: return "规律"
        case .moderate: return "一般"
        case .irregular: return "不规律"
        }
    }

    private func regularityColor(_ s: SleepRegularityStatus) -> Color {
        switch s {
        case .consistent: return .green
        case .moderate: return .yellow
        case .irregular: return .orange
        }
    }

    private func hrDipLabel(_ s: OvernightHrDipStatus) -> String {
        switch s {
        case .early: return "早段"
        case .mid: return "中段"
        case .late: return "晚段"
        }
    }

    private func breathLabel(_ s: BreathStatus) -> String {
        switch s {
        case .normal: return "正常"
        case .elevated: return "偏高"
        case .low: return "偏低"
        case .watch: return "留意"
        }
    }

    private func breathColor(_ s: BreathStatus) -> Color {
        switch s {
        case .normal: return .green
        case .elevated: return .orange
        case .low: return .yellow
        case .watch: return .red
        }
    }
}
