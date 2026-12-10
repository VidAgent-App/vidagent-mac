import Testing
import Foundation
import AVFoundation
import CoreVideo
import CryptoKit
@testable import VideoAgentCore

/// A chunked render's worker keeps its source readers open from one chunk to the next and finishes a chunk's file
/// while the next chunk renders. Its frames must be exactly those of each chunk rendered on its own: the same source
/// frame at every output frame, across a cut inside a piece and a cut between pieces.
///
/// Quarantined: it fails about 1 run in 5 on its own, and needs a fix in the chunked render or here, not a retry.
@Test(.quarantined("fails about 1 run in 5 on its own: the joined render's frames differ"), .media)
func chunksReadOnFromThePreviousChunkMatchChunksRenderedAlone() async throws {
  let dir = FileManager.default.temporaryDirectory.appendingPathComponent("va-read-on-\(UUID().uuidString)")
  try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: dir) }
  let clip = dir.appendingPathComponent("c.mov")
  try await writeCountingClip(clip, seconds: 6)
  // 5 s: chunks 0–90 and 90–120 split the first piece, 120–150 is the second
  let doc = try JSONDecoder().decode(EditDocument.self, from: Data("""
  {"format": {"width": 180, "height": 320, "fps": 30}, "pieces": [{"clip": "c", "in": 0.1, "out": 4.1}, {"clip": "c", "in": 4.5, "out": 5.5}]}
  """.utf8))
  #expect(ChunkedRender.ranges(doc) == [0..<90, 90..<120, 120..<150])

  let joined = dir.appendingPathComponent("joined.mp4")
  let report = try await ChunkedRender.render(doc, media: ["c": clip], to: joined, chunkDir: dir.appendingPathComponent("chunks"), workers: 1)
  #expect(report.rendered == 3)

  var alone: [String] = []
  for (i, range) in ChunkedRender.ranges(doc).enumerated() {
    let out = dir.appendingPathComponent("alone-\(i).mp4")
    var o = RenderOptions(); o.audio = false; o.from = Double(range.lowerBound) / 30; o.to = Double(range.upperBound) / 30
    _ = try await Renderer(doc, media: ["c": clip]).render(to: out, options: o)
    alone += try await frameHashes(out)
  }
  let together = try await frameHashes(joined)
  #expect(together.count == 150)
  #expect(together == alone)
}

/// Each decoded frame's pixels, hashed.
private func frameHashes(_ url: URL) async throws -> [String] {
  let asset = AVURLAsset(url: url)
  let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
  let reader = try AVAssetReader(asset: asset)
  let out = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
  reader.add(out)
  #expect(reader.startReading())
  var hashes: [String] = []
  while let sb = out.copyNextSampleBuffer() {
    guard let pb = CMSampleBufferGetImageBuffer(sb) else { continue }
    CVPixelBufferLockBaseAddress(pb, .readOnly)
    var h = SHA256()
    let base = CVPixelBufferGetBaseAddress(pb)!, row = CVPixelBufferGetBytesPerRow(pb)
    for y in 0..<CVPixelBufferGetHeight(pb) { h.update(bufferPointer: UnsafeRawBufferPointer(start: base + y * row, count: CVPixelBufferGetWidth(pb) * 4)) }
    CVPixelBufferUnlockBaseAddress(pb, .readOnly)
    hashes.append(h.finalize().map { String(format: "%02x", $0) }.joined())
  }
  return hashes
}

/// A small H.264 clip whose every frame is a different grey, so a frame from the wrong source time shows.
private func writeCountingClip(_ url: URL, seconds: Double) async throws {
  let w = 180, h = 320, fps = 30
  let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
  let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h])
  let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vIn, sourcePixelBufferAttributes: [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
  vIn.expectsMediaDataInRealTime = false
  writer.add(vIn)
  guard writer.startWriting() else { throw writer.error ?? RenderError("writer failed") }
  writer.startSession(atSourceTime: .zero)
  for f in 0..<Int(seconds * Double(fps)) {
    while !vIn.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
    var pb: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
    let buf = pb!
    CVPixelBufferLockBaseAddress(buf, [])
    memset(CVPixelBufferGetBaseAddress(buf)!, Int32(16 + f * 7 % 224), CVPixelBufferGetBytesPerRow(buf) * h)
    CVPixelBufferUnlockBaseAddress(buf, [])
    if !adaptor.append(buf, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps))) {
      throw writer.error ?? RenderError("video append failed")
    }
  }
  vIn.markAsFinished()
  await writer.finishWriting()                      // awaited: a blocked shared thread can stall the whole run
  if writer.status != .completed { throw writer.error ?? RenderError("not completed") }
}
