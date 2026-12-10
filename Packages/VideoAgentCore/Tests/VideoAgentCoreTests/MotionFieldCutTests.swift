// The movement worked out for Motion blur on footage that's an edit saved and brought in again: hard cuts inside it,
// and a fast zoom baked in.
import Testing
import Foundation
@testable import VideoAgentCore

@Suite struct MotionFieldCutTests {
  static let w = 180, h = 320
  static func texture(_ x: Double, _ y: Double, seed: Int, cell: Double = 8) -> Float {
    let cx = Int((x / cell).rounded(.down)), cy = Int((y / cell).rounded(.down))
    let r = Double(((cx &* 73_856_093) ^ (cy &* 19_349_663) ^ (seed &* 83_492_791)) & 0xFFFF) / 65_535
    return Float(0.15 + 0.7 * r)
  }
  /// Shot A: its texture drifting 1 px a frame to the right. Shot B: another texture zooming in `rate` a frame about the
  /// middle (a walk-away sped up: the street rushing out from the middle).
  static func shotA(_ n: Int) -> MotionFields.Grey {
    var px = [Float](repeating: 0, count: w * h)
    for y in 0..<h { for x in 0..<w { px[y * w + x] = texture(Double(x) + 0.5 - Double(n), Double(y) + 0.5, seed: 1) } }
    return .init(width: w, height: h, pixels: px)
  }
  static func shotB(_ n: Int, rate: Double = 1.06, cell: Double = 8) -> MotionFields.Grey {
    var px = [Float](repeating: 0, count: w * h)
    let z = pow(rate, Double(n)), cx = Double(w) / 2, cy = Double(h) / 2
    for y in 0..<h { for x in 0..<w { px[y * w + x] = texture(cx + (Double(x) + 0.5 - cx) / z, cy + (Double(y) + 0.5 - cy) / z, seed: 2, cell: cell) } }
    return .init(width: w, height: h, pixels: px)
  }
  /// The mean speed (px a frame) the field gives over a ring 40 to 80 px out from the middle, ahead and behind.
  static func speed(_ f: MotionField) -> (ahead: Double, behind: Double) {
    var a = 0.0, b = 0.0, n = 0
    for y in 0..<h { for x in 0..<w where (40.0...80.0).contains(hypot(Double(x) - 90, Double(y) - 160)) {
      let i = y * w + x
      a += Double((f.ahead[i] * f.ahead[i]).sum().squareRoot()); b += Double((f.behind[i] * f.behind[i]).sum().squareRoot()); n += 1
    } }
    return (a / Double(n), b / Double(n))
  }

  /// A frame all but one dark grey (the camera covered).
  static let covered = MotionFields.Grey(width: w, height: h, pixels: (0..<(w * h)).map { Float(0.08 + 0.02 * Double($0 / w) / Double(h)) })

  /// The first frame after a cut: its movement is the shot it's in (a fast zoom, 8 % a frame: about 5 px a frame 60 px
  /// out), not the other shot's. Matched against the covered frame before the cut, nothing moved there, the two ways
  /// disagreed, the slower won, and the frame stayed sharp. And the last before the cut keeps its own shot's movement
  /// (the drift's 1 px).
  @Test func aFrameNextToACutKeepsItsOwnShotsMovement() {
    // (a drawn street's frames each differ from the next by about a tenth of the grey range, as real footage does:
    // 8 px squares, not a fine noise every pixel of which changes)
    let first = MotionFields.field(previous: Self.covered, current: Self.shotB(0, rate: 1.08), next: Self.shotB(1, rate: 1.08))
    let s = Self.speed(first)
    print("first after the cut: ahead \(s.ahead), behind \(s.behind)")
    #expect(s.ahead > 2 && s.behind > 2, "the zoom's movement, both ways: \(s)")
    // the other way round: the cut just after
    let before = MotionFields.field(previous: Self.shotB(0, rate: 1.08), current: Self.shotB(1, rate: 1.08), next: Self.covered)
    let b = Self.speed(before)
    #expect(b.ahead > 2 && b.behind > 2, "the zoom's movement, both ways: \(b)")
    let last = MotionFields.field(previous: Self.shotA(3), current: Self.shotA(4), next: Self.shotB(0))
    let l = Self.speed(last)
    print("last before the cut: ahead \(l.ahead), behind \(l.behind)")
    #expect(abs(l.ahead - 1) < 0.5 && abs(l.behind - 1) < 0.5, "the drift's 1 px, both ways: \(l)")
    // inside a shot nothing's dropped: a fast zoom's frames all move
    let inside = Self.speed(MotionFields.field(previous: Self.shotB(1, rate: 1.08), current: Self.shotB(2, rate: 1.08), next: Self.shotB(3, rate: 1.08)))
    print("inside the zoom: ahead \(inside.ahead), behind \(inside.behind)")
    #expect(inside.ahead > 2.5 && inside.behind > 2.5, "\(inside)")
  }

