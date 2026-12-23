import ServiceManagement
import SwiftUI

final class LoginItem: ObservableObject {
  typealias Status = SMAppService.Status
  private let status: () -> Status
  private let register, unregister: () throws -> Void
  let openSettings: () -> Void
  @Published private var failure: Status?

  init(status: @escaping () -> Status, register: @escaping () throws -> Void,
       unregister: @escaping () throws -> Void, openSettings: @escaping () -> Void) {
    self.status = status
    self.register = register
    self.unregister = unregister
    self.openSettings = openSettings
  }

  static var live: LoginItem {
    LoginItem(status: { SMAppService.mainApp.status }, register: { try SMAppService.mainApp.register() },
              unregister: { try SMAppService.mainApp.unregister() },
              openSettings: { SMAppService.openSystemSettingsLoginItems() })
  }

  static var inactive: LoginItem {
    LoginItem(status: { .notRegistered }, register: {}, unregister: {}, openSettings: {})
  }

  var enabled: Bool { status() == .enabled }

  var notice: String? {
    let current = status()
    switch current {
    case .requiresApproval:
      return tr("承認待ちです。システム設定のログイン項目でWhatGrewを許可してください。",
                "Approval needed. Allow WhatGrew in Login Items in System Settings.")
    // 一度も登録していないアプリにも返るので、変更に失敗するまでは「オフ」として扱う。
    case .notFound:
      guard failure == current else { return nil }
      return tr("アプリが見つかりません。アプリケーションフォルダから起動し直してください。",
                "App not found. Open WhatGrew from Applications and try again.")
    case .enabled, .notRegistered:
      guard failure == current else { return nil }
      return tr("ログイン時の起動を変更できませんでした。システム設定のログイン項目を確認してください。",
                "Couldn’t change Open at Login. Check Login Items in System Settings.")
    @unknown default:
      return tr("起動設定を取得できません。システム設定のログイン項目を確認してください。",
                "Couldn’t read Open at Login. Check Login Items in System Settings.")
    }
  }

  var menuHint: String? {
    let current = status()
    switch current {
    case .requiresApproval: return tr("システム設定で承認待ち", "Approval needed")
    case .notFound: return failure == current ? tr("アプリが見つかりません", "App not found") : nil
    case .enabled, .notRegistered:
      return failure == current ? tr("起動設定の変更に失敗", "Couldn’t change setting") : nil
    @unknown default: return tr("起動設定を取得できません", "Setting unavailable")
    }
  }

  func refresh() {
    let current = status()
    if let failure, failure != current { self.failure = nil }
    else { objectWillChange.send() }
  }

  func setEnabled(_ value: Bool) {
    let current = status()
    guard [.enabled, .notRegistered, .notFound].contains(current) else { openSettings(); return }
    guard value != (current == .enabled) else { return }
    do {
      if value { try register() } else { try unregister() }
    } catch {
      failure = status()
      return
    }
    let result = status()
    failure = (result == .enabled) == value ? nil : result
  }
}

struct LoginItemOptions: View {
  @ObservedObject var login: LoginItem
  let model: Model

  var body: some View {
    Toggle(tr("ログイン時に起動", "Open at Login"), isOn: Binding(
      get: { login.enabled },
      set: { value in
        login.setEnabled(value)
        if let notice = login.notice { model.show(notice) }
      }))
    if let hint = login.menuHint {
      Text(hint)
      Button(tr("ログイン項目を開く…", "Open Login Items…"), action: login.openSettings)
    }
  }
}
