import Testing
import Foundation
import CoreImage
@testable import VideoAgentCore

/// Custom removal's Quick brush and Quick erase (QuickBrush.swift): a scribble fills the whole thing under it.
@Suite struct QuickBrushTests {
  /// A made-up frame, w × h: `colour(x, y)` (0…1) with grain of ±`grain` on each channel.
  private func picture(_ w: Int, _ h: Int, grain: Float = 0.02, seed: UInt64 = 7, _ colour: (Int, Int) -> (Float, Float, Float)) -> QuickBrush.Picture {
    var rng = seed
    func noise() -> Float { rng = rng &* 6364136223846793005 &+ 1442695040888963407; return (Float(rng >> 40) / Float(1 << 24) - 0.5) * 2 * grain }
    var rgb = [Float](repeating: 0, count: w * h * 3)
    for y in 0..<h { for x in 0..<w {
      let c = colour(x, y), i = (y * w + x) * 3
      rgb[i] = min(1, max(0, c.0 + noise())); rgb[i + 1] = min(1, max(0, c.1 + noise())); rgb[i + 2] = min(1, max(0, c.2 + noise()))
    } }
    return QuickBrush.Picture(rgb: rgb, w: w, h: h)
  }

  /// The share of `want`'s pixels the fill got, and the share of the fill outside `want`.
  private func score(_ fill: [[[Double]]], w: Int, h: Int, _ want: (Int, Int) -> Bool) -> (got: Double, extra: Double) {
    let s = EditDocument.Stroke(id: "q", t: 0, size: 0.1, points: [[0.5, 0.5]], fill: fill)
    let px = Cutout.strokeBytes(s, w: w, h: h)
    var inside = 0, hit = 0, outside = 0, on = 0
    for y in 0..<h { for x in 0..<w {
      let filled = px[y * w + x] > 127, wanted = want(x, y)
      if wanted { inside += 1; if filled { hit += 1 } }
      if filled { on += 1; if !wanted { outside += 1 } }
    } }
    return (Double(hit) / Double(max(1, inside)), Double(outside) / Double(max(1, on)))
  }

  private let orange: (Float, Float, Float) = (1, 0.5, 0), blue: (Float, Float, Float) = (0.1, 0.3, 0.9)

  @Test func aScribbleInsideADiscFillsTheWholeDiscAndStopsAtItsEdge() throws {
    let w = 320, h = 240
    let disc = { (x: Int, y: Int) in hypot(Double(x) - 200, Double(y) - 120) <= 60 }
    let p = picture(w, h) { disc($0, $1) ? self.blue : self.orange }
    // a short scribble near the disc's middle, far smaller than the disc
    let stroke = EditDocument.Stroke(t: 0, size: 0.05, points: [[190.0 / 320, 0.5], [210.0 / 320, 0.5]])
    let fill = try #require(QuickBrush.snap(stroke, picture: p, cut: nil))
    let s = score(fill, w: w, h: h, disc)
    #expect(s.got > 0.95, "the whole disc: \(s)")
    #expect(s.extra < 0.04, "not past its edge: \(s)")
  }

  @Test func aThingTouchingTheFramesEdgeStillFillsToItsOwnEdges() throws {
    let w = 240, h = 320
    // a blue column up from the bottom edge, its top rounded off
    let thing = { (x: Int, y: Int) in x >= 80 && x < 140 && (y >= 200 || hypot(Double(x) - 110, Double(y) - 200) <= 30) }
    let p = picture(w, h) { thing($0, $1) ? self.blue : self.orange }
    let stroke = EditDocument.Stroke(t: 0, size: 0.04, points: [[110.0 / 240, 250.0 / 320], [112.0 / 240, 270.0 / 320]])
    let fill = try #require(QuickBrush.snap(stroke, picture: p, cut: nil))
    let s = score(fill, w: w, h: h, thing)
    #expect(s.got > 0.95 && s.extra < 0.05, "\(s)")
  }

