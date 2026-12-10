// Draw: what was drawn over the video, kept as strokes (each with its brush, colour, size and opacity) on a timed
// overlay, and the one painter that draws them, so the preview and the export agree. The brushes: Basic's
// seven, and Pattern's dozen, which scatter pieces along the stroke or lay a textured line, seeded from the stroke so the
// preview and the export scatter alike. An eraser is a stroke too, and takes away only what's drawn.
import CoreGraphics
import CoreImage
import Foundation

/// One stroke: `points` are x, y, x, y… as shares of the frame, `size` a share of its width.
public struct DrawStroke: Codable, Hashable, Sendable {
  public var brush: String
  public var color: String?
  public var size: Double
  public var opacity: Double?
  public var seed: Int
  public var points: [Double]
  /// How hard its edge is, 0 (soft) to 100 (hard): Basic's Hardness. nil, or 100, is the brush's own edge, as every
  /// stroke had before.
  public var hardness: Double?
  public init(brush: String, color: String?, size: Double, opacity: Double? = nil, seed: Int, points: [Double], hardness: Double? = nil) {
    self.brush = brush; self.color = color; self.size = size; self.opacity = opacity; self.seed = seed; self.points = points
    self.hardness = hardness
  }
  /// How soft its edge is, 0 (the brush's own) to 1 (as soft as it goes): Basic's brushes only (a pattern and the eraser keep theirs).
  public var softness: Double {
    guard let h = hardness, h.isFinite, brush != DrawPainter.erase, !DrawPainter.isPattern(brush) else { return 0 }
    return 1 - min(100, max(0, h)) / 100
  }
}

public enum DrawPainter {
  public struct Brush: Identifiable, Equatable, Sendable {
    public let id: String, name: String
    /// The size it starts at, a share of the frame's width.
    public let size: Double
  }

  public static let erase = "erase"
  /// Basic's row: these take the colour row's colour.
  public static let basic: [Brush] = [
    Brush(id: "spray", name: "Dotted spray", size: 0.05),
    Brush(id: "edge", name: "Edged line", size: 0.03),
    Brush(id: "arrow", name: "Chalk arrow", size: 0.02),
    Brush(id: "gloss", name: "Glossy line", size: 0.04),
    Brush(id: "round", name: "Round line", size: 0.02),
    Brush(id: "flat", name: "Flat marker", size: 0.04),
    Brush(id: "chalk", name: "Chalk", size: 0.04),
  ]
  /// Pattern's row: these carry their own colours.
  public static let patterns: [Brush] = [
    Brush(id: "hearts", name: "Hearts", size: 0.07),
    Brush(id: "stars", name: "Stars", size: 0.07),
    Brush(id: "sparkles", name: "Sparkles", size: 0.07),
    Brush(id: "glitter", name: "Glitter", size: 0.07),
    Brush(id: "confetti", name: "Confetti", size: 0.08),
    Brush(id: "flowers", name: "Flowers", size: 0.08),
    Brush(id: "bubbles", name: "Bubbles", size: 0.08),
    Brush(id: "diamonds", name: "Diamonds", size: 0.06),
    Brush(id: "rainbow", name: "Rainbow", size: 0.05),
    Brush(id: "stitch", name: "Stitches", size: 0.02),
    Brush(id: "rope", name: "Rope", size: 0.04),
    Brush(id: "candy", name: "Candy stripe", size: 0.05),
  ]
  public static func isPattern(_ id: String) -> Bool { patterns.contains { $0.id == id } }
  /// How far a stroke's marks go from its line, as a share of its size: its brush's, and a soft edge's blur.
  static func reach(_ s: DrawStroke) -> Double { reach(s.brush) + 1.6 * s.softness }
  /// How far a brush's marks go from its line, as a share of its size.
  static func reach(_ id: String) -> Double {
    switch id {
    case "arrow": return 5.2
    case "spray": return 1.05
    case "hearts", "stars", "sparkles", "flowers", "diamonds", "bubbles": return 0.95
    case "glitter", "confetti", "rainbow": return 0.75
    default: return 0.6
    }
  }

