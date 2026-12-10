import Testing
import Foundation
@testable import VideoAgentCore

/// One Quick brush scribble across several areas keeps all of them: a landscape, a sky over a grey ridge, green hills, a
/// striped lake and grass, the land about seven tenths of the frame; one diagonal scribble from the ridge down over the
/// grass. The fill slipped over the ridge's slanted soft edge into the sky, ran out over the whole frame and was cut back
/// to where it stalled first; now the areas the line crosses are filled so a
/// slanted edge holds, and only the sky goes (`QuickBrush.land`).
@Suite struct QuickBrushAcrossAreasTests {
  static let w = 480, h = 270
  /// Which area a pixel is in: 0 sky, 1 ridge, 2 hills, 3 lake, 4 grass.
  static func area(_ x: Int, _ y: Int) -> Int {
    let ridge = 80 - Int(30 * max(0, 1 - abs(Double(x) - 300) / 90)) + (x % 7 == 0 ? 2 : 0)   // a peak at x 300, a ragged top
    if y < ridge { return 0 }
    if y < 118 { return 1 }
    if y < 150 { return 2 }
    if y < 176 { return 3 }
    return 4
  }
  static func picture(width: Int = w) -> QuickBrush.Picture {
    let w = width
    var rng: UInt64 = 11
    func noise() -> Float { rng = rng &* 6364136223846793005 &+ 1442695040888963407; return (Float(rng >> 40) / Float(1 << 24) - 0.5) * 0.04 }
    var rgb = [Float](repeating: 0, count: w * h * 3)
    for y in 0..<h { for x in 0..<w {
      let c: (Float, Float, Float)
      switch area(x, y) {
      case 0: c = (0.15, 0.35 + 0.25 * Float(y) / 90, 0.75 + 0.1 * Float(y) / 90)        // the sky, lighter down to the ridge
      case 1: c = (0.42 + (x % 9 < 2 ? 0.05 : 0), 0.38, 0.45)                            // a grey ridge, its rock in streaks
      case 2: c = (0.35, 0.5, 0.25)
      case 3: c = (0.2, 0.45 + (y % 6 < 2 ? 0.08 : 0), 0.62)                             // the lake, striped with ripples
      default: c = (0.45, 0.68, 0.25)
      }
      let i = (y * w + x) * 3
      rgb[i] = c.0 + noise(); rgb[i + 1] = c.1 + noise(); rgb[i + 2] = c.2 + noise()
    } }
    return QuickBrush.Picture(rgb: rgb, w: w, h: h)
  }

  @Test func oneScribbleAcrossTheLandKeepsAllOfItAndNotTheSky() throws {
    let p = Self.picture()
    let stroke = EditDocument.Stroke(t: 0, size: 0.04, points: [[0.6, 0.38], [0.55, 0.5], [0.5, 0.62], [0.45, 0.85]])
    let on = try #require(QuickBrush.region(stroke, picture: p, cut: nil), "nothing snapped")
    var land = 0, landHit = 0, sky = 0, skyHit = 0
    for y in 0..<Self.h { for x in 0..<Self.w {
      let i = y * Self.w + x
      if Self.area(x, y) == 0 { sky += 1; if on[i] { skyHit += 1 } } else { land += 1; if on[i] { landHit += 1 } }
    } }
    #expect(Double(land) / Double(land + sky) > 0.67, "the land is more than the leak's share")
    #expect(Double(landHit) / Double(land) > 0.9, "the land kept: \(landHit) of \(land)")
    #expect(Double(skyHit) / Double(sky) < 0.05, "the sky gone: \(skyHit) of \(sky)")
  }

