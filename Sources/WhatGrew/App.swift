import AlmostDesign
import Combine
import SwiftUI

@main @MainActor final class WhatGrewApp: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
  private let model = Model(scanner: { [history = History()] force, changes in
    try await history.scan(force: force, changes: changes)
  }, login: .live)
  private var status: NSStatusItem!
  private let popover = NSPopover()
  private var window: NSWindow?
  private let artwork = DockArtwork(sprite: Sprites.box.first)
  private var updates: AnyCancellable?
  private var settings: NSWindow?
  private var japaneseMenu = false
  private var daily: Timer?
  private var agentPort: CFMessagePort?
  static func main() {
    let arguments = Array(CommandLine.arguments.dropFirst())
    if AgentRequest.isCommand(arguments) {
      let reply = AgentBridge.send(arguments)
      FileHandle.standardOutput.write(reply.data + Data([10]))
      if reply.status == .invalid || reply.status == .unavailable { exit(1) }
      return
    }
    let app = NSApplication.shared
    let delegate = WhatGrewApp()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    withExtendedLifetime(delegate) { app.run() }
  }
  func applicationDidFinishLaunching(_ notification: Notification) {
    let event = NSAppleEventManager.shared().currentAppleEvent
    let login = event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
      == AEKeyword(keyAELaunchedAsLogInItem)
    let older = LaunchPolicy.closeOlderBuilds()
    Task {
      for _ in 0..<200 where older.contains(where: { !$0.isTerminated }) {
        try? await Task.sleep(for: .milliseconds(100))
      }
      if let active = older.first(where: { !$0.isTerminated }) {
        active.activate(options: [])
        NSApp.terminate(nil)
        return
      }
      start(login: login)
    }
  }

  private func start(login: Bool) {
    status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    if let button = status.button { model.feedback.attach(button) }
    status.button?.imagePosition = .imageLeading
    status.button?.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
    status.button?.target = self
    status.button?.action = #selector(toggle)
    popover.behavior = .transient
    popover.delegate = self
    popover.contentViewController = NSHostingController(
      rootView: Popover(model: model, open: { [weak self] in self?.open() },
                        showSettings: { [weak self] in self?.showSettings() }).environment(\.liveGlass, true))
    model.onUpdate = { [weak self] in self?.schedule() }
    installMenu()
    updates = artwork.observe { [weak self] in
      if self?.japaneseMenu != usesJapanese { self?.installMenu() }
    }
    if LaunchPolicy.showWindow(login: login, guided: UserDefaults.standard.bool(forKey: "guided")) { open() }
    model.scan()
    agentPort = AgentBridge.start()
    schedule()
  }

  func handle(_ request: AgentRequest) -> AgentReply {
    guard UserDefaults.standard.bool(forKey: "agentEnabled") else {
      return AgentReply(status: .disabled)
    }
    switch request {
    case .plan:
      return model.dailyPlan()
    case let .review(id, ids):
      guard !popover.isShown, status.button != nil else { return AgentReply(status: .busy) }
      let result = model.presentReview(id, ids: ids)
      if result == .reviewing {
        toggle()
        if !popover.isShown {
          model.cancelReview()
          return AgentReply(status: .unavailable)
        }
      }
      return AgentReply(status: result)
    }
  }

  func popoverDidClose(_ notification: Notification) { model.cancelReview() }
  func schedule() {
    status.button?.title = (model.delta ?? 0) >= 1_000_000_000 ? " " + growth(model.delta) : ""
    daily?.invalidate()
    let remaining = (model.date ?? Date()).addingTimeInterval(86400).timeIntervalSinceNow
    daily = Timer.scheduledTimer(withTimeInterval: max(60, remaining), repeats: false) {
      [weak self] _ in
      Task { @MainActor in
        self?.schedule()
        self?.model.refresh(force: false)
      }
    }
  }
  @objc func toggle() {
    guard let button = status.button else { return }
    if popover.isShown {
      popover.performClose(nil)
    } else {
      model.refreshFreeSpace()
      popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }
  }
  func open() {
    popover.performClose(nil)
    if window == nil {
      let panel = NSWindow(
        contentViewController: NSHostingController(rootView: MainView(showSettings: { [weak self] in self?.showSettings() }, model: model).environment(\.liveGlass, true)))
      panel.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
      panel.titlebarAppearsTransparent = true
      panel.title = "WhatGrew"
      panel.isReleasedWhenClosed = false
      panel.delegate = self
      panel.center()
      window = panel
    }
    NSApp.activate(ignoringOtherApps: true)
    window?.makeKeyAndOrderFront(nil)
  }
  func windowDidBecomeKey(_ notification: Notification) {
    if notification.object as? NSWindow === window { model.refreshFreeSpace() }
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    if status != nil { open() }
    return false
  }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    model.setTerminating(true)
    guard LaunchPolicy.wait(changingFiles: model.changingFiles, deadline: model.deadline) else { return .terminateNow }
    let limit = ProcessInfo.processInfo.systemUptime + 19
    let timer = Timer(timeInterval: 0.1, repeats: true) { timer in
      MainActor.assumeIsolated {
        let ready = !LaunchPolicy.wait(changingFiles: self.model.changingFiles, deadline: self.model.deadline)
        guard ready || ProcessInfo.processInfo.systemUptime >= limit else { return }
        timer.invalidate()
        if !ready { self.model.setTerminating(false) }
        sender.reply(toApplicationShouldTerminate: ready)
      }
    }
    RunLoop.main.add(timer, forMode: .common)
    return .terminateLater
  }

  func applicationWillTerminate(_ notification: Notification) {
    if let agentPort { CFMessagePortInvalidate(agentPort) }
    model.clearPractice()
  }
}

