import XCTest

@testable import WhatGrew

final class HistoryTests: XCTestCase {
  func testFreshInstallAndExistingHistoryUseTheRightFolder() throws {
    let fm = FileManager.default
    let support = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let legacy = support.appendingPathComponent("Omoi", isDirectory: true)
    let current = support.appendingPathComponent("WhatGrew", isDirectory: true)
    try fm.createDirectory(at: legacy, withIntermediateDirectories: true)
    defer { try? fm.trashItem(at: support, resultingItemURL: nil) }
    XCTAssertEqual(History.dataFolder(in: support), current)
    let filename = "measurements.sqlite"
    try Measurements(legacy.appendingPathComponent(filename)).save(["uv": 120], at: 100)
    let previous = History.dataFolder(in: support)
    XCTAssertEqual(previous, legacy)
    XCTAssertEqual(try Measurements(previous.appendingPathComponent(filename)).value("uv", at: 100), 120)
    try fm.createDirectory(at: current, withIntermediateDirectories: true)
    try Measurements(current.appendingPathComponent(filename)).save(["uv": 211], at: 110)
    XCTAssertEqual(History.dataFolder(in: support), current)
  }

  func testWeeklyWindowAndPersistentCache() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.trashItem(at: folder, resultingItemURL: nil) }
    let url = folder.appendingPathComponent("test.sqlite")
    let day: Double = 86400
    let start = 100 * day
    try Measurements(url).save(["a": 100, "b": 0], at: start)
    let db = try Measurements(url)
    XCTAssertNil(try db.delta("a", bytes: 100, at: start))
    XCTAssertEqual(try db.latest(before: start + 1), start)
    XCTAssertNil(try db.latest(before: start + day))
    try db.save(["a": 120], at: start + day)
    XCTAssertEqual(try db.value("a", at: start + day), 120)
    XCTAssertNil(try db.value("b", at: start + day))
    XCTAssertEqual(try db.delta("b", bytes: 5, at: start + day), 5)
    XCTAssertEqual(try db.delta("a", bytes: 90, at: start + 7 * day), -10)
    XCTAssertEqual(try db.delta("a", bytes: 150, at: start + 7 * day + 1), 30)
    XCTAssertNil(try db.delta("a", bytes: 150, at: start + 9 * day))
  }

  func testLinksAndMissingPaths() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    XCTAssertNil(try DiskUsage.measure(root))
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? fm.trashItem(at: root, resultingItemURL: nil) }
    let file = root.appendingPathComponent(".hidden")
    try Data(repeating: 1, count: 32768).write(to: file)
    try fm.linkItem(at: file, to: root.appendingPathComponent("duplicate"))
    let link = root.appendingPathComponent("loop")
    try fm.createSymbolicLink(at: link, withDestinationURL: root)
    XCTAssertThrowsError(try DiskUsage.measure(link))
    XCTAssertEqual(try DiskUsage.measure(root), try DiskUsage.measure(file))
  }
}
