// Custom removal's kept edge as sharp as the picture: a Quick brush stroke's snapped outline (`Stroke.fill`) is cut on
// the thing's own edge in the saved video, within a pixel or two at 1080p, moved by its track or worked out on each frame
// alike; a Brush stroke left as painted keeps its soft edge. Measured through the mask the render cuts with
// (Cutout.customMask, the frame's own size) and the preview's (its frame, stretched over the picture as Cutout.composite
// does).
import Testing
import Foundation
import CoreImage
@testable import VideoAgentCore

@Suite struct CustomRemovalSharpEdgeTests {
  static let ctx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
  static func look(_ strokes: [EditDocument.Stroke]) -> EditDocument.ClipBackground {
    var l = EditDocument.ClipBackground(background: "#000000", cutout: Cutout.custom)
    l.strokes = strokes
    return l
  }
  /// A rectangle's outline, its sides at these shares of the frame (y down), as Quick brush saves one.
  static func box(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> [[[Double]]] {
    [[[x0, y0], [x1, y0], [x1, y1], [x0, y1]]]
  }
  /// A circle's outline (128 sides) round (cx, cy), `r` of the frame's width across, on a frame `aspect` tall.
  static func circle(_ cx: Double, _ cy: Double, r: Double, aspect: Double) -> [[[Double]]] {
    [(0..<128).map { i in let a = Double(i) / 128 * 2 * .pi; return [cx + r * cos(a), cy + r * sin(a) / aspect] }]
  }
  static func snapped(_ id: String, _ fill: [[[Double]]]) -> EditDocument.Stroke {
    EditDocument.Stroke(id: id, t: 0, size: 0.05, points: [[0.5, 0.5]], fill: fill)
  }

  /// The mask's row at y (a share of the frame, y down): each column's grey, 0…255.
  static func row(_ m: CIImage, y: Double) -> [Int] {
    let e = m.extent, w = Int(e.width.rounded())
    var px = [UInt8](repeating: 0, count: w * 4)
    ctx.render(m, toBitmap: &px, rowBytes: w * 4, bounds: CGRect(x: e.minX, y: (e.maxY - y * e.height).rounded(.down) - 1, width: CGFloat(w), height: 1),
               format: .RGBA8, colorSpace: nil)
    return (0..<w).map { Int(px[$0 * 4]) }
  }
  /// The edge near column x (within `reach`): how many pixels it takes to go from 10 % kept to 90 % (its width), and
  /// where it crosses half (a column's middle is its number + 0.5).
  static func edge(_ r: [Int], near x: Double, reach: Int = 60) -> (width: Int, at: Double) {
    let lo = max(0, Int(x) - reach), hi = min(r.count - 1, Int(x) + reach)
    let width = (lo...hi).filter { r[$0] > 25 && r[$0] < 230 }.count
    var at = -1.0
    for i in lo..<hi where (r[i] < 128) != (r[i + 1] < 128) {
      at = Double(i) + 0.5 + Double(128 - r[i]) / Double(r[i + 1] - r[i]); break
    }
    return (width, at)
  }

  /// A snapped outline at 1080p (1080 × 1920, a phone's video, and 1920 × 1080, a landscape one), its side between
  /// pixels: kept within 3 px of its edge, and the edge where the outline is.
  @Test(arguments: [CGSize(width: 1080, height: 1920), CGSize(width: 1920, height: 1080)])
  func aSnappedOutlineIsSharpAtTheVideosSize(_ size: CGSize) throws {
    let frame = CGRect(origin: .zero, size: size), W = Double(size.width)
    let x0 = 0.3137, x1 = 0.7021
    let m = try #require(Cutout.customMask(Self.look([Self.snapped("q1", Self.box(x0, 0.2, x1, 0.8))]), frame: frame, at: 0) { _ in nil })
    #expect(m.extent == frame)
    let r = Self.row(m, y: 0.5)
    for x in [x0 * W, x1 * W] {
      let e = Self.edge(r, near: x)
      #expect(e.width <= 3, "\(size): the edge at \(x) px is \(e.width) px wide")
      #expect(abs(e.at - x) <= 1, "\(size): and crosses half at \(e.at), not \(x)")
    }
    #expect(r[Int(0.5 * W)] > 250 && r[Int(0.05 * W)] < 3 && r[Int(0.95 * W)] < 3, "kept inside, nothing outside")
    // a round thing too (its left and right sides along the middle row)
    let aspect = Double(size.height / size.width)
    let c = try #require(Cutout.customMask(Self.look([Self.snapped("q2", Self.circle(0.5, 0.5, r: 0.3013, aspect: aspect))]), frame: frame, at: 0) { _ in nil })
    let cr = Self.row(c, y: 0.5)
    for x in [(0.5 - 0.3013) * W, (0.5 + 0.3013) * W] {
      let e = Self.edge(cr, near: x)
      #expect(e.width <= 3, "\(size): the circle's edge at \(x) px is \(e.width) px wide")
      #expect(abs(e.at - x) <= 1, "\(size): and crosses half at \(e.at), not \(x)")
    }
  }

  /// Followed through a clip: moved by its track (part of a pixel), or worked out again on this frame (`StrokeTrack.shapes`),
  /// the edge is as sharp.
  @Test func aFollowedOutlineIsAsSharp() throws {
    let frame = CGRect(x: 0, y: 0, width: 1080, height: 1920)
    let x0 = 0.3137, s = Self.snapped("q3", Self.box(x0, 0.2, 0.7021, 0.8))
    // moved 0.05 of the width over a second: 27 px at half a second
    let moving = StrokeTrack(times: [0, 1], x: [0, 0.05], y: [0, 0])
    let m = try #require(Cutout.customMask(Self.look([s]), frame: frame, at: 0.5) { _ in moving })
    let e = Self.edge(Self.row(m, y: 0.5), near: (x0 + 0.025) * 1080)
    #expect(e.width <= 3, "moved: \(e.width) px wide")
    #expect(abs(e.at - (x0 + 0.025) * 1080) <= 1, "moved: crosses half at \(e.at)")
    // the shape worked out on each frame (here, a box further left on both)
    let there = Self.box(0.2219, 0.25, 0.6, 0.75)
    let reshaped = StrokeTrack(times: [0, 1], x: [0, 0], y: [0, 0], shapes: [there, there])
    let n = try #require(Cutout.customMask(Self.look([s]), frame: frame, at: 1) { _ in reshaped })
    let f = Self.edge(Self.row(n, y: 0.5), near: 0.2219 * 1080)
    #expect(f.width <= 3, "each frame's shape: \(f.width) px wide")
    #expect(abs(f.at - 0.2219 * 1080) <= 1, "each frame's shape: crosses half at \(f.at)")
  }

  /// A clip's outline is found on its frame read small (`QuickBrush.side`, 480 px): a curved ridge there is a stair of
  /// whole pixels, 4 px steps at 1920 × 1080 once drawn sharp. Its corners are smoothed (`QuickBrush.smoothed`), so the
  /// kept edge runs along the ridge, not in steps round it: within 3 px of it, and no step of more than a pixel and a half
  /// past the ridge's own slope from one column to the next (unsmoothed: 3.1 px off, 4 px steps).
  @Test func aCurveFoundSmallIsDrawnSmooth() throws {
    let w = 480, h = 270
    func ridge(_ x: Double) -> Double { 200 - 0.0015 * (x - 240) * (x - 240) }   // a hill, small picture's pixels, y down
    let on = (0..<(w * h)).map { i in Double(i / w) + 0.5 > ridge(Double(i % w) + 0.5) }   // the land under it, kept
    let loops = try #require(QuickBrush.loops(on, w: w, h: h))
    let frame = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    let m = try #require(Cutout.customMask(Self.look([Self.snapped("q5", loops)]), frame: frame, at: 0) { _ in nil })
    var px = [UInt8](repeating: 0, count: 1920 * 1080 * 4)
    Self.ctx.render(m, toBitmap: &px, rowBytes: 1920 * 4, bounds: frame, format: .RGBA8, colorSpace: nil)   // (rows top first)
    // down each column, where it turns half kept, against the ridge (4 × as big)
    var off = 0.0, step = 0.0, last: Double?
    for x in 100..<1820 {
      var at = -1.0
      for y in 100..<1079 {
        let a = Int(px[(y * 1920 + x) * 4]), b = Int(px[((y + 1) * 1920 + x) * 4])
        if a < 128 && b >= 128 { at = Double(y) + 0.5 + Double(128 - a) / Double(b - a); break }
      }
      let here = 4 * ridge((Double(x) + 0.5) / 4), slope = abs(4 * ridge((Double(x) + 1.5) / 4) - here)
      off = max(off, abs(at - here))
      if let last { step = max(step, abs(at - last) - slope) }
      last = at
    }
    #expect(off <= 3, "the kept edge strays \(off) px from the ridge")
    #expect(step <= 1.5, "and steps \(step) px past the ridge's slope from one column to the next")
    // what reaches the frame's edge still does: the bottom corners kept
    #expect(px[(1079 * 1920 + 0) * 4] > 250 && px[(1079 * 1920 + 1919) * 4] > 250)
  }

  /// The preview draws it on a smaller frame (`Cutout.previewFrame`, 1280 on its long side) and stretches that over the
  /// picture (Cutout.composite): still within 3 px at 1920 × 1080, and on the same edge as the render's.
  @Test func thePreviewsIsSharpToo() throws {
    let picture = CGSize(width: 1920, height: 1080), x0 = 0.3137
    let frame = Cutout.previewFrame(aspect: Double(picture.height / picture.width))
    #expect(frame.width == 1280 && frame.height == 720)
    #expect(Cutout.previewFrame(aspect: 1920.0 / 1080) == CGRect(x: 0, y: 0, width: 720, height: 1280))
    let m = try #require(Cutout.customMask(Self.look([Self.snapped("q4", Self.box(x0, 0.2, 0.7021, 0.8))]), frame: frame, at: 0) { _ in nil })
    let stretched = m.transformed(by: CGAffineTransform(scaleX: picture.width / frame.width, y: picture.height / frame.height))
    let e = Self.edge(Self.row(stretched, y: 0.5), near: x0 * 1920)
    #expect(e.width <= 3, "the preview's edge is \(e.width) px wide")
    #expect(abs(e.at - x0 * 1920) <= 1, "and crosses half at \(e.at), not \(x0 * 1920)")
  }

  /// A Brush stroke left as painted keeps its soft edge (a share of the brush's width), as before.
  @Test func aPaintedStrokeKeepsItsSoftEdge() throws {
    let frame = CGRect(x: 0, y: 0, width: 1080, height: 1920)
    // 108 px wide down the middle: its left side at 486 px
    let brush = EditDocument.Stroke(id: "b1", t: 0, size: 0.1, points: [[0.5, 0.3], [0.5, 0.7]])
    let m = try #require(Cutout.customMask(Self.look([brush]), frame: frame, at: 0) { _ in nil })
    let r = Self.row(m, y: 0.5)
    let e = Self.edge(r, near: 486)
    #expect(e.width >= 10 && e.width <= 30, "the brush's soft edge is \(e.width) px wide")
    #expect(r[540] > 250 && r[300] < 3)
  }
}
