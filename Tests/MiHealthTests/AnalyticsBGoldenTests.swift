import CoreFoundation
import Foundation
import XCTest
@testable import MiHealth

/// 任务 12：统计内核 B —— Sleep / Stress / Fitness / QueryPlanner / DashboardHelpers /
/// DailyOverview / Trends 黄金向量测试。
/// 向量由 `scripts/golden/gen-analytics-b.ts` 直接调用参考 miband-pulse 的 core 包产出，
/// 存入 `scripts/golden/fixtures/analytics-b.json`。

// MARK: - JSON 互转辅助（独立命名避免与 AnalyticsAGoldenTests 冲突）

/// 将 String raw 枚举统一转成 rawValue 字符串。
protocol AnalyticsBStringRawEnum {
    var rawValue: String { get }
}

extension BreathStatus: AnalyticsBStringRawEnum {}
extension SleepRegularityStatus: AnalyticsBStringRawEnum {}
extension OvernightHrDipStatus: AnalyticsBStringRawEnum {}
extension StressLevel: AnalyticsBStringRawEnum {}
extension StressBalanceStatus: AnalyticsBStringRawEnum {}
extension StressSource: AnalyticsBStringRawEnum {}
extension CardioFitnessRating: AnalyticsBStringRawEnum {}
extension CardioFitnessMethod: AnalyticsBStringRawEnum {}
extension CaloriesSource: AnalyticsBStringRawEnum {}
extension HeatStressLevel: AnalyticsBStringRawEnum {}
extension HrvTrendStatus: AnalyticsBStringRawEnum {}
extension HealthSignalKey: AnalyticsBStringRawEnum {}
extension HealthSignalSeverity: AnalyticsBStringRawEnum {}
extension HealthMonitorStatus: AnalyticsBStringRawEnum {}
extension HealthMonitorReasonCode: AnalyticsBStringRawEnum {}
extension TrainingLoadStatus: AnalyticsBStringRawEnum {}
extension TargetAdviceCode: AnalyticsBStringRawEnum {}
extension TargetProgressStatus: AnalyticsBStringRawEnum {}
extension TargetLoadAdjustment: AnalyticsBStringRawEnum {}
extension TravelDirection: AnalyticsBStringRawEnum {}
extension ComparisonMetricKey: AnalyticsBStringRawEnum {}
extension ComparisonSentiment: AnalyticsBStringRawEnum {}

protocol AnalyticsBOptionalValue {
    var bWrapped: Any? { get }
}

extension Optional: AnalyticsBOptionalValue {
    var bWrapped: Any? {
        switch self {
        case .none: return nil
        case .some(let v): return v
        }
    }
}

/// 把 Swift 值（含 nil 可选、String raw 枚举、嵌套 struct、字典、数组）转成与 JSONSerialization
/// 同形的 `Any` 树：nil 可选 → NSNull（保持键存在），枚举 → rawValue。
func analyticsBEncodeJSON(_ value: Any) -> Any {
    if value is NSNull { return NSNull() }
    if let opt = value as? any AnalyticsBOptionalValue {
        if let inner = opt.bWrapped { return analyticsBEncodeJSON(inner) }
        return NSNull()
    }
    if type(of: value) == Bool.self, let b = value as? Bool { return NSNumber(value: b) }
    if type(of: value) == Int.self, let i = value as? Int { return NSNumber(value: i) }
    if type(of: value) == Double.self, let d = value as? Double { return NSNumber(value: d) }
    if let s = value as? String { return s }
    if let e = value as? any AnalyticsBStringRawEnum { return e.rawValue }
    // 参考的 StoredSleepRow / StoredWorkoutRow / WorkoutSummary 是扁平对象（字段平铺 + date），
    // Swift 侧为包装结构（session / workout + date）；编码时展平以对齐参考 JSON 形状。
    if let row = value as? StoredSleepRow {
        var out = analyticsBEncodeJSON(row.session) as? [String: Any] ?? [:]
        out["date"] = row.date
        return out
    }
    if let w = value as? StoredWorkoutRow {
        var out = analyticsBEncodeJSON(w.workout) as? [String: Any] ?? [:]
        out["date"] = w.date
        return out
    }
    if let ws = value as? WorkoutSummary {
        var out = analyticsBEncodeJSON(ws.workout) as? [String: Any] ?? [:]
        out["date"] = ws.date
        out["spo2Avg"] = analyticsBEncodeJSON(ws.spo2Avg as Any)
        out["spo2Min"] = analyticsBEncodeJSON(ws.spo2Min as Any)
        out["spo2Max"] = analyticsBEncodeJSON(ws.spo2Max as Any)
        out["vo2MaxEstimate"] = analyticsBEncodeJSON(ws.vo2MaxEstimate as Any)
        out["vo2ExcludedByElevation"] = analyticsBEncodeJSON(ws.vo2ExcludedByElevation as Any)
        out["vo2HeatAdjusted"] = analyticsBEncodeJSON(ws.vo2HeatAdjusted as Any)
        out["heatStressLevel"] = analyticsBEncodeJSON(ws.heatStressLevel as Any)
        return out
    }
    if let dict = value as? [String: Any] {
        var out: [String: Any] = [:]
        for (k, v) in dict { out[k] = analyticsBEncodeJSON(v) }
        return out
    }
    if let arr = value as? [Any] { return arr.map { analyticsBEncodeJSON($0) } }
    let mirror = Mirror(reflecting: value)
    if mirror.displayStyle == .dictionary {
        var out: [String: Any] = [:]
        for child in mirror.children {
            let pair = Mirror(reflecting: child.value)
            let kv = Array(pair.children)
            if kv.count == 2 {
                let keyStr = "\(kv[0].value)"
                out[keyStr] = analyticsBEncodeJSON(kv[1].value)
            }
        }
        return out
    }
    if mirror.displayStyle == .struct || mirror.displayStyle == .class {
        var out: [String: Any] = [:]
        for child in mirror.children {
            if let label = child.label {
                out[label] = analyticsBEncodeJSON(child.value)
            }
        }
        return out
    }
    return NSNull()
}

private func bJsonBool(_ v: Any) -> Bool? {
    if let n = v as? NSNumber {
        if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue }
        return nil
    }
    if type(of: v) == Bool.self, let b = v as? Bool { return b }
    return nil
}

private func bJsonNumber(_ v: Any) -> Double? {
    if let n = v as? NSNumber {
        if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
        return n.doubleValue
    }
    if type(of: v) == Bool.self { return nil }
    if let d = v as? Double { return d }
    if let i = v as? Int { return Double(i) }
    return nil
}

/// 递归比较：null 仅匹配 null、bool 全等、数字容差 1e-9（NaN 匹配 NaN）、字符串全等、
/// 数组长度与元素、字典键集合完全一致。
func assertAnalyticsBJSONEqual(
    _ actual: Any,
    _ expected: Any,
    _ label: String,
    file: StaticString = #filePath,
    line: UInt = #line
) {
    let actualIsNull = actual is NSNull
    let expectedIsNull = expected is NSNull
    if actualIsNull || expectedIsNull {
        if actualIsNull && expectedIsNull { return }
        XCTFail("\(label): null mismatch actual=\(actual) expected=\(expected)", file: file, line: line)
        return
    }

    let aBool = bJsonBool(actual)
    let eBool = bJsonBool(expected)
    if aBool != nil || eBool != nil {
        if let a = aBool, let e = eBool {
            XCTAssertEqual(a, e, label, file: file, line: line)
        } else {
            XCTFail("\(label): bool mismatch actual=\(actual) expected=\(expected)", file: file, line: line)
        }
        return
    }

    let aNum = bJsonNumber(actual)
    let eNum = bJsonNumber(expected)
    if aNum != nil || eNum != nil {
        guard let a = aNum, let e = eNum else {
            XCTFail("\(label): number mismatch actual=\(actual) expected=\(expected)", file: file, line: line)
            return
        }
        if a.isNaN || e.isNaN {
            XCTAssertTrue(a.isNaN && e.isNaN, "\(label): NaN mismatch \(a) vs \(e)", file: file, line: line)
            return
        }
        XCTAssertEqual(a, e, accuracy: 1e-9, label, file: file, line: line)
        return
    }

    if let a = actual as? String, let e = expected as? String {
        XCTAssertEqual(a, e, label, file: file, line: line)
        return
    }

    if let a = actual as? [Any], let e = expected as? [Any] {
        XCTAssertEqual(a.count, e.count, "\(label): array count", file: file, line: line)
        for i in 0..<min(a.count, e.count) {
            assertAnalyticsBJSONEqual(a[i], e[i], "\(label)[\(i)]", file: file, line: line)
        }
        return
    }

    if let a = actual as? [String: Any], let e = expected as? [String: Any] {
        let aKeys = Set(a.keys)
        let eKeys = Set(e.keys)
        // 参考中的条件展开字段（`...(cond ? { k: v } : {})`）在条件为假时省略键；
        // Swift 可选字段编码为 NSNull 且键始终存在。因此允许「actual 为 null 且 expected 缺键」。
        let extra = aKeys.subtracting(eKeys).filter { k in !((a[k] ?? NSNull()) is NSNull) }.sorted()
        let missing = eKeys.subtracting(aKeys).sorted()
        if !extra.isEmpty || !missing.isEmpty {
            XCTFail("\(label): key mismatch missing=\(missing) extra=\(extra)", file: file, line: line)
            return
        }
        for k in eKeys.sorted() {
            guard let aVal = a[k], let eVal = e[k] else { continue }
            assertAnalyticsBJSONEqual(aVal, eVal, "\(label).\(k)", file: file, line: line)
        }
        return
    }

    XCTFail("\(label): type mismatch actual=\(actual) expected=\(expected)", file: file, line: line)
}

