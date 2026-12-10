// The Mac's Settings window (⌘,): a window of its own beside any open timeline editor, without closing or blocking it.
// Panes: General & Performance · Appearance · Automation Server · Keyboard Shortcuts · Storage & Trash · Help.
import SwiftUI
import UIKit

struct MacSettingsWindow: View {
  @Environment(ProjectLibrary.self) private var library
  static let id = "settings"
  static var windowTitle: String { "\(EditorHostRuntime.config.appDisplayName) Settings" }

  /// Tracks live Settings `UIWindow` instances so `FrontProbe` and `RenderHost` don't mistake Settings
  /// for a project/main window and `⌘,` focuses an already-open Settings window instead of spawning duplicates.
  @MainActor private static let windows = NSHashTable<UIWindow>.weakObjects()

  @MainActor static func registerWindow(_ window: UIWindow) {
    windows.add(window)
    window.windowScene?.title = windowTitle
  }

  @MainActor static func unregisterWindow(_ window: UIWindow) {
    windows.remove(window)
  }

  @MainActor static func isSettingsWindow(_ window: UIWindow) -> Bool {
    windows.contains(window) || window.windowScene?.title == windowTitle
  }

  @MainActor @discardableResult
  static func focusExistingIfOpen() -> Bool {
    guard let existing = windows.allObjects.first(where: { $0.windowScene != nil }),
          let session = existing.windowScene?.session else { return false }
    UIApplication.shared.requestSceneSessionActivation(session, userActivity: nil, options: nil, errorHandler: nil)
    return true
  }

  enum Tab: String, CaseIterable, Identifiable {
    case general = "General & Performance"
    case appearance = "Appearance"
    case automation = "Automation Server"
    case shortcuts = "Keyboard Shortcuts"
    case storage = "Storage & Trash"
    case help = "Help"

    var id: String { rawValue }

    var icon: String {
      switch self {
      case .general: "gearshape"
      case .appearance: "paintbrush"
      case .automation: "terminal"
      case .shortcuts: "keyboard"
      case .storage: "externaldrive"
      case .help: "questionmark.circle"
      }
    }
  }

  /// Optional tab request when opened programmatically (e.g. "Customize Shortcuts…" from ⌘/ HUD).
  @MainActor @Observable final class Router {
    static let shared = Router()
    var requestedTabID: String? = nil
    var openCount: Int = 0

    func request(_ tab: Tab) {
      requestedTabID = tab.id
      openCount += 1
    }

    func request(tabID: String) {
      requestedTabID = tabID
      openCount += 1
    }
  }

  private struct SidebarEntry: Identifiable {
    let id: String
    let title: String
    let icon: String
    let builtIn: Tab?
    let contribution: SettingsTabContribution?
  }

  private var sidebarEntries: [SidebarEntry] {
    let extras = EditorHostRuntime.shared.extraSettingsTabs()
    let leading = extras.filter { $0.placement == .leading }.map {
      SidebarEntry(id: $0.id, title: $0.title, icon: $0.systemImage, builtIn: nil, contribution: $0)
    }
    let beforeHelp = extras.filter { $0.placement == .beforeHelp }.map {
      SidebarEntry(id: $0.id, title: $0.title, icon: $0.systemImage, builtIn: nil, contribution: $0)
    }
    var entries: [SidebarEntry] = leading
    for tab in Tab.allCases {
      if tab == .help { entries.append(contentsOf: beforeHelp) }
      entries.append(SidebarEntry(id: tab.id, title: tab.rawValue, icon: tab.icon, builtIn: tab, contribution: nil))
    }
    return entries
  }

  @State private var selectedTabID: String = Tab.general.id
  /// The projects folder's size, once it's been measured.
  @State private var projectsBytes: Int64?
  @AppStorage(Appearance.key) private var appearance = Appearance.system
  @AppStorage(MacMediaImportMode.storageKey) private var mediaImportModeRaw = MacMediaImportMode.copy.rawValue
  @State private var automaticUpdateChecks = Updates.automaticChecks
  private var proxyMonitor: PreviewProxyMonitor { .shared }

