import XCTest
@testable import WhatGrew

final class UsabilityTests: XCTestCase {
  @MainActor func testScanStatusUntilNextMeasurement() {
    let model = Model()
    XCTAssertEqual(growth(nil), tr("次回から表示", "From next scan"))
    model.busy = true
    XCTAssertEqual(model.growthText, tr("計測中", "Scanning"))
    model.busy = false
    model.display(Snapshot(date: Date(), rows: [], skipped: 0, totalDelta: 100))
    model.scanDidFail()
    XCTAssertEqual(model.growthText, tr("計測失敗", "Scan failed"))
    XCTAssertEqual(model.scanFailureNotice, tr("計測失敗・前回の結果を表示中", "Scan failed. Showing previous results."))
    model.show("Other")
    XCTAssertTrue(model.scanFailed)
    model.display(Snapshot(date: Date(), rows: [], skipped: 0, totalDelta: nil))
    XCTAssertEqual(model.growthText, growth(nil))
    XCTAssertTrue(model.notice.isEmpty)
    model.pauseUndo()
    XCTAssertNotEqual(model.growthText, tr("計測中", "Scanning"))
  }

  @MainActor func testDevelopmentScanAvailabilityAndHelp() {
    let model = Model()
    XCTAssertTrue(model.canScan)
    model.busy = true
    XCTAssertFalse(model.canScan)
    model.busy = false
    model.deadline = .distantFuture
    XCTAssertFalse(model.canScan)
    XCTAssertTrue(model.scanHelp.contains(tr("元に戻", "Undo")))
    model.deadline = nil
    XCTAssertTrue(model.canScan)
  }

  func testSearchFoldersRequireDirectRealChildren() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    let home = root.appendingPathComponent("home")
    let suite = UUID().uuidString
    let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { prefs.removePersistentDomain(forName: suite); try? fm.removeItem(at: root) }
    for path in ["home/work/app", "home/.hidden", "outside", "home/development"] {
      try fm.createDirectory(at: root.appendingPathComponent(path), withIntermediateDirectories: true)
    }
    try Data().write(to: home.appendingPathComponent("file"))
    try fm.createSymbolicLink(at: home.appendingPathComponent("alias"), withDestinationURL: root.appendingPathComponent("outside"))
    var folders = ProjectFolders(home: home, defaults: prefs)
    for path in ["home", "home/work/app", "outside", "home/.hidden", "home/file", "home/alias", "home/missing", "home/development"] {
      XCTAssertThrowsError(try folders.add(root.appendingPathComponent(path)), path) {
        XCTAssertFalse($0.localizedDescription.isEmpty)
      }
    }
    XCTAssertEqual(folders.names, [])
    let work = home.appendingPathComponent("work")
    try folders.add(work)
    XCTAssertThrowsError(try folders.add(work))
    XCTAssertEqual(prefs.stringArray(forKey: "projectFolders"), ["work"])
    XCTAssertEqual(ProjectFolders(home: home, defaults: prefs).names, ["work"])
    folders.remove("work")
    XCTAssertTrue(folders.names.isEmpty)
    XCTAssertEqual(prefs.stringArray(forKey: "projectFolders"), [])
    XCTAssertTrue(fm.fileExists(atPath: work.path))
  }

  func testKeepChoosingOnlyWhileTargetsRemain() {
    let now = Date()
    let later = now.addingTimeInterval(15)
    var mode = MenuMode.choosing
    mode.update(previous: nil, deadline: later, restored: false, hasTargets: true)
    XCTAssertEqual(mode, .choosing)
    mode.update(previous: later, deadline: later.addingTimeInterval(2), restored: false, hasTargets: true)
    XCTAssertEqual(mode, .choosing)
    mode.update(previous: later, deadline: later.addingTimeInterval(3), restored: false, hasTargets: false)
    XCTAssertEqual(mode, .summary)
    mode.update(previous: later, deadline: nil, restored: true, hasTargets: true)
    XCTAssertEqual(mode, .restored)
    mode = .summary
    mode.update(previous: nil, deadline: later, restored: false, hasTargets: true)
    XCTAssertEqual(mode, .summary)
  }

  @MainActor func testAnnouncementsSuppressRepeatedResultsBriefly() {
    let model = Model()
    var heard = [String]()
    model.announce = { heard.append($0) }
    model.show("Moved")
    model.show("Moved")
    model.show("Failed")
    XCTAssertEqual(heard, ["Moved", "Failed"])
  }

  @MainActor func testPracticeAndBulkUseConsistentTargets() throws {
    let model = Model()
    let file = try Practice.create()
    defer { try? file.finish() }
    let rule = try XCTUnwrap(Rule.load().first { $0.id == "uv" })
    let row = Row(Sample(rule: rule, bytes: 12_000_000, delta: nil, ticket: file.ticket))
    model.rows = [row, Row(dummy: file)]
    XCTAssertTrue(model.bulkTitle.contains(capacity(row.bytes)))
    for step in [1, 2] {
      model.step = step
      XCTAssertTrue(model.bulkTitle.contains(tr("練習後", "after practice")))
      XCTAssertFalse(model.bulkTitle.contains(capacity(row.bytes)))
    }
  }

  @MainActor func testReturnRequiresListFocus() throws {
    let file = try Practice.create()
    defer { try? file.finish() }
    let row = Row(dummy: file)
    XCTAssertNil(MainView.returnTarget([row], selected: row.id, focused: false))
    XCTAssertNil(MainView.returnTarget([row], selected: "missing", focused: true))
    XCTAssertEqual(MainView.returnTarget([row], selected: row.id, focused: true)?.id, row.id)
  }
}

