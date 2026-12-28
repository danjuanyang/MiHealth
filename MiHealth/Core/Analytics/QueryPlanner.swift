import Foundation

/// 查询窗口规划与 SpO2/HR 批量组装，逐行移植参考 `packages/core/src/analytics/queryPlanner.ts`。

/// 每日总览查询窗口（`DailyQueryWindow`）。
struct DailyQueryWindow: Equatable, Codable {
    var todayInTz: String
    var nowHourInTz: Int
    var effectiveDate: String
    var baselineStart: String
    var baselineDates: [String]
    var sleepFetchStart: String
    var sleepFetchEnd: String
    var loadStart: String
    var spo2BatchStart: String
    var spo2BatchEnd: String
}

/// 趋势查询窗口（`TrendsQueryWindow`）。
struct TrendsQueryWindow: Equatable, Codable {
    var clampedDays: Int
    var todayInTz: String
    var nowHourInTz: Int
    var dates: [String]
    var evalDates: [String]
    var fetchStart: String
    var sleepFetchStart: String
    var sleepFetchEnd: String
    var loadStart: String
    var hrFetchStart: String
    var allBaselineDates: [String]
    var spo2BatchStart: String
    var spo2BatchEnd: String
}

/// 规划每日总览查询窗口（`planDailyQueryWindow`）。
func planDailyQueryWindow(
    targetDate: String,
    timeZone: String,
    nowSec: Int? = nil
) -> DailyQueryWindow {
    let now = nowSec ?? Int(Date().timeIntervalSince1970)
    let todayInTz = TimeUtil.formatDateInTz(now, timeZone: timeZone)
    let nowHourInTz = TimeUtil.getLocalHourInTz(now, timeZone: timeZone)
    let effectiveDate = targetDate.isEmpty ? todayInTz : targetDate
    let baselineStart = TimeUtil.shiftIsoDate(effectiveDate, -60)
    let baselineDates = TimeUtil.buildDateList(endDate: TimeUtil.shiftIsoDate(effectiveDate, -1), count: 60)
    let sleepFetchStart = TimeUtil.shiftIsoDate(baselineStart, -1)
    let sleepFetchEnd = TimeUtil.shiftIsoDate(effectiveDate, 1)
    let loadStart = TimeUtil.shiftIsoDate(effectiveDate, -(TRAINING_LOAD_EWMA_DAYS - 1))
    return DailyQueryWindow(
        todayInTz: todayInTz,
        nowHourInTz: nowHourInTz,
        effectiveDate: effectiveDate,
        baselineStart: baselineStart,
        baselineDates: baselineDates,
        sleepFetchStart: sleepFetchStart,
        sleepFetchEnd: sleepFetchEnd,
        loadStart: loadStart,
        spo2BatchStart: TimeUtil.shiftIsoDate(baselineStart, -1),
        spo2BatchEnd: TimeUtil.shiftIsoDate(effectiveDate, 1)
    )
}

/// 规划趋势查询窗口（`planTrendsQueryWindow`）。
func planTrendsQueryWindow(
    days: Double,
    endDate: String,
    timeZone: String,
    nowSec: Int? = nil
) -> TrendsQueryWindow {
    let safeDays: Double = days.isFinite ? jsRound(days) : 30
    let clampedDays = Int(min(90, max(7, safeDays)))
    let dates = TimeUtil.buildDateList(endDate: endDate, count: clampedDays)
    let evalDates = TimeUtil.buildDateList(endDate: endDate, count: max(clampedDays, 31))
    let fetchStart = TimeUtil.shiftIsoDate(evalDates[0], -60)
    let sleepFetchStart = TimeUtil.shiftIsoDate(fetchStart, -1)
    let sleepFetchEnd = TimeUtil.shiftIsoDate(endDate, 1)
    let loadStart = TimeUtil.shiftIsoDate(endDate, -(TRAINING_LOAD_EWMA_DAYS - 1))
    let prevStart = TimeUtil.shiftIsoDate(evalDates[0], -1)
    let hrFetchStart = loadStart < prevStart ? loadStart : prevStart
    let now = nowSec ?? Int(Date().timeIntervalSince1970)
    let todayInTz = TimeUtil.formatDateInTz(now, timeZone: timeZone)
    let nowHourInTz = TimeUtil.getLocalHourInTz(now, timeZone: timeZone)
    return TrendsQueryWindow(
        clampedDays: clampedDays,
        todayInTz: todayInTz,
        nowHourInTz: nowHourInTz,
        dates: dates,
        evalDates: evalDates,
        fetchStart: fetchStart,
        sleepFetchStart: sleepFetchStart,
        sleepFetchEnd: sleepFetchEnd,
        loadStart: loadStart,
        hrFetchStart: hrFetchStart,
        allBaselineDates: TimeUtil.buildDateList(endDate: endDate, count: evalDates.count + 60),
        spo2BatchStart: TimeUtil.shiftIsoDate(evalDates[0], -1),
        spo2BatchEnd: TimeUtil.shiftIsoDate(endDate, 1)
    )
}

