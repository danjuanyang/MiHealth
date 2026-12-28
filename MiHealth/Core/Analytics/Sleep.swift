import Foundation

/// 睡眠分析（Sleep）统计内核，逐行移植参考 `packages/core/src/analytics/sleep.ts`。
///
/// - `groupSleepEpisodes`：将间隔 ≤ 2h 的相邻睡眠段合并为连续夜间片段（拆分夜 160m+30m+270m
///   视作一个整夜；短段+长段组合不合并）。
/// - `calculateSleepNeed`：基础需求 + 睡眠债（≤90m）+ 前日负荷加成（≤45m）。
/// - `evaluateBreathStatus`：夜间呼吸率/呼吸质量状态（normal/elevated/low/watch）。
/// - `calculateSleepRegularity`：7–14 天入睡/醒来圆形标准差与社交时差。
/// - `calculateOvernightHrDip`：15 分钟平滑分箱的夜间心率最低点时机（early/mid/late）。
/// - `calculateSleepAnalysis`：时长（70%）+ 恢复性分期（20%）+ 连续性（10%）睡眠评分。

/// 夜间呼吸状态（`BreathStatus`）。
enum BreathStatus: String, Equatable, Codable {
    case normal
    case elevated
    case low
    case watch
}

/// 睡眠规律性状态（`SleepRegularityStatus`）。
enum SleepRegularityStatus: String, Equatable, Codable {
    case consistent
    case moderate
    case irregular
}

/// 夜间心率下降时机（`OvernightHrDipStatus`）。
enum OvernightHrDipStatus: String, Equatable, Codable {
    case early
    case mid
    case late
}

/// 日间/次级午睡摘要（`SleepNapSummary`）。
struct SleepNapSummary: Equatable, Codable {
    /// 午睡开始（epoch 秒）。
    var startTime: Int
    /// 午睡结束（epoch 秒）。
    var endTime: Int
    /// 入睡时长（分钟）。
    var durationMin: Int
    /// 记录到的 UTC 偏移分钟。
    var tzOffsetMin: Int?
}

/// 夜间心率下降结果（`OvernightHrDipResult`）。
struct OvernightHrDipResult: Equatable, Codable {
    /// 夜间主睡眠窗内 15 分钟平滑最低心率（bpm）。
    var nadirBpm: Int
    /// 最低心率分箱中点时间戳（epoch 秒）。
    var nadirTimestamp: Int
    /// 最低心率在整个睡眠跨度中的位置百分比（0–100）。
    var nadirPct: Int
    /// 恢复曲线分类：early（≤50%）/ mid（51–75%）/ late（>75%）。
    var status: OvernightHrDipStatus
}

/// 睡眠规律性结果（`SleepRegularityResult`）。
struct SleepRegularityResult: Equatable, Codable {
    /// 0–100 规律指数。
    var score: Int
    /// 入睡时间样本标准差（分钟）。
    var bedtimeStdMin: Int
    /// 醒来时间样本标准差（分钟）。
    var wakeTimeStdMin: Int
    /// 入睡/醒来波动均值（±分钟）。
    var avgStdMin: Int
    /// 圆形平均入睡时刻（自本地午夜起的分钟数，0–1439）。
    var avgBedtimeMin: Int
    /// 圆形平均醒来时刻（自本地午夜起的分钟数，0–1439）。
    var avgWakeTimeMin: Int
    /// 周末 vs 工作日睡眠中点偏移绝对值（分钟）；样本不足时为 nil。
    var socialJetlagMin: Int?
    /// 参与计算的夜间数量（4–14）。
    var sampleDays: Int
    var status: SleepRegularityStatus
}

/// 睡眠分析结果（`SleepAnalysisResult`）。
struct SleepAnalysisResult: Equatable {
    var score: Int?
    var hasOvernight: Bool
    var durationMin: Int
    /// 主夜间入睡时长（分钟）；纯午睡日为 0。
    var primaryDurationMin: Int
    /// 日间/次级午睡总时长（分钟）。
    var napMin: Int
    /// 午睡折抵的睡眠债（约为 napMin 的 35%）。
    var napCreditMin: Int
    /// 当日按时间排序的次级/日间午睡片段。
    var naps: [SleepNapSummary]
    /// 主夜间入睡时间戳（epoch 秒）。
    var bedtimeTs: Int?
    /// 主夜间醒来时间戳（epoch 秒）。
    var wakeTimeTs: Int?
    /// 睡眠记录到的 UTC 偏移分钟。
    var tzOffsetMin: Int?
    var baseSleepNeedMin: Int
    var sleepNeedMin: Int
    var efficiency: Int
    var deepMin: Int
    var lightMin: Int
    var remMin: Int
    var awakeMin: Int
    var restorativePct: Int
    var debtMin: Int
    /// 入睡潜伏期（分钟，bed_timestamp 到入睡）。
    var sleepLatencyMin: Int?
    /// 主夜间片段的 WASO 觉醒次数。
    var awakeningsCount: Int?
    /// 夜间平均呼吸率（次/分）。
    var breathRate: Double?
    /// 夜间呼吸质量评分（1–100）。
    var breathQuality: Int?
    /// 滚动 60 天个人呼吸率基线（次/分）。
    var breathRateBaseline: Double?
    var breathStatus: BreathStatus?
    /// 滚动 7–14 天睡眠规律性与社交时差摘要。
    var regularity: SleepRegularityResult?
    /// 主睡眠窗内夜间心率下降时机。
    var hrDip: OvernightHrDipResult?
}

