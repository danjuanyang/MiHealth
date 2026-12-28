import Foundation

/// 睡眠/运动去重合并纯函数集合，逐行移植参考 `packages/core/src/domain/dedupe.ts`。
///
/// 参考实现用 TS 泛型 `<T extends SleepDedupeRecord>` 同时服务 `SleepSession`（解析阶段）与
/// `StoredSleepRow`（读取阶段）；Swift 侧用 `SleepDedupeRecord` / `WorkoutDedupeRecord` 协议
/// 还原同样的泛型结构，两个具体类型均按值复制（Swift struct 语义等价于 TS `{ ...record }`）。

// MARK: - 协议适配

protocol SleepDedupeRecord {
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
    /// 参考中 `'tzIn15Min' in target`：`SleepSession` 有该字段，`StoredSleepRow` 为 Omit；
    /// Swift 侧 `StoredSleepRow` 包裹完整 `SleepSession`，故两者都暴露（见任务裁定）。
    var tzIn15Min: Double? { get set }
    /// 参考中 `'inBedStart' in target`。
    var inBedStart: Int { get set }
    /// 参考中 `'inBedEnd' in target`。
    var inBedEnd: Int { get set }
    /// 参考中 `'date' in target`：仅 `StoredSleepRow` 有值，`SleepSession` 为 nil / 写入无操作。
    var dateValue: String? { get set }
}

extension SleepSession: SleepDedupeRecord {
    var dateValue: String? {
        get { nil }
        set { _ = newValue }
    }
}

extension StoredSleepRow: SleepDedupeRecord {
    var startTime: Int { get { session.startTime } set { session.startTime = newValue } }
    var endTime: Int { get { session.endTime } set { session.endTime = newValue } }
    var durationMin: Int { get { session.durationMin } set { session.durationMin = newValue } }
    var deepMin: Int { get { session.deepMin } set { session.deepMin = newValue } }
    var lightMin: Int { get { session.lightMin } set { session.lightMin = newValue } }
    var remMin: Int { get { session.remMin } set { session.remMin = newValue } }
    var awakeMin: Int { get { session.awakeMin } set { session.awakeMin = newValue } }
    var efficiency: Int { get { session.efficiency } set { session.efficiency = newValue } }
    var stages: [SleepStage] { get { session.stages } set { session.stages = newValue } }
    var avgHrvMs: Double? { get { session.avgHrvMs } set { session.avgHrvMs = newValue } }
    var minHrvMs: Double? { get { session.minHrvMs } set { session.minHrvMs = newValue } }
    var maxHrvMs: Double? { get { session.maxHrvMs } set { session.maxHrvMs = newValue } }
    var hrvAnalysisTimeSec: Int? {
        get { session.hrvAnalysisTimeSec } set { session.hrvAnalysisTimeSec = newValue }
    }
    var avgHr: Int? { get { session.avgHr } set { session.avgHr = newValue } }
    var breathRate: Double? { get { session.breathRate } set { session.breathRate = newValue } }
    var breathQuality: Int? { get { session.breathQuality } set { session.breathQuality = newValue } }
    var inBedStartTs: Int? { get { session.inBedStartTs } set { session.inBedStartTs = newValue } }
    var inBedEndTs: Int? { get { session.inBedEndTs } set { session.inBedEndTs = newValue } }
    var tzOffsetMin: Int? { get { session.tzOffsetMin } set { session.tzOffsetMin = newValue } }
    var tzIn15Min: Double? { get { session.tzIn15Min } set { session.tzIn15Min = newValue } }
    var inBedStart: Int { get { session.inBedStart } set { session.inBedStart = newValue } }
    var inBedEnd: Int { get { session.inBedEnd } set { session.inBedEnd = newValue } }
    var dateValue: String? { get { date } set { if let v = newValue { date = v } } }
}

protocol WorkoutDedupeRecord {
    var workoutRecord: WorkoutRecord { get set }
    /// 参考 `WorkoutRecord` 无 `date`；`StoredWorkoutRow` 有，用于去重时保留胜出行的 `date`。
    var dateValue: String? { get set }
}

extension WorkoutRecord: WorkoutDedupeRecord {
    var workoutRecord: WorkoutRecord {
        get { self }
        set { self = newValue }
    }
    var dateValue: String? {
        get { nil }
        set { _ = newValue }
    }
}

extension StoredWorkoutRow: WorkoutDedupeRecord {
    var workoutRecord: WorkoutRecord {
        get { workout }
        set { workout = newValue }
    }
    var dateValue: String? {
        get { date }
        set { if let v = newValue { date = v } }
    }
}

// MARK: - 纯函数

enum Dedupe {

    // MARK: Sleep helpers

