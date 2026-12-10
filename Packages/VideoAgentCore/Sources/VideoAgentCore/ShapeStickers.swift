// Plain shapes as stickers: a square, a rounded square, a circle, a triangle, a line and an arrow, filled or outlined,
// in any colour, for pointing at something or putting a box behind words. Drawn in code at the size they're shown (no
// picture to fetch), the same way in the editor and the saved video. A shape sticker is an Overlay with a `shape` and
// no picture; everything else (its place, time, turn, opacity, In, Out and Loop) is a sticker's.
import CoreGraphics
import Foundation

extension EditDocument {
  /// A sticker's plain shape: its kind (ShapeSticker.kinds), filled or only its outline, and its colour ("#rrggbb", white
  /// when there's none).
  public struct StickerShape: Codable, Equatable, Hashable, Sendable {
    public var kind: String
    public var outline: Bool?
    public var color: String?
    public init(kind: String, outline: Bool? = nil, color: String? = nil) { self.kind = kind; self.outline = outline; self.color = color }
    enum CodingKeys: String, CodingKey { case kind, outline, color }
    /// Read leniently, as TimelineCut reads it: an outline or a colour of the wrong type is none, so an AI's slip in one
    /// field can't stop the whole edit from opening (a kind that isn't text still can't be read: no shape).
    public init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      kind = try c.decode(String.self, forKey: .kind)
      outline = (try? c.decodeIfPresent(Bool.self, forKey: .outline)) ?? nil
      color = (try? c.decodeIfPresent(String.self, forKey: .color)) ?? nil
    }
  }
}

public enum ShapeSticker {
  /// The kinds, in the shelf's order: square, rounded square, circle, triangle, line, arrow.
  public static let kinds = ["square", "rounded", "circle", "triangle", "line", "arrow"]
  /// What each is called (for VoiceOver and the lane).
  public static func name(_ kind: String) -> String {
    switch kind {
    case "rounded": return "Rounded square"
    default: return kind.prefix(1).uppercased() + kind.dropFirst()
    }
  }
  /// Whether a kind has an outlined version (a line is all outline already).
  public static func outlines(_ kind: String) -> Bool { kind != "line" }
  /// Its box's width over its height: 1 for most, a line long and thin, an arrow wide.
  public static func aspect(_ kind: String) -> Double {
    switch kind {
    case "line": return 12
    case "arrow": return 2.5
    default: return 1
    }
  }
  /// Its width on the frame when it's added (a share of the frame's): a sticker's, a line and an arrow longer.
  public static func size(_ kind: String) -> Double {
    switch kind {
    case "line": return 0.6
    case "arrow": return 0.45
    default: return 0.35
    }
  }

  /// The outline's width in a box `w` × `h` px: a twelfth of its shorter side (an arrow's: a tenth of its height).
  public static func lineWidth(_ kind: String, w: Double, h: Double) -> Double {
    kind == "arrow" ? h * 0.1 : min(w, h) / 12
  }

  /// Its outline as points, top down (y grows downwards), in a box `w` × `h`; nil for the circle (an ellipse) and the
  /// rounded square (drawn with its corners).
  static func points(_ kind: String, w: Double, h: Double) -> [CGPoint]? {
    switch kind {
    case "square", "line": return [CGPoint(x: 0, y: 0), CGPoint(x: w, y: 0), CGPoint(x: w, y: h), CGPoint(x: 0, y: h)]
    case "triangle": return [CGPoint(x: w / 2, y: 0), CGPoint(x: w, y: h), CGPoint(x: 0, y: h)]
    case "arrow":
      // a shaft a third of its height thick to 60% of the way, then a head the whole height to the tip at the right
      let shaft = h / 3, head = w * 0.6
      return [CGPoint(x: 0, y: (h - shaft) / 2), CGPoint(x: head, y: (h - shaft) / 2), CGPoint(x: head, y: 0), CGPoint(x: w, y: h / 2),
              CGPoint(x: head, y: h), CGPoint(x: head, y: (h + shaft) / 2), CGPoint(x: 0, y: (h + shaft) / 2)]
    // the cover's own (Cover.shapes; not a timeline sticker's kind): a five-pointed star and a twelve-pointed burst, their
    // points on the box's oval from the top, clockwise
    case "star": return rays(5, inner: 0.4, w: w, h: h)
    case "burst": return rays(12, inner: 0.74, w: w, h: h)
    default: return nil
    }
  }

