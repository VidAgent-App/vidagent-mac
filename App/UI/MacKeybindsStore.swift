// Keyboard Shortcuts Store + Interactive Keybinds Editor: Single source of truth for customizable
// timeline shortcuts and NLE keymap presets. Synced live to TimelineMenu, menu bar KeyboardShortcuts, and the ⌘/
// Shortcuts reference sheet.
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Portable keyboard shortcut descriptor (codable for UserDefaults persistence & JSON import/export).
struct MacKeyBinding: Codable, Equatable, Hashable, Sendable {
  /// Canonical key token: "space", "delete", "left", "right", "up", "down", "home", "end", "return", "tab", or single lowercase character.
  var key: String
  var command: Bool = false
  var shift: Bool = false
  var option: Bool = false
  var control: Bool = false

  static let validNamedKeys: Set<String> = [
    "space", "delete", "deleteForward", "left", "right", "up", "down", "home", "end", "return", "tab"
  ]

  /// True only for known named key tokens or a single non-whitespace printable character.
  var isValidKey: Bool {
    if Self.validNamedKeys.contains(key) { return true }
    let normalized = key.lowercased()
    guard normalized.count == 1 else { return false }
    return normalized.unicodeScalars.allSatisfy { !$0.properties.isWhitespace && $0.value >= 0x21 && $0.value != 0x7F }
  }

  /// Returns a canonicalized copy (lowercasing single-character keys) if valid, else `nil`.
  var validated: MacKeyBinding? {
    guard isValidKey else { return nil }
    let normalizedKey = Self.validNamedKeys.contains(key) ? key : key.lowercased()
    return MacKeyBinding(key: normalizedKey, command: command, shift: shift, option: option, control: control)
  }

  var eventModifiers: EventModifiers {
    var m: EventModifiers = []
    if command { m.insert(.command) }
    if shift { m.insert(.shift) }
    if option { m.insert(.option) }
    if control { m.insert(.control) }
    return m
  }

  var keyEquivalent: KeyEquivalent {
    switch key {
    case "space": return .space
    case "delete": return .delete
    case "deleteForward": return .deleteForward
    case "left": return .leftArrow
    case "right": return .rightArrow
    case "up": return .upArrow
    case "down": return .downArrow
    case "home": return .home
    case "end": return .end
    case "return": return .return
    case "tab": return .tab
    default:
      if let ch = key.lowercased().first {
        return KeyEquivalent(ch)
      }
      return .space
    }
  }

  var keyboardShortcut: KeyboardShortcut {
    KeyboardShortcut(keyEquivalent, modifiers: eventModifiers)
  }

  /// Human-readable macOS shortcut string (`⌃ ⇧ ⌥ ⌘` in standard order, matching `TimelineCommand.keyLabel`).
  var displayLabel: String {
    var out = ""
    if control { out += "⌃" }
    if shift { out += "⇧" }
    if option { out += "⌥" }
    if command { out += "⌘" }
    switch key {
    case "space": out += "Space"
    case "delete": out += "⌫"
    case "deleteForward": out += "⌦"
    case "left": out += "←"
    case "right": out += "→"
    case "up": out += "↑"
    case "down": out += "↓"
    case "home": out += "Home"
    case "end": out += "End"
    case "return": out += "↩"
    case "tab": out += "⇥"
    default: out += key.uppercased()
    }
    return out
  }

  var conflictsWithTyping: Bool {
    if ["left", "right", "up", "down", "home", "end", "delete", "deleteForward", "return", "tab"].contains(key) {
      return true
    }
    return !command && !control
  }

  static func from(_ ks: KeyboardShortcut) -> MacKeyBinding {
    let token: String
    switch ks.key {
    case .space: token = "space"
    case .delete: token = "delete"
    case .deleteForward: token = "deleteForward"
    case .leftArrow: token = "left"
    case .rightArrow: token = "right"
    case .upArrow: token = "up"
    case .downArrow: token = "down"
    case .home: token = "home"
    case .end: token = "end"
    case .return: token = "return"
    case .tab: token = "tab"
    default: token = String(ks.key.character).lowercased()
    }
    return MacKeyBinding(
      key: token,
      command: ks.modifiers.contains(.command),
      shift: ks.modifiers.contains(.shift),
      option: ks.modifiers.contains(.option),
      control: ks.modifiers.contains(.control)
    )
  }

