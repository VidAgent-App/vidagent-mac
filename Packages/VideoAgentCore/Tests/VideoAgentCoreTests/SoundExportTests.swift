import Testing
import Foundation
import AVFoundation
import CoreVideo
@testable import VideoAgentCore

/// Save only the sound: the M4A is as long as the edit, has sound where the edit has it (a clip's own, a tone on the
/// audio lane) and none where it's muted, is the sound the saved video carries, and an edit with nothing to hear says so
/// and saves nothing.
@Suite(.serialized) struct SoundExportTests {
  static let sr = 48_000.0

  /// A 3 s edit of a 2 s clip whose own sound is a 440 Hz tone from 0.2 s to 0.8 s: the clip's first second (its tone at
  /// 0.2–0.8 s), that second again muted (1–2 s), the clip's silent second (2–3 s) under a 660 Hz tone on the audio lane.
  static let edit = """
  {"format": {"width": 128, "height": 128, "fps": 30},
   "pieces": [{"clip": "c", "in": 0, "out": 1}, {"clip": "c", "in": 0, "out": 1, "gainDb": -96}, {"clip": "c", "in": 1, "out": 2}],
   "audio": {"tracks": [{"clip": "tone", "from": 2, "gainDb": 0}]}}
  """

  struct Files {
    let dir: URL
    var clip: URL { dir.appendingPathComponent("c.mov") }
    var tone: URL { dir.appendingPathComponent("tone.wav") }
    var media: [String: URL] { ["c": clip, "tone": tone] }
    func remove() { try? FileManager.default.removeItem(at: dir) }
  }

  static func files() async throws -> Files {
    let f = Files(dir: FileManager.default.temporaryDirectory.appendingPathComponent("sound-export-\(UUID().uuidString)"))
    try FileManager.default.createDirectory(at: f.dir, withIntermediateDirectories: true)
    try await writeClip(f.clip, seconds: 2, tone: 0.2...0.8)
    try writeTone(f.tone, seconds: 1, hz: 660)
    return f
  }

  static func doc(_ json: String) throws -> EditDocument { try JSONDecoder().decode(EditDocument.self, from: Data(json.utf8)) }

  /// A file's sound, mono at 48 kHz.
  static func sound(_ url: URL) async throws -> [Float] {
    try await AudioDecoder.decodeMono(AVURLAsset(url: url), sampleRate: sr).samples
  }

  /// How loud `samples` are between two times (root mean square).
  static func level(_ samples: [Float], _ a: Double, _ b: Double) -> Double {
    let i = max(0, Int(a * sr)), j = min(samples.count, Int(b * sr))
    guard j > i else { return 0 }
    return (samples[i..<j].reduce(0.0) { $0 + Double($1) * Double($1) } / Double(j - i)).squareRoot()
  }

  @Test func theFileIsAsLongAsTheEditWithSoundWhereTheEditHasIt() async throws {
    let f = try await Self.files()
    defer { f.remove() }
    let out = f.dir.appendingPathComponent("out.m4a")
    let doc = try Self.doc(Self.edit)
    let report = try await SoundExport.write(doc, media: f.media, to: out)

    // an M4A with one AAC track, stereo at 48 kHz, as long as the edit
    let asset = AVURLAsset(url: out)
    #expect(try await asset.loadTracks(withMediaType: .video).isEmpty)
    let tracks = try await asset.loadTracks(withMediaType: .audio)
    #expect(tracks.count == 1)
    let format = try #require(try await tracks.first?.load(.formatDescriptions).first)
    let basic = try #require(CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee)
    #expect(basic.mFormatID == kAudioFormatMPEG4AAC)
    #expect(basic.mChannelsPerFrame == 2)
    #expect(basic.mSampleRate == 48_000)
    #expect(abs(try await asset.load(.duration).seconds - 3) < 0.03)
    #expect(abs(report.seconds - 3) < 0.001)
    #expect(report.bytes > 0)
    #expect(report.lufs > -70, "no sound in the mix")

    let heard = try await Self.sound(out)
    #expect(abs(Double(heard.count) / Self.sr - 3) < 0.03)
    let own = Self.level(heard, 0.3, 0.7), muted = Self.level(heard, 1.1, 1.9), lane = Self.level(heard, 2.2, 2.8)
    #expect(own > 0.02, "the clip's own sound")
    #expect(lane > 0.02, "the tone on the audio lane")
    #expect(muted < 0.0005, "a muted stretch is silent: \(muted)")
    #expect(Self.level(heard, 0.02, 0.15) < 0.0005, "silent before the clip's tone starts")
  }

