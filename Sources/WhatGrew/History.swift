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

struct Snapshot {
  let date: Date
  let rows: [Sample]
  let skipped: Int
  let totalDelta: Int64?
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

  func scan(force: Bool) async throws -> Snapshot {
    let support = try FileManager.default.url(
      for: .applicationSupportDirectory, in: .userDomainMask,
      appropriateFor: nil, create: true
    )
    let folder = Self.dataFolder(in: support)
    try FileManager.default.createDirectory(
      at: folder, withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])
    let db = try Measurements(folder.appendingPathComponent(Self.databaseName))
    let now = Date().timeIntervalSince1970
    let cached = force ? nil : try db.latest(before: now)
    let time = cached ?? now
    var rows: [Sample] = []
    var skipped = 0
    var readings: [String: Int64] = [:]
    let rules = try Rule.load()
    for rule in rules {
      try Task.checkCancellation()
      guard rule.url.resolvingSymlinksInPath().path == rule.url.path else {
        skipped += 1
        continue
      }
      let ticket = rule.risk == .green ? try? Ticket.capture(rule) : nil
      let bytes: Int64
      if let cached {
        guard let value = try db.value(rule.id, at: cached) else {
          skipped += 1
          continue
        }
        guard let node = try? DiskUsage.node(rule.url) else { continue }
        // 同じ場所に作り直されたキャッシュには古い計測値を使わない。
        guard try db.value("inode/" + rule.id, at: cached) == Int64(bitPattern: node.st_ino),
          try db.value("device/" + rule.id, at: cached) == Int64(node.st_dev)
        else {
          skipped += 1
          continue
        }
        bytes = value
      } else {
        do {
          guard let node = try DiskUsage.node(rule.url), let size = try DiskUsage.measure(rule.url)
          else {
            readings[rule.id] = 0
            continue
          }
          readings["inode/" + rule.id] = Int64(bitPattern: node.st_ino)
          readings["device/" + rule.id] = Int64(node.st_dev)
          readings[rule.id] = size
          bytes = size
        } catch {
          try Task.checkCancellation()
          skipped += 1
          continue
        }
      }
      let delta = try db.delta(rule.id, bytes: bytes, at: time)
      rows.append(Sample(rule: rule, bytes: bytes, delta: delta, ticket: ticket))
    }
    if cached == nil { try db.save(readings, at: now) }
    return Snapshot(
      date: Date(timeIntervalSince1970: time), rows: rows, skipped: skipped,
      totalDelta: try db.totalDelta(rules.map(\.id), at: time))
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
      throw CocoaError(.fileReadUnknown)
    }
    return info
  }

  // ファイル内容は開かず、割り当て済みブロックのみ数える。
  static func measure(_ url: URL) throws -> Int64? {
    guard let root = try node(url) else { return nil }
    let kind = root.st_mode & S_IFMT
    if kind == S_IFREG { return root.st_blocks * 512 }
    guard kind == S_IFDIR else { throw CocoaError(.fileReadUnsupportedScheme) }
    var failed = false
    guard
      let walker = FileManager.default.enumerator(
        at: url, includingPropertiesForKeys: [],
        errorHandler: { _, _ in
          failed = true
          return false
        })
    else { throw CocoaError(.fileReadUnknown) }
    var hardLinks: Set<Identity> = []
    var total: Int64 = 0
    for case let child as URL in walker {
      try Task.checkCancellation()
      guard let info = try node(child) else { continue }
      guard info.st_dev == root.st_dev else {
        walker.skipDescendants()
        continue
      }
      guard info.st_mode & S_IFMT == S_IFREG else { continue }
      if info.st_nlink > 1 {
        let key = Identity(device: info.st_dev, inode: info.st_ino)
        if !hardLinks.insert(key).inserted { continue }
      }
      total += info.st_blocks * 512
    }
    if failed { throw CocoaError(.fileReadUnknown) }
    return total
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
    try execute("BEGIN IMMEDIATE")
    do {
      for (key, bytes) in values.merging(["/scan": 0], uniquingKeysWith: { _, new in new }) {
        try execute(
          "INSERT INTO measurements VALUES(?,?,?)", [.key(key), .time(time), .bytes(bytes)])
      }
      try execute("DELETE FROM measurements WHERE time < ?", [.time(time - 7 * Self.day)])
      try execute("COMMIT")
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

  func totalDelta(_ keys: [String], at time: Double) throws -> Int64? {
    var total: Int64?
    for key in keys {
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
