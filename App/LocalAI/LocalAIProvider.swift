// Local AI provider definitions, rich model metadata & live-first catalog merging,
// one-time local AI consent, and dynamic loader for PlugIns/VidAgentLocalAI.bundle on Mac Catalyst.
import Foundation
import SwiftUI

enum LocalAIProviderID: String, CaseIterable, Identifiable, Codable, Sendable {
  case claude
  case codex
  case grok
  case gemini

  var id: String { rawValue }

  /// Providers that run as local CLIs on the user's Mac.
  static let localProviders: [LocalAIProviderID] = [.claude, .codex, .grok, .gemini]

  var displayName: String {
    switch self {
    case .claude: "Claude"
    case .codex: "ChatGPT"
    case .grok: "Grok"
    case .gemini: "Gemini"
    }
  }

  var subtitle: String {
    switch self {
    case .claude: "Local CLI · uses your Claude account"
    case .codex: "Local CLI · uses your ChatGPT account"
    case .grok: "Local CLI · uses your Grok account"
    case .gemini: "Antigravity CLI (Neon & Gemini 4) or Gemini CLI"
    }
  }

  var cliLabel: String {
    switch self {
    case .claude: "Claude CLI"
    case .codex: "ChatGPT CLI"
    case .grok: "Grok CLI"
    case .gemini: "Antigravity / Gemini CLI"
    }
  }

  /// Human-readable label for whichever CLI binary is actually resolved on this Mac (e.g. `agy` vs `gemini`).
  func cliDisplayLabel(binaryName: String) -> String {
    if self == .gemini {
      switch binaryName {
      case "agy": return "Antigravity CLI (agy)"
      case "gemini", "gemini-cli": return "Gemini CLI (\(binaryName))"
      default: return binaryName.isEmpty ? cliLabel : binaryName
      }
    }
    return binaryName.isEmpty ? cliLabel : "\(cliLabel) (\(binaryName))"
  }

  var accentColor: Color {
    switch self {
    case .claude: Color(red: 0.85, green: 0.47, blue: 0.34)
    case .codex: Color(red: 0.30, green: 0.78, blue: 0.62)
    case .grok: Color(red: 0.88, green: 0.88, blue: 0.92)
    case .gemini: Color(red: 0.39, green: 0.64, blue: 0.98)
    }
  }

  var sfSymbol: String {
    switch self {
    case .claude: "sparkle"
    case .codex: "bubble.left.and.text.bubble.right.fill"
    case .grok: "bolt.fill"
    case .gemini: "sparkles"
    }
  }

  /// Official vector asset name in Assets.xcassets for AI Edit pickers/sheets/setup cards & Automation
  /// Server.
  var assetIconName: String? {
    switch self {
    case .claude: "ai-claude"
    case .codex: "ai-openai"
    case .grok: "ai-grok"
    case .gemini: "ai-gemini"
    }
  }

  var apiKeyPlaceholder: String {
    switch self {
    case .claude: "sk-ant-…"
    case .codex: "sk-…"
    case .grok: "API key…"
    case .gemini: "AIza…"
    }
  }

  var installURL: URL {
    switch self {
    case .claude: URL(string: "https://docs.anthropic.com/en/docs/claude-code/setup")!
    case .codex: URL(string: "https://github.com/openai/codex")!
    case .grok: URL(string: "https://docs.x.ai/")!
    case .gemini: URL(string: "https://github.com/google-gemini/gemini-cli")!
    }
  }

  var signInHint: String {
    switch self {
    case .claude: "Install the official Claude CLI from Anthropic, then sign in through your browser with your Claude subscription."
    case .codex: "Install the official ChatGPT CLI from OpenAI, then sign in through your browser with your ChatGPT subscription."
    case .grok: "Install the official Grok CLI from xAI, then sign in through your browser with your Grok subscription or an API key."
    case .gemini: "Install the official Gemini CLI (or Antigravity CLI), then sign in with your Google account or a Gemini API key."
    }
  }

  /// Up-to-date bundled fallback catalog (current flagship + collapsible older models) used before/when live discovery runs.
  var models: [LocalAIModelOption] {
    LocalAIModelCatalog.fallbackModels(for: self)
  }
}

/// Official provider icon for AI Edit pickers, sheets, setup cards, and Settings › Automation Server. Never used in
/// consent notices.
struct LocalAIProviderIcon: View {
  let provider: LocalAIProviderID
  var size: CGFloat = 14
  var tint: Color? = nil

