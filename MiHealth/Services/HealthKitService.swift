import Foundation
import Combine
import HealthKit

/// HealthKit 最小可注入封装（测试用 mock 避免依赖真实授权 / 设备能力）。
protocol HealthKitClient {
    var isHealthDataAvailable: Bool { get }
    func requestAuthorization(toShare types: Set<HKSampleType>, read: Set<HKObjectType>) async throws
    func authorizationStatus(for type: HKObjectType) -> HKAuthorizationStatus
    func save(_ samples: [HKSample]) async throws
    func deleteObjects(of type: HKObjectType, predicate: NSPredicate) async throws
}

extension HealthKitClient {
    func deleteObjects(of type: HKObjectType, predicate: NSPredicate) async throws {}
}

/// 真实 HealthKit 客户端：包装 `HKHealthStore()`；不可用 / 未授权 / 无 entitlement 时由 `HealthKitService` 静默跳过。
final class HealthKitStoreClient: HealthKitClient {
    private let store: HKHealthStore

    init(store: HKHealthStore = HKHealthStore()) {
        self.store = store
    }

    var isHealthDataAvailable: Bool {
        HKHealthStore.isHealthDataAvailable()
    }

    func requestAuthorization(toShare types: Set<HKSampleType>, read: Set<HKObjectType>) async throws {
        try await store.requestAuthorization(toShare: types, read: read)
    }

    func authorizationStatus(for type: HKObjectType) -> HKAuthorizationStatus {
        store.authorizationStatus(for: type)
    }

    func save(_ samples: [HKSample]) async throws {
        try await store.save(samples)
    }

    func deleteObjects(of type: HKObjectType, predicate: NSPredicate) async throws {
        try await store.deleteObjects(of: type, predicate: predicate)
    }
}

/// 将小米同步批次写入 Apple 健康（HealthKit）。
///
/// 仅当 `isEnabled && client.isHealthDataAvailable` 时工作；每个类型先检查 `authorizationStatus == .sharingAuthorized`，
/// 无权限则跳过该类型；每类 `save` 单独 `try?`，失败不影响其它类型与同步流程。
@MainActor
final class HealthKitService: ObservableObject {
    static let enabledKey = "mihealth.healthkit.enabled"
    static let authRequestedKey = "mihealth.healthkit.authRequested"

    private let client: HealthKitClient
    private let defaults: UserDefaults

    /// 用户设置：是否开启写入 Apple 健康（默认关闭）。
    var isEnabled: Bool {
        get { isEnabledState }
        set {
            isEnabledState = newValue
            defaults.set(newValue, forKey: Self.enabledKey)
        }
    }

    /// 底层可观察存储（驱动 SwiftUI 刷新）。
    @Published private var isEnabledState: Bool

    /// 是否已请求过 HealthKit 授权（避免重复弹窗）。
    private(set) var authorizationRequested: Bool {
        get { defaults.bool(forKey: Self.authRequestedKey) }
        set { defaults.set(newValue, forKey: Self.authRequestedKey) }
    }

    /// 健康数据是否可用（模拟器 / iPad 部分场景为 false；不可用时设置页可显示说明）。
    var isHealthDataAvailable: Bool { client.isHealthDataAvailable }

    /// 只读授权状态：设备支持健康数据且全部 8 个写入类型均已获写入授权时为 true（设置页展示用）。
    var isAuthorized: Bool {
        client.isHealthDataAvailable
            && Self.shareTypes.allSatisfy { client.authorizationStatus(for: $0) == .sharingAuthorized }
    }

    /// 上次导出统计（每类写入条数，便于调试与测试断言）。
    private(set) var lastExportSummary: [String: Int] = [:]

    init(
        client: HealthKitClient = HealthKitStoreClient(),
        defaults: UserDefaults = .standard
    ) {
        self.client = client
        self.defaults = defaults
        self._isEnabledState = Published(initialValue: defaults.bool(forKey: Self.enabledKey))
    }

    // MARK: - 写入类型

    static var sleepType: HKCategoryType { HKCategoryType(.sleepAnalysis) }
    static var heartRateType: HKQuantityType { HKQuantityType(.heartRate) }
    static var hrvType: HKQuantityType { HKQuantityType(.heartRateVariabilitySDNN) }
    static var restingHeartRateType: HKQuantityType { HKQuantityType(.restingHeartRate) }
    static var stepCountType: HKQuantityType { HKQuantityType(.stepCount) }
    static var activeEnergyType: HKQuantityType { HKQuantityType(.activeEnergyBurned) }
    static var distanceType: HKQuantityType { HKQuantityType(.distanceWalkingRunning) }
    static var bodyMassType: HKQuantityType { HKQuantityType(.bodyMass) }

    /// 全部需要写入授权的样本类型。
    static var shareTypes: Set<HKSampleType> {
        [
            sleepType, heartRateType, hrvType, restingHeartRateType,
            stepCountType, activeEnergyType, distanceType, bodyMassType,
        ]
    }

    // MARK: - 授权

