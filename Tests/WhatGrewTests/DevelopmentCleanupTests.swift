import Combine
import XCTest
@testable import WhatGrew

final class DevelopmentCleanupTests: XCTestCase {
  let fm = FileManager.default
  let home = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".build")
    .appendingPathComponent("whatgrew-test-" + UUID().uuidString)
  private var derived: URL { home.appendingPathComponent("Library/Developer/Xcode/DerivedData") }
  private var build: URL { derived.appendingPathComponent("App-abcdefghijklmnopqrstuvwxyzab/Build") }
  let old = Date().addingTimeInterval(-90_000)

  override func tearDownWithError() throws {
    if fm.fileExists(atPath: home.path) { try fm.removeItem(at: home) }
  }

  func age(_ url: URL) throws {
    try fm.setAttributes([.modificationDate: old], ofItemAtPath: url.path)
  }

  func artifact(_ folder: URL) throws {
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("data")
    try Data(repeating: 7, count: 8192).write(to: file)
    try age(file)
    try age(folder)
  }

  func git(_ root: URL, _ args: String...) throws {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    p.arguments = ["-C",root.path,"-c","user.name=Test","-c","user.email=fixture@example.invalid",
      "-c","commit.gpgsign=false","-c","core.hooksPath=/dev/null"] + args
    p.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin", "GIT_CONFIG_NOSYSTEM":"1"]
    try p.run()
    p.waitUntilExit()
    XCTAssertEqual(p.terminationStatus, 0)
  }

  func worktree(_ folder: String = ".codex/worktrees", group: String = "group") throws -> URL {
    let repo = home.appendingPathComponent("main")
    let tree = home.appendingPathComponent(folder + "/" + group + "/old tree")
    try fm.createDirectory(at: repo, withIntermediateDirectories: true)
    try git(repo,"init","-q")
    try "build/\n.dart_tool/\n".write(to: repo.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)
    try git(repo,"add",".gitignore")
    try git(repo,"commit","-qm","fixture")
    try git(repo,"worktree","add","--detach","-q",tree.path)
    for path in ["build",".dart_tool"] { try artifact(tree.appendingPathComponent(path)) }
    try age(tree.appendingPathComponent(".gitignore"))
    try age(tree)
    return tree
  }

  @MainActor private func model(_ rows: [Sample] = [], control: SimulatorControl = .init { _ in
    XCTFail("Unexpected simctl"); throw SafetyError.unsafe
  }) throws -> Model {
    let model = Model(home: home, simulators: control)
    model.display(Snapshot(date: Date(), rows: rows, skipped: 0, totalDelta: 300,
                           development: try Discovery.scan(home: home)))
    return model
  }

  @MainActor private func waitForMove(_ model: Model) async throws {
    guard model.busy else { return }
    let done = expectation(description: "ファイル移動の完了")
    let observation = model.$busy.first(where: { !$0 }).sink { _ in done.fulfill() }
    defer { observation.cancel() }
    await fulfillment(of: [done], timeout: 60)
    XCTAssertFalse(model.busy)
  }

  @MainActor func testFolderRemovedFromSettingsIsRejected() async throws {
    let key = "projectFolders", previous = UserDefaults.standard.object(forKey: key)
    defer { UserDefaults.standard.set(previous, forKey: key) }
    UserDefaults.standard.set(["work"], forKey: key)
    let tree = try worktree("work/app/.claude/worktrees")
    let model = try model()
    let items = model.developmentBuilds
    XCTAssertEqual(items.count, 2)
    UserDefaults.standard.removeObject(forKey: key)
    model.trashDevelopment(items)
    try await waitForMove(model)
    XCTAssertNil(model.deadline)
    XCTAssertTrue(fm.fileExists(atPath: tree.appendingPathComponent("build").path))
    UserDefaults.standard.set(["work"], forKey: key)
    for item in items { XCTAssertNoThrow(try Discovery.revalidate(item, home: home)) }
  }

  @MainActor func testWorktreeSequentialBulkUndoAndOutsideChange() async throws {
    let tree = try worktree()
    let rule = try XCTUnwrap(Rule.load().first { $0.id == "codex" })
    let model = try model([Sample(rule: rule, bytes: 99_000, delta: 7, ticket: nil)])
    let items = model.developmentBuilds
    XCTAssertEqual(items.count, 2)
    XCTAssertTrue(model.menuTargets.isEmpty)
    XCTAssertTrue(model.agentTargets.isEmpty)
    XCTAssertFalse(Report.text(model.rows, masked: false, date: nil, free: nil).contains("old tree"))
    for item in items {
      model.trashDevelopment([item])
      try await waitForMove(model)
      XCTAssertFalse(fm.fileExists(atPath: item.url.path))
      XCTAssertEqual(model.undoBytes, item.bytes)
    }
    XCTAssertEqual(model.total, 99_000 - items.reduce(0) { $0 + $1.bytes })
    XCTAssertEqual(model.total + model.movedBytes, 99_000)
    XCTAssertEqual(model.delta, 300)
    await model.undo()
    await model.undo()
    XCTAssertEqual(model.total, 99_000)
    XCTAssertEqual(model.movedBytes, 0)
    XCTAssertEqual(model.development.count, 2)
    model.trashDevelopment(model.developmentBuilds)
    try await waitForMove(model)
    XCTAssertTrue(model.development.isEmpty)
    XCTAssertEqual(model.undoBytes, items.reduce(0) { $0 + $1.bytes })
    await model.undo()
    XCTAssertNil(model.deadline)
    XCTAssertEqual(model.development.count, 2)
    try fm.createDirectory(at: tree.appendingPathComponent("other"), withIntermediateDirectories: false)
    model.trashDevelopment(items)
    try await waitForMove(model)
    XCTAssertNil(model.deadline)
    XCTAssertEqual(model.development.count, 2)
  }

  @MainActor func testChangedGitAndSourcesAndPartialFailure() async throws {
    let tree = try worktree("worktrees")
    let model = try model()
    let items = model.developmentBuilds
    XCTAssertEqual(items.count, 2)
    let source = tree.appendingPathComponent(".gitignore")
    try fm.setAttributes([.modificationDate: Date()], ofItemAtPath: source.path)
    model.trashDevelopment(items)
    try await waitForMove(model)
    XCTAssertNil(model.deadline)
    try ".dart_tool/\n".write(to: source, atomically: false, encoding: .utf8)
    try age(source)
    model.trashDevelopment(items)
    try await waitForMove(model)
    XCTAssertEqual(model.development.map { $0.url.lastPathComponent }, ["build"])
    XCTAssertEqual(model.movedBytes, 0)
    await model.undo()
    try "build/\n.dart_tool/\n".write(to: source, atomically: false, encoding: .utf8)
    try age(source)
    try git(tree,"add","-f","build/data")
    model.trashDevelopment(items.filter { $0.url.lastPathComponent == "build" })
    try await waitForMove(model)
    XCTAssertNil(model.deadline)
    XCTAssertEqual(model.development.count, 2)
  }

  @MainActor func testClaudeReviewOnly() throws {
    _ = try worktree(".claude/worktrees")
    let model = try model()
    XCTAssertEqual(model.development.count, 2)
    XCTAssertTrue(model.developmentBuilds.isEmpty)
    model.trashDevelopment(model.development)
    XCTAssertFalse(model.busy)
  }

  #if DEBUG
  private func xcodeSample() throws -> Sample {
    try artifact(build)
    try artifact(derived.appendingPathComponent("index"))
    try age(build.deletingLastPathComponent())
    try age(derived)
    let rule = try XCTUnwrap(Rule.load().first { $0.id == "xcode" })
    return Sample(rule: rule, bytes: try XCTUnwrap(DiskUsage.measure(derived)), delta: 88,
                  ticket: try Ticket.captureCache(rule, in: home))
  }

  @MainActor func testXcodeChildParentAndSharedUndo() async throws {
    let row = try xcodeSample()
    let model = try model([row])
    let item = try XCTUnwrap(model.development.first)
    model.trashDevelopment([item])
    try await waitForMove(model)
    XCTAssertEqual(model.green, row.bytes - item.bytes)
    XCTAssertEqual(model.movedBytes, item.bytes)
    let first = try XCTUnwrap(model.deadline)
    model.trashAll()
    try await waitForMove(model)
    XCTAssertFalse(fm.fileExists(atPath: derived.path))
    XCTAssertEqual(model.movedBytes, row.bytes)
    await model.undo()
    XCTAssertGreaterThanOrEqual(try XCTUnwrap(model.deadline), first)
    XCTAssertTrue(model.development.isEmpty)
    await model.undo()
    XCTAssertEqual(model.green, row.bytes)
    XCTAssertEqual(model.development, [item])
    model.trashFromMenu(model.menuTargets)
    try await waitForMove(model)
    XCTAssertTrue(model.development.isEmpty)
    XCTAssertTrue(model.rows.isEmpty)
    await model.undo()
    XCTAssertEqual(model.development, [item])
    XCTAssertEqual(model.movedBytes, 0)
  }

  @MainActor func testRecentXcodeBuildBlocksParentAndChild() async throws {
    let row = try xcodeSample()
    let model = try model([row])
    XCTAssertEqual(model.development.count, 1)
    let file = build.appendingPathComponent("data")
    try fm.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
    XCTAssertTrue(try Discovery.scan(home: home).isEmpty)
    model.trashDevelopment(model.development)
    try await waitForMove(model)
    model.trashAll()
    try await waitForMove(model)
    XCTAssertTrue(fm.fileExists(atPath: file.path))
    XCTAssertNil(model.deadline)
    XCTAssertEqual(model.green, row.bytes)
  }

  #endif

  @MainActor func testStaleProtectedBusyAndReplacedBuild() async throws {
    try artifact(build)
    let model = try model()
    let item = try XCTUnwrap(model.development.first)
    let handle = try FileHandle(forReadingFrom: build.appendingPathComponent("data"))
    model.trashDevelopment([item])
    try await waitForMove(model)
    XCTAssertNil(model.deadline)
    try handle.close()
    let file = build.appendingPathComponent(".env")
    try Data().write(to: file)
    try age(file)
    try age(build)
    model.trashDevelopment([item])
    try await waitForMove(model)
    XCTAssertNil(model.deadline)
    try fm.moveItem(at: build, to: build.appendingPathExtension("old"))
    try artifact(build)
    model.trashDevelopment([item])
    try await waitForMove(model)
    XCTAssertNil(model.deadline)
    XCTAssertTrue(fm.fileExists(atPath: build.path))
  }

  @MainActor func testGuardsInternalLinkAndRestoreConflict() async throws {
    try artifact(build)
    let outside = home.appendingPathComponent("keep")
    try Data([9]).write(to: outside)
    let link = build.appendingPathComponent("framework")
    try fm.createSymbolicLink(at: link, withDestinationURL: outside)
    // リンク先の時刻を変更しない。
    var times = [timespec(tv_sec: Int(old.timeIntervalSince1970), tv_nsec: 0),
                 timespec(tv_sec: Int(old.timeIntervalSince1970), tv_nsec: 0)]
    XCTAssertEqual(utimensat(AT_FDCWD, link.path, &times, AT_SYMLINK_NOFOLLOW), 0)
    try age(build)
    let model = try model()
    let item = try XCTUnwrap(model.development.first)
    model.step = 1
    model.trashDevelopment([item])
    XCTAssertFalse(model.busy)
    model.step = 0
    model.agentReview = AgentReview(id: UUID(), expiresAt: Date(), approvableAt: Date(), rows: [])
    model.trashDevelopment([item])
    XCTAssertFalse(model.busy)
    model.agentReview = nil
    model.trashDevelopment([item, item])
    XCTAssertFalse(model.busy)
    model.trashDevelopment([item])
    try await waitForMove(model)
    XCTAssertEqual(try Data(contentsOf: outside), Data([9]))
    XCTAssertNotNil(model.deadline)
    model.busy = true
    await model.undo()
    XCTAssertFalse(fm.fileExists(atPath: build.path))
    model.busy = false
    try fm.createDirectory(at: build, withIntermediateDirectories: false)
    await model.undo()
    XCTAssertNotNil(model.deadline)
    try fm.removeItem(at: build)
    await model.undo()
    XCTAssertNil(model.deadline)
    XCTAssertEqual(try Data(contentsOf: link), Data([9]))
  }
}

