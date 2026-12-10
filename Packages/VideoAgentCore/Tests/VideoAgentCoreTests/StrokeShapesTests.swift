// A Quick brush stroke's kept shape is worked out again on each frame, so it follows a thing that changes shape, not
// only one that moves, grows and turns: the track keeps each frame's outline (StrokeTrack.shapes), and the brush paints
// that one there.
import Testing
import Foundation
import AVFoundation
import CoreImage
@testable import VideoAgentCore

@Suite struct StrokeShapesTests {
  /// A blue rectangle w wide and 100 tall in the middle of a 320 × 180 orange frame, with a little grain.
  static func frame(width: Double, seed: UInt64 = 3) -> QuickBrush.Picture {
    var rng = seed
    func noise() -> Float { rng = rng &* 6364136223846793005 &+ 1442695040888963407; return (Float(rng >> 40) / Float(1 << 24) - 0.5) * 0.04 }
    var rgb = [Float](repeating: 0, count: 320 * 180 * 3)
    for y in 0..<180 { for x in 0..<320 {
      let inside = abs(Double(x) + 0.5 - 160) < width / 2 && y >= 40 && y < 140
      let c: (Float, Float, Float) = inside ? (0.1, 0.3, 0.9) : (1, 0.55, 0.1)
      let i = (y * 320 + x) * 3
      rgb[i] = min(1, max(0, c.0 + noise())); rgb[i + 1] = min(1, max(0, c.1 + noise())); rgb[i + 2] = min(1, max(0, c.2 + noise()))
    } }
    return QuickBrush.Picture(rgb: rgb, w: 320, h: 180)
  }
  /// A scribble down the rectangle's middle.
  static let scribble = EditDocument.Stroke(id: "bottle", t: 0, size: 0.04, points: [[0.5, 70 / 180.0], [0.5, 110 / 180.0]])

  @Test func aTrackKeepsEachFramesShapeAndAnOldOneHasNone() throws {
    let loops: [[[Double]]] = [[[0.1, 0.1], [0.3, 0.1], [0.3, 0.4]]]
    let t = StrokeTrack(times: [0, 0.5, 1], x: [0, 0, 0], y: [0, 0, 0], scale: [1, 1, 1], turn: [0, 0, 0], center: [0.5, 0.5], shapes: [nil, loops, nil])
    #expect(t.shape(at: 0.45)?.frame == 1 && t.shape(at: 0.45)?.loops == loops)
    #expect(t.shape(at: 0.1) == nil && t.shape(at: 0.9) == nil, "where none was found, nothing: the outline is moved there")
    let ends = StrokeTrack(times: [1, 2], x: [0, 0], y: [0, 0], shapes: [loops, nil])
    #expect(ends.shape(at: 0)?.frame == 0 && ends.shape(at: 9) == nil, "before the first time, the first's; after the last, the last's")
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("shapes-\(UUID().uuidString).vastroke")
    defer { try? FileManager.default.removeItem(at: url) }
    try t.write(url)
    #expect(StrokeTrack.read(url) == t)
    let old = try JSONDecoder().decode(StrokeTrack.self, from: Data(#"{"times":[0,1],"x":[0,0.5],"y":[0,0]}"#.utf8))
    #expect(old.shapes == nil && old.shape(at: 0.5) == nil)
  }

  @Test func theBrushPaintsTheShapeFoundOnThatFrame() {
    let frame = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 180))
    // painted as a narrow strip; on the second frame the shape found there is a wide box
    let strip = EditDocument.Stroke(id: "shapes-strip", t: 0, size: 0.04, points: [[0.5, 0.5]],
                                    fill: [[[150 / 320.0, 40 / 180.0], [170 / 320.0, 40 / 180.0], [170 / 320.0, 140 / 180.0], [150 / 320.0, 140 / 180.0]]])
    let wide: [[[Double]]] = [[[110 / 320.0, 40 / 180.0], [210 / 320.0, 40 / 180.0], [210 / 320.0, 140 / 180.0], [110 / 320.0, 140 / 180.0]]]
    let t = StrokeTrack(times: [0, 1], x: [0, 0.1], y: [0, 0], scale: [1, 1], turn: [0, 0], center: [0.5, 0.5], shapes: [nil, wide])
    let first = Cutout.brushed(frame, strokes: [strip], at: 0) { _ in t }
    #expect(StrokeFollowTests.grey(first, 160, 90) > 200 && StrokeFollowTests.grey(first, 120, 90) < 50, "as painted on its own frame")
    let second = Cutout.brushed(frame, strokes: [strip], at: 1) { _ in t }
    #expect(StrokeFollowTests.grey(second, 115, 90) > 200 && StrokeFollowTests.grey(second, 205, 90) > 200, "the wide box, where it is there")
    #expect(StrokeFollowTests.grey(second, 215, 90) < 50 && StrokeFollowTests.grey(second, 160, 30) < 50, "nothing past it, and not moved on by the track")
  }

  @Test func theScribbleSnapsAgainWhereItsTrackPutsItAndOnlyToTheSameThing() throws {
    let first = Self.frame(width: 30)
    let fill = try #require(QuickBrush.snap(Self.scribble, picture: first, cut: nil))
    var stroke = Self.scribble
    stroke.fill = fill
    // the thing turned to twice as wide, still where it was: the scribble snaps to the whole of it
    let turned = try #require(StrokeTracker.reshape(stroke, at: .still, picture: Self.frame(width: 60), subjects: nil))
    var on = stroke
    on.fill = turned
    let px = Cutout.strokeBytes(on, w: 320, h: 180)
    #expect(px[90 * 320 + 133] > 127 && px[90 * 320 + 187] > 127, "the whole wide side")
    #expect(px[90 * 320 + 196] < 128 && px[30 * 320 + 160] < 128, "and no further")
    // three times as wide is too far from the outline to be sure it's the same thing, but not from the shape found on
    // the frame before (two and a half times as wide)
    #expect(StrokeTracker.reshape(stroke, at: .still, picture: Self.frame(width: 90), subjects: nil) == nil)
    let before: [[[Double]]] = [[[122.5 / 320, 40 / 180.0], [197.5 / 320, 40 / 180.0], [197.5 / 320, 140 / 180.0], [122.5 / 320, 140 / 180.0]]]
    #expect(StrokeTracker.reshape(stroke, at: .still, picture: Self.frame(width: 90), subjects: nil, reference: before) != nil)
    // moved by its track: the scribble is snapped where the track has it
    let moved = StrokeTracker.moved(stroke, to: StrokeTrack.Place(offset: CGPoint(x: 0.25, y: 0), scale: 1, turn: 0, center: CGPoint(x: 0.5, y: 0.5)), w: 320, h: 180)
    #expect(abs(moved.points[0][0] - 0.75) < 1e-9 && abs(moved.fill![0][0][0] - fill[0][0][0] - 0.25) < 1e-9)
    // grown and turned a quarter about its middle: a point right of the middle goes below it (y down)
    let quarter = StrokeTracker.moved(EditDocument.Stroke(id: "p", t: 0, size: 0.1, points: [[0.6, 0.5]]),
                                      to: StrokeTrack.Place(offset: .zero, scale: 2, turn: 90, center: CGPoint(x: 0.5, y: 0.5)), w: 320, h: 180)
    #expect(abs(quarter.points[0][0] - 0.5) < 1e-6 && abs(quarter.points[0][1] - (90 + 64) / 180.0) < 1e-6 && abs(quarter.size - 0.2) < 1e-9)
    // the scribble now on something much bigger than the thing was (a wall of the same blue): not the same thing, so the
    // moved outline stays
    #expect(StrokeTracker.reshape(stroke, at: .still, picture: Self.frame(width: 300), subjects: nil) == nil)
    // nor, frame by frame, past four times the stroke's own outline: each step from the last shape is small, but it
    // mustn't creep from the thing to everything round it
    let wider: [[[Double]]] = [[[100 / 320.0, 40 / 180.0], [220 / 320.0, 40 / 180.0], [220 / 320.0, 140 / 180.0], [100 / 320.0, 140 / 180.0]]]
    #expect(StrokeTracker.reshape(stroke, at: .still, picture: Self.frame(width: 160), subjects: nil, reference: wider) == nil)
    // Quick erase and plain brush strokes keep their own outline
    var erase = stroke
    erase.erase = true
    #expect(StrokeTracker.reshape(erase, at: .still, picture: Self.frame(width: 90), subjects: nil) == nil)
    #expect(StrokeTracker.reshape(Self.scribble, at: .still, picture: Self.frame(width: 90), subjects: nil) == nil)
  }

