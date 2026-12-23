import XCTest
@testable import WhatGrew

final class DiscoveryTests: XCTestCase {
  func testWorktree() throws {
    let fm = FileManager.default
    let home = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent(".build").appendingPathComponent(UUID().uuidString)
    let repo = home.appendingPathComponent("main")
    let tree = home.appendingPathComponent("worktrees/old tree")
    try fm.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: home) }
    func git(_ dir: URL, _ args: String...) throws {
      let p = Process()
      p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
      p.arguments = ["-C",dir.path,"-c","user.name=Test","-c","user.email=test@example.invalid","-c","commit.gpgsign=false","-c","core.hooksPath=/dev/null"] + args
      try p.run()
      p.waitUntilExit()
      XCTAssertEqual(p.terminationStatus, 0)
    }
    try git(repo,"init","-q")
    try "build/\n.dart_tool/\nios/Pods/\nandroid/.gradle/\n".write(to: repo.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)
    try git(repo,"add",".gitignore")
    try git(repo,"commit","-qm","fixture")
    try git(repo,"worktree","add","--detach","-q",tree.path)
    for path in ["build",".dart_tool","ios/Pods","android/.gradle","src"] {
      let dir = tree.appendingPathComponent(path)
      try fm.createDirectory(at: dir, withIntermediateDirectories: true)
      try Data(repeating: 7,count: 8192).write(to: dir.appendingPathComponent("data"))
    }
    try git(tree,"add","-f","build/data")
    XCTAssertTrue(try Discovery.scan(home: home).isEmpty)
    let future = Date().addingTimeInterval(90000)
    let items = try Discovery.scan(home: home, now: future)
    XCTAssertEqual(Set(items.map { $0.url.lastPathComponent }), [".dart_tool","Pods",".gradle"])
    XCTAssertTrue(items.allSatisfy { $0.bytes > 0 })
    try fm.setAttributes([.modificationDate: future], ofItemAtPath: tree.appendingPathComponent("ios/Pods/data").path)
    XCTAssertEqual(try Discovery.scan(home: home, now: future).count, 2)
    try fm.setAttributes([.modificationDate: future], ofItemAtPath: tree.appendingPathComponent("src/data").path)
    XCTAssertTrue(try Discovery.scan(home: home, now: future).isEmpty)
  }

  func testExtraProjectFolders() throws {
    let fm = FileManager.default
    let base = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent(".build").appendingPathComponent(UUID().uuidString)
    let home = base.appendingPathComponent("home")
    let key = "projectFolders", previous = UserDefaults.standard.object(forKey: key)
    defer {
      UserDefaults.standard.set(previous, forKey: key)
      try? fm.removeItem(at: base)
    }
    func git(_ dir: URL, _ args: String...) throws {
      let p = Process()
      p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
      p.arguments = ["-C",dir.path,"-c","user.name=Test","-c","user.email=test@example.invalid","-c","commit.gpgsign=false","-c","core.hooksPath=/dev/null"] + args
      try p.run()
      p.waitUntilExit()
      XCTAssertEqual(p.terminationStatus, 0)
    }
    for repo in [home.appendingPathComponent("work/app"), home.appendingPathComponent(".hidden/app"),
                 base.appendingPathComponent("outside/app")] {
      try fm.createDirectory(at: repo, withIntermediateDirectories: true)
      try git(repo,"init","-q")
      try "build/\n".write(to: repo.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)
      try git(repo,"add",".gitignore")
      try git(repo,"commit","-qm","fixture")
      let tree = repo.appendingPathComponent(".claude/worktrees/old")
      try git(repo,"worktree","add","--detach","-q",tree.path)
      try fm.createDirectory(at: tree.appendingPathComponent("build"), withIntermediateDirectories: true)
      try Data(repeating: 7,count: 8192).write(to: tree.appendingPathComponent("build/data"))
    }
    let future = Date().addingTimeInterval(90000)
    UserDefaults.standard.removeObject(forKey: key)
    XCTAssertTrue(try Discovery.scan(home: home, now: future).isEmpty)
    try fm.createSymbolicLink(at: home.appendingPathComponent("linked"), withDestinationURL: base.appendingPathComponent("outside"))
    UserDefaults.standard.set(["../outside","..","","development",".hidden","linked"], forKey: key)
    XCTAssertTrue(try Discovery.scan(home: home, now: future).isEmpty)
    UserDefaults.standard.set(["work"], forKey: key)
    XCTAssertEqual(try Discovery.scan(home: home, now: future).map(\.name), ["old · build"])
  }

  func testSimulatorAndDerivedData() throws {
    let fm = FileManager.default
    let home = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent(".build").appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: home) }
    let dev = home.appendingPathComponent("Library/Developer")
    let build = dev.appendingPathComponent("Xcode/DerivedData/App-abcdefghijklmnopqrstuvwxyzab/Build")
    try fm.createDirectory(at: build, withIntermediateDirectories: true)
    try Data(repeating: 8,count: 8192).write(to: build.appendingPathComponent("artifact"))
    for state in [1,3] {
      let id = UUID().uuidString
      let dir = dev.appendingPathComponent("CoreSimulator/Devices/" + id)
      try fm.createDirectory(at: dir, withIntermediateDirectories: true)
      let props: [String:Any] = ["UDID":id,"name":"Fixture","state":state,"lastUsedAt":Date(),"isDeleted":false,"isEphemeral":false]
      try PropertyListSerialization.data(fromPropertyList: props, format: .xml, options: 0).write(to: dir.appendingPathComponent("device.plist"))
    }
    XCTAssertTrue(try Discovery.scan(home: home).isEmpty)
    let items = try Discovery.scan(home: home, now: Date().addingTimeInterval(90000))
    XCTAssertEqual(items.count,2)
    XCTAssertTrue(items.contains { $0.url == build || $0.url.path == build.path })
  }
}
