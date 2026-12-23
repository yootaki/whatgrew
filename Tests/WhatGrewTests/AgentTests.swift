import XCTest
@testable import WhatGrew

final class AgentTests: XCTestCase {
  private let now = Date(timeIntervalSince1970: 1_800_000_000)

  @MainActor private func fixture(_ file: Practice, date: Date? = nil) throws -> Model {
    let model = Model()
    let rules = try Rule.load()
    let samples = try ["uv", "pip", "npm", "xcode", "codex", "ssh"].map { id in
      Sample(rule: try XCTUnwrap(rules.first { $0.id == id }),
        bytes: id == "pip" ? 0 : 4_194_304, delta: id == "uv" ? 8_192 : nil,
        ticket: id == "xcode" ? nil : file.ticket)
    }
    model.display(Snapshot(date: date ?? now, rows: samples, skipped: 0, totalDelta: 8_192))
    model.rows.append(Row(dummy: file))
    return model
  }

  func testUnknownCLIArgumentsDoNotLaunchAnotherApp() {
    XCTAssertTrue(AgentRequest.isCommand(["-h"]))
    XCTAssertTrue(AgentRequest.isCommand(["help"]))
    XCTAssertFalse(AgentRequest.isCommand([]))
    XCTAssertFalse(AgentRequest.isCommand(["-psn_0_1234"]))
  }

  func testOnlyTwoAgentRequests() {
    let id = UUID()
    XCTAssertEqual(AgentRequest(["--daily-plan"]), .plan)
    XCTAssertEqual(AgentRequest(["--review", id.uuidString, "uv", "npm"]), .review(id, ["uv", "npm"]))
    for bad in [["--delete"], ["--daily-plan", "--full"], ["--review", id.uuidString],
                ["--review", id.uuidString, "uv", "uv"], ["--review", id.uuidString, "../uv"],
                ["--review", "not-an-id", "uv"], ["--review", id.uuidString, "--trash"]] {
      XCTAssertNil(AgentRequest(bad))
    }
  }

  @MainActor func testPlanContainsOnlyEligibleMetadata() throws {
    let file = try Practice.create()
    defer { try? file.finish() }
    let model = try fixture(file)
    let plan = try XCTUnwrap(model.dailyPlan(now: now).plan)
    XCTAssertEqual(plan.items.map(\.id), ["uv", "npm"])
    XCTAssertEqual(plan.items.first?.delta7dBytes, 8_192)
    let json = try XCTUnwrap(String(data: AgentReply(status: .ready, plan: plan).data, encoding: .utf8))
    for token in ["/Users/", "path", "command", "codex", "ssh", "practice", "xcode", "pip", "uv cache clean"] {
      XCTAssertFalse(json.contains(token), token)
    }
    XCTAssertTrue(json.contains("delta_7d_bytes"))
    XCTAssertTrue(json.contains(tr("次のインストール", "The next install")))
    XCTAssertTrue(plan.prompt.contains(tr("提案だけ", "Only advise me")))
    XCTAssertTrue(plan.prompt.contains(plan.id.uuidString))
    XCTAssertFalse(plan.prompt.contains(file.url.path))
    XCTAssertFalse(plan.prompt.contains("uv cache clean"))
    XCTAssertEqual(model.dailyPlan(now: now).plan?.id, plan.id)
    XCTAssertFalse(model.busy)
    XCTAssertNil(model.agentReview)
    XCTAssertTrue(FileManager.default.fileExists(atPath: file.url.path))
  }

  @MainActor func testWebReplyOnlyPreviewsOneValidSelection() throws {
    let file = try Practice.create()
    defer { try? file.finish() }
    let model = try fixture(file)
    let plan = try XCTUnwrap(model.dailyPlan(now: now).plan)
    let marker = "WHATGREW1 \(plan.id.uuidString)"
    XCTAssertTrue(plan.prompt.contains(marker))
    XCTAssertFalse(plan.prompt.contains("~"))
    XCTAssertFalse(plan.prompt.contains("--review"))
    for bad in [plan.prompt, "説明のみ", marker, marker + " uv uv", marker + " ssh",
                marker + " uv codex", marker + " ../uv", marker + " uv;exit",
                marker + " uv\n" + marker + " npm", marker + " uv\n" + String(repeating: "a", count: 16_384)] {
      XCTAssertEqual(model.importReply(bad, now: now), .invalid)
      XCTAssertNil(model.agentReview)
    }
    XCTAssertEqual(model.importReply("WHATGREW1 \(UUID()) uv", now: now), .expired)
    let answer = "uvのみを提案します。\r\n\(marker) uv\r\n"
    XCTAssertEqual(model.importReply(answer, now: now), .reviewing)
    XCTAssertEqual(model.agentReview?.rows.map(\.id), ["uv"])
    XCTAssertFalse(model.busy)
    XCTAssertTrue(FileManager.default.fileExists(atPath: file.url.path))
    XCTAssertEqual(model.importReply(answer, now: now), .busy)
    model.cancelReview()
    XCTAssertEqual(model.importReply(answer, now: now), .expired)
    XCTAssertNil(model.agentReview)
  }

