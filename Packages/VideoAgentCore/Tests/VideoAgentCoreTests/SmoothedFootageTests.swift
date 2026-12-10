import AVFoundation
import Foundation
import Testing
@testable import VideoAgentCore

/// The editor's copy of a slowed piece with Smooth slow-mo: its footage as the timeline plays it, each slowed frame made
/// between the footage's two either side, as the saved video makes them, for the preview.
@Suite(.serialized) struct SmoothedFootageTests {
  private func piece(_ fields: [String: Any]) -> TimelineCut.Piece {
    var p: [String: Any] = ["clip": "c", "in": 0.0, "out": 0.4]
    for (k, v) in fields { p[k] = v }
    return TimelineCut(edit: ["pieces": [p]], sourceLength: ["c": 1]).pieces[0]
  }

  /// One frame for each of the edit's over the piece's length on the timeline, each at the footage second the timeline
  /// plays there; slowed where its speed is under 1x.
  @Test func itsFramesAreTheTimelinesAtItsSpeed() {
    let slow = SmoothedFootage.plan(piece(["speed": 0.25, "smooth": "blend"]), fps: 30)
    #expect(slow.count == 48, "0.4 s of footage at 0.25x is 1.6 s: \(slow.count) frames")
    #expect(abs(slow[4].source - 4.0 / 30 * 0.25) < 1e-9 && slow.allSatisfy(\.slowed))
    let normal = SmoothedFootage.plan(piece(["speed": 1.0, "smooth": "blend"]), fps: 30)
    #expect(normal.count == 12 && !normal.contains(where: \.slowed))
  }

  /// Only a slowed video with Smooth slow-mo set, played forwards, wants one; its name changes with what it's made from.
  @Test func whoWantsOneAndItsName() {
    #expect(SmoothedFootage.wanted(piece(["speed": 0.5, "smooth": "flow"])))
    #expect(!SmoothedFootage.wanted(piece(["speed": 0.5])), "Smooth slow-mo off")
    #expect(!SmoothedFootage.wanted(piece(["speed": 1.0, "smooth": "flow"])), "not slowed")
    #expect(!SmoothedFootage.wanted(piece(["speed": 0.5, "smooth": "flow", "reverse": true])), "reversed")
    let a = SmoothedFootage.name(piece(["speed": 0.5, "smooth": "flow"]), source: "f1", fps: 30)
    #expect(a == SmoothedFootage.name(piece(["speed": 0.5, "smooth": "flow"]), source: "f1", fps: 30))
    for other in [SmoothedFootage.name(piece(["speed": 0.25, "smooth": "flow"]), source: "f1", fps: 30),
                  SmoothedFootage.name(piece(["speed": 0.5, "smooth": "blend"]), source: "f1", fps: 30),
                  SmoothedFootage.name(piece(["speed": 0.5, "smooth": "flow", "out": 0.5]), source: "f1", fps: 30),
                  SmoothedFootage.name(piece(["speed": 0.5, "smooth": "flow"]), source: "f2", fps: 30),
                  SmoothedFootage.name(piece(["speed": 0.5, "smooth": "flow"]), source: "f1", fps: 60)] {
      #expect(other != a)
    }
  }

