import XCTest
@testable import MiHealthCore

/// M3-3 统计内核一致性测试：与原项目 TypeScript 实现导出的黄金向量逐字段比对。
///
/// 覆盖 `trainingLoad` / `fitness` / `comparison` / `healthMonitor` / `heatStress`。
/// 向量里的非有限数用字符串哨兵（`__NaN__` 等）编码，读取时还原成真正的 `Double.nan`，
/// 因为 TS 侧 `x == null`（缺失）与 `Number.isFinite(x)`（非有限）语义完全不同。
enum FitnessTestSupport {
    static func loadVectors() throws -> MiJSON {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("../Golden/fitness_vectors.json")
            .standardizedFileURL
        let data = try Data(contentsOf: url)
        guard let json = MiJSON.parse(String(decoding: data, as: UTF8.self)) else {
            throw AuthError.message("cannot parse fitness_vectors.json")
        }
        return json
    }

    // MARK: - 读取

    /// 可选数值：缺失、`null` 视为 nil；哨兵字符串还原为对应的非有限数。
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

    static func strOpt(_ value: MiJSON?) -> String? {
        guard let value, case .string(let s) = value else { return nil }
        return s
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

    // MARK: - 写出

    /// 可选数值：`nil` 编码为 JSON `null`。
    static func jsonOpt(_ value: Double?) -> MiJSON {
        guard let value else { return .null }
        return .number(value)
    }

    static func json(_ value: Int) -> MiJSON { .number(Double(value)) }
    static func json(_ value: String) -> MiJSON { .string(value) }
    static func json(_ value: Bool) -> MiJSON { .bool(value) }

    static func json(_ value: Double) -> MiJSON { .number(value) }

    // MARK: - 比较

    /// 把非有限数替换回哨兵字符串，并统一按键排序，使两侧都能用 `MiJSON.jsonString()` 逐字符比对。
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
            // 期望值来自 `MiJSON.parse`（已按键排序），实际值是手工构造的，
            // 这里统一排序后再序列化，避免键序差异造成的假失败。
            return .object(pairs.sorted { $0.0 < $1.0 }.map { ($0.0, reencode($0.1)) })
        default:
            return value
        }
    }

    /// 断言两个 JSON 树等价；键序由 `MiJSON` 的字典序保证。
    static func assertEqual(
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
        }
    }

    // MARK: - 解码

    static func workout(_ j: MiJSON) -> WorkoutRecord {
        let zones = j["zonesSec"]
        return WorkoutRecord(
            startTime: int(j["startTime"], 0),
            endTime: int(j["endTime"], 0),
            sportKey: str(j["sportKey"]),
            category: str(j["category"]),
            sportType: int(j["sportType"]),
            durationSec: int(j["durationSec"], 0),
            distanceM: num(j["distanceM"]),
            calories: num(j["calories"]),
            avgHr: int(j["avgHr"]),
            maxHr: int(j["maxHr"]),
            minHr: int(j["minHr"]),
            avgPaceSecPerKm: num(j["avgPaceSecPerKm"]),
            maxSpeedKmh: num(j["maxSpeedKmh"]),
            steps: int(j["steps"]),
            avgCadence: int(j["avgCadence"]),
            zonesSec: WorkoutHrZonesSec(
                warmup: int(zones?["warmup"], 0),
                fatBurn: int(zones?["fatBurn"], 0),
                aerobic: int(zones?["aerobic"], 0),
                anaerobic: int(zones?["anaerobic"], 0),
                extreme: int(zones?["extreme"], 0)
            ),
            elevationGainM: num(j["elevationGainM"]),
            elevationLossM: num(j["elevationLossM"]),
            aerobicEffect: num(j["aerobicEffect"]),
            anaerobicEffect: num(j["anaerobicEffect"]),
            recoveryTimeHours: int(j["recoveryTimeHours"]),
            avgStrideCm: int(j["avgStrideCm"]),
            avgGroundContactMs: int(j["avgGroundContactMs"]),
            tzOffsetMin: int(j["tzOffsetMin"]),
            weatherTempC: num(j["weatherTempC"]),
            weatherHumidityPct: int(j["weatherHumidityPct"]),
            weatherDewPointC: num(j["weatherDewPointC"]),
            weatherCityId: strOpt(j["weatherCityId"])
        )
    }

    static func workouts(_ value: MiJSON?) -> [WorkoutRecord] {
        array(value).map(workout)
    }

    static func sex(_ value: MiJSON?) -> BiologicalSex {
        BiologicalSex(rawValue: str(value)) ?? .other
    }

    static func zone(_ value: MiJSON?) -> RecoveryZone {
        RecoveryZone(rawValue: str(value)) ?? .pending
    }

    static func loadEntry(_ j: MiJSON) -> DailyLoadEntry {
        DailyLoadEntry(
            date: str(j["date"]),
            rawTrimp: num(j["rawTrimp"], 0),
            strainPct: num(j["strainPct"], 0),
            aerobicMin: num(j["aerobicMin"], 0),
            hasHrData: bool(j["hasHrData"]),
            isPartialDay: j["isPartialDay"]?.boolValue
        )
    }

    static func trainingLoadSummary(_ j: MiJSON?) -> TrainingLoadSummary {
        TrainingLoadSummary(
            acuteTrimp7d: num(j?["acuteTrimp7d"], 0),
            chronicTrimp28d: num(j?["chronicTrimp28d"], 0),
            acwr: num(j?["acwr"]),
            status: TrainingLoadStatus(rawValue: str(j?["status"])) ?? .calibrating,
            activeSpanDays: int(j?["activeSpanDays"], 0),
            wornDays: int(j?["wornDays"], 0),
            calibrating: bool(j?["calibrating"]),
            weeklyTrimpTotal: num(j?["weeklyTrimpTotal"], 0),
            weeklyAerobicMin: num(j?["weeklyAerobicMin"], 0),
            weeklyAerobicGoalMin: num(j?["weeklyAerobicGoalMin"], 0)
        )
    }

    static func vo2Context(_ j: MiJSON) -> WorkoutVo2Context {
        WorkoutVo2Context(
            actualAge: num(j["actualAge"], 30),
            sex: sex(j["sex"]),
            maxHrUsed: num(j["maxHrUsed"], 0),
            restingHrUsed: num(j["restingHrUsed"], 0),
            weightKg: num(j["weightKg"]),
            applyHeatAdjustment: bool(j["applyHeatAdjustment"])
        )
    }

    static func comparisonPoint(_ j: MiJSON) -> ComparisonDailyPoint {
        ComparisonDailyPoint(
            date: str(j["date"]),
            recoveryScore: num(j["recoveryScore"]),
            hrvMs: num(j["hrvMs"]),
            restingHrBpm: num(j["restingHrBpm"]),
            sleepDurationMin: num(j["sleepDurationMin"], 0),
            spo2Avg: num(j["spo2Avg"]),
            steps: num(j["steps"], 0),
            activeCalories: num(j["activeCalories"], 0),
            strainPct: num(j["strainPct"], 0),
            rawTrimp: num(j["rawTrimp"]),
            stressAvg: num(j["stressAvg"])
        )
    }

    // MARK: - 编码

    static func encode(_ s: TrainingLoadSummary) -> MiJSON {
        MiJSON.object([
            "acuteTrimp7d": json(s.acuteTrimp7d),
            "chronicTrimp28d": json(s.chronicTrimp28d),
            "acwr": jsonOpt(s.acwr),
            "status": json(s.status.rawValue),
            "activeSpanDays": json(s.activeSpanDays),
            "wornDays": json(s.wornDays),
            "calibrating": json(s.calibrating),
            "weeklyTrimpTotal": json(s.weeklyTrimpTotal),
            "weeklyAerobicMin": json(s.weeklyAerobicMin),
            "weeklyAerobicGoalMin": json(s.weeklyAerobicGoalMin),
        ])
    }

    static func encode(_ g: TargetStrainGuidance) -> MiJSON {
        MiJSON.object([
            "minPct": json(g.minPct),
            "maxPct": json(g.maxPct),
            "minIndex": json(g.minIndex),
            "maxIndex": json(g.maxIndex),
            "currentPct": json(g.currentPct),
            "progressStatus": json(g.progressStatus.rawValue),
            "loadAdjustment": json(g.loadAdjustment.rawValue),
            "adviceCode": json(g.adviceCode.rawValue),
        ])
    }

    static func encode(_ e: WorkoutVo2Estimate?) -> MiJSON {
        guard let e else { return .null }
        var pairs: [(String, MiJSON)] = [
            ("vo2Max", json(e.vo2Max)),
            ("method", json(e.method.rawValue)),
        ]
        // 原版只有跑步分支显式写入 `heatAdjusted`，步行分支不写该键。
        if e.method == .runningCalibrated, let heatAdjusted = e.heatAdjusted {
            pairs.append(("heatAdjusted", json(heatAdjusted)))
        }
        return MiJSON.object(pairs)
    }

    static func encode(_ e: WorkoutVo2Evaluation) -> MiJSON {
        MiJSON.object([
            "estimate": encode(e.estimate),
            "excludedByElevation": json(e.excludedByElevation),
        ])
    }

    static func encode(_ n: Vo2NormRange) -> MiJSON {
        MiJSON.object([
            "normMid": json(n.normMid),
            "fairMin": json(n.fairMin),
            "goodMin": json(n.goodMin),
            "excellentMin": json(n.excellentMin),
            "superiorMin": json(n.superiorMin),
        ])
    }

    static func encode(_ r: CardioFitnessResult) -> MiJSON {
        var pairs: [(String, MiJSON)] = [
            ("vo2Max", jsonOpt(r.vo2Max)),
            ("rating", r.rating.map { json($0.rawValue) } ?? .null),
            ("fitnessAge", jsonOpt(r.fitnessAge)),
            ("actualAge", json(r.actualAge)),
            ("ageDelta", jsonOpt(r.ageDelta)),
            ("method", json(r.method.rawValue)),
            ("calibratedRunsCount", json(r.calibratedRunsCount)),
            ("excludedHillyWorkoutsCount", json(r.excludedHillyWorkoutsCount)),
        ]
        // 原版用条件展开：仅当次数 > 0 时才写入该键。
        if let heatAdjustedRunsCount = r.heatAdjustedRunsCount {
            pairs.append(("heatAdjustedRunsCount", json(heatAdjustedRunsCount)))
        }
        pairs.append(("maxHrUsed", json(r.maxHrUsed)))
        pairs.append(("restingHrUsed", jsonOpt(r.restingHrUsed)))
        pairs.append(("normRange", encode(r.normRange)))
        return MiJSON.object(pairs)
    }

    static func encode(_ p: CardioFitnessTrendPoint) -> MiJSON {
        var pairs: [(String, MiJSON)] = [
            ("date", json(p.date)),
            ("startTime", json(p.startTime)),
            ("distanceM", json(p.distanceM)),
            ("durationSec", json(p.durationSec)),
            ("avgHr", json(p.avgHr)),
            ("avgPaceSecPerKm", json(p.avgPaceSecPerKm)),
            ("speedMPerMin", json(p.speedMPerMin)),
            ("aerobicEfficiency", json(p.aerobicEfficiency)),
            ("estimatedVo2", json(p.estimatedVo2)),
            ("smoothedVo2", json(p.smoothedVo2)),
            ("method", json(p.method.rawValue)),
        ]
        if let tempC = p.weatherTempC { pairs.append(("weatherTempC", json(tempC))) }
        if let humidity = p.weatherHumidityPct { pairs.append(("weatherHumidityPct", json(humidity))) }
        if let dewPoint = p.weatherDewPointC { pairs.append(("weatherDewPointC", json(dewPoint))) }
        if let level = p.heatStressLevel { pairs.append(("heatStressLevel", json(level.rawValue))) }
        if p.heatAdjusted == true { pairs.append(("heatAdjusted", json(true))) }
        return MiJSON.object(pairs)
    }

    static func encode(_ w: ComparisonWindowStat) -> MiJSON {
        MiJSON.object([
            "avg": jsonOpt(w.avg),
            "delta": jsonOpt(w.delta),
            "count": json(w.count),
            "sentiment": json(w.sentiment.rawValue),
        ])
    }

    static func encode(_ r: ComparisonMetricRow) -> MiJSON {
        MiJSON.object([
            "key": json(r.key.rawValue),
            "todayValue": json(r.todayValue),
            "w7": encode(r.w7),
            "w30": encode(r.w30),
        ])
    }

    static func encode(_ r: PeriodComparisonResult) -> MiJSON {
        MiJSON.object([
            "targetDate": json(r.targetDate),
            "isTargetToday": json(r.isTargetToday),
            "days7d": json(r.days7d),
            "days30d": json(r.days30d),
            "rows": .array(r.rows.map { encode($0) }),
            "excludedMetrics": .array(r.excludedMetrics.map { json($0.rawValue) }),
        ])
    }

    static func encode(_ s: HealthMonitorSignal) -> MiJSON {
        MiJSON.object([
            "key": json(s.key.rawValue),
            "severity": json(s.severity.rawValue),
            "value": jsonOpt(s.value),
            "baselineMean": jsonOpt(s.baselineMean),
            "zScore": jsonOpt(s.zScore),
            "delta": jsonOpt(s.delta),
        ])
    }

    static func encode(_ r: HealthMonitorResult) -> MiJSON {
        MiJSON.object([
            "status": json(r.status.rawValue),
            "flaggedCount": json(r.flaggedCount),
            "signals": .array(r.signals.map { encode($0) }),
            "reasonCodes": .array(r.reasonCodes.map { json($0.rawValue) }),
            "recommendRest": json(r.recommendRest),
        ])
    }

    static func encode(_ e: HeatStressEvaluation?) -> MiJSON {
        guard let e else { return .null }
        return MiJSON.object([
            "level": json(e.level.rawValue),
            "speedFactor": json(e.speedFactor),
            "adjusted": json(e.adjusted),
        ])
    }
}

