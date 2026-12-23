import Foundation
@testable import WhatGrew

extension Practice {
  // テストの後始末では、本物のゴミ箱に移さず一時フォルダの中で消す。
  func discard() {
    try? FileManager.default.removeItem(at: url)
  }
}