  var body: some View {
    Group {
      if EditorHostRuntime.shared.isMenuLocked {
        if let gate = EditorHostRuntime.shared.accessGateOverlay() {
          gate
        } else {
          VStack(spacing: 10) {
            Image(systemName: "lock.fill").font(.system(size: 28)).foregroundStyle(MacTheme.textSecondary)
            Text("Settings are unavailable right now.").font(.subheadline).foregroundStyle(MacTheme.textSecondary)
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
      } else {
        HStack(spacing: 0) {
          sidebar
          Rectangle().fill(MacTheme.hairline).frame(width: 1)
          detailPane
        }
      }
    }
    .frame(minWidth: 720, idealWidth: 840, minHeight: 520, idealHeight: 620)
    .background(MacTheme.windowBg)
    .background(MacSettingsWindowProbe())
    .macControls()
    .onAppear {
      if let req = Router.shared.requestedTabID {
        selectedTabID = req
        Router.shared.requestedTabID = nil
      } else if let first = sidebarEntries.first {
        selectedTabID = first.id
      }
      Appearance.apply(appearance)
    }
    .onChange(of: Router.shared.openCount) { _, _ in
      if let req = Router.shared.requestedTabID {
        selectedTabID = req
        Router.shared.requestedTabID = nil
      }
    }
    .onChange(of: selectedTabID) { _, tabID in
      if tabID != Tab.shortcuts.id {
        MacKeybindsStore.shared.isRecordingShortcut = false
      }
    }
  }

  // MARK: - Left Sidebar

  private var sidebar: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 8) {
        Image(systemName: "slider.horizontal.3")
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(MacTheme.accentText)
        Text("Settings")
          .font(.system(size: 14, weight: .bold))
          .foregroundStyle(MacTheme.textPrimary)
      }
      .padding(.horizontal, 14)
      .padding(.top, 16)
      .padding(.bottom, 8)

      ScrollView {
        VStack(spacing: 2) {
          ForEach(sidebarEntries) { entry in
            let active = selectedTabID == entry.id
            Button { selectedTabID = entry.id } label: {
              HStack(spacing: 9) {
                Image(systemName: entry.icon)
                  .font(.system(size: 13, weight: active ? .semibold : .regular))
                  .foregroundStyle(active ? MacTheme.accentForeground : MacTheme.textSecondary)
                  .frame(width: 18)
                Text(entry.title)
                  .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                  .foregroundStyle(active ? MacTheme.accentForeground : MacTheme.textPrimary)
                  .lineLimit(1)
                Spacer(minLength: 0)
              }
              .padding(.horizontal, 10)
              .frame(height: 32)
              .background(active ? MacTheme.accent : Color.clear, in: RoundedRectangle(cornerRadius: 7))
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("settings.tab.\(entry.id)")
          }
        }
        .padding(.horizontal, 10)
      }

      Spacer(minLength: 0)

      if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String {
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        Text("\(EditorHostRuntime.config.appDisplayName) \(version)\(build.isEmpty ? "" : " (\(build))")")
          .font(.system(size: 10.5))
          .foregroundStyle(MacTheme.textMuted)
          .padding(.horizontal, 14)
          .padding(.bottom, 12)
      }
    }
    .frame(width: 210)
    .background(MacTheme.panelBg)
  }

  // MARK: - Detail Pane

