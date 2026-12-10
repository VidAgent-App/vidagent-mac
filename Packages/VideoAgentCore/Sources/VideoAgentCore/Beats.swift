// Beat grid of a music track (find_beats), so motion and sound effects can land on the beat. Made for produced
// music at a steady tempo (stock and library tracks): one tempo and one phase for the whole range, not a drifting
// live performance.
//   1. onset strength: spectral flux of a log spectrum (2048-sample frames, 256 hop at 22.05 kHz, ~11.6 ms)
//   2. tempo: autocorrelation of the onset strength over 60–200 BPM, weighted toward 120, doubled when a slow
//      guess has hits halfway between its beats, or kicks there in the low end (the octave guess)
//   3. grid: tempo and phase searched together for the beat comb that lands on the most onset strength
//   4. phase refined to the millisecond on the attacks themselves (energy rises), so a beat is where the hit starts
//   5. downbeats: of the 4 ways to group beats into bars, the one whose first beats carry the most low end (kicks)
import Foundation
import Accelerate

public struct BeatGrid: Codable, Sendable {
  public var bpm: Double
  public var interval: Double             // seconds per beat (60 / bpm, to the microsecond)
  public var firstBeat: Double            // the first beat at or after `from`
  public var firstDownbeat: Double        // the first bar's first beat
  public var beats: [Double]
  public var downbeats: [Double]
  public var musicStarts: Double          // where the sound first gets going
  public var confidence: Double           // 0–1: how much more the grid lands on hits than an off-beat grid would
  public var downbeatConfidence: Double   // 0–1: how clearly one beat of four is the bar's first
  public var accents: [[Double]]          // the strongest hits: [time, strength 0–1], loudest first
  public var offGrid: [[Double]]          // [from, to]: stretches where the beats don't land on the hits (a breakdown,
                                          // a tempo change, no drums)
  /// How hard each beat hits (the onset strength on it, 0–1 of the loudest beat's), one for each of `beats`; nil when not
  /// known. Beats' fourth stop keeps the strongest off-beats by it (BeatMarks.strongOffBeats). Not written out: find_beats
  /// returns the grid without it.
  public var strengths: [Double]? = nil

  enum CodingKeys: String, CodingKey {
    case bpm, interval, firstBeat, firstDownbeat, beats, downbeats, musicStarts, confidence, downbeatConfidence, accents, offGrid
  }

  /// Only the beats `keep` says yes to, their strengths with them.
  public func keeping(_ keep: (Double) -> Bool) -> BeatGrid {
    var g = self
    let s = strengths.flatMap { $0.count == beats.count ? $0 : nil }
    let kept = beats.indices.filter { keep(beats[$0]) }
    g.beats = kept.map { beats[$0] }
    g.strengths = s.map { s in kept.map { s[$0] } }
    return g
  }
}

public enum Beats {
  static let sr = 22_050.0, frame = 2048, hop = 256