  /// Hard-edged clouds in the sky (a single bright puff, a wide multi-cloud bank across >35 % of columns, and a top-edge
  /// cloud splitting the blue sky into two halves) are dropped with the sky, while a dark grounded pine tree poking up
  /// from the ridge into the sky stays kept with the land.
  @Test func hardEdgedCloudsGoWithTheSkyWhileGroundedTreesStayWithTheLand() throws {
    let w = Self.w, h = Self.h
    var rng: UInt64 = 19
    func noise() -> Float { rng = rng &* 6364136223846793005 &+ 1442695040888963407; return (Float(rng >> 40) / Float(1 << 24) - 0.5) * 0.03 }
    func isTree(_ x: Int, _ y: Int) -> Bool {
      // A dark pine tree rooted on the ridge at x = 140 (ridge is y = 80 there), rising to y = 42 in the sky.
      guard y >= 42, y < 92 else { return false }
      let halfWidth = y >= 78 ? 3 : max(1, (y - 40) / 4)
      return abs(x - 140) <= halfWidth
    }
    func isCloud(_ x: Int, _ y: Int) -> Bool {
      // Cloud 1: hard-edged bright cloud floating left of centre (x ≈ 40…110, y ≈ 16…40)
      let c1 = pow(Double(x - 75) / 36, 2) + pow(Double(y - 28) / 12, 2) <= 1
      // Cloud 2: top-touching hard-edged cloud splitting `y == 0` in the middle (x ≈ 185…265, y = 0…34)
      let c2 = y <= 34 && pow(Double(x - 225) / 42, 2) + pow(Double(y - 8) / 26, 2) <= 1
      // Cloud 3: wide sunlit cumulus bank on the right (x ≈ 340…455, y ≈ 14…44) — together >45 % of frame columns
      let c3 = pow(Double(x - 398) / 58, 2) + pow(Double(y - 29) / 15, 2) <= 1
      return c1 || c2 || c3
    }
    var rgb = [Float](repeating: 0, count: w * h * 3)
    for y in 0..<h {
      for x in 0..<w {
        let c: (Float, Float, Float)
        if isTree(x, y) {
          c = (0.11, 0.24, 0.13)
        } else if Self.area(x, y) == 0 && isCloud(x, y) {
          c = (0.94, 0.95, 0.98)
        } else {
          switch Self.area(x, y) {
          case 0: c = (0.15, 0.35 + 0.25 * Float(y) / 90, 0.75 + 0.1 * Float(y) / 90)
          case 1: c = (0.42 + (x % 9 < 2 ? 0.05 : 0), 0.38, 0.45)
          case 2: c = (0.35, 0.5, 0.25)
          case 3: c = (0.2, 0.45 + (y % 6 < 2 ? 0.08 : 0), 0.62)
          default: c = (0.45, 0.68, 0.25)
          }
        }
        let i = (y * w + x) * 3
        rgb[i] = c.0 + noise(); rgb[i + 1] = c.1 + noise(); rgb[i + 2] = c.2 + noise()
      }
    }
    let p = QuickBrush.Picture(rgb: rgb, w: w, h: h)
    let stroke = EditDocument.Stroke(t: 0, size: 0.04, points: [[0.6, 0.38], [0.55, 0.5], [0.5, 0.62], [0.45, 0.85]])
    let on = try #require(QuickBrush.region(stroke, picture: p, cut: nil), "cloudy landscape should snap to the land")
    var land = 0, landHit = 0, cloud = 0, cloudHit = 0, sky = 0, skyHit = 0, tree = 0, treeHit = 0
    for y in 0..<h {
      for x in 0..<w {
        let i = y * w + x
        if isTree(x, y) {
          tree += 1; if on[i] { treeHit += 1 }
        } else if Self.area(x, y) == 0 {
          sky += 1; if on[i] { skyHit += 1 }
          if isCloud(x, y) { cloud += 1; if on[i] { cloudHit += 1 } }
        } else {
          land += 1; if on[i] { landHit += 1 }
        }
      }
    }
    #expect(cloud > 4_000, "the clouds cover a substantial part of the sky: \(cloud)")
    #expect(Double(landHit) / Double(land) > 0.9, "the land kept: \(landHit) of \(land)")
    #expect(Double(treeHit) / Double(tree) > 0.85, "the grounded tree on the ridge stays kept: \(treeHit) of \(tree)")
    #expect(Double(cloudHit) / Double(cloud) < 0.02, "the hard-edged clouds go with the sky: \(cloudHit) of \(cloud)")
    #expect(Double(skyHit) / Double(sky) < 0.05, "the whole sky (blue and clouds) goes: \(skyHit) of \(sky)")
  }

  // Not a landscape: one thing (or two) in front of what's round it, where the fill runs out too. The land's rule isn't
  // for these, so the leak's handling stays (the fill cut back, or the stroke as painted): not most of the frame.

  /// A picture from `colour` (one colour an area), its edges a little soft as a camera's are (a 5 × 5 box blur), with
  /// some grain.
  static func soft(w: Int, h: Int, _ colour: (Int, Int) -> SIMD3<Float>) -> QuickBrush.Picture {
    var base = [SIMD3<Float>](repeating: .zero, count: w * h)
    for y in 0..<h { for x in 0..<w { base[y * w + x] = colour(x, y) } }
    var rng: UInt64 = 5
    func noise() -> Float { rng = rng &* 6364136223846793005 &+ 1442695040888963407; return (Float(rng >> 40) / Float(1 << 24) - 0.5) * 0.04 }
    var rgb = [Float](repeating: 0, count: w * h * 3)
    for y in 0..<h { for x in 0..<w {
      var sum = SIMD3<Float>.zero, count: Float = 0
      for yy in max(0, y - 1)...min(h - 1, y + 1) { for xx in max(0, x - 1)...min(w - 1, x + 1) { sum += base[yy * w + xx]; count += 1 } }
      let c = sum / count, i = (y * w + x) * 3
      rgb[i] = c.x + noise(); rgb[i + 1] = c.y + noise(); rgb[i + 2] = c.z + noise()
    } }
    return QuickBrush.Picture(rgb: rgb, w: w, h: h)
  }

