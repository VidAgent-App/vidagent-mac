// Graphics layer: label text blocks and label highlights (gold oval draw-on, yellow marker sweep). A label is white
// per-line boxes, blurred and alpha-thresholded so neighbouring lines of one size melt into one rounded shape, with the
// words drawn on top.
import Foundation
import CoreGraphics
import CoreText
import CoreImage

public enum Graphics {
  private nonisolated(unsafe) static var registered = false

  /// Schibsted Grotesk Bold (OFL, bundled), weight 700 on the variable font.
  static func font(_ size: Double) -> CTFont {
    if !registered, let url = Bundle.module.url(forResource: "SchibstedGrotesk", withExtension: "ttf") {
      CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
      registered = true
    }
    let wght = 0x77676874   // 'wght'
    let desc = CTFontDescriptorCreateWithAttributes([
      kCTFontNameAttribute: "SchibstedGrotesk-Regular",
      kCTFontVariationAttribute: [wght: 700],
    ] as CFDictionary)
    let f = CTFontCreateWithFontDescriptor(desc, size, nil)
    if (CTFontCopyFamilyName(f) as String).contains("Schibsted") { return f }
    return CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
  }

  /// The bundled Schibsted Grotesk file (OFL), also served to graphics pages as va://font/SchibstedGrotesk.ttf.
  public static var fontURL: URL? { Bundle.module.url(forResource: "SchibstedGrotesk", withExtension: "ttf") }

  public struct Raster {
    public let image: CGImage
    public let origin: CGPoint                     // top-left in the frame
    /// The picture's pixels to a frame pixel: 1, or under 1 for a text drawn only where it's on screen whose window was
    /// too big to draw at full size (`textBlock`'s `window`, `largestWindow`): shown enlarged by 1 / scale.
    public var scale: Double = 1
  }

  /// The looks text can have (EditDocument.TextBlock.style, the timeline's Text › Style): the label (the
  /// default), the words alone, the words outlined, the words with a drop shadow.
  public enum TextStyle: String, CaseIterable, Sendable { case label, plain, outline, shadow }

  /// The fonts text can be set in (TextBlock.font), all bundled in the package so the export draws what the preview
  /// shows: the name kept in the edit, its file under Resources, and the weight drawn on a variable one.
  public static let textFonts: [(name: String, file: String, weight: Double?)] = [
    ("Schibsted Grotesk", "SchibstedGrotesk", 700), ("Inter", "Fonts/Inter", 800),
    ("Montserrat", "Fonts/Montserrat", 800), ("Anton", "Fonts/Anton-Regular", nil),
    ("Archivo Black", "Fonts/ArchivoBlack-Regular", nil), ("Playfair Display", "Fonts/PlayfairDisplay", 700),
    ("Instrument Serif", "Fonts/InstrumentSerif-Italic", nil), ("Permanent Marker", "Fonts/PermanentMarker-Regular", nil),
    ("Space Mono", "Fonts/SpaceMono-Bold", nil),
  ]

  /// The fonts beyond the bundled ones (the Google fonts the app downloads): a family's files on the device for the
  /// face text uses, the Latin one first and the other scripts after, and its weight for a variable file; nil when
  /// it isn't one of them or its files aren't here yet. The app sets it.
  nonisolated(unsafe) public static var extraFont: (@Sendable (_ family: String) -> (files: [URL], weight: Double?)?)?

  /// Text's font `name` (textFonts, or one of `extraFont`'s) at `size`: Schibsted Grotesk Bold for none, or one that
  /// isn't on the device.
  /// Whether a text font is here to draw: one of the app's, or one downloaded or the person's own (`extraFont`).
  public static func hasTextFont(_ name: String) -> Bool { textFonts.contains { $0.name == name } || extraFont?(name) != nil }

