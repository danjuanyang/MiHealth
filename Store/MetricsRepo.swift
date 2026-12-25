import Foundation
import SQLite3

// MARK: - ParsedSyncBatch (camelCase JSON from miprotocol.js)

struct ParsedSyncBatch: Decodable {
    let heartRate: [HRRow]
    let restingHr: [RestingHRRow]
    let sleep: [SleepSessionRow]
    let spo2: [SpO2Row]
    let steps: [StepsRow]
    let calories: [CaloriesRow]
    let deviceModel: String?
    let failedStreams: [FailedStream]?

    struct HRRow: Decodable { let timestamp: Int; let bpm: Int; let source: String?; let tzOffsetMin: Int? }
    struct RestingHRRow: Decodable { let timestamp: Int; let date: String; let bpm: Int }
    struct SpO2Row: Decodable { let timestamp: Int; let value: Int; let tzOffsetMin: Int? }
    struct StepsRow: Decodable { let timestamp: Int; let steps: Int; let tzOffsetMin: Int? }
    struct CaloriesRow: Decodable { let timestamp: Int; let calories: Int; let tzOffsetMin: Int? }
    struct FailedStream: Decodable { let name: String; let error: String }
    struct Stage: Decodable { let startTime: Int; let endTime: Int; let stage: Int }
    struct SleepSessionRow: Decodable {
        let startTime: Int
        let endTime: Int
        let inBedStartTs: Int?
        let inBedEndTs: Int?
        let durationMin: Int
        let deepMin: Int
        let lightMin: Int
        let remMin: Int
        let awakeMin: Int
        let efficiency: Int
        let stages: [Stage]
        let avgHrvMs: Double?
        let minHrvMs: Double?
        let maxHrvMs: Double?
        let hrvAnalysisTimeSec: Int?
        let avgHr: Double?
        let breathRate: Double?
        let breathQuality: Int?
        let tzOffsetMin: Int?
    }
}

// MARK: - Local date assignment (mirrors time/index.ts formatDateWithTzOffset)

func formatDateWithTzOffset(_ epochSec: Int, _ tzOffsetMin: Int?, fallbackOffsetMin: Int = 480) -> String {
    let valid = tzOffsetMin.map { $0 >= -720 && $0 <= 840 } ?? false
    let offset = valid ? tzOffsetMin! : fallbackOffsetMin
    let shifted = TimeInterval(epochSec + offset * 60)
    let date = Date(timeIntervalSince1970: shifted)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let c = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", c.year ?? 1970, c.month ?? 1, c.day ?? 1)
}

func shiftIsoDate(_ date: String, _ days: Int) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd"
    f.timeZone = TimeZone(secondsFromGMT: 0)!
    guard let d = f.date(from: date),
          let shifted = calendar.date(byAdding: .day, value: days, to: d) else { return date }
    return f.string(from: shifted)
}

// MARK: - SQLite repository

final class MetricsRepo {
    static let shared = MetricsRepo()
    private var db: OpaquePointer?

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = support.appendingPathComponent("MiHealth", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let path = dir.appendingPathComponent("metrics.sqlite").path
        if sqlite3_open(path, &db) != SQLITE_OK {
            NSLog("[MetricsRepo] failed to open SQLite at %@", path)
            return
        }
        sqlite3_exec(db, "PRAGMA journal_mode=WAL; PRAGMA busy_timeout=5000;", nil, nil, nil)
        for stmt in StoreSchema.statements {
            sqlite3_exec(db, stmt, nil, nil, nil)
        }
        setKv("schema_version", String(StoreSchema.version))
    }

    deinit { sqlite3_close(db) }

    private func exec(_ sql: String, _ params: [Any?] = []) -> Bool {
        guard let db = db else { return false }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            NSLog("[MetricsRepo] prepare failed: %s", sqlite3_errmsg(db))
            return false
        }
        defer { sqlite3_finalize(stmt) }
        for (i, value) in params.enumerated() {
            let idx = Int32(i + 1)
            if let v = value as? Int {
                sqlite3_bind_int64(stmt, idx, Int64(v))
            } else if let v = value as? Double {
                sqlite3_bind_double(stmt, idx, v)
            } else if let v = value as? String {
                sqlite3_bind_text(stmt, idx, v, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            } else {
                sqlite3_bind_null(stmt, idx)
            }
        }
        if sqlite3_step(stmt) != SQLITE_DONE {
            NSLog("[MetricsRepo] step failed: %s", sqlite3_errmsg(db))
            return false
        }
        return true
    }

