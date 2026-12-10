// Loudness (ITU-R BS.1770 / EBU R128 integrated, as ffmpeg's ebur128 reports it) and a look-ahead peak limiter.
import Foundation
import Accelerate

public enum Loudness {
  /// Integrated loudness in LUFS of 48 kHz audio; `channels` are summed with weight 1 (L, R).
  public static func integrated(_ channels: [[Float]], sampleRate: Double = 48_000) -> Double {
    guard let n = channels.first?.count, n > 0 else { return -70 }
    // K-weighting at 48 kHz: high shelf, then the RLB high-pass
    let k = channels.map { biquad(biquad($0, b: [1.53512485958697, -2.69169618940638, 1.19839281085285], a: [-1.69065929318241, 0.73248077421585]),
                                   b: [1, -2, 1], a: [-1.99004745483398, 0.99007225036621]) }
    let block = Int(0.4 * sampleRate), step = Int(0.1 * sampleRate)
    guard n >= block else { return -70 }
    var powers: [Double] = []
    var i = 0
    while i + block <= n {
      var z = 0.0
      for ch in k { var s = 0.0; for j in i..<(i + block) { let v = Double(ch[j]); s += v * v }; z += s / Double(block) }
      powers.append(z)
      i += step
    }
    let lufs = { (z: Double) in -0.691 + 10 * log10(max(z, 1e-12)) }
    let abs = powers.filter { lufs($0) > -70 }
    guard !abs.isEmpty else { return -70 }
    let rel = lufs(abs.reduce(0, +) / Double(abs.count)) - 10
    let gated = abs.filter { lufs($0) > rel }
    return lufs(gated.reduce(0, +) / Double(max(gated.count, 1)))
  }

  static func biquad(_ x: [Float], b: [Double], a: [Double]) -> [Float] {
    var y = [Float](repeating: 0, count: x.count)
    var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
    for i in x.indices {
      let xi = Double(x[i])
      let yi = b[0] * xi + b[1] * x1 + b[2] * x2 - a[0] * y1 - a[1] * y2
      x2 = x1; x1 = xi; y2 = y1; y1 = yi
      y[i] = Float(yi)
    }
    return y
  }

  /// Offline look-ahead limiter: gain drops ahead of any peak above `ceiling` (attack = look-ahead) and recovers
  /// exponentially (release). Returns the processed signal and the share of 20 ms blocks it reduced by more than
  /// 1 dB.
  public static func limit(_ x: [Float], ceiling: Float, sampleRate: Double = 48_000, attackMs: Double = 1, releaseMs: Double = 60) -> ([Float], Double) {
    let look = max(1, Int(attackMs / 1000 * sampleRate))
    let rel = Float(exp(-1 / (releaseMs / 1000 * sampleRate)))
    let need = x.map { v -> Float in let a = abs(v); return a > ceiling ? ceiling / a : 1 }
    // sliding minimum of the required gain over the next `look` samples (monotonic deque)
    var env = [Float](repeating: 1, count: x.count)
    var dq: [Int] = [], head = 0
    for i in stride(from: x.count - 1, through: 0, by: -1) {
      while dq.count > head, need[dq.last!] >= need[i] { dq.removeLast() }
      dq.append(i)
      while dq[head] > i + look { head += 1 }
      env[i] = need[dq[head]]
      if head > 4096 { dq.removeFirst(head); head = 0 }
    }
    var out = x, g: Float = 1
    let block = Int(0.02 * sampleRate), oneDb = Float(pow(10, -1.0 / 20))
    var blocks = 0, dented = 0, blockMin: Float = 1
    for i in x.indices {
      g = env[i] < g ? env[i] : min(env[i], 1 - (1 - g) * rel)
      out[i] = x[i] * g
      blockMin = min(blockMin, g)
      if (i + 1) % block == 0 { blocks += 1; if blockMin < oneDb { dented += 1 }; blockMin = 1 }
    }
    return (out, Double(dented) / Double(max(blocks, 1)))
  }

