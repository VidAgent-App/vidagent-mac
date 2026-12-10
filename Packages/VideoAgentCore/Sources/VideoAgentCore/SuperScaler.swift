// Video quality's Super resolution with added detail, on the device.
//
// Clips: VideoToolbox's low-latency super resolution scaler (VTLowLatencySuperResolutionScaler, made for live video, no
// download), where the footage is shown at least 1.2 times bigger than filmed, at the factor it offers for the clip's
// size that best fits (1.5, 2 or 4: `pick`), then scaled to fit. Photos: Apple's full super resolution model
// (VTSuperResolutionScaler's picture mode, which the system downloads once, free), four times, once per photo. Elsewhere
// (shown at its own size, a clip bigger than the scaler takes, a device without them, an HDR save, the
// photo model not downloaded) Super resolution's sharpening (Quality.applied), as before; the Video quality panel says so
// (`note`).
//
// Why: the full model on a 720p clip in a 1080p video took about 2 s a frame on an iPhone 15 Pro (60 frames in 95–117 s;
// 872 ms a frame on an M4 Mac mini). It makes everything four times bigger, the only factor it offers, so a 720p frame
// became a 5120×2880 half-float picture (118 MB) to be scaled down again to the 1.5× the video needed. The low-latency
// scaler makes it 1.5× directly in about 4 ms a frame on the M4, as crisp by eye (hair and knit; fine detail ×1.8 a plain
// save's against the full model's ×1.4), and at 4× in 3–6 ms (the full model: 90–870 ms).
import Foundation
import CoreImage
import CoreMedia
import CoreVideo
import VideoToolbox

public final class SuperScaler {
  /// How many times bigger the photo model makes a picture (its only factor), and the most the clips' scaler does.
  public static let factor = 4
  /// How much bigger than filmed the footage must be shown for a scaler to be worth it.
  public static let enlargedFrom = 1.2

  /// The longest side Super resolution makes the footage: 2K (2) 2560 pixels, 4K (4) 3840.
  public static func longest(_ level: Int) -> Double { level >= 4 ? 3840 : 2560 }

  /// How much bigger the scaler's picture is kept for footage of `size` (its own pixels) at `level`: at most `made` (what
  /// the scaler made it), at most what takes its longer side to `longest(level)`. 1 or less: nothing to add.
  public static func scale(for size: CGSize, level: Int, made: Double = Double(factor)) -> Double {
    guard size.width > 0, size.height > 0 else { return 1 }
    return min(made, longest(level) / max(size.width, size.height))
  }

  /// Which of the scaler's `offered` factors to use for footage to be shown `enlargement` times bigger: the smallest that
  /// reaches it (the picture is then scaled down a little to fit), or the biggest offered when none does (scaled up the
  /// rest of the way). nil when none is offered.
  public static func pick(enlargement: Double, offered: [Double]) -> Double? {
    let sorted = offered.filter { $0 > 1 }.sorted()
    return sorted.first { $0 >= enlargement - 0.02 } ?? sorted.last
  }

  /// Whether a scaler is wanted for footage whose part shown (`shown`, in its own pixels) fills `onto` output pixels
  /// across, at `level`: shown at least `enlargedFrom` times bigger, with room under the 2K/4K size to grow that much.
  public static func wanted(shown: CGSize, onto width: Double, level: Int, whole: CGSize) -> Bool {
    level > 0 && shown.width > 0 && width / shown.width >= enlargedFrom && scale(for: whole, level: level) >= enlargedFrom
  }

  /// Whether a frame of this size is of a size the scalers take: a clip's up to 1280 on either side (the low-latency
  /// scaler's most; which factors it offers depends on the size: `offered`), a photo's up to 1280×720 either way (the
  /// full model's four-times picture is half floats: 118 MB at that size, kept for the save), at least 96 a side.
  public static func fits(_ size: CGSize, video: Bool) -> Bool {
    let long = max(size.width, size.height), short = min(size.width, size.height)
    return short >= 96 && (video ? long <= 1280 : long <= 1280 && short <= 720)
  }

