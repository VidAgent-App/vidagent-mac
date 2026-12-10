// Plain shapes as stickers: each kind drawn in code, filled or outlined, in its colour; added at the playhead as a
// sticker, recoloured, saved and read back; and drawn the same in a single frame, the whole saved video and a chunked
// save.
import Testing
import Foundation
import AVFoundation
import CoreGraphics
@testable import VideoAgentCore

@Suite struct ShapeStickersTests {
  /// A pixel of a shape's picture, from its top left: red, green, blue (premultiplied) and alpha, as drawn.
  static func px(_ img: CGImage, _ x: Int, _ y: Int) -> [Int] {
    var buf = [UInt8](repeating: 0, count: 4)
    buf.withUnsafeMutableBytes { raw in
      guard let ctx = CGContext(data: raw.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
      ctx.interpolationQuality = .none
      ctx.draw(img, in: CGRect(x: -x, y: -(img.height - 1 - y), width: img.width, height: img.height))
    }
    return buf.map(Int.init)
  }

  /// Each kind's picture: a filled square fills its box; an outlined circle is a ring a twelfth wide; a triangle points
  /// up; an arrow points right; a line fills its long thin box; an outline stays inside the box.
  @Test func eachKindDrawn() throws {
    let square = try #require(ShapeSticker.image(.init(kind: "square", color: "#ff0000"), width: 120, height: 120))
    func red(_ p: [Int]) -> Bool { p[0] > 245 && p[1] < 10 && p[2] < 10 && p[3] == 255 }
    #expect(red(Self.px(square, 2, 2)) && red(Self.px(square, 60, 60)), "\(Self.px(square, 2, 2)) \(Self.px(square, 60, 60))")
    let ring = try #require(ShapeSticker.image(.init(kind: "circle", outline: true), width: 120, height: 120))
    #expect(Self.px(ring, 60, 5)[3] == 255 && Self.px(ring, 60, 5)[0] == 255, "\(Self.px(ring, 60, 5))")
    #expect(Self.px(ring, 60, 60)[3] == 0 && Self.px(ring, 2, 2)[3] == 0, "nothing inside or in the corners")
    let tri = try #require(ShapeSticker.image(.init(kind: "triangle"), width: 120, height: 120))
    #expect(Self.px(tri, 60, 100)[3] == 255 && Self.px(tri, 5, 10)[3] == 0 && Self.px(tri, 115, 10)[3] == 0)
    let arrow = try #require(ShapeSticker.image(.init(kind: "arrow", color: "#ffd60a"), width: 250, height: 100))
    #expect(Self.px(arrow, 50, 50)[3] == 255 && Self.px(arrow, 50, 10)[3] == 0 && Self.px(arrow, 160, 10)[3] == 255 && Self.px(arrow, 245, 50)[3] > 0)
    let line = try #require(ShapeSticker.image(.init(kind: "line", outline: true), width: 240, height: 20))
    #expect(Self.px(line, 120, 10)[3] == 255 && Self.px(line, 2, 2)[3] == 255, "a line is filled, outline or not")
    // an outlined square's outline is all inside its box, to its very edge
    let box = try #require(ShapeSticker.image(.init(kind: "square", outline: true), width: 120, height: 120))
    #expect(Self.px(box, 0, 60)[3] == 255 && Self.px(box, 9, 60)[3] == 255 && Self.px(box, 11, 60)[3] == 0, "\(Self.px(box, 9, 60)) \(Self.px(box, 11, 60))")
    let tribox = try #require(ShapeSticker.image(.init(kind: "triangle", outline: true), width: 120, height: 120))
    #expect(Self.px(tribox, 60, 118)[3] == 255 && Self.px(tribox, 60, 80)[3] == 0, "the triangle's outline inside its box, hollow")
    // the rounded square's corner is cut
    let rounded = try #require(ShapeSticker.image(.init(kind: "rounded"), width: 120, height: 120))
    #expect(Self.px(rounded, 1, 1)[3] == 0 && Self.px(rounded, 60, 1)[3] == 255)
  }

  /// Added at the playhead for a sticker's 3 s in the middle, its box its kind's shape; white is no colour; a line has no
  /// outline; recoloured; not a kind there is: nothing.
  @Test func addedAndRecoloured() throws {
    var c = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 6.0]]], sourceLength: ["A": 9])
    let made = c.addShape(.init(kind: "arrow", outline: true, color: "#FF3B30"), at: 1)
    let i = try #require(made)
    let o = c.overlays[i]
    #expect(o.from == 1 && o.to == 4 && o.x == 0.5 && o.y == 0.5 && o.size == 0.45 && o.aspect == 2.5 && o.image == "")
    #expect(o.shape == .init(kind: "arrow", outline: true, color: "#ff3b30"))
    let lineMade = c.addShape(.init(kind: "line", outline: true, color: "#ffffff"), at: 0)
    let l = try #require(lineMade)
    #expect(c.overlays[l].shape == .init(kind: "line") && c.overlays[l].aspect == 12 && c.overlays[l].size == 0.6)
    let blue = c.setShapeColor(i, "#0A84FF"), again = c.setShapeColor(i, "#0a84ff")
    #expect(blue && !again && c.overlays[i].shape?.color == "#0a84ff", "the same colour again: no change")
    let white = c.setShapeColor(i, "#ffffff"), word = c.setShapeColor(i, "blue")
    #expect(white && !word && c.overlays[i].shape?.color == nil)
    let none = c.addShape(.init(kind: "hexagon"), at: 0)
    #expect(none == nil)
  }

  /// Saved and read back; a saved shape that isn't one is a sticker with no picture; the edit's overlay has it to draw.
  @Test func savedAndRead() throws {
    let edit: [String: Any] = ["pieces": [["clip": "A", "in": 0.0, "out": 6.0]]]
    var c = TimelineCut(edit: edit, sourceLength: ["A": 9])
    _ = c.addShape(.init(kind: "circle", outline: true, color: "#30d158"), at: 0)
    let out = c.apply(to: edit)
    let saved = try #require((out["overlays"] as? [[String: Any]])?.first)
    #expect(saved["shape"] as? [String: AnyHashable] == ["kind": "circle", "outline": true, "color": "#30d158"])
    #expect(saved["aspect"] as? Double == 1)
    let back = TimelineCut(edit: out, sourceLength: ["A": 9])
    #expect(back.overlays.first?.shape == .init(kind: "circle", outline: true, color: "#30d158"))
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: out))
    #expect(doc.overlays.first?.shape == .init(kind: "circle", outline: true, color: "#30d158"))
    #expect(c.overlay(0)?.shape?.kind == "circle")
    // an AI's slips: a shape with no box gets its kind's; a field of the wrong type is none, and the edit still opens
    var slips = out
    slips["overlays"] = [["image": "", "x": 0.5, "y": 0.5, "size": 0.3, "from": 0.0, "to": 1.0, "shape": ["kind": "line", "outline": 1, "color": 255]],
                         ["image": "", "x": 0.5, "y": 0.5, "size": 0.3, "from": 0.0, "to": 1.0, "aspect": -1.0, "shape": ["kind": "arrow"]],
                         ["image": "", "x": 0.5, "y": 0.5, "size": 0.3, "from": 0.0, "to": 1.0, "shape": "arrow"]]
    let read = TimelineCut(edit: slips, sourceLength: ["A": 9])
    #expect(read.overlays.map(\.aspect) == [12, 2.5, nil] && read.overlays[0].shape == .init(kind: "line"))
    let opened = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: slips))
    #expect(opened.overlays.map { $0.shape?.kind } == ["line", "arrow", nil])
    var odd = out
    odd["overlays"] = [["image": "", "x": 0.5, "y": 0.5, "size": 0.3, "from": 0.0, "to": 1.0, "shape": ["kind": "hexagon"]]]
    #expect(TimelineCut(edit: odd, sourceLength: ["A": 9]).overlays.first?.shape == nil)
  }
}