private let SPLIT_NIGHT_MAX_GAP_SEC = 2 * 3600
private let SPLIT_NIGHT_MAX_TOTAL_GAP_SEC = 2 * 3600
private let LONG_OVERNIGHT_MIN = 360
private let SHORT_NAP_MAX_MIN = 90
private let SHORT_NAP_MERGE_MAX_GAP_SEC = 60 * 60
private let MAX_SOL_MIN = 240

/// 去重重叠的已存储睡眠行（`dedupeStoredSleepRows`）。
func dedupeStoredSleepRows(_ sessions: [StoredSleepRow]) -> [StoredSleepRow] {
    Dedupe.dedupeSleepRecords(sessions)
}

/// 将间隔 ≤ 2 小时的相邻睡眠段合并为连续夜间片段（`groupSleepEpisodes`）。
func groupSleepEpisodes(_ sessions: [StoredSleepRow]) -> [[StoredSleepRow]] {
    let deduped = dedupeStoredSleepRows(sessions)
    var episodes: [[StoredSleepRow]] = []
    var episodeTotalGapSec: [Int] = []
    for s in deduped {
        let lastIdx = episodes.count - 1
        guard lastIdx >= 0 else {
            episodes.append([s])
            episodeTotalGapSec.append(0)
            continue
        }
        let lastEp = episodes[lastIdx]
        let lastEnd = lastEp.map { $0.session.endTime }.max() ?? 0
        let gapSec = max(0, s.session.startTime - lastEnd)
        let prevDurationMin = lastEp.reduce(0) { $0 + $1.session.durationMin }
        let isShortWithLongOvernight =
            gapSec > SHORT_NAP_MERGE_MAX_GAP_SEC &&
            ((prevDurationMin < SHORT_NAP_MAX_MIN && s.session.durationMin >= LONG_OVERNIGHT_MIN) ||
                (prevDurationMin >= LONG_OVERNIGHT_MIN && s.session.durationMin < SHORT_NAP_MAX_MIN))
        let nextTotalGap = episodeTotalGapSec[lastIdx] + gapSec
        if gapSec <= SPLIT_NIGHT_MAX_GAP_SEC &&
            nextTotalGap <= SPLIT_NIGHT_MAX_TOTAL_GAP_SEC &&
            !isShortWithLongOvernight {
            episodes[lastIdx].append(s)
            episodeTotalGapSec[lastIdx] = nextTotalGap
        } else {
            episodes.append([s])
            episodeTotalGapSec.append(0)
        }
    }
    return episodes
}

/// 基于基础目标、睡眠债与前日心血管负荷计算动态睡眠需求（`calculateSleepNeed`）。
func calculateSleepNeed(
    baseNeedMin: Int,
    priorSleepDeficitMin: Double = 0,
    priorStrainPct: Double = 0
) -> Int {
    let debtAdd = Int(max(0, min(90, jsRound(priorSleepDeficitMin * 0.4))))
    let strainAdd: Int =
        priorStrainPct > 40 ? Int(min(45, jsRound(((priorStrainPct - 40) / 60) * 45))) : 0
    return baseNeedMin + debtAdd + strainAdd
}

private func extractSleepLatencyMin(_ episode: [StoredSleepRow]) -> Int? {
    if episode.isEmpty { return nil }
    let ordered = episode.enumerated().sorted { a, b in
        a.element.session.startTime != b.element.session.startTime
            ? a.element.session.startTime < b.element.session.startTime
            : a.offset < b.offset
    }.map { $0.element }
    guard let first = ordered.first else { return nil }
    guard let inBedStartTs = first.session.inBedStartTs,
          Double(inBedStartTs).isFinite,
          inBedStartTs > 0,
          inBedStartTs <= first.session.startTime else {
        return nil
    }
    let latMin = jsRoundInt(Double(first.session.startTime - inBedStartTs) / 60)
    return latMin >= 0 && latMin <= MAX_SOL_MIN ? latMin : nil
}

