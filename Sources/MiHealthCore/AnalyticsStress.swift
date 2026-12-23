import Foundation

/// 与原项目 `packages/core/src/analytics/stress.ts` 逐行对应。

public enum StressLevel: String, Sendable, Equatable, Codable {
    case relaxed
    case normal
    case moderate
    case high
}

public enum StressBalanceStatus: String, Sendable, Equatable, Codable {
    case restorative
    case balanced
    case strained
}

public enum StressSource: String, Sendable, Equatable, Codable {
    case autonomic
    case device
    case none
}

/// 与原项目 `StressSourcePreference`（`'autonomic' | 'device'`）对应。
public enum StressSourcePreference: String, Sendable, Equatable, Codable {
    case autonomic
    case device
}

public struct StressZonesPct: Sendable, Equatable, Codable {
    /// 1–29：放松 / 恢复态
    public var relaxed: Int
    /// 30–59：正常 / 轻度日常负荷
    public var normal: Int
    /// 60–79：中度心理或生理压力
    public var moderate: Int
    /// 80–100：高压
    public var high: Int

    public init(relaxed: Int, normal: Int, moderate: Int, high: Int) {
        self.relaxed = relaxed
        self.normal = normal
        self.moderate = moderate
        self.high = high
    }
}

public struct StressZonesMin: Sendable, Equatable, Codable {
    public var relaxed: Int
    public var normal: Int
    public var moderate: Int
    public var high: Int

    public init(relaxed: Int, normal: Int, moderate: Int, high: Int) {
        self.relaxed = relaxed
        self.normal = normal
        self.moderate = moderate
        self.high = high
    }
}

public struct StressAnalysisResult: Sendable, Equatable, Codable {
    public var avg: Int?
    public var max: Int?
    public var min: Int?
    public var latest: Int?
    public var level: StressLevel?
    public var sampleCount: Int
    /// 中度 + 高压（>= 60）合计分钟数。
    public var highStressMin: Int
    /// 放松态（< 30）合计分钟数。
    public var relaxedMin: Int
    public var zonesPct: StressZonesPct
    public var zonesMin: StressZonesMin
    /// 0–100 自主神经平静/平衡指数（越高代表日间曲线越平静）。
    public var balanceScore: Int?
    public var balanceStatus: StressBalanceStatus?
    /// 产出该摘要的信号引擎（`autonomic`、`device` 或 `none`）。
    public var source: StressSource

