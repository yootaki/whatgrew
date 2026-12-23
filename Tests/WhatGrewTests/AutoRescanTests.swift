import XCTest
@testable import WhatGrew

@MainActor final class AutoRescanTests: XCTestCase {
  private var instant = Date()
  private var requests: [Bool] = []
  private var updates = 0
  private var announcements = [String]()
  private var suspended: CheckedContinuation<Void, Never>?
  private var fail = false

  private func sample(_ id: String, _ bytes: Int64, _ file: Practice? = nil) throws -> Sample {
    Sample(rule: try XCTUnwrap(Rule.load().first { $0.id == id }), bytes: bytes, delta: 1, ticket: file?.ticket)
  }

  private func fixture(pause: Bool = false, movable: Practice? = nil) -> Model {
    let model = Model(now: { self.instant }, scanner: { force, _ in
      self.requests.append(force)
      if pause && self.requests.count == 1 {
        await withCheckedContinuation { self.suspended = $0 }
      }
      if self.fail { throw SafetyError.unsafe }
      return Snapshot(date: self.instant, rows: try [self.sample("npm", 100, movable), self.sample("uv", 5, movable),
        self.sample("pip", 200, movable), self.sample("ssh", 2)], skipped: 1, totalDelta: 15,
        trend: [TrendPoint(date: self.instant, bytes: 305)], skippedItems: [.folder("Test", .git)])
    })
    model.onUpdate = { self.updates += 1 }
    model.announce = { self.announcements.append($0) }
    return model
  }

  private func settle(_ model: Model) async throws {
    for _ in 0..<500 where model.busy || model.autoScanning {
      try await Task.sleep(for: .milliseconds(10))
    }
    XCTAssertFalse(model.busy || model.autoScanning)
  }

  private func waitForScan() async throws {
    for _ in 0..<100 where suspended == nil { try await Task.sleep(for: .milliseconds(2)) }
    XCTAssertNotNil(suspended)
  }

  func testLastDeadlineOnlyAndStableOrder() async throws {
    let a = try Practice.create(), b = try Practice.create()
    defer { a.discard(); b.discard() }
    let file = try Practice.create()
    defer { file.discard() }
    let model = fixture(movable: file)
    model.rows = try [sample("yarn", 2, a), sample("npx", 1, b), sample("uv", 100, file),
                      sample("npm", 50, file)].map(Row.init)
    model.trash(model.rows[0])
    try await settle(model)
    instant.addTimeInterval(4)
    model.trash(model.rows[0])
    try await settle(model)
    instant.addTimeInterval(11)
    model.checkExpiry()
    XCTAssertNotNil(model.deadline)
    XCTAssertFalse(model.autoScanning)
    instant.addTimeInterval(4)
    announcements = []
    model.checkExpiry()
    model.checkExpiry()
    try await settle(model)
    XCTAssertEqual(requests, [true])
    XCTAssertEqual(updates, 1)
    XCTAssertEqual(model.rows.map(\.id), ["uv", "npm", "pip", "ssh"])
    XCTAssertEqual(model.trend.last?.bytes, 305)
    XCTAssertEqual(model.skippedCount, 1)
    XCTAssertTrue(announcements.isEmpty)
    model.checkExpiry()
    XCTAssertFalse(model.autoScanning)
  }

  func testPracticeUndoAndFailedMoveDoNotSchedule() async throws {
    let file = try Practice.create()
    defer { file.discard() }
    let model = fixture()
    model.rows = [Row(try sample("uv", 20, file))]
    model.trashAll()
    try await settle(model)
    await model.undo()
    instant.addTimeInterval(20)
    model.checkExpiry()
    model.rows = [Row(dummy: file)]
    model.trash(model.rows[0])
    try await settle(model)
    instant.addTimeInterval(20)
    model.checkExpiry()
    model.rows = [Row(try sample("uv", 20, file))]
    model.trashAll()
    try await settle(model)
    XCTAssertNil(model.deadline)
    XCTAssertTrue(requests.isEmpty)
  }