private func countWasoAwakenings(
    _ episode: [StoredSleepRow],
    awakeMin: Int,
    splitGapCount: Int
) -> Int? {
    let ordered = episode.enumerated().sorted { a, b in
        a.element.session.startTime != b.element.session.startTime
            ? a.element.session.startTime < b.element.session.startTime
            : a.offset < b.offset
    }.map { $0.element }
    let rawStages = ordered.flatMap { $0.session.stages }
        .enumerated()
        .sorted { a, b in
            a.element.startTime != b.element.startTime
                ? a.element.startTime < b.element.startTime
                : a.offset < b.offset
        }
        .map { $0.element }
    if rawStages.isEmpty {
        if splitGapCount > 0 { return splitGapCount }
        return awakeMin == 0 ? 0 : nil
    }

    // Merge stages and fill >= 60s inter-segment awake gaps as stage 5.
    var merged: [SleepStage] = [rawStages[0]]
    for i in 1..<rawStages.count {
        let prev = merged[merged.count - 1]
        let curr = rawStages[i]
        if curr.startTime - prev.endTime >= 60 {
            merged.append(SleepStage(startTime: prev.endTime, endTime: curr.startTime, stage: 5))
        }
        merged.append(curr)
    }

    let firstSleepIdx = merged.firstIndex(where: { $0.stage != 5 }) ?? -1
    var lastSleepIdx = -1
    for i in stride(from: merged.count - 1, through: 0, by: -1) {
        if merged[i].stage != 5 {
            lastSleepIdx = i
            break
        }
    }
    if firstSleepIdx == -1 || lastSleepIdx <= firstSleepIdx {
        return splitGapCount
    }

    var bouts = 0
    var boutStart = -1
    var boutEnd = -1
    func flushBout() {
        if boutStart >= 0 && boutEnd - boutStart >= 60 {
            bouts += 1
        }
        boutStart = -1
        boutEnd = -1
    }

    for i in (firstSleepIdx + 1)..<lastSleepIdx {
        let st = merged[i]
        if st.stage == 5 {
            if boutStart < 0 {
                boutStart = st.startTime
                boutEnd = st.endTime
            } else if st.startTime - boutEnd < 60 {
                boutEnd = max(boutEnd, st.endTime)
            } else {
                flushBout()
                boutStart = st.startTime
                boutEnd = st.endTime
            }
        } else {
            flushBout()
        }
    }
    flushBout()

    return max(bouts, splitGapCount)
}

private func extractEpisodeBreathMetrics(
    _ episode: [StoredSleepRow]
) -> (breathRate: Double?, breathQuality: Int?) {
    let withRate = episode.filter { s in
        guard let r = s.session.breathRate else { return false }
        return r.isFinite && r >= 6 && r <= 40
    }
    var breathRate: Double? = nil
    if !withRate.isEmpty {
        let wSum = withRate.reduce(0) { $0 + max(1, $1.session.durationMin) }
        let val = withRate.reduce(0.0) { acc, s in
            acc + (s.session.breathRate ?? 0) * Double(max(1, s.session.durationMin))
        } / Double(wSum)
        breathRate = round1(val)
    }

    let withQuality = episode.filter { s in
        guard let q = s.session.breathQuality else { return false }
        return q >= 1 && q <= 100
    }
    var breathQuality: Int? = nil
    if !withQuality.isEmpty {
        let wSum = withQuality.reduce(0) { $0 + max(1, $1.session.durationMin) }
        let val = withQuality.reduce(0.0) { acc, s in
            acc + Double(s.session.breathQuality ?? 0) * Double(max(1, s.session.durationMin))
        } / Double(wSum)
        breathQuality = jsRoundInt(val)
    }

    return (breathRate, breathQuality)
}

/// 夜间呼吸评估结果（`evaluateBreathStatus` 返回对象 `{ breathRateBaseline, breathStatus }`）。
struct BreathStatusEvaluation: Equatable, Codable {
    var breathRateBaseline: Double?
    var breathStatus: BreathStatus?
}

/// 对照正常成人范围（12–20 次/分）与可选 60 天个人呼吸基线评估夜间呼吸状态（`evaluateBreathStatus`）。
func evaluateBreathStatus(
    breathRate: Double?,
    breathQuality: Int?,
    baselineBreathRates: [Double] = []
) -> BreathStatusEvaluation {
    let validBase = baselineBreathRates.filter { $0.isFinite && $0 >= 6 && $0 <= 40 }
    let stats = validBase.count >= 3 ? computeStats(validBase, minStd: 1.0) : nil
    let breathRateBaseline: Double? = stats.map { round1($0.mean) }

    if breathRate == nil && breathQuality == nil {
        return BreathStatusEvaluation(breathRateBaseline: breathRateBaseline, breathStatus: nil)
    }
    if let br = breathRate, br < 10 {
        return BreathStatusEvaluation(breathRateBaseline: breathRateBaseline, breathStatus: .low)
    }
    let z: Double? = {
        guard let br = breathRate, let stats = stats, validBase.count >= 7 else { return nil }
        return (br - stats.mean) / stats.std
    }()
    if let br = breathRate {
        if br >= 21 {
            return BreathStatusEvaluation(breathRateBaseline: breathRateBaseline, breathStatus: .elevated)
        }
        if let z = z, z >= 2.0, let stats = stats, br - stats.mean >= 2.0 {
            return BreathStatusEvaluation(breathRateBaseline: breathRateBaseline, breathStatus: .elevated)
        }
    }
    if let q = breathQuality, q < 70 {
        return BreathStatusEvaluation(breathRateBaseline: breathRateBaseline, breathStatus: .watch)
    }
    if let br = breathRate {
        if br >= 20 {
            return BreathStatusEvaluation(breathRateBaseline: breathRateBaseline, breathStatus: .watch)
        }
        if let z = z, z >= 1.5, let stats = stats, br - stats.mean >= 1.5 {
            return BreathStatusEvaluation(breathRateBaseline: breathRateBaseline, breathStatus: .watch)
        }
    }
    return BreathStatusEvaluation(breathRateBaseline: breathRateBaseline, breathStatus: .normal)
}

