import Testing
import Foundation
import CoreMedia
import CoreVideo
@testable import VideoAgentCore

/// The persistent chunk encoder (ChunkEncoder) with the software H.264 encoder. That
/// encoder holds frames back to look ahead, more than the encoder's gate lets in, and the gate's plain wait never
/// ended: a Save sat at "Rendering · 0%". Each chunk's frames all come back, keyframe first, and a
/// chunk's file doesn't wait for the next chunk's frames.
struct ChunkEncoderTests {
  /// Encodes `count` frames of a chunk on a thread of its own (encode blocks), done or not by `seconds`.
  private func encodeChunk(_ enc: ChunkEncoder, frames count: Int, within seconds: Double) async throws -> [CMSampleBuffer] {
    let id = enc.beginChunk(frameCount: count)
    let submitted = DispatchSemaphore(value: 0)
    let failure = EncodeBox<Error?>(nil)
    Thread {
      do {
        for f in 0..<count {
          let pb = try enc.nextPixelBuffer()
          CVPixelBufferLockBaseAddress(pb, [])
          if let base = CVPixelBufferGetBaseAddress(pb) { memset(base, Int32(f * 7 % 255), CVPixelBufferGetDataSize(pb)) }
          CVPixelBufferUnlockBaseAddress(pb, [])
          try enc.encode(pixelBuffer: pb, chunkID: id, localFrame: f)
        }
      } catch { failure.set(error) }
      submitted.signal()
    }.start()
    let finished = await Task.detached { submitted.wait(timeout: .now() + seconds) == .success }.value
    if !finished { enc.invalidate() }                // (lets a stuck encode go, so the test ends)
    try #require(finished, "the encoder's gate never let frame \(count) of \(count) in")
    if let e = failure.get() { throw e }
    return try await enc.awaitChunk(id)
  }

  @Test func softwareEncoderHandsBackEveryFrameOfEachChunk() async throws {
    let enc = try ChunkEncoder(width: 360, height: 640, fps: 30, bitrate: 2_000_000, constantBitrate: false, softwareOnly: true)
    defer { enc.invalidate() }
    // two chunks, the first longer than the gate, then a short one: neither waits on frames not yet given
    for count in [45, 4] {
      let samples = try await encodeChunk(enc, frames: count, within: 30)
      #expect(samples.count == count)
      let first = samples.first.flatMap { CMSampleBufferGetSampleAttachmentsArray($0, createIfNecessary: false) as? [[CFString: Any]] }?.first
      #expect(first?[kCMSampleAttachmentKey_NotSync] as? Bool != true, "a chunk starts on a keyframe")
      #expect(samples.first.map { CMSampleBufferGetPresentationTimeStamp($0).value } == 0, "a chunk's times start at 0")
    }
  }
}

private final class EncodeBox<T>: @unchecked Sendable {
  private var value: T
  private let lock = NSLock()
  init(_ v: T) { value = v }
  func set(_ v: T) { lock.lock(); value = v; lock.unlock() }
  func get() -> T { lock.lock(); defer { lock.unlock() }; return value }
}
