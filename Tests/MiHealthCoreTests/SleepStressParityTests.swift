import XCTest
@testable import MiHealthCore

/// M3-2 统计内核一致性测试：与原项目 TypeScript 实现导出的黄金向量逐字段比对。
final class SleepStressParityTests: XCTestCase {
    // MARK: - 黄金向量结构

    private struct Vectors: Decodable {
        struct SleepSection: Decodable {
            struct DedupeCase: Decodable {
                var name: String
                var rows: [StoredSleepRow]
                var expected: [StoredSleepRow]
            }
            struct GroupCase: Decodable {
                var name: String
                var rows: [StoredSleepRow]
                var expected: [[StoredSleepRow]]
            }
            struct NeedCase: Decodable {
                var baseNeedMin: Int
                var priorSleepDeficitMin: Double
                var priorStrainPct: Double
                var expected: Int
            }
            struct ClipCase: Decodable {
                var name: String
                var rows: [StoredSleepRow]
                var expected: Int
            }
            struct BreathCase: Decodable {
                var name: String
                var breathRate: Double?
                var breathQuality: Int?
                var baseline: [Double]
                var expected: BreathEvaluation
            }
            struct RegularityCase: Decodable {
                var name: String
                var nights: [SleepRegularityNight]
                var timeZone: String
                var expected: SleepRegularityResult?
            }
            struct HrDipCase: Decodable {
                var name: String
                var samples: [HeartRateSample]
                var sleepStartSec: Int
                var sleepEndSec: Int
                var expected: OvernightHrDipResult?
            }
            struct AnalysisCase: Decodable {
                var name: String
                var sessions: [StoredSleepRow]
                var baseNeedMin: Int
                var priorSleepDeficitMin: Double
                var priorStrainPct: Double
                var expected: SleepAnalysisResult
            }

            var dedupeStoredSleepRows: [DedupeCase]
            var groupSleepEpisodes: [GroupCase]
            var calculateSleepNeed: [NeedCase]
            var clipOverlappingDurationMin: [ClipCase]
            var evaluateBreathStatus: [BreathCase]
            var calculateSleepRegularity: [RegularityCase]
            var calculateOvernightHrDip: [HrDipCase]
            var calculateSleepAnalysis: [AnalysisCase]
        }

        struct StressSection: Decodable {
            struct ClassifyCase: Decodable {
                var score: Int
                var expected: StressLevel
            }
            struct DeriveCase: Decodable {
                var name: String
                var input: AutonomicStressInput
                var expected: DerivedAutonomicStressResult
            }
            struct DailyCase: Decodable {
                var name: String
                var samples: [StressSample]
                var sleepIntervals: [TimeIntervalSpan]
                var options: CalculateDailyStressOptions
                var expected: StressAnalysisResult
            }
            struct DownsampleCase: Decodable {
                var name: String
                var samples: [StressSample]
                var maxPoints: Int
                var sleepIntervals: [TimeIntervalSpan]
                var expected: [StressPoint]
            }
            struct ResolveCase: Decodable {
                var name: String
                var input: ResolveDailyStressInput
                var expected: ResolvedDailyStress
            }
            struct CorrelationCase: Decodable {
                var name: String
                var days: [StressHrvDay]
                var expected: StressHrvCorrelation?
            }

            var classifyStressLevel: [ClassifyCase]
            var deriveAutonomicStressSamples: [DeriveCase]
            var calculateDailyStress: [DailyCase]
            var downsampleStress: [DownsampleCase]
            var resolveDailyStress: [ResolveCase]
            var calculateStressHrvCorrelation: [CorrelationCase]
        }

        var sleep: SleepSection
        var stress: StressSection
    }

    private func loadVectors() throws -> Vectors {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("../Golden/sleep_stress_vectors.json")
            .standardizedFileURL
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(Vectors.self, from: data)
    }

    // MARK: - sleep

    func testDedupeStoredSleepRowsParity() throws {
        let vectors = try loadVectors()
        for item in vectors.sleep.dedupeStoredSleepRows {
            let actual = SleepAnalytics.dedupeStoredSleepRows(item.rows)
            XCTAssertEqual(actual, item.expected, "dedupeStoredSleepRows(\(item.name))")
        }
    }

    func testGroupSleepEpisodesParity() throws {
        let vectors = try loadVectors()
        for item in vectors.sleep.groupSleepEpisodes {
            let actual = SleepAnalytics.groupSleepEpisodes(item.rows)
            XCTAssertEqual(actual, item.expected, "groupSleepEpisodes(\(item.name))")
        }
    }

    func testCalculateSleepNeedParity() throws {
        let vectors = try loadVectors()
        for item in vectors.sleep.calculateSleepNeed {
            let actual = SleepAnalytics.calculateSleepNeed(
                baseNeedMin: item.baseNeedMin,
                priorSleepDeficitMin: item.priorSleepDeficitMin,
                priorStrainPct: item.priorStrainPct
            )
            let label = "calculateSleepNeed(base=\(item.baseNeedMin), deficit=\(item.priorSleepDeficitMin), strain=\(item.priorStrainPct))"
            XCTAssertEqual(actual, item.expected, label)
        }
    }

