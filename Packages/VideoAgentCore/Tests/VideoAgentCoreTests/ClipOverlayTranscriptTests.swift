// Transcript on a video overlay: the overlay's own words where it plays them (through its speed); none on a photo, a
// muted or a reversed one; and Remove splitting the overlay at the removed words and closing the gap on its own row
// only (in the middle, at its start, at its end, a run of words, at another speed and along a curve, reversed), its
// keyframes, mask, crop, beats and effects on it alone going with the parts; saved and read back.
import Testing
import Foundation
import CoreGraphics
@testable import VideoAgentCore

@Suite struct ClipOverlayTranscriptTests {
  static let edit: [String: Any] = ["format": ["width": 1080, "height": 1920, "fps": 30], "pieces": [["clip": "A", "in": 0.0, "out": 4.0], ["clip": "B", "in": 0.0, "out": 4.0]]]
  static let words: [String: [Word]] = [
    "V": [Word(w: "I'm", a: 0.05, b: 0.3), Word(w: "about", a: 0.45, b: 0.7), Word(w: "to", a: 0.72, b: 0.8), Word(w: "check", a: 0.82, b: 1.0),
          Word(w: "out", a: 1.02, b: 1.2), Word(w: "Lisbon.", a: 1.25, b: 1.75), Word(w: "And", a: 2.2, b: 2.4), Word(w: "there's", a: 2.45, b: 2.8),
          Word(w: "one", a: 2.85, b: 3.0), Word(w: "app", a: 3.05, b: 3.3), Word(w: "you", a: 3.4, b: 3.6), Word(w: "need", a: 3.65, b: 4.0),
          Word(w: "it", a: 4.05, b: 4.3)],
    "A": [Word(w: "Main", a: 0.5, b: 1.0), Word(w: "track", a: 1.2, b: 1.8)],
  ]
  static func near(_ a: Double, _ b: Double, _ tol: Double = 1e-6) -> Bool { abs(a - b) < tol }

