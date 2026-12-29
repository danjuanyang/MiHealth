import Foundation
import CoreFoundation
import CoreGraphics
import UIKit
import XCTest
@testable import MiHealth

/// 任务 18：报告构建（日报 / 周报 / 要点）与 PDF 渲染测试。
@MainActor
final class ReportServiceTests: XCTestCase {
    private let tz = "Asia/Taipei"
    /// 2026-06-15 10:30:00 UTC = 2026-06-15 18:30 Asia/Taipei
    private let fixedNow = 1_781_519_400
    private let date = "2026-06-15"
    /// 2026-06-14 23:30 Asia/Taipei（睡眠开始）
    private let sleepStart = 1_781_451_000
    /// 2026-06-15 07:30 Asia/Taipei（睡眠结束，8 小时）
    private let sleepEnd = 1_781_479_800
    /// 2026-06-15 08:00 Asia/Taipei
    private let morningTs = 1_781_481_600
    /// 2026-06-15 12:00 Asia/Taipei
    private let noonTs = 1_781_496_000

    private let pdfMagic = Data([0x25, 0x50, 0x44, 0x46]) // "%PDF"

    // MARK: - 测试数据辅助

    private func makeSleep(
        start: Int,
        end: Int,
        durationMin: Int,
        deepMin: Int,
        lightMin: Int,
        remMin: Int,
        awakeMin: Int,
        efficiency: Int = 92,
        avgHrvMs: Double? = nil,
        minHrvMs: Double? = nil,
        maxHrvMs: Double? = nil,
        avgHr: Int? = nil
    ) -> SleepSession {
        SleepSession(
            startTime: start,
            endTime: end,
            inBedStart: start,
            inBedEnd: end,
            inBedStartTs: nil,
            inBedEndTs: nil,
            durationMin: durationMin,
            deepMin: deepMin,
            lightMin: lightMin,
            remMin: remMin,
            awakeMin: awakeMin,
            efficiency: efficiency,
            stages: [],
            avgHrvMs: avgHrvMs,
            minHrvMs: minHrvMs,
            maxHrvMs: maxHrvMs,
            hrvAnalysisTimeSec: 12_000,
            avgHr: avgHr,
            breathRate: nil,
            breathQuality: nil,
            tzIn15Min: nil,
            tzOffsetMin: nil
        )
    }

    /// 写入一天完整数据（睡眠 8h + HRV + RHR + 步数 + 热量 + 心率 + 夜间血氧 + 压力）。
    private func makeDayBatch() -> ParsedSyncBatch {
        var heartRate: [HeartRateSample] = []
        for hour in 8...18 {
            heartRate.append(HeartRateSample(
                timestamp: morningTs + (hour - 8) * 3600,
                bpm: 64 + (hour % 5) * 3,
                source: "heart_rate",
                tzOffsetMin: nil
            ))
        }
        return ParsedSyncBatch(
            heartRate: heartRate,
            restingHr: [
                RestingHrSample(timestamp: morningTs, date: date, bpm: 52, tzOffsetMin: nil),
            ],
            sleep: [
                makeSleep(
                    start: sleepStart,
                    end: sleepEnd,
                    durationMin: 480,
                    deepMin: 110,
                    lightMin: 270,
                    remMin: 100,
                    awakeMin: 0,
                    avgHrvMs: 55,
                    minHrvMs: 40,
                    maxHrvMs: 70,
                    avgHr: 57
                ),
            ],
            spo2: [
                SpO2Sample(timestamp: sleepStart + 3600, value: 97, tzOffsetMin: nil),
                SpO2Sample(timestamp: sleepStart + 7200, value: 96, tzOffsetMin: nil),
                SpO2Sample(timestamp: sleepStart + 10800, value: 98, tzOffsetMin: nil),
                SpO2Sample(timestamp: noonTs, value: 97, tzOffsetMin: nil),
            ],
            steps: [
                StepsRecord(timestamp: noonTs, steps: 8500, tzOffsetMin: nil),
            ],
            calories: [
                CaloriesRecord(timestamp: noonTs, calories: 420, tzOffsetMin: nil),
            ],
            workouts: [],
            stress: [
                StressSample(timestamp: noonTs, value: 35, source: "autonomic", tzOffsetMin: nil),
            ]
        )
    }

    private func makePopulatedStore() throws -> MetricStore {
        let store = try MetricStore(path: ":memory:")
        _ = try store.upsertBatch(makeDayBatch(), timeZone: tz)
        return store
    }

    private func makeEmptyStore() throws -> MetricStore {
        try MetricStore(path: ":memory:")
    }

    /// 构造一份可控的合成报告（默认全绿、指标齐全）。
    private func makeSyntheticReport(
        recoveryScore: Int? = 82,
        recoveryZone: String = "green",
        hrvMs: Double? = 60,
        sleepDurationMin: Int = 450,
        sleepNeedMin: Int? = 450,
        healthStatus: String = "normal",
        healthSignals: [HealthSignalSummary] = [],
        trainingLoadStatus: String = "productive",
        acwr: Double? = 1.12,
        vo2Max: Double? = 48.5,
        fitnessAge: Int? = 28,
        hrvStatus: String? = nil,
        hrvDeltaPct: Double? = nil,
        highlights: [String] = []
    ) -> HealthReport {
        HealthReport(
            targetDate: date,
            generatedAt: fixedNow,
            isWeekly: false,
            recoveryScore: recoveryScore,
            recoveryZone: recoveryZone,
            hrvMs: hrvMs,
            restingHr: 52,
            sleepScore: 86,
            sleepDurationMin: sleepDurationMin,
            sleepNeedMin: sleepNeedMin,
            spo2Avg: 97.0,
            steps: 8500,
            activeCalories: 420,
            strainPct: 42.5,
            stressAvg: 35,
            healthStatus: healthStatus,
            healthSignals: healthSignals,
            trainingLoadStatus: trainingLoadStatus,
            acwr: acwr,
            vo2Max: vo2Max,
            fitnessAge: fitnessAge,
            hrvStatus: hrvStatus,
            hrvDeltaPct: hrvDeltaPct,
            comparisonRows: [],
            highlights: highlights
        )
    }

    private func assertValidPDF(_ data: Data?, file: StaticString = #filePath, line: UInt = #line) {
        guard let pdf = data else {
            XCTFail("renderPDF 返回 nil", file: file, line: line)
            return
        }
        XCTAssertEqual(Data(pdf.prefix(4)), pdfMagic, "PDF 应以 %PDF 开头", file: file, line: line)
        XCTAssertGreaterThan(pdf.count, 100, "PDF 内容不应为空", file: file, line: line)
        if let pages = pageCount(of: pdf) {
            XCTAssertGreaterThanOrEqual(pages, 1, "PDF 应至少包含 1 页", file: file, line: line)
        }
    }