  /// `tempoNear`: the tempo the prior centres on, and `tempos` the range searched (find_beats: 120, 60–200).
  public static func analyze(_ samples: [Float], sampleRate: Double, from: Double = 0, to: Double? = nil, beatsPerBar: Int = 4,
                             tempoNear: Double = 120, tempos: ClosedRange<Double> = 60...200) -> BeatGrid? {
    let x = sampleRate == sr ? samples : resample(samples, from: sampleRate, to: sr)
    let a = max(0, Int(from * sr)), b = min(x.count, Int((to ?? Double(x.count) / sr) * sr))
    guard b - a > Int(4 * sr) else { return nil }                    // under 4 s: too little to find a tempo
    let clip = a == 0 && b == x.count ? x : Array(x[a..<b])          // (the whole of it: no copy)
    let (flux, low) = onsetStrength(clip)
    let fps = sr / Double(hop)
    let env = normalized(flux), lowEnv = normalized(low)

    // tempo: autocorrelation weighted by a log-normal prior around `tempoNear` BPM (one octave wide)
    let minLag = Int(fps * 60 / tempos.upperBound), maxLag = Int(fps * 60 / tempos.lowerBound)
    guard env.count > maxLag * 2 else { return nil }
    var best = (lag: 0.0, score: -Double.infinity)
    var ac = [Double](repeating: 0, count: maxLag + 2)
    for lag in minLag...(maxLag + 1) {
      var s = 0.0
      for i in lag..<env.count { s += env[i] * env[i - lag] }
      ac[lag] = s / Double(env.count - lag)
    }
    for lag in minLag...maxLag {
      let bpm = 60 * fps / Double(lag)
      let w = exp(-0.5 * pow(log2(bpm / tempoNear), 2))
      let s = ac[lag] * w
      if s > best.score && ac[lag] >= ac[lag - 1] && ac[lag] >= ac[lag + 1] { best = (Double(lag), s) }
    }
    guard best.lag > 0 else { return nil }
    let l = Int(best.lag), den = ac[l - 1] - 2 * ac[l] + ac[l + 1]
    let lag = den < 0 ? best.lag + 0.5 * (ac[l - 1] - ac[l + 1]) / den : best.lag    // parabolic peak
    var coarse = 60 * fps / lag

    // grid: tempo (±2 %) and phase searched together on the onset strength
    func comb(_ period: Double, _ phase: Double, _ e: [Double]) -> Double {
      var s = 0.0, n = 0, p = phase
      while p < Double(e.count - 1) { let i = Int(p), f = p - Double(i); s += e[i] * (1 - f) + e[i + 1] * f; n += 1; p += period }
      return n > 0 ? s / Double(n) : 0
    }
    // half-time guess: a slow tempo whose in-between points hit as hard as a beat (a snare on 2 and 4 under a
    // kick on 1 and 3) is really twice as fast
    if coarse < 90 {
      let period = 60 * fps / coarse
      var on = (phase: 0.0, score: -Double.infinity), ph = 0.0
      while ph < period { let s = comb(period, ph, env); if s > on.score { on = (ph, s) }; ph += 0.25 }
      let half = (on.phase + period / 2).truncatingRemainder(dividingBy: period)
      let mid = comb(period, half, env)
      // Or four on the floor: a kick on every beat under a loud snare on 2 and 4, where the snare drowns the kick in
      // the full band but the low end alone hits halfway as hard as on the beat
      let lowOn = comb(period, on.phase, lowEnv), lowMid = comb(period, half, lowEnv)
      if mid > 0.35 * on.score || (lowMid > 0.2 && lowMid > 0.6 * lowOn) { coarse *= 2 }
    }
    var grid = (bpm: coarse, phase: 0.0, score: -Double.infinity)
    for step in -200...200 {
      let bpm = coarse * (1 + Double(step) * 0.0001), period = 60 * fps / bpm
      var ph = 0.0
      while ph < period { let s = comb(period, ph, env); if s > grid.score { grid = (bpm, ph, s) }; ph += 0.25 }
    }
    // tempos in produced music are almost always whole (or half) BPM: snap when that costs nothing
    let whole = (grid.bpm * 2).rounded() / 2
    if abs(whole - grid.bpm) < 0.15 {
      let period = 60 * fps / whole
      var g = (phase: 0.0, score: -Double.infinity), ph = 0.0
      while ph < period { let s = comb(period, ph, env); if s > g.score { g = (ph, s) }; ph += 0.25 }
      if g.score >= grid.score * 0.98 { grid = (whole, g.phase, g.score) }
    }
    let period = 60 * fps / grid.bpm, interval = 60 / grid.bpm
    // confidence: the grid against the same grid half a beat off
    let off = comb(period, (grid.phase + period / 2).truncatingRemainder(dividingBy: period), env)
    let confidence = max(0, min(1, (grid.score - off) / max(grid.score, 1e-9)))

    // phase to the millisecond on the attacks: frames are centred, so frame i is at i·hop
    let attack = attackStrength(clip)                                 // 1 ms resolution
    var t0 = grid.phase * Double(hop) / sr
    var bestShift = (shift: 0.0, score: -Double.infinity)
    for ms in -30...30 {
      let shift = Double(ms) / 1000
      var s = 0.0, t = t0 + shift
      while t < Double(attack.count) / 1000 - 0.001 { if t >= 0 { s += attack[Int(t * 1000)] }; t += interval }
      if s > bestShift.score { bestShift = (shift, s) }
    }
    t0 += bestShift.shift
    while t0 - interval >= 0 { t0 -= interval }
    if t0 < 0 { t0 += interval }
    var beats: [Double] = []
    var t = t0
    while t < Double(clip.count) / sr { beats.append(t); t += interval }

    // downbeats: low-end onset strength on each of the 4 groupings
    func lowAt(_ t: Double) -> Double {
      let i = Int((t * fps).rounded()); var m = 0.0
      for k in max(0, i - 2)...min(lowEnv.count - 1, i + 2) { m = max(m, lowEnv[k]) }
      return m
    }
    var scores = [Double](repeating: 0, count: beatsPerBar), counts = [Int](repeating: 0, count: beatsPerBar)
    for (k, bt) in beats.enumerated() { scores[k % beatsPerBar] += lowAt(bt) + 0.5 * env[min(env.count - 1, Int((bt * fps).rounded()))]; counts[k % beatsPerBar] += 1 }
    let mean = zip(scores, counts).map { $1 > 0 ? $0 / Double($1) : 0 }
    let order = mean.indices.sorted { mean[$0] > mean[$1] }
    let r = order[0]
    let dbConf = mean[r] > 0 ? max(0, min(1, (mean[r] - mean[order[1]]) / mean[r])) : 0

    // where the music gets going: the first frame above a tenth of the loud level
    let loud = env.sorted()[Int(Double(env.count) * 0.9)]
    let startFrame = env.firstIndex { $0 > loud * 0.1 } ?? 0
    // accents: the strongest onsets, at least a beat apart
    var accents: [[Double]] = []
    for i in env.indices.sorted(by: { env[$0] > env[$1] }) {
      let at = Double(i) / fps
      if accents.contains(where: { abs($0[0] - at) < interval * 0.9 }) { continue }
      accents.append([at, env[i]])
      if accents.count == 16 { break }
    }

    // where the grid doesn't hold: 8-beat blocks whose beats carry clearly less than the same block shifted to its
    // own best phase (or that have nothing on them at all)
    var offGrid: [[Double]] = []
    func envAt(_ t: Double) -> Double {
      let i = Int((t * fps).rounded())
      return (i - 1...i + 1).reduce(0.0) { $1 >= 0 && $1 < env.count ? max($0, env[$1]) : $0 }
    }
    let typical = env.reduce(0, +) / Double(env.count)
    for k in stride(from: 0, to: beats.count, by: 8) {
      let block = beats[k..<min(k + 8, beats.count)]
      guard block.count >= 4 else { continue }
      let on = block.reduce(0) { $0 + envAt($1) }
      let best = stride(from: 0.05, to: 1, by: 0.05).map { f in block.reduce(0) { $0 + envAt($1 + f * interval) } }.max() ?? 0
      guard on < best * 0.75 || on / Double(block.count) < typical * 0.5 else { continue }
      let a0 = block.first!, b0 = block.last! + interval
      if let last = offGrid.last, abs(last[1] - a0) < 0.01 { offGrid[offGrid.count - 1][1] = b0 } else { offGrid.append([a0, b0]) }
    }

    // how hard each beat hits: the onset strength within two frames (23 ms) of it, of the strongest beat's
    let hits = beats.map { bt -> Double in
      let i = Int((bt * fps).rounded())
      return (i - 2...i + 2).reduce(0.0) { $1 >= 0 && $1 < env.count ? max($0, env[$1]) : $0 }
    }
    let hardest = max(hits.max() ?? 0, 1e-9)

    let shift = Double(a) / sr
    let r3 = { (v: Double) in (v * 1000).rounded() / 1000 }
    let all = beats.map { r3($0 + shift) }
    let downs = stride(from: r, to: all.count, by: beatsPerBar).map { all[$0] }
    let peak = accents.map { $0[1] }.max() ?? 1
    return BeatGrid(bpm: (grid.bpm * 100).rounded() / 100, interval: (60 / ((grid.bpm * 100).rounded() / 100) * 1e6).rounded() / 1e6, firstBeat: all.first ?? r3(shift),
                    firstDownbeat: downs.first ?? all.first ?? r3(shift), beats: all, downbeats: downs,
                    musicStarts: r3(Double(startFrame) / fps + shift), confidence: (confidence * 100).rounded() / 100,
                    downbeatConfidence: (dbConf * 100).rounded() / 100,
                    accents: accents.map { [r3($0[0] + shift), (($0[1] / peak) * 100).rounded() / 100] },
                    offGrid: offGrid.map { $0.map { r3($0 + shift) } }, strengths: hits.map { ($0 / hardest * 100).rounded() / 100 })
  }