private func circularMeanMin(_ minutesList: [Double]) -> Double {
    let twoPi = Double.pi * 2
    var sinSum = 0.0
    var cosSum = 0.0
    for m in minutesList {
        let theta = (m / 1440) * twoPi
        sinSum += sin(theta)
        cosSum += cos(theta)
    }
    var angle = atan2(sinSum / Double(minutesList.count), cosSum / Double(minutesList.count))
    if angle < 0 { angle += twoPi }
    return ((angle / twoPi) * 1440).truncatingRemainder(dividingBy: 1440)
}

private func wrappedDiffMin(_ a: Double, _ b: Double) -> Double {
    var d = ((a - b).truncatingRemainder(dividingBy: 1440) + 1440).truncatingRemainder(dividingBy: 1440)
    if d > 720 { d -= 1440 }
    return d
}

private func circularStdMin(_ minutesList: [Double]) -> (meanMin: Int, stdMin: Int) {
    let meanMin = circularMeanMin(minutesList)
    if minutesList.count < 2 {
        return (meanMin: jsRoundInt(meanMin) % 1440, stdMin: 0)
    }
    let sqSum = minutesList.reduce(0.0) { acc, m in
        let d = wrappedDiffMin(m, meanMin)
        return acc + d * d
    }
    let stdMin = (sqSum / Double(minutesList.count - 1)).squareRoot()
    return (meanMin: jsRoundInt(meanMin) % 1440, stdMin: jsRoundInt(stdMin))
}

/// 计算 7–14 天睡眠规律性（入睡/醒来圆形波动）与社交时差（`calculateSleepRegularity`）。
/// 需要 ≥ 4 个夜间片段，否则返回 nil。
func calculateSleepRegularity(
    overnightNights: [OvernightNight],
    timeZone: String
) -> SleepRegularityResult? {
    let filtered = overnightNights.filter { $0.endTime > $0.startTime }
    let valid = Array(filtered.suffix(14))
    if valid.count < 4 { return nil }

    let bedMins = valid.map {
        Double(TimeUtil.getLocalMinutesWithOffset($0.startTime, tzOffsetMin: $0.tzOffsetMin, timeZone: timeZone))
    }
    let wakeMins = valid.map {
        Double(TimeUtil.getLocalMinutesWithOffset($0.endTime, tzOffsetMin: $0.tzOffsetMin, timeZone: timeZone))
    }

    let bedStats = circularStdMin(bedMins)
    let wakeStats = circularStdMin(wakeMins)
    let avgStdMin = jsRoundInt(Double(bedStats.stdMin + wakeStats.stdMin) / 2)
    let score = jsRoundInt(max(0.0, min(100.0, 100 * exp(-pow(Double(avgStdMin) / 75, 1.5)))))
    let status: SleepRegularityStatus =
        avgStdMin <= 30 ? .consistent : (avgStdMin <= 60 ? .moderate : .irregular)

    // Social Jetlag: weekend (Sat/Sun wake date) vs. weekday (Mon–Fri wake date) sleep midpoint.
    var weekdayMids: [Double] = []
    var weekendMids: [Double] = []
    for n in valid {
        let midEpoch = jsRoundInt(Double(n.startTime + n.endTime) / 2)
        let midMin = Double(
            TimeUtil.getLocalMinutesWithOffset(midEpoch, tzOffsetMin: n.tzOffsetMin, timeZone: timeZone)
        )
        guard let dow = isoWeekdayUTC(n.date) else { continue }
        if dow == 0 || dow == 6 {
            weekendMids.append(midMin)
        } else {
            weekdayMids.append(midMin)
        }
    }
    let socialJetlagMin: Int? =
        weekdayMids.count >= 2 && weekendMids.count >= 1
        ? jsRoundInt(abs(wrappedDiffMin(circularMeanMin(weekendMids), circularMeanMin(weekdayMids))))
        : nil

    return SleepRegularityResult(
        score: score,
        bedtimeStdMin: bedStats.stdMin,
        wakeTimeStdMin: wakeStats.stdMin,
        avgStdMin: avgStdMin,
        avgBedtimeMin: bedStats.meanMin,
        avgWakeTimeMin: wakeStats.meanMin,
        socialJetlagMin: socialJetlagMin,
        sampleDays: valid.count,
        status: status
    )
}

