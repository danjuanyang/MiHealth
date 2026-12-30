import Foundation

/// 多期对比（Target Day vs. 7D Avg vs. 30D Avg），逐行移植参考
/// `packages/core/src/analytics/comparison.ts`。
///
/// 基线窗口严格排除 `targetDate` 本身：
///  - 7D 窗口：`[targetDate - 7 .. targetDate - 1]`
///  - 30D 窗口：`[targetDate - 30 .. targetDate - 1]`

/// 对比指标键（`ComparisonMetricKey`，共 9 项）。
enum ComparisonMetricKey: String, Codable, Equatable {
    case recovery
    case hrv
    case rhr
    case sleep
    case spo2
    case steps
    case activeCalories
    case strain
    case stress
}

/// 对比情感（`ComparisonSentiment`）。
enum ComparisonSentiment: String, Codable, Equatable {
    case positive
    case negative
    case neutral
}

/// 窗口统计（`ComparisonWindowStat`）。
struct ComparisonWindowStat: Codable, Equatable {
    var avg: Double?
    var delta: Double?
    var count: Int
    var sentiment: ComparisonSentiment
}

/// 单指标对比行（`ComparisonMetricRow`）。
struct ComparisonMetricRow: Codable, Equatable {
    var key: ComparisonMetricKey
    var todayValue: Double
    var w7: ComparisonWindowStat
    var w30: ComparisonWindowStat
}

/// 多期对比结果（`PeriodComparisonResult`）。
struct PeriodComparisonResult: Codable, Equatable {
    var targetDate: String
    var isTargetToday: Bool
    /// `[D-7 .. D-1]` 中有任意指标数据的先行日历天数。
    var days7d: Int
    /// `[D-30 .. D-1]` 中有任意指标数据的先行日历天数。
    var days30d: Int
    var rows: [ComparisonMetricRow]
    var excludedMetrics: [ComparisonMetricKey]
}

/// 单日对比输入点（`ComparisonDailyPoint`）。
struct ComparisonDailyPoint: Codable, Equatable {
    var date: String
    var recoveryScore: Double?
    var hrvMs: Double?
    var restingHrBpm: Double?
    var sleepDurationMin: Double
    var spo2Avg: Double?
    var steps: Double
    var activeCalories: Double
    var strainPct: Double
    var rawTrimp: Double?
    var stressAvg: Double?

    init(
        date: String,
        recoveryScore: Double? = nil,
        hrvMs: Double? = nil,
        restingHrBpm: Double? = nil,
        sleepDurationMin: Double = 0,
        spo2Avg: Double? = nil,
        steps: Double = 0,
        activeCalories: Double = 0,
        strainPct: Double = 0,
        rawTrimp: Double? = nil,
        stressAvg: Double? = nil
    ) {
        self.date = date
        self.recoveryScore = recoveryScore
        self.hrvMs = hrvMs
        self.restingHrBpm = restingHrBpm
        self.sleepDurationMin = sleepDurationMin
        self.spo2Avg = spo2Avg
        self.steps = steps
        self.activeCalories = activeCalories
        self.strainPct = strainPct
        self.rawTrimp = rawTrimp
        self.stressAvg = stressAvg
    }
}

/// 多期对比输入（`PeriodComparisonInput`）。
struct PeriodComparisonInput: Codable, Equatable {
    var targetDate: String
    var isTargetToday: Bool
    var dailyPoints: [ComparisonDailyPoint]
}

/// 指标极性（`Polarity`）。
private enum Polarity: Equatable {
    case higherBetter
    case lowerBetter
    case cumulative
}

/// 指标规格（`MetricSpec`）。
private struct MetricSpec {
    let key: ComparisonMetricKey
    let polarity: Polarity
    let deadband: Double
    let decimals: Int
    let geometric: Bool
    let optionalUnlessHistorical: Bool
    let extract: (ComparisonDailyPoint) -> Double?
}

