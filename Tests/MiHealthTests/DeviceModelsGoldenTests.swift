import Foundation
import XCTest
@testable import MiHealth

/// 设备型号黄金向量测试：逐项对拍 scripts/golden/fixtures/device-models.json。
final class DeviceModelsGoldenTests: XCTestCase {

    private func loadFixture() throws -> [String: Any] {
        try Golden.load("device-models")
    }

    private func optString(_ v: Any?) -> String? {
        guard let v = v, !(v is NSNull) else { return nil }
        return v as? String
    }

    // MARK: - 映射表完整性

    func test_modelTable_matchesReferenceCountAndEntries() throws {
        let fixture = try loadFixture()
        let modelCount = (fixture["modelCount"] as! NSNumber).intValue
        let rawModels = try XCTUnwrap(fixture["models"] as? [String: Any])
        let models = rawModels.mapValues { "\($0)" }
        XCTAssertEqual(modelCount, 106, "参考映射表条目数")
        XCTAssertEqual(XIAOMI_WEARABLE_MODELS.count, modelCount)
        XCTAssertEqual(XIAOMI_WEARABLE_MODELS, models, "Swift 映射表应与参考逐条一致")
    }

    // MARK: - sanitizeDeviceModel

    func test_sanitizeDeviceModel_vectors() throws {
        let fixture = try loadFixture()
        let cases = try XCTUnwrap(fixture["sanitize"] as? [[String: Any]])
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            let input: Any?
            if (c["inputIsUndefined"] as? Bool) == true {
                input = nil
            } else {
                input = c["input"]
            }
            let expected = optString(c["expected"])
            let actual = sanitizeDeviceModel(input)
            XCTAssertEqual(
                actual, expected,
                "sanitizeDeviceModel(\(String(describing: input)))"
            )
        }
    }

    // MARK: - resolveWearableModelName

    func test_resolveWearableModelName_vectors() throws {
        let fixture = try loadFixture()
        let cases = try XCTUnwrap(fixture["resolve"] as? [[String: Any]])
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            let input = optString(c["input"])
            let expected = optString(c["expected"])
            let actual = resolveWearableModelName(input)
            XCTAssertEqual(
                actual, expected,
                "resolveWearableModelName(\(String(describing: input)))"
            )
        }
    }

    // MARK: - parsePrimaryWearableModel

    func test_parsePrimaryWearableModel_vectors() throws {
        let fixture = try loadFixture()
        let cases = try XCTUnwrap(fixture["parsePrimary"] as? [[String: Any]])
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            let sources = try XCTUnwrap(c["sources"] as? [[String: Any]])
            let expected = optString(c["expected"])
            let actual = parsePrimaryWearableModel(sources)
            XCTAssertEqual(actual, expected, "parsePrimaryWearableModel(\(sources))")
        }
    }

    // MARK: - 代表性断言（参考 core.test.ts）

    func test_knownModels_andRejections() {
        XCTAssertEqual(sanitizeDeviceModel("miwear.watch.q66gln"), "miwear.watch.q66gln")
        XCTAssertEqual(sanitizeDeviceModel("  MIWEAR.WATCH.M66NFC  "), "miwear.watch.m66nfc")
        XCTAssertNil(sanitizeDeviceModel("mihlth.xiaomi.fitness.phone"))
        XCTAssertNil(sanitizeDeviceModel("hlth.gen_123456"))
        XCTAssertNil(sanitizeDeviceModel("9876543210"))
        XCTAssertNil(sanitizeDeviceModel("AA:BB:CC:DD:EE:FF"))
        XCTAssertNil(sanitizeDeviceModel("Chieh-Min's Band"))

        XCTAssertEqual(resolveWearableModelName("miwear.watch.q66gln"), "Xiaomi Smart Band 11 NFC")
        XCTAssertEqual(resolveWearableModelName("miwear.watch.n66gl"), "Xiaomi Smart Band 9")
        XCTAssertEqual(resolveWearableModelName("miwear.watch.o66tc"), "Xiaomi Smart Band 10 Ceramic")
        XCTAssertEqual(resolveWearableModelName("lchz.watch.n65bgl"), "Redmi Watch 5 Lite")
        XCTAssertEqual(resolveWearableModelName("mijia.watch.o62"), "Xiaomi Watch S4")
        XCTAssertEqual(resolveWearableModelName("hmpace.watch.v7"), "Xiaomi Smart Band 7")
        XCTAssertEqual(resolveWearableModelName("hmpace.watch.v6nfc"), "Mi Smart Band 6 NFC")
        XCTAssertEqual(resolveWearableModelName("miwear.watch.p65gln"), "Redmi Watch 6 NFC")
        XCTAssertEqual(resolveWearableModelName("miwear.watch.p65in"), "Redmi Watch 6")
        XCTAssertEqual(resolveWearableModelName("miwear.watch.o61gllte"), "Xiaomi Watch 5 eSIM")
        XCTAssertEqual(resolveWearableModelName("mijia.watch.ltep62"), "Xiaomi Watch S5 eSIM")
        XCTAssertEqual(resolveWearableModelName("miwear.watch.r66gl"), "miwear.watch.r66gl")
        XCTAssertNil(resolveWearableModelName("mihlth.xiaomi.fitness.phone"))
        XCTAssertNil(resolveWearableModelName("9876543210"))

        let model = parsePrimaryWearableModel([
            ["model": "mihlth.xiaomi.fitness.phone", "status": 2, "update_time": 9999],
            ["model": "miwear.watch.m66nfc", "status": 2, "update_time": 5000],
            ["model": "miwear.watch.q66gln", "status": 1, "update_time": 3000],
            ["model": "mihlth.xiaomi.fitness.app", "status": 1, "update_time": 9999],
        ])
        XCTAssertEqual(model, "miwear.watch.q66gln")
        XCTAssertEqual(resolveWearableModelName(model), "Xiaomi Smart Band 11 NFC")
    }
}
