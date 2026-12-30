import Foundation
import HealthKit
import XCTest
@testable import MiHealth

/// HealthKit mock：记录授权请求与按类型保存的样本；可配置可用性与每类型授权状态。
final class MockHealthKitClient: HealthKitClient, @unchecked Sendable {
    private let lock = NSLock()
    var availability: Bool = true
    var authorizedTypes: Set<String> = []
    var authRequestedTypes: Set<HKSampleType>?
    private(set) var authRequestCount: Int = 0
    private(set) var savedSamples: [HKSample] = []
    var failSaveTypes: Set<String> = []
    /// 授权请求是否抛错（模拟 HKError.authorizationDenied / entitlement 缺失）。
    var requestAuthError: Error?

    var isHealthDataAvailable: Bool { availability }

    private func identifier(_ type: HKObjectType) -> String {
        type.identifier
    }

    func requestAuthorization(toShare types: Set<HKSampleType>, read: Set<HKObjectType>) async throws {
        lock.lock(); defer { lock.unlock() }
        authRequestedTypes = types
        authRequestCount += 1
        if let error = requestAuthError { throw error }
    }

    func authorizationStatus(for type: HKObjectType) -> HKAuthorizationStatus {
        lock.lock(); defer { lock.unlock() }
        return authorizedTypes.contains(identifier(type)) ? .sharingAuthorized : .notDetermined
    }

    func save(_ samples: [HKSample]) async throws {
        lock.lock(); defer { lock.unlock() }
        for sample in samples where failSaveTypes.contains(sample.sampleType.identifier) {
            throw NSError(domain: HKErrorDomain, code: 2)
        }
        savedSamples.append(contentsOf: samples)
    }

    func deleteObjects(of type: HKObjectType, predicate: NSPredicate) async throws {}

    func authorizedTypeIds() -> Set<String> {
        lock.lock(); defer { lock.unlock() }
        return authorizedTypes
    }

    func authRequestCountSnapshot() -> Int {
        lock.lock(); defer { lock.unlock() }
        return authRequestCount
    }

    func samples() -> [HKSample] {
        lock.lock(); defer { lock.unlock() }
        return savedSamples
    }

    func samples(of type: HKSampleType) -> [HKSample] {
        samples().filter { $0.sampleType.identifier == type.identifier }
    }
}

@MainActor
final class HealthKitServiceTests: XCTestCase {
    private func makeDefaults() -> UserDefaults {
        let name = "HealthKitServiceTests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    private func makeService(
        client: MockHealthKitClient,
        enabled: Bool = true,
        defaults: UserDefaults? = nil
    ) -> HealthKitService {
        let service = HealthKitService(client: client, defaults: defaults ?? makeDefaults())
        service.isEnabled = enabled
        return service
    }

