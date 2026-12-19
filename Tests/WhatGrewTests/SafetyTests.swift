import XCTest

@testable import WhatGrew

final class SafetyTests: XCTestCase {
  func testRules() throws {
    let rules = try Rule.load()
    XCTAssertEqual(rules.count, 18)
    XCTAssertEqual(Set(rules.map(\.risk)), [.green, .yellow, .red])
    for rule in rules where rule.risk != .green {
      XCTAssertThrowsError(try Ticket.capture(rule))
    }
    for path in ["~/.ssh", "~/.claude", "~/.env", "~/.cache/uv/../../.ssh", "~/.codex/skills"] {
      let rule = Rule(
        id: "uv", name: "uv", path: path, reason: "a", impact: "b", command: "", risk: .green)
      XCTAssertThrowsError(try Rule.validate([rule]))
      XCTAssertThrowsError(try Ticket.capture(rule))
    }
    XCTAssertThrowsError(try Rule.validate(rules + rules))
    XCTAssertThrowsError(try JSONDecoder().decode(Rule.self, from: Data("{}".utf8)))
  }

  func testPracticeTrashAndUndo() throws {
    let dummy = try Practice.create()
    let data = try Data(contentsOf: dummy.url)
    XCTAssertGreaterThan(data.count, 2_000_000)
    let receipt = try dummy.ticket.trash()
    XCTAssertFalse(FileManager.default.fileExists(atPath: dummy.url.path))
    try receipt.restore()
    XCTAssertEqual(try Data(contentsOf: dummy.url), data)
    try dummy.finish()
    XCTAssertFalse(FileManager.default.fileExists(atPath: dummy.url.path))
    try dummy.finish()
  }

  func testNeverOverwriteOrTrashReplacement() throws {
    let dummy = try Practice.create()
    let receipt = try dummy.ticket.trash()
    let replacement = Data("keep".utf8)
    try replacement.write(to: dummy.url, options: .withoutOverwriting)
    XCTAssertThrowsError(try receipt.restore())
    XCTAssertThrowsError(try dummy.finish())
    XCTAssertEqual(try Data(contentsOf: dummy.url), replacement)
    try FileManager.default.trashItem(at: dummy.url, resultingItemURL: nil)
  }
}

extension SafetyTests {
  func testBusyAndProtectedContents() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? fm.trashItem(at: root, resultingItemURL: nil) }
    let file = root.appendingPathComponent("data")
    try Data([1]).write(to: file)
    let handle = try FileHandle(forReadingFrom: file)
    XCTAssertThrowsError(try Ticket.checkIdle(root))
    try handle.close()
    XCTAssertNoThrow(try Ticket.checkIdle(root))
    try Data([2]).write(to: root.appendingPathComponent(".env"))
    XCTAssertThrowsError(try Ticket.inspectContents(root))
  }
}
