// What every edit of a clip with a custom speed curve (Speed › Curve › Custom, or a preset's points dragged) must keep,
// tried on many curves and many sequences of edits (seeded, so the same every run). For each curved piece, after every
// step:
//   (a) its length is the time its curve takes to play its footage, and never under TimelineCut.shortest;
//   (b) the saved edit, read back by the timeline editor and by the renderer, gives the same lengths, starts and curves,
//       and its saved `speed` (the curve's average, for what doesn't know curves) agrees with its length;
//   (c) every curve is valid: from 0 to 1 in order, speeds within 0.1x–10x;
//   (d) a split or a trim leaves each remaining frame's time (after its piece's first remaining frame) as it was;
//   (e) dragging an edge: the distance the drag's mapping says the edge moves (what the editor follows the finger with)
//       is how far it moved once trimmed, and the mapping goes timeline → footage → timeline and back;
//   (f) no point edit moves the piece's footage in or out, and an edit that would make it too short isn't taken.
// Steps: drag a point (up, down, sideways), add one, delete one, Reset, split, trim either edge in or out, drag either
// edge, shorten to near the shortest length, save and reopen, a preset picked, a velocity effect then Custom again.
import Testing
import Foundation
@testable import VideoAgentCore

@Suite struct CustomCurveInvariantTests {
  static let edit: [String: Any] = ["format": ["width": 180, "height": 320, "fps": 30],
                                    "pieces": [["clip": "c", "in": 1.0, "out": 5.0], ["clip": "c", "in": 6.0, "out": 7.0]]]
  static let lengths = ["c": 10.0]
  static let starts: [(String, [[Double]], String?)] = [
    ("Custom as it starts", SpeedCurve.customStart, SpeedCurve.evenTime),
    ("the extremes", [[0, 0.1], [0.3, 10], [0.31, 0.1], [1, 10]], SpeedCurve.evenTime),
    ("all slow", [[0, 0.1], [0.5, 0.2], [1, 0.1]], SpeedCurve.evenTime),
    ("all fast", [[0, 10], [0.5, 9], [1, 10]], SpeedCurve.evenTime),
    ("Hero, edited", SpeedCurve.preset("hero")!.points, SpeedCurve.evenTime),
    ("two points", [[0, 0.4], [1, 6]], SpeedCurve.evenTime),
    ("the extremes, along the footage (an old edit)", [[0, 0.1], [0.3, 10], [0.31, 0.1], [1, 10]], nil),
    ("the first Hero (an old edit)", SpeedCurve.firstPresets["hero"]!, nil),
  ]

