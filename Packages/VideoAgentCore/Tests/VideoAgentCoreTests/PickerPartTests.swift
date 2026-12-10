import Testing
import Foundation
@testable import VideoAgentCore

// The picker's Trim: a clip picked with only part of it chosen lands as that part, on the main track or the overlay
// lane, and its ends pull back out to what was trimmed off.

private func edit() -> [String: Any] {
  ["format": ["width": 1080, "height": 1920, "fps": 30], "pieces": [["clip": "A", "in": 0.0, "out": 4.0]]]
}

@Test func aTrimmedPickLandsAsItsPartAndItsEndsComeBackOut() throws {
  var cut = TimelineCut(edit: edit())
  // a 32 s clip, 3.2 s to 17.9 s of it chosen: 14.7 s on the timeline
  let ok1 = cut.insert("V", at: 1, length: 32, photo: false, part: 3.2...17.9)
  #expect(ok1)
  let p = cut.pieces[1]
  #expect(p.clip == "V" && p.a == 3.2 && p.b == 17.9 && !p.photo)
  #expect(abs(cut.duration - (4 + 14.7)) < 1e-9)
  // the right end pulled out brings the cut-off part back, as far as the clip goes; the left end too
  cut.trimEnd(1, to: 23.9)
  #expect(cut.pieces[1].b == 23.9)
  cut.trimEnd(1, to: 99)
  #expect(cut.pieces[1].b == 32)
  cut.trimStart(1, to: 0)
  #expect(cut.pieces[1].a == 0)
  // saved as the part, read back the same
  var cut2 = TimelineCut(edit: edit())
  let ok2 = cut2.insert("V", at: 1, length: 32, photo: false, part: 3.2...17.9)
  #expect(ok2)
  let saved = cut2.apply(to: edit())
  let pieces = try #require(saved["pieces"] as? [[String: Any]])
  #expect(pieces[1]["clip"] as? String == "V" && pieces[1]["in"] as? Double == 3.2 && pieces[1]["out"] as? Double == 17.9)
  let back = TimelineCut(edit: saved, sourceLength: ["V": 32])
  #expect(back.pieces[1].clip == "V" && back.pieces[1].a == 3.2 && back.pieces[1].b == 17.9)
}

@Test func aPickWithoutAPartComesInWholeAndAPartIsKeptInsideTheClip() {
  var cut = TimelineCut(edit: edit())
  let ok3 = cut.insert("V", at: 0, length: 10, photo: false)
  #expect(ok3)
  #expect(cut.pieces[0].a == 0 && cut.pieces[0].b == 10)
  // a part past the clip's end is cut to it; one before its start starts at 0
  let ok4 = cut.insert("W", at: 0, length: 10, photo: false, part: -2...30)
  #expect(ok4)
  #expect(cut.pieces[0].a == 0 && cut.pieces[0].b == 10)
  let ok5 = cut.insert("X", at: 0, length: 10, photo: false, part: 6...30)
  #expect(ok5)
  #expect(cut.pieces[0].a == 6 && cut.pieces[0].b == 10)
  // too short a part isn't added, and nothing changes
  let before = cut.pieces
  let ok6 = cut.insert("Y", at: 0, length: 10, photo: false, part: 5...5.05)
  #expect(!ok6)
  #expect(cut.pieces == before)
  // a photo has no part: it's on screen for its seconds
  let ok7 = cut.insert("P", at: 0, length: 3, photo: true, part: 1...2)
  #expect(ok7)
  #expect(cut.pieces[0].a == 0 && cut.pieces[0].b == 3 && cut.pieces[0].photo)
}

@Test func aTrimmedOverlayLandsAsItsPartAndItsEndsComeBackOut() throws {
  var cut = TimelineCut(edit: edit())
  let made = cut.addClipOverlay("V", length: 32, photo: false, aspect: 9.0 / 16, at: 1, part: 3.2...17.9)
  let i = try #require(made)
  var o = cut.clipOverlays[i]
  #expect(o.a == 3.2 && o.b == 17.9 && o.from == 1 && abs(o.to - 15.7) < 1e-9)
  #expect(cut.sourceLength["V"] == 32)
  // its end goes out to the clip's end, its start back to the clip's start
  let out = cut.trimClipOverlayEnd(i, to: 100)
  #expect(out)
  o = cut.clipOverlays[i]
  #expect(o.b == 32 && abs(o.to - (1 + 28.8)) < 1e-9)
  let back = cut.trimClipOverlayStart(i, to: 0)
  #expect(back)
  #expect(cut.clipOverlays[i].a == 2.2 && cut.clipOverlays[i].from == 0)
  // saved as the part
  var cut2 = TimelineCut(edit: edit())
  let jMade = cut2.addClipOverlay("V", length: 32, photo: false, at: 1, part: 3.2...17.9)
  let j = try #require(jMade)
  let list = try #require(cut2.apply(to: edit())["clipOverlays"] as? [[String: Any]])
  #expect(list[j]["in"] as? Double == 3.2 && list[j]["out"] as? Double == 17.9 && list[j]["from"] as? Double == 1)
  // a photo overlay has no part
  let pMade = cut2.addClipOverlay("P", length: 3, photo: true, at: 0, part: 1...2)
  let p = try #require(pMade)
  #expect(cut2.clipOverlays[p].a == 0 && cut2.clipOverlays[p].b == 3)
}
