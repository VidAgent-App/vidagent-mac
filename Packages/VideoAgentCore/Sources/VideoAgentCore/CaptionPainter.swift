// Native captions: paints a caption item from the display list the motion page reads off its own layout
// (App/Resources/hyperframes/va-native-captions.js) with Core Text and Core Graphics, instead of a WebKit snapshot.
// WebKit keeps laying the line out (boxes, line breaks, where each word sits); this draws what WebKit would draw there:
// backgrounds and borders on rounded boxes, text runs with their text-shadows, transforms, opacity groups, in CSS
// painting order. WebKit's own rules are followed where they decide pixels: a text baseline lands on a whole device
// pixel (untransformed text), letter spacing goes after kerning, a blurred shadow is CG's shadow of text drawn far off
// with offset and blur in device space (on a device: a Gaussian blur of the text, σ = radius / 2), and box edges snap
// to device pixels. A display list it can't paint as WebKit
// would (a face WebKit would synthesize, a glyph from another font, a transform it doesn't know) throws, and the app
// captures that item from WebKit instead.
import Foundation
import CoreGraphics
import CoreText
import Accelerate

/// The display list of one caption item at one time (va-native-captions.js › __vaNative).
public struct CaptionDisplayList: Decodable, Sendable {
  public struct Face: Decodable, Sendable { public let family: String, url: String, weight: String, style: String }
  /// An element (kind "el") or a text run (kind "text"), in document order; `parent` indexes this list (-1: the item).
  public struct Node: Decodable, Sendable {
    public let kind: String
    public let parent: Int
    /// composition px, untransformed: x, y, w, h (a text run's box is its text box: top = baseline − ascent)
    public let box: [Double]
    // element
    public let display: String?, position: String?, z: String?
    public let transform: String?, translate: String?, rotate: String?, scale: String?, origin: String?
    public let opacity: Double?, background: String?, radius: [Double]?, border: [Double]?, borderColors: [String]?
    // text
    public let text: String?, color: String?, shadow: String?, family: String?, weight: String?, style: String?
    public let size: Double?, letterSpacing: Double?, wordSpacing: Double?
  }
  public let faces: [Face]
  public let nodes: [Node]
  /// The item's painted box (composition px), as the runtime measures it for a sprite.
  public let visual: [Double]
}

public struct CaptionPaintError: Error, CustomStringConvertible {
  public let description: String
  public init(_ s: String) { description = s }
}

public enum CaptionPainter {
  /// Debug knobs for matching WebKit (benchmarks only): shadow blur scale, kerning, the device pixel ratio WebKit snaps
  /// to (0: the one `paint` is given), and logging each run's baseline.
  public struct Tuning: Sendable { public var blur = 1.0, kerning = true, snapDPR = 0.0, logY = false; public init() {} }
  nonisolated(unsafe) public static var tuning = Tuning()

  /// What a sprite needs: the painted image of capture px `rect` (whole px) of a frame drawn at `z` capture px per
  public enum Target: Sendable { case device, simulator }

