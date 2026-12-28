import Foundation

/// 压力（Stress）统计内核，逐行移植参考 `packages/core/src/analytics/stress.ts`。
///
/// - `deriveAutonomicStressSamples`：由连续心率 + 个人静息心率基线 + 心率储备 + 小时步数
///   抬升补偿 + 睡眠/运动/未记录运动排除，推导非运动日间自主神经压力（1–100）。
/// - `calculateDailyStress`：时间加权分区占比、平均/峰值、压力-恢复平衡分。
/// - `downsampleStress`：压力时间线降采样（保留峰值与日间形态）。
/// - `resolveDailyStress`：按用户偏好（autonomic / device）解析当日压力与序列。
/// - `calculateStressHrvCorrelation`：高压力日 vs 平静日的次日晨间 HRV 对比。

/// 压力等级（`StressLevel`）。
enum StressLevel: String, Equatable, Codable {
    case relaxed
    case normal
    case moderate
    case high
}

/// 压力平衡状态（`StressBalanceStatus`）。
enum StressBalanceStatus: String, Equatable, Codable {
    case restorative
    case balanced
    case strained
}

/// 压力信号来源（`StressSource`）。
enum StressSource: String, Equatable, Codable {
    case autonomic
    case device
    case none
}

/// 压力分区百分比（`StressZonesPct`）。
struct StressZonesPct: Equatable, Codable {
    /// 1–29：放松/恢复状态。
    var relaxed: Int
    /// 30–59：正常/轻度日常负荷。
    var normal: Int
    /// 60–79：中度心理/生理压力。
    var moderate: Int
    /// 80–100：高压力。
    var high: Int
}

/// 压力分区时长（分钟，`StressZonesMin`）。
struct StressZonesMin: Equatable, Codable {
    var relaxed: Int
    var normal: Int
    var moderate: Int
    var high: Int
}

/// 压力分析结果（`StressAnalysisResult`）。
struct StressAnalysisResult: Equatable {
    var avg: Int?
    var max: Int?
    var min: Int?
    var latest: Int?
    var level: StressLevel?
    var sampleCount: Int
    /// 中度+高压力总分钟数（≥60）。
    var highStressMin: Int
    /// 放松状态（<30）总分钟数。
    var relaxedMin: Int
    var zonesPct: StressZonesPct
    var zonesMin: StressZonesMin
    /// 0–100 自主神经平静/平衡指数（越高越平静）。
    var balanceScore: Int?
    var balanceStatus: StressBalanceStatus?
    /// 产生该摘要的信号引擎（`autonomic` / `device` / `none`）。
    var source: StressSource?

    init(
        avg: Int?,
        max: Int?,
        min: Int?,
        latest: Int?,
        level: StressLevel?,
        sampleCount: Int,
        highStressMin: Int,
        relaxedMin: Int,
        zonesPct: StressZonesPct,
        zonesMin: StressZonesMin,
        balanceScore: Int?,
        balanceStatus: StressBalanceStatus?,
        source: StressSource? = nil
    ) {
        self.avg = avg
        self.max = max
        self.min = min
        self.latest = latest
        self.level = level
        self.sampleCount = sampleCount
        self.highStressMin = highStressMin
        self.relaxedMin = relaxedMin
        self.zonesPct = zonesPct
        self.zonesMin = zonesMin
        self.balanceScore = balanceScore
        self.balanceStatus = balanceStatus
        self.source = source
    }
}

/// 压力-HRV 相关性结果（`StressHrvCorrelation`）。
struct StressHrvCorrelation: Equatable, Codable {
    var pairedDays: Int
    var highStressDays: Int
    var calmDays: Int
    /// 区分高压力日与平静日的阈值（1–100）。
    var thresholdStress: Int
    /// 高压力日次日晨间 HRV 均值（ms）。
    var highStressNextHrvAvg: Double
    /// 平静日次日晨间 HRV 均值（ms）。
    var calmNextHrvAvg: Double
    /// 带符号百分比差：`(highStressNextHrv - calmNextHrv) / calmNextHrv * 100`。
    var hrvDiffPct: Double
}

