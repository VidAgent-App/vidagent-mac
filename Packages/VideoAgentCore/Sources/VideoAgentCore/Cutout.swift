// Remove BG on a piece (the timeline editor): masks made once per clip range, ahead of the render, so every frame is cut
// out the same way and the edge doesn't flicker. A mask is white where the picture stays. Auto: Apple's foreground
// cut-out (VNGenerateForegroundInstanceMaskRequest: whatever stands out in front, the person with the microphone they
// hold), each frame averaged with the ones either side (1-2-1) where the picture holds still. HD: a cut-out video's
// alpha (HEVC with alpha) in place of Apple's, smoothed the same way. Person only (either): that mask times
// Vision's person mask, the person mask held steady over half a second (the median of 15 frames, then the mean of 5), so
// a microphone or a desk in front goes too. On a 5-second talking head the flicker measure (how far each mask sits from
// the mean of its neighbours) was 11 for Auto, 8 for Person only, against 257 for the person mask drawn per frame. Masks
// are kept in the project (cutouts/<clip>/<kind>_<from ms>_<to ms>.vamask) and reach the renderer through `media` as
// "cutout:<clip>:<kind>:<name>" (Renderer.cutoutMask).
import Foundation
import Accelerate
import AVFoundation
import CoreImage
import Compression
import Vision

public enum Cutout {
  /// The mask kinds: "auto", "auto-person", "hd", "hd-person".
  public static func kind(hd: Bool, person: Bool) -> String { (hd ? "hd" : "auto") + (person ? "-person" : "") }
  public static func kind(_ look: EditDocument.ClipBackground) -> String {
    isCustom(look) ? custom : kind(hd: look.cutout == "hd", person: look.subject == "person")
  }

  /// Custom removal alone: started without Auto, it keeps nothing but what Brush and Quick brush paint (and Erase and
  /// Quick erase take back), the rest taken away. No cut-out is made for it.
  public static let custom = "custom"
  /// Whether a Remove BG is Custom removal alone.
  public static func isCustom(_ look: EditDocument.ClipBackground?) -> Bool { look?.cutout == custom }
  /// Custom removal alone's mask over `frame` at source second t: nothing kept, each stroke painted on it in order, moved
  /// by its track (`brushed`). Nil, nothing cut out, while no stroke keeps anything (before the first, or after Reset):
  /// the picture shows whole until something's brushed.
  public static func customMask(_ look: EditDocument.ClipBackground, frame e: CGRect, at t: Double, track: (String) -> StrokeTrack?) -> CIImage? {
    guard look.strokes?.contains(where: { $0.erase != true }) == true, e.width > 0, e.height > 0, e.width.isFinite, e.height.isFinite else { return nil }
    return brushed(CIImage(color: .black).cropped(to: e), strokes: look.strokes, at: t, track: track)
  }
  /// The frame the preview draws Custom removal alone's mask on (and a photo's strokes where Auto found nothing), for a
  /// picture `aspect` (height over width) tall: `side` on its long side, as Auto removal's masks are made, so a snapped
  /// outline's edge (drawn at the frame's size, `strokeShape`) stays sharp stretched over the picture on the screen. The
  /// render's is the frame's own.
  public static func previewFrame(aspect: Double) -> CGRect {
    let a = aspect > 0 && aspect.isFinite ? aspect : 1
    let w = a > 1 ? side / a : side, h = a > 1 ? side : side * a
    return CGRect(x: 0, y: 0, width: max(1, w.rounded()), height: max(1, h.rounded()))
  }
  /// How many rows and columns in from each edge Vision's masks fade (its own mask, smaller than the frame, scaled up
  /// against nothing past the edge): the foreground mask under a person reaching the frame's foot reads
  /// 254 252 245 223 201 137 on its last six rows at 720 × 1280 (4 at 540 × 960, 3 at 360 × 640), so a cut-out would keep
  /// that much less of its last rows: a see-through line along the bottom, the picture under an overlay showing through,
  /// in the preview and the saved video alike.
  public static func edgeFade(w: Int, h: Int) -> Int { max(2, Int((Double(max(w, h)) * 0.006).rounded(.up)) + 1) }

  /// Below this (of 255) a pixel near an edge is taken as taken away, not faded, and isn't held: Vision's fade keeps more
  /// than half on the edge itself (137 at its lowest, measured), while the room above a head that stops a few rows short
  /// of the top reads nothing there and must stay taken away.
  static let holdFrom: UInt8 = 64

  /// A Vision mask (w × h bytes, rows top first) with its edges held: each of the `edgeFade` rows and columns along an
  /// edge that's kept at all (`holdFrom`) raised to the value just inside the fade, where that's higher.
  public static func holdEdges(_ m: inout [UInt8], w: Int, h: Int) {
    let k = edgeFade(w: w, h: h)
    guard m.count == w * h, w > 2 * k + 1, h > 2 * k + 1 else { return }
    func hold(_ i: Int, _ inner: UInt8) { if m[i] >= holdFrom { m[i] = max(m[i], inner) } }
    for x in 0..<w {
      let top = m[k * w + x], bottom = m[(h - 1 - k) * w + x]
      for r in 0..<k { hold(r * w + x, top); hold((h - 1 - r) * w + x, bottom) }
    }
    for y in 0..<h {
      let left = m[y * w + k], right = m[y * w + w - 1 - k]
      for c in 0..<k { hold(y * w + c, left); hold(y * w + w - 1 - c, right) }
    }
  }

  /// The same for a mask as an image (the render's own cut-out of a frame, when it has none made ahead).
  public static func holdingEdges(_ mask: CIImage) -> CIImage {
    let e = mask.extent
    guard !e.isInfinite, e.width > 0, e.height > 0 else { return mask }
    let k = CGFloat(edgeFade(w: Int(e.width.rounded()), h: Int(e.height.rounded())))
    guard e.width > 2 * k + 1, e.height > 2 * k + 1 else { return mask }
    let inner = mask.cropped(to: e.insetBy(dx: k, dy: k)).clampedToExtent().cropped(to: e)
    // (only where it's kept at all, holdFrom: 1 from there, 0 below)
    let from = CGFloat(holdFrom) / 255
    let kept = mask.applyingFilter("CIColorMatrix", parameters: [
      "inputRVector": CIVector(x: 1000, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 1000, y: 0, z: 0, w: 0),
      "inputBVector": CIVector(x: 1000, y: 0, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
      "inputBiasVector": CIVector(x: -1000 * from + 0.5, y: -1000 * from + 0.5, z: -1000 * from + 0.5, w: 0)]).applyingFilter("CIColorClamp")
    let held = inner.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: kept])
    return held.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: mask]).cropped(to: e)
  }

  /// The media key a mask file goes by.
  public static func mediaKey(clip: String, kind: String, name: String) -> String { "cutout:\(clip):\(kind):\(name)" }
  /// The longest side a mask is made at.
  public static let side = 1280.0
  /// Person only: the person mask's long side, and where it starts and stops keeping (0…1).
  static let personSide = 256.0, personFrom: Float = 0.6, personTo: Float = 0.85
  /// Person only: frames either side for the median, then for the mean.
  static let medianReach = 7, meanReach = 2
}


extension Cutout {
  /// Expand at 100 (or -100) moves the edge this share of the mask's long side out (or in); Feather at 100 blurs the edge
  /// by this share (the blur's sigma). Shares, so the preview's mask (up to 1280 px) and the render's (the frame's size)
  /// move and soften the edge by the same part of the picture.
  public static let expandReach = 0.02, featherReach = 0.012

  /// Whether a Remove BG changes its mask after it's made: Feather, Expand or Invert off their defaults. Custom removal alone
  /// has none (they're Auto removal's).
  public static func refines(_ look: EditDocument.ClipBackground?) -> Bool {
    guard let look, !isCustom(look) else { return false }
    return (look.feather ?? 0) > 0 || (look.expand ?? 0) != 0 || look.invert == true
  }

  /// Auto removal's Feather, Expand and Invert on a mask that's been made: grown or shrunk first (the brightest or
  /// darkest within a circle), then its edge softened (a blur), then turned inside out (1 − mask), so Invert keeps the
  /// background and takes the person away. The mask itself is never made again: at the defaults it's returned as it is,
  /// at no cost. Past the frame's edge the mask goes on as it is at the edge, so a person reaching the foot of the frame
  /// isn't shrunk or softened away from it. Done at no more than `side` on its long side (a 4K frame's mask is shrunk for
  /// it, then stretched back), so the cost doesn't grow with the frame. The preview and the render both call this between
  /// the mask and the brush (strokes paint over the refined mask).
  public static func refined(_ mask: CIImage, _ look: EditDocument.ClipBackground?) -> CIImage {
    guard refines(look), let look else { return mask }
    let e = mask.extent
    guard e.width > 0, e.height > 0, e.width.isFinite, e.height.isFinite else { return mask }
    let long = Double(max(e.width, e.height)), k = min(1, side / long), work = long * k
    var m = mask.composited(over: CIImage(color: .black).cropped(to: e))
      .transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY).concatenating(CGAffineTransform(scaleX: k, y: k)))
    let we = m.extent
    let expand = max(-100, min(100, look.expand ?? 0)), feather = max(0, min(100, look.feather ?? 0))
    // (under half a pixel the morphology filters change nothing: Expand ±1 on a 1280 mask, a quarter pixel, is as made)
    let r = abs(expand) / 100 * expandReach * work
    if r >= 0.5 {
      m = m.clampedToExtent().applyingFilter(expand > 0 ? "CIMorphologyMaximum" : "CIMorphologyMinimum", parameters: [kCIInputRadiusKey: r]).cropped(to: we)
    }
    let sigma = feather / 100 * featherReach * work
    if sigma > 0 {
      m = m.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: sigma]).cropped(to: we)
    }
    if look.invert == true { m = m.applyingFilter("CIColorInvert") }
    return m.transformed(by: CGAffineTransform(scaleX: 1 / k, y: 1 / k).concatenating(CGAffineTransform(translationX: e.minX, y: e.minY))).cropped(to: e)
  }
}

// MARK: - the file

/// Quality / speed preset for local on-device Remove BG (`CutoutMaker`).
public enum CutoutQuality: String, Sendable, CaseIterable {
  /// Fastest on-device person removal (`VNGeneratePersonSegmentationRequest`, 512px, capped at 30fps).
  case fast
  /// Balanced default removal (tracked EdgeTAM + EdgeMatte when downloaded, falling back to
  /// `VNGenerateForegroundInstanceMaskRequest`, 720px, capped at 30fps; keeps held objects like microphones).
  case balanced
  /// Maximum-detail removal (tracked EdgeTAM + EdgeMatte when downloaded, falling back to 1280px
  /// `VNGenerateForegroundInstanceMaskRequest`, capped at 30fps).
  case highQuality

  public var longSide: Double {
    switch self {
    case .fast: return 512.0
    case .balanced: return 720.0
    case .highQuality: return Cutout.side
    }
  }

  public var maxFPS: Double { 30.0 }
  public var maxInFlight: Int { self == .fast ? 2 : 6 }
  public var usesFastPerson: Bool { self == .fast }
}

/// A mask file: each frame's mask (8-bit grey, rows top first) compressed with LZFSE, then an index (JSON: size and
/// each frame's source time, offset and length) and the index's offset as the last 8 bytes.
public final class MaskFile {
  public struct Index: Codable, Sendable {
    public var w: Int, h: Int
    public var times: [Double]
    var offsets: [Int], lengths: [Int]
  }
  public let index: Index
  private let data: Data
  private var last: (i: Int, image: CIImage)?

  private init(data: Data, index: Index) {
    self.data = data
    self.index = index
  }

  /// Lightweight per-worker view sharing the immutable memory-mapped data and decoded index without re-parsing JSON.
  func sharedCopy() -> MaskFile {
    MaskFile(data: data, index: index)
  }

  public init(_ url: URL) throws {
    data = try Data(contentsOf: url, options: .alwaysMapped)
    guard data.count > 16 else { throw RenderError("empty mask file") }
    let rawOffset = data.suffix(8).withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(as: UInt64.self)) }
    guard let at = Int(exactly: rawOffset), at >= 0, at < data.count - 8 else { throw RenderError("broken mask file") }
    index = try JSONDecoder().decode(Index.self, from: data[at..<(data.count - 8)])
    guard index.times.count == index.offsets.count, index.times.count == index.lengths.count, index.w > 0, index.h > 0 else { throw RenderError("broken mask file") }
  }

  /// Opens an in-progress `.vamask` file using a live index snapshot of frames already flushed to disk so the preview
  /// shows progressive cutouts immediately while background processing continues.
  public init(partialURL url: URL, index: Index) throws {
    let raw = try Data(contentsOf: url, options: .mappedIfSafe)
    guard !index.times.isEmpty,
          index.times.count == index.offsets.count,
          index.times.count == index.lengths.count,
          index.w > 0, index.h > 0 else {
      throw RenderError("empty partial mask")
    }
    let lastEnd = (index.offsets.last ?? 0) + (index.lengths.last ?? 0)
    guard lastEnd > 0, lastEnd <= raw.count else { throw RenderError("partial mask incomplete") }
    self.data = raw
    self.index = index
  }

  public var from: Double { index.times.first ?? 0 }
  public var to: Double { index.times.last ?? 0 }
  /// Whether source time t is in it (with half a frame either end).
  public func covers(_ t: Double) -> Bool {
    guard index.times.count > 1 else { return index.times.first.map { abs($0 - t) < 0.02 } ?? false }
    let half = (to - from) / Double(index.times.count - 1) / 2
    return t >= from - half && t <= to + half
  }

  /// The frame nearest source time t.
  public func nearest(_ t: Double) -> Int {
    let ts = index.times
    var lo = 0, hi = ts.count - 1
    while lo < hi { let mid = (lo + hi) / 2; if ts[mid] < t { lo = mid + 1 } else { hi = mid } }
    return lo > 0 && abs(ts[lo - 1] - t) <= abs(ts[lo] - t) ? lo - 1 : lo
  }

  /// Frame i's mask, its rows top first, w × h bytes.
  public func bytes(_ i: Int) -> [UInt8]? {
    guard index.offsets.indices.contains(i) else { return nil }
    let n = index.w * index.h, o = index.offsets[i], l = index.lengths[i]
    guard o >= 0, l > 0, o + l <= data.count else { return nil }
    var out = [UInt8](repeating: 0, count: n)
    let done = data[o..<(o + l)].withUnsafeBytes { src in
      out.withUnsafeMutableBytes { dst in
        compression_decode_buffer(dst.baseAddress!.assumingMemoryBound(to: UInt8.self), n,
                                  src.baseAddress!.assumingMemoryBound(to: UInt8.self), l, nil, COMPRESSION_LZFSE)
      }
    }
    return done == n ? out : nil
  }

  /// The frame showing at source time t on a reversed piece (Reverse): the one ending there, the last starting before it.
  public func ending(_ t: Double) -> Int {
    let ts = index.times
    var lo = 0, hi = ts.count
    while lo < hi { let mid = (lo + hi) / 2; if ts[mid] < t - 1e-4 { lo = mid + 1 } else { hi = mid } }
    return max(0, lo - 1)
  }

  /// The mask at source time t as an image the mask's size (y up, origin 0), nil past its ends. `backwards`: the piece
  /// plays reversed, so the frame showing at t is the one ending there (as Stabilize and Remove flickers look it up).
  public func image(at t: Double, backwards: Bool = false) -> CIImage? {
    guard covers(t) else { return nil }
    let i = backwards ? ending(t) : nearest(t)
    if let last, last.i == i { return last.image }
    guard index.offsets.indices.contains(i) else { return nil }
    let n = index.w * index.h, o = index.offsets[i], l = index.lengths[i]
    guard n > 0, o >= 0, l > 0, o + l <= data.count else { return nil }
    // Decompress directly into an uninitialized heap buffer owned by Data (avoids zero-fill + double-copy of [UInt8]).
    let raw = UnsafeMutablePointer<UInt8>.allocate(capacity: n)
    let done = data[o..<(o + l)].withUnsafeBytes { src in
      compression_decode_buffer(raw, n, src.baseAddress!.assumingMemoryBound(to: UInt8.self), l, nil, COMPRESSION_LZFSE)
    }
    guard done == n else { raw.deallocate(); return nil }
    let bitmap = Data(bytesNoCopy: raw, count: n, deallocator: .custom { ptr, _ in ptr.deallocate() })
    let img = CIImage(bitmapData: bitmap, bytesPerRow: index.w, size: CGSize(width: index.w, height: index.h), format: .L8, colorSpace: nil)
    last = (i, img)
    return img
  }

  /// The share of frame i that's kept (0…1, its mask's mean), worked out once: an effect that follows the person takes
  /// next to nothing kept as no one there (VideoEffectsPerson.swift).
  public func share(_ i: Int) -> Double? {
    if let s = sharesLock.withLock({ shares[i] }) { return s }
    guard let b = bytes(i), !b.isEmpty else { return nil }
    let s = Double(vDSP.mean(vDSP.integerToFloatingPoint(b, floatingPointType: Float.self))) / 255
    sharesLock.withLock { shares[i] = s }
    return s
  }
  private var shares: [Int: Double] = [:]
  private let sharesLock = NSLock()           // (the preview's drawer is asked from more than one thread)

  /// Writes masks one frame at a time; `finish` adds the index.
  public final class Writer {
    let handle: FileHandle
    let url: URL
    var index: Index
    var at = 0
    public init(_ url: URL, w: Int, h: Int) throws {
      self.url = url
      try? FileManager.default.removeItem(at: url)
      guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw RenderError("couldn't write \(url.lastPathComponent)") }
      handle = try FileHandle(forWritingTo: url)
      index = Index(w: w, h: h, times: [], offsets: [], lengths: [])
    }
    public func add(_ mask: [UInt8], time: Double) throws {
      let n = index.w * index.h
      precondition(mask.count == n)
      var out = [UInt8](repeating: 0, count: n + 4096)
      let l = mask.withUnsafeBytes { src in
        out.withUnsafeMutableBytes { dst in
          compression_encode_buffer(dst.baseAddress!.assumingMemoryBound(to: UInt8.self), n + 4096,
                                    src.baseAddress!.assumingMemoryBound(to: UInt8.self), n, nil, COMPRESSION_LZFSE)
        }
      }
      guard l > 0 else { throw RenderError("couldn't compress a mask") }
      try handle.write(contentsOf: Data(out.prefix(l)))
      index.times.append((time * 100000).rounded() / 100000); index.offsets.append(at); index.lengths.append(l)
      at += l
    }
    /// Appends a pre-compressed LZFSE mask frame directly to disk.
    public func addCompressed(_ compressed: Data, time: Double) throws {
      guard !compressed.isEmpty else { throw RenderError("couldn't compress a mask") }
      try handle.write(contentsOf: compressed)
      index.times.append((time * 100000).rounded() / 100000); index.offsets.append(at); index.lengths.append(compressed.count)
      at += compressed.count
    }
    public func finish() throws {
      let json = try JSONEncoder().encode(index)
      try handle.write(contentsOf: json)
      var o = UInt64(at).littleEndian
      try handle.write(contentsOf: Data(bytes: &o, count: 8))
      try handle.close()
    }
    /// Flushes already-written frame bytes to disk and returns an immutable index snapshot for live progressive preview.
    public func flushSnapshot() -> MaskFile.Index? {
      guard !index.times.isEmpty else { return nil }
      try? handle.synchronize()
      return index
    }
    public func cancel() { try? handle.close(); try? FileManager.default.removeItem(at: url) }
  }
}

