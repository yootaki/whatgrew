import SwiftUI
import XCTest

@testable import WhatGrew

final class MotionTests: XCTestCase {
  func testContinuousUndo() throws {
    let rule = try XCTUnwrap(Rule.load().first { $0.risk == .green })
    let row = Row(Sample(rule: rule, bytes: 2_000_000_000, delta: nil, ticket: nil))
    let move = Beat(before: [row], after: [], changed: [row], undo: false)
    let reverse = Beat(
      before: [], after: [row], changed: [row], undo: true, previous: move,
      now: move.start.addingTimeInterval(0.2))
    XCTAssertEqual(move.adjustment(at: 0), row.bytes)
    XCTAssertEqual(move.adjustment(at: 1), 0)
    XCTAssertEqual(reverse.adjustment(at: 0) + row.bytes, move.adjustment(at: 0.2), accuracy: 1000)
    XCTAssertEqual(reverse.adjustment(at: 1), 0)
    XCTAssertNotEqual(
      Feedback.chime(level: 2, count: 3, undo: false),
      Feedback.chime(level: 2, count: 1, undo: false))
  }
  func testLevelsAndStagger() throws {
    let rule = try XCTUnwrap(Rule.load().first { $0.risk == .green })
    for (level, bytes) in [Int64(10), 100_000_000, 1_000_000_000, 5_000_000_000, 10_000_000_000]
      .enumerated()
    {
      let row = Row(Sample(rule: rule, bytes: bytes, delta: nil, ticket: nil))
      let event = Beat(before: [row], after: [], changed: [row], undo: false)
      XCTAssertEqual(event.level, level)
      XCTAssertEqual(event.amount, bytes)
      XCTAssertEqual(event.fold(row.id, at: 0), 0)
      XCTAssertEqual(event.fold(row.id, at: 1), 1)
    }
  }
  @MainActor func testPracticeInterrupt() async throws {
    let model = Model()
    model.tutorial()
    defer { model.skip() }
    let row = try XCTUnwrap(model.rows.first)
    XCTAssertEqual(Breakdown(rows: [row], moved: 0).regenerable, 0)
    model.trash(row)
    for _ in 0..<100 where model.busy { try await Task.sleep(for: .milliseconds(20)) }
    let event = try XCTUnwrap(model.beat)
    XCTAssertEqual(event.level, 4)
    XCTAssertEqual(event.amount, row.bytes)
    XCTAssertEqual(event.adjustment(at: 0), 0)
    XCTAssertEqual(model.total, 0)
    await model.undo()
    XCTAssertNotEqual(model.beat?.id, event.id)
    XCTAssertEqual(model.beat?.undo, true)
    XCTAssertEqual(model.step, 2)
  }
}

extension MotionTests {
  @MainActor func testSequence() throws {
    _ = NSApplication.shared
    let model = Model()
    let rules = try Rule.load()
    let sizes: [Int64] = [
      4_500_000_000, 3_400_000_000, 2_000_000_000, 1_200_000_000, 900_000_000, 400_000_000,
      100_000_000,
    ]
    let fixture = try Practice.create()
    defer { try? fixture.finish() }
    let before = try zip(["uv", "xcode", "npm", "pip", "codex", "cursor", "ssh"], sizes).map {
      id, size in
      Row(
        Sample(
          rule: try XCTUnwrap(rules.first { $0.id == id }), bytes: size, delta: size / 2,
          ticket: ["uv", "xcode", "npm", "pip"].contains(id) ? fixture.ticket : nil))
    }
    let changed = Array(before.prefix(4))
    let after = Array(before.dropFirst(4))
    let beat = Beat(before: before, after: after, changed: changed, undo: false)
    let inventory = Breakdown(rows: before, moved: 0)
    XCTAssertEqual(inventory.regenerable, 11_100_000_000)
    XCTAssertEqual(inventory.review, 1_300_000_000)
    XCTAssertEqual(inventory.scale, 12_400_000_000)
    let cleaned = Breakdown(rows: after, moved: beat.amount)
    XCTAssertEqual(cleaned.scale, inventory.scale)
    XCTAssertEqual(cleaned.regenerable, 0)
    XCTAssertEqual(inventory.section(at: 0), .green)
    XCTAssertEqual(inventory.section(at: 11_100_000_000), .yellow)
    XCTAssertEqual(cleaned.section(at: 0), .yellow)
    XCTAssertNil(cleaned.section(at: 1_300_000_000))
    XCTAssertNil(cleaned.section(at: nil))
    XCTAssertEqual(Breakdown(rows: [], moved: 0).scale, 1)
    XCTAssertEqual(beat.amount, 11_100_000_000)
    XCTAssertGreaterThan(beat.fold("uv", at: 0.15), beat.fold("xcode", at: 0.15))
    XCTAssertEqual(beat.fold("codex", at: 0.5), 0)
    let chime = Feedback.chime(level: 4, count: 4, undo: false)
    XCTAssertTrue(chime.starts(with: Data("RIFF".utf8)))
    guard let output = ProcessInfo.processInfo.environment["WHATGREW_MOTION_OUTPUT"] else { return }
    let dir = URL(fileURLWithPath: output)
    try chime.write(to: dir.appendingPathComponent("sound.wav"))
    try Feedback.chime(level: 4, count: 4, undo: true).write(
      to: dir.appendingPathComponent("undo.wav"))

    model.free = 128_000_000_000
    func screen(_ t: Double) -> some View {
      MainView(model: model, sampleTime: t).background(Color(nsColor: .windowBackgroundColor))
    }
    let view = NSHostingView(rootView: screen(0))
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 760, height: 540), styleMask: [.titled],
      backing: .buffered, defer: false)
    window.contentView = view
    for i in 0..<106 {
      if i == 0 { model.rows = before }
      if i == 12 {
        model.down = true
        model.beat = beat
        model.movedBytes = beat.amount
        model.rows = after
        model.deadline = Date().addingTimeInterval(15)
      }
      if i == 68 {
        model.movedBytes = 0
        model.down = false
        model.rows = before
        model.deadline = nil
        model.beat = Beat(before: after, after: before, changed: changed, undo: true)
      }
      let t = Double(i - (i >= 68 ? 68 : 12)) / 24
      view.rootView = screen(t)
      view.appearance = NSAppearance(named: .darkAqua)
      view.layoutSubtreeIfNeeded()
      if i == 0 || i == 40 {
        view.appearance = NSAppearance(named: .aqua)
        view.layoutSubtreeIfNeeded()
        let light = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: light)
        try light.representation(using: .png, properties: [:])?.write(
          to: dir.appendingPathComponent("light\(i).png"))
        view.appearance = NSAppearance(named: .darkAqua)
        view.layoutSubtreeIfNeeded()
      }
      let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
      view.cacheDisplay(in: view.bounds, to: bitmap)
      try bitmap.representation(using: .png, properties: [:])?.write(
        to: dir.appendingPathComponent("frame\(i).png"))
    }
  }
}
