import Foundation

/// 与原项目 `packages/core/src/domain/types.ts` 逐字段对应的生理数据领域模型。
/// 所有时间戳为 Unix 秒；`tzOffsetMin` 为记录上报时的 UTC 偏移（如 +480 表示 UTC+8）。

public struct HeartRateSample: Codable, Sendable, Equatable {
    public var timestamp: Int
    public var bpm: Int
    public var source: String?
    public var tzOffsetMin: Int?

    public init(timestamp: Int, bpm: Int, source: String? = nil, tzOffsetMin: Int? = nil) {
        self.timestamp = timestamp
        self.bpm = bpm
        self.source = source
        self.tzOffsetMin = tzOffsetMin
    }
}

public struct RestingHrSample: Codable, Sendable, Equatable {
    public var timestamp: Int
    public var date: String
    public var bpm: Int
    public var tzOffsetMin: Int?

    public init(timestamp: Int, date: String, bpm: Int, tzOffsetMin: Int? = nil) {
        self.timestamp = timestamp
        self.date = date
        self.bpm = bpm
        self.tzOffsetMin = tzOffsetMin
    }
}

public struct SleepStage: Codable, Sendable, Equatable {
    /// 2 = light, 3 = deep, 4 = REM, 5 = awake
    public var startTime: Int
    public var endTime: Int
    public var stage: Int

    public init(startTime: Int, endTime: Int, stage: Int) {
        self.startTime = startTime
        self.endTime = endTime
        self.stage = stage
    }
}

public struct SleepSession: Codable, Sendable, Equatable {
    public var startTime: Int
    public var endTime: Int
    public var inBedStart: Int
    public var inBedEnd: Int
    /// 手环上报的明确入睡时间戳（`bed_timestamp`），缺失时为 nil。
    public var inBedStartTs: Int?
    /// 手环上报的明确起床时间戳（`out_bed_timestamp`），缺失时为 nil。
    public var inBedEndTs: Int?
    public var durationMin: Int
    public var deepMin: Int
    public var lightMin: Int
    public var remMin: Int
    public var awakeMin: Int
    public var efficiency: Int
    public var stages: [SleepStage]
    public var avgHrvMs: Double?
    public var minHrvMs: Double?
    public var maxHrvMs: Double?
    public var hrvAnalysisTimeSec: Int?
    public var avgHr: Int?
    public var breathRate: Double?
    public var breathQuality: Int?
    public var tzIn15Min: Int?
    public var tzOffsetMin: Int?

    public init(
        startTime: Int,
        endTime: Int,
        inBedStart: Int,
        inBedEnd: Int,
        inBedStartTs: Int? = nil,
        inBedEndTs: Int? = nil,
        durationMin: Int,
        deepMin: Int,
        lightMin: Int,
        remMin: Int,
        awakeMin: Int,
        efficiency: Int,
        stages: [SleepStage],
        avgHrvMs: Double? = nil,
        minHrvMs: Double? = nil,
        maxHrvMs: Double? = nil,
        hrvAnalysisTimeSec: Int? = nil,
        avgHr: Int? = nil,
        breathRate: Double? = nil,
        breathQuality: Int? = nil,
        tzIn15Min: Int? = nil,
        tzOffsetMin: Int? = nil
    ) {
        self.startTime = startTime
        self.endTime = endTime
        self.inBedStart = inBedStart
        self.inBedEnd = inBedEnd
        self.inBedStartTs = inBedStartTs
        self.inBedEndTs = inBedEndTs
        self.durationMin = durationMin
        self.deepMin = deepMin
        self.lightMin = lightMin
        self.remMin = remMin
        self.awakeMin = awakeMin
        self.efficiency = efficiency
        self.stages = stages
        self.avgHrvMs = avgHrvMs
        self.minHrvMs = minHrvMs
        self.maxHrvMs = maxHrvMs
        self.hrvAnalysisTimeSec = hrvAnalysisTimeSec
        self.avgHr = avgHr
        self.breathRate = breathRate
        self.breathQuality = breathQuality
        self.tzIn15Min = tzIn15Min
        self.tzOffsetMin = tzOffsetMin
    }
}

/// 对应原项目 `StoredSleepRow`：去掉 `inBedStart` / `inBedEnd` / `tzIn15Min`，补 `date`。
public struct StoredSleepRow: Codable, Sendable, Equatable {
    public var startTime: Int
    public var endTime: Int
    public var date: String
    public var durationMin: Int
    public var deepMin: Int
    public var lightMin: Int
    public var remMin: Int
    public var awakeMin: Int
    public var efficiency: Int
    public var stages: [SleepStage]
    public var avgHrvMs: Double?
    public var minHrvMs: Double?
    public var maxHrvMs: Double?
    public var hrvAnalysisTimeSec: Int?
    public var avgHr: Int?
    public var inBedStartTs: Int?
    public var inBedEndTs: Int?
    public var breathRate: Double?
    public var breathQuality: Int?
    public var tzOffsetMin: Int?

