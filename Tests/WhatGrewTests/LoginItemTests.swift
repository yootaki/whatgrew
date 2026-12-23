import ServiceManagement
import XCTest
@testable import WhatGrew

@MainActor final class LoginItemTests: XCTestCase {
  func testUsesSystemStatusAndNeverRegistersOnRead() {
    var status = SMAppService.Status.notRegistered
    var actions = [String]()
    let login = LoginItem(status: { status }, register: {
      actions.append("on")
      status = .requiresApproval
    }, unregister: {
      actions.append("off")
      status = .notRegistered
    }, openSettings: { actions.append("settings") })
    XCTAssertFalse(login.enabled)
    XCTAssertNil(login.notice)
    XCTAssertTrue(actions.isEmpty)
    login.setEnabled(true)
    XCTAssertFalse(login.enabled)
    XCTAssertNotNil(login.notice)
    login.setEnabled(true)
    XCTAssertEqual(actions, ["on", "settings"])
    status = .enabled
    login.refresh()
    XCTAssertTrue(login.enabled)
    XCTAssertNil(login.notice)
    login.setEnabled(false)
    XCTAssertFalse(login.enabled)
    XCTAssertEqual(actions, ["on", "settings", "off"])
  }

  // macOSは、一度も登録していないアプリに `.notRegistered` ではなく `.notFound` を返す。
  func testNeverRegisteredAppStartsOffAndCanBeTurnedOn() {
    var status = SMAppService.Status.notFound
    var actions = [String]()
    var fails = true
    let login = LoginItem(status: { status }, register: {
      actions.append("on")
      if fails { throw SafetyError.unsafe }
      status = .enabled
    }, unregister: { actions.append("off") }, openSettings: { actions.append("settings") })
    XCTAssertFalse(login.enabled)
    XCTAssertNil(login.notice)
    XCTAssertNil(login.menuHint)
    login.setEnabled(false)
    XCTAssertTrue(actions.isEmpty)
    login.setEnabled(true)
    XCTAssertNotNil(login.notice)
    XCTAssertNotNil(login.menuHint)
    fails = false
    login.setEnabled(true)
    XCTAssertEqual(actions, ["on", "on"])
    XCTAssertTrue(login.enabled)
    XCTAssertNil(login.notice)
  }

  func testFailedToggleKeepsOSValueAndOffersSettings() {
    var status = SMAppService.Status.notRegistered
    var opened = false
    let login = LoginItem(status: { status }, register: { throw SafetyError.unsafe },
      unregister: { throw SafetyError.unsafe }, openSettings: { opened = true })
    login.setEnabled(true)
    XCTAssertFalse(login.enabled)
    XCTAssertNotNil(login.notice)
    login.openSettings()
    XCTAssertTrue(opened)
    status = .enabled
    login.refresh()
    XCTAssertNil(login.notice)
    login.setEnabled(false)
    XCTAssertTrue(login.enabled)
    XCTAssertNotNil(login.notice)
  }
}
