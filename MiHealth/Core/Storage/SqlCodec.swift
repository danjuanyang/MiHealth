import Foundation
import GRDB

/// SQL 行编解码与合并，等价移植参考 `packages/core/src/storage/sqlCodec.ts`。
///
/// 列顺序与参考 `storage/schema.ts`（`buildMetricUpsertSpecs` / 任务 9 的 `Schema.swift`）一致：
/// - `stages_json`：手写紧凑 JSON（`[{"startTime":..,"endTime":..,"stage":..}]`），与 TS
///   `JSON.stringify` 的键序/整数格式逐字节一致；
/// - `zones_json`：手写紧凑 JSON（`{"warmup":..,"fatBurn":..,"aerobic":..,"anaerobic":..,"extreme":..}`）。
/// 不使用 `JSONEncoder`（键序不稳定、数字可能带 `.0`）或 `JSONSerialization`（字典键序不保证）。

// MARK: - Raw SQL 行

/// 对应参考 `RawSleepSqlRow`（列名 snake_case -> Swift camelCase）。
struct RawSleepSQLRow {
    var startTs: Int
    var endTs: Int
    var date: String
    var durationMin: Int
    var deepMin: Int
    var lightMin: Int
    var remMin: Int
    var awakeMin: Int
    var efficiency: Int
    var stagesJSON: String
    var avgHrv: Double?
    var minHrv: Double?
    var maxHrv: Double?
    var hrvTs: Int?
    var avgHr: Int?
    var inBedStartTs: Int? = nil
    var inBedEndTs: Int? = nil
    var breathRate: Double? = nil
    var breathQuality: Int? = nil
    var tzOffsetMin: Int? = nil
}

/// 对应参考 `RawWorkoutSqlRow`。
struct RawWorkoutSQLRow {
    var startTs: Int
    var endTs: Int
    var date: String
    var sportKey: String
    var category: String
    var sportType: Int?
    var durationSec: Int
    var distanceM: Double?
    var calories: Double?
    var avgHr: Int?
    var maxHr: Int?
    var minHr: Int?
    var avgPace: Double?
    var maxSpeed: Double?
    var steps: Int?
    var avgCadence: Int?
    var zonesJSON: String
    var elevationGainM: Double? = nil
    var elevationLossM: Double? = nil
    var aerobicEffect: Double? = nil
    var anaerobicEffect: Double? = nil
    var recoveryTimeHours: Int? = nil
    var avgStrideCm: Int? = nil
    var avgGroundContactMs: Int? = nil
    var tzOffsetMin: Int? = nil
    var weatherTempC: Double? = nil
    var weatherHumidityPct: Int? = nil
    var weatherDewPointC: Double? = nil
    var weatherCityId: String? = nil
}

// MARK: - 列定义（与 Schema 对齐）

