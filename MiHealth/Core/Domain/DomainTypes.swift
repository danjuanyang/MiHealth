import Foundation

/// 纯生理领域值类型，与参考实现 `packages/core/src/domain/types.ts` 一一对应。
/// TS 的可选字段（`?: T | null`）统一映射为 Swift `T?`：缺失与 `null` 均解码为 `nil`，
/// 编码时按需省略（见任务 6 的 Codable 解码约定）。

struct HeartRateSample: Codable, Equatable {
    var timestamp: Int
    var bpm: Int
    var source: String?
    var tzOffsetMin: Int?
}

struct RestingHrSample: Codable, Equatable {
    var timestamp: Int
    var date: String
    var bpm: Int
    var tzOffsetMin: Int?
}

struct SleepStage: Codable, Equatable {
    var startTime: Int
    var endTime: Int
    /// 2 = light, 3 = deep, 4 = REM, 5 = awake
    var stage: Int
}

struct SleepSession: Codable, Equatable {
    var startTime: Int
    var endTime: Int
    var inBedStart: Int
    var inBedEnd: Int
    /// 手环上报的入睡时间（`bed_timestamp`）；缺失或 null 时为 nil。
    var inBedStartTs: Int?
    /// 手环上报的离床时间（`out_bed_timestamp`）；缺失或 null 时为 nil。
    var inBedEndTs: Int?
    var durationMin: Int
    var deepMin: Int
    var lightMin: Int
    var remMin: Int
    var awakeMin: Int
    var efficiency: Int
    var stages: [SleepStage]
    var avgHrvMs: Double?
    var minHrvMs: Double?
    var maxHrvMs: Double?
    var hrvAnalysisTimeSec: Int?
    var avgHr: Int?
    /// 夜间平均呼吸率（次/分）。
    var breathRate: Double?
    /// 夜间呼吸质量评分（1–100）。
    var breathQuality: Int?
    /// 原始 `timezone`/`tz` 字段（15 分钟刻度）；参考为 `number | null`，保留 Double 以承接非整数输入。
    var tzIn15Min: Double?
    var tzOffsetMin: Int?
}

struct SpO2Sample: Codable, Equatable {
    var timestamp: Int
    var value: Int
    var tzOffsetMin: Int?
}

struct StressSample: Codable, Equatable {
    var timestamp: Int
    /// 日间压力评分（1–100）。
    var value: Int
    var source: String?
    var tzOffsetMin: Int?
}

struct StepsRecord: Codable, Equatable {
    var timestamp: Int
    var steps: Int
    var tzOffsetMin: Int?
}

struct CaloriesRecord: Codable, Equatable {
    var timestamp: Int
    var calories: Int
    var tzOffsetMin: Int?
}

struct WorkoutHrZonesSec: Codable, Equatable {
    var warmup: Int
    var fatBurn: Int
    var aerobic: Int
    var anaerobic: Int
    var extreme: Int
}

struct WorkoutRecord: Codable, Equatable {
    var startTime: Int
    var endTime: Int
    var sportKey: String
    var category: String
    var sportType: Int?
    var durationSec: Int
    var distanceM: Double?
    var calories: Double?
    var avgHr: Int?
    var maxHr: Int?
    var minHr: Int?
    var avgPaceSecPerKm: Double?
    var maxSpeedKmh: Double?
    var steps: Int?
    var avgCadence: Int?
    var zonesSec: WorkoutHrZonesSec
    var elevationGainM: Double?
    var elevationLossM: Double?
    var aerobicEffect: Double?
    var anaerobicEffect: Double?
    var recoveryTimeHours: Int?
    /// 平均步幅（厘米）；参考 `parseStrideCm` 已 Math.round 为整数，故为 `Int?`。
    var avgStrideCm: Int?
    /// 平均触地时间（毫秒）；参考已 Math.round，故为 `Int?`。
    var avgGroundContactMs: Int?
    var tzOffsetMin: Int?
    var weatherTempC: Double?
    var weatherHumidityPct: Int?
    var weatherDewPointC: Double?
    var weatherCityId: String?
}

struct TimeInterval: Codable, Equatable {
    var start: Int
    var end: Int
}