extension DevelopmentCleanupTests {
  private func device(_ id: String, state: Int = 1, last: Date? = nil) throws {
    let dir = home.appendingPathComponent("Library/Developer/CoreSimulator/Devices/" + id)
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    let props: [String:Any] = ["UDID":id,"name":"Fixture","state":state,"lastUsedAt":last ?? old,
                              "isDeleted":false,"isEphemeral":false]
    try PropertyListSerialization.data(fromPropertyList: props, format: .xml, options: 0)
      .write(to: dir.appendingPathComponent("device.plist"))
  }

  @MainActor func testSimulatorOnlyConfirmedUUIDAndNoUndo() async throws {
    let id = UUID().uuidString
    for name in [id,"all","unavailable","-h"] { try device(name) }
    var commands = [[String]]()
    let model = try model(control: .init { args in
      commands.append(args)
      let devices = commands.count == 1 ? [["udid":id,"state":"Shutdown","name":"Fixture"]] : []
      return try JSONSerialization.data(withJSONObject: ["devices":["runtime":devices]])
    })
    XCTAssertEqual(model.development.count, 1)
    let item = try XCTUnwrap(model.development.first)
    XCTAssertTrue(model.developmentBuilds.isEmpty)
    model.trashDevelopment([item])
    XCTAssertFalse(model.busy)
    model.step = 2
    model.deleteSimulator(item)
    XCTAssertFalse(model.busy)
    model.step = 0
    model.deleteSimulator(item)
    try await waitForMove(model)
    let list = ["list","devices","--json"]
    XCTAssertEqual(commands, [list, ["delete",id], list])
    XCTAssertGreaterThan(try XCTUnwrap(model.free), 0)
    XCTAssertTrue(model.development.isEmpty)
    XCTAssertNil(model.deadline)
    XCTAssertTrue(fm.fileExists(atPath: item.url.path))
  }

