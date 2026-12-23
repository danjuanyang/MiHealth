import XCTest
@testable import MiHealthCore

/// M3-1 统计内核一致性测试：与原项目 TypeScript 实现导出的黄金向量逐字段比对。
final class AnalyticsParityTests: XCTestCase {
    // MARK: - 黄金向量结构

    private struct Vectors: Decodable {
        struct RecoverySection: Decodable {
            struct ComputeStatsCase: Decodable {
                var values: [Double]
                var minStd: Double
                var expected: BaselineStats?
            }
            struct CalculateRecoveryCase: Decodable {
                var name: String
                var input: RecoveryInput
                var expected: RecoveryResult
            }
            struct HrvStatusCase: Decodable {
                var name: String
                var recent7d: [Double]
                var baseline60d: [Double]
                var expected: HrvStatusResult
            }
            var computeStats: [ComputeStatsCase]
            var calculateRecovery: [CalculateRecoveryCase]
            var calculateHrvStatus: [HrvStatusCase]
        }

        struct StrainSection: Decodable {
            struct EstimateMaxHrCase: Decodable {
                var age: Double
                var customMaxHr: Double?
                var expected: Int
            }
            struct ResolveMaxHrCase: Decodable {
                var name: String
                var age: Double
                var customMaxHr: Double?
                var workouts: [MaxHrWorkout]
                var expected: Int
            }
            struct ResolveMaxHrForDateCase: Decodable {
                var name: String
                var age: Double
                var customMaxHr: Double?
                var date: String
                var workouts: [MaxHrWorkout]
                var expected: Int
            }
            struct DailyStrainCase: Decodable {
                var name: String
                var samples: [HeartRateSample]
                var options: StrainOptions
                var expected: StrainResult
            }
            var estimateMaxHr: [EstimateMaxHrCase]
            var resolveEffectiveMaxHr: [ResolveMaxHrCase]
            var resolveEffectiveMaxHrForDate: [ResolveMaxHrForDateCase]
            var calculateDailyStrain: [DailyStrainCase]
        }

        struct EnergySection: Decodable {
            struct BmrCase: Decodable {
                var profile: EnergyProfile
                var expected: Int?
            }
            struct FriendVo2Case: Decodable {
                var age: Double
                var sex: BiologicalSex
                var expected: Double
            }
            struct KeytelCase: Decodable {
                var hr: Double
                var weightKg: Double
                var age: Double
                var sex: BiologicalSex
                var vo2Max: Double?
                var expected: Double
            }
            struct HrEnergyCase: Decodable {
                var name: String
                var samples: [HeartRateSample]
                var profile: EnergyProfile
                var restingHr: Double?
                var calibratedVo2Max: Double?
                var sleepIntervals: [TimeIntervalSpan]?
                var dailySteps: Double?
                var nonStepWorkoutIntervals: [TimeIntervalSpan]?
                var expected: HrEnergyResult?
            }
            var calculateBmrKcal: [BmrCase]
            var estimateFriendMedianVo2: [FriendVo2Case]
            var keytelKcalPerMin: [KeytelCase]
            var calculateHrEnergy: [HrEnergyCase]
        }

        struct TravelSection: Decodable {
            struct CircularShiftCase: Decodable {
                var origin: Double
                var current: Double
                var expected: Double
            }
            struct FormatUtcCase: Decodable {
                var offsetMin: Double
                var expected: String
            }
            struct TravelStatusCase: Decodable {
                var name: String
                var dailyOffsets: [DailyTimezoneEntry]
                var effectiveDate: String
                var expected: TravelStatusResult
            }
            var circularTzShiftMin: [CircularShiftCase]
            var formatUtcOffset: [FormatUtcCase]
            var inactive: TravelStatusResult
            var calculateTravelStatus: [TravelStatusCase]
        }

        var recovery: RecoverySection
        var strain: StrainSection
        var energy: EnergySection
        var travel: TravelSection
    }

    private func loadVectors() throws -> Vectors {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("../Golden/analytics_vectors.json")
            .standardizedFileURL
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(Vectors.self, from: data)
    }

    private func assertBaseline(_ actual: BaselineStats?, _ expected: BaselineStats?, _ label: String) {
        guard let expected else {
            XCTAssertNil(actual, label)
            return
        }
        guard let actual else {
            XCTFail("\(label): expected \(expected) but got nil")
            return
        }
        XCTAssertEqual(actual.mean, expected.mean, accuracy: 1e-9, "\(label).mean")
        XCTAssertEqual(actual.std, expected.std, accuracy: 1e-9, "\(label).std")
        XCTAssertEqual(actual.count, expected.count, "\(label).count")
    }

