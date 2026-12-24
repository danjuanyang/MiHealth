import SwiftUI
import UIKit
import MiHealthCore

// MARK: - 今日 vs. 7 天 vs. 30 天对比表

struct MetricComparisonCard: View {
    let comparison: PeriodComparisonResult?
    var loading: Bool = false

    private static let recoveryKeys: Set<ComparisonMetricKey> = [.recovery, .hrv, .rhr, .sleep, .spo2]

    private func metricLabel(_ key: ComparisonMetricKey) -> String {
        switch key {
        case .recovery: return Copy.comparisonMetricRecovery
        case .hrv: return Copy.comparisonMetricHrv
        case .rhr: return Copy.comparisonMetricRhr
        case .sleep: return Copy.comparisonMetricSleep
        case .spo2: return Copy.comparisonMetricSpo2
        case .steps: return Copy.comparisonMetricSteps
        case .activeCalories: return Copy.comparisonMetricActiveBurn
        case .strain: return Copy.comparisonMetricStrain
        case .stress: return Copy.comparisonMetricStress
        }
    }

    private func metricIcon(_ key: ComparisonMetricKey) -> (name: String, color: Color) {
        switch key {
        case .recovery: return ("waveform.path.ecg", Palette.emerald)
        case .hrv: return ("heart.text.square", Palette.emerald)
        case .rhr: return ("heart.fill", Palette.rose)
        case .sleep: return ("moon.fill", Palette.indigo)
        case .spo2: return ("wind", Palette.sky)
        case .steps: return ("figure.walk", Palette.amber)
        case .activeCalories: return ("flame.fill", Palette.amber)
        case .strain: return ("bolt.fill", Palette.cyan)
        case .stress: return ("brain.head.profile", Palette.sky)
        }
    }

    private func unitSuffix(_ key: ComparisonMetricKey) -> String {
        switch key {
        case .hrv: return "ms"
        case .rhr: return "bpm"
        case .activeCalories: return "kcal"
        default: return ""
        }
    }

    private func formatValue(_ key: ComparisonMetricKey, _ val: Double) -> String {
        switch key {
        case .recovery, .strain:
            return "\(JsMath.roundInt(val))%"
        case .hrv:
            return Fmt.fixed(val, 1)
        case .rhr:
            return val == val.rounded() ? "\(Int(val))" : Fmt.fixed(val, 1)
        case .sleep:
            return Fmt.minutes(val)
        case .spo2:
            return "\(Fmt.fixed(val, 1))%"
        case .steps, .activeCalories:
            return Fmt.groupedInteger(val)
        case .stress:
            return "\(JsMath.roundInt(val))"
        }
    }

    private func formatDelta(_ key: ComparisonMetricKey, _ delta: Double) -> String {
        let sign = delta > 0 ? "+" : (delta < 0 ? "-" : "")
        let abs = Swift.abs(delta)
        switch key {
        case .recovery, .strain:
            return "\(sign)\(JsMath.roundInt(abs))%"
        case .hrv, .rhr:
            return "\(sign)\(abs == abs.rounded() ? "\(Int(abs))" : Fmt.fixed(abs, 1))"
        case .sleep:
            let mins = JsMath.roundInt(abs)
            if mins >= 60 {
                let h = mins / 60
                let m = mins % 60
                return m > 0 ? "\(sign)\(h)h\(m)m" : "\(sign)\(h)h"
            }
            return "\(sign)\(mins)m"
        case .spo2:
            return "\(sign)\(Fmt.fixed(abs, 1))%"
        case .steps, .activeCalories:
            return "\(sign)\(Fmt.groupedInteger(abs))"
        case .stress:
            return "\(sign)\(JsMath.roundInt(abs))"
        }
    }

    private func deltaColor(_ sentiment: ComparisonSentiment) -> (fg: Color, bg: Color) {
        switch sentiment {
        case .positive: return (Palette.emerald, Palette.emerald.opacity(0.14))
        case .negative: return (Palette.amber, Palette.amber.opacity(0.14))
        case .neutral: return (Color(uiColor: .secondaryLabel), Color(uiColor: .tertiarySystemFill))
        }
    }

    var body: some View {
        if loading && comparison == nil {
            SolidCard {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Palette.tileBackground.opacity(0.6))
                    .frame(height: 176)
            }
        } else if let comparison, !(comparison.rows.isEmpty && comparison.excludedMetrics.isEmpty) {
            SolidCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .center, spacing: 6) {
                        CardTitle(Copy.comparisonTitle, systemImage: "chart.bar.fill", color: Palette.emerald, tip: Copy.tipComparison)
                        Spacer(minLength: 4)
                        Text(comparison.targetDate)
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }

