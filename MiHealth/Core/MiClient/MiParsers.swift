import Foundation

/// 小米 Mi Fitness 云端原始条目解析器，逐行移植参考 `packages/core/src/miclient/parsers.ts`。
///
/// 约定：
/// - 每个解析器跳过格式错误或量程越界的条目（不抛错），与参考的 `try / catch` 一致。
/// - `Math.round` 统一走 `jsRound`（`JsMath.swift`）；`Math.floor` 用 `.rounded(.down)`。
/// - Swift 的 `Int` 无法容纳 JS 的超大 number；超出安全整数范围（±2^53-1）的值按无效条目跳过，
///   避免溢出陷阱，正常生理数据远小于该范围。
enum MiParsers {

    // MARK: - 常量与内部类型

    private static let hrvMsMin = 5.0
    private static let hrvMsMax = 300.0
    private static let breathRateMin = 6.0
    private static let breathRateMax = 40.0
    private static let sleepKeys: Set<String> = ["sleep", "watch_night_sleep", "watch_daytime_sleep"]
    private static let maxSafeIntDouble = 9_007_199_254_740_991.0
    private static let defaultRestingTimeZone = "Asia/Taipei"

    private struct SleepCandidate {
        var session: SleepSession
        var phone: Bool
    }

    private struct HourlyRow {
        let t: Int
        let val: Int
        let phone: Bool
        let sidKey: String
        let tzOffsetMin: Int?
    }

    private struct TzObservation {
        let t: Int
        let tz: Int
    }

    private struct HourBucket {
        var wearableBySid: [String: [Int: Int]] = [:]
        var phoneBySid: [String: [Int: Int]] = [:]
        var wearableTzOffsetMin: Int? = nil
        var phoneTzOffsetMin: Int? = nil
    }

    private struct DedupedWorkout {
        let record: WorkoutRecord
        let richness: Double
    }

    // MARK: - 基础工具

    private static func isBoolNumber(_ n: NSNumber) -> Bool {
        // JSONSerialization 的布尔值为 __NSCFBoolean（objCType "c"），整数为 "q"、浮点为 "d"。
        String(cString: n.objCType) == "c"
    }

    /// 安全地把 Double 转成 Int（向零截断）；非有限或超出安全整数范围返回 nil。
    private static func toInt(_ v: Double) -> Int? {
        guard v.isFinite, abs(v) <= maxSafeIntDouble else { return nil }
        return Int(v)
    }

    /// JS `Math.floor(v)` 的安全整数形式。
    private static func floorInt(_ v: Double) -> Int? {
        toInt(v.rounded(.down))
    }

    /// JS `Math.round(v)` 的安全整数形式。
    private static func roundInt(_ v: Double) -> Int? {
        toInt(jsRound(v))
    }

