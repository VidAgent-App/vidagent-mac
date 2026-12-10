// A Quick brush stroke's kept shape, worked out on every frame of the clip. Following the stroke (StrokeTracker) moves,
// grows and turns the outline found on the frame it was painted on; when the thing changes shape (a bottle turned in the
// hand, from its narrow side to its wide one), that outline no longer fits it: background inside it shows, and parts
// outside it are lost. So the shape is worked out again on each frame, out from the one it was painted on both ways, and
// kept with the track (`StrokeTrack.shapes`): where Apple's cut-out runs, the thing it sees where the shape was a frame
// before (what's brushed found again as a thing, as Auto removal's masks are, wherever the scribble's track has gone);
// else the scribble moved there by its track and snapped again, as the stroke ending on that frame would have
// (`QuickBrush.snap`). Where what it finds isn't the same thing (it overlaps the shape a frame before too little: the
// scribble slipped off it, or the fill ran somewhere else; or it's grown or shrunk too far from the stroke's own
// outline), or nothing is found, the last shape found stands in for a few frames, then the moved outline.
import Foundation
import CoreGraphics
import CoreVideo

extension StrokeTracker {
  /// How much of what's found and the moved outline must be shared (of the two together) for it to be taken as the same
  /// thing in its new shape.
  static let sameThing = 0.4
  /// Lower IoU threshold allowed for a single Vision foreground/person instance moving fast between consecutive frames
  /// when its area stays consistent and its appearance/identity matches.
  static let fastSameThing = 0.15
  /// How many times bigger or smaller than the stroke's own outline (moved, grown and turned by its track) a shape may be:
  /// each frame's is checked against the frame before, and this keeps a run of them from creeping on from the bottle to
  /// the hand, the arm and the whole person.
  static let mostChange = 4.0
  /// Cumulative area change allowed across a clip for a Vision-tracked subject (e.g. a person walking from close-up to
  /// the back of a room or back toward the camera), while per-frame jumps are still bounded by `stepMaxChange`.
  static let mostVisionChange = 16.0
  /// Maximum single-frame area growth/shrink ratio relative to the last tracked frame for a non-border Vision subject.
  static let stepMaxChange = 2.8
  /// How many frames running the last shape found stands in where none is (a frame the thing blurs in, say), moved on by
  /// the track, before the stroke's own outline is used: a frame or two of it between shapes found would flicker.
  static let carry = 5
  /// How many frames the last shape may stand in when the tracked thing is already exiting a frame border before marking
  /// it absent (`[]`), so an exiting object never lingers as a pinned ghost on the edge.
  static let borderCarry = 1
  /// Maximum luminance/chroma balanced RGB distance for a pixel to count as matching the painted subject's palette.
  static let colorMargin: Float = 0.24
  /// Minimum share of a candidate region's pixels that must lie within `colorMargin` of the subject's palette.
  static let minColorMatch = 0.50
  /// Maximum mean balanced RGB distance from candidate pixels to their nearest subject palette colour.
  static let maxMeanColorDistance: Float = 0.25
  /// Normalized distance from a frame edge that counts as touching that border.
  static let borderMargin = 0.05

  /// Frame edges a shape's bounding box can touch.
  struct Borders: OptionSet {
    let rawValue: Int
    static let left = Borders(rawValue: 1 << 0)
    static let right = Borders(rawValue: 1 << 1)
    static let top = Borders(rawValue: 1 << 2)
    static let bottom = Borders(rawValue: 1 << 3)
    static let all: Borders = [.left, .right, .top, .bottom]
  }

  /// Normalized bounding box (`0…1`) and pixel area of a mask.
  struct ShapeBox {
    var minX: Double, maxX: Double, minY: Double, maxY: Double
    var area: Int
    var width: Double { max(0, maxX - minX) }
    var height: Double { max(0, maxY - minY) }
    var centerX: Double { (minX + maxX) / 2 }
    var centerY: Double { (minY + maxY) / 2 }

    func borders(margin: Double = StrokeTracker.borderMargin) -> Borders {
      var out: Borders = []
      if minX <= margin { out.insert(.left) }
      if maxX >= 1 - margin { out.insert(.right) }
      if minY <= margin { out.insert(.top) }
      if maxY >= 1 - margin { out.insert(.bottom) }
      return out
    }

    func overlaps(_ other: ShapeBox, margin: Double = 0.05) -> Bool {
      maxX + margin >= other.minX && minX - margin <= other.maxX
        && maxY + margin >= other.minY && minY - margin <= other.maxY
    }

    /// Borders the shape is actively sliding or shrinking into, relative to `start` (where it was painted or last
    /// reached peak size after re-entry) and its largest seen area (`peakArea`): distinguishes an object leaving across
    /// an edge from a stationary or edge-anchored one (such as a waist-up person or an object parked in the outer 45%).
    func exitingBorders(from start: ShapeBox, peakArea: Int) -> Borders {
      let touching = borders()
      guard !touching.isEmpty else { return [] }
      let peak = Double(max(1, peakArea))
      let shrunk = Double(area) <= peak * 0.80
      let deeplyShrunk = Double(area) < peak * 0.65
      var out: Borders = []
      if touching.contains(.right)
          && ((minX - start.minX >= 0.08 && shrunk)
              || (width <= start.width * 0.65 && minX > start.minX + 0.04)
              || (deeplyShrunk && minX >= start.minX && centerX > start.centerX + 0.01)
              || (minX - start.minX >= 0.12 && centerX - start.centerX >= 0.10)) {
        out.insert(.right)
      }
      if touching.contains(.left)
          && ((start.maxX - maxX >= 0.08 && shrunk)
              || (width <= start.width * 0.65 && maxX < start.maxX - 0.04)
              || (deeplyShrunk && maxX <= start.maxX && centerX < start.centerX - 0.01)
              || (start.maxX - maxX >= 0.12 && start.centerX - centerX >= 0.10)) {
        out.insert(.left)
      }
      if touching.contains(.bottom)
          && ((minY - start.minY >= 0.08 && shrunk)
              || (height <= start.height * 0.65 && minY > start.minY + 0.04)
              || (deeplyShrunk && minY >= start.minY && centerY > start.centerY + 0.01)
              || (minY - start.minY >= 0.12 && centerY - start.centerY >= 0.10)) {
        out.insert(.bottom)
      }
      if touching.contains(.top)
          && ((start.maxY - maxY >= 0.08 && shrunk)
              || (height <= start.height * 0.65 && maxY < start.maxY - 0.04)
              || (deeplyShrunk && maxY <= start.maxY && centerY < start.centerY - 0.01)
              || (start.maxY - maxY >= 0.12 && start.centerY - centerY >= 0.10)) {
        out.insert(.top)
      }
      return out
    }
  }

  /// Bounding box (`0…1`) and pixel area of `on` on a `w` × `h` frame; nil when empty.
  static func shapeBox(_ on: [Bool], w: Int, h: Int) -> ShapeBox? {
    guard w > 0, h > 0, on.count == w * h else { return nil }
    var x0 = w, x1 = -1, y0 = h, y1 = -1, area = 0
    on.withUnsafeBufferPointer { buf in
      for y in 0..<h {
        let row = y * w
        for x in 0..<w where buf[row + x] {
          if x < x0 { x0 = x }; if x > x1 { x1 = x }
          if y < y0 { y0 = y }; if y > y1 { y1 = y }
          area += 1
        }
      }
    }
    guard area > 0 else { return nil }
    return ShapeBox(minX: Double(x0) / Double(w), maxX: Double(x1 + 1) / Double(w),
                    minY: Double(y0) / Double(h), maxY: Double(y1 + 1) / Double(h), area: area)
  }

  /// Representative RGB colours (0…1) of the painted subject in `picture` where `mask` is on (`> 127`), ignoring a 1-px
  /// rim and tiny outlier clusters (< 4% of the subject) so edge/shadow specks don't let dark backgrounds match later.
  static func subjectPalette(in picture: QuickBrush.Picture, where mask: [UInt8], k: Int = QuickBrush.shades) -> [SIMD3<Float>] {
    let w = picture.w, h = picture.h, n = w * h
    guard w > 0, h > 0, mask.count == n, picture.rgb.count == n * 3 else { return [] }
    // Erode 1 px inward so background bleed along the mask's rim isn't sampled as part of the subject.
    var core: [Int] = []
    var all: [Int] = []
    for y in 0..<h {
      let row = y * w
      for x in 0..<w where mask[row + x] > 127 {
        let i = row + x
        all.append(i)
        let interior = (x == 0 || mask[i - 1] > 127) && (x == w - 1 || mask[i + 1] > 127)
          && (y == 0 || mask[i - w] > 127) && (y == h - 1 || mask[i + w] > 127)
        if interior { core.append(i) }
      }
    }
    let indices = core.count >= 32 ? core : all
    guard !indices.isEmpty else { return [] }
    let step = max(1, indices.count / 4000)
    let some: [SIMD3<Float>] = Swift.stride(from: 0, to: indices.count, by: step).map { idx in
      let i = indices[idx]
      return SIMD3(picture.rgb[i * 3], picture.rgb[i * 3 + 1], picture.rgb[i * 3 + 2])
    }
    let centres = QuickBrush.means(some, k: k)
    guard centres.count > 1 else { return centres }
    // Drop tiny outlier clusters (< 4% of sampled pixels) so stray shadow pixels don't match an unrelated dark background.
    var counts = [Int](repeating: 0, count: centres.count)
    for c in some {
      var best = 0, bestD = Float.infinity
      for (j, m) in centres.enumerated() {
        let d = ((c - m) * (c - m)).sum()
        if d < bestD { bestD = d; best = j }
      }
      counts[best] += 1
    }
    let minCount = max(1, Int((Double(some.count) * 0.04).rounded(.up)))
    let significant = centres.indices.filter { counts[$0] >= minCount }.map { centres[$0] }
    if !significant.isEmpty { return significant }
    let biggest = counts.indices.max(by: { counts[$0] < counts[$1] }) ?? 0
    return [centres[biggest]]
  }