  static func doc(_ cut: TimelineCut) -> EditDocument {
    try! JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: cut.apply(to: edit)))
  }

  static func problems(_ cut: TimelineCut) -> [String] {
    var out: [String] = []
    let saved = cut.apply(to: edit), d = doc(cut), back = TimelineCut(edit: saved, sourceLength: lengths)
    guard back.pieces.count == cut.pieces.count else { return ["reopened with \(back.pieces.count) pieces"] }
    for (k, p) in cut.pieces.enumerated() {
      let at = "piece \(k) (\(p.a)–\(p.b))"
      if abs(back.pieces[k].length - p.length) > 1e-6 { out.append("\(at): \(p.length) s, reopened \(back.pieces[k].length) s") }
      if abs(d.pieces[k].length - p.length) > 1e-6 { out.append("\(at): \(p.length) s, the renderer's \(d.pieces[k].length) s") }
      guard let c = p.curve, p.velocity == nil else { continue }
      if back.pieces[k].curve != c { out.append("\(at): its curve changed on reopening") }
      if abs(c.length(span: p.b - p.a) - p.length) > 1e-9 { out.append("\(at): \(p.length) s, its curve takes \(c.length(span: p.b - p.a)) s") }
      if p.length < TimelineCut.shortest - 1e-3 { out.append("\(at): \(p.length) s, under the shortest") }
      if let s = (saved["pieces"] as? [[String: Any]])?[k]["speed"] as? Double, abs(s - (p.b - p.a) / p.length) > 1e-9 {
        out.append("\(at): saved speed \(s), its curve's average \((p.b - p.a) / p.length)")
      }
      let k = c.knots ?? []
      if k.first?.x != 0 || k.last?.x != 1 || zip(k, k.dropFirst()).contains(where: { $0.x > $1.x }) || k.contains(where: { !EditDocument.Piece.speeds.contains($0.v) }) {
        out.append("\(at): an invalid curve \(c.points)")
      }
    }
    if zip(cut.starts, back.starts).contains(where: { abs($0 - $1) > 1e-6 }) { out.append("starts moved on reopening") }
    return out
  }

  @Test(arguments: starts.indices)
  func everyEditKeepsTheInvariants(start: Int) {
    let (name, points, timing) = Self.starts[start]
    var steps = 0, kinds: [String: Int] = [:]
    for seed in 0..<30 {
      var rng = VelocityInvariantTests.Seeded(state: UInt64(start * 1000 + seed + 77))
      var cut = TimelineCut(edit: Self.edit, sourceLength: Self.lengths)
      let first = cut.setCurve(0, curve: SpeedCurve(kind: name.contains("Hero") ? "hero" : SpeedCurve.custom, points: points, timing: timing))
      #expect(first, "\(name): not taken")
      #expect(Self.problems(cut).isEmpty, "\(name), applied: \(Self.problems(cut))")
      for step in 0..<30 {
        let ks = cut.pieces.indices.filter { cut.pieces[$0].curve != nil && cut.pieces[$0].velocity == nil }
        guard let k = ks.randomElement(using: &rng) else { break }
        let before = cut, was = cut.pieces, p = cut.pieces[k], c = p.curve!
        let op = ["move", "move", "move", "add", "delete", "reset", "split", "trim left", "trim right", "drag left", "drag right",
                  "shorten", "reopen", "preset", "velocity then custom"].randomElement(using: &rng)!
        var pairs: [(Int, Int)] = []          // (after, before): pieces whose frames must keep their timing
        var pointEdit = false
        switch op {
        case "move":
          let j = Int.random(in: 0..<c.editable.count, using: &rng)
          let e = c.moving(j, to: Double.random(in: -0.2...1.2, using: &rng), speed: SpeedCurve.speed(atHeight: Double.random(in: -1.1...1.1, using: &rng)))
          let took = cut.setCurve(k, curve: e); pointEdit = true
          if !took { kinds["move refused (too short)", default: 0] += 1; if cut != before { Issue.record("\(name): a refused move changed the cut") } }
          var asked = p; asked.curve = e
          if !took && asked.length >= TimelineCut.shortest { Issue.record("\(name), seed \(seed), step \(step): a move to \(asked.length) s refused") }
        case "add":
          if let e = c.adding(at: Double.random(in: 0...1, using: &rng)) {
            let took = cut.setCurve(k, curve: e); pointEdit = true
            var asked = p; asked.curve = e
            if !took && asked.length >= TimelineCut.shortest { Issue.record("\(name), seed \(seed), step \(step): adding a point was refused") }
            // (its timing isn't compared: on the drawn line, the point can change it a little)
          }
        case "delete":
          if c.editable.count > 2, let e = c.removing(Int.random(in: 1..<(c.editable.count - 1), using: &rng)) { cut.setCurve(k, curve: e); pointEdit = true }
        case "reset":
          cut.setCurve(k, curve: SpeedCurve.preset(c.kind ?? SpeedCurve.custom) ?? SpeedCurve.preset(SpeedCurve.custom)); pointEdit = true
        case "split":
          guard cut.split(at: cut.starts[k] + p.length * Double.random(in: 0.01...0.99, using: &rng)) else { continue }
          pairs = [(k, k), (k + 1, k)]
        case "trim left": cut.trimStart(k, to: Double.random(in: max(0, p.a - 1.5)...p.b, using: &rng)); pairs = [(k, k)]
        case "trim right": cut.trimEnd(k, to: Double.random(in: p.a...min(10, p.b + 1.5), using: &rng)); pairs = [(k, k)]
        case "drag left", "drag right":
          let leading = op == "drag left", d = Double.random(in: -3...(p.length + 0.5), using: &rng) * (leading ? 1 : -1)
          for t in stride(from: -3.0, through: p.length + 3, by: 0.37) {
            let back = p.timeline(toFootage: p.footage(atTimeline: t))
            if abs(back - t) > 1e-6 { Issue.record("\(name), seed \(seed), step \(step): \(t) s maps to footage \(p.footage(atTimeline: t)) and back to \(back) s") }
          }
          if leading { cut.trimStart(k, to: p.footage(atTimeline: d)) } else { cut.trimEnd(k, to: p.footage(atTimeline: p.length + d)) }
          let q = cut.pieces[k]
          let moved = leading ? p.length - q.length : q.length - p.length
          let said = leading ? p.timeline(toFootage: q.a) : p.timeline(toFootage: q.b) - p.length
          if abs(moved - said) > 1e-5 { Issue.record("\(name), seed \(seed), step \(step) (\(op) by \(d)): the mapping says \(said) s, the edge moved \(moved) s") }
          let slowest = min(1, c.range.lowerBound), room = p.length - TimelineCut.shortest
          let clamped = q.a == 0 || q.b == 10 || (leading ? d : -d) > room - 0.0011 / slowest
          if !clamped && abs(moved - d) > 0.0006 / slowest + 1e-6 { Issue.record("\(name), seed \(seed), step \(step) (\(op)): asked \(d) s, the edge moved \(moved) s") }
          pairs = [(k, k)]
        case "shorten":
          let target = TimelineCut.shortest + Double.random(in: 0...0.05, using: &rng)
          if Bool.random(using: &rng) { cut.trimEnd(k, to: p.footage(atTimeline: target)) } else { cut.trimStart(k, to: p.footage(atTimeline: p.length - target)) }
          pairs = [(k, k)]
        case "reopen": cut = TimelineCut(edit: cut.apply(to: Self.edit), sourceLength: Self.lengths); pairs = cut.pieces.indices.map { ($0, $0) }
        case "preset": cut.setCurve(k, SpeedCurve.presets.randomElement(using: &rng)!.kind)
        default:
          cut.setVelocity(k, VelocityEffect(kind: "flash", beats: [0.3, 0.7]))
          cut.setCurve(k, SpeedCurve.custom)
          if cut.pieces[k].velocity != nil { Issue.record("\(name): Custom left a velocity effect behind") }
        }
        steps += 1; kinds[op, default: 0] += 1
        // (f)
        if pointEdit && zip(cut.pieces, was).contains(where: { $0.a != $1.a || $0.b != $1.b }) {
          Issue.record("\(name), seed \(seed), step \(step) (\(op)): a point edit moved footage")
        }
        for problem in Self.problems(cut) { Issue.record("\(name), seed \(seed), step \(step) (\(op)): \(problem)") }
        // (d): through the footage both show; a trim outwards adds footage that wasn't there, compared only where it was
        for (h, w) in pairs where cut.pieces.indices.contains(h) && was.indices.contains(w) {
          if let why = CustomCurveTests.sameTiming(cut.pieces[h], was[w], within: 1e-6) { Issue.record("\(name), seed \(seed), step \(step) (\(op)), piece \(h): \(why)") }
        }
      }
    }
    print("custom curve invariants, \(name): \(steps) steps \(kinds.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))")
  }
}
