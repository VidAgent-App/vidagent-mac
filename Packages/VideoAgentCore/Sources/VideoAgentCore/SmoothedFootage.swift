// Smooth slow-mo in the editor: picking it makes the in-between frames there and then, so the preview plays them. The
// saved video makes them frame by frame as it renders (Renderer.smoothing); the preview can't (its compositor is handed
// one footage frame a moment, not the two either side of it), so it plays a copy made here: the piece's footage as the
// timeline plays it, one frame for each of the edit's frames, a slowed frame made between the footage's two either side
// of its time (Better quality following the motion where the device can, blended otherwise; Faster process blending), the
// rest the footage's own. Only the footage: no look, framing or effects, which the preview draws over it as over any
// footage, in the clip's own orientation and up to 1920 on its long side (a preview copy's, PreviewCopies). The copy is
// timed by the timeline, not the footage: the preview plays it at 1x for the piece's length (its speed is in it).
//
// A copy is named by its piece's clip and source file, its stretch, its speed or curve, its way and the edit's frame rate
// (`name`), so any change to those wants another. Played forwards only: a reversed piece keeps the footage's own frames
// in the preview (its reversed copy is read backwards from another file).
import AVFoundation
import CoreImage
import CryptoKit
import Foundation
import VideoToolbox

public enum SmoothedFootage {
  /// How a piece's in-between frames are made, as the saved video makes them (Renderer.smoothing): its Smooth slow-mo, else
  /// Video quality's Optical flow (following the motion); nil for none.
  public static func way(_ p: TimelineCut.Piece) -> SmoothSlowMo? { p.smooth ?? ((p.quality?.flow ?? 0) > 0 ? .flow : nil) }

  /// Whether a piece wants a copy: slowed somewhere with its in-between frames made (Smooth slow-mo, or Optical flow), a
  /// video played forwards.
  public static func wanted(_ p: TimelineCut.Piece) -> Bool { way(p) != nil && !p.photo && !p.reversed && p.slowed }

  /// The frames a copy is made of: frame k at `t` = k / fps seconds into the piece on the timeline, the footage second it
  /// shows, and whether the piece is slowed there (its frame made between the footage's two either side of it).
  public static func plan(_ p: TimelineCut.Piece, fps: Int) -> [(t: Double, source: Double, slowed: Bool)] {
    let rate = Double(max(1, fps)), count = max(1, Int((p.length * rate - 1e-6).rounded(.up)))
    return (0..<count).map { k in
      let t = Double(k) / rate, s = p.source(at: min(t, p.length))
      return (t, s, p.speed(atSource: s) < 1 - 1e-9)
    }
  }

