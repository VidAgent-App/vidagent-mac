import Testing
import Foundation
@testable import VideoAgentCore

/// Speed › Curve › Custom: points dragged by hand (and a preset's points edited the same way). Hand-made point sets
/// time exactly; moving, adding and deleting points keep the curve valid; it saves and reopens as it was; a split or a
/// trim leaves every remaining frame where it was; the shortest length holds through the curve; and whichever of
/// Normal's speed, a preset, Custom or a velocity effect was picked last is the one the clip has.
@Suite struct CustomCurveTests {
  /// Hand-made point sets: name and points.
  static let sets: [(String, [[Double]])] = [
    ("flat", SpeedCurve.customStart),
    ("one steep ramp", [[0, 1], [0.5, 1], [0.52, 10], [1, 10]]),
    ("slowest all along", [[0, 0.1], [1, 0.1]]),
    ("fastest all along", [[0, 10], [1, 10]]),
    ("the extremes either side of 1x", [[0, 0.1], [0.25, 10], [0.5, 0.1], [0.75, 10], [1, 0.1]]),
    ("points very close together", [[0, 1], [0.5, 0.2], [0.51, 8], [0.52, 0.3], [1, 1]]),
    ("the fewest", [[0, 2], [1, 0.5]]),
    ("the most", (0..<SpeedCurve.mostPoints).map { [Double($0) / Double(SpeedCurve.mostPoints - 1), $0 % 2 == 0 ? 0.3 : 6] }),
  ]

  /// ∫ ds / v over the footage, summed finely.
  static func integral(_ c: SpeedCurve, span: Double) -> Double {
    let n = 400_000
    var sum = 0.0
    for i in 0..<n { let s = (Double(i) + 0.5) / Double(n) * span; sum += span / Double(n) / c.speed(atSource: s, span: span) }
    return sum
  }

