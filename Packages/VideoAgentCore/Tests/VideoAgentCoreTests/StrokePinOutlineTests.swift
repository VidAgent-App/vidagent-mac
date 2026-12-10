// A Remove BG stroke can be pinned (`follow: false`: never followed, it stays where it was painted, for a microphone on a
// stand) or an exact outline (`fill` with no scribble: painted sharp as given, moved by its track when it's followed,
// never worked out again on each frame), as the projects folder's remove_background writes them. And the tracker holds a
// stroke on a plain straight edge still along it (the aperture problem), where it used to slide: a small keep stroke on
// a black microphone's top edge went 50–97 px along it over a still shot, painting the wall behind.
import Testing
import Foundation
import AVFoundation
import CoreImage
@testable import VideoAgentCore

@Suite struct StrokePinOutlineTests {
  /// An outline round the square x 140…180, y 70…110 of a 320 × 180 frame, with no scribble.
  static let outline = EditDocument.Stroke(id: "mic", t: 0, size: 0.05, points: [],
                                           fill: [[[140 / 320.0, 70 / 180.0], [180 / 320.0, 70 / 180.0], [180 / 320.0, 110 / 180.0], [140 / 320.0, 110 / 180.0]]])

  @Test func aPinnedStrokeIsReadAndWrittenAndAFollowedOneAsBefore() throws {
    let pinned = try JSONDecoder().decode(EditDocument.Stroke.self, from: Data(#"{"id":"p","t":1,"size":0.05,"points":[[0.5,0.5]],"follow":false}"#.utf8))
    #expect(pinned.follow == false && !pinned.follows)
    #expect(try JSONDecoder().decode(EditDocument.Stroke.self, from: JSONEncoder().encode(pinned)) == pinned)
    let old = try JSONDecoder().decode(EditDocument.Stroke.self, from: Data(#"{"id":"o","t":1,"size":0.05,"points":[[0.5,0.5]]}"#.utf8))
    #expect(old.follow == nil && old.follows, "a stroke from before is followed")
    #expect(!(String(data: try JSONEncoder().encode(old), encoding: .utf8) ?? "follow").contains("follow"), "nothing new written for it")
  }

  @Test func onlyQuickBrushsStrokeIsWorkedOutAgainOnEachFrame() {
    #expect(Self.outline.isOutline && !Self.outline.reshapes, "an exact outline is kept as given")
    #expect(StrokeFollowTests.onSquare.reshapes && !StrokeFollowTests.onSquare.isOutline, "Quick brush's: a scribble and its outline")
    var quickErase = StrokeFollowTests.onSquare
    quickErase.erase = true
    #expect(!quickErase.reshapes)
    let brush = EditDocument.Stroke(id: "b", t: 0, size: 0.05, points: [[0.5, 0.5]])
    #expect(!brush.isOutline && !brush.reshapes)
  }

  /// Pinned, it's painted where it was whatever its track says (one made before it was pinned); followed, it moves, grows
  /// and turns with it. An exact outline is painted as outlined, even where its track holds shapes worked out on each frame.
  @Test func aPinnedStrokeStaysWhereItWasPaintedAndAnOutlineAsOutlined() {
    let frame = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 180))
    let away = StrokeTrack(times: [0, 1], x: [0, 0.25], y: [0, 0], scale: [1, 1.5], turn: [0, 20], center: [0.5, 0.5])
    var pinned = Self.outline
    pinned.follow = false
    let still = Cutout.brushed(frame, strokes: [pinned], at: 1) { _ in away }
    #expect(StrokeFollowTests.grey(still, 160, 90) > 200 && StrokeFollowTests.grey(still, 240, 90) < 50,
            "where it was painted: \(StrokeFollowTests.grey(still, 160, 90)), not where the track went: \(StrokeFollowTests.grey(still, 240, 90))")
    let followed = Cutout.brushed(frame, strokes: [Self.outline], at: 1) { _ in away }
    #expect(StrokeFollowTests.grey(followed, 240, 90) > 200 && StrokeFollowTests.grey(followed, 160, 90) < 50, "followed, it goes 80 px right")
    let reworked = StrokeTrack(times: [0, 1], x: [0, 0], y: [0, 0], shapes: [nil, [[[0, 0], [0.2, 0], [0.2, 0.2]]]])
    let exact = Cutout.brushed(frame, strokes: [Self.outline], at: 1) { _ in reworked }
    #expect(StrokeFollowTests.grey(exact, 160, 90) > 200 && StrokeFollowTests.grey(exact, 50, 10) < 50, "its own outline, not the shape in the track")
    // (a Quick brush stroke still takes the shape worked out there)
    let quick = Cutout.brushed(frame, strokes: [StrokeFollowTests.onSquare], at: 1) { _ in reworked }
    #expect(StrokeFollowTests.grey(quick, 50, 10) > 200 && StrokeFollowTests.grey(quick, 160, 90) < 50)
  }

  /// An exact outline's edge is as sharp as Quick brush's snapped one (the frame's own pixel), where a brush's is a soft
  /// band: what an outline is for, a microphone against what's behind it.
  @Test func anOutlineIsSharpWhereABrushIsSoft() throws {
    let e = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    let m = try #require(Cutout.customMask(CustomRemovalSharpEdgeTests.look([Self.outline]), frame: e, at: 0) { _ in nil })
    let r = CustomRemovalSharpEdgeTests.row(m, y: 0.5)
    let left = CustomRemovalSharpEdgeTests.edge(r, near: 140 / 320.0 * 1920)
    #expect(left.width <= 2 && abs(left.at - 840) < 1.5, "the outline's edge: \(left.width) px wide at \(left.at)")
    // a brush down the same middle, as wide: its edge spreads over many pixels
    let brush = EditDocument.Stroke(id: "soft", t: 0, size: 40 / 320.0, points: [[0.5, 70 / 180.0], [0.5, 110 / 180.0]])
    let soft = try #require(Cutout.customMask(CustomRemovalSharpEdgeTests.look([brush]), frame: e, at: 0) { _ in nil })
    let blur = CustomRemovalSharpEdgeTests.edge(CustomRemovalSharpEdgeTests.row(soft, y: 0.5), near: 840)
    #expect(blur.width >= 8, "a brush's edge: \(blur.width) px wide")
  }

  /// The tracker's patch on a plain straight edge: its grain says so (nothing along it, all across), and a step keeps only
  /// the move across it, where the search alone would take any place along it (each matches as well); a speckled patch
  /// isn't taken for an edge.
  @Test func onAPlainEdgeAStepKeepsOnlyTheMoveAcrossIt() throws {
    let w = 160, h = 90
    var seed: UInt64 = 3
    func next() -> UInt64 { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return seed }
    // light above the edge, dark below, a little grain (−2.4…+1.8)
    func frame(edge: Double) -> [Float] {
      (0..<(w * h)).map { i in
        let cover = max(0, min(1, Double(i / w + 1) - edge))
        return Float(200 * (1 - cover) + 40 * cover + Double(Int(next() >> 61) - 4) * 0.6)
      }
    }
    let stroke = EditDocument.Stroke(id: "edge", t: 0, size: 0.04, points: [[0.4, 0.5], [0.6, 0.5]])
    let patch = StrokeTracker.Patch(Cutout.strokeBytes(stroke, w: w, h: h), w: w, h: h)
    let a = frame(edge: 45)
    let g = try #require(patch.grain(a, patch.read(a, at: .still)))
    #expect(g.ratio < StrokeTracker.Patch.edge && abs(g.across.x) < 0.05 && abs(abs(g.across.y) - 1) < 0.01, "\(g)")
    // the edge 1.5 px lower in the next frame: found 1.5 px down, and nowhere along it
    let down = patch.step(a, frame(edge: 46.5), anchor: .still, at: .still)
    #expect(abs(down.y - 1.5) < 0.35 && abs(down.x) < 0.05 && down.scale == 1 && down.turn == 0, "\(down)")
    // the same again: it holds still
    let held = patch.step(a, frame(edge: 45), anchor: .still, at: .still)
    #expect(abs(held.x) < 0.05 && abs(held.y) < 0.35, "\(held)")
    // speckles: as much one way as the other
    let speckled = (0..<(w * h)).map { _ in Float(60 + (next() >> 59) * 4) }
    let s = try #require(patch.grain(speckled, patch.read(speckled, at: .still)))
    #expect(s.ratio > 0.3, "\(s)")
  }
}

@Suite(.media) struct StrokePinOutlineTrackerTests {
  /// A plain straight edge across the whole 320 × 180 frame, light above and dark below, 60 frames at 30 fps, a little
  /// grain on every frame: at y = 90, moving down `drop` px a frame.
  static func edgeMovie(_ url: URL, drop: Double) async throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 180,
                                                                       AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 4_000_000]])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 180])
    writer.add(input)
    writer.startWriting(); writer.startSession(atSourceTime: .zero)
    var seed: UInt64 = 7
    func next() -> UInt64 { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return seed }
    for f in 0..<60 {
      while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
      var pb: CVPixelBuffer?
      CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
      let buffer = try #require(pb)
      CVPixelBufferLockBaseAddress(buffer, [])
      let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(buffer)
      let edge = 90 + drop * Double(f)
      for y in 0..<180 { for x in 0..<320 {
        let cover = max(0, min(1, Double(y + 1) - edge))     // (how much of the pixel is below the edge)
        let v = 200 * (1 - cover) + 40 * cover + Double(Int(next() >> 61) - 4) * 0.6
        let p = base + y * row + x * 4, g = UInt8(max(0, min(255, v.rounded())))
        p[0] = g; p[1] = g; p[2] = g; p[3] = 255
      } }
      CVPixelBufferUnlockBaseAddress(buffer, [])
      adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: 30))
    }
    input.markAsFinished()
    await writer.finishWriting()
  }

  /// A thin stroke on the edge's middle, as on a microphone's top: on a still shot it stays put (it used to slide along the
  /// edge, where every place matches as well); with the edge moving down it follows it down, and still not along it.
  @Test func aStrokeOnAPlainEdgeHoldsStillAlongItAndFollowsItAcross() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("stroke-edge-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let stroke = EditDocument.Stroke(id: "top", t: 0, size: 0.02, points: [[0.4, 0.5], [0.6, 0.5]])
    let still = root.appendingPathComponent("still.mov")
    try await Self.edgeMovie(still, drop: 0)
    let held = try await StrokeTracker.track(still, from: 0, to: 2, stroke: stroke)
    #expect(held.times.count >= 58)
    let along = held.x.map { abs($0 * 320) }.max() ?? 0, across = held.y.map { abs($0 * 180) }.max() ?? 0
    #expect(along < 1 && across < 1, "slid \(along) px along the edge, \(across) px across it")
    #expect((held.scale ?? []).allSatisfy { abs($0 - 1) < 0.01 }, "grew: \(held.scale ?? [])")
    let moving = root.appendingPathComponent("moving.mov")
    try await Self.edgeMovie(moving, drop: 0.5)
    let followed = try await StrokeTracker.track(moving, from: 0, to: 2, stroke: stroke)
    let down = followed.place(at: 59.0 / 30).offset.y * 180
    #expect(abs(down - 29.5) < 3, "followed it \(down) px down (29.5)")
    #expect((followed.x.map { abs($0 * 320) }.max() ?? 0) < 1, "and not along it")
  }

  /// An exact outline is followed (moved, grown and turned) but never worked out again on each frame: on the rectangle
  /// turning to its wide side, where Quick brush's stroke finds its shape on every frame, its track has none.
  @Test func anExactOutlineIsFollowedButNotWorkedOutAgain() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("turning-outline-\(UUID().uuidString).mov")
    defer { try? FileManager.default.removeItem(at: url) }
    try await StrokeShapesTrackerTests.turningMovie(url)
    let outline = EditDocument.Stroke(id: "box", t: 0, size: 0.05, points: [], fill: CustomRemovalSharpEdgeTests.box(145 / 320.0, 40 / 180.0, 175 / 320.0, 140 / 180.0))
    let track = try await StrokeTracker.track(url, from: 0, to: 1, stroke: outline)
    #expect(track.times.count >= 28)
    #expect(track.shapes == nil, "no shape worked out for it")
  }
}