  /// Luminance/chroma balanced RGB distance between `a` and `b` (`0…1` channels): softens uniform brightness shift
  /// slightly (`√2.4 ≈ 1.55×` instead of `√3 ≈ 1.73×`) while keeping full Euclidean weight on chromaticity (`chr`), so
  /// a ~15% uniform lighting shift (`≈ 0.232`) stays within `colorMargin` (0.24) while hue or dark-vs-light background
  /// changes still reject cleanly.
  static func colorDistance(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
    let d = a - b
    let dL = (d.x + d.y + d.z) / 3
    let chr = d - SIMD3(repeating: dL)
    return (2.4 * dL * dL + (chr * chr).sum()).squareRoot()
  }

  /// Shortest `colorDistance` from `c` to any colour in `palette`.
  static func nearestColorDistance(_ c: SIMD3<Float>, _ palette: [SIMD3<Float>]) -> Float {
    var best = Float.infinity
    for m in palette { best = min(best, colorDistance(c, m)) }
    return best
  }

  /// Fast threshold `[UInt8] → [Bool]` without per-pixel closure overhead (especially significant in Debug builds).
  private static func maskBools(_ bytes: [UInt8], threshold: UInt8) -> [Bool] {
    let n = bytes.count
    var out = [Bool](repeating: false, count: n)
    bytes.withUnsafeBufferPointer { src in
      out.withUnsafeMutableBufferPointer { dst in
        for i in 0..<n { if src[i] >= threshold { dst[i] = true } }
      }
    }
    return out
  }

  /// Fast pixel count of a `[Bool]` mask.
  private static func maskArea(_ on: [Bool]) -> Int {
    let n = on.count
    var total = 0
    on.withUnsafeBufferPointer { buf in
      for i in 0..<n { if buf[i] { total += 1 } }
    }
    return total
  }

  /// Fast union of Vision instance `[UInt8]` masks (`>= 128`) into a single `[Bool]` mask + area count.
  private static func unionMasks(_ masks: [[UInt8]], count n: Int) -> (on: [Bool], area: Int) {
    var out = [Bool](repeating: false, count: n)
    var area = 0
    out.withUnsafeMutableBufferPointer { dst in
      for m in masks where m.count == n {
        m.withUnsafeBufferPointer { src in
          for i in 0..<n {
            if src[i] >= 128 && !dst[i] { dst[i] = true; area += 1 }
          }
        }
      }
    }
    return (out, area)
  }

  /// How well the pixels of `on` in `picture` fit `palette`: `(matchShare, meanDistance)`.
  static func colorFit(_ on: [Bool], in picture: QuickBrush.Picture, palette: [SIMD3<Float>]) -> (match: Double, mean: Float) {
    let n = picture.w * picture.h
    guard !palette.isEmpty, on.count == n, picture.rgb.count == n * 3 else { return (1, 0) }
    let area = maskArea(on)
    guard area > 0 else { return (0, .infinity) }
    let step = max(1, area / 2000)
    var seen = 0, sampled = 0, matched = 0
    var distSum: Float = 0
    on.withUnsafeBufferPointer { onBuf in
      picture.rgb.withUnsafeBufferPointer { rgbBuf in
        for i in 0..<n where onBuf[i] {
          if seen % step == 0 {
            let k = i * 3
            let c = SIMD3(rgbBuf[k], rgbBuf[k + 1], rgbBuf[k + 2])
            let d = nearestColorDistance(c, palette)
            distSum += d
            if d <= colorMargin { matched += 1 }
            sampled += 1
          }
          seen += 1
        }
      }
    }
    guard sampled > 0 else { return (0, .infinity) }
    return (Double(matched) / Double(sampled), distSum / Float(sampled))
  }

  /// Whether the pixels of `on` in `picture` match the tracked subject's `palette`.
  static func colorMatches(_ on: [Bool], in picture: QuickBrush.Picture, palette: [SIMD3<Float>]) -> Bool {
    guard !palette.isEmpty else { return true }
    let fit = colorFit(on, in: picture, palette: palette)
    return fit.match >= minColorMatch && fit.mean <= maxMeanColorDistance
  }

  /// Best colour fit of `on` against either the painted frame's `anchorPalette` or the gradually adapted `livePalette`.
  private static func bestSubjectColorFit(_ on: [Bool], in picture: QuickBrush.Picture,
                                          anchor: [SIMD3<Float>], live: [SIMD3<Float>]) -> (match: Double, mean: Float) {
    guard !anchor.isEmpty || !live.isEmpty else { return (1, 0) }
    if live.isEmpty { return colorFit(on, in: picture, palette: anchor) }
    if anchor.isEmpty { return colorFit(on, in: picture, palette: live) }
    let a = colorFit(on, in: picture, palette: anchor)
    let l = colorFit(on, in: picture, palette: live)
    return (l.match - Double(l.mean)) > (a.match - Double(a.mean)) ? l : a
  }

  /// Whether `on` matches either `anchor` or `live` palette under standard thresholds.
  private static func subjectColorMatches(_ on: [Bool], in picture: QuickBrush.Picture,
                                          anchor: [SIMD3<Float>], live: [SIMD3<Float>]) -> Bool {
    guard !anchor.isEmpty || !live.isEmpty else { return true }
    let fit = bestSubjectColorFit(on, in: picture, anchor: anchor, live: live)
    return fit.match >= minColorMatch && fit.mean <= maxMeanColorDistance
  }

  /// Converts a `[Bool]` mask to `[UInt8]` (`255` / `0`) for palette re-sampling.
  private static func boolMaskBytes(_ on: [Bool]) -> [UInt8] {
    let n = on.count
    var out = [UInt8](repeating: 0, count: n)
    on.withUnsafeBufferPointer { src in
      out.withUnsafeMutableBufferPointer { dst in
        for i in 0..<n where src[i] { dst[i] = 255 }
      }
    }
    return out
  }

  /// Pixel intersection and areas between a `[UInt8]` reference mask and a candidate `[UInt8]` mask (`>= 128`).
  private static func byteMaskOverlap(_ a: [UInt8], _ b: [UInt8], count n: Int) -> (both: Int, areaA: Int, areaB: Int) {
    guard a.count == n, b.count == n else { return (0, 0, 0) }
    var both = 0, areaA = 0, areaB = 0
    a.withUnsafeBufferPointer { aBuf in
      b.withUnsafeBufferPointer { bBuf in
        for i in 0..<n {
          let ia = aBuf[i] > 127
          let ib = bBuf[i] >= 128
          if ia { areaA += 1 }
          if ib { areaB += 1 }
          if ia && ib { both += 1 }
        }
      }
    }
    return (both, areaA, areaB)
  }

  /// Best overlap stats between `ref` and any instance in `candidates`.
  private static func bestInstanceMatch(_ ref: [UInt8], candidates: [[UInt8]]?, count n: Int) -> (iou: Double, recall: Double, coverage: Double) {
    guard let candidates, !candidates.isEmpty else { return (0, 0, 0) }
    var best = (iou: 0.0, recall: 0.0, coverage: 0.0)
    for c in candidates where c.count == n {
      let s = byteMaskOverlap(ref, c, count: n)
      let union = s.areaA + s.areaB - s.both
      guard union > 0, s.areaA > 0, s.areaB > 0 else { continue }
      let iou = Double(s.both) / Double(union)
      if iou > best.iou {
        best = (iou, Double(s.both) / Double(s.areaA), Double(s.both) / Double(s.areaB))
      }
    }
    return best
  }

  /// Mean RGB change inside `on` between `picture` and a reference empty frame's RGB buffer `base`.
  private static func meanRGBDiff(_ on: [Bool], in picture: QuickBrush.Picture, from base: [Float]) -> Float {
    let n = picture.w * picture.h
    guard on.count == n, picture.rgb.count == n * 3, base.count == n * 3 else { return 0 }
    var area = 0
    for i in 0..<n where on[i] { area += 1 }
    guard area > 0 else { return 0 }
    let step = max(1, area / 2000)
    var seen = 0, sampled = 0
    var sum: Float = 0
    for i in 0..<n where on[i] {
      if seen % step == 0 {
        let dr = picture.rgb[i * 3] - base[i * 3]
        let dg = picture.rgb[i * 3 + 1] - base[i * 3 + 1]
        let db = picture.rgb[i * 3 + 2] - base[i * 3 + 2]
        sum += (dr * dr + dg * dg + db * db).squareRoot()
        sampled += 1
      }
      seen += 1
    }
    return sampled > 0 ? sum / Float(sampled) : 0
  }

