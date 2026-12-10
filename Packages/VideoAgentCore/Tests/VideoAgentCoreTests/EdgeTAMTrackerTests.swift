import Foundation
import CoreGraphics
import CoreVideo
import Testing
@testable import VideoAgentCore

@Suite(.serialized)
struct EdgeTAMTrackerTests {
  // MARK: - Pure geometry, memory-bank layout, and post-processing tests

  @Test func sampleStrokePointsClampsAndEvenlySamples() {
    let single = EdgeTAMTracker.sampleStrokePoints([[0.5, 0.25]])
    #expect(single.count == 1)
    #expect(abs(single[0].0 - 0.5) < 1e-6)
    #expect(abs(single[0].1 - 0.25) < 1e-6)

    // 20-point horizontal scribble -> capped at 8 evenly spaced points trimmed slightly inward from tips.
    let many = (0..<20).map { [Double($0) / 19.0, 0.4] }
    let sampled = EdgeTAMTracker.sampleStrokePoints(many, maxCount: 8)
    #expect(sampled.count == 8)
    #expect(sampled.first!.0 >= 0.04 && sampled.first!.0 <= 0.07)
    #expect(sampled.last!.0 >= 0.93 && sampled.last!.0 <= 0.96)
    for (a, b) in zip(sampled, sampled.dropFirst()) {
      #expect(b.0 > a.0)
    }

    // Out-of-range and NaN points are sanitized.
    let dirty = EdgeTAMTracker.sampleStrokePoints([[-0.2, 1.5], [.nan, 0.5]])
    #expect(dirty.count == 1)
    #expect(dirty[0].0 == 0 && dirty[0].1 == 1)
  }

  @Test func sampleInteriorPointsStaysInsideMaskAndSpreadsOut() {
    let w = 120, h = 120
    var mask = [UInt8](repeating: 0, count: w * h)
    for y in 20..<100 {
      for x in 30..<90 { mask[y * w + x] = 255 }
    }
    let pts = EdgeTAMTracker.sampleInteriorPoints(mask: mask, w: w, h: h, maxCount: 5)
    #expect(pts.count == 5)
    for (px, py) in pts {
      let ix = Int((px * Double(w)).rounded(.down))
      let iy = Int((py * Double(h)).rounded(.down))
      #expect(ix >= 30 && ix < 90 && iy >= 20 && iy < 100)
      #expect(mask[iy * w + ix] == 255)
    }
    // First point is near the centroid (0.5, 0.5).
    #expect(abs(pts[0].0 - 0.5) < 0.06 && abs(pts[0].1 - 0.5) < 0.06)
  }

  @Test func recentMemorySlotOrderingPreservesConditioningSlotZero() {
    // Slot 0 is reserved for the conditioning frame; slot 6 is t-1 (most recent) down to slot 1 = t-6 (oldest).
    #expect(EdgeTAMTracker.recentMemorySlot(age: 0) == 6)
    #expect(EdgeTAMTracker.recentMemorySlot(age: 1) == 5)
    #expect(EdgeTAMTracker.recentMemorySlot(age: 5) == 1)
    #expect(EdgeTAMTracker.recentMemorySlot(age: 6) == nil)
    #expect(EdgeTAMTracker.recentMemorySlot(age: -1) == nil)
  }

  @Test func smoothLogitsCalmsSteadyJitterWithoutSmearingFastMotion() {
    // Pixel 0: steady boundary jitter (prev=1.0, curr=-0.2, next=1.0 -> all within maxDelta=4.5 -> averaged to +0.4)
    // Pixel 1: fast-moving edge (prev=-8.0, curr=+2.0, next=-8.0 -> |curr - neighbor|=10 >= maxDelta -> stays +2.0)
    // Pixel 2: deep interior (curr=+9.0 -> untouched)
    let prev: [Float] = [1.0, -8.0, 9.0]
    let curr: [Float] = [-0.2, 2.0, 9.0]
    let next: [Float] = [1.0, -8.0, 9.0]
    let out = EdgeTAMTracker.smoothLogits(prev: prev, curr: curr, next: next, maxDelta: 4.5)
    #expect(out[0] > 0.35 && out[0] < 0.45)
    #expect(abs(out[1] - 2.0) < 1e-5)
    #expect(abs(out[2] - 9.0) < 1e-5)
  }

  @Test func logitsPostProcessingDropsSpecklesAndProducesCleanLoops() {
    let side = 64
    var logits = [Float](repeating: -10, count: side * side)
    // Main object box (20x20 = 400 px) with a 1-px interior pinhole.
    for y in 20..<40 {
      for x in 20..<40 { logits[y * side + x] = 8 }
    }
    logits[30 * side + 30] = -2
    // Isolated 2-px noise speckle far away.
    logits[2 * side + 2] = 5
    logits[2 * side + 3] = 5

    let loops = EdgeTAMTracker.logitsToLoops(logits, side: side, minPixels: 8)
    #expect(loops.count == 1)
    let xs = loops[0].map { $0[0] }, ys = loops[0].map { $0[1] }
    #expect((xs.min() ?? 0) > 0.25 && (xs.max() ?? 1) < 0.70)
    #expect((ys.min() ?? 0) > 0.25 && (ys.max() ?? 1) < 0.70)

    // All-negative logits -> empty absent outline.
    #expect(EdgeTAMTracker.logitsToLoops([Float](repeating: -10, count: side * side), side: side).isEmpty)
  }

