import SwiftUI

/// 多期对比卡片：今日 vs 7 日均值 vs 30 日均值（9 项指标）。
struct ComparisonCard: View {
    let comparison: PeriodComparisonResult

    var body: some View {
        GlassCard {
            CardTitle(title: "多期对比", systemImage: "chart.bar.xaxis")
            Text("7 天样本 \(comparison.days7d) 天 · 30 天样本 \(comparison.days30d) 天")
                .font(.caption)
                .foregroundStyle(.secondary)

            if comparison.rows.isEmpty {
                Text("数据不足，暂无可对比指标")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(comparison.rows.indices, id: \.self) { i in
                        rowView(comparison.rows[i])
                    }
                }
            }

            if !comparison.excludedMetrics.isEmpty {
                Text("数据不足：" + comparison.excludedMetrics.map { label($0) }.joined(separator: "、"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func rowView(_ row: ComparisonMetricRow) -> some View {
        HStack(spacing: 6) {
            Text(label(row.key))
                .font(.caption)
                .frame(width: 56, alignment: .leading)
            Text(text(for: row.key, value: row.todayValue))
                .font(.caption.monospacedDigit())
                .frame(maxWidth: .infinity, alignment: .leading)
            statCell(row.w7, key: row.key)
            statCell(row.w30, key: row.key)
        }
    }

    private func statCell(_ stat: ComparisonWindowStat, key: ComparisonMetricKey) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            if let delta = stat.delta {
                Text(TodayStyle.sentimentArrow(stat.sentiment) + " " + text(for: key, signed: delta))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(TodayStyle.sentimentColor(stat.sentiment))
            } else {
                Text("—")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Text(stat.avg.map { text(for: key, value: $0) } ?? "—")
                .font(.system(size: 9).monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .frame(width: 78, alignment: .trailing)
    }

    private func label(_ key: ComparisonMetricKey) -> String {
        switch key {
        case .recovery: return "恢复度"
        case .hrv: return "HRV"
        case .rhr: return "静息心率"
        case .sleep: return "睡眠"
        case .spo2: return "血氧"
        case .steps: return "步数"
        case .activeCalories: return "活动热量"
        case .strain: return "负荷"
        case .stress: return "压力"
        }
    }

    private func text(for key: ComparisonMetricKey, value: Double) -> String {
        switch key {
        case .recovery: return "\(Int(value.rounded()))"
        case .hrv: return TodayFormat.double(value) + " ms"
        case .rhr: return TodayFormat.double(value) + " bpm"
        case .sleep: return TodayFormat.compactMinutes(value)
        case .spo2: return TodayFormat.double(value) + "%"
        case .steps: return "\(Int(value.rounded()))"
        case .activeCalories: return "\(Int(value.rounded())) kcal"
        case .strain: return TodayFormat.double(value, decimals: 0) + "%"
        case .stress: return "\(Int(value.rounded()))"
        }
    }

    private func text(for key: ComparisonMetricKey, signed delta: Double) -> String {
        switch key {
        case .recovery: return TodayFormat.signedDouble(delta, decimals: 0)
        case .hrv: return TodayFormat.signedDouble(delta) + " ms"
        case .rhr: return TodayFormat.signedDouble(delta) + " bpm"
        case .sleep: return TodayFormat.signedDouble(delta, decimals: 0) + " 分"
        case .spo2: return TodayFormat.signedDouble(delta) + "%"
        case .steps: return TodayFormat.signedDouble(delta, decimals: 0)
        case .activeCalories: return TodayFormat.signedDouble(delta, decimals: 0)
        case .strain: return TodayFormat.signedDouble(delta, decimals: 0) + "%"
        case .stress: return TodayFormat.signedDouble(delta, decimals: 0)
        }
    }
}
