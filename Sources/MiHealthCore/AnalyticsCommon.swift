import Foundation

/// 统计内核公共类型与工具（M3）。
///
/// 原项目 `packages/core/src/analytics/*` 中的 `sex` 是字面量联合类型
/// `'male' | 'female' | 'other'`；移植为枚举后，所有公式分支与原版逐条对应。

public enum BiologicalSex: String, Codable, Sendable, CaseIterable {
    case male
    case female
    case other
}

/// 与原项目 `BaselineStats` 对应。
public struct BaselineStats: Sendable, Equatable, Codable {
    public var mean: Double
    public var std: Double
    public var count: Int

    public init(mean: Double, std: Double, count: Int) {
        self.mean = mean
        self.std = std
        self.count = count
    }
}

/// 已排序数组的中位数；调用方保证 `sorted` 已升序。
/// 与原项目 `recovery.ts` 的私有 `medianOf` 一致。
@inline(__always)
func medianOfSorted(_ sorted: [Double]) -> Double {
    let mid = sorted.count / 2
    if sorted.count % 2 == 1 {
        return sorted[mid]
    }
    return (sorted[mid - 1] + sorted[mid]) / 2.0
}

/// 与原项目 `computeStats(values, minStd)` 逐行对应。
///
/// 样本数 >= 7 时先做 MAD Winsorization：单晚发热或表带松动造成的离群值
/// 不会抬高 60 天基线的 std，从而掩盖真实的疲劳信号。
public func computeBaselineStats(_ values: [Double], minStd: Double) -> BaselineStats? {
    if values.isEmpty { return nil }

    var sample = values
    if values.count >= 7 {
        let sorted = values.sorted()
        let med = medianOfSorted(sorted)
        let absDevs = sorted.map { abs($0 - med) }.sorted()
        let mad = medianOfSorted(absDevs)
        let robustSigma = max(minStd * 0.5, 1.4826 * mad)
        let halfSpan = 3 * robustSigma
        sample = values.map { max(med - halfSpan, min(med + halfSpan, $0)) }
    }

    let mean = sample.reduce(0.0, +) / Double(sample.count)
    let variance: Double
    if sample.count > 1 {
        variance = sample.reduce(0.0) { $0 + ($1 - mean) * ($1 - mean) } / Double(sample.count - 1)
    } else {
        variance = minStd * minStd
    }

    return BaselineStats(mean: mean, std: max(minStd, variance.squareRoot()), count: values.count)
}

/// 心率样本清洗与排序，供 strain / energy 共用。
///
/// 与原版一致的快速路径：若样本本身合法且时间戳严格递增，则直接沿用原数组，
/// 不分配 Map 也不排序；否则按时间戳去重（同秒保留较高 bpm）后升序排序。
func cleanAndSortHrSamples(_ samples: [HeartRateSample]) -> [HeartRateSample] {
    var isCleanAndStrictlyIncreasing = true
    for i in 0..<samples.count {
        let s = samples[i]
        if s.timestamp < 0 || s.bpm < 25 || s.bpm > 240 {
            isCleanAndStrictlyIncreasing = false
            break
        }
        if i > 0 && s.timestamp <= samples[i - 1].timestamp {
            isCleanAndStrictlyIncreasing = false
            break
        }
    }
    if isCleanAndStrictlyIncreasing {
        return samples
    }

    // 时间戳在 Swift 侧是 Int，天然有限；原版的 `Number.isFinite` 校验等价于值域校验。
    var order: [Int] = []
    var byTs: [Int: HeartRateSample] = [:]
    for s in samples {
        if s.timestamp < 0 || s.bpm < 25 || s.bpm > 240 { continue }
        if let prev = byTs[s.timestamp] {
            if s.bpm > prev.bpm { byTs[s.timestamp] = s }
        } else {
            byTs[s.timestamp] = s
            order.append(s.timestamp)
        }
    }
    return order.sorted().compactMap { byTs[$0] }
}

/// 闭区间 `[startTime, endTime]`，供 energy 的睡眠与非步行运动区间使用。
public struct TimeIntervalSpan: Sendable, Equatable, Codable {
    public var startTime: Int
    public var endTime: Int

    public init(startTime: Int, endTime: Int) {
        self.startTime = startTime
        self.endTime = endTime
    }
}

/// 过滤非法区间并按起点稳定排序；空输入返回 nil，与原版 `normalizeIntervals` 一致。
func normalizeTimeIntervalSpans(_ intervals: [TimeIntervalSpan]?) -> [TimeIntervalSpan]? {
    guard let intervals, !intervals.isEmpty else { return nil }
    let filtered = intervals.filter { $0.endTime > $0.startTime }
    return filtered.stableSorted { $0.startTime < $1.startTime }
}