  @MainActor func testUndoTimeStopsWhileAnotherMoveRuns() async throws {
    try artifact(build)
    let model = try model()
    model.trashDevelopment(model.developmentBuilds)
    try await waitForMove(model)
    let first = try XCTUnwrap(model.deadline)
    let start = Date()
    model.pauseUndo(at: start)
    await model.undo()
    XCTAssertFalse(fm.fileExists(atPath: build.path))
    XCTAssertEqual(model.undoRemaining(until: first, at: start.addingTimeInterval(60)), first.timeIntervalSince(start), accuracy: 0.01)
    model.resumeUndo(at: start.addingTimeInterval(60))
    XCTAssertEqual(model.undoRemaining(until: first, at: first.addingTimeInterval(-3)), 3, accuracy: 0.01)
    XCTAssertEqual(try XCTUnwrap(model.deadline).timeIntervalSince(first), 60, accuracy: 0.01)
    await model.undo()
    XCTAssertTrue(fm.fileExists(atPath: build.path))
  }

  // ルートの日時が変わらない、確認中の上書き・保護ファイルの追加・ソース更新も見つける。
  @MainActor func testRecheckFindsChangesDuringValidation() throws {
    let tree = try worktree()
    let nested = tree.appendingPathComponent("build/nested")
    try artifact(nested)
    try age(tree.appendingPathComponent("build"))
    let item = try XCTUnwrap(Discovery.scan(home: home).first { $0.url.lastPathComponent == "build" })
    let cutoff = Date().addingTimeInterval(-Discovery.day)
    try Discovery.recheck(item, cutoff: cutoff)
    let data = nested.appendingPathComponent("data")
    try fm.setAttributes([.modificationDate: Date()], ofItemAtPath: data.path)
    XCTAssertThrowsError(try Discovery.recheck(item, cutoff: cutoff))
    try age(data)
    try Discovery.recheck(item, cutoff: cutoff)
    let secret = nested.appendingPathComponent(".env")
    try Data().write(to: secret)
    try age(secret)
    try age(nested)
    XCTAssertThrowsError(try Discovery.recheck(item, cutoff: cutoff))
    try fm.removeItem(at: secret)
    try age(nested)
    try Discovery.recheck(item, cutoff: cutoff)
    try fm.setAttributes([.modificationDate: Date()], ofItemAtPath: tree.appendingPathComponent(".gitignore").path)
    XCTAssertThrowsError(try Discovery.recheck(item, cutoff: cutoff))
  }

