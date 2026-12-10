import Testing
import Foundation
import CoreGraphics
@testable import VideoAgentCore

/// WebKit's computed values, as va-native-captions.js reads them.
@Test func captionPainterParsesComputedStyles() throws {
  let c = try CaptionPainter.color("rgba(0, 0, 0, 0.55)")
  #expect(c.alpha == 0.55)
  #expect(try CaptionPainter.color("rgb(255, 255, 0)").components == [1, 1, 0, 1])
  #expect(try CaptionPainter.color("transparent").alpha == 0)
  #expect(throws: CaptionPaintError.self) { try CaptionPainter.color("linear-gradient(red, blue)") }

  let s = try CaptionPainter.shadows("rgb(0, 0, 0) -6px -6px 0px, rgba(0, 0, 0, 0.55) 6px 8px 10px")
  #expect(s.count == 2)
  #expect(s[0].x == -6 && s[0].y == -6 && s[0].blur == 0)
  #expect(s[1].color.alpha == 0.55 && s[1].x == 6 && s[1].y == 8 && s[1].blur == 10)
  #expect(try CaptionPainter.shadows("none").isEmpty)
}

private func node(_ kind: String, parent: Int, box: [Double], transform: String = "none", translate: String = "none", origin: String = "0px 0px",
                  background: String = "rgba(0, 0, 0, 0)", radius: [Double] = [0, 0, 0, 0], display: String = "block", position: String = "static",
                  text: String? = nil, family: String? = nil, shadow: String = "none") -> [String: Any] {
  var n: [String: Any] = ["kind": kind, "parent": parent, "box": box]
  if kind == "el" {
    n.merge(["display": display, "position": position, "z": "auto", "transform": transform, "translate": translate, "rotate": "none", "scale": "none",
             "origin": origin, "opacity": 1, "background": background, "radius": radius, "border": [0, 0, 0, 0],
             "borderColors": Array(repeating: "rgb(0, 0, 0)", count: 4)]) { $1 }
  } else {
    n.merge(["text": text ?? "", "color": "rgb(255, 255, 255)", "shadow": shadow, "family": family ?? "Helvetica", "weight": "400", "style": "normal",
             "size": 40, "letterSpacing": 0, "wordSpacing": 0]) { $1 }
  }
  return n
}

private func list(_ nodes: [[String: Any]]) throws -> CaptionDisplayList {
  let o: [String: Any] = ["faces": [], "nodes": nodes, "visual": [0, 0, 200, 100]]
  return try JSONDecoder().decode(CaptionDisplayList.self, from: JSONSerialization.data(withJSONObject: o))
}

/// One pixel of a painted image (premultiplied BGRA, top-down rows).
private func pixel(_ img: CGImage, _ x: Int, _ y: Int) -> [UInt8] {
  var p = [UInt8](repeating: 0, count: 4)
  let ctx = CGContext(data: &p, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  ctx.draw(img, in: CGRect(x: -x, y: y - img.height + 1, width: img.width, height: img.height))
  return p
}

/// A box with a background lands where WebKit's layout put it, transformed as CSS composes it.
@Test func captionPainterPaintsBoxesWhereTheLayoutPutThem() throws {
  let l = try list([
    node("el", parent: -1, box: [0, 0, 200, 100], position: "absolute"),
    node("el", parent: 0, box: [20, 10, 40, 20], background: "rgb(255, 0, 0)", display: "inline-block"),
    node("el", parent: 0, box: [100, 10, 40, 20], transform: "matrix(1, 0, 0, 1, 0, 40)", background: "rgb(0, 0, 255)", display: "inline-block"),
  ])
  let img = try CaptionPainter.paint(l, z: 1, dpr: 1, rect: CGRect(x: 0, y: 0, width: 200, height: 100), fontFile: { _ in nil })
  #expect(pixel(img, 30, 20) == [255, 0, 0, 255])        // the red box
  #expect(pixel(img, 120, 20)[3] == 0)                   // the blue one moved down by its transform…
  #expect(pixel(img, 120, 60) == [0, 0, 255, 255])       // …to here
  #expect(pixel(img, 5, 5)[3] == 0)
}

/// Text in a font the page didn't declare and the system doesn't have, or a glyph Core Text would take from another
/// font, isn't painted: WebKit captures that item.
@Test func captionPainterRefusesWhatWebKitWouldDrawDifferently() throws {
  let root = node("el", parent: -1, box: [0, 0, 200, 100], position: "absolute")
  let generic = try list([root, node("text", parent: 0, box: [10, 10, 100, 40], text: "Hello", family: "sans-serif")])
  #expect(throws: CaptionPaintError.self) { try CaptionPainter.paint(generic, z: 1, dpr: 1, rect: CGRect(x: 0, y: 0, width: 200, height: 100), fontFile: { _ in nil }) }
  let emoji = try list([root, node("text", parent: 0, box: [10, 10, 100, 40], text: "Hi 🔥", family: "Helvetica")])
  #expect(throws: CaptionPaintError.self) { try CaptionPainter.paint(emoji, z: 1, dpr: 1, rect: CGRect(x: 0, y: 0, width: 200, height: 100), fontFile: { _ in nil }) }
  let plain = try list([root, node("text", parent: 0, box: [10, 10, 100, 40], text: "Hello", family: "Helvetica", shadow: "rgb(0, 0, 0) 2px 2px 0px")])
  let img = try CaptionPainter.paint(plain, z: 1, dpr: 1, rect: CGRect(x: 0, y: 0, width: 200, height: 100), fontFile: { _ in nil })
  var inked = 0
  for y in 10..<50 { for x in 10..<110 where pixel(img, x, y)[3] > 0 { inked += 1 } }
  #expect(inked > 200)
}
