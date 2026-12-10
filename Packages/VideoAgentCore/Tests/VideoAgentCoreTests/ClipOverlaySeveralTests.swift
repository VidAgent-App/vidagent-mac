// Several overlays at once: the edit's list is the overlays back to front, the lane's rows are read off it (the lower
// the row, the further in front), a new one lands on the first row with room, a block dragged to another row and Layers'
// Front and Back change what's in front, a block slid or trimmed keeps its row while that has room and otherwise takes
// the next one down, the order is kept through a save, a split, a duplicate and a replace, and no more than six show at
// the same moment.
import Testing
import Foundation
@testable import VideoAgentCore

/// One clip, 12 s, 1080 × 1920.
private func edit() -> [String: Any] {
  ["format": ["width": 1080, "height": 1920, "fps": 30], "pieces": [["clip": "A", "in": 0.0, "out": 12.0]]]
}

/// The overlays' clips in the order they're kept (back to front).
private func clips(_ cut: TimelineCut) -> [String] { cut.clipOverlays.map(\.clip) }

/// A photo overlay named `clip` from `from` for `length` seconds: its place in the order.
private func add(_ cut: inout TimelineCut, _ clip: String, _ from: Double, _ length: Double) throws -> Int {
  let made = cut.addClipOverlay(clip, length: length, photo: true, at: from)
  return try #require(made, "\(clip) wasn't added")
}
/// The same with a video (its footage `length` long).
private func addVideo(_ cut: inout TimelineCut, _ clip: String, _ from: Double, _ length: Double) throws -> Int {
  let made = cut.addClipOverlay(clip, length: length, photo: false, at: from)
  return try #require(made, "\(clip) wasn't added")
}

@Test func theLanesRowsAreReadOffTheOrder() throws {
  TimelineCut.clipOverlayVideosForTests = 6           // (written for six: every device takes six)
  var cut = TimelineCut(edit: edit(), photos: ["P", "Q", "R", "S", "X"])
  // three that overlap each go a row down, the later in front; one that overlaps none is back on the first row
  _ = try add(&cut, "P", 0, 3)
  _ = try add(&cut, "Q", 1, 3)
  _ = try add(&cut, "R", 2, 3)
  _ = try add(&cut, "S", 6, 2)
  #expect(clips(cut) == ["P", "Q", "R", "S"] && cut.clipOverlayRows == [0, 1, 2, 0] && cut.clipOverlayPeak == 3)
  // the one in front at a moment is the lowest row's, which is the last in the order
  #expect(cut.clipOverlay(at: 2.5) == 2 && cut.clipOverlay(at: 1.5) == 1 && cut.clipOverlay(at: 0.5) == 0)
  #expect(cut.clipOverlay(at: 2.5, row: 0) == 0 && cut.clipOverlay(at: 2.5, row: 1) == 1)

  // an overlay sits under everything behind it that it shows with, even when a row above is empty at its moment: the
  // lane never shows the one in front on the higher row.
  var lane = TimelineCut(edit: ["format": ["width": 1080, "height": 1920], "pieces": [["clip": "A", "in": 0.0, "out": 12.0]],
                                "clipOverlays": [["clip": "P", "in": 0.0, "out": 4.0, "from": 0.0, "x": 0.5, "y": 0.5, "size": 0.5],
                                                 ["clip": "Q", "in": 0.0, "out": 6.0, "from": 0.0, "x": 0.5, "y": 0.5, "size": 0.5],
                                                 ["clip": "X", "in": 0.0, "out": 3.0, "from": 5.0, "x": 0.5, "y": 0.5, "size": 0.5]]], photos: ["P", "Q", "X"])
  #expect(lane.clipOverlayRows == [0, 1, 2])
  // Slid clear of Q it stays on its row; the order is as it was. Opened again, the rows are read off the order: then
  // it's on the first.
  lane.moveClipOverlay(2, to: 7)
  #expect(lane.clipOverlayRows == [0, 1, 2] && clips(lane) == ["P", "Q", "X"])
  #expect(TimelineCut(edit: lane.apply(to: edit()), photos: ["P", "Q", "X"]).clipOverlayRows == [0, 1, 0])
}

