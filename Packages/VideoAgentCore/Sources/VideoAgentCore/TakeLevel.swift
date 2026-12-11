// Loudness, measured and matched: a sound's integrated loudness (BS.1770), the volume that brings it to a target, and
// a remade take leveled to the take it was made from. A remade take comes back at its own loudness, which would change
// how loud the track is. So it is brought to the take's integrated loudness, with a look-ahead limiter holding its
// peaks under `ceiling`, so nothing clips.
//
// Both are measured as the render reads a track's sound, so the saved video and the preview have the remade take exactly
// as loud as the take. (A stereo take's mono reading is 3 dB hot; its loudness is brought back by
// AudioDecoder.stereoToOwnLevel, as the mix brings its samples back.) Everything streams in chunks, so a take of any
// length takes a few hundred kilobytes, not the whole take in memory several times over.
import Foundation
import AVFoundation

public enum TakeLevel {
  /// The true-peak ceiling the leveled take stays under, in dBTP.
  public static let ceiling = -1.0
  /// The limiter holds samples 0.5 dB under the ceiling: room for the peaks between samples and the AAC encoder's.
  static let sampleCeiling = Float(pow(10, (ceiling - 0.5) / 20))
  /// The most it raises or lowers a take, in dB.
  public static let most = 20.0
  /// Either side quieter than this (LUFS) isn't measured as speech: the take is left as it came.
  public static let quietest = -50.0
  /// A take this close to its take's loudness (dB) is left as it came, not encoded again for nothing.
  public static let closeEnough = 0.1
  static let sr = 48_000.0, chunk = 1 << 15

  /// What leveling did, in LUFS and dB.
  public struct Report: Sendable, Equatable {
    public var take: Double, before: Double, after: Double, gain: Double
  }

  /// Sound handed over chunk by chunk (48 kHz mono).
  typealias Source = (_ body: (UnsafeBufferPointer<Float>) throws -> Void) async throws -> Void

  // MARK: - Arrays (what the tests drive)

  /// `remade` (48 kHz mono) brought to `target` LUFS with its peaks under the ceiling; as it came (gain 0) when either
  /// side is too quiet to measure or it's already close enough.
  public static func matched(_ remade: [Float], to target: Double) async -> (samples: [Float], gain: Double) {
    let source = arraySource(remade)
    let now = (try? await measure(source)) ?? -70
    guard let first = firstGain(target: target, now: now) else { return (remade, 0) }
    var out: [Float] = []
    let gain = (try? await settle(target: target, first: first) { g in
      out = []; out.reserveCapacity(remade.count)
      return try await pass(source, gain: g) { out += $0 }
    }) ?? 0
    return gain == 0 ? (remade, 0) : (out, gain)
  }

  // MARK: - Files (what the app calls)

