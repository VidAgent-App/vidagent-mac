import Testing
import Foundation
import CoreGraphics
@testable import VideoAgentCore

/// One 10 s clip with one text.
private func edit(_ text: [String: Any]) -> [String: Any] {
  ["pieces": [["clip": "A", "in": 0.0, "out": 10.0]], "texts": [text]]
}
private let plain: [String: Any] = ["lines": ["one two three"], "size": 80.0, "top": 600.0, "from": 1.0, "to": 4.0, "style": "plain"]

/// How many of a raster's pixels are close to `rgb` (0–255) and mostly opaque.
private func count(_ img: CGImage, _ rgb: (Int, Int, Int), in rect: CGRect? = nil) -> Int {
  let w = img.width, h = img.height
  var px = [UInt8](repeating: 0, count: w * h * 4)
  let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
  var n = 0
  for y in 0..<h { for x in 0..<w {
    if let r = rect, !r.contains(CGPoint(x: x, y: y)) { continue }
    let i = (y * w + x) * 4
    if px[i + 3] > 200, abs(Int(px[i]) - rgb.0) < 40, abs(Int(px[i + 1]) - rgb.1) < 40, abs(Int(px[i + 2]) - rgb.2) < 40 { n += 1 }
  } }
  return n
}

@Test func aTextWithoutTypeIsSavedAndDrawnAsBefore() throws {
  var cut = TimelineCut(edit: edit(plain))
  #expect(cut.texts[0].typography == nil)
  let saved = cut.apply(to: edit(plain))
  #expect((saved["texts"] as? [[String: Any]])?.first?["typography"] == nil, "nothing new is written")
  let b = cut.textBlock(0)!
  #expect(!b.typeset)
  let json = String(data: try JSONEncoder().encode(b), encoding: .utf8)!
  #expect(!json.contains("typography"), "so a chunk key of an existing edit doesn't change")
  // and an empty type set then taken off leaves nothing behind
  cut.setTypography(0) { $0.bold = true }
  cut.setTypography(0) { $0.bold = nil }
  #expect(cut.texts[0].typography == nil)
}

@Test func theWholeTextsTypeIsSavedReadAndDrawn() throws {
  var cut = TimelineCut(edit: edit(plain))
  let before = Graphics.textBounds(cut.textBlock(0)!, frameW: 1080)
  cut.setTypography(0) { $0.bold = true; $0.underline = true; $0.spacing = 40; $0.lineSpacing = 20 }
  let saved = cut.apply(to: edit(plain))
  let t = (saved["texts"] as? [[String: Any]])?.first?["typography"] as? [String: Any]
  #expect(t?["bold"] as? Bool == true && t?["spacing"] as? Double == 40 && t?["italic"] == nil)
  let back = TimelineCut(edit: saved)
  #expect(back.texts[0].typography == cut.texts[0].typography)
  let b = back.textBlock(0)!
  #expect(b.typeset)
  #expect(Graphics.textBounds(b, frameW: 1080).width > before.width + 40, "wider letter spacing makes the words wider")
  let json = String(data: try JSONEncoder().encode(b), encoding: .utf8)!
  #expect(json.contains("typography"), "the chunk key changes for this text")
  #expect(Graphics.textBlock(b, frameW: 1080) != nil)
  // an AI's out-of-range numbers are kept to what can be drawn
  var wild = EditDocument.Typography(); wild.spacing = 1e9; wild.curve = -999
  #expect(wild.bounded.spacing == 100 && wild.bounded.curve == -360)
}

