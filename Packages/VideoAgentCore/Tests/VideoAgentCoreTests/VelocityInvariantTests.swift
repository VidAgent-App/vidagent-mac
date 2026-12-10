// What every edit of a velocity clip must keep, tried on many clips and many sequences of edits (seeded, so the same
// every run). For each piece with a velocity effect, after every step:
//   (a) its length is the time its curve takes to play its footage, and never under TimelineCut.shortest;
//   (b) nothing that stands in for the curve disagrees with it: its `speed` is 1, and the saved edit, read back by the
//       timeline editor and by the renderer, gives the same lengths and starts;
//   (c) with no two beats around its footage (no curve) it plays at 1x: its length is its footage;
//   (d) split, then the right half deleted and the left one trimmed back out, gives the piece it was;
//   (e) every step that isn't a Speed change leaves each remaining frame's time (after its piece's first remaining frame),
//       place between beats, beat number and look as they were;
//   (f) dragging an edge (either edge, in or out, from a beatless stretch into beats and back, clamped by the footage's
//       ends or the shortest length): the distance the drag's mapping says the edge moves (what the editor follows the
//       finger and snaps with) is, within a millisecond, how far it moved once trimmed; unclamped, within the source's
//       millisecond rounding of the drag; and the mapping goes timeline → footage → timeline and back;
//   (g) no step but a trim or a split moves any piece's footage in or out: a Speed that would make a piece shorter than
//       the shortest length gives it the nearest Speed that doesn't, and new beats that would are refused.
// Very short pieces come up often (shortened to within a few frames of the shortest length), before and after Speed
// changes either way, new beats (every 2nd, 4th… as Beat frequency picks them), and save and reopen.
// Steps: split, trim either edge (in, or out over cut-off footage), save and reopen, another look, another intensity,
// another Speed, and split-then-join. Clips: no beats, one, beats on the edges, beats all before or all after the clip,
// dense beats, random ones.
import Testing
import Foundation
@testable import VideoAgentCore