/// 仅合并 `hrByDate` 中缺失日期的额外 HR 映射（`mergeMissingHrMaps`）。
func mergeMissingHrMaps(
    _ hrByDate: inout [String: [HeartRateSample]],
    _ extraMaps: [[String: [HeartRateSample]]]
) {
    for extraHr in extraMaps {
        for (d, samples) in extraHr {
            if hrByDate[d] == nil { hrByDate[d] = samples }
        }
    }
}

/// 每日总览批量 SpO2 组装结果（`assembleDailySpo2FromBatch` 返回对象）。
struct DailySpo2Assembly: Equatable {
    var overnightSpo2Vals: [Int]
    var baselineOvernightSpo2ByDate: [String: [Int]]
    var todayWorkouts: [WorkoutSummary]
}

/// 趋势批量 SpO2 组装结果（`assembleTrendsSpo2FromBatch` 返回对象）。
struct TrendsSpo2Assembly: Equatable {
    var overnightSpo2ByDate: [String: [Int]]
    var rangeWorkouts: [WorkoutSummary]
}

/// 从批量带时间戳的 SpO2 样本组装每日总览的夜间 SpO2、基线夜间 SpO2 与今日运动 SpO2
/// （`assembleDailySpo2FromBatch`）。
func assembleDailySpo2FromBatch(
    batchedSpo2: [SpO2Sample],
    overnightWindow: (startTime: Int, endTime: Int)?,
    baselineDates: [String],
    primaryEpisodeByDate: [String: [StoredSleepRow]],
    rawTodayWorkouts: [StoredWorkoutRow]
) -> DailySpo2Assembly {
    let overnightSpo2Vals = overnightWindow != nil
        ? sliceSpO2ByTimestampRange(
            batchedSpo2,
            startTs: overnightWindow?.startTime ?? 0,
            endTs: overnightWindow?.endTime ?? 0
        )
        : []
    var baselineOvernightSpo2ByDate: [String: [Int]] = [:]
    for d in baselineDates {
        if let ep = primaryEpisodeByDate[d] {
            let win = getEpisodeWindow(ep)
            baselineOvernightSpo2ByDate[d] = sliceSpO2ByTimestampRange(
                batchedSpo2,
                startTs: win.startTime,
                endTs: win.endTime
            )
        }
    }
    let todayWorkouts = rawTodayWorkouts.map { w in
        summarizeWorkoutSpO2(
            w: w,
            windowVals: sliceSpO2ByTimestampRange(
                batchedSpo2,
                startTs: w.workout.startTime - 1800,
                endTs: w.workout.endTime + 1800
            )
        )
    }
    return DailySpo2Assembly(
        overnightSpo2Vals: overnightSpo2Vals,
        baselineOvernightSpo2ByDate: baselineOvernightSpo2ByDate,
        todayWorkouts: todayWorkouts
    )
}

/// 从批量带时间戳的 SpO2 样本组装趋势的每日夜间 SpO2 与区间运动 SpO2
/// （`assembleTrendsSpo2FromBatch`）。
func assembleTrendsSpo2FromBatch(
    batchedSpo2: [SpO2Sample],
    evalDates: [String],
    primaryEpisodeByDate: [String: [StoredSleepRow]],
    rawRangeWorkouts: [StoredWorkoutRow]
) -> TrendsSpo2Assembly {
    var overnightSpo2ByDate: [String: [Int]] = [:]
    for d in evalDates {
        if let primaryEp = primaryEpisodeByDate[d] {
            let win = getEpisodeWindow(primaryEp)
            overnightSpo2ByDate[d] = sliceSpO2ByTimestampRange(
                batchedSpo2,
                startTs: win.startTime,
                endTs: win.endTime
            )
        }
    }
    let rangeWorkouts = rawRangeWorkouts.map { w in
        summarizeWorkoutSpO2(
            w: w,
            windowVals: sliceSpO2ByTimestampRange(
                batchedSpo2,
                startTs: w.workout.startTime - 1800,
                endTs: w.workout.endTime + 1800
            )
        )
    }
    return TrendsSpo2Assembly(overnightSpo2ByDate: overnightSpo2ByDate, rangeWorkouts: rangeWorkouts)
}
