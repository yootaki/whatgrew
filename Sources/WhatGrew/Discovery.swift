import Foundation

// 既存の容量集計と重なるため、内訳は別に表示する。生成はこのファイル内の検出処理に限る。
struct DevelopmentItem: Identifiable, Equatable {
  enum Kind { case worktree, xcode, simulator }
  let kind: Kind
  let name: String
  let url: URL
  let bytes: Int64
  let identity, parent: Identity
  let modified: FileStamp
  fileprivate let home: URL
  fileprivate let tree: URL?
  fileprivate let treeIdentity: Identity?
  fileprivate let lastUsed: Date?
  var id: String { url.path }

  var canTrash: Bool {
    kind != .simulator && !id.hasPrefix(home.appendingPathComponent(".claude/worktrees").path + "/")
  }

  var parentID: String? {
    if kind == .xcode { return "xcode" }
    return id.hasPrefix(home.appendingPathComponent(".codex/worktrees").path + "/") ? "codex" : nil
  }
}

enum Discovery {
  static let day: TimeInterval = 86_400
  private static let fm = FileManager.default

  private static func children(_ dir: URL) -> [URL] {
    guard dir.resolvingSymlinksInPath().path == dir.path else { return [] }
    return (try? fm.contentsOfDirectory(atPath: dir.path))?.filter { !$0.hasPrefix(".") }
      .map { dir.appendingPathComponent($0) }.filter { directory($0) } ?? []
  }

  private static func directory(_ url: URL) -> Bool {
    guard let info = try? DiskUsage.node(url) else { return false }
    return info.st_mode & S_IFMT == S_IFDIR && url.resolvingSymlinksInPath().path == url.path
  }

  static func old(_ info: stat, before cutoff: Date) -> Bool {
    FileStamp(info.st_mtimespec).isOld(before: cutoff)
  }

  private static func git(_ dir: URL, _ args: [String]) -> Data? {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    task.arguments = ["--no-optional-locks", "-c", "core.fsmonitor=false", "-C", dir.path] + args
    task.environment = ["PATH":"/usr/bin:/bin", "HOME":fm.homeDirectoryForCurrentUser.path,
                        "GIT_TERMINAL_PROMPT":"0", "GIT_CONFIG_NOSYSTEM":"1", "GIT_CONFIG_GLOBAL":"/dev/null"]
    let pipe = Pipe()
    task.standardOutput = pipe
    task.standardError = FileHandle.nullDevice
    guard (try? task.run()) != nil else { return nil }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    task.waitUntilExit()
    return task.terminationStatus == 0 ? data : nil
  }

  private static func ignored(_ path: String, in tree: URL) -> Bool {
    guard let metadata = try? DiskUsage.node(tree.appendingPathComponent(".git")),
      metadata.st_mode & S_IFMT == S_IFREG,
      let data = git(tree, ["worktree","list","--porcelain","-z"]),
      data.split(separator: 0).dropFirst().contains(where: { $0.elementsEqual(("worktree " + tree.path).utf8) }),
      git(tree, ["check-ignore","-q","--",path + "/"]) != nil,
      git(tree, ["ls-files","-z","--",path])?.isEmpty == true else { return false }
    return true
  }

  // ディレクトリの日時だけでは、既存ソースの上書きを検出できない。
  private static func inactive(_ tree: URL, before cutoff: Date) throws -> Bool {
    guard let files = git(tree, ["ls-files","-z","--cached","--others","--exclude-standard"]) else { return false }
    for entry in files.split(separator: 0) {
      try Task.checkCancellation()
      guard let name = String(bytes: entry, encoding: .utf8), !name.hasPrefix("/"),
        !name.split(separator: "/").contains(".."),
        let info = try? DiskUsage.node(tree.appendingPathComponent(name, isDirectory: false)),
        old(info, before: cutoff) else { return false }
    }
    return true
  }

