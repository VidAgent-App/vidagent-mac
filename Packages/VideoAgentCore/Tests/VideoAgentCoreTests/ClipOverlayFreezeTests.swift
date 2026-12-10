// Freeze on a video overlay: a 3.0 s still at the playhead that keeps the overlay's Crop, Mask and Adjust (and where its
// Auto reframe and keyframes had it); with nothing later on its row the rest moves 3 s later on that row; with another
// overlay later on that row that one stays and the rest goes onto a new row below (the still too where it runs into it);
// at an edge no split; none on a photo; saved and read back.
import Testing
import Foundation
import CoreGraphics
@testable import VideoAgentCore

@Suite struct ClipOverlayFreezeTests {
  static let edit: [String: Any] = ["format": ["width": 1080, "height": 1920, "fps": 30], "pieces": [["clip": "A", "in": 0.0, "out": 4.0], ["clip": "B", "in": 0.0, "out": 4.0]]]
  static let whole = CGSize(width: 1920, height: 1080)
  static func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-6 }

  /// "V" on the lane from 1 s, footage 0 to 4, with a crop, a circle Mask and Adjust's brightness up.
  static func cut() throws -> (TimelineCut, Int) {
    var c = TimelineCut(edit: edit, sourceLength: ["A": 9, "B": 9, "V": 9, "W": 9])
    let made = c.addClipOverlay("V", length: 9, photo: false, aspect: 16.0 / 9, at: 1, part: 0...4)
    let i = try #require(made)
    c.setClipOverlayCrop(i, CGRect(x: 420, y: 0, width: 1080, height: 1080), whole: whole)
    c.setClipOverlayMask(i, EditDocument.ShapeMask(kind: "circle", w: 0.5, h: 0.5))
    c.setClipOverlayAdjust(i, "brightness", 0.4)
    return (c, i)
  }

  @Test func withNothingLaterOnItsRowTheRestMovesOnByTheStill() throws {
    var (c, i) = try Self.cut()
    let o = c.clipOverlays[i], length = c.videoLength
    let made = c.freezeClipOverlay(i, at: 2.5, still: "S", upright: Self.whole)
    let k = try #require(made)
    #expect(c.clipOverlays.count == 3)
    let still = c.clipOverlays[k]
    // the still: a 3 s photo of the frame at the playhead, in at the playhead
    #expect(still.photo && still.clip == "S" && still.a == 0 && still.b == 3 && Self.near(still.from, 2.5))
    #expect(still.frozen == EditDocument.Frozen(clip: "V", t: 1.5, still: "S"))
    // it keeps how the overlay looked: Crop, Mask, Adjust, its place
    #expect(still.crop == o.crop && still.mask == o.mask && still.adjust == o.adjust && still.x == o.x && still.y == o.y && still.size == o.size)
    #expect(still.speed == 1 && still.curve == nil && still.gainDb == nil && still.keyframes.isEmpty && still.reframe == nil)
    // the parts: before the playhead where it was, the rest 3 s later, on the same row
    let parts = c.clipOverlays.filter { !$0.photo }.sorted { $0.from < $1.from }
    #expect(parts.count == 2 && Self.near(parts[0].from, 1) && Self.near(parts[0].to, 2.5) && parts[0].a == 0 && Self.near(parts[0].b, 1.5))
    #expect(Self.near(parts[1].from, 5.5) && Self.near(parts[1].a, 1.5) && parts[1].b == 4 && Self.near(parts[1].to, 8))
    #expect(c.clipOverlayRows.allSatisfy { $0 == 0 }, "\(c.clipOverlayRows)")
    #expect(c.videoLength == length, "the video's length changed")
  }

  @Test func withAnotherLaterOnItsRowTheStillAndTheRestTakeANewRow() throws {
    var (c, i) = try Self.cut()
    let made = c.addClipOverlay("W", length: 9, photo: false, aspect: 16.0 / 9, at: 6, part: 0...1)
    let w = try #require(made)
    #expect(c.clipOverlayRows == [0, 0], "both on the first row to start with")
    let wFrom = c.clipOverlays[w].from
    let frozen = c.freezeClipOverlay(i, at: 2.5, still: "S", upright: Self.whole)
    let k = try #require(frozen)
    let rows = c.clipOverlayRows
    let byClip = { (clip: String, from: Double) in c.clipOverlays.indices.first { c.clipOverlays[$0].clip == clip && Self.near(c.clipOverlays[$0].from, from) } }
    let left = try #require(byClip("V", 1)), rest = try #require(byClip("V", 5.5)), other = try #require(byClip("W", wFrom))
    #expect(rows[left] == 0 && rows[other] == 0, "the part before the playhead and the other overlay stay on their row: \(rows)")
    // The rest, which runs into the other overlay, goes onto the row below, in front of it, and the still with it
    #expect(rows[rest] == 1 && rows[k] == 1, "the rest and the still go onto a new row below: \(rows)")
    #expect(rest > other, "the rest isn't in front of the other overlay")
    #expect(Self.near(c.clipOverlays[k].from, 2.5) && Self.near(c.clipOverlays[other].from, wFrom), "the other overlay moved")
  }

  @Test func atAnEdgeThereIsNoSplit() throws {
    var (c, i) = try Self.cut()
    let first = c.freezeClipOverlay(i, at: 1.02, still: "S", upright: Self.whole)
    let k = try #require(first)
    #expect(c.clipOverlays.count == 2 && Self.near(c.clipOverlays[k].from, 1) && c.clipOverlays[k].frozen?.t == 0)
    let v = try #require(c.clipOverlays.firstIndex { !$0.photo })
    #expect(Self.near(c.clipOverlays[v].from, 4) && c.clipOverlays[v].a == 0, "the whole overlay moves on by the still")
    var (d, j) = try Self.cut()
    let last = d.freezeClipOverlay(j, at: 4.97, still: "S", upright: Self.whole)
    let l = try #require(last)
    #expect(Self.near(d.clipOverlays[l].from, 5) && d.clipOverlays[l].frozen.map { $0.t > 3.99 } == true && Self.near(d.clipOverlays[j].from, 1))
    // off the overlay, or on a photo: nothing
    var (e, m) = try Self.cut()
    #expect(e.clipOverlayFreezeSpot(m, at: 6) == nil && e.clipOverlayFreezeSpot(m, at: 0.5) == nil)
    let photo = e.addClipOverlay("P", length: 3, photo: true, aspect: 1, at: 1)
    let p = try #require(photo)
    let none = e.freezeClipOverlay(p, at: 2, still: "S", upright: CGSize(width: 1000, height: 1000))
    #expect(none == nil && e.clipOverlayFreezeSpot(p, at: 2) == nil)
  }

  /// Where its Auto reframe had its box at that frame, and where its keyframes had it, become the still's own.
  @Test func itsReframeAndKeyframesAreHeldAtThatFrame() throws {
    var (c, i) = try Self.cut()
    let path = EditDocument.AutoReframe(path: [[0, 400, 540], [4, 1500, 540]])
    c.setClipOverlayReframe(i, path, aspect: 9.0 / 16, whole: Self.whole)
    let box = try #require(c.clipOverlays[i].crop(atSource: 2, whole: Self.whole))
    c.addClipOverlayKeyframe(i, at: 1)
    _ = c.placeClipOverlay(i, x: 0.3, y: 0.4, size: 0.5, rotate: 0, at: 1)
    c.addClipOverlayKeyframe(i, at: 4.9)
    _ = c.placeClipOverlay(i, x: 0.7, y: 0.6, size: 0.5, rotate: 0, at: 4.9)
    let place = try #require(c.clipOverlayPlace(i, at: 3))
    #expect(place.x > 0.35 && place.x < 0.65, "between its two keyframes: \(place)")
    let made = c.freezeClipOverlay(i, at: 3, still: "S", upright: Self.whole)
    let still = c.clipOverlays[try #require(made)]
    #expect(still.reframe == nil && still.crop.map { abs($0.x - box.minX) < 0.1 && abs($0.w - box.width) < 0.1 } == true, "\(String(describing: still.crop)) \(box)")
    #expect(abs(still.x - place.x) < 1e-6 && abs(still.y - place.y) < 1e-6 && still.keyframes.isEmpty)
  }

  /// At another speed its end isn't on a thousandth: frozen there, or split, the still never sits on top of it (which
  /// would push it onto another row), and Freeze is where Split can cut.
  @Test func atAnotherSpeedTheStillStaysOnItsRow() throws {
    var (c, i) = try Self.cut()
    do { let ok = c.setClipOverlaySpeed(i, 3); #expect(ok) }
    let end = c.clipOverlays[i].to
    #expect(abs(end * 1000 - (end * 1000).rounded()) > 1e-6, "its end should be off the thousandth: \(end)")
    var atEnd = c
    let madeEnd = atEnd.freezeClipOverlay(i, at: end - 0.05, still: "S", upright: Self.whole)
    let k = try #require(madeEnd)
    #expect(atEnd.clipOverlays[k].from >= end - 1e-9 && atEnd.clipOverlayRows.allSatisfy { $0 == 0 }, "\(atEnd.clipOverlayRows) \(atEnd.clipOverlays[k].from) \(end)")
    var split = c
    let madeSplit = split.freezeClipOverlay(i, at: 1.6, still: "S", upright: Self.whole)
    let m = try #require(madeSplit)
    #expect(split.clipOverlayRows.allSatisfy { $0 == 0 }, "\(split.clipOverlayRows)")
    let parts = split.clipOverlays.filter { !$0.photo }.sorted { $0.from < $1.from }
    #expect(parts[0].to <= split.clipOverlays[m].from + 1e-9 && split.clipOverlays[m].to <= parts[1].from + 1e-9)
    // along a curve, the same
    var (d, j) = try Self.cut()
    do { let ok = d.setClipOverlayCurve(j, "montage"); #expect(ok) }
    let madeCurve = d.freezeClipOverlay(j, at: d.clipOverlays[j].from + d.clipOverlays[j].length / 2, still: "S", upright: Self.whole)
    let n = try #require(madeCurve)
    #expect(d.clipOverlayRows.allSatisfy { $0 == 0 }, "\(d.clipOverlayRows)")
    let curved = d.clipOverlays.filter { !$0.photo }.sorted { $0.from < $1.from }
    #expect(curved[0].to <= d.clipOverlays[n].from + 1e-9 && d.clipOverlays[n].to <= curved[1].from + 1e-9, "\(curved.map(\.from)) \(d.clipOverlays[n].from)")
    // near its end, Freeze splits it only where Split can (a half too short for Split: no split, or no Freeze)
    for t in stride(from: end - 0.13, through: end - 0.09, by: 0.0003) {
      var trial = c
      let can = trial.splitClipOverlay(i, at: TimelineCut.round(t)) != nil
      if c.clipOverlayFreezeSpot(i, at: t)?.splits == true { #expect(can, "Freeze says it splits at \(t), Split can't") }
    }
  }

  /// Video quality: what works on one picture stays on the still (Enhance quality, Super resolution), as a main-track
  /// clip's still keeps it; Stabilize and Remove flickers work across frames and go.
  @Test func videoQualityWorksOnOnePictureStaysOnStill() throws {
    var (d, j) = try Self.cut()
    var q = EditDocument.Quality(); q.enhance = 1; q.superRes = 2; q.stabilize = 2; q.deflicker = 1
    d.setClipOverlayQuality(j, q)
    let stillMade = d.freezeClipOverlay(j, at: 2.5, still: "S", upright: Self.whole)
    let s = try #require(stillMade)
    var kept = EditDocument.Quality(); kept.enhance = 1; kept.superRes = 2
    #expect(d.clipOverlays[s].photo && d.clipOverlays[s].quality == kept, "\(String(describing: d.clipOverlays[s].quality))")
    // only Stabilize: the still has none
    var (g, gi) = try Self.cut()
    var steady = EditDocument.Quality(); steady.stabilize = 2
    g.setClipOverlayQuality(gi, steady)
    let gMade = g.freezeClipOverlay(gi, at: 2.5, still: "S", upright: Self.whole)
    let gs = try #require(gMade)
    #expect(g.clipOverlays[gs].quality == nil)
  }

  @Test func savedAndReadBack() throws {
    var (c, i) = try Self.cut()
    let made = c.freezeClipOverlay(i, at: 2.5, still: "S", upright: Self.whole)
    let k = try #require(made)
    let saved = c.apply(to: Self.edit)
    let list = try #require(saved["clipOverlays"] as? [[String: Any]])
    #expect(list.count == 3)
    let s = list[k]
    #expect(s["clip"] as? String == "S" && s["out"] as? Double == 3 && (s["frozen"] as? [String: Any])?["clip"] as? String == "V" && s["speed"] == nil && s["crop"] != nil)
    let back = TimelineCut(edit: saved, photos: ["S"], sourceLength: ["V": 9])
    #expect(back.clipOverlays.map { $0.clip } == c.clipOverlays.map { $0.clip } && back.clipOverlays[k].photo && back.clipOverlays[k].frozen == c.clipOverlays[k].frozen)
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: saved))
    #expect(doc.clipOverlays[k].frozenStill?.clip == "V")
  }
}
