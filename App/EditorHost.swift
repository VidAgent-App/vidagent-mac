// Host configuration and UI extension slots for the Mac editor.
// Standalone builds use StandaloneHost (App/StandaloneHost.swift); custom distributions can register a host
// implementation at launch before opening windows to contribute settings tabs, asset previews, remote tools, or overlays.
import Foundation
import SwiftUI
import VideoAgentCore

/// Static distribution identity and storage settings configured once at app startup.
struct EditorAppConfig: Sendable {
  /// User-facing application name used in updater prompts and status messages.
  var appDisplayName: String = "VidAgent Open"
  /// Folder name inside ~/Movies where local projects live.
  var projectsFolderName: String = "VidAgent Open"
  /// Optional override for the Application Support root directory. When nil, uses Application Support/<bundle-id>.
  var supportDirectoryOverride: URL? = nil
  /// Whether the updater offers an optional beta-channel preference.
  var supportsBetaUpdates: Bool = false
  /// Whether the background-removal picker includes an optional remote HD model.
  var supportsRemoteCutout: Bool = false
  /// Display label for the optional remote cutout model.
  var remoteCutoutLabel: String = "HD (Remote)"
  /// Subtitle for the optional remote cutout model.
  var remoteCutoutDetail: String = "Remote high-definition cutout"
  /// Optional thread-safe resolver for a host-managed motion-runtime directory (used by VAScheme off the main actor).
  var motionRuntimeDirectoryResolver: (@Sendable () -> URL?)? = nil
}

/// Asset categories that a distribution may badge, preview, or check before applying.
enum EditorAssetKind: Sendable {
  case transition
  case filter
  case effect
  case textEffect
  case captionStyle
  case videoStyle
  case sound
  case look
  case remoteFeature
}

/// An extra tab contributed to the Mac Settings window.
struct SettingsTabContribution: Identifiable {
  enum Placement: Sendable { case leading, beforeHelp }
  let id: String
  let title: String
  let systemImage: String
  let placement: Placement
  let makeView: @MainActor (ProjectLibrary) -> AnyView
}

/// An extra action row contributed to a browser sidebar section.
struct BrowserSidebarAction: Identifiable {
  let id: String
  let title: String
  let systemImage: String
  let action: @MainActor (TimelineEditorModel, MacEditorState) -> Void
}

/// An extra category tab contributed to the Transitions picker.
struct TransitionTabContribution: Identifiable {
  let id: String
  let title: String
  let items: [(kind: String, label: String, icon: String, keywords: [String])]
}

/// Extensibility contract for the Mac editor shell, services, and UI slots.
/// Default implementations provide standalone offline behavior with no extra UI.
@MainActor
protocol EditorHost: AnyObject {
  /// Whether top-level menu commands should be disabled (for example while a host gate covers the window).
  var isMenuLocked: Bool { get }

  /// Whether an asset tile should display an access indicator.
  func isAssetLocked(_ kind: EditorAssetKind, id: String, builtIn: Bool) -> Bool

  /// Checks whether an asset or feature can be applied right now; returns false if the host handled the prompt instead.
  func requestAssetAccess(_ kind: EditorAssetKind, id: String, builtIn: Bool) -> Bool

  /// Optional override for the active motion-runtime directory (nil uses the bundled MotionRuntime folder).
  func resolveMotionRuntimeDirectory() -> URL?

  /// Refreshes any host-managed motion-runtime copy in the background.
  func refreshMotionRuntime()

  /// Warms up optional on-device cutout models on Wi-Fi when appropriate.
  func warmUpCutoutModels()

  /// Prepares any on-device cutout models before local matte generation runs.
  func prepareOnDeviceCutout(
    quality: CutoutQuality,
    progress: @escaping @Sendable (String?, Double) -> Void
  ) async throws

  /// Runs a remote/HD cutout job for a clip range; returns true if the host handled the job.
  func performRemoteCutout(
    store: ProjectStore,
    file: URL,
    clip: String,
    kind: String,
    from: Double,
    to: Double,
    rotate: Int,
    out: URL,
    progress: @escaping @Sendable (String?, Double) -> Void
  ) async throws -> Bool

