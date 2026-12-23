import SwiftUI

struct DevelopmentView: View {
  @ObservedObject var model: Model
  let theme: Daylight
  @Environment(\.dismiss) private var dismiss
  @State private var selected: DevelopmentItem?

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 12) {
        BoxCat(model: model, size: 42)
        Text(tr("開発ファイル", "Developer files")).font(.title2.bold())
        Spacer()
        Button(tr("閉じる", "Done")) { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(ActionStyle())
      }
      Text(tr("24時間以上更新のないビルド成果物と、最後の利用から24時間以上経った停止中のシミュレータです。",
              "Build outputs unchanged for 24 hours and shut-down simulators last used at least 24 hours ago."))
      Text(tr("ビルド成果物の移動は15秒以内なら取り消せます。シミュレータは個別に削除し、元に戻せません。",
              "You can undo moving builds for 15 seconds. Simulators are deleted individually and can’t be restored."))
        .font(.callout).foregroundStyle(.secondary)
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
        Text((item.url.path as NSString).abbreviatingWithTildeInPath)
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
      .accessibilityLabel(tr("Finderで表示", "Show in Finder"))
      .disabled(!model.canCleanDevelopment)
      Group {
        if model.pendingIDs.contains(item.id) {
          ProgressView().controlSize(.small)
        } else if item.kind == .simulator {
          Button(tr("削除…", "Delete…")) { selected = item }
            .disabled(model.deadline != nil)
        } else if item.canTrash {
          Button(tr("ゴミ箱へ", "Trash")) { model.trashDevelopment([item]) }
        }
      }.buttonStyle(ActionStyle(compact: true)).disabled(!model.canCleanDevelopment).frame(width: 84, alignment: .trailing)
    }.controlSize(.small).padding(.horizontal, 14).padding(.vertical, 10)
  }

  @ViewBuilder private var footer: some View {
    if model.busy {
      HStack {
        ProgressView().controlSize(.small)
        Text(tr("処理中…", "Working…"))
      }
    } else if !model.notice.isEmpty && !model.notice.hasSuffix(tr("をゴミ箱に移動しました", " moved to Trash")) {
      Text(model.notice).font(.callout).fixedSize(horizontal: false, vertical: true)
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
