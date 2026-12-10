// The Mac's render window: a 2-point borderless window that floats above everything on every desktop, ignores the
// mouse and never shows in the Window menu. The HyperFrames web views (captions and graphics) are drawn in it, not in
// the main window, so macOS always treats them as on screen: renders keep their graphics while VidAgent is behind
// other windows, on another desktop or minimized. (Only hiding the whole app, ⌘H, stops them.)
//
// It's a second SwiftUI window (id "render-host") opened at launch; its AppKit window is set up through the
// Objective-C runtime, since a Mac Catalyst app can't import AppKit.
import SwiftUI
import UIKit
import ObjectiveC.runtime

@MainActor
enum RenderHost {
  static let id = "render-host"
  static let title = "VidAgent Renderer"
  /// The window the render web views go in (nil until it's open).
  static weak var window: UIWindow?
  private static let coordinator = RenderHostCoordinator()
  private static var closingSessions: Set<String> = []
  private static let reopenCoordinator = MacDockReopenCoordinator()
  private static var openMainWindowAction: (() -> Void)?
  private static var reopenInstalled = false
  private static var didBecomeActiveObserver: NSObjectProtocol?
  static var reopenDelegateWrapped = false
  private typealias ReopenIMP = @convention(c) (AnyObject, Selector, AnyObject, ObjCBool) -> ObjCBool
  private static var originalReopenIMP: ReopenIMP?

  /// Registers the SwiftUI `openWindow` opener and installs the Mac Dock reopen hook once.
  ///
  /// Why this is needed: `RenderHost` keeps a 2×2 borderless `NSWindow` visible at all times so background
  /// renders keep their graphics. Because that window has `isVisible == true`, AppKit passes
  /// `hasVisibleWindows = YES` to `applicationShouldHandleReopen:hasVisibleWindows:` even after the user
  /// closes or minimizes every real VidAgent window, so clicking the Dock icon would otherwise do nothing.
  static func registerMainWindowOpener(_ open: @escaping () -> Void) {
    openMainWindowAction = open
    installReopenHandlerIfNeeded()
  }

  /// True while at least one real (non-renderer) VidAgent window exists, visible or minimized.
  static var hasUserWindow: Bool {
    return hasVisibleUserWindow || !miniaturizedUserWindows.isEmpty
  }

  private static var sharedNSApplication: NSObject? {
    (NSClassFromString("NSApplication") as? NSObject.Type)?.value(forKey: "sharedApplication") as? NSObject
  }

  /// Real AppKit user windows (excluding the 2×2 `RenderHost` window and auxiliary/popover windows).
  private static var userNSWindows: [NSObject] {
    guard let app = sharedNSApplication,
          let windows = app.value(forKey: "windows") as? [NSObject] else { return [] }
    return windows.filter { w in
      let winTitle = w.value(forKey: "title") as? String
      if winTitle == title || winTitle == MacSettingsWindow.windowTitle || winTitle == MacAIEditWindow.windowTitle { return false }
      if (w.value(forKey: "excludedFromWindowsMenu") as? Bool) == true { return false }
      let frame = (w.value(forKey: "frame") as? NSValue)?.cgRectValue ?? .zero
      return frame.width >= 100 && frame.height >= 100
    }
  }

  static var hasVisibleUserWindow: Bool {
    userNSWindows.contains {
      ($0.value(forKey: "isVisible") as? Bool ?? false) && !($0.value(forKey: "isMiniaturized") as? Bool ?? false)
    }
  }

  private static var miniaturizedUserWindows: [NSObject] {
    userNSWindows.filter { ($0.value(forKey: "isMiniaturized") as? Bool ?? false) }
  }

