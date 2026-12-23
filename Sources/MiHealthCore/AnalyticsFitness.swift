import Foundation

/// 与原项目 `packages/core/src/analytics/fitness.ts` 逐行对应。
///
/// 仅依据真实的户外有氧运动估算 VO2 max（mL/kg/min）与 FRIEND Registry  fitness age，
/// 不做「仅凭静息心率」的猜测：
///  1. 优先级 1（`running_calibrated`）：最新 10 次合格平地户外跑的 ACSM 跑步标定，
///     按时间顺序做钳制 EWMA；
///  2. 优先级 2（`walking_calibrated`）：没有合格跑时，用最新 10 次合格平地快走的
///     Rockport 1 英里步行标定，按时间顺序做钳制 EWMA；
///  3. `insufficient`：返回 null VO2 max / fitness age，让 UI 提示去户外做有氧，
///     而不是编造一个虚高的静息心率比值分数。

public enum CardioFitnessRating: String, Sendable, Equatable, Codable {
    case superior
    case excellent
    case good
    case fair
    case poor
}

public enum CardioFitnessMethod: String, Sendable, Equatable, Codable {
    case runningCalibrated = "running_calibrated"
    case walkingCalibrated = "walking_calibrated"
    case insufficient
}

public struct Vo2NormRange: Sendable, Equatable, Codable {
    public var normMid: Double
    public var fairMin: Double
    public var goodMin: Double
    public var excellentMin: Double
    public var superiorMin: Double

    public init(
        normMid: Double,
        fairMin: Double,
        goodMin: Double,
        excellentMin: Double,
        superiorMin: Double
    ) {
        self.normMid = normMid
        self.fairMin = fairMin
        self.goodMin = goodMin
        self.excellentMin = excellentMin
        self.superiorMin = superiorMin
    }
}

public struct WorkoutVo2Estimate: Sendable, Equatable, Codable {
    public var vo2Max: Double
    public var method: CardioFitnessMethod
    /// 本次跑步应用了高温高湿热应激补偿时为 true。
    public var heatAdjusted: Bool?

    public init(vo2Max: Double, method: CardioFitnessMethod, heatAdjusted: Bool? = nil) {
        self.vo2Max = vo2Max
        self.method = method
        self.heatAdjusted = heatAdjusted
    }
}

public struct WorkoutVo2Evaluation: Sendable, Equatable, Codable {
    public var estimate: WorkoutVo2Estimate?
    /// 仅当一条本应合格的跑/走满足全部配速、心率、时长门槛、却因坡度被排除时为 true。
    public var excludedByElevation: Bool

    public init(estimate: WorkoutVo2Estimate?, excludedByElevation: Bool) {
        self.estimate = estimate
        self.excludedByElevation = excludedByElevation
    }
}

public struct WorkoutVo2Context: Sendable, Equatable {
    public var actualAge: Double
    public var sex: BiologicalSex
    public var maxHrUsed: Double
    public var restingHrUsed: Double
    public var weightKg: Double?
    /// 为 true 时对高温高湿的平地跑施加保守的温度 + 露点热应激补偿。
    public var applyHeatAdjustment: Bool

    public init(
        actualAge: Double,
        sex: BiologicalSex,
        maxHrUsed: Double,
        restingHrUsed: Double,
        weightKg: Double? = nil,
        applyHeatAdjustment: Bool = false
    ) {
        self.actualAge = actualAge
        self.sex = sex
        self.maxHrUsed = maxHrUsed
        self.restingHrUsed = restingHrUsed
        self.weightKg = weightKg
        self.applyHeatAdjustment = applyHeatAdjustment
    }
}