/// 自主神经压力输入（`AutonomicStressInput`）。
struct AutonomicStressInput: Equatable {
    var hrSamples: [HeartRateSample]
    /// 个人静息心率锚点（优先 60 天基线均值，回退当日 RHR）。
    var baselineRhrBpm: Double?
    var age: Double
    var customMaxHr: Double?
    /// 睡眠区间（最好为完整睡眠包络），从日间压力中排除。
    var sleepIntervals: [SleepInterval]?
    /// 记录的运动（昨日与今日，用于跨午夜 EPOC 缓冲）。
    var workouts: [StressWorkoutSpan]?
    /// 本地小时步数汇总（`ts` 为本地小时起点 epoch 秒）。
    var hourlySteps: [HourlyStep]?

    init(
        hrSamples: [HeartRateSample],
        baselineRhrBpm: Double?,
        age: Double,
        customMaxHr: Double? = nil,
        sleepIntervals: [SleepInterval]? = nil,
        workouts: [StressWorkoutSpan]? = nil,
        hourlySteps: [HourlyStep]? = nil
    ) {
        self.hrSamples = hrSamples
        self.baselineRhrBpm = baselineRhrBpm
        self.age = age
        self.customMaxHr = customMaxHr
        self.sleepIntervals = sleepIntervals
        self.workouts = workouts
        self.hourlySteps = hourlySteps
    }
}

/// 运动区间（`{ startTime, endTime }`，用于压力排除）。
struct StressWorkoutSpan: Equatable {
    var startTime: Double
    var endTime: Double

    init(startTime: Double, endTime: Double) {
        self.startTime = startTime
        self.endTime = endTime
    }
}

/// 自主神经压力推导结果（`DerivedAutonomicStressResult`）。
struct DerivedAutonomicStressResult: Equatable {
    var samples: [StressSample]
    var binMinutes: Int
}

/// 每日压力计算选项（`CalculateDailyStressOptions`）。
struct CalculateDailyStressOptions: Equatable {
    var source: StressSource?
    /// 固定分箱宽度（分钟，用于 autonomic 15/30/60 分钟分箱使时长总计精确）。
    var nominalStepMin: Double?

    init(source: StressSource? = nil, nominalStepMin: Double? = nil) {
        self.source = source
        self.nominalStepMin = nominalStepMin
    }
}

/// 每日压力解析输入（`ResolveDailyStressInput`）。
struct ResolveDailyStressInput: Equatable {
    var preference: StressSource?
    var deviceSamples: [StressSample]
    /// 用于原生设备压力过滤的分段睡眠区间。
    var sleepIntervals: [SleepInterval]?
    /// 用于自主神经 HR 排除的完整睡眠包络（防止凌晨醒来阶段泄漏）。
    var sleepEnvelopes: [SleepInterval]?
    var hrSamples: [HeartRateSample]
    var baselineRhrBpm: Double?
    var age: Double
    var customMaxHr: Double?
    var workouts: [StressWorkoutSpan]?
    var hourlySteps: [HourlyStep]?
    var maxSeriesPoints: Int?

    init(
        preference: StressSource? = nil,
        deviceSamples: [StressSample],
        sleepIntervals: [SleepInterval]? = nil,
        sleepEnvelopes: [SleepInterval]? = nil,
        hrSamples: [HeartRateSample],
        baselineRhrBpm: Double?,
        age: Double,
        customMaxHr: Double? = nil,
        workouts: [StressWorkoutSpan]? = nil,
        hourlySteps: [HourlyStep]? = nil,
        maxSeriesPoints: Int? = nil
    ) {
        self.preference = preference
        self.deviceSamples = deviceSamples
        self.sleepIntervals = sleepIntervals
        self.sleepEnvelopes = sleepEnvelopes
        self.hrSamples = hrSamples
        self.baselineRhrBpm = baselineRhrBpm
        self.age = age
        self.customMaxHr = customMaxHr
        self.workouts = workouts
        self.hourlySteps = hourlySteps
        self.maxSeriesPoints = maxSeriesPoints
    }
}