// MARK: - 输入解码辅助

private func bDict(_ obj: Any?, file: StaticString = #filePath, line: UInt = #line) -> [String: Any] {
    guard let d = obj as? [String: Any] else {
        XCTFail("expected dict, got \(String(describing: obj))", file: file, line: line)
        return [:]
    }
    return d
}

private func bCases(_ obj: Any?, file: StaticString = #filePath, line: UInt = #line) -> [[String: Any]] {
    guard let arr = obj as? [[String: Any]] else {
        XCTFail("expected case array, got \(String(describing: obj))", file: file, line: line)
        return []
    }
    return arr
}

private func bReqStr(_ obj: Any?, _ key: String, file: StaticString = #filePath, line: UInt = #line) -> String {
    guard let v = bDict(obj, file: file, line: line)[key] as? String else {
        XCTFail("missing string \(key)", file: file, line: line)
        return ""
    }
    return v
}

private func bOptStr(_ obj: Any?, _ key: String) -> String? {
    guard let v = bDict(obj)[key], !(v is NSNull) else { return nil }
    return v as? String
}

private func bReqInt(_ obj: Any?, _ key: String, file: StaticString = #filePath, line: UInt = #line) -> Int {
    guard let v = bDict(obj, file: file, line: line)[key] as? NSNumber else {
        XCTFail("missing int \(key)", file: file, line: line)
        return 0
    }
    return v.intValue
}

private func bDoubleValue(_ v: Any?) -> Double? {
    guard let v = v, !(v is NSNull) else { return nil }
    if let s = v as? String {
        switch s {
        case "NaN": return .nan
        case "Infinity": return .infinity
        case "-Infinity": return -.infinity
        default: return nil
        }
    }
    if let n = v as? NSNumber { return n.doubleValue }
    return nil
}

private func bOptInt(_ obj: Any?, _ key: String) -> Int? {
    guard let v = bDict(obj)[key], !(v is NSNull) else { return nil }
    if let n = v as? NSNumber { return n.intValue }
    return nil
}

private func bReqDouble(_ obj: Any?, _ key: String, file: StaticString = #filePath, line: UInt = #line) -> Double {
    guard let v = bDoubleValue(bDict(obj, file: file, line: line)[key]) else {
        XCTFail("missing double \(key)", file: file, line: line)
        return .nan
    }
    return v
}

private func bOptDouble(_ obj: Any?, _ key: String) -> Double? {
    bDoubleValue(bDict(obj)[key])
}

private func bReqBool(_ obj: Any?, _ key: String, file: StaticString = #filePath, line: UInt = #line) -> Bool {
    guard let v = bDict(obj, file: file, line: line)[key] as? Bool else {
        XCTFail("missing bool \(key)", file: file, line: line)
        return false
    }
    return v
}

private func bOptBool(_ obj: Any?, _ key: String) -> Bool? {
    guard let v = bDict(obj)[key], !(v is NSNull) else { return nil }
    return v as? Bool
}

private func bDoubleArray(_ obj: Any?, _ key: String, file: StaticString = #filePath, line: UInt = #line) -> [Double] {
    guard let arr = bDict(obj, file: file, line: line)[key] as? [Any] else {
        XCTFail("missing double array \(key)", file: file, line: line)
        return []
    }
    return arr.map { bDoubleValue($0) ?? .nan }
}

private func bOptDoubleArray(_ obj: Any?, _ key: String) -> [Double]? {
    guard let arr = bDict(obj)[key], !(arr is NSNull), let list = arr as? [Any] else { return nil }
    return list.map { bDoubleValue($0) ?? .nan }
}

private func bIntArray(_ obj: Any?, _ key: String, file: StaticString = #filePath, line: UInt = #line) -> [Int] {
    guard let arr = bDict(obj, file: file, line: line)[key] as? [Any] else {
        XCTFail("missing int array \(key)", file: file, line: line)
        return []
    }
    return arr.map { ($0 as? NSNumber)?.intValue ?? 0 }
}

private func bOptIntArray(_ obj: Any?, _ key: String) -> [Int]? {
    guard let arr = bDict(obj)[key], !(arr is NSNull), let list = arr as? [Any] else { return nil }
    return list.map { ($0 as? NSNumber)?.intValue ?? 0 }
}

// MARK: - 领域对象解码

private func bDecodeSleepStage(_ obj: Any?) -> SleepStage {
    SleepStage(
        startTime: bReqInt(obj, "startTime"),
        endTime: bReqInt(obj, "endTime"),
        stage: bReqInt(obj, "stage")
    )
}

private func bDecodeSleepRow(_ obj: Any?) -> StoredSleepRow {
    let s = SleepSession(
        startTime: bReqInt(obj, "startTime"),
        endTime: bReqInt(obj, "endTime"),
        inBedStart: bReqInt(obj, "inBedStart"),
        inBedEnd: bReqInt(obj, "inBedEnd"),
        inBedStartTs: bOptInt(obj, "inBedStartTs"),
        inBedEndTs: bOptInt(obj, "inBedEndTs"),
        durationMin: bReqInt(obj, "durationMin"),
        deepMin: bReqInt(obj, "deepMin"),
        lightMin: bReqInt(obj, "lightMin"),
        remMin: bReqInt(obj, "remMin"),
        awakeMin: bReqInt(obj, "awakeMin"),
        efficiency: bReqInt(obj, "efficiency"),
        stages: (bDict(obj)["stages"] as? [[String: Any]] ?? []).map { bDecodeSleepStage($0) },
        avgHrvMs: bOptDouble(obj, "avgHrvMs"),
        minHrvMs: bOptDouble(obj, "minHrvMs"),
        maxHrvMs: bOptDouble(obj, "maxHrvMs"),
        hrvAnalysisTimeSec: bOptInt(obj, "hrvAnalysisTimeSec"),
        avgHr: bOptInt(obj, "avgHr"),
        breathRate: bOptDouble(obj, "breathRate"),
        breathQuality: bOptInt(obj, "breathQuality"),
        tzIn15Min: bOptDouble(obj, "tzIn15Min"),
        tzOffsetMin: bOptInt(obj, "tzOffsetMin")
    )
    return StoredSleepRow(session: s, date: bReqStr(obj, "date"))
}

private func bDecodeSleepRows(_ obj: Any?, _ key: String = "rows") -> [StoredSleepRow] {
    (bDict(obj)[key] as? [[String: Any]] ?? []).map { bDecodeSleepRow($0) }
}

private func bDecodeHrSample(_ obj: Any?) -> HeartRateSample {
    let d = bDict(obj)
    let ts: Int
    if let n = d["timestamp"] as? NSNumber {
        ts = n.intValue
    } else if (d["timestamp"] as? String) == "NaN" {
        ts = -1
    } else {
        ts = -1
    }
    let bpm: Int
    if let n = d["bpm"] as? NSNumber {
        bpm = n.intValue
    } else {
        bpm = 0
    }
    return HeartRateSample(timestamp: ts, bpm: bpm, source: bOptStr(obj, "source"), tzOffsetMin: bOptInt(obj, "tzOffsetMin"))
}

