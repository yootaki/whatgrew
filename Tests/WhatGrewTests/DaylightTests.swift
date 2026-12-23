import XCTest
@testable import WhatGrew
final class DaylightTests: XCTestCase {
    func testLanguageSelection() {
        XCTAssertTrue(AppLanguage.japanese.isJapanese(["en"]))
        XCTAssertFalse(AppLanguage.english.isJapanese(["ja"]))
        XCTAssertTrue(AppLanguage.system.isJapanese(["ja-JP"]))
        XCTAssertFalse(AppLanguage.system.isJapanese(["en-US"]))
        XCTAssertTrue(prefersJapanese(["ja-JP", "en"]))
        XCTAssertFalse(prefersJapanese(["en-US", "ja"]))
        XCTAssertFalse(prefersJapanese([]))
    }
    @MainActor func testSkippedCountFollowsLatestScan() {
        let model = Model()
        for count in [2, 0] {
            model.display(Snapshot(date: Date(), rows: [], skipped: count, totalDelta: nil))
            XCTAssertEqual(model.skippedCount, count)
        }
    }
    func testLocalHoursAndOverrides() {
        let expected: [Daylight] = [.night,.morning,.morning,.day,.day,.dusk,.dusk,.night]
        let hours = [4,5,9,10,15,16,18,19]
        for (hour, theme) in zip(hours, expected) {
            XCTAssertEqual(Daylight.resolve("auto", hour: hour), theme)
            XCTAssertEqual(Daylight.resolve("invalid", hour: hour), theme)
            for fixed in Daylight.allCases {
                XCTAssertEqual(Daylight.resolve(fixed.rawValue, hour: hour), fixed)
            }
        }
    }
}

extension DaylightTests {
    func testTrendUsesOnlySharedMeasurements() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let db = try Measurements(file)
        try db.save(["a": 1, "b": 15], at: 1)
        XCTAssertTrue(try db.trend(["a","b"], at: 1).isEmpty)
        try db.save(["a": 5], at: 90000)
        try db.save(["a": 3, "b": 25], at: 180000)
        XCTAssertEqual(try db.trend(["a","b"], at: 180000).map(\.bytes), [1,5,3])
    }
}