    private func pageCount(of pdf: Data) -> Int? {
        guard let provider = CGDataProvider(data: pdf as CFData) else { return nil }
        return CGPDFDocument(provider)?.numberOfPages
    }

    // MARK: - 1. 空库日报：pending + 校准中，仍生成要点与 PDF

    func test_dailyReport_emptyStore_pendingAndCalibrating() async throws {
        let store = try makeEmptyStore()
        let overview = buildDailyOverview(db: store, targetDate: date, timeZone: tz, nowSec: fixedNow)
        let trends = buildTrends(db: store, days: 30, endDate: date, timeZone: tz, nowSec: fixedNow)
        let report = ReportService.buildDailyReport(
            overview: overview,
            comparison: trends.periodComparison,
            hrvStatus: trends.hrvStatus,
            generatedAt: fixedNow
        )

        XCTAssertEqual(report.targetDate, date)
        XCTAssertEqual(report.generatedAt, fixedNow)
        XCTAssertFalse(report.isWeekly)
        XCTAssertEqual(report.recoveryZone, "pending")
        XCTAssertNil(report.recoveryScore)
        XCTAssertEqual(report.healthStatus, "calibrating")
        XCTAssertEqual(report.trainingLoadStatus, "calibrating")
        XCTAssertEqual(report.steps, 0)
        XCTAssertEqual(report.sleepDurationMin, 0)

        XCTAssertFalse(report.highlights.isEmpty)
        let joined = report.highlights.joined(separator: "\n")
        XCTAssertTrue(joined.contains("恢复度：暂无数据"), joined)
        XCTAssertTrue(joined.contains("身体异常雷达：校准中"), joined)
        XCTAssertTrue(joined.contains("睡眠：暂无数据"), joined)
        XCTAssertTrue(joined.contains("夜间 HRV：暂无数据"), joined)
        XCTAssertTrue(joined.contains("训练负荷：校准中"), joined)

        let pdf = await ReportService.renderPDF(report: report, highlights: report.highlights)
        assertValidPDF(pdf)
    }

    // MARK: - 2. 有数据日报：字段映射、要点与 PDF

    func test_dailyReport_withData_fieldsHighlightsAndPDF() async throws {
        let store = try makePopulatedStore()
        let overview = buildDailyOverview(db: store, targetDate: date, timeZone: tz, nowSec: fixedNow)
        let trends = buildTrends(db: store, days: 30, endDate: date, timeZone: tz, nowSec: fixedNow)
        let report = ReportService.buildDailyReport(
            overview: overview,
            comparison: trends.periodComparison,
            hrvStatus: trends.hrvStatus,
            generatedAt: fixedNow
        )

        XCTAssertEqual(report.targetDate, date)
        XCTAssertFalse(report.isWeekly)

        // 字段与 DailyOverview 一致。
        XCTAssertEqual(report.recoveryScore, overview.recovery.score)
        XCTAssertEqual(report.recoveryZone, overview.recovery.zone)
        XCTAssertNotNil(report.recoveryScore)
        // HRV 取主夜间片段加权均值（round1 后为 55.0）。
        XCTAssertEqual(report.hrvMs ?? 0, 55, accuracy: 1e-6)
        XCTAssertEqual(report.restingHr, 52)
        XCTAssertEqual(report.sleepDurationMin, 480)
        XCTAssertNotNil(report.sleepScore)
        XCTAssertNotNil(report.spo2Avg)
        XCTAssertEqual(report.steps, 8500)
        XCTAssertEqual(report.activeCalories, 420, accuracy: 1e-6)
        XCTAssertEqual(report.strainPct, overview.strain.strainPct, accuracy: 1e-6)
        XCTAssertEqual(report.healthStatus, overview.healthMonitor.status.rawValue)
        XCTAssertEqual(report.healthSignals.count, overview.healthMonitor.signals.count)
        XCTAssertEqual(report.trainingLoadStatus, overview.trainingLoad.status.rawValue)
        XCTAssertEqual(report.acwr, overview.trainingLoad.acwr)
        XCTAssertEqual(report.vo2Max, overview.cardioFitness.vo2Max)
        XCTAssertEqual(report.fitnessAge, overview.cardioFitness.fitnessAge)

        // 多期对比行来自 PeriodComparisonResult。
        XCTAssertEqual(report.comparisonRows.count, trends.periodComparison.rows.count)
        XCTAssertFalse(report.comparisonRows.isEmpty)
        XCTAssertTrue(report.comparisonRows.contains { $0.key == "sleep" })
        let validKeys: Set<String> = [
            "recovery", "hrv", "rhr", "sleep", "spo2", "steps", "activeCalories", "strain", "stress",
        ]
        XCTAssertTrue(report.comparisonRows.allSatisfy { validKeys.contains($0.key) })
        let sleepRow = report.comparisonRows.first { $0.key == "sleep" }
        XCTAssertEqual(sleepRow?.today ?? 0, 480, accuracy: 1e-6)

        // 要点：中文 + 关键类别；单日数据无 60 天基线 → 训练负荷校准中。
        XCTAssertFalse(report.highlights.isEmpty)
        let joined = report.highlights.joined(separator: "\n")
        XCTAssertTrue(joined.contains("恢复度"), joined)
        XCTAssertTrue(joined.contains("睡眠 8 小时 0 分（达标）"), joined)
        XCTAssertTrue(joined.contains("身体异常雷达："), joined)
        XCTAssertTrue(joined.contains("夜间 HRV 55.0 ms"), joined)
        XCTAssertTrue(joined.contains("训练负荷：校准中"), joined)
        // 要点按固定顺序输出：第一条必为恢复度。
        XCTAssertTrue(report.highlights.first?.contains("恢复度") == true)

        // PDF。
        let pdf = await ReportService.renderPDF(report: report, highlights: report.highlights)
        assertValidPDF(pdf)
    }

    // MARK: - 3. 周报聚合

    func test_weeklyReport_aggregatesAndHighlights() async throws {
        let store = try makePopulatedStore()
        let overview = buildDailyOverview(db: store, targetDate: date, timeZone: tz, nowSec: fixedNow)
        let trends = buildTrends(db: store, days: 7, endDate: date, timeZone: tz, nowSec: fixedNow)
        let generatedAt = fixedNow + 60
        let report = ReportService.buildWeeklyReport(
            days: [overview],
            trends: trends,
            generatedAt: generatedAt
        )

        XCTAssertTrue(report.isWeekly)
        XCTAssertEqual(report.generatedAt, generatedAt)
        XCTAssertEqual(report.targetDate, date)
        // 单日数据时均值为该日值。
        XCTAssertEqual(report.recoveryScore, overview.recovery.score)
        XCTAssertEqual(report.steps, overview.steps)
        XCTAssertEqual(report.activeCalories, Double(overview.activeCalories), accuracy: 1e-6)
        XCTAssertEqual(report.sleepDurationMin, overview.sleep.durationMin)
        XCTAssertEqual(report.hrvMs ?? 0, overview.hrvMs ?? 0, accuracy: 1e-6)
        XCTAssertEqual(report.restingHr, overview.restingHrBpm)
        XCTAssertEqual(report.healthStatus, overview.healthMonitor.status.rawValue)
        XCTAssertEqual(report.healthSignals.count, overview.healthMonitor.signals.count)
        XCTAssertEqual(report.comparisonRows.count, trends.periodComparison.rows.count)

        XCTAssertFalse(report.highlights.isEmpty)
        let joined = report.highlights.joined(separator: "\n")
        XCTAssertTrue(joined.contains("恢复度"), joined)
        XCTAssertTrue(joined.contains("睡眠"), joined)
        XCTAssertTrue(joined.contains("训练负荷"), joined)

        let pdf = await ReportService.renderPDF(report: report, highlights: report.highlights)
        assertValidPDF(pdf)
    }