  @Test(arguments: sets.indices)
  func aHandMadeCurveTimesExactly(set: Int) {
    let (name, points) = Self.sets[set], c = SpeedCurve(kind: SpeedCurve.custom, points: points), span = 4.0
    let length = c.length(span: span), sum = Self.integral(c, span: span)
    #expect(abs(length - sum) < 1e-4 * max(1, sum), "\(name): \(length) vs \(sum)")
    for s in stride(from: 0.0, through: span, by: 0.013) {
      #expect(abs(c.source(at: c.timeline(of: s, span: span), span: span) - s) < 1e-8, "\(name) at footage \(s)")
    }
    let map = c.mapper(span: span)
    for t in stride(from: 0.0, through: length, by: length / 300) { #expect(abs(map(t).s - c.source(at: t, span: span)) < 1e-8, "\(name) at \(t)") }
    if name == "flat" { #expect(abs(length - span) < 1e-12) }
    if name == "slowest all along" { #expect(abs(length - span * 10) < 1e-9) }
    if name == "fastest all along" { #expect(abs(length - span / 10) < 1e-9) }
    // a piece with it: its length, and the renderer reads the same from the saved edit
    var cut = TimelineCut(edit: ["pieces": [["clip": "a", "in": 1.0, "out": 1 + span]]], sourceLength: ["a": 20])
    let r1 = cut.setCurve(0, curve: c)
    #expect(r1)
    #expect(abs(cut.pieces[0].length - length) < 1e-12)
    let out = cut.apply(to: ["pieces": [["clip": "a", "in": 1.0, "out": 1 + span]]])
    let doc = try! JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: out))
    #expect(abs(doc.pieces[0].length - length) < 1e-9, "\(name): the renderer reads \(doc.pieces[0].length) s")
  }

  @Test func customStartsFlatWithFivePoints() throws {
    let c = try #require(SpeedCurve.preset(SpeedCurve.custom))
    #expect(c.points == [[0, 1], [0.25, 1], [0.5, 1], [0.75, 1], [1, 1]] && c.isCustom)
    #expect(SpeedCurve.title(SpeedCurve.custom) == "Custom" && SpeedCurve.title(nil) == "Custom" && SpeedCurve.title("hero") == "Hero")
    var cut = TimelineCut(edit: ["pieces": [["clip": "a", "in": 0.0, "out": 9.5]]])
    cut.setCurve(0, SpeedCurve.custom)
    #expect(cut.pieces[0].length == 9.5 && cut.pieces[0].curve?.kind == SpeedCurve.custom)
  }

  /// The graph's scale: 0.1x at the bottom, 1x in the middle, 10x at the top, each half even in speed.
  @Test func theGraphsScale() {
    #expect(SpeedCurve.height(1) == 0 && SpeedCurve.height(10) == 1 && SpeedCurve.height(0.1) == -1)
    #expect(abs(SpeedCurve.height(5.5) - 0.5) < 1e-12 && abs(SpeedCurve.height(0.55) + 0.5) < 1e-12)
    #expect(SpeedCurve.height(40) == 1 && SpeedCurve.height(0.01) == -1)
    for h in stride(from: -1.0, through: 1, by: 0.05) { #expect(abs(SpeedCurve.height(SpeedCurve.speed(atHeight: h)) - h) < 1e-12) }
  }

  /// Every curve an edit leaves: from 0 to 1 in order, at least `closest` apart, speeds within 0.1x–10x.
  static func valid(_ c: SpeedCurve) -> Bool {
    let p = c.points
    guard p.count >= 2, p.count <= SpeedCurve.mostPoints, p.first?[0] == 0, p.last?[0] == 1 else { return false }
    for (u, v) in zip(p, p.dropFirst()) where v[0] - u[0] < SpeedCurve.closest - 1e-9 { return false }
    return p.allSatisfy { EditDocument.Piece.speeds.contains($0[1]) && $0.count == 2 }
  }

  @Test func movingAPointStaysInsideItsLimits() throws {
    let c = try #require(SpeedCurve.preset(SpeedCurve.custom))
    // up and down: the speed in tenths, within 0.1x–10x
    #expect(c.moving(2, to: 0.5, speed: 0.73).points[2] == [0.5, 0.7])
    #expect(c.moving(2, to: 0.5, speed: 55).points[2] == [0.5, 10])
    #expect(c.moving(2, to: 0.5, speed: 0.001).points[2] == [0.5, 0.1])
    // sideways: between its neighbours, never past them; the ends stay at 0 and 1
    #expect(c.moving(2, to: 0.9, speed: 1).points[2][0] == 0.74)
    #expect(c.moving(2, to: -3, speed: 1).points[2][0] == 0.26)
    #expect(c.moving(0, to: 0.4, speed: 3).points[0] == [0, 3])
    #expect(c.moving(4, to: 0.2, speed: 0.4).points[4] == [1, 0.4])
    #expect(c.moving(9, to: 0.2, speed: 0.4) == c)
    for x in stride(from: -0.5, through: 1.5, by: 0.1) { for j in 0..<5 { #expect(Self.valid(c.moving(j, to: x, speed: x * 12))) } }
    let hero = try #require(SpeedCurve.preset("hero"))
    #expect(hero.moving(3, to: 0.5, speed: 2).kind == "hero")
  }

  @Test func addingAndDeletingPointsKeepTheCurveValid() throws {
    var c = try #require(SpeedCurve.preset(SpeedCurve.custom)).moving(2, to: 0.5, speed: 4)
    let span = 6.0, length = c.length(span: span)
    // A point added lands on the line as it was drawn there, and the clip's length moves only a little
    let added = try #require(c.adding(at: 0.4))
    #expect(added.points.count == 6 && added.points[2][0] == 0.4 && abs(added.points[2][1] - SpeedCurve.handSpeed(SpeedCurve.speed(atHeight: c.drawnHeight(at: 0.4)))) < 1e-9)
    #expect(abs(SpeedCurve.height(added.points[2][1]) - c.drawnHeight(at: 0.4)) < 0.02, "on the line as it was drawn")
    #expect(abs(added.length(span: span) - length) / length < 0.1, "\(length) → \(added.length(span: span))")
    #expect(Self.valid(added))
    // not on top of another, nor at the ends
    #expect(c.adding(at: 0.505) == nil && c.adding(at: 0) == nil && c.adding(at: 1) == nil && c.adding(at: 0.996) == nil)
    // up to the most points, then no more
    for x in stride(from: 0.01, to: 1, by: 0.023) { if let more = c.adding(at: x) { c = more } }
    #expect(c.adding(at: 0.333) == nil)
    #expect(c.points.count == SpeedCurve.mostPoints && Self.valid(c))
    // the ends can't be deleted; down to them and no further
    #expect(c.removing(0) == nil && c.removing(c.points.count - 1) == nil)
    while let fewer = c.removing(1) { c = fewer; #expect(Self.valid(c)) }
    #expect(c.points.count == 2 && c.points[0][0] == 0 && c.points[1][0] == 1)
    // the point the playhead is on
    let start = try #require(SpeedCurve.preset(SpeedCurve.custom))
    #expect(start.point(near: 0.26, within: 0.02) == 1 && start.point(near: 0.37, within: 0.02) == nil && start.point(near: 0.99, within: 0.02) == 4)
  }

  /// A custom curve saved and opened again: the same points, the same length; `speed` holds its average.
  @Test func aCustomCurveSavesAndReopens() throws {
    let edit: [String: Any] = ["pieces": [["clip": "a", "in": 2.0, "out": 8.0], ["clip": "b", "in": 0.0, "out": 3.0]]]
    var cut = TimelineCut(edit: edit, sourceLength: ["a": 20, "b": 3])
    let c = SpeedCurve(kind: SpeedCurve.custom, points: [[0, 1], [0.3, 0.2], [0.31, 9.4], [0.8, 0.6], [1, 1]])
    let r2 = cut.setCurve(0, curve: c)
    #expect(r2)
    let out = cut.apply(to: edit)
    let saved = (out["pieces"] as! [[String: Any]])[0]
    #expect(abs((saved["speed"] as? Double ?? 0) - 6 / cut.pieces[0].length) < 1e-9)
    let back = TimelineCut(edit: out, sourceLength: ["a": 20, "b": 3])
    #expect(back.pieces[0].curve == c)
    #expect(abs(back.pieces[0].length - cut.pieces[0].length) < 1e-12 && back.starts == cut.starts)
    // and again (the average doesn't creep in)
    let twice = TimelineCut(edit: back.apply(to: edit), sourceLength: ["a": 20, "b": 3])
    #expect(twice.pieces[0] == back.pieces[0])
  }

  /// Each footage moment's time after the piece's first remaining frame, in `p` and `q`, on the footage both show.
  static func sameTiming(_ p: TimelineCut.Piece, _ q: TimelineCut.Piece, within: Double = 1e-6, over: ClosedRange<Double>? = nil) -> String? {
    let s0 = max(p.a, q.a, over?.lowerBound ?? -.infinity), s1 = min(p.b, q.b, over?.upperBound ?? .infinity)
    guard s1 > s0 + 1e-6 else { return nil }
    let p0 = p.offset(of: s0), q0 = q.offset(of: s0)
    for k in 0...80 {
      let s = s0 + (s1 - s0) * Double(k) / 80
      let a = p.offset(of: s) - p0, b = q.offset(of: s) - q0
      if abs(a - b) > within { return "footage \(s) at \(a) s, was \(b) s" }
    }
    return nil
  }

  /// A split, and a trim at either end in and back out: every frame left plays exactly when it did.
  @Test func splitAndTrimsLeaveEveryRemainingFrameAsItWas() throws {
    let edit: [String: Any] = ["pieces": [["clip": "a", "in": 2.0, "out": 8.0]]]
    let c = SpeedCurve(kind: SpeedCurve.custom, points: [[0, 1], [0.2, 0.3], [0.45, 7], [0.46, 0.4], [0.8, 3], [1, 1]])
    var cut = TimelineCut(edit: edit, sourceLength: ["a": 20])
    let r3 = cut.setCurve(0, curve: c)
    #expect(r3)
    let whole = cut.pieces[0]
    // split: the halves play as the whole did
    var split = cut
    let r4 = split.split(at: whole.length * 0.37)
    #expect(r4)
    #expect(abs(split.pieces[0].length + split.pieces[1].length - whole.length) < 0.002)
    #expect(Self.sameTiming(split.pieces[0], whole) == nil && Self.sameTiming(split.pieces[1], whole) == nil)
    // trims inwards at either end
    for (leading, to) in [(true, 3.1), (true, 5.9), (false, 7.3), (false, 4.4)] {
      var t = cut
      if leading { t.trimStart(0, to: to) } else { t.trimEnd(0, to: to) }
      #expect(Self.sameTiming(t.pieces[0], whole) == nil, "\(leading ? "left" : "right") edge to \(to)")
      #expect(abs(t.pieces[0].length - (whole.offset(of: t.pieces[0].b) - whole.offset(of: t.pieces[0].a))) < 1e-6)
      #expect(t.pieces[0].curve?.kind == SpeedCurve.custom)
    }
    // trims outwards: the frames it had keep their timing; the footage brought back plays at the speed at that end
    var out = cut
    out.trimStart(0, to: 1); out.trimEnd(0, to: 9)
    let o = out.pieces[0]
    #expect(o.a == 1 && o.b == 9 && Self.sameTiming(o, whole) == nil)
    #expect(abs(o.length - (whole.length + 1 / 1 + 1 / 1)) < 1e-6)
    // in, then out again: every frame that stayed throughout as it was (what was cut off and brought back plays at the
    // speed at that end: what's beyond a clip's ends isn't kept)
    var both = cut
    both.trimStart(0, to: 4); both.trimStart(0, to: 3); both.trimEnd(0, to: 6); both.trimEnd(0, to: 7.5)
    #expect(Self.sameTiming(both.pieces[0], whole, over: 4...6) == nil)
    let edge = whole.speed(atSource: 4)
    #expect(abs((both.pieces[0].offset(of: 4) - both.pieces[0].offset(of: 3)) - 1 / edge) < 1e-6)
    // a preset's clip is cut the same way: one rule for every curve
    var hero = TimelineCut(edit: edit, sourceLength: ["a": 20])
    hero.setCurve(0, "hero")
    let h = hero.pieces[0]
    hero.trimStart(0, to: 3.3); hero.trimEnd(0, to: 6.1)
    #expect(Self.sameTiming(hero.pieces[0], h) == nil && hero.pieces[0].curve?.kind == "hero")
  }

  /// Dragging an edge: where the drag's mapping puts it is where the trim leaves it (the edge stays under the finger),
  /// through the curve, not its average speed; and the shortest length is worked out through the curve too.
  @Test func anEdgeFollowsTheFingerThroughTheCurve() {
    let edit: [String: Any] = ["pieces": [["clip": "a", "in": 2.0, "out": 8.0]]]
    var cut = TimelineCut(edit: edit, sourceLength: ["a": 20])
    // fast at the start, slow at the end: an average speed would put the edge far from the finger
    cut.setCurve(0, curve: SpeedCurve(kind: SpeedCurve.custom, points: [[0, 10], [0.5, 10], [0.6, 0.1], [1, 0.1]]))
    let p = cut.pieces[0]
    for moved in [-0.15, -0.2, 0.05, 0.25, 0.3, 1, 5, p.length - 0.2] {
      // (within the footage's millisecond rounding, which is 10 ms of timeline where it plays at 0.1x)
      var l = cut
      let la = p.footage(atTimeline: moved)
      l.trimStart(0, to: la)
      #expect(abs((p.length - l.pieces[0].length) - moved) < 0.0006 / min(1, p.speed(atSource: la)) + 1e-6, "left edge by \(moved): \(p.length - l.pieces[0].length)")
      var r = cut
      let rb = p.footage(atTimeline: p.length - moved)
      r.trimEnd(0, to: rb)
      #expect(abs((p.length - r.pieces[0].length) - moved) < 0.0006 / min(1, p.speed(atSource: rb)) + 1e-6, "right edge by \(moved): \(p.length - r.pieces[0].length)")
      // and where it landed is where the mapping says
      #expect(abs((p.length - l.pieces[0].length) - p.timeline(toFootage: l.pieces[0].a)) < 1e-6)
      #expect(abs((p.length - r.pieces[0].length) - (p.length - p.timeline(toFootage: r.pieces[0].b))) < 1e-6)
    }
    for t in stride(from: -2.0, through: p.length + 2, by: 0.11) { #expect(abs(p.timeline(toFootage: p.footage(atTimeline: t)) - t) < 1e-9) }
    // dragged in as far as it goes, from either end: the shortest length, through the curve
    var l = cut; l.trimStart(0, to: 7.999)
    var r = cut; r.trimEnd(0, to: 2.001)
    #expect(l.pieces[0].length >= TimelineCut.shortest - 1e-9 && l.pieces[0].length < TimelineCut.shortest + 0.011, "\(l.pieces[0].length)")
    #expect(r.pieces[0].length >= TimelineCut.shortest - 1e-9 && r.pieces[0].length < TimelineCut.shortest + 0.002, "\(r.pieces[0].length)")
  }

  /// A curve that would leave the clip shorter than the shortest length isn't taken.
  @Test func theShortestLengthHoldsThroughTheCurve() {
    var cut = TimelineCut(edit: ["pieces": [["clip": "a", "in": 0.0, "out": 0.5], ["clip": "b", "in": 0.0, "out": 2.0]]])
    let fast = SpeedCurve(kind: SpeedCurve.custom, points: [[0, 10], [1, 10]])
    let r5 = cut.setCurve(0, curve: fast)
    #expect(!r5 && cut.pieces[0].curve == nil && cut.pieces[0].length == 0.5)
    let ok = SpeedCurve(kind: SpeedCurve.custom, points: [[0, 1], [1, 4]])
    let r6 = cut.setCurve(0, curve: ok)
    #expect(r6 && cut.pieces[0].length >= TimelineCut.shortest)
    let r7 = cut.setCurve(0, curve: SpeedCurve(kind: SpeedCurve.custom, points: []))
    #expect(!r7)
  }

  /// One rule for which wins: whichever was picked last. Custom replaces a velocity effect (and its beats); a velocity
  /// effect, a preset, Normal's speed or None replaces Custom; nothing is left behind.
  @Test func whicheverWasPickedLastWins() {
    let custom = SpeedCurve(kind: SpeedCurve.custom, points: [[0, 1], [0.5, 3], [1, 1]])
    var cut = TimelineCut(edit: ["pieces": [["clip": "a", "in": 0.0, "out": 4.0]]], sourceLength: ["a": 10])
    cut.setVelocity(0, VelocityEffect(kind: "flash", beats: [0.2, 0.6]))
    #expect(cut.pieces[0].velocity != nil)
    let r8 = cut.setCurve(0, curve: custom)
    #expect(r8)
    #expect(cut.pieces[0].velocity == nil && cut.pieces[0].curve == custom && cut.pieces[0].speed == 1)
    cut.setVelocity(0, VelocityEffect(kind: "flash", beats: [0.2, 0.6]))
    #expect(cut.pieces[0].curve?.kind == "velocity")
    cut.setCurve(0, curve: custom)
    cut.setCurve(0, "bullet")
    #expect(cut.pieces[0].curve == SpeedCurve.preset("bullet"))
    cut.setCurve(0, curve: custom)
    cut.setSpeed(0, 2)
    #expect(cut.pieces[0].curve == nil && cut.pieces[0].velocity == nil && cut.pieces[0].length == 2)
    cut.setCurve(0, curve: custom)
    cut.setCurve(0, nil)
    #expect(cut.pieces[0].curve == nil && cut.pieces[0].speed == 1 && cut.pieces[0].length == 4)
    // saved with a velocity effect then Custom: no beats left in the saved edit
    cut.setVelocity(0, VelocityEffect(kind: "flash", beats: [0.2, 0.6]))
    cut.setCurve(0, curve: custom)
    let saved = (cut.apply(to: ["pieces": [["clip": "a", "in": 0.0, "out": 4.0]]])["pieces"] as! [[String: Any]])[0]
    #expect(saved["velocity"] == nil && (saved["curve"] as? [String: Any])?["kind"] as? String == SpeedCurve.custom)
  }

  /// Duplicate and Replace carry the curve; the duplicate plays as the original.
  @Test func duplicateAndReplaceCarryIt() {
    let custom = SpeedCurve(kind: SpeedCurve.custom, points: [[0, 0.5], [0.4, 6], [1, 1]])
    var cut = TimelineCut(edit: ["pieces": [["clip": "a", "in": 1.0, "out": 4.0]]], sourceLength: ["a": 10, "b": 10])
    cut.setCurve(0, curve: custom)
    let length = cut.pieces[0].length
    let r9 = cut.duplicate(0)
    #expect(r9)
    #expect(cut.pieces.count == 2 && cut.pieces[1].curve == custom && abs(cut.pieces[1].length - length) < 1e-12)
    let r10 = cut.replace(1, with: "b", from: 2, photo: false, sourceLength: 10)
    #expect(r10)
    #expect(cut.pieces[1].clip == "b" && cut.pieces[1].curve == custom && abs(cut.pieces[1].length - length) < 1e-9)
    // moved: it goes with its clip
    let r11 = cut.move(1, to: 0)
    #expect(r11)
    #expect(cut.pieces[0].clip == "b" && cut.pieces[0].curve == custom)
  }

  /// The saved renders' cache: two custom curves that show different footage at a frame give that frame different keys.
  @Test func theChunkKeysFollowTheCurve() throws {
    func doc(_ points: [[Double]]) throws -> EditDocument {
      try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: [
        "format": ["width": 180, "height": 320, "fps": 30],
        "pieces": [["clip": "c", "in": 0.0, "out": 3.0, "curve": ["kind": "custom", "points": points]]]] as [String: Any]))
    }
    let a = try doc([[0, 1], [0.5, 1], [1, 1]]), b = try doc([[0, 1], [0.5, 2], [1, 1]])
    let url = URL(fileURLWithPath: "/nonexistent/c.mov")
    let ra = Renderer(a, media: ["c": url]), rb = Renderer(b, media: ["c": url])
    var differ = 0
    for f in 0..<Int(min(a.duration, b.duration) * 30) {
      let t = Double(f) / 30
      let sa = a.pieces[0].source(at: t), sb = b.pieces[0].source(at: t)
      let ka = ChunkedRender.descriptor(a, renderer: ra, frame: f, graphicsKey: ""), kb = ChunkedRender.descriptor(b, renderer: rb, frame: f, graphicsKey: "")
      if abs(sa - sb) * 30 >= 1 { #expect(ka != kb, "frame \(f): footage \(sa) vs \(sb) but the same key"); differ += 1 }
    }
    #expect(differ > 20)
  }
  /// The sound along a custom curve at the extremes (0.1x and 10x, a steep jump between): as long as the clip, either
  /// way of Change audio pitch, with a click at a known footage moment heard where the curve puts it.
  @Test(arguments: [false, true])
  func theSoundFollowsACustomCurveAtTheExtremes(changePitch: Bool) throws {
    let c = SpeedCurve(kind: SpeedCurve.custom, points: [[0, 0.1], [0.3, 10], [0.31, 0.1], [0.6, 0.1], [1, 10]]), span = 2.0, sr = 48_000.0
    var clicks = [Float](repeating: 0, count: Int(span * sr))
    let at = [0.2, 0.9, 1.5]
    for s in at { for i in 0..<48 { clicks[Int(s * sr) + i] = 0.8 * Float(sin(Double(i) / 48 * .pi)) } }
    let out = try TimeStretch.warp(clicks, curve: c, span: span, sampleRate: sr, changePitch: changePitch)
    #expect(out.count == Int((c.length(span: span) * sr).rounded()))
    #expect(out.allSatisfy { $0.isFinite })
    for s in at {
      let want = c.timeline(of: s + 0.0005, span: span)
      let a = max(0, Int((want - 0.08) * sr)), b = min(out.count, Int((want + 0.08) * sr))
      let got = Double((a..<b).max { abs(out[$0]) < abs(out[$1]) }!) / sr
      // (slowed to 0.1x a click is stretched tenfold, and the pitch put back blurs its peak)
      #expect(abs(got - want) < (c.speed(atSource: s, span: span) < 1 ? 0.06 : 0.004), "click at footage \(s) s heard at \(got), want \(want)")
    }
  }
  /// A clip with a text, a sticker, a sound effect and a caption near its end: a speed control dragged
  /// out (much faster, so the clip is for a moment too short for them) and back must leave every one of them exactly as
  /// it was, because each update is worked out from the cut when the finger went down (TimelineCut.retiming), never from
  /// the update before.
  static let riders: [String: Any] = [
    "pieces": [["clip": "a", "in": 0.0, "out": 4.0]],
    "texts": [["lines": ["near the end"], "size": 60.0, "top": 400.0, "from": 3.2, "to": 3.9]],
    "overlays": [["image": "star.png", "x": 0.5, "y": 0.5, "size": 0.2, "from": 3.3, "to": 3.95]],
    "audio": ["tracks": [["clip": "sfx", "srcIn": 0.0, "from": 3.4, "to": 3.9]]],
  ]
  static let motion: [String: Any] = ["items": [["type": "caption", "id": "c", "start": 3.0, "duration": 0.9,
                                                 "fields": ["words": [["w": "the", "a": 3.0, "b": 3.4], ["w": "end", "a": 3.4, "b": 3.9]]]]]]

  /// What rides along: each text's, sticker's and sound's place and length, and the captions.
  static func ridersOf(_ cut: TimelineCut, opened: TimelineCut) -> String {
    let t = cut.texts.map { "text \($0.from)–\($0.to)" }, o = cut.overlays.map { "sticker \($0.from)–\($0.to)" }
    let a = cut.tracks.map { "sound \($0.from)–\($0.to)" }
    let c = (cut.captionMotion(motion, from: opened)?["items"] as? [[String: Any]])?.map { "caption \($0["start"] ?? "")+\($0["duration"] ?? "")" } ?? []
    return (t + o + a + c).joined(separator: ", ")
  }

  @Test func aDragOutAndBackLeavesWhatRidesAlongAsItWas() throws {
    let opened = TimelineCut(edit: Self.riders, sourceLength: ["a": 10])
    var start = opened
    let picked = start.setCurve(0, curve: SpeedCurve.preset(SpeedCurve.custom))
    #expect(picked)
    let before = Self.ridersOf(start, opened: opened)
    #expect(start.texts.count == 1 && start.overlays.count == 1 && start.tracks.count == 1, "\(before)")
    let fast = SpeedCurve(kind: SpeedCurve.custom, points: [[0, 1], [0.25, 1], [0.5, 10], [0.75, 1], [1, 1]])
    let fastest = SpeedCurve(kind: SpeedCurve.custom, points: [[0, 10], [1, 10]])
    // the naive way (each update from the last) loses them: what the fix is for
    var naive = start
    naive.setCurve(0, curve: fastest); naive.setCurve(0, curve: start.pieces[0].curve)
    #expect(Self.ridersOf(naive, opened: opened) != before, "the fixture should be one a naive drag damages")
    // Custom's point dragged up, further, and back: from the start each time
    for path in [[fast, fastest, fast, start.pieces[0].curve!], [fastest, start.pieces[0].curve!]] {
      var cut = start
      for c in path { cut = try #require(cut.retiming(0, from: start) { $0.setCurve(0, curve: c) }) }
      #expect(cut == start, "a drag out and back changed the cut: \(Self.ridersOf(cut, opened: opened)) vs \(before)")
    }
    // the Normal speed ruler out to 10x and back to 1x
    var ruler = start
    for v in [3.0, 10, 4, 1] { ruler = try #require(ruler.retiming(0, from: start) { $0.setSpeed(0, v); return true }) }
    var plain = start; plain.setSpeed(0, 1)
    #expect(Self.ridersOf(ruler, opened: opened) == Self.ridersOf(plain, opened: opened) && ruler == plain)
    // presets tapped one after another, then Custom again: only the last one counts
    var taps = start
    for k in ["bullet", "flashin", "hero", SpeedCurve.custom] { taps = try #require(taps.retiming(0, from: start) { $0.setCurve(0, k) }) }
    #expect(taps == start, "\(Self.ridersOf(taps, opened: opened))")
    // a point added, then dragged out and back: the add is its own step, the drag from there
    let added = try #require(start.pieces[0].curve!.adding(at: 0.6))
    var withAdd = try #require(start.retiming(0, from: start) { $0.setCurve(0, curve: added) })
    let afterAdd = withAdd
    for c in [added.moving(3, to: 0.6, speed: 10), added.moving(3, to: 0.62, speed: 9), added] {
      withAdd = try #require(withAdd.retiming(0, from: afterAdd) { $0.setCurve(0, curve: c) })
    }
    #expect(withAdd == afterAdd)
    // sideways and back
    var side = start
    for x in [0.3, 0.7, 0.5] { side = try #require(side.retiming(0, from: start) { $0.setCurve(0, curve: fast.moving(2, to: x, speed: 10)) }) }
    side = try #require(side.retiming(0, from: start) { $0.setCurve(0, curve: start.pieces[0].curve) })
    #expect(side == start)
    // Change audio pitch set during the panel is kept by a later change worked out from the panel's start
    var pitched = start; pitched.setChangePitch(0, true)
    let next = try #require(pitched.retiming(0, from: start) { $0.setCurve(0, "bullet") })
    #expect(next.pieces[0].changePitch && next.pieces[0].curve?.kind == "bullet")
    // a refused change: nil, nothing taken
    let refused = start.retiming(0, from: start) { $0.setCurve(0, curve: SpeedCurve(points: [])) }
    #expect(refused == nil)
    // a trim on a curved clip works from the cut before the drag too (the editor's trim: trimBase), out and back
    var trimmed = start
    let p = start.pieces[0]
    for d in [1.5, 3.7, 0.0] { trimmed = start; trimmed.trimEnd(0, to: p.footage(atTimeline: p.length - d)) }
    #expect(trimmed == start)
  }
}