  @Test func aGentleShadeIsCrossedAndAnEdgeIsNot() throws {
    // a background shading from light to dark grey across the frame (no edge), a red square on it
    let w = 300, h = 200
    let square = { (x: Int, y: Int) in x >= 200 && x < 260 && y >= 70 && y < 130 }
    let p = picture(w, h) { x, y in
      if square(x, y) { return (0.9, 0.1, 0.1) }
      let v = 0.8 - 0.5 * Float(x) / Float(w)
      return (v, v, v)
    }
    // Quick erase on the shaded background, the cut-out keeping everything but... nothing: the background's left side
    // only is kept, so it fills what's kept of it and no more (the cut is an edge too)
    var cut = [UInt8](repeating: 0, count: w * h)
    for y in 0..<h { for x in 0..<(w / 2) { cut[y * w + x] = 255 } }
    let erase = EditDocument.Stroke(t: 0, erase: true, size: 0.04, points: [[0.1, 0.5], [0.15, 0.55]])
    let fill = try #require(QuickBrush.snap(erase, picture: p, cut: cut))
    let s = score(fill, w: w, h: h) { x, _ in x < w / 2 }
    #expect(s.got > 0.95 && s.extra < 0.02, "the kept half, across the shade: \(s)")
    // Quick brush on the square, all of it taken away: just the square
    let keep = EditDocument.Stroke(t: 0, size: 0.03, points: [[230.0 / 300, 0.5]])
    let square2 = try #require(QuickBrush.snap(keep, picture: p, cut: [UInt8](repeating: 0, count: w * h)))
    let s2 = score(square2, w: w, h: h, square)
    #expect(s2.got > 0.95 && s2.extra < 0.05, "\(s2)")
  }

  @Test func quickBrushOnlyFillsWhatsTakenAwayAndQuickEraseOnlyWhatsKept() throws {
    let w = 200, h = 200
    let disc = { (x: Int, y: Int) in hypot(Double(x) - 100, Double(y) - 100) <= 70 }
    let p = picture(w, h) { disc($0, $1) ? self.blue : self.orange }
    // the cut-out kept the disc's left half
    var cut = [UInt8](repeating: 0, count: w * h)
    for y in 0..<h { for x in 0..<100 where disc(x, y) { cut[y * w + x] = 255 } }
    let stroke = [[0.5, 0.45], [0.55, 0.55]]
    let keep = try #require(QuickBrush.snap(EditDocument.Stroke(t: 0, size: 0.04, points: stroke), picture: p, cut: cut))
    let k = score(keep, w: w, h: h) { x, y in disc(x, y) && x >= 100 }
    #expect(k.got > 0.93 && k.extra < 0.06, "Quick brush: the disc's missing half: \(k)")
    let erase = try #require(QuickBrush.snap(EditDocument.Stroke(t: 0, erase: true, size: 0.04, points: [[0.4, 0.5]]), picture: p, cut: cut))
    let e = score(erase, w: w, h: h) { x, y in disc(x, y) && x < 100 }
    #expect(e.got > 0.93 && e.extra < 0.06, "Quick erase: the kept half: \(e)")
  }

  // Busy made-up pictures, where a colour fill alone runs out over most of the frame.

  /// A tower with rows of windows up from a street, between two buildings with windows of their own; the sky hazes into
  /// the street's colour at the horizon, and the street at the tower's foot is near the tower's colour, so the fill runs
  /// out through there over the street and the sky (most of the frame).
  private func towerStreet() -> (QuickBrush.Picture, (Int, Int) -> Bool) {
    let w = 200, h = 360
    let tower = { (x: Int, y: Int) in x >= 85 && x < 115 && y >= 110 && y < 300 }
    let street: (Float, Float, Float) = (0.62, 0.58, 0.48), sky: (Float, Float, Float) = (0.35, 0.6, 0.95)
    let p = picture(w, h) { x, y in
      if tower(x, y) { return (x - 85) % 8 == 3 || (x - 85) % 8 == 4 ? ((y - 110) % 10 >= 4 && (y - 110) % 10 <= 6 ? (0.25, 0.28, 0.32) : (0.86, 0.82, 0.72)) : (0.86, 0.82, 0.72) }
      if (x < 40 || x >= 160) && y >= 100 && y < 320 {
        if x % 7 == 2 || x % 7 == 3, y % 9 >= 3 && y % 9 <= 5 { return (0.2, 0.22, 0.26) }
        return x >= 160 ? (0.62, 0.3, 0.22) : (0.75, 0.74, 0.72)
      }
      if y >= 300 { return street }
      let k = Float(max(0, min(1, Double(y - 200) / 100)))
      return (sky.0 * (1 - k) + street.0 * k, sky.1 * (1 - k) + street.1 * k, sky.2 * (1 - k) + street.2 * k)
    }
    return (p, tower)
  }

