import Foundation
import XCTest

enum Golden {
    static func load(_ name: String) throws -> [String: Any] {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("scripts/golden/fixtures/\(name).json")
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
    static func str(_ obj: Any?, _ key: String, file: StaticString = #filePath, line: UInt = #line) -> String {
        guard let v = (obj as? [String: Any])?[key] as? String else {
            XCTFail("missing string \(key)", file: file, line: line); return ""
        }
        return v
    }
    static func num(_ obj: Any?, _ key: String, file: StaticString = #filePath, line: UInt = #line) -> Double {
        guard let v = (obj as? [String: Any])?[key] as? NSNumber else {
            XCTFail("missing number \(key)", file: file, line: line); return .nan
        }
        return v.doubleValue
    }
    static func assertClose(_ a: Double?, _ b: Double?, _ tol: Double = 1e-9, _ msg: String = "", file: StaticString = #filePath, line: UInt = #line) {
        switch (a, b) {
        case (nil, nil): return
        case let (x?, y?): XCTAssertEqual(x, y, accuracy: tol, msg, file: file, line: line)
        default: XCTFail("nil mismatch \(msg): \(String(describing: a)) vs \(String(describing: b))", file: file, line: line)
        }
    }
    static func array(_ obj: Any?, _ key: String, file: StaticString = #filePath, line: UInt = #line) -> [[String: Any]] {
        guard let v = (obj as? [String: Any])?[key] as? [[String: Any]] else {
            XCTFail("missing array \(key)", file: file, line: line); return []
        }
        return v
    }
}
