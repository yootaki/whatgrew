import SwiftUI
import UniformTypeIdentifiers

@MainActor final class Model: ObservableObject {
  @Published var rows: [Row] = [] {
    didSet { agentPlan = nil }
  }
  @Published var agentPlan: DailyPlan?
  @Published var agentReview: AgentReview?
  @Published private(set) var trend: [TrendPoint] = []
  @Published private(set) var development: [DevelopmentItem] = []
  @Published var date: Date?
  @Published var free: Int64?
  @Published var busy = false
  var changingFiles: Bool { pausedAt != nil || !pendingIDs.isEmpty }
  @Published private(set) var historyUnavailable = false
  var historyNotice: String {
    tr("履歴を使えません。増減とグラフは非表示です。",
       "History is unavailable. Changes and the chart are hidden.")
  }
  @Published private(set) var skippedCount = 0
  @Published private(set) var skippedItems: [ScanSkip] = []
  var skippedNotice: String { Self.scanNotice(skippedCount, skippedItems) }

  private static func scanNotice(_ count: Int, _ items: [ScanSkip]) -> String {
    let title = tr("\(count)件未計測", "Skipped: \(count)")
    var seen = Set<String>()
    let lines = items.map(\.description)
    let counts = Dictionary(grouping: lines, by: { $0 }).mapValues(\.count)
    let details = lines.filter { seen.insert($0).inserted }.map { line in
      let n = counts[line] ?? 1
      return n == 1 ? line : "\(line) × \(n)"
    }
    return ([title] + details).joined(separator: "\n")
  }
  @Published private var messageText: (() -> String)?
  var notice: String { messageText?() ?? "" }
  @Published var step = 0
  @Published var real = false
  @Published var deadline: Date?
  private(set) var restoredDeadline: Date?
  @Published var down = false
  @Published var haptics = !UserDefaults.standard.bool(forKey: "silentTouch") {
    didSet {
      feedback.stop()
      UserDefaults.standard.set(!haptics, forKey: "silentTouch")
    }
  }
  @Published var sound = UserDefaults.standard.bool(forKey: "sound") {
    didSet {
      feedback.stop()
      UserDefaults.standard.set(sound, forKey: "sound")
    }
  }
  typealias Scanner = @MainActor (Bool, DirectoryChanges) async throws -> Snapshot
  let scanner: Scanner?
  let now: () -> Date
  private let wait: (TimeInterval) async -> Void
  let login: LoginItem
  @Published var autoTask: Task<Void, Never>?
  var rescanPending = false
  var terminating = false
  var planExpiry: Task<Void, Never>?
  private var dummy: Practice?
  static let undoInterval: TimeInterval = 15
  private enum UndoEntry {
    case row(Row, [DevelopmentItem], Receipt)
    case development(DevelopmentItem, Int64, Receipt)

    var bytes: Int64 {
      switch self {
      case .row(let row, _, _): row.bytes
      case .development(let item, _, _): item.bytes
      }
    }

    func restore(changes: inout DirectoryChanges) throws {
      switch self {
      case .row(_, _, let receipt): try receipt.restore()
      case .development(let item, _, let receipt):
        try changes.tracking(item, restoring: true) { try receipt.restore() }
      }
    }

    var practice: Bool {
      if case .row(let row, _, _) = self { return row.practice }
      return false
    }
  }

  private struct UndoGroup {
    let id = UUID()
    let until: Date
    let moved: [UndoEntry]
  }

  private var undoStack: [UndoGroup] = []
  private var pausedAt: Date?
  private(set) var directoryChanges = DirectoryChanges()
  private let home: URL
  private let simulators: SimulatorControl

