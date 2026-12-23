import XCTest
@testable import MiHealthCore

final class TimeSupportTests: XCTestCase {
    func testFormatDateWithTzOffsetMatchesOriginal() {
        // 2026-12-23 00:30:00 UTC = 2026-12-23 08:30 UTC+8
        let ts = 1797985800
        XCTAssertEqual(TimeSupport.formatDateWithTzOffset(epochSec: ts, tzOffsetMin: 480, fallbackTimeZone: "America/New_York"), "2026-12-23")
        // 同一时刻 UTC-5 为前一天
        XCTAssertEqual(TimeSupport.formatDateWithTzOffset(epochSec: ts, tzOffsetMin: -300, fallbackTimeZone: "UTC"), "2026-12-22")
        // 无偏移时回退时区
        XCTAssertEqual(TimeSupport.formatDateWithTzOffset(epochSec: ts, tzOffsetMin: nil, fallbackTimeZone: "Asia/Shanghai"), "2026-12-23")
        XCTAssertEqual(TimeSupport.formatDateWithTzOffset(epochSec: ts, tzOffsetMin: nil, fallbackTimeZone: "UTC"), "2026-12-23")
        XCTAssertFalse(TimeSupport.isValidTzOffsetMin(900))
        XCTAssertTrue(TimeSupport.isValidTzOffsetMin(-720))
        XCTAssertTrue(TimeSupport.isValidTzOffsetMin(840))
    }

    func testIsoDateShiftAndRange() {
        XCTAssertEqual(TimeSupport.shiftIsoDate("2026-03-01", deltaDays: -1), "2026-02-28")
        XCTAssertEqual(TimeSupport.shiftIsoDate("2024-03-01", deltaDays: -1), "2024-02-29")
        XCTAssertEqual(TimeSupport.shiftIsoDate("2026-12-31", deltaDays: 1), "2027-01-01")
        XCTAssertEqual(TimeSupport.buildDateList(endDate: "2026-12-23", count: 3), ["2026-12-21", "2026-12-22", "2026-12-23"])
    }

    func testLocalHourAndMinutes() {
        // 2026-12-23 00:30 UTC, Asia/Shanghai => 08:30
        let ts = 1797985800
        XCTAssertEqual(TimeSupport.getLocalHourInTz(epochSec: ts, timeZone: "Asia/Shanghai"), 8)
        XCTAssertEqual(TimeSupport.getLocalMinutesOfDay(epochSec: ts, timeZone: "Asia/Shanghai"), 510)
        XCTAssertEqual(TimeSupport.getLocalMinutesWithOffset(epochSec: ts, tzOffsetMin: 480, timeZone: "UTC"), 510)
        XCTAssertEqual(TimeSupport.floorToLocalHourWithOffset(epochSec: ts, tzOffsetMin: 480, fallbackTimeZone: nil), ts - 1800)
        XCTAssertEqual(TimeSupport.floorToLocalHourSec(epochSec: ts, timeZone: "UTC"), ts - 1800)
    }
}

final class StorageSchemaTests: XCTestCase {
    func testSchemaVersionAndTableCount() {
        XCTAssertEqual(StorageSchema.schemaVersion, 7)
        let tableStmts = StorageSchema.createStatements.filter { $0.hasPrefix("CREATE TABLE") }
        // 原版 8 张指标表 + kv_store + 扩展 body_composition
        XCTAssertEqual(tableStmts.count, 10)
    }

