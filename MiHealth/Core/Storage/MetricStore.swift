import Foundation
import GRDB

/// 单用户健康指标存储，基于 GRDB `DatabaseQueue` 实现 `PulseDataReader` 同步读取端口，
/// 并提供 upsert / 保留策略 / 用户档案 / 同步状态等写接口。
///
/// 读取口径与参考 `packages/mobile/src/native/sqliteStore.ts` 的 SQL 查询一致。
final class MetricStore: PulseDataReader {
    /// 底层数据库连接（供 `AppContainer` 在仅注入 store 时复用同一连接，避免另开空库）。
    let database: HealthDatabase

    init(_ database: HealthDatabase) {
        self.database = database
    }

    /// 便捷构造：`path == nil` 用默认应用路径，`":memory:"` 用内存库（测试）。
    convenience init(path: String? = nil) throws {
        let db = try HealthDatabase(path: path)
        self.init(db)
    }

    private static let profileKey = "user_profile"
    private static let syncStatusKey = "sync_status"
    private static let lastMiUserIdKey = "last_mi_user_id"

    // MARK: - KV helpers

    private func getKv(_ key: String) throws -> String? {
        let args: [DatabaseValueConvertible?] = [key]
        return try database.read { db -> String? in
            guard let row = try Row.fetchOne(
                db,
                sql: "SELECT value FROM kv_store WHERE key = ?",
                arguments: StatementArguments(args)
            ) else { return nil }
            return row["value"] as String?
        }
    }

    private func setKv(_ key: String, _ value: String) throws {
        let args: [DatabaseValueConvertible?] = [key, value, Int(Date().timeIntervalSince1970)]
        try database.write { db in
            try db.execute(
                sql: """
                INSERT INTO kv_store (key, value, updated_at) VALUES (?, ?, ?)
                ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at
                """,
                arguments: StatementArguments(args)
            )
        }
    }

    private func deleteKv(_ key: String) throws {
        let args: [DatabaseValueConvertible?] = [key]
        try database.write { db in
            try db.execute(sql: "DELETE FROM kv_store WHERE key = ?", arguments: StatementArguments(args))
        }
    }

    // MARK: - Profile / sync status / last user id

    /// 读取用户档案；缺失或 JSON 损坏时返回 `UserProfileSettings.defaultProfile`。
    /// 以默认档案为底合并存储的部分字段，再经 `normalized` 逐字段校验（对齐参考 `getUserProfile`）。
    private func readUserProfile() throws -> UserProfileSettings {
        guard let raw = try getKv(MetricStore.profileKey),
              let data = raw.data(using: .utf8),
              let stored = try? JSONDecoder().decode(StoredProfileFields.self, from: data) else {
            return .defaultProfile
        }
        return UserProfileSettings.normalized(.defaultProfile, partial: MetricStore.patch(from: stored))
    }

    /// 存储 JSON 的宽松解码形态：缺失字段保持 nil（= 未提供）。
    private struct StoredProfileFields: Decodable {
        var age: Int?
        var sex: String?
        var customMaxHr: Int?
        var heightCm: Int?
        var weightKg: Double?
        var baseSleepNeedMin: Int?
        var stepGoal: Int?
        var syncIntervalMinutes: Int?
        var language: String?
        var stressSource: String?
        var weatherHeatAdjust: Bool?
        var weatherLat: Double?
        var weatherLon: Double?
        var weatherTzOffsetMin: Int?
    }

    private static func patch(from p: StoredProfileFields) -> UserProfilePatch {
        var patch = UserProfilePatch()
        patch.age = p.age
        patch.sex = p.sex
        patch.customMaxHr = p.customMaxHr.map { PatchField<Int>.value($0) } ?? .unset
        patch.heightCm = p.heightCm.map { PatchField<Int>.value($0) } ?? .unset
        patch.weightKg = p.weightKg.map { PatchField<Double>.value($0) } ?? .unset
        patch.baseSleepNeedMin = p.baseSleepNeedMin
        patch.stepGoal = p.stepGoal
        patch.syncIntervalMinutes = p.syncIntervalMinutes
        patch.language = p.language
        patch.stressSource = p.stressSource
        patch.weatherHeatAdjust = p.weatherHeatAdjust
        patch.weatherLat = p.weatherLat.map { PatchField<Double>.value($0) } ?? .unset
        patch.weatherLon = p.weatherLon.map { PatchField<Double>.value($0) } ?? .unset
        patch.weatherTzOffsetMin = p.weatherTzOffsetMin.map { PatchField<Int>.value($0) } ?? .unset
        return patch
    }

