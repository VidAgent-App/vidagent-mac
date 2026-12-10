// Moving or sizing one auto caption on the preview moves or sizes them all: the set's place is captions.top (and its
// look's x across), its size captions.size; a line placed or sized on its own keeps its difference and moves the same
// way.
import Testing
import Foundation
@testable import VideoAgentCore

/// A 9:16 edit with captions in Hype; line B was dragged on its own before (and has a copy with a box of its own), line C
/// has a size of its own.
private func captioned(_ extra: [String: Any] = [:]) -> [String: Any] {
  var c: [String: Any] = ["style": "hype",
                          "overrides": ["B:3.000": ["box": ["x": 81, "y": 400, "w": 918, "h": 120],
                                                    "copies": [["dStart": 1, "dEnd": 1, "box": ["x": 81, "y": 200, "w": 918, "h": 120]]]],
                                        "C:5.000": ["size": 90]]]
  for (k, v) in extra { c[k] = v }
  return ["format": ["width": 1080, "height": 1920, "fps": 30],
          "pieces": [["clip": "A", "in": 0.0, "out": 8.0]],
          "captions": c]
}

/// The lines as the runtime draws them for `captioned()`: A and C where the set sits (middle 1300), B where it was put.
private func lines(top: Double = 1300) -> [TimelineCaption] {
  func line(_ key: String, _ s: Double, _ box: EditDocument.Rect, size: Double = 100) -> TimelineCaption {
    var l = TimelineCaption(key: key, start: s, end: s + 2, words: [.init(text: "hi", raw: "hi", key: key)], style: "hype", box: box)
    l.size = size
    return l
  }
  return [line("A:1.000", 1, EditDocument.Rect(x: 81, y: top - 65, w: 918, h: 130)),
          line("B:3.000", 3, EditDocument.Rect(x: 81, y: 400, w: 918, h: 120)),
          line("B:3.000+1", 4, EditDocument.Rect(x: 81, y: 200, w: 918, h: 120)),
          line("C:5.000", 5, EditDocument.Rect(x: 81, y: top - 65, w: 918, h: 130), size: 90)]
}

private let frame = (width: 1080.0, height: 1920.0)

@Test func movingOneCaptionMovesThemAll() throws {
  let e = captioned()
  var cut = TimelineCut(edit: e)
  let before = cut
  cut.moveCaptionsTogether(lines(), from: "A:1.000", dx: 0, dy: 200, frame: frame)
  let c = try #require(cut.apply(to: e)["captions"] as? [String: Any])
  // the set's place: one top for every line (the runtime gives each line the same middle)
  #expect(c["top"] as? Double == 1500)
  #expect(c["appearance"] == nil, "a drag straight down wrote a place across")
  // the line put on its own, and its copy, keep their offset and move the same way
  let o = try #require(c["overrides"] as? [String: [String: Any]])
  #expect((o["B:3.000"]?["box"] as? [String: Double])?["y"] == 600)
  #expect(((o["B:3.000"]?["copies"] as? [[String: Any]])?.first?["box"] as? [String: Double])?["y"] == 400)
  #expect(o["C:5.000"]?["size"] as? Double == 90 && o["C:5.000"]?["box"] == nil, "a line with its own size took a place of its own")
  // (undo puts the cut before back, which writes the edit as it came: the UI test undoes the drag itself)
  #expect(NSDictionary(dictionary: before.apply(to: e)).isEqual(to: e))
}

@Test func draggingTheLinePutOnItsOwnMovesTheSetToo() throws {
  let e = captioned()
  var cut = TimelineCut(edit: e)
  // dragged by B, which sits apart: the set moves from where A and C sit, not from B's place
  cut.moveCaptionsTogether(lines(), from: "B:3.000", dx: 0, dy: -100, frame: frame)
  let c = try #require(cut.apply(to: e)["captions"] as? [String: Any])
  #expect(c["top"] as? Double == 1200)
  #expect(((c["overrides"] as? [String: [String: Any]])?["B:3.000"]?["box"] as? [String: Double])?["y"] == 300)
}