@Test func aNewOverlayLandsOnTheFirstRowWithRoom() throws {
  TimelineCut.clipOverlayVideosForTests = 6           // (written for six: every device takes six)
  var cut = TimelineCut(edit: edit(), photos: ["P", "Q", "X", "Y", "D"])
  _ = try add(&cut, "P", 0, 4)
  let q = try add(&cut, "Q", 0, 6)
  #expect(q == 1 && cut.clipOverlayRows == [0, 1])
  // at 5 s the first row is free: it lands there, behind Q on the row below
  let x = try add(&cut, "X", 5, 3)
  #expect(x == 1 && clips(cut) == ["P", "X", "Q"] && cut.clipOverlayRows == [0, 0, 1])
  #expect(cut.clipOverlay(at: 5.5) == 2, "Q, on the lower row, is the one in front")
  // over both rows, it takes the third: in front of them all
  let y = try add(&cut, "Y", 5, 1)
  #expect(y == 3 && cut.clipOverlayRows == [0, 0, 1, 2])

  // when the ones behind and in front of it aren't listed that way round (they never show together), the others go
  // back to front by row, and nothing between two that show together changes
  var odd = TimelineCut(edit: edit(), photos: ["P", "Q", "X", "Y", "D"])
  _ = try add(&odd, "P", 0, 4)
  _ = try add(&odd, "Q", 0, 2)
  _ = try add(&odd, "X", 0, 4)
  _ = try add(&odd, "Y", 5, 4)
  #expect(clips(odd) == ["P", "Q", "X", "Y"] && odd.clipOverlayRows == [0, 1, 2, 0])
  let d = try add(&odd, "D", 3, 3)                       // over P and Y (first row) and X (third): the second row is free
  #expect(clips(odd) == ["P", "Y", "Q", "D", "X"] && d == 3 && odd.clipOverlayRows == [0, 0, 1, 1, 2])
  #expect(odd.clipOverlay(at: 3.5) == 4 && odd.clipOverlay(at: 5.5) == 3)
}

@Test func aBlockDraggedToAnotherRowChangesWhatsInFront() throws {
  TimelineCut.clipOverlayVideosForTests = 6           // (written for six: every device takes six)
  var cut = TimelineCut(edit: edit(), photos: ["P", "Q", "X"])
  _ = try add(&cut, "P", 0, 4)
  _ = try add(&cut, "Q", 0, 6)
  var x = try add(&cut, "X", 5, 3)                       // on the first row, behind Q
  // dragged down a row: Q is on that one, so it takes the next, in front of Q
  x = cut.moveClipOverlay(x, rows: 1)
  #expect(clips(cut) == ["P", "Q", "X"] && x == 2 && cut.clipOverlayRows == [0, 1, 2] && cut.clipOverlay(at: 5.5) == x)
  // dragged up a row: Q's again, so on to the first, behind Q
  x = cut.moveClipOverlay(x, rows: -1)
  #expect(clips(cut) == ["P", "X", "Q"] && x == 1 && cut.clipOverlayRows == [0, 0, 1] && cut.clipOverlay(at: 5.5) == 2)
  // up from the first row, and down or up by nothing: it stays
  let stayed = cut.moveClipOverlay(x, rows: -2), same = cut.moveClipOverlay(x, rows: 0)
  #expect(stayed == 1 && same == 1 && clips(cut) == ["P", "X", "Q"])
  // dragged far down it's in front of what it shows with, and the rows close up under what's behind it
  x = cut.moveClipOverlay(x, rows: 5)
  #expect(clips(cut) == ["P", "Q", "X"] && cut.clipOverlayRows == [0, 1, 2])
  // Q dragged up has no row with room above (P is on the first): it stays
  let q = cut.moveClipOverlay(1, rows: -1)
  #expect(q == 1 && clips(cut) == ["P", "Q", "X"])
  // P dragged down past Q: in front of Q, and X (which only showed with Q) is still in front of Q
  let p = cut.moveClipOverlay(0, rows: 2)
  #expect(clips(cut)[p] == "P" && cut.clipOverlay(at: 1) == p && cut.clipOverlay(at: 5.5) == cut.clipOverlays.firstIndex { $0.clip == "X" })

  // dragged up past the top it takes the highest row with room: W 0–2 and Y 1–10 are over X 0–10, and Z, 5–10, put on
  // the fourth row then dragged up three or thirty rows lands on the second (free once W has ended), behind Y
  var tall = TimelineCut(edit: edit(), photos: ["X", "W", "Y", "Z"])
  _ = try add(&tall, "X", 0, 10)
  _ = try add(&tall, "W", 0, 2)
  _ = try add(&tall, "Y", 1, 9)
  var z = try add(&tall, "Z", 5, 5)
  #expect(clips(tall) == ["X", "W", "Z", "Y"] && tall.clipOverlayRows == [0, 1, 1, 2], "Z lands on the first row with room at 5 s, the second")
  z = tall.moveClipOverlay(z, rows: 2)
  #expect(tall.clipOverlayRows[z] == 3 && tall.clipOverlay(at: 6) == z)
  for far in [-3, -30] {
    var up = tall
    let at = up.moveClipOverlay(z, rows: far)
    #expect(up.clipOverlayRows[at] == 1 && up.clipOverlay(at: 6) == up.clipOverlays.firstIndex { $0.clip == "Y" }, "dragged \(far) rows")
  }
}

