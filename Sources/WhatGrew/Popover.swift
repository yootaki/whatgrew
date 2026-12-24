import SwiftUI

enum MenuMode {
    case summary, choosing, consulting, restored, expired

    var confirmation: String? {
        switch self {
        case .restored: tr("元に戻しました", "Restored")
        case .expired: tr("取り消し時間が終了しました", "Undo period ended")
        default: nil
        }
    }

    // 元に戻すボタンの位置に別の移動ボタンがすぐ現れるのを避ける。
    mutating func update(previous: Date?, deadline: Date?, restored: Bool, hasTargets: Bool = false, now: Date = Date()) {
        if self == .choosing && hasTargets {
            if deadline != nil || (!restored && (previous ?? .distantFuture) <= now) { return }
        }
        self = .summary
        guard let previous, deadline == nil else { return }
        if restored { self = .restored }
        else if previous <= now { self = .expired }
    }
}

struct Popover: View {
    @AppStorage(AppLanguage.key) private var language = AppLanguage.system
    @ObservedObject var model: Model
    let open: () -> Void
    var showSettings: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage("daylightTheme") private var setting = "auto"
    @State private var now = Date()
    private var theme: Daylight {
        Daylight.resolve(setting, hour: Calendar.current.component(.hour, from: now))
    }
    private var scheme: ColorScheme { theme.scheme }
    @State var showingInfo = false
    @State var mode: MenuMode = .summary
    @State var selectionExpired = false

    static func ranked(_ rows: [Row], byGrowth: Bool) -> (rows: [Row], byGrowth: Bool) {
        let measured = rows.filter { !$0.practice }
        let increased = measured.filter { ($0.delta ?? 0) > 0 }
        if byGrowth && !increased.isEmpty {
            return (Array(increased.sorted { ($0.delta ?? 0) > ($1.delta ?? 0) }.prefix(3)), true)
        }
        return (Array(measured.sorted { $0.bytes > $1.bytes }.prefix(3)), false)
    }

    private var lastReading: String {
        guard let date = model.date else { return tr("未計測", "No scan yet") }
        let style = Date.FormatStyle.dateTime.locale(language.locale)
        if Calendar.current.isDateInToday(date) {
            return tr("最終計測 ", "Last scan ") + date.formatted(style.hour().minute())
        }
        return date.formatted(style.month(.defaultDigits).day().hour().minute()) + tr(" 計測", " scan")
    }