  static func from(keyPress press: KeyPress) -> MacKeyBinding? {
    if press.key == .escape { return nil }
    let token: String?
    switch press.key {
    case .space: token = "space"
    case .delete: token = "delete"
    case .deleteForward: token = "deleteForward"
    case .leftArrow: token = "left"
    case .rightArrow: token = "right"
    case .upArrow: token = "up"
    case .downArrow: token = "down"
    case .home: token = "home"
    case .end: token = "end"
    case .return: token = "return"
    case .tab: token = "tab"
    default:
      let ch = String(press.key.character).lowercased()
      token = ch.count == 1 ? ch : nil
    }
    guard let key = token, !key.isEmpty else { return nil }
    return MacKeyBinding(
      key: key,
      command: press.modifiers.contains(.command),
      shift: press.modifiers.contains(.shift),
      option: press.modifiers.contains(.option),
      control: press.modifiers.contains(.control)
    )
  }
}

enum MacKeymapPreset: String, CaseIterable, Identifiable, Codable {
  case custom = "custom"
  case vidagent = "vidagent"
  case finalCutPro = "finalCutPro"
  case davinciResolve = "davinciResolve"
  case premierePro = "premierePro"

  var id: String { rawValue }

  var title: String {
    switch self {
    case .custom: "Custom"
    case .vidagent: "VidAgent"
    case .finalCutPro: "Final Cut Pro"
    case .davinciResolve: "DaVinci Resolve"
    case .premierePro: "Premiere Pro"
    }
  }

  /// Presets selectable directly in the preset picker (Custom activates automatically on manual edits).
  static let pickerOrder: [MacKeymapPreset] = [.custom, .vidagent, .finalCutPro, .davinciResolve, .premierePro]

  /// Command overrides relative to VidAgent's default bindings.
  func presetOverrides() -> [TimelineCommand: MacKeyBinding] {
    switch self {
    case .custom, .vidagent:
      return [:]
    case .finalCutPro:
      return [
        .selectTool: MacKeyBinding(key: "a"),
        .bladeTool: MacKeyBinding(key: "b"),
        .split: MacKeyBinding(key: "b", command: true),
        .splitAll: MacKeyBinding(key: "b", command: true, shift: true),
        .deleteBefore: MacKeyBinding(key: "[", option: true),
        .deleteAfter: MacKeyBinding(key: "]", option: true),
        .previousMarker: MacKeyBinding(key: ";", control: true),
        .nextMarker: MacKeyBinding(key: "'", control: true),
        .freezeFrame: MacKeyBinding(key: "f", option: true),
        .toggleDeactivateClip: MacKeyBinding(key: "v"),
        .createCompoundClip: MacKeyBinding(key: "g", option: true),
        .ungroupCompoundClip: MacKeyBinding(key: "g", command: true, shift: true, option: true),
        .toggleSnapping: MacKeyBinding(key: "n"),
        .toggleSkim: MacKeyBinding(key: "s"),
        .toggleMarker: MacKeyBinding(key: "m"),
        .toggleMute: MacKeyBinding(key: "m", shift: true),
        .zoomIn: MacKeyBinding(key: "=", command: true),
        .zoomOut: MacKeyBinding(key: "-", command: true),
        .zoomToFit: MacKeyBinding(key: "z", shift: true),
      ]
    case .davinciResolve:
      return [
        .selectTool: MacKeyBinding(key: "a"),
        .bladeTool: MacKeyBinding(key: "b"),
        .split: MacKeyBinding(key: "\\", command: true),
        .splitAll: MacKeyBinding(key: "\\", command: true, shift: true),
        .deleteBefore: MacKeyBinding(key: "[", shift: true),
        .deleteAfter: MacKeyBinding(key: "]", shift: true),
        .toggleDeactivateClip: MacKeyBinding(key: "d"),
        .duplicate: MacKeyBinding(key: "d", command: true),
        .toggleMarker: MacKeyBinding(key: "m"),
        .toggleMute: MacKeyBinding(key: "m", option: true),
        .toggleSnapping: MacKeyBinding(key: "n"),
        .clearInOut: MacKeyBinding(key: "x", option: true),
        .zoomIn: MacKeyBinding(key: "=", command: true),
        .zoomOut: MacKeyBinding(key: "-", command: true),
        .zoomToFit: MacKeyBinding(key: "z", shift: true),
      ]
    case .premierePro:
      return [
        .selectTool: MacKeyBinding(key: "v"),
        .bladeTool: MacKeyBinding(key: "c"),
        .split: MacKeyBinding(key: "b", command: true),
        .splitAll: MacKeyBinding(key: "b", command: true, shift: true),
        .deleteBefore: MacKeyBinding(key: "q"),
        .deleteAfter: MacKeyBinding(key: "w"),
        .toggleDeactivateClip: MacKeyBinding(key: "e", shift: true),
        .toggleSnapping: MacKeyBinding(key: "s"),
        .toggleSkim: MacKeyBinding(key: "s", option: true),
        .toggleMarker: MacKeyBinding(key: "m"),
        .toggleMute: MacKeyBinding(key: "m", shift: true),
        .zoomIn: MacKeyBinding(key: "="),
        .zoomOut: MacKeyBinding(key: "-"),
        .zoomToFit: MacKeyBinding(key: "\\"),
      ]
    }
  }
}

