import XCTest
@testable import MiHealth

/// 去重合并（Dedupe.swift）与 SQL 行编解码（SqlCodec.swift）黄金向量对拍。
/// 向量由 `scripts/golden/gen-dedupe.ts` 从参考 miband-pulse 的 `domain/dedupe.ts` 与
/// `storage/sqlCodec.ts` 直接生成，存入 `scripts/golden/fixtures/dedupe.json`。
final class DedupeGoldenTests: XCTestCase {

    // MARK: - JSON 解码辅助

    private func isNull(_ v: Any?) -> Bool {
        v == nil || v is NSNull
    }

    private func dict(_ obj: Any?, file: StaticString = #filePath, line: UInt = #line) -> [String: Any] {
        guard let d = obj as? [String: Any] else {
            XCTFail("expected dict, got \(String(describing: obj))", file: file, line: line)
            return [:]
        }
        return d
    }

    private func reqInt(_ obj: Any?, _ key: String, file: StaticString = #filePath, line: UInt = #line) -> Int {
        guard let v = dict(obj, file: file, line: line)[key] as? NSNumber else {
            XCTFail("missing int \(key)", file: file, line: line)
            return 0
        }
        return v.intValue
    }

    private func optInt(_ obj: Any?, _ key: String) -> Int? {
        guard let v = dict(obj)[key], !isNull(v), let n = v as? NSNumber else { return nil }
        return n.intValue
    }

    private func reqDouble(_ obj: Any?, _ key: String, file: StaticString = #filePath, line: UInt = #line) -> Double {
        guard let v = optDouble(obj, key) else {
            XCTFail("missing double \(key)", file: file, line: line)
            return 0
        }
        return v
    }

    private func optDouble(_ obj: Any?, _ key: String) -> Double? {
        guard let v = dict(obj)[key], !isNull(v), let n = v as? NSNumber else { return nil }
        return n.doubleValue
    }

    private func reqStr(_ obj: Any?, _ key: String, file: StaticString = #filePath, line: UInt = #line) -> String {
        guard let v = dict(obj, file: file, line: line)[key] as? String else {
            XCTFail("missing string \(key)", file: file, line: line)
            return ""
        }
        return v
    }

    private func decodeStage(_ obj: Any?) -> SleepStage {
        SleepStage(startTime: reqInt(obj, "startTime"), endTime: reqInt(obj, "endTime"), stage: reqInt(obj, "stage"))
    }

    private func decodeStages(_ obj: Any?) -> [SleepStage] {
        guard let arr = obj as? [[String: Any]] else { return [] }
        return arr.map { decodeStage($0) }
    }

    private func decodeZones(_ obj: Any?) -> WorkoutHrZonesSec {
        WorkoutHrZonesSec(
            warmup: reqInt(obj, "warmup"),
            fatBurn: reqInt(obj, "fatBurn"),
            aerobic: reqInt(obj, "aerobic"),
            anaerobic: reqInt(obj, "anaerobic"),
            extreme: reqInt(obj, "extreme")
        )
    }

    private func decodeSleep(_ obj: Any?, file: StaticString = #filePath, line: UInt = #line) -> SleepSession {
        let d = dict(obj, file: file, line: line)
        let start = reqInt(d, "startTime", file: file, line: line)
        let end = reqInt(d, "endTime", file: file, line: line)
        return SleepSession(
            startTime: start,
            endTime: end,
            inBedStart: optInt(d, "inBedStart") ?? start,
            inBedEnd: optInt(d, "inBedEnd") ?? end,
            inBedStartTs: optInt(d, "inBedStartTs"),
            inBedEndTs: optInt(d, "inBedEndTs"),
            durationMin: reqInt(d, "durationMin", file: file, line: line),
            deepMin: reqInt(d, "deepMin", file: file, line: line),
            lightMin: reqInt(d, "lightMin", file: file, line: line),
            remMin: reqInt(d, "remMin", file: file, line: line),
            awakeMin: reqInt(d, "awakeMin", file: file, line: line),
            efficiency: reqInt(d, "efficiency", file: file, line: line),
            stages: decodeStages(d["stages"]),
            avgHrvMs: optDouble(d, "avgHrvMs"),
            minHrvMs: optDouble(d, "minHrvMs"),
            maxHrvMs: optDouble(d, "maxHrvMs"),
            hrvAnalysisTimeSec: optInt(d, "hrvAnalysisTimeSec"),
            avgHr: optInt(d, "avgHr"),
            breathRate: optDouble(d, "breathRate"),
            breathQuality: optInt(d, "breathQuality"),
            tzIn15Min: optDouble(d, "tzIn15Min"),
            tzOffsetMin: optInt(d, "tzOffsetMin")
        )
    }

    /// 从 JSON 构造 `StoredSleepRow`：参考为 Omit<SleepSession, inBedStart|inBedEnd|tzIn15Min>，
    /// 按裁定给约定初值 `inBedStart = startTime`、`inBedEnd = endTime`、`tzIn15Min = nil`。
    private func decodeStoredSleep(_ obj: Any?, file: StaticString = #filePath, line: UInt = #line) -> StoredSleepRow {
        let s = decodeSleep(obj, file: file, line: line)
        let session = SleepSession(
            startTime: s.startTime,
            endTime: s.endTime,
            inBedStart: s.startTime,
            inBedEnd: s.endTime,
            inBedStartTs: s.inBedStartTs,
            inBedEndTs: s.inBedEndTs,
            durationMin: s.durationMin,
            deepMin: s.deepMin,
            lightMin: s.lightMin,
            remMin: s.remMin,
            awakeMin: s.awakeMin,
            efficiency: s.efficiency,
            stages: s.stages,
            avgHrvMs: s.avgHrvMs,
            minHrvMs: s.minHrvMs,
            maxHrvMs: s.maxHrvMs,
            hrvAnalysisTimeSec: s.hrvAnalysisTimeSec,
            avgHr: s.avgHr,
            breathRate: s.breathRate,
            breathQuality: s.breathQuality,
            tzIn15Min: nil,
            tzOffsetMin: s.tzOffsetMin
        )
        return StoredSleepRow(session: session, date: reqStr(obj, "date", file: file, line: line))
    }

    private func decodeWorkout(_ obj: Any?, file: StaticString = #filePath, line: UInt = #line) -> WorkoutRecord {
        let d = dict(obj, file: file, line: line)
        return WorkoutRecord(
            startTime: reqInt(d, "startTime", file: file, line: line),
            endTime: reqInt(d, "endTime", file: file, line: line),
            sportKey: reqStr(d, "sportKey", file: file, line: line),
            category: reqStr(d, "category", file: file, line: line),
            sportType: optInt(d, "sportType"),
            durationSec: reqInt(d, "durationSec", file: file, line: line),
            distanceM: optDouble(d, "distanceM"),
            calories: optDouble(d, "calories"),
            avgHr: optInt(d, "avgHr"),
            maxHr: optInt(d, "maxHr"),
            minHr: optInt(d, "minHr"),
            avgPaceSecPerKm: optDouble(d, "avgPaceSecPerKm"),
            maxSpeedKmh: optDouble(d, "maxSpeedKmh"),
            steps: optInt(d, "steps"),
            avgCadence: optInt(d, "avgCadence"),
            zonesSec: decodeZones(d["zonesSec"]),
            elevationGainM: optDouble(d, "elevationGainM"),
            elevationLossM: optDouble(d, "elevationLossM"),
            aerobicEffect: optDouble(d, "aerobicEffect"),
            anaerobicEffect: optDouble(d, "anaerobicEffect"),
            recoveryTimeHours: optInt(d, "recoveryTimeHours"),
            avgStrideCm: optInt(d, "avgStrideCm"),
            avgGroundContactMs: optInt(d, "avgGroundContactMs"),
            tzOffsetMin: optInt(d, "tzOffsetMin"),
            weatherTempC: optDouble(d, "weatherTempC"),
            weatherHumidityPct: optInt(d, "weatherHumidityPct"),
            weatherDewPointC: optDouble(d, "weatherDewPointC"),
            weatherCityId: (d["weatherCityId"] as? String)
        )
    }

