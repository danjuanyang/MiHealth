import XCTest
@testable import MiHealthCore

/// M3-4 聚合层一致性测试：与原项目 TypeScript 实现导出的黄金向量逐字段比对。
///
/// 覆盖 `weather/location` / `analytics/dashboardHelpers` / `analytics/queryPlanner` /
/// `computeDailyOverview` / `computeTrends`。
///
/// 期望值统一走「解码成 Swift 类型 → 再用同一个 JSONEncoder 编码」的路径，
/// 这样原版里 `undefined`（省略键）与 `null`（显式空值）的书写差异不会造成假失败，
/// 而真正的语义差异（nil vs 有值、数值不同、顺序不同）一定会暴露。
/// 非有限数用字符串哨兵（`__NaN__` 等）编码，读取时还原成真正的 `Double.nan`。
enum DashboardTestSupport {
    static func loadVectors() throws -> MiJSON {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("../Golden/dashboard_vectors.json")
            .standardizedFileURL
        let data = try Data(contentsOf: url)
        guard let json = MiJSON.parse(String(decoding: data, as: UTF8.self)) else {
            throw AuthError.message("cannot parse dashboard_vectors.json")
        }
        return json
    }

    // MARK: - 读取

    static func num(_ value: MiJSON?) -> Double? {
        guard let value else { return nil }
        switch value {
        case .null:
            return nil
        case .number(let n):
            return n
        case .string(let s):
            switch s {
            case "__NaN__": return Double.nan
            case "__Infinity__": return Double.infinity
            case "__-Infinity__": return -Double.infinity
            default: return Double(s)
            }
        case .bool(let b):
            return b ? 1 : 0
        default:
            return nil
        }
    }

    static func num(_ value: MiJSON?, _ fallback: Double) -> Double {
        num(value) ?? fallback
    }

    static func int(_ value: MiJSON?) -> Int? {
        guard let n = num(value), n.isFinite else { return nil }
        return Int(n)
    }

    static func int(_ value: MiJSON?, _ fallback: Int) -> Int {
        int(value) ?? fallback
    }

    static func str(_ value: MiJSON?, _ fallback: String = "") -> String {
        value?.stringValue ?? fallback
    }

    static func bool(_ value: MiJSON?) -> Bool {
        value?.boolValue ?? false
    }

    static func array(_ value: MiJSON?) -> [MiJSON] {
        value?.arrayValue ?? []
    }

    static func doubles(_ value: MiJSON?) -> [Double] {
        array(value).map { num($0) ?? .nan }
    }

    // MARK: - Codable 桥接

    static func decode<T: Decodable>(_ type: T.Type, _ value: MiJSON?) throws -> T {
        guard let value else { throw AuthError.message("missing expected value") }
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(
            positiveInfinity: "__Infinity__",
            negativeInfinity: "__-Infinity__",
            nan: "__NaN__"
        )
        // 包一层数组：期望值可能是顶层 fragment（null / 数字 / 字符串 / Optional），
        // 走 `[T]` 可以避开 Foundation 对顶层 fragment 的版本差异。
        let wrapped = MiJSON.array([value]).jsonString()
        let items = try decoder.decode([T].self, from: Data(wrapped.utf8))
        guard let first = items.first else { throw AuthError.message("cannot decode expected value") }
        return first
    }

    static func toJSON<T: Encodable>(_ value: T) throws -> MiJSON {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.nonConformingFloatEncodingStrategy = .convertToString(
            positiveInfinity: "__Infinity__",
            negativeInfinity: "__-Infinity__",
            nan: "__NaN__"
        )
        let data = try encoder.encode([value])
        guard let json = MiJSON.parse(String(decoding: data, as: UTF8.self)),
              let first = json.arrayValue?.first else {
            throw AuthError.message("cannot re-encode value")
        }
        return first
    }

    // MARK: - 比较

    /// 把非有限数替换回哨兵字符串，并统一按键排序。
    static func canonical(_ value: MiJSON) -> String {
        reencode(value).jsonString()
    }

    private static func reencode(_ value: MiJSON) -> MiJSON {
        switch value {
        case .number(let n):
            if n.isNaN { return .string("__NaN__") }
            if n == Double.infinity { return .string("__Infinity__") }
            if n == -Double.infinity { return .string("__-Infinity__") }
            return .number(n)
        case .array(let items):
            return .array(items.map(reencode))
        case .object(let pairs):
            return .object(pairs.sorted { $0.0 < $1.0 }.map { ($0.0, reencode($0.1)) })
        default:
            return value
        }
    }

