import Darwin
import Foundation
import SQLite3

struct Sample: Identifiable {
  let rule: Rule
  var id: String { rule.id }
  let bytes: Int64
  let delta: Int64?
  let ticket: Ticket?
}

enum ScanSkip {
  enum Reason {
    case link, unreadable, outdated, git, usage

    var description: String {
      switch self {
      case .link: tr("シンボリックリンクのため対象外", "Excluded symbolic link")
      case .unreadable: tr("読み取れません。アクセス権を確認してください", "Couldn’t read. Check permissions")
      case .git: tr("Gitの状態を確認できません", "Couldn’t check Git status")
      case .usage: tr("使用状況を確認できません", "Couldn’t check whether it’s in use")
      case .outdated: tr("前回の計測値を使えません。再スキャンしてください", "Previous size unavailable. Scan again")
      }
    }
  }

  case rule(Rule, Reason)
  case folder(String, Reason)

  var description: String {
    switch self {
    case .rule(let rule, let reason): "\(rule.localized.name) · \(reason.description)"
    case .folder(let name, let reason): "\(name) · \(reason.description)"
    }
  }
}

struct Snapshot {
  let date: Date
  let rows: [Sample]
  var skipped: Int
  let totalDelta: Int64?
  var trend: [TrendPoint] = []
  var development: [DevelopmentItem] = []
  var historyUnavailable = false
  var skippedItems: [ScanSkip] = []
  var fromCache = false
}

