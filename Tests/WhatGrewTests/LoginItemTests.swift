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
    status = .notFound
    XCTAssertNotNil(login.notice)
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