@Test func aBlockSlidOrTrimmedKeepsItsRowWhileThatHasRoom() throws {
  TimelineCut.clipOverlayVideosForTests = 6           // (written for six: every device takes six)
  // P 0–3 and Q 5–8, both on the first row
  var cut = TimelineCut(edit: edit(), photos: ["P", "Q", "X"])
  _ = try add(&cut, "P", 0, 3)
  _ = try add(&cut, "Q", 5, 3)
  #expect(cut.clipOverlayRows == [0, 0])
  // P slid onto Q's time: its row is taken there, so it goes down one, in front of Q, and Q stays where it was
  var base = cut
  cut.moveClipOverlay(0, to: 4)
  var p = cut.settleClipOverlay(0, from: base)
  #expect(clips(cut) == ["Q", "P"] && p == 1 && cut.clipOverlayRows == [0, 1] && cut.clipOverlay(at: 5.5) == p)
  base = cut
  cut.moveClipOverlay(p, to: 0)
  p = cut.settleClipOverlay(p, from: base)
  #expect(cut.clipOverlayRows == [0, 1] && clips(cut)[p] == "P")
  // dragged up a row: on the first, beside Q
  p = cut.moveClipOverlay(p, rows: -1)
  #expect(cut.clipOverlayRows == [0, 0])
  // Q's start dragged back over P: Q, the one trimmed, is the one that goes down
  base = cut
  let q = try #require(cut.clipOverlays.firstIndex { $0.clip == "Q" })
  cut.trimClipOverlayStart(q, to: 2)
  let trimmed = cut.settleClipOverlay(q, from: base)
  #expect(clips(cut)[trimmed] == "Q" && cut.clipOverlayRows[trimmed] == 1 && cut.clipOverlay(at: 2.5) == trimmed)
  // nothing moved: nothing changes, whatever the rows are
  let still = cut
  cut.settleClipOverlay(0, from: still); cut.settleClipOverlay(1, from: still)
  #expect(cut == still && clips(cut) == clips(still))

  // its row has room where it's slid to: it stays on it, behind what's on the rows below there. P 0–4 with Q 0–6 on
  // the row under it, and X 8–11 on the first row slid to 5–8, beside P and over Q
  var lane = TimelineCut(edit: edit(), photos: ["P", "Q", "X", "Y"])
  _ = try add(&lane, "P", 0, 4)
  _ = try add(&lane, "Q", 0, 6)
  let x = try add(&lane, "X", 8, 3)
  #expect(lane.clipOverlayRows == [0, 1, 0])
  base = lane
  lane.moveClipOverlay(x, to: 5)
  let slid = lane.settleClipOverlay(x, from: base)
  #expect(clips(lane) == ["P", "X", "Q"] && lane.clipOverlayRows == [0, 0, 1] && lane.clipOverlay(at: 5.5) == 2, "X stays on the first row, behind Q")
  // (with no row given to it the slide alone would have left it in front of Q, a row under it)
  var alone = base
  alone.moveClipOverlay(x, to: 5)
  #expect(clips(alone) == ["P", "Q", "X"] && alone.clipOverlayRows == [0, 1, 2])
  // slid on under P as well: the first row is taken, the second is Q's, so the third, in front of both
  base = lane
  lane.moveClipOverlay(slid, to: 3)
  let under = lane.settleClipOverlay(slid, from: base)
  #expect(clips(lane) == ["P", "Q", "X"] && under == 2 && lane.clipOverlayRows == [0, 1, 2])
  // a chain of overlays each slid over the end of the one before alternates between two rows; it doesn't step down
  var chain = TimelineCut(edit: edit(), photos: ["P", "Q", "X", "Y"])
  for (n, name) in ["P", "Q", "X", "Y"].enumerated() { _ = try add(&chain, name, Double(n) * 3, 2.5) }   // 0, 3, 6, 9: apart
  #expect(chain.clipOverlayRows == [0, 0, 0, 0])
  for (n, name) in ["Q", "X", "Y"].enumerated() {
    let j = try #require(chain.clipOverlays.firstIndex { $0.clip == name })
    base = chain
    chain.moveClipOverlay(j, to: chain.clipOverlays[j].from - Double(n + 1))                          // over the one before by half a second
    chain.settleClipOverlay(j, from: base)
  }
  let rows = Dictionary(uniqueKeysWithValues: zip(clips(chain), chain.clipOverlayRows))
  #expect(rows == ["P": 0, "Q": 1, "X": 0, "Y": 1], "\(rows)")
}

