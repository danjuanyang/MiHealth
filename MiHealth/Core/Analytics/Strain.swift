import Foundation

/// 心血管负荷（Strain）统计内核，逐行移植参考 `packages/core/src/analytics/strain.ts`。
///
/// 采用 Banister 指数 TRIMP 模型：
///   %HRR = clamp((HR - RHR) / (HRmax - RHR), 0, 1.05)
///   dTRIMP = dt_min * %HRR * 0.64 * exp(k * %HRR)
///
/// 仅对高于静息活动阈值（%HRR > 0.25）的样本积分，并忽略 > 15 分钟缺口避免离腕虚增。

/// 五区间时长（分钟，`HrZonesMinutes`）。
struct HrZonesMinutes: Codable, Equatable {
    var zone1: Double // 50-60% HRR (Karvonen Warm-up / Easy)
    var zone2: Double // 60-70% HRR (Karvonen Aerobic / Fat burn)
    var zone3: Double // 70-80% HRR (Karvonen Tempo)
    var zone4: Double // 80-90% HRR (Karvonen Threshold)
    var zone5: Double // 90%+ HRR (Karvonen Anaerobic / VO2max)
}

/// 负荷结果（`StrainResult`）。
struct StrainResult: Codable, Equatable {
    /// 百分比刻度（0–100）
    var strainPct: Double
    /// 对数负荷指数（0–21）
    var strainIndex: Double
    /// 原始 Banister TRIMP 分数
    var rawTrimp: Double
    var maxHrUsed: Double
    var restingHrUsed: Double
    var peakBpm: Double?
    var avgBpm: Double?
    var sampleCount: Int
    var zones: HrZonesMinutes
}

/// 负荷计算选项（`StrainOptions`）。
struct StrainOptions: Equatable {
    var age: Double
    /// `male` / `female` / `other`
    var sex: String
    var customMaxHr: Double?
    var restingHr: Double?

    init(
        age: Double,
        sex: String,
        customMaxHr: Double? = nil,
        restingHr: Double? = nil
    ) {
        self.age = age
        self.sex = sex
        self.customMaxHr = customMaxHr
        self.restingHr = restingHr
    }
}

/// 运动心率区间（`Partial<WorkoutHrZonesSec>`）：各字段可缺省。
struct PartialHrZonesSec: Equatable {
    var warmup: Double?
    var fatBurn: Double?
    var aerobic: Double?
    var anaerobic: Double?
    var extreme: Double?
}

/// 解析观察最大心率所需的最小运动记录（`MaxHrWorkout`）。
struct MaxHrWorkout: Equatable {
    var date: String?
    var durationSec: Double
    var maxHr: Double?
    var zonesSec: PartialHrZonesSec?

    init(
        date: String? = nil,
        durationSec: Double,
        maxHr: Double?,
        zonesSec: PartialHrZonesSec? = nil
    ) {
        self.date = date
        self.durationSec = durationSec
        self.maxHr = maxHr
        self.zonesSec = zonesSec
    }
}

/// 观察最大心率的搜索窗口（天，终点为被评估日期且含当日）。
let OBSERVED_MAX_HR_WINDOW_DAYS = 60

extension MaxHrWorkout {
    /// 从存储的运动行构造观察最大心率输入（`StoredWorkoutRow` → `MaxHrWorkout`）。
    init(stored row: StoredWorkoutRow) {
        let z = row.workout.zonesSec
        self.init(
            date: row.date,
            durationSec: Double(row.workout.durationSec),
            maxHr: row.workout.maxHr.map { Double($0) },
            zonesSec: PartialHrZonesSec(
                warmup: Double(z.warmup),
                fatBurn: Double(z.fatBurn),
                aerobic: Double(z.aerobic),
                anaerobic: Double(z.anaerobic),
                extreme: Double(z.extreme)
            )
        )
    }
}
/// 短于此长度的运动会忽略，避免带传感器尖峰的短时运动计入。
let OBSERVED_MAX_HR_MIN_WORKOUT_SEC: Double = 10 * 60
/// 若运动带有心率区间时长（`zonesSec`），要求高区（`anaerobic + extreme`）至少累计此秒数。
let OBSERVED_MAX_HR_MIN_HIGH_ZONE_SEC: Double = 60
/// 观察最大心率相对年龄估计最多可上调的 bpm。
let OBSERVED_MAX_HR_MAX_RISE_BPM: Double = 25
/// 观察最大心率的硬上限（bpm）。
let OBSERVED_MAX_HR_CEILING_BPM: Double = 220

/// Tanaka 公式（2001）：HRmax = 208 - 0.7 * age。
func estimateMaxHr(age: Double, customMaxHr: Double? = nil) -> Double {
    if let custom = customMaxHr,
       custom.isFinite,
       custom >= 120,
       custom <= 230 {
        return jsRound(custom)
    }
    let safeAge = age.isFinite ? age : 30
    return jsRound(208 - 0.7 * min(100, max(12, safeAge)))
}