/// 压力时间线点（`{ ts, value }`）。
struct StressSeriesPoint: Equatable, Codable {
    var ts: Int
    var value: Int
}

/// 日期-压力-次日 HRV 条目（`calculateStressHrvCorrelation` 输入）。
struct StressHrvDay: Equatable {
    var date: String
    var stressAvg: Double?
    var hrvMs: Double?

    init(date: String, stressAvg: Double?, hrvMs: Double?) {
        self.date = date
        self.stressAvg = stressAvg
        self.hrvMs = hrvMs
    }
}

private let MAX_CONTIGUOUS_GAP_MIN: Double = 30
private let MAX_SAMPLE_CREDIT_MIN: Double = 15
private let DEFAULT_SAMPLE_MIN: Double = 5

private let WORKOUT_PRE_BUFFER_SEC: Double = 120
private let WORKOUT_EPOC_BUFFER_SEC: Double = 45 * 60
private let UNLOGGED_EXERCISE_STEPS_PER_HR: Double = 3000
private let UNLOGGED_AEROBIC_HRR_FRAC: Double = 0.5
private let UNLOGGED_VIGOROUS_HRR_FRAC: Double = 0.6
private let UNLOGGED_VIGOROUS_COOLDOWN_SEC: Double = 15 * 60

/// 压力等级分类（`classifyStressLevel`）。
func classifyStressLevel(_ score: Double) -> StressLevel {
    if score < 30 { return .relaxed }
    if score < 60 { return .normal }
    if score < 80 { return .moderate }
    return .high
}

/// 合并重叠睡眠区间；返回按 startTime 升序的并集（保持首次出现顺序的平局裁决）。
private func mergeStressIntervals(_ intervals: [SleepInterval]) -> [SleepInterval] {
    let indexed = intervals.enumerated()
        .filter { $0.element.startTime.isFinite && $0.element.endTime.isFinite && $0.element.endTime > $0.element.startTime }
        .sorted { a, b in
            a.element.startTime != b.element.startTime
                ? a.element.startTime < b.element.startTime
                : a.offset < b.offset
        }
        .map { $0.element }
    if indexed.count <= 1 { return indexed }
    var merged: [SleepInterval] = [indexed[0]]
    for i in 1..<indexed.count {
        let cur = indexed[i]
        let last = merged.count - 1
        if cur.startTime <= merged[last].endTime {
            if cur.endTime > merged[last].endTime {
                merged[last].endTime = cur.endTime
            }
        } else {
            merged.append(cur)
        }
    }
    return merged
}

private func isInsideAnyStressInterval(_ ts: Double, _ mergedIntervals: [SleepInterval]) -> Bool {
    var lo = 0
    var hi = mergedIntervals.count - 1
    while lo <= hi {
        let mid = (lo + hi) >> 1
        let iv = mergedIntervals[mid]
        if ts < iv.startTime {
            hi = mid - 1
        } else if ts > iv.endTime {
            lo = mid + 1
        } else {
            return true
        }
    }
    return false
}

private func medianPositive(_ values: [Double]) -> Double? {
    if values.isEmpty { return nil }
    let sorted = values.sorted()
    let mid = sorted.count / 2
    return sorted.count % 2 == 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2
}

private func percentileSorted(_ sorted: [Double], _ q: Double) -> Double {
    if sorted.isEmpty { return 0 }
    if sorted.count == 1 { return sorted[0] }
    let pos = max(0.0, min(1.0, q)) * Double(sorted.count - 1)
    let lo = Int(floor(pos))
    let hi = min(sorted.count - 1, Int(ceil(pos)))
    if lo == hi { return sorted[lo] }
    return sorted[lo] + (sorted[hi] - sorted[lo]) * (pos - Double(lo))
}

