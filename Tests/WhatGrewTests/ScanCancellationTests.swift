import XCTest
@testable import WhatGrew

final class ScanCancellationTests: XCTestCase {
  func testCancelledScanDoesNotSaveReadingsOrMarker() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let db = try Measurements(dir.appendingPathComponent("history"))
    try db.save(["uv": 42], at: 1)
    let task = Task.detached {
      withUnsafeCurrentTask { $0?.cancel() }
      try db.save(["uv": 10], at: 2)
    }
    do { try await task.value; XCTFail("Saved a cancelled scan") } catch is CancellationError {}
    XCTAssertEqual(try db.latest(before: 2), 1)
    XCTAssertNil(try db.value("uv", at: 2))
  }

  func testCancellationDuringOutputAndAfterEOFWaitsForChild() async throws {
    for script in ["exec 1>&-; exec /bin/sleep 2", "while :; do echo test; done"] {
      let process = Process()
      process.executableURL = URL(fileURLWithPath: "/bin/sh")
      process.arguments = ["-c", script]
      let task = Task.detached { try Command.run(process, limit: 1) }
      for _ in 0..<100 where !process.isRunning { try await Task.sleep(for: .milliseconds(2)) }
      XCTAssertTrue(process.isRunning)
      try await Task.sleep(for: .milliseconds(30))
      let start = Date()
      task.cancel()
      do { _ = try await task.value; XCTFail("Ignored cancellation") }
      catch { XCTAssertTrue(error is CancellationError, "\(error)") }
      XCTAssertFalse(process.isRunning)
      XCTAssertLessThan(Date().timeIntervalSince(start), 0.7)
    }
  }

  func testNonInterruptibleCommandFinishes() async throws {
    let task = Task.detached {
      withUnsafeCurrentTask { $0?.cancel() }
      let process = Process()
      process.executableURL = URL(fileURLWithPath: "/usr/bin/true")
      return try Command.run(process, limit: 1, output: .discard, stopOnTimeout: false).status
    }
    let status = try await task.value
    XCTAssertEqual(status, 0)
  }
}

extension ScanCancellationTests {
  func testCancelDuringComparisonRollsBackMarkerAndHistoryPruning() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let db = try Measurements(dir.appendingPathComponent("history"))
    try db.save(["uv": 42], at: 1)
    let timestamp = 900_000.0
    let task = Task.detached {
      try db.save(["uv": 10], at: timestamp) {
        XCTAssertEqual(try db.latest(before: timestamp), timestamp)
        XCTAssertEqual(try db.value("uv", at: timestamp), 10)
        withUnsafeCurrentTask { $0?.cancel() }
      }
    }
    do { try await task.value; XCTFail("Committed cancelled comparison") } catch is CancellationError {}
    XCTAssertNil(try db.latest(before: timestamp))
    XCTAssertNil(try db.value("uv", at: timestamp))
    XCTAssertEqual(try db.value("uv", at: 1), 42)
  }
}