  @Test func aScribbleUpATowerOnABusyStreetKeepsTheTowerWhereTheFillRunsOut() throws {
    let (p, tower) = towerStreet()
    // the scribble up the tower's middle, the brush as wide as the tower
    let stroke = EditDocument.Stroke(t: 0, size: 0.1, points: [[0.5, 150.0 / 360], [0.5, 260.0 / 360]])
    let fill = try #require(QuickBrush.snap(stroke, picture: p, cut: nil), "stayed as painted")
    let s = score(fill, w: p.w, h: p.h, tower)
    #expect(s.got > 0.9, "the whole tower, windows and all: \(s)")
    #expect(s.extra < 0.06, "not the street or the sky: \(s)")
  }

  @Test func aFillStallsAtTheLastStepBeforeItRunsOutAndNeverWhenItCreeps() throws {
    // costs of a fill that stalls: 300 pixels up to 0.01, 20 more at 0.03, then it runs out at 0.08
    var stalls = [Float](repeating: .infinity, count: 1000)
    for i in 0..<300 { stalls[i] = 0.01 }
    for i in 300..<320 { stalls[i] = 0.03 }
    for i in 320..<900 { stalls[i] = 0.08 }
    let k = try #require(QuickBrush.stall(stalls, least: 100, most: 400))
    #expect(stalls.filter { QuickBrush.step($0) <= k }.count == 320, "the 320 before it ran out, at step \(k)")
    #expect(QuickBrush.stall(stalls, least: 100, most: 290) == nil, "more than it may take")
    #expect(QuickBrush.stall(stalls, least: 400, most: 800) == nil, "less than it needs")
    // one that spreads a little more at every step (over a busy texture) never stalls
    let creeps = (0..<900).map { Float($0) / 900 * QuickBrush.limit }
    #expect(QuickBrush.stall(creeps, least: 100, most: 300) == nil)
    // `n` more pixels at each step (a cost in the middle of that step)
    func costs(_ more: [Int: Int]) -> [Float] {
      more.sorted { $0.key < $1.key }.flatMap { k, n in [Float](repeating: (Float(k) - 0.5) * QuickBrush.limit / Float(QuickBrush.steps), count: n) }
    }
    // stalled, then growing a little at a time before running out at once, or growing a quarter at every step: either
    // way where it stalled (not what came in meanwhile, which can be the start of the leak)
    let wings = costs([2: 300, 6: 20, 10: 100, 14: 580])
    let w = try #require(QuickBrush.stall(wings, least: 100, most: 500))
    #expect(wings.filter { QuickBrush.step($0) <= w }.count == 300, "where it stalled, at step \(w)")
    let grows = costs([2: 300, 9: 75, 10: 94, 11: 117, 12: 146, 13: 183, 14: 229, 15: 2000])
    let g = try #require(QuickBrush.stall(grows, least: 100, most: 2000))
    #expect(grows.filter { QuickBrush.step($0) <= g }.count == 300, "where it stalled, at step \(g)")
  }

  /// A clear bottle held up in a hand in a shop: shelves of packets down the right, a pale floor; the bottle's body deep
  /// blue with a white label, its shoulder and neck pale where the floor shows through, fading into the floor with no
  /// edge; the hand under it on the left. `bottle`, `hand`: where each is.
  private func bottleInHand() -> (QuickBrush.Picture, bottle: (Int, Int) -> Bool, hand: (Int, Int) -> Bool) {
    let w = 240, h = 400
    let bottle = { (x: Int, y: Int) -> Bool in
      let dx = Double(x) - 130
      if y >= 40 && y < 110 { return abs(dx) <= 14 + Double(y - 40) * 0.6 }    // neck and shoulder
      return y >= 110 && y < 380 && abs(dx) <= 56
    }
    let hand = { (x: Int, y: Int) in !bottle(x, y) && hypot(Double(x) - 60, Double(y) - 300) <= 38 || (x < 70 && y >= 300 && y < 400 && x >= 30) }
    let p = picture(w, h) { x, y in
      if bottle(x, y) {
        if y >= 200 && y < 290 && abs(x - 130) <= 36 { return (0.95, 0.95, 0.95) }        // the label
        let pale = Float(max(0, min(1, Double(170 - y) / 80)))                         // see-through at the top
        return (0.1 + 0.8 * pale, 0.15 + 0.75 * pale, 0.85 + 0.07 * pale)
      }
      if hand(x, y) { return y >= 335 ? (0.08, 0.08, 0.1) : (0.88, 0.68, 0.56) }         // a sleeve under it
      if x >= 200 { return y % 24 < 3 ? (0.9, 0.9, 0.9) : (y / 24 + x / 13) % 3 == 0 ? (0.8, 0.2, 0.2) : (y / 24) % 2 == 0 ? (0.2, 0.5, 0.3) : (0.3, 0.3, 0.6) }
      return (0.9, 0.91, 0.93)                                                              // the floor
    }
    return (p, bottle, hand)
  }

