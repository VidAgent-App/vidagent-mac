// Motion blur: each frame smeared along how its footage moves, as if the shutter had stayed open from a moment before it
// to a moment after.
// - Blur sets how long the smear is. At 100 a frame takes in the movement from one footage frame before it to one after
//   (Both), at 50 half a frame each way; it grows in step with the slider.
// - Direction: Both takes in movement either side; Forward only where it's going (0 to +1 frame at Blur 100); Backward
//   only where it came from (Forward's mirror).
// - Times: the smear made again on itself that many times (Once, Twice, 4 times, 6 times).
// - Blend: how much of each further pass is laid over the pass before, so it only shows with Times above Once.
// The smear is drawn from the frame itself and how each part of it moves (MotionFields: worked out once per footage
// frame, and kept), so it can reach over a still background; never by mixing in other frames, so a cut, a trim or the
// next clip can't show through. The preview (TimelinePreview.drawn) and the render (Renderer.footage) both call
// `applied` with the same fields, on the clip's upright footage before its crop, so they draw the same.
import Foundation
import CoreImage
import CoreGraphics

extension EditDocument {
  /// A piece's Motion blur. Its footage frames are smeared along how they move, before anything else is done to them.
  public struct MotionBlur: Codable, Sendable, Equatable, Hashable {
    /// 0…100: how long the smear is (100: from a footage frame before to one after, with Both). 0 draws nothing.
    public var blur: Double?
    /// 0…100: with Times above Once, how much of each further pass is laid over the one before (0: just the first).
    public var blend: Double?
    /// "forward" (where it's going) or "backward" (where it came from); nil: both.
    public var direction: String?
    /// How many times the smear is made: 1, 2, 4 or 6 (nil: once).
    public var times: Int?
    /// -180…180: degrees clockwise from right (0: right, 90: down) for a directional streak on a still or cut-out; nil: follow movement only.
    public var angle: Double?
    public init(blur: Double? = nil, blend: Double? = nil, direction: String? = nil, times: Int? = nil, angle: Double? = nil) {
      self.blur = blur; self.blend = blend; self.direction = direction; self.times = times; self.angle = angle
    }
    enum CodingKeys: String, CodingKey { case blur, blend, direction, times, angle }
    /// A field of the wrong kind (an AI's or another app's) is read as left out, never a failure of the whole edit.
    public init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      blur = try? c.decodeIfPresent(Double.self, forKey: .blur)
      blend = try? c.decodeIfPresent(Double.self, forKey: .blend)
      direction = try? c.decodeIfPresent(String.self, forKey: .direction)
      times = (try? c.decodeIfPresent(Int.self, forKey: .times)) ?? (try? c.decodeIfPresent(Double.self, forKey: .times)).flatMap { $0.isFinite ? Int($0.rounded()) : nil }
      angle = (try? c.decodeIfPresent(Double.self, forKey: .angle)).flatMap { $0.isFinite ? $0 : nil }
    }
  }
}

public enum MotionBlurs {
  public enum Direction: String, CaseIterable, Sendable {
    case forward, backward, both
    public var title: String { switch self { case .forward: "Forward"; case .backward: "Backward"; case .both: "Both" } }
  }
  public static let times = [6, 4, 2, 1]
  public static func timesTitle(_ n: Int) -> String { n == 1 ? "Once" : n == 2 ? "Twice" : "\(n) times" }

  public static func direction(_ m: EditDocument.MotionBlur?) -> Direction { m?.direction.flatMap(Direction.init(rawValue:)) ?? .both }
  public static func passes(_ m: EditDocument.MotionBlur?) -> Int { m?.times.flatMap { times.contains($0) ? $0 : nil } ?? 1 }

  /// Rounded to whole steps, in range, nothing at its default; nil when everything is (Blur 0, Blend 0, Both, Once).
  public static func tidy(_ m: EditDocument.MotionBlur?) -> EditDocument.MotionBlur? {
    guard var m else { return nil }
    func clean(_ v: Double?) -> Double? {
      guard let v, v.isFinite else { return nil }
      let c = min(100, max(0, v.rounded()))
      return c == 0 ? nil : c
    }
    m.blur = clean(m.blur); m.blend = clean(m.blend)
    let d = m.direction.flatMap { Direction(rawValue: $0.lowercased()) }
    m.direction = d == nil || d == .both ? nil : d!.rawValue
    if let n = m.times { m.times = times.sorted().min { abs($0 - n) < abs($1 - n) }.flatMap { $0 == 1 ? nil : $0 } }   // (a tie: the fewer)
    if let a = m.angle, a.isFinite {
      var w = a.rounded().truncatingRemainder(dividingBy: 360)
      if w > 180 { w -= 360 } else if w <= -180 { w += 360 }
      m.angle = w == -0.0 ? 0 : w
    } else {
      m.angle = nil
    }
    return m == EditDocument.MotionBlur() ? nil : m
  }

  /// Whether `m` draws a directional streak (`angle` set and Blur above 0).
  public static func hasDirectional(_ m: EditDocument.MotionBlur?) -> Bool { drawn(m) && m?.angle != nil }

  /// Whether `keyframes` move `x`, `y`, `zoom` or `rotate` across at least two keyframes.
  public static func hasKeyframedMove(_ keyframes: [EditDocument.Keyframe]?) -> Bool {
    guard let keyframes, keyframes.count >= 2 else { return false }
    return keyframes.contains { $0.x != nil || $0.y != nil || $0.zoom != nil || $0.rotate != nil }
  }

  /// How many footage frames a frame of the video passes for a piece at source time `st`: its speed there (a curve's at
  /// that moment), for `applied`'s `rate`.
  public static func rate(of p: EditDocument.Piece, atSource st: Double) -> Double {
    p.curved.map { $0.speed(atSource: p.playedOffset(st), span: p.out - p.in) } ?? p.rate
  }

