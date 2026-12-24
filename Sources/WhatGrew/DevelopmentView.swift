import SwiftUI

struct DevelopmentView: View {
  @ObservedObject var model: Model
  let theme: Daylight
  @Environment(\.dismiss) private var dismiss
  @State private var selected: DevelopmentItem?
  @State private var showingFolders = false

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 12) {
        BoxCat(model: model, size: 42)
        Text(tr("開発ファイル", "Developer files")).font(.title2.bold())
        Spacer()
        Button(tr("検索先…", "Folders…")) { showingFolders = true }
          .buttonStyle(ActionStyle(compact: true, outline: theme.colors.ink))
          .disabled(!model.canScan).help(model.canScan ? tr("検索先を編集", "Edit search folders") : model.scanHelp)
        Button(action: model.scan) {
          RescanLabel(active: model.autoScanning)
        }
        .buttonStyle(ActionStyle(compact: true, outline: theme.colors.ink))
        .accessibilityLabel(tr("再スキャン", "Rescan")).accessibilityValue(model.autoScanStatus)
        .keyboardShortcut("r").disabled(!model.canScan).help(model.scanHelp)
        Button(tr("閉じる", "Done")) { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(ActionStyle())
      }
      Text(tr("24時間以上更新のないビルド成果物と、最後の利用から24時間以上経った停止中のシミュレータです。",
              "Build outputs unchanged for 24 hours and shut-down simulators last used at least 24 hours ago."))
      Text(tr("ビルド成果物の移動は15秒以内なら取り消せます。シミュレータは個別に削除し、元に戻せません。",
              "You can undo moving builds for 15 seconds. Simulators are deleted individually and can’t be restored."))
        .font(.callout).foregroundStyle(.secondary)
      ScanStatus(model: model)
      if model.development.isEmpty {
        ContentUnavailableView(tr("該当する項目はありません", "No matching items"), systemImage: "folder.badge.checkmark")
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ScrollView {
          LazyVStack(spacing: 0) {
            ForEach(model.development) { item in
              row(item)
              if item != model.development.last { Divider().padding(.leading, 46) }
            }
          }
        }
        .background(.primary.opacity(0.045))
        .clipShape(RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(.white.opacity(0.23), lineWidth: 0.8))
      }
      footer
    }
    .padding(22).frame(width: 630, height: 490)
    .modifier(DaylightSurface(theme: theme, window: true))
    .background(WindowAppearance(scheme: theme.scheme))
    .sheet(isPresented: $showingFolders) { SearchFoldersView(model: model, theme: theme) }
    .alert(tr("シミュレータを削除しますか？", "Delete simulator?"),
           isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } }),
           presenting: selected) { item in
      Button(tr("キャンセル", "Cancel"), role: .cancel) {}.keyboardShortcut(.defaultAction)
      Button(tr("削除", "Delete"), role: .destructive) { model.deleteSimulator(item) }
        .disabled(!model.canCleanDevelopment || model.deadline != nil)
    } message: { item in
      Text(tr("\(item.name)（\(capacity(item.bytes))）\n", "\(item.name) (\(capacity(item.bytes)))\n") +
        tr("インストールしたアプリとそのデータも削除されます。この操作は元に戻せません。",
           "Installed apps and their data will also be deleted. This action can’t be undone."))
    }
  }

  private func row(_ item: DevelopmentItem) -> some View {
    HStack(spacing: 10) {
      Image(systemName: item.kind == .simulator ? "iphone" : "hammer")
        .foregroundStyle(.tint).frame(width: 22)
      VStack(alignment: .leading, spacing: 4) {
        Text(item.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
        Text(item.displayPath)
          .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        if !item.canTrash && item.kind == .worktree {
          Text(tr("確認のみ · Claudeの設定フォルダを保護しています",
                  "Review only · Claude’s settings folder is protected"))
            .font(.caption).foregroundStyle(.secondary)
        }
      }.help(item.url.path)
      Spacer()
      Text(capacity(item.bytes)).monospacedDigit().fixedSize()
      Button {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
      } label: {
        Image(systemName: "folder")
      }
      .buttonStyle(.borderless).foregroundStyle(.secondary)
      .help(tr("Finderで表示", "Show in Finder"))
      .accessibilityLabel(tr("\(item.name)をFinderで表示", "Show \(item.name) in Finder"))
      .disabled(!model.canCleanDevelopment)
      Group {
        if model.pendingIDs.contains(item.id) {
          ProgressView().controlSize(.small)
        } else if item.kind == .simulator {
          Button(tr("削除…", "Delete…")) { selected = item }
            .accessibilityLabel(tr("\(item.name)を削除…", "Delete \(item.name)…"))
            .disabled(model.deadline != nil)
        } else if item.canTrash {
          Button(tr("ゴミ箱へ", "Trash")) { model.trashDevelopment([item]) }
            .accessibilityLabel(tr("\(item.name)をゴミ箱へ", "Move \(item.name) to Trash"))
        }
      }.buttonStyle(ActionStyle(compact: true)).disabled(!model.canCleanDevelopment).frame(width: 84, alignment: .trailing)
    }.controlSize(.small).padding(.horizontal, 14).padding(.vertical, 10)
  }

  @ViewBuilder private var footer: some View {
    if model.busy {
      HStack {
        ProgressView().controlSize(.small)
        Text(model.scanning ? tr("計測中…", "Scanning…") : tr("処理中…", "Working…"))
      }
    } else if !model.notice.isEmpty && model.notice != model.skippedNotice && model.notice != model.scanFailureNotice
      && !model.notice.hasSuffix(tr("をゴミ箱に移動しました", " moved to Trash")) {
      Text(model.notice).font(.callout).lineLimit(2).help(model.notice)
    }
    if let deadline = model.deadline { UndoBar(model: model, deadline: deadline) }
    let builds = model.developmentBuilds
    let size = capacity(builds.reduce(0) { $0 + $1.bytes })
    HStack {
      Spacer()
      Button { model.trashDevelopment(builds) } label: {
        Label(tr("ビルド成果物 \(builds.count)件をゴミ箱へ（\(size)）",
                 "Trash \(builds.count) build \(builds.count == 1 ? "output" : "outputs") (\(size))"),
              systemImage: "trash")
      }.buttonStyle(ActionStyle(primary: true))
        .disabled(!model.canCleanDevelopment || builds.isEmpty)
    }
  }
}