actor History {
  private static let databaseName = "measurements.sqlite"

  static func dataFolder(in support: URL) -> URL {
    let current = support.appendingPathComponent("WhatGrew", isDirectory: true)
    let legacy = support.appendingPathComponent("Omoi", isDirectory: true)
    // 旧版の履歴がある場合は、SQLiteファイルを移動・複製せずそのまま使う。
    let fm = FileManager.default
    if !fm.fileExists(atPath: current.appendingPathComponent(databaseName).path),
      fm.fileExists(atPath: legacy.appendingPathComponent(databaseName).path) {
      return legacy
    }
    return current
  }

  // リンク先が消えていると resolvingSymlinksInPath だけでは区別できない。
  private func isLink(_ url: URL) -> Bool {
    if let info = try? DiskUsage.node(url), info.st_mode & S_IFMT == S_IFLNK { return true }
    return url.resolvingSymlinksInPath().path != url.path
  }

  private func open(_ support: URL?) throws -> Measurements {
    let support = try support ?? FileManager.default.url(
      for: .applicationSupportDirectory, in: .userDomainMask,
      appropriateFor: nil, create: true
    )
    let folder = Self.dataFolder(in: support)
    try FileManager.default.createDirectory(
      at: folder, withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])
    return try Measurements(folder.appendingPathComponent(Self.databaseName))
  }

  func scan(force: Bool, changes: DirectoryChanges = .init(),
            home: URL = FileManager.default.homeDirectoryForCurrentUser, support: URL? = nil) async throws -> Snapshot {
    let now = Date().timeIntervalSince1970
    var skipped = [ScanSkip]()
    var rules = try Rule.load()
    let root = home.appendingPathComponent(".gradle/caches")
    do {
      rules += try Rule.gradleRules(in: root)
    } catch {
      try Task.checkCancellation()
      skipped.append(.folder("Gradle", isLink(root) ? .link : .unreadable))
    }
    try Rule.validate(rules)
    var developmentSkipped = [ScanSkip]()
    let development = try Discovery.scan(home: home, changes: changes, skipped: &developmentSkipped)
    try Task.checkCancellation()
    let db = try? open(support)
    var result: Snapshot
    do {
      let cached = force ? nil : try db?.latest(before: now)
      result = try snapshot(rules, home: home, db: db, time: cached ?? now, cached: cached,
                            changes: changes, skipped: skipped)
    } catch {
      // 履歴を途中までしか読めなかった場合、古い値と実測値は混ぜない。
      try Task.checkCancellation()
      result = try snapshot(rules, home: home, db: nil, time: now, cached: nil,
                            changes: changes, skipped: skipped)
    }
    result.development = development
    result.skippedItems += developmentSkipped
    result.skipped = result.skippedItems.count
    return result
  }

  private func snapshot(_ rules: [Rule], home: URL, db: Measurements?, time: Double, cached: Double?,
                        changes: DirectoryChanges, skipped: [ScanSkip]) throws -> Snapshot {
    var rows: [Sample] = []
    var readings: [String: Int64] = [:]
    var skipped = skipped
    try collect(rules, home: home, db: db, time: time, cached: cached, changes: changes,
                rows: &rows, readings: &readings, skipped: &skipped)
    try Task.checkCancellation()
    let date = Date(timeIntervalSince1970: time)
    if let db {
      func compare() throws -> Snapshot {
        let keys = rules.filter { $0.risk != .red && !$0.id.containsSlash && readings[$0.id] != nil }.map(\.id)
        let compared = try rows.map { row -> Sample in
          try Task.checkCancellation()
          guard let bytes = readings[row.id] else { return row }
          return Sample(rule: row.rule, bytes: row.bytes, delta: try db.delta(row.id, bytes: bytes, at: time),
                        ticket: row.ticket)
        }
        return Snapshot(date: date, rows: compared, skipped: skipped.count,
          totalDelta: try db.totalDelta(rules.map(\.id), at: time), trend: try db.trend(keys, at: time),
          skippedItems: skipped, fromCache: cached != nil)
      }
      do {
        if cached != nil { return try compare() }
        return try db.save(readings, at: time, comparing: compare)
      } catch {
        try Task.checkCancellation()
        if cached != nil { throw error }
      }
    }
    // 保存や比較に失敗しても完了した走査をやり直さず、実測値だけを表示する。
    return Snapshot(date: date, rows: rows, skipped: skipped.count, totalDelta: nil,
                    historyUnavailable: true, skippedItems: skipped)
  }

  private func collect(_ rules: [Rule], home: URL, db: Measurements?, time: Double, cached: Double?,
                       changes: DirectoryChanges, rows: inout [Sample],
                       readings: inout [String: Int64], skipped: inout [ScanSkip]) throws {
    for rule in rules {
      try Task.checkCancellation()
      let url = rule.url(in: home)
      guard !isLink(url) else {
        skipped.append(.rule(rule, .link))
        continue
      }
      var ticket = rule.risk == .green && url.path == rule.url.path ? try? Ticket.capture(rule) : nil
      let bytes: Int64
      if let cached, let db {
        guard let value = try db.value(rule.id, at: cached) else {
          skipped.append(.rule(rule, .outdated))
          continue
        }
        readings[rule.id] = value
        let current: stat?
        do { current = try DiskUsage.node(url) }
        catch { skipped.append(.rule(rule, .unreadable)); continue }
        guard let node = current else { continue }
        // 同じ場所に作り直されたキャッシュには古い計測値を使わない。
        guard try db.value("inode/" + rule.id, at: cached) == Int64(bitPattern: node.st_ino),
          try db.value("device/" + rule.id, at: cached) == Int64(node.st_dev)
        else {
          skipped.append(.rule(rule, .outdated))
          continue
        }
        if try db.value("blocked/" + rule.id, at: cached) != 0 { ticket = nil }
        bytes = value
      } else {
        do {
          guard let value = try measure(rule, url: url, now: time, changes: changes, ticket: &ticket,
                                        readings: &readings, rows: &rows) else { continue }
          bytes = value
        } catch {
          try Task.checkCancellation()
          skipped.append(.rule(rule, .unreadable))
          continue
        }
      }
      if bytes == 0 && rule.risk == .green { continue }
      rows.append(Sample(rule: rule, bytes: bytes, delta: nil, ticket: ticket))
    }
  }

  private func measure(_ rule: Rule, url: URL, now: Double, changes: DirectoryChanges, ticket: inout Ticket?,
                       readings: inout [String: Int64], rows: inout [Sample]) throws -> Int64? {
    let cutoff = rule.id == "xcode" ? Date(timeIntervalSince1970: now - Discovery.day) : nil
    guard let node = try DiskUsage.node(url),
      let result = try DiskUsage.inspect(url, changes: changes, splitLength: rule.splitLength, cutoff: cutoff)
    else {
      readings[rule.id] = 0
      return nil
    }
    let size = result.bytes
    if result.protected || result.recent { ticket = nil }
    readings["blocked/" + rule.id] = result.protected || result.recent ? 1 : 0
    readings["inode/" + rule.id] = Int64(bitPattern: node.st_ino)
    readings["device/" + rule.id] = Int64(node.st_dev)
    readings[rule.id] = size
    var remaining = size
    if result.protected, ticket == nil, rule.splitLength != nil {
      // 履歴は親の合計だけを保存し、画面では選択可能な分を親から差し引く。
      let largest = result.parts.filter { $0.value >= 50_000_000 }.sorted {
        $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value
      }
      for (key, amount) in largest.prefix(12) {
        guard url.path == rule.url.path, let part = rule.part(key), let child = try? Ticket.capture(part) else { continue }
        rows.append(Sample(rule: part, bytes: amount, delta: nil, ticket: child))
        remaining -= amount
      }
    }
    return remaining
  }
}