// MARK: - making masks

public enum CutoutMaker {
  /// Where the masks come from: Apple's cut-out of each frame, or a cut-out video's (its alpha is the mask, its
  /// first frame at source time `start`, upright as the clip plays: `rotate` is the edit's extra turn still to come).
  public enum Source: Sendable {
    case auto, alpha(URL, start: Double, rotate: Int)
    var isAlpha: Bool { if case .alpha = self { return true }; return false }
  }

  /// Masks for `clip`'s source seconds `from`…`to` (`rotate`: the edit's extra turn for it, degrees clockwise), written
  /// to `out`. `progress` hears 0…1; `onPartial` periodically receives live index snapshots for progressive preview.
  public static func make(_ clip: URL, from: Double, to: Double, rotate: Int = 0, source: Source = .auto, person: Bool = false,
                          quality: CutoutQuality = .balanced, out: URL,
                          onPartial: (@Sendable (MaskFile.Index) -> Void)? = nil,
                          progress: (@Sendable (Double) -> Void)? = nil) async throws {
    try await make(clip, from: from, to: to, rotate: rotate, source: source, person: person,
                   quality: quality, out: out, modelDirectory: nil, onPartial: onPartial, progress: progress)
  }

  public static func make(_ clip: URL, from: Double, to: Double, rotate: Int = 0, source: Source = .auto, person: Bool = false,
                          quality: CutoutQuality = .balanced, out: URL, modelDirectory overrideDir: URL?,
                          onPartial: (@Sendable (MaskFile.Index) -> Void)? = nil,
                          progress: (@Sendable (Double) -> Void)? = nil) async throws {
    let asset = AVURLAsset(url: clip)
    guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw RenderError("no video in the clip") }
    let (natural, xf, nominalFPS) = try await track.load(.naturalSize, .preferredTransform, .nominalFrameRate)
    // upright, as the render's composition draws it: the track's turn, then the edit's, at the mask's size
    let turn = xf.concatenating(CGAffineTransform(rotationAngle: CGFloat(rotate) * .pi / 180))
    let r = CGRect(origin: .zero, size: natural).applying(turn)
    let targetSide = source.isAlpha ? Cutout.side : quality.longSide
    let s = min(1, targetSide / max(abs(r.width), abs(r.height)))
    let w = max(2, Int((abs(r.width) * s).rounded())), h = max(2, Int((abs(r.height) * s).rounded()))
    // pixels y down → upright y down → Core Image's y up
    let upright = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: natural.height)
      .concatenating(turn).concatenating(CGAffineTransform(translationX: -r.minX, y: -r.minY))
      .concatenating(CGAffineTransform(scaleX: s, y: s))
      .concatenating(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(h)))
    let alpha = try await source.alphaReader(w: w, h: h)
    let useFastPerson = !source.isAlpha && quality.usesFastPerson
    let smoother = Smoother(w: w, h: h, person: person && !useFastPerson)
    let writer = try MaskFile.Writer(out, w: w, h: h)
    let frame = CGRect(x: 0, y: 0, width: w, height: h)
    let plainUpright = rotate == 0 && xf.isIdentity
    let decimateStep: Double? = (!source.isAlpha && Double(nominalFPS) > quality.maxFPS + 4.0) ? (1.0 / (quality.maxFPS + 0.5)) : nil
    var wroteDirectly = false
    var directFrames = 0
    var singleReader: AVAssetReader?
    do {
      func openSingleBGRAReader() throws -> (AVAssetReader, AVAssetReaderTrackOutput) {
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: max(0, from), preferredTimescale: 600), end: CMTime(seconds: to, preferredTimescale: 600))
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? RenderError("couldn't read the clip") }
        singleReader = reader
        return (reader, output)
      }

      if let alpha {
        let (_, output) = try openSingleBGRAReader()
        let ctx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
        var writtenFrames = 0
        while true {
          try Task.checkCancellation()
          let keepGoing: Bool = try autoreleasepool {
            guard let sb = output.copyNextSampleBuffer() else { return false }
            guard let pb = CMSampleBufferGetImageBuffer(sb) else { return true }
            let t = CMSampleBufferGetPresentationTimeStamp(sb).seconds
            let img = CIImage(cvPixelBuffer: pb).transformed(by: upright).cropped(to: frame)
            let base = try alpha.mask(at: t) ?? [UInt8](repeating: 0, count: w * h)
            let people = person ? personMask(img, ctx: ctx, side: smoother.pw, h: smoother.ph) : nil
            let grey = luma(img, w: smoother.lw, h: smoother.lh, ctx: ctx)
            for done in smoother.add(base, person: people, time: t, picture: grey) {
              try writer.add(done.mask, time: done.time)
              writtenFrames += 1
              if let onPartial, writtenFrames == 3 || writtenFrames == 15 || (writtenFrames > 15 && writtenFrames % 45 == 0),
                 let snap = writer.flushSnapshot() {
                onPartial(snap)
              }
            }
            progress?(min(1, (t - from) / max(0.01, to - from)))
            return true
          }
          if !keepGoing { break }
        }
      } else if !useFastPerson, let customMake = CoreExtensions.cutout.makeDirect,
                let direct = try await customMake(
                  CoreExtensions.CutoutDirectRequest(
                    clip: clip, from: from, to: to, rotate: rotate, natural: natural, turn: turn,
                    w: w, h: h, quality: quality, decimateStep: decimateStep,
                    modelDirectory: overrideDir, onPartial: onPartial, progress: progress
                  ),
                  writer
                ) {
        wroteDirectly = true
        directFrames = direct
      } else if !useFastPerson, let tracked = try await makeTracked(
        asset: asset, track: track, from: from, to: to, natural: natural, turn: turn, w: w, h: h,
        decimateStep: decimateStep, person: person, writer: writer, onPartial: onPartial, progress: progress
      ) {
        // The tracked cut-out, when the tracker's and the edge model's files are downloaded (CutoutTracked.swift).
        wroteDirectly = true
        directFrames = tracked
      } else {
        // Bounded concurrent Apple Vision fallback (when the tracked cut-out models aren't downloaded):
        // prepares upright pooled BGRA buffers, runs Vision + Accelerate mask/luma in parallel, decimates >35fps
        // clips to 30fps masks, drains frames in exact index order, and publishes progressive partial snapshots.
        let (_, output) = try openSingleBGRAReader()
        let ctx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
        let pool = Self.makePool(w: w, h: h)
        let lw = smoother.lw, lh = smoother.lh, pw = smoother.pw, ph = smoother.ph
        let maxInFlight = quality.maxInFlight
        struct WorkResult: Sendable {
          let index: Int, time: Double
          let base: [UInt8], person: [UInt8]?, grey: [UInt8]
        }
        try await withThrowingTaskGroup(of: WorkResult.self) { group in
          var submitted = 0, inFlight = 0, nextIndex = 0, writtenFrames = 0
          var lastSubmittedTime: Double?
          var ready: [Int: WorkResult] = [:]
          func drainReady() throws {
            while let r = ready.removeValue(forKey: nextIndex) {
              for done in smoother.add(r.base, person: r.person, time: r.time, picture: r.grey) {
                try writer.add(done.mask, time: done.time)
                writtenFrames += 1
                if let onPartial, writtenFrames == 3 || writtenFrames == 12 || (writtenFrames > 12 && writtenFrames % 40 == 0),
                   let snap = writer.flushSnapshot() {
                  onPartial(snap)
                }
              }
              progress?(min(1, (r.time - from) / max(0.01, to - from)))
              nextIndex += 1
            }
          }
          while true {
            try Task.checkCancellation()
            var reachedEnd = false
            let nextFrame: (t: Double, box: SendablePixelBuffer)? = autoreleasepool {
              guard let sb = output.copyNextSampleBuffer() else {
                reachedEnd = true
                return nil
              }
              guard let pb = CMSampleBufferGetImageBuffer(sb) else { return nil }
              let t = CMSampleBufferGetPresentationTimeStamp(sb).seconds
              if let step = decimateStep, let prev = lastSubmittedTime, t - prev < step, t < to - 0.04 { return nil }
              guard let uprightPB = Self.prepareUpright(pb, w: w, h: h, plainUpright: plainUpright, upright: upright, frame: frame, pool: pool, ctx: ctx) else { return nil }
              lastSubmittedTime = t
              return (t, SendablePixelBuffer(value: uprightPB))
            }
            if reachedEnd { break }
            guard let nextFrame else { continue }
            let t = nextFrame.t
            let box = nextFrame.box
            let idx = submitted
            submitted += 1
            group.addTask {
              try Task.checkCancellation()
              return autoreleasepool {
                let base: [UInt8]
                let people: [UInt8]?
                if useFastPerson {
                  base = Self.fastPersonForeground(pb: box.value, w: w, h: h)
                  people = nil
                } else {
                  base = Self.foreground(pb: box.value, w: w, h: h)
                  people = person ? Self.personMask(pb: box.value, side: pw, h: ph) : nil
                }
                let grey = Self.fastLuma(box.value, w: lw, h: lh)
                return WorkResult(index: idx, time: t, base: base, person: people, grey: grey)
              }
            }
            inFlight += 1
            if inFlight >= maxInFlight {
              if let res = try await group.next() {
                inFlight -= 1
                ready[res.index] = res
                try drainReady()
              }
            }
          }
          while let res = try await group.next() {
            ready[res.index] = res
            try drainReady()
          }
        }
      }
      if let singleReader, singleReader.status == .failed { throw singleReader.error ?? RenderError("couldn't read the clip") }
      if wroteDirectly {
        guard directFrames > 0 else { throw RenderError("no frames in that part of the clip") }
      } else {
        for done in smoother.finish() { try writer.add(done.mask, time: done.time) }
        guard !smoother.empty else { throw RenderError("no frames in that part of the clip") }
      }
      try writer.finish()
    } catch {
      writer.cancel()
      throw error
    }
  }

  private struct SendablePixelBuffer: @unchecked Sendable { let value: CVPixelBuffer }

  public static func makePool(w: Int, h: Int, minCount: Int = 0) -> CVPixelBufferPool? {
    var pool: CVPixelBufferPool?
    let poolAttrs: [String: Any]? = minCount > 0 ? [kCVPixelBufferPoolMinimumBufferCountKey as String: minCount] : nil
    let attrs: [String: Any] = [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
      kCVPixelBufferWidthKey as String: w,
      kCVPixelBufferHeightKey as String: h,
      kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
    ]
    CVPixelBufferPoolCreate(nil, poolAttrs as CFDictionary?, attrs as CFDictionary, &pool)
    return pool
  }

  public static func allocBuffer(w: Int, h: Int, pool: CVPixelBufferPool?) -> CVPixelBuffer? {
    var pb: CVPixelBuffer?
    if let pool {
      CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
    } else {
      CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pb)
    }
    return pb
  }

  /// Copies or scales/rotates a decoded BGRA buffer into an upright `w × h` pooled buffer so concurrent Vision
  /// workers own independent buffers and avoid `CIContext` round-trips for unrotated clips.
  public static func prepareUpright(_ pb: CVPixelBuffer, w: Int, h: Int, plainUpright: Bool, upright: CGAffineTransform,
                             frame: CGRect, pool: CVPixelBufferPool?, ctx: CIContext) -> CVPixelBuffer? {
    guard let dstPB = allocBuffer(w: w, h: h, pool: pool) else { return nil }
    if plainUpright && CVPixelBufferGetPixelFormatType(pb) == kCVPixelFormatType_32BGRA {
      let sw = CVPixelBufferGetWidth(pb), sh = CVPixelBufferGetHeight(pb)
      CVPixelBufferLockBaseAddress(pb, .readOnly); defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
      CVPixelBufferLockBaseAddress(dstPB, []); defer { CVPixelBufferUnlockBaseAddress(dstPB, []) }
      if let sBase = CVPixelBufferGetBaseAddress(pb), let dBase = CVPixelBufferGetBaseAddress(dstPB) {
        var src = vImage_Buffer(data: sBase, height: vImagePixelCount(sh), width: vImagePixelCount(sw), rowBytes: CVPixelBufferGetBytesPerRow(pb))
        var dst = vImage_Buffer(data: dBase, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: CVPixelBufferGetBytesPerRow(dstPB))
        let err = (sw == w && sh == h)
          ? vImageCopyBuffer(&src, &dst, 4, vImage_Flags(kvImageNoFlags))
          : vImageScale_ARGB8888(&src, &dst, nil, vImage_Flags(kvImageNoFlags))
        if err == kvImageNoError { return dstPB }
      }
    }
    ctx.render(CIImage(cvPixelBuffer: pb).transformed(by: upright), to: dstPB, bounds: frame, colorSpace: nil)
    return dstPB
  }

  /// Fast Vision foreground cut-out directly from an upright BGRA `CVPixelBuffer`, converting Vision's Float32
  /// scaled mask to `w × h` bytes via `vDSP`/`vImage` (no `CIContext` GPU sync).
  public static func foreground(pb: CVPixelBuffer, w: Int, h: Int) -> [UInt8] {
    var out = [UInt8](repeating: 0, count: w * h)
    let req = VNGenerateForegroundInstanceMaskRequest()
    let handler = VNImageRequestHandler(cvPixelBuffer: pb, options: [:])
    guard (try? handler.perform([req])) != nil, let r = req.results?.first, !r.allInstances.isEmpty,
          let maskPB = try? r.generateScaledMaskForImage(forInstances: r.allInstances, from: handler) else { return out }
    if !floatMaskToBytes(maskPB, into: &out, w: w, h: h) {
      render(CIImage(cvPixelBuffer: maskPB), into: &out, w: w, h: h, ctx: Cutout.maskContext)
    }
    Cutout.holdEdges(&out, w: w, h: h)
    return out
  }

  /// Serializes `VNGeneratePersonSegmentationRequest` calls because Apple's Vision framework has a non-thread-safe
  /// class-level cache in `VNGenerateSemanticSegmentationCompoundRequest` when invoked concurrently.
  private static let personSegmentationLock = NSLock()

  /// Fast Vision person foreground mask directly from an upright BGRA `CVPixelBuffer` (`CutoutQuality.fast`).
  public static func fastPersonForeground(pb: CVPixelBuffer, w: Int, h: Int) -> [UInt8] {
    var out = [UInt8](repeating: 0, count: w * h)
    let maskPB: CVPixelBuffer? = personSegmentationLock.withLock {
      let req = VNGeneratePersonSegmentationRequest()
      req.qualityLevel = .balanced
      req.outputPixelFormat = kCVPixelFormatType_OneComponent8
      guard (try? VNImageRequestHandler(cvPixelBuffer: pb, options: [:]).perform([req])) != nil else { return nil }
      return req.results?.first?.pixelBuffer
    }
    guard let maskPB else { return out }
    if !planar8MaskToBytes(maskPB, into: &out, w: w, h: h) {
      render(CIImage(cvPixelBuffer: maskPB), into: &out, w: w, h: h, ctx: Cutout.maskContext)
    }
    Cutout.holdEdges(&out, w: w, h: h)
    return out
  }

  /// Fast Vision person mask directly from an upright BGRA `CVPixelBuffer`, scaled via `vImageScale_Planar8`.
  static func personMask(pb: CVPixelBuffer, side pw: Int, h ph: Int) -> [UInt8]? {
    let maskPB: CVPixelBuffer? = personSegmentationLock.withLock {
      let req = VNGeneratePersonSegmentationRequest()
      req.qualityLevel = .balanced
      req.outputPixelFormat = kCVPixelFormatType_OneComponent8
      guard (try? VNImageRequestHandler(cvPixelBuffer: pb, options: [:]).perform([req])) != nil else { return nil }
      return req.results?.first?.pixelBuffer
    }
    guard let maskPB else { return nil }
    var out = [UInt8](repeating: 0, count: pw * ph)
    if !planar8MaskToBytes(maskPB, into: &out, w: pw, h: ph) {
      render(CIImage(cvPixelBuffer: maskPB), into: &out, w: pw, h: ph, ctx: Cutout.maskContext)
    }
    Cutout.holdEdges(&out, w: pw, h: ph)
    return out
  }

  /// Converts Vision's `OneComponent32Float` mask buffer (`0…1`) to `w × h` `UInt8` bytes using `vDSP`/`vImage`.
  static func floatMaskToBytes(_ pb: CVPixelBuffer, into out: inout [UInt8], w: Int, h: Int) -> Bool {
    guard CVPixelBufferGetPixelFormatType(pb) == kCVPixelFormatType_OneComponent32Float else { return false }
    let mw = CVPixelBufferGetWidth(pb), mh = CVPixelBufferGetHeight(pb)
    guard mw > 0, mh > 0 else { return false }
    CVPixelBufferLockBaseAddress(pb, .readOnly); defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(pb) else { return false }
    let row = CVPixelBufferGetBytesPerRow(pb)
    var floats = [Float](repeating: 0, count: w * h)
    if mw == w && mh == h && row == w * 4 {
      _ = floats.withUnsafeMutableBytes { memcpy($0.baseAddress!, base, w * h * 4) }
    } else if mw == w && mh == h {
      floats.withUnsafeMutableBytes { dst in
        for y in 0..<h { memcpy(dst.baseAddress! + y * w * 4, base + y * row, w * 4) }
      }
    } else {
      let ok = floats.withUnsafeMutableBytes { dst in
        var src = vImage_Buffer(data: base, height: vImagePixelCount(mh), width: vImagePixelCount(mw), rowBytes: row)
        var d = vImage_Buffer(data: dst.baseAddress, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w * 4)
        return vImageScale_PlanarF(&src, &d, nil, vImage_Flags(kvImageEdgeExtend)) == kvImageNoError
      }
      guard ok else { return false }
    }
    let scale: Float = 255
    vDSP.multiply(scale, floats, result: &floats)
    vDSP.clip(floats, to: 0...255, result: &floats)
    vDSP.convertElements(of: floats, to: &out, rounding: .towardNearestInteger)
    return true
  }

  /// Copies/scales a `OneComponent8` Vision person mask buffer to `w × h` bytes via `vImage`.
  private static func planar8MaskToBytes(_ pb: CVPixelBuffer, into out: inout [UInt8], w: Int, h: Int) -> Bool {
    guard CVPixelBufferGetPixelFormatType(pb) == kCVPixelFormatType_OneComponent8 else { return false }
    let mw = CVPixelBufferGetWidth(pb), mh = CVPixelBufferGetHeight(pb)
    guard mw > 0, mh > 0 else { return false }
    CVPixelBufferLockBaseAddress(pb, .readOnly); defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(pb) else { return false }
    let row = CVPixelBufferGetBytesPerRow(pb)
    return out.withUnsafeMutableBytes { dst in
      var src = vImage_Buffer(data: base, height: vImagePixelCount(mh), width: vImagePixelCount(mw), rowBytes: row)
      var d = vImage_Buffer(data: dst.baseAddress, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w)
      let err = (mw == w && mh == h)
        ? vImageCopyBuffer(&src, &d, 1, vImage_Flags(kvImageNoFlags))
        : vImageScale_Planar8(&src, &d, nil, vImage_Flags(kvImageEdgeExtend))
      return err == kvImageNoError
    }
  }

  /// Fast BGRA → `w × h` luma bytes using `vImage` (no `CIContext` GPU sync).
  public static func fastLuma(_ pb: CVPixelBuffer, w: Int, h: Int) -> [UInt8] {
    let sw = CVPixelBufferGetWidth(pb), sh = CVPixelBufferGetHeight(pb)
    var full = [UInt8](repeating: 0, count: sw * sh)
    CVPixelBufferLockBaseAddress(pb, .readOnly)
    let ok: Bool = {
      guard let base = CVPixelBufferGetBaseAddress(pb) else { return false }
      var coeffs: [Int16] = [114, 587, 299, 0]   // B, G, R, A -> Rec.601 luma
      var src = vImage_Buffer(data: base, height: vImagePixelCount(sh), width: vImagePixelCount(sw), rowBytes: CVPixelBufferGetBytesPerRow(pb))
      return full.withUnsafeMutableBytes { dst in
        var d = vImage_Buffer(data: dst.baseAddress, height: vImagePixelCount(sh), width: vImagePixelCount(sw), rowBytes: sw)
        return vImageMatrixMultiply_ARGB8888ToPlanar8(&src, &d, &coeffs, 1000, nil, 0, vImage_Flags(kvImageNoFlags)) == kvImageNoError
      }
    }()
    CVPixelBufferUnlockBaseAddress(pb, .readOnly)
    guard ok else {
      return luma(CIImage(cvPixelBuffer: pb), w: w, h: h, ctx: Cutout.maskContext)
    }
    if sw == w && sh == h { return full }
    var out = [UInt8](repeating: 0, count: w * h)
    let scaled = full.withUnsafeMutableBytes { srcBuf in
      out.withUnsafeMutableBytes { dstBuf in
        var src = vImage_Buffer(data: srcBuf.baseAddress, height: vImagePixelCount(sh), width: vImagePixelCount(sw), rowBytes: sw)
        var dst = vImage_Buffer(data: dstBuf.baseAddress, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w)
        return vImageScale_Planar8(&src, &dst, nil, vImage_Flags(kvImageNoFlags)) == kvImageNoError
      }
    }
    return scaled ? out : luma(CIImage(cvPixelBuffer: pb), w: w, h: h, ctx: Cutout.maskContext)
  }

  /// Apple's cut-out of everything in front (all its instances), w × h bytes; all clear when it finds nothing.
  public static func foreground(_ img: CIImage, w: Int, h: Int, ctx: CIContext) -> [UInt8] {
    var out = [UInt8](repeating: 0, count: w * h)
    let req = VNGenerateForegroundInstanceMaskRequest()
    let handler = VNImageRequestHandler(ciImage: img, options: [.ciContext: ctx])
    guard (try? handler.perform([req])) != nil, let r = req.results?.first,
          let pb = try? r.generateScaledMaskForImage(forInstances: r.allInstances, from: handler) else { return out }
    render(CIImage(cvPixelBuffer: pb), into: &out, w: w, h: h, ctx: ctx)
    Cutout.holdEdges(&out, w: w, h: h)
    return out
  }

  /// The frame's brightness, w × h bytes, rows top first: what the smoothing tells a still picture from a moving one by
  /// (made at half the mask's size: a quarter of the work, and a sensor's grain is averaged away).
  static func luma(_ img: CIImage, w: Int, h: Int, ctx: CIContext) -> [UInt8] {
    let grey = img.applyingFilter("CIColorMatrix", parameters: [
      "inputRVector": CIVector(x: 0.299, y: 0.587, z: 0.114, w: 0), "inputGVector": CIVector(x: 0.299, y: 0.587, z: 0.114, w: 0),
      "inputBVector": CIVector(x: 0.299, y: 0.587, z: 0.114, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
    var out = [UInt8](repeating: 0, count: w * h)
    render(grey, into: &out, w: w, h: h, ctx: ctx)
    return out
  }

  /// Vision's person mask, small (pw × ph bytes); nil when it fails.
  static func personMask(_ img: CIImage, ctx: CIContext, side pw: Int, h ph: Int) -> [UInt8]? {
    let pb: CVPixelBuffer? = personSegmentationLock.withLock {
      let req = VNGeneratePersonSegmentationRequest()
      req.qualityLevel = .balanced
      req.outputPixelFormat = kCVPixelFormatType_OneComponent8
      guard (try? VNImageRequestHandler(ciImage: img, options: [.ciContext: ctx]).perform([req])) != nil else { return nil }
      return req.results?.first?.pixelBuffer
    }
    guard let pb else { return nil }
    var out = [UInt8](repeating: 0, count: pw * ph)
    render(CIImage(cvPixelBuffer: pb), into: &out, w: pw, h: ph, ctx: ctx)
    Cutout.holdEdges(&out, w: pw, h: ph)
    return out
  }

  /// An image stretched to w × h and drawn as grey bytes, rows top first.
  static func render(_ img: CIImage, into out: inout [UInt8], w: Int, h: Int, ctx: CIContext) {
    let e = img.extent
    guard e.width > 0, e.height > 0 else { return }
    let fit = img.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY)
      .concatenating(CGAffineTransform(scaleX: CGFloat(w) / e.width, y: CGFloat(h) / e.height)))
    out.withUnsafeMutableBytes { ctx.render(fit, toBitmap: $0.baseAddress!, rowBytes: w, bounds: CGRect(x: 0, y: 0, width: w, height: h), format: .L8, colorSpace: nil) }
  }

  // MARK: smoothing

  /// Frames go in as they're read and come out smoothed, a few frames behind (all of them by `finish`).
  ///
  /// The 1-2-1 steadies the edge where the picture holds still (the model's own flicker), but where the picture moves it
  /// would lay a neighbour's mask over this frame: a hand waved fast left a see-through ghost of itself a frame back and
  /// a frame on, the room behind showing through it, and the hand itself half see-through. So a neighbour counts only
  /// where the picture (its brightness, `picture`) is the same in both frames: from `stillBelow` levels apart it counts
  /// less, and from `movedFrom` not at all, a few pixels round what moved included (the mask's soft edge). Given no
  /// pictures, every pixel counts as still (the 1-2-1 as before).
  final class Smoother {
    let w: Int, h: Int, person: Bool
    /// The person mask's size.
    let pw: Int, ph: Int
    /// Brightness differences (0…255) between a frame and its neighbour: below `stillBelow` the neighbour counts in full,
    /// from `movedFrom` not at all. Compression's noise on a still picture stays well under the first.
    static let stillBelow: Float = 8, movedFrom: Float = 24
    /// How far round what moved also counts as moved, in the picture's pixels each way (twice that in the mask's).
    static let reach = 2
    /// The pictures' size: the mask's over `divisor` (2: half).
    let lw: Int, lh: Int, divisor: Int
    private var bases: [Int: [UInt8]] = [:], people: [Int: [UInt8]] = [:], medians: [Int: [UInt8]] = [:]
    private var pictures: [Int: [UInt8]] = [:], still: [Int: [Float]] = [:]
    private var combined: [Int: [UInt8]] = [:]
    private var times: [Int: Double] = [:]
    private var count = 0, next = 0
    var empty: Bool { count == 0 }

    init(w: Int, h: Int, person: Bool, divisor: Int = 2) {
      self.w = w; self.h = h; self.person = person
      self.divisor = max(1, divisor)
      lw = max(1, (w + self.divisor - 1) / self.divisor); lh = max(1, (h + self.divisor - 1) / self.divisor)
      let k = min(1, Cutout.personSide / Double(max(w, h)))
      pw = max(1, Int((Double(w) * k).rounded())); ph = max(1, Int((Double(h) * k).rounded()))
    }

    func add(_ base: [UInt8], person p: [UInt8]?, time: Double, picture: [UInt8]? = nil) -> [(mask: [UInt8], time: Double)] {
      bases[count] = base; times[count] = time
      if let picture, picture.count == lw * lh { pictures[count] = picture }
      if person { people[count] = p ?? people[count - 1] ?? [UInt8](repeating: 255, count: pw * ph) }
      count += 1
      return drain(done: false)
    }
    func finish() -> [(mask: [UInt8], time: Double)] { drain(done: true) }

    /// How many frames past i must be in before frame i comes out.
    private var lag: Int { (person ? Cutout.medianReach + Cutout.meanReach : 0) + 1 }

    private func drain(done: Bool) -> [(mask: [UInt8], time: Double)] {
      var out: [(mask: [UInt8], time: Double)] = []
      while next < count && (done || next + lag < count) {
        // 1-2-1 over the frames either side (the ends repeat), each side only where the picture held still
        // (Accelerate: the masks are up to 1280 px, and a loop over them is slow in a debug build)
        let a = cut(max(0, next - 1)), b = cut(next), c = cut(min(count - 1, next + 1))
        if let before = stillness(max(0, next - 1)), let after = stillness(next) {
          // (wa·a + 2b + wc·c) / (wa + 2 + wc), wa and wc 0…1 a pixel
          var sum = vDSP.multiply(floats(a), before), weight = vDSP.add(2, vDSP.add(before, after))
          vDSP.add(multiplication: (floats(c), after), sum, result: &sum)
          vDSP.add(multiplication: (floats(b), 2), sum, result: &sum)
          weight = vDSP.clip(weight, to: 2...4)
          out.append((bytes(vDSP.divide(sum, weight)), times[next]!))
          still[next - 1] = nil                              // (only the pair ahead is needed again: full-size floats)
        } else {
          var sum = vDSP.add(floats(a), floats(c))
          vDSP.add(multiplication: (floats(b), 2), sum, result: &sum)
          out.append((bytes(vDSP.multiply(0.25, sum)), times[next]!))
        }
        // what nothing needs any more
        let keep = next - Cutout.medianReach - Cutout.meanReach - 2
        bases[keep] = nil; people[keep] = nil; medians[keep] = nil; combined[keep - 1] = nil; times[keep] = nil
        pictures[keep] = nil; still[keep] = nil
        next += 1
      }
      return out
    }

    /// Frame i's mask before the 1-2-1: the cut-out, with Person only times the steady person mask.
    private func cut(_ i: Int) -> [UInt8] {
      if let c = combined[i] { return c }
      let base = bases[i]!
      guard person else { combined[i] = base; return base }
      // the person mask held steady: the mean of the medians either side
      var steady = [Float](repeating: 0, count: pw * ph)
      let range = max(0, i - Cutout.meanReach)...min(count - 1, i + Cutout.meanReach)
      for j in range { let m = median(j); for k in 0..<steady.count { steady[k] += Float(m[k]) } }
      let n = Float(range.count) * 255
      // where it keeps: 0 below personFrom, 1 above personTo
      let span = Cutout.personTo - Cutout.personFrom
      for k in 0..<steady.count { steady[k] = min(1, max(0, (steady[k] / n - Cutout.personFrom) / span)) }
      // stretched to the mask's size, times the cut-out
      let out = bytes(vDSP.multiply(floats(base), stretch(steady)))
      combined[i] = out
      return out
    }

    /// How still the picture held between frame i and frame i + 1, a pixel (1 still … 0 moved), what moved spread
    /// `reach` pixels; all 1 at the last frame (its neighbour past the end is itself). Nil when they weren't given.
    private func stillness(_ i: Int) -> [Float]? {
      if let s = still[i] { return s }
      guard let p = pictures[i] else { return nil }
      guard i + 1 < count else { return [Float](repeating: 1, count: w * h) }
      guard let q = pictures[i + 1] else { return nil }
      // the brightness difference, at its largest within `reach` (a max filter), at the pictures' size
      var diff = vDSP.floatingPointToInteger(vDSP.absolute(vDSP.subtract(floats(p), floats(q))), integerType: UInt8.self, rounding: .towardZero)
      var spread = [UInt8](repeating: 0, count: lw * lh)
      let side = 2 * Self.reach + 1
      let spreadOK = diff.withUnsafeMutableBytes { d in
        spread.withUnsafeMutableBytes { o in
          var src = vImage_Buffer(data: d.baseAddress, height: vImagePixelCount(lh), width: vImagePixelCount(lw), rowBytes: lw)
          var dst = vImage_Buffer(data: o.baseAddress, height: vImagePixelCount(lh), width: vImagePixelCount(lw), rowBytes: lw)
          return vImageMax_Planar8(&src, &dst, nil, 0, 0, vImagePixelCount(side), vImagePixelCount(side), vImage_Flags(kvImageNoFlags)) == kvImageNoError
        }
      }
      if !spreadOK { spread = diff }                           // (unspread rather than none: what moved still counts)
      // 1 below stillBelow, 0 from movedFrom, straight between; then at the mask's size
      let span = Self.movedFrom - Self.stillBelow
      var small = vDSP.clip(vDSP.multiply(-1 / span, vDSP.add(-Self.movedFrom, floats(spread))), to: 0...1)
      let s: [Float]
      if lw == w && lh == h { s = small } else {
        var big = [Float](repeating: 1, count: w * h)
        let scaledOK = small.withUnsafeMutableBytes { a in
          big.withUnsafeMutableBytes { b in
            var src = vImage_Buffer(data: a.baseAddress, height: vImagePixelCount(lh), width: vImagePixelCount(lw), rowBytes: lw * 4)
            var dst = vImage_Buffer(data: b.baseAddress, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w * 4)
            return vImageScale_PlanarF(&src, &dst, nil, vImage_Flags(kvImageEdgeExtend)) == kvImageNoError
          }
        }
        if !scaledOK {                                         // (nearest instead: each picture pixel over its share of the mask)
          for y in 0..<h { for x in 0..<w { big[y * w + x] = small[min(lh - 1, y * lh / h) * lw + min(lw - 1, x * lw / w)] } }
        }
        s = vDSP.clip(big, to: 0...1)
      }
      still[i] = s
      return s
    }

    private func floats(_ m: [UInt8]) -> [Float] { vDSP.integerToFloatingPoint(m, floatingPointType: Float.self) }
    /// Rounded, and kept to 0...255.
    private func bytes(_ m: [Float]) -> [UInt8] {
      vDSP.floatingPointToInteger(vDSP.clip(m, to: 0...255), integerType: UInt8.self, rounding: .towardNearestInteger)
    }

    /// The steady person mask (0 to 1, pw × ph) at the mask's size.
    private func stretch(_ small: [Float]) -> [Float] {
      var src = small, out = [Float](repeating: 0, count: w * h)
      src.withUnsafeMutableBytes { s in
        out.withUnsafeMutableBytes { o in
          var a = vImage_Buffer(data: s.baseAddress, height: vImagePixelCount(ph), width: vImagePixelCount(pw), rowBytes: pw * 4)
          var b = vImage_Buffer(data: o.baseAddress, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w * 4)
          _ = vImageScale_PlanarF(&a, &b, nil, vImage_Flags(kvImageNoFlags))
        }
      }
      return vDSP.clip(out, to: 0...1)
    }

    /// The median of the person masks over the frames either side of j.
    private func median(_ j: Int) -> [UInt8] {
      if let m = medians[j] { return m }
      let masks = (max(0, j - Cutout.medianReach)...min(count - 1, j + Cutout.medianReach)).compactMap { people[$0] }
      var out = [UInt8](repeating: 0, count: pw * ph), column = [UInt8](repeating: 0, count: masks.count)
      for k in 0..<out.count {
        for (n, m) in masks.enumerated() { column[n] = m[k] }
        column.sort()
        out[k] = column[column.count / 2]
      }
      medians[j] = out
      return out
    }
  }
}

