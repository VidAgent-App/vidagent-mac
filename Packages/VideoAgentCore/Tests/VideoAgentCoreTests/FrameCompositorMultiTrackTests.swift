import AVFoundation
import CoreImage
import Foundation
import Testing
@testable import VideoAgentCore

/// Multi-resolution cuts split each footage shape onto its own composition video track.
/// Because AVFoundation drops trailing empty ranges at a track's end, a single instruction listing every track keeps handing out
/// track 1's held last frame past its end; per-range instructions (`FrameCompositor.instructions(for:duration:draw:)`) require
/// only the active track for each stretch, so playback across cuts into another resolution draws the new clip's own pixels.
@Suite(.serialized)
struct FrameCompositorMultiTrackTests {
  private static func writeClip(_ url: URL, w: Int, h: Int, seconds: Int, bgra: (UInt8, UInt8, UInt8)) async throws {
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
      AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
    ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
      kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
    ])
    writer.add(input)
    try #require(writer.startWriting())
    writer.startSession(atSourceTime: .zero)
    for f in 0..<(seconds * 30) {
      while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
      var pb: CVPixelBuffer?
      CVPixelBufferPoolCreatePixelBuffer(nil, try #require(adaptor.pixelBufferPool), &pb)
      let buffer = try #require(pb)
      CVPixelBufferLockBaseAddress(buffer, [])
      let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
      let row = CVPixelBufferGetBytesPerRow(buffer)
      for y in 0..<h {
        for x in 0..<w {
          let p = base + y * row + x * 4
          p[0] = bgra.0; p[1] = bgra.1; p[2] = bgra.2; p[3] = 255
        }
      }
      CVPixelBufferUnlockBaseAddress(buffer, [])
      try #require(adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: 30)))
    }
    input.markAsFinished()
    await writer.finishWriting()
    try #require(writer.status == .completed, "writer failed: \(String(describing: writer.error))")
  }

  private static func writeSilentAudio(_ url: URL, seconds: Int, sampleRate: UInt32 = 44100) throws {
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let dataSize = sampleRate * UInt32(seconds) * 2
    var wav = Data(capacity: 44 + Int(dataSize))
    func appendLE(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { wav.append(contentsOf: $0) } }
    func appendLE16(_ v: UInt16) { var x = v.littleEndian; withUnsafeBytes(of: &x) { wav.append(contentsOf: $0) } }
    wav.append(contentsOf: "RIFF".utf8); appendLE(36 + dataSize)
    wav.append(contentsOf: "WAVEfmt ".utf8); appendLE(16)
    appendLE16(1); appendLE16(1); appendLE(sampleRate); appendLE(sampleRate * 2); appendLE16(2); appendLE16(16)
    wav.append(contentsOf: "data".utf8); appendLE(dataSize)
    wav.append(Data(count: Int(dataSize)))
    try wav.write(to: url)
  }

  private static func middleRGB(_ image: CIImage) -> [Double] {
    let e = image.extent
    let box = CGRect(x: e.midX - e.width * 0.1, y: e.midY - e.height * 0.1, width: e.width * 0.2, height: e.height * 0.2)
    let avg = image.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: box)])
    var px = [UInt8](repeating: 0, count: 4)
    PictureColor.context.render(avg, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: PictureColor.delivery)
    return px.prefix(3).map(Double.init)
  }

  private static func isRed(_ c: [Double]) -> Bool { c[0] > c[2] + 60 && c[0] > c[1] + 30 }
  private static func isBlue(_ c: [Double]) -> Bool { c[2] > c[0] + 60 && c[2] > c[1] + 30 }

  private final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [(time: Double, rgb: [Double]?, size: CGSize?)] = []
    func add(_ img: CIImage?, at t: CMTime) {
      let rgb = img.map(FrameCompositorMultiTrackTests.middleRGB)
      lock.lock(); entries.append((t.seconds, rgb, img?.extent.size)); lock.unlock()
    }
    var frames: [(time: Double, rgb: [Double]?, size: CGSize?)] { lock.lock(); defer { lock.unlock() }; return entries }
  }

  @Test func playingAcrossMultiResolutionCutShowsSecondClipNotHeldFirstFrame() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("fc-multires-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let redURL = root.appendingPathComponent("red.mov")
    let blueURL = root.appendingPathComponent("blue.mov")
    // Two portrait shapes like Talking (1080x1920) then Blue clip (360x640 at 0.5x):
    try await Self.writeClip(redURL, w: 216, h: 384, seconds: 2, bgra: (30, 30, 220))
    try await Self.writeClip(blueURL, w: 144, h: 256, seconds: 1, bgra: (220, 40, 30))

    let comp = AVMutableComposition()
    let t1 = try #require(comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid))
    let t2 = try #require(comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid))
    let redAsset = AVURLAsset(url: redURL), blueAsset = AVURLAsset(url: blueURL)
    let redTrack = try #require(try await redAsset.loadTracks(withMediaType: .video).first)
    let blueTrack = try #require(try await blueAsset.loadTracks(withMediaType: .video).first)
    let two = CMTime(seconds: 2, preferredTimescale: 600)
    let one = CMTime(seconds: 1, preferredTimescale: 600)
    try t1.insertTimeRange(CMTimeRange(start: .zero, duration: two), of: redTrack, at: .zero)
    t2.insertEmptyTimeRange(CMTimeRange(start: .zero, duration: two))
    try t2.insertTimeRange(CMTimeRange(start: .zero, duration: one), of: blueTrack, at: two)
    t1.insertEmptyTimeRange(CMTimeRange(start: two, duration: one))
    comp.scaleTimeRange(CMTimeRange(start: two, duration: one), toDuration: two)

    let render = CGSize(width: 216, height: 384)
    let vc = FrameCompositor.composition(renderSize: render)
    let recorded = Recorder()
    let segments = [
      FrameCompositor.Segment(timeRange: CMTimeRange(start: .zero, duration: two), trackID: t1.trackID),
      FrameCompositor.Segment(timeRange: CMTimeRange(start: two, duration: two), trackID: t2.trackID),
    ]
    vc.instructions = FrameCompositor.instructions(for: segments, duration: comp.duration) { frame in
      recorded.add(frame.source, at: frame.time)
      guard let src = frame.source else { return nil }
      return src.transformed(by: CGAffineTransform(scaleX: render.width / src.extent.width, y: render.height / src.extent.height))
    }

    let valid = try await vc.isValid(for: comp, timeRange: CMTimeRange(start: .zero, duration: comp.duration), validationDelegate: nil)
    #expect(valid, "per-range instructions must form a valid AVVideoComposition")
    let built = vc.instructions.compactMap { $0 as? FrameCompositor.Instruction }
    #expect(built.count == 2)
    #expect(built[0].tracks == [t1.trackID])
    #expect(built[1].tracks == [t2.trackID])

    // Random-access stills on both sides of the cut:
    let g = AVAssetImageGenerator(asset: comp)
    g.videoComposition = vc
    g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
    let still1 = Self.middleRGB(CIImage(cgImage: try await g.image(at: CMTime(seconds: 1, preferredTimescale: 600)).image))
    let still2 = Self.middleRGB(CIImage(cgImage: try await g.image(at: CMTime(seconds: 3, preferredTimescale: 600)).image))
    #expect(Self.isRed(still1), "still at 1 s expected red, got \(still1)")
    #expect(Self.isBlue(still2), "still at 3 s expected blue, got \(still2)")

    // Continuous playback across the 2 s cut:
    let beforePlay = recorded.frames.count
    let item = await AVPlayerItem(asset: comp)
    item.videoComposition = vc
    item.add(AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]))
    let player = AVPlayer(playerItem: item)
    await MainActor.run { player.isMuted = true }
    await player.seek(to: CMTime(seconds: 1.5, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    await MainActor.run { player.play() }
    for _ in 0..<250 where !recorded.frames.dropFirst(beforePlay).contains(where: { $0.time > 2.6 }) {
      try await Task.sleep(for: .milliseconds(20))
    }
    await MainActor.run { player.pause() }

    let frames = Array(recorded.frames.dropFirst(beforePlay))
    let beforeCut = frames.filter { $0.time < 1.95 }
    let afterCut = frames.filter { $0.time > 2.1 }
    #expect(!beforeCut.isEmpty, "expected frames before the 2 s cut, got \(frames.map(\.time))")
    #expect(!afterCut.isEmpty, "expected frames after the 2 s cut, got \(frames.map(\.time))")
    for f in beforeCut {
      let rgb = try #require(f.rgb, "before cut at \(f.time) s got nil frame")
      #expect(Self.isRed(rgb), "before cut at \(f.time) s expected red, got \(rgb) (size \(String(describing: f.size)))")
    }
    for f in afterCut {
      let rgb = try #require(f.rgb, "after cut at \(f.time) s got nil frame")
      #expect(Self.isBlue(rgb), "after cut at \(f.time) s expected blue clip 2, got \(rgb) (size \(String(describing: f.size)))")
    }
  }

  @Test func threePieceCutWithGapAndTrailingAudioIsValidAndPlaysBackToFirstTrack() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("fc-multires-3p-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let redURL = root.appendingPathComponent("red.mov")
    let blueURL = root.appendingPathComponent("blue.mov")
    let audioURL = root.appendingPathComponent("tail.wav")
    try await Self.writeClip(redURL, w: 216, h: 384, seconds: 2, bgra: (30, 30, 220))
    try await Self.writeClip(blueURL, w: 144, h: 256, seconds: 2, bgra: (220, 40, 30))
    try Self.writeSilentAudio(audioURL, seconds: 1)

    let comp = AVMutableComposition()
    let t1 = try #require(comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid))
    let t2 = try #require(comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid))
    let a1 = try #require(comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid))
    let redAsset = AVURLAsset(url: redURL), blueAsset = AVURLAsset(url: blueURL), audioAsset = AVURLAsset(url: audioURL)
    let redTrack = try #require(try await redAsset.loadTracks(withMediaType: .video).first)
    let blueTrack = try #require(try await blueAsset.loadTracks(withMediaType: .video).first)
    let audioTrack = try #require(try await audioAsset.loadTracks(withMediaType: .audio).first)
    func s(_ sec: Double) -> CMTime { CMTime(seconds: sec, preferredTimescale: 600) }

    // 0..1.5 red (t1), 1.5..2.5 gap (photo), 2.5..4.0 blue (t2), 4.0..5.5 red (t1), 5.5..6.5 audio-only tail
    try t1.insertTimeRange(CMTimeRange(start: .zero, duration: s(1.5)), of: redTrack, at: .zero)
    t2.insertEmptyTimeRange(CMTimeRange(start: .zero, duration: s(1.5)))
    t1.insertEmptyTimeRange(CMTimeRange(start: s(1.5), duration: s(1.0)))
    t2.insertEmptyTimeRange(CMTimeRange(start: s(1.5), duration: s(1.0)))
    try t2.insertTimeRange(CMTimeRange(start: .zero, duration: s(1.5)), of: blueTrack, at: s(2.5))
    t1.insertEmptyTimeRange(CMTimeRange(start: s(2.5), duration: s(1.5)))
    try t1.insertTimeRange(CMTimeRange(start: .zero, duration: s(1.5)), of: redTrack, at: s(4.0))
    t2.insertEmptyTimeRange(CMTimeRange(start: s(4.0), duration: s(1.5))) // dropped by AVFoundation
    try a1.insertTimeRange(CMTimeRange(start: .zero, duration: s(1.0)), of: audioTrack, at: s(5.5))

    let render = CGSize(width: 216, height: 384)
    let vc = FrameCompositor.composition(renderSize: render)
    let recorded = Recorder()
    let segments = [
      FrameCompositor.Segment(timeRange: CMTimeRange(start: .zero, duration: s(1.5)), trackID: t1.trackID),
      FrameCompositor.Segment(timeRange: CMTimeRange(start: s(1.5), duration: s(1.0)), trackID: nil),
      FrameCompositor.Segment(timeRange: CMTimeRange(start: s(2.5), duration: s(1.5)), trackID: t2.trackID),
      FrameCompositor.Segment(timeRange: CMTimeRange(start: s(4.0), duration: s(1.5)), trackID: t1.trackID),
    ]
    vc.instructions = FrameCompositor.instructions(for: segments, duration: comp.duration) { frame in
      recorded.add(frame.source, at: frame.time)
      guard let src = frame.source else { return nil }
      return src.transformed(by: CGAffineTransform(scaleX: render.width / src.extent.width, y: render.height / src.extent.height))
    }

    let built = vc.instructions.compactMap { $0 as? FrameCompositor.Instruction }
    #expect(built.count == 5, "expected trailing audio-only gap instruction past last video clip")
    #expect(built.last?.tracks == [])
    #expect(comp.duration == s(6.5))

    let valid = try await vc.isValid(for: comp, timeRange: CMTimeRange(start: .zero, duration: comp.duration), validationDelegate: nil)
    #expect(valid)

    let g = AVAssetImageGenerator(asset: comp)
    g.videoComposition = vc
    g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
    #expect(Self.isRed(Self.middleRGB(CIImage(cgImage: try await g.image(at: s(0.75)).image))))
    let gap = Self.middleRGB(CIImage(cgImage: try await g.image(at: s(2.0)).image))
    #expect(gap.allSatisfy { $0 < 10 }, "gap at 2 s should be black, got \(gap)")
    #expect(Self.isBlue(Self.middleRGB(CIImage(cgImage: try await g.image(at: s(3.25)).image))))
    #expect(Self.isRed(Self.middleRGB(CIImage(cgImage: try await g.image(at: s(4.75)).image))))
    let tail = Self.middleRGB(CIImage(cgImage: try await g.image(at: s(6.0)).image))
    #expect(tail.allSatisfy { $0 < 10 }, "trailing audio-only stretch at 6 s should be black, got \(tail)")

    // Play from blue (t2, ending at 4.0 s) back into red (t1, 4.0..5.5 s) and into the trailing audio-only stretch (5.5..6.5 s):
    let beforePlay = recorded.frames.count
    let item = await AVPlayerItem(asset: comp)
    item.videoComposition = vc
    item.add(AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]))
    let player = AVPlayer(playerItem: item)
    await MainActor.run { player.isMuted = true }
    await player.seek(to: s(3.5), toleranceBefore: .zero, toleranceAfter: .zero)
    await MainActor.run { player.play() }
    for _ in 0..<350 where !recorded.frames.dropFirst(beforePlay).contains(where: { $0.time > 5.75 }) {
      try await Task.sleep(for: .milliseconds(20))
    }
    await MainActor.run { player.pause() }

    let frames = Array(recorded.frames.dropFirst(beforePlay))
    let inBlue = frames.filter { $0.time < 3.95 }
    let backInRed = frames.filter { $0.time > 4.1 && $0.time < 5.4 }
    let inTrailingAudio = frames.filter { $0.time > 5.6 }
    #expect(!inBlue.isEmpty && !backInRed.isEmpty && !inTrailingAudio.isEmpty, "played times: \(frames.map(\.time))")
    for f in inBlue { #expect(Self.isBlue(try #require(f.rgb))) }
    for f in backInRed { #expect(Self.isRed(try #require(f.rgb)), "at \(f.time) s expected red after blue ended, got \(String(describing: f.rgb))") }
    for f in inTrailingAudio { #expect(f.rgb == nil, "at \(f.time) s trailing audio-only stretch expected nil source, got \(String(describing: f.rgb))") }
  }

  @Test func instructionsCoalesceAdjacentSameTrackFillGapsAndClampToDuration() {
    func s(_ sec: Double) -> CMTime { CMTime(seconds: sec, preferredTimescale: 600) }
    let draw: (FrameCompositor.Frame) -> CIImage? = { $0.source }

    // Same-track adjacent pieces collapse into one instruction; trailing gap fills to duration.
    let same = FrameCompositor.instructions(for: [
      .init(timeRange: CMTimeRange(start: .zero, duration: s(2)), trackID: 1),
      .init(timeRange: CMTimeRange(start: s(2), duration: s(3)), trackID: 1),
    ], duration: s(7), draw: draw)
    #expect(same.count == 2)
    #expect(same[0].timeRange == CMTimeRange(start: .zero, duration: s(5)))
    #expect(same[0].tracks == [1])
    #expect(same[1].timeRange == CMTimeRange(start: s(5), duration: s(2)))
    #expect(same[1].tracks == [])

    // Trailing segment past composition duration is clamped/dropped cleanly.
    let clamped = FrameCompositor.instructions(for: [
      .init(timeRange: CMTimeRange(start: .zero, duration: s(2)), trackID: 1),
      .init(timeRange: CMTimeRange(start: s(2), duration: s(3)), trackID: 2),
      .init(timeRange: CMTimeRange(start: s(5), duration: s(2)), trackID: nil),
    ], duration: s(4), draw: draw)
    #expect(clamped.count == 2)
    #expect(clamped[0].timeRange == CMTimeRange(start: .zero, duration: s(2)))
    #expect(clamped[0].tracks == [1])
    #expect(clamped[1].timeRange == CMTimeRange(start: s(2), duration: s(2)))
    #expect(clamped[1].tracks == [2])

    // Indefinite and non-numeric segments are ignored instead of claiming the rest of the timeline.
    let filtered = FrameCompositor.instructions(for: [
      .init(timeRange: CMTimeRange(start: .zero, duration: .indefinite), trackID: 1),
      .init(timeRange: CMTimeRange(start: .indefinite, duration: s(1)), trackID: 1),
      .init(timeRange: CMTimeRange(start: .zero, duration: .positiveInfinity), trackID: 1),
      .init(timeRange: CMTimeRange(start: .positiveInfinity, duration: s(1)), trackID: 1),
      .init(timeRange: .invalid, trackID: 1),
      .init(timeRange: CMTimeRange(start: s(1), duration: s(2)), trackID: 2),
    ], duration: s(4), draw: draw)
    #expect(filtered.count == 3)
    #expect(filtered[0].timeRange == CMTimeRange(start: .zero, duration: s(1)))
    #expect(filtered[0].tracks == [])
    #expect(filtered[1].timeRange == CMTimeRange(start: s(1), duration: s(2)))
    #expect(filtered[1].tracks == [2])
    #expect(filtered[2].timeRange == CMTimeRange(start: s(3), duration: s(1)))
    #expect(filtered[2].tracks == [])

    let onlyIndefinite = FrameCompositor.instructions(for: [
      .init(timeRange: CMTimeRange(start: .zero, duration: .indefinite), trackID: 1),
    ], duration: s(2), draw: draw)
    #expect(onlyIndefinite.count == 1)
    #expect(onlyIndefinite[0].timeRange == CMTimeRange(start: .zero, duration: s(2)))
    #expect(onlyIndefinite[0].tracks == [])

    // Zero or invalid duration yields no instructions.
    #expect(FrameCompositor.instructions(for: [.init(timeRange: CMTimeRange(start: .zero, duration: s(1)), trackID: 1)], duration: .zero, draw: draw).isEmpty)
    #expect(FrameCompositor.instructions(for: [], duration: .invalid, draw: draw).isEmpty)
  }

  @Test func mixedTimescaleInstructionsAreContiguousAndValidForAVVideoComposition() async throws {
    let draw: (FrameCompositor.Frame) -> CIImage? = { $0.source }

    func verify(_ segments: [FrameCompositor.Segment], duration: CMTime, label: String) async throws {
      let vc = FrameCompositor.composition(renderSize: CGSize(width: 216, height: 384))
      let built = FrameCompositor.instructions(for: segments, duration: duration, draw: draw)
      #expect(!built.isEmpty, "\(label): expected non-empty instructions")
      #expect(built.first?.timeRange.start == .zero, "\(label): first instruction must start at zero")
      for i in 0..<(built.count - 1) {
        #expect(built[i].timeRange.end == built[i + 1].timeRange.start, "\(label): gap/overlap at index \(i)")
      }
      #expect(try #require(built.last).timeRange.end >= duration, "\(label): last instruction must reach duration")
      vc.instructions = built
      let valid = try await vc.isValid(for: AVMutableComposition(), timeRange: CMTimeRange(start: .zero, duration: duration), validationDelegate: nil)
      #expect(valid, "\(label): AVVideoComposition.isValid failed")
    }

    // Specific case where LCM(1_000_000_000, 44100) overflows Int32.max and unchained CMTimeRange(start:end:) fails isValid:
    let t1 = CMTime(value: 1_500_000_001, timescale: 1_000_000_000)
    let t2 = CMTime(value: 132_301, timescale: 44100)
    let d44 = CMTime(value: 200_000, timescale: 44100)
    try await verify([
      .init(timeRange: CMTimeRange(start: .zero, end: t1), trackID: 1),
      .init(timeRange: CMTimeRange(start: t1, end: t2), trackID: 2),
    ], duration: d44, label: "1e9-and-44100-three-part")

    // Sweep across both round-up and round-down boundary combinations in both timescale orders:
    for i in 1...40 {
      let s1 = CMTime(value: Int64(1_000_000_000 + i * 7), timescale: 1_000_000_000)
      let dur44 = CMTime(value: Int64(88_200 + i * 3), timescale: 44100)
      try await verify([
        .init(timeRange: CMTimeRange(start: .zero, end: s1), trackID: 1),
        .init(timeRange: CMTimeRange(start: s1, end: dur44), trackID: 2),
      ], duration: dur44, label: "1e9-into-44100-\(i)")

      let s44 = CMTime(value: Int64(44_100 + i * 3), timescale: 44100)
      let dur1e9 = CMTime(value: Int64(2_000_000_000 + i * 7), timescale: 1_000_000_000)
      try await verify([
        .init(timeRange: CMTimeRange(start: .zero, end: s44), trackID: 1),
        .init(timeRange: CMTimeRange(start: s44, end: dur1e9), trackID: 2),
      ], duration: dur1e9, label: "44100-into-1e9-\(i)")
    }
  }
}
