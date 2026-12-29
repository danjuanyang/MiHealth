import SwiftUI

/// 恢复度卡片：大分数 + 区间色环 + 分项条 + 备注 + 7 日 HRV 状态。
struct RecoveryCard: View {
    let recovery: RecoveryResult
    let hrvStatus: HrvStatusResult?

    var body: some View {
        GlassCard {
            CardTitle(title: "恢复度", systemImage: "heart.circle", trailing: recovery.calibrating ? "校准中" : nil)

            HStack(alignment: .center, spacing: 16) {
                scoreRing
                VStack(alignment: .leading, spacing: 6) {
                    Text(TodayStyle.recoveryZoneLabel(recovery.zone))
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(TodayStyle.recoveryZoneColor(recovery.zone))
                    if recovery.calibrating {
                        Text("正在建立个人基线（约需 7 晚），分数为占位参考。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if recovery.zone == "pending" {
                        Text("等待睡眠与 HRV 数据后生成恢复度。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let delta = recovery.hrvDeltaPct {
                        Text("较基线 HRV \(TodayFormat.signedPct(delta))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    if let rhrDelta = recovery.rhrDeltaBpm {
                        Text("较基线静息心率 \(TodayFormat.signedDouble(rhrDelta)) bpm")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                }
                Spacer(minLength: 0)
            }

            Divider()

            // 分项
            VStack(alignment: .leading, spacing: 6) {
                componentRow(label: "HRV", value: recovery.hrvComponent)
                componentRow(label: "静息心率", value: recovery.rhrComponent)
                componentRow(label: "睡眠", value: recovery.sleepComponent)
            }

            if recovery.spo2Penalty > 0 {
                Text("夜间血氧偏低扣分 −\(TodayFormat.double(recovery.spo2Penalty, decimals: 0))")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            if !recovery.notes.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(recovery.notes, id: \.self) { note in
                        Text("· \(noteLabel(note))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let status = hrvStatus {
                Divider()
                hrvStatusView(status)
            }
        }
    }

    private var scoreRing: some View {
        ZStack {
            Circle()
                .stroke(Color.gray.opacity(0.2), lineWidth: 10)
            Circle()
                .trim(from: 0, to: CGFloat(ringFraction))
                .stroke(
                    TodayStyle.recoveryZoneColor(recovery.zone),
                    style: StrokeStyle(lineWidth: 10, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
            Text(recovery.score.map { "\($0)" } ?? "—")
                .font(.system(size: 32, weight: .bold, design: .rounded))
        }
        .frame(width: 96, height: 96)
    }

    private var ringFraction: Double {
        guard let score = recovery.score else { return 0 }
        return max(0, min(1, Double(score) / 100.0))
    }

    private func componentRow(label: String, value: Double?) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.caption)
                .lineLimit(1)
                .frame(width: 56, alignment: .leading)
            MetricBar(value: (value ?? 0) / 100.0, color: componentColor(value))
            Text(value.map { "\(Int($0.rounded()))" } ?? "—")
                .font(.caption.monospacedDigit())
                .lineLimit(1)
                .frame(width: 30, alignment: .trailing)
        }
    }

    private func componentColor(_ value: Double?) -> Color {
        guard let value = value else { return .gray }
        if value >= 67 { return .green }
        if value >= 34 { return .yellow }
        return .red
    }

    private func noteLabel(_ note: String) -> String {
        switch note {
        case "no_hrv": return "缺少夜间 HRV 数据"
        case "awaiting_sleep": return "等待睡眠数据"
        case "jet_lag_protected": return "跨时区调整保护已生效"
        case "low_spo2": return "夜间血氧偏低"
        default: return note
        }
    }

    @ViewBuilder
    private func hrvStatusView(_ status: HrvStatusResult) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("7 日 HRV 状态").font(.subheadline.weight(.medium))
                Text(hrvStatusLabel(status.status))
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(hrvStatusColor(status.status).opacity(0.18), in: Capsule())
                    .foregroundStyle(hrvStatusColor(status.status))
            }
            if let mean = status.rolling7dGeoMean {
                Text("7 日均值 \(TodayFormat.double(mean)) ms"
                     + (status.deltaPct.map { " · \(TodayFormat.signedPct($0))" } ?? ""))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            if let z = status.zScore {
                Text("Z 分数 \(TodayFormat.signedDouble(z, decimals: 1))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if status.status == .calibrating {
                Text("需 7 天内 ≥ 3 晚且 60 天基线 ≥ 14 晚 HRV")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func hrvStatusLabel(_ s: HrvTrendStatus) -> String {
        switch s {
        case .balanced: return "平衡"
        case .unbalancedLow: return "偏低失衡"
        case .low: return "偏低"
        case .unbalancedHigh: return "偏高"
        case .calibrating: return "校准中"
        }
    }

    private func hrvStatusColor(_ s: HrvTrendStatus) -> Color {
        switch s {
        case .balanced: return .green
        case .unbalancedLow: return .yellow
        case .low: return .red
        case .unbalancedHigh: return .orange
        case .calibrating: return .gray
        }
    }
}
