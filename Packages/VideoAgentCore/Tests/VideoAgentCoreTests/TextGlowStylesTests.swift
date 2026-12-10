import Testing
import Foundation
import CoreGraphics
import CoreImage
@testable import VideoAgentCore

/// Styles › Glow's two styles: the soft halo every glow had, and the rayed one, streaks of the glow's colour fanning
/// out from the text's middle (`Cover.Look.glowStyle` "rays"). Drawn by CoverText, which the preview and the saved
/// video both use; kept through a copy, Apply to all and keyframes as the glow is.
@Suite struct TextGlowStylesTests {
  /// "GLOWING" in a look, at a 1080-wide frame: the picture, its alpha and colours (top row first), and its margin.
  static func drawn(_ look: Cover.Look, _ words: String = "GLOWING") throws -> (img: CGImage, a: [UInt8], px: [(r: UInt8, g: UInt8, b: UInt8)], margin: Double) {
    var l = Cover.Layer(kind: .text, size: 0.1, text: words)
    l.font = "Archivo Black"
    let made = try #require(CoverText.draw(l, look: look, frameWidth: 1080))
    return (made.image, try #require(CoverTests.alpha(made.image)), try #require(CoverTests.pixels(made.image)), made.margin)
  }
  static let soft = Cover.Look(fill: "#ffffff", glow: 0.45, glowColor: "#ff2d92")
  static var rayed: Cover.Look { var l = soft; l.glowStyle = Cover.Look.glowRays; return l }

  /// Alpha round a circle about the picture's middle, `r` px out, at `n` evenly spaced angles.
  static func ring(_ d: (img: CGImage, a: [UInt8], px: [(r: UInt8, g: UInt8, b: UInt8)], margin: Double), _ r: Double, _ n: Int = 180) -> [Int] {
    let w = d.img.width, h = d.img.height, cx = Double(w) / 2, cy = Double(h) / 2
    return (0..<n).compactMap { k in
      let t = Double(k) / Double(n) * 2 * .pi
      let x = Int(cx + r * cos(t)), y = Int(cy + r * sin(t))
      return x >= 0 && x < w && y >= 0 && y < h ? Int(d.a[y * w + x]) : nil
    }
  }

  @Test func theRayedGlowStreaksOutFarPastTheSoftOne() throws {
    let soft = try Self.drawn(Self.soft), rayed = try Self.drawn(Self.rayed)
    // the room round the words grows for the streaks (out to `rayReach` times as far from the middle as the letters)
    #expect(rayed.margin > soft.margin * 1.5, "the rayed picture's margin \(rayed.margin), the soft one's \(soft.margin)")
    // past the end of the word along its line, where the soft glow has long faded, the streaks are still lit
    let w = rayed.img.width, h = rayed.img.height
    let half = Double(soft.img.width) / 2 - soft.margin           // the word's half width
    let out = Int(Double(w) / 2 + half * 1.35), row = h / 2
    let lit = (row - 20...row + 20).map { Int(rayed.a[$0 * w + out]) }.max() ?? 0
    #expect(lit > 25, "the streaks reach a third past the word's end: alpha \(lit)")
    let softOut = Int(Double(soft.img.width) / 2 + half * 1.35)
    if softOut < soft.img.width {
      let faded = (soft.img.height / 2 - 20...soft.img.height / 2 + 20).map { Int(soft.a[$0 * soft.img.width + softOut]) }.max() ?? 0
      #expect(faded < 8, "the soft glow has faded there: alpha \(faded)")
    }
    // round the word, out past its letters, they're streaks: lit rays with dark gaps between, not an even halo
    let around = Self.ring(rayed, half * 1.15)
    let bright = around.max() ?? 0, gap = around.min() ?? 0
    #expect(bright > 40 && Double(gap) < Double(bright) * 0.35, "streaks and gaps round the word: \(gap)–\(bright)")
    // in the glow's colour (magenta: red and blue, little green), where they're lit enough to tell
    let colours = zip(rayed.px, rayed.a).filter { $0.1 > 90 && $0.1 < 200 }.map(\.0)    // (premultiplied: dim ones can't tell)
    #expect(!colours.isEmpty && colours.filter { Int($0.r) > Int($0.g) + 60 && Int($0.b) > Int($0.g) + 20 }.count > colours.count * 8 / 10, "the streaks are the glow's colour")
    // the words stay white over them
    let solid = zip(rayed.px, rayed.a).filter { $0.1 == 255 && $0.0.r > 250 && $0.0.g > 250 && $0.0.b > 250 }
    #expect(solid.count > 500, "the white words: \(solid.count) px")
  }

  @Test func strengthLengthensTheStreaks() throws {
    func reach(_ g: Double) throws -> Int {
      var l = Self.rayed; l.glow = g
      let d = try Self.drawn(l)
      let w = d.img.width, row = d.img.height / 2
      // the furthest lit pixel along the word's line, from the middle out to the right
      return (w / 2..<w).last { x in (row - 10...row + 10).contains { d.a[$0 * w + x] > 20 } }.map { $0 - w / 2 } ?? 0
    }
    let low = try reach(0.2), high = try reach(0.9)
    #expect(high > low + 80, "longer streaks at a higher strength: \(low) px, then \(high) px from the middle")
    #expect(Cover.Look.rayReach(0) == 0 && Cover.Look.rayReach(9) == 2.4 && Cover.Look.rayReach(.nan) == 0)
  }

  @Test func aWideTitleAtFullStrengthStillDrawsAt4K() throws {
    // (a picture is at most 16 384 px a side: the rays' room is capped so a big title doesn't vanish from a 4K save)
    var l = Cover.Layer(kind: .text, size: 0.2, text: "GLOWING TEXT")
    l.font = "Archivo Black"
    var look = Self.rayed; look.glow = 2
    let made = try #require(CoverText.draw(l, look: look, frameWidth: 4320), "the rayed title wasn't drawn")
    #expect(made.image.width < 16_384 && made.image.height < 16_384)
  }

  @Test func aStyleItDoesntKnowIsDrawnSoft() throws {
    var odd = Self.soft; odd.glowStyle = "stars"
    let soft = try Self.drawn(Self.soft), other = try Self.drawn(odd)
    #expect(soft.margin == other.margin && soft.a == other.a, "an unknown style draws the soft glow, pixel for pixel")
    // rays with no glow draw nothing more than the words
    var bare = Cover.Look(fill: "#ffffff"); let plain = try Self.drawn(bare)
    bare.glowStyle = Cover.Look.glowRays
    let none = try Self.drawn(bare)
    #expect(plain.a == none.a, "no glow, no rays")
  }

  @Test func theStyleIsSavedAndKeptThroughACopyAndKeyframes() throws {
    var cut = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 6.0]]])
    let added = cut.addText(["Glowing"], size: 70, top: 300, at: 1)
    let i = try #require(added)
    cut.changeTextLook(i) { $0.glow = 0.43; $0.glowColor = "#bf5af2"; $0.glowStyle = Cover.Look.glowRays }
    // saved and read back
    let saved = cut.apply(to: ["pieces": [["clip": "A", "in": 0.0, "out": 6.0]]])
    let look = ((saved["texts"] as? [[String: Any]])?.first?["look"] as? [String: Any])
    #expect(look?["glowStyle"] as? String == "rays" && look?["glow"] as? Double == 0.43)
    let back = TimelineCut(edit: saved)
    #expect(back.texts[0].look?.glowStyle == Cover.Look.glowRays)
    // a copy, and the look laid on another text (Apply to all, the strip) carry it
    let copied = cut.duplicateText(i)
    let copy = try #require(copied)
    #expect(cut.texts[copy].look?.glowStyle == Cover.Look.glowRays)
    let added2 = cut.addText(["Other"], size: 70, top: 600, at: 2)
    let other = try #require(added2)
    cut.setTextLook(other, cut.texts[i].look)
    #expect(cut.texts[other].currentLook.glowStyle == Cover.Look.glowRays)
    // keyframed, the text drawn at any moment keeps it
    let keyed = cut.addLayerKeyframe(.text(i), at: 1.5)
    #expect(keyed)
    _ = cut.setTextSize(i, 120, at: 2.5)
    let shown = try #require(cut.textShown(i, at: 2.0))
    #expect(shown.currentLook.glowStyle == Cover.Look.glowRays && TimelineCut.textBlock(shown).resolvedLook.glowStyle == Cover.Look.glowRays)
    // a strength or colour changed later leaves the style; Glow's None (the app takes all three off) leaves none
    cut.changeTextLook(i) { $0.glow = 0.9 }
    #expect(cut.texts[i].look?.glowStyle == Cover.Look.glowRays)
    // the text's drawing is told apart from the soft one's (the drawn texts are cached by what's drawn)
    var softer = cut.texts[i]; softer.look?.glowStyle = nil
    #expect(Graphics.textPictureKey(TimelineCut.textBlock(softer)) != Graphics.textPictureKey(TimelineCut.textBlock(cut.texts[i])))
  }

  /// A picture's pixels as light (linear, white 1; premultiplied), top row first: [r, g, b, a] each.
  static func light(_ img: CGImage) -> [[Float]] {
    let w = img.width, h = img.height
    var px = [Float](repeating: 0, count: w * h * 4)
    let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
    CIContext(options: [.workingColorSpace: space]).render(CIImage(cgImage: img), toBitmap: &px, rowBytes: w * 16, bounds: CGRect(x: 0, y: 0, width: w, height: h), format: .RGBAf, colorSpace: space)
    return (0..<(w * h)).map { i in Array(px[i * 4..<i * 4 + 4]) }
  }

  /// In an HDR save a glow is drawn brighter than white (Graphics.hdrGlowLight): the text drawn in three passes, the part
  /// under its glow, the glow, the part over it (CoverText.Pass), laid as one with the glow that many times as bright.
  /// Laid at its own light the three are the text drawn whole; brighter, the glow runs past white in its own colour while
  /// the letters stay white, for the soft glow and the rayed one.
  @Test func aGlowDrawnBrighterThanWhiteKeepsItsColourAndTheLettersWhite() throws {
    var boxed = Self.soft; boxed.box = "#203040"; boxed.outline = 0.06; boxed.outlineColor = "#000000"; boxed.shadow = [0.05, 0.05, 0.1]
    var deep = Self.rayed; deep.depth = 0.05; deep.depthColor = "#402080"; deep.haze = 0.3; deep.fill = "#ffffff80"
    deep.shadows = [Cover.Look.Shade(x: 0.04, y: 0.06, blur: 0.05, color: "#00000099")]
    for (name, look) in [("soft", Self.soft), ("rayed", Self.rayed), ("boxed, outlined, shadowed", boxed), ("deep, hazy, see-through, rayed", deep)] {
      var l = Cover.Layer(kind: .text, size: 0.1, text: "GLOWING")
      l.font = "Archivo Black"
      func pass(_ p: CoverText.Pass) -> (image: CGImage, margin: Double)? { CoverText.draw(l, look: look, frameWidth: 1080, pass: p) }
      let whole = try #require(pass(.all)), over = try #require(pass(.overGlow))
      let same = try #require(Graphics.litGlow(under: pass(.underGlow), glow: pass(.glow), over: over, light: 1))
      let lit = try #require(Graphics.litGlow(under: pass(.underGlow), glow: pass(.glow), over: over, light: Graphics.hdrGlowLight))
      #expect(same.image.width == whole.image.width && same.image.height == whole.image.height && same.margin == whole.margin, "\(name): the same size and place")
      let a = Self.light(whole.image), b = Self.light(same.image), c = Self.light(lit.image), top = Self.light(over.image)
      let below = Self.light(try #require(pass(.underGlow)).image)
      // laid at its own light: the whole text (each pass's rounding to 8 bits apart: up to 3 levels where three lie
      // see-through over each other)
      let alphaApart = zip(a, b).map { abs($0[3] - $1[3]) }.max() ?? 1
      let colourApart = zip(a, b).map { p, q in (0..<3).map { abs(p[$0] - q[$0]) }.max()! }
      #expect(alphaApart < 0.016, "\(name): the passes' alpha against the whole's, at most \(alphaApart) apart")
      #expect(colourApart.reduce(0, +) / Float(colourApart.count) < 0.002 && colourApart.max()! < 0.03, "\(name): the passes' colours against the whole's, \(colourApart.reduce(0, +) / Float(colourApart.count)) on average, at most \(colourApart.max()!)")
      // brighter: the glow past white, the glow's colour (pink: red over green) where it's lit, never past HLG's peak
      // (where the glow lies alone: the boxed look's lies over its box, the passes check above is what it's here for)
      let glowOnly = c.indices.filter { top[$0][3] < 0.01 && below[$0][3] < 0.01 && c[$0][3] > 0.2 }
      if look.box == nil && look.depth == nil {
        let brightest = glowOnly.map { c[$0][0] / c[$0][3] }.max() ?? 0
        #expect(brightest > 2, "\(name): the glow's red at most \(brightest) of white")
        #expect(brightest <= Float(Graphics.hdrGlowLight) + 0.01, "\(name): no brighter than its colour \(Graphics.hdrGlowLight) times: \(brightest)")
        let pink = glowOnly.filter { c[$0][0] / c[$0][3] > 1 }
        #expect(!pink.isEmpty && pink.allSatisfy { c[$0][0] > 3 * c[$0][1] }, "\(name): the glow keeps its colour past white")
      }
      // the letters, where the part over the glow covers it, exactly as in the whole
      // (see-through letters show the brighter glow through them, as they should)
      let letters = look.fill == "#ffffff80" ? [] : c.indices.filter { top[$0][3] > 0.999 }
      #expect(look.fill == "#ffffff80" || letters.count > 2000, "\(name): \(letters.count) px of letters")
      #expect(letters.allSatisfy { i in (0..<4).allSatisfy { abs(c[i][$0] - a[i][$0]) < 0.004 } }, "\(name): the letters as the whole has them")
      // and where the glow is
      #expect(glowOnly.allSatisfy { abs(c[$0][3] - a[$0][3]) < 0.01 }, "\(name): the glow as see-through as before")
    }
  }

  /// Ordinary saves and pictures never draw a glow brighter: a text block's picture at its own light is the one drawn
  /// whole, to the byte.
  @Test func aTextsPictureAtItsOwnLightIsDrawnWhole() throws {
    let b = try JSONDecoder().decode(EditDocument.TextBlock.self, from: Data(##"{"lines": ["GLOW"], "size": 120, "top": 500, "from": 0, "to": 6, "look": {"fill": "#ffffff", "glow": 0.43, "glowColor": "#bf5af2", "glowStyle": "rays"}}"##.utf8))
    let plain = try #require(Graphics.textBlock(b, frameW: 1080)), own = try #require(Graphics.textBlock(b, frameW: 1080, glowLight: 1))
    var l = Cover.Layer(kind: .text, size: b.size / 1080, text: "GLOW")
    l.font = b.font; l.align = b.align
    let whole = try #require(CoverText.draw(l, look: b.resolvedLook, frameWidth: 1080))
    func bytes(_ i: CGImage) -> Data? { i.dataProvider?.data as Data? }
    #expect(bytes(plain.image) != nil && bytes(plain.image) == bytes(whole.image) && bytes(own.image) == bytes(whole.image))
    #expect(plain.image.bitsPerComponent == 8)
    let lit = try #require(Graphics.textBlock(b, frameW: 1080, glowLight: Graphics.hdrGlowLight))
    #expect(lit.origin == plain.origin && lit.image.width == plain.image.width && lit.image.bitsPerComponent == 16)
    // a fill with a stencil picture cuts through what's under its letters, which drawn apart it can't: drawn whole, its
    // glow at its own colour
    var torn = b; torn.look?.texture = "torn-paper-strip"; torn.look?.textureBlend = "mask"
    let tornWhole = try #require(Graphics.textBlock(torn, frameW: 1080)), tornLit = try #require(Graphics.textBlock(torn, frameW: 1080, glowLight: Graphics.hdrGlowLight))
    #expect(bytes(tornLit.image) != nil && bytes(tornLit.image) == bytes(tornWhole.image))
  }
}