  @MainActor func testSimulatorOpenedDuringListIsKept() async throws {
    let id = UUID().uuidString
    try device(id)
    var commands = [[String]]()
    var handle: FileHandle?
    let model = try model(control: .init { args in
      commands.append(args)
      handle = try FileHandle(forReadingFrom: self.home.appendingPathComponent("Library/Developer/CoreSimulator/Devices/\(id)/device.plist"))
      return try JSONSerialization.data(withJSONObject: ["devices":["runtime":[["udid":id,"state":"Shutdown","name":"Fixture"]]]])
    })
    model.deleteSimulator(try XCTUnwrap(model.development.first))
    try await waitForMove(model)
    XCTAssertEqual(commands, [["list","devices","--json"]])
    XCTAssertEqual(model.development.count, 1)
    try handle?.close()
  }

  func testUnresponsiveSimctlDoesNotBlock() throws {
    try fm.createDirectory(at: home, withIntermediateDirectories: true)
    let tool = home.appendingPathComponent("slow")
    let mark = home.appendingPathComponent("finished")
    try "#!/bin/sh\n[ \"$2\" = list ] && { sleep 8 & wait; }\nsleep 1\ntouch '\(mark.path)'\n".write(to: tool, atomically: true, encoding: .utf8)
    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
    let control = SimulatorControl(tool: tool, listLimit: 0.3, deleteLimit: 0.3)
    let start = Date()
    XCTAssertThrowsError(try control.run(["list"])) { XCTAssertEqual($0 as? SimulatorControl.Failure, .unavailable) }
    XCTAssertNoThrow(try control.run(["delete", UUID().uuidString]))
    XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    XCTAssertFalse(fm.fileExists(atPath: mark.path))
    Thread.sleep(forTimeInterval: 1.5)
    XCTAssertTrue(fm.fileExists(atPath: mark.path))
  }