/// `YYYY-MM-DD` 的 UTC 星期（0=周日，6=周六），等价 `new Date(Date.UTC(y, m-1, d)).getUTCDay()`。
private func isoWeekdayUTC(_ isoDate: String) -> Int? {
    let parts = isoDate.split(separator: "-", omittingEmptySubsequences: false)
    guard parts.count == 3,
          let y = Int(parts[0]),
          let m = Int(parts[1]),
          let d = Int(parts[2]),
          y != 0,
          m != 0,
          d != 0 else {
        return nil
    }
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0)!
    var comps = DateComponents()
    comps.year = y
    comps.month = m
    comps.day = d
    guard let date = cal.date(from: comps) else { return nil }
    let weekday = cal.component(.weekday, from: date)
    return ((weekday - 1) % 7 + 7) % 7
}

/// 被动心率样本的最小 15 分钟平滑分箱。`medianOf` 供 Int（原始 bpm）与 Double（平滑中位）复用。
private func medianOfInts(_ vals: [Int]) -> Double {
    let sorted = vals.sorted()
    let mid = sorted.count / 2
    return sorted.count % 2 == 1 ? Double(sorted[mid]) : Double(sorted[mid - 1] + sorted[mid]) / 2
}

private func medianOfDoubles(_ vals: [Double]) -> Double {
    let sorted = vals.sorted()
    let mid = sorted.count / 2
    return sorted.count % 2 == 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2
}

/// 评估主夜间睡眠窗内的夜间心率下降时机（`calculateOvernightHrDip`）。
/// 需要 ≥ 12 个有效样本、≥ 4 个分箱、覆盖 ≥ 50% 睡眠跨度且前后半段各有 ≥ 2 个分箱。
func calculateOvernightHrDip(
    hrSamples: [HeartRateSample],
    sleepStartSec: Int,
    sleepEndSec: Int
) -> OvernightHrDipResult? {
    let spanSec = sleepEndSec - sleepStartSec
    if spanSec < 3 * 3600 {
        return nil
    }

    let inWindow = hrSamples.filter { s in
        s.timestamp >= sleepStartSec && s.timestamp <= sleepEndSec && s.bpm >= 25 && s.bpm <= 220
    }
    if inWindow.count < 12 { return nil }

    let BIN_SEC = 15 * 60
    let numBins = max(1, Int(ceil(Double(spanSec) / Double(BIN_SEC))))
    var bins: [Int: [Int]] = [:]
    for s in inWindow {
        let idx = min(numBins - 1, (s.timestamp - sleepStartSec) / BIN_SEC)
        bins[idx, default: []].append(s.bpm)
    }
    if bins.count < 4 { return nil }

    let binIndices = bins.keys.sorted()
    let occupiedSec = bins.count * BIN_SEC
    if Double(occupiedSec) < Double(spanSec) * 0.5 { return nil }

    let midBin = Double(numBins) / 2
    var firstHalfBins = 0
    var secondHalfBins = 0
    for idx in binIndices {
        if Double(idx) < midBin { firstHalfBins += 1 } else { secondHalfBins += 1 }
    }
    let earliestBin = binIndices[0]
    let latestBin = binIndices[binIndices.count - 1]
    if firstHalfBins < 2 ||
        secondHalfBins < 2 ||
        Double(earliestBin) > floor(Double(numBins - 1) * 0.35) ||
        Double(latestBin) < ceil(Double(numBins - 1) * 0.65) {
        return nil
    }

    var rawMedians: [Int: Double] = [:]
    for idx in binIndices {
        rawMedians[idx] = medianOfInts(bins[idx] ?? [])
    }

    var bestBin = binIndices[0]
    var bestBpm = Double.infinity
    for i in 0..<binIndices.count {
        let idx = binIndices[i]
        let vals = bins[idx] ?? []
        var smoothed = rawMedians[idx] ?? Double.infinity
        // In 10-30 min periodic monitoring modes, a bin can hold a single sample; apply a 3-bin
        // running median across nearest populated neighbors (within ±2 bins = ±30 min).
        if vals.count < 2 {
            var neighbors: [Double] = [smoothed]
            let prevIdx: Int? = i > 0 ? binIndices[i - 1] : nil
            let nextIdx: Int? = i + 1 < binIndices.count ? binIndices[i + 1] : nil
            let hasPrev = prevIdx != nil && idx - (prevIdx ?? idx) <= 2
            let hasNext = nextIdx != nil && (nextIdx ?? idx) - idx <= 2
            if hasPrev, let p = prevIdx {
                neighbors.append(rawMedians[p] ?? Double.infinity)
            }
            if hasNext, let n = nextIdx {
                neighbors.append(rawMedians[n] ?? Double.infinity)
            }
            if neighbors.count == 2 {
                if hasPrev && i >= 2 && idx - binIndices[i - 2] <= 4 {
                    neighbors.append(rawMedians[binIndices[i - 2]] ?? Double.infinity)
                } else if hasNext && i + 2 < binIndices.count && binIndices[i + 2] - idx <= 4 {
                    neighbors.append(rawMedians[binIndices[i + 2]] ?? Double.infinity)
                }
            }
            if neighbors.count >= 3 {
                smoothed = medianOfDoubles(neighbors)
            } else if neighbors.count == 2 {
                smoothed = max(neighbors[0], neighbors[1])
            } else {
                continue
            }
        }
        if smoothed < bestBpm {
            bestBpm = smoothed
            bestBin = idx
        }
    }
    if !bestBpm.isFinite { return nil }

    let binStart = sleepStartSec + bestBin * BIN_SEC
    let binEnd = min(sleepEndSec, binStart + BIN_SEC)
    let nadirTimestamp = jsRoundInt(Double(binStart + binEnd) / 2)
    let nadirPct = clamp(
        jsRoundInt((Double(nadirTimestamp - sleepStartSec) / Double(spanSec)) * 100),
        0,
        100
    )
    let status: OvernightHrDipStatus =
        nadirPct <= 50 ? .early : (nadirPct <= 75 ? .mid : .late)

    return OvernightHrDipResult(
        nadirBpm: jsRoundInt(bestBpm),
        nadirTimestamp: nadirTimestamp,
        nadirPct: nadirPct,
        status: status
    )
}

