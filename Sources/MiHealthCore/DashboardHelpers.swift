import Foundation

/// 与原项目 `packages/core/src/analytics/dashboardHelpers.ts` 逐行对应（M3-4 聚合层）。
///
/// 这里定义今日总览 / 趋势的公共类型，以及 24 个聚合辅助纯函数。
/// 所有 `Map` 入参与返回值都用 `OrderedMap` 承载，以复刻 JS 的插入顺序语义。

// MARK: - 类型

public enum CaloriesSource: String, Sendable, Equatable, Codable {
    case heartRate = "heart_rate"
    case device
    case none
}

/// 聚合层使用的用户档案：字段与原项目 `UserProfileSettings` 一致，
/// 但 `age` / `customMaxHr` / 时区偏移保持 JS 的 number 语义（可能是非有限数）。
public struct DashboardProfile: Sendable, Equatable, Codable {
    public var age: Double
    public var sex: BiologicalSex
    public var customMaxHr: Double?
    public var heightCm: Double?
    public var weightKg: Double?
    public var baseSleepNeedMin: Int
    public var stepGoal: Int
    public var syncIntervalMinutes: Int
    public var language: ProfileLanguage
    public var stressSource: StressSourcePreference
    /// 可选的户外跑步天气与热应激 VO2 max 补偿（默认关闭）。
    public var weatherHeatAdjust: Bool?
    /// 取整到 0.1° 的粗粒度纬度。
    public var weatherLat: Double?
    /// 取整到 0.1° 的粗粒度经度。
    public var weatherLon: Double?
    /// 采集粗粒度位置时的 UTC 偏移（分钟）。
    public var weatherTzOffsetMin: Double?

    public init(
        age: Double = 30,
        sex: BiologicalSex = .male,
        customMaxHr: Double? = nil,
        heightCm: Double? = nil,
        weightKg: Double? = nil,
        baseSleepNeedMin: Int = 450,
        stepGoal: Int = 8000,
        syncIntervalMinutes: Int = 60,
        language: ProfileLanguage = .zhCN,
        stressSource: StressSourcePreference = .autonomic,
        weatherHeatAdjust: Bool? = false,
        weatherLat: Double? = nil,
        weatherLon: Double? = nil,
        weatherTzOffsetMin: Double? = nil
    ) {
        self.age = age
        self.sex = sex
        self.customMaxHr = customMaxHr
        self.heightCm = heightCm
        self.weightKg = weightKg
        self.baseSleepNeedMin = baseSleepNeedMin
        self.stepGoal = stepGoal
        self.syncIntervalMinutes = syncIntervalMinutes
        self.language = language
        self.stressSource = stressSource
        self.weatherHeatAdjust = weatherHeatAdjust
        self.weatherLat = weatherLat
        self.weatherLon = weatherLon
        self.weatherTzOffsetMin = weatherTzOffsetMin
    }

    /// 从存储层的 `UserProfileSettings` 转换。
    public init(_ settings: UserProfileSettings) {
        self.init(
            age: Double(settings.age),
            sex: BiologicalSex(rawValue: settings.sex) ?? .other,
            customMaxHr: settings.customMaxHr.map(Double.init),
            heightCm: settings.heightCm.map(Double.init),
            weightKg: settings.weightKg,
            baseSleepNeedMin: settings.baseSleepNeedMin,
            stepGoal: settings.stepGoal,
            syncIntervalMinutes: settings.syncIntervalMinutes,
            language: settings.language,
            stressSource: settings.stressSource,
            weatherHeatAdjust: settings.weatherHeatAdjust,
            weatherLat: settings.weatherLat,
            weatherLon: settings.weatherLon,
            weatherTzOffsetMin: settings.weatherTzOffsetMin.map(Double.init)
        )
    }

    public func energyProfile(customMaxHr: Double? = nil) -> EnergyProfile {
        EnergyProfile(
            age: age,
            sex: sex,
            heightCm: heightCm,
            weightKg: weightKg,
            customMaxHr: customMaxHr ?? self.customMaxHr
        )
    }

    /// `{ ...profile, customMaxHr: value }` 的浅拷贝。
    public func withCustomMaxHr(_ value: Double?) -> DashboardProfile {
        var copy = self
        copy.customMaxHr = value
        return copy
    }
}

/// 带 SpO2 摘要与逐次 VO2 max 估算的训练记录。
///
/// `vo2ExcludedByElevation` / `vo2HeatAdjusted` / `heatStressLevel` 在原版是可选键：
/// `summarizeWorkoutSpO2` 不写前两个，`attachWorkoutVo2Estimates` 才写，
/// 因此这里用 `nil` 表示「键不存在」而不是「值为 null」。
public struct WorkoutSummary: Sendable, Equatable {
    public var row: StoredWorkoutRow
    public var spo2Avg: Double?
    public var spo2Min: Double?
    public var spo2Max: Double?
    public var vo2MaxEstimate: Double?
    public var vo2ExcludedByElevation: Bool?
    public var vo2HeatAdjusted: Bool?
    public var heatStressLevel: HeatStressLevel?

    public init(
        row: StoredWorkoutRow,
        spo2Avg: Double? = nil,
        spo2Min: Double? = nil,
        spo2Max: Double? = nil,
        vo2MaxEstimate: Double? = nil,
        vo2ExcludedByElevation: Bool? = nil,
        vo2HeatAdjusted: Bool? = nil,
        heatStressLevel: HeatStressLevel? = nil
    ) {
        self.row = row
        self.spo2Avg = spo2Avg
        self.spo2Min = spo2Min
        self.spo2Max = spo2Max
        self.vo2MaxEstimate = vo2MaxEstimate
        self.vo2ExcludedByElevation = vo2ExcludedByElevation
        self.vo2HeatAdjusted = vo2HeatAdjusted
        self.heatStressLevel = heatStressLevel
    }

    public var date: String { row.date }
    public var record: WorkoutRecord { row.record }
    public var startTime: Int { row.record.startTime }
    public var endTime: Int { row.record.endTime }
    public var calories: Double? { row.record.calories }
}

public struct HeartRatePoint: Sendable, Equatable, Codable {
    public var ts: Int
    public var bpm: Int

    public init(ts: Int, bpm: Int) {
        self.ts = ts
        self.bpm = bpm
    }
}

public struct HourlyStepsPoint: Sendable, Equatable, Codable {
    public var ts: Int
    public var steps: Int

