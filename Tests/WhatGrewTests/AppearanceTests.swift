import SwiftUI
import XCTest

@testable import WhatGrew

final class AppearanceTests: XCTestCase {
  func testMenuDismissesSelectionAndBlocksNewActionsAfterUndo() {
    let now = Date()
    let end = now.addingTimeInterval(15)
    var mode = MenuMode.choosing
    mode.update(previous: nil, deadline: end, restored: false, now: now)
    XCTAssertEqual(mode, .summary)
    mode = .choosing
    mode.update(previous: end, deadline: nil, restored: true, now: now)
    XCTAssertEqual(mode, .restored)
    XCTAssertNotNil(mode.confirmation)
    mode.update(previous: end, deadline: nil, restored: false, now: end)
    XCTAssertEqual(mode, .expired)
    XCTAssertNotNil(mode.confirmation)
    mode.update(previous: end, deadline: nil, restored: false, now: now)
    XCTAssertEqual(mode, .summary)
    XCTAssertNil(mode.confirmation)
  }

  func testSmallChangesKeepTheirSignAndMagnitude() {
    XCTAssertEqual(growth(nil), tr("計測中", "Scanning"))
    XCTAssertEqual(growth(-100), "−100 B")
    XCTAssertEqual(growth(4_200_000), "+4.2 MB")
    XCTAssertEqual(growth(120_000_000), "+0.1 GB")
    XCTAssertEqual(growth(-200_000_000), "−0.2 GB")
    XCTAssertEqual(growth(0), "0.0 GB")
  }

  @MainActor func testRepeatPracticeAfterUndoExpires() throws {
    let model = Model()
    model.step = 1
    model.deadline = .distantFuture
    XCTAssertFalse(model.needsPracticeRestart)
    model.deadline = nil
    XCTAssertTrue(model.needsPracticeRestart)
    try capture(MainView(model: model), name: "practice-expired", dark: true, width: 760)
    model.tutorial()
    defer { model.skip() }
    XCTAssertTrue(model.rows.first?.practice == true)
    XCTAssertFalse(model.needsPracticeRestart)
    model.togglePractice()
    XCTAssertFalse(model.needsPracticeRestart)
  }

  @MainActor func testPopoverRankingWithMissingAndProtectedItems() throws {
    let model = Model()
    let rules = try Rule.load()
    func sample(_ id: String, _ bytes: Int64, _ delta: Int64?) throws -> Sample {
      Sample(
        rule: try XCTUnwrap(rules.first { $0.id == id }), bytes: bytes, delta: delta, ticket: nil)
    }
    let samples = try [
      sample("uv", 110_000_000, -100), sample("env", 200_000_000, nil),
      sample("codex", 60_000_000, 0),
    ]
    model.display(Snapshot(date: Date(), rows: samples, skipped: 0, totalDelta: -100))
    let fallback = Popover.ranked(model.rows, byGrowth: true)
    XCTAssertFalse(fallback.byGrowth)
    XCTAssertEqual(fallback.rows.map(\.id), ["env", "uv", "codex"])
    XCTAssertEqual(fallback.rows.first?.risk, .red)
    try capture(Popover(model: model) {}, name: "protected", dark: true, width: 320)
    let practice = try Practice.create()
    defer { try? practice.finish() }
    let items = model.rows + [Row(dummy: practice), Row(try sample("pip", 10_000, 100))]
    XCTAssertEqual(Popover.ranked(items, byGrowth: true).rows.map(\.id), ["pip"])
    XCTAssertFalse(Popover.ranked([Row(samples[1])], byGrowth: true).byGrowth)
    XCTAssertTrue(Popover.ranked([Row(dummy: practice)], byGrowth: false).rows.isEmpty)
  }

  @MainActor func testHistoryUnavailableSurfaces() throws {
    let model = Model()
    let rule = try XCTUnwrap(Rule.load().first { $0.id == "ollama" })
    let sample = Sample(rule: rule, bytes: 2_300_000_000, delta: nil, ticket: nil)
    model.display(Snapshot(date: Date(), rows: [sample], skipped: 0, totalDelta: nil, historyUnavailable: true))
    try capture(Popover(model: model) {}, name: "history-menu", dark: false, width: 320)
    try capture(MainView(model: model), name: "history-main", dark: false, width: 760)
  }

