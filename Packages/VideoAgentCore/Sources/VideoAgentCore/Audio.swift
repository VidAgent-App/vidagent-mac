// Audio decode and RMS envelope.
import Foundation
import AVFoundation

public struct MonoAudio: Sendable {
  public var sampleRate: Double
  public var samples: [Float]
  public var duration: Double { Double(samples.count) / sampleRate }
  public init(sampleRate: Double, samples: [Float]) { self.sampleRate = sampleRate; self.samples = samples }
}

public enum AudioDecoder {
  /// Decodes the clip's main audio to mono Float32. iPhone clips carry a stereo AAC track plus a 4-channel APAC
  /// (spatial) track; we take the AAC one, which is also what ffmpeg picks.
  public static func decodeMono(_ asset: AVAsset, sampleRate: Double = 16_000, timeRange: CMTimeRange? = nil) async throws -> MonoAudio {
    guard let (reader, out) = try await monoReader(asset, sampleRate: sampleRate, timeRange: timeRange) else {
      return MonoAudio(sampleRate: sampleRate, samples: [])
    }
    var samples: [Float] = []
    // room for the whole range at once, so the samples aren't copied each time the array outgrows itself
    if let d = timeRange?.duration.seconds, d.isFinite, d > 0 { samples.reserveCapacity(Int(d * sampleRate) + 4096) }
    while let sb = out.copyNextSampleBuffer() {
      if Task.isCancelled { reader.cancelReading(); throw CancellationError() }
      guard let bb = CMSampleBufferGetDataBuffer(sb) else { continue }
      let len = CMBlockBufferGetDataLength(bb)
      let n = len / MemoryLayout<Float>.size
      let start = samples.count
      samples.append(contentsOf: repeatElement(0, count: n))
      samples.withUnsafeMutableBytes { raw in
        _ = CMBlockBufferCopyDataBytes(bb, atOffset: 0, dataLength: len, destination: raw.baseAddress! + start * MemoryLayout<Float>.size)
      }
    }
    if reader.status == .failed { throw reader.error ?? CocoaError(.fileReadUnknown) }
    return MonoAudio(sampleRate: sampleRate, samples: samples)
  }

