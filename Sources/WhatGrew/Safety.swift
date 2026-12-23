import Darwin
import Foundation

// 区切りの直後に結合文字があっても、スラッシュやドットを独立したバイトとして扱う。
extension String {
  func startsPath(_ prefix: String) -> Bool {
    utf8.starts(with: prefix.utf8)
  }

  func endsPath(_ suffix: String) -> Bool {
    utf8.suffix(suffix.utf8.count).elementsEqual(suffix.utf8)
  }

  var containsSlash: Bool { utf8.contains(UInt8(ascii: "/")) }

  var pathParts: [String] {
    utf8.split(separator: UInt8(ascii: "/"), omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
  }
}

enum Risk: String, Codable { case green, yellow, red }
enum SafetyError: Error { case busy, invalidRule, unsafe, missingReceipt }

struct Rule: Codable, Identifiable {
  let id, name, path, reason, impact, command: String
  let risk: Risk

  var url: URL {
    url(in: FileManager.default.homeDirectoryForCurrentUser)
  }

  func url(in home: URL) -> URL {
    home.appendingPathComponent(String(decoding: path.utf8.dropFirst(2), as: UTF8.self))
  }

  // ルールの誤編集で移動権限が増えないよう、許可する組だけを独立して固定。
  private static let allowed = [
    "npx": "~/.npm/_npx",
    "uv": "~/.cache/uv", "playwright": "~/Library/Caches/ms-playwright",
    "npm": "~/.npm/_cacache", "pnpm": "~/Library/Caches/pnpm",
    "pip": "~/Library/Caches/pip", "homebrew": "~/Library/Caches/Homebrew/downloads",
    "xcode": "~/Library/Developer/Xcode/DerivedData", "yarn": "~/Library/Caches/Yarn",
  ]

