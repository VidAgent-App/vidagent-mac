// Mac Desktop Fluidity & Direct Manipulation Primitives:
// - MacModifiers: live NSEvent modifierFlags probe (⌘ / ⌥ / ⇧) for ⌥+Drag duplicate & ⌘/⇧+Click multi-select
// - MacCursor: native macOS NSCursor feedback (resizeLeftRight, resizeUpDown, openHand, closedHand, crosshair)
// - MacTimelineSuperviewHoverCatcher: non-blocking superview UIHoverGestureRecognizer so Preview Axis hover-skimming
//   continuously updates the center Player over clips, overlays, audio, text, and empty lanes
// - MacClipDragGhost & MacClipDragGhostOverlay: instant mouse click-drag ghost for horizontal clip reordering AND
//   vertical Main Track <-> Overlay Track stacking (with ⌥+Drag duplicate badge)
// - DesktopHoverTrimEdges: hover-to-trim edge handles on unselected/selected clips, overlays, audio, and text with live
//   duration & delta pill + resizeLeftRight cursor
// - MacPlayerCanvasOverlay: desktop studio-cyan selection box with draggable corner scale handles, top rotation lollipop,
//   live scale/degree HUD pill, and center-snap alignment crosshairs
// - MacBrowserSourcePreviewView: instant Source Preview in the Player when single-clicking a Media Browser clip
import SwiftUI
import AVFoundation
import UIKit
import UniformTypeIdentifiers
import ObjectiveC.runtime
import VideoAgentCore

// MARK: - Live Window & Pane Resize Coordinator (AppKit inLiveResize bridge)

extension Notification.Name {
  static let macLiveResizeDidEnd = Notification.Name("VidAgent.macLiveResizeDidEnd")
}

/// Tracks AppKit `NSWindow` live resize and workspace pane-divider drags so heavy views
/// (`TimelineCaptions` WKWebView, timeline strip pagination, media grid geometry) defer
/// full re-layout until the drag settles.
@MainActor @Observable
final class MacLiveResize {
  static let shared = MacLiveResize()

  private(set) var windowResizing = false
  private var paneDragCount = 0
  private(set) var settleRevision = 0

  var isResizing: Bool { windowResizing || paneDragCount > 0 }

  @ObservationIgnored private var observers: [NSObjectProtocol] = []

  private init() {
    let nc = NotificationCenter.default
    observers.append(nc.addObserver(
      forName: Notification.Name("NSWindowWillStartLiveResizeNotification"),
      object: nil,
      queue: .main
    ) { [weak self] note in
      if let obj = note.object as? NSObject,
         (obj.value(forKey: "title") as? String) == RenderHost.title { return }
      MainActor.assumeIsolated {
        self?.windowResizing = true
      }
    })
    observers.append(nc.addObserver(
      forName: Notification.Name("NSWindowDidEndLiveResizeNotification"),
      object: nil,
      queue: .main
    ) { [weak self] note in
      if let obj = note.object as? NSObject,
         (obj.value(forKey: "title") as? String) == RenderHost.title { return }
      MainActor.assumeIsolated {
        guard let self else { return }
        self.windowResizing = false
        if !self.isResizing { self.notifySettled() }
      }
    })
    observers.append(nc.addObserver(
      forName: UIApplication.willResignActiveNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self, self.isResizing else { return }
        self.windowResizing = false
        self.paneDragCount = 0
        self.notifySettled()
      }
    })
  }

  func beginPaneDrag() {
    paneDragCount += 1
  }

  func endPaneDrag() {
    guard paneDragCount > 0 else { return }
    paneDragCount -= 1
    if !isResizing { notifySettled() }
  }

  private func notifySettled() {
    settleRevision &+= 1
    NotificationCenter.default.post(name: .macLiveResizeDidEnd, object: nil)
  }
}

// MARK: - Live macOS Modifier Keys (NSEvent.modifierFlags)

@MainActor
enum MacModifiers {

  /// Shift = bit 17, Option = bit 19, Command = bit 20 in NSEventModifierFlags (Catalyst).
  static var shiftDown: Bool {
    return (eventFlags ?? 0) & (1 << 17) != 0
  }
  static var optionDown: Bool {
    return (eventFlags ?? 0) & (1 << 19) != 0
  }
  static var commandDown: Bool {
    return (eventFlags ?? 0) & (1 << 20) != 0
  }

  private static var eventFlags: UInt? {
    guard let cls = NSClassFromString("NSEvent") else { return nil }
    let sel = NSSelectorFromString("modifierFlags")
    guard let method = class_getClassMethod(cls, sel) else { return nil }
    typealias Fn = @convention(c) (AnyClass, Selector) -> UInt
    return unsafeBitCast(method_getImplementation(method), to: Fn.self)(cls, sel)
  }
}

// MARK: - Native macOS Cursor Feedback (NSCursor Bridge)

@MainActor
enum MacCursor {
  enum Kind: Equatable {
    case arrow
    case resizeLeftRight
    case resizeUpDown
    case trimEdge
    case trimEdgeMulti
    case openHand
    case closedHand
    case crosshair
    case pointingHand

    fileprivate var selectorName: String {
      switch self {
      case .arrow: return "arrowCursor"
      case .resizeLeftRight, .trimEdge, .trimEdgeMulti: return "resizeLeftRightCursor"
      case .resizeUpDown: return "resizeUpDownCursor"
      case .openHand: return "openHandCursor"
      case .closedHand: return "closedHandCursor"
      case .crosshair: return "crosshairCursor"
      case .pointingHand: return "pointingHandCursor"
      }
    }

    /// Specificity rank when nested cursor zones overlap (e.g. Blade crosshair > active drag > trim/gain handle > clip body).
    fileprivate var priority: Int {
      switch self {
      case .crosshair: return 4
      case .closedHand: return 3
      case .trimEdge, .trimEdgeMulti, .resizeLeftRight, .resizeUpDown, .pointingHand: return 2
      case .openHand: return 1
      case .arrow: return 0
      }
    }
  }

  private static var cachedTrimCursor: NSObject? = buildTrimEdgeCursor(multiTrack: false)
  private static var cachedTrimMultiCursor: NSObject? = buildTrimEdgeCursor(multiTrack: true)

  /// Draws a crisp Retina 24×24 `<|>` bracket-trim cursor (with optional stacked 3-bar multi-track badge underneath
  /// when multiple tracks are selected for synchronized trimming).
  private static func buildTrimEdgeCursor(multiTrack: Bool) -> NSObject? {
    let size = CGSize(width: 24, height: 24)
    let fmt = UIGraphicsImageRendererFormat()
    fmt.scale = 2
    fmt.opaque = false
    let uiImg = UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in
      let cg = ctx.cgContext
      cg.setLineCap(.round)
      cg.setLineJoin(.round)

      let yShift: CGFloat = multiTrack ? -2.0 : 0
      let drawGlyph: (CGColor, CGFloat) -> Void = { color, lw in
        cg.setStrokeColor(color)
        cg.setLineWidth(lw)
        // Vertical center bar
        cg.move(to: CGPoint(x: 12, y: 4.5 + yShift))
        cg.addLine(to: CGPoint(x: 12, y: (multiTrack ? 16.5 : 19.5) + yShift))
        // Left chevron `<`
        cg.move(to: CGPoint(x: 8.5, y: 8.5 + yShift))
        cg.addLine(to: CGPoint(x: 4.5, y: 12 + yShift))
        cg.addLine(to: CGPoint(x: 8.5, y: 15.5 + yShift))
        // Right chevron `>`
        cg.move(to: CGPoint(x: 15.5, y: 8.5 + yShift))
        cg.addLine(to: CGPoint(x: 19.5, y: 12 + yShift))
        cg.addLine(to: CGPoint(x: 15.5, y: 15.5 + yShift))
        if multiTrack {
          // Stacked 3-bar multi-track indicator badge below-right of `<|>`
          for row in 0..<3 {
            let y = 16.5 + CGFloat(row) * 2.6
            cg.move(to: CGPoint(x: 14.0, y: y))
            cg.addLine(to: CGPoint(x: 21.0, y: y))
          }
        }
        cg.strokePath()
      }
      // Crisp dark outline halo so cursor pops over bright & dark thumbnails alike
      drawGlyph(UIColor.black.withAlphaComponent(0.92).cgColor, 3.6)
      drawGlyph(UIColor.white.cgColor, 1.65)
    }
    guard let png = uiImg.pngData() as NSData?,
          let nsImageCls = NSClassFromString("NSImage") as? NSObject.Type,
          let nsCursorCls = NSClassFromString("NSCursor") as? NSObject.Type else { return nil }
    let allocSel = NSSelectorFromString("alloc")
    let initDataSel = NSSelectorFromString("initWithData:")
    let setSizeSel = NSSelectorFromString("setSize:")
    let initCursorSel = NSSelectorFromString("initWithImage:hotSpot:")
    guard nsImageCls.responds(to: allocSel), nsCursorCls.responds(to: allocSel) else { return nil }
    guard let rawImg = nsImageCls.perform(allocSel)?.takeUnretainedValue() as? NSObject,
          rawImg.responds(to: initDataSel),
          let nsImg = rawImg.perform(initDataSel, with: png)?.takeUnretainedValue() as? NSObject else { return nil }
    if let m = class_getInstanceMethod(type(of: nsImg), setSizeSel) {
      typealias SetSizeFn = @convention(c) (AnyObject, Selector, CGSize) -> Void
      unsafeBitCast(method_getImplementation(m), to: SetSizeFn.self)(nsImg, setSizeSel, size)
    }
    guard let rawCursor = nsCursorCls.perform(allocSel)?.takeUnretainedValue() as? NSObject,
          let m = class_getInstanceMethod(type(of: rawCursor), initCursorSel) else { return nil }
    typealias InitCursorFn = @convention(c) (AnyObject, Selector, AnyObject, CGPoint) -> AnyObject?
    return unsafeBitCast(method_getImplementation(m), to: InitCursorFn.self)(rawCursor, initCursorSel, nsImg, CGPoint(x: 12, y: multiTrack ? 10 : 12)) as? NSObject
  }

  static func set(_ kind: Kind) {
    guard let cls = NSClassFromString("NSCursor") as? NSObject.Type else { return }
    let setSel = NSSelectorFromString("set")
    let curSel = NSSelectorFromString("currentCursor")
    let current = cls.responds(to: curSel) ? (cls.perform(curSel)?.takeUnretainedValue() as? NSObject) : nil
    let target: NSObject?
    if kind == .trimEdge {
      target = cachedTrimCursor
    } else if kind == .trimEdgeMulti {
      target = cachedTrimMultiCursor
    } else {
      let sel = NSSelectorFromString(kind.selectorName)
      target = cls.responds(to: sel) ? (cls.perform(sel)?.takeUnretainedValue() as? NSObject) : nil
    }
    guard let cursor = target, cursor.responds(to: setSel) else { return }
    // Query AppKit's live currentCursor so external I-beam/NSMenu/window-edge changes never drift out of sync.
    if current === cursor { return }
    cursor.perform(setSel)
  }
}

extension View {
  /// Applies a native macOS cursor while the pointer hovers this view (restores arrow or parent cursor on exit).
  func macCursor(_ kind: MacCursor.Kind, active: Bool = true) -> some View {
    modifier(MacCursorModifier(kind: kind, active: active))
  }
}

private struct MacCursorModifier: ViewModifier {
  let kind: MacCursor.Kind
  let active: Bool

  func body(content: Content) -> some View {
    content
      .background {
        MacContinuousCursorTracker(kind: kind, active: active)
          .allowsHitTesting(false)
      }
  }
}

/// Checks whether a `UIView` belongs to the topmost active `UIViewController` in its window,
/// matching `FrontProbe.front` so `.fullScreenCover` editors (`TimelineEditorHost`) pass while
/// any modal sheet, file importer, or alert presented *over* the editor suppresses hover & cursors.
@MainActor
enum MacHoverFrontCheck {
  static func frontmostViewController(
    from root: UIViewController?,
    presented: (UIViewController) -> UIViewController? = { $0.presentedViewController },
    isBeingDismissed: (UIViewController) -> Bool = { $0.isBeingDismissed }
  ) -> UIViewController? {
    guard var top = root else { return nil }
    while let next = presented(top), !isBeingDismissed(next) {
      top = next
    }
    return top
  }

  static func frontmostViewController(in window: UIWindow) -> UIViewController? {
    frontmostViewController(from: window.rootViewController)
  }

  static func isView(_ view: UIView, inFrontmostView topView: UIView?) -> Bool {
    guard let topView else { return false }
    return view === topView || view.isDescendant(of: topView)
  }

  static func isInFrontmostPresentation(_ view: UIView) -> Bool {
    guard let win = view.window else { return false }
    return isView(view, inFrontmostView: frontmostViewController(in: win)?.view)
  }
}

/// Coordinates all `.macCursor(...)` regions per `UIWindow` through simultaneous `UIHoverGestureRecognizer`s
/// so nested handles (trim edges, fade corners, volume lines, Blade overlay) never fight parent clip cursors or reset to arrow.
@MainActor
private final class MacCursorWindowDriver: NSObject, UIGestureRecognizerDelegate {
  private static var drivers: [ObjectIdentifier: MacCursorWindowDriver] = [:]

  static func driver(for window: UIWindow) -> MacCursorWindowDriver {
    drivers = drivers.filter { $0.value.window != nil }
    let key = ObjectIdentifier(window)
    if let existing = drivers[key], existing.window === window { return existing }
    let d = MacCursorWindowDriver(window: window)
    drivers[key] = d
    return d
  }

  private weak var window: UIWindow?
  private let probes = NSHashTable<MacContinuousCursorTracker.CursorProbeView>.weakObjects()
  private var windowHoverGR: UIHoverGestureRecognizer?
  private weak var frontHostView: UIView?
  private var frontHoverGR: UIHoverGestureRecognizer?
  private var lastPoint: CGPoint?
  private var lastEvaluatedPoint: CGPoint?
  private var lastEvaluatedTime: CFTimeInterval = 0
  private var reevaluateScheduled = false
  private var hadNonArrow = false

  private init(window: UIWindow) {
    self.window = window
    super.init()
    let gr = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
    gr.delegate = self
    window.addGestureRecognizer(gr)
    self.windowHoverGR = gr
    attachFrontHostIfNeeded()
  }

  private func attachFrontHostIfNeeded() {
    guard let win = window,
          let host = MacHoverFrontCheck.frontmostViewController(in: win)?.view,
          host !== win else { return }
    if frontHostView === host, frontHoverGR != nil { return }
    if let oldHost = frontHostView, let oldGR = frontHoverGR {
      oldHost.removeGestureRecognizer(oldGR)
    }
    let gr = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
    gr.delegate = self
    host.addGestureRecognizer(gr)
    frontHostView = host
    frontHoverGR = gr
  }

  func register(_ probe: MacContinuousCursorTracker.CursorProbeView) {
    probes.add(probe)
    attachFrontHostIfNeeded()
    scheduleReevaluate()
  }

  func unregister(_ probe: MacContinuousCursorTracker.CursorProbeView) {
    probes.remove(probe)
    scheduleReevaluate()
  }

  func scheduleReevaluate() {
    guard lastPoint != nil || hadNonArrow else { return }
    guard !reevaluateScheduled else { return }
    reevaluateScheduled = true
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.reevaluateScheduled = false
      self.reevaluate()
    }
  }

  func updateWindowPoint(_ pt: CGPoint) {
    let now = CACurrentMediaTime()
    if let prev = lastEvaluatedPoint, abs(prev.x - pt.x) < 0.25, abs(prev.y - pt.y) < 0.25, now - lastEvaluatedTime < 0.004 {
      return
    }
    lastPoint = pt
    lastEvaluatedPoint = pt
    lastEvaluatedTime = now
    attachFrontHostIfNeeded()
    reevaluate()
  }

  func reevaluate() {
    guard let win = window, let pt = lastPoint else {
      if hadNonArrow {
        hadNonArrow = false
        MacCursor.set(.arrow)
      }
      return
    }
    let topView = MacHoverFrontCheck.frontmostViewController(in: win)?.view
    var bestKind: MacCursor.Kind?
    var bestPriority = -1
    var bestArea = CGFloat.greatestFiniteMagnitude
    for probe in probes.allObjects {
      guard probe.active, !probe.isHidden, probe.alpha > 0.01,
            probe.window === win,
            probe.bounds.width > 0, probe.bounds.height > 0 else { continue }
      // Fast O(1) bounds reject before any superview / view-controller hierarchy walks.
      let local = probe.convert(pt, from: win)
      guard probe.bounds.contains(local) else { continue }
      guard MacHoverFrontCheck.isView(probe, inFrontmostView: topView) else { continue }
      var clippedOut = false
      var anc = probe.superview
      while let v = anc, v !== win {
        if v.isHidden || v.alpha <= 0.01 {
          clippedOut = true
          break
        }
        if v.clipsToBounds || v.layer.masksToBounds {
          let ptInAnc = v.convert(pt, from: win)
          if !v.bounds.contains(ptInAnc) {
            clippedOut = true
            break
          }
        }
        anc = v.superview
      }
      guard !clippedOut else { continue }
      let prio = probe.kind.priority
      let area = probe.bounds.width * probe.bounds.height
      if prio > bestPriority || (prio == bestPriority && area < bestArea) {
        bestKind = probe.kind
        bestPriority = prio
        bestArea = area
      }
    }
    if let winner = bestKind {
      hadNonArrow = winner != .arrow
      MacCursor.set(winner)
    } else if hadNonArrow {
      hadNonArrow = false
      MacCursor.set(.arrow)
    }
  }

  @objc private func handleHover(_ g: UIHoverGestureRecognizer) {
    guard let win = window else { return }
    switch g.state {
    case .began, .changed:
      updateWindowPoint(g.location(in: win))
    case .ended, .cancelled:
      lastPoint = nil
      lastEvaluatedPoint = nil
      if hadNonArrow {
        hadNonArrow = false
        MacCursor.set(.arrow)
      }
    default:
      break
    }
  }

  @objc nonisolated func gestureRecognizer(_ a: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith b: UIGestureRecognizer) -> Bool {
    true
  }
}

private struct MacContinuousCursorTracker: UIViewRepresentable {
  let kind: MacCursor.Kind
  let active: Bool

  func makeUIView(context: Context) -> CursorProbeView {
    let v = CursorProbeView()
    v.kind = kind
    v.active = active
    return v
  }

  func updateUIView(_ v: CursorProbeView, context: Context) {
    let changed = v.kind != kind || v.active != active
    v.kind = kind
    v.active = active
    if changed, let win = v.window {
      MacCursorWindowDriver.driver(for: win).scheduleReevaluate()
    }
  }

  static func dismantleUIView(_ v: CursorProbeView, coordinator: ()) {
    v.detach()
  }

  final class CursorProbeView: UIView {
    var kind: MacCursor.Kind = .arrow
    var active = true
    private weak var registeredWindow: UIWindow?

    override init(frame: CGRect) {
      super.init(frame: frame)
      backgroundColor = .clear
      isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
      super.didMoveToWindow()
      if let win = window {
        if registeredWindow !== win {
          detach()
          registeredWindow = win
          MacCursorWindowDriver.driver(for: win).register(self)
        }
      } else {
        detach()
      }
    }

    func detach() {
      if let win = registeredWindow {
        MacCursorWindowDriver.driver(for: win).unregister(self)
      }
      registeredWindow = nil
    }
  }
}

// MARK: - Top-Level Non-Blocking Timeline Hover Tracker (Preview Axis Over All Tracks)

