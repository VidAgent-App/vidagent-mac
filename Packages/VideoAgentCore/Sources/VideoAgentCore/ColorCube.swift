// The grade's colour tools that move each colour on its own (Adjust's Color wheel, Graphs and HSL) as one colour cube:
// every entry is worked out once per setting, in gamma-encoded sRGB as an editor's tools are, and Core Image looks each
// pixel up. Cubes are kept by setting, so a frame of a slider drag only builds a new one when a number changes.
//
// Graphs' curves come two ways. Curves with the mark (Curve.graphsMark) are a Catmull-Rom spline through the points as
// they sit on the grid: the white (brightness) curve moves each pixel's Rec. 709 luma by the same shift on all three
// channels (lumaMoved), and the red, green and blue curves keep each pixel's luma. Curves without the mark are tone
// curves: a monotone cubic, each channel on its own.
import Foundation
import CoreImage

enum ColorCube {
  static let size = 32
  /// Graphs curves use Core Image's 64³ cube (~4/255 grid step vs ~8/255 at 32³) so steep shadow curves near black stay smooth.
  static let graphsSize = 64
  static func dimension(for g: EditDocument.Grade) -> Int { Curve.graphs(g.curves) ? graphsSize : size }
  /// HSL's eight colours and where they sit on the wheel (degrees).
  static let hues: [(name: String, at: Double)] = [("red", 0), ("orange", 30), ("yellow", 60), ("green", 120),
                                                    ("cyan", 180), ("blue", 240), ("purple", 270), ("magenta", 300)]

  private static let lock = NSLock()
  nonisolated(unsafe) private static var cubes: [String: Data] = [:]

  /// Whether the grade has anything the cube does.
  static func needed(_ g: EditDocument.Grade) -> Bool {
    g.hsl?.values.contains { $0.contains { $0 != 0 } } == true || g.wheels?.values.contains { $0.contains { $0 != 0 } } == true
      || g.curves?.values.contains { !Curve.straight($0) } == true
  }

  /// `byHand` (an HDR save, on the picture up to white: HDRCarry): the same table, with the picture taken to
  /// gamma-encoded sRGB and back by Core Image's own curves. Its one-step filter, given a picture that came from HDR
  /// footage, squeezes it before the table and stretches it after (a curve lifting mid grey from 0.129 to 0.202 of
  /// white took it to 0.090 instead).
  static func applied(_ img: CIImage, _ g: EditDocument.Grade, byHand: Bool = false) -> CIImage {
    guard needed(g), let data = cube(g) else { return img }
    let dim = dimension(for: g)
    if byHand {
      return img.applyingFilter("CILinearToSRGBToneCurve").applyingFilter("CIColorCube", parameters: ["inputCubeDimension": dim, "inputCubeData": data])
        .applyingFilter("CISRGBToneCurveToLinear")
    }
    return img.applyingFilter("CIColorCubeWithColorSpace", parameters: [
      "inputCubeDimension": dim, "inputCubeData": data, "inputColorSpace": CGColorSpace(name: CGColorSpace.sRGB)!])
  }

  static func cube(_ g: EditDocument.Grade) -> Data? {
    var part = EditDocument.Grade()
    part.hsl = g.hsl; part.curves = g.curves; part.wheels = g.wheels
    let enc = JSONEncoder(); enc.outputFormatting = .sortedKeys
    guard let key = (try? enc.encode(part)).map({ String(decoding: $0, as: UTF8.self) }) else { return nil }
    lock.lock(); defer { lock.unlock() }
    if let d = cubes[key] { return d }
    let d = build(part)
    if cubes.count > 24 { cubes.removeAll() }
    cubes[key] = d
    return d
  }

