import Testing
import Foundation
import CoreGraphics
@testable import VideoAgentCore

/// Quick brush keeps a small thing's own clean edge: a chat bubble cut from a whole phone screenshot is found on the
/// 480 px picture (46 × 24 px there), then its edge is found again on the same frame bigger (`snap`'s `fine`), so
/// shown large it keeps its round ends and no rim of the screen round it.
@Suite struct QuickBrushFineEdgeTests {
  static let w = 1179, h = 2556
  /// The bubble: 240 × 120 px with round ends (radius 55), a little left of the middle.
  static let bubble = CGRect(x: 400, y: 1200, width: 240, height: 120)
  static let radius: CGFloat = 55

  /// A screenshot: `ground` all over, the green bubble drawn on it (anti-aliased, as a screen draws it).
  private func screenshot(ground: CGFloat) throws -> CGImage {
    let ctx = try #require(CGContext(data: nil, width: Self.w, height: Self.h, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    ctx.setFillColor(red: ground, green: ground, blue: ground, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: Self.w, height: Self.h))
    ctx.setFillColor(red: 0.2, green: 0.78, blue: 0.35, alpha: 1)
    // (CoreGraphics' y is up: the bubble flipped so that its rows, top first, are where `inBubble` says)
    let r = CGRect(x: Self.bubble.minX, y: CGFloat(Self.h) - Self.bubble.maxY, width: Self.bubble.width, height: Self.bubble.height)
    ctx.addPath(CGPath(roundedRect: r, cornerWidth: Self.radius, cornerHeight: Self.radius, transform: nil))
    ctx.fillPath()
    return try #require(ctx.makeImage())
  }

  /// Whether pixel (x, y), rows top first, is in the bubble, its round ends included, `by` px inside its edge or more
  /// (negative: that far out).
  static func inBubble(_ x: Int, _ y: Int, by: Double = 0) -> Bool {
    let b = bubble.insetBy(dx: by, dy: by), r = max(0, Double(radius) - by)
    let px = Double(x) + 0.5, py = Double(y) + 0.5
    guard px >= b.minX, px <= b.maxX, py >= b.minY, py <= b.maxY else { return false }
    let cx = min(max(px, b.minX + r), b.maxX - r), cy = min(max(py, b.minY + r), b.maxY - r)
    return hypot(px - cx, py - cy) <= r
  }