    func test_weeklyReport_emptyDays_fallsBackGracefully() throws {
        let store = try makeEmptyStore()
        let trends = buildTrends(
            db: store,
            days: 7,
            endDate: date,
            timeZone: tz,
            nowSec: fixedNow
        )
        let report = ReportService.buildWeeklyReport(days: [], trends: trends, generatedAt: fixedNow)
        XCTAssertTrue(report.isWeekly)
        XCTAssertNil(report.recoveryScore)
        XCTAssertEqual(report.recoveryZone, "pending")
        XCTAssertEqual(report.steps, 0)
        XCTAssertEqual(report.sleepDurationMin, 0)
        XCTAssertTrue(report.highlights.contains("恢复度：暂无数据"))
        XCTAssertEqual(report.targetDate, trends.points.last?.date ?? "")
    }

    func test_weeklyReport_strainAverageExcludesDaysWithoutHrSamples() throws {
        let store = try makePopulatedStore()
        let overview = buildDailyOverview(db: store, targetDate: date, timeZone: tz, nowSec: fixedNow)
        let trends = buildTrends(db: store, days: 7, endDate: date, timeZone: tz, nowSec: fixedNow)
        XCTAssertGreaterThan(overview.strain.sampleCount, 0)

        func day(strainPct: Double, sampleCount: Int) -> DailyOverview {
            var copy = overview
            copy.strain = StrainResult(
                strainPct: strainPct,
                strainIndex: strainPct / 100 * 21,
                rawTrimp: strainPct,
                maxHrUsed: overview.strain.maxHrUsed,
                restingHrUsed: overview.strain.restingHrUsed,
                peakBpm: nil,
                avgBpm: nil,
                sampleCount: sampleCount,
                zones: overview.strain.zones
            )
            return copy
        }

        let validA = day(strainPct: 40, sampleCount: 12)
        let validB = day(strainPct: 20, sampleCount: 8)
        let noHr = day(strainPct: 0, sampleCount: 0)

        // 7 天中仅 2 天有 HR 样本：均值应为 (40 + 20) / 2 = 30，而不是把 5 个无样本日按 0 计入。
        let report = ReportService.buildWeeklyReport(
            days: [validA, validB, noHr, noHr, noHr, noHr, noHr],
            trends: trends,
            generatedAt: fixedNow
        )
        XCTAssertEqual(report.strainPct, 30, accuracy: 1e-6)

        // 全部无 HR 样本 → 0。
        let noneReport = ReportService.buildWeeklyReport(
            days: [noHr, noHr],
            trends: trends,
            generatedAt: fixedNow
        )
        XCTAssertEqual(noneReport.strainPct, 0, accuracy: 1e-6)
    }

    // MARK: - 3b. 周报聚合：健康雷达状态 / 信号取一周最严重，睡眠需求取有效日均值（M7/M8/I4）

    /// 构造带指定健康雷达状态与信号的 `DailyOverview`（基于真实概览复制，避免手写全部字段）。
    private func dayOverview(
        _ base: DailyOverview,
        healthStatus: HealthMonitorStatus,
        signals: [HealthMonitorSignal]
    ) -> DailyOverview {
        var copy = base
        let flagged = signals.filter { $0.severity == .elevated || $0.severity == .alert }.count
        copy.healthMonitor = HealthMonitorResult(
            status: healthStatus,
            flaggedCount: flagged,
            signals: signals,
            reasonCodes: [],
            recommendRest: healthStatus == .alert
        )
        return copy
    }

    private func makeSignal(
        _ key: HealthSignalKey,
        _ severity: HealthSignalSeverity,
        value: Double?
    ) -> HealthMonitorSignal {
        HealthMonitorSignal(
            key: key, severity: severity, value: value,
            baselineMean: nil, zScore: value.map { _ in 0.0 }, delta: nil
        )
    }

    func test_weeklyReport_healthStatus_takesWorstAcrossDays() throws {
        let store = try makePopulatedStore()
        let base = buildDailyOverview(db: store, targetDate: date, timeZone: tz, nowSec: fixedNow)
        let trends = buildTrends(db: store, days: 7, endDate: date, timeZone: tz, nowSec: fixedNow)
        let signals: [HealthMonitorSignal] = [
            makeSignal(.rhr, .normal, value: 52),
            makeSignal(.spo2, .normal, value: 97),
        ]

        // alert + watch + normal → alert。
        let mixed = [
            dayOverview(base, healthStatus: .normal, signals: signals),
            dayOverview(base, healthStatus: .alert, signals: signals),
            dayOverview(base, healthStatus: .watch, signals: signals),
        ]
        let mixedReport = ReportService.buildWeeklyReport(days: mixed, trends: trends, generatedAt: fixedNow)
        XCTAssertEqual(mixedReport.healthStatus, "alert")
        XCTAssertEqual(mixedReport.healthSignals.count, 2)

        // watch + normal + normal → watch（不再仅取最后一天）。
        let watch = [
            dayOverview(base, healthStatus: .watch, signals: signals),
            dayOverview(base, healthStatus: .normal, signals: signals),
            dayOverview(base, healthStatus: .normal, signals: signals),
        ]
        XCTAssertEqual(
            ReportService.buildWeeklyReport(days: watch, trends: trends, generatedAt: fixedNow).healthStatus,
            "watch"
        )

        // 全 normal → normal；空 days → calibrating。
        let allNormal = [
            dayOverview(base, healthStatus: .normal, signals: signals),
            dayOverview(base, healthStatus: .normal, signals: signals),
        ]
        XCTAssertEqual(
            ReportService.buildWeeklyReport(days: allNormal, trends: trends, generatedAt: fixedNow).healthStatus,
            "normal"
        )
        XCTAssertEqual(ReportService.worstHealthStatus([]), "calibrating")
        XCTAssertEqual(ReportService.worstHealthStatus([.calibrating, .normal, .calibrating]), "normal")
        XCTAssertEqual(ReportService.worstHealthStatus([.normal, .watch, .alert, .watch]), "alert")
    }

