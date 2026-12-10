import Testing
import Foundation
import CoreGraphics
@testable import VideoAgentCore

/// Basic's Hardness on a stroke: saved with it, its edge feathered by the one painter, a stroke without it painted and
/// keyed as before, and a pattern brush or the eraser left with their own edges.
private func pixels(_ img: CGImage) -> [UInt8] {
  let w = img.width, h = img.height
  var px = [UInt8](repeating: 0, count: w * h * 4)
  let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
  return px
}
/// (partly see-through pixels, fully drawn ones, the lowest row anything shows on)
private func edge(_ s: DrawStroke) -> (soft: Int, solid: Int, rows: Int) {
  let px = pixels(DrawPainter.image([s], width: 200, height: 200)!)
  var soft = 0, solid = 0, rows = Set<Int>()
  for i in stride(from: 0, to: px.count, by: 4) {
    let a = px[i + 3]
    if a > 8 { rows.insert(i / 4 / 200) }
    if a > 8 && a < 230 { soft += 1 } else if a >= 230 { solid += 1 }
  }
  return (soft, solid, rows.count)
}

@Test func aHardnessIsSavedAndAStrokeWithoutOneIsAsBefore() throws {
  let line = DrawStroke(brush: "round", color: "#ffffff", size: 0.1, seed: 1, points: [0.2, 0.5, 0.8, 0.5])
  let json = String(data: try JSONEncoder().encode(line), encoding: .utf8)!
  #expect(!json.contains("hardness"), "an existing drawing's chunk key doesn't change")
  #expect(line.softness == 0)
  var soft = line; soft.hardness = 20
  var cut = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 10.0]]])
  _ = cut.addDrawing([soft], frameAspect: 9.0 / 16, at: 1)
  let saved = cut.apply(to: ["pieces": [["clip": "A", "in": 0.0, "out": 10.0]]])
  let s = ((saved["overlays"] as? [[String: Any]])?.first?["strokes"] as? [[String: Any]])?.first
  #expect(s?["hardness"] as? Double == 20)
  let back = TimelineCut(edit: saved)
  #expect(back.overlays[0].strokes?.first?.hardness == 20)
  // nonsense from an AI is kept in range
  var e = saved
  var o = (e["overlays"] as! [[String: Any]])[0], k = (o["strokes"] as! [[String: Any]])[0]
  k["hardness"] = -40; o["strokes"] = [k]; e["overlays"] = [o]
  #expect(TimelineCut(edit: e).overlays[0].strokes?.first?.hardness == 0)
}

@Test func aSoftStrokesEdgeIsFeatheredAndItsBoxHasRoomForIt() {
  let hard = DrawStroke(brush: "round", color: "#ffffff", size: 0.1, seed: 1, points: [0.2, 0.5, 0.8, 0.5])
  var soft = hard; soft.hardness = 0
  var half = hard; half.hardness = 50
  let h = edge(hard), s = edge(soft), m = edge(half)
  #expect(s.soft > h.soft * 3, "a soft edge fades out: \(s.soft) partly drawn pixels against \(h.soft)")
  #expect(m.soft > h.soft && m.soft < s.soft, "half hard is between")
  #expect(s.rows > h.rows, "it reaches further from the line: \(s.rows) rows against \(h.rows)")
  #expect(s.solid > 0, "with a solid middle still")
  var full = hard; full.hardness = 100
  #expect(edge(full) == h, "100 is the brush's own edge")
  // the eraser and a pattern brush keep their own edges
  var rub = DrawStroke(brush: DrawPainter.erase, color: nil, size: 0.1, seed: 1, points: [0.2, 0.5, 0.8, 0.5]); rub.hardness = 0
  var hearts = DrawStroke(brush: "hearts", color: nil, size: 0.1, seed: 1, points: [0.2, 0.5, 0.8, 0.5]); hearts.hardness = 0
  #expect(rub.softness == 0 && hearts.softness == 0)
  // it lands where the hard one does, the right way up (a diagonal from top left to lower right)
  func middle(_ k: DrawStroke) -> (x: Double, y: Double) {
    let px = pixels(DrawPainter.image([k], width: 200, height: 200)!)
    var sx = 0.0, sy = 0.0, n = 0.0
    for i in stride(from: 0, to: px.count, by: 4) where px[i + 3] > 8 { let a = Double(px[i + 3]); sx += Double(i / 4 % 200) * a; sy += Double(i / 4 / 200) * a; n += a }
    return (sx / n, sy / n)
  }
  let diag = DrawStroke(brush: "round", color: "#ffffff", size: 0.05, seed: 1, points: [0.1, 0.2, 0.5, 0.3])
  var softDiag = diag; softDiag.hardness = 10
  let a = middle(diag), b = middle(softDiag)
  #expect(abs(a.x - b.x) < 2 && abs(a.y - b.y) < 2, "the soft stroke moved: \(a) against \(b)")
  // the drawing's box takes in the soft edge
  #expect(DrawPainter.reach(soft) > DrawPainter.reach(hard) + 1)
}