  /// What Apple's cut-out would see standing out there: the bottle and the hand as one thing, and a packet on a shelf.
  private func subjects(_ p: QuickBrush.Picture, _ bottle: (Int, Int) -> Bool, _ hand: (Int, Int) -> Bool) -> [[UInt8]] {
    var held = [UInt8](repeating: 0, count: p.w * p.h), packet = held
    for y in 0..<p.h { for x in 0..<p.w {
      if bottle(x, y) || hand(x, y) { held[y * p.w + x] = 255 }
      if x >= 205 && y >= 50 && y < 70 { packet[y * p.w + x] = 255 }
    } }
    return [packet, held]
  }

  @Test func aScribbleOnABottleInAHandTakesTheBottleAndTheHandWhereTheCutOutSeesThem() throws {
    let (p, bottle, hand) = bottleInHand()
    let both = { (x: Int, y: Int) in bottle(x, y) || hand(x, y) }
    let down = EditDocument.Stroke(t: 0, size: 0.1, points: [[130.0 / 240, 60.0 / 400], [132.0 / 240, 250.0 / 400], [134.0 / 240, 360.0 / 400]])
    // the colour fill alone runs out through the see-through neck over the floor: as painted
    #expect(QuickBrush.snap(down, picture: p, cut: nil) == nil, "the fill alone")
    let subjects = subjects(p, bottle, hand)
    let fill = try #require(QuickBrush.snap(down, picture: p, cut: nil, subjects: subjects))
    let s = score(fill, w: p.w, h: p.h, both)
    #expect(s.got > 0.96 && s.extra < 0.03, "the bottle and the hand, out to their edges: \(s)")
    // a scribble over the hand alone takes the same
    let onHand = EditDocument.Stroke(t: 0, size: 0.08, points: [[50.0 / 240, 290.0 / 400], [60.0 / 240, 320.0 / 400]])
    let h2 = try #require(QuickBrush.snap(onHand, picture: p, cut: nil, subjects: subjects))
    #expect(score(h2, w: p.w, h: p.h, both).got > 0.96)
    // with the hand already kept, Quick brush brings back the bottle, not the hand again (nor past them)
    var cut = [UInt8](repeating: 0, count: p.w * p.h)
    for y in 0..<p.h { for x in 0..<p.w where hand(x, y) { cut[y * p.w + x] = 255 } }
    let rest = try #require(QuickBrush.snap(down, picture: p, cut: cut, subjects: subjects))
    let r = score(rest, w: p.w, h: p.h, bottle)
    #expect(r.got > 0.96 && r.extra < 0.03, "\(r)")
    // another piece of the same thing elsewhere in the frame (a packet the cut-out lumps in with it) stays out
    var lumped = subjects
    for y in 330..<370 { for x in 205..<235 { lumped[1][y * p.w + x] = 255 } }
    let alone = try #require(QuickBrush.snap(down, picture: p, cut: nil, subjects: lumped))
    #expect(score(alone, w: p.w, h: p.h) { x, y in x >= 205 && x < 235 && y >= 330 && y < 370 }.got < 0.02, "not the piece across the frame")
  }

  @Test func theThingsALineLiesOnAreTakenOnlyWhereTheyJoinIt() throws {
    // a line down the middle of a 100 × 100 frame, x 50, y 10 to 89 (80 pixels)
    let w = 100, h = 100
    let line = (10..<90).map { $0 * w + 50 }
    func mask(_ on: (Int, Int) -> Bool) -> [UInt8] { (0..<(w * h)).map { on($0 % w, $0 / w) ? 255 : 0 } }
    let all = { (_: Int) in true }
    // one it grazes (an eighth of the line), and one under part of it but not half: neither
    let grazed = mask { x, y in x >= 40 && x < 60 && y < 20 }, part = mask { x, y in x >= 40 && x < 60 && y < 40 }
    #expect(QuickBrush.subject([grazed], under: line, open: all, w: w, h: h, painted: 0) == nil, "grazed")
    #expect(QuickBrush.subject([part], under: line, open: all, w: w, h: h, painted: 0) == nil, "under less than half")
    // under most of it: that thing, but not another piece of it across the frame
    let most = mask { x, y in (x >= 30 && x < 70 && y < 60) || (x >= 85 && y >= 70) }
    let on = try #require(QuickBrush.subject([most], under: line, open: all, w: w, h: h, painted: 0))
    #expect(on.filter { $0 }.count == 40 * 60, "the piece joined to the line")
    #expect(!on[80 * w + 90], "not the piece across the frame")
    // together they're under half of it: both (each holding a fifth or more)
    let lower = mask { x, y in x >= 45 && x < 55 && y >= 40 && y < 70 }
    let both = try #require(QuickBrush.subject([part, lower], under: line, open: all, w: w, h: h, painted: 0))
    #expect(both.filter { $0 }.count == 20 * 40 + 10 * 30)
    // where it can't work (already kept), it isn't taken; and a sliver smaller than half the brush's stroke isn't taken
    let left = { (i: Int) in i % w < 50 || i / w >= 60 }
    let open = try #require(QuickBrush.subject([most], under: line.map { $0 - 1 }, open: left, w: w, h: h, painted: 0))
    #expect(!open[30 * w + 60] && open[30 * w + 40])
    #expect(QuickBrush.subject([most], under: line, open: all, w: w, h: h, painted: 6000) == nil, "under half of 6000")
  }

