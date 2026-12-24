import Foundation

/// 与原项目 `packages/core/src/analytics/queryPlanner.ts` 逐行对应。
///
/// 查询窗口规划（今日 / 趋势各自需要哪些日期范围）与批量 SpO2 装配，
/// 让「取数」与「计算」分离：`computeDailyOverview` / `computeTrends` 只吃快照。

public struct DailyQueryWindow: Sendable, Equatable, Codable {
    public var todayInTz: String
    public var nowHourInTz: Double
    public var effectiveDate: String
    public var baselineStart: String
    public var baselineDates: [String]
    public var sleepFetchStart: String
    public var sleepFetchEnd: String
    public var loadStart: String
    public var spo2BatchStart: String
    public var spo2BatchEnd: String

    public init(
        todayInTz: String,
        nowHourInTz: Double,
        effectiveDate: String,
        baselineStart: String,
        baselineDates: [String],
        sleepFetchStart: String,
        sleepFetchEnd: String,
        loadStart: String,
        spo2BatchStart: String,
        spo2BatchEnd: String
    ) {
        self.todayInTz = todayInTz
        self.nowHourInTz = nowHourInTz
        self.effectiveDate = effectiveDate
        self.baselineStart = baselineStart
        self.baselineDates = baselineDates
        self.sleepFetchStart = sleepFetchStart
        self.sleepFetchEnd = sleepFetchEnd
        self.loadStart = loadStart
        self.spo2BatchStart = spo2BatchStart
        self.spo2BatchEnd = spo2BatchEnd
    }
}

public struct TrendsQueryWindow: Sendable, Equatable, Codable {
    public var clampedDays: Int
    public var todayInTz: String
    public var nowHourInTz: Double
    public var dates: [String]
    public var evalDates: [String]
    public var fetchStart: String
    public var sleepFetchStart: String
    public var sleepFetchEnd: String
    public var loadStart: String
    public var hrFetchStart: String
    public var allBaselineDates: [String]
    public var spo2BatchStart: String
    public var spo2BatchEnd: String

    public init(
        clampedDays: Int,
        todayInTz: String,
        nowHourInTz: Double,
        dates: [String],
        evalDates: [String],
        fetchStart: String,
        sleepFetchStart: String,
        sleepFetchEnd: String,
        loadStart: String,
        hrFetchStart: String,
        allBaselineDates: [String],
        spo2BatchStart: String,
        spo2BatchEnd: String
    ) {
        self.clampedDays = clampedDays
        self.todayInTz = todayInTz
        self.nowHourInTz = nowHourInTz
        self.dates = dates
        self.evalDates = evalDates
        self.fetchStart = fetchStart
        self.sleepFetchStart = sleepFetchStart
        self.sleepFetchEnd = sleepFetchEnd
        self.loadStart = loadStart
        self.hrFetchStart = hrFetchStart
        self.allBaselineDates = allBaselineDates
        self.spo2BatchStart = spo2BatchStart
        self.spo2BatchEnd = spo2BatchEnd
    }
}

public func planDailyQueryWindow(
    _ targetDate: String,
    _ timeZone: String,
    _ nowSec: Int
) -> DailyQueryWindow {
    let todayInTz = TimeSupport.formatDateInTz(epochSec: nowSec, timeZone: timeZone)
    let nowHourInTz = Double(TimeSupport.getLocalHourInTz(epochSec: nowSec, timeZone: timeZone))
    let effectiveDate = targetDate.isEmpty ? todayInTz : targetDate
    let baselineStart = TimeSupport.shiftIsoDate(effectiveDate, deltaDays: -60)
    let baselineDates = TimeSupport.buildDateList(
        endDate: TimeSupport.shiftIsoDate(effectiveDate, deltaDays: -1),
        count: 60
    )
    return DailyQueryWindow(
        todayInTz: todayInTz,
        nowHourInTz: nowHourInTz,
        effectiveDate: effectiveDate,
        baselineStart: baselineStart,
        baselineDates: baselineDates,
        sleepFetchStart: TimeSupport.shiftIsoDate(baselineStart, deltaDays: -1),
        sleepFetchEnd: TimeSupport.shiftIsoDate(effectiveDate, deltaDays: 1),
        loadStart: TimeSupport.shiftIsoDate(effectiveDate, deltaDays: -(TrainingLoad.ewmaDays - 1)),
        spo2BatchStart: TimeSupport.shiftIsoDate(baselineStart, deltaDays: -1),
        spo2BatchEnd: TimeSupport.shiftIsoDate(effectiveDate, deltaDays: 1)
    )
}

