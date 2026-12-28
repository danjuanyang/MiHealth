import Foundation
import XCTest
@testable import MiHealth

/// 任务 10：热应激（HeatStress）、粗粒度位置（CoarseLocation）、Open-Meteo（OpenMeteo）与
/// `MetricStore.updateWorkoutWeather` 的黄金向量测试。
/// 向量由 `scripts/golden/gen-weather.ts` 从参考 miband-pulse 的 core 包直接生成，
/// 存入 `scripts/golden/fixtures/weather.json`。
final class WeatherGoldenTests: XCTestCase {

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

    private func optDouble(_ obj: Any?, _ key: String) -> Double? {
        guard let v = dict(obj)[key], !isNull(v), let n = v as? NSNumber else { return nil }
        return n.doubleValue
    }

    private func reqDouble(_ obj: Any?, _ key: String, file: StaticString = #filePath, line: UInt = #line) -> Double {
        guard let v = optDouble(obj, key) else {
            XCTFail("missing double \(key)", file: file, line: line)
            return 0
        }
        return v
    }

    private func reqStr(_ obj: Any?, _ key: String, file: StaticString = #filePath, line: UInt = #line) -> String {
        guard let v = dict(obj, file: file, line: line)[key] as? String else {
            XCTFail("missing string \(key)", file: file, line: line)
            return ""
        }
        return v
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

    private func decodeUpdate(_ obj: Any?, file: StaticString = #filePath, line: UInt = #line) -> WorkoutWeatherUpdate {
        let d = dict(obj, file: file, line: line)
        return WorkoutWeatherUpdate(
            startTime: reqInt(d, "startTime", file: file, line: line),
            sportKey: reqStr(d, "sportKey", file: file, line: line),
            weatherTempC: reqDouble(d, "weatherTempC", file: file, line: line),
            weatherHumidityPct: optInt(d, "weatherHumidityPct"),
            weatherDewPointC: optDouble(d, "weatherDewPointC"),
            weatherCityId: reqStr(d, "weatherCityId", file: file, line: line)
        )
    }

    private func assertUpdateEqual(
        _ actual: WorkoutWeatherUpdate,
        _ obj: Any?,
        _ label: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let e = decodeUpdate(obj, file: file, line: line)
        XCTAssertEqual(actual.startTime, e.startTime, "\(label) startTime", file: file, line: line)
        XCTAssertEqual(actual.sportKey, e.sportKey, "\(label) sportKey", file: file, line: line)
        XCTAssertEqual(actual.weatherTempC, e.weatherTempC, accuracy: 1e-9, "\(label) weatherTempC", file: file, line: line)
        XCTAssertEqual(actual.weatherHumidityPct, e.weatherHumidityPct, "\(label) weatherHumidityPct", file: file, line: line)
        Golden.assertClose(actual.weatherDewPointC, e.weatherDewPointC, 1e-9, "\(label) weatherDewPointC", file: file, line: line)
        XCTAssertEqual(actual.weatherCityId, e.weatherCityId, "\(label) weatherCityId", file: file, line: line)
    }

    /// 线程安全的调用记录（mock 闭包可能被并发/嵌套调用）。
    private final class CallRecorder {
        private let lock = NSLock()
        private var storage: [(url: String, timeoutMs: Int)] = []
        func append(_ url: String, _ timeoutMs: Int) {
            lock.lock()
            storage.append((url, timeoutMs))
            lock.unlock()
        }
        var calls: [(url: String, timeoutMs: Int)] {
            lock.lock()
            defer { lock.unlock() }
            return storage
        }
    }

    // MARK: - 1) estimateDewPointC

    func test_estimateDewPointC_golden() throws {
        let j = try Golden.load("weather")
        let cases = Golden.array(dict(j["dewPoint"]), "cases")
        XCTAssertGreaterThan(cases.count, 0)
        for c in cases {
            let tempC = reqDouble(c, "tempC")
            let humidityPct = reqDouble(c, "humidityPct")
            let expected = reqDouble(c, "expected")
            let got = estimateDewPointC(tempC: tempC, humidityPct: humidityPct)
            XCTAssertEqual(got, expected, accuracy: 1e-9, "dewPoint(\(tempC), \(humidityPct))")
        }
        // 湿度夹取：0% 与 150% 分别等价于 5% 与 100%。
        XCTAssertEqual(estimateDewPointC(tempC: 30, humidityPct: 0),
                       estimateDewPointC(tempC: 30, humidityPct: 5), accuracy: 1e-9)
        XCTAssertEqual(estimateDewPointC(tempC: 30, humidityPct: 150),
                       estimateDewPointC(tempC: 30, humidityPct: 100), accuracy: 1e-9)
    }

    // MARK: - 2) evaluateHeatStress

    func test_evaluateHeatStress_golden() throws {
        let j = try Golden.load("weather")
        let cases = Golden.array(dict(j["heatStress"]), "cases")
        XCTAssertGreaterThan(cases.count, 0)
        for c in cases {
            let tempC = optDouble(c, "tempC")
            let dewPointC = optDouble(c, "dewPointC")
            let humidityPct = optDouble(c, "humidityPct")
            let label = "heatStress(tempC: \(String(describing: tempC)), dew: \(String(describing: dewPointC)), hum: \(String(describing: humidityPct)))"
            let got = evaluateHeatStress(tempC: tempC, dewPointC: dewPointC, humidityPct: humidityPct)
            if isNull(c["expected"]) {
                XCTAssertNil(got, label)
                continue
            }
            let exp = try XCTUnwrap(c["expected"] as? [String: Any], label)
            let evaluation = try XCTUnwrap(got, label)
            XCTAssertEqual(evaluation.level.rawValue, Golden.str(exp, "level"), "\(label) level")
            XCTAssertEqual(evaluation.speedFactor, Golden.num(exp, "speedFactor"), accuracy: 1e-9, "\(label) speedFactor")
            XCTAssertEqual(evaluation.adjusted, try XCTUnwrap(exp["adjusted"] as? Bool, "\(label) adjusted"), "\(label) adjusted")
        }
        // 直接语义断言（对照参考 workout-weather.test.ts）。
        let cool = evaluateHeatStress(tempC: 14, dewPointC: 9)
        XCTAssertEqual(cool, HeatStressEvaluation(level: .cool, speedFactor: 1.0, adjusted: false))
        let warm = try XCTUnwrap(evaluateHeatStress(tempC: 24, dewPointC: 18))
        XCTAssertEqual(warm.level, .warm)
        XCTAssertTrue(warm.adjusted)
        XCTAssertGreaterThan(warm.speedFactor, 1.015)
        XCTAssertLessThanOrEqual(warm.speedFactor, 1.04)
        let hot = try XCTUnwrap(evaluateHeatStress(tempC: 30, dewPointC: 24))
        XCTAssertEqual(hot.level, .extreme)
        XCTAssertTrue(hot.adjusted)
        XCTAssertGreaterThan(hot.speedFactor, 1.055)
        XCTAssertLessThanOrEqual(hot.speedFactor, 1.08)
        XCTAssertEqual(evaluateHeatStress(tempC: 42, dewPointC: 30)?.speedFactor, 1.08)
        XCTAssertEqual(HeatStressLevel.extreme.rawValue, "extreme")
    }

    // MARK: - 3) isOutdoorWorkoutForWeather

    func test_isOutdoorWorkoutForWeather_golden() throws {
        let j = try Golden.load("weather")
        let cases = Golden.array(dict(j["outdoor"]), "cases")
        XCTAssertGreaterThan(cases.count, 0)
        for c in cases {
            let category = reqStr(c, "category")
            let sportKey = reqStr(c, "sportKey")
            let expected = try XCTUnwrap(c["expected"] as? Bool, "\(category) + \(sportKey)")
            let workout = WorkoutRecord(
                startTime: 0, endTime: 0, sportKey: sportKey, category: category, sportType: nil,
                durationSec: 0, distanceM: nil, calories: nil, avgHr: nil, maxHr: nil, minHr: nil,
                avgPaceSecPerKm: nil, maxSpeedKmh: nil, steps: nil, avgCadence: nil,
                zonesSec: SqlCodec.emptyWorkoutZones, elevationGainM: nil, elevationLossM: nil,
                aerobicEffect: nil, anaerobicEffect: nil, recoveryTimeHours: nil, avgStrideCm: nil,
                avgGroundContactMs: nil, tzOffsetMin: nil, weatherTempC: nil, weatherHumidityPct: nil,
                weatherDewPointC: nil, weatherCityId: nil
            )
            XCTAssertEqual(isOutdoorWorkoutForWeather(workout), expected, "\(category) + \(sportKey)")
        }
    }

    // MARK: - 4) CoarseLocation

    func test_coarseLocation_golden() throws {
        let j = try Golden.load("weather")
        let loc = dict(j["location"])

        for c in Golden.array(loc, "keys") {
            let lat = reqDouble(c, "lat")
            let lon = reqDouble(c, "lon")
            XCTAssertEqual(CoarseLocation.buildWeatherLocationKey(lat, lon), Golden.str(c, "expected"), "key(\(lat), \(lon))")
        }
        XCTAssertEqual(CoarseLocation.buildWeatherLocationKey(25.033964, 121.564468), "25.0,121.6")
        XCTAssertEqual(CoarseLocation.buildWeatherLocationKey(-0.04, 0.04), "0.0,0.0")

        for c in Golden.array(loc, "valid") {
            let lat = optDouble(c, "lat")
            let lon = optDouble(c, "lon")
            let expected = try XCTUnwrap(c["expected"] as? Bool, "valid(\(String(describing: lat)), \(String(describing: lon)))")
            XCTAssertEqual(CoarseLocation.isValidCoarseLocation(lat, lon), expected, "valid(\(String(describing: lat)), \(String(describing: lon)))")
        }
        XCTAssertTrue(CoarseLocation.isValidCoarseLocation(25.0, 121.6))
        XCTAssertFalse(CoarseLocation.isValidCoarseLocation(95, 121.6))
        XCTAssertFalse(CoarseLocation.isValidCoarseLocation(nil, 121.6))

        for c in Golden.array(loc, "round") {
            let deg = reqDouble(c, "deg")
            XCTAssertEqual(CoarseLocation.roundCoarseCoord(deg), reqDouble(c, "expected"), accuracy: 1e-9, "round(\(deg))")
        }
        XCTAssertEqual(CoarseLocation.roundCoarseCoord(25.033964), 25.0, accuracy: 1e-9)
        XCTAssertEqual(CoarseLocation.roundCoarseCoord(121.564468), 121.6, accuracy: 1e-9)

        for c in Golden.array(loc, "timezone") {
            let workoutTz = optInt(c, "workoutTz")
            let locationTz = optInt(c, "locationTz")
            let expected = try XCTUnwrap(c["expected"] as? Bool, "tz(\(String(describing: workoutTz)), \(String(describing: locationTz)))")
            XCTAssertEqual(
                CoarseLocation.isWorkoutTimezoneCompatible(workoutTz, locationTz),
                expected,
                "tz(\(String(describing: workoutTz)), \(String(describing: locationTz)))"
            )
        }
        XCTAssertTrue(CoarseLocation.isWorkoutTimezoneCompatible(480, 480))
        XCTAssertFalse(CoarseLocation.isWorkoutTimezoneCompatible(540, 480))
        XCTAssertFalse(CoarseLocation.isWorkoutTimezoneCompatible(-480, 480))
        XCTAssertTrue(CoarseLocation.isWorkoutTimezoneCompatible(nil, 480))
        XCTAssertTrue(CoarseLocation.isWorkoutTimezoneCompatible(480, nil))
    }

    // MARK: - 5) fetchOutdoorWorkoutWeather（mock httpGetJson）

    func test_fetchOutdoorWorkoutWeather_golden_scenarios() async throws {
        let j = try Golden.load("weather")
        let scenarios = Golden.array(dict(j["fetch"]), "scenarios")
        XCTAssertGreaterThan(scenarios.count, 0)

        for sc in scenarios {
            let name = reqStr(sc, "name")
            var location: CoarseWeatherLocation?
            if !isNull(sc["location"]) {
                let l = dict(sc["location"])
                location = CoarseWeatherLocation(
                    lat: optDouble(l, "lat") ?? 0,
                    lon: optDouble(l, "lon") ?? 0,
                    tzOffsetMin: optInt(l, "tzOffsetMin")
                )
            }
            let workouts = (sc["workouts"] as? [[String: Any]] ?? []).map { decodeWorkout($0) }
            let nowSec = optInt(sc, "nowSec")
            let timeoutMs = optInt(sc, "timeoutMs")
            let archiveSpec = sc["archive"]
            let forecastSpec = sc["forecast"]

            let recorder = CallRecorder()
            let getJson: WeatherHttpGetJson = { url, timeout in
                recorder.append(url, timeout)
                let spec = url.contains("archive-api.open-meteo.com") ? archiveSpec : forecastSpec
                guard let specDict = spec as? [String: Any] else {
                    throw NSError(domain: "WeatherGoldenTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "unexpected \(url)"])
                }
                if (specDict["error"] as? Bool) == true {
                    throw NSError(domain: "WeatherGoldenTests", code: 2, userInfo: [NSLocalizedDescriptionKey: "mock failure"])
                }
                let payload: Any
                if let p = specDict["payload"] {
                    payload = p
                } else {
                    payload = [String: Any]()
                }
                return payload
            }

            let updates = await fetchOutdoorWorkoutWeather(
                location: location,
                workouts: workouts,
                nowSec: nowSec,
                timeoutMs: timeoutMs,
                httpGetJson: getJson
            )

            let expectedUpdates = Golden.array(sc, "expected")
            XCTAssertEqual(updates.count, expectedUpdates.count, "\(name) updates count")
            for (i, u) in updates.enumerated() where i < expectedUpdates.count {
                assertUpdateEqual(u, expectedUpdates[i], "\(name) update[\(i)]")
            }

            let expectedCalls = Golden.array(sc, "expectedCalls")
            let calls = recorder.calls
            XCTAssertEqual(calls.count, expectedCalls.count, "\(name) call count")
            for (i, c) in calls.enumerated() where i < expectedCalls.count {
                XCTAssertEqual(c.url, Golden.str(expectedCalls[i], "url"), "\(name) call[\(i)] url")
                XCTAssertEqual(c.timeoutMs, reqInt(expectedCalls[i], "timeoutMs"), "\(name) call[\(i)] timeoutMs")
            }
        }
    }

    // MARK: - 6) MetricStore.updateWorkoutWeather

    func test_updateWorkoutWeather_updates_existing_rows_and_counts() throws {
        let tz = "Asia/Shanghai"
        let store = try MetricStore(path: ":memory:")
        // 2026-11-30 23:30 UTC → 上海 2026-12-01 07:30
        let ts = 1_796_081_400
        let day = TimeUtil.formatDateInTz(ts, timeZone: tz)
        XCTAssertEqual(day, "2026-12-01")

        let workout = WorkoutRecord(
            startTime: ts,
            endTime: ts + 1800,
            sportKey: "outdoor_running",
            category: "running",
            sportType: 1,
            durationSec: 1800,
            distanceM: 5000,
            calories: 320,
            avgHr: 150,
            maxHr: nil,
            minHr: nil,
            avgPaceSecPerKm: nil,
            maxSpeedKmh: nil,
            steps: nil,
            avgCadence: nil,
            zonesSec: SqlCodec.emptyWorkoutZones,
            elevationGainM: nil,
            elevationLossM: nil,
            aerobicEffect: nil,
            anaerobicEffect: nil,
            recoveryTimeHours: nil,
            avgStrideCm: nil,
            avgGroundContactMs: nil,
            tzOffsetMin: 480,
            weatherTempC: nil,
            weatherHumidityPct: nil,
            weatherDewPointC: nil,
            weatherCityId: nil
        )
        _ = try store.upsertBatch(
            ParsedSyncBatch(
                heartRate: [], restingHr: [], sleep: [], spo2: [], steps: [], calories: [],
                workouts: [workout]
            ),
            timeZone: tz
        )
        let before = store.getWorkoutsByDateRange(day, day)
        XCTAssertEqual(before.count, 1)
        XCTAssertNil(before[0].workout.weatherTempC)

        // 空更新 → 0，不写库。
        XCTAssertEqual(try store.updateWorkoutWeather([]), 0)

        // 命中一行 + 一行不存在的运动 → 只计 1 行。
        let updates = [
            WorkoutWeatherUpdate(
                startTime: ts,
                sportKey: "outdoor_running",
                weatherTempC: 25.4,
                weatherHumidityPct: 78,
                weatherDewPointC: 21.3,
                weatherCityId: "25.0,121.6"
            ),
            WorkoutWeatherUpdate(
                startTime: ts + 999,
                sportKey: "outdoor_running",
                weatherTempC: 10.0,
                weatherHumidityPct: 50,
                weatherDewPointC: 1.0,
                weatherCityId: "25.0,121.6"
            ),
            WorkoutWeatherUpdate(
                startTime: ts,
                sportKey: "outdoor_walking", // sportKey 不匹配 → 不命中
                weatherTempC: 10.0,
                weatherHumidityPct: 50,
                weatherDewPointC: 1.0,
                weatherCityId: "25.0,121.6"
            ),
        ]
        XCTAssertEqual(try store.updateWorkoutWeather(updates), 1)

        let after = store.getWorkoutsByDateRange(day, day)
        XCTAssertEqual(after.count, 1)
        XCTAssertEqual(after[0].workout.weatherTempC ?? 0, 25.4, accuracy: 1e-9)
        XCTAssertEqual(after[0].workout.weatherHumidityPct, 78)
        XCTAssertEqual(after[0].workout.weatherDewPointC ?? 0, 21.3, accuracy: 1e-9)
        XCTAssertEqual(after[0].workout.weatherCityId, "25.0,121.6")
        // 其它字段不受影响。
        XCTAssertEqual(after[0].workout.distanceM ?? 0, 5000, accuracy: 1e-9)
        XCTAssertEqual(after[0].workout.avgHr, 150)

        // 可空字段写回 nil（覆盖旧值）。
        let cleared = try store.updateWorkoutWeather([
            WorkoutWeatherUpdate(
                startTime: ts,
                sportKey: "outdoor_running",
                weatherTempC: 20.0,
                weatherHumidityPct: nil,
                weatherDewPointC: nil,
                weatherCityId: "-33.9,-70.7"
            )
        ])
        XCTAssertEqual(cleared, 1)
        let clearedRows = store.getWorkoutsByDateRange(day, day)
        XCTAssertEqual(clearedRows.count, 1)
        XCTAssertEqual(clearedRows[0].workout.weatherTempC ?? 0, 20.0, accuracy: 1e-9)
        XCTAssertNil(clearedRows[0].workout.weatherHumidityPct)
        XCTAssertNil(clearedRows[0].workout.weatherDewPointC)
        XCTAssertEqual(clearedRows[0].workout.weatherCityId, "-33.9,-70.7")
    }

    // MARK: - 7) 默认 httpGetJson 类型签名 / 样本解析辅助（纯函数）

    func test_parseHourlySamples_and_findNearest_sample() {
        let timeArr: [Any] = [1_000, 4_600, 10_000, NSNull(), 20_000]
        let tempArr: [Any] = [25.04, 26.0, NSNull(), 27.0, "bad"]
        let humArr: [Any] = [120.4, NSNull(), 50, 60, 70]
        let dewArr: [Any] = [-0.05, 12.34, 5.0, 6.0, 7.0]
        let hourly: [String: Any] = [
            "time": timeArr,
            "temperature_2m": tempArr,
            "relative_humidity_2m": humArr,
            "dew_point_2m": dewArr,
        ]
        let payload: [String: Any] = ["hourly": hourly]
        let samples = parseHourlySamples(payload)
        // 保持输入顺序；null 时间 → Number(null)=0 合法；null/字符串温度跳过 → 共 3 条（ts 1000, 4600, 0）。
        XCTAssertEqual(samples.map { $0.ts }, [1000, 4600, 0])
        XCTAssertEqual(samples[0].tempC, 25.0, accuracy: 1e-9) // 25.04 → 25.0
        XCTAssertEqual(samples[0].humidityPct, 100) // 120.4 → 夹取 100
        Golden.assertClose(samples[0].dewPointC, 0, 1e-9, "dew -0.05 → -0") // -0.05 → Math.round(-0.5)= -0
        XCTAssertEqual(samples[1].tempC, 26.0, accuracy: 1e-9)
        XCTAssertNil(samples[1].humidityPct)
        XCTAssertEqual(samples[1].dewPointC ?? 0, 12.3, accuracy: 1e-9) // 12.34 → 12.3
        XCTAssertEqual(samples[2].tempC, 27.0, accuracy: 1e-9)
        XCTAssertEqual(samples[2].humidityPct, 60)
        XCTAssertEqual(samples[2].dewPointC ?? 0, 6.0, accuracy: 1e-9)

        XCTAssertTrue(parseHourlySamples([String: Any]()).isEmpty)
        XCTAssertTrue(parseHourlySamples(nil).isEmpty)
        let badHourlyTemp: [String: Any] = ["time": [1], "temperature_2m": [NSNull()]]
        XCTAssertTrue(parseHourlySamples(["hourly": badHourlyTemp]).isEmpty)
        let badHourlyTime: [String: Any] = ["time": "not-an-array", "temperature_2m": [1.0]]
        XCTAssertTrue(parseHourlySamples(["hourly": badHourlyTime]).isEmpty)

        // 二分查找最近样本；超过 5400s 返回 nil；等距保留较晚样本。
        let sorted = [
            HourlySample(ts: 100, tempC: 1, humidityPct: nil, dewPointC: nil),
            HourlySample(ts: 1000, tempC: 2, humidityPct: nil, dewPointC: nil),
            HourlySample(ts: 2000, tempC: 3, humidityPct: nil, dewPointC: nil),
        ]
        XCTAssertEqual(findNearestHourlySample(sorted, targetTs: 50)?.tempC, 1)
        XCTAssertEqual(findNearestHourlySample(sorted, targetTs: 550)?.tempC, 2) // 等距 450 → 较晚
        XCTAssertNil(findNearestHourlySample(sorted, targetTs: 10000))
        XCTAssertNil(findNearestHourlySample([], targetTs: 100))
    }
}
