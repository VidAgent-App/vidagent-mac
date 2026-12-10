// Export settings: how sharp the saved video is, how many frames a second it has and how many megabits a second it's
// written at, and how big the file will be. The app keeps the person's choice with the project
// (ProjectStore.VideoSettings: `quality`, `exportFPS`, `exportMbps`); this is the arithmetic both the panel and the
// render use, so what the panel says is what the render does.
//
// - Resolution is the short side of the picture (480, 720, 1080, 1440 = "2K", 2160 = "4K"), whatever the video's shape,
//   as Plan › Size and quality has always meant it. A custom size renders at exactly that size.
// - Frame rate: 24, 25, 30, 50 or 60. Unset, the edit's own rate, exactly (an AI's 15 stays 15).
// - Bitrate: any whole number of megabits a second from 5 to 100. Unset, the recommended rate (`recommendation`), which
//   is the bitrate every render had before these settings: a project nobody touches renders exactly as it did.
import Foundation
import VideoToolbox
import CoreMedia

public struct ExportSettings: Equatable, Sendable {
  /// The resolution stops, by the short side.
  public static let shortSides = [480, 720, 1080, 1440, 2160]
  public static let frameRates = [24, 25, 30, 50, 60]
  /// Where the bitrate slider's marks are; it lands on any whole number between them.
  public static let bitrateStops = [5, 10, 20, 50, 100]
  public static let bitrateRange = 5...100
  /// The sound's bitrate (the renderer writes 192 kb/s AAC), for the size estimate.
  public static let audioBitsPerSecond = 192_000

  /// THE recommendation: megabits a second for an edit rendered at its own size, scaled by the area (the scale squared)
  /// and by (fps / 30) to `frameRatePower`.
  public static let recommendation = (mbpsAtEditSize: 16.0, frameRatePower: 0.0)
  /// The 480p stop: the rule gives it 3.2 Mb/s, under the slider's lowest mark, so it recommends the lowest, 5.
  /// No other stop is lifted, so every render from before stays as it was.
  public static let lowestStopFloor = 5_000_000

  /// The resolution stop (or, for a custom size, its own short side).
  public var shortSide: Int
  /// The rate the render draws at: the chosen stop, or the edit's own.
  public var fps: Int
  /// The stop the panel shows for it (the nearest, for an edit whose own rate isn't one).
  public var fpsStop: Int { Self.nearest(fps, in: Self.frameRates) }
  /// The frame rate was chosen (false: the edit's own).
  public var fpsChosen: Bool
  /// The bitrate chosen, nil when it follows the recommendation.
  public var chosenMbps: Int?
  /// The scale from the edit's format to the saved video, and the size it comes out at.
  public var scale: Double, width: Int, height: Int
  /// A custom size (rendered at its own size).
  public var custom: Bool
  /// Constant bitrate (CBR) rate control when true; variable bitrate (VBR, default) when false.
  public var constantBitrate: Bool

  /// `fps` and `mbps` nil: the edit's own rate and the recommended bitrate. A chosen value off the stops or out of range
  /// lands on the nearest, so a bad value from a file or a test can never reach the encoder.
  public init(shortSide: Int, fps: Int?, mbps: Int?, editWidth: Int = 1080, editHeight: Int = 1920, editFPS: Int = 30, custom: Bool = false, constantBitrate: Bool = false) {
    self.custom = custom
    self.constantBitrate = constantBitrate
    self.shortSide = custom ? min(editWidth, editHeight) : Self.nearest(shortSide, in: Self.shortSides)
    if let fps { self.fps = Self.nearest(fps, in: Self.frameRates); fpsChosen = true }
    else { self.fps = (1...240).contains(editFPS) ? editFPS : 30; fpsChosen = false }
    chosenMbps = mbps.map { min(max($0, Self.bitrateRange.lowerBound), Self.bitrateRange.upperBound) }
    let o = Self.output(width: editWidth, height: editHeight, shortSide: self.shortSide, custom: custom)
    (scale, width, height) = (o.scale, o.width, o.height)
  }

  public static func nearest(_ v: Int, in stops: [Int]) -> Int {
    stops.min { abs($0 - v) < abs($1 - v) || (abs($0 - v) == abs($1 - v) && $0 < $1) } ?? v
  }

  // MARK: the bitrate

