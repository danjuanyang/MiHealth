import XCTest
@testable import MiHealthCore

final class StatisticsSupportTests: XCTestCase {
    func testGoldenSamples() throws {
        let goldenURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Golden/statistics_basic.json")
        let data = try Data(contentsOf: goldenURL)
        let cases = try JSONDecoder().decode([GoldenCase].self, from: data)

        for item in cases {
            let actualMean = StatisticsSupport.mean(item.values)
            let actualMedian = StatisticsSupport.median(item.values)

            if let expected = item.mean {
                XCTAssertNotNil(actualMean, "mean: \(item.name)")
                XCTAssertEqual(actualMean!, expected, accuracy: 1e-9, "mean: \(item.name)")
            } else {
                XCTAssertNil(actualMean, "mean: \(item.name)")
            }

            if let expected = item.median {
                XCTAssertNotNil(actualMedian, "median: \(item.name)")
                XCTAssertEqual(actualMedian!, expected, accuracy: 1e-9, "median: \(item.name)")
            } else {
                XCTAssertNil(actualMedian, "median: \(item.name)")
            }
        }
    }
}

private struct GoldenCase: Decodable {
    let name: String
    let values: [Double]
    let mean: Double?
    let median: Double?
}