  /// A fast zoom's movement is smooth (it grows evenly out from the middle): the field's distance from the true one, over
  /// the ring, is small, without the steps of the 8 px blocks the flow matches.
  @Test func aFastZoomsMovementIsSmooth() {
    // (fine texture: inside a big flat square the flow can't tell movement and stands still)
    let rate = 1.08
    let f = MotionFields.field(previous: Self.shotB(1, rate: rate, cell: 3), current: Self.shotB(2, rate: rate, cell: 3), next: Self.shotB(3, rate: rate, cell: 3))
    var err = 0.0, step = 0.0, n = 0
    for y in 0..<(Self.h - 1) { for x in 0..<(Self.w - 1) where (40.0...80.0).contains(hypot(Double(x) - 90, Double(y) - 160)) {
      let i = y * Self.w + x, dx = Double(x) + 0.5 - 90, dy = Double(y) + 0.5 - 160
      let truth = SIMD2<Float>(Float(dx * (rate - 1)), Float(dy * (rate - 1)))
      let d = f.ahead[i] - truth
      err += Double((d * d).sum().squareRoot())
      let s = f.ahead[i + 1] - f.ahead[i]
      step += Double((s * s).sum().squareRoot())
      n += 1
    } }
    err /= Double(n); step /= Double(n)
    print("fast zoom: \(err) px from the true movement, \(step) px a step to the next pixel")
    #expect(err < 1.6, "near the true movement: \(err)")
    #expect(step < 0.17, "no steps: \(step)")
  }

  /// Very fast footage panning ~430 px/frame at 1080p (72 small-copy px/frame): both directions stay locked past the
  /// old ~38 px search cliff, and pixels exiting the frame edges keep the in-bounds side's movement instead of snapping
  /// to zero.
  @Test func aFastPanUpTo450PxPerFrameAndItsEdgesKeepMoving() {
    let shift = -72.0
    func panFrame(_ n: Int) -> MotionFields.Grey {
      var px = [Float](repeating: 0, count: Self.w * Self.h)
      for y in 0..<Self.h {
        for x in 0..<Self.w {
          let sx = Double(x) + 0.5 - shift * Double(n)
          let sy = Double(y) + 0.5
          // Mix coarse and fine texture across the whole frame (photos + gravel).
          px[y * Self.w + x] = 0.6 * Self.texture(sx, sy, seed: 11, cell: 12) + 0.4 * Self.texture(sx, sy, seed: 17, cell: 3)
        }
      }
      return .init(width: Self.w, height: Self.h, pixels: px)
    }
    let f = MotionFields.field(previous: panFrame(0), current: panFrame(1), next: panFrame(2))
    var leftSum = 0.0, rightSum = 0.0, leftN = 0, rightN = 0
    for y in 20..<(Self.h - 20) {
      for x in 10..<60 { leftSum += Double(f.ahead[y * Self.w + x].x); leftN += 1 }
      for x in 120..<(Self.w - 10) { rightSum += Double(f.ahead[y * Self.w + x].x); rightN += 1 }
    }
    let leftMean = leftSum / Double(leftN), rightMean = rightSum / Double(rightN)
    print("fast 432 px/f pan: left edge \(leftMean), right edge \(rightMean)")
    #expect(abs(leftMean - shift) < 6, "exiting left edge keeps -72 px/f from behind: \(leftMean)")
    #expect(abs(rightMean - shift) < 6, "entering right edge keeps -72 px/f from ahead: \(rightMean)")
  }