/// Attaches a simultaneous UIHoverGestureRecognizer to the frontmost hosting view controller's root view
/// (plus UIWindow) so pointer hover coordinates arrive continuously over clips, overlays, audio, text, and empty lanes.
struct MacTimelineSuperviewHoverCatcher: UIViewRepresentable {
  var suppressed = false
  let onMove: (CGPoint) -> Void
  let onExit: () -> Void

  func makeUIView(context: Context) -> ProbeView {
    let v = ProbeView()
    v.suppressed = suppressed
    v.onMove = onMove
    v.onExit = onExit
    return v
  }

  func updateUIView(_ v: ProbeView, context: Context) {
    let becameSuppressed = !v.suppressed && suppressed
    v.suppressed = suppressed
    v.onMove = onMove
    v.onExit = onExit
    v.attachIfNeeded()
    if becameSuppressed {
      v.forceExitIfInside()
    }
  }

  static func dismantleUIView(_ v: ProbeView, coordinator: ()) {
    v.detach()
  }

  final class ProbeView: UIView, UIGestureRecognizerDelegate {
    var suppressed = false
    var onMove: ((CGPoint) -> Void)?
    var onExit: (() -> Void)?
    private weak var attachedHost: UIView?
    private weak var attachedWindow: UIWindow?
    private var hostHoverGR: UIHoverGestureRecognizer?
    private var windowHoverGR: UIHoverGestureRecognizer?
    private var isInside = false
    private var lastHandledWinPt: CGPoint?
    private var lastHandledTime: CFTimeInterval = 0

    override init(frame: CGRect) {
      super.init(frame: frame)
      backgroundColor = .clear
      isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) { fatalError() }

    override func didMoveToSuperview() {
      super.didMoveToSuperview()
      if window != nil { attachIfNeeded() }
    }

    override func didMoveToWindow() {
      super.didMoveToWindow()
      if window == nil {
        forceExitIfInside()
        detach()
      } else {
        attachIfNeeded()
      }
    }

    override func layoutSubviews() {
      super.layoutSubviews()
      if window != nil { attachIfNeeded() }
    }

    func forceExitIfInside() {
      lastHandledWinPt = nil
      if isInside {
        isInside = false
        onExit?()
      }
    }

    func attachIfNeeded() {
      guard let win = window else { detach(); return }
      let desiredHost = MacHoverFrontCheck.frontmostViewController(in: win)?.view ?? win
      if attachedWindow !== win || windowHoverGR == nil {
        if let oldWin = attachedWindow, let oldGR = windowHoverGR {
          oldWin.removeGestureRecognizer(oldGR)
        }
        let wgr = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        wgr.delegate = self
        win.addGestureRecognizer(wgr)
        attachedWindow = win
        windowHoverGR = wgr
      }
      if desiredHost !== win {
        if attachedHost !== desiredHost || hostHoverGR == nil {
          if let oldHost = attachedHost, let oldGR = hostHoverGR {
            oldHost.removeGestureRecognizer(oldGR)
          }
          let hgr = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
          hgr.delegate = self
          desiredHost.addGestureRecognizer(hgr)
          attachedHost = desiredHost
          hostHoverGR = hgr
        }
      }
    }

    func detach() {
      if let host = attachedHost, let gr = hostHoverGR {
        host.removeGestureRecognizer(gr)
      }
      if let win = attachedWindow, let gr = windowHoverGR {
        win.removeGestureRecognizer(gr)
      }
      attachedHost = nil
      attachedWindow = nil
      hostHoverGR = nil
      windowHoverGR = nil
    }

    @objc private func handleHover(_ g: UIHoverGestureRecognizer) {
      guard bounds.width > 1, bounds.height > 1,
            !suppressed,
            let win = window,
            MacHoverFrontCheck.isInFrontmostPresentation(self) else {
        forceExitIfInside()
        return
      }
      let winPt = g.location(in: win)
      let now = CACurrentMediaTime()
      switch g.state {
      case .began, .changed:
        if let prev = lastHandledWinPt,
           abs(prev.x - winPt.x) < 0.25, abs(prev.y - winPt.y) < 0.25,
           now - lastHandledTime < 0.004 {
          return
        }
        lastHandledWinPt = winPt
        lastHandledTime = now
        MacCursorWindowDriver.driver(for: win).updateWindowPoint(winPt)
        let pt = convert(winPt, from: win)
        if bounds.contains(pt) {
          isInside = true
          onMove?(pt)
        } else if isInside {
          isInside = false
          onExit?()
        }
      case .ended, .cancelled:
        forceExitIfInside()
      default:
        break
      }
    }

    @objc nonisolated func gestureRecognizer(_ a: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith b: UIGestureRecognizer) -> Bool {
      true
    }
  }
}

// MARK: - Native UIKit Finder File & Folder Drop Catcher (Mac Catalyst)

/// Window-level coordinator for external Finder file/folder drops on Mac Catalyst.
/// Mirrors `MacCursorWindowDriver`: attaches a single `UIDropInteraction` to the window and frontmost presented
/// view controller so Finder drops work everywhere over `ScrollView`s, media grids, and populated timeline lanes
/// without ever stealing internal SwiftUI drags (`session.localDragSession != nil`) or leaking behind modal sheets.
@MainActor
private final class MacFinderDropWindowRouter: NSObject, UIDropInteractionDelegate {
  private static var routers: [ObjectIdentifier: MacFinderDropWindowRouter] = [:]

  static func router(for window: UIWindow) -> MacFinderDropWindowRouter {
    routers = routers.filter { $0.value.window != nil }
    let key = ObjectIdentifier(window)
    if let existing = routers[key], existing.window === window {
      existing.refreshFrontInteraction()
      return existing
    }
    let r = MacFinderDropWindowRouter(window: window)
    routers[key] = r
    return r
  }

  private weak var window: UIWindow?
  private let probes = NSHashTable<MacFinderFileDropCatcher.ProbeView>.weakObjects()
  private var windowInteraction: UIDropInteraction?
  private weak var activeProbe: MacFinderFileDropCatcher.ProbeView?

  private static let acceptedTypes: [String] = [
    UTType.fileURL.identifier,
    UTType.folder.identifier,
    UTType.movie.identifier,
    UTType.video.identifier,
    UTType.image.identifier,
    UTType.audio.identifier,
  ]

  private static let inPlacePreference: [String] = [
    UTType.folder.identifier,
    UTType.movie.identifier,
    UTType.video.identifier,
    UTType.image.identifier,
    UTType.audio.identifier,
  ]

  private struct ResolvedDropItem: Sendable {
    let url: URL
    let scoped: Bool
    let cleanupDir: URL?
  }

  private struct SendableBox<T>: @unchecked Sendable {
    let value: T
  }

  /// Thread-safe accumulator collecting synchronous-start `NSItemProvider` loads preserving original Finder order.
  private final class DropBatchCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var results: [ResolvedDropItem?]
    private var remaining: Int
    private var onComplete: (([ResolvedDropItem?]) -> Void)?

    init(count: Int, onComplete: @escaping @Sendable ([ResolvedDropItem?]) -> Void) {
      self.results = Array(repeating: nil, count: count)
      self.remaining = count
      self.onComplete = onComplete
    }

    func finish(index: Int, item: ResolvedDropItem?) {
      var done: (([ResolvedDropItem?]) -> Void)?
      var snapshot: [ResolvedDropItem?]?
      lock.lock()
      results[index] = item
      remaining -= 1
      if remaining == 0 {
        done = onComplete
        onComplete = nil
        snapshot = results
      }
      lock.unlock()
      if let done, let snapshot {
        done(snapshot)
      }
    }
  }

  static func existingRouter(for window: UIWindow) -> MacFinderDropWindowRouter? {
    routers = routers.filter { $0.value.window != nil }
    let key = ObjectIdentifier(window)
    guard let existing = routers[key], existing.window === window else { return nil }
    return existing
  }

  private init(window: UIWindow) {
    self.window = window
    super.init()
    refreshFrontInteraction()
  }

  /// Keeps a SINGLE persistent `UIDropInteraction` attached directly to `window`, so it never fights a second
  /// interaction and never gets lost when modal sheets (Project Settings, Export, alerts) dismiss.
  func refreshFrontInteraction() {
    guard let win = window, windowInteraction == nil else { return }
    let interaction = UIDropInteraction(delegate: self)
    win.addInteraction(interaction)
    windowInteraction = interaction
  }

  func register(_ probe: MacFinderFileDropCatcher.ProbeView) {
    probes.add(probe)
    refreshFrontInteraction()
  }

  func unregister(_ probe: MacFinderFileDropCatcher.ProbeView) {
    if activeProbe === probe {
      activeProbe = nil
      probe.onTargeted?(false, nil)
    }
    probes.remove(probe)
  }

  private func hasEligibleProbe() -> Bool {
    guard let win = window else { return false }
    let topView = MacHoverFrontCheck.frontmostViewController(in: win)?.view
    return probes.allObjects.contains { probe in
      probe.window === win
        && !probe.isHidden
        && probe.alpha > 0.01
        && probe.bounds.width > 1
        && probe.bounds.height > 1
        && MacHoverFrontCheck.isView(probe, inFrontmostView: topView)
    }
  }

  private static func isPoint(_ winPt: CGPoint, visibleIn view: UIView, window: UIWindow) -> Bool {
    var current: UIView? = view
    while let v = current, v !== window {
      if v.isHidden || v.alpha <= 0.01 { return false }
      if v === view || v.clipsToBounds {
        let pt = v.convert(winPt, from: window)
        if !v.bounds.contains(pt) { return false }
      }
      current = v.superview
    }
    return true
  }

  private func hitProbe(for session: UIDropSession) -> (probe: MacFinderFileDropCatcher.ProbeView, localPoint: CGPoint)? {
    guard let win = window else { return nil }
    let winPt = session.location(in: win)
    let topView = MacHoverFrontCheck.frontmostViewController(in: win)?.view
    var best: (probe: MacFinderFileDropCatcher.ProbeView, localPoint: CGPoint, area: CGFloat)?
    for probe in probes.allObjects {
      guard probe.window === win,
            probe.bounds.width > 1,
            probe.bounds.height > 1,
            MacHoverFrontCheck.isView(probe, inFrontmostView: topView),
            Self.isPoint(winPt, visibleIn: probe, window: win) else { continue }
      let localPt = probe.convert(winPt, from: win)
      let area = probe.bounds.width * probe.bounds.height
      if best == nil || area < best!.area {
        best = (probe, localPt, area)
      }
    }
    return best.map { ($0.probe, $0.localPoint) }
  }

  private func clearActiveTarget() {
    if let prev = activeProbe {
      activeProbe = nil
      prev.onTargeted?(false, nil)
    }
  }

  func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
    // Only handle external Finder file/folder drops while an active drop zone is in frontmost presentation;
    // internal app drags (`va-clip:...`) pass through untouched to SwiftUI.
    guard session.localDragSession == nil, hasEligibleProbe() else { return false }
    return session.hasItemsConforming(toTypeIdentifiers: Self.acceptedTypes)
  }

  func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal {
    if let hit = hitProbe(for: session) {
      if activeProbe !== hit.probe {
        activeProbe?.onTargeted?(false, nil)
        activeProbe = hit.probe
      }
      hit.probe.onTargeted?(true, hit.localPoint)
      return UIDropProposal(operation: .copy)
    }
    clearActiveTarget()
    // IMPORTANT: return `.forbidden` (NEVER `.cancel`) outside drop probes so UIKit keeps delivering
    // `sessionDidUpdate` as the pointer moves from the Dock/toolbar/sidebar into Media Bin or Timeline.
    return UIDropProposal(operation: .forbidden)
  }

  func dropInteraction(_ interaction: UIDropInteraction, sessionDidExit session: UIDropSession) {
    guard interaction === windowInteraction else { return }
    clearActiveTarget()
  }

  func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnd session: UIDropSession) {
    guard interaction === windowInteraction else { return }
    clearActiveTarget()
  }

  func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
    let hit = hitProbe(for: session)
    clearActiveTarget()
    guard let hit else { return }
    let providers = session.items.map(\.itemProvider)
    guard !providers.isEmpty else { return }
    let targetProbe = hit.probe
    let dropPt = hit.localPoint

    // Kick off EVERY provider load synchronously before `performDrop` returns so UIKit retains
    // the drop session, sandbox extensions, and file promises for all items in multi-file Finder drops.
    let collector = DropBatchCollector(count: providers.count) { [weak targetProbe] rawItems in
      Task { @MainActor in
        var items: [ResolvedDropItem] = []
        var seen = Set<String>()
        for resolved in rawItems.compactMap({ $0 }) {
          if resolved.url.isFileURL && seen.insert(resolved.url.path).inserted {
            items.append(resolved)
          } else {
            if resolved.scoped { resolved.url.stopAccessingSecurityScopedResource() }
            if let dir = resolved.cleanupDir { try? FileManager.default.removeItem(at: dir) }
          }
        }
        defer {
          for item in items {
            if item.scoped { item.url.stopAccessingSecurityScopedResource() }
            if let dir = item.cleanupDir { try? FileManager.default.removeItem(at: dir) }
          }
        }
        guard let probe = targetProbe, probe.window != nil, !items.isEmpty else { return }
        await probe.onDrop?(items.map(\.url), dropPt)
      }
    }

    for (idx, provider) in providers.enumerated() {
      Self.beginResolving(provider: provider) { item in
        collector.finish(index: idx, item: item)
      }
    }
  }

  /// Picks a concrete file UTI for `loadInPlaceFileRepresentation`, excluding `public.file-url` so unknown
  /// media extensions (`.mkv`, `.webm`, `.flac`, `.ogg`, `.webp`) never load a transient URL-text stub file.
  private static func preferredInPlaceType(for provider: NSItemProvider) -> String? {
    if let known = inPlacePreference.first(where: { provider.hasItemConformingToTypeIdentifier($0) }) {
      return known
    }
    return provider.registeredTypeIdentifiers.first { id in
      id != UTType.fileURL.identifier && (UTType(id)?.conforms(to: .item) ?? false)
    }
  }

  /// Synchronously starts loading a dropped Finder item via `loadInPlaceFileRepresentation` (which grants macOS
  /// App Sandbox read permission for files and folders anywhere on disk), falling back to `public.file-url` / `URL`.
  private static func beginResolving(provider: NSItemProvider, completion: @escaping @Sendable (ResolvedDropItem?) -> Void) {
    let box = SendableBox(value: provider)
    let fallbackToFileURL: @Sendable () -> Void = {
      let provider = box.value
      if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
          let parsed: URL?
          if let u = item as? URL {
            parsed = u
          } else if let data = item as? Data, let u = URL(dataRepresentation: data, relativeTo: nil) {
            parsed = u
          } else if let str = item as? String, let u = URL(string: str) {
            parsed = u
          } else if let nsStr = item as? NSString, let u = URL(string: nsStr as String) {
            parsed = u
          } else {
            parsed = nil
          }
          if let parsed {
            let scoped = parsed.startAccessingSecurityScopedResource()
            completion(ResolvedDropItem(url: parsed, scoped: scoped, cleanupDir: nil))
          } else if box.value.canLoadObject(ofClass: URL.self) {
            _ = box.value.loadObject(ofClass: URL.self) { url, _ in
              if let url {
                let scoped = url.startAccessingSecurityScopedResource()
                completion(ResolvedDropItem(url: url, scoped: scoped, cleanupDir: nil))
              } else {
                completion(nil)
              }
            }
          } else {
            completion(nil)
          }
        }
      } else if provider.canLoadObject(ofClass: URL.self) {
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
          if let url {
            let scoped = url.startAccessingSecurityScopedResource()
            completion(ResolvedDropItem(url: url, scoped: scoped, cleanupDir: nil))
          } else {
            completion(nil)
          }
        }
      } else {
        completion(nil)
      }
    }

    if let preferredType = preferredInPlaceType(for: provider) {
      provider.loadInPlaceFileRepresentation(forTypeIdentifier: preferredType) { url, isInPlace, _ in
        guard let url else {
          fallbackToFileURL()
          return
        }
        if isInPlace {
          let scoped = url.startAccessingSecurityScopedResource()
          if FileManager.default.isReadableFile(atPath: url.path) {
            completion(ResolvedDropItem(url: url, scoped: scoped, cleanupDir: nil))
            return
          }
          if scoped { url.stopAccessingSecurityScopedResource() }
        }
        // When UIKit provides a transient copy, stage it before returning so it survives until import completes.
        let stageDir = FileManager.default.temporaryDirectory.appendingPathComponent("va-drop-\(UUID().uuidString)", isDirectory: true)
        let dst = stageDir.appendingPathComponent(url.lastPathComponent)
        do {
          try FileManager.default.createDirectory(at: stageDir, withIntermediateDirectories: true)
          try FileManager.default.copyItem(at: url, to: dst)
          completion(ResolvedDropItem(url: dst, scoped: false, cleanupDir: stageDir))
        } catch {
          try? FileManager.default.removeItem(at: stageDir)
          fallbackToFileURL()
        }
      }
    } else {
      fallbackToFileURL()
    }
  }
}

/// Non-blocking UIKit Finder file & folder drop region registered with `MacFinderDropWindowRouter`.
/// Works cleanly over `ScrollView`s, media grids, and populated timelines without intercepting clicks or internal drags.
struct MacFinderFileDropCatcher: UIViewRepresentable {
  let onTargeted: (Bool, CGPoint?) -> Void
  let onDrop: ([URL], CGPoint) async -> Void

  func makeUIView(context: Context) -> ProbeView {
    let v = ProbeView()
    v.onTargeted = onTargeted
    v.onDrop = onDrop
    return v
  }

  func updateUIView(_ v: ProbeView, context: Context) {
    v.onTargeted = onTargeted
    v.onDrop = onDrop
    v.registerIfNeeded()
  }

  static func dismantleUIView(_ v: ProbeView, coordinator: ()) {
    v.unregister()
  }

  final class ProbeView: UIView {
    var onTargeted: ((Bool, CGPoint?) -> Void)?
    var onDrop: (([URL], CGPoint) async -> Void)?
    private weak var registeredWindow: UIWindow?

    override init(frame: CGRect) {
      super.init(frame: frame)
      backgroundColor = .clear
      isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
      super.didMoveToWindow()
      if window == nil {
        unregister()
      } else {
        registerIfNeeded()
      }
    }

    func registerIfNeeded() {
      guard let win = window else { unregister(); return }
      if registeredWindow !== win {
        unregister()
        registeredWindow = win
      }
      MacFinderDropWindowRouter.router(for: win).register(self)
    }

    func unregister() {
      if let oldWin = registeredWindow {
        MacFinderDropWindowRouter.existingRouter(for: oldWin)?.unregister(self)
      }
      registeredWindow = nil
    }
  }
}

// MARK: - Desktop Per-Row Track Identity & Drop Zones

enum MacTrackRowKind: String, Hashable, Codable {
  case main, overlay, effect, filter, graphic, text, caption, sticker, audio

  var parentLane: MacLaneKind {
    switch self {
    case .main: return .main
    case .overlay: return .overlays
    case .effect, .filter, .graphic: return .effects
    case .text, .caption, .sticker: return .text
    case .audio: return .audio
    }
  }
}

struct MacTrackRowID: Hashable, Codable {
  let kind: MacTrackRowKind
  let row: Int
}

enum MacDropZone: Equatable {
  case mainTrack(pieceIndex: Int?)
  case overlayClip(index: Int)
  /// `row`: the overlay row the pointer is over (`0` = closest to the Main Track; one past the top row when above them
  /// all), nil with no overlay rows yet.
  case upperTrack(row: Int?)
  case lowerTrack
}