    public init(ts: Int, steps: Int) {
        self.ts = ts
        self.steps = steps
    }
}

/// 睡眠段的起止窗口。空数组时原版 `Math.min()` / `Math.max()` 返回 ±Infinity，
/// 这里保留该语义而不是提前返回 nil。
public struct EpisodeWindow: Sendable, Equatable, Codable {
    public var startTime: Double
    public var endTime: Double

    public init(startTime: Double, endTime: Double) {
        self.startTime = startTime
        self.endTime = endTime
    }
}

public struct HrvRange: Sendable, Equatable, Codable {
    public var min: Double
    public var max: Double

    public init(min: Double, max: Double) {
        self.min = min
        self.max = max
    }
}

public struct HrvExtraction: Sendable, Equatable, Codable {
    public var avg: Double?
    public var range: HrvRange?

    public init(avg: Double?, range: HrvRange?) {
        self.avg = avg
        self.range = range
    }
}

public struct ActiveCaloriesResult: Sendable, Equatable, Codable {
    public var kcal: Double
    public var source: CaloriesSource

    public init(kcal: Double, source: CaloriesSource) {
        self.kcal = kcal
        self.source = source
    }
}

public struct DailyOverview: Sendable, Equatable, Codable {
    public var date: String
    public var recovery: RecoveryResult
    public var healthMonitor: HealthMonitorResult
    public var travelStatus: TravelStatusResult
    public var strain: StrainResult
    public var sleep: SleepAnalysisResult
    public var stress: StressAnalysisResult
    public var targetStrain: TargetStrainGuidance
    public var trainingLoad: TrainingLoadSummary
    public var cardioFitness: CardioFitnessResult
    public var workouts: [WorkoutSummary]
    /// 近 60 天基线窗口内是否有任何已同步训练。
    public var hasRecentWorkouts: Bool
    /// 截至 `date` 的滚动 7 天窗口内已同步训练次数。
    public var recentWorkouts7d: Int
    /// 近 60 天基线窗口内是否有任何睡眠段带隔夜 HRV。
    public var hasRecentHrv: Bool
    public var hrvMs: Double?
    public var hrvRange: HrvRange?
    public var restingHrBpm: Double?
    public var spo2Avg: Double?
    public var steps: Double
    public var activeCalories: Double
    public var caloriesSource: CaloriesSource
    public var bmrCalories: Double?
    public var totalCalories: Double?
    public var stepGoal: Double
    public var sleepStages: [SleepStage]
    public var sleepWindow: EpisodeWindow?
    public var heartRateSeries: [HeartRatePoint]
    public var hourlyStepsSeries: [HourlyStepsPoint]?
    public var stressSeries: [StressPoint]

    public init(
        date: String,
        recovery: RecoveryResult,
        healthMonitor: HealthMonitorResult,
        travelStatus: TravelStatusResult,
        strain: StrainResult,
        sleep: SleepAnalysisResult,
        stress: StressAnalysisResult,
        targetStrain: TargetStrainGuidance,
        trainingLoad: TrainingLoadSummary,
        cardioFitness: CardioFitnessResult,
        workouts: [WorkoutSummary],
        hasRecentWorkouts: Bool,
        recentWorkouts7d: Int,
        hasRecentHrv: Bool,
        hrvMs: Double?,
        hrvRange: HrvRange?,
        restingHrBpm: Double?,
        spo2Avg: Double?,
        steps: Double,
        activeCalories: Double,
        caloriesSource: CaloriesSource,
        bmrCalories: Double?,
        totalCalories: Double?,
        stepGoal: Double,
        sleepStages: [SleepStage],
        sleepWindow: EpisodeWindow?,
        heartRateSeries: [HeartRatePoint],
        hourlyStepsSeries: [HourlyStepsPoint]?,
        stressSeries: [StressPoint]
    ) {
        self.date = date
        self.recovery = recovery
        self.healthMonitor = healthMonitor
        self.travelStatus = travelStatus
        self.strain = strain
        self.sleep = sleep
        self.stress = stress
        self.targetStrain = targetStrain
        self.trainingLoad = trainingLoad
        self.cardioFitness = cardioFitness
        self.workouts = workouts
        self.hasRecentWorkouts = hasRecentWorkouts
        self.recentWorkouts7d = recentWorkouts7d
        self.hasRecentHrv = hasRecentHrv
        self.hrvMs = hrvMs
        self.hrvRange = hrvRange
        self.restingHrBpm = restingHrBpm
        self.spo2Avg = spo2Avg
        self.steps = steps
        self.activeCalories = activeCalories
        self.caloriesSource = caloriesSource
        self.bmrCalories = bmrCalories
        self.totalCalories = totalCalories
        self.stepGoal = stepGoal
        self.sleepStages = sleepStages
        self.sleepWindow = sleepWindow
        self.heartRateSeries = heartRateSeries
        self.hourlyStepsSeries = hourlyStepsSeries
        self.stressSeries = stressSeries
    }
}

public struct TrendPoint: Sendable, Equatable, Codable {
    public var date: String
    public var recoveryScore: Double?
    public var recoveryZone: RecoveryZone
    public var strainPct: Double
    public var strainIndex: Double
    public var rawTrimp: Double
    public var aerobicMin: Double
    public var sleepScore: Double?
    public var sleepDurationMin: Double
    public var hrvMs: Double?
    public var restingHrBpm: Double?
    public var spo2Avg: Double?
    public var stressAvg: Double?
    public var highStressMin: Double
    public var steps: Double
    public var activeCalories: Double

    public init(
        date: String,
        recoveryScore: Double?,
        recoveryZone: RecoveryZone,
        strainPct: Double,
        strainIndex: Double,
        rawTrimp: Double,
        aerobicMin: Double,
        sleepScore: Double?,
        sleepDurationMin: Double,
        hrvMs: Double?,
        restingHrBpm: Double?,
        spo2Avg: Double?,
        stressAvg: Double?,
        highStressMin: Double,
        steps: Double,
        activeCalories: Double
    ) {
        self.date = date
        self.recoveryScore = recoveryScore
        self.recoveryZone = recoveryZone
        self.strainPct = strainPct
        self.strainIndex = strainIndex
        self.rawTrimp = rawTrimp
        self.aerobicMin = aerobicMin
        self.sleepScore = sleepScore
        self.sleepDurationMin = sleepDurationMin
        self.hrvMs = hrvMs
        self.restingHrBpm = restingHrBpm
        self.spo2Avg = spo2Avg
        self.stressAvg = stressAvg
        self.highStressMin = highStressMin
        self.steps = steps
        self.activeCalories = activeCalories
    }
}

