// A text runs on past the clips' end, and the video lengthens to it; the saved video shows the text over the background
// after the clip.
import Testing
import Foundation
import AVFoundation
import CoreImage
@testable import VideoAgentCore

@Suite struct TextPastEndTests {
  static let edit: [String: Any] = ["format": ["width": 1080, "height": 1920, "fps": 30], "pieces": [["clip": "A", "in": 0.0, "out": 5.0]]]

  @Test func aTextAddedNearTheEndRunsOnPastIt() throws {
    var cut = TimelineCut(edit: Self.edit, sourceLength: ["A": 20])
    let firstMade = cut.addText(["Hello"], size: 70, top: 800, at: 3.5)
    let first = try #require(firstMade)
    #expect(cut.texts[first].from == 3.5 && cut.texts[first].to == 6.5, "its whole 3 s: \(cut.texts[first].from)–\(cut.texts[first].to)")
    #expect(cut.duration == 5 && cut.videoLength == 6.5, "the video lengthens to the text's end")
    // one added after the clip's end goes there, and the video lengthens again
    let secondMade = cut.addText(["Again"], size: 70, top: 800, at: 5.6)
    let second = try #require(secondMade)
    #expect(cut.texts[second].from == 5.6 && cut.texts[second].to == 8.6 && cut.videoLength == 8.6)
    // no later than where the video ends
    let lateMade = cut.addText(["Late"], size: 70, top: 800, at: 30)
    let late = try #require(lateMade)
    #expect(cut.texts[late].from == 8.6)
    _ = cut.deleteText(late)
    // saved: the edit's own length is the texts' end too, as the render reads it
    let saved = cut.apply(to: Self.edit)
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: saved))
    #expect(abs(doc.duration - 8.6) < 1e-9 && doc.mainDuration == 5)
  }

  @Test func movedTrimmedAndPastedItKeepsItsLength() throws {
    var cut = TimelineCut(edit: Self.edit, sourceLength: ["A": 20])
    let made = cut.addText(["Hello"], size: 70, top: 800, at: 1)
    let i = try #require(made)
    cut.moveText(i, to: 4.5)
    #expect(cut.texts[i].from == 4.5 && cut.texts[i].to == 7.5, "moved past the end it keeps its 3 s")
    cut.trimTextEnd(i, to: 9)
    #expect(cut.texts[i].to == 9 && cut.videoLength == 9, "its end dragged out past the end")
    cut.moveText(i, to: 20)
    #expect(cut.texts[i].from == 5, "it starts no later than the rest of the video ends: the clip's end here")
  }

  /// When the clips change, a text keeps its length (as an overlay clip does), and one that starts after the clips' end
  /// stays at its time.
  @Test func itKeepsItsLengthWhenTheClipsChange() throws {
    var cut = TimelineCut(edit: Self.edit, sourceLength: ["A": 20])
    let acrossMade = cut.addText(["Across"], size: 70, top: 800, at: 3.5)                  // 3.5–6.5
    let afterMade = cut.addText(["After"], size: 70, top: 800, at: 6)                      // 6–9
    let across = try #require(acrossMade), after = try #require(afterMade)
    let split = cut.split(at: 2)
    #expect(split)
    #expect(cut.texts[across].from == 3.5 && cut.texts[across].to == 6.5, "split: as it was")
    #expect(cut.texts[after].from == 6 && cut.texts[after].to == 9)
    // the first clip shortened by a second: the one over the clip moves up with its footage and keeps its 3 s; the one
    // after the end stays at its time
    cut.trimStart(0, to: 1)
    #expect(cut.duration == 4)
    #expect(cut.texts[across].from == 2.5 && cut.texts[across].to == 5.5, "\(cut.texts[across].from)–\(cut.texts[across].to)")
    #expect(cut.texts[after].from == 6 && cut.texts[after].to == 9 && cut.videoLength == 9)
    // one added with the playhead on the clips' very end starts there, with no footage under it: the last clip trimmed
    // shorter leaves it where it is (as an overlay clip), not gone
    var atEnd = TimelineCut(edit: Self.edit, sourceLength: ["A": 20])
    let endMade = atEnd.addText(["At the end"], size: 70, top: 800, at: 5)
    let e = try #require(endMade)
    #expect(atEnd.texts[e].from == 5 && atEnd.texts[e].to == 8)
    atEnd.trimEnd(0, to: 4)
    #expect(atEnd.texts.count == 1 && atEnd.texts[0].from == 5 && atEnd.texts[0].to == 8, "\(atEnd.texts.map { ($0.from, $0.to) })")
  }

  /// The saved video runs to the text's end, the text drawn over the background after the clip (a 1 s blue photo, a white
  /// text 0.5–2 s: the video is 2 s, and at 1.5 s the text shows on the black after the clip).
  @Test(.media) func theSavedVideoRunsToTheTextsEnd() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("text-past-end-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let blue = root.appendingPathComponent("blue.png")
    try ClipOverlayRenderTests.writePhoto(blue, r: 0, g: 0, b: 1)
    let json: [String: Any] = ["format": ["width": 180, "height": 320, "fps": 30], "pieces": [["clip": "blue", "in": 0.0, "out": 1.0, "pushIn": 0.0]],
                               "texts": [["lines": ["MMMM"], "size": 60, "top": 130, "from": 0.5, "to": 2.0, "color": "#FFFFFF"]]]
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: json))
    #expect(doc.duration == 2)
    let out = root.appendingPathComponent("out.mp4")
    var options = RenderOptions(); options.audio = false
    _ = try await Renderer(doc, media: ["blue": blue]).render(to: out, options: options)
    let length = try await AVURLAsset(url: out).load(.duration).seconds
    #expect(abs(length - 2) < 0.05, "the saved video is \(length) s, the text ends at 2 s")
    let f = try await KeyframeRenderTests.frame(out, at: 1.5)
    let w = f.width, h = f.height
    var rgba = [UInt8](repeating: 0, count: w * h * 4)
    PictureColor.context.render(CIImage(cgImage: f), toBitmap: &rgba, rowBytes: w * 4, bounds: CGRect(x: 0, y: 0, width: w, height: h), format: .RGBA8, colorSpace: PictureColor.delivery)
    let white = stride(from: 0, to: rgba.count, by: 4).filter { rgba[$0] > 200 && rgba[$0 + 1] > 200 && rgba[$0 + 2] > 200 }.count
    let blueLeft = stride(from: 0, to: rgba.count, by: 4).filter { rgba[$0 + 2] > 150 && rgba[$0] < 80 }.count
    #expect(white > 100, "no text after the clip: \(white) white pixels")
    #expect(blueLeft < 50, "the clip is still showing at 1.5 s: \(blueLeft) blue pixels")
  }
}
