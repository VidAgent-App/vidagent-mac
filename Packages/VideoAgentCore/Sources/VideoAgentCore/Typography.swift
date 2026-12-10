// A text's type (Styles › Curve, Spacing, Bold italic and Case), and some of its words styled on their own (Edit style
// on a selection): saved on a text as `typography`, drawn by CoverText for the preview and the saved video. A text
// without it is drawn as before.
import Foundation
import CoreGraphics
import CoreText

extension EditDocument {
  public struct Typography: Codable, Equatable, Hashable, Sendable {
    /// Bold italic's B, I and U on the whole text.
    public var bold: Bool?
    public var italic: Bool?
    public var underline: Bool?
    public var spacing: Double?
    public var lineSpacing: Double?
    /// Curve's arch: how many degrees of a circle each line bends round, -360 to 360 (below 0 it bends the other way).
    public var curve: Double?
    /// Words styled on their own.
    public var runs: [Run]?

    /// Some letters of one line (`from` up to `to`, counted in characters) in their own colour, size (times the text's),
    /// bold, italic or underline.
    public struct Run: Codable, Equatable, Hashable, Sendable {
      public var line: Int
      public var from: Int
      public var to: Int
      public var color: String?
      public var scale: Double?
      public var bold: Bool?
      public var italic: Bool?
      public var underline: Bool?
      /// How much of these letters' fill shows (0–1, none: as the text's), as Styles › Text › Opacity on selected words:
      /// at 0 they're hollow, their outline a ring.
      public var fillOpacity: Double?
      /// These letters' own font (a font's name, as a text's `font`; none: the text's), as Edit style › Font on selected
      /// words: a script word beside a bold one.
      public var font: String?
      public init(line: Int, from: Int, to: Int) { self.line = line; self.from = from; self.to = to }
      /// Nothing of its own: no reason to keep it.
      public var isPlain: Bool { color == nil && (scale ?? 1) == 1 && bold == nil && italic == nil && underline == nil && fillOpacity == nil && font == nil }
    }

    public init() {}
    /// Nothing set: the text is drawn as it always was.
    public var isEmpty: Bool {
      bold != true && italic != true && underline != true && (spacing ?? 0) == 0 && (lineSpacing ?? 0) == 0 && (curve ?? 0) == 0
        && (runs ?? []).allSatisfy(\.isPlain)
    }
    /// Kept to what can be drawn (an AI's numbers can be anything): spacing -10–100, curve -360–360, a run's size 0.2–5 times.
    public var bounded: Typography {
      func clamp(_ v: Double?, _ lo: Double, _ hi: Double) -> Double? { v.flatMap { $0.isFinite ? min(hi, max(lo, $0)) : nil } }
      var t = self
      t.spacing = clamp(spacing, -10, 100); t.lineSpacing = clamp(lineSpacing, -10, 100); t.curve = clamp(curve, -360, 360)
      t.runs = runs?.map { r in var r = r; r.scale = clamp(r.scale, 0.2, 5); r.fillOpacity = clamp(r.fillOpacity, 0, 1); return r }.filter { $0.to > $0.from && $0.from >= 0 && $0.line >= 0 }
      return t
    }
    /// Letters' extra spacing and lines' extra room, in ems.
    public var letterEm: Double { (spacing ?? 0) * 0.005 }
    public var lineEm: Double { (lineSpacing ?? 0) * 0.01 }

    /// What a run on these letters of `line` says of `key`, the last run covering them winning.
    func style(line: Int, at index: Int) -> Run? {
      runs?.last { $0.line == line && $0.from <= index && index < $0.to }
    }
  }
}

extension EditDocument.TextBlock {
  /// A text whose type is set (Typography): drawn and measured by CoverText.
  public var typeset: Bool { !(typography?.isEmpty ?? true) }
}

// MARK: Drawing (CoverText's)

