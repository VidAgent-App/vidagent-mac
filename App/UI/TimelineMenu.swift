// The timeline editor's keys, and the Mac's Timeline menu that lists them: play, split, Q and W, the arrow
// keys, the zoom keys and full screen. Each command and its key is written once, here (TimelineCommand); the editor
// does them (TimelineEditor.run) and puts itself on TimelineMenu while it's open. The menu bar holds the keys, so each
// shows beside its command.
import SwiftUI
import UIKit
import VideoAgentCore

/// What the timeline's keys and the Timeline menu do.
enum TimelineCommand: String, CaseIterable, Hashable, Codable {
  case playPause, playInToOut
  case shuttleReverse, shuttleStop, shuttleForward
  case selectTool, bladeTool, selectLeftwardTool, selectRightwardTool
  case split, splitAll, deleteBefore, deleteAfter, freezeFrame, duplicate, deleteSelection
  case toggleDeactivateClip, groupClips, ungroupClips
  case markIn, markOut, clearInOut, rippleDeleteRange
  case toggleMute, toggleSnapping, toggleSkim, toggleScopes
  case goToStart, goToEnd, previousFrame, nextFrame, backSecond, forwardSecond, previousCut, nextCut
  case zoomIn, zoomOut, zoomToFit
  case toggleMarker, previousMarker, nextMarker
  case nudgeLeft, nudgeRight, nudgeUp, nudgeDown
  case nudgeLeftFast, nudgeRightFast, nudgeUpFast, nudgeDownFast
  case openKeyframeGraphs, toggleAIChat, askEditPilot, newEditPilotChat, importMedia, openExportDialog, showShortcuts
  case fullScreen
  /// The Edit menu's (EditMenuItems): the editor's own undo and redo, and ⌘X ⌘C ⌘V for a selected clip, text, sound or sticker.
  /// ⌘A selects everything on the desktop timeline (with nothing being typed).
  case undo, redo, cut, copy, paste, selectAll
  case copyAttributes, pasteAttributes
  case createCompoundClip, ungroupCompoundClip

  /// The menu's name for it.
  var title: String {
    switch self {
    case .playPause: "Play/Pause"
    case .playInToOut: "Play In to Out"
    case .shuttleReverse: "Shuttle Reverse"
    case .shuttleStop: "Shuttle Stop"
    case .shuttleForward: "Shuttle Forward"
    case .selectTool: "Select Tool"
    case .bladeTool: "Blade Tool"
    case .selectLeftwardTool: "Select Leftward"
    case .selectRightwardTool: "Select Rightward"
    case .split: "Split"
    case .splitAll: "Split All Tracks"
    case .deleteBefore: "Delete Before Playhead"
    case .deleteAfter: "Delete After Playhead"
    case .freezeFrame: "Freeze Frame"
    case .duplicate: "Duplicate"
    case .deleteSelection: "Delete Selected"
    case .toggleDeactivateClip: "Deactivate / Activate Clip"
    case .groupClips: "Group Clips"
    case .ungroupClips: "Ungroup Clips"
    case .markIn: "Mark In"
    case .markOut: "Mark Out"
    case .clearInOut: "Clear In and Out"
    case .rippleDeleteRange: "Ripple Delete Range"
    case .toggleMute: "Mute/Unmute"
    case .toggleSnapping: "Toggle Snapping"
    case .toggleSkim: "Toggle Preview Axis"
    case .toggleScopes: "Video Scopes"
    case .goToStart: "Go to Start"
    case .goToEnd: "Go to End"
    case .previousFrame: "Previous Frame"
    case .nextFrame: "Next Frame"
    case .backSecond: "Back 1 Second"
    case .forwardSecond: "Forward 1 Second"
    case .previousCut: "Previous Cut"
    case .nextCut: "Next Cut"
    case .zoomIn: "Zoom In"
    case .zoomOut: "Zoom Out"
    case .zoomToFit: "Zoom to Fit"
    case .toggleMarker: "Add/Remove Marker"
    case .previousMarker: "Previous Marker"
    case .nextMarker: "Next Marker"
    case .nudgeLeft: "Nudge Layer Left"
    case .nudgeRight: "Nudge Layer Right"
    case .nudgeUp: "Nudge Layer Up"
    case .nudgeDown: "Nudge Layer Down"
    case .nudgeLeftFast: "Nudge Layer Left 10px"
    case .nudgeRightFast: "Nudge Layer Right 10px"
    case .nudgeUpFast: "Nudge Layer Up 10px"
    case .nudgeDownFast: "Nudge Layer Down 10px"
    case .openKeyframeGraphs: "Keyframe Curves"
    case .toggleAIChat: "AI Edit"
    case .askEditPilot: "Ask AI Edit"
    case .newEditPilotChat: "New AI Edit Chat"
    case .importMedia: "Import Media…"
    case .openExportDialog: "Export…"
    case .showShortcuts: "Keyboard Shortcuts"
    case .fullScreen: "Full Screen Preview"
    case .undo: "Undo"
    case .redo: "Redo"
    case .cut: "Cut"
    case .copy: "Copy"
    case .paste: "Paste"
    case .selectAll: "Select All"
    case .copyAttributes: "Copy Attributes"
    case .pasteAttributes: "Paste Attributes…"
    case .createCompoundClip: "Create Compound Clip"
    case .ungroupCompoundClip: "Ungroup Compound Clip"
    }
  }