  /// `n` points on the oval filling a box `w` × `h`, the first at the top, with a corner `inner` of the way out between
  /// each two, clockwise on screen.
  static func rays(_ n: Int, inner: Double, w: Double, h: Double) -> [CGPoint] {
    (0..<(2 * n)).map { i in
      let a = -Double.pi / 2 + Double(i) * .pi / Double(n), r = i % 2 == 0 ? 1 : inner
      return CGPoint(x: w / 2 * (1 + r * cos(a)), y: h / 2 * (1 + r * sin(a)))
    }
  }

  /// The rounded square's corner: a fifth of its shorter side.
  static func corner(w: Double, h: Double) -> Double { min(w, h) / 5 }

  /// The shape's path in a box `w` × `h` px, top down; an outline's path runs down its middle, so it's inset by half the
  /// outline's width to stay inside the box.
  public static func path(_ shape: EditDocument.StickerShape, w: Double, h: Double) -> CGPath {
    let outline = shape.outline == true && outlines(shape.kind)
    let inset = outline ? lineWidth(shape.kind, w: w, h: h) / 2 : 0
    let iw = max(0, w - 2 * inset), ih = max(0, h - 2 * inset)
    let p = CGMutablePath()
    switch shape.kind {
    case "circle": p.addEllipse(in: CGRect(x: inset, y: inset, width: iw, height: ih))
    case "rounded":
      let r = max(0, corner(w: w, h: h) - inset)
      p.addRoundedRect(in: CGRect(x: inset, y: inset, width: iw, height: ih), cornerWidth: min(r, iw / 2), cornerHeight: min(r, ih / 2))
    default:
      guard var pts = points(shape.kind, w: w, h: h), !pts.isEmpty else { return p }
      if inset > 0 { pts = inward(pts, by: inset) }
      p.addLines(between: pts)
      p.closeSubpath()
    }
    return p
  }

  /// A polygon's corners moved in so its sides are `d` further in (the outline then sits inside the box): each corner
  /// along the bisector of its two sides, as far as keeps both sides `d` in.
  static func inward(_ pts: [CGPoint], by d: Double) -> [CGPoint] {
    let n = pts.count
    // (which way is in: the polygons here go clockwise on screen, top down)
    return pts.indices.map { i in
      let a = pts[(i + n - 1) % n], b = pts[i], c = pts[(i + 1) % n]
      func normal(_ p: CGPoint, _ q: CGPoint) -> CGPoint {
        let dx = q.x - p.x, dy = q.y - p.y, l = max(1e-9, (dx * dx + dy * dy).squareRoot())
        return CGPoint(x: -dy / l, y: dx / l)               // the left of p→q, top down: inside for clockwise corners
      }
      let n1 = normal(a, b), n2 = normal(b, c)
      let sx = n1.x + n2.x, sy = n1.y + n2.y, dot = n1.x * n2.x + n1.y * n2.y
      let k = d / max(0.2, (1 + dot))                       // (a corner sharper than about 160° is held back)
      return CGPoint(x: b.x + sx * k, y: b.y + sy * k)
    }
  }

  /// The shape drawn into a picture `width` × `height` px, see-through round it.
  public static func image(_ shape: EditDocument.StickerShape, width: Int, height: Int) -> CGImage? {
    guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
          let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    // top down, as the path is
    ctx.translateBy(x: 0, y: Double(height)); ctx.scaleBy(x: 1, y: -1)
    // (in sRGB, as "#rrggbb" means: CGColor(red:green:blue:) would be Generic RGB)
    let rgb = (shape.color.flatMap { $0.count == 7 ? UInt32($0.dropFirst(), radix: 16) : nil }) ?? 0xFFFFFF
    let color = CGColor(colorSpace: space, components: [Double(rgb >> 16 & 0xFF) / 255, Double(rgb >> 8 & 0xFF) / 255, Double(rgb & 0xFF) / 255, 1])
      ?? CGColor(red: 1, green: 1, blue: 1, alpha: 1)
    let w = Double(width), h = Double(height)
    ctx.addPath(path(shape, w: w, h: h))
    if shape.outline == true && outlines(shape.kind) {
      ctx.setStrokeColor(color)
      ctx.setLineWidth(lineWidth(shape.kind, w: w, h: h))
      ctx.setLineJoin(.miter); ctx.setMiterLimit(10)
      ctx.strokePath()
    } else {
      ctx.setFillColor(color)
      ctx.fillPath()
    }
    return ctx.makeImage()
  }
}