  /// A copy's file name (without its extension): its clip, its source file (a fingerprint: a file replaced is never read
  /// through a copy of the old one), its stretch, speed or curve, way, the edit's frame rate and the copy's size.
  public static func name(_ p: TimelineCut.Piece, source: String, fps: Int, side: CGFloat = 1920) -> String {
    let coder = JSONEncoder(); coder.outputFormatting = [.sortedKeys]
    let curve = p.curve.flatMap { try? coder.encode($0) }.map { String(decoding: $0, as: UTF8.self) } ?? "-"
    let made = "\(p.clip)|\(source)|\(p.a)|\(p.b)|\(p.speed)|\(curve)|\(way(p)?.rawValue ?? "-")|\(fps)|\(Int(side))|v1"
    return SHA256.hash(data: Data(made.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
  }

  /// Writes piece `p`'s copy from its clip's `file` to `out` (a .mov), at the edit's `fps`, saying how far it's got (0…1).
  /// It's written under another name and moved to `out` only once it's whole, so `out` is never a part-made copy.
  public static func make(_ p: TimelineCut.Piece, file: URL, fps: Int, to out: URL, side: CGFloat = 1920,
                          progress: ((Double) -> Void)? = nil) async throws {
    let part = out.deletingPathExtension().appendingPathExtension("\(UUID().uuidString).part.mov")
    do { try await write(p, file: file, fps: fps, to: part, side: side, progress: progress) } catch {
      try? FileManager.default.removeItem(at: part); throw error
    }
    do { try FileManager.default.moveItem(at: part, to: out) } catch {
      try? FileManager.default.removeItem(at: part)
      if !FileManager.default.fileExists(atPath: out.path) { throw error }    // (another landed it first: that one's kept)
    }
  }

  private static func write(_ p: TimelineCut.Piece, file: URL, fps: Int, to out: URL, side: CGFloat,
                            progress: ((Double) -> Void)?) async throws {
    let asset = AVURLAsset(url: file)
    guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw RenderError("smoothed copy: no picture in \(p.clip)") }
    let (size, transform, formats) = try await track.load(.naturalSize, .preferredTransform, .formatDescriptions)
    let scale = min(1, side / max(1, max(abs(size.width), abs(size.height))))
    // (even, and never past the frame: a column left over would keep a reused buffer's old pixels)
    let w = max(2, Int(abs(size.width) * scale / 2) * 2), h = max(2, Int(abs(size.height) * scale / 2) * 2)
    // its colour as filmed, as a preview copy keeps it: HLG or PQ in ten bits
    let ext = formats.first.flatMap { CMFormatDescriptionGetExtensions($0) as? [String: Any] }
    let transfer = ext?[kCMFormatDescriptionExtension_TransferFunction as String] as? String
    let hlg = transfer == (kCVImageBufferTransferFunction_ITU_R_2100_HLG as String)
    let hdr = hlg || transfer == (kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ as String)
    // (tagged as the original is: the three together, an HDR one missing its primaries or matrix given BT.2020's)
    let primaries = ext?[kCMFormatDescriptionExtension_ColorPrimaries as String] as? String ?? (hdr ? AVVideoColorPrimaries_ITU_R_2020 : nil)
    let matrix = ext?[kCMFormatDescriptionExtension_YCbCrMatrix as String] as? String ?? (hdr ? AVVideoYCbCrMatrix_ITU_R_2020 : nil)
    let tags: (String, String, String)? = transfer.flatMap { t in primaries.flatMap { p in matrix.map { (p, t, $0) } } }
    let format = hdr ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_32BGRA
    // (an HDR clip read as Core Image reads it, in its own curve; written back in the space each frame was read in)
    let hdrSpace = CGColorSpace(name: hlg ? CGColorSpace.itur_2100_HLG : CGColorSpace.itur_2100_PQ)!

    let frames = plan(p, fps: fps), rate = Double(max(1, fps)), half = 0.5 / rate + 1e-6
    let first = frames.map(\.source).min() ?? p.a, last = frames.map(\.source).max() ?? p.b
    let reader = try AVAssetReader(asset: asset)
    // (from a little before the stretch, for the frame showing at its start, to a little after, to blend towards)
    reader.timeRange = CMTimeRange(start: CMTime(seconds: max(0, first - 0.5), preferredTimescale: 600),
                                   end: CMTime(seconds: last + 0.5, preferredTimescale: 600))
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: format])
    output.alwaysCopiesSampleData = true              // (a frame kept for a blend doesn't hold the decoder's own buffers)
    guard reader.canAdd(output) else { throw RenderError("smoothed copy: can't read \(p.clip)") }
    reader.add(output)