  static func gradle(_ version: String) -> Rule? {
    guard version.utf8.count <= 32,
      version.wholeMatch(of: #/[0-9]+(?:\.[0-9]+){1,2}/#) != nil else { return nil }
    return Rule(id: "gradle-" + version, name: "Gradle \(version) · Transforms",
      path: "~/.gradle/caches/\(version)/transforms",
      reason: "ビルド時に変換したライブラリです。", impact: "次のビルドで再生成します。",
      command: "", risk: .green)
  }

  static func gradleRules(in root: URL) throws -> [Rule] {
    guard try DiskUsage.node(root) != nil else { return [] }
    guard try Identity.checked(root).type == S_IFDIR else { throw SafetyError.unsafe }
    return try FileManager.default.contentsOfDirectory(atPath: root.path).sorted().compactMap { version in
      try Task.checkCancellation()
      guard let rule = gradle(version) else { return nil }
      let folder = root.appendingPathComponent(version)
      guard try DiskUsage.node(folder).map({ $0.st_mode & S_IFMT == S_IFDIR }) == true else { return nil }
      return rule
    }
  }

  var splitLength: Int? {
    if id == "npx" { return 16 }
    return id.hasPrefix("gradle-") && !id.containsSlash ? 32 : nil
  }

  static func validKey(_ key: String, length: Int) -> Bool {
    key.utf8.count == length && key.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
  }

  func part(_ key: String) -> Rule? {
    guard let length = splitLength, Self.validKey(key, length: length), authorized else { return nil }
    let title = id == "npx" ? "npx" : name
    return Rule(id: id + "/" + key, name: title + " · " + key.prefix(8),
      path: path + "/" + key, reason: reason, impact: impact, command: "", risk: .green)
  }

  private var authorized: Bool {
    if id.containsSlash {
      let parts = id.pathParts
      guard parts.count == 2 else { return false }
      let base = parts[0], key = parts[1]
      if base == "npx", Self.validKey(key, length: 16) { return path == "~/.npm/_npx/" + key }
      guard base.hasPrefix("gradle-"), Self.validKey(key, length: 32),
        let rule = Self.gradle(String(base.dropFirst(7))) else { return false }
      return path == rule.path + "/" + key
    }
    if let fixed = Self.allowed[id] { return fixed == path }
    guard id.hasPrefix("gradle-") else { return false }
    return Self.gradle(String(id.dropFirst(7)))?.path == path
  }

  static func load() throws -> [Rule] {
    guard let files = Bundle.module.urls(forResourcesWithExtension: "yaml", subdirectory: "rules"),
      !files.isEmpty
    else { throw SafetyError.invalidRule }
    let rules = try files.map { file in
      // YAML 1.2 の JSON 互換部分のみを受け付ける。
      let data = try Data(contentsOf: file)
      let rule = try JSONDecoder().decode(Rule.self, from: data)
      guard file.deletingPathExtension().lastPathComponent == rule.id else {
        throw SafetyError.invalidRule
      }
      return rule
    }
    try validate(rules)
    return rules.sorted { $0.id < $1.id }
  }

  var localized: Rule {
    guard !usesJapanese else { return self }
    let text: (String, String, String)
    if id.hasPrefix("gradle-") || id.startsPath("npx/") {
      return Rule(id: id, name: name, path: path, reason: id.startsPath("npx/") ? "Packages downloaded by npx." : "Libraries transformed during builds.",
        impact: id.startsPath("npx/") ? "The next run may download packages again." : "The next build will regenerate them.", command: "", risk: risk)
    }
    switch id {
    case "npx": text = ("npx cache", "Packages downloaded by npx.", "The next run may download them again.")
    case "claude": text = ("Claude settings, credentials and skills", "Stores preferences and chat history.", "Settings and history will be lost.")
    case "codex": text = ("Codex worktrees", "Parallel tasks create working copies.", "Uncommitted changes and untracked files may be lost.")
    case "cursor": text = ("Cursor state", "Stores chat and extension data.", "You may lose history and workspace state.")
    case "env": text = ("Environment variables", "May contain credentials.", "Some tools may stop working.")
    case "gnupg": text = ("GnuPG keys", "Stores encryption and signing keys.", "You will lose access to encrypted data.")
    case "homebrew": text = ("Homebrew downloads", "Stores downloaded installers.", "The next install will download them again.")
    case "huggingface": text = ("Hugging Face models", "Updates may leave multiple versions.", "Models may become unavailable offline.")
    case "lmstudio": text = ("LM Studio models", "Stores models for local inference.", "Locally customized models may be lost.")
    case "npm", "yarn": text = (id == "npm" ? "npm cache" : "Yarn cache", "Stores downloaded dependencies.", "The next install will download them again.")
    case "ollama": text = ("Ollama models", "Stores model weights.", "Local inference will require another download.")
    case "pip", "uv": text = (id + " cache", "Stores downloaded Python packages.", "The next install will download them again.")
    case "playwright": text = ("Playwright browsers", "Stores browsers for testing.", "Reinstall the browsers before running tests.")
    case "pnpm": text = ("pnpm cache", "Stores dependency metadata.", "The next install will download it again.")
    case "ssh": text = ("SSH keys and settings", "Stores private keys for connections.", "You will lose access to servers.")
    case "vscode": text = ("VS Code local history", "Stores earlier versions of edited files.", "You will lose the ability to restore local versions.")
    case "xcode": text = ("Xcode DerivedData", "Builds and indexing create intermediate files.", "The next build will take longer.")
    default: return self
    }
    return Rule(id: id, name: text.0, path: path, reason: text.1, impact: text.2, command: command, risk: risk)
  }

  static func validate(_ rules: [Rule]) throws {
    var ids = Set<String>()
    for rule in rules {
      let parts = rule.path.pathParts
      guard ids.insert(rule.id).inserted, parts.first == "~", parts.count > 1,
        parts.allSatisfy({ !["", ".", ".."].contains($0) }),
        [rule.id, rule.name, rule.reason, rule.impact].allSatisfy({ !$0.isEmpty }),
        rule.path.rangeOfCharacter(from: .controlCharacters) == nil,
        rule.risk != .green || rule.authorized,
        rule.risk != .red || rule.command.isEmpty
      else { throw SafetyError.invalidRule }
      if rule.risk == .green {
        for other in rules where other.id != rule.id {
          let lhs = rule.path.lowercased().precomposedStringWithCanonicalMapping + "/"
          let rhs = other.path.lowercased().precomposedStringWithCanonicalMapping + "/"
          guard !lhs.startsPath(rhs), !rhs.startsPath(lhs) else { throw SafetyError.invalidRule }
        }
      }
    }
  }
}

struct Identity: Equatable {
  let volume: dev_t
  let inode: ino_t
  let type: mode_t

  init(_ url: URL) throws {
    var info = stat()
    guard lstat(url.path, &info) == 0 else { throw SafetyError.unsafe }
    volume = info.st_dev
    inode = info.st_ino
    type = info.st_mode & S_IFMT
  }

  static func checked(_ url: URL) throws -> Identity {
    guard url.resolvingSymlinksInPath().path == url.path else { throw SafetyError.unsafe }
    return try Identity(url)
  }
}

struct Ticket: Equatable {
  private let url: URL
  private let identity: Identity
  private let parent: Identity
  private let requireOldBuild: Bool