    func getUserProfile() -> UserProfileSettings {
        (try? readUserProfile()) ?? .defaultProfile
    }

    /// 合并并校验部分更新（`UserProfileSettings.normalized`），成功后持久化到 `kv_store`。
    func saveUserProfile(_ patch: UserProfilePatch) throws -> UserProfileSettings {
        let current = try readUserProfile()
        let merged = UserProfileSettings.normalized(current, partial: patch)
        let data = try JSONEncoder().encode(merged)
        guard let json = String(data: data, encoding: .utf8) else {
            throw MetricStoreError.jsonEncodingFailed
        }
        try setKv(MetricStore.profileKey, json)
        return merged
    }

    /// 读取同步状态；缺失或损坏时返回 `SyncStatusInfo.empty`；存储 JSON 缺失字段回退默认值。
    func getSyncStatus() throws -> SyncStatusInfo {
        guard let raw = try getKv(MetricStore.syncStatusKey),
              let data = raw.data(using: .utf8),
              let stored = try? JSONDecoder().decode(StoredSyncStatusFields.self, from: data) else {
            return .empty
        }
        var status = SyncStatusInfo.empty
        if let v = stored.lastSyncAt { status.lastSyncAt = v }
        if let v = stored.lastSyncStatus { status.lastSyncStatus = v }
        if let v = stored.lastSyncError { status.lastSyncError = v }
        if let v = stored.lastAttemptAt { status.lastAttemptAt = v }
        if let v = stored.consecutiveFailures { status.consecutiveFailures = v }
        if let v = stored.authExpired { status.authExpired = v }
        if let v = stored.deviceModel { status.deviceModel = v }
        if let v = stored.lastCounts { status.lastCounts = v }
        return status
    }

    private struct StoredSyncStatusFields: Decodable {
        var lastSyncAt: Int?
        var lastSyncStatus: SyncStatusKind?
        var lastSyncError: String?
        var lastAttemptAt: Int?
        var consecutiveFailures: Int?
        var authExpired: Bool?
        var deviceModel: String?
        var lastCounts: SyncCounts?
    }

    func saveSyncStatus(_ status: SyncStatusInfo) throws {
        let data = try JSONEncoder().encode(status)
        guard let json = String(data: data, encoding: .utf8) else {
            throw MetricStoreError.jsonEncodingFailed
        }
        try setKv(MetricStore.syncStatusKey, json)
    }

    func getLastMiUserId() throws -> String? {
        guard let raw = try getKv(MetricStore.lastMiUserIdKey) else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// 传入 nil 或空白字符串时删除该键（与参考 `setLastMiUserId` 一致）。
    func setLastMiUserId(_ userId: String?) throws {
        let trimmed = userId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            try deleteKv(MetricStore.lastMiUserIdKey)
            return
        }
        try setKv(MetricStore.lastMiUserIdKey, trimmed)
    }

    // MARK: - Aggregates

    func getLatestHeartRateTimestamp() throws -> Int? {
        try database.read { db -> Int? in
            guard let row = try Row.fetchOne(db, sql: "SELECT MAX(ts) AS maxTs FROM heart_rate_samples") else {
                return nil
            }
            return row["maxTs"] as Int?
        }
    }

    // MARK: - Upsert batch