@Test func movingSidewaysPlacesThemAcrossAndStaysInTheFrame() throws {
  let e = captioned(["top": 1400])
  var cut = TimelineCut(edit: e)
  cut.moveCaptionsTogether(lines(top: 1400), from: "A:1.000", dx: 108, dy: 0, frame: frame)
  var c = try #require(cut.apply(to: e)["captions"] as? [String: Any])
  #expect((c["appearance"] as? [String: Any])?["x"] as? Double == 0.6)
  #expect(c["top"] as? Int == 1400, "a drag across moved the height")
  // far off the side: at most 0.9 of the width across (the runtime's limit); far down: the line stays in the frame
  cut = TimelineCut(edit: e)
  cut.moveCaptionsTogether(lines(top: 1400), from: "A:1.000", dx: 5000, dy: 5000, frame: frame)
  c = try #require(cut.apply(to: e)["captions"] as? [String: Any])
  #expect((c["appearance"] as? [String: Any])?["x"] as? Double == 0.9)
  #expect(c["top"] as? Double == 1855)                                   // 1920 less half the line
  // a new style for every caption keeps where they were put
  cut.setCaptionStyleEverywhere("karaoke")
  c = try #require(cut.apply(to: e)["captions"] as? [String: Any])
  #expect((c["appearance"] as? [String: Any])?["x"] as? Double == 0.9 && c["top"] as? Double == 1855)
}

@Test func pinchingOneCaptionSizesThemAll() throws {
  let e = captioned()
  var cut = TimelineCut(edit: e)
  cut.sizeCaptionsTogether(lines(), from: "A:1.000", scale: 1.5, frameWidth: 1080)
  let c = try #require(cut.apply(to: e)["captions"] as? [String: Any])
  #expect(c["size"] as? Double == 150)                                   // the set's: A drawn at 100 on a 1080 frame
  #expect((c["overrides"] as? [String: [String: Any]])?["C:5.000"]?["size"] as? Double == 135, "the line with a size of its own kept its difference")
  // on a frame of another width the set's size is still px of a 1080-wide one
  var wide = TimelineCut(edit: captioned())
  var l = lines()
  for i in l.indices { l[i].size = l[i].size.map { $0 * 2 } }
  wide.sizeCaptionsTogether(l, from: "A:1.000", scale: 0.5, frameWidth: 2160)
  #expect(wide.captionEdits.size == 50)
}

@Test func theCaptionsPlaceFollowsTheShapeOnce() throws {
  let e = captioned()
  var cut = TimelineCut(edit: e)
  cut.moveCaptionsTogether(lines(), from: "A:1.000", dx: 0, dy: 100, frame: frame)      // top 1400
  let changed = cut.setShape(TimelineCut.Shape(width: 1080, height: 1080))
  #expect(changed)
  let c = try #require(cut.apply(to: e)["captions"] as? [String: Any])
  #expect(c["top"] as? Double == 788, "\(String(describing: c["top"]))")                  // 1400 × 1080/1920, scaled once
}

@Test func aLookThatWobblesItsLinesMovesFromTheRuntimesHeight() throws {
  // the runtime put this line's box 40 px below the set's height (a look with its lines placed at random): the drag
  // moves the set from the height, not from the box
  let e = captioned()
  var l = lines()
  l[0].box = EditDocument.Rect(x: 81, y: 1340 - 65, w: 918, h: 130)
  l[0].top = 1300
  var cut = TimelineCut(edit: e)
  cut.moveCaptionsTogether(l, from: "A:1.000", dx: 0, dy: 100, frame: frame)
  #expect(cut.captionEdits.top == 1400)
}

@Test func aFingersWobbleDoesntMoveThemSideways() throws {
  let e = captioned()
  var cut = TimelineCut(edit: e)
  cut.moveCaptionsTogether(lines(), from: "A:1.000", dx: 6, dy: 120, frame: frame)
  let c = try #require(cut.apply(to: e)["captions"] as? [String: Any])
  #expect(c["appearance"] == nil, "a few px across wrote a place across")
  #expect(((c["overrides"] as? [String: [String: Any]])?["B:3.000"]?["box"] as? [String: Double])?["x"] == 81, "the line put on its own went sideways alone")
  // moved across and back near the middle: the middle again, the look's own width
  var back = TimelineCut(edit: captioned(["appearance": ["x": 0.7]]))
  back.moveCaptionsTogether(lines(), from: "A:1.000", dx: -205, dy: 0, frame: frame)
  #expect(back.captionEdits.appearance == nil)
}

@Test func aCopyTakingItsLinesBoxIsPlacedOnItsOwn() throws {
  // B's copy has no box of its own: it's drawn at B's, apart from the set, so it's no anchor for the set's height
  var e = captioned()
  var c = e["captions"] as! [String: Any]
  var o = c["overrides"] as! [String: Any]
  o["B:3.000"] = ["box": ["x": 81, "y": 400, "w": 918, "h": 120], "copies": [["dStart": 1, "dEnd": 1]]]
  c["overrides"] = o; e["captions"] = c
  var cut = TimelineCut(edit: e)
  cut.moveCaptionsTogether(lines(), from: "B:3.000+1", dx: 0, dy: 100, frame: frame)
  #expect(cut.captionEdits.top == 1400, "the set moved from the copy's height: \(String(describing: cut.captionEdits.top))")
}