  /// composition px. `fontFile` turns a face's URL (va://font/<file>) into its file.
  /// `dpr`: WebKit's device scale factor (the screen's scale: what it rounds layout to, whatever the page's zoom).
  public static func paint(_ list: CaptionDisplayList, z: Double, dpr: Double, rect: CGRect, on target: Target = .device, fontFile: (String) -> URL?) throws -> CGImage {
    let w = Int(rect.width), h = Int(rect.height)
    guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
      throw CaptionPaintError("no bitmap")
    }
    // composition px, y down, as the page
    ctx.translateBy(x: 0, y: Double(h))
    ctx.scaleBy(x: 1, y: -1)
    ctx.translateBy(x: -rect.minX, y: -rect.minY)
    ctx.scaleBy(x: z, y: z)
    ctx.setAllowsAntialiasing(true); ctx.setShouldAntialias(true)
    ctx.setAllowsFontSmoothing(false); ctx.setShouldSmoothFonts(false)
    ctx.setAllowsFontSubpixelPositioning(true); ctx.setShouldSubpixelPositionFonts(true)
    ctx.setAllowsFontSubpixelQuantization(true); ctx.setShouldSubpixelQuantizeFonts(true)
    var painter = Painter(list: list, ctx: ctx, z: z, dpr: tuning.snapDPR > 0 ? tuning.snapDPR : dpr, fonts: FontBook(faces: list.faces, file: fontFile), target: target)
    try painter.paint()
    guard let img = ctx.makeImage() else { throw CaptionPaintError("no image") }
    return img
  }

  // MARK: parsing computed CSS values

  /// "rgb(r, g, b)", "rgba(r, g, b, a)" (WebKit's computed colours).
  public static func color(_ s: String?) throws -> CGColor {
    guard let s = s?.trimmingCharacters(in: .whitespaces) else { throw CaptionPaintError("no colour") }
    if s == "transparent" { return CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0) }
    guard s.hasPrefix("rgb"), let open = s.firstIndex(of: "("), let close = s.lastIndex(of: ")") else { throw CaptionPaintError("colour \(s)") }
    let n = s[s.index(after: open)..<close].split(whereSeparator: { $0 == "," || $0 == " " || $0 == "/" }).compactMap { Double($0) }
    guard n.count == 3 || n.count == 4 else { throw CaptionPaintError("colour \(s)") }
    return CGColor(srgbRed: n[0] / 255, green: n[1] / 255, blue: n[2] / 255, alpha: n.count == 4 ? n[3] : 1)
  }

  public struct Shadow { public let color: CGColor; public let x, y, blur: Double }
  /// WebKit's computed text-shadow: "rgb(0, 0, 0) -6px -6px 0px, rgba(0, 0, 0, 0.55) 6px 8px 10px".
  public static func shadows(_ s: String?) throws -> [Shadow] {
    guard let s, s != "none", !s.isEmpty else { return [] }
    var out: [Shadow] = [], depth = 0, start = s.startIndex
    var parts: [Substring] = []
    for i in s.indices {
      switch s[i] { case "(": depth += 1; case ")": depth -= 1; case "," where depth == 0: parts.append(s[start..<i]); start = s.index(after: i); default: break }
    }
    parts.append(s[start...])
    for p in parts {
      let str = p.trimmingCharacters(in: .whitespaces)
      guard let close = str.firstIndex(of: ")"), str.hasPrefix("rgb") else { throw CaptionPaintError("shadow \(str)") }
      let col = try color(String(str[...close]))
      let nums = str[str.index(after: close)...].split(separator: " ").map { $0.replacingOccurrences(of: "px", with: "") }.compactMap(Double.init)
      guard nums.count == 3 || (nums.count == 4 && nums[3] == 0) else { throw CaptionPaintError("shadow \(str)") }   // a spread isn't text-shadow
      out.append(Shadow(color: col, x: nums[0], y: nums[1], blur: nums[2]))
    }
    return out
  }

  /// An element's own transform about its origin, as CSS composes them (translate, rotate, scale, then transform), in
  /// px from its border box's top left. Nil when it has none.
  public static func transform(_ n: CaptionDisplayList.Node) throws -> CGAffineTransform? {
    func pxList(_ s: String?) -> [Double]? {
      guard let s, s != "none" else { return nil }
      return s.split(separator: " ").map { Double($0.replacingOccurrences(of: "px", with: "")) ?? .nan }
    }
    guard [n.transform, n.translate, n.rotate, n.scale].contains(where: { $0 != nil && $0 != "none" }) else { return nil }
    var local = CGAffineTransform.identity
    if let t = n.transform, t != "none" {
      guard t.hasPrefix("matrix("), t.hasSuffix(")") else { throw CaptionPaintError("transform \(t)") }
      let v = t.dropFirst(7).dropLast().split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
      guard v.count == 6 else { throw CaptionPaintError("transform \(t)") }
      local = CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5])
    }
    if let s = n.scale, s != "none" {
      let v = s.split(separator: " ").compactMap { Double($0) }
      guard v.count == 1 || v.count == 2 || (v.count == 3 && v[2] == 1) else { throw CaptionPaintError("scale \(s)") }
      local = local.concatenating(CGAffineTransform(scaleX: v[0], y: v.count > 1 ? v[1] : v[0]))
    }
    if let r = n.rotate, r != "none" {
      guard r.hasSuffix("deg"), let d = Double(r.dropLast(3)) else { throw CaptionPaintError("rotate \(r)") }
      local = local.concatenating(CGAffineTransform(rotationAngle: d * .pi / 180))
    }
    if let tr = n.translate, tr != "none" {
      guard !tr.contains("%"), let v = pxList(tr), (1...3).contains(v.count), !v.contains(where: \.isNaN), v.count < 3 || v[2] == 0 else { throw CaptionPaintError("translate \(tr)") }
      local = local.concatenating(CGAffineTransform(translationX: v[0], y: v.count > 1 ? v[1] : 0))
    }
    guard let o = pxList(n.origin), o.count >= 2, !o[0].isNaN, !o[1].isNaN, o.count < 3 || o[2] == 0 else { throw CaptionPaintError("origin \(n.origin ?? "")") }
    return CGAffineTransform(translationX: -o[0], y: -o[1]).concatenating(local).concatenating(CGAffineTransform(translationX: o[0], y: o[1]))
  }
}