final class FitnessParityTests: XCTestCase {
    /// 黄金向量结构：`{ section: { fn: [case...] } }`。
    private func cases(_ vectors: MiJSON, _ section: String, _ fn: String) throws -> [MiJSON] {
        guard let items = vectors[section]?[fn]?.arrayValue else {
            throw AuthError.message("fitness_vectors.json missing \(section).\(fn)")
        }
        return items
    }

    private func expectedValue(_ item: MiJSON) -> MiJSON? {
        guard let expected = item["expected"], expected["ok"]?.boolValue == true else { return nil }
        return expected["value"]
    }

    // MARK: - trainingLoad

    func testCalculateTrainingLoadParity() throws {
        let vectors = try FitnessTestSupport.loadVectors()
        let items = try cases(vectors, "trainingLoad", "calculateTrainingLoad")
        XCTAssertFalse(items.isEmpty)
        for item in items {
            let name = item["name"]?.stringValue ?? "?"
            let entries = FitnessTestSupport.array(item["entries"]).map(FitnessTestSupport.loadEntry)
            let actual = TrainingLoad.calculate(entries)
            FitnessTestSupport.assertEqual(
                FitnessTestSupport.encode(actual),
                expectedValue(item),
                "calculateTrainingLoad(\(name))"
            )
        }
    }

