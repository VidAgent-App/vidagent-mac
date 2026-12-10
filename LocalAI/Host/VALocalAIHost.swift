// The macOS AppKit plug-in (PlugIns/VidAgentLocalAI.bundle) that runs Edit Pilot's AI command-line tools. It finds each
// provider's CLI without blocking, lists the models of all four (Codex app-server model/list + models_cache.json, an
// isolated Claude Code stream-json initialize, ACP for Grok and Gemini, and HTTPS API fallbacks that don't follow
// redirects), installs a CLI and signs it in, keeps API keys and custom binary paths in the Data Protection Keychain, and
// runs a prompt through a CLI with the CLI's own tools sandboxed or switched off. It ignores SIGPIPE and tracks every
// probe it starts.
import AppKit
import Darwin
import Foundation
import Security

private final class NoRedirectSessionDelegate: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) {
    // Never forward custom API-key headers across redirects.
    completionHandler(nil)
  }
}

@objc(VALocalAIHost)
final class VALocalAIHost: NSObject, VALocalAIPlugin {
  private let queue = DispatchQueue(label: "com.vidagent.localai.host", qos: .userInitiated, attributes: .concurrent)
  private let lock = NSLock()
  private let stdinLock = NSLock()
  private var activeProcesses: [String: Process] = [:]
  private var activeStdinHandles: [String: FileHandle] = [:]
  private var cancelledRunIDs: Set<String> = []
  private var tempDirs: [String: URL] = [:]

  private static let keychainPrefix: String = {
    guard let id = Bundle.main.bundleIdentifier, !id.isEmpty else { return "com.vidagent" }
    return id.hasSuffix(".app") ? String(id.dropLast(4)) : id
  }()
  private static let apiKeyKeychainService = "\(keychainPrefix).localai.apikey"
  private static let binaryPathKeychainService = "\(keychainPrefix).localai.binarypath"
  private static let allowedProviders: Set<String> = ["claude", "codex", "grok", "gemini"]
  private static let allowedEfforts: Set<String> = ["none", "minimal", "low", "medium", "high", "xhigh", "max"]
  private static let allowedBinaryNames: [String: Set<String>] = [
    "claude": ["claude"],
    "codex": ["codex"],
    "grok": ["grok"],
    "gemini": ["agy", "gemini", "gemini-cli"]
  ]
  private static let maxProbeBufferBytes = 2 * 1024 * 1024
  private static let maxProbeJSONObjects = 256

  override init() {
    super.init()
    // Prevent broken stdin/stdout pipes on early-exiting child CLIs from killing the host app.
    signal(SIGPIPE, SIG_IGN)
    sweepStaleTempDirs()
  }

  deinit {
    cancelAll()
  }

  // MARK: - Non-Blocking Concurrent Provider Detection

  @objc func detectProviders(_ reply: @escaping (NSDictionary) -> Void) {
    let env = resolvedEnvironment()
    let group = DispatchGroup()
    let outLock = NSLock()
    var result: [String: Any] = [:]

    for pid in ["claude", "codex", "grok", "gemini"] {
      group.enter()
      queue.async { [weak self] in
        defer { group.leave() }
        guard let self else { return }
        let status = self.detectSingle(pid, env: env)
        outLock.lock()
        result[pid] = status
        outLock.unlock()
      }
    }

    group.notify(queue: .main) {
      outLock.lock()
      let snapshot = result
      outLock.unlock()
      reply(snapshot as NSDictionary)
    }
  }