  func testMoveWaitsForCancelledScanAndRejectsConcurrentActions() async throws {
    let file = try Practice.create()
    defer { file.discard() }
    let model = fixture(pause: true)
    model.rows = [Row(try sample("uv", 20, file))]
    model.requestRescan()
    try await waitForScan()
    XCTAssertTrue(model.canScan && model.canCleanDevelopment)
    XCTAssertFalse(model.scanning || model.changingFiles)
    XCTAssertEqual(model.total, 20)
    model.refresh(force: false)
    model.trashAll()
    XCTAssertTrue(model.busy && model.changingFiles)
    await model.undo()
    model.trashAll()
    model.scan()
    instant.addTimeInterval(60)
    XCTAssertTrue(FileManager.default.fileExists(atPath: file.url.path))
    XCTAssertNil(model.deadline)
    suspended?.resume()
    try await settle(model)
    XCTAssertNil(model.date)
    XCTAssertFalse(model.scanFailed)
    XCTAssertEqual(model.deadline, instant.addingTimeInterval(15))
    XCTAssertEqual(requests, [true])
    await model.undo()
    try await settle(model)
    XCTAssertEqual(requests, [true, true])
    XCTAssertEqual(updates, 1)
    XCTAssertTrue(FileManager.default.fileExists(atPath: file.url.path))
  }

  func testReviewAndTutorialDeferRescanUntilDismissed() async throws {
    let file = try Practice.create()
    defer { file.discard() }
    let model = fixture(pause: true)
    model.date = instant
    model.rows = [Row(try sample("uv", 20, file))]
    model.requestRescan()
    try await waitForScan()
    let plan = try XCTUnwrap(model.dailyPlan(now: instant).plan)
    suspended?.resume()
    try await settle(model)
    XCTAssertEqual(model.presentReview(plan.id, ids: ["uv"], now: instant), .reviewing)
    instant.addTimeInterval(2)
    XCTAssertTrue(model.canApprove(try XCTUnwrap(model.agentReview), now: instant))
    instant.addTimeInterval(600)
    model.checkExpiry()
    XCTAssertFalse(model.autoScanning)
    XCTAssertFalse(model.canApprove(try XCTUnwrap(model.agentReview), now: instant))
    model.cancelReview()
    try await settle(model)
    XCTAssertEqual(updates, 1)
    model.step = 1
    model.requestRescan()
    XCTAssertFalse(model.autoScanning)
    model.skip()
    try await settle(model)
    XCTAssertEqual(updates, 2)
  }

  func testQuitCancellationAndFailureDoNotOverwritePreviousResult() async throws {
    let model = fixture(pause: true)
    model.date = instant
    model.rows = [Row(try sample("uv", 20))]
    model.requestRescan()
    try await waitForScan()
    model.setTerminating(true)
    suspended?.resume()
    try await settle(model)
    model.checkExpiry()
    XCTAssertFalse(model.autoScanning)
    XCTAssertFalse(model.scanFailed)
    fail = true
    model.setTerminating(false)
    try await settle(model)
    XCTAssertTrue(model.scanFailed)
    XCTAssertEqual(model.total, 20)
    XCTAssertEqual(announcements, [model.scanFailureNotice])
    model.checkExpiry()
    XCTAssertFalse(model.autoScanning)
  }
}

extension AutoRescanTests {
  func testManualScanTakesOverAndSortsNormally() async throws {
    let file = try Practice.create()
    defer { file.discard() }
    let model = fixture(pause: true, movable: file)
    model.rows = try [sample("uv", 100, file), sample("npm", 50, file)].map(Row.init)
    model.requestRescan()
    try await waitForScan()
    model.scan()
    XCTAssertTrue(model.scanning)
    model.scan()
    XCTAssertEqual(requests, [true])
    model.step = 2
    suspended?.resume()
    try await settle(model)
    model.skip()
    XCTAssertEqual(requests, [true, true])
    XCTAssertEqual(updates, 1)
    XCTAssertEqual(model.rows.map(\.id), ["pip", "npm", "uv", "ssh"])
    XCTAssertEqual(announcements, [model.skippedNotice])
    XCTAssertFalse(model.autoScanning)
  }

  func testPlanExpiryWithoutReviewResumesAndNewPlanIsProtected() async throws {
    let file = try Practice.create()
    defer { file.discard() }
    let model = fixture()
    model.rows = [Row(try sample("uv", 20, file))]
    model.date = instant
    let first = try XCTUnwrap(model.dailyPlan(now: instant).plan)
    model.requestRescan()
    XCTAssertFalse(model.autoScanning)
    instant.addTimeInterval(350)
    let next = try XCTUnwrap(model.dailyPlan(now: instant).plan)
    XCTAssertNotEqual(next.id, first.id)
    instant = first.expiresAt
    model.checkExpiry()
    XCTAssertFalse(model.autoScanning)
    instant = next.expiresAt
    model.checkExpiry()
    try await settle(model)
    XCTAssertEqual(updates, 1)
  }

