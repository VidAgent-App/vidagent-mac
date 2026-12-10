// Pause map: speech chunks split at real pauses, plus deep dips inside sentences. Speech recognisers' word times can
// drift by up to 2 s, so cut points come from the audio level, never from word times.
import Foundation

public enum PauseMapper {
  public static let window = 0.02          // seconds per level window (20 ms)
  public static let minPauseWindows = 9    // >= 0.18 s of quiet ends a chunk
  public static let minChunk = 0.15

  public static func map(_ levels: Levels) -> PauseMap {
    let hops = Int((window / Levels.hop).rounded())
    let e = levels.db(windowHops: hops)
    guard !e.isEmpty else { return PauseMap(floorDb: -120, thresholdDb: -50, minPause: 0.18, chunks: [], dips: []) }
    let floor = e.sorted()[e.count / 10]
    let thr = max(-50, floor + 9)
    let sp = e.map { $0 >= thr }
    var chunks: [SpeechChunk] = []
    var i = 0
    while i < sp.count {
      if !sp[i] { i += 1; continue }
      var j = i
      while j < sp.count {
        if sp[j] { j += 1; continue }
        var k = j
        while k < sp.count && !sp[k] { k += 1 }
        if k - j >= minPauseWindows || k >= sp.count { break }
        j = k
      }
      if Double(j - i) * window >= minChunk { chunks.append(SpeechChunk(a: r2(Double(i) * window), b: r2(Double(j) * window))) }
      i = j
    }
    let inside = dips(levels.envelope.db).filter { d in chunks.contains { d.t > $0.a && d.t < $0.b } }
    return PauseMap(floorDb: floor, thresholdDb: thr, minPause: Double(minPauseWindows) * window, chunks: chunks, dips: inside)
  }

  /// 10 ms local minima (lowest within ±3 hops) with at least 8 dB of level on both sides within 150 ms.
  public static func dips(_ e: [Float], from t0: Double = 0) -> [Dip] {
    guard e.count > 7 else { return [] }
    var out: [Dip] = []
    for i in 3..<(e.count - 3) {
      guard e[i] == e[(i - 3)...(i + 3)].min()! else { continue }
      let before = e[max(0, i - 15)..<i].max() ?? e[i], after = e[i..<min(e.count, i + 15)].max() ?? e[i]
      if before - e[i] > 8 && after - e[i] > 8 { out.append(Dip(t: r2(t0 + Double(i) * Levels.hop), db: e[i].rounded())) }
    }
    return out
  }

  static func r2(_ v: Double) -> Double { (v * 100).rounded() / 100 }
}