  private func detectClaude(env: [String: String]) -> [String: Any] {
    let resolution = resolveBinary(pid: "claude", env: env)
    let bin = resolution.binary?.path
    let storedKey = loadAPIKey(for: "claude") != nil
    let hasKey = storedKey || !(env["ANTHROPIC_API_KEY"] ?? "").isEmpty
    var signedIn = hasKey
    var authSummary = hasKey ? "API key" : ""
    var accountEmail = ""
    var version = ""

    if let bin {
      version = quickCommand(bin, args: ["--version"], env: env, timeout: 2.5).firstLine
      if !signedIn {
        let authOut = quickCommand(bin, args: ["auth", "status"], env: env, timeout: 3.0)
        let lower = authOut.combined.lowercased()
        let explicitlyOut = lower.contains("not logged") || lower.contains("logged out") || lower.contains("\"loggedin\":false") || lower.contains("\"loggedin\": false")
        if authOut.exitCode == 0 && !explicitlyOut && (lower.contains("logged in") || lower.contains("\"loggedin\":true") || lower.contains("\"loggedin\": true") || lower.contains("authenticated")) {
          signedIn = true
          authSummary = "Claude account"
          let stripped = stripANSI(authOut.combined)
          if let start = stripped.firstIndex(of: "{"), let end = stripped.lastIndex(of: "}"), start < end {
            let jsonSlice = String(stripped[start...end])
            if let data = jsonSlice.data(using: .utf8),
               let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
              let direct = (obj["email"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
              let nested = ((obj["account"] as? [String: Any])?["email"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
              if let email = Self.firstNonEmpty(direct, nested) {
                accountEmail = email
              }
            }
          }
        } else if fileHasNonEmptyJSONObject("~/.claude/.credentials.json") || fileHasNonEmptyJSONObject("~/.claude/credentials.json") {
          signedIn = true
          authSummary = "Claude account"
        }
      }
    }

    return [
      "id": "claude",
      "installed": bin != nil,
      "signedIn": signedIn,
      "hasAPIKey": storedKey,
      "binaryPath": bin ?? "",
      "binaryName": resolution.binary?.name ?? "claude",
      "customBinaryPath": resolution.customPath ?? "",
      "binaryError": resolution.error ?? "",
      "version": version,
      "authSummary": authSummary,
      "accountEmail": accountEmail
    ]
  }

  private func detectCodex(env: [String: String]) -> [String: Any] {
    let resolution = resolveBinary(pid: "codex", env: env)
    let bin = resolution.binary?.path
    let storedKey = loadAPIKey(for: "codex") != nil
    let hasKey = storedKey || !(env["OPENAI_API_KEY"] ?? "").isEmpty
    var signedIn = hasKey
    var authSummary = hasKey ? "API key" : ""
    var version = ""

    if let bin {
      version = quickCommand(bin, args: ["--version"], env: env, timeout: 2.5).firstLine
      if !signedIn {
        let authOut = quickCommand(bin, args: ["login", "status"], env: env, timeout: 3.0)
        let lower = authOut.combined.lowercased()
        let explicitlyOut = lower.contains("not logged") || lower.contains("logged out")
        if authOut.exitCode == 0 && !explicitlyOut && (lower.contains("logged in") || lower.contains("chatgpt") || lower.contains("authenticated")) {
          signedIn = true
          authSummary = "ChatGPT account"
        } else if fileHasNonEmptyJSONObject("~/.codex/auth.json") {
          signedIn = true
          authSummary = "ChatGPT account"
        }
      }
    }

    let cachedModels = readCodexModelsCache()

    return [
      "id": "codex",
      "installed": bin != nil,
      "signedIn": signedIn,
      "hasAPIKey": storedKey,
      "binaryPath": bin ?? "",
      "binaryName": resolution.binary?.name ?? "codex",
      "customBinaryPath": resolution.customPath ?? "",
      "binaryError": resolution.error ?? "",
      "version": version,
      "authSummary": authSummary,
      "cachedModels": cachedModels
    ]
  }

  private func detectGrok(env: [String: String]) -> [String: Any] {
    let resolution = resolveBinary(pid: "grok", env: env)
    let bin = resolution.binary?.path
    let storedKey = loadAPIKey(for: "grok") != nil
    let hasKey = storedKey || !(env["XAI_API_KEY"] ?? "").isEmpty
    var signedIn = hasKey
    var authSummary = hasKey ? "API key" : ""
    var version = ""

    if let bin {
      version = quickCommand(bin, args: ["--version"], env: env, timeout: 2.5).firstLine
      if !signedIn {
        if fileHasNonEmptyJSONObject("~/.grok/auth.json") || fileHasNonEmptyJSONObject("~/.config/grok/auth.json") {
          signedIn = true
          authSummary = "Grok account"
        } else {
          let authOut = quickCommand(bin, args: ["auth", "status"], env: env, timeout: 3.0)
          let lower = authOut.combined.lowercased()
          let explicitlyOut = lower.contains("not logged") || lower.contains("logged out")
          if authOut.exitCode == 0 && !explicitlyOut && (lower.contains("logged in") || lower.contains("authenticated")) {
            signedIn = true
            authSummary = "Grok account"
          }
        }
      }
    }

    return [
      "id": "grok",
      "installed": bin != nil,
      "signedIn": signedIn,
      "hasAPIKey": storedKey,
      "binaryPath": bin ?? "",
      "binaryName": resolution.binary?.name ?? "grok",
      "customBinaryPath": resolution.customPath ?? "",
      "binaryError": resolution.error ?? "",
      "version": version,
      "authSummary": authSummary
    ]
  }

  private func detectGemini(env: [String: String]) -> [String: Any] {
    let resolution = resolveBinary(pid: "gemini", env: env)
    let bin = resolution.binary?.path
    let binName = resolution.binary?.name ?? "gemini"
    let storedKey = loadAPIKey(for: "gemini") != nil
    let hasKey = storedKey || Self.firstNonEmpty(env["GEMINI_API_KEY"], env["GOOGLE_API_KEY"]) != nil
    var signedIn = hasKey
    var authSummary = hasKey ? "API key" : ""
    var version = ""

    if let bin {
      version = quickCommand(bin, args: ["--version"], env: env, timeout: 2.5).firstLine
      if !signedIn {
        if binName == "agy" {
          if fileHasNonEmptyJSONObject("~/.gemini/config/config.json")
              || FileManager.default.fileExists(atPath: NSString(string: "~/.gemini/antigravity/agyhub_summaries_proto.pb").expandingTildeInPath)
              || fileHasNonEmptyJSONObject("~/.config/antigravity/auth.json")
              || fileHasNonEmptyJSONObject("~/.antigravity/auth.json") {
            signedIn = true
            authSummary = "Antigravity account"
          } else {
            let modelsOut = quickCommand(bin, args: ["models"], env: env, timeout: 3.0)
            let lower = modelsOut.combined.lowercased()
            let explicitlyOut = lower.contains("not logged") || lower.contains("logged out") || lower.contains("authentication required")
            if modelsOut.exitCode == 0 && !explicitlyOut && lower.contains("gemini") {
              signedIn = true
              authSummary = "Antigravity account"
            }
          }
        } else if fileHasNonEmptyJSONObject("~/.gemini/oauth_creds.json")
            || fileHasNonEmptyJSONObject("~/.gemini/google_accounts.json") {
          signedIn = true
          authSummary = "Gemini account"
        }
      }
    }

    return [
      "id": "gemini",
      "installed": bin != nil,
      "signedIn": signedIn,
      "hasAPIKey": storedKey,
      "binaryPath": bin ?? "",
      "binaryName": binName,
      "customBinaryPath": resolution.customPath ?? "",
      "binaryError": resolution.error ?? "",
      "version": version,
      "authSummary": authSummary
    ]
  }

  // MARK: - Secure Keychain-Backed Custom Binary Path Override

  @objc func setCustomBinaryPath(_ providerID: NSString, path: NSString?, onDone: @escaping (NSDictionary) -> Void) {
    let pid = providerID as String
    guard Self.allowedProviders.contains(pid) else {
      DispatchQueue.main.async { onDone(["ok": false, "error": "Unknown provider"] as NSDictionary) }
      return
    }

    let trimmed = (path as String?)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if trimmed.isEmpty {
      deleteKeychainItem(service: Self.binaryPathKeychainService, account: pid)
      queue.async { [weak self] in
        guard let self else { return }
        let status = self.detectSingle(pid, env: self.resolvedEnvironment())
        DispatchQueue.main.async { onDone(["ok": true, "error": "", "status": status] as NSDictionary) }
      }
      return
    }

    // Validate before storing: absolute canonical regular file, safe ownership & permissions, allowed CLI basename.
    let validation = validateExecutablePath(trimmed, for: pid)
    guard let canonical = validation.canonicalPath else {
      queue.async { [weak self] in
        guard let self else { return }
        let status = self.detectSingle(pid, env: self.resolvedEnvironment())
        DispatchQueue.main.async {
          onDone([
            "ok": false,
            "error": validation.error ?? "Invalid CLI executable path.",
            "status": status
          ] as NSDictionary)
        }
      }
      return
    }

    let saved = saveKeychainItem(canonical, service: Self.binaryPathKeychainService, account: pid)
    queue.async { [weak self] in
      guard let self else { return }
      let status = self.detectSingle(pid, env: self.resolvedEnvironment())
      DispatchQueue.main.async {
        onDone([
          "ok": saved,
          "error": saved ? "" : "Could not save CLI path to Keychain.",
          "status": status
        ] as NSDictionary)
      }
    }
  }

  // MARK: - Dynamic Live Model Discovery

  @objc func discoverModels(_ providerID: NSString, reply: @escaping (NSDictionary) -> Void) {
    let pid = providerID as String
    guard Self.allowedProviders.contains(pid) else {
      DispatchQueue.main.async { reply(["ok": false, "models": [], "source": "none"] as NSDictionary) }
      return
    }

    queue.async { [weak self] in
      guard let self else { return }
      var env = self.resolvedEnvironment()
      self.injectStoredAPIKey(for: pid, into: &env)
      let resolution = self.resolveBinary(pid: pid, env: env)

      let result: [String: Any]
      switch pid {
      case "codex":
        result = self.discoverCodexModels(bin: resolution.binary?.path, env: env)
      case "claude":
        result = self.discoverClaudeModels(bin: resolution.binary?.path, env: env)
      case "grok":
        result = self.discoverGrokModels(bin: resolution.binary?.path, env: env)
      case "gemini":
        result = self.discoverGeminiModels(binInfo: resolution.binary, env: env)
      default:
        result = ["ok": false, "models": [], "source": "none"]
      }

      DispatchQueue.main.async { reply(result as NSDictionary) }
    }
  }

  // 1. ChatGPT (`codex`): Live `codex app-server` staged JSON-RPC `initialize` -> `model/list` -> `~/.codex/models_cache.json` -> API fallback
  private func discoverCodexModels(bin: String?, env: [String: String]) -> [String: Any] {
    if let bin {
      let live = probeCodexAppServerModels(bin: bin, env: env)
      if !live.isEmpty {
        return ["ok": true, "source": "live", "models": live]
      }
    }

    let cached = readCodexModelsCache()
    if !cached.isEmpty {
      return ["ok": true, "source": "cache", "models": cached]
    }

    if let key = Self.firstNonEmpty(env["OPENAI_API_KEY"]) {
      let apiModels = fetchOpenAICompatibleModels(
        urlString: "https://api.openai.com/v1/models",
        bearer: key,
        filterPrefix: ["gpt-", "o1", "o3", "o4", "codex"]
      )
      if !apiModels.isEmpty {
        return ["ok": true, "source": "api", "models": apiModels]
      }
    }

    return ["ok": false, "source": "none", "models": []]
  }

  private func probeCodexAppServerModels(bin: String, env: [String: String]) -> [[String: Any]] {
    let initReq: [String: Any] = [
      "jsonrpc": "2.0",
      "id": 1,
      "method": "initialize",
      "params": [
        "clientInfo": ["name": "vidagent", "version": "1.0.0"]
      ]
    ]
    let initializedNotif: [String: Any] = [
      "jsonrpc": "2.0",
      "method": "initialized",
      "params": [:]
    ]
    let listReq: [String: Any] = [
      "jsonrpc": "2.0",
      "id": 2,
      "method": "model/list",
      "params": [:]
    ]

    // Staged handshake: wait for initialize response (id 1) before requesting model/list (id 2).
    let stages: [ProbeStage] = [
      ProbeStage(send: [initReq], waitFor: { Self.isJSONRPCResponse($0, id: 1) }),
      ProbeStage(send: [initializedNotif, listReq], waitFor: { Self.isJSONRPCResponse($0, id: 2) })
    ]

    let responses = runStagedJSONProbe(
      executable: bin,
      args: ["app-server", "-c", "thread_unload_delay_secs=0"],
      env: env,
      stages: stages,
      timeout: 8.0
    )

    guard let listResp = responses.first(where: { Self.isJSONRPCResponse($0, id: 2) }),
          let result = listResp["result"] as? [String: Any],
          let data = result["data"] as? [[String: Any]] else {
      return []
    }

    var models: [[String: Any]] = []
    for item in data {
      if (item["hidden"] as? Bool) == true { continue }
      let slug = (item["model"] as? String) ?? (item["id"] as? String) ?? ""
      guard !slug.isEmpty else { continue }
      let displayName = (item["displayName"] as? String) ?? (item["display_name"] as? String) ?? Self.prettifyModelSlug(slug)
      let isDefault = (item["isDefault"] as? Bool) ?? false
      let rawDefaultEffort = ((item["defaultReasoningEffort"] as? String) ?? (item["default_reasoning_effort"] as? String) ?? "").lowercased()
      var rawEfforts: [String] = []
      if let list = (item["supportedReasoningEfforts"] as? [[String: Any]]) ?? (item["supported_reasoning_efforts"] as? [[String: Any]]) {
        for e in list {
          if let tok = (e["reasoningEffort"] as? String) ?? (e["effort"] as? String) {
            rawEfforts.append(tok)
          }
        }
      }
      let efforts = Self.normalizeEfforts(rawEfforts)
      let defaultEffort = efforts.contains(rawDefaultEffort) ? rawDefaultEffort : (efforts.first ?? "")
      models.append([
        "id": slug,
        "label": displayName,
        "isDefault": isDefault,
        "defaultEffort": defaultEffort,
        "efforts": efforts
      ])
    }
    return models
  }

  private func readCodexModelsCache() -> [[String: Any]] {
    let path = ("~/.codex/models_cache.json" as NSString).expandingTildeInPath
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
          let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let rawModels = root["models"] as? [[String: Any]] else {
      return []
    }
    var out: [[String: Any]] = []
    for m in rawModels {
      let visibility = (m["visibility"] as? String) ?? "list"
      if visibility == "hide" || visibility == "none" { continue }
      let slug = (m["slug"] as? String) ?? (m["id"] as? String) ?? ""
      guard !slug.isEmpty else { continue }
      let name = (m["display_name"] as? String) ?? (m["displayName"] as? String) ?? Self.prettifyModelSlug(slug)
      let rawDefaultEffort = ((m["default_reasoning_level"] as? String) ?? "").lowercased()
      var rawEfforts: [String] = []
      if let list = m["supported_reasoning_levels"] as? [[String: Any]] {
        for e in list {
          if let tok = e["effort"] as? String { rawEfforts.append(tok) }
        }
      }
      let efforts = Self.normalizeEfforts(rawEfforts)
      let defaultEffort = efforts.contains(rawDefaultEffort) ? rawDefaultEffort : (efforts.first ?? "")
      out.append([
        "id": slug,
        "label": name,
        "isDefault": false,
        "defaultEffort": defaultEffort,
        "efforts": efforts
      ])
    }
    return out
  }

  // 2. Claude (`claude`): Isolated stream-json `initialize` control_request -> API fallback
  private func discoverClaudeModels(bin: String?, env: [String: String]) -> [String: Any] {
    if let bin {
      let probe = probeClaudeInitialize(bin: bin, env: env)
      if !probe.models.isEmpty {
        return [
          "ok": true,
          "source": "live",
          "accountEmail": probe.email,
          "subscriptionType": probe.subscription,
          "models": probe.models
        ]
      }
    }

    if let key = Self.firstNonEmpty(env["ANTHROPIC_API_KEY"]) {
      let apiModels = fetchAnthropicModels(apiKey: key)
      if !apiModels.isEmpty {
        return ["ok": true, "source": "api", "models": apiModels]
      }
    }

    return ["ok": false, "source": "none", "models": []]
  }

  private func probeClaudeInitialize(bin: String, env: [String: String]) -> (models: [[String: Any]], email: String, subscription: String) {
    let reqID = "vidagent-init-1"
    let initCtrl: [String: Any] = [
      "type": "control_request",
      "request_id": reqID,
      "request": [
        "subtype": "initialize"
      ]
    ]

    // Strict probe isolation: `-p` enables stream-json mode, empty `--strict-mcp-config` + `--no-session-persistence`
    // + `--disallowedTools` keep the person's own MCP servers, hooks and shell tools out of background discovery.
    let args = [
      "-p",
      "--input-format", "stream-json",
      "--output-format", "stream-json",
      "--verbose",
      "--permission-mode", "dontAsk",
      "--disallowedTools", "Bash,Read,Edit,Write,Glob,Grep,WebFetch,WebSearch,NotebookEdit,Agent",
      "--strict-mcp-config",
      "--mcp-config", "{\"mcpServers\":{}}",
      "--no-session-persistence"
    ]

    let lines = runStagedJSONProbe(
      executable: bin,
      args: args,
      env: env,
      stages: [
        ProbeStage(send: [initCtrl], waitFor: { ($0["type"] as? String) == "control_response" })
      ],
      timeout: 8.0
    )

    for obj in lines where (obj["type"] as? String) == "control_response" {
      let outer = (obj["response"] as? [String: Any]) ?? [:]
      let inner = (outer["response"] as? [String: Any]) ?? outer
      let account = (inner["account"] as? [String: Any]) ?? [:]
      let email = (account["email"] as? String) ?? ""
      let sub = (account["subscriptionType"] as? String) ?? ""

      guard let rawModels = inner["models"] as? [[String: Any]], !rawModels.isEmpty else { continue }
      var models: [[String: Any]] = []
      for m in rawModels {
        let slug = (m["value"] as? String) ?? (m["id"] as? String) ?? (m["model"] as? String) ?? ""
        guard !slug.isEmpty else { continue }
        let label = (m["displayName"] as? String) ?? (m["name"] as? String) ?? Self.prettifyModelSlug(slug)
        let rawEfforts = (m["supportedEffortLevels"] as? [String]) ?? []
        let efforts = Self.normalizeEfforts(rawEfforts)
        let defaultEffort = efforts.contains("high") ? "high" : (efforts.first ?? "")
        let isDefault = (m["isDefault"] as? Bool) ?? false
        models.append([
          "id": slug,
          "label": label,
          "isDefault": isDefault,
          "defaultEffort": defaultEffort,
          "efforts": efforts
        ])
      }
      return (models, email, sub)
    }

    return ([], "", "")
  }

  // 3. Grok (`grok`): Staged ACP `initialize` -> `session/new` -> API fallback
  private func discoverGrokModels(bin: String?, env: [String: String]) -> [String: Any] {
    if let bin {
      let live = probeACPModels(executable: bin, args: ["agent", "stdio"], env: env, timeout: 10.0)
      if !live.isEmpty {
        return ["ok": true, "source": "live", "models": live]
      }
    }

    if let key = Self.firstNonEmpty(env["XAI_API_KEY"]) {
      let apiModels = fetchOpenAICompatibleModels(
        urlString: "https://api.x.ai/v1/models",
        bearer: key,
        filterPrefix: ["grok"]
      )
      if !apiModels.isEmpty {
        return ["ok": true, "source": "api", "models": apiModels]
      }
    }

    return ["ok": false, "source": "none", "models": []]
  }

  // 4. Gemini (`agy` / `gemini`): Staged ACP probe for `agy` -> Gemini API fallback
  private func discoverGeminiModels(binInfo: (path: String, name: String)?, env: [String: String]) -> [String: Any] {
    if let binInfo, binInfo.name == "agy" {
      let live = probeACPModels(executable: binInfo.path, args: ["acp"], env: env, timeout: 9.0)
      if !live.isEmpty {
        return ["ok": true, "source": "live", "models": live]
      }
    }

    if let key = Self.firstNonEmpty(env["GEMINI_API_KEY"], env["GOOGLE_API_KEY"]) {
      let apiModels = fetchGeminiAPIModels(apiKey: key)
      if !apiModels.isEmpty {
        return ["ok": true, "source": "api", "models": apiModels]
      }
    }

    return ["ok": false, "source": "none", "models": []]
  }

  /// Staged ACP `initialize` (wait for id 1) -> `session/new` (wait for id 2) model discovery.
  private func probeACPModels(executable: String, args: [String], env: [String: String], timeout: TimeInterval) -> [[String: Any]] {
    guard let tmp = makeProbeTempDir() else { return [] }
    defer { try? FileManager.default.removeItem(at: tmp) }

    let initReq: [String: Any] = [
      "jsonrpc": "2.0",
      "id": 1,
      "method": "initialize",
      "params": [
        "protocolVersion": 1,
        "clientCapabilities": [:],
        "clientInfo": ["name": "vidagent", "version": "1.0.0"]
      ]
    ]
    let sessionReq: [String: Any] = [
      "jsonrpc": "2.0",
      "id": 2,
      "method": "session/new",
      "params": [
        "cwd": tmp.path,
        "mcpServers": []
      ]
    ]

    let stages: [ProbeStage] = [
      ProbeStage(send: [initReq], waitFor: { Self.isJSONRPCResponse($0, id: 1) }),
      ProbeStage(send: [sessionReq], waitFor: { Self.isJSONRPCResponse($0, id: 2) })
    ]

    let responses = runStagedJSONProbe(
      executable: executable,
      args: args,
      cwd: tmp,
      env: env,
      stages: stages,
      timeout: timeout
    )

    guard let sessResp = responses.first(where: { Self.isJSONRPCResponse($0, id: 2) }),
          let result = sessResp["result"] as? [String: Any] else {
      return []
    }

    var models: [[String: Any]] = []
    if let configOptions = result["configOptions"] as? [[String: Any]] {
      for opt in configOptions {
        let id = (opt["id"] as? String) ?? ""
        let cat = (opt["category"] as? String) ?? ""
        guard id == "model" || cat == "model" else { continue }
        let currentVal = opt["currentValue"] as? String
        if let rawOpts = opt["options"] as? [[String: Any]] {
          for entry in rawOpts {
            if let grouped = entry["options"] as? [[String: Any]] {
              for g in grouped {
                if let v = g["value"] as? String, !v.isEmpty {
                  models.append([
                    "id": v,
                    "label": (g["name"] as? String) ?? Self.prettifyModelSlug(v),
                    "isDefault": v == currentVal,
                    "defaultEffort": "",
                    "efforts": []
                  ])
                }
              }
            } else if let v = entry["value"] as? String, !v.isEmpty {
              models.append([
                "id": v,
                "label": (entry["name"] as? String) ?? Self.prettifyModelSlug(v),
                "isDefault": v == currentVal,
                "defaultEffort": "",
                "efforts": []
              ])
            }
          }
        }
      }
    }

    if models.isEmpty, let mObj = result["models"] as? [String: Any],
       let avail = mObj["availableModels"] as? [[String: Any]] {
      let currentID = mObj["currentModelId"] as? String
      for m in avail {
        let slug = (m["modelId"] as? String) ?? (m["id"] as? String) ?? ""
        guard !slug.isEmpty else { continue }
        models.append([
          "id": slug,
          "label": (m["name"] as? String) ?? Self.prettifyModelSlug(slug),
          "isDefault": slug == currentID,
          "defaultEffort": "",
          "efforts": []
        ])
      }
    }

    return models
  }

  private struct ProbeStage {
    let send: [[String: Any]]
    let waitFor: ([String: Any]) -> Bool
  }

  /// Tracked, bounded, staged stdio JSON probe: waits for process exit before removing temp dir, enforces memory caps,
  /// flushes final unterminated JSON lines on EOF, and registers the process for `cancelAll()`.
  private func runStagedJSONProbe(
    executable: String,
    args: [String],
    cwd: URL? = nil,
    env: [String: String],
    stages: [ProbeStage],
    timeout: TimeInterval
  ) -> [[String: Any]] {
    guard !stages.isEmpty else { return [] }
    let probeID = "probe-\(UUID().uuidString)"
    let probeDir = cwd ?? makeProbeTempDir()
    let ownsDir = (cwd == nil)

    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: executable)
    proc.arguments = args
    proc.environment = env
    if let probeDir { proc.currentDirectoryURL = probeDir }

    let outPipe = Pipe()
    let errPipe = Pipe()
    let inPipe = Pipe()
    proc.standardOutput = outPipe
    proc.standardError = errPipe
    proc.standardInput = inPipe

    lock.lock()
    activeProcesses[probeID] = proc
    lock.unlock()

    defer {
      outPipe.fileHandleForReading.readabilityHandler = nil
      errPipe.fileHandleForReading.readabilityHandler = nil
      try? inPipe.fileHandleForWriting.close()
      if proc.isRunning {
        let pid = proc.processIdentifier
        proc.terminate()
        let exitWait = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
          proc.waitUntilExit()
          exitWait.signal()
        }
        if exitWait.wait(timeout: .now() + 0.5) == .timedOut, proc.isRunning, pid > 0 {
          kill(pid, SIGKILL)
          _ = exitWait.wait(timeout: .now() + 0.3)
        }
      }
      try? outPipe.fileHandleForReading.close()
      try? errPipe.fileHandleForReading.close()
      lock.lock()
      activeProcesses.removeValue(forKey: probeID)
      lock.unlock()
      if ownsDir, let probeDir { try? FileManager.default.removeItem(at: probeDir) }
    }

    let ioQueue = DispatchQueue(label: "com.vidagent.localai.probe.\(probeID)")
    let stageSem = DispatchSemaphore(value: 0)
    var buf = Data()
    var collected: [[String: Any]] = []
    var currentStageIndex = 0
    var eofReached = false
    var stageSignalled = false

    func signalStage() {
      if !stageSignalled {
        stageSignalled = true
        stageSem.signal()
      }
    }

    func handleJSONLine(_ lineData: Data) {
      guard collected.count < Self.maxProbeJSONObjects else { return }
      guard let obj = (try? JSONSerialization.jsonObject(with: lineData)) as? [String: Any] else { return }
      collected.append(obj)
      if currentStageIndex < stages.count, stages[currentStageIndex].waitFor(obj) {
        signalStage()
      }
    }

    outPipe.fileHandleForReading.readabilityHandler = { handle in
      let chunk = handle.availableData
      if chunk.isEmpty {
        handle.readabilityHandler = nil
        ioQueue.async {
          if !buf.isEmpty {
            let rem = buf
            buf.removeAll()
            handleJSONLine(rem)
          }
          eofReached = true
          signalStage()
        }
        return
      }
      ioQueue.async {
        if buf.count + chunk.count > Self.maxProbeBufferBytes {
          buf.removeAll()
          eofReached = true
          signalStage()
          return
        }
        buf.append(chunk)
        while let nl = buf.firstIndex(of: 0x0A) {
          let lineData = Data(buf[..<nl])
          buf.removeSubrange(...nl)
          handleJSONLine(lineData)
        }
      }
    }
    errPipe.fileHandleForReading.readabilityHandler = { handle in
      let chunk = handle.availableData
      if chunk.isEmpty { handle.readabilityHandler = nil }
    }

    do {
      try proc.run()
    } catch {
      return []
    }

    let deadline = Date().addingTimeInterval(timeout)
    for (idx, stage) in stages.enumerated() {
      let alreadyDone: Bool = ioQueue.sync {
        currentStageIndex = idx
        if collected.contains(where: stage.waitFor) { return true }
        stageSignalled = false
        return eofReached
      }
      if alreadyDone { continue }

      for msg in stage.send {
        if var data = try? JSONSerialization.data(withJSONObject: msg) {
          data.append(0x0A)
          do {
            try inPipe.fileHandleForWriting.write(contentsOf: data)
          } catch {
            return ioQueue.sync { collected }
          }
        }
      }

      let remaining = deadline.timeIntervalSinceNow
      if remaining <= 0 { break }
      if stageSem.wait(timeout: .now() + remaining) == .timedOut { break }
      if ioQueue.sync(execute: { eofReached }) { break }
    }

    return ioQueue.sync { collected }
  }

  private func fetchOpenAICompatibleModels(urlString: String, bearer: String, filterPrefix: [String]) -> [[String: Any]] {
    guard let url = URL(string: urlString) else { return [] }
    var req = URLRequest(url: url, timeoutInterval: 8)
    req.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
    guard let data = syncHTTPGet(req),
          let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let items = root["data"] as? [[String: Any]] else {
      return []
    }
    return items.compactMap { item in
      guard let id = item["id"] as? String, !id.isEmpty else { return nil }
      let lower = id.lowercased()
      guard filterPrefix.contains(where: { lower.hasPrefix($0) }) else { return nil }
      if lower.contains("embed") || lower.contains("whisper") || lower.contains("tts") || lower.contains("dall-e") || lower.contains("moderation") || lower.contains("realtime") || lower.contains("audio") || lower.contains("transcribe") || lower.contains("image") {
        return nil
      }
      return ["id": id, "label": Self.prettifyModelSlug(id), "isDefault": false, "defaultEffort": "", "efforts": []]
    }
  }

  private func fetchAnthropicModels(apiKey: String) -> [[String: Any]] {
    guard let url = URL(string: "https://api.anthropic.com/v1/models?limit=50") else { return [] }
    var req = URLRequest(url: url, timeoutInterval: 8)
    req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
    req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
    guard let data = syncHTTPGet(req),
          let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let items = root["data"] as? [[String: Any]] else {
      return []
    }
    return items.compactMap { item in
      guard let id = item["id"] as? String, !id.isEmpty else { return nil }
      let label = (item["display_name"] as? String) ?? Self.prettifyModelSlug(id)
      return ["id": id, "label": label, "isDefault": false, "defaultEffort": "high", "efforts": ["low", "medium", "high", "xhigh"]]
    }
  }

  private func fetchGeminiAPIModels(apiKey: String) -> [[String: Any]] {
    guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models?pageSize=100") else { return [] }
    var req = URLRequest(url: url, timeoutInterval: 8)
    req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
    guard let data = syncHTTPGet(req),
          let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let items = root["models"] as? [[String: Any]] else {
      return []
    }
    return items.compactMap { item in
      guard let fullName = item["name"] as? String else { return nil }
      let slug = fullName.hasPrefix("models/") ? String(fullName.dropFirst("models/".count)) : fullName
      guard slug.lowercased().hasPrefix("gemini-") else { return nil }
      if let methods = item["supportedGenerationMethods"] as? [String], !methods.contains("generateContent") { return nil }
      let label = (item["displayName"] as? String) ?? Self.prettifyModelSlug(slug)
      return ["id": slug, "label": label, "isDefault": false, "defaultEffort": "", "efforts": []]
    }
  }

  private func syncHTTPGet(_ req: URLRequest) -> Data? {
    let cfg = URLSessionConfiguration.ephemeral
    cfg.urlCache = nil
    let delegate = NoRedirectSessionDelegate()
    let session = URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
    let sem = DispatchSemaphore(value: 0)
    let dataLock = NSLock()
    var outData: Data?
    let task = session.dataTask(with: req) { data, resp, _ in
      if (resp as? HTTPURLResponse)?.statusCode == 200 {
        dataLock.lock()
        outData = data
        dataLock.unlock()
      }
      sem.signal()
    }
    task.resume()
    _ = sem.wait(timeout: .now() + 8.5)
    session.invalidateAndCancel()
    dataLock.lock()
    let result = outData
    dataLock.unlock()
    return result
  }

  // MARK: - Sign In (Official OAuth Browser Flow or Keychain API Key)

  @objc func signInProvider(_ providerID: NSString, apiKey: NSString?, onOutput: @escaping (NSString) -> Void, onDone: @escaping (NSDictionary) -> Void) -> NSString {
    let pid = providerID as String
    let runID = "auth-\(UUID().uuidString)"
    guard Self.allowedProviders.contains(pid) else {
      DispatchQueue.main.async { onDone(["ok": false, "error": "Unknown provider: \(pid)"] as NSDictionary) }
      return runID as NSString
    }

    if let rawKey = apiKey as String? {
      let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
      if !key.isEmpty {
        // Reject embedded CR/LF/control characters so API keys can never inject HTTP headers
        guard !key.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
          DispatchQueue.main.async { onDone(["ok": false, "error": "API key contains invalid characters."] as NSDictionary) }
          return runID as NSString
        }
        let saved = saveAPIKey(key, for: pid)
        queue.async { [weak self] in
          guard let self else { return }
          let status = self.detectSingle(pid, env: self.resolvedEnvironment())
          DispatchQueue.main.async {
            onDone([
              "ok": saved,
              "error": saved ? "" : "Could not save API key to Keychain.",
              "status": status
            ] as NSDictionary)
          }
        }
        return runID as NSString
      }
    }

    queue.async { [weak self] in
      guard let self else { return }
      let env = self.resolvedEnvironment()
      let resolution = self.resolveBinary(pid: pid, env: env)
      guard let binInfo = resolution.binary else {
        let msg = resolution.error ?? "Install the CLI first before signing in."
        DispatchQueue.main.async { onDone(["ok": false, "error": msg] as NSDictionary) }
        return
      }

      if pid == "gemini" && binInfo.name == "agy" {
        let already = self.detectSingle(pid, env: env)
        if (already["signedIn"] as? Bool) == true {
          DispatchQueue.main.async {
            onOutput("Signed in using your Antigravity account." as NSString)
            onDone(["ok": true, "error": "", "status": already] as NSDictionary)
          }
          return
        }
        // Antigravity shares login with Antigravity.app or authenticates on first interactive `agy` launch.
        let appURL = URL(fileURLWithPath: "/Applications/Antigravity.app")
        if FileManager.default.fileExists(atPath: appURL.path) {
          DispatchQueue.main.async {
            onOutput("Opening Antigravity to sign in with your Google account, then click Refresh All…" as NSString)
            NSWorkspace.shared.open(appURL)
            onDone([
              "ok": false,
              "error": "Sign in inside Antigravity, then click Refresh All (or paste a Gemini API key below).",
              "status": already
            ] as NSDictionary)
          }
          return
        }
      }

      let args: [String]
      switch pid {
      case "claude", "gemini": args = ["auth", "login"]
      case "codex", "grok": args = ["login"]
      default: args = ["login"]
      }

      var didOpenAuthURL = false
      var cliOpenedBrowser = false
      var lastSignInFailureLine = ""
      let handleLine: (String) -> Void = { raw in
        let clean = self.stripANSI(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let lower = clean.lowercased()
        if lower.contains("opening browser")
            || lower.contains("browser didn't open")
            || lower.contains("browser did not open")
            || lower.contains("browser should open")
            || lower.contains("starting local login server") {
          cliOpenedBrowser = true
        }
        if lower.contains("couldn't log in")
            || lower.contains("wasn't accepted")
            || lower.contains("invalid code")
            || lower.contains("failed")
            || lower.contains("error") {
          lastSignInFailureLine = clean
        }
        if !cliOpenedBrowser && !didOpenAuthURL, let url = self.extractAuthURL(from: clean, provider: pid) {
          didOpenAuthURL = true
          DispatchQueue.main.async { NSWorkspace.shared.open(url) }
        }
        DispatchQueue.main.async { onOutput(clean as NSString) }
      }

      DispatchQueue.main.async { onOutput("Opening sign-in in your browser…" as NSString) }
      let result = self.runStreamingProcess(
        runID: runID,
        executable: binInfo.path,
        args: args,
        cwd: nil,
        env: env,
        stdinData: nil,
        keepStdinOpen: true,
        flushPromptWithoutNewline: true,
        timeout: 600,
        onLine: handleLine
      )
      let refreshed = self.detectSingle(pid, env: self.resolvedEnvironment())
      let signedIn = (refreshed["signedIn"] as? Bool) ?? false
      let ok = !result.cancelled && (result.exitCode == 0 || signedIn)
      let errMsg: String
      if ok {
        errMsg = ""
      } else if result.cancelled {
        errMsg = "Sign-in cancelled."
      } else if !lastSignInFailureLine.isEmpty {
        errMsg = lastSignInFailureLine
      } else if !result.lastError.isEmpty {
        errMsg = result.lastError
      } else {
        errMsg = "Sign-in didn't complete (exit \(result.exitCode))."
      }
      DispatchQueue.main.async {
        onDone(["ok": ok, "error": errMsg, "status": refreshed] as NSDictionary)
      }
    }
    return runID as NSString
  }

  /// Sends a single-line interactive sign-in response (e.g. an OAuth paste-back code) to an active `auth-*` process.
  /// Non-blocking pipe FD ensures this can never stall the caller or `stdinLock`.
  @objc func sendSignInInput(_ runID: NSString, text: NSString) -> Bool {
    let key = runID as String
    guard key.hasPrefix("auth-") else { return false }
    let trimmed = (text as String).trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return false }
    guard !trimmed.unicodeScalars.contains(where: { s in
      s.value < 0x20 || s.value == 0x7F || (s.value >= 0x80 && s.value <= 0x9F) || s.value == 0x2028 || s.value == 0x2029
    }) else { return false }
    guard let payload = (trimmed + "\n").data(using: .utf8), payload.count <= 4096 else { return false }

    stdinLock.lock()
    defer { stdinLock.unlock() }
    guard let handle = activeStdinHandles[key] else { return false }
    do {
      try handle.write(contentsOf: payload)
      return true
    } catch {
      return false
    }
  }