  static func build(_ g: EditDocument.Grade) -> Data {
    let n = dimension(for: g)
    var out = [Float](repeating: 1, count: n * n * n * 4)
    let hsl = hues.map { g.hsl?[$0.name] ?? [0, 0, 0] }.map { v in (0..<3).map { $0 < v.count ? v[$0] : 0 } }
    let hasHsl = hsl.contains { $0.contains { $0 != 0 } }
    let wheels = Wheels(g.wheels)
    let hasWheels = !wheels.none
    let graphs = Curve.graphs(g.curves)
    let curves = ["luma", "red", "green", "blue"].map { name in g.curves?[name].map { Curve($0, graphs: graphs) } }
    let keepLight = graphs && curves[1...].contains { $0 != nil }
    let inv = 1.0 / Double(n - 1)
    for b in 0..<n {
      let bv = Double(b) * inv
      for gi in 0..<n {
        let gv = Double(gi) * inv
        for r in 0..<n {
          var c = (Double(r) * inv, gv, bv)
          if hasWheels { c = wheels.apply(c) }
          if let m = curves[0] {
            if graphs {
              let y = luma(c)
              c = Self.lumaMoved(c, from: y, to: m.at(y))
            } else {
              c = (m.at(c.0), m.at(c.1), m.at(c.2))
            }
          }
          let light = keepLight ? luma(c) : 0
          if let r = curves[1] { c.0 = r.at(c.0) }
          if let g = curves[2] { c.1 = g.at(c.1) }
          if let b = curves[3] { c.2 = b.at(c.2) }
          if keepLight {
            let d = light - luma(c)
            c = (min(1, max(0, c.0 + d)), min(1, max(0, c.1 + d)), min(1, max(0, c.2 + d)))
          }
          if hasHsl { c = shifted(c, hsl) }
          let i = ((b * n + gi) * n + r) * 4
          out[i] = Float(c.0); out[i + 1] = Float(c.1); out[i + 2] = Float(c.2)
        }
      }
    }
    return out.withUnsafeBufferPointer { Data(buffer: $0) }
  }

  /// Rec. 709 luma of a gamma-encoded colour: the brightness Graphs' red, green and blue curves keep.
  static func luma(_ c: (Double, Double, Double)) -> Double { 0.2126 * c.0 + 0.7152 * c.1 + 0.0722 * c.2 }

  /// A colour of luma `y` brought to luma `to` by Graphs' white curve: the same shift added to all three channels (a
  /// lifted shadow stays neutral, not neon), and where that would take a channel past white or black, the
  /// colour's difference from grey scaled down just enough that none does.
  static func lumaMoved(_ c: (Double, Double, Double), from y: Double, to: Double) -> (Double, Double, Double) {
    let l = min(1, max(0, to))
    var k = 1.0
    for v in [c.0, c.1, c.2] {
      let off = v - y
      if off > 1e-9 { k = min(k, (1 - l) / off) } else if off < -1e-9 { k = min(k, l / -off) }
    }
    k = max(0, k)
    return (min(1, max(0, l + (c.0 - y) * k)), min(1, max(0, l + (c.1 - y) * k)), min(1, max(0, l + (c.2 - y) * k)))
  }

  /// HSL: each of the eight colours turned round the wheel (±30° at ±1), more or less saturated (−1: grey) and darker
  /// or lighter. A pixel between two colours takes some of each; greys aren't touched.
  static func shifted(_ c: (Double, Double, Double), _ hsl: [[Double]]) -> (Double, Double, Double) {
    guard hsl.contains(where: { $0.contains { $0 != 0 } }) else { return c }
    let (h, s, l) = toHSL(c)
    let hi = max(c.0, c.1, c.2), lo = min(c.0, c.1, c.2)
    let colourful = min(1, (hi - lo) / 0.12)          // how much a pixel counts as a colour at all
    guard colourful > 0 else { return c }
    var dh = 0.0, ds = 0.0, dl = 0.0
    for i in hues.indices {
      let w = weight(h, i)
      guard w > 0 else { continue }
      dh += w * hsl[i][0]; ds += w * hsl[i][1]; dl += w * hsl[i][2]
    }
    let h2 = h + dh * 30 * colourful
    let s2 = min(1, max(0, s * (1 + ds * colourful)))
    // lighter towards white and darker towards black, in proportion to the room there is
    let l2 = dl >= 0 ? l + (1 - l) * dl * 0.5 * colourful : l + l * dl * 0.5 * colourful
    return fromHSL(h2, s2, min(1, max(0, l2)))
  }

  /// How much the colour at hue `h` belongs to HSL colour `i`: 1 at its centre, falling smoothly to 0 at its
  /// neighbours' (so neighbouring weights add to 1).
  static func weight(_ h: Double, _ i: Int) -> Double {
    let c = hues[i].at
    let next = i + 1 < hues.count ? hues[i + 1].at : 360, prev = i > 0 ? hues[i - 1].at : hues[hues.count - 1].at - 360
    var d = (h - c).truncatingRemainder(dividingBy: 360)
    if d > 180 { d -= 360 }; if d < -180 { d += 360 }
    let width = d >= 0 ? next - c : c - prev
    guard abs(d) < width else { return 0 }
    return 0.5 * (1 + cos(.pi * abs(d) / width))
  }

  static func toHSL(_ c: (Double, Double, Double)) -> (Double, Double, Double) {
    let hi = max(c.0, c.1, c.2), lo = min(c.0, c.1, c.2), l = (hi + lo) / 2
    guard hi > lo else { return (0, 0, l) }
    let d = hi - lo, s = l > 0.5 ? d / (2 - hi - lo) : d / (hi + lo)
    var h: Double
    if hi == c.0 { h = (c.1 - c.2) / d + (c.1 < c.2 ? 6 : 0) } else if hi == c.1 { h = (c.2 - c.0) / d + 2 } else { h = (c.0 - c.1) / d + 4 }
    h *= 60
    return (h, s, l)
  }