/// `sleep_sessions` 列顺序与 upsert 语句。
struct SleepRowSQL {
    static let table = "sleep_sessions"
    static let columns: [String] = [
        "start_ts", "end_ts", "date", "duration_min", "deep_min", "light_min", "rem_min",
        "awake_min", "efficiency", "stages_json", "avg_hrv", "min_hrv", "max_hrv", "hrv_ts",
        "avg_hr", "in_bed_start_ts", "in_bed_end_ts", "breath_rate", "breath_quality",
        "tz_offset_min",
    ]
    static let conflictColumns: [String] = ["start_ts"]
    static let updateClause: String = """
    end_ts = CASE WHEN \(SleepRowSQL.coreGuard) THEN excluded.end_ts ELSE sleep_sessions.end_ts END,
           date = CASE WHEN \(SleepRowSQL.coreGuard) AND (excluded.tz_offset_min IS NOT NULL OR sleep_sessions.tz_offset_min IS NULL) THEN excluded.date ELSE sleep_sessions.date END,
           duration_min = CASE WHEN \(SleepRowSQL.coreGuard) THEN excluded.duration_min ELSE sleep_sessions.duration_min END,
           deep_min = CASE WHEN (excluded.deep_min + excluded.light_min + excluded.rem_min) > 0 AND \(SleepRowSQL.coreGuard) THEN excluded.deep_min ELSE sleep_sessions.deep_min END,
           light_min = CASE WHEN (excluded.deep_min + excluded.light_min + excluded.rem_min) > 0 AND \(SleepRowSQL.coreGuard) THEN excluded.light_min ELSE sleep_sessions.light_min END,
           rem_min = CASE WHEN (excluded.deep_min + excluded.light_min + excluded.rem_min) > 0 AND \(SleepRowSQL.coreGuard) THEN excluded.rem_min ELSE sleep_sessions.rem_min END,
           awake_min = CASE WHEN (excluded.deep_min + excluded.light_min + excluded.rem_min) > 0 AND \(SleepRowSQL.coreGuard) THEN excluded.awake_min ELSE sleep_sessions.awake_min END,
           efficiency = CASE WHEN excluded.efficiency > 0 AND (\(SleepRowSQL.coreGuard) OR sleep_sessions.efficiency <= 0) THEN excluded.efficiency ELSE sleep_sessions.efficiency END,
           stages_json = CASE WHEN length(excluded.stages_json) > 2 AND \(SleepRowSQL.coreGuard) THEN excluded.stages_json ELSE sleep_sessions.stages_json END,
           avg_hrv = COALESCE(excluded.avg_hrv, sleep_sessions.avg_hrv),
           min_hrv = COALESCE(excluded.min_hrv, sleep_sessions.min_hrv),
           max_hrv = COALESCE(excluded.max_hrv, sleep_sessions.max_hrv),
           hrv_ts = COALESCE(excluded.hrv_ts, sleep_sessions.hrv_ts),
           avg_hr = COALESCE(excluded.avg_hr, sleep_sessions.avg_hr),
           in_bed_start_ts = COALESCE(excluded.in_bed_start_ts, sleep_sessions.in_bed_start_ts),
           in_bed_end_ts = COALESCE(excluded.in_bed_end_ts, sleep_sessions.in_bed_end_ts),
           breath_rate = COALESCE(excluded.breath_rate, sleep_sessions.breath_rate),
           breath_quality = COALESCE(excluded.breath_quality, sleep_sessions.breath_quality),
           tz_offset_min = COALESCE(excluded.tz_offset_min, sleep_sessions.tz_offset_min)
    """

    /// 入站睡眠行仅在非空、不降级 staged 行、且不把已存整夜截短超过 15% 时才替换核心几何。
    static let coreGuard = """
    (
      excluded.duration_min > 0
      AND ((excluded.deep_min + excluded.light_min + excluded.rem_min) > 0 OR (sleep_sessions.deep_min + sleep_sessions.light_min + sleep_sessions.rem_min) = 0)
      AND (sleep_sessions.duration_min <= 0 OR excluded.duration_min >= sleep_sessions.duration_min * 0.85)
    )
    """
}

