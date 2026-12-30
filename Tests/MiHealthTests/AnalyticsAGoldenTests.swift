import CoreFoundation
import Foundation
import XCTest
@testable import MiHealth

/// 任务 11：统计内核 A —— Recovery / HealthMonitor / Strain / Energy / TrainingLoad /
/// Travel / Comparison 黄金向量测试。
/// 向量由 `scripts/golden/gen-analytics-a.ts` 直接调用参考 miband-pulse 的 core 包产出，
/// 存入 `scripts/golden/fixtures/analytics-a.json`。

// MARK: - JSON 互转辅助（字符串 rawValue 枚举 / Optional 展开）

/// 将 String raw 枚举统一转成 rawValue 字符串。
protocol StringRawValueEnum {
    var rawValue: String { get }
}

extension HrvTrendStatus: StringRawValueEnum {}
extension HealthSignalKey: StringRawValueEnum {}
extension HealthSignalSeverity: StringRawValueEnum {}
extension HealthMonitorStatus: StringRawValueEnum {}
extension HealthMonitorReasonCode: StringRawValueEnum {}
extension TrainingLoadStatus: StringRawValueEnum {}
extension TargetAdviceCode: StringRawValueEnum {}
extension TargetProgressStatus: StringRawValueEnum {}
extension TargetLoadAdjustment: StringRawValueEnum {}
extension TravelDirection: StringRawValueEnum {}
extension ComparisonMetricKey: StringRawValueEnum {}
extension ComparisonSentiment: StringRawValueEnum {}

protocol AnyOptionalValue {
    var analysisWrapped: Any? { get }
}

extension Optional: AnyOptionalValue {
    var analysisWrapped: Any? {
        switch self {
        case .none: return nil
        case .some(let v): return v
        }
    }
}

/// 把 Swift 值（含 nil 可选、String raw 枚举、嵌套 struct）转成与 JSONSerialization 同形的
/// `Any` 树：nil 可选 → NSNull（保持键存在），枚举 → rawValue。
func analyticsEncodeJSON(_ value: Any) -> Any {
    if value is NSNull { return NSNull() }
    if let opt = value as? any AnyOptionalValue {
        if let inner = opt.analysisWrapped { return analyticsEncodeJSON(inner) }
        return NSNull()
    }
    if type(of: value) == Bool.self, let b = value as? Bool { return NSNumber(value: b) }
    if type(of: value) == Int.self, let i = value as? Int { return NSNumber(value: i) }
    if type(of: value) == Double.self, let d = value as? Double { return NSNumber(value: d) }
    if let s = value as? String { return s }
    if let e = value as? any StringRawValueEnum { return e.rawValue }
    if let arr = value as? [Any] { return arr.map { analyticsEncodeJSON($0) } }
    // Dictionary 无字段名；本测试编码的对象均为 struct/枚举/基本类型。
    let mirror = Mirror(reflecting: value)
    if mirror.displayStyle == .struct || mirror.displayStyle == .class {
        var out: [String: Any] = [:]
        for child in mirror.children {
            if let label = child.label {
                out[label] = analyticsEncodeJSON(child.value)
            }
        }
        return out
    }
    return NSNull()
}

private func jsonBool(_ v: Any) -> Bool? {
    if let n = v as? NSNumber {
        if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue }
        return nil
    }
    if type(of: v) == Bool.self, let b = v as? Bool { return b }
    return nil
}

private func jsonNumber(_ v: Any) -> Double? {
    if let n = v as? NSNumber {
        if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
        return n.doubleValue
    }
    if type(of: v) == Bool.self { return nil }
    if let d = v as? Double { return d }
    if let i = v as? Int { return Double(i) }
    return nil
}

