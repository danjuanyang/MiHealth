import Foundation

/// 同步与小米协议相关值类型，对应参考 `miclient/types.ts` 与 `storage/types.ts` 的持久化/调度类型。

struct MiCredentials: Codable, Equatable, Sendable {
    var userId: String
    var ssecurity: String
    var serviceToken: String
    var passToken: String
    var deviceId: String
    var region: String
    var cUserId: String?
}

struct RawFitnessEntry: Codable, Equatable {
    var key: String?
    var time: Int
    var value: String
    var sid: String?
    var zoneOffset: Int?
}

struct RawSportRecord: Codable, Equatable {
    var key: String
    var category: String?
    var time: Int
    var value: String
    var sid: String?
    var zoneOffset: Int?
}

struct ParsedSyncBatch: Equatable {
    var heartRate: [HeartRateSample]
    var restingHr: [RestingHrSample]
    var sleep: [SleepSession]
    var spo2: [SpO2Sample]
    var steps: [StepsRecord]
    var calories: [CaloriesRecord]
    var workouts: [WorkoutRecord]
    var stress: [StressSample] = []
    var deviceModel: String?
    var failedStreams: [FailedStream] = []
}

struct FailedStream: Equatable {
    var name: String
    var error: String
}

struct StoredSleepRow: Equatable {
    var session: SleepSession
    var date: String
}

struct StoredWorkoutRow: Equatable {
    var workout: WorkoutRecord
    var date: String
}

struct SyncCounts: Codable, Equatable {
    var heartRate: Int
    var restingHr: Int
    var sleep: Int
    var spo2: Int
    var steps: Int
    var calories: Int
    var workouts: Int
    var stress: Int
    var hrvSessionsFound: Int
}

enum SyncStatusKind: String, Codable {
    case idle, syncing, ok, error
}

struct SyncStatusInfo: Codable, Equatable {
    var lastSyncAt: Int?
    var lastSyncStatus: SyncStatusKind = .idle
    var lastSyncError: String?
    var lastAttemptAt: Int?
    var consecutiveFailures: Int = 0
    var authExpired: Bool = false
    var deviceModel: String?
    var lastCounts: SyncCounts?

    /// 等价于参考 `EMPTY_SYNC_STATUS`。
    static let empty = SyncStatusInfo(lastSyncAt: nil, lastSyncStatus: .idle, lastSyncError: nil)
}
