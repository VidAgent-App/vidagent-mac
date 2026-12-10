import Testing
import Foundation
import CoreGraphics
@testable import VideoAgentCore

/// A text's fill faded on its own, its outline kept, so a word can be only its outline (a hollow copy of a title in front
/// of a cut-out person). Drawn by CoverText, which the preview and the saved video both use.
@Suite struct TextFillOpacityTests {
  static let outlined = Cover.Look(fill: "#ffffff", outline: 0.08, outlineColor: "#ff0000")

  /// "HOLLOW" drawn in `look`: how many of its pixels are solid white (the fill), solid red (the outline), and seen at all.
  static func counts(_ look: Cover.Look) throws -> (white: Int, red: Int, seen: Int, faint: Int) {
    let d = try TextGlowStylesTests.drawn(look, "HOLLOW")
    var white = 0, red = 0, seen = 0, faint = 0
    for (p, a) in zip(d.px, d.a) {
      if a > 8 { seen += 1 }
      if a == 255 && p.r > 245 && p.g > 245 && p.b > 245 { white += 1 }
      if a == 255 && p.r > 230 && p.g < 30 && p.b < 30 { red += 1 }
      if a > 90 && a < 170 && p.r > 100 && p.g > 100 { faint += 1 }     // (premultiplied white at about half)
    }
    return (white, red, seen, faint)
  }

  @Test func atZeroTheLettersAreHollowAndTheOutlineStays() throws {
    let whole = try Self.counts(Self.outlined)
    var hollow = Self.outlined; hollow.fillOpacity = 0
    let h = try Self.counts(hollow)
    #expect(whole.white > 2000, "the white letters: \(whole.white) px")
    #expect(h.white == 0, "at 0 no white fill: \(h.white) px")
    #expect(h.red >= whole.red, "the red outline all there, a ring round the letters (\(h.red) px, filled \(whole.red))")
    #expect(h.seen < whole.seen - whole.white / 2, "the letters' insides see-through: \(h.seen) px seen, filled \(whole.seen)")
    // half: the fill at half strength, the outline whole
    var half = Self.outlined; half.fillOpacity = 0.5
    let f = try Self.counts(half)
    #expect(f.white == 0 && f.faint > whole.white / 2 && f.red >= whole.red, "at 0.5 a half-seen fill: \(f.faint) px, outline \(f.red)")
  }

  /// The shadow and the glow are drawn from the letters as they were, not from the faded fill.
  @Test func theShadowAndGlowStay() throws {
    var shaded = Cover.Look(fill: "#ffffff", outline: 0.06, outlineColor: "#000000", shadow: [0.1, 0.1, 0.05], shadowColor: "#0000ff")
    let before = try Self.counts(shaded)
    shaded.fillOpacity = 0
    let after = try Self.counts(shaded)
    #expect(after.seen > (before.seen - before.white) * 8 / 10, "the shadow and outline still seen: \(after.seen) px of \(before.seen)")
    var glowing = Cover.Look(fill: "#ffffff", glow: 0.4, glowColor: nil)
    let lit = try Self.counts(glowing)
    glowing.fillOpacity = 0
    let glowOnly = try Self.counts(glowing)
    #expect(glowOnly.white == 0 && glowOnly.seen > (lit.seen - lit.white) / 2, "the glow, in the fill's colour, kept: \(glowOnly.seen) of \(lit.seen)")
  }

