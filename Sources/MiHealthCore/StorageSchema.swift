import Foundation

/// 与原项目 `packages/core/src/storage/schema.ts`、`sqlCodec.ts` 逐字段、逐语句对应。
/// 单用户（standalone）口径；另附 MiHealth 扩展表 `body_composition`。
public enum StorageSchema {
    /// 与原项目 `SCHEMA_VERSION` 一致。
    public static let schemaVersion = 7

    public static let sleepColumnAdditions: [(column: String, sqlType: String)] = [
        ("in_bed_start_ts", "INTEGER"),
        ("in_bed_end_ts", "INTEGER"),
        ("breath_rate", "REAL"),
        ("breath_quality", "INTEGER"),
        ("tz_offset_min", "INTEGER"),
    ]

    public static let workoutColumnAdditions: [(column: String, sqlType: String)] = [
        ("elevation_gain_m", "REAL"),
        ("elevation_loss_m", "REAL"),
        ("aerobic_effect", "REAL"),
        ("anaerobic_effect", "REAL"),
        ("recovery_time_hours", "INTEGER"),
        ("avg_stride_cm", "INTEGER"),
        ("avg_ground_contact_ms", "INTEGER"),
        ("tz_offset_min", "INTEGER"),
        ("weather_temp_c", "REAL"),
        ("weather_humidity_pct", "INTEGER"),
        ("weather_dew_point_c", "REAL"),
        ("weather_city_id", "TEXT"),
    ]

