// Mask: a piece shows only inside a shape, or only outside it when inverted, what's behind it showing elsewhere.
// Horizontal (one line, the side above it shows), Mirror (the band between two lines), Circle, Rectangle (round
// corners), Heart and Stars; each placed, sized, turned and feathered. Five more are the shapes an AI's old B-roll wore
// (Look.swift shapeMask): Arch, Slant, Slant left, Torn and Blob, so that B-roll can move onto the overlay lane looking
// the same. They draw, move, size, turn, feather and invert like the others, but aren't tiles in the Mask panel: a mask
// of one shows its own tile while it's on (`Kind.picked`). The mask sits on the piece's picture as it's framed (after
// its crop, before its Transform), so it moves, turns and flips with the picture. Its numbers are shares of that picture: the centre from its middle, the size of its width and height (×1000). Drawn once
// per shape and size with Core Graphics (small, then blurred for the feather and scaled up) and kept, so a playing clip
// costs one multiply a frame. The preview (TimelinePreview.drawn) and the render (Renderer.footage, photoPiece) both
// call `applied`, so they draw the same.
import Foundation
import CoreImage
import CoreGraphics
import Accelerate
import CoreText

extension EditDocument {
  /// A piece's Mask: a shape it shows through (`invert`: it shows round the shape instead).
  public struct ShapeMask: Codable, Sendable, Equatable, Hashable {
    /// horizontal | mirror | circle | rectangle | heart | star | text | pen, and the B-roll shapes arch | slant | slantLeft
    /// | torn | blob
    public var kind: String
    /// The centre, from the middle of the piece's picture as framed: shares of its width (right) and height (down).
    public var x: Double?, y: Double?
    /// The size, shares of the picture's width and height (Mirror: `h` is the band's thickness). Horizontal and Pen have none.
    public var w: Double?, h: Double?
    /// Degrees clockwise.
    public var rotate: Double?
    /// 0…100: how soft the edge is.
    public var feather: Double?
    /// 0…100: the rectangle's round corners (100: a corner a quarter of its short side round).
    public var corners: Double?
    /// -100…100: grows (> 0) or shrinks (< 0) the mask boundary before feathering (Mask › Pen's Expansion).
    public var expand: Double?
    /// The shape's inside hidden and the rest shown.
    public var invert: Bool?
    /// Text's words (lines split by a line break) and their font (a text's font name; none: the app's own): the picture
    /// shows inside their letters.
    public var text: String?, font: String?
    /// Pen's polygon vertices `[[u, v]…]` in shares of the framed picture (`(0, 0)` top-left, `(1, 1)` bottom-right), and
    /// whether the polygon is closed (`closed`, left out once it is).
    public var points: [[Double]]?
    public var closed: Bool?
    /// Torn's and Blob's seed: which tear, which wobble (a whole number; none: 0). An old B-roll moved onto the lane is
    /// given the one its box had (Look.swift tornPath, blobPath), so it tears the same.
    public var seed: Double?
    public init(kind: String, x: Double? = nil, y: Double? = nil, w: Double? = nil, h: Double? = nil, rotate: Double? = nil,
                feather: Double? = nil, corners: Double? = nil, expand: Double? = nil, invert: Bool? = nil,
                text: String? = nil, font: String? = nil, points: [[Double]]? = nil, closed: Bool? = nil, seed: Double? = nil) {
      self.kind = kind; self.x = x; self.y = y; self.w = w; self.h = h; self.rotate = rotate
      self.feather = feather; self.corners = corners; self.expand = expand; self.invert = invert
      self.text = text; self.font = font; self.points = points; self.closed = closed; self.seed = seed
    }
  }
}

public enum ShapeMasks {
  public static let penMostPoints = 64
  public static let expandRange = -100.0...100.0

  public enum Kind: String, CaseIterable, Sendable {
    case horizontal, mirror, circle, rectangle, heart, star, text, pen
    /// The shapes an AI's old B-roll wore (Look.swift shapeMask), so it can move onto the overlay lane looking the same.
    case arch, slant, slantLeft, torn, blob
    public var title: String {
      switch self {
      case .horizontal: "Horizontal"
      case .mirror: "Mirror"
      case .circle: "Circle"
      case .rectangle: "Rectangle"
      case .heart: "Heart"
      case .star: "Stars"
      case .text: "Text"
      case .pen: "Pen"
      case .arch: "Arch"
      case .slant: "Slant"
      case .slantLeft: "Slant left"
      case .torn: "Torn"
      case .blob: "Blob"
      }
    }
    /// The Mask panel's tiles. The B-roll shapes aren't among them: a mask of one is drawn and adjusted like the rest,
    /// and shows its own tile only while it's on (`tiles(showing:)`).
    public static let picked: [Kind] = [.horizontal, .mirror, .circle, .rectangle, .heart, .star, .text, .pen]
    public var fromBroll: Bool { !Self.picked.contains(self) }
    public static func tiles(showing current: Kind?) -> [Kind] {
      if let current, current.fromBroll { return picked + [current] }
      return picked
    }
    /// Whether its seed is drawn (Torn's tear, Blob's wobble).
    public var seeded: Bool { self == .torn || self == .blob }
    /// Whether it has a size (its own handles and the Size tab): the lines and Pen don't.
    public var sized: Bool { self != .horizontal && self != .mirror && self != .pen }
    public var tabs: [Tab] {
      switch self {
      case .horizontal, .mirror: [.position, .rotate, .feather]
      case .circle, .heart, .star, .text, .arch, .slant, .slantLeft, .torn, .blob: [.position, .rotate, .size, .feather]
      case .rectangle: [.position, .rotate, .size, .feather, .corners]
      case .pen: [.feather, .expand, .position, .rotate]
      }
    }
  }
  public enum Tab: String, CaseIterable, Sendable {
    case position = "Position", rotate = "Rotate", size = "Size", feather = "Feather", corners = "Round corners", expand = "Expansion"
  }