// MARK: - a cut-out video

/// Reads a cut-out video's alpha (HEVC with alpha) frame by frame, in order.
final class AlphaReader {
  let reader: AVAssetReader
  let output: AVAssetReaderTrackOutput
  let start: Double, w: Int, h: Int, rotate: Int
  let ctx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
  private var current: (t: Double, mask: [UInt8])?, upcoming: (t: Double, mask: [UInt8])?
  private var ended = false

  init(_ url: URL, start: Double, rotate: Int, w: Int, h: Int) async throws {
    let asset = AVURLAsset(url: url)
    guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw RenderError("no video in the cut-out") }
    reader = try AVAssetReader(asset: asset)
    output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    output.alwaysCopiesSampleData = false
    reader.add(output)
    guard reader.startReading() else { throw reader.error ?? RenderError("couldn't read the cut-out") }
    self.start = start; self.w = w; self.h = h; self.rotate = rotate
    upcoming = read()
  }

  private func read() -> (t: Double, mask: [UInt8])? {
    guard !ended, let sb = output.copyNextSampleBuffer(), let pb = CMSampleBufferGetImageBuffer(sb) else { ended = true; return nil }
    // the alpha as grey: straight alpha in BGRA's fourth byte
    let alpha = CIImage(cvPixelBuffer: pb).applyingFilter("CIColorMatrix", parameters: [
      "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 1), "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 1),
      "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 1), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
      // the edit's extra turn, clockwise on screen
      .transformed(by: CGAffineTransform(rotationAngle: -CGFloat(rotate) * .pi / 180))
    var out = [UInt8](repeating: 0, count: w * h)
    CutoutMaker.render(alpha, into: &out, w: w, h: h, ctx: ctx)
    return (start + CMSampleBufferGetPresentationTimeStamp(sb).seconds, out)
  }

  /// The cut-out's mask nearest source time t (times only go forward); nil before it starts or after it ends.
  func mask(at t: Double) throws -> [UInt8]? {
    while let u = upcoming, u.t <= t + 0.001 { current = u; upcoming = read() }
    if reader.status == .failed { throw reader.error ?? RenderError("couldn't read the cut-out") }
    guard let c = current else { return upcoming.flatMap { abs($0.t - t) < 0.05 ? $0.mask : nil } }
    if let u = upcoming, abs(u.t - t) < abs(c.t - t) { return u.mask }
    return t - c.t < 0.1 ? c.mask : nil
  }
}