  /// Where Apple's cut-out runs, the thing it sees where the shape was is taken, wherever the scribble's track has gone:
  /// a thing as big as most of the frame (a bottle and the arm holding it) barely moves its track while it swings aside.
  @Test func theThingTheCutOutSeesWhereTheShapeWasIsTakenWhereverTheScribbleIs() throws {
    let w = 320, h = 180
    func mask(_ on: (Int, Int) -> Bool) -> [UInt8] { (0..<(w * h)).map { on($0 % w, $0 / w) ? 255 : 0 } }
    // painted on the rectangle in the middle; on this frame it has swung left (x 90…150), and a second thing stands far right
    var stroke = StrokeShapesTests.scribble
    stroke.fill = [[[145 / 320.0, 40 / 180.0], [175 / 320.0, 40 / 180.0], [175 / 320.0, 140 / 180.0], [145 / 320.0, 140 / 180.0]]]
    let swung = mask { x, y in x >= 90 && x < 150 && y >= 40 && y < 140 }, other = mask { x, y in x >= 260 && x < 300 && y >= 50 && y < 120 }
    let picture = StrokeShapesTests.frame(width: 0)
    // the shape a frame before, where it had got to (x 100…160)
    let before: [[[Double]]] = [[[100 / 320.0, 40 / 180.0], [160 / 320.0, 40 / 180.0], [160 / 320.0, 140 / 180.0], [100 / 320.0, 140 / 180.0]]]
    let found = try #require(StrokeTracker.reshape(stroke, at: .still, picture: picture, subjects: [other, swung], reference: before))
    var on = stroke
    on.fill = found
    let px = Cutout.strokeBytes(on, w: w, h: h)
    #expect(px[90 * w + 92] > 127 && px[90 * w + 147] > 127, "the swung thing, all of it")
    #expect(px[90 * w + 160] < 128 && px[90 * w + 280] < 128, "not where the scribble still is, nor the other thing")
    // a thing the cut-out sees that isn't where the shape was isn't taken (nothing else found: the moved outline stays)
    #expect(StrokeTracker.reshape(stroke, at: .still, picture: picture, subjects: [other], reference: before) == nil)
  }

