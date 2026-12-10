// The video's cover: a frame of the cut, or a photo, with texts, stickers and photos over it. It's the video's picture
// in VidAgent and an image saved next to the video in Photos (to pick as the cover when posting), not part of the
// video: the render leaves it out. Kept in the edit as `cover`; the app draws it (CoverPainter) and keeps the picture
// next to the video.
import Foundation
import CoreGraphics
import CoreText

public struct Cover: Codable, Equatable, Sendable {
  /// The frame: timeline seconds of the cut, and the clip and its second it was picked from (`pick`), so a cut trimmed or
  /// reordered since still finds the same footage (`frame(in:)`).
  public var time: Double?
  public var clip: String?
  public var at: Double?
  /// An uploaded picture in place of a frame: a photo in the project (its id).
  public var picture: String?
  /// What's on it, back to front.
  public var layers: [Layer]
  /// Made by VidAgent (the default: the sharpest frame of the opening with its first words), not by hand.
  public var auto: Bool?

  public init(time: Double? = nil, picture: String? = nil, layers: [Layer] = [], auto: Bool? = nil) {
    self.time = time; self.picture = picture; self.layers = layers; self.auto = auto
  }

  enum CodingKeys: String, CodingKey { case time, clip, at, picture, layers, auto }
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    time = try? c.decodeIfPresent(Double.self, forKey: .time)
    clip = try? c.decodeIfPresent(String.self, forKey: .clip)
    at = try? c.decodeIfPresent(Double.self, forKey: .at)
    picture = try? c.decodeIfPresent(String.self, forKey: .picture)
    // one unreadable layer (written by a newer app, or by hand) is left out rather than losing the cover
    layers = (try? c.decodeIfPresent([Lenient<Layer>].self, forKey: .layers))?.compactMap(\.value) ?? []
    auto = try? c.decodeIfPresent(Bool.self, forKey: .auto)
  }

  /// A text, sticker, photo or shape on the cover.
  public struct Layer: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable { case text, sticker, photo, shape }
    public var id: String
    public var kind: Kind
    /// Its middle, as a share of the frame's width and height (past 0…1 it runs off the edge).
    public var x: Double, y: Double
    /// A text's size (its font size) or a sticker's, photo's or shape's width, as a share of the frame's width.
    public var size: Double
    /// Turned clockwise, in degrees.
    public var rotate: Double?
    /// Mirrored left to right, or upside down.
    public var flipX: Bool?, flipY: Bool?
    /// 0…1; nil for 1.
    public var opacity: Double?
    /// A text's words, a line per line, and its look as a timeline text has it (EditDocument.TextBlock); a shape's fill
    /// is `color` (white without).
    public var text: String?
    public var font: String?, color: String?, style: String?, align: String?, edge: String?
    /// A sticker: its id in the library. A sticker's or photo's picture: its address, or a photo's id in the project.
    public var sticker: String?
    public var image: String?
    /// A photo with its background taken out (Remove BG).
    public var cutout: Bool?
    /// A text's richer look (a text template's: CoverText draws it), and the template it came from.
    public var look: Look?
    public var template: String?
    /// A shape: which (Cover.shapes), its box's width over its height (none: the shape's own, ShapeSticker.aspect),
    /// whether it's filled (false: no fill, only its outline), and its outline's colour ("#rrggbb", black without) and
    /// width (a share of the frame's width; none or 0: no outline), drawn inside its box.
    public var shape: String?
    public var aspect: Double?
    public var filled: Bool?
    public var stroke: String?, strokeWidth: Double?

    public init(id: String = Cover.newID(), kind: Kind, x: Double = 0.5, y: Double = 0.5, size: Double, text: String? = nil) {
      self.id = id; self.kind = kind; self.x = x; self.y = y; self.size = size; self.text = text
    }

    enum CodingKeys: String, CodingKey { case id, kind, x, y, size, rotate, flipX, flipY, opacity, text, font, color, style, align, edge, sticker, image, cutout, look, template,
                                             shape, aspect, filled, stroke, strokeWidth }
    public init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      kind = try c.decode(Kind.self, forKey: .kind)
      id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? Cover.newID()
      x = (try? c.decodeIfPresent(Double.self, forKey: .x)) ?? 0.5
      y = (try? c.decodeIfPresent(Double.self, forKey: .y)) ?? 0.5
      size = (try? c.decodeIfPresent(Double.self, forKey: .size)) ?? (kind == .text ? Cover.textSize : 0.4)
      rotate = try? c.decodeIfPresent(Double.self, forKey: .rotate)
      flipX = try? c.decodeIfPresent(Bool.self, forKey: .flipX)
      flipY = try? c.decodeIfPresent(Bool.self, forKey: .flipY)
      opacity = try? c.decodeIfPresent(Double.self, forKey: .opacity)
      text = try? c.decodeIfPresent(String.self, forKey: .text)
      font = try? c.decodeIfPresent(String.self, forKey: .font)
      color = try? c.decodeIfPresent(String.self, forKey: .color)
      style = try? c.decodeIfPresent(String.self, forKey: .style)
      align = try? c.decodeIfPresent(String.self, forKey: .align)
      edge = try? c.decodeIfPresent(String.self, forKey: .edge)
      sticker = try? c.decodeIfPresent(String.self, forKey: .sticker)
      image = try? c.decodeIfPresent(String.self, forKey: .image)
      cutout = try? c.decodeIfPresent(Bool.self, forKey: .cutout)
      look = try? c.decodeIfPresent(Look.self, forKey: .look)
      template = try? c.decodeIfPresent(String.self, forKey: .template)
      shape = try? c.decodeIfPresent(String.self, forKey: .shape)
      aspect = try? c.decodeIfPresent(Double.self, forKey: .aspect)
      filled = try? c.decodeIfPresent(Bool.self, forKey: .filled)
      stroke = try? c.decodeIfPresent(String.self, forKey: .stroke)
      strokeWidth = try? c.decodeIfPresent(Double.self, forKey: .strokeWidth)
    }

    /// Its lines (a text's).
    public var lines: [String] { (text ?? "").components(separatedBy: "\n") }

    /// A new shape from a Shapes tile: `kind` at its own size (ShapeSticker.size) in the middle, filled in `color`, or
    /// (`outline`) only its outline, in that colour.
    public static func shape(_ kind: String, color: String? = nil, outline: Bool = false) -> Layer {
      var l = Layer(kind: .shape, size: ShapeSticker.size(kind))
      l.shape = kind
      let hex = color.flatMap { Graphics.color(hex: $0) == nil ? nil : $0.lowercased() }
      if outline {
        l.filled = false
        l.stroke = hex ?? "#ffffff"
        l.strokeWidth = Cover.shapeStroke
      } else if hex != "#ffffff" {
        l.color = hex
      }
      return l
    }

    /// A shape's box, width over height: its own `aspect`, else its kind's (kept to 0.02–60).
    public var shapeAspect: Double {
      let a = aspect ?? ShapeSticker.aspect(shape ?? "square")
      return a.isFinite && a > 0 ? min(60, max(0.02, a)) : 1
    }
    /// A shape's height as a share of a `frame`'s height.
    public func shapeHeight(frame: CGSize) -> Double {
      guard frame.width > 0, frame.height > 0 else { return 0 }
      return size * frame.width / shapeAspect / frame.height
    }
    /// A shape's box set to `width` (a share of the frame's width) by `height` (of its height), its middle kept.
    public mutating func setShapeBox(width: Double, height: Double, frame: CGSize) {
      guard width.isFinite, height.isFinite, width > 0, height > 0, frame.width > 0, frame.height > 0 else { return }
      size = min(3, max(0.01, width))
      let a = (min(60, max(0.02, size * frame.width / (height * frame.height))) * 1000).rounded() / 1000
      aspect = abs(a - ShapeSticker.aspect(shape ?? "square")) < 0.0005 ? nil : a
    }
  }

  /// The shapes a cover has (Stickers › Shapes): the timeline's (ShapeSticker.kinds) with a star and a burst.
  public static let shapes = ["square", "rounded", "circle", "star", "burst", "triangle", "line", "arrow"]
  /// An outlined shape's outline when it's added: about 22 px on a 1080-wide frame.
  public static let shapeStroke = 0.02

  /// A text's look beyond the four of a timeline text's (a text template's, from the caption looks): its fill (a colour
  /// or a gradient), up to two outlines, a shadow, a glow, a box behind each line, its letters' case and spacing, a slant.
  /// Sizes are shares of the font size (em).
  public struct Look: Codable, Equatable, Sendable {
    public var fill: String?
    /// How much of the letters' fill shows (0–1, none: all of it): at 0 the letters are hollow, their outlines rings
    /// round them, their shadow and glow as they were. The fill's colour, gradient, picture and the shadows inside the
    /// letters fade together; the whole text's Opacity is the text's.
    public var fillOpacity: Double?
    /// Top to bottom at `angle` 180 (degrees, as CSS: 90 is left to right).
    public var gradient: [String]?
    public var angle: Double?
    public var outline: Double?, outlineColor: String?
    /// A second outline round the first.
    public var outline2: Double?, outline2Color: String?
    /// x, y and blur.
    public var shadow: [Double]?, shadowColor: String?
    public var glow: Double?, glowColor: String?
    /// How the glow is drawn (Styles › Glow's tiles): none, a soft halo all round the letters; "rays", streaks fanning
    /// out from the text's middle round a tighter halo (`glowRays`). One it doesn't know is drawn soft.
    public var glowStyle: String?
    /// The rayed glow (`glowStyle`).
    public static let glowRays = "rays"
    /// How far a rayed glow's streaks reach at strength `glow` (0…2): the letters laid out to this much further from
    /// the text's middle than they are.
    public static func rayReach(_ glow: Double) -> Double { glow.isFinite ? min(2.4, max(0, glow) * 2.3) : 0 }
    /// Behind each line: its colour, corner radius and padding (x, y).
    public var box: String?, boxRadius: Double?, boxPad: [Double]?
    /// "letter": a box behind each letter instead (as wide as its ink, as tall as its line, with the same padding): a
    /// tile behind each letter, as on a ransom note.
    public var boxEach: String?
    /// The boxes' colours one a box in turn (each letter's by its place in the text, a line break counting as one; each
    /// line's by its line), in place of `box`'s, which they still need.
    public var boxColors: [String]?
    /// A picture laid in each box, over its colour: repeating every `scale` em (no `each`), or stretched over each box
    /// (`each` "box": with `fit` "keep" at its own shape, at the box's top), or laid along it keeping its shape (`each`
    /// "band"); blended as a Picture is ("mask": the box's colour kept only where its shapes are, so a torn paper or
    /// scribbled box; "own": in the picture's own colours).
    public var boxPicture: Picture?
    /// Boxes behind each letter set unevenly, as scraps on a ransom note: each moved up or down and made taller by up
    /// to this much (em, 0–0.3), a fixed amount for each letter's place in the text.
    public var boxJitter: Double?
    /// A letter's own share of `boxJitter` (−1…1 to move it; its size, 0…1, to make it taller): its place through
    /// MurmurHash3's 32-bit finaliser, in whole numbers that wrap at 32 bits.
    public static func jitter(_ place: Int) -> (move: Double, grow: Double) {
      var h = (UInt32(truncatingIfNeeded: place) &+ 1) &* 0x9E3779B1     // (from 1: a place of 0 would hash to 0)
      h ^= h >> 15; h = h &* 0x85EBCA77; h ^= h >> 13; h = h &* 0xC2B2AE3D; h ^= h >> 16
      return (Double(h % 2001) / 1000 - 1, Double((h >> 16) % 2001) / 1000 - 1)
    }
    /// Moving: the look drawn in `steps` steps that follow each other `rate` times a second, round and round from when
    /// the text appears; at each step its repeating pictures (no `each`) are laid moved on, so sparkles twinkle, fire
    /// flickers and glitter glints. Strips, boxes and pictures fitted to each letter stay still. With a `drift` they
    /// move steadily instead: so many whole tiles right and down over one round ([0, 1] falls a tile, [1, 0] sweeps
    /// one across), an even share at each step, so leaves fall and a light sweeps and the round ends where it began.
    public var move: Move?
    public struct Move: Codable, Equatable, Sendable {
      public var steps: Int
      public var rate: Double
      public var drift: [Double]?
      public init(steps: Int, rate: Double, drift: [Double]? = nil) { self.steps = steps; self.rate = rate; self.drift = drift }
      /// Read leniently (an AI may send 2.5 steps, or leave the rate out): a wrong or missing number takes the usual one,
      /// so a text's look is never what stops an edit being read.
      public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        steps = (try? c.decode(Int.self, forKey: .steps)) ?? (try? c.decode(Double.self, forKey: .steps)).flatMap { $0.isFinite ? Int($0) : nil } ?? 4
        rate = (try? c.decode(Double.self, forKey: .rate)).flatMap { $0.isFinite ? $0 : nil } ?? 6
        drift = (try? c.decode([Double].self, forKey: .drift)).flatMap { $0.count == 2 && $0.allSatisfy(\.isFinite) ? $0 : nil }
      }
    }
    /// How far back a step lays the look's repeating pictures, in shares of a tile each way (0 ..< 1; none for a look
    /// that doesn't move): with a `drift`, the step's even share of it; without, a share that comes out unlike the
    /// last at each step (the golden ratio's), so they jump.
    public func tileShift(step: Int) -> (x: Double, y: Double) {
      guard let m = move?.boundedMove else { return (0, 0) }
      let on = Double(step)
      guard let d = m.drift else { return ((on * 0.618).truncatingRemainder(dividingBy: 1), (on * 0.382).truncatingRemainder(dividingBy: 1)) }
      let unit = { (v: Double) in v - v.rounded(.down) }
      return (unit(-on * d[0] / Double(m.steps)), unit(-on * d[1] / Double(m.steps)))
    }
    /// A moving effect drawn anew each frame round the letters, in the editor's preview, the Effects tiles and the saved
    /// video alike (TextAnimationEffects.applyLook): "flames", cartoon flames licking up behind the letters; "burning",
    /// the letters in a real fire, embers rising; "electric", the glow surging and dimming unevenly. Texts
    /// only: a cover is a still and draws the look without it. One it doesn't know is drawn without it.
    public var fx: String?
    /// How many steps a moving look goes through (`step(at:)` is one of 0 ..< this); 1 for one that doesn't move.
    public var stepCount: Int { move?.boundedMove.map { max(1, $0.steps) } ?? 1 }
    /// Which of its steps a moving look is at, `seconds` after its text appears (0 for one that doesn't move).
    public func step(at seconds: Double) -> Int {
      guard let m = move?.boundedMove, m.steps > 1, seconds.isFinite else { return 0 }
      let k = Int(floor(max(0, seconds) * m.rate + 1e-6))     // (a step starts on its moment, not a hair after: 1.4 − 1 is 0.3999…)
      return k % m.steps
    }
    /// "upper" or "lower".
    public var letterCase: String?
    public var spacing: Double?
    /// Degrees the letters lean (a sloped italic).
    public var slant: Double?
    /// A wide soft haze behind the letters, how strong and its colour.
    public var haze: Double?, hazeColor: String?
    /// A 3D side: how deep (em) and its colour.
    public var depth: Double?, depthColor: String?
    /// Sparkles round the letters: how many, and their colour.
    public var sparkle: Int?, sparkleColor: String?
    /// A picture behind each line (TextArt's effects).
    public var art: String?
    /// More shadows under the letters, the nearest first: each the letters (with their outlines) cast again in one flat
    /// colour, hard-edged unless it has a blur (a stack of them reads as a 3D drop, a soft one with no offset as a glow).
    public var shadows: [Shade]?
    /// More outlines round the first two, each round the last.
    public var outlines: [Ring]?
    /// Shadows inside the letters, the top one first: each a copy of the letters moved by its `x` and `y` and laid over
    /// their fill, kept inside them, so a strip of the fill shows along the edges it moved away from (blurred by its
    /// `blur`, grown by its `spread`; its outlines aren't drawn). A negative `spread` shrinks the copy, so with no offset
    /// a band of what's under it shows all along the letters' inner edge: an outline drawn inside the letters.
    public var innerShadows: [Shade]?
    /// "letter": the gradient runs through each letter on its own (top to bottom of each, at `angle`), not the whole text.
    /// "cycle": its colours go one a letter in turn, by the letter's place in the text (a line break counts as one), so
    /// each letter is one plain colour (a rainbow of letters); the same for a ring's or shadow's `each`.
    public var gradientEach: String?
    /// Where each of the gradient's colours sits, 0–1 along it (evenly spread without).
    public var gradientStops: [Double]?
    /// A picture inside the letters (TextTextures: its name), over the fill or gradient, repeating every `textureScale`
    /// em, `textureOpacity` strong (0–1), laid on as it is or, `textureBlend` "overlay", lending the fill its light and
    /// shade while the fill keeps its colour.
    public var texture: String?, textureScale: Double?, textureOpacity: Double?, textureBlend: String?
    /// "letter": the picture fitted to each letter's box (`textureScale` times it) rather than repeating across the text.
    public var textureEach: String?
    /// The picture inside the letters laid only on every so-manyth letter, from the first (2–8; Picture.every).
    public var textureEvery: Count?
    /// Stitches: a dashed line inside each letter, following its outline `inset` em in from the edge, `width` em thick,
    /// in dashes `dash[0]` em long with gaps `dash[1]` em (each of a letter's outlines dashed from where it starts), in
    /// `color`: stitched letters, a sewn patch.
    public var stitch: Stitch?
    public struct Stitch: Codable, Equatable, Sendable {
      public var color: String
      public var width: Double, inset: Double
      public var dash: [Double]
      public init(color: String, width: Double, inset: Double, dash: [Double]) { self.color = color; self.width = width; self.inset = inset; self.dash = dash }
      /// Read leniently: a part missing or of the wrong kind reads as one the look's bounds drop (no colour, no dashes),
      /// so a half-written stitch draws nothing rather than stopping the edit being read.
      public init(from decoder: Decoder) throws {
        let c = try? decoder.container(keyedBy: CodingKeys.self)
        color = (try? c?.decode(String.self, forKey: .color)) ?? ""
        width = (try? c?.decode(Double.self, forKey: .width)) ?? 0
        inset = (try? c?.decode(Double.self, forKey: .inset)) ?? 0
        dash = (try? c?.decode([Double].self, forKey: .dash)) ?? []
      }
    }
    /// A whole number read leniently (an AI may send 2.5 or "5"): the number where it is one, else 0, which a look's
    /// bounds drop, so a count is never what stops an edit being read.
    public struct Count: Codable, Equatable, Sendable, ExpressibleByIntegerLiteral {
      public var value: Int
      public init(_ value: Int) { self.value = value }
      public init(integerLiteral value: Int) { self.value = value }
      public init(from decoder: Decoder) throws {
        let c = try? decoder.singleValueContainer()
        if let n = try? c?.decode(Int.self) { value = n }
        else if let d = try? c?.decode(Double.self), d.isFinite, d == d.rounded(), abs(d) < 1000 { value = Int(d) }
        else { value = 0 }
      }
      public func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(value) }
    }

    /// A picture laid over a colour or gradient (TextTextures: its name): repeating every `scale` em, fitted to each
    /// letter's box (`each` "letter", `scale` times the letter), or stretched over each line's box grown by `scale` em
    /// all round (`each` "line": a torn paper strip behind each line), or laid along each line's box the same way, its
    /// ends at the box's ends (each as wide as the picture is tall) and its middle repeated between (`each` "band": a
    /// checked or dotted box, whose pattern keeps its shape on a short line and a long one), `opacity` strong (0–1), laid on as it is or blended
    /// ("overlay", "screen", "softLight", "multiply"), or "mask": a stencil of shapes (a PNG's see-through parts) that keeps
    /// the colour under it only where its shapes are, or "own": cut the same way but in the picture's own colours (leaves,
    /// paint in many colours, paper). `every` (2–8): a repeating picture laid only on every so-manyth letter, from the
    /// first, by the letter's place in the text as colours in turn go (`each` "cycle"): a check on one letter in five.
    /// `fit` "keep" (a box's picture stretched over each box, `each` "box"): it keeps its own shape instead, as tall as
    /// the box unless that would make it wider than the box (then as wide), across the box's middle and at its top, and
    /// the box is drawn only under it: a sticker that stays a sticker on a narrow letter.
    public struct Picture: Codable, Equatable, Sendable {
      public var texture: String
      public var scale: Double?, opacity: Double?, blend: String?, each: String?
      public var every: Count?
      public var fit: String?
      public init(texture: String, scale: Double? = nil, opacity: Double? = nil, blend: String? = nil, each: String? = nil, every: Count? = nil, fit: String? = nil) {
        self.texture = texture; self.scale = scale; self.opacity = opacity; self.blend = blend; self.each = each; self.every = every; self.fit = fit
      }
      /// Where a picture with `fit` "keep" goes in `box` (y down), for a picture `size` big: its own shape, as tall as the
      /// box or as wide, whichever is less, across the box's middle and at its top.
      public static func kept(_ size: CGSize, in box: CGRect) -> CGRect {
        guard size.width > 0, size.height > 0, box.width > 0, box.height > 0 else { return box }
        let aspect = size.width / size.height, h = Swift.min(box.height, box.width / aspect), w = h * aspect
        return CGRect(x: box.midX - w / 2, y: box.minY, width: w, height: h)
      }
    }

    /// An outline: how wide it is round what it's drawn round (em), and its colour ("#rrggbb" or "#rrggbbaa"), or a
    /// gradient in its place (its `gradient` colours at `stops` 0–1, at CSS `angle`, through each letter when `each` is
    /// "letter", else the whole text; one a letter in turn when `each` is "cycle").
    public struct Ring: Codable, Equatable, Sendable {
      public var width: Double
      public var color: String
      public var gradient: [String]?, stops: [Double]?, angle: Double?, each: String?
      /// A picture over its colour or gradient.
      public var picture: Picture?
      /// A shadow's own outline drawn soft (em, 0–2: the blur of its edge and what's in it, as a shadow's `blur`), for
      /// smoke and fuzz round the letters; unset, it's sharp.
      public var blur: Double?
      public init(width: Double, color: String, gradient: [String]? = nil, stops: [Double]? = nil, angle: Double? = nil, each: String? = nil, picture: Picture? = nil,
                  blur: Double? = nil) {
        self.width = width; self.color = color; self.gradient = gradient; self.stops = stops; self.angle = angle; self.each = each; self.picture = picture
        self.blur = blur
      }
    }

    /// One of a look's `shadows`: how far right and down it sits, its blur and how far what's cast is grown first, all
    /// round (em), its colour ("#rrggbb", or "#rrggbbaa" for one that's see-through), and outlines of its own round what's
    /// cast, each round the last (sharp even when the shadow is soft).
    public struct Shade: Codable, Equatable, Sendable {
      public var x: Double, y: Double
      public var blur: Double?
      public var spread: Double?
      public var color: String
      public var outlines: [Ring]?
      /// A gradient in place of its colour, as a Ring's.
      public var gradient: [String]?, stops: [Double]?, angle: Double?, each: String?
      /// An extruded side: what it casts is swept this far right and down (em) from where it sits, a solid 3D block.
      public var extrude: [Double]?
      /// A picture over its colour or gradient.
      public var picture: Picture?
      /// Stamped (em, 0.05–3): the shadow casts no letters; its `picture` is drawn once on each letter instead, at its own
      /// shape, its longer side this long, its middle at the letter's (the middle of the letter's ink across, of its line's
      /// box down) moved by the shadow's `x` and `y`: crowns, hearts, caps, a sticker on each letter. In its own colours,
      /// or with `blend` "mask" in the shadow's colour cut to its shapes; on every so-manyth letter with the picture's
      /// `every`. Its blur, spread, outlines, gradient and extrude are not drawn.
      public var stamp: Double?
      /// A stamped shadow drawn over the letters (with their outlines and the shadows inside them) instead of under them:
      /// leaves on a letter, icing on its top, a leafy top on a fruit letter.
      public var over: Bool?
      public init(x: Double, y: Double, blur: Double? = nil, spread: Double? = nil, color: String, outlines: [Ring]? = nil,
                  gradient: [String]? = nil, stops: [Double]? = nil, angle: Double? = nil, each: String? = nil, extrude: [Double]? = nil,
                  picture: Picture? = nil, stamp: Double? = nil, over: Bool? = nil) {
        self.x = x; self.y = y; self.blur = blur; self.spread = spread; self.color = color; self.outlines = outlines
        self.gradient = gradient; self.stops = stops; self.angle = angle; self.each = each; self.extrude = extrude; self.picture = picture
        self.stamp = stamp; self.over = over
      }
      /// Whether this is a stamped shadow (a picture on each letter), with a picture to stamp.
      public var stamped: Bool { (stamp ?? 0) > 0 && picture != nil }
    }

    public init(fill: String? = nil, gradient: [String]? = nil, angle: Double? = nil, outline: Double? = nil, outlineColor: String? = nil,
                outline2: Double? = nil, outline2Color: String? = nil, shadow: [Double]? = nil, shadowColor: String? = nil,
                glow: Double? = nil, glowColor: String? = nil, glowStyle: String? = nil, box: String? = nil, boxRadius: Double? = nil, boxPad: [Double]? = nil,
                letterCase: String? = nil, spacing: Double? = nil, slant: Double? = nil,
                haze: Double? = nil, hazeColor: String? = nil, depth: Double? = nil, depthColor: String? = nil, sparkle: Int? = nil, sparkleColor: String? = nil, art: String? = nil,
                shadows: [Shade]? = nil, outlines: [Ring]? = nil, innerShadows: [Shade]? = nil, gradientEach: String? = nil, gradientStops: [Double]? = nil,
                texture: String? = nil, textureScale: Double? = nil, textureOpacity: Double? = nil, textureBlend: String? = nil, textureEach: String? = nil,
                boxEach: String? = nil, boxColors: [String]? = nil, boxPicture: Picture? = nil, move: Move? = nil, fx: String? = nil, boxJitter: Double? = nil,
                textureEvery: Count? = nil) {
      self.fill = fill; self.gradient = gradient; self.angle = angle; self.outline = outline; self.outlineColor = outlineColor
      self.outline2 = outline2; self.outline2Color = outline2Color; self.shadow = shadow; self.shadowColor = shadowColor
      self.glow = glow; self.glowColor = glowColor; self.glowStyle = glowStyle; self.box = box; self.boxRadius = boxRadius; self.boxPad = boxPad
      self.letterCase = letterCase; self.spacing = spacing; self.slant = slant
      self.haze = haze; self.hazeColor = hazeColor; self.depth = depth; self.depthColor = depthColor; self.sparkle = sparkle; self.sparkleColor = sparkleColor
      self.art = art; self.shadows = shadows; self.outlines = outlines; self.innerShadows = innerShadows; self.gradientEach = gradientEach; self.gradientStops = gradientStops
      self.texture = texture; self.textureScale = textureScale; self.textureOpacity = textureOpacity; self.textureBlend = textureBlend; self.textureEach = textureEach
      self.boxEach = boxEach; self.boxColors = boxColors; self.boxPicture = boxPicture; self.move = move; self.fx = fx; self.boxJitter = boxJitter
      self.textureEvery = textureEvery
    }
  }

  /// The frame at timeline second `t` of `cut` (in place of an uploaded picture): kept as that second and as the clip
  /// and its second there.
  public mutating func pick(_ t: Double, in cut: TimelineCut) {
    time = t
    picture = nil
    if let i = cut.index(at: min(max(0, t), max(0, cut.duration - 0.001))), cut.pieces.indices.contains(i) {
      let p = cut.pieces[i]
      clip = p.clip
      at = p.source(at: t - cut.starts[i])
    } else {
      clip = nil; at = nil
    }
  }

  /// Where the frame is on `cut`, in timeline seconds: on its clip and second where the cut still has them (the
  /// footage it was picked from, wherever that is now), else at `time`. Footage the cut shows more than once (a piece
  /// duplicated, with its own crop or filter) is the showing nearest `time`: the one picked while the cut is as it was.
  public func frame(in cut: TimelineCut) -> Double {
    let last = max(0, cut.duration - 0.01), picked = time ?? 0
    guard let clip, let at else { return min(max(0, picked), last) }
    let starts = cut.starts
    let showings = cut.pieces.indices.compactMap { i -> Double? in
      let p = cut.pieces[i]
      guard p.clip == clip, at >= p.a - 0.0005, at < p.b + 0.0005 else { return nil }
      return starts[i] + p.offset(of: at)
    }
    let t = showings.min { abs($0 - picked) < abs($1 - picked) } ?? picked
    return min(max(0, t), last)
  }

  /// A new layer's id.
  public static func newID() -> String { String(UUID().uuidString.prefix(8)).lowercased() }
  /// A new text's size: about 80 px on a 1080-wide frame.
  public static let textSize = 0.075

  /// The cover from an edit's `cover` (JSON), nil without one.
  public init?(json: Any?) {
    guard let o = json as? [String: Any], let d = try? JSONSerialization.data(withJSONObject: o),
          let c = try? JSONDecoder().decode(Cover.self, from: d) else { return nil }
    self = c
  }

  /// As the edit keeps it.
  public var json: [String: Any] {
    let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
    return (try? e.encode(self)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
  }

  /// Which cover this is, for knowing whether a picture drawn of it is still current.
  public var fingerprint: String {
    let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
    let d = (try? e.encode(self)) ?? Data()
    var h1: UInt64 = 0xcbf29ce484222325, h2: UInt64 = 0x84222325cbf29ce4
    for b in d { h1 = (h1 ^ UInt64(b)) &* 0x100000001b3; h2 = (h2 ^ UInt64(b)) &* 0x1000193 }
    return String(h1, radix: 36) + String(h2, radix: 36)
  }

  /// The default cover's words: what's said first (its first sentence, at most seven words), a few words a line;
  /// nil when nothing is said.
  public static func hook(_ words: [String]) -> String? {
    var picked: [String] = []
    for raw in words {
      let w = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !w.isEmpty else { continue }
      picked.append(w)
      if picked.count == 7 || w.last.map({ ".!?".contains($0) }) == true { break }
    }
    guard !picked.isEmpty else { return nil }
    // a full stop or a trailing comma isn't needed on a cover; a question or an exclamation is part of it
    if var last = picked.popLast() {
      while let c = last.last, ".,;:".contains(c) { last.removeLast() }
      if !last.isEmpty { picked.append(last) }
    }
    guard !picked.isEmpty else { return nil }
    var lines: [String] = [], line = ""
    for w in picked {
      if !line.isEmpty, line.count + 1 + w.count > 16 { lines.append(line); line = w } else { line += line.isEmpty ? w : " " + w }
    }
    if !line.isEmpty { lines.append(line) }
    return lines.joined(separator: "\n")
  }
}

