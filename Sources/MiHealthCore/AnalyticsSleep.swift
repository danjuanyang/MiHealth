import Foundation

/// 与原项目 `packages/core/src/analytics/sleep.ts` 逐行对应。

public enum BreathStatus: String, Sendable, Equatable, Codable {
    case normal
    case elevated
    case low
    case watch
}

public enum SleepRegularityStatus: String, Sendable, Equatable, Codable {
    case consistent
    case moderate
    case irregular
}

public enum OvernightHrDipStatus: String, Sendable, Equatable, Codable {
    case early
    case mid
    case late
}

public struct SleepNapSummary: Sendable, Equatable, Codable {
    /// 该日间/次要小睡开始的 epoch 秒。
    public var startTime: Int
    /// 该日间/次要小睡结束的 epoch 秒。
    public var endTime: Int
    /// 该小睡的入睡时长（分钟）。
    public var durationMin: Int
    /// 手环/云端上报的 UTC 偏移（分钟）。
    public var tzOffsetMin: Int?

    public init(startTime: Int, endTime: Int, durationMin: Int, tzOffsetMin: Int? = nil) {
        self.startTime = startTime
        self.endTime = endTime
        self.durationMin = durationMin
        self.tzOffsetMin = tzOffsetMin
    }
}

public struct OvernightHrDipResult: Sendable, Equatable, Codable {
    /// 主夜间睡眠窗口内 15 分钟平滑后的最低心率（bpm）。
    public var nadirBpm: Int
    /// 最低心率所在分箱中点的 epoch 秒。
    public var nadirTimestamp: Int
    /// 夜间心率谷值在整段睡眠中的位置（0–100%）。
    public var nadirPct: Int
    /// 恢复曲线分类：early（<= 50%）、mid（51–75%）、late（> 75%）。
    public var status: OvernightHrDipStatus

    public init(nadirBpm: Int, nadirTimestamp: Int, nadirPct: Int, status: OvernightHrDipStatus) {
        self.nadirBpm = nadirBpm
        self.nadirTimestamp = nadirTimestamp
        self.nadirPct = nadirPct
        self.status = status
    }
}

public struct SleepRegularityResult: Sendable, Equatable, Codable {
    /// 由入睡/起床时间的环形波动推导的 0–100 一致性指数。
    public var score: Int
    /// 近期各晚入睡时间的样本标准差（分钟）。
    public var bedtimeStdMin: Int
    /// 近期各晚起床时间的样本标准差（分钟）。
    public var wakeTimeStdMin: Int
    /// 入睡/起床波动的平均值（±分钟）。
    public var avgStdMin: Int
    /// 环形平均本地入睡时间（距本地零点的分钟数，0–1439）。
    public var avgBedtimeMin: Int
    /// 环形平均本地起床时间（距本地零点的分钟数，0–1439）。
    public var avgWakeTimeMin: Int
    /// 周末与工作日睡眠中点的绝对偏移（分钟）；工作日 >= 2 晚且周末 >= 1 晚时才有值。
    public var socialJetlagMin: Int?
    /// 参与计算的夜间睡眠段数（4–14）。
    public var sampleDays: Int
    public var status: SleepRegularityStatus

    public init(
        score: Int,
        bedtimeStdMin: Int,
        wakeTimeStdMin: Int,
        avgStdMin: Int,
        avgBedtimeMin: Int,
        avgWakeTimeMin: Int,
        socialJetlagMin: Int?,
        sampleDays: Int,
        status: SleepRegularityStatus
    ) {
        self.score = score
        self.bedtimeStdMin = bedtimeStdMin
        self.wakeTimeStdMin = wakeTimeStdMin
        self.avgStdMin = avgStdMin
        self.avgBedtimeMin = avgBedtimeMin
        self.avgWakeTimeMin = avgWakeTimeMin
        self.socialJetlagMin = socialJetlagMin
        self.sampleDays = sampleDays
        self.status = status
    }
}

/// 规律性计算的输入：每晚一条（日期 + 起止 epoch + 记录时区偏移）。
public struct SleepRegularityNight: Sendable, Equatable, Codable {
    public var date: String
    public var startTime: Int
    public var endTime: Int
    public var tzOffsetMin: Int?

    public init(date: String, startTime: Int, endTime: Int, tzOffsetMin: Int? = nil) {
        self.date = date
        self.startTime = startTime
        self.endTime = endTime
        self.tzOffsetMin = tzOffsetMin
    }
}

public struct BreathEvaluation: Sendable, Equatable, Codable {
    public var breathRateBaseline: Double?
    public var breathStatus: BreathStatus?

    public init(breathRateBaseline: Double?, breathStatus: BreathStatus?) {
        self.breathRateBaseline = breathRateBaseline
        self.breathStatus = breathStatus
    }
}