  /// A reader of the clip's main audio as mono Float32, already started; nil when the clip has no sound.
  static func monoReader(_ asset: AVAsset, sampleRate: Double, timeRange: CMTimeRange? = nil) async throws -> (AVAssetReader, AVAssetReaderTrackOutput)? {
    let tracks = try await asset.loadTracks(withMediaType: .audio)
    var chosen: AVAssetTrack? = nil
    for t in tracks {
      let fds = try await t.load(.formatDescriptions)
      if fds.contains(where: { CMFormatDescriptionGetMediaSubType($0) == kAudioFormatMPEG4AAC }) { chosen = t; break }
    }
    guard let track = chosen ?? tracks.first else { return nil }
    let reader = try AVAssetReader(asset: asset)
    if let timeRange { reader.timeRange = timeRange }
    let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
      AVFormatIDKey: kAudioFormatLinearPCM,
      AVSampleRateKey: sampleRate,
      AVNumberOfChannelsKey: 1,
      AVLinearPCMBitDepthKey: 32,
      AVLinearPCMIsFloatKey: true,
      AVLinearPCMIsNonInterleaved: false,
      AVLinearPCMIsBigEndianKey: false,
    ])
    out.alwaysCopiesSampleData = false
    reader.add(out)
    guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadUnknown) }
    return (reader, out)
  }

  /// `decodeMono` at the level the file plays at: a stereo file's reading brought back down by `stereoToOwnLevel`. What
  /// the saved video's mix and the preview's made sounds read, so the two agree. When `channelMode`
  /// is `.fillRightWithLeft` or `.fillLeftWithRight`, isolates the chosen stereo channel into mono so single-channel mic
  /// recordings play cleanly in both ears.
  public static func decodeMonoOwnLevel(_ asset: AVAsset, sampleRate: Double = 16_000, timeRange: CMTimeRange? = nil, channelMode: EditDocument.AudioChannelMode? = nil) async throws -> MonoAudio {
    if channelMode == .fillRightWithLeft || channelMode == .fillLeftWithRight {
      let tracks = try await asset.loadTracks(withMediaType: .audio)
      var chosen: AVAssetTrack? = nil
      for t in tracks {
        let fds = try await t.load(.formatDescriptions)
        if fds.contains(where: { CMFormatDescriptionGetMediaSubType($0) == kAudioFormatMPEG4AAC }) { chosen = t; break }
      }
      if let track = chosen ?? tracks.first, await channelCount(asset) >= 2 {
        let reader = try AVAssetReader(asset: asset)
        if let timeRange { reader.timeRange = timeRange }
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
        if reader.startReading() {
          let takeRight = channelMode == .fillLeftWithRight
          var samples: [Float] = []
          if let d = timeRange?.duration.seconds, d.isFinite, d > 0 { samples.reserveCapacity(Int(d * sampleRate) + 4096) }
          while let sb = out.copyNextSampleBuffer() {
            if Task.isCancelled { reader.cancelReading(); throw CancellationError() }
            guard let bb = CMSampleBufferGetDataBuffer(sb) else { continue }
            let len = CMBlockBufferGetDataLength(bb)
            let floats = len / MemoryLayout<Float>.size
            let frames = floats / 2
            guard frames > 0 else { continue }
            var interleaved = [Float](repeating: 0, count: floats)
            interleaved.withUnsafeMutableBytes { raw in
              _ = CMBlockBufferCopyDataBytes(bb, atOffset: 0, dataLength: len, destination: raw.baseAddress!)
            }
            let offset = takeRight ? 1 : 0
            samples.reserveCapacity(samples.count + frames)
            for f in 0..<frames { samples.append(interleaved[f * 2 + offset]) }
          }
          if reader.status == .failed { throw reader.error ?? CocoaError(.fileReadUnknown) }
          return MonoAudio(sampleRate: sampleRate, samples: samples)
        }
      }
    }
    var audio = try await decodeMono(asset, sampleRate: sampleRate, timeRange: timeRange)
    let k = stereoToOwnLevel(await channelCount(asset))
    if k != 1 { for i in audio.samples.indices { audio.samples[i] *= k } }
    return audio
  }
  /// The clip's main audio (the track `decodeMono` picks) as its two channels, left and right, each at the level it plays
  /// at: what the stereo export mixes. Nil when the sound has fewer than two channels (it plays as mono).
  public static func decodeStereo(_ asset: AVAsset, sampleRate: Double = 48_000) async throws -> (left: [Float], right: [Float])? {
    guard await channelCount(asset) >= 2 else { return nil }
    let tracks = try await asset.loadTracks(withMediaType: .audio)
    var chosen: AVAssetTrack? = nil
    for t in tracks {
      let fds = try await t.load(.formatDescriptions)
      if fds.contains(where: { CMFormatDescriptionGetMediaSubType($0) == kAudioFormatMPEG4AAC }) { chosen = t; break }
    }
    guard let track = chosen ?? tracks.first else { return nil }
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
    var left: [Float] = [], right: [Float] = []
    while let sb = out.copyNextSampleBuffer() {
      if Task.isCancelled { reader.cancelReading(); throw CancellationError() }
      guard let bb = CMSampleBufferGetDataBuffer(sb) else { continue }
      let len = CMBlockBufferGetDataLength(bb)
      let frames = len / MemoryLayout<Float>.size / 2
      guard frames > 0 else { continue }
      var interleaved = [Float](repeating: 0, count: frames * 2)
      interleaved.withUnsafeMutableBytes { raw in
        _ = CMBlockBufferCopyDataBytes(bb, atOffset: 0, dataLength: frames * 2 * MemoryLayout<Float>.size, destination: raw.baseAddress!)
      }
      left.reserveCapacity(left.count + frames); right.reserveCapacity(right.count + frames)
      for f in 0..<frames { left.append(interleaved[f * 2]); right.append(interleaved[f * 2 + 1]) }
    }
    if reader.status == .failed { throw reader.error ?? CocoaError(.fileReadUnknown) }
    return (left, right)
  }

  /// How many channels the sound `decodeMono` reads has (the same track it picks), 0 for none.
  public static func channelCount(_ asset: AVAsset) async -> Int {
    guard let tracks = try? await asset.loadTracks(withMediaType: .audio) else { return 0 }
    var chosen: AVAssetTrack? = nil
    for t in tracks {
      if let fds = try? await t.load(.formatDescriptions), fds.contains(where: { CMFormatDescriptionGetMediaSubType($0) == kAudioFormatMPEG4AAC }) { chosen = t; break }
    }
    guard let track = chosen ?? tracks.first, let fd = try? await track.load(.formatDescriptions).first,
          let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fd)?.pointee else { return 0 }
    return Int(asbd.mChannelsPerFrame)
  }
  /// What brings `decodeMono`'s reading of a stereo sound back to the file's own level: the system's downmix adds the two
  /// channels at -3 dB each, so a sound in the middle (both channels alike) reads 3 dB louder than either channel plays.
  /// 1 for mono or none.
  public static func stereoToOwnLevel(_ channels: Int) -> Float { channels == 2 ? Float(0.5.squareRoot()) : 1 }

  /// Equal-power center pan gain when placing a 1-channel mono source into both channels of a 2-channel stereo mix.
  /// 1 for stereo or none.
  public static func monoPanToStereo(_ channels: Int) -> Float { channels == 1 ? Float(0.5.squareRoot()) : 1 }

  /// Writes 16-bit PCM WAV (for the speech recogniser, and for comparing with Whisper on the Mac). `channels` above 1
  /// writes the same sound on every channel, so a player plays it as written, with no rule for placing one channel.
  public static func writeWAV(_ audio: MonoAudio, to url: URL, from t0: Double = 0, to t1: Double? = nil, channels: Int = 1) throws {
    let a = max(0, Int(t0 * audio.sampleRate)), b = min(audio.samples.count, Int((t1 ?? audio.duration) * audio.sampleRate))
    let n = max(0, b - a)
    let ch = max(1, channels)
    var d = Data()
    func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
    func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
    let sr = UInt32(audio.sampleRate)
    d.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + n * 2 * ch)); d.append(contentsOf: Array("WAVEfmt ".utf8))
    u32(16); u16(1); u16(UInt16(ch)); u32(sr); u32(sr * 2 * UInt32(ch)); u16(UInt16(2 * ch)); u16(16)
    d.append(contentsOf: Array("data".utf8)); u32(UInt32(n * 2 * ch))
    var pcm = [Int16](repeating: 0, count: n * ch)
    for i in 0..<n {
      let v = Int16(max(-1, min(1, audio.samples[a + i])) * 32767)
      for c in 0..<ch { pcm[i * ch + c] = v }
    }
    pcm.withUnsafeBytes { d.append(contentsOf: $0) }
    try d.write(to: url)
  }
}

public struct Levels: Sendable {
  public static let hop = 0.01
  public var meanSquare: [Double]        // per 10 ms hop

  public init(_ audio: MonoAudio) {
    let n = Int(audio.sampleRate * Levels.hop)
    var ms: [Double] = []
    ms.reserveCapacity(audio.samples.count / max(n, 1))
    audio.samples.withUnsafeBufferPointer { s in
      var i = 0
      while i + n <= s.count {
        var acc = 0.0
        for k in i..<(i + n) { let v = Double(s[k]); acc += v * v }
        ms.append(acc / Double(n))
        i += n
      }
    }
    meanSquare = ms
  }

  static func db(_ ms: Double) -> Float { Float(20 * log10(ms.squareRoot() + 1e-9)) }

  /// dB per window of `hops` hops (non-overlapping, aligned at 0), e.g. 20 ms windows from 10 ms hops.
  public func db(windowHops hops: Int) -> [Float] {
    stride(from: 0, to: meanSquare.count - hops + 1, by: hops).map { i in
      Levels.db(meanSquare[i..<(i + hops)].reduce(0, +) / Double(hops))
    }
  }

  public var envelope: Envelope { Envelope(hop: Levels.hop, db: db(windowHops: 1)) }
}
