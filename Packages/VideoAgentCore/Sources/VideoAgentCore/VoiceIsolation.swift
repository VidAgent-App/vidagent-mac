import Accelerate
import Foundation

/// Isolate voice: Keep voice is the clip's sound through the voice cleaner (VoiceEnhancer) at full strength; Remove
/// voice is what the cleaner takes out, the sound with the voice taken away. Both come from one pass of the cleaner, so
/// the two always add back up to the original.
public enum VoiceIsolation {
  /// Remove voice by plain subtraction: the original minus the cleaned voice (the cleaner's output is already delay-
  /// compensated and the same length).
  public static func subtract(original: [Float], voice: [Float]) throws -> [Float] {
    guard original.count == voice.count else { throw VoiceEnhanceError.mismatchedSamples }
    return vDSP.subtract(original, voice)
  }

  /// How Remove voice's mask is made (`removeVoice`).
  public struct Mask: Sendable, Equatable {
    /// The share of the voice's power also taken from the remainder (what the cleaner tends to leave of the voice in it).
    public var amount: Float
    /// The least of the remainder's power any slice keeps, so the background never drops out completely.
    public var floor: Float
    public init(amount: Float, floor: Float) { self.amount = amount; self.floor = floor }
    /// What the app uses.
    public static let app = Mask(amount: 0.2, floor: 0.003)
  }

  /// Remove voice: subtraction, then a mask on what's left, so where the voice is loud a share of its power comes out of
  /// the remainder too. Worked a short slice at a time and added straight into the result, so the only memory it needs
  /// beyond its input is the result itself, however long the video.
  public static func removeVoice(original: [Float], voice: [Float], mask: Mask = .app) throws -> [Float] {
    guard original.count == voice.count else { throw VoiceEnhanceError.mismatchedSamples }
    guard !original.isEmpty else { return [] }
    return STFT().filter(original, minus: voice) { r, v in
      for k in r.re.indices {
        let pr = r.re[k] * r.re[k] + r.im[k] * r.im[k]
        guard pr > 1e-12 else { r.re[k] = 0; r.im[k] = 0; continue }
        let pv = v.re[k] * v.re[k] + v.im[k] * v.im[k]
        let g = sqrt(max(mask.floor, (pr - mask.amount * pv) / pr))
        r.re[k] *= g; r.im[k] *= g
      }
    }
  }
}

/// How a source's sound is cleaned before it's mixed: the one reading of the edit's `audio.voiceEnhance` and
/// `audio.removeVoice`, shared by the timeline (TimelineCut), the preview's cache (CleanVoice) and the render (VoiceBuilder).
public enum VoiceCleaning: Hashable, Sendable {
  /// The voice cleaned at a strength 0...1: Reduce noise (0.75), Enhance voice's slider, Keep voice (1).
  case enhance(Double)
  /// Isolate voice › Remove voice: the voice taken out, the rest kept.
  case removeVoice

  /// Remove voice wins over a strength for the same source; a strength outside (0, 1] is none.
  public static func of(_ clip: String, voiceEnhance: [String: Double], removeVoice: Set<String>) -> VoiceCleaning? {
    if removeVoice.contains(clip) { return .removeVoice }
    guard let s = voiceEnhance[clip], s.isFinite, s > 0 else { return nil }
    return .enhance(min(1, s))
  }

  /// Names a cleaned file: the mode as well as the strength, and the mask's version for Remove voice.
  public var key: String {
    switch self {
    case .enhance(let s): "\(Int((s * 100).rounded()))"
    case .removeVoice: "remove-v1"
    }
  }

  /// Keep voice or Remove voice (Isolate voice's two choices), as against a weaker cleaning.
  public var isolates: Bool {
    switch self {
    case .enhance(let s): s >= TimelineCut.keepVoice - 0.005
    case .removeVoice: true
    }
  }

