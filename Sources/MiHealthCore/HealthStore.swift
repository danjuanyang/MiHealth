import Foundation

/// MiHealth 本地健康数据存储：与原项目 `CapacitorSqliteHealthStore` 的口径逐字段一致。
/// 所有读写串行化；统计内核可直接读取同步查询结果，不引入 async 传染。
public final class HealthStore: @unchecked Sendable {
    /// 与 `CapacitorSqliteHealthStore` 一致的参数与事务上限。
    private static let maxSqlVars = 850
    private static let statementsPerTx = 8
    public static let sampleRetentionDays = 155
    private static let dailyRetentionDays = 365

    public let db: SQLiteDatabase

    public init(path: String) throws {
        self.db = try SQLiteDatabase(path: path)
        try migrate()
    }

    public static func inMemory() throws -> HealthStore {
        try HealthStore(path: ":memory:")
    }

    // MARK: - 建表与迁移

    private func migrate() throws {
        var currentVer = 0
        // 冷启动时 kv_store 尚未创建，查询失败即视为版本 0（与原版 openAndMigrate 一致）。
        if let raw = try? getKv("schema_version") {
            currentVer = Int(raw) ?? 0
        }
        if currentVer >= StorageSchema.schemaVersion { return }

        let needsColumnMigration = currentVer > 0 || existingLegacyTables()
        try db.execBatch(StorageSchema.createStatements)

        if needsColumnMigration {
            var alterStmts: [String] = []
            let sleepCols = tableColumns("sleep_sessions")
            if !sleepCols.isEmpty {
                for (col, type) in StorageSchema.sleepColumnAdditions where !sleepCols.contains(col) {
                    alterStmts.append("ALTER TABLE sleep_sessions ADD COLUMN \(col) \(type);")
                }
            }
            let workoutCols = tableColumns("workouts")
            if !workoutCols.isEmpty {
                for (col, type) in StorageSchema.workoutColumnAdditions where !workoutCols.contains(col) {
                    alterStmts.append("ALTER TABLE workouts ADD COLUMN \(col) \(type);")
                }
            }
            if !alterStmts.isEmpty { try db.execBatch(alterStmts) }
        }

        try db.execBatch(StorageSchema.legacyDropIndexStatements)
        try setKv("schema_version", String(StorageSchema.schemaVersion))
    }

    private func existingLegacyTables() -> Bool {
        var found = false
        try? db.query(
            "SELECT name FROM sqlite_master WHERE type = 'table' AND name IN ('sleep_sessions', 'workouts');"
        ) { row in
            if let name = row.text("name"), name == "sleep_sessions" || name == "workouts" {
                found = true
            }
        }
        return found
    }

    private func tableColumns(_ table: String) -> Set<String> {
        var cols: Set<String> = []
        try? db.query("PRAGMA table_info(\(table));") { row in
            if let name = row.text("name") { cols.insert(name) }
        }
        return cols
    }

    // MARK: - kv_store

    public func getKv(_ key: String) throws -> String? {
        var result: String?
        try db.query("SELECT value FROM kv_store WHERE key = ?", bindings: [.text(key)]) { row in
            result = row.text("value")
        }
        return result
    }

    public func setKv(_ key: String, _ value: String) throws {
        try db.run(
            """
            INSERT INTO kv_store (key, value, updated_at) VALUES (?, ?, ?)
            ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at
            """,
            bindings: [.text(key), .text(value), .int(Int(Date().timeIntervalSince1970))]
        )
    }

    private func deleteKv(_ key: String) throws {
        try db.run("DELETE FROM kv_store WHERE key = ?", bindings: [.text(key)])
    }

    private func getKvJSON<T: Decodable>(_ key: String, as type: T.Type) throws -> T? {
        guard let raw = try getKv(key) else { return nil }
        return RowCodec.decodeJSON(raw, as: type)
    }

    // MARK: - 个人资料与同步状态

    public func getUserProfile() throws -> UserProfileSettings {
        guard let raw = try getKv("user_profile"),
              let parsed = RowCodec.decodeJSON(raw, as: UserProfileSettings.self) else {
            return defaultUserProfile
        }
        return normalizeUserProfilePatch(current: defaultUserProfile, partial: parsed)
    }

    @discardableResult
    public func saveUserProfile(_ patch: UserProfilePatch) throws -> UserProfileSettings {
        let current = try getUserProfile()
        let merged = patch.applied(to: current)
        try setKv("user_profile", RowCodec.encodeJSON(merged))
        return merged
    }

    public func getSyncStatus() throws -> SyncStatusInfo {
        (try getKvJSON("sync_status", as: SyncStatusInfo.self)) ?? emptySyncStatus
    }