    /// 找出「期望里给出了非 null 值、但实际编码结果里根本没有这个键」的路径。
    ///
    /// `assertEqual` 走「期望先解码成 `T` 再编码」的路径，会**静默忽略**原版输出里
    /// Swift 结构体没有建模的字段——那意味着移植时丢了数据却测试全绿。
    /// 所以额外加一层严格检查：只要原版给了实际值，Swift 侧就必须有这个键。
    /// 原版写 `null`（Swift 侧 `nil` → 省略键）不算漏字段。
    static func droppedKeyPaths(_ actual: MiJSON, _ expected: MiJSON, _ path: String = "$") -> [String] {
        var out: [String] = []
        switch (expected, actual) {
        case (.object(let expectedPairs), .object(let actualPairs)):
            let actualKeys = Set(actualPairs.map { $0.0 })
            for (key, value) in expectedPairs where !value.isNull && !actualKeys.contains(key) {
                out.append("\(path).\(key)")
            }
            var actualMap: [String: MiJSON] = [:]
            for (key, value) in actualPairs { actualMap[key] = value }
            for (key, value) in expectedPairs where !value.isNull {
                if let actualValue = actualMap[key] {
                    out.append(contentsOf: droppedKeyPaths(actualValue, value, "\(path).\(key)"))
                }
            }
        case (.array(let expectedItems), .array(let actualItems)):
            guard expectedItems.count == actualItems.count else { return out }
            for (index, item) in expectedItems.enumerated() {
                out.append(contentsOf: droppedKeyPaths(actualItems[index], item, "\(path)[\(index)]"))
            }
        default:
            break
        }
        return out
    }

    /// 断言 actual 与期望值等价；期望值先解码成 `T` 再编码，保证两侧书写形式一致。
    static func assertEqual<T: Codable>(
        _ actual: T,
        _ expected: MiJSON?,
        _ label: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let expectedText = canonical(try toJSON(try decode(T.self, expected)))
        let actualJSON = try toJSON(actual)
        let actualText = canonical(actualJSON)
        if actualText != expectedText {
            XCTFail(
                "\(label) mismatch\n--- expected ---\n\(expectedText)\n--- actual ---\n\(actualText)",
                file: file,
                line: line
            )
            return
        }
        let dropped = droppedKeyPaths(actualJSON, expected ?? .null)
        if !dropped.isEmpty {
            XCTFail(
                "\(label) dropped \(dropped.count) field(s) present in the original output: "
                    + dropped.prefix(20).joined(separator: ", "),
                file: file,
                line: line
            )
        }
    }

    /// 直接比对两个 JSON 树（用于无法用 `Codable` 表达的形状）。
    static func assertJSONEqual(
        _ actual: MiJSON,
        _ expected: MiJSON?,
        _ label: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let expectedText = canonical(expected ?? .null)
        let actualText = canonical(actual)
        if actualText != expectedText {
            XCTFail(
                "\(label) mismatch\n--- expected ---\n\(expectedText)\n--- actual ---\n\(actualText)",
                file: file,
                line: line
            )
            return
        }
        let dropped = droppedKeyPaths(actual, expected ?? .null)
        if !dropped.isEmpty {
            XCTFail(
                "\(label) dropped \(dropped.count) field(s) present in the original output: "
                    + dropped.prefix(20).joined(separator: ", "),
                file: file,
                line: line
            )
        }
    }

    static func expectedValue(_ item: MiJSON) -> MiJSON? {
        guard let expected = item["expected"], expected["ok"]?.boolValue == true else { return nil }
        return expected["value"]
    }

    // MARK: - 保序映射

    /// `[key, value]` 键值对数组的编解码包装，保留插入顺序。
    struct PairList<V: Codable>: Codable {
        let pairs: [(String, V)]

        init(_ pairs: [(String, V)]) { self.pairs = pairs }

        init(from decoder: Decoder) throws {
            var container = try decoder.unkeyedContainer()
            var out: [(String, V)] = []
            while !container.isAtEnd {
                var inner = try container.nestedUnkeyedContainer()
                let key = try inner.decode(String.self)
                let value = try inner.decode(V.self)
                out.append((key, value))
            }
            pairs = out
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.unkeyedContainer()
            for (key, value) in pairs {
                var inner = container.nestedUnkeyedContainer()
                try inner.encode(key)
                try inner.encode(value)
            }
        }
    }

    static func orderedMap<V: Codable>(_ value: MiJSON?, _ type: V.Type) throws -> OrderedMap<V> {
        OrderedMap(try decode(PairList<V>.self, value).pairs)
    }

    static func pairList<V: Codable>(_ map: OrderedMap<V>) -> PairList<V> {
        PairList(map.pairs)
    }

    // MARK: - 扁平训练行

    /// 原项目的 `StoredWorkoutRow` 是扁平结构（`WorkoutRecord` 字段 + `date` 同层）。
    struct FlatWorkoutRow: Codable {
        let row: StoredWorkoutRow

        init(_ row: StoredWorkoutRow) { self.row = row }

        private enum DateKey: String, CodingKey { case date }

        init(from decoder: Decoder) throws {
            let record = try WorkoutRecord(from: decoder)
            let date = try decoder.container(keyedBy: DateKey.self).decode(String.self, forKey: .date)
            row = StoredWorkoutRow(record: record, date: date)
        }

        func encode(to encoder: Encoder) throws {
            try row.record.encode(to: encoder)
            var container = encoder.container(keyedBy: DateKey.self)
            try container.encode(row.date, forKey: .date)
        }
    }

    static func workoutRows(_ value: MiJSON?) throws -> [StoredWorkoutRow] {
        try decode([FlatWorkoutRow].self, value).map(\.row)
    }

    static func flatWorkoutRows(_ rows: [StoredWorkoutRow]) -> [FlatWorkoutRow] {
        rows.map { FlatWorkoutRow($0) }
    }

    // MARK: - 常用解码

