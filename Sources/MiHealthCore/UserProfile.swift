import Foundation

/// 与原项目 `storage/types.ts` 对应；界面语言默认简体中文（原版默认 zh-TW）。
public enum ProfileLanguage: String, Codable, Sendable, CaseIterable {
    case zhCN = "zh-CN"
    case zhTW = "zh-TW"
    case en = "en"
}

public enum StressSourcePreference: String, Codable, Sendable, CaseIterable {
    case autonomic
    case device
}

public struct UserProfileSettings: Codable, Sendable, Equatable {
    public var age: Int
    public var sex: String
    public var customMaxHr: Int?
    public var heightCm: Int?
    public var weightKg: Double?
    public var baseSleepNeedMin: Int
    public var stepGoal: Int
    public var syncIntervalMinutes: Int
    public var language: ProfileLanguage
    public var stressSource: StressSourcePreference
    public var weatherHeatAdjust: Bool?
    public var weatherLat: Double?
    public var weatherLon: Double?
    public var weatherTzOffsetMin: Int?

    public init(
        age: Int = 30,
        sex: String = "male",
        customMaxHr: Int? = nil,
        heightCm: Int? = nil,
        weightKg: Double? = nil,
        baseSleepNeedMin: Int = 450,
        stepGoal: Int = 8000,
        syncIntervalMinutes: Int = 60,
        language: ProfileLanguage = .zhCN,
        stressSource: StressSourcePreference = .autonomic,
        weatherHeatAdjust: Bool? = false,
        weatherLat: Double? = nil,
        weatherLon: Double? = nil,
        weatherTzOffsetMin: Int? = nil
    ) {
        self.age = age
        self.sex = sex
        self.customMaxHr = customMaxHr
        self.heightCm = heightCm
        self.weightKg = weightKg
        self.baseSleepNeedMin = baseSleepNeedMin
        self.stepGoal = stepGoal
        self.syncIntervalMinutes = syncIntervalMinutes
        self.language = language
        self.stressSource = stressSource
        self.weatherHeatAdjust = weatherHeatAdjust
        self.weatherLat = weatherLat
        self.weatherLon = weatherLon
        self.weatherTzOffsetMin = weatherTzOffsetMin
    }
}

public let defaultUserProfile = UserProfileSettings()

/// 与原项目 `normalizeUserProfilePatch` 逐字段一致；仅默认语言改为 `zh-CN`。
public func normalizeUserProfilePatch(
    current: UserProfileSettings,
    partial: UserProfileSettings
) -> UserProfileSettings {
    let nextWeatherHeatAdjust = partial.weatherHeatAdjust ?? current.weatherHeatAdjust ?? false
    let rawLat = partial.weatherLat ?? current.weatherLat
    let rawLon = partial.weatherLon ?? current.weatherLon
    let hasValidLoc = nextWeatherHeatAdjust && isValidCoarseLocation(rawLat, rawLon)

    let rawTz: Int? = {
        if let tz = partial.weatherTzOffsetMin {
            return (-720...840).contains(tz) ? tz : (current.weatherTzOffsetMin ?? nil)
        }
        return current.weatherTzOffsetMin
    }()

    return UserProfileSettings(
        age: (10...110).contains(partial.age) ? partial.age : current.age,
        sex: ["male", "female", "other"].contains(partial.sex) ? partial.sex : current.sex,
        customMaxHr: partial.customMaxHr ?? current.customMaxHr,
        heightCm: partial.heightCm ?? current.heightCm,
        weightKg: partial.weightKg ?? current.weightKg,
        baseSleepNeedMin: (240...720).contains(partial.baseSleepNeedMin)
            ? partial.baseSleepNeedMin : current.baseSleepNeedMin,
        stepGoal: (1000...50000).contains(partial.stepGoal) ? partial.stepGoal : current.stepGoal,
        syncIntervalMinutes: (0...1440).contains(partial.syncIntervalMinutes)
            ? partial.syncIntervalMinutes : current.syncIntervalMinutes,
        language: partial.language,
        stressSource: partial.stressSource,
        weatherHeatAdjust: hasValidLoc,
        weatherLat: hasValidLoc ? roundCoarseCoord(rawLat!) : nil,
        weatherLon: hasValidLoc ? roundCoarseCoord(rawLon!) : nil,
        weatherTzOffsetMin: hasValidLoc ? rawTz : nil
    )
}

/// 便于从设置页按字段增量更新（未提供的字段保持原值）。
public struct UserProfilePatch: Sendable {
    public var age: Int?
    public var sex: String?
    public var customMaxHr: Int??
    public var heightCm: Int??
    public var weightKg: Double??
    public var baseSleepNeedMin: Int?
    public var stepGoal: Int?
    public var syncIntervalMinutes: Int?
    public var language: ProfileLanguage?
    public var stressSource: StressSourcePreference?
    public var weatherHeatAdjust: Bool?
    public var weatherLat: Double??
    public var weatherLon: Double??
    public var weatherTzOffsetMin: Int??

