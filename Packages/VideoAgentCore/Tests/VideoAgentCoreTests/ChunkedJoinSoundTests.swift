import Testing
import Foundation
import AVFoundation
import CoreVideo
@testable import VideoAgentCore

/// A saved video's sound starts on time in every player. The AAC encoder puts 2112 samples of lead-in before the sound,
/// and the file has to say to skip them: in the sound track's edit list, which every player reads.
@Test(.media)
func aChunkedRendersSoundStartsWhereItsEditListSays() async throws {
  let dir = FileManager.default.temporaryDirectory.appendingPathComponent("va-join-sound-\(UUID().uuidString)")
  try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: dir) }
  let clip = dir.appendingPathComponent("c.mov")
  try await writeClickingClip(clip, seconds: 3, clicks: [0.25, 1.0, 2.5])
  // two pieces, so two chunks are joined
  let doc = try JSONDecoder().decode(EditDocument.self, from: Data("""
  {"format": {"width": 180, "height": 320, "fps": 30}, "pieces": [{"clip": "c", "in": 0, "out": 2}, {"clip": "c", "in": 2, "out": 3}]}
  """.utf8))
  #expect(ChunkedRender.ranges(doc).count == 2)

  let out = dir.appendingPathComponent("joined.mp4")
  _ = try await ChunkedRender.render(doc, media: ["c": clip], to: out, chunkDir: dir.appendingPathComponent("chunks"), workers: 1)

  // the sound track's edit list skips the encoder's lead-in…
  let start = try #require(try soundEditStart(Data(contentsOf: out)))
  #expect(start >= 1024 && start <= 4096, "the sound's edit list starts at \(start) samples, not past the encoder's lead-in")
  // …and Apple's reader, which skips it too, hears each click where it is (not early: skipped once, not twice)
  let heard = try await clickTimes(out)
  #expect(heard.count == 3)
  for (h, c) in zip(heard, [0.25, 1.0, 2.5]) { #expect(abs(h - c) < 0.004, "a click at \(c) s heard at \(h) s") }
  // the picture is all there, its frames end to end
  let asset = AVURLAsset(url: out)
  let video = try #require(try await asset.loadTracks(withMediaType: .video).first)
  #expect(abs(try await video.load(.timeRange).duration.seconds - 3) < 0.02)
}

/// The sound track's first edit's start in the media (its media_time, in samples), from the file's own boxes.
private func soundEditStart(_ file: Data) throws -> Int64? {
  let bytes = [UInt8](file)
  func u32(_ at: Int) -> UInt32 { UInt32(bytes[at]) << 24 | UInt32(bytes[at + 1]) << 16 | UInt32(bytes[at + 2]) << 8 | UInt32(bytes[at + 3]) }
  func u64(_ at: Int) -> UInt64 { UInt64(u32(at)) << 32 | UInt64(u32(at + 4)) }
  func boxes(_ from: Int, _ to: Int) -> [(type: String, body: Range<Int>)] {
    var out: [(String, Range<Int>)] = [], at = from
    while at + 8 <= to {
      var size = Int(u32(at)), head = 8
      if size == 1 { size = Int(u64(at + 8)); head = 16 } else if size == 0 { size = to - at }
      guard size >= head, at + size <= to else { break }
      out.append((String(decoding: bytes[at + 4..<at + 8], as: UTF8.self), at + head..<at + size))
      at += size
    }
    return out
  }
  func child(_ r: Range<Int>, _ t: String) -> Range<Int>? { boxes(r.lowerBound, r.upperBound).first { $0.type == t }?.body }
  guard let moov = boxes(0, bytes.count).first(where: { $0.type == "moov" })?.body else { return nil }
  for trak in boxes(moov.lowerBound, moov.upperBound) where trak.type == "trak" {
    guard let mdia = child(trak.body, "mdia"), let hdlr = child(mdia, "hdlr"),
          String(decoding: bytes[hdlr.lowerBound + 8..<hdlr.lowerBound + 12], as: UTF8.self) == "soun" else { continue }
    guard let edts = child(trak.body, "edts"), let elst = child(edts, "elst") else { return 0 }
    let version = bytes[elst.lowerBound]
    let first = elst.lowerBound + 8
    return version == 1 ? Int64(bitPattern: u64(first + 8)) : Int64(Int32(bitPattern: u32(first + 4)))
  }
  return nil
}