  /// The same for an overlay video at footage second `s`.
  public static func rate(of o: EditDocument.ClipOverlay, atSource s: Double) -> Double {
    o.curved.map { $0.speed(atSource: s - o.in, span: o.out - o.in) } ?? o.rate
  }

  /// The footage seconds a sped-up frame showing footage second `time` at speed `rate` passes, whose movement its smear
  /// needs (MotionBlurs.accumulated): its reach either way at that speed, a 120th apart, which reaches every frame of
  /// footage up to 120 fps (the save's, Renderer.prepareMotionBlur, and the preview's copy's, SmearedFootage). None at
  /// normal speed or slower.
  public static func passingFieldTimes(at time: Double, rate: Double, blur mb: EditDocument.MotionBlur) -> [Double] {
    guard rate > 1 else { return [] }
    let reach = spread(mb), stretch = min(10, rate)
    let lo = time + (reach.lo * stretch - 1) / 24, hi = time + (reach.hi * stretch + 1) / 24
    return stride(from: max(0, lo), through: hi, by: 1.0 / 120).map { $0 }
  }

  /// Whether a piece or overlay with these speeds plays faster than normal anywhere (its smear stretched there).
  public static func fast(rate: Double, curve: SpeedCurve?) -> Bool { curve.map { $0.range.upperBound > 1 } ?? (rate > 1) }

  /// Whether it smears anything (Blur above 0).
  public static func drawn(_ m: EditDocument.MotionBlur?) -> Bool { (m?.blur ?? 0) > 0 }

  /// The smear's spread over time, in footage frames: where its weight falls from `lo` to `hi`, on `bins` even steps
  /// (each step's share, adding up to 1). One pass is even over [-b, b] (Both), [0, b] (Forward) or [-b, 0] (Backward), b
  /// = Blur / 100; Times n with Blend β is that pass once, then n − 1 more each laid over the last by β:
  /// ((1 − β) + β·pass)^(n − 1) · pass.
  public static func spread(_ m: EditDocument.MotionBlur, bins: Int = 600) -> (lo: Double, hi: Double, weights: [Double]) {
    let b = min(100, max(0, m.blur ?? 0)) / 100, n = passes(m), beta = min(100, max(0, m.blend ?? 0)) / 100
    let (a0, a1): (Double, Double) = switch direction(m) { case .both: (-b, b); case .forward: (0, b); case .backward: (-b, 0) }
    guard b > 0 else { return (0, 0, [1]) }
    let lo = a0 * Double(n), hi = a1 * Double(n), step = (hi - lo) / Double(bins)
    // one pass as a kernel on the grid (its width in steps), convolved in
    let width = max(1, Int(((a1 - a0) / step).rounded()))
    func pass(_ f: [Double]) -> [Double] {
      var out = [Double](repeating: 0, count: f.count)
      var run = 0.0
      // a moving sum: out[i] = mean of f[i - width + 1 … i], placed so the pass starts at a0
      // (the ends at half weight: the pass covers exactly [0, width] steps, centred at width / 2)
      for i in 0..<f.count {
        run += f[i]; if i > width { run -= f[i - width - 1] }
        out[i] = (run - 0.5 * f[i] - 0.5 * (i >= width ? f[i - width] : 0)) / Double(width)
      }
      return out
    }
    // starts as all weight at the first step (time lo, shifted along as each pass adds a0 … a1)
    var f = [Double](repeating: 0, count: bins + width + 1)
    let origin = 0
    f[origin] = 1
    var result = [Double](repeating: 0, count: f.count)
    var cur = pass(f)
    // binomial mixture: the j-th further pass taken with weight C(n−1, j) β^j (1−β)^(n−1−j)
    var powers: [[Double]] = [cur]
    for _ in 1..<max(1, n) { cur = pass(cur); powers.append(cur) }
    for j in 0..<n {
      let w = Double(choose(n - 1, j)) * pow(beta, Double(j)) * pow(1 - beta, Double(n - 1 - j))
      guard w > 0 else { continue }
      // j + 1 passes reach (j + 1)·a0 … (j + 1)·a1; the grid starts at n·a0: shift so each sits at its own start
      let shift = Int((((Double(j + 1) * a0) - lo) / step).rounded())
      for i in powers[j].indices where i + shift < result.count { result[i + shift] += w * powers[j][i] }
    }
    let weights = Array(result.prefix(bins + 1)), total = weights.reduce(0, +)
    return (lo, hi, total > 0 ? weights.map { $0 / total } : weights)
  }

  private static func choose(_ n: Int, _ k: Int) -> Int {
    guard k >= 0 && k <= n else { return 0 }
    var r = 1
    for i in 0..<k { r = r * (n - i) / (i + 1) }
    return r
  }

  /// `count` moments (in footage frames from the frame shown) that share the smear's weight equally: the middle of each
  /// equal share, so where it's heavier they sit closer together.
  public static func moments(_ m: EditDocument.MotionBlur, count: Int) -> [Double] {
    let (lo, hi, w) = spread(m)
    guard count > 0, hi > lo, w.count > 1 else { return [] }
    let step = (hi - lo) / Double(w.count - 1)
    var out: [Double] = [], acc = 0.0, k = 0
    for i in 0..<count {
      let target = (Double(i) + 0.5) / Double(count)
      while k < w.count - 1 && acc + w[k] < target { acc += w[k]; k += 1 }
      let inside = w[k] > 0 ? (target - acc) / w[k] : 0.5
      out.append(lo + (Double(k) - 0.5 + inside) * step)
    }
    return out.map { min(hi, max(lo, $0)) }
  }

