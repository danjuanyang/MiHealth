import XCTest
@testable import MiHealth

/// Compares Swift ports against golden outputs exported from miband-pulse v0.2.7 core.
final class AnalyticsGoldenTests: XCTestCase {
    private struct GoldenFile: Decodable { let version: String; let cases: [GoldenCase] }
    private struct GoldenCase: Decodable { let name: String; let input: CaseInput; let expected: CaseExpected }

    private struct CaseInput: Decodable {
        let hrvMs: Double?
        let restingHrBpm: Double?
        let sleepScore: Double?
        let spo2Avg: Double?
        let baselineHrvValues: [Double]
        let baselineRhrValues: [Double]
        let sleepRows: [SleepRowJSON]
        let baseNeedMin: Int
        let priorSleepDeficitMin: Int
        let hrSamples: [HRJSON]
        let strainOptions: StrainOptionsJSON
        let loadEntries: [LoadJSON]
    }
    private struct SleepRowJSON: Decodable {
        let date: String
        let startTime: Int
        let endTime: Int
        let inBedStartTs: Int?
        let durationMin: Int
        let deepMin: Int
        let lightMin: Int
        let remMin: Int
        let awakeMin: Int
        let efficiency: Int
        let stages: [StageJSON]
        let avgHrvMs: Double?
        let avgHr: Double?
        let breathRate: Double?
        let tzOffsetMin: Int?
    }
    private struct StageJSON: Decodable { let startTime: Int; let endTime: Int; let stage: Int }
    private struct HRJSON: Decodable { let timestamp: Int; let bpm: Int }
    private struct StrainOptionsJSON: Decodable { let age: Int; let sex: String; let restingHr: Double? }
    private struct LoadJSON: Decodable {
        let date: String
        let rawTrimp: Double
        let strainPct: Double
        let aerobicMin: Double
        let hasHrData: Bool
        let isPartialDay: Bool?
    }

    private struct CaseExpected: Decodable {
        let statsHrv: StatsJSON?
        let statsRhr: StatsJSON?
        let estimateMaxHr: Int
        let bmrKcal: Int?
        let recovery: RecoveryJSON
        let strain: StrainJSON
        let sleep: SleepJSON
        let trainingLoad: LoadSummaryJSON
        let targetStrain: TargetJSON
    }
    private struct StatsJSON: Decodable { let mean: Double; let std: Double; let count: Int }
    private struct RecoveryJSON: Decodable {
        let score: Int?; let zone: String; let hrvComponent: Int?; let rhrComponent: Int?
        let spo2Penalty: Int; let hrvDeltaPct: Int?; let rhrDeltaBpm: Double?
    }
    private struct StrainJSON: Decodable {
        let strainPct: Int; let strainIndex: Double; let rawTrimp: Double; let sampleCount: Int
    }
    private struct SleepJSON: Decodable {
        let score: Int?; let sleepNeedMin: Int; let durationMin: Int; let efficiency: Int; let debtMin: Int
    }
    private struct LoadSummaryJSON: Decodable {
        let acuteTrimp7d: Double; let chronicTrimp28d: Double; let acwr: Double?; let status: String
    }
    private struct TargetJSON: Decodable { let minPct: Double; let maxPct: Double; let adviceCode: String }

