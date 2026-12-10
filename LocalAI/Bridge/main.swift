// Native macOS stdio MCP bridge embedded inside VidAgentLocalAI.bundle (Contents/MacOS/vidagent-mcp-bridge). Connects
// local AI CLIs (Claude, ChatGPT, Grok, Gemini) to VidAgent's ephemeral localhost editing bridge (127.0.0.1); it is a
// native binary, so it needs no Python or Node. Reads port + per-session bearer token from
// VIDAGENT_BRIDGE_FILE (chmod 0600) so secrets never appear in argv. It's also the local connector: the Claude and
// ChatGPT desktop apps run it with VIDAGENT_CONNECTOR=1 and the file VidAgent writes while a video is open. It reads
// the file on every call, so it starts before VidAgent does, says when VidAgent isn't open, and tells the app its
// tools changed when VidAgent opens or closes a video.
import Darwin
import Foundation

struct BridgeConfig: Decodable {
  let port: Int
  let token: String
  /// The VidAgent that wrote it (the local connector's file): a file left by one that's gone isn't trusted.
  let pid: Int?
  /// Authorizing client ID (required for local connector helpers so one external client never inherits another's bridge).
  let client: String?
  /// Optional host scope identifier when a host distribution binds connector bridges to a specific user session.
  let account: String?
}

enum Framing {
  case newline
  case contentLength
}

enum WriteResult {
  case ok
  case invalidPayload
  case pipeBroken
}

final class StdioReader {
  private static let maxMessageBytes = 16 * 1024 * 1024
  private let handle = FileHandle.standardInput
  private var buffer = Data()
  private(set) var lastFraming: Framing = .newline

  func nextMessage() -> Data? {
    while true {
      if let message = popMessage() {
        return message
      }
      if buffer.count > Self.maxMessageBytes {
        buffer.removeAll()
        return nil
      }
      let chunk = handle.availableData
      if chunk.isEmpty {
        let trimmed = buffer.trimmingLeadingWhitespace()
        buffer.removeAll()
        return trimmed.isEmpty ? nil : trimmed
      }
      buffer.append(chunk)
    }
  }

  private func popMessage() -> Data? {
    while let first = buffer.first, first == 0x0A || first == 0x0D {
      buffer.removeFirst()
    }
    guard !buffer.isEmpty else { return nil }

    let prefix = String(data: buffer.prefix(16), encoding: .utf8)?.lowercased() ?? ""
    if prefix.hasPrefix("content-length:") {
      let sep = Data([0x0D, 0x0A, 0x0D, 0x0A])
      let altSep = Data([0x0A, 0x0A])
      let headerRange: Range<Data.Index>
      if let r = buffer.range(of: sep) {
        headerRange = r
      } else if let r = buffer.range(of: altSep) {
        headerRange = r
      } else {
        return nil
      }
      let headerText = String(data: buffer[..<headerRange.lowerBound], encoding: .utf8) ?? ""
      var length: Int?
      for line in headerText.components(separatedBy: .newlines) {
        let parts = line.split(separator: ":", maxSplits: 1)
        if parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "content-length" {
          length = Int(parts[1].trimmingCharacters(in: .whitespaces))
        }
      }
      guard let contentLen = length, contentLen >= 0, contentLen <= Self.maxMessageBytes else {
        buffer.removeSubrange(..<headerRange.upperBound)
        return nil
      }
      let totalNeeded = headerRange.upperBound + contentLen
      guard buffer.count >= totalNeeded else { return nil }
      let payload = Data(buffer[headerRange.upperBound..<totalNeeded])
      buffer.removeSubrange(..<totalNeeded)
      lastFraming = .contentLength
      return payload
    }

    if let nl = buffer.firstIndex(of: 0x0A) {
      let line = Data(buffer[..<nl])
      buffer.removeSubrange(...nl)
      let trimmed = line.trimmingLeadingWhitespace()
      if trimmed.isEmpty { return popMessage() }
      lastFraming = .newline
      return trimmed
    }
    return nil
  }
}

private extension Data {
  func trimmingLeadingWhitespace() -> Data {
    var start = startIndex
    while start < endIndex && (self[start] == 0x20 || self[start] == 0x09 || self[start] == 0x0D || self[start] == 0x0A) {
      start = index(after: start)
    }
    var end = endIndex
    while end > start {
      let prev = index(before: end)
      if self[prev] == 0x20 || self[prev] == 0x09 || self[prev] == 0x0D || self[prev] == 0x0A {
        end = prev
      } else {
        break
      }
    }
    return Data(self[start..<end])
  }
}

final class StdoutWriter {
  private let queue = DispatchQueue(label: "com.vidagent.mcpbridge.stdout")
  private var broken = false

  var isBroken: Bool {
    queue.sync { broken }
  }

