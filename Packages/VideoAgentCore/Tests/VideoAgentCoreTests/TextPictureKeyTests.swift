import Testing
import Foundation
@testable import VideoAgentCore

/// A text's picture key keeps its look's and typography's words rather than making them on every frame:
/// the same look gives the same key, a changed one another, however many looks came between.
@Suite struct TextPictureKeyTests {
  @Test func theKeyFollowsTheLookThroughItsKeptWords() throws {
    var cut = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 6.0]]])
    let added = cut.addText(["Hello"], size: 80, top: 400, at: 1)
    let i = try #require(added)
    cut.setTextLook(i, Cover.Look(fill: "#ffffff", glow: 0.45, glowColor: "#ff2d92"))
    let key = Graphics.textPictureKey(TimelineCut.textBlock(cut.texts[i]))
    #expect(Graphics.textPictureKey(TimelineCut.textBlock(cut.texts[i])) == key, "the same look, the same key")
    // a hundred other looks since (more than are kept): the first still gives its own key, made again the same
    for k in 0..<100 { _ = Graphics.described(Cover.Look(fill: "#ffffff", glow: Double(k) / 100, glowColor: "#00ff00")) }
    #expect(Graphics.textPictureKey(TimelineCut.textBlock(cut.texts[i])) == key, "the same after the kept words were let go")
    // a changed look: another key, and the words are the look's own
    cut.changeTextLook(i) { $0.glow = 0.9 }
    let changed = Graphics.textPictureKey(TimelineCut.textBlock(cut.texts[i]))
    #expect(changed != key)
    let look = try #require(cut.texts[i].look)
    #expect(Graphics.described(look) == String(describing: look))
  }
}