public struct CardioFitnessResult: Sendable, Equatable, Codable {
    public var vo2Max: Double?
    public var rating: CardioFitnessRating?
    public var fitnessAge: Double?
    public var actualAge: Double
    /// 负值表示估算的 fitness age 比实际年龄更年轻。
    public var ageDelta: Double?
    public var method: CardioFitnessMethod
    /// 用于标定的合格户外训练（跑或快走）次数。
    public var calibratedRunsCount: Int
    /// 因坡度/起伏被排除出 VO2 标定的、原本合格的跑/走次数。
    public var excludedHillyWorkoutsCount: Int
    /// 施加了高温高湿热应激补偿的标定跑次数。
    public var heatAdjustedRunsCount: Int?
    public var maxHrUsed: Double
    public var restingHrUsed: Double?
    public var normRange: Vo2NormRange

    public init(
        vo2Max: Double?,
        rating: CardioFitnessRating?,
        fitnessAge: Double?,
        actualAge: Double,
        ageDelta: Double?,
        method: CardioFitnessMethod,
        calibratedRunsCount: Int,
        excludedHillyWorkoutsCount: Int,
        heatAdjustedRunsCount: Int? = nil,
        maxHrUsed: Double,
        restingHrUsed: Double?,
        normRange: Vo2NormRange
    ) {
        self.vo2Max = vo2Max
        self.rating = rating
        self.fitnessAge = fitnessAge
        self.actualAge = actualAge
        self.ageDelta = ageDelta
        self.method = method
        self.calibratedRunsCount = calibratedRunsCount
        self.excludedHillyWorkoutsCount = excludedHillyWorkoutsCount
        self.heatAdjustedRunsCount = heatAdjustedRunsCount
        self.maxHrUsed = maxHrUsed
        self.restingHrUsed = restingHrUsed
        self.normRange = normRange
    }
}

public struct CardioFitnessInput: Sendable, Equatable {
    public var age: Double
    public var sex: BiologicalSex
    public var customMaxHr: Double?
    public var weightKg: Double?
    public var restingHrBaseline: Double?
    public var workouts: [WorkoutRecord]
    public var applyHeatAdjustment: Bool

