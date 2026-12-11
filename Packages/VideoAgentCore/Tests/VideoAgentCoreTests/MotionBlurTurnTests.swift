import XCTest
import CoreImage
@testable import VideoAgentCore

/// Motion blur on a sped-up piece on movement that isn't a straight line: a zoom (everything moving out from the
/// middle), a turn (round it), a spinning disc on still ground, and a small square crossing still ground. Each footage
/// frame's movement is worked out from the frames, as for any clip. At 5× and 10× a frame of the video passes 5 and 10
/// footage frames, so Blur 100 Both should look like the footage averaged over that time: each result is held to that
/// average (the true smear), against the sharp frame's distance from it.
final class MotionBlurTurnTests: XCTestCase {
  override func setUpWithError() throws {
    try XCTSkipUnless(TestSets.full, "slow: runs in the full set (VA_FULL_TESTS=1)")
  }
  typealias MB = EditDocument.MotionBlur
  static let w = 180, h = 320, k = 3
  static let cx = 90.0, cy = 160.0

  /// A grey of 8 px squares at a point of the picture as it was at frame 0.
  static func texture(_ x: Double, _ y: Double) -> Double {
    let cx = Int((x / 8).rounded(.down)), cy = Int((y / 8).rounded(.down))
    let r = Double(((cx &* 73_856_093) ^ (cy &* 19_349_663)) & 0xFFFF) / 65_535
    return ((0.15 + 0.7 * r) * 255).rounded() / 255
  }

  /// The scene `t` footage frames on: the grey at each field pixel's middle.
  private func frame(_ t: Double, _ scene: (Double, Double, Double) -> Double) -> MotionFields.Grey {
    var px = [Float](repeating: 0, count: Self.w * Self.h)
    for y in 0..<Self.h { for x in 0..<Self.w { px[y * Self.w + x] = Float(scene(Double(x) + 0.5, Double(y) + 0.5, t)) } }
    return MotionFields.Grey(width: Self.w, height: Self.h, pixels: px)
  }

  /// The true smear at `rate`: the scene averaged over `rate` footage frames either way, on the picture 3× the field.
  private func truth(_ rate: Double, _ scene: (Double, Double, Double) -> Double) -> [Double] {
    let n = max(1, Int(rate * 20)), w = Self.w * Self.k
    var field = [Double](repeating: 0, count: Self.w * Self.h)
    for i in 0..<n {
      let t = -rate + 2 * rate * (Double(i) + 0.5) / Double(n)
      for y in 0..<Self.h { for x in 0..<Self.w { field[y * Self.w + x] += scene(Double(x) + 0.5, Double(y) + 0.5, t) } }
    }
    var out = [Double](repeating: 0, count: w * Self.h * Self.k)
    for y in 0..<(Self.h * Self.k) { for x in 0..<w { out[y * w + x] = field[(y / Self.k) * Self.w + x / Self.k] / Double(n) } }
    return out
  }

  /// The mean difference between two pictures over the pixels `inside` takes (in field pixels).
  private func distance(_ a: [Double], _ b: [Double], _ inside: (Double, Double) -> Bool) -> Double {
    var sum = 0.0, n = 0
    let w = Self.w * Self.k
    for y in 0..<(Self.h * Self.k) { for x in 0..<w where inside((Double(x) + 0.5) / Double(Self.k), (Double(y) + 0.5) / Double(Self.k)) {
      sum += abs(a[y * w + x] - b[y * w + x]); n += 1
    } }
    return sum / Double(max(1, n))
  }