  /// The recommended bits per second for a render scaled `scale` from its edit, at `fps`. With the rule as it is, exactly
  /// what the renderer has always used (RenderOptions.bitrate, 16 Mb/s, times the scale squared).
  public static func recommendedBitsPerSecond(scale k: Double, fps: Int) -> Int {
    Int(recommendation.mbpsAtEditSize * 1_000_000 * k * k * pow(Double(fps) / 30, recommendation.frameRatePower))
  }
  public var recommendedBitsPerSecond: Int {
    let rule = Self.recommendedBitsPerSecond(scale: scale, fps: fps)
    let lo = Self.bitrateRange.lowerBound * 1_000_000
    let hi = Self.bitrateRange.upperBound * 1_000_000
    return min(hi, max(lo, rule))
  }
  /// Estimated render time in seconds, a cautious figure (a fast Mac finishes sooner), for the Export & Ratio footer
  /// (`~MB · ~ETA`).
  public func estimatedRenderSeconds(seconds: Double) -> Int {
    guard seconds > 0 else { return 0 }
    let pixelFactor = max(0.35, Double(width * height) / Double(1080 * 1920))
    let fpsFactor = max(0.8, Double(fps) / 30.0)
    return max(2, Int((seconds * 0.42 * pixelFactor * fpsFactor).rounded()))
  }
  /// The bitrate to hand the renderer, nil for its own default (16 Mb/s times the scale squared, the chunks' old keys):
  /// the chosen rate, or the 480p stop's lifted recommendation.
  public var renderBitrate: Int? {
    if let chosenMbps { return chosenMbps * 1_000_000 }
    let rule = Self.recommendedBitsPerSecond(scale: scale, fps: fps)
    return recommendedBitsPerSecond != rule ? recommendedBitsPerSecond : nil
  }
  /// The recommendation in megabits a second, for the panel.
  public var recommendedMbps: Double { Double(recommendedBitsPerSecond) / 1_000_000 }
  /// The video's bits per second: the chosen rate, or the recommended.
  public var videoBitsPerSecond: Int { chosenMbps.map { $0 * 1_000_000 } ?? recommendedBitsPerSecond }
  /// The bitrate in whole megabits, as the panel shows it.
  public var mbps: Int { chosenMbps ?? Int(recommendedMbps.rounded()) }

  /// What the bitrate's caption says: under the recommendation saves space, from it to a fifth over it (at least 1) is
  /// the recommendation, more is a sharper picture.
  public enum BitrateNote: Equatable, Sendable { case saveSpace, recommended, better }
  public static func note(mbps: Int, recommended r: Double) -> BitrateNote {
    let v = Double(mbps)
    if v < r.rounded() { return .saveSpace }
    return v <= r.rounded() + max(1, (r / 5).rounded()) ? .recommended : .better
  }
  public var bitrateNote: BitrateNote { Self.note(mbps: mbps, recommended: recommendedMbps) }

  // MARK: the bitrate slider

  /// Where `mbps` sits on the slider, 0…4: the five marks evenly spaced, straight lines between them.
  public static func sliderPosition(mbps: Double) -> Double {
    let v = min(max(mbps, Double(bitrateRange.lowerBound)), Double(bitrateRange.upperBound))
    for i in 0..<(bitrateStops.count - 1) {
      let a = Double(bitrateStops[i]), b = Double(bitrateStops[i + 1])
      if v <= b { return Double(i) + (v - a) / (b - a) }
    }
    return Double(bitrateStops.count - 1)
  }
  public static func sliderPosition(mbps: Int) -> Double { sliderPosition(mbps: Double(mbps)) }
  /// The whole number of megabits a second at slider position `p` (0…4).
  public static func mbps(atSliderPosition p: Double) -> Int {
    let p = min(max(p, 0), Double(bitrateStops.count - 1))
    let i = min(Int(p), bitrateStops.count - 2)
    let a = Double(bitrateStops[i]), b = Double(bitrateStops[i + 1])
    return Int((a + (b - a) * (p - Double(i))).rounded())
  }
  /// Where a drag let go at position `p` lands: its whole number of megabits, and the slider position to show. Letting go
  /// on the recommendation's whole number puts the knob on the recommendation's own mark (a detent of less than a megabit;
  /// the value is still a chosen one). Every whole number from 5 to 100 can be chosen.
  public static func released(_ p: Double, recommendedMbps r: Double) -> (mbps: Int, position: Double) {
    let m = mbps(atSliderPosition: p)
    let onIt = Double(bitrateRange.lowerBound) <= r && r <= Double(bitrateRange.upperBound) && m == Int(r.rounded())
    return (m, onIt ? sliderPosition(mbps: r) : sliderPosition(mbps: m))
  }

  // MARK: the picture's size