  /// Optional scope identifier bound to local AI bridge configs (nil in standalone mode).
  func localAIScopeID() -> String?

  /// Checks whether the project directory is accessible to local AI bridges under the current host scope.
  func isProjectAccessibleForLocalAI(at dir: URL) -> Bool

  /// Additional MCP tool definitions exposed alongside the built-in local editing tools.
  func extraLocalAIToolDefinitions() async -> [[String: Any]]

  /// Handles an invocation of a host-contributed MCP tool; returns nil if the tool name is not handled by the host.
  func callExtraLocalAITool(
    name: String,
    arguments: [String: Any],
    model: TimelineEditorModel?
  ) async -> (ok: Bool, text: String)?

  /// Extra tabs shown in the Settings window.
  func extraSettingsTabs() -> [SettingsTabContribution]

  /// Optional extra section appended to Settings › General & Performance.
  func extraSettingsGeneralSection() -> AnyView?

  /// Optional extra section appended to Settings › Storage & Trash.
  func extraSettingsStorageSection() -> AnyView?

  /// Optional overlay attached to RootView (sheets, gates, URL handlers).
  func rootOverlay(library: ProjectLibrary) -> AnyView?

  /// Optional full-window access gate overlay shown over modal editors and secondary windows while `isMenuLocked` is true.
  func accessGateOverlay() -> AnyView?

  /// Captures an opaque token representing the active host session before an asynchronous import or drag-and-drop.
  func captureSessionToken() -> String?

  /// Verifies that the host is unlocked and still on the captured session token before committing staged files.
  func isSessionValid(_ token: String?) -> Bool

  /// Optional footer section shown at the bottom of the home sidebar.
  func extraSidebarFooter(library: ProjectLibrary) -> AnyView?

  /// Optional banner/actions shown above the project grid on the Projects home screen.
  func extraProjectsHeroSection(library: ProjectLibrary, openProject: @escaping (String) -> Void) -> AnyView?

  /// Optional badge shown on a project row/card in the Projects browser.
  func projectsRowAccessory(projectName: String) -> AnyView?

  /// Optional custom workspace view for host-specific project types (nil opens the standard timeline editor).
  func customProjectView(store: ProjectStore, openProject: @escaping (String) -> Void) -> AnyView?

  /// Optional accessory shown in the desktop workspace top bar (left of export controls).
  func workspaceTopBarAccessory(model: TimelineEditorModel, desktop: MacEditorState) -> AnyView?

  /// Extra action rows appended to the Media browser sidebar.
  func extraMediaSidebarActions() -> [BrowserSidebarAction]

  /// Optional extra sections in the Audio browser pane.
  func extraAudioBrowserSections(model: TimelineEditorModel, desktop: MacEditorState) -> AnyView?

  /// Optional extra sections in the Stickers browser pane.
  func extraStickerBrowserSections(model: TimelineEditorModel, desktop: MacEditorState) -> AnyView?

  /// Optional local preview thumbnail URL for a catalog asset.
  func previewThumbnailURL(kind: EditorAssetKind, id: String) -> URL?

  /// Extra transition category tabs contributed to the Transitions picker.
  func extraTransitionTabs() -> [TransitionTabContribution]

  /// Optional extra buttons in the Inspector cutout section.
  func extraCutoutInspectorButtons(model: TimelineEditorModel, desktop: MacEditorState) -> AnyView?

  /// Optional extra chips in the Inspector audio/voice filter section.
  func extraVoiceFilterChips(model: TimelineEditorModel, desktop: MacEditorState) -> AnyView?

  /// Optional inline text-to-speech section in the Inspector text pane.
  func inlineTextToSpeechSection(model: TimelineEditorModel, desktop: MacEditorState, textID: UUID) -> AnyView?

  /// Optional sheets or overlays attached to the timeline editor.
  func editorOverlay(model: TimelineEditorModel, desktop: MacEditorState) -> AnyView?
}

