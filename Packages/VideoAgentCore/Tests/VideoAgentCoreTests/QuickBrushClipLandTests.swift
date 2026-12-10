// One Quick brush scribble across a landscape on a video clip keeps all the land, as on a photo: the painted frame may
// keep the land under its sky (QuickBrush.land), and each frame the stroke is followed through holds that choice
// (StrokeTracker.reshape `land`), so a shot crossing one of the rule's lines partway doesn't jump between keeping the
// land and cutting back.
import Testing
import Foundation
import AVFoundation
import CoreImage
@testable import VideoAgentCore

@Suite struct QuickBrushClipLandTests {
  /// The diagonal scribble from the ridge down over the grass (QuickBrushAcrossAreasTests' landscape).
  static let scribble = EditDocument.Stroke(id: "land", t: 0, size: 0.04, points: [[0.6, 0.38], [0.55, 0.5], [0.5, 0.62], [0.45, 0.85]])

  /// The share of the land and of the sky that `on` keeps (the landscape panned `offset` px right).
  static func kept(_ on: (Int) -> Bool, w: Int = QuickBrushAcrossAreasTests.w, h: Int = QuickBrushAcrossAreasTests.h, offset: Int = 0) -> (land: Double, sky: Double) {
    var land = 0, landHit = 0, sky = 0, skyHit = 0
    for y in 0..<h { for x in 0..<w {
      if QuickBrushAcrossAreasTests.area(x + offset, y) == 0 { sky += 1; if on(y * w + x) { skyHit += 1 } } else { land += 1; if on(y * w + x) { landHit += 1 } }
    } }
    return (Double(landHit) / Double(max(1, land)), Double(skyHit) / Double(max(1, sky)))
  }

  @Test func theFramesFollowedThroughHoldThePaintedFramesChoice() throws {
    let p = QuickBrushAcrossAreasTests.picture()
    var stroke = Self.scribble
    stroke.fill = try #require(QuickBrush.snap(stroke, picture: p, cut: nil))
    #expect(StrokeTracker.keepsLand(stroke, picture: p, subjects: nil), "the landscape's scribble kept the land")
    // painted over what was kept already (the editor's snap saw the cut-out: here only the hills and the lake filled), the
    // land found without it isn't the same thing: not taken as the land, so no frame jumps out to the whole of it
    var hills = Self.scribble
    hills.fill = [[[0, 118 / 270.0], [1, 118 / 270.0], [1, 176 / 270.0], [0, 176 / 270.0]]]
    #expect(!StrokeTracker.keepsLand(hills, picture: p, subjects: nil), "a fill of the hills alone isn't the land")
    // the land found again on a frame of it: the land, not the sky
    let again = try #require(StrokeTracker.reshape(stroke, at: .still, picture: p, subjects: nil, land: true), "the land not found again")
    var b = stroke
    b.fill = again
    let bytes = Cutout.strokeBytes(b, w: p.w, h: p.h)
    let k = Self.kept { bytes[$0] > 127 }
    #expect(k.land > 0.9 && k.sky < 0.05, "land \(k.land), sky \(k.sky)")
    // without the land's rule (the painted frame didn't keep the land), it's never the land: the leak's cut-back, if any
    if let cutBack = StrokeTracker.reshape(stroke, at: .still, picture: p, subjects: nil, land: false) {
      var c = stroke
      c.fill = cutBack
      let cb = Cutout.strokeBytes(c, w: p.w, h: p.h)
      let kc = Self.kept { cb[$0] > 127 }
      #expect(kc.land < 0.9, "without the land's rule it isn't the land: land \(kc.land), sky \(kc.sky)")
    }
    // a frame that isn't a landscape any more (the land's rule fails there): with the land chosen nothing is found, though a
    // snap there would find the rectangle; the shape before stands in, then the moved outline
    let rect = StrokeShapesTests.frame(width: 90)
    var bottle = StrokeShapesTests.scribble
    bottle.fill = try #require(QuickBrush.snap(bottle, picture: rect, cut: nil))
    #expect(StrokeTracker.reshape(bottle, at: .still, picture: rect, subjects: nil) != nil, "the rectangle found without the land's rule")
    #expect(StrokeTracker.reshape(bottle, at: .still, picture: rect, subjects: nil, land: true) == nil, "the land chosen: nothing else counts")
    #expect(!StrokeTracker.keepsLand(bottle, picture: rect, subjects: nil), "a rectangle on a plain ground isn't a landscape")
    var erase = stroke
    erase.erase = true
    #expect(!StrokeTracker.keepsLand(erase, picture: p, subjects: nil), "Quick erase never keeps the land")
  }
}