  @ViewBuilder private var detailPane: some View {
    NavigationStack {
      Group {
        if let entry = sidebarEntries.first(where: { $0.id == selectedTabID }), let custom = entry.contribution {
          custom.makeView(library)
        } else {
          switch Tab(rawValue: selectedTabID) ?? .general {
          case .general: generalPane
          case .appearance: appearancePane
          case .automation: automationPane
          case .shortcuts: MacKeybindsSettingsView()
          case .storage: storagePane
          case .help: helpPane
          }
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .background(MacTheme.windowBg)
    }
  }

  private var generalPane: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        paneHeader("General & Performance", subtitle: "How media is imported, and playback proxies.")
        SettingsSection("Media Import Mode") {
          let currentMode = MacMediaImportMode(rawValue: mediaImportModeRaw) ?? .copy
          SettingsLine("folder.badge.plus", "Imported footage") {
            Picker("Media Import Mode", selection: $mediaImportModeRaw) {
              ForEach(MacMediaImportMode.allCases) { mode in
                Text(mode.title).tag(mode.rawValue)
              }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .accessibilityIdentifier("settings.general.importMode")
          }
          Text(currentMode.subtitle)
            .font(.system(size: 11))
            .foregroundStyle(MacTheme.textSecondary)
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
            .fixedSize(horizontal: false, vertical: true)
        }
        SettingsSection("Playback Proxies") {
          SettingsToggle("bolt.horizontal.circle", "Prefer playback proxies in editor", isOn: Binding(
            get: { proxyMonitor.preferProxies },
            set: { proxyMonitor.preferProxies = $0 }
          ))
          SettingsToggle("arrow.triangle.2.circlepath.circle", "Auto-generate proxies for 4K footage", isOn: Binding(
            get: { proxyMonitor.autoGenerateProxies },
            set: { proxyMonitor.autoGenerateProxies = $0 }
          ))
          SettingsLine("internaldrive", "Proxy cache size") {
            HStack(spacing: 10) {
              Text(ByteCountFormatter.string(fromByteCount: proxyMonitor.cacheBytes, countStyle: .file))
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(MacTheme.textSecondary)
              Button {
                proxyMonitor.clearCache()
              } label: {
                Text(proxyMonitor.clearingCache ? "Clearing…" : "Clear Cache")
                  .font(.system(size: 11, weight: .semibold))
                  .foregroundStyle(proxyMonitor.cacheBytes > 0 ? MacTheme.accentText : MacTheme.textMuted)
              }
              .buttonStyle(.plain)
              .disabled(proxyMonitor.clearingCache || proxyMonitor.cacheBytes == 0)
              .accessibilityIdentifier("settings.general.clearProxyCache")
            }
          }
          Text("Proxies speed up 4K timeline scrubbing and never affect exported videos, which always render from original files.")
            .font(.system(size: 11))
            .foregroundStyle(MacTheme.textSecondary)
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
            .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { proxyMonitor.refreshCacheSize() }
        SettingsSection("Updates") {
          SettingsToggle("arrow.triangle.2.circlepath", "Check for updates automatically", isOn: Binding(
            get: { automaticUpdateChecks },
            set: { newValue in
              automaticUpdateChecks = newValue
              Updates.automaticChecks = newValue
            }
          ))
          SettingsLine("arrow.down.circle", "Software updates") {
            if Updates.available {
              Button {
                Updates.check()
              } label: {
                Text("Check for Updates…")
                  .font(.system(size: 11.5, weight: .semibold))
                  .foregroundStyle(MacTheme.accentText)
              }
              .buttonStyle(.plain)
              .accessibilityIdentifier("settings.general.checkForUpdates")
            } else {
              Text("Available in signed releases")
                .font(.system(size: 11))
                .foregroundStyle(MacTheme.textMuted)
            }
          }
          let feedDisplay = (Bundle.main.infoDictionary?["SUFeedURL"] as? String)?
            .replacingOccurrences(of: "https://", with: "") ?? "vidagent.app/open/appcast.xml"
          Text("Signed releases check \(feedDisplay) for new versions of \(EditorHostRuntime.config.appDisplayName).")
            .font(.system(size: 11))
            .foregroundStyle(MacTheme.textSecondary)
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
            .fixedSize(horizontal: false, vertical: true)
        }
        if let extra = EditorHostRuntime.shared.extraSettingsGeneralSection() {
          extra
        }
      }
      .padding(22)
    }
  }

  private var appearancePane: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        paneHeader("Appearance", subtitle: "Choose System, Light, or Dark across every VidAgent window and timeline.")
        HStack(spacing: 12) {
          ForEach(Appearance.allCases) { option in
            let selected = appearance == option
            Button {
              appearance = option
              Appearance.apply(option)
            } label: {
              VStack(spacing: 10) {
                appearanceSwatch(option)
                HStack(spacing: 6) {
                  Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(selected ? MacTheme.accentText : MacTheme.textMuted)
                  Text(option.title)
                    .font(.system(size: 13, weight: selected ? .semibold : .medium))
                    .foregroundStyle(MacTheme.textPrimary)
                }
              }
              .padding(12)
              .frame(maxWidth: .infinity)
              .background(MacTheme.panelBg, in: RoundedRectangle(cornerRadius: 12))
              .overlay(
                RoundedRectangle(cornerRadius: 12)
                  .strokeBorder(selected ? MacTheme.accent : MacTheme.hairline, lineWidth: selected ? 2 : 1)
              )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("settings.appearance.\(option.rawValue)")
          }
        }
      }
      .padding(22)
    }
  }

  private func appearanceSwatch(_ option: Appearance) -> some View {
    let darkBg = Color(red: 0.08, green: 0.08, blue: 0.09)
    let lightBg = Color(red: 0.95, green: 0.95, blue: 0.96)
    return ZStack {
      switch option {
      case .dark:
        RoundedRectangle(cornerRadius: 8).fill(darkBg)
      case .light:
        RoundedRectangle(cornerRadius: 8).fill(lightBg)
      case .system:
        HStack(spacing: 0) {
          lightBg
          darkBg
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
      }
      VStack(alignment: .leading, spacing: 5) {
        HStack(spacing: 4) {
          Capsule().fill(VA.gold).frame(width: 24, height: 5)
          Spacer()
        }
        RoundedRectangle(cornerRadius: 3).fill(Color.gray.opacity(0.28)).frame(height: 18)
        RoundedRectangle(cornerRadius: 3).fill(VA.gold.opacity(0.45)).frame(height: 8)
      }
      .padding(10)
    }
    .frame(height: 76)
    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(MacTheme.hairline, lineWidth: 1))
  }

  private var automationPane: some View {
    MacAutomationSettingsPane()
  }

  private var storagePane: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        paneHeader("Storage & Trash", subtitle: "How much room your projects take on this Mac, and 30-day Trash recovery.")
        SettingsSection("On This Mac") {
          SettingsLine("film.stack", "Projects & renders") {
            SettingsValue(text: projectsBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "…")
          }
          Text("Your original files in Photos and Finder are separate and never touched by VidAgent.")
            .font(.system(size: 11))
            .foregroundStyle(MacTheme.textSecondary)
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
            .fixedSize(horizontal: false, vertical: true)
        }
        if let extra = EditorHostRuntime.shared.extraSettingsStorageSection() {
          extra
        }
        VStack(alignment: .leading, spacing: 8) {
          Text("Trash").font(.system(size: 13, weight: .semibold)).foregroundStyle(MacTheme.textPrimary)
          MacTrashList { Task { await measureProjects() } }
        }
      }
      .padding(22)
    }
    .task { await measureProjects() }
  }

  private func measureProjects() async {
    projectsBytes = await Task.detached(priority: .utility) { ProjectLibrary.localProjectsBytes() }.value
  }

  private var helpPane: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        paneHeader("Help", subtitle: "Keyboard reference and open-source credits.")
        SettingsSection("Resources") {
          Button { selectedTabID = Tab.shortcuts.id } label: {
            SettingsLine("keyboard", "Customize Keyboard Shortcuts") { SettingsValue(text: "⌘/") }
          }
          .buttonStyle(.plain)
          NavigationLink { CreditsView() } label: {
            SettingsLine("doc.text", "Credits & Open-Source Licences") { SettingsValue() }
          }
          .buttonStyle(.plain)
        }
      }
      .padding(22)
    }
  }

  private func paneHeader(_ title: String, subtitle: String) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(title)
        .font(.system(size: 19, weight: .bold))
        .foregroundStyle(MacTheme.textPrimary)
      Text(subtitle)
        .font(.system(size: 12))
        .foregroundStyle(MacTheme.textSecondary)
    }
  }
}