    public static let createStatements: [String] = [
        """
        CREATE TABLE IF NOT EXISTS kv_store (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL,
            updated_at INTEGER NOT NULL
        );
        """,
        """
        CREATE TABLE IF NOT EXISTS heart_rate_samples (
            ts INTEGER NOT NULL,
            date TEXT NOT NULL,
            bpm INTEGER NOT NULL,
            source TEXT NOT NULL DEFAULT 'heart_rate',
            PRIMARY KEY (ts)
        );
        """,
        "CREATE INDEX IF NOT EXISTS idx_hr_date_ts ON heart_rate_samples(date, ts);",
        """
        CREATE TABLE IF NOT EXISTS resting_hr_daily (
            date TEXT NOT NULL,
            ts INTEGER NOT NULL,
            bpm INTEGER NOT NULL,
            PRIMARY KEY (date)
        );
        """,
        """
        CREATE TABLE IF NOT EXISTS sleep_sessions (
            start_ts INTEGER NOT NULL,
            end_ts INTEGER NOT NULL,
            date TEXT NOT NULL,
            duration_min INTEGER NOT NULL,
            deep_min INTEGER NOT NULL,
            light_min INTEGER NOT NULL,
            rem_min INTEGER NOT NULL,
            awake_min INTEGER NOT NULL,
            efficiency INTEGER NOT NULL,
            stages_json TEXT NOT NULL,
            avg_hrv REAL,
            min_hrv REAL,
            max_hrv REAL,
            hrv_ts INTEGER,
            avg_hr INTEGER,
            in_bed_start_ts INTEGER,
            in_bed_end_ts INTEGER,
            breath_rate REAL,
            breath_quality INTEGER,
            tz_offset_min INTEGER,
            PRIMARY KEY (start_ts)
        );
        """,
        "CREATE INDEX IF NOT EXISTS idx_sleep_date_ts ON sleep_sessions(date, start_ts);",
        """
        CREATE TABLE IF NOT EXISTS spo2_samples (
            ts INTEGER NOT NULL,
            date TEXT NOT NULL,
            value INTEGER NOT NULL,
            PRIMARY KEY (ts)
        );
        """,
        "CREATE INDEX IF NOT EXISTS idx_spo2_date_ts ON spo2_samples(date, ts);",
        """
        CREATE TABLE IF NOT EXISTS stress_samples (
            ts INTEGER NOT NULL,
            date TEXT NOT NULL,
            value INTEGER NOT NULL,
            source TEXT NOT NULL DEFAULT 'stress',
            PRIMARY KEY (ts)
        );
        """,
        "CREATE INDEX IF NOT EXISTS idx_stress_date_ts ON stress_samples(date, ts);",
        """
        CREATE TABLE IF NOT EXISTS steps_hourly (
            ts INTEGER NOT NULL,
            date TEXT NOT NULL,
            steps INTEGER NOT NULL,
            PRIMARY KEY (ts)
        );
        """,
        "CREATE INDEX IF NOT EXISTS idx_steps_date_ts_val ON steps_hourly(date, ts, steps);",
        """
        CREATE TABLE IF NOT EXISTS calories_hourly (
            ts INTEGER NOT NULL,
            date TEXT NOT NULL,
            calories INTEGER NOT NULL,
            PRIMARY KEY (ts)
        );
        """,
        "CREATE INDEX IF NOT EXISTS idx_calories_date_val ON calories_hourly(date, calories);",
        """
        CREATE TABLE IF NOT EXISTS workouts (
            start_ts INTEGER NOT NULL,
            end_ts INTEGER NOT NULL,
            date TEXT NOT NULL,
            sport_key TEXT NOT NULL,
            category TEXT NOT NULL,
            sport_type INTEGER,
            duration_sec INTEGER NOT NULL,
            distance_m REAL,
            calories REAL,
            avg_hr INTEGER,
            max_hr INTEGER,
            min_hr INTEGER,
            avg_pace REAL,
            max_speed REAL,
            steps INTEGER,
            avg_cadence INTEGER,
            zones_json TEXT NOT NULL,
            elevation_gain_m REAL,
            elevation_loss_m REAL,
            aerobic_effect REAL,
            anaerobic_effect REAL,
            recovery_time_hours INTEGER,
            avg_stride_cm INTEGER,
            avg_ground_contact_ms INTEGER,
            tz_offset_min INTEGER,
            weather_temp_c REAL,
            weather_humidity_pct INTEGER,
            weather_dew_point_c REAL,
            weather_city_id TEXT,
            PRIMARY KEY (start_ts, sport_key)
        );
        """,
        "CREATE INDEX IF NOT EXISTS idx_workouts_date_ts ON workouts(date, start_ts);",
        // MiHealth 扩展：身体成分（W-01 至 W-04），独立数据域，不参与既有指标计算。
        """
        CREATE TABLE IF NOT EXISTS body_composition (
            ts INTEGER NOT NULL,
            date TEXT NOT NULL,
            weight_kg REAL NOT NULL,
            body_fat_pct REAL,
            impedance_ohm REAL,
            lean_body_mass_kg REAL,
            bmi REAL,
            body_water_pct REAL,
            muscle_mass_kg REAL,
            bone_mass_kg REAL,
            bmr_kcal REAL,
            visceral_fat_level INTEGER,
            source TEXT NOT NULL,
            adapter_id TEXT,
            note TEXT,
            PRIMARY KEY (ts, source)
        );
        """,
        "CREATE INDEX IF NOT EXISTS idx_body_comp_date_ts ON body_composition(date, ts);",
    ]

    public static let legacyDropIndexStatements: [String] = [
        "DROP INDEX IF EXISTS idx_hr_date;",
        "DROP INDEX IF EXISTS idx_sleep_date;",
        "DROP INDEX IF EXISTS idx_spo2_date;",
        "DROP INDEX IF EXISTS idx_workouts_date;",
        "DROP INDEX IF EXISTS idx_steps_date;",
        "DROP INDEX IF EXISTS idx_steps_date_val;",
        "DROP INDEX IF EXISTS idx_calories_date;",
    ]