extension CutoutMaker.Source {
  func alphaReader(w: Int, h: Int) async throws -> AlphaReader? {
    guard case .alpha(let url, let start, let rotate) = self else { return nil }
    return try await AlphaReader(url, start: start, rotate: rotate, w: w, h: h)
  }
}

// MARK: - the timeline editor's preview

extension Cutout {
  nonisolated(unsafe) private static let painter = Renderer(EditDocument(), media: [:])
  private static let painting = NSLock()

  /// The footage (upright, its origin at 0) cut out by `mask` (any size: stretched over it) over the look's
  /// background, as the render draws it. `scale`: the footage's pixels per output pixel at 1080 wide.
  /// A piece's Background: a colour or "blur" (of `footage`, covering the frame), the frame's size, in the preview.
  public static func ground(_ look: EditDocument.ClipBackground, footage: CIImage?, frame: CGRect, scale: Double, t: Double = 0) -> CIImage {
    painting.lock(); defer { painting.unlock() }
    return painter.ground(look.background, pattern: look.pattern, patternColor: look.patternColor,
                          footage: footage.map { painter.covering($0, frame: frame) }, frame: frame, scale: scale, t: t, blur: look.blur)
  }
  /// A picture covering a frame, centred, cropped to it.
  public static func covering(_ image: CIImage, frame: CGRect) -> CIImage {
    painting.lock(); defer { painting.unlock() }
    return painter.covering(image, frame: frame)
  }

  /// Isolates high-confidence interior foreground pixels (`erodedMask > 0.85`) as premultiplied `(fgRGB * w, w)`
  /// for 2-scale normalized foreground color extrapolation on semi-transparent hair and soft edges.
  private static let deconSolidKernel: CIColorKernel? = {
    let source = """
    #include <CoreImage/CoreImage.h>
    extern "C" {
      [[stitchable]] float4 vaDeconSolidIsolate(coreimage::sample_t img, coreimage::sample_t erodedMask) {
        float m = clamp(dot(erodedMask.rgb, float3(0.2126, 0.7152, 0.0722)), 0.0, 1.0);
        float w = smoothstep(0.85, 0.98, m) * smoothstep(0.85, 0.98, img.a);
        float3 c = img.a > 1e-4 ? (img.rgb / img.a) : float3(0.0);
        return float4(c * w, w);
      }
    }
    """
    return try? CIKernel.kernels(withMetalString: source).compactMap { $0 as? CIColorKernel }.first
  }()

  /// Replaces background color spill inside semi-transparent matte edges (`0 < alpha < 0.96`) with 2-scale
  /// extrapolated interior foreground color while keeping solid interiors (`>= 0.96`) and clear exteriors bit-exact.
  private static let deconCompositeKernel: CIColorKernel? = {
    let source = """
    #include <CoreImage/CoreImage.h>
    extern "C" {
      [[stitchable]] float4 vaDeconComposite(coreimage::sample_t img, coreimage::sample_t mask, coreimage::sample_t nearBlur, coreimage::sample_t farBlur) {
        float a = clamp(dot(mask.rgb, float3(0.2126, 0.7152, 0.0722)), 0.0, 1.0);
        if (a <= 0.002) { return float4(0.0); }
        float outA = img.a * a;
        if (outA <= 0.002) { return float4(0.0); }
        float3 orig = img.a > 1e-4 ? (img.rgb / img.a) : float3(0.0);
        float edge = (1.0 - smoothstep(0.70, 0.96, a)) * smoothstep(0.01, 0.08, a);
        if (edge <= 0.001) { return float4(orig * outA, outA); }
        float nw = nearBlur.a;
        float fw = farBlur.a;
        float3 fg = orig;
        float conf = 0.0;
        if (nw > 0.02) {
          fg = nearBlur.rgb / nw;
          conf = smoothstep(0.02, 0.15, nw);
        } else if (fw > 0.005) {
          fg = farBlur.rgb / fw;
          conf = smoothstep(0.005, 0.08, fw);
        }
        float mixAmt = edge * conf * 0.88;
        float3 clean = mix(orig, fg, mixAmt);
        return float4(clean * outA, outA);
      }
    }
    """
    return try? CIKernel.kernels(withMetalString: source).compactMap { $0 as? CIColorKernel }.first
  }()

  /// Applies GPU 2-scale foreground color decontamination to a Remove BG cutout (`image` masked by `mask`), stripping
  /// bright-wall / green-screen halo spill from semi-transparent hair and fur fringes while leaving solid interiors
  /// (`alpha >= 0.96`) untouched. Used strictly for Remove BG cutouts (never shape masks or transitions).
  public static func decontaminate(_ image: CIImage, mask: CIImage) -> CIImage {
    let e = image.extent
    guard !e.isInfinite, e.width > 1, e.height > 1 else {
      return image.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: mask])
    }
    let m = mask.composited(over: CIImage(color: .black).cropped(to: e)).cropped(to: e)
    guard let isolate = deconSolidKernel, let composite = deconCompositeKernel else {
      return image.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: m]).cropped(to: e)
    }
    let k = max(0.5, min(2.0, Double(max(e.width, e.height)) / 1080.0))
    let eroded = m.clampedToExtent()
      .applyingFilter("CIMorphologyMinimum", parameters: [kCIInputRadiusKey: max(1.0, 1.5 * k)])
      .cropped(to: e)
    guard let solid = isolate.apply(extent: e, arguments: [image, eroded]) else {
      return image.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: m]).cropped(to: e)
    }
    let clampedSolid = solid.clampedToExtent()
    let near = clampedSolid.applyingGaussianBlur(sigma: 4.0 * k).cropped(to: e)
    let far = clampedSolid.applyingGaussianBlur(sigma: 16.0 * k).cropped(to: e)
    return (composite.apply(extent: e, arguments: [image, m, near, far])
      ?? image.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: m]))
      .cropped(to: e)
  }

  public static func composite(_ image: CIImage, mask: CIImage, look: EditDocument.ClipBackground, scale: Double, t: Double = 0, picture: CIImage? = nil) -> CIImage {
    painting.lock(); defer { painting.unlock() }
    let e = image.extent, me = mask.extent
    guard me.width > 0, me.height > 0 else { return image }
    let m = mask.transformed(by: CGAffineTransform(translationX: -me.minX, y: -me.minY)
      .concatenating(CGAffineTransform(scaleX: e.width / me.width, y: e.height / me.height))
      .concatenating(CGAffineTransform(translationX: e.minX, y: e.minY)))
    var ground: CIImage
    if let picture {
      ground = painter.covering(picture, frame: e)
    } else {
      ground = painter.ground(look.background, pattern: look.pattern, patternColor: look.patternColor, footage: image, frame: e, scale: scale, t: t)
    }
    // Stroke: round what's kept, over what goes behind, under the cut-out (as the render)
    if let outline = CutoutOutline.drawn(look.outline, mask: m.cropped(to: e), image: image.cropped(to: e)) { ground = outline.composited(over: ground) }
    return Cutout.decontaminate(image, mask: m).composited(over: ground).cropped(to: e)
  }

  /// `image` cut out by `mask` (stretched over it) with nothing behind: what's taken away is see-through, so the picture
  /// under it shows there, its Stroke drawn round what's kept, under it. The editor's preview draws an overlay's cut-out
  /// with this; the render's is Renderer.overlayCutOut.
  public static func cutOut(_ image: CIImage, mask: CIImage, outline: EditDocument.Outline?) -> CIImage {
    let e = image.extent, me = mask.extent
    guard me.width > 0, me.height > 0, e.width > 0, e.height > 0, !e.isInfinite else { return image }
    let m = mask.transformed(by: CGAffineTransform(translationX: -me.minX, y: -me.minY)
      .concatenating(CGAffineTransform(scaleX: e.width / me.width, y: e.height / me.height))
      .concatenating(CGAffineTransform(translationX: e.minX, y: e.minY)))
    var out = Cutout.decontaminate(image, mask: m)
    if let drawn = CutoutOutline.drawn(outline, mask: m.cropped(to: e), image: image.cropped(to: e)) { out = out.composited(over: drawn) }
    return out.cropped(to: e)
  }
}

