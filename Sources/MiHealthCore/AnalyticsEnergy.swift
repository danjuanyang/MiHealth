import Foundation

/// 与原项目 `packages/core/src/analytics/energy.ts` 逐行对应。

public struct EnergyProfile: Sendable, Equatable, Codable {
    public var age: Double
    public var sex: BiologicalSex
    public var heightCm: Double?
    public var weightKg: Double?
    public var customMaxHr: Double?

    public init(
        age: Double,
        sex: BiologicalSex,
        heightCm: Double? = nil,
        weightKg: Double? = nil,
        customMaxHr: Double? = nil
    ) {
        self.age = age
        self.sex = sex
        self.heightCm = heightCm
        self.weightKg = weightKg
        self.customMaxHr = customMaxHr
    }
}

public struct HrEnergyResult: Sendable, Equatable, Codable {
    /// 高于静息代谢的活动能量，由心率 + 非运动步数 NEAT 估算（kcal）。
    public var activeKcal: Int
    /// activeKcal 中来自非运动步行 NEAT 的部分（kcal）。
    public var neatKcal: Int
    /// 高于 Flex-HR 阈值的分钟数。
    public var activeMinutes: Int
    /// 参与估算的心率覆盖分钟数。
    public var coverageMinutes: Int
    public var flexHr: Int

    public init(activeKcal: Int, neatKcal: Int, activeMinutes: Int, coverageMinutes: Int, flexHr: Int) {
        self.activeKcal = activeKcal
        self.neatKcal = neatKcal
        self.activeMinutes = activeMinutes
        self.coverageMinutes = coverageMinutes
        self.flexHr = flexHr
    }
}

public enum EnergyAnalytics {
    private static let offWristGapSec = 15 * 60
    private static let maxPeriodicIntervalSec = 10 * 60
    private static let flexHrRampBpm = 12.0
    private static let flexHrStepsPerMinEst = 95.0
    private static let neatKcalPerStepAt70Kg = 0.032

    /// Mifflin–St Jeor（1990）静息代谢率，kcal/天。缺身高或体重时返回 nil。
    public static func calculateBmrKcal(_ profile: EnergyProfile) -> Int? {
        guard let heightCm = profile.heightCm,
              let weightKg = profile.weightKg,
              heightCm.isFinite,
              weightKg.isFinite,
              heightCm > 0,
              weightKg > 0 else {
            return nil
        }
        let safeAge = profile.age.isFinite ? min(100, max(12, profile.age)) : 30
        let base = 10 * weightKg + 6.25 * heightCm - 5 * safeAge
        switch profile.sex {
        case .male: return JsMath.roundInt(base + 5)
        case .female: return JsMath.roundInt(base - 161)
        case .other: return JsMath.roundInt(base - 78)
        }
    }

    /// FRIEND Registry 第 50 百分位线性年龄-性别 VO2 max 参考常模（mL/kg/min）。
    ///
    /// 在尚未获得户外 VO2 max 标定时，作为 Keytel（2005）公式 2 内部无缝的、年龄性别匹配的替代值，
    /// 避免公式 1（隐含假设运动人群 VO2 ≈ 54）与公式 2 之间约 50% 的落差，同时保证两性体重系数为正。
    public static func estimateFriendMedianVo2(age: Double, sex: BiologicalSex) -> Double {
        let safeAge = age.isFinite ? min(100, max(12, age)) : 30
        let intercept: Double
        let slope: Double
        switch sex {
        case .male:
            intercept = 54.4; slope = 0.38
        case .female:
            intercept = 45.8; slope = 0.34
        case .other:
            intercept = 50.1; slope = 0.36
        }
        return max(15, min(70, intercept - slope * safeAge))
    }