/// Where a transition dropped on the timeline goes: the join of two butted upper-track clips (an Out on one, an In on the
/// other), a cut on the main track, or nowhere.
enum MacTransitionDropTarget: Equatable {
  case overlayJoin(outgoing: Int, incoming: Int)
  case mainCut(Int)
  case none

  /// A drop above the main track goes to the nearest join of two clips butted on one row there (within 1.2 s; the row of
  /// the clip it landed on, when it landed on one) and never falls through to the main track: with no such join it goes
  /// nowhere. A drop on the main track or below it goes to the nearest main cut between two clips (not one beside a gap).
  static func resolve(zone: MacDropZone, dropTime: Double, cut: TimelineCut) -> MacTransitionDropTarget {
    let rows = cut.clipOverlayRows
    var upper = false
    var hitRow: Int?
    switch zone {
    case .overlayClip(let hit):
      upper = true
      if rows.indices.contains(hit) { hitRow = rows[hit] }
    case .upperTrack:
      upper = true
    case .mainTrack, .lowerTrack:
      break
    }
    if upper {
      var best: (outgoing: Int, incoming: Int, dist: Double)?
      for a in cut.clipOverlays.indices {
        if let hitRow, rows[a] != hitRow { continue }
        for b in cut.clipOverlays.indices where a != b && rows[a] == rows[b] {
          guard abs(cut.clipOverlays[a].to - cut.clipOverlays[b].from) <= 0.15 else { continue }
          let d = abs(cut.clipOverlays[a].to - dropTime)
          if d < 1.2, d < (best?.dist ?? Double.infinity) { best = (a, b, d) }
        }
      }
      guard let join = best else { return .none }
      return .overlayJoin(outgoing: join.outgoing, incoming: join.incoming)
    }
    let starts = cut.starts
    guard starts.count > 1 else { return .none }
    // (a cut beside a gap takes no transition: the nearest one between two clips)
    var nearest: Int?
    var nearestDist = Double.infinity
    for i in 1..<starts.count where !cut.pieces[i].isGap && !cut.pieces[i - 1].isGap {
      let d = abs(starts[i] - dropTime)
      if d < nearestDist { nearestDist = d; nearest = i }
    }
    guard let found = nearest else { return .none }
    return .mainCut(found)
  }

  /// The In and Out animation a transition dropped on a join of upper-track clips becomes (one ClipAnimations draws): a
  /// few by name, the rest by their whole words ("up" isn't in "super" or "popup"), a pull or zoom out or away as a
  /// zoom out, anything else a fade.
  static func overlayMotionKind(forTransition kind: String) -> String {
    switch kind {
    case "zoomIn", "rush-in", "inhale", "super-zoom", "cinematic-zoom": return "zoom-in"
    case "zoomOut", "rush-out", "pull-away", "zoom-out-swap": return "zoom-out"
    case "slide", "push": return "slide-left"
    case "spin": return "spin"
    default: break
    }
    // (its words: split at hyphens and where a capital starts one)
    var words: [String] = []
    var word = ""
    for ch in kind {
      if ch == "-" || (ch.isUppercase && !word.isEmpty) {
        if !word.isEmpty { words.append(word.lowercased()) }
        word = ch == "-" ? "" : String(ch)
      } else {
        word.append(ch)
      }
    }
    if !word.isEmpty { words.append(word.lowercased()) }
    if words.contains("left") { return "slide-left" }
    if words.contains("right") { return "slide-right" }
    if words.contains("up") || words.contains("upward") { return "slide-up" }
    if words.contains("down") { return "slide-down" }
    if words.contains("zoom") || words.contains("pull") {
      return words.contains("out") || words.contains("away") ? "zoom-out" : "zoom-in"
    }
    if words.contains(where: { $0.hasPrefix("spin") || $0.hasPrefix("whirl") }) { return "spin" }
    return "fade"
  }
}

// MARK: - Desktop Vertical Track Stack Layout (Single Source of Truth)

/// Single source of truth for Mac desktop vertical track stacking (upper layers above Main Track, Audio below):
/// - ABOVE Main Track (stacked upward away from Main Track so front-most layers sit highest): Stickers -> Captions ->
///   Text -> FX (Effects + Filters) -> Video/Photo Overlays (bottom-up rows)
/// - MIDDLE ANCHOR: Main Video Track (76pt band, 68pt clips centered with 4pt top/bottom inset for filmstrip + blue audio
///   bar)
/// - BELOW Main Track (stacked downward): Audio tracks + live voiceover recording row
///
/// Everything below the pinned 30pt Time Ruler scrolls together by `scroll` (`0...overflow`), keeping per-row Track
/// Headers, timeline lanes, hit-testing, marquee selection, blade splits, drag-and-drop overlays, and drag ghosts in
/// pixel-perfect 1:1 alignment.
struct DesktopTrackLayout: Equatable {
  static let rulerHeight: CGFloat = TimelineEditorModel.rulerHeight
  static let topPadding: CGFloat = 8
  static let upperToMainGap: CGFloat = 6
  static let minUpperSpace: CGFloat = 64    // Headroom above Main Track: fits 1 text or 1 50pt desktop overlay with zero Main Track jump
  static let mainClipHeight: CGFloat = 68   // Taller desktop Main Track clip (top filmstrip + bottom embedded blue audio bar)
  static let mainClipPadding: CGFloat = 4   // clipsTop = mainBandTop + 4
  static let mainBandHeight: CGFloat = mainClipHeight + mainClipPadding * 2 // 76pt total band height
  static let inlineKeyframeLaneHeight: CGFloat = 112
  static let mainToAudioGap: CGFloat = 8
  static let bottomPadding: CGFloat = 24
  static let compactRowStep: CGFloat = 34
  static let compactBlockHeight: CGFloat = 30
  static let maxCompactRows: Int = 6
  static let overlayBlockHeight: CGFloat = 48
  static let overlayRowStep: CGFloat = 50

  let trackHeight: MacTrackHeight
  let audioTrackHeight: MacTrackHeight
  let audioBlockHeight: CGFloat
  let audioRowStep: CGFloat
  let mainClipHeight: CGFloat
  let mainBandHeight: CGFloat
  let overlayBlockHeight: CGFloat
  let overlayRowStep: CGFloat
  let overlayRowHeights: [MacTrackHeight]
  private let overlayRowHeightsMap: [Int: MacTrackHeight]?

  let stickerRows: Int
  let captionRows: Int
  let textRows: Int
  let effectRows: Int
  /// The effects rows over the text, caption and sticker rows (at the top of the upper tracks): an effect placed in
  /// front of the texts covers them, so it's drawn above them. Numbered after the rest.
  let effectOverRows: Int
  /// The effects rows between the bands: over the text rows and under the captions' (place 1), over the captions' and
  /// under the stickers' (place 2). Numbered after `effectRows`, in that order, then `effectOverRows`.
  let effectMidRows: [Int]
  let filterRows: Int
  let graphicRows: Int
  let overlayRows: Int
  let audioRows: Int

  let scroll: CGFloat
  let overflow: CGFloat
  let contentBottom: CGFloat

  // Scrolled Y-coordinates in strip space (ruler occupies 0..<rulerHeight)
  let stickersY: CGFloat
  let stickersH: CGFloat
  let captionsY: CGFloat
  let captionsH: CGFloat
  let textY: CGFloat
  let textH: CGFloat
  let effectsY: CGFloat
  let effectsH: CGFloat
  let effectsOverY: CGFloat
  let effectsOverH: CGFloat
  /// Each place's effects rows, bottom to top (BlockLanes.effectPlaces): under the text rows, over them, over the
  /// captions', over the stickers' (the last `effectsOverY`).
  let effectPlaceY: [CGFloat]
  let effectPlaceH: [CGFloat]
  /// Each place's row count, the same order.
  var effectPlaceRows: [Int] { [effectRows] + effectMidRows + [effectOverRows] }
  /// Every effects row, all the places'.
  var effectRowsTotal: Int { effectPlaceRows.reduce(0, +) }
  let filtersY: CGFloat
  let filtersH: CGFloat
  let graphicsY: CGFloat
  let graphicsH: CGFloat
  let overlaysY: CGFloat
  let overlaysH: CGFloat

  let mainBandTop: CGFloat
  let clipsTop: CGFloat
  let clipsBottom: CGFloat

  let inlineKeyframeY: CGFloat
  let inlineKeyframeH: CGFloat

  let audioY: CGFloat
  let audioH: CGFloat

  var fxY: CGFloat { effectsY }
  var fxH: CGFloat { effectsH + filtersH + graphicsH }
  var hasUpperTracks: Bool { (effectPlaceH.reduce(0, +) - effectsH + stickersH + captionsH + textH + fxH + overlaysH) > 0 }

  init(
    stickerRows: Int,
    captionRows: Int,
    textRows: Int,
    effectRows: Int,
    effectOverRows: Int = 0,
    effectMidRows: [Int] = [0, 0],
    filterRows: Int,
    graphicRows: Int = 0,
    overlayRows: Int,
    audioRows: Int,
    expandedKeyframeHeight: CGFloat = 0,
    trackHeight: MacTrackHeight = .standard,
    overlayRowTrackHeights: [Int: MacTrackHeight]? = nil,
    audioTrackHeight: MacTrackHeight = .standard,
    viewportHeight: CGFloat,
    rawScroll: CGFloat
  ) {
    self.trackHeight = trackHeight
    self.audioTrackHeight = audioTrackHeight
    self.audioBlockHeight = audioTrackHeight.audioBlockHeight
    self.audioRowStep = audioTrackHeight.audioRowStep
    self.mainClipHeight = trackHeight.mainClipHeight
    self.mainBandHeight = trackHeight.mainBandHeight
    self.overlayBlockHeight = trackHeight.overlayClipHeight
    self.overlayRowStep = trackHeight.overlayRowStep

    self.stickerRows = max(0, min(Self.maxCompactRows, stickerRows))
    self.captionRows = max(0, min(Self.maxCompactRows, captionRows))
    self.textRows = max(0, min(Self.maxCompactRows, textRows))
    self.effectRows = max(0, min(BlockLanes.rowsShown, effectRows))
    self.effectOverRows = max(0, min(BlockLanes.rowsShown, effectOverRows))
    self.effectMidRows = (0..<2).map { effectMidRows.indices.contains($0) ? max(0, min(BlockLanes.rowsShown, effectMidRows[$0])) : 0 }
    self.filterRows = max(0, min(BlockLanes.rowsShown, filterRows))
    self.graphicRows = max(0, min(BlockLanes.rowsShown, graphicRows))
    self.overlayRows = max(0, min(TimelineStrip.clipOverlayRowsShown, overlayRows))
    self.audioRows = max(0, min(Self.maxCompactRows, audioRows))

    self.overlayRowHeightsMap = overlayRowTrackHeights
    let resolvedOverlayHeights: [MacTrackHeight] = (0..<self.overlayRows).map { r in
      if let map = overlayRowTrackHeights {
        return map[r] ?? .standard
      }
      return trackHeight
    }
    self.overlayRowHeights = resolvedOverlayHeights

    let sH = CGFloat(self.stickerRows) * Self.compactRowStep
    let cH = CGFloat(self.captionRows) * Self.compactRowStep
    let tH = CGFloat(self.textRows) * Self.compactRowStep
    let eH = CGFloat(self.effectRows) * BlockLanes.rowStep
    let eoH = CGFloat(self.effectOverRows) * BlockLanes.rowStep
    let e1H = CGFloat(self.effectMidRows[0]) * BlockLanes.rowStep, e2H = CGFloat(self.effectMidRows[1]) * BlockLanes.rowStep
    let fH = CGFloat(self.filterRows) * BlockLanes.rowStep
    let gH = CGFloat(self.graphicRows) * BlockLanes.rowStep
    let oH = resolvedOverlayHeights.reduce(CGFloat(0)) { $0 + $1.overlayRowStep }
    let aH = CGFloat(self.audioRows) * self.audioRowStep
    let kfH = max(0, expandedKeyframeHeight)

    let upperStackH = eoH + sH + e2H + cH + e1H + tH + eH + gH + fH + oH
    let upperSpace = max(Self.minUpperSpace, Self.topPadding + upperStackH + Self.upperToMainGap)

    let unscrolledMainTop = Self.rulerHeight + upperSpace
    let unscrolledMainBottom = unscrolledMainTop + self.mainBandHeight
    let unscrolledAudioY = unscrolledMainBottom + kfH + Self.mainToAudioGap
    let unscrolledBottom = unscrolledAudioY + aH + Self.bottomPadding

    let effectiveViewport = viewportHeight > 0 ? viewportHeight : 240
    let over = max(0, unscrolledBottom - effectiveViewport)
    let clampedScroll = min(max(0, rawScroll), over)

    self.scroll = clampedScroll
    self.overflow = over
    self.contentBottom = unscrolledBottom

    let mainTop = unscrolledMainTop - clampedScroll
    self.mainBandTop = mainTop
    self.clipsTop = mainTop + Self.mainClipPadding
    self.clipsBottom = mainTop + self.mainBandHeight
    self.inlineKeyframeY = self.clipsBottom
    self.inlineKeyframeH = kfH

    // Upper tracks stack upward from (mainBandTop - upperToMainGap), closest to Main Track first
    let oY = mainTop - Self.upperToMainGap - oH
    let fY = oY - fH
    let gY = fY - gH
    let eY = gY - eH
    let tY = eY - tH
    let e1Y = tY - e1H
    let cY = e1Y - cH
    let e2Y = cY - e2H
    let sY = e2Y - sH
    let eoY = sY - eoH

    self.overlaysY = oY; self.overlaysH = oH
    self.filtersY = fY; self.filtersH = fH
    self.graphicsY = gY; self.graphicsH = gH
    self.effectsY = eY; self.effectsH = eH
    self.textY = tY; self.textH = tH
    self.captionsY = cY; self.captionsH = cH
    self.stickersY = sY; self.stickersH = sH
    self.effectsOverY = eoY; self.effectsOverH = eoH
    self.effectPlaceY = [eY, e1Y, e2Y, eoY]; self.effectPlaceH = [eH, e1H, e2H, eoH]

    self.audioY = unscrolledAudioY - clampedScroll
    self.audioH = aH
  }

  @MainActor init(model: TimelineEditorModel, viewportHeight: CGFloat? = nil) {
    // (the rows from the model's lane shape, not the cut, so no view laying out the lanes works them out again on
    // every change to the edit)
    let c = model.laneShape
    let sRows = min(Self.maxCompactRows, c.stickers)
    let cRows = model.captionLines.isEmpty ? 0 : min(Self.maxCompactRows, (model.captionRows.max() ?? 0) + 1)
    let tRows = min(Self.maxCompactRows, c.texts)
    let ePlaces = c.effectPlaces
    let fRows = c.filters.map { min(BlockLanes.rowsShown, $0) }
      ?? 0
    let gRows = c.graphics.map { min(BlockLanes.rowsShown, $0) } ?? 0
    let oRows = min(TimelineStrip.clipOverlayRowsShown, c.clipOverlays)
    let baseAudioRows = min(Self.maxCompactRows, c.tracks)
    let aRows = model.recordingFrom != nil ? min(Self.maxCompactRows, baseAudioRows + 1) : baseAudioRows
    self.init(
      stickerRows: sRows,
      captionRows: cRows,
      textRows: tRows,
      effectRows: ePlaces[0],
      effectOverRows: ePlaces[3],
      effectMidRows: [ePlaces[1], ePlaces[2]],
      filterRows: fRows,
      graphicRows: gRows,
      overlayRows: oRows,
      audioRows: aRows,
      expandedKeyframeHeight: model.desktopInlineKeyframeLaneOpen ? Self.inlineKeyframeLaneHeight : 0,
      trackHeight: model.desktopTrackHeight,
      overlayRowTrackHeights: model.desktopOverlayTrackHeights,
      audioTrackHeight: model.desktopAudioTrackHeight,
      viewportHeight: viewportHeight ?? model.desktopTimelineHeight,
      rawScroll: model.laneScroll
    )
  }

  /// Block height for a specific overlay row (`0 = V2`, `1 = V3`, …), including prospective new rows above existing ones.
  func overlayBlockHeight(for row: Int) -> CGFloat {
    if overlayRowHeights.indices.contains(row) { return overlayRowHeights[row].overlayClipHeight }
    if let map = overlayRowHeightsMap { return (map[row] ?? .standard).overlayClipHeight }
    return overlayBlockHeight
  }

  /// Total row step (block height + vertical gap) for a specific overlay row (`0 = V2`, `1 = V3`, …), including prospective new rows.
  func overlayRowStep(for row: Int) -> CGFloat {
    if overlayRowHeights.indices.contains(row) { return overlayRowHeights[row].overlayRowStep }
    if let map = overlayRowHeightsMap { return (map[row] ?? .standard).overlayRowStep }
    return overlayRowStep
  }

  /// Bottom-up row Y for overlays: Row 0 sits closest to Main Track; higher rows stack above Row 0 (front-most = highest).
  func overlayRowY(_ row: Int) -> CGFloat {
    guard overlayRows > 0 else { return overlaysY }
    let clamped = min(overlayRows - 1, max(0, row))
    var y = overlaysY
    if clamped + 1 < overlayRows {
      for higher in (clamped + 1)..<overlayRows {
        y += overlayRowHeights[higher].overlayRowStep
      }
    }
    return y
  }

  /// The overlay row a clip dropped at strip-space `y` asks for, as a dragged overlay block's: the row under the
  /// pointer, or a new row over the top one when it's dropped above them all and another row can show. Nil with no
  /// overlay rows yet (the clip takes the first row).
  func overlayDropRow(atY y: CGFloat) -> Int? {
    guard overlayRows > 0 else { return nil }
    let aboveAll = y < overlaysY - overlayRowStep(for: overlayRows) * 0.35
    if aboveAll && overlayRows < TimelineStrip.clipOverlayRowsShown { return overlayRows }
    return overlayRow(atY: y)
  }

  /// Maps a strip-space Y inside the overlay band back to its bottom-up row index (`0..<overlayRows`).
  func textRow(atY y: CGFloat) -> Int { compactUpperRow(atY: y, baseY: textY, count: textRows) }
  func stickerRow(atY y: CGFloat) -> Int { compactUpperRow(atY: y, baseY: stickersY, count: stickerRows) }
  func overlayRow(atY y: CGFloat) -> Int {
    guard overlayRows > 0 else { return 0 }
    if y <= overlaysY { return overlayRows - 1 }
    var cursor = overlaysY
    for row in stride(from: overlayRows - 1, through: 0, by: -1) {
      cursor += overlayRowHeights[row].overlayRowStep
      if y < cursor { return row }
    }
    return 0
  }

  private func compactUpperRowY(_ row: Int, baseY: CGFloat, count: Int) -> CGFloat {
    guard count > 0 else { return baseY }
    let clamped = min(count - 1, max(0, row))
    return baseY + CGFloat(count - 1 - clamped) * Self.compactRowStep
  }

  private func compactUpperRow(atY y: CGFloat, baseY: CGFloat, count: Int) -> Int {
    guard count > 0 else { return 0 }
    let idxFromTop = min(count - 1, max(0, Int((y - baseY) / Self.compactRowStep)))
    return count - 1 - idxFromTop
  }

  func textRowY(_ row: Int) -> CGFloat { compactUpperRowY(row, baseY: textY, count: textRows) }

  func captionRowY(_ row: Int) -> CGFloat { compactUpperRowY(row, baseY: captionsY, count: captionRows) }
  func captionRow(atY y: CGFloat) -> Int { compactUpperRow(atY: y, baseY: captionsY, count: captionRows) }

  func stickerRowY(_ row: Int) -> CGFloat { compactUpperRowY(row, baseY: stickersY, count: stickerRows) }

