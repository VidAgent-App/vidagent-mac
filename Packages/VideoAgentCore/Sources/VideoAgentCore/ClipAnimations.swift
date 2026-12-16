// Built-in clip entrance, exit, and camera-motion animations.
// Additional named presets and combo curves may be registered via CoreExtensions.
import Foundation
import CoreImage

public extension EditDocument {
  struct ClipMotion: Codable, Sendable, Equatable {
    public var kind: String
    public var dur: Double
    public init(kind: String, dur: Double = ClipAnimations.defaultDuration) { self.kind = kind; self.dur = dur }
  }
}

public enum ClipAnimations {
  public struct Move: Identifiable, Sendable {
    public let id: String; public let name: String; public let words: [String]
    public init(id: String, name: String, words: [String] = []) { self.id = id; self.name = name; self.words = words }
    public var searchItem: LibrarySearch.Item { .init(name: name, words: words) }
  }

  public static let moves: [Move] = [
    .init(id: "fade", name: "Fade", words: ["dissolve", "fade in", "fade out", "opacity", "soft", "appear"]),
    .init(id: "slide-left", name: "Slide left", words: ["swipe", "move", "push", "from the right"]),
    .init(id: "slide-right", name: "Slide right", words: ["swipe", "move", "push", "from the left"]),
    .init(id: "slide-up", name: "Slide up", words: ["swipe", "move", "rise", "from below"]),
    .init(id: "slide-down", name: "Slide down", words: ["swipe", "move", "from above"]),
    .init(id: "zoom-in", name: "Zoom in", words: ["grow", "scale up", "enlarge", "close in"]),
    .init(id: "zoom-out", name: "Zoom out", words: ["shrink", "scale down", "pull back"]),
    .init(id: "pop", name: "Pop", words: ["bounce", "spring", "pop up", "appear", "scale"]),
    .init(id: "spin", name: "Spin", words: ["rotate", "turn", "twist", "roll", "twirl"]),
    .init(id: "swing", name: "Swing", words: ["rotate", "tilt", "pendulum", "sway"]),
    .init(id: "flip", name: "Flip", words: ["turn over", "3d", "card", "mirror"]),
    .init(id: "drop", name: "Drop", words: ["fall", "bounce", "gravity", "land", "from above"]),
  ]
  public static let defaultDuration = 0.5

  public struct Preset: Identifiable, Sendable {
    public let id: String; public let name: String; public let length: Double; public let category: String
    public let words: [String]
    public init(id: String, name: String, length: Double, category: String, words: [String] = []) {
      self.id = id; self.name = name; self.length = length; self.category = category; self.words = words
    }
    public var searchItem: LibrarySearch.Item { .init(name: name, category: category, words: words) }
  }

  public static var presets: [Preset] {
    VideoEffects.all.compactMap { t in
      guard let length = t.length, t.hidden != true, t.pack != true else { return nil }
      return Preset(id: t.id, name: t.name, length: length, category: t.category, words: t.words ?? [])
    }
  }
  public static func isPreset(_ kind: String?) -> Bool {
    guard let kind else { return false }
    return presets.contains { $0.id == kind }
  }
  public static func preset(_ kind: String) -> Preset? { presets.first { $0.id == kind } }

  public struct Combo: Identifiable, Sendable {
    public let id: String; public let name: String; public let category: String
    public let words: [String]
    public init(id: String, name: String, category: String, words: [String] = []) {
      self.id = id; self.name = name; self.category = category; self.words = words
    }
    public var searchItem: LibrarySearch.Item { .init(name: name, category: category, words: words) }
  }