public struct TrendsResponse: Sendable, Equatable, Codable {
    public var days: Int
    public var hrvBaselineMean: Double?
    public var hrvBaselineStd: Double?
    public var hrvStatus: HrvStatusResult?
    public var rhrBaselineMean: Double?
    public var rhrBaselineStd: Double?
    public var trainingLoad: TrainingLoadSummary
    public var cardioFitness: CardioFitnessResult
    /// 选定区间内按时间顺序的逐次 VO2 max 与有氧效率点。
    public var cardioFitnessSeries: [CardioFitnessTrendPoint]?
    public var avgActiveCalories: Double?
    public var bmrCalories: Double?
    public var avgStress: Double?
    /// 渲染压力点背后的信号引擎（`autonomic`、`device` 或 `none`）。
    public var stressSource: StressSource?
    public var stressHrvCorrelation: StressHrvCorrelation?
    public var periodComparison: PeriodComparisonResult
    public var workouts: [WorkoutSummary]
    public var points: [TrendPoint]

    public init(
        days: Int,
        hrvBaselineMean: Double?,
        hrvBaselineStd: Double?,
        hrvStatus: HrvStatusResult?,
        rhrBaselineMean: Double?,
        rhrBaselineStd: Double?,
        trainingLoad: TrainingLoadSummary,
        cardioFitness: CardioFitnessResult,
        cardioFitnessSeries: [CardioFitnessTrendPoint]?,
        avgActiveCalories: Double?,
        bmrCalories: Double?,
        avgStress: Double?,
        stressSource: StressSource?,
        stressHrvCorrelation: StressHrvCorrelation?,
        periodComparison: PeriodComparisonResult,
        workouts: [WorkoutSummary],
        points: [TrendPoint]
    ) {
        self.days = days
        self.hrvBaselineMean = hrvBaselineMean
        self.hrvBaselineStd = hrvBaselineStd
        self.hrvStatus = hrvStatus
        self.rhrBaselineMean = rhrBaselineMean
        self.rhrBaselineStd = rhrBaselineStd
        self.trainingLoad = trainingLoad
        self.cardioFitness = cardioFitness
        self.cardioFitnessSeries = cardioFitnessSeries
        self.avgActiveCalories = avgActiveCalories
        self.bmrCalories = bmrCalories
        self.avgStress = avgStress
        self.stressSource = stressSource
        self.stressHrvCorrelation = stressHrvCorrelation
        self.periodComparison = periodComparison
        self.workouts = workouts
        self.points = points
    }
}

/// `computeDailyOverview` 的输入快照：取数与计算分离，便于一致性测试。
public struct DailySnapshot: Sendable {
    public var effectiveDate: String
    public var timeZone: String
    public var todayInTz: String
    public var nowHourInTz: Double
    public var profile: DashboardProfile
    public var sleepRows: [StoredSleepRow]
    public var sleepByDate: OrderedMap<[StoredSleepRow]>
    public var primaryEpisodeByDate: OrderedMap<[StoredSleepRow]>
    public var rhrMap: OrderedMap<Double>
    public var hrByDate: OrderedMap<[HeartRateSample]>
    public var spo2Map: OrderedMap<[Double]>
    public var overnightSpo2Vals: [Double]
    /// 有带时间戳的 SpO2 时，把每个基线日映射到其隔夜睡眠窗口内的 SpO2 值。
    public var baselineOvernightSpo2ByDate: OrderedMap<[Double]>?
    public var todayStressSamples: [StressSample]
    public var stepsMap: OrderedMap<Double>
    public var todayHourlySteps: [HourlyStepsPoint]
    public var caloriesMap: OrderedMap<Double>
    public var allRecentWorkouts: [StoredWorkoutRow]
    public var todayWorkouts: [WorkoutSummary]

    public init(
        effectiveDate: String,
        timeZone: String,
        todayInTz: String,
        nowHourInTz: Double,
        profile: DashboardProfile,
        sleepRows: [StoredSleepRow],
        sleepByDate: OrderedMap<[StoredSleepRow]>,
        primaryEpisodeByDate: OrderedMap<[StoredSleepRow]>,
        rhrMap: OrderedMap<Double>,
        hrByDate: OrderedMap<[HeartRateSample]>,
        spo2Map: OrderedMap<[Double]>,
        overnightSpo2Vals: [Double],
        baselineOvernightSpo2ByDate: OrderedMap<[Double]>? = nil,
        todayStressSamples: [StressSample],
        stepsMap: OrderedMap<Double>,
        todayHourlySteps: [HourlyStepsPoint],
        caloriesMap: OrderedMap<Double>,
        allRecentWorkouts: [StoredWorkoutRow],
        todayWorkouts: [WorkoutSummary]
    ) {
        self.effectiveDate = effectiveDate
        self.timeZone = timeZone
        self.todayInTz = todayInTz
        self.nowHourInTz = nowHourInTz
        self.profile = profile
        self.sleepRows = sleepRows
        self.sleepByDate = sleepByDate
        self.primaryEpisodeByDate = primaryEpisodeByDate
        self.rhrMap = rhrMap
        self.hrByDate = hrByDate
        self.spo2Map = spo2Map
        self.overnightSpo2Vals = overnightSpo2Vals
        self.baselineOvernightSpo2ByDate = baselineOvernightSpo2ByDate
        self.todayStressSamples = todayStressSamples
        self.stepsMap = stepsMap
        self.todayHourlySteps = todayHourlySteps
        self.caloriesMap = caloriesMap
        self.allRecentWorkouts = allRecentWorkouts
        self.todayWorkouts = todayWorkouts
    }
}

/// `computeTrends` 的输入快照。
public struct TrendsSnapshot: Sendable {
    public var clampedDays: Int
    public var endDate: String
    public var todayInTz: String
    public var nowHourInTz: Double
    public var evalDates: [String]
    public var profile: DashboardProfile
    public var sleepByDate: OrderedMap<[StoredSleepRow]>
    public var primaryEpisodeByDate: OrderedMap<[StoredSleepRow]>
    public var rhrMap: OrderedMap<Double>
    public var hrByDate: OrderedMap<[HeartRateSample]>
    public var spo2Map: OrderedMap<[Double]>
    public var overnightSpo2ByDate: OrderedMap<[Double]>
    public var stressByDate: OrderedMap<[StressSample]>
    public var stepsMap: OrderedMap<Double>
    public var hourlyStepsByDate: OrderedMap<[HourlyStepsPoint]>?
    public var caloriesMap: OrderedMap<Double>
    public var allWorkouts: [StoredWorkoutRow]
    public var rangeWorkouts: [WorkoutSummary]