                    let recoveryRows = comparison.rows.filter { Self.recoveryKeys.contains($0.key) }
                    let activityRows = comparison.rows.filter { !Self.recoveryKeys.contains($0.key) }

                    if !recoveryRows.isEmpty || !activityRows.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            if !recoveryRows.isEmpty {
                                groupTable(Copy.comparisonGroupRecovery, recoveryRows, comparison)
                            }
                            if !activityRows.isEmpty {
                                groupTable(Copy.comparisonGroupActivity, activityRows, comparison)
                            }
                        }
                    }

                    if !comparison.excludedMetrics.isEmpty {
                        let names = comparison.excludedMetrics.map { metricLabel($0) }.joined(separator: "、")
                        Text(Copy.fill(Copy.comparisonExcludedFooter, ["metrics": names]))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 2)
                    }
                }
            }
        }
    }

    private func groupTable(_ title: String, _ rows: [ComparisonMetricRow], _ comparison: PeriodComparisonResult) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // 表头
            HStack(spacing: 4) {
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(Copy.comparisonColToday)
                    .frame(width: 52, alignment: .trailing)
                Text(headerWindowTitle(Copy.comparisonCol7d, comparison.days7d))
                    .frame(width: 74, alignment: .trailing)
                Text(headerWindowTitle(Copy.comparisonCol30d, comparison.days30d))
                    .frame(width: 74, alignment: .trailing)
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .padding(.bottom, 6)

            Divider().opacity(0.6)

            ForEach(rows.indices, id: \.self) { idx in
                let row = rows[idx]
                let icon = metricIcon(row.key)
                let unit = unitSuffix(row.key)
                HStack(spacing: 4) {
                    HStack(spacing: 4) {
                        Image(systemName: icon.name)
                            .font(.caption2)
                            .foregroundStyle(icon.color)
                            .frame(width: 14)
                        Text(metricLabel(row.key))
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        if !unit.isEmpty {
                            Text("(\(unit))")
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 2)
                    Text(formatValue(row.key, row.todayValue))
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .frame(width: 52, alignment: .trailing)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    windowCell(row.key, row.w7)
                        .frame(width: 74, alignment: .trailing)
                    windowCell(row.key, row.w30)
                        .frame(width: 74, alignment: .trailing)
                }
                .padding(.vertical, 6)
                if idx < rows.count - 1 {
                    Divider().opacity(0.35)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(Palette.tileBackground.opacity(0.55), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.05), lineWidth: 1))
    }

    private func headerWindowTitle(_ base: String, _ days: Int) -> String {
        days > 0 ? "\(base) (\(days)d)" : base
    }

    @ViewBuilder
    private func windowCell(_ key: ComparisonMetricKey, _ stat: ComparisonWindowStat) -> some View {
        if stat.count == 0 || stat.avg == nil {
            Text("—")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        } else {
            let avg = stat.avg ?? 0
            let colors = deltaColor(stat.sentiment)
            VStack(alignment: .trailing, spacing: 2) {
                Text(formatValue(key, avg))
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                if let delta = stat.delta {
                    Text(formatDelta(key, delta))
                        .font(.system(size: 9, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(colors.fg)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1.5)
                        .background(colors.bg, in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }
        }
    }
}

// MARK: - 趋势标签页

struct TrendsView: View {
    @Environment(AppModel.self) private var model

    private var trends: TrendsResponse? { model.trends }

    private var hrvPoints: [BaselinePoint] {
        (trends?.points ?? []).map { BaselinePoint(date: $0.date, value: $0.hrvMs) }
    }

    private var rhrPoints: [BaselinePoint] {
        (trends?.points ?? []).map { BaselinePoint(date: $0.date, value: $0.restingHrBpm) }
    }

    private var hasStressData: Bool {
        (trends?.points ?? []).contains { ($0.stressAvg ?? 0) > 0 }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 8) {
                    Text(Copy.trendsTitle)
                        .font(.headline)
                    Spacer(minLength: 4)
                    DayRangeToggle(days: model.days, options: [7, 30, 90]) { newDays in
                        model.setDays(newDays)
                    }
                }

                if model.overview?.travelStatus.active == true {
                    travelHintBanner
                }

                VStack(alignment: .leading, spacing: 14) {
                    MetricComparisonCard(comparison: trends?.periodComparison, loading: model.trendsLoading)

                    recoveryStrainCard

                    hrvCard

                    rhrCard

                    if hasStressData {
                        stressCard
                    }

                    sleepTrendCard

                    spo2TrendCard
                }
                .opacity(model.trendsLoading && trends != nil ? 0.65 : 1)
                .animation(.easeInOut(duration: 0.2), value: model.trendsLoading)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(Copy.tabTrends)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            model.refreshTodayIfNeeded()
            if model.trends == nil { model.reloadTrends() }
        }
    }

    // MARK: 跨时区提示（TREND-04）

    private var travelHintBanner: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "airplane")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Palette.sky)
            VStack(alignment: .leading, spacing: 2) {
                Text(Copy.travelTitle)
                    .font(.caption.weight(.semibold))
                Text(Copy.tipTravelTrendsHint)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.sky.opacity(0.1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.sky.opacity(0.3), lineWidth: 1))
    }

    // MARK: 恢复度 vs. 运动负荷

    private var recoveryStrainCard: some View {
        SolidCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 6) {
                    CardTitle(Copy.recoveryStrainTitle, tip: Copy.tipRecoveryStrain)
                    Spacer(minLength: 4)
                    HStack(spacing: 10) {
                        HStack(spacing: 4) {
                            HStack(spacing: 1) {
                                Circle().fill(Palette.emerald).frame(width: 6, height: 6)
                                Circle().fill(Palette.amber).frame(width: 6, height: 6)
                                Circle().fill(Palette.rose).frame(width: 6, height: 6)
                            }
                            Text(Copy.recovery)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                        HStack(spacing: 4) {
                            Capsule().fill(Palette.cyan).frame(width: 12, height: 2)
                            Text(Copy.strain)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                RecoveryStrainChart(points: trends?.points ?? [])
            }
        }
    }

    // MARK: 夜间 HRV

    private var hrvCard: some View {
        SolidCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 6) {
                    CardTitle(Copy.hrvTrendTitle, tip: Copy.tipHrvTrend)
                    Spacer(minLength: 4)
                    if let mean = trends?.hrvBaselineMean, mean.isFinite {
                        Text(baselineText(mean, trends?.hrvBaselineStd, Copy.msUnit))
                            .font(.caption2.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(Palette.emerald)
                            .lineLimit(1)
                    }
                }

                if let hs = trends?.hrvStatus {
                    let statusLabel = hrvStatusLabel(hs.status)
                    let statusColor = hrvStatusColor(hs.status)
                    HStack(alignment: .center, spacing: 6) {
                        Badge(text: "\(Copy.hrvStatus7dPrefix) · \(statusLabel)", color: statusColor)
                        Spacer(minLength: 4)
                        if let mean = hs.rolling7dGeoMean {
                            let deltaText: String = {
                                guard let d = hs.deltaPct else { return "" }
                                return " (\(d > 0 ? "+" : "")\(d)%)"
                            }()
                            Text("\(Copy.hrv7dAvgLabel) \(Fmt.fixed(mean, 1)) \(Copy.msUnit)\(deltaText)")
                                .font(.caption2)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                    }
                }

                BaselineLineChart(
                    points: hrvPoints,
                    mean: trends?.hrvBaselineMean,
                    std: trends?.hrvBaselineStd,
                    color: Palette.emerald,
                    unit: "ms"
                )
            }
        }
    }

    private func baselineText(_ mean: Double, _ std: Double?, _ unit: String) -> String {
        if let std, std.isFinite {
            return "\(Copy.baseline) \(Fmt.fixed(mean, 1)) \(unit) ± \(Fmt.fixed(std, 1))"
        }
        return "\(Copy.baseline) \(Fmt.fixed(mean, 1)) \(unit)"
    }

    private func hrvStatusLabel(_ status: HrvTrendStatus) -> String {
        switch status {
        case .balanced: return Copy.hrvStatusBalanced
        case .unbalancedLow: return Copy.hrvStatusUnbalancedLow
        case .low: return Copy.hrvStatusLow
        case .unbalancedHigh: return Copy.hrvStatusUnbalancedHigh
        case .calibrating: return Copy.hrvStatusCalibrating
        }
    }

    private func hrvStatusColor(_ status: HrvTrendStatus) -> Color {
        switch status {
        case .balanced: return Palette.emerald
        case .low: return Palette.rose
        case .unbalancedLow, .unbalancedHigh: return Palette.amber
        case .calibrating: return Palette.neutral
        }
    }

    // MARK: 静息心率

    private var rhrCard: some View {
        SolidCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 6) {
                    CardTitle(Copy.rhrTrendTitle, tip: Copy.tipRhrTrend)
                    Spacer(minLength: 4)
                    if let mean = trends?.rhrBaselineMean, mean.isFinite {
                        Text(baselineText(mean, trends?.rhrBaselineStd, Copy.bpmUnit))
                            .font(.caption2.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(Palette.rose)
                            .lineLimit(1)
                    }
                }
                BaselineLineChart(
                    points: rhrPoints,
                    mean: trends?.rhrBaselineMean,
                    std: trends?.rhrBaselineStd,
                    color: Palette.rose,
                    unit: "bpm"
                )
            }
        }
    }

    // MARK: 每日压力趋势

    private var stressCard: some View {
        SolidCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 6) {
                    CardTitle(
                        Copy.stressTrendTitle,
                        systemImage: "brain.head.profile",
                        color: Palette.sky,
                        tip: trends?.stressSource == .autonomic ? Copy.tipStressTrendAutonomic : Copy.tipStressTrend
                    )
                    if let source = trends?.stressSource, source == .autonomic || source == .device {
                        Badge(
                            text: source == .autonomic ? Copy.stressSourceBadgeAutonomic : Copy.stressSourceBadgeDevice,
                            color: Palette.neutral
                        )
                    }
                    Spacer(minLength: 4)
                    if let avg = trends?.avgStress, avg.isFinite {
                        Text("\(Copy.avgStressLabel) \(Fmt.fixed(avg, 0))")
                            .font(.caption2.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(Palette.sky)
                            .lineLimit(1)
                    }
                }

                StressTrendChart(
                    points: trends?.points ?? [],
                    avgStress: trends?.avgStress,
                    avgLabel: Copy.stressAvgLabel,
                    highTimeLabel: Copy.stressHighTimeLabel
                )

                if let corr = trends?.stressHrvCorrelation {
                    stressHrvCallout(corr)
                }
            }
        }
    }

    private func stressHrvCallout(_ corr: StressHrvCorrelation) -> some View {
        let diffAbs = Swift.abs(corr.hrvDiffPct)
        let text: String
        if corr.hrvDiffPct < 0 {
            text = Copy.fill(Copy.stressHrvInsightLower, [
                "th": "\(corr.thresholdStress)",
                "high": Fmt.fixed(corr.highStressNextHrvAvg, 0),
                "calm": Fmt.fixed(corr.calmNextHrvAvg, 0),
                "diff": "\(diffAbs)",
            ])
        } else if corr.hrvDiffPct > 0 {
            text = Copy.fill(Copy.stressHrvInsightHigher, [
                "th": "\(corr.thresholdStress)",
                "high": Fmt.fixed(corr.highStressNextHrvAvg, 0),
                "calm": Fmt.fixed(corr.calmNextHrvAvg, 0),
                "diff": "\(diffAbs)",
            ])
        } else {
            text = Copy.fill(Copy.stressHrvInsightFlat, [
                "th": "\(corr.thresholdStress)",
                "calm": Fmt.fixed(corr.calmNextHrvAvg, 0),
                "days": "\(corr.pairedDays)",
            ])
        }
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: "waveform.path.ecg")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Palette.sky)
                Text(Copy.stressHrvCalloutTitle)
                    .font(.caption.weight(.semibold))
            }
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.tileBackground.opacity(0.65), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: 睡眠评分与时长趋势（原生新增）

    private var sleepTrendCard: some View {
        SolidCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 6) {
                    CardTitle(Copy.sleepTrendTitle, systemImage: "moon.fill", color: Palette.indigo, tip: Copy.tipSleepTrend)
                    Spacer(minLength: 4)
                    HStack(spacing: 8) {
                        HStack(spacing: 3) {
                            Circle().fill(Palette.indigo).frame(width: 6, height: 6)
                            Text(Copy.sleep)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                        HStack(spacing: 3) {
                            Capsule().fill(Palette.sky).frame(width: 12, height: 2)
                            Text(Copy.totalDurationLabel)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                SleepTrendChart(points: trends?.points ?? [])
            }
        }
    }

    // MARK: 夜间血氧趋势（原生新增）

    private var spo2TrendCard: some View {
        SolidCard {
            VStack(alignment: .leading, spacing: 12) {
                CardTitle(Copy.spo2TrendTitle, systemImage: "wind", color: Palette.sky, tip: Copy.tipSpo2Trend)
                Spo2TrendChart(points: trends?.points ?? [])
            }
        }
    }
}