    func testColumnDefinitionsMatchOriginalSchema() {
        let create = Dictionary(
            uniqueKeysWithValues: StorageSchema.createStatements
                .filter { $0.hasPrefix("CREATE TABLE") }
                .map { stmt -> (String, String) in
                    let name = stmt.split(separator: " ").first(where: { $0 != "CREATE" && $0 != "TABLE" && $0 != "IF" && $0 != "NOT" && $0 != "EXISTS" }) ?? ""
                    return (String(name), stmt)
                }
        )
        let expected: [String: [String]] = [
            "kv_store": ["key TEXT PRIMARY KEY", "value TEXT NOT NULL", "updated_at INTEGER NOT NULL"],
            "heart_rate_samples": ["ts INTEGER NOT NULL", "date TEXT NOT NULL", "bpm INTEGER NOT NULL", "source TEXT NOT NULL DEFAULT 'heart_rate'", "PRIMARY KEY (ts)"],
            "resting_hr_daily": ["date TEXT NOT NULL", "ts INTEGER NOT NULL", "bpm INTEGER NOT NULL", "PRIMARY KEY (date)"],
            "sleep_sessions": [
                "start_ts INTEGER NOT NULL", "end_ts INTEGER NOT NULL", "date TEXT NOT NULL",
                "duration_min INTEGER NOT NULL", "deep_min INTEGER NOT NULL", "light_min INTEGER NOT NULL",
                "rem_min INTEGER NOT NULL", "awake_min INTEGER NOT NULL", "efficiency INTEGER NOT NULL",
                "stages_json TEXT NOT NULL", "avg_hrv REAL", "min_hrv REAL", "max_hrv REAL",
                "hrv_ts INTEGER", "avg_hr INTEGER", "in_bed_start_ts INTEGER", "in_bed_end_ts INTEGER",
                "breath_rate REAL", "breath_quality INTEGER", "tz_offset_min INTEGER", "PRIMARY KEY (start_ts)",
            ],
            "spo2_samples": ["ts INTEGER NOT NULL", "date TEXT NOT NULL", "value INTEGER NOT NULL", "PRIMARY KEY (ts)"],
            "stress_samples": ["ts INTEGER NOT NULL", "date TEXT NOT NULL", "value INTEGER NOT NULL", "source TEXT NOT NULL DEFAULT 'stress'", "PRIMARY KEY (ts)"],
            "steps_hourly": ["ts INTEGER NOT NULL", "date TEXT NOT NULL", "steps INTEGER NOT NULL", "PRIMARY KEY (ts)"],
            "calories_hourly": ["ts INTEGER NOT NULL", "date TEXT NOT NULL", "calories INTEGER NOT NULL", "PRIMARY KEY (ts)"],
            "workouts": [
                "start_ts INTEGER NOT NULL", "end_ts INTEGER NOT NULL", "date TEXT NOT NULL",
                "sport_key TEXT NOT NULL", "category TEXT NOT NULL", "sport_type INTEGER",
                "duration_sec INTEGER NOT NULL", "distance_m REAL", "calories REAL", "avg_hr INTEGER",
                "max_hr INTEGER", "min_hr INTEGER", "avg_pace REAL", "max_speed REAL", "steps INTEGER",
                "avg_cadence INTEGER", "zones_json TEXT NOT NULL", "elevation_gain_m REAL",
                "elevation_loss_m REAL", "aerobic_effect REAL", "anaerobic_effect REAL",
                "recovery_time_hours INTEGER", "avg_stride_cm INTEGER", "avg_ground_contact_ms INTEGER",
                "tz_offset_min INTEGER", "weather_temp_c REAL", "weather_humidity_pct INTEGER",
                "weather_dew_point_c REAL", "weather_city_id TEXT", "PRIMARY KEY (start_ts, sport_key)",
            ],
            "body_composition": [
                "ts INTEGER NOT NULL", "date TEXT NOT NULL", "weight_kg REAL NOT NULL",
                "body_fat_pct REAL", "impedance_ohm REAL", "lean_body_mass_kg REAL",
                "bmi REAL", "body_water_pct REAL", "muscle_mass_kg REAL", "bone_mass_kg REAL",
                "bmr_kcal REAL", "visceral_fat_level INTEGER", "source TEXT NOT NULL",
                "adapter_id TEXT", "note TEXT", "PRIMARY KEY (ts, source)",
            ],
        ]
        XCTAssertEqual(Set(create.keys), Set(expected.keys))
        for (table, cols) in expected {
            let ddl = create[table] ?? ""
            for col in cols {
                XCTAssertTrue(ddl.contains(col), "\(table) missing \(col)")
            }
        }
    }