  @MainActor func testNestedOutputsAndPartialUndoRetry() async throws {
    let tree = try worktree()
    let ignore = tree.appendingPathComponent(".gitignore")
    try "build/\n.dart_tool/\nios/Pods/\nandroid/.gradle/\n".write(to: ignore, atomically: false, encoding: .utf8)
    try age(ignore)
    for path in ["ios/Pods", "android/.gradle"] {
      try artifact(tree.appendingPathComponent(path))
      try age(tree.appendingPathComponent(path).deletingLastPathComponent())
    }
    try age(tree)
    let model = try model()
    let items = model.developmentBuilds
    XCTAssertEqual(items.count, 4)
    model.trashDevelopment(items)
    try await waitForMove(model)
    XCTAssertTrue(items.allSatisfy { !fm.fileExists(atPath: $0.url.path) })
    let blocked = tree.appendingPathComponent("ios/Pods")
    try fm.createDirectory(at: blocked, withIntermediateDirectories: false)
    let until = try XCTUnwrap(model.deadline)
    var states = [Bool]()
    let observation = model.$busy.dropFirst().sink { states.append($0) }
    await model.undo()
    observation.cancel()
    XCTAssertEqual(states, [true, false])
    XCTAssertNil(model.restoredDeadline)
    XCTAssertEqual(model.deadline, until)
    XCTAssertEqual(model.development.count, 3)
    XCTAssertNotNil(model.deadline)
    try fm.removeItem(at: blocked)
    await model.undo()
    XCTAssertNil(model.deadline)
    XCTAssertEqual(Set(model.development.map(\.id)), Set(items.map(\.id)))
    XCTAssertTrue(items.allSatisfy { fm.fileExists(atPath: $0.url.appendingPathComponent("data").path) })
  }

  @MainActor func testSimulatorWaitsForBuildUndo() async throws {
    try device(UUID().uuidString)
    try artifact(build)
    let model = try model()
    let simulator = try XCTUnwrap(model.development.first { $0.kind == .simulator })
    model.trashDevelopment(model.developmentBuilds)
    try await waitForMove(model)
    XCTAssertNotNil(model.deadline)
    model.deleteSimulator(simulator)
    XCTAssertFalse(model.busy)
    await model.undo()
    XCTAssertTrue(fm.fileExists(atPath: build.path))
  }

  // 配布版の作業フォルダは「/」なので、練習用ファイルは一時フォルダに置く。
  func testPracticeFileDoesNotDependOnWorkingDirectory() throws {
    let file = try Practice.create()
    defer { file.discard() }
    XCTAssertEqual(file.url.deletingLastPathComponent().path, fm.temporaryDirectory.resolvingSymlinksInPath().path)
  }

  @MainActor func testSimulatorStateChangeOrFailureStaysVisible() async throws {
    let id = UUID().uuidString
    try device(id)
    for state in ["Booted","Shutdown","unavailable","unknown"] {
      var deleted = false
      let model = try model(control: .init { args in
        if state == "unavailable" { throw SimulatorControl.Failure.unavailable }
        if args.first == "delete" {
          deleted = true
          if state == "Shutdown" { throw SimulatorControl.Failure.failed }
        }
        let status = state == "Booted" ? state : "Shutdown"
        let devices = [["udid":id,"state":status,"name":"Fixture"]]
        return try JSONSerialization.data(withJSONObject: ["devices":["runtime":devices]])
      })
      let item = try XCTUnwrap(model.development.first)
      model.deleteSimulator(item)
      try await waitForMove(model)
      XCTAssertEqual(deleted, state == "Shutdown" || state == "unknown")
      XCTAssertFalse(model.notice.isEmpty)
      XCTAssertEqual(model.development, [item])
      XCTAssertNil(model.deadline)
    }
    let model = try model()
    let item = try XCTUnwrap(model.development.first)
    try device(id, state: 3)
    model.deleteSimulator(item)
    try await waitForMove(model)
    try device(id, last: Date())
    model.deleteSimulator(item)
    try await waitForMove(model)
    XCTAssertEqual(model.development, [item])
  }
}

extension DevelopmentCleanupTests {
  @MainActor func testCapacityClampedAndRestoredExactly() async throws {
    try artifact(build)
    let rule = try XCTUnwrap(Rule.load().first { $0.id == "xcode" })
    let model = try model([Sample(rule: rule, bytes: 1024, delta: 100, ticket: nil)])
    let item = try XCTUnwrap(model.development.first)
    model.trashDevelopment([item])
    try await waitForMove(model)
    XCTAssertEqual(model.total, 0)
    XCTAssertEqual(model.movedBytes, 1024)
    XCTAssertEqual(model.undoBytes, item.bytes)
    XCTAssertEqual(model.rows.first?.risk, .yellow)
    await model.undo()
    XCTAssertEqual(model.total, 1024)
    XCTAssertEqual(model.movedBytes, 0)
    XCTAssertEqual(model.rows.first?.delta, 100)
  }