  @MainActor func testPromptAndParserUseTheSameAppMarker() throws {
    let file = try Practice.create()
    defer { try? file.finish() }
    let model = try fixture(file)
    let plan = try XCTUnwrap(model.dailyPlan(now: now).plan)
    let format = try XCTUnwrap(plan.prompt.split(separator: "\n").first { $0.hasSuffix(tr("<選んだID>", "<selected IDs>")) })
    XCTAssertTrue(format.hasPrefix("WHATGREW1 "))
    XCTAssertEqual(model.importReply("OMOI1 \(plan.id) uv", now: now), .invalid)
    let answer = format.replacingOccurrences(of: tr("<選んだID>", "<selected IDs>"), with: "uv")
    XCTAssertEqual(model.importReply("OTHER1 \(plan.id) uv", now: now), .invalid)
    XCTAssertEqual(model.importReply(answer, now: now), .reviewing)
    XCTAssertEqual(model.agentReview?.rows.map(\.id), ["uv"])
    XCTAssertFalse(model.busy)
  }

  func testChatDestinationsCarryNoPlanOrParameters() {
    XCTAssertEqual(ChatProvider.allCases.map { $0.url.absoluteString },
                   ["https://claude.ai/", "https://chatgpt.com/", "https://grok.com/"])
  }

  @MainActor func testRenewalAndMarkdownSelection() throws {
    let file = try Practice.create()
    defer { try? file.finish() }
    let model = try fixture(file)
    let original = try XCTUnwrap(model.dailyPlan(now: now).plan)
    XCTAssertEqual(model.dailyPlan(now: now.addingTimeInterval(300)).plan?.id, original.id)
    let later = now.addingTimeInterval(590)
    let current = try XCTUnwrap(model.dailyPlan(now: later).plan)
    XCTAssertNotEqual(original.id, current.id)
    XCTAssertEqual(current.expiresAt, later.addingTimeInterval(600))
    XCTAssertEqual(model.presentReview(original.id, ids: ["uv"], now: later), .expired)
    let marker = "WHATGREW1 \(current.id.uuidString) uv"
    XCTAssertEqual(model.importReply(marker + "\n- `" + marker + "`", now: later), .invalid)
    XCTAssertEqual(model.importReply("> **" + marker + " ssh**", now: later), .invalid)
    XCTAssertEqual(model.importReply("- `" + marker + "`", now: later), .reviewing)
    XCTAssertEqual(model.agentReview?.rows.map(\.id), ["uv"])
  }

  @MainActor func testThreeItemReviewRejectsDoubleClick() throws {
    let file = try Practice.create()
    defer { try? file.finish() }
    let model = try fixture(file)
    let pip = try XCTUnwrap(try Rule.load().first { $0.id == "pip" })
    model.rows.removeAll { $0.id == "pip" }
    model.rows.append(Row(Sample(rule: pip, bytes: 100, delta: nil, ticket: file.ticket)))
    let plan = try XCTUnwrap(model.dailyPlan(now: now).plan)
    XCTAssertEqual(model.importReply("WHATGREW1 \(plan.id) uv npm pip", now: now), .reviewing)
    let review = try XCTUnwrap(model.agentReview)
    XCTAssertEqual(review.rows.count, 3)
    model.approveReview(review, now: now.addingTimeInterval(0.1))
    XCTAssertFalse(model.busy)
    XCTAssertTrue(FileManager.default.fileExists(atPath: file.url.path))
    XCTAssertTrue(model.canApprove(review, now: review.approvableAt))
  }