  /// The scale from the edit's format to the saved video for this resolution, and the size it comes out at: the short
  /// side `shortSide`, the long side in proportion, rounded as the renderer always has; a side that comes out odd is
  /// taken down to even (encoders want even sizes: 480p tall is 480 × 852), which leaves at most a pixel and a half off
  /// the picture, never a gap. Where the old rounding was even, the size is what it always was. A custom size renders at
  /// the edit's size, as it is.
  ///
  /// The long side is held to `longestSide` (4096, what every iPhone's encoder takes): a very wide or tall shape at 4K
  /// (Auto reframe's 2:1, 2.35:1 or 5.8") saves at the largest size of its shape that fits,
  /// rather than one the encoder may refuse: 4096 × 1744 for 2.35:1. The panel says so (`clamped`).
  public static func output(width: Int, height: Int, shortSide: Int, custom: Bool = false) -> (scale: Double, width: Int, height: Int) {
    guard !custom, width > 0, height > 0 else { return (1, width, height) }
    var k = Double(shortSide) / Double(min(width, height))
    if Double(max(width, height)) * k > Double(longestSide) { k = Double(longestSide) / Double(max(width, height)) }
    return (k, presetSize(Double(width) * k), presetSize(Double(height) * k))
  }
  public static let longestSide = 4096
  /// The resolution was brought down to keep the long side within `longestSide`.
  public var clamped: Bool { min(width, height) < shortSide - 1 && max(width, height) >= Self.longestSide - 2 }
  /// A scaled side as the renderer writes it for a preset resolution (Renderer.renderFrames with `evenSize`): rounded,
  /// then down to even if that's odd.
  public static func presetSize(_ v: Double) -> Int {
    let r = Int(v.rounded())
    return r % 2 == 0 ? r : max(2, Int(v + 1e-6) / 2 * 2)
  }

  // MARK: the size estimate

  /// About how many bytes a video of `seconds` comes to at `bitsPerSecond`, with its sound (an MP4's own bookkeeping is a
  /// fraction of a percent, left out). The encoder aims at the bitrate on average: footage with little detail or
  /// movement comes out smaller; footage with more than the bitrate can hold (grain, leaves, confetti) comes out bigger.
  public static func estimatedBytes(seconds: Double, bitsPerSecond: Int, audio: Bool = true) -> Int64 {
    guard seconds > 0 else { return 0 }
    let bps = Double(bitsPerSecond) + (audio ? Double(audioBitsPerSecond) : 0)
    return Int64((bps * seconds / 8).rounded())
  }
  public func estimatedBytes(seconds: Double) -> Int64 { Self.estimatedBytes(seconds: seconds, bitsPerSecond: videoBitsPerSecond) }

  /// "10.3 MB" (decimal megabytes, as Files and Photos count), "1.2 GB" from a thousand megabytes.
  public static func sizeText(_ bytes: Int64) -> String {
    let mb = Double(bytes) / 1_000_000
    if mb >= 1000 { return String(format: "%.1f GB", mb / 1000) }
    return String(format: mb >= 100 ? "%.0f MB" : "%.1f MB", mb)
  }

  /// Bytes a render needs free: the chunks it still has to render (`missingSeconds` of them) and the joined file (all of
  /// it), each at the estimate, a tenth over, and 20 MB for the sound and the file's bookkeeping.
  public static func spaceNeeded(missingSeconds: Double, totalSeconds: Double, bitsPerSecond: Int) -> Int64 {
    let bytes = estimatedBytes(seconds: max(0, missingSeconds), bitsPerSecond: bitsPerSecond, audio: false)
      + estimatedBytes(seconds: max(0, totalSeconds), bitsPerSecond: bitsPerSecond)
    return Int64(Double(bytes) * 1.1) + 20_000_000
  }

  // MARK: what the device can encode

  /// What the device's encoder said about a size, rate and bitrate.
  public enum EncoderVerdict: Equatable, Sendable {
    case accepted
    /// The encoder said no to these settings (no encoder for the size, a size past any encoder's, settings refused).
    case refused
    /// Couldn't tell: busy with another encode, the app in the background or the screen locked, any other error. Treated
    /// as yes: the render tries, and says what went wrong if it fails.
    case unknown
  }
  /// The verdict for this size, rate and bitrate in the codec the renderer picks for the size (H.264 up to 1080p, HEVC
  /// above). Only "accepted" is remembered: a "no" or "couldn't tell" is asked again next time, so a moment when the
  /// encoder was busy never sticks.
  public static func encoderVerdict(width: Int, height: Int, fps: Int, bitsPerSecond: Int) -> EncoderVerdict {
    let key = "\(width)x\(height)@\(fps)/\(bitsPerSecond)"
    if acceptCache.has(key) { return .accepted }
    let v = encoderProbe(width, height, fps, bitsPerSecond)
    if v == .accepted { acceptCache.add(key) }
    return v
  }
  /// The probe the verdict asks (tests swap it).
  nonisolated(unsafe) static var encoderProbe: (Int, Int, Int, Int) -> EncoderVerdict = probeEncoder
  static func forgetEncoderAnswers() { acceptCache.clear() }

