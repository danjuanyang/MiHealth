import Foundation
import XCTest
@testable import MiHealth

/// 任务 9：Schema / HealthDatabase / MetricStore 单元测试。
/// 全部使用内存库（`:memory:`），不依赖磁盘路径与当前时间（裁剪以当前日期动态计算）。
final class StorageTests: XCTestCase {

    private let tz = "Asia/Shanghai"

    private func makeStore() throws -> MetricStore {
        try MetricStore(path: ":memory:")
    }

    // MARK: - 构造辅助

    private func makeSleep(
        start: Int,
        end: Int,
        durationMin: Int,
        deepMin: Int,
        lightMin: Int,
        remMin: Int,
        awakeMin: Int,
        efficiency: Int = 90,
        stages: [SleepStage] = [],
        avgHrvMs: Double? = nil,
        minHrvMs: Double? = nil,
        maxHrvMs: Double? = nil,
        hrvAnalysisTimeSec: Int? = nil,
        avgHr: Int? = nil,
        tzOffsetMin: Int? = nil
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
            stages: stages,
            avgHrvMs: avgHrvMs,
            minHrvMs: minHrvMs,
            maxHrvMs: maxHrvMs,
            hrvAnalysisTimeSec: hrvAnalysisTimeSec,
            avgHr: avgHr,
            breathRate: nil,
            breathQuality: nil,
            tzIn15Min: nil,
            tzOffsetMin: tzOffsetMin
        )
    }

    private func makeWorkout(
        start: Int,
        end: Int,
        sportKey: String = "outdoor_running",
        category: String = "running",
        durationSec: Int,
        distanceM: Double? = nil,
        calories: Double? = nil,
        avgHr: Int? = nil,
        avgStrideCm: Int? = nil,
        tzOffsetMin: Int? = nil
    ) -> WorkoutRecord {
        WorkoutRecord(
            startTime: start,
            endTime: end,
            sportKey: sportKey,
            category: category,
            sportType: nil,
            durationSec: durationSec,
            distanceM: distanceM,
            calories: calories,
            avgHr: avgHr,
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
            avgStrideCm: avgStrideCm,
            avgGroundContactMs: nil,
            tzOffsetMin: tzOffsetMin,
            weatherTempC: nil,
            weatherHumidityPct: nil,
            weatherDewPointC: nil,
            weatherCityId: nil
        )
    }

    private func countRows(_ db: HealthDatabase, _ table: String) throws -> Int {
        try db.rowCount(of: table)
    }

    // MARK: - 步骤 4.1 建表成功

    func test_schema_creates_all_tables_and_indexes() throws {
        let db = try HealthDatabase(path: ":memory:")
        let tables = Set(try db.sqliteMasterNames(type: "table"))
        for name in Schema.tableNames {
            XCTAssertTrue(tables.contains(name), "missing table \(name), got \(tables)")
        }
        // 仅业务表 + GRDB 迁移表（grdb_migrations）。
        XCTAssertEqual(tables.count, Schema.tableNames.count + 1)

        let indexes = Set(try db.sqliteMasterNames(type: "index"))
        for name in Schema.indexNames {
            XCTAssertTrue(indexes.contains(name), "missing index \(name), got \(indexes)")
        }

        // schema_version 写入 kv_store。
        let version = try db.kvString("schema_version")
        XCTAssertEqual(version, String(Schema.SCHEMA_VERSION))
        XCTAssertEqual(Schema.SCHEMA_VERSION, 7)
    }

    // MARK: - 步骤 4.2 upsertBatch 与各范围查询

    func test_upsertBatch_and_all_range_queries() throws {
        let store = try makeStore()
        // 2026-11-30 23:30 UTC = 2026-12-01 07:30 Asia/Shanghai；2026-12-01 12:00 UTC = 2026-12-01 20:00 Asia/Shanghai。
        let tsA = 1_796_081_400 // 2026-11-30 23:30 UTC → 上海 2026-12-01 07:30
        let tsB = 1_796_126_400 // 2026-12-01 12:00 UTC → 上海 2026-12-01 20:00
        let tsC = tsA + 420 * 60 // 睡眠 endTime：上海 2026-12-01 14:30

        let batch = ParsedSyncBatch(
            heartRate: [
                HeartRateSample(timestamp: tsA, bpm: 70, source: "heart_rate", tzOffsetMin: nil),
                HeartRateSample(timestamp: tsB, bpm: 62, source: "heart_rate", tzOffsetMin: nil),
            ],
            restingHr: [RestingHrSample(timestamp: tsA, date: "2026-12-01", bpm: 55, tzOffsetMin: nil)],
            sleep: [
                makeSleep(
                    start: tsA, end: tsC, durationMin: 420, deepMin: 100, lightMin: 240, remMin: 80,
                    awakeMin: 0, avgHrvMs: 48.5, minHrvMs: 30.0, maxHrvMs: 70.0, hrvAnalysisTimeSec: 12_000,
                    avgHr: 58, tzOffsetMin: nil
                ),
            ],
            spo2: [
                SpO2Sample(timestamp: tsA, value: 97, tzOffsetMin: nil),
                SpO2Sample(timestamp: tsB, value: 99, tzOffsetMin: nil),
            ],
            steps: [
                StepsRecord(timestamp: tsA, steps: 120, tzOffsetMin: nil),
                StepsRecord(timestamp: tsB, steps: 300, tzOffsetMin: nil),
            ],
            calories: [
                CaloriesRecord(timestamp: tsA, calories: 40, tzOffsetMin: nil),
                CaloriesRecord(timestamp: tsB, calories: 65, tzOffsetMin: nil),
            ],
            workouts: [
                makeWorkout(
                    start: tsA, end: tsB, durationSec: 1800, distanceM: 5000, calories: 320.5,
                    avgHr: 145, avgStrideCm: 110, tzOffsetMin: nil
                ),
            ],
            stress: [
                StressSample(timestamp: tsA, value: 35, source: "autonomic", tzOffsetMin: nil),
                StressSample(timestamp: tsB, value: 42, source: "autonomic", tzOffsetMin: nil),
            ]
        )

        let counts = try store.upsertBatch(batch, timeZone: tz)
        XCTAssertEqual(counts.heartRate, 2)
        XCTAssertEqual(counts.restingHr, 1)
        XCTAssertEqual(counts.sleep, 1)
        XCTAssertEqual(counts.spo2, 2)
        XCTAssertEqual(counts.steps, 2)
        XCTAssertEqual(counts.calories, 2)
        XCTAssertEqual(counts.workouts, 1)
        XCTAssertEqual(counts.stress, 2)
        XCTAssertEqual(counts.hrvSessionsFound, 1)

        let start = "2026-12-01"
        let end = "2026-12-02"

        // heart_rate：按 date 分组、ts 升序。
        let hr = store.getHeartRateByDateRange(start, end)
        XCTAssertEqual(hr.keys.sorted(), ["2026-12-01"])
        XCTAssertEqual(hr["2026-12-01"]?.map { $0.timestamp }, [tsA, tsB])
        XCTAssertEqual(hr["2026-12-01"]?.map { $0.bpm }, [70, 62])
        XCTAssertEqual(hr["2026-12-01"]?.first?.source, "heart_rate")

        // resting_hr_daily
        XCTAssertEqual(store.getRestingHrRange(start, end), ["2026-12-01": 55])
        XCTAssertEqual(store.getRestingHrRange("2026-12-02", "2026-12-03"), [:])

        // sleep：date 由 endTime 按 tz 决定（tsC → 上海 2026-12-01）。
        let sleepRows = store.getSleepSessionsByDateRange(start, end)
        XCTAssertEqual(sleepRows.count, 1)
        XCTAssertEqual(sleepRows.first?.date, "2026-12-01")
        XCTAssertEqual(sleepRows.first?.session.avgHrvMs, 48.5)
        XCTAssertEqual(sleepRows.first?.session.deepMin, 100)
        XCTAssertEqual(sleepRows.first?.session.avgHr, 58)
        XCTAssertEqual(store.getSleepSessionsByDateRange("2026-12-02", "2026-12-03"), [])

        // spo2：按 date 汇总 value 数组。
        let spo2 = store.getSpO2ByDateRange(start, end)
        XCTAssertEqual(spo2, ["2026-12-01": [97, 99]])
        let spo2Samples = store.getSpO2SamplesWithTimestampsByDateRange(start, end)
        XCTAssertEqual(spo2Samples.map { $0.timestamp }, [tsA, tsB])
        XCTAssertEqual(spo2Samples.map { $0.value }, [97, 99])

        // stress：按 date 分组。
        let stress = store.getStressByDateRange(start, end)
        XCTAssertEqual(stress["2026-12-01"]?.map { $0.value }, [35, 42])
        XCTAssertEqual(stress["2026-12-01"]?.first?.source, "autonomic")
        XCTAssertEqual(stress["2026-12-01"]?.map { $0.timestamp }, [tsA, tsB])

        // steps / calories：按 date 求和。
        XCTAssertEqual(store.getStepsByDateRange(start, end), ["2026-12-01": 420])
        let hourly = store.getHourlyStepsByDateRange(start, end)
        XCTAssertEqual(hourly["2026-12-01"]?.map { $0.ts }, [tsA, tsB])
        XCTAssertEqual(hourly["2026-12-01"]?.map { $0.steps }, [120, 300])
        XCTAssertEqual(store.getCaloriesByDateRange(start, end), ["2026-12-01": 105])

        // workouts
        let workouts = store.getWorkoutsByDateRange(start, end)
        XCTAssertEqual(workouts.count, 1)
        XCTAssertEqual(workouts.first?.date, "2026-12-01")
        XCTAssertEqual(workouts.first?.workout.sportKey, "outdoor_running")
        XCTAssertEqual(workouts.first?.workout.distanceM, 5000)
        XCTAssertEqual(workouts.first?.workout.avgStrideCm, 110)

        // 范围外查询返回空。
        XCTAssertEqual(store.getHeartRateByDateRange("2026-12-02", "2026-12-03"), [:])
        XCTAssertEqual(store.getStepsByDateRange("2026-12-02", "2026-12-03"), [:])
        XCTAssertEqual(store.getWorkoutsByDateRange("2026-12-02", "2026-12-03"), [])
        XCTAssertEqual(store.getStressByDateRange("2026-12-02", "2026-12-03"), [:])
        XCTAssertEqual(try store.getLatestHeartRateTimestamp(), tsB)
    }

    // MARK: - 步骤 4.3 同主键重复 sync 为覆盖而非重复

    func test_upsertBatch_same_timestamp_overwrites_not_duplicates() throws {
        let store = try makeStore()
        let ts = 1_796_082_000 // 2026-11-30 23:40 UTC → 上海 2026-12-01 07:40

        let first = ParsedSyncBatch(
            heartRate: [HeartRateSample(timestamp: ts, bpm: 70, source: "heart_rate", tzOffsetMin: nil)],
            restingHr: [RestingHrSample(timestamp: ts, date: "2026-12-01", bpm: 55, tzOffsetMin: nil)],
            sleep: [],
            spo2: [SpO2Sample(timestamp: ts, value: 97, tzOffsetMin: nil)],
            steps: [StepsRecord(timestamp: ts, steps: 100, tzOffsetMin: nil)],
            calories: [CaloriesRecord(timestamp: ts, calories: 30, tzOffsetMin: nil)],
            workouts: [
                makeWorkout(start: ts, end: ts + 1800, durationSec: 1800, distanceM: 4000, avgHr: 140, tzOffsetMin: nil),
            ],
            stress: [StressSample(timestamp: ts, value: 30, source: "autonomic", tzOffsetMin: nil)]
        )
        let second = ParsedSyncBatch(
            heartRate: [HeartRateSample(timestamp: ts, bpm: 88, source: "heart_rate", tzOffsetMin: nil)],
            restingHr: [RestingHrSample(timestamp: ts, date: "2026-12-01", bpm: 52, tzOffsetMin: nil)],
            sleep: [],
            spo2: [SpO2Sample(timestamp: ts, value: 95, tzOffsetMin: nil)],
            steps: [StepsRecord(timestamp: ts, steps: 150, tzOffsetMin: nil)],
            calories: [CaloriesRecord(timestamp: ts, calories: 45, tzOffsetMin: nil)],
            workouts: [
                makeWorkout(start: ts, end: ts + 1800, durationSec: 1800, distanceM: 4200, avgHr: 148, tzOffsetMin: nil),
            ],
            stress: [StressSample(timestamp: ts, value: 55, source: "autonomic", tzOffsetMin: nil)]
        )

        _ = try store.upsertBatch(first, timeZone: tz)
        _ = try store.upsertBatch(second, timeZone: tz)

        let day = "2026-12-01"
        let hr = store.getHeartRateByDateRange(day, day)
        XCTAssertEqual(hr[day]?.count, 1)
        XCTAssertEqual(hr[day]?.first?.bpm, 88)

        XCTAssertEqual(store.getRestingHrRange(day, day), [day: 52])
        XCTAssertEqual(store.getSpO2ByDateRange(day, day), [day: [95]])
        XCTAssertEqual(store.getSpO2SamplesWithTimestampsByDateRange(day, day).count, 1)
        XCTAssertEqual(store.getStepsByDateRange(day, day), [day: 150])
        XCTAssertEqual(store.getHourlyStepsByDateRange(day, day)[day]?.count, 1)
        XCTAssertEqual(store.getCaloriesByDateRange(day, day), [day: 45])
        XCTAssertEqual(store.getStressByDateRange(day, day)[day]?.count, 1)
        XCTAssertEqual(store.getStressByDateRange(day, day)[day]?.first?.value, 55)

        let workouts = store.getWorkoutsByDateRange(day, day)
        XCTAssertEqual(workouts.count, 1)
        XCTAssertEqual(workouts.first?.workout.distanceM, 4200)
        XCTAssertEqual(workouts.first?.workout.avgHr, 148)

        // 步骤 4.7：getLatestHeartRateTimestamp 返回最大 ts。
        XCTAssertEqual(try store.getLatestHeartRateTimestamp(), ts)
    }

    // MARK: - 步骤 4.4 睡眠重叠两行合并保留 HRV

    func test_sleep_overlapping_rows_merge_and_keep_hrv() throws {
        let store = try makeStore()
        // 整夜主行：无 HRV；短片段：带 HRV，与主行重叠（start 差 60s，远小于 300s 或 ≥50% 重叠）。
        let nightStart = 1_796_090_000 // 2026-12-01 03:13 UTC → 上海 2026-12-01 11:13（作为固定 ts）
        let nightEnd = nightStart + 420 * 60
        let fragmentStart = nightStart + 60
        let fragmentEnd = nightStart + 60 * 60

        // 分两次同步（先整夜，后 HRV 片段），走库中现有行合并路径。
        let night = makeSleep(
            start: nightStart, end: nightEnd, durationMin: 420, deepMin: 100, lightMin: 240, remMin: 80,
            awakeMin: 0, efficiency: 90
        )
        _ = try store.upsertBatch(
            ParsedSyncBatch(
                heartRate: [], restingHr: [], sleep: [night], spo2: [], steps: [], calories: [], workouts: []
            ),
            timeZone: tz
        )

        let fragment = makeSleep(
            start: fragmentStart, end: fragmentEnd, durationMin: 60, deepMin: 0, lightMin: 0, remMin: 0,
            awakeMin: 0, efficiency: 0, avgHrvMs: 52.5, minHrvMs: 35.0, maxHrvMs: 72.0,
            hrvAnalysisTimeSec: 10_000, avgHr: 57
        )
        _ = try store.upsertBatch(
            ParsedSyncBatch(
                heartRate: [], restingHr: [], sleep: [fragment], spo2: [], steps: [], calories: [], workouts: []
            ),
            timeZone: tz
        )

        let day = TimeUtil.formatDateInTz(nightEnd, timeZone: tz)
        let rows = store.getSleepSessionsByDateRange(day, day)
        XCTAssertEqual(rows.count, 2, "different start_ts keys → two rows stored")

        // 读取侧去重后应合为 1 行并保留 HRV/HR 信号。
        let deduped = Dedupe.dedupeStoredSleepRows(rows)
        XCTAssertEqual(deduped.count, 1)
        XCTAssertEqual(deduped[0].session.avgHrvMs, 52.5)
        XCTAssertEqual(deduped[0].session.minHrvMs, 35.0)
        XCTAssertEqual(deduped[0].session.maxHrvMs, 72.0)
        XCTAssertEqual(deduped[0].session.avgHr, 57)
        XCTAssertEqual(deduped[0].session.durationMin, 420, "short HRV fragment must not truncate the full night")
        XCTAssertEqual(deduped[0].session.deepMin, 100)
    }

    func test_sleep_same_start_ts_merges_in_place_and_keeps_hrv() throws {
        let store = try makeStore()
        let start = 1_796_090_000
        let end = start + 420 * 60
        let day = TimeUtil.formatDateInTz(end, timeZone: tz)

        let plain = makeSleep(
            start: start, end: end, durationMin: 420, deepMin: 100, lightMin: 240, remMin: 80, awakeMin: 0
        )
        let withHrv = makeSleep(
            start: start, end: end, durationMin: 420, deepMin: 100, lightMin: 240, remMin: 80, awakeMin: 0,
            avgHrvMs: 60.0, minHrvMs: 40.0, maxHrvMs: 80.0, avgHr: 56
        )
        _ = try store.upsertBatch(
            ParsedSyncBatch(heartRate: [], restingHr: [], sleep: [plain], spo2: [], steps: [], calories: [], workouts: []),
            timeZone: tz
        )
        _ = try store.upsertBatch(
            ParsedSyncBatch(heartRate: [], restingHr: [], sleep: [withHrv], spo2: [], steps: [], calories: [], workouts: []),
            timeZone: tz
        )

        let rows = store.getSleepSessionsByDateRange(day, day)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].session.avgHrvMs, 60.0)
        XCTAssertEqual(rows[0].session.minHrvMs, 40.0)
        XCTAssertEqual(rows[0].session.maxHrvMs, 80.0)
        XCTAssertEqual(rows[0].session.avgHr, 56)
        XCTAssertEqual(rows[0].session.durationMin, 420)

        // 再同步无 HRV 的短片段（同 start_ts）：核心几何不降级，HRV 保留。
        let short = makeSleep(
            start: start, end: start + 60 * 60, durationMin: 60, deepMin: 0, lightMin: 0, remMin: 0, awakeMin: 0
        )
        _ = try store.upsertBatch(
            ParsedSyncBatch(heartRate: [], restingHr: [], sleep: [short], spo2: [], steps: [], calories: [], workouts: []),
            timeZone: tz
        )
        let after = store.getSleepSessionsByDateRange(day, day)
        XCTAssertEqual(after.count, 1)
        XCTAssertEqual(after[0].session.durationMin, 420)
        XCTAssertEqual(after[0].session.deepMin, 100)
        XCTAssertEqual(after[0].session.avgHrvMs, 60.0)
    }

    func test_sleep_duplicate_in_same_batch_dedupes() throws {
        let store = try makeStore()
        let start = 1_796_100_000
        let end = start + 420 * 60
        let day = TimeUtil.formatDateInTz(end, timeZone: tz)

        let fullNight = makeSleep(
            start: start, end: end, durationMin: 420, deepMin: 100, lightMin: 240, remMin: 80, awakeMin: 0,
            efficiency: 91
        )
        let hrvFragment = makeSleep(
            start: start + 60, end: start + 60 * 60, durationMin: 60, deepMin: 0, lightMin: 0, remMin: 0,
            awakeMin: 0, efficiency: 0, avgHrvMs: 51.0, minHrvMs: 33.0, maxHrvMs: 70.0, avgHr: 58
        )
        let counts = try store.upsertBatch(
            ParsedSyncBatch(
                heartRate: [], restingHr: [], sleep: [fullNight, hrvFragment], spo2: [], steps: [], calories: [],
                workouts: []
            ),
            timeZone: tz
        )
        XCTAssertEqual(counts.sleep, 2)
        XCTAssertEqual(counts.hrvSessionsFound, 1)

        let rows = store.getSleepSessionsByDateRange(day, day)
        XCTAssertEqual(rows.count, 1, "overlapping rows in one batch should collapse to one row")
        XCTAssertEqual(rows[0].session.avgHrvMs, 51.0)
        XCTAssertEqual(rows[0].session.avgHr, 58)
        XCTAssertEqual(rows[0].session.durationMin, 420)
    }

    // MARK: - 步骤 4.5 pruneOldData

    func test_pruneOldData_deletes_old_samples_but_keeps_older_sleep() throws {
        let store = try makeStore()
        let nowSec = Int(Date().timeIntervalSince1970)
        let today = TimeUtil.formatDateInTz(nowSec, timeZone: tz)
        let sampleOldDate = TimeUtil.shiftIsoDate(today, -156) // < today-155 → 删除
        let sleepOldDate = TimeUtil.shiftIsoDate(today, -300) // ≥ today-365 → 保留
        let hrFreshDate = TimeUtil.shiftIsoDate(today, -10) // 保留

        func epoch(date: String, hour: Int = 12) -> Int {
            // 用 TimeUtil.formatDateInTz 反查：从该日期 00:00 UTC 起以 1h 步进找到第一个本地日期匹配的小时。
            let parts = date.split(separator: "-").compactMap { Int($0) }
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = TimeZone(identifier: "UTC")!
            var comps = DateComponents()
            comps.year = parts[0]; comps.month = parts[1]; comps.day = parts[2]; comps.hour = 0
            let base = cal.date(from: comps)!.timeIntervalSince1970
            // 对 Asia/Shanghai（UTC+8），本地 12:00 对应 UTC 04:00。
            return Int(base) + (hour - 8) * 3600
        }

        let tsOld = epoch(date: sampleOldDate) // 本地 12:00
        XCTAssertEqual(TimeUtil.formatDateInTz(tsOld, timeZone: tz), sampleOldDate)
        let tsFresh = epoch(date: hrFreshDate)
        XCTAssertEqual(TimeUtil.formatDateInTz(tsFresh, timeZone: tz), hrFreshDate)
        let tsSleepOld = epoch(date: sleepOldDate)
        XCTAssertEqual(TimeUtil.formatDateInTz(tsSleepOld, timeZone: tz), sleepOldDate)

        let batch = ParsedSyncBatch(
            heartRate: [
                HeartRateSample(timestamp: tsOld, bpm: 60, source: "heart_rate", tzOffsetMin: nil),
                HeartRateSample(timestamp: tsFresh, bpm: 62, source: "heart_rate", tzOffsetMin: nil),
            ],
            restingHr: [
                RestingHrSample(timestamp: tsOld, date: sampleOldDate, bpm: 50, tzOffsetMin: nil),
                RestingHrSample(timestamp: tsFresh, date: hrFreshDate, bpm: 52, tzOffsetMin: nil),
            ],
            sleep: [
                makeSleep(
                    start: tsSleepOld, end: tsSleepOld + 420 * 60, durationMin: 420, deepMin: 100,
                    lightMin: 240, remMin: 80, awakeMin: 0
                ),
            ],
            spo2: [
                SpO2Sample(timestamp: tsOld, value: 96, tzOffsetMin: nil),
                SpO2Sample(timestamp: tsFresh, value: 98, tzOffsetMin: nil),
            ],
            steps: [
                StepsRecord(timestamp: tsOld, steps: 500, tzOffsetMin: nil),
                StepsRecord(timestamp: tsFresh, steps: 600, tzOffsetMin: nil),
            ],
            calories: [
                CaloriesRecord(timestamp: tsOld, calories: 50, tzOffsetMin: nil),
                CaloriesRecord(timestamp: tsFresh, calories: 60, tzOffsetMin: nil),
            ],
            workouts: [
                makeWorkout(start: tsOld, end: tsOld + 1800, durationSec: 1800),
                makeWorkout(start: tsFresh, end: tsFresh + 1800, durationSec: 1800),
            ],
            stress: [
                StressSample(timestamp: tsOld, value: 30, source: "autonomic", tzOffsetMin: nil),
                StressSample(timestamp: tsFresh, value: 31, source: "autonomic", tzOffsetMin: nil),
            ]
        )
        _ = try store.upsertBatch(batch, timeZone: tz)

        try store.pruneOldData(timeZone: tz) // 默认 retentionDays = 155

        let fullRangeStart = TimeUtil.shiftIsoDate(today, -400)
        let fullRangeEnd = today

        // HR / SpO2 / Stress：156 天前被删，10 天前保留。
        XCTAssertEqual(Set(store.getHeartRateByDateRange(fullRangeStart, fullRangeEnd).keys), [hrFreshDate])
        XCTAssertEqual(Set(store.getSpO2ByDateRange(fullRangeStart, fullRangeEnd).keys), [hrFreshDate])
        XCTAssertEqual(Set(store.getStressByDateRange(fullRangeStart, fullRangeEnd).keys), [hrFreshDate])
        // 每日汇总表：300 天前 vs 156 天前都在 365 天窗口内 → 均保留。
        XCTAssertEqual(Set(store.getRestingHrRange(fullRangeStart, fullRangeEnd).keys), [sampleOldDate, hrFreshDate])
        XCTAssertEqual(Set(store.getStepsByDateRange(fullRangeStart, fullRangeEnd).keys), [sampleOldDate, hrFreshDate])
        XCTAssertEqual(Set(store.getCaloriesByDateRange(fullRangeStart, fullRangeEnd).keys), [sampleOldDate, hrFreshDate])
        XCTAssertEqual(Set(store.getWorkoutsByDateRange(fullRangeStart, fullRangeEnd).map { $0.date }), [sampleOldDate, hrFreshDate])
        // 睡眠：300 天前保留。
        let sleepRows = store.getSleepSessionsByDateRange(fullRangeStart, fullRangeEnd)
        XCTAssertEqual(sleepRows.map { $0.date }, [sleepOldDate])

        // 超过 365 天的每日汇总也会被删除：补一条 366 天前的步数记录并再次 prune。
        let dailyOldDate = TimeUtil.shiftIsoDate(today, -366)
        let tsDailyOld = epoch(date: dailyOldDate)
        XCTAssertEqual(TimeUtil.formatDateInTz(tsDailyOld, timeZone: tz), dailyOldDate)
        _ = try store.upsertBatch(
            ParsedSyncBatch(
                heartRate: [], restingHr: [], sleep: [], spo2: [],
                steps: [StepsRecord(timestamp: tsDailyOld, steps: 777, tzOffsetMin: nil)],
                calories: [], workouts: []
            ),
            timeZone: tz
        )
        XCTAssertEqual(store.getStepsByDateRange(fullRangeStart, fullRangeEnd)[dailyOldDate], 777)
        try store.pruneOldData(timeZone: tz)
        XCTAssertNil(store.getStepsByDateRange(fullRangeStart, fullRangeEnd)[dailyOldDate])
        // 10 天前的保留；300 天前的睡眠仍保留。
        XCTAssertEqual(store.getStepsByDateRange(fullRangeStart, fullRangeEnd)[hrFreshDate], 600)
        XCTAssertEqual(store.getSleepSessionsByDateRange(fullRangeStart, fullRangeEnd).map { $0.date }, [sleepOldDate])
    }

    // MARK: - 步骤 4.6 saveUserProfile

    func test_saveUserProfile_ignores_out_of_range_fields_and_persists() throws {
        let store = try makeStore()
        XCTAssertEqual(store.getUserProfile(), UserProfileSettings.defaultProfile)

        var patch = UserProfilePatch()
        patch.age = 5 // 越界（10...110）→ 忽略，保留默认 30
        patch.sex = "robot" // 非法 → 忽略
        patch.heightCm = .value(175)
        patch.weightKg = .value(70.26) // 四舍五入到 1 位小数 → 70.3
        patch.customMaxHr = .value(500) // 越界（120...230）→ 忽略
        patch.baseSleepNeedMin = 480
        patch.stepGoal = 12000
        patch.language = "en"
        patch.stressSource = "device"
        patch.syncIntervalMinutes = 30
        patch.weatherHeatAdjust = true
        patch.weatherLat = .value(25.0478)
        patch.weatherLon = .value(121.5319)
        patch.weatherTzOffsetMin = .value(480)

        let saved = try store.saveUserProfile(patch)
        XCTAssertEqual(saved.age, 30)
        XCTAssertEqual(saved.sex, "male")
        XCTAssertEqual(saved.heightCm, 175)
        XCTAssertEqual(saved.weightKg ?? 0, 70.3, accuracy: 1e-9)
        XCTAssertNil(saved.customMaxHr)
        XCTAssertEqual(saved.baseSleepNeedMin, 480)
        XCTAssertEqual(saved.stepGoal, 12000)
        XCTAssertEqual(saved.language, "en")
        XCTAssertEqual(saved.stressSource, "device")
        XCTAssertEqual(saved.syncIntervalMinutes, 30)
        XCTAssertTrue(saved.weatherHeatAdjust)
        XCTAssertEqual(saved.weatherLat ?? 0, 25.0, accuracy: 1e-9)
        XCTAssertEqual(saved.weatherLon ?? 0, 121.5, accuracy: 1e-9)
        XCTAssertEqual(saved.weatherTzOffsetMin, 480)

        // 新实例（独立内存库）互不影响；原 store 能读回。
        let reloadedDb = try HealthDatabase(path: ":memory:")
        let reloaded = MetricStore(reloadedDb)
        XCTAssertEqual(reloaded.getUserProfile(), UserProfileSettings.defaultProfile)
        XCTAssertEqual(store.getUserProfile(), saved)

        // 二次部分更新：未提供的字段保留；显式 .null 清空。
        var second = UserProfilePatch()
        second.stepGoal = 9000
        second.heightCm = .null
        second.weightKg = .value(999) // 越界 → 保留 70.3
        let updated = try store.saveUserProfile(second)
        XCTAssertEqual(updated.stepGoal, 9000)
        XCTAssertNil(updated.heightCm)
        XCTAssertEqual(updated.weightKg ?? 0, 70.3, accuracy: 1e-9)
        XCTAssertEqual(updated.language, "en")
        XCTAssertEqual(store.getUserProfile(), updated)
    }

    // MARK: - 步骤 4.7 clearHealthMetrics 不清空 profile

    func test_clearHealthMetrics_clears_metrics_but_keeps_profile() throws {
        let store = try makeStore()
        var patch = UserProfilePatch()
        patch.age = 40
        patch.stepGoal = 10000
        let saved = try store.saveUserProfile(patch)

        var status = SyncStatusInfo()
        status.lastSyncAt = 1_796_082_000
        status.lastSyncStatus = .ok
        status.lastCounts = SyncCounts(
            heartRate: 1, restingHr: 1, sleep: 1, spo2: 1, steps: 1, calories: 1, workouts: 1, stress: 1,
            hrvSessionsFound: 0
        )
        try store.saveSyncStatus(status)

        let ts = 1_796_082_000
        _ = try store.upsertBatch(
            ParsedSyncBatch(
                heartRate: [HeartRateSample(timestamp: ts, bpm: 70, source: "heart_rate", tzOffsetMin: nil)],
                restingHr: [RestingHrSample(timestamp: ts, date: "2026-12-01", bpm: 55, tzOffsetMin: nil)],
                sleep: [
                    makeSleep(
                        start: ts, end: ts + 420 * 60, durationMin: 420, deepMin: 100, lightMin: 240,
                        remMin: 80, awakeMin: 0
                    ),
                ],
                spo2: [SpO2Sample(timestamp: ts, value: 97, tzOffsetMin: nil)],
                steps: [StepsRecord(timestamp: ts, steps: 100, tzOffsetMin: nil)],
                calories: [CaloriesRecord(timestamp: ts, calories: 30, tzOffsetMin: nil)],
                workouts: [makeWorkout(start: ts, end: ts + 1800, durationSec: 1800)],
                stress: [StressSample(timestamp: ts, value: 30, source: "autonomic", tzOffsetMin: nil)]
            ),
            timeZone: tz
        )

        try store.clearHealthMetrics()

        // 8 张指标表清空。
        XCTAssertEqual(store.getHeartRateByDateRange("2026-12-01", "2026-12-02"), [:])
        XCTAssertEqual(store.getRestingHrRange("2026-12-01", "2026-12-02"), [:])
        XCTAssertEqual(store.getSleepSessionsByDateRange("2026-12-01", "2026-12-02"), [])
        XCTAssertEqual(store.getSpO2ByDateRange("2026-12-01", "2026-12-02"), [:])
        XCTAssertEqual(store.getSpO2SamplesWithTimestampsByDateRange("2026-12-01", "2026-12-02"), [])
        XCTAssertEqual(store.getStressByDateRange("2026-12-01", "2026-12-02"), [:])
        XCTAssertEqual(store.getStepsByDateRange("2026-12-01", "2026-12-02"), [:])
        XCTAssertEqual(store.getHourlyStepsByDateRange("2026-12-01", "2026-12-02"), [:])
        XCTAssertEqual(store.getCaloriesByDateRange("2026-12-01", "2026-12-02"), [:])
        XCTAssertEqual(store.getWorkoutsByDateRange("2026-12-01", "2026-12-02"), [])
        XCTAssertNil(try store.getLatestHeartRateTimestamp())

        // profile 与 sync_status 均保留。
        XCTAssertEqual(store.getUserProfile(), saved)
        XCTAssertEqual(try store.getSyncStatus(), status)
    }

    // MARK: - Sync status / last user id / schema 保留键

    func test_sync_status_and_last_user_id_roundtrip() throws {
        let store = try makeStore()
        XCTAssertEqual(try store.getSyncStatus(), SyncStatusInfo.empty)
        XCTAssertNil(try store.getLastMiUserId())

        var status = SyncStatusInfo()
        status.lastSyncAt = 1_796_082_000
        status.lastSyncStatus = .ok
        status.lastSyncError = nil
        status.lastAttemptAt = 1_796_082_100
        status.consecutiveFailures = 0
        status.authExpired = false
        status.deviceModel = "miwear.watch.xiaomi_smart_band_9"
        status.lastCounts = SyncCounts(
            heartRate: 10, restingHr: 2, sleep: 1, spo2: 4, steps: 24, calories: 24, workouts: 1, stress: 6,
            hrvSessionsFound: 1
        )
        try store.saveSyncStatus(status)
        XCTAssertEqual(try store.getSyncStatus(), status)

        try store.setLastMiUserId("  1234567890  ")
        XCTAssertEqual(try store.getLastMiUserId(), "1234567890")
        try store.setLastMiUserId("   ")
        XCTAssertNil(try store.getLastMiUserId())
        try store.setLastMiUserId(nil)
        XCTAssertNil(try store.getLastMiUserId())

        // 清除指标保留 last_mi_user_id 与 user_profile（sync_status 也保留，由 SyncManager 显式重置）。
        try store.setLastMiUserId("user-a")
        try store.saveSyncStatus(status)
        try store.clearHealthMetrics()
        XCTAssertEqual(try store.getLastMiUserId(), "user-a")
        XCTAssertEqual(try store.getSyncStatus(), status)
        XCTAssertEqual(store.getUserProfile(), UserProfileSettings.defaultProfile)
    }

    func test_duplicate_kv_keys_stay_single_row() throws {
        let db = try HealthDatabase(path: ":memory:")
        let store = MetricStore(db)
        try store.setLastMiUserId("a")
        try store.setLastMiUserId("b")
        try store.saveSyncStatus(.empty)
        try store.saveSyncStatus(.empty)
        let kvCount = try countRows(db, "kv_store")
        // schema_version + last_mi_user_id + sync_status
        XCTAssertEqual(kvCount, 3)
    }

    // MARK: - 默认路径 / 文件库

    func test_file_backed_database_persists_across_reopen() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MiHealthStorageTests-\(UUID().uuidString)", isDirectory: true)
        let path = dir.appendingPathComponent("nested/mihealth.sqlite").path
        defer { try? FileManager.default.removeItem(at: dir) }

        do {
            let store = try MetricStore(path: path)
            var patch = UserProfilePatch()
            patch.age = 45
            _ = try store.saveUserProfile(patch)
            let ts = 1_796_082_000
            _ = try store.upsertBatch(
                ParsedSyncBatch(
                    heartRate: [HeartRateSample(timestamp: ts, bpm: 66, source: "heart_rate", tzOffsetMin: nil)],
                    restingHr: [], sleep: [], spo2: [], steps: [], calories: [], workouts: []
                ),
                timeZone: tz
            )
        }

        do {
            let reopened = try MetricStore(path: path)
            XCTAssertEqual(reopened.getUserProfile().age, 45)
            XCTAssertEqual(reopened.getHeartRateByDateRange("2026-12-01", "2026-12-02")["2026-12-01"]?.first?.bpm, 66)
        }

        // 重新打开不会重复迁移或丢数据；schema_version 仍为当前版本。
        do {
            let db = try HealthDatabase(path: path)
            XCTAssertEqual(try db.kvString("schema_version"), String(Schema.SCHEMA_VERSION))
            XCTAssertEqual(try db.rowCount(of: "heart_rate_samples"), 1)
        }
    }
}