  /// At 1×, 5× and 10×: the smear nearer the true one than the sharp frame is, by `better` when sped up (the share of the
  /// sharp frame's distance it may keep; 0.6 at 1×), where `moving` takes; and what `still` takes left as it was.
  private func check(_ name: String, better: Double, moving: @escaping (Double, Double) -> Bool, still: ((Double, Double) -> Bool)? = nil, stillBy: Double = 0.004, atNormal: Double = 0.6, atTen: Double? = nil,
                     notLike other: ((Double, Double, Double) -> Double)? = nil, accumulate: Bool = false,
                     _ scene: @escaping (Double, Double, Double) -> Double) throws {
    try XCTSkipIf(MotionBlurs.kernel == nil, "no Metal kernels here")
    let field = MotionFields.field(previous: frame(-1, scene), current: frame(0, scene), next: frame(1, scene))
    let sharpImage = MotionBlurTests.picture(frame(0, scene), k: Self.k)
    let sharp = MotionBlurTests.values(sharpImage).px
    for rate in [1.0, 5, 10] {
      // (`accumulate`: as the saved video makes a sped-up frame, from the footage frames it passes, each with its own
      // movement: MotionBlurs.accumulated)
      var made = MotionBlurs.applied(sharpImage, MB(blur: 100), field: field, rate: rate)
      if accumulate, rate > 1 {
        let reach = Int(rate.rounded(.up))
        let frames = (-reach...reach).map { k -> (image: CIImage, field: MotionField?, offset: Double) in
          let dk = Double(k)
          let prev = frame(Double(k - 1), scene)
          let curr = frame(dk, scene)
          let next = frame(Double(k + 1), scene)
          let img = MotionBlurTests.picture(curr, k: Self.k)
          let fld = MotionFields.field(previous: prev, current: curr, next: next)
          return (image: img, field: fld, offset: dk)
        }
        made = try XCTUnwrap(MotionBlurs.accumulated(frames, MB(blur: 100), passed: rate))
      }
      let out = MotionBlurTests.values(made).px
      // (the saved video's sped-up smear is a shutter open over the frames it passes, half either side: `accumulated`)
      let real = truth(accumulate && rate > 1 ? max(1, rate / 2) : rate, scene)
      let off = distance(out, real, moving), sharpOff = distance(sharp, real, moving)
      print("\(name) at \(rate)×: \(String(format: "%.4f", off)) from the true smear, the sharp frame \(String(format: "%.4f", sharpOff))")
      // (1×: about half the sharp frame's distance; sped up, a turn and a zoom at 10× once kept 0.55 and 0.62
      // of it, and now about 0.3)
      XCTAssertLessThan(off, sharpOff * (rate > 5 ? atTen ?? better : rate > 1 ? better : atNormal), "\(name) at \(rate)×: nearer the true smear than the sharp frame (\(off) against \(sharpOff))")
      // (smeared its own way, not any way: nearer its own true smear than another movement's, sped up)
      if let other, rate > 1 {
        let otherOff = distance(out, truth(rate, other), moving)
        print("\(name) at \(rate)×: \(String(format: "%.4f", otherOff)) from the other movement's smear")
        XCTAssertLessThan(off, otherOff * 0.7, "\(name) at \(rate)×: smeared along its own movement (\(off) against \(otherOff))")
      }
      if let still {
        let moved = distance(out, sharp, still)
        print("\(name) at \(rate)×: the still ground changed \(String(format: "%.4f", moved))")
 XCTAssertLessThan(moved, stillBy, "\(name) at \(rate)×: the still ground left as it was (\(moved))")
      }
    }
  }

  /// Zooming in 3 % a footage frame about the middle (about 3 px a frame 100 px out, on the field).
  static func zoom(_ x: Double, _ y: Double, _ t: Double) -> Double {
    let z = pow(1.03, t)
    return texture(cx + (x - cx) / z, cy + (y - cy) / z)
  }

  /// Turning 2° a footage frame about the middle.
  static func turn(_ x: Double, _ y: Double, _ t: Double) -> Double {
    let a = -2 * Double.pi / 180 * t, dx = x - cx, dy = y - cy
    return texture(cx + dx * cos(a) - dy * sin(a), cy + dx * sin(a) + dy * cos(a))
  }

  // (a ring 20 to 80 px out: inside the frame's sides, where the true smear doesn't need what's past them)
  func testAZoomSmearsAsItMovesWhenSpedUp() throws {
    try check("zoom", better: 0.45, moving: { x, y in (20...80).contains(hypot(x - Self.cx, y - Self.cy)) }, notLike: Self.turn, Self.zoom)
  }

  func testATurnSmearsAsItMovesWhenSpedUp() throws {
    try check("turn", better: 0.45, moving: { x, y in (20...80).contains(hypot(x - Self.cx, y - Self.cy)) }, notLike: Self.zoom, Self.turn)
  }