// MARK: - Automation Server: the local MCP server and the desktop apps' helper

private struct MacAutomationSettingsPane: View {
  private var local: LocalConnection { .shared }
  private var connector: LocalConnector { .shared }
  private var consent: LocalAIConsent { .shared }

  @State private var portDraft: String = ""
  @State private var portError: String? = nil
  @State private var revealToken = false
  @State private var copiedID: String? = nil
  @State private var customJSONProblem: String? = nil

  private let appGridColumns = [
    GridItem(.flexible(), spacing: 10),
    GridItem(.flexible(), spacing: 10)
  ]

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        VStack(alignment: .leading, spacing: 4) {
          Text("Automation Server")
            .font(.system(size: 19, weight: .bold))
            .foregroundStyle(MacTheme.textPrimary)
          Text("Control VidAgent locally over Streamable HTTP MCP or stdio desktop apps — 100% offline capable with instant ⌘Z undo.")
            .font(.system(size: 12))
            .foregroundStyle(MacTheme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        }

        // The one-time notice, in the same words as AI Edit's.
        if !consent.granted {
          VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
              Image(systemName: "hand.raised.fill")
                .font(.system(size: 13))
                .foregroundStyle(MacTheme.accentText)
              Text(LocalAIConsent.approvedGeneralNoticeTitle)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(MacTheme.textPrimary)
            }
            Text(LocalAIConsent.approvedGeneralNoticeBody)
              .font(.system(size: 11))
              .foregroundStyle(MacTheme.textSecondary)
              .fixedSize(horizontal: false, vertical: true)
            Button {
              consent.grant()
              if local.enabled { local.startIfEnabled() }
              if connector.on { connector.startLibraryBridgeIfNeeded() }
            } label: {
              Text("Allow")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(MacTheme.accentForeground)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 7))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("settings.automation.allowConsent")
          }
          .padding(14)
          .background(MacTheme.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 11))
          .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(MacTheme.accent.opacity(0.35), lineWidth: 1))
        }

        // 1. Local Streamable HTTP MCP Server (127.0.0.1 + Configurable Port + macOS Keychain Token)
        VStack(alignment: .leading, spacing: 14) {
          HStack(spacing: 10) {
            Image(systemName: "network")
              .font(.system(size: 15, weight: .semibold))
              .foregroundStyle(MacTheme.accentText)
              .frame(width: 28, height: 28)
              .background(MacTheme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
            VStack(alignment: .leading, spacing: 2) {
              Text("Enable Automation Server")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(MacTheme.textPrimary)
              Text("Loopback HTTP MCP (`127.0.0.1`) serving \(LocalTimelineBridge.localToolCount) local timeline & inspection tools, offline.")
                .font(.system(size: 11))
                .foregroundStyle(MacTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle("Enable Automation Server", isOn: Binding(get: { local.enabled }, set: { local.setEnabled($0) }))
              .labelsHidden()
              .toggleStyle(.switch)
              .tint(VA.gold)
              .accessibilityIdentifier("settings.automation.enableToggle")
          }

          if local.enabled {
            HStack(spacing: 7) {
              Circle()
                .fill(local.running ? Color(red: 0.25, green: 0.80, blue: 0.50) : Color.orange)
                .frame(width: 7, height: 7)
              Text(local.running ? "Listening at \(local.url)" : (local.problem ?? "Starting…"))
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(local.running ? MacTheme.textPrimary : .orange)
                .textSelection(.enabled)
              Spacer()
              Text("\(LocalTimelineBridge.localToolCount) local tools")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(MacTheme.accentText)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(MacTheme.accent.opacity(0.14), in: Capsule())
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(MacTheme.subtleLine, lineWidth: 1))
          }

          // Configurable Port
          VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
              Text("Port")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(MacTheme.textPrimary)
                .frame(width: 48, alignment: .leading)
              TextField("47321", text: $portDraft)
                .textFieldStyle(.plain)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(MacTheme.textPrimary)
                .padding(.horizontal, 9)
                .frame(width: 92, height: 28)
                .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(MacTheme.subtleLine, lineWidth: 1))
                .onSubmit { applyPort() }
                .accessibilityIdentifier("settings.automation.portField")
              Button("Apply") { applyPort() }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(MacTheme.textPrimary)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 6))
                .buttonStyle(.plain)
              if local.port != LocalConnection.defaultPort {
                Button("Reset (\(LocalConnection.defaultPort))") {
                  portError = nil
                  portDraft = String(LocalConnection.defaultPort)
                  _ = local.setPort(LocalConnection.defaultPort)
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(MacTheme.textSecondary)
                .buttonStyle(.plain)
              }
              Spacer()
              Text("1024–65535 · 127.0.0.1 only")
                .font(.system(size: 10.5))
                .foregroundStyle(MacTheme.textMuted)
            }
            if let portError {
              Text(portError)
                .font(.system(size: 11))
                .foregroundStyle(.orange)
            }
          }

          // Keychain Bearer Token
          if local.enabled {
            VStack(alignment: .leading, spacing: 8) {
              HStack(spacing: 6) {
                Text("Bearer Token")
                  .font(.system(size: 12, weight: .semibold))
                  .foregroundStyle(MacTheme.textPrimary)
                Label(local.keyInKeychain ? "macOS Keychain" : "Session memory", systemImage: "key.fill")
                  .font(.system(size: 10, weight: .semibold))
                  .foregroundStyle(MacTheme.textSecondary)
                  .padding(.horizontal, 7)
                  .padding(.vertical, 2.5)
                  .background(MacTheme.controlBg, in: Capsule())
                Spacer()
                Button(revealToken ? "Hide" : "Reveal") { revealToken.toggle() }
                  .font(.system(size: 11, weight: .medium))
                  .foregroundStyle(MacTheme.textSecondary)
                  .buttonStyle(.plain)
                Button("Regenerate") { local.rotateKey() }
                  .font(.system(size: 11, weight: .semibold))
                  .foregroundStyle(.orange)
                  .buttonStyle(.plain)
                  .accessibilityIdentifier("settings.automation.regenerateToken")
              }

              HStack(spacing: 8) {
                let shownKey = local.activeKey
                let display = shownKey.isEmpty
                  ? "No token yet"
                  : (revealToken ? shownKey : String(shownKey.prefix(9)) + "••••••••••••••••••••••••")
                Text(display)
                  .font(.system(size: 11.5, design: .monospaced))
                  .foregroundStyle(MacTheme.textSecondary)
                  .lineLimit(1)
                  .truncationMode(.middle)
                  .textSelection(.enabled)
                  .padding(.horizontal, 10)
                  .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                  .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 7))
                  .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(MacTheme.subtleLine, lineWidth: 1))

                copyPill(id: "token", title: "Copy Token") { local.validatedKeyForCopy() }
              }
            }

            VStack(alignment: .leading, spacing: 8) {
              Text("QUICK CONNECT COMMANDS (STREAMABLE HTTP)")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(MacTheme.textMuted)

              httpCommandRow(
                id: "claude-http",
                title: "Claude Code CLI",
                subtitle: "Adds `vidagent` over Streamable HTTP with Bearer auth",
                assetIcon: "ai-claude",
                tint: LocalAIProviderID.claude.accentColor,
                buttonTitle: "Copy Command"
              ) { local.validatedClaudeCodeCommand() }

              httpCommandRow(
                id: "codex-http",
                title: "ChatGPT & Codex CLI",
                subtitle: "Registers `vidagent` HTTP MCP (set `VIDAGENT_TOKEN` in your shell profile via Copy Token)",
                assetIcon: "ai-openai",
                tint: LocalAIProviderID.codex.accentColor,
                buttonTitle: "Copy Command"
              ) { local.validatedCodexCommand() }

              httpCommandRow(
                id: "json-http",
                title: "Any HTTP MCP Client",
                subtitle: "Copies `{ url, headers: { Authorization } }` JSON snippet",
                assetIcon: nil,
                tint: MacTheme.accentText,
                buttonTitle: "Copy JSON"
              ) { local.validatedConfigForCopy() }
            }
            .padding(.top, 2)
          }
        }
        .padding(16)
        .background(MacTheme.panelBg, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(MacTheme.hairline, lineWidth: 1))

        // 2. 1-Click Auto-Install for Desktop Apps (Unified LocalConnector stdio bridge)
        VStack(alignment: .leading, spacing: 12) {
          HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
              Text("1-CLICK DESKTOP APP AUTO-INSTALL (STDIO MCP)")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(MacTheme.textMuted)
              Text("Automatically writes VidAgent's local helper into each desktop app's MCP config file.")
                .font(.system(size: 11.5))
                .foregroundStyle(MacTheme.textSecondary)
            }
            Spacer()
            if connector.on {
              HStack(spacing: 5) {
                Circle().fill(Color(red: 0.25, green: 0.80, blue: 0.50)).frame(width: 6.5, height: 6.5)
                Text("Bridge active")
                  .font(.system(size: 10.5, weight: .semibold))
                  .foregroundStyle(Color(red: 0.25, green: 0.80, blue: 0.50))
              }
              .padding(.horizontal, 8)
              .padding(.vertical, 3)
              .background(Color(red: 0.25, green: 0.80, blue: 0.50).opacity(0.14), in: Capsule())
            }
          }

          LazyVGrid(columns: appGridColumns, spacing: 10) {
            ForEach(LocalConnector.App.allCases) { app in
              desktopAppCard(app)
            }
          }

          HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
              Text("Custom Stdio MCP JSON")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(MacTheme.textPrimary)
              Text("Copy `mcpServers` JSON for any other desktop app on this Mac.")
                .font(.system(size: 11))
                .foregroundStyle(MacTheme.textSecondary)
            }
            Spacer()
            if connector.customEnabled {
              Button("Turn off") { connector.disableCustomBridge() }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(MacTheme.textSecondary)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 6))
                .buttonStyle(.plain)
            }
            Button {
              customJSONProblem = nil
              guard consent.granted else {
                customJSONProblem = "Allow the one-time notice above first."
                return
              }
              if let json = connector.customMCPJSON(enableBridge: true) {
                UIPasteboard.general.string = json
                markCopied("stdio-json")
              } else {
                customJSONProblem = "This copy of VidAgent doesn't have its local AI helper."
              }
            } label: {
              HStack(spacing: 4) {
                Image(systemName: copiedID == "stdio-json" ? "checkmark" : "doc.on.doc")
                  .font(.system(size: 10.5, weight: .semibold))
                Text(copiedID == "stdio-json" ? "Copied" : "Copy Stdio JSON")
                  .font(.system(size: 11, weight: .semibold))
              }
              .foregroundStyle(MacTheme.accentForeground)
              .padding(.horizontal, 11)
              .frame(height: 26)
              .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
          }
          .padding(11)
          .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 9))
          .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(MacTheme.subtleLine, lineWidth: 1))

          if let customJSONProblem {
            Text(customJSONProblem)
              .font(.system(size: 11))
              .foregroundStyle(.orange)
          }
        }
        .padding(16)
        .background(MacTheme.panelBg, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(MacTheme.hairline, lineWidth: 1))
      }
      .padding(22)
    }
    .onAppear { portDraft = String(local.port) }
    .onChange(of: local.port) { _, next in
      portDraft = String(next)
    }
  }

  private func applyPort() {
    portError = nil
    let trimmed = portDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let value = UInt16(trimmed), LocalConnection.portRange.contains(value) else {
      portError = "Enter a port between \(LocalConnection.portRange.lowerBound) and \(LocalConnection.portRange.upperBound)."
      return
    }
    if !local.setPort(value) {
      portError = "Couldn't change the port."
    }
  }

  private func markCopied(_ id: String) {
    copiedID = id
    Task { @MainActor in
      try? await Task.sleep(for: .seconds(2))
      if copiedID == id { copiedID = nil }
    }
  }

  private func copyPill(id: String, title: String, provider: @escaping () -> String?) -> some View {
    Button {
      guard let text = provider(), !text.isEmpty else { return }
      UIPasteboard.general.string = text
      markCopied(id)
    } label: {
      HStack(spacing: 4) {
        Image(systemName: copiedID == id ? "checkmark" : "doc.on.doc")
          .font(.system(size: 10.5, weight: .semibold))
        Text(copiedID == id ? "Copied" : title)
          .font(.system(size: 11, weight: .semibold))
      }
      .foregroundStyle(MacTheme.accentForeground)
      .padding(.horizontal, 11)
      .frame(height: 30)
      .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 7))
    }
    .buttonStyle(.plain)
  }

  private func httpCommandRow(
    id: String,
    title: String,
    subtitle: String,
    assetIcon: String?,
    tint: Color,
    buttonTitle: String,
    provider: @escaping () -> String?
  ) -> some View {
    HStack(spacing: 10) {
      ZStack {
        RoundedRectangle(cornerRadius: 7)
          .fill(tint.opacity(0.16))
          .frame(width: 28, height: 28)
        if let assetIcon {
          Image(assetIcon)
            .resizable()
            .renderingMode(.template)
            .scaledToFit()
            .foregroundStyle(tint)
            .frame(width: 15, height: 15)
        } else {
          Image(systemName: "curlybraces")
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(tint)
        }
      }
      VStack(alignment: .leading, spacing: 1.5) {
        Text(title)
          .font(.system(size: 12, weight: .semibold))
          .foregroundStyle(MacTheme.textPrimary)
        Text(subtitle)
          .font(.system(size: 10.5))
          .foregroundStyle(MacTheme.textSecondary)
          .lineLimit(1)
      }
      Spacer(minLength: 6)
      Button {
        guard let text = provider(), !text.isEmpty else { return }
        UIPasteboard.general.string = text
        markCopied(id)
      } label: {
        HStack(spacing: 4) {
          Image(systemName: copiedID == id ? "checkmark" : "doc.on.doc")
            .font(.system(size: 10, weight: .semibold))
          Text(copiedID == id ? "Copied" : buttonTitle)
            .font(.system(size: 11, weight: .semibold))
        }
        .foregroundStyle(MacTheme.textPrimary)
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 6))
      }
      .buttonStyle(.plain)
    }
    .padding(10)
    .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 8))
    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(MacTheme.subtleLine, lineWidth: 1))
  }

  private func desktopAppCard(_ app: LocalConnector.App) -> some View {
    let added = connector.added(app)
    return VStack(alignment: .leading, spacing: 7) {
      HStack(spacing: 8) {
        ZStack {
          RoundedRectangle(cornerRadius: 7)
            .fill(app.accentColor.opacity(0.16))
            .frame(width: 28, height: 28)
          if let asset = app.assetIconName {
            Image(asset)
              .resizable()
              .renderingMode(.template)
              .scaledToFit()
              .foregroundStyle(app.accentColor)
              .frame(width: 15, height: 15)
          } else {
            Image(systemName: app.fallbackSymbol)
              .font(.system(size: 13, weight: .semibold))
              .foregroundStyle(app.accentColor)
          }
        }
        VStack(alignment: .leading, spacing: 1.5) {
          Text(app.name)
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(MacTheme.textPrimary)
            .lineLimit(1)
          Text(app.subtitle)
            .font(.system(size: 10.5))
            .foregroundStyle(MacTheme.textSecondary)
            .lineLimit(1)
        }
        Spacer(minLength: 4)
        Button(added ? "Remove" : "Add") {
          if added {
            connector.remove(app)
          } else if consent.granted {
            _ = connector.add(app)
          }
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(added ? MacTheme.textSecondary : MacTheme.accentForeground)
        .padding(.horizontal, 10)
        .frame(height: 24)
        .background(added ? MacTheme.controlBg : MacTheme.accent, in: RoundedRectangle(cornerRadius: 6))
        .buttonStyle(.plain)
        .disabled(!added && !consent.granted)
        .opacity(!added && !consent.granted ? 0.45 : 1)
      }
      Text(app.displayConfigPath)
        .font(.system(size: 10, design: .monospaced))
        .foregroundStyle(MacTheme.textMuted)
        .lineLimit(1)
        .truncationMode(.middle)
      if let problem = connector.problem[app] {
        Text(problem)
          .font(.system(size: 10.5))
          .foregroundStyle(.orange)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .padding(11)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 9))
    .overlay(
      RoundedRectangle(cornerRadius: 9)
        .strokeBorder(added ? Color(red: 0.25, green: 0.80, blue: 0.50).opacity(0.4) : MacTheme.subtleLine, lineWidth: 1)
    )
  }
}