/// When each click starts, as Apple's reader decodes the file's sound (mono, 48 kHz).
private func clickTimes(_ url: URL) async throws -> [Double] {
  let asset = AVURLAsset(url: url)
  let track = try #require(try await asset.loadTracks(withMediaType: .audio).first)
  let reader = try AVAssetReader(asset: asset)
  let o = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32,
    AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1])
  reader.add(o)
  #expect(reader.startReading())
  var n = 0, out: [Double] = [], last = -1.0
  while let b = o.copyNextSampleBuffer() {
    guard let bb = CMSampleBufferGetDataBuffer(b) else { continue }
    var len = 0
    var p: UnsafeMutablePointer<CChar>?
    CMBlockBufferGetDataPointer(bb, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &len, dataPointerOut: &p)
    let f = UnsafeRawPointer(p!).assumingMemoryBound(to: Float.self)
    for i in 0..<(len / 4) where abs(f[i]) > 0.2 {
      let t = Double(n + i) / 48_000
      if t - last > 0.1 { out.append(t) }
      last = t
    }
    n += len / 4
  }
  return out
}

/// A small clip: a grey picture, and silence with a 10 ms click (a loud square burst) at each of `clicks`.
private func writeClickingClip(_ url: URL, seconds: Double, clicks: [Double]) async throws {
  let w = 180, h = 320, fps = 30, sr = 48_000
  let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
  let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h])
  let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vIn, sourcePixelBufferAttributes: [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
  vIn.expectsMediaDataInRealTime = false
  let aIn = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sr, AVNumberOfChannelsKey: 1,
    AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
  aIn.expectsMediaDataInRealTime = false
  writer.add(vIn); writer.add(aIn)
  guard writer.startWriting() else { throw writer.error ?? RenderError("writer failed") }
  writer.startSession(atSourceTime: .zero)
  var pcm = [Int16](repeating: 0, count: Int(seconds * Double(sr)))
  for c in clicks { let a = Int(c * Double(sr)); for i in a..<min(pcm.count, a + sr / 100) { pcm[i] = (i - a) / 24 % 2 == 0 ? 24_000 : -24_000 } }
  var asbd = AudioStreamBasicDescription(mSampleRate: Double(sr), mFormatID: kAudioFormatLinearPCM,
    mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2,
    mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
  var fmt: CMAudioFormatDescription?
  CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &fmt)
  // picture and sound fed side by side: the writer holds one back while the other is behind
  let frames = Int(seconds * Double(fps))
  var f = 0, pos = 0
  while f < frames || pos < pcm.count {
    var moved = false
    while f < frames && vIn.isReadyForMoreMediaData {
      var pb: CVPixelBuffer?
      CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
      let buf = pb!
      CVPixelBufferLockBaseAddress(buf, [])
      memset(CVPixelBufferGetBaseAddress(buf), 0x80, CVPixelBufferGetBytesPerRow(buf) * h)
      CVPixelBufferUnlockBaseAddress(buf, [])
      adaptor.append(buf, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps)))
      f += 1; moved = true
      if f == frames { vIn.markAsFinished() }
    }
    while pos < pcm.count && aIn.isReadyForMoreMediaData {
      let n = min(4800, pcm.count - pos)
      var bb: CMBlockBuffer?
      CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: n * 2, blockAllocator: nil, customBlockSource: nil,
                                         offsetToData: 0, dataLength: n * 2, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &bb)
      pcm[pos..<pos + n].withUnsafeBytes { _ = CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: bb!, offsetIntoDestination: 0, dataLength: n * 2) }
      var sb: CMSampleBuffer?
      CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: bb!, formatDescription: fmt!, sampleCount: n,
        presentationTimeStamp: CMTime(value: CMTimeValue(pos), timescale: CMTimeScale(sr)), packetDescriptions: nil, sampleBufferOut: &sb)
      aIn.append(sb!)
      pos += n; moved = true
      if pos == pcm.count { aIn.markAsFinished() }
    }
    if writer.status == .failed { throw writer.error ?? RenderError("writer failed") }
    if !moved { try await Task.sleep(for: .milliseconds(2)) }
  }
  await writer.finishWriting()
  if writer.status != .completed { throw writer.error ?? RenderError("writer status \(writer.status.rawValue)") }
}
