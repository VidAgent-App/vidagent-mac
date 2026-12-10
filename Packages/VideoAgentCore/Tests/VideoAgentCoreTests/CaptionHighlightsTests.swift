import Foundation
import Testing
@testable import VideoAgentCore

@Test func captionHighlightsRoundTripAndTable() throws {
  let style = CaptionHighlights.Style(fontFamily: "Caveat", textColor: "#F6D93B", outlineColor: "#000000", scale: 1.4, bold: false, italic: false)
  let h = CaptionHighlights(words: ["clip1:2.150", "clip1:0.850", "clip1:2.150"], style: style)
  #expect(h.words == ["clip1:0.850", "clip1:2.150"])

  // Write and read back through CaptionEdits
  var edits = CaptionEdits()
  edits.style = "outline"
  edits.highlights = h
  let raw = edits.write(nil)
  let back = CaptionEdits(raw)
  #expect(back.highlights == h)

  // Codable round-trip through EditDocument.CaptionMotions
  let data = try JSONSerialization.data(withJSONObject: ["captions": raw])
  let doc = try JSONDecoder().decode(EditDocument.self, from: data)
  #expect(doc.captions?.highlights == h)

  // Table resolution via MotionDoc fields.words src timestamps (export path)
  let motion: [String: Any] = [
    "items": [
      [
        "id": "cap:clip1:0.100",
        "type": "caption",
        "key": "clip1:0.100",
        "fields": [
          "words": [
            ["w": "if", "a": 0.0, "b": 0.2, "src": 0.100],
            ["w": "perfect", "a": 0.75, "b": 1.1, "src": 0.850],
          ],
        ],
      ],
      [
        "id": "cap:clip1:2.000",
        "type": "caption",
        "key": "clip1:2.000",
        "fields": [
          "words": [
            ["w": "into", "a": 0.0, "b": 0.15, "src": 2.000],
            ["w": "captions", "a": 0.15, "b": 0.55, "src": 2.150],
          ],
        ],
      ],
    ],
  ]
  let table = try #require(h.table(motion: motion))
  let items = try #require(table["items"] as? [String: [Int]])
  #expect(items["cap:clip1:0.100"] == [1])
  #expect(items["cap:clip1:2.000"] == [1])
  #expect(CaptionHighlights.itemIDs(table) == ["cap:clip1:0.100", "cap:clip1:2.000"])

  let st = try #require(table["style"] as? [String: Any])
  #expect(st["fontFamily"] as? String == "Caveat")
  #expect(st["fontFile"] as? String == "Caveat.ttf")
  #expect(st["textColor"] as? String == "#F6D93B")
  #expect(st["scale"] as? Double == 1.4)

  let script = try #require(CaptionHighlights.script(table))
  #expect(script.hasPrefix("window.__VA_CAPTION_HIGHLIGHTS__ = "))
  #expect(script.contains("Caveat.ttf"))

  // Per-word accent overrides (background pill, glow, underline, emoji, font override)
  let perWord = CaptionHighlights(
    words: ["clip1:0.850", "clip1:2.150"],
    style: style,
    wordStyles: [
      "clip1:0.850": CaptionHighlights.Style(textColor: "#FFFFFF", backgroundColor: "#FF2D92", glowColor: "#00E5FF", underline: true, emoji: "🔥"),
    ]
  )
  var edits2 = CaptionEdits()
  edits2.style = "outline"
  edits2.highlights = perWord
  let back2 = CaptionEdits(edits2.write(nil))
  #expect(back2.highlights == perWord)
  let table2 = try #require(perWord.table(motion: motion))
  let ws = try #require(table2["wordStyles"] as? [String: [String: [String: Any]]])
  let ov = try #require(ws["cap:clip1:0.100"]?["1"])
  #expect(ov["textColor"] as? String == "#FFFFFF")
  #expect(ov["backgroundColor"] as? String == "#FF2D92")
  #expect(ov["glowColor"] as? String == "#00E5FF")
  #expect(ov["underline"] as? Bool == true)
  #expect(ov["emoji"] as? String == "🔥")
  #expect(ov["fontFamily"] as? String == "Caveat")
}

@Test func captionHighlightsCutMutations() {
  var cut = TimelineCut(edit: ["pieces": []])
  let lines = [
    TimelineCaption(key: "c:0.100", start: 0.1, end: 2.0, words: [
      .init(text: "if", raw: "if", key: "c:0.100"),
      .init(text: "editing", raw: "editing", key: "c:0.300"),
      .init(text: "intimidates", raw: "intimidates", key: "c:0.600"),
      .init(text: "you", raw: "you", key: "c:1.100"),
      .init(text: "perfect", raw: "perfect", key: "c:1.400"),
    ]),
  ]
  let added = cut.autoHighlightCaptions(lines)
  #expect(added == 1)
  #expect(cut.captionEdits.highlights?.words == ["c:0.600"])

  cut.toggleCaptionHighlight("c:1.400")
  #expect(cut.captionEdits.highlights?.words == ["c:0.600", "c:1.400"])
  cut.toggleCaptionHighlight("c:0.600")
  #expect(cut.captionEdits.highlights?.words == ["c:1.400"])

  cut.clearCaptionHighlights()
  #expect(cut.captionEdits.highlights == nil)
}

@Test func captionHighlightFontFilesAreBundled() {
  let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent() // VideoAgentCoreTests
    .deletingLastPathComponent() // Tests
    .deletingLastPathComponent() // VideoAgentCore
    .deletingLastPathComponent() // Packages
    .deletingLastPathComponent() // repo root
  let dir = root.appendingPathComponent("App/Resources/hyperframes")
  for opt in CaptionHighlights.fonts {
    let url = dir.appendingPathComponent(opt.file)
    #expect(FileManager.default.fileExists(atPath: url.path), "Missing bundled font \(opt.file) for \(opt.family)")
  }
}