    func test_weeklyReport_healthSignals_takesWorstPerKey_laterDayOnTie() throws {
        let store = try makePopulatedStore()
        let base = buildDailyOverview(db: store, targetDate: date, timeZone: tz, nowSec: fixedNow)
        let trends = buildTrends(db: store, days: 7, endDate: date, timeZone: tz, nowSec: fixedNow)

        // 第 1 天 rhr alert、hrv normal、spo2 无数据、breath no_data；
        // 第 2 天 rhr normal（不应覆盖更严重的 alert）、hrv elevated、spo2 normal（覆盖 no_data）、breath elevated；
        // 第 3 天 rhr elevated（仍不敌 alert）、hrv alert（覆盖 elevated）、spo2 normal（同级取较晚日期的 97.5）、breath no_data。
        let day1 = dayOverview(base, healthStatus: .alert, signals: [
            makeSignal(.rhr, .alert, value: 80),
            makeSignal(.hrv, .normal, value: 55),
            makeSignal(.spo2, .noData, value: nil),
            makeSignal(.breathRate, .noData, value: nil),
        ])
        let day2 = dayOverview(base, healthStatus: .watch, signals: [
            makeSignal(.rhr, .normal, value: 60),
            makeSignal(.hrv, .elevated, value: 48),
            makeSignal(.spo2, .normal, value: 97),
            makeSignal(.breathRate, .elevated, value: 18.5),
        ])
        let day3 = dayOverview(base, healthStatus: .watch, signals: [
            makeSignal(.rhr, .elevated, value: 70),
            makeSignal(.hrv, .alert, value: 32),
            makeSignal(.spo2, .normal, value: 97.5),
            makeSignal(.breathRate, .noData, value: nil),
        ])

        let report = ReportService.buildWeeklyReport(days: [day1, day2, day3], trends: trends, generatedAt: fixedNow)
        XCTAssertEqual(report.healthSignals.map { $0.key }, ["rhr", "hrv", "spo2", "breath_rate"])
        XCTAssertEqual(report.healthSignals.map { $0.severity }, ["alert", "alert", "normal", "elevated"])
        // 同级取较晚日期的值。
        XCTAssertEqual(report.healthSignals[0].value ?? 0, 80, accuracy: 1e-6)   // rhr：第 1 天 alert 保留
        XCTAssertEqual(report.healthSignals[1].value ?? 0, 32, accuracy: 1e-6)   // hrv：第 3 天 alert
        XCTAssertEqual(report.healthSignals[2].value ?? 0, 97.5, accuracy: 1e-6) // spo2：第 3 天 normal 覆盖第 2 天
        XCTAssertEqual(report.healthSignals[3].value ?? 0, 18.5, accuracy: 1e-6) // breath：第 2 天 elevated 保留

        // 直接调用帮助函数：空 days → []；单日与当日信号一致。
        XCTAssertTrue(ReportService.weeklyHealthSignals([]).isEmpty)
        let single = ReportService.weeklyHealthSignals([day1])
        XCTAssertEqual(single.map { $0.severity }, ["alert", "normal", "no_data", "no_data"])
        // 缺少某信号 key 时仅输出出现过的 key，且保持固定顺序。
        let sparseDay = dayOverview(base, healthStatus: .normal, signals: [
            makeSignal(.breathRate, .elevated, value: 18),
            makeSignal(.rhr, .normal, value: 60),
        ])
        XCTAssertEqual(
            ReportService.weeklyHealthSignals([sparseDay]).map { $0.key },
            ["rhr", "breath_rate"]
        )
    }

    func test_weeklyReport_sleepNeedMin_averagesOnlyDaysWithSleep() throws {
        let store = try makePopulatedStore()
        let base = buildDailyOverview(db: store, targetDate: date, timeZone: tz, nowSec: fixedNow)
        let trends = buildTrends(db: store, days: 7, endDate: date, timeZone: tz, nowSec: fixedNow)
        XCTAssertGreaterThan(base.sleep.durationMin, 0)

        func withSleep(_ day: DailyOverview, durationMin: Int, sleepNeedMin: Int) -> DailyOverview {
            var copy = day
            copy.sleep.durationMin = durationMin
            copy.sleep.sleepNeedMin = sleepNeedMin
            return copy
        }

        // 有睡眠的两天需求 440 / 460（均值 450）；无睡眠日（durationMin == 0，占位需求 450）不参与均值。
        let report = ReportService.buildWeeklyReport(
            days: [
                withSleep(base, durationMin: 0, sleepNeedMin: 450),
                withSleep(base, durationMin: 400, sleepNeedMin: 440),
                withSleep(base, durationMin: 480, sleepNeedMin: 460),
            ],
            trends: trends,
            generatedAt: fixedNow
        )
        XCTAssertEqual(report.sleepNeedMin, 450)

        // 全部无睡眠记录 → nil（要点回退通用参考值 450 分钟）。
        let none = ReportService.buildWeeklyReport(
            days: [withSleep(base, durationMin: 0, sleepNeedMin: 420)],
            trends: trends,
            generatedAt: fixedNow
        )
        XCTAssertNil(none.sleepNeedMin)
        XCTAssertEqual(none.sleepDurationMin, 0)
        XCTAssertTrue(none.highlights.contains("睡眠：暂无数据"))

        // 仅一天有睡眠且需求 420、时长 400 → 未达标，缺口 20 分（未标注通用参考值）。
        let one = ReportService.buildWeeklyReport(
            days: [withSleep(base, durationMin: 400, sleepNeedMin: 420)],
            trends: trends,
            generatedAt: fixedNow
        )
        XCTAssertEqual(one.sleepNeedMin, 420)
        XCTAssertTrue(one.highlights.contains("睡眠 6 小时 40 分（未达标，缺口 20 分）"), "\(one.highlights)")
    }

    // MARK: - 4. highlights 规则（各区间 / 状态 / 缺失字段）

    func test_highlights_allCategories_withRichReport() {
        let report = makeSyntheticReport()
        let highlights = ReportService.highlights(for: report)
        XCTAssertEqual(highlights.count, 7, "恢复度/雷达/睡眠/HRV/负荷/VO₂max/体能年龄 共 7 条")
        XCTAssertEqual(highlights[0], "恢复度 82（绿区，状态良好）")
        XCTAssertEqual(highlights[1], "身体异常雷达：正常")
        XCTAssertEqual(highlights[2], "睡眠 7 小时 30 分（达标）")
        XCTAssertEqual(highlights[3], "夜间 HRV 60.0 ms")
        XCTAssertEqual(highlights[4], "训练负荷：有效提升（ACWR 1.12）")
        XCTAssertEqual(highlights[5], "VO₂max 48.5 mL/kg/min")
        XCTAssertEqual(highlights[6], "体能年龄 28 岁")
    }