  public static let builtInCombos: [Combo] = [
    .init(id: "combo-zoom-in", name: "Slow zoom in", category: "Zoom", words: ["push in", "grow", "close in", "creep"]),
    .init(id: "combo-zoom-out", name: "Slow zoom out", category: "Zoom", words: ["pull back", "shrink", "reveal"]),
    .init(id: "combo-zoom-in-out", name: "Zoom in and out", category: "Zoom", words: ["breathe", "pulse", "push in", "pull back"]),
    .init(id: "combo-pulse", name: "Pulse", category: "Zoom", words: ["beat", "breathe", "heartbeat", "throb", "bounce"]),
    .init(id: "combo-drift-left", name: "Drift left", category: "Drift", words: ["pan", "slide", "move", "float"]),
    .init(id: "combo-drift-right", name: "Drift right", category: "Drift", words: ["pan", "slide", "move", "float"]),
    .init(id: "combo-drift-up", name: "Drift up", category: "Drift", words: ["tilt", "rise", "float", "move"]),
    .init(id: "combo-drift-down", name: "Drift down", category: "Drift", words: ["tilt", "sink", "float", "move"]),
    .init(id: "combo-zoom-left", name: "Zoom drifting left", category: "Drift", words: ["pan", "push in", "move"]),
    .init(id: "combo-zoom-right", name: "Zoom drifting right", category: "Drift", words: ["pan", "push in", "move"]),
    .init(id: "combo-swing", name: "Swing", category: "Swing", words: ["rock", "sway", "pendulum", "tilt"]),
    .init(id: "combo-sway", name: "Sway", category: "Swing", words: ["rock", "gentle", "float", "boat"]),
    .init(id: "combo-turn", name: "Slow turn", category: "Swing", words: ["rotate", "tilt", "twist"]),
    .init(id: "combo-handheld", name: "Handheld", category: "Camera", words: ["shaky", "camera shake", "wobble", "camera", "shake"]),
    .init(id: "combo-spin", name: "Spin around", category: "Camera", words: ["rotate", "twirl", "roll", "360", "turn"]),
  ]

  public static var combos: [Combo] { CoreExtensions.clipAnimations.extraCombos + builtInCombos }
  public static func isCombo(_ kind: String?) -> Bool {
    guard let kind else { return false }
    return combos.contains { $0.id == kind }
  }
  public static func isBasic(_ kind: String) -> Bool { CoreExtensions.clipAnimations.isBasic(kind) }
  /// Whether a Combo shows on an upper-track clip, which is drawn from the move alone (its size, place, turn, mirror and
  /// opacity). The built-in ones all do; a registered one says for itself (one that is only light or tiles doesn't).
  public static func movesAnOverlay(_ kind: String) -> Bool {
    isCombo(kind) && (!isBasic(kind) || CoreExtensions.clipAnimations.movesAnOverlay(kind))
  }

