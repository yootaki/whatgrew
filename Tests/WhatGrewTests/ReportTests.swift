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
        "unlink", "shred", "2. protected_items", tr("3. 実行前", "3. Before"), tr("4. 黄", "4. For yellow"), "schema_version: 2",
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

extension ReportTests {
  func testLocalOnlyCachesStayOutOfLogs() throws {
    let npm = try XCTUnwrap(Rule.load().first { $0.id == "npx" })
    let gradle = try XCTUnwrap(Rule.gradle("8.1"))
    for rule in [npm, gradle, try XCTUnwrap(npm.part(String(repeating: "a", count: 16))),
                 try XCTUnwrap(gradle.part(String(repeating: "b", count: 32)))] {
      let row = Row(Sample(rule: rule, bytes: 123, delta: nil, ticket: nil))
      for masked in [true, false] {
        XCTAssertFalse(Report.text([row], masked: masked, date: nil, free: nil).contains(row.name))
      }
    }
  }
}

extension ReportTests {
  func testBlockedCachesAreProtectedInReports() throws {
    let rules = try Rule.load()
    for id in ["npm", "pip", "uv", "yarn", "xcode"] {
      let rule = try XCTUnwrap(rules.first { $0.id == id })
      let row = Row(Sample(rule: rule, bytes: 100, delta: nil, ticket: nil))
      XCTAssertEqual(row.risk, .yellow)
      for masked in [false, true] {
        let report = Report.text([row], masked: masked, date: nil, free: nil)
        let protected = try XCTUnwrap(report.components(separatedBy: "protected_items:").last)
        XCTAssertTrue(report.contains("\nitems: []\n"))
        XCTAssertTrue(protected.contains("risk: red"))
        XCTAssertTrue(protected.contains(row.statusText))
        XCTAssertTrue(protected.contains("command: \"\""))
        if !rule.command.isEmpty { XCTAssertFalse(report.contains(rule.command)) }
      }
    }
  }
}

extension ReportTests {
  func testEligibleAndReviewCommandsRemainAvailable() throws {
    let rules = try Rule.load()
    let file = try Practice.create()
    defer { try? file.finish() }
    for id in ["pip", "codex"] {
      let rule = try XCTUnwrap(rules.first { $0.id == id })
      let row = Row(Sample(rule: rule, bytes: 100, delta: nil, ticket: id == "pip" ? file.ticket : nil))
      let report = Report.text([row], masked: true, date: nil, free: nil)
      XCTAssertTrue(report.contains("command: \"\(rule.command)\""))
      XCTAssertTrue(report.contains("protected_items: []"))
    }
  }
}
