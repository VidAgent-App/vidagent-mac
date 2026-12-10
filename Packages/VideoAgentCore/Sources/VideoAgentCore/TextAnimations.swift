// A text's animations (EditDocument.TextBlock.enter, exit and loop), drawn the same in the preview and the export. In and
// Out are one set of kinds (Out is In backwards); Loop is its own. A missing In or Out keeps the rise and fade every text
// had before these; .off (None) is no motion at all. Moves are px of the edit's frame.
import Foundation

/// How a text looks at a moment: over its plain picture.
public struct TextFrame: Equatable, Sendable {
  public var opacity = 1.0, dx = 0.0, dy = 0.0, scale = 1.0, rotate = 0.0, blur = 0.0
  /// The share of the words shown, left to right (a wipe; a type-on in steps of a letter), 1 is all.
  public var reveal = 1.0
  /// Whether `reveal` uncovers from the right edge leftward (`In › Wipe Left`).
  public var revealFromRight = false
  /// A type-on: how many letters are showing, whole, a line after a line (Graphics.typedRects); nil when it isn't typing.
  public var typed: Int?
  /// A drawing drawing itself on: the share of its strokes' length drawn, and whether last first (StickerAnimations' "draw"
  /// moves); nil when it's whole.
  public var drawn: Double?
  public var drawnReversed = false
  /// Each letter's own move, over the whole text's, in the order of its lines' letters (spaces too); nil when the text
  /// moves whole, or every letter has settled.
  public var letters: [LetterPose]?
  /// Its picture coloured: times the colour at this hue (TextAnimations.tint); nil as it is.
  public var tint: Double?
  /// A glow round it, this many px of the edit's frame: of its own colours, or of `glowHue`'s colour.
  public var glow = 0.0
  public var glowHue: Double?
  /// Grey: 0 its colours, 1 none.
  public var grey = 0.0
  /// In blocks this many px of the edit's frame across (a mosaic); 0 not.
  public var pixel = 0.0
  /// A bright band across its words, where its middle is (0 their left … 1 their right); nil none.
  public var shine: Double?
  /// Its width times this, about its middle (a flip: below 0 it's seen from behind).
  public var squashX = 1.0
  /// One of the effect animations drawn on its picture (TextAnimationEffects: particles, fire, electricity, glitch, bends); nil none.
  public var fx: TextFX?
  /// Drawn in this font for now (Font change); nil its own.
  public var font: String?
  public var cursor: TextCursor?
  public init(opacity: Double = 1, dy: Double = 0) { self.opacity = opacity; self.dy = dy }
  public static let still = TextFrame()
  /// Whether one of the named presets' picture effects is on (tint, glow, grey, blocks, shine).
  public var treated: Bool { tint != nil || glow > 0 || grey > 0 || pixel > 0 || shine != nil }
}

/// A cursor drawn with a text's words: a yellow rounded box, a dot when it's as wide as it's high. Its place and size
/// are in letter heights (`letterHeight` of the text's size), its middle `at` a share of the words' width (0 their left
/// edge, 1 their right) and `offset` letter heights further right, `dy` letter heights below the words' middle. `wipes`:
/// the words show only left of its middle. Moved, turned and faded with the text.
public struct TextCursor: Equatable, Sendable {
  public var at = 0.5, offset = 0.0, dy = 0.0
  public var w = 1.0, h = 1.0
  public var opacity = 1.0
  public var wipes = false
  public init() {}
  public static let letterHeight = 0.75
  public static let colour = (r: 0.902, g: 0.906, b: 0.227)
  /// Its box, in the words' own units: `words` the words' rect, `unit` a letter's height in the same units.
  public func box(words: CGRect, unit: Double) -> CGRect {
    let x = Double(words.minX) + Double(words.width) * at + offset * unit, y = Double(words.midY) + dy * unit
    return CGRect(x: x - w * unit / 2, y: y - h * unit / 2, width: w * unit, height: h * unit)
  }
}

/// One letter of a text at a moment, over its place (a letter-by-letter animation): moves are px of the edit's frame, a
/// turn and a size about the letter's middle.
public struct LetterPose: Equatable, Sendable {
  public var opacity = 1.0, dx = 0.0, dy = 0.0, scale = 1.0, rotate = 0.0
  /// Coloured: its picture times the colour at this hue (degrees round the wheel, TextAnimations.tint); nil as it is.
  public var tint: Double?
  /// Showing another of the text's letters in its place for now (a scramble): that letter's index; nil as itself.
  public var shows: Int?
  /// How far its move starts from the middle of the text's words rather than its own place: 0 its place … 1 the middle
  /// (letters round a ring: Donut; on a ball: Spherical).
  public var gather = 0.0
  /// Its width times this about its middle, before it's turned: a letter flipping over (Fly out), edge on at 0, seen from
  /// behind below 0.
  public var squash = 1.0
  public init() {}
  public static let still = LetterPose()
}

