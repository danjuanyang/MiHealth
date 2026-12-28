import XCTest
@testable import MiHealth

final class ProfileTypesTests: XCTestCase {
    // MARK: - Golden 向量（由 scripts/golden/gen-profile.ts 从参考 normalizeUserProfilePatch 生成）

    private func isNull(_ v: Any?) -> Bool { v is NSNull }

    private func optInt(_ v: Any?) -> Int? {
        guard let v = v, !isNull(v) else { return nil }
        return (v as! NSNumber).intValue
    }

    private func optDouble(_ v: Any?) -> Double? {
        guard let v = v, !isNull(v) else { return nil }
        return (v as! NSNumber).doubleValue
    }

    private func decodeProfile(_ obj: Any) throws -> UserProfileSettings {
        let dict = try XCTUnwrap(obj as? [String: Any], "expected profile object")
        var p = UserProfileSettings.defaultProfile
        p.age = (dict["age"] as! NSNumber).intValue
        p.sex = dict["sex"] as! String
        p.customMaxHr = optInt(dict["customMaxHr"])
        p.heightCm = optInt(dict["heightCm"])
        p.weightKg = optDouble(dict["weightKg"])
        p.baseSleepNeedMin = (dict["baseSleepNeedMin"] as! NSNumber).intValue
        p.stepGoal = (dict["stepGoal"] as! NSNumber).intValue
        p.syncIntervalMinutes = (dict["syncIntervalMinutes"] as! NSNumber).intValue
        p.language = dict["language"] as! String
        p.stressSource = dict["stressSource"] as! String
        p.weatherHeatAdjust = (dict["weatherHeatAdjust"] as! NSNumber).boolValue
        p.weatherLat = optDouble(dict["weatherLat"])
        p.weatherLon = optDouble(dict["weatherLon"])
        p.weatherTzOffsetMin = optInt(dict["weatherTzOffsetMin"])
        return p
    }

    private func decodePatch(_ obj: Any) throws -> UserProfilePatch {
        let dict = try XCTUnwrap(obj as? [String: Any], "expected partial object")
        var patch = UserProfilePatch()
        if let v = dict["age"] { patch.age = (v as! NSNumber).intValue }
        if let v = dict["sex"] { patch.sex = v as! String }
        if let v = dict["customMaxHr"] {
            patch.customMaxHr = isNull(v) ? .null : .value((v as! NSNumber).intValue)
        }
        if let v = dict["heightCm"] {
            patch.heightCm = isNull(v) ? .null : .value((v as! NSNumber).intValue)
        }
        if let v = dict["weightKg"] {
            patch.weightKg = isNull(v) ? .null : .value((v as! NSNumber).doubleValue)
        }
        if let v = dict["baseSleepNeedMin"] { patch.baseSleepNeedMin = (v as! NSNumber).intValue }
        if let v = dict["stepGoal"] { patch.stepGoal = (v as! NSNumber).intValue }
        if let v = dict["syncIntervalMinutes"] { patch.syncIntervalMinutes = (v as! NSNumber).intValue }
        if let v = dict["language"] { patch.language = v as! String }
        if let v = dict["stressSource"] { patch.stressSource = v as! String }
        if let v = dict["weatherHeatAdjust"] { patch.weatherHeatAdjust = (v as! NSNumber).boolValue }
        if let v = dict["weatherLat"] {
            patch.weatherLat = isNull(v) ? .null : .value((v as! NSNumber).doubleValue)
        }
        if let v = dict["weatherLon"] {
            patch.weatherLon = isNull(v) ? .null : .value((v as! NSNumber).doubleValue)
        }
        if let v = dict["weatherTzOffsetMin"] {
            patch.weatherTzOffsetMin = isNull(v) ? .null : .value((v as! NSNumber).intValue)
        }
        return patch
    }

