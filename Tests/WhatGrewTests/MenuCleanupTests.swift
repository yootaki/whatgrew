import Combine
import SwiftUI
import XCTest

@testable import WhatGrew

final class MenuCleanupTests: XCTestCase {
  private func row(_ id: String, _ file: Practice?, _ bytes: Int64 = 4_194_304) throws -> Row {
    let rule = try XCTUnwrap(Rule.load().first { $0.id == id })
    return Row(Sample(rule: rule, bytes: bytes, delta: bytes, ticket: file?.ticket))
  }

  @MainActor private func waitForMove(_ model: Model) async throws {
    guard model.busy else { return }
    let done = expectation(description: "ファイル移動の完了")
    let observation = model.$busy.first(where: { !$0 }).sink { _ in done.fulfill() }
    defer { observation.cancel() }
    await fulfillment(of: [done], timeout: 60)
    XCTAssertFalse(model.busy)
  }

  @MainActor func testMenuUsesOnlyShownGreenItemsAndSharesUndo() async throws {
    let first = try Practice.create(), second = try Practice.create()
    defer { first.discard(); second.discard() }
    let model = Model()
    let uv = try row("uv", first)
    let npm = try row("npm", second)
    model.rows = try [
      uv, npm, row("codex", first), row("ssh", second), row("pip", nil), row("yarn", first, 0)
    ]
    XCTAssertEqual(model.menuTargets.map(\.id), ["uv", "npm"])
    for invalid in model.rows.dropFirst(2) {
      model.trashFromMenu([invalid])
      XCTAssertFalse(model.busy)
    }
    model.trashFromMenu(uv)
    XCTAssertTrue(model.busy)
    model.trashFromMenu(npm)
    try await waitForMove(model)
    XCTAssertFalse(FileManager.default.fileExists(atPath: first.url.path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: second.url.path))
    let deadline = try XCTUnwrap(model.deadline)
    XCTAssertTrue((10...15).contains(deadline.timeIntervalSinceNow))
    model.trashFromMenu([npm])
    XCTAssertFalse(model.busy)
    XCTAssertEqual(model.undoBytes, uv.bytes)
    model.trashFromMenu(npm)
    try await waitForMove(model)
    XCTAssertFalse(FileManager.default.fileExists(atPath: second.url.path))
    let secondDeadline = try XCTUnwrap(model.deadline)
    await model.undo()
    XCTAssertEqual(model.restoredDeadline, secondDeadline)
    XCTAssertNotEqual(model.restoredDeadline, deadline)
    XCTAssertTrue(FileManager.default.fileExists(atPath: second.url.path))
    XCTAssertFalse(FileManager.default.fileExists(atPath: first.url.path))
    // 2件目を移動していた時間だけ、1件目の期限も延びる。
    let extended = try XCTUnwrap(model.deadline)
    XCTAssertGreaterThan(extended, deadline)
    XCTAssertLessThan(extended, secondDeadline)
    await model.undo()
    XCTAssertEqual(model.restoredDeadline, extended)
    XCTAssertTrue(FileManager.default.fileExists(atPath: first.url.path))
    XCTAssertNil(model.deadline)

    model.trashFromMenu(model.menuTargets)
    try await waitForMove(model)
    XCTAssertEqual(model.undoBytes, uv.bytes + npm.bytes)
    XCTAssertFalse(FileManager.default.fileExists(atPath: first.url.path))
    XCTAssertFalse(FileManager.default.fileExists(atPath: second.url.path))
    XCTAssertTrue(model.menuTargets.isEmpty)
    await model.undo()
    XCTAssertNil(model.deadline)
    XCTAssertTrue(FileManager.default.fileExists(atPath: first.url.path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: second.url.path))
  }