    /// 若开启且从未成功请求过授权，则请求写入授权（`read` 为空）；不可用 / 失败静默忽略。
    /// 仅在请求未抛错时置位 `authorizationRequested`，失败后允许下次（重新开启 / 启动）重试。
    func requestAuthorizationIfNeeded() async {
        guard isEnabled, client.isHealthDataAvailable else { return }
        if authorizationRequested { return }
        do {
            try await client.requestAuthorization(toShare: Self.shareTypes, read: [])
            authorizationRequested = true
        } catch {
            // 未授权 / entitlement 缺失 / HKError：静默跳过，不崩溃，也不置位以便重试。
        }
    }

    // MARK: - 导出

    /// 将一次同步批次写入 Apple 健康。未开启、不可用或无权限时静默跳过。
    func export(batch: ParsedSyncBatch, weightKg: Double?, now: Date = Date()) async {
        guard isEnabled, client.isHealthDataAvailable else { return }
        var summary: [String: Int] = [:]

        // 1. 睡眠（category sample，按 stage 映射到 Apple 睡眠阶段；带 syncIdentifier 去重）
        if client.authorizationStatus(for: Self.sleepType) == .sharingAuthorized {
            let sleepSamples = Self.buildSleepSamples(from: batch.sleep)
            if !sleepSamples.isEmpty {
                do {
                    try await client.save(sleepSamples)
                    summary["sleep"] = sleepSamples.count
                } catch {
                    // 写入失败不影响其它类型。
                }
            }
        }

        // 2. 心率（bpm 25–240）
        if client.authorizationStatus(for: Self.heartRateType) == .sharingAuthorized {
            let unit = HKUnit.count().unitDivided(by: .minute())
            let samples: [HKSample] = batch.heartRate
                .filter { $0.bpm >= 25 && $0.bpm <= 240 }
                .map { sample -> HKSample in
                    let date = Date(timeIntervalSince1970: Double(sample.timestamp))
                    return HKQuantitySample(
                        type: Self.heartRateType,
                        quantity: HKQuantity(unit: unit, doubleValue: Double(sample.bpm)),
                        start: date,
                        end: date,
                        metadata: [
                            HKMetadataKeySyncIdentifier: "mihealth-hr-\(sample.timestamp)",
                            HKMetadataKeySyncVersion: 1,
                        ]
                    )
                }
            if !samples.isEmpty {
                do {
                    try await client.save(samples)
                    summary["heartRate"] = samples.count
                } catch {}
            }
        }

        // 3. HRV（SDNN，ms；取自睡眠会话 avgHrvMs）
        if client.authorizationStatus(for: Self.hrvType) == .sharingAuthorized {
            let unit = HKUnit.secondUnit(with: .milli)
            let samples: [HKSample] = batch.sleep.compactMap { session -> HKSample? in
                guard let hrv = session.avgHrvMs, hrv.isFinite, hrv > 0 else { return nil }
                let ts = session.hrvAnalysisTimeSec ?? session.startTime
                let start = Date(timeIntervalSince1970: Double(ts))
                let end = start.addingTimeInterval(1)
                return HKQuantitySample(
                    type: Self.hrvType,
                    quantity: HKQuantity(unit: unit, doubleValue: hrv),
                    start: start,
                    end: end,
                    metadata: [
                        HKMetadataKeySyncIdentifier: "mihealth-hrv-\(ts)-\(session.startTime)",
                        HKMetadataKeySyncVersion: 1,
                    ]
                )
            }
            if !samples.isEmpty {
                do {
                    try await client.save(samples)
                    summary["hrv"] = samples.count
                } catch {}
            }
        }

        // 4. 静息心率（每日一条）
        if client.authorizationStatus(for: Self.restingHeartRateType) == .sharingAuthorized {
            let unit = HKUnit.count().unitDivided(by: .minute())
            let samples: [HKSample] = batch.restingHr
                .filter { $0.bpm >= 25 && $0.bpm <= 240 }
                .map { sample -> HKSample in
                    let date = Date(timeIntervalSince1970: Double(sample.timestamp))
                    return HKQuantitySample(
                        type: Self.restingHeartRateType,
                        quantity: HKQuantity(unit: unit, doubleValue: Double(sample.bpm)),
                        start: date,
                        end: date,
                        metadata: [
                            HKMetadataKeySyncIdentifier: "mihealth-rhr-\(sample.timestamp)",
                            HKMetadataKeySyncVersion: 1,
                        ]
                    )
                }
            if !samples.isEmpty {
                do {
                    try await client.save(samples)
                    summary["restingHeartRate"] = samples.count
                } catch {}
            }
        }

        // 5. 步数（按小时桶）
        if client.authorizationStatus(for: Self.stepCountType) == .sharingAuthorized {
            let unit = HKUnit.count()
            let samples: [HKSample] = batch.steps
                .filter { $0.steps > 0 }
                .map { record -> HKSample in
                    let start = Date(timeIntervalSince1970: Double(record.timestamp))
                    return HKQuantitySample(
                        type: Self.stepCountType,
                        quantity: HKQuantity(unit: unit, doubleValue: Double(record.steps)),
                        start: start,
                        end: start.addingTimeInterval(3600),
                        metadata: [
                            HKMetadataKeySyncIdentifier: "mihealth-steps-\(record.timestamp)",
                            HKMetadataKeySyncVersion: 1,
                        ]
                    )
                }
            if !samples.isEmpty {
                do {
                    try await client.save(samples)
                    summary["steps"] = samples.count
                } catch {}
            }
        }

        // 6. 活动能量（按小时桶，kcal）
        if client.authorizationStatus(for: Self.activeEnergyType) == .sharingAuthorized {
            let unit = HKUnit.kilocalorie()
            let samples: [HKSample] = batch.calories
                .filter { $0.calories > 0 }
                .map { record -> HKSample in
                    let start = Date(timeIntervalSince1970: Double(record.timestamp))
                    return HKQuantitySample(
                        type: Self.activeEnergyType,
                        quantity: HKQuantity(unit: unit, doubleValue: Double(record.calories)),
                        start: start,
                        end: start.addingTimeInterval(3600),
                        metadata: [
                            HKMetadataKeySyncIdentifier: "mihealth-cal-\(record.timestamp)",
                            HKMetadataKeySyncVersion: 1,
                        ]
                    )
                }
            if !samples.isEmpty {
                do {
                    try await client.save(samples)
                    summary["activeEnergy"] = samples.count
                } catch {}
            }
        }

        // 7. 运动距离（仅 workouts 含有效 distanceM）
        if client.authorizationStatus(for: Self.distanceType) == .sharingAuthorized {
            let unit = HKUnit.meter()
            let samples: [HKSample] = batch.workouts.compactMap { workout -> HKSample? in
                guard let distance = workout.distanceM, distance.isFinite, distance > 0 else { return nil }
                let start = Date(timeIntervalSince1970: Double(workout.startTime))
                let end = Date(timeIntervalSince1970: Double(max(workout.endTime, workout.startTime)))
                return HKQuantitySample(
                    type: Self.distanceType,
                    quantity: HKQuantity(unit: unit, doubleValue: distance),
                    start: start,
                    end: end,
                    metadata: [
                        HKMetadataKeySyncIdentifier: "mihealth-dist-\(workout.startTime)-\(workout.sportKey)",
                        HKMetadataKeySyncVersion: 1,
                    ]
                )
            }
            if !samples.isEmpty {
                do {
                    try await client.save(samples)
                    summary["distance"] = samples.count
                } catch {}
            }
        }

        // 8. 体重（profile.weightKg 非 nil 时写一条当前体重）
        if let weightKg = weightKg, weightKg.isFinite, weightKg > 0,
           client.authorizationStatus(for: Self.bodyMassType) == .sharingAuthorized {
            let unit = HKUnit.gramUnit(with: .kilo)
            let sample = HKQuantitySample(
                type: Self.bodyMassType,
                quantity: HKQuantity(unit: unit, doubleValue: weightKg),
                start: now,
                end: now,
                metadata: [
                    // 稳定 syncIdentifier：同一 identifier + version 的保存由 Apple 健康覆盖更新同一体重样本，
                    // 避免每次同步按时间戳累积重复体重记录。
                    HKMetadataKeySyncIdentifier: "mihealth-weight-profile",
                    HKMetadataKeySyncVersion: 1,
                ]
            )
            do {
                try await client.save([sample])
                summary["bodyMass"] = 1
            } catch {}
        }

        lastExportSummary = summary
    }