  @Test func emptyShapeMarksSubjectAbsentWhileNilFallsBackToMovedOutline() throws {
    let loops: [[[Double]]] = [[[0.3, 0.3], [0.7, 0.3], [0.7, 0.7], [0.3, 0.7]]]
    let track = StrokeTrack(times: [0, 1, 2], x: [0, 0.1, 0.2], y: [0, 0, 0],
                            scale: [1, 1, 1], turn: [0, 0, 0], center: [0.5, 0.5],
                            shapes: [nil, loops, []])
    // nil -> untracked fallback; non-empty -> frame loops; [] -> explicit empty/absent
    #expect(track.shape(at: 0) == nil)
    #expect(track.shape(at: 1)?.frame == 1 && track.shape(at: 1)?.loops == loops)
    let absent = try #require(track.shape(at: 2))
    #expect(absent.frame == 2 && absent.loops.isEmpty)
    // Round-trip through .vastroke JSON preserves nil vs [] distinctly.
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("absent-\(UUID().uuidString).vastroke")
    defer { try? FileManager.default.removeItem(at: url) }
    try track.write(url)
    let read = try #require(StrokeTrack.read(url))
    #expect(read == track)
    #expect(read.shape(at: 0) == nil)
    #expect(read.shape(at: 2)?.loops == [])
    // Cutout.brushed / Cutout.customMask: nil falls back to the stroke's own outline, while [] draws nothing (all black).
    let stroke = EditDocument.Stroke(id: "mug", t: 0, size: 0.05, points: [[0.5, 0.5]], fill: loops)
    let look = EditDocument.ClipBackground(cutout: Cutout.custom, strokes: [stroke])
    let e = CGRect(x: 0, y: 0, width: 320, height: 180)
    let atPainted = try #require(Cutout.customMask(look, frame: e, at: 0) { _ in track })
    #expect(StrokeFollowTests.grey(atPainted, 160, 90) > 200, "nil falls back to the stroke's outline")
    let atAbsent = try #require(Cutout.customMask(look, frame: e, at: 2) { _ in track })
    #expect(StrokeFollowTests.grey(atAbsent, 160, 90) == 0 && StrokeFollowTests.grey(atAbsent, 224, 90) == 0,
            "explicit [] skips the stroke instead of painting a ghost mask")
  }

  @Test func reshapeRejectsOverlappingBackgroundSubjectWithMismatchedColor() throws {
    let w = 320, h = 180
    // Painted on a bright warm beige mug at the right side of a dark brown background.
    func solidFrame(mugX0: Int?, bg: (Float, Float, Float) = (0.12, 0.09, 0.07)) -> QuickBrush.Picture {
      var rgb = [Float](repeating: 0, count: w * h * 3)
      for y in 0..<h { for x in 0..<w {
        let onMug = mugX0.map { x >= $0 && x < w && y >= 40 && y < 140 } ?? false
        let c: (Float, Float, Float) = onMug ? (0.82, 0.76, 0.62) : bg
        let i = (y * w + x) * 3
        rgb[i] = c.0; rgb[i + 1] = c.1; rgb[i + 2] = c.2
      } }
      return QuickBrush.Picture(rgb: rgb, w: w, h: h)
    }
    let paintedPic = solidFrame(mugX0: 220)
    var stroke = EditDocument.Stroke(id: "mug", t: 0, size: 0.05, points: [[260 / 320.0, 90 / 180.0]])
    stroke.fill = [[[220 / 320.0, 40 / 180.0], [1.0, 40 / 180.0], [1.0, 140 / 180.0], [220 / 320.0, 140 / 180.0]]]
    let palette = StrokeTracker.subjectPalette(in: paintedPic, where: Cutout.strokeBytes(stroke, w: w, h: h))
    #expect(!palette.isEmpty)
    // Candidate Vision subject that covers the dark background bar overlapping the departed mug's position.
    let darkBar: [UInt8] = (0..<(w * h)).map { idx in
      let x = idx % w, y = idx / w
      return (x >= 160 && x < w && y >= 40 && y < 140) ? 255 : 0
    }
    let emptyPic = solidFrame(mugX0: nil)
    #expect(StrokeTracker.reshape(stroke, at: .still, picture: emptyPic, subjects: [darkBar], reference: stroke.fill,
                                  palette: palette, shrinkingAtBorder: true) == nil,
            "dark background Vision instance must be rejected by subject colour signature")
    // Meanwhile a smaller beige mug sliver still exiting at the right edge IS accepted.
    let sliverPic = solidFrame(mugX0: 250)
    let sliverMask: [UInt8] = (0..<(w * h)).map { idx in
      let x = idx % w, y = idx / w
      return (x >= 250 && x < w && y >= 40 && y < 140) ? 255 : 0
    }
    let kept = StrokeTracker.reshape(stroke, at: .still, picture: sliverPic, subjects: [sliverMask], reference: stroke.fill,
                                     palette: palette, shrinkingAtBorder: true)
    #expect(kept != nil, "colour-matching exiting sliver should still be tracked")
  }

  /// Helper: build a 320 × 180 BGRA `CVPixelBuffer` from a pixel colour closure `(x, y) -> (r, g, b)` in `0…1`.
  static func makeBuffer(w: Int = 320, h: Int = 180, pixel: (Int, Int) -> (Float, Float, Float)) throws -> CVPixelBuffer {
    var pb: CVPixelBuffer?
    let status = CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA,
                                     [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary, &pb)
    #expect(status == kCVReturnSuccess)
    let buffer = try #require(pb)
    CVPixelBufferLockBaseAddress(buffer, [])
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    let base = try #require(CVPixelBufferGetBaseAddress(buffer)).assumingMemoryBound(to: UInt8.self)
    let row = CVPixelBufferGetBytesPerRow(buffer)
    for y in 0..<h {
      let r = base + y * row
      for x in 0..<w {
        let c = pixel(x, y)
        r[x * 4] = UInt8(min(1, max(0, c.2)) * 255)
        r[x * 4 + 1] = UInt8(min(1, max(0, c.1)) * 255)
        r[x * 4 + 2] = UInt8(min(1, max(0, c.0)) * 255)
        r[x * 4 + 3] = 255
      }
    }
    return buffer
  }

  static func rectMask(w: Int = 320, h: Int = 180, x0: Int, x1: Int, y0: Int, y1: Int) -> [UInt8] {
    (0..<(w * h)).map { idx in
      let x = idx % w, y = idx / w
      return (x >= x0 && x < x1 && y >= y0 && y < y1) ? 255 : 0
    }
  }

  static func rectLoops(w: Int = 320, h: Int = 180, x0: Int, x1: Int, y0: Int, y1: Int) -> [[[Double]]] {
    [[[Double(x0) / Double(w), Double(y0) / Double(h)],
      [Double(x1) / Double(w), Double(y0) / Double(h)],
      [Double(x1) / Double(w), Double(y1) / Double(h)],
      [Double(x0) / Double(w), Double(y1) / Double(h)]]]
  }

  /// Stationary subjects parked in the outer 45% touching any border must not be treated as exiting, and must survive
  /// 2+ missed frames without being permanently wiped to `[]`.
  @Test func stationaryEdgeTouchingSubjectInOuter45SurvivesMissedFrames() throws {
    // 1. `exitingBorders` must return [] with zero motion and zero shrinkage on all four borders.
    let rightBox = StrokeTracker.ShapeBox(minX: 0.65, maxX: 1.0, minY: 0.25, maxY: 0.75, area: 10000)
    #expect(rightBox.exitingBorders(from: rightBox, peakArea: 10000).isEmpty)
    let leftBox = StrokeTracker.ShapeBox(minX: 0.0, maxX: 0.35, minY: 0.25, maxY: 0.75, area: 10000)
    #expect(leftBox.exitingBorders(from: leftBox, peakArea: 10000).isEmpty)
    let bottomBox = StrokeTracker.ShapeBox(minX: 0.25, maxX: 0.75, minY: 0.60, maxY: 1.0, area: 10000)
    #expect(bottomBox.exitingBorders(from: bottomBox, peakArea: 10000).isEmpty)
    let topBox = StrokeTracker.ShapeBox(minX: 0.25, maxX: 0.75, minY: 0.0, maxY: 0.35, area: 10000)
    #expect(topBox.exitingBorders(from: topBox, peakArea: 10000).isEmpty)

    // 2. Full `shapes` run: stationary beige object at x = 210..320 (minX = 0.656, touching .right) suffers 3 missed
    //    frames (2, 3, 4: full beige wash causes `QuickBrush.snapped` to leak while Vision drops out, so `reshape`
    //    returns nil while `colorsStillHere == true`), then recovers cleanly on frames 5 & 6.
    let w = 320, h = 180
    let mug: (Float, Float, Float) = (0.82, 0.76, 0.62)
    let bg: (Float, Float, Float) = (0.12, 0.09, 0.07)
    let normalBuf = try Self.makeBuffer { x, y in (x >= 210 && x < w && y >= 40 && y < 140) ? mug : bg }
    let washedBuf = try Self.makeBuffer { _, _ in mug }
    let frames: [(t: Double, buffer: CVPixelBuffer)] = [
      (0.0, normalBuf), (0.1, normalBuf),
      (0.2, washedBuf), (0.3, washedBuf), (0.4, washedBuf),
      (0.5, normalBuf), (0.6, normalBuf),
    ]
    let stroke = EditDocument.Stroke(id: "edge-still", t: 0, size: 0.05,
                                     points: [[250 / 320.0, 90 / 180.0], [290 / 320.0, 90 / 180.0]],
                                     fill: Self.rectLoops(x0: 210, x1: 320, y0: 40, y1: 140))
    let track = StrokeTrack(times: frames.map(\.t), x: [Double](repeating: 0, count: frames.count),
                            y: [Double](repeating: 0, count: frames.count))
    let mugMask = Self.rectMask(x0: 210, x1: 320, y0: 40, y1: 140)
    let shapes = try #require(try StrokeTracker.shapes(stroke, frames: frames, w: w, h: h, start: 0, track: track,
                                                       subjectsProvider: { idx, _ in (2...4).contains(idx) ? nil : [mugMask] }))
    for idx in 1..<frames.count {
      let s = try #require(shapes[idx], "frame \(idx) should hold or track the stationary subject")
      #expect(!s.isEmpty, "stationary edge-touching subject must never be wiped to [] on frame \(idx)")
    }
  }

  /// A waist-up / bottom-edge subject must survive a 1-frame transient occlusion and a ~15% uniform brightness shift
  /// without entering `exited` or permanently wiping the mask.
  @Test func bottomEdgeSubjectSurvivesTransientOcclusionAndBrightnessShift() throws {
    let w = 320, h = 180
    let person: (Float, Float, Float) = (0.78, 0.62, 0.50)
    let bg: (Float, Float, Float) = (0.12, 0.14, 0.18)
    let occluder: (Float, Float, Float) = (0.08, 0.65, 0.15)
    let normalBuf = try Self.makeBuffer { x, y in (x >= 90 && x < 230 && y >= 55 && y < h) ? person : bg }
    let occludedBuf = try Self.makeBuffer { _, _ in occluder }
    let darkerBuf = try Self.makeBuffer { x, y in
      let c = (x >= 90 && x < 230 && y >= 55 && y < h) ? person : bg
      return (max(0, c.0 - 0.15), max(0, c.1 - 0.15), max(0, c.2 - 0.15))
    }
    let brighterBuf = try Self.makeBuffer { x, y in
      let c = (x >= 90 && x < 230 && y >= 55 && y < h) ? person : bg
      return (min(1, c.0 + 0.15), min(1, c.1 + 0.15), min(1, c.2 + 0.15))
    }
    let frames: [(t: Double, buffer: CVPixelBuffer)] = [
      (0.0, normalBuf),   // painted
      (0.1, normalBuf),   // normal
      (0.2, occludedBuf), // 1-frame transient occlusion
      (0.3, normalBuf),   // person returns
      (0.4, darkerBuf),   // -15% uniform brightness shift
      (0.5, brighterBuf), // +15% uniform brightness shift
    ]
    let stroke = EditDocument.Stroke(id: "waist-up", t: 0, size: 0.05,
                                     points: [[160 / 320.0, 100 / 180.0], [160 / 320.0, 150 / 180.0]],
                                     fill: Self.rectLoops(x0: 90, x1: 230, y0: 55, y1: 180))
    let track = StrokeTrack(times: frames.map(\.t), x: [Double](repeating: 0, count: frames.count),
                            y: [Double](repeating: 0, count: frames.count))
    let personMask = Self.rectMask(x0: 90, x1: 230, y0: 55, y1: 180)
    let shapes = try #require(try StrokeTracker.shapes(stroke, frames: frames, w: w, h: h, start: 0, track: track,
                                                       subjectsProvider: { idx, _ in idx == 2 ? nil : [personMask] }))
    for idx in 1..<frames.count {
      let s = try #require(shapes[idx], "frame \(idx) should remain tracked/carried")
      #expect(!s.isEmpty, "waist-up bottom-edge subject must not wipe to [] on frame \(idx)")
    }
    // Specifically check the recovered post-occlusion and brightness-shifted frames cover the person.
    for idx in [3, 4, 5] {
      var probe = stroke
      probe.fill = shapes[idx]
      let px = Cutout.strokeBytes(probe, w: w, h: h)
      #expect(px[120 * w + 160] > 127, "frame \(idx) should mask the person after occlusion/lighting shift")
      #expect(px[20 * w + 160] < 128, "frame \(idx) should not bleed into background")
    }
  }

  /// A subject that slides off-screen to `[]` and later re-enters as a small sliver must grow cleanly past 1.6× its
  /// re-entry sliver area without being throttled by stale `peakArea` / `shrinkingAtBorder`.
  @Test func exitedSubjectReentersAndGrowsPastOnePointSixTimesSliverArea() throws {
    let w = 320, h = 180
    let mug: (Float, Float, Float) = (0.84, 0.78, 0.64)
    let bg: (Float, Float, Float) = (0.14, 0.11, 0.09)
    func boxBuf(_ range: Range<Int>?) throws -> CVPixelBuffer {
      try Self.makeBuffer { x, y in
        if let range, range.contains(x), y >= 45 && y < 135 { return mug }
        return bg
      }
    }
    // Slide right off the edge (0..3), stay absent (4..6), re-enter as 32px sliver (7), grow 2.25× to 72px (8), then full 100px (9).
    let ranges: [Range<Int>?] = [
      80..<180,  // 0: painted (width 100)
      150..<250, // 1: moving right
      220..<320, // 2: touching .right (moved right)
      280..<320, // 3: shrinking sliver at .right (width 40)
      nil,       // 4: exited -> []
      nil,       // 5: absent -> []
      nil,       // 6: absent -> []
      288..<320, // 7: re-entry sliver (width 32, area = 2880)
      248..<320, // 8: grows to width 72 (area = 6480 = 2.25× frame 7 -> > 1.6×!)
      203..<303, // 9: back inside frame (width 100, detached from .right border)
    ]
    let frames = try ranges.enumerated().map { (Double($0.offset) * 0.1, try boxBuf($0.element)) }
    let stroke = EditDocument.Stroke(id: "reenter", t: 0, size: 0.05,
                                     points: [[110 / 320.0, 90 / 180.0], [150 / 320.0, 90 / 180.0]],
                                     fill: Self.rectLoops(x0: 80, x1: 180, y0: 45, y1: 135))
    // Track moves right while exiting, then stays parked at right edge while absent/re-entering.
    let offsets = [0.0, 0.22, 0.44, 0.62, 0.72, 0.72, 0.72, 0.72, 0.72, 0.72]
    let track = StrokeTrack(times: frames.map(\.0), x: offsets, y: [Double](repeating: 0, count: frames.count))
    let darkBar = Self.rectMask(x0: 180, x1: 320, y0: 45, y1: 135)
    let shapes = try #require(try StrokeTracker.shapes(stroke, frames: frames, w: w, h: h, start: 0, track: track,
                                                       subjectsProvider: { idx, _ in
      guard let r = ranges[idx] else { return [darkBar] } // dark background instance promoted while absent
      return [Self.rectMask(x0: r.lowerBound, x1: r.upperBound, y0: 45, y1: 135)]
    }))
    // Post-exit absent frames must all be explicit [].
    for idx in 4...6 {
      let s = try #require(shapes[idx], "frame \(idx) should be explicit []")
      #expect(s.isEmpty, "absent frame \(idx) must emit [] even with dark background Vision instance")
    }
    // Frame 7 re-enters as sliver; frame 8 grows to 2.25× (> 1.6×) and frame 9 restores full width.
    for idx in 7...9 {
      let s = try #require(shapes[idx], "re-entry frame \(idx) should be tracked")
      #expect(!s.isEmpty, "re-entry frame \(idx) must not be empty")
    }
    var probe8 = stroke; probe8.fill = shapes[8]
    let px8 = Cutout.strokeBytes(probe8, w: w, h: h)
    #expect(px8[90 * w + 255] > 127 && px8[90 * w + 310] > 127, "frame 8 must grow past 1.6× re-entry sliver area")
    var probe9 = stroke; probe9.fill = shapes[9]
    let px9 = Cutout.strokeBytes(probe9, w: w, h: h)
    #expect(px9[90 * w + 215] > 127 && px9[90 * w + 295] > 127, "frame 9 must track full re-entered subject")

    // Also verify `exitBorders` never becomes empty [] when exit is triggered while `activeBox` is away from an edge
    // (e.g. track jumped off-screen in 1 frame): fallback to `.all` lets a later border re-entry still reacquire.
    let jumpFrames: [(t: Double, buffer: CVPixelBuffer)] = [
      (0.0, try boxBuf(110..<210)), // 0: painted in middle (not touching any border)
      (0.1, try boxBuf(nil)),       // 1: track jumps off-screen, subject gone -> exitBorders falls back to .all
      (0.2, try boxBuf(280..<320)), // 2: re-enters across .right -> must reacquire!
    ]
    let jumpStroke = EditDocument.Stroke(id: "jump", t: 0, size: 0.05, points: [[160 / 320.0, 90 / 180.0]],
                                         fill: Self.rectLoops(x0: 110, x1: 210, y0: 45, y1: 135))
    let jumpTrack = StrokeTrack(times: jumpFrames.map(\.t), x: [0.0, 1.5, 1.5], y: [0.0, 0.0, 0.0])
    let jumpShapes = try #require(try StrokeTracker.shapes(jumpStroke, frames: jumpFrames, w: w, h: h, start: 0, track: jumpTrack,
                                                           subjectsProvider: { idx, _ in
      if idx == 0 { return [Self.rectMask(x0: 110, x1: 210, y0: 45, y1: 135)] }
      if idx == 2 { return [Self.rectMask(x0: 280, x1: 320, y0: 45, y1: 135)] }
      return nil
    }))
    #expect(jumpShapes[1]?.isEmpty == true, "off-screen jump frame should emit []")
    let reacquired = try #require(jumpShapes[2])
    #expect(!reacquired.isEmpty, "non-empty exitBorders (.all) fallback must allow re-entry across any border")
  }

  /// `subjectPalette` on tiny masks with fewer than 32 interior pixels (falls back from eroded core to all mask pixels).
  @Test func subjectPaletteHandlesTinyMasksUnder32InteriorPixels() {
    let w = 64, h = 64
    let dot: (Float, Float, Float) = (0.90, 0.25, 0.20)
    let bg: (Float, Float, Float) = (0.10, 0.12, 0.15)
    var rgb = [Float](repeating: 0, count: w * h * 3)
    for y in 0..<h { for x in 0..<w {
      let on = (x >= 20 && x < 25 && y >= 20 && y < 25) || (x == 40 && y >= 10 && y < 22)
      let c = on ? dot : bg
      let i = (y * w + x) * 3
      rgb[i] = c.0; rgb[i + 1] = c.1; rgb[i + 2] = c.2
    } }
    let pic = QuickBrush.Picture(rgb: rgb, w: w, h: h)
    // 5×5 square has only 3×3 = 9 interior pixels (< 32).
    let smallSquare = Self.rectMask(w: w, h: h, x0: 20, x1: 25, y0: 20, y1: 25)
    let sqPalette = StrokeTracker.subjectPalette(in: pic, where: smallSquare)
    #expect(!sqPalette.isEmpty)
    #expect(StrokeTracker.nearestColorDistance(SIMD3(dot.0, dot.1, dot.2), sqPalette) < 0.05)
    #expect(StrokeTracker.nearestColorDistance(SIMD3(bg.0, bg.1, bg.2), sqPalette) > 0.4)
    // 1×12 strip has 0 interior pixels (< 32).
    let thinStrip = Self.rectMask(w: w, h: h, x0: 40, x1: 41, y0: 10, y1: 22)
    let stripPalette = StrokeTracker.subjectPalette(in: pic, where: thinStrip)
    #expect(!stripPalette.isEmpty)
    #expect(StrokeTracker.nearestColorDistance(SIMD3(dot.0, dot.1, dot.2), stripPalette) < 0.05)
  }

  /// A colour-mismatched overlapping Vision instance must be filtered out BEFORE computing `picked` (so it neither
  /// contaminates the `picked` union with a valid subject nor leaks unfiltered into `QuickBrush.snapped`).
  @Test func reshapeFiltersColorMismatchedSubjectsBeforePickedUnionAndSnappedFallback() throws {
    let w = 320, h = 180
    let mug: (Float, Float, Float) = (0.82, 0.76, 0.62)
    let wrong: (Float, Float, Float) = (0.12, 0.09, 0.07)
    let bg: (Float, Float, Float) = (0.35, 0.42, 0.55)
    var rgb = [Float](repeating: 0, count: w * h * 3)
    for y in 0..<h { for x in 0..<w {
      let c: (Float, Float, Float)
      if x >= 120 && x < 200 && y >= 40 && y < 140 { c = mug }
      else if x >= 40 && x < 160 && y >= 40 && y < 140 { c = wrong }
      else { c = bg }
      let i = (y * w + x) * 3
      rgb[i] = c.0; rgb[i + 1] = c.1; rgb[i + 2] = c.2
    } }
    let pic = QuickBrush.Picture(rgb: rgb, w: w, h: h)
    var stroke = EditDocument.Stroke(id: "mug", t: 0, size: 0.05, points: [[160 / 320.0, 90 / 180.0]])
    stroke.fill = Self.rectLoops(x0: 120, x1: 200, y0: 40, y1: 140)
    let palette = StrokeTracker.subjectPalette(in: pic, where: Cutout.strokeBytes(stroke, w: w, h: h))
    let validMug = Self.rectMask(x0: 120, x1: 200, y0: 40, y1: 140)
    // Overlaps 40px of `guess` (50% of `guess` >= 30% -> would have been unioned into `picked` if not filtered first!).
    let wrongOverlap = Self.rectMask(x0: 40, x1: 160, y0: 40, y1: 140)
    // Make the wrong-overlap area dark on a dedicated picture where only x 120..200 is mug and x 40..120 is dark:
    // Actually `wrongOverlap` has 80px dark + 40px mug -> 66% dark -> fails `colorMatches`!
    let loops = try #require(StrokeTracker.reshape(stroke, at: .still, picture: pic,
                                                   subjects: [wrongOverlap, validMug], reference: stroke.fill,
                                                   palette: palette),
                             "valid subject should still be picked without contamination by overlapping dark subject")
    var out = stroke; out.fill = loops
    let px = Cutout.strokeBytes(out, w: w, h: h)
    #expect(px[90 * w + 160] > 127, "valid mug pixels kept")
    #expect(px[90 * w + 80] < 128, "mismatched overlapping Vision instance must not contaminate union")

    // Case B: wrong-colour subject does NOT overlap `guess` enough to enter `picked` (< 30% of `guess`, < 50% of its
    // own area), yet sits under the scribble seed line -> must be filtered out before `QuickBrush.snapped` runs.
    var darkPicRgb = [Float](repeating: 0, count: w * h * 3)
    for i in 0..<(w * h) {
      darkPicRgb[i * 3] = wrong.0; darkPicRgb[i * 3 + 1] = wrong.1; darkPicRgb[i * 3 + 2] = wrong.2
    }
    let darkPic = QuickBrush.Picture(rgb: darkPicRgb, w: w, h: h)
    let lowOverlapWrong = Self.rectMask(x0: 150, x1: 310, y0: 10, y1: 170)
    #expect(StrokeTracker.reshape(stroke, at: .still, picture: darkPic, subjects: [lowOverlapWrong],
                                  reference: stroke.fill, palette: palette) == nil,
            "mismatched Vision instance must not leak into QuickBrush.snapped when `picked` is empty")
  }

  /// A person picked on the left of a room who walks all the way across the room (including a fast stride and a
  /// multi-frame occlusion behind furniture) stays remembered and tracked even when rigid patch tracking is stuck at 0
  /// and foreground segmentation drops them mid-room.
  @Test func personWalkingAcrossRoomWithStuckPatchTrackIsRememberedAndTracked() throws {
    let w = 320, h = 180
    let personColor: (Float, Float, Float) = (0.20, 0.45, 0.85)
    let roomColor: (Float, Float, Float) = (0.78, 0.72, 0.64)
    let furnitureColor: (Float, Float, Float) = (0.32, 0.24, 0.18)
    // x-ranges for 14 frames: walks left->right, steps fast (low single-frame IoU), hidden behind furniture on 6..10,
    // re-emerges on the far right of the room on frames 11..13.
    let positions: [Range<Int>?] = [
      24..<80,    // 0: painted on left
      48..<104,   // 1: walking right
      84..<140,   // 2: fast stride (IoU < 0.40)
      118..<174,  // 3: middle of room
      146..<202,  // 4: walking right
      170..<226,  // 5: approaching furniture
      nil,        // 6: behind furniture (missed 1)
      nil,        // 7: behind furniture (missed 2)
      nil,        // 8: behind furniture (missed 3 -> must emit [], NOT revert to static frame 0!)
      nil,        // 9: behind furniture (missed 4 -> [])
      nil,        // 10: behind furniture (missed 5 -> [])
      224..<280,  // 11: emerges far right of room -> must re-identify!
      244..<300,  // 12: continuing right
      252..<308,  // 13: far right
    ]
    let frames: [(t: Double, buffer: CVPixelBuffer)] = try positions.enumerated().map { idx, range in
      let buf = try Self.makeBuffer { x, y in
        if let range, range.contains(x), y >= 32 && y < 168 { return personColor }
        if x >= 180 && x < 225 && y >= 50 && y < 168 { return furnitureColor }
        return roomColor
      }
      return (Double(idx) * 0.1, buf)
    }
    let stroke = EditDocument.Stroke(id: "walk-room", t: 0, size: 0.05,
                                     points: [[52 / 320.0, 90 / 180.0], [52 / 320.0, 130 / 180.0]],
                                     fill: Self.rectLoops(x0: 24, x1: 80, y0: 32, y1: 168))
    // Rigid patch track completely stuck at (0, 0) on the static room background!
    let stuckTrack = StrokeTrack(times: frames.map(\.t),
                                 x: [Double](repeating: 0, count: frames.count),
                                 y: [Double](repeating: 0, count: frames.count))
    let furnitureMask = Self.rectMask(x0: 180, x1: 225, y0: 50, y1: 168)
    let shapes = try #require(try StrokeTracker.shapes(
      stroke, frames: frames, w: w, h: h, start: 0, track: stuckTrack,
      subjectsProvider: { idx, _ in
        // Foreground only sees the person on frame 0, then drops them or sees only the foreground furniture.
        if idx == 0 { return [Self.rectMask(x0: 24, x1: 80, y0: 32, y1: 168)] }
        return [furnitureMask]
      },
      personSubjectsProvider: { idx, _ in
        guard let r = positions[idx] else { return [] }
        return [Self.rectMask(x0: r.lowerBound, x1: r.upperBound, y0: 32, y1: 168)]
      }
    ))
    // Visible frames (1..5 and 11..13) must mask the person at their NEW room position, NOT frame 0's area!
    for idx in [1, 2, 3, 4, 5, 11, 12, 13] {
      let loops = try #require(shapes[idx], "frame \(idx) must have a tracked shape")
      #expect(!loops.isEmpty, "frame \(idx) must not be empty while person is visible")
      var probe = stroke; probe.fill = loops
      let px = Cutout.strokeBytes(probe, w: w, h: h)
      let r = positions[idx]!
      let cx = (r.lowerBound + r.upperBound) / 2
      #expect(px[100 * w + cx] > 127, "frame \(idx) must keep person at new x=\(cx)")
      if idx >= 3 {
        #expect(px[100 * w + 40] < 128, "frame \(idx) must NOT keep the old painted area on the left")
      }
    }
    // Deep occlusion frames (8..10) must emit explicit [] instead of nil (which would flash frame 0's static mask).
    for idx in 8...10 {
      let loops = try #require(shapes[idx], "occluded frame \(idx) must be explicit [] rather than nil")
      #expect(loops.isEmpty, "occluded frame \(idx) should be empty while hidden behind furniture")
    }
  }

  /// When two differently dressed people are in the room and the user picks Person A, tracking remembers Person A across
  /// motion and occlusion without jumping onto Person B.
  @Test func selectedPersonAmongTwoPeopleTracksOnlyThePickedPerson() throws {
    let w = 320, h = 180
    let personAColor: (Float, Float, Float) = (0.15, 0.35, 0.88) // blue jacket
    let personBColor: (Float, Float, Float) = (0.86, 0.18, 0.18) // red jacket
    let roomColor: (Float, Float, Float) = (0.80, 0.78, 0.72)
    let aPos: [Range<Int>?] = [20..<70, 55..<105, 95..<145, nil, nil, 170..<220, 200..<250]
    let bPos: [Range<Int>]  = [230..<280, 215..<265, 200..<250, 185..<235, 170..<220, 90..<140, 60..<110]
    let frames: [(t: Double, buffer: CVPixelBuffer)] = try (0..<aPos.count).map { idx in
      let buf = try Self.makeBuffer { x, y in
        if let a = aPos[idx], a.contains(x), y >= 30 && y < 165 { return personAColor }
        if bPos[idx].contains(x), y >= 30 && y < 165 { return personBColor }
        return roomColor
      }
      return (Double(idx) * 0.1, buf)
    }
    let stroke = EditDocument.Stroke(id: "pick-a", t: 0, size: 0.05,
                                     points: [[45 / 320.0, 95 / 180.0]],
                                     fill: Self.rectLoops(x0: 20, x1: 70, y0: 30, y1: 165))
    let stuckTrack = StrokeTrack(times: frames.map(\.t),
                                 x: [Double](repeating: 0, count: frames.count),
                                 y: [Double](repeating: 0, count: frames.count))
    let shapes = try #require(try StrokeTracker.shapes(
      stroke, frames: frames, w: w, h: h, start: 0, track: stuckTrack,
      subjectsProvider: { _, _ in [] },
      personSubjectsProvider: { idx, _ in
        var list = [Self.rectMask(x0: bPos[idx].lowerBound, x1: bPos[idx].upperBound, y0: 30, y1: 165)]
        if let a = aPos[idx] {
          list.append(Self.rectMask(x0: a.lowerBound, x1: a.upperBound, y0: 30, y1: 165))
        }
        return list
      }
    ))
    for idx in [1, 2, 5, 6] {
      let loops = try #require(shapes[idx], "frame \(idx) must track Person A")
      #expect(!loops.isEmpty)
      var probe = stroke; probe.fill = loops
      let px = Cutout.strokeBytes(probe, w: w, h: h)
      let aMid = (aPos[idx]!.lowerBound + aPos[idx]!.upperBound) / 2
      let bMid = (bPos[idx].lowerBound + bPos[idx].upperBound) / 2
      #expect(px[95 * w + aMid] > 127, "frame \(idx) must keep Person A at x=\(aMid)")
      #expect(px[95 * w + bMid] < 128, "frame \(idx) must NOT jump to Person B at x=\(bMid)")
    }
  }

  /// A person walking from close-up into the back of a dimly lit room (shrinking > 6× past `mostChange = 4.0` and
  /// darkening/turning away from the camera) stays continuously tracked without reverting to frame 0's area.
  @Test func personWalkingDeepIntoShadedRoomStaysTrackedPastFourTimesScaleChange() throws {
    let w = 320, h = 180
    let roomColor: (Float, Float, Float) = (0.85, 0.83, 0.80)
    // Start big close-up (140×140 = 19,600 px) and walk back/right into a shaded corner down to 44×64 = 2,816 px (~7× smaller!)
    // while shifting clothing/lighting from bright blue front to dark navy back.
    let rects: [(x0: Int, x1: Int, y0: Int, y1: Int, color: (Float, Float, Float))] = [
      (40, 180, 25, 165, (0.28, 0.55, 0.90)),  // 0: close-up front (area 19,600)
      (65, 190, 32, 160, (0.24, 0.48, 0.80)),  // 1: stepping back (area 16,000)
      (95, 200, 42, 152, (0.20, 0.40, 0.68)),  // 2: turning (area 11,550)
      (125, 212, 52, 146, (0.16, 0.30, 0.54)), // 3: mid-room (area 8,178)
      (155, 224, 62, 142, (0.12, 0.22, 0.40)), // 4: darker back (area 5,520)
      (185, 238, 70, 138, (0.10, 0.16, 0.28)), // 5: far back shaded (area 3,604 -> 5.4× smaller!)
      (205, 249, 74, 138, (0.09, 0.13, 0.22)), // 6: deepest corner (area 2,816 -> 7.0× smaller!)
    ]
    let frames: [(t: Double, buffer: CVPixelBuffer)] = try rects.enumerated().map { idx, r in
      let buf = try Self.makeBuffer { x, y in
        (x >= r.x0 && x < r.x1 && y >= r.y0 && y < r.y1) ? r.color : roomColor
      }
      return (Double(idx) * 0.1, buf)
    }
    let stroke = EditDocument.Stroke(id: "walk-deep", t: 0, size: 0.05,
                                     points: [[110 / 320.0, 95 / 180.0]],
                                     fill: Self.rectLoops(x0: 40, x1: 180, y0: 25, y1: 165))
    let stuckTrack = StrokeTrack(times: frames.map(\.t),
                                 x: [Double](repeating: 0, count: frames.count),
                                 y: [Double](repeating: 0, count: frames.count))
    let shapes = try #require(try StrokeTracker.shapes(
      stroke, frames: frames, w: w, h: h, start: 0, track: stuckTrack,
      subjectsProvider: { _, _ in [] },
      personSubjectsProvider: { idx, _ in
        let r = rects[idx]
        return [Self.rectMask(x0: r.x0, x1: r.x1, y0: r.y0, y1: r.y1)]
      }
    ))
    for idx in 1..<rects.count {
      let loops = try #require(shapes[idx], "frame \(idx) must stay tracked as person walks into shaded back of room")
      #expect(!loops.isEmpty)
      var probe = stroke; probe.fill = loops
      let px = Cutout.strokeBytes(probe, w: w, h: h)
      let r = rects[idx]
      let cx = (r.x0 + r.x1) / 2, cy = (r.y0 + r.y1) / 2
      #expect(px[cy * w + cx] > 127, "frame \(idx) must keep person at (\(cx), \(cy))")
      if idx >= 5 {
        #expect(px[95 * w + 70] < 128, "frame \(idx) must not retain close-up frame-0 region")
      }
    }
  }

  /// A person who walks completely out the left side of the frame and later walks back in on the right side is cleared
  /// to `[]` while absent and re-acquired cleanly on the opposite border.
  @Test func personExitingLeftAndReenteringFromRightIsReacquired() throws {
    let w = 320, h = 180
    let personColor: (Float, Float, Float) = (0.20, 0.50, 0.85)
    let bgColor: (Float, Float, Float) = (0.14, 0.13, 0.12)
    let ranges: [Range<Int>?] = [
      40..<110,  // 0: painted
      10..<80,   // 1: moving left
      0..<45,    // 2: exiting left border
      0..<18,    // 3: sliver on left
      nil,       // 4: exited -> []
      nil,       // 5: absent -> []
      280..<320, // 6: walks back in on the RIGHT border!
      230..<300, // 7: back in room on right
    ]
    let frames: [(t: Double, buffer: CVPixelBuffer)] = try ranges.enumerated().map { idx, range in
      let buf = try Self.makeBuffer { x, y in
        if let range, range.contains(x), y >= 35 && y < 155 { return personColor }
        return bgColor
      }
      return (Double(idx) * 0.1, buf)
    }
    let stroke = EditDocument.Stroke(id: "reenter-opposite", t: 0, size: 0.05,
                                     points: [[75 / 320.0, 95 / 180.0]],
                                     fill: Self.rectLoops(x0: 40, x1: 110, y0: 35, y1: 155))
    let stuckTrack = StrokeTrack(times: frames.map(\.t),
                                 x: [Double](repeating: 0, count: frames.count),
                                 y: [Double](repeating: 0, count: frames.count))
    let shapes = try #require(try StrokeTracker.shapes(
      stroke, frames: frames, w: w, h: h, start: 0, track: stuckTrack,
      subjectsProvider: { _, _ in [] },
      personSubjectsProvider: { idx, _ in
        guard let r = ranges[idx] else { return [] }
        return [Self.rectMask(x0: r.lowerBound, x1: r.upperBound, y0: 35, y1: 155)]
      }
    ))
    for idx in 4...5 {
      let s = try #require(shapes[idx], "absent frame \(idx) must be explicit []")
      #expect(s.isEmpty, "frame \(idx) must be empty after exiting left")
    }
    for idx in 6...7 {
      let s = try #require(shapes[idx], "re-entry frame \(idx) on opposite border must be re-acquired")
      #expect(!s.isEmpty, "frame \(idx) must not stay empty when person walks back in from the right")
      var probe = stroke; probe.fill = s
      let px = Cutout.strokeBytes(probe, w: w, h: h)
      let r = ranges[idx]!
      #expect(px[95 * w + (r.lowerBound + r.upperBound) / 2] > 127)
    }
  }

  /// Smart brush (`QuickBrush.snap`) uses clean person-instance masks when foreground segmentation either missed the
  /// person in a room or swallowed surrounding furniture, and falls back to a crossed Vision subject on a loose scribble
  /// instead of returning `nil` (which would leave an untracked static brush blob).
  @Test func quickBrushPrefersCleanPersonInstanceOverRoomMergedForegroundAndLooseScribble() throws {
    let w = 240, h = 180
    // Uniform textured room where colour flood-fill alone leaks everywhere and fails.
    let pic = QuickBrush.Picture(rgb: [Float](repeating: 0.5, count: w * h * 3), w: w, h: h)
    let personMask = Self.rectMask(w: w, h: h, x0: 90, x1: 150, y0: 30, y1: 160) // 60×130 = 7,800 px
    let mergedRoomMask = Self.rectMask(w: w, h: h, x0: 10, x1: 230, y0: 30, y1: 160) // 220×130 = 28,600 px (> 3.6× person!)
    let onPerson = EditDocument.Stroke(t: 0, size: 0.05, points: [[120 / 240.0, 70 / 180.0], [120 / 240.0, 120 / 180.0]])

    // Case A: foreground merged person + desk/room while scribble stayed on person -> takes clean person!
    let clean = try #require(QuickBrush.snap(onPerson, picture: pic, cut: nil, subjects: [mergedRoomMask], people: [personMask]))
    var probeA = onPerson; probeA.fill = clean
    let pxA = Cutout.strokeBytes(probeA, w: w, h: h)
    #expect(pxA[95 * w + 120] > 127, "person kept")
    #expect(pxA[95 * w + 30] < 128 && pxA[95 * w + 210] < 128, "merged room furniture excluded")

    // Case B: foreground missed the person completely (nil), person detector saw them -> takes person!
    let fromPeople = try #require(QuickBrush.snap(onPerson, picture: pic, cut: nil, subjects: nil, people: [personMask]))
    var probeB = onPerson; probeB.fill = fromPeople
    let pxB = Cutout.strokeBytes(probeB, w: w, h: h)
    #expect(pxB[95 * w + 120] > 127 && pxB[95 * w + 30] < 128)

    // Case C: loose Smart scribble where ~33% crosses the person and 67% crosses the room (flood-fill leaks & fails)
    // -> loose fallback still snaps to the person instead of returning nil (untracked static brush)!
    let loose = EditDocument.Stroke(t: 0, size: 0.05, points: [[30 / 240.0, 95 / 180.0], [150 / 240.0, 95 / 180.0]])
    let snappedLoose = try #require(QuickBrush.snap(loose, picture: pic, cut: nil, subjects: nil, people: [personMask]))
    var probeC = loose; probeC.fill = snappedLoose
    let pxC = Cutout.strokeBytes(probeC, w: w, h: h)
    #expect(pxC[95 * w + 120] > 127 && pxC[95 * w + 45] < 128, "loose Smart scribble snaps cleanly to crossed person")
  }

  /// A non-person foreground object moving fast across the frame (or reappearing after a brief occlusion) with a stuck
  /// rigid patch track is re-identified by its colour signature while unrelated wrong-colour objects are ignored.
  @Test func movingForegroundObjectWithStuckPatchTrackIsReidentifiedAcrossFrame() throws {
    let w = 320, h = 180
    let bagColor: (Float, Float, Float) = (0.92, 0.78, 0.14)   // bright yellow bag
    let chairColor: (Float, Float, Float) = (0.18, 0.22, 0.30) // dark blue chair
    let bgColor: (Float, Float, Float) = (0.55, 0.53, 0.50)
    let bagPos: [Range<Int>?] = [30..<80, 90..<140, nil, nil, nil, 190..<240, 230..<280]
    let frames: [(t: Double, buffer: CVPixelBuffer)] = try bagPos.enumerated().map { idx, range in
      let buf = try Self.makeBuffer { x, y in
        if let range, range.contains(x), y >= 60 && y < 130 { return bagColor }
        if x >= 10 && x < 70 && y >= 50 && y < 150 { return chairColor }
        return bgColor
      }
      return (Double(idx) * 0.1, buf)
    }
    let stroke = EditDocument.Stroke(id: "moving-bag", t: 0, size: 0.05,
                                     points: [[55 / 320.0, 95 / 180.0]],
                                     fill: Self.rectLoops(x0: 30, x1: 80, y0: 60, y1: 130))
    let stuckTrack = StrokeTrack(times: frames.map(\.t),
                                 x: [Double](repeating: 0, count: frames.count),
                                 y: [Double](repeating: 0, count: frames.count))
    let chairMask = Self.rectMask(x0: 10, x1: 70, y0: 50, y1: 150)
    let shapes = try #require(try StrokeTracker.shapes(
      stroke, frames: frames, w: w, h: h, start: 0, track: stuckTrack,
      subjectsProvider: { idx, _ in
        var list = [chairMask]
        if let r = bagPos[idx] { list.append(Self.rectMask(x0: r.lowerBound, x1: r.upperBound, y0: 60, y1: 130)) }
        return list
      }
    ))
    // Fast jump on frame 1 (zero overlap with frame 0!) and re-appearance on frames 5..6 must all lock onto the bag!
    for idx in [1, 5, 6] {
      let loops = try #require(shapes[idx], "frame \(idx) must re-identify the moving yellow bag")
      #expect(!loops.isEmpty)
      var probe = stroke; probe.fill = loops
      let px = Cutout.strokeBytes(probe, w: w, h: h)
      let mid = (bagPos[idx]!.lowerBound + bagPos[idx]!.upperBound) / 2
      #expect(px[95 * w + mid] > 127, "frame \(idx) must keep yellow bag at x=\(mid)")
      #expect(px[95 * w + 35] < 128, "frame \(idx) must NOT latch onto dark chair or frame-0 area")
    }
    // Frame 4 (3rd missed frame during occlusion) must be explicit [] rather than nil.
    #expect(shapes[4]?.isEmpty == true, "occluded frame 4 must emit [] instead of reverting to static outline")
  }
}