  /// The stroke as it is at `p` on a frame `w` × `h`: its points and outline moved, grown and turned (about the track's
  /// middle, clockwise, y down, in pixels so a turn keeps its shape on a frame that isn't square), and its brush grown.
  static func moved(_ s: EditDocument.Stroke, to p: StrokeTrack.Place, w: Int, h: Int) -> EditDocument.Stroke {
    let W = Double(w), H = Double(h)
    let c = p.center.map { CGPoint(x: $0.x * W, y: $0.y * H) } ?? .zero
    let a = p.turn * .pi / 180, k = p.center == nil ? 1 : p.scale
    let cs = cos(a) * k, sn = sin(a) * k
    func at(_ q: [Double]) -> [Double] {
      guard q.count >= 2 else { return q }
      var x = q[0] * W, y = q[1] * H
      if p.center != nil {
        let dx = x - c.x, dy = y - c.y
        x = c.x + cs * dx - sn * dy; y = c.y + sn * dx + cs * dy
      }
      return [(x / W + p.offset.x), (y / H + p.offset.y)]
    }
    var out = s
    out.points = s.points.map(at)
    out.fill = s.fill?.map { $0.map(at) }
    out.size = s.size * k
    return out
  }

  /// The stroke's kept shape on a frame where its track puts it at `p` (`picture`: that frame; `subjects`: what Apple's
  /// cut-out sees in it, nil where it can't run), when that's the same thing (`sameThing`) as `reference` (the shape
  /// found on a frame next to it, where it is on this one), else as the moved outline:
  /// - The things Apple's cut-out sees there that lie mostly inside that shape, or fill a good part of it (the bottle and
  ///   the hand holding it, as Auto removal's masks are made): what's brushed found again as a thing, wherever its track
  ///   has gone (a track of a patch as big as the frame hardly moves);
  /// - else the scribble moved there and snapped again, as the stroke ending on that frame would have.
  /// nil where neither is the same thing, or nothing's found: the moved outline is used there.
  /// `land`: the painted frame's scribble kept the land under a sky (QuickBrush.land). Then only the land found again
  /// counts, and without it nothing is (the shape before, then the moved outline, stand in); without it, the land's rule
  /// isn't asked at all. Each frame holds the painted frame's choice, so a shot crossing one of the rule's lines partway
  /// (a tree going past, a pan) doesn't jump between keeping the land and cutting back.
  static func reshape(_ s: EditDocument.Stroke, at p: StrokeTrack.Place, picture: QuickBrush.Picture, subjects: [[UInt8]]?,
                      reference: [[[Double]]]? = nil, land: Bool = false, palette: [SIMD3<Float>]? = nil,
                      shrinkingAtBorder: Bool = false, atBorder: Bool = false) -> [[[Double]]]? {
    guard s.erase != true, s.fill?.isEmpty == false else { return nil }
    let w = picture.w, h = picture.h
    let there = moved(s, to: p, w: w, h: h)
    let thereOn = Cutout.strokeBytes(there, w: w, h: h).map { $0 > 127 }
    let guess: [Bool]
    if let reference {
      var near = there
      near.fill = reference
      guess = Cutout.strokeBytes(near, w: w, h: h).map { $0 > 127 }
    } else {
      guess = thereOn
    }
    let own = thereOn.reduce(0) { $0 + ($1 ? 1 : 0) }
    return reshapePrepared(there: there, own: own, guess: guess, hasReference: reference != nil,
                           picture: picture, subjects: subjects, land: land, palette: palette,
                           shrinkingAtBorder: shrinkingAtBorder, atBorder: atBorder || shrinkingAtBorder)?.loops
  }

  /// Core per-frame shape finder operating on pre-rasterized `there` / `guess` masks so `shapes` avoids duplicate
  /// stroke rasterization per frame. Returns the accepted loops, their `ShapeBox`, raster mask, IoU against `guess`,
  /// and whether it came from a Vision instance mask.
  private static func reshapePrepared(there: EditDocument.Stroke, own: Int, guess: [Bool], hasReference: Bool,
                                      picture: QuickBrush.Picture, subjects: [[UInt8]]?, personSubjects: [[UInt8]]? = nil,
                                      tracksPerson: Bool = false, land: Bool,
                                      palette: [SIMD3<Float>]?, livePalette: [SIMD3<Float>]? = nil,
                                      lastArea: Int? = nil, allowVisionScale: Bool = false,
                                      shrinkingAtBorder: Bool, atBorder: Bool) -> (loops: [[[Double]]], box: ShapeBox, on: [Bool], iou: Double, fromVision: Bool)? {
    let w = picture.w, h = picture.h, n = w * h
    let size = maskArea(guess)
    let borderAllowed = atBorder || shrinkingAtBorder
    let anchor = palette ?? []
    let live = livePalette ?? []
    guard size > 0 else { return nil }
    func evaluate(_ on: [Bool], isVision: Bool, isPersonCandidate: Bool, relaxedPerson: Bool) -> Double? {
      var both = 0, either = 0, area = 0
      on.withUnsafeBufferPointer { onBuf in
        guess.withUnsafeBufferPointer { gBuf in
          for i in 0..<n {
            let a = onBuf[i], b = gBuf[i]
            if a || b {
              either += 1
              if a { area += 1; if b { both += 1 } }
            }
          }
        }
      }
      guard either > 0, area > 0 else { return nil }
      let iou = Double(both) / Double(either)
      let maxFactor = (isVision && allowVisionScale) ? mostVisionChange : mostChange
      let cap = Double(own > 0 ? own : size) * maxFactor
      let floor = (borderAllowed || own == 0) && hasReference ? Double(max(16, size / 4)) : Double(own) / maxFactor
      guard Double(area) <= cap, Double(area) >= floor else { return nil }
      if isVision && allowVisionScale && !borderAllowed, let lastArea, lastArea > 0 {
        guard Double(area) <= Double(lastArea) * stepMaxChange && Double(area) >= Double(lastArea) / stepMaxChange else { return nil }
      }
      // While the subject is actively shrinking toward an exit border, reject a sudden jump onto a much larger region.
      if shrinkingAtBorder && hasReference && Double(area) > Double(size) * 1.6 { return nil }
      let hasPalette = !anchor.isEmpty || !live.isEmpty
      let colorOK: Bool
      if !hasPalette {
        colorOK = true
      } else if relaxedPerson && isPersonCandidate && tracksPerson && !shrinkingAtBorder {
        // A tracked person turning around or walking into room shadow stays continuous if they overlap strongly or
        // still retain a loose colour resemblance.
        if iou >= 0.45 {
          colorOK = true
        } else {
          let fit = bestSubjectColorFit(on, in: picture, anchor: anchor, live: live)
          colorOK = fit.match >= 0.30 || fit.mean <= 0.34
        }
      } else {
        colorOK = subjectColorMatches(on, in: picture, anchor: anchor, live: live)
      }
      guard colorOK else { return nil }
      if iou >= sameThing { return iou }
      // Fast-moving Vision subject: allow lower IoU between consecutive frames when size is steady and not exiting.
      if isVision && !shrinkingAtBorder && iou >= fastSameThing {
        let ref = lastArea ?? size
        if ref > 0 && Double(area) <= Double(ref) * 2.2 && Double(area) >= Double(ref) * 0.45 {
          return iou
        }
      }
      return nil
    }
    func finalize(_ rawOn: [Bool], iou: Double, fromVision: Bool) -> (loops: [[[Double]]], box: ShapeBox, on: [Bool], iou: Double, fromVision: Bool)? {
      var on = rawOn
      let area = maskArea(on)
      QuickBrush.fillHoles(&on, w: w, h: h, under: max(16, area / 100))
      guard let loops = QuickBrush.loops(on, w: w, h: h), let box = shapeBox(on, w: w, h: h) else { return nil }
      return (loops, box, on, iou, fromVision)
    }
    // 1. When tracking a person, check individual person-instance masks first so nearby furniture/walls never merge
    //    into the subject and multiple people in the room stay cleanly separated.
    if !land, tracksPerson, let people = personSubjects, !people.isEmpty {
      let validPeople = people.filter { $0.count == n }
      let solePerson = validPeople.count == 1
      var overlapping: [(on: [Bool], iou: Double, fit: (match: Double, mean: Float))] = []
      for m in validPeople {
        let on = maskBools(m, threshold: 128)
        var both = 0, either = 0, area = 0
        on.withUnsafeBufferPointer { onBuf in
          guess.withUnsafeBufferPointer { gBuf in
            for i in 0..<n {
              let a = onBuf[i], b = gBuf[i]
              if a || b {
                either += 1
                if a { area += 1; if b { both += 1 } }
              }
            }
          }
        }
        guard either > 0, area > 0 else { continue }
        let rawIoU = Double(both) / Double(either)
        guard both * 2 >= area || both * 10 >= size * 3 || rawIoU >= fastSameThing else { continue }
        let fit = bestSubjectColorFit(on, in: picture, anchor: anchor, live: live)
        overlapping.append((on, rawIoU, fit))
      }
      let relaxed = solePerson || overlapping.count == 1
      var bestPerson: (on: [Bool], iou: Double, score: Double)?
      for cand in overlapping {
        guard let iou = evaluate(cand.on, isVision: true, isPersonCandidate: true, relaxedPerson: relaxed) else { continue }
        let score = iou * 1.6 + (cand.fit.match - Double(cand.fit.mean)) * 0.6
        if bestPerson == nil || score > bestPerson!.score {
          bestPerson = (cand.on, iou, score)
        }
      }
      if let win = bestPerson, let res = finalize(win.on, iou: win.iou, fromVision: true) {
        return res
      }
    }
    // 2. Filter Vision foreground subjects against the subject's palette BEFORE computing `picked` so a colour-mismatched
    //    overlapping instance can neither contaminate the `picked` union nor leak unfiltered into `QuickBrush.snapped`.
    var usableSubjects: [[UInt8]]?
    if let subjects, !land {
      let hasPalette = !anchor.isEmpty || !live.isEmpty
      let matching: [[UInt8]]
      if hasPalette {
        matching = subjects.filter { m in
          guard m.count == n else { return false }
          return subjectColorMatches(maskBools(m, threshold: 128), in: picture, anchor: anchor, live: live)
        }
      } else {
        matching = subjects.filter { $0.count == n }
      }
      usableSubjects = matching.isEmpty ? nil : matching
      let picked = matching.filter { m in
        var area = 0, inside = 0, either = 0
        m.withUnsafeBufferPointer { mBuf in
          guess.withUnsafeBufferPointer { gBuf in
            for i in 0..<n {
              let a = mBuf[i] >= 128, b = gBuf[i]
              if a || b {
                either += 1
                if a { area += 1; if b { inside += 1 } }
              }
            }
          }
        }
        guard area > 0 else { return false }
        let rawIoU = either > 0 ? Double(inside) / Double(either) : 0
        return inside * 2 >= area || inside * 10 >= size * 3 || rawIoU >= fastSameThing
      }
      if !picked.isEmpty {
        // Evaluate both the union of overlapping matching instances (preserves a subject split into 2 Vision masks)
        // and each individual instance (prevents two adjacent matching subjects from fusing) and pick the tighter match.
        var best: (on: [Bool], iou: Double)?
        if picked.count > 1 {
          for m in picked {
            let on = maskBools(m, threshold: 128)
            if let iou = evaluate(on, isVision: true, isPersonCandidate: false, relaxedPerson: false),
               best == nil || iou > best!.iou {
              best = (on, iou)
            }
          }
        }
        let (unionOn, _) = unionMasks(picked, count: n)
        if let unionIoU = evaluate(unionOn, isVision: true, isPersonCandidate: false, relaxedPerson: false),
           best == nil || unionIoU >= best!.iou - 0.02 {
          best = (unionOn, unionIoU)
        }
        if let win = best, let res = finalize(win.on, iou: win.iou, fromVision: true) {
          return res
        }
      }
      // If Vision ran on this frame, found no colour-matching foreground subject, and even the expected `guess` region
      // no longer matches the tracked subject's palette, skip the expensive CPU flood-fill/graph-cut fallback (which
      // would only run on empty background and be rejected by `evaluate` anyway).
      let hasAnyPerson = !(personSubjects?.isEmpty ?? true)
      if usableSubjects == nil && !hasAnyPerson && hasPalette && !subjectColorMatches(guess, in: picture, anchor: anchor, live: live) {
        return nil
      }
    }
    var scribble = there
    scribble.fill = nil
    if land { keepLandscapeScribbleOnFrame(&scribble) }
    // (nothing cut out round it: Custom removal on its own keeps only what's brushed; over Auto, what's found is kept
    // with what Auto keeps, as the stroke's outline is)
    guard let found = QuickBrush.snapped(scribble, picture: picture, cut: nil, subjects: land ? nil : usableSubjects, landscape: land, landOnly: land, useEdgeTAM: false),
          found.land == land else { return nil }
    var b = there
    b.fill = found.fill
    let on = maskBools(Cutout.strokeBytes(b, w: w, h: h), threshold: 128)
    guard let iou = evaluate(on, isVision: false, isPersonCandidate: false, relaxedPerson: false),
          let box = shapeBox(on, w: w, h: h) else { return nil }
    return (found.fill, box, on, iou, false)
  }