  /// Installs both the `applicationShouldHandleReopen:hasVisibleWindows:` wrapper (handles Dock clicks and
  /// Finder double-clicks even when VidAgent is already frontmost) and a `didBecomeActive` fallback (handles
  /// switching back to VidAgent via ⌘Tab when all user windows were closed).
  static func installReopenHandlerIfNeeded() {
    guard !reopenInstalled else { return }
    reopenInstalled = true

    didBecomeActiveObserver = NotificationCenter.default.addObserver(
      forName: Notification.Name("NSApplicationDidBecomeActiveNotification"),
      object: nil,
      queue: .main
    ) { _ in
      MainActor.assumeIsolated {
        // Avoid spawning extra windows during XCTest runs; only reopen when the app is genuinely running.
        guard NSClassFromString("XCTestCase") == nil else { return }
        _ = performReopen(allowDeminiaturize: false)
      }
    }

    guard let app = sharedNSApplication,
          let delegate = app.value(forKey: "delegate") as? NSObject else { return }
    let sel = NSSelectorFromString("applicationShouldHandleReopen:hasVisibleWindows:")
    guard let cls: AnyClass = object_getClass(delegate),
          let method = class_getInstanceMethod(cls, sel) else { return }

    let prev = unsafeBitCast(method_getImplementation(method), to: ReopenIMP.self)
    originalReopenIMP = prev
    let block: @convention(block) (AnyObject, AnyObject, ObjCBool) -> ObjCBool = { target, sender, flag in
      MainActor.assumeIsolated {
        switch performReopen(allowDeminiaturize: true) {
        case .alreadyVisible:
          return prev(target, sel, sender, flag)
        case .debounced, .deminiaturize, .openMainWindow:
          return ObjCBool(false)
        }
      }
    }
    let imp = imp_implementationWithBlock(block)
    if !class_addMethod(cls, sel, imp, method_getTypeEncoding(method)) {
      method_setImplementation(method, imp)
    }
    reopenDelegateWrapped = true
  }

  /// Executes the reopen policy: deminiaturizes a minimized main window (when allowed) or opens a new main
  /// window when no user window is visible.
  @discardableResult
  private static func performReopen(allowDeminiaturize: Bool) -> MacDockReopenAction {
    let action = reopenCoordinator.decide(
      hasVisibleUserWindow: hasVisibleUserWindow,
      hasMiniaturizedUserWindow: !miniaturizedUserWindows.isEmpty,
      allowDeminiaturize: allowDeminiaturize
    )
    switch action {
    case .alreadyVisible, .debounced:
      return action
    case .deminiaturize:
      if let win = miniaturizedUserWindows.first {
        win.perform(NSSelectorFromString("deminiaturize:"), with: nil)
        win.perform(NSSelectorFromString("makeKeyAndOrderFront:"), with: nil)
      }
      return .deminiaturize
    case .openMainWindow:
      if let open = openMainWindowAction {
        open()
      } else {
        UIApplication.shared.requestSceneSessionActivation(nil, userActivity: nil, options: nil, errorHandler: nil)
      }
      return .openMainWindow
    }
  }

  /// Reserve the launch before SwiftUI creates the scene. Several restored main windows can all
  /// reach this point while `window` is still nil; only the first may ask for a render host.
  static func openIfNeeded(_ open: () -> Void) {
    if window == nil, let id = coordinator.sessionID { coordinator.disconnected(id) }
    guard coordinator.requestOpen() else { return }
    open()
  }

  /// Called only by RenderHostView, so this identifies renderer sessions by their content role,
  /// never by a main window's user-visible title. Old duplicate renderer sessions can be discarded.
  static func register(_ candidate: UIWindow) {
    guard let scene = candidate.windowScene else { return }
    let id = scene.session.persistentIdentifier
    if window == nil, let previous = coordinator.sessionID { coordinator.disconnected(previous) }
    if coordinator.register(id) {
      window = candidate
    } else if closingSessions.insert(id).inserted {
      UIApplication.shared.requestSceneSessionDestruction(scene.session, options: nil) { _ in
        Task { @MainActor in closingSessions.remove(id) }
      }
    }
  }

  /// The render window's AppKit window is on screen (it is unless the whole app is hidden).
  static var visible: Bool {
    guard let ns = nsWindow else { return false }
    let onScreen: UInt = 1 << 1                       // NSWindowOcclusionStateVisible
    return (ns.value(forKey: "isVisible") as? Bool ?? false) && ((ns.value(forKey: "occlusionState") as? UInt) ?? 0) & onScreen != 0
  }

  private static var nsWindow: NSObject? { nsWindows.first }

  private static var nsWindows: [NSObject] {
    guard let app = (NSClassFromString("NSApplication") as? NSObject.Type)?.value(forKey: "sharedApplication") as? NSObject,
          let windows = app.value(forKey: "windows") as? [NSObject] else { return [] }
    return windows.filter { ($0.value(forKey: "title") as? String) == title }
  }

