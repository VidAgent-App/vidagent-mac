import Testing
import Foundation
import CoreGraphics
import CoreText
@testable import VideoAgentCore

/// Some words of a text in their own font: Edit style › Font with words picked, so a title can set a script word beside a
/// bold one. Typeset by TypeSetter, drawn by CoverText, which the preview and the saved video both use; kept in the
/// text's typography when it's saved.
@Suite struct TextWordFontTests {
  /// The family a line's letters at `at` are set in.
  static func family(_ s: NSAttributedString, at i: Int) -> String {
    let f = s.attribute(.init(kCTFontAttributeName as String), at: i, effectiveRange: nil) as! CTFont
    return CTFontCopyFamilyName(f) as String
  }

  @Test func theWordsAreSetInTheirOwnFontAndTheRestInTheTexts() throws {
    var type = EditDocument.Typography()
    var run = EditDocument.Typography.Run(line: 0, from: 0, to: 6); run.font = "Permanent Marker"
    type.runs = [run]
    let base = Graphics.textFont("Archivo Black", 100)
    let line = TypeSetter.line("Script BOLD", index: 0, base: base, size: 100, spacing: 0, type: type, ink: nil)
    #expect(Self.family(line, at: 2).contains("Permanent Marker"), "the picked word: \(Self.family(line, at: 2))")
    #expect(Self.family(line, at: 8).contains("Archivo"), "the rest in the text's: \(Self.family(line, at: 8))")
    // drawn: another picture than the same words all in the text's font
    var l = Cover.Layer(kind: .text, size: 0.1, text: "Script BOLD")
    l.font = "Archivo Black"
    let look = Cover.Look(fill: "#ffffff")
    let plain = try #require(CoverText.draw(l, look: look, frameWidth: 1080))
    let mixed = try #require(CoverText.draw(l, look: look, frameWidth: 1080, type: type))
    #expect(plain.image.width != mixed.image.width || CoverTests.alpha(plain.image) != CoverTests.alpha(mixed.image), "the word drawn in its own font")
    #expect(!run.isPlain && !type.isEmpty, "a word with only a font is kept")
  }

  /// Set on picked words of a timeline text, saved and read back; the text's own font is as it was.
  @Test func itsSavedWithTheText() throws {
    var c = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 4.0]]])
    let made = c.addText(["Script BOLD"], size: 120, top: 800, at: 0, length: 3)
    let i = try #require(made)
    c.setTextFont(i, "Archivo Black")
    c.styleWords(i, 0..<6) { $0.font = "Permanent Marker" }
    #expect(c.wordStyleOf(c.texts[i], 0..<6)?.font == "Permanent Marker")
    let saved = c.apply(to: ["pieces": [["clip": "A", "in": 0.0, "out": 4.0]]])
    let runs = ((saved["texts"] as? [[String: Any]])?.first?["typography"] as? [String: Any])?["runs"] as? [[String: Any]]
    #expect(runs?.first?["font"] as? String == "Permanent Marker", "\(String(describing: runs))")
    let back = TimelineCut(edit: saved)
    #expect(back.texts.first?.font == "Archivo Black" && back.texts.first.flatMap { back.wordStyleOf($0, 0..<6)?.font } == "Permanent Marker")
  }

  /// A word whose font isn't on this device is drawn in the text's own (not the app's default), and a word in its own
  /// font leans as the rest of the text does (a look's slant).
  @Test func aMissingWordFontIsTheTextsAndAWordLeansWithTheText() throws {
    var type = EditDocument.Typography()
    var run = EditDocument.Typography.Run(line: 0, from: 0, to: 6); run.font = "No Such Font Anywhere"
    type.runs = [run]
    let base = Graphics.textFont("Archivo Black", 100)
    let missing = TypeSetter.line("Script BOLD", index: 0, base: base, size: 100, spacing: 0, type: type, ink: nil)
    #expect(Self.family(missing, at: 2).contains("Archivo"), "the text's font: \(Self.family(missing, at: 2))")
    run.font = "Permanent Marker"; type.runs = [run]
    var lean = CGAffineTransform(a: 1, b: 0, c: tan(12 * .pi / 180), d: 1, tx: 0, ty: 0)
    let slanted = CTFontCreateCopyWithAttributes(base, 100, &lean, nil)
    let line = TypeSetter.line("Script BOLD", index: 0, base: slanted, size: 100, spacing: 0, type: type, ink: nil)
    let f = line.attribute(.init(kCTFontAttributeName as String), at: 2, effectiveRange: nil) as! CTFont
    #expect(abs(CTFontGetMatrix(f).c - lean.c) < 1e-6 && (CTFontCopyFamilyName(f) as String).contains("Permanent"), "leaning as the text: \(CTFontGetMatrix(f))")
  }
}

