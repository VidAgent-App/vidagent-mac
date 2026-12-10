// Persistent VideoToolbox hardware encoder for chunked SDR exports.
// Keeps one VTCompressionSession + 32BGRA CVPixelBufferPool alive across all chunks assigned to a worker,
// forcing an IDR keyframe on frame 0 of each chunk and muxing each chunk's compressed CMSampleBuffers into
// its standalone MP4 via a passthrough AVAssetWriter without stalling or restarting the hardware encoder.
import Foundation
import AVFoundation
import CoreImage
import CoreVideo
import VideoToolbox

final class ChunkEncoder: @unchecked Sendable {
  let width: Int
  let height: Int
  let fps: Int
  let pixelBufferPool: CVPixelBufferPool

  private let session: VTCompressionSession
  private let lock = NSLock()
  private let frameGate: DispatchSemaphore
  private var globalFrameIndex: Int64 = 0
  private var nextChunkID = 0
  private var failed: Error?
  private var invalidated = false

  private final class PendingChunk {
    let expected: Int
    var samples: [CMSampleBuffer]
    var continuation: CheckedContinuation<[CMSampleBuffer], Error>?
    init(expected: Int) {
      self.expected = expected
      self.samples = []
      self.samples.reserveCapacity(expected)
    }
  }
  private var pending: [Int: PendingChunk] = [:]

  private static let rec709Attachments: CFDictionary = [
    kCVImageBufferColorPrimariesKey: kCVImageBufferColorPrimaries_ITU_R_709_2,
    kCVImageBufferTransferFunctionKey: kCVImageBufferTransferFunction_ITU_R_709_2,
    kCVImageBufferYCbCrMatrixKey: kCVImageBufferYCbCrMatrix_ITU_R_709_2,
  ] as CFDictionary

