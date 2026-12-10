// What every edit of clips that can be reversed must keep, over many seeded random sequences (as VelocityInvariantTests
// and BeatMarksInvariantTests): Reverse, split, trims either end in and out (where the finger is, through the clip's own
// mapping), Speed, a curve on either timing rule, a velocity effect, Reverse twice, and save and reopen. After each step:
//   (a) every piece shows only its own footage, inside it, and the renderer's EditDocument maps every moment the same;
//   (b) a split leaves every frame where it was; a trim every frame it keeps (the rest of the piece moved by what it lost
//       or gained at its start); Reverse leaves the place and length of everything and shows each piece's mirrored frame;
//       Reverse twice gives back the pieces exactly; save and reopen gives the same frames and the same reversed pieces;
//   (c) the text on the timeline stays where it is through a Reverse.
import Foundation
import Testing
@testable import VideoAgentCore

@Suite struct ReverseInvariantTests {
  static let edit: [String: Any] = ["format": ["width": 180, "height": 320, "fps": 30],
                                    "pieces": [["clip": "c", "in": 1.0, "out": 5.0], ["clip": "c", "in": 6.0, "out": 9.0], ["clip": "d", "in": 0.5, "out": 3.5]],
                                    "texts": [["lines": ["t"], "size": 60.0, "top": 300.0, "from": 2.0, "to": 3.0]]]
  static let lengths = ["c": 12.0, "d": 12.0]

  /// The clip and footage at evenly spaced moments of the timeline.
  static func frames(_ cut: TimelineCut, n: Int = 300) -> [(t: Double, clip: String, s: Double, piece: Int)] {
    let d = cut.duration, starts = cut.starts
    return (0..<n).compactMap { k in
      let t = d * (Double(k) + 0.5) / Double(n)
      guard let i = cut.index(at: t) else { return nil }
      return (t, cut.pieces[i].clip, cut.pieces[i].source(at: t - starts[i]), i)
    }
  }