private func lookupHourlySteps(_ sortedHourly: [HourlyStep], _ ts: Int) -> Int {
    if sortedHourly.isEmpty { return 0 }
    // Find rightmost bucket with h.ts <= ts; valid when ts < h.ts + 3600 (supports half-hour TZs).
    var lo = 0
    var hi = sortedHourly.count - 1
    var idx = -1
    while lo <= hi {
        let mid = (lo + hi) >> 1
        if sortedHourly[mid].ts <= ts {
            idx = mid
            lo = mid + 1
        } else {
            hi = mid - 1
        }
    }
    if idx >= 0 && ts < sortedHourly[idx].ts + 3600 {
        return sortedHourly[idx].steps
    }
    return 0
}

/// 由连续心率推导非运动日间自主神经压力样本（1–100，`deriveAutonomicStressSamples`）。
func deriveAutonomicStressSamples(
    _ input: AutonomicStressInput
) -> DerivedAutonomicStressResult {
    let baseRhr = input.baselineRhrBpm
    guard let baseRhr = baseRhr,
          baseRhr.isFinite,
          baseRhr >= 30,
          baseRhr <= 120 else {
        return DerivedAutonomicStressResult(samples: [], binMinutes: 15)
    }
    let maxHr = estimateMaxHr(age: input.age, customMaxHr: input.customMaxHr)
    let hrr = maxHr - baseRhr
    if !hrr.isFinite || hrr < 40 {
        return DerivedAutonomicStressResult(samples: [], binMinutes: 15)
    }

    let validHr = input.hrSamples.enumerated()
        .filter { $0.element.timestamp > 0 && $0.element.bpm >= 30 && $0.element.bpm <= 230 }
        .sorted { a, b in
            a.element.timestamp != b.element.timestamp
                ? a.element.timestamp < b.element.timestamp
                : a.offset < b.offset
        }
        .map { $0.element }

    if validHr.count < 3 {
        return DerivedAutonomicStressResult(samples: [], binMinutes: 15)
    }

    var rawExclusions: [SleepInterval] = input.sleepIntervals ?? []
    for w in input.workouts ?? [] {
        if w.startTime.isFinite && w.endTime.isFinite && w.endTime > w.startTime {
            rawExclusions.append(
                SleepInterval(
                    startTime: w.startTime - WORKOUT_PRE_BUFFER_SEC,
                    endTime: w.endTime + WORKOUT_EPOC_BUFFER_SEC
                )
            )
        }
    }
    let mergedExclusions = mergeStressIntervals(rawExclusions)

    let awakeHr: [HeartRateSample] = mergedExclusions.isEmpty
        ? validHr
        : validHr.filter { !isInsideAnyStressInterval(Double($0.timestamp), mergedExclusions) }

    if awakeHr.count < 3 {
        return DerivedAutonomicStressResult(samples: [], binMinutes: 15)
    }

    // Adapt bin width & minimum sample density to the wearable's HR sampling cadence.
    var gapsMin: [Double] = []
    for i in 1..<awakeHr.count {
        let dtMin = Double(awakeHr[i].timestamp - awakeHr[i - 1].timestamp) / 60
        if dtMin > 0 && dtMin <= 60 { gapsMin.append(dtMin) }
    }
    let cadenceMin = medianPositive(gapsMin) ?? 1
    let binMin = cadenceMin <= 3 ? 15 : (cadenceMin <= 12 ? 30 : 60)
    let minSamples = binMin == 15 ? 3 : 2
    let binSec = binMin * 60

    let sortedHourlySteps = (input.hourlySteps ?? []).enumerated()
        .filter { $0.element.ts > 0 && $0.element.steps >= 0 }
        .sorted { a, b in
            a.element.ts != b.element.ts ? a.element.ts < b.element.ts : a.offset < b.offset
        }
        .map { $0.element }

    // Preserve JS Map insertion order of bins (first-seen binStart) so iteration matches reference.
    var binOrder: [Int] = []
    var bins: [Int: [Int]] = [:]
    for s in awakeHr {
        let binStart = (s.timestamp / binSec) * binSec
        if bins[binStart] == nil { binOrder.append(binStart) }
        bins[binStart, default: []].append(s.bpm)
    }
    let sortedBinKeys = binOrder.sorted()

    let calmRef = baseRhr + 0.08 * hrr
    let aerobicThreshold = baseRhr + UNLOGGED_AEROBIC_HRR_FRAC * hrr
    let vigorousThreshold = baseRhr + UNLOGGED_VIGOROUS_HRR_FRAC * hrr

    var rawPoints: [(binStart: Int, ts: Int, score: Double)] = []
    var unloggedCooldownUntil = -Double.infinity

    for binStart in sortedBinKeys {
        let bpms = bins[binStart] ?? []
        if bpms.count < minSamples { continue }

        let sortedBpms = bpms.sorted().map { Double($0) }
        let maxBpm = sortedBpms[sortedBpms.count - 1]
        let medBpm = percentileSorted(sortedBpms, 0.5)
        let binMidTs = binStart + (binSec / 2)
        let stepsHr = Double(lookupHourlySteps(sortedHourlySteps, binMidTs))

        // Filter unlogged vigorous walking/running or sustained Zone 2+ aerobic exertion
        let isUnloggedExercise =
            stepsHr >= UNLOGGED_EXERCISE_STEPS_PER_HR ||
            (maxBpm >= aerobicThreshold && (stepsHr >= 1000 || medBpm >= aerobicThreshold))
        if isUnloggedExercise {
            if maxBpm >= vigorousThreshold {
                unloggedCooldownUntil = max(
                    unloggedCooldownUntil,
                    Double(binStart + binSec) + UNLOGGED_VIGOROUS_COOLDOWN_SEC
                )
            }
            continue
        }
        if Double(binStart) < unloggedCooldownUntil { continue }

        let floorHr = percentileSorted(sortedBpms, 0.25)
        let walkLiftBpm = stepsHr > 250 ? min(12.0, ((stepsHr - 250) / 1000) * 4.5) : 0
        let adjFloorHr = floorHr - walkLiftBpm
        let rawScore = 20 + ((adjFloorHr - calmRef) / hrr) * 300
        let clampedScore = max(1.0, min(100.0, rawScore))

        rawPoints.append((binStart: binStart, ts: binMidTs, score: clampedScore))
    }

    if rawPoints.count < 2 {
        return DerivedAutonomicStressResult(samples: [], binMinutes: binMin)
    }

    // Light 3-point triangular smoothing [0.2, 0.6, 0.2] strictly across contiguous bins.
    let maxNeighborGapSec = binSec * 2
    let smoothed: [StressSample] = rawPoints.enumerated().map { pair -> StressSample in
        let idx = pair.offset
        let pt = pair.element
        var wSum = 0.6
        var valSum = pt.score * 0.6
        if idx > 0 && pt.binStart - rawPoints[idx - 1].binStart <= maxNeighborGapSec {
            wSum += 0.2
            valSum += rawPoints[idx - 1].score * 0.2
        }
        if idx < rawPoints.count - 1 && rawPoints[idx + 1].binStart - pt.binStart <= maxNeighborGapSec {
            wSum += 0.2
            valSum += rawPoints[idx + 1].score * 0.2
        }
        return StressSample(
            timestamp: pt.ts,
            value: clamp(jsRoundInt(valSum / wSum), 1, 100),
            source: "autonomic_hr",
            tzOffsetMin: nil
        )
    }

    return DerivedAutonomicStressResult(samples: smoothed, binMinutes: binMin)
}