    func test_highlights_zonesAndStatuses() {
        // yellow + watch + 未达标 + overreaching + 无 VO₂max/体能年龄
        let watchSignals = [
            HealthSignalSummary(key: "rhr", severity: "elevated", value: 58, zScore: 1.8),
            HealthSignalSummary(key: "hrv", severity: "normal", value: 50, zScore: -0.4),
            HealthSignalSummary(key: "spo2", severity: "no_data", value: nil, zScore: nil),
            HealthSignalSummary(key: "breath_rate", severity: "normal", value: 14, zScore: 0.1),
        ]
        let watchReport = makeSyntheticReport(
            recoveryScore: 55,
            recoveryZone: "yellow",
            hrvMs: 45.2,
            sleepDurationMin: 400,
            healthStatus: "watch",
            healthSignals: watchSignals,
            trainingLoadStatus: "overreaching",
            acwr: nil,
            vo2Max: nil,
            fitnessAge: nil
        )
        let watchHighlights = ReportService.highlights(for: watchReport)
        XCTAssertEqual(watchHighlights.count, 5)
        XCTAssertEqual(watchHighlights[0], "恢复度 55（黄区，注意休息）")
        XCTAssertEqual(watchHighlights[1], "身体异常雷达：留意（1 项信号）")
        XCTAssertEqual(watchHighlights[2], "睡眠 6 小时 40 分（未达标，缺口 50 分）")
        XCTAssertEqual(watchHighlights[3], "夜间 HRV 45.2 ms")
        XCTAssertEqual(watchHighlights[4], "训练负荷：过度负荷")
        XCTAssertFalse(watchHighlights.contains { $0.contains("VO₂max") })

        // red + alert
        let alertReport = makeSyntheticReport(
            recoveryScore: 20,
            recoveryZone: "red",
            healthStatus: "alert",
            trainingLoadStatus: "undertraining",
            acwr: 0.65,
            vo2Max: nil,
            fitnessAge: 33
        )
        let alertHighlights = ReportService.highlights(for: alertReport)
        XCTAssertTrue(alertHighlights.contains("恢复度 20（红区，建议休整）"))
        XCTAssertTrue(alertHighlights.contains("身体异常雷达：建议减量"))
        XCTAssertTrue(alertHighlights.contains("训练负荷：训练不足（ACWR 0.65）"))
        XCTAssertTrue(alertHighlights.contains("体能年龄 33 岁"))

        // calibrating 雷达 + maintaining
        let calibratingReport = makeSyntheticReport(
            recoveryScore: nil,
            recoveryZone: "calibrating",
            hrvMs: nil,
            healthStatus: "calibrating",
            trainingLoadStatus: "maintaining",
            acwr: 0.95,
            vo2Max: nil,
            fitnessAge: nil
        )
        let calibratingHighlights = ReportService.highlights(for: calibratingReport)
        XCTAssertTrue(calibratingHighlights.contains("恢复度：校准中（正在建立个人基线）"))
        XCTAssertTrue(calibratingHighlights.contains("身体异常雷达：校准中"))
        XCTAssertTrue(calibratingHighlights.contains("夜间 HRV：暂无数据"))
        XCTAssertTrue(calibratingHighlights.contains("训练负荷：维持（ACWR 0.95）"))

        // pending
        let pendingReport = makeSyntheticReport(
            recoveryScore: nil,
            recoveryZone: "pending",
            hrvMs: nil,
            sleepDurationMin: 0,
            healthStatus: "calibrating",
            trainingLoadStatus: "calibrating",
            acwr: nil,
            vo2Max: nil,
            fitnessAge: nil
        )
        let pendingHighlights = ReportService.highlights(for: pendingReport)
        XCTAssertTrue(pendingHighlights.contains("恢复度：暂无数据"))
        XCTAssertTrue(pendingHighlights.contains("睡眠：暂无数据"))
        XCTAssertTrue(pendingHighlights.contains("训练负荷：校准中"))
    }

    func test_highlights_isPureAndWorksWhenStoredHighlightsEmpty() {
        let report = makeSyntheticReport(highlights: [])
        let first = ReportService.highlights(for: report)
        let second = ReportService.highlights(for: report)
        XCTAssertFalse(first.isEmpty)
        XCTAssertEqual(first, second, "highlights(for:) 应为纯函数，不依赖 report.highlights")
    }

    // MARK: - 4b. I4 睡眠需求（sleepNeedMin）与 I5 HRV 7 日状态

    func test_dailyReport_usesProfileSleepNeedAndHrvStatus() throws {
        let store = try makePopulatedStore()
        // 自定义个人基础睡眠需求 420 分钟：日报应记录当日动态睡眠需求，而非固定 450。
        _ = try store.saveUserProfile(UserProfilePatch(baseSleepNeedMin: 420))
        let overview = buildDailyOverview(db: store, targetDate: date, timeZone: tz, nowSec: fixedNow)
        XCTAssertEqual(overview.sleep.durationMin, 480)
        XCTAssertEqual(overview.sleep.baseSleepNeedMin, 420)
        let trends = buildTrends(db: store, days: 30, endDate: date, timeZone: tz, nowSec: fixedNow)

        let hrv = HrvStatusResult(
            status: .balanced,
            rolling7dGeoMean: 58.0,
            baselineGeoMean: 58.0,
            zScore: 0.1,
            deltaPct: -3.0,
            recent7dCount: 7,
            baselineCount: 50,
            balancedLowMs: 50,
            balancedHighMs: 70
        )
        let report = ReportService.buildDailyReport(
            overview: overview,
            comparison: trends.periodComparison,
            hrvStatus: hrv,
            generatedAt: fixedNow
        )

        XCTAssertEqual(report.sleepNeedMin, overview.sleep.sleepNeedMin)
        XCTAssertEqual(report.sleepNeedMin, 420)
        XCTAssertEqual(report.hrvStatus, "balanced")
        XCTAssertEqual(report.hrvDeltaPct ?? 0, -3.0, accuracy: 1e-9)
        let joined = report.highlights.joined(separator: "\n")
        XCTAssertTrue(joined.contains("HRV 7 日状态：平衡（较基线 -3.0%）"), joined)
        // 480 >= 420 → 达标。
        XCTAssertTrue(joined.contains("睡眠 8 小时 0 分（达标）"), joined)
    }

    func test_dailyReport_calibratingHrvStatus_hasNoDeltaLine() throws {
        let store = try makePopulatedStore()
        let overview = buildDailyOverview(db: store, targetDate: date, timeZone: tz, nowSec: fixedNow)
        let trends = buildTrends(db: store, days: 30, endDate: date, timeZone: tz, nowSec: fixedNow)
        let hrv = HrvStatusResult(
            status: .calibrating,
            rolling7dGeoMean: 55.0,
            baselineGeoMean: nil,
            zScore: nil,
            deltaPct: nil,
            recent7dCount: 2,
            baselineCount: 0,
            balancedLowMs: nil,
            balancedHighMs: nil
        )
        let report = ReportService.buildDailyReport(
            overview: overview,
            comparison: trends.periodComparison,
            hrvStatus: hrv,
            generatedAt: fixedNow
        )
        XCTAssertEqual(report.hrvStatus, "calibrating")
        XCTAssertNil(report.hrvDeltaPct)
        XCTAssertTrue(report.highlights.contains("HRV 7 日状态：校准中"), "\(report.highlights)")
    }