    // MARK: - recovery

    func testComputeStatsParity() throws {
        let vectors = try loadVectors()
        for item in vectors.recovery.computeStats {
            let actual = computeBaselineStats(item.values, minStd: item.minStd)
            assertBaseline(actual, item.expected, "computeStats(n=\(item.values.count), minStd=\(item.minStd))")
        }
    }

    func testCalculateRecoveryParity() throws {
        let vectors = try loadVectors()
        for item in vectors.recovery.calculateRecovery {
            let actual = RecoveryAnalytics.calculateRecovery(item.input)
            let label = "calculateRecovery(\(item.name))"
            XCTAssertEqual(actual.score, item.expected.score, "\(label).score")
            XCTAssertEqual(actual.zone, item.expected.zone, "\(label).zone")
            XCTAssertEqual(actual.calibrating, item.expected.calibrating, "\(label).calibrating")
            XCTAssertEqual(actual.hrvComponent, item.expected.hrvComponent, "\(label).hrvComponent")
            XCTAssertEqual(actual.rhrComponent, item.expected.rhrComponent, "\(label).rhrComponent")
            XCTAssertEqual(actual.sleepComponent, item.expected.sleepComponent, "\(label).sleepComponent")
            assertBaseline(actual.hrvBaseline, item.expected.hrvBaseline, "\(label).hrvBaseline")
            assertBaseline(actual.rhrBaseline, item.expected.rhrBaseline, "\(label).rhrBaseline")
            XCTAssertEqual(actual.hrvDeltaPct, item.expected.hrvDeltaPct, "\(label).hrvDeltaPct")
            if let expected = item.expected.rhrDeltaBpm {
                XCTAssertEqual(actual.rhrDeltaBpm ?? .nan, expected, accuracy: 1e-9, "\(label).rhrDeltaBpm")
            } else {
                XCTAssertNil(actual.rhrDeltaBpm, "\(label).rhrDeltaBpm")
            }
            XCTAssertEqual(actual.spo2Penalty, item.expected.spo2Penalty, "\(label).spo2Penalty")
            XCTAssertEqual(actual.notes, item.expected.notes, "\(label).notes")
        }
    }

    func testCalculateHrvStatusParity() throws {
        let vectors = try loadVectors()
        for item in vectors.recovery.calculateHrvStatus {
            let actual = RecoveryAnalytics.calculateHrvStatus(
                recent7dHrvValues: item.recent7d,
                baseline60dHrvValues: item.baseline60d
            )
            let label = "calculateHrvStatus(\(item.name))"
            XCTAssertEqual(actual.status, item.expected.status, "\(label).status")
            XCTAssertEqual(actual.rolling7dGeoMean, item.expected.rolling7dGeoMean, "\(label).rolling7dGeoMean")
            XCTAssertEqual(actual.baselineGeoMean, item.expected.baselineGeoMean, "\(label).baselineGeoMean")
            if let expected = item.expected.zScore {
                XCTAssertEqual(actual.zScore ?? .nan, expected, accuracy: 1e-9, "\(label).zScore")
            } else {
                XCTAssertNil(actual.zScore, "\(label).zScore")
            }
            XCTAssertEqual(actual.deltaPct, item.expected.deltaPct, "\(label).deltaPct")
            XCTAssertEqual(actual.recent7dCount, item.expected.recent7dCount, "\(label).recent7dCount")
            XCTAssertEqual(actual.baselineCount, item.expected.baselineCount, "\(label).baselineCount")
            XCTAssertEqual(actual.balancedLowMs, item.expected.balancedLowMs, "\(label).balancedLowMs")
            XCTAssertEqual(actual.balancedHighMs, item.expected.balancedHighMs, "\(label).balancedHighMs")
        }
    }

    // MARK: - strain

    func testEstimateMaxHrParity() throws {
        let vectors = try loadVectors()
        for item in vectors.strain.estimateMaxHr {
            XCTAssertEqual(
                StrainAnalytics.estimateMaxHr(age: item.age, customMaxHr: item.customMaxHr),
                item.expected,
                "estimateMaxHr(age=\(item.age), custom=\(item.customMaxHr.map(String.init) ?? "nil"))"
            )
        }
    }

    func testResolveEffectiveMaxHrParity() throws {
        let vectors = try loadVectors()
        for item in vectors.strain.resolveEffectiveMaxHr {
            XCTAssertEqual(
                StrainAnalytics.resolveEffectiveMaxHr(
                    age: item.age,
                    customMaxHr: item.customMaxHr,
                    workouts: item.workouts
                ),
                item.expected,
                "resolveEffectiveMaxHr(\(item.name))"
            )
        }
    }

