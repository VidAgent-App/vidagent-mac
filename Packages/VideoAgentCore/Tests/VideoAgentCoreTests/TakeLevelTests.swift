import Testing
import Foundation
import AVFoundation
@testable import VideoAgentCore

/// A remade take leveled to its take. Made-up speech stands in for the voices: syllables of a voiced
/// tone, with a few sharp peaks like plosives.
struct TakeLevelTests {
  static let sr = 48_000.0

  /// `seconds` of speech-like sound around `pitch` Hz at `lufs`, with plosive-like peaks `peakOver` dB over its body.
  static func speech(seconds: Double, pitch: Double, lufs: Double, peakOver: Double = 6, seed: Double = 0) -> [Float] {
    let n = Int(seconds * sr)
    var x = (0..<n).map { i -> Float in
      let t = Double(i) / sr
      let syllable = pow(max(0, sin(2 * .pi * 3.3 * t + seed)), 2)
      let f0 = pitch * (1 + 0.08 * sin(2 * .pi * 0.7 * t + seed))
      var v = 0.0
      for k in 1...10 { v += sin(2 * .pi * f0 * Double(k) * t + Double(k) * seed) / Double(k) }
      return Float(v * syllable)
    }
    let body = x.map { abs($0) }.max() ?? 1
    for at in stride(from: Int(0.4 * sr), to: n - 200, by: Int(0.9 * sr)) {       // a plosive every 0.9 s
      for j in 0..<120 { x[at + j] += Float(Double(body) * pow(10, peakOver / 20) * exp(-Double(j) / 30) * (j % 2 == 0 ? 1 : -1)) }
    }
    let g = Float(pow(10, (lufs - Loudness.integrated([x], sampleRate: sr)) / 20))
    return x.map { $0 * g }
  }

  static func dB(_ v: Float) -> Double { 20 * log10(Double(max(v, 1e-9))) }
  static func peak(_ x: [Float]) -> Float { x.map { abs($0) }.max() ?? 0 }

  /// True peak (BS.1770-4's way): the highest of the signal 4× oversampled, here by a 24-tap Hann-windowed sinc.
  static func truePeak(_ x: [Float]) -> Float {
    var best = peak(x)
    let taps = 12
    for i in taps..<(x.count - taps) where abs(x[i]) > best * 0.7 {        // (only near the peaks: an overshoot is near one)
      for phase in 1..<4 {
        let f = Double(phase) / 4
        var s = 0.0
        for k in (-taps + 1)...taps {
          let d = Double(k) - f, w = 0.5 + 0.5 * cos(.pi * d / Double(taps))
          s += Double(x[i + k]) * (sin(.pi * d) / (.pi * d)) * w
        }
        best = max(best, Float(abs(s)))
      }
    }
    return best
  }

  @Test func theStreamingMeterAndLimiterAgreeWithCores() async throws {
    let x = Self.speech(seconds: 3.3, pitch: 140, lufs: -16, peakOver: 10, seed: 0.4)
    let streamed = try await TakeLevel.measure(TakeLevel.arraySource(x))
    #expect(abs(streamed - Loudness.integrated([x])) < 0.01, "\(streamed) against \(Loudness.integrated([x]))")
    // the limiter, chunk by chunk, makes Loudness.limit's samples (the same gain law, 1 ms ahead, 60 ms back)
    var limited: [Float] = []
    _ = try await TakeLevel.pass(TakeLevel.arraySource(x), gain: 3) { limited += $0 }
    let whole = Loudness.limit(x.map { $0 * Float(pow(10, 3.0 / 20)) }, ceiling: TakeLevel.sampleCeiling).0
    #expect(limited.count == x.count)
    #expect(zip(limited, whole).allSatisfy { abs($0 - $1) < 1e-5 })
  }

  @Test func aQuietTakeIsRaisedToItsTakesLoudnessWithoutClipping() async {
    let remade = Self.speech(seconds: 3.6, pitch: 212, lufs: -23.2, peakOver: 9)
    #expect(Self.dB(Self.peak(remade)) > -9, "the stand-in has peaks the limiter must catch")
    let (out, gain) = await TakeLevel.matched(remade, to: -17.2)
    #expect(abs(Loudness.integrated([out]) - -17.2) < 0.5)
    #expect(Self.dB(Self.truePeak(out)) <= TakeLevel.ceiling, "\(Self.dB(Self.truePeak(out))) dBTP")
    #expect(gain >= 6)
    #expect(out.count == remade.count)
  }

  @Test func aLoudTakeIsBroughtDownAndAMatchingOneIsLeftAlone() async {
    let loud = Self.speech(seconds: 3, pitch: 110, lufs: -12)
    let (down, g1) = await TakeLevel.matched(loud, to: -19)
    #expect(abs(Loudness.integrated([down]) - -19) < 0.5)
    #expect(g1 < -6 && g1 > -7.3, "\(g1) dB")                              // (its peaks still met the limiter: a little less down)
    #expect(Self.dB(Self.truePeak(down)) <= TakeLevel.ceiling)
    let same = Self.speech(seconds: 3, pitch: 110, lufs: -19, peakOver: 2)
    let (kept, g2) = await TakeLevel.matched(same, to: -19.05)
    #expect(g2 == 0 && kept == same, "within \(TakeLevel.closeEnough) dB: left as it came")
  }