    /// 近似 JS `numField` 的单个值转换：`typeof v === 'number' && Number.isFinite(v)`，
    /// 或 `typeof v === 'string' && v.trim() !== ''` 且可解析为有限数值。
    private static func numValue(_ raw: Any?) -> Double? {
        guard let raw = raw, !(raw is NSNull) else { return nil }
        if let n = raw as? NSNumber {
            if isBoolNumber(n) { return nil }
            let d = n.doubleValue
            return d.isFinite ? d : nil
        }
        if let s = raw as? String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty { return nil }
            guard let d = Double(t), d.isFinite else { return nil }
            return d
        }
        return nil
    }

    /// `numField(obj, keys...)`：按顺序取第一个有限数值（number 或非空可解析字符串）。
    private static func numFieldAny(_ obj: [String: Any], _ keys: [String]) -> Double? {
        for k in keys {
            if let v = numValue(obj[k]) { return v }
        }
        return nil
    }

    private static func numField(_ obj: [String: Any], _ keys: String...) -> Double? {
        numFieldAny(obj, keys)
    }

    /// 取整数数值（用于参考中要求 `Number.isInteger` 的场景）。
    private static func intOrNil(_ v: Double?) -> Int? {
        guard let v = v, v.isFinite, v.rounded(.towardZero) == v, abs(v) <= maxSafeIntDouble else {
            return nil
        }
        return Int(v)
    }

    private static func isValidEpochSec(_ v: Double?) -> Bool {
        guard let v = v else { return false }
        return v.isFinite && v > 0
    }

    private static func isPhoneStream(_ sid: String?) -> Bool {
        guard let sid = sid else { return false }
        let lower = sid.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.isEmpty { return false }
        return lower.hasPrefix("hlth.gen_")
            || lower.hasPrefix("mihlth.xiaomi.fitness.")
            || lower == "xiaomiwear_app"
            || lower == "xiaomiwear_app_manually"
            || lower.hasSuffix(".phone")
            || lower.hasSuffix(".app")
            || lower.hasSuffix(".manually")
    }

    private static func parseJSONObject(_ value: String) -> [String: Any]? {
        guard let data = value.data(using: .utf8) else { return nil }
        guard let obj = try? JSONSerialization.jsonObject(with: data, options: []) else { return nil }
        return obj as? [String: Any]
    }

    /// `Math.round(x * 10) / 10` 的非整数结果。
    private static func round1OrNil(_ x: Double) -> Double? {
        let r = jsRound(x * 10) / 10
        return r.isFinite ? r : nil
    }

    private static func round1(_ x: Double) -> Double {
        jsRound(x * 10) / 10
    }

    // MARK: - 时区偏移归一化

    /// 将小米时区元数据归一化为带符号 UTC 偏移分钟（`-720 .. +840`）：
    /// - `zoneOffset`（封装/JSON `zone_offset`）单位为秒（如 `28800` -> `+480`）；
    /// - `tzIn15Min`（JSON `timezone`/`tz`）单位为 15 分钟刻度（如 `32` -> `+480`）；
    /// - 第三个参数 `tzOffsetMin` 是已归一化的分钟偏移候选（简报接口扩展；参考仅有前两源）。
    /// 当一源为 `0` 而另一源为合法非零偏移（固件默认 0 问题）时，优先取合法非零偏移。
    static func normalizeTzOffsetMin(zoneOffset: Int?, tzIn15Min: Int?, tzOffsetMin: Int?) -> Int? {
        var fromSec: Int? = nil
        if let rawSec = zoneOffset, rawSec >= -43200, rawSec <= 50400, rawSec % 900 == 0 {
            fromSec = Int(jsRound(Double(rawSec) / 60.0))
        }

        var from15Min: Int? = nil
        if let raw15 = tzIn15Min, raw15 >= -48, raw15 <= 56 {
            from15Min = raw15 * 15
        }

        var base: Int? = nil
        if let a = fromSec, let b = from15Min {
            if a == 0 && b != 0 {
                base = b
            } else if b == 0 && a != 0 {
                base = a
            } else {
                base = a
            }
        } else {
            base = fromSec ?? from15Min
        }

        var fromMin: Int? = nil
        if let m = tzOffsetMin, m >= -720, m <= 840 {
            fromMin = m
        }

        switch (base, fromMin) {
        case let (b?, m?):
            if b == 0 && m != 0 { return m }
            if m == 0 && b != 0 { return b }
            return b
        case let (b?, nil):
            return b
        case let (nil, m?):
            return m
        case (nil, nil):
            return nil
        }
    }

    /// 从条目 JSON 与封装 `zoneOffset` 三处来源中提取 UTC 偏移分钟。
    private static func extractEntryTzOffsetMin(_ obj: [String: Any], envelopeZoneOffset: Int?) -> Int? {
        let fromEnvelope = normalizeTzOffsetMin(
            zoneOffset: envelopeZoneOffset,
            tzIn15Min: nil,
            tzOffsetMin: nil
        )
        let fromPayloadSec = normalizeTzOffsetMin(
            zoneOffset: intOrNil(numField(obj, "zone_offset", "zoneOffset")),
            tzIn15Min: nil,
            tzOffsetMin: nil
        )
        let from15Min = normalizeTzOffsetMin(
            zoneOffset: nil,
            tzIn15Min: intOrNil(numField(obj, "timezone", "tz")),
            tzOffsetMin: nil
        )

        // 三处来源中优先取合法非零偏移，避免固件默认 0 覆盖真实时区。
        let candidates: [Int] = [fromEnvelope, fromPayloadSec, from15Min].compactMap { $0 }
        if candidates.isEmpty { return nil }
        if let nonZero = candidates.first(where: { $0 != 0 }) { return nonZero }
        return candidates[0]
    }

    // MARK: - 心率

    static func parseHeartRateSamples(_ entries: [RawFitnessEntry]) -> [HeartRateSample] {
        var map: [Int: HeartRateSample] = [:]
        for entry in entries {
            guard let obj = parseJSONObject(entry.value) else { continue }
            let bpm = numField(obj, "bpm", "hr")
            let ts = numField(obj, "time") ?? Double(entry.time)
            guard let bpmVal = bpm, bpmVal >= 25, bpmVal <= 240, isValidEpochSec(ts) else { continue }
            guard let timestamp = floorInt(ts), let bpmInt = roundInt(bpmVal) else { continue }
            let tzOffsetMin = extractEntryTzOffsetMin(obj, envelopeZoneOffset: entry.zoneOffset)
            map[timestamp] = HeartRateSample(
                timestamp: timestamp,
                bpm: bpmInt,
                source: entry.key ?? "heart_rate",
                tzOffsetMin: tzOffsetMin
            )
        }
        return map.values.sorted { $0.timestamp < $1.timestamp }
    }

    static func parseRestingHeartRateSamples(
        _ entries: [RawFitnessEntry],
        timeZone: String?
    ) -> [RestingHrSample] {
        let fallbackTz = timeZone ?? defaultRestingTimeZone
        var byDate: [String: (sample: RestingHrSample, phone: Bool)] = [:]
        var dateOrder: [String] = []
        for entry in entries {
            guard let obj = parseJSONObject(entry.value) else { continue }
            let bpm = numField(obj, "bpm", "hr")
            let ts = numField(obj, "date_time", "time") ?? Double(entry.time)
            guard let bpmVal = bpm, bpmVal >= 30, bpmVal <= 130, isValidEpochSec(ts) else { continue }
            guard let timestamp = floorInt(ts), let bpmInt = roundInt(bpmVal) else { continue }
            let tzOffsetMin = extractEntryTzOffsetMin(obj, envelopeZoneOffset: entry.zoneOffset)
            let date = TimeUtil.formatDateWithTzOffset(
                timestamp,
                tzOffsetMin: tzOffsetMin,
                fallbackTimeZone: fallbackTz
            )
            let phone = isPhoneStream(entry.sid)
            let existing = byDate[date]
            let sample = RestingHrSample(
                timestamp: timestamp,
                date: date,
                bpm: bpmInt,
                tzOffsetMin: tzOffsetMin
            )
            // 同一天优先手环静息心率（非手机流），同级取时间戳不早于已有的最新样本。
            let shouldReplace: Bool
            if let ex = existing {
                shouldReplace = (ex.phone && !phone)
                    || (ex.phone == phone && ts >= Double(ex.sample.timestamp))
            } else {
                shouldReplace = true
            }
            if shouldReplace {
                if existing == nil { dateOrder.append(date) }
                byDate[date] = (sample: sample, phone: phone)
            }
        }
        return dateOrder.compactMap { byDate[$0]?.sample }.sorted { $0.date < $1.date }
    }

    // MARK: - 睡眠

    /// 在相邻睡眠分期之间补齐 ≥60 秒的清醒间隔（stage 5）。
    private static func fillAwakeGaps(_ rawStages: [SleepStage]) -> [SleepStage] {
        let sorted = rawStages.enumerated().sorted { a, b in
            a.element.startTime != b.element.startTime
                ? a.element.startTime < b.element.startTime
                : a.offset < b.offset
        }.map { $0.element }
        var out: [SleepStage] = []
        for i in 0..<sorted.count {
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

    static func parseSleepSessions(_ entries: [RawFitnessEntry]) -> [SleepSession] {
        var candidates: [SleepCandidate] = []

        for entry in entries {
            if let key = entry.key, !key.isEmpty, !sleepKeys.contains(key) { continue }
            guard let obj = parseJSONObject(entry.value) else { continue }

            let rawItems = obj["items"] as? [Any] ?? []
            var rawStages: [SleepStage] = []

            for item in rawItems {
                guard let rec = item as? [String: Any] else { continue }
                let startTime = numField(rec, "start_time", "startTime")
                let endTime = numField(rec, "end_time", "endTime")
                let state = numField(rec, "state", "stage")
                if let st = startTime, let et = endTime, st > 0, et > st, let sv = state,
                   let stInt = floorInt(st), let etInt = floorInt(et), let stageInt = roundInt(sv) {
                    rawStages.append(SleepStage(startTime: stInt, endTime: etInt, stage: stageInt))
                }
            }

            let stages = fillAwakeGaps(rawStages)
            let rawStart = numField(obj, "bedtime", "start_time") ?? Double(entry.time)
            let rawEnd = numField(obj, "wake_up_time", "end_time") ?? Double(entry.time)
            guard isValidEpochSec(rawStart), isValidEpochSec(rawEnd) else { continue }
            guard let startTime = floorInt(rawStart), let endTime = floorInt(rawEnd) else { continue }
            guard endTime > startTime else { continue }

            let rawBed = numField(obj, "bed_timestamp")
            let rawOutBed = numField(obj, "out_bed_timestamp")
            let inBedStartTs: Int?
            if let bed = rawBed, bed > 0, bed <= Double(startTime), Double(startTime) - bed <= 12 * 3600 {
                inBedStartTs = floorInt(bed)
            } else {
                inBedStartTs = nil
            }
            let inBedEndTs: Int?
            if let outBed = rawOutBed, outBed >= Double(endTime), outBed - Double(endTime) <= 12 * 3600 {
                inBedEndTs = floorInt(outBed)
            } else {
                inBedEndTs = nil
            }
            let inBedStart = inBedStartTs ?? startTime
            let inBedEnd = inBedEndTs ?? endTime

            func stageSumMin(_ code: Int) -> Double {
                var sum = 0.0
                for s in stages where s.stage == code {
                    sum += Double(s.endTime - s.startTime) / 60.0
                }
                return sum
            }

            let rawDeep = numField(obj, "sleep_deep_duration")
            let rawLight = numField(obj, "sleep_light_duration")
            let rawRem = numField(obj, "sleep_rem_duration")
            let rawAwake = numField(obj, "sleep_awake_duration")
            let deepMin = max(0, roundInt((rawDeep ?? -1) >= 0 ? rawDeep! : stageSumMin(3)) ?? 0)
            let lightMin = max(0, roundInt((rawLight ?? -1) >= 0 ? rawLight! : stageSumMin(2)) ?? 0)
            let remMin = max(0, roundInt((rawRem ?? -1) >= 0 ? rawRem! : stageSumMin(4)) ?? 0)
            let awakeMin = max(0, roundInt((rawAwake ?? -1) >= 0 ? rawAwake! : stageSumMin(5)) ?? 0)

            // `sleep_duration` 是用户目标时长；`duration` 才是实际睡眠分钟数。
            let rawDuration = numField(obj, "duration")
            let validDuration: Int
            if let d = rawDuration, d > 0, let r = roundInt(d) {
                validDuration = r
            } else {
                validDuration = 0
            }
            let stageTotal = deepMin + lightMin + remMin
            let spanMin = max(0, (roundInt(Double(endTime - startTime) / 60.0) ?? 0) - awakeMin)
            let totalAsleepMin = validDuration != 0 ? validDuration : (stageTotal != 0 ? stageTotal : spanMin)

            let inBedMin = max(totalAsleepMin, roundInt(Double(inBedEnd - inBedStart) / 60.0) ?? 0)
            let reportedEff = numField(obj, "sleep_efficiency")
            let efficiency: Int
            if let eff = reportedEff, eff >= 1, eff <= 100 {
                efficiency = roundInt(eff) ?? 0
            } else if inBedMin > 0 {
                efficiency = min(100, roundInt((Double(totalAsleepMin) / Double(inBedMin)) * 100.0) ?? 0)
            } else {
                efficiency = 0
            }

            let rawAvgHrv = numField(obj, "avg_hrv", "avgHrv")
            let avgHrvMs: Double? = rawAvgHrv != nil && rawAvgHrv! >= hrvMsMin && rawAvgHrv! <= hrvMsMax
                ? round1OrNil(rawAvgHrv!) : nil
            let rawMinHrv = numField(obj, "min_hrv", "minHrv")
            let minHrvMs: Double? = rawMinHrv != nil && rawMinHrv! >= hrvMsMin && rawMinHrv! <= hrvMsMax
                ? round1OrNil(rawMinHrv!) : nil
            let rawMaxHrv = numField(obj, "max_hrv", "maxHrv")
            let maxHrvMs: Double? = rawMaxHrv != nil && rawMaxHrv! >= hrvMsMin && rawMaxHrv! <= hrvMsMax
                ? round1OrNil(rawMaxHrv!) : nil
            let hrvAnalysisRaw = numField(obj, "hrv_analysis_timestamp", "hrvAnalysisTimestamp")
            let hrvAnalysisTimeSec: Int? = hrvAnalysisRaw != nil && hrvAnalysisRaw! > 0
                ? floorInt(hrvAnalysisRaw!) : nil
            let rawAvgHr = numField(obj, "avg_hr", "avgHr")
            let avgHr: Int? = rawAvgHr != nil && rawAvgHr! >= 25 && rawAvgHr! <= 220
                ? roundInt(rawAvgHr!) : nil
            let rawBreathRate = numField(
                obj,
                "avg_breath_rate",
                "avgBreathRate",
                "breath_rate",
                "respiratory_rate",
                "avg_respiratory_rate"
            )
            let breathRate: Double? = rawBreathRate != nil
                && rawBreathRate! >= breathRateMin && rawBreathRate! <= breathRateMax
                ? round1OrNil(rawBreathRate!) : nil
            let rawBreathQuality = numField(
                obj,
                "breath_quality",
                "breathQuality",
                "sleep_breath_quality",
                "breathing_score",
                "breath_score"
            )
            let breathQuality: Int? = rawBreathQuality != nil
                && rawBreathQuality! >= 1 && rawBreathQuality! <= 100
                ? roundInt(rawBreathQuality!) : nil
            let tzIn15Min = numField(obj, "timezone", "tz")
            let tzOffsetMin = extractEntryTzOffsetMin(obj, envelopeZoneOffset: entry.zoneOffset)

            let session = SleepSession(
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
            )
            candidates.append(SleepCandidate(session: session, phone: isPhoneStream(entry.sid)))
        }

        if candidates.isEmpty { return [] }

        // 先聚类可穿戴记录，避免跨段手机镜像把互不相交的手环片段桥接成一个会话。
        let wearableInput = candidates.filter { !$0.phone }.map { $0.session }
        var wearableSessions: [SleepSession] = Dedupe.dedupeSleepRecords(wearableInput)

        var survivingPhone: [SleepSession] = []
        for pc in candidates where pc.phone {
            let p = pc.session
            let pSpan = max(1, p.endTime - p.startTime)
            var coveredSec = 0
            var overlappingWearables: [Int] = []
            for (wi, w) in wearableSessions.enumerated() {
                let ov = min(p.endTime, w.endTime) - max(p.startTime, w.startTime)
                if ov > 0 || abs(p.startTime - w.startTime) <= 300 {
                    coveredSec += max(0, ov)
                    overlappingWearables.append(wi)
                }
            }
            let nearStart = overlappingWearables.contains {
                abs(p.startTime - wearableSessions[$0].startTime) <= 300
            }
            if !overlappingWearables.isEmpty
                && (Double(coveredSec) / Double(pSpan) >= 0.5 || nearStart) {
                for wi in overlappingWearables {
                    Dedupe.donateSleepSignals(&wearableSessions[wi], p)
                }
                if overlappingWearables.count == 1 {
                    Dedupe.donateSleepStagesIfMissing(&wearableSessions[overlappingWearables[0]], p)
                }
            } else {
                survivingPhone.append(p)
            }
        }
        let phoneSessions: [SleepSession] = Dedupe.dedupeSleepRecords(survivingPhone)
        return (wearableSessions + phoneSessions).enumerated().sorted { a, b in
            a.element.startTime != b.element.startTime
                ? a.element.startTime < b.element.startTime
                : a.offset < b.offset
        }.map { $0.element }
    }

    // MARK: - 血氧

    static func parseSpO2Samples(_ entries: [RawFitnessEntry]) -> [SpO2Sample] {
        var map: [Int: SpO2Sample] = [:]
        for entry in entries {
            guard let obj = parseJSONObject(entry.value) else { continue }
            let val = numField(obj, "spo2", "value")
            let ts = numField(obj, "time") ?? Double(entry.time)
            guard let v = val, v >= 70, v <= 100, isValidEpochSec(ts) else { continue }
            guard let timestamp = floorInt(ts), let value = roundInt(v) else { continue }
            let tzOffsetMin = extractEntryTzOffsetMin(obj, envelopeZoneOffset: entry.zoneOffset)
            map[timestamp] = SpO2Sample(timestamp: timestamp, value: value, tzOffsetMin: tzOffsetMin)
        }
        return map.values.sorted { $0.timestamp < $1.timestamp }
    }

    // MARK: - 压力

    /// 解析小米 Mi Fitness `stress` 与 `single_stress` 读数（1–100）。
    /// 拒绝 0/255 哨兵值；同一时间戳优先手环读数而非手机镜像。
    static func parseStressSamples(_ entries: [RawFitnessEntry]) -> [StressSample] {
        var byTs: [Int: (sample: StressSample, phone: Bool)] = [:]
        for entry in entries {
            guard let obj = parseJSONObject(entry.value) else { continue }
            let val = numField(obj, "stress", "value", "score")
            let ts = numField(obj, "time") ?? Double(entry.time)
            guard let v = val, v >= 1, v <= 100, isValidEpochSec(ts) else { continue }
            guard let floored = floorInt(ts), let value = roundInt(v) else { continue }
            let phone = isPhoneStream(entry.sid)
            let tzOffsetMin = extractEntryTzOffsetMin(obj, envelopeZoneOffset: entry.zoneOffset)
            let existing = byTs[floored]
            if let ex = existing {
                if !((ex.phone && !phone) || ex.phone == phone) { continue }
            }
            byTs[floored] = (
                sample: StressSample(
                    timestamp: floored,
                    value: value,
                    source: entry.key ?? "stress",
                    tzOffsetMin: tzOffsetMin
                ),
                phone: phone
            )
        }
        return byTs.values.map { $0.sample }.sorted { $0.timestamp < $1.timestamp }
    }

    // MARK: - 步数与卡路里（按本地整点聚合）

    private struct HourlyTotal {
        let timestamp: Int
        let total: Int
        let tzOffsetMin: Int?
    }

    /// 稳定按 `t` 升序（JS Array.prototype.sort 稳定）。
    private static func stableSortByT(_ list: [TzObservation]) -> [TzObservation] {
        list.enumerated().sorted { a, b in
            a.element.t != b.element.t ? a.element.t < b.element.t : a.offset < b.offset
        }.map { $0.element }
    }

    private static func findNearestTz(
        _ list: [TzObservation],
        targetT: Int,
        maxDeltaSec: Int
    ) -> Int? {
        if list.isEmpty { return nil }
        var lo = 0
        var hi = list.count - 1
        while lo < hi {
            let mid = (lo + hi) >> 1
            if list[mid].t < targetT {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        var bestTz: Int? = nil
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
    ) -> [HourlyTotal] {
        // Pass 1：解析合法行，并收集可穿戴时区观测，供非整点时区（如 Asia/Kolkata +5:30）
        // 中默认 0 的手机行对齐到与手环相同的本地整点桶，避免拆分与重复计数。
        var parsed: [HourlyRow] = []
        var wearableAllTz: [TzObservation] = []
        var wearableNonZeroTz: [TzObservation] = []

        for entry in entries {
            guard let obj = parseJSONObject(entry.value) else { continue }
            let val = numFieldAny(obj, fieldNames)
            let ts = numField(obj, "time") ?? Double(entry.time)
            guard let v = val, v >= 0, isValidEpochSec(ts) else { continue }
            guard let t = floorInt(ts), let rounded = roundInt(v) else { continue }
            let tzOffsetMin = extractEntryTzOffsetMin(obj, envelopeZoneOffset: entry.zoneOffset)
            let phone = isPhoneStream(entry.sid)
            let sidKey = (entry.sid ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            parsed.append(HourlyRow(t: t, val: rounded, phone: phone, sidKey: sidKey, tzOffsetMin: tzOffsetMin))
            if !phone, let tz = tzOffsetMin {
                wearableAllTz.append(TzObservation(t: t, tz: tz))
                if tz != 0 {
                    wearableNonZeroTz.append(TzObservation(t: t, tz: tz))
                }
            }
        }

        wearableAllTz = stableSortByT(wearableAllTz)
        wearableNonZeroTz = stableSortByT(wearableNonZeroTz)

        // Pass 2：按 `sid` 在每个本地整点桶内分区，区分手环与手机流。
        var bucketOrder: [Int] = []
        var buckets: [Int: HourBucket] = [:]

        for row in parsed {
            var effectiveTz = row.tzOffsetMin
            if effectiveTz == 0 {
                // 优先取同一 ±1h 窗口内的非零可穿戴偏移（处理默认 0 的手机或伴生行）；
                // 无即时匹配的手机行则查看最近 ±12h 内的可穿戴观测（保留真实的 UTC+0 用户）。
                if let nearbyNonZero = findNearestTz(wearableNonZeroTz, targetT: row.t, maxDeltaSec: 3600) {
                    effectiveTz = nearbyNonZero
                } else if row.phone {
                    if let nearestWearable = findNearestTz(wearableAllTz, targetT: row.t, maxDeltaSec: 43_200) {
                        effectiveTz = nearestWearable
                    }
                }
            }

            let hourTs = TimeUtil.floorToLocalHourWithOffset(
                row.t,
                tzOffsetMin: effectiveTz,
                fallbackTimeZone: timeZone
            )
            if buckets[hourTs] == nil {
                buckets[hourTs] = HourBucket()
                bucketOrder.append(hourTs)
            }
            if var bucket = buckets[hourTs] {
                if let tz = effectiveTz {
                    if row.phone {
                        if bucket.phoneTzOffsetMin == nil
                            || (bucket.phoneTzOffsetMin == 0 && tz != 0) {
                            bucket.phoneTzOffsetMin = tz
                        }
                    } else if bucket.wearableTzOffsetMin == nil
                        || (bucket.wearableTzOffsetMin == 0 && tz != 0) {
                        bucket.wearableTzOffsetMin = tz
                    }
                }
                if row.phone {
                    let prev = bucket.phoneBySid[row.sidKey]?[row.t] ?? 0
                    var stream = bucket.phoneBySid[row.sidKey] ?? [:]
                    stream[row.t] = max(prev, row.val)
                    bucket.phoneBySid[row.sidKey] = stream
                } else {
                    let prev = bucket.wearableBySid[row.sidKey]?[row.t] ?? 0
                    var stream = bucket.wearableBySid[row.sidKey] ?? [:]
                    stream[row.t] = max(prev, row.val)
                    bucket.wearableBySid[row.sidKey] = stream
                }
                buckets[hourTs] = bucket
            }
        }

        var out: [HourlyTotal] = []
        for hourTs in bucketOrder {
            guard let bucket = buckets[hourTs] else { continue }
            var bestWearableTotal = 0
            for stream in bucket.wearableBySid.values {
                var sum = 0
                for v in stream.values { sum += v }
                if sum > bestWearableTotal { bestWearableTotal = sum }
            }
            var bestPhoneTotal = 0
            for stream in bucket.phoneBySid.values {
                var sum = 0
                for v in stream.values { sum += v }
                if sum > bestPhoneTotal { bestPhoneTotal = sum }
            }
            let total = bestWearableTotal > 0 ? bestWearableTotal : bestPhoneTotal
            let winningTz: Int?
            if bestWearableTotal > 0 {
                winningTz = bucket.wearableTzOffsetMin ?? bucket.phoneTzOffsetMin
            } else {
                winningTz = bucket.phoneTzOffsetMin ?? bucket.wearableTzOffsetMin
            }
            out.append(HourlyTotal(timestamp: hourTs, total: total, tzOffsetMin: winningTz))
        }
        return out.sorted { $0.timestamp < $1.timestamp }
    }

    static func parseStepsRecords(
        _ entries: [RawFitnessEntry],
        timeZone: String? = nil
    ) -> [StepsRecord] {
        aggregateHourlyMetric(entries, fieldNames: ["steps", "step"], timeZone: timeZone).map {
            StepsRecord(timestamp: $0.timestamp, steps: $0.total, tzOffsetMin: $0.tzOffsetMin)
        }
    }

    static func parseCaloriesRecords(
        _ entries: [RawFitnessEntry],
        timeZone: String? = nil
    ) -> [CaloriesRecord] {
        aggregateHourlyMetric(entries, fieldNames: ["calories", "calorie", "cal"], timeZone: timeZone).map {
            CaloriesRecord(timestamp: $0.timestamp, calories: $0.total, tzOffsetMin: $0.tzOffsetMin)
        }
    }

    // MARK: - 转发（与参考 parsers.ts 末尾 re-export dedupeStoredWorkouts 对齐）

    /// 去重跨轮次同步得到的重叠运动行；等价于 `Dedupe.dedupeStoredWorkouts`。
    static func dedupeStoredWorkouts(_ rows: [StoredWorkoutRow]) -> [StoredWorkoutRow] {
        Dedupe.dedupeStoredWorkouts(rows)
    }

    // MARK: - 运动记录

    private static func parseElevationMeters(_ raw: Double?) -> Double? {
        guard let v = raw, v.isFinite, v >= 0, v <= 10000 else { return nil }
        return round1(v)
    }

    private static func parseTrainingEffect(_ raw: Double?) -> Double? {
        guard let v = raw, v.isFinite, v > 0, v <= 5.0 else { return nil }
        let rounded = round1(v)
        return rounded > 0 ? rounded : nil
    }

    private static func parseStrideCm(_ raw: Double?) -> Int? {
        guard let v = raw, v.isFinite else { return nil }
        // 明确区分米（0.3–2.5 m）与厘米（30–250 cm）
        if v >= 0.3 && v <= 2.5 { return roundInt(v * 100) }
        if v >= 30 && v <= 250 { return roundInt(v) }
        return nil
    }

    /// 非空且四舍五入后为正整数时返回 Double（用于 distanceM/calories/avgPaceSecPerKm）。
    private static func roundedDouble(_ v: Double?) -> Double? {
        guard let v = v else { return nil }
        guard let r = roundInt(v) else { return nil }
        return Double(r)
    }

    private static func parseHRZoneDurations(_ obj: [String: Any]) -> WorkoutHrZonesSec {
        func zone(_ keys: String...) -> Int {
            let raw = numFieldAny(obj, keys) ?? 0
            return max(0, roundInt(raw) ?? 0)
        }
        return WorkoutHrZonesSec(
            warmup: zone("hrm_warm_up_duration"),
            fatBurn: zone("hrm_fat_burning_duration"),
            aerobic: zone("hrm_aerobic_duration"),
            anaerobic: zone("hrm_anaerobic_duration"),
            extreme: zone("hrm_extreme_duration")
        )
    }

    static func parseSportRecords(_ rawList: [RawSportRecord]) -> [WorkoutRecord] {
        var deduped: [String: DedupedWorkout] = [:]
        var keyOrder: [String] = []

        for item in rawList {
            guard let obj = parseJSONObject(item.value) else { continue }
            let startRaw = numField(obj, "start_time", "time") ?? Double(item.time)
            let endRaw = numField(obj, "end_time")
            let durRaw = numField(obj, "duration")
            guard isValidEpochSec(startRaw) else { continue }

            guard let startTime = floorInt(startRaw) else { continue }
            let rawDuration: Double
            if let d = durRaw, d > 0 {
                rawDuration = d
            } else if let e = endRaw, e > Double(startTime) {
                rawDuration = e - Double(startTime)
            } else {
                rawDuration = 0
            }
            let durationSec = rawDuration.isFinite ? (roundInt(rawDuration) ?? 0) : 0
            guard startTime > 0, durationSec > 0 else { continue }

            let endSource: Double
            if let e = endRaw, e > Double(startTime) {
                endSource = e
            } else {
                endSource = Double(startTime + durationSec)
            }
            let endTime = floorInt(endSource) ?? (startTime + durationSec)

            let keyOrCategory = !item.key.isEmpty ? item.key : (item.category ?? "")
            let sportKey = (!keyOrCategory.isEmpty ? keyOrCategory : "workout")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let categoryOrKey = (item.category != nil && !item.category!.isEmpty) ? item.category! : item.key
            let category = (!categoryOrKey.isEmpty ? categoryOrKey : "workout")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            let distanceRaw = numField(obj, "distance")
            let caloriesRaw = numField(obj, "calories")
            let avgHrRaw = numField(obj, "avg_hrm", "avg_hr")
            let maxHrRaw = numField(obj, "max_hrm", "max_hr")
            let minHrRaw = numField(obj, "min_hrm", "min_hr")
            let avgPaceRaw = numField(obj, "avg_pace")
            let maxSpeedRaw = numField(obj, "max_speed")
            let stepsRaw = numField(obj, "steps")
            let avgCadenceRaw = numField(obj, "avg_cadence")
            let sportTypeRaw = numField(obj, "sport_type")

            let elevationGainM = parseElevationMeters(
                numField(obj, "rise_height", "elevation_gain", "total_ascent", "ascent")
            )
            let elevationLossM = parseElevationMeters(
                numField(obj, "fall_height", "elevation_loss", "total_descent", "descent")
            )
            let aerobicEffect = parseTrainingEffect(
                numField(obj, "aerobic_effect", "aerobic_train_effect", "train_effect", "training_effect")
            )
            let anaerobicEffect = parseTrainingEffect(
                numField(obj, "anaerobic_effect", "anaerobic_train_effect")
            )
            let recRaw = numField(obj, "recover_time", "recovery_time")
            let recRounded = recRaw != nil && recRaw!.isFinite ? roundInt(recRaw!) : nil
            let recoveryTimeHours: Int?
            if let r = recRounded, r >= 1, r <= 168 {
                recoveryTimeHours = r
            } else {
                recoveryTimeHours = nil
            }
            let avgStrideCm = parseStrideCm(
                numField(obj, "avg_stride", "avg_stride_length", "stride_length")
            )
            let gctRaw = numField(obj, "avg_ground_contact_time", "ground_contact_time", "avg_gct")
            let avgGroundContactMs: Int?
            if let g = gctRaw, g >= 100, g <= 600 {
                avgGroundContactMs = roundInt(g)
            } else {
                avgGroundContactMs = nil
            }
            let tzOffsetMin = extractEntryTzOffsetMin(obj, envelopeZoneOffset: item.zoneOffset)

            let record = WorkoutRecord(
                startTime: startTime,
                endTime: endTime,
                sportKey: sportKey,
                category: category,
                sportType: sportTypeRaw != nil ? roundInt(sportTypeRaw!) : nil,
                durationSec: durationSec,
                distanceM: distanceRaw != nil && distanceRaw! > 0 ? roundedDouble(distanceRaw) : nil,
                calories: caloriesRaw != nil && caloriesRaw! > 0 ? roundedDouble(caloriesRaw) : nil,
                avgHr: avgHrRaw != nil && avgHrRaw! >= 25 && avgHrRaw! <= 240 ? roundInt(avgHrRaw!) : nil,
                maxHr: maxHrRaw != nil && maxHrRaw! >= 25 && maxHrRaw! <= 240 ? roundInt(maxHrRaw!) : nil,
                minHr: minHrRaw != nil && minHrRaw! >= 25 && minHrRaw! <= 240 ? roundInt(minHrRaw!) : nil,
                avgPaceSecPerKm: avgPaceRaw != nil && avgPaceRaw! > 0 ? roundedDouble(avgPaceRaw) : nil,
                maxSpeedKmh: maxSpeedRaw != nil && maxSpeedRaw! > 0 ? round1OrNil(maxSpeedRaw!) : nil,
                steps: stepsRaw != nil && stepsRaw! > 0 ? roundInt(stepsRaw!) : nil,
                avgCadence: avgCadenceRaw != nil && avgCadenceRaw! > 0 ? roundInt(avgCadenceRaw!) : nil,
                zonesSec: parseHRZoneDurations(obj),
                elevationGainM: elevationGainM,
                elevationLossM: elevationLossM,
                aerobicEffect: aerobicEffect,
                anaerobicEffect: anaerobicEffect,
                recoveryTimeHours: recoveryTimeHours,
                avgStrideCm: avgStrideCm,
                avgGroundContactMs: avgGroundContactMs,
                tzOffsetMin: tzOffsetMin,
                weatherTempC: nil,
                weatherHumidityPct: nil,
                weatherDewPointC: nil,
                weatherCityId: nil
            )

            let key = "\(startTime):\(sportKey)"
            let richness = Dedupe.workoutRichnessScore(record, phone: isPhoneStream(item.sid))
            if let existing = deduped[key] {
                if richness > existing.richness {
                    var donor = record
                    Dedupe.donateWorkoutSignals(&donor, existing.record)
                    deduped[key] = DedupedWorkout(record: donor, richness: richness)
                } else {
                    var donor = existing.record
                    Dedupe.donateWorkoutSignals(&donor, record)
                    deduped[key] = DedupedWorkout(record: donor, richness: existing.richness)
                }
            } else {
                keyOrder.append(key)
                deduped[key] = DedupedWorkout(record: record, richness: richness)
            }
        }

        var items: [(record: WorkoutRecord, richness: Double)] = []
        items.reserveCapacity(keyOrder.count)
        for key in keyOrder {
            if let d = deduped[key] {
                items.append((record: d.record, richness: d.richness))
            }
        }
        return Dedupe.clusterAndMergeWorkouts(items)
    }
}