    public init(
        startTime: Int,
        endTime: Int,
        date: String,
        durationMin: Int,
        deepMin: Int,
        lightMin: Int,
        remMin: Int,
        awakeMin: Int,
        efficiency: Int,
        stages: [SleepStage],
        avgHrvMs: Double? = nil,
        minHrvMs: Double? = nil,
        maxHrvMs: Double? = nil,
        hrvAnalysisTimeSec: Int? = nil,
        avgHr: Int? = nil,
        inBedStartTs: Int? = nil,
        inBedEndTs: Int? = nil,
        breathRate: Double? = nil,
        breathQuality: Int? = nil,
        tzOffsetMin: Int? = nil
    ) {
        self.startTime = startTime
        self.endTime = endTime
        self.date = date
        self.durationMin = durationMin
        self.deepMin = deepMin
        self.lightMin = lightMin
        self.remMin = remMin
        self.awakeMin = awakeMin
        self.efficiency = efficiency
        self.stages = stages
        self.avgHrvMs = avgHrvMs
        self.minHrvMs = minHrvMs
        self.maxHrvMs = maxHrvMs
        self.hrvAnalysisTimeSec = hrvAnalysisTimeSec
        self.avgHr = avgHr
        self.inBedStartTs = inBedStartTs
        self.inBedEndTs = inBedEndTs
        self.breathRate = breathRate
        self.breathQuality = breathQuality
        self.tzOffsetMin = tzOffsetMin
    }
}

public struct SpO2Sample: Codable, Sendable, Equatable {
    public var timestamp: Int
    public var value: Int
    public var tzOffsetMin: Int?

    public init(timestamp: Int, value: Int, tzOffsetMin: Int? = nil) {
        self.timestamp = timestamp
        self.value = value
        self.tzOffsetMin = tzOffsetMin
    }
}

public struct StressSample: Codable, Sendable, Equatable {
    public var timestamp: Int
    /// 日间压力分值 1–100。
    public var value: Int
    public var source: String?
    public var tzOffsetMin: Int?

    public init(timestamp: Int, value: Int, source: String? = nil, tzOffsetMin: Int? = nil) {
        self.timestamp = timestamp
        self.value = value
        self.source = source
        self.tzOffsetMin = tzOffsetMin
    }
}

public struct StepsRecord: Codable, Sendable, Equatable {
    public var timestamp: Int
    public var steps: Int
    public var tzOffsetMin: Int?

    public init(timestamp: Int, steps: Int, tzOffsetMin: Int? = nil) {
        self.timestamp = timestamp
        self.steps = steps
        self.tzOffsetMin = tzOffsetMin
    }
}

public struct CaloriesRecord: Codable, Sendable, Equatable {
    public var timestamp: Int
    public var calories: Int
    public var tzOffsetMin: Int?

    public init(timestamp: Int, calories: Int, tzOffsetMin: Int? = nil) {
        self.timestamp = timestamp
        self.calories = calories
        self.tzOffsetMin = tzOffsetMin
    }
}

public struct WorkoutHrZonesSec: Codable, Sendable, Equatable {
    public var warmup: Int
    public var fatBurn: Int
    public var aerobic: Int
    public var anaerobic: Int
    public var extreme: Int

    public static let empty = WorkoutHrZonesSec(warmup: 0, fatBurn: 0, aerobic: 0, anaerobic: 0, extreme: 0)

    public init(warmup: Int, fatBurn: Int, aerobic: Int, anaerobic: Int, extreme: Int) {
        self.warmup = warmup
        self.fatBurn = fatBurn
        self.aerobic = aerobic
        self.anaerobic = anaerobic
        self.extreme = extreme
    }

    public var hasSignal: Bool {
        warmup + fatBurn + aerobic + anaerobic + extreme > 0
    }

    public static func == (lhs: WorkoutHrZonesSec, rhs: WorkoutHrZonesSec) -> Bool {
        lhs.warmup == rhs.warmup && lhs.fatBurn == rhs.fatBurn &&
        lhs.aerobic == rhs.aerobic && lhs.anaerobic == rhs.anaerobic &&
        lhs.extreme == rhs.extreme
    }
}

public struct WorkoutRecord: Codable, Sendable, Equatable {
    public var startTime: Int
    public var endTime: Int
    public var sportKey: String
    public var category: String
    public var sportType: Int?
    public var durationSec: Int
    public var distanceM: Double?
    public var calories: Double?
    public var avgHr: Int?
    public var maxHr: Int?
    public var minHr: Int?
    public var avgPaceSecPerKm: Double?
    public var maxSpeedKmh: Double?
    public var steps: Int?
    public var avgCadence: Int?
    public var zonesSec: WorkoutHrZonesSec
    public var elevationGainM: Double?
    public var elevationLossM: Double?
    public var aerobicEffect: Double?
    public var anaerobicEffect: Double?
    public var recoveryTimeHours: Int?
    public var avgStrideCm: Int?
    public var avgGroundContactMs: Int?
    public var tzOffsetMin: Int?
    public var weatherTempC: Double?
    public var weatherHumidityPct: Int?
    public var weatherDewPointC: Double?
    public var weatherCityId: String?