/// `workouts` 列顺序与 upsert 语句。
struct WorkoutRowSQL {
    static let table = "workouts"
    static let columns: [String] = [
        "start_ts", "end_ts", "date", "sport_key", "category", "sport_type", "duration_sec",
        "distance_m", "calories", "avg_hr", "max_hr", "min_hr", "avg_pace", "max_speed",
        "steps", "avg_cadence", "zones_json", "elevation_gain_m", "elevation_loss_m",
        "aerobic_effect", "anaerobic_effect", "recovery_time_hours", "avg_stride_cm",
        "avg_ground_contact_ms", "tz_offset_min", "weather_temp_c", "weather_humidity_pct",
        "weather_dew_point_c", "weather_city_id",
    ]
    static let conflictColumns: [String] = ["start_ts", "sport_key"]
    static let updateClause: String = """
    end_ts = CASE WHEN excluded.duration_sec > 0 THEN excluded.end_ts ELSE workouts.end_ts END,
           date = CASE WHEN excluded.tz_offset_min IS NOT NULL OR workouts.tz_offset_min IS NULL THEN excluded.date ELSE workouts.date END,
           category = excluded.category,
           sport_type = excluded.sport_type,
           duration_sec = CASE WHEN excluded.duration_sec > 0 THEN excluded.duration_sec ELSE workouts.duration_sec END,
           distance_m = COALESCE(excluded.distance_m, workouts.distance_m),
           calories = COALESCE(excluded.calories, workouts.calories),
           avg_hr = COALESCE(excluded.avg_hr, workouts.avg_hr),
           max_hr = COALESCE(excluded.max_hr, workouts.max_hr),
           min_hr = COALESCE(excluded.min_hr, workouts.min_hr),
           avg_pace = COALESCE(excluded.avg_pace, workouts.avg_pace),
           max_speed = COALESCE(excluded.max_speed, workouts.max_speed),
           steps = COALESCE(excluded.steps, workouts.steps),
           avg_cadence = COALESCE(excluded.avg_cadence, workouts.avg_cadence),
           zones_json = CASE WHEN excluded.zones_json != '\(SqlCodec.emptyWorkoutZonesJSON)' AND length(excluded.zones_json) > 2 THEN excluded.zones_json ELSE workouts.zones_json END,
           elevation_gain_m = COALESCE(excluded.elevation_gain_m, workouts.elevation_gain_m),
           elevation_loss_m = COALESCE(excluded.elevation_loss_m, workouts.elevation_loss_m),
           aerobic_effect = COALESCE(excluded.aerobic_effect, workouts.aerobic_effect),
           anaerobic_effect = COALESCE(excluded.anaerobic_effect, workouts.anaerobic_effect),
           recovery_time_hours = COALESCE(excluded.recovery_time_hours, workouts.recovery_time_hours),
           avg_stride_cm = COALESCE(excluded.avg_stride_cm, workouts.avg_stride_cm),
           avg_ground_contact_ms = COALESCE(excluded.avg_ground_contact_ms, workouts.avg_ground_contact_ms),
           tz_offset_min = COALESCE(excluded.tz_offset_min, workouts.tz_offset_min),
           weather_temp_c = COALESCE(excluded.weather_temp_c, workouts.weather_temp_c),
           weather_humidity_pct = COALESCE(excluded.weather_humidity_pct, workouts.weather_humidity_pct),
           weather_dew_point_c = COALESCE(excluded.weather_dew_point_c, workouts.weather_dew_point_c),
           weather_city_id = COALESCE(excluded.weather_city_id, workouts.weather_city_id)
    """
}

struct UpsertSpec {
    let prefixSql: String
    let suffixSql: String
    let colsPerRow: Int
    let singleRowSql: String
}

private func makeUpsertSpec(
    table: String,
    cols: [String],
    conflictCols: [String],
    updateClause: String,
    multiUser: Bool
) -> UpsertSpec {
    let allCols = multiUser ? ["user_id"] + cols : cols
    let allConflict = multiUser ? ["user_id"] + conflictCols : conflictCols
    let prefixSql = "INSERT INTO \(table) (\(allCols.joined(separator: ", "))) VALUES"
    let suffixSql = "ON CONFLICT(\(allConflict.joined(separator: ", "))) DO UPDATE SET \(updateClause)"
    let placeholders = "(" + allCols.map { _ in "?" }.joined(separator: ", ") + ")"
    return UpsertSpec(
        prefixSql: prefixSql,
        suffixSql: suffixSql,
        colsPerRow: allCols.count,
        singleRowSql: "\(prefixSql) \(placeholders) \(suffixSql)"
    )
}

struct MetricUpsertSpecs {
    let heartRate: UpsertSpec
    let restingHr: UpsertSpec
    let sleep: UpsertSpec
    let spo2: UpsertSpec
    let stress: UpsertSpec
    let steps: UpsertSpec
    let calories: UpsertSpec
    let workouts: UpsertSpec