    private func assertProfileEqual(
        _ actual: UserProfileSettings,
        _ expected: UserProfileSettings,
        _ label: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(actual.age, expected.age, "\(label) age", file: file, line: line)
        XCTAssertEqual(actual.sex, expected.sex, "\(label) sex", file: file, line: line)
        XCTAssertEqual(actual.customMaxHr, expected.customMaxHr, "\(label) customMaxHr", file: file, line: line)
        XCTAssertEqual(actual.heightCm, expected.heightCm, "\(label) heightCm", file: file, line: line)
        if let a = actual.weightKg, let e = expected.weightKg {
            XCTAssertEqual(a, e, accuracy: 1e-9, "\(label) weightKg", file: file, line: line)
        } else {
            XCTAssertEqual(actual.weightKg, expected.weightKg, "\(label) weightKg", file: file, line: line)
        }
        XCTAssertEqual(actual.baseSleepNeedMin, expected.baseSleepNeedMin, "\(label) baseSleepNeedMin", file: file, line: line)
        XCTAssertEqual(actual.stepGoal, expected.stepGoal, "\(label) stepGoal", file: file, line: line)
        XCTAssertEqual(actual.syncIntervalMinutes, expected.syncIntervalMinutes, "\(label) syncIntervalMinutes", file: file, line: line)
        XCTAssertEqual(actual.language, expected.language, "\(label) language", file: file, line: line)
        XCTAssertEqual(actual.stressSource, expected.stressSource, "\(label) stressSource", file: file, line: line)
        XCTAssertEqual(actual.weatherHeatAdjust, expected.weatherHeatAdjust, "\(label) weatherHeatAdjust", file: file, line: line)
        if let a = actual.weatherLat, let e = expected.weatherLat {
            XCTAssertEqual(a, e, accuracy: 1e-9, "\(label) weatherLat", file: file, line: line)
        } else {
            XCTAssertEqual(actual.weatherLat, expected.weatherLat, "\(label) weatherLat", file: file, line: line)
        }
        if let a = actual.weatherLon, let e = expected.weatherLon {
            XCTAssertEqual(a, e, accuracy: 1e-9, "\(label) weatherLon", file: file, line: line)
        } else {
            XCTAssertEqual(actual.weatherLon, expected.weatherLon, "\(label) weatherLon", file: file, line: line)
        }
        XCTAssertEqual(actual.weatherTzOffsetMin, expected.weatherTzOffsetMin, "\(label) weatherTzOffsetMin", file: file, line: line)
    }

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

    /// 逐条对拍参考实现 `normalizeUserProfilePatch`（覆盖所有字段的合法/边界/越界/null/缺省分支）。
    func test_normalized_matches_reference_golden() throws {
        let j = try Golden.load("profile")
        let cases = Golden.array(j, "cases")
        XCTAssertGreaterThan(cases.count, 100)

        for (idx, c) in cases.enumerated() {
            let current = try decodeProfile(try XCTUnwrap(c["current"], "case \(idx) current"))
            let partial = try decodePatch(try XCTUnwrap(c["partial"], "case \(idx) partial"))
            let expected = try decodeProfile(try XCTUnwrap(c["expected"], "case \(idx) expected"))
            let actual = UserProfileSettings.normalized(current, partial: partial)
            assertProfileEqual(actual, expected, "case \(idx) partial=\(c["partial"] ?? "?")")
        }
    }

