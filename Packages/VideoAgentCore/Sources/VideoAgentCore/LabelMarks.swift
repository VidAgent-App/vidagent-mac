// Label marks: a red outline round a product name or an ingredient line and a yellow highlighter
// wiped over one, on a still: a photo piece (a Freeze's still or any photo) or a freeze. A mark is placed in the
// still's own pixels, from the words printed there (found on the still's text, `found`, or read here) or a box, and
// drawn through whatever puts the still on the frame: a piece's crop, tilt, Transform, keyframes and push-in, or a
// freeze's camera. So a zoom changed never moves a mark off its words. Each is drawn crisp at the frame's own size, its
// outline the same width on screen however far the still is zoomed. The renderer (photoPiece, freeze) and the editor's
// preview (TimelinePreview.drawn) draw through here.
import Foundation
import CoreGraphics
import CoreImage

public enum LabelMarks {
  /// The default pair: red outline, yellow highlighter at 45 %.
  public static let outlineColor = "#FF3B30"
  public static let highlighterColor = "#FFE14D"
  public static let highlighterOpacity = 0.45
  /// A freeze's first marks' colours (Renderer.freeze, Graphics.oval).
  static let markerColor = "#FFE04B", ovalColor = "#FFC400"
  /// Seconds a mark takes to draw on, and to fade out before its `to`.
  public static let enterSeconds = 0.3, exitSeconds = 0.2
  /// Seconds after the freeze's or piece's start a mark with no `at` starts drawing on.
  public static let defaultAt = 0.3
  /// How a mark may come on.
  public static let enters: Set<String> = ["wipe", "pop", "fade", "draw", "none"]

  /// A mark with its kind's defaults filled in.
  public struct Look: Equatable, Sendable {
    public var red: Double, green: Double, blue: Double
    public var opacity: Double
    /// Room round the words, a share of a line's height.
    public var pad: Double
    public var enter: String
  }

  public static func look(_ h: EditDocument.Highlight, colors: EditDocument.MarkColors? = nil) -> Look {
    let fallback: String, opacity: Double, pad: Double, enter: String
    switch h.kind {
    case .outline: fallback = colors?.outline ?? outlineColor; opacity = 1; pad = 0.22; enter = "pop"
    case .highlighter: fallback = colors?.highlighter ?? highlighterColor; opacity = highlighterOpacity; pad = 0.12; enter = "wipe"
    case .marker: fallback = markerColor; opacity = 0.6; pad = 0.15; enter = "wipe"
    case .oval: fallback = ovalColor; opacity = 1; pad = 0; enter = "draw"
    }
    let c = LookMath.color(h.color) ?? LookMath.color(fallback) ?? CIColor(red: 1, green: 0, blue: 0)
    return Look(red: Double(c.red), green: Double(c.green), blue: Double(c.blue),
                opacity: min(1, max(0, h.opacity ?? opacity)), pad: min(2, max(0, h.pad ?? pad)),
                enter: h.enter.flatMap { enters.contains($0) ? $0 : nil } ?? enter)
  }

  /// The boxes a mark covers, in still pixels: its `box`, or the lines its words were found on.
  public static func boxes(_ h: EditDocument.Highlight) -> [[Double]] {
    if let b = h.box, valid(b) { return [b] }
    return (h.found ?? []).filter(valid)
  }
  static func valid(_ b: [Double]) -> Bool { b.count == 4 && b.allSatisfy(\.isFinite) && b[2] > b[0] && b[3] > b[1] }

  /// How far a mark has drawn on (0…1) and how strongly it shows (0…1) at `t`, nil while it isn't on. `t`, its `at` and
  /// `to` and `start`/`end` (the freeze's or piece's) are all in the same seconds. One whose `at` is before the start is
  /// drawn from the first frame; one with a `to` before the end fades out over the 0.2 s before it.
  public static func moment(_ h: EditDocument.Highlight, at t: Double, start: Double, end: Double, enter: String) -> (q: Double, alpha: Double)? {
    let a = h.at ?? start + defaultAt
    let e = min(h.to ?? end, end)
    guard t >= a - 1e-9, t < e else { return nil }
    let q = enter == "none" || a < start - 1e-9 ? 1 : min(1, max(0, (t - a) / enterSeconds))
    let fades = h.to.map { $0 < end - 1e-6 } ?? false
    return (q, fades ? min(1, max(0, (e - t) / exitSeconds)) : 1)
  }

  /// Whether any of `marks` is part way on or off at `t` (the preview then draws its picture each tick).
  public static func moving(_ marks: [EditDocument.Highlight], at t: Double, start: Double, end: Double, colors: EditDocument.MarkColors? = nil) -> Bool {
    marks.contains { h in
      guard !boxes(h).isEmpty, let m = moment(h, at: t, start: start, end: end, enter: look(h, colors: colors).enter) else { return false }
      return m.q < 1 || m.alpha < 1
    }
  }

