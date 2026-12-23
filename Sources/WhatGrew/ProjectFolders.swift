import Foundation

struct ProjectFolders {
  enum Rejection: LocalizedError {
    case location, hidden, link, missing, duplicate

    var errorDescription: String? {
      switch self {
      case .location:
        tr("ホーム直下のフォルダを選んでください。", "Choose a folder directly inside your home folder.")
      case .hidden:
        tr("名前が「.」で始まるフォルダは追加できません。", "Folders with names starting with a dot can’t be added.")
      case .link:
        tr("シンボリックリンクは追加できません。", "Symbolic links can’t be added.")
      case .missing:
        tr("フォルダを確認できませんでした。", "Couldn’t verify this folder.")
      case .duplicate:
        tr("すでに検索先に含まれています。", "This folder is already included.")
      }
    }
  }

  static let builtIn = ["development", "dev"]
  private static let key = "projectFolders"
  let home: URL
  private let defaults: UserDefaults
  private(set) var names: [String]

  init(home: URL = FileManager.default.homeDirectoryForCurrentUser, defaults: UserDefaults = .standard) {
    self.home = home
    self.defaults = defaults
    names = Self.additional(in: defaults)
  }

  static func additional(in defaults: UserDefaults = .standard) -> [String] {
    let names = defaults.stringArray(forKey: key) ?? []
    return Set(names.filter {
      !$0.isEmpty && !$0.contains("/") && !$0.hasPrefix(".") && !builtIn.contains($0)
    }).sorted()
  }

  mutating func add(_ url: URL) throws {
    let name = url.lastPathComponent
    guard url.isFileURL, !name.isEmpty, !name.contains("/"),
      url.deletingLastPathComponent().path == home.path else { throw Rejection.location }
    guard !name.hasPrefix(".") else { throw Rejection.hidden }
    guard let info = try? DiskUsage.node(url) else { throw Rejection.missing }
    guard info.st_mode & S_IFMT != S_IFLNK, url.resolvingSymlinksInPath().path == url.path else {
      throw Rejection.link
    }
    guard info.st_mode & S_IFMT == S_IFDIR else { throw Rejection.missing }
    let current = Self.additional(in: defaults)
    guard !(Self.builtIn + current).contains(name) else { throw Rejection.duplicate }
    names = (current + [name]).sorted()
    defaults.set(names, forKey: Self.key)
  }

  mutating func remove(_ name: String) {
    names = Self.additional(in: defaults).filter { $0 != name }
    defaults.set(names, forKey: Self.key)
  }
}
