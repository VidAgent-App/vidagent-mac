// Edit Pilot session & local provider controller for the Mac desktop editor.
// Coordinates generation-guarded provider detection & live model discovery, Favorites, validated Custom Model IDs,
// reasoning/effort selection, Keychain-backed custom binary paths, official CLI installation & browser OAuth
// sign-in, Keychain API-key fallback, async localhost timeline bridge, run-ID isolation, and stack-verified Undo.
import Foundation
import SwiftUI
import UIKit
import VideoAgentCore

@MainActor @Observable
final class LocalAIManager {
  private static let providerPrefKey = "macEditPilot.provider.v1"
  private static let modelPrefPrefix = "macEditPilot.model.v2."
  private static let effortPrefPrefix = "macEditPilot.effort.v1."
  private static let customModelsPrefPrefix = "macEditPilot.customModels.v1."
  private static let favoritesPrefKey = "macEditPilot.favoriteModels.v1"
  private static let askFirstPrefKey = "macEditPilot.askBeforeEditing.v1"

  struct PendingConsent: Equatable, Sendable {
    let prompt: String
    let provider: LocalAIProviderID
    let applyMessageID: UUID?

    init(prompt: String, provider: LocalAIProviderID, applyMessageID: UUID? = nil) {
      self.prompt = prompt
      self.provider = provider
      self.applyMessageID = applyMessageID
    }
  }

  /// A message typed while a turn was running: it goes when the turn finishes (not after a Stop: then it waits for Send).
  struct QueuedPrompt: Identifiable, Equatable, Sendable {
    let id = UUID()
    let text: String
  }

  struct FavoriteModelEntry: Identifiable, Hashable, Sendable {
    let provider: LocalAIProviderID
    let model: LocalAIModelOption
    var id: String { "\(provider.rawValue):\(model.id)" }
  }

  var selectedProvider: LocalAIProviderID = .claude
  var selectedModels: [LocalAIProviderID: String] = [:]
  var selectedEfforts: [LocalAIProviderID: String] = [:]
  var customModels: [LocalAIProviderID: [String]] = [:]
  var favoriteKeys: Set<String> = []

  var liveModels: [LocalAIProviderID: [LocalAIModelOption]] = [:]
  var modelSources: [LocalAIProviderID: String] = [:]
  var discoveringModels: Set<LocalAIProviderID> = []

  var statuses: [LocalAIProviderID: LocalAIProviderStatus] = {
    var map: [LocalAIProviderID: LocalAIProviderStatus] = [:]
    for id in LocalAIProviderID.allCases {
      map[id] = LocalAIProviderStatus(id: id)
    }
    return map
  }()

  var detecting = false
  var signingInProvider: LocalAIProviderID?
  /// Tracks which provider owns `setupLog` / `setupError` so errors never bleed across provider cards.
  var setupOwnerProvider: LocalAIProviderID?
  var setupLog: [String] = []
  var setupError: String?
  var signInPromptText: String?
  var signInAuthURL: URL?
  var signInCodeSubmitted = false
  var signInCodeFeedback: String?
  var binaryPathError: [LocalAIProviderID: String] = [:]

  var messages: [LocalAIChatMessage] = []
  var working = false
  var statusHint = ""
  var pendingConsent: PendingConsent?
  var queued: [QueuedPrompt] = []

  /// A picture waiting to go with the next message.
  struct Attachment: Identifiable, Equatable {
    let id = UUID()
    let jpeg: Data
    let thumbnail: UIImage
  }
  var attachments: [Attachment] = []

  /// "Ask before editing": each turn only looks and replies with a plan; Apply lets it make the edits.
  var askBeforeEditing: Bool = UserDefaults.standard.bool(forKey: LocalAIManager.askFirstPrefKey) {
    didSet { UserDefaults.standard.set(askBeforeEditing, forKey: Self.askFirstPrefKey) }
  }

  /// Where the timeline was when each assistant turn began (its undo depth and cut), for "Revert to before this":
  /// kept for this editor session only, as the undo history is.
  @ObservationIgnored private var turnBaselines: [UUID: (depth: Int, cut: TimelineCut)] = [:]
  @ObservationIgnored private var activeTurnPlanOnly = false
  #if DEBUG
  /// Edit Pilot's eval run: every turn may edit, whatever the person's "Ask before editing" says (left unchanged).
  @ObservationIgnored var evalIgnoresAskFirst = false
  #endif

  /// This project's saved chats, newest first (EditPilotChatStore), and the one on screen.
  var chatSummaries: [EditPilotChatSummary] = []
  var currentChatID = UUID()
  var currentChatTitle = ""
  @ObservationIgnored private var chatStore: EditPilotChatStore?
  @ObservationIgnored private var chatProject: String?
  @ObservationIgnored private var currentChatCreatedAt = Date()

  @ObservationIgnored private var sessionIDs: [LocalAIProviderID: String] = [:]
  @ObservationIgnored private var activeRunID: String?
  @ObservationIgnored private var activeSetupRunID: String?
  @ObservationIgnored private var activeAssistantMessageID: UUID?
  @ObservationIgnored private var activeTurnBridgeUndoPushes: Int = 0
  @ObservationIgnored private var activeTurnHadBridgeCalls: Bool = false
  @ObservationIgnored private var detectGeneration: Int = 0
  @ObservationIgnored private var discoverGeneration: [LocalAIProviderID: Int] = [:]
  @ObservationIgnored private weak var model: TimelineEditorModel?
  @ObservationIgnored private weak var desktop: MacEditorState?
  @ObservationIgnored private let bridge = LocalTimelineBridge()
  @ObservationIgnored private var didInitialDetect = false

  init() {
    if let saved = UserDefaults.standard.string(forKey: Self.providerPrefKey),
       let id = LocalAIProviderID(rawValue: saved) {
      selectedProvider = id
    } else {
      selectedProvider = .claude
    }

    if let favs = UserDefaults.standard.stringArray(forKey: Self.favoritesPrefKey) {
      favoriteKeys = Set(favs)
    }

    for id in LocalAIProviderID.allCases {
      if let m = UserDefaults.standard.string(forKey: Self.modelPrefPrefix + id.rawValue), !m.isEmpty {
        selectedModels[id] = m
      }
      if let e = UserDefaults.standard.string(forKey: Self.effortPrefPrefix + id.rawValue), !e.isEmpty {
        selectedEfforts[id] = e
      }
      if let rawCustom = UserDefaults.standard.stringArray(forKey: Self.customModelsPrefPrefix + id.rawValue) {
        var seen = Set<String>()
        let cleaned = rawCustom.compactMap { slug -> String? in
          let t = slug.trimmingCharacters(in: .whitespacesAndNewlines)
          guard LocalAIModelCatalog.isValidModelSlug(t), seen.insert(t.lowercased()).inserted else { return nil }
          return t
        }
        customModels[id] = cleaned
      }
    }
  }

