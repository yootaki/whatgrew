import XCTest
@testable import WhatGrew

final class LaunchTests: XCTestCase {
  @MainActor func testScanAloneDoesNotBlockQuit() {
    let model = Model()
    model.busy = true
    XCTAssertFalse(LaunchPolicy.wait(changingFiles: model.changingFiles, deadline: nil))
    model.pauseUndo()
    XCTAssertTrue(LaunchPolicy.wait(changingFiles: model.changingFiles, deadline: nil))
  }

  func testWaitForCleanupAndUndo() {
    let now = Date()
    XCTAssertTrue(LaunchPolicy.wait(changingFiles: true, deadline: nil, now: now))
    XCTAssertTrue(LaunchPolicy.wait(changingFiles: false, deadline: now.addingTimeInterval(1), now: now))
    XCTAssertFalse(LaunchPolicy.wait(changingFiles: false, deadline: now, now: now))
    XCTAssertFalse(LaunchPolicy.wait(changingFiles: false, deadline: nil, now: now))
  }

  func testOnlyOlderSiblingBuilds() {
    let current = URL(fileURLWithPath: "/tmp/build/WhatGrew.app")
    func matches(_ path: String, _ id: String, _ age: Double = 1) -> Bool {
      LaunchPolicy.replaces(current: current, started: Date(timeIntervalSince1970: 10),
        other: URL(fileURLWithPath: path), id: id, launched: Date(timeIntervalSince1970: 10 - age))
    }
    XCTAssertTrue(matches("/tmp/build/Omoi.app", "org.omoiapp.Omoi"))
    XCTAssertFalse(matches("/tmp/build/Omoi.app", "org.other.Something"))
    XCTAssertFalse(matches("/tmp/WhatGrew.app", "org.omoiapp.Omoi"))
    XCTAssertTrue(matches("/tmp/build/Omoi Touch.app", "org.omoiapp.OmoiTouch"))
    XCTAssertTrue(matches(current.path, "org.omoiapp.Omoi"))
    XCTAssertFalse(matches(current.path, "org.omoiapp.Omoi", 0))
    XCTAssertFalse(matches(current.path, "org.omoiapp.Omoi", -1))
    XCTAssertFalse(matches("/tmp/Omoi.app", "org.omoiapp.Omoi"))
    XCTAssertFalse(matches(current.path, "org.omoiapp.OmoiMax"))
    XCTAssertFalse(matches("/tmp/build/Other.app", "org.omoiapp.Omoi"))
  }
}

extension LaunchTests {
  @MainActor private func movedPractice() async throws -> (Model, Practice) {
    let file = try Practice.create()
    let model = Model()
    model.rows = [Row(dummy: file)]
    model.trash(try XCTUnwrap(model.rows.first))
    for _ in 0..<200 where model.busy { try await Task.sleep(for: .milliseconds(10)) }
    XCTAssertNotNil(model.deadline)
    XCTAssertFalse(FileManager.default.fileExists(atPath: file.url.path))
    return (model, file)
  }

  @MainActor func testDoubleUndoAndQuitDuringRestore() async throws {
    let (model, file) = try await movedPractice()
    defer { try? file.finish() }
    var second: Task<Void, Never>?
    var states = [Bool]()
    let observation = model.$busy.dropFirst().sink { busy in
      states.append(busy)
      guard busy, second == nil else { return }
      XCTAssertTrue(LaunchPolicy.wait(changingFiles: model.changingFiles, deadline: nil))
      second = Task { @MainActor in
        XCTAssertTrue(model.busy)
        await model.undo()
      }
    }
    await model.undo()
    await second?.value
    observation.cancel()
    XCTAssertEqual(states, [true, false])
    XCTAssertTrue(FileManager.default.fileExists(atPath: file.url.path))
    XCTAssertFalse(LaunchPolicy.wait(changingFiles: model.changingFiles, deadline: model.deadline))
    XCTAssertNil(model.deadline)
  }

  @MainActor func testExpiredUndoDoesNotRestore() async throws {
    let (model, file) = try await movedPractice()
    defer { try? file.finish() }
    let until = try XCTUnwrap(model.deadline)
    try await Task.sleep(for: .seconds(max(0, until.timeIntervalSinceNow) + 0.05))
    await model.undo()
    XCTAssertFalse(FileManager.default.fileExists(atPath: file.url.path))
    XCTAssertNil(model.deadline)
    XCTAssertNil(model.restoredDeadline)
    XCTAssertEqual(model.undoBytes, 0)
  }
}