    func testCalculateTargetStrainParity() throws {
        let vectors = try FitnessTestSupport.loadVectors()
        let items = try cases(vectors, "trainingLoad", "calculateTargetStrain")
        XCTAssertFalse(items.isEmpty)
        for item in items {
            guard let input = item["input"] else { continue }
            let name = item["name"]?.stringValue ?? "?"
            let actual = TrainingLoad.calculateTargetStrain(
                TargetStrainInput(
                    recoveryScore: FitnessTestSupport.num(input["recoveryScore"]),
                    recoveryZone: FitnessTestSupport.zone(input["recoveryZone"]),
                    currentStrainPct: FitnessTestSupport.num(input["currentStrainPct"], 0),
                    trainingLoad: FitnessTestSupport.trainingLoadSummary(input["trainingLoad"]),
                    healthAlert: FitnessTestSupport.bool(input["healthAlert"])
                )
            )
            FitnessTestSupport.assertEqual(
                FitnessTestSupport.encode(actual),
                expectedValue(item),
                "calculateTargetStrain(\(name))"
            )
        }
    }

    // MARK: - fitness

    func testAggregateVo2MaxEwmaParity() throws {
        let vectors = try FitnessTestSupport.loadVectors()
        let items = try cases(vectors, "fitness", "aggregateVo2MaxEwma")
        XCTAssertFalse(items.isEmpty)
        for item in items {
            let values = FitnessTestSupport.doubles(item["values"])
            let actual = FitnessAnalytics.aggregateVo2MaxEwma(values)
            FitnessTestSupport.assertEqual(
                .number(actual),
                expectedValue(item),
                "aggregateVo2MaxEwma(\(item["name"]?.stringValue ?? "?"))"
            )
        }
    }

