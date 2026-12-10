// A sticker's (or a drawing's, or a picture of your own on the video's) animations: In, Out and Loop, drawn the same in
// the preview and the saved video. The set is texts' moves, less the type-on, and a bounce; their loops less the glow,
// and a turn, a swing and a jump. An In and an Out share the sticker's length and can't overlap; a Loop plays
// all the while it's on, once round every `dur` seconds. A sticker with none is drawn as it always was.
import Foundation

public enum StickerAnimations {
  /// The animations offered for In and for Out (the same ones), and for Loop.
  public static let moves: [(id: String, name: String)] = [
    ("fade", "Fade"), ("rise", "Rise"), ("drop", "Drop"), ("slide-left", "From left"), ("slide-right", "From right"),
    ("slide-screen-left", "Slide left"), ("slide-screen-right", "Slide right"), ("slide-screen-up", "Slide up"), ("slide-screen-down", "Slide down"),
    ("zoom-in", "Zoom in"), ("zoom-out", "Zoom out"), ("spin", "Spin"), ("blur", "Blur"), ("pop", "Pop"),
    ("bounce-scale", "Bounce in"), ("bounce", "Bounce"), ("wipe", "Wipe"),
  ]
  /// Full-frame edge-to-edge slides: they enter from off screen at full opacity and leave off the opposite edge in the
  /// same direction, so one sticker can push another off screen (e.g. Slide right Out + Slide right In).
  public static let fullSlides: Set<String> = ["slide-screen-left", "slide-screen-right", "slide-screen-up", "slide-screen-down"]
  public static func isFullSlide(_ kind: String?) -> Bool { kind.map { fullSlides.contains($0) } ?? false }
  /// A move's label as shown on the In or Out tab ("Bounce in" becomes "Bounce out" on Out).
  public static func name(_ move: (id: String, name: String), out: Bool) -> String {
    guard out else { return move.name }
    if move.id == "bounce-scale" { return "Bounce out" }
    return move.name
  }
  /// A drawing's own, before those: drawn on stroke by stroke in the order they were drawn, or last first.
  public static let drawingMoves: [(id: String, name: String)] = [("draw", "In order"), ("draw-reverse", "Reverse order")]
  public static let loops: [(id: String, name: String)] = [
    ("beat", "Beat"), ("tremble", "Tremble"), ("flash", "Flash"), ("float", "Float"), ("wobble", "Wobble"),
    ("turn", "Turn"), ("swing", "Swing"), ("jump", "Jump"),
  ]
  /// A new In's or Out's length, a new Loop's time round, and the Loop slider's ends (Fast to Slow).
  public static let defaultDuration = 0.5, defaultCycle = 1.0, fastest = 0.1, slowest = 3.0

  public static func isMove(_ kind: String?) -> Bool { moves.contains { $0.id == kind } || drawingMoves.contains { $0.id == kind } }
  public static func isLoop(_ kind: String?) -> Bool { loops.contains { $0.id == kind } }

  /// How long an In and an Out on a sticker `length` seconds long take: as set, made shorter together (keeping their
  /// shares) when they'd overlap.
  public static func lengths(enter: EditDocument.TextMotion?, exit: EditDocument.TextMotion?, length: Double) -> (enter: Double, exit: Double) {
    let a = isMove(enter?.kind) ? max(0.05, enter?.dur ?? defaultDuration) : 0
    let b = isMove(exit?.kind) ? max(0.05, exit?.dur ?? defaultDuration) : 0
    let room = max(0, length)
    guard a + b > room, a + b > 0 else { return (a, b) }
    return (room * a / (a + b), room * b / (a + b))
  }

  /// A sticker at time `t` (timeline seconds): how it's moved from where it sits, its moves in shares of the frame's
  /// width (dy down); nil while it isn't on screen. `x`, `y`, `size`, `aspect` and `frameAspect` (height / width) let
  /// full-frame slides clear the actual edges of the video frame.
  public static func frame(enter: EditDocument.TextMotion?, exit: EditDocument.TextMotion?, loop: EditDocument.TextMotion?,
                           from: Double, to: Double, at t: Double,
                           x: Double = 0.5, y: Double = 0.5, size: Double = 0.3, aspect: Double = 1,
                           frameAspect: Double = 16.0 / 9.0) -> TextFrame? {
    guard t >= from, t < to else { return nil }
    var f = TextFrame.still
    let (a, b) = lengths(enter: enter, exit: exit, length: to - from)
    if let m = enter, isMove(m.kind), a > 0 {
      apply(m.kind, progress: min(1, (t - from) / a), exit: false, x: x, y: y, size: size, aspect: aspect, frameAspect: frameAspect, to: &f)
    }
    if let m = exit, isMove(m.kind), b > 0 {
      apply(m.kind, progress: min(1, (to - t) / b), exit: true, x: x, y: y, size: size, aspect: aspect, frameAspect: frameAspect, to: &f)
    }
    if let m = loop, isLoop(m.kind) {
      let cycle = min(slowest, max(fastest, m.dur ?? defaultCycle))
      applyLoop(m.kind, turns: (t - from) / cycle + (m.phase ?? 0), to: &f)
    }
    return f
  }
  public static func frame(_ o: EditDocument.Overlay, at t: Double, aspect: Double? = nil, frameAspect: Double = 16.0 / 9.0) -> TextFrame? {
    frame(enter: o.enter, exit: o.exit, loop: o.loop, from: o.from, to: o.to, at: t,
          x: o.x, y: o.y, size: o.size, aspect: aspect ?? o.aspect ?? 1, frameAspect: frameAspect)
  }
  /// Whether it has any animation at all (one without is drawn as stickers always were).
  public static func moves(_ o: EditDocument.Overlay) -> Bool { isMove(o.enter?.kind) || isMove(o.exit?.kind) || isLoop(o.loop?.kind) }