    static func profile(_ value: MiJSON?) throws -> DashboardProfile {
        try decode(DashboardProfile.self, value)
    }

    static func sleepRows(_ value: MiJSON?) throws -> [StoredSleepRow] {
        try decode([StoredSleepRow].self, value)
    }

    static func hrSamples(_ value: MiJSON?) throws -> [HeartRateSample] {
        try decode([HeartRateSample].self, value)
    }

    static func spo2Samples(_ value: MiJSON?) throws -> [SpO2Sample] {
        try decode([SpO2Sample].self, value)
    }

    static func stressSamples(_ value: MiJSON?) throws -> [StressSample] {
        try decode([StressSample].self, value)
    }

    static func sleepIntervals(_ value: MiJSON?) throws -> [TimeIntervalSpan]? {
        guard let value, !value.isNull else { return nil }
        return try decode([TimeIntervalSpan].self, value)
    }

    static func workoutSummaries(_ value: MiJSON?) throws -> [WorkoutSummary] {
        try decode([WorkoutSummary].self, value)
    }

    static func workoutRow(_ value: MiJSON?) throws -> StoredWorkoutRow {
        try decode(FlatWorkoutRow.self, value).row
    }

    static func label(_ item: MiJSON, _ fn: String) -> String {
        "\(fn)(\(item["name"]?.stringValue ?? "?"))"
    }
}

final class DashboardParityTests: XCTestCase {
    /// 黄金向量结构：`{ section: { fn: [case...] } }`。
    private func cases(_ vectors: MiJSON, _ section: String, _ fn: String) throws -> [MiJSON] {
        guard let items = vectors[section]?[fn]?.arrayValue else {
            throw AuthError.message("dashboard_vectors.json missing \(section).\(fn)")
        }
        return items
    }

    // MARK: - 快照解码

    /// 构造 `computeDailyOverview` 的输入快照；缺失 / null 的可选字段一律当作未提供。
    private func dailySnapshot(_ value: MiJSON?) throws -> DailySnapshot {
        guard let value else { throw AuthError.message("missing daily snapshot") }
        let baselineRaw = value["baselineOvernightSpo2ByDate"]
        var baseline: OrderedMap<[Double]>?
        if let baselineRaw, !baselineRaw.isNull {
            baseline = try DashboardTestSupport.orderedMap(baselineRaw, [Double].self)
        }
        return DailySnapshot(
            effectiveDate: DashboardTestSupport.str(value["effectiveDate"]),
            timeZone: DashboardTestSupport.str(value["timeZone"]),
            todayInTz: DashboardTestSupport.str(value["todayInTz"]),
            nowHourInTz: DashboardTestSupport.num(value["nowHourInTz"], 0),
            profile: try DashboardTestSupport.profile(value["profile"]),
            sleepRows: try DashboardTestSupport.sleepRows(value["sleepRows"]),
            sleepByDate: try DashboardTestSupport.orderedMap(value["sleepByDate"], [StoredSleepRow].self),
            primaryEpisodeByDate: try DashboardTestSupport.orderedMap(
                value["primaryEpisodeByDate"],
                [StoredSleepRow].self
            ),
            rhrMap: try DashboardTestSupport.orderedMap(value["rhrMap"], Double.self),
            hrByDate: try DashboardTestSupport.orderedMap(value["hrByDate"], [HeartRateSample].self),
            spo2Map: try DashboardTestSupport.orderedMap(value["spo2Map"], [Double].self),
            overnightSpo2Vals: try DashboardTestSupport.decode([Double].self, value["overnightSpo2Vals"]),
            baselineOvernightSpo2ByDate: baseline,
            todayStressSamples: try DashboardTestSupport.stressSamples(value["todayStressSamples"]),
            stepsMap: try DashboardTestSupport.orderedMap(value["stepsMap"], Double.self),
            todayHourlySteps: try DashboardTestSupport.decode(
                [HourlyStepsPoint].self,
                value["todayHourlySteps"]
            ),
            caloriesMap: try DashboardTestSupport.orderedMap(value["caloriesMap"], Double.self),
            allRecentWorkouts: try DashboardTestSupport.workoutRows(value["allRecentWorkouts"]),
            todayWorkouts: try DashboardTestSupport.workoutSummaries(value["todayWorkouts"])
        )
    }

