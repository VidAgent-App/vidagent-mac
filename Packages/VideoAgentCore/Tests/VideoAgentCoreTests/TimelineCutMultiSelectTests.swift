import Testing
import Foundation
@testable import VideoAgentCore

@Suite struct TimelineCutMultiSelectTests {
  private let edit: [String: Any] = [
    "pieces": [["clip": "a", "in": 0.0, "out": 6.0]],
    "texts": [
      ["lines": ["one"], "size": 0.08, "top": 0.4, "from": 0.0, "to": 1.0],
      ["lines": ["two"], "size": 0.08, "top": 0.4, "from": 1.0, "to": 2.0],
      ["lines": ["three"], "size": 0.08, "top": 0.4, "from": 2.0, "to": 3.0],
    ],
    "overlays": [
      ["image": "star", "x": 0.5, "y": 0.5, "size": 0.2, "from": 0.0, "to": 2.0],
      ["image": "heart", "x": 0.5, "y": 0.5, "size": 0.2, "from": 2.0, "to": 4.0],
    ],
    "captions": ["style": "hype", "overrides": ["a:1.000": ["copies": [["dStart": 1, "dEnd": 1], ["dStart": 2, "dEnd": 2]]]]],
  ]

  @Test func aTextAndAStickerGoTogether() {
    var cut = TimelineCut(edit: edit)
    let r1 = cut.deletePicked(texts: [0, 2], stickers: [1], captions: [])
    #expect(r1)
    #expect(cut.texts.map(\.lines) == [["two"]])
    #expect(cut.overlays.map(\.image) == ["star"])
  }

  @Test func captionsGoAsTheirOwnDeleteTakesThem() {
    var cut = TimelineCut(edit: edit)
    // the line itself and both its copies, picked in any order
    let r2 = cut.deletePicked(texts: [1], stickers: [], captions: ["a:1.000+1", "a:1.000", "a:1.000+2"])
    #expect(r2)
    #expect(cut.texts.count == 2)
    let o = ((cut.apply(to: edit)["captions"] as! [String: Any])["overrides"] as! [String: [String: Any]])["a:1.000"]!
    #expect(o["hidden"] as? Bool == true)
    #expect((o["copies"] as? [[String: Any]] ?? []).isEmpty)
  }

  @Test func justTheSecondCopy() {
    var cut = TimelineCut(edit: edit)
    let r3 = cut.deletePicked(texts: [], stickers: [], captions: ["a:1.000+2"])
    #expect(r3)
    let o = ((cut.apply(to: edit)["captions"] as! [String: Any])["overrides"] as! [String: [String: Any]])["a:1.000"]!
    let copies = o["copies"] as! [[String: Any]]
    #expect(copies.count == 1 && copies[0]["dStart"] as? Double == 1 && o["hidden"] == nil)
  }

  @Test func nothingPickedIsNoChange() {
    var cut = TimelineCut(edit: edit)
    let before = cut
    let r4 = cut.deletePicked(texts: [], stickers: [], captions: [])
    #expect(!r4)
    let r5 = cut.deletePicked(texts: [7], stickers: [9], captions: [])
    #expect(!r5)
    #expect(cut == before)
  }
}