@Test func oneWordStyledAloneKeepsItsLookAndTheRestStaysAsItWas() throws {
  var cut = TimelineCut(edit: edit(plain))
  // "two" is characters 4..<7
  cut.styleWords(0, 4..<7) { $0.color = "#ffcc00"; $0.scale = 1.8; $0.bold = true; $0.underline = true }
  let runs = cut.texts[0].typography?.runs ?? []
  #expect(runs.count == 1 && runs[0].line == 0 && runs[0].from == 4 && runs[0].to == 7 && runs[0].color == "#ffcc00")
  #expect(cut.wordStyle(0, 4..<7)?.scale == 1.8 && cut.wordStyle(0, 0..<3) == nil)
  // restyling part of it keeps the rest of the run
  cut.styleWords(0, 5..<7) { $0.color = "#00ff00" }
  let split = cut.texts[0].typography?.runs ?? []
  #expect(split.count == 2 && split[0].to == 5 && split[0].color == "#ffcc00" && split[1].color == "#00ff00" && split[1].scale == 1.8)
  // drawn: yellow only where "two" is, white elsewhere
  cut.styleWords(0, 4..<7) { $0.color = "#ffcc00" }
  let b = cut.textBlock(0)!
  let r = try #require(Graphics.textBlock(b, frameW: 1080))
  #expect(count(r.image, (255, 204, 0)) > 200, "the word is yellow")
  #expect(count(r.image, (255, 255, 255)) > 200, "the others are still white")
  let unstyled = try #require(Graphics.textBlock(TimelineCut(edit: edit(plain)).textBlock(0)!, frameW: 1080))
  #expect(r.image.height > unstyled.image.height || Graphics.textBounds(b, frameW: 1080).height > Graphics.textBounds(TimelineCut(edit: edit(plain)).textBlock(0)!, frameW: 1080).height,
          "the bigger word makes its line taller")
  // saved and read again
  let back = TimelineCut(edit: cut.apply(to: edit(plain)))
  #expect(back.texts[0].typography?.runs == cut.texts[0].typography?.runs)
}

@Test func caseRewritesTheWordsAndStylesFollowTyping() {
  var cut = TimelineCut(edit: edit(plain))
  cut.setTextCase(0, "upper", range: 4..<7)
  #expect(cut.texts[0].lines == ["one TWO three"])
  cut.setTextCase(0, "title")
  #expect(cut.texts[0].lines == ["One Two Three"])
  cut.setTextCase(0, "lower")
  #expect(cut.texts[0].lines == ["one two three"])
  // a run across two lines goes on each line's part
  var two = plain; two["lines"] = ["one two", "three four"]
  var c2 = TimelineCut(edit: edit(two))
  c2.styleWords(0, 4..<13) { $0.bold = true }        // "two" and "three"
  let runs = c2.texts[0].typography?.runs ?? []
  #expect(runs.count == 2 && runs[0].line == 0 && runs[0].from == 4 && runs[0].to == 7 && runs[1].line == 1 && runs[1].from == 0 && runs[1].to == 5)
  // the second line retyped shorter: its run kept inside it; the first line unchanged keeps its run
  c2.setText(0, lines: ["one two", "thr"])
  let kept = c2.texts[0].typography?.runs ?? []
  #expect(kept.count == 2 && kept[1].to == 3)
  // a line gone takes its runs with it
  c2.setText(0, lines: ["one two"])
  #expect(c2.texts[0].typography?.runs?.count == 1)
  // Auto split: each piece keeps its own line's styled words
  var c3 = TimelineCut(edit: edit(two))
  c3.styleWords(0, 8..<13) { $0.color = "#ff0000" }  // "three"
  _ = c3.autoSplitText(0)
  #expect(c3.texts[0].typography == nil && c3.texts[1].typography?.runs?.first?.line == 0 && c3.texts[1].typography?.runs?.first?.to == 5)
}

@Test func aCurveBendsTheWordsAndChangesTheirBox() throws {
  var cut = TimelineCut(edit: edit(plain))
  let flat = Graphics.textBounds(cut.textBlock(0)!, frameW: 1080)
  cut.setTypography(0) { $0.curve = 180 }
  let arched = cut.textBlock(0)!
  let box = Graphics.textBounds(arched, frameW: 1080)
  #expect(box.height > flat.height * 1.5, "an arch is taller than a line")
  #expect(box.width < flat.width, "and narrower")
  let up = try #require(Graphics.textBlock(arched, frameW: 1080))
  cut.setTypography(0) { $0.curve = -180 }
  let down = try #require(Graphics.textBlock(cut.textBlock(0)!, frameW: 1080))
  #expect(count(up.image, (255, 255, 255)) > 200 && count(down.image, (255, 255, 255)) > 200)
  // a full circle still draws
  cut.setTypography(0) { $0.curve = 360 }
  #expect(Graphics.textBlock(cut.textBlock(0)!, frameW: 1080) != nil)
}