public enum TextAnimations {
  /// The animations offered for In and for Out (the same twelve), and for Loop.
  public static let moves: [(id: String, name: String)] = [
    ("fade", "Fade"), ("rise", "Rise"), ("drop", "Drop"), ("slide-left", "From left"), ("slide-right", "From right"),
    ("zoom-in", "Zoom in"), ("zoom-out", "Zoom out"), ("spin", "Spin"), ("blur", "Blur"), ("pop", "Pop"), ("type", "Type on"), ("wipe", "Wipe"),
    // letter by letter
    ("wave", "Wave"), ("random-type", "Random typewriter"), ("random-pop", "Random pop"), ("bounce", "Bounce"), ("fly-out", "Fly out"),
    ("mosaic", "Digital mosaic"), ("skid", "Skid"), ("heart-skid", "Heart skid"), ("shine", "Shine"), ("bouncy", "Bouncy"), ("shiny-erase", "Shiny erase"),
    ("flicker-in", "Flicker"), ("dotty-cursor", "Dotty Cursor"),
    ("text-flash", "Text Flash"), ("cursor-unfold", "Cursor Unfold"), ("toy-drop", "Toy Drop"),
    ("script-emerge", "Script Emerge"), ("unstretched", "Unstretched"), ("wipe-left", "Wipe Left"), ("type-1", "Type 1"),
    ("morph", "Morph"),
  ] + moreMoves                                                            // more letter-by-letter ones (TextAnimationsMore)
    + TextAnimationEffects.moves                                             // and the particle, fire, electric, glitch and 3D ones
  public static let loops: [(id: String, name: String)] = [
    ("beat", "Beat"), ("tremble", "Tremble"), ("flash", "Flash"), ("float", "Float"), ("wobble", "Wobble"), ("glow", "Glow"),
    // letter by letter
    ("wave", "Wave"), ("dance", "Dance"), ("bounce", "Bounce"),
    ("rotate", "Rotate"), ("twirl", "Twirl"), ("flip", "Flip flap"), ("scroll-up", "Scroll up"), ("orbit", "Orbit"),
    ("donut", "Donut"), ("retro", "Retro"), ("chameleon", "Chameleon"),
  ] + moreLoops + TextAnimationEffects.loops
  /// The In and Out kinds, and the Loop kinds, that move each letter on its own.
  public static let letterMoves = Set(["wave", "random-type", "random-pop", "bounce", "fly-out", "sphere", "blow-away", "flicker-in", "toy-drop", "script-emerge", "unstretched", "morph"]).union(moreLetterMoves),
                    letterLoops = Set(["wave", "dance", "bounce"]).union(moreLetterLoops)
  /// The frame height a text is placed in when none is given (a 9:16 edit 1080 wide): Scroll up runs from below it to above.
  public static let defaultFrameHeight = 1920.0
  /// How long an In or Out lasts when its length isn't saved (as every one did before each had its own), and the
  /// slider's top.
  public static let defaultDuration = 0.5, longest = 3.0
  /// What a newly picked In starts at, by kind; one not here starts at `defaultDuration` (`startOuts` likewise for an
  /// Out). A saved text's length is never changed by these.
  public static let startIns: [String: Double] = [
    "type": 2.0, "fade": 0.4, "zoom-in": 0.5, "flicker-in": 0.8, "dotty-cursor": 0.5,
    "text-flash": 0.6, "cursor-unfold": 0.8, "toy-drop": 0.8, "script-emerge": 1.2, "unstretched": 1.5, "wipe-left": 0.8, "type-1": 0.5,
    "morph": 0.8,
  ]
  public static let startOuts: [String: Double] = [:]
  /// What `kind` starts at when it's picked as an In (or, `out`, an Out).
  public static func startLength(_ kind: String, out: Bool = false) -> Double {
    min(longest, (out ? startOuts : startIns)[kind] ?? defaultDuration)
  }
  /// The same, fitted to a text `textLength` seconds long whose In waits `delay` (an AI's text's wait before it shows:
  /// its In starts then, `frame`) beside its other In or Out (`beside`): no longer than what that leaves on screen, as a
  /// sticker's are fitted (TimelineCut.setOverlayMotion), 0.1 s at the least.
  public static func startLength(_ kind: String, out: Bool = false, textLength: Double, delay: Double = 0, beside other: EditDocument.TextMotion?) -> Double {
    let otherLength = other.flatMap { $0 == .off || !isMove($0.kind) ? nil : ($0.dur ?? defaultDuration) } ?? 0
    return min(max(0.1, textLength - max(0, delay) - otherLength), startLength(kind, out: out))
  }

  /// Extra search terms so other common names find the right animation in the picker.
  public static let searchWords: [String: [String]] = [
    "ring": ["annular", "annular rolling", "rolling", "ring", "3d", "orbit", "halo", "wrap", "cylinder"],
    "circle": ["circle", "round", "ring", "spin", "wheel"],
    "donut": ["donut", "ring", "circle", "orbit"],
    "orbit": ["orbit", "3d", "ring", "circle"],
    "type": ["typewriter", "typing", "type"],
    "neon-throb": ["neon", "rainbow", "glow", "pulse"],
    "morph": ["morph", "stretch", "squash", "elastic", "warp", "letters", "title"],
  ]

  /// Whether `kind` matches a search query by display name, id, or alias words.
  public static func matches(_ kind: (id: String, name: String), query: String, out: Bool = false) -> Bool {
    let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
    if q.isEmpty { return true }
    let hay = ([name(kind, out: out), kind.name, kind.id] + (searchWords[kind.id] ?? [])).joined(separator: " ")
    return q.split(whereSeparator: \.isWhitespace).allSatisfy { hay.localizedCaseInsensitiveContains($0) }
  }

  /// Whether `kind` is one of In and Out's.
  public static func isMove(_ kind: String?) -> Bool { moves.contains { $0.id == kind } }
  public static func isLoop(_ kind: String?) -> Bool { loops.contains { $0.id == kind } }

  /// Whether any of the text's In, Out and Loop moves its letters one by one.
  public static func byLetter(_ b: EditDocument.TextBlock) -> Bool {
    letterMoves.contains(b.enter?.kind ?? "") || letterMoves.contains(b.exit?.kind ?? "") || letterLoops.contains(b.loop?.kind ?? "")
  }

