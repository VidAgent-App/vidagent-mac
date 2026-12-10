import Testing
import Foundation
@testable import VideoAgentCore

@Suite struct TimelineCutDeleteSidesTests {
  /// Clip a 0–4, b 10–16 (with a fade in from a), c 0–2: 12 s. A text early in b and one late in b, a sticker on c, a
  /// sound effect on c, a song from the start.
  private let edit: [String: Any] = [
    "pieces": [
      ["clip": "a", "in": 0.0, "out": 4.0],
      ["clip": "b", "in": 10.0, "out": 16.0, "gainDb": -4.0],
      ["clip": "c", "in": 0.0, "out": 2.0],
    ],
    "transitions": [["at": 4.0, "kind": "fade", "dur": 0.5]],
    "texts": [
      ["lines": ["early"], "size": 0.08, "top": 0.4, "from": 4.5, "to": 5.5],
      ["lines": ["late"], "size": 0.08, "top": 0.4, "from": 8.5, "to": 9.5],
    ],
    "overlays": [["image": "star", "x": 0.5, "y": 0.5, "size": 0.2, "from": 10.5, "to": 11.5]],
    "audio": ["tracks": [["clip": "song", "from": 0.0, "to": 12.0]]],
  ]

  @Test func qTakesOutTheClipUpToThePlayhead() {
    var cut = TimelineCut(edit: edit)
    let r1 = cut.deleteSide(1, at: 7, before: true)
    #expect(r1)                   // 3 s into b
    #expect(cut.pieces.map(\.clip) == ["a", "b", "c"])
    #expect(cut.pieces[1].a == 13 && cut.pieces[1].b == 16 && cut.pieces[1].gainDb == -4)
    #expect(cut.duration == 9)
    #expect(cut.pieces[1].transition?.kind == "fade")                // the fade into b stays on its cut
    #expect(cut.texts.map(\.lines) == [["late"]])                     // the early text was on what went
    #expect(cut.texts[0].from == 5.5)                                 // the late one moved up with its footage
    #expect(cut.overlays[0].from == 7.5)                              // so did the sticker on c
    #expect(cut.tracks[0].from == 0 && cut.tracks[0].to == 12)        // the song stays put
    let out = cut.apply(to: edit)
    #expect((out["transitions"] as? [[String: Any]])?.first?["at"] as? Double == 4)
  }

  @Test func wTakesOutTheClipFromThePlayheadToItsEnd() {
    var cut = TimelineCut(edit: edit)
    let r2 = cut.deleteSide(1, at: 7, before: false)
    #expect(r2)
    #expect(cut.pieces.map(\.clip) == ["a", "b", "c"])
    #expect(cut.pieces[1].a == 10 && cut.pieces[1].b == 13)
    #expect(cut.duration == 9)
    #expect(cut.pieces[1].transition?.kind == "fade")
    #expect(cut.texts.map(\.lines) == [["early"]] && cut.texts[0].from == 4.5)
    #expect(cut.overlays[0].from == 7.5)
  }

  @Test func theFirstAndLastClipsToo() {
    var cut = TimelineCut(edit: edit)
    let r3 = cut.deleteSide(0, at: 1, before: true)
    #expect(r3)
    #expect(cut.pieces[0].a == 1 && cut.pieces[0].b == 4 && cut.duration == 11)
    let r4 = cut.deleteSide(2, at: 10, before: false)
    #expect(r4)                 // c now 9–11: its last second
    #expect(cut.pieces[2].a == 0 && cut.pieces[2].b == 1 && cut.duration == 10)
  }

  @Test func nothingWhenThePlayheadIsntInsideTheClip() {
    var cut = TimelineCut(edit: edit)
    let before = cut
    let r5 = cut.deleteSide(1, at: 4, before: true)
    #expect(!r5)                  // on its first frame: nothing before it
    let r6 = cut.deleteSide(1, at: 4.05, before: true)
    #expect(!r6)               // a sliver: under the shortest length
    let r7 = cut.deleteSide(1, at: 9.95, before: false)
    #expect(!r7)
    let r8 = cut.deleteSide(1, at: 2, before: true)
    #expect(!r8)                  // in a, not b
    let r9 = cut.deleteSide(5, at: 2, before: true)
    #expect(!r9)
    #expect(cut == before)
  }

  @Test func aReversedOrSpedUpClipLosesThePartThatPlaysThere() {
    var e = edit
    e["pieces"] = [["clip": "a", "in": 0.0, "out": 4.0], ["clip": "b", "in": 10.0, "out": 16.0, "speed": 2.0, "reverse": true]]
    var cut = TimelineCut(edit: e)                                    // b is 3 s on the timeline, footage 16 back to 10
    let r10 = cut.deleteSide(1, at: 5, before: true)
    #expect(r10)                   // its first second on the timeline: footage 16–14
    #expect(cut.pieces[1].a == 10 && cut.pieces[1].b == 14 && cut.pieces[1].reversed && cut.pieces[1].speed == 2)
    #expect(cut.duration == 6)
  }

  @Test func aPhotoGetsShorter() {
    var cut = TimelineCut(edit: ["pieces": [["clip": "p", "in": 0.0, "out": 3.0], ["clip": "a", "in": 0.0, "out": 2.0]]], photos: ["p"])
    let r11 = cut.deleteSide(0, at: 1, before: false)
    #expect(r11)
    #expect(cut.pieces[0].photo && abs(cut.pieces[0].length - 1) < 0.001 && cut.duration == 3)
    #expect(cut.pieces[0].pushIn == nil)                              // still pushing in as before (a split stops it)
  }
}