/// 递归比较：null 仅匹配 null（缺失键与 null 区分）、bool 全等、数字容差 1e-9（NaN 匹配 NaN）、
/// 字符串全等、数组长度与元素、字典键集合完全一致（缺键失败）。
func assertAnalyticsJSONEqual(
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

    let aBool = jsonBool(actual)
    let eBool = jsonBool(expected)
    if aBool != nil || eBool != nil {
        if let a = aBool, let e = eBool {
            XCTAssertEqual(a, e, label, file: file, line: line)
        } else {
            XCTFail("\(label): bool mismatch actual=\(actual) expected=\(expected)", file: file, line: line)
        }
        return
    }

    let aNum = jsonNumber(actual)
    let eNum = jsonNumber(expected)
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
            assertAnalyticsJSONEqual(a[i], e[i], "\(label)[\(i)]", file: file, line: line)
        }
        return
    }

    if let a = actual as? [String: Any], let e = expected as? [String: Any] {
        let aKeys = Set(a.keys)
        let eKeys = Set(e.keys)
        if aKeys != eKeys {
            let missing = eKeys.subtracting(aKeys).sorted()
            let extra = aKeys.subtracting(eKeys).sorted()
            XCTFail("\(label): key mismatch missing=\(missing) extra=\(extra)", file: file, line: line)
            return
        }
        for k in eKeys.sorted() {
            guard let aVal = a[k], let eVal = e[k] else { continue }
            assertAnalyticsJSONEqual(aVal, eVal, "\(label).\(k)", file: file, line: line)
        }
        return
    }

    XCTFail("\(label): type mismatch actual=\(actual) expected=\(expected)", file: file, line: line)
}

// MARK: - 输入解码辅助

private func dict(_ obj: Any?, file: StaticString = #filePath, line: UInt = #line) -> [String: Any] {
    guard let d = obj as? [String: Any] else {
        XCTFail("expected dict, got \(String(describing: obj))", file: file, line: line)
        return [:]
    }
    return d
}

private func cases(_ obj: Any?, file: StaticString = #filePath, line: UInt = #line) -> [[String: Any]] {
    guard let arr = obj as? [[String: Any]] else {
        XCTFail("expected case array, got \(String(describing: obj))", file: file, line: line)
        return []
    }
    return arr
}

private func reqStr(_ obj: Any?, _ key: String, file: StaticString = #filePath, line: UInt = #line) -> String {
    guard let v = dict(obj, file: file, line: line)[key] as? String else {
        XCTFail("missing string \(key)", file: file, line: line)
        return ""
    }
    return v
}

private func optStr(_ obj: Any?, _ key: String) -> String? {
    guard let v = dict(obj)[key], !(v is NSNull) else { return nil }
    return v as? String
}

private func reqInt(_ obj: Any?, _ key: String, file: StaticString = #filePath, line: UInt = #line) -> Int {
    guard let v = dict(obj, file: file, line: line)[key] as? NSNumber else {
        XCTFail("missing int \(key)", file: file, line: line)
        return 0
    }
    return v.intValue
}

private func optInt(_ obj: Any?, _ key: String) -> Int? {
    guard let v = dict(obj)[key], !(v is NSNull) else { return nil }
    if let s = v as? String {
        switch s {
        case "NaN": return 0
        case "Infinity": return Int.max
        case "-Infinity": return Int.min
        default: return nil
        }
    }
    guard let n = v as? NSNumber else { return nil }
    return n.intValue
}

private func reqBool(_ obj: Any?, _ key: String, file: StaticString = #filePath, line: UInt = #line) -> Bool {
    guard let v = dict(obj, file: file, line: line)[key] as? Bool else {
        XCTFail("missing bool \(key)", file: file, line: line)
        return false
    }
    return v
}

private func optBool(_ obj: Any?, _ key: String) -> Bool? {
    guard let v = dict(obj)[key], !(v is NSNull) else { return nil }
    return v as? Bool
}