// MARK: - the brush (Custom removal)

/// Where a brush stroke has moved to through the clip, and how it has grown and turned: it's painted on one frame, then
/// follows what it covered (the patch under it found again frame by frame, StrokeTracker). Kept next to the masks
/// (cutouts/<clip>/<stroke id>.vastroke) and reaching the render through `media` as "stroke:<clip>:<id>"; without one the
/// stroke stays where it was painted.
public struct StrokeTrack: Codable, Sendable, Equatable {
  /// Source seconds, rising.
  public var times: [Double]
  /// How far its middle has moved at each time: shares of the frame's width and height (y down).
  public var x: [Double], y: [Double]
  /// How much bigger it has grown at each time (1: as painted) and how far it has turned (degrees, clockwise), about
  /// `center`, its middle on the frame it was painted on ([x, y], shares of the frame, y down): what's brushed growing as
  /// it comes at the camera, turning as it's turned. Nil in a track made before these were followed: it only moves.
  public var scale: [Double]?, turn: [Double]?
  public var center: [Double]?
  /// A Quick brush stroke's kept shape worked out again on each frame: its outline there as `Stroke.fill` holds one
  /// (closed loops, shares of the frame, y down), one for each time; nil at a time where it wasn't found again (and on
  /// the frame it was painted on), where the stroke's own outline is moved, grown and turned as before; empty (`[]`) at a
  /// time where the tracked thing has left the frame, so nothing is painted for this stroke there.
  /// Nil in a track made before this, or for a stroke that isn't Quick brush.
  public var shapes: [[[[Double]]]?]?

  /// Optional soft 8-bit alpha mattes (`w × h`, rows top-first, one per entry in `times`) persisted alongside
  /// the `.vastroke` JSON in a `.vasmatte` (`MaskFile`) sidecar. Not encoded in JSON.
  public struct MatteFrames: Sendable {
    public let w: Int, h: Int
    public let frames: [[UInt8]]
    public init(w: Int, h: Int, frames: [[UInt8]]) { self.w = w; self.h = h; self.frames = frames }
  }
  public var pendingMattes: MatteFrames?

  private final class MatteBox: @unchecked Sendable {
    private let lock = NSLock()
    private let file: MaskFile
    init(_ file: MaskFile) { self.file = file }
    func image(at t: Double) -> CIImage? {
      lock.withLock {
        let clamped = min(max(t, file.from), file.to)
        return file.image(at: clamped)
      }
    }
  }
  private var loadedMatte: MatteBox?

  private enum CodingKeys: String, CodingKey { case times, x, y, scale, turn, center, shapes }

  public static func == (lhs: StrokeTrack, rhs: StrokeTrack) -> Bool {
    lhs.times == rhs.times && lhs.x == rhs.x && lhs.y == rhs.y
      && lhs.scale == rhs.scale && lhs.turn == rhs.turn
      && lhs.center == rhs.center && lhs.shapes == rhs.shapes
  }

  public init(times: [Double], x: [Double], y: [Double], scale: [Double]? = nil, turn: [Double]? = nil, center: [Double]? = nil,
              shapes: [[[[Double]]]?]? = nil, pendingMattes: MatteFrames? = nil) {
    self.times = times; self.x = x; self.y = y; self.scale = scale; self.turn = turn; self.center = center
    self.shapes = shapes; self.pendingMattes = pendingMattes
  }

  /// Whether this track carries a soft 8-bit alpha matte (either loaded from its `.vasmatte` sidecar or pending write).
  public var hasSoftMatte: Bool { loadedMatte != nil || pendingMattes != nil }

  /// The soft 8-bit alpha matte at source time `t` (clamped to the track's ends), or `nil` for vector-only tracks.
  public func matteImage(at t: Double) -> CIImage? {
    if let loadedMatte { return loadedMatte.image(at: t) }
    guard let pending = pendingMattes, pending.w > 0, pending.h > 0,
          pending.frames.count == times.count, !times.isEmpty else { return nil }
    var lo = 0, hi = times.count - 1
    while lo < hi { let mid = (lo + hi) / 2; if times[mid] < t { lo = mid + 1 } else { hi = mid } }
    let i = lo > 0 && abs(times[lo - 1] - t) <= abs(times[lo] - t) ? lo - 1 : lo
    let bytes = pending.frames[i]
    guard bytes.count == pending.w * pending.h else { return nil }
    return CIImage(bitmapData: Data(bytes), bytesPerRow: pending.w,
                   size: CGSize(width: pending.w, height: pending.h), format: .L8, colorSpace: nil)
  }

  /// Companion soft alpha sidecar URL (`<stroke>.vastroke.vasmatte`) stored next to a `.vastroke` track.
  public static func matteURL(for trackURL: URL) -> URL { trackURL.appendingPathExtension("vasmatte") }

  /// Removes a `.vastroke` file and its companion `.vasmatte` soft alpha sidecar (if any).
  public static func remove(_ trackURL: URL) {
    try? FileManager.default.removeItem(at: trackURL)
    try? FileManager.default.removeItem(at: matteURL(for: trackURL))
  }

  /// The kept shape worked out on the frame nearest source time t (`shapes`), and which frame that is; nil where none was
  /// worked out there (fall back to the moved outline). Empty `loops` (`[]`) means the tracked thing is absent on that
  /// frame and nothing should be painted for this stroke.
  public func shape(at t: Double) -> (frame: Int, loops: [[[Double]]])? {
    guard let shapes, shapes.count == times.count, !times.isEmpty else { return nil }
    var lo = 0, hi = times.count - 1
    while lo < hi { let mid = (lo + hi) / 2; if times[mid] < t { lo = mid + 1 } else { hi = mid } }
    let i = lo > 0 && abs(times[lo - 1] - t) <= abs(times[lo] - t) ? lo - 1 : lo
    // (past the ends, the end's: as the move is held)
    guard let loops = shapes[i] else { return nil }
    return (i, loops)
  }

  /// Where it is at a moment: how far its middle has moved (shares of the frame), how much bigger it is and how far it
  /// has turned (degrees, clockwise) about `center` (shares of the frame; nil: it only moves).
  public struct Place: Equatable, Sendable {
    public var offset: CGPoint, scale: Double, turn: Double, center: CGPoint?
    public static let still = Place(offset: .zero, scale: 1, turn: 0, center: nil)
  }

  /// How far it has moved at source time t, in between two times blended; the ends held.
  public func offset(at t: Double) -> CGPoint {
    guard times.count == x.count, times.count == y.count, let k = blendAt(t) else { return .zero }
    return CGPoint(x: blend(x, k), y: blend(y, k))
  }

  /// Where it is at source time t (`offset`, and how it has grown and turned), in between two times blended; the ends held.
  public func place(at t: Double) -> Place {
    guard times.count == x.count, times.count == y.count, let k = blendAt(t) else { return .still }
    var p = Place(offset: CGPoint(x: blend(x, k), y: blend(y, k)), scale: 1, turn: 0, center: nil)
    if let s = scale, let r = turn, let c = center, s.count == times.count, r.count == times.count, c.count == 2 {
      p.scale = max(0.05, blend(s, k)); p.turn = blend(r, k); p.center = CGPoint(x: c[0], y: c[1])
    }
    return p
  }

  /// The two times either side of t and how far between them (both the same at the ends).
  private func blendAt(_ t: Double) -> (lo: Int, hi: Int, k: Double)? {
    guard let first = times.first, let last = times.last else { return nil }
    if t <= first { return (0, 0, 0) }
    if t >= last { return (times.count - 1, times.count - 1, 0) }
    var lo = 0, hi = times.count - 1
    while hi - lo > 1 { let mid = (lo + hi) / 2; if times[mid] <= t { lo = mid } else { hi = mid } }
    return (lo, hi, (t - times[lo]) / max(1e-9, times[hi] - times[lo]))
  }
  private func blend(_ v: [Double], _ at: (lo: Int, hi: Int, k: Double)) -> Double { v[at.lo] + (v[at.hi] - v[at.lo]) * at.k }

  public static func read(_ url: URL) -> StrokeTrack? {
    guard let data = try? Data(contentsOf: url),
          var track = try? JSONDecoder().decode(StrokeTrack.self, from: data) else { return nil }
    let mattePath = matteURL(for: url)
    if FileManager.default.fileExists(atPath: mattePath.path), let file = try? MaskFile(mattePath) {
      track.loadedMatte = MatteBox(file)
    }
    return track
  }

  public func write(_ url: URL) throws {
    let matteDest = Self.matteURL(for: url)
    if let pending = pendingMattes, pending.w > 0, pending.h > 0,
       pending.frames.count == times.count, !times.isEmpty {
      let tmp = matteDest.appendingPathExtension("tmp")
      let writer = try MaskFile.Writer(tmp, w: pending.w, h: pending.h)
      do {
        for (i, frame) in pending.frames.enumerated() {
          try writer.add(frame, time: times[i])
        }
        try writer.finish()
      } catch {
        writer.cancel()
        throw error
      }
      try? FileManager.default.removeItem(at: matteDest)
      try FileManager.default.moveItem(at: tmp, to: matteDest)
    } else {
      try? FileManager.default.removeItem(at: matteDest)
    }
    try JSONEncoder().encode(self).write(to: url, options: .atomic)
  }
}

extension Cutout {
  /// The media key a stroke's track goes by.
  public static func strokeKey(clip: String, id: String) -> String { "stroke:\(clip):\(id)" }
  /// The brush's soft edge: a share of its width.
  static let feather = 0.12
  /// A Brush stroke's shape is drawn this wide (its edge is soft, so a small one stretched over the frame looks the same).
  static let brushSide = 512
  /// A snapped outline's (`Stroke.fill`, Quick brush and Quick erase) is drawn at the frame's own size, up to this on its
  /// long side (a photo's outline is found as fine as this, `QuickBrush.fineSide`; a clip's on its frame read small,
  /// smoothed, `QuickBrush.smoothed`), and not softened: cut on the thing's own edge. Drawn 512 wide and stretched, as a
  /// Brush stroke is, its edge was 5–6 px soft at 1080 × 1920 and more on a 1920-wide frame.
  static let fillSide = Double(QuickBrush.fineSide)
  /// The size a stroke's shape is drawn at for a frame `size`: a snapped outline the frame's own (`fillSide` at most), a
  /// Brush stroke `brushSide` wide, as tall as the frame's shape.
  static func shapeSize(_ s: EditDocument.Stroke, frame size: CGSize) -> (w: Int, h: Int) {
    let fw = max(1, Double(size.width)), fh = max(1, Double(size.height))
    guard s.fill?.isEmpty == false else { return (brushSide, max(1, Int((Double(brushSide) * fh / fw).rounded()))) }
    let k = min(1, fillSide / max(fw, fh))
    return (max(1, Int((fw * k).rounded())), max(1, Int((fh * k).rounded())))
  }
  /// The most the drawn shapes kept may take (bytes, a byte a pixel): a snapped outline at 1080 × 1920 is 2 MB.
  static let shapeBudget = 96 << 20