    func testResolveEffectiveMaxHrForDateParity() throws {
        let vectors = try loadVectors()
        for item in vectors.strain.resolveEffectiveMaxHrForDate {
            XCTAssertEqual(
                StrainAnalytics.resolveEffectiveMaxHrForDate(
                    age: item.age,
                    customMaxHr: item.customMaxHr,
                    workouts: item.workouts,
                    date: item.date
                ),
                item.expected,
                "resolveEffectiveMaxHrForDate(\(item.name))"
            )
        }
    }

    func testCalculateDailyStrainParity() throws {
        let vectors = try loadVectors()
        for item in vectors.strain.calculateDailyStrain {
            let actual = StrainAnalytics.calculateDailyStrain(samples: item.samples, options: item.options)
            let label = "calculateDailyStrain(\(item.name))"
            XCTAssertEqual(actual.strainPct, item.expected.strainPct, "\(label).strainPct")
            XCTAssertEqual(actual.strainIndex, item.expected.strainIndex, accuracy: 1e-9, "\(label).strainIndex")
            XCTAssertEqual(actual.rawTrimp, item.expected.rawTrimp, accuracy: 1e-9, "\(label).rawTrimp")
            XCTAssertEqual(actual.maxHrUsed, item.expected.maxHrUsed, "\(label).maxHrUsed")
            XCTAssertEqual(actual.restingHrUsed, item.expected.restingHrUsed, accuracy: 1e-9, "\(label).restingHrUsed")
            XCTAssertEqual(actual.peakBpm, item.expected.peakBpm, "\(label).peakBpm")
            XCTAssertEqual(actual.avgBpm, item.expected.avgBpm, "\(label).avgBpm")
            XCTAssertEqual(actual.sampleCount, item.expected.sampleCount, "\(label).sampleCount")
            XCTAssertEqual(actual.zones, item.expected.zones, "\(label).zones")
        }
    }

    // MARK: - energy

    func testCalculateBmrKcalParity() throws {
        let vectors = try loadVectors()
        for item in vectors.energy.calculateBmrKcal {
            XCTAssertEqual(
                EnergyAnalytics.calculateBmrKcal(item.profile),
                item.expected,
                "calculateBmrKcal(\(item.profile.sex.rawValue), h=\(item.profile.heightCm.map(String.init) ?? "nil"), w=\(item.profile.weightKg.map(String.init) ?? "nil"))"
            )
        }
    }

    func testEstimateFriendMedianVo2Parity() throws {
        let vectors = try loadVectors()
        for item in vectors.energy.estimateFriendMedianVo2 {
            XCTAssertEqual(
                EnergyAnalytics.estimateFriendMedianVo2(age: item.age, sex: item.sex),
                item.expected,
                accuracy: 1e-9,
                "estimateFriendMedianVo2(age=\(item.age), sex=\(item.sex.rawValue))"
            )
        }
    }

    func testKeytelKcalPerMinParity() throws {
        let vectors = try loadVectors()
        for item in vectors.energy.keytelKcalPerMin {
            XCTAssertEqual(
                EnergyAnalytics.keytelKcalPerMin(
                    hr: item.hr,
                    weightKg: item.weightKg,
                    age: item.age,
                    sex: item.sex,
                    vo2Max: item.vo2Max
                ),
                item.expected,
                accuracy: 1e-9,
                "keytelKcalPerMin(hr=\(item.hr), vo2=\(item.vo2Max.map(String.init) ?? "nil"))"
            )
        }
    }

    func testCalculateHrEnergyParity() throws {
        let vectors = try loadVectors()
        for item in vectors.energy.calculateHrEnergy {
            let actual = EnergyAnalytics.calculateHrEnergy(
                samples: item.samples,
                profile: item.profile,
                restingHr: item.restingHr,
                calibratedVo2Max: item.calibratedVo2Max,
                sleepIntervals: item.sleepIntervals,
                dailySteps: item.dailySteps,
                nonStepWorkoutIntervals: item.nonStepWorkoutIntervals
            )
            let label = "calculateHrEnergy(\(item.name))"
            guard let expected = item.expected else {
                XCTAssertNil(actual, label)
                continue
            }
            guard let actual else {
                XCTFail("\(label): expected \(expected) but got nil")
                continue
            }
            XCTAssertEqual(actual.activeKcal, expected.activeKcal, "\(label).activeKcal")
            XCTAssertEqual(actual.neatKcal, expected.neatKcal, "\(label).neatKcal")
            XCTAssertEqual(actual.activeMinutes, expected.activeMinutes, "\(label).activeMinutes")
            XCTAssertEqual(actual.coverageMinutes, expected.coverageMinutes, "\(label).coverageMinutes")
            XCTAssertEqual(actual.flexHr, expected.flexHr, "\(label).flexHr")
        }
    }