    func test_weeklyReport_writesHrvStatusFromTrends() throws {
        let store = try makePopulatedStore()
        let overview = buildDailyOverview(db: store, targetDate: date, timeZone: tz, nowSec: fixedNow)
        let trends = buildTrends(db: store, days: 7, endDate: date, timeZone: tz, nowSec: fixedNow)
        XCTAssertNotNil(trends.hrvStatus, "7 天数据应计算出 HRV 状态（校准中或已建立）")

        let report = ReportService.buildWeeklyReport(days: [overview], trends: trends, generatedAt: fixedNow)
        XCTAssertEqual(report.hrvStatus, trends.hrvStatus?.status.rawValue)
        if let delta = trends.hrvStatus?.deltaPct {
            XCTAssertEqual(report.hrvDeltaPct ?? 0, delta, accuracy: 1e-9)
        } else {
            XCTAssertNil(report.hrvDeltaPct)
        }
        // 空库周报：trends.hrvStatus 为 nil → 报告不追加 HRV 状态行。
        let emptyStore = try makeEmptyStore()
        let emptyTrends = buildTrends(db: emptyStore, days: 7, endDate: date, timeZone: tz, nowSec: fixedNow)
        XCTAssertNil(emptyTrends.hrvStatus)
        let emptyReport = ReportService.buildWeeklyReport(days: [], trends: emptyTrends, generatedAt: fixedNow)
        XCTAssertNil(emptyReport.hrvStatus)
        XCTAssertNil(emptyReport.hrvDeltaPct)
    }

    func test_highlights_sleepNeedMin_dynamicAndFallback() {
        // 个人需求 420 + 时长 400 → 未达标，缺口 20。
        let custom = makeSyntheticReport(sleepDurationMin: 400, sleepNeedMin: 420)
        let customHighlights = ReportService.highlights(for: custom)
        XCTAssertTrue(customHighlights.contains("睡眠 6 小时 40 分（未达标，缺口 20 分）"), "\(customHighlights)")

        // 需求 480 + 时长 480 → 达标（边界相等）。
        let met = makeSyntheticReport(sleepDurationMin: 480, sleepNeedMin: 480)
        XCTAssertTrue(ReportService.highlights(for: met).contains("睡眠 8 小时 0 分（达标）"))

        // 无有效需求（nil）+ 时长 400 → 回退通用参考值 450 分钟并标注。
        let fallback = makeSyntheticReport(sleepDurationMin: 400, sleepNeedMin: nil)
        let fallbackHighlights = ReportService.highlights(for: fallback)
        XCTAssertTrue(
            fallbackHighlights.contains("睡眠 6 小时 40 分（未达标，缺口 50 分，按通用参考值 450 分钟）"),
            "\(fallbackHighlights)"
        )
        // 默认值 450 与既有文本保持一致（不标注通用参考值）。
        let defaultReport = makeSyntheticReport(sleepDurationMin: 400)
        XCTAssertTrue(
            ReportService.highlights(for: defaultReport).contains("睡眠 6 小时 40 分（未达标，缺口 50 分）")
        )
        // 无睡眠数据 → 暂无数据（与需求无关）。
        let noSleep = makeSyntheticReport(sleepDurationMin: 0, sleepNeedMin: nil)
        XCTAssertTrue(ReportService.highlights(for: noSleep).contains("睡眠：暂无数据"))
    }

    func test_highlights_hrvStatus_appendsAfterHrvLine() {
        // balanced + delta → 8 条：[3] 夜间 HRV，[4] HRV 7 日状态，[5] 训练负荷。
        let report = makeSyntheticReport(hrvStatus: "balanced", hrvDeltaPct: 5.2)
        let highlights = ReportService.highlights(for: report)
        XCTAssertEqual(highlights.count, 8, "\(highlights)")
        XCTAssertEqual(highlights[3], "夜间 HRV 60.0 ms")
        XCTAssertEqual(highlights[4], "HRV 7 日状态：平衡（较基线 +5.2%）")
        XCTAssertEqual(highlights[5], "训练负荷：有效提升（ACWR 1.12）")
        XCTAssertEqual(highlights[6], "VO₂max 48.5 mL/kg/min")
        XCTAssertEqual(highlights[7], "体能年龄 28 岁")

        // calibrating 无 delta → 不带括号只显示状态名。
        let calibrating = makeSyntheticReport(hrvStatus: "calibrating")
        let calibratingHighlights = ReportService.highlights(for: calibrating)
        XCTAssertEqual(calibratingHighlights.count, 8)
        XCTAssertEqual(calibratingHighlights[4], "HRV 7 日状态：校准中")

        // 其余状态中文映射与负值 / 零值格式。
        let low = makeSyntheticReport(hrvStatus: "low", hrvDeltaPct: -3.0)
        XCTAssertTrue(ReportService.highlights(for: low).contains("HRV 7 日状态：偏低（较基线 -3.0%）"))
        let unbalancedLow = makeSyntheticReport(hrvStatus: "unbalanced_low", hrvDeltaPct: -7.3)
        XCTAssertTrue(ReportService.highlights(for: unbalancedLow).contains("HRV 7 日状态：偏低失衡（较基线 -7.3%）"))
        let high = makeSyntheticReport(hrvStatus: "unbalanced_high", hrvDeltaPct: 0.0)
        XCTAssertTrue(ReportService.highlights(for: high).contains("HRV 7 日状态：偏高（较基线 0.0%）"))
        let unknown = makeSyntheticReport(hrvStatus: "custom_state")
        XCTAssertTrue(ReportService.highlights(for: unknown).contains("HRV 7 日状态：custom_state"))

        // 无数据时仍保留「夜间 HRV：暂无数据」，其后追加状态行。
        let noHrv = makeSyntheticReport(hrvMs: nil, hrvStatus: "low", hrvDeltaPct: nil)
        let noHrvHighlights = ReportService.highlights(for: noHrv)
        XCTAssertEqual(noHrvHighlights[3], "夜间 HRV：暂无数据")
        XCTAssertEqual(noHrvHighlights[4], "HRV 7 日状态：偏低")

        // nil 状态不追加（既有 7 条断言已覆盖，这里再次确认边界）。
        let none = makeSyntheticReport(hrvStatus: nil, hrvDeltaPct: 5.2)
        XCTAssertEqual(ReportService.highlights(for: none).count, 7)
        // 空字符串状态不追加。
        let emptyStatus = makeSyntheticReport(hrvStatus: "", hrvDeltaPct: nil)
        XCTAssertEqual(ReportService.highlights(for: emptyStatus).count, 7)

        // 标签映射直接断言。
        XCTAssertEqual(ReportService.hrvStatusLabel("balanced"), "平衡")
        XCTAssertEqual(ReportService.hrvStatusLabel("unbalanced_low"), "偏低失衡")
        XCTAssertEqual(ReportService.hrvStatusLabel("low"), "偏低")
        XCTAssertEqual(ReportService.hrvStatusLabel("unbalanced_high"), "偏高")
        XCTAssertEqual(ReportService.hrvStatusLabel("calibrating"), "校准中")
        XCTAssertEqual(ReportService.hrvStatusLabel("other"), "other")
    }