  // 予約された待ち時間を記録し、テストが実時間の経過を進める。
  private final class Timers {
    var delays = [TimeInterval]()
    var waiting = [CheckedContinuation<Void, Never>]()
    func finish(_ index: Int) async throws {
      for _ in 0..<100 where waiting.count <= index { try await Task.sleep(for: .milliseconds(2)) }
      waiting[index].resume()
      try await Task.sleep(for: .milliseconds(30))
    }
  }

  func testClockGoingBackKeepsEachUndoPeriod() async throws {
    let a = try Practice.create(), b = try Practice.create()
    defer { a.discard(); b.discard() }
    let timers = Timers()
    let model = Model(now: { self.instant }, wait: { delay in
      await withCheckedContinuation { timers.delays.append(delay); timers.waiting.append($0) }
    }, scanner: fixture().scanner)
    model.announce = { _ in }
    model.rows = try [sample("uv", 20, a), sample("npm", 5, b)].map(Row.init)
    model.trash(model.rows[0])
    try await settle(model)
    instant.addTimeInterval(4 - 3600)
    model.trash(model.rows[0])
    try await settle(model)
    for _ in 0..<100 where timers.waiting.count < 3 { try await Task.sleep(for: .milliseconds(2)) }
    XCTAssertEqual(timers.delays, [15, 15, 15])
    let latest = try XCTUnwrap(model.deadline)
    // 延長前の予約は無効。1件目の期限が終わっても、2件目は取り消せる。
    try await timers.finish(0)
    XCTAssertEqual(model.undoBytes, 5)
    try await timers.finish(1)
    XCTAssertEqual(model.deadline, latest)
    XCTAssertFalse(model.autoScanning)
    XCTAssertTrue(requests.isEmpty)
    try await timers.finish(2)
    try await settle(model)
    XCTAssertNil(model.deadline)
    XCTAssertEqual(requests, [true])
  }

  func testBulkMoveRejectsItemsThatChangedAfterDisplay() async throws {
    let a = try Practice.create(), b = try Practice.create()
    defer { a.discard(); b.discard() }
    let model = fixture()
    model.rows = [Row(try sample("uv", 20, a))]
    let displayed = model.menuTargets
    model.rows = try [sample("uv", 20, a), sample("npm", 5, b)].map(Row.init)
    model.rows[0] = Row(try sample("uv", 30, a))
    model.trashAll(displayed)
    XCTAssertFalse(model.busy)
    XCTAssertTrue(FileManager.default.fileExists(atPath: a.url.path))
    let ticket = displayed[0].ticket
    XCTAssertFalse(MainView.selectionReplaced(model.rows, selected: "uv", ticket: ticket))
    XCTAssertFalse(MainView.selectionReplaced([], selected: "uv", ticket: ticket))
    XCTAssertTrue(MainView.selectionReplaced([Row(try sample("uv", 20, b))], selected: "uv", ticket: ticket))
  }

  func testCachedResultKeepsPendingRescan() async throws {
    var cached = true
    let model = Model(scanner: { force, _ in
      self.requests.append(force)
      return Snapshot(date: self.instant, rows: [], skipped: 0, totalDelta: 0, fromCache: cached && !force)
    })
    model.announce = { _ in }
    model.step = 1
    model.requestRescan()
    model.refresh(force: false)
    try await settle(model)
    XCTAssertEqual(requests, [false])
    XCTAssertTrue(model.rescanPending)
    cached = false
    model.refresh(force: false)
    try await settle(model)
    XCTAssertFalse(model.rescanPending)
    XCTAssertEqual(requests, [false, false])
  }

  func testPartialRestoreOnlyRemeasuresUnrestoredEntries() async throws {
    let a = try Practice.create(), b = try Practice.create()
    defer { a.discard(); b.discard() }
    let model = fixture()
    model.rows = try [sample("uv", 100, a), sample("npm", 50, b)].map(Row.init)
    model.trashAll()
    try await settle(model)
    try Data([7]).write(to: b.url, options: .withoutOverwriting)
    defer { try? FileManager.default.removeItem(at: b.url) }
    await model.undo()
    XCTAssertEqual(model.undoBytes, 50)
    XCTAssertTrue(requests.isEmpty)
    instant.addTimeInterval(15)
    model.checkExpiry()
    try await settle(model)
    XCTAssertEqual(requests, [true])
    XCTAssertTrue(FileManager.default.fileExists(atPath: a.url.path))
    XCTAssertEqual(try Data(contentsOf: b.url), Data([7]))
  }