  @MainActor func testOldButChangedBuildAndSymlinkedParentRejected() async throws {
    try artifact(build)
    let model = try model()
    let item = try XCTUnwrap(model.development.first)
    try fm.setAttributes([.modificationDate: old.addingTimeInterval(-120)], ofItemAtPath: build.path)
    model.trashDevelopment([item])
    try await waitForMove(model)
    XCTAssertNil(model.deadline)
    try age(build)
    let data = build.appendingPathComponent("data")
    try Data(repeating: 1, count: 128 * 1024).write(to: data)
    try age(data)
    model.trashDevelopment([item])
    try await waitForMove(model)
    XCTAssertNil(model.deadline)
    try artifact(build)
    let project = build.deletingLastPathComponent()
    let other = home.appendingPathComponent("elsewhere")
    try fm.moveItem(at: project, to: other)
    try fm.createSymbolicLink(at: project, withDestinationURL: other)
    model.trashDevelopment([item])
    try await waitForMove(model)
    XCTAssertNil(model.deadline)
    XCTAssertTrue(fm.fileExists(atPath: data.path))
  }

  @MainActor func testSimulatorLastUseChangedDuringList() async throws {
    let id = UUID().uuidString
    try device(id)
    var commands = [[String]]()
    let model = try model(control: .init { args in
      commands.append(args)
      try self.device(id, last: Date())
      let devices = [["udid":id,"state":"Shutdown","name":"Fixture"]]
      return try JSONSerialization.data(withJSONObject: ["devices":["runtime":devices]])
    })
    let item = try XCTUnwrap(model.development.first)
    model.deleteSimulator(item)
    try await waitForMove(model)
    XCTAssertEqual(commands, [["list","devices","--json"]])
    XCTAssertEqual(model.development, [item])
    XCTAssertNil(model.deadline)
  }
}

extension DevelopmentCleanupTests {
  #if DEBUG
  func testCacheRecheckedAfterIdle() throws {
    let rule = try XCTUnwrap(Rule.load().first { $0.id == "npx" })
    let nested = home.appendingPathComponent(".npm/_npx/0123456789abcdef/nested")
    try artifact(nested)
    let ticket = try Ticket.captureCache(rule, in: home)
    let file = nested.appendingPathComponent(".env")
    XCTAssertThrowsError(try ticket.trash(afterIdle: { try Data().write(to: file) }))
    XCTAssertTrue(fm.fileExists(atPath: file.path))
  }
  #endif

  func testHungSafetyCommandsFailClosed() throws {
    try fm.createDirectory(at: home, withIntermediateDirectories: true)
    let tool = home.appendingPathComponent("slow")
    for code in [0, 1] {
      try "#!/bin/sh\n/bin/sleep 2 &\n/bin/sleep 1\nexit \(code)\n".write(to: tool, atomically: true, encoding: .utf8)
      try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
      let start = Date()
      if code == 0 {
        XCTAssertThrowsError(try Discovery.git(home, [], tool: tool, limit: 0.1))
      } else {
        XCTAssertThrowsError(try Ticket.checkIdle(home, tool: tool, limit: 0.1))
      }
      XCTAssertLessThan(Date().timeIntervalSince(start), 0.9)
    }
  }

  func testInheritedOutputAndLsofWarnings() throws {
    try fm.createDirectory(at: home, withIntermediateDirectories: true)
    let tool = home.appendingPathComponent("fake")
    try "#!/bin/sh\n/bin/sleep 3 &\nprintf ok\n".write(to: tool, atomically: true, encoding: .utf8)
    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
    let start = Date()
    XCTAssertEqual(try Discovery.git(home, [], tool: tool, limit: 1).data, Data("ok".utf8))
    XCTAssertLessThan(Date().timeIntervalSince(start), 2)
    try "#!/bin/sh\necho warning >&2\nexit 1\n".write(to: tool, atomically: false, encoding: .utf8)
    XCTAssertThrowsError(try Ticket.checkIdle(home, tool: tool))
  }
}

extension DevelopmentCleanupTests {
  #if DEBUG
  func testCacheOpenedDuringInspectionStaysInPlace() throws {
    let rule = try XCTUnwrap(Rule.load().first { $0.id == "uv" })
    let root = home.deletingLastPathComponent().appendingPathComponent(home.lastPathComponent + "-パッケージ")
    defer { try? fm.removeItem(at: root) }
    let nested = rule.url(in: root).appendingPathComponent("日本語")
    try artifact(nested)
    let ticket = try Ticket.captureCache(rule, in: root)
    let file = nested.appendingPathComponent("data")
    var handle: FileHandle?
    defer { try? handle?.close() }
    XCTAssertThrowsError(try ticket.trash(afterIdle: { handle = try FileHandle(forReadingFrom: file) })) {
      XCTAssertEqual($0 as? SafetyError, .busy)
    }
    XCTAssertTrue(fm.fileExists(atPath: file.path))
  }
  #endif

