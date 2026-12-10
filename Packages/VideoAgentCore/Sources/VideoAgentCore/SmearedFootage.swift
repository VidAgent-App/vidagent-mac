// Motion blur on a sped-up piece in the editor's preview, as the saved video draws it. The saved video smears each frame
// of a sped-up piece from the footage frames it passes (MotionBlurs.accumulated, Renderer.gatherPassing). The preview
// can't: its compositor is handed one footage frame a moment, so on its own it stretches that frame's movement by the
// speed, which breaks into blocks and holes on fast frames. So, as Smooth slow-mo does (SmoothedFootage), the preview
// plays a copy made here: the piece's footage as the timeline plays it, one frame for each of the edit's frames, each
// smeared as the save smears it, from the same frames with the same movement. Only the footage and its Motion blur: no
// look, framing or effects, which the preview draws over it as over any footage, in the clip's own orientation and up to
// `side` on its long side. The preview lays it over the piece at 1x (its speed is in it) and leaves its own Motion blur
// off it.
//
// A copy is named by what it's made from (its clip and source file, stretch, speed or curve, Motion blur, the clip's
// extra rotation, the edit's frame rate, its start's phase within an edit frame and the copy's size), so a change to any
// of them wants another. Only for ordinary footage played forwards: a reversed piece (read from its reversed copy), an
// HDR clip and a slowed piece with Smooth slow-mo keep the preview's own smear. The movement it smears by must be worked
// out first, every footage frame the piece passes (`fieldTimes`, as the save asks for it): `make` throws when a frame's
// is missing rather than make a sharp copy.
import AVFoundation
import CoreImage
import CryptoKit
import Foundation
import VideoToolbox

public enum SmearedFootage {
  /// HDR footage: no copy (the preview keeps its own smear there; the editor stops asking for one).
  public struct NotForHDR: Error {}

  /// Whether piece `p` wants a copy: a video with Motion blur, faster than normal somewhere (where the save smears from
  /// the frames passed). A curve that's also slowed with Smooth slow-mo gets this one copy, its slowed frames made between
  /// the footage's as Smooth slow-mo's are (and smeared as the save smears them); a reversed piece's is made from its
  /// reversed copy, played forwards (`forward`).
  public static func wanted(_ p: TimelineCut.Piece) -> Bool {
    !p.photo && MotionBlurs.drawn(p.motionBlur) && MotionBlurs.fast(rate: p.speed, curve: p.curve)
  }

  /// A reversed piece as the same piece played forwards through its reversed copy (ReversedFootage.Copy: the copy's
  /// second `copy.time(s)` shows footage second s), which is how the save reads it and where its movement is kept: the
  /// copy's frame at each moment is the one the reversed piece shows then. A piece played forwards as it is.
  public static func forward(_ p: TimelineCut.Piece, copy: ReversedFootage.Copy?) -> TimelineCut.Piece {
    guard p.reversed, let copy else { return p }
    var q = p
    q.a = copy.time(p.b); q.b = copy.time(p.a); q.reversed = false
    return q
  }

  /// How far into a piece or overlay starting at timeline second `start` the edit's first frame on it falls, in
  /// `0 ..< 1 / fps` (0 when it starts on one of the edit's frames).
  public static func phase(from start: Double, fps: Int) -> Double {
    let rate = Double(max(1, fps))
    let first = (start * rate - 1e-7).rounded(.up) / rate
    let p = first - start
    return p < 1e-7 ? 0 : p
  }

  /// Clamps `phase` to `0 ..< 1 / fps`, snapping tiny values to 0.
  private static func clampedPhase(_ phase: Double, fps: Int) -> Double {
    let step = 1 / Double(max(1, fps))
    return phase < 1e-7 ? 0 : min(phase, step)
  }

  /// The frames a copy is made of: for each edit frame falling inside the piece (`t = phase + k / fps`, seconds into
  /// the piece on the timeline), the footage second it shows, whether the piece is slowed there, and its presentation
  /// time `at` in the copy. Frame 0 starts at 0 and each later frame starts halfway between the edit frames it bridges
  /// (`phase + (k - 0.5) / fps`), so a read at `t` (even quantized to 1/600 s in a preview composition or player) lands
  /// in the middle of frame `k`'s window instead of on a frame edge.
  public static func plan(_ p: TimelineCut.Piece, fps: Int, phase: Double = 0) -> [(t: Double, source: Double, slowed: Bool, at: Double)] {
    let rate = Double(max(1, fps)), offset = clampedPhase(phase, fps: fps)
    let count = max(1, Int(((p.length - offset) * rate - 1e-6).rounded(.up)))
    return (0..<count).map { k in
      let t = min(offset + Double(k) / rate, p.length), s = p.source(at: t)
      let at = k == 0 ? 0 : offset + (Double(k) - 0.5) / rate
      return (t, s, p.speed(atSource: s) < 1 - 1e-9, at)
    }
  }

