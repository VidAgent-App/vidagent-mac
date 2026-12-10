// A cover text in a richer look (Cover.Look: a text template's, made from the caption looks): its lines centred, each
// with a box behind it if the look has one, then from the back: the shadow, the glow, the outer and inner outlines,
// and the fill (a colour or a gradient through the letters). Drawn the same for the cover editor's canvas and the saved
// cover (CoverPainter), as a tight picture with room round it for the outlines, shadow and glow.
import Foundation
import CoreGraphics
import CoreText
import CoreImage
import ImageIO

public enum CoverText {
  nonisolated(unsafe) private static let thinContext = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
  /// A grey mask made thinner by `r` pixels all round: what's left once everything within `r` of its outside is taken
  /// away, its edge as soft as the mask's.
  static func thinned(_ mask: CGImage, by r: Double) -> CGImage? {
    guard r > 0 else { return mask }
    let w = mask.width, h = mask.height, R = Int((r + 1).rounded(.up))
    if R > 15 {
      // a wide one: Core Image's round minimum (whole pixels, which don't show at this width)
      let input = CIImage(cgImage: mask)
      let out = input.applyingFilter("CIMorphologyMinimum", parameters: [kCIInputRadiusKey: r]).cropped(to: input.extent)
      return thinContext.createCGImage(out, from: input.extent, format: .L8, colorSpace: CGColorSpaceCreateDeviceGray())
    }
    var cover = [UInt8](repeating: 0, count: w * h)
    let read = cover.withUnsafeMutableBytes { buf -> Bool in
      guard let c = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                              bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
      c.draw(mask, in: CGRect(x: 0, y: 0, width: w, height: h))
      return true
    }
    guard read else { return nil }
    // the nearest first, each with how far it is
    var reaches: [(dx: Int, dy: Int, d: Double)] = []
    for dy in -R...R { for dx in -R...R { let d = (Double(dx * dx + dy * dy)).squareRoot(); if r + 1 - d > 0 { reaches.append((dx, dy, d)) } } }
    reaches.sort { $0.d < $1.d }
    var out = [UInt8](repeating: 0, count: w * h)
    for y in 0..<h { for x in 0..<w where cover[y * w + x] > 0 {
      // how much of the outside, grown by r, reaches this pixel
      var most = 0.0
      for (dx, dy, d) in reaches {
        if r + 1 - d <= most { break }
        let sx = x + dx, sy = y + dy
        let outside = sx < 0 || sy < 0 || sx >= w || sy >= h ? 1 : 1 - Double(cover[sy * w + sx]) / 255
        if outside <= 0 { continue }
        most = max(most, min(1, r + outside - d))
      }
      out[y * w + x] = UInt8((max(0, 1 - most) * 255).rounded())
    } }
    return out.withUnsafeMutableBytes { buf in
      CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue)?.makeImage()
    }
  }
  /// A grey mask grown by `r` pixels all round: everything within `r` of it, its edge as soft as the mask's (the same
  /// reach for a narrow one, a distance transform for a wide one). A wide outline is drawn this way:
  /// Core Graphics stroking a small round counter (the middle of an O) with a pen wider than it leaves a hole there.
  /// `box`: where in the picture it's covered, y up as Core Graphics draws (the mask is cropped to it).
  /// Whether line `i` of a text typeset `type` has italic letters (the whole text's, or a run of its own on that line).
  static func leans(_ type: EditDocument.Typography?, line i: Int) -> Bool {
    guard let type else { return false }
    return type.italic == true || (type.runs ?? []).contains { $0.line == i && $0.italic == true }
  }
  static func grown(_ mask: CGImage, by r: Double) -> (image: CGImage, box: CGRect)? {
    guard r > 0 else { return (mask, CGRect(x: 0, y: 0, width: mask.width, height: mask.height)) }
    let w = mask.width, h = mask.height, R = Int((r + 1).rounded(.up))
    var cover = [UInt8](repeating: 0, count: w * h)
    let read = cover.withUnsafeMutableBytes { buf -> Bool in
      guard let c = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                              bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
      c.draw(mask, in: CGRect(x: 0, y: 0, width: w, height: h))
      return true
    }
    guard read else { return nil }
    // only round what's covered: the box of its pixels, grown by the reach (nothing further can be reached)
    var cx0 = w, cy0 = h, cx1 = -1, cy1 = -1
    for y in 0..<h { for x in 0..<w where cover[y * w + x] > 0 { cx0 = min(cx0, x); cx1 = max(cx1, x); cy0 = min(cy0, y); cy1 = max(cy1, y) } }
    guard cx1 >= 0 else { return nil }
    let x0 = max(0, cx0 - R), y0 = max(0, cy0 - R), x1 = min(w - 1, cx1 + R), y1 = min(h - 1, cy1 + R), bw = x1 - x0 + 1, bh = y1 - y0 + 1
    var out = [UInt8](repeating: 0, count: bw * bh)
    if R <= 15 {
      var reaches: [(dx: Int, dy: Int, d: Double)] = []
      for dy in -R...R { for dx in -R...R { let d = (Double(dx * dx + dy * dy)).squareRoot(); if r + 1 - d > 0 { reaches.append((dx, dy, d)) } } }
      reaches.sort { $0.d < $1.d }
      // Each pixel takes the most any covered pixel in reach gives it, nearest first. Two things spare most of the
      // looking, neither changing a single value (the text effects' outlines and shadows are drawn through here, several
      // times a text: it was 94% of a text picture's time, a tenth of a second and more on a phone):
      // - nothing covered anywhere in the square round it (counted once, as running sums): 0, without looking;
      // - once it has 1 it can't have more (`min(1, …)`), so the looking stops there, not at the reach's end.
      var sums = [Int32](repeating: 0, count: (w + 1) * (h + 1))   // covered pixels above and left of each corner
      for y in 0..<h {
        var row: Int32 = 0
        for x in 0..<w {
          if cover[y * w + x] > 0 { row += 1 }
          sums[(y + 1) * (w + 1) + x + 1] = sums[y * (w + 1) + x + 1] + row
        }
      }
      cover.withUnsafeBufferPointer { cover in reaches.withUnsafeBufferPointer { reaches in sums.withUnsafeBufferPointer { sums in
        for y in y0...y1 { for x in x0...x1 {
          let ax = max(0, x - R), ay = max(0, y - R), bx = min(w, x + R + 1), by = min(h, y + R + 1)
          guard sums[by * (w + 1) + bx] - sums[ay * (w + 1) + bx] - sums[by * (w + 1) + ax] + sums[ay * (w + 1) + ax] > 0 else { continue }
          var most = 0.0
          for reach in reaches {
            let d = reach.d
            if most >= 1 || r + 1 - d <= most { break }
            let sx = x + reach.dx, sy = y + reach.dy
            if sx < 0 || sy < 0 || sx >= w || sy >= h { continue }
            let c = Double(cover[sy * w + sx]) / 255
            if c <= 0 { continue }
            most = max(most, min(1, r + c - d))
          }
          out[(y - y0) * bw + (x - x0)] = UInt8((most * 255).rounded())
        } }
      } } }
    } else {
      // a wide one: by how far each pixel is from the shape (squared distances along rows, then columns)
      let far = 1e20, n = max(bw, bh)
      var d = [Double](repeating: far, count: bw * bh)
      for y in y0...y1 { for x in x0...x1 where cover[y * w + x] >= 128 { d[(y - y0) * bw + (x - x0)] = 0 } }
      var f = [Double](repeating: 0, count: n), v = [Int](repeating: 0, count: n), z = [Double](repeating: 0, count: n + 1), g = [Double](repeating: 0, count: n)
      d.withUnsafeMutableBufferPointer { d in f.withUnsafeMutableBufferPointer { f in v.withUnsafeMutableBufferPointer { v in
        z.withUnsafeMutableBufferPointer { z in g.withUnsafeMutableBufferPointer { g in
          func pass(_ count: Int) {
            var k = 0
            v[0] = 0; z[0] = -far; z[1] = far
            for q in 1..<count {
              var s: Double
              repeat {
                let p = v[k]; s = ((f[q] + Double(q * q)) - (f[p] + Double(p * p))) / Double(2 * q - 2 * p)
                if s <= z[k] { k -= 1 } else { break }
              } while k >= 0
              k += 1; v[k] = q; z[k] = s; z[k + 1] = far
            }
            k = 0
            for q in 0..<count { while z[k + 1] < Double(q) { k += 1 }; let p = v[k]; g[q] = Double((q - p) * (q - p)) + f[p] }
          }
          for y in 0..<bh { for x in 0..<bw { f[x] = d[y * bw + x] }; pass(bw); for x in 0..<bw { d[y * bw + x] = g[x] } }
          for x in 0..<bw { for y in 0..<bh { f[y] = d[y * bw + x] }; pass(bh); for y in 0..<bh { d[y * bw + x] = g[y] } }
        } }
      } } }
      for i in 0..<(bw * bh) { out[i] = UInt8((min(1, max(0, r + 1 - d[i].squareRoot())) * 255).rounded()) }
    }
    for y in y0...y1 { for x in x0...x1 { let i = (y - y0) * bw + (x - x0); out[i] = max(out[i], cover[y * w + x]) } }
    guard let part = (out.withUnsafeMutableBytes { buf in
      CGContext(data: buf.baseAddress, width: bw, height: bh, bitsPerComponent: 8, bytesPerRow: bw, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue)?.makeImage()
    }) else { return nil }
    // (rows run down in the mask, up where it's drawn)
    return (part, CGRect(x: x0, y: h - 1 - y1, width: bw, height: bh))
  }
  /// `l`'s words in `look` on a frame `frameWidth` pixels wide; `margin`: the room round the lines (and their boxes).
  /// `type`: the text's type and words styled on their own (Typography); nil draws it as it always was.
  /// `step`: which of a moving look's steps (Cover.Look.move) to draw, its repeating pictures laid that far on.
  /// Which of a text's pictures `draw` makes, all the same size and place: the whole, or the part under its glow (the
  /// shape, boxes, shadows), the glow alone, or the part over it (outlines, fill, sparkles). The three laid in that
  /// order are the whole; an HDR save lays them so to draw the glow brighter than white (Graphics.textBlock's `glowLight`).
  public enum Pass: Sendable { case all, underGlow, glow, overGlow }

  public static func draw(_ l: Cover.Layer, look: Cover.Look, frameWidth: Double, bubble: String? = nil, bubbleFlip: Bool = false,
                          type: EditDocument.Typography? = nil, step: Int = 0, pass: Pass = .all) -> (image: CGImage, margin: Double)? {
    let type = type.map(\.bounded).flatMap { $0.isEmpty ? nil : $0 }
    let look = look.bounded
    let size = max(4, l.size * frameWidth)
    var font = Graphics.textFont(l.font, size)
    if let slant = look.slant, slant != 0 {
      var lean = CGAffineTransform(a: 1, b: 0, c: CGFloat(tan(slant * .pi / 180)), d: 1, tx: 0, ty: 0)
      font = CTFontCreateCopyWithAttributes(font, size, &lean, nil)
    }
    let words: [String] = l.lines.map {
      switch look.letterCase { case "upper": $0.uppercased(); case "lower": $0.lowercased(); default: $0 }
    }
    let attrs: [NSAttributedString.Key: Any] = [.init(kCTFontAttributeName as String): font,
                                               .init(kCTKernAttributeName as String): (look.spacing ?? 0) * size,
                                               .init(kCTForegroundColorFromContextAttributeName as String): true]
    let kern = ((look.spacing ?? 0) + (type?.letterEm ?? 0)) * size
    let typed = type == nil ? [] : words.enumerated().map { i, w in TypeSetter.line(w, index: i, base: font, size: size, spacing: kern, type: type, ink: nil) }
    let lines = words.enumerated().map { i, w in
      type == nil ? CTLineCreateWithAttributedString(NSAttributedString(string: w, attributes: attrs)) : CTLineCreateWithAttributedString(typed[i])
    }
    /// Line `i` with the stroke that thickens a bold (one with no heavier face) in `color`: CoreText draws that stroke in
    /// the line's own stroke colour, not the context's, so left alone it was black, a dark ring round light letters.
    func inked(_ i: Int, _ color: CGColor) -> CTLine {
      guard typed.indices.contains(i) else { return lines[i] }
      let copy = NSMutableAttributedString(attributedString: typed[i])
      let key = NSAttributedString.Key(kCTStrokeWidthAttributeName as String)
      copy.enumerateAttribute(key, in: NSRange(location: 0, length: copy.length)) { value, range, _ in
        if value != nil { copy.addAttribute(.init(kCTStrokeColorAttributeName as String), value: color, range: range) }
      }
      return CTLineCreateWithAttributedString(copy)
    }
    let ascent = CTFontGetAscent(font), descent = CTFontGetDescent(font), lineBox = (ascent + descent) * 1.08
    let shape = Shape(lines, ascent: ascent, descent: descent, lineBox: lineBox, size: size, type: type)
    let widths = shape.widths
    // an outline pass strokes the letters itself: a bold drawn thicker gets that in its stroke's width instead
    let outlineLines = type == nil ? lines : words.enumerated().map { i, w in
      CTLineCreateWithAttributedString(TypeSetter.line(w, index: i, base: font, size: size, spacing: kern, type: type, ink: nil, thicken: false))
    }
    let thickened = type.map { t in t.bold == true || (t.runs ?? []).contains { $0.bold == true } } ?? false
    // a slant reaches past the last letter's advance
    let leans = type.map { t in t.italic == true || (t.runs ?? []).contains { $0.italic == true } } ?? false
    let lean = leans ? ceil(0.25 * size * ((type?.runs ?? []).compactMap(\.scale).max().map { max(1, $0) } ?? 1)) : 0
    // the box's room round each line, [x, y]; a short list (an AI's [0.2]) uses the one it has
    let given = look.boxPad ?? [0.22, 0.08], padX = given[safe: 0] ?? 0.22, padY = given[safe: 1] ?? given[safe: 0] ?? 0.08
    let pad = look.box == nil ? [0.0, 0.0] : [padX * size, padY * size]
    let rings: [Cover.Look.Ring] = look.outlines ?? []            // more outlines round the first two
    let ringed: Double = rings.reduce(0) { $0 + $1.width }
    let outlines = ((look.outline ?? 0) + (look.outline2 ?? 0) + ringed) * size
    let shade = look.shadow.map { abs($0[safe: 0] ?? 0) + abs($0[safe: 1] ?? 0) + 2 * ($0[safe: 2] ?? 0) } ?? 0
    let sparkles = look.sparkle != nil ? size * 0.6 : 0, hazeRoom = (look.haze ?? 0) * size * 3, depthRoom = (look.depth ?? 0) * size
    // the furthest of its other shadows (a look without any keeps the room it always had)
    let reaches: [Double] = (look.shadows ?? []).map { s in
      // (a stamped one: its offset and its picture's longer side, the letter itself inside that)
      if s.stamped { return abs(s.x) + abs(s.y) + (s.stamp ?? 0) }
      let blur: Double = s.blur ?? 0, spread: Double = s.spread ?? 0
      let own: Double = (s.outlines ?? []).reduce(0) { $0 + $1.width }
      let swept: Double = (s.extrude ?? []).reduce(0) { $0 + abs($1) }
      return abs(s.x) + abs(s.y) + 2 * blur + spread + own + swept
    }
    let stack: Double = reaches.max() ?? 0
    // a rayed glow's streaks, out from the lines' middle: room for the three quarters of their reach that show (past that
    // each copy of the letters is under a hundredth seen), and never so much that the picture can't be made (16 384 px
    // a side; a wide title at 4K at full strength would otherwise vanish from the save)
    let rayRoom = look.glowStyle == Cover.Look.glowRays
      ? min(0.75 * Cover.Look.rayReach(look.glow ?? 0) * max(widths.max() ?? 0, shape.height) / 2, max(0, (15_000 - (widths.max() ?? 0) - shape.height) / 2 - 200)) : 0
    let margin = ceil(outlines + shade * size + stack * size + max((look.glow ?? 0) * size * 2.5, rayRoom) + max(pad[0], pad[1]) + 12 + max(sparkles, hazeRoom) + depthRoom + (bubble == nil ? 0 : bubble == "cloud" ? max(size * 1.1, 0.62 * (shape.height + size)) : size * 1.1) + (look.art != nil ? size * TextArt.reach : 0) + lean)
    let wide = (widths.max() ?? 0) + 2 * margin, tall = shape.height + 2 * margin
    guard wide.isFinite, tall.isFinite, wide >= 1, tall >= 1, wide < 16_384, tall < 16_384 else { return nil }
    let W = Int(ceil(wide)), H = Int(ceil(tall))
    guard let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    else { return nil }
    ctx.translateBy(x: 0, y: CGFloat(H)); ctx.scaleBy(x: 1, y: -1)            // top-left origin, y down
    ctx.setLineJoin(.round)
    let fill = look.fill.flatMap(color(hex:)) ?? CGColor(red: 1, green: 1, blue: 1, alpha: 1)
    // (the fill's own opacity, Styles › Text › Opacity: only the letters' fill fades; outlines, shadow and glow take the
    // fill's colour as it is)
    let fillShown = look.fillOpacity.map { $0.isFinite ? min(1, max(0, $0)) : 1 } ?? 1
    let wordsFaded = type?.runs?.contains { ($0.fillOpacity ?? 1) < 1 } == true
    let faded = fillShown < 1 || wordsFaded
    let widest = widths.max() ?? 0
    func origin(_ i: Int) -> CGPoint {
      // the text's alignment, as Graphics.textBlock keeps it: centred unless it's left or right
      let x: Double
      switch l.align {
      case "left": x = margin
      case "right": x = margin + widest - widths[i]
      default: x = (Double(W) - widths[i]) / 2
      }
      // (a text without a type keeps the sums it always had, so it's drawn to the same pixel)
      if type == nil { return CGPoint(x: x, y: margin + Double(i) * lineBox + (lineBox - ascent - descent) / 2 + ascent) }
      return CGPoint(x: x + shape.lead[i], y: margin + shape.tops[i] + shape.baselines[i])
    }
    /// Draws line `i` at its place in `c`: straight from its start, or bent round its curve.
    func put(_ i: Int, _ line: CTLine, in c: CGContext) {
      if let bend = shape.curve {
        let o = origin(i)
        TypeSetter.drawCurved(line, mid: CGPoint(x: o.x + shape.mids[i], y: o.y), degrees: bend, in: c)
      } else {
        c.textPosition = origin(i)
        CTLineDraw(line, c)
      }
    }
    /// The underlines of line `i` in `c`, in its colour (or each run's own, `own`, the fill's where a run has none), widened by
    /// `outline` either side (an outline pass's).
    func underline(_ i: Int, own: Bool, outline: Double = 0, in c: CGContext? = nil) {
      guard shape.curve == nil, let c = c ?? Optional(ctx) else { return }
      let o = origin(i)
      for u in TypeSetter.underlines(lines[i], words[i], index: i, type: type) {
        let thick = max(1, 0.06 * size * u.size)
        if own { c.setFillColor(u.color.flatMap(color(hex:)) ?? fill) }
        c.fill(CGRect(x: o.x + u.x0 - outline, y: o.y + 0.1 * size * u.size - outline, width: u.x1 - u.x0 + 2 * outline, height: thick + 2 * outline))
      }
    }
    // (a pass over the glow or of the glow alone draws nothing under it)
    let drawsUnder = pass == .all || pass == .underGlow
    // the shape behind the words, behind everything
    if drawsUnder, let bubble {
      Bubbles.draw(ctx, id: bubble, around: CGRect(x: margin, y: margin, width: widest, height: shape.height), size: size, flip: bubbleFlip)
    }
    // a picture behind each line
    if drawsUnder, let art = look.art {
      for i in lines.indices where widths[i] > 0 {
        let o = origin(i)
        TextArt.draw(art, around: CGRect(x: o.x - shape.lead[i], y: o.y - ascent, width: widths[i], height: ascent + descent), size: size, in: ctx)
      }
    }
    // (the outermost one that's seen: a clear ring only widens what the shadows cast, and a shadow cast from it would be clear)
    let seenRing = rings.last { (color(hex: $0.color)?.alpha ?? 0) > 0 || $0.gradient != nil }
    let outer = outlines > 0 ? (seenRing?.color ?? (look.outline2 != nil ? look.outline2Color : look.outlineColor)).flatMap(color(hex:)) : nil
    /// The letters grown by a wide outline, as a mask, by the width and the device's scale and turn: made once, and
    /// where they're wanted again in the same picture only moved, laid that much further along (each picture being
    /// made sets its own base, so another's isn't reused).
    var grownLetters: [String: (target: CGContext, at: CGAffineTransform, mask: CGImage, box: CGRect)] = [:]
    /// The letters filled in `color`, and outlined `width` wide (the stroke centred on their edge) when it's over 0.
    /// `shape`: filled as the outlines take the letters (`outlineLines`: no bold thickening, which an outline adds itself).
    func letters(_ color: CGColor, outline width: Double = 0, shape: Bool = false, in other: CGContext? = nil) {
      let ctx = other ?? ctx
      if width >= 0.1 * size {
        // a wide one: the letters in a mask of the whole picture, grown by the width all round, then
        // filled through it; a pen this wide, stroked round a small counter, leaves a hole in its middle.
        // Grown once for each width: where it's wanted again only moved (an extruded side, every step of it), the same
        // mask is laid that much further along.
        let device = ctx.ctm
        let key = [width, device.a, device.b, device.c, device.d].map { String($0) }.joined(separator: " ")
        var made = grownLetters[key].flatMap { $0.target === ctx ? ($0.at, $0.mask, $0.box) : nil }
        if made == nil {
          guard let drawing = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
          drawing.concatenate(device)
          letters(CGColor(gray: 1, alpha: 1), shape: true, in: drawing)
          let scale = sqrt(abs(device.a * device.d - device.b * device.c))
          guard let drawn = drawing.makeImage(), let wide = CoverText.grown(drawn, by: (width + (thickened ? 0.015 * size : 0)) * scale) else { return }
          made = (device, wide.image, wide.box)
          grownLetters[key] = (ctx, device, wide.image, wide.box)
        }
        guard let (at, wide, box) = made else { return }
        // (only over the letters' own box: an extruded side lays it again at every step)
        let place = box.offsetBy(dx: device.tx - at.tx, dy: device.ty - at.ty)
        ctx.saveGState()
        ctx.concatenate(device.inverted())
        ctx.clip(to: place, mask: wide)
        ctx.setFillColor(color)
        ctx.fill(place)
        ctx.restoreGState()
        return
      }
      if width < 0 {
        // shrunk: the letters as they're drawn (thickened, underlined, curved, all of them at once) in a mask of the
        // whole picture, made thinner by the width all round (a round minimum), then
        // filled through it; stroking their outlines away instead would cut along where a font's parts overlap inside
        // a letter, and where letters touch
        let device = ctx.ctm
        guard let drawing = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                    bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
        drawing.concatenate(device)
        drawing.setLineJoin(.round)
        letters(CGColor(gray: 1, alpha: 1), in: drawing)
        let scale = sqrt(abs(device.a * device.d - device.b * device.c))
        guard let drawn = drawing.makeImage(), let thin = CoverText.thinned(drawn, by: -width * scale) else { return }
        ctx.saveGState()
        ctx.concatenate(device.inverted())
        ctx.clip(to: CGRect(x: 0, y: 0, width: W, height: H), mask: thin)
        ctx.setFillColor(color)
        ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        ctx.restoreGState()
        return
      }
      for i in lines.indices {
        ctx.saveGState()
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        let line = width > 0 || shape ? outlineLines[i] : thickened ? inked(i, color) : lines[i]
        if width > 0 {
          ctx.setLineWidth(width * 2 + (thickened ? 0.03 * size : 0))
          ctx.setStrokeColor(color)
          ctx.setFillColor(color)
          ctx.setTextDrawingMode(.fillStroke)
        } else {
          ctx.setFillColor(color)
          ctx.setTextDrawingMode(.fill)
        }
        put(i, line, in: ctx)
        if type != nil { ctx.setFillColor(color); underline(i, own: false, outline: width, in: ctx) }
        ctx.restoreGState()
      }
    }
    /// Where each line starts in the whole text (its characters, a line break counting as one).
    let lineStarts: [Int] = words.indices.map { i in words[..<i].reduce(0) { $0 + $1.utf16.count + 1 } }
    /// Each letter as drawn (y down): its outline at its place in its line, its ink's box, and its place in the whole
    /// text (`index`, for colours one a letter in turn); none for a space.
    /// `asDrawn`: leaning letters (a slant or italic in the font's matrix) lean as they're drawn, their tops back (the text
    /// matrix's flip comes before the font's lean there; a glyph's path takes its placing after it, leaning it forward).
    func letterShapes(asDrawn: Bool = false) -> [(path: CGPath, box: CGRect, line: Int, index: Int)] {
      var out: [(path: CGPath, box: CGRect, line: Int, index: Int)] = []
      for (i, line) in lines.enumerated() {
        let o = origin(i)
        for run in (CTLineGetGlyphRuns(line) as? [CTRun]) ?? [] {
          let n = CTRunGetGlyphCount(run)
          guard n > 0 else { continue }
          var glyphs = [CGGlyph](repeating: 0, count: n), at = [CGPoint](repeating: .zero, count: n), chars = [CFIndex](repeating: 0, count: n)
          CTRunGetGlyphs(run, CFRange(location: 0, length: n), &glyphs)
          CTRunGetPositions(run, CFRange(location: 0, length: n), &at)
          CTRunGetStringIndices(run, CFRange(location: 0, length: n), &chars)
          let attrs = CTRunGetAttributes(run) as NSDictionary
          let runFont = attrs[kCTFontAttributeName as String].map { $0 as! CTFont } ?? font
          for g in 0..<n {
            let lean = asDrawn ? -2 * CTFontGetMatrix(runFont).c : 0
            var place = CGAffineTransform(a: 1, b: 0, c: lean, d: -1, tx: o.x + at[g].x, ty: o.y - at[g].y)   // the glyph's y up, flipped
            guard let path = CTFontCreatePathForGlyph(runFont, glyphs[g], &place), !path.boundingBoxOfPath.isEmpty else { continue }
            out.append((path, path.boundingBoxOfPath, i, lineStarts[i] + chars[g]))
          }
        }
      }
      return out
    }
    /// Every line's letters as a mask (a text clip would keep only where the lines overlap).
    func letterMask() -> CGImage? {
      guard let mask = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                 bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
      mask.translateBy(x: 0, y: CGFloat(H)); mask.scaleBy(x: 1, y: -1)
      mask.setFillColor(gray: 1, alpha: 1)
      let white = CGColor(gray: 1, alpha: 1)
      for (i, line) in lines.enumerated() {
        mask.saveGState()
        mask.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        put(i, thickened ? inked(i, white) : line, in: mask)       // (a thickened bold's stroke as much the letters)
        mask.restoreGState()
        if type != nil { mask.setFillColor(gray: 1, alpha: 1); underline(i, own: false, in: mask) }
      }
      return mask.makeImage()
    }
    /// Draws `paint` clipped to the letters.
    func inLetters(_ mask: CGImage, _ paint: () -> Void) {
      ctx.saveGState()
      ctx.translateBy(x: 0, y: CGFloat(H)); ctx.scaleBy(x: 1, y: -1)        // the mask as drawn: y up for a moment
      ctx.clip(to: CGRect(x: 0, y: 0, width: W, height: H), mask: mask)
      ctx.translateBy(x: 0, y: CGFloat(H)); ctx.scaleBy(x: 1, y: -1)
      paint()
      ctx.restoreGState()
    }
    /// A gradient at CSS angle `degrees` (180 runs top to bottom, 90 left to right) across box `r`, as CSS sizes it along
    /// the angle; past its ends it keeps its end colours.
    func sweep(_ gradient: CGGradient, _ degrees: Double, across r: CGRect, in other: CGContext? = nil) {
      let ctx = other ?? ctx
      let t = degrees * .pi / 180
      let mid = CGPoint(x: r.midX, y: r.midY), half = max(1, (abs(r.width * sin(t)) + abs(r.height * cos(t))) / 2)
      let way = CGPoint(x: sin(t), y: -cos(t))                          // y runs down here
      ctx.drawLinearGradient(gradient, start: CGPoint(x: mid.x - way.x * half, y: mid.y - way.y * half),
                             end: CGPoint(x: mid.x + way.x * half, y: mid.y + way.y * half), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
    /// A gradient of `colors` ("#rrggbb" or "#rrggbbaa") at `stops` (0–1, evenly spread without); nil under two colours.
    func gradientOf(_ colors: [String]?, _ stops: [Double]?) -> CGGradient? {
      let inks = (colors ?? []).compactMap(color(hex:))
      guard inks.count >= 2 else { return nil }
      var at: [Double] = inks.indices.map { Double($0) / Double(inks.count - 1) }
      if let stops, stops.count == inks.count { at = stops.map { Swift.min(1, Swift.max(0, $0)) } }
      let pairs = zip(at, inks).sorted { $0.0 < $1.0 }
      return CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: pairs.map(\.1) as CFArray, locations: pairs.map { CGFloat($0.0) })
    }
    /// A layer's colours one a letter in turn (its `each` "cycle"): the gradient's colours as they're listed; nil otherwise.
    func cycleOf(_ each: String?, _ colors: [String]?) -> [CGColor]? {
      guard each == "cycle" else { return nil }
      let inks = (colors ?? []).compactMap(color(hex:))
      return inks.isEmpty ? nil : inks
    }
    /// Each letter's own part of the picture, for a gradient through each: its ink's box, and the columns and rows that
    /// are nearer it than its neighbours (half way to the next letter in its line, and to the next line).
    var regions: [(box: CGRect, area: CGRect, index: Int)]? = nil
    func letterRegions() -> [(box: CGRect, area: CGRect, index: Int)] {
      if let regions { return regions }
      let shapes = shape.curve == nil ? letterShapes() : []
      let far = 1e6
      var made: [(box: CGRect, area: CGRect, index: Int)] = []
      for (n, letter) in shapes.enumerated() {
        let i = letter.line, o = origin(i)
        // (each line from the top of its own box to the next one's, as the lines are laid: half way between their
        // tops cut through the upper line's letters, and a word scaled up makes its line's box taller than the font's.
        // With no type, a line's top is margin + i * lineBox)
        func boxTop(_ k: Int) -> Double { type == nil ? margin + Double(k) * lineBox : margin + shape.tops[k] }
        let top = i > 0 ? boxTop(i) : -far, bottom = i + 1 < lines.count ? boxTop(i + 1) : far
        let before = n > 0 && shapes[n - 1].line == i ? (shapes[n - 1].box.maxX + letter.box.minX) / 2 : -far
        let after = n + 1 < shapes.count && shapes[n + 1].line == i ? (letter.box.maxX + shapes[n + 1].box.minX) / 2 : far
        made.append((letter.box, CGRect(x: before, y: top, width: after - before, height: bottom - top), letter.index))
      }
      regions = made
      return made
    }
    /// Paints with `gradient` what `draw` puts in a mask (in white, on the picture's own place: the caller moves it), blurred
    /// by `blur`: through each letter's box (moved by `dx`, `dy` and grown by `reach`) when `each`, else the whole text's.
    /// Lays `picture` in `target` (already clipped to what it covers): its tile repeating every `scale` em from the
    /// picture's top left, or fitted to each letter's box (moved by `dx`, `dy`, grown by `reach`).
    /// `into`: stretched over that box instead (laid along it keeping its shape when `each` is "band"): a box's picture.
    func lay(_ picture: Cover.Look.Picture, in target: CGContext, dx: Double = 0, dy: Double = 0, reach: Double = 0, into: CGRect? = nil) {
      guard let tile = TextTextures.image(picture.texture), tile.width > 0 else { return }
      target.saveGState()
      target.setAlpha(min(1, max(0, picture.opacity ?? 1)))
      switch picture.blend {
      case "overlay": target.setBlendMode(.overlay); case "screen": target.setBlendMode(.screen)
      case "softLight": target.setBlendMode(.softLight); case "multiply": target.setBlendMode(.multiply)
      case "atop": target.setBlendMode(.sourceAtop)
      case "mask", "own": target.setBlendMode(.destinationIn)      // a stencil: what's under it kept only where its shapes are
      default: break
      }
      // (in its own colours: cut to its shapes, then, once this is done, laid again on what's left, which keeps its
      // see-through)
      defer { if picture.blend == "own" { var again = picture; again.blend = "atop"; lay(again, in: target, dx: dx, dy: dy, reach: reach, into: into) } }
      target.interpolationQuality = .high
      /// The tile (or `image`), the right way up, in `r`.
      func put(_ r: CGRect, _ image: CGImage? = nil, in c: CGContext? = nil) {
        let c = c ?? target
        c.saveGState()
        c.translateBy(x: r.minX, y: r.maxY); c.scaleBy(x: 1, y: -1)
        c.draw(image ?? tile, in: CGRect(origin: .zero, size: r.size))
        c.restoreGState()
      }
      let parts = picture.each == "letter" ? letterRegions() : []
      /// The tile laid along `r` (each "band"): its two ends, each as wide as it's tall (a third of it at most), at the
      /// box's ends, and its middle repeated between them at its own shape, so a pattern isn't squashed or stretched.
      func band(_ r: CGRect, in c: CGContext) {
        let th = Double(tile.height), tw = Double(tile.width), end = Swift.min(th, (tw / 3).rounded(.down))
        guard end >= 1, tw - 2 * end >= 1, let first = tile.cropping(to: CGRect(x: 0, y: 0, width: end, height: th)),
              let last = tile.cropping(to: CGRect(x: tw - end, y: 0, width: end, height: th)),
              let middle = tile.cropping(to: CGRect(x: end, y: 0, width: tw - 2 * end, height: th)) else { put(r, in: c); return }
        let k = r.height / th, cap = Swift.min((end * k).rounded(), (r.width / 2).rounded(.down)), step = Swift.max(2, ((tw - 2 * end) * k).rounded())
        let x0 = r.minX.rounded(), x1 = r.maxX.rounded()
        c.saveGState()
        c.clip(to: CGRect(x: x0 + cap, y: r.minY, width: Swift.max(0, x1 - x0 - 2 * cap), height: r.height))
        var x = x0 + cap
        while x < x1 - cap { put(CGRect(x: x, y: r.minY, width: step, height: r.height), middle, in: c); x += step }
        c.restoreGState()
        put(CGRect(x: x0, y: r.minY, width: cap, height: r.height), first, in: c)
        put(CGRect(x: x1 - cap, y: r.minY, width: cap, height: r.height), last, in: c)
      }
      if let into {
        // (a stencil a pixel past the box all round, so the box's edge pixels, which the box only partly covers, are cut
        // by it too and no faint line of the box's colour is left round it; the box's own clip keeps it to the box)
        let r = picture.blend == "mask" || picture.blend == "own" ? into.insetBy(dx: -1, dy: -1) : into
        if picture.each == "band" { band(r, in: target) } else { put(r) }
      } else if picture.each == "line" || picture.each == "band" {
        // stretched over each line's box (grown by `scale` em all round), laid as one picture so that between them
        // there's none of it (a stencil keeps nothing there)
        guard let sheet = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { target.restoreGState(); return }
        sheet.translateBy(x: 0, y: CGFloat(H)); sheet.scaleBy(x: 1, y: -1)
        sheet.interpolationQuality = .high
        let grow = (picture.scale ?? 0.2) * size
        for i in lines.indices where widths[i] > 0 {
          let o = origin(i)
          let box = CGRect(x: o.x - shape.lead[i], y: o.y - ascent, width: widths[i], height: ascent + descent).insetBy(dx: -grow, dy: -grow).offsetBy(dx: dx, dy: dy)
          if picture.each == "band" { band(box, in: sheet) } else { put(box, in: sheet) }
        }
        if let laid = sheet.makeImage() { put(CGRect(x: 0, y: 0, width: W, height: H), laid) }
      } else if parts.isEmpty {
        // (whole pixels, so neighbouring tiles meet without a faint seam between them; only the tiles where it's clipped
        // to, so a box's picture lays a few tiles, not the whole picture's)
        let side = max(2, ((picture.scale ?? 3) * size).rounded())
        // (a moving look's step lays the tiles moved on, by whole pixels: a share of a tile that comes out unlike the
        // last at each step, or its even share of the look's drift; Cover.Look.tileShift)
        let share = look.tileShift(step: step)
        let shiftX = (share.x * side).rounded(), shiftY = (share.y * side).rounded()
        // (only on every so-manyth letter, from the first: those letters' own parts of the picture)
        if let every = picture.every?.value, every > 1 {
          let chosen = letterRegions().filter { $0.index % every == 0 }.map { $0.area.offsetBy(dx: dx, dy: dy).intersection(CGRect(x: -8, y: -8, width: W + 16, height: H + 16)) }
          // (none: no letter at such a place, or text on a curve, which has no letters' parts. Clipping to nothing
          // would clip nothing, and lay it on every letter)
          guard !chosen.isEmpty else { target.restoreGState(); return }
          target.clip(to: chosen)
        }
        let seen = target.boundingBoxOfClipPath.intersection(CGRect(x: 0, y: 0, width: W, height: H))
        if !seen.isNull, !seen.isEmpty {
          for row in Int(floor((seen.minY + shiftY) / side))..<Int(ceil((seen.maxY + shiftY) / side)) {
            for column in Int(floor((seen.minX + shiftX) / side))..<Int(ceil((seen.maxX + shiftX) / side)) {
              put(CGRect(x: Double(column) * side - shiftX, y: Double(row) * side - shiftY, width: side, height: side))
            }
          }
        }
      } else {
        for part in parts {
          let box = part.box.insetBy(dx: -reach, dy: -reach).offsetBy(dx: dx, dy: dy)
          let side = max(box.width, box.height) * (picture.scale ?? 1)
          target.saveGState()
          target.clip(to: part.area.offsetBy(dx: dx, dy: dy))
          put(CGRect(x: box.midX - side / 2, y: box.midY - side / 2, width: side, height: side))
          target.restoreGState()
        }
      }
      target.restoreGState()
    }
    /// `cycle`: its colours one a letter in turn instead (`each` "cycle"), by the letter's place in the text.
    func paintGradient(_ gradient: CGGradient, angle: Double, each: Bool, dx: Double, dy: Double, reach: Double, blur: Double,
                       picture: Cover.Look.Picture? = nil, cycle: [CGColor]? = nil, draw: (CGContext) -> Void) {
      guard let mask = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                 bitmapInfo: CGImageAlphaInfo.none.rawValue), let data = mask.data else { return }
      mask.translateBy(x: 0, y: CGFloat(H)); mask.scaleBy(x: 1, y: -1)
      mask.setLineJoin(.round)
      draw(mask)
      _ = data
      guard let shaped = mask.makeImage() else { return }
      /// The shape painted with the gradient, in `target`.
      func painted(in target: CGContext) {
        // a stencil cuts only this layer: drawn on its own (shape and all: a layer begun inside a clip by a mask
        // isn't held to it), then laid on what's there
        let stencil = picture?.blend == "mask" || picture?.blend == "own"
        if stencil { target.beginTransparencyLayer(auxiliaryInfo: nil) }
        defer { if stencil { target.endTransparencyLayer() } }
        target.saveGState()
        target.translateBy(x: 0, y: CGFloat(H)); target.scaleBy(x: 1, y: -1)
        target.clip(to: CGRect(x: 0, y: 0, width: W, height: H), mask: shaped)
        target.translateBy(x: 0, y: CGFloat(H)); target.scaleBy(x: 1, y: -1)
        let parts = each || cycle != nil ? letterRegions() : []
        if parts.isEmpty {
          let x0 = lines.indices.map { origin($0).x }.min() ?? 0, x1 = lines.indices.map { origin($0).x + widths[$0] }.max() ?? 0
          sweep(gradient, angle, across: CGRect(x: x0, y: margin, width: x1 - x0, height: shape.height).insetBy(dx: -reach, dy: -reach).offsetBy(dx: dx, dy: dy), in: target)
        } else {
          for part in parts {
            target.saveGState()
            target.clip(to: part.area.offsetBy(dx: dx, dy: dy))
            if let cycle, !cycle.isEmpty {
              target.setFillColor(cycle[part.index % cycle.count])
              target.fill(CGRect(x: 0, y: 0, width: W, height: H))
            } else {
              sweep(gradient, angle, across: part.box.insetBy(dx: -reach, dy: -reach).offsetBy(dx: dx, dy: dy), in: target)
            }
            target.restoreGState()
          }
        }
        if let picture, !stencil { lay(picture, in: target, dx: dx, dy: dy, reach: reach) }
        target.restoreGState()
        // (outside the clip, or its soft edge would let a little of the colour through where there's no shape)
        if let picture, stencil { lay(picture, in: target, dx: dx, dy: dy, reach: reach) }
      }
      guard blur > 0 else { painted(in: ctx); return }
      // a soft one: painted first, then blurred, colours and all (so neighbouring letters' colours run into each other
      // rather than meeting at a line)
      guard let layer = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let pixels = layer.data?.bindMemory(to: UInt8.self, capacity: W * H * 4) else { return }
      layer.translateBy(x: 0, y: CGFloat(H)); layer.scaleBy(x: 1, y: -1)
      painted(in: layer)
      var plane = [UInt8](repeating: 0, count: W * H)
      for c in 0..<4 {
        for i in 0..<(W * H) { plane[i] = pixels[i * 4 + c] }
        plane.withUnsafeMutableBufferPointer { SoftMask.blur($0.baseAddress!, width: W, height: H, rowBytes: W, sigma: blur / 2) }
        for i in 0..<(W * H) { pixels[i * 4 + c] = plane[i] }
      }
      guard let soft = layer.makeImage() else { return }
      ctx.saveGState()
      ctx.translateBy(x: 0, y: CGFloat(H)); ctx.scaleBy(x: 1, y: -1)
      ctx.draw(soft, in: CGRect(x: 0, y: 0, width: W, height: H))
      ctx.restoreGState()
    }
    // the boxes, behind everything but the art: one behind each line, or behind each letter (`boxEach` "letter": as wide
    // as its ink and as tall as its line, with the same room round it), in the box's colour or `boxColors` one a box in
    // turn, each with `boxPicture` laid in it
    if drawsUnder, let box = look.box.flatMap(color(hex:)) {
      var boxes: [(rect: CGRect, place: Int)] = []
      if look.boxEach == "letter", shape.curve == nil {
        // (each as wide as its ink and the padding, but no further than half way to the next letter in its line, so the
        // tiles of a patchwork meet rather than overlap)
        let regions = letterRegions()
        for (letter, region) in zip(letterShapes(), regions) {
          let o = origin(letter.line)
          let x0 = max(letter.box.minX - pad[0], region.area.minX), x1 = min(letter.box.maxX + pad[0], region.area.maxX)
          guard x1 > x0 else { continue }
          // (set unevenly by `boxJitter`: moved up or down and made taller, a fixed amount for its place)
          let j = Cover.Look.jitter(letter.index), k = (look.boxJitter ?? 0) * size
          boxes.append((CGRect(x: x0, y: o.y - ascent - pad[1] + j.move * k - abs(j.grow) * k / 2, width: x1 - x0, height: ascent + descent + 2 * pad[1] + abs(j.grow) * k), letter.index))
        }
      } else {
        for i in lines.indices where widths[i] > 0 {
          let o = origin(i)
          // (an italic line's letters lean past their advances at the top: the box takes them in)
          let overhang = Self.leans(type, line: i) ? TypeSetter.slant * ascent : 0
          boxes.append((CGRect(x: o.x - shape.lead[i] - pad[0], y: o.y - ascent - pad[1], width: widths[i] + 2 * pad[0] + overhang, height: ascent + descent + 2 * pad[1]), i))
        }
      }
      let inks = (look.boxColors ?? []).compactMap(color(hex:))
      let picture = look.boxPicture.flatMap { TextTextures.image($0.texture) != nil ? $0 : nil }
      for b in boxes {
        let r = b.rect, radius = min(r.height / 2, r.width / 2, (look.boxRadius ?? 0.12) * size)
        let path = CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
        ctx.setFillColor(inks.isEmpty ? box : inks[b.place % inks.count])
        guard let picture else { ctx.addPath(path); ctx.fillPath(); continue }
        // (on its own, so a stencil cuts only this box)
        ctx.saveGState()
        ctx.addPath(path); ctx.clip()
        // (`fit` "keep": the picture at its own shape, and the box only under it)
        let tile = TextTextures.image(picture.texture)
        let into = picture.each == "box" && picture.fit == "keep" && tile != nil
          ? Cover.Look.Picture.kept(CGSize(width: tile!.width, height: tile!.height), in: r) : r
        if into != r { ctx.clip(to: into) }
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.fill(r)
        if picture.each == "box" || picture.each == "band" { lay(picture, in: ctx, into: into) } else { var tiled = picture; tiled.each = nil; lay(tiled, in: ctx) }
        ctx.endTransparencyLayer()
        ctx.restoreGState()
      }
    }
    // (see-through letters: everything from here to the outlines in a layer, so taking the letters out of it leaves the
    // boxes, bubble and art behind them as they are)
    let layered = faded && drawsUnder
    if layered { ctx.beginTransparencyLayer(auxiliaryInfo: nil) }
    // a wide soft haze, behind the letters' own shadow
    if drawsUnder, let h = look.haze, h > 0, let color = (look.hazeColor ?? look.glowColor ?? look.fill).flatMap(color(hex:)) {
      ctx.saveGState()
      ctx.setShadow(offset: .zero, blur: h * size * 2, color: color.copy(alpha: 0.55) ?? color)
      letters(color.copy(alpha: 0.35) ?? color)
      ctx.restoreGState()
    }
    // its other shadows, the furthest first: the letters (with their outlines, and grown by its `spread`) cast again, each
    // in one flat colour, with outlines of its own round what's cast (the widest first, under it). All the lines are cast
    // together, so a see-through one is as dark where letters or their outlines overlap as anywhere else.
    /// What a shadow casts, `grown` px more all round, in `shade`: hard, or blurred when it has a blur. `ring`: only
    /// what the growing added (an outline of its own round a see-through shadow, which mustn't fill it in).
    func cast(_ s: Cover.Look.Shade, grown: Double, in shade: CGColor, ring: Bool = false, sharp: Bool = false,
              gradient given: (CGGradient, angle: Double, each: Bool, cycle: [CGColor]?)? = nil, picture: Cover.Look.Picture? = nil, soft: Double? = nil) {
      // a picture over a plain colour: the colour as a gradient of one, so the picture has a shape to go in
      let gradient = given ?? picture.flatMap { _ in
        CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [shade, shade] as CFArray, locations: nil).map { ($0, angle: 180.0, each: false, cycle: nil) }
      }
      // (a see-through shadow's own outlines go round the letters themselves: its spread can't be seen, so it moves nothing)
      // (`soft`: an outline's own blur, in place of the shadow's)
      let blur = soft.map { $0 * size } ?? (sharp ? 0 : (s.blur ?? 0) * size), base = outlines + (ring ? 0 : (s.spread ?? 0)) * size, reach = base + grown
      // an extruded side: what's cast, again at every pixel along the sweep (the last one furthest, drawn first)
      let ex = (s.extrude?.first ?? 0) * size, ey = (s.extrude.flatMap { $0.count > 1 ? $0[1] : nil } ?? 0) * size
      let steps = Int(ceil(max(abs(ex), abs(ey))))
      let places: [CGPoint] = steps > 0 ? (0...steps).reversed().map { CGPoint(x: ex * Double($0) / Double(steps), y: ey * Double($0) / Double(steps)) } : [.zero]
      /// The letters cast at each place of the sweep, in `c` (moved by the shadow's offset already).
      func swept(_ color: CGColor, outline: Double, in c: CGContext) {
        for p in places { c.saveGState(); c.translateBy(x: p.x, y: p.y); letters(color, outline: outline, in: c); c.restoreGState() }
      }
      if let (g, angle, each, cycle) = gradient {
        paintGradient(g, angle: angle, each: each, dx: s.x * size, dy: s.y * size, reach: reach + max(abs(ex), abs(ey)), blur: blur, picture: picture, cycle: cycle) { m in
          m.translateBy(x: s.x * size, y: s.y * size)
          swept(CGColor(gray: 1, alpha: 1), outline: reach, in: m)
          if ring { swept(CGColor(gray: 0, alpha: 1), outline: base, in: m) }
        }
        return
      }
      guard shade.alpha > 0, let solid = shade.copy(alpha: 1) else { return }
      if blur > 0 {
        // a soft one: what's cast as a mask, blurred (a Gaussian of half the blur, as a Core Graphics shadow's is), in its colour
        guard let mask = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                   bitmapInfo: CGImageAlphaInfo.none.rawValue), let data = mask.data else { return }
        mask.translateBy(x: s.x * size, y: CGFloat(H) - s.y * size); mask.scaleBy(x: 1, y: -1)
        mask.setLineJoin(.round)
        swept(CGColor(gray: 1, alpha: 1), outline: reach, in: mask)
        if ring { swept(CGColor(gray: 0, alpha: 1), outline: base, in: mask) }
        SoftMask.blur(data.bindMemory(to: UInt8.self, capacity: mask.bytesPerRow * H), width: W, height: H, rowBytes: mask.bytesPerRow, sigma: blur / 2)
        guard let soft = mask.makeImage() else { return }
        ctx.saveGState()
        ctx.translateBy(x: 0, y: CGFloat(H)); ctx.scaleBy(x: 1, y: -1)        // the mask as drawn: y up for a moment
        ctx.clip(to: CGRect(x: 0, y: 0, width: W, height: H), mask: soft)
        ctx.setFillColor(shade)
        ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        ctx.restoreGState()
      } else {
        ctx.saveGState()
        ctx.setAlpha(shade.alpha)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.translateBy(x: s.x * size, y: s.y * size)
        swept(solid, outline: reach, in: ctx)
        if ring { ctx.setBlendMode(.destinationOut); swept(solid, outline: base, in: ctx) }
        ctx.endTransparencyLayer()
        ctx.restoreGState()
      }
    }
    /// A stamped shadow (Shade.stamp): its picture once on each letter, at its own shape, its longer side `stamp` em, its
    /// middle at the letter's ink's middle across and its line box's middle down, moved by the shadow's offset.
    func stamp(_ s: Cover.Look.Shade) {
      guard let picture = s.picture, let long = s.stamp, long > 0, shape.curve == nil,
            let tile = TextTextures.image(picture.texture), tile.width > 0, tile.height > 0 else { return }
      let every = max(1, picture.every?.value ?? 1), aspect = Double(tile.width) / Double(tile.height)
      let w = (aspect >= 1 ? long : long * aspect) * size, h = (aspect >= 1 ? long / aspect : long) * size
      let mask = picture.blend == "mask"
      guard !mask || (color(hex: s.color)?.alpha ?? 0) > 0 else { return }
      ctx.saveGState()
      ctx.setAlpha(min(1, max(0, picture.opacity ?? 1)))
      ctx.interpolationQuality = .high
      ctx.beginTransparencyLayer(auxiliaryInfo: nil)
      for letter in letterShapes() where letter.index % every == 0 {
        let o = origin(letter.line)
        let cx = letter.box.midX + s.x * size, cy = o.y - ascent + (ascent + descent) / 2 + s.y * size
        let r = CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h)
        ctx.saveGState()
        ctx.translateBy(x: r.minX, y: r.maxY); ctx.scaleBy(x: 1, y: -1)
        ctx.draw(tile, in: CGRect(origin: .zero, size: r.size))
        ctx.restoreGState()
      }
      // (a stencil: the shadow's colour where its shapes are)
      if mask, let ink = color(hex: s.color) {
        ctx.setBlendMode(.sourceIn); ctx.setFillColor(ink); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
      }
      ctx.endTransparencyLayer()
      ctx.restoreGState()
    }
    for s in (drawsUnder ? look.shadows ?? [] : []).reversed() {
      if s.stamped { if s.over != true { stamp(s) }; continue }
      let own: [Cover.Look.Ring] = s.outlines ?? []
      var round: Double = own.reduce(0) { $0 + $1.width }
      let painted = gradientOf(s.gradient, s.stops).map { ($0, angle: s.angle ?? 180, each: s.each == "letter", cycle: cycleOf(s.each, s.gradient)) }
      let shade = color(hex: s.color), clear = painted == nil && (shade?.alpha ?? 0) < 1
      for ring in own.reversed() {
        // (a shadow's own outlines stay sharp when the shadow is soft: only what it casts is blurred)
        let ringPaint = gradientOf(ring.gradient, ring.stops).map { ($0, angle: ring.angle ?? 180, each: ring.each == "letter", cycle: cycleOf(ring.each, ring.gradient)) }
        if ring.width > 0, let c = color(hex: ring.color) { cast(s, grown: round * size, in: c, ring: clear, sharp: true, gradient: ringPaint, picture: ring.picture, soft: ring.blur) }
        round -= ring.width
      }
      if let shade { cast(s, grown: 0, in: shade, gradient: painted, picture: s.picture) }
    }
    // a 3D side: the letters repeated stepping down and right, under the letters
    if drawsUnder, let d = look.depth, d > 0, let side = (look.depthColor ?? look.outlineColor).flatMap(color(hex:)) {
      let steps = max(1, Int(d * size))
      ctx.saveGState()
      for n in stride(from: steps, through: 1, by: -1) {
        ctx.saveGState(); ctx.translateBy(x: Double(n), y: Double(n)); letters(side, outline: outlines); ctx.restoreGState()
      }
      ctx.restoreGState()
    }
    // the shadow: the letters (with their outlines) cast once, under everything else
    if drawsUnder, let s = look.shadow, s.count >= 3 {
      ctx.saveGState()
      let shade = look.shadowColor.flatMap(color(hex:)) ?? CGColor(red: 0, green: 0, blue: 0, alpha: 0.6)
      ctx.setShadow(offset: CGSize(width: s[0] * size, height: -s[1] * size), blur: s[2] * size, color: shade)
      // (in a layer: the shadow is cast from what's drawn, which a wide outline draws through a clip that would cut it)
      ctx.beginTransparencyLayer(auxiliaryInfo: nil)
      letters(outer ?? fill, outline: outlines)
      ctx.endTransparencyLayer()
      ctx.restoreGState()
    }
    /// Streaks of `light` from the letters out across the picture, away from the text's middle: the letters (softened)
    /// laid again and again, each a little bigger about the middle and fainter, out to `reach` times as far from it as
    /// they are (a zoom blur outwards). Made at half the size: they're soft, and a text redrawn every frame (its
    /// size keyframed) stays quick.
    func rays(_ light: CGColor, reach: Double) {
      let q = min(1.0, 1200 / Double(max(W, H)), 0.5)
      let w = max(1, Int(ceil(Double(W) * q))), h = max(1, Int(ceil(Double(H) * q)))
      let space = CGColorSpace(name: CGColorSpace.sRGB)!, info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
      guard let seedCtx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info),
            let rayCtx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info) else { return }
      seedCtx.translateBy(x: 0, y: CGFloat(h)); seedCtx.scaleBy(x: q, y: -q)
      seedCtx.setShadow(offset: .zero, blur: 0.025 * size * q, color: light)
      letters(light, in: seedCtx)
      guard let seed = seedCtx.makeImage() else { return }
      // the far half of the streaks from the letters softened more, so they end in light, not the letters' shapes
      seedCtx.clear(CGRect(x: 0, y: 0, width: Double(w) / q, height: Double(h) / q))
      seedCtx.setShadow(offset: .zero, blur: 0.1 * size * q, color: light)
      letters(light, in: seedCtx)
      guard let soft = seedCtx.makeImage() else { return }
      // furthest first, so the nearer (brighter) copies lie over the far ones; the middle is the picture's (its margins
      // are the same all round the lines)
      let n = max(16, min(96, Int(reach * Double(max(w, h)) / 2 / 2)))
      let each = min(1, 10 / Double(n))
      rayCtx.interpolationQuality = .low
      for k in stride(from: n, through: 1, by: -1) {
        let f = Double(k) / Double(n), s = 1 + reach * f
        rayCtx.setAlpha(min(1, each * pow(1 - f, 2.2)))
        rayCtx.draw(f > 0.45 ? soft : seed, in: CGRect(x: Double(w) * (1 - s) / 2, y: Double(h) * (1 - s) / 2, width: Double(w) * s, height: Double(h) * s))
      }
      guard let streaks = rayCtx.makeImage() else { return }
      ctx.saveGState()
      ctx.concatenate(ctx.ctm.inverted())
      ctx.interpolationQuality = .high
      ctx.draw(streaks, in: CGRect(x: 0, y: 0, width: Double(w) / q, height: Double(h) / q))      // (the layer is rounded up: laid at its own scale)
      ctx.restoreGState()
    }
    /// Everything drawn so far taken away (a pass that starts here).
    func wipe() {
      ctx.saveGState(); ctx.concatenate(ctx.ctm.inverted()); ctx.clear(CGRect(x: 0, y: 0, width: W, height: H)); ctx.restoreGState()
    }
    // See-through letters: what's drawn under the fill inside the letters taken out (`whole`: all of it where they're
    // faded, so the shadow's, the glow's and the outlines' copies of the letters never show through; otherwise the fill's
    // own layer thinned to its share, the text's times each word's). Round the letters everything stays; the boxes behind
    // them are under a layer of their own (`layered`) and aren't touched.
    func knock(whole: Bool) {
      ctx.saveGState(); ctx.setBlendMode(.destinationOut)
      if !wordsFaded {
        ctx.setAlpha(whole ? 1 : 1 - fillShown)
        letters(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
      } else if var knocked = type {
        func share(_ f: Double?) -> Double { whole ? (fillShown < 1 || (f ?? 1) < 1 ? 1 : 0) : 1 - fillShown * (f ?? 1) }
        knocked.runs = knocked.runs?.map { r in var r = r; r.color = "#000000"; r.fillOpacity = share(r.fillOpacity); return r }
        for (i, w) in words.enumerated() {
          let line = CTLineCreateWithAttributedString(TypeSetter.line(w, index: i, base: font, size: size, spacing: kern, type: knocked,
                                                                      ink: CGColor(red: 0, green: 0, blue: 0, alpha: share(nil))))
          ctx.saveGState(); ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1); ctx.setTextDrawingMode(.fill)
          put(i, line, in: ctx)
          ctx.restoreGState()
          // (its underlines, each at its own words' share)
          if shape.curve == nil {
            let o = origin(i)
            for u in TypeSetter.underlines(lines[i], words[i], index: i, type: type) {
              ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: share(u.fade)))
              ctx.fill(CGRect(x: o.x + u.x0, y: o.y + 0.1 * size * u.size, width: u.x1 - u.x0, height: max(1, 0.06 * size * u.size)))
            }
          }
        }
      }
      ctx.restoreGState()
    }
    if pass == .underGlow {
      if faded { knock(whole: true) }
      if layered { ctx.endTransparencyLayer() }
      return ctx.makeImage().map { ($0, margin) }
    }
    if pass != .all { wipe() }
    // The glow: a soft light the letters' colour (or its own) all round them; rayed (`glowStyle` "rays"), streaks of it
    // fanning out from the text's middle round a tighter halo
    if pass != .overGlow, let g = look.glow, g > 0 {
      let light = look.glowColor.flatMap(color(hex:)) ?? fill
      ctx.saveGState()
      if look.glowStyle == Cover.Look.glowRays {
        rays(light, reach: Cover.Look.rayReach(g))
        // a dense band of the colour hugging the letters, then the halo round it
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 0.08 * size, color: light)
        letters(light); letters(light); letters(light)
        ctx.restoreGState()
        ctx.setShadow(offset: .zero, blur: min(g, 0.5) * size * 0.5, color: light)
      } else {
        ctx.setShadow(offset: .zero, blur: g * size, color: light)
      }
      letters(light)
      letters(light)
      ctx.restoreGState()
    }
    if pass == .glow { if faded { knock(whole: true) }; return ctx.makeImage().map { ($0, margin) } }
    if pass == .overGlow { wipe() } else {
      if faded { knock(whole: true) }
      if layered { ctx.endTransparencyLayer() }
    }
    // the outlines, outer first: the ones round the first two, then those. Round see-through letters (a fill that's
    // partly or wholly clear) they're rings: the letters are taken out of them, so what's behind shows through the fill
    let clearFill = look.gradient == nil && fill.alpha < 1
    let hollow = (clearFill || faded) && outlines > 0
    if hollow { ctx.saveGState(); ctx.beginTransparencyLayer(auxiliaryInfo: nil) }
    var ringReach: Double = (look.outline ?? 0) + (look.outline2 ?? 0) + ringed
    for ring in rings.reversed() {
      let ringGradient = gradientOf(ring.gradient, ring.stops) ?? (ring.picture != nil ? gradientOf([ring.color, ring.color], nil) : nil)
      if ring.width > 0, let g = ringGradient {
        let reach = ringReach * size
        paintGradient(g, angle: ring.angle ?? 180, each: ring.each == "letter", dx: 0, dy: 0, reach: reach, blur: 0, picture: ring.picture, cycle: cycleOf(ring.each, ring.gradient)) { letters(CGColor(gray: 1, alpha: 1), outline: reach, in: $0) }
      } else if ring.width > 0, let c = color(hex: ring.color) { letters(c, outline: ringReach * size) }
      ringReach -= ring.width
    }
    if let w2 = look.outline2, w2 > 0, let c2 = look.outline2Color.flatMap(color(hex:)) {
      letters(c2, outline: ((look.outline ?? 0) + w2) * size)
    }
    if let w = look.outline, w > 0, let c = look.outlineColor.flatMap(color(hex:)) {
      letters(c, outline: w * size)
    }
    if hollow {
      // (a clear fill colour: out of all the letters; a faded fill: out of the faded ones only, so a word left as it
      // was keeps its outline under its fill, no seam)
      if clearFill { ctx.setBlendMode(.destinationOut); letters(CGColor(red: 0, green: 0, blue: 0, alpha: 1)) } else { knock(whole: true) }
      ctx.endTransparencyLayer(); ctx.restoreGState()
    }
    // the fill: a colour, or a gradient through the letters (or through each letter), then a picture over it; faded
    // together by the fill's opacity
    // (a faded fill: drawn whole in a layer of its own, then thinned to its share, the text's times each word's)
    if faded { ctx.beginTransparencyLayer(auxiliaryInfo: nil) }
    let textured = look.texture.flatMap { TextTextures.image($0) }
    let inner: [Cover.Look.Shade] = look.innerShadows ?? []
    let mask = (look.gradient?.count ?? 0) >= 2 || textured != nil || !inner.isEmpty ? letterMask() : nil
    if let gradient = gradientOf(look.gradient, look.gradientStops) {
      guard let mask else { return nil }
      inLetters(mask) {
        let fillCycle = cycleOf(look.gradientEach, look.gradient)
        let shapes = (look.gradientEach == "letter" || fillCycle != nil) && shape.curve == nil ? letterShapes() : []
        if shapes.isEmpty {
          // across the lines' own box: the margins round them for outlines, shadow and glow don't stretch it
          let x0 = lines.indices.map { origin($0).x }.min() ?? 0, x1 = lines.indices.map { origin($0).x + widths[$0] }.max() ?? 0
          sweep(gradient, look.angle ?? 180, across: CGRect(x: x0, y: margin, width: x1 - x0, height: shape.height))
        } else {
          // each letter's own, inside its outline (a thick letter's bold is drawn round the same outline)
          for letter in shapes {
            ctx.saveGState()
            ctx.addPath(letter.path)
            if thickened { ctx.setLineWidth(0.03 * size); ctx.replacePathWithStrokedPath(); ctx.addPath(letter.path) }
            ctx.clip()
            if let fillCycle {
              ctx.setFillColor(fillCycle[letter.index % fillCycle.count])
              ctx.fill(letter.box.insetBy(dx: -0.05 * size, dy: -0.05 * size))
            } else {
              sweep(gradient, look.angle ?? 180, across: letter.box)
            }
            ctx.restoreGState()
          }
        }
      }
    } else if var type, type.runs?.contains(where: { $0.color != nil }) == true {
      // (at full strength: a faded word is thinned with the whole fill, after it)
      type.runs = type.runs?.map { r in var r = r; r.fillOpacity = nil; return r }
      // words in their own colours: the letters given their colours rather than the context's
      for (i, w) in words.enumerated() {
        let own = CTLineCreateWithAttributedString(TypeSetter.line(w, index: i, base: font, size: size, spacing: kern, type: type, ink: fill))
        ctx.saveGState()
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.setTextDrawingMode(.fill)
        put(i, own, in: ctx)
        underline(i, own: true)
        ctx.restoreGState()
      }
    } else {
      letters(fill)
    }
    // the picture inside the letters: its tile every `textureScale` em from the picture's top left, the right way up, or
    // fitted to each letter
    if let name = look.texture, textured != nil, let mask {
      inLetters(mask) {
        lay(Cover.Look.Picture(texture: name, scale: look.textureScale ?? (look.textureEach == "letter" ? 1 : 3), opacity: look.textureOpacity,
                               blend: look.textureBlend, each: look.textureEach, every: look.textureEvery), in: ctx)
      }
    }
    // the shadows inside the letters, the bottom one first: a copy of the letters moved, over the fill, kept inside them
    if let mask {
      for s in inner.reversed() {
        let blur = (s.blur ?? 0) * size
        if let g = gradientOf(s.gradient, s.stops) ?? (s.picture != nil ? gradientOf([s.color, s.color], nil) : nil) {
          let spread = (s.spread ?? 0) * size
          inLetters(mask) {
            paintGradient(g, angle: s.angle ?? 180, each: s.each == "letter", dx: s.x * size, dy: s.y * size, reach: spread, blur: blur, picture: s.picture, cycle: cycleOf(s.each, s.gradient)) { m in
              m.translateBy(x: s.x * size, y: s.y * size)
              letters(CGColor(gray: 1, alpha: 1), outline: spread, in: m)
            }
          }
          continue
        }
        guard let shade = color(hex: s.color), shade.alpha > 0, let solid = shade.copy(alpha: 1) else { continue }
        inLetters(mask) {
          if blur > 0 {
            // a soft one: the moved letters as a mask, blurred (a Gaussian of half the blur), in its colour
            guard let moved = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                        bitmapInfo: CGImageAlphaInfo.none.rawValue), let data = moved.data else { return }
            moved.translateBy(x: s.x * size, y: CGFloat(H) - s.y * size); moved.scaleBy(x: 1, y: -1)
            moved.setLineJoin(.round)
            letters(CGColor(gray: 1, alpha: 1), outline: (s.spread ?? 0) * size, in: moved)
            SoftMask.blur(data.bindMemory(to: UInt8.self, capacity: moved.bytesPerRow * H), width: W, height: H, rowBytes: moved.bytesPerRow, sigma: blur / 2)
            guard let soft = moved.makeImage() else { return }
            ctx.translateBy(x: 0, y: CGFloat(H)); ctx.scaleBy(x: 1, y: -1)
            ctx.clip(to: CGRect(x: 0, y: 0, width: W, height: H), mask: soft)
            ctx.translateBy(x: 0, y: CGFloat(H)); ctx.scaleBy(x: 1, y: -1)
            ctx.setFillColor(shade)
            ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
          } else {
            ctx.setAlpha(shade.alpha)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            ctx.translateBy(x: s.x * size, y: s.y * size)
            letters(solid, outline: (s.spread ?? 0) * size)
            ctx.endTransparencyLayer()
          }
        }
      }
    }
    // stitches: a dashed line inside each letter, `inset` in from its edge (the outline stroked in dashes as wide as
    // twice the inset and the width, kept inside the letter, less the same outline stroked plain at twice the inset
    // less the width: what's left is the band along the inset, cut into dashes along the outline)
    // (not on curved text: the letters' outlines are laid on straight lines)
    if let st = look.stitch, st.dash.count >= 2, shape.curve == nil, let ink = color(hex: st.color), ink.alpha > 0 {
      let shapes = letterShapes(asDrawn: true)
      if !shapes.isEmpty {
        let all = CGMutablePath()
        for letter in shapes { all.addPath(letter.path) }
        let outer = (2 * st.inset + st.width) * size, inner = (2 * st.inset - st.width) * size
        ctx.saveGState()
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.addPath(all); ctx.clip()
        ctx.setLineJoin(.round); ctx.setLineCap(.butt)
        ctx.setStrokeColor(ink); ctx.setLineWidth(outer)
        ctx.setLineDash(phase: 0, lengths: [st.dash[0] * size, st.dash[1] * size])
        for letter in shapes { ctx.addPath(letter.path); ctx.strokePath() }
        if inner > 0 {
          ctx.setLineDash(phase: 0, lengths: [])
          ctx.setBlendMode(.clear); ctx.setLineWidth(inner)
          for letter in shapes { ctx.addPath(letter.path); ctx.strokePath() }
        }
        ctx.endTransparencyLayer()
        ctx.restoreGState()
      }
    }
    if faded { knock(whole: false); ctx.endTransparencyLayer() }
    // decorations drawn over the letters (a stamped shadow that's `over`), the first listed on top
    if pass == .all || pass == .overGlow {
      for s in (look.shadows ?? []).reversed() where s.stamped && s.over == true { stamp(s) }
    }
    // sparkles: small four-point stars round the letters, always in the same places for the same words
    if let n = look.sparkle, n > 0, let star = (look.sparkleColor ?? "#ffffff").flatMap(color(hex:)) {
      var seed = l.lines.joined().unicodeScalars.reduce(UInt64(7)) { $0 &* 31 &+ UInt64($1.value) }   // the same places in the preview and the export
      func next() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 33) / Double(1 << 31) }
      ctx.setFillColor(star)
      for _ in 0..<min(n, 40) {
        let p = CGPoint(x: margin * 0.4 + next() * (Double(W) - margin * 0.8), y: margin * 0.4 + next() * (Double(H) - margin * 0.8))
        let r = size * (0.05 + next() * 0.09)
        let o = CGMutablePath()
        for i in 0..<8 { let t = Double(i) / 8 * 2 * .pi, far = i % 2 == 0 ? r : r * 0.28; let q = CGPoint(x: p.x + cos(t) * far, y: p.y + sin(t) * far); i == 0 ? o.move(to: q) : o.addLine(to: q) }
        o.closeSubpath(); ctx.addPath(o); ctx.fillPath()
      }
    }
    guard let image = ctx.makeImage() else { return nil }
    return (image, margin)
  }

  /// The lines' widths and height at `size` in `look`, as `draw` sets them, without drawing them.
  /// With `type`, the line box is the lines' average (a bigger word makes its line taller), so lines × it is their height.
  public static func measure(_ lines: [String], font name: String?, size: Double, look: Cover.Look, type: EditDocument.Typography? = nil) -> (widths: [Double], lineBox: Double) {
    let (font, attrs, cased) = setting(name, size: size, look: look.bounded)
    if let type = type.map(\.bounded), !type.isEmpty {
      let kern = ((look.bounded.spacing ?? 0) + type.letterEm) * size
      let made = lines.enumerated().map { CTLineCreateWithAttributedString(TypeSetter.line(cased($1), index: $0, base: font, size: size, spacing: kern, type: type, ink: nil)) }
      let shape = Shape(made, ascent: CTFontGetAscent(font), descent: CTFontGetDescent(font), lineBox: (CTFontGetAscent(font) + CTFontGetDescent(font)) * 1.08, size: size, type: type)
      return (shape.widths, shape.height / Double(max(1, lines.count)))
    }
    let widths: [Double] = lines.map {
      CTLineGetTypographicBounds(CTLineCreateWithAttributedString(NSAttributedString(string: cased($0), attributes: attrs)), nil, nil, nil)
    }
    return (widths, (CTFontGetAscent(font) + CTFontGetDescent(font)) * 1.08)
  }

  /// Each line's letter edges from its start: its first is 0, its last the line's width, one more than it has letters.
  public static func letterEdges(_ lines: [String], font name: String?, size: Double, look: Cover.Look, type: EditDocument.Typography? = nil) -> [[Double]] {
    let (font, attrs, cased) = setting(name, size: size, look: look.bounded)
    let type = type.map(\.bounded).flatMap { $0.isEmpty ? nil : $0 }, kern = ((look.bounded.spacing ?? 0) + (type?.letterEm ?? 0)) * size
    return lines.enumerated().map { n, raw in
      let word = cased(raw)
      let line = type == nil ? CTLineCreateWithAttributedString(NSAttributedString(string: word, attributes: attrs))
        : CTLineCreateWithAttributedString(TypeSetter.line(word, index: n, base: font, size: size, spacing: kern, type: type, ink: nil))
      var edges: [Double] = [], i = word.startIndex
      while true {
        edges.append(Double(CTLineGetOffsetForStringIndex(line, word.utf16.distance(from: word.startIndex, to: i), nil)))
        if i == word.endIndex { return edges }
        i = word.index(after: i)
      }
    }
  }

  /// The font, attributes and letter case words are measured in.
  private static func setting(_ name: String?, size: Double, look: Cover.Look) -> (CTFont, [NSAttributedString.Key: Any], (String) -> String) {
    var font = Graphics.textFont(name, size)
    if let slant = look.slant, slant != 0 {
      var lean = CGAffineTransform(a: 1, b: 0, c: CGFloat(tan(slant * .pi / 180)), d: 1, tx: 0, ty: 0)
      font = CTFontCreateCopyWithAttributes(font, size, &lean, nil)
    }
    let attrs: [NSAttributedString.Key: Any] = [.init(kCTFontAttributeName as String): font, .init(kCTKernAttributeName as String): (look.spacing ?? 0) * size]
    let letterCase = look.letterCase
    return (font, attrs, { s in letterCase == "upper" ? s.uppercased() : letterCase == "lower" ? s.lowercased() : s })
  }

  /// Where a text's lines go: each line's width, its top and baseline below the first's top, how far its letters start in
  /// from its box's left (a curved line's box is wider than its letters), and the middle of its letters from their start.
  struct Shape {
    var widths: [Double] = [], tops: [Double] = [], baselines: [Double] = [], lead: [Double] = [], mids: [Double] = []
    var height = 0.0
    var curve: Double?
    init(_ lines: [CTLine], ascent: Double, descent: Double, lineBox: Double, size: Double, type: EditDocument.Typography?) {
      curve = type?.curve.flatMap { $0 == 0 ? nil : $0 }
      let gap = (type?.lineEm ?? 0) * size
      var y = 0.0
      for (i, line) in lines.enumerated() {
        let w = CTLineGetTypographicBounds(line, nil, nil, nil)
        let m = type == nil ? (ascent: ascent, descent: descent) : TypeSetter.metrics(line)
        let a = max(ascent, m.ascent), d = max(descent, m.descent), box = max(lineBox, (a + d) * 1.08)
        if let bend = curve {
          let r = TypeSetter.curvedBox(width: w, degrees: bend, ascent: a, descent: d)
          widths.append(r.width); lead.append(-r.minX - w / 2); mids.append(w / 2)
          tops.append(y); baselines.append(-r.minY + (box - (a + d)) / 2)
          y += r.height + (box - (a + d)) + (i < lines.count - 1 ? gap : 0)
        } else {
          widths.append(w); lead.append(0); mids.append(w / 2)
          tops.append(y); baselines.append((box - a - d) / 2 + a)
          y += box + (i < lines.count - 1 ? gap : 0)
        }
      }
      height = max(0, y)
    }
  }

  /// "#rrggbb", or "#rrggbbaa" with how see-through it is (a soft shadow), as a colour; nil when it isn't one.
  public static func color(hex: String) -> CGColor? {
    guard hex.count == 9, hex.hasPrefix("#"), let v = UInt32(hex.dropFirst(), radix: 16) else { return Graphics.color(hex: hex) }
    return CGColor(red: Double(v >> 24 & 0xFF) / 255, green: Double(v >> 16 & 0xFF) / 255, blue: Double(v >> 8 & 0xFF) / 255,
                   alpha: Double(v & 0xFF) / 255)
  }
}