enum AppIdentity {
  // 改名前の設定を引き継ぐため、配布名と設定ドメインを分ける。
  static let bundleID = "org.omoiapp.Omoi"
}

enum LaunchPolicy {
  static func showWindow(login: Bool, guided: Bool) -> Bool { !login || !guided }

  private static let builds = [
    "WhatGrew.app": AppIdentity.bundleID,
    "Omoi.app": AppIdentity.bundleID,
    "Omoi MAX.app": "org.omoiapp.OmoiMax",
    "Omoi Refined.app": "org.omoiapp.OmoiRefined",
    "Omoi Touch.app": "org.omoiapp.OmoiTouch",
  ]

  static func replaces(current: URL, started: Date, other: URL, id: String, launched: Date) -> Bool {
    launched < started && builds[other.lastPathComponent] == id
      && current.deletingLastPathComponent().path == other.deletingLastPathComponent().path
  }

  static func wait(changingFiles: Bool, deadline: Date?, now: Date = Date()) -> Bool {
    changingFiles || (deadline ?? .distantPast) > now
  }

  @MainActor static func closeOlderBuilds() -> [NSRunningApplication] {
    var older: [NSRunningApplication] = []
    let app = NSRunningApplication.current
    guard let current = app.bundleURL, let started = app.launchDate,
      let ownID = app.bundleIdentifier, builds[current.lastPathComponent] == ownID else { return [] }
    for other in NSWorkspace.shared.runningApplications {
      guard other.processIdentifier != app.processIdentifier, let url = other.bundleURL,
        let id = other.bundleIdentifier, let launched = other.launchDate,
        replaces(current: current, started: started, other: url, id: id, launched: launched)
      else { continue }
      older.append(other)
      other.terminate()
    }
    return older
  }
}

extension WhatGrewApp {
  @objc private func showSettings() {
    guard model.agentReview == nil else { return }
    popover.performClose(nil)
    if settings == nil {
      let model = self.model
      let view = AlmostSettings(artwork: artwork, close: { [weak self] in self?.settings?.close() }) {
        FeedbackSettings(model: model)
      }
      let host = NSHostingController(rootView: view)
      host.safeAreaRegions = []
      let panel = NSPanel(contentViewController: host)
      panel.title = tr("設定", "Settings")
      panel.styleMask = [.titled, .closable, .fullSizeContentView]
      panel.titleVisibility = .hidden
      panel.titlebarAppearsTransparent = true
      for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
        panel.standardWindowButton(button)?.isHidden = true
      }
      panel.isMovableByWindowBackground = true
      panel.isReleasedWhenClosed = false
      panel.isOpaque = false
      panel.backgroundColor = .clear
      panel.center()
      settings = panel
    }
    NSApp.activate(ignoringOtherApps: true)
    settings?.makeKeyAndOrderFront(nil)
  }

  private func installMenu() {
    japaneseMenu = usesJapanese
    let bar = NSMenu()
    func submenu(_ title: String) -> NSMenu {
      let menu = NSMenu(title: title)
      bar.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
      return menu
    }
    let app = submenu("WhatGrew")
    app.addItem(withTitle: tr("設定…", "Settings…"), action: #selector(showSettings), keyEquivalent: ",").target = self
    app.addItem(.separator())
    app.addItem(withTitle: tr("WhatGrew を隠す", "Hide WhatGrew"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
    app.addItem(withTitle: tr("WhatGrew を終了", "Quit WhatGrew"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    let edit = submenu(tr("編集", "Edit"))
    edit.addItem(withTitle: tr("カット", "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    edit.addItem(withTitle: tr("コピー", "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "")
    edit.addItem(withTitle: tr("ペースト", "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    edit.addItem(withTitle: tr("すべて選択", "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    let windows = submenu(tr("ウインドウ", "Window"))
    windows.addItem(withTitle: tr("閉じる", "Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    NSApp.mainMenu = bar
    NSApp.windowsMenu = windows
  }
}

struct FeedbackSettings: View {
  @ObservedObject var model: Model
  @AppStorage(AppLanguage.key) var language = AppLanguage.system

  static func labels(for language: AppLanguage, preferred: [String] = Locale.preferredLanguages) -> (haptics: String, sound: String) {
    language.isJapanese(preferred)
      ? ("触覚フィードバック", "効果音")
      : ("Haptic feedback", "Sound effects")
  }

  var body: some View {
    let text = Self.labels(for: language)
    Divider()
    VStack(alignment: .leading, spacing: 10) {
      Toggle(text.haptics, isOn: $model.haptics)
      Toggle(text.sound, isOn: $model.sound)
    }.frame(maxWidth: .infinity, alignment: .leading).id(language)
  }
}
