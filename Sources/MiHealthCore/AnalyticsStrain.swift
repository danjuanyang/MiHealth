import Foundation

/// 与原项目 `packages/core/src/analytics/strain.ts` 逐行对应。

public struct HrZonesMinutes: Sendable, Equatable, Codable {
    public var zone1: Int
    public var zone2: Int
    public var zone3: Int
    public var zone4: Int
    public var zone5: Int

    public static let zero = HrZonesMinutes(zone1: 0, zone2: 0, zone3: 0, zone4: 0, zone5: 0)

    public init(zone1: Int, zone2: Int, zone3: Int, zone4: Int, zone5: Int) {
        self.zone1 = zone1
        self.zone2 = zone2
        self.zone3 = zone3
        self.zone4 = zone4
        self.zone5 = zone5
    }
}

public struct StrainResult: Sendable, Equatable, Codable {
    /// 百分比刻度（0–100）。
    public var strainPct: Int
    /// 对数应变指数（0–21）。
    public var strainIndex: Double
    /// 原始 Banister TRIMP 分值。
    public var rawTrimp: Double
    public var maxHrUsed: Int
    public var restingHrUsed: Double
    public var peakBpm: Int?
    public var avgBpm: Int?
    public var sampleCount: Int
    public var zones: HrZonesMinutes

    public init(
        strainPct: Int,
        strainIndex: Double,
        rawTrimp: Double,
        maxHrUsed: Int,
        restingHrUsed: Double,
        peakBpm: Int?,
        avgBpm: Int?,
        sampleCount: Int,
        zones: HrZonesMinutes
    ) {
        self.strainPct = strainPct
        self.strainIndex = strainIndex
        self.rawTrimp = rawTrimp
        self.maxHrUsed = maxHrUsed
        self.restingHrUsed = restingHrUsed
        self.peakBpm = peakBpm
        self.avgBpm = avgBpm
        self.sampleCount = sampleCount
        self.zones = zones
    }
}

public struct StrainOptions: Sendable, Equatable, Codable {
    public var age: Double
    public var sex: BiologicalSex
    public var customMaxHr: Double?
    public var restingHr: Double?

    public init(age: Double, sex: BiologicalSex, customMaxHr: Double? = nil, restingHr: Double? = nil) {
        self.age = age
        self.sex = sex
        self.customMaxHr = customMaxHr
        self.restingHr = restingHr
    }
}

/// 解析观测最大心率所需的最小运动字段。
public struct MaxHrWorkout: Sendable, Equatable, Codable {
    public var date: String
    public var durationSec: Double
    public var maxHr: Double?
    public var zonesSec: PartialWorkoutHrZonesSec?

    public init(
        date: String = "",
        durationSec: Double,
        maxHr: Double? = nil,
        zonesSec: PartialWorkoutHrZonesSec? = nil
    ) {
        self.date = date
        self.durationSec = durationSec
        self.maxHr = maxHr
        self.zonesSec = zonesSec
    }
}

/// 对应原项目 `Partial<WorkoutHrZonesSec>`：各区时长都可能缺失。
public struct PartialWorkoutHrZonesSec: Sendable, Equatable, Codable {
    public var warmup: Double?
    public var fatBurn: Double?
    public var aerobic: Double?
    public var anaerobic: Double?
    public var extreme: Double?

    public init(
        warmup: Double? = nil,
        fatBurn: Double? = nil,
        aerobic: Double? = nil,
        anaerobic: Double? = nil,
        extreme: Double? = nil
    ) {
        self.warmup = warmup
        self.fatBurn = fatBurn
        self.aerobic = aerobic
        self.anaerobic = anaerobic
        self.extreme = extreme
    }

    public init(_ zones: WorkoutHrZonesSec) {
        warmup = Double(zones.warmup)
        fatBurn = Double(zones.fatBurn)
        aerobic = Double(zones.aerobic)
        anaerobic = Double(zones.anaerobic)
        extreme = Double(zones.extreme)
    }
}

