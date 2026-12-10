import AVFoundation
import Foundation
import Testing
@testable import VideoAgentCore

/// Smooth slow-mo on footage filmed at a high frame rate: every slowed frame of the
/// saved video is made between the footage's two frames either side of its time, however close together they are; and
/// ordinary footage's slowed frames are as they were.
@Suite(.serialized) struct SmoothSlowMoHighFrameRateTests {
  /// The square's centre in each output frame of a render of `piece` from `clip`, at the middle of each of `count` frames.
  private func centres(_ clip: URL, piece: String, count: Int) async throws -> [Double] {
    let out = FileManager.default.temporaryDirectory.appendingPathComponent("va-hfr-\(UUID().uuidString).mp4")
    defer { try? FileManager.default.removeItem(at: out) }
    let doc = try JSONDecoder().decode(EditDocument.self, from: Data("""
    {"format": {"width": 180, "height": 320, "fps": 30}, "pieces": [\(piece)]}
    """.utf8))
    _ = try await Renderer(doc, media: ["c": clip]).render(to: out)
    let gen = AVAssetImageGenerator(asset: AVURLAsset(url: out))
    gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
    var xs: [Double] = []
    for i in 0..<count { xs.append(centre(try await gen.image(at: CMTime(value: CMTimeValue(i * 2 + 1), timescale: 60)).image)) }
    return xs
  }

  /// 120 fps footage of a square moving 2 px a frame, slowed to 0.1x in a 30 fps edit with Faster process: the footage
  /// moves 0.8 px an output frame, and every output frame moves on (it held each footage frame two or three frames).
  @Test func a120FPSClipAtATenthIsSmoothNotHeld() async throws {
    let clip = try await squareClip(fps: 120, frames: 60, step: 2)
    defer { try? FileManager.default.removeItem(at: clip) }
    let xs = try await centres(clip, piece: #"{"clip": "c", "in": 0, "out": 0.2, "speed": 0.1, "smooth": "blend"}"#, count: 56)
    let held = zip(xs, xs.dropFirst()).filter { abs($1 - $0) < 0.3 }.count
    print("120 fps at 0.1x, square centres: \(xs.map { String(format: "%.1f", $0) })")
    #expect(held <= 3, "\(held) of 55 output frames held the one before: \(xs.map { String(format: "%.1f", $0) })")
    #expect(zip(xs, xs.dropFirst()).allSatisfy { $1 >= $0 - 0.5 }, "the square goes back: \(xs)")
    // and each where the footage's motion puts it: 0.8 px on a frame from the first, the blend of the two either side
    #expect(xs.indices.allSatisfy { abs(xs[$0] - (xs[0] + 0.8 * Double($0))) <= 0.4 }, "off the square's path: \(xs.map { String(format: "%.1f", $0) })")
  }

  /// 30 fps footage of a square moving 8 px a frame, slowed to 0.25x with Faster process in a 30 fps edit: the square's
  /// centres are what they were before, frame for frame.
  @Test func ordinaryFootageDrawsAsBefore() async throws {
    let clip = try await squareClip(fps: 30, frames: 30, step: 8)
    defer { try? FileManager.default.removeItem(at: clip) }
    let xs = try await centres(clip, piece: #"{"clip": "c", "in": 0, "out": 0.4, "speed": 0.25, "smooth": "blend"}"#, count: 44)
    let before: [Double] = [34, 37, 38, 40, 42, 45, 46, 48, 50, 53, 54, 56, 58, 61, 62, 64, 66, 69, 70, 72, 74, 77, 78, 80, 82, 85,
                            87, 88, 90, 93, 94, 96, 98, 101, 102, 104, 106, 109, 110, 112, 114, 117, 118, 120]
    #expect(zip(xs, before).allSatisfy { abs($0 - $1) <= 0.6 }, "changed: \(xs.map { Int($0.rounded()) }) against \(before.map { Int($0) })")
  }
}

/// The middle of the bright square in a frame, in pixels from the left (the brightness-weighted mean along a row band).
private func centre(_ cg: CGImage) -> Double {
  let w = cg.width, h = cg.height
  var px = [UInt8](repeating: 0, count: w * h * 4)
  let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
  var sum = 0.0, weight = 0.0
  for y in (h / 2 - 10)..<(h / 2 + 10) {
    for x in 0..<w {
      let g = max(0, Double(px[(y * w + x) * 4 + 1]) - 40)
      sum += g * Double(x); weight += g
    }
  }
  return weight > 0 ? sum / weight : 0
}

/// A 180×320 clip at `fps` of `frames` frames: a white 30 px square moving right `step` px a frame on dark grey, from x 20.
private func squareClip(fps: Int, frames: Int, step: CGFloat) async throws -> URL {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent("va-square-\(fps)-\(UUID().uuidString).mov")
  let w = 180, h = 320
  let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
  let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h])
  let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vIn, sourcePixelBufferAttributes: [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
  vIn.expectsMediaDataInRealTime = false
  writer.add(vIn)
  guard writer.startWriting() else { throw writer.error ?? RenderError("writer failed") }
  writer.startSession(atSourceTime: .zero)
  for f in 0..<frames {
    while !vIn.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
    var pb: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
    CVPixelBufferLockBaseAddress(pb!, [])
    let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb!), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pb!),
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    ctx.setFillColor(gray: 0.1, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: 20 + CGFloat(f) * step, y: CGFloat(h) / 2 - 15, width: 30, height: 30))
    CVPixelBufferUnlockBaseAddress(pb!, [])
    guard adaptor.append(pb!, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps))) else {
      throw writer.error ?? RenderError("video append failed")
    }
  }
  vIn.markAsFinished()
  await writer.finishWriting()
  if writer.status != .completed { throw writer.error ?? RenderError("writer didn't finish") }
  return url
}