/// Exportable JSON envelope for backing up and sharing custom keymaps.
struct MacKeymapExportDocument: Codable, Equatable {
  var version: Int = 1
  var preset: MacKeymapPreset
  var overrides: [String: MacKeyBinding]
}

/// Single-source-of-truth store for desktop keyboard shortcuts & NLE presets.
@MainActor @Observable final class MacKeybindsStore {
  static let shared = MacKeybindsStore()

  private static let presetDefaultsKey = "macKeybinds.preset.v1"
  private static let overridesDefaultsKey = "macKeybinds.overrides.v1"

  private(set) var preset: MacKeymapPreset
  private(set) var customOverrides: [TimelineCommand: MacKeyBinding]
  /// True while the user is actively recording a new keybind in Settings (suspends live menu dispatch).
  var isRecordingShortcut = false

  init() {
    let rawPreset = UserDefaults.standard.string(forKey: Self.presetDefaultsKey) ?? MacKeymapPreset.vidagent.rawValue
    self.preset = MacKeymapPreset(rawValue: rawPreset) ?? .vidagent
    if let data = UserDefaults.standard.data(forKey: Self.overridesDefaultsKey),
       let decoded = try? JSONDecoder().decode([String: MacKeyBinding].self, from: data) {
      var mapped: [TimelineCommand: MacKeyBinding] = [:]
      for (k, v) in decoded {
        if let cmd = TimelineCommand(rawValue: k), let clean = v.validated {
          mapped[cmd] = clean
        }
      }
      self.customOverrides = mapped
    } else {
      self.customOverrides = [:]
    }
  }

  /// Active binding for `command` (custom override -> preset override -> VidAgent default).
  func binding(for command: TimelineCommand) -> MacKeyBinding {
    if let custom = customOverrides[command] { return custom }
    if let fromPreset = preset.presetOverrides()[command] { return fromPreset }
    return MacKeyBinding.from(command.shortcut)
  }

  func shortcut(for command: TimelineCommand) -> KeyboardShortcut {
    binding(for: command).keyboardShortcut
  }

  func label(for command: TimelineCommand) -> String {
    binding(for: command).displayLabel
  }

  func isCustomized(_ command: TimelineCommand) -> Bool {
    customOverrides[command] != nil
  }

  func hasAnyCustomizations() -> Bool {
    !customOverrides.isEmpty || preset != .vidagent
  }

  func applyPreset(_ next: MacKeymapPreset) {
    if next == .custom {
      preset = .custom
      persist()
      return
    }
    preset = next
    customOverrides.removeAll()
    persist()
  }

  func setBinding(_ binding: MacKeyBinding, for command: TimelineCommand) {
    let base = preset == .custom
      ? MacKeyBinding.from(command.shortcut)
      : (preset.presetOverrides()[command] ?? MacKeyBinding.from(command.shortcut))
    if binding == base {
      customOverrides.removeValue(forKey: command)
    } else {
      // Preserve current preset overrides as custom base if switching out of a named NLE preset.
      if preset != .custom && preset != .vidagent {
        var merged = preset.presetOverrides()
        for (k, v) in customOverrides { merged[k] = v }
        customOverrides = merged
      }
      customOverrides[command] = binding
      preset = .custom
    }
    persist()
  }

  func reset(_ command: TimelineCommand) {
    customOverrides.removeValue(forKey: command)
    if customOverrides.isEmpty && preset == .custom {
      preset = .vidagent
    }
    persist()
  }