public func planTrendsQueryWindow(
    _ days: Double,
    _ endDate: String,
    _ timeZone: String,
    _ nowSec: Int
) -> TrendsQueryWindow {
    let safeDays = days.isFinite ? jsRound(days) : 30
    let clampedDays = Int(jsClamp(safeDays, 7, 90))
    let dates = TimeSupport.buildDateList(endDate: endDate, count: clampedDays)
    let evalDates = TimeSupport.buildDateList(endDate: endDate, count: max(clampedDays, 31))
    let fetchStart = TimeSupport.shiftIsoDate(evalDates[0], deltaDays: -60)
    let loadStart = TimeSupport.shiftIsoDate(endDate, deltaDays: -(TrainingLoad.ewmaDays - 1))
    let prevStart = TimeSupport.shiftIsoDate(evalDates[0], deltaDays: -1)
    let hrFetchStart = jsStringLessThan(loadStart, prevStart) ? loadStart : prevStart
    return TrendsQueryWindow(
        clampedDays: clampedDays,
        todayInTz: TimeSupport.formatDateInTz(epochSec: nowSec, timeZone: timeZone),
        nowHourInTz: Double(TimeSupport.getLocalHourInTz(epochSec: nowSec, timeZone: timeZone)),
        dates: dates,
        evalDates: evalDates,
        fetchStart: fetchStart,
        sleepFetchStart: TimeSupport.shiftIsoDate(fetchStart, deltaDays: -1),
        sleepFetchEnd: TimeSupport.shiftIsoDate(endDate, deltaDays: 1),
        loadStart: loadStart,
        hrFetchStart: hrFetchStart,
        allBaselineDates: TimeSupport.buildDateList(endDate: endDate, count: evalDates.count + 60),
        spo2BatchStart: TimeSupport.shiftIsoDate(evalDates[0], deltaDays: -1),
        spo2BatchEnd: TimeSupport.shiftIsoDate(endDate, deltaDays: 1)
    )
}

/// 把补查到的日期合并进主心率映射；已存在的日期保持原值（先到先得）。
public func mergeMissingHrMaps(
    _ hrByDate: inout OrderedMap<[HeartRateSample]>,
    _ extraMaps: [OrderedMap<[HeartRateSample]>]
) {
    for extra in extraMaps {
        for (date, samples) in extra.pairs where !hrByDate.has(date) {
            hrByDate[date] = samples
        }
    }
}

public struct DailySpo2Assembly: Sendable {
    public var overnightSpo2Vals: [Double]
    public var baselineOvernightSpo2ByDate: OrderedMap<[Double]>
    public var todayWorkouts: [WorkoutSummary]

    public init(
        overnightSpo2Vals: [Double],
        baselineOvernightSpo2ByDate: OrderedMap<[Double]>,
        todayWorkouts: [WorkoutSummary]
    ) {
        self.overnightSpo2Vals = overnightSpo2Vals
        self.baselineOvernightSpo2ByDate = baselineOvernightSpo2ByDate
        self.todayWorkouts = todayWorkouts
    }
}

/// 从一次性批量拉取的 SpO2 样本里切出今日隔夜窗口、各基线日隔夜窗口与每条训练的窗口，
/// 消除逐条查询的 N+1。
public func assembleDailySpo2FromBatch(
    _ batchedSpo2: [SpO2Sample],
    _ overnightWindow: EpisodeWindow?,
    _ baselineDates: [String],
    _ primaryEpisodeByDate: OrderedMap<[StoredSleepRow]>,
    _ rawTodayWorkouts: [StoredWorkoutRow]
) -> DailySpo2Assembly {
    let overnightSpo2Vals = overnightWindow.map {
        sliceSpO2ByTimestampRange(batchedSpo2, $0.startTime, $0.endTime)
    } ?? []

    var baselineOvernightSpo2ByDate = OrderedMap<[Double]>()
    for d in baselineDates {
        if let ep = primaryEpisodeByDate[d] {
            let win = getEpisodeWindow(ep)
            baselineOvernightSpo2ByDate[d] = sliceSpO2ByTimestampRange(batchedSpo2, win.startTime, win.endTime)
        }
    }

    let todayWorkouts = rawTodayWorkouts.map { w in
        summarizeWorkoutSpO2(
            w,
            sliceSpO2ByTimestampRange(
                batchedSpo2,
                Double(w.record.startTime) - 1800,
                Double(w.record.endTime) + 1800
            )
        )
    }

    return DailySpo2Assembly(
        overnightSpo2Vals: overnightSpo2Vals,
        baselineOvernightSpo2ByDate: baselineOvernightSpo2ByDate,
        todayWorkouts: todayWorkouts
    )
}

public struct TrendsSpo2Assembly: Sendable {
    public var overnightSpo2ByDate: OrderedMap<[Double]>
    public var rangeWorkouts: [WorkoutSummary]

    public init(overnightSpo2ByDate: OrderedMap<[Double]>, rangeWorkouts: [WorkoutSummary]) {
        self.overnightSpo2ByDate = overnightSpo2ByDate
        self.rangeWorkouts = rangeWorkouts
    }
}

public func assembleTrendsSpo2FromBatch(
    _ batchedSpo2: [SpO2Sample],
    _ evalDates: [String],
    _ primaryEpisodeByDate: OrderedMap<[StoredSleepRow]>,
    _ rawRangeWorkouts: [StoredWorkoutRow]
) -> TrendsSpo2Assembly {
    var overnightSpo2ByDate = OrderedMap<[Double]>()
    for d in evalDates {
        if let primaryEp = primaryEpisodeByDate[d] {
            let win = getEpisodeWindow(primaryEp)
            overnightSpo2ByDate[d] = sliceSpO2ByTimestampRange(batchedSpo2, win.startTime, win.endTime)
        }
    }

    let rangeWorkouts = rawRangeWorkouts.map { w in
        summarizeWorkoutSpO2(
            w,
            sliceSpO2ByTimestampRange(
                batchedSpo2,
                Double(w.record.startTime) - 1800,
                Double(w.record.endTime) + 1800
            )
        )
    }

    return TrendsSpo2Assembly(overnightSpo2ByDate: overnightSpo2ByDate, rangeWorkouts: rangeWorkouts)
}
