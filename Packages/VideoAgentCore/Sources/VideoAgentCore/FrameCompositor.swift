// A video composition whose frames we draw ourselves, from source frames handed over as they're stored.
//
// Why not leave it to the system: asked to bring a clip into a composition's colour, the system skips that on the
// first frame of each read: the first frame a player draws after it's handed a composition, a reader's first, every
// still. Nothing on the frame says which kind it is. A compositor that says it conforms its sources' colours itself
// (`canConformColorOfSourceFrames`) is handed every frame in the clip's own colour, with its own tags, the first like
// the rest: an HLG clip 10-bit as stored, an ordinary one as it always was. So what plays or grabs HDR footage draws
// through this, and the tone-map is ours on every frame (HDRToneMap's table, the one the renderer reads with).
import Foundation
import AVFoundation
import CoreImage
import CoreVideo

public class FrameCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
  /// What a frame is drawn from.
  public struct Frame {
    public let time: CMTime
    /// The track's frame at that time, as the buffer holds it (not turned by the track's transform), in Core Image's
    /// working colour: an ordinary clip's by its own tags; an HDR clip's tone-mapped as the renderer reads it, or as
    /// filmed (brighter than white) where the composition is an HDR one. nil where the track has no picture (a gap).
    public let source: CIImage?
    public let renderSize: CGSize
  }

  /// One stretch of a composition's timeline and the video track supplying its frames (nil in a gap, such as a photo or
  /// past the last clip).
  public struct Segment: Sendable, Equatable {
    public let timeRange: CMTimeRange
    public let trackID: CMPersistentTrackID?
    public init(timeRange: CMTimeRange, trackID: CMPersistentTrackID?) {
      self.timeRange = timeRange
      self.trackID = trackID
    }
  }

  /// An instruction of such a composition: the track its frames come from and how each is drawn. A frame it draws
  /// nothing for (nil) is black.
  public final class Instruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    public let timeRange: CMTimeRange
    public let enablePostProcessing = false
    public let containsTweening = true
    public let requiredSourceTrackIDs: [NSValue]?
    public let passthroughTrackID = kCMPersistentTrackID_Invalid
    /// The track(s) its frames come from during `timeRange` (empty in a gap).
    public let tracks: [CMPersistentTrackID]
    let draw: (Frame) -> CIImage?
    public convenience init(track: CMPersistentTrackID, timeRange: CMTimeRange, draw: @escaping (Frame) -> CIImage?) {
      self.init(tracks: [track], timeRange: timeRange, draw: draw)
    }
    public init(tracks: [CMPersistentTrackID], timeRange: CMTimeRange, draw: @escaping (Frame) -> CIImage?) {
      self.tracks = tracks; self.timeRange = timeRange; self.draw = draw
      requiredSourceTrackIDs = tracks.map { NSNumber(value: $0) }
    }
  }

  /// Contiguous instructions covering `0..<duration`, each requiring only the single track active during its stretch
  /// (none in a gap). Adjacent segments on the same track are coalesced into one instruction.
  ///
  /// Why per-range instead of one instruction naming every track: AVFoundation drops trailing empty ranges at a track's
  /// end and keeps handing out its last frame after it finishes, which otherwise shadows later tracks during playback
  ///.
  public static func instructions(for segments: [Segment], duration: CMTime, draw: @escaping (Frame) -> CIImage?) -> [Instruction] {
    guard duration.isValid, duration.isNumeric, duration > .zero else { return [] }
    var merged: [(start: CMTime, end: CMTime, trackID: CMPersistentTrackID?)] = []
    func append(_ start: CMTime, _ end: CMTime, _ trackID: CMPersistentTrackID?) {
      guard end > start else { return }
      if let last = merged.last, last.trackID == trackID, last.end == start {
        merged[merged.count - 1].end = end
      } else {
        merged.append((start, end, trackID))
      }
    }
    var cursor = CMTime.zero
    for seg in segments.filter({
      $0.timeRange.isValid && !$0.timeRange.isIndefinite && !$0.timeRange.isEmpty
        && $0.timeRange.start.isNumeric && $0.timeRange.end.isNumeric
    }).sorted(by: { $0.timeRange.start < $1.timeRange.start }) {
      guard cursor < duration else { break }
      let start = CMTimeMaximum(seg.timeRange.start, cursor)
      let end = CMTimeMinimum(seg.timeRange.end, duration)
      guard end > start else { continue }
      if start > cursor { append(cursor, start, nil) }
      append(start, end, seg.trackID)
      cursor = end
    }
    if cursor < duration { append(cursor, duration, nil) }
    // Chain each instruction's start from the previous instruction's actual `timeRange.end` so mixed timescales whose
    // LCM overflows Int32.max (e.g. 1_000_000_000 and 44100) never leave a ±1 tick gap or overlap under rounding.
    var out: [Instruction] = []
    out.reserveCapacity(merged.count)
    var prevEnd = CMTime.zero
    for (idx, part) in merged.enumerated() {
      let isLast = idx == merged.count - 1
      let targetEnd = isLast ? duration : part.end
      guard targetEnd > prevEnd else { continue }
      var range = CMTimeRange(start: prevEnd, end: targetEnd)
      // If `range.end` stops within sub-tick rounding distance of `duration` (`duration - range.end == 0`), a following
      // instruction starting at `range.end` would have an empty intersection with `0..<duration` and fail
      // `AVVideoComposition.isValid`; absorb that sub-tick sliver into this instruction instead.
      let reachesEnd = isLast || (range.end < duration && CMTimeRange(start: range.end, end: duration).isEmpty)
      if reachesEnd, range.end < duration {
        var step: Int64 = 1
        while range.end < duration {
          range = CMTimeRange(start: prevEnd, duration: CMTime(value: range.duration.value + step, timescale: range.duration.timescale))
          step *= 2
        }
      }
      guard range.isValid, !range.isEmpty, range.end > prevEnd else { continue }
      out.append(Instruction(tracks: part.trackID.map { [$0] } ?? [], timeRange: range, draw: draw))
      prevEnd = range.end
      if prevEnd >= duration { break }
    }
    return out
  }

  /// A composition drawn by this compositor: Rec.709 8-bit, or (`hdr`) HLG, Rec.2020, 10-bit. Its `instructions`
  /// are the caller's to set (one `Instruction` for a single-track cut, or `instructions(for:duration:draw:)` when
  /// clips span multiple tracks).
  public static func composition(renderSize: CGSize, frameDuration: CMTime = CMTime(value: 1, timescale: 30), hdr: Bool = false) -> AVMutableVideoComposition {
    let vc = AVMutableVideoComposition()
    vc.customVideoCompositorClass = hdr ? HDRFrameCompositor.self : FrameCompositor.self
    vc.renderSize = renderSize
    vc.frameDuration = frameDuration
    vc.colorPrimaries = hdr ? AVVideoColorPrimaries_ITU_R_2020 : AVVideoColorPrimaries_ITU_R_709_2
    vc.colorTransferFunction = hdr ? AVVideoTransferFunction_ITU_R_2100_HLG : AVVideoTransferFunction_ITU_R_709_2
    vc.colorYCbCrMatrix = hdr ? AVVideoYCbCrMatrix_ITU_R_2020 : AVVideoYCbCrMatrix_ITU_R_709_2
    return vc
  }

  /// Whether the composition it draws is an HDR one (HDRFrameCompositor).
  class var hdr: Bool { false }

  // Each source frame in a kind of buffer the decoder picks from these (a format has to be named): 10-bit 4:2:0 for an
  // HDR HEVC clip, 8-bit 4:2:0 for an ordinary one, 10-bit 4:2:2 for 10-bit 4:2:2 footage (ProRes 422 of every kind, an
  // iPhone's HDR ProRes too, and the 10-bit 4:2:2 HEVC and H.264 cameras record: it stays 10-bit, as the renderer reads
  // it, not banded down to 8; Core Image reads it as it reads 10-bit 4:2:0), BGRA for the rest (ProRes 4444, and a clip
  // with alpha, which keeps its alpha there). Not the 8-bit-with-alpha tri-planar format (v0a8): Core Image draws a
  // buffer in it as nothing at all. HEVC with alpha (a graphic the app writes, GraphicExport) picked it wherever it was
  // offered, and ProRes did under a player, so both played as nothing in the editor's preview, which draws every frame
  // here. Nor 10-bit 4:4:4 (x444) or 4:4:4 with alpha (y416): ProRes 4444 picks x444 even with alpha, and loses
  // it (its see-through parts drawn solid), and under a player ProRes and HEVC with alpha pick y416 and draw as nothing,
  // as with v0a8.
  static let sourceFormats: [OSType] = [kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                                        kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange,
                                        kCVPixelFormatType_32BGRA]
  public var sourcePixelBufferAttributes: [String: any Sendable]? {
    [kCVPixelBufferPixelFormatTypeKey as String: Self.sourceFormats, kCVPixelBufferMetalCompatibilityKey as String: true]
  }
  public var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] {
    [kCVPixelBufferPixelFormatTypeKey as String: Self.hdr ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_32BGRA,
     kCVPixelBufferMetalCompatibilityKey as String: true]
  }
  public var supportsWideColorSourceFrames: Bool { true }
  public var supportsHDRSourceFrames: Bool { true }
  public var canConformColorOfSourceFrames: Bool { true }

  /// Dedicated Metal CIContext pool (2 lanes) so playback/scrub frames can overlap without contending on
  /// `PictureColor.context` or sharing a single CIContext concurrently.
  private static let contexts: [CIContext] = {
    let opts: [CIContextOption: Any] = [.workingColorSpace: PictureColor.working, .cacheIntermediates: false]
    let dev = MTLCreateSystemDefaultDevice()
    return (0..<2).map { _ in dev.map { CIContext(mtlDevice: $0, options: opts) } ?? CIContext(options: opts) }
  }()

  private static let renderQueue = DispatchQueue(label: "VidAgent frame compositor", qos: .userInteractive, attributes: .concurrent)

  private struct PendingRequest {
    let request: AVAsynchronousVideoCompositionRequest
    let generation: Int
  }

  private let lock = NSLock()
  private var generation = 0
  private var pending: [PendingRequest] = []
  private var busyLanes: Set<Int> = []

  public func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

  /// Cancels all queued composition requests immediately without blocking the caller/main thread on an in-flight Metal render,
  /// and bumps `generation` so any in-flight worker aborts before rendering or delivering a stale frame.
  public func cancelAllPendingVideoCompositionRequests() {
    lock.lock()
    generation += 1
    let cancelledRequests = pending
    pending.removeAll(keepingCapacity: true)
    lock.unlock()
    for item in cancelledRequests {
      item.request.finishCancelledRequest()
    }
  }

  public func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
    var laneToStart: Int? = nil
    lock.lock()
    pending.append(PendingRequest(request: request, generation: generation))
    for lane in 0..<Self.contexts.count where !busyLanes.contains(lane) {
      busyLanes.insert(lane)
      laneToStart = lane
      break
    }
    lock.unlock()
    if let lane = laneToStart {
      Self.renderQueue.async { [self] in
        drainLane(lane)
      }
    }
  }

  private func isCancelled(_ askedGeneration: Int) -> Bool {
    lock.lock()
    let now = generation
    lock.unlock()
    return now != askedGeneration
  }

  private func drainLane(_ lane: Int) {
    let ctx = Self.contexts[lane]
    while true {
      lock.lock()
      guard !pending.isEmpty else {
        busyLanes.remove(lane)
        lock.unlock()
        return
      }
      let item = pending.removeFirst()
      let now = generation
      lock.unlock()

      if now != item.generation {
        item.request.finishCancelledRequest()
        continue
      }

      autoreleasepool {
        let request = item.request
        guard let instruction = request.videoCompositionInstruction as? Instruction,
              let out = request.renderContext.newPixelBuffer() else {
          request.finish(with: RenderError("the frame compositor has no instruction or buffer"))
          return
        }
        let hdr = Self.hdr
        let size = request.renderContext.size
        let frame = CGRect(origin: .zero, size: size)
        let source = instruction.tracks.lazy.compactMap { request.sourceFrame(byTrackID: $0) }.first.map { Self.read($0, hdr: hdr) }
        if isCancelled(item.generation) {
          request.finishCancelledRequest()
          return
        }
        let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: frame)
        let drawn = instruction.draw(Frame(time: request.compositionTime, source: source, renderSize: size)) ?? black
        if isCancelled(item.generation) {
          request.finishCancelledRequest()
          return
        }
        ctx.render(drawn.cropped(to: frame).composited(over: black), to: out, bounds: frame,
                   colorSpace: hdr ? PictureColor.hdrDelivery : HDRToneMap.rec709)
        if !hdr {
          CVBufferSetAttachments(out, [
            kCVImageBufferColorPrimariesKey: kCVImageBufferColorPrimaries_ITU_R_709_2,
            kCVImageBufferTransferFunctionKey: kCVImageBufferTransferFunction_ITU_R_709_2,
            kCVImageBufferYCbCrMatrixKey: kCVImageBufferYCbCrMatrix_ITU_R_709_2,
          ] as CFDictionary, .shouldPropagate)
        }
        if isCancelled(item.generation) {
          request.finishCancelledRequest()
          return
        }
        request.finish(withComposedVideoFrame: out)
      }
    }
  }

  /// A source frame as it's drawn from: by its own colour tags, but an HDR clip's in an ordinary composition, which
  /// is tone-mapped by the table from its stored values (as the renderer reads it).
  /// (A frame with no colour tags at all is read as Rec.709, as the system's own composition takes it.)
  static func read(_ buffer: CVPixelBuffer, hdr: Bool) -> CIImage {
    if !hdr, let transfer = HDRToneMap.transfer(of: buffer) {
      return HDRToneMap.mapped(CIImage(cvPixelBuffer: buffer, options: [.colorSpace: HDRToneMap.rec709]), transfer)
    }
    // (one tagged with the sRGB curve taken as coded, as Rec.709, as the saved video takes it: SRGBVideo)
    let tagged = CVBufferCopyAttachment(buffer, kCVImageBufferTransferFunctionKey, nil) != nil || CVBufferCopyAttachment(buffer, kCVImageBufferColorPrimariesKey, nil) != nil
    if SRGBVideo.tagged(buffer) { return CIImage(cvPixelBuffer: buffer, options: [.colorSpace: SRGBVideo.codedSpace(buffer)]) }
    return tagged ? CIImage(cvPixelBuffer: buffer) : CIImage(cvPixelBuffer: buffer, options: [.colorSpace: HDRToneMap.rec709])
  }
}

/// The same for a composition in HDR (HLG, Rec.2020): 10-bit frames, HDR clips left as filmed.
public final class HDRFrameCompositor: FrameCompositor, @unchecked Sendable {
  override class var hdr: Bool { true }
}
