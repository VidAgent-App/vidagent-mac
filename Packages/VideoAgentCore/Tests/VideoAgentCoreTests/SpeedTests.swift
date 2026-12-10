import Testing
import Foundation
import AVFoundation
@testable import VideoAgentCore

/// A piece's speed: its timeline length, where its footage plays, its sound stretched with the pitch kept, and the
/// timeline editor's speed changes.
@Suite(.serialized, .media) struct SpeedTests {   // (one at a time: its renders and reads, run beside every other suite's, starved the readers)
  private static let sr = 48_000.0

  private func sine(_ hz: Double, seconds: Double) -> [Float] {
    (0..<Int(seconds * Self.sr)).map { Float(0.3 * sin(2 * .pi * hz * Double($0) / Self.sr)) }
  }

  /// The tone's frequency from its zero crossings, away from the ends.
  private func pitch(_ s: [Float]) -> Double {
    let mid = s[(s.count / 10)..<(s.count * 9 / 10)]
    let ups = zip(mid, mid.dropFirst()).filter { $0 < 0 && $1 >= 0 }.count
    return Double(ups) / (Double(mid.count) / Self.sr)
  }

  @Test(arguments: [2.0, 0.5, 1.5])
  func stretchingKeepsThePitch(rate: Double) throws {
    let out = try TimeStretch.stretch(sine(440, seconds: 1), rate: rate, sampleRate: Self.sr)
    #expect(out.count == Int((Self.sr / rate).rounded()))
    #expect(abs(pitch(out) - 440) < 15, "pitch \(pitch(out)) at \(rate)x")
  }

  @Test func stretchingKeepsSoundsInPlace() throws {
    // a click half way through lands half way through the stretched sound, not late by the unit's latency
    var s = [Float](repeating: 0, count: Int(Self.sr))
    for i in 0..<240 { s[24_000 + i] = 0.8 * Float(sin(Double(i) / 240 * .pi)) }
    let out = try TimeStretch.stretch(s, rate: 2, sampleRate: Self.sr)
    let peak = out.indices.max { abs(out[$0]) < abs(out[$1]) }!
    #expect(abs(Double(peak) / Self.sr - 0.25) < 0.02, "click at \(Double(peak) / Self.sr) s")
  }