/// A value decoded where it can be, nil where it can't (one bad item in a list).
struct Lenient<T: Decodable>: Decodable {
  let value: T?
  init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

/// Draws a cover: in the editor (each layer's picture) and as the picture kept with the video (the whole cover).
public enum CoverPainter {
  /// A text layer's picture on a frame `frameWidth` pixels wide, in its look (Graphics.textBlock), with `margin` pixels
  /// of room around the words on every side (for the label's soft edge and an outline).
  public static func text(_ l: Cover.Layer, frameWidth: Double) -> (image: CGImage, margin: Double)? {
    let lines = l.lines
    guard l.kind == .text, lines.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else { return nil }
    if let look = l.look { return CoverText.draw(l, look: look, frameWidth: frameWidth) }
    var b = EditDocument.TextBlock(lines: lines, size: max(4, l.size * frameWidth), top: 0, from: 0, to: 1)
    b.font = l.font; b.color = l.color; b.style = l.style; b.align = l.align; b.edge = l.edge
    let widest = Graphics.lineWidths(b).max() ?? 0
    let margin = 40.0
    let w = Int(ceil(widest + 2 * 0.34 * b.size + 2 * margin))
    guard let r = Graphics.textBlock(b, frameW: w, fit: false) else { return nil }   // (as wide as its words: not wrapped to it)
    return (r.image, margin)
  }