public struct SleepAnalysisResult: Sendable, Equatable, Codable {
    public var score: Int?
    public var hasOvernight: Bool
    public var durationMin: Int
    /// 主夜间睡眠的入睡时长（分钟）；仅有小睡的日子为 0。
    public var primaryDurationMin: Int
    /// 日间/次要小睡总时长（分钟）；没有时为 0。
    public var napMin: Int
    /// 小睡折算的睡眠债抵扣（约 `napMin` 的 35%，分钟）。
    public var napCreditMin: Int
    /// 当天按时间排序的次要/日间小睡段。
    public var naps: [SleepNapSummary]
    /// 主夜间入睡时间戳（epoch 秒）；`hasOvernight` 为 true 时有值。
    public var bedtimeTs: Int?
    /// 主夜间起床时间戳（epoch 秒）；`hasOvernight` 为 true 时有值。
    public var wakeTimeTs: Int?
    /// 跨时区显示用的记录 UTC 偏移（分钟）。
    public var tzOffsetMin: Int?
    public var baseSleepNeedMin: Int
    public var sleepNeedMin: Int
    public var efficiency: Int
    public var deepMin: Int
    public var lightMin: Int
    public var remMin: Int
    public var awakeMin: Int
    public var restorativePct: Int
    public var debtMin: Int
    /// 入睡潜伏期（在床时间到入睡的分钟数），手环上报时才有值。
    public var sleepLatencyMin: Int?
    /// 主夜间睡眠中的入睡后觉醒（WASO）次数。
    public var awakeningsCount: Int?
    /// 夜间平均呼吸频率（次/分），手环上报时才有值。
    public var breathRate: Double?
    /// 夜间呼吸质量分（1–100），手环上报时才有值。
    public var breathQuality: Int?
    /// 60 天滚动个人呼吸频率基线（次/分）。
    public var breathRateBaseline: Double?
    /// 呼吸趋势/质量状态。
    public var breathStatus: BreathStatus?
    /// 7–14 天滚动睡眠规律性与社交时差摘要。
    public var regularity: SleepRegularityResult?
    /// 夜间心率谷值时刻（连续夜间心率覆盖主睡眠窗口时才有值）。
    public var hrDip: OvernightHrDipResult?

    public init(
        score: Int?,
        hasOvernight: Bool,
        durationMin: Int,
        primaryDurationMin: Int,
        napMin: Int,
        napCreditMin: Int,
        naps: [SleepNapSummary],
        bedtimeTs: Int?,
        wakeTimeTs: Int?,
        tzOffsetMin: Int?,
        baseSleepNeedMin: Int,
        sleepNeedMin: Int,
        efficiency: Int,
        deepMin: Int,
        lightMin: Int,
        remMin: Int,
        awakeMin: Int,
        restorativePct: Int,
        debtMin: Int,
        sleepLatencyMin: Int?,
        awakeningsCount: Int?,
        breathRate: Double?,
        breathQuality: Int?,
        breathRateBaseline: Double?,
        breathStatus: BreathStatus?,
        regularity: SleepRegularityResult? = nil,
        hrDip: OvernightHrDipResult? = nil
    ) {
        self.score = score
        self.hasOvernight = hasOvernight
        self.durationMin = durationMin
        self.primaryDurationMin = primaryDurationMin
        self.napMin = napMin
        self.napCreditMin = napCreditMin
        self.naps = naps
        self.bedtimeTs = bedtimeTs
        self.wakeTimeTs = wakeTimeTs
        self.tzOffsetMin = tzOffsetMin
        self.baseSleepNeedMin = baseSleepNeedMin
        self.sleepNeedMin = sleepNeedMin
        self.efficiency = efficiency
        self.deepMin = deepMin
        self.lightMin = lightMin
        self.remMin = remMin
        self.awakeMin = awakeMin
        self.restorativePct = restorativePct
        self.debtMin = debtMin
        self.sleepLatencyMin = sleepLatencyMin
        self.awakeningsCount = awakeningsCount
        self.breathRate = breathRate
        self.breathQuality = breathQuality
        self.breathRateBaseline = breathRateBaseline
        self.breathStatus = breathStatus
        self.regularity = regularity
        self.hrDip = hrDip
    }
}

public enum SleepAnalytics {
    private static let splitNightMaxGapSec = 2 * 3600
    private static let splitNightMaxTotalGapSec = 2 * 3600
    private static let longOvernightMin = 360
    private static let shortNapMaxMin = 90
    private static let shortNapMergeMaxGapSec = 60 * 60
    private static let maxSolMin = 240