  @Test func theEditTimesPiecesBySpeed() throws {
    let doc = try JSONDecoder().decode(EditDocument.self, from: Data(#"""
      {"pieces":[{"clip":"a","in":10,"out":14,"speed":2},{"clip":"b","in":0,"out":3},{"clip":"c","in":0,"out":1,"speed":0.5}]}
      """#.utf8))
    #expect(doc.duration == 2 + 3 + 2)
    #expect(doc.pieceStarts == [0, 2, 5])
    #expect(doc.pieces[0].source(at: 1) == 12)
    #expect(doc.pieces[2].source(at: 1) == 0.5)
    // out of range: the edit's limits
    let wild = try JSONDecoder().decode(EditDocument.self, from: Data(#"{"pieces":[{"clip":"a","in":0,"out":1000,"speed":1000}]}"#.utf8))
    #expect(wild.pieces[0].rate == 100)
    #expect(wild.duration == 10)
  }

  @Test func theVoiceTrackPlaysAPieceAtItsSpeed() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("speed-\(UUID().uuidString).wav")
    defer { try? FileManager.default.removeItem(at: url) }
    let format = AVAudioFormat(standardFormatWithSampleRate: Self.sr, channels: 1)!
    let tone = sine(440, seconds: 2)
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(tone.count))!
    buffer.frameLength = buffer.frameCapacity
    for (i, v) in tone.enumerated() { buffer.floatChannelData![0][i] = v }
    try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
    let doc = try JSONDecoder().decode(EditDocument.self, from: Data(#"{"pieces":[{"clip":"t","in":0,"out":2,"speed":2},{"clip":"t","in":0,"out":1}]}"#.utf8))
    let voice = try await VoiceBuilder(doc: doc, asset: { _ in AVURLAsset(url: url) }).build()
    #expect(voice.samples.count == Int(2 * Self.sr))               // 1 s at 2x, then 1 s
    #expect(abs(pitch(Array(voice.samples.prefix(Int(Self.sr)))) - 440) < 15)
  }

  // MARK: Change audio pitch

  @Test(arguments: [2.0, 0.5])
  func changingThePitchMovesItWithTheSpeed(rate: Double) throws {
    let out = try TimeStretch.stretch(sine(440, seconds: 1), rate: rate, sampleRate: Self.sr, changePitch: true)
    #expect(out.count == Int((Self.sr / rate).rounded()))
    #expect(abs(pitch(out) - 440 * rate) < 15 * rate, "pitch \(pitch(out)) at \(rate)x")
  }

  /// A 2 s 440 Hz tone as a clip.
  private func toneFile() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("pitch-\(UUID().uuidString).wav")
    let format = AVAudioFormat(standardFormatWithSampleRate: Self.sr, channels: 1)!
    let tone = sine(440, seconds: 2)
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(tone.count))!
    buffer.frameLength = buffer.frameCapacity
    for (i, v) in tone.enumerated() { buffer.floatChannelData![0][i] = v }
    try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
    return url
  }

  /// The render's sound (VoiceBuilder, which the whole render and the chunked one both use) for one 2 s piece of the
  /// tone at `speed`, with Change audio pitch on or off: its length and its frequency, measured from the samples.
  @Test(arguments: [(2.0, false), (0.5, false), (2.0, true), (0.5, true), (1.0, true)])
  func theRenderHonoursChangeAudioPitch(speed: Double, on: Bool) async throws {
    let url = try toneFile()
    defer { try? FileManager.default.removeItem(at: url) }
    let doc = try JSONDecoder().decode(EditDocument.self, from: Data(#"{"pieces":[{"clip":"t","in":0,"out":2,"speed":\#(speed),"changePitch":\#(on)}]}"#.utf8))
    let voice = try await VoiceBuilder(doc: doc, asset: { _ in AVURLAsset(url: url) }).build()
    #expect(voice.samples.count == Int((2 / speed * Self.sr).rounded()))
    let want = on ? 440 * speed : 440, got = pitch(voice.samples)
    print("render: \(speed)x, Change audio pitch \(on ? "on" : "off"): \(voice.samples.count) samples, \(String(format: "%.1f", got)) Hz (want \(want))")
    #expect(abs(got - want) < 15 * max(1, speed), "\(got) Hz, want \(want)")
  }

  @Test func changeAudioPitchIsSavedAndFollowsSplitAndDuplicate() {
    var cut = TimelineCut(edit: edit)
    cut.setSpeed(0, 2)
    cut.setChangePitch(0, true)
    var out = cut.apply(to: edit)
    var pieces = out["pieces"] as! [[String: Any]]
    #expect(pieces[0]["changePitch"] as? Bool == true)
    #expect(pieces[1]["changePitch"] == nil)
    // read back, split and duplicated: both halves and the copy keep it
    var back = TimelineCut(edit: out)
    #expect(back.pieces[0].changePitch && !back.pieces[1].changePitch)
    let split = back.split(at: 1), duplicated = back.duplicate(1)
    #expect(split && duplicated)
    let kept = back.pieces.prefix(3).map(\.changePitch)
    #expect(kept == [true, true, true])
    // off again: the field goes, the edit as it was
    cut.setChangePitch(0, false)
    cut.setSpeed(0, 1)
    out = cut.apply(to: edit)
    pieces = out["pieces"] as! [[String: Any]]
    #expect(pieces == edit["pieces"] as! [[String: Any]])
    // a photo has no sound to change
    var photo = TimelineCut(edit: edit, photos: ["b"])
    photo.setChangePitch(1, true)
    #expect(!photo.pieces[1].changePitch)
  }

  @Test func anEditWithoutTheFieldKeepsThePitch() throws {
    let doc = try JSONDecoder().decode(EditDocument.self, from: Data(#"{"pieces":[{"clip":"a","in":0,"out":2,"speed":2}]}"#.utf8))
    #expect(!doc.pieces[0].pitchFollowsSpeed)
    #expect(!TimelineCut(edit: ["pieces": [["clip": "a", "in": 0.0, "out": 2.0, "speed": 2.0]]]).pieces[0].changePitch)
  }

  // MARK: the timeline editor

  private let edit: [String: Any] = [
    "pieces": [["clip": "a", "in": 0.0, "out": 4.0], ["clip": "b", "in": 0.0, "out": 4.0]],
    "texts": [["from": 5.0, "to": 6.0, "text": "on b"]],
  ]

  @Test func speedChangesTheLengthAndMovesWhatFollows() {
    var cut = TimelineCut(edit: edit)
    cut.setSpeed(0, 2)
    #expect(cut.duration == 6)
    #expect(cut.starts == [0, 2])
    let out = cut.apply(to: edit)
    let pieces = out["pieces"] as! [[String: Any]]
    #expect(pieces[0]["speed"] as? Double == 2)
    #expect(pieces[1]["speed"] == nil)
    // the text sat 1 s into b: it still does, now 2 s earlier on the timeline
    #expect((out["texts"] as! [[String: Any]])[0]["from"] as? Double == 3)
  }

  @Test func speedSnapsToTenthsWithinTheRange() {
    var cut = TimelineCut(edit: edit)
    cut.setSpeed(0, 2.34)
    #expect(cut.pieces[0].speed == 2.3)
    cut.setSpeed(0, 50)
    #expect(cut.pieces[0].speed == 40)                          // 4 s of footage: 40x leaves it the shortest length
    cut.setSpeed(0, 500)
    #expect(cut.pieces[0].speed == 40)
    cut.setSpeed(0, 0.01)
    #expect(cut.pieces[0].speed == 0.1)
    cut.setSpeed(0, 1)
    let same = cut.apply(to: edit)["pieces"] as! [[String: Any]] == edit["pieces"] as! [[String: Any]]
    #expect(same)
  }

  @Test func splittingAFastPieceCutsAtTheSameMoment() {
    var cut = TimelineCut(edit: edit)
    cut.setSpeed(0, 2)
    let split = cut.split(at: 1)                                 // 1 s on the timeline is 2 s into a
    #expect(split)
    #expect(cut.pieces[0].b == 2 && cut.pieces[1].a == 2)
    #expect(cut.pieces[1].speed == 2)
    #expect(cut.duration == 6)
  }

  @Test func itemsOnAFastPieceStayOnTheirMoment() {
    let fast: [String: Any] = [
      "pieces": [["clip": "a", "in": 0.0, "out": 4.0, "speed": 2.0], ["clip": "b", "in": 0.0, "out": 4.0]],
      "texts": [["from": 1.0, "to": 1.5, "text": "2 s into a"]],
    ]
    var cut = TimelineCut(edit: fast)
    cut.setSpeed(0, 1)                                           // back to normal: 2 s into a is at 2 s
    let out = cut.apply(to: fast)
    #expect((out["texts"] as! [[String: Any]])[0]["from"] as? Double == 2)
  }
}

private func == (a: [[String: Any]], b: [[String: Any]]) -> Bool { NSArray(array: a).isEqual(to: b) }

/// The renderer shows a fast piece's footage at its speed: the same source moment, earlier on the timeline.
@Test(.media) func aFastPieceShowsItsFootageAtItsSpeed() async throws {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent("va-speed-ramp-\(UUID().uuidString).mov")
  let out = FileManager.default.temporaryDirectory.appendingPathComponent("va-speed-out-\(UUID().uuidString).mp4")
  defer { try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: out) }
  try await writeRamp(url, seconds: 2)
  func doc(_ speed: Double) throws -> EditDocument {
    try JSONDecoder().decode(EditDocument.self, from: Data("""
    {"format": {"width": 180, "height": 320, "fps": 30}, "pieces": [{"clip": "c", "in": 0, "out": 2, "speed": \(speed)}]}
    """.utf8))
  }
  let fast = Renderer(try doc(2), media: ["c": url]), normal = Renderer(try doc(1), media: ["c": url])
  let fastHalf = brightness(try await fast.frame(at: 0.5, scale: 1))
  let normalOne = brightness(try await normal.frame(at: 1.0, scale: 1))
  let normalHalf = brightness(try await normal.frame(at: 0.5, scale: 1))
  #expect(abs(fastHalf - normalOne) < 6, "0.5 s at 2x is the 1 s frame: \(fastHalf) vs \(normalOne)")
  #expect(abs(fastHalf - normalHalf) > 20, "not the 0.5 s frame: \(fastHalf) vs \(normalHalf)")

  var o = RenderOptions(); o.audio = false
  _ = try await fast.render(to: out, options: o)
  let rendered = AVURLAsset(url: out)
  let seconds = try await rendered.loadTracks(withMediaType: .video).first?.load(.timeRange).duration.seconds ?? 0
  #expect(abs(seconds - 1) < 0.05)
}

/// The image's mean brightness, 0–255.
private func brightness(_ image: CGImage) -> Double {
  var px: [UInt8] = [0, 0, 0, 0]
  let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  ctx.interpolationQuality = .medium
  ctx.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
  return (Double(px[0]) + Double(px[1]) + Double(px[2])) / 3
}

/// A clip whose grey brightens steadily (40 → 220) over `seconds`, so a frame says its time. Picture only.
private func writeRamp(_ url: URL, seconds: Double) async throws {
  let w = 180, h = 320, fps = 30
  let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
  let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [
    AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h])
  let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vIn, sourcePixelBufferAttributes: [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
  vIn.expectsMediaDataInRealTime = false
  writer.add(vIn)
  guard writer.startWriting() else { throw writer.error ?? RenderError("writer failed") }
  writer.startSession(atSourceTime: .zero)
  let frames = Int(seconds * Double(fps))
  for f in 0..<frames {
    while !vIn.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
    var pb: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
    CVPixelBufferLockBaseAddress(pb!, [])
    memset(CVPixelBufferGetBaseAddress(pb!)!, Int32(40 + 180 * f / frames), CVPixelBufferGetBytesPerRow(pb!) * h)
    CVPixelBufferUnlockBaseAddress(pb!, [])
    guard adaptor.append(pb!, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps))) else {
      throw writer.error ?? RenderError("video append failed")
    }
  }
  vIn.markAsFinished()
  await writer.finishWriting()                      // awaited: a blocked shared thread can stall the whole run
  if writer.status != .completed { throw writer.error ?? RenderError("writer didn't finish") }
}