// MARK: fonts

/// The faces the page declared, matched as CSS does (family, style, then weight), loaded from the same files.
struct FontBook {
  struct Face { let family: String; let file: URL; let lo: Double; let hi: Double; let italic: Bool; let variable: Bool }
  let faces: [Face]
  private var cache: [String: CTFont] = [:]

  init(faces: [CaptionDisplayList.Face], file: (String) -> URL?) {
    self.faces = faces.compactMap { f in
      guard let url = file(f.url), ["ttf", "otf"].contains(url.pathExtension.lowercased()) else { return nil }
      let w = f.weight.split(separator: " ").compactMap { Double($0) }
      let named = ["normal": 400.0, "bold": 700.0]
      let lo = w.first ?? named[f.weight] ?? 400, hi = w.count > 1 ? w[1] : lo
      return Face(family: f.family, file: url, lo: lo, hi: hi, italic: f.style != "normal", variable: w.count > 1)
    }
  }

  /// The font WebKit draws `family` (a computed font-family list) at `weight` / `style` and `size` px with.
  mutating func font(family: String, weight: Double, italic: Bool, size: Double) throws -> CTFont {
    let names = family.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'")) }
    for name in names {
      let mine = faces.filter { $0.family == name }
      if !mine.isEmpty { return try face(mine, weight: weight, italic: italic, size: size) }
      if let f = try system(name, weight: weight, italic: italic, size: size) { return f }
    }
    throw CaptionPaintError("no face for \(family)")
  }

  private mutating func face(_ list: [Face], weight: Double, italic: Bool, size: Double) throws -> CTFont {
    // style first (italic wants an italic face), then CSS's weight order
    let styled = list.filter { $0.italic == italic }
    guard !styled.isEmpty else { throw CaptionPaintError("WebKit would slant a face") }
    let pick: Face
    if let inRange = styled.first(where: { weight >= $0.lo && weight <= $0.hi }) { pick = inRange } else {
      let lighter = styled.filter { $0.hi < weight }.sorted { $0.hi > $1.hi }, heavier = styled.filter { $0.lo > weight }.sorted { $0.lo < $1.lo }
      let order: [Face]
      if weight >= 400 && weight <= 500 {
        order = heavier.filter { $0.lo <= 500 } + lighter + heavier.filter { $0.lo > 500 }
      } else { order = weight < 400 ? lighter + heavier : heavier + lighter }
      guard let first = order.first else { throw CaptionPaintError("no weight") }
      pick = first
    }
    let used = min(max(weight, pick.lo), pick.hi)
    if weight >= 600 && pick.hi < 600 { throw CaptionPaintError("WebKit would embolden a face") }
    let key = "\(pick.file.path)|\(used)|\(size)"
    if let f = cache[key] { return f }
    guard let descs = CTFontManagerCreateFontDescriptorsFromURL(pick.file as CFURL) as? [CTFontDescriptor], let d = descs.first else {
      throw CaptionPaintError("can't read \(pick.file.lastPathComponent)")
    }
    var font = CTFontCreateWithFontDescriptor(d, size, nil)
    if pick.variable {
      let wght = 0x77676874   // 'wght'
      let axes = (CTFontCopyVariationAxes(font) as? [[String: Any]]) ?? []
      if axes.contains(where: { ($0[kCTFontVariationAxisIdentifierKey as String] as? Int) == wght }) {
        let v = CTFontDescriptorCreateWithAttributes([kCTFontVariationAttribute: [wght: used]] as CFDictionary)
        font = CTFontCreateCopyWithAttributes(font, size, nil, v)
      }
    }
    cache[key] = font
    return font
  }