/// 行时长之和与墙钟并集时长的较小值（分钟，`clipOverlappingDurationMin`）。
func clipOverlappingDurationMin(_ rows: [StoredSleepRow]) -> Int {
    let rawSum = rows.reduce(0) { $0 + $1.session.durationMin }
    let wallUnionMin = jsRoundInt(
        Double(Dedupe.mergedIntervalSec(rows.map {
            TimeInterval(start: $0.session.startTime, end: $0.session.endTime)
        })) / 60
    )
    return wallUnionMin > 0 ? min(rawSum, wallUnionMin) : rawSum
}

private func extractLatestTzOffset(_ rows: [StoredSleepRow]) -> Int? {
    if rows.isEmpty { return nil }
    let ordered = rows.enumerated().sorted { a, b in
        a.element.session.endTime != b.element.session.endTime
            ? a.element.session.endTime < b.element.session.endTime
            : a.offset < b.offset
    }.map { $0.element }
    for i in stride(from: ordered.count - 1, through: 0, by: -1) {
        if let tz = ordered[i].session.tzOffsetMin, TimeUtil.isValidTzOffsetMin(tz) {
            return tz
        }
    }
    return nil
}

private func summarizeNapEpisodes(_ episodes: [[StoredSleepRow]]) -> [SleepNapSummary] {
    episodes.map { ep -> SleepNapSummary in
        let startTime = ep.map { $0.session.startTime }.min() ?? 0
        let endTime = ep.map { $0.session.endTime }.max() ?? 0
        let durationMin = clipOverlappingDurationMin(ep)
        let tzOffsetMin = extractLatestTzOffset(ep)
        return SleepNapSummary(
            startTime: startTime,
            endTime: endTime,
            durationMin: durationMin,
            tzOffsetMin: tzOffsetMin
        )
    }
    .filter { $0.durationMin > 0 && $0.endTime > $0.startTime }
    .enumerated()
    .sorted { a, b in
        a.element.startTime != b.element.startTime
            ? a.element.startTime < b.element.startTime
            : a.offset < b.offset
    }
    .map { $0.element }
}