private func filterActiveStressSamples(
    _ samples: [StressSample],
    sleepIntervals: [SleepInterval] = []
) -> [StressSample] {
    let valid = samples.enumerated()
        .filter { $0.element.timestamp > 0 && $0.element.value >= 1 && $0.element.value <= 100 }
        .sorted { a, b in
            a.element.timestamp != b.element.timestamp
                ? a.element.timestamp < b.element.timestamp
                : a.offset < b.offset
        }
        .map { $0.element }

    if valid.isEmpty { return [] }

    let mergedSleep = mergeStressIntervals(sleepIntervals)
    let awakeOnly: [StressSample] = mergedSleep.isEmpty
        ? valid
        : valid.filter { !isInsideAnyStressInterval(Double($0.timestamp), mergedSleep) }

    return !awakeOnly.isEmpty ? awakeOnly : valid
}

/// 将日间压力样本（1–100）汇总为时间加权分区分布、平均/峰值与压力-恢复平衡分
/// （`calculateDailyStress`）。有清醒读数时排除已确认睡眠区间。
func calculateDailyStress(
    _ samples: [StressSample],
    sleepIntervals: [SleepInterval] = [],
    options: CalculateDailyStressOptions = CalculateDailyStressOptions()
) -> StressAnalysisResult {
    let active = filterActiveStressSamples(samples, sleepIntervals: sleepIntervals)

    let emptyZonesPct = StressZonesPct(relaxed: 0, normal: 0, moderate: 0, high: 0)
    let emptyZonesMin = StressZonesMin(relaxed: 0, normal: 0, moderate: 0, high: 0)
    if active.isEmpty {
        return StressAnalysisResult(
            avg: nil,
            max: nil,
            min: nil,
            latest: nil,
            level: nil,
            sampleCount: 0,
            highStressMin: 0,
            relaxedMin: 0,
            zonesPct: emptyZonesPct,
            zonesMin: emptyZonesMin,
            balanceScore: nil,
            balanceStatus: nil,
            source: StressSource.none
        )
    }

    let nominalStepMin: Double? = {
        guard let v = options.nominalStepMin, v.isFinite, v > 0 else { return nil }
        return v
    }()

    let maxCreditMin = nominalStepMin ?? MAX_SAMPLE_CREDIT_MIN
    let maxContiguousGapMin: Double =
        nominalStepMin != nil ? max(MAX_CONTIGUOUS_GAP_MIN, (nominalStepMin ?? 0) * 2) : MAX_CONTIGUOUS_GAP_MIN

    // Estimate typical sampling cadence (usually 5 min on Mi Band) for isolated/trailing samples.
    let typicalStepMin: Double
    if let nominal = nominalStepMin {
        typicalStepMin = nominal
    } else {
        var contiguousGaps: [Double] = []
        for i in 0..<(active.count - 1) {
            let gapMin = Double(active[i + 1].timestamp - active[i].timestamp) / 60
            if gapMin > 0 && gapMin <= maxContiguousGapMin {
                contiguousGaps.append(min(maxCreditMin, gapMin))
            }
        }
        typicalStepMin = max(1, min(10, medianPositive(contiguousGaps) ?? DEFAULT_SAMPLE_MIN))
    }

    var weightedSum = 0.0
    var totalMin = 0.0
    var minVal = Double.infinity
    var maxVal = -Double.infinity
    var rawZonesMin = (relaxed: 0.0, normal: 0.0, moderate: 0.0, high: 0.0)

    for i in 0..<active.count {
        let cur = active[i]
        let v = Double(cur.value)
        if v < minVal { minVal = v }
        if v > maxVal { maxVal = v }

        var durMin = typicalStepMin
        if nominalStepMin == nil && i < active.count - 1 {
            let gapMin = Double(active[i + 1].timestamp - cur.timestamp) / 60
            if gapMin > 0 && gapMin <= maxContiguousGapMin {
                durMin = max(1, min(maxCreditMin, gapMin))
            }
        }

        weightedSum += v * durMin
        totalMin += durMin
        switch classifyStressLevel(v) {
        case .relaxed: rawZonesMin.relaxed += durMin
        case .normal: rawZonesMin.normal += durMin
        case .moderate: rawZonesMin.moderate += durMin
        case .high: rawZonesMin.high += durMin
        }
    }

    let avg = totalMin > 0 ? jsRoundInt(weightedSum / totalMin) : jsRoundInt(Double(active[0].value))
    let zonesMin = StressZonesMin(
        relaxed: jsRoundInt(rawZonesMin.relaxed),
        normal: jsRoundInt(rawZonesMin.normal),
        moderate: jsRoundInt(rawZonesMin.moderate),
        high: jsRoundInt(rawZonesMin.high)
    )

    // Largest-remainder rounding so percentages sum cleanly to 100%.
    let exacts: [Double] = [
        totalMin > 0 ? (rawZonesMin.relaxed / totalMin) * 100 : 0,
        totalMin > 0 ? (rawZonesMin.normal / totalMin) * 100 : 0,
        totalMin > 0 ? (rawZonesMin.moderate / totalMin) * 100 : 0,
        totalMin > 0 ? (rawZonesMin.high / totalMin) * 100 : 0,
    ]
    var floored: [(val: Int, rem: Double)] = exacts.map { e in
        let f = floor(e)
        return (val: Int(f), rem: e - f)
    }
    var remainder = 100 - floored.reduce(0) { $0 + $1.val }
    // JS Array.prototype.sort 稳定：按 rem 降序，平局保留原键顺序。
    let byRem = floored.enumerated().sorted { a, b in
        a.element.rem != b.element.rem ? a.element.rem > b.element.rem : a.offset < b.offset
    }.map { $0.offset }
    var k = 0
    while k < byRem.count && remainder > 0 {
        floored[byRem[k]].val += 1
        remainder -= 1
        k += 1
    }
    let zonesPct = StressZonesPct(
        relaxed: floored[0].val,
        normal: floored[1].val,
        moderate: floored[2].val,
        high: floored[3].val
    )

    let highStressPenalty = min(20.0, Double(zonesPct.high) * 0.5 + Double(zonesPct.moderate) * 0.2)
    let balanceScore = clamp(jsRoundInt(100 - Double(avg) * 0.85 - highStressPenalty), 0, 100)
    let balanceStatus: StressBalanceStatus =
        balanceScore >= 67 ? .restorative : (balanceScore >= 40 ? .balanced : .strained)

    return StressAnalysisResult(
        avg: avg,
        max: jsRoundInt(maxVal),
        min: jsRoundInt(minVal),
        latest: jsRoundInt(Double(active[active.count - 1].value)),
        level: classifyStressLevel(Double(avg)),
        sampleCount: active.count,
        highStressMin: zonesMin.moderate + zonesMin.high,
        relaxedMin: zonesMin.relaxed,
        zonesPct: zonesPct,
        zonesMin: zonesMin,
        balanceScore: balanceScore,
        balanceStatus: balanceStatus,
        source: options.source ?? .device
    )
}

