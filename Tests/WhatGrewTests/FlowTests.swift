import SwiftUI
import XCTest

@testable import WhatGrew

final class FlowTests: XCTestCase {
  func testMissingAndCachedTotal() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("history")
    let db = try Measurements(url)
    try db.save(["gone": 10, "live": 2, "unknown": 7], at: 10)
    try db.save(["gone": 0, "live": 4], at: 20)
    for store in [db, try Measurements(url)] {
      XCTAssertEqual(try store.totalDelta(["gone", "live", "unknown"], at: 20), -8)
      XCTAssertNil(try store.totalDelta(["gone", "live"], at: 10))
    }
  }

  @MainActor func testPracticeFlow() async throws {
    var scans = 0
    let model = Model(scanner: { _, _ in
      scans += 1
      throw CancellationError()
    })
    model.tutorial()
    defer { model.skip() }
    let row = try XCTUnwrap(model.rows.first)
    XCTAssertTrue(row.practice)
    model.trash(row)
    for _ in 0..<100 where model.busy { try await Task.sleep(for: .milliseconds(20)) }
    XCTAssertNotNil(model.deadline)
    XCTAssertTrue(model.notice.contains("MB"))
    model.scan()
    XCTAssertFalse(model.busy)
    XCTAssertEqual(scans, 0)
    await model.undo()
    XCTAssertNil(model.deadline)
    XCTAssertEqual(model.step, 2)
    XCTAssertTrue(model.rows.isEmpty)
  }
}

extension FlowTests {
  @MainActor func testWindowAndReceipt() async throws {
    _ = NSApplication.shared
    let model = Model()
    let rules = try Rule.load()
    model.rows = ["uv", "xcode", "codex", "ssh"].compactMap { id in
      rules.first { $0.id == id }.map {
        Row(Sample(rule: $0, bytes: 500_000_000, delta: nil, ticket: nil))
      }
    }
    model.free = 120_000_000_000
    model.tutorial()
    defer { model.skip() }
    let view = NSHostingView(
      rootView: MainView(model: model).background(Color(nsColor: .windowBackgroundColor)))
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 760, height: 540), styleMask: [.titled],
      backing: .buffered, defer: false)
    window.contentView = view
    view.layoutSubtreeIfNeeded()
    XCTAssertEqual(view.bounds.size, CGSize(width: 760, height: 540))
    let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: bitmap)
    let capture = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    let receipt = try Report.png(delta: 1_200_000_000, total: model.total, green: model.green)
    XCTAssertNotNil(NSImage(data: receipt))
    if let dir = ProcessInfo.processInfo.environment["WHATGREW_TEST_OUTPUT"] {
      try capture.write(to: URL(fileURLWithPath: dir).appendingPathComponent("window.png"))
      try receipt.write(to: URL(fileURLWithPath: dir).appendingPathComponent("receipt.png"))
    }
  }
}

extension FlowTests {
  @MainActor func testLocalScanPreview() async throws {
    guard let dir = ProcessInfo.processInfo.environment["WHATGREW_LOCAL_PREVIEW"] else {
      throw XCTSkip("Local scan preview is opt-in")
    }
    _ = NSApplication.shared
    let support = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: support) }
    let model = Model(scanner: { force, changes in
      try await History().scan(force: force, changes: changes, support: support)
    })
    let defaults = UserDefaults.standard
    let previous = defaults.string(forKey: AppLanguage.key)
    defaults.set("ja", forKey: AppLanguage.key)
    defer { defaults.set(previous, forKey: AppLanguage.key) }
    model.scan()
    for _ in 0..<1200 where model.busy { try await Task.sleep(for: .milliseconds(100)) }
    XCTAssertFalse(model.busy)
    XCTAssertNotNil(model.date)
    defer { model.clearPractice() }
    for kind in [DevelopmentItem.Kind.worktree, .xcode, .simulator] {
      let matches = model.development.filter { $0.kind == kind }
      print("Development", kind, matches.count, capacity(matches.reduce(0) { $0 + $1.bytes }))
    }
    let panel = NSHostingView(rootView: DevelopmentView(model: model, theme: .day).background(Color(nsColor: .windowBackgroundColor)))
    panel.frame.size = CGSize(width: 630, height: 490)
    panel.layoutSubtreeIfNeeded()
    let rep = try XCTUnwrap(panel.bitmapImageRepForCachingDisplay(in: panel.bounds))
    panel.cacheDisplay(in: panel.bounds, to: rep)
    try XCTUnwrap(rep.representation(using: .png, properties: [:]))
      .write(to: URL(fileURLWithPath: dir).appendingPathComponent("development.png"))
    for prefix in ["gradle-", "npx", "xcode"] {
      let targets = model.menuTargets.filter { $0.id.hasPrefix(prefix) }
      print("Scan", prefix, targets.count, capacity(targets.reduce(0) { $0 + $1.bytes }))
    }
    let view = NSHostingView(rootView: MainView(model: model).background(Color(nsColor: .windowBackgroundColor)))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 540),
                          styleMask: [.titled], backing: .buffered, defer: false)
    window.contentView = view
    view.layoutSubtreeIfNeeded()
    let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: bitmap)
    try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
      .write(to: URL(fileURLWithPath: dir).appendingPathComponent("scan.png"))
  }
}
