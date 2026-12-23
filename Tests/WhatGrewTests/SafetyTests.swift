import XCTest

@testable import WhatGrew

final class SafetyTests: XCTestCase {
  func testRules() throws {
    let rules = try Rule.load()
    XCTAssertEqual(rules.count, 19)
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

extension SafetyTests {
  func testAdditionalCacheBoundaries() throws {
    let rules = try Rule.load()
    XCTAssertTrue(rules.contains { $0.id == "npx" && $0.path == "~/.npm/_npx" && $0.risk == .green })
    let rule = try XCTUnwrap(Rule.gradle("8.14.6"))
    XCTAssertEqual(rule.path, "~/.gradle/caches/8.14.6/transforms")
    XCTAssertNoThrow(try Rule.validate([rule]))
    for version in ["", ".", "..", "8", "8..1", "8.1/../9", "8.1-beta", "8.1\n"] {
      XCTAssertNil(Rule.gradle(version))
    }
    XCTAssertThrowsError(try Rule.validate([Rule(id: rule.id, name: rule.name,
      path: "~/.gradle/caches/8.14.6", reason: "a", impact: "b", command: "", risk: .green)]))
  }

  func testScanDetectsProtectedEntriesWithoutDroppingSize() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    try Data(repeating: 1, count: 8192).write(to: root.appendingPathComponent("cache"))
    XCTAssertFalse(try XCTUnwrap(DiskUsage.inspect(root)).protected)
    try FileManager.default.createDirectory(at: root.appendingPathComponent(".Git"), withIntermediateDirectories: false)
    let result = try XCTUnwrap(DiskUsage.inspect(root))
    XCTAssertTrue(result.protected)
    XCTAssertGreaterThan(result.bytes, 0)
  }
}

extension SafetyTests {
  func testBlockedCacheIsReviewOnly() throws {
    let rule = try XCTUnwrap(Rule.load().first { $0.id == "xcode" })
    let row = Row(Sample(rule: rule, bytes: 2048, delta: nil, ticket: nil))
    XCTAssertFalse(row.movable)
    XCTAssertEqual(row.risk, .yellow)
    XCTAssertEqual(Breakdown(rows: [row], moved: 0).regenerable, 0)
    XCTAssertEqual(Breakdown(rows: [row], moved: 0).review, 2048)
  }
}

extension SafetyTests {
  func testGradleDiscoveryIgnoresLinkedVersion() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    try fm.createDirectory(at: root.appendingPathComponent("8.1/transforms"), withIntermediateDirectories: true)
    try fm.createSymbolicLink(at: root.appendingPathComponent("8.2"), withDestinationURL: root.appendingPathComponent("8.1"))
    XCTAssertEqual(try Rule.gradleRules(in: root).map(\.path), ["~/.gradle/caches/8.1/transforms"])
  }
}

extension SafetyTests {
  func testOnlyCleanHashDirectoriesCanBeSplitOut() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let clean = String(repeating: "a", count: 16)
    let blocked = String(repeating: "b", count: 16)
    for name in [clean, blocked, "project"] {
      let dir = root.appendingPathComponent(name)
      try fm.createDirectory(at: dir, withIntermediateDirectories: true)
      try Data(repeating: 1, count: 8192).write(to: dir.appendingPathComponent(name == blocked ? ".env" : "data"))
    }
    let result = try XCTUnwrap(DiskUsage.inspect(root, splitLength: 16))
    XCTAssertEqual(Array(result.parts.keys), [clean])
    XCTAssertTrue(result.protected)
    XCTAssertTrue(result.bytes > (result.parts[clean] ?? 0))
    let npx = try XCTUnwrap(Rule.load().first { $0.id == "npx" })
    XCTAssertNil(npx.part("../project"))
    XCTAssertNil(npx.part(String(repeating: "z", count: 16)))
    XCTAssertEqual(npx.part(clean)?.path, "~/.npm/_npx/" + clean)
  }
}

extension SafetyTests {
  func testFinalCheckHandlesEscapesNormalizationAndPathBoundaries() throws {
    let target = URL(fileURLWithPath: "/private/tmp/パスé")
    let names = ["/tmp/パスé", "/TMP/パスÉ/data", "/private/tmp/パスé/data".decomposedStringWithCanonicalMapping,
                 #"/tmp/\xe3\x83\x91\xe3\x82\xb9\xc3\xa9/file"#]
    for name in names {
      XCTAssertThrowsError(try Ticket.checkOpenPaths(target, data: Data("p1\nn\(name)\n".utf8))) {
        XCTAssertEqual($0 as? SafetyError, .busy)
      }
    }
    XCTAssertNoThrow(try Ticket.checkOpenPaths(target, data: Data("p1\nn/tmp/パスé2/data\n".utf8)))
    let literal = URL(fileURLWithPath: #"/tmp/\x41"#)
    XCTAssertThrowsError(try Ticket.checkOpenPaths(literal, data: Data("p1\nn/tmp/\\\\x41\n".utf8))) {
      XCTAssertEqual($0 as? SafetyError, .busy)
    }
    for output in ["", "p1\n", "invalid\n"] {
      XCTAssertThrowsError(try Ticket.checkOpenPaths(target, data: Data(output.utf8)))
    }
  }

  func testFinalCheckRejectsPartialOutputAndTimeout() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let tool = root.appendingPathComponent("fake")
    for script in ["exit 0", "printf 'p1\\nn/other\\n'; exit 1", "exec /bin/sleep 2"] {
      try "#!/bin/sh\n\(script)\n".write(to: tool, atomically: true, encoding: .utf8)
      try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
      XCTAssertThrowsError(try Ticket.finalCheck(root, tool: tool, limit: 0.1))
    }
  }
}

extension SafetyTests {
  func testCombiningMarkCannotHideOpenFileOrProtectedName() throws {
    let target = URL(fileURLWithPath: "/private/tmp/パス")
    for mark in ["\u{3099}", "\u{0301}"] {
      let data = Data("p1\nn/tmp/パス/\(mark)open\n".utf8)
      XCTAssertThrowsError(try Ticket.checkOpenPaths(target, data: data)) {
        XCTAssertEqual($0 as? SafetyError, .busy)
      }
      XCTAssertTrue(Ticket.isProtected(target.appendingPathComponent(".env." + mark + "local")))
      let rule = Rule(id: "custom", name: "Custom", path: "~/.cache/uv/" + mark + "data",
                      reason: "a", impact: "b", command: "", risk: .red)
      let uv = try XCTUnwrap(Rule.load().first { $0.id == "uv" })
      XCTAssertThrowsError(try Rule.validate([uv, rule]))
    }
  }
}