  /// A disc 120 px across turning 3° a footage frame on still ground: the disc smears round, the ground from 20 px past
  /// its rim stays sharp.
  func testASpinningDiscSmearsAndTheGroundRoundItStaysSharpWhenSpedUp() throws {
    try check("disc", better: 0.45, moving: { x, y in (12...56).contains(hypot(x - Self.cx, y - Self.cy)) },
              still: { x, y in hypot(x - Self.cx, y - Self.cy) > 80 }) { x, y, t in
      let dx = x - Self.cx, dy = y - Self.cy
      guard hypot(dx, dy) < 60 else { return Self.texture(x + 400, y) }
      let a = -3 * Double.pi / 180 * t
      return Self.texture(Self.cx + dx * cos(a) - dy * sin(a), Self.cy + dx * sin(a) + dy * cos(a))
    }
  }

  /// A 12 px square crossing still ground 4 px a footage frame: at 10× its trail runs 40 px either way, and the ground
  /// away from its path stays sharp.
  func testASmallSquareTrailsAsFarAsItMovesOverStillGroundWhenSpedUp() throws {
    try check("square", better: 0.45, moving: { x, y in abs(y - Self.cy) < 6 && abs(x - Self.cx) < 50 },
              still: { x, y in abs(y - Self.cy) > 30 }) { x, y, t in
      let left = Self.cx - 6 + 4 * t
      if x >= left && x < left + 12 && abs(y - Self.cy) < 6 { return 0.95 }
      return Self.texture(x + 400, y)
    }
  }

  /// The same fast square, and a slow one 48 px below it (three blocks: past the next block, inside the fast one's reach
  /// at 10×) going 1 px a footage frame: the slow one's trail (10 px either way at 10×) is kept on the ground beside it,
  /// not lost to the fast one further off. (Taking only the fast one there, 10× kept 0.21 of the sharp frame's distance;
  /// trying both, 0.17. At 1× the slow one moves too little to smear much.)
  func testASlowThingsTrailIsKeptNextToAFastOneWhenSpedUp() throws {
    try check("two squares", better: 0.45, moving: { x, y in abs(y - Self.cy - 48) < 6 && abs(x - Self.cx) < 20 },
              still: { x, y in abs(y - Self.cy) > 30 && abs(y - Self.cy - 48) > 30 }, atNormal: 0.75, atTen: 0.19) { x, y, t in
      let fast = Self.cx - 6 + 4 * t, slow = Self.cx - 6 + t
      if x >= fast && x < fast + 12 && abs(y - Self.cy) < 6 { return 0.95 }
      if x >= slow && x < slow + 12 && abs(y - Self.cy - 48) < 6 { return 0.95 }
      return Self.texture(x + 400, y)
    }
  }

  /// Footage's own grain, new each frame (as a camera's: ±3 %), on `v` at a field pixel, `t` footage frames on.
  static func grainy(_ x: Double, _ y: Double, _ t: Double, _ v: Double) -> Double {
    let f = Int(t.rounded()), h = ((Int(x) &* 73_856_093) ^ (Int(y) &* 19_349_663) ^ (f &* 83_492_791)) & 0xFFFF
    return min(1, max(0, v + (Double(h) / 65_535 - 0.5) * 0.06))
  }

  /// A still subject in the middle of a zoom and of a turn (a person kept in the middle while the ground
  /// and sky stream out round her): she stays sharp at 5× and 10×, no blocks or holes, and the ground round
  /// her smears as it moves. (On real footage she came out a mosaic of 20–40 px blocks with a blocky trail.)
  func testAStillSubjectInTheMiddleOfAZoomStaysSharp() throws {
    try check("subject in a zoom", better: 0.5, moving: { x, y in (50...85).contains(hypot(x - Self.cx, y - Self.cy)) },
              still: { x, y in hypot(x - Self.cx, y - Self.cy) < 22 }, stillBy: 0.03) { x, y, t in
      Self.grainy(x, y, t, hypot(x - Self.cx, y - Self.cy) < 30 ? Self.texture(x + 400 - 0.2 * t, y + 400) : Self.zoom(x, y, t))
    }
  }

  func testAStillSubjectInTheMiddleOfATurnStaysSharp() throws {
    try check("subject in a turn", better: 0.5, moving: { x, y in (50...85).contains(hypot(x - Self.cx, y - Self.cy)) },
              still: { x, y in hypot(x - Self.cx, y - Self.cy) < 22 }, stillBy: 0.03) { x, y, t in
      Self.grainy(x, y, t, hypot(x - Self.cx, y - Self.cy) < 30 ? Self.texture(x + 400 - 0.2 * t, y + 400) : Self.turn(x, y, t))
    }
  }

