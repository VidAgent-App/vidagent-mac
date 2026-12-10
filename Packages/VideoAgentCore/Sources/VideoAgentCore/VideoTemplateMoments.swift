// Best moments: where each slot's clip should start, when the person hasn't dragged it themselves. It reads only what
// the device already knows of a clip (its analysis: what's seen and how sharp, the faces, where someone is speaking
// and where they pause), so it's instant and runs with no network. A clip with no analysis yet (one
// just picked from Photos) starts so its part sits in its middle.
import Foundation

extension VideoTemplate {
  /// A clip the person picked for a slot, and what's known of it.
  public struct Candidate: Sendable {
    /// What the caller knows it by (handed back in the pick).
    public var id: String
    public var photo: Bool
    /// A video's length in seconds.
    public var duration: Double
    /// Its analysis, when the device has read it.
    public var analysis: ClipAnalysis?
    public init(id: String, photo: Bool, duration: Double = 0, analysis: ClipAnalysis? = nil) {
      self.id = id; self.photo = photo; self.duration = duration; self.analysis = analysis
    }
  }

  /// Where a slot's clip starts.
  public struct Moment: Sendable, Equatable {
    public var slot: Int
    public var id: String
    public var start: Double
    /// Whether it was chosen from the clip's analysis (false: its middle).
    public var fromAnalysis: Bool
  }

  /// A start for each slot: `picks[k]` fills the k-th slot, and where there are fewer picks than slots they go round
  /// again (one clip may fill several slots). A clip that fills several slots gives each a part of its own, in the
  /// order the slots play, wherever it's long enough to.
  public func suggest(_ picks: [Candidate]) -> [Moment] {
    guard !picks.isEmpty else { return [] }
    let filling = slots.enumerated().map { ($0.element, picks[$0.offset % picks.count]) }
    return Self.suggest(filling)
  }

  /// The same, with each slot's clip said outright.
  public static func suggest(_ filling: [(slot: Slot, clip: Candidate)]) -> [Moment] {
    // how many slots each clip fills, and how many of them have been placed
    var total: [String: Int] = [:], placed: [String: Int] = [:], taken: [String: [ClosedRange<Double>]] = [:]
    for (_, c) in filling where !c.photo { total[c.id, default: 0] += 1 }
    return filling.map { slot, clip in
      guard !clip.photo, clip.duration > 0 else { return Moment(slot: slot.number, id: clip.id, start: 0, fromAnalysis: false) }
      let need = min(slot.footage, clip.duration), room = max(0, clip.duration - need)
      let nth = placed[clip.id, default: 0], of = total[clip.id] ?? 1
      placed[clip.id] = nth + 1
      // without anything better: its part in the middle; one of several, in the middle of its own share of the clip
      let share = clip.duration / Double(of)
      let fallback = min(room, max(0, share * (Double(nth) + 0.5) - need / 2))
      guard room > 0.05 else { return Moment(slot: slot.number, id: clip.id, start: 0, fromAnalysis: false) }
      let used = taken[clip.id] ?? []
      let best = clip.analysis.flatMap { Self.best(in: $0, need: need, room: room, near: fallback, used: used, audible: slot.audible) }
      let start = TimelineCut.round(best ?? fallback)
      taken[clip.id, default: []].append(start...(start + need))
      return Moment(slot: slot.number, id: clip.id, start: start, fromAnalysis: best != nil)
    }
  }

  /// The start whose `need` seconds are worth the most, nil when the analysis has nothing to tell them apart by.
  /// A window scores by what's seen in it (sharp moments, moments with people), by the share of it with a face in
  /// frame, and, where the slot's own sound is heard, by starting on a pause rather than mid-word; footage another slot
  /// of this clip already shows counts against it, and of two as good the one nearer `near` wins.
  static func best(in a: ClipAnalysis, need: Double, room: Double, near: Double, used: [ClosedRange<Double>], audible: Bool) -> Double? {
    let moments = a.moments ?? [], faces = a.faces?.samples ?? [], chunks = a.pauses?.chunks ?? []
    guard !moments.isEmpty || !faces.isEmpty || (audible && !chunks.isEmpty) else { return nil }
    // where a window may start: every step along the clip, each moment's start and best frame, each pause's end
    let step = max(0.1, room / 80)
    var starts = Array(stride(from: 0.0, through: room, by: step))
    starts += moments.flatMap { [$0.a, $0.best - need / 2] } + (audible ? chunks.map(\.a) : [])
    starts.append(near)
    let candidates = Set(starts.map { TimelineCut.round(min(room, max(0, $0))) })
    func overlap(_ x0: Double, _ x1: Double, _ y0: Double, _ y1: Double) -> Double { max(0, min(x1, y1) - max(x0, y0)) }
    func score(_ s: Double) -> Double {
      let e = s + need
      var v = 0.0
      for m in moments {
        // (a moment is a stretch that shows one thing; one with no length is a single frame)
        let span = max(m.b - m.a, 0.25), shown = overlap(s, e, m.a, m.a + span) / need
        v += shown * (0.4 + 0.6 * max(0, min(1, m.sharpness))) * (1 + 0.5 * Double(min(m.faces, 2)))
        if m.best >= s, m.best <= e { v += 0.1 * max(0, min(1, m.sharpness)) }
      }
      if !faces.isEmpty {
        let inside = faces.filter { $0.t >= s && $0.t <= e }
        if !inside.isEmpty { v += 0.6 * Double(inside.filter { $0.w != nil }.count) / Double(inside.count) }
      }
      if audible, !chunks.isEmpty {
        v += 0.4 * chunks.reduce(0) { $0 + overlap(s, e, $1.a, $1.b) } / need
        // starting inside a stretch of speech, more than a moment after it began, cuts a word
        if chunks.contains(where: { s > $0.a + 0.15 && s < $0.b - 0.05 }) { v -= 0.5 }
      }
      for u in used { v -= 2 * overlap(s, e, u.lowerBound, u.upperBound) / need }
      return v
    }
    let scored = candidates.map { (start: $0, score: score($0)) }
    guard let top = scored.map(\.score).max(), let low = scored.map(\.score).min(), top - low > 1e-6 else { return nil }
    return scored.filter { $0.score >= top - 1e-6 }.min { abs($0.start - near) < abs($1.start - near) }?.start
  }
}
