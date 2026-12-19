import SwiftUI

enum MenuMode {
    case summary, choosing, consulting, restored, expired

    var confirmation: String? {
        switch self {
        case .restored: "元に戻しました"
        case .expired: "取り消し時間が終了しました"
        default: nil
        }
    }

    // 元に戻すボタンの位置に別の移動ボタンがすぐ現れるのを避ける。
    mutating func update(previous: Date?, deadline: Date?, restored: Bool, now: Date = Date()) {
        self = .summary
        guard let previous, deadline == nil else { return }
        if restored { self = .restored }
        else if previous <= now { self = .expired }
    }
}

struct Popover: View {
    @ObservedObject var model: Model
    let open: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorScheme) private var scheme
    @State var mode: MenuMode = .summary

    static func ranked(_ rows: [Row], byGrowth: Bool) -> (rows: [Row], byGrowth: Bool) {
        let measured = rows.filter { !$0.practice }
        let increased = measured.filter { ($0.delta ?? 0) > 0 }
        if byGrowth && !increased.isEmpty {
            return (Array(increased.sorted { ($0.delta ?? 0) > ($1.delta ?? 0) }.prefix(3)), true)
        }
        return (Array(measured.sorted { $0.bytes > $1.bytes }.prefix(3)), false)
    }

    private var lastReading: String {
        guard let date = model.date else { return "未計測" }
        let style = Date.FormatStyle.dateTime.locale(Locale(identifier: "ja_JP"))
        if Calendar.current.isDateInToday(date) {
            return "最終計測 " + date.formatted(style.hour().minute())
        }
        return date.formatted(style.month(.defaultDigits).day().hour().minute()) + " 計測"
    }

    var body: some View {
        let targets = model.menuTargets
        let realLesson = model.step == 1 && model.real
        let individual = mode == .choosing || (mode == .summary && realLesson && model.deadline == nil)
        VStack(spacing: 14) {
            header
            if let review = model.agentReview {
                AgentReviewView(model: model, review: review)
            } else if mode == .consulting {
                consultation
            } else {
                summary
                Divider()
                if individual && !targets.isEmpty {
                    targetList(targets, realLesson: realLesson)
                } else {
                    ranking(canChoose: model.step == 0 && !targets.isEmpty && mode == .summary)
                }
            }
            if !model.notice.isEmpty && !model.notice.hasSuffix("軽くなりました") {
                Text(model.notice).font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.busy {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(model.pendingIDs.isEmpty ? "計測中…" : "ゴミ箱に移動中…")
                }.frame(height: 35)
            }
            if let deadline = model.deadline {
                undoBar(deadline)
            } else if !model.busy && model.agentReview == nil && mode != .consulting {
                actions(targets, realLesson: realLesson)
            }
        }
        .padding(18)
        .frame(width: 320)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: model.deadline) { previous, deadline in
            mode.update(previous: previous, deadline: deadline, restored: previous == model.restoredDeadline)
        }
        .task(id: mode) {
            guard mode.confirmation != nil else { return }
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { mode = .summary }
        }
        .onChange(of: model.step) { _, _ in mode = .summary }
        .onChange(of: model.agentReview?.id) { _, id in
            if id != nil { mode = .summary }
        }
        .onDisappear {
            if mode != .consulting || model.agentPlan == nil { mode = .summary }
        }
    }

    private var header: some View {
        HStack(spacing: 9) {
            StorageMark(size: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text("WhatGrew").font(.system(size: 16, weight: .semibold, design: .rounded))
                Text(lastReading).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.85)
            }
            Spacer(minLength: 0)
            if model.agentReview == nil && mode == .consulting {
                Button("戻る") { mode = .summary }.buttonStyle(.link)
            } else if model.step == 0 && model.agentReview == nil && model.deadline == nil && !model.menuTargets.isEmpty {
                Button("AIに相談") { mode = .consulting }
                    .buttonStyle(.link)
                    .font(.callout.weight(.medium))
                    .fixedSize()
                    .disabled(model.busy)
            }
            Button(action: open) {
                HStack(spacing: 4) {
                    Text("開く")
                    Image(systemName: "arrow.up.right").font(.caption.weight(.semibold))
                }
            }
            .buttonStyle(ActionStyle(compact: true))
            .accessibilityLabel("WhatGrewを開く")
        }
    }

    private var consultation: some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider()
            HStack {
                Label("今日の片付け", systemImage: "sparkles").font(.headline)
                Spacer()
                Text("再生成OK \(model.menuTargets.count)件")
                    .font(.callout).foregroundStyle(.secondary)
                Text(capacity(model.green)).monospacedDigit().fontWeight(.medium)
            }
            Text("依頼文をコピーして相談先を開きます。内容を確認してから貼り付けてください。")
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                ForEach(ChatProvider.allCases, id: \.self) { provider in
                    Button { model.copyDailyPlan(for: provider) } label: {
                        HStack(spacing: 3) {
                            Text(provider.rawValue)
                            Image(systemName: "arrow.up.right").font(.caption2)
                        }.frame(maxWidth: .infinity)
                    }.buttonStyle(ActionStyle(compact: true))
                }
            }
            HStack {
                Label("パスなし・自動送信なし", systemImage: "lock")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("依頼文だけコピー") { model.copyDailyPlan() }.buttonStyle(.link)
            }.font(.callout)
            Divider()
            Group {
                if let plan = model.agentPlan {
                    Text("AIの回答をコピーして、\(plan.expiresAt, style: .time)までに候補を確認してください。")
                } else {
                    Text("AIの回答をコピーして、ここで候補を確認します。依頼文の有効期限は最長10分です。")
                }
            }.font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: model.pasteAgentReply) {
                Label("回答を読み込む", systemImage: "doc.on.clipboard")
                    .frame(maxWidth: .infinity)
            }.buttonStyle(ActionStyle(primary: true))
        }
        .disabled(model.busy || model.menuTargets.isEmpty || model.step != 0 || model.deadline != nil)
    }

    private var summary: some View {
        TimelineView(.animation(minimumInterval: 1/60, paused: reduced || model.beat == nil)) { clock in
            let adjustment = reduced ? 0 : model.beat.map {
                $0.adjustment(at: max(0, clock.date.timeIntervalSince($0.start)))
            } ?? 0
            VStack(spacing: 14) {
                HStack(alignment: .lastTextBaseline, spacing: 8) {
                    Measure(label: "今週の増分", value: growth(model.delta), size: 29)
                    Spacer(minLength: 0)
                    Measure(label: "整理対象合計", value: capacity(model.total + adjustment), size: 21, down: model.down)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("整理対象合計 " + capacity(model.total))
                }
                CapacityBar(model: model, adjustment: adjustment, highlighted: .constant(nil), compact: true)
            }
        }
    }

    private func ranking(canChoose: Bool) -> some View {
        let (top, byGrowth) = Self.ranked(model.rows, byGrowth: model.delta != nil)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(byGrowth ? "今週の増分が大きい項目" : "容量の大きい項目")
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if canChoose {
                    Button("個別に選ぶ") { mode = .choosing }
                        .buttonStyle(.link).disabled(model.busy)
                } else if model.step != 0 && model.deadline == nil {
                    Button("スキップ", action: model.skip)
                        .buttonStyle(.link).disabled(model.busy)
                }
            }
            .font(.callout.weight(.medium))
            ForEach(top) { row in
                HStack(spacing: 8) {
                    ToolGlyph(row: row, size: 25)
                    Text(row.name).lineLimit(1)
                    if row.risk == .red {
                        Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary)
                            .accessibilityLabel("保護中")
                    }
                    Spacer(minLength: 0)
                    Text(byGrowth ? growth(row.delta) : capacity(row.bytes))
                        .monospacedDigit().fontWeight(.medium).fixedSize()
                }
                .accessibilityElement(children: .combine)
            }
            if top.isEmpty {
                Text(model.busy ? "計測中…" : "表示できる項目はありません")
                    .foregroundStyle(.secondary).frame(height: 25)
            }
        }
    }

    private func targetList(_ targets: [Row], realLesson: Bool) -> some View {
        VStack(spacing: 8) {
            HStack {
                Text(realLesson ? "練習する実ファイルを1件選択" : "再生成OK・個別にゴミ箱へ")
                    .foregroundStyle(.secondary)
                Spacer()
                if realLesson {
                    Button("スキップ", action: model.skip).disabled(model.busy)
                } else {
                    Button("戻る") { mode = .summary }
                }
            }
            .font(.callout.weight(.medium)).buttonStyle(.link)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(targets) { row in
                        HStack(spacing: 8) {
                            ToolGlyph(row: row, size: 25)
                            Text(row.name).lineLimit(1).help(row.name)
                            Spacer(minLength: 0)
                            Text(capacity(row.bytes)).monospacedDigit().fixedSize()
                            Button { model.trashFromMenu(row) } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(ActionStyle(compact: true))
                            .accessibilityLabel("\(row.name)をゴミ箱へ")
                            .help("\(row.name)をゴミ箱へ")
                            .disabled(model.busy)
                        }
                        .frame(height: 36)
                    }
                }
            }
            .frame(height: CGFloat(min(4, targets.count)) * 36)
        }
    }

    @ViewBuilder private func actions(_ targets: [Row], realLesson: Bool) -> some View {
        if let confirmation = mode.confirmation {
            Text(confirmation).foregroundStyle(.secondary).frame(height: 35)
        } else if model.needsPracticeRestart {
            Button("もう一度練習", action: model.tutorial).buttonStyle(ActionStyle())
        } else if model.step == 2 {
            Button("WhatGrewで練習を続ける", action: open).buttonStyle(ActionStyle())
        } else if targets.isEmpty {
            Label("片付けられる項目はありません", systemImage: "checkmark.circle")
                .foregroundStyle(.secondary).frame(height: 35)
        } else if !realLesson && mode == .summary {
            let total = targets.reduce(0) { $0 + $1.bytes }
            let label = targets[0].practice ? "練習用をゴミ箱へ" : "再生成OK \(targets.count)件をゴミ箱へ"
            Button { model.trashFromMenu(targets) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "trash")
                    Text(label)
                    Spacer(minLength: 0)
                    Text(capacity(total)).fixedSize()
                }.frame(maxWidth: .infinity)
            }
            .buttonStyle(ActionStyle(primary: true))
            .help(targets.map(\.name).joined(separator: "、"))
        }
    }

    private func undoBar(_ deadline: Date) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Risk.green.tint(scheme))
                    .symbolEffect(.bounce, options: .nonRepeating, value: reduced ? nil : model.deadline)
                Text("直前の移動 \(capacity(model.undoBytes))")
                    .font(.callout.weight(.medium)).monospacedDigit()
                Spacer(minLength: 3)
                Button("元に戻す ⌘Z", action: model.undo)
                    .keyboardShortcut("z").buttonStyle(ActionStyle(compact: true))
            }
            TimelineView(.periodic(from: .now, by: 0.1)) { clock in
                let seconds = max(0, deadline.timeIntervalSince(clock.date))
                Capsule().fill(.primary.opacity(0.1)).frame(height: 3)
                    .overlay(alignment: .leading) {
                        Capsule().fill(Risk.green.tint(scheme))
                            .scaleEffect(x: min(1, seconds / Model.undoInterval), anchor: .leading)
                    }
                    .accessibilityElement()
                    .accessibilityLabel("取り消し可能な残り時間")
                    .accessibilityValue("\(Int(ceil(seconds)))秒")
            }
        }
    }
}

