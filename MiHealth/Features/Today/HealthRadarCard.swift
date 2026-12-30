import SwiftUI

/// 健康异常雷达卡片：整体状态 + 4 项信号行 + 原因码 + 建议休息提示。
struct HealthRadarCard: View {
    let monitor: HealthMonitorResult

    private static let signalOrder: [HealthSignalKey] = [.rhr, .hrv, .spo2, .breathRate]

    var body: some View {
        GlassCard {
            CardTitle(
                title: "健康雷达",
                systemImage: "waveform.path.ecg",
                trailing: TodayStyle.healthStatusLabel(monitor.status)
            )

            HStack(spacing: 8) {
                Circle()
                    .fill(TodayStyle.healthStatusColor(monitor.status))
                    .frame(width: 10, height: 10)
                Text(statusDescription(monitor.status))
                    .font(.subheadline)
                Spacer(minLength: 0)
            }

            VStack(alignment: .leading, spacing: 8) {
                ForEach(Self.signalOrder, id: \.rawValue) { key in
                    signalRow(key: key)
                }
            }

            if monitor.status == .calibrating {
                Text("正在建立 60 天个人基线，暂不触发异常告警。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !monitor.reasonCodes.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(monitor.reasonCodes, id: \.rawValue) { code in
                        Text("· \(reasonLabel(code))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if monitor.recommendRest {
                Text("今日建议负荷 0–25%")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.red)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.red.opacity(0.12), in: Capsule())
            }
        }
    }

    private func statusDescription(_ status: HealthMonitorStatus) -> String {
        switch status {
        case .normal: return "生理信号正常"
        case .watch: return "有信号需要留意"
        case .alert: return "检测到异常信号，建议减量休息"
        case .calibrating: return "校准中"
        }
    }

    private func signal(for key: HealthSignalKey) -> HealthMonitorSignal? {
        monitor.signals.first { $0.key == key }
    }

    private func signalRow(key: HealthSignalKey) -> some View {
        let s = signal(for: key)
        let severity = s?.severity ?? .noData
        return HStack(spacing: 8) {
            Circle()
                .fill(TodayStyle.severityColor(severity))
                .frame(width: 8, height: 8)
            Text(signalLabel(key))
                .font(.caption)
                .lineLimit(1)
                .frame(width: 72, alignment: .leading)
            Text(signalValueText(key, s))
                .font(.caption.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let z = s?.zScore {
                Text("Z \(TodayFormat.signedDouble(z, decimals: 1))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if let delta = s?.delta {
                Text(signalDeltaText(key, delta))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(TodayStyle.severityColor(severity))
            }
        }
    }

    private func signalLabel(_ key: HealthSignalKey) -> String {
        switch key {
        case .rhr: return "静息心率"
        case .hrv: return "HRV"
        case .spo2: return "夜间血氧"
        case .breathRate: return "呼吸频率"
        }
    }

    private func signalValueText(_ key: HealthSignalKey, _ s: HealthMonitorSignal?) -> String {
        guard let value = s?.value else { return "—" }
        switch key {
        case .rhr: return "\(Int(value.rounded())) bpm"
        case .hrv: return "\(TodayFormat.double(value)) ms"
        case .spo2: return TodayFormat.percent(value, decimals: 1)
        case .breathRate: return "\(TodayFormat.double(value)) 次/分"
        }
    }

    private func signalDeltaText(_ key: HealthSignalKey, _ delta: Double) -> String {
        switch key {
        case .rhr: return TodayFormat.signedDouble(delta) + " bpm"
        case .hrv: return TodayFormat.signedPct(delta)
        case .spo2: return TodayFormat.signedDouble(delta) + "pt"
        case .breathRate: return TodayFormat.signedDouble(delta) + " 次/分"
        }
    }

    private func reasonLabel(_ code: HealthMonitorReasonCode) -> String {
        switch code {
        case .rhrHrvStrain: return "静息心率与 HRV 同时偏离基线"
        case .lowSpo2: return "夜间血氧偏低"
        case .rhrSpike: return "静息心率明显升高"
        case .hrvDrop: return "夜间 HRV 明显下降"
        case .breathRateElevated: return "夜间呼吸频率升高"
        }
    }
}