/// 把 JSON 中的数值或 "NaN"/"Infinity"/"-Infinity" 字符串还原为 Double。
private func doubleValue(_ v: Any?) -> Double? {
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

private func reqDouble(_ obj: Any?, _ key: String, file: StaticString = #filePath, line: UInt = #line) -> Double {
    guard let v = doubleValue(dict(obj, file: file, line: line)[key]) else {
        XCTFail("missing double \(key)", file: file, line: line)
        return .nan
    }
    return v
}

private func optDouble(_ obj: Any?, _ key: String) -> Double? {
    doubleValue(dict(obj)[key])
}

private func doubleArray(_ obj: Any?, _ key: String, file: StaticString = #filePath, line: UInt = #line) -> [Double] {
    guard let arr = dict(obj, file: file, line: line)[key] as? [Any] else {
        XCTFail("missing double array \(key)", file: file, line: line)
        return []
    }
    return arr.map { doubleValue($0) ?? .nan }
}

private func optDoubleArray(_ obj: Any?, _ key: String) -> [Double]? {
    guard let arr = dict(obj)[key], !(arr is NSNull), let list = arr as? [Any] else { return nil }
    return list.map { doubleValue($0) ?? .nan }
}

/// JSON 中的心率样本（Int 字段）。参考里 `timestamp: NaN` / `bpm: NaN` 的非法样本在 Swift
/// 的 Int 模型中用越界哨兵承载（timestamp → -1，bpm → 0），同样会被范围守卫过滤。
private func decodeHeartRateSamples(_ obj: Any?, _ key: String) -> [HeartRateSample] {
    guard let arr = dict(obj)[key] as? [[String: Any]] else { return [] }
    return arr.map { s in
        let ts: Int
        if let n = s["timestamp"] as? NSNumber {
            ts = n.intValue
        } else if (s["timestamp"] as? String) == "NaN" {
            ts = -1
        } else {
            ts = -1
        }
        let bpm: Int
        if let n = s["bpm"] as? NSNumber {
            bpm = n.intValue
        } else {
            bpm = 0
        }
        return HeartRateSample(
            timestamp: ts,
            bpm: bpm,
            source: optStr(s, "source"),
            tzOffsetMin: optInt(s, "tzOffsetMin")
        )
    }
}

private func decodeStrainOptions(_ obj: Any?) -> StrainOptions {
    StrainOptions(
        age: reqDouble(obj, "age"),
        sex: reqStr(obj, "sex"),
        customMaxHr: optDouble(obj, "customMaxHr"),
        restingHr: optDouble(obj, "restingHr")
    )
}

private func decodeEnergyProfile(_ obj: Any?) -> EnergyProfile {
    EnergyProfile(
        age: reqDouble(obj, "age"),
        sex: reqStr(obj, "sex"),
        heightCm: optDouble(obj, "heightCm"),
        weightKg: optDouble(obj, "weightKg"),
        customMaxHr: optDouble(obj, "customMaxHr")
    )
}

private func decodeMaxHrWorkout(_ obj: Any?) -> MaxHrWorkout {
    let d = dict(obj)
    var zones: PartialHrZonesSec? = nil
    if let z = d["zonesSec"], !(z is NSNull), let zd = z as? [String: Any] {
        zones = PartialHrZonesSec(
            warmup: optDouble(zd, "warmup"),
            fatBurn: optDouble(zd, "fatBurn"),
            aerobic: optDouble(zd, "aerobic"),
            anaerobic: optDouble(zd, "anaerobic"),
            extreme: optDouble(zd, "extreme")
        )
    }
    return MaxHrWorkout(
        date: optStr(d, "date"),
        durationSec: reqDouble(d, "durationSec"),
        maxHr: optDouble(d, "maxHr"),
        zonesSec: zones
    )
}

private func decodeIntervals(_ obj: Any?, _ key: String) -> [SleepInterval]? {
    guard let raw = dict(obj)[key], !(raw is NSNull), let arr = raw as? [[String: Any]] else { return nil }
    return arr.map { iv in
        SleepInterval(startTime: reqDouble(iv, "startTime"), endTime: reqDouble(iv, "endTime"))
    }
}

private func decodeDailyLoadEntry(_ obj: Any?) -> DailyLoadEntry {
    DailyLoadEntry(
        date: reqStr(obj, "date"),
        rawTrimp: reqDouble(obj, "rawTrimp"),
        strainPct: reqDouble(obj, "strainPct"),
        aerobicMin: reqDouble(obj, "aerobicMin"),
        hasHrData: reqBool(obj, "hasHrData"),
        isPartialDay: optBool(obj, "isPartialDay")
    )
}

private func decodeTrainingLoadSummary(_ obj: Any?) -> TrainingLoadSummary {
    let statusRaw = reqStr(obj, "status")
    return TrainingLoadSummary(
        acuteTrimp7d: reqDouble(obj, "acuteTrimp7d"),
        chronicTrimp28d: reqDouble(obj, "chronicTrimp28d"),
        acwr: optDouble(obj, "acwr"),
        status: TrainingLoadStatus(rawValue: statusRaw) ?? .calibrating,
        activeSpanDays: reqInt(obj, "activeSpanDays"),
        wornDays: reqInt(obj, "wornDays"),
        calibrating: reqBool(obj, "calibrating"),
        weeklyTrimpTotal: reqDouble(obj, "weeklyTrimpTotal"),
        weeklyAerobicMin: reqDouble(obj, "weeklyAerobicMin"),
        weeklyAerobicGoalMin: reqDouble(obj, "weeklyAerobicGoalMin")
    )
}

private func decodeDailyTimezoneEntry(_ obj: Any?) -> DailyTimezoneEntry {
    DailyTimezoneEntry(date: reqStr(obj, "date"), tzOffsetMin: optDouble(obj, "tzOffsetMin"))
}

private func decodeComparisonPoint(_ obj: Any?) -> ComparisonDailyPoint {
    ComparisonDailyPoint(
        date: reqStr(obj, "date"),
        recoveryScore: optDouble(obj, "recoveryScore"),
        hrvMs: optDouble(obj, "hrvMs"),
        restingHrBpm: optDouble(obj, "restingHrBpm"),
        sleepDurationMin: reqDouble(obj, "sleepDurationMin"),
        spo2Avg: optDouble(obj, "spo2Avg"),
        steps: reqDouble(obj, "steps"),
        activeCalories: reqDouble(obj, "activeCalories"),
        strainPct: reqDouble(obj, "strainPct"),
        rawTrimp: optDouble(obj, "rawTrimp"),
        stressAvg: optDouble(obj, "stressAvg")
    )
}

// MARK: - 测试类

final class AnalyticsAGoldenTests: XCTestCase {

    private func fixture() throws -> [String: Any] {
        try Golden.load("analytics-a")
    }

    private func check(_ actual: Any, _ c: [String: Any], _ prefix: String, file: StaticString = #filePath, line: UInt = #line) {
        let name = (c["name"] as? String) ?? "?"
        guard let expected = c["expected"] else {
            XCTFail("missing expected for \(name)", file: file, line: line)
            return
        }
        assertAnalyticsJSONEqual(analyticsEncodeJSON(actual), expected, "\(prefix)/\(name)", file: file, line: line)
    }

    // MARK: 1) computeStats

    func test_computeStats_golden() throws {
        let j = try fixture()
        let list = cases(j["computeStats"])
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let values = doubleArray(c, "values")
            let minStd = reqDouble(c, "minStd")
            let got: BaselineStats? = computeStats(values, minStd: minStd)
            check(got as Any, c, "computeStats")
        }
        // 直接语义断言：空 → nil；≥7 样本 MAD Winsorization 抑制离群值（minStd 0.1 不触发下限）。
        XCTAssertNil(computeStats([], minStd: 2.5))
        let clean = computeStats([50, 51, 52, 51, 50, 52, 52], minStd: 0.1)
        let outlier = computeStats([50, 51, 52, 51, 50, 52, 120], minStd: 0.1)
        // 未 Winsorize 的离群值均值为 60.857；Winsorize 后被拉回 51.6354，std 仅 1.8689（未压制时约 24.7）。
        XCTAssertEqual(outlier?.mean ?? 0, 51.6354, accuracy: 1e-9)
        XCTAssertEqual(outlier?.std ?? 0, 1.8689030971847278, accuracy: 1e-9)
        XCTAssertEqual(outlier?.count, 7)
        XCTAssertGreaterThan(clean?.std ?? 0, 0.8)
    }

    // MARK: 2) calculateRecovery

    func test_calculateRecovery_golden() throws {
        let j = try fixture()
        let list = cases(j["recovery"])
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let input = dict(c["input"])
            let rec = RecoveryInput(
                hrvMs: optDouble(input, "hrvMs"),
                restingHrBpm: optDouble(input, "restingHrBpm"),
                sleepScore: optDouble(input, "sleepScore"),
                spo2Avg: optDouble(input, "spo2Avg"),
                baselineHrvValues: doubleArray(input, "baselineHrvValues"),
                baselineRhrValues: doubleArray(input, "baselineRhrValues"),
                jetLagProtection: optBool(input, "jetLagProtection")
            )
            check(calculateRecovery(rec), c, "recovery")
        }
        // zone 为参考字符串常量。
        let pending = calculateRecovery(RecoveryInput(
            hrvMs: nil, restingHrBpm: nil, sleepScore: nil,
            baselineHrvValues: [], baselineRhrValues: []
        ))
        XCTAssertEqual(pending.zone, "pending")
        XCTAssertNil(pending.score)
        XCTAssertEqual(pending.notes, ["no_hrv", "awaiting_sleep"])
    }

    // MARK: 3) calculateHrvStatus

    func test_calculateHrvStatus_golden() throws {
        let j = try fixture()
        let list = cases(j["hrvStatus"])
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let got = calculateHrvStatus(
                recent7dHrvValues: doubleArray(c, "recent7dHrvValues"),
                baseline60dHrvValues: doubleArray(c, "baseline60dHrvValues")
            )
            check(got, c, "hrvStatus")
        }
        // 枚举 rawValue 与参考一致。
        XCTAssertEqual(HrvTrendStatus.unbalancedLow.rawValue, "unbalanced_low")
        XCTAssertEqual(HrvTrendStatus.unbalancedHigh.rawValue, "unbalanced_high")
    }

    // MARK: 4) calculateHealthMonitor

    func test_calculateHealthMonitor_golden() throws {
        let j = try fixture()
        let list = cases(j["healthMonitor"])
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let input = dict(c["input"])
            let mon = HealthMonitorInput(
                hrvMs: optDouble(input, "hrvMs"),
                restingHrBpm: optDouble(input, "restingHrBpm"),
                overnightSpo2Median: optDouble(input, "overnightSpo2Median"),
                breathRate: optDouble(input, "breathRate"),
                baselineHrvValues: doubleArray(input, "baselineHrvValues"),
                baselineRhrValues: doubleArray(input, "baselineRhrValues"),
                baselineSpo2Values: optDoubleArray(input, "baselineSpo2Values"),
                baselineBreathRateValues: optDoubleArray(input, "baselineBreathRateValues"),
                jetLagProtection: optBool(input, "jetLagProtection")
            )
            check(calculateHealthMonitor(mon), c, "healthMonitor")
        }
        // 枚举 rawValue 与参考完全一致。
        XCTAssertEqual(HealthSignalKey.breathRate.rawValue, "breath_rate")
        XCTAssertEqual(HealthSignalSeverity.noData.rawValue, "no_data")
        XCTAssertEqual(HealthMonitorReasonCode.rhrHrvStrain.rawValue, "rhr_hrv_strain")
        XCTAssertEqual(HealthMonitorReasonCode.lowSpo2.rawValue, "low_spo2")
        XCTAssertEqual(HealthMonitorReasonCode.breathRateElevated.rawValue, "breath_rate_elevated")
        XCTAssertEqual(HealthMonitorStatus.calibrating.rawValue, "calibrating")
        // 空输入 → 校准中且不强制休息。
        let empty = calculateHealthMonitor(HealthMonitorInput(
            hrvMs: nil, restingHrBpm: nil, baselineHrvValues: [], baselineRhrValues: []
        ))
        XCTAssertEqual(empty.status, .calibrating)
        XCTAssertFalse(empty.recommendRest)
        XCTAssertEqual(empty.signals.count, 4)
        XCTAssertEqual(empty.signals.map { $0.key }, [HealthSignalKey.rhr, .hrv, .spo2, .breathRate])
    }

    // MARK: 5) estimateMaxHr / resolveEffectiveMaxHr / resolveEffectiveMaxHrForDate

    func test_estimateMaxHr_golden() throws {
        let j = try fixture()
        let list = cases(j["estimateMaxHr"])
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let age = reqDouble(c, "age")
            let custom = optDouble(c, "customMaxHr")
            check(estimateMaxHr(age: age, customMaxHr: custom), c, "estimateMaxHr")
        }
        XCTAssertEqual(estimateMaxHr(age: 30), 187)
        XCTAssertEqual(OBSERVED_MAX_HR_WINDOW_DAYS, 60)
        XCTAssertEqual(OBSERVED_MAX_HR_MIN_WORKOUT_SEC, 600)
        XCTAssertEqual(OBSERVED_MAX_HR_MIN_HIGH_ZONE_SEC, 60)
        XCTAssertEqual(OBSERVED_MAX_HR_MAX_RISE_BPM, 25)
        XCTAssertEqual(OBSERVED_MAX_HR_CEILING_BPM, 220)
    }

    func test_resolveEffectiveMaxHr_golden() throws {
        let j = try fixture()
        let list = cases(j["resolveEffectiveMaxHr"])
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let workouts = (c["workouts"] as? [[String: Any]] ?? []).map { decodeMaxHrWorkout($0) }
            let got = resolveEffectiveMaxHr(
                age: reqDouble(c, "age"),
                customMaxHr: optDouble(c, "customMaxHr"),
                workouts: workouts
            )
            check(got, c, "resolveEffectiveMaxHr")
        }
    }

    func test_resolveEffectiveMaxHrForDate_golden() throws {
        let j = try fixture()
        let list = cases(j["resolveEffectiveMaxHrForDate"])
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let workouts = (c["workouts"] as? [[String: Any]] ?? []).map { decodeMaxHrWorkout($0) }
            let got = resolveEffectiveMaxHrForDate(
                age: reqDouble(c, "age"),
                customMaxHr: optDouble(c, "customMaxHr"),
                workouts: workouts,
                date: reqStr(c, "date")
            )
            check(got, c, "resolveEffectiveMaxHrForDate")
        }
    }

    // MARK: 6) calculateDailyStrain

    func test_calculateDailyStrain_golden() throws {
        let j = try fixture()
        let list = cases(j["strain"])
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let samples = decodeHeartRateSamples(c, "samples")
            let options = decodeStrainOptions(c["options"])
            check(calculateDailyStrain(samples, options: options), c, "strain")
        }
        // 极简：空样本 → 全零且峰/均值为 nil。
        let empty = calculateDailyStrain([], options: StrainOptions(age: 30, sex: "male"))
        XCTAssertEqual(empty.strainPct, 0)
        XCTAssertEqual(empty.sampleCount, 0)
        XCTAssertNil(empty.peakBpm)
        XCTAssertNil(empty.avgBpm)
    }

    // MARK: 7) Energy（BMR / FRIEND VO2 / Keytel / Flex-HR）

    func test_calculateBmrKcal_golden() throws {
        let j = try fixture()
        let list = cases(j["bmr"])
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let profile = decodeEnergyProfile(c["profile"])
            let got: Double? = calculateBmrKcal(profile)
            check(got as Any, c, "bmr")
        }
    }

    func test_estimateFriendMedianVo2_golden() throws {
        let j = try fixture()
        let list = cases(j["friendVo2"])
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let got = estimateFriendMedianVo2(age: reqDouble(c, "age"), sex: reqStr(c, "sex"))
            check(got, c, "friendVo2")
        }
    }

    func test_keytelKcalPerMin_golden() throws {
        let j = try fixture()
        let list = cases(j["keytel"])
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let got = keytelKcalPerMin(
                hr: reqDouble(c, "hr"),
                weightKg: reqDouble(c, "weightKg"),
                age: reqDouble(c, "age"),
                sex: reqStr(c, "sex"),
                vo2Max: optDouble(c, "vo2Max")
            )
            check(got, c, "keytel")
        }
        // 未校准 VO2 与显式传入 FRIEND 中位数一致（Eq2 连续）。
        let uncal = keytelKcalPerMin(hr: 145, weightKg: 70, age: 35, sex: "male", vo2Max: nil)
        let cal = keytelKcalPerMin(
            hr: 145, weightKg: 70, age: 35, sex: "male",
            vo2Max: estimateFriendMedianVo2(age: 35, sex: "male")
        )
        XCTAssertEqual(uncal, cal, accuracy: 1e-4)
    }

    func test_calculateHrEnergy_golden() throws {
        let j = try fixture()
        let list = cases(j["hrEnergy"])
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let samples = decodeHeartRateSamples(c, "samples")
            let profile = decodeEnergyProfile(c["profile"])
            let sleep = decodeIntervals(c, "sleepIntervals")
            let nonStep = decodeIntervals(c, "nonStepWorkoutIntervals")
            let got = calculateHrEnergy(
                samples,
                profile: profile,
                restingHr: optDouble(c, "restingHr"),
                calibratedVo2Max: optDouble(c, "calibratedVo2Max"),
                sleepIntervals: sleep,
                dailySteps: optDouble(c, "dailySteps"),
                nonStepWorkoutIntervals: nonStep
            )
            check(got as Any, c, "hrEnergy")
        }
        // 缺体重或空样本 → nil。
        XCTAssertNil(calculateHrEnergy([], profile: EnergyProfile(age: 30, sex: "male", heightCm: 175, weightKg: 70), restingHr: 55))
        XCTAssertNil(calculateHrEnergy(
            [HeartRateSample(timestamp: 0, bpm: 120, source: nil, tzOffsetMin: nil)],
            profile: EnergyProfile(age: 30, sex: "male", heightCm: 175, weightKg: nil),
            restingHr: 55
        ))
    }

    // MARK: 8) calculateTrainingLoad

    func test_calculateTrainingLoad_golden() throws {
        let j = try fixture()
        let list = cases(j["trainingLoad"])
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let entries = (c["entries"] as? [[String: Any]] ?? []).map { decodeDailyLoadEntry($0) }
            check(calculateTrainingLoad(entries: entries), c, "trainingLoad")
        }
        XCTAssertEqual(TRAINING_LOAD_EWMA_DAYS, 56)
        XCTAssertEqual(TrainingLoadStatus.overreaching.rawValue, "overreaching")
        XCTAssertEqual(TrainingLoadStatus.undertraining.rawValue, "undertraining")
    }

    // MARK: 9) calculateTargetStrain

    func test_calculateTargetStrain_golden() throws {
        let j = try fixture()
        let list = cases(j["targetStrain"])
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let input = dict(c["input"])
            let load = decodeTrainingLoadSummary(input["trainingLoad"])
            let got = calculateTargetStrain(
                recoveryScore: optDouble(input, "recoveryScore"),
                recoveryZone: reqStr(input, "recoveryZone"),
                currentStrainPct: reqDouble(input, "currentStrainPct"),
                trainingLoad: load,
                healthAlert: optBool(input, "healthAlert") ?? false
            )
            check(got, c, "targetStrain")
        }
        XCTAssertEqual(TargetAdviceCode.healthAlertRest.rawValue, "health_alert_rest")
        XCTAssertEqual(TargetAdviceCode.inZoneDone.rawValue, "in_zone_done")
        XCTAssertEqual(TargetAdviceCode.calibratingModerate.rawValue, "calibrating_moderate")
        XCTAssertEqual(TargetAdviceCode.awaitingSleep.rawValue, "awaiting_sleep")
        XCTAssertEqual(TargetProgressStatus.inZone.rawValue, "in_zone")
    }

    // MARK: 10) Travel

    func test_calculateTravelStatus_golden() throws {
        let j = try fixture()
        let list = cases(j["travel"])
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let entries = (c["dailyOffsets"] as? [[String: Any]] ?? []).map { decodeDailyTimezoneEntry($0) }
            let got = calculateTravelStatus(
                dailyOffsets: entries,
                effectiveDate: reqStr(c, "effectiveDate")
            )
            check(got, c, "travel")
        }
        let inactive = createInactiveTravelStatus()
        if let expected = dict(j["inactiveTravel"])["expected"] {
            assertAnalyticsJSONEqual(analyticsEncodeJSON(inactive), expected, "inactiveTravel")
        } else {
            XCTFail("missing inactiveTravel.expected")
        }
        XCTAssertEqual(TravelDirection.eastward.rawValue, "eastward")
        XCTAssertEqual(TravelDirection.westward.rawValue, "westward")
    }

    func test_circularTzShiftMin_golden() throws {
        let j = try fixture()
        let list = cases(j["circularTzShift"])
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let got = circularTzShiftMin(
                originOffsetMin: reqInt(c, "originOffsetMin"),
                currentOffsetMin: reqInt(c, "currentOffsetMin")
            )
            check(got, c, "circularTzShiftMin")
        }
        XCTAssertEqual(circularTzShiftMin(originOffsetMin: 480, currentOffsetMin: -480), 480)
        XCTAssertEqual(circularTzShiftMin(originOffsetMin: -480, currentOffsetMin: 480), -480)
    }

    func test_formatUtcOffset_golden() throws {
        let j = try fixture()
        let list = cases(j["formatUtcOffset"])
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let got = formatUtcOffset(reqDouble(c, "offsetMin"))
            check(got, c, "formatUtcOffset")
        }
        XCTAssertEqual(formatUtcOffset(480), "UTC+8")
        XCTAssertEqual(formatUtcOffset(-480), "UTC-8")
        XCTAssertEqual(formatUtcOffset(330), "UTC+5:30")
        XCTAssertEqual(formatUtcOffset(0), "UTC+0")
    }

    // MARK: 11) computePeriodComparison

    func test_computePeriodComparison_golden() throws {
        let j = try fixture()
        let list = cases(j["comparison"])
        XCTAssertGreaterThanOrEqual(list.count, 4)
        for c in list {
            let inputObj = dict(c["input"])
            let points = (inputObj["dailyPoints"] as? [[String: Any]] ?? []).map { decodeComparisonPoint($0) }
            let input = PeriodComparisonInput(
                targetDate: reqStr(inputObj, "targetDate"),
                isTargetToday: reqBool(inputObj, "isTargetToday"),
                dailyPoints: points
            )
            check(computePeriodComparison(input: input), c, "comparison")
        }
        XCTAssertEqual(ComparisonMetricKey.activeCalories.rawValue, "activeCalories")
        XCTAssertEqual(ComparisonSentiment.positive.rawValue, "positive")
    }

    // MARK: 12) 总 case 数匹配

    func test_fixture_case_counts() throws {
        let j = try fixture()
        let arrayKeys = [
            "computeStats", "recovery", "hrvStatus", "healthMonitor", "estimateMaxHr",
            "resolveEffectiveMaxHr", "resolveEffectiveMaxHrForDate", "strain", "bmr",
            "friendVo2", "keytel", "hrEnergy", "trainingLoad", "targetStrain",
            "travel", "circularTzShift", "formatUtcOffset", "comparison",
        ]
        var total = 0
        for key in arrayKeys {
            let count = cases(j[key]).count
            XCTAssertGreaterThanOrEqual(count, 4, "\(key) 至少 4 组向量")
            total += count
        }
        XCTAssertEqual(total, 265, "总向量数应与 gen-analytics-a.ts 一致")
        let inactiveScenario = try XCTUnwrap(j["inactiveTravel"] as? [String: Any], "inactiveTravel 场景存在")
        XCTAssertNotNil(inactiveScenario["expected"], "inactiveTravel.expected 存在")
    }
}
