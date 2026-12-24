import AppKit
import SwiftUI

struct Measure: View {
    let label: String
    let value: String
    var size: CGFloat = 23
    var down: Bool?
    var alignment: HorizontalAlignment = .trailing
    @Environment(\.accessibilityReduceMotion) private var reduced

    private var number: Text {
        let parts = value.split(separator: " ")
        guard parts.count == 2, parts[0].contains(where: { $0.isNumber }) else {
            return Text(value).font(.system(size: min(size, 21), weight: .semibold))
        }
        return Text(parts[0]).font(.system(size: size, weight: .semibold, design: .rounded))
            + Text(" " + parts[1]).font(.system(size: size * 0.62, weight: .medium, design: .rounded))
                .foregroundColor(.secondary)
    }

    var body: some View {
        VStack(alignment: alignment, spacing: 3) {
            Text(label).foregroundStyle(Color.secondary).font(.callout.weight(.medium))
            number
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
                .contentTransition(reduced || down == nil ? .identity : .numericText(countsDown: down == true))
                .animation(reduced || down == nil ? nil : .easeOut(duration: 0.18), value: value)
        }
        .accessibilityElement(children: .combine)
    }
}

struct WindowAppearance: NSViewRepresentable {
    let scheme: ColorScheme

    final class Anchor: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.appearance = appearance
        }
    }

    func makeNSView(context: Context) -> Anchor { Anchor() }

    func updateNSView(_ view: Anchor, context: Context) {
        let appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        view.appearance = appearance
        if view.window?.appearance?.name != appearance?.name {
            view.window?.appearance = appearance
        }
    }
}