    func testIsHillyForVo2Parity() throws {
        let vectors = try FitnessTestSupport.loadVectors()
        let items = try cases(vectors, "fitness", "isHillyForVo2")
        XCTAssertFalse(items.isEmpty)
        for item in items {
            let w = item["workout"]
            let mode: CardioFitnessMethod = FitnessTestSupport.str(item["mode"]) == "running"
                ? .runningCalibrated
                : .walkingCalibrated
            let actual = FitnessAnalytics.isHillyForVo2(
                HillyCheckInput(
                    distanceM: FitnessTestSupport.num(w?["distanceM"]),
                    elevationGainM: FitnessTestSupport.num(w?["elevationGainM"]),
                    elevationLossM: FitnessTestSupport.num(w?["elevationLossM"])
                ),
                mode: mode
            )
            FitnessTestSupport.assertEqual(
                .bool(actual),
                expectedValue(item),
                "isHillyForVo2(\(item["name"]?.stringValue ?? "?"))"
            )
        }
    }

    func testRunningOxygenCostCoefParity() throws {
        let vectors = try FitnessTestSupport.loadVectors()
        let items = try cases(vectors, "fitness", "runningOxygenCostCoef")
        XCTAssertFalse(items.isEmpty)
        for item in items {
            let speed = FitnessTestSupport.num(item["speedMPerMin"], 0)
            let actual = FitnessAnalytics.runningOxygenCostCoef(speed)
            FitnessTestSupport.assertEqual(
                .number(actual),
                expectedValue(item),
                "runningOxygenCostCoef(\(speed))"
            )
        }
    }