  /// M drops a marker and ⇧M mutes (matching MacShortcutsSheet).
  var shortcut: KeyboardShortcut {
    switch self {
    case .playPause: KeyboardShortcut(.space, modifiers: [])
    case .playInToOut: KeyboardShortcut("/", modifiers: [])
    case .shuttleReverse: KeyboardShortcut("j", modifiers: [])
    case .shuttleStop: KeyboardShortcut("k", modifiers: [])
    case .shuttleForward: KeyboardShortcut("l", modifiers: [])
    case .selectTool: KeyboardShortcut("a", modifiers: [])
    case .bladeTool: KeyboardShortcut("b", modifiers: [])
    case .selectLeftwardTool: KeyboardShortcut("[", modifiers: [])
    case .selectRightwardTool: KeyboardShortcut("]", modifiers: [])
    case .split: KeyboardShortcut("b", modifiers: .command)
    case .splitAll: KeyboardShortcut("b", modifiers: [.command, .shift])
    case .deleteBefore: KeyboardShortcut("q", modifiers: [])
    case .deleteAfter: KeyboardShortcut("w", modifiers: [])
    case .freezeFrame: KeyboardShortcut("f", modifiers: .shift)
    case .duplicate: KeyboardShortcut("d", modifiers: .command)
    case .deleteSelection: KeyboardShortcut(.delete, modifiers: [])
    case .toggleDeactivateClip: KeyboardShortcut("v", modifiers: [])
    case .groupClips: KeyboardShortcut("g", modifiers: .command)
    case .ungroupClips: KeyboardShortcut("g", modifiers: [.command, .shift])
    case .markIn: KeyboardShortcut("i", modifiers: [])
    case .markOut: KeyboardShortcut("o", modifiers: [])
    case .clearInOut: KeyboardShortcut("x", modifiers: .option)
    case .rippleDeleteRange: KeyboardShortcut(.delete, modifiers: .shift)
    case .toggleMute: KeyboardShortcut("m", modifiers: .shift)
    case .toggleSnapping: KeyboardShortcut("n", modifiers: [])
    case .toggleSkim: KeyboardShortcut("s", modifiers: [])
    case .toggleScopes: KeyboardShortcut("w", modifiers: .option)
    case .goToStart: KeyboardShortcut(.home, modifiers: [])
    case .goToEnd: KeyboardShortcut(.end, modifiers: [])
    case .previousFrame: KeyboardShortcut(.leftArrow, modifiers: [])
    case .nextFrame: KeyboardShortcut(.rightArrow, modifiers: [])
    case .backSecond: KeyboardShortcut(.leftArrow, modifiers: .shift)
    case .forwardSecond: KeyboardShortcut(.rightArrow, modifiers: .shift)
    case .previousCut: KeyboardShortcut(.upArrow, modifiers: [])
    case .nextCut: KeyboardShortcut(.downArrow, modifiers: [])
    case .zoomIn: KeyboardShortcut("=", modifiers: .command)
    case .zoomOut: KeyboardShortcut("-", modifiers: .command)
    case .zoomToFit: KeyboardShortcut("z", modifiers: .shift)
    case .toggleMarker: KeyboardShortcut("m", modifiers: [])
    case .previousMarker: KeyboardShortcut("[", modifiers: .option)
    case .nextMarker: KeyboardShortcut("]", modifiers: .option)
    case .nudgeLeft: KeyboardShortcut(.leftArrow, modifiers: .option)
    case .nudgeRight: KeyboardShortcut(.rightArrow, modifiers: .option)
    case .nudgeUp: KeyboardShortcut(.upArrow, modifiers: .option)
    case .nudgeDown: KeyboardShortcut(.downArrow, modifiers: .option)
    case .nudgeLeftFast: KeyboardShortcut(.leftArrow, modifiers: [.option, .shift])
    case .nudgeRightFast: KeyboardShortcut(.rightArrow, modifiers: [.option, .shift])
    case .nudgeUpFast: KeyboardShortcut(.upArrow, modifiers: [.option, .shift])
    case .nudgeDownFast: KeyboardShortcut(.downArrow, modifiers: [.option, .shift])
    case .openKeyframeGraphs: KeyboardShortcut("k", modifiers: .option)
    case .toggleAIChat: KeyboardShortcut("i", modifiers: .command)
    case .askEditPilot: KeyboardShortcut("l", modifiers: .command)
    case .newEditPilotChat: KeyboardShortcut("l", modifiers: [.command, .shift])
    case .importMedia: KeyboardShortcut("o", modifiers: .command)
    case .openExportDialog: KeyboardShortcut("e", modifiers: .command)
    case .showShortcuts: KeyboardShortcut("/", modifiers: .command)
    case .fullScreen: KeyboardShortcut("f", modifiers: [.command, .shift])
    case .undo: KeyboardShortcut("z", modifiers: .command)
    case .redo: KeyboardShortcut("z", modifiers: [.command, .shift])
    case .cut: KeyboardShortcut("x", modifiers: .command)
    case .copy: KeyboardShortcut("c", modifiers: .command)
    case .paste: KeyboardShortcut("v", modifiers: .command)
    case .selectAll: KeyboardShortcut("a", modifiers: .command)
    case .copyAttributes: KeyboardShortcut("c", modifiers: [.command, .shift])
    case .pasteAttributes: KeyboardShortcut("v", modifiers: [.command, .shift])
    case .createCompoundClip: KeyboardShortcut("g", modifiers: .option)
    case .ungroupCompoundClip: KeyboardShortcut("g", modifiers: [.option, .shift])
    }
  }