    private func loadGolden() throws -> GoldenFile {
        let url = Bundle(for: AnalyticsGoldenTests.self).url(forResource: "golden", withExtension: "json", subdirectory: "Fixtures")
            ?? Bundle.main.url(forResource: "golden", withExtension: "json")
        guard let u = url else { throw NSError(domain: "AnalyticsGoldenTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "golden.json not found"]) }
        return try JSONDecoder().decode(GoldenFile.self, from: Data(contentsOf: u))
    }

    private func assertClose(_ actual: Double?, _ expected: Double?, _ label: String, accuracy: Double = 1e-6) {
        switch (actual, expected) {
        case (nil, nil): return
        case let (a?, e?): XCTAssertEqual(a, e, accuracy: accuracy, label)
        default: XCTFail("\(label): expected \(String(describing: expected)), got \(String(describing: actual))")
        }
    }

    func testGoldenCases() throws {
        let golden = try loadGolden()
        XCTAssertEqual(golden.version, "miband-pulse-0.2.7")
        let profile = UserProfile(age: 32, sex: "male", heightCm: 175, weightKg: 70)
        var caseCount = 0

        for c in golden.cases {
            let inp = c.input
            let exp = c.expected
            let localSleep = inp.sleepRows.map { r in
                LocalSleepRow(
                    date: r.date, startTime: r.startTime, endTime: r.endTime,
                    durationMin: r.durationMin, deepMin: r.deepMin, lightMin: r.lightMin,
                    remMin: r.remMin, awakeMin: r.awakeMin, efficiency: r.efficiency,
                    stages: r.stages.map { LocalSleepStage(startTime: $0.startTime, endTime: $0.endTime, stage: $0.stage) },
                    avgHrvMs: r.avgHrvMs, avgHr: r.avgHr, breathRate: r.breathRate,
                    tzOffsetMin: r.tzOffsetMin, inBedStartTs: r.inBedStartTs
                )
            }
            let statsHrv = Baseline.computeStats(inp.baselineHrvValues, minStd: 0.12)
            let statsRhr = Baseline.computeStats(inp.baselineRhrValues, minStd: 2.5)
            assertClose(statsHrv?.mean, exp.statsHrv?.mean, "\(c.name) statsHrv.mean")
            assertClose(statsHrv?.std, exp.statsHrv?.std, "\(c.name) statsHrv.std")
            assertClose(statsRhr?.mean, exp.statsRhr?.mean, "\(c.name) statsRhr.mean")
            assertClose(statsRhr?.std, exp.statsRhr?.std, "\(c.name) statsRhr.std")
            XCTAssertEqual(Baseline.estimateMaxHr(age: profile.age), exp.estimateMaxHr)
            XCTAssertEqual(Baseline.bmrKcal(profile: profile), exp.bmrKcal)

            let strain = StrainEngine.calculate(
                samples: inp.hrSamples.map { ($0.timestamp, $0.bpm) },
                age: inp.strainOptions.age, sex: inp.strainOptions.sex,
                customMaxHr: nil, restingHr: inp.strainOptions.restingHr
            )
            let sleep = SleepEngine.calculate(
                sessions: localSleep, baseNeedMin: inp.baseNeedMin,
                priorSleepDeficitMin: inp.priorSleepDeficitMin, priorStrainPct: Double(strain.strainPct)
            )
            let recovery = RecoveryEngine.calculate(
                hrvMs: inp.hrvMs, restingHrBpm: inp.restingHrBpm, sleepScore: inp.sleepScore,
                spo2Avg: inp.spo2Avg, baselineHrvValues: inp.baselineHrvValues,
                baselineRhrValues: inp.baselineRhrValues
            )
            let load = TrainingLoadEngine.calculate(inp.loadEntries.map {
                DailyLoadEntry(date: $0.date, rawTrimp: $0.rawTrimp, strainPct: $0.strainPct,
                               aerobicMin: $0.aerobicMin, hasHrData: $0.hasHrData,
                               isPartialDay: $0.isPartialDay ?? false)
            })
            let target = TrainingLoadEngine.targetStrain(
                recoveryScore: recovery.score, recoveryZone: recovery.zone,
                currentStrainPct: Double(strain.strainPct), trainingLoad: load
            )

            XCTAssertEqual(recovery.score, exp.recovery.score, "\(c.name) recovery.score")
            XCTAssertEqual(recovery.zone.rawValue, exp.recovery.zone, "\(c.name) recovery.zone")
            XCTAssertEqual(recovery.hrvComponent, exp.recovery.hrvComponent, "\(c.name) recovery.hrvComponent")
            XCTAssertEqual(recovery.rhrComponent, exp.recovery.rhrComponent, "\(c.name) recovery.rhrComponent")
            XCTAssertEqual(recovery.spo2Penalty, exp.recovery.spo2Penalty, "\(c.name) recovery.spo2Penalty")
            assertClose(recovery.hrvDeltaPct.map(Double.init), exp.recovery.hrvDeltaPct.map(Double.init), "\(c.name) hrvDeltaPct")
            assertClose(recovery.rhrDeltaBpm, exp.recovery.rhrDeltaBpm, "\(c.name) rhrDeltaBpm")

            XCTAssertEqual(strain.strainPct, exp.strain.strainPct, "\(c.name) strain.strainPct")
            assertClose(strain.strainIndex, exp.strain.strainIndex, "\(c.name) strain.strainIndex")
            assertClose(strain.rawTrimp, exp.strain.rawTrimp, "\(c.name) strain.rawTrimp")
            XCTAssertEqual(strain.sampleCount, exp.strain.sampleCount, "\(c.name) strain.sampleCount")

            XCTAssertEqual(sleep.score, exp.sleep.score, "\(c.name) sleep.score")
            XCTAssertEqual(sleep.sleepNeedMin, exp.sleep.sleepNeedMin, "\(c.name) sleep.sleepNeedMin")
            XCTAssertEqual(sleep.durationMin, exp.sleep.durationMin, "\(c.name) sleep.durationMin")
            XCTAssertEqual(sleep.efficiency, exp.sleep.efficiency, "\(c.name) sleep.efficiency")
            XCTAssertEqual(sleep.debtMin, exp.sleep.debtMin, "\(c.name) sleep.debtMin")

            assertClose(load.acuteTrimp7d, exp.trainingLoad.acuteTrimp7d, "\(c.name) acuteTrimp7d")
            assertClose(load.chronicTrimp28d, exp.trainingLoad.chronicTrimp28d, "\(c.name) chronicTrimp28d")
            assertClose(load.acwr, exp.trainingLoad.acwr, "\(c.name) acwr")
            XCTAssertEqual(load.status.rawValue, exp.trainingLoad.status, "\(c.name) status")
            assertClose(target.minPct, exp.targetStrain.minPct, "\(c.name) target.minPct")
            assertClose(target.maxPct, exp.targetStrain.maxPct, "\(c.name) target.maxPct")
            XCTAssertEqual(target.adviceCode.rawValue, exp.targetStrain.adviceCode, "\(c.name) adviceCode")
            caseCount += 1
        }
        XCTAssertEqual(caseCount, 3)
    }
}
