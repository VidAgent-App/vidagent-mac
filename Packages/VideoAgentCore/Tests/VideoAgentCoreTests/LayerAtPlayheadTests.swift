// A sticker, a shape, a drawing, a text and an effect added at the playhead start at or before it, never a hair after it:
// the preview draws each from its start, so one rounded up past the playhead wasn't on the picture until the playhead
// moved. (A clip overlay's: ClipOverlayAtPlayheadTests.)
import Testing
import Foundation
@testable import VideoAgentCore

@Suite struct LayerAtPlayheadTests {
  private let cut = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 20.0]]], sourceLength: ["A": 30])
  static let times: [Double] = [2.492, 2.4925, 2.7076, 0.1, 0.1.nextUp, 0.5.nextDown, 0.0995, 0.0004, 12.3456, Double(65) / 24, Double(15) / 30]

  private func starts(_ from: Double, _ t: Double) {
    #expect(from <= t, "starts after the playhead: \(from) vs \(t)")
    #expect(t - from < 0.001 + 1e-9, "more than a thousandth before it: \(from) vs \(t)")
  }

  @Test(arguments: times) func aSticker(at t: Double) throws {
    var c = cut
    let added = c.addOverlay(image: "sticker", at: t)
    let i = try #require(added)
    starts(c.overlays[i].from, t)
  }

  @Test(arguments: times) func aShape(at t: Double) throws {
    var c = cut
    let added = c.addShape(EditDocument.StickerShape(kind: "arrow"), at: t)
    let i = try #require(added)
    starts(c.overlays[i].from, t)
  }

  @Test(arguments: times) func aDrawing(at t: Double) throws {
    var c = cut
    let stroke = DrawStroke(brush: "round", color: "#ff0000", size: 0.05, seed: 1, points: [0.4, 0.4, 0.6, 0.6])
    let added = c.addDrawing([stroke], frameAspect: 9.0 / 16, at: t)
    let i = try #require(added)
    starts(c.overlays[i].from, t)
  }

  @Test(arguments: times) func aText(at t: Double) throws {
    var c = cut
    let added = c.addText(["Hello"], size: 80, top: 400, at: t)
    let i = try #require(added)
    starts(c.texts[i].from, t)
  }

  @Test(arguments: times) func anEffect(at t: Double) throws {
    var c = cut
    let added = c.addEffect(EditDocument.CreatorEffect(kind: "tint", from: 0, to: 1, options: ["amount": "1", "color": "#00ff00"]), at: t)
    let i = try #require(added)
    starts(c.creatorEffects[i].from, t)
  }

  /// A clip's start tidied to the thousandth (as the editor passes it when it snaps an effect to a selected clip) stays
  /// where it is: the effect doesn't reach a thousandth into the clip before.
  @Test func aClipsStartIsKept() throws {
    var c = cut
    let t = ((0.7 + 0.1) * 1000).rounded() / 1000
    let added = c.addEffect(EditDocument.CreatorEffect(kind: "tint", from: 0, to: 1, options: ["amount": "1", "color": "#00ff00"]), at: t)
    let i = try #require(added)
    #expect(c.creatorEffects[i].from == 0.8)
  }

  /// Pasted at the playhead, a sticker and a text start at or before it too.
  @Test(arguments: times) func pasted(at t: Double) throws {
    var c = cut
    let first = c.addOverlay(image: "sticker", at: 0)
    let s = try #require(first)
    let pastedSticker = c.pasteSticker(c.overlays[s], at: t)
    let ps = try #require(pastedSticker)
    starts(c.overlays[ps].from, t)
    let typed = c.addText(["Hi"], size: 80, top: 400, at: 0)
    let x = try #require(typed)
    let pastedText = c.pasteText(c.texts[x], at: t)
    let pt = try #require(pastedText)
    starts(c.texts[pt].from, t)
  }

  /// Near the video's end a sticker still ends at the end, not a thousandth before it.
  @Test func nearTheEndItEndsAtTheEnd() throws {
    var c = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 7.3]]], sourceLength: ["A": 30])
    let added = c.addOverlay(image: "sticker", at: 7.2)
    let i = try #require(added)
    #expect(abs(c.overlays[i].to - c.duration) < 1e-9, "\(c.overlays[i].to) vs \(c.duration)")
  }

  /// An exact thousandth stays where it is (1.001 * 1000 is a hair under 1001).
  @Test(arguments: [1.001, 1.005, 2.708, 12.345]) func anExactThousandthStays(at t: Double) throws {
    var c = cut
    let added = c.addOverlay(image: "sticker", at: t)
    let i = try #require(added)
    #expect(c.overlays[i].from == TimelineCut.round(t))
  }
}