extension EditorHost {
  var isMenuLocked: Bool { false }
  func isAssetLocked(_ kind: EditorAssetKind, id: String, builtIn: Bool) -> Bool { false }
  func requestAssetAccess(_ kind: EditorAssetKind, id: String, builtIn: Bool) -> Bool { true }
  func resolveMotionRuntimeDirectory() -> URL? { nil }
  func refreshMotionRuntime() {}
  func warmUpCutoutModels() { EdgeTAMModels.shared.warmUpIfOnWiFi() }
  func prepareOnDeviceCutout(
    quality: CutoutQuality,
    progress: @escaping @Sendable (String?, Double) -> Void
  ) async throws {
    EdgeMatteModels.shared.prefetch()
  }
  func performRemoteCutout(
    store: ProjectStore,
    file: URL,
    clip: String,
    kind: String,
    from: Double,
    to: Double,
    rotate: Int,
    out: URL,
    progress: @escaping @Sendable (String?, Double) -> Void
  ) async throws -> Bool { false }
  func localAIScopeID() -> String? { nil }
  func isProjectAccessibleForLocalAI(at dir: URL) -> Bool { true }
  func extraLocalAIToolDefinitions() async -> [[String: Any]] { [] }
  func callExtraLocalAITool(
    name: String,
    arguments: [String: Any],
    model: TimelineEditorModel?
  ) async -> (ok: Bool, text: String)? { nil }
  func extraSettingsTabs() -> [SettingsTabContribution] { [] }
  func extraSettingsGeneralSection() -> AnyView? { nil }
  func extraSettingsStorageSection() -> AnyView? { nil }
  func rootOverlay(library: ProjectLibrary) -> AnyView? { nil }
  func accessGateOverlay() -> AnyView? { nil }
  func captureSessionToken() -> String? { nil }
  func isSessionValid(_ token: String?) -> Bool { !isMenuLocked }
  func extraSidebarFooter(library: ProjectLibrary) -> AnyView? { nil }
  func extraProjectsHeroSection(library: ProjectLibrary, openProject: @escaping (String) -> Void) -> AnyView? { nil }
  func projectsRowAccessory(projectName: String) -> AnyView? { nil }
  func customProjectView(store: ProjectStore, openProject: @escaping (String) -> Void) -> AnyView? { nil }
  func workspaceTopBarAccessory(model: TimelineEditorModel, desktop: MacEditorState) -> AnyView? { nil }
  func extraMediaSidebarActions() -> [BrowserSidebarAction] { [] }
  func extraAudioBrowserSections(model: TimelineEditorModel, desktop: MacEditorState) -> AnyView? { nil }
  func extraStickerBrowserSections(model: TimelineEditorModel, desktop: MacEditorState) -> AnyView? { nil }
  func previewThumbnailURL(kind: EditorAssetKind, id: String) -> URL? { nil }
  func extraTransitionTabs() -> [TransitionTabContribution] { [] }
  func extraCutoutInspectorButtons(model: TimelineEditorModel, desktop: MacEditorState) -> AnyView? { nil }
  func extraVoiceFilterChips(model: TimelineEditorModel, desktop: MacEditorState) -> AnyView? { nil }
  func inlineTextToSpeechSection(model: TimelineEditorModel, desktop: MacEditorState, textID: UUID) -> AnyView? { nil }
  func editorOverlay(model: TimelineEditorModel, desktop: MacEditorState) -> AnyView? { nil }
}

/// Default empty host used unless a distribution installs a custom `EditorHost` at startup.
@MainActor
final class DefaultEditorHost: EditorHost {
  init() {}
}

/// Global access point for the active editor host and startup configuration.
enum EditorHostRuntime {
  /// WindowGroup identifier for the primary editor window.
  nonisolated static let mainWindowID = "main"

  private static let configLock = NSLock()
  nonisolated(unsafe) private static var _config = EditorAppConfig()

  /// Thread-safe startup configuration read by storage, updater, and bridge helpers.
  nonisolated static var config: EditorAppConfig {
    configLock.lock()
    defer { configLock.unlock() }
    return _config
  }

  /// Configures static distribution settings once at launch, before `AppFolders.install()` or opening windows.
  nonisolated static func configure(_ update: (inout EditorAppConfig) -> Void) {
    configLock.lock()
    update(&_config)
    configLock.unlock()
  }

  /// Active UI/service host installed by the app entry point.
  @MainActor static var shared: any EditorHost = DefaultEditorHost()
}
