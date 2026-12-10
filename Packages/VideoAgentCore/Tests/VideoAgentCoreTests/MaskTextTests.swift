import Testing
import Foundation
import CoreGraphics
import CoreImage
@testable import VideoAgentCore

/// Mask › Text: a clip, photo or overlay shows only inside the letters of some words, sized, placed, turned and
/// keyframed as the other shapes, Feather and Invert too. ShapeMasks draws it for the preview and the saved video alike.
@Suite struct MaskTextTests {
  static let ctx = CIContext()
  /// The coverage's alpha (0–255) at a point of a picture of `size`, y down.
  static func alpha(_ m: EditDocument.ShapeMask, _ size: CGSize, _ p: CGPoint) throws -> Int {
    let c = try #require(ShapeMasks.coverage(m, size: size))
    let img = try #require(ctx.createCGImage(c, from: CGRect(origin: .zero, size: size)))
    return ShapeMaskTests.pixel(img, Int(p.x), Int(p.y)).last ?? 0
  }

  @Test func thePictureShowsOnlyInsideTheLetters() throws {
    let size = CGSize(width: 400, height: 400)
    let o = EditDocument.ShapeMask(kind: "text", w: 0.5, h: 0.5, text: "O", font: "Archivo Black")
    let mid = CGPoint(x: 200, y: 200)
    // the O's hole is clear, its ring shows, outside it is clear
    #expect(try Self.alpha(o, size, mid) < 20, "the O's hole")
    let ring = try (100...200).map { try Self.alpha(o, size, CGPoint(x: CGFloat($0), y: 200)) }
    #expect(ring.contains { $0 > 235 }, "the O's ring shows: \(ring.max() ?? 0)")
    #expect(try Self.alpha(o, size, CGPoint(x: 20, y: 20)) < 20, "outside the letters")
    // inverted: the other way round
    var inv = o; inv.invert = true
    #expect(try Self.alpha(inv, size, CGPoint(x: 20, y: 20)) > 235 && Self.alpha(inv, size, mid) > 235)
    // other words, another picture (the coverage is kept by its words and font, not only its numbers)
    var i = o; i.text = "I"
    #expect(try Self.alpha(i, size, mid) > 235, "an I's bar where the O's hole was")
    // the letters fit the box keeping their shape: two words fill its width, one letter its height
    let wide = ShapeMasks.area(EditDocument.ShapeMask(kind: "text", w: 1, h: 1, text: "HELLO THERE"), in: CGRect(origin: .zero, size: size)).boundingBoxOfPath
    #expect(abs(wide.width - 400) < 1 && wide.height < 200, "\(wide)")
  }

  @Test func itsWordsAreKeptSavedAndThroughKeyframesAndShapes() throws {
    // tidied: words kept (to 60 letters), none: the first ones; on another shape, none
    #expect(ShapeMasks.tidy(EditDocument.ShapeMask(kind: "text"))?.text == ShapeMasks.firstText)
    #expect(ShapeMasks.tidy(EditDocument.ShapeMask(kind: "text", text: String(repeating: "A", count: 90)))?.text?.count == 60)
    #expect(ShapeMasks.tidy(EditDocument.ShapeMask(kind: "circle", text: "NO", font: "Anton"))?.text == nil)
    // a new Text mask from a circle keeps its place, and to a heart and back its words go and come back to the first
    let made = ShapeMasks.made(.text, aspect: 9.0 / 16, from: EditDocument.ShapeMask(kind: "circle", x: 0.1))
    #expect(made.kind == "text" && made.text == ShapeMasks.firstText && made.x == 0.1)
    // on a clip: set, words changed with keyframes on it (the keyframes kept), saved and read back
    var c = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 4.0]]], sourceLength: ["A": 10])
    _ = c.setMask(0, EditDocument.ShapeMask(kind: "text", w: 0.8, h: 0.4, text: "2026"), at: 0.5, aspect: 9.0 / 16)
    _ = c.addKeyframe(0, at: 0.5)
    _ = c.setMask(0, EditDocument.ShapeMask(kind: "text", w: 0.9, h: 0.4, text: "2026"), at: 3, aspect: 9.0 / 16)
    let keyed = c.pieces[0].keyframes.filter { $0.mask != nil }.count
    var words = try #require(c.pieces[0].mask); words.text = "HELLO"; words.font = "Anton"
    let r = c.setMask(0, words, at: 3, aspect: 9.0 / 16)
    #expect(r == .changed && c.pieces[0].mask?.text == "HELLO" && c.pieces[0].mask?.font == "Anton")
    #expect(c.pieces[0].keyframes.filter { $0.mask != nil }.count == keyed, "its keyframes kept")
    let saved = c.apply(to: ["pieces": [["clip": "A", "in": 0.0, "out": 4.0]]])
    let m = (saved["pieces"] as? [[String: Any]])?.first?["mask"] as? [String: Any]
    #expect(m?["kind"] as? String == "text" && m?["text"] as? String == "HELLO" && m?["font"] as? String == "Anton", "\(String(describing: m))")
    let back = TimelineCut(edit: saved, sourceLength: ["A": 10])
    #expect(back.pieces[0].mask?.text == "HELLO" && back.pieces[0].mask(atSource: 2)?.text == "HELLO")
  }

  /// Inverted words whose strokes cross (two letters overlapping) are taken out whole, not in slivers; words of colour
  /// emoji alone (no outlines) are drawn as the first words, not a clip wholly hidden.
  @Test func invertedOverlapsAreWholeAndEmojiFallBack() throws {
    let size = CGSize(width: 400, height: 400)
    // Inter's letters keep their strokes' own outlines, crossing where the strokes meet (an X's middle, a K's join)
    var m = EditDocument.ShapeMask(kind: "text", w: 0.8, h: 0.5, text: "XKA", font: "Inter"); m.invert = true
    let path = ShapeMasks.area(m, in: CGRect(origin: .zero, size: size))
    var t = ShapeMasks.placement(m, in: CGRect(origin: .zero, size: size))
    let placed = try #require(path.copy(using: &t))
    // every point inside the letters (winding) is hidden when inverted
    var inside = 0, shown = 0
    for y in stride(from: 100, to: 300, by: 4) { for x in stride(from: 100, to: 300, by: 4) {
      let p = CGPoint(x: x, y: y)
      guard placed.contains(p, using: .winding) else { continue }
      inside += 1
      if try Self.alpha(m, size, p) > 128 { shown += 1 }
    } }
    // (a few on the letters' soft edges)
    #expect(inside > 50 && shown <= inside / 20, "inside the letters, shown when inverted: \(shown) of \(inside)")
    let emoji = EditDocument.ShapeMask(kind: "text", w: 0.8, h: 0.4, text: "😀😀")
    #expect(!ShapeMasks.area(emoji, in: CGRect(origin: .zero, size: size)).boundingBoxOfPath.isEmpty, "emoji alone: the first words")
  }
}