private func bDecodeHrSamples(_ obj: Any?, _ key: String = "hrSamples") -> [HeartRateSample] {
    (bDict(obj)[key] as? [[String: Any]] ?? []).map { bDecodeHrSample($0) }
}

private func bDecodeSpo2Samples(_ obj: Any?, _ key: String = "batchedSpo2") -> [SpO2Sample] {
    (bDict(obj)[key] as? [[String: Any]] ?? []).map { s in
        SpO2Sample(
            timestamp: bReqInt(s, "timestamp"),
            value: bReqInt(s, "value"),
            tzOffsetMin: bOptInt(s, "tzOffsetMin")
        )
    }
}

private func bDecodeStressSample(_ obj: Any?) -> StressSample {
    StressSample(
        timestamp: bReqInt(obj, "timestamp"),
        value: bReqInt(obj, "value"),
        source: bOptStr(obj, "source"),
        tzOffsetMin: bOptInt(obj, "tzOffsetMin")
    )
}

private func bDecodeStressSamples(_ obj: Any?, _ key: String = "samples") -> [StressSample] {
    (bDict(obj)[key] as? [[String: Any]] ?? []).map { bDecodeStressSample($0) }
}

private func bDecodeHourlySteps(_ obj: Any?, _ key: String = "todayHourlySteps") -> [HourlyStep] {
    (bDict(obj)[key] as? [[String: Any]] ?? []).map { h in
        HourlyStep(ts: bReqInt(h, "ts"), steps: bReqInt(h, "steps"))
    }
}

private func bDecodeWorkout(_ obj: Any?) -> WorkoutRecord {
    let zones = bDict(obj)["zonesSec"] as? [String: Any] ?? [:]
    return WorkoutRecord(
        startTime: bReqInt(obj, "startTime"),
        endTime: bReqInt(obj, "endTime"),
        sportKey: bReqStr(obj, "sportKey"),
        category: bReqStr(obj, "category"),
        sportType: bOptInt(obj, "sportType"),
        durationSec: bReqInt(obj, "durationSec"),
        distanceM: bOptDouble(obj, "distanceM"),
        calories: bOptDouble(obj, "calories"),
        avgHr: bOptInt(obj, "avgHr"),
        maxHr: bOptInt(obj, "maxHr"),
        minHr: bOptInt(obj, "minHr"),
        avgPaceSecPerKm: bOptDouble(obj, "avgPaceSecPerKm"),
        maxSpeedKmh: bOptDouble(obj, "maxSpeedKmh"),
        steps: bOptInt(obj, "steps"),
        avgCadence: bOptInt(obj, "avgCadence"),
        zonesSec: WorkoutHrZonesSec(
            warmup: (zones["warmup"] as? NSNumber)?.intValue ?? 0,
            fatBurn: (zones["fatBurn"] as? NSNumber)?.intValue ?? 0,
            aerobic: (zones["aerobic"] as? NSNumber)?.intValue ?? 0,
            anaerobic: (zones["anaerobic"] as? NSNumber)?.intValue ?? 0,
            extreme: (zones["extreme"] as? NSNumber)?.intValue ?? 0
        ),
        elevationGainM: bOptDouble(obj, "elevationGainM"),
        elevationLossM: bOptDouble(obj, "elevationLossM"),
        aerobicEffect: bOptDouble(obj, "aerobicEffect"),
        anaerobicEffect: bOptDouble(obj, "anaerobicEffect"),
        recoveryTimeHours: bOptInt(obj, "recoveryTimeHours"),
        avgStrideCm: bOptInt(obj, "avgStrideCm"),
        avgGroundContactMs: bOptInt(obj, "avgGroundContactMs"),
        tzOffsetMin: bOptInt(obj, "tzOffsetMin"),
        weatherTempC: bOptDouble(obj, "weatherTempC"),
        weatherHumidityPct: bOptInt(obj, "weatherHumidityPct"),
        weatherDewPointC: bOptDouble(obj, "weatherDewPointC"),
        weatherCityId: bOptStr(obj, "weatherCityId")
    )
}

private func bDecodeWorkoutRow(_ obj: Any?) -> StoredWorkoutRow {
    StoredWorkoutRow(workout: bDecodeWorkout(obj), date: bReqStr(obj, "date"))
}

private func bDecodeWorkoutRows(_ obj: Any?, _ key: String = "rows") -> [StoredWorkoutRow] {
    (bDict(obj)[key] as? [[String: Any]] ?? []).map { bDecodeWorkoutRow($0) }
}

private func bDecodeWorkoutSummary(_ obj: Any?) -> WorkoutSummary {
    let w = bDecodeWorkout(obj)
    return WorkoutSummary(
        workout: w,
        date: bReqStr(obj, "date"),
        spo2Avg: bOptDouble(obj, "spo2Avg"),
        spo2Min: bOptInt(obj, "spo2Min"),
        spo2Max: bOptInt(obj, "spo2Max"),
        vo2MaxEstimate: bOptDouble(obj, "vo2MaxEstimate"),
        vo2ExcludedByElevation: bOptBool(obj, "vo2ExcludedByElevation"),
        vo2HeatAdjusted: bOptBool(obj, "vo2HeatAdjusted"),
        heatStressLevel: bOptStr(obj, "heatStressLevel").flatMap { HeatStressLevel(rawValue: $0) }
    )
}

private func bDecodeWorkoutSummaries(_ obj: Any?, _ key: String = "workouts") -> [WorkoutSummary] {
    (bDict(obj)[key] as? [[String: Any]] ?? []).map { bDecodeWorkoutSummary($0) }
}

private func bDecodeProfile(_ obj: Any?) -> UserProfileSettings {
    UserProfileSettings(
        age: bReqInt(obj, "age"),
        sex: bReqStr(obj, "sex"),
        customMaxHr: bOptInt(obj, "customMaxHr"),
        heightCm: bOptInt(obj, "heightCm"),
        weightKg: bOptDouble(obj, "weightKg"),
        baseSleepNeedMin: bReqInt(obj, "baseSleepNeedMin"),
        stepGoal: bReqInt(obj, "stepGoal"),
        syncIntervalMinutes: bReqInt(obj, "syncIntervalMinutes"),
        language: bReqStr(obj, "language"),
        stressSource: bReqStr(obj, "stressSource"),
        weatherHeatAdjust: bOptBool(obj, "weatherHeatAdjust") ?? false,
        weatherLat: bOptDouble(obj, "weatherLat"),
        weatherLon: bOptDouble(obj, "weatherLon"),
        weatherTzOffsetMin: bOptInt(obj, "weatherTzOffsetMin")
    )
}

private func bDecodeIntervals(_ obj: Any?, _ key: String) -> [SleepInterval]? {
    guard let raw = bDict(obj)[key], !(raw is NSNull), let arr = raw as? [[String: Any]] else { return nil }
    return arr.map { iv in
        SleepInterval(startTime: bReqDouble(iv, "startTime"), endTime: bReqDouble(iv, "endTime"))
    }
}

private func bDecodeSleepRowMap(_ obj: Any?) -> [String: [StoredSleepRow]] {
    guard let map = obj as? [String: Any] else { return [:] }
    var out: [String: [StoredSleepRow]] = [:]
    for (k, v) in map {
        if let arr = v as? [[String: Any]] {
            out[k] = arr.map { bDecodeSleepRow($0) }
        }
    }
    return out
}

private func bDecodeIntMap(_ obj: Any?) -> [String: Int] {
    guard let map = obj as? [String: Any] else { return [:] }
    var out: [String: Int] = [:]
    for (k, v) in map {
        if let n = v as? NSNumber { out[k] = n.intValue }
    }
    return out
}

private func bDecodeIntArrayMap(_ obj: Any?) -> [String: [Int]] {
    guard let map = obj as? [String: Any] else { return [:] }
    var out: [String: [Int]] = [:]
    for (k, v) in map {
        if let arr = v as? [Any] { out[k] = arr.map { ($0 as? NSNumber)?.intValue ?? 0 } }
    }
    return out
}

private func bDecodeHrMap(_ obj: Any?) -> [String: [HeartRateSample]] {
    guard let map = obj as? [String: Any] else { return [:] }
    var out: [String: [HeartRateSample]] = [:]
    for (k, v) in map {
        if let arr = v as? [[String: Any]] { out[k] = arr.map { bDecodeHrSample($0) } }
    }
    return out
}