  /// Set in Styles › Text on a text: kept in its look, saved and read back, and out of range kept to 0–1.
  @Test func itsSavedWithTheTextsLook() throws {
    var c = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 4.0]]])
    let made = c.addText(["HOLLOW"], size: 120, top: 800, at: 0, length: 3)
    let i = try #require(made)
    c.changeTextLook(i) { $0.outline = 0.08; $0.outlineColor = "#ff0000"; $0.fillOpacity = 0 }
    let saved = c.apply(to: ["pieces": [["clip": "A", "in": 0.0, "out": 4.0]]])
    let look = (saved["texts"] as? [[String: Any]])?.first?["look"] as? [String: Any]
    #expect(look?["fillOpacity"] as? Double == 0, "\(String(describing: look))")
    let back = TimelineCut(edit: saved)
    #expect(back.texts.first?.currentLook.fillOpacity == 0)
    var wild = Self.outlined; wild.fillOpacity = 7
    #expect(wild.bounded.fillOpacity == 1)
  }

  /// Selected words alone (Styles › Text › Opacity with words picked): those hollow, the rest filled, the outline
  /// round all of them; a word's own share times the text's.
  @Test func selectedWordsAloneGoHollow() throws {
    var l = Cover.Layer(kind: .text, size: 0.1, text: "FULL HOLLOW")
    l.font = "Archivo Black"
    func drawn(_ type: EditDocument.Typography?, _ look: Cover.Look = Self.outlined) throws -> (white: Int, red: Int) {
      let made = try #require(CoverText.draw(l, look: look, frameWidth: 1080, type: type))
      let a = try #require(CoverTests.alpha(made.image)), px = try #require(CoverTests.pixels(made.image))
      var white = 0, red = 0
      for (p, al) in zip(px, a) {
        if al == 255 && p.r > 245 && p.g > 245 && p.b > 245 { white += 1 }
        if al == 255 && p.r > 230 && p.g < 30 && p.b < 30 { red += 1 }
      }
      return (white, red)
    }
    let whole = try drawn(nil)
    var type = EditDocument.Typography()
    var run = EditDocument.Typography.Run(line: 0, from: 5, to: 11); run.fillOpacity = 0
    type.runs = [run]
    let one = try drawn(type)
    #expect(one.white > whole.white / 4 && one.white < whole.white * 3 / 4, "FULL filled, HOLLOW not: \(one.white) of \(whole.white) white px")
    #expect(one.red >= whole.red * 9 / 10, "the outline round all of it: \(one.red) of \(whole.red)")
    #expect(!run.isPlain && !type.isEmpty, "a word with only a fill opacity is kept")
  }

  /// "FULL HOLLOW" in `look` (with `type`): its alpha and colours.
  static func picture(_ look: Cover.Look, _ type: EditDocument.Typography? = nil) throws -> (a: [UInt8], px: [(r: UInt8, g: UInt8, b: UInt8)], w: Int) {
    var l = Cover.Layer(kind: .text, size: 0.1, text: "FULL HOLLOW")
    l.font = "Archivo Black"
    let made = try #require(CoverText.draw(l, look: look, frameWidth: 1080, type: type))
    return (try #require(CoverTests.alpha(made.image)), try #require(CoverTests.pixels(made.image)), made.image.width)
  }

  /// At half, with a red outline and a shadow under it: the letters half seen, white (not pink: the outline's copy of
  /// the letters, under the fill, mustn't show through it), and the same in the save's three passes laid together.
  @Test func atHalfTheLettersAreHalfSeenAndUntinted() throws {
    var look = Cover.Look(fill: "#ffffff", outline: 0.06, outlineColor: "#ff0000", shadow: [0.06, 0.06, 0], shadowColor: "#000000")
    look.fillOpacity = 0.5
    let d = try Self.picture(look)
    var half = 0, pink = 0
    for (p, a) in zip(d.px, d.a) where a > 100 && a < 160 {
      // (premultiplied: white at half is about 128 each)
      if abs(Int(p.r) - Int(p.g)) < 16 && abs(Int(p.g) - Int(p.b)) < 16 && p.r > 100 { half += 1 }
      if Int(p.r) > Int(p.g) + 40 { pink += 1 }
    }
    #expect(half > 2000, "the letters at half, white: \(half) px")
    #expect(pink < half / 10, "not tinted by the outline under them: \(pink) pink px of \(half)")
  }

  /// A box behind the lines stays whole: at 0 it shows inside the letters, where it was under them.
  @Test func theBoxBehindStays() throws {
    var look = Cover.Look(fill: "#ffffff", outline: 0.04, outlineColor: "#000000"); look.box = "#0000ff"; look.boxPad = [0.3, 0.1]
    let filled = try Self.picture(look)
    look.fillOpacity = 0
    let hollow = try Self.picture(look)
    func blue(_ d: (a: [UInt8], px: [(r: UInt8, g: UInt8, b: UInt8)], w: Int)) -> Int { zip(d.px, d.a).filter { $0.1 > 250 && $0.0.b > 230 && $0.0.r < 40 && $0.0.g < 90 }.count }
    #expect(blue(hollow) > blue(filled) + 2000, "the box seen inside the hollow letters: \(blue(hollow)) blue px, filled \(blue(filled))")
    #expect(hollow.a.filter { $0 < 8 }.count <= filled.a.filter { $0 < 8 }.count, "no holes through the box")
  }

  /// A gradient fill and an underline with one word hollow: that word's fill and underline go, the other's stay.
  @Test func aWordGoesHollowOnAGradientAndItsUnderlineWithIt() throws {
    var look = Cover.Look(outline: 0.04, outlineColor: "#000000"); look.gradient = ["#ff0000", "#ffff00"]
    var type = EditDocument.Typography(); type.underline = true
    let whole = try Self.picture(look, type)
    var run = EditDocument.Typography.Run(line: 0, from: 5, to: 11); run.fillOpacity = 0
    type.runs = [run]
    let one = try Self.picture(look, type)
    func lit(_ d: (a: [UInt8], px: [(r: UInt8, g: UInt8, b: UInt8)], w: Int), _ x0: Double, _ x1: Double) -> Int {
      var n = 0
      for (k, (p, a)) in zip(d.px, d.a).enumerated() where a == 255 && p.r > 200 {
        let x = Double(k % d.w) / Double(d.w)
        if x >= x0 && x < x1 { n += 1 }
      }
      return n
    }
    // (FULL is about the left 40 %, HOLLOW the right 55 %)
    #expect(lit(one, 0, 0.35) > lit(whole, 0, 0.35) * 9 / 10, "FULL's gradient as it was: \(lit(one, 0, 0.35)) of \(lit(whole, 0, 0.35))")
    #expect(lit(one, 0.5, 1) < lit(whole, 0.5, 1) / 10, "HOLLOW's gradient and underline gone: \(lit(one, 0.5, 1)) of \(lit(whole, 0.5, 1))")
  }
}

