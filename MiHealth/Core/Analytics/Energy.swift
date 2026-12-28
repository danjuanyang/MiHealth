import Foundation

/// 能量消耗（Energy）统计内核，逐行移植参考 `packages/core/src/analytics/energy.ts`。
///
/// - Mifflin–St Jeor（1990）基础代谢率（BMR）
/// - FRIEND Registry 50th 百分位年龄-性别 VO2 max 参考常模
/// - Keytel（2005）Eq2 心率能量消耗
/// - Flex-HR（Spurr 1988；Ceesay 1989）+ 非运动步数 NEAT 活动热量

/// 能量估算档案（`EnergyProfile`）。
struct EnergyProfile: Equatable {
    var age: Double
    /// `male` / `female` / `other`
    var sex: String
    var heightCm: Double?
    var weightKg: Double?
    var customMaxHr: Double?

    init(
        age: Double,
        sex: String,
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

    /// 从用户档案构造（`UserProfileSettings` → `EnergyProfile`）。
    init(profile: UserProfileSettings) {
        self.init(
            age: Double(profile.age),
            sex: profile.sex,
            heightCm: profile.heightCm.map { Double($0) },
            weightKg: profile.weightKg,
            customMaxHr: profile.customMaxHr.map { Double($0) }
        )
    }
}

/// 心率能量估算结果（`HrEnergyResult`）。
struct HrEnergyResult: Codable, Equatable {
    /// 高于静息代谢的活动热量 + 非运动步数 NEAT（kcal）。
    var activeKcal: Double
    /// 包含在 `activeKcal` 中的非运动步行 NEAT 部分（kcal）。
    var neatKcal: Double?
    /// 高于 Flex-HR 阈值的分钟数。
    var activeMinutes: Double
    /// 用于估算的心率覆盖分钟数。
    var coverageMinutes: Double
    var flexHr: Double
}

/// 时间段（`SleepInterval`）：睡眠区间或非步数运动区间。
struct SleepInterval: Codable, Equatable {
    var startTime: Double
    var endTime: Double
}

/// Mifflin–St Jeor（1990）静息代谢率，kcal/天（`calculateBmrKcal`）。
/// 身高或体重缺失时返回 nil。
func calculateBmrKcal(_ profile: EnergyProfile) -> Double? {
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
    if profile.sex == "male" { return jsRound(base + 5) }
    if profile.sex == "female" { return jsRound(base - 161) }
    return jsRound(base - 78)
}

/// FRIEND Registry 50th 百分位年龄-性别 VO2 max 参考常模（mL/kg/min）（`estimateFriendMedianVo2`）。
func estimateFriendMedianVo2(age: Double, sex: String) -> Double {
    let safeAge = age.isFinite ? min(100, max(12, age)) : 30
    let intercept: Double
    let slope: Double
    if sex == "male" {
        intercept = 54.4
        slope = 0.38
    } else if sex == "female" {
        intercept = 45.8
        slope = 0.34
    } else {
        intercept = 50.1
        slope = 0.36
    }
    return max(15, min(70, intercept - slope * safeAge))
}

/// Keytel et al.（2005）Equation 2：由心率、VO2 max、体重与年龄推算能量消耗（kcal/min）。
/// 缺少校准 VO2 max 时使用年龄-性别匹配的 FRIEND 中位数。
func keytelKcalPerMin(
    hr: Double,
    weightKg: Double,
    age: Double,
    sex: String,
    vo2Max: Double? = nil
) -> Double {
    let effectiveVo2: Double
    if let vo2 = vo2Max, vo2.isFinite, vo2 >= 20, vo2 <= 85 {
        effectiveVo2 = vo2
    } else {
        effectiveVo2 = estimateFriendMedianVo2(age: age, sex: sex)
    }
    let male = -95.7735 + 0.634 * hr + 0.404 * effectiveVo2 + 0.394 * weightKg + 0.271 * age
    let female = -59.3954 + 0.45 * hr + 0.38 * effectiveVo2 + 0.103 * weightKg + 0.274 * age
    let kj: Double
    if sex == "male" {
        kj = male
    } else if sex == "female" {
        kj = female
    } else {
        kj = (male + female) / 2
    }
    return kj / 4.184
}

private let OFF_WRIST_GAP_SEC: Double = 15 * 60
private let MAX_PERIODIC_INTERVAL_SEC: Double = 10 * 60
private let FLEX_HR_RAMP_BPM: Double = 12
private let FLEX_HR_STEPS_PER_MIN_EST: Double = 95
private let NEAT_KCAL_PER_STEP_AT_70KG: Double = 0.032

/// Flex-HR 方法 + 非运动步数 NEAT（`calculateHrEnergy`）。
///
/// - Flex HR = max(95, round(RHR + 30% HRR))，高于 Flex HR 后以 12 bpm 平滑 ramp-in 到 Keytel Eq2 活动消耗。
/// - 低于 Flex HR 的日常步行通过非运动步数 NEAT 计入：
///   `nonExerciseSteps = max(0, dailySteps - steppingActiveMinutes * 95)`。
/// - 离腕缺口（> 15 分钟）按当前心率计 1 分钟；周期性间隔（<= 15 分钟）最多积分 10 分钟（同 strain.ts）。
/// - 已确认睡眠区间不计入活动消耗。
func calculateHrEnergy(
    _ samples: [HeartRateSample],
    profile: EnergyProfile,
    restingHr: Double?,
    calibratedVo2Max: Double? = nil,
    sleepIntervals: [SleepInterval]? = nil,
    dailySteps: Double? = nil,
    nonStepWorkoutIntervals: [SleepInterval]? = nil
) -> HrEnergyResult? {
    guard let weight = profile.weightKg,
          weight.isFinite,
          weight > 0,
          !samples.isEmpty else {
        return nil
    }
    let safeAge = profile.age.isFinite ? min(100, max(12, profile.age)) : 30
    let maxHr = estimateMaxHr(age: safeAge, customMaxHr: profile.customMaxHr)
    let maxValidRhr = min(130, maxHr - 20)
    let rhr: Double
    if let restingHr = restingHr,
       restingHr.isFinite,
       restingHr >= 30,
       restingHr <= maxValidRhr {
        rhr = restingHr
    } else {
        rhr = 60
    }
    let flexHr = max(95, jsRound(rhr + 0.3 * max(40, maxHr - rhr)))

    let fallbackHeight: Double = profile.sex == "female" ? 158 : 170
    let safeHeight: Double
    if let h = profile.heightCm, h.isFinite, h > 0 {
        safeHeight = h
    } else {
        safeHeight = fallbackHeight
    }
    let bmrDay = calculateBmrKcal(EnergyProfile(
        age: safeAge,
        sex: profile.sex,
        heightCm: safeHeight,
        weightKg: weight,
        customMaxHr: profile.customMaxHr
    )) ?? 1500
    let bmrPerMin = bmrDay / 1440

    func isValidSample(_ s: HeartRateSample) -> Bool {
        s.timestamp >= 0 && s.bpm >= 25 && s.bpm <= 240
    }

    var isCleanAndStrictlyIncreasing = true
    for i in 0..<samples.count {
        let s = samples[i]
        if !isValidSample(s) {
            isCleanAndStrictlyIncreasing = false
            break
        }
        if i > 0 && s.timestamp <= samples[i - 1].timestamp {
            isCleanAndStrictlyIncreasing = false
            break
        }
    }
    let sorted: [HeartRateSample]
    if isCleanAndStrictlyIncreasing {
        sorted = samples
    } else {
        var deduped: [Int: HeartRateSample] = [:]
        for s in samples {
            if !isValidSample(s) { continue }
            if let prev = deduped[s.timestamp] {
                if s.bpm > prev.bpm { deduped[s.timestamp] = s }
            } else {
                deduped[s.timestamp] = s
            }
        }
        sorted = deduped.values.sorted { $0.timestamp < $1.timestamp }
    }
    if sorted.isEmpty { return nil }

    func normalizeIntervals(_ ivs: [SleepInterval]?) -> [SleepInterval]? {
        guard let ivs = ivs, !ivs.isEmpty else { return nil }
        let filtered = ivs.filter { w in
            w.startTime.isFinite && w.endTime.isFinite && w.endTime > w.startTime
        }
        if filtered.isEmpty { return nil }
        // Swift sorted isn't stable; tie-break by original index to match JS Array.prototype.sort.
        let indexed = filtered.enumerated().sorted { a, b in
            if a.element.startTime != b.element.startTime {
                return a.element.startTime < b.element.startTime
            }
            return a.offset < b.offset
        }
        return indexed.map { $0.element }
    }

    let normalizedSleep = normalizeIntervals(sleepIntervals)
    let normalizedNonStep = normalizeIntervals(nonStepWorkoutIntervals)
    var sleepIdx = 0
    var nonStepIdx = 0

    var hrActiveKcal: Double = 0
    var activeMinutes: Double = 0
    var steppingActiveMinutes: Double = 0
    var coverageMinutes: Double = 0

    for i in 0..<sorted.count {
        let cur = sorted[i]
        var rawGap: Double = 60
        var isOffWrist = true
        if i + 1 < sorted.count {
            let next = sorted[i + 1]
            rawGap = max(0, Double(next.timestamp - cur.timestamp))
            isOffWrist = rawGap > OFF_WRIST_GAP_SEC
        }
        let dtSec: Double
        if isOffWrist {
            let prevGap: Double
            if i > 0 {
                prevGap = Double(cur.timestamp - sorted[i - 1].timestamp)
            } else {
                prevGap = 60
            }
            dtSec = prevGap > 0 && prevGap < 60 ? prevGap : 60
        } else {
            dtSec = min(MAX_PERIODIC_INTERVAL_SEC, rawGap)
        }
        var effectiveBpm: Double = Double(cur.bpm)
        if !isOffWrist && rawGap > 60 && i + 1 < sorted.count {
            effectiveBpm = (Double(cur.bpm) + Double(sorted[i + 1].bpm)) / 2
        }

        let dtMin = dtSec / 60
        coverageMinutes += dtMin

        var inSleep = false
        if let sleepList = normalizedSleep {
            while sleepIdx < sleepList.count && sleepList[sleepIdx].endTime < Double(cur.timestamp) {
                sleepIdx += 1
            }
            if sleepIdx < sleepList.count &&
                Double(cur.timestamp) >= sleepList[sleepIdx].startTime &&
                Double(cur.timestamp) <= sleepList[sleepIdx].endTime {
                inSleep = true
            }
        }
        if inSleep { continue }

        if effectiveBpm < flexHr { continue }
        let ee = keytelKcalPerMin(
            hr: min(effectiveBpm, maxHr + 5),
            weightKg: weight,
            age: safeAge,
            sex: profile.sex,
            vo2Max: calibratedVo2Max
        )
        // Ramp in smoothly over 12 bpm above Flex HR
        let ramp = min(1, (effectiveBpm - flexHr + 1) / FLEX_HR_RAMP_BPM)
        let active = (ee - bmrPerMin) * ramp
        if active <= 0 { continue }
        hrActiveKcal += active * dtMin
        activeMinutes += dtMin

        var inNonStepWorkout = false
        if let nonStepList = normalizedNonStep {
            while nonStepIdx < nonStepList.count && nonStepList[nonStepIdx].endTime < Double(cur.timestamp) {
                nonStepIdx += 1
            }
            if nonStepIdx < nonStepList.count &&
                Double(cur.timestamp) >= nonStepList[nonStepIdx].startTime &&
                Double(cur.timestamp) <= nonStepList[nonStepIdx].endTime {
                inNonStepWorkout = true
            }
        }
        if !inNonStepWorkout {
            steppingActiveMinutes += dtMin * ramp
        }
    }

    var neatKcal: Double = 0
    if let steps = dailySteps, steps.isFinite, steps > 0 {
        let nonExerciseSteps = max(0, steps - steppingActiveMinutes * FLEX_HR_STEPS_PER_MIN_EST)
        neatKcal = nonExerciseSteps * NEAT_KCAL_PER_STEP_AT_70KG * (weight / 70)
    }

    return HrEnergyResult(
        activeKcal: jsRound(hrActiveKcal + neatKcal),
        neatKcal: jsRound(neatKcal),
        activeMinutes: jsRound(activeMinutes),
        coverageMinutes: jsRound(coverageMinutes),
        flexHr: flexHr
    )
}