    public func saveSyncStatus(_ status: SyncStatusInfo) throws {
        try setKv("sync_status", RowCodec.encodeJSON(status))
    }

    public func getLastMiUserId() throws -> String? {
        guard let val = try getKv("last_mi_user_id") else { return nil }
        let trimmed = val.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public func setLastMiUserId(_ userId: String?) throws {
        guard let trimmed = userId?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            try deleteKv("last_mi_user_id")
            return
        }
        try setKv("last_mi_user_id", trimmed)
    }

    public func getLatestHeartRateTimestamp() throws -> Int? {
        var result: Int?
        try db.query("SELECT MAX(ts) as maxTs FROM heart_rate_samples") { row in
            if let val = row.int("maxTs") { result = val }
        }
        return result
    }

    // MARK: - 批量 Upsert

    @discardableResult
    private func streamUpsert<T>(
        _ spec: StorageSchema.UpsertSpec,
        _ items: [T],
        encode: (T) -> [SQLiteValue],
        shouldCancel: (() -> Bool)? = nil
    ) throws -> Bool {
        guard !items.isEmpty else { return true }
        let rowsPerStmt = max(1, HealthStore.maxSqlVars / spec.colsPerRow)
        let rowsPerTx = rowsPerStmt * HealthStore.statementsPerTx

        var txStart = 0
        while txStart < items.count {
            if shouldCancel?() ?? false { return false }
            let txEnd = min(items.count, txStart + rowsPerTx)
            try db.transaction {
                var i = txStart
                while i < txEnd {
                    let sliceEnd = min(txEnd, i + rowsPerStmt)
                    let placeholders = Array(repeating: spec.rowPlaceholder, count: sliceEnd - i)
                        .joined(separator: ",")
                    let sql = "\(spec.prefixSql) \(placeholders) \(spec.suffixSql)"
                    var values: [SQLiteValue] = []
                    values.reserveCapacity((sliceEnd - i) * spec.colsPerRow)
                    for j in i..<sliceEnd {
                        values.append(contentsOf: encode(items[j]))
                    }
                    try db.run(sql, bindings: values)
                    i = sliceEnd
                }
            }
            txStart = txEnd
        }
        return true
    }

