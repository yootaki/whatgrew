import XCTest

@testable import WhatGrew

final class ReportTests: XCTestCase {
  func testModes() throws {
    let rows = try Rule.load().map { Row(Sample(rule: $0, bytes: 90, delta: 12, ticket: nil)) }
    for masked in [true, false] {
      let log = Report.text(rows, masked: masked, date: nil, free: 43)
      XCTAssertTrue(log.contains("WhatGrew / macOS"))
      XCTAssertTrue(log.hasPrefix("1. `rm" + " -rf`"))
      for marker in [
        "unlink", "shred", "2. protected_items", "3. 実行前", "4. 黄", "schema_version: 2",
        "protected_items:", masked ? "path_mode: \"masked\"" : "path_mode: \"full_path\"",
      ] {
        XCTAssertTrue(log.contains(marker), marker)
      }
      XCTAssertEqual(log.contains(FileManager.default.homeDirectoryForCurrentUser.path), !masked)
      XCTAssertTrue(
        log.components(separatedBy: "protected_items:").last!.contains(".ssh") || masked)
    }
  }
}
