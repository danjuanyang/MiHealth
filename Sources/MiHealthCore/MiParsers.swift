import Foundation

/// 与原项目 `packages/core/src/miclient/parsers.ts` 对应的原始记录解析器。
///
/// 语义对齐要点：
/// - 所有 `Math.round` / `Math.floor` 通过 `JsMath` 保持 JS 舍入规则；
/// - 所有排序使用稳定排序，保持与 `Array.prototype.sort` 一致的并列顺序；
/// - 以时间戳为键的 Map 采用「后写入覆盖」的语义；
/// - 单条记录解析失败一律跳过，不影响其余记录。

public enum MiParsers {
    private static let hrvMsMin: Double = 5
    private static let hrvMsMax: Double = 300
    private static let breathRateMin: Double = 6
    private static let breathRateMax: Double = 40
    static let sleepKeys: Set<String> = ["sleep", "watch_night_sleep", "watch_daytime_sleep"]

    // MARK: - 基础工具

    /// 依次尝试多个字段名，返回第一个有限数值；字符串形式允许（与原版 `Number(v)` 一致）。
    static func numField(_ obj: MiJSON, _ keys: [String]) -> Double? {
        for key in keys {
            guard let value = obj[key], !value.isNull else { continue }
            if case .number(let n) = value, n.isFinite { return n }
            if case .string(let s) = value {
                let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty, let n = Double(trimmed), n.isFinite { return n }
            }
        }
        return nil
    }

    static func isValidEpochSec(_ value: Double?) -> Bool {
        guard let value else { return false }
        return value.isFinite && value > 0
    }

    /// 判断来源是否为手机镜像流（手环数据优先）。
    static func isPhoneStream(_ sid: String?) -> Bool {
        guard let sid else { return false }
        let lower = sid.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower.hasPrefix("hlth.gen_")
            || lower.hasPrefix("mihlth.xiaomi.fitness.")
            || lower == "xiaomiwear_app"
            || lower == "xiaomiwear_app_manually"
            || lower.hasSuffix(".phone")
            || lower.hasSuffix(".app")
            || lower.hasSuffix(".manually")
    }

    /// 把小米的时区元数据归一化为带符号的 UTC 偏移分钟（-720 ... 840）。
    ///
    /// - `zone_offset` 以秒上报（例如 28800 → +480）；
    /// - `timezone` / `tz` 以 15 分钟为单位（例如 32 → +480）；
    /// - 两者其一为 0 而另一者有效时，优先取非零值（固件默认 0 的已知缺陷）。
    public static func normalizeTzOffsetMin(zoneOffsetSec: Double?, tzIn15Min: Double?) -> Int? {
        var fromSec: Int?
        if let raw = zoneOffsetSec, raw.isFinite, raw >= -43200, raw <= 50400,
           raw.truncatingRemainder(dividingBy: 900) == 0 {
            fromSec = JsMath.roundInt(raw / 60)
        }

        var from15Min: Int?
        if let raw = tzIn15Min, raw.isFinite, raw == raw.rounded(), raw >= -48, raw <= 56 {
            from15Min = Int(raw) * 15
        }

        if let sec = fromSec, let quarter = from15Min {
            if sec == 0, quarter != 0 { return quarter }
            if quarter == 0, sec != 0 { return sec }
            return sec
        }
        return fromSec ?? from15Min
    }

    static func extractEntryTzOffsetMin(_ obj: MiJSON, envelopeZoneOffset: Double?) -> Int? {
        let fromEnvelope = normalizeTzOffsetMin(zoneOffsetSec: envelopeZoneOffset, tzIn15Min: nil)
        let fromPayloadSec = normalizeTzOffsetMin(
            zoneOffsetSec: numField(obj, ["zone_offset", "zoneOffset"]),
            tzIn15Min: nil
        )
        let from15Min = normalizeTzOffsetMin(
            zoneOffsetSec: nil,
            tzIn15Min: numField(obj, ["timezone", "tz"])
        )

        let candidates = [fromEnvelope, fromPayloadSec, from15Min].compactMap { $0 }
        if candidates.isEmpty { return nil }
        return candidates.first(where: { $0 != 0 }) ?? candidates[0]
    }

    // MARK: - 心率