  /// Its key as the Mac's Shortcuts sheet writes it: ⇧ ⌥ ⌘ in that order, then the key (so the sheet can be checked
  /// against the commands and not drift from them).
  var keyLabel: String {
    let s = shortcut
    var out = ""
    if s.modifiers.contains(.shift) { out += "⇧" }
    if s.modifiers.contains(.option) { out += "⌥" }
    if s.modifiers.contains(.command) { out += "⌘" }
    let k = s.key
    if k == .space { out += "Space" }
    else if k == .delete { out += "⌫" }
    else if k == .leftArrow { out += "←" }
    else if k == .rightArrow { out += "→" }
    else if k == .upArrow { out += "↑" }
    else if k == .downArrow { out += "↓" }
    else if k == .home { out += "Home" }
    else if k == .end { out += "End" }
    else { out += String(k.character).uppercased() }
    return out
  }

  /// The Timeline menu's sections, in order (the rest are the Edit menu's).
  static let sections: [[TimelineCommand]] = {
    let playOps: [TimelineCommand] = [.playPause, .playInToOut, .shuttleReverse, .shuttleStop, .shuttleForward]
    let editOps: [TimelineCommand] = [
      .markIn, .markOut, .clearInOut, .rippleDeleteRange,
      .split, .splitAll, .deleteBefore, .deleteAfter, .freezeFrame, .duplicate, .deleteSelection,
      .toggleDeactivateClip, .groupClips, .ungroupClips,
      .copyAttributes, .pasteAttributes, .createCompoundClip, .ungroupCompoundClip,
    ]
    let viewToggles: [TimelineCommand] = [.toggleMute, .toggleSnapping, .toggleSkim, .toggleScopes]
    return [
      playOps,
      [.selectTool, .bladeTool, .selectLeftwardTool, .selectRightwardTool],
      editOps,
      viewToggles,
      [.goToStart, .goToEnd, .previousFrame, .nextFrame, .backSecond, .forwardSecond, .previousCut, .nextCut],
      [.zoomIn, .zoomOut, .zoomToFit],
      [.toggleMarker, .previousMarker, .nextMarker],
      [.nudgeLeft, .nudgeRight, .nudgeUp, .nudgeDown, .nudgeLeftFast, .nudgeRightFast, .nudgeUpFast, .nudgeDownFast],
      [.openKeyframeGraphs, .toggleAIChat, .askEditPilot, .newEditPilotChat, .showShortcuts, .fullScreen],
    ]
  }()
  /// In the File menu (`MacCommands`), right under Add Media… so File › Export… (⌘E) works in any open project.
  static let fileMenu: [TimelineCommand] = [.openExportDialog]
  /// In the Edit menu, in place of the system's own (EditMenuItems).
  static let editMenu: [TimelineCommand] = [.undo, .redo, .cut, .copy, .paste, .selectAll]

  /// A key that would interfere with typing in a text field (arrows, Home/End, Delete, bare/Shift-only letters, or Option / Option+Shift character chords).
  var conflictsWithTyping: Bool {
    let k = shortcut.key
    if [KeyEquivalent.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end, .delete, .deleteForward].contains(k) { return true }
    return shortcut.modifiers.isEmpty || shortcut.modifiers == .shift || shortcut.modifiers == .option || shortcut.modifiers == [.option, .shift]
  }
  /// An arrow key, which would move a text field's caret.
  var onArrowKey: Bool { [KeyEquivalent.leftArrow, .rightArrow, .upArrow, .downArrow].contains(shortcut.key) }
}

