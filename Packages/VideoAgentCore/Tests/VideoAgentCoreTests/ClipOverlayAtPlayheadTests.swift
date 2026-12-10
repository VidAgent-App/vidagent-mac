// An overlay added at the playhead starts at or before it, never a hair after it: the
// preview shows an overlay from its start, so one rounded up past the playhead wasn't on the picture until the playhead
// moved, its selection box drawn over the main clip. (A text's start is kept the same way: TextAtPlayheadTests.)
import Testing
import Foundation
@testable import VideoAgentCore

@Suite struct ClipOverlayAtPlayheadTests {
  private let cut = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 20.0]]], sourceLength: ["A": 30])

  /// Whether the preview shows overlay `i` at `t` (TimelineEditorModel.clipOverlaysShowing).
  private func showing(_ c: TimelineCut, _ i: Int, at t: Double) -> Bool { c.clipOverlays[i].from <= t && t < c.clipOverlays[i].to }

  static let times: [Double] = [2.7076, 2.7083, 0.1, 0.5, 0.1.nextUp, 0.5.nextDown, 0.0995, 0.0004, 12.3456, Double(65) / 24, Double(15) / 30]

  @Test(arguments: times)
  func theNewVideoOverlayShowsAtThePlayhead(at t: Double) throws {
    var c = cut
    let added = c.addClipOverlay("B", length: 5, photo: false, at: t)
    let i = try #require(added)
    #expect(c.clipOverlays[i].from <= t, "starts at or before the playhead: \(c.clipOverlays[i].from) vs \(t)")
    #expect(t - c.clipOverlays[i].from < 0.001 + 1e-9, "within a thousandth of it: \(c.clipOverlays[i].from) vs \(t)")
    #expect(showing(c, i, at: t))
  }

  @Test(arguments: times)
  func theNewPhotoOverlayShowsAtThePlayhead(at t: Double) throws {
    var c = cut
    let added = c.addClipOverlay("P", length: 3, photo: true, at: t)
    let i = try #require(added)
    #expect(showing(c, i, at: t), "\(c.clipOverlays[i].from) vs \(t)")
  }

  @Test func aPartPickedWithTrimShowsAtThePlayheadToo() throws {
    var c = cut
    let t = 2.7076
    let added = c.addClipOverlay("B", length: 10, photo: false, at: t, part: 2...6)
    let i = try #require(added)
    #expect(showing(c, i, at: t), "\(c.clipOverlays[i].from) vs \(t)")
    #expect(abs(c.clipOverlays[i].length - 4) < 0.001 + 1e-9)
  }

  static let thousandths: [Double] = [1.001, 1.005, 2.708, 12.345]

  @Test(arguments: thousandths)
  func anExactThousandthStaysWhereItIs(at t: Double) throws {
    var c = cut
    let added = c.addClipOverlay("B", length: 5, photo: false, at: t)
    let i = try #require(added)
    #expect(c.clipOverlays[i].from == t, "not a thousandth earlier: \(c.clipOverlays[i].from) vs \(t)")
  }

  @Test func everyFrameAtTwentyFourThirtyAndSixtyIsCovered() throws {
    for fps in [24.0, 30.0, 60.0] {
      for n in 0..<450 {
        let t = Double(n) / fps
        guard let (start, _) = cut.clipOverlayStretch(length: 5, at: t) else { Issue.record("no room at \(t)"); continue }
        #expect(start <= t, "frame \(n) at \(fps): \(start) vs \(t)")
      }
    }
  }

  /// Overlay on a clip lifts it where it started, a sum of the clips before it: 0.7 + 0.1 is 0.7999… in a Double,
  /// and the lifted overlay still starts at 0.8, not a thousandth early (its sound and what follows with it).
  @Test func aClipLiftedOntoTheLaneStartsWhereItDid() throws {
    var c = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 0.7], ["clip": "B", "in": 0.0, "out": 0.1],
                                          ["clip": "C", "in": 0.0, "out": 3.0], ["clip": "D", "in": 0.0, "out": 3.0]]],
                        sourceLength: ["A": 5, "B": 5, "C": 5, "D": 5])
    #expect(c.starts[2] < 0.8, "the sum this checks: \(c.starts[2])")
    let made = c.movePieceToOverlay(2, upright: CGSize(width: 1920, height: 1080))
    let j = try #require(made)
    #expect(c.clipOverlays[j].from == 0.8, "\(c.clipOverlays[j].from)")
  }
}