  /// `kind` at `p` (0 hidden … 1 settled), combined into `f`. Moves are a share of the frame's width.
  private static func apply(_ kind: String, progress p: Double, exit: Bool,
                            x: Double, y: Double, size: Double, aspect: Double, frameAspect: Double,
                            to f: inout TextFrame) {
    let p = max(0, min(1, p)), e = 1 - pow(1 - p, 3)             // power3.out, as a text's
    let io = p < 0.5 ? 4 * p * p * p : 1 - pow(-2 * p + 2, 3) / 2 // cubic ease-in-out for lockstep edge-to-edge push slides
    let hw = max(0.02, size) / 2, hh = hw / max(0.05, aspect), fa = max(0.1, frameAspect)
    switch kind {
    case "fade": f.opacity *= e
    case "rise": f.opacity *= e; f.dy += 0.065 * (1 - e)
    case "drop": f.opacity *= e; f.dy -= 0.065 * (1 - e)
    case "slide-left": f.opacity *= e; f.dx -= 0.15 * (1 - e)
    case "slide-right": f.opacity *= e; f.dx += 0.15 * (1 - e)
    case "slide-screen-right":                                   // moves rightward (+x): In from left edge, Out off right edge
      if exit { f.dx += ((1 - x) + hw + 0.02) * (1 - io) } else { f.dx -= (x + hw + 0.02) * (1 - io) }
    case "slide-screen-left":                                    // moves leftward (-x): In from right edge, Out off left edge
      if exit { f.dx -= (x + hw + 0.02) * (1 - io) } else { f.dx += ((1 - x) + hw + 0.02) * (1 - io) }
    case "slide-screen-down":                                    // moves downward (+y): In from top edge, Out off bottom edge
      if exit { f.dy += ((1 - y) * fa + hh + 0.02) * (1 - io) } else { f.dy -= (y * fa + hh + 0.02) * (1 - io) }
    case "slide-screen-up":                                      // moves upward (-y): In from bottom edge, Out off top edge
      if exit { f.dy -= (y * fa + hh + 0.02) * (1 - io) } else { f.dy += ((1 - y) * fa + hh + 0.02) * (1 - io) }
    case "zoom-in": f.opacity *= e; f.scale *= 0.55 + 0.45 * e
    case "zoom-out": f.opacity *= e; f.scale *= 1.55 - 0.55 * e
    case "spin": f.opacity *= e; f.rotate += -120 * (1 - e)
    case "blur": f.opacity *= e; f.blur = max(f.blur, 0.024 * (1 - e))
    case "pop":
      let over = 1 - pow(1 - p, 2) * cos(p * .pi * 2.5)           // overshoots a little, then settles
      f.opacity *= min(1, p * 3); f.scale *= max(0.4, min(1.25, over))
    case "bounce-scale":                                         // elastic scale-spring in from 0 / anticipation pop out to 0
      f.opacity *= min(1, p * 8)
      if exit {
        let u = 1 - p
        let s = u < 0.3 ? 1 + 0.15 * sin(u / 0.3 * .pi) : max(0.001, 1 - pow((u - 0.3) / 0.7, 2))
        f.scale *= s
      } else {
        let s = p <= 0 ? 0.001 : max(0.001, 1 - (1 - p) * exp(-3.5 * p) * cos(p * .pi * 2.5))
        f.scale *= s
      }
    case "bounce":                                               // falls in from above and bounces twice
      let drop = p < 0.55 ? 1 - pow(p / 0.55, 2) : p < 0.8 ? 0.18 * sin((p - 0.55) / 0.25 * .pi) : 0.06 * sin((p - 0.8) / 0.2 * .pi)
      f.opacity *= min(1, p * 4); f.dy -= 0.12 * drop
    case "wipe": f.reveal = min(f.reveal, e)
    case "draw", "draw-reverse":                                 // at an even pace, as a hand writes (a picture has no strokes: it shows whole)
      if p < 1, p <= (f.drawn ?? 1) { f.drawn = p; f.drawnReversed = kind == "draw-reverse" }
    default: break
    }
  }

  /// `kind` `turns` times round (a whole number of turns is where it began), combined into `f`.
  private static func applyLoop(_ kind: String, turns s: Double, to f: inout TextFrame) {
    let a = s * 2 * .pi
    switch kind {
    case "beat": f.scale *= 1 + 0.08 * max(0, sin(a))
    case "tremble": f.dx += sin(a * 9) * 0.003; f.dy += cos(a * 7) * 0.003
    case "flash": f.opacity *= 0.45 + 0.55 * abs(cos(a / 2))
    case "float": f.dy += sin(a) * 0.015
    case "wobble": f.rotate += sin(a) * 6
    case "turn": f.rotate += s.truncatingRemainder(dividingBy: 1) * 360
    case "swing": f.rotate += sin(a) * 15
    case "jump": f.dy -= 0.04 * abs(sin(a / 2))
    default: break
    }
  }
}
