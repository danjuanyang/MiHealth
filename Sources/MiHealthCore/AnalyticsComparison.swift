import Foundation

/// 与原项目 `packages/core/src/analytics/comparison.ts` 逐行对应。
///
/// 无泄漏的「目标日 vs 前 7 天均值 vs 前 30 天均值」对比表。
/// 基线窗口严格排除 `targetDate` 本身：
///  - 7D 窗口：`[targetDate - 7 .. targetDate - 1]`
///  - 30D 窗口：`[targetDate - 30 .. targetDate - 1]`

public enum ComparisonMetricKey: String, Sendable, Equatable, Codable, CaseIterable {
    case recovery
    case hrv
    case rhr
    case sleep
    case spo2
    case steps
    case activeCalories = "activeCalories"
    case strain
    case stress
}

public enum ComparisonSentiment: String, Sendable, Equatable, Codable {
    case positive
    case negative
    case neutral
}

public struct ComparisonWindowStat: Sendable, Equatable, Codable {
    public var avg: Double?
    public var delta: Double?
    public var count: Int
    public var sentiment: ComparisonSentiment

    public init(avg: Double?, delta: Double?, count: Int, sentiment: ComparisonSentiment) {
        self.avg = avg
        self.delta = delta
        self.count = count
        self.sentiment = sentiment
    }
}

public struct ComparisonMetricRow: Sendable, Equatable, Codable {
    public var key: ComparisonMetricKey
    public var todayValue: Double
    public var w7: ComparisonWindowStat
    public var w30: ComparisonWindowStat

    public init(key: ComparisonMetricKey, todayValue: Double, w7: ComparisonWindowStat, w30: ComparisonWindowStat) {
        self.key = key
        self.todayValue = todayValue
        self.w7 = w7
        self.w30 = w30
    }
}

public struct PeriodComparisonResult: Sendable, Equatable, Codable {
    public var targetDate: String
    public var isTargetToday: Bool
    /// `[D-7 .. D-1]` 中有任何指标数据的前序日历天数。
    public var days7d: Int
    /// `[D-30 .. D-1]` 中有任何指标数据的前序日历天数。
    public var days30d: Int
    public var rows: [ComparisonMetricRow]
    public var excludedMetrics: [ComparisonMetricKey]

    public init(
        targetDate: String,
        isTargetToday: Bool,
        days7d: Int,
        days30d: Int,
        rows: [ComparisonMetricRow],
        excludedMetrics: [ComparisonMetricKey]
    ) {
        self.targetDate = targetDate
        self.isTargetToday = isTargetToday
        self.days7d = days7d
        self.days30d = days30d
        self.rows = rows
        self.excludedMetrics = excludedMetrics
    }
}

public struct ComparisonDailyPoint: Sendable, Equatable, Codable {
    public var date: String
    public var recoveryScore: Double?
    public var hrvMs: Double?
    public var restingHrBpm: Double?
    public var sleepDurationMin: Double
    public var spo2Avg: Double?
    public var steps: Double
    public var activeCalories: Double
    public var strainPct: Double
    public var rawTrimp: Double?
    public var stressAvg: Double?