    /// 事务内对 8 张指标表执行 upsert：
    /// - 普通样本表直接 `INSERT ... ON CONFLICT(ts/date) DO UPDATE`；
    /// - 睡眠/运动先按主键查询已有行，用 `SqlCodec.mergeSleepRowInMemory` / `mergeWorkoutRowInMemory`
    ///   与库中现有行合并后全字段写回（等价于参考 `InMemoryHealthStore.upsertBatch` 的合并语义）。
    /// - 睡眠/运动还会先按参考 `dedupeStoredSleepRows` / `dedupeStoredWorkouts` 对批内条目去重合并。
    func upsertBatch(_ batch: ParsedSyncBatch, timeZone: String) throws -> SyncCounts {
        let specs = MetricUpsertSpecs.standalone

        return try database.write { db -> SyncCounts in
            // heart_rate_samples
            for s in batch.heartRate {
                try Self.executeUpsert(db, spec: specs.heartRate, args: SqlCodec.encodeHeartRate(s, timeZone: timeZone))
            }
            // resting_hr_daily
            for s in batch.restingHr {
                try Self.executeUpsert(db, spec: specs.restingHr, args: SqlCodec.encodeRestingHr(s))
            }
            // sleep_sessions：先批内去重合并（保留 HRV/stage 等重叠信号），再与库中现有行合并后写回。
            for row in Self.dedupeSleepBatch(batch.sleep, timeZone: timeZone) {
                let existing = try Self.fetchSleepRow(db, startTs: row.session.startTime)
                let merged = SqlCodec.mergeSleepRowInMemory(
                    existing: existing, incoming: row.session, timeZone: timeZone
                )
                try Self.executeUpsert(db, spec: specs.sleep, args: SqlCodec.encodeSleepRow(merged))
            }
            // spo2_samples
            for s in batch.spo2 {
                try Self.executeUpsert(db, spec: specs.spo2, args: SqlCodec.encodeSpO2(s, timeZone: timeZone))
            }
            // stress_samples
            for s in batch.stress {
                try Self.executeUpsert(db, spec: specs.stress, args: SqlCodec.encodeStress(s, timeZone: timeZone))
            }
            // steps_hourly
            for r in batch.steps {
                try Self.executeUpsert(db, spec: specs.steps, args: SqlCodec.encodeSteps(r, timeZone: timeZone))
            }
            // calories_hourly
            for r in batch.calories {
                try Self.executeUpsert(db, spec: specs.calories, args: SqlCodec.encodeCalories(r, timeZone: timeZone))
            }
            // workouts：先批内去重合并，再按 (start_ts, sport_key) 与库中现有行合并后写回。
            for row in Self.dedupeWorkoutBatch(batch.workouts, timeZone: timeZone) {
                let existing = try Self.fetchWorkoutRow(
                    db, startTs: row.workout.startTime, sportKey: row.workout.sportKey
                )
                let merged = SqlCodec.mergeWorkoutRowInMemory(
                    existing: existing, incoming: row.workout, timeZone: timeZone
                )
                try Self.executeUpsert(db, spec: specs.workouts, args: SqlCodec.encodeWorkoutRow(merged))
            }

            return SyncCounts(
                heartRate: batch.heartRate.count,
                restingHr: batch.restingHr.count,
                sleep: batch.sleep.count,
                spo2: batch.spo2.count,
                steps: batch.steps.count,
                calories: batch.calories.count,
                workouts: batch.workouts.count,
                stress: batch.stress.count,
                hrvSessionsFound: batch.sleep.filter { $0.avgHrvMs != nil }.count
            )
        }
    }

    private static func executeUpsert(_ db: Database, spec: UpsertSpec, args: [DatabaseValueConvertible?]) throws {
        try db.execute(sql: spec.singleRowSql, arguments: StatementArguments(args))
    }

    /// 批内睡眠去重合并（与参考 `dedupeStoredSleepRows` 一致）。
    private static func dedupeSleepBatch(_ sessions: [SleepSession], timeZone: String) -> [StoredSleepRow] {
        let rows = sessions.map { s in
            StoredSleepRow(
                session: s,
                date: TimeUtil.formatDateWithTzOffset(
                    s.endTime, tzOffsetMin: s.tzOffsetMin, fallbackTimeZone: timeZone
                )
            )
        }
        return Dedupe.dedupeStoredSleepRows(rows)
    }

    /// 批内运动去重合并（与参考 `dedupeStoredWorkouts` 一致）。
    private static func dedupeWorkoutBatch(_ workouts: [WorkoutRecord], timeZone: String) -> [StoredWorkoutRow] {
        let rows = workouts.map { w in
            StoredWorkoutRow(
                workout: w,
                date: TimeUtil.formatDateWithTzOffset(
                    w.startTime, tzOffsetMin: w.tzOffsetMin, fallbackTimeZone: timeZone
                )
            )
        }
        return Dedupe.dedupeStoredWorkouts(rows)
    }

    // MARK: - 行读取（供合并与查询复用）