  @MainActor func testExpiredOrChangedPlansCannotBecomeActions() throws {
    let file = try Practice.create()
    defer { try? file.finish() }
    let model = try fixture(file)
    let plan = try XCTUnwrap(model.dailyPlan(now: now).plan)
    for invalid in [["uv","codex"], ["ssh"], ["xcode"], ["pip"], ["uv","uv"], [], ["practice"]] {
      XCTAssertEqual(model.presentReview(plan.id, ids: invalid, now: now), .invalid)
      XCTAssertNil(model.agentReview)
    }
    XCTAssertEqual(model.presentReview(UUID(), ids: ["uv"], now: now), .expired)
    XCTAssertEqual(model.presentReview(plan.id, ids: ["uv"], now: now), .reviewing)
    let review = try XCTUnwrap(model.agentReview)
    XCTAssertEqual(model.presentReview(plan.id, ids: ["npm"], now: now), .busy)
    model.approveReview(review, now: now.addingTimeInterval(600))
    XCTAssertFalse(model.busy)
    model.cancelReview()
    let fresh = try XCTUnwrap(model.dailyPlan(now: now).plan)
    XCTAssertNotEqual(fresh.id, plan.id)
    XCTAssertEqual(model.presentReview(fresh.id, ids: ["uv"], now: now), .reviewing)
    let changed = try XCTUnwrap(model.agentReview)
    model.rows.removeAll { $0.id == "uv" }
    model.approveReview(changed, now: changed.approvableAt)
    XCTAssertFalse(model.busy)
    XCTAssertTrue(FileManager.default.fileExists(atPath: file.url.path))
  }

  @MainActor func testChangeAfterPreviewBlocksApproval() throws {
    let file = try Practice.create()
    defer { try? file.finish() }
    let model = try fixture(file)
    let plan = try XCTUnwrap(model.dailyPlan(now: now).plan)
    XCTAssertEqual(model.presentReview(plan.id, ids: ["uv"], now: now), .reviewing)
    let review = try XCTUnwrap(model.agentReview)
    try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1234)],
                                          ofItemAtPath: file.url.path)
    model.approveReview(review, now: review.approvableAt)
    XCTAssertFalse(model.busy)
    XCTAssertTrue(FileManager.default.fileExists(atPath: file.url.path))
  }

  @MainActor func testStaleTutorialAndBusy() throws {
    let file = try Practice.create()
    defer { try? file.finish() }
    let model = try fixture(file)
    XCTAssertEqual(model.dailyPlan(now: now.addingTimeInterval(86_400)).status, .stale)
    XCTAssertEqual(model.dailyPlan(now: now.addingTimeInterval(-1)).status, .stale)
    model.busy = true
    XCTAssertEqual(model.dailyPlan(now: now).status, .busy)
    model.busy = false
    model.deadline = Date.distantFuture
    XCTAssertEqual(model.dailyPlan(now: now).status, .busy)
    model.deadline = nil
    for step in [1,2] {
      model.step = step
      model.real = true
      XCTAssertEqual(model.dailyPlan(now: now).status, .tutorial)
    }
    model.step = 0
    model.rows = []
    XCTAssertEqual(model.dailyPlan(now: now).status, .empty)
  }

  @MainActor func testReviewNeedsExplicitApprovalIsSingleUseAndSharesUndo() async throws {
    let a = try Practice.create(), b = try Practice.create()
    defer { try? a.finish(); try? b.finish() }
    let model = try fixture(a)
    let other = try fixture(b)
    model.rows = [try XCTUnwrap(model.rows.first { $0.id == "uv" }),
                  try XCTUnwrap(other.rows.first { $0.id == "npm" })]
    let plan = try XCTUnwrap(model.dailyPlan(now: now).plan)
    XCTAssertEqual(model.presentReview(plan.id, ids: ["npm"], now: now), .reviewing)
    let review = try XCTUnwrap(model.agentReview)
    XCTAssertEqual(review.rows.map(\.id), ["npm"])
    XCTAssertTrue(FileManager.default.fileExists(atPath: b.url.path))
    XCTAssertFalse(model.busy)
    model.approveReview(review, now: review.approvableAt)
    for _ in 0..<200 where model.busy { try await Task.sleep(for: .milliseconds(10)) }
    XCTAssertTrue(FileManager.default.fileExists(atPath: a.url.path))
    XCTAssertFalse(FileManager.default.fileExists(atPath: b.url.path))
    XCTAssertNotNil(model.deadline)
    await model.undo()
    XCTAssertTrue(FileManager.default.fileExists(atPath: b.url.path))
    model.approveReview(review, now: review.approvableAt)
    XCTAssertFalse(model.busy)
    XCTAssertEqual(model.presentReview(plan.id, ids: ["npm"], now: now), .expired)
  }
}