  private static let shapes = NSLock()
  nonisolated(unsafe) private static var shapeCache: [String: CIImage] = [:]
  nonisolated(unsafe) private static var shapeBytes = 0
  private static let graySpace = CGColorSpaceCreateDeviceGray()
  public static let maskContext = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])

  /// Draws `s` into `baseAddress` (`w × h` single-channel grey bytes, rows top first, hard-edged).
  private static func drawStroke(_ s: EditDocument.Stroke, into baseAddress: UnsafeMutableRawPointer?, w: Int, h: Int) {
    guard let ctx = CGContext(data: baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                              space: graySpace, bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
    // rows top first in memory: Core Graphics draws y up from the last row, so flip it
    ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)
    ctx.setStrokeColor(gray: 1, alpha: 1); ctx.setFillColor(gray: 1, alpha: 1)
    ctx.setLineCap(.round); ctx.setLineJoin(.round)
    // Quick brush: what it snapped to, filled
    if let fill = s.fill, !fill.isEmpty {
      for loop in fill {
        let pts = loop.compactMap { $0.count >= 2 ? CGPoint(x: $0[0] * Double(w), y: $0[1] * Double(h)) : nil }
        guard pts.count > 2 else { continue }
        ctx.addLines(between: pts); ctx.closePath()
      }
      ctx.fillPath(using: .evenOdd)
      return
    }
    let width = max(1, s.size * Double(w))
    ctx.setLineWidth(width)
    let pts = s.points.compactMap { $0.count >= 2 ? CGPoint(x: $0[0] * Double(w), y: $0[1] * Double(h)) : nil }
    guard let first = pts.first else { return }
    ctx.fillEllipse(in: CGRect(x: first.x - width / 2, y: first.y - width / 2, width: width, height: width))
    guard pts.count > 1 else { return }
    ctx.addLines(between: pts)
    ctx.strokePath()
  }

  /// A stroke drawn at `w` × `h` (grey, white where it went, rows top first), hard-edged.
  public static func strokeBytes(_ s: EditDocument.Stroke, w: Int, h: Int) -> [UInt8] {
    var out = [UInt8](repeating: 0, count: w * h)
    out.withUnsafeMutableBytes { drawStroke(s, into: $0.baseAddress, w: w, h: h) }
    return out
  }

  /// Same as `strokeBytes`, written directly into `Data` so `CIImage(bitmapData:)` avoids a 2 MB copy on every 1080p frame.
  static func strokeData(_ s: EditDocument.Stroke, w: Int, h: Int) -> Data {
    var data = Data(count: w * h)
    data.withUnsafeMutableBytes { drawStroke(s, into: $0.baseAddress, w: w, h: h) }
    return data
  }

  /// A stroke as a mask over a frame `size` (`shapeSize` big, y up from 0); made once. A Brush stroke's edge is soft (a
  /// share of its width, `feather`); a snapped outline's is the outline's own, drawn at the frame's size (Core Graphics'
  /// antialiasing, a pixel), so it isn't stretched soft.
  static func strokeShape(_ s: EditDocument.Stroke, frame size: CGSize) -> CIImage {
    let (w, h) = shapeSize(s, frame: size)
    let snapped = s.fill?.isEmpty == false
    let key = "\(s.id)\(snapped ? "#fill" : "")@\(w)x\(h)"
    shapes.lock(); defer { shapes.unlock() }
    if let c = shapeCache[key] { return c }
    let hard = CIImage(bitmapData: strokeData(s, w: w, h: h), bytesPerRow: w, size: CGSize(width: w, height: h), format: .L8, colorSpace: nil)
    let img: CIImage
    if snapped {
      img = hard
    } else {
      let e = hard.extent
      let soft = hard.clampedToExtent().applyingGaussianBlur(sigma: max(0.5, s.size * Double(w) * feather / 2)).cropped(to: e)
      // rendered once, so each frame only moves it
      var out = Data(count: w * h)
      out.withUnsafeMutableBytes { maskContext.render(soft, toBitmap: $0.baseAddress!, rowBytes: w, bounds: e, format: .L8, colorSpace: nil) }
      img = CIImage(bitmapData: out, bytesPerRow: w, size: CGSize(width: w, height: h), format: .L8, colorSpace: nil)
    }
    if shapeCache.count >= 200 || shapeBytes + w * h > shapeBudget { shapeCache.removeAll(); shapeBytes = 0 }
    shapeCache[key] = img
    shapeBytes += w * h
    return img
  }

  /// The latest frame's shape of each Quick brush stroke worked out on each frame (`StrokeTrack.shapes`), by stroke and
  /// the size it's drawn at (the preview's and the render's apart, so neither draws it again for the other's): a
  /// frame's shape drawn once while it shows (the preview paused, the render's passes), not kept for every frame (a clip of
  /// them would push the strokes' own shapes out of `shapeCache` and redraw them all the time).
  nonisolated(unsafe) private static var frameShapes: [String: (frame: Int, image: CIImage)] = [:]

  /// A stroke's shape on one frame of its track (closed loops, as `Stroke.fill`), drawn as `strokeShape` draws a snapped
  /// outline: at the frame's own size (`shapeSize`), its edge the outline's.
  static func frameShape(_ s: EditDocument.Stroke, frame: Int, loops: [[[Double]]], size: CGSize) -> CIImage {
    var there = s
    there.fill = loops
    let (w, h) = shapeSize(there, frame: size)
    shapes.lock(); defer { shapes.unlock() }
    let key = "\(s.id)@\(w)x\(h)"
    if let c = frameShapes[key], c.frame == frame { return c.image }
    let img = CIImage(bitmapData: strokeData(there, w: w, h: h), bytesPerRow: w, size: CGSize(width: w, height: h), format: .L8, colorSpace: nil)
    if frameShapes.count > 32 { frameShapes.removeAll() }
    frameShapes[key] = (frame, img)
    return img
  }

  /// `mask` (its extent is the frame) with the strokes painted over it in order, each moved, grown and turned by its
  /// track at source time t (a pinned one, `follow` false, where it was painted, whatever track there is): Keep brings
  /// back what it covers, Erase takes it away. The same in the preview and the render.
  public static func brushed(_ mask: CIImage, strokes: [EditDocument.Stroke]?, at t: Double, track: (String) -> StrokeTrack?) -> CIImage {
    guard let strokes, !strokes.isEmpty else { return mask }
    let e = mask.extent
    guard e.width > 0, e.height > 0, e.width.isFinite, e.height.isFinite else { return mask }
    let black = CIImage(color: .black).cropped(to: e)
    var m = mask.composited(over: black)
    for s in strokes {
      let followed = s.follows ? track(s.id) : nil
      if s.reshapes, let soft = followed?.matteImage(at: t) {
        let se = soft.extent
        if se.width > 0, se.height > 0 {
          let placed = soft.transformed(by: CGAffineTransform(scaleX: e.width / se.width, y: e.height / se.height)
            .concatenating(CGAffineTransform(translationX: e.minX, y: e.minY))).composited(over: black)
          m = s.erase == true
            ? placed.applyingFilter("CIColorInvert").applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: m])
            : placed.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: m])
          m = m.cropped(to: e)
          continue
        }
      }
      // a Quick brush stroke's shape worked out on this frame: painted as it is there, not moved (empty: left the frame);
      // an exact outline's own is painted, even where an older track holds shapes worked out for it
      if s.reshapes, let found = followed?.shape(at: t) {
        if found.loops.isEmpty { continue }
        let shape = frameShape(s, frame: found.frame, loops: found.loops, size: e.size)
        let placed = shape.transformed(by: CGAffineTransform(scaleX: e.width / shape.extent.width, y: e.height / shape.extent.height)
          .concatenating(CGAffineTransform(translationX: e.minX, y: e.minY))).composited(over: black)
        m = s.erase == true
          ? placed.applyingFilter("CIColorInvert").applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: m])
          : placed.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: m])
        m = m.cropped(to: e)
        continue
      }
      let shape = strokeShape(s, frame: e.size), at = followed?.place(at: t) ?? .still
      var xf = CGAffineTransform(scaleX: e.width / shape.extent.width, y: e.height / shape.extent.height)
      if let c = at.center, at.scale != 1 || at.turn != 0 {
        // grown and turned about its middle where it was painted (y up here: clockwise on the frame is a negative turn)
        let cx = c.x * e.width, cy = (1 - c.y) * e.height
        xf = xf.concatenating(CGAffineTransform(translationX: -cx, y: -cy))
          .concatenating(CGAffineTransform(scaleX: at.scale, y: at.scale))
          .concatenating(CGAffineTransform(rotationAngle: -at.turn * .pi / 180))
          .concatenating(CGAffineTransform(translationX: cx, y: cy))
      }
      let placed = shape.transformed(by: xf.concatenating(CGAffineTransform(translationX: e.minX + at.offset.x * e.width, y: e.minY - at.offset.y * e.height)))
        .composited(over: black)
      if s.erase == true {
        m = placed.applyingFilter("CIColorInvert").applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: m])
      } else {
        m = placed.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: m])
      }
      m = m.cropped(to: e)
    }
    return m
  }
}

/// Follows a stroke through the clip: the clip read small (480 px), and what the stroke covers found again in each next
/// frame (the patch under it matched, to a part of a pixel), out from the frame it was painted on both ways, then held
/// steady (the mean of the frames either side), so the brushed part's edge doesn't shake. Measured against Vision's
/// optical flow and its object tracker: the flow fell a third short of a moving hand-sized patch, the tracker drifted.
/// It also follows the patch growing, shrinking and turning about its middle: each frame, how much it grew and turned is
/// read off the covered pixels a little bigger, smaller and turned each way, and kept only where it then matches better
/// than as it was.
public enum StrokeTracker {
  /// How big the frames are read: the long side.
  public static let side = 480.0
  /// Frames either side for the steadying mean.
  static let reach = 2
  /// Clips longer than this (seconds) stream frames on demand instead of decoding the entire clip into RAM at once.
  /// A 528 s clip at 30 fps holds ~15,800 frames (~8 GB uncompressed BGRA).
  public static let streamingDurationThreshold = 8.0

  /// The stroke's track over the clip's source seconds from…to (`rotate`: the edit's extra turn). `progress` hears 0…1.
  public static func track(_ clip: URL, from: Double, to: Double, rotate: Int = 0, stroke: EditDocument.Stroke,
                           progress: (@Sendable (Double) -> Void)? = nil) async throws -> StrokeTrack {
    if max(0.1, to - from) > Self.streamingDurationThreshold {
      return try await trackStreaming(clip, from: from, to: to, rotate: rotate, stroke: stroke, progress: progress)
    }
    // Quick brush: its shape worked out on each frame too, after the track (StrokeShapes.swift); an exact outline (no
    // scribble) is only moved, grown and turned, as given.
    let reshaped = stroke.reshapes
    if reshaped, let customTrack = CoreExtensions.cutout.trackStroke,
       let tracked = try await customTrack(CoreExtensions.CutoutStrokeRequest(
         clip: clip, from: from, to: to, rotate: rotate, stroke: stroke, progress: progress
       )) {
      return tracked
    }
    let (frames, w, h) = try await read(clip, from: from, to: to, rotate: rotate, maxSide: Self.side) { progress?($0 * 0.3) }
    guard !frames.isEmpty else { throw RenderError("no frames in that part of the clip") }
    let start = frames.indices.min { abs(frames[$0].t - stroke.t) < abs(frames[$1].t - stroke.t) }!
    let r = { (v: Double) in (v * 100000).rounded() / 100000 }
    // On-device arbitrary-object video tracking: prefer EdgeTAM (crisp arbitrary-object masks), falling back to
    // Vision/Patch whenever models are absent.
    if reshaped, EdgeTAMTracker.isAvailable {
      let isLand = QuickBrush.picture(frames[start].buffer, w: w, h: h).map { keepsLand(stroke, picture: $0, subjects: nil) } ?? false
      if !isLand,
         let trackedShapes = try EdgeTAMTracker.track(frames: frames, w: w, h: h, start: start, stroke: stroke,
                                                      progress: { progress?(0.3 + 0.7 * $0) }) {
        let zeros = [Double](repeating: 0, count: frames.count)
        let ones = [Double](repeating: 1, count: frames.count)
        return StrokeTrack(times: frames.map { r($0.t) }, x: zeros, y: zeros, scale: ones, turn: zeros,
                           center: [0.5, 0.5], shapes: trackedShapes)
      }
    }
    let patch = Patch(Cutout.strokeBytes(stroke, w: w, h: h), w: w, h: h)
    let greys = frames.map { grey($0.buffer, w: w, h: h) }
    var places = [Patch.Place](repeating: .still, count: frames.count)
    var done = 0
    // out from the painted frame: forward, then back; each frame matched against an anchor a few frames back (renewed
    // every `Patch.renew`), against which a slow growth or turn has added up to something it can see
    for way in [Array(start..<frames.count), Array((0...start).reversed())] {
      var anchor = way[0]
      for (a, b) in zip(way, way.dropFirst()) {
        try Task.checkCancellation()
        places[b] = patch.step(greys[anchor], greys[b], anchor: places[anchor], at: places[a])
        if abs(b - anchor) >= Patch.renew { anchor = b }
        done += 1
        progress?(0.3 + (reshaped ? 0.35 : 0.7) * Double(done) / Double(max(1, frames.count - 1)))
      }
    }
    // steadied, still nought (as painted) on the painted frame
    let sx = steady(places.map(\.x)), sy = steady(places.map(\.y)), ss = steady(places.map(\.scale)), st = steady(places.map(\.turn))
    let ox = sx[start], oy = sy[start], os = ss[start], ot = st[start]
    var track = StrokeTrack(times: frames.map { r($0.t) }, x: sx.map { r(($0 - ox) / Double(w)) }, y: sy.map { r(($0 - oy) / Double(h)) },
                            scale: ss.map { r($0 / max(1e-6, os)) }, turn: st.map { (($0 - ot) * 1000).rounded() / 1000 },
                            center: [r((patch.center.x + 0.5) / Double(w)), r((patch.center.y + 0.5) / Double(h))])
    if reshaped {
      track.shapes = try shapes(stroke, frames: frames, w: w, h: h, start: start, track: track,
                                progress: { progress?(0.65 + 0.35 * $0) })
    }
    return track
  }

  /// A frame's brightness, 0…255, rows top first (accelerated via vImage/vDSP so Debug and Release stay fast).
  static func grey(_ pb: CVPixelBuffer, w: Int, h: Int) -> [Float] {
    CVPixelBufferLockBaseAddress(pb, .readOnly); defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
    var out = [Float](repeating: 0, count: w * h)
    guard let base = CVPixelBufferGetBaseAddress(pb) else { return out }
    let row = CVPixelBufferGetBytesPerRow(pb)
    var l8 = [UInt8](repeating: 0, count: w * h)
    var coeffs: [Int16] = [114, 587, 299, 0]   // B, G, R, A -> Rec.601 luma
    var src = vImage_Buffer(data: base, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: row)
    let ok = l8.withUnsafeMutableBytes { dst in
      var d = vImage_Buffer(data: dst.baseAddress, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w)
      return vImageMatrixMultiply_ARGB8888ToPlanar8(&src, &d, &coeffs, 1000, nil, 0, vImage_Flags(kvImageNoFlags)) == kvImageNoError
    }
    if ok {
      vDSP.convertElements(of: l8, to: &out)
      return out
    }
    let bytes = base.assumingMemoryBound(to: UInt8.self)
    for y in 0..<h {
      let r = bytes + y * row
      for x in 0..<w { out[y * w + x] = 0.114 * Float(r[x * 4]) + 0.587 * Float(r[x * 4 + 1]) + 0.299 * Float(r[x * 4 + 2]) }
    }
    return out
  }

  /// What the stroke covers (with a little round it), found again in the next frame: where, how big and how turned it
  /// differs least (the sum of absolute differences), its place to a part of a pixel.
  struct Patch {
    static let reach = 12, margin = 8
    /// How many frames on the anchor it's matched against is renewed.
    static let renew = 8
    /// Each frame, how much bigger or smaller (a share) and how far turned (degrees) is tried either way; what's found
    /// is between, to a part of that (a parabola through the three).
    static let grow = 0.03, turnStep = 2.5
    /// How sharply the difference must rise either side for a size or turn to be read off it (a share of the difference).
    static let sharp: Float = 0.05
    /// How much the covered pixels must differ from their neighbours (0…255, on the frame read small) for a size or turn
    /// to be read off them at all: a plain card, a wall, has nothing to show either by, and would only wander.
    static let texture: Float = 6
    /// How much weaker the patch's brightness may change along it than across it (`grain`'s ratio) for it to be taken as
    /// a plain straight edge: Harris's corner measure takes a corner from about 0.04–0.06. On one, a match along the edge
    /// is as good anywhere (the aperture problem): a small stroke on a black microphone's top edge slid 50–97 px along
    /// it, and grew 16–24 %, over a still shot.
    static let edge = 0.05
    /// The covered pixels with a little round them (for where it went), from the box's top left; the covered pixels alone
    /// (for how it grew and turned: what's round it doesn't); their middle (in pixels: pixel i's middle is at i).
    let points: [(x: Int, y: Int)]
    let inner: [(x: Int, y: Int)]
    let center: (x: Double, y: Double)
    let w: Int, h: Int

    /// Where it is in a frame: its middle moved by x, y pixels from where it was painted, `scale` times as big, turned
    /// `turn` degrees clockwise.
    struct Place: Equatable {
      var x = 0.0, y = 0.0, scale = 1.0, turn = 0.0
      static let still = Place()
      /// Moved only, to whole pixels.
      var whole: Bool { scale == 1 && turn == 0 && x == x.rounded() && y == y.rounded() }
    }