  // Where Apple's cut-out sees the two side buildings but not the tower between them, a fill can stall at the tower's
  // raised middle bay: a thin column, its wings and spire left out.

  /// A tower between two buildings: two wings with a grid of windows, a raised middle bay of its own
  /// lighter stone and narrower windows, set in by a shadowed groove each side and rising higher, and a spire on top.
  /// The sky hazes toward the horizon and the street is pale at the tower's foot, so the fill runs out over them, and
  /// the side buildings' stone is near the tower's; the buildings run off the frame's sides and the street off its foot.
  /// Returns the tower, its bay and the side buildings.
  private func towerWithABay() -> (QuickBrush.Picture, tower: (Int, Int) -> Bool, bay: (Int, Int) -> Bool, buildings: (Int, Int) -> Bool) {
    let w = 200, h = 360
    let bay = { (x: Int, y: Int) in x >= 91 && x < 109 && y >= 70 && y < 300 }
    let spire = { (x: Int, y: Int) in x >= 99 && x < 101 && y >= 40 && y < 70 }
    let tower = { (x: Int, y: Int) in (x >= 72 && x < 128 && y >= 100 && y < 300) || bay(x, y) || spire(x, y) }
    let left = { (x: Int, y: Int) in x < 50 && y >= 20 - x / 3 }, right = { (x: Int, y: Int) in x >= 152 && y >= (200 - x) / 3 }
    let p = picture(w, h) { x, y in
      if bay(x, y) {
        if x == 91 || x == 108 { return (0.36, 0.33, 0.30) }                                     // the grooves' shadow
        return (x - 92) % 4 == 1 && (y - 70) % 8 >= 2 && (y - 70) % 8 <= 5 ? (0.30, 0.34, 0.42) : (0.94, 0.91, 0.82)
      }
      if spire(x, y) { return (0.80, 0.78, 0.72) }
      if tower(x, y) {
        return (x - 72) % 6 >= 2 && (x - 72) % 6 <= 4 && (y - 100) % 9 >= 3 && (y - 100) % 9 <= 6 ? (0.32, 0.38, 0.48) : (0.84, 0.80, 0.70)
      }
      if left(x, y) { return x % 9 >= 3 && x % 9 <= 5 && y % 12 >= 4 && y % 12 <= 8 ? (0.22, 0.23, 0.26) : (0.78, 0.77, 0.74) }
      if right(x, y) { return x % 9 >= 3 && x % 9 <= 5 && y % 12 >= 4 && y % 12 <= 8 ? (0.20, 0.22, 0.25) : (0.62, 0.30, 0.22) }
      // the street, pale at the tower's foot, darker toward the frame's; the sky hazing toward the horizon
      if y >= 300 { let k = Float(y - 300) / 60; return (0.72 - 0.32 * k, 0.70 - 0.30 * k, 0.66 - 0.24 * k) }
      let k = Float(y) / 300
      return (0.15 + 0.57 * k * k, 0.45 + 0.27 * k * k, 0.95 - 0.27 * k * k)
    }
    return (p, tower, bay, { left($0, $1) || right($0, $1) })
  }