    public init(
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
        source: StressSource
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

public struct StressHrvCorrelation: Sendable, Equatable, Codable {
    public var pairedDays: Int
    public var highStressDays: Int
    public var calmDays: Int
    /// 区分高压日与平静日的阈值（1–100）。
    public var thresholdStress: Int
    /// 高压日之后次晨夜间 HRV 的平均值（ms）。
    public var highStressNextHrvAvg: Double
    /// 平静日之后次晨夜间 HRV 的平均值（ms）。
    public var calmNextHrvAvg: Double
    /// 带符号百分比差：`(highStressNextHrv - calmNextHrv) / calmNextHrv * 100`。
    public var hrvDiffPct: Int

    public init(
        pairedDays: Int,
        highStressDays: Int,
        calmDays: Int,
        thresholdStress: Int,
        highStressNextHrvAvg: Double,
        calmNextHrvAvg: Double,
        hrvDiffPct: Int
    ) {
        self.pairedDays = pairedDays
        self.highStressDays = highStressDays
        self.calmDays = calmDays
        self.thresholdStress = thresholdStress
        self.highStressNextHrvAvg = highStressNextHrvAvg
        self.calmNextHrvAvg = calmNextHrvAvg
        self.hrvDiffPct = hrvDiffPct
    }
}

/// 已记录运动的起止窗口（用于跨午夜的 EPOC 缓冲）。
public struct WorkoutWindow: Sendable, Equatable, Codable {
    public var startTime: Int
    public var endTime: Int

    public init(startTime: Int, endTime: Int) {
        self.startTime = startTime
        self.endTime = endTime
    }
}

/// 本地小时步数汇总（`ts` 为该本地小时起点的 epoch 秒）。
public struct HourlyStepsBucket: Sendable, Equatable, Codable {
    public var ts: Int
    public var steps: Int

    public init(ts: Int, steps: Int) {
        self.ts = ts
        self.steps = steps
    }
}

public struct AutonomicStressInput: Sendable, Equatable, Codable {
    public var hrSamples: [HeartRateSample]
    /// 个人静息心率锚点（优先 60 天基线均值，回退当日 RHR）。
    public var baselineRhrBpm: Double?
    public var age: Double
    public var customMaxHr: Double?
    /// 从日间压力中排除的睡眠区间（优先使用完整睡眠包络）。
    public var sleepIntervals: [TimeIntervalSpan]
    /// 横跨昨天与今天的已记录运动（用于跨午夜 EPOC 缓冲）。
    public var workouts: [WorkoutWindow]
    public var hourlySteps: [HourlyStepsBucket]

    public init(
        hrSamples: [HeartRateSample],
        baselineRhrBpm: Double? = nil,
        age: Double,
        customMaxHr: Double? = nil,
        sleepIntervals: [TimeIntervalSpan] = [],
        workouts: [WorkoutWindow] = [],
        hourlySteps: [HourlyStepsBucket] = []
    ) {
        self.hrSamples = hrSamples
        self.baselineRhrBpm = baselineRhrBpm
        self.age = age
        self.customMaxHr = customMaxHr
        self.sleepIntervals = sleepIntervals
        self.workouts = workouts
        self.hourlySteps = hourlySteps
    }

    private enum CodingKeys: String, CodingKey {
        case hrSamples, baselineRhrBpm, age, customMaxHr, sleepIntervals, workouts, hourlySteps
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hrSamples = try c.decodeIfPresent([HeartRateSample].self, forKey: .hrSamples) ?? []
        baselineRhrBpm = try c.decodeIfPresent(Double.self, forKey: .baselineRhrBpm)
        age = try c.decodeIfPresent(Double.self, forKey: .age) ?? 30
        customMaxHr = try c.decodeIfPresent(Double.self, forKey: .customMaxHr)
        sleepIntervals = try c.decodeIfPresent([TimeIntervalSpan].self, forKey: .sleepIntervals) ?? []
        workouts = try c.decodeIfPresent([WorkoutWindow].self, forKey: .workouts) ?? []
        hourlySteps = try c.decodeIfPresent([HourlyStepsBucket].self, forKey: .hourlySteps) ?? []
    }
}

public struct DerivedAutonomicStressResult: Sendable, Equatable, Codable {
    public var samples: [StressSample]
    public var binMinutes: Int

    public init(samples: [StressSample], binMinutes: Int) {
        self.samples = samples
        self.binMinutes = binMinutes
    }
}

public struct CalculateDailyStressOptions: Sendable, Equatable, Codable {
    public var source: StressSource?
    /// 固定分箱宽度（分钟），用于自主神经 15/30/60 分钟分箱，使时长合计保持精确。
    public var nominalStepMin: Double?

    public init(source: StressSource? = nil, nominalStepMin: Double? = nil) {
        self.source = source
        self.nominalStepMin = nominalStepMin
    }
}

public struct ResolveDailyStressInput: Sendable, Equatable, Codable {
    public var preference: StressSourcePreference?
    public var deviceSamples: [StressSample]
    /// 用于原生设备压力过滤的分期级睡眠区间。
    public var sleepIntervals: [TimeIntervalSpan]?
    /// 用于自主神经心率排除的完整睡眠包络（防止凌晨 3 点清醒分期泄漏）。
    public var sleepEnvelopes: [TimeIntervalSpan]?
    public var hrSamples: [HeartRateSample]
    public var baselineRhrBpm: Double?
    public var age: Double
    public var customMaxHr: Double?
    public var workouts: [WorkoutWindow]
    public var hourlySteps: [HourlyStepsBucket]
    public var maxSeriesPoints: Int?

    public init(
        preference: StressSourcePreference? = nil,
        deviceSamples: [StressSample] = [],
        sleepIntervals: [TimeIntervalSpan]? = nil,
        sleepEnvelopes: [TimeIntervalSpan]? = nil,
        hrSamples: [HeartRateSample] = [],
        baselineRhrBpm: Double? = nil,
        age: Double,
        customMaxHr: Double? = nil,
        workouts: [WorkoutWindow] = [],
        hourlySteps: [HourlyStepsBucket] = [],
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

    private enum CodingKeys: String, CodingKey {
        case preference, deviceSamples, sleepIntervals, sleepEnvelopes, hrSamples
        case baselineRhrBpm, age, customMaxHr, workouts, hourlySteps, maxSeriesPoints
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        preference = try c.decodeIfPresent(StressSourcePreference.self, forKey: .preference)
        deviceSamples = try c.decodeIfPresent([StressSample].self, forKey: .deviceSamples) ?? []
        sleepIntervals = try c.decodeIfPresent([TimeIntervalSpan].self, forKey: .sleepIntervals)
        sleepEnvelopes = try c.decodeIfPresent([TimeIntervalSpan].self, forKey: .sleepEnvelopes)
        hrSamples = try c.decodeIfPresent([HeartRateSample].self, forKey: .hrSamples) ?? []
        baselineRhrBpm = try c.decodeIfPresent(Double.self, forKey: .baselineRhrBpm)
        age = try c.decodeIfPresent(Double.self, forKey: .age) ?? 30
        customMaxHr = try c.decodeIfPresent(Double.self, forKey: .customMaxHr)
        workouts = try c.decodeIfPresent([WorkoutWindow].self, forKey: .workouts) ?? []
        hourlySteps = try c.decodeIfPresent([HourlyStepsBucket].self, forKey: .hourlySteps) ?? []
        maxSeriesPoints = try c.decodeIfPresent(Int.self, forKey: .maxSeriesPoints)
    }
}

public struct StressPoint: Sendable, Equatable, Codable {
    public var ts: Int
    public var value: Int

    public init(ts: Int, value: Int) {
        self.ts = ts
        self.value = value
    }
}

public struct ResolvedDailyStress: Sendable, Equatable, Codable {
    public var stress: StressAnalysisResult
    public var series: [StressPoint]

    public init(stress: StressAnalysisResult, series: [StressPoint]) {
        self.stress = stress
        self.series = series
    }
}

/// 压力-HRV 相关性的每日输入。
public struct StressHrvDay: Sendable, Equatable, Codable {
    public var date: String
    public var stressAvg: Double?
    public var hrvMs: Double?

    public init(date: String, stressAvg: Double? = nil, hrvMs: Double? = nil) {
        self.date = date
        self.stressAvg = stressAvg
        self.hrvMs = hrvMs
    }
}

public enum StressAnalytics {
    private static let maxContiguousGapMin = 30.0
    private static let maxSampleCreditMin = 15.0
    private static let defaultSampleMin = 5.0

    private static let workoutPreBufferSec = 120
    private static let workoutEpocBufferSec = 45 * 60
    private static let unloggedExerciseStepsPerHr = 3000.0
    private static let unloggedAerobicHrrFrac = 0.5
    private static let unloggedVigorousHrrFrac = 0.6
    private static let unloggedVigorousCooldownSec = 15 * 60

    public static func classifyStressLevel(_ score: Int) -> StressLevel {
        if score < 30 { return .relaxed }
        if score < 60 { return .normal }
        if score < 80 { return .moderate }
        return .high
    }

    static func mergeIntervals(_ intervals: [TimeIntervalSpan]) -> [TimeIntervalSpan] {
        let sorted = intervals
            .filter { $0.endTime > $0.startTime }
            .stableSorted { $0.startTime < $1.startTime }
        if sorted.count <= 1 { return sorted }
        var merged: [TimeIntervalSpan] = [sorted[0]]
        for i in 1..<sorted.count {
            let cur = sorted[i]
            let lastIdx = merged.count - 1
            if cur.startTime <= merged[lastIdx].endTime {
                if cur.endTime > merged[lastIdx].endTime {
                    merged[lastIdx].endTime = cur.endTime
                }
            } else {
                merged.append(cur)
            }
        }
        return merged
    }

    static func isInsideAnyInterval(_ ts: Int, _ mergedIntervals: [TimeIntervalSpan]) -> Bool {
        var lo = 0
        var hi = mergedIntervals.count - 1
        while lo <= hi {
            let mid = (lo + hi) / 2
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

    static func medianPositive(_ values: [Double]) -> Double? {
        if values.isEmpty { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2.0
    }

    static func percentileSorted(_ sorted: [Double], _ q: Double) -> Double {
        if sorted.isEmpty { return 0 }
        if sorted.count == 1 { return sorted[0] }
        let pos = max(0.0, min(1.0, q)) * Double(sorted.count - 1)
        let lo = Int(pos.rounded(.down))
        let hi = min(sorted.count - 1, Int(pos.rounded(.up)))
        if lo == hi { return sorted[lo] }
        return sorted[lo] + (sorted[hi] - sorted[lo]) * (pos - Double(lo))
    }

    static func lookupHourlySteps(_ sortedHourly: [HourlyStepsBucket], _ ts: Int) -> Int {
        if sortedHourly.isEmpty { return 0 }
        // 找到满足 `h.ts <= ts` 的最右分桶；当 `ts < h.ts + 3600` 时有效（支持半小时时区）。
        var lo = 0
        var hi = sortedHourly.count - 1
        var idx = -1
        while lo <= hi {
            let mid = (lo + hi) / 2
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

    private static func floorDiv(_ a: Int, _ b: Int) -> Int {
        let q = a / b
        if a % b != 0 && (a < 0) != (b < 0) { return q - 1 }
        return q
    }

    /// 由连续心率、个人静息心率基线与心率储备、小时步数抬升补偿，
    /// 以及睡眠/运动（含跨午夜 45 分钟 EPOC 与未记录有氧）排除，
    /// 推导非运动日间自主神经压力（1–100）。
    ///
    /// 灵感来自 Whoop Stress Monitor：25 分位地板心率相对用户清醒平静锚点的持续非运动抬升
    /// 反映交感神经心血管唤醒；p25 地板与小时步数补偿则避免短暂动作或日常步行被误判为压力。
    public static func deriveAutonomicStressSamples(
        _ input: AutonomicStressInput
    ) -> DerivedAutonomicStressResult {
        guard let baseRhr = input.baselineRhrBpm,
              baseRhr.isFinite, baseRhr >= 30, baseRhr <= 120 else {
            return DerivedAutonomicStressResult(samples: [], binMinutes: 15)
        }
        let maxHr = StrainAnalytics.estimateMaxHr(age: input.age, customMaxHr: input.customMaxHr)
        let hrr = Double(maxHr) - baseRhr
        if !hrr.isFinite || hrr < 40 {
            return DerivedAutonomicStressResult(samples: [], binMinutes: 15)
        }

        let validHr = input.hrSamples
            .filter { $0.timestamp > 0 && $0.bpm >= 30 && $0.bpm <= 230 }
            .stableSorted { $0.timestamp < $1.timestamp }

        if validHr.count < 3 {
            return DerivedAutonomicStressResult(samples: [], binMinutes: 15)
        }

        var rawExclusions: [TimeIntervalSpan] = input.sleepIntervals
        for w in input.workouts where w.endTime > w.startTime {
            rawExclusions.append(TimeIntervalSpan(
                startTime: w.startTime - workoutPreBufferSec,
                endTime: w.endTime + workoutEpocBufferSec
            ))
        }
        let mergedExclusions = mergeIntervals(rawExclusions)

        let awakeHr = mergedExclusions.isEmpty
            ? validHr
            : validHr.filter { !isInsideAnyInterval($0.timestamp, mergedExclusions) }

        if awakeHr.count < 3 {
            return DerivedAutonomicStressResult(samples: [], binMinutes: 15)
        }

        // 让分箱宽度与最小样本密度适配手环的心率采样节奏
        // （1 分钟连续 → 15 分钟分箱；5–10 分钟周期 → 30 分钟；30 分钟稀疏 → 60 分钟）。
        var gapsMin: [Double] = []
        for i in 1..<awakeHr.count {
            let dtMin = Double(awakeHr[i].timestamp - awakeHr[i - 1].timestamp) / 60.0
            if dtMin > 0 && dtMin <= 60 { gapsMin.append(dtMin) }
        }
        let cadenceMin = medianPositive(gapsMin) ?? 1.0
        let binMin = cadenceMin <= 3 ? 15 : (cadenceMin <= 12 ? 30 : 60)
        let minSamples = binMin == 15 ? 3 : 2
        let binSec = binMin * 60

        let sortedHourlySteps = input.hourlySteps
            .filter { $0.ts > 0 && $0.steps >= 0 }
            .stableSorted { $0.ts < $1.ts }

        var bins: [Int: [Double]] = [:]
        for s in awakeHr {
            let binStart = floorDiv(s.timestamp, binSec) * binSec
            bins[binStart, default: []].append(Double(s.bpm))
        }

        let sortedBinKeys = bins.keys.sorted()
        let calmRef = baseRhr + 0.08 * hrr
        let aerobicThreshold = baseRhr + unloggedAerobicHrrFrac * hrr
        let vigorousThreshold = baseRhr + unloggedVigorousHrrFrac * hrr

        var rawPoints: [(binStart: Int, ts: Int, score: Double)] = []
        var unloggedCooldownUntil = Int.min

        for binStart in sortedBinKeys {
            let bpms = bins[binStart] ?? []
            if bpms.count < minSamples { continue }

            let sortedBpms = bpms.sorted()
            let maxBpm = sortedBpms[sortedBpms.count - 1]
            let medBpm = percentileSorted(sortedBpms, 0.5)
            let binMidTs = binStart + binSec / 2
            let stepsHr = Double(lookupHourlySteps(sortedHourlySteps, binMidTs))

            // 过滤未记录的剧烈步行/跑步或持续的 Zone 2+ 有氧 exertion
            let isUnloggedExercise =
                stepsHr >= unloggedExerciseStepsPerHr ||
                (maxBpm >= aerobicThreshold && (stepsHr >= 1000 || medBpm >= aerobicThreshold))
            if isUnloggedExercise {
                if maxBpm >= vigorousThreshold {
                    unloggedCooldownUntil = max(
                        unloggedCooldownUntil,
                        binStart + binSec + unloggedVigorousCooldownSec
                    )
                }
                continue
            }
            if binStart < unloggedCooldownUntil { continue }

            let floorHr = percentileSorted(sortedBpms, 0.25)
            let walkLiftBpm = stepsHr > 250 ? min(12.0, ((stepsHr - 250.0) / 1000.0) * 4.5) : 0.0
            let adjFloorHr = floorHr - walkLiftBpm
            let rawScore = 20.0 + ((adjFloorHr - calmRef) / hrr) * 300.0
            let clampedScore = max(1.0, min(100.0, rawScore))

            rawPoints.append((binStart, binMidTs, clampedScore))
        }

        if rawPoints.count < 2 {
            return DerivedAutonomicStressResult(samples: [], binMinutes: binMin)
        }

        // 仅在相邻分箱之间做轻度 3 点三角平滑 [0.2, 0.6, 0.2]
        // （绝不跨越运动、睡眠或离腕缺口涂抹）。
        let maxNeighborGapSec = binSec * 2
        var smoothed: [StressSample] = []
        smoothed.reserveCapacity(rawPoints.count)
        for idx in 0..<rawPoints.count {
            let pt = rawPoints[idx]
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
            let value = max(1, min(100, JsMath.roundInt(valSum / wSum)))
            smoothed.append(StressSample(timestamp: pt.ts, value: value, source: "autonomic_hr"))
        }

        return DerivedAutonomicStressResult(samples: smoothed, binMinutes: binMin)
    }

    static func filterActiveStressSamples(
        _ samples: [StressSample],
        sleepIntervals: [TimeIntervalSpan]
    ) -> [StressSample] {
        let valid = samples
            .filter { $0.timestamp > 0 && $0.value >= 1 && $0.value <= 100 }
            .stableSorted { $0.timestamp < $1.timestamp }

        if valid.isEmpty { return [] }

        let mergedSleep = mergeIntervals(sleepIntervals)
        let awakeOnly = mergedSleep.isEmpty
            ? valid
            : valid.filter { !isInsideAnyInterval($0.timestamp, mergedSleep) }

        return awakeOnly.isEmpty ? valid : awakeOnly
    }

    /// 把日间压力样本（1–100）汇总为时间加权分区分布、平均/峰值分值与整体压力-恢复平衡分。
    /// 存在清醒读数时排除已确认的睡眠区间，避免夜间低读数稀释真实的日间工作压力。
    public static func calculateDailyStress(
        _ samples: [StressSample],
        sleepIntervals: [TimeIntervalSpan] = [],
        options: CalculateDailyStressOptions = CalculateDailyStressOptions()
    ) -> StressAnalysisResult {
        let active = filterActiveStressSamples(samples, sleepIntervals: sleepIntervals)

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
                zonesPct: StressZonesPct(relaxed: 0, normal: 0, moderate: 0, high: 0),
                zonesMin: StressZonesMin(relaxed: 0, normal: 0, moderate: 0, high: 0),
                balanceScore: nil,
                balanceStatus: nil,
                source: .none
            )
        }

        var nominalStepMin: Double?
        if let raw = options.nominalStepMin, raw.isFinite, raw > 0 {
            nominalStepMin = raw
        }

        let maxCreditMin = nominalStepMin ?? maxSampleCreditMin
        let maxContiguousGap = nominalStepMin != nil
            ? max(maxContiguousGapMin, nominalStepMin! * 2)
            : maxContiguousGapMin

        // 估计典型采样节奏（小米手环通常 5 分钟），用于孤立/尾部样本。
        var typicalStepMin: Double
        if let nominalStepMin {
            typicalStepMin = nominalStepMin
        } else {
            var contiguousGaps: [Double] = []
            if active.count > 1 {
                for i in 0..<(active.count - 1) {
                    let gapMin = Double(active[i + 1].timestamp - active[i].timestamp) / 60.0
                    if gapMin > 0 && gapMin <= maxContiguousGap {
                        contiguousGaps.append(min(maxCreditMin, gapMin))
                    }
                }
            }
            typicalStepMin = max(
                1.0,
                min(10.0, medianPositive(contiguousGaps) ?? defaultSampleMin)
            )
        }

        var weightedSum = 0.0
        var totalMin = 0.0
        var minVal = Double.infinity
        var maxVal = -Double.infinity
        var rawZones = [0.0, 0.0, 0.0, 0.0] // relaxed, normal, moderate, high

        for i in 0..<active.count {
            let cur = active[i]
            let value = Double(cur.value)
            if value < minVal { minVal = value }
            if value > maxVal { maxVal = value }

            var durMin = typicalStepMin
            if nominalStepMin == nil && i < active.count - 1 {
                let gapMin = Double(active[i + 1].timestamp - cur.timestamp) / 60.0
                if gapMin > 0 && gapMin <= maxContiguousGap {
                    durMin = max(1.0, min(maxCreditMin, gapMin))
                }
            }

            weightedSum += value * durMin
            totalMin += durMin
            switch classifyStressLevel(cur.value) {
            case .relaxed: rawZones[0] += durMin
            case .normal: rawZones[1] += durMin
            case .moderate: rawZones[2] += durMin
            case .high: rawZones[3] += durMin
            }
        }

        let avg = totalMin > 0
            ? JsMath.roundInt(weightedSum / totalMin)
            : JsMath.roundInt(Double(active[0].value))
        let zonesMin = StressZonesMin(
            relaxed: JsMath.roundInt(rawZones[0]),
            normal: JsMath.roundInt(rawZones[1]),
            moderate: JsMath.roundInt(rawZones[2]),
            high: JsMath.roundInt(rawZones[3])
        )

        // 最大余数舍入，使百分比干净地合计为 100%。
        let exacts = rawZones.map { totalMin > 0 ? ($0 / totalMin) * 100.0 : 0.0 }
        var flooredVals = exacts.map { JsMath.floorInt($0) }
        let remainders = exacts.enumerated().map { (offset: $0.offset, rem: $0.element - Double(JsMath.floorInt($0.element))) }
        var remainder = 100 - flooredVals.reduce(0, +)
        // 原版 `[...floored].sort((a, b) => b.rem - a.rem)` 是稳定排序：余数相同保持原键顺序。
        let byRem = remainders.stableSorted { $0.rem > $1.rem }
        var k = 0
        while k < byRem.count && remainder > 0 {
            flooredVals[byRem[k].offset] += 1
            remainder -= 1
            k += 1
        }
        let zonesPct = StressZonesPct(
            relaxed: flooredVals[0],
            normal: flooredVals[1],
            moderate: flooredVals[2],
            high: flooredVals[3]
        )

        let highStressPenalty = min(20.0, Double(zonesPct.high) * 0.5 + Double(zonesPct.moderate) * 0.2)
        let balanceScore = max(
            0,
            min(100, JsMath.roundInt(100.0 - Double(avg) * 0.85 - highStressPenalty))
        )
        let balanceStatus: StressBalanceStatus =
            balanceScore >= 67 ? .restorative : (balanceScore >= 40 ? .balanced : .strained)

        return StressAnalysisResult(
            avg: avg,
            max: JsMath.roundInt(maxVal),
            min: JsMath.roundInt(minVal),
            latest: JsMath.roundInt(Double(active[active.count - 1].value)),
            level: classifyStressLevel(avg),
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

    /// 为清晰的图表渲染对一天的压力时间线降采样，同时保留峰值与昼夜形态。
    /// 存在清醒读数时排除已确认的睡眠区间，使绘制曲线与 `calculateDailyStress` 保持 100% 一致。
    public static func downsampleStress(
        _ samples: [StressSample],
        maxPoints: Int = 180,
        sleepIntervals: [TimeIntervalSpan] = []
    ) -> [StressPoint] {
        let active = filterActiveStressSamples(samples, sleepIntervals: sleepIntervals)
        if active.count <= maxPoints {
            return active.map { StressPoint(ts: $0.timestamp, value: $0.value) }
        }
        let bucketSize = max(1, Int(ceil(Double(active.count) / Double(maxPoints))))
        var out: [StressPoint] = []
        var i = 0
        while i < active.count {
            let end = min(active.count, i + bucketSize)
            let slice = Array(active[i..<end])
            let sum = slice.reduce(0) { $0 + $1.value }
            let avgVal = JsMath.roundInt(Double(sum) / Double(slice.count))
            out.append(StressPoint(ts: slice[slice.count / 2].timestamp, value: avgVal))
            i += bucketSize
        }
        return out
    }

    /// 按用户选择的压力来源解析一天的摘要与图表时间线：
    /// - `'autonomic'`（默认）：当存在 >= 2 个清醒分箱时计算 Whoop 式非运动心率压力，
    ///   心率覆盖不足时优雅回退到小米原生压力；
    /// - `'device'`：直接使用小米原生 PPG/HRV 压力读数。
    public static func resolveDailyStress(_ input: ResolveDailyStressInput) -> ResolvedDailyStress {
        let preference = input.preference ?? .autonomic
        let maxPoints = input.maxSeriesPoints ?? 180

        if preference == .autonomic {
            // 原版 `input.sleepEnvelopes ?? input.sleepIntervals ?? []`：空数组不是 nullish，
            // 因此空数组会覆盖分期级区间。
            let exclusions = input.sleepEnvelopes ?? input.sleepIntervals ?? []
            let derived = deriveAutonomicStressSamples(AutonomicStressInput(
                hrSamples: input.hrSamples,
                baselineRhrBpm: input.baselineRhrBpm,
                age: input.age,
                customMaxHr: input.customMaxHr,
                sleepIntervals: exclusions,
                workouts: input.workouts,
                hourlySteps: input.hourlySteps
            ))
            if derived.samples.count >= 2 {
                return ResolvedDailyStress(
                    stress: calculateDailyStress(
                        derived.samples,
                        sleepIntervals: [],
                        options: CalculateDailyStressOptions(
                            source: .autonomic,
                            nominalStepMin: Double(derived.binMinutes)
                        )
                    ),
                    series: downsampleStress(derived.samples, maxPoints: maxPoints, sleepIntervals: [])
                )
            }
        }

        let deviceSleep = input.sleepIntervals ?? []
        return ResolvedDailyStress(
            stress: calculateDailyStress(
                input.deviceSamples,
                sleepIntervals: deviceSleep,
                options: CalculateDailyStressOptions(source: .device)
            ),
            series: downsampleStress(input.deviceSamples, maxPoints: maxPoints, sleepIntervals: deviceSleep)
        )
    }

    /// 与原版 `nextIsoDate` 对齐：把 `YYYY-MM-DD` 推进一天。
    /// 非法日期在 JS 中产生 `Invalid Date`，其格式化结果为 `"NaN-NaN-NaN"`，永远匹配不到任何键。
    static func nextIsoDate(_ isoDate: String) -> String {
        guard let parts = SleepAnalytics.jsDateParts(isoDate) else { return "NaN-NaN-NaN" }
        let normalized = TravelAnalytics.normalizeUtcDateParts(
            year: parts.y,
            month: parts.m,
            day: parts.d + 1
        )
        return String(format: "%04d-%02d-%02d", normalized.year, normalized.month, normalized.day)
    }

    /// 比较高压日与平静日之后次晨的夜间 HRV。
    /// 要求 >= 7 组连续的（第 d 天压力，第 d+1 天 HRV）配对，且每个分桶 >= 2 天、
    /// 日间压力对比有意义（>= 6 分），使洞察保持有据。
    public static func calculateStressHrvCorrelation(days: [StressHrvDay]) -> StressHrvCorrelation? {
        var hrvByDate: [String: Double] = [:]
        for d in days {
            if let hrv = d.hrvMs, hrv.isFinite, hrv >= 5, hrv <= 300 {
                hrvByDate[d.date] = hrv
            }
        }

        var pairs: [(stress: Double, nextHrv: Double)] = []
        for d in days {
            guard let stressAvg = d.stressAvg,
                  stressAvg.isFinite, stressAvg >= 1, stressAvg <= 100 else { continue }
            if let nextHrv = hrvByDate[nextIsoDate(d.date)] {
                pairs.append((stressAvg, nextHrv))
            }
        }

        if pairs.count < 7 { return nil }

        // 优先使用自然的 45 分切分（轻度 vs 抬升的日间压力），
        // 当用户的压力分布整体偏向一侧时回退到个人中位数。
        var threshold = 45.0
        var highBucket = pairs.filter { $0.stress >= threshold }
        var calmBucket = pairs.filter { $0.stress < threshold }

        if highBucket.count < 2 || calmBucket.count < 2 {
            let sortedStress = pairs.map(\.stress).sorted()
            let mid = sortedStress.count / 2
            threshold = JsMath.round(
                sortedStress.count % 2 == 1
                    ? sortedStress[mid]
                    : (sortedStress[mid - 1] + sortedStress[mid]) / 2.0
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
        let highStressMean = avgOf(highBucket.map(\.stress))
        let calmStressMean = avgOf(calmBucket.map(\.stress))
        if highStressMean - calmStressMean < 6 { return nil }

        let highNextHrv = JsMath.round1(avgOf(highBucket.map(\.nextHrv)))
        let calmNextHrv = JsMath.round1(avgOf(calmBucket.map(\.nextHrv)))
        if calmNextHrv <= 0 { return nil }

        let hrvDiffPct = JsMath.roundInt(((highNextHrv - calmNextHrv) / calmNextHrv) * 100.0)

        return StressHrvCorrelation(
            pairedDays: pairs.count,
            highStressDays: highBucket.count,
            calmDays: calmBucket.count,
            thresholdStress: JsMath.roundInt(threshold),
            highStressNextHrvAvg: highNextHrv,
            calmNextHrvAvg: calmNextHrv,
            hrvDiffPct: hrvDiffPct
        )
    }
}