struct MainView: View {
    private var scheme: ColorScheme { theme.scheme }
    @AppStorage(AppLanguage.key) private var language = AppLanguage.system
    @ObservedObject var model: Model
    @AppStorage("daylightTheme") private var themeSetting = "auto"
    @State private var now = Date()
    private var theme: Daylight {
        Daylight.resolve(themeSetting, hour: Calendar.current.component(.hour, from: now))
    }
    @State private var showingDevelopment = false
    @State private var selected: String?
    @State private var selectedTicket: Ticket?
    @State private var hovered: String?
    @State private var highlighted: Risk?
    @State private var expanded: Set<String> = []
    @Environment(\.accessibilityReduceMotion) private var reduced
    private enum Focus: Hashable { case list, action(String), copy(String) }
    @FocusState private var focus: Focus?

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
            .background(.primary.opacity(0.045))
            .clipShape(RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(.white.opacity(0.23), lineWidth: 0.8))
            .padding(.horizontal, 16)
            notice
            VStack(spacing: 0) {
                if let deadline = model.deadline {
                    UndoBar(model: model, deadline: deadline)
                        .transition(reduced ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(spring, value: model.deadline)
            actions
        }
        .frame(width: 760, height: 540)
        .modifier(DaylightSurface(theme: theme, window: true))
        .background(WindowAppearance(scheme: theme.scheme))
        .onReceive(Timer.publish(every: 30, on: .main, in: .common).autoconnect()) { now = $0 }
        .environment(\.locale, language.locale)
        .tint(theme.colors.ink)
        .sheet(isPresented: $showingDevelopment) { DevelopmentView(model: model, theme: theme) }
        .onAppear { focus = .list }
        .onKeyPress("c", phases: .down) { key in
            guard key.modifiers == .command else { return .ignored }
            model.copy(masked: true)
            return .handled
        }
        .onKeyPress(.downArrow) { move(1); return .handled }
        .onKeyPress(.upArrow) { move(-1); return .handled }
        .onExitCommand {
            if let selected, expanded.contains(selected) { expanded.remove(selected) }
            else if selected != nil { selected = nil }
            else { NSApp.keyWindow?.performClose(nil) }
        }
    }

    @ViewBuilder private var notice: some View {
        if model.historyUnavailable {
            Label(model.historyNotice, systemImage: "exclamationmark.triangle")
                .font(.callout).padding(.vertical, 6)
        }
        if model.skippedCount > 0 {
            Label(tr("\(model.skippedCount)件未計測", "Skipped: \(model.skippedCount)"), systemImage: "exclamationmark.triangle")
                .font(.callout).help(model.skippedNotice).accessibilityLabel(model.skippedNotice)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.horizontal, 22).padding(.vertical, 6)
        }
        if !model.notice.isEmpty && model.notice != model.skippedNotice &&
            !(model.deadline != nil && model.notice.hasSuffix(tr("をゴミ箱に移動しました", " moved to Trash"))) {
            Text(model.notice).font(.callout).monospacedDigit().multilineTextAlignment(.trailing)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.horizontal, 22).padding(.vertical, 6)
                .accessibilityLabel(model.notice)
        }
    }

    private func heading(_ time: Double) -> some View {
        let adjustment = reduced ? 0 : model.beat?.adjustment(at: time) ?? 0
        let finish = model.beat?.finish ?? 0
        let pulse = model.beat == nil || reduced ? 0 : max(0, 1 - abs(time - finish) / 0.25)
        return VStack(spacing: 16) {
            HStack(spacing: 14) {
                BoxCat(model: model, size: 56)
                Measure(label: tr("7日間", "7 days"), value: model.growthText, size: 32, alignment: .leading)
                    .foregroundStyle(theme.colors.ink, Color.primary)
                    .help(tr("保護中の項目を含む全体の増減", "Total change including protected items"))
                Spacer(minLength: 0)
                if !model.scanFailed && model.trend.count > 1 {
                    GrowthChart(points: model.trend, ink: theme.colors.ink, compact: true)
                        .frame(minWidth: 80, idealWidth: 128, maxWidth: 140)
                        .accessibilityLabel(tr("整理候補の推移", "Cleanup trend"))
                        .help(tr("各回に共通する整理候補の推移", "Size of cleanup candidates common to all scans"))
                }
                Measure(label: tr("整理候補", "To review"), value: capacity(model.total + adjustment), down: model.down)
                    .scaleEffect(1 + 0.19 * pulse * pulse, anchor: .trailing)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(tr("整理対象合計 ", "Cleanup total ") + capacity(model.total))
                Divider().frame(height: 30).padding(.horizontal, 6)
                Measure(label: tr("空き容量", "Free space"), value: model.free.map(gb) ?? "—")
                Spacer(minLength: 4)
                HStack(spacing: 14) {
                    Button(action: model.scan) {
                        if model.busy { ProgressView().controlSize(.small) }
                        else { RescanLabel(active: model.autoScanning).font(.callout).fixedSize() }
                    }
                    .buttonStyle(.plain).help(model.scanHelp).accessibilityLabel(tr("再スキャン", "Rescan"))
                    .accessibilityValue(model.autoScanStatus)
                    .keyboardShortcut("r").disabled(!model.canScan)
                    options
                }
                .font(.system(size: 15, weight: .medium))
                .padding(.horizontal, 13).frame(height: 34)
                .background(theme.colors.ink.opacity(0.08), in: Capsule())
                .overlay(Capsule().strokeBorder(.primary.opacity(0.08), lineWidth: 0.8))
            }
            CapacityBar(model: model, adjustment: adjustment, highlighted: $highlighted)
        }
        .padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 14)
    }

    @AppStorage("agentEnabled") private var agentEnabled = false

    private var options: some View {
        Menu {
            optionItems
        } label: {
            Image(systemName: "ellipsis.circle").font(.title3)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel(tr("その他", "More"))
        .onReceive(NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)) { _ in
            model.login.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.login.refresh()
        }
    }

    @ViewBuilder var optionItems: some View {
        Button(tr("パスを伏せてコピー", "Copy with paths hidden")) { model.copy(masked: true) }.keyboardShortcut("c")
        Button(tr("ファイルに保存…", "Save to file…"), action: model.save)
        Button(tr("容量レシート画像を書き出し…", "Export storage receipt…"), action: model.receipt)
        Divider()
        Button(tr("チュートリアルをやり直す", "Restart tutorial"), action: model.tutorial)
            .disabled(model.busy || model.deadline != nil)
        LoginItemOptions(login: model.login, model: model)
        Toggle(tr("ローカルAIコマンドを許可", "Allow local AI commands"), isOn: $agentEnabled)
        Picker(tr("テーマ", "Theme"), selection: $themeSetting) {
            Text(tr("自動（時間帯）", "Automatic")).tag("auto")
            ForEach(Daylight.allCases, id: \.self) { Text($0.name).tag($0.rawValue) }
        }.pickerStyle(.menu)
        LanguagePicker(selection: $language).pickerStyle(.menu)
        Toggle(tr("触覚フィードバック", "Haptic feedback"), isOn: $model.haptics)
        Toggle(tr("効果音", "Sound effects"), isOn: $model.sound)
        Divider()
        Button(tr("WhatGrew を終了", "Quit WhatGrew")) { NSApp.terminate(nil) }.keyboardShortcut("q").disabled(model.changingFiles)
    }

    private var tutorial: some View {
        HStack(spacing: 10) {
            Text("\(model.step) / 2").fontWeight(.semibold).monospacedDigit()
                .foregroundStyle(theme.colors.ink)
            if model.step == 1 {
                if model.needsPracticeRestart {
                    Text(tr("元に戻せる時間が過ぎました", "Undo expired."))
                } else if model.deadline != nil {
                    Text(tr("下の「元に戻す」を押しましょう", "Click Undo below."))
                } else {
                    Text(model.real ? tr("「再生成OK」を1件ゴミ箱へ移しましょう", "Move one rebuildable item to Trash.") : tr("練習用キャッシュの「ゴミ箱へ」を押しましょう", "Click Trash for the practice cache."))
                }
                Spacer()
                if model.needsPracticeRestart {
                    Button(tr("もう一度練習", "Try again"), action: model.tutorial).disabled(model.busy)
                } else {
                    Button(model.real ? tr("練習用に戻す", "Practice mode") : tr("実ファイルで試す", "Use real files"), action: model.togglePractice)
                        .disabled(model.deadline != nil || model.busy)
                }
                Button(tr("次へ", "Next"), action: model.next).disabled(model.busy)
            } else {
                Text(tr("実パス付きのログをコピーして完了です。外部には貼り付けないでください。", "Copy the log to finish. It contains private paths. Keep it local."))
                Spacer()
                Button(tr("もう一度練習", "Try again"),action:model.tutorial).disabled(model.busy || model.deadline != nil)
            }
            Button(tr("スキップ", "Skip"), action: model.skip).disabled(model.busy)
        }
        .controlSize(.small).font(.callout)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(theme.colors.ink.opacity(0.085), in: RoundedRectangle(cornerRadius: 11))
        .padding(.horizontal, 16).padding(.bottom, 8)
    }

    private var columnHeaders: some View {
        HStack(spacing: 12) {
            HStack(spacing: 12) {
                Text(tr("項目", "Item"))
                Button { showingDevelopment = true } label: {
                    Label(tr("開発ファイル \(model.development.count)件・\(capacity(model.developmentBytes))",
                             "Developer files (\(model.development.count)) · \(capacity(model.developmentBytes))"), systemImage: "folder")
                }.buttonStyle(.borderless).foregroundStyle(theme.colors.ink).disabled(!model.canCleanDevelopment)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Text(tr("増減", "Change")).frame(width: 105, alignment: .trailing)
            Text(tr("容量", "Size")).frame(width: 105, alignment: .trailing)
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
            .focusable().focusEffectDisabled().focused($focus, equals: .list)
            .onKeyPress(.return, phases: .down) { key in
                guard key.modifiers.isEmpty,
                      let row = Self.returnTarget(model.rows, selected: selected, focused: focus == .list)
                else { return .ignored }
                if row.risk == .yellow { toggle(row) }
                else if canTrash(row) { model.trash(row) }
                return .handled
            }
            .onChange(of: selected) { _, id in
                selectedTicket = model.rows.first { $0.id == id }?.ticket
                if let id { proxy.scrollTo(id) }
            }
            .onChange(of: model.rows.map(\.ticket)) { _, _ in
                if Self.selectionReplaced(model.rows, selected: selected, ticket: selectedTicket) { selected = nil }
            }
            .overlay {
                if visible.isEmpty {
                    if model.scanning { ProgressView(tr("容量を計測中…", "Scanning…")) }
                    else { Text(tr("表示できる項目はありません", "No items to show")).foregroundStyle(.secondary) }
                }
            }
        }
    }

    private func item(_ row: Row, confirmation: Double? = nil) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                ToolGlyph(row: row)
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.name).fontWeight(.medium).lineLimit(1).help(row.impact)
                    HStack(spacing: 4) {
                        Image(systemName: row.risk.symbol)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(row.risk.tint(scheme)).accessibilityHidden(true)
                        Text(row.statusText).font(.system(size: 11)).foregroundStyle(.primary.opacity(0.65))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(row.delta == nil ? "—" : growth(row.delta))
                    .foregroundStyle(row.delta == nil || row.delta == 0 ? Color.secondary : theme.colors.ink)
                    .frame(width: 105, alignment: .trailing)
                Text(capacity(row.bytes))
                    .foregroundStyle(.primary.opacity(0.72)).frame(width: 105, alignment: .trailing)
                itemAction(row, confirmation: confirmation)
                    .frame(width: 105, alignment: .trailing)
            }
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
            .padding(.horizontal, 16).frame(height: CollapsingRow.height - 1)
            .contentShape(Rectangle())
            .onTapGesture {
                selected = row.id
                focus = .list
                if row.risk == .yellow { withAnimation(spring) { toggle(row) } }
            }
            .onHover { inside in
                if inside { hovered = row.id }
                else if hovered == row.id { hovered = nil }
            }
            details(row)
            Divider().frame(height: 1).padding(.leading, 60)
        }
        .background(highlighted == row.risk && !row.practice ? row.risk.tint(scheme).opacity(0.08) : Color.clear)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(selected == row.id ? .isSelected : [])
        .background(selected == row.id ? theme.colors.ink.opacity(0.11) :
                        Color.primary.opacity(hovered == row.id ? 0.04 : 0))
    }

    @ViewBuilder private func itemAction(_ row: Row, confirmation: Double?) -> some View {
        if let confirmation, confirmation > 0 {
            let p = min(1, confirmation * 3.8)
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 26, weight: .bold)).foregroundStyle(Risk.green.tint(scheme))
                .scaleEffect(1 - 0.92 * exp(-3 * p) * cos(10 * p))
                .frame(width: 74, height: 32)
        } else if model.pendingIDs.contains(row.id) {
            ProgressView().controlSize(.small).frame(width: 74, height: 32)
        } else {
            controls(row).focused($focus, equals: .action(row.id))
        }
    }

    @ViewBuilder private func details(_ row: Row) -> some View {
        if row.risk == .yellow && expanded.contains(row.id) {
            VStack(alignment: .leading, spacing: 6) {
                if row.blocked && row.id == "xcode" {
                    Text(tr("最近の更新や保護対象がある場合は一括移動できません。古いビルドは「開発ファイル」から個別に移動できます。", "Recent or protected files prevent bulk cleanup. Move older builds individually in Developer files."))
                } else if row.blocked {
                    Text(tr("保護対象を含むか、安全を確認できないため移動対象から外しました。", "Excluded because this cache contains protected items or could not be verified."))
                }
                Text(tr("なぜ増えたか　", "Why it grew  ")).bold() + Text(row.reason)
                Text(tr("消すと何が起きるか　", "If removed  ")).bold() + Text(row.impact)
                if !row.localOnly {
                    Button(tr("この項目をAIログでコピー（実パス付き）", "Copy AI log with full path")) { model.copy(row: row) }
                        .focused($focus, equals: .copy(row.id))
                }
            }
            .font(.callout).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 64).padding(.trailing, 24).padding(.bottom, 14)
            .transition(.opacity)
        }
    }

    @ViewBuilder private func controls(_ row: Row) -> some View {
        switch row.risk {
        case .green:
            Button { model.trash(row) } label: {
                Label(tr("ゴミ箱へ", "Trash"), systemImage: "trash")
            }.buttonStyle(ActionStyle(compact: true, outline: theme.colors.ink)).disabled(!canTrash(row))
            .accessibilityLabel(tr("\(row.name)をゴミ箱へ", "Move \(row.name) to Trash"))
        case .yellow:
            Button {
                withAnimation(spring) { toggle(row) }
            } label: {
                HStack(spacing: 6) {
                    Text(tr("詳細", "Details"))
                    Image(systemName: expanded.contains(row.id) ? "chevron.up" : "chevron.down").font(.caption)
                }.font(.callout).padding(.horizontal, 10).frame(height: 27).contentShape(Rectangle())
            }.buttonStyle(.plain)
            .accessibilityLabel(tr("\(row.name)の詳細", "Details for \(row.name)"))
            .accessibilityValue(expanded.contains(row.id) ? tr("展開中", "Expanded") : tr("折りたたみ", "Collapsed"))
        case .red:
            Image(systemName: "lock.fill").foregroundStyle(.secondary).accessibilityLabel(tr("保護中", "Protected"))
        }
    }

    private func canTrash(_ row: Row) -> Bool {
        row.risk == .green && row.movable && !model.busy && model.step != 2 &&
            (model.step != 1 || (model.real != row.practice && model.deadline == nil))
    }

    static func returnTarget(_ rows: [Row], selected: String?, focused: Bool) -> Row? {
        guard focused else { return nil }
        return rows.first { $0.id == selected }
    }

    // 計測し直して同じ項目の実体が変わっていたら、前の選択を引き継がない。
    static func selectionReplaced(_ rows: [Row], selected: String?, ticket: Ticket?) -> Bool {
        rows.first { $0.id == selected }.map { $0.ticket != ticket } ?? false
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

    private var actions: some View {
        let targets = model.menuTargets
        return HStack {
            Button { model.trashAll(targets) } label: {
                Label(model.bulkTitle, systemImage: "trash")
            }
            .buttonStyle(ActionStyle(primary: true))
            .disabled(model.busy || model.step != 0 || targets.isEmpty)
            Spacer()
            Button { model.copy() } label: {
                Label(tr("AIログをコピー（実パス付き）", "Copy AI log with full paths"), systemImage: "doc.on.doc")
            }
            .buttonStyle(.plain).foregroundStyle(.secondary)
            .help(tr("外部共有には、メニューバーの「AIに相談」を使ってください", "To share externally, use Ask AI in the menu bar."))
        }
        .padding(.horizontal, 18).frame(height: 65)
    }
}

struct UndoBar: View {
    @ObservedObject var model: Model
    let deadline: Date
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3).foregroundStyle(Risk.green.tint(scheme))
                    .symbolEffect(.bounce, options: .nonRepeating, value: reduced ? nil : model.deadline)
                Text(model.notice.hasSuffix(tr("をゴミ箱に移動しました", " moved to Trash")) ? model.notice : tr("ゴミ箱に移動しました", "Moved to Trash"))
                    .fontWeight(.medium).monospacedDigit()
                Spacer()
                Button(tr("元に戻す ⌘Z", "Undo ⌘Z")) { Task { await model.undo() } }
                    .keyboardShortcut("z").buttonStyle(ActionStyle()).disabled(model.busy)
            }
            .padding(.horizontal, 22).padding(.vertical, 6)
            TimelineView(.periodic(from: .now, by: 0.1)) { context in
                ProgressView(value: min(1, model.undoRemaining(until: deadline, at: context.date) / Model.undoInterval))
                    .progressViewStyle(.linear).tint(Risk.green.tint(scheme)).controlSize(.mini)
            }
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 16).padding(.top, 8)
    }
}