  /// Writes `remade` leveled to the take it was made from (`take`'s sound from `from`, `length` seconds) to `out`, an
  /// AAC m4a (48 kHz mono, as the remade take is mono). Nil, with nothing written, when there's nothing to do (either
  /// too quiet to measure, or already as loud as the take). Throws when either can't be read or `out` written.
  @discardableResult
  public static func write(_ remade: URL, like take: URL, from: Double, length: Double, to out: URL) async throws -> Report? {
    let range = CMTimeRange(start: CMTime(seconds: max(0, from), preferredTimescale: 48_000), duration: CMTime(seconds: max(0.1, length), preferredTimescale: 48_000))
    let own = Double(AudioDecoder.stereoToOwnLevel(await AudioDecoder.channelCount(AVURLAsset(url: take))))
    let target = try await measure(fileSource(take, range: range)) + 20 * log10(own)
    let source = fileSource(remade, range: nil), before = try await measure(source)
    guard let first = firstGain(target: target, now: before) else { return nil }
    guard let pcm = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sr, channels: 1, interleaved: false) else { throw CocoaError(.fileWriteUnknown) }
    let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sr, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 160_000]
    var after = before
    do {
      // each pass writes the file afresh (usually one does it; a second when the limiter took some of the gain back)
      let gain = try await settle(target: target, first: first) { g in
        try? FileManager.default.removeItem(at: out)
        let file = try AVAudioFile(forWriting: out, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        after = try await pass(source, gain: g) { samples in
          guard let buffer = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: AVAudioFrameCount(samples.count)) else { throw CocoaError(.fileWriteUnknown) }
          buffer.frameLength = AVAudioFrameCount(samples.count)
          samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
          try file.write(from: buffer)
        }
        return after
      }
      return Report(take: target, before: before, after: after, gain: gain)
    } catch {
      try? FileManager.default.removeItem(at: out)
      throw error
    }
  }

  // MARK: - The steps

  /// The first gain to try, or nil when the take is to be left as it came.
  static func firstGain(target: Double, now: Double) -> Double? {
    guard target > quietest, now > quietest, abs(target - now) >= closeEnough else { return nil }
    return min(most, max(-most, target - now))
  }

  /// Runs `pass` at `first`, and when the limiter took some of the gain back (it came out more than 0.3 dB short), up to
  /// twice more with that much added, never past `most`. The gain it settled on.
  static func settle(target: Double, first: Double, pass: (Double) async throws -> Double) async throws -> Double {
    var gain = first, after = try await pass(gain)
    for _ in 0..<2 {
      let short = target - after
      guard short >= 0.3, gain < most else { break }
      gain = min(most, gain + short)
      after = try await pass(gain)
    }
    return gain
  }

  /// The source's integrated loudness.
  static func measure(_ source: Source) async throws -> Double {
    var meter = Meter()
    try await source { meter.add($0) }
    return meter.lufs
  }

  /// Measures a media file's BS.1770 integrated loudness (LUFS) over `[from, from + length]`
  /// at the level the mix plays it (accounting for stereo-to-mono scaling). Returns `nil` for silence.
  public static func integratedLUFS(_ url: URL, from: Double, length: Double) async throws -> Double? {
    let range = CMTimeRange(
      start: CMTime(seconds: max(0, from), preferredTimescale: 48_000),
      duration: CMTime(seconds: max(0.1, length), preferredTimescale: 48_000)
    )
    let own = Double(AudioDecoder.stereoToOwnLevel(await AudioDecoder.channelCount(AVURLAsset(url: url))))
    let lufs = try await measure(fileSource(url, range: range)) + 20 * log10(own)
    return lufs > quietest ? lufs : nil
  }

  /// Computes a linear volume multiplier (`0.05...maxVolume`, default `2.0` = `+6 dB`) that brings
  /// `measuredLUFS` as close as possible to `targetLUFS` (e.g., `-14` YouTube, `-16` Podcast, `-23` Broadcast).
  public static func normalizedVolume(
    measuredLUFS: Double,
    targetLUFS: Double,
    maxVolume: Double = 2.0
  ) -> (volume: Double, appliedDb: Double, clamped: Bool) {
    let wantedDb = targetLUFS - measuredLUFS
    let rawVol = pow(10.0, wantedDb / 20.0)
    let vol = min(maxVolume, max(0.05, rawVol))
    let appliedDb = 20.0 * log10(vol)
    return (vol, appliedDb, abs(rawVol - vol) > 0.005)
  }

  /// The source at `gain` dB through the limiter, handed to `sink` chunk by chunk; how loud it came out.
  static func pass(_ source: Source, gain: Double, sink: ([Float]) throws -> Void) async throws -> Double {
    var limiter = Limiter(ceiling: sampleCeiling), meter = Meter()
    let g = Float(pow(10, gain / 20))
    try await withoutActuallyEscaping(sink) { sink in
      try await source { chunk in
        let out = limiter.push(chunk, gain: g)
        if !out.isEmpty { out.withUnsafeBufferPointer { meter.add($0) }; try sink(out) }
      }
    }
    let tail = limiter.finish()
    if !tail.isEmpty { tail.withUnsafeBufferPointer { meter.add($0) }; try sink(tail) }
    return meter.lufs
  }

  static func arraySource(_ x: [Float]) -> Source {
    { body in
      try x.withUnsafeBufferPointer { b in
        var i = 0
        while i < b.count { let n = min(chunk, b.count - i); try body(UnsafeBufferPointer(rebasing: b[i..<(i + n)])); i += n }
      }
    }
  }

  /// A file's sound as the render reads it (AudioDecoder's mono at 48 kHz), from `range` when given.
  static func fileSource(_ url: URL, range: CMTimeRange?) -> Source {
    { body in
      guard let (reader, out) = try await AudioDecoder.monoReader(AVURLAsset(url: url), sampleRate: sr, timeRange: range) else { return }
      var buffer: [Float] = []
      while let sb = out.copyNextSampleBuffer() {
        if Task.isCancelled { reader.cancelReading(); throw CancellationError() }
        guard let bb = CMSampleBufferGetDataBuffer(sb) else { continue }
        let len = CMBlockBufferGetDataLength(bb), n = len / MemoryLayout<Float>.size
        if buffer.count != n { buffer = [Float](repeating: 0, count: n) }
        buffer.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(bb, atOffset: 0, dataLength: len, destination: $0.baseAddress!) }
        try buffer.withUnsafeBufferPointer { try body($0) }
      }
      if reader.status == .failed { throw reader.error ?? CocoaError(.fileReadUnknown) }
    }
  }

  /// BS.1770 integrated loudness of 48 kHz mono as it streams by: Loudness.integrated's K-weighting, 400 ms blocks every
  /// 100 ms (four 100 ms steps each) and gates, keeping only one number per 100 ms.
  struct Meter {
    private var shelf = Biquad(b: [1.53512485958697, -2.69169618940638, 1.19839281085285], a: [-1.69065929318241, 0.73248077421585])
    private var highPass = Biquad(b: [1, -2, 1], a: [-1.99004745483398, 0.99007225036621])
    private var steps: [Double] = [], sum = 0.0, count = 0
    private let step = Int(0.1 * TakeLevel.sr)

    mutating func add(_ x: UnsafeBufferPointer<Float>) {
      for v in x {
        let k = highPass.run(shelf.run(Double(v)))
        sum += k * k; count += 1
        if count == step { steps.append(sum / Double(step)); sum = 0; count = 0 }
      }
    }

    var lufs: Double {
      guard steps.count >= 4 else { return -70 }
      let blocks: [Double] = (0...(steps.count - 4)).map { i in
        let a = steps[i] + steps[i + 1]
        let b = steps[i + 2] + steps[i + 3]
        return (a + b) / 4
      }
      let loud = { (z: Double) in -0.691 + 10 * log10(max(z, 1e-12)) }
      let abs = blocks.filter { loud($0) > -70 }
      guard !abs.isEmpty else { return -70 }
      let rel = loud(abs.reduce(0, +) / Double(abs.count)) - 10
      let gated = abs.filter { loud($0) > rel }
      return loud(gated.reduce(0, +) / Double(max(gated.count, 1)))
    }
  }

  struct Biquad {
    let b: [Double], a: [Double]
    var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
    init(b: [Double], a: [Double]) { self.b = b; self.a = a }
    mutating func run(_ x: Double) -> Double {
      let y = b[0] * x + b[1] * x1 + b[2] * x2 - a[0] * y1 - a[1] * y2
      x2 = x1; x1 = x; y2 = y1; y1 = y
      return y
    }
  }

  /// Loudness.limit's look-ahead limiter as it streams: each sample's gain is the least any sample up to 1 ms ahead
  /// needs to stay under the ceiling, recovering over 60 ms. Its output runs 1 ms behind its input until `finish`.
  struct Limiter {
    let ceiling: Float, look: Int, release: Float
    private var g: Float = 1
    private var pending: [Float] = [], base = 0, received = 0, next = 0
    private var mins: [(at: Int, need: Float)] = [], head = 0          // the least need ahead, a monotonic queue

    init(ceiling: Float, attackMs: Double = 1, releaseMs: Double = 60) {
      self.ceiling = ceiling
      look = max(1, Int(attackMs / 1000 * TakeLevel.sr))
      release = Float(exp(-1 / (releaseMs / 1000 * TakeLevel.sr)))
    }

    mutating func push(_ x: UnsafeBufferPointer<Float>, gain: Float) -> [Float] {
      var out: [Float] = []
      out.reserveCapacity(x.count)
      for raw in x {
        let v = raw * gain, a = abs(v), need = a > ceiling ? ceiling / a : 1
        while mins.count > head, mins[mins.count - 1].need >= need { mins.removeLast() }
        mins.append((received, need))
        pending.append(v)
        received += 1
        if received - 1 - next >= look { out.append(emit()) }
      }
      compact()
      return out
    }

    mutating func finish() -> [Float] {
      var out: [Float] = []
      while next < received { out.append(emit()) }
      compact()
      return out
    }

    private mutating func emit() -> Float {
      while mins[head].at < next { head += 1 }
      let env = mins[head].need
      g = env < g ? env : min(env, 1 - (1 - g) * release)
      let v = pending[next - base] * g
      next += 1
      return v
    }

    private mutating func compact() {
      if next - base > 4096 { pending.removeFirst(next - base); base = next }
      if head > 4096 { mins.removeFirst(head); head = 0 }
    }
  }
}