    let writer = try AVAssetWriter(outputURL: out, fileType: .mov)
    var compression: [String: Any] = [
      AVVideoAverageBitRateKey: 16_000_000, AVVideoMaxKeyFrameIntervalKey: 15,
      AVVideoAllowFrameReorderingKey: false, AVVideoExpectedSourceFrameRateKey: max(1, fps),
    ]
    if hdr { compression[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel as String }
    var settings: [String: Any] = [
      AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: w, AVVideoHeightKey: h, AVVideoCompressionPropertiesKey: compression,
    ]
    if let (p, t, m) = tags { settings[AVVideoColorPropertiesKey] = [AVVideoColorPrimariesKey: p, AVVideoTransferFunctionKey: t, AVVideoYCbCrMatrixKey: m] }
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
    // turned as the original is, its move scaled with it (the preview turns it by the original's turn, as a preview copy)
    input.transform = CGAffineTransform(a: transform.a, b: transform.b, c: transform.c, d: transform.d, tx: transform.tx * scale, ty: transform.ty * scale)
    input.expectsMediaDataInRealTime = false
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: format, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
    ])
    guard writer.canAdd(input) else { throw RenderError("smoothed copy: can't write \(p.clip)") }
    writer.add(input)
    guard reader.startReading() else { throw reader.error ?? RenderError("smoothed copy: reading \(p.clip) failed") }
    guard writer.startWriting() else { reader.cancelReading(); throw writer.error ?? RenderError("smoothed copy: writing failed") }
    writer.startSession(atSourceTime: .zero)

    // blends mixed in light, as the render mixes them (its working space); Better quality's frames made from the values as
    // stored (FrameBetween's way) and written as they come
    let context = CIContext(options: [.workingColorSpace: PictureColor.working, .cacheIntermediates: false])
    let plain = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .cacheIntermediates: false])
    let between = way(p) == .flow && !hdr ? FrameBetween(size: CGSize(width: w, height: h), context: plain) : nil
    let shrink = CGAffineTransform(scaleX: scale, y: scale)
    var window: [(t: Double, image: CIImage)] = []     // the footage frames read: the one showing at the time, and the next
    var ended = false, written = 0
    let bounds = CGRect(x: 0, y: 0, width: w, height: h)
    do {
      for (k, f) in frames.enumerated() {
        try Task.checkCancellation()
        while !input.isReadyForMoreMediaData {
          if writer.status == .failed { throw writer.error ?? RenderError("smoothed copy: the writer stopped") }
          try await Task.sleep(for: .milliseconds(2))
        }
        try autoreleasepool {
          // read on to the first frame past the time (half a frame past, as the render shows a frame up to half a frame
          // early), dropping those before the one showing as it goes
          while !ended, (window.last?.t ?? -.infinity) <= f.source + half {
            guard let sample = output.copyNextSampleBuffer(), let pb = CMSampleBufferGetImageBuffer(sample) else {
              if reader.status == .failed { throw reader.error ?? RenderError("smoothed copy: reading \(p.clip) stopped") }
              ended = true; break
            }
            let img = CIImage(cvPixelBuffer: pb)
            window.append((CMSampleBufferGetPresentationTimeStamp(sample).seconds, scale < 1 ? img.transformed(by: shrink) : img))
            while window.count > 2, window[1].t <= f.source + 1e-6 { window.removeFirst() }
          }
          while window.count > 1, window[1].t <= f.source + 1e-6 { window.removeFirst() }
          guard let a = window.first else { return }
          var img = a.image, raw = false
          if f.slowed, window.count > 1, a.t <= f.source + 1e-6 {
            let b = window[1], part = min(1, max(0, (f.source - a.t) / max(1e-6, b.t - a.t)))
            if part >= 0.99 { img = b.image } else if part > 0.01 {
              if let made = between?.frame(a.image, b.image, at: part, hdr: false) { img = made; raw = true } else {
                img = EditDocument.blended(a.image, b.image, part)
              }
            }
          } else if !f.slowed {
            // at 1x or faster (a curve's fast stretch): the frame showing, as the render picks it
            // (never one at or past its out point, trimmed off, as the render keeps to: Renderer.framePick's `before`)
            img = window.last(where: { $0.t <= f.source + half && $0.t < p.b - 1e-6 })?.image ?? a.image
          }
          guard let pool = adaptor.pixelBufferPool else { throw writer.error ?? RenderError("smoothed copy: no buffers") }
          var made: CVPixelBuffer?
          CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
          guard let pb = made else { throw RenderError("smoothed copy: no buffer") }
          if let (p, t, m) = tags {
            CVBufferSetAttachment(pb, kCVImageBufferColorPrimariesKey, p as CFString, .shouldPropagate)
            CVBufferSetAttachment(pb, kCVImageBufferTransferFunctionKey, t as CFString, .shouldPropagate)
            CVBufferSetAttachment(pb, kCVImageBufferYCbCrMatrixKey, m as CFString, .shouldPropagate)
          }
          if raw { plain.render(img.cropped(to: bounds), to: pb) } else {
            let space = a.image.colorSpace ?? (hdr ? hdrSpace : CGColorSpace(name: CGColorSpace.sRGB)!)
            context.render(img.cropped(to: bounds), to: pb, bounds: bounds, colorSpace: space)
          }
          guard adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(k), timescale: CMTimeScale(max(1, fps)))) else {
            throw writer.error ?? RenderError("smoothed copy: a frame wasn't written")
          }
          written += 1
        }
        progress?(Double(k + 1) / Double(frames.count))
      }
      guard written > 0 else { throw RenderError("smoothed copy: no frame of \(p.clip) to make it from") }
    } catch {
      reader.cancelReading(); writer.cancelWriting()
      throw error
    }
    reader.cancelReading()
    input.markAsFinished()
    writer.endSession(atSourceTime: CMTime(value: CMTimeValue(frames.count), timescale: CMTimeScale(max(1, fps))))
    await writer.finishWriting()
    if writer.status != .completed { throw writer.error ?? RenderError("smoothed copy: the file didn't finish") }
  }
}