public enum StrainAnalytics {
    /// 检索观测最大心率的运动天数窗口（含被评估日）。
    public static let observedMaxHrWindowDays = 60
    /// 短于该时长的运动被忽略，避免传感器尖峰计入。
    public static let observedMaxHrMinWorkoutSec = 10 * 60
    /// 运动上报了心率区间时长时，要求高区（anaerobic + extreme）至少达到该秒数，
    /// 避免轻松跑或力量训练中 1–5 秒的光学 PPG 尖峰被当作持续接近极量。
    public static let observedMaxHrMinHighZoneSec = 60
    /// 观测最大心率最多只能把年龄公式结果抬高这么多 bpm。
    public static let observedMaxHrMaxRiseBpm = 25
    /// 观测最大心率的硬上限（bpm）。
    public static let observedMaxHrCeilingBpm = 220

    /// Tanaka 公式（2001）：HRmax = 208 - 0.7 × age。
    public static func estimateMaxHr(age: Double, customMaxHr: Double? = nil) -> Int {
        if let customMaxHr, customMaxHr.isFinite, customMaxHr >= 120, customMaxHr <= 230 {
            return JsMath.roundInt(customMaxHr)
        }
        let safeAge = age.isFinite ? age : 30
        return JsMath.roundInt(208 - 0.7 * min(100, max(12, safeAge)))
    }

    private static func isUsableCustomMaxHr(_ customMaxHr: Double?) -> Bool {
        guard let customMaxHr else { return false }
        return customMaxHr.isFinite && customMaxHr >= 120 && customMaxHr <= 230
    }

    private static func nonNegFinite(_ value: Double?) -> Double {
        guard let value, value.isFinite, value > 0 else { return 0 }
        return value
    }

    private static func hasSustainedHighIntensityIfZonesPresent(
        _ zonesSec: PartialWorkoutHrZonesSec?
    ) -> Bool {
        guard let zonesSec else { return true }
        let totalSec =
            nonNegFinite(zonesSec.warmup) +
            nonNegFinite(zonesSec.fatBurn) +
            nonNegFinite(zonesSec.aerobic) +
            nonNegFinite(zonesSec.anaerobic) +
            nonNegFinite(zonesSec.extreme)
        // 全零或未填充的区间载荷视为缺失而非拒绝。
        if totalSec < Double(observedMaxHrMinHighZoneSec) { return true }
        let highZoneSec = nonNegFinite(zonesSec.anaerobic) + nonNegFinite(zonesSec.extreme)
        return highZoneSec >= Double(observedMaxHrMinHighZoneSec)
    }

    /// 解析 strain、zones、stress、energy 与 VO2 max 共用的最大心率（bpm）。
    ///
    /// 优先级：
    /// 1. 合法的用户自定义 `customMaxHr`（120–230 bpm）始终生效；
    /// 2. 否则取已记录运动的观测最大值——采用「第二高」的 `maxHr`，且只统计时长达到
    ///    `observedMaxHrMinWorkoutSec` 的运动，避免单次光学尖峰独自决定结果；
    /// 3. 否则使用 Tanaka（2001）年龄公式 `208 - 0.7 × age`。
    ///
    /// 观测值只在高于 Tanaka 时采用（运动峰值偏低通常意味着用户从未接近极量，而不是极量更低），
    /// 并受 `Tanaka + observedMaxHrMaxRiseBpm` 与 `observedMaxHrCeilingBpm` 双重封顶。
    ///
    /// `workouts` 必须已按被评估日期的窗口裁剪（见 `resolveEffectiveMaxHrForDate`），本函数不看日期。
    public static func resolveEffectiveMaxHr(
        age: Double,
        customMaxHr: Double?,
        workouts: [MaxHrWorkout]
    ) -> Int {
        if isUsableCustomMaxHr(customMaxHr), let customMaxHr {
            return JsMath.roundInt(customMaxHr)
        }
        let tanaka = estimateMaxHr(age: age)

        var peaks: [Double] = []
        for w in workouts {
            guard w.durationSec.isFinite,
                  w.durationSec >= Double(observedMaxHrMinWorkoutSec),
                  let maxHr = w.maxHr,
                  maxHr.isFinite,
                  maxHr > 0,
                  maxHr <= 240,
                  hasSustainedHighIntensityIfZonesPresent(w.zonesSec) else { continue }
            peaks.append(maxHr)
        }
        if peaks.count < 2 { return tanaka }
        peaks.sort { $0 > $1 }
        let secondHighest = peaks[1]
        if secondHighest <= Double(tanaka) { return tanaka }
        return JsMath.roundInt(
            min(secondHighest, Double(tanaka + observedMaxHrMaxRiseBpm), Double(observedMaxHrCeilingBpm))
        )
    }