  /// Audio tracks stack top-down below Main Track (Row 0 closest to Main Track, Row 1 below Row 0).
  func audioRowY(_ row: Int) -> CGFloat {
    guard audioRows > 0 else { return audioY }
    return audioY + CGFloat(min(audioRows - 1, max(0, row))) * audioRowStep
  }

  func audioRow(atY y: CGFloat) -> Int {
    guard audioRows > 0 else { return 0 }
    return min(audioRows - 1, max(0, Int((y - audioY) / max(1, audioRowStep))))
  }

  /// Top-down row Y for FX sub-lanes: the rows of each place in turn (BlockLanes.desktopEffectRows numbers them), under the
  /// text rows first (0..<effectRows), then those over the text rows, over the captions', and over everything at the top.
  func effectRowY(_ row: Int) -> CGFloat {
    let counts = effectPlaceRows
    var first = 0
    for (p, n) in counts.enumerated() {
      if row < first + n || (p == counts.count - 1 && n > 0 && row >= first) {
        return effectPlaceY[p] + CGFloat(min(n - 1, max(0, row - first))) * BlockLanes.rowStep
      }
      first += n
    }
    guard effectRows > 0 else { return effectsY }
    return effectsY + CGFloat(min(effectRows - 1, max(0, row))) * BlockLanes.rowStep
  }
  /// The FX row (as effectRowY numbers them) at strip y, in any place's rows; nil outside them.
  func effectRow(atY y: CGFloat) -> Int? {
    var first = 0
    for (p, n) in effectPlaceRows.enumerated() {
      if n > 0, y >= effectPlaceY[p], y < effectPlaceY[p] + effectPlaceH[p] {
        return first + min(n - 1, max(0, Int((y - effectPlaceY[p]) / BlockLanes.rowStep)))
      }
      first += n
    }
    return nil
  }
  /// The place (BlockLanes.effectPlaces) an effect block dragged with the pointer at strip y goes to: the one whose rows
  /// it's over, or else the nearest, a place without rows being the line between the bands it sits between.
  func effectPlace(atY y: CGFloat) -> Int {
    var best = 0, least = CGFloat.infinity
    for p in effectPlaceY.indices {
      let top = effectPlaceY[p], h = effectPlaceH[p]
      if h > 0, y >= top, y < top + h { return p }
      let d = abs(y - (top + h / 2))
      if d < least { (best, least) = (p, d) }
    }
    return best
  }

  func filterRowY(_ row: Int) -> CGFloat {
    guard filterRows > 0 else { return filtersY }
    return filtersY + CGFloat(min(filterRows - 1, max(0, row))) * BlockLanes.rowStep
  }

  func graphicRowY(_ row: Int) -> CGFloat {
    guard graphicRows > 0 else { return graphicsY }
    return graphicsY + CGFloat(min(graphicRows - 1, max(0, row))) * BlockLanes.rowStep
  }

  /// Resolves a strip-space drop location into a semantic desktop drop zone (Main Track clip, specific Overlay clip,
  /// upper track space, or lower audio space) so Effects/Filters attach directly when dropped onto a clip or create
  /// standalone FX blocks when dropped above.
  func resolveDropZone(
    at loc: CGPoint,
    hasPieces: Bool,
    pieceIndexAtTime: () -> Int?,
    overlayHit: (_ row: Int) -> Int?
  ) -> MacDropZone {
    if !hasPieces { return .mainTrack(pieceIndex: nil) }
    if loc.y >= max(Self.rulerHeight, mainBandTop) && loc.y <= clipsBottom {
      return .mainTrack(pieceIndex: pieceIndexAtTime())
    }
    if overlaysH > 0 && loc.y >= max(Self.rulerHeight, overlaysY) && loc.y < overlaysY + overlaysH {
      let r = overlayRow(atY: loc.y)
      if let idx = overlayHit(r) { return .overlayClip(index: idx) }
      return .upperTrack(row: r)
    }
    if loc.y < mainBandTop { return .upperTrack(row: overlayDropRow(atY: loc.y)) }
    return .lowerTrack
  }
}

// MARK: - Live Multi-Track Clip Drag Ghost (Main <-> Overlay Stacking & Horizontal Reorder)

struct MacClipDragGhost: Equatable {
  enum Source: Equatable {
    case mainPiece(Int)
    case clipOverlay(tag: Int)
  }

  enum Target: Equatable {
    case mainInsert(index: Int, cutX: CGFloat)
    case mainSlide(targetStart: Double, slotX: CGFloat)
    case overlayAt(time: Double, row: Int, y: CGFloat)
  }

  let source: Source
  let label: String
  let duration: Double
  let width: CGFloat
  let height: CGFloat
  let pointer: CGPoint
  let grabOffsetX: CGFloat
  let optionDuplicate: Bool
  let target: Target

  /// Resolves a live mouse drag of a Main Track clip into either a horizontal Main Track cut-slot insertion
  /// (when `mainTrackMagnet == true`), a free horizontal slide target into gaps/past end (when `mainTrackMagnet == false`),
  /// or an Overlay Track drop-slot above the Main Track (dragging UP past `mainBandTop` stacks onto upper overlay rows;
  /// dragging DOWN past `clipsBottom` also lifts cleanly onto Overlay Row 0).
  static func resolveMainClipTarget(
    pointer: CGPoint,
    grabOffsetX: CGFloat,
    duration: Double,
    starts: [Double],
    totalDuration: Double,
    layout: DesktopTrackLayout,
    pps: Double,
    stripX: (Double) -> CGFloat,
    stripTime: (CGFloat) -> Double,
    snapping: Bool,
    snapTargets: [Double],
    canLiftToOverlay: Bool,
    mainTrackMagnet: Bool = true,
    freeSlideStart: ((Double) -> Double?)? = nil
  ) -> Target {
    let draggedAbove = pointer.y < layout.mainBandTop
    let draggedBelow = pointer.y >= layout.clipsBottom
    if canLiftToOverlay && (draggedAbove || draggedBelow) {
      let rawT = max(0, stripTime(pointer.x - grabOffsetX))
      let snappedT: Double
      if snapping {
        let threshold = 8.0 / max(1.0, pps)
        if let hitStart = snapTargets.min(by: { abs($0 - rawT) < abs($1 - rawT) }), abs(hitStart - rawT) <= threshold {
          snappedT = max(0, hitStart)
        } else if let hitEnd = snapTargets.min(by: { abs($0 - (rawT + duration)) < abs($1 - (rawT + duration)) }),
                  abs(hitEnd - (rawT + duration)) <= threshold {
          snappedT = max(0, hitEnd - duration)
        } else {
          snappedT = rawT
        }
      } else {
        snappedT = rawT
      }
      let row: Int
      let slotY: CGFloat
      let emptySlotY = max(DesktopTrackLayout.rulerHeight + 4, layout.mainBandTop - DesktopTrackLayout.upperToMainGap - layout.overlayRowStep(for: 0))
      if draggedAbove {
        if layout.overlayRows > 0 {
          if pointer.y < layout.overlaysY && layout.overlayRows < TimelineStrip.clipOverlayRowsShown {
            row = layout.overlayRows
            slotY = max(DesktopTrackLayout.rulerHeight + 2, layout.overlaysY - layout.overlayRowStep(for: row))
          } else {
            row = layout.overlayRow(atY: pointer.y)
            slotY = layout.overlayRowY(row)
          }
        } else {
          row = 0
          slotY = emptySlotY
        }
      } else {
        row = 0
        slotY = layout.overlayRows > 0 ? layout.overlayRowY(0) : emptySlotY
      }
      return .overlayAt(time: snappedT, row: row, y: slotY)
    }
    if !mainTrackMagnet {
      let rawT = max(0, stripTime(pointer.x - grabOffsetX))
      let snappedT: Double
      if snapping {
        let threshold = 8.0 / max(1.0, pps)
        if let hitStart = snapTargets.min(by: { abs($0 - rawT) < abs($1 - rawT) }), abs(hitStart - rawT) <= threshold {
          snappedT = max(0, hitStart)
        } else if let hitEnd = snapTargets.min(by: { abs($0 - (rawT + duration)) < abs($1 - (rawT + duration)) }),
                  abs(hitEnd - (rawT + duration)) <= threshold {
          snappedT = max(0, hitEnd - duration)
        } else {
          snappedT = rawT
        }
      } else {
        snappedT = rawT
      }
      let resolvedT = freeSlideStart?(snappedT) ?? snappedT
      return .mainSlide(targetStart: resolvedT, slotX: stripX(resolvedT))
    }
    return resolveMainInsertTarget(
      pointerX: pointer.x,
      starts: starts,
      totalDuration: totalDuration,
      stripX: stripX,
      stripTime: stripTime
    )
  }

  /// Resolves a horizontal Main Track cut-slot insertion target nearest `pointerX`.
  static func resolveMainInsertTarget(
    pointerX: CGFloat,
    starts: [Double],
    totalDuration: Double,
    stripX: (Double) -> CGFloat,
    stripTime: (CGFloat) -> Double
  ) -> Target {
    let cuts = starts + [totalDuration]
    guard !cuts.isEmpty else { return .mainInsert(index: 0, cutX: stripX(0)) }
    let t = stripTime(pointerX)
    let cutIdx = cuts.indices.min { abs(cuts[$0] - t) < abs(cuts[$1] - t) } ?? 0
    return .mainInsert(index: cutIdx, cutX: stripX(cuts[cutIdx]))
  }

  /// Maps a cut-slot index (`0...count`) to the final `TimelineCut.move` destination index
  /// for moving or duplicating piece `from`.
  static func resolveMainInsertDestination(from: Int, cutIndex: Int, count: Int, duplicate: Bool) -> Int {
    guard count > 0 else { return 0 }
    if duplicate {
      return min(count, max(0, cutIndex))
    }
    if cutIndex == from || cutIndex == from + 1 { return from }
    let raw = cutIndex > from ? cutIndex - 1 : cutIndex
    return min(count - 1, max(0, raw))
  }
}

struct MacClipDragGhostOverlay: View {
  let model: TimelineEditorModel
  let ghost: MacClipDragGhost
  let viewportWidth: CGFloat
  let viewportHeight: CGFloat

  var body: some View {
    let layout = DesktopTrackLayout(model: model, viewportHeight: viewportHeight)
    let ghostW = max(36, min(viewportWidth * 0.6, ghost.width))
    let ghostX = ghost.pointer.x - min(ghostW - 12, max(12, ghost.grabOffsetX))
    let ghostY = max(TimelineEditorModel.rulerHeight, min(viewportHeight - ghost.height, ghost.pointer.y - ghost.height / 2))

    ZStack(alignment: .topLeading) {
      // Target drop indicator (clipped strictly below the pinned Time Ruler so scrolled targets never bleed onto it)
      ZStack(alignment: .topLeading) {
        switch ghost.target {
        case .mainInsert(_, let cutX):
          let clampedX = max(2, min(viewportWidth - 4, cutX))
          ZStack(alignment: .top) {
            Rectangle()
              .fill(MacTheme.accent)
              .frame(width: 2.5, height: layout.mainClipHeight + 6)
            Circle()
              .fill(MacTheme.accent)
              .frame(width: 8, height: 8)
              .offset(y: -4)
          }
          .offset(x: clampedX - 4, y: layout.clipsTop - 3)

        case .mainSlide(_, let slotX):
          let slotW = max(24, CGFloat(ghost.duration * model.pps))
          RoundedRectangle(cornerRadius: 4)
            .fill(MacTheme.accent.opacity(0.16))
            .overlay(
              RoundedRectangle(cornerRadius: 4)
                .strokeBorder(MacTheme.accent, style: StrokeStyle(lineWidth: 1.75, dash: [5, 3]))
            )
            .frame(width: slotW, height: layout.mainClipHeight)
            .offset(x: slotX, y: layout.clipsTop)

        case .overlayAt(let dropTime, let row, let y):
          let slotX = model.stripX(at: dropTime)
          let slotW = max(28, CGFloat(ghost.duration * model.pps))
          RoundedRectangle(cornerRadius: 4)
            .fill(MacTheme.accent.opacity(0.18))
            .overlay(
              RoundedRectangle(cornerRadius: 4)
                .strokeBorder(MacTheme.accent, style: StrokeStyle(lineWidth: 1.75, dash: [5, 3]))
            )
            .frame(width: slotW, height: layout.overlayBlockHeight(for: row))
            .offset(x: slotX, y: y)
        }
      }
      .frame(width: viewportWidth, height: viewportHeight, alignment: .topLeading)
      .mask(alignment: .topLeading) {
        Rectangle()
          .frame(width: viewportWidth, height: max(0, viewportHeight - DesktopTrackLayout.rulerHeight))
          .offset(y: DesktopTrackLayout.rulerHeight)
      }

      // Floating translucent ghost clip under cursor
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 4) {
          if ghost.optionDuplicate {
            Image(systemName: "plus.circle.fill")
              .font(.system(size: 9.5, weight: .bold))
              .foregroundStyle(MacTheme.accent)
          }
          Text(ghost.label)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
          Spacer(minLength: 2)
          Text(TimelineEditor.clock(ghost.duration))
            .font(.system(size: 8.5, weight: .medium).monospacedDigit())
            .foregroundStyle(.white.opacity(0.85))
        }
        .padding(.horizontal, 6).padding(.top, 4)

        Spacer(minLength: 0)

        Text(actionBadge)
          .font(.system(size: 8.5, weight: .bold))
          .foregroundStyle(MacTheme.accentForeground)
          .padding(.horizontal, 6).padding(.vertical, 2)
          .background(MacTheme.accent.opacity(0.95), in: Capsule())
          .padding(.leading, 5).padding(.bottom, 4)
      }
      .frame(width: ghostW, height: ghost.height, alignment: .topLeading)
      .background(MacTheme.clipHeaderTeal.opacity(0.78), in: RoundedRectangle(cornerRadius: 5))
      .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(MacTheme.accent, lineWidth: 1.75))
      .shadow(color: .black.opacity(0.55), radius: 10, y: 4)
      .offset(x: ghostX, y: ghostY)
    }
    .allowsHitTesting(false)
  }

  private var actionBadge: String {
    let prefix = ghost.optionDuplicate ? "Duplicate · " : ""
    switch ghost.target {
    case .mainInsert:
      switch ghost.source {
      case .mainPiece: return prefix + "Move on Main Track"
      case .clipOverlay: return prefix + "Insert on Main Track"
      }
    case .mainSlide(let t, _):
      return prefix + "Slide · \(TimelineEditor.clock(t))"
    case .overlayAt(let t, let row, _):
      return prefix + "Overlay Row \(row + 1) · \(TimelineEditor.clock(t))"
    }
  }
}

// MARK: - Direct Hover-to-Trim Edges (Unselected & Selected Clips, Overlays, Audio & Text)

/// Mounts left/right 8pt hover-to-trim zones on desktop timeline blocks:
/// hovering highlights a sleek #56BECA trim bar + switches cursor to `resizeLeftRight`,
/// dragging trims immediately without pre-selecting, with a live duration & delta tooltip pill.
struct DesktopHoverTrimEdges: View {
  let width: CGFloat
  let height: CGFloat
  var pillBelow: Bool = false
  var cursorKind: MacCursor.Kind = .trimEdge
  let currentLength: () -> Double
  let onBegin: () -> Void
  let onTrim: (Bool, CGPoint, CGFloat) -> Void    // (leading, stripLocation, translationWidth)
  let onEnd: (Bool) -> Void                       // (leading)

  @State private var hoverBlock = false
  @State private var hoverLeading = false
  @State private var hoverTrailing = false
  @State private var draggingLeading: Bool?
  @State private var startLength: Double = 0
  @State private var liveLength: Double = 0

  var body: some View {
    let showEdges = draggingLeading != nil || (width >= 24)
    let edgeW: CGFloat = min(9, max(5, width * 0.22))
    ZStack {
      if showEdges {
        HStack(spacing: 0) {
          edgeZone(leading: true, edgeW: edgeW, lit: hoverLeading || draggingLeading == true)
          Spacer(minLength: 0)
          edgeZone(leading: false, edgeW: edgeW, lit: hoverTrailing || draggingLeading == false)
        }
      }

      if let isLeading = draggingLeading {
        let delta = liveLength - startLength
        let deltaStr = String(format: "%+.1fs", delta)
        let durStr = String(format: "%.1fs", liveLength)
        Text("\(durStr) (\(deltaStr))")
          .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
          .foregroundStyle(MacTheme.textPrimary)
          .padding(.horizontal, 6).padding(.vertical, 2)
          .background(MacTheme.windowBg.opacity(0.95), in: Capsule())
          .overlay(Capsule().strokeBorder(MacTheme.accent, lineWidth: 1))
          .fixedSize()
          .frame(width: max(width, 60), height: height, alignment: pillBelow ? (isLeading ? .bottomLeading : .bottomTrailing) : (isLeading ? .topLeading : .topTrailing))
          .offset(y: pillBelow ? 20 : -22)
          .allowsHitTesting(false)
      }
    }
    .frame(width: width, height: height)
    .onHover { hoverBlock = $0 }
    .onDisappear {
      if let isLeading = draggingLeading {
        draggingLeading = nil
        onEnd(isLeading)
      }
    }
  }

  private func edgeZone(leading: Bool, edgeW: CGFloat, lit: Bool) -> some View {
    ZStack(alignment: leading ? .leading : .trailing) {
      Color.clear.frame(width: edgeW, height: height).contentShape(Rectangle())
      if lit {
        RoundedRectangle(cornerRadius: 1.5)
          .fill(draggingLeading == leading ? MacTheme.accent : Color.white.opacity(0.95))
          .frame(width: 3, height: max(12, height - 2))
          .padding(leading ? .leading : .trailing, 0.5)
          .shadow(color: MacTheme.accent.opacity(draggingLeading == leading ? 0.65 : 0.25), radius: 2)
          .allowsHitTesting(false)
      }
    }
    .onHover { h in
      if leading { hoverLeading = h } else { hoverTrailing = h }
    }
    .macCursor(cursorKind)
    .help(leading ? "Drag edge to trim start" : "Drag edge to trim end")
    .highPriorityGesture(
      DragGesture(minimumDistance: 1, coordinateSpace: .named("strip"))
        .onChanged { g in
          if draggingLeading == nil {
            draggingLeading = leading
            startLength = currentLength()
            liveLength = startLength
            onBegin()
          }
          onTrim(leading, g.location, g.translation.width)
          liveLength = currentLength()
        }
        .onEnded { _ in
          if let isLeading = draggingLeading {
            draggingLeading = nil
            onEnd(isLeading)
          }
        }
    )
  }
}

/// The mask's outline and handles on the Mac's player while the Video › Mask tab shows a mask (MaskHandles):
/// only with the selected clip on screen at the playhead and its track unlocked, as the clip's own handles.
struct MacMaskCanvasHandles: View {
  let model: TimelineEditorModel

  private var onScreen: Bool {
    if let j = model.selectedClipOverlay {
      return model.selectedClipOverlayShowing == j && !model.isRowLocked(.overlay, row: model.clampedRow(.overlay, index: j))
    }
    guard let i = model.selected, model.cut.pieces.indices.contains(i) else { return false }
    return model.cut.index(at: model.time) == i && !model.isRowLocked(.main, row: 0)
  }

  var body: some View {
    if onScreen { MaskHandles(model: model) }
  }
}


/// Desktop direct manipulation overlay on the center Player stage for the selected Main Clip:
/// draws a #56BECA bounding box, 4 draggable corner scale handles, a top rotation lollipop handle
/// (snaps every 45°), center-snap X/Y crosshairs, and a live Scale/Rotate HUD pill.
struct MacMainClipCanvasHandles: View {
  let model: TimelineEditorModel
  let shows: Bool
  var row: CGSize = .zero
  var rowBox: PreviewRowBox? = nil

