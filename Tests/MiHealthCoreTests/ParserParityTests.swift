import XCTest
@testable import MiHealthCore

/// 解析器 / 去重 / 机型的一致性测试。
///
/// 期望值由 `tools/export-parser-vectors.mjs` 直接从原项目 TypeScript 实现导出，
/// 因此这里比对的是「Swift 原生实现 vs 原版 TS 实现」的真实输出，而不是自证。
final class ParserParityTests: XCTestCase {
    private struct TzCase: Decodable {
        var zoneOffsetSec: Double?
        var tzIn15Min: Double?
        var expected: Int?
    }

    private struct EntryCase<T: Decodable>: Decodable {
        var entries: [RawFitnessEntry]
        var expected: [T]
    }

    private struct TzEntryCase<T: Decodable>: Decodable {
        var timeZone: String
        var entries: [RawFitnessEntry]
        var expected: [T]
    }

    private struct SportCase: Decodable {
        var records: [RawSportRecord]
        var expected: [WorkoutRecord]
    }

    private struct DedupeSleepCase: Decodable {
        var input: [SleepSession]
        var expected: [SleepSession]
    }

    private struct StringCase: Decodable {
        var raw: String?
        var expected: String?
    }

    private struct PrimaryCase: Decodable {
        var sources: [RawMiSourceEntry]
        var expected: String?
    }

    private struct DeviceModelsCase: Decodable {
        var sanitize: [StringCase]
        var primary: PrimaryCase
        var resolve: [StringCase]
    }

    private struct Vectors: Decodable {
        var normalizeTzOffsetMin: [TzCase]
        var heartRate: EntryCase<HeartRateSample>
        var restingHr: TzEntryCase<RestingHrSample>
        var sleep: EntryCase<SleepSession>
        var spo2: EntryCase<SpO2Sample>
        var stress: EntryCase<StressSample>
        var steps: TzEntryCase<StepsRecord>
        var calories: TzEntryCase<CaloriesRecord>
        var sport: SportCase
        var dedupeSleep: DedupeSleepCase
        var deviceModels: DeviceModelsCase
    }

    private func loadVectors() throws -> Vectors {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("../Golden/parser_vectors.json")
            .standardizedFileURL
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(Vectors.self, from: data)
    }

    func testNormalizeTzOffsetMinParity() throws {
        let vectors = try loadVectors()
        for item in vectors.normalizeTzOffsetMin {
            let actual = MiParsers.normalizeTzOffsetMin(
                zoneOffsetSec: item.zoneOffsetSec,
                tzIn15Min: item.tzIn15Min
            )
            let secText = item.zoneOffsetSec.map { String($0) } ?? "nil"
            let quarterText = item.tzIn15Min.map { String($0) } ?? "nil"
            XCTAssertEqual(actual, item.expected, "zoneOffsetSec=\(secText) tzIn15Min=\(quarterText)")
        }
    }

    func testHeartRateParity() throws {
        let vectors = try loadVectors()
        let actual = MiParsers.parseHeartRateSamples(vectors.heartRate.entries)
        XCTAssertEqual(actual, vectors.heartRate.expected)
    }

    func testRestingHeartRateParity() throws {
        let vectors = try loadVectors()
        let actual = MiParsers.parseRestingHeartRateSamples(
            vectors.restingHr.entries,
            timeZone: vectors.restingHr.timeZone
        )
        XCTAssertEqual(actual, vectors.restingHr.expected)
    }

    func testSleepParity() throws {
        let vectors = try loadVectors()
        let actual = MiParsers.parseSleepSessions(vectors.sleep.entries)
        XCTAssertEqual(actual.count, vectors.sleep.expected.count)
        for (index, expected) in vectors.sleep.expected.enumerated() where index < actual.count {
            XCTAssertEqual(actual[index], expected, "sleep[\(index)]")
        }
    }

    func testSpO2Parity() throws {
        let vectors = try loadVectors()
        XCTAssertEqual(MiParsers.parseSpO2Samples(vectors.spo2.entries), vectors.spo2.expected)
    }

    func testStressParity() throws {
        let vectors = try loadVectors()
        XCTAssertEqual(MiParsers.parseStressSamples(vectors.stress.entries), vectors.stress.expected)
    }

    func testStepsParity() throws {
        let vectors = try loadVectors()
        let actual = MiParsers.parseStepsRecords(vectors.steps.entries, timeZone: vectors.steps.timeZone)
        XCTAssertEqual(actual, vectors.steps.expected)
    }

    func testCaloriesParity() throws {
        let vectors = try loadVectors()
        let actual = MiParsers.parseCaloriesRecords(vectors.calories.entries, timeZone: vectors.calories.timeZone)
        XCTAssertEqual(actual, vectors.calories.expected)
    }

    func testSportParity() throws {
        let vectors = try loadVectors()
        let actual = MiParsers.parseSportRecords(vectors.sport.records)
        XCTAssertEqual(actual.count, vectors.sport.expected.count)
        for (index, expected) in vectors.sport.expected.enumerated() where index < actual.count {
            XCTAssertEqual(actual[index], expected, "workout[\(index)]")
        }
    }

    func testDedupeSleepParity() throws {
        let vectors = try loadVectors()
        let actual = dedupeSleepRecords(vectors.dedupeSleep.input)
        XCTAssertEqual(actual.count, vectors.dedupeSleep.expected.count)
        for (index, expected) in vectors.dedupeSleep.expected.enumerated() where index < actual.count {
            XCTAssertEqual(actual[index], expected, "dedupe[\(index)]")
        }
    }

    func testDeviceModelParity() throws {
        let vectors = try loadVectors()
        for item in vectors.deviceModels.sanitize {
            let rawText = item.raw ?? "nil"
            XCTAssertEqual(sanitizeDeviceModel(item.raw), item.expected, "sanitize(\(rawText))")
        }
        XCTAssertEqual(
            parsePrimaryWearableModel(vectors.deviceModels.primary.sources),
            vectors.deviceModels.primary.expected
        )
        for item in vectors.deviceModels.resolve {
            let rawText = item.raw ?? "nil"
            XCTAssertEqual(resolveWearableModelName(item.raw), item.expected, "resolve(\(rawText))")
        }
    }

    func testJsMathAndStableSortSemantics() {
        // JS Math.round 向 +∞ 舍入，Swift rounded() 远离零舍入。
        XCTAssertEqual(JsMath.roundInt(2.5), 3)
        XCTAssertEqual(JsMath.roundInt(-2.5), -2)
        XCTAssertEqual(JsMath.roundInt(45.36 * 10), 454)
        XCTAssertEqual(JsMath.round1(41.25), 41.3)
        XCTAssertEqual(JsMath.floorInt(-1.2), -2)

        let items = [("b", 1), ("a", 2), ("c", 1), ("d", 0)]
        let sorted = items.stableSorted { $0.1 < $1.1 }
        XCTAssertEqual(sorted.map { $0.0 }, ["d", "b", "c", "a"])
    }
}
