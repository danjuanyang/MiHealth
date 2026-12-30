import Foundation

/// 每日总览/趋势共用的仪表盘辅助函数与数据类型，逐行移植参考
/// `packages/core/src/analytics/dashboardHelpers.ts`。

/// 活动热量来源（`CaloriesSource`）。
enum CaloriesSource: String, Equatable, Codable {
    case heartRate = "heart_rate"
    case device
    case none
}

/// `{ startTime, endTime }` 时间窗（`getEpisodeWindow` / `sleepWindow`）。
struct EpisodeWindow: Equatable, Codable {
    var startTime: Int
    var endTime: Int
}

/// 心率序列点（`{ ts, bpm }`）。
struct HeartRateSeriesPoint: Equatable, Codable {
    var ts: Int
    var bpm: Int
}

/// HRV 范围（`{ min, max }`）。
struct HrvRange: Equatable, Codable {
    var min: Double
    var max: Double
}

/// 带 `workout` 包装的历史运动行协议，便于 `scopeWorkoutsWeatherToProfile` 泛型复用。
protocol StoredWorkoutRowLike {
    var workout: WorkoutRecord { get set }
    var date: String { get set }
}

extension StoredWorkoutRow: StoredWorkoutRowLike {}
extension WorkoutSummary: StoredWorkoutRowLike {}

/// 运动摘要（`WorkoutSummary extends StoredWorkoutRow`）。
/// Swift 侧沿用 `StoredWorkoutRow` 包装风格：`workout` + `date` + 附加 SpO2/VO2/热应激字段。
struct WorkoutSummary: Equatable {
    var workout: WorkoutRecord
    var date: String
    var spo2Avg: Double?
    var spo2Min: Int?
    var spo2Max: Int?
    var vo2MaxEstimate: Double?
    var vo2ExcludedByElevation: Bool?
    var vo2HeatAdjusted: Bool?
    var heatStressLevel: HeatStressLevel?

    init(from row: StoredWorkoutRow) {
        self.init(
            workout: row.workout,
            date: row.date,
            spo2Avg: nil,
            spo2Min: nil,
            spo2Max: nil,
            vo2MaxEstimate: nil,
            vo2ExcludedByElevation: nil,
            vo2HeatAdjusted: nil,
            heatStressLevel: nil
        )
    }

    init(
        workout: WorkoutRecord,
        date: String,
        spo2Avg: Double? = nil,
        spo2Min: Int? = nil,
        spo2Max: Int? = nil,
        vo2MaxEstimate: Double? = nil,
        vo2ExcludedByElevation: Bool? = nil,
        vo2HeatAdjusted: Bool? = nil,
        heatStressLevel: HeatStressLevel? = nil
    ) {
        self.workout = workout
        self.date = date
        self.spo2Avg = spo2Avg
        self.spo2Min = spo2Min
        self.spo2Max = spo2Max
        self.vo2MaxEstimate = vo2MaxEstimate
        self.vo2ExcludedByElevation = vo2ExcludedByElevation
        self.vo2HeatAdjusted = vo2HeatAdjusted
        self.heatStressLevel = heatStressLevel
    }

    /// 转换回存储行（丢弃附加字段）。
    var asRow: StoredWorkoutRow {
        StoredWorkoutRow(workout: workout, date: date)
    }
}

/// 每日总览响应（`DailyOverview`）。
struct DailyOverview: Equatable {
    var date: String
    var recovery: RecoveryResult
    var healthMonitor: HealthMonitorResult
    var travelStatus: TravelStatusResult
    var strain: StrainResult
    var sleep: SleepAnalysisResult
    var stress: StressAnalysisResult
    var targetStrain: TargetStrainGuidance
    var trainingLoad: TrainingLoadSummary
    var cardioFitness: CardioFitnessResult
    var workouts: [WorkoutSummary]
    /// 最近 60 天基线窗口内是否有任意已同步运动。
    var hasRecentWorkouts: Bool
    /// 截止 `date` 的滚动 7 天窗口内运动数。
    var recentWorkouts7d: Int
    /// 最近 60 天基线窗口内是否有含夜间 HRV 的睡眠会话。
    var hasRecentHrv: Bool
    var hrvMs: Double?
    var hrvRange: HrvRange?
    var restingHrBpm: Int?
    var spo2Avg: Double?
    var steps: Int
    var activeCalories: Int
    var caloriesSource: CaloriesSource
    var bmrCalories: Double?
    var totalCalories: Double?
    var stepGoal: Int
    var sleepStages: [SleepStage]
    var sleepWindow: EpisodeWindow?
    var heartRateSeries: [HeartRateSeriesPoint]
    var hourlyStepsSeries: [HourlyStep]?
    var stressSeries: [StressSeriesPoint]
}

