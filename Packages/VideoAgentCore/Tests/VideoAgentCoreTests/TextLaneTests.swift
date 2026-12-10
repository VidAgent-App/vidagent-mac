import Testing
import Foundation
@testable import VideoAgentCore
import CoreGraphics
import CoreText

/// Text added by hand (the timeline's Text): on the text lane, moved, trimmed and placed by hand, kept on its footage
/// as the clips change, given a font, colour, style and alignment, and written back as the edit's texts with their
/// other fields.
@Suite(.serialized) struct TextLaneTests {   // (one at a time: aTextTakesADownloadedFont swaps the font hook the others read)
  /// A (5 s) and B (5 s); a title on B with a delay.
  private func edit() -> [String: Any] {
    ["pieces": [["clip": "A", "in": 0.0, "out": 5.0], ["clip": "B", "in": 0.0, "out": 5.0]],
     "texts": [["lines": ["Hello"], "size": 80.0, "top": 300.0, "from": 6.0, "to": 8.0, "delay": 0.2]]]
  }

  @Test func readAndLeftAlone() {
    let cut = TimelineCut(edit: edit(), sourceLength: ["A": 30, "B": 30])
    #expect(cut.texts.count == 1 && cut.texts[0].lines == ["Hello"] && cut.texts[0].length == 2)
    let out = cut.apply(to: edit())
    #expect((out["texts"] as! [[String: Any]])[0]["delay"] as? Double == 0.2)
  }

  @Test func addedEditedPlacedAndWritten() {
    var cut = TimelineCut(edit: edit(), sourceLength: ["A": 30, "B": 30])
    let added = cut.addText(["  Big news ", "", "today"], size: 72, top: 500, at: 9)
    #expect(added == 1 && cut.texts[1].lines == ["Big news", "today"])
    #expect(cut.texts[1].from == 9 && cut.texts[1].to == 12, "3 s from the playhead, past the clips' end")
    #expect(cut.addText(["  "], size: 72, top: 0, at: 1) == nil)
    cut.setText(1, lines: ["Big news"])
    cut.placeText(1, size: 12_000, top: -40, x: 0, rotate: 0)
    cut.moveText(0, to: 1)
    cut.trimTextEnd(0, to: 1.05)
    #expect(cut.texts[1].size == TimelineCut.largestText && cut.texts[1].top == -40, "a text can go off the frame")
    #expect(cut.texts[0].from == 1 && abs(cut.texts[0].to - 1.066) < 1e-9, "\(cut.texts[0].to)")
    let copy = cut.duplicateText(0)
    #expect(copy == 2 && cut.texts[2].from == cut.texts[0].from && cut.texts[2].to == cut.texts[0].to, "at the same moment, whole")
    #expect(cut.textRows == [0, 0, 1], "on the row under it")
    let out = cut.apply(to: edit())["texts"] as! [[String: Any]]
    #expect(out.count == 3 && out[0]["delay"] as? Double == 0.2 && out[1]["delay"] == nil)
    #expect(out[2]["delay"] as? Double == 0.2, "the copy comes in with the original, its delay kept")
    #expect(out[1]["lines"] as? [String] == ["Big news"] && out[1]["size"] as? Double == TimelineCut.largestText)
    #expect(cut.deleteText(2) && cut.texts.count == 2)
    let doc = try? JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: ["pieces": [], "texts": out]))
    #expect(doc?.texts.count == 3)
  }

  @Test func itStaysOnItsFootage() {
    var cut = TimelineCut(edit: edit(), sourceLength: ["A": 30, "B": 30])
    cut.trimStart(0, to: 2)                              // A 2 s shorter: the title 2 s earlier
    #expect(cut.texts[0].from == 4 && cut.texts[0].to == 6)
    _ = cut.move(1, to: 0)                               // B first: the title 1 s into it
    #expect(cut.texts[0].from == 1)
    #expect(((cut.apply(to: edit())["texts"] as! [[String: Any]])[0]["from"] as? Double) == 1)
    _ = cut.delete(0)                                    // its clip gone: it goes
    #expect(cut.texts.isEmpty)
  }

  @Test func styledWrittenAndReadAgain() {
    var cut = TimelineCut(edit: edit(), sourceLength: ["A": 30, "B": 30])
    cut.setTextFont(0, "Anton")
    cut.setTextColor(0, "#FFD60A")
    cut.setTextStyle(0, .outline)
    cut.setTextAlign(0, "left")
    #expect(cut.texts[0].font == "Anton" && cut.texts[0].color == "#ffd60a" && cut.texts[0].style == "outline" && cut.texts[0].align == "left")
    let out = cut.apply(to: edit())
    let t = (out["texts"] as! [[String: Any]])[0]
    #expect(t["font"] as? String == "Anton" && t["color"] as? String == "#ffd60a" && t["style"] as? String == "outline")
    #expect(t["align"] as? String == "left" && t["delay"] as? Double == 0.2, "its other fields come along")
    #expect(TimelineCut(edit: out, sourceLength: ["A": 30, "B": 30]).texts == cut.texts, "read again as it was written")
    let doc = try? JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: ["pieces": [], "texts": [t]]))
    #expect(doc?.texts.first?.font == "Anton" && doc?.texts.first?.style == "outline" && doc?.texts.first?.align == "left")
    // a duplicate looks the same; moving the clips keeps the look
    let copy = cut.duplicateText(0)
    #expect(copy.map { cut.texts[$0].font == "Anton" && cut.texts[$0].style == "outline" } == true)
    cut.trimStart(0, to: 1)
    #expect(cut.texts[0].color == "#ffd60a")
    // back to the default (or one that isn't offered): the fields go
    cut.setTextFont(0, "Comic Sans")
    cut.setTextColor(0, "yellow")
    cut.setTextStyle(0, .label)
    cut.setTextAlign(0, "center")
    #expect(cut.texts[0].font == nil && cut.texts[0].color == nil && cut.texts[0].style == nil && cut.texts[0].align == nil)
    cut.setTextFont(1, "Schibsted Grotesk")
    #expect(cut.texts[1].font == nil)
    let back = (cut.apply(to: out)["texts"] as! [[String: Any]])[0]
    #expect(back["font"] == nil && back["color"] == nil && back["style"] == nil && back["align"] == nil && back["delay"] as? Double == 0.2)
    #expect(cut.textBlock(1)?.font == nil && cut.textBlock(1)?.style == "outline")
  }

  /// Every font is bundled (the export draws what the preview shows) and every look draws.
  @Test func everyFontAndStyleDraws() throws {
    for f in Graphics.textFonts {
      #expect(CTFontCopyFamilyName(Graphics.textFont(f.name, 40)) as String == f.name, "\(f.name) isn't bundled")
    }
    for style in Graphics.TextStyle.allCases {
      for align in [nil, "left", "right"] {
        let b = EditDocument.TextBlock(lines: ["Big news", "today"], size: 80, top: 300, from: 0, to: 2, font: "Anton", color: "#ff3b30",
                                       style: style == .label ? nil : style.rawValue, align: align)
        let r = try #require(Graphics.textBlock(b, frameW: 1080))
        #expect(r.image.width == 1080 && r.origin.y == 260)
      }
    }
    // a red label is red, its words white; left-aligned, it sits on the left
    let b = EditDocument.TextBlock(lines: ["Hi"], size: 80, top: 0, from: 0, to: 2, color: "#ff3b30", align: "left")
    let img = try #require(Graphics.textBlock(b, frameW: 1080)).image
    let w = img.width, h = img.height
    var px = [UInt8](repeating: 0, count: w * h * 4)
    let ctx = try #require(CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    func at(_ x: Int, _ y: Int) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) { let i = (y * w + x) * 4; return (px[i], px[i + 1], px[i + 2], px[i + 3]) }
    let red = (0..<w).filter { x in let p = at(x, h / 2); return p.a > 200 && p.r > 200 && p.g < 100 }
    #expect(!red.isEmpty && red.max()! < w / 2, "the label isn't red, or isn't on the left")
    #expect((0..<w).contains { x in let p = at(x, h / 2); return p.r > 230 && p.g > 230 && p.b > 230 }, "its words aren't white")
  }
}