  var activeStatus: LocalAIProviderStatus {
    statuses[selectedProvider] ?? LocalAIProviderStatus(id: selectedProvider)
  }

  var pluginAvailable: Bool { LocalAIHostLoader.available }

  var isSettingUp: Bool {
    signingInProvider != nil
  }

  func isSettingUp(_ id: LocalAIProviderID) -> Bool {
    signingInProvider == id
  }

  func status(for id: LocalAIProviderID) -> LocalAIProviderStatus {
    statuses[id] ?? LocalAIProviderStatus(id: id)
  }

  // MARK: - Dynamic Model Catalog, Favorites, Custom Models & Reasoning Effort

  func models(for id: LocalAIProviderID) -> [LocalAIModelOption] {
    LocalAIModelCatalog.merge(
      provider: id,
      live: liveModels[id] ?? [],
      customIDs: customModels[id] ?? []
    )
  }

  /// Always resolves to a model ID present in `models(for: id)` so checkmarks, badges, and runtime match 1:1.
  func selectedModel(for id: LocalAIProviderID) -> String {
    let list = models(for: id)
    if let saved = selectedModels[id], !saved.isEmpty {
      if let exact = list.first(where: { $0.id.caseInsensitiveCompare(saved) == .orderedSame }) {
        return exact.id
      }
    }
    return list.first(where: \.isDefault)?.id ?? list.first?.id ?? "default"
  }

  func selectedModelOption(for id: LocalAIProviderID) -> LocalAIModelOption {
    let list = models(for: id)
    let chosenID = selectedModel(for: id)
    return list.first(where: { $0.id == chosenID })
      ?? list.first
      ?? LocalAIModelOption(id: chosenID, label: chosenID)
  }

  func setSelectedModel(_ modelID: String, for id: LocalAIProviderID) {
    selectedModels[id] = modelID
    UserDefaults.standard.set(modelID, forKey: Self.modelPrefPrefix + id.rawValue)
    let opt = selectedModelOption(for: id)
    if !opt.efforts.isEmpty, let cur = selectedEfforts[id], !opt.efforts.contains(cur) {
      let fallback = opt.defaultEffort ?? opt.efforts.first ?? ""
      selectedEfforts[id] = fallback
      UserDefaults.standard.set(fallback, forKey: Self.effortPrefPrefix + id.rawValue)
    }
  }

  func pickModel(provider id: LocalAIProviderID, modelID: String) {
    selectProvider(id)
    setSelectedModel(modelID, for: id)
  }

  func selectedEffort(for id: LocalAIProviderID) -> String? {
    let opt = selectedModelOption(for: id)
    guard !opt.efforts.isEmpty else { return nil }
    if let saved = selectedEfforts[id], opt.efforts.contains(saved) {
      return saved
    }
    return opt.defaultEffort ?? opt.efforts.first
  }

  func setSelectedEffort(_ effort: String, for id: LocalAIProviderID) {
    selectedEfforts[id] = effort
    UserDefaults.standard.set(effort, forKey: Self.effortPrefPrefix + id.rawValue)
  }

  static func favoriteKey(provider: LocalAIProviderID, modelID: String) -> String {
    "\(provider.rawValue):\(modelID)"
  }

  func isFavorite(provider: LocalAIProviderID, modelID: String) -> Bool {
    favoriteKeys.contains(Self.favoriteKey(provider: provider, modelID: modelID))
  }

  func toggleFavorite(provider: LocalAIProviderID, modelID: String) {
    let key = Self.favoriteKey(provider: provider, modelID: modelID)
    if favoriteKeys.contains(key) {
      favoriteKeys.remove(key)
    } else {
      favoriteKeys.insert(key)
    }
    UserDefaults.standard.set(Array(favoriteKeys).sorted(), forKey: Self.favoritesPrefKey)
  }

  func favoriteEntries() -> [FavoriteModelEntry] {
    var out: [FavoriteModelEntry] = []
    for p in LocalAIProviderID.allCases {
      for m in models(for: p) where isFavorite(provider: p, modelID: m.id) {
        out.append(FavoriteModelEntry(provider: p, model: m))
      }
    }
    return out
  }