  @MainActor func testMenuRejectsChangedTargetsAndSeparatesTutorial() async throws {
    let a = try Practice.create(), b = try Practice.create()
    defer { a.discard(); b.discard() }
    let model = Model()
    let old = try row("uv", a)
    let current = try row("uv", b)
    model.rows = try [current, row("npm", a)]
    model.trashFromMenu([old])
    XCTAssertFalse(model.busy)
    model.trashFromMenu([try row("uv", b, 10)])
    XCTAssertFalse(model.busy)
    model.tutorial()
    defer { model.skip() }
    XCTAssertEqual(model.menuTargets.map(\.id), ["practice"])
    model.trashFromMenu([current])
    XCTAssertFalse(model.busy)
    model.togglePractice()
    model.trashFromMenu(model.menuTargets)
    XCTAssertFalse(model.busy)
    model.togglePractice()
    model.trashFromMenu(model.menuTargets)
    try await waitForMove(model)
    XCTAssertNotNil(model.deadline)
    model.trashFromMenu(current)
    XCTAssertFalse(model.busy)
    XCTAssertEqual(model.movedBytes, 0)
    await model.undo()
    XCTAssertEqual(model.step, 2)
    XCTAssertTrue(model.menuTargets.isEmpty)
    model.trashFromMenu([current])
    XCTAssertFalse(model.busy)
    XCTAssertTrue(FileManager.default.fileExists(atPath: a.url.path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: b.url.path))
  }

  @MainActor func testRealLessonRequiresExplicitIndividualSelection() async throws {
    let a = try Practice.create(), b = try Practice.create()
    defer { a.discard(); b.discard() }
    let model = Model()
    let uv = try row("uv", a), npm = try row("npm", b)
    model.rows = [uv, npm]
    model.step = 1
    model.real = true
    model.trashFromMenu([uv])
    XCTAssertFalse(model.busy)
    model.trashFromMenu(npm)
    try await waitForMove(model)
    XCTAssertFalse(FileManager.default.fileExists(atPath: b.url.path))
    model.trashFromMenu(uv)
    XCTAssertFalse(model.busy)
    XCTAssertTrue(FileManager.default.fileExists(atPath: a.url.path))
    await model.undo()
    XCTAssertEqual(model.step, 2)
    XCTAssertTrue(FileManager.default.fileExists(atPath: b.url.path))
    model.trashFromMenu(uv)
    XCTAssertFalse(model.busy)
  }

  @MainActor func testMenuPartialFailureRetainsFailedRowAndUndo() async throws {
    let a = try Practice.create(), b = try Practice.create()
    defer { a.discard(); b.discard() }
    let model = Model()
    model.rows = try [row("uv", a), row("npm", b)]
    try b.finish()
    model.trashFromMenu(model.menuTargets)
    try await waitForMove(model)
    XCTAssertEqual(model.rows.map(\.id), ["npm"])
    XCTAssertTrue(model.notice.contains(tr("1件", "1 item")))
    XCTAssertNotNil(model.deadline)
    XCTAssertEqual(model.undoBytes, 4_194_304)
    await model.undo()
    XCTAssertTrue(FileManager.default.fileExists(atPath: a.url.path))
    XCTAssertEqual(model.rows.count, 2)
  }
}

extension MenuCleanupTests {
  @MainActor func testLargestCacheFirstAndNewTargetsStayLocal() throws {
    let file = try Practice.create()
    defer { file.discard() }
    let rules = try Rule.load()
    let model = Model()
    let samples = try ["npm", "npx"].enumerated().map { index, id in
      Sample(rule: try XCTUnwrap(rules.first { $0.id == id }), bytes: Int64(index + 1),
             delta: index == 0 ? 1 : nil, ticket: file.ticket)
    }
    model.display(Snapshot(date: Date(), rows: samples, skipped: 0, totalDelta: nil))
    XCTAssertEqual(model.menuTargets.map(\.id), ["npx", "npm"])
    XCTAssertEqual(model.dailyPlan().plan?.items.map(\.id), ["npm"])
  }
}