    /// 与原项目 `SLEEP_UPDATE_CORE_EXPR` 完全一致。
    private static let sleepUpdateCoreExpr = """
    (
      excluded.duration_min > 0
      AND ((excluded.deep_min + excluded.light_min + excluded.rem_min) > 0 OR (sleep_sessions.deep_min + sleep_sessions.light_min + sleep_sessions.rem_min) = 0)
      AND (sleep_sessions.duration_min <= 0 OR excluded.duration_min >= sleep_sessions.duration_min * 0.85)
    )
    """

    public static let emptyWorkoutZonesJson = "{\"warmup\":0,\"fatBurn\":0,\"aerobic\":0,\"anaerobic\":0,\"extreme\":0}"

    public struct UpsertSpec: Sendable {
        public let prefixSql: String
        public let suffixSql: String
        public let colsPerRow: Int
        public let singleRowSql: String
        public let rowPlaceholder: String
    }

    private static func makeUpsertSpec(
        _ table: String,
        _ cols: [String],
        conflictCols: [String],
        updateClause: String
    ) -> UpsertSpec {
        let prefix = "INSERT INTO \(table) (\(cols.joined(separator: ", "))) VALUES"
        let suffix = "ON CONFLICT(\(conflictCols.joined(separator: ", "))) DO UPDATE SET \(updateClause)"
        let placeholder = "(" + Array(repeating: "?", count: cols.count).joined(separator: ",") + ")"
        return UpsertSpec(
            prefixSql: prefix,
            suffixSql: suffix,
            colsPerRow: cols.count,
            singleRowSql: "\(prefix) \(placeholder) \(suffix)",
            rowPlaceholder: placeholder
        )
    }

    public static let upserts = Upserts()

    public struct Upserts: Sendable {
        public let heartRate = StorageSchema.makeUpsertSpec(
            "heart_rate_samples",
            ["ts", "date", "bpm", "source"],
            conflictCols: ["ts"],
            updateClause: "date = excluded.date, bpm = excluded.bpm, source = excluded.source"
        )

        public let restingHr = StorageSchema.makeUpsertSpec(
            "resting_hr_daily",
            ["date", "ts", "bpm"],
            conflictCols: ["date"],
            updateClause: "ts = excluded.ts, bpm = excluded.bpm"
        )