/// 趋势单点（`TrendPoint`）。
struct TrendPoint: Equatable, Codable {
    var date: String
    var recoveryScore: Int?
    var recoveryZone: String
    var strainPct: Double
    var strainIndex: Double
    var rawTrimp: Double
    var aerobicMin: Double
    var sleepScore: Int?
    var sleepDurationMin: Int
    var hrvMs: Double?
    var restingHrBpm: Int?
    var spo2Avg: Double?
    var stressAvg: Int?
    var highStressMin: Int
    var steps: Int
    var activeCalories: Int
}

/// 趋势响应（`TrendsResponse`）。
struct TrendsResponse: Equatable {
    var days: Int
    var hrvBaselineMean: Double?
    var hrvBaselineStd: Double?
    var hrvStatus: HrvStatusResult?
    var rhrBaselineMean: Double?
    var rhrBaselineStd: Double?
    var trainingLoad: TrainingLoadSummary
    var cardioFitness: CardioFitnessResult
    var cardioFitnessSeries: [CardioFitnessTrendPoint]?
    var avgActiveCalories: Int?
    var bmrCalories: Double?
    var avgStress: Int?
    var stressSource: StressSource?
    var stressHrvCorrelation: StressHrvCorrelation?
    var periodComparison: PeriodComparisonResult
    var workouts: [WorkoutSummary]
    var points: [TrendPoint]
}

/// 每日总览快照（`DailySnapshot`）。
struct DailySnapshot {
    var effectiveDate: String
    var timeZone: String
    var todayInTz: String
    var nowHourInTz: Int
    var profile: UserProfileSettings
    var sleepRows: [StoredSleepRow]
    var sleepByDate: [String: [StoredSleepRow]]
    var primaryEpisodeByDate: [String: [StoredSleepRow]]
    var rhrMap: [String: Int]
    var hrByDate: [String: [HeartRateSample]]
    var spo2Map: [String: [Int]]
    var overnightSpo2Vals: [Int]
    /// 带时间戳 SpO2 可用时，将每个基线日期映射到其夜间睡眠窗 SpO2 值。
    var baselineOvernightSpo2ByDate: [String: [Int]]?
    var todayStressSamples: [StressSample]
    var stepsMap: [String: Int]
    var todayHourlySteps: [HourlyStep]
    var caloriesMap: [String: Int]
    var allRecentWorkouts: [StoredWorkoutRow]
    var todayWorkouts: [WorkoutSummary]
}

/// 趋势快照（`TrendsSnapshot`）。
struct TrendsSnapshot {
    var clampedDays: Int
    var endDate: String
    var todayInTz: String
    var nowHourInTz: Int
    var evalDates: [String]
    var profile: UserProfileSettings
    var sleepByDate: [String: [StoredSleepRow]]
    var primaryEpisodeByDate: [String: [StoredSleepRow]]
    var rhrMap: [String: Int]
    var hrByDate: [String: [HeartRateSample]]
    var spo2Map: [String: [Int]]
    var overnightSpo2ByDate: [String: [Int]]
    var stressByDate: [String: [StressSample]]
    var stepsMap: [String: Int]
    var hourlyStepsByDate: [String: [HourlyStep]]?
    var caloriesMap: [String: Int]
    var allWorkouts: [StoredWorkoutRow]
    var rangeWorkouts: [WorkoutSummary]
}

/// 去重运动行（`dedupeStoredWorkouts`，参考以别名 `dedupeWorkoutRows` 导出）。
func dedupeWorkoutRows(_ rows: [StoredWorkoutRow]) -> [StoredWorkoutRow] {
    Dedupe.dedupeStoredWorkouts(rows)
}