@Suite(.media) struct StrokeShapesTrackerTests {
  /// The blue rectangle turning from its narrow side to its wide one over 30 frames at 30 fps (30 px wide, then 2 px wider
  /// a frame, 88 px at the end), on the orange frame, as `StrokeShapesTests.frame` draws it.
  static func turningMovie(_ url: URL) async throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 180,
                                                                       AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 4_000_000]])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 180])
    writer.add(input)
    writer.startWriting(); writer.startSession(atSourceTime: .zero)
    for f in 0..<30 {
      while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
      var pb: CVPixelBuffer?
      CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
      let buffer = try #require(pb)
      let p = StrokeShapesTests.frame(width: 30 + 2 * Double(f), seed: UInt64(f + 1))
      CVPixelBufferLockBaseAddress(buffer, [])
      let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(buffer)
      for y in 0..<180 { for x in 0..<320 {
        let i = (y * 320 + x) * 3, q = base + y * row + x * 4
        q[0] = UInt8(p.rgb[i + 2] * 255); q[1] = UInt8(p.rgb[i + 1] * 255); q[2] = UInt8(p.rgb[i] * 255); q[3] = 255
      } }
      CVPixelBufferUnlockBaseAddress(buffer, [])
      adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: 30))
    }
    input.markAsFinished()
    await writer.finishWriting()
  }

  /// Painted on the first frame, the narrow side: following it alone keeps that narrow strip on the last frame, where the
  /// thing is now three times as wide; with each frame's shape the whole wide side is kept, and nothing round it.
  @Test func aQuickBrushStrokeKeepsTheThingInItsOwnShapeAsItTurns() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("turning-\(UUID().uuidString).mov")
    defer { try? FileManager.default.removeItem(at: url) }
    try await Self.turningMovie(url)
    let first = try await QuickBrush.picture(url, at: 0)
    var stroke = StrokeShapesTests.scribble
    stroke.fill = try #require(QuickBrush.snap(stroke, picture: first, cut: nil, subjects: QuickBrush.subjects(first)))
    let track = try await StrokeTracker.track(url, from: 0, to: 1, stroke: stroke)
    let shapes = try #require(track.shapes, "no shapes worked out")
    #expect(shapes.count == track.times.count && shapes[0] == nil, "one for each frame, none on the one it was painted on")
    #expect(shapes.dropFirst().filter { $0 != nil }.count >= 25, "found again on nearly every frame: \(shapes.filter { $0 != nil }.count)")
    let look = EditDocument.ClipBackground(cutout: Cutout.custom, strokes: [stroke])
    let e = CGRect(x: 0, y: 0, width: 320, height: 180), last = track.times.last!
    let m = try #require(Cutout.customMask(look, frame: e, at: last) { _ in track })
    // 88 px wide at the end: 116…204
    #expect(StrokeFollowTests.grey(m, 120, 90) > 200 && StrokeFollowTests.grey(m, 200, 90) > 200, "the whole wide side")
    #expect(StrokeFollowTests.grey(m, 212, 90) < 50 && StrokeFollowTests.grey(m, 108, 90) < 50 && StrokeFollowTests.grey(m, 160, 30) < 50, "nothing round it")
    // as it was: the narrow outline, moved
    var moved = track
    moved.shapes = nil
    let before = try #require(Cutout.customMask(look, frame: e, at: last) { _ in moved })
    #expect(StrokeFollowTests.grey(before, 120, 90) < 128 || StrokeFollowTests.grey(before, 200, 90) < 128, "following alone kept the whole of it already?")
  }

  /// A bright beige block sliding right off the edge of a dark background over 45 frames at 30 fps: completely visible
  /// through frame 18, exiting across the right border between frames 19 and 29, and completely absent from frame 30 on.
  static func exitingMovie(_ url: URL) async throws {
    let w = 320, h = 180
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
                                                                       AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 4_000_000]])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
    writer.add(input)
    writer.startWriting(); writer.startSession(atSourceTime: .zero)
    var seed: UInt64 = 19
    func noise() -> Float { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return (Float(seed >> 40) / Float(1 << 24) - 0.5) * 0.03 }
    for f in 0..<45 {
      while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
      var pb: CVPixelBuffer?
      CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
      let buffer = try #require(pb)
      // Block is 90 px wide, starting at x = 80..170 and sliding +8 px/frame right -> leaves x = 320 completely at f = 30.
      let left = 80 + f * 8, right = left + 90
      CVPixelBufferLockBaseAddress(buffer, [])
      let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(buffer)
      for y in 0..<h { for x in 0..<w {
        let onBlock = x >= left && x < right && y >= 45 && y < 135
        let c: (Float, Float, Float) = onBlock ? (0.84, 0.78, 0.64) : (0.14, 0.11, 0.09)
        let q = base + y * row + x * 4
        q[0] = UInt8(min(1, max(0, c.2 + noise())) * 255)
        q[1] = UInt8(min(1, max(0, c.1 + noise())) * 255)
        q[2] = UInt8(min(1, max(0, c.0 + noise())) * 255)
        q[3] = 255
      } }
      CVPixelBufferUnlockBaseAddress(buffer, [])
      adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: 30))
    }
    input.markAsFinished()
    await writer.finishWriting()
  }

  /// When a tracked Quick brush subject slides completely off the frame edge, `StrokeTracker` emits explicit empty
  /// shapes (`[]`) for post-exit frames so `Cutout.customMask` becomes all-black (transparent) with zero ghost mask.
  @Test func aQuickBrushSubjectExitingTheFrameClearsToEmptyMask() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("exiting-\(UUID().uuidString).mov")
    defer { try? FileManager.default.removeItem(at: url) }
    try await Self.exitingMovie(url)
    let first = try await QuickBrush.picture(url, at: 0)
    var stroke = EditDocument.Stroke(id: "mug", t: 0, size: 0.05, points: [[110 / 320.0, 90 / 180.0], [140 / 320.0, 90 / 180.0]])
    stroke.fill = try #require(QuickBrush.snap(stroke, picture: first, cut: nil, subjects: QuickBrush.subjects(first)))
    let painted = Cutout.strokeBytes(stroke, w: 320, h: 180)
    #expect(painted[90 * 320 + 125] > 127 && painted[90 * 320 + 20] < 128 && painted[90 * 320 + 250] < 128,
            "initial snap should cover only the beige block")
    let track = try await StrokeTracker.track(url, from: 0, to: 1.5, stroke: stroke)
    let shapes = try #require(track.shapes, "no shapes worked out")
    // Mid-motion (f = 10, t ≈ 0.333 s, block at x = 160..250): still masked cleanly.
    let look = EditDocument.ClipBackground(cutout: Cutout.custom, strokes: [stroke])
    let e = CGRect(x: 0, y: 0, width: 320, height: 180)
    let mid = try #require(Cutout.customMask(look, frame: e, at: 10.0 / 30) { _ in track })
    #expect(StrokeFollowTests.grey(mid, 205, 90) > 200, "subject still masked while sliding across frame")
    #expect(StrokeFollowTests.grey(mid, 100, 90) < 50, "nothing left behind at its starting position")
    // Post-exit (f >= 33, t >= 1.10 s): explicit empty shapes [] and all-black mask everywhere.
    let tail = shapes.dropFirst(33)
    #expect(!tail.isEmpty && tail.allSatisfy { $0?.isEmpty == true },
            "expected explicit [] on all post-exit frames, got: \(tail.map { $0.map { String($0.count) } ?? "nil" })")
    let after = try #require(Cutout.customMask(look, frame: e, at: 1.35) { _ in track })
    for x in stride(from: 20, through: 300, by: 40) {
      #expect(StrokeFollowTests.grey(after, x, 90) == 0, "ghost mask pixel at x=\(x) after subject exited")
    }
  }
}