  /// A shape layer's box on a frame `frameWidth` pixels wide, in pixels: its width (`size`) by that over its aspect.
  public static func shapeSize(_ l: Cover.Layer, frameWidth: Double) -> CGSize {
    let w = max(1, l.size * frameWidth)
    return CGSize(width: w, height: max(1, w / l.shapeAspect))
  }

  /// A shape layer's picture on a frame `frameWidth` pixels wide (shapeSize big, at most 4096 px a side: drawn smaller
  /// and laid at its size), see-through round it: its path (ShapeSticker's, a star and a burst too) filled in its colour
  /// unless it's unfilled, and its outline drawn over that inside the box, so a box the frame's size is a border. Nil for
  /// a shape it doesn't know, or one with neither fill nor outline.
  public static func shape(_ l: Cover.Layer, frameWidth: Double) -> CGImage? {
    guard l.kind == .shape, let kind = l.shape, Cover.shapes.contains(kind) else { return nil }
    let full = shapeSize(l, frameWidth: frameWidth)
    let k = min(1, 4096 / max(full.width, full.height))
    let w = max(1, (full.width * k).rounded(.up)), h = max(1, (full.height * k).rounded(.up))
    let line = max(0, min((l.strokeWidth ?? 0) * frameWidth * k, min(w, h) / 2))
    let fills = l.filled != false
    guard fills || line > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
          let ctx = CGContext(data: nil, width: Int(w), height: Int(h), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.translateBy(x: 0, y: h); ctx.scaleBy(x: 1, y: -1)   // top down, as the path is
    // (in sRGB, as "#rrggbb" means: CGColor(red:green:blue:) would be Generic RGB)
    func color(_ hex: String?, _ none: UInt32) -> CGColor {
      let rgb = (hex.flatMap { $0.count == 7 && $0.hasPrefix("#") ? UInt32($0.dropFirst(), radix: 16) : nil }) ?? none
      return CGColor(colorSpace: space, components: [Double(rgb >> 16 & 0xFF) / 255, Double(rgb >> 8 & 0xFF) / 255, Double(rgb & 0xFF) / 255, 1])
        ?? CGColor(gray: Double(none & 0xFF) / 255, alpha: 1)
    }
    // the path inside the box by half the outline, so the outline's outer edge is the box's
    let inset = line / 2
    var move = CGAffineTransform(translationX: inset, y: inset)
    let path = ShapeSticker.path(EditDocument.StickerShape(kind: kind), w: max(0, w - line), h: max(0, h - line)).copy(using: &move)
                 ?? CGMutablePath()
    if fills {
      ctx.addPath(path)
      ctx.setFillColor(color(l.color, 0xFFFFFF))
      ctx.fillPath()
    }
    if line > 0 {
      ctx.addPath(path)
      ctx.setStrokeColor(color(l.stroke, 0x000000))
      ctx.setLineWidth(line)
      // (square corners stay square; a point's corner is rounded, so it stays inside the box)
      ctx.setLineJoin(kind == "square" || kind == "line" ? .miter : .round)
      ctx.strokePath()
    }
    return ctx.makeImage()
  }

  /// The cover at `size` pixels: `base` (the frame or the uploaded picture) filling it, then its layers back to front,
  /// a sticker's or photo's picture from `image`.
  public static func draw(_ c: Cover, base: CGImage?, size: CGSize, image: (Cover.Layer) -> CGImage? = { _ in nil }) -> CGImage? {
    let W = Int(size.width.rounded()), H = Int(size.height.rounded())
    guard W > 0, H > 0, let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    else { return nil }
    ctx.translateBy(x: 0, y: CGFloat(H)); ctx.scaleBy(x: 1, y: -1)   // top-left origin, y down
    ctx.interpolationQuality = .high
    ctx.setFillColor(CGColor(gray: 0, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
    if let base { upright(ctx, base, in: fill(CGSize(width: base.width, height: base.height), CGSize(width: W, height: H))) }
    for l in c.layers {
      let pic: CGImage?, box: CGSize
      switch l.kind {
      case .text:
        guard let t = text(l, frameWidth: Double(W)) else { continue }
        pic = t.image; box = CGSize(width: t.image.width, height: t.image.height)
      case .sticker, .photo:
        guard let img = image(l), img.width > 0 else { continue }
        let w = l.size * Double(W)
        pic = img; box = CGSize(width: w, height: w * Double(img.height) / Double(img.width))
      case .shape:
        guard let img = shape(l, frameWidth: Double(W)) else { continue }
        pic = img; box = shapeSize(l, frameWidth: Double(W))
      }
      guard let pic else { continue }
      ctx.saveGState()
      ctx.translateBy(x: l.x * Double(W), y: l.y * Double(H))
      ctx.rotate(by: (l.rotate ?? 0) * .pi / 180)
      ctx.scaleBy(x: l.flipX == true ? -1 : 1, y: l.flipY == true ? -1 : 1)
      ctx.setAlpha(min(1, max(0, l.opacity ?? 1)))
      upright(ctx, pic, in: CGRect(x: -box.width / 2, y: -box.height / 2, width: box.width, height: box.height))
      ctx.restoreGState()
    }
    return ctx.makeImage()
  }

  /// `inner` scaled to cover `outer`, centred.
  public static func fill(_ inner: CGSize, _ outer: CGSize) -> CGRect {
    guard inner.width > 0, inner.height > 0 else { return CGRect(origin: .zero, size: outer) }
    let s = max(outer.width / inner.width, outer.height / inner.height)
    let w = inner.width * s, h = inner.height * s
    return CGRect(x: (outer.width - w) / 2, y: (outer.height - h) / 2, width: w, height: h)
  }

  /// An image drawn the right way up into a context whose y goes down.
  private static func upright(_ ctx: CGContext, _ img: CGImage, in r: CGRect) {
    ctx.saveGState()
    ctx.translateBy(x: r.minX, y: r.maxY); ctx.scaleBy(x: 1, y: -1)
    ctx.draw(img, in: CGRect(origin: .zero, size: r.size))
    ctx.restoreGState()
  }
}

extension Cover.Look.Move {
  /// Kept to what a look can draw: 2–16 steps, 1–30 a second, a drift of whole tiles (up to 3 each way; none when it's
  /// not two numbers or goes nowhere).
  var boundedMove: Cover.Look.Move? {
    guard rate.isFinite else { return nil }
    var whole: [Double]?
    if let drift, drift.count == 2, drift.allSatisfy(\.isFinite) {
      let d = drift.map { Swift.min(3, Swift.max(-3, $0.rounded(.towardZero))) }
      if d != [0, 0] { whole = d }
    }
    return Cover.Look.Move(steps: Swift.min(16, Swift.max(2, steps)), rate: Swift.min(30, Swift.max(1, rate)), drift: whole)
  }
}