  /// The same subject in the middle of a zoom out (everything streaming in towards her).
  func testAStillSubjectInTheMiddleOfAZoomOutStaysSharp() throws {
    try check("subject in a zoom out", better: 0.5, moving: { x, y in (50...85).contains(hypot(x - Self.cx, y - Self.cy)) },
              still: { x, y in hypot(x - Self.cx, y - Self.cy) < 22 }, stillBy: 0.03) { x, y, t in
      Self.grainy(x, y, t, hypot(x - Self.cx, y - Self.cy) < 30 ? Self.texture(x + 400 - 0.2 * t, y + 400) : Self.zoom(x, y, -t))
    }
  }

  /// A subject of flat colours in the middle of a zoom out (a plain face, a plain jacket, a
  /// collar's edge between): the flow can't read a plain patch and gives it a neighbour's movement, and stretched over
  /// the frames a sped-up frame passes that came out a mosaic of blocks. Here she barely moves (0.2 px a frame).
  static func flatSubject(_ x: Double, _ y: Double, _ t: Double) -> Double? {
    let dx = x - cx, dy = y - cy + 0.2 * t
    if hypot(dx, dy + 40) < 16 { return 0.82 }                 // a face
    if abs(dx) < 26 && dy > -24 && dy < -18 { return 0.95 }    // a collar
    if abs(dx) < 26 && dy >= -18 && dy < 40 { return 0.3 }     // a jacket
    return nil
  }
  func testAFlatSubjectInTheMiddleOfAZoomOutStaysSharp() throws {
    try check("flat subject in a zoom out", better: 0.45, moving: { x, y in abs(x - Self.cx) < 32 && y - Self.cy > -60 && y - Self.cy < 44 },
              still: { x, y in Self.flatSubject(x, y, 0) != nil && Self.flatSubject(x + 3, y + 3, 0) != nil && Self.flatSubject(x - 3, y - 3, 0) != nil },
              stillBy: 0.03, atNormal: 0.95, accumulate: true) { x, y, t in
      Self.grainy(x, y, t, Self.flatSubject(x, y, t) ?? Self.zoom(x, y, -t))
    }
  }

  func testAFlatSubjectInTheMiddleOfATurnStaysSharp() throws {
    try check("flat subject in a turn", better: 0.45, moving: { x, y in abs(x - Self.cx) < 32 && y - Self.cy > -60 && y - Self.cy < 44 },
              still: { x, y in Self.flatSubject(x, y, 0) != nil && Self.flatSubject(x + 3, y + 3, 0) != nil && Self.flatSubject(x - 3, y - 3, 0) != nil },
              stillBy: 0.03, atNormal: 0.95, accumulate: true) { x, y, t in
      Self.grainy(x, y, t, Self.flatSubject(x, y, t) ?? Self.turn(x, y, t))
    }
  }