    /// 构造 `computeTrends` 的输入快照。
    private func trendsSnapshot(_ value: MiJSON?) throws -> TrendsSnapshot {
        guard let value else { throw AuthError.message("missing trends snapshot") }
        let hourlyRaw = value["hourlyStepsByDate"]
        var hourly: OrderedMap<[HourlyStepsPoint]>?
        if let hourlyRaw, !hourlyRaw.isNull {
            hourly = try DashboardTestSupport.orderedMap(hourlyRaw, [HourlyStepsPoint].self)
        }
        return TrendsSnapshot(
            clampedDays: DashboardTestSupport.int(value["clampedDays"], 30),
            endDate: DashboardTestSupport.str(value["endDate"]),
            todayInTz: DashboardTestSupport.str(value["todayInTz"]),
            nowHourInTz: DashboardTestSupport.num(value["nowHourInTz"], 0),
            evalDates: DashboardTestSupport.array(value["evalDates"]).map { DashboardTestSupport.str($0) },
            profile: try DashboardTestSupport.profile(value["profile"]),
            sleepByDate: try DashboardTestSupport.orderedMap(value["sleepByDate"], [StoredSleepRow].self),
            primaryEpisodeByDate: try DashboardTestSupport.orderedMap(
                value["primaryEpisodeByDate"],
                [StoredSleepRow].self
            ),
            rhrMap: try DashboardTestSupport.orderedMap(value["rhrMap"], Double.self),
            hrByDate: try DashboardTestSupport.orderedMap(value["hrByDate"], [HeartRateSample].self),
            spo2Map: try DashboardTestSupport.orderedMap(value["spo2Map"], [Double].self),
            overnightSpo2ByDate: try DashboardTestSupport.orderedMap(
                value["overnightSpo2ByDate"],
                [Double].self
            ),
            stressByDate: try DashboardTestSupport.orderedMap(value["stressByDate"], [StressSample].self),
            stepsMap: try DashboardTestSupport.orderedMap(value["stepsMap"], Double.self),
            hourlyStepsByDate: hourly,
            caloriesMap: try DashboardTestSupport.orderedMap(value["caloriesMap"], Double.self),
            allWorkouts: try DashboardTestSupport.workoutRows(value["allWorkouts"]),
            rangeWorkouts: try DashboardTestSupport.workoutSummaries(value["rangeWorkouts"])
        )
    }

    // MARK: - weather/location

    func testRoundCoarseCoordParity() throws {
        let vectors = try DashboardTestSupport.loadVectors()
        for item in try cases(vectors, "location", "roundCoarseCoord") {
            let value = DashboardTestSupport.num(item["value"]) ?? .nan
            try DashboardTestSupport.assertEqual(
                roundCoarseCoord(value),
                DashboardTestSupport.expectedValue(item),
                "roundCoarseCoord(\(value))"
            )
        }
    }

    func testIsValidCoarseLocationParity() throws {
        let vectors = try DashboardTestSupport.loadVectors()
        for item in try cases(vectors, "location", "isValidCoarseLocation") {
            let lat = DashboardTestSupport.num(item["lat"])
            let lon = DashboardTestSupport.num(item["lon"])
            try DashboardTestSupport.assertEqual(
                isValidCoarseLocation(lat, lon),
                DashboardTestSupport.expectedValue(item),
                DashboardTestSupport.label(item, "isValidCoarseLocation")
            )
        }
    }

    func testBuildWeatherLocationKeyParity() throws {
        let vectors = try DashboardTestSupport.loadVectors()
        for item in try cases(vectors, "location", "buildWeatherLocationKey") {
            let lat = DashboardTestSupport.num(item["lat"], 0)
            let lon = DashboardTestSupport.num(item["lon"], 0)
            try DashboardTestSupport.assertEqual(
                buildWeatherLocationKey(lat, lon),
                DashboardTestSupport.expectedValue(item),
                DashboardTestSupport.label(item, "buildWeatherLocationKey")
            )
        }
    }

    func testIsWorkoutTimezoneCompatibleParity() throws {
        let vectors = try DashboardTestSupport.loadVectors()
        for item in try cases(vectors, "location", "isWorkoutTimezoneCompatible") {
            let w = DashboardTestSupport.num(item["workoutTzOffsetMin"])
            let l = DashboardTestSupport.num(item["locationTzOffsetMin"])
            try DashboardTestSupport.assertEqual(
                isWorkoutTimezoneCompatible(w, l),
                DashboardTestSupport.expectedValue(item),
                DashboardTestSupport.label(item, "isWorkoutTimezoneCompatible")
            )
        }
    }

    // MARK: - dashboardHelpers：睡眠聚合

    func testIsPartialDayForHrParity() throws {
        let vectors = try DashboardTestSupport.loadVectors()
        for item in try cases(vectors, "dashboardHelpers", "isPartialDayForHr") {
            let actual = isPartialDayForHr(
                DashboardTestSupport.str(item["date"]),
                DashboardTestSupport.str(item["todayInTz"]),
                try DashboardTestSupport.hrSamples(item["hrSamples"]),
                DashboardTestSupport.num(item["nowHourInTz"], 0)
            )
            try DashboardTestSupport.assertEqual(
                actual,
                DashboardTestSupport.expectedValue(item),
                DashboardTestSupport.label(item, "isPartialDayForHr")
            )
        }
    }

    func testGetPrimaryOvernightEpisodeParity() throws {
        let vectors = try DashboardTestSupport.loadVectors()
        for item in try cases(vectors, "dashboardHelpers", "getPrimaryOvernightEpisode") {
            let actual = getPrimaryOvernightEpisode(try DashboardTestSupport.sleepRows(item["sessions"]))
            try DashboardTestSupport.assertEqual(
                actual,
                DashboardTestSupport.expectedValue(item),
                DashboardTestSupport.label(item, "getPrimaryOvernightEpisode")
            )
        }
    }

    func testBuildPrimaryOvernightMapParity() throws {
        let vectors = try DashboardTestSupport.loadVectors()
        for item in try cases(vectors, "dashboardHelpers", "buildPrimaryOvernightMap") {
            let sleepByDate = try DashboardTestSupport.orderedMap(item["sleepByDate"], [StoredSleepRow].self)
            let actual = buildPrimaryOvernightMap(sleepByDate)
            try DashboardTestSupport.assertEqual(
                DashboardTestSupport.pairList(actual),
                DashboardTestSupport.expectedValue(item),
                DashboardTestSupport.label(item, "buildPrimaryOvernightMap")
            )
        }
    }