    init(_ shape: [UInt8], w: Int, h: Int) {
      self.w = w; self.h = h
      let count = w * h
      var covered: [Int] = []
      var sx = 0.0, sy = 0.0, n = 0.0
      var horiz = [Bool](repeating: false, count: count)
      var dilated = [Bool](repeating: false, count: count)
      let m = Self.margin
      shape.withUnsafeBufferPointer { sBuf in
        horiz.withUnsafeMutableBufferPointer { hBuf in
          for y in 0..<h {
            let row = y * w
            var run = -m - 1
            for x in 0..<w {
              let i = row + x
              if sBuf[i] > 127 {
                sx += Double(x); sy += Double(y); n += 1
                covered.append(i)
                run = x
              }
              if x - run <= m { hBuf[i] = true }
            }
            run = w + m + 1
            for x in stride(from: w - 1, through: 0, by: -1) {
              let i = row + x
              if sBuf[i] > 127 { run = x }
              if run - x <= m { hBuf[i] = true }
            }
          }
        }
        horiz.withUnsafeBufferPointer { hBuf in
          dilated.withUnsafeMutableBufferPointer { dBuf in
            for x in 0..<w {
              var run = -m - 1
              for y in 0..<h {
                let i = y * w + x
                if hBuf[i] { run = y }
                if y - run <= m { dBuf[i] = true }
              }
              run = h + m + 1
              for y in stride(from: h - 1, through: 0, by: -1) {
                let i = y * w + x
                if hBuf[i] { run = y }
                if run - y <= m { dBuf[i] = true }
              }
            }
          }
        }
      }
      var all: [Int] = []
      dilated.withUnsafeBufferPointer { dBuf in
        for i in 0..<count where dBuf[i] { all.append(i) }
      }
      center = n > 0 ? (sx / n, sy / n) : (Double(w) / 2, Double(h) / 2)
      // at most 2000 of each, evenly (all is already in sorted row-major index order)
      let every = max(1, (all.count + 1999) / 2000), inside = max(1, (covered.count + 1999) / 2000)
      points = stride(from: 0, to: all.count, by: every).map { (all[$0] % w, all[$0] / w) }
      inner = stride(from: 0, to: covered.count, by: inside).map { (covered[$0] % w, covered[$0] / w) }
    }

    /// Where each of `pts` is with the patch at `p` (its turn and size worked out once).
    func spots(_ pts: [(x: Int, y: Int)], _ p: Place) -> [(Double, Double)] {
      guard p.scale != 1 || p.turn != 0 else { return pts.map { (Double($0.x) + p.x, Double($0.y) + p.y) } }
      let a = p.turn * .pi / 180, c = cos(a) * p.scale, s = sin(a) * p.scale
      return pts.map { q in
        let dx = Double(q.x) - center.x, dy = Double(q.y) - center.y
        return (center.x + p.x + c * dx - s * dy, center.y + p.y + s * dx + c * dy)
      }
    }

    /// A frame's brightness at a point, between pixels blended; nil off it.
    func sample(_ f: [Float], _ x: Double, _ y: Double) -> Float? {
      guard x >= 0, y >= 0, x <= Double(w - 1), y <= Double(h - 1) else { return nil }
      let x0 = Int(x), y0 = Int(y), x1 = min(w - 1, x0 + 1), y1 = min(h - 1, y0 + 1)
      let fx = Float(x - Double(x0)), fy = Float(y - Double(y0))
      let top = f[y0 * w + x0] * (1 - fx) + f[y0 * w + x1] * fx, bottom = f[y1 * w + x0] * (1 - fx) + f[y1 * w + x1] * fx
      return top * (1 - fy) + bottom * fy
    }

    /// Frame a read once at the patch's place there, for every try in frame b to be compared with: its pixels' values
    /// (NaN off the frame), the whole patch's and the covered pixels'.
    struct Read { let place: Place; let points: [Float]; let inner: [Float] }
    func read(_ a: [Float], at p: Place) -> Read {
      func values(_ pts: [(x: Int, y: Int)]) -> [Float] {
        if p.whole {        // (whole pixels, as it always was: no blending)
          let ox = Int(p.x), oy = Int(p.y)
          return pts.map { q in let x = q.x + ox, y = q.y + oy; return x >= 0 && x < w && y >= 0 && y < h ? a[y * w + x] : .nan }
        }
        return spots(pts, p).map { sample(a, $0.0, $0.1) ?? .nan }
      }
      return Read(place: p, points: values(points), inner: values(inner))
    }

    /// How much frame a (as read) differs from frame b with the patch at `pb`: the mean over the pixels on both (infinite
    /// when fewer than a fifth are on patches of 120+ pixels, else fewer than half); `inside`: the covered pixels alone.
    func cost(_ ra: Read, _ b: [Float], _ pb: Place, inside: Bool = false) -> Float {
      let alone = inside && inner.count >= 16
      let pts = alone ? inner : points, va = alone ? ra.inner : ra.points
      let n = pts.count, w = self.w, h = self.h
      let need = n >= 120 ? n / 5 : n / 2
      return pts.withUnsafeBufferPointer { ptsBuf in
        va.withUnsafeBufferPointer { vaBuf in
          b.withUnsafeBufferPointer { bBuf in
            var sum: Float = 0, count = 0
            if pb.whole {
              let ox = Int(pb.x), oy = Int(pb.y)
              for i in 0..<n {
                let a = vaBuf[i]
                if a.isNaN { continue }
                let q = ptsBuf[i]
                let x = q.x + ox, y = q.y + oy
                if x < 0 || x >= w || y < 0 || y >= h { continue }
                sum += abs(a - bBuf[y * w + x]); count += 1
              }
            } else {
              let maxX = Double(w - 1), maxY = Double(h - 1)
              let scaledOrTurned = pb.scale != 1 || pb.turn != 0
              let rad = pb.turn * .pi / 180
              let cs = cos(rad) * pb.scale, sn = sin(rad) * pb.scale
              let cx = center.x, cy = center.y, px = pb.x, py = pb.y
              for i in 0..<n {
                let a = vaBuf[i]
                if a.isNaN { continue }
                let q = ptsBuf[i]
                let sx: Double, sy: Double
                if scaledOrTurned {
                  let dx = Double(q.x) - cx, dy = Double(q.y) - cy
                  sx = cx + px + cs * dx - sn * dy
                  sy = cy + py + sn * dx + cs * dy
                } else {
                  sx = Double(q.x) + px
                  sy = Double(q.y) + py
                }
                if sx < 0 || sy < 0 || sx > maxX || sy > maxY { continue }
                let x0 = Int(sx), y0 = Int(sy)
                let x1 = x0 + 1 < w ? x0 + 1 : x0
                let y1 = y0 + 1 < h ? y0 + 1 : y0
                let fx = Float(sx - Double(x0)), fy = Float(sy - Double(y0))
                let r0 = y0 * w, r1 = y1 * w
                let top = bBuf[r0 + x0] * (1 - fx) + bBuf[r0 + x1] * fx
                let bot = bBuf[r1 + x0] * (1 - fx) + bBuf[r1 + x1] * fx
                sum += abs(a - (top * (1 - fy) + bot * fy)); count += 1
              }
            }
            return count > need ? sum / Float(count) : .infinity
          }
        }
      }
    }

    /// How much the covered pixels differ from their neighbours in frame a (as read): the mean, each way.
    func texture(_ a: [Float], _ ra: Read) -> Float {
      var sum: Float = 0, count = 0
      for ((x, y), v) in zip(spots(inner, ra.place), ra.inner) where !v.isNaN {
        guard let right = sample(a, x + 1, y), let below = sample(a, x, y + 1) else { continue }
        sum += (abs(right - v) + abs(below - v)) / 2; count += 1
      }
      return count > 0 ? sum / Float(count) : 0
    }

    /// Which way the patch's brightness changes most in frame a (as read), and how much it changes the other way, from
    /// the mean of its pixels' slopes multiplied out each way (the structure tensor): `across`, a unit vector (x, y; y
    /// down) across an edge; `ratio`, the weaker way over the stronger (0: a straight edge alone, 1: as much both ways).
    /// Nil when nothing in it changes.
    func grain(_ a: [Float], _ ra: Read) -> (across: (x: Double, y: Double), ratio: Double)? {
      var xx = 0.0, yy = 0.0, xy = 0.0
      for (x, y) in spots(points, ra.place) {
        guard let l = sample(a, x - 1, y), let r = sample(a, x + 1, y), let u = sample(a, x, y - 1), let d = sample(a, x, y + 1) else { continue }
        let gx = Double(r - l) / 2, gy = Double(d - u) / 2
        xx += gx * gx; yy += gy * gy; xy += gx * gy
      }
      let half = (xx + yy) / 2, root = ((xx - yy) * (xx - yy) / 4 + xy * xy).squareRoot()
      guard half + root > 1e-6 else { return nil }
      let angle = atan2(2 * xy, xx - yy) / 2
      return ((cos(angle), sin(angle)), max(0, half - root) / (half + root))
    }

    /// Where the patch went in frame b, matched against frame a with the patch at `anchor` (a frame a few back), from
    /// `at` (where it was in the frame before b): its move found first at that size and turn, then, where the covered
    /// pixels have something in them, how much it grew and turned (each read off three tries, to a part of a step), then
    /// its move again at that size and turn; kept only when that matches better. On a plain straight edge (`grain`), only
    /// the move across it is kept: along it, and in size and turn, it holds still.
    func step(_ a: [Float], _ b: [Float], anchor: Place, at: Place) -> Place {
      // (an anchor that has only moved, in whole pixels, as it always was for a move alone: no blending)
      let ra = read(a, at: anchor.scale == 1 && anchor.turn == 0 ? Place(x: anchor.x.rounded(), y: anchor.y.rounded()) : anchor)
      let near = (Int(at.x.rounded()), Int(at.y.rounded()))
      let moved = search(ra, b, around: near, reach: Self.reach, scale: at.scale, turn: at.turn)
      guard moved.cost.isFinite else { return at }
      // an edge shows only how far it moved across itself: along it every place matches as well, and the search would
      // slide it there frame by frame (as it would grow or turn it), so it holds still that way
      if let g = grain(a, ra), g.ratio < Self.edge {
        let k = (moved.place.x - at.x) * g.across.x + (moved.place.y - at.y) * g.across.y
        return Place(x: at.x + k * g.across.x, y: at.y + k * g.across.y, scale: at.scale, turn: at.turn)
      }
      guard inner.count >= 16, texture(a, ra) >= Self.texture else { return moved.place }
      let here = moved.place
      // the difference a step either way and as it is; where its low point falls between (nothing when it hardly rises)
      func between(_ l: Float, _ c: Float, _ r: Float) -> Double? {
        guard l.isFinite, c.isFinite, r.isFinite else { return nil }
        let d = l - 2 * c + r
        guard d > Self.sharp * max(c, 1) else { return nil }
        return Double(max(-1, min(1, (l - r) / (2 * d))))
      }
      func inside(_ scale: Double, _ turn: Double) -> Float { cost(ra, b, Place(x: here.x, y: here.y, scale: scale, turn: turn), inside: true) }
      let c0 = inside(here.scale, here.turn)
      let k = between(inside(here.scale / (1 + Self.grow), here.turn), c0, inside(here.scale * (1 + Self.grow), here.turn)) ?? 0
      let d = between(inside(here.scale, here.turn - Self.turnStep), c0, inside(here.scale, here.turn + Self.turnStep)) ?? 0
      guard k != 0 || d != 0 else { return here }
      let scale = here.scale * pow(1 + Self.grow, k), turn = here.turn + d * Self.turnStep
      // its place again at that size and turn, and taken only when it matches better than as it was
      let again = search(ra, b, around: (Int(here.x.rounded()), Int(here.y.rounded())), reach: 2, scale: scale, turn: turn)
      guard again.cost.isFinite else { return here }
      return cost(ra, b, again.place, inside: true) < c0 ? again.place : here
    }

    /// The patch (frame a as read) looked for in b within `reach` of `around` at that size and turn: every other place
    /// first, then the places round the best of those; its place to a part of a pixel (where it was, when it's nowhere).
    func search(_ ra: Read, _ b: [Float], around: (Int, Int), reach r: Int, scale sc: Double, turn tu: Double) -> (place: Place, cost: Float) {
      let (ox, oy) = around, n = 2 * r + 3
      var costs = [Float](repeating: -1, count: n * n)
      func cost(_ sx: Int, _ sy: Int) -> Float {
        guard abs(sx) <= r + 1, abs(sy) <= r + 1 else { return .infinity }
        let key = (sy + r + 1) * n + sx + r + 1
        if costs[key] >= 0 { return costs[key] }
        let c = self.cost(ra, b, Place(x: Double(ox + sx), y: Double(oy + sy), scale: sc, turn: tu))
        costs[key] = c
        return c
      }
      var best = (0, 0), least = Float.infinity
      for sy in stride(from: -r, through: r, by: 2) { for sx in stride(from: -r, through: r, by: 2) where cost(sx, sy) < least { least = cost(sx, sy); best = (sx, sy) } }
      let coarse = best
      for sy in (coarse.1 - 1)...(coarse.1 + 1) { for sx in (coarse.0 - 1)...(coarse.0 + 1) where cost(sx, sy) < least { least = cost(sx, sy); best = (sx, sy) } }
      guard least.isFinite else { return (Place(x: Double(ox), y: Double(oy), scale: sc, turn: tu), .infinity) }
      // a parabola through the best and its neighbours, each way
      func part(_ l: Float, _ c: Float, _ r: Float) -> Double {
        guard l.isFinite, r.isFinite else { return 0 }
        let d = l - 2 * c + r
        return d > 0 ? Double(max(-0.5, min(0.5, (l - r) / (2 * d)))) : 0
      }
      let fx = part(cost(best.0 - 1, best.1), least, cost(best.0 + 1, best.1))
      let fy = part(cost(best.0, best.1 - 1), least, cost(best.0, best.1 + 1))
      return (Place(x: Double(ox + best.0) + fx, y: Double(oy + best.1) + fy, scale: sc, turn: tu), least)
    }
  }

  /// The mean over the frames either side (the ends repeat).
  static func steady(_ v: [Double]) -> [Double] {
    v.indices.map { i in
      let r = (i - reach)...(i + reach)
      return r.map { v[min(v.count - 1, max(0, $0))] }.reduce(0, +) / Double(r.count)
    }
  }