  init(home: URL = FileManager.default.homeDirectoryForCurrentUser, simulators: SimulatorControl = .init(),
       now: @escaping () -> Date = Date.init,
       wait: @escaping (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) },
       scanner: Scanner? = nil, login: LoginItem = .inactive) {
    self.home = home
    self.simulators = simulators
    self.now = now
    self.wait = wait
    self.scanner = scanner
    self.login = login
  }

  private var message: Task<Void, Never>?
  var total: Int64 { rows.filter { $0.risk != .red && !$0.practice }.reduce(0) { $0 + $1.bytes } }
  var green: Int64 { rows.filter { $0.movable && !$0.practice }.reduce(0) { $0 + $1.bytes } }
  @Published private(set) var delta: Int64?
  var onUpdate: (() -> Void)?
  @Published private(set) var scanFailed = false
  var scanning: Bool { busy && !changingFiles }
  var canScan: Bool { !busy && deadline == nil }
  var scanHelp: String {
    if scanning { return tr("計測中です。完了までお待ちください。", "Scanning. Wait for the scan to finish.") }
    if changingFiles { return tr("処理が終わるまでお待ちください。", "Wait for the current operation to finish.") }
    if deadline != nil {
      return tr("元に戻せる間は再スキャンできません。", "Wait until the Undo period ends to scan again.")
    }
    return tr("再スキャン ⌘R", "Rescan ⌘R")
  }

  var growthText: String {
    if scanning { return tr("計測中", "Scanning") }
    if scanFailed { return tr("計測失敗", "Scan failed") }
    return historyUnavailable ? "—" : growth(delta)
  }

  var bulkTitle: String {
    guard step == 0 else { return tr("一括移動は練習後に使えます", "Bulk cleanup is available after practice") }
    let targets = menuTargets
    let size = capacity(targets.reduce(0) { $0 + $1.bytes })
    return tr("再生成OK \(targets.count)件をゴミ箱へ（\(size)）",
              "Trash \(targets.count) rebuildable \(targets.count == 1 ? "item" : "items") (\(size))")
  }

  func refreshFreeSpace() {
    let volume = URL(fileURLWithPath: home.path)
    free = try? volume.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity.map(Int64.init)
  }

  var scanFailureNotice: String {
    date == nil ? tr("計測に失敗しました。再スキャンしてください。", "Scan failed. Try scanning again.")
      : tr("計測失敗・前回の結果を表示中", "Scan failed. Showing previous results.")
  }

  func scanDidFail() {
    scanFailed = true
    show(self.scanFailureNotice)
  }

  func addSearchFolder(_ url: URL, to folders: inout ProjectFolders) -> ProjectFolders.Rejection? {
    do {
      try folders.add(url)
      return nil
    } catch {
      let reason = (error as? ProjectFolders.Rejection) ?? .missing
      announceResult(reason.localizedDescription)
      return reason
    }
  }

  func scan() { refresh(force: true) }
  func refresh(force: Bool) {
    guard canScan, !terminating, force || autoTask == nil, let scanner else { return }
    busy = true
    let previous = interruptRescan()
    if force { rescanPending = false }
    Task {
      await previous?.value
      defer { busy = false; startRescanIfReady() }
      do {
        let result = try await scanner(force, directoryChanges)
        if !result.fromCache { rescanPending = false }
        refreshFreeSpace()
        display(result)
        feedback.weight(total)
        if result.skipped > 0 { show(Self.scanNotice(result.skipped, result.skippedItems)) }
        busy = false
        if !UserDefaults.standard.bool(forKey: "guided") && step == 0 { tutorial() }
        onUpdate?()
      } catch { scanDidFail() }
    }
  }
  func display(_ result: Snapshot, preservingOrder: Bool = false) {
    if scanFailed || notice == skippedNotice {
      message?.cancel()
      messageText = nil
    }
    scanFailed = false
    historyUnavailable = result.historyUnavailable
    skippedItems = result.skippedItems
    skippedCount = result.skipped
    development = preservingOrder ? Self.keepingOrder(result.development, after: development) : result.development
    let previous = preservingOrder ? rows : []
    trend = result.trend
    date = result.date
    let fresh = rows.filter(\.practice) + result.rows.map(Row.init)
    beat = nil
    movedBytes = 0
    delta = result.totalDelta
    if preservingOrder {
      rows = [Risk.green, .yellow, .red].flatMap { risk in
        Self.keepingOrder(fresh.filter { $0.risk == risk }, after: previous.filter { $0.risk == risk })
      }
    } else {
      rows = fresh
      sortRows()
    }
  }

  private func sortRows() {
    let order: [Risk] = [.green, .yellow, .red]
    rows.sort { a, b in
      if a.practice != b.practice { return a.practice }
      if a.risk != b.risk { return order.firstIndex(of: a.risk)! < order.firstIndex(of: b.risk)! }
      if a.risk == .green && a.bytes != b.bytes { return a.bytes > b.bytes }
      if a.delta != b.delta { return (a.delta ?? .min) > (b.delta ?? .min) }
      return a.id < b.id
    }
  }
  var announce: (String) -> Void = { AccessibilityNotification.Announcement($0).post() }
  private var recentAnnouncements: [String: TimeInterval] = [:]

  func show(_ text: @escaping @autoclosure () -> String) {
    message?.cancel()
    messageText = text
    announceResult(text())
    message = Task {
      try? await Task.sleep(for: .seconds(5))
      if !Task.isCancelled { messageText = nil }
    }
  }
  func announceResult(_ value: String) {
    let now = ProcessInfo.processInfo.systemUptime
    recentAnnouncements = recentAnnouncements.filter { now - $0.value < 2 }
    guard recentAnnouncements[value] == nil else { return }
    recentAnnouncements[value] = now
    announce(value)
  }

  let feedback = Feedback()
  @Published private(set) var pendingIDs = Set<String>()
  @Published var beat: Beat?
  @Published var movedBytes: Int64 = 0
  private var finishEffect: Task<Void, Never>?
  private func celebrate(_ previous: [Row], changed: [Row], undo: Bool) {
    finishEffect?.cancel()
    let event = Beat(before: previous, after: rows, changed: changed, undo: undo, previous: beat)
    if !event.practice { movedBytes = max(0, movedBytes + (undo ? -event.amount : event.amount)) }
    beat = event
    feedback.weight(total)
    feedback.play(event, haptics: haptics, sound: sound)
    finishEffect = Task { [weak self] in
      try? await Task.sleep(for: .seconds(event.finish + 0.3))
      guard !Task.isCancelled else { return }
      self?.beat = nil
    }
  }
  func trash(_ row: Row) {
    guard step != 2, rows.contains(where: { $0.id == row.id && $0.ticket == row.ticket && $0.bytes == row.bytes }), row.movable,
      step != 1 || (row.practice != real && deadline == nil)
    else { return }
    move([row])
  }
  func trashAll(_ displayed: [Row]? = nil) {
    guard step == 0 else { return }
    moveFromMenu(displayed ?? menuTargets)
  }

  var menuTargets: [Row] {
    switch step {
    case 0: return rows.filter { $0.movable && !$0.practice && $0.bytes > 0 }
    case 1: return rows.filter { $0.movable && $0.practice != real && $0.bytes > 0 }
    default: return []
    }
  }

  var undoBytes: Int64 {
    undoStack.last?.moved.reduce(0) { $0 + $1.bytes } ?? 0
  }

  func trashFromMenu(_ row: Row) {
    guard agentReview == nil, step == 0 || deadline == nil else { return }
    moveFromMenu([row])
  }

  func trashFromMenu(_ displayed: [Row]) {
    guard agentReview == nil, deadline == nil,
      step == 0 || (step == 1 && !real && displayed.count == 1) else { return }
    moveFromMenu(displayed)
  }

  // 描画後に再計測や練習の切り替えがあっても、別の対象に操作を引き継がない。
  private func moveFromMenu(_ displayed: [Row], stamps: [String: Date] = [:]) {
    guard !busy, !displayed.isEmpty else { return }
    let available = menuTargets
    let matched = available.filter { current in
      displayed.contains {
        $0.movable && $0.id == current.id && $0.ticket == current.ticket && $0.bytes == current.bytes
      }
    }
    guard matched.count == displayed.count else {
      show(tr("対象が変わりました。内容を確認してもう一度お試しください。", "The selection changed. Review it and try again."))
      return
    }
    move(matched, stamps: stamps)
  }

  func approveReview(_ displayed: AgentReview, now: Date = Date()) {
    guard let review = agentReview, let plan = agentPlan, canApprove(displayed, now: now)
    else { return }
    agentPlan = nil
    guard review.rows.allSatisfy({ row in
      guard let stamp = plan.stamps[row.id] else { return false }
      return row.ticket?.modificationDate == stamp
    }) else {
      show(tr("候補が変更されたため移動しませんでした。再計測してください。", "Nothing was moved because the items changed. Scan again."))
      return
    }
    moveFromMenu(review.rows, stamps: plan.stamps)
  }

  func copyDailyPlan(for provider: ChatProvider? = nil) {
    guard let plan = dailyPlan().plan else {
      show(tr("最新の候補がありません。WhatGrewを開いて再計測してください。", "No current results. Open WhatGrew and scan again."))
      return
    }
    let board = NSPasteboard.general
    board.prepareForNewContents(with: .currentHostOnly)
    board.setString("WhatGrew", forType: .init("org.nspasteboard.ConcealedType"))
    guard board.setString(plan.prompt, forType: .string) else {
      show(tr("依頼文をコピーできませんでした。", "Couldn’t copy the prompt."))
      return
    }
    if let provider, !NSWorkspace.shared.open(provider.url) {
      show(tr("依頼文をコピーしました。ブラウザで相談先を開いてください。", "Prompt copied. Open the AI service in your browser."))
    } else {
      show(tr("依頼文をコピーしました。AIに貼り付けてください。", "Prompt copied. Paste it into your AI chat."))
    }
  }

  func pasteAgentReply() {
    guard let text = NSPasteboard.general.string(forType: .string) else {
      show(tr("回答を読み取れませんでした。コピーと貼り付けの許可を確認してください。", "Couldn’t read the reply. Check clipboard permissions."))
      return
    }
    switch importReply(text) {
    case .reviewing: messageText = nil
    case .expired, .stale: show(tr("提案の期限が切れました。新しい依頼文で相談してください。", "The suggestion expired. Start again with a new prompt."))
    case .invalid: show(tr("回答の「\(DailyPlan.replyMarker)」で始まる行を確認し、もう一度コピーしてください。", "Check the line starting with “\(DailyPlan.replyMarker)” and copy it again."))
    default: show(tr("今は読み込めません。操作を終えてからお試しください。", "Finish the current action and try again."))
    }
  }

  private struct MoveFailures {
    var busy = 0
    var unverified = 0
    var other = 0

    mutating func record(_ error: Error) {
      switch error {
      case SafetyError.busy: busy += 1
      case is Command.Failure, is Discovery.GitFailure: unverified += 1
      default: other += 1
      }
    }
  }

  private func move(_ targets: [Row], stamps: [String: Date] = [:]) {
    guard !busy, !targets.isEmpty else { return }
    pendingIDs = Set(targets.map(\.id))
    pauseUndo()
    let previousScan = interruptRescan()
    Task {
      await previousScan?.value
      let (moved, failures) = await Task.detached { [changes = directoryChanges] in
        var failures = MoveFailures()
        var moved: [(Row, Receipt)] = []
        for row in targets where row.movable {
          guard let ticket = row.ticket else { continue }
          do {
            moved.append((row, try ticket.trash(ifUnchangedSince: stamps[row.id], changes: changes)))
          } catch { failures.record(error) }
        }
        return (moved, failures)
      }.value
      let previous = rows
      let entries = moved.map { row, receipt in
        UndoEntry.row(row, development.filter { $0.parentID == row.id }, receipt)
      }
      if !moved.isEmpty {
        cancelReview()
        down = true
        development.removeAll { item in moved.contains { $0.0.id == item.parentID } }
        rows.removeAll { row in moved.contains { $0.0.id == row.id } }
        celebrate(previous, changed: moved.map { $0.0 }, undo: false)
      }
      finishMove(entries, failures: failures)
    }
  }

  var canCleanDevelopment: Bool { !busy && step == 0 && agentReview == nil }
  var developmentBuilds: [DevelopmentItem] { development.filter(\.canTrash) }
  var developmentBytes: Int64 { development.reduce(0) { $0 + $1.bytes } }

  func trashDevelopment(_ displayed: [DevelopmentItem]) {
    guard canCleanDevelopment, !displayed.isEmpty else { return }
    guard Set(displayed.map(\.id)).count == displayed.count,
      displayed.allSatisfy({ $0.canTrash && development.contains($0) }) else {
      show(tr("対象が変わりました。再スキャンしてください。", "Selection changed. Scan again."))
      return
    }
    pauseUndo()
    pendingIDs = Set(displayed.map(\.id))
    let previousScan = interruptRescan()
    Task {
      await previousScan?.value
      let (moved, failures, changes) = await Task.detached { [home, directoryChanges] in
        var changes = directoryChanges
        var moved: [(DevelopmentItem, Receipt)] = []
        var failures = MoveFailures()
        for item in displayed {
          do {
            let receipt = try Ticket.trashDevelopment(item, home: home, changes: &changes)
            moved.append((item, receipt))
          } catch { failures.record(error) }
        }
        return (moved, failures, changes)
      }.value
      directoryChanges = changes
      let entries = moved.map { item, receipt in
        UndoEntry.development(item, adjustParent(item, by: -item.bytes), receipt)
      }
      if !moved.isEmpty {
        development.removeAll { item in moved.contains { $0.0.id == item.id } }
        updateDevelopmentTotals(undo: false)
      }
      finishMove(entries, failures: failures)
    }
  }

  // 親が含む分だけを容量バーに反映する。ハードリンクの重複は次の実測で補正する。
  @discardableResult private func adjustParent(_ item: DevelopmentItem, by delta: Int64) -> Int64 {
    guard let id = item.parentID, let index = rows.firstIndex(where: { $0.id == id && $0.risk != .red }),
      let sample = rows[index].sample else { return 0 }
    let bytes = max(0, sample.bytes + delta)
    rows[index] = Row(Sample(rule: sample.rule, bytes: bytes, delta: sample.delta, ticket: sample.ticket))
    let difference = sample.bytes - bytes
    movedBytes = max(0, movedBytes + difference)
    return difference
  }

  private func updateDevelopmentTotals(undo: Bool) {
    down = !undo
    beat = nil
    agentPlan = nil
    sortRows()
    feedback.weight(total)
  }

  func deleteSimulator(_ item: DevelopmentItem) {
    guard canCleanDevelopment, deadline == nil, item.kind == .simulator else { return }
    guard development.contains(item) else {
      show(SimulatorControl.Failure.changed.message)
      return
    }
    busy = true
    pendingIDs = [item.id]
    let previousScan = interruptRescan()
    Task {
      await previousScan?.value
      defer {
        busy = false
        pendingIDs.removeAll()
        startRescanIfReady()
      }
      do {
        try await Task.detached { [simulators, home] in
          try simulators.delete(item, home: home)
        }.value
        refreshFreeSpace()
        development.removeAll { $0.id == item.id }
        agentPlan = nil
        requestRescan()
        show(tr("シミュレータを削除しました。", "Simulator deleted."))
      } catch let reason as SimulatorControl.Failure {
        show(reason.message)
      } catch is Command.Failure {
        show(Self.verificationNotice)
      } catch SafetyError.busy {
        show(tr("使用中のシミュレータは削除できません。", "The simulator is in use."))
      } catch { show(SimulatorControl.Failure.changed.message) }
    }
  }

  // 確認と移動の間は取り消せないので、その時間を直前までの取り消し期限に数えない。
  func pauseUndo(at time: Date? = nil) {
    expire()
    pausedAt = time ?? now()
    busy = true
  }

  // 停止中は残り時間の表示も止める。
  func undoRemaining(until deadline: Date, at now: Date) -> TimeInterval {
    max(0, deadline.timeIntervalSince(pausedAt ?? now))
  }

  func resumeUndo(at time: Date? = nil) {
    busy = false
    guard let start = pausedAt else { return }
    pausedAt = nil
    let elapsed = max(0, (time ?? now()).timeIntervalSince(start))
    undoStack = undoStack.map { UndoGroup(until: $0.until.addingTimeInterval(elapsed), moved: $0.moved) }
    expire()
    undoStack.forEach(scheduleExpiry)
  }

  // 途中で時計が戻っても、実時間で待ち終えたまとまりだけを期限切れにする。
  private func scheduleExpiry(_ group: UndoGroup) {
    let delay = min(Self.undoInterval, max(0, group.until.timeIntervalSince(now())))
    Task { [weak self, wait] in
      await wait(delay)
      self?.checkExpiry(elapsed: group.id)
    }
  }

  private func finishMove(_ moved: [UndoEntry], failures: MoveFailures) {
    defer { startRescanIfReady() }
    resumeUndo()
    pendingIDs.removeAll()
    if !moved.isEmpty {
      let group = UndoGroup(until: now().addingTimeInterval(Self.undoInterval), moved: moved)
      undoStack.append(group)
      expire()
      scheduleExpiry(group)
      let amount = moved.reduce(Int64(0)) { $0 + $1.bytes }
      let value = capacity(amount)
      show(tr("\(value) をゴミ箱に移動しました", "\(value) moved to Trash"))
    }
    if failures.busy + failures.unverified + failures.other > 0 {
      show(Self.failureNotice(failures))
    }
  }

  private static var verificationNotice: String {
    tr("使用状況を確認できませんでした。少し待ってもう一度お試しください。",
       "Couldn’t verify whether the item is in use. Wait a moment and try again.")
  }

  private static func failureNotice(_ failures: MoveFailures) -> String {
    var messages = [String]()
    if failures.unverified > 0 { messages.append(verificationNotice) }
    if failures.busy > 0 {
      let n = failures.busy
      messages.append(tr("\(n)件は他のアプリが使用中のため移動できませんでした。アプリを閉じてからもう一度試してください。",
                         "Another app is using \(n) \(n == 1 ? "item" : "items"). Close it and try again."))
    }
    if failures.other > 0 {
      let n = failures.other
      messages.append(tr("\(n)件を移動できませんでした。更新・保護対象・アクセス権を確認してください。",
                         "Couldn’t move \(n) \(n == 1 ? "item" : "items"). Check for changes, protected files or permissions."))
    }
    return messages.joined(separator: "\n")
  }

  private func expire(elapsed: UUID? = nil) {
    guard pausedAt == nil else { return }
    let time = now()
    let over = undoStack.filter { $0.until <= time || $0.id == elapsed }
    if over.contains(where: { $0.moved.contains { !$0.practice } }) { rescanPending = true }
    undoStack.removeAll { group in group.moved.isEmpty || over.contains { $0.id == group.id } }
    deadline = undoStack.last?.until
  }

  func checkExpiry(elapsed: UUID? = nil) {
    expire(elapsed: elapsed)
    startRescanIfReady()
  }

  func undo() async {
    guard !busy else { return }
    defer { startRescanIfReady() }
    expire()
    guard let group = undoStack.last else { return }
    // 復元中の期限切れ処理を止め、再試行には元の期限を使う。
    pausedAt = now()
    busy = true
    await interruptRescan()?.value
    let (successes, retry, changes) = await Task.detached { [directoryChanges] in
      var changes = directoryChanges
      var successes = [UndoEntry]()
      var retry = [UndoEntry]()
      for entry in group.moved {
        do {
          try entry.restore(changes: &changes)
          successes.append(entry)
        } catch { retry.append(entry) }
      }
      return (successes, retry, changes)
    }.value
    directoryChanges = changes
    undoStack.removeLast()
    var restored: [Row] = []
    for entry in successes {
      switch entry {
      case let .row(row, children, _):
        restored.append(row)
        development += children
      case let .development(item, deducted, _):
        adjustParent(item, by: deducted)
        development.append(item)
      }
    }
    if !retry.isEmpty {
      undoStack.append(UndoGroup(until: group.until, moved: retry))
      show(tr("復元できませんでした。元の場所とゴミ箱を確認してください。", "Couldn’t restore. Check the original location and Trash."))
    }
    pausedAt = nil
    busy = false
    restoredDeadline = retry.isEmpty ? group.until : nil
    expire()
    undoStack.forEach(scheduleExpiry)
    guard retry.count < group.moved.count else { return }
    if retry.isEmpty {
      messageText = nil
      announceResult(tr("元に戻しました", "Restored"))
    }
    development.sort { $0.bytes > $1.bytes }
    guard !restored.isEmpty else {
      updateDevelopmentTotals(undo: true)
      return
    }
    let previous = rows
    down = false
    rows.removeAll { row in restored.contains { $0.id == row.id } }
    rows += restored
    sortRows()
    if step == 1 && restored.contains(where: { $0.practice != real }) { next() }
    celebrate(previous, changed: restored, undo: true)
  }
  var needsPracticeRestart: Bool {
    step == 1 && !real && deadline == nil && !rows.contains(where: \.practice)
  }

  func tutorial() {
    guard !busy else { return }
    interruptRescan()
    defer { startRescanIfReady() }
    beat = nil
    clearPractice()
    do {
      let practice = try Practice.create()
      dummy = practice
      rows.insert(Row(dummy: practice), at: 0)
      step = 1
      real = false
      UserDefaults.standard.set(true, forKey: "guided")
    } catch { show(tr("練習用キャッシュを作成できませんでした。", "Couldn’t create the practice cache.")) }
  }
  func clearPractice() {
    if rows.contains(where: \.practice) {
      do { try dummy?.finish() } catch { show(tr("練習用ファイルを片付けられませんでした。", "Couldn’t clean up the practice files.")) }
    }
    rows.removeAll(where: \.practice)
    undoStack.removeAll { $0.moved.first?.practice == true }
    expire()
    dummy = nil
  }
  func togglePractice() {
    guard !busy else { return }
    if real {
      tutorial()
    } else {
      clearPractice()
      real = true
    }
  }
  func next() {
    guard !busy else { return }
    clearPractice()
    step = 2
  }
  func skip() {
    guard !busy else { return }
    clearPractice()
    step = 0
    startRescanIfReady()
  }
  func copy(masked: Bool = false, row: Row? = nil) {
    let log = Report.text(row.map { [$0] } ?? rows, masked: masked, date: date, free: free)
    let board = NSPasteboard.general
    board.prepareForNewContents(with: .currentHostOnly)
    board.setString("WhatGrew", forType: .init("org.nspasteboard.ConcealedType"))
    guard board.setString(log, forType: .string) else {
      show(tr("コピーできませんでした。", "Couldn’t copy."))
      return
    }
    if step == 2 && !masked && row == nil { skip() }
    show(masked ? tr("パスを伏せてコピーしました", "Copied with paths hidden") : tr("コピーしました（実パスを含みます。外部共有には使わないでください）", "Copied with full paths. Do not share externally."))
  }
  func save() { export(image: false) }
  func receipt() { export(image: true) }
  private func export(image: Bool) {
    let panel = NSSavePanel()
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US_POSIX")
    format.dateFormat = "yyyyMMdd"
    panel.allowedContentTypes = [image ? .png : UTType(filenameExtension: "md") ?? .plainText]
    panel.nameFieldStringValue =
      "whatgrew-\(image ? "receipt" : "report")-\(format.string(from:Date())).\(image ? "png" : "md")"
    if !image { panel.message = tr("実パスを含みます。外部共有には使わないでください。", "Includes full paths. Do not share externally.") }
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      let data =
        image
        ? try Report.png(delta: delta, total: total, green: green)
        : Data(Report.text(rows, masked: false, date: date, free: free).utf8)
      try data.write(to: url, options: .atomic)
    } catch { show(tr("保存できませんでした。", "Couldn’t save.")) }
  }
}
