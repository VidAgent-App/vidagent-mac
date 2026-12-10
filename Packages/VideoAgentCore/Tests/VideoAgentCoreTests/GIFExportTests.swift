// Save as a GIF: the stops and their defaults, the GIF's size for each shape, its frame times adding up to its length at
// every rate, the cap on long videos, and a short edit rendered and written as a GIF: an animated image that loops, with
// the frame count, size and length its settings promise, its pictures moving, and its size under the panel's estimate.
import Testing
import Foundation
import AVFoundation
import CoreImage
import ImageIO
@testable import VideoAgentCore

@Suite struct GIFExportModelTests {
  @Test func defaultsAndStops() {
    let g = GIFExport()
    #expect(g.shortSide == 320 && g.fps == 15)
    #expect(GIFExport.shortSides == [240, 320, 480, 640] && GIFExport.frameRates == [10, 15, 20, 25])
    #expect(GIFExport(shortSide: 1080, fps: 60) == GIFExport(shortSide: 640, fps: 25), "past the top: the top stop")
    #expect(GIFExport(shortSide: 300, fps: 12) == GIFExport(shortSide: 320, fps: 10))
    #expect(GIFExport(shortSide: 0, fps: 0) == GIFExport(shortSide: 240, fps: 10))
  }

  @Test func theSizeForEachShape() {
    let g = GIFExport()
    let tall = g.output(width: 1080, height: 1920)
    #expect(tall.width == 320 && tall.height == 568, "\(tall)")        // 568.9 rounds to 569, odd: down to even
    let wide = g.output(width: 1920, height: 1080)
    #expect(wide.width == 568 && wide.height == 320)
    let square = GIFExport(shortSide: 640, fps: 15).output(width: 1080, height: 1080)
    #expect(square.width == 640 && square.height == 640)
    for side in GIFExport.shortSides {
      let o = GIFExport(shortSide: side).output(width: 720, height: 1280)
      #expect(o.width == side && o.height % 2 == 0, "\(side): \(o)")
    }
  }

  /// A GIF counts in hundredths: whatever the rate, the frames of a second add up to a second, none shorter than 4
  /// hundredths (what browsers play as written).
  @Test func frameTimesAddUpAtEveryRate() {
    for fps in GIFExport.frameRates {
      let delays = (0..<fps * 3).map { GIFExport.frameDelay($0, fps: fps) }
      #expect(abs(delays.reduce(0, +) - 3) < 0.0001, "\(fps): \(delays.reduce(0, +))")
      #expect(delays.allSatisfy { $0 >= 0.04 - 1e-9 }, "\(fps): \(delays.min() ?? 0)")
    }
    #expect((0..<6).map { GIFExport.frameDelay($0, fps: 15) } == [0.07, 0.06, 0.07, 0.07, 0.06, 0.07])
  }