  func testGitFailureCountsOncePerTree() throws {
    let tree = try worktree()
    for path in ["ios/Pods", "android/.gradle"] { try artifact(tree.appendingPathComponent(path)) }
    let metadata = tree.appendingPathComponent(".git")
    try age(tree)
    for permissions in [0, 0o600] {
      try fm.setAttributes([.posixPermissions: permissions], ofItemAtPath: metadata.path)
      if permissions != 0 { try "gitdir: missing\n".write(to: metadata, atomically: false, encoding: .utf8) }
      var skipped = [ScanSkip]()
      XCTAssertTrue(try Discovery.scan(home: home, skipped: &skipped).isEmpty)
      XCTAssertEqual(skipped.count, 1)
      XCTAssertTrue(skipped.first?.description.contains("old tree · " + tr("Gitの状態を確認できません", "Couldn’t check Git status")) == true)
    }
  }

  func testGitStatusAndRevalidationFailures() throws {
    let tree = try worktree()
    let item = try XCTUnwrap(Discovery.scan(home: home).first)
    let tool = home.appendingPathComponent("git-status")
    for code in [1, 128] {
      try "#!/bin/sh\nexit \(code)\n".write(to: tool, atomically: true, encoding: .utf8)
      try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
      if code == 1 {
        XCTAssertEqual(try Discovery.git(tree, ["check-ignore", "-q"], tool: tool).status, 1)
      } else {
        XCTAssertThrowsError(try Discovery.git(tree, ["check-ignore", "-q"], tool: tool))
      }
      XCTAssertThrowsError(try Discovery.git(tree, ["ls-files"], tool: tool))
    }
    try "gitdir: missing\n".write(to: tree.appendingPathComponent(".git"), atomically: false, encoding: .utf8)
    XCTAssertThrowsError(try Discovery.revalidate(item, home: home))
    XCTAssertThrowsError(try Discovery.recheck(item, cutoff: Date().addingTimeInterval(-Discovery.day)))
    XCTAssertTrue(fm.fileExists(atPath: item.url.path))
  }

  func testGitExcludedOutputsDoNotCountAsSkipped() throws {
    let tree = try worktree()
    try git(tree, "add", "-f", "build/data")
    let ignore = tree.appendingPathComponent(".gitignore")
    try "build/\n".write(to: ignore, atomically: false, encoding: .utf8)
    try age(ignore)
    var skipped = [ScanSkip]()
    XCTAssertTrue(try Discovery.scan(home: home, skipped: &skipped).isEmpty)
    XCTAssertTrue(skipped.isEmpty)

    // 登録済みの作業場所を複製しても、複製先は worktree list に載らない。
    let copy = tree.deletingLastPathComponent().appendingPathComponent("unregistered")
    try fm.copyItem(at: tree, to: copy)
    let copyIgnore = copy.appendingPathComponent(".gitignore")
    try ".dart_tool/\n".write(to: copyIgnore, atomically: false, encoding: .utf8)
    try age(copyIgnore)
    try age(copy)
    XCTAssertTrue(try Discovery.scan(home: home, skipped: &skipped).isEmpty)
    XCTAssertTrue(skipped.isEmpty)
  }
}

final class CommandTests: XCTestCase {
  private func shell(_ script: String) -> Process {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/bin/sh")
    task.arguments = ["-c", script]
    return task
  }

  func testLargeCombinedOutputThroughPipe() throws {
    let task = shell("test -p /dev/stdout || exit 42; /bin/dd if=/dev/zero bs=65536 count=16 2>/dev/null; printf end >&2")
    let result = try Command.run(task, limit: 5, output: .combined)
    XCTAssertEqual(result.status, 0)
    XCTAssertEqual(result.data, Data(repeating: 0, count: 1_048_576) + Data("end".utf8))
  }

  func testTimeoutDespiteContinuousOutput() {
    let task = shell("while :; do printf data; done")
    XCTAssertThrowsError(try Command.run(task, limit: 0.1)) {
      XCTAssertEqual($0 as? Command.Failure, .timeout)
    }
    task.waitUntilExit()
    XCTAssertEqual(task.terminationStatus, SIGKILL)
  }

  func testNoDescriptorLeakWithInheritedOutput() throws {
    func count() -> Int { (0..<256).filter { fcntl(Int32($0), F_GETFD) >= 0 }.count }
    _ = try Command.run(shell("true"), limit: 2)
    let before = count()
    let started = Date()
    let result = try Command.run(shell("/bin/sleep 4 & printf ok"), limit: 2)
    XCTAssertEqual(result.data, Data("ok".utf8))
    XCTAssertLessThan(Date().timeIntervalSince(started), 2)
    for _ in 0..<24 {
      XCTAssertEqual(try Command.run(shell("printf test"), limit: 2).data, Data("test".utf8))
      let missing = Process()
      missing.executableURL = URL(fileURLWithPath: "/dev/null/missing")
      XCTAssertThrowsError(try Command.run(missing, limit: 2))
    }
    XCTAssertLessThanOrEqual(count(), before + 2)
  }
}