  let size: CGSize
  let video: Bool
  /// How many times bigger this one makes a picture.
  public let made: Double

  /// What the Video quality panel says under Super resolution for footage of `size` shown `enlargement` times bigger
  /// than filmed: whether it adds detail when saved, or only sharpens, and why.
  public static func note(enlargement: Double, size: CGSize, video: Bool) -> String {
    let what = video ? "clip" : "photo"
    if enlargement < enlargedFrom {
      return "This \(what) is shown at its own size or smaller, so there's no detail to add: Super resolution sharpens it."
    }
    if !fits(size, video: video) {
      return "This \(what) is too large for this device's super resolution, so Super resolution sharpens it."
    }
    if !(video ? !offered(size).isEmpty : photoModelSupported) {
      return "This device's super resolution doesn't take a \(what) this size, so Super resolution sharpens it."
    }
    return "Adds detail when you save: this \(what) is shown \(String(format: "%.1f", enlargement))× bigger than it was filmed."
  }

  #if targetEnvironment(simulator)
  public static func available(_ size: CGSize, video: Bool) -> Bool { false }
  public static func offered(_ size: CGSize) -> [Double] { [] }
  public static var photoModelReady: Bool { false }
  public static var photoModelSupported: Bool { false }
  public static func preparePhotoModel(within seconds: Double = 90) async -> Bool { false }
  public static func secondsAFrame(_ size: CGSize, video: Bool, factor: Double = 4, context: CIContext) -> Double? { nil }
  public init?(size: CGSize, video: Bool, factor: Double = 4, context: CIContext) { return nil }
  public func scaled(_ img: CIImage) -> CIImage? { nil }
  public var broken: Bool { true }
  #else
  private let processor = VTFrameProcessor()
  private let source: CVPixelBufferPool, destination: CVPixelBufferPool
  private let ctx: CIContext
  private var time: Int64 = 0
  private let outSize: CGSize
  /// The scaler failed on a frame: it isn't asked again.
  public private(set) var broken = false
  private static let space = CGColorSpace(name: CGColorSpace.sRGB)!

  /// Whether this device has a scaler for a frame of `size`: the low-latency one for a clip (no download; some factor
  /// offered for that size), the full model for a photo (once the system has it: `preparePhotoModel`).
  public static func available(_ size: CGSize, video: Bool) -> Bool {
    guard fits(size, video: video) else { return false }
    return video ? !offered(size).isEmpty : photoModelReady
  }

  /// The factors the low-latency scaler offers a clip's frame of `size` (on an M4: 1.5, 2 and 4 up to about 480×270,
  /// 1.5 and 2 up to 960×540, 1.5 at 1280×720, none past 1280; on an iPhone 15 Pro: 2 and 4 at 270×480, none at
  /// 1280×720).
  public static func offered(_ size: CGSize) -> [Double] {
    guard fits(size, video: true), VTLowLatencySuperResolutionScalerConfiguration.isSupported else { return [] }
    return VTLowLatencySuperResolutionScalerConfiguration.supportedScaleFactors(frameWidth: Int(size.width), frameHeight: Int(size.height)).map(Double.init)
  }

  private static func photoConfiguration(_ w: Int, _ h: Int) -> VTSuperResolutionScalerConfiguration? {
    VTSuperResolutionScalerConfiguration(frameWidth: w, frameHeight: h, scaleFactor: factor, inputType: .image,
                                         usePrecomputedFlow: false, qualityPrioritization: .normal, revision: .revision1)
  }
  /// Whether this device has the photo model at all (downloaded or not).
  public static var photoModelSupported: Bool { photoSupported }
  private static var photoSupported: Bool {
    VTSuperResolutionScalerConfiguration.isSupported && VTSuperResolutionScalerConfiguration.supportedScaleFactors.contains(factor)
  }

  /// Whether the system has the photo model already (it downloads it once, for every app).
  public static var photoModelReady: Bool {
    photoSupported && photoConfiguration(480, 270)?.configurationModelStatus == .ready
  }