  @Test func aScribbleDownATowersBayKeepsTheWholeTowerWhereTheCutOutDoesntSeeIt() throws {
    let (p, tower, bay, buildings) = towerWithABay()
    // down the bay's middle, the brush about as wide as the bay, from a third of the way down to the tower's foot
    let stroke = EditDocument.Stroke(t: 0, size: 0.1, points: [[0.5, 125.0 / 360], [0.5, 190.0 / 360], [0.5, 255.0 / 360]])
    // Apple's cut-out sees the two side buildings and not the tower, and where it can't run
    var sides = [UInt8](repeating: 0, count: p.w * p.h)
    for y in 0..<p.h { for x in 0..<p.w where buildings(x, y) { sides[y * p.w + x] = 255 } }
    for subjects in [[sides], nil] as [[[UInt8]]?] {
      let fill = try #require(QuickBrush.snap(stroke, picture: p, cut: nil, subjects: subjects), "stayed as painted")
      let s = score(fill, w: p.w, h: p.h, tower)
      // (without this, the fill stalled at a part of the bay: under a third of the tower)
      #expect(s.got > 0.85, "the tower, not just its bay (subjects \(subjects != nil)): \(s)")
      #expect(s.extra < 0.06, "not the sky, the street or the buildings beside it (subjects \(subjects != nil)): \(s)")
      #expect(score(fill, w: p.w, h: p.h, bay).got > 0.95, "its bay")
      #expect(score(fill, w: p.w, h: p.h) { x, y in tower(x, y) && !bay(x, y) && y >= 100 && y < 250 }.got > 0.95, "its wings, all along the scribble and above it")
      let top = score(fill, w: p.w, h: p.h) { x, y in bay(x, y) && y < 100 }
      #expect(top.got > 0.85, "the bay's top, above the wings (its shadowed grooves against the sky, a pixel wide, may stay out): \(top)")
      #expect(score(fill, w: p.w, h: p.h, buildings).got < 0.01, "none of the side buildings")
    }
  }

  @Test func theCutGoesThroughTheWeakestLinks() {
    // a row of five pixels: the first held to the thing, the last to the rest, the links between them strong but for
    // the one between the third and the fourth
    var g = QuickBrush.Cut(nodes: 5)
    g.terminal(0, source: 1000, sink: 0)
    g.terminal(4, source: 0, sink: 1000)
    for (a, c) in [(0, 50), (1, 50), (2, 3), (3, 50)] as [(Int, Int32)] { g.link(a, a + 1, c) }
    #expect(g.sourceSide() == [true, true, true, false, false])
    // a pixel that would rather be the rest, held on only weakly: it goes
    var h = QuickBrush.Cut(nodes: 2)
    h.terminal(0, source: 1000, sink: 0)
    h.terminal(1, source: 10, sink: 40)
    h.link(0, 1, 20)
    #expect(h.sourceSide() == [true, false])
  }

  /// The minimum cut against every way of splitting small graphs (random links, held each way or not), in its cost.
  @Test func theCutIsTheLeastCostSplitOfSmallGraphs() {
    var rng: UInt64 = 21
    func next(_ n: Int) -> Int { rng = rng &* 6364136223846793005 &+ 1442695040888963407; return Int(rng >> 33) % n }
    for _ in 0..<200 {
      let k = 2 + next(7)
      var g = QuickBrush.Cut(nodes: k)
      var src = [Int](repeating: 0, count: k), snk = src
      var links: [(Int, Int, Int)] = []
      for i in 0..<k {
        src[i] = next(3) == 0 ? 0 : next(60); snk[i] = next(3) == 0 ? 0 : next(60)
        g.terminal(i, source: Int32(src[i]), sink: Int32(snk[i]))
      }
      for i in 0..<k { for j in (i + 1)..<k where next(2) == 0 { let c = 1 + next(40); links.append((i, j, c)); g.link(i, j, Int32(c)) } }
      func cost(_ side: [Bool]) -> Int {
        var c = 0
        for i in 0..<k { c += side[i] ? snk[i] : src[i] }
        for (i, j, w) in links where side[i] != side[j] { c += w }
        return c
      }
      let least = (0..<(1 << k)).map { m in cost((0..<k).map { m >> $0 & 1 == 1 }) }.min()!
      #expect(cost(g.sourceSide()) == least)
    }
  }

  /// The cut from colour straight on frames of odd sizes and one small enough to be cut whole: a blue disc on orange.
  @Test func theThingFromItsColoursOnOddAndSmallFrames() throws {
    for (w, h) in [(101, 75), (48, 40)] {
      let cx = Double(w) * 0.5, cy = Double(h) * 0.5, r = Double(min(w, h)) * 0.3
      let disc = { (x: Int, y: Int) in hypot(Double(x) + 0.5 - cx, Double(y) + 0.5 - cy) <= r }
      let p = picture(w, h) { disc($0, $1) ? self.blue : self.orange }
      let seeds = (Int(cx) - 2...Int(cx) + 2).map { Int(cy) * w + $0 }
      let on = try #require(QuickBrush.segment(from: seeds, picture: p, open: { _ in true }, least: 10), "\(w) × \(h)")
      var got = 0, inside = 0, extra = 0
      for y in 0..<h { for x in 0..<w { if disc(x, y) { inside += 1; if on[y * w + x] { got += 1 } } else if on[y * w + x] { extra += 1 } } }
      #expect(Double(got) > 0.9 * Double(inside) && Double(extra) < 0.05 * Double(inside), "\(w) × \(h): \(got) of \(inside), \(extra) outside")
    }
  }

