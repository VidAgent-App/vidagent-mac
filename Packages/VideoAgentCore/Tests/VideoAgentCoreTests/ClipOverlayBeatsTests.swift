// Beats on a video overlay: a clip's marks on the overlay's footage, kept in the edit and read back the same; shown where
// their moments play at any speed; kept through a move, both trims (and back out), a split, a duplicate and the way down
// to the main track and back up; dropped by Replace; none on a photo; Auto-generate from the sound on the lane and from
// its own; the marks as snap points; and the render's key ignoring them.
import Testing
import Foundation
import CoreGraphics
@testable import VideoAgentCore

@Suite struct ClipOverlayBeatsTests {
  /// An 8 s video (two clips of 4 s).
  static let edit: [String: Any] = [
    "format": ["width": 1080, "height": 1920, "fps": 30],
    "pieces": [["clip": "A", "in": 0.0, "out": 4.0], ["clip": "B", "in": 0.0, "out": 4.0]],
  ]
  static let lengths = ["A": 9.0, "B": 9.0, "V": 12.0, "W": 12.0]
  static func near(_ a: [Double], _ b: [Double], _ e: Double = 1e-3) -> Bool { a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) <= e } }

  /// The video with "V" on the overlay lane from 1 s to 5 s, playing its footage from 2 s to 6 s (footage second s shows
  /// at s - 1).
  static func cut() throws -> (TimelineCut, Int) {
    var c = TimelineCut(edit: edit, sourceLength: lengths)
    let made = c.addClipOverlay("V", length: 12, photo: false, aspect: 9.0 / 16, at: 1, part: 2...6)
    let i = try #require(made)
    #expect(c.clipOverlays[i].a == 2 && c.clipOverlays[i].b == 6 && c.clipOverlays[i].from == 1)
    return (c, i)
  }
  static func saved(_ c: TimelineCut) -> [[String: Any]] { (c.apply(to: edit)["clipOverlays"] as? [[String: Any]]) ?? [] }
  static func reopened(_ c: TimelineCut) -> TimelineCut { TimelineCut(edit: c.apply(to: edit), sourceLength: lengths) }

  @Test func addAndDeleteAtATime() throws {
    var (c, i) = try Self.cut()
    #expect(c.clipOverlayTakesBeats(i))
    do { let ok = c.addClipOverlayBeat(i, at: 1.5); #expect(ok) }
    do { let ok = c.addClipOverlayBeat(i, at: 3.0); #expect(ok) }
    do { let ok = c.addClipOverlayBeat(i, at: 3.0); #expect(!ok, "one there already") }
    do { let ok = c.addClipOverlayBeat(i, at: 0.5); #expect(!ok, "before the overlay") }
    do { let ok = c.addClipOverlayBeat(i, at: 5.5); #expect(!ok, "after the overlay") }
    #expect(c.clipOverlayBeatFootage(i) == [2.5, 4.0], "seconds of the overlay's own footage")
    #expect(Self.near(c.clipOverlayBeatTimes(i), [1.5, 3.0]))
    let s = try #require(c.clipOverlayBeat(near: 3.004, in: i, within: 0.01))
    #expect(s == 4.0)
    #expect(c.clipOverlayBeat(near: 3.2, in: i, within: 0.01) == nil)
    do { let ok = c.deleteClipOverlayBeat(i, footage: s); #expect(ok) }
    #expect(c.clipOverlayBeatFootage(i) == [2.5])
    do { let ok = c.deleteClipOverlayBeat(i, footage: 2.5); #expect(ok) }
    #expect(c.clipOverlays[i].beatMarks == nil, "nothing left: none, as an old edit")
    do { let ok = c.deleteClipOverlayBeat(i, footage: 2.5); #expect(!ok) }
    // the clips' own marks are another thing: none was touched
    #expect(c.pieces.allSatisfy { $0.beatMarks == nil })
  }

  @Test func savedReadBackAndByTheRendersDocument() throws {
    var (c, i) = try Self.cut()
    do { let ok = c.addClipOverlayBeat(i, at: 2); #expect(ok) }
    do { let ok = c.setAutoClipOverlayBeats(i, [2.5, 4.5, 9.0], level: 0.5); #expect(ok) }
    let list = Self.saved(c)
    let marks = try #require(list[i]["beatMarks"] as? [String: Any])
    #expect(marks["marks"] as? [Double] == [3.0] && marks["auto"] as? [Double] == [2.5, 4.5] && marks["level"] as? Double == 0.5,
            "found beats only on the footage it plays: \(marks)")
    let back = Self.reopened(c)
    #expect(back.clipOverlays[i].beatMarks == c.clipOverlays[i].beatMarks)
    #expect(Self.near(back.clipOverlayBeatTimes(i), [1.5, 2.0, 3.5]))
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: c.apply(to: Self.edit)))
    #expect(doc.clipOverlays[i].beatMarks == c.clipOverlays[i].beatMarks)
    #expect(c.clipOverlay(i)?.beatMarks == c.clipOverlays[i].beatMarks)
    // something that isn't marks reads as none, and the overlay is still read
    var items = list; items[i]["beatMarks"] = "lots"
    var wrong = c.apply(to: Self.edit); wrong["clipOverlays"] = items
    let read = TimelineCut(edit: wrong, sourceLength: Self.lengths)
    #expect(read.clipOverlays.count == 1 && read.clipOverlays[i].beatMarks == nil)
    let wrongDoc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: wrong))
    #expect(wrongDoc.clipOverlays.count == 1 && wrongDoc.clipOverlays[i].beatMarks == nil)
    // Auto-generate off: the found ones go, the one added by hand stays
    do { let ok = c.setAutoClipOverlayBeats(i, nil); #expect(ok) }
    #expect(c.clipOverlays[i].beatMarks == BeatMarks(marks: [3.0]))
  }

  @Test func aPhotoHasNone() throws {
    var c = TimelineCut(edit: Self.edit, sourceLength: Self.lengths)
    let made = c.addClipOverlay("P", length: 3, photo: true, aspect: 1, at: 1)
    let i = try #require(made)
    #expect(!c.clipOverlayTakesBeats(i))
    do { let ok = c.addClipOverlayBeat(i, at: 2); #expect(!ok) }
    do { let ok = c.setAutoClipOverlayBeats(i, [1, 2], level: 1); #expect(!ok) }
    #expect(c.clipOverlayBeatTimes(i).isEmpty && c.clipOverlayBeatsListen(i) == nil)
    // one written on a photo by hand isn't read, and isn't written back
    var items = Self.saved(c); items[i]["beatMarks"] = ["marks": [1.0]]
    var e = c.apply(to: Self.edit); e["clipOverlays"] = items
    let read = TimelineCut(edit: e, photos: ["P"], sourceLength: Self.lengths)
    #expect(read.clipOverlays[i].photo && read.clipOverlays[i].beatMarks == nil)
  }

  /// At another speed, and along a curve, each mark shows where its moment of the footage plays.
  @Test func theyShowWhereTheirMomentsPlay() throws {
    var (c, i) = try Self.cut()
    do { let ok = c.addClipOverlayBeat(i, at: 2); #expect(ok) }       // footage 3
    do { let ok = c.addClipOverlayBeat(i, at: 4); #expect(ok) }       // footage 5
    do { let ok = c.setClipOverlaySpeed(i, 2); #expect(ok) }
    #expect(c.clipOverlays[i].beatMarks?.all == [3, 5], "its speed doesn't move them on the footage")
    #expect(Self.near(c.clipOverlayBeatTimes(i), [1.5, 2.5]))
    // a mark added at 2x lands on the footage showing then
    do { let ok = c.addClipOverlayBeat(i, at: 2); #expect(ok) }
    #expect(c.clipOverlayBeatFootage(i) == [3, 4, 5])
    // along a curve: where the curve plays each (its own map), in order, on the overlay
    do { let ok = c.setClipOverlayCurve(i, "montage"); #expect(ok) }
    let o = c.clipOverlays[i], times = c.clipOverlayBeatTimes(i)
    #expect(times.count == 3 && times == times.sorted() && times.allSatisfy { $0 >= o.from - 1e-9 && $0 <= o.to + 1e-9 })
    for (s, t) in zip(c.clipOverlayBeatFootage(i), times) { #expect(abs(o.source(at: t) - s) < 0.02, "footage \(s) shows at \(t), where \(o.source(at: t)) plays") }
  }

  @Test func keptThroughAMoveBothTrimsASplitAndADuplicate() throws {
    var (c, i) = try Self.cut()
    for t in [1.5, 3.0, 4.5] { let ok = c.addClipOverlayBeat(i, at: t); #expect(ok) }       // footage 2.5, 4, 5.5
    let all: [Double] = [2.5, 4, 5.5]
    // moved: with it
    do { let ok = c.moveClipOverlay(i, to: 2); #expect(ok) }
    #expect(Self.near(c.clipOverlayBeatTimes(i), [2.5, 4, 5.5]) && c.clipOverlays[i].beatMarks?.all == all)
    do { let ok = c.moveClipOverlay(i, to: 1); #expect(ok) }
    // its start trimmed past the first: hidden, kept; the others hold still
    do { let ok = c.trimClipOverlayStart(i, to: 2); #expect(ok) }
    #expect(Self.near(c.clipOverlayBeatTimes(i), [3.0, 4.5]) && c.clipOverlays[i].beatMarks?.all == all)
    #expect(Self.near(c.clipOverlayBeatTimesBeyond(i), [1.5, 3.0, 4.5]), "the hidden one where a trim back out would show it")
    do { let ok = c.trimClipOverlayStart(i, to: 1); #expect(ok) }
    #expect(Self.near(c.clipOverlayBeatTimes(i), [1.5, 3.0, 4.5]), "trimmed back out, it's there again")
    // its end the same
    do { let ok = c.trimClipOverlayEnd(i, to: 4); #expect(ok) }
    #expect(Self.near(c.clipOverlayBeatTimes(i), [1.5, 3.0]) && c.clipOverlays[i].beatMarks?.all == all)
    do { let ok = c.trimClipOverlayEnd(i, to: 5); #expect(ok) }
    #expect(Self.near(c.clipOverlayBeatTimes(i), [1.5, 3.0, 4.5]))
    // split: each half keeps them all and shows the ones on its part
    let rightMade = c.splitClipOverlay(i, at: 3.5)
    let right = try #require(rightMade)
    #expect(c.clipOverlays[i].beatMarks?.all == all && c.clipOverlays[right].beatMarks?.all == all)
    #expect(Self.near(c.clipOverlayBeatTimes(i), [1.5, 3.0]) && Self.near(c.clipOverlayBeatTimes(right), [4.5]))
    // duplicate: the copy has them, on its own place on the lane
    let copyMade = c.duplicateClipOverlay(i)
    let copy = try #require(copyMade)
    #expect(c.clipOverlays[copy].beatMarks?.all == all)
    let shift = c.clipOverlays[copy].from - c.clipOverlays[i].from
    #expect(Self.near(c.clipOverlayBeatTimes(copy), [1.5 + shift, 3.0 + shift]))
    // saved and reopened, every overlay's are as they were
    let back = Self.reopened(c)
    #expect(back.clipOverlays.map(\.beatMarks) == c.clipOverlays.map(\.beatMarks))
  }

  @Test func replaceDropsThemAsAClipsDoes() throws {
    var (c, i) = try Self.cut()
    do { let ok = c.addClipOverlayBeat(i, at: 2); #expect(ok) }
    let replaced = c.replaceClipOverlay(i, with: "W", length: 12, photo: false, aspect: 9.0 / 16, was: 9.0 / 16)
    #expect(replaced && c.clipOverlays[i].clip == "W" && c.clipOverlays[i].beatMarks == nil, "they were on the old footage's moments")
    #expect(Self.saved(c)[i]["beatMarks"] == nil)
  }

  /// Maintrack and Overlay carry the marks: the same moments of the same footage, down on the main track and back up.
  @Test func theyGoDownAndUpWithTheClip() throws {
    #expect({ if case .carried = TimelineCut.overlayFields["beatMarks"] { true } else { false } }())
    #expect({ if case .carried = TimelineCut.mainTrackFields["beatMarks"] { true } else { false } }())
    var (c, i) = try Self.cut()
    for t in [1.5, 3.0] { let ok = c.addClipOverlayBeat(i, at: t); #expect(ok) }             // footage 2.5, 4
    let upright = CGSize(width: 1080, height: 1920)
    let downMade = c.moveOverlayToMainTrack(i, upright: upright)
    let down = try #require(downMade)
    #expect(c.clipOverlays.isEmpty && c.pieces[down].clip == "V" && c.pieces[down].beatMarks?.all == [2.5, 4])
    #expect(Self.near(c.beatTimes(down), [c.starts[down] + 0.5, c.starts[down] + 2]))
    let upMade = c.movePieceToOverlay(down, upright: upright)
    let up = try #require(upMade)
    #expect(c.clipOverlays[up].beatMarks?.all == [2.5, 4])
    #expect(Self.near(c.clipOverlayBeatTimes(up), [c.clipOverlays[up].from + 0.5, c.clipOverlays[up].from + 2]))
  }

  /// A reversed clip lifted onto the lane plays backwards there too (Reverse on an overlay): its marks are still on the
  /// same moments of its footage, shown where it plays them.
  @Test func aReversedClipsMarksGoUpOnTheirFootage() throws {
    var c = TimelineCut(edit: Self.edit, sourceLength: Self.lengths)
    do { let ok = c.addBeat(1, at: 5); #expect(ok) }                 // clip B, a second in: footage 1
    do { let ok = c.reverse(1); #expect(ok) }
    #expect(Self.near(c.beatTimes(1), [7]), "reversed, footage 1 plays a second before its end")
    let upMade = c.movePieceToOverlay(1, upright: CGSize(width: 1080, height: 1920))
    let up = try #require(upMade)
    #expect(c.clipOverlays[up].beatMarks?.all == [1])
    #expect(c.clipOverlays[up].reversed)
    #expect(Self.near(c.clipOverlayBeatTimes(up), [c.clipOverlays[up].from + 3]), "backwards up here: footage 1 a second before its end")
  }

  /// An overlay read from a saved edit: its last mark deleted, and Replace, both take the field off the saved overlay
  /// (it's written from what was read, so a field left alone would stay).
  @Test func theSavedFieldGoesWithTheLastMark() throws {
    var (c, i) = try Self.cut()
    do { let ok = c.addClipOverlayBeat(i, at: 2); #expect(ok) }
    let e = c.apply(to: Self.edit)
    var read = TimelineCut(edit: e, sourceLength: Self.lengths)
    #expect(read.clipOverlays[i].beatMarks?.all == [3])
    do { let ok = read.deleteClipOverlayBeat(i, footage: 3); #expect(ok) }
    #expect((read.apply(to: e)["clipOverlays"] as? [[String: Any]])?[i]["beatMarks"] == nil, "the last mark deleted, the field stayed in the saved edit")
    var again = TimelineCut(edit: e, sourceLength: Self.lengths)
    let replaced = again.replaceClipOverlay(i, with: "W", length: 12, photo: false, aspect: 9.0 / 16, was: 9.0 / 16)
    #expect(replaced && (again.apply(to: e)["clipOverlays"] as? [[String: Any]])?[i]["beatMarks"] == nil, "replaced, the old footage's marks stayed in the saved edit")
    var photo = TimelineCut(edit: e, sourceLength: Self.lengths)
    let toPhoto = photo.replaceClipOverlay(i, with: "P", length: 3, photo: true, aspect: 1, was: 9.0 / 16)
    #expect(toPhoto && (photo.apply(to: e)["clipOverlays"] as? [[String: Any]])?[i]["beatMarks"] == nil)
  }

  /// An overlay's edges are kept to the thousandth of a second and a mark to a tenth of that: an edge trimmed onto its own
  /// mark (it catches on it) can land a hair past it, and the mark stays on the overlay, at its edge. Along a curve too,
  /// where a hidden mark is where a trim back out would show it.
  @Test func aMarkAtItsVeryEdgeStaysOnIt() throws {
    var (c, i) = try Self.cut()
    c.clipOverlays[i].beatMarks = BeatMarks(marks: [2.9996, 4.0004])          // (shown at 1.9996 and 3.0004)
    #expect(Self.near(c.clipOverlayBeatTimesBeyond(i), [1.9996, 3.0004], 1e-6))
    // its start trimmed onto the first: the edge is kept at 2.000, footage 3.000, a hair past the mark
    do { let ok = c.trimClipOverlayStart(i, to: 1.9996); #expect(ok) }
    #expect(c.clipOverlays[i].from == 2 && c.clipOverlays[i].a == 3)
    #expect(c.clipOverlayBeatFootage(i) == [2.9996, 4.0004] && Self.near(c.clipOverlayBeatTimes(i), [2.0, 3.0004], 1e-6), "the mark its start caught on is gone: \(c.clipOverlayBeatTimes(i))")
    // its end onto the second the same
    do { let ok = c.trimClipOverlayEnd(i, to: 3.0004); #expect(ok) }
    #expect(c.clipOverlays[i].to == 3 && Self.near(c.clipOverlayBeatTimes(i), [2.0, 3.0], 1e-6), "the mark its end caught on is gone: \(c.clipOverlayBeatTimes(i))")
    // further in, they're hidden (and kept)
    do { let ok = c.trimClipOverlayStart(i, to: 2.2); #expect(ok) }
    #expect(Self.near(c.clipOverlayBeatTimes(i), [3.0], 1e-6) && c.clipOverlays[i].beatMarks?.all.count == 2)
    // at 4x a thousandth of a second on the timeline is four of the footage's
    var (f, k) = try Self.cut()
    do { let ok = f.setClipOverlaySpeed(k, 4); #expect(ok) }
    f.clipOverlays[k].beatMarks = BeatMarks(marks: [f.clipOverlays[k].a - 0.0019, f.clipOverlays[k].a - 0.01])
    #expect(f.clipOverlayBeatFootage(k).count == 1, "half a thousandth on the timeline at its speed, no more: \(f.clipOverlayBeatFootage(k))")
    // along a curve: a trim hides the marks before its new start, and each is still where a trim back out shows it
    var (v, m) = try Self.cut()
    for t in [1.5, 3.0, 4.5] { let ok = v.addClipOverlayBeat(m, at: t); #expect(ok) }
    do { let ok = v.setClipOverlayCurve(m, "montage"); #expect(ok) }
    let whole = v.clipOverlayBeatTimes(m)
    #expect(whole.count == 3)
    do { let ok = v.trimClipOverlayStart(m, to: (whole[0] + whole[1]) / 2); #expect(ok) }
    #expect(v.clipOverlayBeatTimes(m).count == 2 && Self.near(v.clipOverlayBeatTimes(m), Array(whole.dropFirst()), 0.002), "the marks left moved under a trim: \(v.clipOverlayBeatTimes(m)) \(whole)")
    let beyond = v.clipOverlayBeatTimesBeyond(m)
    #expect(beyond.count == 3 && beyond[0] < v.clipOverlays[m].from && Self.near(Array(beyond.dropFirst()), Array(whole.dropFirst()), 0.002), "\(beyond)")
  }

  /// Auto-generate: the lane sound under most of the overlay is what it listens to; its beats land on the footage showing
  /// when each plays; with no sound, no beat, or none on the overlay it says which, as a clip's.
  @Test func autoGenerate() throws {
    var e = Self.edit
    e["audio"] = ["tracks": [["clip": "song", "srcIn": 0.0, "from": 0.0, "to": 8.0, "gainDb": -6.0, "title": "Song"]]]
    var c = TimelineCut(edit: e, sourceLength: Self.lengths.merging(["song": 20]) { a, _ in a })
    let made = c.addClipOverlay("V", length: 12, photo: false, aspect: 9.0 / 16, at: 1, part: 2...6)
    let i = try #require(made)
    #expect(c.laneSoundUnderClipOverlay(i) == "song")
    // a beat every half second from the timeline's start, the bar's first at 0
    let song = Velocity.Placed(beats: stride(from: 0.0, to: 8.0, by: 0.5).map { $0 }, downbeat: 0, musicStarts: 0, interval: 0.5)
    guard case .found(let every) = c.autoClipOverlayBeats(i, parts: [song], ownSound: false, audible: true, level: 1) else { Issue.record("no beats found"); return }
    // (on the footage: timeline t is footage t + 1; a beat within a tenth of a second of either end is left out, as a clip's)
    #expect(every == Array(stride(from: 2.5, through: 5.5, by: 0.5)), "\(every)")
    guard case .found(let fourth) = c.autoClipOverlayBeats(i, parts: [song], ownSound: false, audible: true, level: 0.25) else { Issue.record("no beats at stop 2"); return }
    #expect(fourth == [3.0, 5.0], "stop 2: the bar's first beats (timeline 2 and 4): \(fourth)")
    guard case .found(let light) = c.autoClipOverlayBeats(i, parts: [song], ownSound: false, audible: true, level: 0) else { Issue.record("no beats at Light"); return }
    #expect(light == [5.0], "Light: every other bar's first beat (timeline 4): \(light)")
    #expect(c.autoClipOverlayBeats(i, parts: [song], ownSound: false, audible: false, level: 1) == .noSound)
    #expect(c.autoClipOverlayBeats(i, parts: [Velocity.Placed(beats: [], downbeat: 0, musicStarts: 0, interval: 0.5)], ownSound: false, audible: true, level: 1) == .noBeats)
    #expect(c.autoClipOverlayBeats(i, parts: [Velocity.Placed(beats: [6.5, 7], downbeat: 6.5, musicStarts: 6.5, interval: 0.5)], ownSound: false, audible: true, level: 1) == .noneOnClip)
    // its own sound: the file's beats are footage moments already
    let own = Velocity.Placed(beats: [1.0, 3.0, 5.0, 7.0], downbeat: 1, musicStarts: 0, interval: 2)
    guard case .found(let mine) = c.autoClipOverlayBeats(i, parts: [own], ownSound: true, audible: true, level: 1) else { Issue.record("none from its own sound"); return }
    #expect(mine == [3.0, 5.0], "\(mine)")
    // put on it: the hand-made one stays, a found one on it is that mark already
    do { let ok = c.addClipOverlayBeat(i, at: 2); #expect(ok) }                           // footage 3
    do { let ok = c.setAutoClipOverlayBeats(i, every, level: 1); #expect(ok) }
    #expect(c.clipOverlays[i].beatMarks?.marks == [3.0] && c.clipOverlays[i].beatMarks?.auto?.contains(3.0) == false)
    #expect(c.clipOverlayBeatFootage(i) == every)
    // what it listened to: the same until the overlay or the sound under it changes (its own marks aside)
    let listened = c.clipOverlayBeatsListen(i)
    #expect(listened != nil)
    do { let ok = c.addClipOverlayBeat(i, at: 2.25); #expect(ok) }
    #expect(c.clipOverlayBeatsListen(i) == listened, "a mark added while it listens is fine")
    do { let ok = c.moveClipOverlay(i, to: 1.5); #expect(ok) }
    #expect(c.clipOverlayBeatsListen(i) != listened, "moved: the beats found would land elsewhere")
  }

  /// A dragged edge catches on an overlay's marks (not on the dragged overlay's own, which move with it), and the cache
  /// works them out once until the overlay changes.
  @Test func snapPointsAndTheCache() throws {
    var (c, i) = try Self.cut()
    #expect(!c.snapPoints().contains(2.5))
    do { let ok = c.addClipOverlayBeat(i, at: 2.5); #expect(ok) }
    #expect(c.snapPoints().contains { abs($0 - 2.5) < 1e-6 })
    #expect(!c.snapPoints(exceptOverlay: i).contains { abs($0 - 2.5) < 1e-6 })
    #expect(Self.near(c.clipOverlayBeatTimes(), [2.5]) && c.clipOverlayBeatTimes(except: i).isEmpty)
    // a main-track clip's end trimmed: only the overlays that start before it hold still (this one starts at 1 s)
    #expect(Self.near(c.clipOverlayBeatTimes(startingBefore: 4), [2.5]) && c.clipOverlayBeatTimes(startingBefore: 1).isEmpty)
    let cache = BeatTimesCache()
    #expect(Self.near(cache.marks(c, overlay: i).times, [2.5]) && cache.marks(c, overlay: i).footage == [3.5])
    #expect(cache.computed == 1, "asked twice, worked out once")
    #expect(cache.beat(c, near: 2.52, overlay: i, within: 0.05) == 3.5 && cache.beat(c, near: 3, overlay: i, within: 0.05) == nil)
    do { let ok = c.moveClipOverlay(i, to: 2); #expect(ok) }
    #expect(Self.near(cache.marks(c, overlay: i).times, [3.5]) && cache.computed == 2)
    do { let ok = c.addClipOverlayBeat(i, at: 4); #expect(ok) }
    #expect(cache.marks(c, overlay: i).times.count == 2 && cache.computed == 3)
    #expect(cache.marks(c, overlay: 7).times.isEmpty)
  }

  /// Nothing draws or plays them: the render's document draws the same overlay, and a chunk's key is the same with them.
  @Test func theRenderIgnoresThem() throws {
    var (c, i) = try Self.cut()
    let before = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: c.apply(to: Self.edit)))
    for t in [1.5, 3.0] { let ok = c.addClipOverlayBeat(i, at: t); #expect(ok) }
    let after = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: c.apply(to: Self.edit)))
    var bare = after.clipOverlays[i]; bare.beatMarks = nil
    #expect(bare == before.clipOverlays[i], "only the marks differ")
    let media: [String: URL] = [:]
    for frame in [0, 45, 100] {
      #expect(ChunkedRender.descriptor(after, renderer: Renderer(after, media: media), frame: frame, graphicsKey: "")
              == ChunkedRender.descriptor(before, renderer: Renderer(before, media: media), frame: frame, graphicsKey: ""), "the chunk's key changed with the marks at frame \(frame)")
    }
  }
}