  /// Full-frame Vision re-identification when a moving subject shifts faster than single-frame overlap or emerges from
  /// behind furniture/occlusion inside the room. Uses person-instance identity (when tracking a person) plus colour
  /// appearance, motion-predicted proximity, and size consistency so it re-locks onto the selected subject instead of
  /// reverting to the static painted area.
  private static func reidentifySubject(in picture: QuickBrush.Picture, subjects: [[UInt8]]?, personSubjects: [[UInt8]]?,
                                        tracksPerson: Bool, predictedCenter: CGPoint, refArea: Int, startArea: Int,
                                        guessArea: Int, missed: Int, anchorPalette: [SIMD3<Float>],
                                        livePalette: [SIMD3<Float>], shrinkingAtBorder: Bool) -> (loops: [[[Double]]], box: ShapeBox, on: [Bool], fromPerson: Bool)? {
    let w = picture.w, h = picture.h, n = w * h
    let minAllowed = max(16, Int((Double(max(1, startArea)) / mostVisionChange).rounded()))
    let maxAllowed = Int((Double(max(1, startArea)) * mostVisionChange).rounded())
    let maxDist = min(0.92, 0.24 + 0.06 * Double(missed + 1))
    let hasPalette = !anchorPalette.isEmpty || !livePalette.isEmpty
    func makeResult(_ rawOn: [Bool], fromPerson: Bool) -> (loops: [[[Double]]], box: ShapeBox, on: [Bool], fromPerson: Bool)? {
      var filled = rawOn
      let area = maskArea(filled)
      QuickBrush.fillHoles(&filled, w: w, h: h, under: max(16, area / 100))
      guard let loops = QuickBrush.loops(filled, w: w, h: h), let box = shapeBox(filled, w: w, h: h) else { return nil }
      return (loops, box, filled, fromPerson)
    }

    // 1. Person-instance re-identification when the user picked a person.
    if tracksPerson, let people = personSubjects {
      let valid = people.filter { $0.count == n }
      if !valid.isEmpty {
        let solePerson = valid.count == 1
        var best: (on: [Bool], score: Double)?
        for m in valid {
          let on = maskBools(m, threshold: 128)
          guard let b = shapeBox(on, w: w, h: h) else { continue }
          guard b.area >= minAllowed && b.area <= maxAllowed else { continue }
          if shrinkingAtBorder && guessArea > 0 && Double(b.area) > Double(guessArea) * 1.6 { continue }
          let dist = hypot(b.centerX - predictedCenter.x, b.centerY - predictedCenter.y)
          let fit = bestSubjectColorFit(on, in: picture, anchor: anchorPalette, live: livePalette)
          let areaRatio = refArea > 0 ? max(Double(b.area) / Double(refArea), Double(refArea) / Double(b.area)) : 1.0
          if solePerson {
            guard !shrinkingAtBorder || dist <= maxDist else { continue }
            guard dist <= maxDist || !hasPalette || fit.match >= 0.25 || fit.mean <= 0.38 else { continue }
            let score = (fit.match - Double(fit.mean)) - dist * 0.6 - log(max(1.0, areaRatio)) * 0.15
            if best == nil || score > best!.score { best = (on, score) }
          } else {
            guard dist <= maxDist && areaRatio <= 4.5 else { continue }
            if hasPalette {
              guard fit.match >= 0.45 && fit.mean <= 0.26 else { continue }
            }
            let score = (fit.match - Double(fit.mean)) * 1.5 - dist * 0.8 - log(max(1.0, areaRatio)) * 0.2
            if best == nil || score > best!.score { best = (on, score) }
          }
        }
        if let win = best, let res = makeResult(win.on, fromPerson: true) {
          return res
        }
      }
    }

    // 2. General foreground-instance re-identification (moving objects, pets, or person fallback when person detector drops).
    guard !shrinkingAtBorder, let subjects, !subjects.isEmpty else { return nil }
    var best: (on: [Bool], score: Double)?
    for m in subjects where m.count == n {
      let on = maskBools(m, threshold: 128)
      guard let b = shapeBox(on, w: w, h: h) else { continue }
      guard b.area >= minAllowed && b.area <= maxAllowed else { continue }
      let areaRatio = refArea > 0 ? max(Double(b.area) / Double(refArea), Double(refArea) / Double(b.area)) : 1.0
      guard areaRatio <= 4.0 else { continue }
      let dist = hypot(b.centerX - predictedCenter.x, b.centerY - predictedCenter.y)
      guard dist <= maxDist else { continue }
      let fit = bestSubjectColorFit(on, in: picture, anchor: anchorPalette, live: livePalette)
      if hasPalette {
        guard fit.match >= 0.55 && fit.mean <= 0.23 else { continue }
      }
      let score = (fit.match - Double(fit.mean)) * 1.5 - dist * 0.7 - log(max(1.0, areaRatio)) * 0.2
      if best == nil || score > best!.score { best = (on, score) }
    }
    if let win = best, let res = makeResult(win.on, fromPerson: false) {
      return res
    }
    return nil
  }

  /// Keeps a landscape scribble's horizontal span inside the frame (`0.05…0.95`) when camera pan tracks the ground more
  /// than half a frame sideways, while preserving each point's tracked vertical height (`y`).
  private static func keepLandscapeScribbleOnFrame(_ scribble: inout EditDocument.Stroke) {
    let xs = scribble.points.compactMap { $0.count >= 2 ? $0[0] : nil }
    guard let minX = xs.min(), let maxX = xs.max() else { return }
    let shift: Double
    if maxX - minX > 0.90 {
      shift = 0.5 - (minX + maxX) * 0.5
    } else if minX < 0.05 {
      shift = 0.05 - minX
    } else if maxX > 0.95 {
      shift = 0.95 - maxX
    } else {
      return
    }
    scribble.points = scribble.points.map { pt in
      guard pt.count >= 2 else { return pt }
      return [min(0.98, max(0.02, pt[0] + shift)), pt[1]]
    }
  }