/// The open timeline editors, for the menu bar: an editor puts itself here when it appears and takes itself off when it
/// goes, so the Timeline menu is lit only while there's a timeline to act on. With editors in two Mac windows (the app
/// has a WindowGroup and allows several scenes: a window's tab bar, the Dock or a restored session can open another),
/// the menu acts on the one in the key window, the newest of those, else the newest open.
@MainActor @Observable final class TimelineMenu {
  static let shared = TimelineMenu()

  /// A timeline editor is open.
  var open: Bool { !editors.isEmpty }
  /// A text field or text view is being typed in (anywhere in the app).
  private(set) var typing = false
  /// Something's over the open editor (a sheet, an alert, the music page), as last looked (four times a second).
  private(set) var covered = false
  /// Whether the key window currently has a mounted editor (even if covered by a sheet).
  private(set) var hasKeyEditor = false
  /// Whether the key window currently has a front-most editor ready to accept commands.
  private(set) var keyEditorFront = false
  /// Whether the key window currently has a front-most desktop-layout editor (for desktop-only commands like ⌘S / ⌥⌘2).
  private(set) var keyDesktopEditorFront = false
  /// An open editor: its model, whether it's in front in its window (FrontProbe), whether its window is the key window,
  /// and what takes its commands.
  private struct Editor {
    let owner: ObjectIdentifier
    let isFront: () -> Bool, isKey: () -> Bool, isDesktop: () -> Bool
    let onQuickFinder: (() -> Bool)?
    let onSaveDraft: (() -> Bool)?
    let onToggleVerticalSplit: (() -> Bool)?
    let onToggleBrowser: (() -> Bool)?
    let onToggleInspector: (() -> Bool)?
    let onToggleSafeZones: (() -> Bool)?
    let onToggleMeters: (() -> Bool)?
    let onImportMedia: (() -> Bool)?
    let handler: (TimelineCommand) -> Bool
  }
  private var editors: [Editor] = []
  /// The editor the menu acts on: the newest in the key window; none when another of the app's windows is key (the
  /// library in a second window: its keys aren't a background editor's); the newest open when none is (the
  /// render window has the keys, or the app isn't in front).
  private var active: Editor? {
    if let keyed = editors.last(where: { $0.isKey() }) { return keyed }
    return otherWindowIsKey() ? nil : editors.last
  }
  /// Strictly the editor in the current key window (no background-window fallback) for window-local commands.
  private var keyActive: Editor? {
    editors.last(where: { $0.isKey() })
  }
  /// The `ObjectIdentifier` of the frontmost/key open editor model (falling back to the frontmost open editor when
  /// VidAgent is backgrounded), so the Local Automation Server always targets whichever timeline window the user is working in.
  var focusedEditorOwner: ObjectIdentifier? {
    if let keyed = editors.last(where: { $0.isKey() }) { return keyed.owner }
    if let front = editors.last(where: { $0.isFront() }) { return front.owner }
    return editors.last?.owner
  }
  /// One of the app's own windows (not the render window) is key: tests set their own.
  @ObservationIgnored var otherWindowIsKey: () -> Bool = {
    UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
      .contains { FrontProbe.isKey($0) && $0 !== RenderHost.window }
  }
  /// Whether the editor acted on is covered, or there's none to act on: worked out now.
  private var coveredNow: Bool { !(active?.isFront() ?? false) }
  @ObservationIgnored private var look: Timer?

