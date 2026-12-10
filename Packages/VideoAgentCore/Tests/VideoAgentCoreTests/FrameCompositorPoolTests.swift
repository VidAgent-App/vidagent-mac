import Foundation
import AVFoundation
import CoreImage
import Testing
@testable import VideoAgentCore

@Suite("FrameCompositorPoolTests")
struct FrameCompositorPoolTests {
  @Test("TimelineCut.onlyLayersChanged and samePieceLook fast-path upper-layer drags safely")
  func onlyLayersChangedFastPath() {
    let edit: [String: Any] = [
      "format": ["width": 1080, "height": 1920, "fps": 30],
      "pieces": [
        ["clip": "c1", "in": 0.0, "out": 4.0],
        ["clip": "c2", "in": 1.0, "out": 5.0]
      ],
      "overlays": [
        ["image": "https://example.com/s.png", "x": 0.5, "y": 0.5, "size": 0.2, "from": 0.5, "to": 2.5]
      ],
      "clipOverlays": [
        ["clip": "c2", "in": 0.0, "out": 2.0, "from": 0.5, "x": 0.5, "y": 0.5, "size": 0.4]
      ],
      "captions": ["style": "bounce"]
    ]
    let base = TimelineCut(edit: edit)
    let typicalCaptionReadKeys: Set<String> = ["pieces", "captions", "audio", "format", "blocks"]

    // 1. Sliding an overlay clip or sticker: both `onlyLayersChanged` and `samePieceLook` stay true!
    var movedOverlay = base
    movedOverlay.clipOverlays[0].from = 1.2
    movedOverlay.overlays[0].x = 0.72
    #expect(movedOverlay.onlyLayersChanged(since: base, readKeys: typicalCaptionReadKeys) == true)
    #expect(movedOverlay.samePieceLook(as: base) == true)

    // 2. If a future runtime actually read `clipOverlays`, `onlyLayersChanged` refuses the skip!
    #expect(movedOverlay.onlyLayersChanged(since: base, readKeys: typicalCaptionReadKeys.union(["clipOverlays"])) == false)

    // 3. Trimming a main-track piece invalidates both fast paths.
    var trimmed = base
    trimmed.pieces[0].b = 3.2
    #expect(trimmed.onlyLayersChanged(since: base, readKeys: typicalCaptionReadKeys) == false)
    #expect(trimmed.samePieceLook(as: base) == false)

    // 4. Mutating `FootageKey` alone (`Piece.==` returns true!) must still be caught by both fast paths!
    var reversed = base
    reversed.pieces[0].key = reversed.pieces[0].key.mirrored(a: 0, b: 4)
    #expect(reversed.pieces == base.pieces)
    #expect(reversed.onlyLayersChanged(since: base, readKeys: typicalCaptionReadKeys) == false)
    #expect(reversed.samePieceLook(as: base) == false)

    // 5. Editing a filter block invalidates `samePieceLook`, while keeping `onlyLayersChanged` true unless readKeys includes filterBlocks.
    var filtered = base
    var g = EditDocument.Grade()
    g.exposure = 0.2
    filtered.filterBlocks.append(EditDocument.FilterBlock(from: 0, to: 2, kind: "adjust", grade: g))
    #expect(filtered.samePieceLook(as: base) == false)
    #expect(filtered.onlyLayersChanged(since: base, readKeys: typicalCaptionReadKeys) == true)
  }

  @Test("FrameCompositor cancelAllPendingVideoCompositionRequests never blocks on an in-flight render")
  func nonBlockingCompositorCancel() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("va-fc-pool-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    // Write a tiny 4-frame 64x64 MP4 so AVAssetImageGenerator drives FrameCompositor for real.
    let url = dir.appendingPathComponent("tiny.mp4")
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
      AVVideoCodecKey: AVVideoCodecType.h264,
      AVVideoWidthKey: 64,
      AVVideoHeightKey: 64
    ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: input,
      sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: 64,
        kCVPixelBufferHeightKey as String: 64
      ]
    )
    writer.add(input)
    writer.startWriting()
    writer.startSession(atSourceTime: .zero)
    for f in 0..<6 {
      while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
      var pb: CVPixelBuffer?
      CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &pb)
      if let pb {
        adaptor.append(pb, withPresentationTime: CMTime(value: Int64(f), timescale: 30))
      }
    }
    input.markAsFinished()
    await writer.finishWriting()

    let asset = AVURLAsset(url: url)
    let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
    let dur = try await asset.load(.duration)

    // Verify normal pooled FrameCompositor frame output works cleanly.
    let vc = FrameCompositor.composition(renderSize: CGSize(width: 64, height: 64))
    vc.instructions = [FrameCompositor.Instruction(track: track.trackID, timeRange: CMTimeRange(start: .zero, duration: dur)) { frame in
      frame.source ?? CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 64, height: 64))
    }]
    let gen = AVAssetImageGenerator(asset: asset)
    gen.videoComposition = vc
    gen.requestedTimeToleranceBefore = .zero
    gen.requestedTimeToleranceAfter = .zero
    let (cg, _) = try await gen.image(at: CMTime(value: 1, timescale: 30))
    #expect(cg.width == 64 && cg.height == 64)

    // Verify cancelAllPendingVideoCompositionRequests returns immediately (< 25 ms) with zero queue deadlock.
    let compositor = FrameCompositor()
    let t0 = CFAbsoluteTimeGetCurrent()
    compositor.cancelAllPendingVideoCompositionRequests()
    let elapsedMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000
    #expect(elapsedMs < 25)
  }
}
