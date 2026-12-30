import XCTest
@testable import MiHealth

final class TimeGoldenTests: XCTestCase {
    private func isNull(_ v: Any?) -> Bool { v is NSNull }

    private func intArg(_ args: [Any], _ idx: Int) -> Int {
        (args[idx] as! NSNumber).intValue
    }

    private func optIntArg(_ args: [Any], _ idx: Int) -> Int? {
        isNull(args[idx]) ? nil : (args[idx] as! NSNumber).intValue
    }

    private func optStrArg(_ args: [Any], _ idx: Int) -> String? {
        isNull(args[idx]) ? nil : (args[idx] as! String)
    }

    func test_time_golden_cases() throws {
        let j = try Golden.load("time")
        let cases = Golden.array(j, "cases")
        XCTAssertGreaterThan(cases.count, 0)
        var seen = Set<String>()

        for c in cases {
            let fn = Golden.str(c, "fn")
            seen.insert(fn)
            let args = try XCTUnwrap(c["args"] as? [Any])
            let expected = c["expected"]
            let label = "\(fn) \(args)"

            switch fn {
            case "isValidTzOffsetMin":
                let got = TimeUtil.isValidTzOffsetMin(optIntArg(args, 0))
                let exp = try XCTUnwrap(expected as? Bool, label)
                XCTAssertEqual(got, exp, label)
            case "formatDateInTz":
                let got = TimeUtil.formatDateInTz(intArg(args, 0), timeZone: args[1] as! String)
                let exp = try XCTUnwrap(expected as? String, label)
                XCTAssertEqual(got, exp, label)
            case "formatDateWithTzOffset":
                let got = TimeUtil.formatDateWithTzOffset(
                    intArg(args, 0),
                    tzOffsetMin: optIntArg(args, 1),
                    fallbackTimeZone: args[2] as! String
                )
                let exp = try XCTUnwrap(expected as? String, label)
                XCTAssertEqual(got, exp, label)
            case "floorToLocalHourSec":
                let got = TimeUtil.floorToLocalHourSec(intArg(args, 0), timeZone: optStrArg(args, 1))
                let exp = try XCTUnwrap(expected as? NSNumber, label).intValue
                XCTAssertEqual(got, exp, label)
            case "floorToLocalHourWithOffset":
                let got = TimeUtil.floorToLocalHourWithOffset(
                    intArg(args, 0),
                    tzOffsetMin: optIntArg(args, 1),
                    fallbackTimeZone: optStrArg(args, 2)
                )
                let exp = try XCTUnwrap(expected as? NSNumber, label).intValue
                XCTAssertEqual(got, exp, label)
            case "getLocalHourInTz":
                let got = TimeUtil.getLocalHourInTz(intArg(args, 0), timeZone: args[1] as! String)
                let exp = try XCTUnwrap(expected as? NSNumber, label).intValue
                XCTAssertEqual(got, exp, label)
            case "getLocalMinutesOfDay":
                let got = TimeUtil.getLocalMinutesOfDay(intArg(args, 0), timeZone: args[1] as! String)
                let exp = try XCTUnwrap(expected as? NSNumber, label).intValue
                XCTAssertEqual(got, exp, label)
            case "getLocalMinutesWithOffset":
                let got = TimeUtil.getLocalMinutesWithOffset(
                    intArg(args, 0),
                    tzOffsetMin: optIntArg(args, 1),
                    timeZone: args[2] as! String
                )
                let exp = try XCTUnwrap(expected as? NSNumber, label).intValue
                XCTAssertEqual(got, exp, label)
            case "shiftIsoDate":
                let got = TimeUtil.shiftIsoDate(args[0] as! String, intArg(args, 1))
                let exp = try XCTUnwrap(expected as? String, label)
                XCTAssertEqual(got, exp, label)
            case "buildDateList":
                let got = TimeUtil.buildDateList(endDate: args[0] as! String, count: intArg(args, 1))
                let exp = try XCTUnwrap(expected as? [String], label)
                XCTAssertEqual(got, exp, label)
            default:
                XCTFail("unknown fn \(fn)")
            }
        }

        let expectedFns: Set<String> = [
            "isValidTzOffsetMin", "formatDateInTz", "formatDateWithTzOffset",
            "floorToLocalHourSec", "floorToLocalHourWithOffset", "getLocalHourInTz",
            "getLocalMinutesOfDay", "getLocalMinutesWithOffset", "shiftIsoDate", "buildDateList",
        ]
        XCTAssertEqual(seen, expectedFns)
    }

    func test_invalid_timezone_falls_back_to_gmt() {
        XCTAssertEqual(TimeUtil.formatDateInTz(1700000000, timeZone: "Not/A_Zone"), "2023-11-14")
        XCTAssertEqual(TimeUtil.getLocalHourInTz(1700000000, timeZone: "Not/A_Zone"), 22)
        XCTAssertEqual(TimeUtil.getLocalMinutesOfDay(1700000000, timeZone: "Not/A_Zone"), 1333)
        XCTAssertEqual(TimeUtil.floorToLocalHourSec(1700000000, timeZone: "Not/A_Zone"), 1699999200)
    }

    func test_shiftIsoDate_is_timezone_independent() {
        // 闰年/跨年边界与 buildDateList 空列表
        XCTAssertEqual(TimeUtil.shiftIsoDate("2024-02-29", -1), "2024-02-28")
        XCTAssertEqual(TimeUtil.shiftIsoDate("2026-12-31", 1), "2027-01-01")
        XCTAssertEqual(TimeUtil.buildDateList(endDate: "2026-12-28", count: 0), [])
    }
}