    func testEvaluateWorkoutVo2DetailedParity() throws {
        let vectors = try FitnessTestSupport.loadVectors()
        let items = try cases(vectors, "fitness", "evaluateWorkoutVo2Detailed")
        XCTAssertFalse(items.isEmpty)
        for item in items {
            guard let workoutJSON = item["workout"], let ctxJSON = item["ctx"] else { continue }
            let name = item["name"]?.stringValue ?? "?"
            let actual = FitnessAnalytics.evaluateWorkoutVo2Detailed(
                FitnessTestSupport.workout(workoutJSON),
                FitnessTestSupport.vo2Context(ctxJSON)
            )
            FitnessTestSupport.assertEqual(
                FitnessTestSupport.encode(actual),
                expectedValue(item),
                "evaluateWorkoutVo2Detailed(\(name))"
            )
        }
    }

    func testCalculateCardioFitnessParity() throws {
        let vectors = try FitnessTestSupport.loadVectors()
        let items = try cases(vectors, "fitness", "calculateCardioFitness")
        XCTAssertFalse(items.isEmpty)
        for item in items {
            guard let input = item["input"] else { continue }
            let name = item["name"]?.stringValue ?? "?"
            let actual = FitnessAnalytics.calculateCardioFitness(
                CardioFitnessInput(
                    age: FitnessTestSupport.num(input["age"], 30),
                    sex: FitnessTestSupport.sex(input["sex"]),
                    customMaxHr: FitnessTestSupport.num(input["customMaxHr"]),
                    weightKg: FitnessTestSupport.num(input["weightKg"]),
                    restingHrBaseline: FitnessTestSupport.num(input["restingHrBaseline"]),
                    workouts: FitnessTestSupport.workouts(input["workouts"]),
                    applyHeatAdjustment: FitnessTestSupport.bool(input["applyHeatAdjustment"])
                )
            )
            FitnessTestSupport.assertEqual(
                FitnessTestSupport.encode(actual),
                expectedValue(item),
                "calculateCardioFitness(\(name))"
            )
        }
    }