  private static func candidate(_ kind: DevelopmentItem.Kind, name: String, url: URL, home: URL,
                                cutoff: Date, tree: URL? = nil, lastUsed: Date? = nil) throws -> DevelopmentItem {
    try Task.checkCancellation()
    let parent = try Identity.checked(url.deletingLastPathComponent())
    let identity = try Identity.checked(url)
    guard identity.type == S_IFDIR, parent.type == S_IFDIR, identity.volume == parent.volume,
      let root = try DiskUsage.node(url), kind == .simulator || old(root, before: cutoff),
      let result = try DiskUsage.inspect(url, cutoff: kind == .simulator ? nil : cutoff),
      result.bytes > 0, !result.recent, kind == .simulator || !result.protected
    else { throw SafetyError.unsafe }
    try Ticket.checkIdle(url)
    guard try Identity.checked(url) == identity, try Identity.checked(url.deletingLastPathComponent()) == parent,
      let current = try DiskUsage.node(url), FileStamp(root.st_mtimespec) == FileStamp(current.st_mtimespec)
    else { throw SafetyError.unsafe }
    return DevelopmentItem(kind: kind, name: name, url: url, bytes: result.bytes, identity: identity,
      parent: parent, modified: FileStamp(root.st_mtimespec), home: home, tree: tree,
      treeIdentity: try tree.map(Identity.checked), lastUsed: lastUsed)
  }

  private static func trees(home: URL) -> [URL] {
    var roots = ["worktrees", ".codex/worktrees", ".t3/worktrees", ".claude/worktrees"].map {
      home.appendingPathComponent($0)
    }
    // ホーム直下のフォルダ名だけを追加できる（defaults write … projectFolders -array 名前）。
    let extra = (UserDefaults.standard.stringArray(forKey: "projectFolders") ?? []).filter {
      !$0.isEmpty && !$0.contains("/") && !$0.hasPrefix(".")
    }
    for parent in Set(["development","dev"] + extra).sorted() {
      roots += children(home.appendingPathComponent(parent)).map { $0.appendingPathComponent(".claude/worktrees") }
    }
    return roots.flatMap { root in
      children(root).flatMap { group in
        fm.fileExists(atPath: group.appendingPathComponent(".git").path) ? [group] : children(group)
      }
    }
  }

  private static let outputs = ["build",".dart_tool","ios/Pods","android/.gradle"]

  private static func builds(in tree: URL, home: URL, cutoff: Date, changes: DirectoryChanges,
                             matching target: URL? = nil) throws -> [DevelopmentItem] {
    guard directory(tree), let info = try DiskUsage.node(tree), changes.old(tree, info, before: cutoff)
    else { return [] }
    var items = [DevelopmentItem]()
    var checkedSources = false
    for path in outputs {
      let url = tree.appendingPathComponent(path)
      if let target, url.path != target.path { continue }
      guard directory(url), ignored(path, in: tree) else { continue }
      if !checkedSources {
        guard try inactive(tree, before: cutoff) else { break }
        checkedSources = true
      }
      do {
        items.append(try candidate(.worktree, name: tree.lastPathComponent + " · " + path,
                                   url: url, home: home, cutoff: cutoff, tree: tree))
      } catch {
        if target != nil { throw error }
      }
    }
    return items
  }

  private static func xcode(_ project: URL, home: URL, cutoff: Date) throws -> DevelopmentItem {
    guard let dash = project.lastPathComponent.lastIndex(of: "-"),
      project.lastPathComponent[project.lastPathComponent.index(after: dash)...].wholeMatch(of: #/[a-z]{28}/#) != nil
    else { throw SafetyError.unsafe }
    return try candidate(.xcode, name: String(project.lastPathComponent[..<dash]) + " · Build",
                         url: project.appendingPathComponent("Build"), home: home, cutoff: cutoff)
  }

  private static func metadata(_ device: URL, cutoff: Date) throws -> (name: String, last: Date) {
    let plist = device.appendingPathComponent("device.plist")
    guard directory(device), UUID(uuidString: device.lastPathComponent) != nil,
      let info = try DiskUsage.node(plist), info.st_mode & S_IFMT == S_IFREG, info.st_size < 1_048_576,
      let data = try? Data(contentsOf: plist),
      let meta = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String:Any],
      meta["UDID"] as? String == device.lastPathComponent, meta["state"] as? Int == 1,
      meta["isDeleted"] as? Bool == false, meta["isEphemeral"] as? Bool == false,
      let last = meta["lastUsedAt"] as? Date, last <= cutoff,
      let name = meta["name"] as? String else { throw SafetyError.unsafe }
    return (name + " · " + device.lastPathComponent.prefix(8), last)
  }