    func testUpsertSpecParameterCounts() {
        let s = StorageSchema.upserts
        XCTAssertEqual(s.heartRate.colsPerRow, 4)
        XCTAssertEqual(s.restingHr.colsPerRow, 3)
        XCTAssertEqual(s.sleep.colsPerRow, 20)
        XCTAssertEqual(s.spo2.colsPerRow, 3)
        XCTAssertEqual(s.stress.colsPerRow, 4)
        XCTAssertEqual(s.steps.colsPerRow, 3)
        XCTAssertEqual(s.calories.colsPerRow, 3)
        XCTAssertEqual(s.workouts.colsPerRow, 29)
        XCTAssertEqual(s.bodyComposition.colsPerRow, 15)
    }
}

final class RowCodecTests: XCTestCase {
    func testJsonFormatMatchesOriginal() {
        let zones = WorkoutHrZonesSec(warmup: 10, fatBurn: 20, aerobic: 30, anaerobic: 40, extreme: 50)
        XCTAssertEqual(RowCodec.encodeWorkoutZonesJson(zones), "{\"warmup\":10,\"fatBurn\":20,\"aerobic\":30,\"anaerobic\":40,\"extreme\":50}")
        XCTAssertEqual(RowCodec.encodeWorkoutZonesJson(WorkoutHrZonesSec.empty), StorageSchema.emptyWorkoutZonesJson)
        let stages = [SleepStage(startTime: 100, endTime: 200, stage: 3)]
        XCTAssertEqual(RowCodec.encodeSleepStagesJson(stages), "[{\"startTime\":100,\"endTime\":200,\"stage\":3}]")
        XCTAssertEqual(RowCodec.encodeSleepStagesJson([]), "[]")
        let partial = RowCodec.decodeJSON("{\"aerobic\":42}", as: WorkoutHrZonesSec.self)
        XCTAssertEqual(partial, WorkoutHrZonesSec(warmup: 0, fatBurn: 0, aerobic: 42, anaerobic: 0, extreme: 0))
        XCTAssertNil(RowCodec.decodeJSON("not json", as: [SleepStage].self))
    }

    func testEncodeParamsOrderAndCount() {
        let hr = HeartRateSample(timestamp: 1797985800, bpm: 62, tzOffsetMin: 480)
        let hrParams = RowCodec.encodeHeartRateParams(hr, timeZone: "UTC")
        XCTAssertEqual(hrParams.count, StorageSchema.upserts.heartRate.colsPerRow)
        XCTAssertEqual(hrParams[0], .int(1797985800))
        XCTAssertEqual(hrParams[1], .text("2026-12-23"))
        XCTAssertEqual(hrParams[2], .int(62))
        XCTAssertEqual(hrParams[3], .text("heart_rate"))

        let sleep = SleepSession(
            startTime: 1797955200, endTime: 1797991200, inBedStart: 1797955200, inBedEnd: 1797991200,
            durationMin: 420, deepMin: 90, lightMin: 220, remMin: 90, awakeMin: 20,
            efficiency: 91, stages: [SleepStage(startTime: 1797955200, endTime: 1797955800, stage: 3)],
            avgHrvMs: 48.5, minHrvMs: 33.0, maxHrvMs: 72.0, hrvAnalysisTimeSec: 1797980000,
            avgHr: 58, breathRate: 14.2, breathQuality: 88, tzOffsetMin: 480
        )
        XCTAssertEqual(RowCodec.encodeSleepParams(sleep, timeZone: "UTC").count, StorageSchema.upserts.sleep.colsPerRow)

        let workout = WorkoutRecord(
            startTime: 1797970000, endTime: 1797973600, sportKey: "run", category: "running",
            durationSec: 3600, zonesSec: WorkoutHrZonesSec(warmup: 60, fatBurn: 120, aerobic: 1800, anaerobic: 300, extreme: 0),
            tzOffsetMin: 480
        )
        XCTAssertEqual(RowCodec.encodeWorkoutParams(workout, timeZone: "UTC").count, StorageSchema.upserts.workouts.colsPerRow)

        let body = BodyCompositionSample(ts: 1797985800, date: "2026-12-23", weightKg: 68.4, bodyFatPct: 18.6, source: .ble, adapterId: "afu-wl-tz-a1")
        let bodyParams = RowCodec.encodeBodyCompositionParams(body)
        XCTAssertEqual(bodyParams.count, StorageSchema.upserts.bodyComposition.colsPerRow)
        XCTAssertEqual(bodyParams[12], .text("ble"))
        XCTAssertEqual(bodyParams[13], .text("afu-wl-tz-a1"))
    }
}

