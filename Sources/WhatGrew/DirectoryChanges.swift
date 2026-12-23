import Foundation

struct FileStamp: Equatable {
  let seconds, nanos: Int

  init(_ stamp: timespec) {
    seconds = stamp.tv_sec
    nanos = stamp.tv_nsec
  }

  func isOld(before cutoff: Date) -> Bool {
    Double(seconds) + Double(nanos) / 1e9 <= cutoff.timeIntervalSince1970
  }
}

// 親の日時は書き戻さない。直下の差分が今回の1件だけなら、元の日時で判定する。
struct DirectoryChanges {
  private struct State: Equatable {
    let identity: Identity
    let modified, changed: FileStamp
    let children: [String: Identity]

    init(_ dir: URL) throws {
      identity = try Identity.checked(dir)
      guard identity.type == S_IFDIR, let before = try DiskUsage.node(dir) else { throw SafetyError.unsafe }
      modified = FileStamp(before.st_mtimespec)
      changed = FileStamp(before.st_ctimespec)
      var entries = [String: Identity]()
      for name in try FileManager.default.contentsOfDirectory(atPath: dir.path) {
        entries[name] = try Identity(dir.appendingPathComponent(name, isDirectory: false))
      }
      guard let after = try DiskUsage.node(dir), try Identity.checked(dir) == identity,
        modified == FileStamp(after.st_mtimespec), changed == FileStamp(after.st_ctimespec)
      else { throw SafetyError.unsafe }
      children = entries
    }
  }

  private var records: [String: (state: State, original: FileStamp)] = [:]

  func old(_ url: URL, _ info: stat, before cutoff: Date) -> Bool {
    if Discovery.old(info, before: cutoff) { return true }
    guard info.st_mode & S_IFMT == S_IFDIR, let record = records[url.path],
      record.state == (try? State(url)) else { return false }
    return record.original.isOld(before: cutoff)
  }

  mutating func tracking<T>(_ item: DevelopmentItem, restoring: Bool, _ operation: () throws -> T) rethrows -> T {
    let dir = item.url.deletingLastPathComponent()
    let name = item.url.lastPathComponent
    let before = try? State(dir)
    let result = try operation()
    let prior = records.removeValue(forKey: dir.path)
    guard let before, let after = try? State(dir), before.identity == after.identity,
      before.identity == item.parent else { return result }
    var expected = before.children
    if restoring {
      guard expected[name] == nil else { return result }
      expected[name] = item.identity
    } else {
      guard expected.removeValue(forKey: name) == item.identity else { return result }
    }
    guard expected == after.children else { return result }
    let original = prior.flatMap { $0.state == before ? $0.original : nil } ?? before.modified
    records[dir.path] = (after, original)
    return result
  }
}
