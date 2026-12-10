// Bold and Italic on a text with a Background. They're drawn with a box as without one, and two things that were wrong
// now aren't: a bold thickened by a stroke (a font with no heavier face) drew that stroke in black, a dark ring round
// light letters; and the box didn't take in an italic line's lean at its top right.
import Testing
import Foundation
import CoreGraphics
@testable import VideoAgentCore

@Suite struct TextBoldItalicBoxTests {
  /// `text` in Archivo Black (no heavier face: its bold is a stroke) with `look`: alpha, colours, width.
  static func picture(_ text: String, _ look: Cover.Look, _ type: EditDocument.Typography?) throws -> Drawn {
    var l = Cover.Layer(kind: .text, size: 0.1, text: text)
    l.font = "Archivo Black"
    let made = try #require(CoverText.draw(l, look: look, frameWidth: 1080, type: type))
    return (try #require(CoverTests.alpha(made.image)), try #require(CoverTests.pixels(made.image)), made.image.width)
  }
  typealias Drawn = (a: [UInt8], px: [(r: UInt8, g: UInt8, b: UInt8)], w: Int)
  /// How many seen pixels are dark (a ring), and how many solid white (the letters).
  static func dark(_ d: Drawn) -> Int {
    var n = 0
    for k in d.a.indices where d.a[k] > 200 {
      let p = d.px[k], sum = Int(p.r) + Int(p.g) + Int(p.b)
      if sum < 240 { n += 1 }
    }
    return n
  }
  static func white(_ d: Drawn) -> Int {
    var n = 0
    for k in d.a.indices where d.a[k] > 250 {
      let p = d.px[k]
      if p.r > 240, p.g > 240, p.b > 240 { n += 1 }
    }
    return n
  }
  static func boxed(pad: [Double] = [0.22, 0.08]) -> Cover.Look {
    var look = Cover.Look(fill: "#ffffff"); look.box = "#ff0000"; look.boxPad = pad
    return look
  }

  /// White bold letters on a red box: nothing dark round them (it was the stroke's default black).
  @Test func aThickenedBoldIsTheLettersColour() throws {
    var bold = EditDocument.Typography(); bold.bold = true
    let d = try Self.picture("EDITOR", Self.boxed(), bold)
    let dark = Self.dark(d), white = Self.white(d)
    let plainDark = Self.dark(try Self.picture("EDITOR", Self.boxed(), nil))
    #expect(dark <= plainDark + 50, "\(dark) dark px round the bold letters, \(plainDark) round the plain ones")
    // and it's still heavier than the plain letters
    let plainWhite = Self.white(try Self.picture("EDITOR", Self.boxed(), nil))
    #expect(white > plainWhite + plainWhite / 20, "bold \(white) white px, plain \(plainWhite)")
  }

  /// With no room at the sides, an italic line's letters stay inside its box: none of their white pixels sit right of
  /// the red.
  @Test func theBoxTakesInTheLean() throws {
    var italic = EditDocument.Typography(); italic.italic = true
    let d = try Self.picture("IHI", Self.boxed(pad: [0, 0.08]), italic)
    let h = d.px.count / d.w
    var boxRight = -1, inkRight = -1
    for y in 0..<h { for x in 0..<d.w {
      let k = y * d.w + x
      guard d.a[k] > 250 else { continue }
      let p = d.px[k]
      if p.r > 230, p.g < 40, p.b < 40 { boxRight = max(boxRight, x) }
      if p.r > 240, p.g > 240, p.b > 240 { inkRight = max(inkRight, x) }
    } }
    #expect(boxRight > 0 && inkRight > 0)
    #expect(inkRight <= boxRight, "the letters reach \(inkRight), the box \(boxRight)")
  }

  /// A word of its own colour in a thickened bold has no dark ring either (it's drawn by the runs' own pass); and
  /// only an italic line's box gets the room for the lean (one line plain, one italic: the plain one's box is as wide
  /// as before).
  @Test func aRunsColourAndAPlainLineBesideAnItalicOne() throws {
    var bold = EditDocument.Typography(); bold.bold = true
    var run = EditDocument.Typography.Run(line: 0, from: 0, to: 3); run.color = "#ffff00"
    bold.runs = [run]
    let plainDark = Self.dark(try Self.picture("EDITOR", Self.boxed(), nil))
    #expect(Self.dark(try Self.picture("EDITOR", Self.boxed(), bold)) <= plainDark + 50)
    var second = EditDocument.Typography(); second.runs = [EditDocument.Typography.Run(line: 1, from: 0, to: 3)]
    second.runs?[0].italic = true
    #expect(!CoverText.leans(second, line: 0) && CoverText.leans(second, line: 1))
  }
}