    public static func parseHeartRateSamples(_ entries: [RawFitnessEntry]) -> [HeartRateSample] {
        var map: [Int: HeartRateSample] = [:]
        for entry in entries {
            guard let obj = MiJSON.parse(entry.value) else { continue }
            guard let bpm = numField(obj, ["bpm", "hr"]) else { continue }
            let ts = numField(obj, ["time"]) ?? Double(entry.time)
            if bpm < 25 || bpm > 240 || !isValidEpochSec(ts) { continue }
            let tzOffsetMin = extractEntryTzOffsetMin(obj, envelopeZoneOffset: entry.zoneOffset)
            let key = JsMath.floorInt(ts)
            map[key] = HeartRateSample(
                timestamp: key,
                bpm: JsMath.roundInt(bpm),
                source: entry.key ?? "heart_rate",
                tzOffsetMin: tzOffsetMin
            )
        }
        return Array(map.values).stableSorted { $0.timestamp < $1.timestamp }
    }

    // MARK: - 静息心率

    public static func parseRestingHeartRateSamples(
        _ entries: [RawFitnessEntry],
        timeZone: String = "Asia/Taipei"
    ) -> [RestingHrSample] {
        var byDate: [String: (sample: RestingHrSample, phone: Bool)] = [:]
        for entry in entries {
            guard let obj = MiJSON.parse(entry.value) else { continue }
            guard let bpm = numField(obj, ["bpm", "hr"]) else { continue }
            let ts = numField(obj, ["date_time", "time"]) ?? Double(entry.time)
            if bpm < 30 || bpm > 130 || !isValidEpochSec(ts) { continue }
            let tzOffsetMin = extractEntryTzOffsetMin(obj, envelopeZoneOffset: entry.zoneOffset)
            let floored = JsMath.floorInt(ts)
            let date = TimeSupport.formatDateWithTzOffset(
                epochSec: floored,
                tzOffsetMin: tzOffsetMin,
                fallbackTimeZone: timeZone
            )
            let phone = isPhoneStream(entry.sid)
            let sample = RestingHrSample(
                timestamp: floored,
                date: date,
                bpm: JsMath.roundInt(bpm),
                tzOffsetMin: tzOffsetMin
            )
            if let existing = byDate[date] {
                // 同一天优先手环来源；来源相同时取时间戳较新者。
                if (existing.phone && !phone) || (existing.phone == phone && ts >= Double(existing.sample.timestamp)) {
                    byDate[date] = (sample, phone)
                }
            } else {
                byDate[date] = (sample, phone)
            }
        }
        return byDate.values.map { $0.sample }.stableSorted { $0.date < $1.date }
    }

    // MARK: - 睡眠

    private static func fillAwakeGaps(_ rawStages: [SleepStage]) -> [SleepStage] {
        let sorted = rawStages.stableSorted { $0.startTime < $1.startTime }
        var out: [SleepStage] = []
        for i in sorted.indices {
            if i > 0 {
                let gap = sorted[i].startTime - sorted[i - 1].endTime
                if gap >= 60 {
                    out.append(SleepStage(
                        startTime: sorted[i - 1].endTime,
                        endTime: sorted[i].startTime,
                        stage: 5
                    ))
                }
            }
            out.append(sorted[i])
        }
        return out
    }