  init() {
    let center = NotificationCenter.default
    for (name, on) in [(UITextField.textDidBeginEditingNotification, true), (UITextView.textDidBeginEditingNotification, true),
                       (UITextField.textDidEndEditingNotification, false), (UITextView.textDidEndEditingNotification, false)] {
      center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated {
          guard let self else { return }
          if on {
            self.typing = true
          } else {
            // Re-check actual responder state on next tick so focus switches between two text fields never drop typing=true
            DispatchQueue.main.async { self.typing = TypingKeys.typing }
          }
        }
      }
    }
  }

  /// The menu item's key now: only while an editor's open, not recording a shortcut in Settings, and nothing's over it.
  /// Checks `TypingKeys.typing` synchronously so typing-conflicting keys yield deterministically without waiting for the 250ms timer.
  func liveShortcut(_ c: TimelineCommand) -> KeyboardShortcut? {
    guard !MacKeybindsStore.shared.isRecordingShortcut, open, !covered else { return nil }
    let binding = MacKeybindsStore.shared.binding(for: c)
    let isTypingNow = typing || TypingKeys.typing
    if isTypingNow && binding.conflictsWithTyping { return nil }
    return binding.keyboardShortcut
  }

  private func syncKeyState() {
    let ka = keyActive
    let hasKey = ka != nil
    if hasKey != hasKeyEditor { hasKeyEditor = hasKey }
    let frontNow = ka?.isFront() ?? false
    if frontNow != keyEditorFront { keyEditorFront = frontNow }
    let desktopNow = frontNow && (ka?.isDesktop() ?? false)
    if desktopNow != keyDesktopEditorFront { keyDesktopEditorFront = desktopNow }
  }

  /// The editor whose model is `owner` is open: `handler` takes its commands and says whether it did (not while
  /// something's over it), `isFront` says whether it's in front in its window (FrontProbe) and `isKey` whether its window
  /// is the key one. Which editor is acted on, and whether it's covered, is looked at four times a second, so the menu's
  /// keys come off while something covers it and follow the key window.
  func attach(_ owner: AnyObject, isFront: @escaping () -> Bool = { true }, isKey: @escaping () -> Bool = { true },
              isDesktop: @escaping () -> Bool = { true },
              onQuickFinder: (() -> Bool)? = nil,
              onSaveDraft: (() -> Bool)? = nil,
              onToggleVerticalSplit: (() -> Bool)? = nil,
              onToggleBrowser: (() -> Bool)? = nil,
              onToggleInspector: (() -> Bool)? = nil,
              onToggleSafeZones: (() -> Bool)? = nil,
              onToggleMeters: (() -> Bool)? = nil,
              onImportMedia: (() -> Bool)? = nil,
              _ handler: @escaping (TimelineCommand) -> Bool) {
    let id = ObjectIdentifier(owner)
    editors.removeAll { $0.owner == id }
    editors.append(Editor(
      owner: id,
      isFront: isFront,
      isKey: isKey,
      isDesktop: isDesktop,
      onQuickFinder: onQuickFinder,
      onSaveDraft: onSaveDraft,
      onToggleVerticalSplit: onToggleVerticalSplit,
      onToggleBrowser: onToggleBrowser,
      onToggleInspector: onToggleInspector,
      onToggleSafeZones: onToggleSafeZones,
      onToggleMeters: onToggleMeters,
      onImportMedia: onImportMedia,
      handler: handler
    ))
    covered = coveredNow
    syncKeyState()
    guard look == nil else { return }
    look = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        let now = self.coveredNow
        if now != self.covered { self.covered = now }
        self.syncKeyState()
        let isTyping = TypingKeys.typing
        if isTyping != self.typing { self.typing = isTyping }
      }
    }
  }

  /// That editor has gone (the others stay open).
  func detach(_ owner: AnyObject) {
    let id = ObjectIdentifier(owner)
    guard editors.contains(where: { $0.owner == id }) else { return }
    editors.removeAll { $0.owner == id }
    covered = editors.isEmpty ? false : coveredNow
    syncKeyState()
    guard editors.isEmpty else { return }
    look?.invalidate()
    look = nil
  }

  private var isLocked: Bool { EditorHostRuntime.shared.isMenuLocked }

  /// True strictly when the key window's editor is in front and handles Quick Finder.
  var canOpenQuickFinder: Bool {
    guard !isLocked, keyEditorFront, let e = keyActive else { return false }
    return e.isFront() && e.onQuickFinder != nil
  }

  /// True strictly when the key window's desktop editor is in front and can save a draft.
  var canSaveDraft: Bool {
    guard !isLocked, keyDesktopEditorFront, let e = keyActive else { return false }
    return e.isFront() && e.isDesktop() && e.onSaveDraft != nil
  }

  /// True strictly when the key window's desktop editor is in front and supports vertical split.
  var canToggleVerticalSplit: Bool {
    guard !isLocked, keyDesktopEditorFront, let e = keyActive else { return false }
    return e.isFront() && e.isDesktop() && e.onToggleVerticalSplit != nil
  }

  /// Routes `⌘K` Quick Finder strictly to the key window's front editor (never a background window).
  @discardableResult func openQuickFinder() -> Bool {
    guard !isLocked, let e = keyActive, e.isFront(), let openQF = e.onQuickFinder else { return false }
    return openQF()
  }

  /// Routes `⌘S` Save Project Draft strictly to the key window's front desktop editor.
  @discardableResult func saveDraft() -> Bool {
    guard !isLocked, let e = keyActive, e.isFront(), e.isDesktop(), let save = e.onSaveDraft else { return false }
    return save()
  }

  /// Routes `⌥⌘2` Vertical 50/50 Split strictly to the key window's front desktop editor.
  @discardableResult func toggleVerticalSplit() -> Bool {
    guard !isLocked, let e = keyActive, e.isFront(), e.isDesktop(), let toggle = e.onToggleVerticalSplit else { return false }
    return toggle()
  }

  var canToggleDesktopView: Bool {
    guard !isLocked, keyDesktopEditorFront, let e = keyActive else { return false }
    return e.isFront() && e.isDesktop()
  }

  @discardableResult func toggleBrowser() -> Bool {
    guard !isLocked, let e = keyActive, e.isFront(), e.isDesktop(), let fn = e.onToggleBrowser else { return false }
    return fn()
  }

  @discardableResult func toggleInspector() -> Bool {
    guard !isLocked, let e = keyActive, e.isFront(), e.isDesktop(), let fn = e.onToggleInspector else { return false }
    return fn()
  }

  @discardableResult func toggleSafeZones() -> Bool {
    guard !isLocked, let e = keyActive, e.isFront(), e.isDesktop(), let fn = e.onToggleSafeZones else { return false }
    return fn()
  }

  @discardableResult func toggleMeters() -> Bool {
    guard !isLocked, let e = keyActive, e.isFront(), e.isDesktop(), let fn = e.onToggleMeters else { return false }
    return fn()
  }

  var canImportMedia: Bool {
    guard !isLocked, keyEditorFront, let e = keyActive else { return false }
    return e.isFront() && e.onImportMedia != nil
  }

  @discardableResult func importMedia() -> Bool {
    guard !isLocked, let e = keyActive, e.isFront(), let fn = e.onImportMedia else { return false }
    return fn()
  }

  /// `command` to the editor in the key window (else the newest open): whether it took it.
  /// Mouse clicks on menu items remain active while typing; keyboard shortcuts are gated by `liveShortcut(_:)`.
  @discardableResult func run(_ command: TimelineCommand) -> Bool {
    guard !isLocked, !MacKeybindsStore.shared.isRecordingShortcut else { return false }
    return active?.handler(command) ?? false
  }
}