extension TimelineCut {
  /// A saved `shape` (ShapeStickers), nil when there's none or its kind isn't one; a colour that isn't "#rrggbb" is
  /// dropped (white).
  static func stickerShape(_ any: Any?) -> EditDocument.StickerShape? {
    guard let d = any as? [String: Any], let kind = d["kind"] as? String, ShapeSticker.kinds.contains(kind) else { return nil }
    let color = (d["color"] as? String).flatMap { Graphics.color(hex: $0) == nil ? nil : $0.lowercased() }
    return EditDocument.StickerShape(kind: kind, outline: d["outline"] as? Bool == true && ShapeSticker.outlines(kind) ? true : nil, color: color)
  }
  static func stickerShapeJSON(_ s: EditDocument.StickerShape?) -> [String: Any]? {
    guard let s else { return nil }
    var d: [String: Any] = ["kind": s.kind]
    if s.outline == true { d["outline"] = true }
    if let c = s.color { d["color"] = c }
    return d
  }

  /// Stickers › Shapes: `shape` at the playhead for a sticker's 3 s, in the middle at its kind's size: its index, nil when
  /// the video's too short for one or it isn't a kind there is.
  public mutating func addShape(_ shape: EditDocument.StickerShape, at from: Double) -> Int? {
    guard ShapeSticker.kinds.contains(shape.kind), let i = addOverlay(image: "", at: from, size: ShapeSticker.size(shape.kind)) else { return nil }
    var s = shape
    if !ShapeSticker.outlines(s.kind) { s.outline = nil }
    if s.outline == false { s.outline = nil }
    s.color = s.color.flatMap { Graphics.color(hex: $0) == nil ? nil : $0.lowercased() }
    if s.color == "#ffffff" { s.color = nil }
    overlays[i].shape = s
    overlays[i].aspect = ShapeSticker.aspect(s.kind)
    return i
  }

  /// A shape sticker's box stretched to `aspect`, its width over its height (0.02–60): a long, low bar to highlight a line
  /// of words, a tall one, any rectangle or oval (Edit Pilot's `manage_shape`; the box is what `aspect` always was for a
  /// shape, so the editor and the saved video draw it as they do). Whether it changed.
  @discardableResult
  public mutating func setShapeAspect(_ i: Int, _ aspect: Double) -> Bool {
    guard overlays.indices.contains(i), overlays[i].shape != nil, aspect.isFinite, aspect > 0 else { return false }
    let a = (min(60, max(0.02, aspect)) * 1000).rounded() / 1000
    guard overlays[i].aspect != a else { return false }
    overlays[i].aspect = a
    return true
  }

  /// A shape sticker's kind and outline changed in place, its box, place and time kept: whether it changed.
  @discardableResult
  public mutating func setShapeStyle(_ i: Int, kind: String? = nil, outline: Bool? = nil) -> Bool {
    guard overlays.indices.contains(i), var s = overlays[i].shape else { return false }
    let before = s
    if let kind, ShapeSticker.kinds.contains(kind) { s.kind = kind }
    if let outline { s.outline = outline && ShapeSticker.outlines(s.kind) ? true : nil }
    if !ShapeSticker.outlines(s.kind) { s.outline = nil }
    guard s != before else { return false }
    overlays[i].shape = s
    return true
  }

  /// A shape sticker's colour ("#rrggbb"; white is none): whether it changed.
  @discardableResult
  public mutating func setShapeColor(_ i: Int, _ hex: String) -> Bool {
    guard overlays.indices.contains(i), var s = overlays[i].shape, Graphics.color(hex: hex) != nil else { return false }
    let c = hex.lowercased() == "#ffffff" ? nil : hex.lowercased()
    guard s.color != c else { return false }
    s.color = c
    overlays[i].shape = s
    return true
  }
}

/// A sticker's `shape` read so that one that can't be (not an object, no kind) is none rather than the end of the edit
/// (as @LayerPlace does for `layer`).
@propertyWrapper
public struct LenientShape: Codable, Equatable, Sendable {
  public var wrappedValue: EditDocument.StickerShape?
  public init(wrappedValue: EditDocument.StickerShape?) { self.wrappedValue = wrappedValue }
  public init(from decoder: Decoder) throws { wrappedValue = try? EditDocument.StickerShape(from: decoder) }
  public func encode(to encoder: Encoder) throws {
    var c = encoder.singleValueContainer()
    try c.encode(wrappedValue)
  }
}

extension KeyedDecodingContainer {
  /// A missing `shape` is none.
  public func decode(_ type: LenientShape.Type, forKey key: Key) throws -> LenientShape {
    (try? decodeIfPresent(type, forKey: key)) ?? LenientShape(wrappedValue: nil)
  }
}
extension KeyedEncodingContainer {
  /// None is left out.
  public mutating func encode(_ value: LenientShape, forKey key: Key) throws {
    if let v = value.wrappedValue { try encode(v, forKey: key) }
  }
}