  /// `softwareOnly`: the software encoder (tests: ChunkEncoderTests).
  init(width: Int, height: Int, fps: Int, bitrate: Int, constantBitrate: Bool, softwareOnly: Bool = false) throws {
    self.width = width
    self.height = height
    self.fps = max(1, fps)
    self.frameGate = DispatchSemaphore(value: 6)

    let hevc = width * height > 1920 * 1088
    let codec: CMVideoCodecType = hevc ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264

    var pool: CVPixelBufferPool?
    let poolAttrs: [String: Any] = [
      kCVPixelBufferPoolMinimumBufferCountKey as String: 6,
    ]
    let pbAttrs: [String: Any] = [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
      kCVPixelBufferWidthKey as String: width,
      kCVPixelBufferHeightKey as String: height,
      kCVPixelBufferIOSurfacePropertiesKey as String: [:],
      kCVPixelBufferMetalCompatibilityKey as String: true,
    ]
    let poolStatus = CVPixelBufferPoolCreate(kCFAllocatorDefault, poolAttrs as CFDictionary, pbAttrs as CFDictionary, &pool)
    guard poolStatus == kCVReturnSuccess, let pool else {
      throw RenderError("chunk encoder pixel buffer pool failed (\(poolStatus))")
    }
    self.pixelBufferPool = pool

    var made: VTCompressionSession?
    let created = VTCompressionSessionCreate(
      allocator: kCFAllocatorDefault,
      width: Int32(width),
      height: Int32(height),
      codecType: codec,
      encoderSpecification: softwareOnly ? [kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder: kCFBooleanFalse] as CFDictionary : nil,
      imageBufferAttributes: pbAttrs as CFDictionary,
      compressedDataAllocator: nil,
      outputCallback: nil,
      refcon: nil,
      compressionSessionOut: &made
    )
    guard created == noErr, let session = made else {
      throw RenderError("chunk encoder create failed (\(created))")
    }
    self.session = session

    VTSessionSetProperty(session, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanFalse)
    VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
    VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: NSNumber(value: self.fps))
    VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ColorPrimaries, value: kCVImageBufferColorPrimaries_ITU_R_709_2)
    VTSessionSetProperty(session, key: kVTCompressionPropertyKey_TransferFunction, value: kCVImageBufferTransferFunction_ITU_R_709_2)
    VTSessionSetProperty(session, key: kVTCompressionPropertyKey_YCbCrMatrix, value: kCVImageBufferYCbCrMatrix_ITU_R_709_2)
    if !hevc {
      VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_H264_High_AutoLevel)
    }
    if constantBitrate {
      let cbrStatus = VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ConstantBitRate, value: NSNumber(value: bitrate))
      if cbrStatus != noErr {
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: NSNumber(value: bitrate))
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_DataRateLimits, value: [max(1, bitrate / 8), 1] as CFArray)
      }
    } else {
      VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: NSNumber(value: bitrate))
    }

    let prepared = VTCompressionSessionPrepareToEncodeFrames(session)
    guard prepared == noErr else {
      VTCompressionSessionInvalidate(session)
      throw RenderError("chunk encoder prepare failed (\(prepared))")
    }
  }

  deinit {
    invalidate()
  }

  func nextPixelBuffer() throws -> CVPixelBuffer {
    var pb: CVPixelBuffer?
    let status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pixelBufferPool, &pb)
    guard status == kCVReturnSuccess, let pb else {
      throw RenderError("chunk encoder pixel buffer alloc failed (\(status))")
    }
    CVBufferSetAttachments(pb, Self.rec709Attachments, .shouldPropagate)
    return pb
  }

  func beginChunk(frameCount: Int) -> Int {
    lock.lock()
    defer { lock.unlock() }
    let id = nextChunkID
    nextChunkID += 1
    pending[id] = PendingChunk(expected: frameCount)
    return id
  }

  /// How long `encode` waits for a free slot before asking the encoder to hand over the frames it holds.
  static let gateWait: DispatchTimeInterval = .milliseconds(100)

  func encode(pixelBuffer: CVPixelBuffer, chunkID: Int, localFrame: Int) throws {
    // A slot frees only when the encoder hands a frame back. An encoder that holds frames to look ahead (the software
    // H.264 encoder) hands none back until it has more than the gate lets in, so a plain wait here never ended: a Save
    // sat at "Rendering · 0%". Waiting a moment and then asking it to finish what it holds keeps the gate without
    // depending on how many frames an encoder keeps back.
    while frameGate.wait(timeout: .now() + Self.gateWait) == .timedOut {
      lock.lock()
      let err = failed, dead = invalidated
      lock.unlock()
      if let err { throw err }
      if dead { throw CancellationError() }
      _ = VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
    }
    lock.lock()
    if let err = failed {
      lock.unlock()
      frameGate.signal()
      throw err
    }
    if invalidated {
      lock.unlock()
      frameGate.signal()
      throw CancellationError()
    }
    let idx = globalFrameIndex
    globalFrameIndex += 1
    let lastOfChunk = pending[chunkID].map { localFrame == $0.expected - 1 } ?? false
    lock.unlock()

    let pts = CMTime(value: idx, timescale: CMTimeScale(fps))
    let dur = CMTime(value: 1, timescale: CMTimeScale(fps))
    let props: CFDictionary? = localFrame == 0 ? ([kVTEncodeFrameOptionKey_ForceKeyFrame: kCFBooleanTrue] as CFDictionary) : nil
    let localPTS = CMTime(value: CMTimeValue(localFrame), timescale: CMTimeScale(fps))
    let status = VTCompressionSessionEncodeFrame(
      session,
      imageBuffer: pixelBuffer,
      presentationTimeStamp: pts,
      duration: dur,
      frameProperties: props,
      infoFlagsOut: nil
    ) { [weak self] cbStatus, _, sampleBuffer in
      guard let self else { return }
      defer { self.frameGate.signal() }
      if cbStatus != noErr {
        self.failAll(RenderError("chunk encoder frame \(localFrame) failed (\(cbStatus))"))
        return
      }
      guard let sb = sampleBuffer else {
        self.failAll(RenderError("chunk encoder dropped frame \(localFrame)"))
        return
      }
      do {
        let restamped = try Self.restamp(sb, pts: localPTS, duration: dur)
        self.deliver(restamped, chunkID: chunkID)
      } catch {
        self.failAll(error)
      }
    }
    if status != noErr {
      frameGate.signal()
      let err = RenderError("chunk encoder submit failed (\(status))")
      failAll(err)
      throw err
    }
    // a chunk's last frame: everything up to it is handed back now, so the chunk's file (awaitChunk) never waits on
    // frames of chunks not yet drawn (a worker waits for its oldest chunk to finish before it draws more)
    if lastOfChunk { _ = VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: pts) }
  }

  func awaitChunk(_ chunkID: Int) async throws -> [CMSampleBuffer] {
    try await withCheckedThrowingContinuation { cont in
      lock.lock()
      if let err = failed {
        pending.removeValue(forKey: chunkID)
        lock.unlock()
        cont.resume(throwing: err)
        return
      }
      if invalidated {
        pending.removeValue(forKey: chunkID)
        lock.unlock()
        cont.resume(throwing: CancellationError())
        return
      }
      guard let box = pending[chunkID] else {
        lock.unlock()
        cont.resume(throwing: RenderError("unknown chunk \(chunkID)"))
        return
      }
      if box.samples.count >= box.expected {
        pending.removeValue(forKey: chunkID)
        let out = box.samples
        lock.unlock()
        cont.resume(returning: out)
        return
      }
      box.continuation = cont
      lock.unlock()
    }
  }

  func flush() {
    lock.lock()
    let isDead = invalidated
    lock.unlock()
    guard !isDead else { return }
    _ = VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
  }

  func invalidate() {
    lock.lock()
    if invalidated {
      lock.unlock()
      return
    }
    invalidated = true
    let waiters = pending.values.compactMap(\.continuation)
    pending.removeAll()
    lock.unlock()
    VTCompressionSessionInvalidate(session)
    for _ in 0..<6 { frameGate.signal() }
    for c in waiters { c.resume(throwing: CancellationError()) }
  }

  private func deliver(_ sample: CMSampleBuffer, chunkID: Int) {
    var ready: (CheckedContinuation<[CMSampleBuffer], Error>, [CMSampleBuffer])?
    lock.lock()
    if let box = pending[chunkID] {
      box.samples.append(sample)
      if box.samples.count >= box.expected, let cont = box.continuation {
        box.continuation = nil
        pending.removeValue(forKey: chunkID)
        ready = (cont, box.samples)
      }
    }
    lock.unlock()
    if let (cont, out) = ready {
      cont.resume(returning: out)
    }
  }

  private func failAll(_ error: Error) {
    lock.lock()
    if failed == nil { failed = error }
    let err = failed!
    let waiters = pending.values.compactMap(\.continuation)
    pending.removeAll()
    lock.unlock()
    for c in waiters { c.resume(throwing: err) }
  }

  private static func restamp(_ sb: CMSampleBuffer, pts: CMTime, duration: CMTime) throws -> CMSampleBuffer {
    var timing = CMSampleTimingInfo(duration: duration, presentationTimeStamp: pts, decodeTimeStamp: .invalid)
    var out: CMSampleBuffer?
    let status = CMSampleBufferCreateCopyWithNewTiming(
      allocator: kCFAllocatorDefault,
      sampleBuffer: sb,
      sampleTimingEntryCount: 1,
      sampleTimingArray: &timing,
      sampleBufferOut: &out
    )
    guard status == noErr, let out else {
      throw RenderError("chunk encoder restamp failed (\(status))")
    }
    return out
  }

  /// Writes compressed keyframe-aligned video samples into a standalone MP4 file without re-encoding.
  static func muxChunk(samples: [CMSampleBuffer], fps: Int, to url: URL) async throws {
    guard let first = samples.first, let format = CMSampleBufferGetFormatDescription(first) else {
      throw RenderError("empty encoded chunk")
    }
    try? FileManager.default.removeItem(at: url)
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: format)
    input.expectsMediaDataInRealTime = false
    writer.add(input)
    guard writer.startWriting() else {
      throw writer.error ?? RenderError("chunk mux writer failed")
    }
    writer.startSession(atSourceTime: .zero)
    var idx = 0
    do {
      while idx < samples.count {
        if writer.status == .failed { throw writer.error ?? RenderError("chunk mux failed") }
        if input.isReadyForMoreMediaData {
          guard input.append(samples[idx]) else {
            throw writer.error ?? RenderError("chunk mux append failed at frame \(idx)")
          }
          idx += 1
        } else {
          try await Task.sleep(nanoseconds: 200_000)
        }
      }
    } catch {
      if writer.status == .writing { writer.cancelWriting() }
      try? FileManager.default.removeItem(at: url)
      throw error
    }
    input.markAsFinished()
    writer.endSession(atSourceTime: CMTime(value: CMTimeValue(samples.count), timescale: CMTimeScale(max(1, fps))))
    await writer.finishWriting()
    if writer.status != .completed {
      try? FileManager.default.removeItem(at: url)
      throw writer.error ?? RenderError("chunk mux finish status \(writer.status.rawValue)")
    }
  }
}
