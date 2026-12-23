import Darwin
import Foundation

enum Command {
  enum Failure: Error { case temporaryFile, unavailable, timeout }
  enum Output { case standard, combined, discard }

  // 子が出力先を開いたままでも終了を待てるよう、パイプの代わりに匿名の一時ファイルを使う。
  static func run(_ task: Process, limit: TimeInterval, output: Output = .standard,
                  directory: URL = FileManager.default.temporaryDirectory,
                  stopOnTimeout: Bool = true) throws -> (status: Int32, data: Data) {
    let file: FileHandle?
    if output == .discard {
      file = nil
    } else {
      var path = Array(directory.appendingPathComponent("whatgrew-XXXXXX").path.utf8CString)
      let fd = mkstemp(&path)
      guard fd >= 0 else { throw Failure.temporaryFile }
      file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
      guard unlink(path) == 0 else { throw Failure.temporaryFile }
    }
    defer { try? file?.close() }
    task.standardOutput = file ?? FileHandle.nullDevice
    task.standardError = output == .combined ? file : FileHandle.nullDevice
    let done = DispatchSemaphore(value: 0)
    task.terminationHandler = { _ in done.signal() }
    do { try task.run() } catch { throw Failure.unavailable }
    guard done.wait(timeout: .now() + limit) == .success else {
      if stopOnTimeout && task.isRunning { kill(task.processIdentifier, SIGKILL) }
      throw Failure.timeout
    }
    guard task.terminationReason == .exit else { throw Failure.unavailable }
    guard let file else { return (task.terminationStatus, Data()) }
    do {
      try file.seek(toOffset: 0)
      return (task.terminationStatus, try file.readToEnd() ?? Data())
    } catch { throw Failure.temporaryFile }
  }
}
