// Custom removal's Quick brush and Quick erase: a rough scribble, when the stroke ends, fills the whole thing under it,
// out to that thing's edges, on the frame it was painted on. All on the device.
//
// How the edges are found: the frame is read small (480 px on its long side) and softened a little, then filled out from
// the scribble's middle line, step by step to neighbouring pixels, where each step costs how much the colour changes
// beyond a small allowance for grain. The fill stops where the cost so far passes a limit, so it runs freely over an even
// or gently shaded surface and stops at a clear edge. The cut-out already there is an edge too: Quick brush only fills
// what's been taken away, and Quick erase only what's kept. What it found is saved on the stroke as its outline (`fill`),
// so the preview and the render paint it like any stroke, and it's followed through a video clip in the same way.
//
// On a busy picture (a building's rows of windows on a street, a clear bottle held in a hand) the fill runs out past the
// thing's edges somewhere. So: a Quick brush scribble lying mostly on something Apple's on-device cut-out sees standing
// out (`subjects`: a building, a bottle and the hand holding it) takes that whole thing, where the cut-out runs;
// and a fill that runs out over most of the frame is found again from the thing's own colours and the
// picture's edges, else cut back to where it stalled at a clear edge (`stall`), before the scribble stays as painted.
import Foundation
import Accelerate
import CoreGraphics
import CoreImage
import AVFoundation
import Vision

public enum QuickBrush {
  /// The frame's long side, in pixels, while finding the edges.
  public static let side = 480
  /// Colour change per step (RGB, 0…1, straight-line distance) that's grain, not an edge.
  static let grain: Float = 0.035
  /// How much edge the fill may cross before it stops (the steps' costs added up).
  static let limit: Float = 0.12
  /// A Quick brush fill bigger than this share of what's taken away (of the whole frame before there's a cut-out) is
  /// taken as one that leaked out past a faint edge or over a busy texture: the stroke stays as it was painted. (Quick
  /// erase only reaches what's kept, so it may take all of it.)
  static let leak = 2.0 / 3.0

  /// A frame to find edges on: its colours, 0…1, three a pixel, rows top first.
  public struct Picture: Sendable {
    public let rgb: [Float]
    public let w: Int, h: Int
    public init(rgb: [Float], w: Int, h: Int) { self.rgb = rgb; self.w = w; self.h = h }
  }

  /// The finer picture's long side, where the edge found on the small one is refined: a phone screenshot's own size or
  /// near it.
  public static let fineSide = 2048