@Suite(.media) struct QuickBrushClipLandTrackerTests {
  /// The landscape panned right 2 px a frame over 30 frames at 30 fps (480 × 270).
  static func panningMovie(_ url: URL) async throws {
    let w = QuickBrushAcrossAreasTests.w, h = QuickBrushAcrossAreasTests.h
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
                                                                       AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 6_000_000]])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
    writer.add(input)
    writer.startWriting(); writer.startSession(atSourceTime: .zero)
    let wide = 600, scene = QuickBrushAcrossAreasTests.picture(width: wide)
    for f in 0..<30 {
      while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
      var pb: CVPixelBuffer?
      CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
      let buffer = try #require(pb)
      CVPixelBufferLockBaseAddress(buffer, [])
      let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(buffer)
      for y in 0..<h { for x in 0..<w {
        let i = (y * wide + x + 2 * f) * 3, q = base + y * row + x * 4
        func byte(_ v: Float) -> UInt8 { UInt8(min(1, max(0, v)) * 255) }
        q[0] = byte(scene.rgb[i + 2]); q[1] = byte(scene.rgb[i + 1]); q[2] = byte(scene.rgb[i]); q[3] = 255
      } }
      CVPixelBufferUnlockBaseAddress(buffer, [])
      adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: 30))
    }
    input.markAsFinished()
    await writer.finishWriting()
  }

  /// Painted on the first frame of a drifting landscape: the land is kept on that frame, found again on nearly every
  /// frame after, and on the last the whole land is kept and the sky goes (what the preview and the saved video draw).
  @Test func aScribbleAcrossALandscapeClipKeepsTheLandOnEveryFrame() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("panning-\(UUID().uuidString).mov")
    defer { try? FileManager.default.removeItem(at: url) }
    try await Self.panningMovie(url)
    let first = try await QuickBrush.picture(url, at: 0)
    var stroke = QuickBrushClipLandTests.scribble
    // (as the editor snaps a clip's scribble now: the land's rule allowed on the painted frame)
    stroke.fill = try #require(QuickBrush.snap(stroke, picture: first, cut: nil, subjects: QuickBrush.subjects(first)))
    let bytes = Cutout.strokeBytes(stroke, w: first.w, h: first.h)
    let k0 = QuickBrushClipLandTests.kept { bytes[$0] > 127 }
    #expect(k0.land > 0.9 && k0.sky < 0.05, "the painted frame: land \(k0.land), sky \(k0.sky)")
    let track = try await StrokeTracker.track(url, from: 0, to: 1, stroke: stroke)
    let shapes = try #require(track.shapes, "no shapes worked out")
    #expect(shapes.dropFirst().filter { $0 != nil }.count >= 25, "found again on nearly every frame: \(shapes.filter { $0 != nil }.count)")
    let look = EditDocument.ClipBackground(cutout: Cutout.custom, strokes: [stroke])
    let w = QuickBrushAcrossAreasTests.w, h = QuickBrushAcrossAreasTests.h
    let e = CGRect(x: 0, y: 0, width: w, height: h), last = track.times.last!
    let m = try #require(Cutout.customMask(look, frame: e, at: last) { _ in track })
    // the mask read whole, rows top first (its 2 px a frame of pan: 58 px by the last)
    var px = [UInt8](repeating: 0, count: w * h * 4)
    CIContext().render(m, toBitmap: &px, rowBytes: w * 4, bounds: e, format: .RGBA8, colorSpace: nil)
    let k = QuickBrushClipLandTests.kept({ px[$0 * 4] > 127 }, offset: 58)
    #expect(k.land > 0.9, "the last frame's land kept: \(k.land)")
    #expect(k.sky < 0.05, "the last frame's sky gone: \(k.sky)")
  }

  /// A longer drifting landscape clip (150 frames / 5 s at 30 fps) with hard-edged clouds drifting across the sky:
  /// every frame drops the clouds with the sky, keeps the land, and finishes follow-through quickly.
  @Test(.slow) func aLongCloudyLandscapeClipFollowsThroughQuicklyAndDropsTheClouds() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("cloudy-pan-\(UUID().uuidString).mov")
    defer { try? FileManager.default.removeItem(at: url) }
    let w = QuickBrushAcrossAreasTests.w, h = QuickBrushAcrossAreasTests.h, wide = 820
    let baseScene = QuickBrushAcrossAreasTests.picture(width: wide)
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
      AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
      AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 6_000_000],
    ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
      kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
    ])
    writer.add(input)
    writer.startWriting(); writer.startSession(atSourceTime: .zero)
    func inCloud(_ sx: Int, _ y: Int) -> Bool {
      let c1 = pow(Double(sx - 120) / 40, 2) + pow(Double(y - 26) / 12, 2) <= 1
      let c2 = pow(Double(sx - 340) / 55, 2) + pow(Double(y - 28) / 14, 2) <= 1
      let c3 = pow(Double(sx - 590) / 48, 2) + pow(Double(y - 24) / 13, 2) <= 1
      return c1 || c2 || c3
    }
    let frameCount = 150
    for f in 0..<frameCount {
      while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
      var pb: CVPixelBuffer?
      CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
      let buffer = try #require(pb)
      CVPixelBufferLockBaseAddress(buffer, [])
      let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(buffer)
      let pan = 2 * f, cloudPan = 3 * f
      for y in 0..<h {
        for x in 0..<w {
          let sx = x + pan
          let i = (y * wide + sx) * 3, q = base + y * row + x * 4
          func byte(_ v: Float) -> UInt8 { UInt8(min(1, max(0, v)) * 255) }
          if QuickBrushAcrossAreasTests.area(sx, y) == 0 && inCloud(x + cloudPan, y) {
            q[0] = 248; q[1] = 244; q[2] = 242; q[3] = 255
          } else {
            q[0] = byte(baseScene.rgb[i + 2]); q[1] = byte(baseScene.rgb[i + 1]); q[2] = byte(baseScene.rgb[i]); q[3] = 255
          }
        }
      }
      CVPixelBufferUnlockBaseAddress(buffer, [])
      adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: 30))
    }
    input.markAsFinished()
    await writer.finishWriting()

    let first = try await QuickBrush.picture(url, at: 0)
    var stroke = QuickBrushClipLandTests.scribble
    stroke.fill = try #require(QuickBrush.snap(stroke, picture: first, cut: nil, subjects: QuickBrush.subjects(first)))
    let t0 = ContinuousClock.now
    let track = try await StrokeTracker.track(url, from: 0, to: 5, stroke: stroke)
    let elapsed = t0.duration(to: .now)
    let shapes = try #require(track.shapes, "no shapes worked out")
    #expect(shapes.dropFirst().filter { $0 != nil }.count >= 140, "found again across the 5 s cloudy pan: \(shapes.filter { $0 != nil }.count) of \(frameCount)")
    #expect(elapsed < .seconds(25), "5 s (150 frames) landscape follow-through finished in \(elapsed)")
    let look = EditDocument.ClipBackground(cutout: Cutout.custom, strokes: [stroke])
    let e = CGRect(x: 0, y: 0, width: w, height: h), last = track.times.last!
    let m = try #require(Cutout.customMask(look, frame: e, at: last) { _ in track })
    var px = [UInt8](repeating: 0, count: w * h * 4)
    CIContext().render(m, toBitmap: &px, rowBytes: w * 4, bounds: e, format: .RGBA8, colorSpace: nil)
    let k = QuickBrushClipLandTests.kept({ px[$0 * 4] > 127 }, offset: 2 * (frameCount - 1))
    #expect(k.land > 0.9, "last frame keeps the land: \(k.land)")
    #expect(k.sky < 0.05, "last frame drops the cloudy sky: \(k.sky)")
  }
}