    @discardableResult
    public func upsertBatch(
        _ batch: ParsedSyncBatch,
        timeZone: String,
        shouldCancel: (() -> Bool)? = nil
    ) throws -> SyncResult {
        let s = StorageSchema.upserts
        let results = [
            try streamUpsert(s.heartRate, batch.heartRate, encode: { RowCodec.encodeHeartRateParams($0, timeZone: timeZone) }, shouldCancel: shouldCancel),
            try streamUpsert(s.restingHr, batch.restingHr, encode: RowCodec.encodeRestingHrParams, shouldCancel: shouldCancel),
            try streamUpsert(s.sleep, batch.sleep, encode: { RowCodec.encodeSleepParams($0, timeZone: timeZone) }, shouldCancel: shouldCancel),
            try streamUpsert(s.spo2, batch.spo2, encode: { RowCodec.encodeSpO2Params($0, timeZone: timeZone) }, shouldCancel: shouldCancel),
            try streamUpsert(s.stress, batch.stress, encode: { RowCodec.encodeStressParams($0, timeZone: timeZone) }, shouldCancel: shouldCancel),
            try streamUpsert(s.steps, batch.steps, encode: { RowCodec.encodeStepsParams($0, timeZone: timeZone) }, shouldCancel: shouldCancel),
            try streamUpsert(s.calories, batch.calories, encode: { RowCodec.encodeCaloriesParams($0, timeZone: timeZone) }, shouldCancel: shouldCancel),
            try streamUpsert(s.workouts, batch.workouts, encode: { RowCodec.encodeWorkoutParams($0, timeZone: timeZone) }, shouldCancel: shouldCancel),
        ]

        guard results.allSatisfy({ $0 }) else { return .empty }
        return SyncResult(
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

    // MARK: - 范围查询（对应 PulseDataReader）

    public func getHeartRateByDateRange(startDate: String, endDate: String) throws -> [String: [HeartRateSample]] {
        var map: [String: [HeartRateSample]] = [:]
        try db.query(
            "SELECT ts, date, bpm, source FROM heart_rate_samples WHERE date >= ? AND date <= ? ORDER BY date ASC, ts ASC",
            bindings: [.text(startDate), .text(endDate)]
        ) { row in
            let date = row.text("date") ?? ""
            let sample = HeartRateSample(
                timestamp: row.int("ts") ?? 0,
                bpm: row.int("bpm") ?? 0,
                source: row.text("source")
            )
            map[date, default: []].append(sample)
        }
        return map
    }

    public func getRestingHrRange(startDate: String, endDate: String) throws -> [String: Int] {
        var map: [String: Int] = [:]
        try db.query(
            "SELECT date, bpm FROM resting_hr_daily WHERE date >= ? AND date <= ?",
            bindings: [.text(startDate), .text(endDate)]
        ) { row in
            if let date = row.text("date"), let bpm = row.int("bpm") {
                map[date] = bpm
            }
        }
        return map
    }

    public func getSleepSessionsByDateRange(startDate: String, endDate: String) throws -> [StoredSleepRow] {
        var rows: [StoredSleepRow] = []
        try db.query(
            """
            SELECT start_ts, end_ts, date, duration_min, deep_min, light_min, rem_min, awake_min,
                   efficiency, stages_json, avg_hrv, min_hrv, max_hrv, hrv_ts, avg_hr,
                   in_bed_start_ts, in_bed_end_ts, breath_rate, breath_quality, tz_offset_min
            FROM sleep_sessions WHERE date >= ? AND date <= ? ORDER BY date ASC, start_ts ASC
            """,
            bindings: [.text(startDate), .text(endDate)]
        ) { row in
            rows.append(RowCodec.mapSleepRow(row))
        }
        return rows
    }

    public func getSpO2ByDateRange(startDate: String, endDate: String) throws -> [String: [Int]] {
        var map: [String: [Int]] = [:]
        try db.query(
            "SELECT date, value FROM spo2_samples WHERE date >= ? AND date <= ? ORDER BY date ASC, ts ASC",
            bindings: [.text(startDate), .text(endDate)]
        ) { row in
            if let date = row.text("date"), let value = row.int("value") {
                map[date, default: []].append(value)
            }
        }
        return map
    }

    public func getSpO2SamplesByTimestampRange(startTs: Int, endTs: Int) throws -> [SpO2Sample] {
        var samples: [SpO2Sample] = []
        try db.query(
            "SELECT ts, value FROM spo2_samples WHERE ts >= ? AND ts <= ? ORDER BY ts ASC",
            bindings: [.int(startTs), .int(endTs)]
        ) { row in
            samples.append(SpO2Sample(timestamp: row.int("ts") ?? 0, value: row.int("value") ?? 0))
        }
        return samples
    }

    public func getSpO2SamplesWithTimestampsByDateRange(startDate: String, endDate: String) throws -> [SpO2Sample] {
        var samples: [SpO2Sample] = []
        try db.query(
            "SELECT ts, value FROM spo2_samples WHERE date >= ? AND date <= ? ORDER BY date ASC, ts ASC",
            bindings: [.text(startDate), .text(endDate)]
        ) { row in
            samples.append(SpO2Sample(timestamp: row.int("ts") ?? 0, value: row.int("value") ?? 0))
        }
        if samples.count > 1 {
            for i in 1..<samples.count where samples[i].timestamp < samples[i - 1].timestamp {
                return samples.sorted { $0.timestamp < $1.timestamp }
            }
        }
        return samples
    }

    public func getStressByDateRange(startDate: String, endDate: String) throws -> [String: [StressSample]] {
        var map: [String: [StressSample]] = [:]
        try db.query(
            "SELECT ts, date, value, source FROM stress_samples WHERE date >= ? AND date <= ? ORDER BY date ASC, ts ASC",
            bindings: [.text(startDate), .text(endDate)]
        ) { row in
            let date = row.text("date") ?? ""
            map[date, default: []].append(
                StressSample(
                    timestamp: row.int("ts") ?? 0,
                    value: row.int("value") ?? 0,
                    source: row.text("source")
                )
            )
        }
        return map
    }

    public func getStepsByDateRange(startDate: String, endDate: String) throws -> [String: Int] {
        var map: [String: Int] = [:]
        try db.query(
            "SELECT date, SUM(steps) as total FROM steps_hourly WHERE date >= ? AND date <= ? GROUP BY date",
            bindings: [.text(startDate), .text(endDate)]
        ) { row in
            if let date = row.text("date") {
                map[date] = row.int("total") ?? 0
            }
        }
        return map
    }

    public func getHourlyStepsByDateRange(startDate: String, endDate: String) throws -> [String: [(ts: Int, steps: Int)]] {
        var map: [String: [(ts: Int, steps: Int)]] = [:]
        try db.query(
            "SELECT date, ts, steps FROM steps_hourly WHERE date >= ? AND date <= ? AND steps > 0 ORDER BY date ASC, ts ASC",
            bindings: [.text(startDate), .text(endDate)]
        ) { row in
            let date = row.text("date") ?? ""
            map[date, default: []].append((row.int("ts") ?? 0, row.int("steps") ?? 0))
        }
        return map
    }

    public func getCaloriesByDateRange(startDate: String, endDate: String) throws -> [String: Int] {
        var map: [String: Int] = [:]
        try db.query(
            "SELECT date, SUM(calories) as total FROM calories_hourly WHERE date >= ? AND date <= ? GROUP BY date",
            bindings: [.text(startDate), .text(endDate)]
        ) { row in
            if let date = row.text("date") {
                map[date] = row.int("total") ?? 0
            }
        }
        return map
    }

    public func getWorkoutsByDateRange(startDate: String, endDate: String) throws -> [StoredWorkoutRow] {
        var rows: [StoredWorkoutRow] = []
        try db.query(
            """
            SELECT start_ts, end_ts, date, sport_key, category, sport_type, duration_sec,
                   distance_m, calories, avg_hr, max_hr, min_hr, avg_pace, max_speed, steps,
                   avg_cadence, zones_json, elevation_gain_m, elevation_loss_m, aerobic_effect,
                   anaerobic_effect, recovery_time_hours, avg_stride_cm, avg_ground_contact_ms,
                   tz_offset_min, weather_temp_c, weather_humidity_pct, weather_dew_point_c,
                   weather_city_id
            FROM workouts WHERE date >= ? AND date <= ? ORDER BY date DESC, start_ts DESC
            """,
            bindings: [.text(startDate), .text(endDate)]
        ) { row in
            rows.append(RowCodec.mapWorkoutRow(row))
        }
        return rows
    }

    // MARK: - 身体成分（独立数据域，不参与既有指标计算）

    @discardableResult
    public func upsertBodyComposition(_ samples: [BodyCompositionSample]) throws -> Int {
        try streamUpsert(
            StorageSchema.upserts.bodyComposition,
            samples,
            encode: RowCodec.encodeBodyCompositionParams
        )
        return samples.count
    }

    public func getBodyCompositionByDateRange(startDate: String, endDate: String) throws -> [BodyCompositionSample] {
        var result: [BodyCompositionSample] = []
        try db.query(
            "SELECT * FROM body_composition WHERE date >= ? AND date <= ? ORDER BY ts ASC, source ASC",
            bindings: [.text(startDate), .text(endDate)]
        ) { row in
            if let sample = RowCodec.mapBodyCompositionRow(row) { result.append(sample) }
        }
        return result
    }

    public func deleteBodyComposition(ts: Int, source: BodyCompositionSource) throws {
        try db.run(
            "DELETE FROM body_composition WHERE ts = ? AND source = ?",
            bindings: [.int(ts), .text(source.rawValue)]
        )
    }

    // MARK: - 保留策略与清理

    public func pruneOldData(timeZone: String, retentionDays: Int = HealthStore.sampleRetentionDays) throws {
        let today = TimeSupport.todayIso(timeZone: timeZone)
        let sampleCutoff = TimeSupport.shiftIsoDate(today, deltaDays: -max(120, retentionDays))
        let dailyCutoff = TimeSupport.shiftIsoDate(
            today,
            deltaDays: -max(HealthStore.dailyRetentionDays, retentionDays)
        )
        let statements: [(String, [SQLiteValue])] = [
            ("DELETE FROM heart_rate_samples WHERE date < ?", [.text(sampleCutoff)]),
            ("DELETE FROM spo2_samples WHERE date < ?", [.text(sampleCutoff)]),
            ("DELETE FROM stress_samples WHERE date < ?", [.text(sampleCutoff)]),
            ("DELETE FROM resting_hr_daily WHERE date < ?", [.text(dailyCutoff)]),
            ("DELETE FROM sleep_sessions WHERE date < ?", [.text(dailyCutoff)]),
            ("DELETE FROM steps_hourly WHERE date < ?", [.text(dailyCutoff)]),
            ("DELETE FROM calories_hourly WHERE date < ?", [.text(dailyCutoff)]),
            ("DELETE FROM workouts WHERE date < ?", [.text(dailyCutoff)]),
        ]
        try db.transaction {
            for (sql, bindings) in statements {
                try db.run(sql, bindings: bindings)
            }
        }
    }

    public func clearHealthMetrics() throws {
        let tables = [
            "heart_rate_samples", "resting_hr_daily", "sleep_sessions", "spo2_samples",
            "stress_samples", "steps_hourly", "calories_hourly", "workouts",
        ]
        try db.transaction {
            for table in tables {
                try db.run("DELETE FROM \(table)")
            }
            try setKv("sync_status", RowCodec.encodeJSON(emptySyncStatus))
        }
    }
}