  /// A drawing drawing itself on (a drawing's In or Out "draw"): its strokes up to `share` of their whole length, a stroke
  /// part-way through drawn up to that point, in the order they were drawn, or last first (`reversed`: the strokes' order
  /// swapped, each still from its own start). `aspect` is the box's width over its height, so a stroke's length is as it's
  /// seen. An eraser takes no time: it's there once the strokes before it are whole (all of them, the other way round).
  public static func drawnSoFar(_ strokes: [DrawStroke], share: Double, reversed: Bool, aspect: Double) -> [DrawStroke] {
    let s = max(0, min(1, share))
    guard s < 1 else { return strokes }
    func length(_ k: DrawStroke) -> Double {
      guard k.brush != erase else { return 0 }
      var total = 0.0
      for j in stride(from: 2, to: k.points.count - 1, by: 2) {
        total += hypot((k.points[j] - k.points[j - 2]) * aspect, k.points[j + 1] - k.points[j - 1])
      }
      return max(total, 0.002)                          // a dot still takes a moment
    }
    let lengths = strokes.map(length), total = lengths.reduce(0, +)
    guard total > 0 else { return [] }
    let order = reversed ? Array(strokes.indices.reversed()) : Array(strokes.indices)
    var progress = [Double](repeating: 0, count: strokes.count), at = 0.0, target = s * total
    for i in order where lengths[i] > 0 {
      progress[i] = max(0, min(1, (target - at) / lengths[i]))
      at += lengths[i]
    }
    var out: [DrawStroke] = []
    for (i, k) in strokes.enumerated() {
      if k.brush == erase {
        if !reversed, (0..<i).allSatisfy({ lengths[$0] == 0 || progress[$0] >= 1 }) { out.append(k) }
        continue
      }
      guard progress[i] > 0 else { continue }
      if progress[i] >= 1 { out.append(k); continue }
      // the points up to that share of its length, the last one part-way along its segment
      var cut = k, left = progress[i] * lengths[i], pts = Array(k.points.prefix(2))
      for j in stride(from: 2, to: k.points.count - 1, by: 2) {
        let seg = hypot((k.points[j] - k.points[j - 2]) * aspect, k.points[j + 1] - k.points[j - 1])
        if seg >= left {
          let f = seg > 0 ? left / seg : 0
          pts += [k.points[j - 2] + (k.points[j] - k.points[j - 2]) * f, k.points[j - 1] + (k.points[j + 1] - k.points[j - 1]) * f]
          break
        }
        pts += [k.points[j], k.points[j + 1]]
        left -= seg
      }
      cut.points = pts
      if cut.brush == "arrow" { cut.brush = "chalk" }   // an arrow's line part-way, its head (at the moving tip) once it's whole
      out.append(cut)
    }
    return out
  }

  /// The strokes on a clear picture of that size; nil for a size that can't be made.
  public static func image(_ strokes: [DrawStroke], width: Int, height: Int) -> CGImage? {
    guard width > 0, height > 0,
          let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.translateBy(x: 0, y: CGFloat(height))
    ctx.scaleBy(x: 1, y: -1)
    paint(strokes, in: ctx, size: CGSize(width: width, height: height))
    return ctx.makeImage()
  }

  /// The strokes, oldest first, in a context whose y goes down and that's `size` across.
  public static func paint(_ strokes: [DrawStroke], in ctx: CGContext, size: CGSize) {
    for s in strokes { paint(s, in: ctx, size: size) }
  }

