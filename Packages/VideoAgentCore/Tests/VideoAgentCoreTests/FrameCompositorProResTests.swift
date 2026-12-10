import AVFoundation
import CoreImage
import Foundation
import Testing
@testable import VideoAgentCore

/// ProRes and HEVC-with-alpha footage through the compositor the Mac editor's preview draws every frame with. Offered the
/// 8-bit-with-alpha tri-planar format (v0a8), ProRes picked it under a player and HEVC with alpha everywhere, and Core
/// Image drew those frames as nothing: a ProRes talking head played black in the Mac preview while the saved video was
/// right. And HDR ProRes (what an iPhone films ProRes HDR as) handed over 10-bit, as the renderer reads it, not banded
/// down to 8-bit BGRA.
@Suite(.serialized, .media)
struct FrameCompositorProResTests {
  /// A clip in `codec` of `seconds` filled with `bgra`, its left half see-through when `alpha` (ProRes 4444, HEVC with alpha).
  private static func writeClip(_ url: URL, codec: AVVideoCodecType, w: Int, h: Int, seconds: Int, bgra: (UInt8, UInt8, UInt8), alpha: Bool = false) async throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: codec, AVVideoWidthKey: w, AVVideoHeightKey: h])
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
          let clear = alpha && x < w / 2
          p[0] = clear ? 0 : bgra.0; p[1] = clear ? 0 : bgra.1; p[2] = clear ? 0 : bgra.2; p[3] = clear ? 0 : 255
        }
      }
      CVPixelBufferUnlockBaseAddress(buffer, [])
      try #require(adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: 30)))
    }
    input.markAsFinished()
    await writer.finishWriting()
    try #require(writer.status == .completed, "writer failed: \(String(describing: writer.error))")
  }

  /// The average RGBA of a box of `image` around (fx, fy), as fractions of its extent.
  private static func rgba(_ image: CIImage, fx: Double = 0.5, fy: Double = 0.5) -> [Double] {
    let e = image.extent
    let box = CGRect(x: e.minX + e.width * (fx - 0.1), y: e.minY + e.height * (fy - 0.1), width: e.width * 0.2, height: e.height * 0.2)
    let avg = image.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: box)])
    var px = [UInt8](repeating: 0, count: 4)
    PictureColor.context.render(avg, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: PictureColor.delivery)
    return px.map(Double.init)
  }

  private final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    /// Each source's middle, its left fifth (see-through in a clip with alpha) and its right fifth (opaque).
    private var seen: [Sampled] = []
    func add(_ img: CIImage?) {
      let entry = Sampled(source: img.map { FrameCompositorProResTests.rgba($0) }, left: img.map { FrameCompositorProResTests.rgba($0, fx: 0.2) },
                          right: img.map { FrameCompositorProResTests.rgba($0, fx: 0.8) })
      lock.lock(); seen.append(entry); lock.unlock()
    }
    var frames: [Sampled] { lock.lock(); defer { lock.unlock() }; return seen }
  }
  struct Sampled { let source: [Double]?, left: [Double]?, right: [Double]? }

  /// `url` in a composition drawn by FrameCompositor, and what records each source the draw is handed.
  private static func composed(_ url: URL) async throws -> (comp: AVMutableComposition, track: AVMutableCompositionTrack, vc: AVMutableVideoComposition, recorded: Recorder) {
    let asset = AVURLAsset(url: url)
    let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
    let comp = AVMutableComposition()
    let t = try #require(comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid))
    try t.insertTimeRange(CMTimeRange(start: .zero, duration: try await asset.load(.duration)), of: track, at: .zero)
    let render = CGSize(width: 160, height: 90)
    let vc = FrameCompositor.composition(renderSize: render)
    let recorded = Recorder()
    vc.instructions = FrameCompositor.instructions(for: [.init(timeRange: CMTimeRange(start: .zero, duration: comp.duration), trackID: t.trackID)],
                                                   duration: comp.duration) { frame in
      recorded.add(frame.source)
      guard let src = frame.source else { return nil }
      return src.transformed(by: CGAffineTransform(scaleX: render.width / src.extent.width, y: render.height / src.extent.height))
    }
    return (comp, t, vc, recorded)
  }

  /// The sources the draw is handed while `url` plays through FrameCompositor in a player, as the editor's preview plays
  /// it. (A player, not a reader: a reader is handed ProRes as BGRA, a player in the 8-bit-with-alpha format when it's
  /// offered.)
  private static func played(_ url: URL) async throws -> [Sampled] {
    let (comp, _, vc, recorded) = try await composed(url)
    let item = await AVPlayerItem(asset: comp)
    item.videoComposition = vc
    item.add(AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]))
    let player = AVPlayer(playerItem: item)
    await MainActor.run { player.isMuted = true }
    await player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
    await MainActor.run { player.play() }
    for _ in 0..<250 where recorded.frames.count < 10 { try await Task.sleep(for: .milliseconds(20)) }
    await MainActor.run { player.pause() }
    return recorded.frames
  }

  /// The sources the draw is handed while a reader reads `url` through FrameCompositor (as a still or a save reads one).
  private static func read(_ url: URL) async throws -> [Sampled] {
    let (comp, t, vc, recorded) = try await composed(url)
    let reader = try AVAssetReader(asset: comp)
    let out = AVAssetReaderVideoCompositionOutput(videoTracks: [t], videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    out.videoComposition = vc
    reader.add(out)
    try #require(reader.startReading())
    while out.copyNextSampleBuffer() != nil {}
    #expect(reader.status == .completed, "read failed: \(String(describing: reader.error))")
    return recorded.frames
  }

  @Test func proRes422FramesAreDrawnNotBlack() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("fc-prores-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("red-422.mov")
    try await Self.writeClip(url, codec: .proRes422, w: 320, h: 180, seconds: 1, bgra: (30, 30, 220))

    let frames = try await Self.played(url)
    #expect(!frames.isEmpty, "the player drew no frames")
    for (i, f) in frames.enumerated() {
      let c = try #require(f.source, "frame \(i): no source")
      #expect(c[0] > 150 && c[2] < 90 && c[3] > 250, "frame \(i): the ProRes frame should draw red and opaque, got \(c)")
    }
  }

  @Test func proRes4444KeepsItsAlphaWhilePlaying() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("fc-prores-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("blue-4444.mov")
    try await Self.writeClip(url, codec: .proRes4444, w: 320, h: 180, seconds: 1, bgra: (220, 40, 30), alpha: true)

    let frames = try await Self.played(url)
    #expect(!frames.isEmpty, "the player drew no frames")
    for (i, f) in frames.enumerated() {
      let solid = try #require(f.right, "frame \(i): no source"), clear = try #require(f.left)
      #expect(solid[2] > 150 && solid[3] > 250, "frame \(i): the opaque half should draw blue, got \(solid)")
      #expect(clear[3] < 10, "frame \(i): the see-through half should stay see-through, got \(clear)")
    }
  }

  /// HEVC with alpha (what the app writes a graphic as, GraphicExport) took the 8-bit-with-alpha format even in a reader,
  /// and drew as nothing: all of it, not only its see-through half.
  @Test func hevcWithAlphaIsDrawnWithItsAlpha() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("fc-prores-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("blue-hevc-alpha.mov")
    try await Self.writeClip(url, codec: .hevcWithAlpha, w: 320, h: 180, seconds: 1, bgra: (220, 40, 30), alpha: true)

    let frames = try await Self.read(url)
    #expect(!frames.isEmpty)
    for (i, f) in frames.enumerated() {
      let solid = try #require(f.right, "frame \(i): no source"), clear = try #require(f.left)
      #expect(solid[2] > 150 && solid[3] > 250, "frame \(i): the opaque half should draw blue, got \(solid)")
      #expect(clear[3] < 10, "frame \(i): the see-through half should stay see-through, got \(clear)")
    }
  }

  @Test func sourceFormatsLeaveOutTheTriPlanarAlphaFormat() {
    #expect(!FrameCompositor.sourceFormats.contains(kCVPixelFormatType_420YpCbCr8VideoRange_8A_TriPlanar))
    #expect(FrameCompositor.sourceFormats.contains(kCVPixelFormatType_32BGRA))
    // (10-bit 4:2:2 for ProRes 422; never 4:4:4, which ProRes 4444 picks and loses its alpha in)
    #expect(FrameCompositor.sourceFormats.contains(kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange))
    #expect(!FrameCompositor.sourceFormats.contains(kCVPixelFormatType_444YpCbCr10BiPlanarVideoRange))
    #expect(!FrameCompositor.sourceFormats.contains(kCVPixelFormatType_4444AYpCbCr16))
  }

  // MARK: HDR ProRes

  /// An HDR ProRes clip played through the compositor, as the editor's preview plays it: every frame it draws is the
  /// renderer's picture of that clip, tone-mapped by the same table (a wrong matrix or range in reading its 10-bit 4:2:2
  /// frames would show here; that they keep their 10 bits is hdrProResKeepsItsTenBitSteps').
  @Test(arguments: [HDRClip.Kind.hlg, .pq]) func hdrProResPlaysAsTheRendererReadsIt(kind: HDRClip.Kind) async throws {
    let root = try HDRFootageTests.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let clip = root.appendingPathComponent("hdr-prores.mov")
    try await HDRClip.write(clip, seconds: 2, kind: kind, proRes: true)
    let rendered = HDRFootageTests.patches(try await Renderer(try HDRFootageTests.doc(), media: ["c": clip]).frame(at: 1, scale: 1))
    await HDRToneMap.prepare([kind == .pq ? .pq : .hlg])

    let asset = AVURLAsset(url: clip)
    let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
    let comp = AVMutableComposition()
    let t = try #require(comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid))
    try t.insertTimeRange(CMTimeRange(start: .zero, duration: try await asset.load(.duration)), of: track, at: .zero)
    let drawn = HDRFootageTests.Drawn()
    let vc = FrameCompositor.composition(renderSize: CGSize(width: HDRClip.width, height: HDRClip.height))
    vc.instructions = FrameCompositor.instructions(for: [.init(timeRange: CMTimeRange(start: .zero, duration: comp.duration), trackID: t.trackID)],
                                                   duration: comp.duration) { frame in
      if let s = frame.source { drawn.add(s, at: frame.time) }
      return frame.source
    }
    let item = await AVPlayerItem(asset: comp)
    item.videoComposition = vc
    item.add(AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]))
    let player = AVPlayer(playerItem: item)
    await MainActor.run { player.isMuted = true }
    await player.seek(to: CMTime(seconds: 0.5, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    await MainActor.run { player.play() }
    try await drawn.wait(for: 6)
    await MainActor.run { player.pause() }

    // The greys within 3 levels, the colours within 6. Not the ±4 of the HEVC tests: the preview reads ProRes's own 4:2:2
    // chroma, the renderer has the decoder make 4:2:0 of it first, and the two differ a little. A wrong matrix or range
    // is tens of levels.
    let greys = HDRClip.greys.count
    func close(_ got: [[Int]]) -> Bool {
      zip(got, rendered).enumerated().allSatisfy { k, pq in zip(pq.0, pq.1).allSatisfy { abs($0 - $1) <= (k < greys ? 3 : 6) } }
    }
    for (i, f) in drawn.frames.enumerated() {
      #expect(close(f.patches), "frame \(i + 1) at \(f.time) s: \(f.patches); the renderer reads \(rendered)")
    }
  }

  /// A smooth ramp of HDR ProRes, played: the tone-mapped picture keeps the clip's 10-bit steps. Read as 8-bit BGRA (the
  /// format ProRes picked before 10-bit 4:2:2 was offered), a ramp has at most 256 steps, and a sky or a wall bands.
  @Test func hdrProResKeepsItsTenBitSteps() async throws {
    let root = try HDRFootageTests.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let clip = root.appendingPathComponent("ramp.mov")
    try await Self.writeRamp(clip)
    await HDRToneMap.prepare([.hlg])

    let asset = AVURLAsset(url: clip)
    let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
    let comp = AVMutableComposition()
    let t = try #require(comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid))
    try t.insertTimeRange(CMTimeRange(start: .zero, duration: try await asset.load(.duration)), of: track, at: .zero)
    let steps = Steps()
    let vc = FrameCompositor.composition(renderSize: CGSize(width: Self.rampWidth, height: 16))
    vc.instructions = FrameCompositor.instructions(for: [.init(timeRange: CMTimeRange(start: .zero, duration: comp.duration), trackID: t.trackID)],
                                                   duration: comp.duration) { frame in
      if let s = frame.source { steps.add(s) }
      return frame.source
    }
    let item = await AVPlayerItem(asset: comp)
    item.videoComposition = vc
    item.add(AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]))
    let player = AVPlayer(playerItem: item)
    await MainActor.run { player.isMuted = true }
    await MainActor.run { player.play() }
    for _ in 0..<500 where steps.counts.count < 3 { try await Task.sleep(for: .milliseconds(20)) }
    await MainActor.run { player.pause() }

    let counts = steps.counts
    try #require(!counts.isEmpty, "the player drew no frames")
    for (i, n) in counts.enumerated() {
      #expect(n > 400, "frame \(i + 1): the ramp drew in \(n) steps; 10-bit footage has hundreds more than 8-bit's 256")
    }
  }

  static let rampWidth = 1024
  /// One second of HDR ProRes (HLG, Rec.2020, ProRes 422 HQ): a grey ramp from black to the brightest signal, left to
  /// right, in every 10-bit step.
  private static func writeRamp(_ url: URL) async throws {
    let w = rampWidth, h = 16
    let colour = [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
                  AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020]
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.proRes422HQ, AVVideoWidthKey: w,
                                                                       AVVideoHeightKey: h, AVVideoColorPropertiesKey: colour])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
      kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
    ])
    writer.add(input)
    try #require(writer.startWriting())
    writer.startSession(atSourceTime: .zero)
    for f in 0..<30 {
      while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
      var pb: CVPixelBuffer?
      CVPixelBufferPoolCreatePixelBuffer(nil, try #require(adaptor.pixelBufferPool), &pb)
      let buf = try #require(pb)
      for (key, value) in [(kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_2020), (kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_2100_HLG),
                           (kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_2020)] {
        CVBufferSetAttachment(buf, key, value, .shouldPropagate)
      }
      CVPixelBufferLockBaseAddress(buf, [])
      let lumaRow = CVPixelBufferGetBytesPerRowOfPlane(buf, 0), chromaRow = CVPixelBufferGetBytesPerRowOfPlane(buf, 1)
      let luma = CVPixelBufferGetBaseAddressOfPlane(buf, 0)!, chroma = CVPixelBufferGetBaseAddressOfPlane(buf, 1)!
      for y in 0..<h {
        for x in 0..<w {
          // 10-bit video range, 64 (black) to 940 (the brightest signal), one step every pixel or so; no colour
          luma.storeBytes(of: UInt16(64 + 876 * x / (w - 1)) << 6, toByteOffset: y * lumaRow + x * 2, as: UInt16.self)
          if y % 2 == 0, x % 2 == 0 {
            chroma.storeBytes(of: UInt16(512) << 6, toByteOffset: (y / 2) * chromaRow + x * 2, as: UInt16.self)
            chroma.storeBytes(of: UInt16(512) << 6, toByteOffset: (y / 2) * chromaRow + x * 2 + 2, as: UInt16.self)
          }
        }
      }
      CVPixelBufferUnlockBaseAddress(buf, [])
      try #require(adaptor.append(buf, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: 30)))
    }
    input.markAsFinished()
    await writer.finishWriting()
    try #require(writer.status == .completed, "writer failed: \(String(describing: writer.error))")
  }

  /// How many different levels each drawn frame's middle row has (its green, read in float).
  private final class Steps: @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [Int] = []
    func add(_ image: CIImage) {
      let e = image.extent, w = Int(e.width)
      var row = [Float](repeating: 0, count: w * 4)
      PictureColor.context.render(image, toBitmap: &row, rowBytes: w * 16, bounds: CGRect(x: e.minX, y: e.midY.rounded(.down), width: e.width, height: 1),
                                  format: .RGBAf, colorSpace: PictureColor.delivery)
      let levels = Set((0..<w).map { Int((row[$0 * 4 + 1] * 65_535).rounded()) }).count
      lock.lock(); seen.append(levels); lock.unlock()
    }
    var counts: [Int] { lock.lock(); defer { lock.unlock() }; return seen }
  }
}