    func testGetEpisodeWindowParity() throws {
        let vectors = try DashboardTestSupport.loadVectors()
        for item in try cases(vectors, "dashboardHelpers", "getEpisodeWindow") {
            let actual = getEpisodeWindow(try DashboardTestSupport.sleepRows(item["episode"]))
            try DashboardTestSupport.assertEqual(
                actual,
                DashboardTestSupport.expectedValue(item),
                DashboardTestSupport.label(item, "getEpisodeWindow")
            )
        }
    }

    func testMergeEpisodeStagesParity() throws {
        let vectors = try DashboardTestSupport.loadVectors()
        for item in try cases(vectors, "dashboardHelpers", "mergeEpisodeStages") {
            let actual = mergeEpisodeStages(try DashboardTestSupport.sleepRows(item["episode"]))
            try DashboardTestSupport.assertEqual(
                actual,
                DashboardTestSupport.expectedValue(item),
                DashboardTestSupport.label(item, "mergeEpisodeStages")
            )
        }
    }

    func testExtractHrvFromPrimaryEpisodeParity() throws {
        let vectors = try DashboardTestSupport.loadVectors()
        for item in try cases(vectors, "dashboardHelpers", "extractHrvFromPrimaryEpisode") {
            let raw = item["primaryEp"]
            let episode: [StoredSleepRow]?
            if raw == nil || raw!.isNull {
                episode = nil
            } else {
                episode = try DashboardTestSupport.sleepRows(raw)
            }
            try DashboardTestSupport.assertEqual(
                extractHrvFromPrimaryEpisode(episode),
                DashboardTestSupport.expectedValue(item),
                DashboardTestSupport.label(item, "extractHrvFromPrimaryEpisode")
            )
        }
    }

    func testGetOvernightEpisodeAvgHrParity() throws {
        let vectors = try DashboardTestSupport.loadVectors()
        for item in try cases(vectors, "dashboardHelpers", "getOvernightEpisodeAvgHr") {
            let actual = getOvernightEpisodeAvgHr(try DashboardTestSupport.sleepRows(item["sessions"]))
            try DashboardTestSupport.assertEqual(
                actual,
                DashboardTestSupport.expectedValue(item),
                DashboardTestSupport.label(item, "getOvernightEpisodeAvgHr")
            )
        }
    }

    func testGroupSleepRowsByDateParity() throws {
        let vectors = try DashboardTestSupport.loadVectors()
        for item in try cases(vectors, "dashboardHelpers", "groupSleepRowsByDate") {
            let actual = groupSleepRowsByDate(try DashboardTestSupport.sleepRows(item["sleepRows"]))
            try DashboardTestSupport.assertEqual(
                DashboardTestSupport.pairList(actual),
                DashboardTestSupport.expectedValue(item),
                DashboardTestSupport.label(item, "groupSleepRowsByDate")
            )
        }
    }

    func testExtractSleepIntervalsForDateParity() throws {
        let vectors = try DashboardTestSupport.loadVectors()
        for item in try cases(vectors, "dashboardHelpers", "extractSleepIntervalsForDate") {
            let sleepByDate = try DashboardTestSupport.orderedMap(item["sleepByDate"], [StoredSleepRow].self)
            let actual = extractSleepIntervalsForDate(DashboardTestSupport.str(item["date"]), sleepByDate)
            try DashboardTestSupport.assertEqual(
                actual,
                DashboardTestSupport.expectedValue(item),
                DashboardTestSupport.label(item, "extractSleepIntervalsForDate")
            )
        }
    }

    func testExtractSleepEnvelopeIntervalsForDateParity() throws {
        let vectors = try DashboardTestSupport.loadVectors()
        for item in try cases(vectors, "dashboardHelpers", "extractSleepEnvelopeIntervalsForDate") {
            let sleepByDate = try DashboardTestSupport.orderedMap(item["sleepByDate"], [StoredSleepRow].self)
            let actual = extractSleepEnvelopeIntervalsForDate(DashboardTestSupport.str(item["date"]), sleepByDate)
            try DashboardTestSupport.assertEqual(
                actual,
                DashboardTestSupport.expectedValue(item),
                DashboardTestSupport.label(item, "extractSleepEnvelopeIntervalsForDate")
            )
        }
    }

    // MARK: - dashboardHelpers：SpO2 / RHR

    func testSliceSpO2ByTimestampRangeParity() throws {
        let vectors = try DashboardTestSupport.loadVectors()
        for item in try cases(vectors, "dashboardHelpers", "sliceSpO2ByTimestampRange") {
            let actual = sliceSpO2ByTimestampRange(
                try DashboardTestSupport.spo2Samples(item["samples"]),
                DashboardTestSupport.num(item["startTs"], 0),
                DashboardTestSupport.num(item["endTs"], 0)
            )
            try DashboardTestSupport.assertEqual(
                actual,
                DashboardTestSupport.expectedValue(item),
                DashboardTestSupport.label(item, "sliceSpO2ByTimestampRange")
            )
        }
    }

