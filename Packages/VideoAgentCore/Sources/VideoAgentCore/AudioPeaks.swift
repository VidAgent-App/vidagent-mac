// How loud a sound is along its length, to draw its waveform (an audio clip on the timeline): the loudest moment of
// each fiftieth of a second, as a share of the file's loudest. Read a block at a time at a low sample rate and kept as
// bytes, so a long song or video costs a few kilobytes.
import Foundation
import AVFoundation
import Accelerate

public struct AudioPeaks: Sendable, Equatable {
  /// How many steps a second, as read from a file.
  public static let perSecond = 50
  /// 0…255 for each step.
  public var values: [UInt8]
  /// How many steps make a second.
  public var rate: Int

  public init(values: [UInt8], rate: Int = AudioPeaks.perSecond) {
    self.values = values
    self.rate = rate
  }

  /// Fastest raw byte peak (`0…255`) between two times in the sound, avoiding generic slice overhead in hot waveform loops.
  public func maxByte(from a: Double, to b: Double) -> UInt8 {
    let n = values.count
    guard n > 0 else { return 0 }
    let r = Double(rate)
    let i = max(0, Int((a * r).rounded(.down)))
    let j = min(n, max(i + 1, Int((b * r).rounded(.up))))
    guard i < j else { return 0 }
    return values.withUnsafeBufferPointer { buf in
      var m: UInt8 = 0
      for k in i..<j {
        let v = buf[k]
        if v > m {
          m = v
          if m == 255 { break }
        }
      }
      return m
    }
  }

  /// The loudest moment between two times in the sound, 0…1.
  public func level(from a: Double, to b: Double) -> Double {
    Double(maxByte(from: a, to: b)) / 255
  }

  /// The peaks of the clip's main audio; empty when it has no sound.
  public static func read(_ asset: AVAsset, sampleRate: Double = 8_000) async throws -> AudioPeaks {
    guard let (reader, out) = try await AudioDecoder.monoReader(asset, sampleRate: sampleRate) else { return AudioPeaks(values: []) }
    let step = Int(sampleRate) / perSecond
    var loudest: [Float] = [], run = 0, peak: Float = 0
    while let sb = out.copyNextSampleBuffer() {
      if Task.isCancelled { reader.cancelReading(); throw CancellationError() }
      guard let bb = CMSampleBufferGetDataBuffer(sb) else { continue }
      let len = CMBlockBufferGetDataLength(bb), n = len / MemoryLayout<Float>.size
      var block = [Float](repeating: 0, count: n)
      block.withUnsafeMutableBytes { raw in _ = CMBlockBufferCopyDataBytes(bb, atOffset: 0, dataLength: len, destination: raw.baseAddress!) }
      for v in block {
        peak = max(peak, abs(v))
        run += 1
        if run == step { loudest.append(peak); run = 0; peak = 0 }
      }
    }
    if reader.status == .failed { throw reader.error ?? CocoaError(.fileReadUnknown) }
    if run > 0 { loudest.append(peak) }
    let top = loudest.max() ?? 0
    // a file of silence stays flat rather than being blown up
    guard top > 0.0001 else { return AudioPeaks(values: [UInt8](repeating: 0, count: loudest.count)) }
    return AudioPeaks(values: loudest.map { UInt8(min(255, ($0 / top * 255).rounded())) })
  }
}

/// True independent unnormalized Left/Right stereo peak envelopes (0…255 = 0.0…1.0 full scale)
/// for broadcast dBFS audio metering without auto-normalization or synthetic stereo shimmer.
public struct StereoMeterPeaks: Sendable, Equatable {
  public static let perSecond = 50
  public var left: [UInt8]
  public var right: [UInt8]
  public var rate: Int

  public init(left: [UInt8], right: [UInt8], rate: Int = StereoMeterPeaks.perSecond) {
    self.left = left
    self.right = right
    self.rate = max(1, rate)
  }