    /// 等价于参考 `buildMetricUpsertSpecs(multiUser)`。
    static func build(multiUser: Bool) -> MetricUpsertSpecs {
        MetricUpsertSpecs(
            heartRate: makeUpsertSpec(
                table: "heart_rate_samples",
                cols: ["ts", "date", "bpm", "source"],
                conflictCols: ["ts"],
                updateClause: "date = excluded.date, bpm = excluded.bpm, source = excluded.source",
                multiUser: multiUser
            ),
            restingHr: makeUpsertSpec(
                table: "resting_hr_daily",
                cols: ["date", "ts", "bpm"],
                conflictCols: ["date"],
                updateClause: "ts = excluded.ts, bpm = excluded.bpm",
                multiUser: multiUser
            ),
            sleep: makeUpsertSpec(
                table: SleepRowSQL.table,
                cols: SleepRowSQL.columns,
                conflictCols: SleepRowSQL.conflictColumns,
                updateClause: SleepRowSQL.updateClause,
                multiUser: multiUser
            ),
            spo2: makeUpsertSpec(
                table: "spo2_samples",
                cols: ["ts", "date", "value"],
                conflictCols: ["ts"],
                updateClause: "date = excluded.date, value = excluded.value",
                multiUser: multiUser
            ),
            stress: makeUpsertSpec(
                table: "stress_samples",
                cols: ["ts", "date", "value", "source"],
                conflictCols: ["ts"],
                updateClause: "date = excluded.date, value = excluded.value, source = excluded.source",
                multiUser: multiUser
            ),
            steps: makeUpsertSpec(
                table: "steps_hourly",
                cols: ["ts", "date", "steps"],
                conflictCols: ["ts"],
                updateClause: "date = excluded.date, steps = CASE WHEN excluded.steps > 0 THEN excluded.steps ELSE steps_hourly.steps END",
                multiUser: multiUser
            ),
            calories: makeUpsertSpec(
                table: "calories_hourly",
                cols: ["ts", "date", "calories"],
                conflictCols: ["ts"],
                updateClause: "date = excluded.date, calories = CASE WHEN excluded.calories > 0 THEN excluded.calories ELSE calories_hourly.calories END",
                multiUser: multiUser
            ),
            workouts: makeUpsertSpec(
                table: WorkoutRowSQL.table,
                cols: WorkoutRowSQL.columns,
                conflictCols: WorkoutRowSQL.conflictColumns,
                updateClause: WorkoutRowSQL.updateClause,
                multiUser: multiUser
            )
        )
    }

    /// 单用户独立 App 使用。
    static let standalone = MetricUpsertSpecs.build(multiUser: false)
}

// MARK: - 编解码

enum SqlCodec {
    static let emptyWorkoutZones = WorkoutHrZonesSec(
        warmup: 0, fatBurn: 0, aerobic: 0, anaerobic: 0, extreme: 0
    )

    /// TS `JSON.stringify(EMPTY_WORKOUT_ZONES)`。
    static let emptyWorkoutZonesJSON =
        "{\"warmup\":0,\"fatBurn\":0,\"aerobic\":0,\"anaerobic\":0,\"extreme\":0}"

    // MARK: 紧凑 JSON（与 TS JSON.stringify 键序/格式一致）

    /// 编码 `stages_json`：`[]` 或 `[{"startTime":..,"endTime":..,"stage":..},...]`。
    static func stagesJSON(_ stages: [SleepStage]) -> String {
        if stages.isEmpty { return "[]" }
        let body = stages.map { s in
            "{\"startTime\":\(s.startTime),\"endTime\":\(s.endTime),\"stage\":\(s.stage)}"
        }.joined(separator: ",")
        return "[" + body + "]"
    }

    /// 编码 `zones_json`：`{"warmup":..,"fatBurn":..,"aerobic":..,"anaerobic":..,"extreme":..}`。
    static func zonesJSON(_ zones: WorkoutHrZonesSec) -> String {
        "{\"warmup\":\(zones.warmup),\"fatBurn\":\(zones.fatBurn),\"aerobic\":\(zones.aerobic),"
            + "\"anaerobic\":\(zones.anaerobic),\"extreme\":\(zones.extreme)}"
    }

    // MARK: 行映射