    private func sampleBatch() -> ParsedSyncBatch {
        let t0 = 1_765_000_000
        let sleep = SleepSession(
            startTime: t0, endTime: t0 + 6 * 3600,
            inBedStart: t0, inBedEnd: t0 + 6 * 3600,
            inBedStartTs: nil, inBedEndTs: nil,
            durationMin: 360, deepMin: 60, lightMin: 210, remMin: 90, awakeMin: 0,
            efficiency: 92,
            stages: [
                SleepStage(startTime: t0, endTime: t0 + 3600, stage: 2),           // light → asleepCore
                SleepStage(startTime: t0 + 3600, endTime: t0 + 5400, stage: 3),    // deep → asleepDeep
                SleepStage(startTime: t0 + 5400, endTime: t0 + 7200, stage: 4),    // REM → asleepREM
                SleepStage(startTime: t0 + 7200, endTime: t0 + 7800, stage: 5),    // awake → awake
                SleepStage(startTime: t0 + 7800, endTime: t0 + 7900, stage: 9),    // 未知 → 跳过
            ],
            avgHrvMs: 42.5, minHrvMs: nil, maxHrvMs: nil, hrvAnalysisTimeSec: t0 + 100,
            avgHr: 60, breathRate: nil, breathQuality: nil, tzIn15Min: nil, tzOffsetMin: nil
        )
        let workout = WorkoutRecord(
            startTime: t0, endTime: t0 + 1800, sportKey: "outdoor_running", category: "running",
            sportType: nil, durationSec: 1800, distanceM: 5000, calories: 300,
            avgHr: nil, maxHr: nil, minHr: nil, avgPaceSecPerKm: nil, maxSpeedKmh: nil,
            steps: nil, avgCadence: nil,
            zonesSec: WorkoutHrZonesSec(warmup: 0, fatBurn: 0, aerobic: 0, anaerobic: 0, extreme: 0),
            elevationGainM: nil, elevationLossM: nil, aerobicEffect: nil, anaerobicEffect: nil,
            recoveryTimeHours: nil, avgStrideCm: nil, avgGroundContactMs: nil, tzOffsetMin: nil,
            weatherTempC: nil, weatherHumidityPct: nil, weatherDewPointC: nil, weatherCityId: nil
        )
        let workoutNoDistance = WorkoutRecord(
            startTime: t0 + 10_000, endTime: t0 + 12_000, sportKey: "strength", category: "strength",
            sportType: nil, durationSec: 2000, distanceM: nil, calories: nil,
            avgHr: nil, maxHr: nil, minHr: nil, avgPaceSecPerKm: nil, maxSpeedKmh: nil,
            steps: nil, avgCadence: nil,
            zonesSec: WorkoutHrZonesSec(warmup: 0, fatBurn: 0, aerobic: 0, anaerobic: 0, extreme: 0),
            elevationGainM: nil, elevationLossM: nil, aerobicEffect: nil, anaerobicEffect: nil,
            recoveryTimeHours: nil, avgStrideCm: nil, avgGroundContactMs: nil, tzOffsetMin: nil,
            weatherTempC: nil, weatherHumidityPct: nil, weatherDewPointC: nil, weatherCityId: nil
        )
        return ParsedSyncBatch(
            heartRate: [
                HeartRateSample(timestamp: t0, bpm: 72, source: nil, tzOffsetMin: nil),
                HeartRateSample(timestamp: t0 + 60, bpm: 30, source: nil, tzOffsetMin: nil),   // 低边界有效
                HeartRateSample(timestamp: t0 + 120, bpm: 10, source: nil, tzOffsetMin: nil),  // 过滤
                HeartRateSample(timestamp: t0 + 180, bpm: 250, source: nil, tzOffsetMin: nil), // 过滤
            ],
            restingHr: [RestingHrSample(timestamp: t0, date: "2025-12-01", bpm: 58, tzOffsetMin: nil)],
            sleep: [sleep],
            spo2: [],
            steps: [StepsRecord(timestamp: t0, steps: 1200, tzOffsetMin: nil),
                    StepsRecord(timestamp: t0 + 3600, steps: 0, tzOffsetMin: nil)],
            calories: [CaloriesRecord(timestamp: t0, calories: 80, tzOffsetMin: nil)],
            workouts: [workout, workoutNoDistance]
        )
    }

    private var allAuthorized: Set<String> {
        [
            HKCategoryType(.sleepAnalysis).identifier,
            HKQuantityType(.heartRate).identifier,
            HKQuantityType(.heartRateVariabilitySDNN).identifier,
            HKQuantityType(.restingHeartRate).identifier,
            HKQuantityType(.stepCount).identifier,
            HKQuantityType(.activeEnergyBurned).identifier,
            HKQuantityType(.distanceWalkingRunning).identifier,
            HKQuantityType(.bodyMass).identifier,
        ]
    }

    // MARK: - 1. 未授权 no-op

