import Testing
import Foundation
import AVFoundation
import CoreVideo
@testable import VideoAgentCore

/// A clip whose sound runs on after its picture ends (common: the audio track a few frames longer than the video).
/// The SDR composition covers only the video track, so reading up to the file's full length failed every reader with
/// AVFoundation -11841: the whole export at once, and single frames near the end.
@Test(.media) func exportsAClipWhoseAudioOutlastsItsVideo() async throws {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent("va-short-video-\(UUID().uuidString).mov")
  let out = FileManager.default.temporaryDirectory.appendingPathComponent("va-short-video-out-\(UUID().uuidString).mp4")
  defer { try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: out) }
  try await writeClip(url, videoSeconds: 0.4, audioSeconds: 1.0)

  let asset = AVURLAsset(url: url)
  let video = try #require(try await asset.loadTracks(withMediaType: .video).first)
  let pictureEnd = try await video.load(.timeRange).end.seconds
  #expect(try await asset.load(.duration).seconds > pictureEnd + 0.3)   // the file runs on past the picture

  let doc = try JSONDecoder().decode(EditDocument.self, from: Data("""
  {"format": {"width": 180, "height": 320, "fps": 30}, "pieces": [{"clip": "c", "in": 0, "out": 0.4}]}
  """.utf8))
  let r = Renderer(doc, media: ["c": url])

  // a still at the very end of the picture
  _ = try await r.frame(at: 0.39, scale: 1)

  // the whole export
  _ = try await r.render(to: out)
  let rendered = AVURLAsset(url: out)
  let frames = try await rendered.loadTracks(withMediaType: .video).first?.load(.timeRange).duration.seconds ?? 0
  #expect(abs(frames - 0.4) < 0.05)
}

/// A tiny H.264 clip (grey frames) with a silent AAC track that runs `audioSeconds`.
private func writeClip(_ url: URL, videoSeconds: Double, audioSeconds: Double) async throws {
  try? FileManager.default.removeItem(at: url)
  let w = 180, h = 320, fps = 30
  let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
  let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [
    AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h])
  let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vIn, sourcePixelBufferAttributes: [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
  let aIn = AVAssetWriterInput(mediaType: .audio, outputSettings: [
    AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64_000])
  vIn.expectsMediaDataInRealTime = false; aIn.expectsMediaDataInRealTime = false
  writer.add(vIn); writer.add(aIn)
  guard writer.startWriting() else { throw writer.error ?? RenderError("writer failed") }
  writer.startSession(atSourceTime: .zero)

  for f in 0..<Int(videoSeconds * Double(fps)) {
    while !vIn.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
    var pb: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
    let buf = pb!
    CVPixelBufferLockBaseAddress(buf, [])
    memset(CVPixelBufferGetBaseAddress(buf)!, 128, CVPixelBufferGetBytesPerRow(buf) * h)
    CVPixelBufferUnlockBaseAddress(buf, [])
    if !adaptor.append(buf, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps))) {
      throw writer.error ?? RenderError("video append failed")
    }
  }
  vIn.markAsFinished()

  let rate = 48_000, chunk = 4_800
  var asbd = AudioStreamBasicDescription(mSampleRate: Double(rate), mFormatID: kAudioFormatLinearPCM,
                                         mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
                                         mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1,
                                         mBitsPerChannel: 16, mReserved: 0)
  var fmt: CMAudioFormatDescription?
  CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0,
                                 magicCookie: nil, extensions: nil, formatDescriptionOut: &fmt)
  var at = 0
  while at < Int(audioSeconds * Double(rate)) {
    while !aIn.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
    var block: CMBlockBuffer?
    CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: chunk * 2, blockAllocator: nil,
                                       customBlockSource: nil, offsetToData: 0, dataLength: chunk * 2,
                                       flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
    CMBlockBufferFillDataBytes(with: 0, blockBuffer: block!, offsetIntoDestination: 0, dataLength: chunk * 2)
    var sb: CMSampleBuffer?
    CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block!, formatDescription: fmt!,
                                                         sampleCount: chunk,
                                                         presentationTimeStamp: CMTime(value: CMTimeValue(at), timescale: CMTimeScale(rate)),
                                                         packetDescriptions: nil, sampleBufferOut: &sb)
    if !aIn.append(sb!) { throw writer.error ?? RenderError("audio append failed") }
    at += chunk
  }
  aIn.markAsFinished()

  await writer.finishWriting()                      // awaited: a blocked shared thread can stall the whole run
  if writer.status != .completed { throw writer.error ?? RenderError("not completed") }
}
