import AppKit
import SwiftUI

struct Measure: View {
    let label: String
    let value: String
    var size: CGFloat = 23
    var down: Bool?
    @Environment(\.accessibilityReduceMotion) private var reduced

    private var number: Text {
        let parts = value.split(separator: " ")
        guard parts.count == 2 else {
            return Text(value).font(.system(size: min(size, 21), weight: .semibold))
        }
        return Text(parts[0]).font(.system(size: size, weight: .semibold, design: .rounded))
            + Text(" " + parts[1]).font(.system(size: size * 0.62, weight: .medium, design: .rounded))
                .foregroundColor(.secondary)
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 3) {
            Text(label).foregroundStyle(.secondary).font(.callout.weight(.medium))
            number
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
                .contentTransition(reduced || down == nil ? .identity : .numericText(countsDown: down == true))
                .animation(reduced || down == nil ? nil : .easeOut(duration: 0.18), value: value)
        }
        .accessibilityElement(children: .combine)
    }
}

struct MainView: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var model: Model
    @State private var selected: String?
    @State private var hovered: String?
    @State private var highlighted: Risk?
    @State private var expanded: Set<String> = []
    @Environment(\.accessibilityReduceMotion) private var reduced
    @FocusState private var focused: Bool

    private var spring: Animation {
        reduced ? .easeOut(duration: 0.15) : .spring(duration: 0.28, bounce: 0.12)
    }

    var sampleTime: Double? = nil

    var body: some View {
        TimelineView(.animation(minimumInterval: 1/60, paused: model.beat == nil || sampleTime != nil)) { clock in
            let time = sampleTime ?? model.beat.map { max(0, clock.date.timeIntervalSince($0.start)) } ?? 2.2
            layout(time).transaction { if sampleTime != nil { $0.disablesAnimations = true } }
        }
    }

    private func layout(_ time:Double) -> some View {
        VStack(spacing: 0) {
            heading(time)
            if model.step != 0 { tutorial }
            VStack(spacing: 0) {
                columnHeaders
                Divider()
                rows(time)
            }
            .background(Palette.surface(scheme))
            .clipShape(RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(.primary.opacity(0.085), lineWidth: 0.8))
            .padding(.horizontal, 16)
            if !model.notice.isEmpty && !(model.deadline != nil && model.notice.hasSuffix("軽くなりました")) {
                Text(model.notice).font(.callout).monospacedDigit().multilineTextAlignment(.trailing)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.horizontal, 22).padding(.vertical, 6)
                    .accessibilityLabel(model.notice)
            }
            VStack(spacing: 0) {
                if let deadline = model.deadline {
                    undoBar(deadline)
                        .transition(reduced ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(spring, value: model.deadline)
            actions
        }
        .frame(width: 760, height: 540)
        .background(Palette.canvas(scheme))
        .tint(.blue)
        .onAppear { focused = true }
        .onKeyPress("c", phases: .down) { key in
            guard key.modifiers == .command else { return .ignored }
            model.copy(masked: true)
            return .handled
        }
        .onKeyPress(.downArrow) { move(1); return .handled }
        .onKeyPress(.upArrow) { move(-1); return .handled }
        .onKeyPress(.return, phases: .down) { _ in
            guard let row = model.rows.first(where: { $0.id == selected }) else { return .ignored }
            if row.risk == .yellow { toggle(row) }
            else if canTrash(row) { model.trash(row) }
            return .handled
        }
        .onExitCommand {
            if let selected, expanded.contains(selected) { expanded.remove(selected) }
            else if selected != nil { selected = nil }
            else { NSApp.keyWindow?.performClose(nil) }
        }
    }

    private func heading(_ time: Double) -> some View {
        let adjustment = reduced ? 0 : model.beat?.adjustment(at: time) ?? 0
        let finish = model.beat?.finish ?? 0
        let pulse = model.beat == nil || reduced ? 0 : max(0, 1 - abs(time - finish) / 0.25)
        return VStack(spacing: 16) {
            HStack(spacing: 16) {
                StorageMark(size: 52)
                    .background {
                        RadialGradient(colors: [Color.blue.opacity(0.13), .clear], center: .center,
                                        startRadius: 1, endRadius: 78)
                            .frame(width: 156, height: 156).allowsHitTesting(false)
                    }
                Measure(label: "今週の増分", value: growth(model.delta), size: 32)
                Spacer(minLength: 4)
                Measure(label: "整理対象合計", value: capacity(model.total + adjustment), down: model.down)
                    .scaleEffect(1 + 0.19 * pulse * pulse, anchor: .trailing)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("整理対象合計 " + capacity(model.total))
                Divider().frame(height: 30).padding(.horizontal, 6)
                Measure(label: "空き容量", value: model.free.map(gb) ?? "—")
                Spacer(minLength: 4)
                HStack(spacing: 14) {
                    Button(action: model.scan) {
                        if model.busy { ProgressView().controlSize(.small) }
                        else { Image(systemName: "arrow.clockwise") }
                    }
                    .buttonStyle(.plain).help("再スキャン ⌘R").accessibilityLabel("再スキャン")
                    .keyboardShortcut("r").disabled(model.busy || model.deadline != nil)
                    options
                }
                .font(.system(size: 15, weight: .medium))
                .padding(.horizontal, 13).frame(height: 34)
                .background(Palette.surface(scheme), in: Capsule())
                .overlay(Capsule().strokeBorder(.primary.opacity(0.08), lineWidth: 0.8))
            }
            CapacityBar(model: model, adjustment: adjustment, highlighted: $highlighted)
        }
        .padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 14)
    }

    @AppStorage("agentEnabled") private var agentEnabled = false

    private var options: some View {
        Menu {
            Button("パスを伏せてコピー") { model.copy(masked: true) }.keyboardShortcut("c")
            Button("ファイルに保存…", action: model.save)
            Button("容量レシート画像を書き出し…", action: model.receipt)
            Divider()
            Button("チュートリアルをやり直す", action: model.tutorial)
                .disabled(model.busy || model.deadline != nil)
            Toggle("ローカルAIコマンドを許可", isOn: $agentEnabled)
            Toggle("触覚フィードバック", isOn: $model.haptics)
            Toggle("効果音", isOn: $model.sound)
            Divider()
            Button("WhatGrew を終了") { NSApp.terminate(nil) }.keyboardShortcut("q").disabled(model.busy)
        } label: {
            Image(systemName: "ellipsis.circle").font(.title3)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("その他")
    }

    private var tutorial: some View {
        HStack(spacing: 10) {
            Text("\(model.step) / 2").fontWeight(.semibold).monospacedDigit()
                .foregroundStyle(Color.blue)
            if model.step == 1 {
                if model.needsPracticeRestart {
                    Text("元に戻せる時間が過ぎました")
                } else if model.deadline != nil {
                    Text("下の「元に戻す」を押しましょう")
                } else {
                    Text(model.real ? "「再生成OK」を1件ゴミ箱へ移しましょう" : "練習用キャッシュの「ゴミ箱へ」を押しましょう")
                }
                Spacer()
                if model.needsPracticeRestart {
                    Button("もう一度練習", action: model.tutorial).disabled(model.busy)
                } else {
                    Button(model.real ? "練習用に戻す" : "実ファイルで試す", action: model.togglePractice)
                        .disabled(model.deadline != nil || model.busy)
                }
                Button("次へ", action: model.next).disabled(model.busy)
            } else {
                Text("実パス付きのログをコピーして完了です。外部には貼り付けないでください。")
                Spacer()
                Button("もう一度練習",action:model.tutorial).disabled(model.busy || model.deadline != nil)
            }
            Button("スキップ", action: model.skip).disabled(model.busy)
        }
        .controlSize(.small).font(.callout)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Color.blue.opacity(0.085), in: RoundedRectangle(cornerRadius: 11))
        .padding(.horizontal, 16).padding(.bottom, 8)
    }

    private var columnHeaders: some View {
        HStack(spacing: 12) {
            Text("ツールと項目").frame(maxWidth: .infinity, alignment: .leading)
            Text("今週の増分").frame(width: 105, alignment: .trailing)
            Text("現在の容量").frame(width: 105, alignment: .trailing)
            Color.clear.frame(width: 105, height: 1)
        }
        .font(.system(size: 11, weight: .medium)).foregroundStyle(.primary.opacity(0.67))
        .padding(.horizontal, 16).frame(height: 33)
    }

    private func rows(_ time:Double) -> some View {
        let effect = reduced ? nil : model.beat
        let animating = effect.map { time < $0.finish } ?? false
        let visible = animating && effect?.undo == false ? effect?.before ?? model.rows : model.rows
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(visible) { row in
                        if animating, let effect, effect.ids.contains(row.id) {
                            let progress = effect.fold(row.id,at:time)
                            item(row, confirmation: effect.undo ? nil : progress)
                                .modifier(CollapsingRow(progress:progress, undo:effect.undo)).id(row.id)
                        } else {
                            item(row).id(row.id)
                        }
                    }
                }

            }
            .focusable().focusEffectDisabled().focused($focused)
            .onChange(of: selected) { _, id in if let id { proxy.scrollTo(id) } }
            .overlay {
                if visible.isEmpty {
                    if model.busy { ProgressView("容量を計測中…") }
                    else { Text("表示できる項目はありません").foregroundStyle(.secondary) }
                }
            }
        }
    }

    private func item(_ row: Row, confirmation: Double? = nil) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                ToolGlyph(row: row)
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.name).fontWeight(.medium).lineLimit(1)
                    HStack(spacing: 4) {
                        Image(systemName: row.risk.symbol)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(row.risk.tint(scheme)).accessibilityHidden(true)
                        Text(row.risk.title).font(.system(size: 11)).foregroundStyle(.primary.opacity(0.65))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(row.delta == nil ? "—" : growth(row.delta))
                    .foregroundStyle(row.delta == nil ? Color.secondary : Color.primary)
                    .frame(width: 105, alignment: .trailing)
                Text(capacity(row.bytes))
                    .foregroundStyle(.primary.opacity(0.72)).frame(width: 105, alignment: .trailing)
                Group {
                    if let confirmation, confirmation > 0 {
                        let p = min(1, confirmation * 3.8)
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 26, weight: .bold)).foregroundStyle(Risk.green.tint(scheme))
                            .scaleEffect(1 - 0.92 * exp(-3 * p) * cos(10 * p))
                            .frame(width: 74, height: 32)
                    } else if model.pendingIDs.contains(row.id) {
                        ProgressView().controlSize(.small).frame(width: 74, height: 32)
                    } else {
                        controls(row)
                    }
                }.frame(width: 105, alignment: .trailing)
            }
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
            .padding(.horizontal, 16).frame(height: CollapsingRow.height - 1)
            .contentShape(Rectangle())
            .onTapGesture {
                selected = row.id
                focused = true
                if row.risk == .yellow { withAnimation(spring) { toggle(row) } }
            }
            .onHover { inside in
                if inside { hovered = row.id }
                else if hovered == row.id { hovered = nil }
            }
            if row.risk == .yellow && expanded.contains(row.id) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("なぜ増えたか　").bold() + Text(row.reason)
                    Text("消すと何が起きるか　").bold() + Text(row.impact)
                    Button("この項目をAIログでコピー（実パス付き）") { model.copy(row: row) }
                }
                .font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 64).padding(.trailing, 24).padding(.bottom, 14)
                .transition(.opacity)
            }
            Divider().frame(height: 1).padding(.leading, 60)
        }
        .background(highlighted == row.risk && !row.practice ? row.risk.tint(scheme).opacity(0.08) : Color.clear)
        .background(selected == row.id ? Color.blue.opacity(0.11) :
                        Color.primary.opacity(hovered == row.id ? 0.04 : 0))
    }

    @ViewBuilder private func controls(_ row: Row) -> some View {
        switch row.risk {
        case .green:
            Button { model.trash(row) } label: {
                Label("ゴミ箱へ", systemImage: "trash")
            }.buttonStyle(ActionStyle(compact: true)).disabled(!canTrash(row))
        case .yellow:
            Button {
                withAnimation(spring) { toggle(row) }
            } label: {
                HStack(spacing: 6) {
                    Text("詳細")
                    Image(systemName: expanded.contains(row.id) ? "chevron.up" : "chevron.down").font(.caption)
                }.font(.callout).padding(.horizontal, 10).frame(height: 27).contentShape(Rectangle())
            }.buttonStyle(.plain)
        case .red:
            Image(systemName: "lock.fill").foregroundStyle(.secondary).accessibilityLabel("保護中")
        }
    }

    private func canTrash(_ row: Row) -> Bool {
        row.risk == .green && row.movable && !model.busy && model.step != 2 &&
            (model.step != 1 || (model.real != row.practice && model.deadline == nil))
    }

    private func move(_ direction: Int) {
        guard !model.rows.isEmpty else { return }
        let end = model.rows.count - 1
        let index = model.rows.firstIndex { $0.id == selected } ?? (direction == 1 ? -1 : end + 1)
        selected = model.rows[min(end, max(0, index + direction))].id
    }

    private func toggle(_ row: Row) {
        if !expanded.insert(row.id).inserted { expanded.remove(row.id) }
    }

    private func undoBar(_ deadline: Date) -> some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3).foregroundStyle(Risk.green.tint(scheme))
                    .symbolEffect(.bounce, options: .nonRepeating, value: reduced ? nil : model.deadline)
                Text(model.notice.hasSuffix("軽くなりました") ? model.notice : "ゴミ箱に移動しました")
                    .fontWeight(.medium).monospacedDigit()
                Spacer()
                Button("元に戻す ⌘Z", action: model.undo)
                    .keyboardShortcut("z").buttonStyle(ActionStyle())
            }
            .padding(.horizontal, 22).padding(.vertical, 6)
            TimelineView(.periodic(from: .now, by: 0.1)) { context in
                ProgressView(value: min(1, max(0, deadline.timeIntervalSince(context.date) / Model.undoInterval)))
                    .progressViewStyle(.linear).tint(Risk.green.tint(scheme)).controlSize(.mini)
            }
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 16).padding(.top, 8)
    }

    private var actions: some View {
        HStack {
            Button(action: model.trashAll) {
                Label("再生成OKをすべて片付ける（\(capacity(model.green))）", systemImage: "trash")
            }
            .buttonStyle(ActionStyle(primary: true))
            .disabled(model.busy || model.step != 0 || model.green == 0)
            Spacer()
            Button { model.copy() } label: {
                Label("AIに渡すログをコピー（実パス付き）", systemImage: "doc.on.doc")
            }
            .buttonStyle(ActionStyle())
            .help("外部共有には、メニューバーの「AIに相談」を使ってください")
        }
        .padding(.horizontal, 18).frame(height: 65)
    }
}
