// Settings › Automation Server: a private 127.0.0.1 Streamable HTTP MCP endpoint
// (`http://127.0.0.1:<port>/mcp`) guarded by a bearer token stored in macOS Keychain.
//
// Works offline against the live Mac timeline via `LocalTimelineBridge` (the local timeline, workspace,
// vision/frames, face-tracking, and background job-status tools, with instant ⌘Z undo).
import Foundation
import Network
import Security

@MainActor @Observable
final class LocalConnection {
  static let shared = LocalConnection()
  static let defaultPort: UInt16 = 47321
  static let portRange: ClosedRange<UInt16> = 1024...65535
  static let enabledKey = "localConnection"
  nonisolated static let keychainService = "com.vidagent.automation"

  private static let maxHeaderBytes = 64 * 1024
  private static let maxBodyBytes = 16 * 1024 * 1024
  private static let supportedProtocolVersions: Set<String> = ["2025-03-26", "2024-11-05"]

  private(set) var running = false
  private(set) var problem: String?
  /// Whether the server is turned on for this Mac.
  private(set) var enabled: Bool = false
  /// Configurable loopback port (1024...65535, default 47321).
  private(set) var port: UInt16 = defaultPort
  /// The bearer secret sent as "Authorization: Bearer <key>"; stored in macOS Keychain.
  private(set) var key: String = ""
  /// Whether the active bearer token is confirmed persisted in macOS Keychain (false only if Keychain unavailable).
  private(set) var keyInKeychain: Bool = false
  @ObservationIgnored private var listener: NWListener?
  @ObservationIgnored private var boundPort: UInt16 = defaultPort
  @ObservationIgnored private var activeConnections: [ObjectIdentifier: NWConnection] = [:]
  @ObservationIgnored private var activeTasks: [ObjectIdentifier: Task<Void, Never>] = [:]
  @ObservationIgnored private var sessionGeneration: UInt64 = 0
  @ObservationIgnored private var libraryBridge: LocalTimelineBridge?

  var url: String { "http://127.0.0.1:\(port)/mcp" }

  /// The bearer key while the server is on (empty otherwise).
  var activeKey: String {
    guard enabled else { return "" }
    return key
  }

  /// The bearer key at click time, while the server is on.
  func validatedKeyForCopy() -> String? {
    guard enabled, !key.isEmpty else { return nil }
    return key
  }

  /// Resolves and validates a generic Streamable HTTP MCP client config JSON snippet at click time.
  func validatedConfigForCopy() -> String? {
    guard let k = validatedKeyForCopy() else { return nil }
    return """
    {
      "url": "\(url)",
      "headers": {
        "Authorization": "Bearer \(k)"
      }
    }
    """
  }

  /// Ready-to-run Claude Code CLI command connecting directly to this Mac's local Streamable HTTP Automation Server.
  func validatedClaudeCodeCommand() -> String? {
    guard let k = validatedKeyForCopy() else { return nil }
    return "claude mcp add --transport http --scope user vidagent \(url) --header \"Authorization: Bearer \(k)\""
  }

  /// Ready-to-run Codex CLI command connecting directly to this Mac's local Streamable HTTP Automation Server.
  /// Never embeds the bearer token inline so shell history stays clean (user sets `VIDAGENT_TOKEN` in their profile).
  func validatedCodexCommand() -> String? {
    guard validatedKeyForCopy() != nil else { return nil }
    return "codex mcp add vidagent --url \(url) --bearer-token-env-var VIDAGENT_TOKEN"
  }

  // MARK: - Storage & macOS Keychain

  private static let portKey = "localConnectionPort"
  nonisolated private static let keychainAccount = "bearer"

  private enum KeychainReadResult {
    case found(String)
    case notFound
    case error(OSStatus)
  }