  public static func textFont(_ name: String?, _ size: Double) -> CTFont {
    guard let name else { return font(size) }
    guard let entry = textFonts.dropFirst().first(where: { $0.name == name }) else { return downloaded(name, size) ?? font(size) }
    let path = entry.file as NSString
    guard let url = Bundle.module.url(forResource: path.lastPathComponent, withExtension: "ttf", subdirectory: path.deletingLastPathComponent),
          let d = (CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor])?.first else { return font(size) }
    let f = CTFontCreateWithFontDescriptor(d, size, nil)
    guard let weight = entry.weight else { return f }
    let wght = 0x77676874   // 'wght'
    return CTFontCreateCopyWithAttributes(f, size, nil, CTFontDescriptorCreateWithAttributes([kCTFontVariationAttribute: [wght: weight]] as CFDictionary))
  }

  /// Which file a font of the person's own is now (Text › Fonts › My fonts: its size and when it was written; nil for
  /// any other font). The app sets it (MyFonts.stamp).
  nonisolated(unsafe) public static var ownFontStamp: (@Sendable (_ name: String) -> String?)?
  /// `ownFontStamp` for a text's font, for what keeps a text's picture (a saved video's chunks, the preview's pictures):
  /// one of theirs replaced under the same name, or removed, draws anew. Nil for every other font, so a bundled or
  /// downloaded one keeps the keys it had.
  public static func fontRevision(_ name: String?) -> String? {
    guard let name, !name.isEmpty else { return nil }
    return ownFontStamp?(name)
  }

  /// What the preview keeps a text's picture by (Text's canvas, TimelineText): its words, size and look, and, for a font of the person's
  /// own, its file (`fontRevision`), so one replaced or removed shows at once rather than when the text next changes.
  public static func textPictureKey(_ b: EditDocument.TextBlock) -> String {
    [b.lines.joined(separator: "\n"), "\(b.size)", b.wrapSize.map { "\($0)" } ?? "", b.font ?? "", b.color ?? "", b.style ?? "", b.align ?? "", b.edge ?? "",
     b.look.map(described) ?? "", b.bubble ?? "", b.bubbleFlip == true ? "flip" : "",
     b.typography.map(described) ?? "", fontRevision(b.font) ?? "",
     (b.typography?.runs ?? []).compactMap { fontRevision($0.font) }.joined(separator: ",")].joined(separator: "|")
  }

  /// A look's or a typography's words for the key (`String(describing:)`), kept: making them is a walk of every field,
  /// paid otherwise for each text on every frame. The same look always has the same
  /// words, so they're kept by the look (a short list, most recent first: a look is Equatable, not Hashable) and by the
  /// typography.
  private static let describedLock = NSLock()
  nonisolated(unsafe) private static var describedLooks: [(look: Cover.Look, words: String)] = []
  nonisolated(unsafe) private static var describedTypography: [EditDocument.Typography: String] = [:]
  static func described(_ look: Cover.Look) -> String {
    describedLock.lock(); defer { describedLock.unlock() }
    if let i = describedLooks.firstIndex(where: { $0.look == look }) {
      if i > 0 { describedLooks.insert(describedLooks.remove(at: i), at: 0) }
      return describedLooks[0].words
    }
    let words = String(describing: look)
    describedLooks.insert((look, words), at: 0)
    if describedLooks.count > 96 { describedLooks.removeLast(describedLooks.count - 64) }
    return words
  }
  static func described(_ typography: EditDocument.Typography) -> String {
    describedLock.lock(); defer { describedLock.unlock() }
    if let words = describedTypography[typography] { return words }
    let words = String(describing: typography)
    if describedTypography.count > 256 { describedTypography.removeAll(keepingCapacity: true) }
    describedTypography[typography] = words
    return words
  }

  /// One of `extraFont`'s families: its first file, falling back to the others for what it doesn't cover.
  private static func downloaded(_ name: String, _ size: Double) -> CTFont? {
    guard let found = extraFont?(name), let first = found.files.first,
          let d = (CTFontManagerCreateFontDescriptorsFromURL(first as CFURL) as? [CTFontDescriptor])?.first else { return nil }
    var attrs: [CFString: Any] = [:]
    let rest = found.files.dropFirst().compactMap { (CTFontManagerCreateFontDescriptorsFromURL($0 as CFURL) as? [CTFontDescriptor])?.first }
    if !rest.isEmpty { attrs[kCTFontCascadeListAttribute] = rest }
    if let weight = found.weight { attrs[kCTFontVariationAttribute] = [0x77676874: weight] }   // 'wght'
    return CTFontCreateWithFontDescriptor(CTFontDescriptorCreateCopyWithAttributes(d, attrs as CFDictionary), size, nil)
  }

  /// A font file of the person's own: the name a text keeps for it (its PostScript name, which `extraFont` then finds
  /// the file by) and its family; nil when it isn't a font this device can draw (a broken file, not a font). A
  /// collection of several gives its first.
  public static func fontFileNames(at url: URL) -> (name: String, family: String)? {
    guard let d = (CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor])?.first else { return nil }
    let f = CTFontCreateWithFontDescriptor(d, 20, nil)
    let name = CTFontCopyPostScriptName(f) as String, family = CTFontCopyFamilyName(f) as String
    guard !name.isEmpty, CTFontGetGlyphCount(f) > 0 else { return nil }
    return (name, family.isEmpty ? name : family)
  }

  /// "#rrggbb" as a colour, nil when it isn't one.
  public static func color(hex: String?) -> CGColor? {
    guard let hex, hex.hasPrefix("#"), hex.count == 7, let v = UInt32(hex.dropFirst(), radix: 16) else { return nil }
    return CGColor(red: Double(v >> 16 & 0xFF) / 255, green: Double(v >> 8 & 0xFF) / 255, blue: Double(v & 0xFF) / 255, alpha: 1)
  }
  /// Whether dark words read better than white on `c`.
  public static func isLight(_ c: CGColor) -> Bool {
    let k = c.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?.components ?? [1, 1, 1]
    return 0.2126 * k[0] + 0.7152 * k[1] + 0.0722 * k[2] > 0.55
  }

  /// Each of a block's lines' width as textBlock sets it (the words alone, without a label's padding), in pixels.
  public static func lineWidths(_ b: EditDocument.TextBlock, scale: Double = 1) -> [Double] {
    let size = b.size * scale
    let attrs: [NSAttributedString.Key: Any] = [.init(kCTFontAttributeName as String): textFont(b.font, size),
                                               .init(kCTKernAttributeName as String): -0.01 * size]
    return b.lines.map { CTLineGetTypographicBounds(CTLineCreateWithAttributedString(NSAttributedString(string: $0, attributes: attrs)), nil, nil, nil) }
  }

  /// The block with its lines wrapped to the frame: a line wider than nine tenths of the frame, less what its look
  /// draws round the words (a label's padding, an outline, a box or a bubble), is broken at spaces, as many words to a
  /// line as fit; a word wider than that alone keeps a line of its own. A wrapped block grows about its middle, so a
  /// caption near the bottom stays in the frame. Lines that fit are left as they are (so a block fitted once is the
  /// same fitted again), and so is a block with styled runs (they're kept by line). In pixels at frame width `frameW`,
  /// the block's size times `scale`, as textBlock draws it. Kept: the same block at the same width and scale is
  /// measured once (every text is fitted on every frame, by several of the drawing's steps).
  public static func fitted(_ b: EditDocument.TextBlock, frameW: Int, scale: Double = 1) -> EditDocument.TextBlock {
    let size = b.size * scale
    guard size >= smallestDrawnText, b.typography?.runs?.isEmpty ?? true, b.lines.contains(where: { $0.contains(" ") }) else { return b }
    let key = textPictureKey(b) + "|\(b.top)|\(frameW)|\(scale)"
    fitLock.lock(); let kept = fits[key]; fitLock.unlock()
    if let kept { var c = b; c.lines = kept.lines; c.top = kept.top; return c }
    let made = fitting(b, frameW: frameW, scale: scale)
    fitLock.lock(); if fits.count >= 512 { fits.removeAll() }; fits[key] = (made.lines, made.top); fitLock.unlock()
    return made
  }
  /// The largest size (font px at the edit's size) whose lines are fitted to the frame: a text keyframed or zoomed past
  /// it keeps the lines it has there.
  public static let wrapsUpTo = 300.0
  /// The largest size (font px in the picture) a text's whole picture is drawn at; past it only the part on screen is
  /// drawn (`textBlock`'s `window`), so a title zoomed through a letter costs no more than one the frame's size.
  public static let wholeUpTo = 300.0
  /// The most pixels a text drawn only where it's on screen is drawn with (a 4K frame's window turned 45°, about 18 M,
  /// fits whole); a window bigger than that (a big text shown small: scaled down, or squashed through nothing by a flip) is drawn at a lower resolution
  /// and shown enlarged (`Raster.scale`), where it's small on screen anyway.
  public static let largestWindow = 20_000_000.0
  private static let fitLock = NSLock()
  nonisolated(unsafe) private static var fits: [String: (lines: [String], top: Double)] = [:]

  /// Whether `b` needs windowed drawing (past `wholeUpTo`, or scaled with `wrapSize` wider than the frame).
  public static func needsWindow(_ b: EditDocument.TextBlock, frameW: Int, scale: Double = 1) -> Bool {
    if b.size > wholeUpTo { return true }
    guard b.wrapSize != nil else { return false }
    let w = textBounds(b, frameW: frameW, scale: scale)
    return w.minX < 0 || w.maxX > Double(frameW)
  }

  private static func fitting(_ b: EditDocument.TextBlock, frameW: Int, scale: Double) -> EditDocument.TextBlock {
    // (past `wrapsUpTo` its lines break as they do there; when zoomed/pinched, `wrapSize` locks wrapping to its pre-zoom
    // font size so scaling never shatters a single-line title into stacked words)
    let wrapPx = b.wrapSize.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? b.size
    let real = b.size * scale, size = min(wrapPx, wrapsUpTo) * scale
    let rich = b.look != nil || b.bubble != nil || b.typeset
    let look = b.resolvedLook
    // what's drawn round the words, both sides, in sizes
    let rings = (look.outlines ?? []).reduce(0) { $0 + $1.width }
    let round: Double = rich
      ? 2 * ((look.outline ?? 0) + (look.outline2 ?? 0) + rings + (look.box == nil ? 0 : look.boxPad?.first ?? 0.22) + (b.bubble == nil ? 0 : 0.45))
      : { switch TextStyle(rawValue: b.style ?? "") ?? .label { case .label: return 0.68; case .outline: return 0.18; default: return 0 } }()
    let room = 0.9 * Double(frameW) - round * size
    guard room > size else { return b }
    func widths(_ lines: [String]) -> [Double] {
      if rich { return CoverText.measure(lines, font: b.font, size: size, look: look, type: b.typography).widths }
      var c = b; c.lines = lines; c.size = min(wrapPx, wrapsUpTo); return lineWidths(c, scale: scale)
    }
    guard (widths(b.lines).max() ?? 0) > room else { return b }
    var out: [String] = []
    for line in b.lines {
      var now = ""
      for word in line.components(separatedBy: " ") where !word.isEmpty || now.isEmpty {
        let tried = now.isEmpty ? word : now + " " + word
        if !now.isEmpty, (widths([tried]).first ?? 0) > room { out.append(now); now = word } else { now = tried }
      }
      out.append(now)
    }
    var c = b; c.lines = out
    // grown about its middle: up by half the lines it gained, each a line's box and the gap a Line spacing puts between
    // lines (CoverText.Shape)
    let lineBox = rich ? CoverText.measure(["Ag"], font: b.font, size: real, look: look, type: b.typography).lineBox + (b.typography?.lineEm ?? 0) * real : 1.32 * real
    c.top -= Double(out.count - b.lines.count) * lineBox / scale / 2
    return c
  }

  /// Where a block's words are in the frame, before its `x` and `rotate` (a label's padding counted): in pixels at
  /// frame width `frameW`. Its turn is about this rectangle's middle.
  public static func textBounds(_ b: EditDocument.TextBlock, frameW: Int, scale: Double = 1) -> CGRect {
    let b = fitted(b, frameW: frameW, scale: scale)
    // (a text scaled down to nothing on its keyframes: a point where its words would start, not a font's default size)
    if b.size * scale < smallestDrawnText { return CGRect(x: lineStart(b.align, width: 0, frame: Double(frameW), margin: 40 * scale, pad: 0), y: b.top * scale, width: 0, height: 0) }
    if b.look != nil || b.bubble != nil || b.typeset {  // a richer look or its own type: its own letters and spacing (CoverText)
      let look = b.resolvedLook
      let m = CoverText.measure(b.lines, font: b.font, size: b.size * scale, look: look, type: b.typography), widest = m.widths.max() ?? 0
      let x = lineStart(b.align, width: widest, frame: Double(frameW), margin: 40 * scale, pad: 0)
      return CGRect(x: x, y: b.top * scale, width: widest, height: Double(b.lines.count) * m.lineBox)
    }
    let size = b.size * scale, lineBox = 1.32 * size, margin = 40.0 * scale
    let label = (TextStyle(rawValue: b.style ?? "") ?? .label) == .label, padX = label ? 0.34 * size : 0
    let edges = lineWidths(b, scale: scale).map { w -> (Double, Double) in
      let x = lineStart(b.align, width: w, frame: Double(frameW), margin: margin, pad: 0.34 * size)
      return (x - padX, x + w + padX)
    }
    let minX = edges.map(\.0).min() ?? Double(frameW) / 2, maxX = edges.map(\.1).max() ?? Double(frameW) / 2
    return CGRect(x: minX, y: b.top * scale, width: maxX - minX, height: Double(b.lines.count) * lineBox)
  }

  /// What a type-on shows of a block with its first `letters` letters out: whole letters, a line after a line, a rectangle per
  /// line in frame pixels (y down), each with room for what's drawn past the letters (an outline, a shadow).
  public static func typedRects(_ b: EditDocument.TextBlock, frameW: Int, scale: Double = 1, letters: Int) -> [CGRect] {
    let b = fitted(b, frameW: frameW, scale: scale)
    let size = b.size * scale, room = size * 0.6
    // a curved text's letters aren't in a row: it shows whole once its first letter is out
    guard let (rows, words) = letterRows(b, frameW: frameW, scale: scale) else {
      return letters > 0 ? [textBounds(b, frameW: frameW, scale: scale).insetBy(dx: -room, dy: -room)] : []
    }
    var left = letters, out: [CGRect] = []
    for (i, r) in rows.enumerated() where left > 0 {
      let count = r.edges.count - 1, width = r.edges.last ?? 0
      let top = i == 0 ? words.minY - room : r.top
      let bottom = i == rows.count - 1 ? words.maxY + room : r.bottom
      let right = left >= count ? r.start + width + room : r.start + r.edges[left]
      out.append(CGRect(x: r.start - room, y: top, width: right - (r.start - room), height: bottom - top))
      left -= count
    }
    return out
  }

  /// A block's lines as they're drawn, for what's done letter by letter: where each line's letters start (frame pixels),
  /// each letter's edges from there (one more than its letters), and the line's band top to bottom; with the words'
  /// bounds. nil for a curved text, whose letters aren't in a row.
  static func letterRows(_ b: EditDocument.TextBlock, frameW: Int, scale: Double = 1) -> (rows: [LetterRow], words: CGRect)? {
    let b = fitted(b, frameW: frameW, scale: scale)
    guard (b.typography?.curve ?? 0) == 0 else { return nil }
    let size = b.size * scale, words = textBounds(b, frameW: frameW, scale: scale)
    // measured and placed as they're drawn: a plain text has its own tracking and margins
    let plain = b.look == nil && b.bubble == nil && !b.typeset
    var look = b.look ?? Cover.Look()
    if plain { look.spacing = -0.01 }
    let edges = CoverText.letterEdges(b.lines, font: b.font, size: size, look: plain ? look : b.resolvedLook, type: b.typography)
    let lineBox = words.height / Double(max(1, b.lines.count))
    var rows: [LetterRow] = []
    for (i, e) in edges.enumerated() {
      let width = e.last ?? 0
      let start: Double
      if plain { start = lineStart(b.align, width: width, frame: Double(frameW), margin: 40 * scale, pad: 0.34 * size) }
      else { start = b.align == "left" ? words.minX : b.align == "right" ? words.maxX - width : words.midX - width / 2 }
      let top = words.minY + lineBox * Double(i)
      rows.append(LetterRow(start: start, edges: e, top: top, bottom: top + lineBox))
    }
    return (rows, words)
  }
  struct LetterRow { let start: Double, edges: [Double], top: Double, bottom: Double }

  /// One letter of a text's picture (a letter-by-letter animation), in the picture's pixels (y down): the piece of the
  /// picture it carries, and the letter itself (what it turns and grows about, and what's shown when another letter
  /// stands in for it).
  public struct LetterCell: Equatable, Sendable {
    public let piece: CGRect, glyph: CGRect
  }

  /// A text's picture (`size` pixels, its top-left at `origin` in the frame, as textBlock drew it) cut into its letters, in
  /// the order of TextFrame.letters. The pieces tile the whole picture, so at rest they lay back into it exactly: a line's
  /// first and last letters reach the picture's sides, the first and last lines its top and bottom (a line with no letters
  /// goes with the one above). nil for a curved text, or one with no letters.
  public static func letterCells(_ b: EditDocument.TextBlock, frameW: Int, scale: Double = 1, origin: CGPoint, size: CGSize) -> [LetterCell]? {
    let b = fitted(b, frameW: frameW, scale: scale)
    guard let (rows, _) = letterRows(b, frameW: frameW, scale: scale) else { return nil }
    let lettered = rows.indices.filter { rows[$0].edges.count > 1 }
    guard let first = lettered.first, let last = lettered.last else { return nil }
    var cells: [LetterCell] = []
    for (n, i) in lettered.enumerated() {
      let r = rows[i], count = r.edges.count - 1
      let top = i == first ? 0 : (r.top - origin.y).rounded()
      let bottom = i == last ? size.height : (rows[lettered[n + 1]].top - origin.y).rounded()
      for j in 0..<count {
        let x0 = r.start + r.edges[j] - origin.x, x1 = r.start + r.edges[j + 1] - origin.x
        let left = j == 0 ? 0 : x0.rounded(), right = j == count - 1 ? size.width : x1.rounded()
        cells.append(LetterCell(piece: CGRect(x: left, y: top, width: max(0, right - left), height: max(0, bottom - top)),
                                glyph: CGRect(x: x0, y: r.top - origin.y, width: max(0, x1 - x0), height: r.bottom - r.top)))
      }
    }
    return cells
  }

  /// A picture in blocks `block` px across, the grid from its top-left corner (a mosaic, as CIPixellate draws one: each
  /// block one colour), as a picture `block` times smaller, to be drawn back up to size without smoothing.
  public static func pixelated(_ image: CGImage, block: Double) -> CGImage? {
    let b = max(1, block), w = Double(image.width) / b, h = Double(image.height) / b
    let cw = max(1, Int(w.rounded(.up))), ch = max(1, Int(h.rounded(.up)))
    guard let small = CGContext(data: nil, width: cw, height: ch, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
    small.interpolationQuality = .high
    small.draw(image, in: CGRect(x: 0, y: Double(ch) - h, width: w, height: h))   // (its top-left at the corner)
    return small.makeImage()
  }

  /// Where a line of `width` starts: centred, or 40 px (and the label's padding) in from a side.
  private static func lineStart(_ align: String?, width w: Double, frame W: Double, margin: Double, pad: Double) -> Double {
    switch align {
    case "left": return margin + pad
    case "right": return W - margin - pad - w
    default: return W / 2 - w / 2
    }
  }

  /// Rasterises one text block (same-size lines) at frame width `frameW`, laid out as this CSS would:
  /// block 40 px in from each side, lines centred, span padding .06em .34em .1em, line-height 1.16, tracking −0.01em.
  /// Its font, colour, style and alignment (TextBlock's) change the look, not the layout.
  /// Which of a label's pictures (Graphics.textBlock's `part`): the whole, its shape alone, or its words alone, all three
  /// the same size and place.
  public enum TextPart: Sendable { case all, shape, words }

  /// Whether a block is drawn as a label (the shape behind its words), whose shape and words can be drawn apart.
  public static func labelled(_ b: EditDocument.TextBlock) -> Bool {
    b.look == nil && b.bubble == nil && !b.typeset && (TextStyle(rawValue: b.style ?? "") ?? .label) == .label
  }

  /// A text smaller than this (font px in the picture) is drawn as nothing: keyframed down to nothing, it has
  /// disappeared (a font asked for at size 0 would come out at the system's default size instead).
  public static let smallestDrawnText = 0.5
  /// One clear pixel where a text would be: nothing shows, and the preview still has it to place and grab.
  static func nothingDrawn(at origin: CGPoint) -> Raster? {
    guard let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let image = ctx.makeImage() else { return nil }
    return Raster(image: image, origin: origin)
  }

  /// `step`: which of a moving look's steps to draw (Cover.Look.step(at:)). `glowLight`: how many times brighter than its
  /// colour a text's glow is drawn (1: as it is; an HDR save's, `hdrGlowLight`, puts it past white). Only a glow changes:
  /// the letters and the rest of the look keep their own colours. (`fit` false: the lines as they are, for a picture as
  /// wide as its own words, as a cover text's: CoverPainter) `window`: where the frame is, in the frame's pixels at this
  /// scale with the text unmoved (before its `x`, turn and scale: `textWindow`). A text bigger than `wholeUpTo` is drawn
  /// only there, the picture's origin its top-left; nil, or a text no bigger, draws the whole picture, as always.
  public static func textBlock(_ b: EditDocument.TextBlock, frameW: Int, scale: Double = 1, part: TextPart = .all, step: Int = 0,
                               glowLight: Double = 1, fit: Bool = true, window: CGRect? = nil) -> Raster? {
    let b = fit ? fitted(b, frameW: frameW, scale: scale) : b
    if b.size * scale < smallestDrawnText { return nothingDrawn(at: textBounds(b, frameW: frameW, scale: scale).origin) }
    let window = needsWindow(b, frameW: frameW, scale: scale) ? window : nil
    if b.look != nil || b.bubble != nil || b.typeset {
      if let window, b.size * scale > wholeUpTo * max(scale, 0.01) { return enlarged(b, frameW: frameW, scale: scale, part: part, step: step, glowLight: glowLight, window: window) }  // a richer look, a shape or its own type, drawn as the cover draws one (the picture is tight round it)
      let look = b.resolvedLook
      var l = Cover.Layer(kind: .text, size: b.size / Double(frameW), text: b.lines.joined(separator: "\n"))
      l.font = b.font; l.align = b.align
      func drawn(_ pass: CoverText.Pass) -> (image: CGImage, margin: Double)? {
        CoverText.draw(l, look: look, frameWidth: Double(frameW) * scale, bubble: b.bubble, bubbleFlip: b.bubbleFlip == true,
                       type: b.typography, step: step, pass: pass)
      }
      // (not round a fill with a picture in it: a stencil one, "mask" or "own", cuts through what's under the letters,
      // the glow too, which drawn apart it can't reach; such a text's glow stays at its own colour)
      let lit = glowLight > 1.001 && (look.bounded.glow ?? 0) > 0 && look.texture == nil
      guard let made = lit ? litGlow(under: drawn(.underGlow), glow: drawn(.glow), over: drawn(.overGlow), light: glowLight) : drawn(.all) else { return nil }
      let widest = CoverText.measure(b.lines, font: b.font, size: b.size * scale, look: look, type: b.typography).widths.max() ?? 0
      let x = lineStart(b.align, width: widest, frame: Double(frameW), margin: 40 * scale, pad: 0)
      return Raster(image: made.image, origin: CGPoint(x: x - made.margin, y: b.top * scale - made.margin))
    }
    let size = b.size * scale
    let f = textFont(b.font, size)
    let style = TextStyle(rawValue: b.style ?? "") ?? .label
    let dark = CGColor(red: 0.067, green: 0.067, blue: 0.067, alpha: 1), white = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
    let chosen = color(hex: b.color)
    // a label's colour is the shape's, its words dark or white to read on it; the other looks colour the words
    let ink = style == .label ? (chosen.map(isLight) ?? true ? dark : white) : chosen ?? white
    let attrs: [NSAttributedString.Key: Any] = [.init(kCTFontAttributeName as String): f,
                                               .init(kCTKernAttributeName as String): -0.01 * size,
                                               .init(kCTForegroundColorAttributeName as String): ink]
    let lineBox = 1.32 * size, padX = 0.34 * size, padTop = 0.06 * size
    let margin = 40.0 * scale                      // room for the blur
    let frameWide = Double(frameW), whole = Double(b.lines.count) * lineBox + 2 * margin
    let ascent = CTFontGetAscent(f), descent = CTFontGetDescent(f)
    let lines = b.lines.map { CTLineCreateWithAttributedString(NSAttributedString(string: $0, attributes: attrs)) }
    let widths = lines.map { CTLineGetTypographicBounds($0, nil, nil, nil) }
    func x(_ w: Double) -> Double { lineStart(b.align, width: w, frame: frameWide, margin: margin, pad: padX) }
    // the part drawn, in the picture's own pixels (its top-left the frame's left and the text's top less the margin):
    // the whole frame-wide picture, or, for a text past `wholeUpTo`, its lines' whole width (they reach past the frame)
    // cut to the window, with the margin's room round it for a label's goo
    var part0 = CGRect(x: 0, y: 0, width: frameWide, height: whole)
    if let window {
      let left = widths.map { x($0) - padX - margin }.min() ?? 0, right = widths.map { x($0) + $0 + padX + margin }.max() ?? frameWide
      let lines = CGRect(x: left, y: 0, width: right - left, height: whole)
      let seen = window.offsetBy(dx: 0, dy: -(b.top * scale - margin)).insetBy(dx: -margin, dy: -margin)
      let cut = lines.intersection(seen).integral
      guard !cut.isNull, cut.width >= 1, cut.height >= 1 else { return nothingDrawn(at: CGPoint(x: window.minX, y: window.minY)) }
      part0 = cut
    } else if b.wrapSize != nil {
      let left = min(0, widths.map { x($0) - padX - margin }.min() ?? 0)
      let right = max(frameWide, widths.map { x($0) + $0 + padX + margin }.max() ?? frameWide)
      part0 = CGRect(x: left.rounded(.down), y: 0, width: (right - left).rounded(.up), height: whole)
    }
    // (a window too big to draw at full size, the text shown small: drawn smaller, shown enlarged, `Raster.scale`)
    let q = window == nil && b.wrapSize == nil ? 1 : min(1, (largestWindow / max(1, part0.width * part0.height)).squareRoot())
    let W = max(1, (part0.width * q).rounded(.up)), H = max(1, part0.height * q)
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    func ctx() -> CGContext? {
      let c = CGContext(data: nil, width: Int(W), height: Int(ceil(H)), bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
      c?.translateBy(x: 0, y: CGFloat(ceil(H))); c?.scaleBy(x: 1, y: -1)   // top-left origin
      c?.scaleBy(x: q, y: q)
      c?.translateBy(x: -part0.minX, y: -part0.minY)                       // (the part drawn: all of it unless windowed)
      return c
    }
    guard let text = ctx() else { return nil }
    func draw(_ lines: [CTLine]) {
      for (i, line) in lines.enumerated() {
        let top = margin + Double(i) * lineBox + padTop
        let baseline = top + (1.16 * size - (ascent + descent)) / 2 + ascent
        text.saveGState()
        text.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        text.textPosition = CGPoint(x: x(widths[i]), y: baseline)
        CTLineDraw(line, text)
        text.restoreGState()
      }
    }
    let origin = CGPoint(x: part0.minX, y: b.top * scale - margin + part0.minY)
    guard style == .label else {
      switch style {
      case .outline:
        // the stroke first (0.18 em, half of it outside the letters), the words over it
        var stroke = attrs
        stroke[.init(kCTStrokeWidthAttributeName as String)] = 18
        stroke[.init(kCTStrokeColorAttributeName as String)] = color(hex: b.edge) ?? (isLight(ink) ? dark : white)
        text.setLineJoin(.round)
        draw(b.lines.map { CTLineCreateWithAttributedString(NSAttributedString(string: $0, attributes: stroke)) })
      case .shadow:
        let shade = color(hex: b.edge).flatMap { $0.copy(alpha: 0.85) } ?? CGColor(red: 0, green: 0, blue: 0, alpha: 0.75)
        // (in the picture's own pixels: a shadow's offset and blur aren't scaled with the drawing, `q` under 1)
        text.setShadow(offset: CGSize(width: 0, height: -0.05 * size * q), blur: 0.1 * size * q, color: shade)
      default: break
      }
      draw(lines)
      return text.makeImage().map { Raster(image: $0, origin: origin, scale: q) }
    }
    // 1. the label's boxes (white unless a colour is chosen)
    guard let boxes = ctx() else { return nil }
    boxes.setFillColor(chosen ?? white)
    for (i, w) in widths.enumerated() {
      boxes.fill(CGRect(x: x(w) - padX, y: margin + Double(i) * lineBox, width: w + 2 * padX, height: lineBox).intersection(part0.insetBy(dx: -margin, dy: -margin)))
    }
    guard let boxImg = boxes.makeImage() else { return nil }
    // 2. goo, in the label's colour
    let rgb = (chosen ?? white).converted(to: cs, intent: .defaultIntent, options: nil)?.components ?? [1, 1, 1]
    let ci = CIImage(cgImage: boxImg)
    let blurred = ci.clampedToExtent().applyingGaussianBlur(sigma: 11 * scale * q).cropped(to: ci.extent)
    let goo = blurred.applyingFilter("CIColorMatrix", parameters: [
      "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
      "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 24),
      "inputBiasVector": CIVector(x: rgb[0], y: rgb[1], z: rgb[2], w: -11),
    ]).applyingFilter("CIColorClamp").premultiplyingAlpha()
    // 3. the words on their own layer, then over the shape (so the concave joins stay solid)
    draw(lines)
    guard let textImg = text.makeImage() else { return nil }
    if part == .words { return Raster(image: textImg, origin: origin, scale: q) }      // (a letter-by-letter move: words and shape apart)
    guard let out = CIContext(options: [.workingColorSpace: cs]).createCGImage(part == .shape ? goo : CIImage(cgImage: textImg).composited(over: goo), from: ci.extent)
    else { return nil }
    return Raster(image: out, origin: origin, scale: q)
  }

  /// A styled text (a look, a bubble or its own type) past `wholeUpTo`, only where `window` is: its whole picture drawn
  /// at `wholeUpTo` (its look's own pictures can't be drawn at many times the frame: 16 384 px a side at most) and that
  /// part of it enlarged, laid by its words as the whole would be. Softer than a plain text's at that size.
  static func enlarged(_ b: EditDocument.TextBlock, frameW: Int, scale: Double, part: TextPart, step: Int, glowLight: Double,
                       window: CGRect) -> Raster? {
    let q = wholeUpTo / b.size
    var small = b
    small.size = wholeUpTo
    guard let made = textBlock(small, frameW: frameW, scale: scale, part: part, step: step, glowLight: glowLight, fit: false) else { return nil }
    let big = textBounds(b, frameW: frameW, scale: scale), little = textBounds(small, frameW: frameW, scale: scale)
    // where the small picture lands at full size: its words on the big one's words
    let w = Double(made.image.width) / q, h = Double(made.image.height) / q
    let at = CGRect(x: big.minX + (made.origin.x - little.minX) / q, y: big.minY + (made.origin.y - little.minY) / q, width: w, height: h)
    let cut = at.intersection(window).integral
    guard !cut.isNull, cut.width >= 1, cut.height >= 1 else { return nothingDrawn(at: window.origin) }
    let k = min(1, (largestWindow / (cut.width * cut.height)).squareRoot())      // (as the plain one's: `largestWindow`)
    guard let c = CGContext(data: nil, width: max(1, Int((cut.width * k).rounded(.up))), height: max(1, Int((cut.height * k).rounded(.up))), bitsPerComponent: 8, bytesPerRow: 0,
                            space: made.image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
    c.interpolationQuality = .high
    c.scaleBy(x: k, y: k)
    c.draw(made.image, in: CGRect(x: at.minX - cut.minX, y: cut.maxY - at.maxY, width: w, height: h))
    return c.makeImage().map { Raster(image: $0, origin: cut.origin, scale: k) }
  }

  /// How far past its letters what's drawn over a text's picture afterwards reaches (frame px at this scale): its blur's
  /// and its glow's spread, three times each, and half its size for an effect or a moving look's (particles, flames),
  /// so the window takes in what it spreads from (`textWindow`'s window widened by it).
  public static func effectReach(_ f: TextFrame, size: Double, scale k: Double, lookEffect: Bool) -> Double {
    3 * (max(0, f.blur) + max(0, f.glow)) * k + (f.fx != nil || lookEffect ? 0.5 * size * k : 0)
  }

  /// The window `textBlock` draws a text in: the frame (`frame`, its pixels at this scale) mapped back through where the
  /// text is moved to (`dx`, `dy`), turned (`turn`, degrees clockwise on screen) and scaled (`scale`) about `centre` (its
  /// words' middle), so it's in the frame's pixels with the text unmoved; a pixel's room round it.
  public static func textWindow(frame: CGRect, centre: CGPoint, dx: Double, dy: Double, turn: Double, scaleX: Double, scaleY: Double) -> CGRect {
    let a = turn * .pi / 180
    // (signed: a flip mirrors it; never quite 0, where the window is boundless: largestWindow then holds the picture down)
    func kept(_ v: Double) -> Double { abs(v) < 1e-4 ? (v < 0 ? -1e-4 : 1e-4) : v }
    let sx = kept(scaleX), sy = kept(scaleY)
    // forward, y down: p' = centre + R(a)·S·(p − centre) + d, R clockwise on screen, S = (sx, sy) (scaled, then turned,
    // as the render and the preview do); back: p = centre + S⁻¹·R(−a)·(p' − d − centre)
    let corners = [CGPoint(x: frame.minX, y: frame.minY), CGPoint(x: frame.maxX, y: frame.minY),
                   CGPoint(x: frame.minX, y: frame.maxY), CGPoint(x: frame.maxX, y: frame.maxY)].map { p -> CGPoint in
      let vx = p.x - dx - centre.x, vy = p.y - dy - centre.y
      return CGPoint(x: centre.x + (vx * cos(a) + vy * sin(a)) / sx, y: centre.y + (-vx * sin(a) + vy * cos(a)) / sy)
    }
    let xs = corners.map(\.x), ys = corners.map(\.y)
    return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!).insetBy(dx: -1, dy: -1)
  }

  /// How much brighter than its colour a text's glow is drawn in an HDR save: about as far past white as the footage
  /// under it runs past an ordinary save's, so the glow lights it as it lights the ordinary save. The glow's brightest
  /// stays near 1.6 times white, far under HLG's peak.
  public static let hdrGlowLight = 2.5

  /// A text's three passes (CoverText.Pass) laid as one picture, its glow `light` times as bright (in light, its
  /// colour kept): a picture that runs past white (half floats in extended sRGB), the same size and place as the whole.
  /// Laid in sRGB's numbers, as Core Graphics lays the whole text, so at its own light it's the whole text.
  static func litGlow(under: (image: CGImage, margin: Double)?, glow: (image: CGImage, margin: Double)?, over: (image: CGImage, margin: Double)?,
                      light: Double) -> (image: CGImage, margin: Double)? {
    guard let under, let glow, let over else { return nil }
    let k = CGFloat(light)
    let bright = CIImage(cgImage: glow.image).applyingFilter("CISRGBToneCurveToLinear").applyingFilter("CIColorMatrix", parameters: [
      "inputRVector": CIVector(x: k, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: k, z: 0, w: 0),
      "inputBVector": CIVector(x: 0, y: 0, z: k, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)]).applyingFilter("CILinearToSRGBToneCurve")
    let whole = CIImage(cgImage: over.image).composited(over: bright.composited(over: CIImage(cgImage: under.image)))
    let extent = CGRect(x: 0, y: 0, width: under.image.width, height: under.image.height)
    guard let image = litContext.createCGImage(whole, from: extent, format: .RGBAh, colorSpace: litSpace) else { return nil }
    return (image, under.margin)
  }
  private static let litSpace = CGColorSpace(name: CGColorSpace.extendedSRGB)!
  nonisolated(unsafe) private static let litContext = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.extendedSRGB)!, .cacheIntermediates: false])

  /// How long the rise and fade every text has by default take (seconds).
  public static let textRise = 0.3, textFade = 0.12

  /// Entrance (rise 28 px + fade in over 0.3 s, power3.out) and exit (fade over the last 0.12 s).
  public static func textState(_ b: EditDocument.TextBlock, at t: Double) -> (opacity: Double, dy: Double)? {
    let a = b.from + (b.delay ?? 0)
    guard t >= a, t < b.to else { return nil }
    let p = min(1, (t - a) / textRise), e = b.enter == .off ? 1 : 1 - pow(1 - p, 3)   // .off: it just appears and disappears
    let exit = b.exit != .off && t > b.to - textFade ? max(0, (b.to - t) / textFade) : 1
    return (e * exit, 28 * (1 - e))
  }

  /// One oval highlight at draw-on progress `p` (0…1), in still pixels mapped through the camera.
  /// Geometry: rx = a·1.17 + 14, ry chosen so the ellipse passes the box corners, + 14; 12 px stroke #FFC400.
  public static func oval(_ box: [Double], progress p: Double, camera c: EditDocument.Camera, scale: Double) -> Raster? {
    let a = (box[2] - box[0]) / 2, b = (box[3] - box[1]) / 2, cx = (box[0] + box[2]) / 2, cy = (box[1] + box[3]) / 2
    let rx = a * 1.17 + 14, ry = b / (1 - pow(a / rx, 2)).squareRoot() + 14
    let s = c.scale * scale
    let ocx = (c.x + cx * c.scale) * scale, ocy = (c.y + cy * c.scale) * scale
    let pad = (12 + 20) * s
    let w = Int(ceil(2 * rx * s + 2 * pad)), h = Int(ceil(2 * ry * s + 2 * pad))
    guard p > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
    ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)
    let path = CGMutablePath()
    let steps = max(2, Int(180 * min(p, 1)))
    for i in 0...steps {
      let th = 2 * Double.pi * min(p, 1) * Double(i) / Double(steps)
      let pt = CGPoint(x: Double(w) / 2 + rx * s * cos(th), y: Double(h) / 2 + ry * s * sin(th))   // y-down: clockwise like SVG
      i == 0 ? path.move(to: pt) : path.addLine(to: pt)
    }
    ctx.setShadow(offset: CGSize(width: 0, height: -3 * s), blur: 6 * s, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.45))
    ctx.setStrokeColor(CGColor(red: 1, green: 0xC4 / 255.0, blue: 0, alpha: 1))
    ctx.setLineWidth(12 * s)
    ctx.addPath(path); ctx.strokePath()
    guard let img = ctx.makeImage() else { return nil }
    return Raster(image: img, origin: CGPoint(x: ocx - Double(w) / 2, y: ocy - Double(h) / 2))
  }

  /// The marker sweep's rectangle in frame pixels (box padded 18 × 10 px, grown from the left over 0.3 s).
  public static func markerRect(_ box: [Double], progress p: Double, camera c: EditDocument.Camera, scale: Double) -> CGRect {
    let x0 = box[0] - 18, y0 = box[1] - 10, w = (box[2] - box[0] + 36) * min(max(p, 0), 1), h = box[3] - box[1] + 20
    return CGRect(x: (c.x + x0 * c.scale) * scale, y: (c.y + y0 * c.scale) * scale, width: w * c.scale * scale, height: h * c.scale * scale)
  }
}