  @Test func itIsTheSoundTheSavedVideoCarries() async throws {
    let f = try await Self.files()
    defer { f.remove() }
    let doc = try Self.doc(Self.edit)
    let sound = f.dir.appendingPathComponent("out.m4a"), video = f.dir.appendingPathComponent("out.mp4")
    let report = try await SoundExport.write(doc, media: f.media, to: sound)
    let rendered = try await ChunkedRender.render(doc, media: f.media, to: video, chunkDir: f.dir.appendingPathComponent("chunks"))

    #expect(report.lufs == rendered.lufs)
    let a = try await Self.sound(sound), b = try await Self.sound(video)
    #expect(abs(a.count - b.count) < 2400, "the same length: \(a.count) and \(b.count)")
    // the same level, overall and through the edit (each tenth of a second)
    let whole = Loudness.integrated([a, a]) - Loudness.integrated([b, b])
    #expect(abs(whole) < 0.1, "\(whole) LU apart")
    for k in 0..<29 {
      let t = Double(k) / 10, x = Self.level(a, t, t + 0.1), y = Self.level(b, t, t + 0.1)
      #expect(abs(x - y) <= 0.02 * max(x, y) + 0.0005, "at \(t) s: \(x) and \(y)")
    }
    // sample for sample: both are the one mix through the one encoder
    let n = min(a.count, b.count)
    let apart = (0..<n).reduce(Float(0)) { max($0, abs(a[$1] - b[$1])) }
    #expect(apart < 0.001, "the two differ by up to \(apart)")
  }

  @Test(arguments: [
    #"{"pieces": [{"clip": "c", "in": 0, "out": 1, "gainDb": -96}]}"#,                          // its only sound muted
    #"{"pieces": [{"clip": "c", "in": 0, "out": 1}], "audio": {"muteClips": true}}"#,              // Mute clip audio
    #"{"pieces": [{"clip": "c", "in": 1, "out": 2}]}"#,                                          // footage with no sound there
    #"{"pieces": [{"clip": "c", "in": 0, "out": 1, "gainDb": -96}], "audio": {"tracks": [{"clip": "tone", "from": 0, "gainDb": -99}]}}"#,
    #"{"length": 1}"#,                                                                           // graphics only
    #"{}"#,                                                                                      // nothing in it
  ])
  func anEditWithNothingToHearSaysSoAndSavesNothing(_ json: String) async throws {
    let f = try await Self.files()
    defer { f.remove() }
    let out = f.dir.appendingPathComponent("out.m4a")
    await #expect(throws: SoundExport.NoSound.self) { try await SoundExport.write(try Self.doc(json), media: f.media, to: out) }
    #expect(!FileManager.default.fileExists(atPath: out.path))
    #expect(SoundExport.NoSound().errorDescription == "This video has no sound to save.")
  }

  /// A file that can't be started (its folder isn't there) is an error, not a hang, and nothing is made.
  @Test func aWriteThatCannotStartThrows() async throws {
    let f = try await Self.files()
    defer { f.remove() }
    let out = f.dir.appendingPathComponent("missing/out.m4a")
    await #expect(throws: (any Error).self) { try await SoundExport.write(try Self.doc(Self.edit), media: f.media, to: out) }
    #expect(!FileManager.default.fileExists(atPath: out.path))
  }

