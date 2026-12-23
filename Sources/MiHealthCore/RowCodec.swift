import Foundation

/// 与原项目 `packages/core/src/storage/sqlCodec.ts` 逐字段对应的行编解码器。
public enum RowCodec {
    // MARK: - JSON 辅助

    public static func encodeJSON<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let data = try! encoder.encode(value)
        return String(decoding: data, as: UTF8.self)
    }

    public static func decodeJSON<T: Decodable>(_ text: String, as type: T.Type) -> T? {
        try? JSONDecoder().decode(type, from: Data(text.utf8))
    }

    /// 与 JS `JSON.stringify(stages)` 输出逐字节一致（键顺序固定）。
    public static func encodeSleepStagesJson(_ stages: [SleepStage]) -> String {
        let items = stages.map { stage in
            "{\"startTime\":\(stage.startTime),\"endTime\":\(stage.endTime),\"stage\":\(stage.stage)}"
        }
        return "[" + items.joined(separator: ",") + "]"
    }

    /// 与 JS `JSON.stringify(zonesSec)` 输出逐字节一致；SQL 的 `emptyWorkoutZonesJson` 比较依赖此顺序。
    public static func encodeWorkoutZonesJson(_ zones: WorkoutHrZonesSec) -> String {
        "{\"warmup\":\(zones.warmup),\"fatBurn\":\(zones.fatBurn),\"aerobic\":\(zones.aerobic),\"anaerobic\":\(zones.anaerobic),\"extreme\":\(zones.extreme)}"
    }

    // MARK: - 编码参数（顺序必须与 StorageSchema.upserts 列顺序一致）

    public static func encodeHeartRateParams(_ s: HeartRateSample, timeZone: String) -> [SQLiteValue] {
        [
            .int(s.timestamp),
            .text(TimeSupport.formatDateWithTzOffset(epochSec: s.timestamp, tzOffsetMin: s.tzOffsetMin, fallbackTimeZone: timeZone)),
            .int(s.bpm),
            .text(s.source ?? "heart_rate"),
        ]
    }

    public static func encodeRestingHrParams(_ s: RestingHrSample) -> [SQLiteValue] {
        [.text(s.date), .int(s.timestamp), .int(s.bpm)]
    }

    public static func encodeSleepParams(_ s: SleepSession, timeZone: String) -> [SQLiteValue] {
        [
            .int(s.startTime),
            .int(s.endTime),
            .text(TimeSupport.formatDateWithTzOffset(epochSec: s.endTime, tzOffsetMin: s.tzOffsetMin, fallbackTimeZone: timeZone)),
            .int(s.durationMin),
            .int(s.deepMin),
            .int(s.lightMin),
            .int(s.remMin),
            .int(s.awakeMin),
            .int(s.efficiency),
            .text(encodeSleepStagesJson(s.stages)),
            optionalDouble(s.avgHrvMs),
            optionalDouble(s.minHrvMs),
            optionalDouble(s.maxHrvMs),
            optionalInt(s.hrvAnalysisTimeSec),
            optionalInt(s.avgHr),
            optionalInt(s.inBedStartTs),
            optionalInt(s.inBedEndTs),
            optionalDouble(s.breathRate),
            optionalInt(s.breathQuality),
            optionalInt(s.tzOffsetMin),
        ]
    }

    public static func encodeSpO2Params(_ s: SpO2Sample, timeZone: String) -> [SQLiteValue] {
        [
            .int(s.timestamp),
            .text(TimeSupport.formatDateWithTzOffset(epochSec: s.timestamp, tzOffsetMin: s.tzOffsetMin, fallbackTimeZone: timeZone)),
            .int(s.value),
        ]
    }

    public static func encodeStressParams(_ s: StressSample, timeZone: String) -> [SQLiteValue] {
        [
            .int(s.timestamp),
            .text(TimeSupport.formatDateWithTzOffset(epochSec: s.timestamp, tzOffsetMin: s.tzOffsetMin, fallbackTimeZone: timeZone)),
            .int(s.value),
            .text(s.source ?? "stress"),
        ]
    }

    public static func encodeStepsParams(_ r: StepsRecord, timeZone: String) -> [SQLiteValue] {
        [
            .int(r.timestamp),
            .text(TimeSupport.formatDateWithTzOffset(epochSec: r.timestamp, tzOffsetMin: r.tzOffsetMin, fallbackTimeZone: timeZone)),
            .int(r.steps),
        ]
    }

    public static func encodeCaloriesParams(_ r: CaloriesRecord, timeZone: String) -> [SQLiteValue] {
        [
            .int(r.timestamp),
            .text(TimeSupport.formatDateWithTzOffset(epochSec: r.timestamp, tzOffsetMin: r.tzOffsetMin, fallbackTimeZone: timeZone)),
            .int(r.calories),
        ]
    }

    public static func encodeWorkoutParams(_ w: WorkoutRecord, timeZone: String) -> [SQLiteValue] {
        [
            .int(w.startTime),
            .int(w.endTime),
            .text(TimeSupport.formatDateWithTzOffset(epochSec: w.startTime, tzOffsetMin: w.tzOffsetMin, fallbackTimeZone: timeZone)),
            .text(w.sportKey),
            .text(w.category),
            optionalInt(w.sportType),
            .int(w.durationSec),
            optionalDouble(w.distanceM),
            optionalDouble(w.calories),
            optionalInt(w.avgHr),
            optionalInt(w.maxHr),
            optionalInt(w.minHr),
            optionalDouble(w.avgPaceSecPerKm),
            optionalDouble(w.maxSpeedKmh),
            optionalInt(w.steps),
            optionalInt(w.avgCadence),
            .text(encodeWorkoutZonesJson(w.zonesSec)),
            optionalDouble(w.elevationGainM),
            optionalDouble(w.elevationLossM),
            optionalDouble(w.aerobicEffect),
            optionalDouble(w.anaerobicEffect),
            optionalInt(w.recoveryTimeHours),
            optionalInt(w.avgStrideCm),
            optionalInt(w.avgGroundContactMs),
            optionalInt(w.tzOffsetMin),
            optionalDouble(w.weatherTempC),
            optionalInt(w.weatherHumidityPct),
            optionalDouble(w.weatherDewPointC),
            optionalText(w.weatherCityId),
        ]
    }

    public static func encodeBodyCompositionParams(_ s: BodyCompositionSample) -> [SQLiteValue] {
        [
            .int(s.ts),
            .text(s.date),
            .double(s.weightKg),
            optionalDouble(s.bodyFatPct),
            optionalDouble(s.impedanceOhm),
            optionalDouble(s.leanBodyMassKg),
            optionalDouble(s.bmi),
            optionalDouble(s.bodyWaterPct),
            optionalDouble(s.muscleMassKg),
            optionalDouble(s.boneMassKg),
            optionalDouble(s.bmrKcal),
            optionalInt(s.visceralFatLevel),
            .text(s.source.rawValue),
            optionalText(s.adapterId),
            optionalText(s.note),
        ]
    }

    // MARK: - 行解码（对应 mapSleepRow / mapWorkoutRow）

    public static func mapSleepRow(_ r: SQLiteDatabase.Row) -> StoredSleepRow {
        let stagesText = r.text("stages_json") ?? "[]"
        let stages = decodeJSON(stagesText, as: [SleepStage].self) ?? []
        return StoredSleepRow(
            startTime: r.int("start_ts") ?? 0,
            endTime: r.int("end_ts") ?? 0,
            date: r.text("date") ?? "",
            durationMin: r.int("duration_min") ?? 0,
            deepMin: r.int("deep_min") ?? 0,
            lightMin: r.int("light_min") ?? 0,
            remMin: r.int("rem_min") ?? 0,
            awakeMin: r.int("awake_min") ?? 0,
            efficiency: r.int("efficiency") ?? 0,
            stages: stages,
            avgHrvMs: r.double("avg_hrv"),
            minHrvMs: r.double("min_hrv"),
            maxHrvMs: r.double("max_hrv"),
            hrvAnalysisTimeSec: r.int("hrv_ts"),
            avgHr: r.int("avg_hr"),
            inBedStartTs: r.int("in_bed_start_ts"),
            inBedEndTs: r.int("in_bed_end_ts"),
            breathRate: r.double("breath_rate"),
            breathQuality: r.int("breath_quality"),
            tzOffsetMin: r.int("tz_offset_min")
        )
    }

    public static func mapWorkoutRow(_ r: SQLiteDatabase.Row) -> StoredWorkoutRow {
        var zones = WorkoutHrZonesSec.empty
        if let text = r.text("zones_json"),
           let parsed = decodeJSON(text, as: WorkoutHrZonesSec.self) {
            zones = parsed
        }
        let record = WorkoutRecord(
            startTime: r.int("start_ts") ?? 0,
            endTime: r.int("end_ts") ?? 0,
            sportKey: r.text("sport_key") ?? "",
            category: r.text("category") ?? "",
            sportType: r.int("sport_type"),
            durationSec: r.int("duration_sec") ?? 0,
            distanceM: r.double("distance_m"),
            calories: r.double("calories"),
            avgHr: r.int("avg_hr"),
            maxHr: r.int("max_hr"),
            minHr: r.int("min_hr"),
            avgPaceSecPerKm: r.double("avg_pace"),
            maxSpeedKmh: r.double("max_speed"),
            steps: r.int("steps"),
            avgCadence: r.int("avg_cadence"),
            zonesSec: zones,
            elevationGainM: r.double("elevation_gain_m"),
            elevationLossM: r.double("elevation_loss_m"),
            aerobicEffect: r.double("aerobic_effect"),
            anaerobicEffect: r.double("anaerobic_effect"),
            recoveryTimeHours: r.int("recovery_time_hours"),
            avgStrideCm: r.int("avg_stride_cm"),
            avgGroundContactMs: r.int("avg_ground_contact_ms"),
            tzOffsetMin: r.int("tz_offset_min"),
            weatherTempC: r.double("weather_temp_c"),
            weatherHumidityPct: r.int("weather_humidity_pct"),
            weatherDewPointC: r.double("weather_dew_point_c"),
            weatherCityId: r.text("weather_city_id")
        )
        return StoredWorkoutRow(record: record, date: r.text("date") ?? "")
    }

    public static func mapBodyCompositionRow(_ r: SQLiteDatabase.Row) -> BodyCompositionSample? {
        guard let sourceRaw = r.text("source"),
              let source = BodyCompositionSource(rawValue: sourceRaw) else { return nil }
        return BodyCompositionSample(
            ts: r.int("ts") ?? 0,
            date: r.text("date") ?? "",
            weightKg: r.double("weight_kg") ?? 0,
            bodyFatPct: r.double("body_fat_pct"),
            impedanceOhm: r.double("impedance_ohm"),
            leanBodyMassKg: r.double("lean_body_mass_kg"),
            bmi: r.double("bmi"),
            bodyWaterPct: r.double("body_water_pct"),
            muscleMassKg: r.double("muscle_mass_kg"),
            boneMassKg: r.double("bone_mass_kg"),
            bmrKcal: r.double("bmr_kcal"),
            visceralFatLevel: r.int("visceral_fat_level"),
            source: source,
            adapterId: r.text("adapter_id"),
            note: r.text("note")
        )
    }

    private static func optionalInt(_ value: Int?) -> SQLiteValue {
        value.map { .int($0) } ?? .null
    }

    private static func optionalDouble(_ value: Double?) -> SQLiteValue {
        value.map { .double($0) } ?? .null
    }

    private static func optionalText(_ value: String?) -> SQLiteValue {
        value.map { .text($0) } ?? .null
    }
}

// MARK: - 容错 JSON 编解码（对应 sqlCodec.ts 中 try/catch 回退默认零值）

extension WorkoutHrZonesSec {
    private enum FallbackCodingKeys: String, CodingKey {
        case warmup, fatBurn, aerobic, anaerobic, extreme
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FallbackCodingKeys.self)
        warmup = try c.decodeIfPresent(Int.self, forKey: .warmup) ?? 0
        fatBurn = try c.decodeIfPresent(Int.self, forKey: .fatBurn) ?? 0
        aerobic = try c.decodeIfPresent(Int.self, forKey: .aerobic) ?? 0
        anaerobic = try c.decodeIfPresent(Int.self, forKey: .anaerobic) ?? 0
        extreme = try c.decodeIfPresent(Int.self, forKey: .extreme) ?? 0
    }
}
