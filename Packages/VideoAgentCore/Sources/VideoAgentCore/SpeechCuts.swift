// Where a clip's speech can be cut: its words, the pause map's chunks and dips, and the sound level. The timeline
// editor moves a split or a trimmed edge that lands inside a word to the nearest of these within 0.3 s (snap).
import Foundation

public struct SpeechCuts: Sendable {
  static let padIn = 0.04, padOut = 0.06     // before speech, after speech
  /// How far a cut inside a word moves to reach a pause; further than this it stays.
  public static let reach = 0.3

  public let duration: Double
  let words: [Word]
  let chunkOf: [Int]                          // -1: no pause map
  let chunks: [SpeechChunk]
  let dips: [Dip]
  let threshold: Float
  let envelope: Envelope?

  public init(duration: Double, words: [Word], pauses: PauseMap?, envelope: Envelope?) {
    self.duration = duration
    let ws = words.sorted { $0.a < $1.a }, ch = pauses?.chunks ?? []
    self.words = ws; chunks = ch; dips = pauses?.dips ?? []; threshold = pauses?.thresholdDb ?? -50; self.envelope = envelope
    chunkOf = ws.map { Self.chunk(for: $0, in: ch) }
  }

  /// A clip's speech from its analysis; nil when it has no words (a photo, music, no one talking).
  public init?(_ a: ClipAnalysis) {
    guard let words = a.transcript?.words, !words.isEmpty else { return nil }
    self.init(duration: a.duration, words: words, pauses: a.pauses, envelope: a.envelope)
  }

  /// The chunk a word is heard in: the one holding its middle, or (its times drifted) the nearest.
  static func chunk(for w: Word, in ch: [SpeechChunk]) -> Int {
    guard !ch.isEmpty else { return -1 }
    let m = (w.a + w.b) / 2
    if let i = ch.firstIndex(where: { m >= $0.a - 0.05 && m <= $0.b + 0.05 }) { return i }
    var best = 0, d = Double.infinity
    for (i, c) in ch.enumerated() { let e = m < c.a ? c.a - m : m - c.b; if e < d { d = e; best = i } }
    return best
  }

  /// Where word i is heard: its times kept inside its chunk (word times drift; chunks come from the sound).
  func span(_ i: Int) -> (a: Double, b: Double) {
    let w = words[i], c = chunkOf[i]
    guard c >= 0 else { return (w.a, w.b) }
    let lo = chunks[c].a, hi = chunks[c].b
    var a = min(max(w.a, lo), hi), b = min(max(w.b, lo), hi)
    if b - a < 0.02 { let m = min(max((w.a + w.b) / 2, lo + 0.01), hi - 0.01); a = max(lo, m - 0.01); b = min(hi, m + 0.01) }
    return (a, b)
  }
  func mid(_ i: Int) -> Double { let s = span(i); return (s.a + s.b) / 2 }

  /// A cut between word i and the next (i = -1: before the first word; the last word: after it). `end` is where the
  /// speech before stops (60 ms after it), `start` where the speech after picks up (40 ms before it). Between chunks
  /// that's the pause; inside one, the deepest dip between the words, else the quietest moment (`safe` false when
  /// even that is speech: the cut may clip a word).
  struct Cut { var end: Double; var start: Double; var safe: Bool }
  func cut(after i: Int) -> Cut {
    let n = words.count
    if i < 0 { return Cut(end: 0, start: speechStart(0), safe: true) }
    if i >= n - 1 { return Cut(end: speechEnd(n - 1), start: duration, safe: true) }
    let ci = chunkOf[i], cj = chunkOf[i + 1]
    if ci >= 0, cj > ci {
      return Cut(end: min(chunks[ci].b + Self.padOut, chunks[ci + 1].a), start: max(chunks[cj].a - Self.padIn, chunks[cj - 1].b), safe: true)
    }
    let lo = mid(i), hi = mid(i + 1)
    if let d = dips.filter({ $0.t > lo && $0.t < hi }).min(by: { $0.db < $1.db }) { return Cut(end: d.t, start: d.t, safe: true) }
    if let q = quietest(lo, hi) { return Cut(end: q.t, start: q.t, safe: q.db <= threshold) }
    let t = (lo + hi) / 2
    return Cut(end: t, start: t, safe: false)
  }
  private func speechStart(_ i: Int) -> Double {
    let c = chunkOf[i]
    guard c >= 0 else { return max(0, words[i].a - Self.padIn) }
    return max(0, chunks[c].a - Self.padIn, c > 0 ? chunks[c - 1].b : 0)
  }
  private func speechEnd(_ i: Int) -> Double {
    let c = chunkOf[i]
    guard c >= 0 else { return min(duration, words[i].b + Self.padOut) }
    return min(duration, chunks[c].b + Self.padOut, c + 1 < chunks.count ? chunks[c + 1].a : duration)
  }

  /// The quietest moment between two times, from the clip's sound level.
  func quietest(_ lo: Double, _ hi: Double) -> (t: Double, db: Float)? {
    guard let e = envelope, e.hop > 0, !e.db.isEmpty, hi > lo else { return nil }
    let i0 = max(0, Int((lo / e.hop).rounded(.up))), i1 = min(e.db.count - 1, Int((hi / e.hop).rounded(.down)))
    guard i0 <= i1 else { return nil }
    var best = i0
    for k in i0...i1 where e.db[k] < e.db[best] { best = k }
    return (Double(best) * e.hop, e.db[best])
  }

  /// A cut at t lands inside speech, away from a pause or a dip: it may clip a word.
  func clipsWord(at t: Double) -> Bool {
    guard t > 0.05, t < duration - 0.05, chunks.contains(where: { t > $0.a + 0.03 && t < $0.b - 0.03 }) else { return false }
    if dips.contains(where: { abs($0.t - t) <= 0.04 }) { return false }
    if let e = envelope, e.hop > 0, !e.db.isEmpty {
      let k = min(max(Int((t / e.hop).rounded()), 0), e.db.count - 1)
      if e.db[max(0, k - 2)...min(e.db.count - 1, k + 2)].min()! <= threshold { return false }
    }
    return true
  }

  /// Which side of a cut a time is: a piece's start (speech after it), its end (speech before it), or a split (the
  /// two halves play on from each other, so either side of the pause will do).
  public enum Edge: Sendable { case start, end, split }

  /// A cut at t falls inside a word: by the word's times (more than 40 ms into it), or by
  /// the sound (clipsWord).
  public func inWord(_ t: Double) -> Bool {
    words.contains { t > $0.a + 0.04 && t < $0.b - 0.04 } || clipsWord(at: t)
  }

  /// Where a cut at source time t inside a word goes: the nearest clean cut point (a pause, 40 ms before the speech
  /// after it or 60 ms after the speech before it; a dip inside a sentence) within `reach` and `within` (where the
  /// piece can be cut). Nil when t isn't inside a word, or nothing clean is that near.
  public func snap(_ t: Double, edge: Edge, reach: Double = Self.reach, within: ClosedRange<Double> = -.infinity ... .infinity) -> Double? {
    guard inWord(t) else { return nil }
    var best: Double?
    for i in -1..<words.count {
      let c = cut(after: i)
      guard c.safe else { continue }
      let options = edge == .start ? [c.start] : edge == .end ? [c.end] : [c.end, c.start]
      for x in options where x >= 0 && x <= duration && within.contains(x) && abs(x - t) <= reach
                             && abs(x - t) < abs((best ?? .infinity) - t) && !inWord(x) {
        best = x
      }
    }
    return best
  }
}