    public static func parseSleepSessions(_ entries: [RawFitnessEntry]) -> [SleepSession] {
        var candidates: [(session: SleepSession, phone: Bool)] = []

        for entry in entries {
            if let key = entry.key, !key.isEmpty, !sleepKeys.contains(key) { continue }
            guard let obj = MiJSON.parse(entry.value) else { continue }

            let rawItems = obj["items"]?.arrayValue ?? []
            var rawStages: [SleepStage] = []
            for item in rawItems {
                guard case .object = item else { continue }
                let startTime = numField(item, ["start_time", "startTime"])
                let endTime = numField(item, ["end_time", "endTime"])
                let state = numField(item, ["state", "stage"])
                if let s = startTime, let e = endTime, let st = state, s > 0, e > s {
                    rawStages.append(SleepStage(
                        startTime: JsMath.floorInt(s),
                        endTime: JsMath.floorInt(e),
                        stage: JsMath.roundInt(st)
                    ))
                }
            }

            let stages = fillAwakeGaps(rawStages)
            let rawStart = numField(obj, ["bedtime", "start_time"]) ?? Double(entry.time)
            let rawEnd = numField(obj, ["wake_up_time", "end_time"]) ?? Double(entry.time)
            guard isValidEpochSec(rawStart), isValidEpochSec(rawEnd) else { continue }
            let startTime = JsMath.floorInt(rawStart)
            let endTime = JsMath.floorInt(rawEnd)
            if endTime <= startTime { continue }

            let rawBed = numField(obj, ["bed_timestamp"])
            let rawOutBed = numField(obj, ["out_bed_timestamp"])
            var inBedStartTs: Int?
            if let bed = rawBed, bed > 0, bed <= Double(startTime), Double(startTime) - bed <= 12 * 3600 {
                inBedStartTs = JsMath.floorInt(bed)
            }
            var inBedEndTs: Int?
            if let outBed = rawOutBed, outBed >= Double(endTime), outBed - Double(endTime) <= 12 * 3600 {
                inBedEndTs = JsMath.floorInt(outBed)
            }
            let inBedStart = inBedStartTs ?? startTime
            let inBedEnd = inBedEndTs ?? endTime

            let stageSumMin: (Int) -> Double = { code in
                stages
                    .filter { $0.stage == code }
                    .reduce(0.0) { $0 + Double($1.endTime - $1.startTime) / 60.0 }
            }
            let rawDeep = numField(obj, ["sleep_deep_duration"])
            let rawLight = numField(obj, ["sleep_light_duration"])
            let rawRem = numField(obj, ["sleep_rem_duration"])
            let rawAwake = numField(obj, ["sleep_awake_duration"])
            let deepMin = max(0, JsMath.roundInt((rawDeep != nil && rawDeep! >= 0) ? rawDeep! : stageSumMin(3)))
            let lightMin = max(0, JsMath.roundInt((rawLight != nil && rawLight! >= 0) ? rawLight! : stageSumMin(2)))
            let remMin = max(0, JsMath.roundInt((rawRem != nil && rawRem! >= 0) ? rawRem! : stageSumMin(4)))
            let awakeMin = max(0, JsMath.roundInt((rawAwake != nil && rawAwake! >= 0) ? rawAwake! : stageSumMin(5)))

            // Mi Band 11 的 `sleep_duration` 是目标时长，`duration` 才是实际睡眠时长。
            let rawDuration = numField(obj, ["duration"])
            let validDuration = (rawDuration != nil && rawDuration! > 0) ? JsMath.roundInt(rawDuration!) : 0
            let stageTotal = deepMin + lightMin + remMin
            let totalAsleepMin: Int
            if validDuration != 0 {
                totalAsleepMin = validDuration
            } else if stageTotal != 0 {
                totalAsleepMin = stageTotal
            } else {
                totalAsleepMin = max(0, JsMath.roundInt(Double(endTime - startTime) / 60.0) - awakeMin)
            }

            let inBedMin = max(totalAsleepMin, JsMath.roundInt(Double(inBedEnd - inBedStart) / 60.0))
            let reportedEff = numField(obj, ["sleep_efficiency"])
            let efficiency: Int
            if let eff = reportedEff, eff >= 1, eff <= 100 {
                efficiency = JsMath.roundInt(eff)
            } else if inBedMin > 0 {
                efficiency = min(100, JsMath.roundInt(Double(totalAsleepMin) / Double(inBedMin) * 100.0))
            } else {
                efficiency = 0
            }

            let rawAvgHrv = numField(obj, ["avg_hrv", "avgHrv"])
            let avgHrvMs = (rawAvgHrv != nil && rawAvgHrv! >= hrvMsMin && rawAvgHrv! <= hrvMsMax)
                ? JsMath.round1(rawAvgHrv!) : nil
            let rawMinHrv = numField(obj, ["min_hrv", "minHrv"])
            let minHrvMs = (rawMinHrv != nil && rawMinHrv! >= hrvMsMin && rawMinHrv! <= hrvMsMax)
                ? JsMath.round1(rawMinHrv!) : nil
            let rawMaxHrv = numField(obj, ["max_hrv", "maxHrv"])
            let maxHrvMs = (rawMaxHrv != nil && rawMaxHrv! >= hrvMsMin && rawMaxHrv! <= hrvMsMax)
                ? JsMath.round1(rawMaxHrv!) : nil

            let hrvAnalysisRaw = numField(obj, ["hrv_analysis_timestamp", "hrvAnalysisTimestamp"])
            let hrvAnalysisTimeSec = (hrvAnalysisRaw != nil && hrvAnalysisRaw! > 0)
                ? JsMath.floorInt(hrvAnalysisRaw!) : nil

            let rawAvgHr = numField(obj, ["avg_hr", "avgHr"])
            let avgHr = (rawAvgHr != nil && rawAvgHr! >= 25 && rawAvgHr! <= 220)
                ? JsMath.roundInt(rawAvgHr!) : nil

            let rawBreathRate = numField(obj, [
                "avg_breath_rate", "avgBreathRate", "breath_rate", "respiratory_rate", "avg_respiratory_rate",
            ])
            let breathRate = (rawBreathRate != nil && rawBreathRate! >= breathRateMin && rawBreathRate! <= breathRateMax)
                ? JsMath.round1(rawBreathRate!) : nil

            let rawBreathQuality = numField(obj, [
                "breath_quality", "breathQuality", "sleep_breath_quality", "breathing_score", "breath_score",
            ])
            let breathQuality = (rawBreathQuality != nil && rawBreathQuality! >= 1 && rawBreathQuality! <= 100)
                ? JsMath.roundInt(rawBreathQuality!) : nil

            let tzIn15MinRaw = numField(obj, ["timezone", "tz"])
            let tzIn15Min = tzIn15MinRaw.flatMap { Int(exactly: $0.rounded(.towardZero)) }
            let tzOffsetMin = extractEntryTzOffsetMin(obj, envelopeZoneOffset: entry.zoneOffset)

            candidates.append((
                SleepSession(
                    startTime: startTime,
                    endTime: endTime,
                    inBedStart: inBedStart,
                    inBedEnd: inBedEnd,
                    inBedStartTs: inBedStartTs,
                    inBedEndTs: inBedEndTs,
                    durationMin: totalAsleepMin,
                    deepMin: deepMin,
                    lightMin: lightMin,
                    remMin: remMin,
                    awakeMin: awakeMin,
                    efficiency: efficiency,
                    stages: stages,
                    avgHrvMs: avgHrvMs,
                    minHrvMs: minHrvMs,
                    maxHrvMs: maxHrvMs,
                    hrvAnalysisTimeSec: hrvAnalysisTimeSec,
                    avgHr: avgHr,
                    breathRate: breathRate,
                    breathQuality: breathQuality,
                    tzIn15Min: tzIn15Min,
                    tzOffsetMin: tzOffsetMin
                ),
                isPhoneStream(entry.sid)
            ))
        }

        if candidates.isEmpty { return [] }

        // 先聚类手环记录，避免跨段的手机镜像把互不相连的手环片段桥接起来。
        var wearableSessions = dedupeSleepRecords(candidates.filter { !$0.phone }.map { $0.session })
        var survivingPhone: [SleepSession] = []
        for candidate in candidates where candidate.phone {
            let p = candidate.session
            let pSpan = max(1, p.endTime - p.startTime)
            var coveredSec = 0
            var overlappingIndices: [Int] = []
            for (index, w) in wearableSessions.enumerated() {
                let ov = min(p.endTime, w.endTime) - max(p.startTime, w.startTime)
                if ov > 0 || abs(p.startTime - w.startTime) <= 300 {
                    coveredSec += max(0, ov)
                    overlappingIndices.append(index)
                }
            }
            if !overlappingIndices.isEmpty,
               (Double(coveredSec) / Double(pSpan) >= 0.5
                || overlappingIndices.contains(where: { abs(p.startTime - wearableSessions[$0].startTime) <= 300 })) {
                for index in overlappingIndices {
                    donateSleepSignals(&wearableSessions[index], p)
                }
                if overlappingIndices.count == 1 {
                    donateSleepStagesIfMissing(&wearableSessions[overlappingIndices[0]], p)
                }
            } else {
                survivingPhone.append(p)
            }
        }

        let phoneSessions = dedupeSleepRecords(survivingPhone)
        return (wearableSessions + phoneSessions).stableSorted { $0.startTime < $1.startTime }
    }