extension Cover.Look {
  /// How many `shadows` a look draws.
  public static let mostShadows = 40
  /// How many more outlines a look draws round its first two, and a shadow round what it casts.
  public static let mostOutlines = 6
  /// The look with every size kept to what a cover can use (an AI's look can carry anything, a shadow's blur of 1e308 or
  /// a negative padding): widths and the box's corners 0–2, the shadow's offsets −2–2 and its blur 0–2, the box's room
  /// 0–2 a side, spacing −1–2, slant −45–45°, haze 0–2, a 3D side 0–1, up to 60 sparkles, up to 40 more shadows (each as
  /// the shadow is, grown by up to 2, a stamp 0.05–3) and 6 more outlines (each 0–2 wide), a shadow’s own the same; a number that isn’t one counts as none.
  var bounded: Cover.Look {
    func clamp(_ v: Double?, _ lo: Double, _ hi: Double) -> Double? { v.flatMap { $0.isFinite ? Swift.min(hi, Swift.max(lo, $0)) : nil } }
    var b = self
    b.outline = clamp(outline, 0, 2); b.outline2 = clamp(outline2, 0, 2); b.glow = clamp(glow, 0, 2); b.boxRadius = clamp(boxRadius, 0, 2)
    b.shadow = shadow.map { s in s.enumerated().map { i, v in (i < 2 ? clamp(v, -2, 2) : clamp(v, 0, 2)) ?? 0 } }
    b.boxPad = boxPad.map { p in p.map { clamp($0, 0, 2) ?? 0 } }
    b.boxColors = boxColors.map { Array($0.prefix(8)) }
    b.spacing = clamp(spacing, -1, 2); b.slant = clamp(slant, -45, 45); b.angle = clamp(angle, -100_000, 100_000)
    b.haze = clamp(haze, 0, 2); b.depth = clamp(depth, 0, 1); b.sparkle = sparkle.map { Swift.min(60, Swift.max(0, $0)) }
    b.stitch = stitch.flatMap { st in
      guard st.dash.count >= 2, let w = clamp(st.width, 0.002, 0.2), let i = clamp(st.inset, 0, 0.5),
            let on = clamp(st.dash[0], 0.005, 1), let off = clamp(st.dash[1], 0.005, 1) else { return nil }
      return Cover.Look.Stitch(color: st.color, width: w, inset: i, dash: [on, off])
    }
    func stops(_ v: [Double]?) -> [Double]? { v.map { $0.prefix(8).map { clamp($0, 0, 1) ?? 0 } } }
    func colours(_ v: [String]?) -> [String]? { v.map { Array($0.prefix(8)) } }
    /// (every so-manyth letter: 2–8, or none)
    func turns(_ n: Cover.Look.Count?) -> Cover.Look.Count? { n.flatMap { (2...8).contains($0.value) ? $0 : nil } }
    func pictured(_ p: Cover.Look.Picture?) -> Cover.Look.Picture? {
      p.map { Cover.Look.Picture(texture: $0.texture, scale: clamp($0.scale, 0.1, 20), opacity: clamp($0.opacity, 0, 1), blend: $0.blend, each: $0.each, every: turns($0.every), fit: $0.fit == "keep" ? "keep" : nil) }
    }
    func kept(_ rings: [Cover.Look.Ring]?) -> [Cover.Look.Ring]? { rings.map { $0.prefix(Cover.Look.mostOutlines).map {
      Cover.Look.Ring(width: clamp($0.width, 0, 2) ?? 0, color: $0.color, gradient: colours($0.gradient), stops: stops($0.stops), angle: clamp($0.angle, -100_000, 100_000), each: $0.each,
                      picture: pictured($0.picture), blur: clamp($0.blur, 0, 2))
    } } }
    b.shadows = shadows.map { list in list.prefix(Cover.Look.mostShadows).map { s in
      Cover.Look.Shade(x: clamp(s.x, -2, 2) ?? 0, y: clamp(s.y, -2, 2) ?? 0, blur: clamp(s.blur, 0, 2), spread: clamp(s.spread, 0, 2), color: s.color, outlines: kept(s.outlines),
                       gradient: colours(s.gradient), stops: stops(s.stops), angle: clamp(s.angle, -100_000, 100_000), each: s.each,
                       extrude: s.extrude.map { $0.prefix(2).map { clamp($0, -2, 2) ?? 0 } }, picture: pictured(s.picture), stamp: clamp(s.stamp, 0.05, 3), over: s.over)
    } }
    b.outlines = kept(outlines)
    b.innerShadows = innerShadows.map { list in list.prefix(Cover.Look.mostShadows).map { s in
      Cover.Look.Shade(x: clamp(s.x, -2, 2) ?? 0, y: clamp(s.y, -2, 2) ?? 0, blur: clamp(s.blur, 0, 2), spread: clamp(s.spread, -2, 2), color: s.color,
                       gradient: colours(s.gradient), stops: stops(s.stops), angle: clamp(s.angle, -100_000, 100_000), each: s.each, picture: pictured(s.picture))
    } }
    b.textureScale = clamp(textureScale, 0.1, 20); b.textureOpacity = clamp(textureOpacity, 0, 1); b.textureEvery = turns(textureEvery)
    b.gradientStops = stops(gradientStops)
    b.boxPicture = pictured(boxPicture)
    b.move = move?.boundedMove
    b.boxJitter = clamp(boxJitter, 0, 0.3)
    b.fillOpacity = clamp(fillOpacity, 0, 1)
    b.fx = fx.flatMap { TextAnimationEffects.lookEffects.contains($0) ? $0 : nil }
    return b
  }
}

