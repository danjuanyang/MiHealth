import XCTest
@testable import MiHealth

final class ProfileTypesTests: XCTestCase {
    func test_default_profile_matches_reference() {
        let p = UserProfileSettings.defaultProfile
        XCTAssertEqual(p.age, 30)
        XCTAssertEqual(p.sex, "male")
        XCTAssertNil(p.customMaxHr)
        XCTAssertNil(p.heightCm)
        XCTAssertNil(p.weightKg)
        XCTAssertEqual(p.baseSleepNeedMin, 450)
        XCTAssertEqual(p.stepGoal, 8000)
        XCTAssertEqual(p.syncIntervalMinutes, 60)
        XCTAssertEqual(p.language, "zh-CN")
        XCTAssertEqual(p.stressSource, "autonomic")
        XCTAssertFalse(p.weatherHeatAdjust)
        XCTAssertNil(p.weatherLat)
        XCTAssertNil(p.weatherLon)
        XCTAssertNil(p.weatherTzOffsetMin)
        XCTAssertEqual(SyncStatusInfo.empty, SyncStatusInfo(lastSyncAt: nil, lastSyncStatus: .idle, lastSyncError: nil))
    }

    func test_normalized_validation_ranges() {
        var patch = UserProfilePatch()
        patch.age = 5 // 非法 → 保留
        patch.sex = "robot" // 非法 → 保留
        patch.customMaxHr = .value(100) // 非法 → 保留（nil）
        patch.heightCm = .value(180)
        patch.weightKg = .value(72.36) // 保留 1 位小数
        patch.baseSleepNeedMin = 400
        patch.stepGoal = 12000
        patch.syncIntervalMinutes = 30
        patch.language = "en"
        patch.stressSource = "device"

        let next = UserProfileSettings.normalized(.defaultProfile, partial: patch)
        XCTAssertEqual(next.age, 30)
        XCTAssertEqual(next.sex, "male")
        XCTAssertNil(next.customMaxHr)
        XCTAssertEqual(next.heightCm, 180)
        XCTAssertEqual(next.weightKg ?? 0, 72.4, accuracy: 1e-9)
        XCTAssertEqual(next.baseSleepNeedMin, 400)
        XCTAssertEqual(next.stepGoal, 12000)
        XCTAssertEqual(next.syncIntervalMinutes, 30)
        XCTAssertEqual(next.language, "en")
        XCTAssertEqual(next.stressSource, "device")

        // 显式置空
        var clear = UserProfilePatch()
        clear.customMaxHr = .null
        clear.heightCm = .null
        clear.weightKg = .null
        XCTAssertNil(UserProfileSettings.normalized(next, partial: clear).heightCm)
    }

    func test_normalized_weather_location_coupling() {
        // 开启热补偿 + 合法坐标 → 保留并取整到 0.1°
        var patch = UserProfilePatch()
        patch.weatherHeatAdjust = true
        patch.weatherLat = .value(25.0478)
        patch.weatherLon = .value(121.5319)
        patch.weatherTzOffsetMin = .value(480)
        let on = UserProfileSettings.normalized(.defaultProfile, partial: patch)
        XCTAssertTrue(on.weatherHeatAdjust)
        XCTAssertEqual(on.weatherLat ?? 0, 25.0, accuracy: 1e-9)
        XCTAssertEqual(on.weatherLon ?? 0, 121.5, accuracy: 1e-9)
        XCTAssertEqual(on.weatherTzOffsetMin, 480)

        // 越界偏移 → 保留旧值（nil）
        var badTz = UserProfilePatch()
        badTz.weatherHeatAdjust = true
        badTz.weatherLat = .value(25.0)
        badTz.weatherLon = .value(121.5)
        badTz.weatherTzOffsetMin = .value(900)
        XCTAssertNil(UserProfileSettings.normalized(.defaultProfile, partial: badTz).weatherTzOffsetMin)

        // 关闭热补偿 → 坐标与偏移清空
        var off = UserProfilePatch()
        off.weatherHeatAdjust = false
        let disabled = UserProfileSettings.normalized(on, partial: off)
        XCTAssertFalse(disabled.weatherHeatAdjust)
        XCTAssertNil(disabled.weatherLat)
        XCTAssertNil(disabled.weatherLon)
        XCTAssertNil(disabled.weatherTzOffsetMin)

        // 非法纬度 → 联动清空
        var badLat = UserProfilePatch()
        badLat.weatherHeatAdjust = true
        badLat.weatherLat = .value(91.0)
        badLat.weatherLon = .value(10.0)
        let invalid = UserProfileSettings.normalized(.defaultProfile, partial: badLat)
        XCTAssertFalse(invalid.weatherHeatAdjust)
        XCTAssertNil(invalid.weatherLat)
    }

    func test_coarse_location_helpers() {
        XCTAssertEqual(CoarseLocation.roundCoarseCoord(25.0478), 25.0, accuracy: 1e-9)
        XCTAssertEqual(CoarseLocation.roundCoarseCoord(-33.8688), -33.9, accuracy: 1e-9)
        XCTAssertTrue(CoarseLocation.isValidCoarseLocation(-90, 180))
        XCTAssertFalse(CoarseLocation.isValidCoarseLocation(nil, 10))
        XCTAssertFalse(CoarseLocation.isValidCoarseLocation(10, 180.1))
    }
}