  public static func combo(_ kind: String, at elapsed: Double, length: Double) -> State? {
    guard isCombo(kind), length > 0 else { return nil }
    if let extra = CoreExtensions.clipAnimations.basicComboState(kind, elapsed, length) { return extra }
    let t = min(length, max(0, elapsed)), q = t / length
    func beats(_ period: Double) -> Double { q * max(1, (length / period).rounded()) }
    func eased(_ keys: [(Double, Double)]) -> Double {
      guard let first = keys.first else { return 0 }
      if q <= first.0 { return first.1 }
      for i in 1..<keys.count where q <= keys[i].0 {
        let a = keys[i - 1], b = keys[i], f = (q - a.0) / max(1e-9, b.0 - a.0)
        return a.1 + (b.1 - a.1) * LookMath.ease(f, "inOut")
      }
      return keys[keys.count - 1].1
    }
    var s = State()
    switch kind {
    case "combo-zoom-in": s.scale = eased([(0, 1), (1, 1.25)])
    case "combo-zoom-out": s.scale = eased([(0, 1.25), (1, 1)])
    case "combo-zoom-in-out": s.scale = eased([(0, 1), (0.5, 1.2), (1, 1)])
    case "combo-pulse": s.scale = 1 + 0.08 * pow(sin(.pi * beats(1.2)), 2)
    case "combo-drift-left": s.scale = 1.12; s.dx = eased([(0, 0.05), (1, -0.05)])
    case "combo-drift-right": s.scale = 1.12; s.dx = eased([(0, -0.05), (1, 0.05)])
    case "combo-drift-up": s.scale = 1.12; s.dy = eased([(0, 0.05), (1, -0.05)])
    case "combo-drift-down": s.scale = 1.12; s.dy = eased([(0, -0.05), (1, 0.05)])
    case "combo-zoom-left": s.scale = eased([(0, 1.08), (1, 1.25)]); s.dx = eased([(0, 0.03), (1, -0.06)])
    case "combo-zoom-right": s.scale = eased([(0, 1.08), (1, 1.25)]); s.dx = eased([(0, -0.03), (1, 0.06)])
    case "combo-swing": s.scale = 1.15; s.rotate = 4 * sin(2 * .pi * beats(2))
    case "combo-sway":
      let w = sin(2 * .pi * beats(2.4))
      s.scale = 1.14; s.dx = 0.035 * w; s.rotate = 1.5 * w
    case "combo-turn": s.scale = eased([(0, 1.15), (1, 1.25)]); s.rotate = eased([(0, -3), (1, 3)])
    case "combo-handheld":
      let a = 2 * Double.pi * t
      s.scale = 1.06
      s.dx = 0.008 * sin(0.37 * a) + 0.005 * sin(0.91 * a + 1.3)
      s.dy = 0.007 * sin(0.29 * a + 0.7) + 0.004 * sin(1.13 * a + 2.1)
      s.rotate = 0.5 * sin(0.23 * a + 0.4) + 0.25 * sin(0.77 * a)
    case "combo-spin": s.rotate = eased([(0, 0), (1, 360)]); s.scale = 1 - 0.4 * sin(.pi * q)
    default: return nil
    }
    return s
  }

  public struct State: Equatable, Sendable {
    public var opacity = 1.0, scale = 1.0, flipX = 1.0
    public var dx = 0.0, dy = 0.0
    public var rotate = 0.0
    public var blurX = 0.0, blurY = 0.0
    public var zoomBlur = 0.0
    public var soft = 0.0
    public var corner = 0.0
    public var spin = 0.0
    public var warp: [Double]?
    public var edges = Edges.none
    public var layers = false
    public var effect: String?
    public var fx: [Double] = []
    public enum Edges: String, Sendable { case none, mirror, wrap }
    public init() {}
    public var drawsMore: Bool {
      blurX != 0 || blurY != 0 || zoomBlur != 0 || soft != 0 || corner != 0 || spin != 0 || warp != nil || edges != .none || layers || effect != nil
    }
    public var key: String {
      let base = "\(opacity),\(scale),\(flipX),\(dx),\(dy),\(rotate)"
      guard drawsMore else { return base }
      let w = warp.map { $0.map { String(format: "%.4f", $0) }.joined(separator: ",") } ?? ""
      let f = fx.map { String(format: "%.4f", $0) }.joined(separator: ",")
      return "\(base)|\(blurX),\(blurY),\(zoomBlur),\(soft),\(corner),\(spin),\(w),\(edges.rawValue),\(layers),\(effect ?? ""),\(f)"
    }
  }

  public static func state(_ kind: String, _ p: Double, out: Bool) -> State {
    let p = min(1, max(0, p)), e = 1 - pow(1 - p, 3), rest = 1 - e
    var s = State()
    let leave: Double = out ? -1 : 1
    switch kind {
    case "fade": s.opacity = p
    case "slide-left": s.dx = rest * leave
    case "slide-right": s.dx = -rest * leave
    case "slide-up": s.dy = rest * leave
    case "slide-down": s.dy = -rest * leave
    case "zoom-in": s.scale = 1 - 0.4 * rest; s.opacity = e
    case "zoom-out": s.scale = 1 + 0.4 * rest; s.opacity = e
    case "pop":
      let c = 1.70158, q = p - 1
      s.scale = max(0, 1 + (c + 1) * q * q * q + c * q * q); s.opacity = min(1, p * 3)
    case "spin": s.rotate = rest * 180 * leave; s.scale = 0.5 + 0.5 * e; s.opacity = e
    case "swing": s.rotate = -rest * 30 * leave; s.opacity = e
    case "flip": s.flipX = cos(rest * .pi / 2)
    case "drop":
      s.dy = -(1 - bounce(p)) * leave; s.opacity = min(1, p * 4)
    default: break
    }
    return s
  }