  public static func paint(_ s: DrawStroke, in ctx: CGContext, size: CGSize) {
    var pts: [CGPoint] = []
    pts.reserveCapacity(s.points.count / 2)
    var i = 0
    while i + 1 < s.points.count { pts.append(CGPoint(x: s.points[i] * size.width, y: s.points[i + 1] * size.height)); i += 2 }
    guard let first = pts.first else { return }
    if pts.count == 1 { pts.append(CGPoint(x: first.x + 0.01, y: first.y)) }           // a tap is a dot
    let w = CGFloat(max(0.0005, s.size)) * size.width
    ctx.saveGState()
    defer { ctx.restoreGState() }
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    if s.brush == erase {
      ctx.setBlendMode(.clear)
      line(pts, w, CGColor(gray: 0, alpha: 1), in: ctx)
      return
    }
    // a soft edge (Hardness under 100): the stroke painted on its own, blurred by how soft, then laid on
    if s.softness > 0, let soft = softened(s, pts, size: size, width: w, scale: ctx.userSpaceToDeviceSpaceTransform) {
      ctx.setAlpha(CGFloat(min(1, max(0, s.opacity ?? 1))))
      ctx.translateBy(x: 0, y: soft.box.maxY); ctx.scaleBy(x: 1, y: -1)              // (a picture's rows run down)
      ctx.draw(soft.image, in: CGRect(x: soft.box.minX, y: 0, width: soft.box.width, height: soft.box.height))
      return
    }
    // one coat however much a stroke crosses itself
    ctx.setAlpha(CGFloat(min(1, max(0, s.opacity ?? 1))))
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    defer { ctx.endTransparencyLayer() }
    let colour = color(s.color ?? "#ffffff")
    var dice = Dice(seed: s.seed)
    switch s.brush {
    case "spray":
      walk(pts, every: max(1, w * 0.4)) { p, _ in
        for _ in 0..<3 {
          let a = dice.next() * 2 * .pi, r = sqrt(dice.next()) * w * 0.9, dot = w * (0.05 + 0.08 * dice.next())
          disc(CGPoint(x: p.x + cos(a) * r, y: p.y + sin(a) * r), dot, colour, in: ctx)
        }
      }
    case "edge":
      line(pts, w, colour, in: ctx)
      line(pts, w * 0.55, CGColor(gray: 1, alpha: 1), in: ctx)
    case "arrow":
      chalky(pts, w, colour, &dice, in: ctx)
      if let end = pts.last, let from = pts.dropLast().last(where: { hypot($0.x - end.x, $0.y - end.y) > w }) ?? pts.first {
        let a = atan2(end.y - from.y, end.x - from.x), head = w * 5
        for side in [CGFloat(2.55), -2.55] {
          chalky([end, CGPoint(x: end.x + cos(a + side) * head, y: end.y + sin(a + side) * head)], w, colour, &dice, in: ctx)
        }
      }
    case "gloss":
      line(pts, w, colour.copy(alpha: 0.45) ?? colour, in: ctx)
      line(pts, w * 0.6, colour, in: ctx)
      line(pts.map { CGPoint(x: $0.x - w * 0.1, y: $0.y - w * 0.14) }, w * 0.14, CGColor(gray: 1, alpha: 0.85), in: ctx)
    case "flat":                                                                          // a broad nib held at an angle
      let n = CGPoint(x: cos(CGFloat.pi / 4) * w / 2, y: -sin(CGFloat.pi / 4) * w / 2)
      ctx.setFillColor(colour)
      for (a, b) in zip(pts, pts.dropFirst()) {
        ctx.beginPath()
        ctx.move(to: CGPoint(x: a.x - n.x, y: a.y - n.y)); ctx.addLine(to: CGPoint(x: a.x + n.x, y: a.y + n.y))
        ctx.addLine(to: CGPoint(x: b.x + n.x, y: b.y + n.y)); ctx.addLine(to: CGPoint(x: b.x - n.x, y: b.y - n.y))
        ctx.closePath(); ctx.setStrokeColor(colour); ctx.setLineWidth(1); ctx.drawPath(using: .fillStroke)     // the stroke hides the joins
      }
    case "chalk":
      chalky(pts, w, colour, &dice, in: ctx)
    case "hearts": scatter(pts, w, ["#ff2d55", "#ff6b9d", "#e0115f"], &dice, in: ctx) { heart() }
    case "stars": scatter(pts, w, ["#ffd60a", "#ffb300", "#fff176"], &dice, in: ctx) { star(points: 5, inner: 0.42) }
    case "sparkles": scatter(pts, w, ["#ffffff", "#fff3b0", "#ffe066"], &dice, in: ctx) { star(points: 4, inner: 0.18) }
    case "flowers": scatter(pts, w, ["#ff8fab", "#ffd60a", "#bf5af2", "#ffffff"], &dice, in: ctx) { flower() }
    case "diamonds": scatter(pts, w, ["#64d2ff", "#0a84ff", "#e0f7ff"], &dice, in: ctx) { star(points: 2, inner: 0.55) }
    case "glitter":
      let tones = ["#ffd60a", "#ff2d92", "#64d2ff", "#ffffff", "#bf5af2"].map(color)
      walk(pts, every: max(1, w * 0.18)) { p, _ in
        let a = dice.next() * 2 * .pi, r = sqrt(dice.next()) * w * 0.6
        disc(CGPoint(x: p.x + cos(a) * r, y: p.y + sin(a) * r), w * (0.02 + 0.05 * dice.next()), tones[Int(dice.next() * Double(tones.count)) % tones.count], in: ctx)
      }
    case "confetti":
      let tones = ["#ff3b30", "#ffd60a", "#30d158", "#0a84ff", "#ff2d92"].map(color)
      walk(pts, every: max(1, w * 0.3)) { p, _ in
        let a = dice.next() * 2 * .pi, r = sqrt(dice.next()) * w * 0.6, turn = dice.next() * .pi
        ctx.saveGState()
        ctx.translateBy(x: p.x + cos(a) * r, y: p.y + sin(a) * r)
        ctx.rotate(by: turn)
        ctx.setFillColor(tones[Int(dice.next() * Double(tones.count)) % tones.count])
        ctx.fill(CGRect(x: -w * 0.1, y: -w * 0.05, width: w * 0.2, height: w * 0.1))
        ctx.restoreGState()
      }
    case "bubbles":
      walk(pts, every: max(1, w * 0.7)) { p, _ in
        let r = w * (0.15 + 0.3 * dice.next()), a = dice.next() * 2 * .pi, off = dice.next() * w * 0.35
        let c = CGPoint(x: p.x + cos(a) * off, y: p.y + sin(a) * off)
        ctx.setStrokeColor(CGColor(srgbRed: 0.75, green: 0.92, blue: 1, alpha: 0.9))
        ctx.setLineWidth(max(1, w * 0.04))
        ctx.strokeEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
        disc(CGPoint(x: c.x - r * 0.35, y: c.y - r * 0.35), r * 0.16, CGColor(gray: 1, alpha: 0.9), in: ctx)
      }
    case "rainbow":
      let tones = ["#ff3b30", "#ff9f0a", "#ffd60a", "#30d158", "#0a84ff", "#bf5af2"].map(color), band = w / CGFloat(tones.count)
      for (k, tone) in tones.enumerated() { line(offset(pts, by: (CGFloat(k) - CGFloat(tones.count - 1) / 2) * band), band * 1.15, tone, in: ctx) }
    case "stitch":
      ctx.setLineDash(phase: 0, lengths: [w * 2.2, w * 1.6])
      line(pts, w, CGColor(gray: 1, alpha: 1), in: ctx)
    case "rope":
      line(pts, w, color("#b08d57"), in: ctx)
      ctx.setStrokeColor(color("#6f5427"))
      ctx.setLineWidth(max(1, w * 0.14))
      walk(pts, every: max(1, w * 0.55)) { p, a in
        let d = w * 0.42, slant = a + 0.95
        ctx.strokeLineSegments(between: [CGPoint(x: p.x - cos(slant) * d, y: p.y - sin(slant) * d), CGPoint(x: p.x + cos(slant) * d, y: p.y + sin(slant) * d)])
      }
    case "candy":
      line(pts, w, CGColor(gray: 1, alpha: 1), in: ctx)
      ctx.setLineCap(.butt)
      ctx.setLineDash(phase: 0, lengths: [w * 0.9, w * 0.9])
      line(pts, w, color("#ff3b30"), in: ctx)
    default:                                                                              // "round", and any brush this version hasn't got
      line(pts, w, colour, in: ctx)
    }
  }