  @Test func aScribbleMostlyOffTheThingsTheCutOutSeesIsFilledFromThePictureAsBefore() throws {
    let (p, bottle, hand) = bottleInHand()
    let subjects = subjects(p, bottle, hand)
    // down the floor left of the bottle, above the hand: not the bottle
    let floor = EditDocument.Stroke(t: 0, size: 0.06, points: [[30.0 / 240, 60.0 / 400], [40.0 / 240, 230.0 / 400]])
    #expect(QuickBrush.snap(floor, picture: p, cut: nil, subjects: subjects) == QuickBrush.snap(floor, picture: p, cut: nil), "as without the cut-out")
    // Quick erase on the kept bottle takes away what the picture says, not the whole thing the cut-out sees
    var cut = [UInt8](repeating: 0, count: p.w * p.h)
    for y in 0..<p.h { for x in 0..<p.w where bottle(x, y) || hand(x, y) { cut[y * p.w + x] = 255 } }
    let label = EditDocument.Stroke(t: 0, erase: true, size: 0.05, points: [[124.0 / 240, 240.0 / 400], [136.0 / 240, 250.0 / 400]])
    let erased = try #require(QuickBrush.snap(label, picture: p, cut: cut, subjects: subjects))
    #expect(score(erased, w: p.w, h: p.h, hand).got < 0.05, "the label, not the hand")
    let e = score(erased, w: p.w, h: p.h) { x, y in y >= 200 && y < 290 && abs(x - 130) <= 36 }
    #expect(e.got > 0.9 && e.extra < 0.1, "the label: \(e)")
  }

  @Test func aFillOverMostOfWhatItCanWorkOnOrOverATextureStaysAsPainted() {
    // one even colour everywhere: the fill would take the whole frame
    let even = picture(160, 120) { _, _ in (0.5, 0.5, 0.5) }
    #expect(QuickBrush.snap(EditDocument.Stroke(t: 0, size: 0.05, points: [[0.5, 0.5]]), picture: even, cut: nil) == nil)
    // Quick brush on the even background the cut-out took away (a disc kept): it would bring all of it back
    let disc = { (x: Int, y: Int) in hypot(Double(x) - 80, Double(y) - 60) <= 30 }
    let kept = picture(160, 120) { disc($0, $1) ? self.blue : self.orange }
    var cut = [UInt8](repeating: 0, count: 160 * 120)
    for y in 0..<120 { for x in 0..<160 where disc(x, y) { cut[y * 160 + x] = 255 } }
    #expect(QuickBrush.snap(EditDocument.Stroke(t: 0, size: 0.1, points: [[0.1, 0.2], [0.2, 0.2]]), picture: kept, cut: cut) == nil)
    // a thing much smaller than the brush (a 20 px square under a 48 px brush): less than half what Brush would cover
    let dot = picture(160, 120) { x, y in abs(x - 80) < 10 && abs(y - 60) < 10 ? self.blue : self.orange }
    #expect(QuickBrush.snap(EditDocument.Stroke(t: 0, size: 0.3, points: [[0.5, 0.5]]), picture: dot, cut: nil) == nil)
    // the same square under a brush about its size snaps to it
    #expect(QuickBrush.snap(EditDocument.Stroke(t: 0, size: 0.1, points: [[0.5, 0.5]]), picture: dot, cut: nil) != nil)
    // a scribble only over what Quick erase can't take (nothing's kept there)
    let p = picture(100, 100) { _, _ in self.blue }
    #expect(QuickBrush.snap(EditDocument.Stroke(t: 0, erase: true, size: 0.05, points: [[0.5, 0.5]]), picture: p, cut: [UInt8](repeating: 0, count: 10000)) == nil)
  }