    func testClipOverlappingDurationMinParity() throws {
        let vectors = try loadVectors()
        for item in vectors.sleep.clipOverlappingDurationMin {
            let actual = SleepAnalytics.clipOverlappingDurationMin(item.rows)
            XCTAssertEqual(actual, item.expected, "clipOverlappingDurationMin(\(item.name))")
        }
    }

    func testEvaluateBreathStatusParity() throws {
        let vectors = try loadVectors()
        for item in vectors.sleep.evaluateBreathStatus {
            let actual = SleepAnalytics.evaluateBreathStatus(
                item.breathRate,
                item.breathQuality,
                baselineBreathRates: item.baseline
            )
            XCTAssertEqual(actual, item.expected, "evaluateBreathStatus(\(item.name))")
        }
    }

    func testCalculateSleepRegularityParity() throws {
        let vectors = try loadVectors()
        for item in vectors.sleep.calculateSleepRegularity {
            let actual = SleepAnalytics.calculateSleepRegularity(
                overnightNights: item.nights,
                timeZone: item.timeZone
            )
            XCTAssertEqual(actual, item.expected, "calculateSleepRegularity(\(item.name))")
        }
    }

    func testCalculateOvernightHrDipParity() throws {
        let vectors = try loadVectors()
        for item in vectors.sleep.calculateOvernightHrDip {
            let actual = SleepAnalytics.calculateOvernightHrDip(
                hrSamples: item.samples,
                sleepStartSec: item.sleepStartSec,
                sleepEndSec: item.sleepEndSec
            )
            XCTAssertEqual(actual, item.expected, "calculateOvernightHrDip(\(item.name))")
        }
    }

    func testCalculateSleepAnalysisParity() throws {
        let vectors = try loadVectors()
        for item in vectors.sleep.calculateSleepAnalysis {
            let actual = SleepAnalytics.calculateSleepAnalysis(
                item.sessions,
                baseNeedMin: item.baseNeedMin,
                priorSleepDeficitMin: item.priorSleepDeficitMin,
                priorStrainPct: item.priorStrainPct
            )
            XCTAssertEqual(actual, item.expected, "calculateSleepAnalysis(\(item.name))")
        }
    }

    // MARK: - stress

    func testClassifyStressLevelParity() throws {
        let vectors = try loadVectors()
        for item in vectors.stress.classifyStressLevel {
            let actual = StressAnalytics.classifyStressLevel(item.score)
            XCTAssertEqual(actual, item.expected, "classifyStressLevel(\(item.score))")
        }
    }

    func testDeriveAutonomicStressSamplesParity() throws {
        let vectors = try loadVectors()
        for item in vectors.stress.deriveAutonomicStressSamples {
            let actual = StressAnalytics.deriveAutonomicStressSamples(item.input)
            let label = "deriveAutonomicStressSamples(\(item.name))"
            XCTAssertEqual(actual.binMinutes, item.expected.binMinutes, "\(label).binMinutes")
            XCTAssertEqual(actual.samples, item.expected.samples, "\(label).samples")
        }
    }

    func testCalculateDailyStressParity() throws {
        let vectors = try loadVectors()
        for item in vectors.stress.calculateDailyStress {
            let actual = StressAnalytics.calculateDailyStress(
                item.samples,
                sleepIntervals: item.sleepIntervals,
                options: item.options
            )
            XCTAssertEqual(actual, item.expected, "calculateDailyStress(\(item.name))")
        }
    }

    func testDownsampleStressParity() throws {
        let vectors = try loadVectors()
        for item in vectors.stress.downsampleStress {
            let actual = StressAnalytics.downsampleStress(
                item.samples,
                maxPoints: item.maxPoints,
                sleepIntervals: item.sleepIntervals
            )
            XCTAssertEqual(actual, item.expected, "downsampleStress(\(item.name))")
        }
    }

    func testResolveDailyStressParity() throws {
        let vectors = try loadVectors()
        for item in vectors.stress.resolveDailyStress {
            let actual = StressAnalytics.resolveDailyStress(item.input)
            let label = "resolveDailyStress(\(item.name))"
            XCTAssertEqual(actual.stress, item.expected.stress, "\(label).stress")
            XCTAssertEqual(actual.series, item.expected.series, "\(label).series")
        }
    }

    func testCalculateStressHrvCorrelationParity() throws {
        let vectors = try loadVectors()
        for item in vectors.stress.calculateStressHrvCorrelation {
            let actual = StressAnalytics.calculateStressHrvCorrelation(days: item.days)
            XCTAssertEqual(actual, item.expected, "calculateStressHrvCorrelation(\(item.name))")
        }
    }
}