  /// The text at time `t` (timeline seconds), nil while it isn't on screen. `letters`: how many a type-on steps through.
  /// `frameHeight`: the edit's frame's, in its px (Scroll up crosses it).
  /// `lettersDrawn`: whoever draws it can cut it into letters (a caption's runtime reads the whole line's pose only:
  /// false), so In › Zoom in grows each letter (`zoomInLetters`) rather than the whole line.
  public static func frame(_ b: EditDocument.TextBlock, at t: Double, letters: Int? = nil, frameHeight: Double? = nil, lettersDrawn: Bool = true) -> TextFrame? {
    guard let legacy = Graphics.textState(b, at: t) else { return nil }
    var f = TextFrame.still
    let count = letters ?? max(1, b.lines.joined().count)
    // (only a letter-by-letter text needs its letters; In › Zoom in grows letter by letter too, where its letters can be
    // cut out: not a curved text, nor one changing font, which are drawn whole: zoomInLetters)
    let zoomsByLetter = b.enter?.kind == "zoom-in" && lettersDrawn && (b.typography?.curve ?? 0) == 0 && b.loop?.kind != "font-change"
    let text = byLetter(b) || zoomsByLetter ? Letters(b, count: count) : nil
    let start = b.from + (b.delay ?? 0)
    if let m = b.enter, isMove(m.kind) {
      if m.kind == "zoom-in", zoomsByLetter { zoomInLetters(min(1, (t - start) / max(0.01, m.dur ?? defaultDuration)), text, to: &f) }
      else { apply(m.kind, progress: min(1, (t - start) / max(0.01, m.dur ?? defaultDuration)), letters: count, in: true, to: &f) }
      applyLetters(m.kind, progress: min(1, (t - start) / max(0.01, m.dur ?? defaultDuration)), out: false, text, to: &f)
      applyNamed(m.kind, progress: min(1, (t - start) / max(0.01, m.dur ?? defaultDuration)), out: false, size: b.size, to: &f)
      applyEffect(m.kind, progress: min(1, (t - start) / max(0.01, m.dur ?? defaultDuration)), out: false, text, to: &f)
      applyMore(m.kind, progress: min(1, (t - start) / max(0.01, m.dur ?? defaultDuration)), out: false, size: b.size, text, to: &f)
    } else if b.enter == nil, b.to - b.from >= TimelineCut.shortest - 1e-9 {   // the rise every text had, and its fade unless an Out's been set
      var old = b
      if b.exit != nil { old.to = .greatestFiniteMagnitude }
      let was = Graphics.textState(old, at: t) ?? legacy
      f.opacity *= was.opacity; f.dy += was.dy
    }
    if let m = b.exit, isMove(m.kind) {
      apply(m.kind, progress: min(1, (b.to - t) / max(0.01, m.dur ?? defaultDuration)), letters: count, to: &f)
      applyLetters(m.kind, progress: min(1, (b.to - t) / max(0.01, m.dur ?? defaultDuration)), out: true, text, to: &f)
      applyNamed(m.kind, progress: min(1, (b.to - t) / max(0.01, m.dur ?? defaultDuration)), out: true, size: b.size, to: &f)
      applyEffect(m.kind, progress: min(1, (b.to - t) / max(0.01, m.dur ?? defaultDuration)), out: true, text, to: &f)
      applyMore(m.kind, progress: min(1, (b.to - t) / max(0.01, m.dur ?? defaultDuration)), out: true, size: b.size, text, to: &f)
    } else if b.exit == nil, b.enter != nil, b.to - b.from >= TimelineCut.shortest - 1e-9 {   // an In set by hand but Out left alone: its old fade (not on one as short as a frame)
      if t > b.to - Graphics.textFade { f.opacity *= max(0, (b.to - t) / Graphics.textFade) }
    }
    if let m = b.loop, isLoop(m.kind) {
      applyLoop(m.kind, seconds: (t - start + (m.phase ?? 0)) * (m.speed ?? 1), to: &f)
      applyLetterLoop(m.kind, seconds: (t - start + (m.phase ?? 0)) * (m.speed ?? 1), text, to: &f)
      applyNamedLoop(m.kind, seconds: (t - start + (m.phase ?? 0)) * (m.speed ?? 1), b, frameHeight: frameHeight ?? defaultFrameHeight, to: &f)
      applyEffectLoop(m.kind, seconds: (t - start + (m.phase ?? 0)) * (m.speed ?? 1), size: b.size, own: b.font, to: &f)
      applyMoreLoop(m.kind, seconds: (t - start + (m.phase ?? 0)) * (m.speed ?? 1), text, to: &f)
    }
    if let l = f.letters, l.allSatisfy({ $0 == .still }) { f.letters = nil }   // all settled: it's drawn whole
    return f
  }