  static func fromHSL(_ h: Double, _ s: Double, _ l: Double) -> (Double, Double, Double) {
    guard s > 0 else { return (l, l, l) }
    let q = l < 0.5 ? l * (1 + s) : l + s - l * s, p = 2 * l - q
    func ch(_ t0: Double) -> Double {
      var t = t0.truncatingRemainder(dividingBy: 1); if t < 0 { t += 1 }
      if t < 1 / 6 { return p + (q - p) * 6 * t }
      if t < 1 / 2 { return q }
      if t < 2 / 3 { return p + (q - p) * (2 / 3 - t) * 6 }
      return p
    }
    let hh = h / 360
    return (ch(hh + 1 / 3), ch(hh), ch(hh - 1 / 3))
  }
}

/// One of Graphs' curves, flat beyond its end points. A tone curve (no `graphs`): smooth through its points without
/// overshooting (monotone cubic). Graphs' own: a Catmull-Rom spline through the points as they sit on the grid (x and y
/// alike, the ends' own points standing in for the ones beyond): steep out of a point pulled far up near black,
/// flattening towards white.
public struct Curve: Sendable {
  let x: [Double], y: [Double], m: [Double]
  /// Graphs' spline, read off at `Curve.steps` even steps from the first point's x to the last's.
  let table: [Double]?

  /// The entry in a grade's `curves` that marks them as Graphs' own ([1]); the curves' names are Adjust.curveNames.
  public static let graphsMark = "graphs"
  /// Whether a grade's curves are drawn as Graphs' own.
  public static func graphs(_ curves: [String: [Double]]?) -> Bool { curves?[graphsMark] != nil }
  static let steps = 1024

  /// From x0, y0, x1, y1…; fewer than two points is the straight line.
  public init(_ flat: [Double], graphs: Bool = false) {
    var pts = stride(from: 0, to: flat.count - 1, by: 2).map { (min(1, max(0, flat[$0])), min(1, max(0, flat[$0 + 1]))) }.sorted { $0.0 < $1.0 }
    if pts.count < 2 { pts = [(0, 0), (1, 1)] }
    let x = pts.map(\.0), y = pts.map(\.1), n = pts.count
    self.x = x; self.y = y
    let d = (0..<n - 1).map { i in x[i + 1] > x[i] ? (y[i + 1] - y[i]) / (x[i + 1] - x[i]) : 0 }
    var m = [Double](repeating: 0, count: n)
    m[0] = d[0]; m[n - 1] = d[n - 2]
    for i in 1..<max(1, n - 1) { m[i] = d[i - 1] * d[i] <= 0 ? 0 : (d[i - 1] + d[i]) / 2 }
    for i in 0..<n - 1 where d[i] != 0 {
      let a = m[i] / d[i], b = m[i + 1] / d[i], s = a * a + b * b
      if s > 9 { let t = 3 / s.squareRoot(); m[i] = t * a * d[i]; m[i + 1] = t * b * d[i] }
    }
    self.m = m
    table = graphs ? Self.spline(x, y) : nil
  }