@Test func layersPutsAnOverlayInFrontOrBehind() throws {
  TimelineCut.clipOverlayVideosForTests = 6           // (written for six: every device takes six)
  var cut = TimelineCut(edit: edit(), photos: ["P", "Q", "R"])
  _ = try add(&cut, "P", 0, 4)
  _ = try add(&cut, "Q", 1, 4)
  _ = try add(&cut, "R", 2, 4)
  #expect(cut.clipOverlay(at: 3) == 2)
  // Front: P in front of them all, on the lowest row
  var p = cut.arrangeClipOverlay(0, front: true)
  #expect(p == 2 && clips(cut) == ["Q", "R", "P"] && cut.clipOverlayRows == [0, 1, 2] && cut.clipOverlay(at: 3) == p)
  // Back: behind them all again
  p = cut.arrangeClipOverlay(p, front: false)
  #expect(p == 0 && clips(cut) == ["P", "Q", "R"])
  // already there: nothing changes
  let before = cut
  cut.arrangeClipOverlay(0, front: false); cut.arrangeClipOverlay(2, front: true)
  #expect(cut == before)
  // the list dragged: front-most first, each one's new place by its old
  let moved = cut.reorderClipOverlays(frontFirst: [1, 2, 0])
  #expect(clips(cut) == ["P", "R", "Q"] && moved == [0: 0, 2: 1, 1: 2])
  // a list that isn't every overlay once changes nothing
  let none = cut.reorderClipOverlays(frontFirst: [0, 0, 1]), short = cut.reorderClipOverlays(frontFirst: [0, 1])
  #expect(none.isEmpty && short.isEmpty && clips(cut) == ["P", "R", "Q"])
}

@Test func theOrderIsKeptThroughASaveASplitADuplicateAndAReplace() throws {
  TimelineCut.clipOverlayVideosForTests = 6           // (written for six: every device takes six)
  // what another build wrote on each overlay goes with it as the order changes
  var e = edit()
  e["clipOverlays"] = [["clip": "P", "in": 0.0, "out": 4.0, "from": 0.0, "x": 0.5, "y": 0.5, "size": 0.5, "note": "first"],
                       ["clip": "Q", "in": 0.0, "out": 4.0, "from": 1.0, "x": 0.5, "y": 0.5, "size": 0.5, "note": "second"],
                       ["clip": "R", "in": 0.0, "out": 4.0, "from": 2.0, "x": 0.5, "y": 0.5, "size": 0.5, "note": "third"]]
  let photos: Set<String> = ["P", "Q", "R", "W"]
  var cut = TimelineCut(edit: e, photos: photos)
  cut.arrangeClipOverlay(0, front: true)                 // Q, R, P
  var saved = cut.apply(to: e)
  var list = try #require(saved["clipOverlays"] as? [[String: Any]])
  #expect(list.map { $0["clip"] as? String } == ["Q", "R", "P"] && list.map { $0["note"] as? String } == ["second", "third", "first"])
  // reopened, it's the same order and the same rows, and the render's document draws them in it
  var back = TimelineCut(edit: saved, photos: photos)
  #expect(clips(back) == ["Q", "R", "P"] && back.clipOverlayRows == [0, 1, 2])
  let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: saved))
  #expect(doc.clipOverlays.map(\.clip) == ["Q", "R", "P"])
  // saved again with nothing changed, nothing changes
  #expect(NSDictionary(dictionary: back.apply(to: saved)).isEqual(to: saved))

  // Split: the right half is straight after the left, so each is where the whole one was among the others
  let rightMade = back.splitClipOverlay(1, at: 4)        // R, 2–6, at 4
  let right = try #require(rightMade)
  #expect(right == 2 && clips(back) == ["Q", "R", "R", "P"] && back.clipOverlayRows == [0, 1, 1, 2])
  #expect(back.clipOverlay(at: 3) == 3 && back.clipOverlay(at: 5.5) == 2)
  var long = TimelineCut(edit: saved, photos: photos)
  long.trimClipOverlayEnd(0, to: 9)                      // Q, 1–9
  let copyMade = long.duplicateClipOverlay(0)
  let copy = try #require(copyMade)
  #expect(copy == 1 && clips(long) == ["Q", "Q", "R", "P"] && long.clipOverlays[copy].from == 9 && long.clipOverlayRows == [0, 0, 1, 2] && long.videoLength == 17)
  // Replace: another picture in the same place in the order
  let replaced = back.replaceClipOverlay(3, with: "W", length: 3, photo: true, aspect: 1, was: 1)
  #expect(replaced)
  #expect(clips(back) == ["Q", "R", "R", "W"] && back.clipOverlayRows == [0, 1, 1, 2])
  // and all of it through a save
  saved = back.apply(to: saved)
  list = try #require(saved["clipOverlays"] as? [[String: Any]])
  #expect(list.map { $0["clip"] as? String } == ["Q", "R", "R", "W"] && list.map { $0["note"] as? String } == ["second", "third", "third", "first"])
  #expect(clips(TimelineCut(edit: saved, photos: photos)) == ["Q", "R", "R", "W"])
}

