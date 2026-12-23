import Foundation

/// 与原项目 `packages/core/src/domain/dedupe.ts` 对应的睡眠/运动去重与信号捐赠算法。
///
/// 采集（`MiParsers`）与读取时分析（后续 M3 的 `analytics/sleep.ts`）共用同一套实现，
/// 因此这里用协议抽象，字段与原版 `SleepDedupeRecord` 一一对应。

public struct TimeIntervalSec: Sendable, Equatable {
    public var start: Int
    public var end: Int

    public init(start: Int, end: Int) {
        self.start = start
        self.end = end
    }
}

/// 合并区间后的总时长（秒），重叠部分只计一次。
public func mergedIntervalSec(_ intervals: [TimeIntervalSec]) -> Int {
    let valid = intervals.filter { $0.end > $0.start }.stableSorted { $0.start < $1.start }
    guard let first = valid.first else { return 0 }
    var total = 0
    var curStart = first.start
    var curEnd = first.end
    for iv in valid.dropFirst() {
        if iv.start <= curEnd {
            curEnd = max(curEnd, iv.end)
        } else {
            total += curEnd - curStart
            curStart = iv.start
            curEnd = iv.end
        }
    }
    return total + (curEnd - curStart)
}

public protocol SleepDedupeRecord {
    var startTime: Int { get set }
    var endTime: Int { get set }
    var durationMin: Int { get set }
    var deepMin: Int { get set }
    var lightMin: Int { get set }
    var remMin: Int { get set }
    var awakeMin: Int { get set }
    var efficiency: Int { get set }
    var stages: [SleepStage] { get set }
    var avgHrvMs: Double? { get set }
    var minHrvMs: Double? { get set }
    var maxHrvMs: Double? { get set }
    var hrvAnalysisTimeSec: Int? { get set }
    var avgHr: Int? { get set }
    var breathRate: Double? { get set }
    var breathQuality: Int? { get set }
    var inBedStartTs: Int? { get set }
    var inBedEndTs: Int? { get set }
    var tzOffsetMin: Int? { get set }

    /// 原版用 `'tzIn15Min' in target` 判断字段是否存在；Swift 用钩子表达同一语义：
    /// 返回 nil 表示「字段不存在或为空」，此时不接受捐赠。
    var donatableTzIn15Min: Int? { get }
    mutating func applyDonatedTzIn15Min(_ value: Int)
    /// 原版用 `'inBedStart' in target` 判断字段是否存在；Swift 用钩子表达同一语义。
    mutating func applyDonatedInBedStart(_ ts: Int)
    mutating func applyDonatedInBedEnd(_ ts: Int)
    /// 原版用 `'date' in target && typeof donor.date === 'string'` 判断。
    var donationDate: String? { get }
    mutating func applyDonatedDate(_ date: String)
}

public extension SleepDedupeRecord {
    var donatableTzIn15Min: Int? { nil }
    mutating func applyDonatedTzIn15Min(_ value: Int) {}
    mutating func applyDonatedInBedStart(_ ts: Int) {}
    mutating func applyDonatedInBedEnd(_ ts: Int) {}
    var donationDate: String? { nil }
    mutating func applyDonatedDate(_ date: String) {}
}

extension SleepSession: SleepDedupeRecord {
    public var donatableTzIn15Min: Int? { tzIn15Min }
    public mutating func applyDonatedTzIn15Min(_ value: Int) { tzIn15Min = value }
    public mutating func applyDonatedInBedStart(_ ts: Int) { inBedStart = ts }
    public mutating func applyDonatedInBedEnd(_ ts: Int) { inBedEnd = ts }
}

/// 入库行没有 `inBedStart` / `inBedEnd` / `tzIn15Min`（原版 `Omit`），但带 `date`。
extension StoredSleepRow: SleepDedupeRecord {
    public var donationDate: String? { date }
    public mutating func applyDonatedDate(_ date: String) { self.date = date }
}

public func hasSleepStages<T: SleepDedupeRecord>(_ row: T) -> Bool {
    row.deepMin + row.lightMin + row.remMin > 0 || !row.stages.isEmpty
}