/// 评估单夜睡眠质量（0–100）：时长相对睡眠需求（70%）、恢复性深睡+REM 分期（20%）、
/// Ohayon et al.（2017）连续性（10%）并叠加时长锚定上限（`calculateSleepAnalysis`）。
func calculateSleepAnalysis(
    sessions: [StoredSleepRow],
    baseNeedMin: Int = 450,
    priorSleepDeficitMin: Double = 0,
    priorStrainPct: Double = 0
) -> SleepAnalysisResult {
    let sleepNeedMin = calculateSleepNeed(
        baseNeedMin: baseNeedMin,
        priorSleepDeficitMin: priorSleepDeficitMin,
        priorStrainPct: priorStrainPct
    )

    if sessions.isEmpty {
        return SleepAnalysisResult(
            score: nil,
            hasOvernight: false,
            durationMin: 0,
            primaryDurationMin: 0,
            napMin: 0,
            napCreditMin: 0,
            naps: [],
            bedtimeTs: nil,
            wakeTimeTs: nil,
            tzOffsetMin: nil,
            baseSleepNeedMin: baseNeedMin,
            sleepNeedMin: sleepNeedMin,
            efficiency: 0,
            deepMin: 0,
            lightMin: 0,
            remMin: 0,
            awakeMin: 0,
            restorativePct: 0,
            debtMin: sleepNeedMin,
            sleepLatencyMin: nil,
            awakeningsCount: nil,
            breathRate: nil,
            breathQuality: nil,
            breathRateBaseline: nil,
            breathStatus: nil,
            regularity: nil,
            hrDip: nil
        )
    }

    let deduped = dedupeStoredSleepRows(sessions)
    let durationMin = clipOverlappingDurationMin(deduped)
    let episodes = groupSleepEpisodes(deduped)
    let overnightEpisodes = episodes.enumerated()
        .map { item in (idx: item.offset, ep: item.element, totalMin: clipOverlappingDurationMin(item.element)) }
        .filter { $0.totalMin >= 180 }
        .sorted { a, b in a.totalMin != b.totalMin ? a.totalMin > b.totalMin : a.idx < b.idx }
    let hasOvernight = !overnightEpisodes.isEmpty
    // Align with dashboard's primary overnight episode: only the longest >= 3h episode is primary.
    let primaryIdx: Int? = hasOvernight ? overnightEpisodes[0].idx : nil
    let primaryEpisode: [StoredSleepRow]? = hasOvernight ? overnightEpisodes[0].ep : nil
    let qualitySessions = primaryEpisode ?? deduped

    let primaryDurationMin = clipOverlappingDurationMin(qualitySessions)
    let napMin = hasOvernight ? max(0, durationMin - primaryDurationMin) : durationMin
    let napCreditMin = jsRoundInt(Double(napMin) * 0.35)
    let napEpisodes: [[StoredSleepRow]]
    if let pIdx = primaryIdx {
        napEpisodes = episodes.enumerated().filter { $0.offset != pIdx }.map { $0.element }
    } else {
        napEpisodes = episodes
    }
    let naps = summarizeNapEpisodes(napEpisodes)
    // Naps help trim sleep debt (~35% effective credit) without inflating overnight sleep score.
    let effectiveDurationMin = hasOvernight ? primaryDurationMin + napCreditMin : durationMin

    let deepMin = qualitySessions.reduce(0) { $0 + $1.session.deepMin }
    let lightMin = qualitySessions.reduce(0) { $0 + $1.session.lightMin }
    let remMin = qualitySessions.reduce(0) { $0 + $1.session.remMin }
    let segmentAwakeMin = qualitySessions.reduce(0) { $0 + $1.session.awakeMin }

    // Include inter-segment awake gaps in split overnight episodes so awakeMin, efficiency,
    // and continuityScore match the awake gap rendered in the hypnogram.
    var splitGapAwakeMin = 0
    var splitGapCount = 0
    if let primaryEpisode = primaryEpisode, primaryEpisode.count > 1 {
        let ordered = primaryEpisode.enumerated().sorted { a, b in
            a.element.session.startTime != b.element.session.startTime
                ? a.element.session.startTime < b.element.session.startTime
                : a.offset < b.offset
        }.map { $0.element }
        for i in 1..<ordered.count {
            let gapSec = ordered[i].session.startTime - ordered[i - 1].session.endTime
            if gapSec >= 60 {
                splitGapAwakeMin += jsRoundInt(Double(gapSec) / 60)
                splitGapCount += 1
            }
        }
    }
    let awakeMin = segmentAwakeMin + splitGapAwakeMin
    let sleepLatencyMin = extractSleepLatencyMin(qualitySessions)
    let awakeningsCount = countWasoAwakenings(
        qualitySessions,
        awakeMin: awakeMin,
        splitGapCount: splitGapCount
    )
    let breath = extractEpisodeBreathMetrics(qualitySessions)
    let breathEval = evaluateBreathStatus(
        breathRate: breath.breathRate,
        breathQuality: breath.breathQuality
    )

    var weightedEff = 0
    if primaryDurationMin > 0 {
        if splitGapAwakeMin > 0 {
            let inSegmentAwake = qualitySessions.reduce(0) { acc, s -> Int in
                let dur = s.session.durationMin
                let eff = s.session.efficiency
                let effAwake =
                    eff > 0 && eff < 100
                    ? jsRoundInt((Double(dur) * Double(100 - eff)) / Double(eff))
                    : 0
                return acc + max(s.session.awakeMin, effAwake)
            }
            let totalBedMin = primaryDurationMin + inSegmentAwake + splitGapAwakeMin
            weightedEff = max(
                0,
                min(100, jsRoundInt((Double(primaryDurationMin) / Double(totalBedMin)) * 100))
            )
        } else {
            let rawDurSum = qualitySessions.reduce(0) { $0 + max(0, $1.session.durationMin) }
            if rawDurSum > 0 {
                let weightedSum = qualitySessions.reduce(0.0) { acc, s in
                    acc + Double(s.session.efficiency) * Double(max(0, s.session.durationMin))
                }
                weightedEff = max(0, min(100, jsRoundInt(weightedSum / Double(rawDurSum))))
            } else {
                weightedEff = 0
            }
        }
    }

    let restorativeMin = deepMin + remMin
    let stagedMin = deepMin + lightMin + remMin
    let restorativePct: Int
    if stagedMin > 0 {
        restorativePct = jsRoundInt((Double(restorativeMin) / Double(stagedMin)) * 100)
    } else if primaryDurationMin > 0 {
        restorativePct = jsRoundInt((Double(restorativeMin) / Double(primaryDurationMin)) * 100)
    } else {
        restorativePct = 0
    }

    // Nap-only days (no overnight sleep >= 3h) keep `score: nil` so they never force a RED Recovery.
    if !hasOvernight {
        return SleepAnalysisResult(
            score: nil,
            hasOvernight: false,
            durationMin: durationMin,
            primaryDurationMin: 0,
            napMin: durationMin,
            napCreditMin: napCreditMin,
            naps: naps,
            bedtimeTs: nil,
            wakeTimeTs: nil,
            tzOffsetMin: extractLatestTzOffset(deduped),
            baseSleepNeedMin: baseNeedMin,
            sleepNeedMin: sleepNeedMin,
            efficiency: weightedEff,
            deepMin: deepMin,
            lightMin: lightMin,
            remMin: remMin,
            awakeMin: awakeMin,
            restorativePct: restorativePct,
            debtMin: max(0, sleepNeedMin - napCreditMin),
            sleepLatencyMin: sleepLatencyMin,
            awakeningsCount: awakeningsCount,
            breathRate: breath.breathRate,
            breathQuality: breath.breathQuality,
            breathRateBaseline: breathEval.breathRateBaseline,
            breathStatus: breathEval.breathStatus,
            regularity: nil,
            hrDip: nil
        )
    }

    // Component 1 (70%): Effective duration achieved vs Sleep Need
    let durationRatio = min(1.0, Double(effectiveDurationMin) / Double(max(180, sleepNeedMin)))
    let durationScore = pow(durationRatio, 1.85) * 100

    // Component 2 (20%): Restorative Deep (~20%) + REM (~23%) against actual staged sleep
    let hasStages = stagedMin > 0
    let deepScore = min(100.0, (Double(deepMin) / max(1.0, Double(stagedMin) * 0.2)) * 100)
    let remScore = min(100.0, (Double(remMin) / max(1.0, Double(stagedMin) * 0.23)) * 100)
    let stageScore = hasStages ? deepScore * 0.5 + remScore * 0.5 : durationScore

    // Component 3 (10%): Continuity aligned with Ohayon et al. (2017) NSF sleep quality consensus
    let effBase = max(0.0, min(100.0, ((Double(weightedEff) - 75) / 20) * 100))
    let awakePenalty = min(20.0, max(0.0, Double(awakeMin - 20)) * 1.0)
    let solPenalty: Double
    if let sol = sleepLatencyMin {
        solPenalty = min(15.0, max(0.0, Double(sol - 30)) * 0.5)
    } else {
        solPenalty = 0
    }
    let awakeningPenalty: Double
    if let aw = awakeningsCount {
        awakeningPenalty = min(15.0, max(0.0, Double(aw - 1)) * 5)
    } else {
        awakeningPenalty = 0
    }
    let continuityScore = max(0.0, effBase - awakePenalty - solPenalty - awakeningPenalty)

    let rawScore = durationScore * 0.7 + stageScore * 0.2 + continuityScore * 0.1
    let durationCap = min(100.0, Double(jsRoundInt(durationRatio * 100 + 2)))
    let score = jsRoundInt(max(0.0, min(durationCap, rawScore)))
    let primary = primaryEpisode ?? []
    let bedtimeTs = primary.map { $0.session.startTime }.min() ?? 0
    let wakeTimeTs = primary.map { $0.session.endTime }.max() ?? 0
    let tzOffsetMin = extractLatestTzOffset(primary)

    return SleepAnalysisResult(
        score: score,
        hasOvernight: true,
        durationMin: durationMin,
        primaryDurationMin: primaryDurationMin,
        napMin: napMin,
        napCreditMin: napCreditMin,
        naps: naps,
        bedtimeTs: bedtimeTs,
        wakeTimeTs: wakeTimeTs,
        tzOffsetMin: tzOffsetMin,
        baseSleepNeedMin: baseNeedMin,
        sleepNeedMin: sleepNeedMin,
        efficiency: weightedEff,
        deepMin: deepMin,
        lightMin: lightMin,
        remMin: remMin,
        awakeMin: awakeMin,
        restorativePct: restorativePct,
        debtMin: max(0, sleepNeedMin - effectiveDurationMin),
        sleepLatencyMin: sleepLatencyMin,
        awakeningsCount: awakeningsCount,
        breathRate: breath.breathRate,
        breathQuality: breath.breathQuality,
        breathRateBaseline: breathEval.breathRateBaseline,
        breathStatus: breathEval.breathStatus,
        regularity: nil,
        hrDip: nil
    )
}

/// 睡眠规律性输入单夜（对应参考 `calculateSleepRegularity` 的 `overnightNights` 元素）。
struct OvernightNight: Equatable {
    var date: String
    var startTime: Int
    var endTime: Int
    var tzOffsetMin: Int?

    init(date: String, startTime: Int, endTime: Int, tzOffsetMin: Int? = nil) {
        self.date = date
        self.startTime = startTime
        self.endTime = endTime
        self.tzOffsetMin = tzOffsetMin
    }
}