  /// `s` with its brush's own edge, blurred by its softness (a Gaussian spreading up to a quarter of its width, so its middle
  /// stays solid), its own opacity left for the caller to lay it on with: a picture of just the stroke's own box (in the
  /// canvas's units, `pts` its points there), made at the caller's pixels (`scale`, its context's) so it's as sharp as a hard one.
  private static func softened(_ s: DrawStroke, _ pts: [CGPoint], size: CGSize, width w: CGFloat, scale: CGAffineTransform) -> (image: CGImage, box: CGRect)? {
    let sigma = w * 0.25 * CGFloat(s.softness)
    let pad = w * CGFloat(reach(s.brush)) + 3 * sigma + 2
    let xs = pts.map(\.x), ys = pts.map(\.y)
    guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { return nil }
    let box = CGRect(x: x0 - pad, y: y0 - pad, width: x1 - x0 + 2 * pad, height: y1 - y0 + 2 * pad)
      .intersection(CGRect(origin: .zero, size: size)).integral
    let k = min(4, max(1, hypot(scale.a, scale.b)))
    let W = Int(ceil(box.width * k)), H = Int(ceil(box.height * k))
    guard !box.isNull, W > 0, H > 0, W < 16_384, H < 16_384,
          let c = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    c.translateBy(x: 0, y: CGFloat(H)); c.scaleBy(x: 1, y: -1)
    c.scaleBy(x: k, y: k); c.translateBy(x: -box.minX, y: -box.minY)
    var hard = s; hard.hardness = nil; hard.opacity = nil
    paint(hard, in: c, size: size)
    guard let line = c.makeImage() else { return nil }
    let ci = CIImage(cgImage: line)
    let blurred = ci.applyingGaussianBlur(sigma: Double(sigma * k)).cropped(to: ci.extent)
    return softContext.createCGImage(blurred, from: ci.extent).map { ($0, box) }
  }
  nonisolated(unsafe) private static let softContext = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])

  // MARK: Marks

  private static func line(_ pts: [CGPoint], _ w: CGFloat, _ c: CGColor, in ctx: CGContext) {
    ctx.setStrokeColor(c)
    ctx.setLineWidth(w)
    ctx.beginPath()
    ctx.addLines(between: pts)
    ctx.strokePath()
  }

  private static func disc(_ p: CGPoint, _ r: CGFloat, _ c: CGColor, in ctx: CGContext) {
    ctx.setFillColor(c)
    ctx.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
  }

  /// A rough line of specks, thick in the middle and thin at the edge.
  private static func chalky(_ pts: [CGPoint], _ w: CGFloat, _ c: CGColor, _ dice: inout Dice, in ctx: CGContext) {
    var rolls = dice
    walk(pts, every: max(0.75, w * 0.09)) { p, _ in
      for _ in 0..<7 {
        let a = rolls.next() * 2 * .pi, r = pow(rolls.next(), 0.8) * w / 2
        disc(CGPoint(x: p.x + cos(a) * r, y: p.y + sin(a) * r), max(0.5, w * 0.07), c.copy(alpha: 0.55 + 0.4 * rolls.next()) ?? c, in: ctx)
      }
    }
    dice = rolls
  }

  /// A piece of art along the stroke, each turned and sized a little differently.
  private static func scatter(_ pts: [CGPoint], _ w: CGFloat, _ tones: [String], _ dice: inout Dice, in ctx: CGContext, shape: () -> CGPath) {
    let art = shape(), colours = tones.map(color)
    var rolls = dice
    walk(pts, every: max(1, w * 0.95)) { p, _ in
      let turn = (rolls.next() - 0.5) * 0.9, k = w * (0.65 + 0.5 * rolls.next()), a = rolls.next() * 2 * .pi, off = rolls.next() * w * 0.25
      ctx.saveGState()
      ctx.translateBy(x: p.x + cos(a) * off, y: p.y + sin(a) * off)
      ctx.rotate(by: turn)
      ctx.scaleBy(x: k, y: k)
      ctx.setFillColor(colours[Int(rolls.next() * Double(colours.count)) % colours.count])
      ctx.addPath(art)
      ctx.fillPath()
      ctx.restoreGState()
    }
    dice = rolls
  }

  /// `each` at every `step` along the line (where it is, which way it's going); always at the start.
  private static func walk(_ pts: [CGPoint], every step: CGFloat, _ each: (CGPoint, CGFloat) -> Void) {
    var left: CGFloat = 0
    for (a, b) in zip(pts, pts.dropFirst()) {
      let len = hypot(b.x - a.x, b.y - a.y)
      guard len > 0 else { continue }
      let dir = atan2(b.y - a.y, b.x - a.x)
      var at = left
      while at < len {
        each(CGPoint(x: a.x + (b.x - a.x) * at / len, y: a.y + (b.y - a.y) * at / len), dir)
        at += step
      }
      left = at - len
    }
  }

  /// The line moved sideways by `d`, for the rainbow's bands.
  private static func offset(_ pts: [CGPoint], by d: CGFloat) -> [CGPoint] {
    pts.indices.map { i in
      let a = pts[max(0, i - 1)], b = pts[min(pts.count - 1, i + 1)]
      let len = max(0.0001, hypot(b.x - a.x, b.y - a.y))
      return CGPoint(x: pts[i].x - (b.y - a.y) / len * d, y: pts[i].y + (b.x - a.x) / len * d)
    }
  }

  // MARK: Pieces of art (a unit across, about the middle)

  private static func heart() -> CGPath {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: 0, y: 0.45))
    p.addCurve(to: CGPoint(x: 0, y: -0.2), control1: CGPoint(x: -0.75, y: 0.0), control2: CGPoint(x: -0.3, y: -0.6))
    p.addCurve(to: CGPoint(x: 0, y: 0.45), control1: CGPoint(x: 0.3, y: -0.6), control2: CGPoint(x: 0.75, y: 0.0))
    p.closeSubpath()
    return p
  }

  private static func star(points: Int, inner: CGFloat) -> CGPath {
    let p = CGMutablePath()
    for k in 0..<(points * 2) {
      let r = k % 2 == 0 ? CGFloat(0.5) : 0.5 * inner, a = CGFloat(k) * .pi / CGFloat(points) - .pi / 2
      let at = CGPoint(x: r * cos(a), y: r * sin(a))
      if k == 0 { p.move(to: at) } else { p.addLine(to: at) }
    }
    p.closeSubpath()
    return p
  }

  private static func flower() -> CGPath {
    let p = CGMutablePath()
    for k in 0..<5 {
      let a = CGFloat(k) * 2 * .pi / 5 - .pi / 2, c = CGPoint(x: cos(a) * 0.27, y: sin(a) * 0.27)
      p.addEllipse(in: CGRect(x: c.x - 0.2, y: c.y - 0.2, width: 0.4, height: 0.4))
    }
    return p
  }

  static func color(_ hex: String) -> CGColor {
    var s = hex.trimmingCharacters(in: .whitespaces)
    if s.hasPrefix("#") { s.removeFirst() }
    guard s.count == 6, let v = Int(s, radix: 16) else { return CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1) }
    return CGColor(srgbRed: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
  }

  /// Rolls that come out the same for the same stroke on every device, every time.
  struct Dice {
    private var x: UInt64
    init(seed: Int) { x = UInt64(truncatingIfNeeded: seed) &* 0x9E37_79B9_7F4A_7C15 | 1 }
    mutating func next() -> CGFloat {
      x ^= x << 13; x ^= x >> 7; x ^= x << 17
      return CGFloat(x >> 11) / CGFloat(1 << 53)
    }
  }
}