    private func decodeStoredWorkout(_ obj: Any?, file: StaticString = #filePath, line: UInt = #line) -> StoredWorkoutRow {
        StoredWorkoutRow(workout: decodeWorkout(obj, file: file, line: line), date: reqStr(obj, "date", file: file, line: line))
    }

    private func decodeRawSleep(_ obj: Any?, file: StaticString = #filePath, line: UInt = #line) -> RawSleepSQLRow {
        let d = dict(obj, file: file, line: line)
        return RawSleepSQLRow(
            startTs: reqInt(d, "start_ts", file: file, line: line),
            endTs: reqInt(d, "end_ts", file: file, line: line),
            date: reqStr(d, "date", file: file, line: line),
            durationMin: reqInt(d, "duration_min", file: file, line: line),
            deepMin: reqInt(d, "deep_min", file: file, line: line),
            lightMin: reqInt(d, "light_min", file: file, line: line),
            remMin: reqInt(d, "rem_min", file: file, line: line),
            awakeMin: reqInt(d, "awake_min", file: file, line: line),
            efficiency: reqInt(d, "efficiency", file: file, line: line),
            stagesJSON: reqStr(d, "stages_json", file: file, line: line),
            avgHrv: optDouble(d, "avg_hrv"),
            minHrv: optDouble(d, "min_hrv"),
            maxHrv: optDouble(d, "max_hrv"),
            hrvTs: optInt(d, "hrv_ts"),
            avgHr: optInt(d, "avg_hr"),
            inBedStartTs: optInt(d, "in_bed_start_ts"),
            inBedEndTs: optInt(d, "in_bed_end_ts"),
            breathRate: optDouble(d, "breath_rate"),
            breathQuality: optInt(d, "breath_quality"),
            tzOffsetMin: optInt(d, "tz_offset_min")
        )
    }

    private func decodeRawWorkout(_ obj: Any?, file: StaticString = #filePath, line: UInt = #line) -> RawWorkoutSQLRow {
        let d = dict(obj, file: file, line: line)
        return RawWorkoutSQLRow(
            startTs: reqInt(d, "start_ts", file: file, line: line),
            endTs: reqInt(d, "end_ts", file: file, line: line),
            date: reqStr(d, "date", file: file, line: line),
            sportKey: reqStr(d, "sport_key", file: file, line: line),
            category: reqStr(d, "category", file: file, line: line),
            sportType: optInt(d, "sport_type"),
            durationSec: reqInt(d, "duration_sec", file: file, line: line),
            distanceM: optDouble(d, "distance_m"),
            calories: optDouble(d, "calories"),
            avgHr: optInt(d, "avg_hr"),
            maxHr: optInt(d, "max_hr"),
            minHr: optInt(d, "min_hr"),
            avgPace: optDouble(d, "avg_pace"),
            maxSpeed: optDouble(d, "max_speed"),
            steps: optInt(d, "steps"),
            avgCadence: optInt(d, "avg_cadence"),
            zonesJSON: reqStr(d, "zones_json", file: file, line: line),
            elevationGainM: optDouble(d, "elevation_gain_m"),
            elevationLossM: optDouble(d, "elevation_loss_m"),
            aerobicEffect: optDouble(d, "aerobic_effect"),
            anaerobicEffect: optDouble(d, "anaerobic_effect"),
            recoveryTimeHours: optInt(d, "recovery_time_hours"),
            avgStrideCm: optInt(d, "avg_stride_cm"),
            avgGroundContactMs: optInt(d, "avg_ground_contact_ms"),
            tzOffsetMin: optInt(d, "tz_offset_min"),
            weatherTempC: optDouble(d, "weather_temp_c"),
            weatherHumidityPct: optInt(d, "weather_humidity_pct"),
            weatherDewPointC: optDouble(d, "weather_dew_point_c"),
            weatherCityId: (d["weather_city_id"] as? String)
        )
    }

    // MARK: - 断言辅助

    private func assertOptDouble(
        _ a: Double?,
        _ b: Double?,
        _ msg: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        switch (a, b) {
        case (nil, nil): return
        case let (x?, y?): XCTAssertEqual(x, y, accuracy: 1e-9, msg, file: file, line: line)
        default:
            XCTFail("\(msg): \(String(describing: a)) vs \(String(describing: b))", file: file, line: line)
        }
    }

    /// 比较睡眠核心字段（参考 `StoredSleepRow` 不含 inBedStart/inBedEnd/tzIn15Min）。
    private func assertStoredSleepEqual(
        _ actual: StoredSleepRow,
        _ expected: StoredSleepRow,
        _ label: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let a = actual.session
        let e = expected.session
        XCTAssertEqual(actual.date, expected.date, "\(label) date", file: file, line: line)
        XCTAssertEqual(a.startTime, e.startTime, "\(label) startTime", file: file, line: line)
        XCTAssertEqual(a.endTime, e.endTime, "\(label) endTime", file: file, line: line)
        XCTAssertEqual(a.durationMin, e.durationMin, "\(label) durationMin", file: file, line: line)
        XCTAssertEqual(a.deepMin, e.deepMin, "\(label) deepMin", file: file, line: line)
        XCTAssertEqual(a.lightMin, e.lightMin, "\(label) lightMin", file: file, line: line)
        XCTAssertEqual(a.remMin, e.remMin, "\(label) remMin", file: file, line: line)
        XCTAssertEqual(a.awakeMin, e.awakeMin, "\(label) awakeMin", file: file, line: line)
        XCTAssertEqual(a.efficiency, e.efficiency, "\(label) efficiency", file: file, line: line)
        XCTAssertEqual(a.stages, e.stages, "\(label) stages", file: file, line: line)
        assertOptDouble(a.avgHrvMs, e.avgHrvMs, "\(label) avgHrvMs", file: file, line: line)
        assertOptDouble(a.minHrvMs, e.minHrvMs, "\(label) minHrvMs", file: file, line: line)
        assertOptDouble(a.maxHrvMs, e.maxHrvMs, "\(label) maxHrvMs", file: file, line: line)
        XCTAssertEqual(a.hrvAnalysisTimeSec, e.hrvAnalysisTimeSec, "\(label) hrvAnalysisTimeSec", file: file, line: line)
        XCTAssertEqual(a.avgHr, e.avgHr, "\(label) avgHr", file: file, line: line)
        assertOptDouble(a.breathRate, e.breathRate, "\(label) breathRate", file: file, line: line)
        XCTAssertEqual(a.breathQuality, e.breathQuality, "\(label) breathQuality", file: file, line: line)
        XCTAssertEqual(a.inBedStartTs, e.inBedStartTs, "\(label) inBedStartTs", file: file, line: line)
        XCTAssertEqual(a.inBedEndTs, e.inBedEndTs, "\(label) inBedEndTs", file: file, line: line)
        XCTAssertEqual(a.tzOffsetMin, e.tzOffsetMin, "\(label) tzOffsetMin", file: file, line: line)
    }