    // MARK: - 显式语义断言（不依赖 golden 的独立复核）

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
        let cleared = UserProfileSettings.normalized(next, partial: clear)
        XCTAssertNil(cleared.customMaxHr)
        XCTAssertNil(cleared.heightCm)
        XCTAssertNil(cleared.weightKg)
    }

    func test_normalized_boundary_inclusive_and_exclusive() {
        // 下界/上界闭区间合法；越界保留当前值。
        // 用与边界不同的当前值，确保能区分“接受”与“保留”。
        var cur = UserProfileSettings.defaultProfile
        cur.age = 30
        cur.customMaxHr = 150
        cur.heightCm = 170
        cur.weightKg = 60
        cur.baseSleepNeedMin = 450
        cur.stepGoal = 8000
        cur.syncIntervalMinutes = 60
        var atLow = UserProfilePatch()
        atLow.age = 10
        atLow.customMaxHr = .value(120)
        atLow.heightCm = .value(100)
        atLow.weightKg = .value(30)
        atLow.baseSleepNeedMin = 240
        atLow.stepGoal = 1000
        atLow.syncIntervalMinutes = 0
        let low = UserProfileSettings.normalized(cur, partial: atLow)
        XCTAssertEqual(low.age, 10)
        XCTAssertEqual(low.customMaxHr, 120)
        XCTAssertEqual(low.heightCm, 100)
        XCTAssertEqual(low.weightKg ?? 0, 30, accuracy: 1e-9)
        XCTAssertEqual(low.baseSleepNeedMin, 240)
        XCTAssertEqual(low.stepGoal, 1000)
        XCTAssertEqual(low.syncIntervalMinutes, 0)

        var atHigh = UserProfilePatch()
        atHigh.age = 110
        atHigh.customMaxHr = .value(230)
        atHigh.heightCm = .value(250)
        atHigh.weightKg = .value(250)
        atHigh.baseSleepNeedMin = 720
        atHigh.stepGoal = 50000
        atHigh.syncIntervalMinutes = 1440
        let high = UserProfileSettings.normalized(cur, partial: atHigh)
        XCTAssertEqual(high.age, 110)
        XCTAssertEqual(high.customMaxHr, 230)
        XCTAssertEqual(high.heightCm, 250)
        XCTAssertEqual(high.weightKg ?? 0, 250, accuracy: 1e-9)
        XCTAssertEqual(high.baseSleepNeedMin, 720)
        XCTAssertEqual(high.stepGoal, 50000)
        XCTAssertEqual(high.syncIntervalMinutes, 1440)

        var beyondLow = UserProfilePatch()
        beyondLow.age = 9
        beyondLow.customMaxHr = .value(119)
        beyondLow.heightCm = .value(99)
        beyondLow.weightKg = .value(29.9)
        beyondLow.baseSleepNeedMin = 239
        beyondLow.stepGoal = 999
        beyondLow.syncIntervalMinutes = -1
        let below = UserProfileSettings.normalized(cur, partial: beyondLow)
        XCTAssertEqual(below.age, 30)
        XCTAssertEqual(below.customMaxHr, 150)
        XCTAssertEqual(below.heightCm, 170)
        XCTAssertEqual(below.weightKg ?? 0, 60, accuracy: 1e-9)
        XCTAssertEqual(below.baseSleepNeedMin, 450)
        XCTAssertEqual(below.stepGoal, 8000)
        XCTAssertEqual(below.syncIntervalMinutes, 60)

        var beyondHigh = UserProfilePatch()
        beyondHigh.age = 111
        beyondHigh.customMaxHr = .value(231)
        beyondHigh.heightCm = .value(251)
        beyondHigh.weightKg = .value(250.1)
        beyondHigh.baseSleepNeedMin = 721
        beyondHigh.stepGoal = 50001
        beyondHigh.syncIntervalMinutes = 1441
        let above = UserProfileSettings.normalized(cur, partial: beyondHigh)
        XCTAssertEqual(above.age, 30)
        XCTAssertEqual(above.customMaxHr, 150)
        XCTAssertEqual(above.heightCm, 170)
        XCTAssertEqual(above.weightKg ?? 0, 60, accuracy: 1e-9)
        XCTAssertEqual(above.baseSleepNeedMin, 450)
        XCTAssertEqual(above.stepGoal, 8000)
        XCTAssertEqual(above.syncIntervalMinutes, 60)

        // 1 位小数舍入（jsRound 半入）
        var roundUp = UserProfilePatch()
        roundUp.weightKg = .value(72.35)
        XCTAssertEqual(UserProfileSettings.normalized(cur, partial: roundUp).weightKg ?? 0, 72.4, accuracy: 1e-9)
        var roundDown = UserProfilePatch()
        roundDown.weightKg = .value(72.34)
        XCTAssertEqual(UserProfileSettings.normalized(cur, partial: roundDown).weightKg ?? 0, 72.3, accuracy: 1e-9)

        // 枚举字段：非法值保留当前
        var filled = UserProfileSettings.defaultProfile
        filled.language = "en"
        filled.stressSource = "device"
        var badEnum = UserProfilePatch()
        badEnum.language = "fr"
        badEnum.stressSource = "invalid"
        let kept = UserProfileSettings.normalized(filled, partial: badEnum)
        XCTAssertEqual(kept.language, "en")
        XCTAssertEqual(kept.stressSource, "device")
        var goodEnum = UserProfilePatch()
        goodEnum.language = "zh-TW"
        goodEnum.stressSource = "autonomic"
        let changed = UserProfileSettings.normalized(filled, partial: goodEnum)
        XCTAssertEqual(changed.language, "zh-TW")
        XCTAssertEqual(changed.stressSource, "autonomic")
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

        // 越界偏移 → 保留当前非 nil 旧值（480）
        var badTz = UserProfilePatch()
        badTz.weatherTzOffsetMin = .value(900)
        XCTAssertEqual(UserProfileSettings.normalized(on, partial: badTz).weatherTzOffsetMin, 480)
        var badTzLow = UserProfilePatch()
        badTzLow.weatherTzOffsetMin = .value(-721)
        XCTAssertEqual(UserProfileSettings.normalized(on, partial: badTzLow).weatherTzOffsetMin, 480)
        // ±720/840 边界合法
        var tzMin = UserProfilePatch()
        tzMin.weatherTzOffsetMin = .value(-720)
        XCTAssertEqual(UserProfileSettings.normalized(on, partial: tzMin).weatherTzOffsetMin, -720)
        var tzMax = UserProfilePatch()
        tzMax.weatherTzOffsetMin = .value(840)
        XCTAssertEqual(UserProfileSettings.normalized(on, partial: tzMax).weatherTzOffsetMin, 840)

        // 显式 .null 清空偏移与坐标（保留热补偿开关开启，但坐标不合法 → 关闭联动）
        var nullTz = UserProfilePatch()
        nullTz.weatherTzOffsetMin = .null
        let noTz = UserProfileSettings.normalized(on, partial: nullTz)
        XCTAssertNil(noTz.weatherTzOffsetMin)
        XCTAssertTrue(noTz.weatherHeatAdjust)
        XCTAssertEqual(noTz.weatherLat ?? 0, 25.0, accuracy: 1e-9)

        var nullLon = UserProfilePatch()
        nullLon.weatherLon = .null
        let noLon = UserProfileSettings.normalized(on, partial: nullLon)
        XCTAssertNil(noLon.weatherLon)
        XCTAssertNil(noLon.weatherLat)
        XCTAssertNil(noLon.weatherTzOffsetMin)
        XCTAssertFalse(noLon.weatherHeatAdjust)

        // 仅清 lat：坐标不合法 → 联动关闭
        var clearLatOnly = UserProfilePatch()
        clearLatOnly.weatherLat = .null
        let afterClearLat = UserProfileSettings.normalized(on, partial: clearLatOnly)
        XCTAssertNil(afterClearLat.weatherLat)
        XCTAssertNil(afterClearLat.weatherLon)
        XCTAssertFalse(afterClearLat.weatherHeatAdjust)

        // 联动关闭后仅改 .value 不会自动重新开启
        var latAfterOff = UserProfilePatch()
        latAfterOff.weatherLat = .value(25.0)
        let reopened = UserProfileSettings.normalized(noLon, partial: latAfterOff)
        XCTAssertFalse(reopened.weatherHeatAdjust)
        XCTAssertNil(reopened.weatherLat)
        XCTAssertNil(reopened.weatherLon)

        // .unset 保留当前坐标：仅改 lat，lon 沿用 121.5
        var latOnly = UserProfilePatch()
        latOnly.weatherLat = .value(26.1234)
        let latChanged = UserProfileSettings.normalized(on, partial: latOnly)
        XCTAssertEqual(latChanged.weatherLat ?? 0, 26.1, accuracy: 1e-9)
        XCTAssertEqual(latChanged.weatherLon ?? 0, 121.5, accuracy: 1e-9)
        XCTAssertEqual(latChanged.weatherTzOffsetMin, 480)

        // 空 patch 保留全部当前值（含天气字段）
        let unchanged = UserProfileSettings.normalized(on, partial: UserProfilePatch())
        XCTAssertEqual(unchanged, on)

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
