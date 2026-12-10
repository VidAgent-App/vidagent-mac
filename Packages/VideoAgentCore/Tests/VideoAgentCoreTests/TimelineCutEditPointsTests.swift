import Testing
import Foundation
@testable import VideoAgentCore

@Suite struct TimelineCutEditPointsTests {
  /// Clips of 3, 4 and 2 s (cuts at 3 and 7, the clips' end at 9); a text 1–2, a sticker 5–6.5, a song 0.5 to 20, a
  /// sound right on the cut at 3.
  private let edit: [String: Any] = [
    "pieces": [["clip": "a", "in": 0.0, "out": 3.0], ["clip": "b", "in": 0.0, "out": 4.0], ["clip": "c", "in": 0.0, "out": 2.0]],
    "texts": [["lines": ["hi"], "size": 0.08, "top": 0.4, "from": 1.0, "to": 2.0]],
    "overlays": [["image": "star", "x": 0.5, "y": 0.5, "size": 0.2, "from": 5.0, "to": 6.5]],
    "audio": ["tracks": [["clip": "song", "from": 0.5, "to": 20.0], ["clip": "fx", "from": 3.0, "to": 3.5]]],
  ]

  @Test func theStopsAreTheCutsAndTheEdgesOfWhatsOverThem() {
    let cut = TimelineCut(edit: edit)
    #expect(cut.editPoints == [0, 0.5, 1, 2, 3, 3.5, 5, 6.5, 7, 9, 20])
  }

  @Test func downGoesToTheNextAndUpToThePrevious() {
    let cut = TimelineCut(edit: edit)
    #expect(cut.editPoint(from: 4, forward: true) == 5)
    #expect(cut.editPoint(from: 4, forward: false) == 3.5)
    #expect(cut.editPoint(from: 3, forward: true) == 3.5)             // from a cut: on to the next one
    #expect(cut.editPoint(from: 3, forward: false) == 2)
    #expect(cut.editPoint(from: 3.0004, forward: false) == 2)         // a hair off a cut is on it
    #expect(cut.editPoint(from: 8, forward: true) == 9)               // the clips' end
    #expect(cut.editPoint(from: 9, forward: true) == 20)              // the video's, where the song ends
    #expect(cut.editPoint(from: 20, forward: true) == nil)
    #expect(cut.editPoint(from: 0, forward: false) == nil)
  }

  @Test func anOverlayPastTheMainTracksEndMakesTheVideoLonger() {
    var e = edit
    e["clipOverlays"] = [["clip": "o", "in": 0.0, "out": 4.0, "from": 8.0, "x": 0.5, "y": 0.5, "size": 0.5]]
    let cut = TimelineCut(edit: e)
    #expect(cut.editPoints.suffix(4) == [8, 9, 12, 20])              // its start, the main track's end, its end, the song's (the video's)
    #expect(cut.editPoint(from: 9, forward: true) == 12)
  }

  @Test func aCutAfterASpedUpClipIsStoppedOnExactly() {
    // a 1 s clip at 3x: the cut is at a third of a second, which no millisecond is
    let cut = TimelineCut(edit: ["pieces": [["clip": "a", "in": 0.0, "out": 1.0, "speed": 3.0], ["clip": "b", "in": 0.0, "out": 2.0]]])
    let stop = cut.editPoint(from: 0, forward: true)!
    #expect(stop == cut.starts[1])
    #expect(cut.index(at: stop) == 1)                                 // the playhead there is on the second clip
    #expect(cut.editPoint(from: stop, forward: false) == 0)
  }

  @Test func justClips() {
    let cut = TimelineCut(edit: ["pieces": [["clip": "a", "in": 0.0, "out": 3.0]]])
    #expect(cut.editPoints == [0, 3])
    #expect(cut.editPoint(from: 1, forward: true) == 3 && cut.editPoint(from: 1, forward: false) == 0)
  }
}
