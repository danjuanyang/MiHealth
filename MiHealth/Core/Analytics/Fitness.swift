import Foundation

/// 心肺适能（Cardio Fitness / VO2 max）统计内核，逐行移植参考 `packages/core/src/analytics/fitness.ts`。
///
/// - `aggregateVo2MaxEwma`：α=0.3、单步 ±2.5、前两次均值锚定的截断 EWMA。
/// - `isHillyForVo2` / `runningOxygenCostCoef`：地形与慢跑氧耗系数守卫。
/// - `evaluateWorkoutVo2Detailed`：平坦户外跑步（ACSM）/ 快走（Kline Rockport）单次 VO2 评估。
/// - `calculateCardioFitness`：FRIEND 常模 + 60 天 RHR 窗口 + 热应激补偿 + EWMA。
/// - `buildCardioFitnessSeries`：逐次训练 VO2 / 有氧效率趋势序列。

/// 心肺适能评级（`CardioFitnessRating`）。
enum CardioFitnessRating: String, Equatable, Codable {
    case superior
    case excellent
    case good
    case fair
    case poor
}

/// 心肺适能校准方法（`CardioFitnessMethod`）。
enum CardioFitnessMethod: String, Equatable, Codable {
    case runningCalibrated = "running_calibrated"
    case walkingCalibrated = "walking_calibrated"
    case insufficient
}

/// VO2 常模范围（`Vo2NormRange`）。
struct Vo2NormRange: Equatable, Codable {
    var normMid: Double
    var fairMin: Double
    var goodMin: Double
    var excellentMin: Double
    var superiorMin: Double
}

/// 单次训练 VO2 估算（`WorkoutVo2Estimate`）。
struct WorkoutVo2Estimate: Equatable, Codable {
    var vo2Max: Double
    var method: CardioFitnessMethod
    /// 是否应用了炎热/潮湿天气热应激补偿。
    var heatAdjusted: Bool?
}

/// 单次训练 VO2 评估结果（`WorkoutVo2Evaluation`）。
struct WorkoutVo2Evaluation: Equatable {
    var estimate: WorkoutVo2Estimate?
    /// 仅当平坦可评估的跑步/步行满足所有配速/心率/时长守卫但被坡度排除时为 true。
    var excludedByElevation: Bool
}

/// 单次训练 VO2 评估上下文（`WorkoutVo2Context`）。
struct WorkoutVo2Context: Equatable {
    var actualAge: Double
    /// `male` / `female` / `other`
    var sex: String
    var maxHrUsed: Double
    var restingHrUsed: Double
    var weightKg: Double?
    /// 是否对炎热/潮湿平坦跑步应用保守 T+D 热应激补偿。
    var applyHeatAdjustment: Bool?

    init(
        actualAge: Double,
        sex: String,
        maxHrUsed: Double,
        restingHrUsed: Double,
        weightKg: Double? = nil,
        applyHeatAdjustment: Bool? = nil
    ) {
        self.actualAge = actualAge
        self.sex = sex
        self.maxHrUsed = maxHrUsed
        self.restingHrUsed = restingHrUsed
        self.weightKg = weightKg
        self.applyHeatAdjustment = applyHeatAdjustment
    }
}

/// 心肺适能结果（`CardioFitnessResult`）。
struct CardioFitnessResult: Equatable, Codable {
    var vo2Max: Double?
    var rating: CardioFitnessRating?
    var fitnessAge: Int?
    var actualAge: Int
    /// 负值表示估算体能年龄小于实际年龄。
    var ageDelta: Int?
    var method: CardioFitnessMethod
    /// 用于校准的有效户外训练次数。
    var calibratedRunsCount: Int
    /// 因山地/坡度被 VO2 校准排除的合格训练数。
    var excludedHillyWorkoutsCount: Int?
    /// 应用了热应激补偿的校准跑步数。
    var heatAdjustedRunsCount: Int?
    var maxHrUsed: Double
    var restingHrUsed: Double?
    var normRange: Vo2NormRange
}