    var body: some View {
        let targets = model.menuTargets
        let realLesson = model.step == 1 && model.real
        let individual = mode == .choosing || (mode == .summary && realLesson && model.deadline == nil)
        VStack(spacing: 14) {
            header
            if showingInfo {
                VStack(alignment: .leading, spacing: 6) {
                    LanguagePicker(selection: $language)
                        .pickerStyle(.segmented).labelsHidden().padding(.bottom, 6)
                    Text(lastReading).fontWeight(.semibold)
                    if model.skippedCount > 0 {
                        ViewThatFits(in: .vertical) {
                            Text(model.skippedNotice).fixedSize(horizontal: false, vertical: true)
                            ScrollView { Text(model.skippedNotice).frame(maxWidth: .infinity, alignment: .leading) }
                        }.frame(maxHeight: 100)
                    }
                    Text(tr("左は全体の増減、右は要確認を含む整理候補の合計です。増減は直近7日以内の計測を比較します。保護中の項目も含みます。", "Left: total change over up to 7 days, including protected items. Right: space to review."))
                    Text(tr("グラフは各回に共通する整理対象の容量です。緑は再生成できる項目、オレンジは確認が必要な項目です。", "The chart tracks items shared across scans, excluding protected items. Green items can be rebuilt. Check orange items first."))
                }
                .font(.callout).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                Divider()
            }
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
                    ranking()
                }
            }
            if model.historyUnavailable {
                Text(model.historyNotice).font(.callout).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !model.notice.isEmpty && model.notice != model.skippedNotice && !model.notice.hasSuffix(tr("をゴミ箱に移動しました", " moved to Trash")) {
                Text(model.notice).font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.busy {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(model.changingFiles ? tr("処理中…", "Working…") : tr("計測中…", "Scanning…"))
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
        .environment(\.locale, language.locale)
        .modifier(DaylightSurface(theme: theme))
        .onAppear { now = Date() }
        .onReceive(Timer.publish(every: 30, on: .main, in: .common).autoconnect()) { now = $0 }
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: model.deadline) { previous, deadline in
            mode.update(previous: previous, deadline: deadline, restored: previous == model.restoredDeadline,
                        hasTargets: !model.menuTargets.isEmpty && model.step == 0)
            selectionExpired = mode == .choosing && deadline == nil
        }
        .task(id: selectionExpired) {
            guard selectionExpired else { return }
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { selectionExpired = false }
        }
        .task(id: mode) {
            guard mode.confirmation != nil else { return }
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { mode = .summary }
        }
        .onChange(of: targets.isEmpty) { _, empty in
            if empty && mode == .choosing { mode = .summary }
        }
        .onChange(of: model.step) { _, _ in mode = .summary }
        .onChange(of: model.agentReview?.id) { _, id in
            if id != nil { mode = .summary }
        }
        .onDisappear {
            showingInfo = false
            if mode != .consulting || model.agentPlan == nil { mode = .summary }
        }
    }

    private var header: some View {
        HStack(spacing: 9) {
            Menu {
                Picker(tr("テーマ", "Theme"), selection: $setting) {
                    Text(tr("自動（時間帯）", "Automatic")).tag("auto")
                    ForEach(Daylight.allCases, id: \.self) { item in
                        Text(item.name).tag(item.rawValue)
                    }
                }.pickerStyle(.inline)
            } label: {
                BoxCat(model: model)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel(tr("テーマ", "Theme"))
            .help(tr("テーマを変更・現在は", "Change theme · ") + theme.name)
            Text("WhatGrew").font(.system(size: 16, weight: .semibold, design: .rounded))
                .help(lastReading)
                .accessibilityValue(model.autoScanStatus)
            if model.autoScanning {
                ProgressView().controlSize(.mini).accessibilityHidden(true)
            }
            Spacer(minLength: 0)
            Button(action: showSettings) { Image(systemName: "gearshape").frame(width: 22, height: 26) }
                .buttonStyle(.plain).accessibilityLabel(tr("設定", "Settings"))
                .help(tr("設定", "Settings")).disabled(model.agentReview != nil)
            Button { showingInfo.toggle() } label: {
                HStack(spacing: 3) {
                    if model.skippedCount > 0 {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text("\(model.skippedCount)").font(.caption.monospacedDigit())
                    }
                    Image(systemName: showingInfo ? "info.circle.fill" : "info.circle")
                }.frame(minWidth: 24, minHeight: 26).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(model.skippedCount > 0 ? tr("\(model.skippedCount)件未計測・詳細", "\(model.skippedCount) skipped · Details") : tr("計測の詳細と言語", "Scan details and language"))
            .accessibilityValue(showingInfo ? tr("展開中", "Expanded") : tr("折りたたみ", "Collapsed"))
            .help(model.skippedCount > 0 ? model.skippedNotice : lastReading + tr("・計測の詳細", " · Scan details"))
            if model.agentReview == nil && mode == .consulting {
                Button(tr("戻る", "Back")) { mode = .summary }.buttonStyle(.plain).foregroundStyle(theme.colors.ink)
            } else if model.step == 0 && model.agentReview == nil && model.deadline == nil && !model.agentTargets.isEmpty {
                Button { showingInfo = false; mode = .consulting } label: {
                    Image(systemName: "sparkles").frame(width: 24, height: 26).contentShape(Rectangle())
                }
                    .accessibilityLabel(tr("AIに相談", "Ask AI")).help(tr("AIに相談", "Ask AI"))
                    .buttonStyle(.plain).foregroundStyle(theme.colors.ink)
                    .font(.callout.weight(.medium))
                    .fixedSize()
                    .disabled(model.busy)
            }
            Button(action: open) {
                Image(systemName: "arrow.up.right").fontWeight(.medium).frame(width: 26, height: 26)
                    .background(.primary.opacity(0.08), in: Circle())
            }
            .buttonStyle(.plain).help(tr("WhatGrewを開く", "Open WhatGrew"))
            .accessibilityLabel(tr("WhatGrewを開く", "Open WhatGrew"))
        }
    }

    private var consultation: some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider()
            HStack {
                Label(tr("今日の片付け", "Today’s cleanup"), systemImage: "sparkles").font(.headline)
                Spacer()
                Text(tr("再生成OK \(model.agentTargets.count)件", "Rebuildable: \(model.agentTargets.count)"))
                    .font(.callout).foregroundStyle(.secondary)
                Text(capacity(model.agentTargets.reduce(0) { $0 + $1.bytes })).monospacedDigit().fontWeight(.medium)
            }
            Text(tr("依頼文をコピーして相談先を開きます。内容を確認してから貼り付けてください。", "Copy the request and open an assistant. Review before pasting."))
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
                Label(tr("パスなし・自動送信なし", "No paths or auto-send"), systemImage: "lock")
                    .foregroundStyle(.secondary)
                Spacer()
                Button(tr("依頼文だけコピー", "Copy only")) { model.copyDailyPlan() }.buttonStyle(.plain).foregroundStyle(theme.colors.ink)
            }.font(.callout)
            Divider()
            Group {
                if let plan = model.agentPlan {
                    Text(tr("AIの回答をコピーして、\(plan.expiresAt.formatted(date: .omitted, time: .shortened))までに候補を確認してください。", "Copy the reply and review suggestions by \(plan.expiresAt.formatted(date: .omitted, time: .shortened))."))
                } else {
                    Text(tr("AIの回答をコピーして、ここで候補を確認します。依頼文の有効期限は最長10分です。", "Copy the reply to review suggestions here. Requests expire within 10 minutes."))
                }
            }.font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: model.pasteAgentReply) {
                Label(tr("回答を読み込む", "Read reply"), systemImage: "doc.on.clipboard")
                    .frame(maxWidth: .infinity)
            }.buttonStyle(ActionStyle(primary: true))
        }
        .disabled(model.busy || model.agentTargets.isEmpty || model.step != 0 || model.deadline != nil)
    }

    private var summary: some View {
        TimelineView(.animation(minimumInterval: 1/60, paused: reduced || model.beat == nil)) { clock in
            let adjustment = reduced ? 0 : model.beat.map {
                $0.adjustment(at: max(0, clock.date.timeIntervalSince($0.start)))
            } ?? 0
            VStack(spacing: 14) {
                HStack(alignment: .lastTextBaseline, spacing: 8) {
                    Measure(label: tr("7日間", "7 days"), value: model.growthText, size: 29, alignment: .leading)
                        .foregroundStyle(theme.colors.ink, Color.primary)
                    Spacer(minLength: 0)
                    Label(capacity(model.total + adjustment), systemImage: "internaldrive")
                        .font(.system(size: 16, weight: .medium, design: .rounded))
                        .monospacedDigit().foregroundStyle(.secondary)
                        .minimumScaleFactor(0.75).lineLimit(1)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(tr("整理対象合計 ", "Space to review: ") + capacity(model.total))
                }
                if !model.historyUnavailable && !model.scanFailed { GrowthChart(points: model.trend, ink: theme.colors.ink) }
                CapacityBar(model: model, adjustment: adjustment, highlighted: .constant(nil), compact: true)
            }
        }
    }

    private func ranking() -> some View {
        let (top, byGrowth) = Self.ranked(model.rows, byGrowth: model.delta != nil)
        return VStack(alignment: .leading, spacing: 10) {
            if model.step != 0 && model.deadline == nil {
                HStack {
                    Spacer()
                    Button(tr("スキップ", "Skip"), action: model.skip)
                        .buttonStyle(.plain).foregroundStyle(theme.colors.ink).disabled(model.busy)
                }
            }
            ForEach(top) { row in
                HStack(spacing: 8) {
                    ToolGlyph(row: row, size: 25)
                    Text(row.name).lineLimit(1)
                    if row.risk == .red {
                        Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary)
                            .accessibilityLabel(tr("保護中", "Protected"))
                    }
                    Spacer(minLength: 0)
                    Text(byGrowth ? growth(row.delta) : capacity(row.bytes))
                        .monospacedDigit().fontWeight(.medium).fixedSize()
                }
                .accessibilityElement(children: .combine)
            }
            if top.isEmpty {
                Text(model.scanning ? tr("計測中…", "Scanning…") : tr("表示できる項目はありません", "No items"))
                    .foregroundStyle(.secondary).frame(height: 25)
            }
        }
    }

    private func targetList(_ targets: [Row], realLesson: Bool) -> some View {
        VStack(spacing: 8) {
            HStack {
                Text(realLesson ? tr("練習する実ファイルを1件選択", "Choose one real file to practice") : tr("再生成OK・個別にゴミ箱へ", "Rebuildable · Move individually"))
                    .foregroundStyle(Color.secondary)
                Spacer()
                if realLesson {
                    Button(tr("スキップ", "Skip"), action: model.skip).disabled(model.busy)
                } else {
                    Button(tr("戻る", "Back")) { mode = .summary }
                }
            }
            .font(.callout.weight(.medium)).buttonStyle(.plain).foregroundStyle(theme.colors.ink)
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
                            .accessibilityLabel(tr("\(row.name)をゴミ箱へ", "Move \(row.name) to Trash"))
                            .help(tr("\(row.name)をゴミ箱へ", "Move \(row.name) to Trash"))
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
        if let confirmation = (selectionExpired && mode == .choosing ? MenuMode.expired : mode).confirmation {
            Text(confirmation).foregroundStyle(.secondary).frame(height: 35)
        } else if model.needsPracticeRestart {
            Button(tr("もう一度練習", "Practice again"), action: model.tutorial).buttonStyle(ActionStyle())
        } else if model.step == 2 {
            Button(tr("WhatGrewで練習を続ける", "Continue in WhatGrew"), action: open).buttonStyle(ActionStyle())
        } else if targets.isEmpty {
            Label(tr("片付けられる項目はありません", "Nothing to clean up"), systemImage: "checkmark.circle")
                .foregroundStyle(.secondary).frame(height: 35)
        } else if !realLesson && mode == .summary {
            let total = targets.reduce(0) { $0 + $1.bytes }
            let label = targets[0].practice ? tr("練習用をゴミ箱へ", "Trash practice file") : tr("再生成OK \(targets.count)件をゴミ箱へ", "Trash \(targets.count) cache\(targets.count == 1 ? "" : "s")")
            HStack(spacing: 8) {
                if model.step == 0 {
                    Button { mode = .choosing } label: {
                        Image(systemName: "checklist").frame(width: 35, height: 35)
                            .background(.primary.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(.plain).help(tr("個別に選択", "Select items")).accessibilityLabel(tr("個別に選択", "Select items"))
                }
                Button { model.trashFromMenu(targets) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "trash")
                        Text(label).font(.system(size: 12, weight: .semibold))
                        Spacer(minLength: 0)
                        Text(capacity(total)).fixedSize()
                    }.frame(maxWidth: .infinity)
                }
                .buttonStyle(ActionStyle(primary: true))
                .help(targets.map(\.name).joined(separator: tr("、", ", ")))
            }
        }
    }

    private func undoBar(_ deadline: Date) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Risk.green.tint(scheme))
                    .symbolEffect(.bounce, options: .nonRepeating, value: reduced ? nil : model.deadline)
                Text(tr("直前の移動 \(capacity(model.undoBytes))", "Moved \(capacity(model.undoBytes))"))
                    .font(.callout.weight(.medium)).monospacedDigit()
                Spacer(minLength: 3)
                Button(tr("元に戻す ⌘Z", "Undo ⌘Z")) { Task { await model.undo() } }
                    .keyboardShortcut("z").buttonStyle(ActionStyle(compact: true)).disabled(model.busy)
            }
            TimelineView(.periodic(from: .now, by: 0.1)) { clock in
                let seconds = model.undoRemaining(until: deadline, at: clock.date)
                Capsule().fill(.primary.opacity(0.1)).frame(height: 3)
                    .overlay(alignment: .leading) {
                        Capsule().fill(Risk.green.tint(scheme))
                            .scaleEffect(x: min(1, seconds / Model.undoInterval), anchor: .leading)
                    }
                    .accessibilityElement()
                    .accessibilityLabel(tr("取り消し可能な残り時間", "Time left to undo"))
                    .accessibilityValue(tr("\(Int(ceil(seconds)))秒", "\(Int(ceil(seconds)))s"))
            }
        }
    }
}

private struct AgentReviewView: View {
    @Environment(\.locale) private var locale
    @ObservedObject var model: Model
    let review: AgentReview
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider()
            HStack {
                Image(systemName: "sparkles").foregroundStyle(.tint)
                Text(tr("AIの提案", "AI suggestions")).environment(\.locale, locale).font(.headline)
                Spacer()
                Button(tr("見送る", "Dismiss"), action: model.cancelReview)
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
                        Text(tr("この提案は無効です。見送ってから新しい候補を取得してください。", "Invalid suggestion. Dismiss and request a new one."))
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
                Text(tr("再生成OKのみ ・ 15秒以内なら元に戻せます", "Rebuildable only · Undo within 15s"))
            }.font(.callout).foregroundStyle(.secondary)
            Button { model.approveReview(review) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "trash")
                    Text(tr("この\(review.rows.count)件をゴミ箱へ", "Move to Trash (\(review.rows.count))"))
                    Spacer(minLength: 0)
                    Text(capacity(review.rows.reduce(0) { $0 + $1.bytes })).fixedSize()
                }.frame(maxWidth: .infinity)
            }
            .buttonStyle(ActionStyle(primary: true))
        }
    }
}