    private func assertSleepSessionEqual(
        _ a: SleepSession,
        _ e: SleepSession,
        _ label: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(a.startTime, e.startTime, "\(label) startTime", file: file, line: line)
        XCTAssertEqual(a.endTime, e.endTime, "\(label) endTime", file: file, line: line)
        XCTAssertEqual(a.inBedStart, e.inBedStart, "\(label) inBedStart", file: file, line: line)
        XCTAssertEqual(a.inBedEnd, e.inBedEnd, "\(label) inBedEnd", file: file, line: line)
        XCTAssertEqual(a.inBedStartTs, e.inBedStartTs, "\(label) inBedStartTs", file: file, line: line)
        XCTAssertEqual(a.inBedEndTs, e.inBedEndTs, "\(label) inBedEndTs", file: file, line: line)
        XCTAssertEqual(a.durationMin, e.durationMin, "\(label) durationMin", file: file, line: line)
        XCTAssertEqual(a.deepMin, e.deepMin, "\(label) deepMin", file: file, line: line)
        XCTAssertEqual(a.lightMin, e.lightMin, "\(label) lightMin", file: file, line: line)
        XCTAssertEqual(a.remMin, e.remMin, "\(label) remMin", file: file, line: line)
        XCTAssertEqual(a.awakeMin, e.awakeMin, "\(label) awakeMin", file: file, line: line)
        XCTAssertEqual(a.efficiency, e.efficiency, "\(label) efficiency", file: file, line: line)
        XCTAssertEqual(a.stages, e.stages, "\(label) stages", file: file, line: line)
        assertOptDouble(a.avgHrvMs, e.avgHrvMs, "\(label) avgHrvMs", file: file, line: line)
        assertOptDouble(a.minHrvMs, e.minHrvMs, "\(label) minHrvMs", file: file, line: line)
        assertOptDouble(a.maxHrvMs, e.maxHrvMs, "\(label) maxHrvMs", file: file, line: line)
        XCTAssertEqual(a.hrvAnalysisTimeSec, e.hrvAnalysisTimeSec, "\(label) hrvAnalysisTimeSec", file: file, line: line)
        XCTAssertEqual(a.avgHr, e.avgHr, "\(label) avgHr", file: file, line: line)
        assertOptDouble(a.breathRate, e.breathRate, "\(label) breathRate", file: file, line: line)
        XCTAssertEqual(a.breathQuality, e.breathQuality, "\(label) breathQuality", file: file, line: line)
        assertOptDouble(a.tzIn15Min, e.tzIn15Min, "\(label) tzIn15Min", file: file, line: line)
        XCTAssertEqual(a.tzOffsetMin, e.tzOffsetMin, "\(label) tzOffsetMin", file: file, line: line)
    }

    private func assertWorkoutEqual(
        _ a: WorkoutRecord,
        _ e: WorkoutRecord,
        _ label: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(a.startTime, e.startTime, "\(label) startTime", file: file, line: line)
        XCTAssertEqual(a.endTime, e.endTime, "\(label) endTime", file: file, line: line)
        XCTAssertEqual(a.sportKey, e.sportKey, "\(label) sportKey", file: file, line: line)
        XCTAssertEqual(a.category, e.category, "\(label) category", file: file, line: line)
        XCTAssertEqual(a.sportType, e.sportType, "\(label) sportType", file: file, line: line)
        XCTAssertEqual(a.durationSec, e.durationSec, "\(label) durationSec", file: file, line: line)
        assertOptDouble(a.distanceM, e.distanceM, "\(label) distanceM", file: file, line: line)
        assertOptDouble(a.calories, e.calories, "\(label) calories", file: file, line: line)
        XCTAssertEqual(a.avgHr, e.avgHr, "\(label) avgHr", file: file, line: line)
        XCTAssertEqual(a.maxHr, e.maxHr, "\(label) maxHr", file: file, line: line)
        XCTAssertEqual(a.minHr, e.minHr, "\(label) minHr", file: file, line: line)
        assertOptDouble(a.avgPaceSecPerKm, e.avgPaceSecPerKm, "\(label) avgPaceSecPerKm", file: file, line: line)
        assertOptDouble(a.maxSpeedKmh, e.maxSpeedKmh, "\(label) maxSpeedKmh", file: file, line: line)
        XCTAssertEqual(a.steps, e.steps, "\(label) steps", file: file, line: line)
        XCTAssertEqual(a.avgCadence, e.avgCadence, "\(label) avgCadence", file: file, line: line)
        XCTAssertEqual(a.zonesSec, e.zonesSec, "\(label) zonesSec", file: file, line: line)
        assertOptDouble(a.elevationGainM, e.elevationGainM, "\(label) elevationGainM", file: file, line: line)
        assertOptDouble(a.elevationLossM, e.elevationLossM, "\(label) elevationLossM", file: file, line: line)
        assertOptDouble(a.aerobicEffect, e.aerobicEffect, "\(label) aerobicEffect", file: file, line: line)
        assertOptDouble(a.anaerobicEffect, e.anaerobicEffect, "\(label) anaerobicEffect", file: file, line: line)
        XCTAssertEqual(a.recoveryTimeHours, e.recoveryTimeHours, "\(label) recoveryTimeHours", file: file, line: line)
        XCTAssertEqual(a.avgStrideCm, e.avgStrideCm, "\(label) avgStrideCm", file: file, line: line)
        XCTAssertEqual(a.avgGroundContactMs, e.avgGroundContactMs, "\(label) avgGroundContactMs", file: file, line: line)
        XCTAssertEqual(a.tzOffsetMin, e.tzOffsetMin, "\(label) tzOffsetMin", file: file, line: line)
        assertOptDouble(a.weatherTempC, e.weatherTempC, "\(label) weatherTempC", file: file, line: line)
        XCTAssertEqual(a.weatherHumidityPct, e.weatherHumidityPct, "\(label) weatherHumidityPct", file: file, line: line)
        assertOptDouble(a.weatherDewPointC, e.weatherDewPointC, "\(label) weatherDewPointC", file: file, line: line)
        XCTAssertEqual(a.weatherCityId, e.weatherCityId, "\(label) weatherCityId", file: file, line: line)
    }

    private func assertStoredWorkoutEqual(
        _ actual: StoredWorkoutRow,
        _ expected: StoredWorkoutRow,
        _ label: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(actual.date, expected.date, "\(label) date", file: file, line: line)
        assertWorkoutEqual(actual.workout, expected.workout, label, file: file, line: line)
    }

    private func assertParams<T>(
        _ actual: [T?],
        _ expected: [Any],
        _ label: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(actual.count, expected.count, "\(label) count", file: file, line: line)
        for i in 0..<min(actual.count, expected.count) {
            let el = "\(label)[\(i)]"
            let e = expected[i]
            guard let rawValue = actual[i] else {
                XCTAssertTrue(e is NSNull, "\(el) expected \(e), got nil", file: file, line: line)
                continue
            }
            if e is NSNull {
                XCTFail("\(el) expected null, got \(rawValue)", file: file, line: line)
                continue
            }
            let a: Any = rawValue
            if let ai = a as? Int {
                guard let en = e as? NSNumber else {
                    XCTFail("\(el) expected non-number \(e)", file: file, line: line); continue
                }
                XCTAssertEqual(Double(ai), en.doubleValue, accuracy: 0, el, file: file, line: line)
            } else if let ad = a as? Double {
                guard let en = e as? NSNumber else {
                    XCTFail("\(el) expected non-number \(e)", file: file, line: line); continue
                }
                XCTAssertEqual(ad, en.doubleValue, accuracy: 1e-9, el, file: file, line: line)
            } else if let as_ = a as? String {
                XCTAssertEqual(as_, e as? String, el, file: file, line: line)
            } else {
                XCTFail("\(el) unsupported param type \(type(of: a))", file: file, line: line)
            }
        }
    }