        public let sleep = StorageSchema.makeUpsertSpec(
            "sleep_sessions",
            [
                "start_ts", "end_ts", "date", "duration_min", "deep_min", "light_min",
                "rem_min", "awake_min", "efficiency", "stages_json", "avg_hrv", "min_hrv",
                "max_hrv", "hrv_ts", "avg_hr", "in_bed_start_ts", "in_bed_end_ts",
                "breath_rate", "breath_quality", "tz_offset_min",
            ],
            conflictCols: ["start_ts"],
            updateClause: """
            end_ts = CASE WHEN \(StorageSchema.sleepUpdateCoreExpr) THEN excluded.end_ts ELSE sleep_sessions.end_ts END,
            date = CASE WHEN \(StorageSchema.sleepUpdateCoreExpr) AND (excluded.tz_offset_min IS NOT NULL OR sleep_sessions.tz_offset_min IS NULL) THEN excluded.date ELSE sleep_sessions.date END,
            duration_min = CASE WHEN \(StorageSchema.sleepUpdateCoreExpr) THEN excluded.duration_min ELSE sleep_sessions.duration_min END,
            deep_min = CASE WHEN (excluded.deep_min + excluded.light_min + excluded.rem_min) > 0 AND \(StorageSchema.sleepUpdateCoreExpr) THEN excluded.deep_min ELSE sleep_sessions.deep_min END,
            light_min = CASE WHEN (excluded.deep_min + excluded.light_min + excluded.rem_min) > 0 AND \(StorageSchema.sleepUpdateCoreExpr) THEN excluded.light_min ELSE sleep_sessions.light_min END,
            rem_min = CASE WHEN (excluded.deep_min + excluded.light_min + excluded.rem_min) > 0 AND \(StorageSchema.sleepUpdateCoreExpr) THEN excluded.rem_min ELSE sleep_sessions.rem_min END,
            awake_min = CASE WHEN (excluded.deep_min + excluded.light_min + excluded.rem_min) > 0 AND \(StorageSchema.sleepUpdateCoreExpr) THEN excluded.awake_min ELSE sleep_sessions.awake_min END,
            efficiency = CASE WHEN excluded.efficiency > 0 AND (\(StorageSchema.sleepUpdateCoreExpr) OR sleep_sessions.efficiency <= 0) THEN excluded.efficiency ELSE sleep_sessions.efficiency END,
            stages_json = CASE WHEN length(excluded.stages_json) > 2 AND \(StorageSchema.sleepUpdateCoreExpr) THEN excluded.stages_json ELSE sleep_sessions.stages_json END,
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
        )

        public let spo2 = StorageSchema.makeUpsertSpec(
            "spo2_samples",
            ["ts", "date", "value"],
            conflictCols: ["ts"],
            updateClause: "date = excluded.date, value = excluded.value"
        )

        public let stress = StorageSchema.makeUpsertSpec(
            "stress_samples",
            ["ts", "date", "value", "source"],
            conflictCols: ["ts"],
            updateClause: "date = excluded.date, value = excluded.value, source = excluded.source"
        )

        public let steps = StorageSchema.makeUpsertSpec(
            "steps_hourly",
            ["ts", "date", "steps"],
            conflictCols: ["ts"],
            updateClause: "date = excluded.date, steps = CASE WHEN excluded.steps > 0 THEN excluded.steps ELSE steps_hourly.steps END"
        )

        public let calories = StorageSchema.makeUpsertSpec(
            "calories_hourly",
            ["ts", "date", "calories"],
            conflictCols: ["ts"],
            updateClause: "date = excluded.date, calories = CASE WHEN excluded.calories > 0 THEN excluded.calories ELSE calories_hourly.calories END"
        )

        public let workouts = StorageSchema.makeUpsertSpec(
            "workouts",
            [
                "start_ts", "end_ts", "date", "sport_key", "category", "sport_type",
                "duration_sec", "distance_m", "calories", "avg_hr", "max_hr", "min_hr",
                "avg_pace", "max_speed", "steps", "avg_cadence", "zones_json",
                "elevation_gain_m", "elevation_loss_m", "aerobic_effect", "anaerobic_effect",
                "recovery_time_hours", "avg_stride_cm", "avg_ground_contact_ms",
                "tz_offset_min", "weather_temp_c", "weather_humidity_pct",
                "weather_dew_point_c", "weather_city_id",
            ],
            conflictCols: ["start_ts", "sport_key"],
            updateClause: """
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
            zones_json = CASE WHEN excluded.zones_json != '\(StorageSchema.emptyWorkoutZonesJson)' AND length(excluded.zones_json) > 2 THEN excluded.zones_json ELSE workouts.zones_json END,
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
        )

        public let bodyComposition = StorageSchema.makeUpsertSpec(
            "body_composition",
            [
                "ts", "date", "weight_kg", "body_fat_pct", "impedance_ohm",
                "lean_body_mass_kg", "bmi", "body_water_pct", "muscle_mass_kg",
                "bone_mass_kg", "bmr_kcal", "visceral_fat_level", "source",
                "adapter_id", "note",
            ],
            conflictCols: ["ts", "source"],
            updateClause: """
            date = excluded.date, weight_kg = excluded.weight_kg,
            body_fat_pct = excluded.body_fat_pct, impedance_ohm = excluded.impedance_ohm,
            lean_body_mass_kg = excluded.lean_body_mass_kg, bmi = excluded.bmi,
            body_water_pct = excluded.body_water_pct, muscle_mass_kg = excluded.muscle_mass_kg,
            bone_mass_kg = excluded.bone_mass_kg, bmr_kcal = excluded.bmr_kcal,
            visceral_fat_level = excluded.visceral_fat_level,
            adapter_id = excluded.adapter_id, note = excluded.note
            """
        )
    }
}