extension UsabilityTests {
  func testExpiryKeepsIndividualSelection() {
    var mode = MenuMode.choosing
    mode.update(previous: .distantPast, deadline: nil, restored: false, hasTargets: true)
    XCTAssertEqual(mode, .choosing)
    mode.update(previous: .distantPast, deadline: nil, restored: false, hasTargets: false)
    XCTAssertEqual(mode, .expired)
  }

  @MainActor func testSearchFoldersRejectCombiningBoundariesAndCaseDuplicates() throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    let suite = UUID().uuidString
    let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { prefs.removePersistentDomain(forName: suite); try? fm.removeItem(at: home) }
    for path in ["Dev", "Development", ".\u{0301}hidden", "Projects"] {
      try fm.createDirectory(at: home.appendingPathComponent(path), withIntermediateDirectories: true)
    }
    prefs.set([".\u{0301}hidden", "work/\u{0301}project", "DEV", "projects"], forKey: "projectFolders")
    var folders = ProjectFolders(home: home, defaults: prefs)
    XCTAssertEqual(folders.names, ["Projects"])
    XCTAssertEqual(folders.builtIn, ["Development", "Dev"])
    let model = Model()
    var heard = [String]()
    model.announce = { heard.append($0) }
    let rejected = model.addSearchFolder(home.appendingPathComponent("Dev"), to: &folders)
    XCTAssertEqual(rejected, .duplicate)
    XCTAssertEqual(heard, [ProjectFolders.Rejection.duplicate.localizedDescription])
    for path in ["Dev", "Development", "Projects", ".\u{0301}hidden"] {
      XCTAssertThrowsError(try folders.add(home.appendingPathComponent(path)))
    }
  }

  @MainActor func testScanAndPracticeMessages() async throws {
    let model = Model()
    let file = try Practice.create()
    defer { try? file.finish() }
    var heard = [String]()
    model.announce = { heard.append($0) }
    model.busy = true
    XCTAssertFalse(model.scanHelp.contains("⌘R"))
    model.busy = false
    model.scanDidFail()
    XCTAssertFalse(model.notice.contains(tr("保存先", "storage location")))
    let row = Row(dummy: file)
    XCTAssertEqual(row.name, tr("練習用キャッシュ", "Practice cache"))
    model.rows = [row]
    model.trash(row)
    for _ in 0..<200 where model.busy { try await Task.sleep(for: .milliseconds(10)) }
    await model.undo()
    XCTAssertEqual(heard.last, tr("元に戻しました", "Restored"))
  }
}

extension UsabilityTests {
  @MainActor func testSkippedDetailsGroupDuplicatesAndStayOutOfCopiedLogs() {
    let model = Model()
    let issues = [ScanSkip](repeating: .folder("Example · build", .unreadable), count: 2)
    model.display(Snapshot(date: Date(), rows: [], skipped: issues.count, totalDelta: nil, skippedItems: issues))
    XCTAssertEqual(model.skippedNotice.components(separatedBy: "Example · build").count, 2)
    XCTAssertTrue(model.skippedNotice.contains("× 2"))
    for masked in [false, true] {
      XCTAssertFalse(Report.text(model.rows, masked: masked, date: nil, free: nil).contains("Example"))
    }
  }
}