/// 压力时间线降采样（`downsampleStress`），保留峰值与日间形态。
func downsampleStress(
    samples: [StressSample],
    maxPoints: Int = 180,
    sleepIntervals: [SleepInterval] = []
) -> [StressSeriesPoint] {
    let active = filterActiveStressSamples(samples, sleepIntervals: sleepIntervals)
    if active.count <= maxPoints {
        return active.map { StressSeriesPoint(ts: $0.timestamp, value: $0.value) }
    }
    let bucketSize = Int(ceil(Double(active.count) / Double(maxPoints)))
    var out: [StressSeriesPoint] = []
    var i = 0
    while i < active.count {
        let slice = Array(active[i..<min(i + bucketSize, active.count)])
        let avgVal = jsRoundInt(Double(slice.reduce(0) { $0 + $1.value }) / Double(slice.count))
        out.append(StressSeriesPoint(ts: slice[slice.count / 2].timestamp, value: avgVal))
        i += bucketSize
    }
    return out
}

/// 每日压力解析结果（`resolveDailyStress` 返回对象 `{ stress, series }`）。
struct DailyStressResolution: Equatable {
    var stress: StressAnalysisResult
    var series: [StressSeriesPoint]
}

/// 按用户选择的压力来源解析当日压力摘要与图表时间线（`resolveDailyStress`）。
func resolveDailyStress(
    input: ResolveDailyStressInput
) -> DailyStressResolution {
    let preference = input.preference ?? .autonomic
    let maxPoints = input.maxSeriesPoints ?? 180

    if preference == .autonomic {
        let derived = deriveAutonomicStressSamples(AutonomicStressInput(
            hrSamples: input.hrSamples,
            baselineRhrBpm: input.baselineRhrBpm,
            age: input.age,
            customMaxHr: input.customMaxHr,
            sleepIntervals: input.sleepEnvelopes ?? input.sleepIntervals ?? [],
            workouts: input.workouts ?? [],
            hourlySteps: input.hourlySteps ?? []
        ))
        if derived.samples.count >= 2 {
            return DailyStressResolution(
                stress: calculateDailyStress(
                    derived.samples,
                    sleepIntervals: [],
                    options: CalculateDailyStressOptions(
                        source: .autonomic,
                        nominalStepMin: Double(derived.binMinutes)
                    )
                ),
                series: downsampleStress(samples: derived.samples, maxPoints: maxPoints, sleepIntervals: [])
            )
        }
    }

    let deviceSleep = input.sleepIntervals ?? []
    return DailyStressResolution(
        stress: calculateDailyStress(
            input.deviceSamples,
            sleepIntervals: deviceSleep,
            options: CalculateDailyStressOptions(source: .device)
        ),
        series: downsampleStress(samples: input.deviceSamples, maxPoints: maxPoints, sleepIntervals: deviceSleep)
    )
}