  /// A write that's cancelled, at whatever point it had reached, throws and leaves no part of its file.
  @Test(arguments: [0, 5, 40, 150, 400])
  func aCancelledWriteLeavesNoFile(afterMilliseconds wait: Int) async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sound-cancel-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let voice = dir.appendingPathComponent("voice.wav"), out = dir.appendingPathComponent("out.m4a")
    try Self.writeTone(voice, seconds: 60, hz: 140, voiceLike: true)
    let doc = try Self.doc(#"{"length": 60, "audio": {"tracks": [{"clip": "voice", "from": 0, "gainDb": 0}]}}"#)
    let task = Task { try await SoundExport.write(doc, media: ["voice": voice], to: out) }
    try await Task.sleep(for: .milliseconds(wait))
    task.cancel()
    let result = await task.result
    if case .success = result {
      #expect(FileManager.default.fileExists(atPath: out.path), "it finished before it was cancelled: the file is there")
    } else {
      #expect(!FileManager.default.fileExists(atPath: out.path), "cancelled after \(wait) ms, part of the file was left")
    }
  }

  /// A clip the mix needs with no file says so in the editor's words; one that isn't heard (muted) doesn't matter.
  @Test func aClipWithNoFileSaysSo() async throws {
    let f = try await Self.files()
    defer { f.remove() }
    let out = f.dir.appendingPathComponent("out.m4a")
    for json in [#"{"pieces": [{"clip": "gone", "in": 0, "out": 1}]}"#,
                 #"{"pieces": [{"clip": "c", "in": 0, "out": 1}], "audio": {"tracks": [{"clip": "gone", "from": 0, "gainDb": 0}]}}"#] {
      await #expect(throws: SoundExport.MissingClip(clip: "gone")) { try await SoundExport.write(try Self.doc(json), media: f.media, to: out) }
      #expect(!FileManager.default.fileExists(atPath: out.path))
    }
    #expect(SoundExport.MissingClip(clip: "Beach").errorDescription == "Beach couldn't be read. Replace it with another clip.")
    let muted = #"{"pieces": [{"clip": "c", "in": 0, "out": 1}], "audio": {"tracks": [{"clip": "gone", "from": 0, "gainDb": -99}]}}"#
    try await SoundExport.write(try Self.doc(muted), media: f.media, to: out)
    #expect(FileManager.default.fileExists(atPath: out.path))
  }