  @MainActor func testLightAndDarkSurfaces() throws {
    _ = NSApplication.shared
    let model = Model()
    let rules = try Rule.load()
    let fixture = try Practice.create()
    defer { try? fixture.finish() }
    let entries: [(String, Int64, Int64)] = [
      ("xcode", 4_800, 2_400), ("uv", 2_300, 1_300), ("npm", 600, 300),
      ("ollama", 3_500, 700), ("codex", 700, 500), ("cursor", 500, 0), ("ssh", 1, 0),
    ]
    let samples = try entries.map { id, total, delta in
      let rule = try XCTUnwrap(rules.first { $0.id == id })
      return Sample(
        rule: rule, bytes: total * 1_000_000, delta: delta * 1_000_000,
        ticket: rule.risk == .green ? fixture.ticket : nil)
    }
    model.display(Snapshot(date: Date().addingTimeInterval(-10), rows: samples, skipped: 0, totalDelta: 5_200_000_000))
    XCTAssertEqual(
      Popover.ranked(model.rows, byGrowth: true).rows.map(\.id), ["xcode", "uv", "ollama"])
    XCTAssertEqual(
      Popover.ranked(model.rows, byGrowth: false).rows.map(\.id), ["xcode", "ollama", "uv"])
    model.free = 128_000_000_000
    XCTAssertEqual(model.total, 12_400_000_000)
    XCTAssertEqual(model.delta, 5_200_000_000)
    for dark in [false, true] {
      let style = dark ? "dark" : "light"
      try capture(Popover(model: model) {}, name: "popover-" + style, dark: dark, width: 320)
      try capture(Popover(model: model, open: {}, mode: .consulting),
                  name: "consult-" + style, dark: dark, width: 320)
      try capture(MainView(model: model), name: "main-" + style, dark: dark, width: 760)
    }
    let suite = UUID().uuidString
    let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { prefs.removePersistentDomain(forName: suite) }
    let points = [72, 81, 83, 95, 98, 109, 124].enumerated().map { i, amount in
      TrendPoint(date: Date().addingTimeInterval(Double(i - 6) * 86400), bytes: Int64(amount) * 100_000_000)
    }
    model.display(Snapshot(date: Date().addingTimeInterval(-10), rows: samples, skipped: 0, totalDelta: 5_200_000_000, trend: points))
    for theme in Daylight.allCases {
      prefs.set(theme.rawValue, forKey: "daylightTheme")
      try capture(Popover(model: model) {}.defaultAppStorage(prefs), name: theme.rawValue,
                  dark: theme.scheme == .light, width: 320)
    }
    let issued = Date().addingTimeInterval(-5)
    let plan = try XCTUnwrap(model.dailyPlan(now: issued).plan)
    XCTAssertEqual(model.presentReview(plan.id, ids: ["uv", "npm"], now: issued), .reviewing)
    for dark in [false, true] {
      try capture(Popover(model: model) {}, name: dark ? "agent-dark" : "agent-light",
                  dark: dark, width: 320)
    }
    model.cancelReview()
    model.step = 2
    try capture(MainView(model: model), name: "lesson-copy", dark: false, width: 760)
    model.step = 1
    model.real = true
    try capture(Popover(model: model) {}, name: "menu-lesson", dark: true, width: 320)
  }

  @MainActor func testReopenedMenuKeepsUndoUntilOriginalDeadline() async throws {
    let file = try Practice.create()
    defer { try? file.finish() }
    let model = Model()
    let rules = try Rule.load()
    let samples = try ["uv", "ollama", "codex", "ssh"].map { id in
      let rule = try XCTUnwrap(rules.first { $0.id == id })
      return Sample(
        rule: rule, bytes: rule.risk == .green ? 4_194_304 : 900_000_000, delta: nil,
        ticket: rule.risk == .green ? file.ticket : nil)
    }
    model.display(Snapshot(date: Date(), rows: samples, skipped: 0, totalDelta: nil))
    model.trashFromMenu(model.menuTargets)
    for _ in 0..<200 where model.busy { try await Task.sleep(for: .milliseconds(10)) }
    let deadline = try XCTUnwrap(model.deadline)
    model.beat = nil
    try capture(Popover(model: model) {}, name: "menu-undo", dark: true, width: 320)
    try capture(Popover(model: model) {}, name: "menu-reopened", dark: false, width: 320)
    XCTAssertEqual(model.deadline, deadline)
    XCTAssertEqual(model.undoBytes, 4_194_304)
    await model.undo()
    XCTAssertTrue(FileManager.default.fileExists(atPath: file.url.path))
    XCTAssertNil(model.deadline)
    XCTAssertEqual(model.movedBytes, 0)
  }

  @MainActor private func capture<V: View>(_ content: V, name: String, dark: Bool, width: CGFloat)
    throws
  {
    let view = NSHostingView(rootView: content.background(Color(nsColor: .windowBackgroundColor)))
    view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    let window = NSWindow(
      contentRect: NSRect(origin: .zero, size: view.fittingSize),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.contentView = view
    view.layoutSubtreeIfNeeded()
    XCTAssertEqual(view.bounds.width, width, accuracy: 0.5)
    if width == 760 { XCTAssertEqual(view.bounds.height, 540, accuracy: 0.5) }
    guard let output = ProcessInfo.processInfo.environment["WHATGREW_TEST_OUTPUT"] else { return }
    let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: bitmap)
    let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    try data.write(to: URL(fileURLWithPath: output).appendingPathComponent(name + ".png"))
  }
}