/// The Mac's File menu desktop items (`MacCommands`): Save Project Draft (⌘S) and Export… (⌘E), enabled only when the key window's editor is frontmost.
struct FileMenuItems: View {
  let menu: TimelineMenu
  var locked: Bool = false

  var body: some View {
    let recording = MacKeybindsStore.shared.isRecordingShortcut
    let canSave = !locked && !recording && menu.canSaveDraft
    Button("Save Project Draft") {
      guard !locked, !recording else { return }
      _ = menu.saveDraft()
    }
      .keyboardShortcut(canSave ? KeyboardShortcut("s", modifiers: .command) : nil)
      .disabled(!canSave)
    ForEach(TimelineCommand.fileMenu, id: \.self) { c in
      Button(c.title) { menu.run(c) }
        .keyboardShortcut(locked ? nil : menu.liveShortcut(c))
        .disabled(locked || !menu.open || menu.covered)
    }
  }
}

/// The Mac's Timeline menu (MacCommands): organized into clean submenus so it never overflows 13" Mac screens,
/// with customizable live shortcuts synced from `MacKeybindsStore`.
struct TimelineMenuItems: View {
  let menu: TimelineMenu
  var locked: Bool = false

  private var disabled: Bool { locked || !menu.open || menu.covered }

  @ViewBuilder private func cmdButton(_ c: TimelineCommand) -> some View {
    Button(c.title) { menu.run(c) }
    .keyboardShortcut(locked ? nil : menu.liveShortcut(c))
    .disabled(disabled)
  }

  var body: some View {
    // High-frequency primary commands directly at top level
    cmdButton(.playPause)
    cmdButton(.split)
    cmdButton(.splitAll)
    cmdButton(.deleteSelection)

    Divider()

    Menu("Playback & Shuttle") {
      cmdButton(.playInToOut)
      cmdButton(.shuttleReverse)
      cmdButton(.shuttleStop)
      cmdButton(.shuttleForward)
      Divider()
      cmdButton(.goToStart)
      cmdButton(.goToEnd)
      cmdButton(.previousFrame)
      cmdButton(.nextFrame)
      cmdButton(.backSecond)
      cmdButton(.forwardSecond)
      cmdButton(.previousCut)
      cmdButton(.nextCut)
    }

    Menu("Tools") {
      cmdButton(.selectTool)
      cmdButton(.bladeTool)
      cmdButton(.selectLeftwardTool)
      cmdButton(.selectRightwardTool)
    }

    Menu("Edit & Trim") {
      cmdButton(.markIn)
      cmdButton(.markOut)
      cmdButton(.clearInOut)
      cmdButton(.rippleDeleteRange)
      Divider()
      cmdButton(.deleteBefore)
      cmdButton(.deleteAfter)
      cmdButton(.freezeFrame)
      cmdButton(.duplicate)
      cmdButton(.toggleDeactivateClip)
      Divider()
      cmdButton(.groupClips)
      cmdButton(.ungroupClips)
      cmdButton(.createCompoundClip)
      cmdButton(.ungroupCompoundClip)
      Divider()
      cmdButton(.copyAttributes)
      cmdButton(.pasteAttributes)
    }

    Menu("Markers & Nudge") {
      cmdButton(.toggleMarker)
      cmdButton(.previousMarker)
      cmdButton(.nextMarker)
      Divider()
      cmdButton(.nudgeLeft)
      cmdButton(.nudgeRight)
      cmdButton(.nudgeUp)
      cmdButton(.nudgeDown)
      Divider()
      cmdButton(.nudgeLeftFast)
      cmdButton(.nudgeRightFast)
      cmdButton(.nudgeUpFast)
      cmdButton(.nudgeDownFast)
    }

    Menu("Audio & Monitoring") {
      cmdButton(.toggleMute)
      cmdButton(.toggleSnapping)
      cmdButton(.toggleSkim)
      cmdButton(.toggleScopes)
      cmdButton(.openKeyframeGraphs)
    }

    Divider()

    Menu("Zoom & Preview") {
      cmdButton(.zoomIn)
      cmdButton(.zoomOut)
      cmdButton(.zoomToFit)
      Divider()
      cmdButton(.fullScreen)
    }

    Menu("AI & Shortcuts") {
      cmdButton(.toggleAIChat)
      cmdButton(.askEditPilot)
      cmdButton(.newEditPilotChat)
      Divider()
      cmdButton(.showShortcuts)
    }
  }
}

