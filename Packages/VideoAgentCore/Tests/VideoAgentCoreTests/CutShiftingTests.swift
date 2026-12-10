import Testing
@testable import VideoAgentCore

/// A copy of the cut with one piece's footage moved along its file: the editor's preview
/// draws a blending transition's other shot from before its in point or past its out point this way.
struct CutShiftingTests {
  @Test func aPiecesFootageMovesAlongItsFileTheSameLength() throws {
    let cut = TimelineCut(edit: ["pieces": [["clip": "A", "in": 2.0, "out": 4.0], ["clip": "B", "in": 1.0, "out": 3.0]]], sourceLength: ["A": 10, "B": 10])
    let back = try #require(cut.shifting(1, bySource: -0.25))
    #expect(back.pieces[1].a == 0.75 && back.pieces[1].b == 2.75, "B from a quarter second before its in point")
    #expect(back.pieces[0] == cut.pieces[0] && back.starts == cut.starts, "nothing else moves")
    let on = try #require(cut.shifting(0, bySource: 0.3))
    #expect(abs(on.pieces[0].a - 2.3) < 1e-12 && abs(on.pieces[0].b - 4.3) < 1e-12, "A past its out point")
  }

  /// Kept within its file, as the render holds the other shot on its first or last frame there: moved back past the
  /// file's start it starts at 0, on past its end it ends there; a photo has no footage to move.
  @Test func keptWithinItsFileAndNotForAPhoto() throws {
    let cut = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.1, "out": 2.0], ["clip": "B", "in": 7.0, "out": 9.5], ["clip": "P", "in": 0.0, "out": 3.0]]],
                          photos: ["P"], sourceLength: ["A": 10, "B": 10])
    let start = try #require(cut.shifting(0, bySource: -0.4))
    #expect(abs(start.pieces[0].a) < 1e-12 && abs(start.pieces[0].b - 1.9) < 1e-12, "held at the file's start: \(start.pieces[0])")
    let end = try #require(cut.shifting(1, bySource: 0.8))
    #expect(abs(end.pieces[1].b - 10) < 1e-12 && abs(end.pieces[1].a - 7.5) < 1e-12, "held at the file's end: \(end.pieces[1])")
    #expect(cut.shifting(2, bySource: 0.5) == nil, "a photo has no footage to move along")
    #expect(cut.shifting(5, bySource: 0.1) == nil)
  }

  /// The other shot read where the render reads it: the incoming shot's file second before the cut at its speed (2x
  /// here), with the second its own piece is drawn at next to the cut; the outgoing one's past its out point at 1x, held at
  /// its file's end; a reversed one held still.
  @Test func theOtherShotIsReadWhereTheRenderReadsIt() throws {
    let cut = TimelineCut(edit: ["pieces": [["clip": "A", "in": 7.0, "out": 9.0], ["clip": "B", "in": 3.0, "out": 5.0, "speed": 2.0]]], sourceLength: ["A": 9.1, "B": 10])
    let q = try #require(cut.transitionPartner(cut: 1, at: 1.8, fps: 20))
    #expect(q.index == 1 && abs(q.proxy - 2.025) < 1e-9, "half a frame into B: \(q)")
    #expect(abs(q.base - 3.05) < 1e-6 && abs(q.time - 2.6) < 1e-6, "0.2 s before the cut, 0.4 s of B before its in point: \(q)")
    let out = try #require(cut.transitionPartner(cut: 1, at: 2.04, fps: 20))
    #expect(out.index == 0 && abs(out.proxy - 1.95) < 1e-9 && abs(out.base - 8.95) < 1e-6 && abs(out.time - 9.04) < 1e-6, "A past its out point at 1x: \(out)")
    let held = try #require(cut.transitionPartner(cut: 1, at: 2.3, fps: 20))
    #expect(abs(held.time - 9.05) < 1e-6, "held 0.05 s before A's file ends: \(held)")
    // the incoming shot from near its file's start: held at 0, and the copy moved no further back than the file's start
    let early = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 2.0], ["clip": "B", "in": 0.1, "out": 2.1]]], sourceLength: ["A": 10, "B": 10])
    let atStart = try #require(early.transitionPartner(cut: 1, at: 1.7, fps: 20))
    #expect(atStart.time == 0, "held at B's first frame: \(atStart)")
    let moved = try #require(early.shifting(1, bySource: atStart.time - atStart.base))
    #expect(abs(moved.pieces[1].a) < 1e-12, "not moved past the file's start: \(moved.pieces[1])")
    let back = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 2.0], ["clip": "B", "in": 3.0, "out": 5.0, "reverse": true]]], sourceLength: ["A": 10, "B": 10])
    let r1 = try #require(back.transitionPartner(cut: 1, at: 1.8, fps: 20)), r2 = try #require(back.transitionPartner(cut: 1, at: 1.9, fps: 20))
    #expect(abs(r1.time - r1.base) < 1e-9 && abs(r2.time - r1.time) < 1e-9, "a reversed shot held still: \(r1) \(r2)")
  }

  /// The other shot's look stays as it is next to the cut, as the render draws it (Renderer.partnerPicture: the piece's
  /// own moment, its footage moved): its keyframes and Auto reframe path, on its footage's clock, move with the footage.
  @Test func itsKeyframesAndReframeMoveWithTheFootage() throws {
    let cut = TimelineCut(edit: ["pieces": [["clip": "A", "in": 2.0, "out": 4.0,
                                             "keyframes": [["t": 2.0, "opacity": 0.2], ["t": 4.0, "opacity": 1.0]],
                                             "reframe": ["path": [[2.0, 100.0, 200.0], [4.0, 300.0, 200.0]]]],
                                            ["clip": "B", "in": 1.0, "out": 3.0]]], sourceLength: ["A": 10, "B": 10])
    let on = try #require(cut.shifting(0, bySource: 0.5))
    #expect(on.pieces[0].keyframes.map(\.t) == [2.5, 4.5], "\(on.pieces[0].keyframes.map(\.t))")
    #expect(on.pieces[0].reframe?.path.map { $0[0] } == [2.5, 4.5] && on.pieces[0].reframe?.path.map { $0[1] } == [100, 300])
    // the look at the piece's own moment next to the cut is what it was there
    let k0 = Keyframes.at(cut.pieces[0].keyframes, cut.pieces[0].source(at: 1.9), rest: .init(t: 0))?.opacity
    let k1 = Keyframes.at(on.pieces[0].keyframes, on.pieces[0].source(at: 1.9), rest: .init(t: 0))?.opacity
    #expect(k0 != nil && abs((k0 ?? 0) - (k1 ?? -1)) < 1e-9, "\(String(describing: k0)) \(String(describing: k1))")
  }

  /// Where the file runs out before the move does (an outgoing clip at 10x that ends at its file's end), the copy can't
  /// move on, so the rest is taken by drawing nearer the cut, inside the piece: the frame drawn is the one the render reads.
  @Test func anOutgoingClipAtItsFilesEndIsDrawnNearerTheCut() throws {
    let cut = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 10.0, "speed": 10.0], ["clip": "B", "in": 1.0, "out": 3.0]]], sourceLength: ["A": 10, "B": 10])
    let q = try #require(cut.transitionPartner(cut: 1, at: 1.3, fps: 30))
    let still = try #require(cut.transitionPartnerStill(cut: 1, at: 1.3, fps: 30))
    #expect(still.index == 0 && still.cut.pieces[0].a == 0 && still.cut.pieces[0].b == 10, "no room to move: \(still.cut.pieces[0])")
    #expect(still.at > q.proxy && still.at < cut.starts[1], "drawn nearer the cut, inside A: \(still.at) (proxy \(q.proxy))")
    #expect(abs(still.cut.pieces[0].source(at: still.at - still.cut.starts[0]) - q.time) < 1e-6, "the render's frame: \(q.time)")
    // with room to move: drawn at the piece's own moment, its footage moved
    let trimmed = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 8.0, "speed": 4.0], ["clip": "B", "in": 1.0, "out": 3.0]]], sourceLength: ["A": 10, "B": 10])
    let q2 = try #require(trimmed.transitionPartner(cut: 1, at: 2.2, fps: 30))
    let s2 = try #require(trimmed.transitionPartnerStill(cut: 1, at: 2.2, fps: 30))
    #expect(abs(s2.at - q2.proxy) < 1e-12 && abs(s2.cut.pieces[0].source(at: s2.at - s2.cut.starts[0]) - q2.time) < 1e-6)
  }
}