  @Test func theSizeEstimate() async throws {
    #expect(SoundExport.estimatedBytes(seconds: 10) == 240_000)
    #expect(SoundExport.estimatedBytes(seconds: 0) == 0)
    #expect(SoundExport.sizeText(240_000) == "240 KB")
    #expect(SoundExport.sizeText(400) == "1 KB")
    #expect(SoundExport.sizeText(2_400_000) == "2.4 MB")
    #expect(SoundExport.spaceNeeded(seconds: 10) == 1_264_000)
    // against a real file: 20 s of a voice-like sound (a buzz that wavers, with hiss) on the audio lane
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sound-size-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let voice = dir.appendingPathComponent("voice.wav"), out = dir.appendingPathComponent("out.m4a")
    try Self.writeTone(voice, seconds: 20, hz: 140, voiceLike: true)
    let report = try await SoundExport.write(try Self.doc(#"{"length": 20, "audio": {"tracks": [{"clip": "voice", "from": 0, "gainDb": 0}]}}"#), media: ["voice": voice], to: out)
    let ratio = Double(report.bytes) / Double(SoundExport.estimatedBytes(seconds: 20))
    #expect(ratio > 0.8 && ratio < 1.2, "the file is \(report.bytes) bytes, \(ratio) of the estimate")
  }

  // MARK: files

  /// A mono WAV: a sine at `hz`, or (`voiceLike`) a buzz with overtones that wavers in level and pitch, with hiss.
  static func writeTone(_ url: URL, seconds: Double, hz: Double, voiceLike: Bool = false) throws {
    let format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 1)!
    let n = Int(seconds * sr)
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n))!
    buffer.frameLength = AVAudioFrameCount(n)
    var seed: UInt64 = 0x9E3779B97F4A7C15, phase = 0.0
    for i in 0..<n {
      let t = Double(i) / sr
      if voiceLike {
        phase += 2 * .pi * hz * (1 + 0.15 * sin(2 * .pi * 0.7 * t)) / sr
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        let hiss = Double(seed >> 40) / Double(1 << 24) - 0.5
        let buzz = (1...12).reduce(0.0) { $0 + sin(phase * Double($1)) / Double($1) }
        buffer.floatChannelData![0][i] = Float(0.15 * buzz * (0.6 + 0.4 * sin(2 * .pi * 3 * t)) + 0.05 * hiss)
      } else {
        buffer.floatChannelData![0][i] = Float(0.2 * sin(2 * .pi * hz * t))
      }
    }
    try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
  }

  /// A small H.264 clip (grey frames) whose own sound is a 440 Hz tone over `tone` and silence elsewhere.
  static func writeClip(_ url: URL, seconds: Double, tone: ClosedRange<Double>) async throws {
    let w = 128, h = 128, fps = 30, frames = Int(seconds * Double(fps))
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vIn, sourcePixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
    let aIn = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sr, AVNumberOfChannelsKey: 1,
                                                                    AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
                                                                    AVLinearPCMIsNonInterleaved: false])
    vIn.expectsMediaDataInRealTime = false; aIn.expectsMediaDataInRealTime = false
    writer.add(vIn); writer.add(aIn)
    guard writer.startWriting() else { throw writer.error ?? RenderError("writer failed") }
    writer.startSession(atSourceTime: .zero)
    let n = Int(seconds * sr)
    var samples = [Float](repeating: 0, count: n)
    for i in Int(tone.lowerBound * sr)..<min(n, Int(tone.upperBound * sr)) { samples[i] = 0.3 * Float(sin(2 * .pi * 440 * Double(i) / sr)) }
    var asbd = AudioStreamBasicDescription(mSampleRate: sr, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                                           mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0)
    var fmt: CMAudioFormatDescription?
    CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &fmt)
    var pos = 0, f = 0
    // picture and sound fed as each input takes more (the writer holds one back until the other is far enough along)
    while f < frames || pos < n {
      if writer.status == .failed { throw writer.error ?? RenderError("writer failed") }
      var fed = false
      if f < frames, vIn.isReadyForMoreMediaData {
        var pb: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
        CVPixelBufferLockBaseAddress(pb!, [])
        memset(CVPixelBufferGetBaseAddress(pb!)!, 128, CVPixelBufferGetBytesPerRow(pb!) * h)
        CVPixelBufferUnlockBaseAddress(pb!, [])
        guard adaptor.append(pb!, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps))) else { throw writer.error ?? RenderError("append") }
        f += 1; fed = true
        if f == frames { vIn.markAsFinished() }
      }
      if pos < n, aIn.isReadyForMoreMediaData {
        let k = min(4800, n - pos)
        var bb: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: k * 4, blockAllocator: nil, customBlockSource: nil, offsetToData: 0,
                                           dataLength: k * 4, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &bb)
        samples[pos..<pos + k].withUnsafeBytes { _ = CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: bb!, offsetIntoDestination: 0, dataLength: k * 4) }
        var sb: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: bb!, formatDescription: fmt!, sampleCount: k,
                                                             presentationTimeStamp: CMTime(value: CMTimeValue(pos), timescale: CMTimeScale(sr)), packetDescriptions: nil, sampleBufferOut: &sb)
        guard aIn.append(sb!) else { throw writer.error ?? RenderError("audio append") }
        pos += k; fed = true
        if pos == n { aIn.markAsFinished() }
      }
      if !fed { try await Task.sleep(for: .milliseconds(2)) }
    }
    await writer.finishWriting()
    if writer.status != .completed { throw writer.error ?? RenderError("writer didn't finish") }
  }
}