final class HealthStoreTests: XCTestCase {
    private func makeStore() throws -> HealthStore {
        try HealthStore.inMemory()
    }

    private func sampleBatch() -> ParsedSyncBatch {
        var b = ParsedSyncBatch()
        b.heartRate = [HeartRateSample(timestamp: 1797985800, bpm: 62, tzOffsetMin: 480)]
        b.restingHr = [RestingHrSample(timestamp: 1797985800, date: "2026-12-23", bpm: 55)]
        b.sleep = [SleepSession(
            startTime: 1797955200, endTime: 1797991200, inBedStart: 1797955200, inBedEnd: 1797991200,
            durationMin: 420, deepMin: 90, lightMin: 220, remMin: 90, awakeMin: 20, efficiency: 91,
            stages: [SleepStage(startTime: 1797955200, endTime: 1797955800, stage: 3)],
            avgHrvMs: 48.5, minHrvMs: 33, maxHrvMs: 72, avgHr: 58, breathRate: 14.2,
            breathQuality: 88, tzOffsetMin: 480
        )]
        b.spo2 = [SpO2Sample(timestamp: 1797985800, value: 98, tzOffsetMin: 480)]
        b.stress = [StressSample(timestamp: 1797985800, value: 23, tzOffsetMin: 480)]
        b.steps = [
            StepsRecord(timestamp: 1797985800, steps: 1200, tzOffsetMin: 480),
            StepsRecord(timestamp: 1797989400, steps: 800, tzOffsetMin: 480),
        ]
        b.calories = [CaloriesRecord(timestamp: 1797985800, calories: 85, tzOffsetMin: 480)]
        b.workouts = [WorkoutRecord(
            startTime: 1797970000, endTime: 1797973600, sportKey: "run", category: "running",
            durationSec: 3600, distanceM: 8200, avgHr: 148, maxHr: 171,
            zonesSec: WorkoutHrZonesSec(warmup: 60, fatBurn: 120, aerobic: 1800, anaerobic: 300, extreme: 0),
            tzOffsetMin: 480
        )]
        return b
    }

