// The local connector: external AI apps on this Mac edit the video open in VidAgent's editor directly, through AI
// Edit's own loopback bridge (LocalTimelineBridge) and its stdio MCP helper (LocalAI/Bridge, vidagent-mcp-bridge).
//
// Turned on by adding VidAgent to an app (AI Edit › MCP) or enabling custom MCP JSON, which writes the helper into that
// app's MCP settings. While it's on and a video is open, the editor runs the bridge and writes where to reach it (port
// and a per-session token, 0600) to `infoURL`; the helper reads that file on every call, so it waits for VidAgent when
// it's closed and follows it when the bridge moves.
import Darwin
import Foundation
import SwiftUI

@MainActor @Observable
final class LocalConnector {
  static let shared = LocalConnector()

  enum App: String, CaseIterable, Identifiable {
    case antigravity
    case claude
    case claudeCode
    case chatgpt
    case cursor
    case geminiCLI

    var id: String { rawValue }

    var name: String {
      switch self {
      case .antigravity: "Antigravity"
      case .claude: "Claude Desktop"
      case .claudeCode: "Claude Code"
      case .chatgpt: "ChatGPT & Codex"
      case .cursor: "Cursor"
      case .geminiCLI: "Gemini CLI"
      }
    }

    /// Short description of which surfaces share this config file.
    var subtitle: String {
      switch self {
      case .antigravity: "Antigravity App, IDE & agy CLI"
      case .claude: "Claude desktop app on Mac"
      case .claudeCode: "Claude Code CLI"
      case .chatgpt: "ChatGPT desktop app & Codex CLI"
      case .cursor: "Cursor IDE"
      case .geminiCLI: "Gemini CLI"
      }
    }

    /// Short display path shown under each MCP app card.
    var displayConfigPath: String {
      switch self {
      case .antigravity: "~/.gemini/config/mcp_config.json"
      case .claude: "~/Library/Application Support/Claude/claude_desktop_config.json"
      case .claudeCode: "~/.claude.json"
      case .chatgpt: "~/.codex/config.toml"
      case .cursor: "~/.cursor/mcp.json"
      case .geminiCLI: "~/.gemini/settings.json"
      }
    }

    /// Where it's set up, in words.
    var settingsName: String {
      switch self {
      case .antigravity: "Antigravity (App, IDE & agy CLI)"
      case .claude: "the Claude desktop app"
      case .claudeCode: "Claude Code"
      case .chatgpt: "the ChatGPT desktop app and Codex"
      case .cursor: "Cursor"
      case .geminiCLI: "Gemini CLI"
      }
    }

    /// Official icon asset name for AI Edit MCP & Automation Server cards. Only matches the exact
    /// brand's own asset — never substitutes another product's mark.
    var assetIconName: String? {
      switch self {
      case .claude, .claudeCode: "ai-claude"
      case .chatgpt: "ai-openai"
      case .geminiCLI: "ai-gemini"
      case .antigravity, .cursor: nil
      }
    }

    var fallbackSymbol: String {
      switch self {
      case .antigravity: "sparkles"
      case .cursor: "cursorarrow.rays"
      default: "terminal"
      }
    }

    var accentColor: Color {
      switch self {
      case .claude, .claudeCode: LocalAIProviderID.claude.accentColor
      case .chatgpt: LocalAIProviderID.codex.accentColor
      case .antigravity, .geminiCLI: LocalAIProviderID.gemini.accentColor
      case .cursor: MacTheme.accentText
      }
    }
  }

  private static let onKey = "localConnector.on"
  private static let customEnabledKey = "localConnector.custom"
  private static let clientsKey = "localConnector.clients"
  nonisolated static let customClientID = "custom"
  /// Whether the external-app connector is on for this Mac.
  private(set) var on: Bool = false
  /// Whether custom MCP JSON is enabled for another app not listed above.
  private(set) var customEnabled: Bool = false
  /// Client IDs (`App.rawValue` and/or `customClientID`) explicitly connected on this Mac.
  @ObservationIgnored private var authorizedClients: Set<String> = []
  /// What the last add or remove said went wrong, by app.
  private(set) var problem: [App: String] = [:]
  /// Bumped when a setting is written, so views re-read `added(_:)`.
  private(set) var revision = 0

  private func saveAuthorizedClients(_ clients: Set<String>) {
    authorizedClients = clients
    if clients.isEmpty {
      UserDefaults.standard.removeObject(forKey: Self.clientsKey)
    } else {
      UserDefaults.standard.set(Array(clients).sorted(), forKey: Self.clientsKey)
    }
  }