  /// Spectral flux (all bands up to 8 kHz) and low-band flux (under 150 Hz), one value per hop, frames centred.
  static func onsetStrength(_ x: [Float]) -> (flux: [Double], low: [Double]) {
    let n = frame, half = n / 2, log2n = vDSP_Length(11)
    guard let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else { return ([], []) }
    defer { vDSP_destroy_fftsetup(setup) }
    var window = [Float](repeating: 0, count: n)
    vDSP_hann_window(&window, vDSP_Length(n), Int32(vDSP_HANN_NORM))
    let padded = [Float](repeating: 0, count: half) + x + [Float](repeating: 0, count: half)
    let frames = max(0, (padded.count - n) / hop + 1)
    let top = Int(8000 / sr * Double(n)), lowTop = max(2, Int(150 / sr * Double(n)))
    var prev = [Float](repeating: 0, count: half), flux = [Double](repeating: 0, count: frames), low = flux
    var buf = [Float](repeating: 0, count: n), re = [Float](repeating: 0, count: half), im = re, mags = re
    for f in 0..<frames {
      padded.withUnsafeBufferPointer { p in vDSP_vmul(p.baseAddress! + f * hop, 1, window, 1, &buf, 1, vDSP_Length(n)) }
      re.withUnsafeMutableBufferPointer { rp in
        im.withUnsafeMutableBufferPointer { ip in
          var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
          buf.withUnsafeBufferPointer { b in
            b.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half)) }
          }
          vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
          split.imagp[0] = 0                                  // Nyquist packed here; not needed
          vDSP_zvabs(&split, 1, &mags, 1, vDSP_Length(half))
        }
      }
      var s = 0.0, sl = 0.0
      for k in 1..<top {
        let v = log1p(100 * mags[k] / Float(n))
        let d = Double(v - prev[k])
        if d > 0 { s += d; if k < lowTop { sl += d } }
        prev[k] = v
      }
      flux[f] = s; low[f] = sl
    }
    return (flux, low)
  }

  /// Attack strength at 1 ms steps: how fast the high-passed energy rises (log, positive part).
  static func attackStrength(_ x: [Float]) -> [Double] {
    let win = Int(sr * 0.006), step = sr / 1000
    let count = Int(Double(x.count) / step)
    var e = [Double](repeating: 0, count: count)
    var hp = [Float](repeating: 0, count: x.count)
    for i in 1..<x.count { hp[i] = x[i] - 0.97 * x[i - 1] }
    for j in 0..<count {
      let s = Int(Double(j) * step), end = min(x.count, s + win)
      guard end > s else { continue }
      var acc: Float = 0
      hp.withUnsafeBufferPointer { vDSP_svesq($0.baseAddress! + s, 1, &acc, vDSP_Length(end - s)) }
      e[j] = log(1e-9 + Double(acc) / Double(end - s))
    }
    // rise over the next 6 ms, measured at the start of the rise (the hit begins here)
    var out = [Double](repeating: 0, count: count)
    for j in 0..<max(0, count - 6) { out[j] = max(0, e[j + 6] - e[j]) }
    return out
  }

  /// Local mean removed (0.5 s), half-wave rectified, scaled to a 0–1-ish range.
  static func normalized(_ v: [Double]) -> [Double] {
    guard !v.isEmpty else { return v }
    let w = Int(0.25 * sr / Double(hop))
    var prefix = [Double](repeating: 0, count: v.count + 1)
    for i in v.indices { prefix[i + 1] = prefix[i] + v[i] }
    var out = v.indices.map { i -> Double in
      let a = max(0, i - w), b = min(v.count, i + w + 1)
      return max(0, v[i] - (prefix[b] - prefix[a]) / Double(b - a))
    }
    let top = out.sorted()[Int(Double(out.count - 1) * 0.99)]
    if top > 0 { out = out.map { min($0 / top, 1.5) } }
    return out
  }

  static func resample(_ x: [Float], from a: Double, to b: Double) -> [Float] {
    let n = Int(Double(x.count) * b / a), r = a / b
    return (0..<n).map { i in
      let p = Double(i) * r, k = Int(p), f = Float(p - Double(k))
      return k + 1 < x.count ? x[k] * (1 - f) + x[k + 1] * f : x[min(k, x.count - 1)]
    }
  }
}