public func sleepRecordsOverlap<T: SleepDedupeRecord>(_ a: T, _ b: T) -> Bool {
    let overlapSec = min(a.endTime, b.endTime) - max(a.startTime, b.startTime)
    if overlapSec <= 0 { return false }
    let minSpan = max(1, min(a.endTime - a.startTime, b.endTime - b.startTime))
    return Double(overlapSec) / Double(minSpan) >= 0.5 || abs(a.startTime - b.startTime) <= 300
}

/// 把 donor 中 target 缺失的 HRV / 心率 / 呼吸 / 在床时间 / 时区信号补到 target 上。
public func donateSleepSignals<T: SleepDedupeRecord>(_ target: inout T, _ donor: T) {
    if target.avgHrvMs == nil { target.avgHrvMs = donor.avgHrvMs }
    if target.minHrvMs == nil { target.minHrvMs = donor.minHrvMs }
    if target.maxHrvMs == nil { target.maxHrvMs = donor.maxHrvMs }
    if target.hrvAnalysisTimeSec == nil { target.hrvAnalysisTimeSec = donor.hrvAnalysisTimeSec }
    if target.avgHr == nil { target.avgHr = donor.avgHr }
    if target.breathRate == nil { target.breathRate = donor.breathRate }
    if target.breathQuality == nil { target.breathQuality = donor.breathQuality }
    if target.tzOffsetMin == nil { target.tzOffsetMin = donor.tzOffsetMin }
    if target.donatableTzIn15Min == nil, let donorTz = donor.donatableTzIn15Min {
        target.applyDonatedTzIn15Min(donorTz)
    }

    if target.inBedStartTs == nil,
       let donorTs = donor.inBedStartTs,
       donorTs <= target.startTime,
       abs(donor.startTime - target.startTime) <= 600 {
        target.inBedStartTs = donorTs
        target.applyDonatedInBedStart(donorTs)
    }
    if target.inBedEndTs == nil,
       let donorTs = donor.inBedEndTs,
       donorTs >= target.endTime,
       abs(donor.endTime - target.endTime) <= 600 {
        target.inBedEndTs = donorTs
        target.applyDonatedInBedEnd(donorTs)
    }
}

/// target 完全缺失分期时，从 donor 补齐分期与时长（可能顺带延长 target 的时间范围）。
public func donateSleepStagesIfMissing<T: SleepDedupeRecord>(_ target: inout T, _ donor: T) {
    if target.deepMin + target.lightMin + target.remMin == 0,
       donor.deepMin + donor.lightMin + donor.remMin > 0 {
        target.deepMin = donor.deepMin
        target.lightMin = donor.lightMin
        target.remMin = donor.remMin
        target.awakeMin = donor.awakeMin
        if donor.efficiency > 0 { target.efficiency = donor.efficiency }
        if donor.durationMin > target.durationMin {
            target.durationMin = donor.durationMin
            target.startTime = min(target.startTime, donor.startTime)
            if donor.endTime > target.endTime {
                target.endTime = donor.endTime
                if let date = donor.donationDate {
                    target.applyDonatedDate(date)
                }
            }
        }
    }
    if target.stages.isEmpty, !donor.stages.isEmpty {
        target.stages = donor.stages
    }
}