  @discardableResult
  func write(_ obj: [String: Any], framing: Framing) -> WriteResult {
    guard JSONSerialization.isValidJSONObject(obj),
          let data = try? JSONSerialization.data(withJSONObject: obj, options: [.withoutEscapingSlashes]) else {
      return .invalidPayload
    }
    return queue.sync {
      if broken { return .pipeBroken }
      let out = FileHandle.standardOutput
      do {
        switch framing {
        case .newline:
          var line = data
          line.append(0x0A)
          try out.write(contentsOf: line)
        case .contentLength:
          let header = "Content-Length: \(data.count)\r\n\r\n"
          try out.write(contentsOf: Data(header.utf8))
          try out.write(contentsOf: data)
        }
        return .ok
      } catch {
        broken = true
        return .pipeBroken
      }
    }
  }

  func writeOrFallbackError(_ obj: [String: Any], requestID: Any, framing: Framing) {
    let result = write(obj, framing: framing)
    if result == .invalidPayload {
      _ = write([
        "jsonrpc": "2.0",
        "id": requestID,
        "result": [
          "content": [["type": "text", "text": "VidAgent returned a non-JSON-serializable tool response."]],
          "isError": true
        ]
      ], framing: framing)
    }
  }
}

final class BridgeHTTPClient: NSObject, URLSessionDataDelegate {
  private static let maxResponseBytes = 25 * 1024 * 1024

  private final class PendingCall {
    let sem = DispatchSemaphore(value: 0)
    var statusCode = 0
    var data = Data()
    var exceededLimit = false
  }

  private let lock = NSLock()
  private var pending: [Int: PendingCall] = [:]
  private var session: URLSession!

  override init() {
    super.init()
    let cfg = URLSessionConfiguration.ephemeral
    cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
    cfg.urlCache = nil
    cfg.timeoutIntervalForRequest = 300
    cfg.timeoutIntervalForResource = 300
    self.session = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
  }

  func call(config: BridgeConfig, path: String, body: [String: Any], timeout: TimeInterval = 300) -> (status: Int, json: [String: Any]?, error: String?) {
    guard let url = URL(string: "http://127.0.0.1:\(config.port)\(path)") else {
      return (0, nil, "Invalid local bridge URL")
    }
    guard JSONSerialization.isValidJSONObject(body),
          let encoded = try? JSONSerialization.data(withJSONObject: body) else {
      return (0, nil, "Invalid tool call arguments")
    }
    var req = URLRequest(url: url, timeoutInterval: timeout)
    req.httpMethod = "POST"
    // the bridge keeps an outside app's calls out of Edit Pilot's own turn (its undo count, ask-first, attachments)
    if isConnector { req.setValue("connector", forHTTPHeaderField: "X-VidAgent-Origin") }
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.setValue("Bearer \(config.token)", forHTTPHeaderField: "Authorization")
    req.httpBody = encoded

    let state = PendingCall()
    let task = session.dataTask(with: req)
    lock.lock()
    pending[task.taskIdentifier] = state
    lock.unlock()
    task.resume()
    state.sem.wait()

    if state.exceededLimit {
      return (state.statusCode, nil, "Bridge response exceeded 25 MB limit")
    }
    let parsed = (try? JSONSerialization.jsonObject(with: state.data)) as? [String: Any]
    return (state.statusCode, parsed, nil)
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
    lock.lock()
    let state = pending[dataTask.taskIdentifier]
    lock.unlock()
    if let http = response as? HTTPURLResponse {
      state?.statusCode = http.statusCode
      if http.expectedContentLength > Int64(Self.maxResponseBytes) {
        state?.exceededLimit = true
        completionHandler(.cancel)
        return
      }
    }
    completionHandler(.allow)
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    lock.lock()
    let state = pending[dataTask.taskIdentifier]
    lock.unlock()
    guard let state else { return }
    if state.data.count + data.count > Self.maxResponseBytes {
      state.exceededLimit = true
      dataTask.cancel()
      return
    }
    state.data.append(data)
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    lock.lock()
    let state = pending.removeValue(forKey: task.taskIdentifier)
    lock.unlock()
    state?.sem.signal()
  }

  func shutdown() {
    session.invalidateAndCancel()
  }
}

/// Whether this run is the local connector (an app outside VidAgent), not one of Edit Pilot's own.
let isConnector = ProcessInfo.processInfo.environment["VIDAGENT_CONNECTOR"] == "1"

/// What the app is shown while VidAgent has no video open (the connector only).
let notOpenText = "VidAgent isn't open with a video on this Mac. Ask the person to open VidAgent and the video they want edited, then try again."
let statusTool: [String: Any] = [
  "name": "vidagent_status",
  "description": "VidAgent's editing tools appear here while a video is open in VidAgent on this Mac. Call this to check; if it says VidAgent isn't open, ask the person to open VidAgent and their video.",
  "inputSchema": ["type": "object", "properties": [String: Any]()]
]