    public init(
        clampedDays: Int,
        endDate: String,
        todayInTz: String,
        nowHourInTz: Double,
        evalDates: [String],
        profile: DashboardProfile,
        sleepByDate: OrderedMap<[StoredSleepRow]>,
        primaryEpisodeByDate: OrderedMap<[StoredSleepRow]>,
        rhrMap: OrderedMap<Double>,
        hrByDate: OrderedMap<[HeartRateSample]>,
        spo2Map: OrderedMap<[Double]>,
        overnightSpo2ByDate: OrderedMap<[Double]>,
        stressByDate: OrderedMap<[StressSample]>,
        stepsMap: OrderedMap<Double>,
        hourlyStepsByDate: OrderedMap<[HourlyStepsPoint]>? = nil,
        caloriesMap: OrderedMap<Double>,
        allWorkouts: [StoredWorkoutRow],
        rangeWorkouts: [WorkoutSummary]
    ) {
        self.clampedDays = clampedDays
        self.endDate = endDate
        self.todayInTz = todayInTz
        self.nowHourInTz = nowHourInTz
        self.evalDates = evalDates
        self.profile = profile
        self.sleepByDate = sleepByDate
        self.primaryEpisodeByDate = primaryEpisodeByDate
        self.rhrMap = rhrMap
        self.hrByDate = hrByDate
        self.spo2Map = spo2Map
        self.overnightSpo2ByDate = overnightSpo2ByDate
        self.stressByDate = stressByDate
        self.stepsMap = stepsMap
        self.hourlyStepsByDate = hourlyStepsByDate
        self.caloriesMap = caloriesMap
        self.allWorkouts = allWorkouts
        self.rangeWorkouts = rangeWorkouts
    }
}

// MARK: - 睡眠聚合

/// 今天是否仍是「心率数据不完整」的一天：仅当 `date` 就是时区内的今天且当前小时 < 20。
public func isPartialDayForHr(
    _ date: String,
    _ todayInTz: String,
    _ hrSamples: [HeartRateSample],
    _ nowHourInTz: Double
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
        return Double(maxTs - minTs) < 16 * 3600
    }
    return false
}

/// 最长的隔夜睡眠段（合计 >= 180 分钟，含跨午夜分段）。
public func getPrimaryOvernightEpisode(_ sessions: [StoredSleepRow]) -> [StoredSleepRow]? {
    let episodes = SleepAnalytics.groupSleepEpisodes(sessions)
    let overnight = episodes
        .map { (ep: $0, totalMin: SleepAnalytics.clipOverlappingDurationMin($0)) }
        .filter { $0.totalMin >= 180 }
        .stableSorted { $0.totalMin > $1.totalMin }
    return overnight.first?.ep
}

public func buildPrimaryOvernightMap(
    _ sleepByDate: OrderedMap<[StoredSleepRow]>
) -> OrderedMap<[StoredSleepRow]> {
    var map = OrderedMap<[StoredSleepRow]>()
    for (date, rows) in sleepByDate.pairs {
        if let primary = getPrimaryOvernightEpisode(rows) {
            map[date] = primary
        }
    }
    return map
}

/// 睡眠段的起止窗口；空数组返回 `(Infinity, -Infinity)`，与 `Math.min()` / `Math.max()` 一致。
public func getEpisodeWindow(_ episode: [StoredSleepRow]) -> EpisodeWindow {
    var start = Double.infinity
    var end = -Double.infinity
    for s in episode {
        start = min(start, Double(s.startTime))
        end = max(end, Double(s.endTime))
    }
    return EpisodeWindow(startTime: start, endTime: end)
}

