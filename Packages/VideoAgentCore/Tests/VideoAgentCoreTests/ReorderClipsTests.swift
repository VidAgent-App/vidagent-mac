import Testing
import Foundation
@testable import VideoAgentCore

/// Clips reordered by hand (the timeline's long-press and drag): each piece keeps its settings, and what sits on its
/// footage (a title, a sound effect) goes with it; music stays where it is on the timeline.
@Suite struct ReorderClipsTests {
  /// A (5 s, cropped), B (3 s) and C (2 s); a title on B, a whoosh on C, music from the start.
  private func edit() -> [String: Any] {
    ["pieces": [["clip": "A", "in": 0.0, "out": 5.0, "crop": ["x": 10.0, "y": 0.0, "w": 100.0, "h": 200.0]],
                ["clip": "B", "in": 1.0, "out": 4.0, "note": "kept"],
                ["clip": "C", "in": 0.0, "out": 2.0]],
     "texts": [["text": "Hi", "at": 6.0]],
     "audio": ["tracks": [["clip": "song", "srcIn": 0.0, "from": 0.0, "to": 10.0]],
               "sounds": [["sound": "whoosh", "at": 9.0]]]]
  }

  @Test func aClipMovesWithWhatSitsOnIt() {
    var cut = TimelineCut(edit: edit(), sourceLength: ["A": 30, "B": 30, "C": 30])
    let moved = cut.move(2, to: 0)                       // C first: C (2) A (5) B (3)
    #expect(moved)
    #expect(cut.pieces.map(\.clip) == ["C", "A", "B"])
    if let peak = SoundLibrary.timing["whoosh"]?.peak {
      #expect(abs(cut.tracks.first { $0.sound != nil }!.from + peak - 1) < 0.001, "the whoosh 1 s into C, now at 1 s")
    }
    let out = cut.apply(to: edit())
    let pieces = out["pieces"] as! [[String: Any]]
    #expect(pieces.map { $0["clip"] as? String } == ["C", "A", "B"])
    #expect((pieces[1]["crop"] as? [String: Any])?["x"] as? Double == 10, "A keeps its crop")
    #expect(pieces[2]["note"] as? String == "kept", "B keeps its own fields")
    #expect((out["texts"] as! [[String: Any]])[0]["at"] as? Double == 8, "the title 1 s into B, now at 8 s")
    let audio = out["audio"] as! [String: Any]
    #expect((audio["sounds"] as! [[String: Any]])[0]["at"] as? Double == 1)
    #expect((audio["tracks"] as! [[String: Any]])[0]["from"] as? Double == 0, "music stays where it is")
  }

  @Test func addedMediaGoesInAtACutAndPushesTheRestAlong() {
    var cut = TimelineCut(edit: edit(), sourceLength: ["A": 30, "B": 30, "C": 30])
    let video = cut.insert("A", at: 1, length: 4, photo: false)   // the same video again, whole, after A
    let photo = cut.insert("P", at: 0, length: 3, photo: true)    // and a photo first
    let none = cut.insert("X", at: 9, length: 2, photo: false)
    #expect(video && photo && !none)
    #expect(cut.pieces.map(\.clip) == ["P", "A", "A", "B", "C"])
    #expect(cut.pieces[2].a == 0 && cut.pieces[2].b == 4 && cut.pieces[0].photo)
    let out = cut.apply(to: edit())
    #expect((out["texts"] as! [[String: Any]])[0]["at"] as? Double == 13, "the title stays on B: 3 + 5 + 4 + 1")
    let pieces = out["pieces"] as! [[String: Any]]
    #expect(pieces[2]["crop"] == nil && pieces[1]["crop"] != nil, "the new piece has none of A's settings")
  }

  @Test func edgesSnapToTheCutsAndTheLane() {
    let cut = TimelineCut(edit: edit(), sourceLength: ["A": 30, "B": 30, "C": 30])
    let points = cut.snapPoints()
    #expect(points.contains(5) && points.contains(8) && points.contains(10) && points.contains(0))
    if let whoosh = cut.tracks.firstIndex(where: { $0.sound != nil }) {
      #expect(!cut.snapPoints(exceptTrack: whoosh).contains(cut.tracks[whoosh].from), "a track doesn't snap to itself")
    }
    #expect(TimelineCut.snap(4.9, to: points, within: 0.2) == 5)
    #expect(TimelineCut.snap(4.5, to: points, within: 0.2) == nil, "too far: it stays free")
    #expect(TimelineCut.snap(7.97, to: [8, 7.9], within: 0.2) == 8, "the nearest")
  }

  @Test func nothingToMove() {
    var cut = TimelineCut(edit: edit(), sourceLength: ["A": 30, "B": 30, "C": 30])
    let same = cut.move(1, to: 1), past = cut.move(0, to: 3), before = cut.move(-1, to: 0)
    #expect(!same && !past && !before)
    #expect(cut.apply(to: edit())["pieces"] as? NSArray == edit()["pieces"] as? NSArray, "unchanged: as it came")
  }
}