  @Test func tooQuietEitherSideIsLeftAsItCameAndNothingMovesPastTheMost() async {
    let remade = Self.speech(seconds: 2, pitch: 150, lufs: -20)
    let untouched = await TakeLevel.matched(remade, to: -70)
    #expect(untouched.samples == remade && untouched.gain == 0)
    let faint = Self.speech(seconds: 2, pitch: 150, lufs: -52, peakOver: 0)
    #expect(await TakeLevel.matched(faint, to: -18).gain == 0, "a near-silent remade take isn't raised to speech")
    #expect(TakeLevel.firstGain(target: -10, now: -45) == TakeLevel.most)
    #expect(TakeLevel.firstGain(target: -45, now: -10) == -TakeLevel.most)
    // settle never goes past the most, however short each pass comes out
    var asked: [Double] = []
    let g = try? await TakeLevel.settle(target: -10, first: 19) { asked.append($0); return -30 }
    #expect(g == TakeLevel.most && asked == [19, TakeLevel.most])
  }

  /// The app's path: the take's part read from its file, the remade take read from its own, written as an m4a.
  @Test(.media) func theFileWrittenIsAsLoudAsThePartOfTheTakeItWasMadeFromAndInStep() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("take-level-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    // the take: 1 s quiet, then 3 s at −17 LUFS (the part sent), then 1 s loud that isn't sent
    let take = Self.speech(seconds: 1, pitch: 170, lufs: -30) + Self.speech(seconds: 3, pitch: 170, lufs: -17, seed: 1) + Self.speech(seconds: 1, pitch: 170, lufs: -8, seed: 2)
    var remade = Self.speech(seconds: 3, pitch: 100, lufs: -24, peakOver: 9, seed: 3)
    let click = 72_013                                                       // a mark to find again: where it lands says the timing held
    for j in 0..<96 { remade[click + j] += Float(0.5 * sin(.pi * Double(j) / 96) * sin(2 * .pi * 2000 * Double(j) / Self.sr)) }   // a 2 ms burst
    let takeURL = dir.appendingPathComponent("take.m4a"), remadeURL = dir.appendingPathComponent("remade.m4a"), out = dir.appendingPathComponent("out.m4a")
    try Self.writeM4A(take, to: takeURL)
    try Self.writeM4A(remade, to: remadeURL)
    let read = try await AudioDecoder.decodeMono(AVURLAsset(url: remadeURL), sampleRate: Self.sr).samples

    let report = try #require(try await TakeLevel.write(remadeURL, like: takeURL, from: 1, length: 3, to: out))
    #expect(abs(report.take - -17) < 0.6, "only the part sent is measured: \(report.take)")
    #expect(report.gain > 5)
    let got = try await AudioDecoder.decodeMono(AVURLAsset(url: out), sampleRate: Self.sr).samples
    #expect(abs(Loudness.integrated([got]) - report.take) < 0.6, "\(Loudness.integrated([got])) against \(report.take)")
    #expect(abs(report.after - report.take) < 0.4)
    #expect(Self.dB(Self.truePeak(got)) <= TakeLevel.ceiling, "\(Self.dB(Self.truePeak(got))) dBTP")
    #expect(got.count == read.count, "its length is the remade take's to the sample")
    // the click: where the remade file reads it, the leveled one does too
    let loudest = { (x: [Float]) in ((click - 2000)..<(click + 2000)).max { abs(x[$0]) < abs(x[$1]) }! }
    #expect(abs(loudest(got) - loudest(read)) <= 2, "\(loudest(got)) against \(loudest(read))")
  }

  @Test(.media) func nothingIsWrittenWhenThereIsNothingToDoAndAnUnreadableTakeThrows() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("take-level-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let takeURL = dir.appendingPathComponent("take.m4a"), bad = dir.appendingPathComponent("remade.mp3"), out = dir.appendingPathComponent("out.m4a")
    try Self.writeM4A(Self.speech(seconds: 2, pitch: 170, lufs: -18), to: takeURL)
    // a take remade at its own loudness (here, the take itself): left as it came
    #expect(try await TakeLevel.write(takeURL, like: takeURL, from: 0, length: 2, to: out) == nil)
    #expect(!FileManager.default.fileExists(atPath: out.path))
    try Data("not audio".utf8).write(to: bad)
    await #expect(throws: (any Error).self) { try await TakeLevel.write(bad, like: takeURL, from: 0, length: 2, to: out) }
    #expect(!FileManager.default.fileExists(atPath: out.path))
  }

  /// A stereo take (the voice in the middle) is matched at the level it plays at, as the saved video's mix reads it:
  /// a mono remade take as loud as either channel is already right, and is left as it came.
  @Test(.media) func aStereoTakeIsMatchedAtTheLevelItPlaysAt() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("take-level-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let voice = Self.speech(seconds: 2, pitch: 170, lufs: -20)
    let takeURL = dir.appendingPathComponent("take.wav"), remadeURL = dir.appendingPathComponent("remade.m4a"), out = dir.appendingPathComponent("out.m4a")
    let fmt = AVAudioFormat(standardFormatWithSampleRate: Self.sr, channels: 2)!
    let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(voice.count))!
    buf.frameLength = AVAudioFrameCount(voice.count)
    for i in voice.indices { buf.floatChannelData![0][i] = voice[i]; buf.floatChannelData![1][i] = voice[i] }
    try AVAudioFile(forWriting: takeURL, settings: fmt.settings).write(from: buf)
    try Self.writeM4A(voice, to: remadeURL)
    let report = try await TakeLevel.write(remadeURL, like: takeURL, from: 0, length: 2, to: out)
    #expect(report == nil || abs(report!.gain) < 0.3, "a mono take as loud as the stereo take's channels was turned \(report?.gain ?? 0) dB")
  }

  static func writeM4A(_ x: [Float], to url: URL) throws {
    let pcm = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sr, channels: 1, interleaved: false)!
    let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sr, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 192_000],
                               commonFormat: .pcmFormatFloat32, interleaved: false)
    let buffer = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: AVAudioFrameCount(x.count))!
    buffer.frameLength = AVAudioFrameCount(x.count)
    x.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: x.count) }
    try file.write(from: buffer)
  }
}
