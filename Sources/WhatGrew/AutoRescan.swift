import SwiftUI

extension Model {
  var autoScanning: Bool { autoTask != nil }
  var autoScanStatus: String {
    autoScanning ? tr("自動計測中", "Rescanning automatically") : ""
  }

  func setTerminating(_ value: Bool) {
    terminating = value
    if value { interruptRescan() }
    else { startRescanIfReady() }
  }

  func requestRescan() {
    rescanPending = true
    startRescanIfReady()
  }

  // 終了まで参照を残し、続けて別の操作を受けたときも同じタスクを待つ。
  @discardableResult func interruptRescan() -> Task<Void, Never>? {
    autoTask?.cancel()
    return autoTask
  }

  func startRescanIfReady() {
    guard rescanPending, autoTask == nil, let scanner, !terminating,
      canScan, !changingFiles, step == 0, agentReview == nil else { return }
    planExpiry?.cancel()
    if let plan = agentPlan, plan.expiresAt > now() {
      let delay = plan.expiresAt.timeIntervalSince(now())
      planExpiry = Task { [weak self] in
        try? await Task.sleep(for: .seconds(max(0, delay)))
        guard !Task.isCancelled, self?.agentPlan?.id == plan.id else { return }
        self?.startRescanIfReady()
      }
      return
    }
    autoTask = Task(priority: .utility) {
      defer {
        autoTask = nil
        startRescanIfReady()
      }
      do {
        try Task.checkCancellation()
        let result = try await scanner(true, directoryChanges)
        try Task.checkCancellation()
        rescanPending = false
        refreshFreeSpace()
        display(result, preservingOrder: true)
        feedback.weight(total)
        onUpdate?()
      } catch {
        guard !Task.isCancelled else { return }
        rescanPending = false
        scanDidFail()
      }
    }
  }

  static func keepingOrder<Item: Identifiable>(_ fresh: [Item], after previous: [Item]) -> [Item] {
    let byID = Dictionary(fresh.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    let old = Set(previous.map(\.id))
    return previous.compactMap { byID[$0.id] } + fresh.filter { !old.contains($0.id) }
  }
}

struct RescanLabel: View {
  let active: Bool

  var body: some View {
    Label {
      Text(tr("再スキャン", "Rescan"))
    } icon: {
      Image(systemName: "arrow.clockwise").opacity(active ? 0 : 1)
        .overlay {
          if active { ProgressView().controlSize(.mini).accessibilityHidden(true) }
        }
    }
  }
}
