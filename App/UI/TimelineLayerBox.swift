// The move, size and turn gesture and the box round a selected layer, shared by the cover's layers and the timeline's
// texts. A drag moves a layer anywhere, a pinch on the trackpad sizes it, two fingers turn it, all at once and live, one
// undo step when the gesture ends. The box is a thin white outline turned with the layer, with round black buttons at its
// corners; the bottom right one turns and sizes it with a drag.
import SwiftUI
import VideoAgentCore

/// Where a layer sits on its editor's canvas.
struct LayerPlace: Equatable {
  /// Its middle, as a share of the canvas.
  var x: Double, y: Double
  /// The editor's own measure: a cover layer's share of the width, a text's font size.
  var size: Double
  /// Degrees, clockwise.
  var rotate: Double

  /// An angle in −180…180.
  static func tidy(_ degrees: Double) -> Double {
    var a = degrees.truncatingRemainder(dividingBy: 360)
    if a > 180 { a -= 360 } else if a < -180 { a += 360 }
    return a
  }
}

/// Which part of a gesture moved a layer.
enum LayerPart { case move, size, turn }

/// What a desktop inspector row sets on every selected upper-track clip, whatever the lead already has (a typed Scale
/// the lead is already at still sizes the others).
enum LayerField { case x, y, size, rotate }

/// What the gesture and the box ask of an editor.
@MainActor protocol LayerEditor: AnyObject {
  func layerPlace(_ id: String) -> LayerPlace?
  /// The layer as the gesture moves it, live.
  func setLayerPlace(_ id: String, _ place: LayerPlace, part: LayerPart)
  func beginLayerGesture()
  /// The gesture ended: one undo step, named for what it did most (Move, Size or Turn).
  func endLayerGesture(_ name: String)
}

/// The coordinate space the gesture and the box share: the canvas.
enum LayerCanvas { static let space = "layer.canvas" }

/// A drag moves the layer, a pinch on the trackpad sizes it, two fingers turn it.
struct LayerFingers: ViewModifier {
  let editor: any LayerEditor
  let id: String
  let canvas: CGSize
  var on = true
  /// How far a drag goes before it's a move (a click that drifts a little stays a click).
  var minimumDistance: CGFloat = 2
  /// Alongside the gestures of what's under the pointer (on a view that holds others: their taps still work), rather
  /// than before them.
  var simultaneous = false
  /// A gesture began on the layer, or the last one ended.
  var touching: (Bool) -> Void = { _ in }
  /// The parts going (move, size, turn), each with the layer as it was when that part began, so a finger lifted and put
  /// back mid-gesture doesn't make it jump; and the parts it's had.
  @State private var parts: [String: LayerPlace] = [:]
  @State private var used: Set<String> = []
  /// The layer the parts going began on.
  @State private var owner: String?
  /// Track each simultaneous gesture with `@GestureState` so SwiftUI system cancellations (notifications,
  /// the app going inactive) reliably clear `parts` and `layerGestureActive` even when `.onEnded` never fires.
  @GestureState private var dragging = false
  @GestureState private var pinching = false
  @GestureState private var twisting = false

  func body(content: Content) -> some View {
    Group {
      if simultaneous { content.simultaneousGesture(on ? gesture : nil) } else { content.highPriorityGesture(on ? gesture : nil) }
    }
    // turned off, or another layer picked, while the gesture is going: the step ends there (the rest of the gesture
    // moves nothing)
    // (turned off, no more of it comes: nothing's left waiting for it)
    .onChange(of: on) { _, now in if !now { abandon(); owner = nil } }
    .onChange(of: id) { _, _ in abandon() }
    .onChange(of: dragging) { _, active in if !active && parts["Move"] != nil { ended("Move") } }
    .onChange(of: pinching) { _, active in if !active && parts["Size"] != nil { ended("Size") } }
    .onChange(of: twisting) { _, active in if !active && parts["Turn"] != nil { ended("Turn") } }
    .onDisappear { abandon(); owner = nil }
  }