private func isUsableCustomMaxHr(_ customMaxHr: Double?) -> Bool {
    guard let custom = customMaxHr else { return false }
    return custom.isFinite && custom >= 120 && custom <= 230
}

private func nonNegFinite(_ value: Double?) -> Double {
    guard let v = value else { return 0 }
    return v.isFinite && v > 0 ? v : 0
}

private func hasSustainedHighIntensityIfZonesPresent(_ zonesSec: PartialHrZonesSec?) -> Bool {
    guard let zonesSec = zonesSec else { return true }
    let totalSec =
        nonNegFinite(zonesSec.warmup) +
        nonNegFinite(zonesSec.fatBurn) +
        nonNegFinite(zonesSec.aerobic) +
        nonNegFinite(zonesSec.anaerobic) +
        nonNegFinite(zonesSec.extreme)
    // Treat missing/unpopulated all-zero zone payloads as absent rather than rejecting.
    if totalSec < OBSERVED_MAX_HR_MIN_HIGH_ZONE_SEC { return true }
    let highZoneSec = nonNegFinite(zonesSec.anaerobic) + nonNegFinite(zonesSec.extreme)
    return highZoneSec >= OBSERVED_MAX_HR_MIN_HIGH_ZONE_SEC
}

/// 解析负荷、区间、压力、能量与 VO2 max 使用的最大心率（`resolveEffectiveMaxHr`）。
///
/// 优先级：
///   1. 合法用户自定义 `customMaxHr`（120–230 bpm）优先；
///   2. 否则取已记录运动中的观察最大心率（当高于年龄公式时）：取时长 ≥ 10 分钟的运动中
///      第二高的 `maxHr`，防止一次光学尖峰单独决定；
///   3. 否则 Tanaka 年龄公式。
///
/// 观察值仅当高于 Tanaka 时使用，且上限为 `Tanaka + 25` 与 `220`。
func resolveEffectiveMaxHr(
    age: Double,
    customMaxHr: Double?,
    workouts: [MaxHrWorkout]
) -> Double {
    if let custom = customMaxHr, isUsableCustomMaxHr(custom) {
        return jsRound(custom)
    }
    let tanaka = estimateMaxHr(age: age)

    var peaks: [Double] = []
    for w in workouts {
        if let maxHr = w.maxHr,
           w.durationSec.isFinite,
           w.durationSec >= OBSERVED_MAX_HR_MIN_WORKOUT_SEC,
           maxHr.isFinite,
           maxHr > 0,
           maxHr <= 240,
           hasSustainedHighIntensityIfZonesPresent(w.zonesSec) {
            peaks.append(maxHr)
        }
    }
    if peaks.count < 2 { return tanaka }
    peaks.sort { $0 > $1 }
    let secondHighest = peaks[1]
    if secondHighest <= tanaka { return tanaka }
    return jsRound(min(secondHighest, tanaka + OBSERVED_MAX_HR_MAX_RISE_BPM, OBSERVED_MAX_HR_CEILING_BPM))
}

/// `resolveEffectiveMaxHr` 的单日版本（`resolveEffectiveMaxHrForDate`）：仅统计
/// `date` 之前 60 天到 `date` 当天（含）的运动，之后日期的运动不计入。
func resolveEffectiveMaxHrForDate(
    age: Double,
    customMaxHr: Double?,
    workouts: [MaxHrWorkout],
    date: String
) -> Double {
    let windowStart = TimeUtil.shiftIsoDate(date, -OBSERVED_MAX_HR_WINDOW_DAYS)
    return resolveEffectiveMaxHr(
        age: age,
        customMaxHr: customMaxHr,
        workouts: workouts.filter { w in
            guard let d = w.date else { return false }
            return d >= windowStart && d <= date
        }
    )
}

/// 便捷重载：直接接受存储运动行（任务 12 的 DailyOverview/Trends 使用）。
func resolveEffectiveMaxHrForDate(
    age: Double,
    customMaxHr: Double?,
    workouts: [StoredWorkoutRow],
    date: String
) -> Double {
    resolveEffectiveMaxHrForDate(
        age: age,
        customMaxHr: customMaxHr,
        workouts: workouts.map { MaxHrWorkout(stored: $0) },
        date: date
    )
}