  /// Where a piece's footage is read from for Motion blur in the editor's preview: its clip's file, or a reversed piece's
  /// reversed copy (`copy` maps its source times to the copy's), whose movement runs the way it plays. Nil while a
  /// reversed piece's copy isn't made yet.
  public static func footage(clip: String, a: Double, b: Double, reversed: Bool, media: [String: URL]) -> (url: URL, copy: ReversedFootage.Copy?)? {
    if reversed {
      guard let c = ReversedFootage.copy(clip: clip, a: a, b: b, media: media), let url = media[c.key] else { return nil }
      return (url, c)
    }
    return media[clip].map { ($0, nil) }
  }

  /// The message for a read cut short for a passing reason: trying again works (what was worked out is kept).
  public static func interrupted(_ clip: String) -> String { "Motion blur couldn't finish for \u{201C}\(clip)\u{201D}. Try again." }
  /// The message for footage whose movement can't be worked out at all: the video saves with Motion blur off on it.
  /// (`message(for:clip:)` picks between the two.)
  public static func failure(_ clip: String) -> String {
    "Motion blur couldn't be worked out for \u{201C}\(clip)\u{201D}. Turn Motion blur off on that clip to save the video."
  }

  /// The message for a failure working the movement out, by its kind.
  public static func message(for error: Error, clip: String) -> String {
    (error as? MotionFieldFailure) == .unreadable ? failure(clip) : interrupted(clip)
  }

  // MARK: drawing

  /// `image` (the clip's upright footage frame, Core Image's y up, at its origin) smeared along `field` as `m` says.
  /// `field` is that footage frame's movement (MotionFields), at its own small size: it's stretched over the image.
  /// `outputScale`: how much the picture is shrunk on its way out (the output's width over the part of the frame shown).
  /// The smear is made at no more than 1.5 times that size (a 4K clip in a 1080 × 1920 edit smears at 2880 px tall, the
  /// preview's half-size picture at 1440), the picture then put back at its own size: more detail kept than is shown.
  /// `rate`: how many footage frames a frame of the video passes (the piece's speed there, `rate(of:atSource:)`). A
  /// sped-up piece smears by how far it moves on screen in a frame of the video: at 5× five footage frames' movement
  /// either way at Blur 100, up to 10. Slower than normal it stays one footage frame's movement.

  /// The most footage frames a sped-up frame's smear is made from (more are thinned evenly, each standing for its share).
  public static let mostPassed = 21

