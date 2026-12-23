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

  private static let standard = ["development", "dev"]
  let builtIn: [String]
  private static let key = "projectFolders"
  let home: URL
  private let defaults: UserDefaults
  private(set) var names: [String]

  init(home: URL = FileManager.default.homeDirectoryForCurrentUser, defaults: UserDefaults = .standard) {
    self.home = home
    self.defaults = defaults
    // APFSでは入力した綴りと実名が違うことがある。検査と表示に同じ実名を使う。
    let children = (try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? []
    func actual(_ name: String) -> String? {
      children.first { $0 == name } ?? children.first { $0.lowercased() == name.lowercased() }
    }
    builtIn = Self.standard.compactMap { name in
      guard let found = actual(name), let info = try? DiskUsage.node(home.appendingPathComponent(found)),
        info.st_mode & S_IFMT == S_IFDIR else { return nil }
      return found
    }
    var seen = Set(Self.standard)
    names = (defaults.stringArray(forKey: Self.key) ?? []).compactMap { name in
      guard !name.isEmpty, !name.containsSlash, !name.startsPath("."),
        seen.insert(name.lowercased()).inserted else { return nil }
      return actual(name) ?? name
    }.sorted()
  }

  mutating func add(_ url: URL) throws {
    let name = url.lastPathComponent
    guard url.isFileURL, !name.isEmpty, !name.containsSlash,
      url.deletingLastPathComponent().path == home.path else { throw Rejection.location }
    guard !name.startsPath(".") else { throw Rejection.hidden }
    guard let info = try? DiskUsage.node(url) else { throw Rejection.missing }
    guard info.st_mode & S_IFMT != S_IFLNK, url.resolvingSymlinksInPath().path == url.path else {
      throw Rejection.link
    }
    guard info.st_mode & S_IFMT == S_IFDIR else { throw Rejection.missing }
    let current = Self(home: home, defaults: defaults).names
    guard !(Self.standard + current).contains(where: { $0.lowercased() == name.lowercased() })
    else { throw Rejection.duplicate }
    names = (current + [name]).sorted()
    defaults.set(names, forKey: Self.key)
  }

  mutating func remove(_ name: String) {
    names = Self(home: home, defaults: defaults).names.filter { $0.lowercased() != name.lowercased() }
    defaults.set(names, forKey: Self.key)
  }
}