  fileprivate init(url: URL, directory: Bool, requireOldBuild: Bool = false) throws {
    self.requireOldBuild = requireOldBuild
    self.url = url
    parent = try Identity.checked(url.deletingLastPathComponent())
    identity = try Identity.checked(url)
    guard identity.type == (directory ? S_IFDIR : S_IFREG),
      identity.volume == parent.volume
    else { throw SafetyError.unsafe }
  }

  static func capture(_ rule: Rule) throws -> Ticket {
    guard rule.risk == .green else { throw SafetyError.unsafe }
    try Rule.validate([rule])
    return try Ticket(url: rule.url, directory: true, requireOldBuild: rule.id == "xcode")
  }

  private func verify() throws {
    guard try Identity.checked(url.deletingLastPathComponent()) == parent,
      try Identity.checked(url) == identity
    else { throw SafetyError.unsafe }
  }

  static func checkIdle(_ url: URL, tool: URL = URL(fileURLWithPath: "/usr/sbin/lsof"), limit: TimeInterval = 60) throws {
    let task = Process()
    task.executableURL = tool
    task.arguments = ["-nP", "-Fp", "+D", url.path]
    let result = try Command.run(task, limit: limit, output: .combined)
    if result.data.first == Character("p").asciiValue || result.status == 0 { throw SafetyError.busy }
    guard result.status == 1, result.data.isEmpty else { throw Command.Failure.unavailable }
  }

  static func finalCheck(_ url: URL, tool: URL = URL(fileURLWithPath: "/usr/sbin/lsof"),
                         limit: TimeInterval = 5) throws {
    let task = Process()
    task.executableURL = tool
    task.arguments = ["-nP", "-Fpn"]
    let result = try Command.run(task, limit: limit)
    guard result.status == 0 else { throw Command.Failure.unavailable }
    try checkOpenPaths(url, data: result.data)
  }

  static func checkOpenPaths(_ url: URL, data: Data) throws {
    // 標準のAPFSは大文字小文字を区別しないため、表記が違っても同じ場所とみなす。
    func canonical(_ path: String) -> String {
      let normalized = path.lowercased().precomposedStringWithCanonicalMapping
      return normalized.startsPath("/private/") ? String(normalized.dropFirst(8)) : normalized
    }
    let target = canonical(url.path)
    let prefix = target + "/"
    var foundPath = false
    guard data.first == UInt8(ascii: "p"), target.rangeOfCharacter(from: .controlCharacters) == nil
    else { throw Command.Failure.unavailable }
    for line in String(decoding: data, as: UTF8.self).components(separatedBy: "\n") where line.startsPath("n/") {
      foundPath = true
      let path = canonical(unescape(String(line.dropFirst())))
      if path == target || path.startsPath(prefix) { throw SafetyError.busy }
    }
    guard foundPath else { throw Command.Failure.unavailable }
  }

  // lsof はロケールにより UTF-8 の各バイトを \xHH で出力し、実際の \ は二重にする。
  private static func unescape(_ path: String) -> String {
    let slash = UInt8(ascii: "\\")
    guard path.utf8.contains(slash) else { return path }
    var bytes = path.utf8[...]
    var result = [UInt8]()
    while let byte = bytes.popFirst() {
      guard byte == slash, let code = bytes.popFirst() else { result.append(byte); continue }
      if code == UInt8(ascii: "x"), bytes.count >= 2,
        let value = UInt8(String(decoding: bytes.prefix(2), as: UTF8.self), radix: 16) {
        result.append(value)
        bytes = bytes.dropFirst(2)
      } else {
        switch code {
        case UInt8(ascii: "n"): result.append(UInt8(ascii: "\n"))
        case UInt8(ascii: "r"): result.append(UInt8(ascii: "\r"))
        case UInt8(ascii: "t"): result.append(UInt8(ascii: "\t"))
        default: result.append(code)
        }
      }
    }
    return String(decoding: result, as: UTF8.self)
  }

  private static let protectedNames: Set<String> = [
    ".ssh", ".claude", ".codex", ".git", ".aws", ".gnupg", "skills",
    "memory", "memory.md", "credentials", "auth.json", "id_rsa", "id_ed25519",
  ]

  static func isProtected(_ child: URL) -> Bool {
    let name = child.lastPathComponent.lowercased()
    return protectedNames.contains(name) || name == ".env" || name.startsPath(".env.") || name.endsPath(".pem")
  }

