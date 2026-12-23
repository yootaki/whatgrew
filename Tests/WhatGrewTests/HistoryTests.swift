import SQLite3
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


final class ScanTests: XCTestCase {
  private let fm = FileManager.default
  private let home = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
    .appendingPathComponent(UUID().uuidString)
  private var support: URL { home.appendingPathComponent("Library/Application Support") }
  private var db: URL { support.appendingPathComponent("WhatGrew/measurements.sqlite") }
  private var cache: URL { home.appendingPathComponent(".cache/uv") }

  override func setUpWithError() throws {
    try fm.createDirectory(at: db.deletingLastPathComponent(), withIntermediateDirectories: true)
    try fm.createDirectory(at: cache, withIntermediateDirectories: true)
    try Data(repeating: 7, count: 8192).write(to: cache.appendingPathComponent("data"))
  }

  override func tearDownWithError() throws {
    try fm.removeItem(at: home)
  }

  private func scan(force: Bool = true) async throws -> Snapshot {
    try await History().scan(force: force, home: home, support: support)
  }

  private func assertMeasured(_ result: Snapshot) throws {
    XCTAssertEqual(result.rows.first { $0.id == "uv" }?.bytes, try DiskUsage.measure(cache))
    XCTAssertTrue(result.rows.allSatisfy { $0.delta == nil })
    XCTAssertNil(result.totalDelta)
    XCTAssertTrue(result.trend.isEmpty)
    XCTAssertTrue(result.historyUnavailable)
  }

  @MainActor func testCorruptHistoryKeepsMeasurementsAndDevelopment() async throws {
    let bad = Data("not a database".utf8)
    try bad.write(to: db)
    let build = home.appendingPathComponent("Library/Developer/Xcode/DerivedData/App-abcdefghijklmnopqrstuvwxyzab/Build")
    let file = build.appendingPathComponent("artifact")
    try fm.createDirectory(at: build, withIntermediateDirectories: true)
    try Data(repeating: 3, count: 8192).write(to: file)
    for url in [file, build] {
      try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-90_000)], ofItemAtPath: url.path)
    }
    let result = try await scan(force: false)
    try assertMeasured(result)
    XCTAssertEqual(result.development.map(\.url.path), [build.path])
    XCTAssertEqual(try Data(contentsOf: db), bad)
    let model = Model()
    model.display(result)
    XCTAssertTrue(model.historyUnavailable)
    model.display(Snapshot(date: Date(), rows: [], skipped: 0, totalDelta: nil))
    XCTAssertFalse(model.historyUnavailable)
  }

  func testLockedHistoryAndFailedSaveRecover() async throws {
    try Measurements(db).save(["uv": 5], at: Date().timeIntervalSince1970 - 60)
    var connection: OpaquePointer?
    XCTAssertEqual(sqlite3_open(db.path, &connection), SQLITE_OK)
    defer { sqlite3_close(connection) }
    for lock in ["EXCLUSIVE", "IMMEDIATE"] {
      XCTAssertEqual(sqlite3_exec(connection, "BEGIN " + lock, nil, nil, nil), SQLITE_OK)
      let start = Date()
      let result = try await scan(force: lock == "IMMEDIATE")
      try assertMeasured(result)
      XCTAssertGreaterThan(Date().timeIntervalSince(start), 0.1)
      XCTAssertLessThan(Date().timeIntervalSince(start), 3)
      XCTAssertEqual(sqlite3_exec(connection, "ROLLBACK", nil, nil, nil), SQLITE_OK)
    }
    let recovered = try await scan()
    XCTAssertFalse(recovered.historyUnavailable)
    XCTAssertEqual(recovered.totalDelta, try XCTUnwrap(DiskUsage.measure(cache)) - 5)
  }

  func testTrendIncludesRemovedCacheAndExcludesProtectedRules() async throws {
    let size = try XCTUnwrap(DiskUsage.measure(cache))
    try Data(repeating: 9, count: 8192).write(to: home.appendingPathComponent(".env"))
    _ = try await scan()
    try fm.removeItem(at: cache)
    for force in [true, false] {
      let result = try await scan(force: force)
      XCTAssertFalse(result.rows.contains { $0.id == "uv" })
      XCTAssertEqual(result.trend.map(\.bytes), [size, 0])
    }
  }

  @MainActor func testSkippedReasonsAreLocalAndSpecific() async throws {
    let link = home.appendingPathComponent("Library/Caches/pip")
    try fm.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
    try fm.createSymbolicLink(at: link, withDestinationURL: cache)
    let broken = home.appendingPathComponent(".npm/_cacache")
    try fm.createDirectory(at: broken.deletingLastPathComponent(), withIntermediateDirectories: true)
    try fm.createSymbolicLink(at: broken, withDestinationURL: home.appendingPathComponent("missing"))
    let model = Model()
    model.display(try await scan())
    XCTAssertEqual(model.skippedCount, 2)
    XCTAssertTrue(model.skippedNotice.contains("npm"))
    XCTAssertTrue(model.skippedNotice.contains("pip"))
    XCTAssertTrue(model.skippedNotice.contains(tr("リンク", "link")))
    XCTAssertFalse(model.skippedNotice.contains(tr("アクセス権", "permissions")))
    try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: cache.path)
    defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cache.path) }
    model.display(try await scan())
    XCTAssertEqual(model.skippedCount, 3)
    XCTAssertTrue(model.skippedNotice.contains("uv"))
    XCTAssertTrue(model.skippedNotice.contains(tr("読み取", "read")))
    XCTAssertFalse(model.skippedNotice.contains(home.path))
    let masked = Report.text(model.rows, masked: true, date: nil, free: nil)
    XCTAssertFalse(masked.contains(home.path))
    XCTAssertFalse(masked.contains(link.path))
  }

  func testUnreadableDeviceMetadataCountsOnce() async throws {
    let device = home.appendingPathComponent("Library/Developer/CoreSimulator/Devices/" + UUID().uuidString)
    try fm.createDirectory(at: device, withIntermediateDirectories: true)
    let file = device.appendingPathComponent("device.plist")
    try Data([1]).write(to: file)
    try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
    let result = try await scan()
    XCTAssertTrue(result.development.isEmpty)
    XCTAssertEqual(result.skipped, 1)
  }

  func testUnreadableDevelopmentRootsCountButMissingAndExcludedDoNot() async throws {
    let dirs = ["worktrees", "dev", "Library/Developer/CoreSimulator/Devices"].map { home.appendingPathComponent($0) }
    for dir in dirs {
      try fm.createDirectory(at: dir, withIntermediateDirectories: true)
      try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: dir.path)
    }
    defer { for dir in dirs { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path) } }
    let result = try await scan()
    XCTAssertEqual(result.skipped, dirs.count)
    for dir in dirs { try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path) }
    try fm.createDirectory(at: dirs[2].appendingPathComponent("not-a-device"), withIntermediateDirectories: true)
    let project = dirs[1].appendingPathComponent("project")
    try fm.createDirectory(at: project, withIntermediateDirectories: true)
    try Data().write(to: project.appendingPathComponent(".claude"))
    let readable = try await scan()
    XCTAssertEqual(readable.skipped, 0)
  }
}