private struct ScanStatus: View {
  @ObservedObject var model: Model

  var body: some View {
    if model.scanFailed || model.date != nil {
      HStack {
        if model.scanFailed {
          Label(model.scanFailureNotice, systemImage: "exclamationmark.triangle")
        }
        Spacer()
        if model.date != nil {
          Label(tr("\(model.skippedCount)件未計測", "Skipped: \(model.skippedCount)"),
                systemImage: model.skippedCount == 0 ? "checkmark.circle" : "exclamationmark.triangle")
            .fixedSize().help(model.skippedNotice).accessibilityLabel(model.skippedNotice)
        }
      }
      .font(.callout)
    }
  }
}

struct SearchFoldersView: View {
  @ObservedObject var model: Model
  let theme: Daylight
  @State var folders = ProjectFolders()
  @State var rejection: ProjectFolders.Rejection?
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text(tr("検索先", "Search folders")).font(.title2.bold())
        Spacer()
        Button(tr("閉じる", "Done")) { dismiss() }
          .buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
      }
      Text(tr("ホーム直下のフォルダを選ぶと、その中の各プロジェクトで .claude/worktrees を探します。",
              "Choose a folder directly inside your home folder. WhatGrew checks each project inside it for .claude/worktrees."))
        .fixedSize(horizontal: false, vertical: true)
      ScrollView {
        VStack(spacing: 0) {
          ForEach(folders.builtIn + folders.names, id: \.self) { name in
            HStack {
              Label(name, systemImage: "folder").lineLimit(1).truncationMode(.middle)
              Spacer()
              if folders.builtIn.contains(name) {
                Text(tr("標準", "Default")).font(.caption).foregroundStyle(.secondary)
              } else {
                Button(tr("外す", "Remove")) {
                  guard model.canScan else { return }
                  folders.remove(name)
                  rejection = nil
                  model.scan()
                }
                .buttonStyle(ActionStyle(compact: true)).disabled(!model.canScan)
                .accessibilityLabel(tr("\(name)を検索先から外す", "Remove \(name) from search folders"))
              }
            }
            .padding(.horizontal, 12).frame(height: 40)
          }
        }
      }
      .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
      ScanStatus(model: model)
      if let rejection {
        Label(rejection.localizedDescription, systemImage: "exclamationmark.triangle").font(.callout)
      }
      HStack {
        Button(action: choose) {
          Label(tr("追加…", "Add…"), systemImage: "plus")
        }.buttonStyle(ActionStyle(primary: true)).disabled(!model.canScan)
        if model.scanning { ProgressView().controlSize(.small) }
        Text(tr("検索先から外してもファイルは消えません。", "Removing a folder leaves its files in place."))
          .font(.callout).foregroundStyle(.secondary)
      }
    }
    .padding(22).frame(width: 460, height: 398)
    .modifier(DaylightSurface(theme: theme, window: true))
    .background(WindowAppearance(scheme: theme.scheme))
  }

  private func choose() {
    let panel = NSOpenPanel()
    panel.directoryURL = folders.home
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.canCreateDirectories = false
    panel.allowsMultipleSelection = false
    panel.resolvesAliases = false
    panel.prompt = tr("追加", "Add")
    panel.message = tr("ホーム直下のフォルダを選んでください。", "Choose a folder directly inside your home folder.")
    guard panel.runModal() == .OK, let url = panel.url, model.canScan else { return }
    rejection = model.addSearchFolder(url, to: &folders)
    if rejection == nil { model.scan() }
  }
}