@Suite struct VelocityInvariantTests {
  struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {          // SplitMix64
      state &+= 0x9E3779B97F4A7C15
      var z = state
      z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
      z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
      return z ^ (z >> 31)
    }
  }

  static let edit: [String: Any] = ["format": ["width": 180, "height": 320, "fps": 30],
                                    "pieces": [["clip": "c", "in": 1.0, "out": 5.0], ["clip": "c", "in": 6.0, "out": 7.0]]]
  static let lengths = ["c": 10.0]
  static let arrangements: [(String, [Double])] = [
    ("no beats", []), ("one beat", [0.5]), ("beats on both edges", [0, 1]), ("every 10 %", (1...9).map { Double($0) / 10 }),
    ("all before the clip", [-0.6, -0.3]), ("all after the clip", [1.2, 1.5]), ("edges and one inside", [0, 0.37, 1]),
    ("either side and inside", [-0.2, 0.05, 0.5, 0.95, 1.3]), ("dense", stride(from: 0.02, to: 1, by: 0.05).map { $0 }),
    ("edge: 0.1 and 0.95", [0.1, 0.95]),
  ]

  static func doc(_ cut: TimelineCut) -> EditDocument {
    try! JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: cut.apply(to: edit)))
  }

  /// Problems with the invariants that hold for a cut on its own: (a), (b), (c).
  static func problems(_ cut: TimelineCut) -> [String] {
    var out: [String] = []
    let d = doc(cut), back = TimelineCut(edit: cut.apply(to: edit), sourceLength: lengths)
    for (k, p) in cut.pieces.enumerated() {
      let at = "piece \(k) (\(p.a)–\(p.b))"
      if back.pieces.count != cut.pieces.count { out.append("reopened with \(back.pieces.count) pieces"); break }
      if abs(back.pieces[k].length - p.length) > 1e-6 { out.append("\(at): \(p.length) s, reopened \(back.pieces[k].length) s") }
      if abs(d.pieces[k].length - p.length) > 1e-6 { out.append("\(at): \(p.length) s, the renderer's \(d.pieces[k].length) s") }
      guard let v = p.velocity else { continue }
      if p.length < TimelineCut.shortest - 1e-3 { out.append("\(at): \(p.length) s, under the shortest") }
      if p.speed != 1 || back.pieces[k].speed != 1 { out.append("\(at): speed \(p.speed), reopened \(back.pieces[k].speed)") }
      let made = Velocity.curve(beats: v.beats, speed: v.speedSetting)
      if let c = made {
        if abs(c.length(span: p.b - p.a) - p.length) > 1e-5 { out.append("\(at): \(p.length) s, its beats' curve takes \(c.length(span: p.b - p.a)) s") }
      } else if abs(p.length - (p.b - p.a)) > 1e-9 { out.append("\(at): no curve but \(p.length) s for \(p.b - p.a) s of footage") }
    }
    if zip(cut.starts, back.starts).contains(where: { abs($0 - $1) > 1e-6 }) { out.append("starts moved on reopening") }
    return out
  }

  /// (e): the frames of `h` on footage `w` also shows play, sit between beats and look as in `w`.
  static func sameFrames(_ h: EditDocument.Piece, _ w: EditDocument.Piece) -> String? {
    let s0 = max(h.in, w.in), s1 = min(h.out, w.out)
    guard s1 > s0 + 1e-6, let hv = h.velocity, let wv = w.velocity else { return nil }
    let h0 = h.timeline(of: s0), w0 = w.timeline(of: s0)
    for k in 0...60 {
      let s = s0 + (s1 - s0) * Double(k) / 60
      let th = h.timeline(of: s) - h0, tw = w.timeline(of: s) - w0
      if abs(th - tw) > 1e-4 { return "footage \(s) at \(th) s, was \(tw) s" }
      let mh = Velocity.moment(hv, piece: h, at: th + h0, sourceTime: s), mw = Velocity.moment(wv, piece: w, at: tw + w0, sourceTime: s)
      switch (mh, mw) {
      case (nil, nil): continue
      case let (x?, y?):
        if x.index != y.index { return "footage \(s): beat \(x.index), was \(y.index)" }
        if (x.since == nil) != (y.since == nil) || (x.until == nil) != (y.until == nil) {
          return "footage \(s) (\(h.in)–\(h.out) beats \(hv.beats.map { h.in + $0 * (h.out - h.in) }) vs \(w.in)–\(w.out) beats \(wv.beats.map { w.in + $0 * (w.out - w.in) })): \(x), was \(y)"
        }
        if abs(x.cycleTime - y.cycleTime) > 1e-4 || abs((x.since ?? -9) - (y.since ?? -9)) > 1e-4 || abs((x.until ?? -9) - (y.until ?? -9)) > 1e-4 {
          return "footage \(s): \(x), was \(y)"
        }
        // (Blur shake's shake jumps in steps: a frame a hair from a step's edge may land either side of it)
        func near(_ m: Velocity.Moment, _ e: Double) -> Velocity.Moment { .init(since: m.since.map { $0 + e }, until: m.until.map { $0 - e }, index: m.index) }
        for kind in ["flash", "blurshake", "fadeblur", "rainbow"] where [0, 1e-5, -1e-5].allSatisfy({ VelocityTests.apart(Velocity.look(kind, x), Velocity.look(kind, near(y, $0))) > 0.05 }) {
          return "footage \(s): \(kind) drawn differently"
        }
      default: return "footage \(s): a moment on one side only"
      }
    }
    return nil
  }

  @Test(.slow, arguments: arrangements.indices)
  func everyEditKeepsTheInvariants(arrangement: Int) {
    let (name, beats) = Self.arrangements[arrangement]
    var steps = 0, kinds: [String: Int] = [:]
    for seed in 0..<24 {
      var rng = Seeded(state: UInt64(arrangement * 1000 + seed))
      var cut = TimelineCut(edit: Self.edit, sourceLength: Self.lengths)
      cut.setVelocity(0, VelocityEffect(kind: "rainbow", beats: beats))
      #expect(Self.problems(cut).isEmpty, "\(name), applied: \(Self.problems(cut))")
      for step in 0..<25 {
        let ks = cut.pieces.indices.filter { cut.pieces[$0].velocity != nil }
        guard let k = ks.randomElement(using: &rng) else { break }
        let before = cut, was = Self.doc(cut), p = cut.pieces[k]
        let op = ["split", "trim left", "trim right", "drag left", "drag right", "reopen", "look", "intensity", "speed", "speed", "split and join",
                  "shorten", "shorten", "frequency"].randomElement(using: &rng)!
        let ends = cut.pieces.map { ($0.a, $0.b) }
        var pairs: [(Int, Int)] = cut.pieces.indices.map { ($0, $0) }           // (after, before): pieces to compare
        var original: EditDocument.Piece?
        switch op {
        case "split":
          guard cut.split(at: cut.starts[k] + p.length * Double.random(in: 0.01...0.99, using: &rng)) else { continue }
          pairs = cut.pieces.indices.map { ($0, $0 <= k ? $0 : $0 - 1) }
        case "trim left": cut.trimStart(k, to: Double.random(in: max(0, p.a - 1.5)...p.b, using: &rng))
        case "trim right": cut.trimEnd(k, to: Double.random(in: p.a...min(10, p.b + 1.5), using: &rng))
        case "drag left", "drag right":
          // (f): the editor's drag (TimelineEditorModel.trim): the edge asked to move `d` on the timeline
          let leading = op == "drag left", d = Double.random(in: -3...(p.length + 0.5), using: &rng) * (leading ? 1 : -1)
          for t in stride(from: -3.0, through: p.length + 3, by: 0.37) {
            let back = p.timeline(toFootage: p.footage(atTimeline: t))
            if abs(back - t) > 1e-6 { Issue.record("\(name), seed \(seed), step \(step): \(t) s maps to footage \(p.footage(atTimeline: t)) and back to \(back) s") }
          }
          if leading { cut.trimStart(k, to: p.footage(atTimeline: d)) } else { cut.trimEnd(k, to: p.footage(atTimeline: p.length + d)) }
          let q = cut.pieces[k]
          let moved = leading ? p.length - q.length : q.length - p.length                  // how far the edge really moved
          let said = leading ? p.timeline(toFootage: q.a) : p.timeline(toFootage: q.b) - p.length   // what the mapping says for where it went
          if abs(moved - said) > 0.001 { Issue.record("\(name), seed \(seed), step \(step) (\(op) by \(d)): the mapping says \(said) s, the edge moved \(moved) s") }
          // (clamped by the footage's ends or the shortest length; otherwise off only by the source's millisecond rounding,
          // a timeline millisecond at most at the clip's slowest)
          let slowest = min(1, Velocity.shape(speed: p.velocity!.speedSetting).map(\.v).min()!)
          let room = p.length - TimelineCut.shortest, clamped = q.a == 0 || q.b == 10 || (leading ? d : -d) > room - 0.001 / slowest
          if !clamped && abs(moved - d) > 0.0006 / slowest + 1e-6 { Issue.record("\(name), seed \(seed), step \(step) (\(op)): asked \(d) s, the edge moved \(moved) s; \(p.a)–\(p.b) \(p.length) s → \(q.a)–\(q.b) \(q.length) s, beats \(p.velocity!.beats.map { p.a + $0 * (p.b - p.a) })") }
        case "reopen": cut = TimelineCut(edit: cut.apply(to: Self.edit), sourceLength: Self.lengths)
        case "look": var v = p.velocity!; v.kind = ["flash", "blurshake", "fadeblur", "rainbow"].randomElement(using: &rng)!; cut.setVelocity(k, v)
        case "intensity": var v = p.velocity!; v.intensity = Double.random(in: 0...1, using: &rng); cut.setVelocity(k, v)
        case "speed":
          var v = p.velocity!
          v.speed = (Double.random(in: 0...1, using: &rng) * 100).rounded() / 100
          let took = cut.setVelocity(k, v), q = cut.pieces[k]
          if !took { kinds["speed refused", default: 0] += 1 }
          if took, q.velocity!.speedSetting != v.speedSetting {
            kinds["speed held at the shortest", default: 0] += 1
            // it took another Speed: only because the one asked for would have made it too short
            var asked = p; asked.velocity = v; TimelineCut.velocityTiming(&asked)
            if asked.length >= TimelineCut.shortest - 1e-9 { Issue.record("\(name), seed \(seed), step \(step): asked Speed \(v.speedSetting) (\(asked.length) s) but took \(q.velocity!.speedSetting)") }
          }
          if !took && cut != before { Issue.record("\(name), seed \(seed), step \(step): a refused Speed changed the cut") }
        case "shorten":
          // to within a few frames of the shortest length, at either end
          let target = TimelineCut.shortest + Double.random(in: 0...(Bool.random(using: &rng) ? 0.02 : 0.1), using: &rng)
          if Bool.random(using: &rng) { cut.trimEnd(k, to: p.footage(atTimeline: target)) } else { cut.trimStart(k, to: p.footage(atTimeline: p.length - target)) }
        case "frequency":
          // new beats, as Beat frequency, Music source or Refresh give them: every nth of its beats, numbered afresh
          var v = p.velocity!
          let n = [1, 2, 4].randomElement(using: &rng)!
          v.beats = v.usable.enumerated().filter { $0.offset % n == 0 }.map(\.element); v.first = nil
          let took = cut.setVelocity(k, v)
          if !took { kinds["new beats refused", default: 0] += 1 }
          if !took && cut != before { Issue.record("\(name), seed \(seed), step \(step): refused new beats changed the cut") }
        default:
          original = was.pieces[k]
          guard cut.split(at: cut.starts[k] + p.length * Double.random(in: 0.05...0.95, using: &rng)) else { continue }
          cut.delete(k + 1)
          cut.trimEnd(k, to: p.b)
          pairs = []
        }
        steps += 1; kinds[op, default: 0] += 1
        // (g)
        if ["reopen", "look", "intensity", "speed", "frequency"].contains(op) && cut.pieces.map({ ($0.a, $0.b) }).elementsEqual(ends, by: { $0 == $1 }) == false {
          Issue.record("\(name), seed \(seed), step \(step) (\(op)): moved footage in or out: \(ends) → \(cut.pieces.map { ($0.a, $0.b) })")
        }
        let now = Self.doc(cut)
        for problem in Self.problems(cut) { Issue.record("\(name), seed \(seed), step \(step) (\(op)): \(problem)") }
        if op != "speed" && op != "frequency" {
          for (h, w) in pairs where now.pieces.indices.contains(h) && was.pieces.indices.contains(w) {
            if let why = Self.sameFrames(now.pieces[h], was.pieces[w]) { Issue.record("\(name), seed \(seed), step \(step) (\(op)), piece \(h): \(why)") }
          }
        }
        if let o = original {
          let q = now.pieces[k]
          if abs(q.in - o.in) > 1e-9 || abs(q.out - o.out) > 1e-9 || abs(q.length - o.length) > 1e-5 {
            Issue.record("\(name), seed \(seed), step \(step): split and joined gives \(q.in)–\(q.out), \(q.length) s, was \(o.in)–\(o.out), \(o.length) s")
          } else if let why = Self.sameFrames(q, o) { Issue.record("\(name), seed \(seed), step \(step): split and joined: \(why)") }
        }
        _ = before
      }
    }
    print("velocity invariants, \(name): \(steps) steps \(kinds.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))")
  }

  /// Two edge-case examples, exactly.
  @Test func twoEdgeCaseExamples() {
    // a 4 s clip with beats at 0.1 and 0.95, split at 2 s, reopened, its right half trimmed to source 3.8–4: 0.2 s at 1x
    var cut = TimelineCut(edit: ["format": ["width": 180, "height": 320, "fps": 30], "pieces": [["clip": "c", "in": 0.0, "out": 4.0]]], sourceLength: Self.lengths)
    cut.setVelocity(0, VelocityEffect(kind: "flash", beats: [0.1, 0.95]))
    _ = cut.split(at: 2)
    cut = TimelineCut(edit: cut.apply(to: ["pieces": []]), sourceLength: Self.lengths)
    cut.trimStart(1, to: 3.8)
    cut.trimEnd(1, to: 4)
    print("velocity round five: the right half \(cut.pieces[1].a)–\(cut.pieces[1].b) plays \(cut.pieces[1].length) s")
    #expect(abs(cut.pieces[1].length - (cut.pieces[1].b - cut.pieces[1].a)) < 1e-9 && cut.pieces[1].curve == nil)
    // beats at 0.1…0.9, split at 0.44 s, the right half's end dragged all the way in: still the shortest length
    var fast = TimelineCut(edit: ["format": ["width": 180, "height": 320, "fps": 30], "pieces": [["clip": "c", "in": 0.0, "out": 4.0]]], sourceLength: Self.lengths)
    fast.setVelocity(0, VelocityEffect(kind: "flash", beats: (1...9).map { Double($0) / 10 }))
    _ = fast.split(at: 0.44)
    fast.trimEnd(1, to: 0)
    print("velocity round five: the right half dragged in plays \(fast.pieces[1].length) s")
    #expect(fast.pieces[1].length >= TimelineCut.shortest - 1e-4)
    var left = fast
    left.trimStart(1, to: 10)
    #expect(left.pieces[1].length >= TimelineCut.shortest - 1e-4)
  }

  /// An edge case: beats at 0.1…0.9 on a 4 s clip trimmed to source 0.4–0.696 (0.102 s: already at the
  /// shortest), Speed 0.5 → 1: its in and out stay where they are and it keeps Speed 0.5, the nearest that keeps it 0.1 s
  /// long. Trimmed to 0.4–0.75 there's room: it goes as far towards 1 as stays 0.1 s long.
  @Test func aSpeedChangeNeverMovesAClipsFootage() {
    var cut = TimelineCut(edit: ["format": ["width": 180, "height": 320, "fps": 30], "pieces": [["clip": "c", "in": 0.0, "out": 4.0]]], sourceLength: Self.lengths)
    cut.setVelocity(0, VelocityEffect(kind: "flash", beats: (1...9).map { Double($0) / 10 }))
    cut.trimStart(0, to: 0.4)
    cut.trimEnd(0, to: 0.696)
    let before = cut.pieces[0]
    var v = before.velocity!
    v.speed = 1
    let took = cut.setVelocity(0, v)
    #expect(took)
    let after = cut.pieces[0]
    print("velocity round seven: \(before.a)–\(before.b) \(before.length) s at Speed 0.5 → \(after.a)–\(after.b) \(after.length) s at Speed \(after.velocity!.speedSetting)")
    #expect(after.a == before.a && after.b == before.b && after.velocity!.speedSetting == 0.5 && after.length >= TimelineCut.shortest - 1e-9)
    cut.trimEnd(0, to: 0.75)
    let roomy = cut.pieces[0]
    var w = roomy.velocity!; w.speed = 1
    _ = cut.setVelocity(0, w)
    let after2 = cut.pieces[0]
    print("velocity round seven: \(roomy.a)–\(roomy.b) \(roomy.length) s → Speed \(after2.velocity!.speedSetting), \(after2.length) s")
    #expect(after2.a == roomy.a && after2.b == roomy.b && after2.velocity!.speedSetting > 0.5 && after2.length >= TimelineCut.shortest - 1e-9)
    var further = after2.velocity!
    further.speed = ((after2.velocity!.speedSetting + 0.01) * 100).rounded() / 100
    var tooFar = after2; tooFar.velocity = further; TimelineCut.velocityTiming(&tooFar)
    #expect(after2.velocity!.speedSetting >= 1 || tooFar.length < TimelineCut.shortest, "a quicker Speed would still have been long enough")
  }

  /// An edge case: beats at 0.1…0.9 on a 4 s clip, trimmed to source 3.8–4 (past its last beat), its left
  /// edge dragged out 0.7 s: the edge moves 0.7 s, through the beats it crosses back into.
  @Test func anOutwardDragIntoBeatsFollowsTheFinger() {
    var cut = TimelineCut(edit: ["format": ["width": 180, "height": 320, "fps": 30], "pieces": [["clip": "c", "in": 0.0, "out": 4.0]]], sourceLength: Self.lengths)
    cut.setVelocity(0, VelocityEffect(kind: "flash", beats: (1...9).map { Double($0) / 10 }))
    cut.trimStart(0, to: 3.8)
    let p = cut.pieces[0]
    #expect(p.curve == nil && abs(p.length - 0.2) < 1e-9)
    cut.trimStart(0, to: p.footage(atTimeline: -0.7))
    print("velocity round six: dragged out 0.7 s to source \(cut.pieces[0].a): the edge moved \(cut.pieces[0].length - p.length) s")
    #expect(abs(cut.pieces[0].length - p.length - 0.7) < 0.002)
  }
}