  /// A system family (the classic styles' Arial, Helvetica Neue, Menlo, Snell Roundhand): its face closest to the
  /// weight, as CSS picks among them. Nil when the system has no such family.
  private mutating func system(_ name: String, weight: Double, italic: Bool, size: Double) throws -> CTFont? {
    guard !["sans-serif", "serif", "monospace", "cursive", "system-ui"].contains(name) else { throw CaptionPaintError("generic family \(name)") }
    let key = "sys|\(name)|\(weight)|\(italic)|\(size)"
    if let f = cache[key] { return f }
    let all = (CTFontDescriptorCreateMatchingFontDescriptors(CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: name] as CFDictionary), nil) as? [CTFontDescriptor]) ?? []
    guard !all.isEmpty else { return nil }
    // CSS weights of the family's faces (Core Text's -1…1 weight trait mapped to 100…900)
    func cssWeight(_ d: CTFontDescriptor) -> Double {
      let t = (CTFontDescriptorCopyAttribute(d, kCTFontTraitsAttribute) as? [String: Any])?[kCTFontWeightTrait as String] as? Double ?? 0
      let table: [(Double, Double)] = [(-0.8, 100), (-0.6, 200), (-0.4, 300), (0, 400), (0.23, 500), (0.3, 600), (0.4, 700), (0.56, 800), (0.62, 900)]
      return table.min { abs($0.0 - t) < abs($1.0 - t) }!.1
    }
    func isItalic(_ d: CTFontDescriptor) -> Bool {
      let s = (CTFontDescriptorCopyAttribute(d, kCTFontTraitsAttribute) as? [String: Any])?[kCTFontSymbolicTrait as String] as? UInt32 ?? 0
      return s & CTFontSymbolicTraits.traitItalic.rawValue != 0
    }
    let styled = all.filter { isItalic($0) == italic }
    guard !styled.isEmpty else { throw CaptionPaintError("WebKit would slant \(name)") }
    let weighted = styled.map { ($0, cssWeight($0)) }
    let exact = weighted.filter { $0.1 == weight }
    let lighter = weighted.filter { $0.1 < weight }.sorted { $0.1 > $1.1 }, heavier = weighted.filter { $0.1 > weight }.sorted { $0.1 < $1.1 }
    let order = exact + (weight >= 400 && weight <= 500 ? heavier.filter { $0.1 <= 500 } + lighter + heavier.filter { $0.1 > 500 }
                         : weight < 400 ? lighter + heavier : heavier + lighter)
    guard let pick = order.first else { return nil }
    if weight >= 600 && pick.1 < 600 { throw CaptionPaintError("WebKit would embolden \(name)") }
    let f = CTFontCreateWithFontDescriptor(pick.0, size, nil)
    cache[key] = f
    return f
  }
}

// MARK: painting

private struct Painter {
  let list: CaptionDisplayList
  let ctx: CGContext
  let z: Double
  /// what WebKit rounds layout to: device pixels per composition px
  let dpr: Double
  var fonts: FontBook
  var children: [[Int]] = []

  /// A coordinate space WebKit paints in: the page's, or a transformed element's layer. `toComp` maps its px to
  /// composition px; a point at untransformed composition px p is at p − origin + sub in it. As WebKit places a
  /// transformed layer: its offset in the parent's space (plus the parent's carried subpixels) goes on a whole device
  /// pixel, and what that dropped is carried into the layer in layout units (1/64 px, truncated).
  struct Frame { var toComp: CGAffineTransform; var origin: CGPoint; var sub: CGPoint }
  var frames: [Frame] = [Frame(toComp: .identity, origin: .zero, sub: .zero)]
  var frameOf: [Int] = []
  let target: CaptionPainter.Target

  init(list: CaptionDisplayList, ctx: CGContext, z: Double, dpr: Double, fonts: FontBook, target: CaptionPainter.Target) {
    self.list = list; self.ctx = ctx; self.z = z; self.dpr = dpr; self.fonts = fonts; self.target = target
  }
  private func snap(_ v: Double) -> Double { Double(Float((v * dpr).rounded()) / Float(dpr)) }
  private static func layoutUnits(_ v: Double) -> Double { (v * 64).rounded(.towardZero) / 64 }