  static func problems(_ cut: TimelineCut) -> [String] {
    var out: [String] = []
    let d = try! JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: cut.apply(to: edit)))
    if d.pieces.count != cut.pieces.count { return ["the edit has \(d.pieces.count) pieces, the cut \(cut.pieces.count)"] }
    for (k, p) in cut.pieces.enumerated() {
      let at = "piece \(k) (\(p.a)–\(p.b)\(p.reversed ? " reversed" : ""), speed \(p.speed), curve \(p.curve?.kind ?? "-"), velocity \(p.velocity?.kind ?? "-"))"
      if !(p.b > p.a) || p.length <= 0 { out.append("\(at): empty"); continue }
      if d.pieces[k].reversed != p.reversed { out.append("\(at): the edit says reversed \(d.pieces[k].reversed)") }
      for j in 0...20 {
        let t = p.length * Double(j) / 20, s = p.source(at: t)
        if s < p.a - 1e-6 || s > p.b + 1e-6 { out.append("\(at): \(s) at \(t), outside it") }
        if abs(d.pieces[k].source(at: t) - s) > 2e-3 { out.append("\(at): the renderer shows \(d.pieces[k].source(at: t)) at \(t), the editor \(s)") }
      }
      // its first frame on the timeline is its footage's end when reversed
      if abs(p.source(at: 0) - (p.reversed ? p.b : p.a)) > 1e-6 { out.append("\(at): starts on \(p.source(at: 0))") }
    }
    return out
  }

  @Test(.slow, arguments: 0..<32)
  func everyFrameStaysPut(seed: Int) throws {
    var rng = VelocityInvariantTests.Seeded(state: UInt64(seed) &* 104_729 &+ 3)
    var cut = TimelineCut(edit: Self.edit, sourceLength: Self.lengths)
    var log: [String] = []
    for step in 0..<220 {
      let n = cut.pieces.count, i = Int.random(in: 0..<n, using: &rng), p = cut.pieces[i], start = cut.starts[i]
      let before = cut, framesBefore = Self.frames(cut)
      var did = "", expect = "none"
      switch Int.random(in: 0..<13, using: &rng) {
      case 0, 1, 2:
        if cut.reverse(i) { did = "reverse \(i)"; expect = "mirror" }
      case 3:
        if cut.reverse(i) && cut.reverse(i) { did = "reverse twice \(i)"; expect = "same" }
      case 4, 5:
        if cut.split(at: start + Double.random(in: 0.05...0.95, using: &rng) * p.length) { did = "split \(i)"; expect = "frames" }
      case 6:
        let x = Double.random(in: -1.5...(p.length * 0.8), using: &rng)
        cut.trimStart(i, to: p.footage(atTimeline: x)); did = "trim start \(i) by \(x)"; expect = "trim"
      case 7:
        let x = Double.random(in: -1.5...(p.length * 0.8), using: &rng)
        cut.trimEnd(i, to: p.footage(atTimeline: p.length - x)); did = "trim end \(i) by \(x)"; expect = "trimEnd"
      case 8:
        cut.setSpeed(i, [0.5, 1, 1.7, 3][Int.random(in: 0..<4, using: &rng)]); did = "speed \(i)"
      case 9:
        if Bool.random(using: &rng) {
          cut.setCurve(i, ["montage", "hero", "bullet", "jumpcut", nil][Int.random(in: 0..<5, using: &rng)]); did = "curve \(i)"
        } else {
          let pts = (0...Int.random(in: 1...4, using: &rng)).map { k in [Double(k) / 4, Double.random(in: 0.3...5, using: &rng)] }
          cut.setCurve(i, curve: SpeedCurve(kind: "custom", points: pts, timing: Bool.random(using: &rng) ? "time" : nil)); did = "custom curve \(i)"
        }
      case 10:
        let beats = (0..<Int.random(in: 2...5, using: &rng)).map { _ in Double.random(in: 0.05...0.95, using: &rng) }.sorted()
        cut.setVelocity(i, VelocityEffect(kind: "flash", beats: beats)); did = "velocity \(i)"
      case 11:
        cut = TimelineCut(edit: cut.apply(to: Self.edit), sourceLength: Self.lengths); did = "save and reopen"; expect = "reopen"
      default:
        if n > 1, cut.delete(i) { did = "delete \(i)" }
      }
      guard !did.isEmpty else { continue }
      log.append(did)
      var found = Self.problems(cut)
      let after = Self.frames(cut)
      switch expect {
      case "mirror":
        if abs(cut.duration - before.duration) > 1e-9 { found.append("length \(before.duration) → \(cut.duration)") }
        if cut.texts.map(\.from) != before.texts.map(\.from) { found.append("the text moved: \(before.texts.map(\.from)) → \(cut.texts.map(\.from))") }
        let q = before.pieces[i]
        for (x, y) in zip(framesBefore, after) where x.piece == i {
          if abs(y.s - (q.a + q.b - x.s)) > 1e-6 { found.append("at \(x.t): \(x.s) should show \(q.a + q.b - x.s), shows \(y.s)") }
        }
        for (x, y) in zip(framesBefore, after) where x.piece != i && abs(x.s - y.s) > 1e-9 { found.append("another piece changed at \(x.t)") }
      case "same":
        if cut.pieces != before.pieces { found.append("reversed twice isn't the same") }
      case "frames":
        for (x, y) in zip(framesBefore, after) where x.clip != y.clip || abs(x.s - y.s) > 0.003 * max(1, before.pieces[x.piece].topSpeed) {
          found.append("split: at \(x.t) \(x.s) became \(y.s)")
        }
      case "trim", "trimEnd":
        // the frames of piece i it still has show at the same place in it, counted from where its start moved
        let old = before.pieces[i], new = cut.pieces[i]
        let shift = expect == "trim" ? (old.length - new.length) : 0       // (a trimmed start moves the rest of it up)
        let velocity = old.velocity != nil
        for j in 0...40 {
          let t = new.length * Double(j) / 40, ot = t + (expect == "trim" ? shift : 0)
          guard ot >= 0, ot <= old.length else { continue }
          let tol = velocity ? 0.02 : 0.003 * max(1, old.topSpeed)
          if abs(new.source(at: t) - old.source(at: ot)) > tol {
            // (a trim outwards past the old ends plays footage the old piece didn't have: only check what both had)
            let s = new.source(at: t)
            if s >= min(old.a, old.b) + tol && s <= max(old.a, old.b) - tol { found.append("trim: \(t) into it shows \(s), was \(old.source(at: ot))") }
          }
        }
      case "reopen":
        if cut.pieces.map(\.reversed) != before.pieces.map(\.reversed) { found.append("reopened with other pieces reversed") }
        for (x, y) in zip(framesBefore, after) where x.clip != y.clip || abs(x.s - y.s) > 2e-3 { found.append("reopened: at \(x.t) \(x.s) became \(y.s)") }
      default: break
      }
      if !found.isEmpty {
        Issue.record("seed \(seed), step \(step) (\(log.suffix(6).joined(separator: ", "))): \(found.prefix(4).joined(separator: "; "))")
        return
      }
    }
  }
}