    private func queryRows(_ sql: String, _ params: [Any?] = [], handler: (OpaquePointer) -> Void) {
        guard let db = db else { return }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        for (i, value) in params.enumerated() {
            let idx = Int32(i + 1)
            if let v = value as? String {
                sqlite3_bind_text(stmt, idx, v, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            } else if let v = value as? Int {
                sqlite3_bind_int64(stmt, idx, Int64(v))
            } else {
                sqlite3_bind_null(stmt, idx)
            }
        }
        while sqlite3_step(stmt) == SQLITE_ROW { handler(stmt!) }
    }

    func setKv(_ key: String, _ value: String) {
        let now = Int(Date().timeIntervalSince1970)
        _ = exec("INSERT OR REPLACE INTO kv_store(key, value, updated_at) VALUES(?,?,?)", [key, value, now])
    }

    func getKv(_ key: String) -> String? {
        var out: String?
        queryRows("SELECT value FROM kv_store WHERE key = ?", [key]) { stmt in
            if let c = sqlite3_column_text(stmt, 0) { out = String(cString: c) }
        }
        return out
    }

    // MARK: Ingest

    func ingest(_ batch: ParsedSyncBatch, timeZone: String = "Asia/Shanghai") {
        let fallbackOffset = TimeZone(identifier: timeZone)?.secondsFromGMT() ?? 8 * 3600
        let fbMin = fallbackOffset / 60
        sqlite3_exec(db, "BEGIN TRANSACTION;", nil, nil, nil)
        defer { sqlite3_exec(db, "COMMIT;", nil, nil, nil) }

        for s in batch.heartRate {
            _ = exec("INSERT OR REPLACE INTO heart_rate_samples(ts,date,bpm,source) VALUES(?,?,?,?)",
                     [s.timestamp, formatDateWithTzOffset(s.timestamp, s.tzOffsetMin, fallbackOffsetMin: fbMin),
                      s.bpm, s.source ?? "heart_rate"])
        }
        for s in batch.restingHr {
            _ = exec("INSERT OR REPLACE INTO resting_hr_daily(date,ts,bpm) VALUES(?,?,?)", [s.date, s.timestamp, s.bpm])
        }
        for s in batch.sleep {
            let stages = (try? JSONSerialization.data(withJSONObject: s.stages.map { ["startTime": $0.startTime, "endTime": $0.endTime, "stage": $0.stage] }))
                .map { String(decoding: $0, as: UTF8.self) } ?? "[]"
            _ = exec("""
                INSERT OR REPLACE INTO sleep_sessions(
                    start_ts,end_ts,date,duration_min,deep_min,light_min,rem_min,awake_min,
                    efficiency,stages_json,avg_hrv,min_hrv,max_hrv,hrv_ts,avg_hr,
                    in_bed_start_ts,in_bed_end_ts,breath_rate,breath_quality,tz_offset_min
                ) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
                """, [
                    s.startTime, s.endTime,
                    formatDateWithTzOffset(s.endTime, s.tzOffsetMin, fallbackOffsetMin: fbMin),
                    s.durationMin, s.deepMin, s.lightMin, s.remMin, s.awakeMin, s.efficiency, stages,
                    s.avgHrvMs, s.minHrvMs, s.maxHrvMs, s.hrvAnalysisTimeSec, s.avgHr,
                    s.inBedStartTs, s.inBedEndTs, s.breathRate, s.breathQuality, s.tzOffsetMin
                ])
        }
        for s in batch.spo2 {
            _ = exec("INSERT OR REPLACE INTO spo2_samples(ts,date,value) VALUES(?,?,?)",
                     [s.timestamp, formatDateWithTzOffset(s.timestamp, s.tzOffsetMin, fallbackOffsetMin: fbMin), s.value])
        }
        for s in batch.steps {
            _ = exec("INSERT OR REPLACE INTO steps_hourly(ts,date,steps) VALUES(?,?,?)",
                     [s.timestamp, formatDateWithTzOffset(s.timestamp, s.tzOffsetMin, fallbackOffsetMin: fbMin), s.steps])
        }
        for s in batch.calories {
            _ = exec("INSERT OR REPLACE INTO calories_hourly(ts,date,calories) VALUES(?,?,?)",
                     [s.timestamp, formatDateWithTzOffset(s.timestamp, s.tzOffsetMin, fallbackOffsetMin: fbMin), s.calories])
        }
        pruneRetention(days: 90)
    }

    private func pruneRetention(days: Int) {
        let cutoff = shiftIsoDate(formatDateWithTzOffset(Int(Date().timeIntervalSince1970), 480), -days)
        for table in ["heart_rate_samples", "sleep_sessions", "spo2_samples", "steps_hourly", "calories_hourly", "resting_hr_daily"] {
            _ = exec("DELETE FROM \(table) WHERE date < ?", [cutoff])
        }
    }

    // MARK: Queries for AnalyticsCore

    func dates(from start: String, to end: String) -> [String] {
        var out: [String] = []
        queryRows("SELECT DISTINCT date FROM heart_rate_samples WHERE date BETWEEN ? AND ? UNION SELECT DISTINCT date FROM sleep_sessions WHERE date BETWEEN ? AND ? ORDER BY 1",
                  [start, end, start, end]) { stmt in
            if let c = sqlite3_column_text(stmt, 0) { out.append(String(cString: c)) }
        }
        return out
    }

    func heartRate(on date: String) -> [(ts: Int, bpm: Int)] {
        var out: [(Int, Int)] = []
        queryRows("SELECT ts, bpm FROM heart_rate_samples WHERE date = ? ORDER BY ts", [date]) { stmt in
            out.append((Int(sqlite3_column_int64(stmt, 0)), Int(sqlite3_column_int32(stmt, 1))))
        }
        return out
    }

    func restingHr(on date: String) -> Int? {
        var out: Int?
        queryRows("SELECT bpm FROM resting_hr_daily WHERE date = ?", [date]) { stmt in
            out = Int(sqlite3_column_int32(stmt, 0))
        }
        return out
    }

    func spo2(on date: String) -> [Int] {
        var out: [Int] = []
        queryRows("SELECT value FROM spo2_samples WHERE date = ? ORDER BY ts", [date]) { stmt in
            out.append(Int(sqlite3_column_int32(stmt, 0)))
        }
        return out
    }

    func steps(on date: String) -> Int {
        var total = 0
        queryRows("SELECT COALESCE(SUM(steps), 0) FROM steps_hourly WHERE date = ?", [date]) { stmt in
            total = Int(sqlite3_column_int64(stmt, 0))
        }
        return total
    }

    func calories(on date: String) -> Int {
        var total = 0
        queryRows("SELECT COALESCE(SUM(calories), 0) FROM calories_hourly WHERE date = ?", [date]) { stmt in
            total = Int(sqlite3_column_int64(stmt, 0))
        }
        return total
    }

    /// Sleep rows for a date, with stages JSON decoded.
    func sleepRows(from start: String, to end: String) -> [LocalSleepRow] {
        var out: [LocalSleepRow] = []
        queryRows("""
            SELECT date, start_ts, end_ts, duration_min, deep_min, light_min, rem_min, awake_min,
                   efficiency, stages_json, avg_hrv, avg_hr, breath_rate, tz_offset_min, in_bed_start_ts
            FROM sleep_sessions WHERE date BETWEEN ? AND ? ORDER BY start_ts
            """, [start, end]) { stmt in
            let str = { (i: Int32) -> String? in
                guard let c = sqlite3_column_text(stmt, i) else { return nil }
                return String(cString: c)
            }
            let dbl = { (i: Int32) -> Double? in
                sqlite3_column_type(stmt, i) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, i)
            }
            let int = { (i: Int32) -> Int in Int(sqlite3_column_int64(stmt, i)) }
            let stagesJson = str(9) ?? "[]"
            let stages: [LocalSleepStage] = (try? JSONDecoder().decode([LocalSleepStage].self, from: Data(stagesJson.utf8))) ?? []
            out.append(LocalSleepRow(
                date: str(0) ?? "", startTime: int(1), endTime: int(2),
                durationMin: int(3), deepMin: int(4), lightMin: int(5), remMin: int(6), awakeMin: int(7),
                efficiency: int(8), stages: stages, avgHrvMs: dbl(10), avgHr: dbl(11),
                breathRate: dbl(12), tzOffsetMin: sqlite3_column_type(stmt, 13) == SQLITE_NULL ? nil : int(13),
                inBedStartTs: sqlite3_column_type(stmt, 14) == SQLITE_NULL ? nil : int(14)
            ))
        }
        return out
    }
}

struct LocalSleepStage: Codable { let startTime: Int; let endTime: Int; let stage: Int }

struct LocalSleepRow {
    let date: String
    let startTime: Int
    let endTime: Int
    let durationMin: Int
    let deepMin: Int
    let lightMin: Int
    let remMin: Int
    let awakeMin: Int
    let efficiency: Int
    let stages: [LocalSleepStage]
    let avgHrvMs: Double?
    let avgHr: Double?
    let breathRate: Double?
    let tzOffsetMin: Int?
    let inBedStartTs: Int?
}