/// The file's port, token, client and scope, as one string: when it changes, so do the tools.
func configSignature() -> String {
  guard let cfg = loadConfig() else { return "none" }
  return "\(cfg.port):\(cfg.token):\(cfg.client ?? ""):\(cfg.account ?? "")"
}

func loadConfig() -> BridgeConfig? {
  guard let path = ProcessInfo.processInfo.environment["VIDAGENT_BRIDGE_FILE"], !path.isEmpty,
        let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
        let cfg = try? JSONDecoder().decode(BridgeConfig.self, from: data),
        cfg.port > 0, cfg.port <= 65535, !cfg.token.isEmpty else {
    return nil
  }
  // Local connector helpers MUST be bound to an authorizing client and matching host scope when present.
  if isConnector {
    let expectedClient = ProcessInfo.processInfo.environment["VIDAGENT_CONNECTOR_CLIENT"] ?? ""
    let expectedAccount = ProcessInfo.processInfo.environment["VIDAGENT_CONNECTOR_ACCOUNT"] ?? ""
    let cfgAccount = cfg.account ?? ""
    guard !expectedClient.isEmpty,
          cfg.client == expectedClient,
          cfgAccount == expectedAccount else {
      return nil
    }
  }
  // left by a VidAgent that's no longer running (it quit without removing it): its port may be someone else's now
  if let pid = cfg.pid, pid > 0, kill(pid_t(pid), 0) != 0, errno == ESRCH { return nil }
  return cfg
}