    /// 对重叠的已入库睡眠行去重（例如跨次同步产生的 `sleep` 与 `watch_night_sleep`，
    /// 起始时间略有偏移），同时把 HRV、平均心率与分期从重叠的供体行合并进质量最高的一行。
    public static func dedupeStoredSleepRows(_ sessions: [StoredSleepRow]) -> [StoredSleepRow] {
        dedupeSleepRecords(sessions)
    }

    /// 把间隔 <= 2 小时的连续睡眠段归并为一个睡眠事件，使被切分的整夜睡眠
    /// （例如 160 分钟 + 清醒 30 分钟 + 270 分钟）按一次夜间睡眠评估，
    /// 而不是把较短的一半当作日间小睡打折；同时防止小睡传递式串联，
    /// 并避免把傍晚/清晨的短小睡并入完整一夜。
    public static func groupSleepEpisodes(_ sessions: [StoredSleepRow]) -> [[StoredSleepRow]] {
        let deduped = dedupeStoredSleepRows(sessions)
        var episodes: [[StoredSleepRow]] = []
        var episodeTotalGapSec: [Int] = []

        for s in deduped {
            guard let lastIdx = episodes.indices.last else {
                episodes.append([s])
                episodeTotalGapSec.append(0)
                continue
            }
            let lastEp = episodes[lastIdx]
            let lastEnd = lastEp.map(\.endTime).max() ?? 0
            let gapSec = max(0, s.startTime - lastEnd)
            let prevDurationMin = lastEp.reduce(0) { $0 + $1.durationMin }
            let isShortWithLongOvernight =
                gapSec > shortNapMergeMaxGapSec &&
                ((prevDurationMin < shortNapMaxMin && s.durationMin >= longOvernightMin) ||
                 (prevDurationMin >= longOvernightMin && s.durationMin < shortNapMaxMin))
            let nextTotalGap = episodeTotalGapSec[lastIdx] + gapSec

            if gapSec <= splitNightMaxGapSec,
               nextTotalGap <= splitNightMaxTotalGapSec,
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

    /// 基于基础目标、既往睡眠债与前一日心血管应变（Process S 稳态）计算动态睡眠需求。
    public static func calculateSleepNeed(
        baseNeedMin: Int,
        priorSleepDeficitMin: Double = 0,
        priorStrainPct: Double = 0
    ) -> Int {
        let debtAdd = max(0, min(90, JsMath.roundInt(priorSleepDeficitMin * 0.4)))
        let strainAdd = priorStrainPct > 40
            ? min(45, JsMath.roundInt(((priorStrainPct - 40) / 60) * 45))
            : 0
        return baseNeedMin + debtAdd + strainAdd
    }

    static func extractSleepLatencyMin(_ episode: [StoredSleepRow]) -> Int? {
        guard let first = episode.stableSorted(by: { $0.startTime < $1.startTime }).first else { return nil }
        guard let inBedStartTs = first.inBedStartTs,
              inBedStartTs > 0,
              inBedStartTs <= first.startTime else {
            return nil
        }
        let latMin = JsMath.roundInt(Double(first.startTime - inBedStartTs) / 60.0)
        return (latMin >= 0 && latMin <= maxSolMin) ? latMin : nil
    }

    static func countWasoAwakenings(
        _ episode: [StoredSleepRow],
        awakeMin: Int,
        splitGapCount: Int
    ) -> Int? {
        let ordered = episode.stableSorted { $0.startTime < $1.startTime }
        let rawStages = ordered.flatMap(\.stages).stableSorted { $0.startTime < $1.startTime }
        if rawStages.isEmpty {
            if splitGapCount > 0 { return splitGapCount }
            return awakeMin == 0 ? 0 : nil
        }

        // 合并分期，并把 >= 60 秒的分段间隙补成 stage 5（清醒）。
        var merged: [SleepStage] = [rawStages[0]]
        for i in 1..<rawStages.count {
            let prev = merged[merged.count - 1]
            let curr = rawStages[i]
            if curr.startTime - prev.endTime >= 60 {
                merged.append(SleepStage(startTime: prev.endTime, endTime: curr.startTime, stage: 5))
            }
            merged.append(curr)
        }

        let firstSleepIdx = merged.firstIndex { $0.stage != 5 }
        var lastSleepIdx = -1
        var scan = merged.count - 1
        while scan >= 0 {
            if merged[scan].stage != 5 {
                lastSleepIdx = scan
                break
            }
            scan -= 1
        }
        guard let firstSleepIdx, lastSleepIdx > firstSleepIdx else {
            return splitGapCount
        }

        var bouts = 0
        var boutStart = -1
        var boutEnd = -1
        func flushBout() {
            if boutStart >= 0 && boutEnd - boutStart >= 60 { bouts += 1 }
            boutStart = -1
            boutEnd = -1
        }

        var i = firstSleepIdx + 1
        while i < lastSleepIdx {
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
            i += 1
        }
        flushBout()

        return max(bouts, splitGapCount)
    }

    static func extractEpisodeBreathMetrics(
        _ episode: [StoredSleepRow]
    ) -> (breathRate: Double?, breathQuality: Int?) {
        let withRate = episode.filter { s in
            guard let rate = s.breathRate else { return false }
            return rate.isFinite && rate >= 6 && rate <= 40
        }
        var breathRate: Double?
        if !withRate.isEmpty {
            let wSum = withRate.reduce(0.0) { $0 + Double(max(1, $1.durationMin)) }
            let val = withRate.reduce(0.0) { $0 + ($1.breathRate ?? 0) * Double(max(1, $1.durationMin)) } / wSum
            breathRate = JsMath.round1(val)
        }

        let withQuality = episode.filter { s in
            guard let quality = s.breathQuality else { return false }
            return quality >= 1 && quality <= 100
        }
        var breathQuality: Int?
        if !withQuality.isEmpty {
            let wSum = withQuality.reduce(0.0) { $0 + Double(max(1, $1.durationMin)) }
            let val = withQuality.reduce(0.0) { $0 + Double($1.breathQuality ?? 0) * Double(max(1, $1.durationMin)) } / wSum
            breathQuality = JsMath.roundInt(val)
        }

        return (breathRate, breathQuality)
    }

    /// 用成人正常呼吸频率区间（12–20 次/分）与可选的 60 天个人呼吸基线评估夜间呼吸。
    public static func evaluateBreathStatus(
        _ breathRate: Double?,
        _ breathQuality: Int?,
        baselineBreathRates: [Double] = []
    ) -> BreathEvaluation {
        let validBase = baselineBreathRates.filter { $0.isFinite && $0 >= 6 && $0 <= 40 }
        let stats: BaselineStats? = validBase.count >= 3 ? computeBaselineStats(validBase, minStd: 1.0) : nil
        let breathRateBaseline: Double? = stats.map { JsMath.round1($0.mean) }

        if breathRate == nil && breathQuality == nil {
            return BreathEvaluation(breathRateBaseline: breathRateBaseline, breathStatus: nil)
        }
        if let breathRate, breathRate < 10 {
            return BreathEvaluation(breathRateBaseline: breathRateBaseline, breathStatus: .low)
        }

        // z 分数只在个人基线样本 >= 7 天时启用，避免稀疏历史产生噪声判定。
        var zAndDelta: (z: Double, delta: Double)?
        if let breathRate, let stats, validBase.count >= 7 {
            zAndDelta = ((breathRate - stats.mean) / stats.std, breathRate - stats.mean)
        }

        if let breathRate {
            let elevatedByZ = zAndDelta.map { $0.z >= 2.0 && $0.delta >= 2.0 } ?? false
            if breathRate >= 21 || elevatedByZ {
                return BreathEvaluation(breathRateBaseline: breathRateBaseline, breathStatus: .elevated)
            }
        }

        let qualityWatch = breathQuality.map { $0 < 70 } ?? false
        var rateWatch = false
        if let breathRate {
            let watchByZ = zAndDelta.map { $0.z >= 1.5 && $0.delta >= 1.5 } ?? false
            rateWatch = breathRate >= 20 || watchByZ
        }
        if qualityWatch || rateWatch {
            return BreathEvaluation(breathRateBaseline: breathRateBaseline, breathStatus: .watch)
        }

        return BreathEvaluation(breathRateBaseline: breathRateBaseline, breathStatus: .normal)
    }

    static func circularMeanMin(_ minutesList: [Double]) -> Double {
        let twoPi = Double.pi * 2
        var sinSum = 0.0
        var cosSum = 0.0
        for m in minutesList {
            let theta = (m / 1440.0) * twoPi
            sinSum += sin(theta)
            cosSum += cos(theta)
        }
        let count = Double(minutesList.count)
        var angle = atan2(sinSum / count, cosSum / count)
        if angle < 0 { angle += twoPi }
        return ((angle / twoPi) * 1440.0).truncatingRemainder(dividingBy: 1440.0)
    }

    static func wrappedDiffMin(_ a: Double, _ b: Double) -> Double {
        var d = (a - b).truncatingRemainder(dividingBy: 1440.0)
        d = (d + 1440.0).truncatingRemainder(dividingBy: 1440.0)
        if d > 720 { d -= 1440 }
        return d
    }

    private static func normalizedMinutes(_ value: Double) -> Int {
        let rounded = JsMath.roundInt(value)
        return ((rounded % 1440) + 1440) % 1440
    }

    static func circularStdMin(_ minutesList: [Double]) -> (meanMin: Int, stdMin: Int) {
        let meanMin = circularMeanMin(minutesList)
        if minutesList.count < 2 {
            return (normalizedMinutes(meanMin), 0)
        }
        let sqSum = minutesList.reduce(0.0) { acc, m in
            let diff = wrappedDiffMin(m, meanMin)
            return acc + diff * diff
        }
        let stdMin = (sqSum / Double(minutesList.count - 1)).squareRoot()
        return (normalizedMinutes(meanMin), JsMath.roundInt(stdMin))
    }

    /// 等价于 `date.split('-').map(Number)` 后解构出前三个分量；
    /// 任一分量不是有限数字（JS 中为 NaN）时返回 nil。
    static func jsDateParts(_ date: String) -> (y: Int, m: Int, d: Int)? {
        let parts = date.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count >= 3 else { return nil }
        guard let y = jsNumberToInt(parts[0]),
              let m = jsNumberToInt(parts[1]),
              let d = jsNumberToInt(parts[2]) else {
            return nil
        }
        return (y, m, d)
    }

    /// 近似 `Number(text)` 的整数语义：空串为 0、纯整数直接解析、可表示的整数值浮点也接受，
    /// 其余（NaN / Infinity / 非数字）返回 nil。
    static func jsNumberToInt(_ text: Substring) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return 0 }
        if let value = Int(trimmed) { return value }
        if let value = Double(trimmed), value.isFinite, value == value.rounded(), abs(value) < 9.0e15 {
            return Int(value)
        }
        return nil
    }