/// The Mac's Edit menu in place of the system's Undo, Redo, Cut, Copy, Paste, Paste and Match Style, Delete and Select
/// All, which the editor can't answer: with nothing being typed, those stayed grey and kept ⌘Z, ⇧⌘Z, ⌘X, ⌘C, ⌘V and ⌫ from
/// reaching the editor's own keys. Words being typed (or whatever else has the keyboard) get each as before; with none,
/// the open timeline does (one undo step each, its own).
/// Safe Edit-menu shortcut lookup: suspends while recording in Settings AND yields typing-conflicting custom bindings while typing.
@MainActor private func safeEditMenuShortcut(_ cmd: TimelineCommand) -> KeyboardShortcut? {
  let store = MacKeybindsStore.shared
  guard !store.isRecordingShortcut else { return nil }
  let binding = store.binding(for: cmd)
  if (TimelineMenu.shared.typing || TypingKeys.typing) && binding.conflictsWithTyping {
    return nil
  }
  return binding.keyboardShortcut
}

struct EditMenuItems: View {
  var locked: Bool = false
  var body: some View {
    Button("Undo") { EditMenu.undo(redo: false) }
      .keyboardShortcut(locked ? nil : safeEditMenuShortcut(.undo))
      .disabled(locked)
    Button("Redo") { EditMenu.undo(redo: true) }
      .keyboardShortcut(locked ? nil : safeEditMenuShortcut(.redo))
      .disabled(locked)
  }
}