@Test func anOverlayKeepsItsNameForTheEditorAsTheOrderChanges() throws {
  TimelineCut.clipOverlayVideosForTests = 6           // (written for six: every device takes six)
  var cut = TimelineCut(edit: edit(), photos: ["P", "Q", "R"])
  _ = try add(&cut, "P", 0, 4)
  _ = try add(&cut, "Q", 1, 4)
  _ = try add(&cut, "R", 2, 4)
  let tags = Dictionary(uniqueKeysWithValues: cut.clipOverlays.map { ($0.clip, $0.tag.value) })
  #expect(Set(tags.values).count == 3)
  // reordered, each is still found by its name
  cut.arrangeClipOverlay(0, front: true)
  cut.moveClipOverlay(0, rows: 3)
  #expect(cut.clipOverlays.allSatisfy { tags[$0.clip] == $0.tag.value })
  // a Split's right half and a Duplicate's copy are new overlays; the left half and the original keep theirs
  let q = try #require(cut.clipOverlays.firstIndex { $0.clip == "Q" })
  let rightMade = cut.splitClipOverlay(q, at: 3)
  let right = try #require(rightMade)
  let copyMade = cut.duplicateClipOverlay(right)
  let copy = try #require(copyMade)
  #expect(cut.clipOverlays[q].tag.value == tags["Q"])
  #expect(Set(cut.clipOverlays.map(\.tag.value)).count == cut.clipOverlays.count, "two overlays share a name: \(cut.clipOverlays.map(\.tag.value))")
  #expect(!tags.values.contains(cut.clipOverlays[right].tag.value) && !tags.values.contains(cut.clipOverlays[copy].tag.value))
  // the name isn't part of the cut: two cuts that differ only by it are the same (so it never makes an undo step)
  var other = cut
  other.clipOverlays[0].tag = TimelineCut.ClipOverlayTag(99)
  #expect(other == cut)
}