  /// `kind` at `p` (0 hidden … 1 settled), combined into `f`. `in`: as the text's In.
  private static func apply(_ kind: String, progress p: Double, letters: Int, in isIn: Bool = false, to f: inout TextFrame) {
    let e = 1 - pow(1 - max(0, min(1, p)), 3)                    // power3.out, as the text's rise
    switch kind {
    case "fade": f.opacity *= isIn ? max(0, min(1, p)) : e
    case "rise": f.opacity *= e; f.dy += 70 * (1 - e)
    case "drop": f.opacity *= e; f.dy -= 70 * (1 - e)
    case "slide-left": f.opacity *= e; f.dx -= 160 * (1 - e)
    case "slide-right": f.opacity *= e; f.dx += 160 * (1 - e)
    case "zoom-in": f.opacity *= e; f.scale *= 0.55 + 0.45 * e
    case "zoom-out": f.opacity *= e; f.scale *= 1.55 - 0.55 * e
    case "spin": f.opacity *= e; f.rotate += -120 * (1 - e)
    case "blur": f.opacity *= e; f.blur = max(f.blur, 26 * (1 - e))
    case "pop":
      let over = 1 - pow(1 - p, 2) * cos(p * .pi * 2.5)           // overshoots a little, then settles
      f.opacity *= min(1, p * 3); f.scale *= max(0.4, min(1.25, over))
    // (done, it's all there, however the letters were cased. A `where` holds for the one pattern it follows, so each has
    // its own)
    case "type" where p < 1, "type-1" where p < 1:
      let n = (max(0, p) * Double(letters)).rounded(.up)
      f.reveal = min(f.reveal, n / Double(letters))
      f.typed = min(f.typed ?? letters, Int(n))
    case "wipe": f.reveal = min(f.reveal, e)
    case "wipe-left": f.reveal = min(f.reveal, e); f.revealFromRight = true
    case "dotty-cursor" where p < 1:
      let (cursor, shown) = dottyCursor(p)
      f.cursor = cursor; f.reveal = min(f.reveal, shown)
    case "text-flash" where p < 1:
      // Crisp shutter/scan flicker-on: off -> bright flash -> off -> half-lit -> off -> bright -> dim -> solid
      let q = max(0, min(1, p))
      if q < 0.08 || (q >= 0.22 && q < 0.34) || (q >= 0.50 && q < 0.64) {
        f.opacity = 0
      } else if q < 0.22 {
        f.opacity *= 0.92; f.dx += 6
      } else if q < 0.50 {
        f.opacity *= 0.45; f.dx -= 4
      } else if q < 0.80 {
        f.opacity *= 1.0; f.glow = max(f.glow, 6)
      } else if q < 0.90 {
        f.opacity *= 0.65
      }
    case "cursor-unfold" where p < 1:
      let (cursor, shown) = cursorUnfold(p)
      f.cursor = cursor; f.reveal = min(f.reveal, shown)
    default: break
    }
  }

  /// In › Dotty Cursor at `p` (0 hidden … 1 settled): a yellow dot drops in from about two letter heights below the
  /// words to their middle, stretches into a bar and steps left of the first letter, then sweeps right, easing in and
  /// out, the words shown behind it; past the end it shrinks to a small dot and fades. The cursor and how much of the
  /// words show (0 none; 1 all, or all left of a wiping cursor).
  static func dottyCursor(_ p: Double) -> (TextCursor?, Double) {
    guard p < 1 else { return (nil, 1) }
    guard p >= 0.05 else { return (nil, 0) }
    func clamp(_ x: Double) -> Double { max(0, min(1, x)) }
    func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
    var c = TextCursor()
    if p < 0.27 {                                                   // the dot rising to the words' middle
      let q = clamp((p - 0.067) / 0.133)
      c.w = 1.08; c.h = 1.08; c.dy = 2.1 * (1 - q) * (1 - q)
      return (c, 0)
    }
    if p < 0.53 {                                                   // into a bar, and left of the first letter
      let m = clamp((p - 0.27) / 0.13), x = clamp((p - 0.30) / 0.17), move = x * x * (3 - 2 * x)
      c.w = lerp(1.08, 0.38, m); c.h = lerp(1.08, 1.42, m)
      c.at = 0.5 * (1 - move); c.offset = -0.55 * move
      return (c, 0)
    }
    c.w = 0.38; c.h = 1.42
    if p < 0.85 {                                                   // the sweep, the words shown behind it
      let sweep: [(Double, Double)] = [(0.53, 0), (0.6, 0.08), (0.667, 0.24), (0.733, 0.47), (0.8, 0.75), (0.85, 1)]
      var s = 1.0
      for k in 1..<sweep.count where p <= sweep[k].0 { s = lerp(sweep[k - 1].1, sweep[k].1, (p - sweep[k - 1].0) / (sweep[k].0 - sweep[k - 1].0)); break }
      // (and the share shown, for what draws no cursor: an In tile's preview wipes with it)
      c.at = s; c.offset = lerp(-0.55, 0.1, s); c.wipes = true
      return (c, s)
    }
    c.at = 1
    if p < 0.933 {                                                  // past the end: shrinking, then a small dot stepping on
      if p < 0.867 { c.h = lerp(1.42, 0.86, clamp((p - 0.85) / 0.017)); c.offset = 0.1 }
      else { let q = clamp((p - 0.867) / 0.066); c.w = lerp(0.38, 0.37, q); c.h = lerp(0.86, 0.43, q); c.offset = lerp(0.1, 0.6, q) }
      return (c, 1)
    }
    let q = clamp((p - 0.933) / 0.067)                              // a small dot, fading
    c.w = 0.37; c.h = 0.43; c.offset = 0.6; c.opacity = 1 - q
    return (c, 1)
  }

  /// In › Cursor Unfold at `p` (0 hidden … 1 settled): a crisp vertical cursor bar blinks on at the left edge,
  /// sweeps smoothly left-to-right unfolding the words behind it, then fades out at the right edge.
  static func cursorUnfold(_ p: Double) -> (TextCursor?, Double) {
    guard p < 1 else { return (nil, 1) }
    let q = max(0, min(1, p))
    var c = TextCursor()
    c.w = 0.14; c.h = 1.35
    if q < 0.14 {
      c.at = 0; c.offset = -0.18; c.opacity = q < 0.06 ? 0.2 + 0.8 * (q / 0.06) : 1
      return (c, 0)
    }
    if q < 0.84 {
      let u = (q - 0.14) / 0.70, s = u * u * (3 - 2 * u)
      c.at = s; c.offset = -0.18 + 0.36 * s; c.wipes = true
      return (c, s)
    }
    let u = (q - 0.84) / 0.16
    c.at = 1; c.offset = 0.18; c.opacity = max(0, 1 - u)
    return (c, 1)
  }