    func test_unauthorized_is_noop() async {
        let client = MockHealthKitClient()
        client.availability = true
        client.authorizedTypes = []
        let service = makeService(client: client)
        await service.export(batch: sampleBatch(), weightKg: 70.0)
        XCTAssertTrue(client.samples().isEmpty)
        XCTAssertTrue(service.lastExportSummary.isEmpty)
    }

    // MARK: - 2. 睡眠阶段映射

    func test_exports_sleep_stage_mapping() async {
        let client = MockHealthKitClient()
        client.authorizedTypes = [HKCategoryType(.sleepAnalysis).identifier]
        let service = makeService(client: client)
        await service.export(batch: sampleBatch(), weightKg: nil)

        let samples = client.samples(of: HKCategoryType(.sleepAnalysis))
        XCTAssertEqual(samples.count, 4)
        let categorySamples = samples.compactMap { $0 as? HKCategorySample }
        let values = categorySamples.map { $0.value }
        XCTAssertEqual(values, [
            HKCategoryValueSleepAnalysis.asleepCore.rawValue,
            HKCategoryValueSleepAnalysis.asleepDeep.rawValue,
            HKCategoryValueSleepAnalysis.asleepREM.rawValue,
            HKCategoryValueSleepAnalysis.awake.rawValue,
        ])
        let t0 = 1_765_000_000
        XCTAssertEqual(categorySamples[0].startDate, Date(timeIntervalSince1970: Double(t0)))
        XCTAssertEqual(categorySamples[0].endDate, Date(timeIntervalSince1970: Double(t0 + 3600)))
        let meta = categorySamples[0].metadata
        XCTAssertEqual(meta?[HKMetadataKeySyncIdentifier] as? String, "mihealth-sleep-\(t0)-\(t0 + 3600)-2")
        XCTAssertEqual((meta?[HKMetadataKeySyncVersion] as? NSNumber)?.intValue, 1)
        // 未授权其它类型：不写入。
        XCTAssertEqual(client.samples().count, 4)
    }

    // MARK: - 3. 关闭 no-op

    func test_disabled_is_noop() async {
        let client = MockHealthKitClient()
        client.authorizedTypes = allAuthorized
        let service = makeService(client: client, enabled: false)
        await service.export(batch: sampleBatch(), weightKg: 70.0)
        XCTAssertTrue(client.samples().isEmpty)

        await service.requestAuthorizationIfNeeded()
        XCTAssertNil(client.authRequestedTypes)
    }

    // MARK: - 4. 体重为空时跳过

    func test_export_skips_weight_when_nil() async {
        let client = MockHealthKitClient()
        client.authorizedTypes = allAuthorized
        let service = makeService(client: client)
        await service.export(batch: sampleBatch(), weightKg: nil)

        let bodyMass = HKQuantityType(.bodyMass)
        XCTAssertTrue(client.samples(of: bodyMass).isEmpty)
        // 其它类型仍正常写入。
        XCTAssertEqual(client.samples(of: HKQuantityType(.heartRate)).count, 2)
        XCTAssertNil(service.lastExportSummary["bodyMass"])

        // 提供体重时写入 1 条（kg）。
        let client2 = MockHealthKitClient()
        client2.authorizedTypes = [bodyMass.identifier]
        let service2 = makeService(client: client2)
        await service2.export(batch: sampleBatch(), weightKg: 70.5)
        let weights = client2.samples(of: bodyMass)
        XCTAssertEqual(weights.count, 1)
        let quantitySample = weights.first as? HKQuantitySample
        let kg = quantitySample?.quantity.doubleValue(for: HKUnit.gramUnit(with: .kilo))
        XCTAssertEqual(kg ?? 0, 70.5, accuracy: 1e-6)
        XCTAssertEqual(service2.lastExportSummary["bodyMass"], 1)
    }

    // MARK: - 附加：全部类型写入与部分失败隔离