    // MARK: - 血氧

    public static func parseSpO2Samples(_ entries: [RawFitnessEntry]) -> [SpO2Sample] {
        var map: [Int: SpO2Sample] = [:]
        for entry in entries {
            guard let obj = MiJSON.parse(entry.value) else { continue }
            guard let val = numField(obj, ["spo2", "value"]) else { continue }
            let ts = numField(obj, ["time"]) ?? Double(entry.time)
            if val < 70 || val > 100 || !isValidEpochSec(ts) { continue }
            let tzOffsetMin = extractEntryTzOffsetMin(obj, envelopeZoneOffset: entry.zoneOffset)
            let key = JsMath.floorInt(ts)
            map[key] = SpO2Sample(
                timestamp: key,
                value: JsMath.roundInt(val),
                tzOffsetMin: tzOffsetMin
            )
        }
        return Array(map.values).stableSorted { $0.timestamp < $1.timestamp }
    }

    // MARK: - 压力

    /// 解析 1–100 的压力读数；拒绝 0 / 255 哨兵值，同一时间戳优先手环读数。
    public static func parseStressSamples(_ entries: [RawFitnessEntry]) -> [StressSample] {
        var byTs: [Int: (sample: StressSample, phone: Bool)] = [:]
        for entry in entries {
            guard let obj = MiJSON.parse(entry.value) else { continue }
            guard let val = numField(obj, ["stress", "value", "score"]) else { continue }
            let ts = numField(obj, ["time"]) ?? Double(entry.time)
            if val < 1 || val > 100 || !isValidEpochSec(ts) { continue }
            let floored = JsMath.floorInt(ts)
            let phone = isPhoneStream(entry.sid)
            let tzOffsetMin = extractEntryTzOffsetMin(obj, envelopeZoneOffset: entry.zoneOffset)
            let sample = StressSample(
                timestamp: floored,
                value: JsMath.roundInt(val),
                source: entry.key ?? "stress",
                tzOffsetMin: tzOffsetMin
            )
            if let existing = byTs[floored] {
                if (existing.phone && !phone) || existing.phone == phone {
                    byTs[floored] = (sample, phone)
                }
            } else {
                byTs[floored] = (sample, phone)
            }
        }
        return byTs.values.map { $0.sample }.stableSorted { $0.timestamp < $1.timestamp }
    }