  nonisolated private static func readKeychainBearer() -> KeychainReadResult {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: keychainService,
      kSecAttrAccount as String: keychainAccount,
      kSecAttrSynchronizable as String: kCFBooleanFalse!,
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne
    ]
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecItemNotFound { return .notFound }
    guard status == errSecSuccess else { return .error(status) }
    guard let data = item as? Data,
          let value = String(data: data, encoding: .utf8),
          !value.isEmpty else { return .notFound }
    return .found(value)
  }

  @discardableResult
  nonisolated private static func writeKeychainBearer(_ token: String) -> Bool {
    guard let data = token.data(using: .utf8) else { return false }
    let baseQuery: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: keychainService,
      kSecAttrAccount as String: keychainAccount,
      kSecAttrSynchronizable as String: kCFBooleanFalse!
    ]
    let updateAttrs: [String: Any] = [
      kSecValueData as String: data,
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    ]
    let updateStatus = SecItemUpdate(baseQuery as CFDictionary, updateAttrs as CFDictionary)
    if updateStatus == errSecSuccess { return true }
    guard updateStatus == errSecItemNotFound else { return false }
    var addQuery = baseQuery
    addQuery[kSecValueData as String] = data
    addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
    if addStatus == errSecSuccess { return true }
    if addStatus == errSecDuplicateItem {
      return SecItemUpdate(baseQuery as CFDictionary, updateAttrs as CFDictionary) == errSecSuccess
    }
    return false
  }

  private init() {
    load()
  }

  private static func newKey() -> String {
    var b = [UInt8](repeating: 0, count: 32)
    _ = SecRandomCopyBytes(kSecRandomDefault, b.count, &b)
    return "vaml_" + Data(b).base64EncodedString()
      .replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "=", with: "")
  }

  private func load() {
    let defaults = UserDefaults.standard
    enabled = defaults.bool(forKey: Self.enabledKey)
    let savedPort = defaults.integer(forKey: Self.portKey)
    if savedPort >= Int(Self.portRange.lowerBound), savedPort <= Int(Self.portRange.upperBound) {
      port = UInt16(savedPort)
    } else {
      port = Self.defaultPort
    }

    switch Self.readKeychainBearer() {
    case .found(let existing):
      key = existing
      keyInKeychain = true
      problem = nil
    case .notFound:
      let fresh = Self.newKey()
      key = fresh
      keyInKeychain = Self.writeKeychainBearer(fresh)
      problem = keyInKeychain ? nil : "Could not save the bearer token to macOS Keychain (the token will change on next launch)."
    case .error(let status):
      // Never overwrite or replace an existing Keychain credential when macOS Keychain is transiently locked/unavailable.
      key = ""
      keyInKeychain = false
      problem = "macOS Keychain is temporarily unavailable (code \(status)). Unlock Keychain and re-enable the server."
    }
  }

  /// Immediately invalidates in-flight Automation Server connections and library bridge when consent is reset or suspended.
  func suspendForConsent() {
    sessionGeneration &+= 1
    libraryBridge?.stop()
    libraryBridge = nil
    cancelActiveConnections()
  }

  /// Turns it on at launch if it was left on.
  func startIfEnabled() {
    if enabled { start() } else { stop() }
  }

  func setEnabled(_ on: Bool) {
    enabled = on
    UserDefaults.standard.set(on, forKey: Self.enabledKey)
    if on {
      start()
    } else {
      stop()
    }
  }

  /// Updates the loopback port (validated 1024...65535) and restarts the listener if active.
  @discardableResult
  func setPort(_ newPort: UInt16) -> Bool {
    guard Self.portRange.contains(newPort) else { return false }
    guard newPort != port else { return true }
    port = newPort
    UserDefaults.standard.set(Int(newPort), forKey: Self.portKey)
    if enabled {
      stop()
      start()
    }
    return true
  }

  /// A new Keychain bearer key: whatever had the old one stops working immediately.
  func rotateKey() {
    let fresh = Self.newKey()
    guard Self.writeKeychainBearer(fresh) else {
      problem = "Could not save a new bearer token to macOS Keychain."
      return
    }
    key = fresh
    keyInKeychain = true
    problem = nil
    sessionGeneration &+= 1
    cancelActiveConnections()
  }

  func start() {
    // Retry reading from Keychain if an earlier launch hit a transient Keychain lock.
    if key.isEmpty {
      load()
    }
    guard !key.isEmpty else {
      stop()
      return
    }
    if listener != nil, boundPort == port { return }
    stop()
    boundPort = port
    sessionGeneration &+= 1
    let targetPort = port
    do {
      guard let nwPort = NWEndpoint.Port(rawValue: targetPort) else {
        problem = "Invalid port \(targetPort)."
        return
      }
      let params = NWParameters.tcp
      params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: nwPort)   // this Mac only (127.0.0.1)
      params.allowLocalEndpointReuse = true
      let l = try NWListener(using: params)
      l.newConnectionHandler = { [weak self] c in Task { @MainActor in self?.serve(c) } }
      l.stateUpdateHandler = { [weak self] s in
        Task { @MainActor in
          guard let self, self.listener === l else { return }
          switch s {
          case .ready: self.running = true; self.problem = nil
          case .failed(let e):
            self.running = false
            self.problem = "Couldn't open port \(targetPort): \(e.localizedDescription)"
            self.listener = nil
          case .cancelled:
            self.running = false
          default:
            break
          }
        }
      }
      l.start(queue: .main)
      listener = l
    } catch {
      problem = error.localizedDescription
    }
  }

  private func cancelActiveConnections() {
    let tasks = Array(activeTasks.values)
    activeTasks.removeAll()
    for t in tasks { t.cancel() }
    let conns = Array(activeConnections.values)
    activeConnections.removeAll()
    for c in conns { c.cancel() }
  }

  func stop() {
    sessionGeneration &+= 1
    listener?.cancel(); listener = nil; running = false
    libraryBridge?.stop()
    libraryBridge = nil
    cancelActiveConnections()
  }

  // MARK: - Streamable HTTP MCP Server (`POST /mcp`, answered by LocalTimelineBridge)

  private func resolveBridge() -> LocalTimelineBridge {
    if let editor = LocalTimelineBridge.activeEditorBridge() {
      return editor
    }
    let lib = libraryBridge ?? LocalTimelineBridge()
    libraryBridge = lib
    lib.attachLibraryForAutomation()
    return lib
  }

  private func serve(_ c: NWConnection) {
    guard activeConnections.count < 64 else {
      c.cancel()
      return
    }
    let id = ObjectIdentifier(c)
    activeConnections[id] = c
    c.start(queue: .main)
    let timeout = DispatchWorkItem { [weak c] in c?.cancel() }
    DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: timeout)
    let task = Task { @MainActor [weak self] in
      defer {
        timeout.cancel()
        self?.activeConnections.removeValue(forKey: id)
        self?.activeTasks.removeValue(forKey: id)
      }
      guard !Task.isCancelled, let self else { c.cancel(); return }
      guard let req = await Self.readRequest(c), !Task.isCancelled else { c.cancel(); return }
      timeout.cancel()
      await self.handle(req, on: c)
    }
    activeTasks[id] = task
  }

  private struct Request { var method: String; var path: String; var headers: [String: String]; var body: Data }

  private func handle(_ r: Request, on c: NWConnection) async {
    // Defense against cross-origin browser requests (including sandboxed `Origin: null` iframes) & DNS rebinding.
    if r.headers["origin"] != nil {
      return Self.replyText(c, 403, "Forbidden", "Cross-origin requests are forbidden.")
    }
    let expectedPort = Int(boundPort)
    guard LocalTimelineBridge.isAllowedLoopbackHost(r.headers["host"], expectedPort: expectedPort) else {
      return Self.replyText(c, 403, "Forbidden", "This Mac only (loopback Host required).")
    }
    guard r.path.split(separator: "?").first == "/mcp" else {
      return Self.replyText(c, 404, "Not Found", "Use /mcp")
    }
    guard listener != nil, !key.isEmpty else {
      return Self.replyText(c, 503, "Service Unavailable", "VidAgent's Automation Server isn't running.")
    }
    let expectedGen = sessionGeneration
    let expectedKey = key
    guard let auth = r.headers["authorization"], Self.same(auth, "Bearer \(expectedKey)") else {
      return Self.replyUnauthorized(c, "Wrong or missing bearer token. Copy it from VidAgent › Settings › Automation Server.")
    }

    func sessionStillValid() -> Bool {
      !Task.isCancelled
        && enabled
        && sessionGeneration == expectedGen
    }

    guard sessionStillValid() else {
      return Self.replyText(c, 403, "Forbidden", "VidAgent's Automation Server was turned off or its key changed.")
    }

    switch r.method.uppercased() {
    case "GET":
      return Self.replyMethodNotAllowed(c)
    case "DELETE":
      return Self.replyText(c, 200, "OK", "Closed")
    case "POST":
      break
    default:
      return Self.replyMethodNotAllowed(c)
    }

    guard let payload = (try? JSONSerialization.jsonObject(with: r.body)) as? [String: Any],
          let method = payload["method"] as? String else {
      return Self.replyJSONRPCError(c, id: nil, code: -32700, message: "Invalid JSON-RPC request.")
    }

    let requestID = payload["id"]
    let params = (payload["params"] as? [String: Any]) ?? [:]

    // JSON-RPC notifications (no `id`) receive HTTP 202 Accepted per Streamable HTTP MCP 2025-03-26.
    if requestID == nil && method.hasPrefix("notifications/") {
      return Self.replyAccepted(c)
    }

    switch method {
    case "initialize":
      let requestedVersion = (params["protocolVersion"] as? String) ?? "2025-03-26"
      let negotiated = Self.supportedProtocolVersions.contains(requestedVersion) ? requestedVersion : "2025-03-26"
      let appVersion = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0"
      let instructions = LocalAIConsent.shared.granted
        ? resolveBridge().automationInstructions()
        : "VidAgent Automation Server is running, but AI Edit & Automation access hasn't been allowed yet. Open VidAgent › Settings › Automation Server and accept the one-time notice first."
      let result: [String: Any] = [
        "protocolVersion": negotiated,
        "capabilities": ["tools": ["listChanged": true]],
        "serverInfo": ["name": "VidAgent", "version": appVersion],
        "instructions": instructions
      ]
      return Self.replyJSONRPCResult(c, id: requestID, result: result)

    case "ping":
      return Self.replyJSONRPCResult(c, id: requestID, result: [:])

    case "tools/list":
      guard LocalAIConsent.shared.granted else {
        return Self.replyJSONRPCError(
          c,
          id: requestID,
          code: -32001,
          message: "Allow VidAgent's one-time AI Edit & Automation Server notice in Settings › Automation Server first."
        )
      }
      let bridge = resolveBridge()
      let tools = await bridge.mergedToolDefinitions()
      guard sessionStillValid(), LocalAIConsent.shared.granted else {
        return Self.replyJSONRPCError(c, id: requestID, code: -32001, message: "VidAgent session or consent changed.")
      }
      return Self.replyJSONRPCResult(c, id: requestID, result: ["tools": tools])

    case "tools/call":
      guard LocalAIConsent.shared.granted else {
        return Self.replyJSONRPCError(
          c,
          id: requestID,
          code: -32001,
          message: "Allow VidAgent's one-time AI Edit & Automation Server notice in Settings › Automation Server first."
        )
      }
      guard let toolName = (params["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
            !toolName.isEmpty else {
        return Self.replyJSONRPCError(c, id: requestID, code: -32602, message: "Missing tool `name` in params.")
      }
      let arguments = (params["arguments"] as? [String: Any]) ?? [:]
      let bridge = resolveBridge()
      let outcome = await bridge.executeAutomationCall(
        name: toolName,
        arguments: arguments,
        sessionValidator: { sessionStillValid() && LocalAIConsent.shared.granted }
      )
      guard sessionStillValid(), LocalAIConsent.shared.granted else {
        return Self.replyJSONRPCError(c, id: requestID, code: -32001, message: "VidAgent session or consent changed.")
      }
      let result: [String: Any] = [
        "content": outcome.content,
        "isError": !outcome.ok
      ]
      return Self.replyJSONRPCResult(c, id: requestID, result: result)

    default:
      return Self.replyJSONRPCError(c, id: requestID, code: -32601, message: "Method not found: \(method)")
    }
  }

  // MARK: - Hardened Loopback HTTP Framing

  private static func readRequest(_ c: NWConnection) async -> Request? {
    var data = Data()
    let sep = Data("\r\n\r\n".utf8)
    while data.range(of: sep) == nil {
      guard data.count < maxHeaderBytes, let chunk = await receive(c), !chunk.isEmpty else { return nil }
      data.append(chunk)
    }
    guard let split = data.range(of: sep), split.lowerBound <= maxHeaderBytes else { return nil }
    guard let headerStr = String(data: data[..<split.lowerBound], encoding: .utf8) else { return nil }
    let lines = headerStr.components(separatedBy: "\r\n")
    let first = lines.first?.split(separator: " ") ?? []
    guard first.count >= 2 else { return nil }
    var headers: [String: String] = [:]
    var contentLength: Int?
    for l in lines.dropFirst() where !l.isEmpty {
      guard let i = l.firstIndex(of: ":") else { return nil }
      let k = l[..<i].trimmingCharacters(in: .whitespaces).lowercased()
      let v = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces)
      if k == "transfer-encoding" { return nil }
      if k == "content-length" {
        guard contentLength == nil, !v.isEmpty, v.allSatisfy(\.isNumber), let n = Int(v), n >= 0, n <= maxBodyBytes else { return nil }
        contentLength = n
      }
      headers[k] = v
    }
    let length = contentLength ?? 0
    var body = Data(data[split.upperBound...])
    while body.count < length {
      guard let chunk = await receive(c), !chunk.isEmpty else { return nil }
      body.append(chunk)
    }
    return Request(method: String(first[0]), path: String(first[1]), headers: headers, body: body.prefix(length))
  }

  private static func receive(_ c: NWConnection) async -> Data? {
    await withCheckedContinuation { k in
      c.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { d, _, done, err in
        k.resume(returning: err != nil ? nil : (d ?? (done ? Data() : nil)))
      }
    }
  }

  private static func replyText(_ c: NWConnection, _ status: Int, _ reason: String, _ text: String) {
    let body = Data(text.utf8)
    let head = "HTTP/1.1 \(status) \(reason)\r\nConnection: close\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: \(body.count)\r\n\r\n"
    c.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in c.cancel() })
  }

  private static func replyUnauthorized(_ c: NWConnection, _ text: String) {
    let body = Data(text.utf8)
    let head = "HTTP/1.1 401 Unauthorized\r\nWWW-Authenticate: Bearer realm=\"VidAgent\"\r\nConnection: close\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: \(body.count)\r\n\r\n"
    c.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in c.cancel() })
  }

  private static func replyMethodNotAllowed(_ c: NWConnection) {
    let body = Data("Use POST /mcp for JSON-RPC requests.".utf8)
    let head = "HTTP/1.1 405 Method Not Allowed\r\nAllow: POST, DELETE\r\nConnection: close\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: \(body.count)\r\n\r\n"
    c.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in c.cancel() })
  }

  private static func replyAccepted(_ c: NWConnection) {
    let head = "HTTP/1.1 202 Accepted\r\nConnection: close\r\nContent-Length: 0\r\n\r\n"
    c.send(content: Data(head.utf8), completion: .contentProcessed { _ in c.cancel() })
  }

  private static func replyJSON(_ c: NWConnection, status: Int = 200, reason: String = "OK", object: [String: Any]) {
    let body = LocalTimelineBridge.encodeHTTPPayload(object)
    let head = "HTTP/1.1 \(status) \(reason)\r\nConnection: close\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: \(body.count)\r\n\r\n"
    c.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in c.cancel() })
  }

  private static func replyJSONRPCResult(_ c: NWConnection, id: Any?, result: [String: Any]) {
    var obj: [String: Any] = ["jsonrpc": "2.0", "result": result]
    obj["id"] = id ?? NSNull()
    replyJSON(c, object: obj)
  }

  private static func replyJSONRPCError(_ c: NWConnection, id: Any?, code: Int, message: String) {
    var obj: [String: Any] = [
      "jsonrpc": "2.0",
      "error": ["code": code, "message": message]
    ]
    obj["id"] = id ?? NSNull()
    replyJSON(c, object: obj)
  }

  /// Compares in constant time, so the key can't be guessed from timings.
  private static func same(_ a: String, _ b: String) -> Bool {
    let x = Array(a.utf8), y = Array(b.utf8)
    guard x.count == y.count else { return false }
    return zip(x, y).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
  }
}
