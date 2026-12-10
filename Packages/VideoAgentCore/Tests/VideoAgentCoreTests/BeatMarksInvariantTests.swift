// What every edit of a clip with beat marks must keep, over many seeded random sequences of edits (as
// VelocityInvariantTests): after each step,
//   (a) each piece keeps exactly the marks it should (footage seconds): a split's halves and a copy the piece's, a
//       replace none, Add beat one more, Delete beat one fewer, everything else (trims either way, Speed, a curve on
//       either timing rule, a
//       velocity effect, a move, a delete of another piece, save and reopen) the same ones;
//   (b) every mark on a piece's footage shows at the timeline time its clip's own mapping gives (the editor's
//       Piece.timeline(toFootage:) and back through footage(atTimeline:), and the renderer's EditDocument.Piece.timeline(of:)),
//       inside the piece;
//   (c) the marks are among the snap points, and reopening the saved edit gives the same marks and the same times.
import Testing
import Foundation
@testable import VideoAgentCore

@Suite struct BeatMarksInvariantTests {
  static let edit = BeatMarksTests.edit
  static let lengths = BeatMarksTests.lengths

  static func problems(_ cut: TimelineCut, expected: [[Double]]) -> [String] {
    var out: [String] = []
    guard cut.pieces.count == expected.count else { return ["\(cut.pieces.count) pieces, expected \(expected.count)"] }
    let d = try! JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: cut.apply(to: edit)))
    let back = TimelineCut(edit: cut.apply(to: edit), sourceLength: lengths)
    let snaps = cut.snapPoints(), starts = cut.starts
    for (k, p) in cut.pieces.enumerated() {
      let at = "piece \(k) (\(p.clip) \(p.a)–\(p.b), speed \(p.speed), curve \(p.curve?.kind ?? "-"), velocity \(p.velocity?.kind ?? "-"))"
      let kept = p.beatMarks?.all ?? []
      if !BeatMarksTests.near(kept, expected[k], 1e-9) { out.append("\(at): marks \(kept), expected \(expected[k])") }
      if back.pieces[k].beatMarks != p.beatMarks { out.append("\(at): reopened with \(String(describing: back.pieces[k].beatMarks))") }
      let shown = cut.beatFootage(k), times = cut.beatTimes(k), backTimes = back.beatTimes(k)
      if shown != kept.filter({ $0 >= p.a - 1e-6 && $0 <= p.b + 1e-6 }) { out.append("\(at): shows \(shown)") }
      if !BeatMarksTests.near(times, backTimes, 1e-6) { out.append("\(at): times \(times), reopened \(backTimes)") }
      for (s, t) in zip(shown, times) {
        let off = t - starts[k]
        if off < -1e-6 || off > p.length + 1e-6 { out.append("\(at): footage \(s) at \(t), outside the piece"); continue }
        if abs(p.footage(atTimeline: off) - s) > 1e-3 { out.append("\(at): footage \(s) at \(t), which shows \(p.footage(atTimeline: off))") }
        if abs(d.pieces[k].timeline(of: s) - off) > 2e-3 { out.append("\(at): footage \(s) at \(off) in, the renderer's \(d.pieces[k].timeline(of: s))") }
        if !snaps.contains(where: { abs($0 - t) < 1e-9 }) { out.append("\(at): \(t) isn't a snap point") }
      }
    }
    return out
  }

  @Test(.slow, arguments: 0..<24)
  func everyMarkStaysOnItsMoment(seed: Int) throws {
    var rng = VelocityInvariantTests.Seeded(state: UInt64(seed) &* 7919 &+ 17)
    var cut = TimelineCut(edit: Self.edit, sourceLength: Self.lengths)
    var expected: [[Double]] = cut.pieces.map { _ in [] }
    var log: [String] = []
    for step in 0..<250 {
      let n = cut.pieces.count, i = Int.random(in: 0..<n, using: &rng), p = cut.pieces[i], start = cut.starts[i]
      let roll = Int.random(in: 0..<16, using: &rng)
      var did = ""
      switch roll {
      case 0, 1, 2:                                        // Add beat somewhere in a piece
        let t = start + Double.random(in: 0...1, using: &rng) * p.length
        let before = cut.pieces[i].beatMarks?.all ?? []
        if cut.addBeat(i, at: t) { expected[i] = cut.pieces[i].beatMarks?.all ?? []; did = "add \(i) at \(t)"
          if expected[i].count != before.count + 1 { Issue.record("seed \(seed): add didn't add one") } }
      case 3:                                              // Delete beat: one it shows
        if let s = cut.beatFootage(i).randomElement(using: &rng) {
          #expect(cut.beat(near: cut.beatTimes(i)[cut.beatFootage(i).firstIndex(of: s)!], in: i, within: 1e-4) != nil)
          if cut.deleteBeat(i, footage: s) { expected[i].removeAll { abs($0 - s) < 1e-9 }; did = "delete \(i) \(s)" }
        }
      case 4:                                              // split
        if cut.split(at: start + Double.random(in: 0...1, using: &rng) * p.length) { expected.insert(expected[i], at: i + 1); did = "split \(i)" }
      case 5:                                              // trim the start, in or out
        cut.trimStart(i, to: max(0, p.a + Double.random(in: -1.5...1.5, using: &rng))); did = "trim start \(i)"
      case 6:                                              // trim the end, in or out
        cut.trimEnd(i, to: p.b + Double.random(in: -1.5...1.5, using: &rng)); did = "trim end \(i)"
      case 7:
        cut.setSpeed(i, [0.5, 1, 1.7, 3][Int.random(in: 0..<4, using: &rng)]); did = "speed \(i)"
      case 8:
        if Bool.random(using: &rng) {
          cut.setCurve(i, ["montage", "hero", "bullet", "jumpcut", nil][Int.random(in: 0..<5, using: &rng)]); did = "curve \(i)"
        } else {
          let pts = (0...Int.random(in: 1...5, using: &rng)).map { k in [Double(k) / 5, Double.random(in: 0.2...6, using: &rng)] }
          cut.setCurve(i, curve: SpeedCurve(kind: "custom", points: pts, timing: nil)); did = "old-rule curve \(i)"
        }
      case 9:
        let beats = (0..<Int.random(in: 2...6, using: &rng)).map { _ in Double.random(in: -0.2...1.2, using: &rng) }.sorted()
        cut.setVelocity(i, VelocityEffect(kind: "flash", beats: beats)); did = "velocity \(i)"
      case 10:
        if cut.duplicate(i) { expected.insert(expected[i], at: i + 1); did = "duplicate \(i)" }
      case 11:
        if Int.random(in: 0..<3, using: &rng) == 0, cut.replace(i, with: ["c", "d"][Int.random(in: 0..<2, using: &rng)], from: Double.random(in: 0...3, using: &rng), photo: false) {
          expected[i] = []; did = "replace \(i)"
        }
      case 12:
        if n > 1, cut.delete(i) { expected.remove(at: i); did = "delete piece \(i)" }
      case 13:
        let j = Int.random(in: 0..<n, using: &rng)
        if cut.move(i, to: j) { expected.insert(expected.remove(at: i), at: j); did = "move \(i) to \(j)" }
      case 14:                                             // Auto-generate: beats found on its footage, or off
        if Bool.random(using: &rng) {
          let found = (0..<6).map { _ in BeatMarks.round(p.a + Double.random(in: 0...1, using: &rng) * (p.b - p.a)) }
          if cut.setAutoBeats(i, found, level: 1) {
            expected[i] = cut.pieces[i].beatMarks?.all ?? []; did = "auto \(i)"
          }
        } else if cut.setAutoBeats(i, nil) { expected[i] = cut.pieces[i].beatMarks?.all ?? []; did = "auto off \(i)" }
      default:                                             // save and reopen
        cut = TimelineCut(edit: cut.apply(to: Self.edit), sourceLength: Self.lengths); did = "reopen"
      }
      if !did.isEmpty { log.append("\(step): \(did)") }
      let bad = Self.problems(cut, expected: expected)
      if !bad.isEmpty {
        Issue.record("seed \(seed), after \(log.suffix(6).joined(separator: "; ")): \(bad.prefix(4).joined(separator: "; "))")
        return
      }
    }
  }
}