    func testBuildCardioFitnessSeriesParity() throws {
        let vectors = try FitnessTestSupport.loadVectors()
        let items = try cases(vectors, "fitness", "buildCardioFitnessSeries")
        XCTAssertFalse(items.isEmpty)
        for item in items {
            guard let input = item["input"] else { continue }
            let name = item["name"]?.stringValue ?? "?"
            let rhrByDate = item["rhrByDate"]
            let maxHrByDate = item["maxHrByDate"]

            let rows: [StoredWorkoutRow] = FitnessTestSupport.array(input["workouts"]).map { raw in
                StoredWorkoutRow(
                    record: FitnessTestSupport.workout(raw),
                    date: FitnessTestSupport.str(raw["date"])
                )
            }

            let preferred = FitnessTestSupport.strOpt(input["preferredMethod"])
                .flatMap { CardioFitnessMethod(rawValue: $0) }

            // `resolveMaxHrForDate` 在 TS 侧是可选入参：未提供时用 defaultMaxHr。
            // 导出脚本只在原用例真的提供了 resolver 时才写入条目，所以「缺失 / null / 空对象」
            // 一律等价于「未提供」——不能把它当成一个返回 0 的 resolver。
            let maxHrPairs: [(String, MiJSON)] = {
                guard let maxHrByDate, case .object(let pairs) = maxHrByDate else { return [] }
                return pairs
            }()
            let resolveMaxHr: ((String) -> Double)? = maxHrPairs.isEmpty ? nil : { date in
                FitnessTestSupport.num(maxHrPairs.first { $0.0 == date }?.1, 0)
            }

            let actual = FitnessAnalytics.buildCardioFitnessSeries(
                CardioFitnessSeriesInput(
                    age: FitnessTestSupport.num(input["age"], 30),
                    sex: FitnessTestSupport.sex(input["sex"]),
                    customMaxHr: FitnessTestSupport.num(input["customMaxHr"]),
                    weightKg: FitnessTestSupport.num(input["weightKg"]),
                    workouts: rows,
                    resolveRhrForDate: { date in
                        guard let rhrByDate, case .object(let pairs) = rhrByDate else { return nil }
                        return FitnessTestSupport.num(pairs.first { $0.0 == date }?.1)
                    },
                    resolveMaxHrForDate: resolveMaxHr,
                    rangeStart: FitnessTestSupport.str(input["rangeStart"]),
                    endDate: FitnessTestSupport.str(input["endDate"]),
                    preferredMethod: preferred,
                    applyHeatAdjustment: FitnessTestSupport.bool(input["applyHeatAdjustment"])
                )
            )

            FitnessTestSupport.assertEqual(
                .array(actual.map { FitnessTestSupport.encode($0) }),
                expectedValue(item),
                "buildCardioFitnessSeries(\(name))"
            )
        }
    }