  @Test func theOutlineFilledEvenOddGivesThePixelsBackHolesIncluded() {
    let w = 90, h = 70
    // a ring (with its hole) and a separate blob, and two squares touching only at a corner
    let on: (Int, Int) -> Bool = { x, y in
      let r = hypot(Double(x) - 30, Double(y) - 30)
      return (r <= 22 && r >= 9) || (x >= 60 && x < 80 && y >= 10 && y < 25) || (x >= 60 && x < 70 && y >= 40 && y < 50) || (x >= 70 && x < 80 && y >= 50 && y < 60)
    }
    var px = [Bool](repeating: false, count: w * h)
    for y in 0..<h { for x in 0..<w { px[y * w + x] = on(x, y) } }
    let loops = QuickBrush.outline(px, w: w, h: h)
    #expect(loops.count == 5, "the ring's outside and hole, the blob, the two squares: \(loops.count)")
    let fill = loops.map { $0.map { [Double($0.x) / Double(w), Double($0.y) / Double(h)] } }
    let s = score(fill, w: w, h: h, on)
    #expect(s.got > 0.99 && s.extra < 0.01, "\(s)")
    // and straightened, a few corners each, still the same pixels near enough
    let simple = loops.map { QuickBrush.simplify($0, epsilon: 0.8) }
    let before = loops.reduce(0) { $0 + $1.count }, after = simple.reduce(0) { $0 + $1.count }
    #expect(after < before / 2)
    let s2 = score(simple.map { $0.map { [Double($0.x) / Double(w), Double($0.y) / Double(h)] } }, w: w, h: h, on)
    #expect(s2.got > 0.95 && s2.extra < 0.05, "\(s2)")
  }

  @Test func aSnappedStrokeKeepsAndErasesItsFillAndIsSavedWithIt() throws {
    let frame = CGRect(x: 0, y: 0, width: 200, height: 100)
    let black = CIImage(color: .black).cropped(to: frame), white = CIImage(color: .white).cropped(to: frame)
    // a square from x 0.6 to 0.9, y 0.2 to 0.8
    let square: [[[Double]]] = [[[0.6, 0.2], [0.9, 0.2], [0.9, 0.8], [0.6, 0.8]]]
    let keep = EditDocument.Stroke(id: "q", t: 0, size: 0.02, points: [[0.75, 0.5]], fill: square)
    let kept = Cutout.brushed(black, strokes: [keep], at: 0) { _ in nil }
    #expect(grey(kept, 0.65, 0.25) > 230, "the fill, not just the scribble's dot")
    #expect(grey(kept, 0.5, 0.5) < 20 && grey(kept, 0.95, 0.5) < 20, "and no further")
    let erase = EditDocument.Stroke(id: "qe", t: 0, erase: true, size: 0.02, points: [[0.75, 0.5]], fill: square)
    let erased = Cutout.brushed(white, strokes: [erase], at: 0) { _ in nil }
    #expect(grey(erased, 0.65, 0.25) < 20 && grey(erased, 0.5, 0.5) > 230)
    // saved and read back with it; a plain stroke saves no fill
    let data = try JSONEncoder().encode([keep, EditDocument.Stroke(id: "b", t: 0, size: 0.1, points: [[0.5, 0.5]])])
    #expect(!String(decoding: data, as: UTF8.self).contains("\"fill\":null"))
    let back = try JSONDecoder().decode([EditDocument.Stroke].self, from: data)
    #expect(back[0] == keep && back[1].fill == nil)
  }

  @Test func aPhotoReadsAsAPictureRowsTopFirst() throws {
    // 100 × 50: the top half white, the bottom black
    let ctx = try #require(CGContext(data: nil, width: 100, height: 50, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    ctx.setFillColor(gray: 0, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 50))
    ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: 0, y: 25, width: 100, height: 25))   // (Core Graphics counts up)
    let img = try #require(ctx.makeImage())
    let p = try #require(QuickBrush.picture(img))
    #expect(p.w == 100 && p.h == 50)
    #expect(p.rgb[(5 * 100 + 50) * 3] > 0.9 && p.rgb[(45 * 100 + 50) * 3] < 0.1)
    // a cut-out mask the same way up: the top half kept
    let mask = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 50, width: 200, height: 50)).composited(over: CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 200, height: 100)))
    let cut = QuickBrush.cut(mask, w: 100, h: 50)
    #expect(cut[5 * 100 + 50] > 200 && cut[45 * 100 + 50] < 50)
  }

  private func grey(_ img: CIImage, _ x: Double, _ y: Double) -> UInt8 {
    var v = [UInt8](repeating: 0, count: 4)
    let e = img.extent
    PictureColor.context.render(img, toBitmap: &v, rowBytes: 4,
      bounds: CGRect(x: e.minX + e.width * x, y: e.minY + e.height * (1 - y), width: 1, height: 1), format: .RGBA8, colorSpace: nil)
    return v[0]
  }
}