private func bDecodeStressMap(_ obj: Any?) -> [String: [StressSample]] {
    guard let map = obj as? [String: Any] else { return [:] }
    var out: [String: [StressSample]] = [:]
    for (k, v) in map {
        if let arr = v as? [[String: Any]] { out[k] = arr.map { bDecodeStressSample($0) } }
    }
    return out
}

private func bDecodeHourlyStepsMap(_ obj: Any?) -> [String: [HourlyStep]]? {
    guard let raw = bDict(obj)["hourlyStepsByDate"], !(raw is NSNull), let map = raw as? [String: Any] else {
        return nil
    }
    var out: [String: [HourlyStep]] = [:]
    for (k, v) in map {
        if let arr = v as? [[String: Any]] {
            out[k] = arr.map { h in HourlyStep(ts: bReqInt(h, "ts"), steps: bReqInt(h, "steps")) }
        }
    }
    return out
}

private func bDecodeWorkoutVo2Context(_ obj: Any?) -> WorkoutVo2Context {
    WorkoutVo2Context(
        actualAge: bReqDouble(obj, "actualAge"),
        sex: bReqStr(obj, "sex"),
        maxHrUsed: bReqDouble(obj, "maxHrUsed"),
        restingHrUsed: bReqDouble(obj, "restingHrUsed"),
        weightKg: bOptDouble(obj, "weightKg"),
        applyHeatAdjustment: bOptBool(obj, "applyHeatAdjustment")
    )
}

// MARK: - 测试类

final class AnalyticsBGoldenTests: XCTestCase {

    private func fixture() throws -> [String: Any] {
        try Golden.load("analytics-b")
    }

    private func check(_ actual: Any, _ c: [String: Any], _ prefix: String, file: StaticString = #filePath, line: UInt = #line) {
        let name = (c["name"] as? String) ?? "?"
        guard let expected = c["expected"] else {
            XCTFail("missing expected for \(name)", file: file, line: line)
            return
        }
        assertAnalyticsBJSONEqual(analyticsBEncodeJSON(actual), expected, "\(prefix)/\(name)", file: file, line: line)
    }

    // MARK: 1) Sleep: calculateSleepNeed