  var body: some View {
    if let asset = provider.assetIconName {
      Image(asset)
        .resizable()
        .renderingMode(.template)
        .scaledToFit()
        .foregroundStyle(tint ?? provider.accentColor)
        .frame(width: size, height: size)
    } else {
      Image(systemName: provider.sfSymbol)
        .font(.system(size: size * 0.86, weight: .semibold))
        .foregroundStyle(tint ?? provider.accentColor)
        .frame(width: size, height: size)
    }
  }
}

struct LocalAIModelOption: Identifiable, Hashable, Sendable {
  let id: String
  var label: String
  var isLegacy: Bool = false
  var isDefault: Bool = false
  var isCustom: Bool = false
  var isLive: Bool = false
  var badge: String? = nil
  var efforts: [String] = []
  var defaultEffort: String? = nil

  init(
    id: String,
    label: String,
    isLegacy: Bool = false,
    isDefault: Bool = false,
    isCustom: Bool = false,
    isLive: Bool = false,
    badge: String? = nil,
    efforts: [String] = [],
    defaultEffort: String? = nil
  ) {
    self.id = id
    self.label = label
    self.isLegacy = isLegacy
    self.isDefault = isDefault
    self.isCustom = isCustom
    self.isLive = isLive
    self.badge = badge
    self.efforts = efforts
    self.defaultEffort = defaultEffort
  }

  static func effortDisplayName(_ raw: String) -> String {
    switch raw.lowercased() {
    case "none": "None"
    case "minimal": "Minimal"
    case "low": "Low"
    case "medium": "Medium"
    case "high": "High"
    case "xhigh": "Extra High"
    case "max": "Max"
    default: raw.capitalized
    }
  }