  public static let positionRange = -1000.0...1000.0
  public static let sizeRange = 1.0...2000.0
  /// The least a shape's size is, a share of the picture: Size 1, a hairline, so a Rectangle can open from a line to
  /// the whole picture.
  public static let smallest = 0.001
  public static let rotateRange = -180.0...180.0

  public static func kind(_ m: EditDocument.ShapeMask?) -> Kind? { m.flatMap { Kind(rawValue: $0.kind) } }

  /// A mask with every field filled in: what's drawn, shown on the rulers and moved by the handles. The one place a saved
  /// mask's left-out fields get their values (a mask saved as just `{"kind": "circle"}`, as an AI may
  /// write, is drawn, read out and dragged from exactly this).
  public struct Geometry: Equatable, Sendable {
    public var kind: Kind
    /// Shares of the picture, as the saved fields (`w`, `h`: its size; Mirror's band thickness is `h`; 0 where a shape
    /// has none).
    public var x: Double, y: Double, w: Double, h: Double
    public var rotate: Double, feather: Double, corners: Double
    public var expand: Double = 0
    public var invert: Bool
    /// Text's words and font (`ShapeMask.text`, `font`; nil on the other shapes).
    public var text: String? = nil, font: String? = nil
    public var points: [[Double]]? = nil
    public var closed: Bool = true
    /// Torn's and Blob's seed (0 on the others).
    public var seed: Double = 0
    /// As it's saved (tidied: rounded, in range, nothing at its default).
    public var mask: EditDocument.ShapeMask {
      tidy(EditDocument.ShapeMask(kind: kind.rawValue, x: x, y: y, w: kind.sized ? w : nil,
                                  h: (kind == .horizontal || kind == .pen) ? nil : h, rotate: rotate,
                                  feather: feather, corners: kind == .rectangle ? corners : nil, expand: expand, invert: invert,
                                  text: kind == .text ? text : nil, font: kind == .text ? font : nil,
                                  points: kind == .pen ? points : nil, closed: kind == .pen && !closed ? false : nil,
                                  seed: kind.seeded ? seed : nil))!
    }
  }

  /// A shape's first size on a picture `aspect` wide for its height: half the picture's width across; a heart or star
  /// as tall as wide, Mirror's band half the width thick; the rectangle a square half the picture's shorter side; the
  /// circle a true circle a quarter of the picture wide (no taller than the picture).
  public static func standardSize(_ kind: Kind, aspect: Double) -> (w: Double, h: Double) {
    let a = aspect > 0 && aspect.isFinite ? aspect : 9.0 / 16.0
    switch kind {
    case .horizontal, .pen: return (0, 0)
    case .mirror: return (0, round3(0.5 * a))
    case .circle: let d = min(0.25, 1 / a); return (round3(d), round3(d * a))
    case .rectangle: return (round3(min(0.5, 0.5 / a)), round3(min(0.5, 0.5 * a)))
    case .heart, .star: return (0.5, round3(0.5 * a))
    // (the B-roll shapes: half the picture's width across, as tall as wide, as a heart's; a B-roll moved onto the lane
    // is given the whole picture, w and h 1, as the box it filled)
    case .arch, .slant, .slantLeft, .torn, .blob: return (0.5, round3(0.5 * a))
    // (Text: most of the width, a box its words fit in keeping their shape)
    case .text: return (0.9, round3(0.45 * a))
    }
  }