  private init() {
    let raw = UserDefaults.standard.stringArray(forKey: Self.clientsKey) ?? []
    authorizedClients = Set(raw.filter { Self.isSafeToken($0) })
    customEnabled = UserDefaults.standard.bool(forKey: Self.customEnabledKey) && authorizedClients.contains(Self.customClientID)
    on = UserDefaults.standard.bool(forKey: Self.onKey) && !activeAuthorizedClientIDs().isEmpty
  }

  // MARK: where things are

  nonisolated private static var home: URL { URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true) }
  /// Per-client connector discovery directory (0700), in the app's own support folder.
  nonisolated static var connectorsDir: URL { AppFolders.support.appendingPathComponent("connectors", isDirectory: true) }
  nonisolated static var antigravityConfigURL: URL { home.appendingPathComponent(".gemini/config/mcp_config.json") }
  nonisolated static var claudeConfigURL: URL { home.appendingPathComponent("Library/Application Support/Claude/claude_desktop_config.json") }
  nonisolated static var claudeCodeConfigURL: URL { home.appendingPathComponent(".claude.json") }
  nonisolated static var codexConfigURL: URL { home.appendingPathComponent(".codex/config.toml") }
  nonisolated static var cursorConfigURL: URL { home.appendingPathComponent(".cursor/mcp.json") }
  nonisolated static var geminiCLIConfigURL: URL { home.appendingPathComponent(".gemini/settings.json") }

  nonisolated private static func isSafeToken(_ value: String) -> Bool {
    !value.isEmpty && value.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
  }

  /// Discovery file for one external MCP client:
  /// `connectors/local-connector-<clientID>.json` in the app's support folder (0600).
  nonisolated static func infoURL(clientID: String) -> URL {
    let safeClient = isSafeToken(clientID) ? clientID : "invalid"
    return connectorsDir.appendingPathComponent("local-connector-\(safeClient).json")
  }

  nonisolated private static func allConnectorFilesOnDisk() -> [URL] {
    guard let items = try? FileManager.default.contentsOfDirectory(at: connectorsDir, includingPropertiesForKeys: nil) else { return [] }
    return items.filter { $0.lastPathComponent.hasPrefix("local-connector-") && $0.pathExtension == "json" }
  }

  nonisolated private static func removeAllConnectorFiles() {
    let fm = FileManager.default
    for url in allConnectorFilesOnDisk() {
      try? fm.removeItem(at: url)
    }
  }

  nonisolated static func jsonConfigURL(for app: App) -> URL? {
    switch app {
    case .antigravity: antigravityConfigURL
    case .claude: claudeConfigURL
    case .claudeCode: claudeCodeConfigURL
    case .cursor: cursorConfigURL
    case .geminiCLI: geminiCLIConfigURL
    case .chatgpt: nil // TOML (~/.codex/config.toml)
    }
  }

  /// The stdio MCP helper inside this copy of the app (VidAgentLocalAI.bundle).
  static var helperPath: String? {
    guard let plugins = Bundle.main.builtInPlugInsURL else { return nil }
    let url = plugins.appendingPathComponent("VidAgentLocalAI.bundle/Contents/MacOS/vidagent-mcp-bridge")
    return FileManager.default.isExecutableFile(atPath: url.path) ? url.path : nil
  }

  // MARK: the open editor's bridge

  /// Posted when an editor's note is taken away, so another editor still open says where its bridge is instead.
  static let withdrawn = Notification.Name("LocalConnector.withdrawn")
  /// Posted when external connector access is disabled, revoked, or suspended so any open editor listener immediately revokes its external bearer token.
  static let revoked = Notification.Name("LocalConnector.revoked")

  /// Client IDs that are BOTH connected on this Mac AND still set up in their external app config (or custom JSON).
  func activeAuthorizedClientIDs() -> [String] {
    var clients: [String] = []
    for app in App.allCases where authorizedClients.contains(app.rawValue) && configMatches(app) {
      clients.append(app.rawValue)
    }
    if customEnabled && authorizedClients.contains(Self.customClientID) {
      clients.append(Self.customClientID)
    }
    return clients
  }

  /// Live authorization check for one specific external MCP client ID: returns `false` if the app's config file was
  /// removed or modified outside VidAgent.
  func isClientStillAuthorized(_ clientID: String) -> Bool {
    guard on, authorizedClients.contains(clientID) else { return false }
    if clientID == Self.customClientID {
      return customEnabled
    }
    guard let app = App(rawValue: clientID) else { return false }
    return configMatches(app)
  }

  /// Immediately cleans up discovery files and state for a client whose external config no longer matches.
  func revokeStaleClient(_ clientID: String) {
    try? FileManager.default.removeItem(at: Self.infoURL(clientID: clientID))
    var updated = authorizedClients
    if updated.remove(clientID) != nil {
      saveAuthorizedClients(updated)
    }
    if clientID == Self.customClientID {
      customEnabled = false
      UserDefaults.standard.set(false, forKey: Self.customEnabledKey)
    }
    revision += 1
    if activeAuthorizedClientIDs().isEmpty {
      setOn(false)
      withdrawAll()
    }
  }

  /// The editor's bridge is listening: publish per-client discovery files with distinct per-client tokens ONLY for
  /// clients still connected.
  func publish(port: Int, tokensByClient: [String: String], project: String) {
    guard on, LocalAIConsent.shared.granted, port > 0 else { return }
    let activeClients = activeAuthorizedClientIDs().filter {
      if let t = tokensByClient[$0], !t.isEmpty { return true }
      return false
    }
    let expectedFiles = Set(activeClients.map { Self.infoURL(clientID: $0).lastPathComponent })
    let fm = FileManager.default
    // Remove discovery files for clients that are no longer connected.
    if let existing = try? fm.contentsOfDirectory(at: Self.connectorsDir, includingPropertiesForKeys: nil) {
      for item in existing where item.lastPathComponent.hasPrefix("local-connector-") && !expectedFiles.contains(item.lastPathComponent) {
        try? fm.removeItem(at: item)
      }
    }
    guard !activeClients.isEmpty else {
      NotificationCenter.default.post(name: Self.revoked, object: nil)
      return
    }
    for clientID in activeClients {
      guard let clientToken = tokensByClient[clientID], !clientToken.isEmpty else { continue }
      var info: [String: Any] = [
        "port": port,
        "token": clientToken,
        "project": project,
        "pid": Int(getpid()),
        "client": clientID,
      ]
      if let scope = EditorHostRuntime.shared.localAIScopeID(), !scope.isEmpty {
        info["account"] = scope
      }
      guard let data = try? JSONSerialization.data(withJSONObject: info) else { continue }
      Self.writePrivately(data, to: Self.infoURL(clientID: clientID))
    }
  }

  /// Library-mode bridge kept running whenever the local connector is on and no timeline editor window owns the bridge,
  /// so external AI apps can list/create/rename/organize projects & folders even from the library screen.
  @ObservationIgnored private var libraryBridge: LocalTimelineBridge?

  /// Starts and publishes the library-mode bridge when the local connector is turned on and no editor bridge is active.
  func startLibraryBridgeIfNeeded() {
    guard on, LocalAIConsent.shared.granted else { return }
    let activeClients = activeAuthorizedClientIDs()
    guard !activeClients.isEmpty else { return }
    refreshSettings()
    if let existing = libraryBridge, existing.isRunning {
      if !hasActiveExternalBridge(excludingPort: existing.port) {
        let tokens = existing.ensureExternalTokens(for: activeClients)
        if !tokens.isEmpty {
          publish(port: existing.port, tokensByClient: tokens, project: "")
        }
      }
      return
    }
    let b = libraryBridge ?? LocalTimelineBridge()
    libraryBridge = b
    Task { @MainActor [weak self] in
      guard let self, self.on, LocalAIConsent.shared.granted, self.libraryBridge === b else { return }
      do {
        try await b.startLibrary()
        guard self.on, LocalAIConsent.shared.granted, self.libraryBridge === b else {
          b.stop()
          return
        }
        let liveClients = self.activeAuthorizedClientIDs()
        if !self.hasActiveExternalBridge(excludingPort: b.port) {
          let tokens = b.ensureExternalTokens(for: liveClients)
          if !tokens.isEmpty {
            self.publish(port: b.port, tokensByClient: tokens, project: "")
          }
        }
      } catch {
        // Non-fatal: an editor window or next launch will retry.
      }
    }
  }

  /// Withdraws any published local-connector endpoint and stops the library bridge when Edit Pilot consent is revoked
  /// (leaving `on` intact so it resumes once allowed).
  func suspendForConsent() {
    libraryBridge?.stop()
    libraryBridge = nil
    Self.removeAllConnectorFiles()
    NotificationCenter.default.post(name: Self.revoked, object: nil)
  }

  private func hasActiveExternalBridge(excludingPort: Int) -> Bool {
    for clientID in activeAuthorizedClientIDs() {
      let url = Self.infoURL(clientID: clientID)
      guard let data = try? Data(contentsOf: url),
            let info = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
            let pid = info["pid"] as? Int, pid == Int(getpid()),
            let client = info["client"] as? String, client == clientID,
            let port = info["port"] as? Int, port > 0, port != excludingPort else { continue }
      return true
    }
    return false
  }

  private func hasAnyActiveConnectorFile() -> Bool {
    activeAuthorizedClientIDs().contains { clientID in
      FileManager.default.fileExists(atPath: Self.infoURL(clientID: clientID).path)
    }
  }

  /// The editor closed: the helper says VidAgent isn't open, unless another editor says where its bridge is instead
  /// (or the library-mode bridge resumes listening for workspace/project/folder tools).
  func withdraw(port: Int) {
    guard port > 0 else { return }
    let fm = FileManager.default
    var removedAny = false
    for url in Self.allConnectorFilesOnDisk() {
      guard let data = try? Data(contentsOf: url),
            let info = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
            (info["port"] as? Int) == port, (info["pid"] as? Int) == Int(getpid()) else { continue }
      try? fm.removeItem(at: url)
      removedAny = true
    }
    guard removedAny else { return }
    NotificationCenter.default.post(name: Self.withdrawn, object: nil)
    if on {
      // Give any other open editor window a tick to reclaim the bridge; otherwise fall back to library mode.
      Task { @MainActor [weak self] in
        try? await Task.sleep(for: .milliseconds(50))
        guard let self, self.on, !self.hasAnyActiveConnectorFile() else { return }
        self.startLibraryBridgeIfNeeded()
      }
    }
  }

  /// Turned off: all discovery files go and every open editor listener immediately revokes its external bearer token.
  private func withdrawAll() {
    libraryBridge?.stop()
    libraryBridge = nil
    Self.removeAllConnectorFiles()
    NotificationCenter.default.post(name: Self.revoked, object: nil)
  }

  /// Rotates external bearer credentials whenever a single client is revoked while other clients remain active,
  /// so any in-memory token held by the removed client is invalidated immediately.
  private func rotateExternalCredentialsAfterClientRemoval() {
    libraryBridge?.revokeExternalToken()
    Self.removeAllConnectorFiles()
    NotificationCenter.default.post(name: Self.revoked, object: nil)
    NotificationCenter.default.post(name: Self.withdrawn, object: nil)
    Task { @MainActor [weak self] in
      try? await Task.sleep(for: .milliseconds(50))
      guard let self, self.on, !self.hasAnyActiveConnectorFile() else { return }
      self.startLibraryBridgeIfNeeded()
    }
  }

  /// Writes the token file so no one else can read it at any moment: its parent folders exist, its folder is 0700
  /// (made so if it was looser, and refused if it's a link), the file created 0600 beside it with O_EXCL | O_NOFOLLOW,
  /// then renamed over the old one.
  nonisolated static func writePrivately(_ data: Data, to url: URL) {
    let dirURL = url.deletingLastPathComponent()
    let parentURL = dirURL.deletingLastPathComponent()
    try? FileManager.default.createDirectory(at: parentURL, withIntermediateDirectories: true)
    let dir = dirURL.path
    var st = stat()
    if lstat(dir, &st) != 0 {
      guard mkdir(dir, 0o700) == 0 || errno == EEXIST else { return }
      guard lstat(dir, &st) == 0 else { return }
    }
    guard (st.st_mode & S_IFMT) == S_IFDIR, st.st_uid == getuid() else { return }
    if (st.st_mode & 0o077) != 0 { chmod(dir, 0o700) }
    let temp = dir + "/.local-connector-\(UUID().uuidString).tmp"
    let fd = open(temp, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0o600)
    guard fd >= 0 else { return }
    let ok = data.withUnsafeBytes { buf -> Bool in
      var off = 0
      while off < buf.count {
        let n = write(fd, buf.baseAddress! + off, buf.count - off)
        if n <= 0 { return false }
        off += n
      }
      return true
    }
    close(fd)
    if !ok || rename(temp, url.path) != 0 { unlink(temp) }
  }

  // MARK: adding to an app

  private func configMatches(_ app: App) -> Bool {
    if let url = Self.jsonConfigURL(for: app) {
      return Self.hasOurJSONEntry(at: url, clientID: app.rawValue)
    }
    guard let text = try? String(contentsOf: Self.codexConfigURL, encoding: .utf8) else { return false }
    return Self.codexMatches(in: text, clientID: app.rawValue)
  }

  /// Whether this app's settings were set up from this Mac and still point at VidAgent.
  func added(_ app: App) -> Bool {
    _ = revision
    guard authorizedClients.contains(app.rawValue) else { return false }
    return configMatches(app)
  }

  /// Adds VidAgent's client-bound helper to the app's MCP settings and turns the connector on.
  @discardableResult
  func add(_ app: App) -> Bool {
    problem[app] = nil
    guard let helper = Self.helperPath else {
      problem[app] = "This copy of VidAgent doesn't have its local AI helper."
      return false
    }
    do {
      if let url = Self.jsonConfigURL(for: app) {
        try Self.writeJSONServer(helper: helper, to: url, appName: app.name, clientID: app.rawValue)
      } else {
        try Self.writeCodex(helper: helper, clientID: app.rawValue)
      }
    } catch {
      problem[app] = error.localizedDescription
      return false
    }
    var updatedClients = authorizedClients
    updatedClients.insert(app.rawValue)
    saveAuthorizedClients(updatedClients)
    setOn(true)
    revision += 1
    NotificationCenter.default.post(name: Self.withdrawn, object: nil)
    startLibraryBridgeIfNeeded()
    return true
  }

  /// Takes VidAgent's entry out of the app's settings and revokes/rotates external credentials.
  func remove(_ app: App) {
    problem[app] = nil
    do {
      if let url = Self.jsonConfigURL(for: app) {
        try Self.removeJSONServer(at: url, clientID: app.rawValue)
      } else {
        try Self.removeCodex(clientID: app.rawValue)
      }
    } catch {
      problem[app] = error.localizedDescription
    }
    try? FileManager.default.removeItem(at: Self.infoURL(clientID: app.rawValue))
    var updatedClients = authorizedClients
    updatedClients.remove(app.rawValue)
    saveAuthorizedClients(updatedClients)
    revision += 1
    if !customEnabled && !App.allCases.contains(where: added) {
      setOn(false)
      withdrawAll()
    } else {
      rotateExternalCredentialsAfterClientRemoval()
    }
  }

  /// Returns a ready-to-paste `mcpServers` JSON snippet and ensures the local bridge stays active.
  func customMCPJSON(enableBridge: Bool = false) -> String? {
    guard let helper = Self.helperPath else { return nil }
    if enableBridge {
      var updatedClients = authorizedClients
      updatedClients.insert(Self.customClientID)
      saveAuthorizedClients(updatedClients)
      customEnabled = true
      UserDefaults.standard.set(true, forKey: Self.customEnabledKey)
      setOn(true)
      revision += 1
      NotificationCenter.default.post(name: Self.withdrawn, object: nil)
      startLibraryBridgeIfNeeded()
    }
    return Self.customMCPJSONString(helper: helper, clientID: Self.customClientID)
  }

  /// Turns off a previously enabled custom-JSON bridge (rotating credentials for remaining apps, or stopping the bridge if none remain).
  func disableCustomBridge() {
    customEnabled = false
    UserDefaults.standard.set(false, forKey: Self.customEnabledKey)
    var updatedClients = authorizedClients
    updatedClients.remove(Self.customClientID)
    saveAuthorizedClients(updatedClients)
    try? FileManager.default.removeItem(at: Self.infoURL(clientID: Self.customClientID))
    revision += 1
    if !App.allCases.contains(where: added) {
      setOn(false)
      withdrawAll()
    } else {
      rotateExternalCredentialsAfterClientRemoval()
    }
  }

  nonisolated static func customMCPJSONString(helper: String, clientID: String) -> String? {
    let payload: [String: Any] = ["mcpServers": ["vidagent": claudeServer(helper: helper, clientID: clientID)]]
    guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else {
      return nil
    }
    return String(data: data, encoding: .utf8)
  }

  @ObservationIgnored private var refreshedSettings = false
  /// Once per launch: where it's added, point the settings at this copy of the app (it may have moved or updated).
  func refreshSettings() {
    guard on, !refreshedSettings, let helper = Self.helperPath else { return }
    refreshedSettings = true
    for app in App.allCases where added(app) {
      if let url = Self.jsonConfigURL(for: app) {
        if Self.jsonHelper(at: url) != helper {
          try? Self.writeJSONServer(helper: helper, to: url, appName: app.name, clientID: app.rawValue)
        }
      } else if (try? String(contentsOf: Self.codexConfigURL, encoding: .utf8))?.contains(Self.tomlString(helper)) != true {
        try? Self.writeCodex(helper: helper, clientID: app.rawValue)
      }
    }
  }

  private func setOn(_ value: Bool) {
    on = value
    UserDefaults.standard.set(value, forKey: Self.onKey)
  }

  // MARK: JSON mcpServers config (Antigravity, Claude Desktop, Claude Code, Cursor, Gemini CLI)

  nonisolated static func claudeServer(helper: String, clientID: String) -> [String: Any] {
    let env: [String: String] = [
      "VIDAGENT_BRIDGE_FILE": infoURL(clientID: clientID).path,
      "VIDAGENT_CONNECTOR": "1",
      "VIDAGENT_CONNECTOR_CLIENT": clientID,
    ]
    return ["command": helper, "args": [String](), "env": env]
  }

  /// A server entry this app wrote: its env says VIDAGENT_CONNECTOR "1" and its bridge file is in this app's own
  /// connectors folder. A person's own `vidagent`, or one another copy of VidAgent wrote, is never touched.
  nonisolated static func isOurs(_ entry: Any?) -> Bool {
    guard let env = (entry as? [String: Any])?["env"] as? [String: Any], env["VIDAGENT_CONNECTOR"] as? String == "1" else { return false }
    return isOurBridgeFile(env["VIDAGENT_BRIDGE_FILE"] as? String)
  }

  /// Whether a bridge file's path is one this app writes (a file in its connectors folder).
  nonisolated static func isOurBridgeFile(_ path: String?) -> Bool {
    guard let path, !path.isEmpty else { return false }
    return URL(fileURLWithPath: path).deletingLastPathComponent().standardizedFileURL.path == connectorsDir.standardizedFileURL.path
  }

  nonisolated static func hasOurJSONEntry(at url: URL, clientID: String) -> Bool {
    guard let config = readJSON(url),
          let servers = config["mcpServers"] as? [String: Any],
          let entry = servers["vidagent"] as? [String: Any],
          isOurs(entry) else { return false }
    let env = entry["env"] as? [String: Any]
    return (env?["VIDAGENT_CONNECTOR_CLIENT"] as? String) == clientID
      && (env?["VIDAGENT_BRIDGE_FILE"] as? String) == infoURL(clientID: clientID).path
  }

  nonisolated static func jsonHelper(at url: URL) -> String? {
    ((readJSON(url)?["mcpServers"] as? [String: Any])?["vidagent"] as? [String: Any])?["command"] as? String
  }

  nonisolated static func writeJSONServer(
    helper: String,
    to url: URL,
    appName: String,
    clientID: String
  ) throws {
    let exists = FileManager.default.fileExists(atPath: url.path)
    guard var config = readJSON(url) ?? (exists ? nil : [:]) else {
      throw err("\(appName)'s settings file couldn't be read, so it was left as it is.")
    }
    var servers = (config["mcpServers"] as? [String: Any]) ?? [:]
    if let theirs = servers["vidagent"], !isOurs(theirs) {
      throw err("\(appName) already has a server named vidagent, so it was left as it is.")
    }
    servers["vidagent"] = claudeServer(helper: helper, clientID: clientID)
    config["mcpServers"] = servers
    try writeJSON(config, to: url)
  }

  nonisolated static func removeJSONServer(at url: URL, clientID: String) throws {
    guard var config = readJSON(url), var servers = config["mcpServers"] as? [String: Any],
          let entry = servers["vidagent"] as? [String: Any],
          isOurs(entry) else { return }
    let env = entry["env"] as? [String: Any]
    if (env?["VIDAGENT_CONNECTOR_CLIENT"] as? String) != clientID { return }
    servers["vidagent"] = nil
    config["mcpServers"] = servers
    try writeJSON(config, to: url)
  }

  // MARK: ChatGPT and Codex: ~/.codex/config.toml › [mcp_servers.vidagent]
  //
  // Codex rewrites this file itself (`codex mcp add`, its settings), dropping comments and reshaping tables, so
  // VidAgent's server is found by what it is: the `mcp_servers.vidagent` table and its sub-tables, this app's when they
  // set VIDAGENT_CONNECTOR and name a bridge file in this app's connectors folder. A server of that name in any other
  // form, or without them, is the person's own (or another copy of VidAgent's) and is left as it is.

  enum CodexServer: Equatable { case none, ours, theirs }

  nonisolated static func tomlString(_ s: String) -> String {
    "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
  }

  nonisolated static func codexBlock(helper: String, clientID: String) -> String {
    [
      "[mcp_servers.vidagent]",
      "command = \(tomlString(helper))",
      "args = []",
      "",
      "[mcp_servers.vidagent.env]",
      "VIDAGENT_BRIDGE_FILE = \(tomlString(infoURL(clientID: clientID).path))",
      "VIDAGENT_CONNECTOR = \"1\"",
      "VIDAGENT_CONNECTOR_CLIENT = \(tomlString(clientID))",
    ].joined(separator: "\n")
  }

  nonisolated private static func parseTOMLStringValue(_ raw: Substring) -> String? {
    let trimmed = raw.trimmingCharacters(in: .whitespaces)
    if trimmed.hasPrefix("\"") {
      var out = ""
      var escaped = false
      for ch in trimmed.dropFirst() {
        if escaped {
          out.append(ch)
          escaped = false
        } else if ch == "\\" {
          escaped = true
        } else if ch == "\"" {
          return out
        } else {
          out.append(ch)
        }
      }
      return nil
    }
    if trimmed.hasPrefix("'"), let end = trimmed.dropFirst().firstIndex(of: "'") {
      return String(trimmed[trimmed.index(after: trimmed.startIndex)..<end])
    }
    return nil
  }

  nonisolated static func codexEnv(in text: String) -> [String: String] {
    var env: [String: String] = [:]
    var table: [String] = []
    for line in text.components(separatedBy: "\n") {
      if let path = tomlHeader(line) {
        table = path
        continue
      }
      let t = line.trimmingCharacters(in: .whitespaces)
      guard !t.isEmpty, !t.hasPrefix("#") else { continue }
      if table == ["mcp_servers", "vidagent", "env"] {
        let parts = t.split(separator: "=", maxSplits: 1)
        if parts.count == 2 {
          let key = parts[0].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
          if let val = parseTOMLStringValue(parts[1]) {
            env[key] = val
          }
        }
      } else if table == ["mcp_servers", "vidagent"] {
        // Support Codex rewriting `[mcp_servers.vidagent.env]` as an inline table `env = { KEY = "VAL", ... }`.
        let parts = t.split(separator: "=", maxSplits: 1)
        if parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces) == "env" {
          let rhs = parts[1].trimmingCharacters(in: .whitespaces)
          if let open = rhs.firstIndex(of: "{"), let close = rhs.lastIndex(of: "}"), open < close {
            let body = rhs[rhs.index(after: open)..<close]
            for pair in body.split(separator: ",") {
              let kv = pair.split(separator: "=", maxSplits: 1)
              if kv.count == 2 {
                let key = kv[0].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                if let val = parseTOMLStringValue(kv[1]) {
                  env[key] = val
                }
              }
            }
          }
        }
      }
    }
    return env
  }

  nonisolated static func codexMatches(in text: String, clientID: String) -> Bool {
    guard codexServer(in: text) == .ours else { return false }
    let env = codexEnv(in: text)
    return env["VIDAGENT_CONNECTOR"] == "1"
      && env["VIDAGENT_CONNECTOR_CLIENT"] == clientID
      && env["VIDAGENT_BRIDGE_FILE"] == infoURL(clientID: clientID).path
  }

  /// A line's table header as its key path ("[ mcp_servers . \"vidagent\" ]" → ["mcp_servers", "vidagent"]), or nil.
  nonisolated static func tomlHeader(_ line: String) -> [String]? {
    let t = line.trimmingCharacters(in: .whitespaces)
    guard t.hasPrefix("["), !t.hasPrefix("[["), let close = t.firstIndex(of: "]") else { return nil }
    let after = t[t.index(after: close)...].trimmingCharacters(in: .whitespaces)
    guard after.isEmpty || after.hasPrefix("#") else { return nil }
    return t[t.index(after: t.startIndex)..<close].split(separator: ".")
      .map { $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'")) }
  }

  nonisolated static func isVidAgentTable(_ path: [String]) -> Bool { path.count >= 2 && path[0] == "mcp_servers" && path[1] == "vidagent" }

  /// Whether the config has a `vidagent` server, and whose.
  nonisolated static func codexServer(in text: String) -> CodexServer {
    var table: [String] = [], inOurs = false, found = false, connector = false
    for line in text.components(separatedBy: "\n") {
      if let path = tomlHeader(line) {
        table = path
        inOurs = isVidAgentTable(path)
        if inOurs { found = true }
        continue
      }
      let t = line.trimmingCharacters(in: .whitespaces)
      if inOurs {
        if t.hasPrefix("VIDAGENT_CONNECTOR") || t.contains("VIDAGENT_CONNECTOR =") || t.contains("VIDAGENT_CONNECTOR=") { connector = true }
        continue
      }
      // the other forms: `vidagent = {…}` under [mcp_servers], dotted keys `mcp_servers.vidagent… =` elsewhere
      let key = t.split(separator: "=", maxSplits: 1).first.map { $0.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "\"", with: "") } ?? ""
      if table == ["mcp_servers"], key == "vidagent" || key.hasPrefix("vidagent.") { return .theirs }
      if key.hasPrefix("mcp_servers.vidagent") || (table.isEmpty && key == "mcp_servers" && t.contains("vidagent")) { return .theirs }
    }
    guard found else { return .none }
    return connector && isOurBridgeFile(codexEnv(in: text)["VIDAGENT_BRIDGE_FILE"]) ? .ours : .theirs
  }

  /// The config's text without VidAgent's server: its `mcp_servers.vidagent` tables (each header and its lines, up to
  /// the next other header), with the blank lines round them closed up.
  nonisolated static func withoutCodexServer(_ text: String) -> String {
    var out: [String] = [], skipping = false
    for line in text.components(separatedBy: "\n") {
      if let path = tomlHeader(line) { skipping = isVidAgentTable(path) }
      if !skipping { out.append(line) }
    }
    // no run of more than one blank line, and none at the end beyond the file's last newline
    var squeezed: [String] = []
    for line in out where !(line.trimmingCharacters(in: .whitespaces).isEmpty && (squeezed.last?.trimmingCharacters(in: .whitespaces).isEmpty ?? true)) {
      squeezed.append(line)
    }
    while let last = squeezed.last, last.trimmingCharacters(in: .whitespaces).isEmpty { squeezed.removeLast() }
    return squeezed.isEmpty ? "" : squeezed.joined(separator: "\n") + "\n"
  }

  /// The config's text with VidAgent's server in it (replacing VidAgent's own), or nil when the person has a
  /// `vidagent` server of their own.
  nonisolated static func withCodexServer(_ text: String, helper: String, clientID: String) -> String? {
    if codexServer(in: text) == .theirs { return nil }
    let rest = withoutCodexServer(text)
    return (rest.isEmpty ? "" : rest + "\n") + codexBlock(helper: helper, clientID: clientID) + "\n"
  }

  private static func writeCodex(helper: String, clientID: String) throws {
    let url = codexConfigURL
    let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    guard let next = withCodexServer(text, helper: helper, clientID: clientID) else {
      throw err("Codex's config.toml already has a server named vidagent, so it was left as it is.")
    }
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try backUpOnce(url)
    try next.write(to: url.resolvingSymlinksInPath(), atomically: true, encoding: .utf8)
  }

  nonisolated private static func removeCodex(clientID: String) throws {
    let url = codexConfigURL
    guard let text = try? String(contentsOf: url, encoding: .utf8), codexServer(in: text) == .ours else { return }
    if codexEnv(in: text)["VIDAGENT_CONNECTOR_CLIENT"] != clientID { return }
    try withoutCodexServer(text).write(to: url.resolvingSymlinksInPath(), atomically: true, encoding: .utf8)
  }

  // MARK: files

  nonisolated private static func readJSON(_ url: URL) -> [String: Any]? {
    guard let data = try? Data(contentsOf: url) else { return nil }
    if data.isEmpty { return [:] }
    return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
  }

  nonisolated private static func writeJSON(_ obj: [String: Any], to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try backUpOnce(url)
    let data = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    try data.write(to: url.resolvingSymlinksInPath(), options: .atomic)
  }

  /// The settings file as it was before VidAgent first changed it, kept beside it (<name>.before-vidagent).
  nonisolated private static func backUpOnce(_ url: URL) throws {
    let fm = FileManager.default
    let backup = url.appendingPathExtension("before-vidagent")
    guard fm.fileExists(atPath: url.path), !fm.fileExists(atPath: backup.path) else { return }
    try fm.copyItem(at: url, to: backup)
  }

  nonisolated private static func err(_ s: String) -> NSError { NSError(domain: "LocalConnector", code: 1, userInfo: [NSLocalizedDescriptionKey: s]) }
}