/// 心肺适能趋势点（`CardioFitnessTrendPoint`）。
struct CardioFitnessTrendPoint: Equatable, Codable {
    var date: String
    var startTime: Int
    var distanceM: Int
    var durationSec: Int
    var avgHr: Int
    /// 平均配速（秒/公里，`durationSec / (distanceM / 1000)`）。
    var avgPaceSecPerKm: Int
    /// 平均水平速度（米/分钟）。
    var speedMPerMin: Double
    /// 有氧效率（`speedMPerMin / avgHr`，m/beat）。
    var aerobicEfficiency: Double
    /// 单次估算 VO2 max（用该运动滚动 60 天 RHR 基线）。
    var estimatedVo2: Double
    /// 截至该次训练的截断 EWMA 平滑 VO2 max。
    var smoothedVo2: Double
    var method: CardioFitnessMethod
    var weatherTempC: Double?
    var weatherHumidityPct: Int?
    var weatherDewPointC: Double?
    var heatStressLevel: HeatStressLevel?
    var heatAdjusted: Bool?
}

/// 带日期的运动记录（`DatedWorkoutRecord` = `WorkoutRecord & { date }`）。
/// 直接复用存储层 `StoredWorkoutRow`（`workout` + `date`）。
typealias DatedWorkoutRecord = StoredWorkoutRow

/// `calculateCardioFitness` 输入（参考内联对象类型）。
struct CardioFitnessInput: Equatable {
    var age: Double
    /// `male` / `female` / `other`
    var sex: String
    var customMaxHr: Double?
    var weightKg: Double?
    var restingHrBaseline: Double?
    var workouts: [StoredWorkoutRow]
    var applyHeatAdjustment: Bool?

    init(
        age: Double,
        sex: String,
        customMaxHr: Double? = nil,
        weightKg: Double? = nil,
        restingHrBaseline: Double?,
        workouts: [StoredWorkoutRow],
        applyHeatAdjustment: Bool? = nil
    ) {
        self.age = age
        self.sex = sex
        self.customMaxHr = customMaxHr
        self.weightKg = weightKg
        self.restingHrBaseline = restingHrBaseline
        self.workouts = workouts
        self.applyHeatAdjustment = applyHeatAdjustment
    }
}

/// `buildCardioFitnessSeries` 输入（参考内联对象类型）。
struct CardioFitnessSeriesInput {
    var age: Double
    /// `male` / `female` / `other`
    var sex: String
    var customMaxHr: Double?
    var weightKg: Double?
    var workouts: [DatedWorkoutRecord]
    var resolveRhrForDate: (String) -> Double?
    var resolveMaxHrForDate: ((String) -> Double)?
    var rangeStart: String
    var endDate: String
    var preferredMethod: CardioFitnessMethod?
    var applyHeatAdjustment: Bool?

    init(
        age: Double,
        sex: String,
        customMaxHr: Double? = nil,
        weightKg: Double? = nil,
        workouts: [DatedWorkoutRecord],
        resolveRhrForDate: @escaping (String) -> Double?,
        resolveMaxHrForDate: ((String) -> Double)? = nil,
        rangeStart: String,
        endDate: String,
        preferredMethod: CardioFitnessMethod? = nil,
        applyHeatAdjustment: Bool? = nil
    ) {
        self.age = age
        self.sex = sex
        self.customMaxHr = customMaxHr
        self.weightKg = weightKg
        self.workouts = workouts
        self.resolveRhrForDate = resolveRhrForDate
        self.resolveMaxHrForDate = resolveMaxHrForDate
        self.rangeStart = rangeStart
        self.endDate = endDate
        self.preferredMethod = preferredMethod
        self.applyHeatAdjustment = applyHeatAdjustment
    }
}

private let VO2_EWMA_ALPHA = 0.3
private let VO2_EWMA_MAX_STEP = 2.5
private let VO2_EWMA_MAX_SESSIONS = 10