  @State private var dragKind: DragKind?
  @State private var startTransform: EditDocument.PieceTransform = .init()
  @State private var startDist: CGFloat = 1
  @State private var startAngle: Double = 0
  @State private var hudText: String?

  private enum DragKind { case scale, rotate }

  struct BoxGeometry: Equatable {
    let size: CGSize
    let center: CGPoint
    let rotationDegrees: Double
  }

  /// Derives the interactive handle frame geometry from the full `Framing.placement` transform,
  /// including quarter turns (`PieceTransform.turns`) and odd-turn refitting, `zoom`, `rotate`, and translation.
  static func resolveBox(
    baseRect: CGRect,
    output out: CGSize,
    viewport: CGSize,
    transform xf: EditDocument.PieceTransform,
    place: CGAffineTransform
  ) -> BoxGeometry {
    let W = max(1, viewport.width), H = max(1, viewport.height)
    let outW = max(1, out.width), outH = max(1, out.height)
    let turns = ((xf.turns ?? 0) % 4 + 4) % 4
    let oddTurn = turns % 2 == 1
    let fitScale: CGFloat = oddTurn && baseRect.width > 0 && baseRect.height > 0
      ? min(outW / baseRect.height, outH / baseRect.width)
      : 1.0
    let zoom = CGFloat(xf.zoom ?? 1)
    let renderedW = (oddTurn ? baseRect.height : baseRect.width) * fitScale * zoom
    let renderedH = (oddTurn ? baseRect.width : baseRect.height) * fitScale * zoom
    let boxW = max(20, (renderedW / outW) * W)
    let boxH = max(20, (renderedH / outH) * H)
    let centerPx = CGPoint(x: baseRect.midX, y: baseRect.midY).applying(place)
    let center = CGPoint(x: (centerPx.x / outW) * W, y: (centerPx.y / outH) * H)
    return BoxGeometry(size: CGSize(width: boxW, height: boxH), center: center, rotationDegrees: xf.rotate ?? 0)
  }

  var body: some View {
    // Only show interactive resize/rotate handles when the selected clip is actually under the playhead
    // (interior stays pass-through so Overlays, Texts, Stickers, and Captions remain clickable and ClipPlaceLayer handles move)
    if shows, let i = model.selected, model.cut.pieces.indices.contains(i),
       model.cut.index(at: model.time) == i {
      let locked = model.isRowLocked(.main, row: 0)
      GeometryReader { geo in
        let W = max(1, geo.size.width), H = max(1, geo.size.height)
        let out = CGSize(width: max(1, model.frameSize.width), height: max(1, model.frameSize.height))
        let xf = model.selectedTransform
        let frame = model.maskFrame(i)
        let baseRect = frame?.box ?? CGRect(origin: .zero, size: out)
        let place = frame?.place ?? Framing.placement(xf, shown: baseRect, output: out, scale: 1)
        let box = Self.resolveBox(baseRect: baseRect, output: out, viewport: CGSize(width: W, height: H), transform: xf, place: place)
        let boxW = box.size.width, boxH = box.size.height, center = box.center, rot = box.rotationDegrees
        let originInRow = geo.frame(in: .named(PreviewRowBox.rowSpace)).origin
        // If top edge sits close to or past the Player viewport top, tuck the rotation handle neatly inside
        let roomAbove = originInRow.y + (center.y - boxH / 2)
        let flipRotateInside = roomAbove < 28

        ZStack {
          // Crisp studio-cyan outline (non-blocking interior!) + 4 draggable corner handles + rotation lollipop
          ZStack {
            Rectangle()
              .strokeBorder(MacTheme.accent, lineWidth: 1.5)
              .allowsHitTesting(false)

            if !locked {
              // 4 corner scale handles
              ForEach(0..<4, id: \.self) { idx in
                let sx = idx % 2 == 0 ? -1.0 : 1.0
                let sy = idx < 2 ? -1.0 : 1.0
                cornerHandle(center: center)
                  .position(x: sx < 0 ? 0 : boxW, y: sy < 0 ? 0 : boxH)
              }

              // Top rotation stem + lollipop handle (flips inside top edge when clip reaches top of viewport)
              VStack(spacing: 0) {
                if flipRotateInside {
                  Rectangle().fill(MacTheme.accent).frame(width: 1.25, height: 12)
                }
                let rotVisual: CGFloat = 16
                let rotHit: CGFloat = 16
                Circle()
                  .fill(.white)
                  .overlay(Circle().strokeBorder(MacTheme.accent, lineWidth: 1.5))
                  .overlay {
                    Image(systemName: "arrow.trianglehead.2.clockwise")
                      .font(.system(size: 7.5, weight: .bold))
                      .foregroundStyle(MacTheme.windowBg)
                  }
                  .frame(width: rotVisual, height: rotVisual)
                  .frame(width: rotHit, height: rotHit)
                  .contentShape(Circle())
                  .macCursor(.openHand)
                  .highPriorityGesture(
                    DragGesture(minimumDistance: 1, coordinateSpace: .named("playerCanvas"))
                      .onChanged { g in
                        let angle = atan2(Double(g.location.y - center.y), Double(g.location.x - center.x)) * 180.0 / .pi
                        if dragKind == nil {
                          dragKind = .rotate
                          startTransform = model.selectedTransform
                          startAngle = angle
                          model.beginClipPlace()
                        }
                        var deg = (startTransform.rotate ?? 0) + (angle - startAngle)
                        while deg > 180 { deg -= 360 }
                        while deg < -180 { deg += 360 }
                        // Soft snap to every 45° increment within 3°
                        let snapped = (deg / 45.0).rounded() * 45.0
                        if abs(deg - snapped) <= 3.0 { deg = snapped }
                        model.placeSelected(x: startTransform.x ?? 0, y: startTransform.y ?? 0, zoom: startTransform.zoom ?? 1, rotate: deg)
                        hudText = String(format: "%.0f°", deg)
                      }
                      .onEnded { _ in finishDrag("Rotate") }
                  )
                if !flipRotateInside {
                  Rectangle().fill(MacTheme.accent).frame(width: 1.25, height: 12)
                }
              }
              .position(x: boxW / 2, y: flipRotateInside ? 14 : -14)
            }
          }
          .frame(width: boxW, height: boxH)
          .rotationEffect(.degrees(rot))
          .position(center)

          // Live floating HUD pill (Scale %, Rotate°)
          if let hudText {
            Text(hudText)
              .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
              .foregroundStyle(MacTheme.textPrimary)
              .padding(.horizontal, 8).padding(.vertical, 3.5)
              .background(MacTheme.windowBg.opacity(0.92), in: Capsule())
              .overlay(Capsule().strokeBorder(MacTheme.accent, lineWidth: 1))
              .position(x: W / 2, y: 20)
              .allowsHitTesting(false)
          }
        }
        .frame(width: W, height: H, alignment: .topLeading)
        .mask(alignment: .topLeading) {
          let rowSize = rowBox?.size ?? row
          if rowSize.width > 0, rowSize.height > 0 {
            Rectangle().frame(width: rowSize.width, height: rowSize.height).offset(x: -originInRow.x, y: -originInRow.y)
          } else {
            Rectangle()
          }
        }
        .coordinateSpace(.named("playerCanvas"))
      }
      .onChange(of: locked) { _, isLocked in
        if isLocked && dragKind != nil {
          dragKind = nil; hudText = nil
          model.closeClipPlace()
        }
      }
      .onDisappear {
        if dragKind != nil {
          dragKind = nil; hudText = nil
          model.closeClipPlace()
        }
      }
    }
  }

  private func cornerHandle(center: CGPoint) -> some View {
    let dot: CGFloat = 10
    let hit: CGFloat = 22
    return Circle()
      .fill(.white)
      .overlay(Circle().strokeBorder(MacTheme.accent, lineWidth: 1.5))
      .frame(width: dot, height: dot)
      .frame(width: hit, height: hit)
      .contentShape(Circle())
      .macCursor(.pointingHand)
      .highPriorityGesture(
        DragGesture(minimumDistance: 1, coordinateSpace: .named("playerCanvas"))
          .onChanged { g in
            let dist = max(12, hypot(g.location.x - center.x, g.location.y - center.y))
            if dragKind == nil {
              dragKind = .scale
              startTransform = model.selectedTransform
              startDist = dist
              model.beginClipPlace()
            }
            let ratio = Double(dist / max(12, startDist))
            let nextZoom = min(5.0, max(0.1, (startTransform.zoom ?? 1) * ratio))
            model.placeSelected(x: startTransform.x ?? 0, y: startTransform.y ?? 0, zoom: nextZoom, rotate: startTransform.rotate ?? 0)
            hudText = "\(Int((nextZoom * 100).rounded()))%"
          }
          .onEnded { _ in finishDrag("Scale") }
      )
  }

  private func finishDrag(_ name: String) {
    if dragKind != nil {
      model.endClipPlace(name)
      dragKind = nil
      hudText = nil
    }
  }
}


/// Instant source preview mounted inside the center Player when single-clicking a clip in the Media Browser,
/// allowing frame inspection & playback before inserting onto the timeline.
/// Shared warm hardware-decoded AVPlayer + ExactSeeker pool for 0.01s Media Bin hover-scrubbing
/// and center Source Preview playback. A single GPU decode feeds both the hovered card thumbnail and center Player in lockstep.
@MainActor @Observable
final class MacSourcePreviewPool {
  static let shared = MacSourcePreviewPool()

  let player = AVPlayer()
  @ObservationIgnored private lazy var seeker = ExactSeeker(player)
  private(set) var activeClipID: String?
  private(set) var activeDuration: Double = 0
  private(set) var activeFileURL: URL?
  private(set) var isPlaying: Bool = false
  /// Observed bump on paused seeks, pauses, end-of-playback, and resets so paused TimelineViews redraw immediately
  /// without keeping a periodic timer running at rest.
  private(set) var seekRevision: Int = 0
  @ObservationIgnored private(set) var isRestartingFromZero: Bool = false
  @ObservationIgnored private(set) var lastRequestedTime: Double?
  /// The clip a click in the Media Bin just pinned: it plays once, as soon as the source view has it loaded.
  @ObservationIgnored private var autoplayClipID: String?

  @ObservationIgnored private var cacheOrder: [String] = []
  @ObservationIgnored private var assetCache: [String: (url: URL, asset: AVURLAsset, duration: Double?)] = [:]
  @ObservationIgnored private var durationTasks: [String: Task<Void, Never>] = [:]
  @ObservationIgnored private nonisolated(unsafe) var endObserver: Any?
  private let maxCachedClips = 10

  init() {
    player.actionAtItemEnd = .pause
    endObserver = NotificationCenter.default.addObserver(
      forName: .AVPlayerItemDidPlayToEndTime,
      object: nil,
      queue: .main
    ) { [weak self] note in
      Task { @MainActor in
        guard let self, let item = note.object as? AVPlayerItem, item === self.player.currentItem else { return }
        self.isRestartingFromZero = false
        self.isPlaying = false
        self.seekRevision &+= 1
      }
    }
  }

  deinit {
    if let endObserver {
      NotificationCenter.default.removeObserver(endObserver)
    }
  }

  /// Quantizes a hover or trim timestamp cleanly to 1/100th of a second (`0.01s`) within `0...duration`.
  nonisolated static func quantizeCentisecond(_ t: Double, duration: Double) -> Double {
    guard duration > 0, duration.isFinite else { return 0 }
    let clamped = max(0, min(duration, t.isFinite ? t : 0))
    return min(duration, (clamped * 100.0).rounded() / 100.0)
  }

  /// Immediately swaps (if needed) and queues an ExactSeeker frame-exact seek to `target` (never canceling an in-flight decode).
  @discardableResult
  func scrub(clip: ImportedClip, to target: Double, knownDuration: Double? = nil, muted: Bool = true) -> Double {
    guard clip.kind != .photo else { return 0 }
    let isNewClip = activeClipID != clip.id || activeFileURL != clip.file
    let asset = cachedAsset(for: clip, knownDuration: knownDuration)
    let dur = assetCache[clip.id]?.duration ?? knownDuration ?? activeDuration
    let quantized = dur > 0 ? Self.quantizeCentisecond(target, duration: dur) : max(0, (target * 100.0).rounded() / 100.0)
    let cm = CMTime(seconds: quantized, preferredTimescale: 600)

    if isNewClip {
      player.pause()
      isPlaying = false
      let item = AVPlayerItem(asset: asset)
      item.preferredForwardBufferDuration = 0.5
      player.replaceCurrentItem(with: item)
      player.isMuted = muted
      activeClipID = clip.id
      activeFileURL = clip.file
      lastRequestedTime = quantized
      seekRevision &+= 1
      if let d = assetCache[clip.id]?.duration ?? knownDuration, d > 0 {
        activeDuration = d
      } else {
        activeDuration = 0
        loadDurationIfNeeded(clip: clip, asset: asset)
      }
      seeker.replaceItemSeek(to: cm)
    } else {
      if player.rate != 0 || isPlaying {
        player.pause()
        isPlaying = false
        lastRequestedTime = nil
      }
      if player.isMuted != muted { player.isMuted = muted }
      if let d = knownDuration, d > 0, activeDuration <= 0 { activeDuration = d }
      if let prev = lastRequestedTime, abs(prev - quantized) < 0.0005 {
        return quantized
      }
      lastRequestedTime = quantized
      seekRevision &+= 1
      seeker.seek(to: cm)
    }
    return quantized
  }

  /// Ensures `clip` is mounted on the shared player for explicit Source Preview playback or hover preview.
  func prepareForPlayback(clip: ImportedClip, initialTime: Double? = nil, muted: Bool = false) async -> Double {
    guard clip.kind != .photo else { return 0 }
    let asset = cachedAsset(for: clip, knownDuration: nil)
    var dur = assetCache[clip.id]?.duration ?? 0
    if dur <= 0 {
      dur = (try? await asset.load(.duration).seconds).flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 0
      guard !Task.isCancelled, assetCache[clip.id]?.url == clip.file else { return dur }
      if dur > 0, var entry = assetCache[clip.id], entry.url == clip.file {
        entry.duration = dur
        assetCache[clip.id] = entry
      }
    }
    guard !Task.isCancelled, assetCache[clip.id]?.url == clip.file else { return dur }
    let startT = initialTime.map { Self.quantizeCentisecond($0, duration: dur) } ?? 0
    if activeClipID != clip.id || activeFileURL != clip.file {
      player.pause()
      let item = AVPlayerItem(asset: asset)
      item.preferredForwardBufferDuration = 1.0
      player.replaceCurrentItem(with: item)
      activeClipID = clip.id
      activeFileURL = clip.file
      activeDuration = dur
      lastRequestedTime = startT
      seekRevision &+= 1
      player.isMuted = muted
      seeker.replaceItemSeek(to: CMTime(seconds: startT, preferredTimescale: 600))
    } else {
      activeDuration = dur
      player.isMuted = muted
      if !muted, let initialTime {
        let q = Self.quantizeCentisecond(initialTime, duration: dur)
        if lastRequestedTime == nil || abs((lastRequestedTime ?? -1) - q) >= 0.0005 {
          lastRequestedTime = q
          seekRevision &+= 1
          seeker.seek(to: CMTime(seconds: q, preferredTimescale: 600))
        }
      }
    }
    return dur
  }

  func seekExact(to t: Double) {
    let clamped = activeDuration > 0 ? Self.quantizeCentisecond(t, duration: activeDuration) : max(0, t)
    lastRequestedTime = clamped
    seekRevision &+= 1
    seeker.seek(to: CMTime(seconds: clamped, preferredTimescale: 600))
  }

  func seekNow(to t: Double) {
    let clamped = activeDuration > 0 ? Self.quantizeCentisecond(t, duration: activeDuration) : max(0, t)
    lastRequestedTime = clamped
    seekRevision &+= 1
    seeker.now(CMTime(seconds: clamped, preferredTimescale: 600))
  }

  func play() {
    lastRequestedTime = nil
    player.isMuted = false
    let cur = player.currentTime().seconds
    if activeDuration > 0 && (!cur.isFinite || cur >= activeDuration - 0.03) {
      isRestartingFromZero = true
      isPlaying = true
      player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
        Task { @MainActor in
          guard let self else { return }
          self.isRestartingFromZero = false
          if finished && self.isPlaying {
            self.player.play()
          }
        }
      }
      return
    }
    isRestartingFromZero = false
    player.play()
    isPlaying = true
  }

  func pause() {
    let wasPlaying = isPlaying || player.rate != 0
    isRestartingFromZero = false
    if player.rate != 0 { lastRequestedTime = nil }
    player.pause()
    isPlaying = false
    if wasPlaying { seekRevision &+= 1 }
  }

  func togglePlay() {
    if isPlaying { pause() } else { play() }
  }

  /// A click pinned `id`: it is to start playing by itself.
  func requestAutoplay(for id: String) { autoplayClipID = id }

  /// True once for the clip asked for, then the request is spent.
  func takeAutoplay(for id: String) -> Bool {
    guard autoplayClipID == id else { return false }
    autoplayClipID = nil
    return true
  }

  func cancelAutoplay() { autoplayClipID = nil }

  /// Stops playback and releases the shared player's item and cached AVURLAssets when leaving a project so multi-GB
  /// clips don't stay resident in RAM or keep playing audio across project switches. When `dir` is given, only clips
  /// stored inside that project directory are evicted so closing one editor never clobbers another open editor.
  func reset(matchingDir dir: URL? = nil) {
    let dirPrefixes: (raw: String, resolved: String)? = dir.map {
      let raw = $0.standardizedFileURL.path
      let resolved = $0.resolvingSymlinksInPath().standardizedFileURL.path
      return (raw.hasSuffix("/") ? raw : raw + "/", resolved.hasSuffix("/") ? resolved : resolved + "/")
    }
    let belongs: (URL) -> Bool = { url in
      guard let dirPrefixes else { return true }
      let rawPath = url.standardizedFileURL.path
      if rawPath.hasPrefix(dirPrefixes.raw) { return true }
      return url.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(dirPrefixes.resolved)
    }

    let shouldClearActive = dirPrefixes == nil || (activeFileURL.map(belongs) ?? false)
    if shouldClearActive {
      pause()
      cancelAutoplay()
      seeker.cancel()
      player.replaceCurrentItem(with: nil)
      activeClipID = nil
      activeFileURL = nil
      activeDuration = 0
      lastRequestedTime = nil
      seekRevision &+= 1
    }

    if dirPrefixes == nil {
      for task in durationTasks.values { task.cancel() }
      durationTasks.removeAll()
      assetCache.removeAll()
      cacheOrder.removeAll()
    } else {
      let matchingIDs = assetCache.compactMap { belongs($0.value.url) ? $0.key : nil }
      for id in matchingIDs {
        durationTasks[id]?.cancel()
        durationTasks.removeValue(forKey: id)
        assetCache.removeValue(forKey: id)
      }
      if !matchingIDs.isEmpty {
        let removed = Set(matchingIDs)
        cacheOrder.removeAll { removed.contains($0) }
      }
    }
  }

  /// Where `clipID`'s playhead is now, for readouts drawn outside the source view (the card's line, the player's
  /// timecode): the last time asked for while paused, the player's clock while it runs, `fallback` when the shared
  /// player is on another clip.
  func displayTime(for clipID: String, fallback: Double) -> Double {
    _ = seekRevision
    guard activeClipID == clipID else { return fallback }
    if let t = lastRequestedTime { return t }
    let cur = player.currentTime().seconds
    guard cur.isFinite else { return fallback }
    return activeDuration > 0 ? max(0, min(activeDuration, cur)) : max(0, cur)
  }

  private func cachedAsset(for clip: ImportedClip, knownDuration: Double?) -> AVURLAsset {
    if var existing = assetCache[clip.id], existing.url == clip.file {
      if existing.duration == nil, let d = knownDuration, d > 0 {
        existing.duration = d
        assetCache[clip.id] = existing
      }
      if let idx = cacheOrder.firstIndex(of: clip.id) { cacheOrder.remove(at: idx) }
      cacheOrder.append(clip.id)
      return existing.asset
    }
    if assetCache[clip.id] != nil {
      durationTasks[clip.id]?.cancel()
      durationTasks.removeValue(forKey: clip.id)
      cacheOrder.removeAll { $0 == clip.id }
    }
    let asset = AVURLAsset(url: clip.file, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
    assetCache[clip.id] = (clip.file, asset, (knownDuration ?? 0) > 0 ? knownDuration : nil)
    cacheOrder.append(clip.id)
    while cacheOrder.count > maxCachedClips {
      if let evictIdx = cacheOrder.firstIndex(where: { $0 != activeClipID }) {
        let evict = cacheOrder.remove(at: evictIdx)
        assetCache.removeValue(forKey: evict)
        durationTasks[evict]?.cancel()
        durationTasks.removeValue(forKey: evict)
      } else {
        break
      }
    }
    return asset
  }

  private func loadDurationIfNeeded(clip: ImportedClip, asset: AVURLAsset) {
    guard durationTasks[clip.id] == nil else { return }
    let clipID = clip.id
    let fileURL = clip.file
    durationTasks[clipID] = Task { [weak self] in
      let loaded = (try? await asset.load(.duration).seconds).flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
      await MainActor.run {
        guard let self, !Task.isCancelled else { return }
        guard self.assetCache[clipID]?.url == fileURL else { return }
        self.durationTasks.removeValue(forKey: clipID)
        guard let loaded else { return }
        if var entry = self.assetCache[clipID], entry.url == fileURL {
          entry.duration = loaded
          self.assetCache[clipID] = entry
        }
        if self.activeClipID == clipID && self.activeFileURL == fileURL { self.activeDuration = loaded }
      }
    }
  }
}

