import Foundation

/// 用户档案、粗粒度天气位置以及数据读取端口（`PulseDataReader`）。
/// 参考：`storage/types.ts`（UserProfileSettings / normalizeUserProfilePatch / PulseDataReader）、
/// `weather/location.ts`（roundCoarseCoord / isValidCoarseLocation）。

/// 粗粒度坐标工具（隐私保护：0.1° 约 11 km 城市级精度）。任务 10 直接复用，不再重复定义。
enum CoarseLocation {
    /// 四舍五入到 0.1°（`Math.round(deg * 10) / 10`）。
    static func roundCoarseCoord(_ deg: Double) -> Double {
        jsRound(deg * 10) / 10
    }

    /// 经纬度是否均在合法范围内（lat -90...90，lon -180...180）。
    static func isValidCoarseLocation(_ lat: Double?, _ lon: Double?) -> Bool {
        guard let lat = lat, let lon = lon else { return false }
        return lat.isFinite && lon.isFinite
            && lat >= -90 && lat <= 90
            && lon >= -180 && lon <= 180
    }
}

struct UserProfileSettings: Codable, Equatable, Sendable {
    var age: Int = 30
    var sex: String = "male"
    var customMaxHr: Int?
    var heightCm: Int?
    var weightKg: Double?
    var baseSleepNeedMin: Int = 450
    var stepGoal: Int = 8000
    var syncIntervalMinutes: Int = 60
    var language: String = "zh-CN"
    var stressSource: String = "autonomic"
    var weatherHeatAdjust: Bool = false
    var weatherLat: Double?
    var weatherLon: Double?
    var weatherTzOffsetMin: Int?

    /// 与参考 `DEFAULT_USER_PROFILE` 对齐（language 取 `"zh-CN"`）。
    static let defaultProfile = UserProfileSettings()

    static let supportedLanguages: Set<String> = ["zh-TW", "zh-CN", "en"]
    static let supportedSexes: Set<String> = ["male", "female", "other"]
    static let supportedStressSources: Set<String> = ["autonomic", "device"]
}

/// 部分更新字段：区分「未提供」与「显式置空」（对应 TS `undefined` 与 `null`）。
enum PatchField<T: Equatable>: Equatable {
    case unset
    case value(T)
    case null
}

/// 用户档案部分更新请求。非可空字段用 `T?`（nil = 未提供），可空字段用 `PatchField<T>`。
struct UserProfilePatch: Equatable {
    var age: Int?
    var sex: String?
    var customMaxHr: PatchField<Int> = .unset
    var heightCm: PatchField<Int> = .unset
    var weightKg: PatchField<Double> = .unset
    var baseSleepNeedMin: Int?
    var stepGoal: Int?
    var syncIntervalMinutes: Int?
    var language: String?
    var stressSource: String?
    var weatherHeatAdjust: Bool?
    var weatherLat: PatchField<Double> = .unset
    var weatherLon: PatchField<Double> = .unset
    var weatherTzOffsetMin: PatchField<Int> = .unset
}

extension UserProfileSettings {
    /// 等价于参考 `normalizeUserProfilePatch`：逐字段范围校验，非法值保留当前值；
    /// 天气位置联动：仅当 `weatherHeatAdjust == true` 且粗粒度坐标合法时才保留坐标与偏移。
    static func normalized(_ current: UserProfileSettings, partial: UserProfilePatch) -> UserProfileSettings {
        let nextWeatherHeatAdjust = partial.weatherHeatAdjust ?? current.weatherHeatAdjust

        let rawLat: Double?
        switch partial.weatherLat {
        case .unset: rawLat = current.weatherLat
        case .value(let v): rawLat = v
        case .null: rawLat = nil
        }

        let rawLon: Double?
        switch partial.weatherLon {
        case .unset: rawLon = current.weatherLon
        case .value(let v): rawLon = v
        case .null: rawLon = nil
        }

        let hasValidLoc = nextWeatherHeatAdjust && CoarseLocation.isValidCoarseLocation(rawLat, rawLon)

        let rawTz: Int?
        switch partial.weatherTzOffsetMin {
        case .unset: rawTz = current.weatherTzOffsetMin
        case .null: rawTz = nil
        case .value(let v): rawTz = (v >= -720 && v <= 840) ? v : current.weatherTzOffsetMin
        }

        var next = current

        if let age = partial.age, age >= 10 && age <= 110 {
            next.age = age
        }

        if let sex = partial.sex, supportedSexes.contains(sex) {
            next.sex = sex
        }

        switch partial.customMaxHr {
        case .unset: break
        case .null: next.customMaxHr = nil
        case .value(let v): if v >= 120 && v <= 230 { next.customMaxHr = v }
        }

        switch partial.heightCm {
        case .unset: break
        case .null: next.heightCm = nil
        case .value(let v): if v >= 100 && v <= 250 { next.heightCm = v }
        }

        switch partial.weightKg {
        case .unset: break
        case .null: next.weightKg = nil
        case .value(let v): if v >= 30 && v <= 250 { next.weightKg = round1(v) }
        }

        if let v = partial.baseSleepNeedMin, v >= 240 && v <= 720 {
            next.baseSleepNeedMin = v
        }

        if let v = partial.stepGoal, v >= 1000 && v <= 50000 {
            next.stepGoal = v
        }

        if let v = partial.syncIntervalMinutes, v >= 0 && v <= 1440 {
            next.syncIntervalMinutes = v
        }

        if let language = partial.language, supportedLanguages.contains(language) {
            next.language = language
        }

        if let stressSource = partial.stressSource, supportedStressSources.contains(stressSource) {
            next.stressSource = stressSource
        }

        next.weatherHeatAdjust = hasValidLoc
        next.weatherLat = hasValidLoc ? CoarseLocation.roundCoarseCoord(rawLat ?? 0) : nil
        next.weatherLon = hasValidLoc ? CoarseLocation.roundCoarseCoord(rawLon ?? 0) : nil
        next.weatherTzOffsetMin = hasValidLoc ? rawTz : nil

        return next
    }
}

/// 按小时聚合的步数桶（用于 HR + Steps 时间线叠加）。
struct HourlyStep: Codable, Equatable {
    var ts: Int
    var steps: Int
}

/// 单用户数据读取端口；签名等价于参考 `storage/types.ts` 的 `PulseDataReader`（去掉 userId 参数）。
/// 由任务 9 的 MetricStore 遵从，任务 11/12 的 buildDailyOverview/buildTrends 使用。
protocol PulseDataReader {
    func getUserProfile() -> UserProfileSettings
    func getSleepSessionsByDateRange(_ startDate: String, _ endDate: String) -> [StoredSleepRow]
    func getRestingHrRange(_ startDate: String, _ endDate: String) -> [String: Int]
    func getHeartRateByDateRange(_ startDate: String, _ endDate: String) -> [String: [HeartRateSample]]
    func getSpO2ByDateRange(_ startDate: String, _ endDate: String) -> [String: [Int]]
    func getSpO2SamplesWithTimestampsByDateRange(_ startDate: String, _ endDate: String) -> [SpO2Sample]
    func getStressByDateRange(_ startDate: String, _ endDate: String) -> [String: [StressSample]]
    func getStepsByDateRange(_ startDate: String, _ endDate: String) -> [String: Int]
    func getHourlyStepsByDateRange(_ startDate: String, _ endDate: String) -> [String: [HourlyStep]]
    func getCaloriesByDateRange(_ startDate: String, _ endDate: String) -> [String: Int]
    func getWorkoutsByDateRange(_ startDate: String, _ endDate: String) -> [StoredWorkoutRow]
}