/// 按时间顺序（旧→新）以截断 EWMA（α=0.30，单步 ±2.5）平滑单次 VO2 max 估算
/// （`aggregateVo2MaxEwma`）。前两次以均值锚定。
func aggregateVo2MaxEwma(_ chronologicalValues: [Double]) -> Double {
    if chronologicalValues.isEmpty { return 0 }
    if chronologicalValues.count == 1 { return chronologicalValues[0] }
    var ewma = (chronologicalValues[0] + chronologicalValues[1]) / 2
    for i in 2..<chronologicalValues.count {
        let step = clamp(chronologicalValues[i] - ewma, -VO2_EWMA_MAX_STEP, VO2_EWMA_MAX_STEP)
        ewma += VO2_EWMA_ALPHA * step
    }
    return ewma
}

/// 清理上报的累计爬升/下降（米）传感器毛刺：忽略 null/负值、> 10000 m、大于水平距离的尖峰。
private func sanitizeElevationM(_ val: Double?, distanceM: Double) -> Double? {
    guard let val = val, val.isFinite, val >= 0, val <= 10000 else { return nil }
    if val > distanceM { return nil }
    return val
}

/// 判断训练地形是否过陡/多坡而不适合平坦地面 ACSM 跑步 / Rockport 步行 VO2 校准（`isHillyForVo2`）。
func isHillyForVo2(
    distanceM: Double?,
    elevationGainM: Double?,
    elevationLossM: Double?,
    mode: String
) -> Bool {
    guard let distanceM = distanceM, distanceM.isFinite, distanceM > 0 else { return false }
    let gain = sanitizeElevationM(elevationGainM, distanceM: distanceM)
    let loss = sanitizeElevationM(elevationLossM, distanceM: distanceM)
    if gain == nil && loss == nil { return false }

    let distKm = distanceM / 1000
    let maxPerKm = mode == "running" ? 30.0 : 25.0
    let minAbsM = mode == "running" ? 50.0 : 40.0

    if let gain = gain, gain >= minAbsM, gain / distKm > maxPerKm {
        return true
    }
    if let loss = loss, loss >= minAbsM, loss / distKm > maxPerKm {
        return true
    }

    if let gain = gain, let loss = loss {
        let netDeltaM = abs(gain - loss)
        let netGradePct = (netDeltaM / distanceM) * 100
        if netDeltaM >= minAbsM && netGradePct > 2.0 {
            return true
        }
    }

    return false
}

/// 当手环上报 HR 区间时长时，要求活跃区间覆盖记录时长的至少 `minRatio`
/// （跑步 65%，快走 35%），防止忘记停表/长时间空闲尾部。
private func hasSufficientActiveZoneCoverage(_ w: WorkoutRecord, minRatio: Double) -> Bool {
    let z = w.zonesSec
    let totalZoneSec = Double(z.warmup + z.fatBurn + z.aerobic + z.anaerobic + z.extreme)
    // Zero across all buckets means the wearable/stream did not export zone durations.
    if totalZoneSec <= 0 { return true }
    return totalZoneSec / Double(w.durationSec) >= minRatio
}

private let SLOW_JOG_THRESHOLD_M_PER_MIN = 134.0
private let MIN_RUN_SPEED_M_PER_MIN = 90.0
private let MAX_SLOW_JOG_EXTRA_COEF = 0.02

/// ACSM 跑步方程氧耗系数：速度 ≥ 134 m/min 为 0.200，低于时在 90 m/min 线性递增至 0.220
/// （`runningOxygenCostCoef`）。
func runningOxygenCostCoef(speedMPerMin: Double) -> Double {
    if speedMPerMin >= SLOW_JOG_THRESHOLD_M_PER_MIN { return 0.2 }
    let clamped = max(MIN_RUN_SPEED_M_PER_MIN, speedMPerMin)
    let ratio =
        (SLOW_JOG_THRESHOLD_M_PER_MIN - clamped) /
        (SLOW_JOG_THRESHOLD_M_PER_MIN - MIN_RUN_SPEED_M_PER_MIN)
    return 0.2 + MAX_SLOW_JOG_EXTRA_COEF * ratio
}