/// 当日 HR 数据是否为部分日（`isPartialDayForHr`）。
func isPartialDayForHr(
    date: String,
    todayInTz: String,
    hrSamples: [HeartRateSample],
    nowHourInTz: Int
) -> Bool {
    if date != todayInTz { return false }
    if nowHourInTz < 20 {
        if hrSamples.count < 2 { return true }
        var minTs = hrSamples[0].timestamp
        var maxTs = hrSamples[0].timestamp
        for s in hrSamples {
            if s.timestamp < minTs { minTs = s.timestamp }
            if s.timestamp > maxTs { maxTs = s.timestamp }
        }
        return maxTs - minTs < 16 * 3600
    }
    return false
}

/// 取最长 ≥ 3h 的夜间睡眠片段（`getPrimaryOvernightEpisode`）。
func getPrimaryOvernightEpisode(_ sessions: [StoredSleepRow]) -> [StoredSleepRow]? {
    let episodes = groupSleepEpisodes(sessions)
    let overnight = episodes.enumerated()
        .map { item in (idx: item.offset, ep: item.element, totalMin: clipOverlappingDurationMin(item.element)) }
        .filter { $0.totalMin >= 180 }
        .sorted { a, b in a.totalMin != b.totalMin ? a.totalMin > b.totalMin : a.idx < b.idx }
    return overnight.first?.ep
}

/// 为每个日期构建主夜间睡眠片段映射（`buildPrimaryOvernightMap`）。
func buildPrimaryOvernightMap(
    sleepByDate: [String: [StoredSleepRow]]
) -> [String: [StoredSleepRow]] {
    var map: [String: [StoredSleepRow]] = [:]
    for (date, rows) in sleepByDate {
        if let primary = getPrimaryOvernightEpisode(rows) {
            map[date] = primary
        }
    }
    return map
}

/// 片段时间窗（`getEpisodeWindow`）。
func getEpisodeWindow(_ episode: [StoredSleepRow]) -> EpisodeWindow {
    EpisodeWindow(
        startTime: episode.map { $0.session.startTime }.min() ?? 0,
        endTime: episode.map { $0.session.endTime }.max() ?? 0
    )
}

/// 合并片段内所有 stages，并填充 ≥ 60s 段间清醒间隙为 stage 5（`mergeEpisodeStages`）。
func mergeEpisodeStages(_ episode: [StoredSleepRow]) -> [SleepStage] {
    let raw = episode.flatMap { $0.session.stages }
        .enumerated()
        .sorted { a, b in
            a.element.startTime != b.element.startTime
                ? a.element.startTime < b.element.startTime
                : a.offset < b.offset
        }
        .map { $0.element }
    if raw.count <= 1 { return raw }
    var out: [SleepStage] = [raw[0]]
    for i in 1..<raw.count {
        let prev = out[out.count - 1]
        let curr = raw[i]
        if curr.startTime - prev.endTime >= 60 {
            out.append(SleepStage(startTime: prev.endTime, endTime: curr.startTime, stage: 5))
        }
        out.append(curr)
    }
    return out
}

/// HRV 提取结果（`extractHrvFromPrimaryEpisode` 返回对象 `{ avg, range }`）。
struct HrvExtraction: Equatable {
    var avg: Double?
    var range: HrvRange?
}

/// 从主夜间片段提取加权平均 HRV 与 min/max 范围（`extractHrvFromPrimaryEpisode`）。
func extractHrvFromPrimaryEpisode(
    _ primaryEp: [StoredSleepRow]?
) -> HrvExtraction {
    guard let primaryEp = primaryEp else { return HrvExtraction(avg: nil, range: nil) }
    let withHrv = primaryEp.filter { s in
        guard let h = s.session.avgHrvMs else { return false }
        return h.isFinite && h >= 5 && h <= 300
    }
    if withHrv.isEmpty { return HrvExtraction(avg: nil, range: nil) }

    let weightSum = withHrv.reduce(0) { $0 + max(1, $1.session.durationMin) }
    let weightedAvg = round1(
        withHrv.reduce(0.0) { sum, s in
            sum + (s.session.avgHrvMs ?? 0) * Double(max(1, s.session.durationMin))
        } / Double(weightSum)
    )

    let mins = withHrv.compactMap { $0.session.minHrvMs }.filter { $0.isFinite }
    let maxs = withHrv.compactMap { $0.session.maxHrvMs }.filter { $0.isFinite }

    return HrvExtraction(
        avg: weightedAvg,
        range: (!mins.isEmpty && !maxs.isEmpty)
            ? HrvRange(min: mins.min() ?? 0, max: maxs.max() ?? 0)
            : nil
    )
}

