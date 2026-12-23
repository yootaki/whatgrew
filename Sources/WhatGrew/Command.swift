import Darwin
import Foundation

enum Command {
  enum Failure: Error { case unavailable, timeout }
  enum Output { case standard, combined, discard }

  static func run(_ task: Process, limit: TimeInterval, output: Output = .standard,
                  stopOnTimeout: Bool = true) throws -> (status: Int32, data: Data) {
    var fds: [Int32] = [-1, -1]
    guard output == .discard || pipe(&fds) == 0 else { throw Failure.unavailable }
    let fd = fds[0]
    defer { if fd >= 0 { close(fd) } }
    let writer = fd < 0 ? nil : FileHandle(fileDescriptor: fds[1], closeOnDealloc: true)
    defer { try? writer?.close() }
    guard fd < 0 || fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { throw Failure.unavailable }
    task.standardOutput = writer ?? FileHandle.nullDevice
    task.standardError = output == .combined ? writer : FileHandle.nullDevice
    let done = DispatchSemaphore(value: 0)
    task.terminationHandler = { _ in done.signal() }
    do { try task.run() } catch { throw Failure.unavailable }
    try? writer?.close()
    let deadline = DispatchTime.now() + limit
    do {
      let data = try collect(fd, done: done, deadline: deadline)
      guard task.terminationReason == .exit else { throw Failure.unavailable }
      return (task.terminationStatus, data)
    } catch {
      if stopOnTimeout && task.isRunning { kill(task.processIdentifier, SIGKILL) }
      throw error
    }
  }

  private static func collect(_ fd: Int32, done: DispatchSemaphore, deadline: DispatchTime) throws -> Data {
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 65536)
    var event = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
    while fd >= 0 {
      if done.wait(timeout: .now()) == .success {
        // 孫が書き込み側を持ち続けても、子の終了時点で残っていた分だけで戻る。
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw Failure.unavailable }
        var remaining = Int(info.st_size)
        while remaining > 0 {
          let n = read(fd, &buffer, min(buffer.count, remaining))
          if n < 0 && errno == EINTR { continue }
          guard n > 0 else { throw Failure.unavailable }
          data.append(buffer, count: n)
          remaining -= n
        }
        return data
      }
      guard DispatchTime.now() < deadline else { throw Failure.timeout }
      let ready = poll(&event, 1, 10)
      if ready == 0 || (ready < 0 && errno == EINTR) { continue }
      guard ready > 0 else { throw Failure.unavailable }
      let n = read(fd, &buffer, buffer.count)
      if n < 0 && (errno == EINTR || errno == EAGAIN) { continue }
      guard n >= 0 else { throw Failure.unavailable }
      if n == 0 { break }
      data.append(buffer, count: n)
    }
    guard done.wait(timeout: deadline) == .success else { throw Failure.timeout }
    return data
  }
}