enum TypeSetter {
  /// Italic's lean: each letter's top is this share of its height further right than its foot (12°).
  static let slant = tan(12 * Double.pi / 180)
  /// One line of a typeset text: its letters with each run's font and colour (`ink`: nil leaves the colour to the context),
  /// and where it's underlined.
  /// `thicken`: false leaves out the stroke that thickens a bold with no heavier face (an outline pass strokes it itself).
  static func line(_ s: String, index: Int, base: CTFont, size: Double, spacing: Double, type: EditDocument.Typography?,
                   ink: CGColor?, thicken: Bool = true) -> NSAttributedString {
    let whole = font(base, size: size, bold: type?.bold == true, italic: type?.italic == true)
    var attrs: [NSAttributedString.Key: Any] = [.init(kCTFontAttributeName as String): whole.font,
                                                .init(kCTKernAttributeName as String): spacing]
    if let ink { attrs[.init(kCTForegroundColorAttributeName as String)] = ink }
    else { attrs[.init(kCTForegroundColorFromContextAttributeName as String)] = true }
    if whole.thicken && thicken {
      attrs[.init(kCTStrokeWidthAttributeName as String)] = -3.0
      // (CoreText strokes in the line's own stroke colour, black when unset: the ink's, where it's given; CoverText's
      // own lines, inked from the context, get the colour each pass draws in: CoverText.inked)
      if let ink { attrs[.init(kCTStrokeColorAttributeName as String)] = ink }
    }
    let out = NSMutableAttributedString(string: s, attributes: attrs)
    guard let runs = type?.runs?.filter({ $0.line == index }), !runs.isEmpty else { return out }
    let chars = Array(s)
    for r in runs {
      let a = min(max(0, r.from), chars.count), b = min(max(a, r.to), chars.count)
      guard a < b else { continue }
      let start = String(chars[..<a]).utf16.count, length = String(chars[a..<b]).utf16.count
      let range = NSRange(location: start, length: length)
      let bold = r.bold ?? (type?.bold == true), italic = r.italic ?? (type?.italic == true)
      let px = size * (r.scale ?? 1)
      // (in its own font, when it has one here, leaning as the text does; one not here is the text's, not the default)
      let ownBase: CTFont = r.font.flatMap { name -> CTFont? in
        guard Graphics.hasTextFont(name) else { return nil }
        var lean = CTFontGetMatrix(base)
        return CTFontCreateCopyWithAttributes(Graphics.textFont(name, px), px, &lean, nil)
      } ?? base
      let own = font(ownBase, size: px, bold: bold, italic: italic)
      out.addAttribute(.init(kCTFontAttributeName as String), value: own.font, range: range)
      out.addAttribute(.init(kCTKernAttributeName as String), value: spacing * (r.scale ?? 1), range: range)
      if own.thicken && thicken { out.addAttribute(.init(kCTStrokeWidthAttributeName as String), value: -3.0, range: range) }
      else { out.removeAttribute(.init(kCTStrokeWidthAttributeName as String), range: range) }
      if let ink, let c = r.color.flatMap(Graphics.color(hex:)) ?? (r.fillOpacity != nil ? ink : nil) {
        let shown = r.fillOpacity.map { $0.isFinite ? min(1, max(0, $0)) : 1 } ?? 1
        out.addAttribute(.init(kCTForegroundColorAttributeName as String), value: c.copy(alpha: c.alpha * shown) ?? c, range: range)
        out.addAttribute(.init(kCTStrokeColorAttributeName as String), value: c.copy(alpha: c.alpha * shown) ?? c, range: range)   // (its thickening stroke the same)
      }
    }
    return out
  }

  /// The font at `size`, bold a step heavier than it is (a variable font's weight turned up, else its family's bold face)
  /// or, where it can't get heavier, drawn thicker (`thicken`: a stroke round the letters); italic as a slant.
  static func font(_ base: CTFont, size: Double, bold: Bool, italic: Bool) -> (font: CTFont, thicken: Bool) {
    var f = CTFontCreateCopyWithAttributes(base, size, nil, nil), thicken = false
    if bold {
      let axes = (CTFontCopyVariationAxes(f) as? [[String: Any]]) ?? []
      if let w = axes.first(where: { ($0[kCTFontVariationAxisNameKey as String] as? String) == "Weight" }),
         let id = w[kCTFontVariationAxisIdentifierKey as String] as? NSNumber,
         let top = (w[kCTFontVariationAxisMaximumValueKey as String] as? NSNumber)?.doubleValue {
        let now = ((CTFontCopyVariation(f) as? [NSNumber: NSNumber])?[id])?.doubleValue
          ?? (w[kCTFontVariationAxisDefaultValueKey as String] as? NSNumber)?.doubleValue ?? 400
        let heavier = min(top, now + 300)
        if heavier > now + 50 {
          let d = CTFontDescriptorCreateWithAttributes([kCTFontVariationAttribute: [id: heavier]] as CFDictionary)
          f = CTFontCreateCopyWithAttributes(f, size, nil, d)
        } else { thicken = true }
      } else if let b = CTFontCreateCopyWithSymbolicTraits(f, size, nil, .traitBold, .traitBold),
                CTFontCopyPostScriptName(b) as String != CTFontCopyPostScriptName(f) as String {
        f = b
      } else { thicken = true }
    }
    if italic {
      var lean = CGAffineTransform(a: 1, b: 0, c: CGFloat(slant), d: 1, tx: 0, ty: 0)
      f = CTFontCreateCopyWithAttributes(f, size, &lean, nil)
    }
    return (f, thicken)
  }