  @Test func aLongVideoGivesItsFirstThirtySeconds() {
    let g = GIFExport()
    #expect(g.frames(seconds: 2) == 30 && g.frames(seconds: 120) == 450)
    #expect(!GIFExport.isCut(30) && GIFExport.isCut(30.5))
    let long = try! JSONDecoder().decode(EditDocument.self, from: Data(#"{"format":{"width":1080,"height":1920,"fps":30},"pieces":[{"clip":"c","in":0,"out":45}]}"#.utf8))
    #expect(g.options(for: long).to == 30)
    let short = try! JSONDecoder().decode(EditDocument.self, from: Data(#"{"format":{"width":1080,"height":1920,"fps":30},"pieces":[{"clip":"c","in":0,"out":5}]}"#.utf8))
    let o = g.options(for: short)
    #expect(o.to == nil && !o.audio && o.evenSize && abs(o.scale - 320.0 / 1080) < 1e-9)
    #expect(g.prepared(short).format.fps == 15)
    #expect(g.estimatedBytes(seconds: 60, width: 1080, height: 1920) == g.estimatedBytes(seconds: 30, width: 1080, height: 1920))
    #expect(g.estimatedBytes(seconds: 0, width: 1080, height: 1920) == 0)
  }
}

/// The frame-at-a-time writer (GIFWriter): frames in three quite different colours each keep theirs (each carries its own
/// colour table), with their times, the size of the first, and the loop.
@Suite struct GIFWriterTests {
  private func solid(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, w: Int = 64, h: Int = 96) -> CGImage {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(red: r, green: g, blue: b, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    return ctx.makeImage()!
  }
  private func colour(_ url: URL, _ i: Int) -> (Double, Double, Double)? {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, i, nil) else { return nil }
    var px = [UInt8](repeating: 0, count: 4)
    let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    return (Double(px[0]) / 255, Double(px[1]) / 255, Double(px[2]) / 255)
  }

  @Test func framesKeepTheirColoursTimesAndTheLoop() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("va-gifwriter-\(UUID().uuidString).gif")
    defer { try? FileManager.default.removeItem(at: url) }
    let w = try GIFWriter(url: url)
    let colours: [(CGFloat, CGFloat, CGFloat)] = [(1, 0, 0), (0, 0.8, 0.2), (0.1, 0.2, 1)]
    for (i, c) in colours.enumerated() { try w.add(solid(c.0, c.1, c.2), delay: [0.07, 0.06, 0.1][i]) }
    try w.finish()
    #expect(w.frames == 3 && w.width == 64 && w.height == 96)
    let read = try #require(GIFExport.read(url))
    #expect(read.frames == 3 && read.width == 64 && read.height == 96)
    #expect(abs(read.seconds - 0.23) < 0.0001, "\(read.seconds)")
    #expect(GIFExport.loops(url))
    for (i, c) in colours.enumerated() {
      let got = try #require(colour(url, i))
      #expect(abs(got.0 - c.0) < 0.06 && abs(got.1 - c.1) < 0.06 && abs(got.2 - c.2) < 0.06, "frame \(i): \(got) for \(c)")
    }
  }

  @Test func aBrokenFrameIsSaidSo() {
    #expect(throws: GIFWriter.Failure.self) { try GIFWriter.picture(inGIF: Data("GIF89a".utf8)) }
    #expect(throws: GIFWriter.Failure.self) { try GIFWriter.picture(inGIF: Data(repeating: 0, count: 40)) }
  }
}

@Suite(.serialized, .media) struct GIFExportRenderTests {
  /// A 2 s edit of a 1080 × 1920 video, saved as a GIF at each frame rate and at two sizes: an animated GIF that loops,
  /// with seconds × rate frames, the size promised, 2 s long, and its pictures changing over its length.
  @Test func aShortEditMakesAnAnimatedGIF() async throws {
    let clip = try await GIFSource.make(width: 540, height: 960, seconds: 3)
    defer { try? FileManager.default.removeItem(at: clip) }
    let doc = try JSONDecoder().decode(EditDocument.self, from: Data(#"{"format":{"width":1080,"height":1920,"fps":30},"pieces":[{"clip":"c","in":0.5,"out":2.5}]}"#.utf8))
    for (side, fps) in [(320, 10), (320, 15), (240, 20), (480, 25)] {
      let g = GIFExport(shortSide: side, fps: fps)
      let report = try await GIFSource.gif(doc, g, media: ["c": clip])
      defer { try? FileManager.default.removeItem(at: report.url) }
      let o = g.output(width: 1080, height: 1920)
      let read = try #require(GIFExport.read(report.url), "\(side)p \(fps): not a GIF")
      #expect(read.frames == 2 * fps && report.made.frames == read.frames, "\(side)p \(fps): \(read.frames) frames")
      #expect(read.width == o.width && read.height == o.height, "\(side)p \(fps): \(read.width)×\(read.height)")
      #expect(abs(read.seconds - 2) < 0.011, "\(side)p \(fps): \(read.seconds) s")
      #expect(GIFExport.loops(report.url), "\(side)p \(fps): doesn't loop")
      #expect(read.bytes > 0 && read.bytes == report.made.bytes)
      // it moves: the first frame is dark, the last bright (the clip brightens over its length)
      let first = try #require(GIFSource.brightness(report.url, frame: 0)), last = try #require(GIFSource.brightness(report.url, frame: read.frames - 1))
      #expect(last - first > 0.3, "\(side)p \(fps): \(first) → \(last)")
    }
  }

  /// How big a GIF comes out against the panel's estimate (half a byte a pixel a frame): a flat picture far under it; the
  /// worst there is, fresh noise in every pixel of every frame (nothing for the GIF to pack), at most three times it.
  @Test func theEstimateAgainstTheBestAndWorstPictures() async throws {
    let doc = try JSONDecoder().decode(EditDocument.self, from: Data(#"{"format":{"width":1080,"height":1920,"fps":30},"pieces":[{"clip":"c","in":0,"out":1}]}"#.utf8))
    let g = GIFExport()
    let estimate = g.estimatedBytes(seconds: 1, width: 1080, height: 1920)
    for noise in [false, true] {
      let clip = try await GIFSource.make(width: 360, height: 640, seconds: 1, noise: noise)
      defer { try? FileManager.default.removeItem(at: clip) }
      let report = try await GIFSource.gif(doc, g, media: ["c": clip])
      defer { try? FileManager.default.removeItem(at: report.url) }
      let ratio = Double(report.made.bytes) / Double(estimate)
      print("[gif estimate] \(noise ? "noise" : "flat"): \(report.made.bytes) bytes, \(String(format: "%.2f", ratio)) of the estimate \(estimate)")
      if noise { #expect(ratio < 3, "noise: \(ratio) of the estimate") } else { #expect(ratio < 0.5, "flat: \(ratio) of the estimate") }
    }
  }
}

// MARK: helpers

enum GIFSource {
  /// The GIF of `doc` as the app makes it: the render at the GIF's settings, then its frames into a GIF.
  static func gif(_ doc: EditDocument, _ g: GIFExport, media: [String: URL]) async throws -> (url: URL, made: GIFExport.Report) {
    let d = g.prepared(doc)
    let video = FileManager.default.temporaryDirectory.appendingPathComponent("va-gif-src-\(UUID().uuidString).mp4")
    defer { try? FileManager.default.removeItem(at: video) }
    _ = try await Renderer(d, media: media).render(to: video, options: g.options(for: d))
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("va-gif-\(UUID().uuidString).gif")
    return (url, try await GIFExport.write(video: video, to: url, fps: g.fps))
  }

  /// The mean brightness (0…1) of one frame of a GIF.
  static func brightness(_ url: URL, frame: Int) -> Double? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, frame, nil) else { return nil }
    let w = 8, h = 8
    var px = [UInt8](repeating: 0, count: w * h * 4)
    guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    var sum = 0.0
    for i in stride(from: 0, to: px.count, by: 4) { sum += (Double(px[i]) + Double(px[i + 1]) + Double(px[i + 2])) / 3 }
    return sum / Double(w * h) / 255
  }

  /// A 30 fps clip that goes from black to white over its length; or, with `noise`, random noise in every frame.
  static func make(width w: Int, height h: Int, seconds: Double, noise: Bool = false) async throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("va-gif-clip-\(UUID().uuidString).mov")
    let frames = Int(seconds * 30)
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: noise ? AVVideoCodecType.proRes422 : AVVideoCodecType.h264,
                                                                         AVVideoWidthKey: w, AVVideoHeightKey: h])
    input.expectsMediaDataInRealTime = false
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
    writer.add(input)
    guard writer.startWriting() else { throw writer.error ?? RenderError("writer failed") }
    writer.startSession(atSourceTime: .zero)
    var rng = SystemRandomNumberGenerator()
    for f in 0..<frames {
      while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
      guard let pool = adaptor.pixelBufferPool else { throw RenderError("no pool") }
      var buffer: CVPixelBuffer?
      CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
      guard let b = buffer else { throw RenderError("no buffer") }
      CVPixelBufferLockBaseAddress(b, [])
      let base = CVPixelBufferGetBaseAddress(b)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(b)
      let grey = UInt8(Double(f) / Double(max(frames - 1, 1)) * 255)
      for y in 0..<h {
        for x in 0..<w {
          let p = base + y * row + x * 4
          if noise { let v = UInt32.random(in: 0...0xFFFFFF, using: &rng); p[0] = UInt8(v & 255); p[1] = UInt8((v >> 8) & 255); p[2] = UInt8(v >> 16) }
          else { p[0] = grey; p[1] = grey; p[2] = grey }
          p[3] = 255
        }
      }
      CVPixelBufferUnlockBaseAddress(b, [])
      adaptor.append(b, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: 30))
    }
    input.markAsFinished()
    await writer.finishWriting()
    if writer.status != .completed { throw writer.error ?? RenderError("writer failed") }
    return url
  }
}