  /// Tiny, borderless, above everything, on every desktop, click-through, out of the Window menu and Mission Control.
  static func configure() {
    // Configure every renderer while surplus restored sessions are being discarded, rather than
    // leaving all but the first with standard window chrome and a Window-menu entry.
    for ns in nsWindows { configure(ns) }
  }

  private static func configure(_ ns: NSObject) {
    ns.setValue(false, forKey: "restorable")
    ns.setValue(0, forKey: "styleMask")                                   // borderless: no title bar, can't be minimized or closed
    ns.setValue(false, forKey: "hasShadow")
    ns.setValue(true, forKey: "ignoresMouseEvents")
    ns.setValue(true, forKey: "excludedFromWindowsMenu")
    ns.setValue(25, forKey: "level")                                     // NSStatusWindowLevel: above normal windows
    // canJoinAllSpaces | stationary | ignoresCycle | fullScreenAuxiliary
    ns.setValue(UInt(1 << 0 | 1 << 4 | 1 << 6 | 1 << 8), forKey: "collectionBehavior")
  }
}

/// The render window's content: nothing to see; it just hands its UIWindow to RenderHost.
struct RenderHostView: View {
  @Environment(\.openWindow) private var openWindow
  var body: some View {
    Color.clear.frame(width: 2, height: 2).background(Finder()).ignoresSafeArea()
      .onAppear {
        RenderHost.registerMainWindowOpener { openWindow(id: EditorHostRuntime.mainWindowID) }
      }
      .task {
        RenderHost.registerMainWindowOpener { openWindow(id: EditorHostRuntime.mainWindowID) }
        // macOS can bring this window back by itself after a relaunch, without the app's own window: open that too
        do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
        let others = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.filter { $0.title != RenderHost.title }
        if others.isEmpty { openWindow(id: EditorHostRuntime.mainWindowID) }
      }
  }
  private struct Finder: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView { UIView() }
    func updateUIView(_ v: UIView, context: Context) {
      Task { @MainActor in
        for _ in 0..<40 where v.window == nil { try? await Task.sleep(for: .milliseconds(50)) }
        guard let w = v.window, let scene = w.windowScene else { return }
        scene.title = RenderHost.title
        scene.sizeRestrictions?.minimumSize = CGSize(width: 1, height: 1)
        scene.sizeRestrictions?.maximumSize = CGSize(width: 2, height: 2)
        scene.titlebar?.titleVisibility = .hidden
        // 2 × 2 points in the top-left corner of the screen
        scene.requestGeometryUpdate(.Mac(systemFrame: CGRect(x: 0, y: 0, width: 2, height: 2)))
        RenderHost.register(w)
        try? await Task.sleep(for: .milliseconds(100))   // AppKit's window picks up the title
        RenderHost.configure()
      }
    }
  }
}

/// Pure session coordination, separate from UIKit/AppKit so restoration races can be regression-tested.
@MainActor
final class RenderHostCoordinator {
  private(set) var sessionID: String?
  private var opening = false

  func requestOpen() -> Bool {
    guard sessionID == nil, !opening else { return false }
    opening = true
    return true
  }

  /// Repeated callbacks for the owner are harmless; another renderer never replaces it.
  func register(_ id: String) -> Bool {
    if let sessionID { return sessionID == id }
    sessionID = id
    opening = false
    return true
  }

  func disconnected(_ id: String) {
    guard sessionID == id else { return }
    sessionID = nil
    opening = false
  }
}

/// Pure decision policy for Mac Dock / app reopen events when `RenderHost` stays visible in the background.
enum MacDockReopenAction: Equatable {
  case alreadyVisible
  case debounced
  case deminiaturize
  case openMainWindow
}

@MainActor
final class MacDockReopenCoordinator {
  private var lastOpenedAt: Date?
  private let debounceSeconds: TimeInterval

  init(debounceSeconds: TimeInterval = 0.8) {
    self.debounceSeconds = debounceSeconds
  }

  func decide(hasVisibleUserWindow: Bool, hasMiniaturizedUserWindow: Bool, allowDeminiaturize: Bool, now: Date = Date()) -> MacDockReopenAction {
    if hasVisibleUserWindow { return .alreadyVisible }
    if hasMiniaturizedUserWindow { return allowDeminiaturize ? .deminiaturize : .alreadyVisible }
    if let last = lastOpenedAt, now.timeIntervalSince(last) < debounceSeconds { return .debounced }
    lastOpenedAt = now
    return .openMainWindow
  }
}