  /// An orbiting shot whose scenery pans right (+26 px) while the ground plane below shears and turns the opposite way
  /// (-18 px mid-ground to -46 px near-ground, ~14° turn): both layers keep their true opposing motion instead of the
  /// shearing ground collapsing to still.
  @Test func anOrbitingShearingGroundPlaneKeepsMovingOppositeScenery() {
    // Non-periodic multi-scale pebble texture (avoids small-modulus hash aliasing).
    func pebbleTex(_ x: Double, _ y: Double, seed: UInt64, cell: Double) -> Float {
      let cx = UInt64(bitPattern: Int64((x / cell).rounded(.down)))
      let cy = UInt64(bitPattern: Int64((y / cell).rounded(.down)))
      var h = cx &* 0x9E37_79B9_7F4A_7C15 ^ (cy &* 0xBF58_476D_1CE4_E5B9) ^ (seed &* 0x94D0_49BB_1331_11EB)
      h ^= h >> 30; h &*= 0xBF58_476D_1CE4_E5B9; h ^= h >> 27; h &*= 0x94D0_49BB_1331_11EB; h ^= h >> 31
      return Float(0.15 + 0.7 * Double(h & 0xFFFF) / 65_535)
    }
    func orbitFrame(_ n: Int) -> MotionFields.Grey {
      var px = [Float](repeating: 0.65, count: Self.w * Self.h)
      let t = Double(n)
      // Forward ground affine step per frame around (cx=90, cy=252):
      //   (dx', dy') = (dx - 34 - 0.42*dy, dy + 0.22*dx)
      // Invert cleanly for t = +1 and compose directly for t = -1 so frame(-1), frame(0), frame(+1) match exactly.
      let cx = Double(Self.w) * 0.5, cy = 252.0
      let a2 = -0.42, b1 = 0.22, u0 = -34.0
      let det = 1.0 - a2 * b1
      for y in 0..<Self.h {
        for x in 0..<Self.w {
          if y < 120 {
            let sx = Double(x) - 26.0 * t
            px[y * Self.w + x] = 0.65 * pebbleTex(sx, Double(y), seed: 23, cell: 10) + 0.35 * pebbleTex(sx, Double(y), seed: 29, cell: 4)
          } else if y >= 186 {
            let dx = Double(x) - cx, dy = Double(y) - cy
            let sx: Double, sy: Double
            if n == 0 {
              sx = Double(x); sy = Double(y)
            } else if n == 1 {
              // Inverse of forward map: M^{-1} * ([dx, dy] - [u0, 0])
              let rx = dx - u0, ry = dy
              sx = cx + (rx - a2 * ry) / det
              sy = cy + (-b1 * rx + ry) / det
            } else {
              // n == -1: forward map pulls t=-1 coords from t=0 coords directly
              sx = cx + dx + u0 + a2 * dy
              sy = cy + dy + b1 * dx
            }
            let base = 0.55 * pebbleTex(sx, sy, seed: 31, cell: 8) + 0.45 * pebbleTex(sx, sy, seed: 37, cell: 3)
            px[y * Self.w + x] = base < 0.42 ? 0.18 : 0.68
          }
        }
      }
      return .init(width: Self.w, height: Self.h, pixels: px)
    }
    let f = MotionFields.field(previous: orbitFrame(-1), current: orbitFrame(0), next: orbitFrame(1))
    var sc = 0.0, gm = 0.0, gn = 0.0, scN = 0, gmN = 0, gnN = 0
    for y in 16..<108 { for x in 20..<(Self.w - 20) { sc += Double(f.ahead[y * Self.w + x].x); scN += 1 } }
    for y in 200..<236 { for x in 20..<(Self.w - 20) { gm += Double(f.ahead[y * Self.w + x].x); gmN += 1 } }
    for y in 268..<308 { for x in 20..<(Self.w - 20) { gn += Double(f.ahead[y * Self.w + x].x); gnN += 1 } }
    sc /= Double(scN); gm /= Double(gmN); gn /= Double(gnN)
    print("orbiting layers: scenery \(sc), ground mid \(gm), ground near \(gn)")
    #expect(sc > 20, "scenery pans right (+26): \(sc)")
    #expect(gm < -12, "mid-ground shears left (~-20): \(gm)")
    #expect(gn < -32, "near-ground shears fast left (~-48): \(gn)")
  }
}
