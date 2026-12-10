// The faces pre-check (FaceTracker.track's `precheck`): footage with no one in it skips the full face scan, and its
// track reads exactly as a full scan that found nothing would (same sample times, same frame size), so whatever
// reads the track sees no difference. And the two analysis passes: ready to edit first, the AI's readings after.
import XCTest
import AVFoundation
@testable import VideoAgentCore

final class FacePrecheckTests: XCTestCase {
  func testPrecheckTimesSpreadOverTheStretch() {
    XCTAssertEqual(FaceTracker.precheckTimes(from: 0, to: 10, count: 5), [1, 3, 5, 7, 9])
    XCTAssertEqual(FaceTracker.precheckTimes(from: 2, to: 4, count: 2), [2.5, 3.5])
    XCTAssertEqual(FaceTracker.precheckTimes(from: 0, to: 0, count: 5), [])
    XCTAssertEqual(FaceTracker.precheckTimes(from: 0, to: 10, count: 0), [])
  }

  func testNoFaceFootageSkipsTheScanWithTheSameTrack() async throws {
    let url = try await greyClip(seconds: 4)
    defer { try? FileManager.default.removeItem(at: url) }
    let asset = AVURLAsset(url: url), size = CGSize(width: 180, height: 320)

    let seen = await FaceTracker.seesAFace(asset, at: FaceTracker.precheckTimes(from: 0, to: 4, count: 5))
    XCTAssertFalse(seen, "grey frames have no face")

    let t0 = Date()
    let quick = try await FaceTracker.track(asset, displaySize: size, step: 0.25, precheck: 5)
    let quickTime = Date().timeIntervalSince(t0)
    let t1 = Date()
    let full = try await FaceTracker.track(asset, displaySize: size, step: 0.25, precheck: 0)
    let fullTime = Date().timeIntervalSince(t1)

    XCTAssertEqual(quick.frameWidth, full.frameWidth)
    XCTAssertEqual(quick.frameHeight, full.frameHeight)
    XCTAssertEqual(quick.step, full.step)
    XCTAssertEqual(quick.samples.map(\.t), full.samples.map(\.t), "the same sample times as the full scan")
    XCTAssertEqual(quick.samples.count, 16)
    XCTAssertTrue(quick.samples.allSatisfy { $0.w == nil && $0.x == nil }, "no face anywhere")
    XCTAssertTrue(full.samples.allSatisfy { $0.w == nil }, "the full scan agrees")
    print("faces pre-check: \(Int(quickTime * 1000)) ms with it, \(Int(fullTime * 1000)) ms scanning every 0.25 s")
  }

  func testAFrameThatWontDecodeCountsAsAFace() async throws {
    let url = try await greyClip(seconds: 1)
    defer { try? FileManager.default.removeItem(at: url) }
    // past the end: no frame comes back, so the full scan runs rather than writing the clip off
    let seen = await FaceTracker.seesAFace(AVURLAsset(url: url), at: [0.5, 50])
    XCTAssertTrue(seen)
  }

  func testReadyToEditFirstThenTheAIsReadings() async throws {
    let url = try await greyClip(seconds: 2)
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("va-passes-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: dir) }
    var o = AnalysisOptions()
    o.proxy = false; o.transcript = false                  // (no sound to read, and no export: quick)
    let ready = try await ClipAnalyzer.prepare(url, id: "grey", into: dir, options: o)
    XCTAssertEqual(ready.aiPending, ["faces", "labels", "moments"])
    XCTAssertFalse(ready.readyForAI)
    XCTAssertNil(ready.faces)
    XCTAssertNil(ready.moments)
    XCTAssertEqual(ready.thumbnails.count, 3, "ready to edit: previews made")
    XCTAssertNotNil(ready.pauses)

    let read = try await ClipAnalyzer.readForAI(ready, from: url, options: o)
    XCTAssertNil(read.aiPending)
    XCTAssertTrue(read.readyForAI)
    XCTAssertNotNil(read.faces)
    XCTAssertNotNil(read.moments)
    XCTAssertEqual(read.thumbnails.count, 3, "pass 2 keeps what pass 1 made")

    // a bundle from before the two passes has no aiPending: it's all read
    let old = try JSONDecoder().decode(ClipAnalysis.self, from: JSONSerialization.data(withJSONObject: [
      "id": "old", "source": "old.mov", "duration": 1, "thumbnails": [], "labels": [], "timings": [:],
      "media": ["width": 100, "height": 100, "fps": 30, "hdr": false, "rotationDegrees": 0, "codec": "h264", "audioChannels": 0]]))
    XCTAssertTrue(old.readyForAI)

    // a listen-only read still reads its words in one go
    XCTAssertFalse(AnalysisOptions.listening.aiLater)
  }
}

/// A `seconds`-long 180×320 clip of plain mid grey at 10 fps.
private func greyClip(seconds: Int) async throws -> URL {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent("va-grey-\(UUID().uuidString).mov")
  let w = 180, h = 320, fps = 10
  let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
  let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h])
  let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vIn, sourcePixelBufferAttributes: [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
  vIn.expectsMediaDataInRealTime = false
  writer.add(vIn)
  guard writer.startWriting() else { throw writer.error ?? RenderError("writer failed") }
  writer.startSession(atSourceTime: .zero)
  for f in 0..<(fps * seconds) {
    while !vIn.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
    var pb: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
    CVPixelBufferLockBaseAddress(pb!, [])
    let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb!), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pb!),
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    ctx.setFillColor(gray: 0.5, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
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