  /// Whether a Quick brush scribble, as painted on `picture` (the frame it was painted on), kept the land under a sky
  /// (QuickBrush.land): what the frames it's followed through hold to (`reshape`). `subjects`: what Apple's cut-out sees
  /// in it, as the painted frame's snap had them (a scribble lying on one of those takes it, not the land). The land
  /// found here must also be the same thing (`sameThing`) as the stroke's own fill: the editor's snap saw the cut-out so
  /// far (what's kept already isn't filled again), this doesn't, so the two can differ (a Quick brush over Auto removal
  /// filling only the hills): then it's taken as not the land, and no frame jumps out to the whole of it.
  public static func keepsLand(_ s: EditDocument.Stroke, picture: QuickBrush.Picture, subjects: [[UInt8]]?) -> Bool {
    guard s.erase != true, s.fill?.isEmpty == false else { return false }
    var scribble = s
    scribble.fill = nil
    guard let found = QuickBrush.snapped(scribble, picture: picture, cut: nil, subjects: subjects, landscape: true, useEdgeTAM: false), found.land else { return false }
    let w = picture.w, h = picture.h
    var b = s
    b.fill = found.fill
    let own = Cutout.strokeBytes(s, w: w, h: h), land = Cutout.strokeBytes(b, w: w, h: h)
    var both = 0, either = 0
    for i in 0..<(w * h) where own[i] > 127 || land[i] > 127 { either += 1; if own[i] > 127 && land[i] > 127 { both += 1 } }
    return either > 0 && Double(both) / Double(either) >= sameThing
  }

  /// Fast pre-check while `exited == true`: returns `true` if pixels inside the exit border band (14% strip along
  /// `borders`) or around `lastBox` BOTH visibly changed since `base` AND match the tracked subject's `palette`,
  /// so Vision is skipped on static empty post-exit frames and fading shadows.
  private static func exitedRegionChanged(in picture: QuickBrush.Picture, from base: [Float],
                                          palette: [SIMD3<Float>], borders: Borders, lastBox: ShapeBox?) -> Bool {
    let w = picture.w, h = picture.h, n = w * h
    guard w > 0, h > 0, picture.rgb.count == n * 3, base.count == n * 3 else { return true }
    let bxL = borders.contains(.left) ? Int((Double(w) * 0.14).rounded(.up)) : -1
    let bxR = borders.contains(.right) ? Int((Double(w) * 0.86).rounded(.down)) : w
    let byT = borders.contains(.top) ? Int((Double(h) * 0.14).rounded(.up)) : -1
    let byB = borders.contains(.bottom) ? Int((Double(h) * 0.86).rounded(.down)) : h
    let lx0 = lastBox.map { max(0, Int((($0.minX - 0.05) * Double(w)).rounded(.down))) } ?? w
    let lx1 = lastBox.map { min(w - 1, Int((($0.maxX + 0.05) * Double(w)).rounded(.up))) } ?? -1
    let ly0 = lastBox.map { max(0, Int((($0.minY - 0.05) * Double(h)).rounded(.down))) } ?? h
    let ly1 = lastBox.map { min(h - 1, Int((($0.maxY + 0.05) * Double(h)).rounded(.up))) } ?? -1
    var changed = 0, sampled = 0
    let threshSq: Float = 0.12 * 0.12
    picture.rgb.withUnsafeBufferPointer { rgb in
      base.withUnsafeBufferPointer { baseBuf in
        var y = 0
        while y < h {
          let inYBand = y <= byT || y >= byB
          let inLastY = y >= ly0 && y <= ly1
          if inYBand || inLastY || bxL >= 0 || bxR < w {
            let row = y * w
            var x = 0
            while x < w {
              if inYBand || x <= bxL || x >= bxR || (inLastY && x >= lx0 && x <= lx1) {
                let k = (row + x) * 3
                let r = rgb[k], g = rgb[k + 1], b = rgb[k + 2]
                let dr = r - baseBuf[k], dg = g - baseBuf[k + 1], db = b - baseBuf[k + 2]
                sampled += 1
                if dr * dr + dg * dg + db * db >= threshSq,
                   (palette.isEmpty || nearestColorDistance(SIMD3(r, g, b), palette) <= colorMargin) {
                  changed += 1
                  if changed >= 6 { return }
                }
              }
              x += 3
            }
          }
          y += 3
        }
      }
    }
    return changed >= 6 || (sampled > 0 && changed * 50 >= sampled)
  }

  /// Bounded lookahead prefetch for Vision foreground / person instances so Neural Engine / GPU Vision overlaps with
  /// CPU shape matching and contour extraction during active tracking, stopping immediately once `exited == true`.
  private final class VisionPrefetch: @unchecked Sendable {
    enum Mode { case foreground, person, both }
    struct Result { let foreground: [[UInt8]]?; let people: [[UInt8]]? }
    private let queue = DispatchQueue(label: "com.vidagent.stroke.vision", qos: .userInitiated, attributes: .concurrent)
    private let slots = DispatchSemaphore(value: 2)
    private let lock = NSLock()
    private var entries: [Int: (sem: DispatchSemaphore, result: Result?)] = [:]
    private var stopped = false
    private let count: Int
    private let bufferAt: (Int) -> CVPixelBuffer?
    private let w: Int, h: Int
    private let mode: Mode

    init(count: Int, bufferAt: @escaping (Int) -> CVPixelBuffer?, w: Int, h: Int, mode: Mode) {
      self.count = count; self.bufferAt = bufferAt; self.w = w; self.h = h; self.mode = mode
    }

    private func run(_ pb: CVPixelBuffer) -> Result {
      autoreleasepool {
        switch mode {
        case .foreground:
          return Result(foreground: QuickBrush.subjects(pb, w: w, h: h), people: nil)
        case .person:
          return Result(foreground: nil, people: QuickBrush.personSubjects(pb, w: w, h: h))
        case .both:
          return Result(foreground: QuickBrush.subjects(pb, w: w, h: h), people: QuickBrush.personSubjects(pb, w: w, h: h))
        }
      }
    }

    func schedule(_ i: Int) {
      guard i >= 0, i < count else { return }
      lock.lock()
      if stopped || entries[i] != nil { lock.unlock(); return }
      lock.unlock()
      guard let pb = bufferAt(i) else { return }
      lock.lock()
      if stopped || entries[i] != nil { lock.unlock(); return }
      let sem = DispatchSemaphore(value: 0)
      entries[i] = (sem, nil)
      lock.unlock()
      queue.async { [weak self] in
        guard let self else { sem.signal(); return }
        self.slots.wait()
        defer { self.slots.signal() }
        self.lock.lock()
        let isStopped = self.stopped || self.entries[i] == nil
        self.lock.unlock()
        let res: Result? = isStopped ? nil : self.run(pb)
        self.lock.lock()
        if self.entries[i] != nil { self.entries[i] = (sem, res) }
        self.lock.unlock()
        sem.signal()
      }
    }

    func take(_ i: Int, fallback pb: CVPixelBuffer) -> Result {
      lock.lock()
      let entry = entries[i]
      lock.unlock()
      if let entry {
        entry.sem.wait()
        lock.lock()
        let res = entries.removeValue(forKey: i)?.result
        lock.unlock()
        if let res { return res }
      }
      return run(pb)
    }

    func reset() {
      lock.lock()
      entries.removeAll()
      lock.unlock()
    }

    func stop() {
      lock.lock()
      stopped = true
      entries.removeAll()
      lock.unlock()
    }
  }

  /// The kept shape on each of the frames (`frames`, as `read` gives them, w × h; `track`: the stroke's track over them,
  /// its times theirs), the frame it was painted on (`start`) left to its own outline. Out from there both ways, each
  /// frame's taken when it's the same thing as the last one found (moved on by the track or predicted subject motion)
  /// and matches the painted subject's identity/colours: a person or foreground object moving around the room, changing
  /// size/pose, or emerging from brief occlusion is re-identified and kept across the clip. When the tracked thing
  /// leaves across a frame edge, subsequent frames record an explicit empty outline (`[]`) so no ghost mask remains
  /// behind. `progress` hears 0…1. Nil for a stroke that isn't Quick brush's keep stroke (`reshapes`): an exact outline,
  /// with no scribble to snap again, is kept as given.
  static func shapes(_ s: EditDocument.Stroke, frames: [(t: Double, buffer: CVPixelBuffer)], w: Int, h: Int, start: Int, track: StrokeTrack,
                     subjectsProvider: ((Int, QuickBrush.Picture) -> [[UInt8]]?)? = nil,
                     personSubjectsProvider: ((Int, QuickBrush.Picture) -> [[UInt8]]?)? = nil,
                     progress: ((Double) -> Void)? = nil) throws -> [[[[Double]]]?]? {
    try shapes(s, frameCount: frames.count, bufferAt: { frames.indices.contains($0) ? frames[$0].buffer : nil },
               w: w, h: h, start: start, track: track,
               subjectsProvider: subjectsProvider, personSubjectsProvider: personSubjectsProvider, progress: progress)
  }