  private static func simulator(_ device: URL, home: URL, cutoff: Date) throws -> DevelopmentItem {
    let meta = try metadata(device, cutoff: cutoff)
    return try candidate(.simulator, name: meta.name, url: device, home: home, cutoff: cutoff, lastUsed: meta.last)
  }

  // simctl の一覧取得中に起動・再停止した端末も、削除の直前に除外する。
  static func verifySimulator(_ item: DevelopmentItem) throws {
    try Ticket.checkIdle(item.url)
    let meta = try metadata(item.url, cutoff: Date().addingTimeInterval(-day))
    guard meta.last == item.lastUsed, meta.name == item.name, try Identity.checked(item.url) == item.identity,
      try Identity.checked(item.url.deletingLastPathComponent()) == item.parent else { throw SafetyError.unsafe }
  }

  static func revalidate(_ item: DevelopmentItem, home: URL, changes: DirectoryChanges = .init()) throws {
    guard item.home.path == home.path else { throw SafetyError.unsafe }
    let cutoff = Date().addingTimeInterval(-day)
    let current: DevelopmentItem?
    switch item.kind {
    case .worktree:
      guard let tree = item.tree, trees(home: home).contains(where: { $0.path == tree.path }),
        try Identity.checked(tree) == item.treeIdentity else { throw SafetyError.unsafe }
      current = try builds(in: tree, home: home, cutoff: cutoff, changes: changes, matching: item.url).first
    case .xcode:
      current = try xcode(item.url.deletingLastPathComponent(), home: home, cutoff: cutoff)
    case .simulator:
      current = try simulator(item.url, home: home, cutoff: cutoff)
    }
    guard current == item else { throw SafetyError.unsafe }
    if item.kind != .simulator { try recheck(item, cutoff: cutoff) }
  }

  // 最初の走査や lsof の間に中身やソースが変わった場合は、移動しない。
  static func recheck(_ item: DevelopmentItem, cutoff: Date) throws {
    guard let result = try DiskUsage.inspect(item.url, cutoff: cutoff), !result.recent, !result.protected,
      result.bytes == item.bytes else { throw SafetyError.unsafe }
    guard let tree = item.tree else { return }
    let path = String(item.url.path.dropFirst(tree.path.count + 1))
    guard ignored(path, in: tree), try inactive(tree, before: cutoff) else { throw SafetyError.unsafe }
  }

  static func scan(home: URL = fm.homeDirectoryForCurrentUser, now: Date = Date(),
                   changes: DirectoryChanges = .init()) throws -> [DevelopmentItem] {
    let cutoff = now.addingTimeInterval(-day)
    var items = [DevelopmentItem]()
    for tree in trees(home: home) {
      try Task.checkCancellation()
      items += (try? builds(in: tree, home: home, cutoff: cutoff, changes: changes)) ?? []
    }
    let dev = home.appendingPathComponent("Library/Developer")
    for project in children(dev.appendingPathComponent("Xcode/DerivedData")) {
      try Task.checkCancellation()
      if let item = try? xcode(project, home: home, cutoff: cutoff) { items.append(item) }
    }
    for device in children(dev.appendingPathComponent("CoreSimulator/Devices")) {
      try Task.checkCancellation()
      if let item = try? simulator(device, home: home, cutoff: cutoff) { items.append(item) }
    }
    try Task.checkCancellation()
    return items.sorted { $0.bytes > $1.bytes }
  }
}