  /// A sped-up piece's smear made from the footage frames a frame of the video passes: `frames` with each one's movement
  /// and its offset from the frame showing, in footage frames; `passed`: how many footage frames a frame of the video
  /// passes (its speed, times the footage's frame rate over the video's). Its reach is half of those either side at Blur
  /// 100, as a camera's shutter open the whole frame (`spread`'s share and shape for less, Times and Blend), so what
  /// barely moves over them stays sharp and what moves fast streaks. Each frame inside it is
  /// smeared half a footage frame its own way (`direction`) by its own movement, filling the gaps, and they're averaged,
  /// weighted by `spread` at each one's place, in the footage's own encoding: the movement is never guessed past one
  /// footage frame (stretching one frame's over five or ten made a flat-coloured subject's few wrong blocks a mosaic).
  /// Nil when fewer than 2 frames are passed (under 2x: the stretched smear of one, `applied`) or fewer than two are
  /// inside its reach.
  public static func accumulated(_ frames: [(image: CIImage, field: MotionField?, offset: Double)], _ m: EditDocument.MotionBlur?,
                                 outputScale: Double = 1, passed: Double) -> CIImage? {
    guard let m, drawn(m), passed.isFinite, passed >= 2, let first = frames.first, !first.image.extent.isInfinite, !first.image.extent.isEmpty else { return nil }
    let half = min(10, passed / 2), reach = spread(m)
    let lo = max(-10, reach.lo * half), hi = min(10, reach.hi * half)
    guard hi > lo, reach.weights.count > 1 else { return nil }
    // each frame's weight: the spread's over the footage frame round it (the spread's own time is `half` frames a unit:
    // cut off past 10 frames, not squeezed into them, or Times 6 at 10x came out as long as Blur alone)
    func weight(_ o: Double) -> Double {
      let n = reach.weights.count, span = (reach.hi - reach.lo) * half
      let a = Int((((o - 0.5) - reach.lo * half) / span * Double(n)).rounded(.down)), b = Int((((o + 0.5) - reach.lo * half) / span * Double(n)).rounded(.up))
      guard b > 0, a < n else { return 0 }
      return reach.weights[max(0, a)..<min(n, b)].reduce(0, +)
    }
    var inside = frames.filter { $0.offset > lo - 0.5 + 1e-6 && $0.offset < hi + 0.5 - 1e-6 }.map { (f: $0, w: weight($0.offset)) }.filter { $0.w > 0 }
    // (at most `mostPassed`: evenly thinned, each kept one carrying the weight of those it stands for)
    if inside.count > mostPassed {
      let step = Double(inside.count) / Double(mostPassed)
      inside = (0..<mostPassed).map { k in
        let from = Int((Double(k) * step).rounded(.down)), to = min(inside.count, Int((Double(k + 1) * step).rounded(.down)))
        return (f: inside[from + (to - from) / 2].f, w: inside[from..<max(from + 1, to)].reduce(0) { $0 + $1.w })
      }
    }
    guard inside.count >= 2 else { return nil }
    let ext = first.image.extent
    // slightly wider than half a footage frame (±0.65) so adjacent passed frames overlap smoothly across fast thin edges
    let each = EditDocument.MotionBlur(blur: 65, direction: m.direction)
    // a running weighted average (a crossfade at each one's share of the weight so far), in the footage's own encoding
    var mean: CIImage?, total = 0.0
    for i in inside.indices {
      let (f, w) = inside[i]
      total += w
      let cur = f.image.cropped(to: ext)
      let prev = inside[max(0, i - 1)].f.image.cropped(to: ext)
      let next = inside[min(inside.count - 1, i + 1)].f.image.cropped(to: ext)
      let chg = changeKernel?.apply(extent: ext, arguments: [cur, prev, next])?.cropped(to: ext)
      let smeared = applied(cur, each, field: f.field, outputScale: outputScale, rate: 1, changed: chg)
      let enc = smeared.applyingFilter("CILinearToSRGBToneCurve")
      mean = mean.map { $0.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: enc, kCIInputTimeKey: w / total]) } ?? enc
    }
    return mean?.applyingFilter("CISRGBToneCurveToLinear").cropped(to: ext)
  }

  public static func applied(_ image: CIImage, _ m: EditDocument.MotionBlur?, field: MotionField?, outputScale: Double = 1, rate: Double = 1) -> CIImage {
    applied(image, m, field: field, outputScale: outputScale, rate: rate, changed: nil)
  }

  private static func applied(_ image: CIImage, _ m: EditDocument.MotionBlur?, field: MotionField?, outputScale: Double = 1, rate: Double = 1, changed: CIImage?) -> CIImage {
    guard let m, drawn(m), let field, !image.extent.isEmpty, !image.extent.isInfinite else { return image }
    // (at most 10 footage frames: one frame's movement carried on in a straight line stops being what happened past that,
    // and 10x is the top of a speed curve)
    let stretch = rate.isFinite ? min(10, max(1, rate)) : 1
    // blocks no wider than at normal speed (16 field pixels): grown with the stretch, each pixel took the fastest movement
    // of most of the frame, and on a zoom or a turn its samples were thrown out
    let widest = 16
    // nothing moving far enough to show: the frame itself, untouched
    let (lo0, hi0) = { let s = spread(m); return (s.lo * stretch, s.hi * stretch) }()
    let full = Double(image.extent.width) / Double(field.width)
    guard field.fastest * full * max(abs(lo0), abs(hi0)) >= 0.75 else { return image }
    let working = min(1, max(0.05, 1.5 * outputScale))
    if working < 0.95 {
      // smeared at the working size, then laid over the full-size frame only where something moves (or is next to
      // something that does): what stands still keeps every pixel it had
      let o = image.extent.origin
      let small = image.transformed(by: CGAffineTransform(translationX: -o.x, y: -o.y))
        .applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: working, kCIInputAspectRatioKey: 1])
      let w = small.extent.integral
      let smallChg = changed.map { ch in
        ch.transformed(by: CGAffineTransform(translationX: -o.x, y: -o.y))
          .applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: working, kCIInputAspectRatioKey: 1])
          .cropped(to: w)
      }
      let smeared = applied(small.cropped(to: w), m, field: field, rate: stretch, changed: smallChg)
        .transformed(by: CGAffineTransform(scaleX: image.extent.width / w.width, y: image.extent.height / w.height)
        .concatenating(CGAffineTransform(translationX: o.x, y: o.y))).cropped(to: image.extent)
      let tile = min(widest, max(4, Int((field.fastest * max(abs(lo0), abs(hi0))).rounded(.up)) + 1))
      let maskRings = changed != nil ? max(3, Self.rings(field, lo0, hi0, tile: tile, stretch: stretch)) : Self.rings(field, lo0, hi0, tile: tile, stretch: stretch)
      let (tw, th, blocks) = field.movingBlocks(tile: tile, minimum: Float(0.5 / full / stretch), rings: maskRings)
      var data = [Float](repeating: 0, count: tw * th * 4)
      for i in 0..<(tw * th) { for c in 0..<4 { data[i * 4 + c] = blocks[i] } }
      let over = Double(th * tile - field.height) * full
      let mask = CIImage(bitmapData: Data(bytes: data, count: data.count * 4), bytesPerRow: tw * 16, size: CGSize(width: tw, height: th), format: .RGBAf, colorSpace: nil)
        .samplingLinear().clampedToExtent()
        .transformed(by: CGAffineTransform(scaleX: full * Double(tile), y: full * Double(tile)).concatenating(CGAffineTransform(translationX: o.x, y: o.y - over)))
        .cropped(to: image.extent)
      return smeared.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: image, kCIInputMaskImageKey: mask]).cropped(to: image.extent)
    }
    let ext = image.extent
    let s = Double(ext.width) / Double(field.width)              // image pixels to a field pixel
    let (lo, hi) = (lo0, hi0)
    let fastest = field.fastest * s                               // image pixels a frame
    let reach = fastest * max(abs(lo), abs(hi))
    guard reach >= 0.75 else { return image }
    // a sample every 2 px of the smear's length, up to 128 (each sample shifted by up to half a step per pixel, so a long
    // smear at 4K that reaches the cap looks grainy rather than stepped)
    let count = min(128, max(6, Int((fastest * (hi - lo) / 2).rounded(.up))))
    let at = moments(m, count: count).map { $0 * stretch }
    guard !at.isEmpty, let k = kernel else { return image }
    // blocks as wide as the smear reaches (so a still pixel sees what passes over it), but never so wide that one fast thing
    // steers the smear of everything far round it
    let tile = min(widest, max(4, Int((field.fastest * max(abs(lo), abs(hi))).rounded(.up)) + 1))
    // the field's pictures stretched over the image (a block grid's last row and column can reach past it: placed from
    // the top, as the field is); the kernel turns their field pixels into the image's
    let pics = field.pictures(tile: tile)
    let place = CGAffineTransform(scaleX: s, y: s).concatenating(CGAffineTransform(translationX: ext.origin.x, y: ext.origin.y))
    let (_, th) = field.tiles(tile), over = Double(th * tile - field.height) * s
    let grid = CGAffineTransform(scaleX: s * Double(tile), y: s * Double(tile)).concatenating(CGAffineTransform(translationX: ext.origin.x, y: ext.origin.y - over))
    let ahead = pics.ahead.transformed(by: place), behind = pics.behind.transformed(by: place)
    let aheadMax = pics.aheadMax.transformed(by: grid), behindMax = pics.behindMax.transformed(by: grid)
    // sped up, a still pixel also looks as many blocks out as the smear now reaches (so a fast thing's trail over still
    // ground is as long as it moved), while a moving pixel keeps to its own block and the next ones as at normal speed;
    // in `accumulated` (`changed != nil`), look 3 blocks out so thin edges whose own flow collapsed borrow nearby orbit motion
    let rings = changed != nil ? max(3, Self.rings(field, lo, hi, tile: tile, stretch: stretch)) : Self.rings(field, lo, hi, tile: tile, stretch: stretch)
    let far = field.farPictures(tile: tile, rings: rings)
    let aheadFar = far.ahead.transformed(by: grid), behindFar = far.behind.transformed(by: grid)
    var table = [Float](repeating: 0, count: at.count * 4)
    for (i, t) in at.enumerated() { table[i * 4] = Float(t); table[i * 4 + 3] = 1 }
    let tbl = CIImage(bitmapData: Data(bytes: table, count: table.count * 4), bytesPerRow: at.count * 16,
                      size: CGSize(width: at.count, height: 1), format: .RGBAf, colorSpace: nil)
    let src = image.clampedToExtent()
    let r = CGFloat(reach + 2)
    let stepArg = Float(at.count > 1 ? (at[at.count - 1] - at[0]) / Double(at.count - 1) : 0)
    if let chg = changed, let pk = passingKernel {
      let out = pk.apply(extent: ext, roiCallback: { i, rect in
        switch i {
        case 0: return rect.insetBy(dx: -r, dy: -r)
        case 7: return tbl.extent
        default: return ext.insetBy(dx: -r, dy: -r)
        }
      }, arguments: [src, ahead.samplingLinear().clampedToExtent(), behind.samplingLinear().clampedToExtent(),
                     aheadMax.samplingLinear().clampedToExtent(), behindMax.samplingLinear().clampedToExtent(),
                     aheadFar.samplingLinear().clampedToExtent(), behindFar.samplingLinear().clampedToExtent(),
                     tbl.samplingNearest(), chg.samplingLinear().clampedToExtent(), Float(at.count), Float(s), stepArg])
      return out?.cropped(to: ext) ?? image
    }
    let out = k.apply(extent: ext, roiCallback: { i, rect in
      switch i {
      case 0: return rect.insetBy(dx: -r, dy: -r)
      case 7: return tbl.extent
      default: return ext.insetBy(dx: -r, dy: -r)
      }
    }, arguments: [src, ahead.samplingLinear().clampedToExtent(), behind.samplingLinear().clampedToExtent(),
                   aheadMax.samplingLinear().clampedToExtent(), behindMax.samplingLinear().clampedToExtent(),
                   aheadFar.samplingLinear().clampedToExtent(), behindFar.samplingLinear().clampedToExtent(),
                   tbl.samplingNearest(), Float(at.count), Float(s), stepArg])   // (the shift: the samples' own spacing)
    return out?.cropped(to: ext) ?? image
  }

  /// How many blocks out a still pixel looks for what passes over it: the next ones at normal speed (or slower), as many
  /// as the smear reaches when sped up (at most 12).
  static func rings(_ field: MotionField, _ lo: Double, _ hi: Double, tile: Int, stretch: Double) -> Int {
    stretch > 1 ? min(12, max(1, Int((field.fastest * max(abs(lo), abs(hi)) / Double(tile)).rounded(.up)))) : 1
  }

  /// Gamma-encoded averaging (as the footage's own values), like a frame blend in the video's own encoding.
  private static let kernels: [CIKernel] = {
    do { return try CIKernel.kernels(withMetalString: source) } catch {
      FileHandle.standardError.write("motion blur kernel: \(error)\n".data(using: .utf8)!)
      return []
    }
  }()
  static var kernel: CIKernel? { kernels.first(where: { $0.name == "va_motionBlur" }) }

  /// Sped-up passed-frame smear (`accumulated`): borrows nearby motion for thin moving edges whose own block flow
  /// collapsed to near-zero (detected from temporal frame change against adjacent passed frames), eliminating the comb of
  /// copies on fast orbits while keeping genuinely still subjects razor-sharp.
  static var passingKernel: CIKernel? { kernels.first(where: { $0.name == "va_motionBlurPassing" }) }

  /// Per-pixel temporal change mask across adjacent passed frames (0 for still pixels, 1 where the picture changed).
  static var changeKernel: CIColorKernel? { kernels.first(where: { $0.name == "va_motionBlurChange" }) as? CIColorKernel }

  // The smear at one pixel p. Its own movement and its neighbourhood's fastest (each way in time): the samples go along
  // the fastest (a still or slow pixel next to something moving takes it in as it passes), or along its own when it moves
  // at least half as fast its own way. Each sample's colour counts where that sample's own movement carries it to p (it's what passes over p then) or
  // where p's movement carries p away (what's uncovered behind it); elsewhere p keeps its own colour.
  static let source = #"""
  #include <CoreImage/CoreImage.h>
  using namespace metal;
  namespace vamb {
    inline float3 enc(float3 c) { c = max(c, 0.0); return select(1.055 * pow(c, 1.0 / 2.4) - 0.055, c * 12.92, c <= 0.0031308); }
    inline float3 dec(float3 c) { return select(pow((c + 0.055) / 1.055, 2.4), c / 12.92, c <= 0.04045); }
    inline float cover(float2 vx, float2 v, float s) {
      float d = length(v * s);
      return clamp(2.0 - 1.5 * length((vx - v) * s) / (1.0 + 0.5 * d), 0.0, 1.0);
    }
  }
  [[stitchable]] float4 va_motionBlur(coreimage::sampler img, coreimage::sampler va, coreimage::sampler vb, coreimage::sampler na,
                                      coreimage::sampler nb, coreimage::sampler fa, coreimage::sampler fb, coreimage::sampler tbl, float count, float k, float step,
                                      coreimage::destination dest) {
    float2 p = dest.coord();
    float4 own = img.sample(img.transform(p));
    float2 vpa = va.sample(va.transform(p)).xy * k, vpb = vb.sample(vb.transform(p)).xy * k;
    float2 vna = na.sample(na.transform(p)).xy * k, vnb = nb.sample(nb.transform(p)).xy * k;
    float2 vfa = fa.sample(fa.transform(p)).xy * k, vfb = fb.sample(fb.transform(p)).xy * k;
    float a0 = max(own.a, 1e-5);
    float3 ownE = vamb::enc(own.rgb / a0);
    float3 acc = float3(0.0); float aacc = 0.0;
    int n = int(count);
    // the same shift for every sample of a pixel, different from pixel to pixel (a fixed hash: the same every render)
    float jit = (fract(sin(dot(floor(p), float2(12.9898, 78.233))) * 43758.5453) - 0.5) * step;
    for (int i = 0; i < n; i++) {
      float s = tbl.sample(tbl.transform(float2(float(i) + 0.5, 0.5))).x + jit;
      bool ahead = s >= 0.0;
      float2 vp = ahead ? vpa : vpb, vn = ahead ? vna : vnb;
      float2 vf = ahead ? vfa : vfb;
      float2 v = (length(vp) > 0.5 * length(vn) && length(vp - vn) > 0.5 * length(vn)) ? vp : vn;
      float2 q = p - v * s;
      float4 c = img.sample(img.transform(q));
      float2 vq = (ahead ? va.sample(va.transform(q)).xy : vb.sample(vb.transform(q)).xy) * k;
      float cov = max(vamb::cover(vq, v, s), vamb::cover(vp, v, s));
      // a pixel that stands still also tries the fastest further out (sped up: what passes over it from further than the
      // next block), and keeps whichever passes over it more (so a slow thing's trail nearby isn't lost to a fast one
      // further off); never at normal speed, where the two are the same
      if (length(vp) < 0.25 * k && length(vf) > length(vn)) {
        float2 q2 = p - vf * s;
        float2 vq2 = (ahead ? va.sample(va.transform(q2)).xy : vb.sample(vb.transform(q2)).xy) * k;
        float cov2 = max(vamb::cover(vq2, vf, s), vamb::cover(vp, vf, s));
        if (cov2 > cov) { c = img.sample(img.transform(q2)); cov = cov2; }
      }
      float ca = max(c.a, 1e-5);
      acc += mix(ownE, vamb::enc(c.rgb / ca), cov);
      aacc += mix(own.a, c.a, cov);
    }
    if (n <= 0) return own;
    float alpha = aacc / float(n);
    return float4(vamb::dec(acc / float(n)) * alpha, alpha);
  }
  [[stitchable]] float4 va_motionBlurChange(coreimage::sample_t cur, coreimage::sample_t prev, coreimage::sample_t next) {
    float3 c = vamb::enc(cur.rgb / max(cur.a, 1e-5));
    float3 p = vamb::enc(prev.rgb / max(prev.a, 1e-5));
    float3 nx = vamb::enc(next.rgb / max(next.a, 1e-5));
    float d = max(length(c - p), length(c - nx));
    float m = smoothstep(0.025, 0.085, d);
    float behindLuma = dot(0.5 * (p + nx), float3(0.2126, 0.7152, 0.0722));
    float steadyBehind = 1.0 - smoothstep(0.03, 0.09, length(p - nx));
    return float4(m, behindLuma, steadyBehind, 1.0);
  }
  [[stitchable]] float4 va_motionBlurPassing(coreimage::sampler img, coreimage::sampler va, coreimage::sampler vb, coreimage::sampler na,
                                             coreimage::sampler nb, coreimage::sampler fa, coreimage::sampler fb, coreimage::sampler tbl,
                                             coreimage::sampler chg, float count, float k, float step, coreimage::destination dest) {
    float2 p = dest.coord();
    float4 own = img.sample(img.transform(p));
    float2 vpa = va.sample(va.transform(p)).xy * k, vpb = vb.sample(vb.transform(p)).xy * k;
    float2 vna = na.sample(na.transform(p)).xy * k, vnb = nb.sample(nb.transform(p)).xy * k;
    float2 vfa = fa.sample(fa.transform(p)).xy * k, vfb = fb.sample(fb.transform(p)).xy * k;
    float4 cp = chg.sample(chg.transform(p));
    float mp = cp.r;
    float a0 = max(own.a, 1e-5);
    float3 ownE = vamb::enc(own.rgb / a0);
    float ownLuma = dot(ownE, float3(0.2126, 0.7152, 0.0722));
    float3 acc = float3(0.0); float aacc = 0.0;
    int n = int(count);
    float jit = (fract(sin(dot(floor(p), float2(12.9898, 78.233))) * 43758.5453) - 0.5) * step;
    for (int i = 0; i < n; i++) {
      float s = tbl.sample(tbl.transform(float2(float(i) + 0.5, 0.5))).x + jit;
      bool ahead = s >= 0.0;
      float2 vp = ahead ? vpa : vpb, vn = ahead ? vna : vnb, vf = ahead ? vfa : vfb;
      float2 v = (length(vp) > 0.5 * length(vn) && length(vp - vn) > 0.5 * length(vn)) ? vp : vn;
      // On a provably changing pixel whose own and immediate-neighbour flow collapsed to near-zero (thin moving trunk
      // on a quiet path), borrow the nearby faster motion so its copies smear into one continuous streak.
      if (mp > 0.05 && length(v) < 0.5 * length(vf)) { v = vf; }
      float2 q = p - v * s;
      float4 c = img.sample(img.transform(q));
      float2 vq = (ahead ? va.sample(va.transform(q)).xy : vb.sample(vb.transform(q)).xy) * k;
      float cov = max(vamb::cover(vq, v, s), vamb::cover(vp, v, s));
      if (mp > 0.05) {
        float mq = chg.sample(chg.transform(q)).r;
        // Fill the gap where both pixels changed, or where `q` is the steady uncovered background behind transient `p`.
        float qLuma = dot(vamb::enc(c.rgb / max(c.a, 1e-5)), float3(0.2126, 0.7152, 0.0722));
        float uncoverMatch = 1.0 - smoothstep(0.03, 0.09, abs(cp.g - qLuma));
        cov = max(cov, max(mp * mq, mp * cp.b * uncoverMatch));
      } else if (length(vp) < 0.25 * k && length(vf) > length(v)) {
        // On a steady background pixel (e.g. uniform sky between copies of a fast thin edge), look along nearby motion:
        // only smear a transient moving pixel whose uncovered background (prev & next) matches this pixel's luma.
        float2 q2 = p - vf * s;
        float2 vq2 = (ahead ? va.sample(va.transform(q2)).xy : vb.sample(vb.transform(q2)).xy) * k;
        float cov2 = max(vamb::cover(vq2, vf, s), vamb::cover(vp, vf, s));
        float4 cq2 = chg.sample(chg.transform(q2));
        float behindMatch = 1.0 - smoothstep(0.03, 0.09, abs(cq2.g - ownLuma));
        cov2 = max(cov2, cq2.r * cq2.b * behindMatch);
        if (cov2 > cov) { c = img.sample(img.transform(q2)); cov = cov2; }
      }
      float ca = max(c.a, 1e-5);
      acc += mix(ownE, vamb::enc(c.rgb / ca), cov);
      aacc += mix(own.a, c.a, cov);
    }
    if (n <= 0) return own;
    float alpha = aacc / float(n);
    return float4(vamb::dec(acc / float(n)) * alpha, alpha);
  }
  """#

  /// Pixels of streak per spread unit on a 1080-wide frame (Blur 100 Both = ±64 px = 128 px total).
  public static let streakUnit = 64.0

  /// Streaks `image` along `m.angle` (degrees clockwise from right: 0° right, 90° down), using the same `spread`/`moments`
  /// distribution (`blur`, `blend`, `direction`, `times`). When `clampEdges` is true, edge pixels clamp so an opaque full-frame
  /// still keeps solid edges; when false (a cut-out or floating overlay), transparent alpha trails smoothly past the silhouette.
  public static func directionalSmeared(_ image: CIImage, _ m: EditDocument.MotionBlur?, canvas: CGRect? = nil,
                                        scale: Double = 1, clampEdges: Bool = false, extraAngle: Double = 0) -> CIImage {
    guard let m, drawn(m), let rawAngle = m.angle, !image.extent.isEmpty, !image.extent.isInfinite else { return image }
    let s = spread(m)
    let rad = (rawAngle + extraAngle) * .pi / 180
    let unit = streakUnit * max(0.05, scale)
    let vx = unit * cos(rad), vy = -unit * sin(rad)
    let maxSpan = max(abs(s.lo), abs(s.hi))
    let reach = hypot(vx, vy) * maxSpan
    guard reach >= 0.75 else { return image }
    let count = min(64, max(6, Int((hypot(vx, vy) * (s.hi - s.lo) / 2).rounded(.up))))
    let at = moments(m, count: count)
    guard !at.isEmpty else { return image }
    let mats = at.map { t in CGAffineTransform(translationX: -vx * t, y: -vy * t) }
    let outExtent: CGRect
    if clampEdges {
      outExtent = image.extent
    } else if let canvas, !canvas.isEmpty, !canvas.isInfinite {
      outExtent = canvas
    } else {
      outExtent = image.extent.insetBy(dx: -abs(vx) * maxSpan - 2, dy: -abs(vy) * maxSpan - 2).integral
    }
    let src = clampEdges ? image.clampedToExtent() : image
    return applyTransformMatrices(src, matrices: mats, extent: outExtent)
  }

  /// Smears an already-placed `image` (at `dt = 0`) across `m`'s shutter moments using `transformAt(dt)` (`dt` in timeline
  /// seconds around the current frame, `s / fps`), following keyframed `x`, `y`, `zoom`/`size`, and `rotate` movement.
  /// Returns `(image, false)` untouched when keyframed movement across the shutter window is under 0.75 px.
  public static func transformSmeared(_ image: CIImage, _ m: EditDocument.MotionBlur?, canvas: CGRect, fps: Double,
                                      transformAt: (Double) -> CGAffineTransform) -> (image: CIImage, smeared: Bool) {
    guard let m, drawn(m), !image.extent.isEmpty, !image.extent.isInfinite, !canvas.isEmpty, !canvas.isInfinite else { return (image, false) }
    let t0 = transformAt(0)
    guard abs(t0.a * t0.d - t0.b * t0.c) > 1e-8 else { return (image, false) }
    let t0Inv = t0.inverted()
    let s = spread(m), safeFps = max(1, fps)
    let corners = [
      CGPoint(x: canvas.minX, y: canvas.minY),
      CGPoint(x: canvas.maxX, y: canvas.minY),
      CGPoint(x: canvas.minX, y: canvas.maxY),
      CGPoint(x: canvas.maxX, y: canvas.maxY),
      CGPoint(x: canvas.midX, y: canvas.midY),
    ]
    let tLo = t0Inv.concatenating(transformAt(s.lo / safeFps))
    let tHi = t0Inv.concatenating(transformAt(s.hi / safeFps))
    var peakFromNow = 0.0, spanDisp = 0.0
    for c in corners {
      let pLo = c.applying(tLo), pHi = c.applying(tHi)
      peakFromNow = max(peakFromNow, hypot(pLo.x - c.x, pLo.y - c.y), hypot(pHi.x - c.x, pHi.y - c.y))
      spanDisp = max(spanDisp, hypot(pHi.x - pLo.x, pHi.y - pLo.y))
    }
    guard max(peakFromNow, spanDisp) >= 0.75 else { return (image, false) }
    let count = min(64, max(8, Int((max(peakFromNow, spanDisp) / 2).rounded(.up))))
    let at = moments(m, count: count)
    guard !at.isEmpty else { return (image, false) }
    var mats: [CGAffineTransform] = []
    mats.reserveCapacity(at.count)
    for o in at {
      let ts = transformAt(o / safeFps)
      guard abs(ts.a * ts.d - ts.b * ts.c) > 1e-8 else { continue }
      mats.append(ts.inverted().concatenating(t0))
    }
    guard mats.count >= 2 else { return (image, false) }
    return (applyTransformMatrices(image, matrices: mats, extent: canvas), true)
  }

  private static func applyTransformMatrices(_ src: CIImage, matrices mats: [CGAffineTransform], extent: CGRect) -> CIImage {
    let n = mats.count
    guard n > 0, !extent.isEmpty, !extent.isInfinite else { return src }
    if let tk = transformKernel {
      var table = [Float](repeating: 0, count: 2 * n * 4)
      for (i, m) in mats.enumerated() {
        let b0 = (2 * i) * 4, b1 = (2 * i + 1) * 4
        table[b0] = Float(m.a); table[b0 + 1] = Float(m.b); table[b0 + 2] = Float(m.c); table[b0 + 3] = Float(m.d)
        table[b1] = Float(m.tx); table[b1 + 1] = Float(m.ty); table[b1 + 2] = 0; table[b1 + 3] = 1
      }
      let tbl = CIImage(bitmapData: Data(bytes: table, count: table.count * 4), bytesPerRow: 2 * n * 16,
                        size: CGSize(width: 2 * n, height: 1), format: .RGBAf, colorSpace: nil)
      let out = tk.apply(extent: extent, roiCallback: { idx, rect in
        if idx == 1 { return tbl.extent }
        let pts = [
          CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
          CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY),
        ]
        var union = CGRect.null
        for m in mats {
          for p in pts {
            let q = p.applying(m)
            union = union.union(CGRect(x: q.x, y: q.y, width: 0, height: 0))
          }
        }
        return union.isNull ? rect : union.insetBy(dx: -3, dy: -3)
      }, arguments: [src.samplingLinear(), tbl.samplingNearest(), Float(n)])
      return out?.cropped(to: extent) ?? src
    }
    let step = max(1, n / 9)
    var mean: CIImage?, count = 0.0
    for i in stride(from: 0, to: n, by: step) {
      count += 1
      let sample = src.transformed(by: mats[i].inverted()).cropped(to: extent).applyingFilter("CILinearToSRGBToneCurve")
      mean = mean.map { $0.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: sample, kCIInputTimeKey: 1.0 / count]) } ?? sample
    }
    return mean?.applyingFilter("CISRGBToneCurveToLinear").cropped(to: extent) ?? src
  }

  nonisolated(unsafe) static var transformKernel: CIKernel? = {
    do { return try CIKernel.kernels(withMetalString: transformSource).first } catch {
      FileHandle.standardError.write("transform motion blur kernel: \(error)\n".data(using: .utf8)!)
      return nil
    }
  }()

  static let transformSource = #"""
  #include <CoreImage/CoreImage.h>
  using namespace metal;
  namespace vatb {
    inline float3 enc(float3 c) { c = max(c, 0.0); return select(1.055 * pow(c, 1.0 / 2.4) - 0.055, c * 12.92, c <= 0.0031308); }
    inline float3 dec(float3 c) { return select(pow((c + 0.055) / 1.055, 2.4), c / 12.92, c <= 0.04045); }
  }
  [[stitchable]] float4 va_transformBlur(coreimage::sampler img, coreimage::sampler mats, float count, coreimage::destination dest) {
    float2 p = dest.coord();
    int n = int(count);
    if (n <= 0) return img.sample(img.transform(p));
    float jit = fract(sin(dot(floor(p), float2(12.9898, 78.233))) * 43758.5453) - 0.5;
    float3 acc = float3(0.0);
    float aacc = 0.0;
    for (int i = 0; i < n; i++) {
      float idx = clamp(float(i) + jit, 0.0, float(n - 1));
      int i0 = int(floor(idx));
      int i1 = min(n - 1, i0 + 1);
      float f = idx - float(i0);
      float4 abcd0 = mats.sample(mats.transform(float2(float(2 * i0) + 0.5, 0.5)));
      float4 txty0 = mats.sample(mats.transform(float2(float(2 * i0 + 1) + 0.5, 0.5)));
      float2 q0 = float2(abcd0.x * p.x + abcd0.z * p.y + txty0.x, abcd0.y * p.x + abcd0.w * p.y + txty0.y);
      float2 q = q0;
      if (i1 != i0) {
        float4 abcd1 = mats.sample(mats.transform(float2(float(2 * i1) + 0.5, 0.5)));
        float4 txty1 = mats.sample(mats.transform(float2(float(2 * i1 + 1) + 0.5, 0.5)));
        float2 q1 = float2(abcd1.x * p.x + abcd1.z * p.y + txty1.x, abcd1.y * p.x + abcd1.w * p.y + txty1.y);
        q = mix(q0, q1, f);
      }
      float4 c = img.sample(img.transform(q));
      if (c.a > 1e-5) {
        acc += vatb::enc(c.rgb / c.a) * c.a;
        aacc += c.a;
      }
    }
    if (aacc <= 1e-5) return float4(0.0);
    float alpha = aacc / float(n);
    return float4(vatb::dec(acc / aacc) * alpha, alpha);
  }
  """#
}