    /// Keytel 等（2005），J Sports Sci 23(3):289–297 公式 2：由 HR、VO2 max、体重与年龄估算能量消耗，kcal/min。
    /// 始终使用含 VO2max 的公式（R² 更高且两性体重系数严格为正），未标定时代入 FRIEND 中位数。
    public static func keytelKcalPerMin(
        hr: Double,
        weightKg: Double,
        age: Double,
        sex: BiologicalSex,
        vo2Max: Double? = nil
    ) -> Double {
        let effectiveVo2: Double
        if let vo2Max, vo2Max.isFinite, vo2Max >= 20, vo2Max <= 85 {
            effectiveVo2 = vo2Max
        } else {
            effectiveVo2 = estimateFriendMedianVo2(age: age, sex: sex)
        }
        let male = -95.7735 + 0.634 * hr + 0.404 * effectiveVo2 + 0.394 * weightKg + 0.271 * age
        let female = -59.3954 + 0.45 * hr + 0.38 * effectiveVo2 + 0.103 * weightKg + 0.274 * age
        let kj: Double
        switch sex {
        case .male: kj = male
        case .female: kj = female
        case .other: kj = (male + female) / 2
        }
        return kj / 4.184
    }

    /// Flex-HR 方法（Spurr 等 1988；Ceesay 等 1989）+ 非运动步数 NEAT：
    /// - Flex HR = max(95, round(RHR + 30% HRR))，规避久坐/体位/咖啡因造成的心率抬升，
    ///   并以 12 bpm 的平滑爬坡过渡到 Keytel（2005）公式 2 的高于 BMR 的活动消耗；
    /// - 低于 Flex HR 时，低强度日常步行通过非运动步数 NEAT 计入
    ///   （`nonExerciseSteps = max(0, dailySteps - steppingActiveMinutes × 95)`），
    ///   并排除非步行的运动区间（如骑行/游泳/力量），避免骑行把步行 NEAT 全部抵消；
    /// - 离腕间隙（> 15 分钟）按当前心率计 1 分钟；周期间隔（<= 15 分钟）最多积分 10 分钟
    ///   （与 strain.ts 一致），使用中点心率；
    /// - 已确认的睡眠区间不计入活动消耗，避免夜间心率升高在睡眠中被记为运动热量。
    public static func calculateHrEnergy(
        samples: [HeartRateSample],
        profile: EnergyProfile,
        restingHr: Double?,
        calibratedVo2Max: Double? = nil,
        sleepIntervals: [TimeIntervalSpan]? = nil,
        dailySteps: Double? = nil,
        nonStepWorkoutIntervals: [TimeIntervalSpan]? = nil
    ) -> HrEnergyResult? {
        guard let weight = profile.weightKg, weight.isFinite, weight > 0, !samples.isEmpty else {
            return nil
        }
        let safeAge = profile.age.isFinite ? min(100, max(12, profile.age)) : 30
        let maxHr = StrainAnalytics.estimateMaxHr(age: safeAge, customMaxHr: profile.customMaxHr)
        let maxValidRhr = Double(min(130, maxHr - 20))
        let rhr: Double
        if let restingHr, restingHr.isFinite, restingHr >= 30, restingHr <= maxValidRhr {
            rhr = restingHr
        } else {
            rhr = 60
        }
        let flexHr = max(95, JsMath.roundInt(rhr + 0.3 * max(40, Double(maxHr) - rhr)))

        let fallbackHeight: Double = profile.sex == .female ? 158 : 170
        let safeHeight: Double
        if let heightCm = profile.heightCm, heightCm.isFinite, heightCm > 0 {
            safeHeight = heightCm
        } else {
            safeHeight = fallbackHeight
        }
        var bmrProfile = profile
        bmrProfile.age = safeAge
        bmrProfile.heightCm = safeHeight
        let bmrDay = Double(calculateBmrKcal(bmrProfile) ?? 1500)
        let bmrPerMin = bmrDay / 1440.0

        let sorted = cleanAndSortHrSamples(samples)
        if sorted.isEmpty { return nil }

        let normalizedSleep = normalizeTimeIntervalSpans(sleepIntervals)
        let normalizedNonStep = normalizeTimeIntervalSpans(nonStepWorkoutIntervals)
        var sleepIdx = 0
        var nonStepIdx = 0

        var hrActiveKcal = 0.0
        var activeMinutes = 0.0
        var steppingActiveMinutes = 0.0
        var coverageMinutes = 0.0

        for i in 0..<sorted.count {
            let cur = sorted[i]
            let next: HeartRateSample? = i + 1 < sorted.count ? sorted[i + 1] : nil
            let rawGap = next.map { max(0, Double($0.timestamp - cur.timestamp)) } ?? 60
            let isOffWrist = next == nil || rawGap > Double(offWristGapSec)
            let dtSec: Double
            if isOffWrist {
                let prevGap: Double = i > 0 ? Double(cur.timestamp - sorted[i - 1].timestamp) : 60
                dtSec = (prevGap > 0 && prevGap < 60) ? prevGap : 60
            } else {
                dtSec = min(Double(maxPeriodicIntervalSec), rawGap)
            }
            let effectiveBpm: Double
            if !isOffWrist && rawGap > 60, let next {
                effectiveBpm = (Double(cur.bpm) + Double(next.bpm)) / 2
            } else {
                effectiveBpm = Double(cur.bpm)
            }

            let dtMin = dtSec / 60
            coverageMinutes += dtMin

            if let normalizedSleep {
                while sleepIdx < normalizedSleep.count && normalizedSleep[sleepIdx].endTime < cur.timestamp {
                    sleepIdx += 1
                }
                if sleepIdx < normalizedSleep.count,
                   cur.timestamp >= normalizedSleep[sleepIdx].startTime,
                   cur.timestamp <= normalizedSleep[sleepIdx].endTime {
                    continue
                }
            }

            if effectiveBpm < Double(flexHr) { continue }
            let ee = keytelKcalPerMin(
                hr: min(effectiveBpm, Double(maxHr) + 5),
                weightKg: weight,
                age: safeAge,
                sex: profile.sex,
                vo2Max: calibratedVo2Max
            )
            // 在 Flex HR 之上 12 bpm 内平滑爬坡，避免临界读数（压力、体位、咖啡因）直接跳到运动级消耗。
            let ramp = min(1, (effectiveBpm - Double(flexHr) + 1) / flexHrRampBpm)
            let active = (ee - bmrPerMin) * ramp
            if active <= 0 { continue }
            hrActiveKcal += active * dtMin
            activeMinutes += dtMin

            var inNonStepWorkout = false
            if let normalizedNonStep {
                while nonStepIdx < normalizedNonStep.count && normalizedNonStep[nonStepIdx].endTime < cur.timestamp {
                    nonStepIdx += 1
                }
                if nonStepIdx < normalizedNonStep.count,
                   cur.timestamp >= normalizedNonStep[nonStepIdx].startTime,
                   cur.timestamp <= normalizedNonStep[nonStepIdx].endTime {
                    inNonStepWorkout = true
                }
            }
            if !inNonStepWorkout {
                // 步数扣减按与 hrActiveKcal 相同的 Flex-HR 爬坡缩放，
                // 使活动热量在阈值附近保持平滑单调，而不是骤降。
                steppingActiveMinutes += dtMin * ramp
            }
        }

        var neatKcal = 0.0
        if let dailySteps, dailySteps.isFinite, dailySteps > 0 {
            let nonExerciseSteps = max(0, dailySteps - steppingActiveMinutes * flexHrStepsPerMinEst)
            neatKcal = nonExerciseSteps * neatKcalPerStepAt70Kg * (weight / 70)
        }

        return HrEnergyResult(
            activeKcal: JsMath.roundInt(hrActiveKcal + neatKcal),
            neatKcal: JsMath.roundInt(neatKcal),
            activeMinutes: JsMath.roundInt(activeMinutes),
            coverageMinutes: JsMath.roundInt(coverageMinutes),
            flexHr: flexHr
        )
    }
}