  func resetAll() {
    preset = .vidagent
    customOverrides.removeAll()
    persist()
  }

  /// Reserved app-level menu bar shortcuts outside `TimelineCommand` that should surface collision warnings.
  static let reservedAppShortcuts: [(binding: MacKeyBinding, title: String)] = [
    (MacKeyBinding(key: ",", command: true), "Settings"),
    (MacKeyBinding(key: "n", command: true), "New Video"),
    (MacKeyBinding(key: "n", command: true, shift: true), "New Folder"),
    (MacKeyBinding(key: "k", command: true), "Quick Finder"),
    (MacKeyBinding(key: "s", command: true), "Save Project Draft"),
    (MacKeyBinding(key: "e", command: true, shift: true), "Explore"),
    (MacKeyBinding(key: "s", command: true, option: true), "Toggle Sidebar"),
    (MacKeyBinding(key: "1", command: true, option: true), "Toggle Media Browser"),
    (MacKeyBinding(key: "2", command: true, option: true), "Vertical 50/50 Split"),
    (MacKeyBinding(key: "3", command: true, option: true), "Toggle Inspector"),
  ]

  /// Commands currently bound to the exact same `binding` (excluding `command`).
  func collisions(for binding: MacKeyBinding, excluding command: TimelineCommand) -> [TimelineCommand] {
    TimelineCommand.allCases.filter { other in
      other != command && self.binding(for: other) == binding
    }
  }

  /// Human-readable names of all colliding commands (including reserved app menu shortcuts).
  func collisionNames(for binding: MacKeyBinding, excluding command: TimelineCommand) -> [String] {
    var names = collisions(for: binding, excluding: command).map(\.title)
    for reserved in Self.reservedAppShortcuts where reserved.binding == binding {
      names.append(reserved.title)
    }
    return names
  }

  func exportJSON() throws -> Data {
    let rawOverrides = Dictionary(uniqueKeysWithValues: customOverrides.map { ($0.key.rawValue, $0.value) })
    let doc = MacKeymapExportDocument(version: 1, preset: preset, overrides: rawOverrides)
    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    return try enc.encode(doc)
  }

  func importJSON(_ data: Data) throws {
    let doc = try JSONDecoder().decode(MacKeymapExportDocument.self, from: data)
    guard doc.version == 1 else {
      throw NSError(domain: "com.vidagent.keybinds", code: 1, userInfo: [
        NSLocalizedDescriptionKey: "Unsupported keyboard shortcuts file version."
      ])
    }
    var mapped: [TimelineCommand: MacKeyBinding] = [:]
    for (k, v) in doc.overrides {
      guard let cmd = TimelineCommand(rawValue: k) else {
        throw NSError(domain: "com.vidagent.keybinds", code: 2, userInfo: [
          NSLocalizedDescriptionKey: "Unknown command \"\(k)\" in keyboard shortcuts file."
        ])
      }
      guard let clean = v.validated else {
        throw NSError(domain: "com.vidagent.keybinds", code: 3, userInfo: [
          NSLocalizedDescriptionKey: "Invalid shortcut key \"\(v.key)\" for \(cmd.title)."
        ])
      }
      mapped[cmd] = clean
    }
    preset = doc.preset
    customOverrides = mapped
    persist()
  }

  private func persist() {
    UserDefaults.standard.set(preset.rawValue, forKey: Self.presetDefaultsKey)
    let raw = Dictionary(uniqueKeysWithValues: customOverrides.map { ($0.key.rawValue, $0.value) })
    if let encoded = try? JSONEncoder().encode(raw) {
      UserDefaults.standard.set(encoded, forKey: Self.overridesDefaultsKey)
    }
  }
}

/// Portable JSON FileDocument for exporting keymaps via SwiftUI `.fileExporter`.
struct MacKeymapFileDocument: FileDocument {
  static var readableContentTypes: [UTType] { [.json] }
  var data: Data

  init(data: Data) { self.data = data }

  init(configuration: ReadConfiguration) throws {
    self.data = configuration.file.regularFileContents ?? Data()
  }

  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
    FileWrapper(regularFileWithContents: data)
  }
}