  private var gesture: some Gesture {
    let drag = DragGesture(minimumDistance: minimumDistance, coordinateSpace: .named(LayerCanvas.space))
      .updating($dragging) { _, state, _ in state = true }
      .onChanged { v in
        guard let base = began("Move"), var p = editor.layerPlace(id) else { return }
        p.x = base.x + v.translation.width / max(1, canvas.width)
        p.y = base.y + v.translation.height / max(1, canvas.height)
        editor.setLayerPlace(id, p, part: .move)
      }
      .onEnded { _ in ended("Move") }
    let pinch = MagnifyGesture()
      .updating($pinching) { _, state, _ in state = true }
      .onChanged { v in
        guard let base = began("Size"), var p = editor.layerPlace(id) else { return }
        p.size = base.size * v.magnification
        editor.setLayerPlace(id, p, part: .size)
      }
      .onEnded { _ in ended("Size") }
    let twist = RotateGesture()
      .updating($twisting) { _, state, _ in state = true }
      .onChanged { v in
        guard let base = began("Turn"), var p = editor.layerPlace(id) else { return }
        p.rotate = LayerPlace.tidy(TurnCatch.caught(LayerPlace.tidy(base.rotate + v.rotation.degrees)))   // (catches straight)
        editor.setLayerPlace(id, p, part: .turn)
      }
      .onEnded { _ in ended("Turn") }
    return SimultaneousGesture(SimultaneousGesture(drag, pinch), twist)
  }

  /// The layer as it was when this part of the gesture began (nil: the gesture began on another layer).
  private func began(_ part: String) -> LayerPlace? {
    if owner != nil, owner != id { return nil }
    if let base = parts[part] { return base }
    guard let now = editor.layerPlace(id) else { return nil }
    if parts.isEmpty { editor.beginLayerGesture(); touching(true); owner = id }
    parts[part] = now
    used.insert(part)
    return now
  }

  /// A part ended: once they all have, one step.
  private func ended(_ part: String) {
    guard parts.removeValue(forKey: part) != nil else { if parts.isEmpty { owner = nil }; return }
    guard parts.isEmpty else { return }
    touching(false)
    editor.endLayerGesture(used.contains("Size") ? "Size" : used.contains("Turn") ? "Turn" : "Move")
    used = []
    owner = nil
  }

  /// The gesture let go of mid-way: the step it made so far, ended.
  private func abandon() {
    guard !parts.isEmpty else { return }
    parts = [:]
    touching(false)
    editor.endLayerGesture(used.contains("Size") ? "Size" : used.contains("Turn") ? "Turn" : "Move")
    used = []
    // (owner stays until the gesture ends, so the rest of this gesture moves nothing)
  }
}

/// The selected layer's outline and its corner buttons, turned with it.
struct LayerBox: View {
  /// A corner's button.
  struct Corner {
    let icon: String, label: String, id: String
    let action: () -> Void
  }
  let editor: any LayerEditor
  let id: String
  /// Its middle and turn on the canvas, and the outline's size (points).
  let center: CGPoint
  let turn: Double
  let size: CGSize
  let canvas: CGSize
  /// The accessibility identifiers' start ("cover.box.").
  let idPrefix: String
  var topLeft: Corner?
  var topRight: Corner?
  var bottomLeft: Corner?
  /// The bottom right corner, which turns and sizes it.
  var handle = true
  var outline = true
  /// The corner buttons (the cover's hide while a gesture is going).
  var buttons = true
  /// On Mac Desktop, draw crisp 9pt white circular corner handles on all four corners (draggable to scale/turn)
  /// instead of bulky 24pt dark buttons covering the frame.
  var desktopHandles = false
  @State private var from: LayerPlace?
  /// The corner-handle drag started straight and has not yet intentionally twisted past the breakout deadzone.
  @State private var holdStraight = false
  @GestureState private var handleDragging = false