  /// The Catmull-Rom spline through the points, as y at even steps of x. Each point's tangent is half the way from the
  /// point before it to the one after (an end point's own standing in past the end); on a part where that tangent runs
  /// more than three times the part's width it's shortened (keeping its direction), so x keeps rising along the part and
  /// the curve stays one y for each x.
  static func spline(_ x: [Double], _ y: [Double]) -> [Double] {
    let n = x.count, perPart = 128
    let tx: [Double] = (0..<n).map { i in
      let next = x[min(n - 1, i + 1)]
      let prev = x[max(0, i - 1)]
      return (next - prev) / 2
    }
    let ty: [Double] = (0..<n).map { i in
      let next = y[min(n - 1, i + 1)]
      let prev = y[max(0, i - 1)]
      return (next - prev) / 2
    }
    var px = [x[0]], py = [y[0]]
    for i in 0..<n - 1 {
      let w = x[i + 1] - x[i]
      guard w > 0 else { px.append(x[i + 1]); py.append(y[i + 1]); continue }
      let s0 = tx[i] > 3 * w ? 3 * w / tx[i] : 1, s1 = tx[i + 1] > 3 * w ? 3 * w / tx[i + 1] : 1
      let x0 = x[i], x1 = x[i + 1], tx0 = tx[i] * s0, tx1 = tx[i + 1] * s1
      let y0 = y[i], y1 = y[i + 1], ty0 = ty[i] * s0, ty1 = ty[i + 1] * s1
      for k in 1...perPart {
        let t = Double(k) / Double(perPart), t2 = t * t, t3 = t2 * t
        let h00 = 2 * t3 - 3 * t2 + 1, h10 = t3 - 2 * t2 + t, h01 = -2 * t3 + 3 * t2, h11 = t3 - t2
        let p0x = h00 * x0 + h10 * tx0
        let p1x = h01 * x1 + h11 * tx1
        px.append(p0x + p1x)
        let p0y = h00 * y0 + h10 * ty0
        let p1y = h01 * y1 + h11 * ty1
        py.append(p0y + p1y)
      }
    }
    let lo = x[0], span = x[n - 1] - x[0]
    var out = [Double](), j = 0
    out.reserveCapacity(steps + 1)
    for k in 0...steps {
      let u = lo + span * Double(k) / Double(steps)
      while j < px.count - 2 && px[j + 1] < u { j += 1 }
      let w = px[j + 1] > px[j] ? min(1, max(0, (u - px[j]) / (px[j + 1] - px[j]))) : 1
      out.append(min(1, max(0, py[j] + (py[j + 1] - py[j]) * w)))
    }
    return out
  }

  public static func straight(_ flat: [Double]) -> Bool {
    stride(from: 0, to: flat.count - 1, by: 2).allSatisfy { abs(flat[$0] - flat[$0 + 1]) < 0.001 }
  }

  public func at(_ v: Double) -> Double {
    if v <= x[0] { return y[0] }
    if v >= x[x.count - 1] { return y[y.count - 1] }
    if let table {
      let f = (v - x[0]) / (x[x.count - 1] - x[0]) * Double(Self.steps), k = min(Self.steps - 1, Int(f))
      return table[k] + (table[k + 1] - table[k]) * (f - Double(k))
    }
    var i = 0
    while i < x.count - 2 && v > x[i + 1] { i += 1 }
    let h = x[i + 1] - x[i]
    guard h > 0 else { return y[i] }
    let t = (v - x[i]) / h, t2 = t * t, t3 = t2 * t
    let r = (2 * t3 - 3 * t2 + 1) * y[i] + (t3 - 2 * t2 + t) * h * m[i] + (-2 * t3 + 3 * t2) * y[i + 1] + (t3 - t2) * h * m[i + 1]
    return min(1, max(0, r))
  }
}

/// Color wheel's four wheels as an editor's lift, gamma and gain, and an offset: each pushes a colour (its point in
/// the circle) and lightens or darkens (luma) the shadows, the midtones, the highlights, or everything.
struct Wheels {
  typealias RGB = (Double, Double, Double)
  let lift: RGB, gamma: RGB, gain: RGB, offset: RGB
  let none: Bool

  init(_ w: [String: [Double]]?) {
    func push(_ name: String, colour: Double, luma: Double) -> RGB {
      guard let v = w?[name], v.count >= 3 else { return (0, 0, 0) }
      let a = min(1, hypot(v[0], v[1]))
      // the hue the point is towards: red at the top, round clockwise through yellow and green as on a vectorscope
      let h = (atan2(v[0], v[1]) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
      let c = ColorCube.fromHSL(h, 1, 0.5), mean = (c.0 + c.1 + c.2) / 3
      let l = min(1, max(-1, v[2]))
      return ((c.0 - mean) * a * colour + l * luma, (c.1 - mean) * a * colour + l * luma, (c.2 - mean) * a * colour + l * luma)
    }
    lift = push("shadows", colour: 0.3, luma: 0.25)
    gamma = push("midtones", colour: 0.6, luma: 0.5)
    gain = push("highlights", colour: 0.6, luma: 0.5)
    offset = push("offset", colour: 0.2, luma: 0.15)
    none = [lift, gamma, gain, offset].allSatisfy { $0 == (0, 0, 0) }
  }

  func apply(_ c: RGB) -> RGB {
    guard !none else { return c }
    func one(_ v: Double, _ l: Double, _ g: Double, _ k: Double, _ o: Double) -> Double {
      var x = v + l * (1 - v)                       // lift: the blacks move most, white stays
      x *= 1 + k                                    // gain: white moves most, black stays
      x = pow(max(0, x), exp(-g))                   // gamma: the middle moves, the ends stay
      return min(1, max(0, x + o))
    }
    return (one(c.0, lift.0, gamma.0, gain.0, offset.0), one(c.1, lift.1, gamma.1, gain.1, offset.1), one(c.2, lift.2, gamma.2, gain.2, offset.2))
  }
}
