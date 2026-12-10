import Testing
import Foundation
import CoreImage
@testable import VideoAgentCore

/// Transitions at the cuts (the timeline's Transitions): read with the clip they lead into, kept on its cut as clips
/// move, written back once; a generated one (auto) at a cut too, and ones off the cuts are
/// left to the edit.
@Suite struct CutTransitionTests {
  /// A (5 s), B (3 s), C (2 s); a hand push into B (kept field), a generated fade into C, a flash mid-A.
  private func edit() -> [String: Any] {
    ["pieces": [["clip": "A", "in": 0.0, "out": 5.0], ["clip": "B", "in": 0.0, "out": 3.0], ["clip": "C", "in": 0.0, "out": 2.0]],
     "transitions": [["at": 5.0, "kind": "push", "dur": 0.4, "dir": "left"],
                     ["at": 8.0, "kind": "fade", "auto": true],
                     ["at": 2.0, "kind": "flash"]]]
  }
  private func lengths() -> [String: Double] { ["A": 30, "B": 30, "C": 30] }
  private func transitions(_ e: [String: Any]) -> [[String: Any]] { (e["transitions"] as? [[String: Any]]) ?? [] }

  @Test func readsTheHandSetOnesAtCuts() {
    let cut = TimelineCut(edit: edit(), sourceLength: lengths())
    #expect(cut.pieces.map(\.transition) == [nil, TimelineCut.CutTransition(kind: "push", dur: 0.4),
                                             TimelineCut.CutTransition(kind: "fade", dur: TimelineCut.defaultLength("fade"), auto: true)],
            "the style's fade is on its cut, still the style's; the mid-clip flash isn't a cut's")
    #expect(transitions(cut.apply(to: edit())).count == 3, "unchanged: as it came")
  }

  @Test func setChangedAndMovedWithItsClip() {
    var cut = TimelineCut(edit: edit(), sourceLength: lengths())
    cut.setTransition(2, .init(kind: "spin", dur: 9))    // into C, in place of the style's fade, at most 5 s (TimelineCut.longestTransition)
    cut.setTransition(0, .init(kind: "fade", dur: 1))    // the first clip has no cut before it
    _ = cut.move(1, to: 2)                               // A C B: the push goes with B to 7 s, the spin with C to 5 s,
                                                         // kept within the cap beside 2 s C (sanitizeTransitions: 1 s)
    let list = transitions(cut.apply(to: edit()))
    let byKind = Dictionary(uniqueKeysWithValues: list.map { ($0["kind"] as! String, $0) })
    #expect(byKind["push"]?["at"] as? Double == 7 && byKind["push"]?["dir"] as? String == "left" && byKind["push"]?["dur"] as? Double == 0.4)
    #expect(byKind["spin"]?["at"] as? Double == 5 && byKind["spin"]?["dur"] as? Double == TimelineCut.transitionCap(before: 5, after: 2))
    #expect(byKind["flash"]?["at"] as? Double == 2, "the flash stays on A's footage")
    #expect(byKind["fade"] == nil && byKind["spin"]?["auto"] == nil && list.count == 3, "the spin took the style's fade's place, and is theirs")
  }

  @Test func thePreviewDrawsThemAsTheRenderDoes() throws {
    var cut = TimelineCut(edit: edit(), sourceLength: lengths())
    cut.setTransition(1, .init(kind: "flash", dur: 0.4))
    let json = try JSONSerialization.data(withJSONObject: ["format": ["width": 100, "height": 100, "fps": 30], "pieces": edit()["pieces"]!])
    let doc = cut.previewTransitions(try JSONDecoder().decode(EditDocument.self, from: json))
    #expect(doc.transitions.map(\.at) == [5, 8] && doc.transitions.map(\.kind) == ["flash", "fade"], "the style's fade too, as the saved video plays it")
    let r = Renderer(doc, media: [:]), frame = CGRect(x: 0, y: 0, width: 100, height: 100)
    let red = CIImage(color: CIColor(red: 0.5, green: 0, blue: 0)).cropped(to: frame)
    func green(_ img: CIImage) -> Double {
      var px = [UInt8](repeating: 0, count: 4)
      CIContext().render(img.cropped(to: CGRect(x: 50, y: 50, width: 1, height: 1)), toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 50, y: 50, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
      return Double(px[1])
    }
    #expect(r.inTransition(5) && !r.inTransition(4))
    #expect(green(r.transitionPreview(red, at: 5, prev: nil, frame: frame)) > 100, "the flash whitens the frame on the cut")
    #expect(green(r.transitionPreview(red, at: 4, prev: nil, frame: frame)) < 5, "away from the cut it's the footage")
  }

  @Test func noneTakesItOffAndNewCutsStartBare() {
    var cut = TimelineCut(edit: edit(), sourceLength: lengths())
    cut.setTransitionEverywhere(nil)
    #expect(!transitions(cut.apply(to: edit())).contains { $0["kind"] as? String == "push" })
    var split = TimelineCut(edit: edit(), sourceLength: lengths())
    _ = split.split(at: 6)                               // B in two: the new cut has none, B's start keeps its push
    _ = split.duplicate(0)
    #expect(split.pieces.map { $0.transition?.kind } == [nil, nil, "push", nil, "fade"])
    var all = TimelineCut(edit: edit(), sourceLength: lengths())
    all.setTransitionEverywhere(.init(kind: "whip", dur: 0.3))
    #expect(transitions(all.apply(to: edit())).filter { $0["kind"] as? String == "whip" }.map { $0["at"] as? Double } == [5, 8])
  }
}