  /// In › Flicker at `p` (0 hidden … 1 settled) for letter `i`: nothing for the first 17 %, then every letter fades in on
  /// its own, flickering: a smooth rise to about 0.38 by 58 %, held with dips to 71 %, then steeply up to whole at the
  /// end. Each letter's flicker is its own: a line through random points an eighth of the way apart, up to 0.2 either
  /// side, dying away over the last quarter. No move, size or blur.
  static func flickerIn(_ p: Double, letter i: Int) -> Double {
    guard p < 1 else { return 1 }
    guard p > 0.17 else { return 0 }
    // the letters' mean (share of the In, opacity)
    let mean: [(Double, Double)] = [(0.17, 0), (0.21, 0.07), (0.29, 0.21), (0.38, 0.26), (0.46, 0.31), (0.54, 0.36), (0.62, 0.36),
                                    (0.71, 0.39), (0.79, 0.64), (0.88, 0.76), (0.96, 0.91), (1, 1)]
    var base = 1.0
    for k in 1..<mean.count where p <= mean[k].0 {
      let (a, b) = (mean[k - 1], mean[k])
      base = a.1 + (b.1 - a.1) * (p - a.0) / (b.0 - a.0)
      break
    }
    // its own flicker: random points at each eighth, the same for this letter every time
    func point(_ k: Int) -> Double {
      var h = UInt64(truncatingIfNeeded: i &* 73_856_093 ^ k &* 19_349_663) &+ 0x9E37_79B9_7F4A_7C15
      h = (h ^ (h >> 30)) &* 0xBF58_476D_1CE4_E5B9; h = (h ^ (h >> 27)) &* 0x94D0_49BB_1331_11EB; h ^= h >> 31
      return Double(h % 10_000) / 10_000 * 0.4 - 0.2
    }
    let x = p * 8, k = Int(x), noise = point(k) + (point(k + 1) - point(k)) * (x - Double(k))
    // (dying away over the last quarter, and coming in over the first frames, so no letter pops in at once)
    let fade = min(1, (1 - p) / 0.25, (p - 0.17) / 0.06)
    return max(0, min(1, base + noise * fade))
  }

  /// In › Zoom in at `p` (0 hidden … 1 settled): each letter grows out of a point at its own place, so the line keeps
  /// its spacing and the small letters stand wide apart; from nothing, slowly at first: not drawn for the first 45 %,
  /// then small and growing, full size at the end.
  static func zoomInLetters(_ p: Double, _ text: Letters?, to f: inout TextFrame) {
    guard p < 1, let text else { return }
    let q = max(0, min(1, p)), s = max(0.02, pow(q, 2.6))
    eachLetter(text, &f) { _, l in
      l.scale *= s
      if q < 0.45 { l.opacity = 0 }                              // (still a dot: not drawn)
    }
  }

  private static func applyLoop(_ kind: String, seconds s: Double, to f: inout TextFrame) {
    switch kind {
    // about 30 % bigger and back, a beat every 0.25 s, each beat ending sharply
    case "beat": f.scale *= 1 + 0.3 * abs(sin(s * 2 * .pi * 2))
    case "tremble": f.dx += sin(s * 62) * 3; f.dy += cos(s * 53) * 3
    case "flash": f.opacity *= 0.45 + 0.55 * abs(cos(s * .pi * 2))
    case "float": f.dy += sin(s * 2 * .pi * 0.7) * 16
    case "wobble": f.rotate += sin(s * 2 * .pi) * 4.5
    case "glow": f.opacity *= 0.82 + 0.18 * (0.5 + 0.5 * sin(s * 2 * .pi))
    default: break
    }
  }

  // MARK: Letter by letter

  /// What a letter-by-letter move needs of a text: how many letters (its lines' letters and spaces, in order), which
  /// are spaces, and its size (moves scale with it). And where each sits along its line, in letters from the line's
  /// middle (`place`), and half the longest line's length in letters (`half`): the bends and waves in
  /// TextAnimationsMore go by them.
  struct Letters {
    let count: Int, blank: [Bool], size: Double
    let place: [Double], half: Double
    init(_ b: EditDocument.TextBlock, count: Int) {
      let chars = Array(b.lines.joined())
      self.count = count
      blank = (0..<count).map { $0 < chars.count ? chars[$0].isWhitespace : false }
      size = b.size
      var place: [Double] = []
      for line in b.lines { let n = line.count; place += (0..<n).map { Double($0) - Double(n - 1) / 2 } }
      self.place = (0..<count).map { $0 < place.count ? place[$0] : 0 }
      half = Double((b.lines.map(\.count).max() ?? 1) - 1) / 2
    }
  }

  /// Each letter's pose, made (all still) the first time a move asks for them.
  static func eachLetter(_ text: Letters, _ f: inout TextFrame, _ body: (Int, inout LetterPose) -> Void) {
    var l = f.letters ?? Array(repeating: .still, count: text.count)
    for i in l.indices { body(i, &l[i]) }
    f.letters = l
  }

  /// A letter's own share of a move that runs along the word: letter `i` of `n` starts a little after the one before
  /// and takes `window` of the whole (0 waiting … 1 settled).
  static func along(_ p: Double, _ i: Int, _ n: Int, window: Double) -> Double {
    let start = (1 - window) * Double(i) / Double(max(1, n - 1))
    return max(0, min(1, (p - start) / window))
  }

  /// A number in 0..<1 for letter `i` (and `salt`), the same every time.
  public static func unit(_ i: Int, _ salt: Int) -> Double {
    var x = UInt32(truncatingIfNeeded: i &* 374_761_393 &+ salt &* 668_265_263)
    x = (x ^ (x >> 13)) &* 1_274_126_177
    x ^= x >> 16
    return Double(x) / 4_294_967_296
  }