    /// 区间并集长度（秒）；过滤 `end <= start`，按 start 升序合并重叠/相邻区间。
    static func mergedIntervalSec(_ intervals: [TimeInterval]) -> Int {
        let valid = intervals.enumerated()
            .filter { $0.element.end > $0.element.start }
            .sorted { a, b in
                a.element.start != b.element.start
                    ? a.element.start < b.element.start
                    : a.offset < b.offset
            }
            .map { $0.element }
        guard let first = valid.first else { return 0 }
        var total = 0
        var curStart = first.start
        var curEnd = first.end
        for i in 1..<valid.count {
            let iv = valid[i]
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

    static func hasSleepStages<T: SleepDedupeRecord>(_ row: T) -> Bool {
        row.deepMin + row.lightMin + row.remMin > 0 || !row.stages.isEmpty
    }

    /// 重叠比 ≥ 0.5（相对较短跨度）或 |startTime 差| ≤ 300s 视为重叠。
    static func sleepRecordsOverlap(_ a: SleepSession, _ b: SleepSession) -> Bool {
        overlap(a, b)
    }

    static func sleepRecordsOverlap(_ a: StoredSleepRow, _ b: StoredSleepRow) -> Bool {
        overlap(a, b)
    }

    private static func overlap<T: SleepDedupeRecord>(_ a: T, _ b: T) -> Bool {
        let overlapSec = min(a.endTime, b.endTime) - max(a.startTime, b.startTime)
        if overlapSec <= 0 { return false }
        let minSpan = max(1, min(a.endTime - a.startTime, b.endTime - b.startTime))
        return Double(overlapSec) / Double(minSpan) >= 0.5
            || abs(a.startTime - b.startTime) <= 300
    }

    /// 从 donor 向 target 捐赠缺失的 HRV/HR/呼吸/时区/上下床时间信号。
    static func donateSleepSignals<T: SleepDedupeRecord>(_ target: inout T, _ donor: T) {
        if target.avgHrvMs == nil, let v = donor.avgHrvMs { target.avgHrvMs = v }
        if target.minHrvMs == nil, let v = donor.minHrvMs { target.minHrvMs = v }
        if target.maxHrvMs == nil, let v = donor.maxHrvMs { target.maxHrvMs = v }
        if target.hrvAnalysisTimeSec == nil, let v = donor.hrvAnalysisTimeSec {
            target.hrvAnalysisTimeSec = v
        }
        if target.avgHr == nil, let v = donor.avgHr { target.avgHr = v }
        if target.breathRate == nil, let v = donor.breathRate { target.breathRate = v }
        if target.breathQuality == nil, let v = donor.breathQuality { target.breathQuality = v }
        if target.tzOffsetMin == nil, let v = donor.tzOffsetMin { target.tzOffsetMin = v }
        if target.tzIn15Min == nil, let v = donor.tzIn15Min { target.tzIn15Min = v }
        if target.inBedStartTs == nil,
           let v = donor.inBedStartTs,
           v <= target.startTime,
           abs(donor.startTime - target.startTime) <= 600 {
            target.inBedStartTs = v
            target.inBedStart = v
        }
        if target.inBedEndTs == nil,
           let v = donor.inBedEndTs,
           v >= target.endTime,
           abs(donor.endTime - target.endTime) <= 600 {
            target.inBedEndTs = v
            target.inBedEnd = v
        }
    }

    /// 当 target 缺少 stage 分钟数/stages 时从 donor 补全（仅在 donor 时长更长时才扩张 target 几何）。
    static func donateSleepStagesIfMissing<T: SleepDedupeRecord>(_ target: inout T, _ donor: T) {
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
                    if let d = donor.dateValue {
                        target.dateValue = d
                    }
                }
            }
        }
        if target.stages.isEmpty && !donor.stages.isEmpty {
            target.stages = donor.stages
        }
    }

    /// 抑制桥接 ≥2 个互不相交短段的跨段摘要，聚类其余重叠行，按质量选出主行，
    /// 并向主行捐赠 donor 与跨段摘要的 HRV/HR/呼吸/上下床/stage 信号。
    static func dedupeSleepRecords<T: SleepDedupeRecord>(
        _ records: [T],
        preCompare: ((T, T) -> Int)? = nil
    ) -> [T] {
        if records.isEmpty { return [] }
        if records.count == 1 { return [records[0]] }

        // TS Array.prototype.sort 为稳定排序；Swift sort 不稳定，显式以原始下标做平局裁决。
        let sorted = records.enumerated().sorted { a, b in
            a.element.startTime != b.element.startTime
                ? a.element.startTime < b.element.startTime
                : a.offset < b.offset
        }.map { $0.element }

        var spanningIdx = Set<Int>()
        for i in 0..<sorted.count {
            let s = sorted[i]
            let sSpan = max(1, s.endTime - s.startTime)
            var covered: [T] = []
            for (idx, other) in sorted.enumerated() where idx != i {
                if other.endTime - other.startTime < sSpan
                    && min(s.endTime, other.endTime) - max(s.startTime, other.startTime) > 0 {
                    covered.append(other)
                }
            }
            if covered.count < 2 { continue }

            var disjoint: [T] = []
            for seg in covered {
                let hasAnyOverlap = disjoint.contains {
                    min($0.endTime, seg.endTime) > max($0.startTime, seg.startTime)
                }
                if !hasAnyOverlap { disjoint.append(seg) }
            }
            if disjoint.count < 2 { continue }

            let coveredSec = mergedIntervalSec(disjoint.map {
                TimeInterval(start: max(s.startTime, $0.startTime), end: min(s.endTime, $0.endTime))
            })
            let combinedDurationMin = disjoint.reduce(0) { $0 + $1.durationMin }
            let sStaged = hasSleepStages(s)
            let disjointStaged = disjoint.contains { hasSleepStages($0) }
            if Double(coveredSec) / Double(sSpan) >= 0.5
                && Double(combinedDurationMin) >= Double(s.durationMin) * 0.8
                && (!sStaged || disjointStaged) {
                spanningIdx.insert(i)
            }
        }

        var clusters: [[T]] = []
        for i in 0..<sorted.count {
            if spanningIdx.contains(i) { continue }
            let row = sorted[i]
            var matched: Int? = nil
            for (ci, cluster) in clusters.enumerated() {
                if cluster.contains(where: { overlap(row, $0) }) {
                    matched = ci
                    break
                }
            }
            if let ci = matched {
                clusters[ci].append(row)
            } else {
                clusters.append([row])
            }
        }

        var merged: [T] = clusters.map { cluster in
            if cluster.count == 1 { return cluster[0] }
            // 以聚类内 staged 行的最大时长作为参照，保证排序是严格弱序（无传递环）。
            let stagedRows = cluster.filter { hasSleepStages($0) }
            let refPool = stagedRows.isEmpty ? cluster : stagedRows
            let clusterMaxDur = max(1, refPool.map { $0.durationMin }.max() ?? 1)
            let nearFullThreshold = Double(clusterMaxDur) * 0.85
            let ranked = cluster.enumerated().sorted { pa, pb in
                let a = pa.element
                let b = pb.element
                if let preCompare = preCompare {
                    let pre = preCompare(a, b)
                    if pre != 0 { return pre < 0 }
                }
                let aHasStages = hasSleepStages(a) ? 1 : 0
                let bHasStages = hasSleepStages(b) ? 1 : 0
                if aHasStages != bHasStages { return aHasStages > bHasStages }
                // 短 HRV 片段（< 聚类最大时长 85%）不得截断整夜主行。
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
                if a.startTime != b.startTime { return a.startTime < b.startTime }
                return pa.offset < pb.offset
            }.map { $0.element }
            var primary = ranked[0]
            for i in 1..<ranked.count {
                let donor = ranked[i]
                donateSleepSignals(&primary, donor)
                donateSleepStagesIfMissing(&primary, donor)
            }
            return primary
        }

        for idx in spanningIdx.sorted() {
            let donor = sorted[idx]
            for mi in 0..<merged.count {
                let seg = merged[mi]
                if min(seg.endTime, donor.endTime) - max(seg.startTime, donor.startTime) > 0 {
                    donateSleepSignals(&merged[mi], donor)
                }
            }
        }

        return merged.enumerated().sorted { a, b in
            a.element.startTime != b.element.startTime
                ? a.element.startTime < b.element.startTime
                : a.offset < b.offset
        }.map { $0.element }
    }

    /// 去重已存储的睡眠行（与参考 `analytics/sleep.ts` 的 `dedupeStoredSleepRows` 等价）。
    static func dedupeStoredSleepRows(_ sessions: [StoredSleepRow]) -> [StoredSleepRow] {
        dedupeSleepRecords(sessions)
    }

    // MARK: Workout helpers

    static func workoutRichnessScore(_ record: WorkoutRecord, phone: Bool) -> Double {
        var score: Double = phone ? 0 : 100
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
        if workoutZonesTotalSec(record.zonesSec) > 0 { score += 10 }
        return score
    }

    private static func workoutZonesTotalSec(_ zones: WorkoutHrZonesSec) -> Int {
        zones.warmup + zones.fatBurn + zones.aerobic + zones.anaerobic + zones.extreme
    }

    static func donateWorkoutSignals(_ target: inout WorkoutRecord, _ donor: WorkoutRecord) {
        if target.distanceM == nil, let v = donor.distanceM { target.distanceM = v }
        if target.calories == nil, let v = donor.calories { target.calories = v }
        if target.avgHr == nil, let v = donor.avgHr { target.avgHr = v }
        if target.maxHr == nil, let v = donor.maxHr { target.maxHr = v }
        if target.minHr == nil, let v = donor.minHr { target.minHr = v }
        if target.avgPaceSecPerKm == nil, let v = donor.avgPaceSecPerKm { target.avgPaceSecPerKm = v }
        if target.maxSpeedKmh == nil, let v = donor.maxSpeedKmh { target.maxSpeedKmh = v }
        if target.steps == nil, let v = donor.steps { target.steps = v }
        if target.avgCadence == nil, let v = donor.avgCadence { target.avgCadence = v }
        if workoutZonesTotalSec(target.zonesSec) == 0 && workoutZonesTotalSec(donor.zonesSec) > 0 {
            target.zonesSec = donor.zonesSec
        }
        if target.elevationGainM == nil, let v = donor.elevationGainM { target.elevationGainM = v }
        if target.elevationLossM == nil, let v = donor.elevationLossM { target.elevationLossM = v }
        if target.aerobicEffect == nil, let v = donor.aerobicEffect { target.aerobicEffect = v }
        if target.anaerobicEffect == nil, let v = donor.anaerobicEffect { target.anaerobicEffect = v }
        if target.recoveryTimeHours == nil, let v = donor.recoveryTimeHours { target.recoveryTimeHours = v }
        if target.avgStrideCm == nil, let v = donor.avgStrideCm { target.avgStrideCm = v }
        if target.avgGroundContactMs == nil, let v = donor.avgGroundContactMs {
            target.avgGroundContactMs = v
        }
        if target.tzOffsetMin == nil, let v = donor.tzOffsetMin { target.tzOffsetMin = v }
    }

    /// 将 ≥80% 重叠比（相对较短跨度）的运动条目聚类，每簇保留 richness 最高者并从落选者捐赠缺失字段。
    /// 返回按 startTime 降序排列。
    static func clusterAndMergeWorkouts<T: WorkoutDedupeRecord>(
        _ items: [(record: T, richness: Double)]
    ) -> [T] {
        if items.isEmpty { return [] }
        let sorted = items.enumerated().sorted { a, b in
            let sa = a.element.record.workoutRecord.startTime
            let sb = b.element.record.workoutRecord.startTime
            return sa != sb ? sa < sb : a.offset < b.offset
        }.map { $0.element }
        var clusters: [[(record: T, richness: Double)]] = []

        for item in sorted {
            let w = item.record.workoutRecord
            let itemEnd = w.endTime > w.startTime ? w.endTime : w.startTime + max(1, w.durationSec)
            var matched: Int? = nil
            for (ci, cluster) in clusters.enumerated() {
                let overlaps = cluster.contains { other in
                    let ow = other.record.workoutRecord
                    let otherEnd = ow.endTime > ow.startTime
                        ? ow.endTime
                        : ow.startTime + max(1, ow.durationSec)
                    let overlapSec = min(itemEnd, otherEnd) - max(w.startTime, ow.startTime)
                    if overlapSec <= 0 { return false }
                    let minSpan = max(1, min(itemEnd - w.startTime, otherEnd - ow.startTime))
                    return Double(overlapSec) / Double(minSpan) >= 0.8
                }
                if overlaps {
                    matched = ci
                    break
                }
            }
            if let ci = matched {
                clusters[ci].append(item)
            } else {
                clusters.append([item])
            }
        }

        let winners: [T] = clusters.map { cluster in
            let ranked = cluster.enumerated().sorted { pa, pb in
                let a = pa.element
                let b = pb.element
                if a.richness != b.richness { return a.richness > b.richness }
                let da = a.record.workoutRecord.durationSec
                let db = b.record.workoutRecord.durationSec
                if da != db { return da > db }
                return pa.offset < pb.offset
            }.map { $0.element }
            var winner = ranked[0].record
            for i in 1..<ranked.count {
                var w = winner.workoutRecord
                donateWorkoutSignals(&w, ranked[i].record.workoutRecord)
                winner.workoutRecord = w
            }
            return winner
        }

        return winners.enumerated().sorted { a, b in
            let sa = a.element.workoutRecord.startTime
            let sb = b.element.workoutRecord.startTime
            return sa != sb ? sa > sb : a.offset < b.offset
        }.map { $0.element }
    }

    /// 去重跨轮次同步得到的重叠运动行（如手机镜像 `(t+2, 'running')` 与手环 `(t, 'outdoor_running')`），
    /// 按 ≥80% 重叠聚类保留 richness 最高者。结果按 startTime 降序。
    static func dedupeStoredWorkouts(_ rows: [StoredWorkoutRow]) -> [StoredWorkoutRow] {
        if rows.count <= 1 { return rows }
        return clusterAndMergeWorkouts(rows.map { row -> (record: StoredWorkoutRow, richness: Double) in
            (record: row, richness: workoutRichnessScore(row.workout, phone: false))
        })
    }
}