    /// 单个日历日的 `resolveEffectiveMaxHr`：只统计 `date` 之前 60 天（含 `date` 当天）的运动。
    /// 之后的运动永不计入，避免历史日期被后续训练改写。
    public static func resolveEffectiveMaxHrForDate(
        age: Double,
        customMaxHr: Double?,
        workouts: [MaxHrWorkout],
        date: String
    ) -> Int {
        let windowStart = TimeSupport.shiftIsoDate(date, deltaDays: -observedMaxHrWindowDays)
        return resolveEffectiveMaxHr(
            age: age,
            customMaxHr: customMaxHr,
            workouts: workouts.filter { $0.date >= windowStart && $0.date <= date }
        )
    }

    /// 使用 Banister 指数 TRIMP 模型计算每日心血管应变：
    /// `%HRR = clamp((HR - RHR) / (HRmax - RHR), 0, 1.05)`，
    /// `dTRIMP = dt_min × %HRR × a × exp(k × %HRR)`。
    ///
    /// 只积分静息活动阈值以上（%HRR > 0.25）的样本，并忽略超过 15 分钟的间隙，避免离腕时虚高。
    public static func calculateDailyStrain(
        samples: [HeartRateSample],
        options: StrainOptions
    ) -> StrainResult {
        let maxHr = estimateMaxHr(age: options.age, customMaxHr: options.customMaxHr)
        let maxValidRhr = Double(min(130, maxHr - 20))
        let restingHr: Double
        if let raw = options.restingHr,
           raw.isFinite, raw >= 30, raw <= maxValidRhr {
            restingHr = raw
        } else {
            restingHr = 60
        }
        let hrrSpan = max(40, Double(maxHr) - restingHr)

        // Banister（1991）性别特异 TRIMP 系数：
        // male: 0.64 × exp(1.92 × %HRR)，female: 0.86 × exp(1.67 × %HRR)，中性取中点 0.75 × exp(1.80 × %HRR)
        let a: Double
        let k: Double
        switch options.sex {
        case .male:
            a = 0.64; k = 1.92
        case .female:
            a = 0.86; k = 1.67
        case .other:
            a = 0.75; k = 1.8
        }

        let zones = HrZonesMinutes.zero
        var zone1Min = 0.0
        var zone2Min = 0.0
        var zone3Min = 0.0
        var zone4Min = 0.0
        var zone5Min = 0.0

        if samples.isEmpty {
            return StrainResult(
                strainPct: 0,
                strainIndex: 0,
                rawTrimp: 0,
                maxHrUsed: maxHr,
                restingHrUsed: restingHr,
                peakBpm: nil,
                avgBpm: nil,
                sampleCount: 0,
                zones: zones
            )
        }

        let sorted = cleanAndSortHrSamples(samples)

        if sorted.isEmpty {
            return StrainResult(
                strainPct: 0,
                strainIndex: 0,
                rawTrimp: 0,
                maxHrUsed: maxHr,
                restingHrUsed: restingHr,
                peakBpm: nil,
                avgBpm: nil,
                sampleCount: 0,
                zones: zones
            )
        }

        var totalTrimp = 0.0
        var peakBpm = 0
        var weightedBpmSum = 0.0
        var totalWeightMin = 0.0

        for i in 0..<sorted.count {
            let s = sorted[i]
            if s.bpm > peakBpm { peakBpm = s.bpm }

            func inferBoundaryMin() -> Double {
                if i + 1 < sorted.count {
                    let nextGap = Double(sorted[i + 1].timestamp - s.timestamp)
                    if nextGap > 0 && nextGap < 60 { return nextGap / 60 }
                }
                return 1
            }

            var dtMin: Double = i == 0 ? inferBoundaryMin() : 1
            var effectiveBpm = Double(s.bpm)
            if i > 0 {
                let gapSec = Double(s.timestamp - sorted[i - 1].timestamp)
                if gapSec <= 0 { continue }
                if gapSec > 900 {
                    // 离腕间隙（> 15 分钟）：只计入一个切片（1 秒突发按推断值，否则 1 分钟）
                    dtMin = inferBoundaryMin()
                } else {
                    dtMin = min(10, gapSec / 60)
                    // 多分钟周期间隙使用中点心率，避免孤立尖峰抬高整个区间
                    if gapSec > 60 {
                        effectiveBpm = (Double(sorted[i - 1].bpm) + Double(s.bpm)) / 2
                    }
                }
            }

            weightedBpmSum += effectiveBpm * dtMin
            totalWeightMin += dtMin

            let hrr = max(0, min(1.05, (effectiveBpm - restingHr) / hrrSpan))
            // Karvonen %HRR 五区模型（Swain & Leutholtz 1997；ACSM）：
            // 以个人心率储备而非原始 %HRmax 锚定强度，避免低静息心率用户被高估。
            if hrr >= 0.9 { zone5Min += dtMin }
            else if hrr >= 0.8 { zone4Min += dtMin }
            else if hrr >= 0.7 { zone3Min += dtMin }
            else if hrr >= 0.6 { zone2Min += dtMin }
            else if hrr >= 0.5 { zone1Min += dtMin }

            if hrr > 0.25 {
                // 从轻微日常活动（0.25 HRR，权重 0.12）到完整 Banister 有氧负荷（0.50 HRR，权重 1.0）
                // 的平滑二次爬坡，避免阶跃不连续。
                let rampT = min(1, (hrr - 0.25) / 0.25)
                let weight = 0.12 + 0.88 * rampT * rampT
                totalTrimp += dtMin * weight * hrr * a * exp(k * hrr)
            }
        }

        // 按生理日常 TRIMP 范围标定的对数压缩：
        // 安静办公日（约 5–10 TRIMP）→ 10–18%（2–4），45–60 分钟跑（约 60–120 TRIMP）→ 56–75%（12–16）
        let strainPctRaw: Double
        if totalTrimp <= 0 {
            strainPctRaw = 0
        } else {
            strainPctRaw = min(100, (log(1 + totalTrimp / 14) / log(1 + 240.0 / 14.0)) * 100)
        }
        let strainPct = JsMath.roundInt(strainPctRaw)
        let strainIndex = JsMath.round1((strainPctRaw / 100) * 21)

        return StrainResult(
            strainPct: strainPct,
            strainIndex: strainIndex,
            rawTrimp: JsMath.round1(totalTrimp),
            maxHrUsed: maxHr,
            restingHrUsed: restingHr,
            peakBpm: peakBpm,
            avgBpm: totalWeightMin > 0 ? JsMath.roundInt(weightedBpmSum / totalWeightMin) : nil,
            sampleCount: sorted.count,
            zones: HrZonesMinutes(
                zone1: JsMath.roundInt(zone1Min),
                zone2: JsMath.roundInt(zone2Min),
                zone3: JsMath.roundInt(zone3Min),
                zone4: JsMath.roundInt(zone4Min),
                zone5: JsMath.roundInt(zone5Min)
            )
        )
    }
}