    private static let sleepSelectColumns = """
    start_ts, end_ts, date, duration_min, deep_min, light_min, rem_min, awake_min,
    efficiency, stages_json, avg_hrv, min_hrv, max_hrv, hrv_ts, avg_hr,
    in_bed_start_ts, in_bed_end_ts, breath_rate, breath_quality, tz_offset_min
    """

    private static let workoutSelectColumns = """
    start_ts, end_ts, date, sport_key, category, sport_type, duration_sec,
    distance_m, calories, avg_hr, max_hr, min_hr, avg_pace, max_speed,
    steps, avg_cadence, zones_json, elevation_gain_m, elevation_loss_m,
    aerobic_effect, anaerobic_effect, recovery_time_hours, avg_stride_cm,
    avg_ground_contact_ms, tz_offset_min, weather_temp_c, weather_humidity_pct,
    weather_dew_point_c, weather_city_id
    """

    private static func mapSleepSQLRow(_ row: Row) -> RawSleepSQLRow {
        RawSleepSQLRow(
            startTs: row["start_ts"] as Int,
            endTs: row["end_ts"] as Int,
            date: row["date"] as String,
            durationMin: row["duration_min"] as Int,
            deepMin: row["deep_min"] as Int,
            lightMin: row["light_min"] as Int,
            remMin: row["rem_min"] as Int,
            awakeMin: row["awake_min"] as Int,
            efficiency: row["efficiency"] as Int,
            stagesJSON: row["stages_json"] as String,
            avgHrv: row["avg_hrv"] as Double?,
            minHrv: row["min_hrv"] as Double?,
            maxHrv: row["max_hrv"] as Double?,
            hrvTs: row["hrv_ts"] as Int?,
            avgHr: row["avg_hr"] as Int?,
            inBedStartTs: row["in_bed_start_ts"] as Int?,
            inBedEndTs: row["in_bed_end_ts"] as Int?,
            breathRate: row["breath_rate"] as Double?,
            breathQuality: row["breath_quality"] as Int?,
            tzOffsetMin: row["tz_offset_min"] as Int?
        )
    }

    private static func mapWorkoutSQLRow(_ row: Row) -> RawWorkoutSQLRow {
        RawWorkoutSQLRow(
            startTs: row["start_ts"] as Int,
            endTs: row["end_ts"] as Int,
            date: row["date"] as String,
            sportKey: row["sport_key"] as String,
            category: row["category"] as String,
            sportType: row["sport_type"] as Int?,
            durationSec: row["duration_sec"] as Int,
            distanceM: row["distance_m"] as Double?,
            calories: row["calories"] as Double?,
            avgHr: row["avg_hr"] as Int?,
            maxHr: row["max_hr"] as Int?,
            minHr: row["min_hr"] as Int?,
            avgPace: row["avg_pace"] as Double?,
            maxSpeed: row["max_speed"] as Double?,
            steps: row["steps"] as Int?,
            avgCadence: row["avg_cadence"] as Int?,
            zonesJSON: row["zones_json"] as String,
            elevationGainM: row["elevation_gain_m"] as Double?,
            elevationLossM: row["elevation_loss_m"] as Double?,
            aerobicEffect: row["aerobic_effect"] as Double?,
            anaerobicEffect: row["anaerobic_effect"] as Double?,
            recoveryTimeHours: row["recovery_time_hours"] as Int?,
            avgStrideCm: row["avg_stride_cm"] as Int?,
            avgGroundContactMs: row["avg_ground_contact_ms"] as Int?,
            tzOffsetMin: row["tz_offset_min"] as Int?,
            weatherTempC: row["weather_temp_c"] as Double?,
            weatherHumidityPct: row["weather_humidity_pct"] as Int?,
            weatherDewPointC: row["weather_dew_point_c"] as Double?,
            weatherCityId: row["weather_city_id"] as String?
        )
    }

    private static func fetchSleepRow(_ db: Database, startTs: Int) throws -> StoredSleepRow? {
        let args: [DatabaseValueConvertible?] = [startTs]
        guard let row = try Row.fetchOne(
            db,
            sql: "SELECT \(sleepSelectColumns) FROM sleep_sessions WHERE start_ts = ?",
            arguments: StatementArguments(args)
        ) else { return nil }
        return SqlCodec.mapSleepRow(mapSleepSQLRow(row))
    }

