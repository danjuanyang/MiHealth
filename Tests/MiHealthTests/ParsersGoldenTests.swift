import XCTest
@testable import MiHealth

/// 8 路小米数据解析器（MiParsers.swift）黄金向量对拍。
/// 向量由 `scripts/golden/gen-parsers.ts` 动态加载参考 miband-pulse 的
/// `packages/core/src/miclient/parsers.ts` 生成，存入 `scripts/golden/fixtures/parsers.json`。
final class ParsersGoldenTests: XCTestCase {

    // MARK: - JSON 工具

    private func isNull(_ v: Any?) -> Bool {
        v == nil || v is NSNull
    }

    private func isBool(_ v: Any?) -> Bool {
        guard let n = v as? NSNumber else { return false }
        return String(cString: n.objCType) == "c"
    }

    private func optInt(_ d: [String: Any], _ key: String) -> Int? {
        guard let v = d[key], !isNull(v), let n = v as? NSNumber else { return nil }
        return n.intValue
    }

    private func optStr(_ d: [String: Any], _ key: String) -> String? {
        guard let v = d[key], !isNull(v) else { return nil }
        return v as? String
    }

    private func reqInt(_ d: [String: Any], _ key: String, file: StaticString = #filePath, line: UInt = #line) -> Int {
        guard let v = optInt(d, key) else {
            XCTFail("missing int \(key)", file: file, line: line)
            return 0
        }
        return v
    }

    private func reqStr(_ d: [String: Any], _ key: String, file: StaticString = #filePath, line: UInt = #line) -> String {
        guard let v = optStr(d, key) else {
            XCTFail("missing string \(key)", file: file, line: line)
            return ""
        }
        return v
    }

    private func decodeFitnessEntries(_ arr: [[String: Any]]) -> [RawFitnessEntry] {
        arr.map { d in
            RawFitnessEntry(
                key: optStr(d, "key"),
                time: reqInt(d, "time"),
                value: reqStr(d, "value"),
                sid: optStr(d, "sid"),
                zoneOffset: optInt(d, "zoneOffset")
            )
        }
    }

    private func decodeSportEntries(_ arr: [[String: Any]]) -> [RawSportRecord] {
        arr.map { d in
            RawSportRecord(
                key: optStr(d, "key") ?? "",
                category: optStr(d, "category"),
                time: reqInt(d, "time"),
                value: reqStr(d, "value"),
                sid: optStr(d, "sid"),
                zoneOffset: optInt(d, "zoneOffset")
            )
        }
    }