  /// Streaming-capable variant of `shapes(_:frames:...)` that fetches pixel buffers on demand via `bufferAt`
  /// (e.g., from a bounded sliding chunk cache on long clips) and drains autoreleased Vision/CI objects each frame.
  static func shapes(_ s: EditDocument.Stroke, frameCount: Int, bufferAt: @escaping (Int) -> CVPixelBuffer?,
                     w: Int, h: Int, start: Int, track: StrokeTrack,
                     subjectsProvider: ((Int, QuickBrush.Picture) -> [[UInt8]]?)? = nil,
                     personSubjectsProvider: ((Int, QuickBrush.Picture) -> [[UInt8]]?)? = nil,
                     progress: ((Double) -> Void)? = nil) throws -> [[[[Double]]]?]? {
    guard s.reshapes, track.times.count == frameCount, start >= 0, start < frameCount else { return nil }
    var out = [[[[Double]]]?](repeating: nil, count: frameCount)
    var found = 0, absent = 0, done = 0
    let customProviders = subjectsProvider != nil || personSubjectsProvider != nil
    let getSubjects: (Int, QuickBrush.Picture) -> [[UInt8]]? = subjectsProvider ?? { i, _ in
      guard let pb = bufferAt(i) else { return nil }
      return autoreleasepool { QuickBrush.subjects(pb, w: w, h: h) }
    }
    let getPeople: (Int, QuickBrush.Picture) -> [[UInt8]]? = personSubjectsProvider ?? { i, _ in
      guard !customProviders, let pb = bufferAt(i) else { return nil }
      return autoreleasepool { QuickBrush.personSubjects(pb, w: w, h: h) }
    }
    // (the painted frame's choice, held on every frame: the land under a sky, or not)
    let startPicture: QuickBrush.Picture? = autoreleasepool {
      guard let pb = bufferAt(start) else { return nil }
      return QuickBrush.picture(pb, w: w, h: h)
    }
    let startForeground = startPicture.flatMap { getSubjects(start, $0) }
    let land = startPicture.map { keepsLand(s, picture: $0, subjects: startForeground) } ?? false
    let startMask = Cutout.strokeBytes(s, w: w, h: h)
    let startBox = shapeBox(startMask.map { $0 > 127 }, w: w, h: h)
    let startPeople = (!land ? startPicture.flatMap { getPeople(start, $0) } : nil)
    let n = w * h
    let startPersonMatch = bestInstanceMatch(startMask, candidates: startPeople, count: n)
    let startFgMatch = bestInstanceMatch(startMask, candidates: startForeground, count: n)
    let tracksPerson = !land && (startPersonMatch.iou >= 0.55
      || (startPersonMatch.recall >= 0.65 && startPersonMatch.coverage >= 0.45 && startFgMatch.iou < startPersonMatch.iou + 0.15))
    let purePerson = tracksPerson && startPersonMatch.iou >= 0.72
    let startsAsVision = !land && (tracksPerson || startFgMatch.iou >= 0.50)
    let anchorPalette = !land ? (startPicture.map { subjectPalette(in: $0, where: startMask) } ?? []) : []
    let prefetchMode: VisionPrefetch.Mode = purePerson ? .person : (tracksPerson ? .both : .foreground)
    let prefetch = (!land && !customProviders) ? VisionPrefetch(count: frameCount, bufferAt: bufferAt, w: w, h: h, mode: prefetchMode) : nil
    defer { prefetch?.stop() }
    for way in [Array((start + 1)..<max(start + 1, frameCount)), Array((0..<start).reversed())] {
      prefetch?.reset()
      var last: (loops: [[[Double]]], offset: CGPoint, box: ShapeBox, on: [Bool], rgb: [Float])?
      var anchorBox = startBox
      var peakArea = startBox?.area ?? 0
      var lastTrackedArea = startBox?.area ?? 0
      var livePalette = anchorPalette
      var framesSincePaletteRefresh = 0
      var velocity = CGPoint.zero
      var visionDriven = startsAsVision
      var reentering = false
      var hasReacquired = false
      var missed = 0
      var exited = false
      var exitBorders: Borders = []
      var exitRGB: [Float]?
      var exitRGBClean = false
      if land {
        // Landscape follow-through (`land == true`): on long clips (> 36 frames), snap full landscape keyframes every 3rd
        // frame (10 Hz, plus the first and last frames and any large jump or cut) in parallel across CPU cores, and move
        // the snapped horizon along the tracked sub-pixel offset on the 1–2 frames in between while keeping frame-edge
        // vertices flush on 0 / 1 so panning never opens a rim at the sides or bottom.
        func shiftedLandLoops(_ loops: [[[Double]]], dx: Double, dy: Double) -> [[[Double]]] {
          loops.map { loop in
            loop.map { pt in
              guard pt.count >= 2 else { return pt }
              let x = pt[0] <= 0.002 ? 0 : (pt[0] >= 0.998 ? 1 : min(1, max(0, pt[0] + dx)))
              let y = pt[1] <= 0.002 ? 0 : (pt[1] >= 0.998 ? 1 : min(1, max(0, pt[1] + dy)))
              return [x, y]
            }
          }
        }
        func snapLandFrame(_ i: Int, place: StrokeTrack.Place, picture: QuickBrush.Picture) -> (
          thereArea: Int, thereBordersEmpty: Bool, thereOn: [Bool],
          candidate: (loops: [[[Double]]], box: ShapeBox, on: [Bool])?
        ) {
          let there = moved(s, to: place, w: w, h: h)
          let thereOn = maskBools(Cutout.strokeBytes(there, w: w, h: h), threshold: 128)
          let thereBox = shapeBox(thereOn, w: w, h: h)
          var scribble = there
          scribble.fill = nil
          keepLandscapeScribbleOnFrame(&scribble)
          var candidate: (loops: [[[Double]]], box: ShapeBox, on: [Bool])?
          if let found = QuickBrush.snapped(scribble, picture: picture, cut: nil, subjects: nil, landscape: true, landOnly: true, useEdgeTAM: false),
             found.land {
            var b = there
            b.fill = found.fill
            let on = maskBools(Cutout.strokeBytes(b, w: w, h: h), threshold: 128)
            if let box = shapeBox(on, w: w, h: h) {
              candidate = (found.fill, box, on)
            }
          }
          return (thereBox?.area ?? 0, thereBox?.borders().isEmpty ?? true, thereOn, candidate)
        }
        func sceneChanged(_ pic: QuickBrush.Picture, from baseRGB: [Float]) -> Bool {
          let total = w * h
          guard total > 0, pic.rgb.count == total * 3, baseRGB.count == total * 3 else { return true }
          let step = max(1, total / 1024)
          var sum: Float = 0, count = 0
          pic.rgb.withUnsafeBufferPointer { aBuf in
            baseRGB.withUnsafeBufferPointer { bBuf in
              let a = aBuf.baseAddress!, b = bBuf.baseAddress!
              var idx = 0
              while idx < total {
                let k = idx * 3
                let dr = a[k] - b[k], dg = a[k + 1] - b[k + 1], db = a[k + 2] - b[k + 2]
                sum += (dr * dr + dg * dg + db * db).squareRoot()
                count += 1
                idx += step
              }
            }
          }
          return count > 0 && (sum / Float(count)) > 0.14
        }
        struct LandPrecomputed: @unchecked Sendable {
          var snapped: Bool = false
          var place: StrokeTrack.Place = .still
          var picture: QuickBrush.Picture?
          var thereArea: Int = 0
          var thereBordersEmpty: Bool = true
          var thereOn: [Bool] = []
          var candidate: (loops: [[[Double]]], box: ShapeBox, on: [Bool])?
        }
        let keyStride = way.count > 36 ? 3 : 1
        let places = way.map { track.place(at: track.times[$0]) }
        let wantsSnap: [Bool] = way.indices.map { pos in
          if keyStride == 1 || pos == 0 || pos == way.count - 1 || pos % keyStride == 0 { return true }
          let prev = places[pos - 1], cur = places[pos]
          let jump = hypot((cur.offset.x - prev.offset.x) * Double(w), (cur.offset.y - prev.offset.y) * Double(h))
          return jump > 4.0
        }
        let batchFrames = keyStride == 1 ? 12 : 24
        var base = 0
        while base < way.count {
          try Task.checkCancellation()
          let end = min(way.count, base + batchFrames)
          let count = end - base
          let prepared = UnsafeMutablePointer<LandPrecomputed>.allocate(capacity: count)
          prepared.initialize(repeating: LandPrecomputed(), count: count)
          defer {
            prepared.deinitialize(count: count)
            prepared.deallocate()
          }
          let batchBuffers: [CVPixelBuffer?] = (0..<count).map { bufferAt(way[base + $0]) }
          DispatchQueue.concurrentPerform(iterations: count) { k in
            autoreleasepool {
              let pos = base + k
              let i = way[pos]
              let place = places[pos]
              guard let pb = batchBuffers[k], let picture = QuickBrush.picture(pb, w: w, h: h) else {
                prepared[k] = LandPrecomputed(place: place)
                return
              }
              if wantsSnap[pos] {
                let snap = snapLandFrame(i, place: place, picture: picture)
                prepared[k] = LandPrecomputed(
                  snapped: true,
                  place: place,
                  picture: picture,
                  thereArea: snap.thereArea,
                  thereBordersEmpty: snap.thereBordersEmpty,
                  thereOn: snap.thereOn,
                  candidate: snap.candidate
                )
              } else {
                prepared[k] = LandPrecomputed(snapped: false, place: place, picture: picture)
              }
            }
          }
          let n = w * h
          for k in 0..<count {
            try Task.checkCancellation()
            let pos = base + k
            let i = way[pos]
            done += 1
            progress?(Double(done) / Double(max(1, frameCount - 1)))
            var item = prepared[k]
            guard let picture = item.picture else { continue }
            let place = item.place
            // If an intermediate frame had no prior shape (`missed > 0` or `last == nil`) or crossed a scene cut,
            // snap it on the spot so cuts and recoveries never lag by 1–2 frames.
            if !item.snapped {
              if let l = last, missed == 0, !sceneChanged(picture, from: l.rgb) {
                let dx = place.offset.x - l.offset.x, dy = place.offset.y - l.offset.y
                out[i] = shiftedLandLoops(l.loops, dx: dx, dy: dy)
                found += 1
                continue
              }
              let snap = snapLandFrame(i, place: place, picture: picture)
              item.snapped = true
              item.thereArea = snap.thereArea
              item.thereBordersEmpty = snap.thereBordersEmpty
              item.thereOn = snap.thereOn
              item.candidate = snap.candidate
            }
            let reference: [[[Double]]]?
            let guessOn: [Bool]
            if let l = last {
              let dx = place.offset.x - l.offset.x, dy = place.offset.y - l.offset.y
              reference = shiftedLandLoops(l.loops, dx: dx, dy: dy)
              if abs(dx) * Double(w) < 0.25 && abs(dy) * Double(h) < 0.25 {
                guessOn = l.on
              } else {
                var probe = s
                probe.fill = reference
                guessOn = maskBools(Cutout.strokeBytes(probe, w: w, h: h), threshold: 128)
              }
            } else {
              reference = nil
              guessOn = item.thereOn
            }
            let ownArea: Int
            if let sb = startBox, item.thereArea == 0 || !item.thereBordersEmpty {
              ownArea = max(item.thereArea, Int((Double(sb.area) * place.scale * place.scale).rounded()))
            } else {
              ownArea = item.thereArea
            }
            let size = maskArea(guessOn)
            var accepted: (loops: [[[Double]]], box: ShapeBox, on: [Bool])?
            if size > 0, let cand = item.candidate {
              var both = 0, either = 0, area = 0
              cand.on.withUnsafeBufferPointer { onBuf in
                guessOn.withUnsafeBufferPointer { gBuf in
                  let onPtr = onBuf.baseAddress!, gPtr = gBuf.baseAddress!
                  var pIdx = 0
                  while pIdx < n {
                    let a = onPtr[pIdx], b = gPtr[pIdx]
                    if a || b {
                      either += 1
                      if a { area += 1; if b { both += 1 } }
                    }
                    pIdx += 1
                  }
                }
              }
              let cap = Double(ownArea > 0 ? ownArea : size) * mostChange
              let floor = ownArea == 0 && reference != nil ? Double(max(16, size / 4)) : Double(ownArea) / mostChange
              if either > 0 && area > 0 && Double(both) / Double(either) >= sameThing
                  && Double(area) <= cap && Double(area) >= floor {
                accepted = cand
              }
            }
            if let foundShape = accepted {
              out[i] = foundShape.loops; found += 1; missed = 0
              let b = foundShape.box
              last = (foundShape.loops, place.offset, b, foundShape.on, picture.rgb)
              if b.area > peakArea { peakArea = b.area }
            } else {
              missed += 1
              if missed <= carry { out[i] = reference }
            }
          }
          base = end
        }
        continue
      }
      for (pos, i) in way.enumerated() {
        try Task.checkCancellation()
        done += 1
        progress?(Double(done) / Double(max(1, frameCount - 1)))
        autoreleasepool {
          if !exited, let prefetch {
            prefetch.schedule(i)
            if pos + 1 < way.count { prefetch.schedule(way[pos + 1]) }
            if pos + 2 < way.count { prefetch.schedule(way[pos + 2]) }
          }
          guard let pb = bufferAt(i), let picture = QuickBrush.picture(pb, w: w, h: h) else { return }
          let place = track.place(at: track.times[i])
          func takeVision() -> (foreground: [[UInt8]]?, people: [[UInt8]]?) {
            if let prefetch {
              let res = prefetch.take(i, fallback: pb)
              return (res.foreground, res.people)
            }
            return (getSubjects(i, picture), getPeople(i, picture))
          }
          if exited {
            // If exit triggered while a final sliver was still clearing the border, refresh `exitRGB` once the last
            // seen exit zone no longer matches the subject's palette so `exitRGB` holds clean empty background.
            if !land, !exitRGBClean, let last, !anchorPalette.isEmpty,
               !subjectColorMatches(last.on, in: picture, anchor: anchorPalette, live: livePalette) {
              exitRGB = picture.rgb
              exitRGBClean = true
            }
            // Re-acquire if the tracked subject visibly re-enters across a border (any border when tracking a person or
            // when pixels matching the subject's palette appear at an edge) or reappears overlapping `last` after a
            // transient occlusion, with real pixel change since `exitRGB`.
            let checkBorders: Borders = tracksPerson ? .all : exitBorders
            let changedForReentry = !land && exitRGB != nil && (
              exitedRegionChanged(in: picture, from: exitRGB!, palette: tracksPerson ? [] : anchorPalette, borders: checkBorders, lastBox: last?.box)
              || (!tracksPerson && !anchorPalette.isEmpty && exitBorders != .all
                  && exitedRegionChanged(in: picture, from: exitRGB!, palette: anchorPalette, borders: .all, lastBox: last?.box))
            )
            if let baseRGB = exitRGB, changedForReentry {
              let vision = takeVision()
              var reacquired: (loops: [[[Double]]], box: ShapeBox, on: [Bool], fromVision: Bool)?
              if tracksPerson, let people = vision.people, !people.isEmpty {
                let valid = people.filter { $0.count == n }
                let solePerson = valid.count == 1
                var bestScore = -Double.infinity
                for m in valid {
                  let on = maskBools(m, threshold: 128)
                  guard let b = shapeBox(on, w: w, h: h) else { continue }
                  let touchesAnyBorder = !b.borders(margin: 0.10).isEmpty
                  let nearLast = last.map { b.overlaps($0.box) } ?? false
                  guard touchesAnyBorder || nearLast else { continue }
                  guard meanRGBDiff(on, in: picture, from: baseRGB) >= 0.12 else { continue }
                  let fit = bestSubjectColorFit(on, in: picture, anchor: anchorPalette, live: livePalette)
                  let colorOK = anchorPalette.isEmpty || (solePerson ? (fit.match >= 0.30 || fit.mean <= 0.35) : (fit.match >= 0.55 && fit.mean <= 0.24))
                  guard colorOK else { continue }
                  let score = fit.match - Double(fit.mean)
                  if score > bestScore {
                    var filled = on
                    QuickBrush.fillHoles(&filled, w: w, h: h, under: max(16, maskArea(filled) / 100))
                    if let loops = QuickBrush.loops(filled, w: w, h: h), let fb = shapeBox(filled, w: w, h: h) {
                      bestScore = score
                      reacquired = (loops, fb, filled, true)
                    }
                  }
                }
              }
              let fgSubjects = vision.foreground ?? (purePerson && reacquired == nil && !customProviders ? QuickBrush.subjects(pb, w: w, h: h) : nil)
              if reacquired == nil, let subjects = fgSubjects, !anchorPalette.isEmpty {
                var bestScore = -Double.infinity
                for m in subjects where m.count == n {
                  let on = maskBools(m, threshold: 128)
                  guard let b = shapeBox(on, w: w, h: h) else { continue }
                  let touchesAnyBorder = !b.borders(margin: 0.10).isEmpty
                  let nearLast = last.map { b.overlaps($0.box) } ?? false
                  guard touchesAnyBorder || nearLast else { continue }
                  let fit = bestSubjectColorFit(on, in: picture, anchor: anchorPalette, live: livePalette)
                  guard fit.match >= 0.60 && fit.mean <= 0.22 && meanRGBDiff(on, in: picture, from: baseRGB) >= 0.12 else { continue }
                  let score = fit.match - Double(fit.mean)
                  if score > bestScore {
                    var filled = on
                    QuickBrush.fillHoles(&filled, w: w, h: h, under: max(16, maskArea(filled) / 100))
                    if let loops = QuickBrush.loops(filled, w: w, h: h), let fb = shapeBox(filled, w: w, h: h) {
                      bestScore = score
                      reacquired = (loops, fb, filled, true)
                    }
                  }
                }
              }
              if reacquired == nil && fgSubjects == nil && vision.people == nil && !anchorPalette.isEmpty {
                var probeStroke = moved(s, to: place, w: w, h: h)
                if let last { probeStroke.fill = last.loops }
                let probeOn = maskBools(Cutout.strokeBytes(probeStroke, w: w, h: h), threshold: 128)
                if meanRGBDiff(probeOn, in: picture, from: baseRGB) >= 0.12 && subjectColorMatches(probeOn, in: picture, anchor: anchorPalette, live: livePalette) {
                  var scribble = moved(s, to: place, w: w, h: h)
                  scribble.fill = nil
                  if let last, !scribble.points.contains(where: { $0.count >= 2 && $0[0] >= last.box.minX && $0[0] <= last.box.maxX && $0[1] >= last.box.minY && $0[1] <= last.box.maxY }) {
                    scribble.points = [[last.box.centerX, last.box.centerY]]
                  }
                  if let snap = QuickBrush.snapped(scribble, picture: picture, cut: nil, subjects: nil, landscape: false, landOnly: false, useEdgeTAM: false), !snap.land {
                    var b = scribble; b.fill = snap.fill
                    let on = maskBools(Cutout.strokeBytes(b, w: w, h: h), threshold: 128)
                    let fit = bestSubjectColorFit(on, in: picture, anchor: anchorPalette, live: livePalette)
                    if fit.match >= 0.60 && fit.mean <= 0.22 && meanRGBDiff(on, in: picture, from: baseRGB) >= 0.12,
                       let box = shapeBox(on, w: w, h: h),
                       (!box.borders(margin: 0.10).intersection(exitBorders).isEmpty || (last.map { box.overlaps($0.box) } ?? false)) {
                      reacquired = (snap.fill, box, on, false)
                    }
                  }
                }
              }
              if let reacquired {
                out[i] = reacquired.loops; found += 1
                last = (reacquired.loops, place.offset, reacquired.box, reacquired.on, picture.rgb)
                anchorBox = reacquired.box
                peakArea = reacquired.box.area
                lastTrackedArea = reacquired.box.area
                velocity = .zero
                if reacquired.fromVision { visionDriven = true }
                reentering = true
                hasReacquired = true
                missed = 0; exited = false; exitRGB = nil; exitRGBClean = false
                return
              }
            }
            out[i] = []
            absent += 1
            return
          }
          let vision = land ? (foreground: nil as [[UInt8]]?, people: nil as [[UInt8]]?) : takeVision()
          var subjects = vision.foreground
          let people = vision.people
          // When running in pure-person prefetch mode, lazily query foreground instances only if person detection drops on a frame.
          if purePerson && (people == nil || people!.isEmpty) && subjects == nil && !customProviders {
            subjects = QuickBrush.subjects(pb, w: w, h: h)
          }
          let reference = last.map { l -> [[[Double]]] in
            let dx: Double
            let dy: Double
            if visionDriven {
              dx = velocity.x
              dy = velocity.y
            } else {
              dx = place.offset.x - l.offset.x
              dy = place.offset.y - l.offset.y
            }
            return l.loops.map { $0.map { [$0[0] + dx, $0[1] + dy] } }
          }
          let activeBox = last?.box ?? startBox
          let exiting: Borders = (!land && anchorBox != nil && activeBox != nil)
            ? activeBox!.exitingBorders(from: anchorBox!, peakArea: peakArea) : []
          // Rasterize `there` and `guess` once per frame and reuse for `reshapePrepared` and miss checks.
          var there = moved(s, to: place, w: w, h: h)
          let thereOn = maskBools(Cutout.strokeBytes(there, w: w, h: h), threshold: 128)
          let thereBox = shapeBox(thereOn, w: w, h: h)
          let guessOn: [Bool]
          if let reference {
            var probe = there
            probe.fill = reference
            guessOn = maskBools(Cutout.strokeBytes(probe, w: w, h: h), threshold: 128)
          } else {
            guessOn = thereOn
          }
          // Keep the scribble seed inside the subject's tracked box when rigid patch tracking lags behind a walking subject.
          if visionDriven, let lb = last?.box,
             !there.points.contains(where: { $0.count >= 2 && $0[0] >= lb.minX && $0[0] <= lb.maxX && $0[1] >= lb.minY && $0[1] <= lb.maxY }) {
            there.points = [[lb.centerX, lb.centerY]]
          }
          let trustPatchExit = last == nil || !visionDriven || !(last!.box.borders(margin: 0.14).isEmpty)
          let movedOffScreen = !hasReacquired && trustPatchExit && thereBox == nil
          let heavilyClippedAtBorder = !hasReacquired && trustPatchExit && startBox != nil && thereBox != nil
            && !thereBox!.borders().isEmpty && thereBox!.area * 3 < startBox!.area
          let activeExit = !exiting.isEmpty || movedOffScreen || heavilyClippedAtBorder
          let atBorder = !land && !(activeBox?.borders() ?? []).isEmpty
          let shrinkingAtBorder = !land && !reentering && activeExit && atBorder
          // When `there` is clipped by a frame border or Vision is driving scale/position, use the unclipped painted area
          // so `mostChange`/`mostVisionChange`'s cap isn't distorted by a drifting rigid patch.
          let ownArea: Int
          if let sb = startBox, visionDriven || hasReacquired || thereBox == nil || !(thereBox?.borders().isEmpty ?? true) {
            ownArea = visionDriven ? sb.area : max(thereBox?.area ?? 0, Int((Double(sb.area) * place.scale * place.scale).rounded()))
          } else {
            ownArea = thereBox?.area ?? 0
          }
          let allowVisionScale = visionDriven || tracksPerson
          var accepted: (loops: [[[Double]]], box: ShapeBox, on: [Bool], iou: Double, fromVision: Bool, reidentified: Bool)?
          if let local = reshapePrepared(there: there, own: ownArea, guess: guessOn,
                                         hasReference: reference != nil, picture: picture,
                                         subjects: subjects, personSubjects: people, tracksPerson: tracksPerson,
                                         land: land, palette: anchorPalette.isEmpty ? nil : anchorPalette,
                                         livePalette: livePalette.isEmpty ? nil : livePalette,
                                         lastArea: lastTrackedArea > 0 ? lastTrackedArea : nil,
                                         allowVisionScale: allowVisionScale,
                                         shrinkingAtBorder: shrinkingAtBorder, atBorder: atBorder) {
            accepted = (local.loops, local.box, local.on, local.iou, local.fromVision, false)
          } else if !land, (subjects != nil || people != nil) {
            let baseCenter: CGPoint = {
              if let lb = last?.box {
                let steps = Double(min(missed + 1, 5))
                return CGPoint(
                  x: min(1, max(0, lb.centerX + velocity.x * steps)),
                  y: min(1, max(0, lb.centerY + velocity.y * steps))
                )
              }
              if let sb = startBox { return CGPoint(x: sb.centerX, y: sb.centerY) }
              return CGPoint(x: 0.5, y: 0.5)
            }()
            if let reid = reidentifySubject(in: picture, subjects: subjects, personSubjects: people,
                                            tracksPerson: tracksPerson, predictedCenter: baseCenter,
                                            refArea: lastTrackedArea > 0 ? lastTrackedArea : (startBox?.area ?? 0),
                                            startArea: startBox?.area ?? max(1, ownArea),
                                            guessArea: maskArea(guessOn), missed: missed,
                                            anchorPalette: anchorPalette, livePalette: livePalette,
                                            shrinkingAtBorder: shrinkingAtBorder) {
              accepted = (reid.loops, reid.box, reid.on, 0, true, true)
            }
          }
          if let foundShape = accepted {
            out[i] = foundShape.loops; found += 1
            let b = foundShape.box
            if let prev = last {
              if !foundShape.reidentified && missed == 0 {
                let rawDX = max(-0.10, min(0.10, b.centerX - prev.box.centerX))
                let rawDY = max(-0.10, min(0.10, b.centerY - prev.box.centerY))
                velocity = CGPoint(x: velocity.x * 0.4 + rawDX * 0.6, y: velocity.y * 0.4 + rawDY * 0.6)
              } else {
                velocity = .zero
              }
            }
            missed = 0
            if foundShape.fromVision { visionDriven = true }
            last = (foundShape.loops, place.offset, b, foundShape.on, picture.rgb)
            lastTrackedArea = b.area
            framesSincePaletteRefresh += 1
            // Gradually adapt `livePalette` on high-confidence non-border continuous matches so turning around or walking
            // through different room lighting stays locked on the subject without letting background contaminate it.
            if !foundShape.reidentified && foundShape.iou >= 0.55 && !atBorder && framesSincePaletteRefresh >= 4 {
              let fitNow = bestSubjectColorFit(foundShape.on, in: picture, anchor: anchorPalette, live: livePalette)
              if anchorPalette.isEmpty || fitNow.match >= 0.45 {
                let fresh = subjectPalette(in: picture, where: boolMaskBytes(foundShape.on))
                if !fresh.isEmpty {
                  livePalette = fresh
                  framesSincePaletteRefresh = 0
                }
              }
            }
            if b.area > peakArea {
              peakArea = b.area
              if reentering { anchorBox = b }
            }
            if reentering && (b.borders().isEmpty || (startBox != nil && b.area * 4 >= startBox!.area * 3)) {
              reentering = false
            }
          } else {
            missed += 1
            velocity = CGPoint(x: velocity.x * 0.6, y: velocity.y * 0.6)
            var colorsStillHere = false
            if !land {
              let guessArea = maskArea(guessOn)
              colorsStillHere = guessArea > 0 && (anchorPalette.isEmpty || subjectColorMatches(guessOn, in: picture, anchor: anchorPalette, live: livePalette))
              let nearEdge = !(activeBox?.borders(margin: 0.08) ?? []).isEmpty || movedOffScreen
              // While actively exiting a border, also treat large pixel departure from the last-seen frame (`>= 0.35`,
              // strictly above a ~15% uniform brightness shift of `0.26`) as departed even if the revealed background
              // shares a warm/shadow tone with part of the subject's palette.
              let departedFromLast = activeExit && nearEdge && missed > borderCarry
                && (last.map { meanRGBDiff($0.on, in: picture, from: $0.rgb) >= 0.35 } ?? false)
              // Never mark exited on a stationary subject while its colours are still here (that would poison `exitRGB`),
              // and never wipe a border-touching subject on a single missed frame without active exit evidence.
              let shouldExit = (!colorsStillHere && ((activeExit && nearEdge) || (nearEdge && missed > carry)))
                || departedFromLast
              if shouldExit {
                exited = true
                prefetch?.reset()
                let fallbackBorders = activeBox?.borders(margin: 0.08) ?? []
                exitBorders = !exiting.isEmpty ? exiting : (fallbackBorders.isEmpty ? .all : fallbackBorders)
                exitRGB = picture.rgb
                exitRGBClean = !colorsStillHere
                out[i] = []
                absent += 1
                return
              }
            }
            // When a Vision-tracked subject is temporarily occluded or gone inside the frame (not at a border), carry
            // briefly across motion blur then emit explicit `[]` rather than `nil` so the mask never snaps back to a
            // frozen frame-0 ghost while waiting for in-frame re-identification.
            if !land && visionDriven && !colorsStillHere && !activeExit {
              if missed <= 2 {
                out[i] = reference
              } else {
                out[i] = []
                absent += 1
              }
            } else {
              // none here: the last one, moved on, for a few frames
              let limit = (!land && !colorsStillHere && activeExit) ? borderCarry : carry
              if missed <= limit { out[i] = reference }
            }
          }
        }
      }
    }
    return (found > 0 || absent > 0) ? out : nil
  }
}