@Test func aNewTextTakesTheLastTextsTypeButNotItsStyledWords() {
  var cut = TimelineCut(edit: edit(plain))
  cut.setTypography(0) { $0.italic = true }
  cut.styleWords(0, 0..<3) { $0.color = "#ff0000" }
  var d = cut.draftText(size: 70, top: 300, at: 5)!
  TimelineCut.takeLook(of: cut.texts[0], onto: &d)
  #expect(d.typography?.italic == true && d.typography?.runs == nil)
}

@Test func aSelectionInTheFieldFindsItsWordsInTheText() {
  // the field keeps what was typed: spaces round a line and blank lines, which the text's lines drop
  let typed = "  one two\n\nthree "
  #expect(TimelineCut.joinedOffset(in: typed, 6) == 4)    // "two" starts after the two spaces
  #expect(TimelineCut.joinedOffset(in: typed, 9) == 7)    // its end
  #expect(TimelineCut.joinedOffset(in: typed, 11) == 8)   // "three", past the blank line
  #expect(TimelineCut.joinedOffset(in: typed, 16) == 13)  // its end; the space after it isn't in the text
  #expect(TimelineCut.joinedOffset(in: "one", 0) == 0 && TimelineCut.joinedOffset(in: "one", 3) == 3)
}

@Test func edgesOfStyledWords() {
  var e = plain; e["lines"] = ["hello world"]
  var cut = TimelineCut(edit: edit(e))
  // a word un-bolded inside a bold text keeps that
  cut.setTypography(0) { $0.bold = true }
  cut.styleWords(0, 6..<11) { $0.bold = false }
  #expect(cut.texts[0].typography?.runs?.first?.bold == false, "un-bolding a word was dropped")
  // restyling across a run's edge keeps each piece's own look
  var c = TimelineCut(edit: edit(e))
  c.styleWords(0, 0..<5) { $0.color = "#ff0000" }          // "hello" red
  c.styleWords(0, 3..<9) { $0.bold = true }                // "lo wor" bold
  let runs = c.texts[0].typography?.runs ?? []
  #expect(runs.contains { $0.from == 3 && $0.to == 5 && $0.color == "#ff0000" && $0.bold == true })
  #expect(runs.contains { $0.from == 5 && $0.to == 9 && $0.color == nil && $0.bold == true }, "the red spread: \(runs)")
  // styles move with what's typed before them, and with a new line above
  var t = TimelineCut(edit: edit(e))
  t.styleWords(0, 6..<11) { $0.color = "#ffcc00" }         // "world"
  t.setText(0, lines: ["hello big world"])
  #expect(t.texts[0].typography?.runs?.first?.from == 10 && t.texts[0].typography?.runs?.first?.to == 15, "the style didn't move with the typing")
  t.setText(0, lines: ["new", "hello big world"])
  #expect(t.texts[0].typography?.runs?.first?.line == 1 && t.texts[0].typography?.runs?.first?.from == 10)
  // Tt on part of a word doesn't capitalise from its middle
  var cs = TimelineCut(edit: edit(e))
  cs.setTextCase(0, "title", range: 3..<8)
  #expect(cs.texts[0].lines == ["hello World"])
  // one bad run read from an edit drops only itself
  var bad = plain; bad["typography"] = ["bold": true, "runs": [["line": 0, "from": 0, "to": 3, "color": "#ff0000"], ["from": 4, "scale": "big"]]]
  let read = TimelineCut(edit: edit(bad))
  #expect(read.texts[0].typography?.bold == true && read.texts[0].typography?.runs?.count == 1)
}

@Test func anItalicTextsLastLetterIsntCutOff() throws {
  var e = plain; e["lines"] = ["WWW"]; e["size"] = 150.0
  var cut = TimelineCut(edit: edit(e))
  cut.setTypography(0) { $0.italic = true }
  let r = try #require(Graphics.textBlock(cut.textBlock(0)!, frameW: 1080))
  // nothing drawn in the picture's right-most column
  let w = r.image.width, h = r.image.height
  var px = [UInt8](repeating: 0, count: w * h * 4)
  let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  ctx.draw(r.image, in: CGRect(x: 0, y: 0, width: w, height: h))
  let edge = (0..<h).map { y -> UInt8 in
    let idx = (y * w + w - 1) * 4 + 3
    return px[idx]
  }.max() ?? 0
  #expect(edge < 20, "the slanted letters reach the picture's edge")
}