    func testInitAndRoundTripAllTables() throws {
        let store = try makeStore()
        XCTAssertEqual(try store.getKv("schema_version"), "7")

        let result = try store.upsertBatch(sampleBatch(), timeZone: "Asia/Shanghai")
        XCTAssertEqual(result.heartRate, 1)
        XCTAssertEqual(result.sleep, 1)
        XCTAssertEqual(result.hrvSessionsFound, 1)
        XCTAssertEqual(result.steps, 2)

        let range = ("2026-12-23", "2026-12-23")
        XCTAssertEqual(try store.getHeartRateByDateRange(startDate: range.0, endDate: range.1)["2026-12-23"]?.first?.bpm, 62)
        XCTAssertEqual(try store.getRestingHrRange(startDate: range.0, endDate: range.1)["2026-12-23"], 55)
        XCTAssertEqual(try store.getSpO2ByDateRange(startDate: range.0, endDate: range.1)["2026-12-23"], [98])
        XCTAssertEqual(try store.getSpO2SamplesByTimestampRange(startTs: 1797980000, endTs: 1797990000).first?.value, 98)
        XCTAssertEqual(try store.getSpO2SamplesWithTimestampsByDateRange(startDate: range.0, endDate: range.1).count, 1)
        XCTAssertEqual(try store.getStressByDateRange(startDate: range.0, endDate: range.1)["2026-12-23"]?.first?.value, 23)
        XCTAssertEqual(try store.getStepsByDateRange(startDate: range.0, endDate: range.1)["2026-12-23"], 2000)
        XCTAssertEqual(try store.getHourlyStepsByDateRange(startDate: range.0, endDate: range.1)["2026-12-23"]?.count, 2)
        XCTAssertEqual(try store.getCaloriesByDateRange(startDate: range.0, endDate: range.1)["2026-12-23"], 85)
        XCTAssertEqual(try store.getLatestHeartRateTimestamp(), 1797985800)

        let sleeps = try store.getSleepSessionsByDateRange(startDate: range.0, endDate: range.1)
        XCTAssertEqual(sleeps.count, 1)
        XCTAssertEqual(sleeps[0].avgHrvMs, 48.5)
        XCTAssertEqual(sleeps[0].breathRate, 14.2)
        XCTAssertEqual(sleeps[0].breathQuality, 88)
        XCTAssertEqual(sleeps[0].tzOffsetMin, 480)
        XCTAssertEqual(sleeps[0].stages, [SleepStage(startTime: 1797955200, endTime: 1797955800, stage: 3)])

        let workouts = try store.getWorkoutsByDateRange(startDate: range.0, endDate: range.1)
        XCTAssertEqual(workouts.count, 1)
        XCTAssertEqual(workouts[0].record.zonesSec.aerobic, 1800)
        XCTAssertEqual(workouts[0].record.distanceM, 8200)
        XCTAssertEqual(workouts[0].date, "2026-12-23")
    }

    func testUpsertMergeSemantics() throws {
        let store = try makeStore()
        try store.upsertBatch(sampleBatch(), timeZone: "Asia/Shanghai")

        var second = ParsedSyncBatch()
        // steps=0 不覆盖已有非零值；HRV 为 nil 时保留原值
        second.steps = [StepsRecord(timestamp: 1797985800, steps: 0, tzOffsetMin: 480)]
        second.sleep = [SleepSession(
            startTime: 1797955200, endTime: 1797991200, inBedStart: 1797955200, inBedEnd: 1797991200,
            durationMin: 420, deepMin: 90, lightMin: 220, remMin: 90, awakeMin: 20, efficiency: 91,
            stages: [], avgHrvMs: nil, tzOffsetMin: 480
        )]
        second.workouts = [WorkoutRecord(
            startTime: 1797970000, endTime: 1797973600, sportKey: "run", category: "running",
            durationSec: 3600, zonesSec: .empty
        )]
        try store.upsertBatch(second, timeZone: "Asia/Shanghai")

        XCTAssertEqual(try store.getStepsByDateRange(startDate: "2026-12-23", endDate: "2026-12-23")["2026-12-23"], 2000)
        let sleep = try store.getSleepSessionsByDateRange(startDate: "2026-12-23", endDate: "2026-12-23")[0]
        XCTAssertEqual(sleep.avgHrvMs, 48.5)
        XCTAssertEqual(sleep.stages.count, 1)
        let workout = try store.getWorkoutsByDateRange(startDate: "2026-12-23", endDate: "2026-12-23")[0]
        XCTAssertEqual(workout.record.zonesSec.aerobic, 1800)
        XCTAssertEqual(workout.record.distanceM, 8200)
    }