    public init(
        date: String,
        recoveryScore: Double? = nil,
        hrvMs: Double? = nil,
        restingHrBpm: Double? = nil,
        sleepDurationMin: Double,
        spo2Avg: Double? = nil,
        steps: Double,
        activeCalories: Double,
        strainPct: Double,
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

public struct PeriodComparisonInput: Sendable, Equatable {
    public var targetDate: String
    public var isTargetToday: Bool
    public var dailyPoints: [ComparisonDailyPoint]

    public init(targetDate: String, isTargetToday: Bool, dailyPoints: [ComparisonDailyPoint]) {
        self.targetDate = targetDate
        self.isTargetToday = isTargetToday
        self.dailyPoints = dailyPoints
    }
}

// MARK: - 内部规格

enum ComparisonPolarity {
    case higherBetter
    case lowerBetter
    case cumulative
}

struct ComparisonMetricSpec {
    var key: ComparisonMetricKey
    var polarity: ComparisonPolarity
    var deadband: Double
    /// 0 或 1。
    var decimals: Int
    var geometric: Bool
    var optionalUnlessHistorical: Bool
    var extract: (ComparisonDailyPoint) -> Double?

    init(
        key: ComparisonMetricKey,
        polarity: ComparisonPolarity,
        deadband: Double,
        decimals: Int,
        geometric: Bool = false,
        optionalUnlessHistorical: Bool = false,
        extract: @escaping (ComparisonDailyPoint) -> Double?
    ) {
        self.key = key
        self.polarity = polarity
        self.deadband = deadband
        self.decimals = decimals
        self.geometric = geometric
        self.optionalUnlessHistorical = optionalUnlessHistorical
        self.extract = extract
    }
}

/// `Number.isFinite(x) ? x : nil` 的可选值版本。
@inline(__always)
private func finiteOrNil(_ value: Double?) -> Double? {
    guard let value, value.isFinite else { return nil }
    return value
}

/// 指标规格表。含闭包属性，不是 `Sendable`，因此显式标为 `nonisolated(unsafe)`。
nonisolated(unsafe) let comparisonMetricSpecs: [ComparisonMetricSpec] = [
    ComparisonMetricSpec(
        key: .recovery,
        polarity: .higherBetter,
        deadband: 2,
        decimals: 0
    ) { finiteOrNil($0.recoveryScore) },
    ComparisonMetricSpec(
        key: .hrv,
        polarity: .higherBetter,
        deadband: 1.0,
        decimals: 1,
        geometric: true
    ) { p in
        guard let v = finiteOrNil(p.hrvMs), v >= 5, v <= 300 else { return nil }
        return v
    },
    ComparisonMetricSpec(
        key: .rhr,
        polarity: .lowerBetter,
        deadband: 1.0,
        decimals: 1
    ) { p in
        guard let v = finiteOrNil(p.restingHrBpm), v >= 30, v <= 130 else { return nil }
        return v
    },
    ComparisonMetricSpec(
        key: .sleep,
        polarity: .higherBetter,
        deadband: 10,
        decimals: 0
        // 与 sleep.ts 的隔夜阈值（>= 3h）一致，避免只有小睡的日子污染 7D/30D 睡眠基线。
    ) { p in
        guard p.sleepDurationMin.isFinite, p.sleepDurationMin >= 180 else { return nil }
        return p.sleepDurationMin
    },
    ComparisonMetricSpec(
        key: .spo2,
        polarity: .higherBetter,
        deadband: 0.5,
        decimals: 1
    ) { p in
        guard let v = finiteOrNil(p.spo2Avg), v >= 70, v <= 100 else { return nil }
        return v
    },
    ComparisonMetricSpec(
        key: .steps,
        polarity: .cumulative,
        deadband: 300,
        decimals: 0
    ) { p in
        guard p.steps.isFinite, p.steps > 0 else { return nil }
        return p.steps
    },
    ComparisonMetricSpec(
        key: .activeCalories,
        polarity: .cumulative,
        deadband: 30,
        decimals: 0
    ) { p in
        guard p.activeCalories.isFinite, p.activeCalories > 0 else { return nil }
        return p.activeCalories
    },
    ComparisonMetricSpec(
        key: .strain,
        polarity: .cumulative,
        deadband: 3,
        decimals: 0
    ) { p in
        guard p.strainPct.isFinite else { return nil }
        if p.strainPct > 0 { return p.strainPct }
        if let rawTrimp = p.rawTrimp, rawTrimp > 0 { return p.strainPct }
        return nil
    },
    ComparisonMetricSpec(
        key: .stress,
        polarity: .lowerBetter,
        deadband: 2,
        decimals: 0,
        optionalUnlessHistorical: true
    ) { p in
        guard let v = finiteOrNil(p.stressAvg), v >= 1, v <= 100 else { return nil }
        return v
    },
]

/// 等价于 `decimals === 1 ? Math.round(val * 10) / 10 : Math.round(val)`。
@inline(__always)
func comparisonRoundTo(_ value: Double, _ decimals: Int) -> Double {
    decimals == 1 ? jsRound1(value) : jsRound(value)
}

func comparisonAverageValues(_ values: [Double], geometric: Bool) -> Double? {
    if values.isEmpty { return nil }
    if geometric {
        let pos = values.filter { $0 > 0 }
        if pos.isEmpty { return nil }
        let lnMean = pos.reduce(0.0) { $0 + log($1) } / Double(pos.count)
        return exp(lnMean)
    }
    return values.reduce(0.0, +) / Double(values.count)
}

func comparisonClassifySentiment(
    delta: Double,
    polarity: ComparisonPolarity,
    deadband: Double,
    isTargetToday: Bool
) -> ComparisonSentiment {
    if abs(delta) < deadband { return .neutral }
    switch polarity {
    case .higherBetter:
        return delta > 0 ? .positive : .negative
    case .lowerBetter:
        return delta < 0 ? .positive : .negative
    case .cumulative:
        // 累积型日指标（步数、活动消耗、Strain）：
        // 绝不因为进行中的一天（例如上午 9 点）低于全天历史均值而扣分。
        if delta > 0 { return .positive }
        return isTargetToday ? .neutral : .negative
    }
}

func comparisonBuildWindowStat(
    todayVal: Double,
    priorValues: [Double],
    spec: ComparisonMetricSpec,
    isTargetToday: Bool
) -> ComparisonWindowStat {
    guard let rawAvg = comparisonAverageValues(priorValues, geometric: spec.geometric) else {
        return ComparisonWindowStat(avg: nil, delta: nil, count: 0, sentiment: .neutral)
    }
    let avg = comparisonRoundTo(rawAvg, spec.decimals)
    let delta = comparisonRoundTo(todayVal - avg, spec.decimals)
    let sentiment = comparisonClassifySentiment(
        delta: delta,
        polarity: spec.polarity,
        deadband: spec.deadband,
        isTargetToday: isTargetToday
    )
    return ComparisonWindowStat(avg: avg, delta: delta, count: priorValues.count, sentiment: sentiment)
}

/// JS 字符串比较按 UTF-16 码元字典序；ISO 日期是纯 ASCII，这里用 UTF-8 字节序等价实现。
@inline(__always)
func jsStringLessThan(_ lhs: String, _ rhs: String) -> Bool {
    lhs.utf8.lexicographicallyPrecedes(rhs.utf8)
}

@inline(__always)
func jsStringLessThanOrEqual(_ lhs: String, _ rhs: String) -> Bool {
    !(rhs.utf8.lexicographicallyPrecedes(lhs.utf8))
}

public enum PeriodComparison {
    public static func compute(_ input: PeriodComparisonInput) -> PeriodComparisonResult {
        let targetDate = input.targetDate
        let isTargetToday = input.isTargetToday
        let dailyPoints = input.dailyPoints

        // `Map.set` 对已存在的键只替换值、保留首次插入位置；
        // `byDate.values()` 的遍历顺序因此是「首次插入顺序」，会影响后续求和的浮点累加顺序。
        var order: [String] = []
        var byDate: [String: ComparisonDailyPoint] = [:]
        for pt in dailyPoints {
            // JS 中空字符串是 falsy，会被跳过。
            if pt.date.isEmpty { continue }
            if byDate[pt.date] == nil { order.append(pt.date) }
            byDate[pt.date] = pt
        }

        let targetPoint = byDate[targetDate]
        let start7d = TimeSupport.shiftIsoDate(targetDate, deltaDays: -7)
        let start30d = TimeSupport.shiftIsoDate(targetDate, deltaDays: -30)
        let endPrior = TimeSupport.shiftIsoDate(targetDate, deltaDays: -1)

        var prior7dPoints: [ComparisonDailyPoint] = []
        var prior30dPoints: [ComparisonDailyPoint] = []

        for date in order {
            guard let pt = byDate[date] else { continue }
            if jsStringLessThanOrEqual(start30d, pt.date) && jsStringLessThanOrEqual(pt.date, endPrior) {
                prior30dPoints.append(pt)
                if jsStringLessThanOrEqual(start7d, pt.date) {
                    prior7dPoints.append(pt)
                }
            }
        }

        var rows: [ComparisonMetricRow] = []
        var excludedMetrics: [ComparisonMetricKey] = []
        var activeDates7d = Set<String>()
        var activeDates30d = Set<String>()

        for spec in comparisonMetricSpecs {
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

            guard let rawToday = targetPoint.flatMap({ spec.extract($0) }) else {
                if !spec.optionalUnlessHistorical || !vals30d.isEmpty {
                    excludedMetrics.append(spec.key)
                }
                continue
            }

            let todayValue = comparisonRoundTo(rawToday, spec.decimals)
            rows.append(
                ComparisonMetricRow(
                    key: spec.key,
                    todayValue: todayValue,
                    w7: comparisonBuildWindowStat(todayVal: todayValue, priorValues: vals7d, spec: spec, isTargetToday: isTargetToday),
                    w30: comparisonBuildWindowStat(todayVal: todayValue, priorValues: vals30d, spec: spec, isTargetToday: isTargetToday)
                )
            )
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
}