private let METRIC_SPECS: [MetricSpec] = [
    MetricSpec(
        key: .recovery,
        polarity: .higherBetter,
        deadband: 2,
        decimals: 0,
        geometric: false,
        optionalUnlessHistorical: false,
        extract: { p in
            if let v = p.recoveryScore, v.isFinite { return v }
            return nil
        }
    ),
    MetricSpec(
        key: .hrv,
        polarity: .higherBetter,
        deadband: 1.0,
        decimals: 1,
        geometric: true,
        optionalUnlessHistorical: false,
        extract: { p in
            if let v = p.hrvMs, v.isFinite, v >= 5, v <= 300 { return v }
            return nil
        }
    ),
    MetricSpec(
        key: .rhr,
        polarity: .lowerBetter,
        deadband: 1.0,
        decimals: 1,
        geometric: false,
        optionalUnlessHistorical: false,
        extract: { p in
            if let v = p.restingHrBpm, v.isFinite, v >= 30, v <= 130 { return v }
            return nil
        }
    ),
    MetricSpec(
        key: .sleep,
        polarity: .higherBetter,
        deadband: 10,
        decimals: 0,
        geometric: false,
        optionalUnlessHistorical: false,
        // Match sleep.ts overnight threshold (>= 3h) so nap-only days never pollute 7D/30D sleep baselines.
        extract: { p in
            p.sleepDurationMin.isFinite && p.sleepDurationMin >= 180 ? p.sleepDurationMin : nil
        }
    ),
    MetricSpec(
        key: .spo2,
        polarity: .higherBetter,
        deadband: 0.5,
        decimals: 1,
        geometric: false,
        optionalUnlessHistorical: false,
        extract: { p in
            if let v = p.spo2Avg, v.isFinite, v >= 70, v <= 100 { return v }
            return nil
        }
    ),
    MetricSpec(
        key: .steps,
        polarity: .cumulative,
        deadband: 300,
        decimals: 0,
        geometric: false,
        optionalUnlessHistorical: false,
        extract: { p in
            p.steps.isFinite && p.steps > 0 ? p.steps : nil
        }
    ),
    MetricSpec(
        key: .activeCalories,
        polarity: .cumulative,
        deadband: 30,
        decimals: 0,
        geometric: false,
        optionalUnlessHistorical: false,
        extract: { p in
            p.activeCalories.isFinite && p.activeCalories > 0 ? p.activeCalories : nil
        }
    ),
    MetricSpec(
        key: .strain,
        polarity: .cumulative,
        deadband: 3,
        decimals: 0,
        geometric: false,
        optionalUnlessHistorical: false,
        extract: { p in
            if !p.strainPct.isFinite { return nil }
            if p.strainPct > 0 { return p.strainPct }
            if let trimp = p.rawTrimp, trimp > 0 { return p.strainPct }
            return nil
        }
    ),
    MetricSpec(
        key: .stress,
        polarity: .lowerBetter,
        deadband: 2,
        decimals: 0,
        geometric: false,
        optionalUnlessHistorical: true,
        extract: { p in
            if let v = p.stressAvg, v.isFinite, v >= 1, v <= 100 { return v }
            return nil
        }
    ),
]

private func roundTo(_ val: Double, decimals: Int) -> Double {
    decimals == 1 ? jsRound(val * 10) / 10 : jsRound(val)
}

private func averageValues(_ values: [Double], geometric: Bool) -> Double? {
    if values.isEmpty { return nil }
    if geometric {
        let pos = values.filter { $0 > 0 }
        if pos.isEmpty { return nil }
        let lnMean = pos.reduce(0.0) { $0 + log($1) } / Double(pos.count)
        return exp(lnMean)
    }
    return values.reduce(0.0, +) / Double(values.count)
}

private func classifySentiment(
    delta: Double,
    polarity: Polarity,
    deadband: Double,
    isTargetToday: Bool
) -> ComparisonSentiment {
    if abs(delta) < deadband { return .neutral }
    if polarity == .higherBetter {
        return delta > 0 ? .positive : .negative
    }
    if polarity == .lowerBetter {
        return delta < 0 ? .positive : .negative
    }
    // Cumulative daily metrics (Steps, Active Burn, Strain):
    // Never penalize an in-progress day (e.g., 9 AM) for being below full-day historical averages.
    if delta > 0 { return .positive }
    return isTargetToday ? .neutral : .negative
}