enum DiskUsage {
  private struct Identity: Hashable {
    let device: dev_t
    let inode: ino_t
  }

  static func node(_ url: URL) throws -> stat? {
    var info = stat()
    guard lstat(url.path, &info) == 0 else {
      if errno == ENOENT { return nil }
      if errno == ENOTDIR { throw POSIXError(.ENOTDIR) }
      throw CocoaError(.fileReadUnknown)
    }
    return info
  }

  // ファイル内容は開かず、割り当て済みブロックのみ数える。
  static func measure(_ url: URL) throws -> Int64? {
    try inspect(url)?.bytes
  }

  static func inspect(_ url: URL, changes: DirectoryChanges = .init(), splitLength: Int? = nil, cutoff: Date? = nil) throws
    -> (bytes: Int64, protected: Bool, parts: [String: Int64], recent: Bool)? {
    guard let root = try node(url) else { return nil }
    var recent = cutoff.map { !changes.old(url, root, before: $0) } ?? false
    let kind = root.st_mode & S_IFMT
    if kind == S_IFREG { return (root.st_blocks * 512, false, [:], recent) }
    guard kind == S_IFDIR else { throw CocoaError(.fileReadUnsupportedScheme) }
    var failed = false
    guard let walker = FileManager.default.enumerator(
        at: url, includingPropertiesForKeys: [],
        errorHandler: { _, _ in
          failed = true
          return false
        })
    else { throw CocoaError(.fileReadUnknown) }
    var parts: [String: Int64] = [:]
    var current: String?
    var blocked = false
    var hardLinks: Set<Identity> = []
    var total: Int64 = 0
    for case let child as URL in walker {
      try Task.checkCancellation()
      if splitLength != nil && walker.level == 1 { current = nil }
      guard let info = try node(child) else { continue }
      if let cutoff, !recent { recent = !changes.old(child, info, before: cutoff) }
      if let splitLength, walker.level == 1 {
        let key = child.lastPathComponent
        current = info.st_mode & S_IFMT == S_IFDIR && Rule.validKey(key, length: splitLength) ? key : nil
      }
      if Ticket.isProtected(child) || info.st_dev != root.st_dev {
        blocked = true
        if let current { parts[current] = nil }
        current = nil
      }
      guard info.st_dev == root.st_dev else {
        blocked = true
        walker.skipDescendants()
        continue
      }
      guard info.st_mode & S_IFMT == S_IFREG else { continue }
      if info.st_nlink > 1 {
        let key = Identity(device: info.st_dev, inode: info.st_ino)
        if !hardLinks.insert(key).inserted { continue }
      }
      if let current { parts[current, default: 0] += info.st_blocks * 512 }
      total += info.st_blocks * 512
    }
    if failed { throw CocoaError(.fileReadUnknown) }
    return (total, blocked, parts, recent)
  }
}

final class Measurements {
  private let handle: OpaquePointer
  private static let day: Double = 86_400
  private enum Failure: Error { case database }

  init(_ url: URL) throws {
    var db: OpaquePointer?
    guard sqlite3_open(url.path, &db) == SQLITE_OK, let db else {
      sqlite3_close(db)
      throw Failure.database
    }
    handle = db
    // 最長250ミリ秒待つ。中断されたら待つのをやめ、保存を取り消す。
    let waiting = sqlite3_busy_handler(db, { _, tries in
      guard tries < 25, !Task.isCancelled else { return 0 }
      usleep(10_000)
      return Task.isCancelled ? 0 : 1
    }, nil)
    guard waiting == SQLITE_OK else { throw Failure.database }
    try execute(
      """
      CREATE TABLE IF NOT EXISTS measurements(
        key TEXT NOT NULL, time REAL NOT NULL, bytes INTEGER NOT NULL,
        PRIMARY KEY(key, time)
      ) WITHOUT ROWID
      """)
  }