  /// Makes sure the photo model is on the device, asking the system to download it if it isn't, and waits up to
  /// `seconds` for it: whichever comes first, the download's answer or the time running out, answers (once); a download
  /// still going carries on in the system and is there next time. False where there's none to have, or it didn't come.
  public static func preparePhotoModel(within seconds: Double = 90) async -> Bool {
    guard photoSupported, let cfg = photoConfiguration(480, 270) else { return false }
    if cfg.configurationModelStatus == .ready { return true }
    let once = Once()
    await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
      cfg.downloadConfigurationModel { _ in if once.claim() { c.resume() } }
      DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + seconds) { if once.claim() { c.resume() } }
    }
    return cfg.configurationModelStatus == .ready
  }

  /// True the first time it's asked, false after.
  private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func claim() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
  }

  /// How long the scaler takes on this device for a frame of `size`, timed once a run of the app and kept: for the
  /// estimate before a save. A clip's: the median of three after one to warm it up; a photo's: its scaler made and run,
  /// as a save scales each photo once (the second of two, the model loaded). nil where there's no scaler for it.
  public static func secondsAFrame(_ size: CGSize, video: Bool, factor: Double = 4, context: CIContext) -> Double? {
    let key = "\(video)|\(Int(size.width))x\(Int(size.height))@\(factor)"
    timedLock.lock(); let known = timed[key]; timedLock.unlock()
    if let known { return known }
    let img = CIImage(color: CIColor(red: 0.5, green: 0.45, blue: 0.4)).cropped(to: CGRect(origin: .zero, size: size))
    var times: [Double] = []
    if video {
      guard let s = SuperScaler(size: size, video: true, factor: factor, context: context) else { return nil }
      for i in 0..<4 {
        let t = Date()
        guard s.scaled(img) != nil else { return nil }
        if i > 0 { times.append(Date().timeIntervalSince(t)) }
      }
    } else {
      // (a photo's scaler made and run twice, the second kept: the first can include loading the model)
      for _ in 0..<2 {
        let t = Date()
        guard let s = SuperScaler(size: size, video: false, context: context), s.scaled(img) != nil else { return nil }
        times = [Date().timeIntervalSince(t)]
      }
    }
    let each = times.sorted()[times.count / 2]
    timedLock.lock(); timed[key] = each; timedLock.unlock()
    return each
  }
  private static let timedLock = NSLock()
  nonisolated(unsafe) private static var timed: [String: Double] = [:]

  /// A scaler for frames of `size`, `factor` times bigger (a clip's: one `offered`; a photo's is always 4); nil where
  /// there's none. `video`: a clip's frames (the low-latency scaler), or a photo (the full model, once).
  public init?(size: CGSize, video: Bool, factor: Double = 4, context: CIContext) {
    let w = Int(size.width), h = Int(size.height)
    let made = video ? factor : Double(Self.factor)
    guard Self.available(size, video: video), !video || Self.offered(size).contains(made) else { return nil }
    let ow = Int((Double(w) * made).rounded()), oh = Int((Double(h) * made).rounded())
    let attributes: (source: [String: Any], destination: [String: Any])
    let cfg: any VTFrameProcessorConfiguration
    if video {
      let c = VTLowLatencySuperResolutionScalerConfiguration(frameWidth: w, frameHeight: h, scaleFactor: Float(made))
      attributes = (c.sourcePixelBufferAttributes, c.destinationPixelBufferAttributes); cfg = c
    } else {
      guard let c = Self.photoConfiguration(w, h) else { return nil }
      attributes = (c.sourcePixelBufferAttributes, c.destinationPixelBufferAttributes); cfg = c
    }
    guard let src = Self.pool(attributes.source, w, h), let dst = Self.pool(attributes.destination, ow, oh) else { return nil }
    do { try processor.startSession(configuration: cfg) } catch { return nil }
    self.size = size; self.video = video; self.made = made; source = src; destination = dst; ctx = context; outSize = CGSize(width: ow, height: oh)
  }

  deinit { processor.endSession() }

  /// `img` (`size`, at the origin) `made` times bigger, with the scaler's detail; nil when it fails (it isn't asked again
  /// after a failure of its own; a missing buffer fails that frame alone).
  public func scaled(_ img: CIImage) -> CIImage? {
    guard !broken, let sb = buffer(source, img), let ob = buffer(destination, nil) else { return nil }
    time += 1
    guard let fs = VTFrameProcessorFrame(buffer: sb, presentationTimeStamp: CMTime(value: time, timescale: 30)),
          let fo = VTFrameProcessorFrame(buffer: ob, presentationTimeStamp: CMTime(value: time, timescale: 30))
    else { return nil }
    let params: (any VTFrameProcessorParameters)?
    if video { params = VTLowLatencySuperResolutionScalerParameters(sourceFrame: fs, destinationFrame: fo) }
    else { params = VTSuperResolutionScalerParameters(sourceFrame: fs, previousFrame: nil, previousOutputFrame: nil, opticalFlow: nil, submissionMode: .random, destinationFrame: fo) }
    guard let params else { return nil }
    let done = DispatchSemaphore(value: 0)
    nonisolated(unsafe) var failed: Error?
    processor.process(parameters: params) { _, e in failed = e; done.signal() }
    done.wait()
    if failed != nil { broken = true; return nil }
    // (the full model leaves its alpha undefined, NaN, which Core Image draws as black: made opaque in the buffer; the
    // low-latency scaler's frames are YCbCr, opaque already)
    if !video { Self.opaque(ob) }
    let out = CIImage(cvPixelBuffer: ob, options: [.colorSpace: Self.space])
    return out.cropped(to: CGRect(origin: .zero, size: outSize))
  }

  /// Every pixel's alpha set to 1 in a 64-bit half-float RGBA buffer (the photo model's), or a 32-bit BGRA or RGBA one.
  static func opaque(_ pb: CVPixelBuffer) {
    let format = CVPixelBufferGetPixelFormatType(pb)
    guard CVPixelBufferLockBaseAddress(pb, []) == kCVReturnSuccess, let base = CVPixelBufferGetBaseAddress(pb) else { return }
    defer { CVPixelBufferUnlockBaseAddress(pb, []) }
    let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb), row = CVPixelBufferGetBytesPerRow(pb)
    switch format {
    case kCVPixelFormatType_64RGBAHalf:
      for y in 0..<h {
        let p = (base + y * row).assumingMemoryBound(to: UInt16.self)
        for x in 0..<w { p[x * 4 + 3] = 0x3C00 }        // 1.0 as a half float
      }
    case kCVPixelFormatType_32BGRA, kCVPixelFormatType_32RGBA:
      for y in 0..<h {
        let p = (base + y * row).assumingMemoryBound(to: UInt8.self)
        for x in 0..<w { p[x * 4 + 3] = 255 }
      }
    default: break
    }
  }

  /// A buffer from `pool`, `img` drawn into it and waited for (the scaler reads it straight after, and a GPU context's
  /// drawing can still be under way when `render(_:to:)` returns). A YCbCr buffer is tagged Rec. 709, so Core Image
  /// writes and reads it the same way.
  private func buffer(_ pool: CVPixelBufferPool, _ img: CIImage?) -> CVPixelBuffer? {
    var pb: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
    guard let pb else { return nil }
    if CVPixelBufferGetPlaneCount(pb) > 0 {
      CVBufferSetAttachment(pb, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
      CVBufferSetAttachment(pb, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
      CVBufferSetAttachment(pb, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_sRGB, .shouldPropagate)
    }
    if let img {
      let dest = CIRenderDestination(pixelBuffer: pb)
      dest.colorSpace = Self.space
      let r = CGRect(origin: .zero, size: size)
      guard let task = try? ctx.startTask(toRender: img.cropped(to: r), from: r, to: dest, at: .zero), (try? task.waitUntilCompleted()) != nil else { return nil }
    }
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