struct MacKeybindsSettingsView: View {
  private var store: MacKeybindsStore { .shared }
  @Environment(\.scenePhase) private var scenePhase
  @State private var query = ""
  @State private var recordingCommand: TimelineCommand? = nil
  @State private var collisionNotice: String? = nil
  @State private var exportDoc: MacKeymapFileDocument? = nil
  @State private var showExporter = false
  @State private var showImporter = false
  @State private var statusMessage: String? = nil

  private func cancelRecording() {
    if recordingCommand != nil || store.isRecordingShortcut {
      recordingCommand = nil
      store.isRecordingShortcut = false
    }
  }

  private struct Category: Identifiable {
    let id: String
    let title: String
    let commands: [TimelineCommand]
  }

  private var categories: [Category] {
    let all: [Category] = [
      Category(id: "playback", title: "Playback & Shuttle", commands: [
        .playPause, .playInToOut, .shuttleReverse, .shuttleStop, .shuttleForward,
        .goToStart, .goToEnd, .previousFrame, .nextFrame, .backSecond, .forwardSecond, .previousCut, .nextCut
      ]),
      Category(id: "tools", title: "Tools & Selection", commands: [
        .selectTool, .bladeTool, .selectLeftwardTool, .selectRightwardTool, .selectAll
      ]),
      Category(id: "edit", title: "Timeline Editing", commands: [
        .split, .splitAll, .deleteBefore, .deleteAfter, .markIn, .markOut, .clearInOut, .rippleDeleteRange,
        .freezeFrame, .duplicate, .deleteSelection, .toggleDeactivateClip,
        .groupClips, .ungroupClips, .createCompoundClip, .ungroupCompoundClip,
        .undo, .redo, .cut, .copy, .paste, .copyAttributes, .pasteAttributes
      ]),
      Category(id: "audio", title: "Audio, Markers & Nudge", commands: [
        .toggleMute, .toggleMarker, .previousMarker, .nextMarker,
        .nudgeLeft, .nudgeRight, .nudgeUp, .nudgeDown,
        .nudgeLeftFast, .nudgeRightFast, .nudgeUpFast, .nudgeDownFast
      ]),
      Category(id: "view", title: "View, Zoom, AI & File", commands: [
        .toggleSnapping, .toggleSkim, .toggleScopes, .zoomIn, .zoomOut, .zoomToFit,
        .openKeyframeGraphs, .toggleAIChat, .askEditPilot, .newEditPilotChat,
        .importMedia, .openExportDialog, .showShortcuts, .fullScreen
      ]),
    ]
    let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !q.isEmpty else { return all }
    return all.compactMap { cat in
      let filtered = cat.commands.filter { cmd in
        cmd.title.lowercased().contains(q)
          || store.label(for: cmd).lowercased().contains(q)
          || cat.title.lowercased().contains(q)
      }
      return filtered.isEmpty ? nil : Category(id: cat.id, title: cat.title, commands: filtered)
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      // Header controls: Preset picker + Search + Export/Import + Reset
      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 10) {
          Text("Preset")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(MacTheme.textSecondary)

          Picker("Preset", selection: Binding(
            get: { store.preset },
            set: { next in
              recordingCommand = nil
              store.isRecordingShortcut = false
              store.applyPreset(next)
              collisionNotice = nil
              flashStatus("Switched to \(next.title) keymap")
            }
          )) {
            ForEach(MacKeymapPreset.pickerOrder) { p in
              Text(p.title).tag(p)
            }
          }
          .pickerStyle(.menu)
          .labelsHidden()
          .padding(.horizontal, 10)
          .frame(height: 28)
          .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 6))
          .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(MacTheme.hairline, lineWidth: 1))
          .accessibilityIdentifier("settings.shortcuts.preset")

          Spacer(minLength: 8)

          Button {
            showImporter = true
          } label: {
            Label("Import…", systemImage: "square.and.arrow.down")
              .font(.system(size: 11.5, weight: .medium))
              .foregroundStyle(MacTheme.textPrimary)
              .padding(.horizontal, 10).frame(height: 28)
              .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 6))
          }
          .buttonStyle(.plain)

          Button {
            if let data = try? store.exportJSON() {
              exportDoc = MacKeymapFileDocument(data: data)
              showExporter = true
            }
          } label: {
            Label("Export…", systemImage: "square.and.arrow.up")
              .font(.system(size: 11.5, weight: .medium))
              .foregroundStyle(MacTheme.textPrimary)
              .padding(.horizontal, 10).frame(height: 28)
              .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 6))
          }
          .buttonStyle(.plain)

          Button {
            recordingCommand = nil
            store.isRecordingShortcut = false
            store.resetAll()
            collisionNotice = nil
            flashStatus("Reset all shortcuts to VidAgent defaults")
          } label: {
            Text("Reset")
              .font(.system(size: 11.5, weight: .semibold))
              .foregroundStyle(store.hasAnyCustomizations() ? MacTheme.accentText : MacTheme.textMuted)
              .padding(.horizontal, 10).frame(height: 28)
              .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 6))
          }
          .buttonStyle(.plain)
          .disabled(!store.hasAnyCustomizations())
          .accessibilityIdentifier("settings.shortcuts.resetAll")
        }

        // Search box
        HStack(spacing: 7) {
          Image(systemName: "magnifyingglass")
            .font(.system(size: 11.5))
            .foregroundStyle(MacTheme.textMuted)
          TextField("Search actions or keys…", text: $query)
            .textFieldStyle(.plain)
            .font(.system(size: 12.5))
            .foregroundStyle(MacTheme.textPrimary)
            .accessibilityIdentifier("settings.shortcuts.search")
          if !query.isEmpty {
            Button { query = "" } label: {
              Image(systemName: "xmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(MacTheme.textMuted)
            }
            .buttonStyle(.plain)
          }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(MacTheme.hairline, lineWidth: 1))

        if let notice = collisionNotice ?? statusMessage {
          HStack(spacing: 6) {
            Image(systemName: collisionNotice != nil ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
              .font(.system(size: 11))
              .foregroundStyle(collisionNotice != nil ? VA.gold : .green)
            Text(notice)
              .font(.system(size: 11.5, weight: .medium))
              .foregroundStyle(MacTheme.textSecondary)
            Spacer()
          }
        }
      }
      .padding(16)
      .background(MacTheme.panelBg)

      Rectangle().fill(MacTheme.hairline).frame(height: 1)

      // Categorized keybind rows
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 16) {
          if categories.isEmpty {
            VStack(spacing: 8) {
              Image(systemName: "keyboard")
                .font(.system(size: 26))
                .foregroundStyle(MacTheme.textMuted)
              Text("No actions match \"\(query)\"")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(MacTheme.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 48)
          } else {
            ForEach(categories) { cat in
              VStack(alignment: .leading, spacing: 6) {
                Text(cat.title.uppercased())
                  .font(.system(size: 10.5, weight: .bold))
                  .tracking(0.6)
                  .foregroundStyle(MacTheme.accentText)
                  .padding(.horizontal, 4)

                VStack(spacing: 0) {
                  ForEach(Array(cat.commands.enumerated()), id: \.element) { idx, cmd in
                    if idx > 0 {
                      Rectangle().fill(MacTheme.subtleLine).frame(height: 1).padding(.leading, 12)
                    }
                    shortcutRow(cmd)
                  }
                }
                .background(MacTheme.panelBg, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(MacTheme.hairline, lineWidth: 1))
              }
            }
          }
        }
        .padding(16)
      }
    }
    .background(MacTheme.windowBg)
    .onDisappear {
      cancelRecording()
    }
    .onChange(of: scenePhase) { _, phase in
      if phase != .active { cancelRecording() }
    }
    .onChange(of: query) { _, _ in
      cancelRecording()
    }
    .onReceive(NotificationCenter.default.publisher(for: UIScene.willDeactivateNotification)) { _ in
      cancelRecording()
    }
    .onReceive(NotificationCenter.default.publisher(for: UIWindow.didResignKeyNotification)) { _ in
      cancelRecording()
    }
    .fileExporter(
      isPresented: $showExporter,
      document: exportDoc ?? MacKeymapFileDocument(data: Data()),
      contentType: .json,
      defaultFilename: "VidAgent-Shortcuts-\(store.preset.rawValue)"
    ) { result in
      switch result {
      case .success: flashStatus("Exported keyboard shortcuts")
      case .failure(let err): collisionNotice = err.localizedDescription
      }
    }
    .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { result in
      switch result {
      case .success(let url):
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
          let data = try Data(contentsOf: url)
          try store.importJSON(data)
          collisionNotice = nil
          flashStatus("Imported keyboard shortcuts (\(store.preset.title))")
        } catch {
          collisionNotice = "Couldn't import shortcuts: \(error.localizedDescription)"
        }
      case .failure(let err):
        collisionNotice = err.localizedDescription
      }
    }
  }

  private func shortcutRow(_ cmd: TimelineCommand) -> some View {
    let binding = store.binding(for: cmd)
    let conflictNames = store.collisionNames(for: binding, excluding: cmd)
    let isRecording = recordingCommand == cmd
    let modified = store.isCustomized(cmd)

    return HStack(spacing: 10) {
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 6) {
          Text(cmd.title)
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(MacTheme.textPrimary)
          if modified {
            Circle()
              .fill(MacTheme.accent)
              .frame(width: 5, height: 5)
              .help("Customized")
          }
        }
        if !conflictNames.isEmpty {
          let names = conflictNames.joined(separator: ", ")
          Label("Conflicts with \(names)", systemImage: "exclamationmark.triangle.fill")
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(VA.gold)
        }
      }

      Spacer(minLength: 8)

      if modified {
        Button {
          store.reset(cmd)
          collisionNotice = nil
        } label: {
          Image(systemName: "arrow.counterclockwise")
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(MacTheme.textMuted)
            .frame(width: 22, height: 22)
        }
        .buttonStyle(.plain)
        .help("Reset \(cmd.title) to default")
      }

      MacKeyCaptureButton(
        label: binding.displayLabel,
        isRecording: isRecording,
        hasConflict: !conflictNames.isEmpty,
        onToggleRecord: {
          if isRecording {
            recordingCommand = nil
            store.isRecordingShortcut = false
          } else {
            recordingCommand = cmd
            store.isRecordingShortcut = true
          }
        },
        onCapture: { captured in
          let hits = store.collisionNames(for: captured, excluding: cmd)
          store.setBinding(captured, for: cmd)
          recordingCommand = nil
          store.isRecordingShortcut = false
          if !hits.isEmpty {
            collisionNotice = "\(captured.displayLabel) is also bound to \(hits.joined(separator: ", "))."
          } else {
            collisionNotice = nil
            flashStatus("Bound \(cmd.title) to \(captured.displayLabel)")
          }
        },
        onCancel: {
          recordingCommand = nil
          store.isRecordingShortcut = false
        }
      )
      .accessibilityIdentifier("settings.shortcut.\(cmd.rawValue)")
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .contentShape(Rectangle())
  }

  private func flashStatus(_ msg: String) {
    statusMessage = msg
    Task { @MainActor in
      try? await Task.sleep(for: .seconds(2.5))
      if statusMessage == msg { statusMessage = nil }
    }
  }
}