    // MARK: - 5. 指标行与标签映射

    func test_metricRows_coversAllCoreMetrics() {
        let report = makeSyntheticReport()
        let rows = ReportService.metricRows(for: report)
        let labels = rows.map { $0.label }
        for expected in ["恢复度", "夜间 HRV", "静息心率", "睡眠", "夜间血氧", "步数", "活动热量", "负荷", "压力", "训练负荷", "ACWR", "VO₂max", "体能年龄"] {
            XCTAssertTrue(labels.contains(expected), "缺少指标行：\(expected)")
        }
        XCTAssertEqual(rows.count, 13)
        XCTAssertEqual(rows.first?.value, "82（绿区）")
        XCTAssertTrue(rows.contains { $0.label == "ACWR" && $0.value == "1.12" })
        XCTAssertTrue(rows.contains { $0.label == "VO₂max" && $0.value == "48.5 mL/kg/min" })
        XCTAssertTrue(rows.contains { $0.label == "体能年龄" && $0.value == "28 岁" })

        // 周报标签带聚合说明。
        var weekly = report
        weekly.isWeekly = true
        let weeklyLabels = ReportService.metricRows(for: weekly).map { $0.label }
        XCTAssertTrue(weeklyLabels.contains("恢复度（周均）"))
        XCTAssertTrue(weeklyLabels.contains("步数（7 日合计）"))
    }

    func test_labelMappings() {
        XCTAssertEqual(ReportService.recoveryZoneLabel("green"), "绿区")
        XCTAssertEqual(ReportService.recoveryZoneLabel("yellow"), "黄区")
        XCTAssertEqual(ReportService.recoveryZoneLabel("red"), "红区")
        XCTAssertEqual(ReportService.recoveryZoneLabel("calibrating"), "校准中")
        XCTAssertEqual(ReportService.recoveryZoneLabel("pending"), "待数据")

        XCTAssertEqual(ReportService.healthStatusLabel("normal"), "正常")
        XCTAssertEqual(ReportService.healthStatusLabel("watch"), "留意")
        XCTAssertEqual(ReportService.healthStatusLabel("alert"), "建议减量")
        XCTAssertEqual(ReportService.healthStatusLabel("calibrating"), "校准中")

        XCTAssertEqual(ReportService.severityLabel("normal"), "正常")
        XCTAssertEqual(ReportService.severityLabel("elevated"), "偏高")
        XCTAssertEqual(ReportService.severityLabel("alert"), "警示")
        XCTAssertEqual(ReportService.severityLabel("no_data"), "无数据")

        XCTAssertEqual(ReportService.healthSignalLabel("rhr"), "静息心率")
        XCTAssertEqual(ReportService.healthSignalLabel("hrv"), "HRV")
        XCTAssertEqual(ReportService.healthSignalLabel("spo2"), "夜间血氧")
        XCTAssertEqual(ReportService.healthSignalLabel("breath_rate"), "呼吸频率")

        XCTAssertEqual(ReportService.trainingLoadLabel("calibrating"), "校准中")
        XCTAssertEqual(ReportService.trainingLoadLabel("undertraining"), "训练不足")
        XCTAssertEqual(ReportService.trainingLoadLabel("maintaining"), "维持")
        XCTAssertEqual(ReportService.trainingLoadLabel("productive"), "有效提升")
        XCTAssertEqual(ReportService.trainingLoadLabel("overreaching"), "过度负荷")

        let comparisonKeys: [(String, String)] = [
            ("recovery", "恢复度"), ("hrv", "HRV"), ("rhr", "静息心率"), ("sleep", "睡眠"),
            ("spo2", "血氧"), ("steps", "步数"), ("activeCalories", "活动热量"),
            ("strain", "负荷"), ("stress", "压力"),
        ]
        for (key, label) in comparisonKeys {
            XCTAssertEqual(ReportService.metricLabel(key), label)
        }

        XCTAssertEqual(ReportService.comparisonValueText(key: "recovery", value: 82), "82")
        XCTAssertEqual(ReportService.comparisonValueText(key: "hrv", value: 55), "55.0 ms")
        XCTAssertEqual(ReportService.comparisonValueText(key: "rhr", value: 52), "52.0 bpm")
        XCTAssertEqual(ReportService.comparisonValueText(key: "sleep", value: 480), "8时0分")
        XCTAssertEqual(ReportService.comparisonValueText(key: "spo2", value: 97), "97.0%")
        XCTAssertEqual(ReportService.comparisonValueText(key: "steps", value: 8500.4), "8500")
        XCTAssertEqual(ReportService.comparisonValueText(key: "activeCalories", value: 420), "420 kcal")
        XCTAssertEqual(ReportService.comparisonValueText(key: "strain", value: 42.5), "43%")
        XCTAssertEqual(ReportService.comparisonValueText(key: "stress", value: 35), "35")

        XCTAssertEqual(ReportService.comparisonDeltaText(key: "recovery", delta: 4), "+4")
        XCTAssertEqual(ReportService.comparisonDeltaText(key: "recovery", delta: -3), "-3")
        XCTAssertEqual(ReportService.comparisonDeltaText(key: "hrv", delta: 2.5), "+2.5 ms")
        XCTAssertEqual(ReportService.comparisonDeltaText(key: "rhr", delta: -1.2), "-1.2 bpm")
        XCTAssertEqual(ReportService.comparisonDeltaText(key: "sleep", delta: 30), "+30 分")
        XCTAssertEqual(ReportService.comparisonDeltaText(key: "spo2", delta: 0), "0.0%")
        XCTAssertEqual(ReportService.comparisonDeltaText(key: "steps", delta: 1200), "+1200")
        XCTAssertEqual(ReportService.comparisonDeltaText(key: "strain", delta: -5), "-5%")
        XCTAssertEqual(ReportService.comparisonDeltaText(key: "stress", delta: nil), "—")
    }

    // MARK: - 6. PDF 多页分页

