import SwiftUI

// データは即座に確定し、画面だけが成功した操作を追いかける。
struct Beat: Identifiable {
  let id = UUID()
  let start: Date
  private let initial: [String: Double]
  private let sizes: [Int64]
  let before, after: [Row]
  let ids: [String]
  let undo, practice: Bool
  let amount: Int64
  var count: Int { ids.count }
  var level: Int {
    practice
      ? 4
      : [100_000_000, 1_000_000_000, 5_000_000_000, 10_000_000_000].filter { amount >= $0 }.count
  }

  init(
    before: [Row], after: [Row], changed: [Row], undo: Bool, previous: Beat? = nil,
    now: Date = Date()
  ) {
    start = now
    sizes = changed.map(\.bytes)
    if undo, let previous, !previous.undo {
      let elapsed = now.timeIntervalSince(previous.start)
      initial = Dictionary(
        uniqueKeysWithValues: previous.ids.map { ($0, previous.fold($0, at: elapsed)) })
    } else {
      initial = [:]
    }
    self.before = before
    self.after = after
    self.undo = undo
    ids = changed.map(\.id)
    practice = changed.contains(where: \.practice)
    amount = changed.reduce(0) { $0 + $1.bytes }
  }

  static let delay = 0.085
  static let duration = 0.56
  var finish: Double { Self.duration + Self.delay * Double(max(0, count - 1)) }

  func fold(_ id: String, at elapsed: Double) -> Double {
    guard let index = ids.firstIndex(of: id) else { return 0 }
    let rank = undo ? count - index - 1 : index
    let t = min(1, max(0, (elapsed - Self.delay * Double(rank)) / Self.duration))
    return undo ? (initial[id] ?? 1) * (1 - t) : t
  }

  // 与えられた時点で、確定済みの合計に戻して描く分だけを算出する。
  func adjustment(at elapsed: Double) -> Int64 {
    guard !practice, elapsed < finish else { return 0 }
    var pending: Int64 = 0
    for (id, size) in zip(ids, sizes) {
      let t = fold(id, at: elapsed)
      let progress = t * t * (3 - 2 * t)
      let removed = Int64((Double(size) * progress).rounded())
      pending += undo ? -removed : size - removed
    }
    return pending
  }
}

struct CollapsingRow: ViewModifier {
  static let height: CGFloat = 51
  @Environment(\.colorScheme) private var scheme
  let progress: Double
  let undo: Bool
  func body(content: Content) -> some View {
    let t = min(1, max(0, (progress - 0.32) / 0.68))
    let remaining = 1 - t * t * (3 - 2 * t)
    let tone = undo ? Palette.action : Risk.green.tint(scheme)
    content
      .background(tone.opacity(0.29 * sin(.pi * progress)))
      .opacity(sqrt(remaining))
      .scaleEffect(0.08 + 0.92 * remaining, anchor: .trailing)
      .frame(height: Self.height * remaining)
      .clipped()
      .allowsHitTesting(false)
      .accessibilityHidden(true)
  }
}