  /// The clip's frames from…to, upright and scaled to at most `maxSide` on the long edge (BGRA), at most 30 a second; their size.
  public static func read(_ clip: URL, from: Double, to: Double, rotate: Int, maxSide: Double = side,
                   progress: (Double) -> Void) async throws -> ([(t: Double, buffer: CVPixelBuffer)], Int, Int) {
    let asset = AVURLAsset(url: clip)
    guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw RenderError("no video in the clip") }
    let (natural, xf) = try await track.load(.naturalSize, .preferredTransform)
    let reader = try AVAssetReader(asset: asset)
    reader.timeRange = CMTimeRange(start: CMTime(seconds: max(0, from), preferredTimescale: 600), end: CMTime(seconds: to, preferredTimescale: 600))
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    output.alwaysCopiesSampleData = false
    reader.add(output)
    guard reader.startReading() else { throw reader.error ?? RenderError("couldn't read the clip") }
    let turn = xf.concatenating(CGAffineTransform(rotationAngle: CGFloat(rotate) * .pi / 180))
    let r = CGRect(origin: .zero, size: natural).applying(turn)
    let s = min(1, maxSide / max(abs(r.width), abs(r.height)))
    let w = max(2, Int((abs(r.width) * s).rounded())), h = max(2, Int((abs(r.height) * s).rounded()))
    let upright = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: natural.height)
      .concatenating(turn).concatenating(CGAffineTransform(translationX: -r.minX, y: -r.minY))
      .concatenating(CGAffineTransform(scaleX: s, y: s))
      .concatenating(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(h)))
    let ctx = Cutout.maskContext
    let pool = CutoutMaker.makePool(w: w, h: h)
    let plainUpright = rotate == 0 && xf.isIdentity
    let frame = CGRect(x: 0, y: 0, width: w, height: h)
    var out: [(t: Double, buffer: CVPixelBuffer)] = []
    while true {
      try Task.checkCancellation()
      let keepGoing: Bool = autoreleasepool {
        guard let sb = output.copyNextSampleBuffer() else { return false }
        guard let pb = CMSampleBufferGetImageBuffer(sb) else { return true }
        let t = CMSampleBufferGetPresentationTimeStamp(sb).seconds
        if let last = out.last, t - last.t < 1 / 31 { return true }
        guard let small = CutoutMaker.prepareUpright(pb, w: w, h: h, plainUpright: plainUpright, upright: upright, frame: frame, pool: pool, ctx: ctx) else { return true }
        out.append((t, small))
        progress(min(1, (t - from) / max(0.01, to - from)))
        return true
      }
      if !keepGoing { break }
    }
    if reader.status == .failed { throw reader.error ?? RenderError("couldn't read the clip") }
    return (out, w, h)
  }

  /// Constant-RAM streaming stroke tracker for long clips (> `streamingDurationThreshold` seconds).
  /// Never holds the whole clip's `CVPixelBuffer`s, `[Float]` luma arrays, or full-clip alpha mattes in memory:
  /// decodes frames one at a time forward and in bounded 3-second (~90-frame) chunks backward.
  static func trackStreaming(_ clip: URL, from: Double, to: Double, rotate: Int = 0, stroke: EditDocument.Stroke,
                             maxSide: Double = side,
                             progress: (@Sendable (Double) -> Void)? = nil) async throws -> StrokeTrack {
    let reader = try await StrokeFrameReader(clip: clip, from: from, to: to, rotate: rotate, maxSide: maxSide)
    guard let startFrame = try reader.readStartFrame(near: stroke.t) else {
      throw RenderError("no frames in that part of the clip")
    }
    let w = reader.w, h = reader.h
    let reshaped = stroke.reshapes
    let r = { (v: Double) in (v * 100000).rounded() / 100000 }

    if reshaped && EdgeTAMTracker.isAvailable {
      let isLand: Bool = autoreleasepool {
        QuickBrush.picture(startFrame.buffer, w: w, h: h).map { keepsLand(stroke, picture: $0, subjects: nil) } ?? false
      }
      if !isLand,
         let tracked = try EdgeTAMTracker.trackStreaming(
           startFrame: startFrame, w: w, h: h,
           estimatedCount: reader.estimatedFrameCount,
           stroke: stroke,
           streamForward: { body in try reader.streamForward(after: startFrame.t, body: body) },
           streamBackward: { body in try reader.streamBackward(before: startFrame.t, body: body) },
           progress: progress
         ) {
        let zeros = [Double](repeating: 0, count: tracked.times.count)
        let ones = [Double](repeating: 1, count: tracked.times.count)
        return StrokeTrack(times: tracked.times.map(r), x: zeros, y: zeros, scale: ones, turn: zeros,
                           center: [0.5, 0.5], shapes: tracked.shapes)
      }
    }

    // Streaming rigid Patch tracking (only 2 luma arrays live in RAM at once) + bounded chunk cache for `shapes`.
    let patch = Patch(Cutout.strokeBytes(stroke, w: w, h: h), w: w, h: h)
    let startGrey: [Float] = autoreleasepool { grey(startFrame.buffer, w: w, h: h) }
    let estSteps = max(1, reader.estimatedFrameCount - 1)
    let patchWeight = reshaped ? 0.5 : 1.0
    var done = 0

    var fwdTimes: [Double] = []
    var fwdPlaces: [Patch.Place] = []
    do {
      var anchorGrey = startGrey
      var anchorPlace = Patch.Place.still
      var prevPlace = Patch.Place.still
      var sinceAnchor = 0
      try reader.streamForward(after: startFrame.t) { t, pb in
        try Task.checkCancellation()
        let curGrey = grey(pb, w: w, h: h)
        let place = patch.step(anchorGrey, curGrey, anchor: anchorPlace, at: prevPlace)
        fwdTimes.append(t)
        fwdPlaces.append(place)
        prevPlace = place
        sinceAnchor += 1
        if sinceAnchor >= Patch.renew {
          anchorGrey = curGrey
          anchorPlace = place
          sinceAnchor = 0
        }
        done += 1
        progress?(min(1, Double(done) / Double(estSteps)) * patchWeight)
      }
    }

    var bwdTimes: [Double] = []
    var bwdPlaces: [Patch.Place] = []
    do {
      var anchorGrey = startGrey
      var anchorPlace = Patch.Place.still
      var prevPlace = Patch.Place.still
      var sinceAnchor = 0
      try reader.streamBackward(before: startFrame.t) { t, pb in
        try Task.checkCancellation()
        let curGrey = grey(pb, w: w, h: h)
        let place = patch.step(anchorGrey, curGrey, anchor: anchorPlace, at: prevPlace)
        bwdTimes.append(t)
        bwdPlaces.append(place)
        prevPlace = place
        sinceAnchor += 1
        if sinceAnchor >= Patch.renew {
          anchorGrey = curGrey
          anchorPlace = place
          sinceAnchor = 0
        }
        done += 1
        progress?(min(1, Double(done) / Double(estSteps)) * patchWeight)
      }
    }

    let totalCount = bwdTimes.count + 1 + fwdTimes.count
    var rawTimes: [Double] = []
    var places: [Patch.Place] = []
    rawTimes.reserveCapacity(totalCount)
    places.reserveCapacity(totalCount)
    for i in stride(from: bwdTimes.count - 1, through: 0, by: -1) {
      rawTimes.append(bwdTimes[i])
      places.append(bwdPlaces[i])
    }
    let start = rawTimes.count
    rawTimes.append(startFrame.t)
    places.append(.still)
    rawTimes.append(contentsOf: fwdTimes)
    places.append(contentsOf: fwdPlaces)

    let sx = steady(places.map(\.x)), sy = steady(places.map(\.y)), ss = steady(places.map(\.scale)), st = steady(places.map(\.turn))
    let ox = sx[start], oy = sy[start], os = ss[start], ot = st[start]
    var track = StrokeTrack(
      times: rawTimes.map(r),
      x: sx.map { r(($0 - ox) / Double(w)) },
      y: sy.map { r(($0 - oy) / Double(h)) },
      scale: ss.map { r($0 / max(1e-6, os)) },
      turn: st.map { (($0 - ot) * 1000).rounded() / 1000 },
      center: [r((patch.center.x + 0.5) / Double(w)), r((patch.center.y + 0.5) / Double(h))]
    )
    if reshaped {
      let cache = ChunkedFrameBuffer(reader: reader, times: rawTimes)
      track.shapes = try shapes(stroke, frameCount: rawTimes.count, bufferAt: { cache.buffer(at: $0) },
                                w: w, h: h, start: start, track: track,
                                progress: { progress?(0.5 + 0.5 * $0) })
    }
    return track
  }

  /// On-demand frame decoder for streaming stroke tracking: decodes 1 frame at a time forward and in bounded
  /// 3-second chunks backward so RAM stays flat regardless of clip length.
  private final class StrokeFrameReader {
    let asset: AVURLAsset
    let track: AVAssetTrack
    let from: Double
    let to: Double
    let w: Int
    let h: Int
    let upright: CGAffineTransform
    let plainUpright: Bool
    let frame: CGRect
    let pool: CVPixelBufferPool?
    let estimatedFrameCount: Int

    init(clip: URL, from: Double, to: Double, rotate: Int, maxSide: Double) async throws {
      let asset = AVURLAsset(url: clip)
      guard let track = try await asset.loadTracks(withMediaType: .video).first else {
        throw RenderError("no video in the clip")
      }
      let (natural, xf, nominalFPS) = try await track.load(.naturalSize, .preferredTransform, .nominalFrameRate)
      let turn = xf.concatenating(CGAffineTransform(rotationAngle: CGFloat(rotate) * .pi / 180))
      let r = CGRect(origin: .zero, size: natural).applying(turn)
      let s = min(1, maxSide / max(abs(r.width), abs(r.height)))
      let w = max(2, Int((abs(r.width) * s).rounded()))
      let h = max(2, Int((abs(r.height) * s).rounded()))
      let upright = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: natural.height)
        .concatenating(turn).concatenating(CGAffineTransform(translationX: -r.minX, y: -r.minY))
        .concatenating(CGAffineTransform(scaleX: s, y: s))
        .concatenating(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(h)))
      self.asset = asset
      self.track = track
      self.from = max(0, from)
      self.to = max(max(0, from), to)
      self.w = w
      self.h = h
      self.upright = upright
      self.plainUpright = rotate == 0 && xf.isIdentity
      self.frame = CGRect(x: 0, y: 0, width: w, height: h)
      self.pool = CutoutMaker.makePool(w: w, h: h, minCount: 4)
      let fps = min(30.0, max(1.0, Double(nominalFPS > 0 ? nominalFPS : 30)))
      self.estimatedFrameCount = max(1, Int((max(0.1, self.to - self.from) * fps).rounded()))
    }

    func decodeRange(start: Double, end: Double, onFrame: (Double, CVPixelBuffer) throws -> Bool) throws {
      guard end > start + 1e-5 else { return }
      let reader = try AVAssetReader(asset: asset)
      reader.timeRange = CMTimeRange(
        start: CMTime(seconds: max(0, start), preferredTimescale: 600),
        end: CMTime(seconds: max(start, end), preferredTimescale: 600)
      )
      let output = AVAssetReaderTrackOutput(
        track: track,
        outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
      )
      output.alwaysCopiesSampleData = false
      reader.add(output)
      guard reader.startReading() else { throw reader.error ?? RenderError("couldn't read the clip") }
      let ctx = Cutout.maskContext
      var cancelledEarly = false
      defer {
        if cancelledEarly || reader.status == .reading { reader.cancelReading() }
      }
      while true {
        try Task.checkCancellation()
        let keepGoing: Bool = try autoreleasepool {
          guard let sb = output.copyNextSampleBuffer() else { return false }
          guard let pb = CMSampleBufferGetImageBuffer(sb) else { return true }
          let t = CMSampleBufferGetPresentationTimeStamp(sb).seconds
          guard let small = CutoutMaker.prepareUpright(
            pb, w: w, h: h, plainUpright: plainUpright, upright: upright,
            frame: frame, pool: pool, ctx: ctx
          ) else { return true }
          return try onFrame(t, small)
        }
        if !keepGoing {
          cancelledEarly = reader.status == .reading
          break
        }
      }
      if !cancelledEarly && reader.status == .failed {
        throw reader.error ?? RenderError("couldn't read the clip")
      }
    }

    func readStartFrame(near target: Double) throws -> (t: Double, buffer: CVPixelBuffer)? {
      let clamped = min(to, max(from, target))
      for halfWindow in [0.5, 2.5, Double.infinity] {
        let winStart = halfWindow.isFinite ? max(from, clamped - halfWindow) : from
        let winEnd = halfWindow.isFinite ? min(to, clamped + halfWindow) : to
        var best: (t: Double, buffer: CVPixelBuffer)?
        var bestDiff = Double.infinity
        try decodeRange(start: winStart, end: winEnd) { t, pb in
          let d = abs(t - target)
          if d < bestDiff {
            bestDiff = d
            best = (t, pb)
          }
          // Once we've passed `target` and started getting farther away, stop decoding early.
          return !(t > target + 0.05 && best != nil)
        }
        if let best { return best }
        if !halfWindow.isFinite { break }
      }
      return nil
    }

    func streamForward(after startTime: Double, body: (Double, CVPixelBuffer) throws -> Void) throws {
      var lastT = startTime
      let minAfter = startTime + (1.0 / 62.0)
      try decodeRange(start: max(from, startTime), end: to) { t, pb in
        if t <= minAfter { return true }
        if t - lastT < (1.0 / 31.0) { return true }
        lastT = t
        try body(t, pb)
        return true
      }
    }

    func streamBackward(before startTime: Double, chunkSeconds: Double = 3.0,
                        body: (Double, CVPixelBuffer) throws -> Void) throws {
      var cursor = min(to, startTime)
      var upperBoundT = startTime - (1.0 / 62.0)
      while cursor > from + 1e-4 {
        try Task.checkCancellation()
        let chunkStart = max(from, cursor - chunkSeconds)
        let readEnd = (cursor == startTime) ? startTime : min(startTime, cursor + 0.05)
        try autoreleasepool {
          var chunk: [(t: Double, buffer: CVPixelBuffer)] = []
          try decodeRange(start: chunkStart, end: readEnd) { t, pb in
            guard t >= from - 1e-4 && t <= upperBoundT else { return true }
            if let last = chunk.last, t - last.t < (1.0 / 31.0) { return true }
            chunk.append((t, pb))
            return true
          }
          for i in stride(from: chunk.count - 1, through: 0, by: -1) {
            try Task.checkCancellation()
            let item = chunk[i]
            guard item.t <= upperBoundT else { continue }
            upperBoundT = item.t - (1.0 / 31.0)
            try autoreleasepool {
              try body(item.t, item.buffer)
            }
          }
        }
        cursor = chunkStart
      }
    }
  }

  /// Bounded 2-slot sliding frame cache (~2.0 s / ~60 frames per slot, ~60 MB peak) backing `StrokeTracker.shapes`
  /// on long clips when falling back from EdgeTAM to Vision/landscape reshaping.
  private final class ChunkedFrameBuffer {
    private struct Chunk {
      let startT: Double
      let endT: Double
      let frames: [(t: Double, buffer: CVPixelBuffer)]
    }

    private let reader: StrokeFrameReader
    private let times: [Double]
    private let chunkSeconds: Double
    private let lock = NSLock()
    private var chunks: [Chunk] = []
    private var lastIndex: Int?

    init(reader: StrokeFrameReader, times: [Double], chunkSeconds: Double = 2.0) {
      self.reader = reader
      self.times = times
      self.chunkSeconds = chunkSeconds
    }

    func buffer(at index: Int) -> CVPixelBuffer? {
      guard times.indices.contains(index) else { return nil }
      let targetT = times[index]
      lock.lock()
      defer { lock.unlock() }
      let movingBackward = lastIndex.map { index < $0 } ?? false
      lastIndex = index
      if let hit = findInCache(targetT) { return hit }

      let winStart: Double
      let winEnd: Double
      if movingBackward {
        winStart = max(reader.from, targetT - chunkSeconds)
        winEnd = min(reader.to + 0.05, targetT + 0.25)
      } else {
        winStart = max(reader.from, targetT - 0.25)
        winEnd = min(reader.to + 0.05, targetT + chunkSeconds)
      }
      var decoded: [(t: Double, buffer: CVPixelBuffer)] = []
      try? reader.decodeRange(start: winStart, end: winEnd) { t, pb in
        if let last = decoded.last, t - last.t < (1.0 / 31.0) { return true }
        decoded.append((t, pb))
        return true
      }
      guard !decoded.isEmpty else { return nil }
      let chunk = Chunk(startT: decoded.first!.t, endT: decoded.last!.t, frames: decoded)
      chunks.append(chunk)
      if chunks.count > 2 { chunks.removeFirst() }
      return nearest(in: chunk.frames, to: targetT)
    }

    private func findInCache(_ targetT: Double) -> CVPixelBuffer? {
      for chunk in chunks.reversed() {
        if targetT >= chunk.startT - 0.04 && targetT <= chunk.endT + 0.04,
           let pb = nearest(in: chunk.frames, to: targetT) {
          return pb
        }
      }
      return nil
    }

    private func nearest(in frames: [(t: Double, buffer: CVPixelBuffer)], to targetT: Double) -> CVPixelBuffer? {
      guard !frames.isEmpty else { return nil }
      var lo = 0, hi = frames.count - 1
      while lo < hi {
        let mid = (lo + hi) / 2
        if frames[mid].t < targetT { lo = mid + 1 } else { hi = mid }
      }
      var bestIdx = lo
      var bestDiff = abs(frames[lo].t - targetT)
      if lo > 0 {
        let d = abs(frames[lo - 1].t - targetT)
        if d < bestDiff { bestDiff = d; bestIdx = lo - 1 }
      }
      return bestDiff <= 0.06 ? frames[bestIdx].buffer : nil
    }
  }

}