  /// Which of `marks` show at `t`, as a key (the preview keeps a picture until it changes).
  public static func showing(_ marks: [EditDocument.Highlight], at t: Double, start: Double, end: Double) -> String {
    marks.map { h in boxes(h).isEmpty || moment(h, at: t, start: start, end: end, enter: "none") == nil ? "-" : "+" }.joined()
  }

  /// `marks` drawn over `img` at `t` (seconds as `start` and `end`). `place` sends still pixels (y down) to the frame's
  /// (y down), whose size is `frame`; Core Image's y up for `img`. `upToWhite`: the multiply's way through an HDR picture.
  public static func drawn(_ marks: [EditDocument.Highlight], over img: CIImage, at t: Double, start: Double, end: Double, place: CGAffineTransform,
                           frame: CGSize, colors: EditDocument.MarkColors? = nil,
                           upToWhite: (CIImage, (CIImage) -> CIImage) -> CIImage = HDRPicture.upToWhite) -> CIImage {
    var img = img
    let zoom = sqrt(abs(place.a * place.d - place.b * place.c))
    guard zoom > 0, zoom.isFinite, frame.width > 0, frame.height > 0 else { return img }
    for h in marks {
      let found = boxes(h)
      guard !found.isEmpty else { continue }
      let lk = look(h, colors: colors)
      guard let m = moment(h, at: t, start: start, end: end, enter: lk.enter), m.alpha > 0 else { continue }
      let q = m.q
      var alpha = m.alpha * lk.opacity
      let line = found.map { $0[3] - $0[1] }.max() ?? 0
      let padPx = lk.pad * line
      let rects = found.map { CGRect(x: $0[0], y: $0[1], width: $0[2] - $0[0], height: $0[3] - $0[1]).insetBy(dx: -padPx, dy: -padPx) }
      let whole = rects.dropFirst().reduce(rects[0]) { $0.union($1) }
      // how it comes on: popped (grown from a little smaller), faded, wiped from the left or drawn round
      var grow = CGAffineTransform.identity, wipe = 1.0, drawOn = 1.0
      switch lk.enter {
      case "pop":
        let s = 0.8 + 0.2 * backOut(q)
        grow = CGAffineTransform(translationX: -whole.midX, y: -whole.midY).concatenating(CGAffineTransform(scaleX: s, y: s))
          .concatenating(CGAffineTransform(translationX: whole.midX, y: whole.midY))
        alpha *= min(1, q * 3)
      case "fade": alpha *= q
      case "wipe": wipe = smooth(q)
      case "draw": drawOn = smooth(q)
      default: break
      }
      let toFrame = grow.concatenating(place)
      switch h.kind {
      case .outline, .oval:
        let path = CGMutablePath(), perimeter: Double
        if h.kind == .oval {
          let a = whole.width / 2, b = whole.height / 2
          let rx = a * 1.17 + 14, ry = b / max(0.05, 1 - pow(a / rx, 2)).squareRoot() + 14
          path.addEllipse(in: CGRect(x: whole.midX - rx, y: whole.midY - ry, width: 2 * rx, height: 2 * ry), transform: toFrame)
          perimeter = .pi * (3 * (rx + ry) - ((3 * rx + ry) * (rx + 3 * ry)).squareRoot()) * zoom
        } else {
          let r = min(whole.width, whole.height) * 0.22
          path.addPath(CGPath(roundedRect: whole, cornerWidth: r, cornerHeight: r, transform: nil), transform: toFrame)
          perimeter = (2 * (whole.width + whole.height) - (8 - 2 * .pi) * r) * zoom
        }
        // the same width on screen however far the still is zoomed (12 px on a 1080 frame for an oval, as a freeze's)
        let width = frame.width * (h.kind == .oval ? 12 / 1080 : 0.009)
        let clip = wipe < 1 ? wipeClip([whole], share: wipe, place: toFrame) : nil
        guard let stroke = raster(path, frame: frame, margin: width, draw: { ctx in
          if let clip { ctx.saveGState(); ctx.addPath(clip); ctx.clip(); ctx.addPath(path) }
          ctx.setStrokeColor(CGColor(srgbRed: lk.red, green: lk.green, blue: lk.blue, alpha: alpha))
          ctx.setLineWidth(width); ctx.setLineJoin(.round); ctx.setLineCap(.round)
          if drawOn < 1 { ctx.setLineDash(phase: 0, lengths: [perimeter * drawOn, perimeter * 2]) }
          ctx.strokePath()
          if clip != nil { ctx.restoreGState() }
        }) else { continue }
        img = stroke.composited(over: img)
      case .highlighter, .marker:
        // a band over each line, wiped on line after line, laid on with a multiply (dark letters stay dark)
        let shown = wipe < 1 ? wiped(rects, share: wipe) : rects
        guard !shown.isEmpty else { continue }
        let path = CGMutablePath()
        for r in shown {
          let radius = min(r.width / 2, r.height * 0.18)
          path.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil), transform: toFrame)
        }
        guard let band = raster(path, frame: frame, margin: 2, draw: { ctx in
          ctx.setFillColor(CGColor(srgbRed: lk.red, green: lk.green, blue: lk.blue, alpha: alpha))
          ctx.fillPath()
        }) else { continue }
        img = upToWhite(img) { band.applyingFilter("CIMultiplyBlendMode", parameters: [kCIInputBackgroundImageKey: $0]) }
      }
    }
    return img
  }

  /// The left `share` of a run of line boxes, in reading order (each whole line before the next starts).
  static func wiped(_ rects: [CGRect], share: Double) -> [CGRect] {
    var left = rects.reduce(0) { $0 + $1.width } * share
    var out: [CGRect] = []
    for r in rects where left > 0 {
      out.append(CGRect(x: r.minX, y: r.minY, width: min(r.width, left), height: r.height))
      left -= r.width
    }
    return out
  }

  /// A clip on the frame keeping the left `share` of `rects` (still pixels), for an outline wiped on.
  static func wipeClip(_ rects: [CGRect], share: Double, place: CGAffineTransform) -> CGPath {
    let p = CGMutablePath()
    for r in wiped(rects.map { $0.insetBy(dx: -40, dy: -40) }, share: share) { p.addRect(r, transform: place) }
    return p
  }

  static func smooth(_ q: Double) -> Double { let x = min(1, max(0, q)); return x * x * (3 - 2 * x) }
  static func backOut(_ q: Double) -> Double {
    let x = min(1, max(0, q)), c = 1.70158
    return 1 + (c + 1) * pow(x - 1, 3) + c * pow(x - 1, 2)
  }

  /// `path` (frame pixels, y down) drawn on a picture just big enough for it, placed on the frame in Core Image's y up.
  static func raster(_ path: CGPath, frame: CGSize, margin: Double, draw: (CGContext) -> Void) -> CIImage? {
    let bb = path.boundingBoxOfPath.insetBy(dx: -margin - 2, dy: -margin - 2).intersection(CGRect(origin: .zero, size: frame)).integral
    guard !bb.isNull, bb.width >= 1, bb.height >= 1, bb.width * bb.height < 64_000_000,
          let ctx = CGContext(data: nil, width: Int(bb.width), height: Int(bb.height), bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
    ctx.translateBy(x: 0, y: bb.height); ctx.scaleBy(x: 1, y: -1); ctx.translateBy(x: -bb.minX, y: -bb.minY)
    ctx.addPath(path)
    draw(ctx)
    guard let cg = ctx.makeImage() else { return nil }
    return CIImage(cgImage: cg).transformed(by: CGAffineTransform(translationX: bb.minX, y: frame.height - bb.maxY))
  }

  // MARK: where a photo piece puts its still

  /// Where a photo piece sends its still's pixels (upright, y down) on a frame of `output` pixels (y down): its crop (the
  /// whole photo when none) and tilt (Framing), its Transform at this moment (its keyframes'), `k` the edit's pixels to
  /// `output`'s, then its push-in about the frame's middle. As Renderer.photoPiece and the editor's preview place it.
  public static func photoPlace(still size: CGSize, crop: CGRect?, tilt: Double, transform: EditDocument.PieceTransform?, output: CGSize,
                                scale k: Double, push: Double = 1) -> CGAffineTransform {
    let box = crop ?? CGRect(origin: .zero, size: size)
    let shown = Framing.shown(box, output)
    var m = Framing.transform(box, tilt: tilt, output).concatenating(Framing.placement(transform, shown: shown, output: output, scale: k))
    if push != 1 {
      m = m.concatenating(CGAffineTransform(translationX: -output.width / 2, y: -output.height / 2))
        .concatenating(CGAffineTransform(scaleX: push, y: push)).concatenating(CGAffineTransform(translationX: output.width / 2, y: output.height / 2))
    }
    return m
  }

  // MARK: finding the words

  static func norm(_ s: String) -> String { s.uppercased().filter { $0.isLetter || $0.isNumber || $0 == "%" } }

  /// Each place `phrase` is printed on a read still, a box per line it runs over (in the read's pixels), and how sure
  /// the reading is (the words' own confidence, less for a partial match). Consecutive words, case and punctuation
  /// aside, across line breaks; a word may be a prefix of what's printed ("SUGAR" in "SUGARS") from four letters; the
  /// best partial run when the whole phrase isn't there, if it has at least 60 % of the words.
  public static func occurrences(of phrase: String, in frame: LabelFrame) -> [(boxes: [[Double]], conf: Double)] {
    let want = phrase.split(whereSeparator: \.isWhitespace).map { norm(String($0)) }.filter { !$0.isEmpty }
    guard !want.isEmpty else { return [] }
    let words = frame.words
    func matches(_ w: OCRWord, _ k: Int) -> Bool { let n = norm(w.w); return n == want[k] || (want[k].count >= 4 && n.hasPrefix(want[k])) }
    var runs: [[OCRWord]] = [], best = 0, i = 0
    while i < words.count {
      var k = 0, run: [OCRWord] = []
      while i + k < words.count, k < want.count, matches(words[i + k], k) { run.append(words[i + k]); k += 1 }
      if !run.isEmpty { runs.append(run); best = max(best, run.count); i += run.count } else { i += 1 }
    }
    // a one-word phrase may be glued into a longer token ("FRIED" in "FRIED-IN")
    if runs.isEmpty, want.count == 1, want[0].count >= 4 { runs = words.filter { norm($0.w).contains(want[0]) }.map { [$0] }; best = 1 }
    guard best > 0, Double(best) >= Double(want.count) * 0.6 else { return [] }
    return runs.filter { $0.count == best }.map { run in
      var lines: [Int: [OCRWord]] = [:], order: [Int] = []
      for w in run { if lines[w.line] == nil { order.append(w.line) }; lines[w.line, default: []].append(w) }
      let boxes = order.map { l -> [Double] in
        let ws = lines[l]!
        let xs = ws.flatMap { [$0.tl[0], $0.tr[0], $0.bl[0], $0.br[0]] }, ys = ws.flatMap { [$0.tl[1], $0.tr[1], $0.bl[1], $0.br[1]] }
        return [xs.min()!, ys.min()!, xs.max()!, ys.max()!]
      }
      let conf = run.map { Double($0.conf) }.reduce(0, +) / Double(run.count) * Double(best) / Double(want.count)
      return (boxes, conf)
    }
  }

  /// `marks` with the words of each that has neither a box nor a `found` looked up on `read` (a reading of the still),
  /// scaled to still pixels by `sx`, `sy`. A phrase printed more than once takes the copy nearest its `near` point or
  /// `near` words, else nearest the marks found once (the same pack), else the biggest; one not found is left as it is.
  public static func resolved(_ marks: [EditDocument.Highlight], read: LabelFrame, sx: Double, sy: Double) -> [EditDocument.Highlight] {
    func scaled(_ b: [Double]) -> [Double] { [b[0] * sx, b[1] * sy, b[2] * sx, b[3] * sy] }
    func centre(_ bs: [[Double]]) -> [Double] {
      let u = [bs.map { $0[0] }.min()!, bs.map { $0[1] }.min()!, bs.map { $0[2] }.max()!, bs.map { $0[3] }.max()!]
      return [(u[0] + u[2]) / 2, (u[1] + u[3]) / 2]
    }
    func area(_ bs: [[Double]]) -> Double { bs.reduce(0) { $0 + ($1[2] - $1[0]) * ($1[3] - $1[1]) } }
    let found = marks.map { h -> [[[Double]]] in
      guard boxes(h).isEmpty, let w = h.words else { return [] }
      return occurrences(of: w, in: read).map { $0.boxes.map(scaled) }
    }
    let anchors = zip(marks, found).compactMap { h, f -> [Double]? in
      let own = boxes(h)
      return !own.isEmpty ? centre(own) : f.count == 1 ? centre(f[0]) : nil
    }
    let middle = anchors.isEmpty ? nil : [anchors.map { $0[0] }.reduce(0, +) / Double(anchors.count), anchors.map { $0[1] }.reduce(0, +) / Double(anchors.count)]
    var out = marks
    for k in out.indices where boxes(out[k]).isEmpty {
      let options = found[k]
      guard !options.isEmpty else { continue }
      let h = out[k]
      // (near words printed more than once too: the copy of the phrase nearest any of theirs)
      let nearOnes = h.nearWords.map { occurrences(of: $0, in: read).map { centre($0.boxes.map(scaled)) } } ?? []
      let targets = h.near.flatMap { $0.count == 2 ? [$0] : nil } ?? (nearOnes.isEmpty ? nil : nearOnes) ?? (options.count > 1 ? middle.map { [$0] } : nil)
      func distance(_ o: [[Double]]) -> Double { let c = centre(o); return targets!.map { hypot(c[0] - $0[0], c[1] - $0[1]) }.min()! }
      let pick = targets == nil ? options.max { area($0) < area($1) }! : options.min { distance($0) < distance($1) }!
      out[k].found = pick.map { $0.map { ($0 * 10).rounded() / 10 } }
    }
    return out
  }
}