    func testMeanValidRhrParity() throws {
        let vectors = try DashboardTestSupport.loadVectors()
        for item in try cases(vectors, "dashboardHelpers", "meanValidRhr") {
            try DashboardTestSupport.assertEqual(
                meanValidRhr(DashboardTestSupport.doubles(item["vals"])),
                DashboardTestSupport.expectedValue(item),
                DashboardTestSupport.label(item, "meanValidRhr")
            )
        }
    }

    func testFindMissingRhrDateSpansParity() throws {
        let vectors = try DashboardTestSupport.loadVectors()
        for item in try cases(vectors, "dashboardHelpers", "findMissingRhrDateSpans") {
            let actual = findMissingRhrDateSpans(
                DashboardTestSupport.array(item["baselineDates"]).map { DashboardTestSupport.str($0) },
                DashboardTestSupport.str(item["hrFetchStart"]),
                try DashboardTestSupport.orderedMap(item["rhrMap"], Double.self),
                try DashboardTestSupport.orderedMap(item["sleepByDate"], [StoredSleepRow].self)
            )
            try DashboardTestSupport.assertEqual(
                actual.map { [$0.0, $0.1] },
                DashboardTestSupport.expectedValue(item),
                DashboardTestSupport.label(item, "findMissingRhrDateSpans")
            )
        }
    }

    func testAverageSpo2Parity() throws {
        let vectors = try DashboardTestSupport.loadVectors()
        for item in try cases(vectors, "dashboardHelpers", "averageSpo2") {
            try DashboardTestSupport.assertEqual(
                averageSpo2(DashboardTestSupport.doubles(item["vals"])),
                DashboardTestSupport.expectedValue(item),
                DashboardTestSupport.label(item, "averageSpo2")
            )
        }
    }

    func testMedianRecoverySpo2Parity() throws {
        let vectors = try DashboardTestSupport.loadVectors()
        for item in try cases(vectors, "dashboardHelpers", "medianRecoverySpo2") {
            try DashboardTestSupport.assertEqual(
                medianRecoverySpo2(DashboardTestSupport.doubles(item["vals"])),
                DashboardTestSupport.expectedValue(item),
                DashboardTestSupport.label(item, "medianRecoverySpo2")
            )
        }
    }

    func testResolveRestingHrParity() throws {
        let vectors = try DashboardTestSupport.loadVectors()
        for item in try cases(vectors, "dashboardHelpers", "resolveRestingHr") {
            let actual = resolveRestingHr(
                DashboardTestSupport.str(item["date"]),
                try DashboardTestSupport.orderedMap(item["rhrMap"], Double.self),
                try DashboardTestSupport.sleepRows(item["sessions"]),
                try DashboardTestSupport.hrSamples(item["hrSamples"])
            )
            try DashboardTestSupport.assertEqual(
                actual,
                DashboardTestSupport.expectedValue(item),
                DashboardTestSupport.label(item, "resolveRestingHr")
            )
        }
    }

    func testDownsampleHrParity() throws {
        let vectors = try DashboardTestSupport.loadVectors()
        for item in try cases(vectors, "dashboardHelpers", "downsampleHr") {
            let samples = try DashboardTestSupport.hrSamples(item["samples"])
            let actual: [HeartRatePoint]
            if let maxPoints = DashboardTestSupport.int(item["maxPoints"]) {
                actual = downsampleHr(samples, maxPoints)
            } else {
                actual = downsampleHr(samples)
            }
            try DashboardTestSupport.assertEqual(
                actual,
                DashboardTestSupport.expectedValue(item),
                DashboardTestSupport.label(item, "downsampleHr")
            )
        }
    }

    // MARK: - dashboardHelpers：热量 / 训练 / 天气 / 时区

    func testResolveActiveCaloriesParity() throws {
        let vectors = try DashboardTestSupport.loadVectors()
        for item in try cases(vectors, "dashboardHelpers", "resolveActiveCalories") {
            let dayWorkoutsRaw = item["dayWorkouts"]
            let dayWorkouts: [StoredWorkoutRow]?
            if dayWorkoutsRaw == nil || dayWorkoutsRaw!.isNull {
                dayWorkouts = nil
            } else {
                dayWorkouts = try DashboardTestSupport.workoutRows(dayWorkoutsRaw)
            }
            let actual = resolveActiveCalories(
                try DashboardTestSupport.hrSamples(item["hr"]),
                try DashboardTestSupport.profile(item["profile"]),
                DashboardTestSupport.num(item["restingHr"]),
                DashboardTestSupport.num(item["deviceKcal"], 0),
                DashboardTestSupport.num(item["calibratedVo2Max"]),
                try DashboardTestSupport.sleepIntervals(item["sleepIntervals"]),
                DashboardTestSupport.num(item["dailySteps"]),
                dayWorkouts
            )
            try DashboardTestSupport.assertEqual(
                actual,
                DashboardTestSupport.expectedValue(item),
                DashboardTestSupport.label(item, "resolveActiveCalories")
            )
        }
    }