@Test func aTextsOutlineAndShadowTakeAColourOfTheirOwn() throws {
  var cut = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 5.0]]])
  let added = cut.addText(["Hi"], size: 80, top: 600, at: 1)
  let j = try #require(added)
  cut.setTextStyle(j, .outline)
  cut.setTextEdge(j, "#FF3B30")
  #expect(cut.texts[j].edge == "#ff3b30")
  #expect(cut.textBlock(j)?.edge == "#ff3b30")
  let texts = cut.apply(to: ["pieces": []])["texts"] as? [[String: Any]]
  #expect(texts?.first?["edge"] as? String == "#ff3b30")
  #expect(TimelineCut(edit: cut.apply(to: ["pieces": [["clip": "A", "in": 0.0, "out": 5.0]]])).texts.first?.edge == "#ff3b30")
  cut.setTextEdge(j, "not a colour")
  #expect(cut.texts[j].edge == nil)
  // the outline drawn red: the stroke round the words has red in it, which the default (dark) has none of
  cut.setTextEdge(j, "#ff3b30")
  let redBlock = try #require(cut.textBlock(j))
  let red = try #require(Graphics.textBlock(redBlock, frameW: 1080))
  cut.setTextEdge(j, nil)
  let plainBlock = try #require(cut.textBlock(j))
  let plain = try #require(Graphics.textBlock(plainBlock, frameW: 1080))
  func reddest(_ img: CGImage) -> Int {
    let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: img.width * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
    let p = ctx.data!.assumingMemoryBound(to: UInt8.self)
    var best = 0
    for i in stride(from: 0, to: img.width * img.height * 4, by: 4) where p[i + 3] > 200 { best = max(best, Int(p[i]) - Int(p[i + 1])) }
    return best
  }
  #expect(reddest(red.image) > 150)
  #expect(reddest(plain.image) < 40)
}

extension TextLaneTests {
  /// A font beyond the bundled ones (a downloaded Google font, through Graphics.extraFont) can be chosen and is drawn;
  /// a name with no files on the device isn't taken. (A bundled file stands in for the download.)
  @Test func aTextTakesADownloadedFont() throws {
    let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("Sources/VideoAgentCore/Resources/SchibstedGrotesk.ttf")
    #expect(FileManager.default.fileExists(atPath: file.path))
    Graphics.extraFont = { $0 == "Downloaded Grotesk" ? ([file], nil) : nil }
    defer { Graphics.extraFont = nil }
    var cut = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 5.0]]])
    let added = cut.addText(["Hello there"], size: 80, top: 600, at: 1)
    let j = try #require(added)
    cut.setTextFont(j, "Not On This Device")
    #expect(cut.texts[j].font == nil)
    cut.setTextFont(j, "Downloaded Grotesk")
    #expect(cut.texts[j].font == "Downloaded Grotesk")
    let font = Graphics.textFont("Downloaded Grotesk", 80)
    #expect(CTFontCopyFamilyName(font) as String == "Schibsted Grotesk")
    let fallback = Graphics.textFont("Not On This Device", 80)
    #expect(CTFontCopyFamilyName(fallback) as String == CTFontCopyFamilyName(Graphics.textFont(nil, 80)) as String)
    let block = try #require(cut.textBlock(j))
    #expect(Graphics.textBlock(block, frameW: 1080) != nil)
  }
}