/// A red square in the middle of a blue photo, from 0.5 s: the same in a single frame, the whole saved video and a
/// chunked save.
@Suite(.media) struct ShapeStickersRenderTests {
  @Test func drawnInEverySave() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("shape-stickers-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let bg = root.appendingPathComponent("bg.png")
    try ClipOverlayRenderTests.writePhoto(bg, r: 0, g: 0, b: 1)
    let media = ["bg": bg]
    let start: [String: Any] = ["format": ["width": 180, "height": 320, "fps": 30], "pieces": [["clip": "bg", "in": 0.0, "out": 4.0, "pushIn": 0.0]]]
    var cut = TimelineCut(edit: start, photos: ["bg"])
    let made = cut.addShape(.init(kind: "square", color: "#ff0000"), at: 0.5)
    let j = try #require(made)
    #expect(cut.overlays[j].from == 0.5)
    cut.trimOverlayEnd(j, to: 1.5)
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: cut.apply(to: start)))
    let px = ShapeMaskTests.pixel, red = ClipOverlayRenderTests.red, blue = ClipOverlayRenderTests.blue
    // 0.35 of 180 wide: 63 px square in the middle, so (90, 160) is in it, (50, 160) isn't
    let before = try await Renderer(doc, media: media).frame(at: 0.2, scale: 1), on = try await Renderer(doc, media: media).frame(at: 1.0, scale: 1)
    #expect(blue(px(before, 90, 160)), "\(px(before, 90, 160))")
    #expect(red(px(on, 90, 160)) && red(px(on, 62, 132)) && blue(px(on, 50, 160)), "\(px(on, 90, 160)) \(px(on, 62, 132)) \(px(on, 50, 160))")
    let full = root.appendingPathComponent("full.mp4"), chunked = root.appendingPathComponent("chunked.mp4")
    var o = RenderOptions(); o.audio = false
    _ = try await Renderer(doc, media: media).render(to: full, options: o)
    _ = try await ChunkedRender.render(doc, media: media, to: chunked, chunkDir: root.appendingPathComponent("chunks"), workers: 1)
    for (name, url) in [("full render", full), ("chunked render", chunked)] {
      let f = try await KeyframeRenderTests.frame(url, at: 1.0), g = try await KeyframeRenderTests.frame(url, at: 0.2)
      #expect(red(px(f, 90, 160)) && blue(px(f, 50, 160)) && blue(px(g, 90, 160)), "\(name): \(px(f, 90, 160)) \(px(f, 50, 160)) \(px(g, 90, 160))")
    }
  }
}