  /// One black frame through a compression session set up as the render's writer will be: the encoder's own answer.
  static func probeEncoder(width: Int, height: Int, fps: Int, bitsPerSecond: Int) -> EncoderVerdict {
    guard width > 0, height > 0, max(width, height) <= 8192 else { return .refused }   // past any encoder's size
    let hevc = width * height > 1920 * 1088
    var made: VTCompressionSession?
    let created = VTCompressionSessionCreate(allocator: nil, width: Int32(width), height: Int32(height),
                                             codecType: hevc ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264,
                                             encoderSpecification: nil, imageBufferAttributes: nil, compressedDataAllocator: nil,
                                             outputCallback: nil, refcon: nil, compressionSessionOut: &made)
    guard created == noErr, let session = made else { return verdict(failed: created) }
    defer { VTCompressionSessionInvalidate(session) }
    for (key, value) in [(kVTCompressionPropertyKey_ExpectedFrameRate, NSNumber(value: fps) as CFTypeRef),
                         (kVTCompressionPropertyKey_AverageBitRate, NSNumber(value: bitsPerSecond) as CFTypeRef),
                         (kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse as CFTypeRef)] {
      let s = VTSessionSetProperty(session, key: key, value: value)
      if s != noErr { return verdict(failed: s) }
    }
    let prepared = VTCompressionSessionPrepareToEncodeFrames(session)
    if prepared != noErr { return verdict(failed: prepared) }
    var pb: CVPixelBuffer?
    guard CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                              [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pb) == kCVReturnSuccess, let pb else { return .unknown }
    let result = EncodeResult()
    let status = VTCompressionSessionEncodeFrame(session, imageBuffer: pb, presentationTimeStamp: .zero, duration: CMTime(value: 1, timescale: CMTimeScale(fps)),
                                                 frameProperties: nil, infoFlagsOut: nil) { s, _, sample in result.set(s == noErr && sample != nil ? noErr : (s == noErr ? -1 : s)) }
    guard status == noErr else { return verdict(failed: status) }
    let completed = VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
    guard completed == noErr else { return verdict(failed: completed) }
    return result.status == noErr ? .accepted : verdict(failed: result.status)
  }

  /// What a failed VideoToolbox call means: no encoder for this (or one that won't take these settings) is a "no";
  /// anything else, busy, interrupted, in the background, or an error that says nothing about the settings, is
  /// "couldn't tell".
  public static func verdict(failed status: OSStatus) -> EncoderVerdict {
    switch status {
    case kVTCouldNotFindVideoEncoderErr,      // -12908: no encoder for this codec and size
         kVTPropertyNotSupportedErr,          // -12900: the encoder doesn't take a setting
         kVTPropertyReadOnlyErr,              // -12901
         kVTParameterErr:                     // -12902: a size or value it won't take
      return .refused
    default:                                  // e.g. kVTVideoEncoderNotAvailableNowErr (-12915, busy or backgrounded),
      return .unknown                         // kVTVideoEncoderMalfunctionErr (-12911), kVTInvalidSessionErr (-12903)
    }
  }

  private static let acceptCache = Accepted()
  private final class Accepted: @unchecked Sendable {
    private let lock = NSLock(); private var v: Set<String> = []
    func has(_ k: String) -> Bool { lock.lock(); defer { lock.unlock() }; return v.contains(k) }
    func add(_ k: String) { lock.lock(); v.insert(k); lock.unlock() }
    func clear() { lock.lock(); v = []; lock.unlock() }
  }
  private final class EncodeResult: @unchecked Sendable {
    private let lock = NSLock(); private var v: OSStatus = -1
    func set(_ s: OSStatus) { lock.lock(); v = s; lock.unlock() }
    var status: OSStatus { lock.lock(); defer { lock.unlock() }; return v }
  }

  // MARK: a render that ran out of room

  /// Whether an error from a render is the disk filling up (the writer, the passthrough join or a file copy).
  public static func isOutOfSpace(_ error: Error) -> Bool {
    let e = error as NSError
    if e.domain == NSCocoaErrorDomain && e.code == NSFileWriteOutOfSpaceError { return true }
    if e.domain == NSPOSIXErrorDomain && e.code == Int(ENOSPC) { return true }
    if e.domain == "AVFoundationErrorDomain" && e.code == -11807 { return true }   // AVError.diskFull
    if e.domain == "PHPhotosErrorDomain" && e.code == 3305 { return true }        // PHPhotosError.notEnoughSpace
    if let under = e.userInfo[NSUnderlyingErrorKey] as? Error { return isOutOfSpace(under) }
    return false
  }
}
