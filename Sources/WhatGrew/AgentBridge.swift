import AppKit
import CoreFoundation

// 同一ログインセッション内の短い要求だけを処理する。ディスクの走査や移動は行わない。
enum AgentBridge {
  private static let key = "agentService"
  private static let domain = AppIdentity.bundleID
  private static var defaults: UserDefaults? {
    Bundle.main.bundleIdentifier == domain ? .standard : UserDefaults(suiteName: domain)
  }

  @MainActor static func start() -> CFMessagePort? {
    let name = domain + "." + UUID().uuidString
    let port = CFMessagePortCreateLocal(nil, name as CFString, { _, _, data, _ in
      MainActor.assumeIsolated {
        let result: AgentReply
        if let data, CFDataGetLength(data) <= 1024,
          let args = try? JSONDecoder().decode([String].self, from: data as Data),
          let request = AgentRequest(args), let app = NSApp.delegate as? WhatGrewApp {
          result = app.handle(request)
        } else {
          result = AgentReply(status: .invalid)
        }
        return Unmanaged.passRetained(result.data as CFData)
      }
    }, nil, nil)
    guard let port else { return nil }
    CFMessagePortSetDispatchQueue(port, .main)
    defaults?.set(name, forKey: key)
    return port
  }

  static func send(_ arguments: [String]) -> AgentReply {
    guard AgentRequest(arguments) != nil,
      let body = try? JSONEncoder().encode(arguments) else { return AgentReply(status: .invalid) }
    guard let name = defaults?.string(forKey: key), name.hasPrefix(domain + "."),
      let port = CFMessagePortCreateRemote(nil, name as CFString)
    else { return AgentReply(status: .unavailable) }

    var result: Unmanaged<CFData>?
    let code = CFMessagePortSendRequest(
      port, 1, body as CFData, 2, 3, CFRunLoopMode.defaultMode.rawValue, &result)
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    guard code == kCFMessagePortSuccess, let data = result?.takeRetainedValue(),
      CFDataGetLength(data) <= 16_384,
      let reply = try? decoder.decode(AgentReply.self, from: data as Data)
    else { return AgentReply(status: .unavailable) }
    return reply
  }
}