    func testSummarizeWorkoutSpO2Parity() throws {
        let vectors = try DashboardTestSupport.loadVectors()
        for item in try cases(vectors, "dashboardHelpers", "summarizeWorkoutSpO2") {
            let actual = summarizeWorkoutSpO2(
                try DashboardTestSupport.workoutRow(item["workout"]),
                DashboardTestSupport.doubles(item["windowVals"])
            )
            try DashboardTestSupport.assertEqual(
                actual,
                DashboardTestSupport.expectedValue(item),
                DashboardTestSupport.label(item, "summarizeWorkoutSpO2")
            )
        }
    }

    func testResolveActiveWeatherLocationKeyParity() throws {
        let vectors = try DashboardTestSupport.loadVectors()
        for item in try cases(vectors, "dashboardHelpers", "resolveActiveWeatherLocationKey") {
            try DashboardTestSupport.assertEqual(
                resolveActiveWeatherLocationKey(try DashboardTestSupport.profile(item["profile"])),
                DashboardTestSupport.expectedValue(item),
                DashboardTestSupport.label(item, "resolveActiveWeatherLocationKey")
            )
        }
    }

    func testScopeWorkoutsWeatherToProfileParity() throws {
        let vectors = try DashboardTestSupport.loadVectors()
        for item in try cases(vectors, "dashboardHelpers", "scopeWorkoutsWeatherToProfile") {
            let actual = scopeWorkoutsWeatherToProfile(
                try DashboardTestSupport.workoutRows(item["workouts"]),
                try DashboardTestSupport.profile(item["profile"])
            )
            try DashboardTestSupport.assertEqual(
                DashboardTestSupport.flatWorkoutRows(actual),
                DashboardTestSupport.expectedValue(item),
                DashboardTestSupport.label(item, "scopeWorkoutsWeatherToProfile")
            )
        }
    }

    func testAttachWorkoutVo2EstimatesParity() throws {
        let vectors = try DashboardTestSupport.loadVectors()
        for item in try cases(vectors, "dashboardHelpers", "attachWorkoutVo2Estimates") {
            let workouts = try DashboardTestSupport.workoutSummaries(item["workouts"])
            // 这两个映射在导出脚本里是普通对象（按日期查表，顺序无关），不是键值对数组。
            let rhrByDate = try DashboardTestSupport.decode([String: Double?].self, item["rhrByDate"])
            let maxHrRaw = item["maxHrByDate"]
            var maxHrByDate: [String: Double]?
            if let maxHrRaw, !maxHrRaw.isNull {
                let map = try DashboardTestSupport.decode([String: Double].self, maxHrRaw)
                maxHrByDate = map.isEmpty ? nil : map
            }
            let actual = attachWorkoutVo2Estimates(
                workouts,
                try DashboardTestSupport.profile(item["profile"]),
                { date in rhrByDate[date] ?? nil },
                maxHrByDate.map { map in { date in map[date] ?? 0 } }
            )
            try DashboardTestSupport.assertEqual(
                actual,
                DashboardTestSupport.expectedValue(item),
                DashboardTestSupport.label(item, "attachWorkoutVo2Estimates")
            )
        }
    }

    func testExtractEpisodeTzOffsetMinParity() throws {
        let vectors = try DashboardTestSupport.loadVectors()
        for item in try cases(vectors, "dashboardHelpers", "extractEpisodeTzOffsetMin") {
            try DashboardTestSupport.assertEqual(
                extractEpisodeTzOffsetMin(try DashboardTestSupport.sleepRows(item["episode"])),
                DashboardTestSupport.expectedValue(item),
                DashboardTestSupport.label(item, "extractEpisodeTzOffsetMin")
            )
        }
    }

    func testCollectDailyTzOffsetsParity() throws {
        let vectors = try DashboardTestSupport.loadVectors()
        for item in try cases(vectors, "dashboardHelpers", "collectDailyTzOffsets") {
            let actual = collectDailyTzOffsets(
                DashboardTestSupport.array(item["dates"]).map { DashboardTestSupport.str($0) },
                try DashboardTestSupport.orderedMap(item["sleepByDate"], [StoredSleepRow].self),
                try DashboardTestSupport.orderedMap(item["primaryEpisodeByDate"], [StoredSleepRow].self),
                try DashboardTestSupport.workoutRows(item["workouts"])
            )
            try DashboardTestSupport.assertEqual(
                actual,
                DashboardTestSupport.expectedValue(item),
                DashboardTestSupport.label(item, "collectDailyTzOffsets")
            )
        }
    }

    // MARK: - queryPlanner

    func testPlanDailyQueryWindowParity() throws {
        let vectors = try DashboardTestSupport.loadVectors()
        for item in try cases(vectors, "queryPlanner", "planDailyQueryWindow") {
            let actual = planDailyQueryWindow(
                DashboardTestSupport.str(item["targetDate"]),
                DashboardTestSupport.str(item["timeZone"]),
                DashboardTestSupport.int(item["nowSec"], 0)
            )
            try DashboardTestSupport.assertEqual(
                actual,
                DashboardTestSupport.expectedValue(item),
                DashboardTestSupport.label(item, "planDailyQueryWindow")
            )
        }
    }