    // MARK: - 小时聚合（步数 / 卡路里）

    private struct ParsedHourlyRow {
        var t: Int
        var val: Int
        var phone: Bool
        var sidKey: String
        var tzOffsetMin: Int?
    }

    private struct HourlyBucket {
        var wearableBySid: [String: [Int: Int]] = [:]
        var phoneBySid: [String: [Int: Int]] = [:]
        var wearableTzOffsetMin: Int?
        var phoneTzOffsetMin: Int?
    }

    private struct HourlyAggregate: Sendable {
        var timestamp: Int
        var total: Int
        var tzOffsetMin: Int?
    }

    private static func findNearestTz(
        _ list: [(t: Int, tz: Int)],
        _ targetT: Int,
        _ maxDeltaSec: Int
    ) -> Int? {
        if list.isEmpty { return nil }
        var lo = 0
        var hi = list.count - 1
        while lo < hi {
            let mid = (lo + hi) >> 1
            if list[mid].t < targetT { lo = mid + 1 } else { hi = mid }
        }
        var bestTz: Int?
        var bestDelta = maxDeltaSec + 1
        for idx in [lo - 1, lo, lo + 1] {
            if idx < 0 || idx >= list.count { continue }
            let delta = abs(list[idx].t - targetT)
            if delta < bestDelta {
                bestDelta = delta
                bestTz = list[idx].tz
            }
        }
        return bestDelta <= maxDeltaSec ? bestTz : nil
    }