private struct AgentReviewView: View {
    @ObservedObject var model: Model
    let review: AgentReview
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider()
            HStack {
                Image(systemName: "sparkles").foregroundStyle(.blue)
                Text("AIの提案").font(.headline)
                Spacer()
                Button("見送る", action: model.cancelReview)
                    .buttonStyle(.link).disabled(model.busy)
            }
            ForEach(review.rows) { row in
                HStack(spacing: 9) {
                    ToolGlyph(row: row, size: 28)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(row.name).fontWeight(.medium)
                            Spacer(minLength: 4)
                            Text(capacity(row.bytes)).monospacedDigit().fixedSize()
                        }
                        Text(row.impact).font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }.accessibilityElement(children: .combine)
            }
            Divider()
            if !model.busy {
                TimelineView(.periodic(from: review.approvableAt, by: 1)) { _ in
                    let now = Date()
                    if now < review.approvableAt || model.canApprove(review, now: now) {
                        approval.disabled(now < review.approvableAt)
                    } else {
                        Text("この提案は無効です。見送ってから新しい候補を取得してください。")
                            .font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private var approval: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                Image(systemName: "arrow.clockwise").foregroundStyle(Risk.green.tint(scheme))
                Text("再生成OKのみ ・ 15秒以内なら元に戻せます")
            }.font(.callout).foregroundStyle(.secondary)
            Button { model.approveReview(review) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "trash")
                    Text("この\(review.rows.count)件をゴミ箱へ")
                    Spacer(minLength: 0)
                    Text(capacity(review.rows.reduce(0) { $0 + $1.bytes })).fixedSize()
                }.frame(maxWidth: .infinity)
            }
            .buttonStyle(ActionStyle(primary: true))
        }
    }
}