    private static func fetchWorkoutRow(_ db: Database, startTs: Int, sportKey: String) throws -> StoredWorkoutRow? {
        let args: [DatabaseValueConvertible?] = [startTs, sportKey]
        guard let row = try Row.fetchOne(
            db,
            sql: "SELECT \(workoutSelectColumns) FROM workouts WHERE start_ts = ? AND sport_key = ?",
            arguments: StatementArguments(args)
        ) else { return nil }
        return SqlCodec.mapWorkoutRow(mapWorkoutSQLRow(row))
    }

    /// 将 Open-Meteo 补全的天气字段写回已存在的运动记录，返回实际更新行数。
    /// 对应参考 `sqliteStore.ts` / `metricsRepo.ts` 的 `updateWorkoutWeather`：
    /// 按 `(start_ts, sport_key)` 覆盖 `weather_temp_c / weather_humidity_pct / weather_dew_point_c / weather_city_id`。
    /// 参考 SQLite 实现返回 `updates.length`（不区分是否命中）；本实现用 `changesCount` 精确统计命中行数，
    /// 与参考 `InMemoryHealthStore.updateWorkoutWeather` 的计数语义一致。
    func updateWorkoutWeather(_ updates: [WorkoutWeatherUpdate]) throws -> Int {
        if updates.isEmpty { return 0 }
        return try database.write { db -> Int in
            var changed = 0
            for u in updates {
                let args: [DatabaseValueConvertible?] = [
                    u.weatherTempC,
                    u.weatherHumidityPct,
                    u.weatherDewPointC,
                    u.weatherCityId,
                    u.startTime,
                    u.sportKey,
                ]
                try db.execute(
                    sql: """
                    UPDATE workouts
                    SET weather_temp_c = ?, weather_humidity_pct = ?, weather_dew_point_c = ?, weather_city_id = ?
                    WHERE start_ts = ? AND sport_key = ?
                    """,
                    arguments: StatementArguments(args)
                )
                changed += db.changesCount
            }
            return changed
        }
    }

    // MARK: - Retention / clear

    /// 删除过期指标：密集样本（HR/SpO2/Stress）保留 `max(120, retentionDays)` 天，
    /// 每日汇总（睡眠/静息心率/运动/小时步数/小时热量）保留 `max(365, retentionDays)` 天。
    func pruneOldData(timeZone: String, retentionDays: Int = 155) throws {
        let today = TimeUtil.formatDateInTz(Int(Date().timeIntervalSince1970), timeZone: timeZone)
        let sampleCutoff = TimeUtil.shiftIsoDate(today, -max(120, retentionDays))
        let dailyCutoff = TimeUtil.shiftIsoDate(today, -max(365, retentionDays))

        struct PruneOp {
            let table: String
            let cutoff: String
        }
        let ops: [PruneOp] = [
            PruneOp(table: "heart_rate_samples", cutoff: sampleCutoff),
            PruneOp(table: "spo2_samples", cutoff: sampleCutoff),
            PruneOp(table: "stress_samples", cutoff: sampleCutoff),
            PruneOp(table: "resting_hr_daily", cutoff: dailyCutoff),
            PruneOp(table: "sleep_sessions", cutoff: dailyCutoff),
            PruneOp(table: "steps_hourly", cutoff: dailyCutoff),
            PruneOp(table: "calories_hourly", cutoff: dailyCutoff),
            PruneOp(table: "workouts", cutoff: dailyCutoff),
        ]

        try database.write { db in
            for op in ops {
                let args: [DatabaseValueConvertible?] = [op.cutoff]
                try db.execute(
                    sql: "DELETE FROM \(op.table) WHERE date < ?",
                    arguments: StatementArguments(args)
                )
            }
        }
    }

    /// 清空 8 张指标表，保留 `kv_store`（`user_profile` / `sync_status` / `last_mi_user_id` / `schema_version`）。
    /// 与参考 `sqliteStore.clearHealthMetrics` 的区别：参考会顺带把 `sync_status` 重置为空状态；
    /// 本任务按简报要求保留 `sync_status`（账号切换时由 SyncManager 显式重置状态）。
    func clearHealthMetrics() throws {
        try database.write { db in
            for table in Schema.metricTableNames {
                try db.execute(sql: "DELETE FROM \(table)")
            }
        }
    }

