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
