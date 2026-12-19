import Darwin
import Foundation

enum Risk: String, Codable { case green, yellow, red }
enum SafetyError: Error { case busy, invalidRule, unsafe, missingReceipt }

struct Rule: Codable, Identifiable {
  let id, name, path, reason, impact, command: String
  let risk: Risk

  var url: URL {
    FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
      String(path.dropFirst(2)))
  }

  // ルールの誤編集で移動権限が増えないよう、許可する組だけを独立して固定。
  private static let allowed = [
    "uv": "~/.cache/uv", "playwright": "~/Library/Caches/ms-playwright",
    "npm": "~/.npm/_cacache", "pnpm": "~/Library/Caches/pnpm",
    "pip": "~/Library/Caches/pip", "homebrew": "~/Library/Caches/Homebrew/downloads",
    "xcode": "~/Library/Developer/Xcode/DerivedData", "yarn": "~/Library/Caches/Yarn",
  ]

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

  static func validate(_ rules: [Rule]) throws {
    var ids = Set<String>()
    for rule in rules {
      let parts = rule.path.components(separatedBy: "/")
      guard ids.insert(rule.id).inserted, parts.first == "~", parts.count > 1,
        parts.allSatisfy({ !["", ".", ".."].contains($0) }),
        [rule.id, rule.name, rule.reason, rule.impact].allSatisfy({ !$0.isEmpty }),
        rule.path.rangeOfCharacter(from: .controlCharacters) == nil,
        rule.risk != .green || allowed[rule.id] == rule.path,
        rule.risk != .red || rule.command.isEmpty
      else { throw SafetyError.invalidRule }
      if rule.risk == .green {
        for other in rules where other.id != rule.id {
          let lhs = rule.path.lowercased() + "/"
          let rhs = other.path.lowercased() + "/"
          guard !lhs.hasPrefix(rhs), !rhs.hasPrefix(lhs) else { throw SafetyError.invalidRule }
        }
      }
    }
  }
}

private struct Identity: Equatable {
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

  fileprivate init(url: URL, directory: Bool) throws {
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
    return try Ticket(url: rule.url, directory: true)
  }

  private func verify() throws {
    guard try Identity.checked(url.deletingLastPathComponent()) == parent,
      try Identity.checked(url) == identity
    else { throw SafetyError.unsafe }
  }

  static func checkIdle(_ url: URL) throws {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
    task.arguments = ["-nP", "-Fp", "+D", url.path]
    let diagnostics = Pipe()
    task.standardOutput = diagnostics
    task.standardError = diagnostics
    try task.run()
    let output = diagnostics.fileHandleForReading.readDataToEndOfFile()
    task.waitUntilExit()
    if output.first == Character("p").asciiValue || task.terminationStatus == 0 { throw SafetyError.busy }
    guard task.terminationReason == .exit, task.terminationStatus == 1, output.isEmpty else {
      throw SafetyError.unsafe
    }
  }

  static func inspectContents(_ url: URL) throws {
    let identity = try Identity.checked(url)
    let protected = Set([
      ".ssh", ".claude", ".codex", ".git", ".aws", ".gnupg", "skills",
      "memory", "memory.md", "credentials", "auth.json", "id_rsa", "id_ed25519",
    ])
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
      let name = child.lastPathComponent.lowercased()
      guard !protected.contains(name), name != ".env", !name.hasPrefix(".env."),
        !name.hasSuffix(".pem"), try Identity(child).volume == identity.volume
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

  func trash(ifUnchangedSince stamp: Date? = nil) throws -> Receipt {
    try verify()
    if identity.type == S_IFDIR {
      try Self.inspectContents(url)
      try Self.checkIdle(url)
    }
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