  var body: some View {
    let w = size.width, h = size.height, a = turn * .pi / 180
    let pad: CGFloat = desktopHandles ? 0 : 6
    let at = { (dx: CGFloat, dy: CGFloat) -> CGPoint in
      CGPoint(x: center.x + dx * cos(a) - dy * sin(a), y: center.y + dx * sin(a) + dy * cos(a))
    }
    if outline {
      Rectangle().strokeBorder(.white, lineWidth: 1)
        .frame(width: w + pad * 2, height: h + pad * 2)
        .rotationEffect(.degrees(turn))
        .position(center)
        .mask(alignment: .topLeading) {
          Rectangle().frame(width: canvas.width + 600, height: canvas.height).offset(x: -300, y: 0)
        }
        .allowsHitTesting(false)
    }
    if buttons {
      let tl = at(-w / 2 - pad, -h / 2 - pad)
      let tr = at(w / 2 + pad, -h / 2 - pad)
      let bl = at(-w / 2 - pad, h / 2 + pad)
      let br = at(w / 2 + pad, h / 2 + pad)
      if desktopHandles && handle {
        let corners: [(suffix: String, point: CGPoint)] = [
          ("turn.tl", tl), ("turn.tr", tr), ("turn.bl", bl), ("turn", br)
        ]
        Group {
          ForEach(corners, id: \.suffix) { corner in
            if nearCanvas(corner.point) {
              let placed = safePoint(corner.point)
              desktopCornerHandle(idSuffix: corner.suffix).position(placed)
            }
          }
        }
        .onChange(of: handleDragging) { _, active in if !active { finishHandle() } }
        .onChange(of: id) { _, _ in finishHandle() }
        .onDisappear { finishHandle() }
      } else {
        if let c = topLeft, nearCanvas(tl) { button(c, at: tl) }
        if let c = topRight, nearCanvas(tr) { button(c, at: tr) }
        if let c = bottomLeft, nearCanvas(bl) { button(c, at: bl) }
        if handle {
          if nearCanvas(br) {
            let placed = safePoint(br)
            handleView.scaleEffect(placed == br ? scale(br) : 1).position(placed)
          }
        }
      }
    }
  }

  /// Whether a corner sits on or near the preview canvas; corners far off-canvas on zoomed layers stay hidden so they
  /// never float down onto the Play bar, Timeline, or bottom toolbar.
  private func nearCanvas(_ p: CGPoint) -> Bool {
    p.x > -24 && p.x < canvas.width + 24 && p.y > -24 && p.y < canvas.height + 24
  }

  private func scale(_ p: CGPoint) -> CGFloat {
    p.x < 0 || p.y < 0 || p.x > canvas.width || p.y > canvas.height ? 0.65 : 1
  }

  /// Nudge corner buttons and the turn-and-size handle that sit near any preview edge (e.g. a full-frame or
  /// bottom-corner overlay's topLeft/bottomRight at y = -6 / height + 6, or a 16:9 wide overlay's left/right corners at
  /// x = -6 / width + 6, where the screen edges, top bar, or Play/Keyframe bar would otherwise clip or collide with
  /// them), leaving far-off-canvas corners alone so dragged-off layers don't stack their corners on one point.
  private func safePoint(_ p: CGPoint) -> CGPoint { Self.safePoint(p, in: canvas) }

  static func safePoint(_ p: CGPoint, in canvas: CGSize) -> CGPoint {
    let inset: CGFloat = 14
    guard canvas.width >= inset * 2, canvas.height >= inset * 2,
          p.x > -24, p.x < canvas.width + 24,
          p.y > -24, p.y < canvas.height + 24 else { return p }
    let x = max(inset, min(canvas.width - inset, p.x))
    let y = max(inset, min(canvas.height - inset, p.y))
    return CGPoint(x: x, y: y)
  }

