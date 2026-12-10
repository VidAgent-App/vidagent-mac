// Video quality's Optical flow and Reduce image noise in the render, with VideoToolbox's frame rate conversion
// (VTFrameProcessor, on the device): a frame made between two others by following how everything in them moves.
// Optical flow makes a slowed piece's in-between frames with it (where a blend shows both frames, ghosted); Reduce
// image noise makes each frame again from the one before and the one after (their own noise) and mixes that in where
// the two agree, which averages the noise away and keeps the detail. Where it isn't supported the render falls back
// to the blend and to Core Image's noise reduction alone.
// In an HDR save (`hdr`) the frames are handed over in HLG's own encoding (Rec.2020, the HLG curve: footage up to its
// peak fits in 0…1, as a camera's HLG file stores it, and as the model expects a picture) and read back from it, so
// what's brighter than white and colours past ordinary colour come through as filmed (measured within 0.001 of
// linear light); otherwise in ordinary sRGB, as ever.
import Foundation
import CoreImage
import CoreVideo
import VideoToolbox

final class FrameBetween {
  #if targetEnvironment(simulator)
  let size: CGSize = .zero
  init?(size: CGSize, context: CIContext) { return nil }
  func frame(_ a: CIImage, _ b: CIImage, at w: Double, hdr: Bool = false) -> CIImage? { nil }
  #else
  let size: CGSize
  private let processor = VTFrameProcessor()
  private let source: CVPixelBufferPool, destination: CVPixelBufferPool
  private let ctx: CIContext
  private var broken = false
  // the frames hold gamma-encoded values (as the processor's model expects pictures), in half floats
  private static let space = CGColorSpace(name: CGColorSpace.sRGB)!
  private static let hdrSpace = CGColorSpace(name: CGColorSpace.itur_2100_HLG)!     // (an HDR save's: also fits in 0…1)

  init?(size: CGSize, context: CIContext) {
    let w = Int(size.width), h = Int(size.height)
    guard VTFrameRateConversionConfiguration.isSupported,
          let cfg = VTFrameRateConversionConfiguration(frameWidth: w, frameHeight: h, usePrecomputedFlow: false,
                                                       qualityPrioritization: .quality, revision: .revision1),
          let src = Self.pool(cfg.sourcePixelBufferAttributes, w, h), let dst = Self.pool(cfg.destinationPixelBufferAttributes, w, h)
    else { return nil }
    do { try processor.startSession(configuration: cfg) } catch { return nil }
    self.size = size; source = src; destination = dst; ctx = context
  }

  deinit { processor.endSession() }

  /// The picture `w` (0…1) of the way from `a` to `b` (both `size`, at the origin); nil when the processor fails
  /// (it isn't asked again). `hdr`: pictures that may run brighter than white (an HDR save's footage).
  func frame(_ a: CIImage, _ b: CIImage, at w: Double, hdr: Bool = false) -> CIImage? {
    let space = hdr ? Self.hdrSpace : Self.space
    guard !broken, let sa = buffer(source, a, space), let sb = buffer(source, b, space), let out = buffer(destination, nil, space),
          let fa = VTFrameProcessorFrame(buffer: sa, presentationTimeStamp: CMTime(value: 0, timescale: 1000)),
          let fb = VTFrameProcessorFrame(buffer: sb, presentationTimeStamp: CMTime(value: 1000, timescale: 1000)),
          let fo = VTFrameProcessorFrame(buffer: out, presentationTimeStamp: CMTime(value: CMTimeValue(w * 1000), timescale: 1000)),
          let params = VTFrameRateConversionParameters(sourceFrame: fa, nextFrame: fb, opticalFlow: nil,
                                                       interpolationPhase: [Float(min(0.99, max(0.01, w)))],
                                                       submissionMode: .random, destinationFrames: [fo])
    else { return nil }
    let done = DispatchSemaphore(value: 0)
    nonisolated(unsafe) var failed: Error?
    processor.process(parameters: params) { _, e in failed = e; done.signal() }
    done.wait()
    if failed != nil { broken = true; return nil }
    return CIImage(cvPixelBuffer: out, options: [.colorSpace: space])
  }
  #endif

  /// Reduce image noise across frames: `cur` with the frame made from `prev` and `next` (`w` of the way between them,
  /// where `cur` falls) mixed in where they agree. nil when the processor fails.
  func denoised(_ prev: CIImage, _ cur: CIImage, _ next: CIImage, at w: Double, level: Int, hdr: Bool = false) -> CIImage? {
    frame(prev, next, at: w, hdr: hdr).map { Self.mixed(cur, $0, level: level, hdr: hdr) }
  }

  /// `made` mixed into `cur` by the level's amount, less where they differ (something moved that the frame made
  /// didn't follow), none past a clear difference. Differences in linear light, blurred so single noisy pixels
  /// don't decide. `hdr`: brighter than white, a difference counts as a share of the brightness (HDRCarry), so a
  /// highlight's own noise isn't taken for movement and left in.
  static func mixed(_ cur: CIImage, _ made: CIImage, level: Int, hdr: Bool = false) -> CIImage {
    let amount = [0, 0.35, 0.5, 0.6][min(3, max(0, level))], lo = 0.02, hi = 0.07
    let apart = hdr ? HDRCarry.relativeDifference(cur, made) : nil
    let diff = (apart ?? cur.applyingFilter("CIColorAbsoluteDifference", parameters: ["inputImage2": made]))
      .clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 2]).cropped(to: cur.extent)
    // the three channels' mean difference d: (hi - d) / (hi - lo), 1 below lo, 0 past hi, then at most `amount`
    let a = -1 / 3 / (hi - lo), b = hi / (hi - lo), v = CIVector(x: a, y: a, z: a, w: 0)
    let mask = diff.applyingFilter("CIColorMatrix", parameters: [
      "inputRVector": v, "inputGVector": v, "inputBVector": v, "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
      "inputBiasVector": CIVector(x: b, y: b, z: b, w: 1)])
      .applyingFilter("CIColorClamp", parameters: ["inputMaxComponents": CIVector(x: amount, y: amount, z: amount, w: 1)])
    return made.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: cur, kCIInputMaskImageKey: mask]).cropped(to: cur.extent)
  }

  #if !targetEnvironment(simulator)
  private func buffer(_ pool: CVPixelBufferPool, _ img: CIImage?, _ space: CGColorSpace) -> CVPixelBuffer? {
    var pb: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
    guard let pb else { return nil }
    if let img { ctx.render(img, to: pb, bounds: CGRect(origin: .zero, size: size), colorSpace: space) }
    return pb
  }

  private static func pool(_ attrs: [String: Any], _ w: Int, _ h: Int) -> CVPixelBufferPool? {
    var a = attrs
    a[kCVPixelBufferWidthKey as String] = w; a[kCVPixelBufferHeightKey as String] = h
    if a[kCVPixelBufferIOSurfacePropertiesKey as String] == nil { a[kCVPixelBufferIOSurfacePropertiesKey as String] = [String: Any]() }
    var pool: CVPixelBufferPool?
    CVPixelBufferPoolCreate(nil, nil, a as CFDictionary, &pool)
    return pool
  }
  #endif
}