/// 抑制「跨越多段」的汇总记录、聚类剩余重叠记录、每簇选出质量最高的主记录并接受捐赠。
///
/// - Parameter preCompare: 可选的簇内预比较器（例如手环优先于手机镜像），返回负数表示 a 优先。
public func dedupeSleepRecords<T: SleepDedupeRecord>(
    _ records: [T],
    preCompare: ((T, T) -> Int)? = nil
) -> [T] {
    if records.isEmpty { return [] }
    if records.count == 1 { return [records[0]] }

    let sorted = records.stableSorted { $0.startTime < $1.startTime }

    var spanningOrder: [Int] = []
    var spanningIdx = Set<Int>()
    for i in sorted.indices {
        let s = sorted[i]
        let sSpan = max(1, s.endTime - s.startTime)
        var covered: [T] = []
        for (idx, other) in sorted.enumerated() where idx != i {
            let otherSpan = other.endTime - other.startTime
            let overlap = min(s.endTime, other.endTime) - max(s.startTime, other.startTime)
            if otherSpan < sSpan, overlap > 0 {
                covered.append(other)
            }
        }
        if covered.count < 2 { continue }

        var disjoint: [T] = []
        for seg in covered {
            let hasAnyOverlap = disjoint.contains { d in
                min(d.endTime, seg.endTime) > max(d.startTime, seg.startTime)
            }
            if !hasAnyOverlap { disjoint.append(seg) }
        }
        if disjoint.count < 2 { continue }

        let coveredSec = mergedIntervalSec(disjoint.map { seg in
            TimeIntervalSec(
                start: max(s.startTime, seg.startTime),
                end: min(s.endTime, seg.endTime)
            )
        })
        let combinedDurationMin = disjoint.reduce(0) { $0 + $1.durationMin }
        let sStaged = hasSleepStages(s)
        let disjointStaged = disjoint.contains { hasSleepStages($0) }
        if Double(coveredSec) / Double(sSpan) >= 0.5,
           Double(combinedDurationMin) >= Double(s.durationMin) * 0.8,
           (!sStaged || disjointStaged) {
            spanningIdx.insert(i)
            spanningOrder.append(i)
        }
    }

    var clusters: [[T]] = []
    for i in sorted.indices {
        if spanningIdx.contains(i) { continue }
        let row = sorted[i]
        var matchedIndex: Int?
        for (ci, cluster) in clusters.enumerated() {
            if cluster.contains(where: { sleepRecordsOverlap(row, $0) }) {
                matchedIndex = ci
                break
            }
        }
        if let ci = matchedIndex {
            clusters[ci].append(row)
        } else {
            clusters.append([row])
        }
    }

    var merged: [T] = clusters.map { cluster in
        if cluster.count == 1 { return cluster[0] }

        // 簇内统一参考时长，保证严格弱序（避免 A < B < C < A 的比较环）。
        let stagedRows = cluster.filter { hasSleepStages($0) }
        let refPool = stagedRows.isEmpty ? cluster : stagedRows
        let clusterMaxDur = max(1, refPool.map { $0.durationMin }.max() ?? 1)
        let nearFullThreshold = Double(clusterMaxDur) * 0.85

        let ranked = cluster.stableSorted { a, b in
            if let preCompare {
                let pre = preCompare(a, b)
                if pre != 0 { return pre < 0 }
            }
            let aHasStages = hasSleepStages(a) ? 1 : 0
            let bHasStages = hasSleepStages(b) ? 1 : 0
            if aHasStages != bHasStages { return aHasStages > bHasStages }
            // 短 HRV 片段（不足簇内最大时长的 85%）不得截断整夜记录。
            let aNearFull = Double(a.durationMin) >= nearFullThreshold ? 1 : 0
            let bNearFull = Double(b.durationMin) >= nearFullThreshold ? 1 : 0
            if aNearFull != bNearFull { return aNearFull > bNearFull }
            let aDetailed = a.stages.isEmpty ? 0 : 1
            let bDetailed = b.stages.isEmpty ? 0 : 1
            if aDetailed != bDetailed { return aDetailed > bDetailed }
            let aHasHrv = a.avgHrvMs != nil ? 1 : 0
            let bHasHrv = b.avgHrvMs != nil ? 1 : 0
            if aHasHrv != bHasHrv { return aHasHrv > bHasHrv }
            if a.durationMin != b.durationMin { return a.durationMin > b.durationMin }
            return a.startTime < b.startTime
        }

        var primary = ranked[0]
        for i in 1..<ranked.count {
            donateSleepSignals(&primary, ranked[i])
            donateSleepStagesIfMissing(&primary, ranked[i])
        }
        return primary
    }

    for idx in spanningOrder {
        let donor = sorted[idx]
        for i in merged.indices {
            if min(merged[i].endTime, donor.endTime) - max(merged[i].startTime, donor.startTime) > 0 {
                donateSleepSignals(&merged[i], donor)
            }
        }
    }

    return merged.stableSorted { $0.startTime < $1.startTime }
}

