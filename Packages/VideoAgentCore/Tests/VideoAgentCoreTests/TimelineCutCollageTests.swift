// Collage from the media picker: each layout fills the frame with no gaps or overlaps; the picks become one clip on the
// main track and overlays from its start, each filling its cell, as long as the shortest video; nothing new is saved, the
// saved edit reads back the same; refused, nothing changed, when overlays would be too many.
import Testing
import Foundation
import CoreGraphics
@testable import VideoAgentCore

@Suite struct TimelineCutCollageTests {
  static let wide = CGSize(width: 1920, height: 1080)
  static let tall = CGSize(width: 1080, height: 1920)
  static let square = CGSize(width: 1000, height: 1000)

  /// A (4 s) and B (3 s) on a tall frame.
  static func cut() -> TimelineCut {
    let e: [String: Any] = ["format": ["width": 1080, "height": 1920, "fps": 30],
                            "pieces": [["clip": "A", "in": 0.0, "out": 4.0], ["clip": "B", "in": 0.0, "out": 3.0]]]
    return TimelineCut(edit: e, sourceLength: ["A": 9, "B": 9])
  }

  @Test func everyLayoutFillsTheFrame() {
    TimelineCut.clipOverlayVideosForTests = 6           // (written for six: every device takes six)
    #expect(CollageLayout.layouts(for: 1).isEmpty && CollageLayout.layouts(for: TimelineCut.collageMost + 1).isEmpty)
    for n in 2...TimelineCut.collageMost {
      let layouts = CollageLayout.layouts(for: n)
      #expect(!layouts.isEmpty, "none for \(n)")
      #expect(Set(layouts.map(\.id)).count == layouts.count, "two layouts for \(n) share a name")
      for l in layouts {
        #expect(l.cells.count == n, "\(l.id)")
        let area = l.cells.reduce(0) { $0 + $1.width * $1.height }
        #expect(abs(area - 1) < 1e-9, "\(l.id) covers \(area)")
        for c in l.cells { #expect(c.minX >= -1e-9 && c.minY >= -1e-9 && c.maxX <= 1 + 1e-9 && c.maxY <= 1 + 1e-9, "\(l.id) \(c)") }
        for (a, x) in l.cells.enumerated() { for b in l.cells.dropFirst(a + 1) { #expect(x.intersection(b).width * x.intersection(b).height < 1e-9, "\(l.id) overlaps") } }
      }
    }
    // a row of one over a row of two
    #expect(CollageLayout.rows([1, 2]).cells == [CGRect(x: 0, y: 0, width: 1, height: 0.5), CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5), CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)])
  }

  /// Three picks, stacked: the first a clip at the cut, its box the top third; the others overlays from its start in the
  /// middle and bottom thirds, each showing the middle of its picture at its cell's shape; all as long as the shortest
  /// video (the part kept with Trim); the clips after it move along.
  @Test func picksBecomeAClipAndOverlaysInTheirCells() throws {
    TimelineCut.clipOverlayVideosForTests = 6           // (written for six: every device takes six)
    var c = Self.cut()
    let picks = [TimelineCut.CollagePick(clip: "V1", photo: false, length: 6, upright: Self.wide),
                 TimelineCut.CollagePick(clip: "P", photo: true, length: 0, upright: Self.square),
                 TimelineCut.CollagePick(clip: "V2", photo: false, length: 8, part: 1...3.5, upright: Self.tall)]
    let layout = CollageLayout.rows([1, 1, 1])
    let placed = c.addCollage(picks, layout: layout, at: 1, photoLength: 3)
    let i = try #require(placed)
    #expect(i == 1 && c.pieces.count == 3 && c.pieces[2].clip == "B")
    let p = c.pieces[1]
    #expect(p.clip == "V1" && p.a == 0 && p.b == 2.5, "\(p.a)…\(p.b)")    // the shortest video: V2's 2.5 s part
    #expect(c.starts[2] == 6.5)
    #expect(c.clipOverlays.count == 2)
    let byClip = Dictionary(uniqueKeysWithValues: c.clipOverlays.map { ($0.clip, $0) })
    let photo = try #require(byClip["P"]), v2 = try #require(byClip["V2"])
    #expect(photo.from == 4 && photo.a == 0 && photo.b == 2.5 && photo.photo)
    #expect(v2.from == 4 && v2.a == 1 && v2.b == 3.5)
    #expect(photo.x == 0.5 && abs(photo.y - 0.5) < 1e-6 && photo.size == 1)
    #expect(abs(v2.y - 5.0 / 6) < 1e-6 && v2.size == 1)
    // a cell is 1080 × 640: each crop has its shape, from the middle of the picture
    for o in [photo, v2] {
      let crop = try #require(o.crop)
      #expect(abs(crop.w / crop.h - 1080.0 / 640) < 0.001, "\(o.clip) \(crop)")
    }
    #expect(try #require(photo.crop).w == 1000)
    // the clip on the main track looks as an overlay in the top cell would: lifted, its box is the cell
    let up = TimelineCut.lifted(p, upright: Self.wide, shape: c.shape, gradeRest: nil)
    #expect(abs(up.x - 0.5) < 0.001 && abs(up.y - 1.0 / 6) < 0.001 && abs(up.size - 1) < 0.001, "\(up.x) \(up.y) \(up.size)")
    let crop = try #require(up.crop)
    #expect(abs(crop.w / crop.h - 1080.0 / 640) < 0.001, "\(crop)")
    // saved and read back, the same (nothing new is saved)
    let e: [String: Any] = ["format": ["width": 1080, "height": 1920, "fps": 30],
                            "pieces": [["clip": "A", "in": 0.0, "out": 4.0], ["clip": "B", "in": 0.0, "out": 3.0]]]
    let out = c.apply(to: e)
    let back = TimelineCut(edit: out, sourceLength: c.sourceLength)
    #expect(back.pieces.count == 3 && back.clipOverlays.count == 2)
    #expect(back.pieces[1].transform == p.transform && back.pieces[1].crop == p.crop)
    for k in c.clipOverlays.indices { #expect(back.clipOverlay(k) == c.clipOverlay(k)) }
  }

  /// After clips of 1.1 s and 2.2 s the overlays start on the millisecond, as saved: read back, the same.
  @Test func startsAreOnTheMillisecond() throws {
    TimelineCut.clipOverlayVideosForTests = 6           // (written for six: every device takes six)
    let e: [String: Any] = ["format": ["width": 1080, "height": 1920, "fps": 30],
                            "pieces": [["clip": "A", "in": 0.0, "out": 1.1], ["clip": "B", "in": 0.0, "out": 2.2]]]
    var c = TimelineCut(edit: e, sourceLength: ["A": 9, "B": 9])
    let picks = [TimelineCut.CollagePick(clip: "P1", photo: true, length: 0, upright: Self.square),
                 TimelineCut.CollagePick(clip: "P2", photo: true, length: 0, upright: Self.square)]
    let placed = c.addCollage(picks, layout: .rows([1, 1]), at: 2, photoLength: 3)
    #expect(placed == 2)
    let o = try #require(c.clipOverlays.first)
    #expect(o.from == 3.3, "\(o.from)")
    let back = TimelineCut(edit: c.apply(to: e), sourceLength: c.sourceLength)
    #expect(back.clipOverlay(0) == c.clipOverlay(0))
  }

  /// Photos only: a photo's usual length; side by side, each half of the frame.
  @Test func photosOnlyTakeAPhotosLength() throws {
    TimelineCut.clipOverlayVideosForTests = 6           // (written for six: every device takes six)
    var c = Self.cut()
    let picks = [TimelineCut.CollagePick(clip: "P1", photo: true, length: 0, upright: Self.square),
                 TimelineCut.CollagePick(clip: "P2", photo: true, length: 0, upright: Self.wide)]
    let placed = c.addCollage(picks, layout: .columns([1, 1]), at: 2, photoLength: 3)
    let i = try #require(placed)
    #expect(i == 2 && c.pieces[2].photo && c.pieces[2].length == 3)
    let o = try #require(c.clipOverlays.first)
    #expect(o.from == 7 && o.length == 3 && o.x == 0.75 && o.size == 0.5)
    #expect(TimelineCut.collageLength(picks, photoLength: 3) == 3)
  }

  /// Too many picks, a layout of another count, or overlays already showing there that would make one too many: nothing
  /// changes.
  @Test func refusedLeavesTheCutAsItWas() throws {
    TimelineCut.clipOverlayVideosForTests = 6           // (written for six: every device takes six)
    var c = Self.cut()
    let pick = { (n: Int) in TimelineCut.CollagePick(clip: "V\(n)", photo: false, length: 5, upright: Self.wide) }
    let eight = (0..<8).map(pick)
    let tooMany = c.addCollage(eight, layout: .rows(Array(repeating: 1, count: 8)), at: 0, photoLength: 3)
    let mismatched = c.addCollage([pick(0), pick(1)], layout: .rows([1, 1, 1]), at: 0, photoLength: 3)
    #expect(tooMany == nil && mismatched == nil)
    #expect(c == Self.cut())
    // five overlays from the start running past the main track's end (to 9 s): a collage of three at the end (7 s) would
    // make seven at once there (at the first cut they'd move along with their footage, out of its way)
    for k in 0..<5 { let o = c.addClipOverlay("O\(k)", length: 9, photo: false, at: 0); #expect(o != nil) }
    let full = c
    let three = c.addCollage([pick(0), pick(1), pick(2)], layout: .rows([1, 1, 1]), at: 2, photoLength: 3)
    #expect(three == nil && c == full)
    // two fit (six at once)
    let two = c.addCollage([pick(0), pick(1)], layout: .rows([1, 1]), at: 2, photoLength: 3)
    #expect(two == 2)
  }
}