struct MacBrowserSourcePreviewView: View {
  let clip: ImportedClip
  var pool: MacSourcePreviewPool = .shared
  var fps: Int = 30
  var isHoverPreview: Bool = false
  var externalSeekTime: Double? = nil
  @Binding var selectedRange: ClosedRange<Double>?
  let onAddToMain: (ClosedRange<Double>?) -> Void
  let onAddAsOverlay: (ClosedRange<Double>?) -> Void
  let onDismiss: () -> Void

  @State private var scrubbing = false
  @State private var currentTime: Double = 0
  @State private var duration: Double = 0
  @State private var photoImage: UIImage?
  /// The clip `loadSource` has finished putting on the player; nil while a clip is still loading.
  @State private var loadedClipID: String?
  @State private var dragEdge: EdgeSide? = nil
  @State private var dragStartRange: ClosedRange<Double>? = nil

  private enum EdgeSide { case leading, trailing }

  private var playing: Bool { pool.isPlaying && pool.activeClipID == clip.id }

  private var effectiveRange: ClosedRange<Double> {
    guard duration > 0.04 else { return 0...0 }
    if let r = selectedRange {
      let minSpan = min(0.05, duration * 0.1)
      let lo = max(0, min(duration - minSpan, r.lowerBound))
      let hi = max(lo + minSpan, min(duration, r.upperBound))
      return lo...hi
    }
    return 0...duration
  }

  private var hasTrimmedRange: Bool {
    guard let r = selectedRange, duration > 0.04 else { return false }
    return TimelineEditor.isMeaningfulSourceTrim(r, duration: duration)
  }

  private var rangeBadgeText: String? {
    guard hasTrimmedRange else { return nil }
    let r = effectiveRange
    return "In \(TimelineEditor.centisecondClock(r.lowerBound)) – Out \(TimelineEditor.centisecondClock(r.upperBound)) (\(TimelineEditor.centisecondClock(r.upperBound - r.lowerBound)))"
  }

  private func markSourceIn() {
    guard duration > 0.08 else { return }
    let t = max(0, min(duration - 0.05, currentTime))
    let hi = max(t + 0.05, min(duration, selectedRange?.upperBound ?? duration))
    selectedRange = t...hi
  }

  private func markSourceOut() {
    guard duration > 0.08 else { return }
    let t = max(0.05, min(duration, currentTime))
    let lo = min(t - 0.05, max(0, selectedRange?.lowerBound ?? 0))
    selectedRange = lo...t
  }

  var body: some View {
    VStack(spacing: 0) {
      // Source Preview stage
      ZStack {
        Color.black
        if clip.kind == .photo {
          if let photoImage {
            Image(uiImage: photoImage).resizable().scaledToFit()
          } else {
            ProgressView().tint(MacTheme.accent)
          }
        } else if clip.kind == .audio {
          VStack(spacing: 10) {
            Image(systemName: "waveform")
              .font(.system(size: 38, weight: .light))
              .foregroundStyle(MacTheme.accent)
            Text(clip.file.deletingPathExtension().lastPathComponent)
              .font(.system(size: 13, weight: .medium))
              .foregroundStyle(MacTheme.textPrimary)
          }
        } else {
          PlayerLayerView(player: pool.player, videoGravity: .resizeAspect)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .clipped()
      .overlay(alignment: .topLeading) {
        VStack(alignment: .leading, spacing: 4) {
          HStack(spacing: 6) {
            Circle().fill(MacTheme.accent).frame(width: 6, height: 6)
            Text(clip.file.deletingPathExtension().lastPathComponent)
              .font(.system(size: 10.5, weight: .semibold))
              .foregroundStyle(.white)
              .lineLimit(1)
            if isHoverPreview && clip.kind == .video {
              Text(TimelineEditor.centisecondClock(currentTime))
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(MacTheme.accent)
            }
          }
          .padding(.horizontal, 9).padding(.vertical, 4)
          .background(.black.opacity(0.72), in: Capsule())
          .overlay(Capsule().strokeBorder(MacTheme.accent.opacity(0.6), lineWidth: 1))

          if let rangeBadgeText {
            Text(rangeBadgeText)
              .font(.system(size: 10, weight: .semibold).monospacedDigit())
              .foregroundStyle(MacTheme.accent)
              .padding(.horizontal, 8).padding(.vertical, 3)
              .background(.black.opacity(0.76), in: Capsule())
              .overlay(Capsule().strokeBorder(MacTheme.accent.opacity(0.45), lineWidth: 1))
          }
        }
        .padding(10)
      }
      .overlay(alignment: .topTrailing) {
        if !isHoverPreview {
          HStack(spacing: 6) {
            Button { onAddToMain(selectedRange) } label: {
              Label(rangeBadgeText != nil ? "Add Range" : "Add to Timeline", systemImage: "plus")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(MacTheme.accentForeground)
                .padding(.horizontal, 9).frame(height: 24)
                .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 5))
            }
            .buttonStyle(.plain)

            if clip.kind != .audio {
              Button { onAddAsOverlay(selectedRange) } label: {
                Text("As Overlay")
                  .font(.system(size: 10.5, weight: .medium))
                  .foregroundStyle(MacTheme.textPrimary)
                  .padding(.horizontal, 8).frame(height: 24)
                  .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
              }
              .buttonStyle(.plain)
            }

            Button(action: onDismiss) {
              Image(systemName: "xmark")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.88))
                .frame(width: 24, height: 24)
                .background(.black.opacity(0.65), in: Circle())
            }
            .buttonStyle(.plain)
            .help("Return to Timeline Preview")
          }
          .padding(10)
        }
      }

      // Unified Source Transport & Interactive In/Out Scrubber
      if clip.kind != .photo && !isHoverPreview {
        HStack(spacing: 8) {
          Button { togglePlay() } label: {
            Image(systemName: playing ? "pause.fill" : "play.fill")
              .font(.system(size: 12, weight: .semibold))
              .foregroundStyle(MacTheme.textPrimary)
              .frame(width: 24, height: 24)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .macCursor(.pointingHand)
          .help(playing ? "Pause Source (Space)" : "Play Source (Space)")

          Text(TimelineEditor.centisecondClock(currentTime))
            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
            .foregroundStyle(MacTheme.accentText)
            .fixedSize()

          // Interactive scrubber with draggable In/Out handles
          GeometryReader { rg in
            let trackW = max(20, rg.size.width)
            let trackH = rg.size.height
            let r = effectiveRange
            let loX = duration > 0.04 ? CGFloat(r.lowerBound / duration) * trackW : 0
            let hiX = duration > 0.04 ? CGFloat(r.upperBound / duration) * trackW : trackW
            let headX = duration > 0.04 ? CGFloat(max(0, min(1, currentTime / duration))) * trackW : 0

            ZStack(alignment: .leading) {
              // Base track rail
              Capsule()
                .fill(MacTheme.controlBg)
                .frame(height: 6)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .gesture(
                  DragGesture(minimumDistance: 0)
                    .onChanged { g in
                      guard duration > 0.04 else { return }
                      if !scrubbing {
                        scrubbing = true
                        if playing { pool.pause() }
                      }
                      let frac = max(0, min(1, Double(g.location.x / trackW)))
                      let t = MacSourcePreviewPool.quantizeCentisecond(frac * duration, duration: duration)
                      currentTime = t
                      pool.seekExact(to: t)
                    }
                    .onEnded { _ in scrubbing = false }
                )
                .macCursor(.openHand)

              // Selected In–Out highlight span
              if duration > 0.04 {
                RoundedRectangle(cornerRadius: 3)
                  .fill(MacTheme.accent.opacity(hasTrimmedRange ? 0.36 : 0.16))
                  .frame(width: max(4, hiX - loX), height: 10)
                  .overlay(
                    RoundedRectangle(cornerRadius: 3)
                      .strokeBorder(MacTheme.accent.opacity(hasTrimmedRange ? 0.9 : 0.35), lineWidth: 1)
                  )
                  .offset(x: loX)
                  .allowsHitTesting(false)

                // Playhead marker
                Capsule()
                  .fill(.white)
                  .frame(width: 2.5, height: 16)
                  .shadow(color: .black.opacity(0.45), radius: 1)
                  .offset(x: max(0, min(trackW - 2.5, headX - 1.25)))
                  .allowsHitTesting(false)

                // Draggable In handle
                sourceRangeHandle(side: .leading, x: loX, trackWidth: trackW, height: trackH)
                // Draggable Out handle
                sourceRangeHandle(side: .trailing, x: hiX, trackWidth: trackW, height: trackH)
              }
            }
            .frame(width: trackW, height: trackH, alignment: .leading)
          }
          .frame(height: 26)

          Text(TimelineEditor.centisecondClock(duration))
            .font(.system(size: 10.5).monospacedDigit())
            .foregroundStyle(MacTheme.textSecondary)
            .fixedSize()

          // Quick In (I) / Out (O) / Clear / Insert (E) controls
          HStack(spacing: 3) {
            Button { markSourceIn() } label: {
              Text("I")
                .font(.system(size: 10, weight: .bold).monospaced())
                .foregroundStyle(MacTheme.textPrimary)
                .frame(width: 20, height: 22)
                .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 4))
            }
            .buttonStyle(.plain)
            .help("Mark Source In (I)")

            Button { markSourceOut() } label: {
              Text("O")
                .font(.system(size: 10, weight: .bold).monospaced())
                .foregroundStyle(MacTheme.textPrimary)
                .frame(width: 20, height: 22)
                .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 4))
            }
            .buttonStyle(.plain)
            .help("Mark Source Out (O)")

            if hasTrimmedRange {
              Button { selectedRange = nil } label: {
                Image(systemName: "xmark")
                  .font(.system(size: 9, weight: .bold))
                  .foregroundStyle(MacTheme.textSecondary)
                  .frame(width: 20, height: 22)
                  .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 4))
              }
              .buttonStyle(.plain)
              .help("Clear Source In/Out (⌥X)")
            }

            Button { onAddToMain(hasTrimmedRange ? effectiveRange : nil) } label: {
              Image(systemName: "arrow.down.to.line")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(MacTheme.accentForeground)
                .frame(width: 22, height: 22)
                .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 4))
            }
            .buttonStyle(.plain)
            .help(hasTrimmedRange ? "Append Marked Range to Timeline (E)" : "Append Clip to Timeline (E)")
          }
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(MacTheme.headerBg)
        .overlay(alignment: .top) { Rectangle().fill(MacTheme.hairline).frame(height: 1) }
      }
    }
    .task(id: clip.id) { await loadSource() }
    // One handler for a new seek time and for a hover preview turning into the pinned one: the seek pauses, and the
    // click that pinned the clip then starts it, which two handlers could run the wrong way round.
    .onChange(of: SeekKey(time: externalSeekTime, hover: isHoverPreview)) { old, new in
      guard clip.kind != .photo else { return }
      if let target = new.time, old.time != new.time {
        if playing {
          pool.pause()
        }
        let sameActive = pool.activeClipID == clip.id
        let effectiveDur = sameActive ? (pool.activeDuration > 0 ? pool.activeDuration : duration) : 0
        let q = pool.scrub(clip: clip, to: target, knownDuration: effectiveDur > 0 ? effectiveDur : nil, muted: isHoverPreview)
        currentTime = q
        if pool.activeClipID == clip.id, pool.activeDuration > 0 {
          duration = pool.activeDuration
        }
      }
      // (a clip still loading is started by loadSource, after its opening pause)
      if !isHoverPreview, loadedClipID == clip.id, pool.takeAutoplay(for: clip.id) {
        pool.play()
      }
    }
    .onDisappear { tearDown() }
  }

  private struct SeekKey: Equatable {
    let time: Double?
    let hover: Bool
  }

  private func sourceRangeHandle(side: EdgeSide, x: CGFloat, trackWidth: CGFloat, height: CGFloat) -> some View {
    let isLeading = side == .leading
    let hitW: CGFloat = 14
    return ZStack {
      Color.clear.frame(width: hitW, height: height).contentShape(Rectangle())
      RoundedRectangle(cornerRadius: 2)
        .fill(dragEdge == side ? MacTheme.accent : .white)
        .frame(width: 4, height: 14)
        .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Color.black.opacity(0.45), lineWidth: 0.6))
    }
    .frame(width: hitW, height: height)
    .offset(x: max(-hitW / 2, min(trackWidth - hitW / 2, x - hitW / 2)))
    .macCursor(.trimEdge)
    .help(isLeading ? "Drag to set Source In point" : "Drag to set Source Out point")
    .highPriorityGesture(
      DragGesture(minimumDistance: 1)
        .onChanged { g in
          guard duration > 0.08, trackWidth > 1 else { return }
          if dragEdge == nil {
            dragEdge = side
            dragStartRange = effectiveRange
            if playing { pool.pause() }
          }
          guard let base = dragStartRange else { return }
          let dt = Double(g.translation.width / trackWidth) * duration
          let minSpan = min(0.05, duration * 0.1)
          if isLeading {
            let lo = MacSourcePreviewPool.quantizeCentisecond(
              max(0, min(base.upperBound - minSpan, base.lowerBound + dt)),
              duration: duration
            )
            selectedRange = lo...base.upperBound
            currentTime = lo
            pool.seekExact(to: lo)
          } else {
            let hi = MacSourcePreviewPool.quantizeCentisecond(
              min(duration, max(base.lowerBound + minSpan, base.upperBound + dt)),
              duration: duration
            )
            selectedRange = base.lowerBound...hi
            currentTime = hi
            pool.seekExact(to: hi)
          }
        }
        .onEnded { _ in
          dragEdge = nil
          dragStartRange = nil
          if let r = selectedRange, !TimelineEditor.isMeaningfulSourceTrim(r, duration: duration) {
            selectedRange = nil
          }
        }
    )
  }

  private func loadSource() async {
    pool.pause()
    loadedClipID = nil
    scrubbing = false
    photoImage = nil
    duration = (pool.activeClipID == clip.id && pool.activeDuration > 0) ? pool.activeDuration : 0
    if clip.kind == .photo {
      let file = clip.file
      let loaded = await Task.detached(priority: .userInitiated) {
        PhotoLoader.load(file, maxSide: 1400).map(UIImage.init(cgImage:))
      }.value
      guard !Task.isCancelled else { return }
      photoImage = loaded
      return
    }
    // Zero artificial delay: reuse warm AVURLAsset & ExactSeeker immediately
    let loadedDur = await pool.prepareForPlayback(clip: clip, initialTime: externalSeekTime, muted: isHoverPreview)
    guard !Task.isCancelled else { return }
    duration = loadedDur
    if let live = pool.activeClipID == clip.id ? pool.lastRequestedTime : nil {
      currentTime = MacSourcePreviewPool.quantizeCentisecond(live, duration: loadedDur)
    } else if let ext = externalSeekTime {
      currentTime = MacSourcePreviewPool.quantizeCentisecond(ext, duration: loadedDur)
    } else {
      currentTime = 0
    }
    loadedClipID = clip.id
    // The click that pinned this clip plays it (this copy of the view may still say "hover", so that isn't asked here;
    // only a click leaves a request).
    if pool.takeAutoplay(for: clip.id) { pool.play() }
    while !Task.isCancelled {
      try? await Task.sleep(for: .milliseconds(playing ? 33 : 180))
      guard !Task.isCancelled else { return }
      if playing && !scrubbing && !pool.isRestartingFromZero {
        let cur = pool.player.currentTime().seconds
        if cur.isFinite {
          currentTime = min(duration, max(0, cur))
          if duration > 0 && cur >= duration - 0.02 {
            pool.pause()
          }
        }
      } else if !scrubbing, pool.activeClipID == clip.id, let t = pool.lastRequestedTime, abs(t - currentTime) > 0.0005 {
        // A seek made while paused (a click on the pinned card) moves the bar even when the time asked for is the
        // one already published, which the seek handler above never hears about.
        currentTime = t
      }
    }
  }

  private func togglePlay() {
    guard clip.kind != .photo else { return }
    if playing {
      pool.pause()
    } else {
      if duration > 0 && currentTime >= duration - 0.03 {
        currentTime = 0
      }
      pool.play()
    }
  }

  private func tearDown() {
    pool.pause()
    pool.cancelAutoplay()
    scrubbing = false
    photoImage = nil
  }
}

// MARK: - Desktop Instant Keyframe Diamond Targets & Context Menus (No Long-Press Delay)

/// Interactive desktop-only hit targets placed directly over each keyframe diamond on a selected block:
/// - Click jumps the playhead to that exact keyframe.
/// - Instant horizontal drag (minimumDistance: 2, zero long-press delay) retimes with live snap & timecode pill.
/// - Right-click opens a diamond context menu (Jump, Ease Curve presets, Toggle Inline Graph, Delete Keyframe).
struct DesktopKeyframeDiamondTargets: View {
  let model: TimelineEditorModel
  let owner: TimelineCut.KeyframeOwner
  let width: CGFloat
  let height: CGFloat

  @State private var draggedIndex: Int?
  @State private var draggedTime: Double?
  @GestureState private var gestureActive = false

  private static let quickEasePresets: [(kind: String, title: String)] = [
    ("original", "Original"),
    ("linear", "Linear"),
    ("easeIn", "Ease In"),
    ("easeOut", "Ease Out"),
    ("ease", "Ease In-Out"),
    ("flow1", "Smooth S-Curve"),
  ]

  private var locked: Bool { model.isInlineKeyframeOwnerLocked(owner) }