    func test_renderPDF_longReport_paginatesToMultiplePages() async {
        let longHighlights = (1...80).map { i in
            "要点 \(i)：恢复度良好，睡眠充足，HRV 稳定，训练负荷适中，继续保持规律作息与适度运动。"
        }
        var report = makeSyntheticReport(highlights: longHighlights)
        report.comparisonRows = [
            ComparisonReportRow(key: "recovery", today: 82, delta7: 4, delta30: -2, sentiment: "positive"),
            ComparisonReportRow(key: "hrv", today: 60, delta7: 2.5, delta30: -1.0, sentiment: "positive"),
            ComparisonReportRow(key: "rhr", today: 52, delta7: -1.2, delta30: 0.5, sentiment: "negative"),
            ComparisonReportRow(key: "sleep", today: 450, delta7: 30, delta30: 10, sentiment: "positive"),
            ComparisonReportRow(key: "spo2", today: 97, delta7: 0, delta30: nil, sentiment: "neutral"),
            ComparisonReportRow(key: "steps", today: 8500, delta7: 1200, delta30: 300, sentiment: "positive"),
            ComparisonReportRow(key: "activeCalories", today: 420, delta7: 50, delta30: 0, sentiment: "positive"),
            ComparisonReportRow(key: "strain", today: 43, delta7: -5, delta30: 2, sentiment: "negative"),
            ComparisonReportRow(key: "stress", today: 35, delta7: nil, delta30: -4, sentiment: "positive"),
        ]
        report.healthSignals = [
            HealthSignalSummary(key: "rhr", severity: "elevated", value: 58, zScore: 1.82),
            HealthSignalSummary(key: "hrv", severity: "alert", value: 32, zScore: -2.1),
            HealthSignalSummary(key: "spo2", severity: "normal", value: 97, zScore: 0.2),
            HealthSignalSummary(key: "breath_rate", severity: "no_data", value: nil, zScore: nil),
        ]

        let pdf = await ReportService.renderPDF(report: report, highlights: longHighlights)
        assertValidPDF(pdf)
        guard let pdf = pdf else { return }
        guard let pages = pageCount(of: pdf) else {
            XCTFail("生成的 PDF 无法被 CGPDFDocument 解析")
            return
        }
        XCTAssertGreaterThanOrEqual(pages, 2, "长报告应自动分为多页")
    }

    // MARK: - 7. Codable 往返

    func test_healthReport_codableRoundTrip() throws {
        let report = makeSyntheticReport(
            sleepNeedMin: 420,
            healthSignals: [
                HealthSignalSummary(key: "rhr", severity: "normal", value: 52, zScore: -0.3),
            ],
            hrvStatus: "balanced",
            hrvDeltaPct: 5.2
        )
        let data = try JSONEncoder().encode(report)
        let decoded = try JSONDecoder().decode(HealthReport.self, from: data)
        XCTAssertEqual(decoded, report)
        XCTAssertEqual(decoded.sleepNeedMin, 420)
        XCTAssertEqual(decoded.hrvStatus, "balanced")
        XCTAssertEqual(decoded.hrvDeltaPct ?? 0, 5.2, accuracy: 1e-9)

        // 旧版本 JSON 缺少新字段（sleepNeedMin / hrvStatus / hrvDeltaPct）时解码为 nil。
        var raw = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        raw.removeValue(forKey: "sleepNeedMin")
        raw.removeValue(forKey: "hrvStatus")
        raw.removeValue(forKey: "hrvDeltaPct")
        let legacyData = try JSONSerialization.data(withJSONObject: raw)
        let legacy = try JSONDecoder().decode(HealthReport.self, from: legacyData)
        XCTAssertNil(legacy.sleepNeedMin)
        XCTAssertNil(legacy.hrvStatus)
        XCTAssertNil(legacy.hrvDeltaPct)
    }

    // MARK: - 8. ReportViewModel 端到端（内存容器）

    private func makeDefaults() -> UserDefaults {
        let name = "ReportServiceTests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    private nonisolated static func makeTransport() -> MiDataMockTransport {
        MiDataMockTransport { _ in
            MiHttpResponse(status: 200, ok: true, headers: [:], setCookies: [], text: "{}", bytes: nil)
        }
    }

    private func makeContainer() throws -> AppContainer {
        let db = try HealthDatabase(path: ":memory:")
        let defaults = makeDefaults()
        return AppContainer(
            database: db,
            credentials: InMemoryCredentialStore(),
            transport: Self.makeTransport(),
            notifications: NotificationService(client: MockNotificationCenterClient(), defaults: defaults),
            healthKit: HealthKitService(client: MockHealthKitClient(), defaults: defaults),
            backgroundSyncScheduler: MockBGTaskScheduler(),
            timeZone: { "Asia/Taipei" }
        )
    }

    func test_viewModel_loadDailyAndWeekly_writesPDF() async throws {
        let container = try makeContainer()
        _ = try container.store.upsertBatch(makeDayBatch(), timeZone: tz)

        let fixed = fixedNow
        let vm = ReportViewModel(now: { fixed }, timeZone: tz)
        XCTAssertEqual(vm.targetDate, date)
        XCTAssertFalse(vm.isWeekly)
        XCTAssertTrue(vm.isTodaySelected)
        XCTAssertFalse(vm.canSelectNextDay())

        await vm.load(container: container)
        XCTAssertNil(vm.errorMessage)
        XCTAssertNotNil(vm.report)
        XCTAssertEqual(vm.report?.targetDate, date)
        XCTAssertEqual(vm.report?.isWeekly, false)
        XCTAssertNotNil(vm.comparison)
        XCTAssertEqual(vm.report?.steps, 8500)
        let dailyURL = try XCTUnwrap(vm.pdfURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dailyURL.path))
        let dailyData = try Data(contentsOf: dailyURL)
        XCTAssertEqual(Data(dailyData.prefix(4)), pdfMagic)

        // 切换周报后重新加载。
        vm.isWeekly = true
        await vm.load(container: container)
        XCTAssertNil(vm.errorMessage)
        XCTAssertEqual(vm.report?.isWeekly, true)
        XCTAssertEqual(vm.report?.targetDate, date)
        let weeklyURL = try XCTUnwrap(vm.pdfURL)
        XCTAssertTrue(weeklyURL.lastPathComponent.contains("weekly"))
        let weeklyData = try Data(contentsOf: weeklyURL)
        XCTAssertEqual(Data(weeklyData.prefix(4)), pdfMagic)

        // 日期导航边界。
        vm.selectPreviousDay()
        XCTAssertEqual(vm.targetDate, "2026-06-14")
        XCTAssertFalse(vm.isTodaySelected)
        XCTAssertTrue(vm.canSelectNextDay())
        vm.selectNextDay()
        XCTAssertEqual(vm.targetDate, date)
        vm.selectNextDay()
        XCTAssertEqual(vm.targetDate, date, "不允许越过今天")
    }

    func test_viewModel_invalidDate_setsError() async throws {
        let container = try makeContainer()
        let fixed = fixedNow
        let fixedTz = tz
        let vm = ReportViewModel(now: { fixed }, timeZone: fixedTz)
        vm.targetDate = "2026-02-30"
        await vm.load(container: container)
        XCTAssertNotNil(vm.errorMessage)
        XCTAssertNil(vm.report)
        XCTAssertNil(vm.pdfURL)
    }
}