  static func fromHostDict(_ dict: [String: Any]) -> LocalAIModelOption? {
    guard let slug = (dict["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !slug.isEmpty else {
      return nil
    }
    let label = (dict["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    let isDefault = (dict["isDefault"] as? Bool) ?? false
    let rawEfforts = (dict["efforts"] as? [String]) ?? []
    var seenEfforts = Set<String>()
    let efforts = rawEfforts.compactMap { raw -> String? in
      let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      guard !clean.isEmpty, seenEfforts.insert(clean).inserted else { return nil }
      return clean
    }
    let rawDefault = (dict["defaultEffort"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let defaultEffort = rawDefault.flatMap { efforts.contains($0) ? $0 : nil } ?? efforts.first
    return LocalAIModelOption(
      id: slug,
      label: (label?.isEmpty == false ? label! : slug),
      isLegacy: false,
      isDefault: isDefault,
      isCustom: false,
      isLive: true,
      efforts: efforts,
      defaultEffort: defaultEffort
    )
  }
}

/// Up-to-date model catalog + live-first merger so newly released models from any CLI appear automatically.
enum LocalAIModelCatalog {
  private static let standardEfforts = ["low", "medium", "high", "xhigh"]

  /// Strict slug validation matching `VALocalAIHost.sanitizeIdentifier` so custom IDs never silently drop at runtime.
  static func isValidModelSlug(_ raw: String) -> Bool {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed.count <= 96, !trimmed.hasPrefix("-") else { return false }
    return trimmed.range(of: "^[A-Za-z0-9][A-Za-z0-9._:/-]*$", options: .regularExpression) != nil
  }

  static func fallbackModels(for provider: LocalAIProviderID) -> [LocalAIModelOption] {
    switch provider {
    case .codex:
      return [
        LocalAIModelOption(id: "gpt-6.1-sol", label: "GPT-6.1 Sol", isDefault: true, efforts: standardEfforts, defaultEffort: "high"),
        LocalAIModelOption(id: "gpt-6-astra", label: "GPT-6 Astra", efforts: standardEfforts, defaultEffort: "high"),
        LocalAIModelOption(id: "gpt-6-luna", label: "GPT-6 Luna", efforts: standardEfforts, defaultEffort: "medium"),
        LocalAIModelOption(id: "gpt-6-sol", label: "GPT-6 Sol", isLegacy: true, efforts: standardEfforts, defaultEffort: "high"),
        LocalAIModelOption(id: "gpt-5.6-sol", label: "GPT-5.6 Sol", isLegacy: true, efforts: standardEfforts, defaultEffort: "high"),
        LocalAIModelOption(id: "gpt-5.6-terra", label: "GPT-5.6 Terra", isLegacy: true, efforts: standardEfforts, defaultEffort: "medium"),
        LocalAIModelOption(id: "gpt-5.6-luna", label: "GPT-5.6 Luna", isLegacy: true, efforts: standardEfforts, defaultEffort: "medium"),
        LocalAIModelOption(id: "gpt-5.5", label: "GPT-5.5", isLegacy: true, efforts: standardEfforts, defaultEffort: "medium"),
        LocalAIModelOption(id: "gpt-5.4-mini", label: "GPT-5.4 Mini", isLegacy: true, efforts: ["low", "medium", "high"], defaultEffort: "medium"),
        LocalAIModelOption(id: "gpt-5.3-codex-spark", label: "GPT-5.3 Codex Spark", isLegacy: true, efforts: ["low", "medium", "high"], defaultEffort: "medium")
      ]

    case .claude:
      return [
        LocalAIModelOption(id: "claude-opus-5-5", label: "Claude Opus 5.5", isDefault: true, efforts: standardEfforts, defaultEffort: "high"),
        LocalAIModelOption(id: "claude-sonnet-5-5", label: "Claude Sonnet 5.5", efforts: standardEfforts, defaultEffort: "high"),
        LocalAIModelOption(id: "claude-fable-5-2", label: "Claude Fable 5.2", efforts: standardEfforts, defaultEffort: "high"),
        LocalAIModelOption(id: "claude-haiku-5-5", label: "Claude Haiku 5.5", badge: "Fast", efforts: ["low", "medium", "high"], defaultEffort: "medium"),
        LocalAIModelOption(id: "claude-opus-5", label: "Claude Opus 5", isLegacy: true, efforts: standardEfforts, defaultEffort: "high"),
        LocalAIModelOption(id: "claude-opus-4-8", label: "Claude Opus 4.8", isLegacy: true, efforts: standardEfforts, defaultEffort: "high"),
        LocalAIModelOption(id: "claude-opus-4-7", label: "Claude Opus 4.7", isLegacy: true, efforts: standardEfforts, defaultEffort: "high"),
        LocalAIModelOption(id: "claude-opus-4-6", label: "Claude Opus 4.6", isLegacy: true, efforts: standardEfforts, defaultEffort: "high"),
        LocalAIModelOption(id: "claude-sonnet-5", label: "Claude Sonnet 5", isLegacy: true, efforts: standardEfforts, defaultEffort: "medium"),
        LocalAIModelOption(id: "claude-sonnet-4-6", label: "Claude Sonnet 4.6", isLegacy: true, efforts: standardEfforts, defaultEffort: "medium"),
        LocalAIModelOption(id: "claude-fable-5-1", label: "Claude Fable 5.1", isLegacy: true, efforts: standardEfforts, defaultEffort: "high"),
        LocalAIModelOption(id: "claude-haiku-4-5", label: "Claude Haiku 4.5", isLegacy: true, efforts: ["low", "medium", "high"], defaultEffort: "medium")
      ]

    case .gemini:
      return [
        LocalAIModelOption(id: "gemini-4-neon", label: "Gemini 4 Neon", isDefault: true, efforts: standardEfforts, defaultEffort: "high"),
        LocalAIModelOption(id: "gemini-4-carbon", label: "Gemini 4 Carbon", efforts: standardEfforts, defaultEffort: "high"),
        LocalAIModelOption(id: "gemini-4-argon", label: "Gemini 4 Argon", efforts: standardEfforts, defaultEffort: "medium"),
        LocalAIModelOption(id: "gemini-3.8-flash", label: "Gemini 3.8 Flash", badge: "Fast"),
        LocalAIModelOption(id: "gemini-3.8-flash-high", label: "Gemini 3.8 Flash (High)"),
        LocalAIModelOption(id: "gemini-3.8-flash-medium", label: "Gemini 3.8 Flash (Medium)"),
        LocalAIModelOption(id: "gemini-3.8-flash-low", label: "Gemini 3.8 Flash (Low)"),
        LocalAIModelOption(id: "gemini-3.7-flash-high", label: "Gemini 3.7 Flash (High)", isLegacy: true),
        LocalAIModelOption(id: "gemini-3.7-flash-medium", label: "Gemini 3.7 Flash (Medium)", isLegacy: true),
        LocalAIModelOption(id: "gemini-3.6-flash-high", label: "Gemini 3.6 Flash (High)", isLegacy: true),
        LocalAIModelOption(id: "gemini-pro-agent", label: "Gemini 3.1 Pro (High)", isLegacy: true),
        LocalAIModelOption(id: "gemini-2.5-pro", label: "Gemini 2.5 Pro", isLegacy: true),
        LocalAIModelOption(id: "gemini-2.5-flash", label: "Gemini 2.5 Flash", isLegacy: true)
      ]

    case .grok:
      return [
        LocalAIModelOption(id: "default", label: "Grok (Auto)", isDefault: true),
        LocalAIModelOption(id: "grok-4.7", label: "Grok 4.7"),
        LocalAIModelOption(id: "grok-4", label: "Grok 4"),
        LocalAIModelOption(id: "grok-4-fast", label: "Grok 4 Fast", badge: "Fast")
      ]

    }
  }

  /// Merges live models reported by the user's CLI/account with bundled metadata + user custom model IDs.
  /// Live models always win and any brand-new unknown slug from the CLI surfaces at the top with a "New" badge.
  static func merge(
    provider: LocalAIProviderID,
    live: [LocalAIModelOption],
    customIDs: [String]
  ) -> [LocalAIModelOption] {
    let bundled = fallbackModels(for: provider)
    let bundledByID = Dictionary(uniqueKeysWithValues: bundled.map { ($0.id.lowercased(), $0) })

    var result: [LocalAIModelOption] = []
    var seen = Set<String>()

    if !live.isEmpty {
      // Every live model reported by the CLI/account is preserved — never filtered out by an older hardcoded list.
      for var item in live {
        let key = item.id.lowercased()
        guard seen.insert(key).inserted else { continue }
        if let meta = bundledByID[key] {
          if item.label == item.id { item.label = meta.label }
          item.isLegacy = meta.isLegacy
          if item.efforts.isEmpty { item.efforts = meta.efforts }
          if item.defaultEffort == nil { item.defaultEffort = meta.defaultEffort }
          if item.badge == nil { item.badge = meta.badge }
        } else {
          // A model the CLI reports that the bundled catalog doesn't list yet.
          item.isLegacy = false
          if item.badge == nil && item.id != "default" { item.badge = "New" }
        }
        item.isLive = true
        result.append(item)
      }
      // Put non-legacy current models ahead of legacy ones while preserving CLI order within each group.
      let current = result.filter { !$0.isLegacy }
      let legacy = result.filter { $0.isLegacy }
      result = current + legacy
    } else {
      for item in bundled {
        let key = item.id.lowercased()
        if seen.insert(key).inserted {
          result.append(item)
        }
      }
    }

    // Append user-defined custom model IDs (deduplicated)
    for raw in customIDs {
      let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      let key = trimmed.lowercased()
      guard !trimmed.isEmpty, seen.insert(key).inserted else { continue }
      result.append(LocalAIModelOption(
        id: trimmed,
        label: trimmed,
        isLegacy: false,
        isDefault: false,
        isCustom: true,
        isLive: false,
        badge: "Custom"
      ))
    }

    if !result.contains(where: \.isDefault), !result.isEmpty {
      result[0].isDefault = true
    }

    return result
  }
}

struct LocalAIProviderStatus: Equatable, Sendable {
  let id: LocalAIProviderID
  var installed: Bool = false
  var signedIn: Bool = false
  var hasAPIKey: Bool = false
  var binaryPath: String = ""
  var binaryName: String = ""
  var version: String = ""
  var authSummary: String = ""
  var accountEmail: String = ""
  var customBinaryPath: String = ""
  var binaryError: String = ""

  var ready: Bool { installed && signedIn }

  init(id: LocalAIProviderID, installed: Bool = false, signedIn: Bool = false, hasAPIKey: Bool = false,
       binaryPath: String = "", binaryName: String = "", version: String = "", authSummary: String = "", accountEmail: String = "",
       customBinaryPath: String = "", binaryError: String = "") {
    self.id = id
    self.installed = installed
    self.signedIn = signedIn
    self.hasAPIKey = hasAPIKey
    self.binaryPath = binaryPath
    self.binaryName = binaryName
    self.version = version
    self.authSummary = authSummary
    self.accountEmail = accountEmail
    self.customBinaryPath = customBinaryPath
    self.binaryError = binaryError
  }

  init(id: LocalAIProviderID, dict: [String: Any]) {
    self.id = id
    self.installed = (dict["installed"] as? Bool) ?? false
    self.signedIn = (dict["signedIn"] as? Bool) ?? false
    self.hasAPIKey = (dict["hasAPIKey"] as? Bool) ?? false
    self.binaryPath = (dict["binaryPath"] as? String) ?? ""
    self.binaryName = (dict["binaryName"] as? String) ?? id.rawValue
    self.version = (dict["version"] as? String) ?? ""
    self.authSummary = (dict["authSummary"] as? String) ?? ""
    self.accountEmail = (dict["accountEmail"] as? String) ?? ""
    self.customBinaryPath = (dict["customBinaryPath"] as? String) ?? ""
    self.binaryError = (dict["binaryError"] as? String) ?? ""
  }
}

struct LocalAIToolStep: Identifiable, Equatable, Codable, Sendable {
  let id: UUID
  let tool: String
  var summary: String
  var status: Status

  enum Status: String, Equatable, Codable, Sendable {
    case running
    case succeeded
    case failed
  }

  init(id: UUID = UUID(), tool: String, summary: String, status: Status = .running) {
    self.id = id
    self.tool = tool
    self.summary = summary
    self.status = status
  }
}

struct LocalAIChatMessage: Identifiable, Equatable, Codable, Sendable {
  let id: UUID
  let role: Role
  var text: String
  let provider: LocalAIProviderID
  var steps: [LocalAIToolStep]
  /// Number of TimelineEditorModel undo steps produced during this assistant turn (for the reply's "Undo turn" button).
  var undoCount: Int
  /// Exact `model.undo.count` right after this turn completed; per-turn undo stays enabled only while stack matches.
  var expectedUndoDepth: Int
  var undone: Bool
  var errorText: String?
  let createdAt: Date
  /// How many pictures the person attached to this message (nil: none; kept optional so older saved chats still load).
  var attachmentCount: Int?
  /// An ask-before-editing turn's reply: a plan waiting for Apply (false once applied or superseded).
  var awaitingApply: Bool?

  enum Role: String, Equatable, Codable, Sendable {
    case user
    case assistant
  }

  init(id: UUID = UUID(), role: Role, text: String, provider: LocalAIProviderID,
       steps: [LocalAIToolStep] = [], undoCount: Int = 0, expectedUndoDepth: Int = 0, undone: Bool = false, errorText: String? = nil, createdAt: Date = Date()) {
    self.id = id
    self.role = role
    self.text = text
    self.provider = provider
    self.steps = steps
    self.undoCount = undoCount
    self.expectedUndoDepth = expectedUndoDepth
    self.undone = undone
    self.errorText = errorText
    self.createdAt = createdAt
  }
}

/// One-time consent, kept for this Mac, before Edit Pilot sends the prompt, timeline layout, transcripts and the still
/// frames it looks at (with any text read from them) to a local AI CLI on this Mac, and before connected desktop apps
/// (LocalConnector) or the Automation Server (LocalConnection) use VidAgent's tools.
@MainActor @Observable
final class LocalAIConsent {
  static let shared = LocalAIConsent()
  static let key = "localAIConsent"

  /// The notice's words (shared verbatim across AI Edit and Settings › Automation Server; text-only, no logos).
  static let approvedGeneralNoticeTitle = "Allow local AI & connected apps in VidAgent?"
  private static let approvedToolsTail = " can edit the video open in VidAgent and manage your projects, folders and media on this Mac, including moving projects to Trash. If you turn on Use from other apps, those connected apps can use these same tools (Ask first does not hold them back). Your original video files stay on your Mac."
  static let approvedGeneralNoticeBody = "Local AI tools and connected desktop apps on this Mac receive your timeline layout, clip transcripts, and the still frames they look at (with any text read from them) under your terms with those apps. They" + approvedToolsTail
  static func approvedProviderNoticeBody(providerName: String) -> String {
    "AI Edit runs \(providerName) locally on this Mac using your own \(providerName) account. Your prompt, timeline layout, clip transcripts, and the still frames it looks at (with any text read from them) are shared with \(providerName) under your terms with it. \(providerName)" + approvedToolsTail
  }

  private(set) var granted: Bool

  private init() {
    self.granted = UserDefaults.standard.bool(forKey: Self.key)
  }

  func grant() {
    granted = true
    UserDefaults.standard.set(true, forKey: Self.key)
  }

  func reset() {
    granted = false
    UserDefaults.standard.set(false, forKey: Self.key)
    LocalConnector.shared.suspendForConsent()
    LocalConnection.shared.suspendForConsent()
  }
}

/// Dynamically loads `PlugIns/VidAgentLocalAI.bundle` on Mac Catalyst (both Debug and Release).
enum LocalAIHostLoader {
  private static let plugin: VALocalAIPlugin? = {
    guard let url = Bundle.main.builtInPlugInsURL?.appendingPathComponent("VidAgentLocalAI.bundle"),
          let bundle = Bundle(url: url),
          bundle.load(),
          let cls = bundle.principalClass as? NSObject.Type else {
      return nil
    }
    return cls.init() as? VALocalAIPlugin
  }()

  static var shared: VALocalAIPlugin? { plugin }
  static var available: Bool { plugin != nil }
}
