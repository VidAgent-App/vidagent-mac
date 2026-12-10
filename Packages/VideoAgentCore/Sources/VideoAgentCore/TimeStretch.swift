// A piece's sound at its speed: the samples played faster or slower with the pitch kept (voices don't go chipmunk or
// slur), through Apple's time-pitch unit rendered offline; or, with Change audio pitch, with the pitch following the
// speed (a record played faster sounds higher), through its varispeed unit.
import AVFoundation

enum TimeStretch {
  /// Mono samples at `rate` (2 = twice as fast, half as long), the pitch kept, or with `changePitch` the pitch moved
  /// with the speed (2: an octave up). Exactly `count / rate` samples.
  ///
  /// Past 10x (Speed › Normal goes to 100x) it's two passes, each √rate: Apple's units stop at 32x and, asked for more,
  /// play the start at 32x and lose the rest. Two passes keep every moment in its place, the pitch kept.
  static func stretch(_ samples: [Float], rate: Double, sampleRate: Double, changePitch: Bool = false) throws -> [Float] {
    guard rate > maxPass else { return try pass(samples, rate: rate, sampleRate: sampleRate, changePitch: changePitch) }
    let first = rate.squareRoot()
    let mid = try pass(samples, rate: first, sampleRate: sampleRate, changePitch: changePitch)
    var out = try pass(mid, rate: rate / first, sampleRate: sampleRate, changePitch: changePitch)
    let want = Int((Double(samples.count) / rate).rounded())
    if out.count > want { out.removeLast(out.count - want) } else if out.count < want { out += [Float](repeating: 0, count: want - out.count) }
    return out
  }

  /// The fastest one pass of a unit is asked for (Speed › Normal's old top, where both units are clean).
  static let maxPass = 10.0

  /// One pass of Apple's time-pitch (or varispeed) unit, rendered offline. Exactly `count / rate` samples.
  private static func pass(_ samples: [Float], rate: Double, sampleRate: Double, changePitch: Bool) throws -> [Float] {
    guard rate != 1, !samples.isEmpty else { return samples }
    guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
          let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else {
      throw RenderError("time stretch: no buffer")
    }
    input.frameLength = input.frameCapacity
    samples.withUnsafeBufferPointer { input.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
    let engine = AVAudioEngine(), player = AVAudioPlayerNode()
    let pitch: AVAudioUnit
    if changePitch { let u = AVAudioUnitVarispeed(); u.rate = Float(rate); pitch = u }
    else { let u = AVAudioUnitTimePitch(); u.rate = Float(rate); pitch = u }
    engine.attach(player); engine.attach(pitch)
    engine.connect(player, to: pitch, format: format)
    engine.connect(pitch, to: engine.mainMixerNode, format: format)
    let chunk: AVAudioFrameCount = 4096
    try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: chunk)
    try engine.start()
    defer { player.stop(); engine.stop() }
    player.scheduleBuffer(input)
    player.play()
    guard let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: chunk) else {
      throw RenderError("time stretch: no output buffer")
    }
    // the unit holds the sound back by its latency: render that much more and drop it from the start
    let skip = Int((pitch.latency * sampleRate).rounded())
    let want = Int((Double(samples.count) / rate).rounded())
    var out: [Float] = []
    out.reserveCapacity(want + skip + Int(chunk))
    while out.count < want + skip {
      switch try engine.renderOffline(chunk, to: buffer) {
      case .success:
        out.append(contentsOf: UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
      case .insufficientDataFromInputNode, .cannotDoInCurrentContext:
        continue
      case .error:
        throw RenderError("time stretch failed")
      @unknown default:
        throw RenderError("time stretch failed")
      }
    }
    return Array(out[skip..<(skip + want)])
  }