    func testPlanTrendsQueryWindowParity() throws {
        let vectors = try DashboardTestSupport.loadVectors()
        for item in try cases(vectors, "queryPlanner", "planTrendsQueryWindow") {
            let actual = planTrendsQueryWindow(
                DashboardTestSupport.num(item["days"], 30),
                DashboardTestSupport.str(item["endDate"]),
                DashboardTestSupport.str(item["timeZone"]),
                DashboardTestSupport.int(item["nowSec"], 0)
            )
            try DashboardTestSupport.assertEqual(
                actual,
                DashboardTestSupport.expectedValue(item),
                DashboardTestSupport.label(item, "planTrendsQueryWindow")
            )
        }
    }

    func testMergeMissingHrMapsParity() throws {
        let vectors = try DashboardTestSupport.loadVectors()
        for item in try cases(vectors, "queryPlanner", "mergeMissingHrMaps") {
            var hrByDate = try DashboardTestSupport.orderedMap(item["hrByDate"], [HeartRateSample].self)
            let extraMaps = try DashboardTestSupport.array(item["extraMaps"]).map {
                try DashboardTestSupport.orderedMap($0, [HeartRateSample].self)
            }
            mergeMissingHrMaps(&hrByDate, extraMaps)
            try DashboardTestSupport.assertEqual(
                DashboardTestSupport.pairList(hrByDate),
                DashboardTestSupport.expectedValue(item),
                DashboardTestSupport.label(item, "mergeMissingHrMaps")
            )
        }
    }

    func testAssembleDailySpo2FromBatchParity() throws {
        let vectors = try DashboardTestSupport.loadVectors()
        for item in try cases(vectors, "queryPlanner", "assembleDailySpo2FromBatch") {
            let windowRaw = item["overnightWindow"]
            let window: EpisodeWindow?
            if let windowRaw, !windowRaw.isNull {
                window = try DashboardTestSupport.decode(EpisodeWindow.self, windowRaw)
            } else {
                window = nil
            }
            let actual = assembleDailySpo2FromBatch(
                try DashboardTestSupport.spo2Samples(item["batchedSpo2"]),
                window,
                DashboardTestSupport.array(item["baselineDates"]).map { DashboardTestSupport.str($0) },
                try DashboardTestSupport.orderedMap(item["primaryEpisodeByDate"], [StoredSleepRow].self),
                try DashboardTestSupport.workoutRows(item["rawTodayWorkouts"])
            )
            let expected = DashboardTestSupport.expectedValue(item)
            try DashboardTestSupport.assertEqual(
                actual.overnightSpo2Vals,
                expected?["overnightSpo2Vals"],
                DashboardTestSupport.label(item, "assembleDailySpo2FromBatch.overnightSpo2Vals")
            )
            try DashboardTestSupport.assertEqual(
                DashboardTestSupport.pairList(actual.baselineOvernightSpo2ByDate),
                expected?["baselineOvernightSpo2ByDate"],
                DashboardTestSupport.label(item, "assembleDailySpo2FromBatch.baselineOvernightSpo2ByDate")
            )
            try DashboardTestSupport.assertEqual(
                actual.todayWorkouts,
                expected?["todayWorkouts"],
                DashboardTestSupport.label(item, "assembleDailySpo2FromBatch.todayWorkouts")
            )
        }
    }

    func testAssembleTrendsSpo2FromBatchParity() throws {
        let vectors = try DashboardTestSupport.loadVectors()
        for item in try cases(vectors, "queryPlanner", "assembleTrendsSpo2FromBatch") {
            let actual = assembleTrendsSpo2FromBatch(
                try DashboardTestSupport.spo2Samples(item["batchedSpo2"]),
                DashboardTestSupport.array(item["evalDates"]).map { DashboardTestSupport.str($0) },
                try DashboardTestSupport.orderedMap(item["primaryEpisodeByDate"], [StoredSleepRow].self),
                try DashboardTestSupport.workoutRows(item["rawRangeWorkouts"])
            )
            let expected = DashboardTestSupport.expectedValue(item)
            try DashboardTestSupport.assertEqual(
                DashboardTestSupport.pairList(actual.overnightSpo2ByDate),
                expected?["overnightSpo2ByDate"],
                DashboardTestSupport.label(item, "assembleTrendsSpo2FromBatch.overnightSpo2ByDate")
            )
            try DashboardTestSupport.assertEqual(
                actual.rangeWorkouts,
                expected?["rangeWorkouts"],
                DashboardTestSupport.label(item, "assembleTrendsSpo2FromBatch.rangeWorkouts")
            )
        }
    }

    // MARK: - 聚合入口

    func testComputeDailyOverviewParity() throws {
        let vectors = try DashboardTestSupport.loadVectors()
        for item in try cases(vectors, "dailyOverview", "computeDailyOverview") {
            let actual = DailyOverviewAnalytics.compute(try dailySnapshot(item["snapshot"]))
            try DashboardTestSupport.assertEqual(
                actual,
                DashboardTestSupport.expectedValue(item),
                DashboardTestSupport.label(item, "computeDailyOverview")
            )
        }
    }

    func testComputeTrendsParity() throws {
        let vectors = try DashboardTestSupport.loadVectors()
        for item in try cases(vectors, "trends", "computeTrends") {
            let actual = TrendsAnalytics.compute(try trendsSnapshot(item["snapshot"]))
            try DashboardTestSupport.assertEqual(
                actual,
                DashboardTestSupport.expectedValue(item),
                DashboardTestSupport.label(item, "computeTrends")
            )
        }
    }
}