extension DevelopmentCleanupTests {
  func testTrackedCaseVariantsExcludeBuildAndNestedPods() throws {
    let tree = try worktree()
    let ignore = tree.appendingPathComponent(".gitignore")
    try "build/\nios/Pods/\n".write(to: ignore, atomically: false, encoding: .utf8)
    try age(ignore)
    try artifact(tree.appendingPathComponent("ios/Pods"))
    try age(tree)
    let original = try Discovery.scan(home: home)
    XCTAssertEqual(original.count, 2)
    let hash = try Discovery.git(tree, ["rev-parse", "HEAD:.gitignore"]).data
    let blob = String(decoding: hash, as: UTF8.self).trimmingCharacters(in: .newlines)
    for path in ["Build/data", "iOS/Pods/data"] {
      try git(tree, "update-index", "--add", "--cacheinfo", "100644", blob, path)
    }
    let index = try Discovery.git(tree, ["ls-files", "-z"]).data
    XCTAssertTrue(String(decoding: index, as: UTF8.self).contains("Build/data"))
    XCTAssertTrue(try Discovery.scan(home: home).isEmpty)
    for item in original {
      XCTAssertThrowsError(try Discovery.recheck(item, cutoff: Date().addingTimeInterval(-Discovery.day)))
    }
  }

  func testIncompleteGitListingBlocksRevalidationAndCountsOnce() throws {
    let tree = try worktree()
    let item = try XCTUnwrap(Discovery.scan(home: home).first)
    let source = tree.appendingPathComponent("sources")
    try artifact(source)
    try age(tree)
    try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: source.path)
    defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: source.path) }
    var skipped = [ScanSkip]()
    XCTAssertTrue(try Discovery.scan(home: home, skipped: &skipped).isEmpty)
    XCTAssertEqual(skipped.count, 1)
    XCTAssertTrue(skipped.first?.description.contains("Git") == true)
    XCTAssertThrowsError(try Discovery.revalidate(item, home: home))
    XCTAssertThrowsError(try Discovery.recheck(item, cutoff: Date().addingTimeInterval(-Discovery.day)))
  }

  func testCombiningMarkAfterWorktreeRoot() throws {
    _ = try worktree(".claude/worktrees", group: "\u{0301}group")
    let items = try Discovery.scan(home: home)
    XCTAssertEqual(items.count, 2)
    XCTAssertTrue(items.allSatisfy { !$0.canTrash })
  }

  func testCombiningMarkWithCodexParent() throws {
    _ = try worktree(group: "\u{3099}group")
    let items = try Discovery.scan(home: home)
    XCTAssertEqual(items.count, 2)
    XCTAssertTrue(items.allSatisfy { $0.parentID == "codex" })
  }

  func testCapitalizedStandardFolderIsScanned() throws {
    _ = try worktree("Dev/Example/.claude/worktrees")
    let items = try Discovery.scan(home: home)
    XCTAssertEqual(items.count, 2)
    XCTAssertTrue(items.allSatisfy { $0.displayPath.hasPrefix("~/Dev/Example/") })
  }

  @MainActor func testGitVerificationFailureHasOwnMessage() async throws {
    let tree = try worktree()
    let model = try model()
    let item = try XCTUnwrap(model.developmentBuilds.first)
    try "gitdir: missing\n".write(to: tree.appendingPathComponent(".git"), atomically: false, encoding: .utf8)
    model.trashDevelopment([item])
    try await waitForMove(model)
    XCTAssertTrue(model.notice.contains(tr("確認できませんでした", "Couldn’t verify")))
    XCTAssertTrue(fm.fileExists(atPath: item.url.path))
  }

  func testTrackedPathsTreatSpecialCharactersLiterally() throws {
    let tree = try worktree()
    try git(tree, "add", "-f", "build/data")
    for path in ["b*ild", "b[ui]ild", "b?ild", ":(glob)build"] {
      XCTAssertFalse(try Discovery.kept(path, in: tree))
    }
    try artifact(tree.appendingPathComponent("b[ui]ild"))
    try git(tree, "add", "-f", "--", ":(literal)b[ui]ild/data")
    XCTAssertTrue(try Discovery.kept("B[ui]ild", in: tree))
  }

  func testUnreadableBuildHasTreeName() throws {
    let tree = try worktree()
    let build = tree.appendingPathComponent("build")
    try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: build.path)
    defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: build.path) }
    var skipped = [ScanSkip]()
    _ = try Discovery.scan(home: home, skipped: &skipped)
    XCTAssertEqual(skipped.count, 1)
    XCTAssertTrue(skipped.first?.description.contains("old tree · build") == true)
  }
}