// MARK: - 运动记录

public func workoutRichnessScore(_ record: WorkoutRecord, phone: Bool) -> Int {
    var score = phone ? 0 : 100
    if record.avgHr != nil { score += 10 }
    if record.maxHr != nil { score += 5 }
    if record.distanceM != nil { score += 8 }
    if record.calories != nil { score += 5 }
    if record.avgPaceSecPerKm != nil { score += 5 }
    if record.steps != nil { score += 3 }
    if record.elevationGainM != nil || record.elevationLossM != nil { score += 4 }
    if record.aerobicEffect != nil || record.anaerobicEffect != nil { score += 4 }
    if record.recoveryTimeHours != nil { score += 2 }
    if record.avgStrideCm != nil || record.avgGroundContactMs != nil { score += 3 }
    if record.zonesSec.hasSignal { score += 10 }
    return score
}

private func workoutZonesTotalSec(_ zones: WorkoutHrZonesSec) -> Int {
    zones.warmup + zones.fatBurn + zones.aerobic + zones.anaerobic + zones.extreme
}

/// 把 donor 中 target 缺失的运动遥测字段补到 target 上。
public func donateWorkoutSignals(_ target: inout WorkoutRecord, _ donor: WorkoutRecord) {
    if target.distanceM == nil { target.distanceM = donor.distanceM }
    if target.calories == nil { target.calories = donor.calories }
    if target.avgHr == nil { target.avgHr = donor.avgHr }
    if target.maxHr == nil { target.maxHr = donor.maxHr }
    if target.minHr == nil { target.minHr = donor.minHr }
    if target.avgPaceSecPerKm == nil { target.avgPaceSecPerKm = donor.avgPaceSecPerKm }
    if target.maxSpeedKmh == nil { target.maxSpeedKmh = donor.maxSpeedKmh }
    if target.steps == nil { target.steps = donor.steps }
    if target.avgCadence == nil { target.avgCadence = donor.avgCadence }
    if workoutZonesTotalSec(target.zonesSec) == 0, workoutZonesTotalSec(donor.zonesSec) > 0 {
        target.zonesSec = donor.zonesSec
    }
    if target.elevationGainM == nil { target.elevationGainM = donor.elevationGainM }
    if target.elevationLossM == nil { target.elevationLossM = donor.elevationLossM }
    if target.aerobicEffect == nil { target.aerobicEffect = donor.aerobicEffect }
    if target.anaerobicEffect == nil { target.anaerobicEffect = donor.anaerobicEffect }
    if target.recoveryTimeHours == nil { target.recoveryTimeHours = donor.recoveryTimeHours }
    if target.avgStrideCm == nil { target.avgStrideCm = donor.avgStrideCm }
    if target.avgGroundContactMs == nil { target.avgGroundContactMs = donor.avgGroundContactMs }
    if target.tzOffsetMin == nil { target.tzOffsetMin = donor.tzOffsetMin }
}

public struct RankedWorkout: Sendable, Equatable {
    public var record: WorkoutRecord
    public var richness: Int

    public init(record: WorkoutRecord, richness: Int) {
        self.record = record
        self.richness = richness
    }
}