  /// Mono samples played along a speed curve over `span` seconds of footage: exactly the curve's length long, each output
  /// sample taken from the footage moment the curve puts there (windowed-sinc resampling, its cut-off lowered where the
  /// speed is up, so nothing folds back). That moves the pitch with the momentary speed (Change audio pitch); otherwise
  /// the time-pitch unit then shifts it back by the speed, a few milliseconds at a time, which leaves every moment where
  /// it is. The unit puts back up to two octaves (0.25x–4x): past that the pitch is put back two octaves and the rest
  /// stays, so a voice at 6.9x is about nine semitones high and at 0.1x about sixteen low. A second unit for the rest was
  /// tried and smeared clicks by up to 6 ms everywhere else on the clip, so it isn't used.
  static func warp(_ samples: [Float], curve: SpeedCurve, span: Double, sampleRate sr: Double, changePitch: Bool) throws -> [Float] {
    let n = Int((curve.length(span: span) * sr).rounded())
    guard n > 0, !samples.isEmpty else { return [Float](repeating: 0, count: max(0, n)) }
    let map = curve.mapper(span: span)
    var out = [Float](repeating: 0, count: n), speeds = [Double](repeating: 1, count: n)
    samples.withUnsafeBufferPointer { src in
      for i in 0..<n {
        let (s, v) = map(Double(i) / sr)
        speeds[i] = v
        let x = s * sr, fc = min(1, 1 / v), half = min(48, Int((6 / fc).rounded(.up)))
        let c = Int(x.rounded(.down))
        var acc = 0.0
        let lo = max(0, c - half + 1), hi = min(src.count - 1, c + half)
        guard lo <= hi else { out[i] = 0; continue }          // (past the footage's last sample)
        for j in lo...hi {
          let d = x - Double(j)
          let w = 0.5 * (1 + cos(.pi * d / Double(half + 1)))
          let k = abs(d) < 1e-9 ? fc : sin(.pi * fc * d) / (.pi * d)
          acc += Double(src[j]) * k * w
        }
        out[i] = Float(acc)
      }
    }
    if changePitch { return out }
    // the pitch put back: shifted down by the speed (an octave per doubling) as each part goes in
    guard let format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 1),
          let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)) else { throw RenderError("time stretch: no buffer") }
    input.frameLength = input.frameCapacity
    out.withUnsafeBufferPointer { input.floatChannelData![0].update(from: $0.baseAddress!, count: n) }
    let engine = AVAudioEngine(), player = AVAudioPlayerNode(), unit = AVAudioUnitTimePitch()
    engine.attach(player); engine.attach(unit)
    engine.connect(player, to: unit, format: format)
    engine.connect(unit, to: engine.mainMixerNode, format: format)
    let chunk: AVAudioFrameCount = 256
    try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: chunk)
    try engine.start()
    defer { player.stop(); engine.stop() }
    player.scheduleBuffer(input)
    player.play()
    guard let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: chunk) else {
      throw RenderError("time stretch: no output buffer")
    }
    let skip = Int((unit.latency * sr).rounded())
    var fixed: [Float] = []
    fixed.reserveCapacity(n + skip + Int(chunk))
    while fixed.count < n + skip {
      let at = min(n - 1, fixed.count)
      unit.pitch = Float(min(2400, max(-2400, -1200 * log2(speeds[at]))))
      switch try engine.renderOffline(chunk, to: buffer) {
      case .success:
        fixed.append(contentsOf: UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
      case .insufficientDataFromInputNode, .cannotDoInCurrentContext:
        continue
      case .error, _:
        throw RenderError("time stretch failed")
      }
    }
    return Array(fixed[skip..<(skip + n)])
  }
}

/// A curved piece's sound as the render makes it (VoiceBuilder: decoded mono at 48 kHz, its in to its out, warped along
/// its curve), or a piece's past 10x, written to a file for the timeline editor's preview, so the preview plays
/// exactly the render's sound.
public enum CurvedSound {
  /// Writes it to `url` (a 48 kHz mono WAV). False when the clip has no sound there.
  /// `filter`: a voice filter put on after it (an overlay's Audio effects, as the render puts it on after its speed).
  public static func write(_ asset: AVAsset, in a: Double, out b: Double, curve: SpeedCurve, changePitch: Bool, filter: VoiceFilter? = nil, to url: URL) async throws -> Bool {
    try await write(asset, in: a, out: b, to: url) {
      let warped = try TimeStretch.warp($0, curve: curve, span: b - a, sampleRate: $1, changePitch: changePitch)
      guard let filter, !warped.isEmpty else { return warped }
      return try VoiceFilters.apply(warped, sampleRate: $1, filter: filter)
    }
  }

  /// A piece at one speed past what the preview's player plays cleanly (Speed › Normal over 10x: AVFoundation's
  /// time-pitch stops at 32x), made as the render makes it (TimeStretch.stretch), to `url`.
  /// `filter`: a voice filter put on after it (an overlay's Audio effects).
  public static func write(_ asset: AVAsset, in a: Double, out b: Double, rate: Double, changePitch: Bool, filter: VoiceFilter? = nil, to url: URL) async throws -> Bool {
    try await write(asset, in: a, out: b, to: url) {
      let fast = try TimeStretch.stretch($0, rate: rate, sampleRate: $1, changePitch: changePitch)
      guard let filter, !fast.isEmpty else { return fast }
      return try VoiceFilters.apply(fast, sampleRate: $1, filter: filter)
    }
  }

  private static func write(_ asset: AVAsset, in a: Double, out b: Double, to url: URL, _ made: ([Float], Double) throws -> [Float]) async throws -> Bool {
    let sr = 48_000.0
    // only the part it plays decoded (a filtered clip at 1x of a long video comes this way too: the whole of it would be
    // minutes of sound to read for every tap), which is the render's slice to within a sample or two
    let range = CMTimeRange(start: CMTime(seconds: max(0, a), preferredTimescale: 48_000), end: CMTime(seconds: max(a, b), preferredTimescale: 48_000))
    let part = try await AudioDecoder.decodeMonoOwnLevel(asset, sampleRate: sr, timeRange: range).samples   // (as the save reads it)
    let want = Int(((b - a) * sr).rounded())
    guard !part.isEmpty, want > 0 else { return false }
    // (exactly the render's length: a few samples the decoder leaves off the end of the range are silence, as is a clip
    // whose sound stops before b, which the render also leaves short only by what's really missing)
    var piece = part.count > want ? Array(part.prefix(want)) : part
    if piece.count < want, want - piece.count < Int(0.05 * sr) { piece += [Float](repeating: 0, count: want - piece.count) }
    let seg = try made(piece, sr)
    guard let format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 1),
          let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(max(1, seg.count))) else { return false }
    buffer.frameLength = AVAudioFrameCount(seg.count)
    seg.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: seg.count) }
    try? FileManager.default.removeItem(at: url)
    let file = try AVAudioFile(forWriting: url, settings: format.settings)
    try file.write(from: buffer)
    return true
  }
}
