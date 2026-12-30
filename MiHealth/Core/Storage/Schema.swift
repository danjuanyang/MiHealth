import Foundation

/// 单用户独立 App 的 SQLite DDL，等价移植参考 `packages/core/src/storage/schema.ts`
/// 的 `buildMetricSchemaStatements({ multiUser: false })`（`SCHEMA_VERSION = 7`）。
///
/// 每条语句单独执行（`DatabaseMigrator` 迁移内逐条 `db.execute`）。
enum Schema {
    /// 与参考 `SCHEMA_VERSION` 对齐；同时写入 `kv_store.schema_version`。
    static let SCHEMA_VERSION = 7

    /// 业务表名（不含 GRDB 的 `grdb_migrations` 迁移表）。
    static let tableNames: [String] = [
        "kv_store",
        "heart_rate_samples",
        "resting_hr_daily",
        "sleep_sessions",
        "spo2_samples",
        "stress_samples",
        "steps_hourly",
        "calories_hourly",
        "workouts",
    ]

    /// 指标表名（`clearHealthMetrics` / `pruneOldData` 覆盖的 8 张表，不含 `kv_store`）。
    static let metricTableNames: [String] = [
        "heart_rate_samples",
        "resting_hr_daily",
        "sleep_sessions",
        "spo2_samples",
        "stress_samples",
        "steps_hourly",
        "calories_hourly",
        "workouts",
    ]

    static let indexNames: [String] = [
        "idx_hr_date_ts",
        "idx_sleep_date_ts",
        "idx_spo2_date_ts",
        "idx_stress_date_ts",
        "idx_steps_date_ts_val",
        "idx_calories_date_val",
        "idx_workouts_date_ts",
    ]

    static let statements: [String] = [
        """
        CREATE TABLE IF NOT EXISTS kv_store (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL,
            updated_at INTEGER NOT NULL
        )
        """,
        """
        CREATE TABLE IF NOT EXISTS heart_rate_samples (
            ts INTEGER NOT NULL,
            date TEXT NOT NULL,
            bpm INTEGER NOT NULL,
            source TEXT NOT NULL DEFAULT 'heart_rate',
            PRIMARY KEY (ts)
        )
        """,
        "CREATE INDEX IF NOT EXISTS idx_hr_date_ts ON heart_rate_samples(date, ts)",
        """
        CREATE TABLE IF NOT EXISTS resting_hr_daily (
            date TEXT NOT NULL,
            ts INTEGER NOT NULL,
            bpm INTEGER NOT NULL,
            PRIMARY KEY (date)
        )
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
        )
        """,
        "CREATE INDEX IF NOT EXISTS idx_sleep_date_ts ON sleep_sessions(date, start_ts)",
        """
        CREATE TABLE IF NOT EXISTS spo2_samples (
            ts INTEGER NOT NULL,
            date TEXT NOT NULL,
            value INTEGER NOT NULL,
            PRIMARY KEY (ts)
        )
        """,
        "CREATE INDEX IF NOT EXISTS idx_spo2_date_ts ON spo2_samples(date, ts)",
        """
        CREATE TABLE IF NOT EXISTS stress_samples (
            ts INTEGER NOT NULL,
            date TEXT NOT NULL,
            value INTEGER NOT NULL,
            source TEXT NOT NULL DEFAULT 'stress',
            PRIMARY KEY (ts)
        )
        """,
        "CREATE INDEX IF NOT EXISTS idx_stress_date_ts ON stress_samples(date, ts)",
        """
        CREATE TABLE IF NOT EXISTS steps_hourly (
            ts INTEGER NOT NULL,
            date TEXT NOT NULL,
            steps INTEGER NOT NULL,
            PRIMARY KEY (ts)
        )
        """,
        "CREATE INDEX IF NOT EXISTS idx_steps_date_ts_val ON steps_hourly(date, ts, steps)",
        """
        CREATE TABLE IF NOT EXISTS calories_hourly (
            ts INTEGER NOT NULL,
            date TEXT NOT NULL,
            calories INTEGER NOT NULL,
            PRIMARY KEY (ts)
        )
        """,
        "CREATE INDEX IF NOT EXISTS idx_calories_date_val ON calories_hourly(date, calories)",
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
        )
        """,
        "CREATE INDEX IF NOT EXISTS idx_workouts_date_ts ON workouts(date, start_ts)",
    ]
}