  /// Made from a square moving 8 px a frame, slowed to 0.25x with Faster process: 1.6 s at the edit's 30 frames a second,
  /// three of every four frames made between the footage's own (the square only ever moving on), each where the saved
  /// video puts it, within two pixels.
  @Test func itsFramesAreTheSavedVideosInBetweenFrames() async throws {
    let clip = try await squareClip()
    let copy = FileManager.default.temporaryDirectory.appendingPathComponent("va-smoothed-\(UUID().uuidString).mov")
    let saved = FileManager.default.temporaryDirectory.appendingPathComponent("va-smoothed-saved-\(UUID().uuidString).mp4")
    defer { for u in [clip, copy, saved] { try? FileManager.default.removeItem(at: u) } }
    var said: [Double] = []
    try await SmoothedFootage.make(piece(["speed": 0.25, "smooth": "blend"]), file: clip, fps: 30, to: copy) { said.append($0) }
    #expect(said.last == 1 && zip(said, said.dropFirst()).allSatisfy { $1 >= $0 }, "progress to 1: \(said.suffix(3))")
    let duration = try await AVURLAsset(url: copy).load(.duration).seconds
    #expect(abs(duration - 1.6) < 0.05, "as long as the piece on the timeline: \(duration)")

    let doc = try JSONDecoder().decode(EditDocument.self, from: Data("""
    {"format": {"width": 180, "height": 320, "fps": 30}, "pieces": [{"clip": "c", "in": 0, "out": 0.4, "speed": 0.25, "smooth": "blend"}]}
    """.utf8))
    _ = try await Renderer(doc, media: ["c": clip]).render(to: saved)
    func centres(_ url: URL) async throws -> [Double] {
      let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
      gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
      var xs: [Double] = []
      for i in 0..<44 { xs.append(centre(try await gen.image(at: CMTime(value: CMTimeValue(i * 2 + 1), timescale: 60)).image)) }
      return xs
    }
    let made = try await centres(copy), render = try await centres(saved)
    print("smoothed copy, square centres: \(made.map { Int($0.rounded()) })\n  saved video: \(render.map { Int($0.rounded()) })")
    let own = (0..<12).map { made[0] + Double($0) * 8 }   // (the footage's own: its first frame's, 8 px on a frame)
    #expect(made.filter { x in own.allSatisfy { abs($0 - x) > 1.5 } }.count >= 25, "three of every four made between: \(made)")
    #expect(zip(made, made.dropFirst()).allSatisfy { $1 >= $0 - 0.75 }, "the square goes back: \(made)")
    #expect(zip(made, render).allSatisfy { abs($0 - $1) <= 1 }, "where the saved video has it: \(made) against \(render)")
  }

  /// Where it isn't slowed (a curve's fast stretch, or here a piece at 1x starting between two of the footage's frames),
  /// each frame is the footage's own that the saved video shows there (up to half a frame early, as the render picks it).
  @Test func atNormalSpeedItsFramesAreTheSavedVideos() async throws {
    let clip = try await squareClip()
    let copy = FileManager.default.temporaryDirectory.appendingPathComponent("va-smoothed-1x-\(UUID().uuidString).mov")
    let saved = FileManager.default.temporaryDirectory.appendingPathComponent("va-smoothed-1x-saved-\(UUID().uuidString).mp4")
    defer { for u in [clip, copy, saved] { try? FileManager.default.removeItem(at: u) } }
    try await SmoothedFootage.make(piece(["in": 0.02, "out": 0.62, "speed": 1.0, "smooth": "blend"]), file: clip, fps: 30, to: copy)
    let doc = try JSONDecoder().decode(EditDocument.self, from: Data("""
    {"format": {"width": 180, "height": 320, "fps": 30}, "pieces": [{"clip": "c", "in": 0.02, "out": 0.62}]}
    """.utf8))
    _ = try await Renderer(doc, media: ["c": clip]).render(to: saved)
    func centres(_ url: URL) async throws -> [Double] {
      let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
      gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
      var xs: [Double] = []
      for i in 0..<16 { xs.append(centre(try await gen.image(at: CMTime(value: CMTimeValue(i * 2 + 1), timescale: 60)).image)) }
      return xs
    }
    let made = try await centres(copy), render = try await centres(saved)
    #expect(zip(made, render).allSatisfy { abs($0 - $1) <= 1 }, "the saved video's frames: \(made) against \(render)")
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

/// A 1-second 180×320 clip of a white 30 px square moving right 8 px a frame on dark grey, from x 20.
private func squareClip() async throws -> URL {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent("va-square-\(UUID().uuidString).mov")
  let w = 180, h = 320, fps = 30
  let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
  let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h])
  let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vIn, sourcePixelBufferAttributes: [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
  vIn.expectsMediaDataInRealTime = false
  writer.add(vIn)
  guard writer.startWriting() else { throw writer.error ?? RenderError("writer failed") }
  writer.startSession(atSourceTime: .zero)
  for f in 0..<fps {
    while !vIn.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
    var pb: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
    CVPixelBufferLockBaseAddress(pb!, [])
    let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb!), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pb!),
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    ctx.setFillColor(gray: 0.1, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: 20 + CGFloat(f) * 8, y: CGFloat(h) / 2 - 15, width: 30, height: 30))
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
