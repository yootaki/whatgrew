import AppKit

func gb(_ bytes: Int64) -> String {
  String(format: "%.1f GB", Double(bytes) / 1e9)
}
func growth(_ delta: Int64?) -> String {
  guard let delta else { return tr("次回から表示", "From next scan") }
  if delta != 0 && delta.magnitude < 50_000_000 {
    let size = delta.magnitude < 1000 ? "\(delta.magnitude) B" : capacity(abs(delta))
    return (delta > 0 ? "+" : "−") + size
  }
  return (delta > 0 ? "+" : "") + gb(delta).replacingOccurrences(of: "-", with: "−")
}

struct Row: Identifiable {
  let sample: Sample?
  let ticket: Ticket?
  let bytes: Int64
  var practice: Bool { sample == nil }
  var movable: Bool { ticket != nil && risk == .green }
  var id: String { sample?.id ?? "practice" }
  var name: String { sample?.rule.localized.name ?? tr("練習用キャッシュ", "Practice cache") }
  var reason: String { sample?.rule.localized.reason ?? "" }
  var impact: String { sample?.rule.localized.impact ?? "" }
  var localOnly: Bool { id == "npx" || id.startsPath("npx/") || id.hasPrefix("gradle-") }
  var blocked: Bool { sample?.rule.risk == .green && ticket == nil }
  var risk: Risk { blocked ? .yellow : (sample?.rule.risk ?? .green) }
  var statusText: String {
    if blocked && id == "xcode" { return tr("最近の更新・保護対象など", "Recent or protected") }
    if blocked && sample?.rule.splitLength != nil { return tr("残り・移動対象外", "Remaining · excluded") }
    return blocked ? tr("保護対象または安全確認不可", "Protected or unverified") : risk.title
  }
  var delta: Int64? { sample?.delta }
  init(_ sample: Sample) {
    self.sample = sample
    ticket = sample.ticket
    bytes = sample.bytes
  }
  init(dummy: Practice) {
    sample = nil
    ticket = dummy.ticket
    bytes = 4 * 1024 * 1024
  }
}

enum Report {
  static func text(_ rows: [Row], masked: Bool, date: Date?, free: Int64?) -> String {
    func quote(_ value: String) -> String {
      let encoder = JSONEncoder()
      encoder.outputFormatting = .withoutEscapingSlashes
      return (try? String(decoding: encoder.encode(value), as: UTF8.self)) ?? "null"
    }
    func group(_ protected: Bool) -> String {
      let lines = rows.compactMap { row -> String? in
        guard !row.localOnly, let item = row.sample else { return nil }
        // 移動を止めた項目はAIにも操作を提案させない。
        let reportRisk: Risk = row.blocked ? .red : row.risk
        guard (reportRisk == .red) == protected else { return nil }
        return """
            - name: \(quote(row.name))
              risk: \(reportRisk.rawValue)
              path: \(quote(masked ? "[masked]" : item.rule.url.path))
              bytes: \(row.bytes)
              delta_bytes: \(row.delta.map(String.init) ?? "null")
              reason: \(quote(row.blocked ? row.statusText : row.reason))
              impact: \(quote(row.impact))
              command: \(quote(protected ? "" : item.rule.command))
          """
      }
      return lines.isEmpty ? " []" : "\n" + lines.joined(separator: "\n")
    }
    let instructions = tr("1. `rm" + """
       -rf` / `unlink` / `shred` など復元できない削除コマンドは禁止。ゴミ箱移動または記載の公式キャッシュ削除コマンドのみ。
      2. protected_items（赤）、設定・認証情報・skills・memory・.env・SSH鍵・起動中アプリが使用中のファイルには一切触れない。
      3. 実行前に対象・容量・影響・実行コマンドを一覧で提示し、ユーザー承認を得てから1項目ずつ実行する。
      4. 黄の項目は未コミット変更や必要履歴を先に読み取り専用コマンドで確認してから提案する。

      """, "1. `rm" + """
       -rf`, `unlink`, `shred` and all other irreversible deletion commands are forbidden. Only move items to Trash or use a listed official cache removal command.
      2. protected_items (red), settings, credentials, skills, memory, .env, SSH keys and files in use by running apps must never be touched.
      3. Before running anything, list targets, sizes, effects and commands. Get user approval, then proceed one item at a time.
      4. For yellow items, use read-only checks for uncommitted changes and history worth keeping before proposing a cleanup.

      """)
    return instructions + """

      WhatGrew / macOS \(ProcessInfo.processInfo.operatingSystemVersion.majorVersion) / \(tr("計測", "Scanned")) \(date?.ISO8601Format() ?? tr("未計測", "Not scanned")) / \(tr("空き容量", "Free")) \(free.map(gb) ?? tr("不明", "Unknown"))

      ```yaml
      schema_version: 2
      path_mode: "\(masked ? "masked" : "full_path")"
      items:\(group(false))
      protected_items:\(group(true))
      ```
      """
  }

  @MainActor static func png(delta: Int64?, total: Int64, green: Int64) throws -> Data {
    let image = NSImage(size: NSSize(width: 640, height: 400))
    image.lockFocus()
    NSColor(red: 1, green: 0.98, blue: 0.94, alpha: 1).setFill()
    NSRect(origin: .zero, size: image.size).fill()
    if let cat = Sprites.box.first, let context = NSGraphicsContext.current?.cgContext {
      context.interpolationQuality = .none
      context.draw(cat, in: CGRect(x: 488, y: 280, width: 112, height: 112))
    }
    func draw(_ text: String, _ y: CGFloat, _ size: CGFloat, _ right: Bool = false) {
      let style = NSMutableParagraphStyle()
      style.alignment = right ? .right : .left
      (text as NSString).draw(
        in: NSRect(x: 40, y: y, width: 560, height: 60),
        withAttributes: [
          .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .medium),
          .foregroundColor: NSColor(white: 0.13, alpha: 1), .paragraphStyle: style,
        ])
    }
    draw(tr("WhatGrew　容量レシート", "WhatGrew Storage Receipt"), 300, 26)
    for (index, pair) in [(tr("今週の増分", "7-day change"), delta == nil ? "—" : growth(delta)), (tr("整理対象", "Cleanup total"), gb(total)), (tr("再生成できる項目", "Rebuildable items"), gb(green))]
      .enumerated()
    {
      let y = CGFloat(205 - index * 72)
      draw(pair.0, y, 21)
      draw(pair.1, y, 28, true)
    }
    image.unlockFocus()
    guard let data = image.tiffRepresentation,
      let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:])
    else { throw CocoaError(.fileWriteUnknown) }
    return png
  }
}
