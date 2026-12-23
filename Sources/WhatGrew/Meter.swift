import Charts
import SwiftUI

struct Breakdown {
  let regenerable, review, moved: Int64
  var scale: Int64 { max(1, regenerable + review + moved) }

  func section(at position: Double?) -> Risk? {
    guard let position, position >= 0 else { return nil }
    if position < Double(regenerable) { return .green }
    return position < Double(regenerable + review) ? .yellow : nil
  }

  init(rows: [Row], moved: Int64, adjustment: Int64 = 0) {
    regenerable = rows.filter { $0.risk == .green && !$0.practice }.reduce(adjustment) {
      $0 + $1.bytes
    }
    review = rows.filter { $0.risk == .yellow }.reduce(0) { $0 + $1.bytes }
    self.moved = moved - adjustment
  }
}

func capacity(_ bytes: Int64) -> String {
  if bytes == 0 { return "0 KB" }
  if bytes < 1_000_000 { return String(format: "%.0f KB", Double(bytes) / 1000) }
  if bytes < 1_000_000_000 { return String(format: "%.1f MB", Double(bytes) / 1e6) }
  return gb(bytes)
}

struct CapacityBar: View {
  @AppStorage(AppLanguage.key) private var language = AppLanguage.system
  @ObservedObject var model: Model
  let adjustment: Int64
  @Binding var highlighted: Risk?
  var compact = false
  @State private var position: Double?
  @Environment(\.colorScheme) private var scheme

  private struct Portion: Identifiable {
    let id: String
    let risk: Risk?
    let bytes: Int64
    let color: Color
    let detail: String
    var label: String { risk?.title ?? tr("移動済み", "Moved") }
  }

  private func detail(_ risk: Risk) -> String {
    model.rows.filter { !$0.practice && $0.risk == risk }
      .sorted { $0.bytes > $1.bytes }
      .map { $0.name + "　" + capacity($0.bytes) }.joined(separator: "\n")
  }

  private func separator(at bytes: Int64, scale: Int64, width: CGFloat) -> some View {
    let x = width * CGFloat(bytes) / CGFloat(scale)
    return Rectangle().fill(Palette.canvas(scheme).opacity(compact ? 0.86 : 1)).frame(width: 2)
      .offset(x: x - 1).opacity(x > 2 && x < width - 2 ? 1 : 0)
  }

  var body: some View {
    let data = Breakdown(
      rows: model.rows, moved: model.movedBytes, adjustment: adjustment)
    let parts = [
      Portion(
        id: "再生成OK", risk: .green, bytes: data.regenerable,
        color: Risk.green.tint(scheme), detail: detail(.green)),
      Portion(
        id: "要確認", risk: .yellow, bytes: data.review, color: Risk.yellow.tint(scheme),
        detail: detail(.yellow)),
      Portion(
        id: "移動済み", risk: nil, bytes: data.moved, color: Color.secondary.opacity(0.42),
        detail: tr("前回の計測後にゴミ箱へ移動した容量", "Moved to Trash since the last scan")),
    ]
    VStack(spacing: 9) {
      Chart(parts) { part in
        BarMark(x: .value(tr("容量", "Size"), Double(part.bytes)), y: .value(tr("内訳", "Breakdown"), tr("整理対象", "Items")), height: .ratio(1))
          .foregroundStyle(part.color)
          .accessibilityLabel(part.label)
          .accessibilityValue(capacity(part.bytes))
      }
      .chartXScale(domain: 0...Double(data.scale))
      .chartXSelection(value: $position)
      .onChange(of: position) { _, x in highlighted = data.section(at: x) }
      .onHover { inside in
        if !inside {
          position = nil
          highlighted = nil
        }
      }
      .chartXAxis(.hidden).chartYAxis(.hidden).chartLegend(.hidden)
      .frame(height: compact ? 7 : 9)
      .overlay {
        GeometryReader { proxy in
          let end = data.regenerable + data.review
          if data.regenerable > 0 && data.review > 0 {
            separator(at: data.regenerable, scale: data.scale, width: proxy.size.width)
          }
          if end > 0 && data.moved > 0 {
            separator(at: end, scale: data.scale, width: proxy.size.width)
          }
        }.allowsHitTesting(false)
      }
      .background(Color.primary.opacity(0.07)).clipShape(Capsule())
      .accessibilityHidden(true)
      HStack(spacing: compact ? 12 : 17) {
        ForEach(parts) { part in
          if part.bytes > 0 || part.id != "移動済み" {
            HStack(spacing: 5) {
              Circle().fill(part.color).frame(width: 8, height: 8)
              if compact && data.moved > 0 {
                VStack(alignment: .trailing, spacing: 2) {
                  Text(part.label)
                  Text(capacity(part.bytes)).foregroundStyle(.primary.opacity(0.7)).monospacedDigit()
                }
              } else {
                Text(part.label)
                Text(capacity(part.bytes)).foregroundStyle(.primary.opacity(0.7)).monospacedDigit()
              }
              if !compact && highlighted != nil && highlighted == part.risk {
                Text(
                  Double(part.bytes) / Double(data.scale),
                  format: .percent.precision(.fractionLength(0))
                ).monospacedDigit().fontWeight(.medium)
              }
            }.contentShape(Rectangle()).onHover { inside in
              highlighted = inside ? part.risk : nil
            }.help(part.detail).accessibilityElement(children: .combine)
          }
        }.id(language)
        Spacer(minLength: 0)
        if !compact {
          Text(tr("空き容量はゴミ箱を空にしたあと増えます", "Empty the Trash to free up space.")).foregroundStyle(.primary.opacity(0.65)).font(
            .system(size: 11))
        }
      }.font(.system(size: compact ? 11 : 12)).lineLimit(1).minimumScaleFactor(0.9)
    }
  }
}
