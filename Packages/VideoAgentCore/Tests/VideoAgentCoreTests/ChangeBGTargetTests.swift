// Change BG's made picture lands on the piece it was made for: a reorder, a delete or an
// insert while Generate runs moves pieces, and a split clip has several pieces of one footage, so the piece is found by
// its footage (clip, in and out), not by where it was. And the panel's still cut-out of a video frame paints its brush
// strokes where their tracks have them at that frame, as the saved video does.
import Testing
import Foundation
import CoreImage
@testable import VideoAgentCore

@Suite struct ChangeBGTargetTests {
  /// One clip split in three (A 0–1, 1–2, 2–3) with another clip between: Change BG opened on the third part.
  private static func cut() -> TimelineCut {
    TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 1.0], ["clip": "A", "in": 1.0, "out": 2.0], ["clip": "B", "in": 0.0, "out": 2.0], ["clip": "A", "in": 2.0, "out": 3.0]]],
                sourceLength: ["A": 10, "B": 10])
  }

  @Test func itLandsOnThePieceItWasMadeFor() {
    let span = (a: 2.0, b: 3.0)
    var c = Self.cut()
    #expect(c.changeBGTarget(clip: "A", piece: 3, span: span) == 3, "nothing moved")
    // the first part deleted while it's made: the third part is now at 2, and 3 is past the end
    c.pieces.remove(at: 0)
    #expect(c.changeBGTarget(clip: "A", piece: 3, span: span) == 2, "after a delete: \(String(describing: c.changeBGTarget(clip: "A", piece: 3, span: span)))")
    // B moved to the front: the second part is at 1, the third at 2
    c = Self.cut()
    let b = c.pieces.remove(at: 2); c.pieces.insert(b, at: 0)
    #expect(c.changeBGTarget(clip: "A", piece: 3, span: span) == 3, "after a reorder")
    // another of A's parts dragged to where the third was: it's found by its footage, not its place
    c = Self.cut()
    c.pieces.swapAt(1, 3)
    #expect(c.changeBGTarget(clip: "A", piece: 3, span: span) == 1, "after the parts swapped places: \(String(describing: c.changeBGTarget(clip: "A", piece: 3, span: span)))")
    // duplicated while it's made, then the first part deleted: the copy is next to it, but it's the one nearest where it was
    c = Self.cut()
    c.pieces.insert(c.pieces[3], at: 4)
    c.pieces.remove(at: 0)
    #expect(Self.cut().changeBGNth(3) == 0)
    #expect(c.changeBGTarget(clip: "A", piece: 3, span: span, nth: 0) == 2, "a duplicate: the original, not the copy: \(String(describing: c.changeBGTarget(clip: "A", piece: 3, span: span, nth: 0)))")
    #expect(c.changeBGNth(3) == 1 && c.changeBGTarget(clip: "A", piece: 3, span: span, nth: 1) == 3, "the copy, opened on, is the second")
    // trimmed while it's made (2.2–3), then the first part deleted: found by the footage it still shows
    c = Self.cut()
    c.pieces[3].a = 2.2
    c.pieces.remove(at: 0)
    #expect(c.changeBGTarget(clip: "A", piece: 3, span: span) == 2, "trimmed: \(String(describing: c.changeBGTarget(clip: "A", piece: 3, span: span)))")
    // A duplicate (the second, opened on) trimmed while it's made, its twin untouched before it: still the second
    var twins = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 10.0], ["clip": "A", "in": 0.0, "out": 10.0]]], sourceLength: ["A": 10])
    #expect(twins.changeBGNth(1) == 1)
    twins.pieces[1].b = 9
    #expect(twins.changeBGTarget(clip: "A", piece: 1, span: (0, 10), nth: 1) == 1, "the trimmed duplicate, not its twin: \(String(describing: twins.changeBGTarget(clip: "A", piece: 1, span: (0, 10), nth: 1)))")
    // gone altogether: the piece it was opened on, if it still shows the clip (as before)
    c = Self.cut()
    c.pieces.remove(at: 3)
    #expect(c.changeBGTarget(clip: "A", piece: 1, span: span) == 1, "its footage gone: where it was opened")
  }

  /// A Custom removal stroke painted over the square x 140…180, y 70…110 of a 320 × 180 frame, its track moving it right
  /// by 0.3 of the frame by second 1: the panel's still cut-out at second 1 has it there, as the render's.
  @Test func theStillCutOutFollowsTheStrokesTrack() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("changebg-track-\(UUID().uuidString).vastroke")
    defer { try? FileManager.default.removeItem(at: url) }
    try StrokeTrack(times: [0, 1], x: [0, 0.3], y: [0, 0]).write(url)
    var look = EditDocument.ClipBackground()
    look.cutout = Cutout.custom; look.strokes = [StrokeFollowTests.onSquare]
    let frame = CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 180))
    let r = Renderer(EditDocument(), media: [Cutout.strokeKey(clip: "c", id: "sq"): url])
    let m = try #require(r.stillCutoutMask(of: frame, look: look, clip: "c", at: 1))
    #expect(StrokeFollowTests.grey(m, 256, 90) > 200, "where its track has it at second 1: \(StrokeFollowTests.grey(m, 256, 90))")
    #expect(StrokeFollowTests.grey(m, 160, 90) < 50, "not where it was painted: \(StrokeFollowTests.grey(m, 160, 90))")
    // a photo (no clip): where it was painted, as before
    let still = try #require(r.stillCutoutMask(of: frame, look: look))
    #expect(StrokeFollowTests.grey(still, 160, 90) > 200)
  }
}