    /// 各业务表当前行数统计（按 `Schema.tableNames` 固定顺序：`kv_store` 在前，随后 8 张指标表）。
    func tableCounts() throws -> [(String, Int)] {
        try database.read { db -> [(String, Int)] in
            var result: [(String, Int)] = []
            for table in Schema.tableNames {
                let count = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \(table)") ?? 0
                result.append((table, count))
            }
            return result
        }
    }

    // MARK: - PulseDataReader queries

    func getSleepSessionsByDateRange(_ startDate: String, _ endDate: String) -> [StoredSleepRow] {
        let args: [DatabaseValueConvertible?] = [startDate, endDate]
        let result = try? database.read { db -> [StoredSleepRow] in
            let sql = """
            SELECT \(Self.sleepSelectColumns)
            FROM sleep_sessions WHERE date >= ? AND date <= ? ORDER BY date ASC, start_ts ASC
            """
            let rows = try Row.fetchAll(db, sql: sql, arguments: StatementArguments(args))
            return rows.map { SqlCodec.mapSleepRow(Self.mapSleepSQLRow($0)) }
        }
        return result ?? []
    }

    func getRestingHrRange(_ startDate: String, _ endDate: String) -> [String: Int] {
        let args: [DatabaseValueConvertible?] = [startDate, endDate]
        let result = try? database.read { db -> [String: Int] in
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT date, bpm FROM resting_hr_daily WHERE date >= ? AND date <= ?",
                arguments: StatementArguments(args)
            )
            var map: [String: Int] = [:]
            for row in rows {
                guard let date = row["date"] as String?, let bpm = row["bpm"] as Int? else { continue }
                map[date] = bpm
            }
            return map
        }
        return result ?? [:]
    }

    func getHeartRateByDateRange(_ startDate: String, _ endDate: String) -> [String: [HeartRateSample]] {
        let args: [DatabaseValueConvertible?] = [startDate, endDate]
        let result = try? database.read { db -> [String: [HeartRateSample]] in
            let rows = try Row.fetchAll(
                db,
                sql: """
                SELECT ts, date, bpm, source FROM heart_rate_samples
                WHERE date >= ? AND date <= ? ORDER BY date ASC, ts ASC
                """,
                arguments: StatementArguments(args)
            )
            var map: [String: [HeartRateSample]] = [:]
            for row in rows {
                guard let date = row["date"] as String?,
                      let ts = row["ts"] as Int?,
                      let bpm = row["bpm"] as Int? else { continue }
                let sample = HeartRateSample(
                    timestamp: ts,
                    bpm: bpm,
                    source: row["source"] as String?,
                    tzOffsetMin: nil
                )
                map[date, default: []].append(sample)
            }
            return map
        }
        return result ?? [:]
    }

    func getSpO2ByDateRange(_ startDate: String, _ endDate: String) -> [String: [Int]] {
        let args: [DatabaseValueConvertible?] = [startDate, endDate]
        let result = try? database.read { db -> [String: [Int]] in
            let rows = try Row.fetchAll(
                db,
                sql: """
                SELECT date, value FROM spo2_samples
                WHERE date >= ? AND date <= ? ORDER BY date ASC, ts ASC
                """,
                arguments: StatementArguments(args)
            )
            var map: [String: [Int]] = [:]
            for row in rows {
                guard let date = row["date"] as String?, let value = row["value"] as Int? else { continue }
                map[date, default: []].append(value)
            }
            return map
        }
        return result ?? [:]
    }

    func getSpO2SamplesWithTimestampsByDateRange(_ startDate: String, _ endDate: String) -> [SpO2Sample] {
        let args: [DatabaseValueConvertible?] = [startDate, endDate]
        let result = try? database.read { db -> [SpO2Sample] in
            let rows = try Row.fetchAll(
                db,
                sql: """
                SELECT ts, value FROM spo2_samples
                WHERE date >= ? AND date <= ? ORDER BY date ASC, ts ASC
                """,
                arguments: StatementArguments(args)
            )
            var samples: [SpO2Sample] = rows.compactMap { row in
                guard let ts = row["ts"] as Int?, let value = row["value"] as Int? else { return nil }
                return SpO2Sample(timestamp: ts, value: value, tzOffsetMin: nil)
            }
            // 跨时区记录可能使 date 排序与 ts 排序不一致；若出现逆序则按 timestamp 重排。
            if samples.count > 1 {
                for i in 1..<samples.count where samples[i].timestamp < samples[i - 1].timestamp {
                    samples.sort { $0.timestamp < $1.timestamp }
                    break
                }
            }
            return samples
        }
        return result ?? []
    }

    func getStressByDateRange(_ startDate: String, _ endDate: String) -> [String: [StressSample]] {
        let args: [DatabaseValueConvertible?] = [startDate, endDate]
        let result = try? database.read { db -> [String: [StressSample]] in
            let rows = try Row.fetchAll(
                db,
                sql: """
                SELECT ts, date, value, source FROM stress_samples
                WHERE date >= ? AND date <= ? ORDER BY date ASC, ts ASC
                """,
                arguments: StatementArguments(args)
            )
            var map: [String: [StressSample]] = [:]
            for row in rows {
                guard let date = row["date"] as String?,
                      let ts = row["ts"] as Int?,
                      let value = row["value"] as Int? else { continue }
                let sample = StressSample(
                    timestamp: ts,
                    value: value,
                    source: row["source"] as String?,
                    tzOffsetMin: nil
                )
                map[date, default: []].append(sample)
            }
            return map
        }
        return result ?? [:]
    }

    func getStepsByDateRange(_ startDate: String, _ endDate: String) -> [String: Int] {
        let args: [DatabaseValueConvertible?] = [startDate, endDate]
        let result = try? database.read { db -> [String: Int] in
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT date, SUM(steps) AS total FROM steps_hourly WHERE date >= ? AND date <= ? GROUP BY date",
                arguments: StatementArguments(args)
            )
            var map: [String: Int] = [:]
            for row in rows {
                guard let date = row["date"] as String? else { continue }
                map[date] = (row["total"] as Int?) ?? 0
            }
            return map
        }
        return result ?? [:]
    }

    func getHourlyStepsByDateRange(_ startDate: String, _ endDate: String) -> [String: [HourlyStep]] {
        let args: [DatabaseValueConvertible?] = [startDate, endDate]
        let result = try? database.read { db -> [String: [HourlyStep]] in
            let rows = try Row.fetchAll(
                db,
                sql: """
                SELECT date, ts, steps FROM steps_hourly
                WHERE date >= ? AND date <= ? AND steps > 0 ORDER BY date ASC, ts ASC
                """,
                arguments: StatementArguments(args)
            )
            var map: [String: [HourlyStep]] = [:]
            for row in rows {
                guard let date = row["date"] as String?,
                      let ts = row["ts"] as Int?,
                      let steps = row["steps"] as Int? else { continue }
                map[date, default: []].append(HourlyStep(ts: ts, steps: steps))
            }
            return map
        }
        return result ?? [:]
    }

    func getCaloriesByDateRange(_ startDate: String, _ endDate: String) -> [String: Int] {
        let args: [DatabaseValueConvertible?] = [startDate, endDate]
        let result = try? database.read { db -> [String: Int] in
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT date, SUM(calories) AS total FROM calories_hourly WHERE date >= ? AND date <= ? GROUP BY date",
                arguments: StatementArguments(args)
            )
            var map: [String: Int] = [:]
            for row in rows {
                guard let date = row["date"] as String? else { continue }
                map[date] = (row["total"] as Int?) ?? 0
            }
            return map
        }
        return result ?? [:]
    }

    func getWorkoutsByDateRange(_ startDate: String, _ endDate: String) -> [StoredWorkoutRow] {
        let args: [DatabaseValueConvertible?] = [startDate, endDate]
        let result = try? database.read { db -> [StoredWorkoutRow] in
            let sql = """
            SELECT \(Self.workoutSelectColumns)
            FROM workouts WHERE date >= ? AND date <= ? ORDER BY date DESC, start_ts DESC
            """
            let rows = try Row.fetchAll(db, sql: sql, arguments: StatementArguments(args))
            return rows.map { SqlCodec.mapWorkoutRow(Self.mapWorkoutSQLRow($0)) }
        }
        return result ?? []
    }
}

enum MetricStoreError: Error {
    case jsonEncodingFailed
}