func main() {
  // Prevent broken stdout pipe from crashing with SIGPIPE
  signal(SIGPIPE, SIG_IGN)

  // Edit Pilot's own runs need the file from the start; the connector waits for VidAgent instead
  if !isConnector && loadConfig() == nil {
    try? FileHandle.standardError.write(contentsOf: Data("vidagent-mcp-bridge: missing or invalid VIDAGENT_BRIDGE_FILE\n".utf8))
    exit(1)
  }

  let writer = StdoutWriter()
  let httpClient = BridgeHTTPClient()
  let workQueue = DispatchQueue(label: "com.vidagent.mcpbridge.work", qos: .userInitiated, attributes: .concurrent)
  let inFlight = DispatchGroup()
  let reader = StdioReader()
  // The connector: what the tools were last listed against, and a watch that tells the app when VidAgent opens or
  // closes a video
  let watchLock = NSLock()
  var listedSignature: String?
  var watchFraming: Framing = .newline
  if isConnector {
    let watcher = Thread {
      while !writer.isBroken {
        Thread.sleep(forTimeInterval: 2)
        let now = configSignature()
        watchLock.lock()
        let listed = listedSignature, framing = watchFraming
        let changed = listed != nil && listed != now
        if changed { listedSignature = nil }
        watchLock.unlock()
        if changed { writer.write(["jsonrpc": "2.0", "method": "notifications/tools/list_changed"], framing: framing) }
      }
    }
    watcher.start()
  }

  while !writer.isBroken, let raw = reader.nextMessage() {
    let framing = reader.lastFraming
    guard let msg = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any] else { continue }
    let method = msg["method"] as? String ?? ""
    let id = msg["id"]
    watchLock.lock(); watchFraming = framing; watchLock.unlock()

    guard let requestID = id, !(requestID is NSNull) else { continue }

    switch method {
    case "initialize":
      let params = msg["params"] as? [String: Any]
      let clientVersion = (params?["protocolVersion"] as? String) ?? "2024-11-05"
      var result: [String: Any] = [
        "protocolVersion": clientVersion,
        "capabilities": [
          "tools": ["listChanged": isConnector]
        ],
        "serverInfo": [
          "name": "vidagent",
          "version": "1.1.0"
        ]
      ]
      // the connector: how to edit the open video (Edit Pilot's guide), or what to do while VidAgent isn't open
      if isConnector {
        if let config = loadConfig(), case let (200, json?, _) = httpClient.call(config: config, path: "/instructions", body: [:], timeout: 4),
           let text = json["instructions"] as? String {
          result["instructions"] = text
        } else {
          result["instructions"] = "These tools edit the video open in VidAgent for Mac. " + notOpenText + " The tools appear once it's open."
        }
      }
      writer.writeOrFallbackError([
        "jsonrpc": "2.0",
        "id": requestID,
        "result": result
      ], requestID: requestID, framing: framing)

    case "ping":
      writer.writeOrFallbackError(["jsonrpc": "2.0", "id": requestID, "result": [:]], requestID: requestID, framing: framing)

    case "resources/list":
      writer.writeOrFallbackError(["jsonrpc": "2.0", "id": requestID, "result": ["resources": []]], requestID: requestID, framing: framing)

    case "prompts/list":
      writer.writeOrFallbackError(["jsonrpc": "2.0", "id": requestID, "result": ["prompts": []]], requestID: requestID, framing: framing)

    case "tools/list":
      // Run asynchronously so `ping` stays responsive while the app answers.
      inFlight.enter()
      workQueue.async {
        defer { inFlight.leave() }
        let signature = configSignature()
        guard let config = loadConfig() else {
          // the connector while VidAgent has no video open: one tool that says so, and the watch says when that changes
          watchLock.lock(); listedSignature = signature; watchLock.unlock()
          writer.writeOrFallbackError(["jsonrpc": "2.0", "id": requestID, "result": ["tools": [statusTool]]], requestID: requestID, framing: framing)
          return
        }
        // the connector answers quickly even when VidAgent is busy or gone, so the app's start-up doesn't stall
        let (status, json, err) = httpClient.call(config: config, path: "/tools/list", body: [:], timeout: isConnector ? 6 : 300)
        if isConnector, status != 200 {
          watchLock.lock(); listedSignature = signature; watchLock.unlock()
          writer.writeOrFallbackError(["jsonrpc": "2.0", "id": requestID, "result": ["tools": [statusTool]]], requestID: requestID, framing: framing)
          return
        }
        if status == 200, let tools = json?["tools"] {
          watchLock.lock(); listedSignature = signature; watchLock.unlock()
          writer.writeOrFallbackError([
            "jsonrpc": "2.0",
            "id": requestID,
            "result": ["tools": tools]
          ], requestID: requestID, framing: framing)
        } else {
          let errMsg = err ?? (json?["error"] as? String) ?? "VidAgent timeline bridge unavailable (HTTP \(status))"
          writer.writeOrFallbackError([
            "jsonrpc": "2.0",
            "id": requestID,
            "error": ["code": -32603, "message": errMsg]
          ], requestID: requestID, framing: framing)
        }
      }

    case "tools/call":
      let params = msg["params"] as? [String: Any] ?? [:]
      let name = params["name"] as? String ?? ""
      let args = params["arguments"] as? [String: Any] ?? [:]
      inFlight.enter()
      workQueue.async {
        defer { inFlight.leave() }
        guard let config = loadConfig() else {
          writer.writeOrFallbackError([
            "jsonrpc": "2.0", "id": requestID,
            "result": ["content": [["type": "text", "text": notOpenText]], "isError": name != "vidagent_status"]
          ], requestID: requestID, framing: framing)
          return
        }
        if name == "vidagent_status" {
          writer.writeOrFallbackError([
            "jsonrpc": "2.0", "id": requestID,
            "result": ["content": [["type": "text", "text": "VidAgent is open with a video: its editing tools are listed (ask for the tool list again if you don't see them)."]], "isError": false]
          ], requestID: requestID, framing: framing)
          return
        }
        let (status, json, err) = httpClient.call(config: config, path: "/tools/call", body: [
          "name": name,
          "arguments": args
        ])
        if status == 200, let json {
          let isError = (json["isError"] as? Bool) ?? false
          let contentBlocks: [[String: Any]]
          if let rawContent = json["content"] as? [[String: Any]], !rawContent.isEmpty {
            contentBlocks = rawContent
          } else {
            let text: String
            if let t = json["text"] as? String {
              text = t
            } else if let result = json["result"],
                      JSONSerialization.isValidJSONObject(result),
                      let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]),
                      let s = String(data: data, encoding: .utf8) {
              text = s
            } else {
              text = "{}"
            }
            contentBlocks = [["type": "text", "text": text]]
          }
          writer.writeOrFallbackError([
            "jsonrpc": "2.0",
            "id": requestID,
            "result": [
              "content": contentBlocks,
              "isError": isError
            ]
          ], requestID: requestID, framing: framing)
        } else {
          let errMsg = isConnector && status == 0 ? notOpenText
            : err ?? (json?["error"] as? String) ?? "VidAgent timeline bridge unavailable (HTTP \(status))"
          writer.writeOrFallbackError([
            "jsonrpc": "2.0",
            "id": requestID,
            "result": [
              "content": [["type": "text", "text": errMsg]],
              "isError": true
            ]
          ], requestID: requestID, framing: framing)
        }
      }

    default:
      writer.writeOrFallbackError([
        "jsonrpc": "2.0",
        "id": requestID,
        "error": ["code": -32601, "message": "Method not found: \(method)"]
      ], requestID: requestID, framing: framing)
    }
  }

  // Allow any in-flight tool responses to drain before exiting on EOF (unless stdout broke).
  if !writer.isBroken {
    _ = inFlight.wait(timeout: .now() + 10)
  }
  httpClient.shutdown()
}

main()
