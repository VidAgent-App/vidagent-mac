// Draw: from Text's menu a panel takes the timeline's place, with Basic's brushes and the colour row, or Pattern's, which
// carry their own colours; the words Size and Opacity over one slider (a click on a word switches it), a pencil and an
// eraser, and a ✓ that leaves the drawing on a lane for 3 s from the playhead. Undo and redo work inside the drawing, a
// stroke at a time. The strokes are drawn by DrawPainter, in the preview and the export alike.
import SwiftUI
import AVFoundation
import VideoAgentCore

/// A drawing while it's being made: its strokes, the one being drawn, and the panel's choices.
@MainActor @Observable
final class DrawSession {
  enum Tab: Hashable { case basic, pattern }
  enum Control: Hashable { case size, hardness, opacity }
  static let sizes: ClosedRange<Double> = 0.005...0.2

  private(set) var strokes: [DrawStroke] = [] { didSet { strokesChanged?() } }
  /// Told when a stroke is added, undone or redone (the editor keeps its draft).
  @ObservationIgnored var strokesChanged: (() -> Void)?
  private var undone: [DrawStroke] = []
  private(set) var live: DrawStroke?
  /// The finished strokes as a picture, so only the one being drawn is painted as it moves.
  private(set) var picture: CGImage?

  var tab = Tab.basic
  var control = Control.size
  var color = "#ffffff"
  var opacity = 1.0
  /// Basic's Hardness, 0 (soft) to 100 (hard, each brush's own edge).
  var hardness = 100.0
  var erasing = false
  private(set) var basicBrush = "round"
  private(set) var patternBrush = DrawPainter.patterns[0].id
  private var chosenSizes: [String: Double] = [:]
  private var eraserSize = 0.05
  private var canvas = CGSize.zero
  private var strokeSeed = 1

  var brush: String { tab == .basic ? basicBrush : patternBrush }
  var brushes: [DrawPainter.Brush] { tab == .basic ? DrawPainter.basic : DrawPainter.patterns }
  var canRedo: Bool { !undone.isEmpty }

  func pick(_ id: String) {
    if tab == .basic { basicBrush = id } else { patternBrush = id }
    erasing = false
  }

  /// What the slider moves: the eraser's size, or the brush's (each keeps its own, starting where the brush does).
  var size: Double {
    get { erasing ? eraserSize : chosenSizes[brush] ?? (DrawPainter.basic + DrawPainter.patterns).first { $0.id == brush }?.size ?? 0.02 }
    set { if erasing { eraserSize = newValue } else { chosenSizes[brush] = newValue } }
  }

  /// Where the pointer hovers over the canvas (the brush's ring shows there before a stroke begins).
  var hover: CGPoint? = nil

  /// The pointer pressed or dragged at `p` on a canvas of `area`: the stroke begins there, or goes on to there.
  func touch(_ p: CGPoint, in area: CGSize) {
    guard area.width > 0, area.height > 0 else { return }
    canvas = area
    let at = CGPoint(x: min(area.width, max(0, p.x)), y: min(area.height, max(0, p.y)))
    let x = Self.share(at.x / area.width), y = Self.share(at.y / area.height)
    guard var s = live else {
      live = DrawStroke(brush: erasing ? DrawPainter.erase : brush, color: erasing || DrawPainter.isPattern(brush) ? nil : color, size: size,
                        opacity: erasing || opacity >= 0.995 ? nil : opacity, seed: strokeSeed, points: [x, y],
                        hardness: erasing || DrawPainter.isPattern(brush) || hardness >= 99.5 ? nil : (hardness * 10).rounded() / 10)
      strokeSeed += 1
      return
    }
    // a point every few screen points is plenty
    if s.points.count >= 2, hypot((x - s.points[s.points.count - 2]) * area.width, (y - s.points[s.points.count - 1]) * area.height) < 3 { return }
    s.points += [x, y]
    live = s
  }

  func lift() {
    guard let s = live else { return }
    live = nil
    strokes.append(s)
    undone = []
    repaint()
  }

  func undo() {
    guard let s = strokes.popLast() else { return }
    undone.append(s)
    repaint()
  }

  func redo() {
    guard let s = undone.popLast() else { return }
    strokes.append(s)
    repaint()
  }