private extension Array {
  subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

/// A mask softened: a Gaussian blur of an 8-bit picture, in place.
enum SoftMask {
  static func blur(_ px: UnsafeMutablePointer<UInt8>, width w: Int, height h: Int, rowBytes: Int, sigma: Double) {
    guard sigma >= 0.2, w > 0, h > 0 else { return }
    var a = [Float](repeating: 0, count: w * h), b = [Float](repeating: 0, count: w * h)
    for y in 0..<h { for x in 0..<w { a[y * w + x] = Float(px[y * rowBytes + x]) } }
    if sigma < 2.5 {
      // a narrow one: the bell itself, three sigmas either way
      let r = Int(ceil(sigma * 3))
      var k = (-r...r).map { Float(exp(-Double($0 * $0) / (2 * sigma * sigma))) }
      let sum = k.reduce(0, +); k = k.map { $0 / sum }
      for y in 0..<h { for x in 0..<w { var t: Float = 0; for n in max(-r, -x)...min(r, w - 1 - x) { t += k[n + r] * a[y * w + x + n] }; b[y * w + x] = t } }
      for y in 0..<h { for x in 0..<w { var t: Float = 0; for n in max(-r, -y)...min(r, h - 1 - y) { t += k[n + r] * b[(y + n) * w + x] }; a[y * w + x] = t } }
    } else {
      // a wide one: three box blurs make the bell (their widths picked to give its sigma), each a running sum
      let ideal = (12 * sigma * sigma / 3 + 1).squareRoot()
      var low = Int(ideal.rounded(.down)); if low % 2 == 0 { low -= 1 }
      let lows = Int(((12 * sigma * sigma - Double(3 * low * low + 12 * low + 9)) / Double(-4 * low - 4)).rounded())
      for pass in 0..<3 {
        let r = ((pass < lows ? low : low + 2) - 1) / 2, n = Float(2 * r + 1)
        for y in 0..<h {
          var t: Float = 0
          for x in 0..<min(r, w) { t += a[y * w + x] }
          for x in 0..<w {
            if x + r < w { t += a[y * w + x + r] }
            if x - r - 1 >= 0 { t -= a[y * w + x - r - 1] }
            b[y * w + x] = t / n
          }
        }
        for x in 0..<w {
          var t: Float = 0
          for y in 0..<min(r, h) { t += b[y * w + x] }
          for y in 0..<h {
            if y + r < h { t += b[(y + r) * w + x] }
            if y - r - 1 >= 0 { t -= b[(y - r - 1) * w + x] }
            a[y * w + x] = t / n
          }
        }
      }
    }
    for y in 0..<h { for x in 0..<w { px[y * rowBytes + x] = UInt8(max(0, min(255, a[y * w + x].rounded()))) } }
  }
}

/// The pictures a look can lay inside its letters (Resources/TextTextures, `Cover.Look.texture`), by name.
public enum TextTextures {
  nonisolated(unsafe) private static var cache: [String: CGImage] = [:]
  private static let lock = NSLock()

  /// The tile called `name`, nil when there's none.
  public static func image(_ name: String) -> CGImage? {
    guard name.range(of: "^[a-z0-9-]{1,40}$", options: .regularExpression) != nil else { return nil }
    lock.lock(); defer { lock.unlock() }
    if let made = cache[name] { return made }
    if let ext = CoreExtensions.textTexture(name) {
      cache[name] = ext
      return ext
    }
    // a picture with see-through parts (a stencil of shapes) is a PNG, the rest JPEG
    guard let url = Bundle.module.url(forResource: name, withExtension: "png", subdirectory: "TextTextures")
            ?? Bundle.module.url(forResource: name, withExtension: "jpg", subdirectory: "TextTextures"),
          let source = CGImageSourceCreateWithURL(url as CFURL, nil), let made = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
    cache[name] = made
    return made
  }
}