  /// "V" on the lane from 1 s, footage 0 to `upTo`.
  static func cut(upTo: Double = 4.5) throws -> (TimelineCut, Int) {
    var c = TimelineCut(edit: edit, sourceLength: ["A": 9, "B": 9, "V": 9, "W": 9, "X": 9])
    let made = c.addClipOverlay("V", length: 9, photo: false, aspect: 9.0 / 16, at: 1, part: 0...upTo)
    return (c, try #require(made))
  }
  static func list(_ c: TimelineCut, _ i: Int) -> [TranscriptItem] { c.clipOverlayTranscript(i, words: words, dips: [:]) }
  static func spans(_ c: TimelineCut, _ i: Int, _ picked: [String]) throws -> [FootageSpan] {
    let items = list(c, i)
    return try picked.map { w in try #require(items.first { $0.text == w }, "no \(w) in \(items.map(\.text))").span }
  }
  static func remove(_ c: inout TimelineCut, _ i: Int, _ picked: [String]) throws -> Double {
    let s = try spans(c, i, picked)
    return c.cutClipOverlayWords(i, s, words: words)
  }
  static func parts(_ c: TimelineCut, _ clip: String = "V") -> [TimelineCut.ClipOverlayItem] { c.clipOverlays.filter { $0.clip == clip }.sorted { $0.from < $1.from } }

  @Test func itListsTheOverlaysOwnWordsWhereItPlaysThem() throws {
    var (c, i) = try Self.cut()
    let items = Self.list(c, i)
    #expect(items.filter { !$0.isPause }.map(\.text) == Self.words["V"]!.map(\.w), "\(items.map(\.text))")
    let lisbon = try #require(items.first { $0.text == "Lisbon." })
    #expect(Self.near(lisbon.start, 2.25) && Self.near(lisbon.end, 2.75), "Lisbon. at \(lisbon.start)–\(lisbon.end)")
    #expect(lisbon.span == FootageSpan(clip: "V", a: 1.22, b: 1.78))
    // (no quiet of half a second or more in it, the shortest the main track lists as a pause: 0.45 s between the sentences)
    #expect(!items.contains { $0.isPause }, "\(items.map { "\($0.text)@\($0.start)" })")
    // twice the speed: each word in half the time, from where it starts
    _ = c.setClipOverlaySpeed(i, 2)
    let fast = try #require(Self.list(c, i).first { $0.text == "Lisbon." })
    #expect(Self.near(fast.start, 1.625) && Self.near(fast.end, 1.875), "at 2x: \(fast.start)")
  }

  @Test func aPhotoAMutedOrAReversedOverlayListsNothing() throws {
    var (c, i) = try Self.cut()
    #expect(c.clipOverlayTakesTranscript(i) && !c.clipOverlayMuted(i))
    let made = c.addClipOverlay("P", length: 3, photo: true, aspect: 1, at: 6)
    let p = try #require(made)
    #expect(!c.clipOverlayTakesTranscript(p) && Self.list(c, p).isEmpty, "a photo has no Transcript")
    c.setClipOverlayVolume(i, 0)
    #expect(c.clipOverlayMuted(i) && Self.list(c, i).isEmpty, "muted: no words")
    c.setClipOverlayVolume(i, 0.005)                     // (-46 dB: too quiet for captions, so as muted here too)
    #expect(c.clipOverlayMuted(i) && Self.list(c, i).isEmpty)
    c.setClipOverlayVolume(i, 1)
    #expect(!c.clipOverlayMuted(i) && !Self.list(c, i).isEmpty)
    let reversed = c.reverseClipOverlay(i)
    #expect(reversed)
    #expect(Self.list(c, i).isEmpty, "reversed: its speech plays backwards, no words")
  }

  @Test func removingAWordInTheMiddleSplitsItAndClosesTheGapOnItsOwnRow() throws {
    var (c, i) = try Self.cut()
    c.clipOverlays[i].enter = EditDocument.ClipMotion(kind: "fade-in", dur: 0.5)
    c.clipOverlays[i].exit = EditDocument.ClipMotion(kind: "fade-out", dur: 0.5)
    let pieces = c.pieces, tag = c.clipOverlays[i].tag.value, length = c.videoLength
    let shorter = try Self.remove(&c, i, ["Lisbon."])
    #expect(Self.near(shorter, 0.56), "\(shorter)")
    let p = Self.parts(c)
    #expect(p.count == 2)
    #expect(Self.near(p[0].from, 1) && p[0].a == 0 && Self.near(p[0].b, 1.22) && Self.near(p[0].to, 2.22))
    #expect(Self.near(p[1].from, 2.22) && Self.near(p[1].a, 1.78) && p[1].b == 4.5 && Self.near(p[1].to, 4.94))
    #expect(p[0].tag.value == tag && p[1].tag.value != tag, "the first part keeps the overlay's name (it stays selected)")
    #expect(p[0].enter != nil && p[0].exit == nil && p[1].enter == nil && p[1].exit != nil, "In on the first part, Out on the last")
    #expect(c.clipOverlayRows == [0, 0])
    #expect(c.pieces == pieces && c.videoLength == length, "the main track moved")
    // its words again: Lisbon. gone, the rest whole, those after it earlier by what went
    let after = Self.list(c, c.clipOverlays.firstIndex { $0.tag.value == tag }!) + Self.list(c, c.clipOverlays.firstIndex { $0.tag.value != tag }!)
    #expect(!after.contains { $0.text == "Lisbon." })
    #expect(after.filter { !$0.isPause }.count == Self.words["V"]!.count - 1)
    let and = try #require(after.first { $0.text == "And" })
    #expect(Self.near(and.start, 2.22 + (2.2 - 1.78)), "And at \(and.start)")
  }

  @Test func removingARunOfWordsCutsThemAsOne() throws {
    var (c, i) = try Self.cut()
    _ = try Self.remove(&c, i, ["about", "to", "check"])
    let p = Self.parts(c)
    #expect(p.count == 2)
    // "about" from 0.42 (30 ms before it, after I'm's end) to "check"'s end and 20 ms on (out starts at 1.02)
    #expect(Self.near(p[0].b, 0.42) && Self.near(p[1].a, 1.02), "\(p.map { ($0.a, $0.b) })")
    #expect(Self.near(p[1].from, p[0].to, 0.001))
  }

  @Test func removingTheFirstWordLeavesOnePieceStartingWhereItDid() throws {
    var (c, i) = try Self.cut()
    _ = try Self.remove(&c, i, ["I'm"])
    let p = Self.parts(c)
    // (the 20 ms of quiet before it goes with it: no sliver is left)
    #expect(p.count == 1 && Self.near(p[0].from, 1) && Self.near(p[0].a, 0.33) && p[0].b == 4.5, "\(p.map { ($0.from, $0.a, $0.b) })")
  }

  @Test func removingTheLastWordShortensItAtItsEnd() throws {
    var (c, i) = try Self.cut(upTo: 4.4)
    _ = try Self.remove(&c, i, ["it"])
    let p = Self.parts(c)
    #expect(p.count == 1 && Self.near(p[0].from, 1) && p[0].a == 0 && Self.near(p[0].b, 4.02), "\(p.map { ($0.from, $0.a, $0.b) })")
  }

  @Test func atAnotherSpeedTheGapIsWhatTheWordPlayedFor() throws {
    var (c, i) = try Self.cut()
    _ = c.setClipOverlaySpeed(i, 2)
    let shorter = try Self.remove(&c, i, ["Lisbon."])
    #expect(Self.near(shorter, 0.28, 0.001), "\(shorter)")
    let p = Self.parts(c)
    #expect(p.count == 2 && p.allSatisfy { $0.speed == 2 } && Self.near(p[1].from, p[0].to, 0.001))
  }

  @Test func alongACurveEveryFrameLeftPlaysAsBefore() throws {
    var (c, i) = try Self.cut()
    let curved = c.setClipOverlayCurve(i, "montage")
    #expect(curved)
    let o = c.clipOverlays[i]
    let gone = o.timeline(of: 1.78) - o.timeline(of: 1.22)
    _ = try Self.remove(&c, i, ["Lisbon."])
    let p = Self.parts(c)
    #expect(p.count == 2 && p.allSatisfy { $0.curve != nil })
    #expect(Self.near(p[0].timeline(of: 0.9), o.timeline(of: 0.9), 0.002), "before the cut: as it was")
    #expect(Self.near(p[1].timeline(of: 3.2), o.timeline(of: 3.2) - gone, 0.003), "after it: earlier by what went")
    #expect(Self.near(p[0].length + p[1].length, o.length - gone, 0.003))
  }

  @Test func withAVelocityEffectItsBeatsStayOnTheirFootage() throws {
    var (c, i) = try Self.cut()
    let set = c.setClipOverlayVelocity(i, VelocityEffect(kind: "rainbow", beats: [0.1, 0.35, 0.6, 0.85]))
    #expect(set)
    let o = c.clipOverlays[i]
    let gone = o.timeline(of: 1.78) - o.timeline(of: 1.22)
    _ = try Self.remove(&c, i, ["Lisbon."])
    let p = Self.parts(c)
    #expect(p.count == 2 && p.allSatisfy { $0.velocity != nil && $0.curve != nil })
    #expect(Self.near(p[0].timeline(of: 0.9), o.timeline(of: 0.9), 0.003))
    #expect(Self.near(p[1].timeline(of: 3.2), o.timeline(of: 3.2) - gone, 0.004))
    #expect(Self.near(p[1].from, p[0].to, 0.001))
  }

  @Test func onAReversedOverlayThePartsPlayItsLaterFootageFirst() throws {
    var (c, i) = try Self.cut()
    let lisbon = try Self.spans(c, i, ["Lisbon."])
    let reversed = c.reverseClipOverlay(i)
    #expect(reversed)
    let shorter = c.cutClipOverlayWords(i, lisbon, words: Self.words)
    #expect(Self.near(shorter, 0.56))
    let p = Self.parts(c)
    #expect(p.count == 2 && p.allSatisfy(\.reversed))
    #expect(Self.near(p[0].from, 1) && Self.near(p[0].a, 1.78) && p[0].b == 4.5, "first: the end of its footage")
    #expect(Self.near(p[1].from, p[0].to, 0.001) && p[1].a == 0 && Self.near(p[1].b, 1.22), "then its start")
  }

  @Test func onlyItsOwnRowClosesUpAndOnlyAroundItself() throws {
    var (c, i) = try Self.cut()
    // one later on the same row, one on the row below
    let wMade = c.addClipOverlay("W", length: 9, photo: false, aspect: 1, at: 6, part: 0...1)
    let w = try #require(wMade)
    let xMade = c.addClipOverlay("X", length: 9, photo: false, aspect: 1, at: 2, part: 0...2)
    let x = try #require(xMade)
    #expect(c.clipOverlayRows[w] == 0 && c.clipOverlayRows[x] == 1 && c.clipOverlayRows[i] == 0)
    let wAt = c.clipOverlays[w].from, xAt = c.clipOverlays[x].from, pieces = c.pieces
    _ = try Self.remove(&c, i, ["Lisbon."])
    #expect(Self.parts(c).count == 2)
    #expect(Self.parts(c, "W").first?.from == wAt, "the later overlay on its row didn't stay")
    #expect(Self.parts(c, "X").first?.from == xAt, "the overlay on the row below moved")
    let rows = c.clipOverlayRows
    for (k, o) in c.clipOverlays.enumerated() { #expect(rows[k] == (o.clip == "X" ? 1 : 0), "\(o.clip) on row \(rows[k])") }
    #expect(c.pieces == pieces)
  }

  @Test func keyframesMaskCropAndBeatsGoWithTheParts() throws {
    var (c, i) = try Self.cut()
    c.clipOverlays[i].keyframes = [EditDocument.Keyframe(t: 0.5, x: -0.1), EditDocument.Keyframe(t: 4, x: 0.1)]
    c.setClipOverlayMask(i, EditDocument.ShapeMask(kind: "circle", w: 0.5, h: 0.5))
    c.setClipOverlayCrop(i, CGRect(x: 0, y: 0, width: 900, height: 1600), whole: CGSize(width: 1080, height: 1920))
    c.clipOverlays[i].beatMarks = BeatMarks(marks: [1.0, 3.0])
    let o = c.clipOverlays[i]
    _ = try Self.remove(&c, i, ["Lisbon."])
    let p = Self.parts(c)
    #expect(p.count == 2)
    #expect(p.allSatisfy { $0.mask == o.mask && $0.crop == o.crop && $0.beatMarks == o.beatMarks })
    // each part keeps the keyframes on its footage, with one at its new edge
    #expect(p[0].keyframes.map(\.t).contains(0.5) && p[0].keyframes.contains { Self.near($0.t, 1.22) }, "\(p[0].keyframes.map(\.t))")
    #expect(p[1].keyframes.map(\.t).contains(4) && p[1].keyframes.contains { Self.near($0.t, 1.78) }, "\(p[1].keyframes.map(\.t))")
  }

  @Test func savedAndReadBackAsTwoOverlays() throws {
    var (c, i) = try Self.cut()
    _ = try Self.remove(&c, i, ["Lisbon."])
    let written = c.apply(to: Self.edit)
    let back = TimelineCut(edit: written, sourceLength: ["A": 9, "B": 9, "V": 9])
    let p = Self.parts(back)
    #expect(p.count == 2 && Self.near(p[0].b, 1.22) && Self.near(p[1].a, 1.78) && Self.near(p[1].from, 2.22))
  }

  @Test func nothingOfItsClipPickedChangesNothing() throws {
    var (c, i) = try Self.cut()
    let before = c
    let other = c.cutClipOverlayWords(i, [FootageSpan(clip: "A", a: 0.5, b: 1.0)], words: Self.words)
    let none = c.cutClipOverlayWords(i, [], words: Self.words)
    #expect(other == 0 && none == 0)
    #expect(c == before)
    // a photo: nothing
    let pMade = c.addClipOverlay("P", length: 3, photo: true, aspect: 1, at: 6)
    let p = try #require(pMade)
    let onPhoto = c.cutClipOverlayFootage(p, [FootageSpan(clip: "P", a: 0.5, b: 1.0)])
    #expect(onPhoto == 0)
  }

  @Test func aSecondRemoveOnItsPartsClosesThemUpAsOne() throws {
    var (c, i) = try Self.cut()
    let tag = c.clipOverlays[i].tag.value
    _ = try Self.remove(&c, i, ["Lisbon."])
    let tags = c.clipOverlays.filter { $0.clip == "V" }.map(\.tag.value)
    #expect(tags.count == 2 && tags.contains(tag))
    // the list of both parts, as the panel shows it
    var cache = TranscriptCache()
    let both = cache.transcript(c, overlays: c.clipOverlays.indices.filter { tags.contains(c.clipOverlays[$0].tag.value) }, wordsRevision: 1) { (Self.words, [:]) }
    #expect(both.filter { !$0.isPause }.map(\.text) == Self.words["V"]!.map(\.w).filter { $0 != "Lisbon." }.map { $0 == "out" ? "out ." : $0 })
    // "I'm" in the first part: the first part shorter, the second straight after it
    let im = try #require(both.first { $0.text == "I'm" })
    let shorter = c.cutClipOverlayWords(tags: tags, [im.span], words: Self.words)
    #expect(Self.near(shorter, 0.33, 0.001), "\(shorter)")
    let p = Self.parts(c)
    #expect(p.count == 2 && Self.near(p[0].from, 1) && Self.near(p[0].a, 0.33) && Self.near(p[1].from, p[0].to, 0.001) && Self.near(p[1].a, 1.78))
    #expect(Self.near(p[1].to, 4.94 - 0.33, 0.002))
    // a part moved away by hand stays where it starts
    let k = try #require(c.clipOverlays.firstIndex { $0.tag.value == p[1].tag.value })
    let moved = c.moveClipOverlay(k, to: 6)
    #expect(moved)
    let one = try #require(Self.list(c, k).first { $0.text == "one" })
    _ = c.cutClipOverlayWords(tags: tags + [p[1].tag.value], [one.span], words: Self.words)
    #expect(Self.parts(c).first?.from == 1 && Self.parts(c).dropFirst().first.map { Self.near($0.from, 6) } == true, "\(Self.parts(c).map(\.from))")
  }

  @Test func theCacheKeepsAnOverlaysListUntilItChanges() throws {
    var (c, i) = try Self.cut()
    var cache = TranscriptCache()
    var asked = 0
    let words = { () -> (words: [String: [Word]], dips: [String: [Double]]) in asked += 1; return (Self.words, [:]) }
    let first = cache.transcript(c, overlays: [i], wordsRevision: 1, words: words)
    _ = cache.transcript(c, overlays: [i], wordsRevision: 1, words: words)
    #expect(asked == 1 && cache.derivations == 1 && !first.isEmpty)
    _ = try Self.remove(&c, i, ["Lisbon."])
    let after = cache.transcript(c, overlays: [i], wordsRevision: 1, words: words)
    #expect(asked == 2 && !after.contains { $0.text == "Lisbon." })
    _ = cache.transcript(c, overlays: [i], wordsRevision: 2, words: words)
    #expect(asked == 3, "new words make it again")
  }
}