  private func repaint() {
    guard !strokes.isEmpty else { picture = nil; return }
    let rawW = max(1, canvas.width * 3), rawH = max(1, canvas.height * 3)
    let cap: CGFloat = 1800
    let scale = min(1, cap / max(rawW, rawH))
    picture = DrawPainter.image(strokes, width: max(1, Int((rawW * scale).rounded())), height: max(1, Int((rawH * scale).rounded())))
  }

  private static func share(_ v: Double) -> Double { (v * 10000).rounded() / 10000 }
}

/// Over the preview while the panel's open: the drawing so far and the stroke being drawn.
struct DrawCanvas: View {
  let session: DrawSession

  var body: some View {
    GeometryReader { g in
      ZStack {
        DrawStrokes(session: session)
          .contentShape(Rectangle())
          .gesture(
            DragGesture(minimumDistance: 0)
              .onChanged { session.touch($0.location, in: g.size) }
              .onEnded { _ in session.lift() }
          )
        if let hover = session.hover, session.live == nil {
          let ring = max(6, session.size * g.size.width)
          Circle()
            .strokeBorder(session.erasing ? Color.white : VA.gold, lineWidth: 1.5)
            .frame(width: ring, height: ring)
            .position(hover)
            .allowsHitTesting(false)
        }
      }
      .onContinuousHover { phase in
        switch phase {
        case .active(let pt): session.hover = pt
        case .ended: session.hover = nil
        }
      }
    }
    .accessibilityElement()
    .accessibilityLabel("Drawing")
    .accessibilityValue("\(session.strokes.count) strokes")
    .accessibilityAddTraits(.allowsDirectInteraction)
    .accessibilityIdentifier("timeline.drawCanvas")
  }
}

private struct DrawStrokes: View {
  let session: DrawSession

  var body: some View {
    Canvas { ctx, size in
      if let p = session.picture { ctx.draw(Image(decorative: p, scale: 1), in: CGRect(origin: .zero, size: size)) }
      if let s = session.live { ctx.withCGContext { DrawPainter.paint(s, in: $0, size: size) } }
    }
    .allowsHitTesting(false)
  }
}

/// A finished drawing's picture, made once.
struct DrawingImage: View {
  let strokes: [DrawStroke]
  let aspect: Double
  /// Kept for next time: false for a drawing drawing itself on, whose strokes change every frame.
  var keep = true
  @State private var image: CGImage?
  nonisolated(unsafe) private static let cache = NSCache<NSNumber, CGImageBox>()
  private final class CGImageBox { let image: CGImage; init(_ i: CGImage) { image = i } }

  var body: some View {
    let key = strokes.hashValue
    ZStack { if let image { Image(decorative: image, scale: 1).resizable() } }
      .task(id: key) {
        if keep, let hit = Self.cache.object(forKey: key as NSNumber) { image = hit.image; return }
        let strokes = strokes, aspect = aspect
        // at most 1200 on the longer side, however thin the drawing is
        let side = 1200.0, width = aspect >= 1 ? side : max(1, side * aspect), height = aspect >= 1 ? max(1, side / aspect) : side
        let made = await Task.detached(priority: .userInitiated) { DrawPainter.image(strokes, width: Int(width), height: Int(height)) }.value
        if keep, let made { Self.cache.setObject(CGImageBox(made), forKey: key as NSNumber) }
        guard !Task.isCancelled else { return }          // a later frame's strokes asked since: theirs shows, not this
        image = made
      }
  }
}