    func test_exports_all_types_and_isolates_save_failures() async {
        let client = MockHealthKitClient()
        client.authorizedTypes = allAuthorized
        // 心率保存失败不影响其它类型。
        client.failSaveTypes = [HKQuantityType(.heartRate).identifier]
        let service = makeService(client: client)
        await service.export(batch: sampleBatch(), weightKg: 70.0, now: Date(timeIntervalSince1970: Double(1_765_100_000)))

        XCTAssertTrue(client.samples(of: HKQuantityType(.heartRate)).isEmpty)
        XCTAssertEqual(client.samples(of: HKCategoryType(.sleepAnalysis)).count, 4)
        XCTAssertEqual(client.samples(of: HKQuantityType(.restingHeartRate)).count, 1)
        // 步数：steps > 0 的 1 条。
        let steps = client.samples(of: HKQuantityType(.stepCount)).compactMap { $0 as? HKQuantitySample }
        XCTAssertEqual(steps.count, 1)
        let stepValue = steps.first?.quantity.doubleValue(for: HKUnit.count()) ?? 0
        XCTAssertEqual(stepValue, 1200, accuracy: 1e-6)
        XCTAssertEqual(steps.first?.endDate, Date(timeIntervalSince1970: Double(1_765_000_000 + 3600)))
        // 活动能量：1 条 kcal。
        let energy = client.samples(of: HKQuantityType(.activeEnergyBurned)).compactMap { $0 as? HKQuantitySample }
        XCTAssertEqual(energy.count, 1)
        XCTAssertEqual(energy.first?.quantity.doubleValue(for: HKUnit.kilocalorie()) ?? 0, 80, accuracy: 1e-6)
        // HRV：SDNN ms，时间 hrvAnalysisTimeSec .. +1s。
        let hrv = client.samples(of: HKQuantityType(.heartRateVariabilitySDNN)).compactMap { $0 as? HKQuantitySample }
        XCTAssertEqual(hrv.count, 1)
        XCTAssertEqual(hrv.first?.quantity.doubleValue(for: HKUnit.secondUnit(with: .milli)) ?? 0, 42.5, accuracy: 1e-6)
        XCTAssertEqual(hrv.first?.startDate, Date(timeIntervalSince1970: Double(1_765_000_000 + 100)))
        XCTAssertEqual(hrv.first?.endDate, Date(timeIntervalSince1970: Double(1_765_000_000 + 101)))
        // 距离：仅含 distanceM 的 1 条运动。
        let distance = client.samples(of: HKQuantityType(.distanceWalkingRunning)).compactMap { $0 as? HKQuantitySample }
        XCTAssertEqual(distance.count, 1)
        XCTAssertEqual(distance.first?.quantity.doubleValue(for: HKUnit.meter()) ?? 0, 5000, accuracy: 1e-6)
        // 体重 1 条。
        XCTAssertEqual(client.samples(of: HKQuantityType(.bodyMass)).count, 1)
        XCTAssertEqual(service.lastExportSummary["distance"], 1)
        XCTAssertEqual(service.lastExportSummary["steps"], 1)
        XCTAssertNil(service.lastExportSummary["heartRate"])
    }

    // MARK: - 附加：不可用 / 授权请求