/// The projects in Trash on this Mac, kept 30 days: each can be restored or deleted for good, or the whole Trash emptied.
/// The Storage & Trash pane shows it, and so does the sidebar's Trash. `changed` runs after anything in it changes.
struct MacTrashList: View {
  @Environment(ProjectLibrary.self) private var library
  var changed: () -> Void = {}
  @State private var trashed: [ProjectLibrary.TrashedProject] = []
  @State private var deleting: ProjectLibrary.TrashedProject?
  @State private var emptying = false

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if trashed.isEmpty {
        VStack(spacing: 8) {
          Image(systemName: "trash").font(.system(size: 28)).foregroundStyle(MacTheme.textMuted)
          Text("Trash is empty").font(.system(size: 14, weight: .semibold)).foregroundStyle(MacTheme.textPrimary)
          Text("Deleted projects stay here for \(ProjectLibrary.trashRetentionDays) days so you can restore them if you change your mind.")
            .font(.system(size: 12)).foregroundStyle(MacTheme.textSecondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 32).padding(.horizontal, 20)
        .background(MacTheme.panelBg, in: RoundedRectangle(cornerRadius: 12))
      } else {
        HStack {
          Text("Kept for \(ProjectLibrary.trashRetentionDays) days before permanent deletion")
            .font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary)
          Spacer()
          Button("Empty Trash", role: .destructive) { emptying = true }
            .font(.system(size: 11.5, weight: .semibold))
            .accessibilityIdentifier("storage-empty-trash")
        }
        .padding(.horizontal, 4)
        VStack(spacing: 0) {
          ForEach(Array(trashed.enumerated()), id: \.element.id) { i, item in
            if i > 0 { Divider().overlay(MacTheme.hairline).padding(.leading, 14) }
            HStack(spacing: 12) {
              VStack(alignment: .leading, spacing: 3) {
                Text(item.title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(MacTheme.textPrimary).lineLimit(1)
                Text("\(ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file)) · \(item.daysRemaining) \(item.daysRemaining == 1 ? "day" : "days") left")
                  .font(.system(size: 11).monospacedDigit()).foregroundStyle(MacTheme.textSecondary)
              }
              Spacer(minLength: 8)
              Button("Restore") {
                _ = library.restoreFromTrash(item.name, expectedEntryID: item.entryID)
                library.refresh()
                refresh()
              }
              .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(MacTheme.accentForeground)
              .padding(.horizontal, 12).frame(height: 26)
              .background(MacTheme.accent, in: Capsule())
              .buttonStyle(.plain)
              .accessibilityIdentifier("trash-restore-\(item.name)")
              Button { deleting = item } label: {
                Image(systemName: "trash").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.red)
                  .frame(width: 28, height: 28).background(MacTheme.controlBg, in: Circle())
              }
              .buttonStyle(.plain)
              .accessibilityLabel("Delete \(item.title) permanently")
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
          }
        }
        .background(MacTheme.panelBg, in: RoundedRectangle(cornerRadius: 12))
      }
    }
    .task { refresh() }
    .confirmationDialog("Delete \"\(deleting?.title ?? "this project")\" permanently?",
                        isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
      Button("Delete permanently", role: .destructive) {
        if let item = deleting { library.permanentlyDeleteFromTrash(item.name, expectedEntryID: item.entryID) }
        deleting = nil
        refresh()
      }
      Button("Cancel", role: .cancel) { deleting = nil }
    } message: {
      Text("This can't be undone. Your original files stay.")
    }
    .confirmationDialog("Empty Trash?", isPresented: $emptying, titleVisibility: .visible) {
      Button("Empty Trash (\(trashed.count))", role: .destructive) {
        library.emptyTrash(onlyEntryIDs: Set(trashed.map(\.entryID)))
        refresh()
      }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("All \(trashed.count) projects in Trash will be permanently deleted from this Mac. Your original files stay.")
    }
  }

  private func refresh() {
    Task {
      trashed = await Task.detached(priority: .utility) { ProjectLibrary.trashedProjects() }.value
      changed()
    }
  }
}

/// Registers the Settings `UIWindow` so `FrontProbe` and `RenderHost` exclude it from project-window routing.
private struct MacSettingsWindowProbe: UIViewRepresentable {
  final class ProbeView: UIView {
    private weak var registeredWindow: UIWindow?
    override func didMoveToWindow() {
      super.didMoveToWindow()
      if let old = registeredWindow, old !== window {
        MacSettingsWindow.unregisterWindow(old)
      }
      registeredWindow = window
      if let window {
        MacSettingsWindow.registerWindow(window)
      }
    }
    func tearDown() {
      if let old = registeredWindow {
        MacSettingsWindow.unregisterWindow(old)
        registeredWindow = nil
      }
    }
  }

  func makeUIView(context: Context) -> ProbeView {
    let v = ProbeView()
    v.isUserInteractionEnabled = false
    return v
  }
  func updateUIView(_ uiView: ProbeView, context: Context) {}
  static func dismantleUIView(_ uiView: ProbeView, coordinator: ()) {
    uiView.tearDown()
  }
}