/// 把一段睡眠里的所有分期按起点排序，并在 >= 60 秒的缺口处补一段清醒（stage 5）。
public func mergeEpisodeStages(_ episode: [StoredSleepRow]) -> [SleepStage] {
    let raw = episode
        .flatMap { $0.stages }
        .stableSorted { $0.startTime < $1.startTime }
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

/// 从主夜间睡眠段提取按时长加权的 HRV 均值与极值范围。
public func extractHrvFromPrimaryEpisode(_ primaryEp: [StoredSleepRow]?) -> HrvExtraction {
    guard let primaryEp else { return HrvExtraction(avg: nil, range: nil) }
    let withHrv = primaryEp.filter { s in
        guard let hrv = s.avgHrvMs, hrv.isFinite, hrv >= 5, hrv <= 300 else { return false }
        return true
    }
    if withHrv.isEmpty { return HrvExtraction(avg: nil, range: nil) }

    var weightSum = 0.0
    var weighted = 0.0
    for s in withHrv {
        let w = jsMax(1, Double(s.durationMin))
        weightSum += w
        weighted += (s.avgHrvMs ?? 0) * w
    }
    let weightedAvg = jsRound1(weighted / weightSum)

    let mins = withHrv.compactMap { s -> Double? in
        guard let v = s.minHrvMs, v.isFinite else { return nil }
        return v
    }
    let maxs = withHrv.compactMap { s -> Double? in
        guard let v = s.maxHrvMs, v.isFinite else { return nil }
        return v
    }

    let range: HrvRange? = (mins.isEmpty || maxs.isEmpty)
        ? nil
        : HrvRange(min: mins.reduce(Double.infinity) { min($0, $1) }, max: maxs.reduce(-Double.infinity) { max($0, $1) })

    return HrvExtraction(avg: weightedAvg, range: range)
}

/// 最长的隔夜睡眠段里按时长加权的平均心率；所有段都没有有效心率时返回 nil。
public func getOvernightEpisodeAvgHr(_ sessions: [StoredSleepRow]) -> Double? {
    let episodes = SleepAnalytics.groupSleepEpisodes(sessions)
        .map { (ep: $0, totalMin: SleepAnalytics.clipOverlappingDurationMin($0)) }
        .filter { $0.totalMin >= 180 }
        .stableSorted { $0.totalMin > $1.totalMin }
    for entry in episodes {
        let withHr = entry.ep.filter { s in
            guard let hr = s.avgHr else { return false }
            return hr >= 25 && hr <= 220
        }
        if !withHr.isEmpty {
            var weightSum = 0.0
            var weighted = 0.0
            for s in withHr {
                let w = jsMax(1, Double(s.durationMin))
                weightSum += w
                weighted += Double(s.avgHr ?? 0) * w
            }
            return jsRound(weighted / weightSum)
        }
    }
    return nil
}

/// 先在全部行上做跨午夜分段归并，再按醒来日期分组。
public func groupSleepRowsByDate(_ sleepRows: [StoredSleepRow]) -> OrderedMap<[StoredSleepRow]> {
    let episodes = SleepAnalytics.groupSleepEpisodes(sleepRows)
    var byDate = OrderedMap<[StoredSleepRow]>()
    for ep in episodes {
        if ep.isEmpty { continue }
        let wakeDate = ep[ep.count - 1].date
        if byDate.has(wakeDate) {
            byDate[wakeDate]?.append(contentsOf: ep)
        } else {
            byDate[wakeDate] = ep
        }
    }
    return byDate
}

/// `date` 与 `date + 1` 的分期级睡眠区间（跳过清醒分期与零长区间）。
public func extractSleepIntervalsForDate(
    _ date: String,
    _ sleepByDate: OrderedMap<[StoredSleepRow]>
) -> [TimeIntervalSpan] {
    let nextDate = TimeSupport.shiftIsoDate(date, deltaDays: 1)
    var rows = sleepByDate[date] ?? []
    rows.append(contentsOf: sleepByDate[nextDate] ?? [])
    var intervals: [TimeIntervalSpan] = []
    for s in rows {
        if !s.stages.isEmpty {
            for st in s.stages where st.stage != 5 && st.endTime > st.startTime {
                intervals.append(TimeIntervalSpan(startTime: st.startTime, endTime: st.endTime))
            }
        } else if s.endTime > s.startTime {
            intervals.append(TimeIntervalSpan(startTime: s.startTime, endTime: s.endTime))
        }
    }
    return intervals
}

/// `date` 与 `date + 1` 的完整睡眠包络（保留睡眠中途的短暂清醒），
/// 使凌晨 3 点的起夜不会泄漏进日间自主神经压力。
public func extractSleepEnvelopeIntervalsForDate(
    _ date: String,
    _ sleepByDate: OrderedMap<[StoredSleepRow]>
) -> [TimeIntervalSpan] {
    let nextDate = TimeSupport.shiftIsoDate(date, deltaDays: 1)
    var rows = sleepByDate[date] ?? []
    rows.append(contentsOf: sleepByDate[nextDate] ?? [])
    var intervals: [TimeIntervalSpan] = []
    for s in rows where s.endTime > s.startTime {
        intervals.append(TimeIntervalSpan(startTime: s.startTime, endTime: s.endTime))
    }
    return intervals
}

// MARK: - SpO2 / RHR

/// 已排序 SpO2 样本在 `[startTs, endTs]` 内的值（起点用二分查找）。
public func sliceSpO2ByTimestampRange(
    _ sortedSamples: [SpO2Sample],
    _ startTs: Double,
    _ endTs: Double
) -> [Double] {
    if sortedSamples.isEmpty || endTs < startTs { return [] }
    var lo = 0
    var hi = sortedSamples.count
    while lo < hi {
        let mid = (lo + hi) / 2
        if Double(sortedSamples[mid].timestamp) < startTs { lo = mid + 1 } else { hi = mid }
    }
    var out: [Double] = []
    var i = lo
    while i < sortedSamples.count, Double(sortedSamples[i].timestamp) <= endTs {
        out.append(Double(sortedSamples[i].value))
        i += 1
    }
    return out
}

/// 生理有效（30–130 bpm）样本的平均静息心率，保留 1 位小数。
public func meanValidRhr(_ vals: [Double]) -> Double? {
    let valid = vals.filter { $0.isFinite && $0 >= 30 && $0 <= 130 }
    if valid.isEmpty { return nil }
    return jsRound1(valid.reduce(0.0, +) / Double(valid.count))
}

private func isValidPhysiologicalRhr(_ bpm: Double?) -> Bool {
    guard let bpm else { return false }
    return bpm.isFinite && bpm >= 30 && bpm <= 130
}

/// 基线窗口内既没有显式 RHR、也没有隔夜睡眠平均心率的日期，合并成连续区间。
public func findMissingRhrDateSpans(
    _ baselineDates: [String],
    _ hrFetchStart: String,
    _ rhrMap: OrderedMap<Double>,
    _ sleepByDate: OrderedMap<[StoredSleepRow]>
) -> [(String, String)] {
    var missing: [String] = []
    for d in baselineDates {
        if !jsStringLessThan(d, hrFetchStart) { continue }
        if isValidPhysiologicalRhr(rhrMap[d]) { continue }
        if isValidPhysiologicalRhr(getOvernightEpisodeAvgHr(sleepByDate[d] ?? [])) { continue }
        missing.append(d)
    }
    if missing.isEmpty { return [] }
    var spans: [(String, String)] = []
    var spanStart = missing[0]
    var spanEnd = missing[0]
    for i in 1..<missing.count {
        if TimeSupport.shiftIsoDate(spanEnd, deltaDays: 1) == missing[i] {
            spanEnd = missing[i]
        } else {
            spans.append((spanStart, spanEnd))
            spanStart = missing[i]
            spanEnd = missing[i]
        }
    }
    spans.append((spanStart, spanEnd))
    return spans
}

public func averageSpo2(_ vals: [Double]) -> Double? {
    if vals.isEmpty { return nil }
    return jsRound1(vals.reduce(0.0, +) / Double(vals.count))
}

/// 抗离群的隔夜 SpO2 摘要：要求 >= 3 个隔夜样本并取中位数，
/// 使单次表带松动或日间手腕运动伪影永远不会扣掉 15 分恢复度。
public func medianRecoverySpo2(_ overnightVals: [Double]) -> Double? {
    if overnightVals.count < 3 { return nil }
    let sorted = overnightVals.stableSorted { $0 - $1 < 0 }
    let mid = sorted.count / 2
    let med = sorted.count % 2 == 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2
    return jsRound1(med)
}

/// 静息心率三级回退：显式 RHR → 最长隔夜睡眠段的加权平均心率 → 覆盖 >= 6 小时的
/// 心率第 10 百分位（按分钟分箱，采样率无关）。
public func resolveRestingHr(
    _ date: String,
    _ explicitRhrMap: OrderedMap<Double>,
    _ sessions: [StoredSleepRow],
    _ hrSamples: [HeartRateSample]
) -> Double? {
    if let explicit = explicitRhrMap[date], isValidPhysiologicalRhr(explicit) { return explicit }

    if let overnightHr = getOvernightEpisodeAvgHr(sessions), isValidPhysiologicalRhr(overnightHr) {
        return overnightHr
    }

    if hrSamples.count >= 12 {
        var minTs = hrSamples[0].timestamp
        var maxTs = hrSamples[0].timestamp
        var perMinuteOrder: [Int] = []
        var perMinute: [Int: (sum: Double, count: Int)] = [:]
        for s in hrSamples {
            if s.timestamp < minTs { minTs = s.timestamp }
            if s.timestamp > maxTs { maxTs = s.timestamp }
            let bucket = Int((Double(s.timestamp) / 60).rounded(.down))
            if var cur = perMinute[bucket] {
                cur.sum += Double(s.bpm)
                cur.count += 1
                perMinute[bucket] = cur
            } else {
                perMinuteOrder.append(bucket)
                perMinute[bucket] = (sum: Double(s.bpm), count: 1)
            }
        }
        if maxTs - minTs >= 6 * 3600, perMinuteOrder.count >= 12 {
            let sortedBpms = perMinuteOrder
                .map { bucket -> Double in
                    let m = perMinute[bucket]!
                    return jsRound(m.sum / Double(m.count))
                }
                .stableSorted { $0 - $1 < 0 }
            let p10 = sortedBpms[Int((Double(sortedBpms.count) * 0.1).rounded(.down))]
            return isValidPhysiologicalRhr(p10) ? p10 : nil
        }
    }
    return nil
}

/// 心率序列降采样到最多 `maxPoints` 个点（每桶取平均 bpm 与中点时间戳）。
public func downsampleHr(
    _ samples: [HeartRateSample],
    _ maxPoints: Int = 180
) -> [HeartRatePoint] {
    if samples.count <= maxPoints {
        return samples.map { HeartRatePoint(ts: $0.timestamp, bpm: $0.bpm) }
    }
    let bucketSize = Int((Double(samples.count) / Double(maxPoints)).rounded(.up))
    var out: [HeartRatePoint] = []
    var i = 0
    while i < samples.count {
        let end = min(i + bucketSize, samples.count)
        let slice = samples[i..<end]
        let avgBpm = jsRound(Double(slice.reduce(0) { $0 + $1.bpm }) / Double(slice.count))
        // `ArraySlice` 保留原数组的绝对下标，必须从 `startIndex` 起算，
        // 否则从第二个桶开始 `slice[slice.count / 2]` 就会越界（等价于 JS 的相对下标）。
        let midTs = slice[slice.startIndex + slice.count / 2].timestamp
        out.append(HeartRatePoint(ts: midTs, bpm: JsMath.roundInt(avgBpm)))
        i += bucketSize
    }
    return out
}

// MARK: - 活动热量

/// 步数型运动（跑/走/徒步/爬楼等）不参与「非运动步数 NEAT」的抵消。
private let stepBasedWorkoutKeywords = ["run", "walk", "hike", "jog", "treadmill", "elliptical", "stair", "climb"]

private func extractNonStepWorkoutIntervals(_ workouts: [StoredWorkoutRow]) -> [TimeIntervalSpan] {
    var out: [TimeIntervalSpan] = []
    for w in workouts {
        if w.record.endTime <= w.record.startTime { continue }
        let text = "\(w.record.category) \(w.record.sportKey)".lowercased()
        let isStepBased = stepBasedWorkoutKeywords.contains { text.contains($0) }
        if !isStepBased {
            out.append(TimeIntervalSpan(startTime: w.record.startTime, endTime: w.record.endTime))
        }
    }
    return out
}

/// 训练窗口内完全没有心率样本的已记录训练，其设备热量需要额外计入。
private func unmonitoredWorkoutCalories(_ hr: [HeartRateSample], _ workouts: [StoredWorkoutRow]) -> Double {
    var extra = 0.0
    for w in workouts {
        guard let cal = w.record.calories, cal.isFinite, cal > 0 else { continue }
        if w.record.endTime <= w.record.startTime { continue }
        let hasHrInside = hr.contains { $0.timestamp >= w.record.startTime && $0.timestamp <= w.record.endTime }
        if !hasHrInside { extra += cal }
    }
    return extra
}

/// 活动热量：设置了体重且心率覆盖充分（>= 2 小时）时，直接信任 Flex-HR + Keytel Eq2 +
/// 非运动步数 NEAT 模型（同时补记窗口内无心率的已记录训练），避免设备久坐估算虚高；
/// 体重未设置或心率覆盖稀疏（< 2 小时）时回退到设备热量。
public func resolveActiveCalories(
    _ hr: [HeartRateSample],
    _ profile: DashboardProfile,
    _ restingHr: Double?,
    _ deviceKcal: Double,
    _ calibratedVo2Max: Double? = nil,
    _ sleepIntervals: [TimeIntervalSpan]? = nil,
    _ dailySteps: Double? = nil,
    _ dayWorkouts: [StoredWorkoutRow]? = nil
) -> ActiveCaloriesResult {
    let nonStepIntervals = dayWorkouts.map { extractNonStepWorkoutIntervals($0) }
    let est = EnergyAnalytics.calculateHrEnergy(
        samples: hr,
        profile: profile.energyProfile(),
        restingHr: restingHr,
        calibratedVo2Max: calibratedVo2Max,
        sleepIntervals: sleepIntervals,
        dailySteps: dailySteps,
        nonStepWorkoutIntervals: nonStepIntervals
    )
    let extraUnmonitored = dayWorkouts.map { unmonitoredWorkoutCalories(hr, $0) } ?? 0

    if let est, est.coverageMinutes >= 120 {
        return ActiveCaloriesResult(
            kcal: jsRound(Double(est.activeKcal) + extraUnmonitored),
            source: .heartRate
        )
    }
    let combinedHrKcal = est.map { jsRound(Double($0.activeKcal) + extraUnmonitored) } ?? 0
    if let est, est.coverageMinutes >= 30, combinedHrKcal >= deviceKcal {
        return ActiveCaloriesResult(kcal: combinedHrKcal, source: .heartRate)
    }
    if deviceKcal > 0 {
        return ActiveCaloriesResult(kcal: jsRound(deviceKcal), source: .device)
    }
    if let est, est.coverageMinutes >= 30 {
        return ActiveCaloriesResult(kcal: combinedHrKcal, source: .heartRate)
    }
    return ActiveCaloriesResult(kcal: 0, source: .none)
}

// MARK: - 训练摘要

/// 给训练记录补上训练窗口内的 SpO2 摘要；`vo2MaxEstimate` 留给 `attachWorkoutVo2Estimates`。
public func summarizeWorkoutSpO2(_ w: StoredWorkoutRow, _ windowVals: [Double]) -> WorkoutSummary {
    if windowVals.isEmpty {
        return WorkoutSummary(row: w, spo2Avg: nil, spo2Min: nil, spo2Max: nil, vo2MaxEstimate: nil)
    }
    let avg = jsRound1(windowVals.reduce(0.0, +) / Double(windowVals.count))
    var minVal = windowVals[0]
    var maxVal = windowVals[0]
    for v in windowVals {
        minVal = jsMin(minVal, v)
        maxVal = jsMax(maxVal, v)
    }
    return WorkoutSummary(row: w, spo2Avg: avg, spo2Min: minVal, spo2Max: maxVal, vo2MaxEstimate: nil)
}

// MARK: - 天气作用域

/// 开启可选天气补偿且粗粒度位置有效时返回位置缓存键，否则返回 nil。
public func resolveActiveWeatherLocationKey(_ profile: DashboardProfile) -> String? {
    guard profile.weatherHeatAdjust == true,
          isValidCoarseLocation(profile.weatherLat, profile.weatherLon),
          let lat = profile.weatherLat, let lon = profile.weatherLon else { return nil }
    return buildWeatherLocationKey(lat, lon)
}

private func shouldKeepWorkoutWeather(
    activeKey: String?,
    weatherTempC: Double?,
    weatherHumidityPct: Int?,
    weatherDewPointC: Double?,
    weatherCityId: String?
) -> Bool {
    if let activeKey, weatherCityId == activeKey, weatherTempC != nil { return true }
    return weatherTempC == nil && weatherHumidityPct == nil && weatherDewPointC == nil && weatherCityId == nil
}

/// 仅当用户开启了天气补偿且缓存行匹配当前粗粒度位置键时才暴露训练上的天气字段；
/// 关闭天气（或刷新位置）会立即隐藏过期标签。
public func scopeWorkoutsWeatherToProfile(
    _ workouts: [StoredWorkoutRow],
    _ profile: DashboardProfile
) -> [StoredWorkoutRow] {
    let activeKey = resolveActiveWeatherLocationKey(profile)
    return workouts.map { w in
        if shouldKeepWorkoutWeather(
            activeKey: activeKey,
            weatherTempC: w.record.weatherTempC,
            weatherHumidityPct: w.record.weatherHumidityPct,
            weatherDewPointC: w.record.weatherDewPointC,
            weatherCityId: w.record.weatherCityId
        ) { return w }
        var copy = w
        copy.record.weatherTempC = nil
        copy.record.weatherHumidityPct = nil
        copy.record.weatherDewPointC = nil
        copy.record.weatherCityId = nil
        return copy
    }
}

/// `WorkoutSummary` 版本：保留 SpO2 摘要与 VO2 相关字段。
public func scopeWorkoutsWeatherToProfile(
    _ workouts: [WorkoutSummary],
    _ profile: DashboardProfile
) -> [WorkoutSummary] {
    let activeKey = resolveActiveWeatherLocationKey(profile)
    return workouts.map { w in
        if shouldKeepWorkoutWeather(
            activeKey: activeKey,
            weatherTempC: w.record.weatherTempC,
            weatherHumidityPct: w.record.weatherHumidityPct,
            weatherDewPointC: w.record.weatherDewPointC,
            weatherCityId: w.record.weatherCityId
        ) { return w }
        var copy = w
        copy.row.record.weatherTempC = nil
        copy.row.record.weatherHumidityPct = nil
        copy.row.record.weatherDewPointC = nil
        copy.row.record.weatherCityId = nil
        return copy
    }
}

// MARK: - 逐次 VO2 max

/// 给每条训练补上逐次 VO2 max 估算与热应激档位。
///
/// - Parameter resolveRhrForDate: 训练日期当天的静息心率基线（bpm）；返回 nil 时跳过该条。
/// - Parameter resolveMaxHrForDate: 训练日期当天的最大心率；缺省用 `profile.customMaxHr` 或年龄公式。
public func attachWorkoutVo2Estimates(
    _ workouts: [WorkoutSummary],
    _ profile: DashboardProfile,
    _ resolveRhrForDate: (String) -> Double?,
    _ resolveMaxHrForDate: ((String) -> Double)? = nil
) -> [WorkoutSummary] {
    let actualAge = jsClamp(jsRound(profile.age.isFinite ? profile.age : 30), 12, 100)
    let defaultMaxHr = Double(StrainAnalytics.estimateMaxHr(age: actualAge, customMaxHr: profile.customMaxHr))
    let applyHeatAdjustment = resolveActiveWeatherLocationKey(profile) != nil

    return scopeWorkoutsWeatherToProfile(workouts, profile).map { w in
        let heatEval: HeatStressEvaluation? = w.record.weatherTempC != nil
            ? HeatStress.evaluate(
                tempC: w.record.weatherTempC,
                dewPointC: w.record.weatherDewPointC,
                humidityPct: w.record.weatherHumidityPct.map(Double.init)
            )
            : nil

        var out = w
        if let heatEval { out.heatStressLevel = heatEval.level }

        guard let rhr = resolveRhrForDate(w.date) else {
            out.vo2MaxEstimate = nil
            out.vo2ExcludedByElevation = false
            out.vo2HeatAdjusted = false
            return out
        }

        let maxHrUsed = resolveMaxHrForDate.map { $0(w.date) } ?? defaultMaxHr
        let evalResult = FitnessAnalytics.evaluateWorkoutVo2Detailed(
            w.record,
            WorkoutVo2Context(
                actualAge: actualAge,
                sex: profile.sex,
                maxHrUsed: maxHrUsed,
                restingHrUsed: rhr,
                weightKg: profile.weightKg,
                applyHeatAdjustment: applyHeatAdjustment
            )
        )
        out.vo2MaxEstimate = evalResult.estimate?.vo2Max
        out.vo2ExcludedByElevation = evalResult.excludedByElevation
        out.vo2HeatAdjusted = evalResult.estimate?.heatAdjusted ?? false
        return out
    }
}

// MARK: - 时区

/// 睡眠段里最后一个有效 UTC 偏移（按结束时间排序后从后往前找）。
public func extractEpisodeTzOffsetMin(_ episode: [StoredSleepRow]) -> Double? {
    if episode.isEmpty { return nil }
    let ordered = episode.stableSorted { $0.endTime < $1.endTime }
    var i = ordered.count - 1
    while i >= 0 {
        if let tz = ordered[i].tzOffsetMin, TimeSupport.isValidTzOffsetMin(tz) {
            return Double(tz)
        }
        i -= 1
    }
    return nil
}

/// 每天一个时区偏移：主夜间睡眠段 → 当日全部睡眠段 → 当日最晚一条训练。
public func collectDailyTzOffsets(
    _ dates: [String],
    _ sleepByDate: OrderedMap<[StoredSleepRow]>,
    _ primaryEpisodeByDate: OrderedMap<[StoredSleepRow]>,
    _ workouts: [StoredWorkoutRow]
) -> [DailyTimezoneEntry] {
    var workoutTzByDate: [String: (startTime: Int, tzOffsetMin: Double)] = [:]
    for w in workouts {
        guard let tz = w.record.tzOffsetMin, TimeSupport.isValidTzOffsetMin(tz) else { continue }
        let prev = workoutTzByDate[w.date]
        if prev == nil || w.record.startTime >= prev!.startTime {
            workoutTzByDate[w.date] = (startTime: w.record.startTime, tzOffsetMin: Double(tz))
        }
    }

    var out: [DailyTimezoneEntry] = []
    for d in dates {
        let sessions = sleepByDate[d] ?? []
        let primaryEp = primaryEpisodeByDate[d]
        var tz: Double?
        if let primaryEp { tz = extractEpisodeTzOffsetMin(primaryEp) }
        if tz == nil { tz = extractEpisodeTzOffsetMin(sessions) }
        if tz == nil { tz = workoutTzByDate[d]?.tzOffsetMin }
        if let tz {
            out.append(DailyTimezoneEntry(date: d, tzOffsetMin: tz))
        }
    }
    return out
}

// MARK: - 呼吸

/// 主夜间睡眠段里按时长加权的平均呼吸频率（6–40 次/分有效）。
public func extractOvernightBreathRate(_ primaryEp: [StoredSleepRow]?) -> Double? {
    guard let primaryEp else { return nil }
    let withRate = primaryEp.filter { s in
        guard let rate = s.breathRate, rate.isFinite, rate >= 6, rate <= 40 else { return false }
        return true
    }
    if withRate.isEmpty { return nil }
    var wSum = 0.0
    var weighted = 0.0
    for s in withRate {
        let w = jsMax(1, Double(s.durationMin))
        wSum += w
        weighted += (s.breathRate ?? 0) * w
    }
    return jsRound1(weighted / wSum)
}

// MARK: - 训练 → 最大心率观测输入

/// 把存储层训练行转成 `resolveEffectiveMaxHr*` 需要的最小字段。
public func maxHrWorkouts(_ rows: [StoredWorkoutRow]) -> [MaxHrWorkout] {
    rows.map { row in
        MaxHrWorkout(
            date: row.date,
            durationSec: Double(row.record.durationSec),
            maxHr: row.record.maxHr.map(Double.init),
            zonesSec: PartialWorkoutHrZonesSec(row.record.zonesSec)
        )
    }
}

// MARK: - Codable

/// `WorkoutSummary` 在原项目里是 `StoredWorkoutRow & { spo2Avg, spo2Min, spo2Max, vo2MaxEstimate, ... }`，
/// 即**扁平**结构：`WorkoutRecord` 的字段与 `date`、摘要字段在同一层。
/// Swift 侧 `StoredWorkoutRow` 是 `{ record, date }`，因此这里手工做扁平编解码。
extension WorkoutSummary: Codable {
    private enum SummaryKeys: String, CodingKey {
        case date
        case spo2Avg, spo2Min, spo2Max, vo2MaxEstimate
        case vo2ExcludedByElevation, vo2HeatAdjusted, heatStressLevel
    }

    public init(from decoder: Decoder) throws {
        let record = try WorkoutRecord(from: decoder)
        let c = try decoder.container(keyedBy: SummaryKeys.self)
        let date = try c.decode(String.self, forKey: .date)
        self.init(
            row: StoredWorkoutRow(record: record, date: date),
            spo2Avg: try c.decodeIfPresent(Double.self, forKey: .spo2Avg),
            spo2Min: try c.decodeIfPresent(Double.self, forKey: .spo2Min),
            spo2Max: try c.decodeIfPresent(Double.self, forKey: .spo2Max),
            vo2MaxEstimate: try c.decodeIfPresent(Double.self, forKey: .vo2MaxEstimate),
            vo2ExcludedByElevation: try c.decodeIfPresent(Bool.self, forKey: .vo2ExcludedByElevation),
            vo2HeatAdjusted: try c.decodeIfPresent(Bool.self, forKey: .vo2HeatAdjusted),
            heatStressLevel: try c.decodeIfPresent(HeatStressLevel.self, forKey: .heatStressLevel)
        )
    }

    public func encode(to encoder: Encoder) throws {
        try row.record.encode(to: encoder)
        var c = encoder.container(keyedBy: SummaryKeys.self)
        try c.encode(row.date, forKey: .date)
        // `summarizeWorkoutSpO2` / `attachWorkoutVo2Estimates` 总是写出这四个键（可能是 null）。
        try c.encode(spo2Avg, forKey: .spo2Avg)
        try c.encode(spo2Min, forKey: .spo2Min)
        try c.encode(spo2Max, forKey: .spo2Max)
        try c.encode(vo2MaxEstimate, forKey: .vo2MaxEstimate)
        // 这三个键在原版是条件展开：不存在时必须省略，而不是写 null。
        try c.encodeIfPresent(vo2ExcludedByElevation, forKey: .vo2ExcludedByElevation)
        try c.encodeIfPresent(vo2HeatAdjusted, forKey: .vo2HeatAdjusted)
        try c.encodeIfPresent(heatStressLevel, forKey: .heatStressLevel)
    }
}