    func test_unavailable_is_noop_and_auth_errors_silent() async {
        let client = MockHealthKitClient()
        client.availability = false
        client.authorizedTypes = allAuthorized
        let service = makeService(client: client)
        await service.requestAuthorizationIfNeeded()
        XCTAssertNil(client.authRequestedTypes)
        await service.export(batch: sampleBatch(), weightKg: 70.0)
        XCTAssertTrue(client.samples().isEmpty)

        // 可用时请求抛错（如 HKError.authorizationDenied）不崩溃，也不置位以便下次重试。
        client.availability = true
        client.requestAuthError = NSError(domain: HKErrorDomain, code: 2)
        await service.requestAuthorizationIfNeeded()
        XCTAssertNotNil(client.authRequestedTypes)
        XCTAssertEqual(client.authRequestedTypes?.count, 8)
        XCTAssertEqual(client.authRequestCountSnapshot(), 1)
        XCTAssertFalse(service.authorizationRequested)

        // 错误消失后重新请求成功：置位，之后不再重复请求。
        client.requestAuthError = nil
        await service.requestAuthorizationIfNeeded()
        XCTAssertEqual(client.authRequestCountSnapshot(), 2)
        XCTAssertTrue(service.authorizationRequested)
        await service.requestAuthorizationIfNeeded()
        XCTAssertEqual(client.authRequestCountSnapshot(), 2)

        // 全新实例（共享 defaults 但从未请求）：请求一次后置位，再次调用不重复请求。
        let secondClient = MockHealthKitClient()
        let sharedDefaults = makeDefaults()
        let second = makeService(client: secondClient, defaults: sharedDefaults)
        await second.requestAuthorizationIfNeeded()
        await second.requestAuthorizationIfNeeded()
        XCTAssertEqual(secondClient.authRequestedTypes?.count, 8)
        XCTAssertEqual(secondClient.authRequestCountSnapshot(), 1)
        XCTAssertTrue(second.authorizationRequested)
    }

    // MARK: - 附加：授权状态要求全部 8 个写入类型（M3）

    func test_isAuthorized_requiresAllShareTypes() {
        let client = MockHealthKitClient()
        client.availability = true
        let service = makeService(client: client)

        // 仅授权 1 个类型（心率）：不再视为已授权。
        client.authorizedTypes = [HealthKitService.heartRateType.identifier]
        XCTAssertFalse(service.isAuthorized)

        // 全部 8 个类型授权：已授权。
        client.authorizedTypes = allAuthorized
        XCTAssertTrue(service.isAuthorized)
        XCTAssertEqual(allAuthorized.count, HealthKitService.shareTypes.count)

        // 缺少任一个类型（如体重）：未授权。
        client.authorizedTypes.remove(HealthKitService.bodyMassType.identifier)
        XCTAssertFalse(service.isAuthorized)

        // 设备不可用：即使全部授权也为 false。
        client.authorizedTypes = allAuthorized
        client.availability = false
        XCTAssertFalse(service.isAuthorized)
    }

    // MARK: - 附加：体重 syncIdentifier 稳定、不随同步时间变化（M2）

    func test_weight_usesStableSyncIdentifier_acrossExports() async {
        let client = MockHealthKitClient()
        client.authorizedTypes = [HealthKitService.bodyMassType.identifier]
        let service = makeService(client: client)

        let t1 = Date(timeIntervalSince1970: 1_765_100_000)
        let t2 = Date(timeIntervalSince1970: 1_765_103_600)
        await service.export(batch: sampleBatch(), weightKg: 70.5, now: t1)
        await service.export(batch: sampleBatch(), weightKg: 71.0, now: t2)

        let weights = client.samples(of: HealthKitService.bodyMassType).compactMap { $0 as? HKQuantitySample }
        XCTAssertEqual(weights.count, 2)
        let id1 = weights[0].metadata?[HKMetadataKeySyncIdentifier] as? String
        let id2 = weights[1].metadata?[HKMetadataKeySyncIdentifier] as? String
        XCTAssertEqual(id1, "mihealth-weight-profile")
        XCTAssertEqual(id2, "mihealth-weight-profile")
        XCTAssertEqual(id1, id2)
        // 版本保持 1（同 identifier + version 由 Apple 健康覆盖更新同一条体重样本）。
        XCTAssertEqual((weights[0].metadata?[HKMetadataKeySyncVersion] as? NSNumber)?.intValue, 1)
        XCTAssertEqual((weights[1].metadata?[HKMetadataKeySyncVersion] as? NSNumber)?.intValue, 1)
        // start/end 仍使用传入的 now。
        XCTAssertEqual(weights[0].startDate, t1)
        XCTAssertEqual(weights[0].endDate, t1)
        XCTAssertEqual(weights[1].startDate, t2)
        XCTAssertEqual(weights[1].endDate, t2)
    }
}