/// 取最长 ≥ 3h 夜间片段中首个含有效 avgHr 的加权平均心率（`getOvernightEpisodeAvgHr`）。
func getOvernightEpisodeAvgHr(_ sessions: [StoredSleepRow]) -> Int? {
    let episodes = groupSleepEpisodes(sessions).enumerated()
        .map { item in (idx: item.offset, ep: item.element, totalMin: clipOverlappingDurationMin(item.element)) }
        .filter { $0.totalMin >= 180 }
        .sorted { a, b in a.totalMin != b.totalMin ? a.totalMin > b.totalMin : a.idx < b.idx }
    for item in episodes {
        let withHr = item.ep.filter { s in
            guard let hr = s.session.avgHr else { return false }
            return hr >= 25 && hr <= 220
        }
        if !withHr.isEmpty {
            let weightSum = withHr.reduce(0) { $0 + max(1, $1.session.durationMin) }
            let weightedHr = withHr.reduce(0.0) { sum, s in
                sum + Double(s.session.avgHr ?? 0) * Double(max(1, s.session.durationMin))
            }
            return jsRoundInt(weightedHr / Double(weightSum))
        }
    }
    return nil
}

/// 先按跨午夜拆分夜合并为片段，再按醒来日期分组（`groupSleepRowsByDate`）。
func groupSleepRowsByDate(_ sleepRows: [StoredSleepRow]) -> [String: [StoredSleepRow]] {
    let episodes = groupSleepEpisodes(sleepRows)
    var byDate: [String: [StoredSleepRow]] = [:]
    for ep in episodes {
        guard let last = ep.last else { continue }
        byDate[last.date, default: []].append(contentsOf: ep)
    }
    return byDate
}

/// 取 `date` 与 `date+1` 的睡眠区间（按 stages 拆分，排除 stage 5，`extractSleepIntervalsForDate`）。
func extractSleepIntervalsForDate(
    date: String,
    sleepByDate: [String: [StoredSleepRow]]
) -> [SleepInterval] {
    let nextDate = TimeUtil.shiftIsoDate(date, 1)
    let rows = (sleepByDate[date] ?? []) + (sleepByDate[nextDate] ?? [])
    var intervals: [SleepInterval] = []
    for s in rows {
        if !s.session.stages.isEmpty {
            for st in s.session.stages {
                if st.stage != 5 && st.endTime > st.startTime {
                    intervals.append(SleepInterval(
                        startTime: Double(st.startTime),
                        endTime: Double(st.endTime)
                    ))
                }
            }
        } else if s.session.endTime > s.session.startTime {
            intervals.append(SleepInterval(
                startTime: Double(s.session.startTime),
                endTime: Double(s.session.endTime)
            ))
        }
    }
    return intervals
}

/// `date` 与 `date+1` 的完整睡眠会话包络（`extractSleepEnvelopeIntervalsForDate`）。
func extractSleepEnvelopeIntervalsForDate(
    date: String,
    sleepByDate: [String: [StoredSleepRow]]
) -> [SleepInterval] {
    let nextDate = TimeUtil.shiftIsoDate(date, 1)
    let rows = (sleepByDate[date] ?? []) + (sleepByDate[nextDate] ?? [])
    var intervals: [SleepInterval] = []
    for s in rows {
        if s.session.endTime > s.session.startTime {
            intervals.append(SleepInterval(
                startTime: Double(s.session.startTime),
                endTime: Double(s.session.endTime)
            ))
        }
    }
    return intervals
}