  /// Where a line's letters are underlined: x from its start to its end, and the colour (nil: the fill's).
  static func underlines(_ line: CTLine, _ s: String, index: Int, type: EditDocument.Typography?) -> [(x0: Double, x1: Double, color: String?, size: Double, fade: Double?)] {
    guard let type else { return [] }
    let chars = Array(s)
    var out: [(Double, Double, String?, Double, Double?)] = []
    var i = 0
    while i < chars.count {
      let r = type.style(line: index, at: i)
      let on = r?.underline ?? (type.underline == true)
      var j = i + 1
      while j < chars.count, type.style(line: index, at: j) == r { j += 1 }
      if on {
        let a = String(chars[..<i]).utf16.count, b = String(chars[..<j]).utf16.count
        out.append((Double(CTLineGetOffsetForStringIndex(line, a, nil)), Double(CTLineGetOffsetForStringIndex(line, b, nil)), r?.color, r?.scale ?? 1, r?.fillOpacity))
      }
      i = j
    }
    return out
  }

  /// A line's own height: its tallest letters' (a bigger word makes its line taller).
  static func metrics(_ line: CTLine) -> (ascent: Double, descent: Double) {
    var a: CGFloat = 0, d: CGFloat = 0
    _ = CTLineGetTypographicBounds(line, &a, &d, nil)
    return (Double(a), Double(d))
  }

  /// Draws `line` bent round a circle `degrees` of whose turn its width spans, its middle at `mid` on the baseline (y
  /// down): above 0 it arches up, below 0 down. Each glyph upright to the circle.
  static func drawCurved(_ line: CTLine, mid: CGPoint, degrees: Double, in ctx: CGContext) {
    let width = CTLineGetTypographicBounds(line, nil, nil, nil)
    guard width > 0 else { return }
    let turn = abs(degrees) * .pi / 180, r = width / max(turn, 0.0001), up = degrees > 0
    let runs = CTLineGetGlyphRuns(line) as! [CTRun]
    for run in runs {
      let n = CTRunGetGlyphCount(run)
      guard n > 0 else { continue }
      var positions = [CGPoint](repeating: .zero, count: n), advances = [CGSize](repeating: .zero, count: n)
      CTRunGetPositions(run, CFRange(location: 0, length: n), &positions)
      CTRunGetAdvances(run, CFRange(location: 0, length: n), &advances)
      for g in 0..<n {
        let centre = Double(positions[g].x + advances[g].width / 2), phi = (centre - width / 2) / r
        // up: the circle's middle below the words; down: above them, the words on its underside
        let p = up ? CGPoint(x: mid.x + r * sin(phi), y: mid.y + r - r * cos(phi))
                   : CGPoint(x: mid.x + r * sin(phi), y: mid.y - r + r * cos(phi))
        ctx.saveGState()
        ctx.translateBy(x: p.x, y: p.y)
        ctx.rotate(by: up ? phi : -phi)
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = CGPoint(x: -centre, y: 0)
        CTRunDraw(run, ctx, CFRange(location: g, length: 1))
        ctx.restoreGState()
      }
    }
  }

  /// How far a curved line reaches from its baseline's middle: its box (y down), letters `ascent` tall counted.
  static func curvedBox(width: Double, degrees: Double, ascent: Double, descent: Double) -> CGRect {
    guard width > 0, degrees != 0 else { return CGRect(x: -width / 2, y: -ascent, width: width, height: ascent + descent) }
    let turn = abs(degrees) * .pi / 180, r = width / turn, up = degrees > 0
    var minX = 0.0, maxX = 0.0, minY = 0.0, maxY = 0.0
    for k in 0...48 {
      let phi = (Double(k) / 48 - 0.5) * turn
      for h in [-ascent, descent] {                     // the letters' tops and bottoms, square to the circle
        let rr = up ? r - h : r + h
        let x = rr * sin(phi), y = up ? r - rr * cos(phi) : -r + rr * cos(phi)
        minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
      }
    }
    return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
  }
}