/// 计算每日心血管负荷（`calculateDailyStrain`）。
func calculateDailyStrain(
    _ samples: [HeartRateSample],
    options: StrainOptions
) -> StrainResult {
    let maxHr = estimateMaxHr(age: options.age, customMaxHr: options.customMaxHr)
    let maxValidRhr = min(130, maxHr - 20)
    let restingHr: Double
    if let rhr = options.restingHr,
       rhr.isFinite,
       rhr >= 30,
       rhr <= maxValidRhr {
        restingHr = rhr
    } else {
        restingHr = 60
    }
    let hrrSpan = max(40, maxHr - restingHr)

    // Banister (1991) sex-specific TRIMP coefficients:
    // male: 0.64 * exp(1.92 * %HRR), female: 0.86 * exp(1.67 * %HRR), neutral midpoint: 0.75 * exp(1.80 * %HRR)
    let a: Double
    let k: Double
    if options.sex == "male" {
        a = 0.64
        k = 1.92
    } else if options.sex == "female" {
        a = 0.86
        k = 1.67
    } else {
        a = 0.75
        k = 1.8
    }

    var zones = HrZonesMinutes(zone1: 0, zone2: 0, zone3: 0, zone4: 0, zone5: 0)

    let emptyResult = StrainResult(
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

    if samples.isEmpty { return emptyResult }

    func isValidSample(_ s: HeartRateSample) -> Bool {
        s.timestamp >= 0 && s.bpm >= 25 && s.bpm <= 240
    }

    // Fast-path pre-sorted, valid, strictly increasing DB rows without allocating a Map or sorting.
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
        // Deduplicate identical timestamps (keeping highest BPM per second) before integrating.
        var dedupedByTs: [Int: HeartRateSample] = [:]
        for s in samples {
            if !isValidSample(s) { continue }
            if let prev = dedupedByTs[s.timestamp] {
                if s.bpm > prev.bpm { dedupedByTs[s.timestamp] = s }
            } else {
                dedupedByTs[s.timestamp] = s
            }
        }
        sorted = dedupedByTs.values.sorted { $0.timestamp < $1.timestamp }
    }

    if sorted.isEmpty { return emptyResult }

    var totalTrimp: Double = 0
    var peakBpm = 0
    var weightedBpmSum: Double = 0
    var totalWeightMin: Double = 0

    func inferBoundaryMin(_ i: Int) -> Double {
        if i + 1 < sorted.count {
            let next = sorted[i + 1]
            let nextGap = next.timestamp - sorted[i].timestamp
            if nextGap > 0 && nextGap < 60 { return Double(nextGap) / 60 }
        }
        return 1
    }

    for i in 0..<sorted.count {
        let s = sorted[i]
        if s.bpm > peakBpm { peakBpm = s.bpm }

        var dtMin: Double = i == 0 ? inferBoundaryMin(i) : 1
        var effectiveBpm: Double = Double(s.bpm)
        if i > 0 {
            let gapSec = s.timestamp - sorted[i - 1].timestamp
            if gapSec <= 0 { continue }
            if gapSec > 900 {
                // Off-wrist gap (> 15 min): credit only a single slice (inferred for 1s bursts, else 1 min)
                dtMin = inferBoundaryMin(i)
            } else {
                dtMin = min(10, Double(gapSec) / 60)
                // For multi-minute periodic gaps, use midpoint HR so isolated spikes don't inflate the whole interval
                if gapSec > 60 {
                    effectiveBpm = Double(sorted[i - 1].bpm + s.bpm) / 2
                }
            }
        }

        weightedBpmSum += effectiveBpm * dtMin
        totalWeightMin += dtMin

        let hrr = max(0, min(1.05, (effectiveBpm - restingHr) / hrrSpan))
        // Karvonen %HRR five-zone model (Swain & Leutholtz 1997; ACSM)
        if hrr >= 0.9 {
            zones.zone5 += dtMin
        } else if hrr >= 0.8 {
            zones.zone4 += dtMin
        } else if hrr >= 0.7 {
            zones.zone3 += dtMin
        } else if hrr >= 0.6 {
            zones.zone2 += dtMin
        } else if hrr >= 0.5 {
            zones.zone1 += dtMin
        }

        if hrr > 0.25 {
            // Smooth quadratic ramp from light daily movement (0.25 HRR, weight 0.12)
            // up to full Banister aerobic load (0.50 HRR, weight 1.0) to avoid step discontinuities.
            let rampT = min(1, (hrr - 0.25) / 0.25)
            let weight = 0.12 + 0.88 * rampT * rampT
            totalTrimp += dtMin * weight * hrr * a * exp(k * hrr)
        }
    }

    // Logarithmic compression calibrated to physiological daily TRIMP ranges.
    let strainPctRaw: Double =
        totalTrimp <= 0
        ? 0
        : min(100, (log(1 + totalTrimp / 14) / log(1 + 240.0 / 14)) * 100)
    let strainPct = jsRound(strainPctRaw)
    let strainIndex = jsRound((strainPctRaw / 100) * 21 * 10) / 10

    return StrainResult(
        strainPct: strainPct,
        strainIndex: strainIndex,
        rawTrimp: jsRound(totalTrimp * 10) / 10,
        maxHrUsed: maxHr,
        restingHrUsed: restingHr,
        peakBpm: Double(peakBpm),
        avgBpm: totalWeightMin > 0 ? jsRound(weightedBpmSum / totalWeightMin) : nil,
        sampleCount: sorted.count,
        zones: HrZonesMinutes(
            zone1: jsRound(zones.zone1),
            zone2: jsRound(zones.zone2),
            zone3: jsRound(zones.zone3),
            zone4: jsRound(zones.zone4),
            zone5: jsRound(zones.zone5)
        )
    )
}