  /// Independent linear L/R peak amplitudes (`0...1.0`) across `[a, b]`, honoring `channelMode`.
  public func levels(from a: Double, to b: Double, channelMode: EditDocument.AudioChannelMode? = nil) -> (left: Double, right: Double) {
    let count = min(left.count, right.count)
    guard count > 0 else { return (0, 0) }
    let i = max(0, Int((a * Double(rate)).rounded(.down)))
    let j = min(count, max(i + 1, Int((b * Double(rate)).rounded(.up))))
    guard i < j else { return (0, 0) }
    let l = Double(left[i..<j].max() ?? 0) / 255.0
    let r = Double(right[i..<j].max() ?? 0) / 255.0
    switch channelMode {
    case .fillRightWithLeft: return (l, l)
    case .fillLeftWithRight: return (r, r)
    case .swap: return (r, l)
    case .mono:
      let m = (l + r) * 0.5
      return (m, m)
    case .none:
      return (l, r)
    }
  }

  /// Compact interleaved binary cache format (`[L0, R0, L1, R1, ...]`).
  public var serialized: Data {
    let n = min(left.count, right.count)
    var out = [UInt8](repeating: 0, count: n * 2)
    for idx in 0..<n {
      out[idx * 2] = left[idx]
      out[idx * 2 + 1] = right[idx]
    }
    return Data(out)
  }

  public init?(serialized data: Data, rate: Int = StereoMeterPeaks.perSecond) {
    guard data.count % 2 == 0 else { return nil }
    let n = data.count / 2
    var l = [UInt8](repeating: 0, count: n)
    var r = [UInt8](repeating: 0, count: n)
    data.withUnsafeBytes { raw in
      guard let bytes = raw.bindMemory(to: UInt8.self).baseAddress else { return }
      for idx in 0..<n {
        l[idx] = bytes[idx * 2]
        r[idx] = bytes[idx * 2 + 1]
      }
    }
    self.init(left: l, right: r, rate: rate)
  }

  /// Reads true unnormalized independent Left & Right channel peak envelopes from `asset`.
  /// Mono tracks duplicate identically onto both L and R; stereo tracks preserve independent L/R levels.
  public static func read(_ asset: AVAsset, sampleRate: Double = 16_000) async throws -> StereoMeterPeaks {
    let tracks = try await asset.loadTracks(withMediaType: .audio)
    var chosen: AVAssetTrack? = nil
    for t in tracks {
      let fds = try await t.load(.formatDescriptions)
      if fds.contains(where: { CMFormatDescriptionGetMediaSubType($0) == kAudioFormatMPEG4AAC }) { chosen = t; break }
    }
    guard let track = chosen ?? tracks.first else { return StereoMeterPeaks(left: [], right: []) }
    let reader = try AVAssetReader(asset: asset)
    let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
      AVFormatIDKey: kAudioFormatLinearPCM,
      AVSampleRateKey: sampleRate,
      AVNumberOfChannelsKey: 2,
      AVLinearPCMBitDepthKey: 32,
      AVLinearPCMIsFloatKey: true,
      AVLinearPCMIsNonInterleaved: false,
      AVLinearPCMIsBigEndianKey: false,
    ])
    out.alwaysCopiesSampleData = false
    reader.add(out)
    guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadUnknown) }

    let step = max(1, Int(sampleRate) / perSecond)
    var leftOut: [UInt8] = [], rightOut: [UInt8] = []
    var run = 0, peakL: Float = 0, peakR: Float = 0
    while let sb = out.copyNextSampleBuffer() {
      if Task.isCancelled { reader.cancelReading(); throw CancellationError() }
      guard let bb = CMSampleBufferGetDataBuffer(sb) else { continue }
      let len = CMBlockBufferGetDataLength(bb)
      let floats = len / MemoryLayout<Float>.size
      let frames = floats / 2
      guard frames > 0 else { continue }
      let copyBytes = frames * 2 * MemoryLayout<Float>.size
      var block = [Float](repeating: 0, count: frames * 2)
      block.withUnsafeMutableBytes { raw in
        _ = CMBlockBufferCopyDataBytes(bb, atOffset: 0, dataLength: copyBytes, destination: raw.baseAddress!)
      }
      for f in 0..<frames {
        peakL = max(peakL, abs(block[f * 2]))
        peakR = max(peakR, abs(block[f * 2 + 1]))
        run += 1
        if run == step {
          leftOut.append(UInt8(min(255, (peakL * 255.0).rounded())))
          rightOut.append(UInt8(min(255, (peakR * 255.0).rounded())))
          run = 0; peakL = 0; peakR = 0
        }
      }
    }
    if reader.status == .failed { throw reader.error ?? CocoaError(.fileReadUnknown) }
    if run > 0 {
      leftOut.append(UInt8(min(255, (peakL * 255.0).rounded())))
      rightOut.append(UInt8(min(255, (peakR * 255.0).rounded())))
    }
    return StereoMeterPeaks(left: leftOut, right: rightOut, rate: perSecond)
  }
}