/// 详细的单次训练 VO2 max 评估（`evaluateWorkoutVo2Detailed`）。
func evaluateWorkoutVo2Detailed(
    _ w: WorkoutRecord,
    ctx: WorkoutVo2Context
) -> WorkoutVo2Evaluation {
    let none = WorkoutVo2Evaluation(estimate: nil, excludedByElevation: false)
    guard let avgHr = w.avgHr,
          Double(w.durationSec).isFinite,
          w.durationSec > 0,
          let distanceM = w.distanceM,
          distanceM.isFinite,
          distanceM > 0 else {
        return none
    }

    if !ctx.restingHrUsed.isFinite || ctx.restingHrUsed < 30 || ctx.restingHrUsed >= ctx.maxHrUsed - 20 {
        return none
    }

    let speedMPerMin = distanceM / (Double(w.durationSec) / 60)
    if !speedMPerMin.isFinite { return none }

    let pctHrr = (Double(avgHr) - ctx.restingHrUsed) / (ctx.maxHrUsed - ctx.restingHrUsed)
    if !pctHrr.isFinite { return none }

    let sportText = "\(w.category) \(w.sportKey)".lowercased()

    // Mode 1: Flat outdoor running (includes easy / slow jogging >= 90 m/min ≈ 5.4 km/h)
    let isFlatOutdoorRun =
        sportText.contains("running") &&
        sportText.range(of: "(trail|indoor|treadmill|mountain|cross_country|hike|walk)", options: .regularExpression) == nil
    if isFlatOutdoorRun {
        if !hasSufficientActiveZoneCoverage(w, minRatio: 0.65) { return none }
        if w.durationSec < 900 || distanceM < 1500 { return none }
        if !(speedMPerMin >= 90 && speedMPerMin <= 350) { return none }
        if let cadence = w.avgCadence, cadence > 0, cadence < 115 {
            return none
        }
        if !(pctHrr >= 0.55 && pctHrr <= 0.98) { return none }
        if isHillyForVo2(
            distanceM: w.distanceM,
            elevationGainM: w.elevationGainM,
            elevationLossM: w.elevationLossM,
            mode: "running"
        ) {
            return WorkoutVo2Evaluation(estimate: nil, excludedByElevation: true)
        }

        let heatEval: HeatStressEvaluation? = ctx.applyHeatAdjustment == true
            ? evaluateHeatStress(tempC: w.weatherTempC, dewPointC: w.weatherDewPointC, humidityPct: w.weatherHumidityPct.map { Double($0) })
            : nil
        let effectiveSpeed = speedMPerMin * (heatEval?.speedFactor ?? 1)
        let vo2AtPace = runningOxygenCostCoef(speedMPerMin: effectiveSpeed) * effectiveSpeed + 3.5
        let vo2Run = clamp(3.5 + (vo2AtPace - 3.5) / pctHrr, 20.0, 78.0)
        if !vo2Run.isFinite { return none }
        return WorkoutVo2Evaluation(
            estimate: WorkoutVo2Estimate(
                vo2Max: round1(vo2Run),
                method: .runningCalibrated,
                heatAdjusted: heatEval?.adjusted ?? false
            ),
            excludedByElevation: false
        )
    }

    // Mode 2: Flat outdoor brisk walking (Kline et al. 1987 Rockport 1-Mile Walk Test)
    let isFlatOutdoorWalk =
        sportText.contains("walk") &&
        sportText.range(of: "(indoor|treadmill|trail|mountain|hike)", options: .regularExpression) == nil
    if isFlatOutdoorWalk {
        if !hasSufficientActiveZoneCoverage(w, minRatio: 0.35) { return none }
        if w.durationSec < 900 || distanceM < 1600 { return none }
        if !(speedMPerMin >= 83 && speedMPerMin <= 125) { return none }
        if !(pctHrr >= 0.3 && pctHrr <= 0.85) { return none }
        // Kline et al. (1987) is an adult equation requiring actual body weight.
        guard ctx.actualAge >= 18,
              let weightKg = ctx.weightKg,
              weightKg.isFinite,
              weightKg >= 30,
              weightKg <= 250 else {
            return none
        }
        if isHillyForVo2(
            distanceM: w.distanceM,
            elevationGainM: w.elevationGainM,
            elevationLossM: w.elevationLossM,
            mode: "walking"
        ) {
            return WorkoutVo2Evaluation(estimate: nil, excludedByElevation: true)
        }

        let weightLb = weightKg * 2.20462262
        let sexCoef = ctx.sex == "male" ? 1.0 : (ctx.sex == "female" ? 0.0 : 0.5)
        let mileTimeMin = 1609.344 / speedMPerMin
        let vo2Walk =
            132.853 -
            0.0769 * weightLb -
            0.3877 * ctx.actualAge +
            6.315 * sexCoef -
            3.2649 * mileTimeMin -
            0.1565 * Double(avgHr)
        if !vo2Walk.isFinite { return none }
        return WorkoutVo2Evaluation(
            estimate: WorkoutVo2Estimate(
                vo2Max: round1(clamp(vo2Walk, 20.0, 62.0)),
                method: .walkingCalibrated,
                heatAdjusted: nil
            ),
            excludedByElevation: false
        )
    }

    return none
}

