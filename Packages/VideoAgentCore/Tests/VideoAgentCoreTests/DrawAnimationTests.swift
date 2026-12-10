import Testing
import Foundation
import CoreGraphics
@testable import VideoAgentCore

/// A drawing that draws itself on: its strokes up to a share of their length, in the order drawn or last first, as an In
/// or (played backwards) an Out, drawn by the renderer and keyed in the chunks.
@Suite(.media) struct DrawAnimationTests {
  /// Two strokes across a square box: the first along the top (length 1), the second down the right side (length 0.5).
  private let first = DrawStroke(brush: "round", color: "#ffffff", size: 0.05, seed: 1, points: [0, 0.1, 1, 0.1])
  private let second = DrawStroke(brush: "round", color: "#ffffff", size: 0.05, seed: 2, points: [0.9, 0.2, 0.9, 0.7])

  @Test func theStrokesSoFarGoInTheOrderTheyWereDrawnOrLastFirst() {
    let both = [first, second]
    // a third of the whole length: half of the first stroke, none of the second
    let third = DrawPainter.drawnSoFar(both, share: 0.5 / 1.5, reversed: false, aspect: 1)
    #expect(third.count == 1 && abs(third[0].points[2] - 0.5) < 0.001 && third[0].points[3] == 0.1)
    // past the first: it whole, the second part-way from its own start
    let more = DrawPainter.drawnSoFar(both, share: 1.25 / 1.5, reversed: false, aspect: 1)
    #expect(more.count == 2 && more[0] == first && abs(more[1].points[3] - 0.45) < 0.001)
    // last first: the second stroke (drawn last) comes in first, and still from its own start, not its end
    let back = DrawPainter.drawnSoFar(both, share: 0.25 / 1.5, reversed: true, aspect: 1)
    #expect(back.count == 1 && back[0].seed == 2 && back[0].points[1] == 0.2 && abs(back[0].points[3] - 0.45) < 0.001)
    #expect(DrawPainter.drawnSoFar(both, share: 1, reversed: true, aspect: 1) == both)
    #expect(DrawPainter.drawnSoFar(both, share: 0, reversed: false, aspect: 1).isEmpty)
    // the box's shape counts: on a box twice as wide, the first stroke is twice as long as it looks in shares
    let wide = DrawPainter.drawnSoFar(both, share: 0.5, reversed: false, aspect: 2)
    #expect(abs(wide[0].points[2] - 0.625) < 0.001, "\(wide)")
    // an eraser takes no time and comes in once the strokes before it are whole
    let rub = DrawStroke(brush: DrawPainter.erase, color: nil, size: 0.1, seed: 3, points: [0.5, 0.1, 0.6, 0.1])
    #expect(!DrawPainter.drawnSoFar([first, rub, second], share: 0.5, reversed: false, aspect: 1).contains(rub))
    #expect(DrawPainter.drawnSoFar([first, rub, second], share: 0.7, reversed: false, aspect: 1).contains(rub))
  }

  @Test func asAnInItDrawsOnAndAsAnOutItUndrawsFree() {
    let draw = EditDocument.TextMotion(kind: "draw", dur: 2)
    #expect(StickerAnimations.isMove("draw") && StickerAnimations.isMove("draw-reverse"))
    let start = StickerAnimations.frame(enter: draw, exit: nil, loop: nil, from: 0, to: 4, at: 0.5)!
    #expect(abs((start.drawn ?? -1) - 0.25) < 0.001 && !start.drawnReversed && start.opacity == 1, "at an even pace, nothing faded")
    #expect(StickerAnimations.frame(enter: draw, exit: nil, loop: nil, from: 0, to: 4, at: 3)?.drawn == nil, "whole once it's drawn")
    let out = StickerAnimations.frame(enter: nil, exit: .init(kind: "draw-reverse", dur: 1), loop: nil, from: 0, to: 4, at: 3.75)!
    #expect(abs((out.drawn ?? -1) - 0.25) < 0.001 && out.drawnReversed)
    // saved and read on a drawing
    var cut = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 10.0]]])
    let i = cut.addDrawing([first, second], frameAspect: 9.0 / 16, at: 1)!
    cut.setOverlayMotion(i, "enter", kind: "draw-reverse")
    let back = TimelineCut(edit: cut.apply(to: ["pieces": [["clip": "A", "in": 0.0, "out": 10.0]]]))
    #expect(back.overlays[0].enter?.kind == "draw-reverse")
  }

  @Test func theRenderDrawsOnlyTheStrokesSoFarAndTheChunkKnows() async throws {
    let root = try FadeRenderTests.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let media = try FadeRenderTests.media(root)
    func strokeJSON(_ s: DrawStroke) -> [String: Any] { ["brush": s.brush, "color": s.color!, "size": s.size, "seed": s.seed, "points": s.points] }
    let drawing: [String: Any] = ["image": "", "x": 0.5, "y": 0.5, "size": 0.8, "aspect": 1.0, "from": 0.0, "to": 2.0,
                                  "strokes": [strokeJSON(first), strokeJSON(second)], "enter": ["kind": "draw", "dur": 1.5]]
    let d = try FadeRenderTests.doc(["overlays": [drawing]]).resolvingPhotos(media)
    func lit(_ t: Double) async throws -> Int {
      let img = try await Renderer(d, media: media).frame(at: t, scale: 1)
      let w = img.width, h = img.height
      var px = [UInt8](repeating: 0, count: w * h * 4)
      let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
      ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
      return stride(from: 0, to: px.count, by: 4).filter { px[$0] > 200 }.count
    }
    let early = try await lit(0.3), late = try await lit(1.8)
    #expect(early > 0 && early < late / 2, "a fifth of the way in, much less is drawn: \(early) of \(late)")
    func key(_ frame: Int) -> String { ChunkedRender.descriptor(d, renderer: Renderer(d, media: media), frame: frame, graphicsKey: "") }
    #expect(key(9).contains(",drawn") && key(9) != key(15))
    #expect(!key(54).contains(",drawn"), "whole after its In")
  }
}