/// No more than six overlay videos show at once (each is a decoder open: TimelineCut.clipOverlayVideosAtOnce); a photo
/// still fits where six videos show.
@Test func noMoreThanSixOverlayVideosShowAtOnce() throws {
  TimelineCut.clipOverlayVideosForTests = 6           // (written for six: every device takes six)
  #expect(TimelineCut.clipOverlayVideosAtOnce == 6 && TimelineCut.clipOverlaysAtOnce == 12)
  let names = ["P", "Q", "R", "S", "T", "U", "V"]
  var cut = TimelineCut(edit: edit(), photos: Set(names), sourceLength: ["M": 8])
  for n in names.prefix(6) { _ = try addVideo(&cut, n, 2, 3) }                       // six at 2–5
  #expect(cut.clipOverlayRows == [0, 1, 2, 3, 4, 5] && cut.clipOverlayPeak == 6)
  // a seventh at that moment isn't added, and nothing changes
  let before = cut
  let seventhVideo = cut.addClipOverlay("N", length: 3, photo: false, at: 4)      // (a video's footage length isn't noted either)
  #expect(seventhVideo == nil && cut == before)
  #expect(!cut.clipOverlaysFull(adding: 3, at: 4, photo: true), "a photo still fits where six videos show")
  // and the editor can tell that's why: full there, not where they aren't, and not for an add refused for another reason
  #expect(cut.clipOverlaysFull(adding: 3, at: 4) && cut.clipOverlaysFull(adding: 3, at: 0.5) && !cut.clipOverlaysFull(adding: 3, at: 6))
  #expect(!cut.clipOverlaysFull(adding: 1.4, at: 0.5) && !cut.clipOverlaysFull(adding: 0, at: 4), "one that ends before they start, and one with no length")
  // where they aren't, it is
  // (footage before the part it shows, so its start can be pulled back into the six)
  let vMade = cut.addClipOverlay("V", length: 10, photo: false, at: 6, part: 2...5)
  let v = try #require(vMade)
  #expect(cut.clipOverlayRows[v] == 0 && cut.clipOverlayPeak == 6)
  // slid, or trimmed, into the six: refused, and it stays where it was
  let slidIn = cut.moveClipOverlay(v, to: 4)
  #expect(!slidIn && cut.clipOverlays[v].from == 6)
  let trimmedIn = cut.trimClipOverlayStart(v, to: 4.5)
  #expect(!trimmedIn && cut.clipOverlays[v].from == 6 && cut.clipOverlays[v].length == 3)
  let slidBeside = cut.moveClipOverlay(v, to: 5)
  #expect(slidBeside && cut.clipOverlays[v].from == 5, "up against them is fine")
  // made short and put before them, its end can't be dragged out under them either
  cut.trimClipOverlayEnd(v, to: 6)
  let slidBefore = cut.moveClipOverlay(v, to: 0.5)                              // 0.5–1.5
  let grown = cut.trimClipOverlayEnd(v, to: 2.5)
  #expect(slidBefore && !grown && cut.clipOverlays[v].to == 1.5)
  let upTo = cut.trimClipOverlayEnd(v, to: 2)
  #expect(upTo && cut.clipOverlays[v].to == 2 && cut.clipOverlayPeak == 6)
  // Duplicate where the copy, straight after it, would be a seventh over six: refused
  var tight = TimelineCut(edit: edit(), photos: Set(names))
  _ = try addVideo(&tight, "V", 2, 6)                                                // 2–8
  for n in names.prefix(6) { _ = try addVideo(&tight, n, 8, 6) }                     // six at 8–14, where the copy would go
  let held = tight
  let copy = tight.duplicateClipOverlay(try #require(tight.clipOverlays.firstIndex { $0.clip == "V" }))
  #expect(copy == nil && tight == held)
  // a video slowed so that it would run into the six keeps its speed
  var slow = TimelineCut(edit: edit(), photos: Set(names), sourceLength: ["M": 8])
  for n in names.prefix(6) { _ = try addVideo(&slow, n, 4, 3) }
  let mMade = slow.addClipOverlay("M", length: 2, photo: false, at: 1)           // 1–3
  let m = try #require(mMade)
  let tooSlow = slow.setClipOverlaySpeed(m, 0.5)                                 // would be 1–5
  #expect(!tooSlow && slow.clipOverlays[m].speed == 1 && slow.clipOverlays[m].to == 3)
  let slower = slow.setClipOverlaySpeed(m, 0.8)                                  // 1–3.5: fine
  #expect(slower && slow.clipOverlays[m].speed == 0.8)
  let again = slow.setClipOverlaySpeed(m, 0.5)                                   // refused again: it keeps the 0.8 it had
  #expect(!again && slow.clipOverlays[m].speed == 0.8)
  // a video moved onto the lane where six videos already show stays on the main track, and nothing changes
  var full = TimelineCut(edit: ["format": ["width": 1080, "height": 1920],
                                "pieces": [["clip": "A", "in": 0.0, "out": 4.0], ["clip": "B", "in": 0.0, "out": 3.0], ["clip": "A", "in": 4.0, "out": 9.0]]],
                         photos: Set(names))
  for n in names.suffix(6) { _ = try addVideo(&full, n, 3, 3) }                       // six from the first clip's last second, over the photo
  let was = full
  let moved = full.movePieceToOverlay(1, upright: CGSize(width: 1000, height: 1000))
  #expect(moved == nil && full == was && full.pieces.count == 3 && full.clipOverlays.count == 6)
  // a start plus a length isn't always exactly the next start (0.4 + 0.8 is a hair over 1.2): one that starts as six
  // end isn't with them
  var hair = TimelineCut(edit: edit(), photos: Set(names))
  for n in names.prefix(6) { _ = try addVideo(&hair, n, 0.4, 0.8) }
  #expect(hair.clipOverlays[0].to > 1.2, "the case isn't the inexact one it's meant to be")
  let beside = hair.addClipOverlay("V", length: 3, photo: true, at: 1.2)
  #expect(beside != nil && hair.clipOverlayPeak == 6)
  // a slowed video's copy starts on the first thousandth past its end (which isn't on one), so the two never show together
  var third = TimelineCut(edit: edit(), photos: [], sourceLength: ["M": 8])
  let sMade = third.addClipOverlay("M", length: 1, photo: false, at: 0)
  let sv = try #require(sMade)
  third.setClipOverlaySpeed(sv, 0.3)                                             // 0–3.333…
  let twinMade = third.duplicateClipOverlay(sv)
  let twin = try #require(twinMade)
  #expect(third.clipOverlays[twin].from == 3.334 && third.clipOverlayPeak == 1 && third.clipOverlayRows == [0, 0])

  // an edit that came with more (another build's) opens as it is, and what doesn't make it worse still works
  var e = edit()
  e["clipOverlays"] = names.map { ["clip": $0, "in": 0.0, "out": 3.0, "from": 2.0, "x": 0.5, "y": 0.5, "size": 0.5] as [String: Any] }
  var more = TimelineCut(edit: e, photos: [], sourceLength: Dictionary(uniqueKeysWithValues: names.map { ($0, 30.0) }))
  #expect(more.clipOverlays.count == 7 && more.clipOverlayPeak == 7 && more.clipOverlayRows == [0, 1, 2, 3, 4, 5, 6])
  let nudged = more.moveClipOverlay(6, to: 2.5), shortened = more.trimClipOverlayEnd(6, to: 4)
  #expect(nudged && shortened)
  more.arrangeClipOverlay(6, front: false)
  #expect(more.clipOverlays[0].clip == "V")
  let eighth = more.addClipOverlay("P", length: 3, photo: false, at: 3)
  #expect(eighth == nil)
  // and it's judged where the block is, not by the lane's worst moment: elsewhere on that lane six is still the most
  for n in names.prefix(6) { _ = try addVideo(&more, n, 8, 3) }
  let elsewhere = more.addClipOverlay("V", length: 3, photo: false, at: 9)
  #expect(elsewhere == nil && more.clipOverlays.count == 13)
  #expect((more.apply(to: e)["clipOverlays"] as? [[String: Any]])?.count == 13)
}

@Test func upToTwelveOverlaysShowAtOnceSixOfThemVideos() throws {
  TimelineCut.clipOverlayVideosForTests = 6           // (written for six: every device takes six)
  let names = (1...14).map { "P\($0)" }
  var cut = TimelineCut(edit: edit(), photos: Set(names), sourceLength: ["M": 30, "N": 30])
  for n in names.prefix(12) { _ = try add(&cut, n, 2, 3) }                      // twelve photos at 2–5
  #expect(cut.clipOverlayPeak == 12 && cut.clipOverlayVideoPeak == 0 && cut.clipOverlayRows == Array(0..<12))
  let before = cut
  let thirteenth = cut.addClipOverlay("P13", length: 3, photo: true, at: 4)
  let video = cut.addClipOverlay("M", length: 3, photo: false, at: 4)
  #expect(thirteenth == nil && video == nil && cut == before, "a thirteenth, photo or video, isn't added")
  #expect(cut.clipOverlaysFull(adding: 3, at: 4, photo: true) && cut.clipOverlaysFull(adding: 3, at: 4))
  // six videos and six photos together: full for both; with five videos, a sixth video still fits
  var mixed = TimelineCut(edit: edit(), photos: Set(names), sourceLength: ["M": 30])
  for _ in 0..<5 { _ = try addVideo(&mixed, "M", 2, 3) }
  for n in names.prefix(6) { _ = try add(&mixed, n, 2, 3) }
  #expect(mixed.clipOverlayPeak == 11 && mixed.clipOverlayVideoPeak == 5)
  #expect(!mixed.clipOverlaysFull(adding: 3, at: 3), "a sixth video fits")
  _ = try addVideo(&mixed, "M", 2, 3)
  #expect(mixed.clipOverlayPeak == 12 && mixed.clipOverlayVideoPeak == 6 && mixed.clipOverlaysFull(adding: 3, at: 3, photo: true))
  // a photo among them replaced by a video would be a seventh video: refused, nothing changes; by another photo, fine
  let photo = try #require(mixed.clipOverlays.firstIndex { $0.photo })
  let held = mixed
  let toVideo = mixed.replaceClipOverlay(photo, with: "M", length: 30, photo: false, aspect: 1, was: 1)
  #expect(!toVideo && mixed == held, "a photo replaced by a seventh video")
  let toPhoto = mixed.replaceClipOverlay(photo, with: "P13", length: 3, photo: true, aspect: 1, was: 1)
  #expect(toPhoto && mixed.clipOverlays[photo].clip == "P13" && mixed.clipOverlayVideoPeak == 6)
  // saved and read back as they are
  let saved = mixed.apply(to: edit())
  #expect((saved["clipOverlays"] as? [[String: Any]])?.count == 12)
}

/// A dragged or trimmed edge catches on the other overlays' starts and ends on any row, not on the dragged overlay's own,
/// which move with it: copies stacked on the rows below line up with each other.
@Test func overlayEdgesAreSnapPoints() throws {
  TimelineCut.clipOverlayVideosForTests = 6           // (written for six: every device takes six)
  var cut = TimelineCut(edit: edit(), photos: ["P", "Q", "W"])
  _ = try add(&cut, "P", 2.4, 3)
  _ = try add(&cut, "Q", 3.1, 4)
  _ = try add(&cut, "W", 1.5, 1)
  // (by name: seating each new one can change the order)
  let p = try #require(cut.clipOverlays.firstIndex { $0.clip == "P" }), w = try #require(cut.clipOverlays.firstIndex { $0.clip == "W" })
  let near = { (points: [Double], t: Double) in points.contains { abs($0 - t) < 1e-9 } }
  let all = cut.snapPoints()
  #expect([2.4, 5.4, 3.1, 7.1, 1.5, 2.5].allSatisfy { near(all, $0) }, "every overlay's start and end")
  let others = cut.snapPoints(exceptOverlay: w)
  #expect(near(others, 2.4) && near(others, 3.1) && near(others, 7.1) && !near(others, 1.5) && !near(others, 2.5), "not its own")
  // the white piece dragged so its start is near the masked copy's start catches on it, wherever it is in the order
  #expect(TimelineCut.snap(2.44, to: others, within: 0.1) == 2.4)
  // a trimmed start catches on the start of the overlay above, and not on its own end
  let forP = cut.snapPoints(exceptOverlay: p)
  #expect(TimelineCut.snap(3.06, to: forP, within: 0.1) == 3.1 && !near(forP, 5.4) && !near(forP, 2.4))
  #expect(cut.clipOverlayEdges(except: p).sorted() == [1.5, 2.5, 3.1, 7.1])
  // (every lane's drag reads these same points: a sound, text, effect or filter dragged catches on them too)
}

/// How many overlays show at once: twelve, videos or photos.
@Test func howManyOverlaysShowAtOnce() {
  #expect(TimelineCut.clipOverlaysAtOnce == 12)
  #expect(TimelineCut.collageMost == 7, "a collage's layouts go to seven")
}

/// A block trimmed or slid along its row stays on it: only a drag onto another row moves it there. A row nobody's
/// on any more closes up; opened again, the rows are read off the order.
@Test func aBlockStaysOnTheRowItWasPutOn() throws {
  // P 0–3, Q 1–4, R 2–5 on rows 1–3, and the white piece X 2.5–6 on row 4 (over Q and R)
  var cut = TimelineCut(edit: edit(), photos: ["P", "Q", "R", "X"])
  for (name, from, length) in [("P", 0.0, 3.0), ("Q", 1, 3), ("R", 2, 3), ("X", 2.5, 3.5)] { _ = try add(&cut, name, from, length) }
  func row(_ clip: String) -> Int { cut.clipOverlayRows[cut.clipOverlays.firstIndex { $0.clip == clip }!] }
  func at(_ clip: String) -> Int { cut.clipOverlays.firstIndex { $0.clip == clip }! }
  #expect(["P", "Q", "R", "X"].map(row) == [0, 1, 2, 3])
  // trimmed down to its last 0.1 s, over none of them: still on its row (worked out afresh, it went up to the first)
  var base = cut
  do { let x = at("X"), ok = cut.trimClipOverlayStart(x, to: 5.9); #expect(ok) }
  _ = cut.settleClipOverlay(at("X"), from: base)
  #expect(row("X") == 3, "\(cut.clipOverlayRows)")
  // slid along its row, clear of everything: still there
  base = cut
  do { let x = at("X"), ok = cut.moveClipOverlay(x, to: 8); #expect(ok) }
  _ = cut.settleClipOverlay(at("X"), from: base)
  #expect(row("X") == 3 && ["P", "Q", "R"].map(row) == [0, 1, 2])
  // the others trimmed or slid keep theirs too
  base = cut
  do { let r = at("R"), ok = cut.trimClipOverlayEnd(r, to: 2.3); #expect(ok) }
  _ = cut.settleClipOverlay(at("R"), from: base)
  #expect(row("R") == 2)
  // dragged a row up: there
  _ = cut.moveClipOverlay(at("X"), rows: -1)
  #expect(row("X") == 2 && row("R") == 2)
  // a row emptied closes up: Q deleted, R and X come up one
  do { let q = at("Q"), ok = cut.deleteClipOverlay(q); #expect(ok) }
  #expect(row("P") == 0 && row("R") == 1 && row("X") == 1)
  // a drag to another row alone is a change (an undo step, and the lane draws it)
  let before = cut
  _ = cut.moveClipOverlay(at("X"), rows: 1)
  #expect(cut != before && row("X") == 2)
  cut = before
  // Layers' new order decides the rows again: none is left a row down with nothing above it
  var layered = cut
  let lp = at("P")
  _ = layered.arrangeClipOverlay(lp, front: true)
  #expect(layered.clipOverlayRows == TimelineCut(edit: layered.apply(to: edit()), photos: ["P", "R", "X"]).clipOverlayRows, "as read off the order")
  // opened again: read off the order alone (the rows aren't saved), X over nothing on the first row
  let back = TimelineCut(edit: cut.apply(to: edit()), photos: ["P", "R", "X"])
  #expect(back.clipOverlayRows[back.clipOverlays.firstIndex { $0.clip == "X" }!] == 0)
}

/// A row a delete closed up stays closed when another overlay comes: P 0–2, Q 1–3 and R
/// 2.5–4 on rows 1–3; Q deleted, R shows on row 2; S added at 0–1 goes beside P's row's neighbour, and R stays put.
@Test func aRowClosedUpStaysClosed() throws {
  // (opened from an edit: the rows read off the order)
  func photo(_ clip: String, _ from: Double, _ length: Double) -> [String: Any] {
    ["clip": clip, "in": 0.0, "out": length, "from": from, "x": 0.5, "y": 0.5, "size": 0.5]
  }
  var opened = edit()
  opened["clipOverlays"] = [photo("P", 0, 2), photo("Q", 1, 2), photo("R", 2.5, 1.5)]
  var cut = TimelineCut(edit: opened, photos: ["P", "Q", "R", "S"])
  func row(_ clip: String) -> Int { cut.clipOverlayRows[cut.clipOverlays.firstIndex { $0.clip == clip }!] }
  #expect(["P", "Q", "R"].map(row) == [0, 1, 2])
  do { let q = try #require(cut.clipOverlays.firstIndex { $0.clip == "Q" }), ok = cut.deleteClipOverlay(q); #expect(ok) }
  #expect(row("R") == 1)
  _ = try add(&cut, "S", 0, 1)
  #expect(row("R") == 1 && row("P") == 0 && row("S") == 1, "\(cut.clipOverlayRows)")
}
