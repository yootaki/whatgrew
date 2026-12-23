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
    XCTAssertEqual(growth(nil), tr("次回から表示", "From next scan"))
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

extension AppearanceTests {
  @MainActor func testUsabilitySurfaces() async throws {
    _ = NSApplication.shared
    let model = Model()
    model.announce = { _ in }
    let fixture = try Practice.create()
    defer { try? fixture.finish() }
    let rules = try Rule.load()
    func rule(_ id: String) throws -> Rule { try XCTUnwrap(rules.first { $0.id == id }) }
    let samples = try ["xcode", "npm", "ollama"].map { id in
      Sample(rule: try rule(id), bytes: id == "xcode" ? 2_300_000_000 : 400_000_000,
             delta: nil, ticket: id == "ollama" ? nil : fixture.ticket)
    }
    let issues: [ScanSkip] = [.folder("Atlas · build", .unreadable), .folder("Beacon · build", .unreadable)]
    let date = Date()
    let baseline = Snapshot(date: date, rows: samples, skipped: 0, totalDelta: nil)
    model.display(baseline)
    model.free = 48_200_000_000
    try capture(Popover(model: model) {}, name: "menu-first", dark: false, width: 320)
    try capture(MainView(model: model), name: "main-first", dark: false, width: 760)
    if let output = ProcessInfo.processInfo.environment["WHATGREW_TEST_OUTPUT"] {
      let receipt = try Report.png(delta: nil, total: model.total, green: model.green)
      try receipt.write(to: URL(fileURLWithPath: output).appendingPathComponent("receipt-first.png"))
    }
    model.busy = true
    try capture(Popover(model: model) {}, name: "menu-scanning", dark: false, width: 320)
    model.busy = false
    model.scanDidFail()
    try capture(Popover(model: model) {}, name: "menu-failed", dark: false, width: 320)
    try capture(MainView(model: model), name: "main-failed", dark: false, width: 760)
    let fresh = Model()
    fresh.display(Snapshot(date: date, rows: samples, skipped: issues.count, totalDelta: nil, skippedItems: issues))
    try capture(MainView(model: fresh), name: "main-skipped", dark: false, width: 760)
    try capture(Popover(model: fresh, open: {}, showingInfo: true), name: "menu-info", dark: false, width: 320)
    fresh.rows.insert(Row(dummy: fixture), at: 0)
    fresh.step = 1
    try capture(MainView(model: fresh), name: "practice", dark: false, width: 760)
    let other = try Practice.create()
    defer { try? other.finish() }
    let single = Sample(rule: try rule("pip"), bytes: 250_000_000, delta: nil, ticket: other.ticket)
    let moving = Model()
    moving.announce = { _ in }
    moving.display(Snapshot(date: date, rows: samples + [single], skipped: 0, totalDelta: nil))
    moving.trashFromMenu(Row(single))
    for _ in 0..<200 where moving.busy { try await Task.sleep(for: .milliseconds(10)) }
    XCTAssertNotNil(moving.deadline)
    moving.beat = nil
    try capture(Popover(model: moving, open: {}, mode: .choosing), name: "menu-choosing", dark: false, width: 320)
    await moving.undo()
    var mode = MenuMode.choosing
    mode.update(previous: .distantPast, deadline: nil, restored: false, hasTargets: !model.menuTargets.isEmpty)
    XCTAssertEqual(mode, .choosing)
    model.display(baseline)
    try capture(Popover(model: model, open: {}, mode: mode, selectionExpired: true),
                name: "menu-expired", dark: false, width: 320)
    try developmentSurfaces()
  }

  @MainActor private func developmentSurfaces() throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: home) }
    let build = home.appendingPathComponent("Library/Developer/Xcode/DerivedData/Example-abcdefghijklmnopqrstuvwxyzab/Build")
    try fm.createDirectory(at: build, withIntermediateDirectories: true)
    try Data(repeating: 1, count: 8192).write(to: build.appendingPathComponent("output"))
    let id = "11111111-2222-3333-4444-555555555555"
    let dir = home.appendingPathComponent("Library/Developer/CoreSimulator/Devices/" + id)
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    let device: [String: Any] = ["UDID":id, "state":1, "name":"Demo", "lastUsedAt":Date(),
      "isEphemeral":false, "isDeleted":false]
    try PropertyListSerialization.data(fromPropertyList: device, format: .xml, options: 0)
      .write(to: dir.appendingPathComponent("device.plist"))
    let items = try Discovery.scan(home: home, now: Date().addingTimeInterval(90_000))
    XCTAssertEqual(items.count, 2)
    XCTAssertTrue(items.allSatisfy { $0.displayPath.hasPrefix("~/Library/") })
    let model = Model()
    model.display(Snapshot(date: Date(), rows: [], skipped: 0, totalDelta: nil, development: items))
    try capture(DevelopmentView(model: model, theme: .day), name: "development", dark: false, width: 630)
    model.deadline = Date().addingTimeInterval(12)
    try capture(DevelopmentView(model: model, theme: .day), name: "development-undo", dark: false, width: 630)
    model.deadline = nil
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(["Projects", "Studio"], forKey: "projectFolders")
    try fm.createDirectory(at: home.appendingPathComponent("Dev"), withIntermediateDirectories: true)
    let folders = ProjectFolders(home: home, defaults: defaults)
    XCTAssertEqual(folders.builtIn, ["Dev"])
    let issues: [ScanSkip] = [.folder("Atlas · build", .unreadable), .folder("Beacon · build", .unreadable)]
    model.display(Snapshot(date: Date(), rows: [], skipped: issues.count, totalDelta: nil,
                           development: items, skippedItems: issues))
    try capture(DevelopmentView(model: model, theme: .day), name: "development-skipped", dark: false, width: 630)
    model.announce = { _ in }
    model.scanDidFail()
    try capture(DevelopmentView(model: model, theme: .day), name: "development-failed", dark: false, width: 630)
    try capture(SearchFoldersView(model: model, theme: .day, folders: folders), name: "folders", dark: false, width: 460)
    try capture(SearchFoldersView(model: model, theme: .day, folders: folders, rejection: .link),
                name: "folders-rejected", dark: false, width: 460)
  }
}