    // MARK: - 样本构造

    /// 睡眠阶段映射：2→light→`.asleepCore`、3→deep→`.asleepDeep`、4→REM→`.asleepREM`、5→awake→`.awake`；其它跳过。
    static func sleepAnalysisValue(forStage stage: Int) -> HKCategoryValueSleepAnalysis? {
        switch stage {
        case 2: return .asleepCore
        case 3: return .asleepDeep
        case 4: return .asleepREM
        case 5: return .awake
        default: return nil
        }
    }

    static func buildSleepSamples(from sessions: [SleepSession]) -> [HKSample] {
        let type = Self.sleepType
        var samples: [HKSample] = []
        for session in sessions {
            for stage in session.stages {
                guard let mapped = sleepAnalysisValue(forStage: stage.stage) else { continue }
                guard stage.endTime > stage.startTime else { continue }
                let start = Date(timeIntervalSince1970: Double(stage.startTime))
                let end = Date(timeIntervalSince1970: Double(stage.endTime))
                let sample = HKCategorySample(
                    type: type,
                    value: mapped.rawValue,
                    start: start,
                    end: end,
                    metadata: [
                        HKMetadataKeySyncIdentifier: "mihealth-sleep-\(stage.startTime)-\(stage.endTime)-\(stage.stage)",
                        HKMetadataKeySyncVersion: 1,
                    ]
                )
                samples.append(sample)
            }
        }
        return samples
    }
}