  /// Every field of `m` on a picture `aspect` wide for its height, a left-out one at its default; nil for no shape.
  public static func geometry(_ m: EditDocument.ShapeMask?, aspect: Double) -> Geometry? {
    guard let m, let k = kind(m) else { return nil }
    let size = standardSize(k, aspect: aspect)
    func finite(_ v: Double?, _ d: Double) -> Double { v.flatMap { $0.isFinite ? $0 : nil } ?? d }
    let penPts = k == .pen ? tidyPoints(m.points).flatMap({ $0.isEmpty ? nil : $0 }) : nil
    return Geometry(kind: k, x: finite(m.x, 0), y: finite(m.y, 0), w: k.sized ? finite(m.w, size.w) : 0,
                    h: (k == .horizontal || k == .pen) ? 0 : finite(m.h, size.h),
                    rotate: finite(m.rotate, 0), feather: min(100, max(0, finite(m.feather, 0))),
                    corners: k == .rectangle ? min(100, max(0, finite(m.corners, 0))) : 0,
                    expand: min(100, max(-100, finite(m.expand, 0))), invert: m.invert == true,
                    text: k == .text ? (m.text.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 } ?? firstText) : nil,
                    font: k == .text ? m.font : nil,
                    points: penPts,
                    closed: k == .pen ? (m.closed != false && (penPts?.count ?? 0) >= 3) : true,
                    seed: k.seeded ? tidySeed(m.seed) ?? 0 : 0)
  }
  /// The same on a picture box `r`.
  public static func geometry(_ m: EditDocument.ShapeMask?, in r: CGRect) -> Geometry? {
    geometry(m, aspect: r.height > 0 ? Double(r.width / r.height) : 9.0 / 16.0)
  }

  /// A new mask of `kind` on a picture `aspect` wide for its height, or `from` changed to it: its place, turn, feather
  /// and Invert kept, and its size too between shapes that have one (and Mirror's band to Mirror); otherwise the shape's first size (`standardSize`).
  public static func made(_ kind: Kind, aspect: Double, from: EditDocument.ShapeMask? = nil) -> EditDocument.ShapeMask {
    let old = geometry(from, aspect: aspect), size = standardSize(kind, aspect: aspect)
    var g = Geometry(kind: kind, x: kind == .pen ? 0 : (old?.x ?? 0), y: kind == .pen ? 0 : (old?.y ?? 0), w: size.w, h: size.h,
                     rotate: kind == .pen ? 0 : (old?.rotate ?? 0),
                     feather: old?.feather ?? 0, corners: 0, expand: old?.expand ?? 0, invert: old?.invert ?? false)
    if let old, (kind.sized && old.kind.sized) || (kind == .mirror && old.kind == .mirror) { g.w = old.w; g.h = old.h }
    if kind == .rectangle, old?.kind == .rectangle { g.corners = old?.corners ?? 0 }
    if kind.seeded, old?.kind.seeded == true { g.seed = old?.seed ?? 0 }
    // (Text: its words and font kept from a text mask, else the first words, as a new text's)
    if kind == .text { g.text = old?.text ?? Self.firstText; g.font = old?.font }
    if kind == .pen {
      if old?.kind == .pen {
        g.x = old?.x ?? 0; g.y = old?.y ?? 0; g.rotate = old?.rotate ?? 0
        g.points = old?.points ?? []; g.closed = old?.closed ?? false
      } else {
        g.points = []; g.closed = false
      }
    }
    return g.mask
  }

  // MARK: gestures (each from the mask as it was when the gesture began, through `geometry`)

  /// Two fingers pinched to `scale`: a shape's size (Mirror: its band) times it; Horizontal has none.
  public static func pinched(_ m: EditDocument.ShapeMask, aspect: Double, scale z: Double) -> EditDocument.ShapeMask {
    guard var g = geometry(m, aspect: aspect) else { return m }
    if g.kind.sized { g.w *= z; g.h *= z } else if g.kind == .mirror { g.h *= z }
    return g.mask
  }
  /// Moved by `dx`, `dy`: shares of the picture's width and height (right and down).
  public static func moved(_ m: EditDocument.ShapeMask, aspect: Double, dx: Double, dy: Double) -> EditDocument.ShapeMask {
    guard var g = geometry(m, aspect: aspect) else { return m }
    g.x += dx; g.y += dy
    return g.mask
  }
  /// Turned `degrees` more, clockwise.
  public static func turned(_ m: EditDocument.ShapeMask, aspect: Double, degrees: Double) -> EditDocument.ShapeMask {
    guard var g = geometry(m, aspect: aspect) else { return m }
    g.rotate += degrees
    return g.mask
  }
  /// ↔ dragged `dx` pixels outwards (its right edge moving, the middle staying) on box `r`; ↕ dragged `dy` pixels up.
  public static func stretched(_ m: EditDocument.ShapeMask, in r: CGRect, outwards dx: Double = 0, up dy: Double = 0) -> EditDocument.ShapeMask {
    guard var g = geometry(m, in: r), g.kind.sized, r.width > 0, r.height > 0 else { return m }
    g.w = max(smallest, g.w + 2 * dx / Double(r.width)); g.h = max(smallest, g.h + 2 * dy / Double(r.height))
    return g.mask
  }
  /// Feather or Round corners moved by `by` (0…100 kept).
  public static func feathered(_ m: EditDocument.ShapeMask, aspect: Double, by d: Double) -> EditDocument.ShapeMask {
    guard var g = geometry(m, aspect: aspect) else { return m }
    g.feather = min(100, max(0, (g.feather + d).rounded()))
    return g.mask
  }
  public static func rounded(_ m: EditDocument.ShapeMask, aspect: Double, by d: Double) -> EditDocument.ShapeMask {
    guard var g = geometry(m, aspect: aspect), g.kind == .rectangle else { return m }
    g.corners = min(100, max(0, (g.corners + d).rounded()))
    return g.mask
  }
  /// One number set (the numbers panel), in its own units: shares, degrees or 0…100.
  public static func with(_ m: EditDocument.ShapeMask, aspect: Double, _ f: (inout Geometry) -> Void) -> EditDocument.ShapeMask {
    guard var g = geometry(m, aspect: aspect) else { return m }
    f(&g)
    return g.mask
  }

  static func round3(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }
  static func round4(_ v: Double) -> Double { (v * 10000).rounded() / 10000 }

  static func tidyPoints(_ pts: [[Double]]?) -> [[Double]]? {
    guard let pts else { return nil }
    let out: [[Double]] = pts.prefix(penMostPoints).compactMap { p in
      guard p.count >= 2, p[0].isFinite, p[1].isFinite else { return nil }
      return [round4(min(2, max(-1, p[0]))), round4(min(2, max(-1, p[1])))]
    }
    return out
  }

  /// The most a seed is, either way.
  public static let largestSeed = 1e9
  /// A seed as it's kept: a whole number within ±`largestSeed`; nil for none or 0.
  static func tidySeed(_ v: Double?) -> Double? {
    guard let v, v.isFinite else { return nil }
    let s = min(largestSeed, max(-largestSeed, v.rounded()))
    return s == 0 ? nil : s
  }

  /// Whether a Pen mask has a closed polygon of at least 3 vertices (an open Pen mask still being traced leaves the
  /// picture visible on the preview so the subject can be seen while placing points).
  public static func isReadyPen(_ m: EditDocument.ShapeMask) -> Bool {
    kind(m) != .pen || (m.closed != false && (m.points?.count ?? 0) >= 3)
  }

  public static func addedPenPoint(_ m: EditDocument.ShapeMask, u: Double, v: Double) -> EditDocument.ShapeMask {
    var m = m
    var pts = tidyPoints(m.points) ?? []
    guard pts.count < penMostPoints, u.isFinite, v.isFinite else { return m }
    pts.append([round4(min(2, max(-1, u))), round4(min(2, max(-1, v)))])
    m.points = pts
    if m.closed == nil { m.closed = false }
    return tidy(m) ?? m
  }

  public static func movedPenPoint(_ m: EditDocument.ShapeMask, index: Int, u: Double, v: Double) -> EditDocument.ShapeMask {
    var m = m
    guard var pts = tidyPoints(m.points), pts.indices.contains(index), u.isFinite, v.isFinite else { return m }
    pts[index] = [round4(min(2, max(-1, u))), round4(min(2, max(-1, v)))]
    m.points = pts
    return tidy(m) ?? m
  }

  public static func closedPen(_ m: EditDocument.ShapeMask) -> EditDocument.ShapeMask {
    var m = m
    guard (m.points?.count ?? 0) >= 3 else { return m }
    m.closed = nil
    return tidy(m) ?? m
  }

  public static func undonePenPoint(_ m: EditDocument.ShapeMask) -> EditDocument.ShapeMask {
    var m = m
    var pts = tidyPoints(m.points) ?? []
    guard !pts.isEmpty else { return m }
    pts.removeLast()
    m.points = pts
    if pts.count < 3 { m.closed = false }
    return tidy(m) ?? m
  }

  /// A mask as it's saved: nothing at its default, values rounded and kept in range; nil for one that isn't a shape.
  public static func tidy(_ m: EditDocument.ShapeMask?) -> EditDocument.ShapeMask? {
    guard var m, let k = kind(m) else { return nil }
    func clean(_ v: Double?, _ r: ClosedRange<Double>, zero: Double? = 0) -> Double? {
      guard let v, v.isFinite else { return nil }
      let c = round3(min(r.upperBound, max(r.lowerBound, v)))
      return c == zero ? nil : c
    }
    m.x = clean(m.x, -0.5...0.5); m.y = clean(m.y, -0.5...0.5)
    m.rotate = m.rotate.map { v -> Double in let r = (v + 180).truncatingRemainder(dividingBy: 360); return (r < 0 ? r + 360 : r) - 180 }
    m.rotate = clean(m.rotate, rotateRange)
    m.feather = clean(m.feather, 0...100); m.corners = k == .rectangle ? clean(m.corners, 0...100) : nil
    m.expand = clean(m.expand, expandRange)
    if k == .horizontal || k == .pen { m.w = nil; m.h = nil } else {
      m.w = k == .mirror ? nil : clean(m.w, smallest...2, zero: nil); m.h = clean(m.h, smallest...2, zero: nil)
    }
    m.invert = m.invert == true ? true : nil
    // Text's words (no more than 60 letters, the first words where there are none) and font; the other shapes have none
    if k == .text {
      let words = (m.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      m.text = words.isEmpty ? firstText : String(words.prefix(60))
      m.font = m.font.flatMap { $0.isEmpty ? nil : String($0.prefix(80)) }
    } else { m.text = nil; m.font = nil }
    if k == .pen {
      let pts = tidyPoints(m.points) ?? []
      m.points = pts.isEmpty ? nil : pts
      m.closed = (m.closed == false || pts.count < 3) ? false : nil
    } else {
      m.points = nil; m.closed = nil
    }
    m.seed = k.seeded ? tidySeed(m.seed) : nil
    return m
  }

  /// A Text mask's first words.
  public static let firstText = "TEXT"

  // MARK: geometry (y-down, the picture's pixels)

  /// Local shape coordinates (centred on the mask, unturned, in pixels) → the picture's box `r`.
  public static func placement(_ m: EditDocument.ShapeMask, in r: CGRect) -> CGAffineTransform {
    let g = geometry(m, in: r)
    return CGAffineTransform(rotationAngle: (g?.rotate ?? 0) * .pi / 180)
      .concatenating(CGAffineTransform(translationX: r.midX + (g?.x ?? 0) * r.width, y: r.midY + (g?.y ?? 0) * r.height))
  }

  /// Its half width and half height in pixels on box `r` (Mirror: half the band; Horizontal: none).
  public static func halfSize(_ m: EditDocument.ShapeMask, in r: CGRect) -> CGSize {
    let g = geometry(m, in: r)
    return CGSize(width: (g?.w ?? 0) * r.width / 2, height: (g?.h ?? 0) * r.height / 2)
  }

  /// How long a line is drawn (well past any picture `r`).
  static func reach(_ r: CGRect) -> CGFloat { 4 * max(r.width, r.height) + 1 }

  /// A heart's and a star's shape is kept: its width for its height.
  static let heartAspect = 1.12, starAspect = 2 * sin(0.4 * Double.pi) / (1 + cos(0.2 * Double.pi))

  /// The shape's area in local coordinates (what shows, before Invert), on a picture `r`.
  public static func area(_ m: EditDocument.ShapeMask, in r: CGRect) -> CGPath {
    let p = CGMutablePath(), half = halfSize(m, in: r), L = reach(r)
    switch kind(m) ?? .circle {
    case .horizontal: p.addRect(CGRect(x: -L, y: -L, width: 2 * L, height: L))        // above the line
    case .mirror: p.addRect(CGRect(x: -L, y: -half.height, width: 2 * L, height: 2 * half.height))
    case .circle: p.addEllipse(in: CGRect(x: -half.width, y: -half.height, width: 2 * half.width, height: 2 * half.height))
    case .rectangle:
      let radius = min(half.width, half.height) * 0.5 * (geometry(m, in: r)?.corners ?? 0) / 100
      let box = CGRect(x: -half.width, y: -half.height, width: 2 * half.width, height: 2 * half.height)
      if radius > 0.01, box.width > 0, box.height > 0 { p.addRoundedRect(in: box, cornerWidth: min(radius, box.width / 2 - 0.001), cornerHeight: min(radius, box.height / 2 - 0.001)) } else { p.addRect(box) }
    case .heart: heart(p, fitting: half)
    case .star: star(p, fitting: half)
    case .text: letters(p, m.text ?? firstText, font: m.font, fitting: half)
    case .pen:
      if let pts = tidyPoints(m.points), pts.count >= 3, m.closed != false {
        for (i, pt) in pts.enumerated() {
          let c = CGPoint(x: (pt[0] - 0.5) * r.width, y: (pt[1] - 0.5) * r.height)
          if i == 0 { p.move(to: c) } else { p.addLine(to: c) }
        }
        p.closeSubpath()
      }
    case .arch: arch(p, half)
    case .slant, .slantLeft: slant(p, half, left: kind(m) == .slantLeft)
    case .torn: torn(p, half, seed: geometry(m, in: r)?.seed ?? 0)
    case .blob: blob(p, half, seed: geometry(m, in: r)?.seed ?? 0)
    }
    return p
  }

  // The B-roll shapes, as Look.swift's shapeMask draws a B-roll's box (there in Core Image's y-up space, here y down,
  // centred on 0, ±half), so B-roll moved onto the overlay lane looks as it did.

  /// A round top: a half circle as wide as the shape on straight sides.
  static func arch(_ p: CGMutablePath, _ half: CGSize) {
    let rad = half.width
    p.move(to: CGPoint(x: -half.width, y: half.height)); p.addLine(to: CGPoint(x: -half.width, y: -half.height + rad))
    p.addArc(center: CGPoint(x: 0, y: -half.height + rad), radius: rad, startAngle: .pi, endAngle: 0, clockwise: false)
    p.addLine(to: CGPoint(x: half.width, y: half.height)); p.closeSubpath()
  }

  /// A parallelogram: its right side (Slant left: its left) leans in at the top by 12 % of its width.
  static func slant(_ p: CGMutablePath, _ half: CGSize, left: Bool) {
    let d = 2 * half.width * 0.12
    p.move(to: CGPoint(x: -half.width + (left ? d : 0), y: half.height)); p.addLine(to: CGPoint(x: half.width, y: half.height))
    p.addLine(to: CGPoint(x: half.width - (left ? 0 : d), y: -half.height)); p.addLine(to: CGPoint(x: -half.width, y: -half.height))
    p.closeSubpath()
  }

  /// Torn paper: a rectangle whose edges wander by `seed`, the same tear every frame (LookExtras.swift tornPath: a step a
  /// fortieth of the short side, jags up to 1.8 % of it). The old one's 6-pixel floors are left out, so the tear is the
  /// same shape at every size the picture is drawn (the preview's, the saved video's); a sliver of a mask takes no more
  /// than 2000 steps a side.
  static func torn(_ p: CGMutablePath, _ half: CGSize, seed: Double) {
    let w = 2 * half.width, h = 2 * half.height, short = min(w, h)
    guard short > 0 else { return }
    let step = max(short / 40, max(w, h) / 2000), a = short * 0.018
    func jag(_ i: Int) -> Double { LookMath.noise(seed + Double(i) * 1.37) * a + LookMath.noise(seed * 0.5 + Double(i) * 0.31) * a * 0.5 }
    // (worked out y up from the bottom edge, as tornPath does, then turned over)
    let minX = -half.width, maxX = half.width, minY = -half.height, maxY = half.height
    func put(_ x: Double, _ y: Double, first: Bool = false) { let pt = CGPoint(x: x, y: -y); if first { p.move(to: pt) } else { p.addLine(to: pt) } }
    var i = 0
    var x = minX; put(x, minY + jag(i), first: true)
    while x < maxX { x = min(maxX, x + step); i += 1; put(x, minY + jag(i)) }
    var y = minY; while y < maxY { y = min(maxY, y + step); i += 1; put(maxX + jag(i), y) }
    x = maxX; while x > minX { x = max(minX, x - step); i += 1; put(x, maxY + jag(i)) }
    y = maxY; while y > minY { y = max(minY, y - step); i += 1; put(minX + jag(i), y) }
    p.closeSubpath()
  }

  /// A soft blob: an ellipse whose radius wobbles by `seed` (LookExtras.swift blobPath).
  static func blob(_ p: CGMutablePath, _ half: CGSize, seed: Double) {
    let n = 48
    for i in 0...n {
      let a = Double(i) / Double(n) * 2 * .pi
      let w = 1 + 0.06 * sin(3 * a + seed) + 0.04 * sin(5 * a + seed * 0.7)
      let pt = CGPoint(x: cos(a) * half.width * w * 0.97, y: -sin(a) * half.height * w * 0.97)
      if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
    }
    p.closeSubpath()
  }

  /// The gold outline on the preview, in local coordinates: the shape, Horizontal's line, Mirror's two, or Pen's polyline.
  public static func outline(_ m: EditDocument.ShapeMask, in r: CGRect) -> CGPath {
    let half = halfSize(m, in: r), L = reach(r)
    switch kind(m) ?? .circle {
    case .horizontal:
      let p = CGMutablePath(); p.move(to: CGPoint(x: -L, y: 0)); p.addLine(to: CGPoint(x: L, y: 0)); return p
    case .mirror:
      let p = CGMutablePath()
      for y in [-half.height, half.height] { p.move(to: CGPoint(x: -L, y: y)); p.addLine(to: CGPoint(x: L, y: y)) }
      return p
    case .pen:
      let p = CGMutablePath()
      if let pts = tidyPoints(m.points), !pts.isEmpty {
        for (i, pt) in pts.enumerated() {
          let c = CGPoint(x: (pt[0] - 0.5) * r.width, y: (pt[1] - 0.5) * r.height)
          if i == 0 { p.move(to: c) } else { p.addLine(to: c) }
        }
        if m.closed != false, pts.count >= 3 { p.closeSubpath() }
      }
      return p
    default: return area(m, in: r)
    }
  }

  /// The heart, as big as fits in ±half keeping its shape: two round lobes, a dip a sixth of the way down, a point at the
  /// bottom.
  static func heart(_ p: CGMutablePath, fitting half: CGSize) {
    let w = min(2 * half.width, 2 * half.height * heartAspect), h = w / heartAspect
    func at(_ u: Double, _ v: Double) -> CGPoint { CGPoint(x: (u - 0.5) * w, y: (v - 0.5) * h) }
    p.move(to: at(0.5, 1))
    p.addCurve(to: at(0, 0.32), control1: at(0.36, 0.86), control2: at(0, 0.6))
    p.addCurve(to: at(0.26, 0), control1: at(0, 0.12), control2: at(0.12, 0))
    p.addCurve(to: at(0.5, 0.155), control1: at(0.38, 0), control2: at(0.47, 0.06))
    p.addCurve(to: at(0.74, 0), control1: at(0.53, 0.06), control2: at(0.62, 0))
    p.addCurve(to: at(1, 0.32), control1: at(0.88, 0), control2: at(1, 0.12))
    p.addCurve(to: at(0.5, 1), control1: at(1, 0.6), control2: at(0.64, 0.86))
    p.closeSubpath()
  }

  /// Text's words as the outlines of their letters, centred, each line under the last, as big as fits in ±half keeping
  /// their shape (y down, as the others).
  static func letters(_ p: CGMutablePath, _ text: String, font name: String?, fitting half: CGSize) {
    guard half.width > 0, half.height > 0 else { return }
    let size = 200.0, font = Graphics.textFont(name, size)
    let lines = text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    guard !lines.isEmpty else { return }
    let lineHeight = (CTFontGetAscent(font) + CTFontGetDescent(font)) * 1.05
    let glyphs = CGMutablePath()
    for (i, s) in lines.enumerated() {
      let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.init(kCTFontAttributeName as String): font]))
      let width = CTLineGetTypographicBounds(line, nil, nil, nil)
      // (each line centred on 0, from the top down; a glyph's own path is y up)
      let baseline = Double(i) * lineHeight + CTFontGetAscent(font)
      for run in (CTLineGetGlyphRuns(line) as? [CTRun]) ?? [] {
        let n = CTRunGetGlyphCount(run)
        var ids = [CGGlyph](repeating: 0, count: n), at = [CGPoint](repeating: .zero, count: n)
        CTRunGetGlyphs(run, CFRange(location: 0, length: n), &ids); CTRunGetPositions(run, CFRange(location: 0, length: n), &at)
        let runFont = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont? ?? font
        for k in 0..<n {
          guard let g = CTFontCreatePathForGlyph(runFont, ids[k], nil) else { continue }
          var put = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: at[k].x - width / 2, ty: baseline)
          if let placed = g.copy(using: &put) { glyphs.addPath(placed) }
        }
      }
    }
    let box = glyphs.boundingBoxOfPath
    // (no letter with an outline, words all of colour emoji: the first words instead, so the clip isn't wholly hidden)
    guard box.width > 0, box.height > 0 else { if text != firstText { letters(p, firstText, font: name, fitting: half) }; return }
    let k = min(2 * half.width / box.width, 2 * half.height / box.height)
    let fit = CGAffineTransform(translationX: -box.midX, y: -box.midY).concatenating(CGAffineTransform(scaleX: k, y: k))
    p.addPath(glyphs, transform: fit)
  }

  /// A five-pointed star, point up, its inner corners half way in, as big as fits in ±half, centred on its box.
  static func star(_ p: CGMutablePath, fitting half: CGSize) {
    let w = min(2 * half.width, 2 * half.height * starAspect), R = w / (2 * sin(0.4 * Double.pi))
    let top = -R, bottom = R * cos(0.2 * Double.pi), mid = (top + bottom) / 2
    for i in 0..<10 {
      let a = -Double.pi / 2 + Double(i) * Double.pi / 5, rr = i % 2 == 0 ? R : R * 0.5
      let pt = CGPoint(x: rr * cos(a), y: rr * sin(a) - mid)
      if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
    }
    p.closeSubpath()
  }

  // MARK: drawing

  /// How soft the edge is: a blur of this many pixels on a picture of short side `side`.
  public static func sigma(_ m: EditDocument.ShapeMask, side: Double) -> Double { (geometry(m, aspect: 1)?.feather ?? 0) / 100 * 0.155 * side }

  private static let lock = NSLock()
  nonisolated(unsafe) private static var drawnCache: [String: CGImage] = [:]
  nonisolated(unsafe) private static var order: [String] = []

  /// The mask's coverage on a picture of `size` (pixels): white, its alpha what shows, as big as the picture, its origin
  /// at 0 (Core Image's y up). Kept for the same mask and size.
  public static func coverage(_ m: EditDocument.ShapeMask, size: CGSize) -> CIImage? {
    guard kind(m) != nil, isReadyPen(m), size.width >= 1, size.height >= 1, size.width.isFinite, size.height.isFinite else { return nil }
    guard let g = geometry(m, aspect: Double(size.width / size.height)) else { return nil }
    let q = min(1, (g.feather > 0 ? 720 : 1440) / max(size.width, size.height))
    let ptsKey = g.kind == .pen ? "|" + (g.points ?? []).map { "\($0[0]),\($0[1])" }.joined(separator: ";") : ""
    let key = "\(g.kind)|\(g.x)|\(g.y)|\(g.w)|\(g.h)|\(g.rotate)|\(g.feather)|\(g.corners)|\(g.expand)|\(g.invert)|\(g.seed)|\(Int(size.width))x\(Int(size.height))"
      + (g.kind == .text ? "|\(g.text ?? "")|\(g.font ?? "")|\(Graphics.fontRevision(g.font) ?? "")" : "") + ptsKey
    lock.lock(); let known = drawnCache[key]; lock.unlock()
    let image: CGImage
    if let known { image = known } else {
      guard let drawn = draw(m, size: size, scale: q) else { return nil }
      image = drawn
      lock.lock()
      drawnCache[key] = drawn; order.removeAll { $0 == key }; order.append(key)
      while order.count > 24 { drawnCache[order.removeFirst()] = nil }
      lock.unlock()
    }
    let sx = size.width / CGFloat(image.width), sy = size.height / CGFloat(image.height)
    return CIImage(cgImage: image).transformed(by: CGAffineTransform(scaleX: sx, y: sy)).cropped(to: CGRect(origin: .zero, size: size))
  }

  /// The mask drawn at `scale` of `size`, feathered: blurred on the CPU (three box blurs, close to a Gaussian), its edges
  /// carried on past the picture's as the shape and Invert go on there. (Done on the CPU once per shape and size, and the same
  /// on every device.)
  static func draw(_ m: EditDocument.ShapeMask, size: CGSize, scale q: CGFloat) -> CGImage? {
    let w = max(1, Int((size.width * q).rounded(.up))), h = max(1, Int((size.height * q).rounded(.up)))
    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = ctx.data else { return nil }
    let r = CGRect(origin: .zero, size: size)
    ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: CGFloat(w) / size.width, y: -CGFloat(h) / size.height)   // y down, in picture pixels
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    ctx.setShouldAntialias(true)
    var t = placement(m, in: r)
    guard let shape = area(m, in: r).copy(using: &t) else { return nil }
    // (Invert: everything, then the shape taken out of it, so a shape of overlapping parts, letters whose strokes cross,
    // comes out whole: an even-odd fill would leave slivers)
    let g = geometry(m, in: r)
    let inverted = g?.invert == true
    if inverted {
      ctx.addRect(r.insetBy(dx: -reach(r), dy: -reach(r))); ctx.fillPath()
      ctx.setBlendMode(.clear)
    }
    ctx.addPath(shape)
    ctx.fillPath(using: .winding)
    if let exp = g?.expand, abs(exp) > 0.01 {
      let expandPx = abs(exp) / 100.0 * 0.15 * min(size.width, size.height)
      let growVisible = (exp > 0) != inverted
      ctx.setBlendMode(growVisible ? .normal : .clear)
      ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
      ctx.setLineWidth(CGFloat(2 * expandPx))
      ctx.setLineJoin(.round)
      ctx.setLineCap(.round)
      ctx.addPath(shape)
      ctx.strokePath()
    }
    ctx.setBlendMode(.normal)
    let s = sigma(m, side: min(size.width, size.height)) * Double(q)
    if s >= 0.3 {
      // three box blurs of width √(4σ² + 1) (odd) make a blur of about σ
      let k = UInt32(max(3, Int(sqrt(4 * s * s + 1).rounded()) | 1))
      var a = vImage_Buffer(data: data, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: ctx.bytesPerRow)
      guard let spare = malloc(ctx.bytesPerRow * h) else { return nil }
      defer { free(spare) }
      var b = vImage_Buffer(data: spare, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: ctx.bytesPerRow)
      for _ in 0..<3 {
        guard vImageBoxConvolve_ARGB8888(&a, &b, nil, 0, 0, k, k, nil, vImage_Flags(kvImageEdgeExtend)) == kvImageNoError else { return nil }
        swap(&a, &b)
      }
      if a.data != data { memcpy(data, a.data, ctx.bytesPerRow * h) }    // (an odd number of passes ends in the spare)
    }
    return ctx.makeImage()
  }

  /// `img` shown only where mask `m` lets it, on the picture's box `shown` (Core Image's y-up pixels); clear elsewhere.
  /// No mask (or none it knows): `img` as it is.
  public static func applied(_ img: CIImage, _ m: EditDocument.ShapeMask?, shown: CGRect) -> CIImage {
    guard let m, let cover = coverage(m, size: shown.size) else { return img }
    let placed = cover.transformed(by: CGAffineTransform(translationX: shown.minX, y: shown.minY))
    return img.applyingFilter("CIBlendWithAlphaMask", parameters: [kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: placed])
  }

  /// `img` (on the frame, its Transform done, already masked by `applied`) kept inside mask `m`'s coverage as that
  /// Transform placed it: after the clip's grade, so a glow or blur in its look doesn't spread into what the mask hides.
  /// It never covers a second time: each pixel is limited to the coverage (the smaller of the two, component by
  /// component, premultiplied), which leaves a picture whose look kept its alpha exactly as `applied` made it, and only
  /// trims what spread past it. `shown` in y-down pixels of `output`.
  public static func recut(_ img: CIImage, _ m: EditDocument.ShapeMask?, shownDown r: CGRect, transform: EditDocument.PieceTransform?,
                           output: CGSize, scale k: Double) -> CIImage {
    guard let m, let cover = coverage(m, size: r.size) else { return img }
    let placed = Framing.apply(transform, to: cover.transformed(by: CGAffineTransform(translationX: r.minX, y: output.height - r.maxY)),
                               shown: r, output: output, scale: k)
    return img.applyingFilter("CIMinimumCompositing", parameters: [kCIInputBackgroundImageKey: placed])
  }

  /// The same, with `shown` in y-down pixels of a frame `height` tall (Framing's).
  public static func applied(_ img: CIImage, _ m: EditDocument.ShapeMask?, shownDown r: CGRect, height: CGFloat) -> CIImage {
    applied(img, m, shown: CGRect(x: r.minX, y: height - r.maxY, width: r.width, height: r.height))
  }
}