    private static func aggregateHourlyMetric(
        _ entries: [RawFitnessEntry],
        fieldNames: [String],
        timeZone: String?
    ) -> [HourlyAggregate] {
        // 第 1 遍：解析有效行并收集手环时区观测，供手机/默认 0 偏移的行对齐到同一本地小时桶。
        var parsed: [ParsedHourlyRow] = []
        var wearableAllTz: [(t: Int, tz: Int)] = []
        var wearableNonZeroTz: [(t: Int, tz: Int)] = []

        for entry in entries {
            guard let obj = MiJSON.parse(entry.value) else { continue }
            guard let val = numField(obj, fieldNames) else { continue }
            let ts = numField(obj, ["time"]) ?? Double(entry.time)
            if val < 0 || !isValidEpochSec(ts) { continue }
            let t = JsMath.floorInt(ts)
            let tzOffsetMin = extractEntryTzOffsetMin(obj, envelopeZoneOffset: entry.zoneOffset)
            let phone = isPhoneStream(entry.sid)
            let sidKey = (entry.sid ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            parsed.append(ParsedHourlyRow(
                t: t,
                val: JsMath.roundInt(val),
                phone: phone,
                sidKey: sidKey,
                tzOffsetMin: tzOffsetMin
            ))
            if !phone, let tzOffsetMin {
                wearableAllTz.append((t, tzOffsetMin))
                if tzOffsetMin != 0 {
                    wearableNonZeroTz.append((t, tzOffsetMin))
                }
            }
        }

        wearableAllTz = wearableAllTz.stableSorted { $0.t < $1.t }
        wearableNonZeroTz = wearableNonZeroTz.stableSorted { $0.t < $1.t }

        // 第 2 遍：按 sid 分区聚合，避免不同来源重复计数；离腕的 0 值不会清掉手机步数。
        var buckets: [Int: HourlyBucket] = [:]
        for row in parsed {
            var effectiveTz = row.tzOffsetMin
            if effectiveTz == 0 {
                if let nearby = findNearestTz(wearableNonZeroTz, row.t, 3600) {
                    effectiveTz = nearby
                } else if row.phone, let nearest = findNearestTz(wearableAllTz, row.t, 43_200) {
                    effectiveTz = nearest
                }
            }

            let hourTs = TimeSupport.floorToLocalHourWithOffset(
                epochSec: row.t,
                tzOffsetMin: effectiveTz,
                fallbackTimeZone: timeZone
            )
            var bucket = buckets[hourTs] ?? HourlyBucket()
            if let tz = effectiveTz {
                if row.phone {
                    if bucket.phoneTzOffsetMin == nil || (bucket.phoneTzOffsetMin == 0 && tz != 0) {
                        bucket.phoneTzOffsetMin = tz
                    }
                } else if bucket.wearableTzOffsetMin == nil || (bucket.wearableTzOffsetMin == 0 && tz != 0) {
                    bucket.wearableTzOffsetMin = tz
                }
            }

            if row.phone {
                var stream = bucket.phoneBySid[row.sidKey] ?? [:]
                stream[row.t] = max(stream[row.t] ?? 0, row.val)
                bucket.phoneBySid[row.sidKey] = stream
            } else {
                var stream = bucket.wearableBySid[row.sidKey] ?? [:]
                stream[row.t] = max(stream[row.t] ?? 0, row.val)
                bucket.wearableBySid[row.sidKey] = stream
            }
            buckets[hourTs] = bucket
        }

        var out: [HourlyAggregate] = []
        for (hourTs, bucket) in buckets {
            var bestWearableTotal = 0
            for stream in bucket.wearableBySid.values {
                bestWearableTotal = max(bestWearableTotal, stream.values.reduce(0, +))
            }
            var bestPhoneTotal = 0
            for stream in bucket.phoneBySid.values {
                bestPhoneTotal = max(bestPhoneTotal, stream.values.reduce(0, +))
            }
            let total = bestWearableTotal > 0 ? bestWearableTotal : bestPhoneTotal
            let winningTz = bestWearableTotal > 0
                ? (bucket.wearableTzOffsetMin ?? bucket.phoneTzOffsetMin)
                : (bucket.phoneTzOffsetMin ?? bucket.wearableTzOffsetMin)
            out.append(HourlyAggregate(timestamp: hourTs, total: total, tzOffsetMin: winningTz))
        }
        return out.stableSorted { $0.timestamp < $1.timestamp }
    }

    public static func parseStepsRecords(_ entries: [RawFitnessEntry], timeZone: String? = nil) -> [StepsRecord] {
        aggregateHourlyMetric(entries, fieldNames: ["steps", "step"], timeZone: timeZone).map {
            StepsRecord(timestamp: $0.timestamp, steps: $0.total, tzOffsetMin: $0.tzOffsetMin)
        }
    }

    public static func parseCaloriesRecords(_ entries: [RawFitnessEntry], timeZone: String? = nil) -> [CaloriesRecord] {
        aggregateHourlyMetric(entries, fieldNames: ["calories", "calorie", "cal"], timeZone: timeZone).map {
            CaloriesRecord(timestamp: $0.timestamp, calories: $0.total, tzOffsetMin: $0.tzOffsetMin)
        }
    }

    // MARK: - 运动记录

    private static func parseElevationMeters(_ raw: Double?) -> Double? {
        guard let raw, raw.isFinite, raw >= 0, raw <= 10000 else { return nil }
        return JsMath.round1(raw)
    }

    private static func parseTrainingEffect(_ raw: Double?) -> Double? {
        guard let raw, raw.isFinite, raw > 0, raw <= 5.0 else { return nil }
        let rounded = JsMath.round1(raw)
        return rounded > 0 ? rounded : nil
    }

    private static func parseStrideCm(_ raw: Double?) -> Int? {
        guard let raw, raw.isFinite else { return nil }
        // 明确区分米（0.3–2.5）与厘米（30–250）两种上报口径。
        if raw >= 0.3, raw <= 2.5 { return JsMath.roundInt(raw * 100) }
        if raw >= 30, raw <= 250 { return JsMath.roundInt(raw) }
        return nil
    }

    public static func parseSportRecords(_ rawList: [RawSportRecord]) -> [WorkoutRecord] {
        var deduped: [String: RankedWorkout] = [:]
        var order: [String] = []

        for item in rawList {
            guard let obj = MiJSON.parse(item.value) else { continue }
            let startRaw = numField(obj, ["start_time", "time"]) ?? Double(item.time)
            let endRaw = numField(obj, ["end_time"])
            let durRaw = numField(obj, ["duration"])
            guard isValidEpochSec(startRaw) else { continue }

            let startTime = JsMath.floorInt(startRaw)
            let rawDuration: Double
            if let dur = durRaw, dur > 0 {
                rawDuration = dur
            } else if let end = endRaw, end > Double(startTime) {
                rawDuration = end - Double(startTime)
            } else {
                rawDuration = 0
            }
            let durationSec = rawDuration.isFinite ? JsMath.roundInt(rawDuration) : 0
            if startTime <= 0 || durationSec <= 0 { continue }

            let endTime: Int
            if let end = endRaw, end > Double(startTime) {
                endTime = JsMath.floorInt(end)
            } else {
                endTime = startTime + durationSec
            }

            let rawSportKey: String
            if !item.key.isEmpty {
                rawSportKey = item.key
            } else if let c = item.category, !c.isEmpty {
                rawSportKey = c
            } else {
                rawSportKey = "workout"
            }
            let sportKey = rawSportKey.trimmingCharacters(in: .whitespacesAndNewlines)

            let rawCategory: String
            if let c = item.category, !c.isEmpty {
                rawCategory = c
            } else if !item.key.isEmpty {
                rawCategory = item.key
            } else {
                rawCategory = "workout"
            }
            let category = rawCategory.trimmingCharacters(in: .whitespacesAndNewlines)

            let distanceRaw = numField(obj, ["distance"])
            let caloriesRaw = numField(obj, ["calories"])
            let avgHrRaw = numField(obj, ["avg_hrm", "avg_hr"])
            let maxHrRaw = numField(obj, ["max_hrm", "max_hr"])
            let minHrRaw = numField(obj, ["min_hrm", "min_hr"])
            let avgPaceRaw = numField(obj, ["avg_pace"])
            let maxSpeedRaw = numField(obj, ["max_speed"])
            let stepsRaw = numField(obj, ["steps"])
            let avgCadenceRaw = numField(obj, ["avg_cadence"])
            let sportTypeRaw = numField(obj, ["sport_type"])

            let elevationGainM = parseElevationMeters(numField(obj, [
                "rise_height", "elevation_gain", "total_ascent", "ascent",
            ]))
            let elevationLossM = parseElevationMeters(numField(obj, [
                "fall_height", "elevation_loss", "total_descent", "descent",
            ]))
            let aerobicEffect = parseTrainingEffect(numField(obj, [
                "aerobic_effect", "aerobic_train_effect", "train_effect", "training_effect",
            ]))
            let anaerobicEffect = parseTrainingEffect(numField(obj, [
                "anaerobic_effect", "anaerobic_train_effect",
            ]))
            let recRaw = numField(obj, ["recover_time", "recovery_time"])
            let recRounded = (recRaw != nil && recRaw!.isFinite) ? JsMath.roundInt(recRaw!) : nil
            let recoveryTimeHours = (recRounded != nil && recRounded! >= 1 && recRounded! <= 168) ? recRounded : nil
            let avgStrideCm = parseStrideCm(numField(obj, ["avg_stride", "avg_stride_length", "stride_length"]))
            let gctRaw = numField(obj, ["avg_ground_contact_time", "ground_contact_time", "avg_gct"])
            let avgGroundContactMs = (gctRaw != nil && gctRaw! >= 100 && gctRaw! <= 600)
                ? JsMath.roundInt(gctRaw!) : nil
            let tzOffsetMin = extractEntryTzOffsetMin(obj, envelopeZoneOffset: item.zoneOffset)

            func zoneSeconds(_ key: String) -> Int {
                max(0, JsMath.roundInt(numField(obj, [key]) ?? 0))
            }

            let record = WorkoutRecord(
                startTime: startTime,
                endTime: endTime,
                sportKey: sportKey,
                category: category,
                sportType: sportTypeRaw != nil ? JsMath.roundInt(sportTypeRaw!) : nil,
                durationSec: durationSec,
                distanceM: (distanceRaw != nil && distanceRaw! > 0) ? Double(JsMath.roundInt(distanceRaw!)) : nil,
                calories: (caloriesRaw != nil && caloriesRaw! > 0) ? Double(JsMath.roundInt(caloriesRaw!)) : nil,
                avgHr: (avgHrRaw != nil && avgHrRaw! >= 25 && avgHrRaw! <= 240) ? JsMath.roundInt(avgHrRaw!) : nil,
                maxHr: (maxHrRaw != nil && maxHrRaw! >= 25 && maxHrRaw! <= 240) ? JsMath.roundInt(maxHrRaw!) : nil,
                minHr: (minHrRaw != nil && minHrRaw! >= 25 && minHrRaw! <= 240) ? JsMath.roundInt(minHrRaw!) : nil,
                avgPaceSecPerKm: (avgPaceRaw != nil && avgPaceRaw! > 0) ? Double(JsMath.roundInt(avgPaceRaw!)) : nil,
                maxSpeedKmh: (maxSpeedRaw != nil && maxSpeedRaw! > 0) ? JsMath.round1(maxSpeedRaw!) : nil,
                steps: (stepsRaw != nil && stepsRaw! > 0) ? JsMath.roundInt(stepsRaw!) : nil,
                avgCadence: (avgCadenceRaw != nil && avgCadenceRaw! > 0) ? JsMath.roundInt(avgCadenceRaw!) : nil,
                zonesSec: WorkoutHrZonesSec(
                    warmup: zoneSeconds("hrm_warm_up_duration"),
                    fatBurn: zoneSeconds("hrm_fat_burning_duration"),
                    aerobic: zoneSeconds("hrm_aerobic_duration"),
                    anaerobic: zoneSeconds("hrm_anaerobic_duration"),
                    extreme: zoneSeconds("hrm_extreme_duration")
                ),
                elevationGainM: elevationGainM,
                elevationLossM: elevationLossM,
                aerobicEffect: aerobicEffect,
                anaerobicEffect: anaerobicEffect,
                recoveryTimeHours: recoveryTimeHours,
                avgStrideCm: avgStrideCm,
                avgGroundContactMs: avgGroundContactMs,
                tzOffsetMin: tzOffsetMin
            )

            let key = "\(startTime):\(sportKey)"
            let richness = workoutRichnessScore(record, phone: isPhoneStream(item.sid))
            if let existing = deduped[key] {
                if richness > existing.richness {
                    var winner = record
                    donateWorkoutSignals(&winner, existing.record)
                    deduped[key] = RankedWorkout(record: winner, richness: richness)
                } else {
                    var target = existing.record
                    donateWorkoutSignals(&target, record)
                    deduped[key] = RankedWorkout(record: target, richness: existing.richness)
                }
            } else {
                deduped[key] = RankedWorkout(record: record, richness: richness)
                order.append(key)
            }
        }

        let ranked = order.compactMap { deduped[$0] }
        return clusterAndMergeWorkouts(ranked)
    }
}