    func test_calculateSleepNeed_golden() throws {
        let j = try fixture()
        let list = bCases(j["calculateSleepNeed"])
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let input = bDict(c["input"])
            let got = calculateSleepNeed(
                baseNeedMin: bReqInt(input, "baseNeedMin"),
                priorSleepDeficitMin: bReqDouble(input, "priorSleepDeficitMin"),
                priorStrainPct: bReqDouble(input, "priorStrainPct")
            )
            check(got, c, "calculateSleepNeed")
        }
        XCTAssertEqual(calculateSleepNeed(baseNeedMin: 450), 450)
        XCTAssertEqual(calculateSleepNeed(baseNeedMin: 450, priorSleepDeficitMin: 300, priorStrainPct: 100), 450 + 90 + 45)
    }

    // MARK: 2) Sleep: evaluateBreathStatus

    func test_evaluateBreathStatus_golden() throws {
        let j = try fixture()
        let list = bCases(j["evaluateBreathStatus"])
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let input = bDict(c["input"])
            let got = evaluateBreathStatus(
                breathRate: bOptDouble(input, "breathRate"),
                breathQuality: bOptInt(input, "breathQuality"),
                baselineBreathRates: bDoubleArray(input, "baselineBreathRates")
            )
            check(got, c, "evaluateBreathStatus")
        }
        XCTAssertEqual(BreathStatus.watch.rawValue, "watch")
        XCTAssertEqual(BreathStatus.elevated.rawValue, "elevated")
    }

    // MARK: 3) Sleep: calculateSleepRegularity

    func test_calculateSleepRegularity_golden() throws {
        let j = try fixture()
        let list = bCases(j["calculateSleepRegularity"])
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let input = bDict(c["input"])
            let nights = (input["overnightNights"] as? [[String: Any]] ?? []).map { n in
                OvernightNight(
                    date: bReqStr(n, "date"),
                    startTime: bReqInt(n, "startTime"),
                    endTime: bReqInt(n, "endTime"),
                    tzOffsetMin: bOptInt(n, "tzOffsetMin")
                )
            }
            let got = calculateSleepRegularity(
                overnightNights: nights,
                timeZone: bReqStr(input, "timeZone")
            )
            check(got as Any, c, "calculateSleepRegularity")
        }
        XCTAssertEqual(SleepRegularityStatus.consistent.rawValue, "consistent")
    }

    // MARK: 4) Sleep: calculateOvernightHrDip

    func test_calculateOvernightHrDip_golden() throws {
        let j = try fixture()
        let list = bCases(j["calculateOvernightHrDip"])
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let input = bDict(c["input"])
            let got = calculateOvernightHrDip(
                hrSamples: bDecodeHrSamples(input),
                sleepStartSec: bReqInt(input, "sleepStartSec"),
                sleepEndSec: bReqInt(input, "sleepEndSec")
            )
            check(got as Any, c, "calculateOvernightHrDip")
        }
        XCTAssertEqual(OvernightHrDipStatus.early.rawValue, "early")
        XCTAssertEqual(OvernightHrDipStatus.mid.rawValue, "mid")
        XCTAssertEqual(OvernightHrDipStatus.late.rawValue, "late")
    }

    // MARK: 5) Sleep: calculateSleepAnalysis / clipOverlappingDurationMin

    func test_calculateSleepAnalysis_golden() throws {
        let j = try fixture()
        let list = bCases(j["calculateSleepAnalysis"])
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let input = bDict(c["input"])
            let got = calculateSleepAnalysis(
                sessions: bDecodeSleepRows(input, "sessions"),
                baseNeedMin: bReqInt(input, "baseNeedMin"),
                priorSleepDeficitMin: bReqDouble(input, "priorSleepDeficitMin"),
                priorStrainPct: bReqDouble(input, "priorStrainPct")
            )
            check(got, c, "calculateSleepAnalysis")
        }
        let empty = calculateSleepAnalysis(sessions: [])
        XCTAssertNil(empty.score)
        XCTAssertFalse(empty.hasOvernight)
        XCTAssertEqual(empty.debtMin, 450)
    }

    func test_clipOverlappingDurationMin_golden() throws {
        let j = try fixture()
        let list = bCases(j["clipOverlappingDurationMin"])
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let input = bDict(c["input"])
            check(clipOverlappingDurationMin(bDecodeSleepRows(input, "rows")), c, "clipOverlappingDurationMin")
        }
    }

    // MARK: 6) Stress

    func test_classifyStressLevel_golden() throws {
        let j = try fixture()
        let list = bCases(j["classifyStressLevel"])
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let input = bDict(c["input"])
            check(classifyStressLevel(bReqDouble(input, "score")), c, "classifyStressLevel")
        }
        XCTAssertEqual(StressLevel.relaxed.rawValue, "relaxed")
        XCTAssertEqual(StressLevel.high.rawValue, "high")
    }

    func test_deriveAutonomicStressSamples_golden() throws {
        let j = try fixture()
        let list = bCases(j["deriveAutonomicStressSamples"])
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let input = bDict(c["input"])
            let spans = (input["workouts"] as? [[String: Any]] ?? []).map { w in
                StressWorkoutSpan(startTime: bReqDouble(w, "startTime"), endTime: bReqDouble(w, "endTime"))
            }
            let hourly = bDecodeHourlySteps(input, "hourlySteps")
            let got = deriveAutonomicStressSamples(AutonomicStressInput(
                hrSamples: bDecodeHrSamples(input),
                baselineRhrBpm: bOptDouble(input, "baselineRhrBpm"),
                age: bReqDouble(input, "age"),
                customMaxHr: bOptDouble(input, "customMaxHr"),
                sleepIntervals: bDecodeIntervals(input, "sleepIntervals"),
                workouts: spans.isEmpty ? nil : spans,
                hourlySteps: hourly.isEmpty ? nil : hourly
            ))
            check(got, c, "deriveAutonomicStressSamples")
        }
        let bad = deriveAutonomicStressSamples(AutonomicStressInput(hrSamples: [], baselineRhrBpm: nil, age: 30))
        XCTAssertTrue(bad.samples.isEmpty)
        XCTAssertEqual(bad.binMinutes, 15)
    }

    func test_calculateDailyStress_golden() throws {
        let j = try fixture()
        let list = bCases(j["calculateDailyStress"])
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let input = bDict(c["input"])
            let opts = bDict(input["options"])
            let options = CalculateDailyStressOptions(
                source: bOptStr(opts, "source").flatMap { StressSource(rawValue: $0) },
                nominalStepMin: bOptDouble(opts, "nominalStepMin")
            )
            let got = calculateDailyStress(
                bDecodeStressSamples(input, "samples"),
                sleepIntervals: bDecodeIntervals(input, "sleepIntervals") ?? [],
                options: options
            )
            check(got, c, "calculateDailyStress")
        }
        let empty = calculateDailyStress([])
        XCTAssertNil(empty.avg)
        XCTAssertEqual(empty.source, StressSource.none)
        XCTAssertEqual(StressBalanceStatus.restorative.rawValue, "restorative")
    }

    func test_downsampleStress_golden() throws {
        let j = try fixture()
        let list = bCases(j["downsampleStress"])
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let input = bDict(c["input"])
            let got = downsampleStress(
                samples: bDecodeStressSamples(input, "samples"),
                maxPoints: bReqInt(input, "maxPoints"),
                sleepIntervals: bDecodeIntervals(input, "sleepIntervals") ?? []
            )
            check(got, c, "downsampleStress")
        }
    }

    func test_resolveDailyStress_golden() throws {
        let j = try fixture()
        let list = bCases(j["resolveDailyStress"])
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let input = bDict(c["input"])
            let spans = (input["workouts"] as? [[String: Any]] ?? []).map { w in
                StressWorkoutSpan(startTime: bReqDouble(w, "startTime"), endTime: bReqDouble(w, "endTime"))
            }
            let hourly = bDecodeHourlySteps(input, "hourlySteps")
            let got = resolveDailyStress(input: ResolveDailyStressInput(
                preference: bOptStr(input, "preference").flatMap { StressSource(rawValue: $0) },
                deviceSamples: bDecodeStressSamples(input, "deviceSamples"),
                sleepIntervals: bDecodeIntervals(input, "sleepIntervals"),
                sleepEnvelopes: bDecodeIntervals(input, "sleepEnvelopes"),
                hrSamples: bDecodeHrSamples(input),
                baselineRhrBpm: bOptDouble(input, "baselineRhrBpm"),
                age: bReqDouble(input, "age"),
                customMaxHr: bOptDouble(input, "customMaxHr"),
                workouts: spans.isEmpty ? nil : spans,
                hourlySteps: hourly.isEmpty ? nil : hourly,
                maxSeriesPoints: bOptInt(input, "maxSeriesPoints")
            ))
            check(got, c, "resolveDailyStress")
        }
    }

    func test_calculateStressHrvCorrelation_golden() throws {
        let j = try fixture()
        let list = bCases(j["calculateStressHrvCorrelation"])
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let input = bDict(c["input"])
            let days = (input["days"] as? [[String: Any]] ?? []).map { d in
                StressHrvDay(
                    date: bReqStr(d, "date"),
                    stressAvg: bOptDouble(d, "stressAvg"),
                    hrvMs: bOptDouble(d, "hrvMs")
                )
            }
            check(calculateStressHrvCorrelation(days) as Any, c, "calculateStressHrvCorrelation")
        }
    }

    // MARK: 7) Fitness

    func test_aggregateVo2MaxEwma_golden() throws {
        let j = try fixture()
        let list = bCases(j["aggregateVo2MaxEwma"])
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let input = bDict(c["input"])
            check(aggregateVo2MaxEwma(bDoubleArray(input, "values")), c, "aggregateVo2MaxEwma")
        }
        XCTAssertEqual(aggregateVo2MaxEwma([]), 0)
        XCTAssertEqual(aggregateVo2MaxEwma([42.5]), 42.5)
    }

    func test_runningOxygenCostCoef_golden() throws {
        let j = try fixture()
        let list = bCases(j["runningOxygenCostCoef"])
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let input = bDict(c["input"])
            check(runningOxygenCostCoef(speedMPerMin: bReqDouble(input, "speedMPerMin")), c, "runningOxygenCostCoef")
        }
        XCTAssertEqual(runningOxygenCostCoef(speedMPerMin: 134), 0.2)
        XCTAssertEqual(runningOxygenCostCoef(speedMPerMin: 90), 0.22, accuracy: 1e-12)
    }

    func test_isHillyForVo2_golden() throws {
        let j = try fixture()
        let list = bCases(j["isHillyForVo2"])
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let input = bDict(c["input"])
            let got = isHillyForVo2(
                distanceM: bOptDouble(input, "distanceM"),
                elevationGainM: bOptDouble(input, "elevationGainM"),
                elevationLossM: bOptDouble(input, "elevationLossM"),
                mode: bReqStr(input, "mode")
            )
            check(got, c, "isHillyForVo2")
        }
    }

    func test_evaluateWorkoutVo2Detailed_golden() throws {
        let j = try fixture()
        for key in ["evaluateWorkoutVo2Detailed", "estimateWorkoutVo2Max"] {
            let list = bCases(j[key])
            XCTAssertGreaterThanOrEqual(list.count, 4)
            for c in list {
                let input = bDict(c["input"])
                let w = bDecodeWorkout(input["w"])
                let ctx = bDecodeWorkoutVo2Context(input["ctx"])
                if key == "evaluateWorkoutVo2Detailed" {
                    check(evaluateWorkoutVo2Detailed(w, ctx: ctx), c, key)
                } else {
                    check(estimateWorkoutVo2Max(w, ctx: ctx) as Any, c, key)
                }
            }
        }
        XCTAssertEqual(CardioFitnessMethod.runningCalibrated.rawValue, "running_calibrated")
        XCTAssertEqual(CardioFitnessMethod.walkingCalibrated.rawValue, "walking_calibrated")
    }

    func test_calculateCardioFitness_golden() throws {
        let j = try fixture()
        let list = bCases(j["calculateCardioFitness"])
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let input = bDict(c["input"])
            let got = calculateCardioFitness(CardioFitnessInput(
                age: bReqDouble(input, "age"),
                sex: bReqStr(input, "sex"),
                customMaxHr: bOptDouble(input, "customMaxHr"),
                weightKg: bOptDouble(input, "weightKg"),
                restingHrBaseline: bOptDouble(input, "restingHrBaseline"),
                workouts: bDecodeWorkoutRows(input, "workouts"),
                applyHeatAdjustment: bOptBool(input, "applyHeatAdjustment")
            ))
            check(got, c, "calculateCardioFitness")
        }
        XCTAssertEqual(CardioFitnessRating.superior.rawValue, "superior")
        XCTAssertEqual(CardioFitnessMethod.insufficient.rawValue, "insufficient")
        let insufficient = calculateCardioFitness(CardioFitnessInput(
            age: 35, sex: "male", restingHrBaseline: nil, workouts: []
        ))
        XCTAssertEqual(insufficient.method, .insufficient)
        XCTAssertNil(insufficient.vo2Max)
    }

    func test_buildCardioFitnessSeries_golden() throws {
        let j = try fixture()
        let list = bCases(j["buildCardioFitnessSeries"])
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let input = bDict(c["input"])
            let rhrMap = bDecodeIntMap(input["rhrByDate"])
            let preferredMethod = bOptStr(input, "preferredMethod").flatMap { CardioFitnessMethod(rawValue: $0) }
            let fixedMaxHr = bOptDouble(input, "fixedMaxHr")
            let maxHrResolver: ((String) -> Double)? = fixedMaxHr != nil ? { _ in fixedMaxHr ?? 0 } : nil
            let got = buildCardioFitnessSeries(CardioFitnessSeriesInput(
                age: bReqDouble(input, "age"),
                sex: bReqStr(input, "sex"),
                customMaxHr: bOptDouble(input, "customMaxHr"),
                weightKg: bOptDouble(input, "weightKg"),
                workouts: bDecodeWorkoutRows(input, "workouts"),
                resolveRhrForDate: { date in rhrMap[date].map { Double($0) } },
                resolveMaxHrForDate: maxHrResolver,
                rangeStart: bReqStr(input, "rangeStart"),
                endDate: bReqStr(input, "endDate"),
                preferredMethod: preferredMethod,
                applyHeatAdjustment: bOptBool(input, "applyHeatAdjustment")
            ))
            check(got, c, "buildCardioFitnessSeries")
        }
    }

    // MARK: 8) QueryPlanner

    func test_planDailyQueryWindow_golden() throws {
        let j = try fixture()
        let list = bCases(j["planDailyQueryWindow"])
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let input = bDict(c["input"])
            let got = planDailyQueryWindow(
                targetDate: bReqStr(input, "targetDate"),
                timeZone: bReqStr(input, "timeZone"),
                nowSec: bReqInt(input, "nowSec")
            )
            check(got, c, "planDailyQueryWindow")
        }
    }

    func test_planTrendsQueryWindow_golden() throws {
        let j = try fixture()
        let list = bCases(j["planTrendsQueryWindow"])
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let input = bDict(c["input"])
            let got = planTrendsQueryWindow(
                days: bReqDouble(input, "days"),
                endDate: bReqStr(input, "endDate"),
                timeZone: bReqStr(input, "timeZone"),
                nowSec: bReqInt(input, "nowSec")
            )
            check(got, c, "planTrendsQueryWindow")
        }
    }

    func test_queryPlannerAssembly_golden() throws {
        let j = try fixture()
        let dailyList = bCases(j["assembleDailySpo2FromBatch"])
        XCTAssertGreaterThanOrEqual(dailyList.count, 1)
        for c in dailyList {
            let input = bDict(c["input"])
            let winObj = input["overnightWindow"]
            let win: (startTime: Int, endTime: Int)? = (winObj == nil || (winObj is NSNull))
                ? nil
                : (startTime: bReqInt(winObj, "startTime"), endTime: bReqInt(winObj, "endTime"))
            let got = assembleDailySpo2FromBatch(
                batchedSpo2: bDecodeSpo2Samples(input),
                overnightWindow: win,
                baselineDates: (input["baselineDates"] as? [String]) ?? [],
                primaryEpisodeByDate: bDecodeSleepRowMap(input["primaryEpisodeByDate"]),
                rawTodayWorkouts: bDecodeWorkoutRows(input, "rawTodayWorkouts")
            )
            check(got, c, "assembleDailySpo2FromBatch")
        }
        let trendsList = bCases(j["assembleTrendsSpo2FromBatch"])
        XCTAssertGreaterThanOrEqual(trendsList.count, 1)
        for c in trendsList {
            let input = bDict(c["input"])
            let got = assembleTrendsSpo2FromBatch(
                batchedSpo2: bDecodeSpo2Samples(input),
                evalDates: (input["evalDates"] as? [String]) ?? [],
                primaryEpisodeByDate: bDecodeSleepRowMap(input["primaryEpisodeByDate"]),
                rawRangeWorkouts: bDecodeWorkoutRows(input, "rawRangeWorkouts")
            )
            check(got, c, "assembleTrendsSpo2FromBatch")
        }
        let mergeList = bCases(j["mergeMissingHrMaps"])
        XCTAssertGreaterThanOrEqual(mergeList.count, 1)
        for c in mergeList {
            let input = bDict(c["input"])
            var hrByDate = bDecodeHrMap(input["hrByDate"])
            let extraMaps: [[String: [HeartRateSample]]] = (input["extraMaps"] as? [[String: Any]] ?? []).map {
                bDecodeHrMap($0)
            }
            mergeMissingHrMaps(&hrByDate, extraMaps)
            check(hrByDate, c, "mergeMissingHrMaps")
        }
    }

    // MARK: 9) DashboardHelpers

    func test_dashboardHelpers_golden() throws {
        let j = try fixture()
        let helpers = bDict(j["dashboardHelpers"])
        let expectedKeys = [
            "isPartialDayForHr", "getPrimaryOvernightEpisode", "buildPrimaryOvernightMap",
            "getEpisodeWindow", "mergeEpisodeStages", "extractHrvFromPrimaryEpisode",
            "getOvernightEpisodeAvgHr", "groupSleepRowsByDate", "extractSleepIntervalsForDate",
            "extractSleepEnvelopeIntervalsForDate", "sliceSpO2ByTimestampRange", "meanValidRhr",
            "findMissingRhrDateSpans", "averageSpo2", "medianRecoverySpo2", "resolveRestingHr",
            "downsampleHr", "resolveActiveCalories", "summarizeWorkoutSpO2",
            "resolveActiveWeatherLocationKey", "scopeWorkoutsWeatherToProfile",
            "attachWorkoutVo2Estimates", "extractEpisodeTzOffsetMin", "collectDailyTzOffsets",
            "extractOvernightBreathRate", "dedupeWorkoutRows",
        ]
        for key in expectedKeys {
            XCTAssertGreaterThanOrEqual(bCases(helpers[key]).count, 1, "dashboardHelpers.\(key) 至少 1 组")
        }

        for c in bCases(helpers["isPartialDayForHr"]) {
            let i = bDict(c["input"])
            let got = isPartialDayForHr(
                date: bReqStr(i, "date"),
                todayInTz: bReqStr(i, "todayInTz"),
                hrSamples: bDecodeHrSamples(i, "hrSamples"),
                nowHourInTz: bReqInt(i, "nowHourInTz")
            )
            check(got, c, "isPartialDayForHr")
        }
        for c in bCases(helpers["getPrimaryOvernightEpisode"]) {
            let i = bDict(c["input"])
            let got = getPrimaryOvernightEpisode(bDecodeSleepRows(i, "rows"))
            check(got as Any, c, "getPrimaryOvernightEpisode")
        }
        for c in bCases(helpers["buildPrimaryOvernightMap"]) {
            let i = bDict(c["input"])
            let got = buildPrimaryOvernightMap(sleepByDate: bDecodeSleepRowMap(i["sleepByDate"]))
            check(got, c, "buildPrimaryOvernightMap")
        }
        for c in bCases(helpers["getEpisodeWindow"]) {
            let i = bDict(c["input"])
            check(getEpisodeWindow(bDecodeSleepRows(i, "rows")), c, "getEpisodeWindow")
        }
        for c in bCases(helpers["mergeEpisodeStages"]) {
            let i = bDict(c["input"])
            check(mergeEpisodeStages(bDecodeSleepRows(i, "rows")), c, "mergeEpisodeStages")
        }
        for c in bCases(helpers["extractHrvFromPrimaryEpisode"]) {
            let i = bDict(c["input"])
            let raw = i["primaryEp"]
            let ep: [StoredSleepRow]? = (raw == nil || (raw is NSNull)) ? nil : bDecodeSleepRows(i, "primaryEp")
            check(extractHrvFromPrimaryEpisode(ep), c, "extractHrvFromPrimaryEpisode")
        }
        for c in bCases(helpers["getOvernightEpisodeAvgHr"]) {
            let i = bDict(c["input"])
            check(getOvernightEpisodeAvgHr(bDecodeSleepRows(i, "rows")) as Any, c, "getOvernightEpisodeAvgHr")
        }
        for c in bCases(helpers["extractOvernightBreathRate"]) {
            let i = bDict(c["input"])
            let raw = i["primaryEp"]
            let ep: [StoredSleepRow]? = (raw == nil || (raw is NSNull)) ? nil : bDecodeSleepRows(i, "primaryEp")
            check(extractOvernightBreathRate(ep) as Any, c, "extractOvernightBreathRate")
        }
        for c in bCases(helpers["groupSleepRowsByDate"]) {
            let i = bDict(c["input"])
            check(groupSleepRowsByDate(bDecodeSleepRows(i, "sleepRows")), c, "groupSleepRowsByDate")
        }
        for c in bCases(helpers["extractSleepIntervalsForDate"]) {
            let i = bDict(c["input"])
            check(extractSleepIntervalsForDate(date: bReqStr(i, "date"), sleepByDate: bDecodeSleepRowMap(i["sleepByDate"])), c, "extractSleepIntervalsForDate")
        }
        for c in bCases(helpers["extractSleepEnvelopeIntervalsForDate"]) {
            let i = bDict(c["input"])
            check(extractSleepEnvelopeIntervalsForDate(date: bReqStr(i, "date"), sleepByDate: bDecodeSleepRowMap(i["sleepByDate"])), c, "extractSleepEnvelopeIntervalsForDate")
        }
        for c in bCases(helpers["extractEpisodeTzOffsetMin"]) {
            let i = bDict(c["input"])
            check(extractEpisodeTzOffsetMin(bDecodeSleepRows(i, "rows")) as Any, c, "extractEpisodeTzOffsetMin")
        }
        for c in bCases(helpers["sliceSpO2ByTimestampRange"]) {
            let i = bDict(c["input"])
            check(sliceSpO2ByTimestampRange(bDecodeSpo2Samples(i, "samples"), startTs: bReqInt(i, "startTs"), endTs: bReqInt(i, "endTs")), c, "sliceSpO2ByTimestampRange")
        }
        for c in bCases(helpers["meanValidRhr"]) {
            let i = bDict(c["input"])
            check(meanValidRhr(bDoubleArray(i, "vals")) as Any, c, "meanValidRhr")
        }
        for c in bCases(helpers["averageSpo2"]) {
            let i = bDict(c["input"])
            check(averageSpo2(bIntArray(i, "vals")) as Any, c, "averageSpo2")
        }
        for c in bCases(helpers["medianRecoverySpo2"]) {
            let i = bDict(c["input"])
            check(medianRecoverySpo2(bIntArray(i, "vals")) as Any, c, "medianRecoverySpo2")
        }
        for c in bCases(helpers["downsampleHr"]) {
            let i = bDict(c["input"])
            check(downsampleHr(bDecodeHrSamples(i, "samples"), maxPoints: bReqInt(i, "maxPoints")), c, "downsampleHr")
        }
        for c in bCases(helpers["resolveRestingHr"]) {
            let i = bDict(c["input"])
            let got = resolveRestingHr(
                date: bReqStr(i, "date"),
                explicitRhrMap: bDecodeIntMap(i["explicitRhrMap"]),
                sessions: bDecodeSleepRows(i, "sessions"),
                hrSamples: bDecodeHrSamples(i, "hrSamples")
            )
            check(got as Any, c, "resolveRestingHr")
        }
        for c in bCases(helpers["findMissingRhrDateSpans"]) {
            let i = bDict(c["input"])
            let spans = findMissingRhrDateSpans(
                baselineDates: (i["baselineDates"] as? [String]) ?? [],
                hrFetchStart: bReqStr(i, "hrFetchStart"),
                rhrMap: bDecodeIntMap(i["rhrMap"]),
                sleepByDate: bDecodeSleepRowMap(i["sleepByDate"])
            )
            let encoded: [[String]] = spans.map { [$0.start, $0.end] }
            check(encoded, c, "findMissingRhrDateSpans")
        }
        for c in bCases(helpers["resolveActiveCalories"]) {
            let i = bDict(c["input"])
            let got = resolveActiveCalories(
                hr: bDecodeHrSamples(i, "hr"),
                profile: bDecodeProfile(i["profile"]),
                restingHr: bOptDouble(i, "restingHr"),
                deviceKcal: bReqDouble(i, "deviceKcal"),
                calibratedVo2Max: bOptDouble(i, "calibratedVo2Max"),
                sleepIntervals: bDecodeIntervals(i, "sleepIntervals"),
                dailySteps: bOptDouble(i, "dailySteps"),
                dayWorkouts: bDecodeWorkoutRows(i, "dayWorkouts")
            )
            check(got, c, "resolveActiveCalories")
        }
        for c in bCases(helpers["summarizeWorkoutSpO2"]) {
            let i = bDict(c["input"])
            let got = summarizeWorkoutSpO2(
                w: bDecodeWorkoutRow(i["w"]),
                windowVals: bIntArray(i, "windowVals")
            )
            check(got, c, "summarizeWorkoutSpO2")
        }
        for c in bCases(helpers["resolveActiveWeatherLocationKey"]) {
            let i = bDict(c["input"])
            check(resolveActiveWeatherLocationKey(bDecodeProfile(i["profile"])) as Any, c, "resolveActiveWeatherLocationKey")
        }
        for c in bCases(helpers["scopeWorkoutsWeatherToProfile"]) {
            let i = bDict(c["input"])
            let got = scopeWorkoutsWeatherToProfile(bDecodeWorkoutRows(i, "workouts"), profile: bDecodeProfile(i["profile"]))
            check(got, c, "scopeWorkoutsWeatherToProfile")
        }
        for c in bCases(helpers["attachWorkoutVo2Estimates"]) {
            let i = bDict(c["input"])
            let hasRhr = bReqBool(i, "hasRhr")
            let maxHr = bOptDouble(i, "maxHr")
            let maxHrResolver: ((String) -> Double)? = bOptBool(i, "hasMaxHr") == true ? { _ in maxHr ?? 0 } : nil
            let got = attachWorkoutVo2Estimates(
                bDecodeWorkoutSummaries(i, "workouts"),
                profile: bDecodeProfile(i["profile"]),
                resolveRhrForDate: { _ in hasRhr ? 55.0 : nil },
                resolveMaxHrForDate: maxHrResolver
            )
            check(got, c, "attachWorkoutVo2Estimates")
        }
        for c in bCases(helpers["collectDailyTzOffsets"]) {
            let i = bDict(c["input"])
            let primaryMap = bDecodeSleepRowMap(i["primaryEpisodeByDate"])
            let got = collectDailyTzOffsets(
                dates: (i["dates"] as? [String]) ?? [],
                sleepByDate: bDecodeSleepRowMap(i["sleepByDate"]),
                primaryEpisodeByDate: primaryMap,
                workouts: bDecodeWorkoutRows(i, "workouts")
            )
            check(got, c, "collectDailyTzOffsets")
        }
        for c in bCases(helpers["dedupeWorkoutRows"]) {
            let i = bDict(c["input"])
            check(dedupeWorkoutRows(bDecodeWorkoutRows(i, "rows")), c, "dedupeWorkoutRows")
        }
        XCTAssertEqual(CaloriesSource.heartRate.rawValue, "heart_rate")
    }

    // MARK: 10) End-to-end: computeDailyOverview / computeTrends

    private func decodeDailySnapshot(_ obj: Any?) -> DailySnapshot {
        let i = bDict(obj)
        return DailySnapshot(
            effectiveDate: bReqStr(i, "effectiveDate"),
            timeZone: bReqStr(i, "timeZone"),
            todayInTz: bReqStr(i, "todayInTz"),
            nowHourInTz: bReqInt(i, "nowHourInTz"),
            profile: bDecodeProfile(i["profile"]),
            sleepRows: bDecodeSleepRows(i, "sleepRows"),
            sleepByDate: bDecodeSleepRowMap(i["sleepByDate"]),
            primaryEpisodeByDate: bDecodeSleepRowMap(i["primaryEpisodeByDate"]),
            rhrMap: bDecodeIntMap(i["rhrMap"]),
            hrByDate: bDecodeHrMap(i["hrByDate"]),
            spo2Map: bDecodeIntArrayMap(i["spo2Map"]),
            overnightSpo2Vals: bIntArray(i, "overnightSpo2Vals"),
            baselineOvernightSpo2ByDate: (i["baselineOvernightSpo2ByDate"] == nil || (i["baselineOvernightSpo2ByDate"] is NSNull))
                ? nil
                : bDecodeIntArrayMap(i["baselineOvernightSpo2ByDate"]),
            todayStressSamples: bDecodeStressSamples(i, "todayStressSamples"),
            stepsMap: bDecodeIntMap(i["stepsMap"]),
            todayHourlySteps: bDecodeHourlySteps(i, "todayHourlySteps"),
            caloriesMap: bDecodeIntMap(i["caloriesMap"]),
            allRecentWorkouts: bDecodeWorkoutRows(i, "allRecentWorkouts"),
            todayWorkouts: bDecodeWorkoutSummaries(i, "todayWorkouts")
        )
    }

    private func decodeTrendsSnapshot(_ obj: Any?) -> TrendsSnapshot {
        let i = bDict(obj)
        return TrendsSnapshot(
            clampedDays: bReqInt(i, "clampedDays"),
            endDate: bReqStr(i, "endDate"),
            todayInTz: bReqStr(i, "todayInTz"),
            nowHourInTz: bReqInt(i, "nowHourInTz"),
            evalDates: (i["evalDates"] as? [String]) ?? [],
            profile: bDecodeProfile(i["profile"]),
            sleepByDate: bDecodeSleepRowMap(i["sleepByDate"]),
            primaryEpisodeByDate: bDecodeSleepRowMap(i["primaryEpisodeByDate"]),
            rhrMap: bDecodeIntMap(i["rhrMap"]),
            hrByDate: bDecodeHrMap(i["hrByDate"]),
            spo2Map: bDecodeIntArrayMap(i["spo2Map"]),
            overnightSpo2ByDate: bDecodeIntArrayMap(i["overnightSpo2ByDate"]),
            stressByDate: bDecodeStressMap(i["stressByDate"]),
            stepsMap: bDecodeIntMap(i["stepsMap"]),
            hourlyStepsByDate: bDecodeHourlyStepsMap(i),
            caloriesMap: bDecodeIntMap(i["caloriesMap"]),
            allWorkouts: bDecodeWorkoutRows(i, "allWorkouts"),
            rangeWorkouts: bDecodeWorkoutSummaries(i, "rangeWorkouts")
        )
    }

    func test_computeDailyOverview_golden() throws {
        let j = try fixture()
        let list = bCases(j["computeDailyOverview"])
        XCTAssertGreaterThanOrEqual(list.count, 2)
        for c in list {
            let snapshot = decodeDailySnapshot(c["input"])
            check(computeDailyOverview(snapshot: snapshot), c, "computeDailyOverview")
        }
    }

    func test_computeTrends_golden() throws {
        let j = try fixture()
        let list = bCases(j["computeTrends"])
        XCTAssertGreaterThanOrEqual(list.count, 2)
        for c in list {
            let snapshot = decodeTrendsSnapshot(c["input"])
            check(computeTrends(snapshot: snapshot), c, "computeTrends")
        }
    }

    // MARK: 11) End-to-end: buildDailyOverview / buildTrends（假 PulseDataReader，固定 nowSec）

    private final class FakeReader: PulseDataReader {
        let profile: UserProfileSettings
        let sleepRows: [StoredSleepRow]
        let rhrMap: [String: Int]
        let hrByDate: [String: [HeartRateSample]]
        let spo2Map: [String: [Int]]
        let stressByDate: [String: [StressSample]]
        let stepsMap: [String: Int]
        let hourlyStepsByDate: [String: [HourlyStep]]
        let caloriesMap: [String: Int]
        let workouts: [StoredWorkoutRow]
        let batchedSpo2: [SpO2Sample]

        init(_ data: [String: Any]) {
            self.profile = bDecodeProfile(data["profile"])
            self.sleepRows = (data["sleepRows"] as? [[String: Any]] ?? []).map { bDecodeSleepRow($0) }
            self.rhrMap = bDecodeIntMap(data["rhrMap"])
            self.hrByDate = bDecodeHrMap(data["hrByDate"])
            self.spo2Map = bDecodeIntArrayMap(data["spo2Map"])
            self.stressByDate = bDecodeStressMap(data["stressByDate"])
            self.stepsMap = bDecodeIntMap(data["stepsMap"])
            self.hourlyStepsByDate = bDecodeHourlyStepsMap(data) ?? [:]
            self.caloriesMap = bDecodeIntMap(data["caloriesMap"])
            self.workouts = (data["workouts"] as? [[String: Any]] ?? []).map { bDecodeWorkoutRow($0) }
            self.batchedSpo2 = bDecodeSpo2Samples(data)
        }

        private func sliceInt(_ map: [String: Int], _ s: String, _ e: String) -> [String: Int] {
            map.filter { $0.key >= s && $0.key <= e }
        }
        private func sliceKeys<T>(_ map: [String: T], _ s: String, _ e: String) -> [String: T] {
            map.filter { $0.key >= s && $0.key <= e }
        }

        func getUserProfile() -> UserProfileSettings { profile }
        func getSleepSessionsByDateRange(_ startDate: String, _ endDate: String) -> [StoredSleepRow] {
            sleepRows.filter { $0.date >= startDate && $0.date <= endDate }
        }
        func getRestingHrRange(_ startDate: String, _ endDate: String) -> [String: Int] {
            sliceInt(rhrMap, startDate, endDate)
        }
        func getHeartRateByDateRange(_ startDate: String, _ endDate: String) -> [String: [HeartRateSample]] {
            sliceKeys(hrByDate, startDate, endDate)
        }
        func getSpO2ByDateRange(_ startDate: String, _ endDate: String) -> [String: [Int]] {
            sliceKeys(spo2Map, startDate, endDate)
        }
        func getSpO2SamplesWithTimestampsByDateRange(_ startDate: String, _ endDate: String) -> [SpO2Sample] {
            batchedSpo2.filter { s in
                let d = TimeUtil.formatDateInTz(s.timestamp, timeZone: "Asia/Shanghai")
                return d >= startDate && d <= endDate
            }
        }
        func getStressByDateRange(_ startDate: String, _ endDate: String) -> [String: [StressSample]] {
            sliceKeys(stressByDate, startDate, endDate)
        }
        func getStepsByDateRange(_ startDate: String, _ endDate: String) -> [String: Int] {
            sliceInt(stepsMap, startDate, endDate)
        }
        func getHourlyStepsByDateRange(_ startDate: String, _ endDate: String) -> [String: [HourlyStep]] {
            sliceKeys(hourlyStepsByDate, startDate, endDate)
        }
        func getCaloriesByDateRange(_ startDate: String, _ endDate: String) -> [String: Int] {
            sliceInt(caloriesMap, startDate, endDate)
        }
        func getWorkoutsByDateRange(_ startDate: String, _ endDate: String) -> [StoredWorkoutRow] {
            workouts.filter { $0.date >= startDate && $0.date <= endDate }
        }
    }

    func test_buildDailyOverview_golden() throws {
        let j = try fixture()
        let list = bCases(j["buildDailyOverview"])
        XCTAssertGreaterThanOrEqual(list.count, 1)
        for c in list {
            let input = bDict(c["input"])
            let reader = FakeReader(bDict(input["data"]))
            let got = buildDailyOverview(
                db: reader,
                targetDate: bReqStr(input, "targetDate"),
                timeZone: bReqStr(input, "timeZone"),
                nowSec: bReqInt(input, "nowSec")
            )
            check(got, c, "buildDailyOverview")
        }
    }

    func test_buildTrends_golden() throws {
        let j = try fixture()
        let list = bCases(j["buildTrends"])
        XCTAssertGreaterThanOrEqual(list.count, 1)
        for c in list {
            let input = bDict(c["input"])
            let reader = FakeReader(bDict(input["data"]))
            let got = buildTrends(
                db: reader,
                days: bReqDouble(input, "days"),
                endDate: bReqStr(input, "endDate"),
                timeZone: bReqStr(input, "timeZone"),
                nowSec: bReqInt(input, "nowSec")
            )
            check(got, c, "buildTrends")
        }
    }

    // MARK: 12) fixture 结构与枚举 rawValue

    func test_fixture_case_counts() throws {
        let j = try fixture()
        let arrayKeys = [
            "calculateSleepNeed", "evaluateBreathStatus", "calculateSleepRegularity",
            "calculateOvernightHrDip", "calculateSleepAnalysis", "clipOverlappingDurationMin",
            "classifyStressLevel", "deriveAutonomicStressSamples", "calculateDailyStress",
            "downsampleStress", "resolveDailyStress", "calculateStressHrvCorrelation",
            "aggregateVo2MaxEwma", "runningOxygenCostCoef", "isHillyForVo2",
            "evaluateWorkoutVo2Detailed", "estimateWorkoutVo2Max", "calculateCardioFitness",
            "buildCardioFitnessSeries", "planDailyQueryWindow", "planTrendsQueryWindow",
            "assembleDailySpo2FromBatch", "assembleTrendsSpo2FromBatch", "mergeMissingHrMaps",
            "computeDailyOverview", "computeTrends", "buildDailyOverview", "buildTrends",
        ]
        var total = 0
        for key in arrayKeys {
            let count = bCases(j[key]).count
            XCTAssertGreaterThanOrEqual(count, 1, "\(key) 至少 1 组向量")
            total += count
        }
        let helpers = bDict(j["dashboardHelpers"])
        var helperTotal = 0
        for (_, v) in helpers {
            let list = bCases(v)
            XCTAssertGreaterThanOrEqual(list.count, 1, "dashboardHelpers 子键至少 1 组")
            helperTotal += list.count
        }
        XCTAssertGreaterThanOrEqual(helperTotal, 60, "dashboardHelpers 子用例总数")
        XCTAssertGreaterThanOrEqual(total, 150, "顶层用例总数")
        XCTAssertEqual(BreathStatus.low.rawValue, "low")
        XCTAssertEqual(SleepRegularityStatus.moderate.rawValue, "moderate")
        XCTAssertEqual(StressBalanceStatus.strained.rawValue, "strained")
        XCTAssertEqual(StressSource.autonomic.rawValue, "autonomic")
        XCTAssertEqual(CaloriesSource.device.rawValue, "device")
        XCTAssertEqual(CaloriesSource.none.rawValue, "none")
        XCTAssertEqual(CardioFitnessRating.poor.rawValue, "poor")
        XCTAssertEqual(CaloriesSource.heartRate.rawValue, "heart_rate")
    }
}