/// Result of aligning a target audio envelope to a reference audio envelope via cross-correlation.
public struct AudioSyncResult: Equatable, Sendable {
  /// Shift in seconds to apply to the target clip so its audio aligns with the reference clip
  /// (i.e. `targetAlignedFrom = referenceFrom + lagSeconds`, matching `target(t - lag) ≈ reference(t)`).
  public let lagSeconds: Double
  /// Peak normalized cross-correlation confidence in `0...1` (higher = stronger match).
  public let confidence: Double

  public init(lagSeconds: Double, confidence: Double) {
    self.lagSeconds = lagSeconds
    self.confidence = confidence
  }
}

extension AudioPeaks {
  /// Estimates the timeline shift `lagSeconds` such that `target` placed at `referenceFrom + lagSeconds`
  /// aligns its waveform transients and speech envelope with `reference`.
  /// - Parameters:
  ///   - reference: Anchor audio peaks (e.g., external mic / shotgun WAV).
  ///   - target: Audio peaks of the clip to be aligned (e.g., camera A or camera B video audio).
  ///   - refWindow: Source-second range currently used on the reference track (defaults to full clip).
  ///   - targetWindow: Source-second range currently used on the target clip (defaults to full clip).
  ///   - maxLagSeconds: Maximum search shift in either direction.
  ///   - minConfidence: Minimum normalized correlation score required to accept a match.
  public static func estimateLag(
    reference: AudioPeaks,
    target: AudioPeaks,
    refWindow: ClosedRange<Double>? = nil,
    targetWindow: ClosedRange<Double>? = nil,
    maxLagSeconds: Double = 600,
    minConfidence: Double = 0.28
  ) -> AudioSyncResult? {
    let rate = max(1, min(reference.rate, target.rate))
    guard reference.rate == target.rate else { return nil }

    let logScale = log1p(30.0)
    func sliceFeature(_ peaks: AudioPeaks, window: ClosedRange<Double>?) -> [Double] {
      let lo = max(0, Int(((window?.lowerBound ?? 0) * Double(peaks.rate)).rounded(.down)))
      let hi = window.map { min(peaks.values.count, Int(($0.upperBound * Double(peaks.rate)).rounded(.up))) } ?? peaks.values.count
      guard hi - lo >= max(8, peaks.rate / 2) else { return [] }
      let count = hi - lo
      var feat = [Double](repeating: 0, count: count)
      var prevComp = 0.0
      // Log-compressed amplitude envelope (65%) + positive transient onset spikes (35%):
      // lifts speech behind loud clapboards so real multi-cam takes lock across the full dialogue while rejecting mismatched takes.
      peaks.values.withUnsafeBufferPointer { buf in
        for i in 0..<count {
          let raw = Double(buf[lo + i]) / 255.0
          let comp = log1p(30.0 * raw) / logScale
          let onset = i > 0 ? max(0, comp - prevComp) : 0
          prevComp = comp
          feat[i] = 0.65 * comp + 0.35 * min(1.0, onset * 2.5)
        }
      }
      return feat
    }

    let a = sliceFeature(reference, window: refWindow)
    let b = sliceFeature(target, window: targetWindow)
    guard !a.isEmpty, !b.isEmpty else { return nil }

    let na = a.count
    let nb = b.count

    // Reject nearly silent tracks.
    var energyA = 0.0
    var energyB = 0.0
    vDSP_svesqD(a, 1, &energyA, vDSP_Length(na))
    vDSP_svesqD(b, 1, &energyB, vDSP_Length(nb))
    guard energyA > 1e-4, energyB > 1e-4 else { return nil }

    // Shift `k`: sample `b[j]` aligns with `a[j + k]` (so target starts `k / rate` seconds after reference).
    let maxStep = min(Int((maxLagSeconds * Double(rate)).rounded()), max(na, nb) - 1)
    let shorter = min(na, nb)
    // Every lag that overlaps by a fifth is scored, as it was tuned: the ambiguity test below reads those edge scores.
    let minOverlap = max(8, shorter / 5)
    // But a short window (a rough-trimmed clip) is only placed where it sits at least half inside the other: a few
    // seconds of unrelated speech at an edge can correlate by chance. A minute or more keeps the fifth.
    let placeOverlap = max(minOverlap, shorter < rate * 60 ? shorter / 2 : shorter / 5)
    let loLag = max(-maxStep, -(nb - minOverlap))
    let hiLag = min(maxStep, na - minOverlap)
    guard loLag <= hiLag else { return nil }

    // Exact O(N log N) linear cross-correlation via Accelerate double-precision real FFT.
    // conv[m] = sum_{j=0..<nb} a[m - (nb - 1 - j)] * b[j] = sum_j a[j + (m - (nb - 1))] * b[j],
    // so dot(lag = k) == conv[k + (nb - 1)].
    let convLen = na + nb - 1
    var log2n: vDSP_Length = 1
    var nfft = 2
    while nfft < convLen {
      nfft <<= 1
      log2n += 1
    }
    let halfN = nfft / 2

    guard let fftSetup = vDSP_create_fftsetupD(log2n, FFTRadix(kFFTRadix2)) else { return nil }
    defer { vDSP_destroy_fftsetupD(fftSetup) }

    var aReal = [Double](repeating: 0, count: halfN)
    var aImag = [Double](repeating: 0, count: halfN)
    var bReal = [Double](repeating: 0, count: halfN)
    var bImag = [Double](repeating: 0, count: halfN)

    // Pack `a` into even/odd split complex
    for i in 0..<na {
      if (i & 1) == 0 { aReal[i >> 1] = a[i] } else { aImag[i >> 1] = a[i] }
    }
    // Pack reversed `b` into even/odd split complex
    for i in 0..<nb {
      let v = b[nb - 1 - i]
      if (i & 1) == 0 { bReal[i >> 1] = v } else { bImag[i >> 1] = v }
    }

    var conv = [Double](repeating: 0, count: nfft)
    aReal.withUnsafeMutableBufferPointer { ar in
      aImag.withUnsafeMutableBufferPointer { ai in
        bReal.withUnsafeMutableBufferPointer { br in
          bImag.withUnsafeMutableBufferPointer { bi in
            var splitA = DSPDoubleSplitComplex(realp: ar.baseAddress!, imagp: ai.baseAddress!)
            var splitB = DSPDoubleSplitComplex(realp: br.baseAddress!, imagp: bi.baseAddress!)
            vDSP_fft_zripD(fftSetup, &splitA, 1, log2n, FFTDirection(kFFTDirection_Forward))
            vDSP_fft_zripD(fftSetup, &splitB, 1, log2n, FFTDirection(kFFTDirection_Forward))

            // Multiply packed real-FFT spectra: index 0 holds real DC (realp[0]) and real Nyquist (imagp[0])
            let dc = ar[0] * br[0]
            let nyq = ai[0] * bi[0]
            ar[0] = dc
            ai[0] = nyq
            for k in 1..<halfN {
              let x = ar[k], y = ai[k], u = br[k], v = bi[k]
              ar[k] = x * u - y * v
              ai[k] = x * v + y * u
            }

            vDSP_fft_zripD(fftSetup, &splitA, 1, log2n, FFTDirection(kFFTDirection_Inverse))

            // Forward zripD scales by 2 (product scales by 4), inverse scales by N/2 * 2 -> total factor 4 * N
            let invScale = 1.0 / (4.0 * Double(nfft))
            for k in 0..<halfN {
              conv[k << 1] = ar[k] * invScale
              conv[(k << 1) | 1] = ai[k] * invScale
            }
          }
        }
      }
    }

    // Prefix sums for exact O(1) mean & variance per lag
    var pa = [Double](repeating: 0, count: na + 1)
    var pa2 = [Double](repeating: 0, count: na + 1)
    for i in 0..<na {
      let v = a[i]
      pa[i + 1] = pa[i] + v
      pa2[i + 1] = pa2[i] + v * v
    }
    var pb = [Double](repeating: 0, count: nb + 1)
    var pb2 = [Double](repeating: 0, count: nb + 1)
    for i in 0..<nb {
      let v = b[i]
      pb[i + 1] = pb[i] + v
      pb2[i + 1] = pb2[i] + v * v
    }

    // Evaluate EVERY lag step with zero coarse striding (never misses a sharp 20ms clapboard transient)
    let lagCount = hiLag - loLag + 1
    var scores = [Double](repeating: -1.0, count: lagCount)
    var bestLag = loLag
    var bestScore = -1.0
    for idx in 0..<lagCount {
      let lag = loLag + idx
      let startB = max(0, -lag)
      let endB = min(nb, na - lag)
      let n = endB - startB
      guard n >= minOverlap else { continue }
      let startA = startB + lag
      let endA = endB + lag
      let dn = Double(n)
      let sumA = pa[endA] - pa[startA]
      let sumA2 = pa2[endA] - pa2[startA]
      let sumB = pb[endB] - pb[startB]
      let sumB2 = pb2[endB] - pb2[startB]
      let dot = conv[lag + nb - 1]
      let num = dot - (sumA * sumB) / dn
      let varA = sumA2 - (sumA * sumA) / dn
      let varB = sumB2 - (sumB * sumB) / dn
      guard varA > 1e-7, varB > 1e-7 else { continue }
      let denom = (varA * varB).squareRoot()
      guard denom > 1e-7 else { continue }
      let s = min(1.0, max(-1.0, num / denom))
      scores[idx] = s
      if s > bestScore, n >= placeOverlap {
        bestScore = s
        bestLag = lag
      }
    }
    // nowhere it may be placed scored at all
    guard bestScore > -1 else { return nil }

    // Direct exact Pearson score at `lag` for final verification & parabolic sub-step refinement
    func exactScore(at lag: Int) -> Double {
      let startB = max(0, -lag)
      let endB = min(nb, na - lag)
      let n = endB - startB
      guard n >= minOverlap else { return -1 }
      var sumA = 0.0, sumB = 0.0
      for j in startB..<endB {
        sumA += a[j + lag]
        sumB += b[j]
      }
      let meanA = sumA / Double(n)
      let meanB = sumB / Double(n)
      var dot = 0.0, varA = 0.0, varB = 0.0
      for j in startB..<endB {
        let da = a[j + lag] - meanA
        let db = b[j] - meanB
        dot += da * db
        varA += da * da
        varB += db * db
      }
      guard varA > 1e-7, varB > 1e-7 else { return -1 }
      let denom = (varA * varB).squareRoot()
      guard denom > 1e-7 else { return -1 }
      return min(1.0, max(-1.0, dot / denom))
    }

    let verifiedBest = exactScore(at: bestLag)
    guard verifiedBest >= minConfidence else { return nil }

    // Reject ambiguous mismatched-take correlations where unrelated sidelobes (> 1s away) nearly tie a modest peak.
    if hiLag - loLag > rate * 2, verifiedBest < 0.62 {
      var secondPeak = -1.0
      for idx in 0..<lagCount {
        let lag = loLag + idx
        if abs(lag - bestLag) > rate {
          let s = scores[idx]
          if s > secondPeak { secondPeak = s }
        }
      }
      if secondPeak > 0, (verifiedBest - secondPeak < 0.18 || verifiedBest < secondPeak * 1.55) {
        return nil
      }
    }

    // Parabolic sub-step interpolation for sub-20ms accuracy (concave-down local maximum only).
    var refinedLag = Double(bestLag)
    if bestLag > loLag && bestLag < hiLag {
      let sL = exactScore(at: bestLag - 1)
      let sC = verifiedBest
      let sR = exactScore(at: bestLag + 1)
      let denom = sL - 2 * sC + sR
      if denom < -1e-9 {
        let delta = 0.5 * (sL - sR) / denom
        if delta.isFinite && abs(delta) <= 0.5 { refinedLag += delta }
      }
    }
    return AudioSyncResult(lagSeconds: refinedLag / Double(rate), confidence: min(1, max(0, verifiedBest)))
  }
}