/// 在按时间戳排序的 SpO2 样本中以二分切片 `[startTs, endTs]`（`sliceSpO2ByTimestampRange`）。
func sliceSpO2ByTimestampRange(
    _ sortedSamples: [SpO2Sample],
    startTs: Int,
    endTs: Int
) -> [Int] {
    if sortedSamples.isEmpty || endTs < startTs { return [] }
    var lo = 0
    var hi = sortedSamples.count
    while lo < hi {
        let mid = (lo + hi) >> 1
        if sortedSamples[mid].timestamp < startTs {
            lo = mid + 1
        } else {
            hi = mid
        }
    }
    var out: [Int] = []
    var i = lo
    while i < sortedSamples.count && sortedSamples[i].timestamp <= endTs {
        out.append(sortedSamples[i].value)
        i += 1
    }
    return out
}

/// 有效 RHR 均值（30–130，保留 1 位小数，`meanValidRhr`）。
func meanValidRhr(_ vals: [Double]) -> Double? {
    let valid = vals.filter { $0.isFinite && $0 >= 30 && $0 <= 130 }
    if valid.isEmpty { return nil }
    return round1(valid.reduce(0.0, +) / Double(valid.count))
}

/// 找出基线中缺失 RHR 的连续日期区段（`findMissingRhrDateSpans`）。
func findMissingRhrDateSpans(
    baselineDates: [String],
    hrFetchStart: String,
    rhrMap: [String: Int],
    sleepByDate: [String: [StoredSleepRow]]
) -> [(start: String, end: String)] {
    var missing: [String] = []
    for d in baselineDates {
        if d >= hrFetchStart { continue }
        if isValidPhysiologicalRhr(rhrMap[d]) { continue }
        if isValidPhysiologicalRhr(getOvernightEpisodeAvgHr(sleepByDate[d] ?? [])) { continue }
        missing.append(d)
    }
    if missing.isEmpty { return [] }
    var spans: [(start: String, end: String)] = []
    var spanStart = missing[0]
    var spanEnd = missing[0]
    for i in 1..<missing.count {
        if TimeUtil.shiftIsoDate(spanEnd, 1) == missing[i] {
            spanEnd = missing[i]
        } else {
            spans.append((start: spanStart, end: spanEnd))
            spanStart = missing[i]
            spanEnd = missing[i]
        }
    }
    spans.append((start: spanStart, end: spanEnd))
    return spans
}

/// SpO2 均值（保留 1 位小数，`averageSpo2`）。
func averageSpo2(_ vals: [Int]) -> Double? {
    if vals.isEmpty { return nil }
    return round1(Double(vals.reduce(0, +)) / Double(vals.count))
}

/// 抗离群值的夜间 SpO2 中位数（≥3 样本，`medianRecoverySpo2`）。
func medianRecoverySpo2(_ overnightVals: [Int]) -> Double? {
    if overnightVals.count < 3 { return nil }
    let sorted = overnightVals.sorted()
    let mid = sorted.count / 2
    let med: Double =
        sorted.count % 2 == 1 ? Double(sorted[mid]) : Double(sorted[mid - 1] + sorted[mid]) / 2
    return round1(med)
}

private func isValidPhysiologicalRhr(_ bpm: Int?) -> Bool {
    guard let bpm = bpm else { return false }
    return bpm >= 30 && bpm <= 130
}

/// 解析日期 RHR：显式 RHR → 夜间睡眠平均 HR → 6h+ 心率覆盖的 10 分位（`resolveRestingHr`）。
func resolveRestingHr(
    date: String,
    explicitRhrMap: [String: Int],
    sessions: [StoredSleepRow],
    hrSamples: [HeartRateSample]
) -> Int? {
    let explicit = explicitRhrMap[date]
    if isValidPhysiologicalRhr(explicit) { return explicit }
    // Pick the longest overnight sleep episode (>= 3h total, including split nights) with valid average HR.
    let overnightHr = getOvernightEpisodeAvgHr(sessions)
    if isValidPhysiologicalRhr(overnightHr) {
        return overnightHr
    }
    // Require >= 6 hours of elapsed HR coverage and bucket per minute before taking 10th-percentile RHR.
    if hrSamples.count >= 12 {
        var minTs = hrSamples[0].timestamp
        var maxTs = hrSamples[0].timestamp
        var perMinute: [Int: (sum: Int, count: Int)] = [:]
        for s in hrSamples {
            if s.timestamp < minTs { minTs = s.timestamp }
            if s.timestamp > maxTs { maxTs = s.timestamp }
            let minBucket = Int(floor(Double(s.timestamp) / 60))
            if var cur = perMinute[minBucket] {
                cur.sum += s.bpm
                cur.count += 1
                perMinute[minBucket] = cur
            } else {
                perMinute[minBucket] = (sum: s.bpm, count: 1)
            }
        }
        if maxTs - minTs >= 6 * 3600 && perMinute.count >= 12 {
            let sortedBpms = perMinute.values
                .map { jsRoundInt(Double($0.sum) / Double($0.count)) }
                .sorted()
            let p10 = sortedBpms[Int(floor(Double(sortedBpms.count) * 0.1))]
            return isValidPhysiologicalRhr(p10) ? p10 : nil
        }
    }
    return nil
}