  /// An upright picture (a photo), made at most `side` (or `longSide`) on its long side.
  public static func picture(_ image: CGImage, longSide: Int = side) -> Picture? {
    let k = min(1, Double(longSide) / Double(max(image.width, image.height)))
    let w = max(1, Int((Double(image.width) * k).rounded())), h = max(1, Int((Double(image.height) * k).rounded()))
    var px = [UInt8](repeating: 0, count: w * h * 4)
    let drawn = px.withUnsafeMutableBytes { buf -> Bool in
      guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
      ctx.interpolationQuality = .high
      ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))   // (rows come out top first)
      return true
    }
    guard drawn else { return nil }
    var rgb = [Float](repeating: 0, count: w * h * 3)
    for i in 0..<(w * h) { for c in 0..<3 { rgb[i * 3 + c] = Float(px[i * 4 + c]) / 255 } }
    return Picture(rgb: rgb, w: w, h: h)
  }

  /// A video clip's frame nearest source time t, upright (`rotate`: the edit's extra turn), small.
  public static func picture(_ clip: URL, at t: Double, rotate: Int = 0) async throws -> Picture {
    let (frames, w, h) = try await StrokeTracker.read(clip, from: max(0, t - 0.05), to: t + 0.1, rotate: rotate) { _ in }
    guard let f = frames.min(by: { abs($0.t - t) < abs($1.t - t) }) else { throw RenderError("no frame there in the clip") }
    guard let p = picture(f.buffer, w: w, h: h) else { throw RenderError("couldn't read the frame") }
    return p
  }

  /// A frame as `StrokeTracker.read` gives it (BGRA, `w` × `h`) as a picture (accelerated via vImage/vDSP).
  public static func picture(_ pb: CVPixelBuffer, w: Int, h: Int) -> Picture? {
    CVPixelBufferLockBaseAddress(pb, .readOnly); defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
    let row = CVPixelBufferGetBytesPerRow(pb)
    let n = w * h
    var rgb = [Float](repeating: 0, count: n * 3)
    var rgb8 = [UInt8](repeating: 0, count: n * 3)
    var src = vImage_Buffer(data: base, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: row)
    let ok = rgb8.withUnsafeMutableBytes { dstBuf in
      var dst = vImage_Buffer(data: dstBuf.baseAddress, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w * 3)
      return vImageConvert_BGRA8888toRGB888(&src, &dst, vImage_Flags(kvImageNoFlags)) == kvImageNoError
    }
    if ok {
      vDSP.convertElements(of: rgb8, to: &rgb)
      vDSP.multiply(Float(1.0 / 255.0), rgb, result: &rgb)
      return Picture(rgb: rgb, w: w, h: h)
    }
    let bytes = base.assumingMemoryBound(to: UInt8.self)
    for y in 0..<h {
      let r = bytes + y * row
      for x in 0..<w {   // (BGRA)
        let i = (y * w + x) * 3
        rgb[i] = Float(r[x * 4 + 2]) / 255; rgb[i + 1] = Float(r[x * 4 + 1]) / 255; rgb[i + 2] = Float(r[x * 4]) / 255
      }
    }
    return Picture(rgb: rgb, w: w, h: h)
  }

  /// A cut-out mask (any size, stretched over the frame) as `w` × `h` bytes, rows top first, 255 where it's kept.
  public static func cut(_ mask: CIImage, w: Int, h: Int) -> [UInt8] {
    let e = mask.extent
    var out = [UInt8](repeating: 0, count: w * h)
    guard e.width > 0, e.height > 0, e.width.isFinite, e.height.isFinite else { return out }
    let fit = mask.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY)
      .concatenating(CGAffineTransform(scaleX: Double(w) / e.width, y: Double(h) / e.height)))
    out.withUnsafeMutableBytes { Cutout.maskContext.render(fit, toBitmap: $0.baseAddress!, rowBytes: w, bounds: CGRect(x: 0, y: 0, width: w, height: h), format: .L8, colorSpace: nil) }
    return out
  }

  /// Fast Vision foreground instances directly from a `CVPixelBuffer` (`StrokeTracker.shapes`), reading Vision's
  /// `instanceMask` label buffer once instead of converting `CVPixelBuffer → [Float] → CGImage` and invoking
  /// `generateScaledMaskForImage` once per instance. Falls back to `generateScaledMaskForImage` on unexpected formats.
  static func subjects(_ pb: CVPixelBuffer, w: Int, h: Int) -> [[UInt8]]? {
    #if targetEnvironment(simulator)
    return nil
    #else
    guard w > 0, h > 0 else { return nil }
    let req = VNGenerateForegroundInstanceMaskRequest()
    let handler = VNImageRequestHandler(cvPixelBuffer: pb, options: [:])
    guard (try? handler.perform([req])) != nil else { return nil }
    guard let r = req.results?.first, !r.allInstances.isEmpty else { return [] }
    let im = r.instanceMask
    if CVPixelBufferGetPixelFormatType(im) == kCVPixelFormatType_OneComponent8 {
      let mw = CVPixelBufferGetWidth(im), mh = CVPixelBufferGetHeight(im)
      if mw > 0, mh > 0 {
        let instances = Array(r.allInstances)
        var lut = [Int](repeating: -1, count: 256)
        for (idx, inst) in instances.enumerated() where inst >= 0 && inst < 256 { lut[inst] = idx }
        var masks = (0..<instances.count).map { _ in [UInt8](repeating: 0, count: w * h) }
        var sx = [Int](repeating: 0, count: w)
        for x in 0..<w { sx[x] = min(mw - 1, x * mw / w) }
        CVPixelBufferLockBaseAddress(im, .readOnly)
        if let base = CVPixelBufferGetBaseAddress(im)?.assumingMemoryBound(to: UInt8.self) {
          let row = CVPixelBufferGetBytesPerRow(im)
          lut.withUnsafeBufferPointer { lutBuf in
            sx.withUnsafeBufferPointer { sxBuf in
              for y in 0..<h {
                let sy = min(mh - 1, y * mh / h)
                let mr = base + sy * row
                let dstRow = y * w
                for x in 0..<w {
                  let idx = lutBuf[Int(mr[sxBuf[x]])]
                  if idx >= 0 { masks[idx][dstRow + x] = 255 }
                }
              }
            }
          }
        }
        CVPixelBufferUnlockBaseAddress(im, .readOnly)
        return masks.isEmpty ? nil : masks
      }
    }
    let masks = r.allInstances.compactMap { i -> [UInt8]? in
      guard let maskPB = try? r.generateScaledMaskForImage(forInstances: IndexSet(integer: i), from: handler) else { return nil }
      return bytes(maskPB, w: w, h: h) ?? cut(CIImage(cvPixelBuffer: maskPB), w: w, h: h)
    }
    return masks.isEmpty ? nil : masks
    #endif
  }

  /// Serializes `VNGeneratePersonInstanceMaskRequest` calls because Apple's Vision person segmentation models share a
  /// non-thread-safe internal cache when invoked concurrently across prefetch workers.
  private static let personLock = NSLock()

  /// Individual people Apple's on-device person-instance cut-out sees in a `CVPixelBuffer` (`StrokeTracker.shapes`),
  /// each its own `w` × `h` mask (rows top first, 255 where that person is). Always uses `generateScaledMaskForImage`
  /// because `VNGeneratePersonInstanceMaskRequest.instanceMask` uses a padded 3:4 buffer rather than stretching 1:1 to
  /// the video's aspect ratio. Returns `[]` when Vision runs and sees no people; `nil` on error.
  static func personSubjects(_ pb: CVPixelBuffer, w: Int, h: Int) -> [[UInt8]]? {
    #if targetEnvironment(simulator)
    return nil
    #else
    guard w > 0, h > 0 else { return nil }
    return personLock.withLock {
      let req = VNGeneratePersonInstanceMaskRequest()
      let handler = VNImageRequestHandler(cvPixelBuffer: pb, options: [:])
      guard (try? handler.perform([req])) != nil else { return nil }
      guard let r = req.results?.first, !r.allInstances.isEmpty else { return [] }
      let masks = r.allInstances.compactMap { i -> [UInt8]? in
        guard let maskPB = try? r.generateScaledMaskForImage(forInstances: IndexSet(integer: i), from: handler) else { return nil }
        return bytes(maskPB, w: w, h: h) ?? cut(CIImage(cvPixelBuffer: maskPB), w: w, h: h)
      }
      return masks
    }
    #endif
  }

  private static func cgImage(from p: Picture) -> CGImage? {
    let w = p.w, h = p.h
    guard w > 0, h > 0, p.rgb.count == w * h * 3 else { return nil }
    var px = [UInt8](repeating: 255, count: w * h * 4)
    p.rgb.withUnsafeBufferPointer { rgbBuf in
      px.withUnsafeMutableBufferPointer { pxBuf in
        for i in 0..<(w * h) {
          let s = i * 3, d = i * 4
          pxBuf[d]     = UInt8(max(0, min(255, (rgbBuf[s] * 255).rounded())))
          pxBuf[d + 1] = UInt8(max(0, min(255, (rgbBuf[s + 1] * 255).rounded())))
          pxBuf[d + 2] = UInt8(max(0, min(255, (rgbBuf[s + 2] * 255).rounded())))
        }
      }
    }
    guard let data = CGDataProvider(data: Data(px) as CFData) else { return nil }
    return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                   bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: data, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
  }

  /// Individual people Apple's on-device person-instance cut-out sees in the picture, each its own `w` × `h` mask (rows
  /// top first, 255 where that person is), for `snap(_:picture:cut:subjects:people:)`. nil on error or when none are found.
  public static func personSubjects(_ p: Picture) -> [[UInt8]]? {
    #if targetEnvironment(simulator)
    return nil
    #else
    guard let image = cgImage(from: p) else { return nil }
    let w = p.w, h = p.h
    return personLock.withLock {
      let req = VNGeneratePersonInstanceMaskRequest()
      let handler = VNImageRequestHandler(cgImage: image, options: [:])
      guard (try? handler.perform([req])) != nil, let r = req.results?.first, !r.allInstances.isEmpty else { return nil }
      let masks = r.allInstances.compactMap { i -> [UInt8]? in
        guard let pb = try? r.generateScaledMaskForImage(forInstances: IndexSet(integer: i), from: handler) else { return nil }
        return bytes(pb, w: w, h: h) ?? cut(CIImage(cvPixelBuffer: pb), w: w, h: h)
      }
      return masks.isEmpty ? nil : masks
    }
    #endif
  }

  /// The things Apple's on-device cut-out sees standing out in the picture, each its own `w` × `h` mask (rows top first,
  /// 255 where it is), for `snap(_:picture:cut:subjects:)`. nil on error or when it finds nothing.
  public static func subjects(_ p: Picture) -> [[UInt8]]? {
    #if targetEnvironment(simulator)
    return nil
    #else
    guard let image = cgImage(from: p) else { return nil }
    let w = p.w, h = p.h
    let req = VNGenerateForegroundInstanceMaskRequest()
    let handler = VNImageRequestHandler(cgImage: image, options: [:])
    guard (try? handler.perform([req])) != nil, let r = req.results?.first, !r.allInstances.isEmpty else { return nil }
    let masks = r.allInstances.compactMap { i -> [UInt8]? in
      guard let pb = try? r.generateScaledMaskForImage(forInstances: IndexSet(integer: i), from: handler) else { return nil }
      return bytes(pb, w: w, h: h) ?? cut(CIImage(cvPixelBuffer: pb), w: w, h: h)
    }
    return masks.isEmpty ? nil : masks
    #endif
  }

  /// A mask Vision made at the picture's own size (one 0…1 float a pixel, rows top first) as bytes, read straight off;
  /// nil for any other size or format (then it goes through Core Image).
  static func bytes(_ pb: CVPixelBuffer, w: Int, h: Int) -> [UInt8]? {
    guard CVPixelBufferGetPixelFormatType(pb) == kCVPixelFormatType_OneComponent32Float,
          CVPixelBufferGetWidth(pb) == w, CVPixelBufferGetHeight(pb) == h else { return nil }
    var out = [UInt8](repeating: 0, count: w * h)
    return CutoutMaker.floatMaskToBytes(pb, into: &out, w: w, h: h) ? out : nil
  }

  /// The outline of the whole thing under a Quick brush (or Quick erase, `stroke.erase`) scribble: closed loops, filled
  /// even-odd, as shares of the upright frame (0, 0 its top left), for `Stroke.fill`. nil when it finds nothing to fill
  /// past the scribble itself, or when the fill leaks over most of the frame and never stalls at an edge first; the
  /// stroke then stays as painted. `cut`: the cut-out on that frame (`cut(_:w:h:)`), nil before there is one.
  /// `subjects`: what Apple's cut-out sees standing out in it (`subjects(_:)`), nil where it can't run. `fine`: the same
  /// frame bigger (`fineSide`), asked for once the thing is found on the small picture: its edge is then refined on it
  /// (`refine`), so a small thing shown large keeps its round ends and no rim of what was round it. (A photo's: a video
  /// clip's frame read again isn't the same picture as the small one, in its colours or its moment.) `landscape`: a
  /// scribble across a landscape's areas may keep all the land under its sky. On the frame painted on, a photo's or a
  /// clip's; on the frames a clip's stroke is followed through, only as the painted frame chose (StrokeTracker.reshape),
  /// so a shot crossing one of that rule's lines partway doesn't jump between keeping the land and cutting back.
  public static func snap(_ stroke: EditDocument.Stroke, picture: Picture, cut: [UInt8]?, subjects: [[UInt8]]? = nil,
                          people: [[UInt8]]? = nil, fine: (() -> Picture?)? = nil, landscape: Bool = true) -> [[[Double]]]? {
    snapped(stroke, picture: picture, cut: cut, subjects: subjects, people: people, fine: fine, landscape: landscape)?.fill
  }
  /// The same, and whether it's the land under a sky (`land`).
  /// `landOnly`: nothing but the land counts (a frame a stroke that kept the land is followed through): nil without it,
  /// sooner, the leak's other handling not tried.
  static func snapped(_ stroke: EditDocument.Stroke, picture: Picture, cut: [UInt8]?, subjects: [[UInt8]]? = nil,
                      people: [[UInt8]]? = nil, fine: (() -> Picture?)? = nil, landscape: Bool = true, landOnly: Bool = false,
                      useEdgeTAM: Bool = true) -> (fill: [[[Double]]], land: Bool)? {
    var tookLand = false
    guard let on = region(stroke, picture: picture, cut: cut, subjects: subjects, people: people, landscape: landscape || landOnly, landOnly: landOnly,
                          useEdgeTAM: useEdgeTAM, onLand: { tookLand = true }) else { return nil }
    if let fine = fine?(), fine.w > picture.w, fine.h > picture.h, fine.rgb.count == fine.w * fine.h * 3,
       abs(Double(fine.w) / Double(fine.h) / (Double(picture.w) / Double(picture.h)) - 1) < 0.02,   // (the same frame, the same way up)
       let sharp = refine(on, picture: picture, cut: cut, erase: stroke.erase == true, fine: fine),
       let found = loops(sharp, w: fine.w, h: fine.h, least: 4 * Double(fine.w * fine.h) / Double(picture.w * picture.h),
                         epsilon: max(0.8, 0.35 * Double(fine.w) / Double(picture.w)), smooth: false) {
      return (found, tookLand)
    }
    return loops(on, w: picture.w, h: picture.h).map { ($0, tookLand) }
  }

  /// Pixels as an outline for `Stroke.fill`: closed loops round them, as shares of the frame; nil when there are none.
  /// (`least`: loops round fewer pixels than this are dropped.)
  /// (`epsilon`: how far a corner may stray from a straight run and be dropped, pixels.)
  /// (`smooth`: its pixel corners smoothed first, `smoothed`: a picture read small, whose stair of whole pixels shows
  /// once it's drawn sharp at the frame's size; a fine picture's steps are under a pixel of the frame.)
  public static func loops(_ on: [Bool], w: Int, h: Int, least: Double = 4, epsilon: Double = 0.5, smooth: Bool = true) -> [[[Double]]]? {
    let loops = outline(on, w: w, h: h).map { simplify(smooth ? smoothed($0, w: w, h: h) : $0, epsilon: epsilon) }.filter { abs(area($0)) >= least }
    guard !loops.isEmpty else { return nil }
    let r = { (v: Double) in (v * 10000).rounded() / 10000 }
    return loops.map { $0.map { [r(Double($0.x) / Double(w)), r(Double($0.y) / Double(h))] } }
  }

  /// The region found on the small picture (`on`, `picture`'s size) with its edge found again on `fine`, the same frame
  /// bigger. Only a band along the edge is looked at again: each of its fine pixels goes with the colour it's nearer,
  /// of the region's own just inside and what's round it just outside, there; a pixel half way between, the edge's
  /// blend, goes with what's round it for Quick brush (no rim of the old background stays) and with the thing for Quick
  /// erase (none of its edge stays). What isn't joined to the region's sure middle is dropped, and its small holes
  /// filled. Nil when it can't be done.
  static func refine(_ on: [Bool], picture: Picture, cut: [UInt8]?, erase: Bool, fine: Picture) -> [Bool]? {
    let w = picture.w, h = picture.h, fw = fine.w, fh = fine.h
    guard on.count == w * h, w > 2, h > 2 else { return nil }
    let open: (Int) -> Bool = { i in cut.map { erase ? $0[i] >= 128 : $0[i] < 128 } ?? true }
    let sx = Double(w) / Double(fw), sy = Double(h) / Double(fh)
    let col = (0..<fw).map { min(w - 1, Int(Double($0) * sx)) }, row = (0..<fh).map { min(h - 1, Int(Double($0) * sy)) }
    // the small picture's edge: cells with a neighbour of the other kind; the band, a cell either side of it
    var band = [Bool](repeating: false, count: w * h)
    for y in 0..<h { for x in 0..<w {
      let i = y * w + x
      // (an edge between two cells this tool can work on: not the cut-out's own edge, where the old fill met it flush)
      func edge(_ j: Int) -> Bool { on[j] != on[i] && open(i) && open(j) }
      let differs = (x > 0 && edge(i - 1)) || (x < w - 1 && edge(i + 1)) || (y > 0 && edge(i - w)) || (y < h - 1 && edge(i + w))
      guard differs else { continue }
      for dy in -1...1 { for dx in -1...1 where x + dx >= 0 && x + dx < w && y + dy >= 0 && y + dy < h { band[(y + dy) * w + x + dx] = true } }
    } }
    // for each band cell, the colour of the sure cells round it on each side (the small picture's, out to 3 cells, or 6)
    var inside = [SIMD3<Float>?](repeating: nil, count: w * h), outside = inside
    func colour(_ i: Int) -> SIMD3<Float> { SIMD3(picture.rgb[i * 3], picture.rgb[i * 3 + 1], picture.rgb[i * 3 + 2]) }
    for i in band.indices where band[i] {
      let x = i % w, y = i / w
      for r in [3, 6] {
        var a = SIMD3<Float>(repeating: 0), b = a, na: Float = 0, nb: Float = 0
        for ny in max(0, y - r)...min(h - 1, y + r) { for nx in max(0, x - r)...min(w - 1, x + r) {
          let j = ny * w + nx
          guard !band[j] else { continue }
          if on[j] { a += colour(j); na += 1 } else if open(j) { b += colour(j); nb += 1 }   // (not what the cut-out keeps)
        } }
        if na > 0 && nb > 0 { inside[i] = a / na; outside[i] = b / nb; break }
      }
    }
    // cells next to the region that the cut-out shuts off (taken away already, for Quick brush: kept already, for Quick
    // erase): covered whole, which changes nothing there, so a cut-out's own fine edge running into them is met (a Quick
    // erase over an earlier Quick brush's fine fill leaves no thin outline of it)
    var shut = [Bool](repeating: false, count: w * h)
    for y in 0..<h { for x in 0..<w {
      let i = y * w + x
      guard !on[i], !open(i) else { continue }
      shut[i] = (x > 0 && on[i - 1]) || (x < w - 1 && on[i + 1]) || (y > 0 && on[i - w]) || (y < h - 1 && on[i + w])
    } }
    // the fine pixels: the small region's away from the edge, the nearer colour in the band
    var f = [Bool](repeating: false, count: fw * fh)
    for fy in 0..<fh { for fx in 0..<fw {
      let c = row[fy] * w + col[fx]
      if shut[c] { f[fy * fw + fx] = true; continue }
      guard band[c], let a = inside[c], let b = outside[c] else { f[fy * fw + fx] = on[c]; continue }
      guard open(c) else { continue }
      // (its colour with its neighbours': a fine pixel's grain is several times the small picture's)
      var px = SIMD3<Float>(repeating: 0)
      for ny in max(0, fy - 1)...min(fh - 1, fy + 1) { for nx in max(0, fx - 1)...min(fw - 1, fx + 1) {
        let k = (ny * fw + nx) * 3
        px += SIMD3(fine.rgb[k], fine.rgb[k + 1], fine.rgb[k + 2])
      } }
      px /= Float((min(fh - 1, fy + 1) - max(0, fy - 1) + 1) * (min(fw - 1, fx + 1) - max(0, fx - 1) + 1))
      let dIn = ((px - a) * (px - a)).sum().squareRoot(), dOut = ((px - b) * (px - b)).sum().squareRoot()
      f[fy * fw + fx] = erase ? dIn < dOut * 1.25 : dIn * 1.25 < dOut
    } }
    // only what's joined to the region itself (a fine pixel in, in a cell the small fill reached: a thin part of it or a
    // small piece of its own kept), not specks out in what's round it
    var kept = [Bool](repeating: false, count: fw * fh)
    var stack: [Int] = []
    for i in f.indices where f[i] && on[row[i / fw] * w + col[i % fw]] { kept[i] = true; stack.append(i) }
    guard !stack.isEmpty else { return nil }
    while let i = stack.popLast() {
      let x = i % fw, y = i / fw
      for j in [x > 0 ? i - 1 : -1, x < fw - 1 ? i + 1 : -1, y > 0 ? i - fw : -1, y < fh - 1 ? i + fw : -1] where j >= 0 && f[j] && !kept[j] {
        kept[j] = true; stack.append(j)
      }
    }
    fillHoles(&kept, w: fw, h: fh, under: max(16, Int(4 / (sx * sy))))
    return kept
  }

  /// The pixels the fill reaches (true), or nil (see `snap`).
  /// `onLand`: hears it when what's found is the land under a sky (`land`).
  static func region(_ stroke: EditDocument.Stroke, picture: Picture, cut: [UInt8]?, subjects: [[UInt8]]? = nil, people: [[UInt8]]? = nil,
                     landscape: Bool = true, landOnly: Bool = false, useEdgeTAM: Bool = true, onLand: (() -> Void)? = nil) -> [Bool]? {
    let w = picture.w, h = picture.h, n = w * h
    guard n > 0, picture.rgb.count == n * 3 else { return nil }
    let erase = stroke.erase == true
    let open: (Int) -> Bool = { i in cut.map { erase ? $0[i] >= 128 : $0[i] < 128 } ?? true }
    // where the fill starts: the scribble's middle line (its own edge may stray over the thing's)
    var core = stroke
    core.size = max(1.5 / Double(w), stroke.size * 0.35)
    core.fill = nil
    let line = Cutout.strokeBytes(core, w: w, h: h)
    let seeds = line.indices.filter { line[$0] > 127 }
    // what Brush would have painted, where this tool can work
    var plain = stroke
    plain.fill = nil
    let brushed = Cutout.strokeBytes(plain, w: w, h: h)
    let painted = brushed.indices.reduce(0) { $0 + (brushed[$1] > 127 && open($1) ? 1 : 0) }
    let onLine = seeds.filter(open)
    // On-device arbitrary-object segmentation (EdgeTAM, when downloaded): cleanly isolates any object (people, pets,
    // vehicles, props, clothing) from taps or scribbles, respecting existing cutout boundaries (`open`). Falls through
    // to Vision / colour growing whenever the optional model is unavailable or unsure.
    if useEdgeTAM, !landOnly, EdgeTAMTracker.isAvailable,
       var tam = EdgeTAMTracker.segment(picture: picture, stroke: stroke) {
      if cut != nil {
        for i in 0..<n where !open(i) { tam[i] = false }
      }
      let keptArea = tam.reduce(0) { $0 + ($1 ? 1 : 0) }
      let minNeeded = max(16, painted / 3)
      let openCount = cut == nil ? n : (0..<n).reduce(0) { $0 + (open($1) ? 1 : 0) }
      let eraseSafe = !erase || (openCount > 0 && Double(keptArea) < Double(openCount) * 0.95)
      if keptArea >= minNeeded, eraseSafe {
        // On a short single-point tap (not a deliberate multi-part scribble), EdgeTAM can lock onto a small sub-part
        // (an eye, collar, or bumper) when Vision cleanly sees the whole person or foreground object. Prefer Vision's
        // whole-object mask in that case; multi-point scribbles and non-Vision objects stay with EdgeTAM.
        if !erase, strokeSpan(stroke.points) < 0.06 {
          let fgOn = subjects.flatMap { subject($0, under: seeds, open: open, w: w, h: h, painted: painted) }
          let personOn = people.flatMap { subject($0, under: seeds, open: open, w: w, h: h, painted: painted) }
          if var visionChosen = chooseVisionSubject(fg: fgOn, person: personOn, onLine: onLine) {
            let visionArea = visionChosen.reduce(0) { $0 + ($1 ? 1 : 0) }
            if Double(keptArea) < Double(visionArea) * 0.45 {
              fillHoles(&visionChosen, w: w, h: h, under: max(16, visionArea / 100))
              return visionChosen
            }
          }
        }
        fillHoles(&tam, w: w, h: h, under: max(16, keptArea / 100))
        return tam
      }
    }
    // Quick brush lying mostly on things Apple's cut-out sees standing out (or individual people in a room): the whole
    // of them. (Not Quick erase: with Auto removal what's kept is those things, and Quick erase takes a part away.)
    if !erase, !landOnly {
      let fgOn = subjects.flatMap { subject($0, under: seeds, open: open, w: w, h: h, painted: painted) }
      let personOn = people.flatMap { subject($0, under: seeds, open: open, w: w, h: h, painted: painted) }
      if var chosen = chooseVisionSubject(fg: fgOn, person: personOn, onLine: onLine) {
        fillHoles(&chosen, w: w, h: h, under: max(16, chosen.reduce(0) { $0 + ($1 ? 1 : 0) } / 100))
        return chosen
      }
    }
    // Quick erase only reaches what's kept, so it can't leak past that: taking all of it is allowed
    let soft = soften(picture)
    // the things the cut-out sees beside it (not ones the line lies on at all, a fifth of it or more: part of this thing)
    let others = (subjects ?? []).filter { m in m.count == w * h && onLine.reduce(0) { $0 + (m[$1] >= 128 ? 1 : 0) } * 5 < onLine.count }
    var segmented = false
    let on = grow(from: seeds, picture: soft, open: open, painted: painted, bounded: erase && cut != nil, raw: picture.rgb,
                  crossed: erase || !landscape ? [] : areasCrossed(onLine, picture: soft), landOnly: landOnly && !erase, onLand: onLand) { least in
      guard !erase, let found = segment(from: seeds, picture: soft, open: open, others: others, least: least) else { return nil }
      segmented = true
      return found
    }
    // If colour growing and graph-cut both failed (e.g. a slightly loose Smart brush scribble crossing a person or
    // foreground subject against a complex room), fall back to the Vision subject the scribble clearly crossed instead
    // of leaving an untracked static brush blob.
    if on == nil, !erase, !landOnly {
      let loosePerson = people.flatMap { looseSubject($0, under: seeds, open: open, w: w, h: h, painted: painted) }
      let looseFg = subjects.flatMap { looseSubject($0, under: seeds, open: open, w: w, h: h, painted: painted) }
      if var chosen = chooseVisionSubject(fg: looseFg, person: loosePerson, onLine: onLine) {
        fillHoles(&chosen, w: w, h: h, under: max(16, chosen.reduce(0) { $0 + ($1 ? 1 : 0) } / 100))
        return chosen
      }
    }
    // (nor after the holes in it are filled and its edge is grown a pixel)
    guard segmented, var kept = on else { return on }
    for m in others { for i in kept.indices where kept[i] && m[i] >= 128 { kept[i] = false } }
    return kept
  }

  /// Maximum normalized axis span (`0…1`) of a stroke's points; `< 0.06` indicates a short single-point tap rather than
  /// a deliberate multi-part scribble.
  static func strokeSpan(_ points: [[Double]]) -> Double {
    var minX = Double.infinity, maxX = -Double.infinity
    var minY = Double.infinity, maxY = -Double.infinity
    for p in points where p.count >= 2 {
      minX = min(minX, p[0]); maxX = max(maxX, p[0])
      minY = min(minY, p[1]); maxY = max(maxY, p[1])
    }
    guard minX.isFinite else { return 0 }
    return max(maxX - minX, maxY - minY)
  }

  /// Picks between a foreground-instance mask (`fg`) and a person-instance mask (`person`) for the same scribble:
  /// prefers the clean person instance when foreground missed the person, cut off part of the person, or swallowed
  /// surrounding room furniture while the scribble itself stayed on the person; keeps `fg` when the user also brushed
  /// a held object (such as a bottle in a hand) or both agree closely.
  private static func chooseVisionSubject(fg: [Bool]?, person: [Bool]?, onLine: [Int]) -> [Bool]? {
    guard let person else { return fg }
    guard let fg else { return person }
    let fgArea = fg.reduce(0) { $0 + ($1 ? 1 : 0) }
    let personArea = person.reduce(0) { $0 + ($1 ? 1 : 0) }
    guard personArea > 0 else { return fg }
    let lineOnPerson = onLine.reduce(0) { $0 + (person[$1] ? 1 : 0) }
    let lineOnFg = onLine.reduce(0) { $0 + (fg[$1] ? 1 : 0) }
    if Double(fgArea) > Double(personArea) * 1.45 && lineOnPerson * 4 >= lineOnFg * 3 { return person }
    if Double(fgArea) < Double(personArea) * 0.65 { return person }
    return fg
  }

  /// Loose last-resort Vision subject snap when `grow`/`segment`/`stall` all failed: accepts the single best Vision
  /// subject holding at least a quarter of the scribble's workable pixels (connected to the scribble).
  private static func looseSubject(_ subjects: [[UInt8]], under seeds: [Int], open: @escaping (Int) -> Bool,
                                   w: Int, h: Int, painted: Int) -> [Bool]? {
    let n = w * h
    let line = seeds.filter(open)
    guard !line.isEmpty else { return nil }
    var bestMask: [UInt8]?
    var bestHits = 0
    for m in subjects where m.count == n {
      let hits = line.reduce(0) { $0 + (m[$1] >= 128 ? 1 : 0) }
      if hits * 4 >= line.count && hits > bestHits {
        bestHits = hits
        bestMask = m
      }
    }
    guard let picked = bestMask else { return nil }
    let inside = { (i: Int) in open(i) && picked[i] >= 128 }
    let start = line.filter(inside)
    guard !start.isEmpty else { return nil }
    var on = [Bool](repeating: false, count: n)
    var stack = start, count = 0
    for i in start where !on[i] { on[i] = true; count += 1 }
    while let i = stack.popLast() {
      let x = i % w, y = i / w
      for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] where nx >= 0 && nx < w && ny >= 0 && ny < h {
        let j = ny * w + nx
        if !on[j] && inside(j) { on[j] = true; count += 1; stack.append(j) }
      }
    }
    return count > line.count && Double(count) >= Double(painted) * 0.5 ? on : nil
  }

  /// The things in `subjects` the scribble's middle line (`seeds`) lies on, where this tool can work: each one holding at
  /// least a fifth of the line's workable pixels (not one it grazes at its edge), together at least half of them; of
  /// those, only the parts joined to the line (not another piece of the same thing elsewhere in the frame, an arm taken
  /// away before on the far side). nil when the line lies mostly off them, or that's less than half of what Brush would
  /// have painted there (`painted`: a sliver at the edge of what's already kept), so the picture's own edges are used.
  static func subject(_ subjects: [[UInt8]], under seeds: [Int], open: @escaping (Int) -> Bool, w: Int, h: Int, painted: Int) -> [Bool]? {
    let n = w * h
    let line = seeds.filter(open)
    guard !line.isEmpty else { return nil }
    let masks = subjects.filter { $0.count == n }
    let picked = masks.filter { m in line.reduce(0) { $0 + (m[$1] >= 128 ? 1 : 0) } * 5 >= line.count }
    guard !picked.isEmpty else { return nil }
    let inside = { (i: Int) in open(i) && picked.contains { $0[i] >= 128 } }
    let start = line.filter(inside)
    guard start.count * 2 >= line.count else { return nil }
    // out from the line through what's inside them
    var on = [Bool](repeating: false, count: n)
    var stack = start, count = 0
    for i in start where !on[i] { on[i] = true; count += 1 }
    while let i = stack.popLast() {
      let x = i % w, y = i / w
      for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] where nx >= 0 && nx < w && ny >= 0 && ny < h {
        let j = ny * w + nx
        if !on[j] && inside(j) { on[j] = true; count += 1; stack.append(j) }
      }
    }
    return count > line.count && Double(count) >= Double(painted) * 0.5 ? on : nil
  }

  /// The parts of a scribble's middle line (`line`, workable pixels) on clearly different areas, or none when it doesn't
  /// cross any: the line parted where its colour steps (neighbours on the line of about the same colour joined), the parts
  /// a tenth of the line or more, when two of them differ clearly in colour (a landscape's rock, grass and water; not a
  /// tower's grooved bay).
  static func areasCrossed(_ line: [Int], picture p: Picture) -> [[Int]] {
    let w = p.w, n = w * p.h
    guard line.count >= 10 else { return [] }
    var onLine = [Bool](repeating: false, count: n), part = [Int](repeating: -1, count: n)
    for i in line { onLine[i] = true }
    func colour(_ i: Int) -> SIMD3<Float> { SIMD3(p.rgb[i * 3], p.rgb[i * 3 + 1], p.rgb[i * 3 + 2]) }
    func dist(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { ((a - b) * (a - b)).sum().squareRoot() }
    var means: [SIMD3<Float>] = [], parts: [[Int]] = []
    for start in line where part[start] < 0 {
      var stack = [start], sum = SIMD3<Float>(repeating: 0), count = 0, members: [Int] = []
      part[start] = means.count
      while let i = stack.popLast() {
        sum += colour(i); count += 1; members.append(i)
        let x = i % w, y = i / w
        for dy in -1...1 { for dx in -1...1 where dx != 0 || dy != 0 {
          let nx = x + dx, ny = y + dy
          guard nx >= 0, nx < w, ny >= 0, ny < p.h else { continue }
          let j = ny * w + nx
          if onLine[j] && part[j] < 0 && dist(colour(i), colour(j)) < 0.08 { part[j] = means.count; stack.append(j) }
        } }
      }
      if count * 10 >= line.count { means.append(sum / Float(count)); parts.append(members) }   // (small parts: none)
    }
    for a in means.indices { for b in means.indices where b > a && dist(means[a], means[b]) > 0.15 { return parts } }
    // Real textured scenes (foliage, storefronts, striped pavement) can shatter contiguous < 0.08 runs into tiny
    // fragments even when the user scribbled broadly across multiple distinct areas: if the stroke spans >= 35 % of the
    // frame's width and spatial quarters along the stroke differ clearly in colour, return those quarters as bands.
    var minX = w, maxX = -1, minY = p.h, maxY = -1
    for i in line {
      let x = i % w, y = i / w
      if x < minX { minX = x }; if x > maxX { maxX = x }
      if y < minY { minY = y }; if y > maxY { maxY = y }
    }
    guard maxX - minX + 1 >= Int(Double(w) * 0.35) else { return [] }
    let byX = (maxX - minX) >= (maxY - minY)
    let ordered = line.sorted { byX ? ($0 % w) < ($1 % w) : ($0 / w) < ($1 / w) }
    var qParts: [[Int]] = [], qMeans: [SIMD3<Float>] = []
    let qCount = 4
    for q in 0..<qCount {
      let lo = q * ordered.count / qCount, hi = (q + 1) * ordered.count / qCount
      guard hi > lo else { continue }
      let slice = Array(ordered[lo..<hi])
      var sum = SIMD3<Float>(repeating: 0)
      for i in slice { sum += colour(i) }
      qParts.append(slice)
      qMeans.append(sum / Float(slice.count))
    }
    for a in qMeans.indices { for b in qMeans.indices where b > a && dist(qMeans[a], qMeans[b]) > 0.15 { return qParts } }
    return []
  }
  /// Whether a scribble's middle line crosses clearly different areas (`areasCrossed`).
  static func crossesAreas(_ line: [Int], picture p: Picture) -> Bool { !areasCrossed(line, picture: p).isEmpty }

  /// The land under a sky, for a scribble across clearly different areas whose fill ran out over most of the frame. Nil
  /// when it isn't that (Quick brush only, not Quick erase), and the leak's handling goes on as before.
  ///
  /// Why the fill ran out: the line lies on each area it crosses, so each fills from there, and the only way out to the
  /// sky is over the horizon. A soft edge that runs at a slant (a ridge's gentle slope) is crossed a little at every step
  /// along it, each step's change under the grain's allowance, so the fill slips over it for next to nothing and floods
  /// the sky. So here a step costs the picture's slope where it lands as well (`slopes`), however it's walked: a slanted
  /// edge holds as an upright one does.
  ///
  /// The rule, each step or it's nil:
  /// 1. Two of the line's parts (`crossed`) or more each fill that way (`edgeFill`) across `wide` of the frame's columns
  ///    or more, as different areas (their fills overlap by under a fifth): a landscape's bands. Not one thing, or two,
  ///    in front of what's round it (a shirt and jeans, a bottle and its table: one band at most), nor two parts of a
  ///    tower whose fills both ran out over the same street.
  /// 2. The areas the line crosses, filled that way, are a third of what's workable or more.
  /// 3. Of what's left, the largest smooth part (its slope under `smooth` throughout, together with any other
  ///    top-touching smooth parts of the same sky colour when a cloud splits the top edge), a tenth of what's workable or
  ///    more, is the sky; its own fill that way — plus any unbrushed islands floating inside it (touching neither the
  ///    filled land nor the bottom row, such as hard-edged clouds in the sky) once the sky itself reaches the top — is
  ///    what goes, and all the rest is kept: what the line crosses and what's grounded on it (trees on a ridge, the far
  ///    end of a lake, a bench, the edges between them).
  /// 4. It has a landscape's shape: the sky touches the frame's top, is a fifth of what's workable or more (so what's
  ///    kept is four fifths at most: not everything but a strip of ceiling), and in 95 % of the columns or more it lies
  ///    above all of what's kept, which runs down to the bottom row. It goes before `leaked` (`segment`, from the thing's
  ///    own colours), since on a landscape that finds only a part of the land.
  static let smooth: Float = 0.03
  static let wide = 0.6
  static func land(under seeds: [Int], crossed: [[Int]], picture p: Picture, open: (Int) -> Bool) -> [Bool]? {
    let w = p.w, h = p.h, n = w * h
    guard w > 0, h > 0, n > 0 else { return nil }
    var openMask = [Bool](repeating: false, count: n)
    var workable = 0
    for i in 0..<n where open(i) { openMask[i] = true; workable += 1 }
    guard workable > 0 else { return nil }
    let slope = slopes(p)
    // check total filled land share first (1 fill) before testing individual crossed bands
    let (filled, filledCount) = edgeFillCounted(from: seeds, picture: p, slope: slope, allowed: openMask)
    var workableColumns = 0
    openMask.withUnsafeBufferPointer { obBuf in
      let ob = obBuf.baseAddress!
      var x = 0
      while x < w {
        var y = 0
        while y < h {
          if ob[y * w + x] { workableColumns += 1; break }
          y += 1
        }
        x += 1
      }
    }
    // Check whether the user's scribble itself spans a wide horizontal swath of the frame (>= 40 % of workable columns):
    // on real textured landscapes (moss cliffs, storefronts, striped pavement) sharp internal edges can keep `edgeFill`
    // below 1/3 or merge/split bands while the top-touching sky above the scribble is still cleanly separated.
    var sMinX = w, sMaxX = -1
    for i in seeds where i >= 0 && i < n && openMask[i] {
      let x = i % w
      if x < sMinX { sMinX = x }; if x > sMaxX { sMaxX = x }
    }
    let wideStroke = sMaxX >= sMinX && Double(sMaxX - sMinX + 1) / Double(max(1, workableColumns)) >= 0.40
    guard filledCount * 3 >= workable || (wideStroke && filledCount * 8 >= workable) else { return nil }
    // two of the crossed areas or more each run across most of the frame, and are different areas (a landscape's bands;
    // not two parts of a tower whose fills both ran out over the street); stop as soon as two separate wide bands exist
    func apart(_ a: [Bool], _ ca: Int, _ b: [Bool], _ cb: Int) -> Bool {
      var both = 0
      a.withUnsafeBufferPointer { abBuf in
        b.withUnsafeBufferPointer { bbBuf in
          let ab = abBuf.baseAddress!, bb = bbBuf.baseAddress!
          var i = 0
          while i < n {
            if ab[i] && bb[i] { both += 1 }
            i += 1
          }
        }
      }
      return Double(both) < 0.2 * Double(min(ca, cb))
    }
    var separate = wideStroke
    if !separate {
      var bands: [(fill: [Bool], count: Int)] = []
      for part in crossed {
        let (fill, count) = edgeFillCounted(from: part, picture: p, slope: slope, allowed: openMask)
        var cols = 0
        fill.withUnsafeBufferPointer { fbBuf in
          let fb = fbBuf.baseAddress!
          var x = 0
          while x < w {
            var y = 0
            while y < h {
              if fb[y * w + x] { cols += 1; break }
              y += 1
            }
            x += 1
          }
        }
        if Double(cols) / Double(max(1, workableColumns)) >= wide {
          if bands.contains(where: { apart($0.fill, $0.count, fill, count) }) {
            separate = true
            break
          }
          bands.append((fill, count))
        }
      }
    }
    guard separate else { return nil }
    // what's left, in smooth parts
    var left = [Bool](repeating: false, count: n)
    openMask.withUnsafeBufferPointer { obBuf in
      filled.withUnsafeBufferPointer { fbBuf in
        left.withUnsafeMutableBufferPointer { lbBuf in
          let ob = obBuf.baseAddress!, fb = fbBuf.baseAddress!, lb = lbBuf.baseAddress!
          var i = 0
          while i < n {
            if ob[i] && !fb[i] { lb[i] = true }
            i += 1
          }
        }
      }
    }
    struct SmoothPart {
      var id: Int32
      var count: Int
      var mean: SIMD3<Float>
      var touchesTop: Bool
    }
    var part = [Int32](repeating: -1, count: n)
    var smoothParts: [SmoothPart] = []
    var stack: [Int] = []
    stack.reserveCapacity(1024)
    p.rgb.withUnsafeBufferPointer { rgbBuf in
      left.withUnsafeBufferPointer { lbBuf in
        slope.withUnsafeBufferPointer { sbBuf in
          part.withUnsafeMutableBufferPointer { pbBuf in
            let rgb = rgbBuf.baseAddress!, lb = lbBuf.baseAddress!, sb = sbBuf.baseAddress!, pb = pbBuf.baseAddress!
            var start = 0
            while start < n {
              if lb[start] && pb[start] < 0 && sb[start] < smooth {
                let id = Int32(smoothParts.count)
                pb[start] = id; stack.append(start)
                var count = 0, rSum: Float = 0, gSum: Float = 0, bSum: Float = 0, top = false
                while let i = stack.popLast() {
                  count += 1
                  let k = i * 3
                  rSum += rgb[k]; gSum += rgb[k + 1]; bSum += rgb[k + 2]
                  let x = i % w, y = i / w
                  if y == 0 { top = true }
                  if x > 0 { let j = i - 1; if lb[j] && pb[j] < 0 && sb[j] < smooth { pb[j] = id; stack.append(j) } }
                  if x + 1 < w { let j = i + 1; if lb[j] && pb[j] < 0 && sb[j] < smooth { pb[j] = id; stack.append(j) } }
                  if y > 0 { let j = i - w; if lb[j] && pb[j] < 0 && sb[j] < smooth { pb[j] = id; stack.append(j) } }
                  if y + 1 < h { let j = i + w; if lb[j] && pb[j] < 0 && sb[j] < smooth { pb[j] = id; stack.append(j) } }
                }
                let inv = 1.0 / Float(count)
                smoothParts.append(SmoothPart(id: id, count: count, mean: SIMD3(rSum * inv, gSum * inv, bSum * inv), touchesTop: top))
              }
              start += 1
            }
          }
        }
      }
    }
    guard let biggest = smoothParts.max(by: { $0.count < $1.count }) else { return nil }
    // A wide real-world landscape stroke must find a top-touching sky as the largest smooth region left (never an
    // indoor wall sitting below a ceiling).
    if wideStroke && !biggest.touchesTop { return nil }
    // When a cloud reaches the top edge and splits the sky into two or more smooth pockets of the same sky colour,
    // seed from all top-touching pockets matching `biggest`'s colour; never merge an indoor ceiling with a differently
    // coloured wall below it.
    var chosenIDs = [Bool](repeating: false, count: smoothParts.count)
    chosenIDs[Int(biggest.id)] = true
    var smoothTotal = biggest.count
    if biggest.touchesTop {
      for sp in smoothParts where sp.id != biggest.id && sp.touchesTop {
        let d = sp.mean - biggest.mean
        if (d * d).sum().squareRoot() < 0.14 {
          chosenIDs[Int(sp.id)] = true
          smoothTotal += sp.count
        }
      }
    }
    guard smoothTotal * 10 >= workable else { return nil }
    var skySeeds: [Int] = []
    skySeeds.reserveCapacity(smoothTotal)
    for i in 0..<n where part[i] >= 0 && chosenIDs[Int(part[i])] { skySeeds.append(i) }
    var (sky, rawSkyCount) = edgeFillCounted(from: skySeeds, picture: p, slope: slope, allowed: left)
    var rawTopped = false
    for x in 0..<w where openMask[x] && sky[x] { rawTopped = true; break }
    // Fold unbrushed islands floating inside the sky (hard-edged clouds and any sky pockets behind them) into `sky`
    // only when `sky` itself already reaches the top and covers a real share of the frame: anything touching `filled`
    // (trees on the ridge, dark peaks, benches) or the bottom row stays kept.
    if rawTopped && rawSkyCount * 12 >= workable {
      var seen = [Bool](repeating: false, count: n)
      var comp: [Int] = []
      comp.reserveCapacity(512)
      openMask.withUnsafeBufferPointer { obBuf in
        filled.withUnsafeBufferPointer { fbBuf in
          sky.withUnsafeMutableBufferPointer { skyBuf in
            seen.withUnsafeMutableBufferPointer { seenBuf in
              let ob = obBuf.baseAddress!, fb = fbBuf.baseAddress!
              let sk = skyBuf.baseAddress!, sn = seenBuf.baseAddress!
              var start = 0
              while start < n {
                if ob[start] && !sk[start] && !sn[start] {
                  comp.removeAll(keepingCapacity: true)
                  sn[start] = true
                  stack.append(start)
                  var grounded = false
                  while let i = stack.popLast() {
                    comp.append(i)
                    let x = i % w, y = i / w
                    if fb[i] || y == h - 1 { grounded = true }
                    let y0 = y > 0 ? y - 1 : 0, y1 = y + 1 < h ? y + 1 : h - 1
                    let x0 = x > 0 ? x - 1 : 0, x1 = x + 1 < w ? x + 1 : w - 1
                    var ny = y0
                    while ny <= y1 {
                      let row = ny * w
                      var nx = x0
                      while nx <= x1 {
                        let j = row + nx
                        if j != i {
                          if fb[j] { grounded = true }
                          if (nx == x || ny == y) && ob[j] && !sk[j] && !sn[j] {
                            sn[j] = true
                            stack.append(j)
                          }
                        }
                        nx += 1
                      }
                      ny += 1
                    }
                  }
                  if !grounded {
                    for i in comp { sk[i] = true }
                  }
                }
                start += 1
              }
            }
          }
        }
      }
    }
    var kept = [Bool](repeating: false, count: n)
    openMask.withUnsafeBufferPointer { obBuf in
      sky.withUnsafeBufferPointer { sbBuf in
        kept.withUnsafeMutableBufferPointer { kbBuf in
          let ob = obBuf.baseAddress!, sb = sbBuf.baseAddress!, kb = kbBuf.baseAddress!
          var i = 0
          while i < n {
            if ob[i] && !sb[i] { kb[i] = true }
            i += 1
          }
        }
      }
    }
    // a landscape's shape, column by column: the sky on top, and below it the land down to the bottom row, none of it
    // above the sky
    var columns = 0, shaped = 0, topped = false, skyCount = 0
    openMask.withUnsafeBufferPointer { obBuf in
      sky.withUnsafeBufferPointer { sbBuf in
        kept.withUnsafeBufferPointer { kbBuf in
          let ob = obBuf.baseAddress!, sb = sbBuf.baseAddress!, kb = kbBuf.baseAddress!
          var x = 0
          while x < w {
            var any = false, inLand = false, ok = true, lastKept = false
            var y = 0
            while y < h {
              let i = y * w + x
              if ob[i] {
                any = true
                if sb[i] { skyCount += 1; if y == 0 { topped = true }; if inLand { ok = false } } else { inLand = true }
                lastKept = kb[i]
              }
              y += 1
            }
            if any {
              columns += 1
              if ok && lastKept { shaped += 1 }
            }
            x += 1
          }
        }
      }
    }
    // None of the user's scribble seeds may lie inside the dropped sky.
    let minSkyShare = wideStroke ? Double(workable) / 10 : Double(workable) / 5
    guard topped, Double(shaped) >= 0.95 * Double(columns),
          Double(skyCount) >= minSkyShare, Double(skyCount) <= Double(workable) * 0.80,
          !seeds.contains(where: { $0 >= 0 && $0 < n && sky[$0] }) else { return nil }
    return kept
  }

  /// How steeply the colour changes at each pixel: the larger of its changes across and down, per pixel (RGB distance
  /// between the neighbours either side, halved; one side at the frame's edge).
  static func slopes(_ p: Picture) -> [Float] {
    let w = p.w, h = p.h
    var out = [Float](repeating: 0, count: w * h)
    guard w > 0, h > 0 else { return out }
    p.rgb.withUnsafeBufferPointer { rgbBuf in
      out.withUnsafeMutableBufferPointer { dstBuf in
        let rgb = rgbBuf.baseAddress!, dst = dstBuf.baseAddress!
        var y = 0
        while y < h {
          let row = y * w
          let uRow = (y > 0 ? y - 1 : 0) * w, dRow = (y + 1 < h ? y + 1 : h - 1) * w
          let dyScale: Float = dRow > uRow ? 1.0 / Float((dRow - uRow) / w) : 0
          var x = 0
          while x < w {
            let l = (row + (x > 0 ? x - 1 : 0)) * 3, r = (row + (x + 1 < w ? x + 1 : w - 1)) * 3
            let across: Float
            if r > l {
              let dr = rgb[l] - rgb[r], dg = rgb[l + 1] - rgb[r + 1], db = rgb[l + 2] - rgb[r + 2]
              across = (dr * dr + dg * dg + db * db).squareRoot() / Float((r - l) / 3)
            } else { across = 0 }
            let down: Float
            if dyScale > 0 {
              let u = (uRow + x) * 3, d = (dRow + x) * 3
              let dr = rgb[u] - rgb[d], dg = rgb[u + 1] - rgb[d + 1], db = rgb[u + 2] - rgb[d + 2]
              down = (dr * dr + dg * dg + db * db).squareRoot() * dyScale
            } else { down = 0 }
            dst[row + x] = across >= down ? across : down
            x += 1
          }
          y += 1
        }
      }
    }
    return out
  }

  /// The fill out from `seeds` through the pixels `allowed`, as `grow`'s but each step costing the larger of its colour
  /// change and the slope where it lands (`slopes`), so a soft edge at a slant can't be slipped over (see `land`).
  static func edgeFill(from seeds: [Int], picture p: Picture, slope: [Float], allowed: (Int) -> Bool) -> [Bool] {
    let n = p.w * p.h
    var mask = [Bool](repeating: false, count: n)
    for i in 0..<n where allowed(i) { mask[i] = true }
    return edgeFillCounted(from: seeds, picture: p, slope: slope, allowed: mask).on
  }

  private static func edgeFillCounted(from seeds: [Int], picture p: Picture, slope: [Float], allowed: [Bool]) -> (on: [Bool], count: Int) {
    let w = p.w, h = p.h, n = w * h
    guard n > 0 else { return ([], 0) }
    var cost = [Float](repeating: .infinity, count: n)
    var on = [Bool](repeating: false, count: n)
    var hCosts = [Float](repeating: 0, count: n)
    var hNodes = [Int32](repeating: 0, count: n)
    var hPos = [Int32](repeating: -1, count: n)
    var reached = 0
    p.rgb.withUnsafeBufferPointer { rgbBuf in
      slope.withUnsafeBufferPointer { sbBuf in
        allowed.withUnsafeBufferPointer { abBuf in
          cost.withUnsafeMutableBufferPointer { cbBuf in
            on.withUnsafeMutableBufferPointer { obBuf in
              hCosts.withUnsafeMutableBufferPointer { hcBuf in
                hNodes.withUnsafeMutableBufferPointer { hnBuf in
                  hPos.withUnsafeMutableBufferPointer { hpBuf in
                    let rgb = rgbBuf.baseAddress!, sb = sbBuf.baseAddress!, ab = abBuf.baseAddress!
                    let cb = cbBuf.baseAddress!, ob = obBuf.baseAddress!
                    let hc = hcBuf.baseAddress!, hn = hnBuf.baseAddress!, hp = hpBuf.baseAddress!
                    var size = 0
                    for i in seeds where i >= 0 && i < n && ab[i] && cb[i] > 0 {
                      cb[i] = 0
                      var k = size; size += 1
                      let node = Int32(i)
                      while k > 0 {
                        let pIdx = (k - 1) >> 1
                        let pc = hc[pIdx]
                        if pc <= 0 { break }
                        let pn = hn[pIdx]
                        hc[k] = pc; hn[k] = pn; hp[Int(pn)] = Int32(k)
                        k = pIdx
                      }
                      hc[k] = 0; hn[k] = node; hp[i] = Int32(k)
                    }
                    while size > 0 {
                      let c = hc[0], i = Int(hn[0])
                      hp[i] = -1
                      size -= 1
                      if size > 0 {
                        let lc = hc[size], ln = hn[size]
                        var k = 0
                        while true {
                          let l = (k << 1) + 1
                          if l >= size { break }
                          let r = l + 1
                          let m = (r < size && hc[r] < hc[l]) ? r : l
                          let mc = hc[m]
                          if lc <= mc { break }
                          let mn = hn[m]
                          hc[k] = mc; hn[k] = mn; hp[Int(mn)] = Int32(k)
                          k = m
                        }
                        hc[k] = lc; hn[k] = ln; hp[Int(ln)] = Int32(k)
                      }
                      if !ob[i] { ob[i] = true; reached += 1 }
                      let x = i % w, y = i / w
                      let i3 = i * 3
                      let ir = rgb[i3], ig = rgb[i3 + 1], ib = rgb[i3 + 2]
                      let y0 = y > 0 ? y - 1 : 0, y1 = y + 1 < h ? y + 1 : h - 1
                      let x0 = x > 0 ? x - 1 : 0, x1 = x + 1 < w ? x + 1 : w - 1
                      var ny = y0
                      while ny <= y1 {
                        let row = ny * w
                        var nx = x0
                        while nx <= x1 {
                          let j = row + nx
                          if j != i && ab[j] && !ob[j] {
                            let j3 = j * 3
                            let dr = ir - rgb[j3], dg = ig - rgb[j3 + 1], db = ib - rgb[j3 + 2]
                            let d = (dr * dr + dg * dg + db * db).squareRoot()
                            let s = sb[j]
                            let stepCost = (d >= s ? d : s) - grain
                            let next = stepCost > 0 ? c + stepCost : c
                            if next <= limit && next < cb[j] {
                              cb[j] = next
                              let existing = Int(hp[j])
                              var k: Int
                              if existing >= 0 {
                                k = existing
                              } else {
                                k = size; size += 1
                              }
                              let node = Int32(j)
                              while k > 0 {
                                let pIdx = (k - 1) >> 1
                                let pc = hc[pIdx]
                                if pc <= next { break }
                                let pn = hn[pIdx]
                                hc[k] = pc; hn[k] = pn; hp[Int(pn)] = Int32(k)
                                k = pIdx
                              }
                              hc[k] = next; hn[k] = node; hp[j] = Int32(k)
                            }
                          }
                          nx += 1
                        }
                        ny += 1
                      }
                    }
                  }
                }
              }
            }
          }
        }
      }
    }
    return (on, reached)
  }

  /// The fill out from `seeds` (see the top of this file), small holes in it filled; nil as `snap` says.
  /// `leaked`: what to take instead when it runs out over most of the frame (given the least it may be), before where it
  /// stalled.
  /// `crossed`: a Quick brush scribble's line parts on clearly different areas (`areasCrossed`), none for one that
  /// doesn't cross any: a fill past the leak's share is then first the land under a sky, when it is that (`land`).
  static func grow(from seeds: [Int], picture p: Picture, open: (Int) -> Bool, painted: Int = 0, bounded: Bool = false, raw: [Float]? = nil,
                   crossed: [[Int]] = [], landOnly: Bool = false, onLand: (() -> Void)? = nil, leaked: ((Double) -> [Bool]?)? = nil) -> [Bool]? {
    let w = p.w, h = p.h, n = w * h
    if landOnly && (bounded || crossed.isEmpty) { return nil }
    var openMask = [Bool](repeating: false, count: n)
    var workable = 0
    for i in 0..<n where open(i) { openMask[i] = true; workable += 1 }
    guard workable > 0 else { return nil }
    var cost = [Float](repeating: .infinity, count: n)
    var on = [Bool](repeating: false, count: n)
    var hCosts = [Float](repeating: 0, count: n)
    var hNodes = [Int32](repeating: 0, count: n)
    var hPos = [Int32](repeating: -1, count: n)
    var started = 0
    var reached = 0
    let leakLimit = leak * Double(workable)
    p.rgb.withUnsafeBufferPointer { rgbBuf in
      openMask.withUnsafeBufferPointer { obBuf in
        cost.withUnsafeMutableBufferPointer { cbBuf in
          on.withUnsafeMutableBufferPointer { onOrig in
            hCosts.withUnsafeMutableBufferPointer { hcBuf in
              hNodes.withUnsafeMutableBufferPointer { hnBuf in
                hPos.withUnsafeMutableBufferPointer { hpBuf in
                  let rgb = rgbBuf.baseAddress!, ob = obBuf.baseAddress!
                  let cb = cbBuf.baseAddress!, onBuf = onOrig.baseAddress!
                  let hc = hcBuf.baseAddress!, hn = hnBuf.baseAddress!, hp = hpBuf.baseAddress!
                  var size = 0
                  for i in seeds where i >= 0 && i < n && ob[i] && cb[i] > 0 {
                    cb[i] = 0
                    started += 1
                    var k = size; size += 1
                    let node = Int32(i)
                    while k > 0 {
                      let pIdx = (k - 1) >> 1
                      let pc = hc[pIdx]
                      if pc <= 0 { break }
                      let pn = hn[pIdx]
                      hc[k] = pc; hn[k] = pn; hp[Int(pn)] = Int32(k)
                      k = pIdx
                    }
                    hc[k] = 0; hn[k] = node; hp[i] = Int32(k)
                  }
                  guard started > 0 else { return }
                  let least = max(Double(started) * 1.2, Double(painted) * 0.5)
                  while size > 0 {
                    let c = hc[0], i = Int(hn[0])
                    hp[i] = -1
                    size -= 1
                    if size > 0 {
                      let lc = hc[size], ln = hn[size]
                      var k = 0
                      while true {
                        let l = (k << 1) + 1
                        if l >= size { break }
                        let r = l + 1
                        let m = (r < size && hc[r] < hc[l]) ? r : l
                        let mc = hc[m]
                        if lc <= mc { break }
                        let mn = hn[m]
                        hc[k] = mc; hn[k] = mn; hp[Int(mn)] = Int32(k)
                        k = m
                      }
                      hc[k] = lc; hn[k] = ln; hp[Int(ln)] = Int32(k)
                    }
                    if !onBuf[i] {
                      onBuf[i] = true
                      reached += 1
                      if landOnly && Double(reached) >= least && Double(reached) > leakLimit { break }
                    }
                    let x = i % w, y = i / w
                    let i3 = i * 3
                    let ir = rgb[i3], ig = rgb[i3 + 1], ib = rgb[i3 + 2]
                    let y0 = y > 0 ? y - 1 : 0, y1 = y + 1 < h ? y + 1 : h - 1
                    let x0 = x > 0 ? x - 1 : 0, x1 = x + 1 < w ? x + 1 : w - 1
                    var ny = y0
                    while ny <= y1 {
                      let row = ny * w
                      var nx = x0
                      while nx <= x1 {
                        let j = row + nx
                        if j != i && ob[j] && !onBuf[j] {
                          let j3 = j * 3
                          let dr = ir - rgb[j3], dg = ig - rgb[j3 + 1], db = ib - rgb[j3 + 2]
                          let stepCost = (dr * dr + dg * dg + db * db).squareRoot() - grain
                          let next = stepCost > 0 ? c + stepCost : c
                          if next <= limit && next < cb[j] {
                            cb[j] = next
                            let existing = Int(hp[j])
                            var k: Int
                            if existing >= 0 {
                              k = existing
                            } else {
                              k = size; size += 1
                            }
                            let node = Int32(j)
                            while k > 0 {
                              let pIdx = (k - 1) >> 1
                              let pc = hc[pIdx]
                              if pc <= next { break }
                              let pn = hn[pIdx]
                              hc[k] = pc; hn[k] = pn; hp[Int(pn)] = Int32(k)
                              k = pIdx
                            }
                            hc[k] = next; hn[k] = node; hp[j] = Int32(k)
                          }
                        }
                        nx += 1
                      }
                      ny += 1
                    }
                  }
                }
              }
            }
          }
        }
      }
    }
    guard started > 0 else { return nil }
    let least = max(Double(started) * 1.2, Double(painted) * 0.5)
    guard Double(reached) >= least else { return nil }
    // (only the land counts: a fill that stalled short of the leak's share isn't it)
    if landOnly && Double(reached) <= leakLimit { return nil }
    if !bounded && Double(reached) > leakLimit {
      // It ran out over most of the frame: from a scribble across clearly different areas, the land under a sky when it
      // is that; else the thing found another way; else back to where it stalled at an edge first, if it did
      if !crossed.isEmpty, let found = land(under: seeds, crossed: crossed, picture: p, open: { openMask[$0] }) {
        on = found
        onLand?()
      } else if landOnly {
        return nil
      } else if let found = leaked?(least) {
        on = found
      } else {
        guard let level = stall(cost, least: least, most: Double(workable) / 3) else { return nil }
        on = cost.map { Self.step($0) <= level }
      }
      reached = on.reduce(0) { $0 + ($1 ? 1 : 0) }
    }
    fillHoles(&on, w: w, h: h, under: max(16, reached / 100))
    // softening blends the pixels on an edge, so the fill stops just short of it: a pixel next to the fill joins it
    // when, unsoftened, it's nearer the colour inside than the colour a step further out
    guard let raw else { return on }
    var grown = on
    raw.withUnsafeBufferPointer { rawBuf in
      openMask.withUnsafeBufferPointer { obBuf in
        on.withUnsafeBufferPointer { onPtr in
          grown.withUnsafeMutableBufferPointer { grBuf in
            let rw = rawBuf.baseAddress!, ob = obBuf.baseAddress!, src = onPtr.baseAddress!, dst = grBuf.baseAddress!
            @inline(__always) func far(_ a: Int, _ b: Int) -> Float {
              let a3 = a * 3, b3 = b * 3
              let dr = rw[a3] - rw[b3], dg = rw[a3 + 1] - rw[b3 + 1], db = rw[a3 + 2] - rw[b3 + 2]
              return dr * dr + dg * dg + db * db
            }
            var i = 0
            while i < n {
              if !src[i] && ob[i] {
                let x = i % w, y = i / w
                if x > 0 && src[i - 1] && (x + 1 >= w || far(i, i - 1) < far(i, i + 1)) { dst[i] = true }
                else if x + 1 < w && src[i + 1] && (x == 0 || far(i, i + 1) < far(i, i - 1)) { dst[i] = true }
                else if y > 0 && src[i - w] && (y + 1 >= h || far(i, i - w) < far(i, i + w)) { dst[i] = true }
                else if y + 1 < h && src[i + w] && (y == 0 || far(i, i + w) < far(i, i - w)) { dst[i] = true }
              }
              i += 1
            }
          }
        }
      }
    }
    return grown
  }

  /// Steps of the fill's cost, each `limit` / `steps`, for `stall`.
  static let steps = 24
  /// The step a pixel's cost is in: 0 for none, 1 up to `limit` / `steps`, … `steps` up to `limit` (and past it, never
  /// reached, more).
  static func step(_ c: Float) -> Int { c.isFinite ? Int((c / limit * Float(steps)).rounded(.up)) : Int.max }

  /// Where a fill that ran out over most of the frame stalled: the highest step of its cost (`step`) where it covers
  /// at least `least` pixels and at most `most`, and the next quarter of `limit` grows it by under 30 %: a clear edge round
  /// the thing held it there, until it got out where the edge is faint (a tower's windows stay in, its foot meets the
  /// street). nil when it never stalls: it spread the way it does over a busy texture, a little more at every step.
  /// (Going on from there to the step before it runs out all at once was tried: on a street scene
  /// it brought in some of the tower's wings and a patch of the building beside it, so it stops where it stalled.)
  static func stall(_ cost: [Float], least: Double, most: Double) -> Int? {
    var count = [Int](repeating: 0, count: steps + 1)
    for c in cost where c.isFinite { count[min(steps, step(c))] += 1 }
    var upTo = [Int](repeating: 0, count: steps + 1)      // pixels at that step or lower
    var sum = 0
    for k in 0...steps { sum += count[k]; upTo[k] = sum }
    let ahead = steps / 4
    for k in stride(from: steps - ahead, through: 1, by: -1) {
      let a = Double(upTo[k])
      if a >= least, a <= most, Double(upTo[k + ahead]) <= a * 1.3 { return k }
    }
    return nil
  }

  /// A frame softened a little (a 3 × 3 binomial blur, twice), so grain doesn't read as edges.
  static func soften(_ p: Picture) -> Picture {
    let w = p.w, h = p.h
    guard w > 0, h > 0 else { return p }
    var a = p.rgb, b = [Float](repeating: 0, count: a.count)
    let w3 = w * 3
    for _ in 0..<2 {
      a.withUnsafeBufferPointer { ap in
        b.withUnsafeMutableBufferPointer { bp in
          for y in 0..<h {
            let row = y * w3
            for x in 0..<w {
              let lx = x > 0 ? (x - 1) * 3 : 0
              let mx = x * 3
              let rx = x + 1 < w ? (x + 1) * 3 : mx
              let d = row + mx
              bp[d]     = (ap[row + lx]     + 2 * ap[d]     + ap[row + rx])     * 0.25
              bp[d + 1] = (ap[row + lx + 1] + 2 * ap[d + 1] + ap[row + rx + 1]) * 0.25
              bp[d + 2] = (ap[row + lx + 2] + 2 * ap[d + 2] + ap[row + rx + 2]) * 0.25
            }
          }
        }
      }
      b.withUnsafeBufferPointer { bp in
        a.withUnsafeMutableBufferPointer { ap in
          for y in 0..<h {
            let uy = (y > 0 ? y - 1 : 0) * w3
            let my = y * w3
            let dy = (y + 1 < h ? y + 1 : y) * w3
            for k in 0..<w3 {
              ap[my + k] = (bp[uy + k] + 2 * bp[my + k] + bp[dy + k]) * 0.25
            }
          }
        }
      }
    }
    return Picture(rgb: a, w: w, h: h)
  }

  /// Holes in `on` (parts of the rest not reaching the frame's edge) smaller than `under` pixels, filled.
  static func fillHoles(_ on: inout [Bool], w: Int, h: Int, under: Int) {
    let n = w * h
    guard n > 0 else { return }
    var seen = [Bool](repeating: false, count: n)
    var stack: [Int] = [], part: [Int] = []
    stack.reserveCapacity(1024); part.reserveCapacity(1024)
    on.withUnsafeMutableBufferPointer { onBuf in
      seen.withUnsafeMutableBufferPointer { seenBuf in
        for start in 0..<n where !onBuf[start] && !seenBuf[start] {
          part.removeAll(keepingCapacity: true)
          var edge = false
          stack.append(start); seenBuf[start] = true
          while let i = stack.popLast() {
            part.append(i)
            let x = i % w, y = i / w
            if x == 0 || y == 0 || x == w - 1 || y == h - 1 { edge = true }
            if x > 0 { let j = i - 1; if !onBuf[j] && !seenBuf[j] { seenBuf[j] = true; stack.append(j) } }
            if x + 1 < w { let j = i + 1; if !onBuf[j] && !seenBuf[j] { seenBuf[j] = true; stack.append(j) } }
            if y > 0 { let j = i - w; if !onBuf[j] && !seenBuf[j] { seenBuf[j] = true; stack.append(j) } }
            if y + 1 < h { let j = i + w; if !onBuf[j] && !seenBuf[j] { seenBuf[j] = true; stack.append(j) } }
          }
          if !edge && part.count < under { for i in part { onBuf[i] = true } }
        }
      }
    }
  }

  /// The edges round `on`'s pixels as closed loops of pixel corners (x right, y down): every boundary of it, outside and
  /// holes, so that filling them even-odd gives the pixels back.
  /// Uses flat 2-slot corner adjacency arrays (a 2D pixel grid has at most 2 outgoing boundary edges per corner) to avoid
  /// dictionary hashing and per-corner array allocations.
  static func outline(_ on: [Bool], w: Int, h: Int) -> [[CGPoint]] {
    let stride = w + 1
    let corners = stride * (h + 1)
    var outA = [Int32](repeating: -1, count: corners)
    var outB = [Int32](repeating: -1, count: corners)
    var active: [Int] = []
    active.reserveCapacity(min(corners, (w + h) * 4))
    var count = 0
    on.withUnsafeBufferPointer { onBuf in
      outA.withUnsafeMutableBufferPointer { aBuf in
        outB.withUnsafeMutableBufferPointer { bBuf in
          @inline(__always) func addEdge(_ u: Int, _ v: Int) {
            if aBuf[u] < 0 { aBuf[u] = Int32(v); active.append(u) } else { bBuf[u] = Int32(v) }
            count += 1
          }
          for y in 0..<h {
            let row = y * w
            let cTop = y * stride, cBot = (y + 1) * stride
            for x in 0..<w where onBuf[row + x] {
              if y == 0 || !onBuf[row - w + x] { addEdge(cTop + x, cTop + x + 1) }
              if x + 1 == w || !onBuf[row + x + 1] { addEdge(cTop + x + 1, cBot + x + 1) }
              if y + 1 == h || !onBuf[row + w + x] { addEdge(cBot + x + 1, cBot + x) }
              if x == 0 || !onBuf[row + x - 1] { addEdge(cBot + x, cTop + x) }
            }
          }
        }
      }
    }
    var loops: [[CGPoint]] = []
    var scan = 0
    outA.withUnsafeMutableBufferPointer { aBuf in
      outB.withUnsafeMutableBufferPointer { bBuf in
        while count > 0 {
          while scan < active.count && aBuf[active[scan]] < 0 { scan += 1 }
          guard scan < active.count else { break }
          let start = active[scan]
          var loop: [Int] = [start]
          var from = start
          var to: Int
          if bBuf[start] >= 0 {
            to = Int(bBuf[start]); bBuf[start] = -1
          } else {
            to = Int(aBuf[start]); aBuf[start] = -1
          }
          while to != start {
            loop.append(to)
            let a = Int(aBuf[to])
            guard a >= 0 else { break }
            let b = Int(bBuf[to])
            let k: Int
            if b >= 0 {
              // where two edges leave one corner (pixels touching only at it), turn right, keeping each loop simple
              let fx = from % stride, fy = from / stride
              let tx = to % stride, ty = to / stride
              let dx = tx - fx, dy = ty - fy
              let ax = a % stride, ay = a / stride
              if dx * (ay - ty) - dy * (ax - tx) > 0 {
                k = a; aBuf[to] = Int32(b); bBuf[to] = -1
              } else {
                k = b; bBuf[to] = -1
              }
            } else {
              k = a; aBuf[to] = -1
            }
            from = to; to = k
          }
          if loop.count >= 4 {
            loops.append(loop.map { CGPoint(x: $0 % stride, y: $0 / stride) })
          }
          count -= loop.count
        }
      }
    }
    return loops
  }

  /// A loop of pixel corners (`outline`, on a `w` × `h` picture) with each corner moved to the mean of it and the two
  /// either side. Found on the small picture (480 px), a curve's edge is a stair of whole pixels: drawn sharp at the
  /// frame's size that's 4 px steps on a 1920-wide frame, where the soft 512 px drawing hid them. Smoothed, a step is a
  /// ramp over a few pixels; a corner moves under a pixel (a square's is rounded that much). Corners on the picture's
  /// edge stay on it (they slide along it), so what reaches the edge still does.
  static func smoothed(_ loop: [CGPoint], w: Int, h: Int, reach: Int = 2) -> [CGPoint] {
    let n = loop.count
    guard n > 4 * reach + 2 else { return loop }
    let W = CGFloat(w), H = CGFloat(h), k = CGFloat(2 * reach + 1)
    return (0..<n).map { i in
      let p = loop[i]
      var x: CGFloat = 0, y: CGFloat = 0
      for d in -reach...reach { let q = loop[(i + d + n) % n]; x += q.x; y += q.y }
      return CGPoint(x: p.x == 0 || p.x == W ? p.x : x / k, y: p.y == 0 || p.y == H ? p.y : y / k)
    }
  }

  /// A closed loop with the corners that stray less than `epsilon` from a straight run dropped (Douglas–Peucker).
  static func simplify(_ loop: [CGPoint], epsilon: Double) -> [CGPoint] {
    guard loop.count > 4 else { return loop }
    // split at the corner farthest from the first, and straighten each half
    let far = loop.indices.max { hypot(loop[$0].x - loop[0].x, loop[$0].y - loop[0].y) < hypot(loop[$1].x - loop[0].x, loop[$1].y - loop[0].y) }!
    let a = straighten(Array(loop[0...far]), epsilon), b = straighten(Array(loop[far...]) + [loop[0]], epsilon)
    return Array(a.dropLast()) + Array(b.dropLast())
  }

  private static func straighten(_ pts: [CGPoint], _ epsilon: Double) -> [CGPoint] {
    guard pts.count > 2 else { return pts }
    var keep = [Bool](repeating: false, count: pts.count)
    keep[0] = true; keep[pts.count - 1] = true
    var spans = [(0, pts.count - 1)]
    while let (s, e) = spans.popLast() {
      guard e > s + 1 else { continue }
      let a = pts[s], b = pts[e], dx = b.x - a.x, dy = b.y - a.y, len = max(1e-9, hypot(dx, dy))
      var worst = 0.0, at = s
      for i in (s + 1)..<e {
        let d = abs(dy * (pts[i].x - a.x) - dx * (pts[i].y - a.y)) / len
        if d > worst { worst = d; at = i }
      }
      if worst > epsilon { keep[at] = true; spans.append((s, at)); spans.append((at, e)) }
    }
    return pts.indices.filter { keep[$0] }.map { pts[$0] }
  }

  /// A loop's area (signed by which way it goes).
  static func area(_ loop: [CGPoint]) -> Double {
    guard loop.count > 2 else { return 0 }
    var s = 0.0
    for i in loop.indices { let a = loop[i], b = loop[(i + 1) % loop.count]; s += a.x * b.y - b.x * a.y }
    return s / 2
  }

  /// A small binary heap of (cost, pixel), least cost first, using split contiguous arrays and single-write sift steps.
  struct Heap {
    private var costs: [Float] = []
    private var nodes: [Int32] = []
    mutating func push(_ c: Float, _ i: Int) {
      var k = costs.count
      costs.append(c)
      nodes.append(Int32(i))
      let node = Int32(i)
      costs.withUnsafeMutableBufferPointer { cb in
        nodes.withUnsafeMutableBufferPointer { nb in
          while k > 0 {
            let p = (k - 1) >> 1
            let pc = cb[p]
            if pc <= c { break }
            cb[k] = pc; nb[k] = nb[p]
            k = p
          }
          cb[k] = c; nb[k] = node
        }
      }
    }
    mutating func pop() -> (Float, Int)? {
      let count = costs.count
      guard count > 0 else { return nil }
      let topC = costs[0], topI = Int(nodes[0])
      let lastC = costs.removeLast(), lastI = nodes.removeLast()
      let rem = count - 1
      if rem > 0 {
        costs.withUnsafeMutableBufferPointer { cb in
          nodes.withUnsafeMutableBufferPointer { nb in
            var k = 0
            while true {
              let l = (k << 1) + 1
              if l >= rem { break }
              let r = l + 1
              let m = (r < rem && cb[r] < cb[l]) ? r : l
              let mc = cb[m]
              if lastC <= mc { break }
              cb[k] = mc; nb[k] = nb[m]
              k = m
            }
            cb[k] = lastC; nb[k] = lastI
          }
        }
      }
      return (topC, topI)
    }
  }
}