/// Click-to-record keycap control using SwiftUI focusable `.onKeyPress` (Escape cancels).
private struct MacKeyCaptureButton: View {
  let label: String
  let isRecording: Bool
  let hasConflict: Bool
  let onToggleRecord: () -> Void
  let onCapture: (MacKeyBinding) -> Void
  let onCancel: () -> Void

  @FocusState private var focused: Bool

  var body: some View {
    Button(action: onToggleRecord) {
      Text(isRecording ? "Press keys…" : label)
        .font(.system(size: 11, weight: .semibold).monospaced())
        .foregroundStyle(isRecording ? MacTheme.accentForeground : MacTheme.textPrimary)
        .padding(.horizontal, 9)
        .frame(minWidth: 64, minHeight: 24)
        .background(
          isRecording ? MacTheme.accent : MacTheme.controlBg,
          in: RoundedRectangle(cornerRadius: 5)
        )
        .overlay(
          RoundedRectangle(cornerRadius: 5)
            .strokeBorder(
              isRecording ? MacTheme.accent : (hasConflict ? VA.gold : MacTheme.hairline),
              lineWidth: isRecording || hasConflict ? 1.25 : 1
            )
        )
    }
    .buttonStyle(.plain)
    .focusable(isRecording)
    .focused($focused)
    .onChange(of: isRecording) { _, rec in
      focused = rec
    }
    .onKeyPress { press in
      guard isRecording else { return .ignored }
      if press.key == .escape {
        onCancel()
        return .handled
      }
      if let binding = MacKeyBinding.from(keyPress: press) {
        onCapture(binding)
        return .handled
      }
      return .ignored
    }
    .help(isRecording ? "Press a key combination (Esc to cancel)" : "Click to rebind shortcut")
  }
}