  /// Whether the scribble crosses clearly different areas, and the share of the frame its fill reaches before the leak's
  /// handling (so a test below is one the land's rule is asked about).
  static func before(_ stroke: EditDocument.Stroke, _ p: QuickBrush.Picture) -> (crosses: Bool, share: Double) {
    var core = stroke
    core.size = max(1.5 / Double(p.w), stroke.size * 0.35)
    let line = Cutout.strokeBytes(core, w: p.w, h: p.h)
    let seeds = line.indices.filter { line[$0] > 127 }
    let soft = QuickBrush.soften(p)
    let fill = QuickBrush.grow(from: seeds, picture: soft, open: { _ in true }, bounded: true) ?? []
    return (QuickBrush.crossesAreas(seeds, picture: soft), Double(fill.filter { $0 }.count) / Double(p.w * p.h))
  }

  /// A person in a room, upright (a phone's frame): a plain cream wall, a door at one side, a wooden floor along the
  /// bottom, and in the middle a face, a pale shirt (its faint edge with the wall the fill crosses) and dark jeans; one
  /// scribble from the shirt down onto the jeans. Not the person, the floor and the door kept with only the wall gone.
  @Test func aScribbleOverAShirtAndJeansInARoomIsNotKeptAsLand() throws {
    let w = 270, h = 480
    let p = Self.soft(w: w, h: h) { x, y in
      let dx = Double(abs(x - 135))
      if pow(dx / 28, 2) + pow(Double(y - 85) / 34, 2) <= 1 { return SIMD3(0.85, 0.66, 0.52) }         // the face
      if y >= 400 { return SIMD3(0.55, 0.42, 0.3) }                                                   // the floor
      if y >= 270, dx <= 50, !(y >= 330 && dx < 6) { return SIMD3(0.16, 0.22, 0.42) }                 // the jeans
      if y >= 117, dx <= 75, Double(y) >= 128 + max(0, dx - 22) * 0.18, y < 270 { return SIMD3(0.74, 0.77, 0.84) }   // the shirt
      if x >= 12, x < 70, y >= 110 { return SIMD3(0.62, 0.5, 0.36) }                                  // the door
      return SIMD3(0.86, 0.83, 0.77)                                                                  // the wall
    }
    let stroke = EditDocument.Stroke(t: 0, size: 0.04, points: [[0.5, 0.4], [0.5, 0.55], [0.5, 0.7]])
    let (crosses, share) = Self.before(stroke, p)
    #expect(crosses && share > QuickBrush.leak, "the fill runs out over most of the frame: \(share)")
    let on = QuickBrush.region(stroke, picture: p, cut: nil)
    let kept = Double((on ?? []).filter { $0 }.count) / Double(w * h)
    #expect(kept < 0.5, "not the person, the floor and the door: \(kept) of the frame")
  }

  /// A bottle on a table against a wall: a cream wall under a grey ceiling, a beige table whose faint edge with the wall
  /// the fill crosses, a green bottle standing on it; one scribble from the bottle down onto the table. Not the bottle,
  /// the table and the wall kept with only the ceiling gone.
  @Test func aScribbleOverABottleAndItsTableIsNotKeptAsLand() throws {
    let w = 480, h = 270
    let p = Self.soft(w: w, h: h) { x, y in
      if (x >= 225 && x < 255 && y >= 70 && y < 185) || (x >= 234 && x < 246 && y >= 45 && y < 70) { return SIMD3(0.22, 0.45, 0.28) }   // the bottle
      if y < 36 { return SIMD3(0.62, 0.63, 0.68) }                                                    // the ceiling
      if y < 165 { return SIMD3(0.93, 0.89, 0.8) }                                                    // the wall
      return SIMD3(0.84, 0.76, 0.62)                                                                  // the table
    }
    let stroke = EditDocument.Stroke(t: 0, size: 0.04, points: [[0.5, 0.45], [0.5, 0.65], [0.5, 0.85]])
    let (crosses, share) = Self.before(stroke, p)
    #expect(crosses && share > QuickBrush.leak, "the fill runs out over most of the frame: \(share)")
    let on = QuickBrush.region(stroke, picture: p, cut: nil)
    let kept = Double((on ?? []).filter { $0 }.count) / Double(w * h)
    #expect(kept < 0.5, "not the bottle, the table and the wall: \(kept) of the frame")
  }
}
