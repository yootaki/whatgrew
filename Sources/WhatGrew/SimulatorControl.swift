import Foundation

struct SimulatorControl {
  enum Failure: Error {
    case unavailable, changed, failed, unconfirmed, temporaryFile

    var message: String {
      switch self {
      case .unavailable:
        tr("simctlを利用できません。Xcodeの設定を確認してください。",
           "simctl is unavailable. Check your Xcode settings.")
      case .temporaryFile:
        tr("一時ファイルを作成できませんでした。ディスクの空き容量を確認してください。",
           "Couldn’t create a temporary file. Check the free space on your disk.")
      case .changed:
        tr("停止状態や最終利用日時を確認できませんでした。再スキャンしてください。",
           "Couldn’t verify shutdown and last use. Scan again.")
      case .failed:
        tr("simctlで削除できませんでした。Xcodeで状態を確認してください。",
           "simctl couldn’t delete the simulator. Check its status in Xcode.")
      case .unconfirmed:
        tr("削除結果を確認できませんでした。再スキャンしてください。",
           "Couldn’t confirm deletion. Scan again.")
      }
    }
  }

  private struct Listing: Decodable {
    struct Device: Decodable { let udid, state, name: String }
    let devices: [String: [Device]]
  }

  private let runner: (([String]) throws -> Data)?
  private let tool, temporaryDirectory: URL
  private let listLimit, deleteLimit: TimeInterval

  init(tool: URL = URL(fileURLWithPath: "/usr/bin/xcrun"), listLimit: TimeInterval = 30,
       deleteLimit: TimeInterval = 120, temporaryDirectory: URL = FileManager.default.temporaryDirectory,
       run: (([String]) throws -> Data)? = nil) {
    self.tool = tool
    self.temporaryDirectory = temporaryDirectory
    self.listLimit = listLimit
    self.deleteLimit = deleteLimit
    runner = run
  }

  // 一覧の取得は時間切れで打ち切る。削除は途中で止めず、呼び出し側が一覧を取り直して結果を確かめる。
  func run(_ args: [String]) throws -> Data {
    if let runner { return try runner(args) }
    let listing = args.first == "list"
    let task = Process()
    task.executableURL = tool
    task.arguments = ["simctl"] + args
    do {
      let result = try Command.run(task, limit: listing ? listLimit : deleteLimit,
        output: listing ? .standard : .discard, directory: temporaryDirectory, stopOnTimeout: listing)
      guard result.status == 0 else { throw listing ? Failure.unavailable : Failure.failed }
      return result.data
    } catch Command.Failure.timeout where !listing {
      return Data()
    } catch Command.Failure.temporaryFile {
      throw Failure.temporaryFile
    } catch is Command.Failure {
      throw Failure.unavailable
    }
  }

  private func matches(_ id: UUID) throws -> [Listing.Device] {
    let data = try run(["list","devices","--json"])
    let list = try JSONDecoder().decode(Listing.self, from: data)
    return list.devices.values.flatMap { $0 }.filter { UUID(uuidString: $0.udid) == id }
  }

  func delete(_ item: DevelopmentItem, home: URL) throws {
    let key = item.url.lastPathComponent
    guard runner != nil || home.path == FileManager.default.homeDirectoryForCurrentUser.path,
      item.kind == .simulator, let id = UUID(uuidString: key),
      item.url.deletingLastPathComponent().path == home.appendingPathComponent("Library/Developer/CoreSimulator/Devices").path
    else { throw Failure.changed }
    try Discovery.revalidate(item, home: home)
    let devices = try matches(id)
    guard devices.count == 1, devices[0].state == "Shutdown",
      devices[0].name + " · " + key.prefix(8) == item.name else { throw Failure.changed }
    try Discovery.verifySimulator(item)
    _ = try run(["delete", id.uuidString])
    // 削除コマンドは実行済みなので、理由によらず「結果を確認できない」と伝える。
    guard (try? matches(id).isEmpty) == true else { throw Failure.unconfirmed }
  }
}