  deinit { sqlite3_close(handle) }

  private enum Value {
    case time(Double)
    case key(String)
    case bytes(Int64)

    func bind(to statement: OpaquePointer, at index: Int32) -> Int32 {
      switch self {
      case .time(let t): return sqlite3_bind_double(statement, index, t)
      case .key(let s):
        return sqlite3_bind_text(
          statement, index, s, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
      case .bytes(let n): return sqlite3_bind_int64(statement, index, n)
      }
    }
  }

  @discardableResult
  private func query<T>(_ sql: String, _ arguments: [Value], read: (OpaquePointer) -> T) throws
    -> T?
  {
    var stmt: OpaquePointer?
    guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
      throw Failure.database
    }
    defer { sqlite3_finalize(stmt) }
    for (index, value) in arguments.enumerated() {
      guard value.bind(to: stmt, at: Int32(index + 1)) == SQLITE_OK else { throw Failure.database }
    }
    switch sqlite3_step(stmt) {
    case SQLITE_ROW: return read(stmt)
    case SQLITE_DONE: return nil
    default: throw Failure.database
    }
  }

  private func execute(_ sql: String, _ arguments: [Value] = []) throws {
    try query(sql, arguments) { _ in () }
  }

  func save(_ values: [String: Int64], at time: Double) throws {
    try save(values, at: time, comparing: {})
  }

  func save<T>(_ values: [String: Int64], at time: Double, comparing: () throws -> T) throws -> T {
    try Task.checkCancellation()
    try execute("BEGIN IMMEDIATE")
    do {
      for (key, bytes) in values.merging(["/scan": 0], uniquingKeysWith: { _, new in new }) {
        try Task.checkCancellation()
        try execute(
          "INSERT INTO measurements VALUES(?,?,?)", [.key(key), .time(time), .bytes(bytes)])
      }
      try execute("DELETE FROM measurements WHERE time < ?", [.time(time - 7 * Self.day)])
      let result = try comparing()
      try Task.checkCancellation()
      try execute("COMMIT")
      return result
    } catch {
      try? execute("ROLLBACK")
      throw error
    }
  }

  func latest(before now: Double) throws -> Double? {
    try query(
      "SELECT time FROM measurements WHERE key='/scan' AND time>? AND time<=? ORDER BY time DESC LIMIT 1",
      [.time(now - Self.day), .time(now)]
    ) { sqlite3_column_double($0, 0) }
  }

  func value(_ key: String, at time: Double) throws -> Int64? {
    try query(
      "SELECT bytes FROM measurements WHERE key=? AND time=?",
      [.key(key), .time(time)]
    ) { sqlite3_column_int64($0, 0) }
  }

  func trend(_ keys: [String], at time: Double) throws -> [TrendPoint] {
    // 直近7日間を24時間ごとに区切り、各区間の最後の実測だけを使う。
    var times: [Double] = []
    for offset in (0..<7).reversed() {
      if let stamp = try latest(before: time - Double(offset) * Self.day) { times.append(stamp) }
    }
    if times.count == 1, let previous = try latest(before: time.nextDown),
      previous > time - Self.day { times.insert(previous, at: 0) }
    guard times.count >= 2 else { return [] }
    var totals: [Int64] = []
    for key in keys {
      try Task.checkCancellation()
      let series = try times.compactMap { try value(key, at: $0) }
      guard series.count == times.count else { continue }
      totals = totals.isEmpty ? series : zip(totals, series).map(+)
    }
    return zip(times, totals).map { TrendPoint(date: Date(timeIntervalSince1970: $0), bytes: $1) }
  }

  func totalDelta(_ keys: [String], at time: Double) throws -> Int64? {
    var total: Int64?
    for key in keys {
      try Task.checkCancellation()
      guard let current = try value(key, at: time),
        let change = try delta(key, bytes: current, at: time)
      else { continue }
      total = (total ?? 0) + change
    }
    return total
  }

  func delta(_ key: String, bytes: Int64, at time: Double) throws -> Int64? {
    try query(
      "SELECT bytes FROM measurements WHERE key=? AND time>=? AND time<? ORDER BY time LIMIT 1",
      [.key(key), .time(time - 7 * Self.day), .time(time)]
    ) { bytes - sqlite3_column_int64($0, 0) }
  }
}