  /// A copy's file name (without its extension).
  public static func name(_ p: TimelineCut.Piece, source: String, rotate: Int, fps: Int, phase: Double = 0,
                          continuesAtEnd: Bool = false, side: CGFloat = defaultSide) -> String {
    let coder = JSONEncoder(); coder.outputFormatting = [.sortedKeys]
    let curve = p.curve.flatMap { try? coder.encode($0) }.map { String(decoding: $0, as: UTF8.self) } ?? "-"
    let blur = p.motionBlur.flatMap { try? coder.encode($0) }.map { String(decoding: $0, as: UTF8.self) } ?? "-"
    // (and the version of the movement it's smeared by, and of this smear: either changed wants another)
    // (and how its slowed frames are made, Smooth slow-mo's way: they're in it too)
    // (and its start's phase within an edit frame, in 60,000ths of a second so the same alignment shares a copy)
    // (and whether the next piece continues the same forward footage at a split, where the frame at `b` isn't trimmed off)
    let way = SmoothedFootage.way(p)?.rawValue ?? "-"
    let phaseTicks = Int((clampedPhase(phase, fps: fps) * 60_000).rounded())
    let cont = continuesAtEnd ? "|cont" : ""
    let made = "smear|\(p.clip)|\(source)|\(p.a)|\(p.b)|\(p.speed)|\(curve)|\(blur)|\(way)|\(rotate)|\(fps)|\(phaseTicks)\(cont)|\(Int(side))|m\(MotionFields.version)|v3"
    return SHA256.hash(data: Data(made.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
  }

  /// The copy's long side: the preview draws at half the edit's size, and a smear keeps little detail past that.
  public static let defaultSide: CGFloat = 1280

  /// The footage seconds whose movement a copy of `p` needs (as the save asks for them, Renderer.prepareMotionBlur):
  /// for each of the edit's frames, the frame showing and every footage frame it passes.
  public static func fieldTimes(_ p: TimelineCut.Piece, fps: Int, phase: Double = 0, continuesAtEnd: Bool = false) -> [Double] {
    guard let mb = p.motionBlur else { return [] }
    let half = 0.5 / Double(max(1, fps))
    var times: [Double] = []
    for f in plan(p, fps: fps, phase: phase) {
      times.append(f.source)
      let shownLimit = f.source + half + Renderer.tieBreak
      times.append(continuesAtEnd ? shownLimit : min(shownLimit, p.b - 1e-4))
      times += MotionBlurs.passingFieldTimes(at: f.source, rate: p.speed(atSource: f.source), blur: mb)
    }
    return times
  }

  /// Writes piece `p`'s copy from its clip's `file` (with the edit's extra rotation `rotate`) to `out` (a .mov), at the
  /// edit's `fps`, saying how far it's got (0…1). Written under another name and moved to `out` once whole.
  public static func make(_ p: TimelineCut.Piece, file: URL, rotate: Int, fps: Int, phase: Double = 0,
                          continuesAtEnd: Bool = false, to out: URL, side: CGFloat = defaultSide,
                          progress: ((Double) -> Void)? = nil) async throws {
    let part = out.deletingPathExtension().appendingPathExtension("\(UUID().uuidString).part.mov")
    do {
      try await write(p, file: file, rotate: rotate, fps: fps, phase: phase, continuesAtEnd: continuesAtEnd,
                      to: part, side: side, progress: progress)
    } catch {
      try? FileManager.default.removeItem(at: part); throw error
    }
    do { try FileManager.default.moveItem(at: part, to: out) } catch {
      try? FileManager.default.removeItem(at: part)
      if !FileManager.default.fileExists(atPath: out.path) { throw error }
    }
  }

  /// The Core Image transform from a frame as stored (`size`, y up) to it upright (its own orientation `xf`, then the
  /// edit's extra rotation), and its upright size: the preview's own (TimelinePreview.upright, y down) in y up.
  static func upright(size: CGSize, transform xf: CGAffineTransform, rotate: Int) -> (CGAffineTransform, CGSize) {
    let t = xf.concatenating(CGAffineTransform(rotationAngle: CGFloat(rotate) * .pi / 180))
    let r = CGRect(origin: .zero, size: size).applying(t)
    let down = t.concatenating(CGAffineTransform(translationX: -r.minX, y: -r.minY)), up = CGSize(width: abs(r.width), height: abs(r.height))
    let flip = { (h: CGFloat) in CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: h) }
    var m = flip(size.height).concatenating(down).concatenating(flip(up.height))
    // (whole pixels: a quarter turn's sines and cosines leave hairs that would resample every frame)
    m = CGAffineTransform(a: m.a.rounded(), b: m.b.rounded(), c: m.c.rounded(), d: m.d.rounded(), tx: m.tx.rounded(), ty: m.ty.rounded())
    return (m, CGSize(width: up.width.rounded(), height: up.height.rounded()))
  }

  private static func write(_ p: TimelineCut.Piece, file: URL, rotate: Int, fps: Int, phase: Double, continuesAtEnd: Bool,
                            to out: URL, side: CGFloat, progress: ((Double) -> Void)?) async throws {
    guard let mb = p.motionBlur else { throw RenderError("smeared copy: no Motion blur on \(p.clip)") }
    let asset = AVURLAsset(url: file)
    guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw RenderError("smeared copy: no picture in \(p.clip)") }
    let (size, transform, formats, rate) = try await track.load(.naturalSize, .preferredTransform, .formatDescriptions, .nominalFrameRate)
    let ext = formats.first.flatMap { CMFormatDescriptionGetExtensions($0) as? [String: Any] }
    let transfer = ext?[kCMFormatDescriptionExtension_TransferFunction as String] as? String
    if transfer == (kCVImageBufferTransferFunction_ITU_R_2100_HLG as String) || transfer == (kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ as String) {
      throw NotForHDR()
    }
    let scale = min(1, side / max(1, max(abs(size.width), abs(size.height))))
    let w = max(2, Int(abs(size.width) * scale / 2) * 2), h = max(2, Int(abs(size.height) * scale / 2) * 2)
    let stored = CGRect(x: 0, y: 0, width: w, height: h)
    let (up, upSize) = upright(size: CGSize(width: w, height: h), transform: transform, rotate: rotate)
    let down = up.inverted(), upBounds = CGRect(origin: .zero, size: upSize)
    let editFps = Double(max(1, fps)), stated = rate > 1 ? 1 / Double(rate) : 1.0 / 30, half = 0.5 / editFps
    // (same tie-break rule as Renderer and ChunkedRender: 30 fps footage at 30 fps uses 0)
    let tie = editFps == 30 && (29...31).contains(Double(rate)) ? 0 : Renderer.tieBreak
    let frames = plan(p, fps: fps, phase: phase)

    let first = frames.map(\.source).min() ?? p.a, last = frames.map(\.source).max() ?? p.b
    let reader = try AVAssetReader(asset: asset)
    // (from before the stretch, for the frames the first smear reaches back to, to past it)
    reader.timeRange = CMTimeRange(start: CMTime(seconds: max(0, first - 0.8), preferredTimescale: 600), end: CMTime(seconds: last + 0.8, preferredTimescale: 600))
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    output.alwaysCopiesSampleData = false              // (each frame is drawn small into a buffer of ours straight away)
    guard reader.canAdd(output) else { throw RenderError("smeared copy: can't read \(p.clip)") }
    reader.add(output)

    let writer = try AVAssetWriter(outputURL: out, fileType: .mov)
    let settings: [String: Any] = [
      AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: w, AVVideoHeightKey: h,
      AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 12_000_000, AVVideoMaxKeyFrameIntervalKey: 15,
                                        AVVideoAllowFrameReorderingKey: false, AVVideoExpectedSourceFrameRateKey: max(1, fps)] as [String: Any],
      AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                  AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
    ]
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
    // turned as the original is (the preview turns it by the original's turn, as a preview copy)
    input.transform = CGAffineTransform(a: transform.a, b: transform.b, c: transform.c, d: transform.d, tx: transform.tx * scale, ty: transform.ty * scale)
    input.mediaTimeScale = 60_000
    input.expectsMediaDataInRealTime = false
    let bgra: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w,
                               kCVPixelBufferHeightKey as String: h, kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]]
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: bgra)
    guard writer.canAdd(input) else { throw RenderError("smeared copy: can't write \(p.clip)") }
    writer.add(input)
    // the footage frames kept, upright and small, in buffers of our own (a 4K frame each would be 33 MB)
    var poolOut: CVPixelBufferPool?
    CVPixelBufferPoolCreate(nil, nil, [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: Int(upSize.width),
                                       kCVPixelBufferHeightKey as String: Int(upSize.height), kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]] as CFDictionary, &poolOut)
    guard let pool = poolOut else { throw RenderError("smeared copy: no buffers") }
    guard reader.startReading() else { throw reader.error ?? RenderError("smeared copy: reading \(p.clip) failed") }
    guard writer.startWriting() else { reader.cancelReading(); throw writer.error ?? RenderError("smeared copy: writing failed") }
    writer.startSession(atSourceTime: .zero)

    let context = CIContext(options: [.workingColorSpace: PictureColor.working, .cacheIntermediates: false])
    // a slowed stretch's frames made between the footage's as the save makes them (Smooth slow-mo, or Optical flow):
    // following the motion where the device can (Better quality), blended otherwise
    let way = SmoothedFootage.way(p)
    let between = way == .flow ? FrameBetween(size: upSize, context: context) : nil
    let space = PictureColor.delivery
    func tagged(_ pb: CVPixelBuffer) {
      CVBufferSetAttachment(pb, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
      CVBufferSetAttachment(pb, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
      CVBufferSetAttachment(pb, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
    }
    let shrink = CGAffineTransform(scaleX: scale, y: scale)
    var kept: [(t: Double, image: CIImage)] = []        // read so far and still in reach, oldest first
    var ended = false, written = 0, lastRead = -Double.infinity
    var gaps: [Double] = []                            // the last few gaps between footage frames read, every one
    // read on to the first footage frame past `s`, keeping only those at or after `from` (the earliest any smear still to
    // be made can reach back to: at 10x on 240 fps footage 80 frames pass between two frames of the video, and kept
    // they'd be hundreds of megabytes)
    func readPast(_ s: Double, keeping from: Double) throws {
      while !ended, lastRead <= s {
        guard let sample = output.copyNextSampleBuffer(), let pb = CMSampleBufferGetImageBuffer(sample) else {
          if reader.status == .failed { throw reader.error ?? RenderError("smeared copy: reading \(p.clip) stopped") }
          ended = true; return
        }
        let t = CMSampleBufferGetPresentationTimeStamp(sample).seconds
        if lastRead.isFinite, t > lastRead { gaps.append(t - lastRead); if gaps.count > 6 { gaps.removeFirst() } }
        lastRead = t
        guard t >= from || t > s else { continue }        // (the first past `s` is always kept: it may be the frame showing)
        SRGBVideo.asCoded(pb)                     // (an sRGB-tagged clip's frame taken as coded, as the save reads it)
        var mine: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &mine)
        guard let mine else { throw RenderError("smeared copy: no buffer") }
        tagged(mine)
        let img = CIImage(cvPixelBuffer: pb)
        context.render((scale < 1 ? img.transformed(by: shrink) : img).cropped(to: stored).transformed(by: up).cropped(to: upBounds), to: mine,
                       bounds: upBounds, colorSpace: space)
        kept.append((t, CIImage(cvPixelBuffer: mine)))
      }
    }
    do {
      for (k, f) in frames.enumerated() {
        try Task.checkCancellation()
        while !input.isReadyForMoreMediaData {
          if writer.status == .failed { throw writer.error ?? RenderError("smeared copy: the writer stopped") }
          try await Task.sleep(for: .milliseconds(2))
        }
        try autoreleasepool {
          // the frame showing, as the save picks it: up to half a frame of the video on, never at or past the out point;
          // read keeping what its smear can reach back to (it shows at least a footage frame before s + half, and reaches
          // back at most its reach either way, never more than 10 frames, and half a frame more)
          let speed = p.speed(atSource: f.source)
          // (by the widest of the last few gaps read: in a file whose time unit doesn't divide its frame rate, 240 fps in
          // 1/600 s, the gaps go 2, 3, 2, 3 units, and the smear's window, measured on the frame showing's own gap, can
          // reach a step and a half further back than one narrow gap said: its oldest frames were read past, not kept)
          // (half as much again, so one dropped frame doesn't cut the smear short; never wider than the widest step that
          // still has a smear, speed / fps / 2: a hole in the timestamps, a screen recording's, would keep every frame read)
          let gap = max(1e-4, min(1.5 * (gaps.max() ?? stated), speed > 1 ? speed / editFps / 2 : .infinity))
          let back = speed > 1 ? min(10, max(1, speed / editFps / gap / 2)) + 1.5 : 1.5
          // (and a slowed frame's two either side of its time: on high-frame-rate footage the frame showing is several
          // footage frames past it)
          try readPast(f.source + half + tie, keeping: min(f.source - 2 * gap, f.source + half - (back + 1) * gap))
          // At a continuous split (`continuesAtEnd`, matching `Renderer.framePick` where `before == nil`), the frame at
          // `p.b` wasn't trimmed off and may show on the piece's last frame; at a cut it stays strictly before `p.b`.
          guard let at = kept.lastIndex(where: { $0.t <= f.source + half + tie && (continuesAtEnd || $0.t < p.b - 1e-6) })
                  ?? (kept.isEmpty ? nil : 0) else { return }
          let shown = kept[at]
          // (the footage's step there: to the frame after the one showing, or from the one before, as the save's reader has it)
          let step = at + 1 < kept.count ? kept[at + 1].t - shown.t : at > 0 ? shown.t - kept[at - 1].t : stated
          let window = speed > 1 && step > 0 ? Renderer.passingWindow(rate: speed, fps: editFps, step: step, shown: shown.t, blur: mb, ends: [p.a, p.b], before: nil) : nil
          if let window { try readPast(window.last, keeping: window.first) }
          guard let field = MotionFields.field(file, rotate: rotate, at: shown.t + 1e-4) else {
            throw RenderError("smeared copy: the movement of \(p.clip) at \(shown.t) isn't worked out")
          }
          var base = shown.image
          if speed < 1 - 1e-9, way != nil, let a = kept.last(where: { $0.t <= f.source + 1e-6 }), let b = kept.first(where: { $0.t > f.source + 1e-6 }), b.t > a.t {
            // slowed with its frames made: the frame between the two either side of its time, as the save (Renderer.smoothing)
            let w = min(1, max(0, (f.source - a.t) / (b.t - a.t)))
            base = w <= 0.01 ? a.image : w >= 0.99 ? b.image : (between?.frame(a.image, b.image, at: w) ?? EditDocument.blended(a.image, b.image, w))
          }
          var img = MotionBlurs.applied(base, mb, field: field, rate: speed)
          if let window {
            let passed = kept.filter { $0.t >= window.first && $0.t <= window.last }
              .map { (image: $0.image, field: MotionFields.field(file, rotate: rotate, at: $0.t + 1e-4), offset: ($0.t - shown.t) / step) }
            if passed.count >= 2, let made = MotionBlurs.accumulated(passed, mb, passed: window.passed) { img = made }
            kept.removeAll { $0.t < min(window.first, f.source) - 2 * step }
          } else {
            kept.removeAll { $0.t < min(shown.t, f.source) - 2 * step }
          }
          guard let outPool = adaptor.pixelBufferPool else { throw writer.error ?? RenderError("smeared copy: no buffers") }
          var made: CVPixelBuffer?
          CVPixelBufferPoolCreatePixelBuffer(nil, outPool, &made)
          guard let pb = made else { throw RenderError("smeared copy: no buffer") }
          tagged(pb)
          context.render(img.cropped(to: upBounds).transformed(by: down).cropped(to: stored), to: pb, bounds: stored, colorSpace: space)
          guard adaptor.append(pb, withPresentationTime: CMTime(seconds: f.at, preferredTimescale: 60_000)) else {
            throw writer.error ?? RenderError("smeared copy: a frame wasn't written")
          }
          written += 1
        }
        progress?(Double(k + 1) / Double(frames.count))
      }
      guard written > 0 else { throw RenderError("smeared copy: no frame of \(p.clip) to make it from") }
    } catch {
      reader.cancelReading(); writer.cancelWriting()
      throw error
    }
    reader.cancelReading()
    input.markAsFinished()
    let end = max(p.length, (frames.last?.at ?? 0) + 1 / editFps)
    writer.endSession(atSourceTime: CMTime(seconds: end, preferredTimescale: 60_000))
    await writer.finishWriting()
    if writer.status != .completed { throw writer.error ?? RenderError("smeared copy: the file didn't finish") }
  }
}