  private var supportsEase: Bool {
    switch owner {
    case .effect, .track: return false
    default: return model.cut.keyframeTimes(owner).count >= 2
    }
  }

  private var supportsInlineLane: Bool {
    switch owner {
    case .effect(let j): return model.cut.creatorEffects.indices.contains(j) && !model.cut.creatorEffects[j].sliderKeys.isEmpty
    case .track(let j): return model.cut.tracks.indices.contains(j) && model.cut.tracks[j].sound == nil
    default: return true
    }
  }

  private func finishDrag() {
    guard draggedIndex != nil else { return }
    draggedIndex = nil
    draggedTime = nil
    MacCursor.set(.arrow)
    _ = model.endKeyframeDrag()
  }

  var body: some View {
    if let span = model.cut.keyframeSpan(owner) {
      let times = model.cut.keyframeTimes(owner)
      let hitH = min(height, 32)
      ZStack(alignment: .topLeading) {
        ForEach(times, id: \.index) { item in
          let x = CGFloat((item.time - span.lowerBound) * model.pps)
          let isDraggingThis = draggedIndex == item.index
          if isDraggingThis || (x >= -10 && x <= width + 10) {
            Color.clear
              .frame(width: 18, height: hitH)
              .contentShape(Rectangle())
              .macCursor(isDraggingThis ? .closedHand : .openHand, active: !locked)
              .onTapGesture {
                model.pause()
                model.scrub(to: item.time)
              }
              .highPriorityGesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .named("strip"))
                  .updating($gestureActive) { _, state, _ in state = true }
                  .onChanged { g in
                    guard !locked else { return }
                    if draggedIndex == nil {
                      guard model.beginKeyframeDrag(owner, item.index) else { return }
                      draggedIndex = item.index
                      MacCursor.set(.closedHand)
                    }
                    guard draggedIndex == item.index else { return }
                    model.dragKeyframe(by: Double(g.translation.width) / max(1, model.pps))
                    draggedTime = model.cut.keyframeTimes(owner).first(where: { $0.index == item.index })?.time ?? item.time
                  }
                  .onEnded { _ in
                    if draggedIndex == item.index { finishDrag() }
                  },
                including: locked ? .subviews : .all
              )
              .contextMenu {
                Button("Jump to Keyframe") {
                  model.pause()
                  model.scrub(to: item.time)
                }
                if !locked && supportsEase {
                  Menu("Ease Curve") {
                    ForEach(Self.quickEasePresets, id: \.kind) { preset in
                      Button(preset.title) {
                        model.setKeyframeEase(owner, keyframeIndex: item.index, kind: preset.kind)
                      }
                    }
                  }
                }
                if supportsInlineLane {
                  let showingThis = model.desktopInlineKeyframeLaneOpen && model.desktopInlineKeyframeOwner == owner
                  Button(showingThis ? "Hide Inline Keyframe Graph" : "Show Inline Keyframe Graph") {
                    if showingThis {
                      model.desktopInlineKeyframeOpen = false
                    } else {
                      model.openDesktopInlineKeyframeLane()
                    }
                  }
                }
                if !locked {
                  Divider()
                  Button("Delete Keyframe", role: .destructive) {
                    model.removeKeyframeByIndex(owner, index: item.index)
                  }
                }
              }
              .offset(x: x - 9, y: max(0, (height - hitH) / 2))
          }
        }

        if let idx = draggedIndex, let t = draggedTime,
           let cur = model.cut.keyframeTimes(owner).first(where: { $0.index == idx }) {
          let x = CGFloat((cur.time - span.lowerBound) * model.pps)
          Text(String(format: "%.2fs", t))
            .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
            .foregroundStyle(MacTheme.textPrimary)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(MacTheme.windowBg.opacity(0.95), in: Capsule())
            .overlay(Capsule().strokeBorder(MacTheme.accent, lineWidth: 1))
            .position(x: min(max(24, x), max(24, width - 24)), y: -10)
            .allowsHitTesting(false)
        }
      }
      .frame(width: width, height: height, alignment: .topLeading)
      .onChange(of: gestureActive) { _, active in if !active { finishDrag() } }
      .onChange(of: owner) { _, _ in finishDrag() }
      .onDisappear { finishDrag() }
    }
  }
}

// MARK: - Expandable Inline Keyframe Curve Lane (Header + Timeline Canvas Band)

/// Left track-header cell aligned pixel-for-pixel at `dl.inlineKeyframeY` when the inline Keyframe Curve Lane is open.
struct MacInlineKeyframeHeader: View {
  let model: TimelineEditorModel

  var body: some View {
    if let owner = model.desktopInlineKeyframeOwner {
      let isPhoto = model.inlineKeyframeOwnerIsPhoto(owner)
      let locked = model.isInlineKeyframeOwnerLocked(owner)
      let channels = TimelineCut.InlineKeyframeChannel.available(for: owner, isPhoto: isPhoto)
      let activeChannel = channels.contains(model.desktopInlineKeyframeChannel)
        ? model.desktopInlineKeyframeChannel
        : (channels.first ?? .curve)

      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 4) {
          Image(systemName: "diamond.fill")
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(MacTheme.accentText)
          Text(model.inlineKeyframeOwnerTitle(owner))
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(MacTheme.textPrimary)
            .lineLimit(1)
          Spacer(minLength: 2)
          Button {
            model.desktopInlineKeyframeOpen = false
          } label: {
            Image(systemName: "xmark")
              .font(.system(size: 8, weight: .bold))
              .foregroundStyle(MacTheme.textMuted)
              .frame(width: 15, height: 15)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .help("Hide Keyframe Lane (⌥K)")
        }

        // Channel pills (2-column compact wrap; fits up to 5 channels within 112pt height)
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 2.5), GridItem(.flexible(), spacing: 2.5)], spacing: 2) {
          ForEach(channels) { ch in
            let on = activeChannel == ch
            Button {
              model.desktopInlineKeyframeChannel = ch
            } label: {
              Text(ch.shortTitle)
                .font(.system(size: 8.5, weight: on ? .semibold : .medium))
                .foregroundStyle(on ? MacTheme.accentForeground : MacTheme.textSecondary)
                .frame(maxWidth: .infinity).frame(height: 16)
                .background(on ? MacTheme.accent : MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 3))
            }
            .buttonStyle(.plain)
          }
        }

        Spacer(minLength: 0)

        HStack(spacing: 4) {
          let canKey = !locked && model.keyframeButtonShows
          Button { model.toggleKeyframe() } label: {
            HStack(spacing: 2) {
              Image(systemName: model.onKeyframe ? "minus" : "plus")
                .font(.system(size: 8, weight: .bold))
              Text("Key")
                .font(.system(size: 8.5, weight: .semibold))
            }
            .foregroundStyle(canKey ? MacTheme.accentText : MacTheme.textMuted.opacity(0.4))
            .padding(.horizontal, 6).frame(height: 17)
            .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 3.5))
          }
          .buttonStyle(.plain)
          .disabled(!canKey)
          .help(locked ? "Track is locked" : (model.onKeyframe ? "Delete Keyframe at Playhead" : "Add Keyframe at Playhead"))

          Spacer(minLength: 0)

          if model.graphButtonLit && !locked {
            Button { model.openGraphs() } label: {
              Image(systemName: "slider.horizontal.below.square.and.square.filled")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(MacTheme.textSecondary)
                .frame(width: 20, height: 17)
                .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 3.5))
            }
            .buttonStyle(.plain)
            .help("Open Full Graph Inspector")
          }
        }
      }
      .padding(.horizontal, 7).padding(.vertical, 4)
      .frame(maxWidth: .infinity, alignment: .topLeading)
      .frame(height: DesktopTrackLayout.inlineKeyframeLaneHeight, alignment: .topLeading)
      .clipped()
      .background(Color(white: 0.115))
      .overlay(alignment: .bottom) { Rectangle().fill(MacTheme.accent.opacity(0.35)).frame(height: 1) }
    }
  }
}

/// Interactive inline Keyframe Curve Lane rendered directly inside the desktop timeline at `y = dl.inlineKeyframeY`.
/// Aligns 1:1 with `model.stripX(at:)` & `model.pps`, supporting:
/// - Ease Curve mode: live plotted curves across every stretch + inline draggable Bezier control handles + preset pills
/// - Value modes (Volume, Scale, Opacity, Rotation): 2D draggable diamond nodes (horizontal retime + vertical value),
///   live HUD readout pill, double-click to insert keyframe, and right-click diamond menus.
struct MacInlineKeyframeLane: View {
  let model: TimelineEditorModel
  let width: CGFloat
  let height: CGFloat

  @State private var activeNode: (index: Int, startTime: Double, startValue: Double, verticalEngaged: Bool)?
  @State private var activeHudText: String?
  @State private var activeHudPos: CGPoint?
  @State private var activeCurveHandle: (stretchKeyIdx: Int, pointIdx: Int, basePoints: [[Double]], stretchStartX: CGFloat, stretchW: CGFloat)?
  @GestureState private var nodeGestureActive = false
  @GestureState private var handleGestureActive = false

  private static let topPad: CGFloat = 24
  private static let bottomPad: CGFloat = 12
  private static let coordSpace = "inlineKeyframeLane"

  private static let easeBarPresets: [(kind: String, title: String)] = [
    ("original", "Original"),
    ("linear", "Linear"),
    ("easeIn", "Ease In"),
    ("easeOut", "Ease Out"),
    ("ease", "Ease"),
    ("flow1", "Flow"),
  ]

  private func finishNodeDrag() {
    guard activeNode != nil else { return }
    activeNode = nil
    activeHudText = nil
    activeHudPos = nil
    MacCursor.set(.arrow)
    model.endInlineNodeDrag()
  }

  private func finishHandleDrag() {
    guard activeCurveHandle != nil else { return }
    activeCurveHandle = nil
    MacCursor.set(.arrow)
    model.endInlineCurveDrag()
  }

  private func valueToY(_ v: Double, range r: ClosedRange<Double>, plotTop: CGFloat, plotH: CGFloat) -> CGFloat {
    let clamped = min(r.upperBound, max(r.lowerBound, v))
    let norm = (clamped - r.lowerBound) / max(1e-6, r.upperBound - r.lowerBound)
    return plotTop + plotH * CGFloat(1.0 - norm)
  }

  var body: some View {
    if let owner = model.desktopInlineKeyframeOwner,
       let span = model.cut.keyframeSpan(owner) {
      let isPhoto = model.inlineKeyframeOwnerIsPhoto(owner)
      let channels = TimelineCut.InlineKeyframeChannel.available(for: owner, isPhoto: isPhoto)
      let channel = channels.contains(model.desktopInlineKeyframeChannel)
        ? model.desktopInlineKeyframeChannel
        : (channels.first ?? .curve)
      let locked = model.isInlineKeyframeOwnerLocked(owner)
      let shownTimes = model.cut.keyframeTimes(owner).sorted { $0.time < $1.time }
      let plotTop = Self.topPad
      let plotH = max(20, height - Self.topPad - Self.bottomPad)
      let x0 = model.stripX(at: span.lowerBound)
      let x1 = model.stripX(at: span.upperBound)

      ZStack(alignment: .topLeading) {
        Color(white: 0.105)
        if x1 > x0 {
          Rectangle()
            .fill(MacTheme.accent.opacity(0.055))
            .frame(width: max(0, x1 - x0), height: height)
            .offset(x: x0)
            .allowsHitTesting(false)
        }

        curveCanvas(owner: owner, channel: channel, shownTimes: shownTimes, x0: x0, x1: x1, plotTop: plotTop, plotH: plotH)

        // Double-click inside the clip span to insert a new keyframe directly on the timeline
        if !locked {
          Color.clear
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { loc in
              let rawT = model.stripTime(at: loc.x)
              guard span.contains(rawT) else { return }
              model.addInlineKeyframe(for: owner, at: rawT)
            }
        }

        if channel == .curve && !locked {
          bezierHandles(owner: owner, shownTimes: shownTimes, plotTop: plotTop, plotH: plotH)
        }

        diamondNodes(owner: owner, channel: channel, shownTimes: shownTimes, locked: locked, plotTop: plotTop, plotH: plotH)

        topHudBar(owner: owner, channel: channel, shownTimes: shownTimes, locked: locked)

        if let text = activeHudText, let pos = activeHudPos {
          Text(text)
            .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
            .foregroundStyle(MacTheme.textPrimary)
            .padding(.horizontal, 7).padding(.vertical, 2.5)
            .background(MacTheme.windowBg.opacity(0.96), in: Capsule())
            .overlay(Capsule().strokeBorder(MacTheme.accent, lineWidth: 1))
            .position(pos)
            .allowsHitTesting(false)
        }
      }
      .frame(width: width, height: height, alignment: .topLeading)
      .coordinateSpace(.named(Self.coordSpace))
      .clipped()
      .overlay(alignment: .bottom) { Rectangle().fill(MacTheme.accent.opacity(0.35)).frame(height: 1) }
      .onChange(of: nodeGestureActive) { _, active in if !active { finishNodeDrag() } }
      .onChange(of: handleGestureActive) { _, active in if !active { finishHandleDrag() } }
      .onChange(of: owner) { _, _ in finishNodeDrag(); finishHandleDrag() }
      .onChange(of: channel) { _, _ in finishNodeDrag(); finishHandleDrag() }
      .onDisappear { finishNodeDrag(); finishHandleDrag() }
    }
  }