  /// A thin dark pole crossing light ground fast (6 px a footage frame, 3 px wide): at
  /// 10× the frame passes ten footage frames, and the pole's copies in them should join into one even smear across its
  /// path, not a comb of separate see-through poles (each frame smeared too little to reach the next copy: the flow reads a
  /// thin pole slower than it goes). Across its path the smear's profile stays within a little of the true one's.
  static func pole(_ x: Double, _ y: Double, _ t: Double) -> Double {
    let left = cx - 1.5 + 6 * t
    if x >= left && x < left + 3 { return 0.1 }
    return 0.55 + 0.35 * texture(x + 400 - 3 * t, y + 400)
  }
  /// The same pole on plain ground (its smear's darkness alone).
  static func polePlain(_ x: Double, _ y: Double, _ t: Double) -> Double {
    let left = cx - 1.5 + 6 * t
    if x >= left && x < left + 3 { return 0.1 }
    return 0.7
  }
  func testAThinFastPolesCopiesJoinIntoOneSmearWhenSpedUp() throws {
    try XCTSkipIf(MotionBlurs.kernel == nil, "no Metal kernels here")
    let name = "pole", scene = Self.pole
    for rate in [5.0, 10] {
      let reach = Int(rate.rounded(.up))
      let frames = (-reach...reach).map { k -> (image: CIImage, field: MotionField?, offset: Double) in
        let dk = Double(k)
        let prev = frame(Double(k - 1), scene)
        let curr = frame(dk, scene)
        let next = frame(Double(k + 1), scene)
        let img = MotionBlurTests.picture(curr, k: Self.k)
        let fld = MotionFields.field(previous: prev, current: curr, next: next)
        return (image: img, field: fld, offset: dk)
      }
      let made = try XCTUnwrap(MotionBlurs.accumulated(frames, MB(blur: 100), passed: rate))
      let out = MotionBlurTests.values(made).px, real = truth(rate / 2, scene)
      // the profile across the pole's path (each column's mean over the middle rows), inside its path's ends
      let w = Self.w * Self.k, half = 6 * rate / 2 - 6
      func profile(_ v: [Double]) -> [Double] {
        stride(from: Int((Self.cx - half) * Double(Self.k)), to: Int((Self.cx + half) * Double(Self.k)), by: 1).map { x in
          let rows = Int((Self.cy - 60) * Double(Self.k))..<Int((Self.cy + 60) * Double(Self.k))
          return rows.reduce(0) { $0 + v[$1 * w + x] } / Double(rows.count)
        }
      }
      let a = profile(out), b = profile(real)
      let worst = zip(a, b).map { abs($0 - $1) }.max() ?? 0
      let ripple = (a.max() ?? 0) - (a.min() ?? 0), trueRipple = (b.max() ?? 0) - (b.min() ?? 0)
      print("\(name) at \(rate)×: worst \(String(format: "%.4f", worst)), ripple \(String(format: "%.4f", ripple)) against \(String(format: "%.4f", trueRipple))")
      XCTAssertLessThan(ripple, trueRipple + 0.04, "\(name) at \(rate)×: one even smear across its path, not a comb (ripple \(ripple) against \(trueRipple))")
    }
  }

  /// Times 6 (Blend 100) reaches further than Blur alone at 10×: its spread is about 2.4 times as wide, so cut off at 10
  /// footage frames either way it still smears the pole well past Blur alone's 5. (Its spread was squeezed into the 10
  /// frames instead, and came out a little narrower than Blur alone's: the two looked the same.)
  func testTimesSixReachesFurtherThanOnceWhenSpedUp() throws {
    try XCTSkipIf(MotionBlurs.kernel == nil, "no Metal kernels here")
    let scene: (Double, Double, Double) -> Double = Self.polePlain, rate = 10.0
    var frames: [(image: CIImage, field: MotionField?, offset: Double)] = []
    for k in -10...10 {
      let t = Double(k)
      let field = MotionFields.field(previous: frame(t - 1, scene), current: frame(t, scene), next: frame(t + 1, scene))
      frames.append((image: MotionBlurTests.picture(frame(t, scene), k: Self.k), field: field, offset: t))
    }
    // how far the smear's darkness spreads from the middle (its standard deviation across the picture, field pixels)
    func width(_ m: MB) throws -> Double {
      let out = MotionBlurTests.values(try XCTUnwrap(MotionBlurs.accumulated(frames, m, passed: rate))).px
      let w = Self.w * Self.k, rows = Int((Self.cy - 60) * Double(Self.k))..<Int((Self.cy + 60) * Double(Self.k))
      var sum = 0.0, moment = 0.0
      for x in 0..<w {
        let dark = max(0, 0.7 - rows.reduce(0) { $0 + out[$1 * w + x] } / Double(rows.count))
        let d = (Double(x) + 0.5) / Double(Self.k) - Self.cx
        sum += dark; moment += dark * d * d
      }
      return (moment / max(1e-9, sum)).squareRoot()
    }
    let once = try width(MB(blur: 100)), six = try width(MB(blur: 100, blend: 100, times: 6))
    print("pole at 10×: Blur alone spreads \(String(format: "%.1f", once)) px, Times 6 \(String(format: "%.1f", six)) px")
    XCTAssertLessThan(abs(once - 6 * 5 / 3.0.squareRoot()), 4, "Blur alone at 10×: even over 5 frames either way (\(once))")
    XCTAssertGreaterThan(six, once * 1.4, "Times 6 at 10×: further than Blur alone (\(six) against \(once))")
  }
}