  /// Validates and adds a custom model ID (or selects the canonical existing model if already present).
  @discardableResult
  func addCustomModel(_ rawID: String, for id: LocalAIProviderID) -> Bool {
    let trimmed = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
    guard LocalAIModelCatalog.isValidModelSlug(trimmed) else { return false }

    // If a live or catalog model already matches case-insensitively, select its canonical ID instead of duplicating.
    if let existing = models(for: id).first(where: { $0.id.caseInsensitiveCompare(trimmed) == .orderedSame }) {
      setSelectedModel(existing.id, for: id)
      return true
    }

    var list = customModels[id] ?? []
    if !list.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
      list.append(trimmed)
      customModels[id] = list
      UserDefaults.standard.set(list, forKey: Self.customModelsPrefPrefix + id.rawValue)
    }
    setSelectedModel(trimmed, for: id)
    return true
  }

  func removeCustomModel(_ modelID: String, for id: LocalAIProviderID) {
    var list = customModels[id] ?? []
    list.removeAll { $0 == modelID }
    customModels[id] = list
    UserDefaults.standard.set(list, forKey: Self.customModelsPrefPrefix + id.rawValue)
    if selectedModels[id] == modelID {
      selectedModels.removeValue(forKey: id)
      UserDefaults.standard.removeObject(forKey: Self.modelPrefPrefix + id.rawValue)
    }
  }

  func customBinaryPath(for id: LocalAIProviderID) -> String {
    status(for: id).customBinaryPath
  }

  /// Stores custom binary path in the Data Protection Keychain inside `VALocalAIHost` (never plain UserDefaults).
  func setCustomBinaryPath(_ path: String, for id: LocalAIProviderID) {
    guard let host = LocalAIHostLoader.shared else { return }
    let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
    binaryPathError[id] = nil

    host.setCustomBinaryPath(id.rawValue as NSString, path: trimmed.isEmpty ? nil : (trimmed as NSString)) { [weak self] result in
      Task { @MainActor [weak self] in
        guard let self else { return }
        let ok = (result["ok"] as? Bool) ?? false
        let err = (result["error"] as? String) ?? ""
        self.binaryPathError[id] = ok ? nil : (err.isEmpty ? "Invalid CLI binary path." : err)
        if let dict = result["status"] as? [String: Any] {
          self.statuses[id] = LocalAIProviderStatus(id: id, dict: dict)
        }
        // Clear stale live models & force a fresh discovery for the updated binary
        self.liveModels.removeValue(forKey: id)
        self.modelSources.removeValue(forKey: id)
        if self.status(for: id).ready {
          self.refreshModels(for: id, force: true)
        }
      }
    }
  }

  func modelSourceLabel(for id: LocalAIProviderID) -> String {
    switch modelSources[id] {
    case "live": return "Live from CLI"
    case "cache": return "CLI cache"
    case "api": return "Live from API"
    default: return "Catalog"
    }
  }

  func selectProvider(_ id: LocalAIProviderID) {
    guard selectedProvider != id else { return }
    selectedProvider = id
    UserDefaults.standard.set(id.rawValue, forKey: Self.providerPrefKey)
  }

  func attach(model: TimelineEditorModel, desktop: MacEditorState) {
    self.model = model
    self.desktop = desktop
    if chatProject != model.store.name { openProjectChats(model.store.name) }
    bridge.onToolEvent = { [weak self] step in
      self?.recordToolStep(step)
    }
    bridge.onOutsideToolEvent = { [weak self] step in
      self?.recordOutsideStep(step)
    }
    bridge.onUndoDelta = { [weak self] delta in
      guard let self, self.working else { return }
      if delta > 0 {
        self.activeTurnBridgeUndoPushes += delta
      } else {
        self.activeTurnBridgeUndoPushes = max(0, self.activeTurnBridgeUndoPushes + delta)
      }
    }
    bridge.attachEditor(model: model, desktop: desktop)
    startLocalConnector()
    if !didInitialDetect {
      didInitialDetect = true
      refreshProviders(autoPickReady: UserDefaults.standard.string(forKey: Self.providerPrefKey) == nil)
    }
  }

  func detach() {
    stop()
    saveCurrentChat()
    cancelSetup()
    if let withdrawnObserver { NotificationCenter.default.removeObserver(withdrawnObserver) }
    withdrawnObserver = nil
    if let revokedObserver { NotificationCenter.default.removeObserver(revokedObserver) }
    revokedObserver = nil
    LocalConnector.shared.withdraw(port: bridge.port)
    bridge.stop()
    bridge.onToolEvent = nil
    bridge.onOutsideToolEvent = nil
    bridge.onUndoDelta = nil
    model = nil
    desktop = nil
  }

  // MARK: - Generation-Guarded Provider Detection & Live Model Discovery

  func refreshProviders(autoPickReady: Bool = false) {
    guard let host = LocalAIHostLoader.shared else {
      detecting = false
      return
    }
    detectGeneration &+= 1
    let gen = detectGeneration
    detecting = true

    host.detectProviders { [weak self] raw in
      Task { @MainActor [weak self] in
        guard let self, self.detectGeneration == gen else { return }
        self.detecting = false
        for id in LocalAIProviderID.localProviders {
          if let dict = raw[id.rawValue] as? [String: Any] {
            var st = LocalAIProviderStatus(id: id, dict: dict)
            // Preserve previously discovered accountEmail ONLY while signed in via account auth (not signed out or API key)
            if st.signedIn && st.authSummary != "API key" && st.accountEmail.isEmpty,
               let prevEmail = self.statuses[id]?.accountEmail, !prevEmail.isEmpty {
              st.accountEmail = prevEmail
            }
            self.statuses[id] = st
            self.binaryPathError[id] = st.binaryError.isEmpty ? nil : st.binaryError

            if let cachedRaw = dict["cachedModels"] as? [[String: Any]], !cachedRaw.isEmpty, (self.liveModels[id] ?? []).isEmpty {
              let parsed = cachedRaw.compactMap(LocalAIModelOption.fromHostDict)
              if !parsed.isEmpty {
                self.liveModels[id] = parsed
                self.modelSources[id] = "cache"
              }
            }

            // (the live model list asks the provider: only once the person has allowed AI Edit; the picker asks for
            // it itself when it's opened)
            if st.ready, LocalAIConsent.shared.granted {
              self.refreshModels(for: id)
            }
          }
        }
        if autoPickReady {
          if let ready = LocalAIProviderID.localProviders.first(where: { self.status(for: $0).ready }) {
            self.selectProvider(ready)
          }
        }
      }
    }
  }

  func refreshModels(for id: LocalAIProviderID, force: Bool = false) {
    guard let host = LocalAIHostLoader.shared else { return }
    if !force && discoveringModels.contains(id) { return }
    let nextGen = (discoverGeneration[id] ?? 0) &+ 1
    discoverGeneration[id] = nextGen
    discoveringModels.insert(id)

    host.discoverModels(id.rawValue as NSString) { [weak self] raw in
      Task { @MainActor [weak self] in
        guard let self, self.discoverGeneration[id] == nextGen else { return }
        self.discoveringModels.remove(id)
        if let email = raw["accountEmail"] as? String, !email.isEmpty, self.status(for: id).signedIn {
          self.statuses[id]?.accountEmail = email
        }
        if let rawList = raw["models"] as? [[String: Any]], !rawList.isEmpty {
          let parsed = rawList.compactMap(LocalAIModelOption.fromHostDict)
          if !parsed.isEmpty {
            self.liveModels[id] = parsed
            self.modelSources[id] = (raw["source"] as? String) ?? "live"
          }
        }
      }
    }
  }

  func signIn(_ id: LocalAIProviderID, apiKey: String? = nil) {
    guard let host = LocalAIHostLoader.shared else { return }
    cancelSetup()
    setupOwnerProvider = id
    signingInProvider = id
    setupLog = [apiKey == nil ? "Launching \(id.displayName) sign-in…" : "Saving API key to macOS Keychain…"]
    setupError = nil
    signInPromptText = nil
    signInAuthURL = nil
    signInCodeSubmitted = false
    signInCodeFeedback = nil

    var issuedRunID = ""
    issuedRunID = host.signInProvider(
      id.rawValue as NSString,
      apiKey: apiKey.map { $0 as NSString },
      onOutput: { [weak self] line in
        let expected = issuedRunID
        let text = line as String
        Task { @MainActor [weak self] in
          guard let self, self.activeSetupRunID == expected, self.signingInProvider == id else { return }
          self.handleSignInOutputLine(text, provider: id)
        }
      },
      onDone: { [weak self] result in
        let expected = issuedRunID
        Task { @MainActor [weak self] in
          guard let self, self.activeSetupRunID == expected else { return }
          self.signingInProvider = nil
          self.activeSetupRunID = nil
          self.signInPromptText = nil
          self.signInAuthURL = nil
          self.signInCodeSubmitted = false
          self.signInCodeFeedback = nil
          if let dict = result["status"] as? [String: Any] {
            self.statuses[id] = LocalAIProviderStatus(id: id, dict: dict)
          }
          let ok = (result["ok"] as? Bool) ?? false
          if ok {
            self.appendSetupLog("Signed in to \(id.displayName).")
            self.setupError = nil
            self.refreshModels(for: id, force: true)
          } else {
            let err = (result["error"] as? String) ?? "Sign-in did not finish."
            self.setupError = err
            self.appendSetupLog(err)
          }
        }
      }
    ) as String
    activeSetupRunID = issuedRunID
  }

  /// Sends a pasted OAuth/authorization code directly to the active interactive CLI sign-in process.
  @discardableResult
  func submitSignInCode(_ rawCode: String) -> Bool {
    guard let code = Self.sanitizeSignInCode(rawCode) else {
      signInCodeFeedback = "Paste a single-line sign-in code from your browser."
      return false
    }
    guard let runID = activeSetupRunID, signingInProvider != nil, let host = LocalAIHostLoader.shared else {
      signInCodeFeedback = "Sign-in is no longer waiting for a code. Click Sign in to try again."
      return false
    }
    let sent = host.sendSignInInput(runID as NSString, text: code as NSString)
    if sent {
      signInCodeSubmitted = true
      signInCodeFeedback = nil
      appendSetupLog("Code submitted — verifying sign-in…")
      // Re-enable submit after 3.5s if the CLI is still waiting (e.g., unrecognized retry message).
      let expectedRun = runID
      Task { @MainActor [weak self] in
        try? await Task.sleep(for: .milliseconds(3500))
        guard let self, self.activeSetupRunID == expectedRun, self.signInCodeSubmitted else { return }
        self.signInCodeSubmitted = false
      }
      return true
    } else {
      signInCodeSubmitted = false
      signInCodeFeedback = "Couldn't send code to the sign-in session. Click Sign in to start a fresh attempt."
      return false
    }
  }

  private func handleSignInOutputLine(_ raw: String, provider: LocalAIProviderID) {
    let trimmed = Self.stripANSI(raw).trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    appendSetupLog(trimmed)

    if signInAuthURL == nil, let url = Self.extractTrustedAuthURL(from: trimmed, provider: provider) {
      signInAuthURL = url
    }

    if Self.isSignInCodePrompt(trimmed) {
      signInPromptText = trimmed
      signInCodeSubmitted = false
    }

    let lower = trimmed.lowercased()
    if lower.contains("couldn't log in")
        || lower.contains("wasn't accepted")
        || lower.contains("invalid code")
        || lower.contains("code expired")
        || lower.contains("authentication failed") {
      signInCodeSubmitted = false
      signInCodeFeedback = trimmed
    }
  }

  nonisolated static func stripANSI(_ s: String) -> String {
    let noOSC = s.replacingOccurrences(of: "\\x1B\\][^\\x07\\x1B]*(?:\\x07|\\x1B\\\\)", with: "", options: .regularExpression)
    return noOSC.replacingOccurrences(of: "\\x1B\\[[0-?]*[ -/]*[@-~]", with: "", options: .regularExpression)
  }

  nonisolated static func sanitizeSignInCode(_ raw: String) -> String? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    guard !trimmed.unicodeScalars.contains(where: { s in
      s.value < 0x20 || s.value == 0x7F || (s.value >= 0x80 && s.value <= 0x9F) || s.value == 0x2028 || s.value == 0x2029
    }) else { return nil }
    guard trimmed.utf8.count <= 4095 else { return nil }
    return trimmed
  }

  nonisolated static func isSignInCodePrompt(_ line: String) -> Bool {
    let lower = stripANSI(line).lowercased()
    let markers = [
      "paste code",
      "paste the code",
      "enter code",
      "enter the code",
      "authorization code",
      "verification code",
      "auth code",
      "paste token",
      "enter token",
      "code here if prompted"
    ]
    return markers.contains(where: { lower.contains($0) })
  }

  nonisolated static func extractTrustedAuthURL(from line: String, provider: LocalAIProviderID? = nil) -> URL? {
    let cleaned = stripANSI(line)
    guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
    let ns = cleaned as NSString
    let matches = detector.matches(in: cleaned, range: NSRange(location: 0, length: ns.length))
    let allowedHostsByProvider: [LocalAIProviderID: Set<String>] = [
      .claude: ["claude.ai", "console.anthropic.com", "platform.claude.com"],
      .codex: ["auth.openai.com", "chatgpt.com"],
      .grok: ["auth.x.ai", "accounts.x.ai", "x.ai"],
      .gemini: ["accounts.google.com"]
    ]
    let allowedHosts: Set<String>
    if let provider {
      allowedHosts = allowedHostsByProvider[provider] ?? []
    } else {
      allowedHosts = allowedHostsByProvider.values.reduce(into: Set<String>()) { $0.formUnion($1) }
    }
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

  func clearAPIKey(_ id: LocalAIProviderID) {
    guard let host = LocalAIHostLoader.shared else { return }
    host.clearAPIKey(id.rawValue as NSString) { [weak self] result in
      Task { @MainActor [weak self] in
        guard let self else { return }
        if let dict = result["status"] as? [String: Any] {
          self.statuses[id] = LocalAIProviderStatus(id: id, dict: dict)
        }
      }
    }
  }

  func cancelSetup() {
    if let runID = activeSetupRunID {
      activeSetupRunID = nil
      LocalAIHostLoader.shared?.cancelRun(runID as NSString)
    }
    signingInProvider = nil
    signInPromptText = nil
    signInAuthURL = nil
    signInCodeSubmitted = false
    signInCodeFeedback = nil
  }

  private func appendSetupLog(_ line: String) {
    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    setupLog.append(trimmed)
    if setupLog.count > 40 {
      setupLog.removeFirst(setupLog.count - 40)
    }
  }

  // MARK: - Chat Execution

  func send(_ rawText: String) {
    let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty, !working else { return }
    let provider = selectedProvider

    if !LocalAIConsent.shared.granted {
      pendingConsent = PendingConsent(prompt: text, provider: provider)
      return
    }
    startLocalTurn(text, provider: provider)
  }

  /// Adds a pasted or dropped picture to the next message (up to 4), shrunk to 1600px on its long side.
  func addAttachment(_ image: UIImage) {
    guard attachments.count < 4 else { return }
    let maxSide: CGFloat = 1600
    let size = image.size
    let scale = min(1, maxSide / max(size.width, size.height, 1))
    let target = CGSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let resized = UIGraphicsImageRenderer(size: target, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: target)) }
    guard let jpeg = resized.jpegData(compressionQuality: 0.82) else { return }
    let thumbSide: CGFloat = 96
    let tScale = min(1, thumbSide / max(target.width, target.height))
    let tSize = CGSize(width: max(1, target.width * tScale), height: max(1, target.height * tScale))
    let thumb = UIGraphicsImageRenderer(size: tSize).image { _ in resized.draw(in: CGRect(origin: .zero, size: tSize)) }
    attachments.append(Attachment(jpeg: jpeg, thumbnail: thumb))
  }

  func removeAttachment(_ id: UUID) {
    attachments.removeAll { $0.id == id }
  }

  /// Runs the plan an ask-before-editing turn proposed: the next turn may make the edits.
  func applyPlan(messageID: UUID) {
    guard !working, let idx = messages.firstIndex(where: { $0.id == messageID }), messages[idx].awaitingApply == true else { return }
    if !LocalAIConsent.shared.granted {
      pendingConsent = PendingConsent(prompt: "Go ahead and make those edits now.", provider: messages[idx].provider, applyMessageID: messageID)
      return
    }
    messages[idx].awaitingApply = false
    startLocalTurn("Go ahead and make those edits now.", provider: messages[idx].provider, allowEdits: true)
  }

  /// Whether "Revert to before this" can still take the timeline back to where it was when this turn began.
  func canRevert(messageID: UUID) -> Bool {
    guard !working, let model, let base = turnBaselines[messageID] else { return false }
    return model.undo.count > base.depth
  }

  /// Takes the timeline back to where it was when this turn began: undoes this turn's edits and everything after it,
  /// the person's own included. Refused when the undo history no longer reaches that point unchanged.
  @discardableResult
  func revert(toBefore messageID: UUID) -> Bool {
    guard canRevert(messageID: messageID), let model, let base = turnBaselines[messageID],
          model.undo.indices.contains(base.depth), model.undo[base.depth].cut == base.cut else {
      statusHint = ""
      return false
    }
    let steps = model.undo.count - base.depth
    for _ in 0..<steps { model.undoLast() }
    if let idx = messages.firstIndex(where: { $0.id == messageID }) {
      for i in idx..<messages.count where messages[i].undoCount > 0 || messages[i].role == .assistant {
        if messages[i].undoCount > 0 { messages[i].undone = true }
      }
    }
    saveCurrentChat()
    return true
  }

  /// Shows Edit Pilot's notice without a message waiting (the "Review" chip): Allow then only records the yes.
  func reviewConsent() {
    guard pendingConsent == nil else { return }
    pendingConsent = PendingConsent(prompt: "", provider: selectedProvider)
  }

  /// The local connector's Add before the one-time notice was allowed: the notice shows in Edit Pilot's panel.
  func requestConsentForConnector() {
    reviewConsent()
    desktop?.showAIChat = true
  }

  func confirmConsentAndSend() {
    LocalAIConsent.shared.grant()
    if LocalConnector.shared.on {
      if let model, let desktop {
        bridge.attachEditor(model: model, desktop: desktop)
        startLocalConnector()
      } else {
        LocalConnector.shared.startLibraryBridgeIfNeeded()
      }
    }
    if LocalConnection.shared.enabled {
      LocalConnection.shared.startIfEnabled()
    }
    guard let pending = pendingConsent else { return }
    pendingConsent = nil
    if let applyID = pending.applyMessageID {
      applyPlan(messageID: applyID)
      return
    }
    guard !pending.prompt.isEmpty else { return }
    if selectedProvider != pending.provider {
      selectProvider(pending.provider)
    }
    startLocalTurn(pending.prompt, provider: pending.provider)
  }

  func cancelConsent() {
    pendingConsent = nil
  }

  private func startLocalTurn(_ text: String, provider: LocalAIProviderID, allowEdits: Bool = false) {
    guard !working else { return }
    guard LocalAIConsent.shared.granted else {
      pendingConsent = PendingConsent(prompt: text, provider: provider)
      return
    }
    guard let host = LocalAIHostLoader.shared else {
      messages.append(LocalAIChatMessage(role: .user, text: text, provider: provider))
      messages.append(LocalAIChatMessage(
        role: .assistant,
        text: "",
        provider: provider,
        errorText: "Local AI plug-in isn't loaded in this build. Run the Mac app build."
      ))
      return
    }
    guard let model, let desktop else { return }

    var userMsg = LocalAIChatMessage(role: .user, text: text, provider: provider)
    let sentPictures = attachments.map(\.jpeg)
    attachments.removeAll()
    if !sentPictures.isEmpty { userMsg.attachmentCount = sentPictures.count }
    var planOnly = askBeforeEditing && !allowEdits
    #if DEBUG
    if evalIgnoresAskFirst { planOnly = false }
    #endif
    var assistantMsg = LocalAIChatMessage(role: .assistant, text: "", provider: provider)
    if planOnly { assistantMsg.awaitingApply = true }
    for i in messages.indices where messages[i].awaitingApply == true { messages[i].awaitingApply = false }
    messages.append(userMsg)
    messages.append(assistantMsg)
    turnBaselines[assistantMsg.id] = (model.undo.count, model.cut)
    activeTurnPlanOnly = planOnly
    bridge.attachments = sentPictures
    bridge.planOnly = planOnly
    if currentChatTitle.isEmpty { currentChatTitle = EditPilotChat.title(from: text) }
    saveCurrentChat()
    activeAssistantMessageID = assistantMsg.id
    activeTurnBridgeUndoPushes = 0
    activeTurnHadBridgeCalls = false
    working = true
    statusHint = "Starting local bridge…"

    let pendingRunToken = "starting-\(UUID().uuidString)"
    activeRunID = pendingRunToken

    Task { @MainActor [weak self] in
      guard let self, self.activeRunID == pendingRunToken else { return }

      do {
        try await self.bridge.start(model: model, desktop: desktop)
      } catch {
        guard self.activeRunID == pendingRunToken else { return }
        self.working = false
        self.statusHint = ""
        self.activeRunID = nil
        self.activeAssistantMessageID = nil
        if let idx = self.messages.firstIndex(where: { $0.id == assistantMsg.id }) {
          self.messages[idx].errorText = "Couldn't start local timeline bridge: \(error.localizedDescription)"
        }
        return
      }

      guard self.activeRunID == pendingRunToken else { return }
      let chosenModel = self.selectedModelOption(for: provider)
      self.statusHint = "Thinking with \(chosenModel.label)…"

      let systemPrompt = self.bridge.buildSystemPrompt(model: model, desktop: desktop)
      var promptToSend = self.buildTurnPrompt(userText: text, provider: provider)
      if !sentPictures.isEmpty {
        promptToSend += "\n\n[The person attached \(sentPictures.count) picture\(sentPictures.count == 1 ? "" : "s") to this message: look with view_attachment (index 0\(sentPictures.count > 1 ? "…\(sentPictures.count - 1)" : "")).]"
      }
      if planOnly {
        promptToSend += "\n\n[Ask before editing is on: look at whatever you need, then reply with a short numbered plan of the edits you'd make. Don't change the video in this turn; the person presses Apply to let you make them.]"
      }

      let request: [String: Any] = [
        "provider": provider.rawValue,
        "prompt": promptToSend,
        "systemPrompt": systemPrompt,
        "model": chosenModel.id,
        "effort": self.selectedEffort(for: provider) ?? "",
        "sessionId": self.sessionIDs[provider] ?? "",
        "workKey": self.currentChatID.uuidString,
        "bridgePort": self.bridge.port,
        "bridgeToken": self.bridge.token
      ]

      var issuedRunID = ""
      issuedRunID = host.runPrompt(
        request as NSDictionary,
        onEvent: { [weak self] ev in
          let expected = issuedRunID
          Task { @MainActor [weak self] in
            self?.handleStreamEvent(ev, runID: expected, provider: provider, messageID: assistantMsg.id)
          }
        },
        onDone: { [weak self] result in
          let expected = issuedRunID
          Task { @MainActor [weak self] in
            await self?.handleRunDone(result, runID: expected, provider: provider, messageID: assistantMsg.id)
          }
        }
      ) as String
      self.activeRunID = issuedRunID
    }
  }

  private func buildTurnPrompt(userText: String, provider: LocalAIProviderID) -> String {
    if provider == .claude, let sid = sessionIDs[.claude], !sid.isEmpty {
      return userText
    }
    let prior = messages.dropLast(2).suffix(12)
    guard !prior.isEmpty else { return userText }
    var lines = ["Recent AI Edit conversation context:"]
    for m in prior {
      let speaker = m.role == .user ? "User" : "Assistant"
      let snippet = String(m.text.prefix(1200))
      if !snippet.isEmpty { lines.append("\(speaker): \(snippet)") }
      if !m.steps.isEmpty {
        let stepSummary = m.steps.map(\.summary).joined(separator: "; ")
        lines.append("  [Timeline actions applied: \(stepSummary)]")
      }
    }
    lines.append("\nLatest user request:\n\(userText)")
    return lines.joined(separator: "\n")
  }

  private func handleStreamEvent(_ ev: NSDictionary, runID: String, provider: LocalAIProviderID, messageID: UUID) {
    guard activeRunID == runID,
          let idx = messages.firstIndex(where: { $0.id == messageID }) else { return }
    let type = (ev["type"] as? String) ?? ""
    switch type {
    case "session":
      if let sid = ev["sessionId"] as? String, !sid.isEmpty {
        sessionIDs[provider] = sid
      }
    case "status":
      if let s = ev["text"] as? String, !s.isEmpty { statusHint = s }
    case "delta":
      if let delta = ev["text"] as? String {
        messages[idx].text += delta
        statusHint = "Responding…"
      }
    case "replace":
      if let full = ev["text"] as? String {
        messages[idx].text = full
      }
    case "tool":
      if let name = ev["name"] as? String {
        let state = (ev["state"] as? String) ?? "running"
        statusHint = state == "running" ? "Running \(Self.friendlyToolName(name))…" : "Applying timeline edits…"
      }
    default:
      break
    }
  }

  private func handleRunDone(_ result: NSDictionary, runID: String, provider: LocalAIProviderID, messageID: UUID) async {
    guard activeRunID == runID else { return }
    var advanceQueue = true
    var retryFresh: (userID: UUID, text: String)?

    defer {
      if activeRunID == runID {
        activeRunID = nil
        activeAssistantMessageID = nil
        working = false
        statusHint = ""
        bridge.attachments = []
        bridge.planOnly = false
        if let retry = retryFresh {
          // The CLI couldn't find the session to resume (one it has since dropped, say): send the same message again
          // as a fresh session with the chat's history.
          messages.removeAll { $0.id == retry.userID || $0.id == messageID }
          let allowEdits = !activeTurnPlanOnly
          Task { @MainActor [weak self] in self?.startLocalTurn(retry.text, provider: provider, allowEdits: allowEdits) }
        } else {
          saveCurrentChat()
          if advanceQueue && !queued.isEmpty {
            Task { @MainActor [weak self] in self?.sendNextQueued() }
          }
        }
      }
    }

    if let sid = result["sessionId"] as? String, !sid.isEmpty {
      sessionIDs[provider] = sid
    }

    let ok = (result["ok"] as? Bool) ?? false
    let cancelled = (result["cancelled"] as? Bool) ?? false
    let errText = (result["error"] as? String) ?? ""
    if cancelled { advanceQueue = false }
    if !ok, !cancelled, sessionIDs[provider] != nil,
       errText.localizedCaseInsensitiveContains("no conversation found") || errText.localizedCaseInsensitiveContains("session not found"),
       let aIdx = messages.firstIndex(where: { $0.id == messageID }), aIdx > 0,
       messages[aIdx - 1].role == .user, messages[aIdx].steps.isEmpty {
      sessionIDs[provider] = nil
      retryFresh = (messages[aIdx - 1].id, messages[aIdx - 1].text)
      return
    }
    let finalText = (result["text"] as? String) ?? ""

    if let idx = messages.firstIndex(where: { $0.id == messageID }), messages[idx].text.isEmpty && !finalText.isEmpty {
      messages[idx].text = finalText
    }

    if ok, !activeTurnHadBridgeCalls, !activeTurnPlanOnly, let model, let desktop,
       let preIdx = messages.firstIndex(where: { $0.id == messageID }) {
      let replyText = messages[preIdx].text
      statusHint = "Applying timeline edits…"
      let fallbackSteps = await bridge.executeFallbackActions(
        from: replyText,
        model: model,
        desktop: desktop,
        shouldContinue: { [weak self] in self?.activeRunID == runID }
      )
      guard activeRunID == runID,
            let postIdx = messages.firstIndex(where: { $0.id == messageID }) else { return }
      if !fallbackSteps.isEmpty {
        messages[postIdx].steps.append(contentsOf: fallbackSteps)
        messages[postIdx].text = LocalTimelineBridge.stripFallbackActionBlocks(from: messages[postIdx].text)
      }
    }

    guard let idx = messages.firstIndex(where: { $0.id == messageID }) else { return }

    if let model, activeTurnBridgeUndoPushes > 0 {
      messages[idx].undoCount = min(activeTurnBridgeUndoPushes, model.undo.count)
      messages[idx].expectedUndoDepth = model.undo.count
    }

    if !ok { messages[idx].awaitingApply = nil }
    if !ok {
      if cancelled {
        if messages[idx].text.isEmpty {
          messages[idx].errorText = "Stopped."
        }
      } else {
        messages[idx].errorText = errText.isEmpty ? "Couldn't complete the request with \(provider.displayName)." : errText
        if errText.lowercased().contains("login") || errText.lowercased().contains("auth") || errText.lowercased().contains("unauthorized") {
          refreshProviders()
        }
      }
    } else if messages[idx].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !messages[idx].steps.isEmpty {
      messages[idx].text = "Done — applied \(messages[idx].steps.count) timeline \(messages[idx].steps.count == 1 ? "edit" : "edits")."
    }
  }

  // MARK: - The local connector (LocalConnector.swift): other AI apps on this Mac editing this video

  /// The last step another app took through the local connector, shown in the panel for a few seconds.
  private(set) var outsideStep: LocalAIToolStep?
  private var outsideStepClear: Task<Void, Never>?

  /// Watches for another editor window's note going away, to say where this one's bridge is instead.
  @ObservationIgnored private var withdrawnObserver: NSObjectProtocol?
  /// Watches for external connector disable/revocation so this editor's bridge revokes its external bearer immediately.
  @ObservationIgnored private var revokedObserver: NSObjectProtocol?

  /// With the connector on, the bridge runs while the video is open and says where it is, for the helper.
  func startLocalConnector() {
    guard LocalConnector.shared.on, LocalAIConsent.shared.granted,
          let model, let desktop else { return }
    LocalConnector.shared.refreshSettings()
    if withdrawnObserver == nil {
      withdrawnObserver = NotificationCenter.default.addObserver(forName: LocalConnector.withdrawn, object: nil, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.republishLocalConnector() }
      }
    }
    if revokedObserver == nil {
      revokedObserver = NotificationCenter.default.addObserver(forName: LocalConnector.revoked, object: nil, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.bridge.revokeExternalToken() }
      }
    }
    Task { @MainActor [weak self] in
      guard let self,
            LocalConnector.shared.on,
            LocalAIConsent.shared.granted,
            self.model === model else { return }
      do {
        try await self.bridge.start(model: model, desktop: desktop)
        // the editor closed, or consent or the connector was turned off while the bridge was starting: no note left behind
        guard self.model === model,
              LocalConnector.shared.on,
              LocalAIConsent.shared.granted else {
          self.bridge.revokeExternalToken()
          if self.model == nil { self.bridge.stop() }
          return
        }
        let extClients = LocalConnector.shared.activeAuthorizedClientIDs()
        let extTokens = self.bridge.ensureExternalTokens(for: extClients)
        guard !extTokens.isEmpty else {
          self.bridge.revokeExternalToken()
          return
        }
        LocalConnector.shared.publish(port: self.bridge.port, tokensByClient: extTokens, project: model.store.name)
      } catch {
        // Edit Pilot's next turn starts the bridge again and shows what went wrong
      }
    }
  }

  private func republishLocalConnector() {
    guard LocalConnector.shared.on, LocalAIConsent.shared.granted,
          let model, bridge.isRunning else {
      bridge.revokeExternalToken()
      return
    }
    let extClients = LocalConnector.shared.activeAuthorizedClientIDs()
    let extTokens = bridge.ensureExternalTokens(for: extClients)
    guard !extTokens.isEmpty else {
      bridge.revokeExternalToken()
      return
    }
    LocalConnector.shared.publish(port: bridge.port, tokensByClient: extTokens, project: model.store.name)
  }

  private func recordOutsideStep(_ step: LocalAIToolStep) {
    outsideStep = step
    outsideStepClear?.cancel()
    guard step.status != .running else { return }
    outsideStepClear = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .seconds(6))
      guard !Task.isCancelled else { return }
      self?.outsideStep = nil
    }
  }

  private func recordToolStep(_ step: LocalAIToolStep) {
    guard working, let msgID = activeAssistantMessageID,
          let idx = messages.firstIndex(where: { $0.id == msgID }) else { return }
    activeTurnHadBridgeCalls = true
    if let existing = messages[idx].steps.firstIndex(where: { $0.id == step.id }) {
      messages[idx].steps[existing] = step
    } else {
      messages[idx].steps.append(step)
    }
    if step.status == .running {
      statusHint = step.summary
    }
  }

  func stop() {
    if let runID = activeRunID {
      activeRunID = nil
      if !runID.hasPrefix("starting-") {
        LocalAIHostLoader.shared?.cancelRun(runID as NSString)
      }
    }
    let wasWorking = working
    if let id = activeAssistantMessageID, let i = messages.firstIndex(where: { $0.id == id }) {
      messages[i].awaitingApply = nil
    }
    bridge.attachments = []
    bridge.planOnly = false
    activeAssistantMessageID = nil
    working = false
    statusHint = ""
    if wasWorking { saveCurrentChat() }
  }

  /// Keeps a message typed while a turn runs; it's sent when the turn finishes.
  func enqueue(_ rawText: String) {
    let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return }
    if working { queued.append(QueuedPrompt(text: text)) } else { send(text) }
  }

  func removeQueued(_ id: UUID) {
    queued.removeAll { $0.id == id }
  }

  /// Sends the first waiting message now (after a Stop, or when a turn finishes).
  func sendNextQueued() {
    guard !working, pendingConsent == nil, !queued.isEmpty else { return }
    let next = queued.removeFirst()
    send(next.text)
  }

  /// The last message the person sent, for ↑ in an empty box.
  var lastUserText: String? {
    messages.last(where: { $0.role == .user })?.text
  }

  func newConversation() {
    stop()
    saveCurrentChat()
    startFreshChat()
  }

  // MARK: - Saved Chats (this project's, on this Mac only: EditPilotChatStore)

  private func openProjectChats(_ project: String) {
    saveCurrentChat()
    chatProject = project
    let store = EditPilotChatStore(project: project)
    chatStore = store
    let all = store.loadAll()
    chatSummaries = all.map(EditPilotChatStore.summary(of:))
    if let latest = all.first {
      restore(latest)
    } else {
      startFreshChat()
    }
  }

  private func startFreshChat() {
    queued.removeAll()
    messages.removeAll()
    sessionIDs.removeAll()
    statusHint = ""
    currentChatID = UUID()
    currentChatTitle = ""
    currentChatCreatedAt = Date()
  }

  /// Puts a saved chat on screen. Its turns can't be undone from the chat any more (the undo steps they made belong to
  /// the editor session that made them), and a step left running when the app quit shows as not finished.
  private func restore(_ chat: EditPilotChat) {
    queued.removeAll()
    statusHint = ""
    messages = chat.messages.map { saved in
      var m = saved
      m.undoCount = 0
      m.expectedUndoDepth = 0
      m.steps = m.steps.map { step in
        var s = step
        if s.status == .running { s.status = .failed }
        return s
      }
      return m
    }
    var ids: [LocalAIProviderID: String] = [:]
    for (raw, sid) in chat.sessionIDs {
      if let p = LocalAIProviderID(rawValue: raw), !sid.isEmpty { ids[p] = sid }
    }
    sessionIDs = ids
    currentChatID = chat.id
    currentChatTitle = chat.title
    currentChatCreatedAt = chat.createdAt
  }

  /// Saves the chat on screen (one with no messages isn't kept) and refreshes its line in the list.
  func saveCurrentChat() {
    guard let chatStore, !messages.isEmpty else { return }
    if currentChatTitle.isEmpty, let first = messages.first(where: { $0.role == .user }) {
      currentChatTitle = EditPilotChat.title(from: first.text)
    }
    var ids: [String: String] = [:]
    for (p, sid) in sessionIDs where !sid.isEmpty { ids[p.rawValue] = sid }
    let chat = EditPilotChat(id: currentChatID, title: currentChatTitle, createdAt: currentChatCreatedAt,
                             updatedAt: Date(), messages: messages, sessionIDs: ids)
    chatStore.save(chat)
    let summary = EditPilotChatStore.summary(of: chat)
    chatSummaries.removeAll { $0.id == chat.id }
    chatSummaries.insert(summary, at: 0)
  }

  /// Switches to a saved chat (not while a turn runs).
  func openChat(_ id: UUID) {
    guard !working, id != currentChatID, let chatStore else { return }
    saveCurrentChat()
    guard let chat = chatStore.load(id) else {
      chatSummaries.removeAll { $0.id == id }
      return
    }
    restore(chat)
  }

  func renameChat(_ id: UUID, to rawTitle: String) {
    let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !title.isEmpty, let chatStore else { return }
    if id == currentChatID {
      currentChatTitle = title
      if messages.isEmpty { return }
      saveCurrentChat()
      return
    }
    guard var chat = chatStore.load(id) else { return }
    chat.title = title
    chatStore.save(chat)
    if let i = chatSummaries.firstIndex(where: { $0.id == id }) { chatSummaries[i].title = title }
  }

  /// Deletes a saved chat from this Mac (the edits it made stay in the video). Deleting the one on screen starts a new one.
  func deleteChat(_ id: UUID) {
    guard let chatStore else { return }
    if id == currentChatID {
      guard !working else { return }
      chatStore.delete(id)
      chatSummaries.removeAll { $0.id == id }
      startFreshChat()
      return
    }
    chatStore.delete(id)
    chatSummaries.removeAll { $0.id == id }
  }

  func canUndoTurn(messageID: UUID) -> Bool {
    guard !working, let model,
          let idx = messages.firstIndex(where: { $0.id == messageID }) else { return false }
    let msg = messages[idx]
    guard !msg.undone, msg.undoCount > 0, msg.expectedUndoDepth > 0 else { return false }
    let hasNewerMutating = messages[(idx + 1)...].contains { !$0.undone && $0.undoCount > 0 }
    return !hasNewerMutating && model.undo.count == msg.expectedUndoDepth
  }

  func undoTurn(messageID: UUID) {
    guard canUndoTurn(messageID: messageID),
          let model,
          let idx = messages.firstIndex(where: { $0.id == messageID }) else { return }
    let stepsToUndo = min(messages[idx].undoCount, model.undo.count)
    guard stepsToUndo > 0 else { return }
    for _ in 0..<stepsToUndo {
      model.undoLast()
    }
    messages[idx].undone = true
    saveCurrentChat()
  }

  private static func friendlyToolName(_ raw: String) -> String {
    raw.replacingOccurrences(of: "_", with: " ")
  }
}