  /// The fill drawn at the screenshot's size, near the bubble: the share of the bubble it covers (2 px in from its
  /// edge), the share of a ring round it (2 to 8 px out) it covers, and of the bounding box's four corner pockets.
  private func score(_ fill: [[[Double]]]) -> (got: Double, rim: Double, corners: Double) {
    let s = EditDocument.Stroke(id: "q", t: 0, size: 0.1, points: [[0.5, 0.5]], fill: fill)
    let px = Cutout.strokeBytes(s, w: Self.w, h: Self.h)
    var inside = 0, hit = 0, ring = 0, ringHit = 0, pocket = 0, pocketHit = 0
    for y in 1180..<1340 { for x in 380..<660 {
      let on = px[y * Self.w + x] > 127
      if Self.inBubble(x, y, by: 2) { inside += 1; if on { hit += 1 } }
      if Self.inBubble(x, y, by: -8) && !Self.inBubble(x, y, by: -2) { ring += 1; if on { ringHit += 1 } }
      // (inside the bounding box but out past the round ends by 4 px: square corners would fill these)
      if Self.bubble.contains(CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)) && !Self.inBubble(x, y, by: -4) { pocket += 1; if on { pocketHit += 1 } }
    } }
    return (Double(hit) / Double(max(1, inside)), Double(ringHit) / Double(max(1, ring)), Double(pocketHit) / Double(max(1, pocket)))
  }

  /// One scribble across the bubble's middle, on the small picture alone and with the fine one.
  private func both(ground: CGFloat) throws -> (coarse: (got: Double, rim: Double, corners: Double), fine: (got: Double, rim: Double, corners: Double)) {
    let image = try screenshot(ground: ground)
    let small = try #require(QuickBrush.picture(image)), big = try #require(QuickBrush.picture(image, longSide: QuickBrush.fineSide))
    #expect(small.h == QuickBrush.side && big.h == QuickBrush.fineSide)
    let y = Double(Self.bubble.midY) / Double(Self.h)
    let stroke = EditDocument.Stroke(t: 0, size: 0.015, points: [[450.0 / Double(Self.w), y], [590.0 / Double(Self.w), y]])
    let coarse = try #require(QuickBrush.snap(stroke, picture: small, cut: nil))
    let fine = try #require(QuickBrush.snap(stroke, picture: small, cut: nil, fine: { big }))
    return (score(coarse), score(fine))
  }

  @Test(arguments: [0.97, 0.03]) func aSmallRoundedThingKeepsItsRoundEndsAndNoRim(ground: Double) throws {
    let s = try both(ground: CGFloat(ground))
    #expect(s.fine.got > 0.98, "the whole bubble: \(s.fine)")
    #expect(s.fine.rim < 0.02, "no rim of the screen round it: \(s.fine)")
    #expect(s.fine.corners < 0.03, "round ends, not square: \(s.fine)")
    // And no worse than the small picture's own outline, which was the stair steps
    #expect(s.fine.rim + s.fine.corners <= s.coarse.rim + s.coarse.corners && s.fine.got >= s.coarse.got, "fine \(s.fine) against coarse \(s.coarse)")
  }

  /// A photo with grain on it (±6 % on each channel): the edge is still clean and the outline stays small.
  @Test func aGrainyPictureStillGivesACleanSmallOutline() throws {
    let image = try screenshot(ground: 0.97)
    func grainy(_ p: QuickBrush.Picture, seed: UInt64) -> QuickBrush.Picture {
      var rng = seed, rgb = p.rgb
      for i in rgb.indices {
        rng = rng &* 6364136223846793005 &+ 1442695040888963407
        rgb[i] = min(1, max(0, rgb[i] + (Float(rng >> 40) / Float(1 << 24) - 0.5) * 0.12))
      }
      return QuickBrush.Picture(rgb: rgb, w: p.w, h: p.h)
    }
    let small = grainy(try #require(QuickBrush.picture(image)), seed: 3)
    let big = grainy(try #require(QuickBrush.picture(image, longSide: QuickBrush.fineSide)), seed: 5)
    let y = Double(Self.bubble.midY) / Double(Self.h)
    let stroke = EditDocument.Stroke(t: 0, size: 0.015, points: [[450.0 / Double(Self.w), y], [590.0 / Double(Self.w), y]])
    let fine = try #require(QuickBrush.snap(stroke, picture: small, cut: nil, fine: { big }))
    let s = score(fine)
    #expect(s.got > 0.97 && s.rim < 0.03 && s.corners < 0.05, "\(s)")
    let points = fine.reduce(0) { $0 + $1.count }
    #expect(points < 400, "a small outline, not every grain of the edge: \(points) points")
  }

  /// Quick brush on the half of the bubble a cut-out doesn't keep yet (the other half kept): the fill meets the kept
  /// half flush, no line of the screen left between them (the cut-out's own edge isn't the thing's edge).
  @Test func aFillMeetsWhatTheCutOutKeepsFlush() throws {
    let image = try screenshot(ground: 0.97)
    let small = try #require(QuickBrush.picture(image)), big = try #require(QuickBrush.picture(image, longSide: QuickBrush.fineSide))
    // kept: the bubble's left half (on the small picture's cells)
    let k = Double(Self.w) / Double(small.w)
    var cut = [UInt8](repeating: 0, count: small.w * small.h)
    for y in 0..<small.h { for x in 0..<small.w where Double(x) * k < Double(Self.bubble.midX) && Self.inBubble(Int(Double(x) * k), Int(Double(y) * k)) { cut[y * small.w + x] = 255 } }
    let y = Double(Self.bubble.midY) / Double(Self.h)
    let stroke = EditDocument.Stroke(t: 0, size: 0.015, points: [[560.0 / Double(Self.w), y], [600.0 / Double(Self.w), y]])
    let fill = try #require(QuickBrush.snap(stroke, picture: small, cut: cut, fine: { big }))
    let px = Cutout.strokeBytes(EditDocument.Stroke(id: "q", t: 0, size: 0.1, points: [[0.5, 0.5]], fill: fill), w: Self.w, h: Self.h)
    // the bubble's pixels just right of the seam (its middle to 8 px past it), rows away from its round ends
    // (a pixel is shown if the fill has it or the cut-out keeps its small cell: the kept half ends on a cell's edge)
    var near = 0, got = 0
    for yy in 1230..<1290 { for xx in Int(Self.bubble.midX)..<Int(Self.bubble.midX) + 8 {
      near += 1
      // (through the fine picture's grid to the small one's, as refine maps them)
      let fx = Int(Double(xx) * Double(big.w) / Double(Self.w)), fy = Int(Double(yy) * Double(big.h) / Double(Self.h))
      let cx = min(small.w - 1, Int(Double(fx) * Double(small.w) / Double(big.w))), cy = min(small.h - 1, Int(Double(fy) * Double(small.h) / Double(big.h)))
      let kept = cut[cy * small.w + cx] >= 128
      if px[yy * Self.w + xx] > 127 || kept { got += 1 }
    } }
    #expect(Double(got) / Double(near) > 0.95, "flush with the kept half: \(got) of \(near)")
  }

  /// Quick erase over what an earlier Quick brush kept, on the same bubble: no thin outline of the earlier fine fill
  /// stays (its edge runs a few fine pixels into cells the 480 px cut-out marks taken away).
  @Test func aQuickEraseOverAFineFillLeavesNoOutline() throws {
    let image = try screenshot(ground: 0.97)
    let small = try #require(QuickBrush.picture(image)), big = try #require(QuickBrush.picture(image, longSide: QuickBrush.fineSide))
    let y = Double(Self.bubble.midY) / Double(Self.h)
    let brush = EditDocument.Stroke(t: 0, size: 0.015, points: [[450.0 / Double(Self.w), y], [590.0 / Double(Self.w), y]])
    let kept = try #require(QuickBrush.snap(brush, picture: small, cut: nil, fine: { big }))
    func raster(_ f: [[[Double]]], _ w: Int, _ h: Int) -> [UInt8] {
      Cutout.strokeBytes(EditDocument.Stroke(id: "q", t: 0, size: 0.1, points: [[0.5, 0.5]], fill: f), w: w, h: h)
    }
    let cut = raster(kept, small.w, small.h)           // (the cut-out as the app samples it: at the small picture's size)
    var erase = brush
    erase.erase = true
    let gone = try #require(QuickBrush.snap(erase, picture: small, cut: cut, fine: { big }))
    let before = raster(kept, Self.w, Self.h), after = raster(gone, Self.w, Self.h)
    var keptPixels = 0, left = 0
    for i in before.indices where before[i] > 127 { keptPixels += 1; if after[i] <= 127 { left += 1 } }
    #expect(Double(left) < 0.005 * Double(keptPixels), "an outline of the earlier fill stays: \(left) of \(keptPixels) pixels")
  }

  @Test func aFinePictureOfAnotherShapeIsLeftAlone() throws {
    let image = try screenshot(ground: 0.97)
    let small = try #require(QuickBrush.picture(image))
    // (a frame read the other way up: its edge isn't refined on it)
    let wrong = QuickBrush.Picture(rgb: [Float](repeating: 0.5, count: 2048 * 945 * 3), w: 2048, h: 945)
    let y = Double(Self.bubble.midY) / Double(Self.h)
    let stroke = EditDocument.Stroke(t: 0, size: 0.015, points: [[450.0 / Double(Self.w), y], [590.0 / Double(Self.w), y]])
    // (the same pixels: the loops' order and starting corners may differ from one outline to the next)
    let a = try #require(QuickBrush.snap(stroke, picture: small, cut: nil, fine: { wrong }))
    let b = try #require(QuickBrush.snap(stroke, picture: small, cut: nil))
    func pixels(_ f: [[[Double]]]) -> [UInt8] { Cutout.strokeBytes(EditDocument.Stroke(id: "q", t: 0, size: 0.1, points: [[0.5, 0.5]], fill: f), w: small.w, h: small.h) }
    let pa = pixels(a), pb = pixels(b)
    let differ = zip(pa, pb).filter { ($0 > 127) != ($1 > 127) }.count, on = pb.filter { $0 > 127 }.count
    #expect(Double(differ) < 0.02 * Double(on), "the small picture's own edge: \(differ) of \(on) pixels differ")
  }
}