/// 估算合格平坦户外训练的单次 VO2 max（`estimateWorkoutVo2Max`）。
func estimateWorkoutVo2Max(
    _ w: WorkoutRecord,
    ctx: WorkoutVo2Context
) -> WorkoutVo2Estimate? {
    evaluateWorkoutVo2Detailed(w, ctx: ctx).estimate
}

/// 仅由真实户外有氧运动估算 VO2 max 与 FRIEND 体能年龄（`calculateCardioFitness`）。
func calculateCardioFitness(_ input: CardioFitnessInput) -> CardioFitnessResult {
    let rawAge = input.age.isFinite ? input.age : 30
    let actualAge = Int(min(100, max(12, jsRound(rawAge))))
    let maxHrUsed = estimateMaxHr(age: Double(actualAge), customMaxHr: input.customMaxHr)
    let rhr = input.restingHrBaseline

    // FRIEND Registry 50th-percentile linear age-sex reference norm
    let intercept: Double
    let slope: Double
    if input.sex == "male" {
        intercept = 54.4
        slope = 0.38
    } else if input.sex == "female" {
        intercept = 45.8
        slope = 0.34
    } else {
        intercept = 50.1
        slope = 0.36
    }

    let normAtAge = max(15, intercept - slope * Double(actualAge))
    let normRange = Vo2NormRange(
        normMid: round1(normAtAge),
        fairMin: round1(normAtAge * 0.82),
        goodMin: round1(normAtAge * 0.95),
        excellentMin: round1(normAtAge * 1.08),
        superiorMin: round1(normAtAge * 1.2)
    )

    if let rhr = rhr {
        if !rhr.isFinite || rhr < 30 || rhr >= maxHrUsed - 20 {
            return CardioFitnessResult(
                vo2Max: nil,
                rating: nil,
                fitnessAge: nil,
                actualAge: actualAge,
                ageDelta: nil,
                method: .insufficient,
                calibratedRunsCount: 0,
                excludedHillyWorkoutsCount: 0,
                heatAdjustedRunsCount: nil,
                maxHrUsed: maxHrUsed,
                restingHrUsed: nil,
                normRange: normRange
            )
        }
    } else {
        return CardioFitnessResult(
            vo2Max: nil,
            rating: nil,
            fitnessAge: nil,
            actualAge: actualAge,
            ageDelta: nil,
            method: .insufficient,
            calibratedRunsCount: 0,
            excludedHillyWorkoutsCount: 0,
            heatAdjustedRunsCount: nil,
            maxHrUsed: maxHrUsed,
            restingHrUsed: nil,
            normRange: normRange
        )
    }

    let restingHrUsed = round1(rhr ?? 0)
    let ctx = WorkoutVo2Context(
        actualAge: Double(actualAge),
        sex: input.sex,
        maxHrUsed: maxHrUsed,
        restingHrUsed: restingHrUsed,
        weightKg: input.weightKg,
        applyHeatAdjustment: input.applyHeatAdjustment == true
    )

    // Evaluate newest-first over deduplicated workouts, collecting up to 10 newest qualifying runs
    // and walks independently.
    let sortedWorkouts = Dedupe.dedupeStoredWorkouts(input.workouts)
    var validRunVo2sNewestFirst: [Double] = []
    var validWalkVo2sNewestFirst: [Double] = []
    var excludedHillyWorkoutsCount = 0
    var heatAdjustedRunsCount = 0

    for row in sortedWorkouts {
        let evalResult = evaluateWorkoutVo2Detailed(row.workout, ctx: ctx)
        if evalResult.excludedByElevation {
            excludedHillyWorkoutsCount += 1
            continue
        }
        guard let est = evalResult.estimate else { continue }
        if est.method == .runningCalibrated {
            if validRunVo2sNewestFirst.count < VO2_EWMA_MAX_SESSIONS {
                validRunVo2sNewestFirst.append(est.vo2Max)
                if est.heatAdjusted == true { heatAdjustedRunsCount += 1 }
            }
        } else if validWalkVo2sNewestFirst.count < VO2_EWMA_MAX_SESSIONS {
            validWalkVo2sNewestFirst.append(est.vo2Max)
        }
    }

    let vo2Max: Double
    let method: CardioFitnessMethod
    let calibratedRunsCount: Int
    if !validRunVo2sNewestFirst.isEmpty {
        vo2Max = round1(aggregateVo2MaxEwma(Array(validRunVo2sNewestFirst.reversed())))
        method = .runningCalibrated
        calibratedRunsCount = validRunVo2sNewestFirst.count
    } else if !validWalkVo2sNewestFirst.isEmpty {
        vo2Max = round1(aggregateVo2MaxEwma(Array(validWalkVo2sNewestFirst.reversed())))
        method = .walkingCalibrated
        calibratedRunsCount = validWalkVo2sNewestFirst.count
    } else {
        return CardioFitnessResult(
            vo2Max: nil,
            rating: nil,
            fitnessAge: nil,
            actualAge: actualAge,
            ageDelta: nil,
            method: .insufficient,
            calibratedRunsCount: 0,
            excludedHillyWorkoutsCount: excludedHillyWorkoutsCount,
            heatAdjustedRunsCount: nil,
            maxHrUsed: maxHrUsed,
            restingHrUsed: restingHrUsed,
            normRange: normRange
        )
    }

    let minFitAge = Double(min(18, actualAge))
    let maxFitAge = Double(max(80, actualAge))
    let fitnessAge = Int(jsRound(clamp((intercept - vo2Max) / slope, minFitAge, maxFitAge)))
    let ageDelta = fitnessAge - actualAge

    // Compare directly against displayed `normRange` boundaries so badge and scale always agree.
    let rating: CardioFitnessRating
    if vo2Max >= normRange.superiorMin {
        rating = .superior
    } else if vo2Max >= normRange.excellentMin {
        rating = .excellent
    } else if vo2Max >= normRange.goodMin {
        rating = .good
    } else if vo2Max >= normRange.fairMin {
        rating = .fair
    } else {
        rating = .poor
    }

    return CardioFitnessResult(
        vo2Max: vo2Max,
        rating: rating,
        fitnessAge: fitnessAge,
        actualAge: actualAge,
        ageDelta: ageDelta,
        method: method,
        calibratedRunsCount: calibratedRunsCount,
        excludedHillyWorkoutsCount: excludedHillyWorkoutsCount,
        heatAdjustedRunsCount: heatAdjustedRunsCount > 0 ? heatAdjustedRunsCount : nil,
        maxHrUsed: maxHrUsed,
        restingHrUsed: restingHrUsed,
        normRange: normRange
    )
}