  /// `limit` on two channels at once, linked: one gain for both, from the louder of the two at each moment, so a peak on
  /// one side turns both down together and the picture between them stays where it is. Two channels alike come out as
  /// `limit` makes one (to a rounding, where it turns them down).
  public static func limitStereo(_ l: [Float], _ r: [Float], ceiling: Float, sampleRate: Double = 48_000) -> ([Float], [Float], Double) {
    let n = min(l.count, r.count)
    let key = (0..<n).map { max(abs(l[$0]), abs(r[$0])) }
    let (keyed, touched) = limit(key, ceiling: ceiling, sampleRate: sampleRate)
    var outL = Array(l[..<n]), outR = Array(r[..<n])
    for i in 0..<n where keyed[i] != key[i] {
      let g = keyed[i] / key[i]
      outL[i] = l[i] * g; outR[i] = r[i] * g
    }
    return (outL, outR, touched)
  }

  // MARK: a loudness for the whole mix (audio.loudness)

  /// What `level` made: the sound, what it measures (integrated LUFS, true peak dBTP), the one gain it took (dB) and the
  /// share of 20 ms blocks the true-peak limiter turned down by more than 1 dB (0: it wasn't needed).
  public struct Levelled: Sendable {
    public var left: [Float]
    public var right: [Float]
    public var lufs: Double
    public var truePeak: Double
    public var gainDb: Double
    public var limiterTouched: Double
  }

  /// The finished mix brought to `target` LUFS by one gain, with a true-peak limiter only where that gain would take a
  /// peak past `truePeak` dBTP (audio.loudness). The levels between its sounds stay as they are: it's the one gain on all
  /// of it. A limited mix measures a little under the gain's loudness, so the gain is worked out again from what it
  /// measures (a few passes at most) until it lands within a twentieth of a LU. `right` nil: one channel heard on both
  /// sides (measured as both, as VoiceBuilder measures a mono mix), and `right` comes back the same as `left`.
  /// Silence (under the -70 LUFS gate) comes back as it is.
  public static func level(_ left: [Float], _ right: [Float]?, target: Double, truePeak ceilingDb: Double, sampleRate: Double = 48_000) -> Levelled {
    let stereo = right != nil
    let n = stereo ? min(left.count, right!.count) : left.count
    let l0 = stereo ? Array(left[..<n]) : left, r0 = stereo ? Array(right![..<n]) : left
    let start = integrated([l0, r0], sampleRate: sampleRate)
    guard start > -70, n > 0 else {
      return Levelled(left: l0, right: r0, lufs: start, truePeak: truePeak(stereo ? [l0, r0] : [l0]), gainDb: 0, limiterTouched: 0)
    }
    let clampGain = { (db: Double) in min(max(db, -40), 40) }
    // (a hair under the ceiling: the interpolation is close to BS.1770's, not exactly it)
    let ceiling = Float(pow(10, (ceilingDb - 0.05) / 20))
    var gainDb = clampGain(target - start)
    var out = Levelled(left: l0, right: r0, lufs: start, truePeak: 0, gainDb: 0, limiterTouched: 0)
    for pass in 0..<4 {
      var g = Float(pow(10, gainDb / 20))
      var L = [Float](repeating: 0, count: n)
      vDSP_vsmul(l0, 1, &g, &L, 1, vDSP_Length(n))
      var R = L
      if stereo { vDSP_vsmul(r0, 1, &g, &R, 1, vDSP_Length(n)) }
      var touched = 0.0
      let key = stereo ? zip(peakKey(L), peakKey(R)).map { max($0, $1) } : peakKey(L)
      if (key.max() ?? 0) > ceiling { touched = limitBy(key, ceiling: ceiling, &L, &R, stereo: stereo, sampleRate: sampleRate) }
      let lufs = integrated([L, R], sampleRate: sampleRate)
      out = Levelled(left: L, right: R, lufs: lufs, truePeak: 0, gainDb: gainDb, limiterTouched: touched)
      let miss = target - lufs
      if abs(miss) < 0.05 || pass == 3 { break }
      gainDb = clampGain(gainDb + miss)
    }
    // the limiter's gain moving between two samples can leave a hair over between them: once more, just under
    var tp = truePeak(stereo ? [out.left, out.right] : [out.left])
    if tp > ceilingDb {
      let tighter = ceiling * Float(pow(10, (ceilingDb - tp) / 20))
      let key = stereo ? zip(peakKey(out.left), peakKey(out.right)).map { max($0, $1) } : peakKey(out.left)
      let more = limitBy(key, ceiling: tighter, &out.left, &out.right, stereo: stereo, sampleRate: sampleRate)
      out.limiterTouched = max(out.limiterTouched, more)
      out.lufs = integrated([out.left, out.right], sampleRate: sampleRate)
      tp = truePeak(stereo ? [out.left, out.right] : [out.left])
    }
    out.truePeak = tp
    if !stereo { out.right = out.left }
    return out
  }

