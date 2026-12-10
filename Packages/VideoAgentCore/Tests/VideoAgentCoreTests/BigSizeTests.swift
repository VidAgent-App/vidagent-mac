// An overlay far past the frame, to zoom through a title's letter: to 50 times the frame's width (it was 4), on its
// own and on its keyframes, kept when the edit is saved and read back, and moved as far out as 50 frames (it was 3)
// to bring any part of it to the middle.
import Testing
import Foundation
import CoreGraphics
@testable import VideoAgentCore

@Suite struct BigSizeTests {
  @Test func anOverlayGrowsToFiftyTimesTheFrame() throws {
    var (c, j) = try ClipOverlayKeyframeTests.cut()
    c.placeClipOverlay(j, x: 0.5, y: 0.5, size: 20, rotate: 0)
    #expect(c.clipOverlays[j].size == 20, "20 times the frame: \(c.clipOverlays[j].size)")
    c.placeClipOverlay(j, x: 0.5, y: 0.5, size: 80, rotate: 0)
    #expect(c.clipOverlays[j].size == 50, "no further than 50")
    // saved and read back as it is
    let back = TimelineCut(edit: c.apply(to: ["format": ["width": 1080, "height": 1920]]), sourceLength: ["A": 10, "V": 9])
    #expect(back.clipOverlays.first?.size == 50, "read back cut down: \(back.clipOverlays.first?.size ?? -1)")
    // keyframed from the frame's width to 15 times it: the dive into a title
    c.placeClipOverlay(j, x: 0.5, y: 0.5, size: 1, rotate: 0)
    let added = c.addClipOverlayKeyframe(j, at: 2)
    #expect(added)
    _ = c.placeClipOverlay(j, x: 0.5, y: 0.5, size: 15, rotate: 0, at: 5)
    #expect(abs((c.clipOverlayPlace(j, at: 5)?.size ?? 0) - 15) < 1e-6, "on its keyframe: \(c.clipOverlayPlace(j, at: 5)?.size ?? -1)")
  }

  /// A dragged overlay goes as far out as 50 frames, so one grown 20 times can bring any part of itself to the middle.
  @Test func aGrownOverlayCanBeMovedFarOut() {
    let reach = LayerReach.clamped(x: -9, y: 0.5, box: CGSize(width: 390 * 20, height: 390 * 20 * 16 / 9), frame: CGSize(width: 390, height: 693))
    #expect(reach.x == -9, "moved 9 frames out: \(reach.x)")
    #expect(LayerReach.clamped(x: -90, y: 0.5, box: CGSize(width: 390 * 120, height: 390), frame: CGSize(width: 390, height: 693)).x == -50, "no further than 50")
  }

  /// A tall overlay grown 40 times and moved to the main track: its Transform there is held at 50, as a clip's goes (it
  /// fits by its height, so it would be 50 and more).
  @Test func aGrownOverlayMovedToTheMainTrackStaysWithinFifty() throws {
    var c = TimelineCut(edit: ["format": ["width": 1080, "height": 1920], "pieces": [["clip": "A", "in": 0.0, "out": 10.0]]], sourceLength: ["A": 10, "V": 9])
    let made = c.addClipOverlay("V", length: 4, photo: false, aspect: 1.0 / 3, at: 2)
    let j = try #require(made)
    c.placeClipOverlay(j, x: 0.5, y: 0.5, size: 40, rotate: 0)
    let moved = c.moveOverlayToMainTrack(j, upright: CGSize(width: 600, height: 1800))
    let k = try #require(moved)
    // (40 × 1080 / 640 would be 67.5)
    #expect(c.pieces[k].transform?.zoom == 50, "\(String(describing: c.pieces[k].transform))")
  }

  /// A clip zoomed 45 times given a wider crop: its Transform, kept the same size on screen, is held at 50.
  @Test func aCropWidenedOnAZoomedClipStaysWithinFifty() {
    var t = EditDocument.PieceTransform(); t.zoom = 45
    // (from a quarter of the picture to all of it: kept the same size, 90)
    let kept = Framing.keptTransform(oldCrop: CGRect(x: 45, y: 80, width: 90, height: 160), old: t,
                                     newCrop: CGRect(x: 0, y: 0, width: 180, height: 320), output: CGSize(width: 180, height: 320))
    #expect(kept?.zoom == 50, "\(String(describing: kept))")
  }
}