  mutating func paint() throws {
    let n = list.nodes
    guard let first = n.first, first.kind == "el" else { throw CaptionPaintError("empty") }
    children = Array(repeating: [], count: n.count)
    frameOf = Array(repeating: 0, count: n.count)
    for (i, node) in n.enumerated() {
      guard node.box.count == 4 else { throw CaptionPaintError("box") }
      if node.parent >= 0 { guard node.parent < i else { throw CaptionPaintError("order") }; children[node.parent].append(i) }
      let up = node.parent >= 0 ? frameOf[node.parent] : 0
      frameOf[i] = up
      guard node.kind == "el", let local = try CaptionPainter.transform(node) else { continue }
      let p = frames[up]
      let off = CGPoint(x: node.box[0] - p.origin.x + p.sub.x, y: node.box[1] - p.origin.y + p.sub.y)
      let snapped = CGPoint(x: snap(off.x), y: snap(off.y))
      let sub = CGPoint(x: off.x - Self.layoutUnits(snapped.x), y: off.y - Self.layoutUnits(snapped.y))
      let toParent = local.concatenating(CGAffineTransform(translationX: snapped.x, y: snapped.y))
      frames.append(Frame(toComp: toParent.concatenating(p.toComp), origin: CGPoint(x: node.box[0], y: node.box[1]), sub: sub))
      frameOf[i] = frames.count - 1
    }
    try context(0)
  }

  private func el(_ i: Int) -> CaptionDisplayList.Node { list.nodes[i] }
  private func shown(_ i: Int) -> Bool { el(i).kind == "text" || el(i).display != "none" }
  private func positioned(_ i: Int) -> Bool { (el(i).position ?? "static") != "static" }
  private func zIndex(_ i: Int) -> Int? { el(i).z.flatMap { Int($0) } }
  private func stacking(_ i: Int) -> Bool {
    let e = el(i)
    return (e.opacity ?? 1) < 1 || e.transform != "none" || e.translate != "none" || e.rotate != "none" || e.scale != "none"
      || (positioned(i) && zIndex(i) != nil)
  }
  private func atomicInline(_ i: Int) -> Bool { ["inline-block", "inline-flex", "inline-grid", "inline-table"].contains(el(i).display ?? "") }

  /// A stacking context (or an element painted as one), in CSS's order: its box, children at negative z, block
  /// backgrounds, inline content, positioned children and those at z 0 in tree order, then positive z.
  private mutating func context(_ i: Int) throws {
    guard shown(i) else { return }
    let opacity = el(i).opacity ?? 1
    if opacity <= 0 { return }
    if opacity < 1 { ctx.saveGState(); ctx.setAlpha(opacity); ctx.beginTransparencyLayer(auxiliaryInfo: nil) }
    try box(i)
    var neg: [(Int, Int)] = [], layer: [Int] = [], pos: [(Int, Int)] = [], blocks: [Int] = [], flow: [Int] = []
    func collect(_ p: Int) {
      for c in children[p] where shown(c) {
        if el(c).kind == "text" { flow.append(c); continue }
        if stacking(c) || positioned(c) {
          let zi = stacking(c) ? (zIndex(c) ?? 0) : 0
          if zi < 0 { neg.append((zi, c)) } else if zi > 0 { pos.append((zi, c)) } else { layer.append(c) }
        } else if atomicInline(c) { flow.append(c) } else {
          if !(el(c).display ?? "").hasPrefix("inline") { blocks.append(c) }
          collect(c)
        }
      }
    }
    collect(i)
    for (_, c) in neg.enumerated().sorted(by: { ($0.element.0, $0.offset) < ($1.element.0, $1.offset) }).map(\.element) { try context(c) }
    for b in blocks { try box(b) }
    for f in flow { if el(f).kind == "text" { try text(f) } else { try context(f) } }
    for c in layer { try context(c) }
    for (_, c) in pos.enumerated().sorted(by: { ($0.element.0, $0.offset) < ($1.element.0, $1.offset) }).map(\.element) { try context(c) }
    if opacity < 1 { ctx.endTransparencyLayer(); ctx.restoreGState() }
  }