    /// 将 Swift 模型编码为 JSON 对象（与 fixture 的 `expected` 同一表示）。
    private func encodeJSON<T: Encodable>(
        _ value: T,
        _ label: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> Any? {
        do {
            let data = try JSONEncoder().encode(value)
            return try JSONSerialization.jsonObject(with: data, options: [])
        } catch {
            XCTFail("\(label) JSON 编码失败: \(error)", file: file, line: line)
            return nil
        }
    }

    /// 递归逐字段比较：缺失键与 JSON null 等价；数字按 NSNumber.doubleValue 容差 1e-9 比较；
    /// 字符串与布尔全等；数组按序逐个比较。
    private func assertJSONEqual(
        _ actual: Any?,
        _ expected: Any?,
        _ path: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let aNull = isNull(actual)
        let eNull = isNull(expected)
        if aNull || eNull {
            XCTAssertTrue(aNull && eNull, "\(path): actual=\(String(describing: actual)) expected=\(String(describing: expected))", file: file, line: line)
            return
        }
        if let eDict = expected as? [String: Any] {
            guard let aDict = actual as? [String: Any] else {
                XCTFail("\(path): 期望对象，实际 \(type(of: actual))", file: file, line: line)
                return
            }
            let keys = Set(eDict.keys).union(aDict.keys).sorted()
            for k in keys {
                assertJSONEqual(aDict[k], eDict[k], "\(path).\(k)", file: file, line: line)
            }
            return
        }
        if let eArr = expected as? [Any] {
            guard let aArr = actual as? [Any] else {
                XCTFail("\(path): 期望数组，实际 \(type(of: actual))", file: file, line: line)
                return
            }
            let aList = aArr
            XCTAssertEqual(aList.count, eArr.count, "\(path).count", file: file, line: line)
            for i in 0..<min(aList.count, eArr.count) {
                assertJSONEqual(aList[i], eArr[i], "\(path)[\(i)]", file: file, line: line)
            }
            return
        }
        if isBool(expected) || isBool(actual) {
            let a = (actual as? NSNumber)?.boolValue
            let e = (expected as? NSNumber)?.boolValue
            XCTAssertEqual(a, e, "\(path): actual=\(String(describing: actual)) expected=\(String(describing: expected))", file: file, line: line)
            return
        }
        if let eNum = expected as? NSNumber {
            guard let aNum = actual as? NSNumber else {
                XCTFail("\(path): 期望数值 \(eNum)，实际 \(String(describing: actual))", file: file, line: line)
                return
            }
            XCTAssertEqual(aNum.doubleValue, eNum.doubleValue, accuracy: 1e-9, path, file: file, line: line)
            return
        }
        if let eStr = expected as? String {
            XCTAssertEqual(actual as? String, eStr, path, file: file, line: line)
            return
        }
        XCTFail("\(path): 不支持的期望类型 \(type(of: expected))", file: file, line: line)
    }

    private func timeZoneArg(_ c: [String: Any]) -> String? {
        guard let v = c["timeZone"], !isNull(v) else { return nil }
        return v as? String
    }

    // MARK: - 黄金向量主测试

    func test_parsers_golden_cases() throws {
        let j = try Golden.load("parsers")
        let cases = try XCTUnwrap(j["cases"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(cases.count, 32)

        var fnCounts: [String: Int] = [:]
        var emptyCaseFns = Set<String>()

        for (idx, c) in cases.enumerated() {
            let fn = reqStr(c, "fn")
            let name = optStr(c, "name") ?? "#\(idx)"
            let label = "\(fn)/\(name)"
            fnCounts[fn, default: 0] += 1
            let rawEntries = try XCTUnwrap(c["entries"] as? [[String: Any]], "\(label) entries")
            if rawEntries.isEmpty { emptyCaseFns.insert(fn) }
            let expected = try XCTUnwrap(c["expected"], "\(label) expected")
            let tz = timeZoneArg(c)

            var actual: Any? = nil
            switch fn {
            case "parseHeartRateSamples":
                let out = MiParsers.parseHeartRateSamples(decodeFitnessEntries(rawEntries))
                actual = encodeJSON(out, label)
            case "parseRestingHeartRateSamples":
                let out = MiParsers.parseRestingHeartRateSamples(decodeFitnessEntries(rawEntries), timeZone: tz)
                actual = encodeJSON(out, label)
            case "parseSleepSessions":
                let out = MiParsers.parseSleepSessions(decodeFitnessEntries(rawEntries))
                actual = encodeJSON(out, label)
            case "parseSpO2Samples":
                let out = MiParsers.parseSpO2Samples(decodeFitnessEntries(rawEntries))
                actual = encodeJSON(out, label)
            case "parseStressSamples":
                let out = MiParsers.parseStressSamples(decodeFitnessEntries(rawEntries))
                actual = encodeJSON(out, label)
            case "parseStepsRecords":
                let out = MiParsers.parseStepsRecords(decodeFitnessEntries(rawEntries), timeZone: tz)
                actual = encodeJSON(out, label)
            case "parseCaloriesRecords":
                let out = MiParsers.parseCaloriesRecords(decodeFitnessEntries(rawEntries), timeZone: tz)
                actual = encodeJSON(out, label)
            case "parseSportRecords":
                let out = MiParsers.parseSportRecords(decodeSportEntries(rawEntries))
                actual = encodeJSON(out, label)
            default:
                XCTFail("unknown fn \(fn)")
                continue
            }
            assertJSONEqual(actual, expected, label)
        }

        let expectedFns: Set<String> = [
            "parseHeartRateSamples", "parseRestingHeartRateSamples", "parseSleepSessions",
            "parseSpO2Samples", "parseStressSamples", "parseStepsRecords",
            "parseCaloriesRecords", "parseSportRecords",
        ]
        XCTAssertEqual(Set(fnCounts.keys), expectedFns)
        for fn in expectedFns {
            XCTAssertGreaterThanOrEqual(fnCounts[fn] ?? 0, 3, "\(fn) 至少 3 组向量")
            XCTAssertTrue(emptyCaseFns.contains(fn), "\(fn) 需包含空数组向量")
        }
    }

    // MARK: - normalizeTzOffsetMin 黄金向量（仅参考语义：zoneOffset 秒 + tzIn15Min 刻度）

    func test_normalizeTzOffsetMin_golden() throws {
        let j = try Golden.load("parsers")
        let list = try XCTUnwrap(j["normalizeTz"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(list.count, 20)
        for (idx, c) in list.enumerated() {
            let zoneOffset = optInt(c, "zoneOffset")
            let tzIn15Min = optInt(c, "tzIn15Min")
            // 黄金向量只覆盖参考的两源语义；第三参数（简报签名扩展）见下方显式断言。
            XCTAssertNil(c["tzOffsetMin"], "normalizeTz[\(idx)] 不应包含非参考扩展参数")
            let expected = optInt(c, "expected")
            let got = MiParsers.normalizeTzOffsetMin(
                zoneOffset: zoneOffset,
                tzIn15Min: tzIn15Min,
                tzOffsetMin: nil
            )
            XCTAssertEqual(
                got,
                expected,
                "normalizeTz[\(idx)] zoneOffset=\(String(describing: zoneOffset)) tzIn15Min=\(String(describing: tzIn15Min))"
            )
        }
    }

    // MARK: - 显式语义断言（独立于 golden 的复核）

    func test_normalizeTzOffsetMin_reference_examples() {
        XCTAssertEqual(MiParsers.normalizeTzOffsetMin(zoneOffset: 28800, tzIn15Min: nil, tzOffsetMin: nil), 480)
        XCTAssertEqual(MiParsers.normalizeTzOffsetMin(zoneOffset: -28800, tzIn15Min: nil, tzOffsetMin: nil), -480)
        XCTAssertEqual(MiParsers.normalizeTzOffsetMin(zoneOffset: 19800, tzIn15Min: nil, tzOffsetMin: nil), 330)
        XCTAssertEqual(MiParsers.normalizeTzOffsetMin(zoneOffset: nil, tzIn15Min: 32, tzOffsetMin: nil), 480)
        XCTAssertEqual(MiParsers.normalizeTzOffsetMin(zoneOffset: nil, tzIn15Min: 36, tzOffsetMin: nil), 540)
        XCTAssertEqual(MiParsers.normalizeTzOffsetMin(zoneOffset: nil, tzIn15Min: -32, tzOffsetMin: nil), -480)
        XCTAssertEqual(MiParsers.normalizeTzOffsetMin(zoneOffset: 0, tzIn15Min: 32, tzOffsetMin: nil), 480)
        XCTAssertEqual(MiParsers.normalizeTzOffsetMin(zoneOffset: 28800, tzIn15Min: 0, tzOffsetMin: nil), 480)
        XCTAssertEqual(MiParsers.normalizeTzOffsetMin(zoneOffset: 0, tzIn15Min: 0, tzOffsetMin: nil), 0)
        XCTAssertNil(MiParsers.normalizeTzOffsetMin(zoneOffset: 999999, tzIn15Min: 200, tzOffsetMin: nil))
    }

    /// 简报签名的第三参数 `tzOffsetMin`（已归一化的分钟偏移）是 Swift 侧扩展，参考 `normalizeTzOffsetMin`
    /// 只有 `zoneOffsetSec` 与 `tzIn15Min` 两源。此处以显式语义断言（而非黄金向量）固定扩展行为：
    /// 前两源缺失时以合法分钟值（-720…840）兜底；与参考结果合并时优先合法非零值（固件默认 0 规则）。
    /// 注意 `extractEntryTzOffsetMin` 调用时恒传第三参 nil，故解析器行为与参考完全一致。
    func test_normalizeTzOffsetMin_thirdParam_signature_extension() {
        // 仅第三参（前两源缺失）
        XCTAssertEqual(MiParsers.normalizeTzOffsetMin(zoneOffset: nil, tzIn15Min: nil, tzOffsetMin: 480), 480)
        XCTAssertEqual(MiParsers.normalizeTzOffsetMin(zoneOffset: nil, tzIn15Min: nil, tzOffsetMin: -480), -480)
        XCTAssertEqual(MiParsers.normalizeTzOffsetMin(zoneOffset: nil, tzIn15Min: nil, tzOffsetMin: 0), 0)
        XCTAssertEqual(MiParsers.normalizeTzOffsetMin(zoneOffset: nil, tzIn15Min: nil, tzOffsetMin: -720), -720)
        XCTAssertEqual(MiParsers.normalizeTzOffsetMin(zoneOffset: nil, tzIn15Min: nil, tzOffsetMin: 840), 840)
        XCTAssertNil(MiParsers.normalizeTzOffsetMin(zoneOffset: nil, tzIn15Min: nil, tzOffsetMin: 900), "越界分钟忽略")
        XCTAssertNil(MiParsers.normalizeTzOffsetMin(zoneOffset: nil, tzIn15Min: nil, tzOffsetMin: -721), "越界分钟忽略")
        // 第三参与参考两源合并：优先合法非零（与固件默认 0 规则一致）
        XCTAssertEqual(MiParsers.normalizeTzOffsetMin(zoneOffset: 0, tzIn15Min: 0, tzOffsetMin: 480), 480)
        XCTAssertEqual(MiParsers.normalizeTzOffsetMin(zoneOffset: nil, tzIn15Min: 0, tzOffsetMin: 480), 480)
        XCTAssertEqual(MiParsers.normalizeTzOffsetMin(zoneOffset: 28800, tzIn15Min: nil, tzOffsetMin: 0), 480)
        XCTAssertEqual(MiParsers.normalizeTzOffsetMin(zoneOffset: 28800, tzIn15Min: nil, tzOffsetMin: -480), 480)
        XCTAssertEqual(MiParsers.normalizeTzOffsetMin(zoneOffset: nil, tzIn15Min: 32, tzOffsetMin: 0), 480)
        XCTAssertEqual(MiParsers.normalizeTzOffsetMin(zoneOffset: 0, tzIn15Min: 32, tzOffsetMin: 0), 480)
        XCTAssertEqual(MiParsers.normalizeTzOffsetMin(zoneOffset: 28800, tzIn15Min: nil, tzOffsetMin: 900), 480, "非法分钟不参与合并")
    }

    func test_parsers_skip_malformed_and_empty() {
        XCTAssertTrue(MiParsers.parseHeartRateSamples([]).isEmpty)
        XCTAssertTrue(MiParsers.parseRestingHeartRateSamples([], timeZone: "Asia/Taipei").isEmpty)
        XCTAssertTrue(MiParsers.parseSleepSessions([]).isEmpty)
        XCTAssertTrue(MiParsers.parseSpO2Samples([]).isEmpty)
        XCTAssertTrue(MiParsers.parseStressSamples([]).isEmpty)
        XCTAssertTrue(MiParsers.parseStepsRecords([]).isEmpty)
        XCTAssertTrue(MiParsers.parseCaloriesRecords([]).isEmpty)
        XCTAssertTrue(MiParsers.parseSportRecords([]).isEmpty)

        let bad = [
            RawFitnessEntry(key: "heart_rate", time: 0, value: "{not json", sid: nil, zoneOffset: nil),
            RawFitnessEntry(key: "heart_rate", time: 0, value: "{\"bpm\":70}", sid: nil, zoneOffset: nil),
        ]
        XCTAssertTrue(MiParsers.parseHeartRateSamples(bad).isEmpty, "零时间戳与非法 JSON 均跳过")

        // 步数离腕 0 手环不覆盖同小时手机步数；不同手环 sid 取最大流而非相加
        let h = 1765332000
        let steps = MiParsers.parseStepsRecords([
            RawFitnessEntry(key: "steps", time: h + 60, value: "{\"steps\":0,\"time\":\(h + 60)}", sid: "miwear.band.10", zoneOffset: nil),
            RawFitnessEntry(key: "steps", time: h + 120, value: "{\"steps\":1200,\"time\":\(h + 120)}", sid: "mihlth.xiaomi.fitness.phone", zoneOffset: nil),
            RawFitnessEntry(key: "steps", time: h + 3700, value: "{\"steps\":800,\"time\":\(h + 3700)}", sid: "miwear.band.a", zoneOffset: nil),
            RawFitnessEntry(key: "steps", time: h + 3760, value: "{\"steps\":500,\"time\":\(h + 3760)}", sid: "miwear.band.b", zoneOffset: nil),
        ], timeZone: "Asia/Taipei")
        XCTAssertEqual(steps.map { $0.steps }, [1200, 800])
    }

    func test_parseRestingHeartRate_prefers_wearable_over_phone() {
        let h = 1765332000
        let rhr = MiParsers.parseRestingHeartRateSamples([
            RawFitnessEntry(key: "resting_heart_rate", time: h, value: "{\"bpm\":26,\"time\":\(h)}", sid: "miwear.band.10", zoneOffset: nil),
            RawFitnessEntry(key: "resting_heart_rate", time: h + 60, value: "{\"bpm\":62,\"time\":\(h + 60)}", sid: "mihlth.xiaomi.fitness.phone", zoneOffset: nil),
            RawFitnessEntry(key: "resting_heart_rate", time: h + 30, value: "{\"bpm\":54,\"time\":\(h + 30)}", sid: "miwear.band.10", zoneOffset: nil),
        ], timeZone: "Asia/Taipei")
        XCTAssertEqual(rhr.count, 1)
        XCTAssertEqual(rhr.first?.bpm, 54)
    }

    func test_parseSportRecords_filters_sentinel_hr_and_normalizes_stride() {
        let h = 1765332000
        let workouts = MiParsers.parseSportRecords([
            RawSportRecord(key: "outdoor_running", category: "outdoor_running", time: h,
                           value: "{\"start_time\":\(h),\"duration\":1200,\"avg_hrm\":255,\"max_hrm\":255,\"min_hrm\":20,\"avg_stride\":1.08}",
                           sid: "miwear.band.10", zoneOffset: nil),
        ])
        XCTAssertEqual(workouts.count, 1)
        XCTAssertNil(workouts.first?.avgHr)
        XCTAssertNil(workouts.first?.maxHr)
        XCTAssertNil(workouts.first?.minHr)
        XCTAssertEqual(workouts.first?.avgStrideCm, 108)
        XCTAssertEqual(workouts.first?.zonesSec, WorkoutHrZonesSec(warmup: 0, fatBurn: 0, aerobic: 0, anaerobic: 0, extreme: 0))
    }

    func test_parseSleepSessions_negative_sentinels_and_stage_donation() throws {
        let baseStart = 1765200000
        let sessions = MiParsers.parseSleepSessions([
            RawFitnessEntry(key: "watch_night_sleep", time: baseStart, value: """
                {"bedtime":\(baseStart),"wake_up_time":\(baseStart + 7 * 3600),"duration":400,"avg_hrv":62,
                 "sleep_deep_duration":-1,"sleep_light_duration":-1,"sleep_rem_duration":-1,"sleep_awake_duration":-1}
                """, sid: "miwear.watch.q66gln", zoneOffset: nil),
            RawFitnessEntry(key: "sleep", time: baseStart + 30, value: """
                {"bedtime":\(baseStart + 30),"wake_up_time":\(baseStart + 7 * 3600),"duration":400,
                 "sleep_deep_duration":90,"sleep_light_duration":210,"sleep_rem_duration":100,"sleep_awake_duration":20,
                 "sleep_efficiency":95,
                 "items":[{"start_time":\(baseStart + 30),"end_time":\(baseStart + 3630),"state":3},
                          {"start_time":\(baseStart + 3630),"end_time":\(baseStart + 7 * 3600),"state":2}]}
                """, sid: "mihlth.xiaomi.fitness.phone", zoneOffset: nil),
        ])
        XCTAssertEqual(sessions.count, 1)
        let s = try XCTUnwrap(sessions.first)
        XCTAssertEqual(s.avgHrvMs, 62)
        XCTAssertEqual(s.deepMin, 90)
        XCTAssertEqual(s.lightMin, 210)
        XCTAssertEqual(s.remMin, 100)
        XCTAssertEqual(s.awakeMin, 20)
        XCTAssertFalse(s.stages.isEmpty)
    }
}