/// 心率序列降采样（`downsampleHr`）。
func downsampleHr(
    _ samples: [HeartRateSample],
    maxPoints: Int = 180
) -> [HeartRateSeriesPoint] {
    if samples.count <= maxPoints {
        return samples.map { HeartRateSeriesPoint(ts: $0.timestamp, bpm: $0.bpm) }
    }
    let bucketSize = Int(ceil(Double(samples.count) / Double(maxPoints)))
    var out: [HeartRateSeriesPoint] = []
    var i = 0
    while i < samples.count {
        let slice = Array(samples[i..<min(i + bucketSize, samples.count)])
        let avgBpm = jsRoundInt(Double(slice.reduce(0) { $0 + $1.bpm }) / Double(slice.count))
        out.append(HeartRateSeriesPoint(ts: slice[slice.count / 2].timestamp, bpm: avgBpm))
        i += bucketSize
    }
    return out
}

private let STEP_BASED_WORKOUT_RE = "(run|walk|hike|jog|treadmill|elliptical|stair|climb)"

private func extractNonStepWorkoutIntervals(_ workouts: [StoredWorkoutRow]) -> [SleepInterval] {
    var out: [SleepInterval] = []
    for w in workouts {
        if w.workout.endTime <= w.workout.startTime { continue }
        let text = "\(w.workout.category) \(w.workout.sportKey)"
        if text.range(of: STEP_BASED_WORKOUT_RE, options: [.regularExpression, .caseInsensitive]) == nil {
            out.append(SleepInterval(
                startTime: Double(w.workout.startTime),
                endTime: Double(w.workout.endTime)
            ))
        }
    }
    return out
}

private func unmonitoredWorkoutCalories(
    hr: [HeartRateSample],
    workouts: [StoredWorkoutRow]
) -> Double {
    var extra = 0.0
    for w in workouts {
        guard let calories = w.workout.calories, calories.isFinite, calories > 0 else { continue }
        if w.workout.endTime <= w.workout.startTime { continue }
        let hasHrInside = hr.contains { s in
            s.timestamp >= w.workout.startTime && s.timestamp <= w.workout.endTime
        }
        if !hasHrInside {
            extra += calories
        }
    }
    return extra
}

/// 活动热量解析结果（`resolveActiveCalories` 返回对象 `{ kcal, source }`）。
struct ActiveCaloriesResult: Equatable {
    var kcal: Int
    var source: CaloriesSource
}

/// 活动热量：体重已设且 HR 覆盖充分（≥2h）时直接信任 Flex-HR + Keytel + NEAT 模型；
/// 否则回退设备热量（`resolveActiveCalories`）。
func resolveActiveCalories(
    hr: [HeartRateSample],
    profile: UserProfileSettings,
    restingHr: Double?,
    deviceKcal: Double,
    calibratedVo2Max: Double? = nil,
    sleepIntervals: [SleepInterval]? = nil,
    dailySteps: Double? = nil,
    dayWorkouts: [StoredWorkoutRow]? = nil
) -> ActiveCaloriesResult {
    let nonStepIntervals = dayWorkouts.map { extractNonStepWorkoutIntervals($0) }
    let est = calculateHrEnergy(
        hr,
        profile: EnergyProfile(profile: profile),
        restingHr: restingHr,
        calibratedVo2Max: calibratedVo2Max,
        sleepIntervals: sleepIntervals,
        dailySteps: dailySteps,
        nonStepWorkoutIntervals: nonStepIntervals
    )
    let extraUnmonitored = dayWorkouts.map { unmonitoredWorkoutCalories(hr: hr, workouts: $0) } ?? 0
    if let est = est, est.coverageMinutes >= 120 {
        return ActiveCaloriesResult(kcal: jsRoundInt(est.activeKcal + extraUnmonitored), source: .heartRate)
    }
    let combinedHrKcal = est.map { jsRoundInt($0.activeKcal + extraUnmonitored) } ?? 0
    if let est = est, est.coverageMinutes >= 30, Double(combinedHrKcal) >= deviceKcal {
        return ActiveCaloriesResult(kcal: combinedHrKcal, source: .heartRate)
    }
    if deviceKcal > 0 { return ActiveCaloriesResult(kcal: jsRoundInt(deviceKcal), source: .device) }
    if let est = est, est.coverageMinutes >= 30 {
        return ActiveCaloriesResult(kcal: combinedHrKcal, source: .heartRate)
    }
    return ActiveCaloriesResult(kcal: 0, source: .none)
}