struct PasteboardMenuItems: View {
  var locked: Bool = false
  var body: some View {
    let recording = MacKeybindsStore.shared.isRecordingShortcut
    Button("Cut") { EditMenu.send(#selector(UIResponderStandardEditActions.cut(_:)), or: .cut) }
      .keyboardShortcut(locked ? nil : safeEditMenuShortcut(.cut))
      .disabled(locked)
    Button("Copy") { EditMenu.send(#selector(UIResponderStandardEditActions.copy(_:)), or: .copy) }
      .keyboardShortcut(locked ? nil : safeEditMenuShortcut(.copy))
      .disabled(locked)
    Button("Paste") { EditMenu.send(#selector(UIResponderStandardEditActions.paste(_:)), or: .paste) }
      .keyboardShortcut(locked ? nil : safeEditMenuShortcut(.paste))
      .disabled(locked)
    Button("Paste and Match Style") { EditMenu.send(#selector(UIResponderStandardEditActions.pasteAndMatchStyle(_:))) }
      .keyboardShortcut((locked || recording) ? nil : KeyboardShortcut("v", modifiers: [.command, .option, .shift]))
      .disabled(locked)
    Button("Delete") { EditMenu.send(#selector(UIResponderStandardEditActions.delete(_:)), or: .deleteSelection) }
      .disabled(locked)
    // (the desktop timeline's Select All, with nothing being typed)
    Button("Select All") { EditMenu.send(#selector(UIResponderStandardEditActions.selectAll(_:)), or: TimelineCommand.selectAll) }
      .keyboardShortcut(locked ? nil : safeEditMenuShortcut(.selectAll))
      .disabled(locked)
  }
}

@MainActor enum EditMenu {
  /// `action` to what has the keyboard; with words being typed nowhere, `timeline` to the open editor first.
  static func send(_ action: Selector, or timeline: TimelineCommand? = nil) {
    if !EditorHostRuntime.shared.isMenuLocked, let timeline, !TypingKeys.typing, TimelineMenu.shared.run(timeline) { return }
    UIApplication.shared.sendAction(action, to: nil, from: nil, for: nil)
  }

  /// Undo (or redo) in what has the keyboard (a text field's own typing), else the open editor's, else the window's.
  static func undo(redo: Bool) {
    if !EditorHostRuntime.shared.isMenuLocked, !TypingKeys.typing, TimelineMenu.shared.run(redo ? .redo : .undo) { return }
    // the system's own undo: and redo:, which a text field or view answers as it does to the system's Edit menu (closing
    // the typing it's grouping first); failing that, the undo manager of what has the keyboard, or of the app's window
    if UIApplication.shared.sendAction(Selector((redo ? "redo:" : "undo:")), to: nil, from: nil, for: nil) { return }
    let manager = TypingKeys.firstResponder?.undoManager
      ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        .first { $0.isKeyWindow && $0 !== RenderHost.window }?.undoManager
    if redo { manager?.redo() } else { manager?.undo() }
  }
}

extension TimelineEditorModel {
  /// ⌘= and ⌘-: the timeline a step nearer or further (TimelineZoom), about the playhead.
  func zoom(in zoomIn: Bool) { pps = TimelineZoom.stepped(pps, in: zoomIn, range: TimelineZoom.desktopRange) }

  /// ⇧Z: the whole video on the strip wherever the playhead is.
  func zoomToFit() { pps = fitPPS }

  /// The zoom ⇧Z goes to. The desktop timeline starts at its left edge, so the content fills the width (less the room
  /// the scroll range leaves past the end).
  var fitPPS: Double {
    let length = desktopContentLength
    let trailing = Double(MacTimelineHScrollbar.trailingRoom)
    return TimelineZoom.fitLeftAnchored(length: length, width: Double(stripWidth), leading: Double(Self.desktopLeading), trailing: trailing,
                                        range: TimelineZoom.desktopRange)
  }
}

/// Whether the view it's behind is on the window's front screen: nothing presented over it (a sheet, an alert, another
/// full-screen page). Not observed: it's asked when a menu command comes in.
@MainActor final class FrontProbe {
  fileprivate weak var view: UIView?

  /// Whether the view's window is the key window (the one in front, on the Mac, that the menu bar's keys belong to).
  var key: Bool { view?.window.map(Self.isKey) ?? false }
  /// Stable identifier of the window's `UIWindowScene`, for routing menu requests strictly to one scene.
  var sceneID: String? { view?.window?.windowScene?.session.persistentIdentifier }
  /// A window is the app's key window: key, and its scene the active one (on the Mac each window is a scene, and only the
  /// one in front is active: whether `isKeyWindow` alone is per scene there isn't documented, so both are asked).
  static func isKey(_ window: UIWindow) -> Bool { window.isKeyWindow && window.windowScene?.activationState == .foregroundActive }

  /// All connected user project window scene identifiers (excluding `RenderHost`, `MacSettingsWindow`, and `MacAIEditWindow` scenes).
  static func userSceneIDs() -> [String] {
    UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .filter { scene in
        scene.windows.contains { $0 !== RenderHost.window && !MacSettingsWindow.isSettingsWindow($0) && !MacAIEditWindow.isAIEditWindow($0) }
      }
      .map(\.session.persistentIdentifier)
  }

  /// Scene identifier of the active key project window, or `nil` when no project window is key.
  static func keyUserSceneID() -> String? {
    UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .first { scene in
        scene.windows.contains { Self.isKey($0) && $0 !== RenderHost.window && !MacSettingsWindow.isSettingsWindow($0) && !MacAIEditWindow.isAIEditWindow($0) }
      }?
      .session.persistentIdentifier
  }

  /// Explicit scene routing: matches the targeted scene ID, or the sole user window only when a request opened a brand-new window (`targetSceneID == nil`).
  func matchesTargetScene(_ targetSceneID: String?) -> Bool {
    if let targetSceneID { return sceneID == targetSceneID }
    return Self.userSceneIDs().count <= 1
  }

  var front: Bool {
    guard let view, let window = view.window, var top = window.rootViewController else { return false }
    while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
    return view.isDescendant(of: top.view)
  }
}

struct FrontProbeView: UIViewRepresentable {
  let probe: FrontProbe
  var onSceneChange: ((String?) -> Void)? = nil

  final class ProbeView: UIView {
    var onSceneChange: ((String?) -> Void)?
    private var lastSceneID: String?
    override func didMoveToWindow() {
      super.didMoveToWindow()
      reportScene()
    }
    func reportScene() {
      let current = window?.windowScene?.session.persistentIdentifier
      if current != lastSceneID {
        lastSceneID = current
        onSceneChange?(current)
      }
    }
  }

  func makeUIView(context: Context) -> ProbeView {
    let v = ProbeView()
    v.isUserInteractionEnabled = false
    v.onSceneChange = onSceneChange
    probe.view = v
    return v
  }
  func updateUIView(_ v: ProbeView, context: Context) {
    v.onSceneChange = onSceneChange
    probe.view = v
    v.reportScene()
  }
}