  /// The source's samples cleaned this way (48 kHz mono), from one pass of the cleaner.
  public func apply(to original: [Float], enhancer: VoiceEnhancer = .shared, progress: (@Sendable (Double) -> Void)? = nil) async throws -> [Float] {
    guard !original.isEmpty else { return original }
    let enhanced = try await enhancer.enhance(original, progress: progress)
    switch self {
    case .enhance(let s): return try VoiceEnhanceMix.blend(original: original, enhanced: enhanced, strength: s)
    case .removeVoice: return try VoiceIsolation.removeVoice(original: original, voice: enhanced)
    }
  }
}

/// A short-time Fourier transform with a square-root Hann window at 75% overlap (perfect reconstruction).
struct STFT {
  let size = 2048, hop = 512
  private let window: [Float]
  private let setup: vDSP.FFT<DSPSplitComplex>

  init() {
    window = (0..<size).map { sqrt(0.5 - 0.5 * cos(2 * Float.pi * Float($0) / Float(2048))) }
    setup = vDSP.FFT(log2n: 11, radix: .radix2, ofType: DSPSplitComplex.self)!
  }

  /// One frame's bins (the packed real FFT: bin 0's imaginary part holds Nyquist).
  struct Bins { var re: [Float], im: [Float] }

  /// `a - b`, each frame's spectrum changed by `change` (given the frame of `a - b` to change and the frame of `b`), then
  /// put back together. Frame by frame: nothing but the result is kept, so memory doesn't grow with the frame count.
  /// With `change` leaving the spectrum alone it gives `a - b` back exactly (to rounding).
  func filter(_ a: [Float], minus b: [Float], change: (inout Bins, Bins) -> Void) -> [Float] {
    let half = size / 2, count = a.count
    let frames = (count + size) / hop + 1
    var out = [Float](repeating: 0, count: count)
    var bufA = [Float](repeating: 0, count: size), bufB = bufA
    var r = Bins(re: [Float](repeating: 0, count: half), im: [Float](repeating: 0, count: half)), v = r
    var outR = [Float](repeating: 0, count: half), outI = outR, inR = outR, inI = outR
    // the packed real FFT scales by 2 each way, the inverse by `size`; the windows overlap-add to 2
    let scale = 1 / Float(4 * size)
    func fft(_ buf: [Float], into bins: inout Bins) {
      for i in 0..<half { inR[i] = buf[2 * i]; inI[i] = buf[2 * i + 1] }
      inR.withUnsafeMutableBufferPointer { ir in inI.withUnsafeMutableBufferPointer { ii in
        bins.re.withUnsafeMutableBufferPointer { orr in bins.im.withUnsafeMutableBufferPointer { oi in
          let x = DSPSplitComplex(realp: ir.baseAddress!, imagp: ii.baseAddress!)
          var y = DSPSplitComplex(realp: orr.baseAddress!, imagp: oi.baseAddress!)
          setup.forward(input: x, output: &y)
        } }
      } }
    }
    for f in 0..<frames {
      let start = f * hop - size                         // padded so every sample is covered by four frames
      for i in 0..<size {
        let j = start + i
        if j >= 0 && j < count { bufB[i] = b[j] * window[i]; bufA[i] = (a[j] - b[j]) * window[i] } else { bufA[i] = 0; bufB[i] = 0 }
      }
      fft(bufA, into: &r)
      fft(bufB, into: &v)
      change(&r, v)
      r.re.withUnsafeMutableBufferPointer { ir in r.im.withUnsafeMutableBufferPointer { ii in
        outR.withUnsafeMutableBufferPointer { orr in outI.withUnsafeMutableBufferPointer { oi in
          let x = DSPSplitComplex(realp: ir.baseAddress!, imagp: ii.baseAddress!)
          var y = DSPSplitComplex(realp: orr.baseAddress!, imagp: oi.baseAddress!)
          setup.inverse(input: x, output: &y)
        } }
      } }
      for i in 0..<half {
        let j0 = start + 2 * i, j1 = j0 + 1
        if j0 >= 0 && j0 < count { out[j0] += outR[i] * window[2 * i] * scale }
        if j1 >= 0 && j1 < count { out[j1] += outI[i] * window[2 * i + 1] * scale }
      }
    }
    return out
  }
}