  private func flat(_ t: CGAffineTransform) -> Bool { abs(t.a - 1) < 1e-9 && abs(t.d - 1) < 1e-9 && abs(t.b) < 1e-9 && abs(t.c) < 1e-9 }

  /// A point at untransformed composition px in node i's paint space.
  private func local(_ i: Int, _ x: Double, _ y: Double) -> CGPoint {
    let f = frames[frameOf[i]]
    return CGPoint(x: x - f.origin.x + f.sub.x, y: y - f.origin.y + f.sub.y)
  }

  /// Background and border of element i, on its rounded border box (edges on device pixels, as WebKit snaps a box).
  private mutating func box(_ i: Int) throws {
    let e = el(i)
    let bg = try CaptionPainter.color(e.background ?? "transparent")
    let bw = e.border ?? [0, 0, 0, 0]
    let hasBorder = bw.contains { $0 > 0 }
    guard bg.alpha > 0 || hasBorder else { return }
    let o = local(i, e.box[0], e.box[1])
    let x0 = snap(o.x), y0 = snap(o.y), x1 = snap(o.x + e.box[2]), y1 = snap(o.y + e.box[3])
    let r = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    let rad = e.radius ?? [0, 0, 0, 0]
    ctx.saveGState()
    ctx.concatenate(frames[frameOf[i]].toComp)
    let outer = rounded(r, rad)
    if bg.alpha > 0 { ctx.setFillColor(bg); ctx.addPath(outer); ctx.fillPath() }
    if hasBorder {
      let colors = try (e.borderColors ?? []).map { try CaptionPainter.color($0) }
      guard bw.allSatisfy({ $0 == bw[0] }), colors.count == 4, colors.allSatisfy({ $0 == colors[0] }) else { ctx.restoreGState(); throw CaptionPaintError("uneven border") }
      let inner = r.insetBy(dx: bw[0], dy: bw[0])
      ctx.addPath(outer); ctx.addPath(rounded(inner, rad.map { max(0, $0 - bw[0]) }))
      ctx.setFillColor(colors[0]); ctx.fillPath(using: .evenOdd)
    }
    ctx.restoreGState()
  }