  private func button(_ c: Corner, at p: CGPoint) -> some View {
    let placed = safePoint(p)
    return Button(action: c.action) {
      Image(systemName: c.icon).font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
        .frame(width: 24, height: 24).background(Color(white: 0.15), in: Circle())
        .frame(width: 40, height: 40).contentShape(Circle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(c.label)
    .accessibilityIdentifier(idPrefix + c.id)
    .scaleEffect(placed == p ? scale(p) : 1)
    .position(placed)
  }

  private func finishHandle() {
    guard from != nil else { return }
    from = nil; holdStraight = false
    editor.endLayerGesture("Turn")
  }

  /// Clean 9pt white desktop corner handle (shares the exact same drag-to-scale/rotate gesture as `handleView`).
  private func desktopCornerHandle(idSuffix: String) -> some View {
    let dotSize: CGFloat = 9
    let hitSize: CGFloat = 24
    return Circle()
      .fill(.white)
      .overlay(Circle().strokeBorder(Color.black.opacity(0.45), lineWidth: 1))
      .frame(width: dotSize, height: dotSize)
      .shadow(color: .black.opacity(0.35), radius: 1.5, y: 0.5)
      .frame(width: hitSize, height: hitSize).contentShape(Circle())
      .highPriorityGesture(scaleRotateGesture)
      .accessibilityElement()
      .accessibilityLabel("Turn and size")
      .accessibilityIdentifier(idPrefix + idSuffix)
      .accessibilityAdjustableAction { d in
        guard var p = editor.layerPlace(id) else { return }
        editor.beginLayerGesture()
        p.size *= d == .increment ? 1.1 : 1 / 1.1
        editor.setLayerPlace(id, p, part: .size)
        editor.endLayerGesture("Size")
      }
  }

  /// The corner that turns and sizes the layer: dragged round its middle.
  private var handleView: some View {
    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
      .frame(width: 24, height: 24).background(Color(white: 0.15), in: Circle())
      .frame(width: 40, height: 40).contentShape(Circle())
      .highPriorityGesture(scaleRotateGesture)
      .onChange(of: handleDragging) { _, active in if !active { finishHandle() } }
      .onChange(of: id) { _, _ in finishHandle() }
      .onDisappear { finishHandle() }
      .accessibilityElement()
      .accessibilityLabel("Turn and size")
      .accessibilityIdentifier(idPrefix + "turn")
      .accessibilityAdjustableAction { d in
        guard var p = editor.layerPlace(id) else { return }
        editor.beginLayerGesture()
        p.size *= d == .increment ? 1.1 : 1 / 1.1
        editor.setLayerPlace(id, p, part: .size)
        editor.endLayerGesture("Size")
      }
  }

  private var scaleRotateGesture: some Gesture {
    DragGesture(minimumDistance: 1, coordinateSpace: .named(LayerCanvas.space))
      .updating($handleDragging) { _, state, _ in state = true }
      .onChanged { v in
        // (a layer already straight starts caught: sizing it alone gives no tick, and holds straight through small
        // diagonal drift up to 5° so scaling text or overlays with the corner handle doesn't accidentally tilt them)
        if from == nil {
          editor.beginLayerGesture(); from = editor.layerPlace(id)
          holdStraight = from.map { TurnCatch.isCaught($0.rotate) } ?? false
        }
        guard let base = from else { return }
        let start = CGPoint(x: v.startLocation.x - center.x, y: v.startLocation.y - center.y)
        let now = CGPoint(x: v.location.x - center.x, y: v.location.y - center.y)
        let d0 = max(1, hypot(start.x, start.y)), d = hypot(now.x, now.y)
        let turned = LayerPlace.tidy((atan2(now.y, now.x) - atan2(start.y, start.x)) * 180 / .pi)
        var p = base
        p.size = base.size * d / d0
        let snapped = LayerPlace.tidy(TurnCatch.caught(base.rotate))
        if holdStraight && abs(LayerPlace.tidy(base.rotate + turned - snapped)) < 5 {
          p.rotate = snapped
        } else {
          holdStraight = false
          // a turn near a right angle catches on it: a picture stretched to fill ends straight
          p.rotate = LayerPlace.tidy(TurnCatch.caught(LayerPlace.tidy(base.rotate + turned)))
        }
        editor.setLayerPlace(id, p, part: .turn)
      }
      .onEnded { _ in finishHandle() }
  }
}