extension ScanTests {
  func testCachedTrendSurvivesMissingAndRecreatedDirectory() async throws {
    _ = try await scan()
    try Data(repeating: 8, count: 16_384).write(to: cache.appendingPathComponent("more"))
    let measured = try await scan()
    XCTAssertEqual(measured.trend.count, 2)
    try fm.removeItem(at: cache)
    for recreated in [false, true] {
      if recreated {
        try fm.createDirectory(at: cache, withIntermediateDirectories: true)
        try Data([1]).write(to: cache.appendingPathComponent("new"))
      }
      let result = try await scan(force: false)
      XCTAssertEqual(result.trend.map(\.bytes), measured.trend.map(\.bytes))
      XCTAssertEqual(result.totalDelta, measured.totalDelta)
      XCTAssertFalse(result.rows.contains { $0.id == "uv" })
      XCTAssertEqual(result.skipped, recreated ? 1 : 0)
    }
  }

  func testMidReadFailureDiscardsAllCachedSizes() async throws {
    _ = try await scan()
    try Data(repeating: 9, count: 32768).write(to: cache.appendingPathComponent("more"))
    var connection: OpaquePointer?
    XCTAssertEqual(sqlite3_open(db.path, &connection), SQLITE_OK)
    defer { sqlite3_close(connection) }
    // uv の古い値を読んだあと、後続の xcode の読み取りだけを失敗させる。
    let sql = """
      ALTER TABLE measurements RENAME TO saved;
      CREATE VIEW measurements AS SELECT key, time,
        CASE WHEN key='xcode' THEN abs(-9223372036854775808) ELSE bytes END AS bytes FROM saved;
      """
    XCTAssertEqual(sqlite3_exec(connection, sql, nil, nil, nil), SQLITE_OK)
    try assertMeasured(try await scan(force: false))
  }
}

extension ScanTests {
  func testSkippedWorktreeRootsIdentifyTheirProjects() async throws {
    let roots = ["Alpha", "Beta"].map { home.appendingPathComponent("dev/" + $0 + "/.claude/worktrees") }
    for dir in roots {
      try fm.createDirectory(at: dir, withIntermediateDirectories: true)
      try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: dir.path)
    }
    defer { for dir in roots { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path) } }
    let names = try await scan().skippedItems.map(\.description)
    XCTAssertEqual(Set(names).count, 2)
    for project in ["Alpha", "Beta"] {
      XCTAssertTrue(names.contains { $0.contains(project + " · worktrees") })
    }
  }
}