    /// 计算 7–14 天滚动睡眠规律性（入睡与起床时间的环形波动）与社交时差
    /// （周末与工作日睡眠中点的偏移）。每晚按其记录的本地时区（`tzOffsetMin`）评估，
    /// 使跨时区旅行不会人为抬高波动。至少需要 4 晚夜间睡眠，避免稀疏历史输出噪声估计。
    public static func calculateSleepRegularity(
        overnightNights: [SleepRegularityNight],
        timeZone: String
    ) -> SleepRegularityResult? {
        let validAll = overnightNights.filter { $0.endTime > $0.startTime }
        let valid = validAll.count > 14 ? Array(validAll.suffix(14)) : validAll
        if valid.count < 4 { return nil }

        let bedMins = valid.map {
            Double(TimeSupport.getLocalMinutesWithOffset(
                epochSec: $0.startTime,
                tzOffsetMin: $0.tzOffsetMin,
                timeZone: timeZone
            ))
        }
        let wakeMins = valid.map {
            Double(TimeSupport.getLocalMinutesWithOffset(
                epochSec: $0.endTime,
                tzOffsetMin: $0.tzOffsetMin,
                timeZone: timeZone
            ))
        }

        let bedStats = circularStdMin(bedMins)
        let wakeStats = circularStdMin(wakeMins)
        let avgStdMin = JsMath.roundInt((Double(bedStats.stdMin) + Double(wakeStats.stdMin)) / 2.0)
        let score = JsMath.roundInt(
            max(0.0, min(100.0, 100.0 * exp(-pow(Double(avgStdMin) / 75.0, 1.5))))
        )
        let status: SleepRegularityStatus =
            avgStdMin <= 30 ? .consistent : (avgStdMin <= 60 ? .moderate : .irregular)

        // 社交时差：周末（起床日为周六/周日）对比工作日（起床日为周一至周五）的睡眠中点。
        var weekdayMids: [Double] = []
        var weekendMids: [Double] = []
        for n in valid {
            let midEpoch = JsMath.roundInt((Double(n.startTime) + Double(n.endTime)) / 2.0)
            let midMin = Double(TimeSupport.getLocalMinutesWithOffset(
                epochSec: midEpoch,
                tzOffsetMin: n.tzOffsetMin,
                timeZone: timeZone
            ))
            guard let parts = jsDateParts(n.date), parts.y != 0, parts.m != 0, parts.d != 0 else { continue }
            let dow = TravelAnalytics.utcDayOfWeek(year: parts.y, month: parts.m, day: parts.d)
            if dow == 0 || dow == 6 {
                weekendMids.append(midMin)
            } else {
                weekdayMids.append(midMin)
            }
        }

        var socialJetlagMin: Int?
        if weekdayMids.count >= 2 && weekendMids.count >= 1 {
            socialJetlagMin = JsMath.roundInt(
                abs(wrappedDiffMin(circularMeanMin(weekendMids), circularMeanMin(weekdayMids)))
            )
        }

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

    private static func medianOf(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        let mid = sorted.count / 2
        if sorted.count % 2 == 1 { return sorted[mid] }
        return (sorted[mid - 1] + sorted[mid]) / 2.0
    }

    /// 评估主夜间睡眠窗口内的心率谷值时刻。
    /// 把样本平滑进 15 分钟分箱以忽略单点光学 PPG 骤降，要求 >= 12 个有效样本、
    /// >= 4 个分箱，且覆盖至少 50% 的睡眠跨度。
    ///
    /// 生理学解释：
    /// - `early`（谷值 <= 50%）：副交感神经迅速占优，恢复性「吊床」曲线；
    /// - `mid`（51–75%）：典型的夜间心率稳定；
    /// - `late`（> 75%）：心率恢复延迟（常见于晚餐过晚、饮酒或晚间高应变之后）。
    public static func calculateOvernightHrDip(
        hrSamples: [HeartRateSample],
        sleepStartSec: Int,
        sleepEndSec: Int
    ) -> OvernightHrDipResult? {
        let spanSec = sleepEndSec - sleepStartSec
        if spanSec < 3 * 3600 { return nil }

        let inWindow = hrSamples.filter { s in
            s.timestamp >= sleepStartSec && s.timestamp <= sleepEndSec && s.bpm >= 25 && s.bpm <= 220
        }
        if inWindow.count < 12 { return nil }

        let binSec = 15 * 60
        let numBins = max(1, Int(ceil(Double(spanSec) / Double(binSec))))
        var bins: [Int: [Double]] = [:]
        for s in inWindow {
            let idx = min(numBins - 1, (s.timestamp - sleepStartSec) / binSec)
            bins[idx, default: []].append(Double(s.bpm))
        }
        if bins.count < 4 { return nil }

        let binIndices = bins.keys.sorted()
        let occupiedSec = bins.count * binSec
        if Double(occupiedSec) < Double(spanSec) * 0.5 { return nil }

        // 要求心率覆盖睡眠窗口的前后两半，避免夜间没电或中途摘表（例如第 4–8 小时零样本）
        // 被误判为 `early`。
        let midBin = Double(numBins) / 2.0
        var firstHalfBins = 0
        var secondHalfBins = 0
        for idx in binIndices {
            if Double(idx) < midBin { firstHalfBins += 1 } else { secondHalfBins += 1 }
        }
        let earliestBin = binIndices[0]
        let latestBin = binIndices[binIndices.count - 1]
        if firstHalfBins < 2 ||
            secondHalfBins < 2 ||
            earliestBin > JsMath.floorInt(Double(numBins - 1) * 0.35) ||
            latestBin < Int(ceil(Double(numBins - 1) * 0.65)) {
            return nil
        }

        var rawMedians: [Int: Double] = [:]
        for idx in binIndices {
            rawMedians[idx] = medianOf(bins[idx] ?? [])
        }

        var bestBin = binIndices[0]
        var bestBpm = Double.infinity
        for i in 0..<binIndices.count {
            let idx = binIndices[i]
            let vals = bins[idx] ?? []
            var smoothed = rawMedians[idx] ?? 0
            // 在 10–30 分钟周期监测模式下，一个分箱可能只有单个样本；
            // 对最近的已填充邻居（±2 个分箱 = ±30 分钟）做 3 分箱滑动中位数，
            // 使边界、缺口边缘或 30 分钟采样节奏上的单点松动读数不会赢得谷值。
            if vals.count < 2 {
                var neighbors: [Double] = [smoothed]
                let prevIdx: Int? = i > 0 ? binIndices[i - 1] : nil
                let nextIdx: Int? = i + 1 < binIndices.count ? binIndices[i + 1] : nil
                let hasPrev = prevIdx != nil && idx - prevIdx! <= 2
                let hasNext = nextIdx != nil && nextIdx! - idx <= 2
                if hasPrev, let prevIdx, let value = rawMedians[prevIdx] { neighbors.append(value) }
                if hasNext, let nextIdx, let value = rawMedians[nextIdx] { neighbors.append(value) }
                if neighbors.count == 2 {
                    if hasPrev && i >= 2 && idx - binIndices[i - 2] <= 4 {
                        if let value = rawMedians[binIndices[i - 2]] { neighbors.append(value) }
                    } else if hasNext && i + 2 < binIndices.count && binIndices[i + 2] - idx <= 4 {
                        if let value = rawMedians[binIndices[i + 2]] { neighbors.append(value) }
                    }
                }
                if neighbors.count >= 3 {
                    smoothed = medianOf(neighbors)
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

        let binStart = sleepStartSec + bestBin * binSec
        let binEnd = min(sleepEndSec, binStart + binSec)
        let nadirTimestamp = JsMath.roundInt((Double(binStart) + Double(binEnd)) / 2.0)
        let nadirPct = max(
            0,
            min(100, JsMath.roundInt(Double(nadirTimestamp - sleepStartSec) / Double(spanSec) * 100.0))
        )
        let status: OvernightHrDipStatus = nadirPct <= 50 ? .early : (nadirPct <= 75 ? .mid : .late)

        return OvernightHrDipResult(
            nadirBpm: JsMath.roundInt(bestBpm),
            nadirTimestamp: nadirTimestamp,
            nadirPct: nadirPct,
            status: status
        )
    }

    public static func clipOverlappingDurationMin(_ rows: [StoredSleepRow]) -> Int {
        let rawSum = rows.reduce(0) { $0 + $1.durationMin }
        let wallUnionMin = JsMath.roundInt(
            Double(mergedIntervalSec(rows.map { TimeIntervalSec(start: $0.startTime, end: $0.endTime) })) / 60.0
        )
        return wallUnionMin > 0 ? min(rawSum, wallUnionMin) : rawSum
    }

    static func extractLatestTzOffset(_ rows: [StoredSleepRow]) -> Int? {
        if rows.isEmpty { return nil }
        let ordered = rows.stableSorted { $0.endTime < $1.endTime }
        var i = ordered.count - 1
        while i >= 0 {
            if let tz = ordered[i].tzOffsetMin, TimeSupport.isValidTzOffsetMin(tz) {
                return tz
            }
            i -= 1
        }
        return nil
    }

    static func summarizeNapEpisodes(_ episodes: [[StoredSleepRow]]) -> [SleepNapSummary] {
        episodes
            .map { ep in
                SleepNapSummary(
                    startTime: ep.map(\.startTime).min() ?? 0,
                    endTime: ep.map(\.endTime).max() ?? 0,
                    durationMin: clipOverlappingDurationMin(ep),
                    tzOffsetMin: extractLatestTzOffset(ep)
                )
            }
            .filter { $0.durationMin > 0 && $0.endTime > $0.startTime }
            .stableSorted { $0.startTime < $1.startTime }
    }

    /// 评估一夜的睡眠质量（0–100）：
    /// 时长相对睡眠需求（70%）、深睡+REM 恢复性分期构成相对实际分期睡眠（20%）、
    /// Ohayon 等（2017）NSF 连续性（10%），并用时长锚定上限，
    /// 使短夜既保持真实评分又不会被睡眠债重复惩罚。
    public static func calculateSleepAnalysis(
        _ sessions: [StoredSleepRow],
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

        var overnight: [(index: Int, episode: [StoredSleepRow], totalMin: Int)] = []
        for (index, ep) in episodes.enumerated() {
            let totalMin = clipOverlappingDurationMin(ep)
            if totalMin >= 180 {
                overnight.append((index, ep, totalMin))
            }
        }
        let rankedOvernight = overnight.stableSorted { $0.totalMin > $1.totalMin }
        let hasOvernight = !rankedOvernight.isEmpty
        // 与仪表盘的主夜间事件对齐：只把最长的 >= 3 小时事件视为主夜间睡眠，
        // 同日的其他事件记为小睡。
        let primaryIndex = hasOvernight ? rankedOvernight[0].index : nil
        let primaryEpisode: [StoredSleepRow]? = hasOvernight ? rankedOvernight[0].episode : nil
        let qualitySessions = primaryEpisode ?? deduped

        let primaryDurationMin = clipOverlappingDurationMin(qualitySessions)
        let napMin = hasOvernight ? max(0, durationMin - primaryDurationMin) : durationMin
        let napCreditMin = JsMath.roundInt(Double(napMin) * 0.35)
        let napEpisodes: [[StoredSleepRow]]
        if let primaryIndex {
            napEpisodes = episodes.enumerated().filter { $0.offset != primaryIndex }.map(\.element)
        } else {
            napEpisodes = episodes
        }
        let naps = summarizeNapEpisodes(napEpisodes)
        // 小睡可削减睡眠债（约 35% 有效抵扣），但不会把夜间睡眠分抬到 ~98。
        let effectiveDurationMin = hasOvernight ? primaryDurationMin + napCreditMin : durationMin

        let deepMin = qualitySessions.reduce(0) { $0 + $1.deepMin }
        let lightMin = qualitySessions.reduce(0) { $0 + $1.lightMin }
        let remMin = qualitySessions.reduce(0) { $0 + $1.remMin }
        let segmentAwakeMin = qualitySessions.reduce(0) { $0 + $1.awakeMin }

        // 把被切分夜间事件的分段间隙计入清醒，使 awakeMin、效率与连续性分
        // 与睡眠图上渲染的清醒缺口一致。
        var splitGapAwakeMin = 0
        var splitGapCount = 0
        if let primaryEpisode, primaryEpisode.count > 1 {
            let ordered = primaryEpisode.stableSorted { $0.startTime < $1.startTime }
            for i in 1..<ordered.count {
                let gapSec = ordered[i].startTime - ordered[i - 1].endTime
                if gapSec >= 60 {
                    splitGapAwakeMin += JsMath.roundInt(Double(gapSec) / 60.0)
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
        let breathEval = evaluateBreathStatus(breath.breathRate, breath.breathQuality)

        var weightedEff = 0
        if primaryDurationMin > 0 {
            if splitGapAwakeMin > 0 {
                let inSegmentAwake = qualitySessions.reduce(0) { acc, s in
                    let effAwake: Int
                    if s.efficiency > 0 && s.efficiency < 100 {
                        effAwake = JsMath.roundInt(
                            Double(s.durationMin) * Double(100 - s.efficiency) / Double(s.efficiency)
                        )
                    } else {
                        effAwake = 0
                    }
                    return acc + max(s.awakeMin, effAwake)
                }
                let totalBedMin = primaryDurationMin + inSegmentAwake + splitGapAwakeMin
                weightedEff = max(
                    0,
                    min(100, JsMath.roundInt(Double(primaryDurationMin) / Double(totalBedMin) * 100.0))
                )
            } else {
                let rawDurSum = qualitySessions.reduce(0) { $0 + max(0, $1.durationMin) }
                if rawDurSum > 0 {
                    let weighted = qualitySessions.reduce(0.0) {
                        $0 + Double($1.efficiency) * Double(max(0, $1.durationMin))
                    }
                    weightedEff = max(0, min(100, JsMath.roundInt(weighted / Double(rawDurSum))))
                } else {
                    weightedEff = 0
                }
            }
        }

        let restorativeMin = deepMin + remMin
        let stagedMin = deepMin + lightMin + remMin
        let restorativePct: Int
        if stagedMin > 0 {
            restorativePct = JsMath.roundInt(Double(restorativeMin) / Double(stagedMin) * 100.0)
        } else if primaryDurationMin > 0 {
            restorativePct = JsMath.roundInt(Double(restorativeMin) / Double(primaryDurationMin) * 100.0)
        } else {
            restorativePct = 0
        }

        // 只有小睡的日子（没有 >= 3 小时的夜间睡眠）保持 `score: null`，
        // 使其永远不会强行拉出红色恢复度。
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

        // 分量 1（70%）：有效时长相对睡眠需求
        let durationRatio = min(1.0, Double(effectiveDurationMin) / Double(max(180, sleepNeedMin)))
        let durationScore = pow(durationRatio, 1.85) * 100.0

        // 分量 2（20%）：恢复性深睡（约 20%）+ REM（约 23%）相对实际分期睡眠
        // （Ohayon 等 2004 成人 PSG 常模）。以 `stagedMin` 而非 `sleepNeedMin` 为锚，
        // 消除对睡眠债的重复惩罚，同时保留 `stagedMin > 0` 保护。
        let hasStages = stagedMin > 0
        let deepScore = min(100.0, Double(deepMin) / max(1.0, Double(stagedMin) * 0.2) * 100.0)
        let remScore = min(100.0, Double(remMin) / max(1.0, Double(stagedMin) * 0.23) * 100.0)
        let stageScore = hasStages ? deepScore * 0.5 + remScore * 0.5 : durationScore

        // 分量 3（10%）：与 Ohayon 等（2017）NSF 睡眠质量共识对齐的连续性：
        // 效率 >= 85% 为「适当」（75% → 0，85% → 50，95%+ → 100），
        // 并对 prolonged WASO（> 20 分钟）、入睡潜伏期延迟（> 30 分钟）与 > 1 次觉醒施加有界惩罚。
        let effBase = max(0.0, min(100.0, Double(weightedEff - 75) / 20.0 * 100.0))
        let awakePenalty = min(20.0, max(0.0, Double(awakeMin - 20)) * 1.0)
        let solPenalty = sleepLatencyMin.map { min(15.0, max(0.0, Double($0 - 30)) * 0.5) } ?? 0.0
        let awakeningPenalty = awakeningsCount.map { min(15.0, max(0.0, Double($0 - 1)) * 5.0) } ?? 0.0
        let continuityScore = max(0.0, effBase - awakePenalty - solPenalty - awakeningPenalty)

        let rawScore = durationScore * 0.7 + stageScore * 0.2 + continuityScore * 0.1
        let durationCap = min(100, JsMath.roundInt(durationRatio * 100.0 + 2.0))
        let score = JsMath.roundInt(max(0.0, min(Double(durationCap), rawScore)))

        let episode = primaryEpisode ?? []
        let bedtimeTs = episode.map(\.startTime).min()
        let wakeTimeTs = episode.map(\.endTime).max()
        let tzOffsetMin = extractLatestTzOffset(episode)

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
}