  static func inspectContents(_ url: URL) throws {
    let identity = try Identity.checked(url)
    var failed = false
    guard
      let entries = FileManager.default.enumerator(
        at: url, includingPropertiesForKeys: [],
        errorHandler: { _, _ in
          failed = true
          return false
        })
    else { throw SafetyError.unsafe }
    for case let child as URL in entries {
      guard !isProtected(child), try Identity(child).volume == identity.volume
      else {
        throw SafetyError.unsafe
      }
    }
    if failed { throw SafetyError.unsafe }
  }

  // 日次の提案を出した時点から、対象そのものに変更があれば承認を無効にする。
  var modificationDate: Date? {
    do {
      try verify()
      // URL.resourceValues は同じURLに対する前回の値をキャッシュする。
      var info = stat()
      guard lstat(url.path, &info) == 0 else { return nil }
      let time = info.st_mtimespec
      return Date(timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_nsec) / 1e9)
    } catch { return nil }
  }

  func trash(ifUnchangedSince stamp: Date? = nil, changes: DirectoryChanges = .init(),
             afterIdle: () throws -> Void = {}) throws -> Receipt {
    try verify()
    if identity.type == S_IFDIR {
      // 計測後の再検査は lsof の後にまとめ、大きなキャッシュも移動時の走査は1回にする。
      try Self.checkIdle(url)
      try afterIdle()
      try verify()
      if requireOldBuild {
        guard let result = try DiskUsage.inspect(url, changes: changes, cutoff: Date().addingTimeInterval(-Discovery.day)),
          !result.recent, !result.protected else { throw SafetyError.unsafe }
      } else {
        try Self.inspectContents(url)
      }
      try Self.finalCheck(url)
    }
    return try move(stamp: stamp)
  }

  #if DEBUG
  static func captureCache(_ rule: Rule, in home: URL) throws -> Ticket {
    try Rule.validate([rule])
    let temp = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".build")
    guard home.deletingLastPathComponent().path == temp.path,
      rule.risk == .green, home.lastPathComponent.startsPath("whatgrew-test-") else { throw SafetyError.unsafe }
    return try Ticket(url: rule.url(in: home), directory: true, requireOldBuild: rule.id == "xcode")
  }
  #endif

  static func trashDevelopment(_ item: DevelopmentItem, home: URL,
                               changes: inout DirectoryChanges) throws -> Receipt {
    guard item.canTrash else { throw SafetyError.unsafe }
    let ticket = try Ticket(url: item.url, directory: true)
    guard ticket.identity == item.identity, ticket.parent == item.parent else { throw SafetyError.unsafe }
    try Discovery.revalidate(item, home: home, changes: changes)
    return try changes.tracking(item, restoring: false) {
      try finalCheck(item.url)
      guard let node = try DiskUsage.node(item.url), FileStamp(node.st_mtimespec) == item.modified
      else { throw SafetyError.unsafe }
      return try ticket.move(stamp: nil)
    }
  }

  private func move(stamp: Date?) throws -> Receipt {
    try verify()
    if let stamp, modificationDate != stamp { throw SafetyError.unsafe }
    var moved: NSURL?
    try FileManager.default.trashItem(at: url, resultingItemURL: &moved)
    guard let moved else { throw SafetyError.missingReceipt }
    return Receipt(source: moved as URL, target: url, identity: identity, parent: parent)
  }
}

struct Receipt {
  private let source, target: URL
  private let identity, parent: Identity

  fileprivate init(source: URL, target: URL, identity: Identity, parent: Identity) {
    self.source = source
    self.target = target
    self.identity = identity
    self.parent = parent
  }

  func restore() throws {
    guard try Identity.checked(source) == identity,
      try Identity.checked(target.deletingLastPathComponent()) == parent,
      renamex_np(source.path, target.path, UInt32(RENAME_EXCL)) == 0
    else {
      throw SafetyError.unsafe
    }
  }
}

struct Practice {
  let ticket: Ticket
  let url: URL

  private init(url: URL) throws {
    self.url = url
    ticket = try Ticket(url: url, directory: false)
  }

  static func create() throws -> Practice {
    let url = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
      .appendingPathComponent("whatgrew-\(UUID().uuidString).cache")
    try Data(repeating: 0x41, count: 4 * 1024 * 1024).write(to: url, options: .withoutOverwriting)
    return try Practice(url: url)
  }

  func finish() throws {
    var info = stat()
    if lstat(url.path, &info) != 0 && errno == ENOENT { return }
    _ = try ticket.trash()
  }
}