    private static func parseStages(_ json: String) -> [SleepStage] {
        guard let data = json.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data),
              let array = parsed as? [[String: Any]] else {
            return []
        }
        var stages: [SleepStage] = []
        stages.reserveCapacity(array.count)
        for item in array {
            guard let st = (item["startTime"] as? NSNumber)?.intValue,
                  let et = (item["endTime"] as? NSNumber)?.intValue,
                  let stage = (item["stage"] as? NSNumber)?.intValue else {
                continue
            }
            stages.append(SleepStage(startTime: st, endTime: et, stage: stage))
        }
        return stages
    }

    private static func parseZones(_ json: String) -> WorkoutHrZonesSec {
        var zones = emptyWorkoutZones
        guard let data = json.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data),
              let dict = parsed as? [String: Any] else {
            return zones
        }
        if let v = (dict["warmup"] as? NSNumber)?.intValue { zones.warmup = v }
        if let v = (dict["fatBurn"] as? NSNumber)?.intValue { zones.fatBurn = v }
        if let v = (dict["aerobic"] as? NSNumber)?.intValue { zones.aerobic = v }
        if let v = (dict["anaerobic"] as? NSNumber)?.intValue { zones.anaerobic = v }
        if let v = (dict["extreme"] as? NSNumber)?.intValue { zones.extreme = v }
        return zones
    }

    /// 对应参考 `mapSleepRow`。`StoredSleepRow` 包裹完整 `SleepSession`：SQL 行不含
    /// `inBedStart/inBedEnd/tzIn15Min`，按裁定取 `inBedStart = startTime`、`inBedEnd = endTime`、
    /// `tzIn15Min = nil`。
    static func mapSleepRow(_ r: RawSleepSQLRow) -> StoredSleepRow {
        let stages = parseStages(r.stagesJSON)
        let session = SleepSession(
            startTime: r.startTs,
            endTime: r.endTs,
            inBedStart: r.startTs,
            inBedEnd: r.endTs,
            inBedStartTs: r.inBedStartTs,
            inBedEndTs: r.inBedEndTs,
            durationMin: r.durationMin,
            deepMin: r.deepMin,
            lightMin: r.lightMin,
            remMin: r.remMin,
            awakeMin: r.awakeMin,
            efficiency: r.efficiency,
            stages: stages,
            avgHrvMs: r.avgHrv,
            minHrvMs: r.minHrv,
            maxHrvMs: r.maxHrv,
            hrvAnalysisTimeSec: r.hrvTs,
            avgHr: r.avgHr,
            breathRate: r.breathRate,
            breathQuality: r.breathQuality,
            tzIn15Min: nil,
            tzOffsetMin: r.tzOffsetMin
        )
        return StoredSleepRow(session: session, date: r.date)
    }

    /// 对应参考 `mapWorkoutRow`。
    static func mapWorkoutRow(_ r: RawWorkoutSQLRow) -> StoredWorkoutRow {
        let zones = parseZones(r.zonesJSON)
        let workout = WorkoutRecord(
            startTime: r.startTs,
            endTime: r.endTs,
            sportKey: r.sportKey,
            category: r.category,
            sportType: r.sportType,
            durationSec: r.durationSec,
            distanceM: r.distanceM,
            calories: r.calories,
            avgHr: r.avgHr,
            maxHr: r.maxHr,
            minHr: r.minHr,
            avgPaceSecPerKm: r.avgPace,
            maxSpeedKmh: r.maxSpeed,
            steps: r.steps,
            avgCadence: r.avgCadence,
            zonesSec: zones,
            elevationGainM: r.elevationGainM,
            elevationLossM: r.elevationLossM,
            aerobicEffect: r.aerobicEffect,
            anaerobicEffect: r.anaerobicEffect,
            recoveryTimeHours: r.recoveryTimeHours,
            avgStrideCm: r.avgStrideCm,
            avgGroundContactMs: r.avgGroundContactMs,
            tzOffsetMin: r.tzOffsetMin,
            weatherTempC: r.weatherTempC,
            weatherHumidityPct: r.weatherHumidityPct,
            weatherDewPointC: r.weatherDewPointC,
            weatherCityId: r.weatherCityId
        )
        return StoredWorkoutRow(workout: workout, date: r.date)
    }

    // MARK: 参数编码（列顺序与 Schema 一致）

    /// 将可选值显式转为 `DatabaseValueConvertible?`（避免可选注入到协议存在类型的歧义）。
    private static func dbOpt(_ v: Int?) -> DatabaseValueConvertible? {
        guard let v = v else { return nil }
        return v
    }

    private static func dbOpt(_ v: Double?) -> DatabaseValueConvertible? {
        guard let v = v else { return nil }
        return v
    }

    private static func dbOpt(_ v: String?) -> DatabaseValueConvertible? {
        guard let v = v else { return nil }
        return v
    }

    static func encodeHeartRate(_ s: HeartRateSample, timeZone: String) -> [DatabaseValueConvertible?] {
        [
            s.timestamp,
            TimeUtil.formatDateWithTzOffset(s.timestamp, tzOffsetMin: s.tzOffsetMin, fallbackTimeZone: timeZone),
            s.bpm,
            s.source ?? "heart_rate",
        ]
    }

    static func encodeRestingHr(_ s: RestingHrSample) -> [DatabaseValueConvertible?] {
        [s.date, s.timestamp, s.bpm]
    }

    static func encodeSleep(_ s: SleepSession, timeZone: String) -> [DatabaseValueConvertible?] {
        [
            s.startTime,
            s.endTime,
            TimeUtil.formatDateWithTzOffset(s.endTime, tzOffsetMin: s.tzOffsetMin, fallbackTimeZone: timeZone),
            s.durationMin,
            s.deepMin,
            s.lightMin,
            s.remMin,
            s.awakeMin,
            s.efficiency,
            stagesJSON(s.stages),
            dbOpt(s.avgHrvMs),
            dbOpt(s.minHrvMs),
            dbOpt(s.maxHrvMs),
            dbOpt(s.hrvAnalysisTimeSec),
            dbOpt(s.avgHr),
            dbOpt(s.inBedStartTs),
            dbOpt(s.inBedEndTs),
            dbOpt(s.breathRate),
            dbOpt(s.breathQuality),
            dbOpt(s.tzOffsetMin),
        ]
    }

    /// 编码已存储/已合并的睡眠行（保留行自身的 `date`，供 `upsertBatch` 全量写回）。
    static func encodeSleepRow(_ row: StoredSleepRow) -> [DatabaseValueConvertible?] {
        let s = row.session
        return [
            s.startTime,
            s.endTime,
            row.date,
            s.durationMin,
            s.deepMin,
            s.lightMin,
            s.remMin,
            s.awakeMin,
            s.efficiency,
            stagesJSON(s.stages),
            dbOpt(s.avgHrvMs),
            dbOpt(s.minHrvMs),
            dbOpt(s.maxHrvMs),
            dbOpt(s.hrvAnalysisTimeSec),
            dbOpt(s.avgHr),
            dbOpt(s.inBedStartTs),
            dbOpt(s.inBedEndTs),
            dbOpt(s.breathRate),
            dbOpt(s.breathQuality),
            dbOpt(s.tzOffsetMin),
        ]
    }

    static func encodeSpO2(_ s: SpO2Sample, timeZone: String) -> [DatabaseValueConvertible?] {
        [
            s.timestamp,
            TimeUtil.formatDateWithTzOffset(s.timestamp, tzOffsetMin: s.tzOffsetMin, fallbackTimeZone: timeZone),
            s.value,
        ]
    }

    static func encodeStress(_ s: StressSample, timeZone: String) -> [DatabaseValueConvertible?] {
        [
            s.timestamp,
            TimeUtil.formatDateWithTzOffset(s.timestamp, tzOffsetMin: s.tzOffsetMin, fallbackTimeZone: timeZone),
            s.value,
            s.source ?? "stress",
        ]
    }

    static func encodeSteps(_ r: StepsRecord, timeZone: String) -> [DatabaseValueConvertible?] {
        [
            r.timestamp,
            TimeUtil.formatDateWithTzOffset(r.timestamp, tzOffsetMin: r.tzOffsetMin, fallbackTimeZone: timeZone),
            r.steps,
        ]
    }

    static func encodeCalories(_ r: CaloriesRecord, timeZone: String) -> [DatabaseValueConvertible?] {
        [
            r.timestamp,
            TimeUtil.formatDateWithTzOffset(r.timestamp, tzOffsetMin: r.tzOffsetMin, fallbackTimeZone: timeZone),
            r.calories,
        ]
    }

    static func encodeWorkout(_ w: WorkoutRecord, timeZone: String) -> [DatabaseValueConvertible?] {
        [
            w.startTime,
            w.endTime,
            TimeUtil.formatDateWithTzOffset(w.startTime, tzOffsetMin: w.tzOffsetMin, fallbackTimeZone: timeZone),
            w.sportKey,
            w.category,
            dbOpt(w.sportType),
            w.durationSec,
            dbOpt(w.distanceM),
            dbOpt(w.calories),
            dbOpt(w.avgHr),
            dbOpt(w.maxHr),
            dbOpt(w.minHr),
            dbOpt(w.avgPaceSecPerKm),
            dbOpt(w.maxSpeedKmh),
            dbOpt(w.steps),
            dbOpt(w.avgCadence),
            zonesJSON(w.zonesSec),
            dbOpt(w.elevationGainM),
            dbOpt(w.elevationLossM),
            dbOpt(w.aerobicEffect),
            dbOpt(w.anaerobicEffect),
            dbOpt(w.recoveryTimeHours),
            dbOpt(w.avgStrideCm),
            dbOpt(w.avgGroundContactMs),
            dbOpt(w.tzOffsetMin),
            dbOpt(w.weatherTempC),
            dbOpt(w.weatherHumidityPct),
            dbOpt(w.weatherDewPointC),
            dbOpt(w.weatherCityId),
        ]
    }

    /// 编码已存储/已合并的运动行（保留行自身的 `date`，供 `upsertBatch` 全量写回）。
    static func encodeWorkoutRow(_ row: StoredWorkoutRow) -> [DatabaseValueConvertible?] {
        let w = row.workout
        return [
            w.startTime,
            w.endTime,
            row.date,
            w.sportKey,
            w.category,
            dbOpt(w.sportType),
            w.durationSec,
            dbOpt(w.distanceM),
            dbOpt(w.calories),
            dbOpt(w.avgHr),
            dbOpt(w.maxHr),
            dbOpt(w.minHr),
            dbOpt(w.avgPaceSecPerKm),
            dbOpt(w.maxSpeedKmh),
            dbOpt(w.steps),
            dbOpt(w.avgCadence),
            zonesJSON(w.zonesSec),
            dbOpt(w.elevationGainM),
            dbOpt(w.elevationLossM),
            dbOpt(w.aerobicEffect),
            dbOpt(w.anaerobicEffect),
            dbOpt(w.recoveryTimeHours),
            dbOpt(w.avgStrideCm),
            dbOpt(w.avgGroundContactMs),
            dbOpt(w.tzOffsetMin),
            dbOpt(w.weatherTempC),
            dbOpt(w.weatherHumidityPct),
            dbOpt(w.weatherDewPointC),
            dbOpt(w.weatherCityId),
        ]
    }

    // MARK: 内存合并（与 SQLite ON CONFLICT 语义对齐）

    private static func workoutZonesHasSignal(_ zones: WorkoutHrZonesSec) -> Bool {
        zones.warmup + zones.fatBurn + zones.aerobic + zones.anaerobic + zones.extreme > 0
    }

    /// 对应参考 `mergeSleepRowInMemory`。
    static func mergeSleepRowInMemory(
        existing: StoredSleepRow?,
        incoming: SleepSession,
        timeZone: String
    ) -> StoredSleepRow {
        let incomingDate = TimeUtil.formatDateWithTzOffset(
            incoming.endTime, tzOffsetMin: incoming.tzOffsetMin, fallbackTimeZone: timeZone
        )
        guard let existing = existing else {
            return StoredSleepRow(session: incoming, date: incomingDate)
        }
        let incomingHasStages = incoming.deepMin + incoming.lightMin + incoming.remMin > 0
        let existingHasStages = existing.deepMin + existing.lightMin + existing.remMin > 0
        let shouldUpdateCore =
            incoming.durationMin > 0
            && (incomingHasStages || !existingHasStages)
            && (existing.durationMin <= 0
                || Double(incoming.durationMin) >= Double(existing.durationMin) * 0.85)
        let shouldUpdateStages = incomingHasStages && shouldUpdateCore
        let date: String
        if shouldUpdateCore && (incoming.tzOffsetMin != nil || existing.tzOffsetMin == nil) {
            date = incomingDate
        } else {
            date = existing.date
        }
        let outStartTime = incoming.startTime
        let outEndTime = shouldUpdateCore ? incoming.endTime : existing.endTime
        let outInBedStartTs = incoming.inBedStartTs ?? existing.inBedStartTs
        let outInBedEndTs = incoming.inBedEndTs ?? existing.inBedEndTs
        let session = SleepSession(
            startTime: outStartTime,
            endTime: outEndTime,
            inBedStart: outInBedStartTs ?? outStartTime,
            inBedEnd: outInBedEndTs ?? outEndTime,
            inBedStartTs: outInBedStartTs,
            inBedEndTs: outInBedEndTs,
            durationMin: shouldUpdateCore ? incoming.durationMin : existing.durationMin,
            deepMin: shouldUpdateStages ? incoming.deepMin : existing.deepMin,
            lightMin: shouldUpdateStages ? incoming.lightMin : existing.lightMin,
            remMin: shouldUpdateStages ? incoming.remMin : existing.remMin,
            awakeMin: shouldUpdateStages ? incoming.awakeMin : existing.awakeMin,
            efficiency: incoming.efficiency > 0 && (shouldUpdateCore || existing.efficiency <= 0)
                ? incoming.efficiency
                : existing.efficiency,
            stages: !incoming.stages.isEmpty && shouldUpdateCore ? incoming.stages : existing.stages,
            avgHrvMs: incoming.avgHrvMs ?? existing.avgHrvMs,
            minHrvMs: incoming.minHrvMs ?? existing.minHrvMs,
            maxHrvMs: incoming.maxHrvMs ?? existing.maxHrvMs,
            hrvAnalysisTimeSec: incoming.hrvAnalysisTimeSec ?? existing.hrvAnalysisTimeSec,
            avgHr: incoming.avgHr ?? existing.avgHr,
            breathRate: incoming.breathRate ?? existing.breathRate,
            breathQuality: incoming.breathQuality ?? existing.breathQuality,
            tzIn15Min: incoming.tzIn15Min ?? existing.tzIn15Min,
            tzOffsetMin: incoming.tzOffsetMin ?? existing.tzOffsetMin
        )
        return StoredSleepRow(session: session, date: date)
    }

    /// 对应参考 `mergeWorkoutRowInMemory`。
    static func mergeWorkoutRowInMemory(
        existing: StoredWorkoutRow?,
        incoming: WorkoutRecord,
        timeZone: String
    ) -> StoredWorkoutRow {
        let incomingDate = TimeUtil.formatDateWithTzOffset(
            incoming.startTime, tzOffsetMin: incoming.tzOffsetMin, fallbackTimeZone: timeZone
        )
        guard let existing = existing else {
            return StoredWorkoutRow(workout: incoming, date: incomingDate)
        }
        let e = existing.workout
        let date: String
        if incoming.tzOffsetMin != nil || existing.tzOffsetMin == nil {
            date = incomingDate
        } else {
            date = existing.date
        }
        let merged = WorkoutRecord(
            startTime: incoming.startTime,
            endTime: incoming.durationSec > 0 ? incoming.endTime : e.endTime,
            sportKey: incoming.sportKey,
            category: incoming.category,
            sportType: incoming.sportType,
            durationSec: incoming.durationSec > 0 ? incoming.durationSec : e.durationSec,
            distanceM: incoming.distanceM ?? e.distanceM,
            calories: incoming.calories ?? e.calories,
            avgHr: incoming.avgHr ?? e.avgHr,
            maxHr: incoming.maxHr ?? e.maxHr,
            minHr: incoming.minHr ?? e.minHr,
            avgPaceSecPerKm: incoming.avgPaceSecPerKm ?? e.avgPaceSecPerKm,
            maxSpeedKmh: incoming.maxSpeedKmh ?? e.maxSpeedKmh,
            steps: incoming.steps ?? e.steps,
            avgCadence: incoming.avgCadence ?? e.avgCadence,
            zonesSec: workoutZonesHasSignal(incoming.zonesSec) ? incoming.zonesSec : e.zonesSec,
            elevationGainM: incoming.elevationGainM ?? e.elevationGainM,
            elevationLossM: incoming.elevationLossM ?? e.elevationLossM,
            aerobicEffect: incoming.aerobicEffect ?? e.aerobicEffect,
            anaerobicEffect: incoming.anaerobicEffect ?? e.anaerobicEffect,
            recoveryTimeHours: incoming.recoveryTimeHours ?? e.recoveryTimeHours,
            avgStrideCm: incoming.avgStrideCm ?? e.avgStrideCm,
            avgGroundContactMs: incoming.avgGroundContactMs ?? e.avgGroundContactMs,
            tzOffsetMin: incoming.tzOffsetMin ?? e.tzOffsetMin,
            weatherTempC: incoming.weatherTempC ?? e.weatherTempC,
            weatherHumidityPct: incoming.weatherHumidityPct ?? e.weatherHumidityPct,
            weatherDewPointC: incoming.weatherDewPointC ?? e.weatherDewPointC,
            weatherCityId: incoming.weatherCityId ?? e.weatherCityId
        )
        return StoredWorkoutRow(workout: merged, date: date)
    }
}