/// The panel in the timeline's place: Basic and Pattern with the ✓, the brushes, the colours (Basic's), Size and Opacity with
/// a pencil and an eraser, and the one slider.
struct DrawPanel: View {
  let session: DrawSession
  /// The eyedropper: gives the colour picked from the picture to its closure.
  let eyedrop: (@escaping (String) -> Void) -> Void
  let done: () -> Void

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 22) {
        tab("Basic", .basic)
        tab("Pattern", .pattern)
        Spacer()
      }
      .padding(.leading, 16).padding(.trailing, 6)
      Rectangle().fill(VA.line).frame(height: 1)
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 8) { ForEach(session.brushes) { tile($0) } }.padding(.horizontal, 12)
      }
      .padding(.vertical, 12)
      if session.tab == .basic {
        TextColorRow(current: session.color, eyedrop: { eyedrop { session.color = $0; session.erasing = false } },
                     pick: { session.color = $0; session.erasing = false }, idPrefix: "timeline.drawColor.")
          .padding(.bottom, 10)
      }
      Rectangle().fill(VA.line).frame(height: 1).padding(.horizontal, 16)
      HStack(spacing: 18) {
        word("Size", .size)
        if session.tab == .basic { word("Hardness", .hardness) }       // Basic's three words; Pattern has two
        word("Opacity", .opacity)
        Spacer()
        HStack(spacing: 0) {
          tool("pencil", "Pencil", "timeline.drawPencil", on: !session.erasing) { session.erasing = false }
          Rectangle().fill(VA.line).frame(width: 1, height: 16)
          tool("eraser", "Eraser", "timeline.drawEraser", on: session.erasing) { session.erasing = true }
        }
        .background(VA.bg, in: RoundedRectangle(cornerRadius: 6))
      }
      .padding(.horizontal, 16).padding(.top, 10)
      slider.padding(.horizontal, 40).padding(.top, 4).padding(.bottom, 8)
      Spacer(minLength: 0)
    }
    .background(VA.card)
  }

  private var slider: some View {
    Group {
      if session.control == .size {
        Slider(value: Binding(get: { session.size }, set: { session.size = $0 }), in: DrawSession.sizes)
          .accessibilityLabel(session.erasing ? "Eraser size" : "Size")
      } else if session.control == .hardness {
        Slider(value: Binding(get: { session.hardness }, set: { session.hardness = $0 }), in: 0...100)
          .accessibilityLabel("Hardness")
          .disabled(session.erasing)
      } else {
        Slider(value: Binding(get: { session.opacity }, set: { session.opacity = $0 }), in: 0.05...1)
          .accessibilityLabel("Opacity")
          .disabled(session.erasing)
      }
    }
    .tint(VA.gold)
    .accessibilityIdentifier("timeline.drawSlider")
  }

  private func tab(_ name: String, _ t: DrawSession.Tab) -> some View {
    let on = session.tab == t
    return Button { session.tab = t; session.erasing = false; if t == .pattern, session.control == .hardness { session.control = .size } } label: {
      Text(name).font(.subheadline.weight(.medium)).foregroundStyle(on ? VA.text : VA.dim).frame(minHeight: 44)
        .overlay(alignment: .bottom) { if on { Rectangle().fill(VA.gold).frame(height: 2) } }
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityIdentifier("timeline.drawTab.\(t == .basic ? "basic" : "pattern")")
  }

  private func word(_ name: String, _ c: DrawSession.Control) -> some View {
    let on = session.control == c
    return Button { session.control = c } label: {
      Text(name).font(.footnote.weight(.medium)).foregroundStyle(on ? VA.gold : VA.dim).frame(minHeight: 36)
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityIdentifier("timeline.draw\(name)")
  }

  private func tool(_ icon: String, _ name: String, _ id: String, on: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: icon).font(.system(size: 15)).foregroundStyle(on ? VA.gold : VA.text).frame(width: 46, height: 36).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(name)
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityIdentifier(id)
  }

  private func tile(_ b: DrawPainter.Brush) -> some View {
    let on = !session.erasing && session.brush == b.id
    return Button { session.pick(b.id) } label: {
      DrawBrushSample(brush: b)
        .frame(width: 58, height: 58)
        .background(VA.bg, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(on ? VA.text : .clear, lineWidth: 2))
    }
    .buttonStyle(.plain)
    .accessibilityLabel(b.name)
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityIdentifier("timeline.drawBrush." + b.id)
  }
}

/// A brush's tile: a scribble in that brush, kept once it's made.
private struct DrawBrushSample: View {
  let brush: DrawPainter.Brush
  @State private var image: CGImage?
  nonisolated(unsafe) private static var made: [String: CGImage] = [:]

  var body: some View {
    ZStack { if let image { Image(decorative: image, scale: 3) } }
      .task(id: brush.id) {
        if let hit = Self.made[brush.id] { image = hit; return }
        var points: [Double] = []
        for k in 0...40 {
          let t = Double(k) / 40
          points += [0.16 + 0.68 * t, 0.5 + 0.26 * sin(t * 9) * (1 - 0.3 * t)]
        }
        let s = DrawStroke(brush: brush.id, color: "#ffffff", size: min(0.13, brush.size * 2.2), seed: 7, points: points)
        guard let pic = DrawPainter.image([s], width: 174, height: 174) else { return }
        Self.made[brush.id] = pic
        image = pic
      }
  }
}