  @objc func clearAPIKey(_ providerID: NSString, onDone: @escaping (NSDictionary) -> Void) {
    let pid = providerID as String
    guard Self.allowedProviders.contains(pid) else {
      DispatchQueue.main.async { onDone(["ok": false, "error": "Unknown provider"] as NSDictionary) }
      return
    }
    deleteAPIKey(for: pid)
    queue.async { [weak self] in
      guard let self else { return }
      let status = self.detectSingle(pid, env: self.resolvedEnvironment())
      DispatchQueue.main.async { onDone(["ok": true, "status": status] as NSDictionary) }
    }
  }

  // MARK: - Running a Prompt (Streamed), with the Local Timeline Bridge

  @objc func runPrompt(_ request: NSDictionary, onEvent: @escaping (NSDictionary) -> Void, onDone: @escaping (NSDictionary) -> Void) -> NSString {
    let runID = "run-\(UUID().uuidString)"
    let pid = (request["provider"] as? String) ?? ""
    let prompt = (request["prompt"] as? String) ?? ""
    let systemPrompt = (request["systemPrompt"] as? String) ?? ""
    let rawModel = (request["model"] as? String) ?? ""
    let rawEffort = (request["effort"] as? String) ?? ""
    let rawSession = (request["sessionId"] as? String) ?? ""
    let rawWorkKey = (request["workKey"] as? String) ?? ""
    let bridgePort = (request["bridgePort"] as? Int) ?? 0
    let bridgeToken = (request["bridgeToken"] as? String) ?? ""

    guard Self.allowedProviders.contains(pid), !prompt.isEmpty else {
      DispatchQueue.main.async { onDone(["ok": false, "error": "Invalid prompt request."] as NSDictionary) }
      return runID as NSString
    }

    let model = Self.sanitizeIdentifier(rawModel, allowColonOrSlash: true, maxLen: 96)
    let effort = Self.allowedEfforts.contains(rawEffort.lowercased()) ? rawEffort.lowercased() : ""
    let resumeSession = Self.sanitizeIdentifier(rawSession, allowColonOrSlash: false, maxLen: 128)
    let workKey = Self.sanitizeIdentifier(rawWorkKey, allowColonOrSlash: false, maxLen: 64)

    queue.async { [weak self] in
      guard let self else { return }
      var env = self.resolvedEnvironment()
      self.injectStoredAPIKey(for: pid, into: &env)

      let resolution = self.resolveBinary(pid: pid, env: env)
      guard let binInfo = resolution.binary else {
        let msg = resolution.error ?? "CLI not installed. Open Connections to install it."
        DispatchQueue.main.async { onDone(["ok": false, "error": msg] as NSDictionary) }
        return
      }

      guard let sessionDirs = self.makePrivateSessionDirs(runID: runID, workKey: workKey) else {
        DispatchQueue.main.async { onDone(["ok": false, "error": "Could not create temporary session directory."] as NSDictionary) }
        return
      }
      defer { self.cleanupTempDir(runID: runID) }

      let bridgeHelperPath = self.mcpBridgeExecutablePath()
      var bridgeFilePath: String?
      if bridgePort > 0, !bridgeToken.isEmpty, bridgeHelperPath != nil {
        let bf = sessionDirs.secrets.appendingPathComponent("bridge.json")
        guard let data = try? JSONSerialization.data(withJSONObject: ["port": bridgePort, "token": bridgeToken]),
              FileManager.default.createFile(atPath: bf.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
          DispatchQueue.main.async { onDone(["ok": false, "error": "Could not write local bridge configuration."] as NSDictionary) }
          return
        }
        bridgeFilePath = bf.path
        env["VIDAGENT_BRIDGE_FILE"] = bf.path
      }

      let combinedPrompt = systemPrompt.isEmpty
        ? prompt
        : "\(systemPrompt)\n\n---\nUser request:\n\(prompt)"

      guard let launch = self.buildLaunchSpec(
        provider: pid,
        bin: binInfo.path,
        binName: binInfo.name,
        prompt: prompt,
        systemPrompt: systemPrompt,
        combinedPrompt: combinedPrompt,
        model: model,
        effort: effort,
        resumeSession: resumeSession,
        workDir: sessionDirs.work,
        secretDir: sessionDirs.secrets,
        bridgeHelperPath: bridgeHelperPath,
        bridgeFilePath: bridgeFilePath
      ) else {
        DispatchQueue.main.async { onDone(["ok": false, "error": "Could not prepare provider launch configuration."] as NSDictionary) }
        return
      }

      var streamedText = ""
      var latestSessionID = resumeSession
      var sawStructuredDelta = false
      var plainBuffer = ""

      let emit: ([String: Any]) -> Void = { payload in
        DispatchQueue.main.async { onEvent(payload as NSDictionary) }
      }

      let processResult = self.runStreamingProcess(
        runID: runID,
        executable: launch.executable,
        args: launch.args,
        cwd: sessionDirs.work,
        env: env,
        stdinData: launch.stdinData,
        onLine: { rawLine in
          let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
          guard !line.isEmpty else { return }

          if let data = line.data(using: .utf8),
             let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            let parsed = self.parseStreamEvent(provider: pid, json: json)
            if let sid = parsed.sessionId {
              let safeSID = Self.sanitizeIdentifier(sid, allowColonOrSlash: false, maxLen: 128)
              if !safeSID.isEmpty {
                latestSessionID = safeSID
                emit(["type": "session", "sessionId": safeSID])
              }
            }
            if let status = parsed.status, !status.isEmpty {
              emit(["type": "status", "text": status])
            }
            if let toolName = parsed.toolName {
              emit(["type": "tool", "name": toolName, "state": parsed.toolState ?? "running"])
            }
            if let delta = parsed.delta, !delta.isEmpty {
              sawStructuredDelta = true
              streamedText += delta
              emit(["type": "delta", "text": delta])
            } else if let finalText = parsed.finalText, !finalText.isEmpty, !sawStructuredDelta {
              streamedText = finalText
              emit(["type": "replace", "text": finalText])
            }
          } else {
            let clean = self.stripANSI(line)
            guard !clean.isEmpty else { return }
            if !sawStructuredDelta {
              plainBuffer += (plainBuffer.isEmpty ? "" : "\n") + clean
            }
          }
        }
      )

      if streamedText.isEmpty && !plainBuffer.isEmpty {
        streamedText = plainBuffer
        emit(["type": "replace", "text": streamedText])
      }

      let ok = processResult.exitCode == 0 && !processResult.cancelled
      let errMsg: String
      if ok {
        errMsg = ""
      } else if processResult.cancelled {
        errMsg = "Stopped."
      } else if !processResult.lastError.isEmpty {
        errMsg = processResult.lastError
      } else {
        errMsg = "Provider exited with code \(processResult.exitCode)."
      }

      DispatchQueue.main.async {
        onDone([
          "ok": ok,
          "cancelled": processResult.cancelled,
          "text": streamedText,
          "sessionId": latestSessionID,
          "error": errMsg
        ] as NSDictionary)
      }
    }

