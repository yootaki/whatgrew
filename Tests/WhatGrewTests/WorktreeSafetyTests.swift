import XCTest
@testable import WhatGrew

extension DevelopmentCleanupTests {
  func testFileKeptByIgnoreExceptionBlocksBuild() throws {
    let tree = try worktree()
    let items = try Discovery.scan(home: home)
    XCTAssertEqual(items.count, 2)
    let ignore = tree.appendingPathComponent(".gitignore")
    try "build/*\n!build/keep.txt\n.dart_tool/\n".write(to: ignore, atomically: false, encoding: .utf8)
    try age(ignore)
    XCTAssertEqual(try Discovery.scan(home: home).count, 2)
    let keep = tree.appendingPathComponent("build/keep.txt")
    try "keep".write(to: keep, atomically: false, encoding: .utf8)
    for url in [keep, keep.deletingLastPathComponent(), tree] { try age(url) }
    XCTAssertEqual(try Discovery.scan(home: home).map(\.url.lastPathComponent), [".dart_tool"])
    let build = try XCTUnwrap(items.first { $0.url.lastPathComponent == "build" })
    XCTAssertThrowsError(try Discovery.revalidate(build, home: home))
  }

  func testRecentSubmoduleSourceBlocksBuild() throws {
    let library = home.appendingPathComponent("library")
    try fm.createDirectory(at: library, withIntermediateDirectories: true)
    try git(library, "init", "-q")
    try "one".write(to: library.appendingPathComponent("a.swift"), atomically: false, encoding: .utf8)
    try git(library, "add", ".")
    try git(library, "commit", "-qm", "fixture")
    let tree = try worktree()
    try git(tree, "-c", "protocol.file.allow=always", "submodule", "add", "-q", library.path, "library")
    let module = tree.appendingPathComponent("library"), source = module.appendingPathComponent("a.swift")
    for url in [source, module, tree.appendingPathComponent(".gitmodules"), tree] { try age(url) }
    let items = try Discovery.scan(home: home)
    XCTAssertEqual(items.count, 2)
    try "two".write(to: source, atomically: false, encoding: .utf8)
    XCTAssertTrue(try Discovery.scan(home: home).isEmpty)
    for item in items { XCTAssertThrowsError(try Discovery.revalidate(item, home: home)) }

    // 中身を取得していないサブモジュールは、更新がないものとして扱う。
    try git(tree, "submodule", "deinit", "-q", "-f", "library")
    for url in [module, tree] { try age(url) }
    XCTAssertEqual(try Discovery.scan(home: home).count, 2)
    // 残ったファイルはGitの一覧に出ず、更新を確かめられない。
    try "three".write(to: source, atomically: false, encoding: .utf8)
    for url in [source, module, tree] { try age(url) }
    XCTAssertTrue(try Discovery.scan(home: home).isEmpty)
    for item in items { XCTAssertThrowsError(try Discovery.revalidate(item, home: home)) }
  }

  func testComposedAndDecomposedWorktreeNames() throws {
    for name in ["プロジェクト", "Café"] {
      for group in [name.precomposedStringWithCanonicalMapping, name.decomposedStringWithCanonicalMapping] {
        _ = try worktree(group: group)
        XCTAssertEqual(try Discovery.scan(home: home).count, 2, group)
        try fm.removeItem(at: home)
      }
    }
  }

  func testFailedUsageCheckCountsAsSkippedButBusyDoesNot() {
    let url = home.appendingPathComponent("Build")
    var skipped = [ScanSkip]()
    Discovery.record(SafetyError.busy, at: url, skipped: &skipped)
    XCTAssertTrue(skipped.isEmpty)
    Discovery.record(Command.Failure.timeout, at: url, name: "App · Build", skipped: &skipped)
    XCTAssertEqual(skipped.map(\.description), ["App · Build · " + tr("使用状況を確認できません", "Couldn’t check whether it’s in use")])
  }

  func testLinkedStandardFolderExplainsLink() throws {
    let target = home.appendingPathComponent("elsewhere"), link = home.appendingPathComponent("dev")
    try fm.createDirectory(at: target, withIntermediateDirectories: true)
    try fm.createSymbolicLink(at: link, withDestinationURL: target)
    let name = "whatgrew-test-" + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    var folders = ProjectFolders(home: home, defaults: defaults)
    XCTAssertThrowsError(try folders.add(link)) {
      XCTAssertEqual($0 as? ProjectFolders.Rejection, .link)
    }
  }
}