  @ViewBuilder
  private func curveCanvas(
    owner: TimelineCut.KeyframeOwner,
    channel: TimelineCut.InlineKeyframeChannel,
    shownTimes: [(index: Int, time: Double)],
    x0: CGFloat,
    x1: CGFloat,
    plotTop: CGFloat,
    plotH: CGFloat
  ) -> some View {
    Canvas { ctx, size in
      for frac in [0.0, 0.5, 1.0] {
        let y = plotTop + plotH * CGFloat(frac)
        var rail = Path()
        rail.move(to: CGPoint(x: 0, y: y))
        rail.addLine(to: CGPoint(x: size.width, y: y))
        ctx.stroke(rail, with: .color(Color.white.opacity(frac == 0.5 ? 0.11 : 0.06)),
                   style: StrokeStyle(lineWidth: 1, dash: frac == 0.5 ? [4, 4] : []))
      }

      for bx in [x0, x1] where bx >= -2 && bx <= size.width + 2 {
        var edge = Path()
        edge.move(to: CGPoint(x: bx, y: 0))
        edge.addLine(to: CGPoint(x: bx, y: size.height))
        ctx.stroke(edge, with: .color(MacTheme.accent.opacity(0.28)), lineWidth: 1)
      }

      if channel == .curve {
        let list = model.cut.keyframes(owner)
        let activeStretch = model.cut.keyframeStretch(owner, at: model.time)
        for idx in 0..<max(0, shownTimes.count - 1) {
          let a = shownTimes[idx], b = shownTimes[idx + 1]
          let sx0 = model.stripX(at: a.time), sx1 = model.stripX(at: b.time)
          guard sx1 > sx0 + 1, sx1 >= -4, sx0 <= size.width + 4 else { continue }
          let kIdx = min(a.index, b.index)
          let ease = list.indices.contains(kIdx) ? (list[kIdx].ease ?? EditDocument.KeyframeEase(kind: "linear")) : EditDocument.KeyframeEase(kind: "linear")
          let rect = CGRect(x: sx0, y: plotTop, width: sx1 - sx0, height: plotH)
          let curvePath = KeyframeCurveShape.path(ease, in: rect, inset: 0.12)
          let isActive = activeStretch == kIdx
          ctx.stroke(curvePath, with: .color(MacTheme.accent.opacity(isActive ? 1.0 : 0.55)),
                     style: StrokeStyle(lineWidth: isActive ? 2.2 : 1.5, lineCap: .round, lineJoin: .round))
        }
      } else if !shownTimes.isEmpty {
        let r = channel.valueRange(for: owner)
        var pts: [CGPoint] = []
        for item in shownTimes {
          let v = model.cut.inlineKeyframeValue(owner, index: item.index, channel: channel) ?? r.lowerBound
          pts.append(CGPoint(x: model.stripX(at: item.time), y: valueToY(v, range: r, plotTop: plotTop, plotH: plotH)))
        }
        var line = Path()
        let firstY = pts.first!.y
        let lastY = pts.last!.y
        line.move(to: CGPoint(x: x0, y: firstY))
        for pt in pts { line.addLine(to: pt) }
        line.addLine(to: CGPoint(x: x1, y: lastY))

        var fill = line
        fill.addLine(to: CGPoint(x: x1, y: plotTop + plotH))
        fill.addLine(to: CGPoint(x: x0, y: plotTop + plotH))
        fill.closeSubpath()
        ctx.fill(fill, with: .color(MacTheme.accent.opacity(0.14)))
        ctx.stroke(line, with: .color(MacTheme.accent), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
      }
    }
    .allowsHitTesting(false)
  }

  @ViewBuilder
  private func bezierHandles(
    owner: TimelineCut.KeyframeOwner,
    shownTimes: [(index: Int, time: Double)],
    plotTop: CGFloat,
    plotH: CGFloat
  ) -> some View {
    if let kIdx = model.cut.keyframeStretch(owner, at: model.time),
       let pos = shownTimes.indices.dropLast().first(where: { min(shownTimes[$0].index, shownTimes[$0 + 1].index) == kIdx }) {
      let a = shownTimes[pos], b = shownTimes[pos + 1]
      let sx0 = model.stripX(at: a.time), sx1 = model.stripX(at: b.time)
      let sw = max(1, sx1 - sx0)
      let list = model.cut.keyframes(owner)
      let ease = list.indices.contains(kIdx) ? (list[kIdx].ease ?? EditDocument.KeyframeEase(kind: "linear")) : EditDocument.KeyframeEase(kind: "linear")
      if ease.kind != "original" {
        let pts = KeyframeCurves.points(ease)
        let box = CGRect(x: sx0, y: plotTop, width: sw, height: plotH)
        ForEach(Array(pts.enumerated()), id: \.offset) { pIdx, p in
          let c = KeyframeCurveShape.place(p[0], p[1], in: box, inset: 0.12)
          let isThisActive = activeCurveHandle?.stretchKeyIdx == kIdx && activeCurveHandle?.pointIdx == pIdx
          if isThisActive || (c.x >= -10 && c.x <= width + 10) {
            let hVisual: CGFloat = 11
            let hHit: CGFloat = 23
            ZStack {
              Circle()
                .fill(MacTheme.windowBg)
                .overlay(Circle().strokeBorder(.white, lineWidth: 2))
                .frame(width: hVisual, height: hVisual)
            }
            .frame(width: hHit, height: hHit)
            .contentShape(Circle())
            .macCursor(isThisActive ? .closedHand : .openHand, active: true)
            .gesture(
              DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.coordSpace))
                .updating($handleGestureActive) { _, state, _ in state = true }
                .onChanged { g in
                  if activeCurveHandle == nil {
                    activeCurveHandle = (kIdx, pIdx, pts, sx0, sw)
                    MacCursor.set(.closedHand)
                  }
                  guard let h = activeCurveHandle, h.stretchKeyIdx == kIdx, h.pointIdx == pIdx else { return }
                  var next = h.basePoints
                  let lo = pIdx > 0 ? h.basePoints[pIdx - 1][0] + 0.03 : 0.02
                  let hi = pIdx < h.basePoints.count - 1 ? h.basePoints[pIdx + 1][0] - 0.03 : 0.98
                  next[pIdx][0] = min(hi, max(lo, h.basePoints[pIdx][0] + Double(g.translation.width / max(1, h.stretchW))))
                  // Clamp within visible plot bounds so handles never hide under the 22pt HUD bar or clip past bottom
                  next[pIdx][1] = min(1.10, max(-0.20, h.basePoints[pIdx][1] - Double(g.translation.height / (plotH * 0.76))))
                  model.setInlineCurvePoints(owner, stretchStartIndex: kIdx, kind: ease.kind, points: KeyframeCurves.tidy(next), finished: false)
                }
                .onEnded { _ in finishHandleDrag() }
            )
            .offset(x: c.x - hHit / 2, y: c.y - hHit / 2)
          }
        }
      }
    }
  }

  @ViewBuilder
  private func diamondNodes(
    owner: TimelineCut.KeyframeOwner,
    channel: TimelineCut.InlineKeyframeChannel,
    shownTimes: [(index: Int, time: Double)],
    locked: Bool,
    plotTop: CGFloat,
    plotH: CGFloat
  ) -> some View {
    let r = channel.valueRange(for: owner)
    ForEach(shownTimes, id: \.index) { item in
      let x = model.stripX(at: item.time)
      let isActive = activeNode?.index == item.index
      if isActive || (x >= -12 && x <= width + 12) {
        let curVal = model.cut.inlineKeyframeValue(owner, index: item.index, channel: channel) ?? r.lowerBound
        let clampedVal = min(r.upperBound, max(r.lowerBound, curVal))
        let normY: CGFloat = channel == .curve
          ? (plotTop + plotH * 0.5)
          : valueToY(clampedVal, range: r, plotTop: plotTop, plotH: plotH)
        let isHere = abs(item.time - model.time) <= TimelineCut.onKeyframe + 0.005

        let dVisual: CGFloat = 10
        let dHit: CGFloat = 22
        Rectangle()
          .fill(isActive || isHere ? MacTheme.accent : .white)
          .overlay(Rectangle().strokeBorder(isActive || isHere ? .white : MacTheme.accent, lineWidth: 1.5))
          .frame(width: dVisual, height: dVisual)
          .rotationEffect(.degrees(45))
          .frame(width: dHit, height: dHit)
          .contentShape(Rectangle())
          .macCursor(isActive ? .closedHand : .openHand, active: !locked)
          .onTapGesture {
            model.pause()
            model.scrub(to: item.time)
          }
          .gesture(
            DragGesture(minimumDistance: 2, coordinateSpace: .named(Self.coordSpace))
              .updating($nodeGestureActive) { _, state, _ in state = true }
              .onChanged { g in
                guard !locked else { return }
                if activeNode == nil {
                  guard model.beginInlineNodeDrag(owner, index: item.index) else { return }
                  activeNode = (item.index, item.time, clampedVal, false)
                  MacCursor.set(.closedHand)
                }
                guard var n = activeNode, n.index == item.index else { return }
                if !n.verticalEngaged && abs(g.translation.height) > 2 {
                  n.verticalEngaged = true
                  activeNode = n
                }
                let dxSec = Double(g.translation.width) / max(1, model.pps)
                var nextVal: Double? = nil
                if channel != .curve && n.verticalEngaged {
                  let fracDelta = -Double(g.translation.height) / max(1, Double(plotH))
                  nextVal = min(r.upperBound, max(r.lowerBound, n.startValue + fracDelta * (r.upperBound - r.lowerBound)))
                }
                let updated = model.dragInlineNode(dxSeconds: dxSec, newValue: nextVal, channel: channel)
                if updated.index != n.index {
                  n.index = updated.index
                  activeNode = n
                }
                let shownTime = updated.time
                let liveY: CGFloat = (channel != .curve ? updated.value.map { valueToY($0, range: r, plotTop: plotTop, plotH: plotH) } : nil) ?? normY
                if let v = updated.value, channel != .curve {
                  activeHudText = String(format: "%.2fs · %@", shownTime, channel.formatted(v))
                } else {
                  activeHudText = String(format: "%.2fs", shownTime)
                }
                let hudY = liveY - 18 < 28 ? min(height - 10, liveY + 18) : liveY - 18
                activeHudPos = CGPoint(x: min(max(44, model.stripX(at: shownTime)), max(44, width - 44)), y: hudY)
              }
              .onEnded { _ in
                if activeNode?.index == item.index { finishNodeDrag() }
              }
          )
          .contextMenu {
            Button("Jump to Keyframe") { model.pause(); model.scrub(to: item.time) }
            if !locked && channel == .curve && shownTimes.count >= 2 {
              Menu("Ease Curve") {
                ForEach(Self.easeBarPresets, id: \.kind) { p in
                  Button(p.title) { model.setKeyframeEase(owner, keyframeIndex: item.index, kind: p.kind) }
                }
              }
            }
            if !locked {
              Divider()
              Button("Delete Keyframe", role: .destructive) {
                model.removeKeyframeByIndex(owner, index: item.index)
              }
            }
          }
          .offset(x: x - 11, y: normY - 11)
      }
    }
  }

  @ViewBuilder
  private func topHudBar(
    owner: TimelineCut.KeyframeOwner,
    channel: TimelineCut.InlineKeyframeChannel,
    shownTimes: [(index: Int, time: Double)],
    locked: Bool
  ) -> some View {
    HStack(spacing: 6) {
      Text(channel.title)
        .font(.system(size: 9.5, weight: .semibold))
        .foregroundStyle(MacTheme.accent)
      if shownTimes.isEmpty {
        Text("Double-click on clip span or press + Key to add a keyframe")
          .font(.system(size: 9.5))
          .foregroundStyle(MacTheme.textMuted)
      } else if channel == .curve && shownTimes.count < 2 {
        Text("Add a 2nd keyframe to edit easing curves")
          .font(.system(size: 9.5))
          .foregroundStyle(MacTheme.textMuted)
      } else if channel != .curve {
        Text("Drag nodes horizontally to retime · vertically to adjust \(channel.title.lowercased())")
          .font(.system(size: 9))
          .foregroundStyle(MacTheme.textMuted)
          .lineLimit(1)
      }
      Spacer(minLength: 4)
      if channel == .curve && shownTimes.count >= 2 && !locked,
         model.cut.keyframeStretch(owner, at: model.time) != nil {
        let activeEase = model.cut.keyframeCurve(owner, at: model.time)?.kind ?? "linear"
        HStack(spacing: 3) {
          ForEach(Self.easeBarPresets, id: \.kind) { p in
            let on = activeEase == p.kind
            Button {
              model.setInlineActiveStretchEase(owner, kind: p.kind)
            } label: {
              Text(p.title)
                .font(.system(size: 9, weight: on ? .semibold : .medium))
                .foregroundStyle(on ? MacTheme.accentForeground : MacTheme.textSecondary)
                .padding(.horizontal, 6).frame(height: 17)
                .background(on ? MacTheme.accent : MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 3.5))
            }
            .buttonStyle(.plain)
          }
        }
      }
    }
    .padding(.horizontal, 8)
    .frame(height: 22)
    .background(Color(white: 0.13).opacity(0.92))
  }
}


// MARK: - Main Track Gap Block (Magnet OFF)

/// Recessed dark empty-space block rendered on the Mac Desktop Main Track when Main Track Magnet is OFF.
/// Underlying piece is a real silent black still PNG so the preview and the export both play black silence.
struct MacGapBlock: View {
  let model: TimelineEditorModel
  let index: Int
  let length: Double
  let pps: Double
  let height: CGFloat
  let selected: Bool
  let locked: Bool

  @State private var hovering = false

  var body: some View {
    let w = max(4, CGFloat(length * pps))
    ZStack {
      RoundedRectangle(cornerRadius: 4)
        .fill(Color(white: 0.085))
      Canvas { ctx, size in
        let step: CGFloat = 10
        var path = Path()
        var x: CGFloat = -size.height
        while x < size.width + size.height {
          path.move(to: CGPoint(x: x, y: size.height))
          path.addLine(to: CGPoint(x: x + size.height, y: 0))
          x += step
        }
        ctx.stroke(path, with: .color(Color.white.opacity(hovering || selected ? 0.09 : 0.045)), lineWidth: 1)
      }
      .clipShape(RoundedRectangle(cornerRadius: 4))
      .allowsHitTesting(false)

      if w >= 52 {
        Text("Gap · \(TimelineEditor.clock(length))")
          .font(.system(size: 8.5, weight: .medium).monospacedDigit())
          .foregroundStyle(selected ? MacTheme.accent : MacTheme.textMuted.opacity(hovering ? 0.95 : 0.7))
          .padding(.horizontal, 5).padding(.vertical, 1.5)
          .background(Color.black.opacity(0.45), in: Capsule())
          .lineLimit(1)
          .allowsHitTesting(false)
      }
    }
    .overlay(
      RoundedRectangle(cornerRadius: 4)
        .strokeBorder(
          selected ? MacTheme.accent : (hovering ? Color.white.opacity(0.28) : Color.white.opacity(0.10)),
          style: StrokeStyle(lineWidth: selected ? 1.5 : 1, dash: selected ? [] : [4, 3])
        )
    )
    .padding(.horizontal, 1)
    .frame(width: w, height: height)
    .contentShape(Rectangle())
    .onHover { hovering = $0 }
    .onTapGesture(count: 2) {
      guard !locked else { return }
      model.closeGap(index)
    }
    .onTapGesture {
      model.select(index)
    }
    .contextMenu {
      if !locked {
        Button("Close Gap") { model.closeGap(index) }
        if model.cut.hasGaps {
          Button("Close All Gaps") { model.closeAllGaps() }
        }
      } else {
        Text("Main track is locked")
      }
    }
    .help("Empty gap (double-click or press Delete to close)")
  }
}

// MARK: - Compound Clip Block & Nested Breadcrumb Bar (⌥G / ⇧⌥G)

/// Sleek indigo/violet Compound Clip block collapsing multiple constituent layers on the desktop timeline.
/// Supports click-select, double-click step-inside editing, horizontal rigid drag, and context menu actions.
struct MacCompoundClipBlock: View {
  let model: TimelineEditorModel
  let compound: TimelineCut.CompoundClip
  let members: TimelineCut.CompoundMembers
  let width: CGFloat
  let height: CGFloat
  let selected: Bool

  @State private var dragging = false
  @State private var magnetHintShown = false
  @GestureState private var gestureActive = false

  private static let topColor = Color(red: 0.34, green: 0.27, blue: 0.64)
  private static let bottomColor = Color(red: 0.24, green: 0.19, blue: 0.48)
  private static let accentColor = Color(red: 0.64, green: 0.56, blue: 1.0)

  private enum Band: Hashable { case main, overlay, text, sticker, audio }

  /// Computes non-overlapping strip-space frames for all visible Compound Clips, placing each on its members'
  /// primary band & lowest member row and packing horizontally overlapping compounds onto distinct rows.
  @MainActor
  static func layoutFrames(
    compounds: [TimelineCut.CompoundClip],
    model: TimelineEditorModel,
    layout: DesktopTrackLayout
  ) -> [(compound: TimelineCut.CompoundClip, members: TimelineCut.CompoundMembers, rect: CGRect)] {
    let ovRows = model.cut.clipOverlayRows
    let txRows = model.cut.textRows
    let stRows = model.cut.overlayRows
    let trRows = model.cut.trackRows

    var usedSpans: [Band: [Int: [(Double, Double)]]] = [:]
    var out: [(TimelineCut.CompoundClip, TimelineCut.CompoundMembers, CGRect)] = []

    for comp in compounds {
      let members = model.cut.resolveCompound(comp)
      guard !members.isEmpty else { continue }
      let band: Band
      let preferredRow: Int
      let maxRow: Int
      if !members.pieces.isEmpty {
        band = .main; preferredRow = 0; maxRow = 0
      } else if !members.clipOverlays.isEmpty {
        band = .overlay
        preferredRow = members.clipOverlays.compactMap { ovRows.indices.contains($0) ? ovRows[$0] : nil }.min() ?? 0
        maxRow = max(0, layout.overlayRows - 1)
      } else if !members.texts.isEmpty {
        band = .text
        preferredRow = members.texts.compactMap { txRows.indices.contains($0) ? txRows[$0] : nil }.min() ?? 0
        maxRow = max(0, layout.textRows - 1)
      } else if !members.stickers.isEmpty {
        band = .sticker
        preferredRow = members.stickers.compactMap { stRows.indices.contains($0) ? stRows[$0] : nil }.min() ?? 0
        maxRow = max(0, layout.stickerRows - 1)
      } else {
        band = .audio
        preferredRow = members.tracks.compactMap { trRows.indices.contains($0) ? trRows[$0] : nil }.min() ?? 0
        maxRow = max(0, layout.audioRows - 1)
      }

      var row = min(maxRow, max(0, preferredRow))
      if band != .main {
        var bandRows = usedSpans[band] ?? [:]
        while row < maxRow,
              (bandRows[row] ?? []).contains(where: { members.from < $0.1 - 0.01 && members.to > $0.0 + 0.01 }) {
          row += 1
        }
        bandRows[row, default: []].append((members.from, members.to))
        usedSpans[band] = bandRows
      }

      let x = model.stripX(at: members.from)
      let w = max(48, CGFloat(members.duration * model.pps))
      let y: CGFloat
      let h: CGFloat
      switch band {
      case .main: y = layout.clipsTop; h = layout.mainClipHeight
      case .overlay: y = layout.overlayRowY(row); h = layout.overlayBlockHeight(for: row)
      case .text: y = layout.textRowY(row); h = DesktopTrackLayout.compactBlockHeight
      case .sticker: y = layout.stickerRowY(row); h = DesktopTrackLayout.compactBlockHeight
      case .audio: y = layout.audioRowY(row); h = layout.audioBlockHeight
      }
      out.append((comp, members, CGRect(x: x, y: y, width: w, height: h)))
    }
    return out
  }

  private func finishDrag() {
    magnetHintShown = false
    guard dragging else { return }
    dragging = false
    MacCursor.set(.arrow)
    model.endCompoundClipDrag()
  }

  var body: some View {
    let locked = model.isCompoundLocked(compound)
    let canDrag = !locked && (members.pieces.isEmpty || !model.mainTrackMagnet)
    ZStack(alignment: .leading) {
      RoundedRectangle(cornerRadius: 5)
        .fill(LinearGradient(colors: [Self.topColor, Self.bottomColor], startPoint: .top, endPoint: .bottom))

      HStack(spacing: 5) {
        Image(systemName: "square.stack.3d.up.fill")
          .font(.system(size: height >= 42 ? 11 : 9.5, weight: .semibold))
          .foregroundStyle(Self.accentColor)
        VStack(alignment: .leading, spacing: 1) {
          Text(compound.name)
            .font(.system(size: height >= 42 ? 10.5 : 9.5, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
          if height >= 38 {
            Text("\(members.layerCount) layer\(members.layerCount == 1 ? "" : "s") · \(TimelineEditor.clock(members.duration))")
              .font(.system(size: 8.5, weight: .medium).monospacedDigit())
              .foregroundStyle(Color.white.opacity(0.72))
              .lineLimit(1)
          }
        }
        Spacer(minLength: 2)
        if width >= 110 && height < 38 {
          Text("\(members.layerCount)L")
            .font(.system(size: 8.5, weight: .semibold).monospacedDigit())
            .foregroundStyle(Self.accentColor)
            .padding(.horizontal, 4).padding(.vertical, 1)
            .background(Color.black.opacity(0.32), in: Capsule())
        }
      }
      .padding(.horizontal, 7)
    }
    .frame(width: width, height: height)
    .overlay(
      RoundedRectangle(cornerRadius: 5)
        .strokeBorder(selected ? .white : Self.accentColor.opacity(0.65), lineWidth: selected ? 2 : 1)
    )
    .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
    .contentShape(Rectangle())
    .macCursor(.closedHand, active: dragging)
    .onTapGesture(count: 2) {
      model.enterCompoundClip(compound.id)
    }
    .onTapGesture {
      model.selectCompoundClip(compound.id)
    }
    .gesture(
      DragGesture(minimumDistance: 4, coordinateSpace: .named("strip"))
        .updating($gestureActive) { _, state, _ in state = true }
        .onChanged { g in
          guard !locked else { return }
          if !canDrag {
            if !magnetHintShown {
              magnetHintShown = true
              model.show("Turn Main Track Magnet off to drag main-track compounds freely", for: 1.8)
            }
            return
          }
          if !dragging {
            dragging = true
            model.selectCompoundClip(compound.id)
            MacCursor.set(.closedHand)
          }
          model.dragCompoundClip(compound.id, by: Double(g.translation.width) / max(1, model.pps))
        }
        .onEnded { _ in finishDrag() }
    )
    .contextMenu {
      Button("Open Compound Clip") { model.enterCompoundClip(compound.id) }
      if !locked {
        Button("Rename…") { model.onRequestRenameCompound?(compound.id) }
        Button("Duplicate") { model.duplicateCompoundClip(compound.id) }
        Divider()
        Button("Ungroup Compound Clip (⇧⌥G)") { model.ungroupCompoundClip(compound.id) }
        Divider()
        Button("Delete Compound Clip", role: .destructive) { model.deleteCompoundClip(compound.id) }
      } else {
        Divider()
        Text("Compound contains locked tracks")
      }
    }
    .onChange(of: gestureActive) { _, active in if !active { finishDrag() } }
    .onDisappear { finishDrag() }
    .help("Double-click to edit inside \(compound.name)")
  }
}

/// Breadcrumb bar mounted directly above the desktop timeline canvas while stepped inside a Compound Clip.
struct MacCompoundBreadcrumbBar: View {
  let compoundName: String
  let layerCount: Int
  let onBack: () -> Void
  let onUngroup: () -> Void

  private static let accent = Color(red: 0.64, green: 0.56, blue: 1.0)

  var body: some View {
    HStack(spacing: 8) {
      Button(action: onBack) {
        HStack(spacing: 4) {
          Image(systemName: "chevron.left")
            .font(.system(size: 10, weight: .semibold))
          Text("Main Timeline")
            .font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(MacTheme.textPrimary)
        .padding(.horizontal, 8).frame(height: 21)
        .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 4.5))
      }
      .buttonStyle(.plain)

      Image(systemName: "chevron.right")
        .font(.system(size: 9, weight: .semibold))
        .foregroundStyle(MacTheme.textMuted)

      HStack(spacing: 5) {
        Image(systemName: "square.stack.3d.up.fill")
          .font(.system(size: 10.5, weight: .semibold))
          .foregroundStyle(Self.accent)
        Text(compoundName)
          .font(.system(size: 11.5, weight: .semibold))
          .foregroundStyle(.white)
          .lineLimit(1)
        Text("· \(layerCount) layer\(layerCount == 1 ? "" : "s")")
          .font(.system(size: 10, weight: .medium))
          .foregroundStyle(Self.accent.opacity(0.9))
      }

      Spacer(minLength: 8)

      Button(action: onUngroup) {
        Text("Ungroup (⇧⌥G)")
          .font(.system(size: 10.5, weight: .medium))
          .foregroundStyle(MacTheme.textSecondary)
          .padding(.horizontal, 8).frame(height: 21)
          .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 4.5))
      }
      .buttonStyle(.plain)

      Button(action: onBack) {
        Text("Done")
          .font(.system(size: 10.5, weight: .semibold))
          .foregroundStyle(.white)
          .padding(.horizontal, 10).frame(height: 21)
          .background(Self.accent.opacity(0.85), in: RoundedRectangle(cornerRadius: 4.5))
      }
      .buttonStyle(.plain)
    }
    .padding(.horizontal, 10)
    .frame(height: 28)
    .background(Color(red: 0.16, green: 0.14, blue: 0.26))
    .overlay(alignment: .bottom) { Rectangle().fill(Self.accent.opacity(0.4)).frame(height: 1) }
  }
}