    // MARK: - 1) mergedIntervalSec / sleepRecordsOverlap

    func test_mergedIntervalSec_matches_reference() throws {
        let j = try Golden.load("dedupe")
        let section = try XCTUnwrap(j["mergedIntervalSec"] as? [String: Any])
        let list = try XCTUnwrap(section["cases"] as? [[String: Any]])
        XCTAssertGreaterThan(list.count, 0)
        for (idx, c) in list.enumerated() {
            let raw = try XCTUnwrap(c["intervals"] as? [[String: Any]])
            let intervals = raw.map { TimeInterval(start: reqInt($0, "start"), end: reqInt($0, "end")) }
            let exp = reqInt(c, "expected")
            XCTAssertEqual(Dedupe.mergedIntervalSec(intervals), exp, "mergedIntervalSec case \(idx)")
        }
    }

    func test_sleepRecordsOverlap_matches_reference() throws {
        let j = try Golden.load("dedupe")
        let section = try XCTUnwrap(j["sleepRecordsOverlap"] as? [String: Any])
        let list = try XCTUnwrap(section["cases"] as? [[String: Any]])
        XCTAssertGreaterThan(list.count, 0)
        for (idx, c) in list.enumerated() {
            let a = decodeSleep(c["a"])
            let b = decodeSleep(c["b"])
            let exp = try XCTUnwrap((c["expected"] as? NSNumber)?.boolValue, "case \(idx) expected")
            XCTAssertEqual(Dedupe.sleepRecordsOverlap(a, b), exp, "sleepRecordsOverlap session case \(idx)")
            // 重叠判定只使用 startTime/endTime；fixture 的 a/b 为 SleepSession 形状（无 date），
            // 构造 StoredSleepRow 时补任意占位 date 即可。
            let sa = StoredSleepRow(session: a, date: "1970-01-01")
            let sb = StoredSleepRow(session: b, date: "1970-01-01")
            XCTAssertEqual(
                Dedupe.sleepRecordsOverlap(sa, sb),
                exp,
                "sleepRecordsOverlap stored case \(idx)"
            )
        }
    }

    // MARK: - 2) donateSleepSignals / donateSleepStagesIfMissing

    func test_donateSleepSignals_matches_reference() throws {
        let j = try Golden.load("dedupe")
        for key in ["donateSleepSignals", "donateSleepSignalsOutOfWindow"] {
            let section = try XCTUnwrap(j[key] as? [String: Any], key)
            var target = decodeSleep(section["target"])
            let donor = decodeSleep(section["donor"])
            let expected = decodeSleep(section["expected"])
            Dedupe.donateSleepSignals(&target, donor)
            assertSleepSessionEqual(target, expected, key)
            // donor 的 HRV/HR/呼吸字段应全部复制到缺失的 target
            XCTAssertEqual(target.avgHrvMs, expected.avgHrvMs, "\(key) avgHrvMs")
            XCTAssertEqual(target.hrvAnalysisTimeSec, expected.hrvAnalysisTimeSec, "\(key) hrvAnalysisTimeSec")
        }
    }

    func test_donateSleepStagesIfMissing_matches_reference() throws {
        let j = try Golden.load("dedupe")
        let section = try XCTUnwrap(j["donateSleepStagesIfMissing"] as? [String: Any])
        var target = decodeStoredSleep(section["target"])
        let donor = decodeStoredSleep(section["donor"])
        let expected = decodeStoredSleep(section["expected"])
        Dedupe.donateSleepStagesIfMissing(&target, donor)
        assertStoredSleepEqual(target, expected, "donateSleepStagesIfMissing")
        // 目标原无 stage 分钟数，应继承 donor 的 deep/light/rem/awake/efficiency 与几何
        XCTAssertEqual(target.session.deepMin, 95)
        XCTAssertEqual(target.session.lightMin, 225)
        XCTAssertEqual(target.session.remMin, 100)
        XCTAssertEqual(target.session.awakeMin, 10)
        XCTAssertEqual(target.session.efficiency, 96)
        XCTAssertEqual(target.session.durationMin, 420)
        XCTAssertEqual(target.session.startTime, donor.session.startTime)
        XCTAssertEqual(target.session.endTime, donor.session.endTime)
        XCTAssertEqual(target.session.stages.count, 2)
        XCTAssertEqual(target.date, "2025-12-11")
    }

    // MARK: - 3) dedupeStoredSleepRows 黄金场景

