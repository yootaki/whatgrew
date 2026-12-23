import ServiceManagement
import SwiftUI
import XCTest
@testable import WhatGrew

final class AutoMenuCaptureTests: XCTestCase {
  @MainActor func testMenuWithSimulatedLogin() throws {
    guard let output = ProcessInfo.processInfo.environment["WHATGREW_TEST_OUTPUT"],
      #available(macOS 14.4, *) else { throw XCTSkip("Menu capture is opt-in") }
    _ = NSApplication.shared
    var status = SMAppService.Status.notFound
    var opened = false
    let login = LoginItem(status: { status }, register: { status = .requiresApproval },
      unregister: { status = .notRegistered }, openSettings: { opened = true })
    let model = Model(scanner: { _, _ in
      try await Task.sleep(for: .seconds(30))
      throw CancellationError()
    }, login: login)
    defer { model.setTerminating(true) }
    model.announce = { _ in }
    let fixture = try Practice.create()
    defer { fixture.discard() }
    let rules = try Rule.load()
    let items: [(String, Int64)] = [("xcode", 2_300_000_000), ("npm", 870_000_000),
      ("uv", 650_000_000), ("pip", 330_000_000), ("ollama", 1_400_000_000)]
    let samples = try items.map { id, bytes in
      Sample(rule: try XCTUnwrap(rules.first { $0.id == id }), bytes: bytes, delta: bytes / 4, ticket: fixture.ticket)
    }
    model.display(Snapshot(date: Date(), rows: samples, skipped: 0, totalDelta: 1_230_000_000,
      trend: [3,4,3,5,6].enumerated().map { offset, size in
        TrendPoint(date: Date().addingTimeInterval(Double(offset - 4) * 86400), bytes: Int64(size) * 1_000_000_000)
      }))
    model.free = 48_200_000_000
    model.requestRescan()
    let main = MainView(model: model)
    func capture<V: View>(_ content: V, _ name: String) throws {
      let view = NSHostingView(rootView: content.background(Color(nsColor: .windowBackgroundColor)))
      let window = NSWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize),
        styleMask: [.titled], backing: .buffered, defer: false)
      window.contentView = view
      view.layoutSubtreeIfNeeded()
      try save(view, name)
    }
    func save(_ view: NSView, _ name: String) throws {
      let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
      view.cacheDisplay(in: view.bounds, to: bitmap)
      // メニューの半透明の背景は別ウィンドウなので、文字の背面に単色を敷く。
      if view.window is NSPanel || ["more", "approval", "enabled"].contains(name) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let dark = view.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        NSColor(white: dark ? 0.15 : 0.95, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: bitmap.pixelsWide, height: bitmap.pixelsHigh).fill(using: .destinationOver)
        NSGraphicsContext.restoreGraphicsState()
      }
      let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
      try data.write(to: URL(fileURLWithPath: output).appendingPathComponent(name + ".png"))
    }
    try capture(main, "window")
    try capture(Popover(model: model) {}, "menu")
    try capture(Popover(model: model, open: {}, mode: .choosing), "choosing")
    try capture(DevelopmentView(model: model, theme: .day), "development")
    func present(_ name: String) -> NSMenu {
      let menu = NSHostingMenu(rootView: main.optionItems)
      let captureMenu: @MainActor @Sendable () -> Void = {
        defer { menu.cancelTracking() }
        guard let view = NSApp.windows.first(where: {
          $0.isVisible && String(describing: type(of: $0)).contains("Menu")
        })?.contentView else { XCTFail("Menu not visible"); return }
        do { try save(view, name) } catch { XCTFail("Menu capture failed: \(error)") }
      }
      let timer = Timer(fire: Date().addingTimeInterval(0.4), interval: 0, repeats: false) { _ in
        MainActor.assumeIsolated { captureMenu() }
      }
      RunLoop.main.add(timer, forMode: .common)
      menu.popUp(positioning: nil, at: CGPoint(x: 300, y: 600), in: nil)
      return menu
    }
    let menu = present("more")
    let index = menu.indexOfItem(withTitle: tr("ログイン時に起動", "Open at Login"))
    guard index >= 0 else { XCTFail("Missing toggle"); return }
    XCTAssertEqual(menu.items[index].state, .off)
    menu.performActionForItem(at: index)
    XCTAssertEqual(status, .requiresApproval)
    let approval = present("approval")
    let settings = approval.indexOfItem(withTitle: tr("ログイン項目を開く…", "Open Login Items…"))
    guard settings >= 0 else { XCTFail("Missing settings"); return }
    approval.performActionForItem(at: settings)
    XCTAssertTrue(opened)
    status = .enabled
    let enabled = present("enabled")
    XCTAssertEqual(enabled.items[index].state, .on)
  }
}