  /// A rect with a circular radius per corner (top-left, top-right, bottom-right, bottom-left), scaled down as CSS does
  /// when they don't fit.
  private func rounded(_ r: CGRect, _ rad: [Double]) -> CGPath {
    guard rad.count == 4, rad.contains(where: { $0 > 0 }) else { return CGPath(rect: r, transform: nil) }
    let f = min(1, r.width / max(rad[0] + rad[1], 1e-9), r.width / max(rad[2] + rad[3], 1e-9), r.height / max(rad[0] + rad[3], 1e-9), r.height / max(rad[1] + rad[2], 1e-9))
    let tl = rad[0] * f, tr = rad[1] * f, br = rad[2] * f, bl = rad[3] * f
    let p = CGMutablePath()
    p.move(to: CGPoint(x: r.minX + tl, y: r.minY))
    p.addLine(to: CGPoint(x: r.maxX - tr, y: r.minY))
    if tr > 0 { p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.minY), tangent2End: CGPoint(x: r.maxX, y: r.minY + tr), radius: tr) }
    p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - br))
    if br > 0 { p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.maxX - br, y: r.maxY), radius: br) }
    p.addLine(to: CGPoint(x: r.minX + bl, y: r.maxY))
    if bl > 0 { p.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.maxY - bl), radius: bl) }
    p.addLine(to: CGPoint(x: r.minX, y: r.minY + tl))
    if tl > 0 { p.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.minX + tl, y: r.minY), radius: tl) }
    p.closeSubpath()
    return p
  }

  /// A blurred text-shadow as WebKit draws it on a device: the text's coverage where CG's shadow would put it (the
  /// offset truncated to whole device pixels), blurred by a Gaussian of `sigma` device pixels, in the shadow's colour.
  private func gaussianShadow(_ color: CGColor, offset v: CGSize, extra: Double, sigma: Double, glyphs: [CGGlyph], font: CTFont, xs: [Double], x: Double, baseline: Double) {
    let w = ctx.width, h = ctx.height
    guard sigma > 0, let mask = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue), let maskData = mask.data else { return }
    mask.setAllowsAntialiasing(true); mask.setShouldAntialias(true)
    mask.setAllowsFontSmoothing(false); mask.setShouldSmoothFonts(false)
    mask.setAllowsFontSubpixelPositioning(true); mask.setShouldSubpixelPositionFonts(true)
    mask.setAllowsFontSubpixelQuantization(true); mask.setShouldSubpixelQuantizeFonts(true)
    mask.translateBy(x: v.width.rounded(.towardZero), y: v.height.rounded(.towardZero))
    mask.concatenate(ctx.ctm)
    mask.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
    mask.setFillColor(gray: 1, alpha: 1)                                         // coverage as grey
    CTFontDrawGlyphs(font, glyphs, xs.map { CGPoint(x: x + $0, y: -(baseline + extra)) }, glyphs.count, mask)
    let r = max(1, Int((sigma * 3).rounded(.up)))
    var kernel = (-r...r).map { Float(exp(-Double($0 * $0) / (2 * sigma * sigma))) }
    let total = kernel.reduce(0, +)
    kernel = kernel.map { $0 / total }
    var blurred = [UInt8](repeating: 0, count: w * h)
    blurred.withUnsafeMutableBytes { out in
      var src = vImage_Buffer(data: maskData, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: mask.bytesPerRow)
      var dst = vImage_Buffer(data: out.baseAddress, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w)
      _ = vImageSepConvolve_Planar8(&src, &dst, nil, 0, 0, kernel, UInt32(kernel.count), kernel, UInt32(kernel.count), 0, 0, vImage_Flags(kvImageBackgroundColorFill))
    }
    // the blurred coverage as a mask, the shadow's colour filled through it (CG blends it as it would a CG shadow)
    let data = Data(blurred) as CFData
    guard let provider = CGDataProvider(data: data),
          let coverage = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                 bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider, decode: nil,
                                 shouldInterpolate: false, intent: .defaultIntent) else { return }
    ctx.saveGState()
    ctx.concatenate(ctx.ctm.inverted())                                        // the bitmap's own pixels
    let all = CGRect(x: 0, y: 0, width: w, height: h)
    ctx.clip(to: all, mask: coverage)
    ctx.setFillColor(color)
    ctx.fill(all)
    ctx.restoreGState()
  }

  /// A text run: its shadows (the last listed underneath), then the text.
  private mutating func text(_ i: Int) throws {
    let n = el(i)
    guard let s = n.text, let size = n.size, size > 0 else { return }
    let weight = Double(n.weight ?? "400") ?? (n.weight == "bold" ? 700 : 400)
    let font = try fonts.font(family: n.family ?? "", weight: weight, italic: (n.style ?? "normal") != "normal", size: size)
    var attrs: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): font]
    if !CaptionPainter.tuning.kerning { attrs[NSAttributedString.Key(kCTKernAttributeName as String)] = 0 }
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: attrs))
    var glyphs: [CGGlyph] = [], xs: [Double] = []
    let chars = Array(s.utf16)
    let ls = n.letterSpacing ?? 0, ws = n.wordSpacing ?? 0
    let want = CTFontCopyPostScriptName(font) as String
    for run in CTLineGetGlyphRuns(line) as! [CTRun] {
      let attrs = CTRunGetAttributes(run) as NSDictionary
      if let used = attrs[kCTFontAttributeName as String], CTFontCopyPostScriptName(used as! CTFont) as String != want {
        throw CaptionPaintError("a glyph from another font in \"\(s)\"")
      }
      let count = CTRunGetGlyphCount(run)
      var g = [CGGlyph](repeating: 0, count: count), p = [CGPoint](repeating: .zero, count: count), idx = [CFIndex](repeating: 0, count: count)
      CTRunGetGlyphs(run, CFRange(location: 0, length: count), &g)
      CTRunGetPositions(run, CFRange(location: 0, length: count), &p)
      CTRunGetStringIndices(run, CFRange(location: 0, length: count), &idx)
      for k in 0..<count {
        // WebKit's spacing: letter spacing after every character, word spacing after each space, both after kerning
        let before = idx[k]
        let spaces = chars[0..<before].filter { $0 == 0x20 || $0 == 0xA0 }.count
        glyphs.append(g[k]); xs.append(p[k].x + Double(before) * ls + Double(spaces) * ws)
      }
    }
    let frame = frames[frameOf[i]]
    let ascent = CTFontGetAscent(font)
    // WebKit's text box is ceil(ascent) + ceil(descent) tall, the baseline ceil(ascent) below its top
    let o = local(i, n.box[0], n.box[1] + ascent.rounded(.up))
    let x = o.x
    // a word that's its own layer (transformed, even by an identity left after a pop) has its baseline rounded to a
    // device pixel of the layer, in layout units; text in the flow keeps it as laid out. CG then puts the glyphs on whole
    // device pixels (x floored, y ceiled), so which side of a pixel the baseline falls on decides the row
    let ownLayer = n.parent > 0 && frameOf[i] != frameOf[el(n.parent).parent]
    let baseline = ownLayer ? snap(Self.layoutUnits(o.y)) : o.y
    ctx.saveGState()
    ctx.concatenate(frame.toComp)
    func draw(_ color: CGColor, dx: Double, dy: Double) {
      ctx.setFillColor(color)
      var pos = xs.map { CGPoint(x: x + $0 + dx, y: -(baseline + dy)) }       // text space is flipped back to y up
      let m = ctx.ctm
      if target == .device && m.b == 0 && m.c == 0 {
        // CG floors a glyph's device y (y up); WebKit on a device sends one exactly on the boundary to the pixel below
        pos = pos.map { p in
          let d = CGPoint(x: p.x, y: -p.y).applying(m)
          let back = CGPoint(x: d.x, y: (d.y - 1e-5).rounded(.down)).applying(m.inverted())
          return CGPoint(x: back.x, y: -back.y)
        }
      }
      CTFontDrawGlyphs(font, glyphs, pos, glyphs.count, ctx)
    }
    ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
    if CaptionPainter.tuning.logY {
      let d = CGPoint(x: x, y: baseline).applying(frame.toComp)
      FileHandle.standardError.write("[native y] \(s) comp \(d.y) dev \(d.y * z) local \(o.y) top \(n.box[1]) asc \(ascent)\n".data(using: .utf8)!)
    }
    let fill = try CaptionPainter.color(n.color)
    let shadows = try CaptionPainter.shadows(n.shadow)
    for sh in shadows.reversed() where sh.color.alpha > 0 {
      if sh.blur <= 0 { draw(sh.color, dx: sh.x, dy: sh.y); continue }      // a hard shadow: the text again, offset
      let m = ctx.ctm
      let A = m.a * m.a + m.b * m.b, B = m.a * m.c + m.b * m.d, C = m.c * m.c + m.d * m.d
      let small = (0.5 * ((A + C) - ((A - C) * (A - C) + 4 * B * B).squareRoot())).squareRoot()
      let linear = CGAffineTransform(a: m.a, b: m.b, c: m.c, d: m.d, tx: 0, ty: 0)
      ctx.saveGState()
      // as WebKit's ShadowApplier: the text drawn below its clip by 2 × (the text box grown by the shadow's extent
      // and 3 text heights) + the shadow's y and radius, its CG shadow offset back up. CG truncates a shadow offset to
      // whole device pixels (WebKit nudges it by 1/128 so it truncates to the intended one), so the shadow lands on
      // the device pixel grid of that offset, not exactly at its CSS offset
      let h = n.box[3], extent = (sh.blur * 1.4).rounded()
      let extra = 2 * (h + 2 * (extent + 3 * h)) + max(0, sh.y) + sh.blur
      var v = CGSize(width: sh.x, height: sh.y - extra).applying(linear)
      v.width += v.width > 0 ? 1.0 / 128 : v.width < 0 ? -1.0 / 128 : 0
      v.height += v.height > 0 ? 1.0 / 128 : v.height < 0 ? -1.0 / 128 : 0
      if target == .device && sh.blur * small >= 2 {        // a small blur (spotlight's 1 px) still matches CG's shadow
        ctx.restoreGState()
        gaussianShadow(sh.color, offset: v, extra: extra, sigma: sh.blur * small / 2, glyphs: glyphs, font: font, xs: xs, x: x, baseline: baseline)
        continue
      }
      ctx.setShadow(offset: v, blur: sh.blur * small * CaptionPainter.tuning.blur, color: sh.color)
      draw(sh.color, dx: 0, dy: extra)
      ctx.restoreGState()
    }
    draw(fill, dx: 0, dy: 0)
    ctx.restoreGState()
  }
}