/// 为运动附加窗口内 SpO2 摘要（`summarizeWorkoutSpO2`）。
func summarizeWorkoutSpO2(w: StoredWorkoutRow, windowVals: [Int]) -> WorkoutSummary {
    var summary = WorkoutSummary(from: w)
    if windowVals.isEmpty {
        summary.spo2Avg = nil
        summary.spo2Min = nil
        summary.spo2Max = nil
        summary.vo2MaxEstimate = nil
        return summary
    }
    summary.spo2Avg = round1(Double(windowVals.reduce(0, +)) / Double(windowVals.count))
    summary.spo2Min = windowVals.min()
    summary.spo2Max = windowVals.max()
    summary.vo2MaxEstimate = nil
    return summary
}

/// 当用户开启天气补偿且粗粒度坐标有效时返回活动位置缓存键，否则 nil（`resolveActiveWeatherLocationKey`）。
func resolveActiveWeatherLocationKey(_ profile: UserProfileSettings) -> String? {
    if !profile.weatherHeatAdjust || !CoarseLocation.isValidCoarseLocation(profile.weatherLat, profile.weatherLon) {
        return nil
    }
    return CoarseLocation.buildWeatherLocationKey(profile.weatherLat ?? 0, profile.weatherLon ?? 0)
}

/// 仅在开启天气补偿且缓存行匹配活动粗粒度位置键时暴露天气字段（`scopeWorkoutsWeatherToProfile`）。
func scopeWorkoutsWeatherToProfile<T: StoredWorkoutRowLike>(
    _ workouts: [T],
    profile: UserProfileSettings
) -> [T] {
    let activeKey = resolveActiveWeatherLocationKey(profile)
    return workouts.map { w in
        if let activeKey = activeKey, w.workout.weatherCityId == activeKey, w.workout.weatherTempC != nil {
            return w
        }
        if w.workout.weatherTempC == nil &&
            w.workout.weatherHumidityPct == nil &&
            w.workout.weatherDewPointC == nil &&
            w.workout.weatherCityId == nil {
            return w
        }
        var copy = w
        copy.workout.weatherTempC = nil
        copy.workout.weatherHumidityPct = nil
        copy.workout.weatherDewPointC = nil
        copy.workout.weatherCityId = nil
        return copy
    }
}