  private static func bounce(_ p: Double) -> Double {
    let n = 7.5625, d = 2.75
    if p < 1 / d { return n * p * p }
    if p < 2 / d { let x = p - 1.5 / d; return n * x * x + 0.75 }
    if p < 2.5 / d { let x = p - 2.25 / d; return n * x * x + 0.9375 }
    let x = p - 2.625 / d; return n * x * x + 0.984375
  }

  public static func state(enter: EditDocument.ClipMotion?, exit: EditDocument.ClipMotion?, combo: String? = nil, at elapsed: Double, length: Double) -> State? {
    if let combo, let s = self.combo(combo, at: elapsed, length: length) { return s }
    guard enter != nil || exit != nil, length > 0 else { return nil }
    let (inDur, outDur) = durations(enter: enter, exit: exit, length: length)
    if let enter, elapsed < inDur { return isPreset(enter.kind) ? State() : state(enter.kind, elapsed / inDur, out: false) }
    if let exit, length - elapsed < outDur, !isPreset(exit.kind) { return state(exit.kind, (length - elapsed) / outDur, out: true) }
    return nil
  }

  public static func durations(enter: EditDocument.ClipMotion?, exit: EditDocument.ClipMotion?, length: Double) -> (Double, Double) {
    var inDur = enter.map { max(0.01, $0.dur) } ?? 0, outDur = exit.map { max(0.01, $0.dur) } ?? 0
    if inDur + outDur > length {
      let k = length / (inDur + outDur)
      inDur *= k; outDur *= k
    }
    return (inDur, outDur)
  }

  public static func marks(enter: EditDocument.ClipMotion?, exit: EditDocument.ClipMotion?, combo: String? = nil, length: Double) -> (enter: Double, exit: Double) {
    guard length > 0, !isCombo(combo), enter != nil || exit != nil else { return (0, 0) }
    let (inDur, outDur) = durations(enter: enter, exit: exit, length: length)
    return (inDur, exit.map { isPreset($0.kind) } == true ? 0 : outDur)
  }

  public static func presetIn(enter: EditDocument.ClipMotion?, exit: EditDocument.ClipMotion?, combo: String? = nil, at elapsed: Double, length: Double) -> (kind: String, elapsed: Double, dur: Double)? {
    guard let enter, isPreset(enter.kind), !isCombo(combo), length > 0, elapsed >= 0 else { return nil }
    let (inDur, _) = durations(enter: enter, exit: exit, length: length)
    guard elapsed < inDur else { return nil }
    return (enter.kind, elapsed, inDur)
  }

  public static func move(_ s: State, output: CGSize) -> CGAffineTransform {
    CGAffineTransform(translationX: -output.width / 2, y: -output.height / 2)
      .concatenating(CGAffineTransform(scaleX: s.scale * max(0.001, s.flipX), y: s.scale))
      .concatenating(CGAffineTransform(rotationAngle: -s.rotate * .pi / 180))
      .concatenating(CGAffineTransform(translationX: output.width / 2 + s.dx * output.width, y: output.height / 2 - s.dy * output.height))
  }

  public static func applied(_ img: CIImage, _ s: State, output: CGSize) -> CIImage {
    let move = Self.move(s, output: output)
    if s.drawsMore, let drawn = CoreExtensions.clipAnimations.drawMore(img, s, move, output) { return drawn }
    return img.transformed(by: move)
  }
}