  /// The colour a letter is tinted at `hue` (degrees): a bright one, as sRGB shares.
  public static func tint(_ hue: Double) -> (r: Double, g: Double, b: Double) {
    let h = (hue.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60, s = 0.7
    func part(_ n: Double) -> Double {
      let k = (n + h).truncatingRemainder(dividingBy: 6)
      return 1 - s * max(0, min(k, 4 - k, 1))
    }
    return (part(5), part(3), part(1))
  }

  /// A letter-by-letter In or Out at `p` (0 hidden … 1 settled); `out`: an Out, whose letters leave first to last.
  private static func applyLetters(_ kind: String, progress p: Double, out: Bool, _ text: Letters?, to f: inout TextFrame) {
    guard letterMoves.contains(kind), p < 1, let text else { return }
    let n = text.count, size = text.size
    switch kind {
    case "flicker-in":                            // each letter fading in, flickering on its own (flickerIn)
      eachLetter(text, &f) { i, l in l.opacity *= flickerIn(p, letter: i) }
    case "wave":                                  // up from below one after another, a little past and back (Out: away up)
      let w = min(1, max(0.3, 2.5 / Double(n)))
      eachLetter(text, &f) { i, l in
        let q = along(p, out ? n - 1 - i : i, n, window: w), c = q - 1
        let back = 1 + 2.70158 * c * c * c + 1.70158 * c * c
        l.opacity *= min(1, q * 3)
        l.dy += (out ? -1 : 1) * 0.9 * size * (1 - back)
      }
    case "bounce":                                // dropped in one after another, bouncing to a stop
      let w = min(1, max(0.35, 3 / Double(n)))
      eachLetter(text, &f) { i, l in
        let q = along(p, out ? n - 1 - i : i, n, window: w)
        l.opacity *= min(1, q * 4)
        l.dy -= 1.3 * size * (1 - bounced(q))
      }
    case "random-pop":                            // each popping in at its own moment
      let w = 0.35
      eachLetter(text, &f) { i, l in
        let q = max(0, min(1, (p - unit(i, 7) * (1 - w)) / w))
        l.opacity *= min(1, q * 3)
        l.scale *= q >= 1 ? 1 : max(0.2, min(1.3, 1 - pow(1 - q, 2) * cos(q * .pi * 2.5)))
      }
    case "fly-out":                               // each letter flipping over and flying off its own way, last first (an Out;
                                                  // an In: in from all round, first first)
      let shown = (0..<n).filter { !text.blank[$0] }, m = shown.count, w = min(1, max(0.32, 2.4 / Double(max(1, m))))
      eachLetter(text, &f) { i, l in
        guard let k = shown.firstIndex(of: i) else { return }
        let a = 1 - along(p, k, m, window: w)     // 0 in its place … 1 gone
        guard a > 0 else { return }
        let a2 = pow(a, 2.2)
        // off up and away, or to a side, or down (a direction of its own), a little up first, turning and tumbling
        let dir = (unit(i, 71) * 1.6 - 0.8) * .pi + (unit(i, 72) < 0.3 ? .pi : 0), far = (2.4 + 2 * unit(i, 73)) * size
        l.dx += sin(dir) * far * a2
        l.dy += -cos(dir) * far * a2 - 0.4 * size * sin(.pi * min(1, a * 1.6))
        l.rotate += (unit(i, 74) < 0.5 ? -1 : 1) * (70 + 130 * unit(i, 75)) * a2
        l.squash *= cos((1.5 + unit(i, 76)) * .pi * a)
        l.scale *= 1 - 0.25 * a
        l.opacity *= min(1, (1 - a) / 0.15)
      }
    case "random-type":                           // typed in, the newest two letters others of its own for a moment
      let head = p * Double(n + 2), step = Int(p * Double(n) * 3)
      let shown = (0..<n).filter { !text.blank[$0] }
      eachLetter(text, &f) { i, l in
        let at = Double(i)
        if at >= head { l.opacity = 0; return }
        guard at >= head - 2 else { return }
        if text.blank[i] { l.opacity = 0; return }
        let others = shown.filter { $0 != i }
        if !others.isEmpty { l.shows = others[Int(unit(i * 31 + step, 11) * Double(others.count)) % others.count] }
      }
    case "toy-drop":                              // playful bouncy letter-by-letter drop from above with alternating tilt
      let w = min(1, max(0.38, 3.2 / Double(max(1, n))))
      eachLetter(text, &f) { i, l in
        let q = along(p, out ? n - 1 - i : i, n, window: w)
        l.opacity *= min(1, q * 5)
        l.dy -= 1.6 * size * (1 - bounced(q))
        l.rotate += (i % 2 == 0 ? -1 : 1) * 22 * (1 - q) * (1 - q)
        l.scale *= 0.75 + 0.25 * min(1, q * 2)
      }
    case "script-emerge":                         // smooth flowing calligraphic letter-by-letter write-on reveal
      let w = min(1, max(0.28, 2.4 / Double(max(1, n))))
      eachLetter(text, &f) { i, l in
        let q = along(p, out ? n - 1 - i : i, n, window: w), e = 1 - pow(1 - q, 3)
        l.opacity *= min(1, q * 1.4)
        l.dx -= 0.28 * size * (1 - e)
        l.dy += 0.22 * size * (1 - e)
        l.scale *= 0.78 + 0.22 * e
      }
    case "unstretched":                           // wide-spaced letters smoothly closing inward to normal tracking
      let q = max(0, min(1, p)), spread = pow(1 - q, 2.2)
      eachLetter(text, &f) { i, l in
        l.dx += text.place[i] * 0.72 * size * spread
        l.opacity *= 0.15 + 0.85 * min(1, q * 2.2)
      }
    case "morph":                                 // each letter in one after another, stretched out of shape (flat and wide,
                                                  // tall and thin, or small and high) and springing back to its own
      let w = min(1, max(0.4, 3 / Double(max(1, n))))
      eachLetter(text, &f) { i, l in
        let q = along(p, out ? n - 1 - i : i, n, window: w)
        let pose = morphPose(i, q)
        l.opacity *= min(1, q * 6)
        l.scale *= pose.sy
        l.squash *= pose.sx / pose.sy
        l.dy += pose.dy * size
      }
    default: break
    }
  }

  /// Morph's letter `i` at `q` (0 its start … 1 settled): its width and height times these, and how far it's moved down
  /// (letter heights of the text's size), so it grows from the line's foot. Letters take turns at three shapes: flat
  /// and wide, tall and thin, small and high. A spring: past its own shape a little and back.
  public static func morphPose(_ i: Int, _ q: Double) -> (sx: Double, sy: Double, dy: Double) {
    guard q < 1 else { return (1, 1, 0) }
    let shape: (sx: Double, sy: Double, lift: Double) = [(1.9, 0.22, 0.0), (0.38, 1.7, 0.0), (0.55, 0.45, -0.45)][i % 3]
    let k = exp(-2.5 * max(0, q)) * cos(1.5 * .pi * max(0, q))
    let sx = 1 + (shape.sx - 1) * k, sy = 1 + (shape.sy - 1) * k
    // the foot stays on the line (a letter is about 0.75 of the size high: TextCursor.letterHeight), lifted for the high one
    let dy = (1 - sy) * TextCursor.letterHeight / 2 + shape.lift * k
    return (sx, sy, dy)
  }

  /// Bounce easing: falls to its place and bounces three times smaller each time (0 … 1).
  static func bounced(_ q: Double) -> Double {
    let n = 7.5625, d = 2.75
    if q < 1 / d { return n * q * q }
    if q < 2 / d { let x = q - 1.5 / d; return n * x * x + 0.75 }
    if q < 2.5 / d { let x = q - 2.25 / d; return n * x * x + 0.9375 }
    let x = q - 2.625 / d
    return n * x * x + 0.984375
  }

  /// A letter-by-letter Loop, `s` seconds in.
  private static func applyLetterLoop(_ kind: String, seconds s: Double, _ text: Letters?, to f: inout TextFrame) {
    guard letterLoops.contains(kind), let text else { return }
    let size = text.size
    switch kind {
    case "wave":                                  // a wave running along the word
      eachLetter(text, &f) { i, l in l.dy += sin(2 * .pi * 0.9 * s - Double(i) * 0.6) * 0.18 * size }
    case "dance":                                 // hopping and rocking out of step, the colours running along the letters
      eachLetter(text, &f) { i, l in
        let a = 2 * .pi * 1.2 * s + Double(i) * 1.1
        l.dy -= abs(sin(a)) * 0.22 * size
        l.rotate += cos(a) * 10
        l.tint = (s * 90 + Double(i) * 47).truncatingRemainder(dividingBy: 360)
      }
    case "bounce":                                // each letter bouncing on its own clock
      eachLetter(text, &f) { i, l in
        let period = 0.5 + 0.4 * unit(i, 3), r = (s / period + unit(i, 5)).truncatingRemainder(dividingBy: 1), u = r < 0 ? r + 1 : r
        l.dy -= 4 * u * (1 - u) * 0.35 * size
      }
    default: break
    }
  }


  /// easeInOut (cubic), 0 … 1.
  static func eased(_ u: Double) -> Double { u < 0.5 ? 4 * u * u * u : 1 - pow(-2 * u + 2, 3) / 2 }

  /// A named In or Out at `p` (0 hidden … 1 settled); `out`: an Out. `size`: the text's.
  private static func applyNamed(_ kind: String, progress p: Double, out: Bool, size: Double, to f: inout TextFrame) {
    guard p < 1 else { return }
    let q = max(0, min(1, p))
    switch kind {
    case "mosaic":                                // Digital mosaic: written left to right, a glowing green head in blocks at the
                                                  // end of the line (drawn by TextAnimationEffects; an Out rubs it out right to left)
      if f.fx == nil { f.fx = TextFX(kind: kind, amount: q, loop: false) }
    case "skid":                                  // in from the left fast, a little past, leaning, back
      let c = q - 1, back = 1 + 2.70158 * c * c * c + 1.70158 * c * c
      f.opacity *= min(1, q * 4)
      f.dx -= 4 * size * (1 - back)
      f.rotate += 14 * sin(q * .pi) * (1 - q)
      f.squashX *= 1 + 0.3 * (1 - q) * (1 - q)
    case "heart-skid":                            // Heart skid: written out behind a red heart skidding in from the left (drawn by
                                                  // TextAnimationEffects; an Out runs it backwards)
      if f.fx == nil { f.fx = TextFX(kind: kind, amount: q, loop: false) }
    case "shine":                                 // a shine across it, then it fades (Out); fades in, then the shine (In)
      if q < 0.4 { f.opacity *= q / 0.4 } else { f.shine = out ? (1 - q) / 0.6 : (q - 0.4) / 0.6 }
    case "bouncy":                                // squashed, a hop, and down and away (Out); down from above, bouncing (In)
      let u = 1 - q                               // 0 settled … 1 gone
      if u < 0.2 { let k = sin(u / 0.2 * .pi); f.squashX *= 1 + 0.15 * k; f.scale *= 1 - 0.08 * k }
      else if u < 0.55 { f.dy -= 0.8 * size * sin((u - 0.2) / 0.35 * .pi) }
      else { let k = (u - 0.55) / 0.45; f.dy += (out ? 1 : -1) * 2.2 * size * k * k; f.opacity *= 1 - k }
    case "shiny-erase":                           // Shiny erasure: the whole words flare in a rainbow shine, then fade (Out); the same
                                                  // backwards (In). Drawn by TextAnimationEffects
      if f.fx == nil { f.fx = TextFX(kind: kind, amount: q, loop: false) }
    default: break
    }
  }

  /// A named Loop `s` seconds in. `b` the text (its size, place and lines), `frameHeight` the edit's.
  private static func applyNamedLoop(_ kind: String, seconds s: Double, _ b: EditDocument.TextBlock, frameHeight: Double, to f: inout TextFrame) {
    let size = b.size
    func cycle(_ period: Double) -> Double { let r = (s / period).truncatingRemainder(dividingBy: 1); return r < 0 ? r + 1 : r }
    switch kind {
    case "rotate": f.rotate += 360 * cycle(2)
    case "twirl":                                 // a whole turn, easing in and out, smaller half way
      let u = cycle(1.6)
      f.rotate += 360 * eased(u); f.scale *= 1 - 0.15 * sin(.pi * u)
    case "flip":                                  // a whole turn about its upright middle, then a rest
      let u = cycle(2)
      if u < 0.5 { f.squashX *= cos(2 * .pi * eased(u / 0.5)) }
    case "scroll-up":                             // from below the frame up past its top, over and over
      let height = Double(b.lines.count) * 1.32 * size, from = frameHeight - b.top, to = -(b.top + height)
      f.dy += from + (to - from) * cycle(4)
    case "orbit":                                 // round a circle above its place
      let a = 2 * .pi * cycle(2.4), r = 0.35 * size
      f.dx += r * sin(a); f.dy -= r * (1 - cos(a))
    case "retro":                                 // grey, flickering and jumping a little, as old film
      let step = Int((s * 12).rounded(.down))
      f.grey = 1
      f.opacity *= 0.82 + 0.18 * unit(step, 13)
      f.dx += (unit(step, 19) - 0.5) * 0.03 * size; f.dy += (unit(step, 17) - 0.5) * 0.05 * size
    case "chameleon":                             // gliding side to side, glowing, its colour running round the wheel
      f.tint = (s * 120).truncatingRemainder(dividingBy: 360)
      f.glow = max(f.glow, 0.2 * size)
      f.dx += sin(2 * .pi * 0.5 * s) * 0.12 * size
    case "donut":                                 // the words wrapped round a turning torus, ring on ring (drawn by
                                                  // TextAnimationEffects)
      if f.fx == nil { f.fx = TextFX(kind: kind, amount: s, loop: true) }
    default: break
    }
  }

  // MARK: The effect ones (TextAnimationEffects)

  /// An effect In or Out at `p` (0 hidden … 1 settled): what's drawn (TextFrame.fx), and what moves the frame or its
  /// letters (Spherical's ball, Blow away's letters).
  private static func applyEffect(_ kind: String, progress p: Double, out: Bool, _ text: Letters?, to f: inout TextFrame) {
    guard p < 1, TextAnimationEffects.moves.contains(where: { $0.id == kind }) else { return }
    if TextAnimationEffects.drawn.contains(kind), f.fx == nil { f.fx = TextFX(kind: kind, amount: max(0, p), loop: false) }
    if kind == "electric" { f.scale *= 0.6 + 0.4 * TextAnimationEffects.smooth(0, 0.08, p) }   // (jolted in from small)
    guard let text else { return }
    let n = text.count, size = text.size, q = max(0, p)
    switch kind {
    case "sphere":                                // the letters on a turning ball, opening out flat (In; Out: rolled up)
      let e = eased(q), radius = max(0.9 * size, Double(n) * 0.33 * size / .pi)
      eachLetter(text, &f) { i, l in
        let y = 1 - 2 * (Double(i) + 0.5) / Double(n), r = (1 - y * y).squareRoot(), a = Double(i) * 2.39996 + (1 - e) * 4
        let depth = (r * sin(a) + 1) / 2
        l.gather = 1 - e
        l.dx += radius * r * cos(a) * (1 - e); l.dy -= radius * y * 0.9 * (1 - e)
        l.scale *= 1 - (1 - e) * (1 - (0.55 + 0.45 * depth))
        l.opacity *= min(1, q * 3) * (1 - (1 - e) * (1 - (0.4 + 0.6 * depth)))
      }
    case "blow-away":                             // the letters blown off to the right one after another, turning
      let u = 1 - q
      eachLetter(text, &f) { i, l in
        let a = max(0, min(1, (u - 0.6 * Double(i) / Double(max(1, n - 1))) / 0.4)), a2 = a * a
        l.dx += 3 * size * a2; l.dy -= 0.6 * size * a2
        l.rotate += 90 * a2 * (unit(i, 61) - 0.5) * 2
        l.opacity *= 1 - a
      }
    default: break
    }
  }

  /// An effect Loop `s` seconds in. `own`: the text's own font.
  private static func applyEffectLoop(_ kind: String, seconds s: Double, size: Double, own: String?, to f: inout TextFrame) {
    guard TextAnimationEffects.loops.contains(where: { $0.id == kind }) else { return }
    if TextAnimationEffects.drawn.contains(kind), f.fx == nil { f.fx = TextFX(kind: kind, amount: s, loop: true) }
    switch kind {
    case "pixel-bounce":                          // hopping, in blocks as it lands
      let r = (s / 0.9).truncatingRemainder(dividingBy: 1), u = r < 0 ? r + 1 : r
      f.dy -= 4 * u * (1 - u) * 0.5 * size
      if abs(u - 0.5) > 0.32 { f.pixel = max(f.pixel, 0.1 * size) }
    case "trail":                                 // round a figure of eight, its copies trailing behind (drawn by TextAnimationEffects)
      let at = TextAnimationEffects.trailPath(s)
      f.dx += at.x * size; f.dy += at.y * size
    case "font-change":                           // its own font, then each of the others in turn, a few a second
      let all = [own ?? Graphics.textFonts[0].name] + TextAnimationEffects.fonts.filter { $0 != own }
      let step = Int((s / 0.3).rounded(.down)) % all.count
      if step > 0 { f.font = all[(step + all.count) % all.count] }
    default: break
    }
  }
}