/// 为每个运动附加单次 VO2 max 估算与热应激等级（`attachWorkoutVo2Estimates`）。
func attachWorkoutVo2Estimates(
    _ workouts: [WorkoutSummary],
    profile: UserProfileSettings,
    resolveRhrForDate: (String) -> Double?,
    resolveMaxHrForDate: ((String) -> Double)? = nil
) -> [WorkoutSummary] {
    let rawAge = Double(profile.age)
    let actualAge = Int(min(100, max(12, jsRound(rawAge.isFinite ? rawAge : 30))))
    let defaultMaxHr = estimateMaxHr(
        age: Double(actualAge),
        customMaxHr: profile.customMaxHr.map { Double($0) }
    )
    let applyHeatAdjustment = resolveActiveWeatherLocationKey(profile) != nil
    return scopeWorkoutsWeatherToProfile(workouts, profile: profile).map { w in
        let workout = w.workout
        let heatEval: HeatStressEvaluation? = workout.weatherTempC != nil
            ? evaluateHeatStress(
                tempC: workout.weatherTempC,
                dewPointC: workout.weatherDewPointC,
                humidityPct: workout.weatherHumidityPct.map { Double($0) }
            )
            : nil
        var out = w
        out.heatStressLevel = heatEval?.level
        guard let rhr = resolveRhrForDate(w.date) else {
            out.vo2MaxEstimate = nil
            out.vo2ExcludedByElevation = false
            out.vo2HeatAdjusted = false
            return out
        }
        let maxHrUsed = resolveMaxHrForDate?(w.date) ?? defaultMaxHr
        let evalResult = evaluateWorkoutVo2Detailed(workout, ctx: WorkoutVo2Context(
            actualAge: Double(actualAge),
            sex: profile.sex,
            maxHrUsed: maxHrUsed,
            restingHrUsed: rhr,
            weightKg: profile.weightKg,
            applyHeatAdjustment: applyHeatAdjustment
        ))
        out.vo2MaxEstimate = evalResult.estimate?.vo2Max
        out.vo2ExcludedByElevation = evalResult.excludedByElevation
        out.vo2HeatAdjusted = evalResult.estimate?.heatAdjusted == true
        return out
    }
}

/// 取片段中离床时间最晚的有效 tzOffsetMin（`extractEpisodeTzOffsetMin`）。
func extractEpisodeTzOffsetMin(_ episode: [StoredSleepRow]) -> Int? {
    if episode.isEmpty { return nil }
    let ordered = episode.enumerated().sorted { a, b in
        a.element.session.endTime != b.element.session.endTime
            ? a.element.session.endTime < b.element.session.endTime
            : a.offset < b.offset
    }.map { $0.element }
    for i in stride(from: ordered.count - 1, through: 0, by: -1) {
        if let tz = ordered[i].session.tzOffsetMin, TimeUtil.isValidTzOffsetMin(tz) {
            return tz
        }
    }
    return nil
}

/// 收集每个日期的代表性 UTC 偏移：主夜间片段 → 睡眠会话 → 最晚运动（`collectDailyTzOffsets`）。
func collectDailyTzOffsets(
    dates: [String],
    sleepByDate: [String: [StoredSleepRow]],
    primaryEpisodeByDate: [String: [StoredSleepRow]],
    workouts: [StoredWorkoutRow]
) -> [DailyTimezoneEntry] {
    var workoutTzByDate: [String: (startTime: Int, tzOffsetMin: Int)] = [:]
    for w in workouts {
        guard let tz = w.workout.tzOffsetMin, TimeUtil.isValidTzOffsetMin(tz) else { continue }
        if let prev = workoutTzByDate[w.date] {
            if w.workout.startTime >= prev.startTime {
                workoutTzByDate[w.date] = (startTime: w.workout.startTime, tzOffsetMin: tz)
            }
        } else {
            workoutTzByDate[w.date] = (startTime: w.workout.startTime, tzOffsetMin: tz)
        }
    }

    var out: [DailyTimezoneEntry] = []
    for d in dates {
        let sessions = sleepByDate[d] ?? []
        let primaryEp = primaryEpisodeByDate[d]
        let tz: Int? =
            (primaryEp != nil ? extractEpisodeTzOffsetMin(primaryEp ?? []) : nil) ??
            extractEpisodeTzOffsetMin(sessions) ??
            workoutTzByDate[d]?.tzOffsetMin
        if let tz = tz {
            out.append(DailyTimezoneEntry(date: d, tzOffsetMin: tz))
        }
    }
    return out
}

/// 从主夜间片段提取加权平均夜间呼吸率（`extractOvernightBreathRate`）。
func extractOvernightBreathRate(_ primaryEp: [StoredSleepRow]?) -> Double? {
    guard let primaryEp = primaryEp else { return nil }
    let withRate = primaryEp.filter { s in
        guard let r = s.session.breathRate else { return false }
        return r.isFinite && r >= 6 && r <= 40
    }
    if withRate.isEmpty { return nil }
    let wSum = withRate.reduce(0) { $0 + max(1, $1.session.durationMin) }
    let weighted = withRate.reduce(0.0) { acc, s in
        acc + (s.session.breathRate ?? 0) * Double(max(1, s.session.durationMin))
    }
    return round1(weighted / Double(wSum))
}