/// 构建按时间顺序的逐次训练 VO2 max 与有氧效率（`speedMPerMin / avgHr`）趋势序列
/// （`buildCardioFitnessSeries`）。
func buildCardioFitnessSeries(
    _ input: CardioFitnessSeriesInput
) -> [CardioFitnessTrendPoint] {
    let rawAge = input.age.isFinite ? input.age : 30
    let actualAge = Int(min(100, max(12, jsRound(rawAge))))
    let defaultMaxHr = estimateMaxHr(age: Double(actualAge), customMaxHr: input.customMaxHr)

    let chronological = Dedupe.dedupeStoredWorkouts(input.workouts)
        .filter { $0.date <= input.endDate }
        .enumerated()
        .sorted { a, b in
            a.element.workout.startTime != b.element.workout.startTime
                ? a.element.workout.startTime < b.element.workout.startTime
                : a.offset < b.offset
        }
        .map { $0.element }

    var runSessions: [(w: DatedWorkoutRecord, vo2Max: Double, method: CardioFitnessMethod, heatAdjusted: Bool)] = []
    var walkSessions: [(w: DatedWorkoutRecord, vo2Max: Double, method: CardioFitnessMethod, heatAdjusted: Bool)] = []

    for w in chronological {
        guard let rhr = input.resolveRhrForDate(w.date), rhr.isFinite else { continue }
        let maxHrUsed = input.resolveMaxHrForDate?(w.date) ?? defaultMaxHr
        let evalResult = evaluateWorkoutVo2Detailed(w.workout, ctx: WorkoutVo2Context(
            actualAge: Double(actualAge),
            sex: input.sex,
            maxHrUsed: maxHrUsed,
            restingHrUsed: round1(rhr),
            weightKg: input.weightKg,
            applyHeatAdjustment: input.applyHeatAdjustment == true
        ))
        guard let est = evalResult.estimate else { continue }
        if est.method == .runningCalibrated {
            runSessions.append((
                w: w,
                vo2Max: est.vo2Max,
                method: .runningCalibrated,
                heatAdjusted: est.heatAdjusted == true
            ))
        } else {
            walkSessions.append((
                w: w,
                vo2Max: est.vo2Max,
                method: .walkingCalibrated,
                heatAdjusted: false
            ))
        }
    }

    let chosen: [(w: DatedWorkoutRecord, vo2Max: Double, method: CardioFitnessMethod, heatAdjusted: Bool)]
    if input.preferredMethod == .runningCalibrated {
        chosen = runSessions
    } else if input.preferredMethod == .walkingCalibrated {
        chosen = walkSessions
    } else {
        chosen = !runSessions.isEmpty ? runSessions : walkSessions
    }

    if chosen.isEmpty { return [] }

    var ewma = 0.0
    var points: [CardioFitnessTrendPoint] = []
    for i in 0..<chosen.count {
        let item = chosen[i]
        if i == 0 {
            ewma = item.vo2Max
        } else if i == 1 {
            ewma = (chosen[0].vo2Max + item.vo2Max) / 2
        } else {
            let step = clamp(item.vo2Max - ewma, -VO2_EWMA_MAX_STEP, VO2_EWMA_MAX_STEP)
            ewma += VO2_EWMA_ALPHA * step
        }

        let w = item.w.workout
        let date = item.w.date
        if date < input.rangeStart { continue }
        guard let distanceM = w.distanceM,
              distanceM.isFinite,
              distanceM > 0,
              Double(w.durationSec).isFinite,
              w.durationSec > 0,
              let avgHr = w.avgHr,
              avgHr > 0 else {
            continue
        }

        let speedMPerMin = distanceM / (Double(w.durationSec) / 60)
        let avgPaceSecPerKm = jsRoundInt(Double(w.durationSec) / (distanceM / 1000))
        let aerobicEfficiency = round2(speedMPerMin / Double(avgHr))
        if !speedMPerMin.isFinite || !aerobicEfficiency.isFinite { continue }

        let heatEval: HeatStressEvaluation? = w.weatherTempC != nil
            ? evaluateHeatStress(
                tempC: w.weatherTempC,
                dewPointC: w.weatherDewPointC,
                humidityPct: w.weatherHumidityPct.map { Double($0) }
            )
            : nil

        points.append(CardioFitnessTrendPoint(
            date: date,
            startTime: w.startTime,
            distanceM: jsRoundInt(distanceM),
            durationSec: w.durationSec,
            avgHr: avgHr,
            avgPaceSecPerKm: avgPaceSecPerKm,
            speedMPerMin: round1(speedMPerMin),
            aerobicEfficiency: aerobicEfficiency,
            estimatedVo2: item.vo2Max,
            smoothedVo2: round1(ewma),
            method: item.method,
            weatherTempC: w.weatherTempC,
            weatherHumidityPct: w.weatherHumidityPct,
            weatherDewPointC: w.weatherDewPointC,
            heatStressLevel: heatEval?.level,
            heatAdjusted: item.heatAdjusted ? true : nil
        ))
    }

    return points
}