    // MARK: - travel

    func testCircularTzShiftMinParity() throws {
        let vectors = try loadVectors()
        for item in vectors.travel.circularTzShiftMin {
            XCTAssertEqual(
                TravelAnalytics.circularTzShiftMin(originOffsetMin: item.origin, currentOffsetMin: item.current),
                item.expected,
                accuracy: 1e-9,
                "circularTzShiftMin(\(item.origin) -> \(item.current))"
            )
        }
    }

    func testFormatUtcOffsetParity() throws {
        let vectors = try loadVectors()
        for item in vectors.travel.formatUtcOffset {
            XCTAssertEqual(
                TravelAnalytics.formatUtcOffset(item.offsetMin),
                item.expected,
                "formatUtcOffset(\(item.offsetMin))"
            )
        }
    }

    func testCreateInactiveTravelStatusParity() throws {
        let vectors = try loadVectors()
        XCTAssertEqual(TravelAnalytics.createInactiveTravelStatus(), vectors.travel.inactive)
    }

    func testCalculateTravelStatusParity() throws {
        let vectors = try loadVectors()
        for item in vectors.travel.calculateTravelStatus {
            let actual = TravelAnalytics.calculateTravelStatus(
                dailyOffsets: item.dailyOffsets,
                effectiveDate: item.effectiveDate
            )
            XCTAssertEqual(actual, item.expected, "calculateTravelStatus(\(item.name))")
        }
    }

    // MARK: - 日期工具

    func testIsoDateToUtcDayNumber() {
        XCTAssertEqual(TravelAnalytics.isoDateToUtcDayNumber("1970-01-01"), 0)
        XCTAssertEqual(TravelAnalytics.isoDateToUtcDayNumber("1970-01-02"), 1)
        XCTAssertEqual(TravelAnalytics.isoDateToUtcDayNumber("1969-12-31"), -1)
        XCTAssertEqual(TravelAnalytics.isoDateToUtcDayNumber("2000-03-01"), 11017)
        XCTAssertEqual(TravelAnalytics.isoDateToUtcDayNumber("2024-02-29"), 19782)
        // JS Date.UTC 语义：0–99 年映射到 1900+year
        XCTAssertEqual(TravelAnalytics.isoDateToUtcDayNumber("0050-01-01"), TravelAnalytics.isoDateToUtcDayNumber("1950-01-01"))
        // 月份/日期溢出自动进位
        XCTAssertEqual(TravelAnalytics.isoDateToUtcDayNumber("2026-13-01"), TravelAnalytics.isoDateToUtcDayNumber("2027-01-01"))
        XCTAssertEqual(TravelAnalytics.isoDateToUtcDayNumber("2026-01-32"), TravelAnalytics.isoDateToUtcDayNumber("2026-02-01"))
        XCTAssertEqual(TravelAnalytics.isoDateToUtcDayNumber("2026-03-00"), TravelAnalytics.isoDateToUtcDayNumber("2026-02-28"))
        // 非法格式
        XCTAssertNil(TravelAnalytics.isoDateToUtcDayNumber(""))
        XCTAssertNil(TravelAnalytics.isoDateToUtcDayNumber("2026-1-1"))
        XCTAssertNil(TravelAnalytics.isoDateToUtcDayNumber("2026-12-234"))
        XCTAssertNil(TravelAnalytics.isoDateToUtcDayNumber("2026-12-23-01"))
        XCTAssertNil(TravelAnalytics.isoDateToUtcDayNumber("+026-12-23"))
    }

    func testIsoDateDiffDays() {
        XCTAssertEqual(TravelAnalytics.isoDateDiffDays(from: "2026-12-21", to: "2026-12-23"), 2)
        XCTAssertEqual(TravelAnalytics.isoDateDiffDays(from: "2026-12-23", to: "2026-12-21"), -2)
        XCTAssertEqual(TravelAnalytics.isoDateDiffDays(from: "2026-12-23", to: "2026-12-23"), 0)
        XCTAssertNil(TravelAnalytics.isoDateDiffDays(from: "bad", to: "2026-12-23"))
    }
}