    public init(
        age: Double,
        sex: BiologicalSex,
        customMaxHr: Double? = nil,
        weightKg: Double? = nil,
        restingHrBaseline: Double?,
        workouts: [WorkoutRecord],
        applyHeatAdjustment: Bool = false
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

public struct CardioFitnessTrendPoint: Sendable, Equatable, Codable {
    public var date: String
    public var startTime: Int
    public var distanceM: Double
    public var durationSec: Double
    public var avgHr: Double
    /// 平均配速，秒/公里（`durationSec / (distanceM / 1000)`）。
    public var avgPaceSecPerKm: Double
    /// 平均水平速度，米/分钟（`distanceM / (durationSec / 60)`）。
    public var speedMPerMin: Double
    /// 有氧效率（`speedMPerMin / avgHr`，单位 `m/beat`）。越高 = 同心率下跑得越快。
    public var aerobicEfficiency: Double
    /// 单次估算 VO2 max（mL/kg/min），使用该次训练自身的滚动 60 天 RHR 基线。
    public var estimatedVo2: Double
    /// 截至本次训练、按时间顺序钳制 EWMA 平滑后的 VO2 max（mL/kg/min）。
    public var smoothedVo2: Double
    public var method: CardioFitnessMethod
    /// 可选环境温度（°C），来自可选的城市天气查询缓存。
    public var weatherTempC: Double?
    /// 可选相对湿度（%）。
    public var weatherHumidityPct: Double?
    /// 可选露点（°C）。
    public var weatherDewPointC: Double?
    /// 由环境温度与露点推导的热负荷档位。
    public var heatStressLevel: HeatStressLevel?
    /// 本次训练的 VO2 估算应用了高温高湿热应激补偿时为 true。
    public var heatAdjusted: Bool?

    public init(
        date: String,
        startTime: Int,
        distanceM: Double,
        durationSec: Double,
        avgHr: Double,
        avgPaceSecPerKm: Double,
        speedMPerMin: Double,
        aerobicEfficiency: Double,
        estimatedVo2: Double,
        smoothedVo2: Double,
        method: CardioFitnessMethod,
        weatherTempC: Double? = nil,
        weatherHumidityPct: Double? = nil,
        weatherDewPointC: Double? = nil,
        heatStressLevel: HeatStressLevel? = nil,
        heatAdjusted: Bool? = nil
    ) {
        self.date = date
        self.startTime = startTime
        self.distanceM = distanceM
        self.durationSec = durationSec
        self.avgHr = avgHr
        self.avgPaceSecPerKm = avgPaceSecPerKm
        self.speedMPerMin = speedMPerMin
        self.aerobicEfficiency = aerobicEfficiency
        self.estimatedVo2 = estimatedVo2
        self.smoothedVo2 = smoothedVo2
        self.method = method
        self.weatherTempC = weatherTempC
        self.weatherHumidityPct = weatherHumidityPct
        self.weatherDewPointC = weatherDewPointC
        self.heatStressLevel = heatStressLevel
        self.heatAdjusted = heatAdjusted
    }
}

public struct CardioFitnessSeriesInput {
    public var age: Double
    public var sex: BiologicalSex
    public var customMaxHr: Double?
    public var weightKg: Double?
    public var workouts: [StoredWorkoutRow]
    public var resolveRhrForDate: (String) -> Double?
    public var resolveMaxHrForDate: ((String) -> Double)?
    public var rangeStart: String
    public var endDate: String
    public var preferredMethod: CardioFitnessMethod?
    public var applyHeatAdjustment: Bool

    public init(
        age: Double,
        sex: BiologicalSex,
        customMaxHr: Double? = nil,
        weightKg: Double? = nil,
        workouts: [StoredWorkoutRow],
        resolveRhrForDate: @escaping (String) -> Double?,
        resolveMaxHrForDate: ((String) -> Double)? = nil,
        rangeStart: String,
        endDate: String,
        preferredMethod: CardioFitnessMethod? = nil,
        applyHeatAdjustment: Bool = false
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

/// `isHillyForVo2` 只需要距离与累计升降。
public struct HillyCheckInput: Sendable, Equatable {
    public var distanceM: Double?
    public var elevationGainM: Double?
    public var elevationLossM: Double?

    public init(distanceM: Double?, elevationGainM: Double?, elevationLossM: Double?) {
        self.distanceM = distanceM
        self.elevationGainM = elevationGainM
        self.elevationLossM = elevationLossM
    }
}

public enum FitnessAnalytics {
    static let vo2EwmaAlpha: Double = 0.3
    static let vo2EwmaMaxStep: Double = 2.5
    static let vo2EwmaMaxSessions = 10

    /// ACSM 跑步公式（`VO2 = 0.200 * v + 3.5`）正式验证范围是速度 >= 134 m/min
    /// （约 8.0 km/h，7'30"/km）。低于 134 m/min（慢跑 5.4–8.0 km/h）时，
    /// 休闲跑者因垂直振幅与制动更大，每米净耗氧更高（Hall et al. 2004；Loftin et al. 2010）。
    ///
    /// 从 134 m/min 的 +0%（`0.200`）到 90 m/min 的 +10%（`0.220`）施加连续、严格单调的
    /// 线性经济性斜坡，标准/快速跑（>= 134 m/min）不受影响。
    static let slowJogThresholdMPerMin: Double = 134
    static let minRunSpeedMPerMin: Double = 90
    static let maxSlowJogExtraCoef: Double = 0.02

    @inline(__always)
    private static func clamp(_ n: Double, _ lo: Double, _ hi: Double) -> Double {
        jsClamp(n, lo, hi)
    }

    /// 按时间顺序（最旧 -> 最新）用钳制 EWMA 平滑单次 VO2 max 估算
    /// （α = 0.30，单次步长上限 ±2.5 mL/kg/min）。
    /// 前 2 次用其均值锚定，使冷启动方差更稳，同时渐进体能提升比未加权 5 次中位数跟踪更快。
    public static func aggregateVo2MaxEwma(_ chronologicalValues: [Double]) -> Double {
        if chronologicalValues.isEmpty { return 0 }
        if chronologicalValues.count == 1 { return chronologicalValues[0] }
        var ewma = (chronologicalValues[0] + chronologicalValues[1]) / 2
        for i in 2..<chronologicalValues.count {
            let step = clamp(chronologicalValues[i] - ewma, -vo2EwmaMaxStep, vo2EwmaMaxStep)
            ewma += vo2EwmaAlpha * step
        }
        return ewma
    }

    /// 清洗上报的累计爬升/下降（米），过滤传感器毛刺：
    /// 忽略 null/负值、> 10000 m 的值，以及高程变化超过水平距离
    /// （>= 1.5 km 上平均坡度 > 100%）这种物理上不可能的尖峰。
    private static func sanitizeElevationM(_ val: Double?, distanceM: Double) -> Double? {
        guard let val, val.isFinite, val >= 0, val <= 10000 else { return nil }
        if val > distanceM { return nil }
        return val
    }

    /// 判断一次训练的地形是否过于起伏/陡峭，不适合平地 ACSM 跑步或 Rockport 步行 VO2 标定。
    ///
    /// 同时防止误判与回归：
    ///  - 旧数据 / 缺失高程（`gain == null && loss == null`）始终返回 `false`；
    ///  - GPS 高度尖峰（`> distanceM`）被忽略，而不是把平地跑判为不合格；
    ///  - 守卫 1（累计爬升/下降）：容忍平地城市跑 10–25 m/km 的 GPS/桥梁噪声，
    ///    排除 `> 30 m/km 且 >= 50 m`（跑步）或 `> 25 m/km 且 >= 40 m`（步行）的环线/坡道；
    ///  - 守卫 2（单向净坡）：当爬升与下降都可信时，排除持续单向爬坡以及陡下坡
    ///    （`|gain - loss| / distance > 2.0%` 且 >= 50 m 跑步 / >= 40 m 步行），
    ///    否则会低估（上坡）或虚高（下坡）VO2 max。
    public static func isHillyForVo2(_ w: HillyCheckInput, mode: CardioFitnessMethod) -> Bool {
        guard let distanceM = w.distanceM, distanceM.isFinite, distanceM > 0 else { return false }
        let gain = sanitizeElevationM(w.elevationGainM, distanceM: distanceM)
        let loss = sanitizeElevationM(w.elevationLossM, distanceM: distanceM)
        if gain == nil && loss == nil { return false }

        let distKm = distanceM / 1000
        let isRunning = mode == .runningCalibrated
        let maxPerKm: Double = isRunning ? 30 : 25
        let minAbsM: Double = isRunning ? 50 : 40

        if let gain, gain >= minAbsM, gain / distKm > maxPerKm { return true }
        if let loss, loss >= minAbsM, loss / distKm > maxPerKm { return true }

        if let gain, let loss {
            let netDeltaM = abs(gain - loss)
            let netGradePct = (netDeltaM / distanceM) * 100
            if netDeltaM >= minAbsM && netGradePct > 2.0 { return true }
        }

        return false
    }

    /// 防止忘记停表 / 长时间空闲尾巴：
    /// 当手环上报了心率区间时长时，要求有效心率区间至少覆盖记录时长的 `minRatio`
    /// （跑步 65%；快走 35%，因为 30–45% HRR 的快走天然徘徊在 50% HRmax 热身边界附近）。
    private static func hasSufficientActiveZoneCoverage(_ w: WorkoutRecord, minRatio: Double) -> Bool {
        let z = w.zonesSec
        let totalZoneSec = Double(z.warmup + z.fatBurn + z.aerobic + z.anaerobic + z.extreme)
        // 所有桶都是 0 表示手环/数据流没有导出区间时长。
        if totalZoneSec <= 0 { return true }
        return totalZoneSec / Double(w.durationSec) >= minRatio
    }

    public static func runningOxygenCostCoef(_ speedMPerMin: Double) -> Double {
        if speedMPerMin >= slowJogThresholdMPerMin { return 0.2 }
        let clamped = jsMax(minRunSpeedMPerMin, speedMPerMin)
        let ratio = (slowJogThresholdMPerMin - clamped) / (slowJogThresholdMPerMin - minRunSpeedMPerMin)
        return 0.2 + maxSlowJogExtraCoef * ratio
    }

    /// 单次训练的详细 VO2 max 评估：同时返回标定估算值，以及「本应合格却仅因坡度被排除」。
    public static func evaluateWorkoutVo2Detailed(
        _ w: WorkoutRecord,
        _ ctx: WorkoutVo2Context
    ) -> WorkoutVo2Evaluation {
        let none = WorkoutVo2Evaluation(estimate: nil, excludedByElevation: false)
        guard let avgHrRaw = w.avgHr else { return none }
        let avgHr = Double(avgHrRaw)
        let durationSec = Double(w.durationSec)
        guard durationSec > 0 else { return none }
        guard let distanceM = w.distanceM, distanceM.isFinite, distanceM > 0 else { return none }

        if !ctx.restingHrUsed.isFinite
            || ctx.restingHrUsed < 30
            || ctx.restingHrUsed >= ctx.maxHrUsed - 20 {
            return none
        }

        let speedMPerMin = distanceM / (durationSec / 60)
        if !speedMPerMin.isFinite { return none }

        let pctHrr = (avgHr - ctx.restingHrUsed) / (ctx.maxHrUsed - ctx.restingHrUsed)
        if !pctHrr.isFinite { return none }

        let sportText = "\(w.category) \(w.sportKey)".lowercased()

        // 模式 1：平地户外跑（含 >= 90 m/min ≈ 5.4 km/h 的轻松跑 / 慢跑）
        let runExcludes = ["trail", "indoor", "treadmill", "mountain", "cross_country", "hike", "walk"]
        let isFlatOutdoorRun = sportText.contains("running")
            && !runExcludes.contains { sportText.contains($0) }
        if isFlatOutdoorRun {
            if !hasSufficientActiveZoneCoverage(w, minRatio: 0.65) { return none }
            if durationSec < 900 || distanceM < 1500 { return none }
            if !(speedMPerMin >= 90 && speedMPerMin <= 350) { return none }
            if let cadence = w.avgCadence, Double(cadence) > 0, Double(cadence) < 115 {
                return none
            }
            if !(pctHrr >= 0.55 && pctHrr <= 0.98) { return none }
            if isHillyForVo2(
                HillyCheckInput(distanceM: distanceM, elevationGainM: w.elevationGainM, elevationLossM: w.elevationLossM),
                mode: .runningCalibrated
            ) {
                return WorkoutVo2Evaluation(estimate: nil, excludedByElevation: true)
            }

            let heatEval = ctx.applyHeatAdjustment
                ? HeatStress.evaluate(
                    tempC: w.weatherTempC,
                    dewPointC: w.weatherDewPointC,
                    humidityPct: w.weatherHumidityPct.map { Double($0) }
                )
                : nil
            let effectiveSpeed = speedMPerMin * (heatEval?.speedFactor ?? 1)
            let vo2AtPace = runningOxygenCostCoef(effectiveSpeed) * effectiveSpeed + 3.5
            let vo2Run = clamp(3.5 + (vo2AtPace - 3.5) / pctHrr, 20, 78)
            if !vo2Run.isFinite { return none }
            return WorkoutVo2Evaluation(
                estimate: WorkoutVo2Estimate(
                    vo2Max: jsRound1(vo2Run),
                    method: .runningCalibrated,
                    heatAdjusted: heatEval?.adjusted ?? false
                ),
                excludedByElevation: false
            )
        }

        // 模式 2：平地户外快走（Kline et al. 1987 Rockport 1 英里步行测试）
        let walkExcludes = ["indoor", "treadmill", "trail", "mountain", "hike"]
        let isFlatOutdoorWalk = sportText.contains("walk")
            && !walkExcludes.contains { sportText.contains($0) }
        if isFlatOutdoorWalk {
            if !hasSufficientActiveZoneCoverage(w, minRatio: 0.35) { return none }
            if durationSec < 900 || distanceM < 1600 { return none }
            if !(speedMPerMin >= 83 && speedMPerMin <= 125) { return none }
            if !(pctHrr >= 0.3 && pctHrr <= 0.85) { return none }
            // Kline et al. (1987) 是成人公式，需要真实体重（避免编造体重）。
            guard let weightKg = ctx.weightKg,
                  weightKg.isFinite,
                  weightKg >= 30,
                  weightKg <= 250,
                  ctx.actualAge >= 18 else {
                return none
            }
            if isHillyForVo2(
                HillyCheckInput(distanceM: distanceM, elevationGainM: w.elevationGainM, elevationLossM: w.elevationLossM),
                mode: .walkingCalibrated
            ) {
                return WorkoutVo2Evaluation(estimate: nil, excludedByElevation: true)
            }

            let weightLb = weightKg * 2.20462262
            let sexCoef: Double = ctx.sex == .male ? 1 : (ctx.sex == .female ? 0 : 0.5)
            let mileTimeMin = 1609.344 / speedMPerMin
            let vo2Walk =
                132.853
                - 0.0769 * weightLb
                - 0.3877 * ctx.actualAge
                + 6.315 * sexCoef
                - 3.2649 * mileTimeMin
                - 0.1565 * avgHr
            if !vo2Walk.isFinite { return none }
            return WorkoutVo2Evaluation(
                estimate: WorkoutVo2Estimate(
                    vo2Max: jsRound1(clamp(vo2Walk, 20, 62)),
                    method: .walkingCalibrated
                ),
                excludedByElevation: false
            )
        }

        return none
    }

    /// 估算单次合格平地户外训练的 VO2 max（mL/kg/min）；不合格或未通过守卫时返回 nil。
    public static func estimateWorkoutVo2Max(
        _ w: WorkoutRecord,
        _ ctx: WorkoutVo2Context
    ) -> WorkoutVo2Estimate? {
        evaluateWorkoutVo2Detailed(w, ctx).estimate
    }

    /// 估算 VO2 max 与 FRIEND Registry fitness age。
    public static func calculateCardioFitness(_ input: CardioFitnessInput) -> CardioFitnessResult {
        let rawAge = input.age.isFinite ? input.age : 30
        let actualAge = jsClamp(jsRound(rawAge), 12, 100)
        let maxHrUsed = Double(StrainAnalytics.estimateMaxHr(age: actualAge, customMaxHr: input.customMaxHr))
        let rhr = input.restingHrBaseline

        // FRIEND Registry 50 分位线性年龄-性别参考常模
        let intercept: Double
        let slope: Double
        switch input.sex {
        case .male:
            intercept = 54.4
            slope = 0.38
        case .female:
            intercept = 45.8
            slope = 0.34
        case .other:
            intercept = 50.1
            slope = 0.36
        }

        let normAtAge = jsMax(15, intercept - slope * actualAge)
        let normRange = Vo2NormRange(
            normMid: jsRound1(normAtAge),
            fairMin: jsRound1(normAtAge * 0.82),
            goodMin: jsRound1(normAtAge * 0.95),
            excellentMin: jsRound1(normAtAge * 1.08),
            superiorMin: jsRound1(normAtAge * 1.2)
        )

        guard let rhr, rhr.isFinite, rhr >= 30, rhr < maxHrUsed - 20 else {
            return CardioFitnessResult(
                vo2Max: nil,
                rating: nil,
                fitnessAge: nil,
                actualAge: actualAge,
                ageDelta: nil,
                method: .insufficient,
                calibratedRunsCount: 0,
                excludedHillyWorkoutsCount: 0,
                maxHrUsed: maxHrUsed,
                restingHrUsed: nil,
                normRange: normRange
            )
        }

        let restingHrUsed = jsRound1(rhr)
        let ctx = WorkoutVo2Context(
            actualAge: actualAge,
            sex: input.sex,
            maxHrUsed: maxHrUsed,
            restingHrUsed: restingHrUsed,
            weightKg: input.weightKg,
            applyHeatAdjustment: input.applyHeatAdjustment
        )

        // 在去重后的训练上按「最新优先」评估，分别收集最多 10 次最新合格跑与
        // 最多 10 次最新合格快走，同时统计窗口内因坡度被排除的次数。
        // EWMA 平滑前反转为时间顺序（最旧 -> 最新），让近期训练权重最高。
        let sortedWorkouts = dedupeStoredWorkouts(input.workouts)
        var validRunVo2sNewestFirst: [Double] = []
        var validWalkVo2sNewestFirst: [Double] = []
        var excludedHillyWorkoutsCount = 0
        var heatAdjustedRunsCount = 0

        for w in sortedWorkouts {
            let evalResult = evaluateWorkoutVo2Detailed(w, ctx)
            if evalResult.excludedByElevation {
                excludedHillyWorkoutsCount += 1
                continue
            }
            guard let est = evalResult.estimate else { continue }
            if est.method == .runningCalibrated {
                if validRunVo2sNewestFirst.count < vo2EwmaMaxSessions {
                    validRunVo2sNewestFirst.append(est.vo2Max)
                    if est.heatAdjusted == true { heatAdjustedRunsCount += 1 }
                }
            } else if validWalkVo2sNewestFirst.count < vo2EwmaMaxSessions {
                validWalkVo2sNewestFirst.append(est.vo2Max)
            }
        }

        let vo2Max: Double
        let method: CardioFitnessMethod
        let calibratedRunsCount: Int
        if !validRunVo2sNewestFirst.isEmpty {
            vo2Max = jsRound1(aggregateVo2MaxEwma(Array(validRunVo2sNewestFirst.reversed())))
            method = .runningCalibrated
            calibratedRunsCount = validRunVo2sNewestFirst.count
        } else if !validWalkVo2sNewestFirst.isEmpty {
            vo2Max = jsRound1(aggregateVo2MaxEwma(Array(validWalkVo2sNewestFirst.reversed())))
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
                maxHrUsed: maxHrUsed,
                restingHrUsed: restingHrUsed,
                normRange: normRange
            )
        }

        let minFitAge = jsMin(18, actualAge)
        let maxFitAge = jsMax(80, actualAge)
        let fitnessAge = jsRound(clamp((intercept - vo2Max) / slope, minFitAge, maxFitAge))
        let ageDelta = fitnessAge - actualAge

        // 直接与展示用的 `normRange` 边界比较，保证徽章与刻度始终一致。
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

    private struct ChosenSession {
        var row: StoredWorkoutRow
        var vo2Max: Double
        var method: CardioFitnessMethod
        var heatAdjusted: Bool
    }

    /// 由合格平地户外跑（或步行标定时的快走）构建按时间顺序的逐次 VO2 max 与
    /// 有氧效率（`speedMPerMin / avgHr`，m/beat）趋势序列。
    ///
    /// 对截至 `endDate` 的每条去重训练，用该次训练自身的滚动 60 天 RHR 基线评估，
    /// 用与 `aggregateVo2MaxEwma` 完全相同的钳制 EWMA 递推平滑（从 `rangeStart` 之前的
    /// 训练无缝续上种子），返回落在 `[rangeStart, endDate]` 内的点。
    public static func buildCardioFitnessSeries(
        _ input: CardioFitnessSeriesInput
    ) -> [CardioFitnessTrendPoint] {
        let rawAge = input.age.isFinite ? input.age : 30
        let actualAge = jsClamp(jsRound(rawAge), 12, 100)
        let defaultMaxHr = Double(StrainAnalytics.estimateMaxHr(age: actualAge, customMaxHr: input.customMaxHr))

        let chronological = dedupeStoredWorkoutRows(input.workouts)
            .filter { jsStringLessThanOrEqual($0.date, input.endDate) }
            .stableSorted { $0.record.startTime < $1.record.startTime }

        var runSessions: [ChosenSession] = []
        var walkSessions: [ChosenSession] = []

        for row in chronological {
            guard let rhr = input.resolveRhrForDate(row.date), rhr.isFinite else { continue }
            let maxHrUsed = input.resolveMaxHrForDate.map { $0(row.date) } ?? defaultMaxHr
            let evalResult = evaluateWorkoutVo2Detailed(
                row.record,
                WorkoutVo2Context(
                    actualAge: actualAge,
                    sex: input.sex,
                    maxHrUsed: maxHrUsed,
                    restingHrUsed: jsRound1(rhr),
                    weightKg: input.weightKg,
                    applyHeatAdjustment: input.applyHeatAdjustment
                )
            )
            guard let est = evalResult.estimate else { continue }
            if est.method == .runningCalibrated {
                runSessions.append(
                    ChosenSession(row: row, vo2Max: est.vo2Max, method: .runningCalibrated, heatAdjusted: est.heatAdjusted == true)
                )
            } else {
                walkSessions.append(
                    ChosenSession(row: row, vo2Max: est.vo2Max, method: .walkingCalibrated, heatAdjusted: false)
                )
            }
        }

        let chosen: [ChosenSession]
        if input.preferredMethod == .runningCalibrated {
            chosen = runSessions
        } else if input.preferredMethod == .walkingCalibrated {
            chosen = walkSessions
        } else {
            chosen = runSessions.isEmpty ? walkSessions : runSessions
        }

        if chosen.isEmpty { return [] }

        var ewma = 0.0
        var points: [CardioFitnessTrendPoint] = []
        for i in 0..<chosen.count {
            let session = chosen[i]
            let w = session.row.record
            if i == 0 {
                ewma = session.vo2Max
            } else if i == 1 {
                ewma = (chosen[0].vo2Max + session.vo2Max) / 2
            } else {
                let step = clamp(session.vo2Max - ewma, -vo2EwmaMaxStep, vo2EwmaMaxStep)
                ewma += vo2EwmaAlpha * step
            }

            if jsStringLessThan(session.row.date, input.rangeStart) { continue }
            guard let distanceM = w.distanceM, distanceM.isFinite, distanceM > 0 else { continue }
            let durationSec = Double(w.durationSec)
            guard durationSec > 0 else { continue }
            guard let avgHrRaw = w.avgHr, Double(avgHrRaw) > 0 else { continue }
            let avgHr = Double(avgHrRaw)

            let speedMPerMin = distanceM / (durationSec / 60)
            let avgPaceSecPerKm = jsRound(durationSec / (distanceM / 1000))
            let aerobicEfficiency = jsRound2(speedMPerMin / avgHr)
            if !speedMPerMin.isFinite || !aerobicEfficiency.isFinite { continue }

            let heatEval = w.weatherTempC != nil
                ? HeatStress.evaluate(
                    tempC: w.weatherTempC,
                    dewPointC: w.weatherDewPointC,
                    humidityPct: w.weatherHumidityPct.map { Double($0) }
                )
                : nil

            points.append(
                CardioFitnessTrendPoint(
                    date: session.row.date,
                    startTime: w.startTime,
                    distanceM: jsRound(distanceM),
                    durationSec: jsRound(durationSec),
                    avgHr: jsRound(avgHr),
                    avgPaceSecPerKm: avgPaceSecPerKm,
                    speedMPerMin: jsRound1(speedMPerMin),
                    aerobicEfficiency: aerobicEfficiency,
                    estimatedVo2: session.vo2Max,
                    smoothedVo2: jsRound1(ewma),
                    method: session.method,
                    weatherTempC: w.weatherTempC,
                    weatherHumidityPct: w.weatherHumidityPct.map { Double($0) },
                    weatherDewPointC: w.weatherDewPointC,
                    heatStressLevel: heatEval?.level,
                    heatAdjusted: session.heatAdjusted ? true : nil
                )
            )
        }

        return points
    }
}
