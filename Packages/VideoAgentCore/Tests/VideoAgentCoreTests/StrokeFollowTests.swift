// Custom removal's brushed part follows what it covers as it grows and turns, not only as it moves: the stroke's track
// (StrokeTrack) holds how much bigger it is and how far it has turned about its middle, the tracker (StrokeTracker) finds
// both frame by frame, and the brush (Cutout.brushed, the preview's and the render's) paints the stroke grown and turned.
// A track from before them still reads, and only moves.
import Testing
import Foundation
import AVFoundation
import CoreImage
@testable import VideoAgentCore

@Suite struct StrokeFollowTests {
  static let ctx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
  /// The mask's grey at pixel (x, y), y down.
  static func grey(_ m: CIImage, _ x: Int, _ y: Int) -> Int {
    var px = [UInt8](repeating: 0, count: 4)
    ctx.render(m, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: m.extent.minX + CGFloat(x), y: m.extent.maxY - CGFloat(y) - 1, width: 1, height: 1),
               format: .RGBA8, colorSpace: nil)
    return Int(px[0])
  }
  /// Quick brush's fill over the square x 140…180, y 70…110 of a 320 × 180 frame.
  static let onSquare = EditDocument.Stroke(id: "sq", t: 0, size: 0.05, points: [[0.5, 0.5]],
                                            fill: [[[140 / 320.0, 70 / 180.0], [180 / 320.0, 70 / 180.0], [180 / 320.0, 110 / 180.0], [140 / 320.0, 110 / 180.0]]])

  @Test func aTrackBlendsItsSizeAndTurnAndAnOldOneOnlyMoves() throws {
    let t = StrokeTrack(times: [0, 1, 2], x: [0, 0.1, 0.1], y: [0, 0, 0.2], scale: [1, 1.5, 2], turn: [0, 30, 30], center: [0.5, 0.5])
    let p = t.place(at: 0.5)
    #expect(abs(p.offset.x - 0.05) < 1e-9 && abs(p.scale - 1.25) < 1e-9 && abs(p.turn - 15) < 1e-9 && p.center == CGPoint(x: 0.5, y: 0.5))
    #expect(t.place(at: 9).scale == 2 && t.place(at: -1).scale == 1, "the ends held")
    // a track file from before: times, x and y alone
    let old = try JSONDecoder().decode(StrokeTrack.self, from: Data(#"{"times":[0,1],"x":[0,0.5],"y":[0,0]}"#.utf8))
    #expect(old.scale == nil && old.place(at: 1) == StrokeTrack.Place(offset: CGPoint(x: 0.5, y: 0), scale: 1, turn: 0, center: nil))
    #expect(old.offset(at: 0.5) == CGPoint(x: 0.25, y: 0))
    // written and read back
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("follow-\(UUID().uuidString).vastroke")
    defer { try? FileManager.default.removeItem(at: url) }
    try t.write(url)
    #expect(StrokeTrack.read(url) == t)
  }

  /// The brush paints the stroke grown and turned about its middle: twice as big and a quarter turned, the square covers its
  /// grown corners' reach, and not where it never went.
  @Test func theBrushPaintsItGrownAndTurned() {
    let frame = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 180))
    let still = Cutout.brushed(frame, strokes: [Self.onSquare], at: 0) { _ in nil }
    #expect(Self.grey(still, 160, 90) > 200 && Self.grey(still, 160, 125) < 50 && Self.grey(still, 120, 90) < 50)
    let grown = StrokeTrack(times: [0, 1], x: [0, 0], y: [0, 0], scale: [1, 2], turn: [0, 45], center: [0.5, 0.5])
    let m = Cutout.brushed(frame, strokes: [Self.onSquare], at: 1) { _ in grown }
    // a 40 px square twice as big and turned 45°: a diamond 113 px from tip to tip
    #expect(Self.grey(m, 160, 90) > 200)
    #expect(Self.grey(m, 160, 140) > 200 && Self.grey(m, 110, 90) > 200, "its tips, beyond where it was painted: \(Self.grey(m, 160, 140)) \(Self.grey(m, 110, 90))")
    #expect(Self.grey(m, 198, 52) < 50, "nor past its sides: \(Self.grey(m, 198, 52))")
    // turned clockwise on the frame (y down): its top-right corner swings down to the right
    let corner = StrokeTrack(times: [0, 1], x: [0, 0], y: [0, 0], scale: [1, 1], turn: [0, 20], center: [0.5, 0.5])
    let turned = Cutout.brushed(frame, strokes: [Self.onSquare], at: 1) { _ in corner }
    // turned 20° clockwise about (160, 90), its top-right corner (180, 70) goes to (185.6, 78) and its bottom-right one (180, 110)
    // to (172, 115.6): (182, 82), right of where it was painted, is in it now; its mirror below, (182, 98), isn't
    #expect(Self.grey(turned, 182, 82) > 128 && Self.grey(turned, 182, 98) < 128, "\(Self.grey(turned, 182, 82)) \(Self.grey(turned, 182, 98))")
  }
}