    public init(
        age: Int? = nil,
        sex: String? = nil,
        customMaxHr: Int?? = nil,
        heightCm: Int?? = nil,
        weightKg: Double?? = nil,
        baseSleepNeedMin: Int? = nil,
        stepGoal: Int? = nil,
        syncIntervalMinutes: Int? = nil,
        language: ProfileLanguage? = nil,
        stressSource: StressSourcePreference? = nil,
        weatherHeatAdjust: Bool? = nil,
        weatherLat: Double?? = nil,
        weatherLon: Double?? = nil,
        weatherTzOffsetMin: Int?? = nil
    ) {
        self.age = age
        self.sex = sex
        self.customMaxHr = customMaxHr
        self.heightCm = heightCm
        self.weightKg = weightKg
        self.baseSleepNeedMin = baseSleepNeedMin
        self.stepGoal = stepGoal
        self.syncIntervalMinutes = syncIntervalMinutes
        self.language = language
        self.stressSource = stressSource
        self.weatherHeatAdjust = weatherHeatAdjust
        self.weatherLat = weatherLat
        self.weatherLon = weatherLon
        self.weatherTzOffsetMin = weatherTzOffsetMin
    }

    public func applied(to current: UserProfileSettings) -> UserProfileSettings {
        var candidate = current
        if let age { candidate.age = age }
        if let sex { candidate.sex = sex }
        if let customMaxHr { candidate.customMaxHr = customMaxHr }
        if let heightCm { candidate.heightCm = heightCm }
        if let weightKg { candidate.weightKg = weightKg }
        if let baseSleepNeedMin { candidate.baseSleepNeedMin = baseSleepNeedMin }
        if let stepGoal { candidate.stepGoal = stepGoal }
        if let syncIntervalMinutes { candidate.syncIntervalMinutes = syncIntervalMinutes }
        if let language { candidate.language = language }
        if let stressSource { candidate.stressSource = stressSource }
        if let weatherHeatAdjust { candidate.weatherHeatAdjust = weatherHeatAdjust }
        if let weatherLat { candidate.weatherLat = weatherLat }
        if let weatherLon { candidate.weatherLon = weatherLon }
        if let weatherTzOffsetMin { candidate.weatherTzOffsetMin = weatherTzOffsetMin }
        return normalizeUserProfilePatch(current: current, partial: candidate)
    }
}

public enum SyncStatus: String, Codable, Sendable {
    case idle
    case syncing
    case ok
    case error
}

public struct SyncLastCounts: Codable, Sendable, Equatable {
    public var heartRate: Int = 0
    public var restingHr: Int = 0
    public var sleep: Int = 0
    public var spo2: Int = 0
    public var steps: Int = 0
    public var calories: Int?
    public var workouts: Int?
    public var stress: Int?

    public init(
        heartRate: Int = 0,
        restingHr: Int = 0,
        sleep: Int = 0,
        spo2: Int = 0,
        steps: Int = 0,
        calories: Int? = nil,
        workouts: Int? = nil,
        stress: Int? = nil
    ) {
        self.heartRate = heartRate
        self.restingHr = restingHr
        self.sleep = sleep
        self.spo2 = spo2
        self.steps = steps
        self.calories = calories
        self.workouts = workouts
        self.stress = stress
    }
}

public struct SyncStatusInfo: Codable, Sendable, Equatable {
    public var lastSyncAt: Int?
    public var lastSyncStatus: SyncStatus
    public var lastSyncError: String?
    public var lastAttemptAt: Int?
    public var consecutiveFailures: Int?
    public var authExpired: Bool?
    public var deviceModel: String?
    public var lastCounts: SyncLastCounts?

    public init(
        lastSyncAt: Int? = nil,
        lastSyncStatus: SyncStatus = .idle,
        lastSyncError: String? = nil,
        lastAttemptAt: Int? = nil,
        consecutiveFailures: Int? = nil,
        authExpired: Bool? = nil,
        deviceModel: String? = nil,
        lastCounts: SyncLastCounts? = nil
    ) {
        self.lastSyncAt = lastSyncAt
        self.lastSyncStatus = lastSyncStatus
        self.lastSyncError = lastSyncError
        self.lastAttemptAt = lastAttemptAt
        self.consecutiveFailures = consecutiveFailures
        self.authExpired = authExpired
        self.deviceModel = deviceModel
        self.lastCounts = lastCounts
    }
}

public let emptySyncStatus = SyncStatusInfo()

public struct SyncResult: Sendable, Equatable {
    public var heartRate: Int = 0
    public var restingHr: Int = 0
    public var sleep: Int = 0
    public var spo2: Int = 0
    public var steps: Int = 0
    public var calories: Int = 0
    public var workouts: Int = 0
    public var stress: Int = 0
    public var hrvSessionsFound: Int = 0

    public static let empty = SyncResult()
}

public struct ParsedSyncBatch: Sendable {
    public var heartRate: [HeartRateSample] = []
    public var restingHr: [RestingHrSample] = []
    public var sleep: [SleepSession] = []
    public var spo2: [SpO2Sample] = []
    public var steps: [StepsRecord] = []
    public var calories: [CaloriesRecord] = []
    public var workouts: [WorkoutRecord] = []
    public var stress: [StressSample] = []
    public var deviceModel: String?
    public var failedStreams: [(name: String, error: String)] = []

    public init() {}
}
