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
  var displayPath: String { "~/" + url.pathComponents.dropFirst(home.pathComponents.count).joined(separator: "/") }

  var canTrash: Bool {
    kind != .simulator && !url.pathComponents.starts(with: home.appendingPathComponent(".claude/worktrees").pathComponents)
  }

  var parentID: String? {
    if kind == .xcode { return "xcode" }
    return url.pathComponents.starts(with: home.appendingPathComponent(".codex/worktrees").pathComponents) ? "codex" : nil
  }
}

enum Discovery {
  static let day: TimeInterval = 86_400
  private static let fm = FileManager.default

  // 存在しない場所や条件に合わない項目は件数に含めない。
  static func record(_ error: Error, at url: URL, name: String? = nil, skipped: inout [ScanSkip]) {
    if error is Command.Failure {
      skipped.append(.folder(name ?? url.lastPathComponent, .usage))
    } else if let error = error as? CocoaError,
      error.code != .fileReadNoSuchFile && error.code != .fileNoSuchFile {
      skipped.append(.folder(name ?? url.lastPathComponent, .unreadable))
    }
  }

  private static func children(_ dir: URL, name: String? = nil, skipped: inout [ScanSkip]) throws -> [URL] {
    do {
      try Task.checkCancellation()
      guard try directory(dir) else { return [] }
      var result = [URL]()
      for name in try fm.contentsOfDirectory(atPath: dir.path) where !name.startsPath(".") {
        try Task.checkCancellation()
        let child = dir.appendingPathComponent(name)
        do {
          if try directory(child) { result.append(child) }
        } catch { record(error, at: child, skipped: &skipped) }
      }
      return result
    } catch {
      try Task.checkCancellation()
      record(error, at: dir, name: name, skipped: &skipped)
      return []
    }
  }

  private static func directory(_ url: URL) throws -> Bool {
    guard let info = try DiskUsage.node(url) else { return false }
    return info.st_mode & S_IFMT == S_IFDIR && url.resolvingSymlinksInPath().path == url.path
  }

  static func old(_ info: stat, before cutoff: Date) -> Bool {
    FileStamp(info.st_mtimespec).isOld(before: cutoff)
  }

  enum GitFailure: Error { case unavailable }

  static func git(_ dir: URL, _ args: [String], tool: URL = URL(fileURLWithPath: "/usr/bin/git"),
                  limit: TimeInterval = 30) throws -> (status: Int32, data: Data) {
    let task = Process()
    task.executableURL = tool
    task.arguments = ["--no-optional-locks", "-c", "core.fsmonitor=false", "-C", dir.path] + args
    task.environment = ["PATH":"/usr/bin:/bin", "HOME":fm.homeDirectoryForCurrentUser.path,
                        "GIT_TERMINAL_PROMPT":"0", "GIT_CONFIG_NOSYSTEM":"1", "GIT_CONFIG_GLOBAL":"/dev/null"]
    let result: (status: Int32, data: Data)
    do { result = try Command.run(task, limit: limit, output: .requireQuietStderr) }
    catch {
      try Task.checkCancellation()
      throw GitFailure.unavailable
    }
    try Task.checkCancellation()
    guard result.status == 0 || (args.first == "check-ignore" && result.status == 1)
    else { throw GitFailure.unavailable }
    return result
  }

  private static func ignored(_ path: String, in tree: URL) throws -> Bool {
    let file = tree.appendingPathComponent(".git")
    let metadata: stat?
    do { metadata = try DiskUsage.node(file) } catch { throw GitFailure.unavailable }
    guard let metadata, metadata.st_mode & S_IFMT == S_IFREG else { return false }
    guard fm.isReadableFile(atPath: file.path) else { throw GitFailure.unavailable }
    let data = try git(tree, ["worktree","list","--porcelain","-z"]).data
    guard data.starts(with: "worktree ".utf8), data.last == 0 else { throw GitFailure.unavailable }
    // 濁点などの表し方はGitとFoundationで違うことがあるため、文字列として比べる。
    guard data.split(separator: 0).dropFirst().contains(where: {
      $0.starts(with: "worktree ".utf8) && String(bytes: $0.dropFirst(9), encoding: .utf8) == tree.path
    }),
      try git(tree, ["check-ignore","-q","--","./" + path + "/"]).status == 0 else { return false }
    return try !kept(path, in: tree)
  }

  // 追跡中のファイルに加え、無視の例外（!build/keep など）で残したファイルも探す。
  static func kept(_ path: String, in tree: URL) throws -> Bool {
    try !git(tree, ["ls-files","-z","--cached","--others","--exclude-standard","--",":(icase,literal)" + path]).data.isEmpty
  }

  // ディレクトリの日時だけでは、既存ソースの上書きを検出できない。
  private static func inactive(_ tree: URL, before cutoff: Date) throws -> Bool {
    let files = try git(tree, ["ls-files","-z","--cached","--others","--exclude-standard"]).data
    for entry in files.split(separator: 0) {
      try Task.checkCancellation()
      guard let name = String(bytes: entry, encoding: .utf8), !name.startsPath("/"),
        !name.pathParts.contains(".."),
        let info = try DiskUsage.node(tree.appendingPathComponent(name, isDirectory: false)),
        old(info, before: cutoff) else { return false }
      // サブモジュールは親の一覧にフォルダ名しか出ないため、中のソースも調べる。
      if info.st_mode & S_IFMT == S_IFDIR {
        // 未取得のサブモジュールは中身があっても「./」しか返さない。空のときだけ更新なしとみなす。
        if name == "./" {
          guard try fm.contentsOfDirectory(atPath: tree.path).isEmpty else { return false }
          continue
        }
        guard try inactive(tree.appendingPathComponent(name), before: cutoff) else { return false }
      }
    }
    return true
  }