/// 对比次日晨间 HRV（高压力日 vs 平静日，`calculateStressHrvCorrelation`）。
func calculateStressHrvCorrelation(_ days: [StressHrvDay]) -> StressHrvCorrelation? {
    var hrvByDate: [String: Double] = [:]
    for d in days {
        if let hrv = d.hrvMs, hrv.isFinite, hrv >= 5, hrv <= 300 {
            hrvByDate[d.date] = hrv
        }
    }

    var pairs: [(stress: Double, nextHrv: Double)] = []
    for d in days {
        guard let stress = d.stressAvg, stress.isFinite, stress >= 1, stress <= 100 else { continue }
        let nextDate = TimeUtil.shiftIsoDate(d.date, 1)
        if let nextHrv = hrvByDate[nextDate] {
            pairs.append((stress: stress, nextHrv: nextHrv))
        }
    }

    if pairs.count < 7 { return nil }

    // Prefer natural 45-point split, falling back to personal median when one side is sparse.
    var threshold: Double = 45
    var highBucket = pairs.filter { $0.stress >= threshold }
    var calmBucket = pairs.filter { $0.stress < threshold }

    if highBucket.count < 2 || calmBucket.count < 2 {
        let sortedStress = pairs.map { $0.stress }.sorted()
        let mid = sortedStress.count / 2
        threshold = jsRound(
            sortedStress.count % 2 == 1
                ? sortedStress[mid]
                : (sortedStress[mid - 1] + sortedStress[mid]) / 2
        )
        highBucket = pairs.filter { $0.stress > threshold }
        calmBucket = pairs.filter { $0.stress <= threshold }
        if highBucket.count < 2 || calmBucket.count < 2 {
            highBucket = pairs.filter { $0.stress >= threshold }
            calmBucket = pairs.filter { $0.stress < threshold }
        }
    }

    if highBucket.count < 2 || calmBucket.count < 2 { return nil }

    func avgOf(_ vals: [Double]) -> Double {
        vals.reduce(0.0, +) / Double(vals.count)
    }
    let highStressMean = avgOf(highBucket.map { $0.stress })
    let calmStressMean = avgOf(calmBucket.map { $0.stress })
    if highStressMean - calmStressMean < 6 { return nil }

    let highNextHrv = round1(avgOf(highBucket.map { $0.nextHrv }))
    let calmNextHrv = round1(avgOf(calmBucket.map { $0.nextHrv }))
    if calmNextHrv <= 0 { return nil }

    let hrvDiffPct = jsRound(((highNextHrv - calmNextHrv) / calmNextHrv) * 100)

    return StressHrvCorrelation(
        pairedDays: pairs.count,
        highStressDays: highBucket.count,
        calmDays: calmBucket.count,
        thresholdStress: jsRoundInt(threshold),
        highStressNextHrvAvg: highNextHrv,
        calmNextHrvAvg: calmNextHrv,
        hrvDiffPct: hrvDiffPct
    )
}