    func testChunkedUpsertOverSqlVarLimit() throws {
        let store = try makeStore()
        var batch = ParsedSyncBatch()
        for i in 0..<400 {
            batch.heartRate.append(
                HeartRateSample(timestamp: 1797985800 + i * 60, bpm: 60 + (i % 20), tzOffsetMin: 480)
            )
        }
        try store.upsertBatch(batch, timeZone: "Asia/Shanghai")
        let map = try store.getHeartRateByDateRange(startDate: "2026-12-23", endDate: "2026-12-24")
        XCTAssertEqual(map.values.flatMap { $0 }.count, 400)
    }

    func testBodyCompositionDomain() throws {
        let store = try makeStore()
        let samples = [
            BodyCompositionSample(ts: 1797985800, date: "2026-12-23", weightKg: 68.4, bodyFatPct: 18.6, impedanceOhm: 510, source: .ble, adapterId: "afu-wl-tz-a1"),
            BodyCompositionSample(ts: 1797985800, date: "2026-12-23", weightKg: 68.5, source: .manual),
        ]
        try store.upsertBodyComposition(samples)
        let rows = try store.getBodyCompositionByDateRange(startDate: "2026-12-23", endDate: "2026-12-23")
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.first?.source, .ble)
        XCTAssertEqual(rows.first?.adapterId, "afu-wl-tz-a1")

        try store.deleteBodyComposition(ts: 1797985800, source: .ble)
        let remaining = try store.getBodyCompositionByDateRange(startDate: "2026-12-23", endDate: "2026-12-23")
        XCTAssertEqual(remaining.count, 1)
        XCTAssertEqual(remaining.first?.source, .manual)
    }

    func testProfileSyncStatusAndCredentialStore() throws {
        let store = try makeStore()
        let initial = try store.getUserProfile()
        XCTAssertEqual(initial.language, .zhCN)
        XCTAssertFalse(initial.weatherHeatAdjust ?? false)

        let saved = try store.saveUserProfile(UserProfilePatch(age: 33, sex: "female", stepGoal: 10000))
        XCTAssertEqual(saved.age, 33)
        XCTAssertEqual(saved.stepGoal, 10000)
        XCTAssertEqual(try store.getUserProfile(), saved)
        let invalid = try store.saveUserProfile(UserProfilePatch(age: 5))
        XCTAssertEqual(invalid.age, 33)

        let status = SyncStatusInfo(
            lastSyncAt: 1797985800,
            lastSyncStatus: .ok,
            lastCounts: SyncLastCounts(heartRate: 100, restingHr: 7, sleep: 7, spo2: 100, steps: 7)
        )
        try store.saveSyncStatus(status)
        XCTAssertEqual(try store.getSyncStatus(), status)

        try store.setLastMiUserId("  mi-user-001  ")
        XCTAssertEqual(try store.getLastMiUserId(), "mi-user-001")
        try store.setLastMiUserId(nil)
        XCTAssertNil(try store.getLastMiUserId())

        let creds = InMemoryCredentialStore()
        XCTAssertNil(try creds.get("service_token"))
        try creds.set("secret-token", for: "service_token")
        XCTAssertEqual(try creds.get("service_token"), "secret-token")
        try creds.delete("service_token")
        XCTAssertNil(try creds.get("service_token"))
    }

    func testPruneAndClear() throws {
        let store = try makeStore()
        var batch = sampleBatch()
        batch.heartRate.append(HeartRateSample(timestamp: 1780000000, bpm: 70, tzOffsetMin: 480))
        try store.upsertBatch(batch, timeZone: "Asia/Shanghai")
        XCTAssertEqual(try store.getHeartRateByDateRange(startDate: "2000-01-01", endDate: "2030-01-01").values.flatMap { $0 }.count, 2)

        try store.pruneOldData(timeZone: "Asia/Shanghai")
        XCTAssertEqual(try store.getHeartRateByDateRange(startDate: "2000-01-01", endDate: "2030-01-01").values.flatMap { $0 }.count, 1)

        try store.clearHealthMetrics()
        XCTAssertNil(try store.getLatestHeartRateTimestamp())
        XCTAssertEqual(try store.getSyncStatus().lastSyncStatus, .idle)
    }
}