  private static func candidate(_ kind: DevelopmentItem.Kind, name: String, url: URL, home: URL,
                                cutoff: Date, tree: URL? = nil, lastUsed: Date? = nil) throws -> DevelopmentItem {
    try Task.checkCancellation()
    guard let root = try DiskUsage.node(url) else { throw SafetyError.unsafe }
    let parent = try Identity.checked(url.deletingLastPathComponent())
    let identity = try Identity.checked(url)
    guard identity.type == S_IFDIR, parent.type == S_IFDIR, identity.volume == parent.volume,
      kind == .simulator || old(root, before: cutoff),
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

  private static func trees(home: URL, skipped: inout [ScanSkip]) throws -> [URL] {
    var roots = ["worktrees", ".codex/worktrees", ".t3/worktrees", ".claude/worktrees"].map {
      home.appendingPathComponent($0)
    }
    let folders = ProjectFolders(home: home)
    for parent in (folders.builtIn + folders.names).sorted() {
      roots += try children(home.appendingPathComponent(parent), skipped: &skipped).map {
        $0.appendingPathComponent(".claude/worktrees")
      }
    }
    var result = [URL]()
    for root in roots {
      let parent = root.deletingLastPathComponent()
      let project = parent.deletingLastPathComponent()
      let owner = parent.lastPathComponent == ".claude" && project.path != home.path ? project : parent
      let label = owner.path == home.path ? "~/worktrees" : owner.lastPathComponent + " · worktrees"
      for group in try children(root, name: label, skipped: &skipped) {
        do {
          if try DiskUsage.node(group.appendingPathComponent(".git")) != nil {
            result.append(group)
          } else {
            result += try children(group, skipped: &skipped)
          }
        } catch { try Task.checkCancellation(); record(error, at: group, skipped: &skipped) }
      }
    }
    return result
  }

  private static let outputs = ["build",".dart_tool","ios/Pods","android/.gradle"]

  private static func builds(in tree: URL, home: URL, cutoff: Date, changes: DirectoryChanges,
                             skipped: inout [ScanSkip], matching target: URL? = nil) throws -> [DevelopmentItem] {
    guard try directory(tree), let info = try DiskUsage.node(tree), changes.old(tree, info, before: cutoff)
    else { return [] }
    var items = [DevelopmentItem]()
    var checkedSources = false
    for path in outputs {
      try Task.checkCancellation()
      let url = tree.appendingPathComponent(path)
      let label = tree.lastPathComponent + " · " + path
      if let target, url.path != target.path { continue }
      do {
        guard try directory(url), try ignored(path, in: tree) else { continue }
        if !checkedSources {
          guard try inactive(tree, before: cutoff) else { break }
          checkedSources = true
        }
        items.append(try candidate(.worktree, name: label,
                                   url: url, home: home, cutoff: cutoff, tree: tree))
      } catch {
        if target != nil || error is CancellationError { throw error }
        if error is GitFailure {
          skipped.append(.folder(tree.lastPathComponent, .git))
          break
        }
        record(error, at: url, name: label, skipped: &skipped)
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
    guard try directory(device), UUID(uuidString: device.lastPathComponent) != nil,
      let info = try DiskUsage.node(plist), info.st_mode & S_IFMT == S_IFREG, info.st_size < 1_048_576
    else { throw SafetyError.unsafe }
    let data = try Data(contentsOf: plist)
    guard let meta = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String:Any],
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
    var skipped = [ScanSkip]()
    let current: DevelopmentItem?
    switch item.kind {
    case .worktree:
      guard let tree = item.tree, try trees(home: home, skipped: &skipped).contains(where: { $0.path == tree.path }),
        try Identity.checked(tree) == item.treeIdentity else { throw SafetyError.unsafe }
      current = try builds(in: tree, home: home, cutoff: cutoff, changes: changes, skipped: &skipped, matching: item.url).first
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
    let path = item.url.pathComponents.dropFirst(tree.pathComponents.count).joined(separator: "/")
    guard try ignored(path, in: tree), try inactive(tree, before: cutoff) else { throw SafetyError.unsafe }
  }

  static func scan(home: URL = fm.homeDirectoryForCurrentUser, now: Date = Date(),
                   changes: DirectoryChanges = .init()) throws -> [DevelopmentItem] {
    var skipped = [ScanSkip]()
    return try scan(home: home, now: now, changes: changes, skipped: &skipped)
  }

  static func scan(home: URL, now: Date = Date(), changes: DirectoryChanges = .init(),
                   skipped: inout [ScanSkip]) throws -> [DevelopmentItem] {
    let cutoff = now.addingTimeInterval(-day)
    var items = [DevelopmentItem]()
    for tree in try trees(home: home, skipped: &skipped) {
      try Task.checkCancellation()
      do {
        items += try builds(in: tree, home: home, cutoff: cutoff, changes: changes, skipped: &skipped)
      } catch { try Task.checkCancellation(); record(error, at: tree, skipped: &skipped) }
    }
    let dev = home.appendingPathComponent("Library/Developer")
    for project in try children(dev.appendingPathComponent("Xcode/DerivedData"), skipped: &skipped) {
      try Task.checkCancellation()
      do { items.append(try xcode(project, home: home, cutoff: cutoff)) }
      catch { try Task.checkCancellation(); record(error, at: project, skipped: &skipped) }
    }
    for device in try children(dev.appendingPathComponent("CoreSimulator/Devices"), skipped: &skipped) {
      try Task.checkCancellation()
      do { items.append(try simulator(device, home: home, cutoff: cutoff)) }
      catch { try Task.checkCancellation(); record(error, at: device, skipped: &skipped) }
    }
    try Task.checkCancellation()
    return items.sorted { $0.bytes > $1.bytes }
  }
}