@Suite(.media, .serialized) struct StrokeFollowTrackerTests {
  /// A patterned square in the middle of a speckled room, 320 × 180, 30 frames at 30 fps, each frame 2 % bigger and
  /// 1.5° further turned clockwise than the one before (frame 29: 1.58 times as big, turned 43.5°).
  static func growingTurningMovie(_ url: URL) async throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 180,
                                                                       AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 4_000_000]])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 180])
    writer.add(input)
    writer.startWriting(); writer.startSession(atSourceTime: .zero)
    var seed: UInt64 = 11
    func next() -> UInt64 { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return seed }
    let room = (0..<(320 * 180)).map { _ in UInt8(60 + (next() >> 59) * 4) }
    // the square's own pattern: blotches 4 px across, bright and dark
    let patch = (0..<100).map { _ in next() >> 63 == 0 ? UInt8(235) : UInt8(20 + (next() >> 59) * 2) }
    for f in 0..<30 {
      while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
      var pb: CVPixelBuffer?
      CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
      let buffer = try #require(pb)
      CVPixelBufferLockBaseAddress(buffer, [])
      let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(buffer)
      let s = 1 + 0.02 * Double(f), a = 1.5 * Double(f) * .pi / 180, c = cos(a), sn = sin(a)
      for y in 0..<180 { for x in 0..<320 {
        var v = room[y * 320 + x]
        // back into the square's own: turned back and shrunk
        let dx = Double(x) + 0.5 - 160, dy = Double(y) + 0.5 - 90
        let u = (c * dx + sn * dy) / s, w = (-sn * dx + c * dy) / s
        if abs(u) < 20, abs(w) < 20 { v = patch[Int((w + 20) / 4) * 10 + Int((u + 20) / 4)] }
        let p = base + y * row + x * 4
        p[0] = v; p[1] = v; p[2] = v; p[3] = 255
      } }
      CVPixelBufferUnlockBaseAddress(buffer, [])
      adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: 30))
    }
    input.markAsFinished()
    await writer.finishWriting()
  }

  /// A plain white card sliding 0.7 px a frame right over the speckled room for 60 frames, its edges blended, a little
  /// noise on every frame.
  static func plainCardMovie(_ url: URL) async throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 180,
                                                                       AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 4_000_000]])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 180])
    writer.add(input)
    writer.startWriting(); writer.startSession(atSourceTime: .zero)
    var seed: UInt64 = 5
    func next() -> UInt64 { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return seed }
    let room = (0..<(320 * 180)).map { _ in Double(60 + (next() >> 59) * 4) }
    for f in 0..<60 {
      while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
      var pb: CVPixelBuffer?
      CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
      let buffer = try #require(pb)
      CVPixelBufferLockBaseAddress(buffer, [])
      let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(buffer)
      let dx = 0.7 * Double(f)
      for y in 0..<180 { for x in 0..<320 {
        var v = room[y * 320 + x]
        if y >= 66, y < 114 {
          let cover = max(0, min(1, min(Double(x + 1), 184 + dx) - max(Double(x), 136 + dx)))
          v = v * (1 - cover) + 230 * cover
        }
        v += Double(Int(next() >> 61) - 4) * 0.6                    // (a little grain, −2.4…+1.8)
        let p = base + y * row + x * 4, g = UInt8(max(0, min(255, v.rounded())))
        p[0] = g; p[1] = g; p[2] = g; p[3] = 255
      } }
      CVPixelBufferUnlockBaseAddress(buffer, [])
      adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: 30))
    }
    input.markAsFinished()
    await writer.finishWriting()
  }

  /// A plain card has nothing to tell its size or turn by: the track follows its move and leaves those alone (they'd only
  /// wander); and the growing, turning square painted mid-clip is followed both ways out from there.
  @Test func aPlainCardOnlyMovesAndAMidClipStrokeIsFollowedBothWays() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("stroke-follow-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let card = root.appendingPathComponent("card.mov")
    try await Self.plainCardMovie(card)
    let plain = try await StrokeTracker.track(card, from: 0, to: 2, stroke: StrokeFollowTests.onSquare)
    let scales = plain.scale ?? [], turns = plain.turn ?? []
    #expect(scales.allSatisfy { abs($0 - 1) < 0.02 } && turns.allSatisfy { abs($0) < 1 }, "scale \(scales.min() ?? 0)…\(scales.max() ?? 0), turn \(turns.min() ?? 0)…\(turns.max() ?? 0)")
    let moved = plain.place(at: 59.0 / 30).offset.x * 320
    #expect(abs(moved - 41.3) < 3, "moved \(moved) px")
    // the square painted on frame 15 (1.3 times as big there, turned 22.5°), on the middle of it
    let grow = root.appendingPathComponent("grow.mov")
    try await Self.growingTurningMovie(grow)
    let middle = EditDocument.Stroke(id: "mid", t: 0.5, size: 0.05, points: [[0.5, 0.5]],
                                     fill: [[[145 / 320.0, 75 / 180.0], [175 / 320.0, 75 / 180.0], [175 / 320.0, 105 / 180.0], [145 / 320.0, 105 / 180.0]]])
    let track = try await StrokeTracker.track(grow, from: 0, to: 1, stroke: middle)
    let first = track.place(at: 0), last = track.place(at: 29.0 / 30)
    #expect(abs(first.scale - 1 / 1.3) < 0.05 && abs(first.turn + 22.5) < 4, "frame 0: \(first.scale), \(first.turn)°")
    #expect(abs(last.scale - 1.58 / 1.3) < 0.06 && abs(last.turn - 21) < 4, "frame 29: \(last.scale), \(last.turn)°")
    #expect(track.place(at: 0.5).scale == 1 && track.place(at: 0.5).turn == 0, "as painted on the frame it was painted on")
  }

  /// Painted on the first frame, the track follows the square growing and turning (and stays put, as it does); the brush
  /// then covers its tips on the last frame, beyond where it was painted, as a track that only moves wouldn't.
  @Test func theTrackerFollowsItGrowingAndTurning() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("stroke-follow-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let movie = root.appendingPathComponent("grow.mov")
    try await Self.growingTurningMovie(movie)
    let track = try await StrokeTracker.track(movie, from: 0, to: 1, stroke: StrokeFollowTests.onSquare)
    #expect(track.times.count >= 28)
    let end = track.place(at: 0.97)
    #expect(abs(end.scale - 1.58) < 0.12, "grown \(end.scale)")
    #expect(abs(end.turn - 43.5) < 6, "turned \(end.turn)°")
    #expect(abs(end.offset.x * 320) < 3 && abs(end.offset.y * 180) < 3, "moved \(end.offset.x * 320), \(end.offset.y * 180) px")
    #expect(track.place(at: 0).scale == 1 && track.place(at: 0).turn == 0, "as painted on the frame it was painted on")
    let c = try #require(track.center)
    #expect(abs(c[0] - 0.5) < 0.004 && abs(c[1] - 0.5) < 0.004, "\(c)")
    // the brushed part on the last frame: the grown square's tips (a corner 28 × 1.58 = 45 px out, turned 43.5° from 45°: just
    // right of straight down) kept; the room round it not
    let frame = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 180))
    let m = Cutout.brushed(frame, strokes: [StrokeFollowTests.onSquare], at: 0.97) { _ in track }
    #expect(StrokeFollowTests.grey(m, 161, 128) > 128 && StrokeFollowTests.grey(m, 123, 91) > 128,
            "its tips: \(StrokeFollowTests.grey(m, 161, 128)) \(StrokeFollowTests.grey(m, 123, 91))")
    #expect(StrokeFollowTests.grey(m, 40, 20) < 50 && StrokeFollowTests.grey(m, 280, 160) < 50)
    // a track that only moves (one from before) leaves those tips out
    let moving = StrokeTrack(times: track.times, x: track.x, y: track.y)
    let old = Cutout.brushed(frame, strokes: [StrokeFollowTests.onSquare], at: 0.97) { _ in moving }
    #expect(StrokeFollowTests.grey(old, 161, 128) < 128)
  }

  /// Long clips (> `StrokeTracker.streamingDurationThreshold`) stream frames forward 1-by-1 and backward in bounded
  /// 3-second chunks instead of holding every `CVPixelBuffer` in RAM. Verify strictly monotonic timestamps, zero
  /// chunk-boundary gaps/duplicates, and accurate bidirectional motion tracking across multiple backward chunks.
  @Test func streamingTrackerMatchesInMemoryAndHandlesMultiChunkLongClip() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("stroke-stream-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    // 1. Direct `trackStreaming` parity vs in-memory `track` on a 2-second clip painted mid-clip (`t = 1.0`).
    let card = root.appendingPathComponent("card.mov")
    try await Self.plainCardMovie(card)
    let midCard = EditDocument.Stroke(
      id: "mid-card", t: 1.0, size: 0.05, points: [],
      fill: [[[(140 + 21.0) / 320.0, 70 / 180.0], [(180 + 21.0) / 320.0, 70 / 180.0],
              [(180 + 21.0) / 320.0, 110 / 180.0], [(140 + 21.0) / 320.0, 110 / 180.0]]]
    )
    let inMem = try await StrokeTracker.track(card, from: 0, to: 2, stroke: midCard)
    let streamed = try await StrokeTracker.trackStreaming(card, from: 0, to: 2, stroke: midCard)
    #expect(streamed.times.count >= 58 && streamed.times.count <= 61, "streamed count \(streamed.times.count)")
    for i in 1..<streamed.times.count {
      #expect(streamed.times[i] > streamed.times[i - 1], "non-monotonic at \(i): \(streamed.times[i - 1]) -> \(streamed.times[i])")
    }
    let dStart = abs((streamed.place(at: 0).offset.x - inMem.place(at: 0).offset.x) * 320)
    let dEnd = abs((streamed.place(at: 59.0 / 30).offset.x - inMem.place(at: 59.0 / 30).offset.x) * 320)
    #expect(dStart < 2.0 && dEnd < 2.0, "parity diff start=\(dStart)px end=\(dEnd)px")

    // 2. 9-second clip (> 8 s streaming threshold) painted at `t = 7.5` so backward pass crosses 3 chunk boundaries.
    let longURL = root.appendingPathComponent("long9s.mov")
    let writer = try AVAssetWriter(outputURL: longURL, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
      AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 180,
      AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 2_500_000],
    ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
      kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 180,
    ])
    writer.add(input)
    writer.startWriting(); writer.startSession(atSourceTime: .zero)
    var seed: UInt64 = 19
    func next() -> UInt64 { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return seed }
    let bg = (0..<(320 * 180)).map { _ in Double(55 + (next() >> 59) * 3) }
    let totalFrames = 270   // 9.0 s at 30 fps
    for f in 0..<totalFrames {
      while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
      var pb: CVPixelBuffer?
      CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
      let buffer = try #require(pb)
      CVPixelBufferLockBaseAddress(buffer, [])
      let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
      let row = CVPixelBufferGetBytesPerRow(buffer)
      let cx = 64.0 + 0.6 * Double(f)   // slides +161.4 px right across 9 s (64 -> 225.4)
      for y in 0..<180 {
        let dst = base + y * row
        for x in 0..<320 {
          var v = bg[y * 320 + x]
          if y >= 62, y < 118 {
            let cover = max(0, min(1, min(Double(x + 1), cx + 28) - max(Double(x), cx - 28)))
            v = v * (1 - cover) + 230 * cover
          }
          let g = UInt8(max(0, min(255, v.rounded())))
          let p = dst + x * 4
          p[0] = g; p[1] = g; p[2] = g; p[3] = 255
        }
      }
      CVPixelBufferUnlockBaseAddress(buffer, [])
      adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: 30))
    }
    input.markAsFinished()
    await writer.finishWriting()

    let cxAt75 = 64.0 + 0.6 * 225.0   // frame 225 = 7.5 s -> x = 199.0
    let longStroke = EditDocument.Stroke(
      id: "long-card", t: 7.5, size: 0.05, points: [],
      fill: [[[(cxAt75 - 22) / 320.0, 68 / 180.0], [(cxAt75 + 22) / 320.0, 68 / 180.0],
              [(cxAt75 + 22) / 320.0, 112 / 180.0], [(cxAt75 - 22) / 320.0, 112 / 180.0]]]
    )
    let lastProgress = NSLock()
    var maxProgress = 0.0
    let longTrack = try await StrokeTracker.track(longURL, from: 0, to: 9.0, stroke: longStroke) { p in
      lastProgress.lock(); maxProgress = max(maxProgress, p); lastProgress.unlock()
    }
    #expect(longTrack.times.count >= 265 && longTrack.times.count <= 271, "frame count \(longTrack.times.count)")
    for i in 1..<longTrack.times.count {
      let dt = longTrack.times[i] - longTrack.times[i - 1]
      #expect(dt > 0.01 && dt < 0.08, "timestamp gap/dup at \(i): \(longTrack.times[i - 1]) -> \(longTrack.times[i])")
    }
    #expect(maxProgress >= 0.95, "progress reached \(maxProgress)")
    let startOffsetPx = longTrack.place(at: 0).offset.x * 320
    let endOffsetPx = longTrack.place(at: 269.0 / 30).offset.x * 320
    #expect(abs(startOffsetPx + 135.0) < 8.0, "start offset \(startOffsetPx) px (expected ~-135.0)")
    #expect(abs(endOffsetPx - 26.4) < 5.0, "end offset \(endOffsetPx) px (expected ~+26.4)")
  }
}
