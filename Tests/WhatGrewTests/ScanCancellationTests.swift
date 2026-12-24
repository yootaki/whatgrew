import SQLite3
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

extension ScanCancellationTests {
  func testCancelWhileCommitWaitsForReaderRollsBack() async throws {
    // 中断のあとも読み取りが続く場合と、待っている10ミリ秒の間に終わる場合。
    for hold in [40, 0] { try await cancelDuringCommit(holdingReaderFor: hold) }
  }

  private func cancelDuringCommit(holdingReaderFor hold: Int) async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("history")
    let db = try Measurements(url)
    try db.save(["uv": 42], at: 1)
    var reader: OpaquePointer?
    XCTAssertEqual(sqlite3_open(url.path, &reader), SQLITE_OK)
    defer { sqlite3_close(reader) }
    XCTAssertEqual(sqlite3_exec(reader, "BEGIN; SELECT * FROM measurements", nil, nil, nil), SQLITE_OK)
    let started = expectation(description: "commit")
    let task = Task.detached {
      try db.save(["uv": 10], at: 2) { started.fulfill() }
    }
    await fulfillment(of: [started], timeout: 1)
    try await Task.sleep(for: .milliseconds(40))
    task.cancel()
    if hold > 0 { try await Task.sleep(for: .milliseconds(hold)) }
    XCTAssertEqual(sqlite3_exec(reader, "ROLLBACK", nil, nil, nil), SQLITE_OK)
    do { try await task.value; XCTFail("Saved a cancelled scan") } catch {}
    XCTAssertEqual(try db.latest(before: 3), 1)
    XCTAssertNil(try db.value("uv", at: 2))
    try db.save(["uv": 7], at: 3)
    XCTAssertEqual(try db.value("uv", at: 3), 7)
  }
}