    // MARK: - comparison

    func testComputePeriodComparisonParity() throws {
        let vectors = try FitnessTestSupport.loadVectors()
        let items = try cases(vectors, "comparison", "computePeriodComparison")
        XCTAssertFalse(items.isEmpty)
        for item in items {
            guard let input = item["input"] else { continue }
            let name = item["name"]?.stringValue ?? "?"
            let actual = PeriodComparison.compute(
                PeriodComparisonInput(
                    targetDate: FitnessTestSupport.str(input["targetDate"]),
                    isTargetToday: FitnessTestSupport.bool(input["isTargetToday"]),
                    dailyPoints: FitnessTestSupport.array(input["dailyPoints"]).map(FitnessTestSupport.comparisonPoint)
                )
            )
            FitnessTestSupport.assertEqual(
                FitnessTestSupport.encode(actual),
                expectedValue(item),
                "computePeriodComparison(\(name))"
            )
        }
    }

    // MARK: - healthMonitor

    func testCalculateHealthMonitorParity() throws {
        let vectors = try FitnessTestSupport.loadVectors()
        let items = try cases(vectors, "healthMonitor", "calculateHealthMonitor")
        XCTAssertFalse(items.isEmpty)
        for item in items {
            guard let input = item["input"] else { continue }
            let name = item["name"]?.stringValue ?? "?"
            let actual = HealthMonitor.calculate(
                HealthMonitorInput(
                    hrvMs: FitnessTestSupport.num(input["hrvMs"]),
                    restingHrBpm: FitnessTestSupport.num(input["restingHrBpm"]),
                    overnightSpo2Median: FitnessTestSupport.num(input["overnightSpo2Median"]),
                    breathRate: FitnessTestSupport.num(input["breathRate"]),
                    baselineHrvValues: FitnessTestSupport.doubles(input["baselineHrvValues"]),
                    baselineRhrValues: FitnessTestSupport.doubles(input["baselineRhrValues"]),
                    baselineSpo2Values: FitnessTestSupport.doubles(input["baselineSpo2Values"]),
                    baselineBreathRateValues: FitnessTestSupport.doubles(input["baselineBreathRateValues"]),
                    jetLagProtection: FitnessTestSupport.bool(input["jetLagProtection"])
                )
            )
            FitnessTestSupport.assertEqual(
                FitnessTestSupport.encode(actual),
                expectedValue(item),
                "calculateHealthMonitor(\(name))"
            )
        }
    }

    // MARK: - heatStress

    func testEstimateDewPointCParity() throws {
        let vectors = try FitnessTestSupport.loadVectors()
        let items = try cases(vectors, "heatStress", "estimateDewPointC")
        XCTAssertFalse(items.isEmpty)
        for item in items {
            let tempC = FitnessTestSupport.num(item["tempC"], 0)
            let humidity = FitnessTestSupport.num(item["humidityPct"], 0)
            let actual = HeatStress.estimateDewPointC(tempC: tempC, humidityPct: humidity)
            FitnessTestSupport.assertEqual(
                .number(actual),
                expectedValue(item),
                "estimateDewPointC(\(tempC), \(humidity))"
            )
        }
    }

    func testEvaluateHeatStressParity() throws {
        let vectors = try FitnessTestSupport.loadVectors()
        let items = try cases(vectors, "heatStress", "evaluateHeatStress")
        XCTAssertFalse(items.isEmpty)
        for item in items {
            let actual = HeatStress.evaluate(
                tempC: FitnessTestSupport.num(item["tempC"]),
                dewPointC: FitnessTestSupport.num(item["dewPointC"]),
                humidityPct: FitnessTestSupport.num(item["humidityPct"])
            )
            FitnessTestSupport.assertEqual(
                FitnessTestSupport.encode(actual),
                expectedValue(item),
                "evaluateHeatStress(\(item["name"]?.stringValue ?? "?"))"
            )
        }
    }
}