  /// `limit` driven by `key` (each sample's true peak, both sides' louder), its gain put on both channels.
  private static func limitBy(_ key: [Float], ceiling: Float, _ L: inout [Float], _ R: inout [Float], stereo: Bool, sampleRate: Double) -> Double {
    let (keyed, touched) = limit(key, ceiling: ceiling, sampleRate: sampleRate)
    for i in 0..<min(key.count, L.count) where keyed[i] != key[i] && key[i] > 0 {
      let g = keyed[i] / key[i]
      L[i] *= g
      if stereo { R[i] *= g }
    }
    if !stereo { R = L }
    return touched
  }

  /// True peak in dBTP (BS.1770-4 Annex 2): the loudest of the samples and of the signal between them, read at four
  /// times the rate. -inf for silence.
  public static func truePeak(_ channels: [[Float]]) -> Double {
    var top: Float = 0
    for ch in channels where !ch.isEmpty { top = max(top, peakKey(ch).max() ?? 0) }
    return top > 0 ? 20 * log10(Double(top)) : -.infinity
  }

  /// Each sample's own level and the highest the signal reaches on either side of it (a quarter, half and three quarters
  /// of the way to its neighbours, by a 16-tap windowed sinc a phase): what a true-peak meter reads around it.
  static func peakKey(_ x: [Float]) -> [Float] {
    let n = x.count
    guard n > 0 else { return [] }
    var key = [Float](repeating: 0, count: n)
    vDSP_vabs(x, 1, &key, 1, vDSP_Length(n))
    let taps = 16, before = taps / 2 - 1
    var padded = [Float](repeating: 0, count: n + taps - 1)
    padded.replaceSubrange(before..<(before + n), with: x)
    var between = [Float](repeating: 0, count: n)
    for kernel in interpolationKernels {
      vDSP_conv(padded, 1, kernel, 1, &between, 1, vDSP_Length(n), vDSP_Length(taps))
      // (between sample i and i + 1: both of theirs)
      for i in 0..<n {
        let v = abs(between[i])
        if v > key[i] { key[i] = v }
        if i + 1 < n, v > key[i + 1] { key[i + 1] = v }
      }
    }
    return key
  }

  /// The three in-between phases' filters (a quarter, a half, three quarters of a sample on), each summing to one.
  static let interpolationKernels: [[Float]] = [0.25, 0.5, 0.75].map { phase in
    let taps = 16, before = Double(taps / 2 - 1)
    let raw = (0..<taps).map { j -> Double in
      let t = Double(j) - before - phase
      let sinc = t == 0 ? 1 : sin(Double.pi * t) / (Double.pi * t)
      let window = 0.5 * (1 + cos(Double.pi * t / (Double(taps) / 2 + 0.5)))
      return sinc * window
    }
    let sum = raw.reduce(0, +)
    return raw.map { Float($0 / sum) }
  }
}