  func testSimulatorSuccessFailureAndOverlapWithMove() async throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: home) }
    let id = UUID().uuidString
    let device = home.appendingPathComponent("Library/Developer/CoreSimulator/Devices/" + id)
    try fm.createDirectory(at: device, withIntermediateDirectories: true)
    let props: [String: Any] = ["UDID": id, "name": "Test", "state": 1, "isDeleted": false,
                                "isEphemeral": false, "lastUsedAt": instant.addingTimeInterval(-90_000)]
    try PropertyListSerialization.data(fromPropertyList: props, format: .xml, options: 0)
      .write(to: device.appendingPathComponent("device.plist"))
    let item = try XCTUnwrap(Discovery.scan(home: home).first)
    let file = try Practice.create()
    defer { file.discard() }
    var deleted = false
    var allow = false
    var calls = 0
    let control = SimulatorControl { args in
      calls += 1
      guard allow else { throw SimulatorControl.Failure.failed }
      if args.first == "delete" { deleted = true; return Data() }
      let devices = deleted ? [] : [["udid": id, "state": "Shutdown", "name": "Test"]]
      return try JSONSerialization.data(withJSONObject: ["devices": ["runtime": devices]])
    }
    let model = Model(home: home, simulators: control, scanner: fixture(pause: true).scanner)
    model.announce = { _ in }
    model.display(Snapshot(date: instant, rows: [try sample("uv", 10, file)], skipped: 0,
                           totalDelta: 10, development: [item]))
    model.deleteSimulator(item)
    try await settle(model)
    XCTAssertTrue(requests.isEmpty)
    XCTAssertEqual(calls, 1)
    allow = true
    model.requestRescan()
    try await waitForScan()
    model.trashAll()
    model.deleteSimulator(item)
    XCTAssertEqual(calls, 1)
    suspended?.resume()
    try await settle(model)
    XCTAssertEqual(calls, 1)
    await model.undo()
    try await settle(model)
    XCTAssertEqual(requests, [true, true])
    model.display(Snapshot(date: instant, rows: [], skipped: 0, totalDelta: 10, development: [item]))
    model.deleteSimulator(item)
    try await settle(model)
    XCTAssertTrue(deleted)
    XCTAssertEqual(calls, 4)
    XCTAssertNil(model.deadline)
    XCTAssertEqual(requests, [true, true, true])
  }
}

#if DEBUG
extension AutoRescanTests {
  func testScanReleasesOpenFileBeforeRealUsageCheckAndSavesZero() async throws {
    let fm = FileManager.default
    let home = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent(".build")
      .appendingPathComponent("whatgrew-test-" + UUID().uuidString)
    defer { try? fm.removeItem(at: home) }
    let support = home.appendingPathComponent("Support")
    let rule = try XCTUnwrap(Rule.load().first { $0.id == "uv" })
    let dir = rule.url(in: home), file = dir.appendingPathComponent("test")
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    try Data(repeating: 42, count: 16384).write(to: file)
    let history = History()
    let baseline = try await history.scan(force: true, home: home, support: support)
    let size = try XCTUnwrap(baseline.rows.first { $0.id == "uv" }?.bytes)
    let model = Model(home: home, now: { self.instant }, scanner: { force, changes in
      self.requests.append(force)
      if self.requests.count == 1 {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        await withCheckedContinuation { self.suspended = $0 }
        return baseline
      }
      return try await history.scan(force: force, changes: changes, home: home, support: support)
    })
    model.announce = { _ in }
    model.rows = [Row(Sample(rule: rule, bytes: size, delta: nil, ticket: try Ticket.captureCache(rule, in: home)))]
    model.requestRescan()
    try await waitForScan()
    model.trashAll()
    XCTAssertTrue(model.changingFiles)
    suspended?.resume()
    try await settle(model)
    XCTAssertFalse(fm.fileExists(atPath: dir.path))
    XCTAssertNil(model.date)
    instant.addTimeInterval(15)
    model.checkExpiry()
    try await settle(model)
    XCTAssertEqual(requests, [true, true])
    XCTAssertEqual(model.trend.map(\.bytes), [size, 0])
    let db = try Measurements(History.dataFolder(in: support).appendingPathComponent("measurements.sqlite"))
    let stamp = try XCTUnwrap(model.date?.timeIntervalSince1970)
    XCTAssertEqual(try db.latest(before: stamp), stamp)
    XCTAssertEqual(try db.value("uv", at: stamp), 0)
  }
}
#endif