    public init(
        startTime: Int,
        endTime: Int,
        sportKey: String,
        category: String,
        sportType: Int? = nil,
        durationSec: Int,
        distanceM: Double? = nil,
        calories: Double? = nil,
        avgHr: Int? = nil,
        maxHr: Int? = nil,
        minHr: Int? = nil,
        avgPaceSecPerKm: Double? = nil,
        maxSpeedKmh: Double? = nil,
        steps: Int? = nil,
        avgCadence: Int? = nil,
        zonesSec: WorkoutHrZonesSec = .empty,
        elevationGainM: Double? = nil,
        elevationLossM: Double? = nil,
        aerobicEffect: Double? = nil,
        anaerobicEffect: Double? = nil,
        recoveryTimeHours: Int? = nil,
        avgStrideCm: Int? = nil,
        avgGroundContactMs: Int? = nil,
        tzOffsetMin: Int? = nil,
        weatherTempC: Double? = nil,
        weatherHumidityPct: Int? = nil,
        weatherDewPointC: Double? = nil,
        weatherCityId: String? = nil
    ) {
        self.startTime = startTime
        self.endTime = endTime
        self.sportKey = sportKey
        self.category = category
        self.sportType = sportType
        self.durationSec = durationSec
        self.distanceM = distanceM
        self.calories = calories
        self.avgHr = avgHr
        self.maxHr = maxHr
        self.minHr = minHr
        self.avgPaceSecPerKm = avgPaceSecPerKm
        self.maxSpeedKmh = maxSpeedKmh
        self.steps = steps
        self.avgCadence = avgCadence
        self.zonesSec = zonesSec
        self.elevationGainM = elevationGainM
        self.elevationLossM = elevationLossM
        self.aerobicEffect = aerobicEffect
        self.anaerobicEffect = anaerobicEffect
        self.recoveryTimeHours = recoveryTimeHours
        self.avgStrideCm = avgStrideCm
        self.avgGroundContactMs = avgGroundContactMs
        self.tzOffsetMin = tzOffsetMin
        self.weatherTempC = weatherTempC
        self.weatherHumidityPct = weatherHumidityPct
        self.weatherDewPointC = weatherDewPointC
        self.weatherCityId = weatherCityId
    }
}

/// 对应原项目 `StoredWorkoutRow`：与 `WorkoutRecord` 字段一致，另带 `date`。
public struct StoredWorkoutRow: Codable, Sendable, Equatable {
    public var record: WorkoutRecord
    public var date: String

    public init(record: WorkoutRecord, date: String) {
        self.record = record
        self.date = date
    }
}

// MARK: - MiHealth 扩展：身体成分（W-01 至 W-04）

public enum BodyCompositionSource: String, Codable, Sendable, CaseIterable {
    case manual
    case healthkit
    case ble
    case cloud
}

/// `body_composition` 表记录；主键 `(ts, source)`，`adapterId` 仅 BLE 来源填写。
public struct BodyCompositionSample: Codable, Sendable, Equatable {
    public var ts: Int
    public var date: String
    public var weightKg: Double
    public var bodyFatPct: Double?
    public var impedanceOhm: Double?
    public var leanBodyMassKg: Double?
    public var bmi: Double?
    public var bodyWaterPct: Double?
    public var muscleMassKg: Double?
    public var boneMassKg: Double?
    public var bmrKcal: Double?
    public var visceralFatLevel: Int?
    public var source: BodyCompositionSource
    public var adapterId: String?
    public var note: String?

    public init(
        ts: Int,
        date: String,
        weightKg: Double,
        bodyFatPct: Double? = nil,
        impedanceOhm: Double? = nil,
        leanBodyMassKg: Double? = nil,
        bmi: Double? = nil,
        bodyWaterPct: Double? = nil,
        muscleMassKg: Double? = nil,
        boneMassKg: Double? = nil,
        bmrKcal: Double? = nil,
        visceralFatLevel: Int? = nil,
        source: BodyCompositionSource = .manual,
        adapterId: String? = nil,
        note: String? = nil
    ) {
        self.ts = ts
        self.date = date
        self.weightKg = weightKg
        self.bodyFatPct = bodyFatPct
        self.impedanceOhm = impedanceOhm
        self.leanBodyMassKg = leanBodyMassKg
        self.bmi = bmi
        self.bodyWaterPct = bodyWaterPct
        self.muscleMassKg = muscleMassKg
        self.boneMassKg = boneMassKg
        self.bmrKcal = bmrKcal
        self.visceralFatLevel = visceralFatLevel
        self.source = source
        self.adapterId = adapterId
        self.note = note
    }
}