  @Test func unavailableModelDirectoryReturnsNilCleanly() throws {
    let emptyDir = FileManager.default.temporaryDirectory.appendingPathComponent("edgetam-empty-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: emptyDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: emptyDir) }

    #expect(EdgeTAMTracker.modelDirectory(override: emptyDir) == nil)
    let pic = QuickBrush.Picture(rgb: [Float](repeating: 0.5, count: 64 * 64 * 3), w: 64, h: 64)
    let stroke = EditDocument.Stroke(t: 0, size: 0.05, points: [[0.5, 0.5]])
    #expect(EdgeTAMTracker.segment(picture: pic, stroke: stroke, modelDirectory: emptyDir) == nil)
  }

  // MARK: - Real Core ML model verification (runs when models are staged in /tmp/edgetam-test)

  @Test func realEdgeTAMTracksArbitraryMovingObjectAcrossOcclusionBidirectionally() throws {
    let modelDir = URL(fileURLWithPath: "/tmp/edgetam-test")
    guard EdgeTAMTracker.modelDirectory(override: modelDir) != nil else { return }

    // Helper: draws a multi-part red car/vehicle shape (non-person!) on a textured room/road background, or nil when occluded.
    func drawVehicleFrame(cx: Double?, cy: Double, w: Int = 320, h: Int = 240) -> CVPixelBuffer {
      var pb: CVPixelBuffer?
      let attrs: [CFString: Any] = [
        kCVPixelBufferCGImageCompatibilityKey: true,
        kCVPixelBufferCGBitmapContextCompatibilityKey: true,
        kCVPixelBufferIOSurfacePropertiesKey: [:],
      ]
      CVPixelBufferCreate(kCFAllocatorDefault, w, h, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pb)
      let buf = pb!
      CVPixelBufferLockBaseAddress(buf, [])
      let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buf), width: w, height: h, bitsPerComponent: 8,
                          bytesPerRow: CVPixelBufferGetBytesPerRow(buf), space: CGColorSpaceCreateDeviceRGB(),
                          bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
      // Sky + textured road background (y up in CGContext).
      ctx.setFillColor(red: 0.25, green: 0.40, blue: 0.65, alpha: 1)
      ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
      ctx.setFillColor(red: 0.28, green: 0.30, blue: 0.33, alpha: 1)
      ctx.fill(CGRect(x: 0, y: 0, width: w, height: h / 2))
      if let cx {
        let px = cx * Double(w)
        let py = (1.0 - cy) * Double(h)
        // Car body (bright orange-red) + dark cabin roof + wheels.
        ctx.setFillColor(red: 0.92, green: 0.25, blue: 0.14, alpha: 1)
        ctx.fill(CGRect(x: px - 36, y: py - 14, width: 72, height: 24))
        ctx.setFillColor(red: 0.95, green: 0.35, blue: 0.18, alpha: 1)
        ctx.fill(CGRect(x: px - 22, y: py + 8, width: 44, height: 14))
        ctx.setFillColor(red: 0.08, green: 0.08, blue: 0.10, alpha: 1)
        ctx.fillEllipse(in: CGRect(x: px - 28, y: py - 22, width: 16, height: 16))
        ctx.fillEllipse(in: CGRect(x: px + 12, y: py - 22, width: 16, height: 16))
      }
      CVPixelBufferUnlockBaseAddress(buf, [])
      return buf
    }

    // 7 frames: car moves across 0.22 -> 0.34 -> 0.46 (start!) -> 0.58 -> occluded (nil!) -> 0.74 -> 0.82.
    let positions: [Double?] = [0.22, 0.34, 0.46, 0.58, nil, 0.74, 0.82]
    let w = 320, h = 240
    let frames: [(t: Double, buffer: CVPixelBuffer)] = positions.enumerated().map { idx, cx in
      (Double(idx) / 10.0, drawVehicleFrame(cx: cx, cy: 0.55, w: w, h: h))
    }

    // 1) Verify single-frame Smart snap isolates the car on frame 2 (cx = 0.46) via QuickBrush.snap + EdgeTAM.
    let startIdx = 2
    let startPic = try #require(QuickBrush.picture(frames[startIdx].buffer, w: w, h: h))
    var stroke = EditDocument.Stroke(t: frames[startIdx].t, size: 0.05, points: [[0.46, 0.55]])

    let prevProvider = EdgeTAMTracker.modelDirectoryProvider
    EdgeTAMTracker.modelDirectoryProvider = { modelDir }
    defer {
      EdgeTAMTracker.modelDirectoryProvider = prevProvider
      EdgeTAMTracker.unload()
    }

    let snappedFill = try #require(QuickBrush.snap(stroke, picture: startPic, cut: nil))
    stroke.fill = snappedFill

    // 2) Bidirectional track from middle frame (startIdx = 2) across backward, forward, occlusion, and reappearance.
    let tracked = try #require(try EdgeTAMTracker.track(frames: frames, w: w, h: h, start: startIdx, stroke: stroke, modelDirectory: modelDir))
    #expect(tracked.count == frames.count)
    #expect(tracked[startIdx] == nil) // painted frame keeps exact user outline

    func loopCentroidX(_ loops: [[[Double]]]) -> Double? {
      let pts = loops.flatMap { $0 }
      guard !pts.isEmpty else { return nil }
      return pts.reduce(0.0) { $0 + $1[0] } / Double(pts.count)
    }

    for (idx, expectedX) in positions.enumerated() where idx != startIdx {
      let loops = try #require(tracked[idx], "frame \(idx) should have an explicit tracked entry")
      if let expectedX {
        #expect(!loops.isEmpty, "frame \(idx) vehicle at x=\(expectedX) must stay tracked")
        let cx = try #require(loopCentroidX(loops))
        #expect(abs(cx - expectedX) < 0.06, "frame \(idx) centroid \(cx) drifted from \(expectedX)")
      } else {
        #expect(loops.isEmpty, "occluded frame \(idx) must emit empty outline []")
      }
    }
  }
}