private func buildWindowStat(
    todayVal: Double,
    priorValues: [Double],
    spec: MetricSpec,
    isTargetToday: Bool
) -> ComparisonWindowStat {
    guard let rawAvg = averageValues(priorValues, geometric: spec.geometric) else {
        return ComparisonWindowStat(avg: nil, delta: nil, count: 0, sentiment: .neutral)
    }
    let avg = roundTo(rawAvg, decimals: spec.decimals)
    let delta = roundTo(todayVal - avg, decimals: spec.decimals)
    let sentiment = classifySentiment(
        delta: delta,
        polarity: spec.polarity,
        deadband: spec.deadband,
        isTargetToday: isTargetToday
    )
    return ComparisonWindowStat(
        avg: avg,
        delta: delta,
        count: priorValues.count,
        sentiment: sentiment
    )
}

/// 计算无泄漏的「目标日 vs. 前 7 日均值 vs. 前 30 日均值」对比表（`computePeriodComparison`）。
func computePeriodComparison(input: PeriodComparisonInput) -> PeriodComparisonResult {
    let targetDate = input.targetDate
    let isTargetToday = input.isTargetToday
    let dailyPoints = input.dailyPoints

    // Preserve JS Map insertion order (first occurrence of each date) so floating-point sums
    // match the reference implementation exactly.
    var orderedDates: [String] = []
    var byDate: [String: ComparisonDailyPoint] = [:]
    for pt in dailyPoints {
        if pt.date.isEmpty { continue }
        if byDate[pt.date] == nil { orderedDates.append(pt.date) }
        byDate[pt.date] = pt
    }

    let targetPoint = byDate[targetDate]
    let start7d = TimeUtil.shiftIsoDate(targetDate, -7)
    let start30d = TimeUtil.shiftIsoDate(targetDate, -30)
    let endPrior = TimeUtil.shiftIsoDate(targetDate, -1)

    var prior7dPoints: [ComparisonDailyPoint] = []
    var prior30dPoints: [ComparisonDailyPoint] = []
    for date in orderedDates {
        guard let pt = byDate[date] else { continue }
        if pt.date >= start30d && pt.date <= endPrior {
            prior30dPoints.append(pt)
            if pt.date >= start7d {
                prior7dPoints.append(pt)
            }
        }
    }

    var rows: [ComparisonMetricRow] = []
    var excludedMetrics: [ComparisonMetricKey] = []
    var activeDates7d = Set<String>()
    var activeDates30d = Set<String>()

    for spec in METRIC_SPECS {
        var vals7d: [Double] = []
        var vals30d: [Double] = []

        for pt in prior7dPoints {
            if let v = spec.extract(pt) {
                vals7d.append(v)
                activeDates7d.insert(pt.date)
            }
        }
        for pt in prior30dPoints {
            if let v = spec.extract(pt) {
                vals30d.append(v)
                activeDates30d.insert(pt.date)
            }
        }

        let rawToday: Double? = targetPoint.flatMap { spec.extract($0) }
        guard let rawTodayValue = rawToday else {
            if !spec.optionalUnlessHistorical || vals30d.count > 0 {
                excludedMetrics.append(spec.key)
            }
            continue
        }

        let todayValue = roundTo(rawTodayValue, decimals: spec.decimals)
        rows.append(ComparisonMetricRow(
            key: spec.key,
            todayValue: todayValue,
            w7: buildWindowStat(todayVal: todayValue, priorValues: vals7d, spec: spec, isTargetToday: isTargetToday),
            w30: buildWindowStat(todayVal: todayValue, priorValues: vals30d, spec: spec, isTargetToday: isTargetToday)
        ))
    }

    return PeriodComparisonResult(
        targetDate: targetDate,
        isTargetToday: isTargetToday,
        days7d: activeDates7d.count,
        days30d: activeDates30d.count,
        rows: rows,
        excludedMetrics: excludedMetrics
    )
}