    func test_dedupeStoredSleepRows_matches_reference() throws {
        let j = try Golden.load("dedupe")
        let section = try XCTUnwrap(j["dedupeStoredSleepRows"] as? [String: Any])
        let scenarios = try XCTUnwrap(section["scenarios"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(scenarios.count, 8)
        var seen = Set<String>()

        for sc in scenarios {
            let name = reqStr(sc, "name")
            seen.insert(name)
            let input = (sc["input"] as? [[String: Any]] ?? []).map { decodeStoredSleep($0) }
            let expected = (sc["expected"] as? [[String: Any]] ?? []).map { decodeStoredSleep($0) }
            let actual = Dedupe.dedupeStoredSleepRows(input)
            XCTAssertEqual(actual.count, expected.count, "\(name) count")
            for (i, row) in actual.enumerated() where i < expected.count {
                assertStoredSleepEqual(row, expected[i], "\(name)[\(i)]")
            }
        }

        let expectedNames: Set<String> = [
            "empty", "single", "overlap_fragment_donates_hrv", "overlap_stage_missing_donated",
            "non_overlapping_kept", "multi_row_cluster", "spanning_summary_suppressed",
            "full_night_vs_short_hrv_fragment", "near_full_threshold_ranking",
            "split_night_with_full_summary",
        ]
        XCTAssertEqual(seen, expectedNames)
    }

    // MARK: - 4) workoutRichnessScore / dedupeStoredWorkouts 黄金场景

    func test_workoutRichnessScore_matches_reference() throws {
        let j = try Golden.load("dedupe")
        let section = try XCTUnwrap(j["workoutRichnessScore"] as? [String: Any])
        let list = try XCTUnwrap(section["cases"] as? [[String: Any]])
        XCTAssertGreaterThan(list.count, 0)
        for (idx, c) in list.enumerated() {
            let record = decodeWorkout(c["record"])
            let phone = try XCTUnwrap((c["phone"] as? NSNumber)?.boolValue, "case \(idx) phone")
            let exp = reqDouble(c, "expected")
            XCTAssertEqual(Dedupe.workoutRichnessScore(record, phone: phone), exp, accuracy: 1e-9, "richness case \(idx)")
        }
    }

    func test_dedupeStoredWorkouts_matches_reference() throws {
        let j = try Golden.load("dedupe")
        let section = try XCTUnwrap(j["dedupeStoredWorkouts"] as? [String: Any])
        let scenarios = try XCTUnwrap(section["scenarios"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(scenarios.count, 7)
        var seen = Set<String>()

        for sc in scenarios {
            let name = reqStr(sc, "name")
            seen.insert(name)
            let input = (sc["input"] as? [[String: Any]] ?? []).map { decodeStoredWorkout($0) }
            let expected = (sc["expected"] as? [[String: Any]] ?? []).map { decodeStoredWorkout($0) }
            let actual = Dedupe.dedupeStoredWorkouts(input)
            XCTAssertEqual(actual.count, expected.count, "\(name) count")
            for (i, row) in actual.enumerated() where i < expected.count {
                assertStoredWorkoutEqual(row, expected[i], "\(name)[\(i)]")
            }
        }

        let expectedNames: Set<String> = [
            "empty", "single", "same_sport_overlap_keep_richest",
            "same_sport_overlap_reversed_input", "different_sport_overlap_merged",
            "non_overlapping_desc_order", "overlap_below_threshold_kept_separate",
            "zero_end_fallback_duration",
        ]
        XCTAssertEqual(seen, expectedNames)
    }

    // MARK: - 5) encode*Params 与紧凑 JSON

    func test_encodeParams_match_reference() throws {
        let j = try Golden.load("dedupe")
        let sec = try XCTUnwrap(j["encodeParams"] as? [String: Any])
        let tz = reqStr(sec, "timeZone")

        // sleep
        let sleepSec = try XCTUnwrap(sec["sleep"] as? [String: Any])
        let sleep = decodeSleep(sleepSec["input"])
        let sleepExpected = try XCTUnwrap(sleepSec["expected"] as? [Any])
        let sleepParams = SqlCodec.encodeSleep(sleep, timeZone: tz)
        assertParams(sleepParams, sleepExpected, "encodeSleep")
        let stagesJSON = try XCTUnwrap(sleepSec["stagesJSON"] as? String)
        XCTAssertEqual(SqlCodec.stagesJSON(sleep.stages), stagesJSON, "stages_json 与 TS JSON.stringify 一致")
        XCTAssertEqual(try XCTUnwrap(sleepExpected[9] as? String), stagesJSON, "stages_json 位于第 10 列")

        // sleepMinimal
        let sleepMinSec = try XCTUnwrap(sec["sleepMinimal"] as? [String: Any])
        let sleepMin = decodeSleep(sleepMinSec["input"])
        assertParams(
            SqlCodec.encodeSleep(sleepMin, timeZone: tz),
            try XCTUnwrap(sleepMinSec["expected"] as? [Any]),
            "encodeSleep minimal"
        )

        // workout
        let workoutSec = try XCTUnwrap(sec["workout"] as? [String: Any])
        let workout = decodeWorkout(workoutSec["input"])
        let workoutExpected = try XCTUnwrap(workoutSec["expected"] as? [Any])
        let workoutParams = SqlCodec.encodeWorkout(workout, timeZone: tz)
        assertParams(workoutParams, workoutExpected, "encodeWorkout")
        let zonesJSON = try XCTUnwrap(workoutSec["zonesJSON"] as? String)
        XCTAssertEqual(SqlCodec.zonesJSON(workout.zonesSec), zonesJSON, "zones_json 与 TS JSON.stringify 一致")
        XCTAssertEqual(try XCTUnwrap(workoutExpected[16] as? String), zonesJSON, "zones_json 位于第 17 列")
        XCTAssertEqual(SqlCodec.emptyWorkoutZonesJSON, "{\"warmup\":0,\"fatBurn\":0,\"aerobic\":0,\"anaerobic\":0,\"extreme\":0}")

        // workoutMinimal
        let workoutMinSec = try XCTUnwrap(sec["workoutMinimal"] as? [String: Any])
        let workoutMin = decodeWorkout(workoutMinSec["input"])
        assertParams(
            SqlCodec.encodeWorkout(workoutMin, timeZone: tz),
            try XCTUnwrap(workoutMinSec["expected"] as? [Any]),
            "encodeWorkout minimal"
        )

        // heartRate
        for (key, hasSource) in [("heartRate", false), ("heartRateExplicit", true)] {
            let c = try XCTUnwrap(sec[key] as? [String: Any], key)
            let input = dict(c["input"])
            let sample = HeartRateSample(
                timestamp: reqInt(input, "timestamp"),
                bpm: reqInt(input, "bpm"),
                source: hasSource ? (input["source"] as? String) : nil,
                tzOffsetMin: optInt(input, "tzOffsetMin")
            )
            assertParams(
                SqlCodec.encodeHeartRate(sample, timeZone: tz),
                try XCTUnwrap(c["expected"] as? [Any]),
                key
            )
        }

        // restingHr
        do {
            let c = try XCTUnwrap(sec["restingHr"] as? [String: Any])
            let input = dict(c["input"])
            let s = RestingHrSample(
                timestamp: reqInt(input, "timestamp"),
                date: reqStr(input, "date"),
                bpm: reqInt(input, "bpm"),
                tzOffsetMin: optInt(input, "tzOffsetMin")
            )
            assertParams(SqlCodec.encodeRestingHr(s), try XCTUnwrap(c["expected"] as? [Any]), "encodeRestingHr")
        }

        // spo2
        do {
            let c = try XCTUnwrap(sec["spo2"] as? [String: Any])
            let input = dict(c["input"])
            let s = SpO2Sample(
                timestamp: reqInt(input, "timestamp"),
                value: reqInt(input, "value"),
                tzOffsetMin: optInt(input, "tzOffsetMin")
            )
            assertParams(SqlCodec.encodeSpO2(s, timeZone: tz), try XCTUnwrap(c["expected"] as? [Any]), "encodeSpO2")
        }

        // stress
        for (key, hasSource) in [("stress", false), ("stressExplicit", true)] {
            let c = try XCTUnwrap(sec[key] as? [String: Any], key)
            let input = dict(c["input"])
            let s = StressSample(
                timestamp: reqInt(input, "timestamp"),
                value: reqInt(input, "value"),
                source: hasSource ? (input["source"] as? String) : nil,
                tzOffsetMin: optInt(input, "tzOffsetMin")
            )
            assertParams(SqlCodec.encodeStress(s, timeZone: tz), try XCTUnwrap(c["expected"] as? [Any]), key)
        }

        // steps
        do {
            let c = try XCTUnwrap(sec["steps"] as? [String: Any])
            let input = dict(c["input"])
            let s = StepsRecord(
                timestamp: reqInt(input, "timestamp"),
                steps: reqInt(input, "steps"),
                tzOffsetMin: optInt(input, "tzOffsetMin")
            )
            assertParams(SqlCodec.encodeSteps(s, timeZone: tz), try XCTUnwrap(c["expected"] as? [Any]), "encodeSteps")
        }

        // calories
        do {
            let c = try XCTUnwrap(sec["calories"] as? [String: Any])
            let input = dict(c["input"])
            let s = CaloriesRecord(
                timestamp: reqInt(input, "timestamp"),
                calories: reqInt(input, "calories"),
                tzOffsetMin: optInt(input, "tzOffsetMin")
            )
            assertParams(
                SqlCodec.encodeCalories(s, timeZone: tz),
                try XCTUnwrap(c["expected"] as? [Any]),
                "encodeCalories"
            )
        }
    }

    // MARK: - 6) mapSleepRow / mapWorkoutRow

    func test_mapRows_match_reference() throws {
        let j = try Golden.load("dedupe")
        let sec = try XCTUnwrap(j["mapRows"] as? [String: Any])

        let sleepCases = try XCTUnwrap(sec["sleep"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(sleepCases.count, 4)
        for (idx, c) in sleepCases.enumerated() {
            let raw = decodeRawSleep(c["input"])
            let expected = decodeStoredSleep(c["expected"])
            let mapped = SqlCodec.mapSleepRow(raw)
            assertStoredSleepEqual(mapped, expected, "mapSleepRow[\(idx)]")
            // 裁定约定：SQL 行不含 inBedStart/inBedEnd/tzIn15Min
            XCTAssertEqual(mapped.session.inBedStart, raw.startTs, "mapSleepRow[\(idx)] inBedStart = start_ts")
            XCTAssertEqual(mapped.session.inBedEnd, raw.endTs, "mapSleepRow[\(idx)] inBedEnd = end_ts")
            XCTAssertNil(mapped.session.tzIn15Min, "mapSleepRow[\(idx)] tzIn15Min = nil")
        }
        // 非法 JSON / null stages_json 均退化为空数组
        XCTAssertEqual(SqlCodec.mapSleepRow(decodeRawSleep(sleepCases[1]["input"])).session.stages, [])
        XCTAssertEqual(SqlCodec.mapSleepRow(decodeRawSleep(sleepCases[2]["input"])).session.stages, [])
        XCTAssertEqual(SqlCodec.mapSleepRow(decodeRawSleep(sleepCases[3]["input"])).session.stages, [])

        let workoutCases = try XCTUnwrap(sec["workout"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(workoutCases.count, 4)
        for (idx, c) in workoutCases.enumerated() {
            let raw = decodeRawWorkout(c["input"])
            let expected = decodeStoredWorkout(c["expected"])
            let mapped = SqlCodec.mapWorkoutRow(raw)
            assertStoredWorkoutEqual(mapped, expected, "mapWorkoutRow[\(idx)]")
        }
        // zones_json 缺键补 0 / 非法 JSON 全 0 / 数组保持全 0
        XCTAssertEqual(SqlCodec.mapWorkoutRow(decodeRawWorkout(workoutCases[1]["input"])).workout.zonesSec.aerobic, 120)
        XCTAssertEqual(SqlCodec.mapWorkoutRow(decodeRawWorkout(workoutCases[2]["input"])).workout.zonesSec, SqlCodec.emptyWorkoutZones)
        XCTAssertEqual(SqlCodec.mapWorkoutRow(decodeRawWorkout(workoutCases[3]["input"])).workout.zonesSec, SqlCodec.emptyWorkoutZones)
    }

    // MARK: - 7) mergeSleepRowInMemory / mergeWorkoutRowInMemory

    func test_mergeInMemory_matches_reference() throws {
        let j = try Golden.load("dedupe")
        let sec = try XCTUnwrap(j["mergeInMemory"] as? [String: Any])
        let tz = reqStr(sec, "timeZone")

        let sleepCases = try XCTUnwrap(sec["sleep"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(sleepCases.count, 6)
        for c in sleepCases {
            let name = reqStr(c, "name")
            let existing: StoredSleepRow? = isNull(c["existing"]) ? nil : decodeStoredSleep(c["existing"])
            let incoming = decodeSleep(c["incoming"])
            let expected = decodeStoredSleep(c["expected"])
            let actual = SqlCodec.mergeSleepRowInMemory(existing: existing, incoming: incoming, timeZone: tz)
            assertStoredSleepEqual(actual, expected, "mergeSleep[\(name)]")
            // 约定：合并后 inBedStart/inBedEnd 由 inBedStartTs/inBedEndTs 或起止时间决定
            XCTAssertEqual(
                actual.session.inBedStart,
                actual.session.inBedStartTs ?? actual.session.startTime,
                "mergeSleep[\(name)] inBedStart"
            )
            XCTAssertEqual(
                actual.session.inBedEnd,
                actual.session.inBedEndTs ?? actual.session.endTime,
                "mergeSleep[\(name)] inBedEnd"
            )
        }

        let workoutCases = try XCTUnwrap(sec["workout"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(workoutCases.count, 4)
        for c in workoutCases {
            let name = reqStr(c, "name")
            let existing: StoredWorkoutRow? = isNull(c["existing"]) ? nil : decodeStoredWorkout(c["existing"])
            let incoming = decodeWorkout(c["incoming"])
            let expected = decodeStoredWorkout(c["expected"])
            let actual = SqlCodec.mergeWorkoutRowInMemory(existing: existing, incoming: incoming, timeZone: tz)
            assertStoredWorkoutEqual(actual, expected, "mergeWorkout[\(name)]")
        }
    }

    // MARK: - 8) 列顺序 / Upsert 规格

    func test_sqlSpecs_match_reference() throws {
        let j = try Golden.load("dedupe")
        let sec = try XCTUnwrap(j["sqlSpecs"] as? [String: Any])

        let sleepCols = try XCTUnwrap(sec["sleepColumns"] as? [String])
        let workoutCols = try XCTUnwrap(sec["workoutColumns"] as? [String])
        XCTAssertEqual(SleepRowSQL.columns, sleepCols)
        XCTAssertEqual(WorkoutRowSQL.columns, workoutCols)
        XCTAssertEqual(sleepCols.count, 20)
        XCTAssertEqual(workoutCols.count, 29)
        XCTAssertEqual(SqlCodec.emptyWorkoutZonesJSON, reqStr(sec, "emptyWorkoutZonesJSON"))
        XCTAssertEqual(MetricUpsertSpecs.standalone.sleep.singleRowSql, reqStr(sec, "sleepSingleRowSql"))
        XCTAssertEqual(MetricUpsertSpecs.standalone.workouts.singleRowSql, reqStr(sec, "workoutSingleRowSql"))

        let colsPerRow = try XCTUnwrap(sec["colsPerRow"] as? [String: Any])
        XCTAssertEqual(MetricUpsertSpecs.standalone.heartRate.colsPerRow, reqInt(colsPerRow, "heartRate"))
        XCTAssertEqual(MetricUpsertSpecs.standalone.restingHr.colsPerRow, reqInt(colsPerRow, "restingHr"))
        XCTAssertEqual(MetricUpsertSpecs.standalone.sleep.colsPerRow, reqInt(colsPerRow, "sleep"))
        XCTAssertEqual(MetricUpsertSpecs.standalone.spo2.colsPerRow, reqInt(colsPerRow, "spo2"))
        XCTAssertEqual(MetricUpsertSpecs.standalone.stress.colsPerRow, reqInt(colsPerRow, "stress"))
        XCTAssertEqual(MetricUpsertSpecs.standalone.steps.colsPerRow, reqInt(colsPerRow, "steps"))
        XCTAssertEqual(MetricUpsertSpecs.standalone.calories.colsPerRow, reqInt(colsPerRow, "calories"))
        XCTAssertEqual(MetricUpsertSpecs.standalone.workouts.colsPerRow, reqInt(colsPerRow, "workouts"))
    }

    // MARK: - 9) 显式语义断言（独立于 golden 的复核）

    func test_empty_inputs_return_empty() {
        XCTAssertEqual(Dedupe.mergedIntervalSec([]), 0)
        XCTAssertTrue(Dedupe.dedupeStoredSleepRows([]).isEmpty)
        XCTAssertTrue(Dedupe.dedupeStoredWorkouts([]).isEmpty)
        let emptySessions: [SleepSession] = []
        XCTAssertTrue(Dedupe.dedupeSleepRecords(emptySessions).isEmpty)
    }

    func test_dedupe_single_row_is_returned_unchanged() {
        let row = StoredSleepRow(session: SleepSession(
            startTime: 1000, endTime: 1000 + 420 * 60, inBedStart: 1000, inBedEnd: 1000 + 420 * 60,
            inBedStartTs: nil, inBedEndTs: nil, durationMin: 420,
            deepMin: 95, lightMin: 225, remMin: 100, awakeMin: 10, efficiency: 96,
            stages: [SleepStage(startTime: 1000, endTime: 4600, stage: 3)],
            avgHrvMs: 62, minHrvMs: 40, maxHrvMs: 88, hrvAnalysisTimeSec: 2000, avgHr: 52,
            breathRate: 14.2, breathQuality: 90, tzIn15Min: nil, tzOffsetMin: 480
        ), date: "2025-12-10")
        XCTAssertEqual(Dedupe.dedupeStoredSleepRows([row]), [row])
        let workout = StoredWorkoutRow(workout: WorkoutRecord(
            startTime: 2000, endTime: 3800, sportKey: "outdoor_running", category: "running",
            sportType: 1, durationSec: 1800, distanceM: 5000, calories: 340, avgHr: 152,
            maxHr: 170, minHr: 115, avgPaceSecPerKm: 360, maxSpeedKmh: 12.5, steps: 4500,
            avgCadence: 155, zonesSec: WorkoutHrZonesSec(warmup: 60, fatBurn: 300, aerobic: 840, anaerobic: 600, extreme: 0),
            elevationGainM: 42, elevationLossM: 38, aerobicEffect: 3.4, anaerobicEffect: 1.2,
            recoveryTimeHours: 24, avgStrideCm: 108, avgGroundContactMs: 245, tzOffsetMin: 480,
            weatherTempC: 21.5, weatherHumidityPct: 65, weatherDewPointC: 14.8, weatherCityId: "taipei"
        ), date: "2025-12-10")
        XCTAssertEqual(Dedupe.dedupeStoredWorkouts([workout]), [workout])
    }

    func test_overlapping_stored_sleep_rows_merge_and_donate_signals() {
        let t0 = 1765300000
        // 无 stage 无 HRV 的行 + 带 HRV 的短片段 + 带 stage 的整夜：合并为一簇
        let fullNight = StoredSleepRow(session: SleepSession(
            startTime: t0, endTime: t0 + 420 * 60, inBedStart: t0, inBedEnd: t0 + 420 * 60,
            inBedStartTs: nil, inBedEndTs: nil, durationMin: 420,
            deepMin: 95, lightMin: 225, remMin: 100, awakeMin: 10, efficiency: 96,
            stages: [
                SleepStage(startTime: t0, endTime: t0 + 7200, stage: 3),
                SleepStage(startTime: t0 + 7200, endTime: t0 + 420 * 60, stage: 2),
            ],
            avgHrvMs: nil, minHrvMs: nil, maxHrvMs: nil, hrvAnalysisTimeSec: nil, avgHr: nil,
            breathRate: nil, breathQuality: nil, tzIn15Min: nil, tzOffsetMin: 480
        ), date: "2025-12-10")
        let hrvFragment = StoredSleepRow(session: SleepSession(
            startTime: t0 + 60 * 60, endTime: t0 + 180 * 60, inBedStart: t0 + 60 * 60,
            inBedEnd: t0 + 180 * 60, inBedStartTs: t0 + 60 * 60, inBedEndTs: t0 + 180 * 60,
            durationMin: 120, deepMin: 0, lightMin: 0, remMin: 0, awakeMin: 0, efficiency: 0,
            stages: [], avgHrvMs: 68.5, minHrvMs: 55, maxHrvMs: 82,
            hrvAnalysisTimeSec: t0 + 180 * 60, avgHr: 51,
            breathRate: nil, breathQuality: nil, tzIn15Min: nil, tzOffsetMin: 480
        ), date: "2025-12-10")

        let merged = Dedupe.dedupeStoredSleepRows([hrvFragment, fullNight])
        XCTAssertEqual(merged.count, 1)
        let m = merged[0]
        XCTAssertEqual(m.date, "2025-12-10")
        XCTAssertEqual(m.session.startTime, t0)
        XCTAssertEqual(m.session.endTime, t0 + 420 * 60)
        XCTAssertEqual(m.session.durationMin, 420)
        XCTAssertEqual(m.session.avgHrvMs, 68.5)
        XCTAssertEqual(m.session.minHrvMs, 55)
        XCTAssertEqual(m.session.maxHrvMs, 82)
        XCTAssertEqual(m.session.hrvAnalysisTimeSec, t0 + 180 * 60)
        XCTAssertEqual(m.session.avgHr, 51)
        XCTAssertEqual(m.session.stages.count, 2)
        XCTAssertEqual(m.session.deepMin, 95)
        // donor 的 inBedStartTs 与主行 startTime 相差 3600s > 600s，不捐赠 inBedStartTs/inBedStart
        XCTAssertNil(m.session.inBedStartTs)
        XCTAssertEqual(m.session.inBedStart, t0)
        XCTAssertNil(m.session.inBedEndTs)
        XCTAssertEqual(m.session.inBedEnd, t0 + 420 * 60)
    }

    func test_non_overlapping_sleep_rows_are_kept() {
        let t0 = 1765300000
        func row(_ start: Int, _ end: Int, date: String) -> StoredSleepRow {
            StoredSleepRow(session: SleepSession(
                startTime: start, endTime: end, inBedStart: start, inBedEnd: end,
                inBedStartTs: nil, inBedEndTs: nil, durationMin: (end - start) / 60,
                deepMin: 0, lightMin: 0, remMin: 0, awakeMin: 0, efficiency: 0, stages: [],
                avgHrvMs: nil, minHrvMs: nil, maxHrvMs: nil, hrvAnalysisTimeSec: nil, avgHr: nil,
                breathRate: nil, breathQuality: nil, tzIn15Min: nil, tzOffsetMin: 480
            ), date: date)
        }
        let a = row(t0, t0 + 60 * 60, date: "2025-12-10")
        let b = row(t0 + 300 * 60, t0 + 720 * 60, date: "2025-12-10")
        let out = Dedupe.dedupeStoredSleepRows([b, a])
        XCTAssertEqual(out.count, 2)
        XCTAssertEqual(out.map { $0.session.startTime }, [a.session.startTime, b.session.startTime])
        XCTAssertEqual(out.map { $0.session.durationMin }, [60, 420])
    }

    func test_spanning_sleep_summary_is_suppressed_and_donates_hrv() {
        let t0 = 1765300000
        func row(_ start: Int, _ end: Int, dur: Int, hrv: Double?, staged: Bool) -> StoredSleepRow {
            StoredSleepRow(session: SleepSession(
                startTime: start, endTime: end, inBedStart: start, inBedEnd: end,
                inBedStartTs: nil, inBedEndTs: nil, durationMin: dur,
                deepMin: staged ? 30 : 0, lightMin: staged ? 70 : 0, remMin: staged ? 20 : 0,
                awakeMin: 0, efficiency: staged ? 94 : 0,
                stages: staged ? [SleepStage(startTime: start, endTime: start + 3600, stage: 3)] : [],
                avgHrvMs: hrv, minHrvMs: nil, maxHrvMs: nil, hrvAnalysisTimeSec: nil, avgHr: nil,
                breathRate: nil, breathQuality: nil, tzIn15Min: nil, tzOffsetMin: 480
            ), date: "2025-12-10")
        }
        let summary = row(t0, t0 + 420 * 60, dur: 420, hrv: 60, staged: false)
        let seg1 = row(t0, t0 + 120 * 60, dur: 120, hrv: nil, staged: true)
        let seg2 = row(t0 + 150 * 60, t0 + 420 * 60, dur: 270, hrv: nil, staged: true)
        let out = Dedupe.dedupeStoredSleepRows([summary, seg1, seg2])
        XCTAssertEqual(out.count, 2, "跨段摘要应被抑制，保留两个 staged 短段")
        XCTAssertEqual(out[0].session.durationMin, 120)
        XCTAssertEqual(out[1].session.durationMin, 270)
        XCTAssertEqual(out[0].session.avgHrvMs, 60, "摘要 HRV 捐赠给重叠短段")
        XCTAssertEqual(out[1].session.avgHrvMs, 60, "摘要 HRV 捐赠给重叠短段")
        XCTAssertEqual(out[0].session.stages.count, 1)
        XCTAssertEqual(out[1].session.stages.count, 1)
    }

    func test_duplicate_workouts_merge_keeps_richer_and_donates_telemetry() {
        let t0 = 1765307200
        let band = StoredWorkoutRow(workout: WorkoutRecord(
            startTime: t0, endTime: t0 + 1800, sportKey: "outdoor_running", category: "running",
            sportType: 1, durationSec: 1800, distanceM: nil, calories: nil, avgHr: 152,
            maxHr: 170, minHr: 115, avgPaceSecPerKm: nil, maxSpeedKmh: nil, steps: nil,
            avgCadence: 155,
            zonesSec: WorkoutHrZonesSec(warmup: 60, fatBurn: 300, aerobic: 1000, anaerobic: 440, extreme: 0),
            elevationGainM: nil, elevationLossM: nil, aerobicEffect: 3.4, anaerobicEffect: nil,
            recoveryTimeHours: nil, avgStrideCm: nil, avgGroundContactMs: nil, tzOffsetMin: 480,
            weatherTempC: nil, weatherHumidityPct: nil, weatherDewPointC: nil, weatherCityId: nil
        ), date: "2025-12-10")
        let phone = StoredWorkoutRow(workout: WorkoutRecord(
            startTime: t0 + 120, endTime: t0 + 1920, sportKey: "running", category: "running",
            sportType: nil, durationSec: 1800, distanceM: 5000, calories: 340, avgHr: nil,
            maxHr: nil, minHr: nil, avgPaceSecPerKm: 360, maxSpeedKmh: 12.5, steps: nil,
            avgCadence: nil,
            zonesSec: WorkoutHrZonesSec(warmup: 0, fatBurn: 0, aerobic: 0, anaerobic: 0, extreme: 0),
            elevationGainM: 42, elevationLossM: 38, aerobicEffect: nil, anaerobicEffect: nil,
            recoveryTimeHours: nil, avgStrideCm: 108, avgGroundContactMs: 245, tzOffsetMin: 480,
            weatherTempC: 21.5, weatherHumidityPct: 65, weatherDewPointC: 14.8, weatherCityId: "taipei"
        ), date: "2025-12-11")

        let merged = Dedupe.dedupeStoredWorkouts([phone, band])
        XCTAssertEqual(merged.count, 1)
        let w = merged[0]
        XCTAssertEqual(w.workout.startTime, t0, "手环行 richness 129 > 手机镜像 125，胜出")
        XCTAssertEqual(w.workout.sportKey, "outdoor_running")
        XCTAssertEqual(w.date, "2025-12-10")
        XCTAssertEqual(w.workout.avgHr, 152, "胜出者保留自身 avgHr")
        XCTAssertEqual(w.workout.maxHr, 170)
        XCTAssertEqual(w.workout.durationSec, 1800)
        XCTAssertEqual(w.workout.distanceM, 5000, "落选者捐赠 GPS 距离")
        XCTAssertEqual(w.workout.avgPaceSecPerKm, 360)
        XCTAssertEqual(w.workout.calories, 340)
        XCTAssertEqual(w.workout.elevationGainM, 42)
        XCTAssertEqual(w.workout.aerobicEffect, 3.4)
        XCTAssertEqual(w.workout.zonesSec.aerobic, 1000, "胜出者已有 zones，不被零区间覆盖")
        XCTAssertEqual(w.workout.avgStrideCm, 108)
        // 参考 `donateWorkoutSignals` 不捐赠天气缓存字段（weather_* 由 updateWorkoutWeather 单独写入），
        // 落选者的天气字段不应被合并进胜出者（与 golden `same_sport_overlap_keep_richest` 一致）。
        XCTAssertNil(w.workout.weatherTempC)
        XCTAssertNil(w.workout.weatherHumidityPct)
        XCTAssertNil(w.workout.weatherDewPointC)
        XCTAssertNil(w.workout.weatherCityId)
        // 合并后 richness = 100 + avgHr10 + maxHr5 + distance8 + calories5 + pace5 + elevation4
        //                    + aerobicEffect4 + stride3 + zones10 = 154
        XCTAssertEqual(Dedupe.workoutRichnessScore(w.workout, phone: false), 154)
        XCTAssertEqual(Dedupe.workoutRichnessScore(zeroWorkout(), phone: true), 0)
        XCTAssertEqual(Dedupe.workoutRichnessScore(zeroWorkout(), phone: false), 100)
    }

    private func zeroWorkout() -> WorkoutRecord {
        WorkoutRecord(
            startTime: 0, endTime: 0, sportKey: "running", category: "running", sportType: nil,
            durationSec: 0, distanceM: nil, calories: nil, avgHr: nil, maxHr: nil, minHr: nil,
            avgPaceSecPerKm: nil, maxSpeedKmh: nil, steps: nil, avgCadence: nil,
            zonesSec: WorkoutHrZonesSec(warmup: 0, fatBurn: 0, aerobic: 0, anaerobic: 0, extreme: 0),
            elevationGainM: nil, elevationLossM: nil, aerobicEffect: nil, anaerobicEffect: nil,
            recoveryTimeHours: nil, avgStrideCm: nil, avgGroundContactMs: nil, tzOffsetMin: nil,
            weatherTempC: nil, weatherHumidityPct: nil, weatherDewPointC: nil, weatherCityId: nil
        )
    }

    func test_compact_json_matches_typescript_stringify() {
        let stages = [
            SleepStage(startTime: 100, endTime: 200, stage: 3),
            SleepStage(startTime: 200, endTime: 300, stage: 2),
        ]
        XCTAssertEqual(
            SqlCodec.stagesJSON(stages),
            "[{\"startTime\":100,\"endTime\":200,\"stage\":3},{\"startTime\":200,\"endTime\":300,\"stage\":2}]"
        )
        XCTAssertEqual(SqlCodec.stagesJSON([]), "[]")
        XCTAssertEqual(
            SqlCodec.zonesJSON(WorkoutHrZonesSec(warmup: 1, fatBurn: 2, aerobic: 3, anaerobic: 4, extreme: 5)),
            "{\"warmup\":1,\"fatBurn\":2,\"aerobic\":3,\"anaerobic\":4,\"extreme\":5}"
        )
        XCTAssertEqual(SqlCodec.emptyWorkoutZonesJSON, SqlCodec.zonesJSON(SqlCodec.emptyWorkoutZones))
    }

    func test_multi_user_upsert_specs_prefix_user_id() {
        let specs = MetricUpsertSpecs.build(multiUser: true)
        XCTAssertTrue(specs.sleep.prefixSql.hasPrefix("INSERT INTO sleep_sessions (user_id, start_ts, "))
        XCTAssertTrue(specs.sleep.suffixSql.hasPrefix("ON CONFLICT(user_id, start_ts) DO UPDATE SET "))
        XCTAssertEqual(specs.sleep.colsPerRow, 21)
        XCTAssertTrue(specs.workouts.suffixSql.hasPrefix("ON CONFLICT(user_id, start_ts, sport_key) DO UPDATE SET "))
        XCTAssertEqual(specs.workouts.colsPerRow, 30)
    }
}