    return runID as NSString
  }

  @objc func cancelRun(_ runID: NSString) {
    let key = runID as String
    lock.lock()
    cancelledRunIDs.insert(key)
    let proc = activeProcesses[key]
    stdinLock.lock()
    let stdinHandle = activeStdinHandles.removeValue(forKey: key)
    try? stdinHandle?.close()
    stdinLock.unlock()
    lock.unlock()
    guard let proc, proc.isRunning else { return }
    let pid = proc.processIdentifier
    proc.interrupt()
    queue.asyncAfter(deadline: .now() + 0.5) {
      if proc.isRunning { proc.terminate() }
    }
    queue.asyncAfter(deadline: .now() + 1.5) {
      if proc.isRunning, pid > 0 { kill(pid, SIGKILL) }
    }
  }

  @objc func cancelAll() {
    lock.lock()
    let procs = Array(activeProcesses.values)
    let dirs = Array(tempDirs.values)
    for k in activeProcesses.keys { cancelledRunIDs.insert(k) }
    activeProcesses.removeAll()
    tempDirs.removeAll()
    stdinLock.lock()
    let stdinHandles = Array(activeStdinHandles.values)
    activeStdinHandles.removeAll()
    for h in stdinHandles { try? h.close() }
    stdinLock.unlock()
    lock.unlock()
    for p in procs where p.isRunning {
      let pid = p.processIdentifier
      p.terminate()
      if pid > 0 {
        queue.asyncAfter(deadline: .now() + 0.8) {
          if p.isRunning { kill(pid, SIGKILL) }
        }
      }
    }
    for d in dirs { try? FileManager.default.removeItem(at: d) }
  }

  // MARK: - Provider Launch Specs (Hardened + Effort Support)

  private struct LaunchSpec {
    let executable: String
    let args: [String]
    let stdinData: Data?
  }

  private func buildLaunchSpec(
    provider: String,
    bin: String,
    binName: String,
    prompt: String,
    systemPrompt: String,
    combinedPrompt: String,
    model: String,
    effort: String,
    resumeSession: String,
    workDir: URL,
    secretDir: URL,
    bridgeHelperPath: String?,
    bridgeFilePath: String?
  ) -> LaunchSpec? {
    let serverEnv: [String: String] = bridgeFilePath.map { ["VIDAGENT_BRIDGE_FILE": $0] } ?? [:]

    switch provider {
    case "claude":
      var args = [
        "--output-format", "stream-json",
        "--verbose",
        "--include-partial-messages",
        "--permission-mode", "dontAsk",
        "--disallowedTools", "Bash,Read,Edit,Write,Glob,Grep,WebFetch,WebSearch,NotebookEdit,Agent"
      ]
      if !systemPrompt.isEmpty {
        args += ["--append-system-prompt", systemPrompt]
      }
      if !model.isEmpty && model != "default" {
        args += ["--model", model]
      }
      if !effort.isEmpty {
        args += ["--effort", effort]
      }
      if !resumeSession.isEmpty {
        args += ["--resume", resumeSession]
      }
      if let helper = bridgeHelperPath, bridgeFilePath != nil {
        let mcpConfig: [String: Any] = [
          "mcpServers": [
            "vidagent": [
              "command": helper,
              "args": [],
              "env": serverEnv
            ]
          ]
        ]
        let cfgURL = secretDir.appendingPathComponent("claude-mcp.json")
        guard let data = try? JSONSerialization.data(withJSONObject: mcpConfig),
              FileManager.default.createFile(atPath: cfgURL.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
          return nil
        }
        args += [
          "--mcp-config", cfgURL.path,
          "--strict-mcp-config",
          "--allowedTools", "mcp__vidagent__*"
        ]
      }
      args += ["-p", "--", prompt]
      return LaunchSpec(executable: bin, args: args, stdinData: nil)

    case "codex":
      var args = [
        "exec",
        "--json",
        "--skip-git-repo-check",
        "--sandbox", "read-only",
        "-c", "approval_policy=\"never\""
      ]
      if !model.isEmpty && model != "default" {
        args += ["--model", model]
      }
      if !effort.isEmpty {
        args += ["-c", "model_reasoning_effort=\(tomlQuote(effort))"]
      }
      if let helper = bridgeHelperPath, let bf = bridgeFilePath {
        args += [
          "-c", "mcp_servers.vidagent.command=\(tomlQuote(helper))",
          "-c", "mcp_servers.vidagent.args=[]",
          "-c", "mcp_servers.vidagent.env.VIDAGENT_BRIDGE_FILE=\(tomlQuote(bf))"
        ]
      }
      args += ["--", combinedPrompt]
      return LaunchSpec(executable: bin, args: args, stdinData: nil)

    case "grok":
      if let helper = bridgeHelperPath, bridgeFilePath != nil {
        let mcpConfig: [String: Any] = [
          "mcpServers": [
            "vidagent": [
              "command": helper,
              "args": [],
              "env": serverEnv
            ]
          ]
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: mcpConfig) else { return nil }
        guard FileManager.default.createFile(atPath: workDir.appendingPathComponent(".mcp.json").path, contents: data, attributes: [.posixPermissions: 0o600]) else {
          return nil
        }
        let grokDir = workDir.appendingPathComponent(".grok")
        try? FileManager.default.createDirectory(at: grokDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        _ = FileManager.default.createFile(atPath: grokDir.appendingPathComponent("mcp.json").path, contents: data, attributes: [.posixPermissions: 0o600])
      }
      var args = [
        "--no-auto-update",
        "--output-format", "streaming-json",
        "--sandbox", "read-only",
        "--deny", "Bash(*)",
        "--deny", "Write(*)",
        "--deny", "Edit(*)",
        "--deny", "Read(*)"
      ]
      if !model.isEmpty && model != "default" {
        args += ["--model", model]
      }
      args += ["-p", combinedPrompt]
      return LaunchSpec(executable: bin, args: args, stdinData: nil)

    case "gemini":
      if binName == "agy" {
        if let helper = bridgeHelperPath, bridgeFilePath != nil {
          let pluginDir = workDir.appendingPathComponent(".agents/plugins/vidagent", isDirectory: true)
          try? FileManager.default.createDirectory(at: pluginDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
          let pluginMeta: [String: Any] = [
            "name": "vidagent",
            "version": "1.0.0",
            "description": "VidAgent timeline editor MCP bridge"
          ]
          let mcpConfig: [String: Any] = [
            "mcpServers": [
              "vidagent": [
                "command": helper,
                "args": [],
                "env": serverEnv
              ]
            ]
          ]
          guard let metaData = try? JSONSerialization.data(withJSONObject: pluginMeta),
                let mcpData = try? JSONSerialization.data(withJSONObject: mcpConfig),
                FileManager.default.createFile(atPath: pluginDir.appendingPathComponent("plugin.json").path, contents: metaData, attributes: [.posixPermissions: 0o600]),
                FileManager.default.createFile(atPath: pluginDir.appendingPathComponent("mcp_config.json").path, contents: mcpData, attributes: [.posixPermissions: 0o600]) else {
            return nil
          }
        }
        var args = [
          "--output-format", "stream-json",
          "--sandbox",
          "--disable-slash-commands"
        ]
        if !model.isEmpty && model != "default" {
          args += ["--model", model]
        }
        if !effort.isEmpty {
          args += ["--effort", effort]
        }
        if !resumeSession.isEmpty {
          args += ["--conversation", resumeSession]
        }
        args += ["-p", combinedPrompt]
        return LaunchSpec(executable: bin, args: args, stdinData: nil)
      }

      if let helper = bridgeHelperPath, bridgeFilePath != nil {
        let geminiDir = workDir.appendingPathComponent(".gemini")
        try? FileManager.default.createDirectory(at: geminiDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let settings: [String: Any] = [
          "mcpServers": [
            "vidagent": [
              "command": helper,
              "args": [],
              "env": serverEnv,
              "trust": true
            ]
          ],
          "tools": [
            "exclude": ["run_shell_command", "write_file", "replace", "read_file", "glob", "grep", "web_fetch"]
          ]
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: settings),
              FileManager.default.createFile(atPath: geminiDir.appendingPathComponent("settings.json").path, contents: data, attributes: [.posixPermissions: 0o600]) else {
          return nil
        }
      }
      var args = ["--output-format", "stream-json", "--allowed-mcp-server-names", "vidagent"]
      if !model.isEmpty && model != "default" {
        args += ["-m", model]
      }
      args += ["-p", combinedPrompt]
      return LaunchSpec(executable: bin, args: args, stdinData: nil)

    default:
      return nil
    }
  }

  // MARK: - Unified Streaming JSON Event Parser

  private struct ParsedEvent {
    var delta: String?
    var finalText: String?
    var toolName: String?
    var toolState: String?
    var sessionId: String?
    var status: String?
  }

  private func parseStreamEvent(provider: String, json: [String: Any]) -> ParsedEvent {
    var out = ParsedEvent()
    if let sid = (json["session_id"] as? String)
        ?? (json["thread_id"] as? String)
        ?? (json["sessionId"] as? String)
        ?? (json["conversation_id"] as? String) {
      out.sessionId = sid
    }

    // Antigravity CLI (`agy --output-format stream-json`) envelope: `event` = init | step_update | result
    if let agyEvent = json["event"] as? String {
      if agyEvent == "step_update", let step = json["step_update"] as? [String: Any] {
        if let cid = step["conversation_id"] as? String, !cid.isEmpty { out.sessionId = cid }
        let stepType = (step["step_type"] as? String) ?? ""
        if stepType == "agent_response", let delta = step["text_delta"] as? String, !delta.isEmpty {
          out.delta = delta
        } else if stepType == "tool" {
          let rawName = (step["tool_name"] as? String)
            ?? ((step["tool_info"] as? [String: Any])?["name"] as? String)
            ?? "timeline"
          out.toolName = cleanToolName(rawName)
          let state = (step["state"] as? String)?.uppercased() ?? ""
          out.toolState = (state == "DONE") ? "done" : "running"
        }
        return out
      }
      if agyEvent == "result", let res = json["result"] as? [String: Any] {
        if let cid = res["conversation_id"] as? String, !cid.isEmpty { out.sessionId = cid }
        if let resp = res["response"] as? String, !resp.isEmpty { out.finalText = resp }
        return out
      }
      if agyEvent == "init" { return out }
    }

    let type = (json["type"] as? String) ?? ""

    if type == "stream_event", let ev = json["event"] as? [String: Any] {
      let evType = (ev["type"] as? String) ?? ""
      if evType == "content_block_delta", let delta = ev["delta"] as? [String: Any], let text = delta["text"] as? String {
        out.delta = text
      } else if evType == "content_block_start", let cb = ev["content_block"] as? [String: Any], (cb["type"] as? String) == "tool_use" {
        out.toolName = cleanToolName(cb["name"] as? String ?? "tool")
        out.toolState = "running"
      }
      return out
    }

    if type == "assistant", let msg = json["message"] as? [String: Any], let content = msg["content"] as? [[String: Any]] {
      var pieces: [String] = []
      for item in content {
        let itemType = item["type"] as? String ?? ""
        if itemType == "text", let t = item["text"] as? String {
          pieces.append(t)
        } else if itemType == "tool_use", let name = item["name"] as? String {
          out.toolName = cleanToolName(name)
          out.toolState = "running"
        }
      }
      if !pieces.isEmpty { out.finalText = pieces.joined(separator: "\n") }
      return out
    }

    if type == "result", let result = json["result"] as? String {
      out.finalText = result
      return out
    }

    if type == "item.completed" || type == "item.started", let item = json["item"] as? [String: Any] {
      let itemType = (item["type"] as? String) ?? ""
      if itemType == "agent_message", let text = item["text"] as? String {
        out.delta = text
      } else if itemType == "mcp_tool_call" || itemType == "tool_call" {
        let rawName = (item["tool"] as? String) ?? (item["name"] as? String) ?? "timeline"
        out.toolName = cleanToolName(rawName)
        out.toolState = type == "item.completed" ? "done" : "running"
      }
      return out
    }

    if type == "response.output_text.delta" || type == "text_delta" || type == "delta",
       let delta = (json["delta"] as? String) ?? (json["text"] as? String) {
      out.delta = delta
      return out
    }

    if type == "message" {
      let role = (json["role"] as? String) ?? ""
      if role == "assistant" || role == "model" {
        if let content = json["content"] as? String {
          if (json["delta"] as? Bool) == true {
            out.delta = content
          } else {
            out.finalText = content
          }
        }
      }
      return out
    }

    if type == "tool_use" || type == "tool_call" {
      let rawName = (json["tool_name"] as? String) ?? (json["name"] as? String) ?? "timeline"
      out.toolName = cleanToolName(rawName)
      out.toolState = "running"
      return out
    }

    if type == "tool_result" {
      if let rawName = (json["tool_name"] as? String) ?? (json["name"] as? String) {
        out.toolName = cleanToolName(rawName)
        out.toolState = "done"
      }
      return out
    }

    if let text = (json["response"] as? String) ?? (json["text"] as? String) ?? (json["output"] as? String), !text.isEmpty {
      out.finalText = text
    }
    return out
  }

  private func cleanToolName(_ raw: String) -> String {
    for prefix in ["mcp__vidagent__", "mcp_vidagent_", "vidagent.", "vidagent:"] {
      if raw.hasPrefix(prefix) {
        return String(raw.dropFirst(prefix.count))
      }
    }
    return raw
  }

  // MARK: - Race-Free, UTF-8-Safe Streaming Process Runner

  private struct RunResult {
    let exitCode: Int32
    let cancelled: Bool
    let lastError: String
  }

  private func runStreamingProcess(
    runID: String,
    executable: String,
    args: [String],
    cwd: URL?,
    env: [String: String],
    stdinData: Data?,
    keepStdinOpen: Bool = false,
    flushPromptWithoutNewline: Bool = false,
    timeout: TimeInterval? = nil,
    onLine: @escaping (String) -> Void
  ) -> RunResult {
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: executable)
    proc.arguments = args
    proc.environment = env
    if let cwd { proc.currentDirectoryURL = cwd }

    let outPipe = Pipe()
    let errPipe = Pipe()
    let inPipe = Pipe()
    proc.standardOutput = outPipe
    proc.standardError = errPipe
    proc.standardInput = inPipe

    if keepStdinOpen {
      let fd = inPipe.fileHandleForWriting.fileDescriptor
      let flags = fcntl(fd, F_GETFL)
      if flags >= 0 { _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK) }
    }

    // Strict lock ordering: always `lock` -> `stdinLock` to prevent races with `cancelRun`/`cancelAll`.
    lock.lock()
    if cancelledRunIDs.contains(runID) {
      cancelledRunIDs.remove(runID)
      lock.unlock()
      try? inPipe.fileHandleForWriting.close()
      return RunResult(exitCode: -1, cancelled: true, lastError: "Cancelled.")
    }
    activeProcesses[runID] = proc
    if keepStdinOpen {
      stdinLock.lock()
      activeStdinHandles[runID] = inPipe.fileHandleForWriting
      stdinLock.unlock()
    }
    lock.unlock()

    var timeoutWork: DispatchWorkItem?
    defer {
      timeoutWork?.cancel()
      timeoutWork = nil
      lock.lock()
      activeProcesses.removeValue(forKey: runID)
      cancelledRunIDs.remove(runID)
      stdinLock.lock()
      let stdinHandle = activeStdinHandles.removeValue(forKey: runID)
      try? stdinHandle?.close()
      stdinLock.unlock()
      lock.unlock()
    }

    let ioQueue = DispatchQueue(label: "com.vidagent.localai.io.\(runID)")
    let pipeGroup = DispatchGroup()
    var outBuf = Data()
    var errBuf = Data()
    var lastErrorLine = ""
    var outPromptFlush: DispatchWorkItem?
    var errPromptFlush: DispatchWorkItem?

    func flushRemaining(isError: Bool) {
      if isError {
        errPromptFlush?.cancel()
        errPromptFlush = nil
      } else {
        outPromptFlush?.cancel()
        outPromptFlush = nil
      }
      let rem = isError ? errBuf : outBuf
      if isError { errBuf.removeAll() } else { outBuf.removeAll() }
      guard !rem.isEmpty else { return }
      let decoded = String(decoding: rem, as: UTF8.self)
      if isError {
        let trimmed = self.stripANSI(decoded).trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { lastErrorLine = trimmed }
      }
      onLine(decoded)
    }

    func consumeBytes(_ data: Data, isError: Bool) {
      if isError {
        errPromptFlush?.cancel()
        errPromptFlush = nil
        errBuf.append(data)
      } else {
        outPromptFlush?.cancel()
        outPromptFlush = nil
        outBuf.append(data)
      }
      while true {
        let buf = isError ? errBuf : outBuf
        guard let nl = buf.firstIndex(of: 0x0A) else { break }
        let lineData = Data(buf[..<nl])
        if isError { errBuf.removeSubrange(...nl) } else { outBuf.removeSubrange(...nl) }
        var decoded = String(decoding: lineData, as: UTF8.self)
        if decoded.hasSuffix("\r") { decoded.removeLast() }
        if isError {
          let trimmed = self.stripANSI(decoded).trimmingCharacters(in: .whitespacesAndNewlines)
          if !trimmed.isEmpty { lastErrorLine = trimmed }
        }
        onLine(decoded)
      }
      // Interactive sign-in prompts like "Paste code here if prompted > " don't end with '\n'.
      if flushPromptWithoutNewline {
        let hasRemainder = isError ? !errBuf.isEmpty : !outBuf.isEmpty
        if hasRemainder {
          let item = DispatchWorkItem { flushRemaining(isError: isError) }
          if isError { errPromptFlush = item } else { outPromptFlush = item }
          ioQueue.asyncAfter(deadline: .now() + 0.15, execute: item)
        }
      }
    }

    var outClosed = false
    var errClosed = false
    pipeGroup.enter()
    outPipe.fileHandleForReading.readabilityHandler = { handle in
      let chunk = handle.availableData
      if chunk.isEmpty {
        handle.readabilityHandler = nil
        ioQueue.async {
          if !outClosed {
            outClosed = true
            flushRemaining(isError: false)
            pipeGroup.leave()
          }
        }
      } else {
        ioQueue.async { consumeBytes(chunk, isError: false) }
      }
    }

    pipeGroup.enter()
    errPipe.fileHandleForReading.readabilityHandler = { handle in
      let chunk = handle.availableData
      if chunk.isEmpty {
        handle.readabilityHandler = nil
        ioQueue.async {
          if !errClosed {
            errClosed = true
            flushRemaining(isError: true)
            pipeGroup.leave()
          }
        }
      } else {
        ioQueue.async { consumeBytes(chunk, isError: true) }
      }
    }

    // Re-check cancellation right before spawning so cancel-before-launch never starts an orphan process.
    lock.lock()
    let cancelledBeforeStart = cancelledRunIDs.contains(runID)
    lock.unlock()
    if cancelledBeforeStart {
      outPipe.fileHandleForReading.readabilityHandler = nil
      errPipe.fileHandleForReading.readabilityHandler = nil
      ioQueue.sync {
        outPromptFlush?.cancel(); outPromptFlush = nil
        errPromptFlush?.cancel(); errPromptFlush = nil
        if !outClosed { outClosed = true; pipeGroup.leave() }
        if !errClosed { errClosed = true; pipeGroup.leave() }
      }
      if !keepStdinOpen { try? inPipe.fileHandleForWriting.close() }
      return RunResult(exitCode: -1, cancelled: true, lastError: "Cancelled.")
    }

    do {
      try proc.run()
    } catch {
      outPipe.fileHandleForReading.readabilityHandler = nil
      errPipe.fileHandleForReading.readabilityHandler = nil
      ioQueue.sync {
        outPromptFlush?.cancel(); outPromptFlush = nil
        errPromptFlush?.cancel(); errPromptFlush = nil
        if !outClosed { outClosed = true; pipeGroup.leave() }
        if !errClosed { errClosed = true; pipeGroup.leave() }
      }
      if !keepStdinOpen {
        try? inPipe.fileHandleForWriting.close()
      }
      return RunResult(exitCode: -1, cancelled: false, lastError: error.localizedDescription)
    }

    // Re-check right after launch in case `cancelRun`/`cancelAll` fired concurrently with `proc.run()`.
    lock.lock()
    let cancelledDuringStart = cancelledRunIDs.contains(runID)
    lock.unlock()
    if cancelledDuringStart && proc.isRunning {
      let pid = proc.processIdentifier
      proc.terminate()
      if pid > 0 {
        queue.asyncAfter(deadline: .now() + 0.5) {
          if proc.isRunning { kill(pid, SIGKILL) }
        }
      }
    }

    if let timeout, timeout > 0 {
      let work = DispatchWorkItem { [weak self] in
        guard let self, proc.isRunning else { return }
        self.cancelRun(runID as NSString)
      }
      timeoutWork = work
      queue.asyncAfter(deadline: .now() + timeout, execute: work)
    }

    if let stdinData {
      try? inPipe.fileHandleForWriting.write(contentsOf: stdinData)
    }
    if !keepStdinOpen {
      try? inPipe.fileHandleForWriting.close()
    }

    proc.waitUntilExit()
    if pipeGroup.wait(timeout: .now() + 2.0) == .timedOut {
      outPipe.fileHandleForReading.readabilityHandler = nil
      errPipe.fileHandleForReading.readabilityHandler = nil
    }

    let capturedErr: String = ioQueue.sync {
      outPromptFlush?.cancel(); outPromptFlush = nil
      errPromptFlush?.cancel(); errPromptFlush = nil
      return lastErrorLine
    }
    lock.lock()
    let explicitCancel = cancelledRunIDs.contains(runID)
    lock.unlock()
    let signalCancel = proc.terminationReason == .uncaughtSignal && (proc.terminationStatus == SIGINT || proc.terminationStatus == SIGTERM || proc.terminationStatus == SIGKILL)
    let cancelled = explicitCancel || signalCancel
    return RunResult(exitCode: proc.terminationStatus, cancelled: cancelled, lastError: capturedErr)
  }

  private struct QuickOutput {
    let exitCode: Int32
    let combined: String
    var firstLine: String {
      combined.components(separatedBy: .newlines).first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }?
        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
  }

  private func quickCommand(_ executable: String, args: [String], env: [String: String], timeout: TimeInterval) -> QuickOutput {
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: executable)
    proc.arguments = args
    proc.environment = env
    let pipe = Pipe()
    proc.standardOutput = pipe
    proc.standardError = pipe
    proc.standardInput = FileHandle.nullDevice

    let exitSem = DispatchSemaphore(value: 0)
    proc.terminationHandler = { _ in exitSem.signal() }
    do {
      try proc.run()
    } catch {
      return QuickOutput(exitCode: -1, combined: "")
    }

    let readGroup = DispatchGroup()
    let readLock = NSLock()
    var collected = Data()
    readGroup.enter()
    DispatchQueue.global(qos: .utility).async {
      let data = pipe.fileHandleForReading.readDataToEndOfFile()
      readLock.lock()
      collected = data
      readLock.unlock()
      readGroup.leave()
    }

    if exitSem.wait(timeout: .now() + timeout) == .timedOut {
      if proc.isRunning {
        let pid = proc.processIdentifier
        proc.terminate()
        if pid > 0 { kill(pid, SIGKILL) }
      }
      _ = readGroup.wait(timeout: .now() + 0.5)
      return QuickOutput(exitCode: -2, combined: "")
    }
    _ = readGroup.wait(timeout: .now() + 1.0)
    readLock.lock()
    let text = String(decoding: collected, as: UTF8.self)
    readLock.unlock()
    return QuickOutput(exitCode: proc.terminationStatus, combined: text)
  }

  // MARK: - Hardened Binary Resolution (Keychain Override + Ownership/Permissions/Basename Verification)

  private struct BinaryResolution {
    let binary: (path: String, name: String)?
    let customPath: String?
    let error: String?
  }

  private func detectSingle(_ pid: String, env: [String: String]) -> [String: Any] {
    switch pid {
    case "claude": return detectClaude(env: env)
    case "codex": return detectCodex(env: env)
    case "grok": return detectGrok(env: env)
    case "gemini": return detectGemini(env: env)
    default: return [:]
    }
  }

  private func validateExecutablePath(_ rawPath: String, for pid: String) -> (canonicalPath: String?, error: String?) {
    let expanded = (rawPath as NSString).expandingTildeInPath
    guard expanded.hasPrefix("/") else {
      return (nil, "Custom CLI path must be an absolute path starting with '/'.")
    }
    let canonical = URL(fileURLWithPath: expanded).resolvingSymlinksInPath().path
    let allowedNames = Self.allowedBinaryNames[pid] ?? []
    let rawName = URL(fileURLWithPath: expanded).lastPathComponent.lowercased()
    let canonicalName = URL(fileURLWithPath: canonical).lastPathComponent.lowercased()
    guard allowedNames.contains(rawName) || allowedNames.contains(canonicalName) else {
      let expected = allowedNames.sorted().joined(separator: ", ")
      return (nil, "Expected executable named \(expected).")
    }

    var st = stat()
    guard stat(canonical, &st) == 0 else {
      return (nil, "File not found at \(canonical).")
    }
    guard (st.st_mode & S_IFMT) == S_IFREG else {
      return (nil, "Custom CLI path must point to a regular executable file.")
    }
    guard FileManager.default.isExecutableFile(atPath: canonical) else {
      return (nil, "File at \(canonical) is not executable.")
    }
    // Reject binaries owned by another non-root user or writable by group/others
    let myUID = geteuid()
    guard st.st_uid == myUID || st.st_uid == 0 else {
      return (nil, "Custom CLI binary must be owned by your user account or root.")
    }
    guard (st.st_mode & 0o022) == 0 else {
      return (nil, "Custom CLI binary must not be group- or world-writable.")
    }
    return (canonical, nil)
  }

  private func resolveBinary(pid: String, env: [String: String]) -> BinaryResolution {
    if let storedCustom = loadKeychainItem(service: Self.binaryPathKeychainService, account: pid), !storedCustom.isEmpty {
      let check = validateExecutablePath(storedCustom, for: pid)
      if let canonical = check.canonicalPath {
        let name = URL(fileURLWithPath: storedCustom).lastPathComponent.lowercased()
        return BinaryResolution(binary: (canonical, name), customPath: storedCustom, error: nil)
      }
      // Never silently fall back to PATH when a configured custom path is invalid
      return BinaryResolution(binary: nil, customPath: storedCustom, error: check.error ?? "Custom CLI path is invalid.")
    }

    switch pid {
    case "claude":
      return BinaryResolution(binary: findBinary("claude", env: env).map { ($0, "claude") }, customPath: nil, error: nil)
    case "codex":
      return BinaryResolution(binary: findBinary("codex", env: env).map { ($0, "codex") }, customPath: nil, error: nil)
    case "grok":
      return BinaryResolution(binary: findBinary("grok", env: env).map { ($0, "grok") }, customPath: nil, error: nil)
    case "gemini":
      if let agy = findBinary("agy", env: env) { return BinaryResolution(binary: (agy, "agy"), customPath: nil, error: nil) }
      if let gem = findBinary("gemini", env: env) { return BinaryResolution(binary: (gem, "gemini"), customPath: nil, error: nil) }
      return BinaryResolution(binary: nil, customPath: nil, error: nil)
    default:
      return BinaryResolution(binary: nil, customPath: nil, error: nil)
    }
  }

  private func resolvedEnvironment() -> [String: String] {
    var env = ProcessInfo.processInfo.environment
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    env["HOME"] = home
    env["TERM"] = "dumb"
    env["NO_COLOR"] = "1"

    var pathParts: [String] = [
      "\(home)/.local/bin",
      "\(home)/.claude/local",
      "\(home)/.grok/bin",
      "\(home)/.antigravity/bin",
      "\(home)/.npm-global/bin",
      "\(home)/.bun/bin",
      "\(home)/.cargo/bin",
      "/opt/homebrew/bin",
      "/usr/local/bin"
    ]

    let nvmDir = "\(home)/.nvm/versions/node"
    if let versions = try? FileManager.default.contentsOfDirectory(atPath: nvmDir) {
      let sorted = versions.sorted { a, b in
        a.compare(b, options: .numeric) == .orderedDescending
      }
      for v in sorted.prefix(3) {
        pathParts.append("\(nvmDir)/\(v)/bin")
      }
    }

    if let existing = env["PATH"], !existing.isEmpty {
      pathParts.append(contentsOf: existing.split(separator: ":").map(String.init))
    }
    pathParts.append(contentsOf: ["/usr/bin", "/bin", "/usr/sbin", "/sbin"])

    var seen = Set<String>()
    let deduped = pathParts.filter { seen.insert($0).inserted }
    env["PATH"] = deduped.joined(separator: ":")
    return env
  }

  private func findBinary(_ name: String, env: [String: String]) -> String? {
    let fm = FileManager.default
    let paths = (env["PATH"] ?? "").split(separator: ":").map(String.init)
    for dir in paths {
      let full = (dir as NSString).appendingPathComponent(name)
      var isDir: ObjCBool = false
      if fm.fileExists(atPath: full, isDirectory: &isDir), !isDir.boolValue, fm.isExecutableFile(atPath: full) {
        return full
      }
    }
    return nil
  }

  private func mcpBridgeExecutablePath() -> String? {
    let bundle = Bundle(for: VALocalAIHost.self)
    if let url = bundle.url(forAuxiliaryExecutable: "vidagent-mcp-bridge"),
       FileManager.default.isExecutableFile(atPath: url.path) {
      return url.path
    }
    let fallback = bundle.bundleURL.appendingPathComponent("Contents/MacOS/vidagent-mcp-bridge")
    if FileManager.default.isExecutableFile(atPath: fallback.path) {
      return fallback.path
    }
    return nil
  }

  /// What this app's folders in the shared temporary directory begin with: its bundle identifier, so another app's are
  /// never swept or reused.
  private static let tempPrefix = (Bundle.main.bundleIdentifier ?? "com.vidagent.open") + "-"

  private func makeProbeTempDir() -> URL? {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory())
      .appendingPathComponent("\(Self.tempPrefix)local-ai-probe-\(UUID().uuidString)", isDirectory: true)
    do {
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      return dir
    } catch {
      return nil
    }
  }

  /// A run's folders: its secrets always in a new private folder removed after the run; its working folder there too,
  /// unless `workKey` (an Edit Pilot chat's id) names a fixed one, which stays: CLIs keep their sessions by working
  /// folder (Claude's `--resume` finds a session only from the folder it began in), so a chat's turns share one.
  private func makePrivateSessionDirs(runID: String, workKey: String = "") -> (root: URL, work: URL, secrets: URL)? {
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
    let root = tmp.appendingPathComponent("\(Self.tempPrefix)local-ai-\(UUID().uuidString)", isDirectory: true)
    let work = workKey.isEmpty
      ? root.appendingPathComponent("work", isDirectory: true)
      : tmp.appendingPathComponent("\(Self.tempPrefix)edit-pilot-chats", isDirectory: true).appendingPathComponent(workKey, isDirectory: true)
    let secrets = root.appendingPathComponent("secrets", isDirectory: true)
    do {
      try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: work.path)
      try FileManager.default.createDirectory(at: secrets, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
      lock.lock()
      tempDirs[runID] = root
      lock.unlock()
      return (root, work, secrets)
    } catch {
      try? FileManager.default.removeItem(at: root)
      return nil
    }
  }

  private func cleanupTempDir(runID: String) {
    lock.lock()
    let dir = tempDirs.removeValue(forKey: runID)
    lock.unlock()
    if let dir { try? FileManager.default.removeItem(at: dir) }
  }

  private func sweepStaleTempDirs() {
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
    guard let items = try? FileManager.default.contentsOfDirectory(at: tmp, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
    let cutoff = Date().addingTimeInterval(-3600)
    for url in items where url.lastPathComponent.hasPrefix("\(Self.tempPrefix)local-ai-") {
      let mod = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
      if mod < cutoff {
        try? FileManager.default.removeItem(at: url)
      }
    }
  }

  private func fileHasNonEmptyJSONObject(_ tildePath: String) -> Bool {
    let path = (tildePath as NSString).expandingTildeInPath
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
          let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return false }
    return !dict.isEmpty
  }

  private static func isJSONRPCResponse(_ obj: [String: Any], id expected: Int) -> Bool {
    guard jsonIDEquals(obj["id"], expected) else { return false }
    return obj["result"] != nil || obj["error"] != nil
  }

  private static func jsonIDEquals(_ raw: Any?, _ expected: Int) -> Bool {
    if let i = raw as? Int { return i == expected }
    if let n = raw as? NSNumber { return n.intValue == expected }
    if let s = raw as? String { return Int(s) == expected }
    return false
  }

  private static func firstNonEmpty(_ values: String?...) -> String? {
    for v in values {
      if let s = v?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty { return s }
    }
    return nil
  }

  private static func normalizeEfforts(_ raw: [String]) -> [String] {
    var seen = Set<String>()
    var out: [String] = []
    for item in raw {
      let lower = item.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      if allowedEfforts.contains(lower), seen.insert(lower).inserted {
        out.append(lower)
      }
    }
    return out
  }

  private static func prettifyModelSlug(_ slug: String) -> String {
    let parts = slug.split(separator: "-").map { seg -> String in
      let s = String(seg)
      let lower = s.lowercased()
      if lower == "gpt" { return "GPT" }
      if lower == "ai" { return "AI" }
      if lower == "pro" { return "Pro" }
      if lower == "mini" { return "Mini" }
      if lower == "flash" { return "Flash" }
      if lower == "fast" { return "Fast" }
      if lower == "high" || lower == "medium" || lower == "low" { return lower.capitalized }
      return s.prefix(1).uppercased() + s.dropFirst()
    }
    var joined = parts.joined(separator: " ")
    joined = joined.replacingOccurrences(of: "GPT ", with: "GPT-")
    return joined
  }

  private static func sanitizeIdentifier(_ value: String, allowColonOrSlash: Bool, maxLen: Int) -> String {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed.count <= maxLen, !trimmed.hasPrefix("-") else { return "" }
    let pattern = allowColonOrSlash ? "^[A-Za-z0-9][A-Za-z0-9._:/-]*$" : "^[A-Za-z0-9][A-Za-z0-9._-]*$"
    guard trimmed.range(of: pattern, options: .regularExpression) != nil else { return "" }
    return trimmed
  }

  private func tomlQuote(_ value: String) -> String {
    var out = "\""
    for scalar in value.unicodeScalars {
      switch scalar {
      case "\\": out += "\\\\"
      case "\"": out += "\\\""
      case "\n": out += "\\n"
      case "\r": out += "\\r"
      case "\t": out += "\\t"
      default:
        if scalar.value < 0x20 || scalar.value == 0x7F {
          out += String(format: "\\u%04X", scalar.value)
        } else {
          out.unicodeScalars.append(scalar)
        }
      }
    }
    out += "\""
    return out
  }

  private func stripANSI(_ s: String) -> String {
    // Valid ICU regex escapes (\x1B / \x07) covering OSC hyperlinks/titles and full ECMA-48 CSI sequences.
    let noOSC = s.replacingOccurrences(of: "\\x1B\\][^\\x07\\x1B]*(?:\\x07|\\x1B\\\\)", with: "", options: .regularExpression)
    return noOSC.replacingOccurrences(of: "\\x1B\\[[0-?]*[ -/]*[@-~]", with: "", options: .regularExpression)
  }

  private func extractAuthURL(from line: String, provider: String) -> URL? {
    guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
    let ns = line as NSString
    let matches = detector.matches(in: line, range: NSRange(location: 0, length: ns.length))
    let allowedHostsByProvider: [String: Set<String>] = [
      "claude": ["claude.ai", "console.anthropic.com", "platform.claude.com"],
      "codex": ["auth.openai.com", "chatgpt.com"],
      "grok": ["auth.x.ai", "accounts.x.ai", "x.ai"],
      "gemini": ["accounts.google.com"]
    ]
    let allowedHosts = allowedHostsByProvider[provider] ?? []
    let authPathPrefixes = ["/oauth", "/authorize", "/device", "/login", "/auth", "/o/oauth2", "/activate", "/signin", "/codex"]
    for m in matches {
      guard let url = m.url,
            url.scheme?.lowercased() == "https",
            url.user == nil,
            url.password == nil,
            (url.port == nil || url.port == 443),
            let host = url.host?.lowercased(),
            allowedHosts.contains(host) else { continue }
      let pathLower = url.path.lowercased()
      let pathMatches = authPathPrefixes.contains { p in
        pathLower == p || pathLower.hasPrefix(p + "/")
      }
      if pathMatches || (url.query?.lowercased().contains("client_id=") == true) {
        return url
      }
    }
    return nil
  }

  // MARK: - Data Protection Keychain Storage (API Keys + Custom Binary Paths)

  private func baseKeychainQuery(service: String, account: String) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
      kSecUseDataProtectionKeychain as String: true
    ]
  }

  private func saveKeychainItem(_ value: String, service: String, account: String) -> Bool {
    guard let data = value.data(using: .utf8) else { return false }
    let query = baseKeychainQuery(service: service, account: account)
    let updateStatus = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
    if updateStatus == errSecSuccess { return true }
    if updateStatus == errSecItemNotFound {
      var addQuery = query
      addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
      addQuery[kSecValueData as String] = data
      return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
    }
    return false
  }

  private func loadKeychainItem(service: String, account: String) -> String? {
    var query = baseKeychainQuery(service: service, account: account)
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    guard status == errSecSuccess, let data = item as? Data, let str = String(data: data, encoding: .utf8), !str.isEmpty else {
      return nil
    }
    return str
  }

  private func deleteKeychainItem(service: String, account: String) {
    SecItemDelete(baseKeychainQuery(service: service, account: account) as CFDictionary)
  }

  private func saveAPIKey(_ key: String, for provider: String) -> Bool {
    saveKeychainItem(key, service: Self.apiKeyKeychainService, account: provider)
  }

  private func loadAPIKey(for provider: String) -> String? {
    loadKeychainItem(service: Self.apiKeyKeychainService, account: provider)
  }

  private func deleteAPIKey(for provider: String) {
    deleteKeychainItem(service: Self.apiKeyKeychainService, account: provider)
  }

  private func injectStoredAPIKey(for provider: String, into env: inout [String: String]) {
    guard let key = loadAPIKey(for: provider) else { return }
    switch provider {
    case "claude": env["ANTHROPIC_API_KEY"] = key
    case "codex": env["OPENAI_API_KEY"] = key
    case "grok": env["XAI_API_KEY"] = key
    case "gemini": env["GEMINI_API_KEY"] = key
    default: break
    }
  }
}