/// 聚类重叠（相对较短跨度重叠率 ≥ 80%）的运动记录，每簇保留信息量最高的一条并接受捐赠。
/// 返回结果按开始时间倒序。
public func clusterAndMergeWorkouts(_ items: [RankedWorkout]) -> [WorkoutRecord] {
    if items.isEmpty { return [] }
    let sorted = items.stableSorted { $0.record.startTime < $1.record.startTime }

    func effectiveEnd(_ r: WorkoutRecord) -> Int {
        r.endTime > r.startTime ? r.endTime : r.startTime + max(1, r.durationSec)
    }

    var clusters: [[RankedWorkout]] = []
    for item in sorted {
        let itemEnd = effectiveEnd(item.record)
        var matchedIndex: Int?
        for (ci, cluster) in clusters.enumerated() {
            let overlaps = cluster.contains { other in
                let otherEnd = effectiveEnd(other.record)
                let overlapSec = min(itemEnd, otherEnd) - max(item.record.startTime, other.record.startTime)
                if overlapSec <= 0 { return false }
                let minSpan = max(1, min(itemEnd - item.record.startTime, otherEnd - other.record.startTime))
                return Double(overlapSec) / Double(minSpan) >= 0.8
            }
            if overlaps {
                matchedIndex = ci
                break
            }
        }
        if let ci = matchedIndex {
            clusters[ci].append(item)
        } else {
            clusters.append([item])
        }
    }

    let merged: [WorkoutRecord] = clusters.map { cluster in
        let ranked = cluster.stableSorted { a, b in
            if a.richness != b.richness { return a.richness > b.richness }
            return a.record.durationSec > b.record.durationSec
        }
        var winner = ranked[0].record
        for i in 1..<ranked.count {
            donateWorkoutSignals(&winner, ranked[i].record)
        }
        return winner
    }

    return merged.stableSorted { $0.startTime > $1.startTime }
}

/// 对已入库的运动记录做跨次同步的去重（例如先入库的手机镜像与后到的手环记录）。
public func dedupeStoredWorkouts(_ rows: [WorkoutRecord]) -> [WorkoutRecord] {
    if rows.count <= 1 { return rows }
    return clusterAndMergeWorkouts(rows.map { RankedWorkout(record: $0, richness: workoutRichnessScore($0, phone: false)) })
}

public struct RankedWorkoutRow: Sendable, Equatable {
    public var row: StoredWorkoutRow
    public var richness: Int

    public init(row: StoredWorkoutRow, richness: Int) {
        self.row = row
        self.richness = richness
    }
}

/// 与 `dedupeStoredWorkouts` 同构，但保留每条记录的 `date`。
///
/// 原项目 `dedupeStoredWorkouts<T extends WorkoutRecord>` 是泛型的，`{...ranked[0].record}`
/// 会连同 `date` 一起展开；Swift 侧 `WorkoutRecord` 不含 `date`，因此单独提供带日期的版本，
/// 供 `buildCardioFitnessSeries` 这类需要按日期切窗的调用方使用。
public func dedupeStoredWorkoutRows(_ rows: [StoredWorkoutRow]) -> [StoredWorkoutRow] {
    if rows.count <= 1 { return rows }
    let items = rows.map { RankedWorkoutRow(row: $0, richness: workoutRichnessScore($0.record, phone: false)) }
    let sorted = items.stableSorted { $0.row.record.startTime < $1.row.record.startTime }

    func effectiveEnd(_ r: WorkoutRecord) -> Int {
        r.endTime > r.startTime ? r.endTime : r.startTime + max(1, r.durationSec)
    }

    var clusters: [[RankedWorkoutRow]] = []
    for item in sorted {
        let itemEnd = effectiveEnd(item.row.record)
        var matchedIndex: Int?
        for (ci, cluster) in clusters.enumerated() {
            let overlaps = cluster.contains { other in
                let otherEnd = effectiveEnd(other.row.record)
                let overlapSec = min(itemEnd, otherEnd) - max(item.row.record.startTime, other.row.record.startTime)
                if overlapSec <= 0 { return false }
                let minSpan = max(1, min(itemEnd - item.row.record.startTime, otherEnd - other.row.record.startTime))
                return Double(overlapSec) / Double(minSpan) >= 0.8
            }
            if overlaps {
                matchedIndex = ci
                break
            }
        }
        if let ci = matchedIndex {
            clusters[ci].append(item)
        } else {
            clusters.append([item])
        }
    }

    let merged: [StoredWorkoutRow] = clusters.map { cluster in
        let ranked = cluster.stableSorted { a, b in
            if a.richness != b.richness { return a.richness > b.richness }
            return a.row.record.durationSec > b.row.record.durationSec
        }
        var winner = ranked[0].row
        for i in 1..<ranked.count {
            donateWorkoutSignals(&winner.record, ranked[i].row.record)
        }
        return winner
    }

    return merged.stableSorted { $0.record.startTime > $1.record.startTime }
}
