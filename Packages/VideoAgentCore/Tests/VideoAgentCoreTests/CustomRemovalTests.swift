// Custom removal alone: a clip's or an overlay's Remove BG with `cutout: "custom"` keeps nothing but what its strokes
// keep (Brush and Quick brush keep, Erase and Quick erase take back), with no cut-out made; until a stroke keeps
// something the picture shows whole. Saved and read back as it was; in the saved video a clip's kept part shows over what
// goes behind it and an overlay's over the main track, in a single frame, the whole video and a chunked save; Auto with
// strokes is as before.
import Testing
import Foundation
import CoreImage
@testable import VideoAgentCore

@Suite struct CustomRemovalTests {
  /// Quick brush down the frame's left third (what it snapped to), as when brushing one building.
  static let building = EditDocument.Stroke(id: "b1", t: 0, size: 0.05, points: [[0.15, 0.2], [0.15, 0.8]],
                                            fill: [[[0.0, 0.0], [0.33, 0.0], [0.33, 1.0], [0.0, 1.0]]])
  static func look(_ strokes: [EditDocument.Stroke]?) -> EditDocument.ClipBackground {
    var l = EditDocument.ClipBackground(background: "#000000", cutout: Cutout.custom)
    l.strokes = strokes
    return l
  }
  static let ctx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
  /// The mask's grey at (x, y), shares of the frame (y down).
  static func grey(_ m: CIImage, _ x: Double, _ y: Double) -> Int {
    let e = m.extent
    var px = [UInt8](repeating: 0, count: 4)
    ctx.render(m, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: e.minX + x * e.width, y: e.maxY - y * e.height - 1, width: 1, height: 1),
               format: .RGBA8, colorSpace: nil)
    return Int(px[0])
  }

  @Test func nothingKeptButWhatsBrushed() throws {
    let frame = CGRect(x: 0, y: 0, width: 180, height: 320)
    #expect(Cutout.isCustom(Self.look(nil)) && !Cutout.isCustom(EditDocument.ClipBackground(background: "#000000")) && !Cutout.isCustom(nil))
    // nothing brushed, or only taken away: nothing's cut out yet (the picture whole)
    #expect(Cutout.customMask(Self.look(nil), frame: frame, at: 0) { _ in nil } == nil)
    var erase = Self.building; erase.erase = true
    #expect(Cutout.customMask(Self.look([erase]), frame: frame, at: 0) { _ in nil } == nil)
    // a building brushed: kept there, nothing anywhere else
    let m = try #require(Cutout.customMask(Self.look([Self.building]), frame: frame, at: 0) { _ in nil })
    #expect(m.extent == frame)
    #expect(Self.grey(m, 0.15, 0.5) > 240 && Self.grey(m, 0.6, 0.5) < 15 && Self.grey(m, 0.9, 0.1) < 15)
    // then part of it taken back with Erase: gone there, the rest kept
    let rub = EditDocument.Stroke(id: "e1", t: 0, erase: true, size: 0.2, points: [[0.15, 0.1], [0.15, 0.3]])
    let n = try #require(Cutout.customMask(Self.look([Self.building, rub]), frame: frame, at: 0) { _ in nil })
    #expect(Self.grey(n, 0.15, 0.2) < 15 && Self.grey(n, 0.15, 0.7) > 240)
    // a Brush stroke's dab is round on a frame of any shape (drawn on the frame's own): 18 px round on a 180 px wide frame,
    // so 9 px out it's kept either way and 22 px out it isn't, sideways or down (an oval as tall as the frame's shape
    // would reach 32 px down)
    let dab = EditDocument.Stroke(id: "d1", t: 0, size: 0.2, points: [[0.5, 0.5]])
    let d = try #require(Cutout.customMask(Self.look([dab]), frame: frame, at: 0) { _ in nil })
    #expect(Self.grey(d, 0.5 + 0.05, 0.5) > 200 && Self.grey(d, 0.5, 0.5 + 0.05 * 180 / 320) > 200)
    #expect(Self.grey(d, 0.5 + 0.12, 0.5) < 60 && Self.grey(d, 0.5, 0.5 + 0.12 * 180 / 320) < 60,
            "\(Self.grey(d, 0.5 + 0.12, 0.5)) \(Self.grey(d, 0.5, 0.5 + 0.12 * 180 / 320))")
  }

  /// Freeze on a clip with Custom removal alone: the still keeps it, its strokes where they were painted (Auto's still is
  /// cut out by Auto, as before).
  @Test func aFreezeKeepsIt() throws {
    let e: [String: Any] = ["format": ["width": 1080, "height": 1920], "pieces": [["clip": "V", "in": 0.0, "out": 4.0]]]
    var c = TimelineCut(edit: e, sourceLength: ["V": 9])
    c.setBackground(0, Self.look([Self.building]))
    let made = c.freeze(0, at: 1, still: "freeze-1", upright: CGSize(width: 1080, height: 1920), frame: CGSize(width: 1080, height: 1920))
    let k = try #require(made)
    #expect(c.pieces[k].photo && c.pieces[k].background == Self.look([Self.building]))
    var auto = TimelineCut(edit: e, sourceLength: ["V": 9])
    auto.setBackground(0, EditDocument.ClipBackground(background: "#000000", cutout: "hd", strokes: [Self.building]))
    let frozen = auto.freeze(0, at: 1, still: "freeze-1", upright: CGSize(width: 1080, height: 1920), frame: CGSize(width: 1080, height: 1920))
    let a = try #require(frozen)
    #expect(auto.pieces[a].background?.cutout == nil && auto.pieces[a].background?.strokes == nil)
  }

  @Test func savedAsItWas() throws {
    let e: [String: Any] = ["format": ["width": 1080, "height": 1920], "pieces": [["clip": "P", "in": 0.0, "out": 3.0]]]
    var c = TimelineCut(edit: e, photos: ["P", "Q"])
    c.setBackground(0, Self.look([Self.building]))
    let made = c.addClipOverlay("Q", length: 3, photo: true, at: 0)
    let j = try #require(made)
    c.setClipOverlayBackground(j, Self.look([Self.building]))
    let out = c.apply(to: e)
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: out))
    #expect(doc.pieces[0].background?.cutout == "custom" && doc.clipOverlays[0].background?.cutout == "custom")
    let back = TimelineCut(edit: out, photos: ["P", "Q"])
    #expect(back.pieces[0].background == Self.look([Self.building]) && back.clipOverlays[0].background == Self.look([Self.building]))
  }
}

@Suite(.media) struct CustomRemovalRenderTests {
  /// A clip's: its left third kept over what goes behind it (green), the rest taken away; an overlay's: its left third kept
  /// over the main track (blue), the rest showing it. The same in a single frame, the whole saved video and a chunked
  /// save; nothing brushed, both whole.
  @Test func onlyWhatsBrushedIsKept() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("custom-removal-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let red = root.appendingPathComponent("red.png"), blue = root.appendingPathComponent("blue.png")
    try ClipOverlayRenderTests.writePhoto(red, r: 1, g: 0, b: 0)
    try ClipOverlayRenderTests.writePhoto(blue, r: 0, g: 0, b: 1)
    let media = ["red": red, "blue": blue]
    let kept = try JSONSerialization.jsonObject(with: JSONEncoder().encode(CustomRemovalTests.look([CustomRemovalTests.building])))
    var none = try JSONSerialization.jsonObject(with: JSONEncoder().encode(CustomRemovalTests.look(nil))) as! [String: Any]
    none["strokes"] = nil
    func edit(piece: Any?, overlay: Any?) throws -> EditDocument {
      var first: [String: Any] = ["clip": "red", "in": 0.0, "out": 1.0, "pushIn": 0.0]
      if var p = piece as? [String: Any] { p["background"] = "#00ff00"; first["background"] = p }
      var o: [String: Any] = ["clip": "red", "in": 0.0, "out": 1.0, "from": 1.0, "x": 0.5, "y": 0.5, "size": 1.0]
      if let overlay { o["background"] = overlay }
      return try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: [
        "format": ["width": 180, "height": 320, "fps": 30],
        "pieces": [first, ["clip": "blue", "in": 0.0, "out": 1.0, "pushIn": 0.0]], "clipOverlays": [o]]))
    }
    let px = ShapeMaskTests.pixel, isRed = ClipOverlayRenderTests.red, isBlue = ClipOverlayRenderTests.blue, isGreen = ClipOverlayRenderTests.green
    // the red photo fills the 180 × 320 frame
    let doc = try edit(piece: kept, overlay: kept)
    let r = Renderer(doc, media: media)
    let clipFrame = try await r.frame(at: 0.5, scale: 1), overlayFrame = try await r.frame(at: 1.5, scale: 1)
    #expect(isRed(px(clipFrame, 30, 160)) && isGreen(px(clipFrame, 120, 160)) && isGreen(px(clipFrame, 170, 20)), "the clip's: \(px(clipFrame, 30, 160)) \(px(clipFrame, 120, 160))")
    #expect(isRed(px(overlayFrame, 30, 160)) && isBlue(px(overlayFrame, 120, 160)), "the overlay's: \(px(overlayFrame, 30, 160)) \(px(overlayFrame, 120, 160))")
    // nothing brushed yet: whole
    let whole = Renderer(try edit(piece: none, overlay: none), media: media)
    let wholeClip = try await whole.frame(at: 0.5, scale: 1), wholeOverlay = try await whole.frame(at: 1.5, scale: 1)
    #expect(isRed(px(wholeClip, 120, 160)) && isRed(px(wholeOverlay, 120, 160)))
    let full = root.appendingPathComponent("full.mp4"), chunked = root.appendingPathComponent("chunked.mp4")
    var o = RenderOptions(); o.audio = false
    _ = try await Renderer(doc, media: media).render(to: full, options: o)
    _ = try await ChunkedRender.render(doc, media: media, to: chunked, chunkDir: root.appendingPathComponent("chunks"), workers: 1)
    for (name, url) in [("full render", full), ("chunked render", chunked)] {
      let a = try await KeyframeRenderTests.frame(url, at: 0.5), b = try await KeyframeRenderTests.frame(url, at: 1.5)
      #expect(isRed(px(a, 30, 160)) && isGreen(px(a, 120, 160)) && isRed(px(b, 30, 160)) && isBlue(px(b, 120, 160)),
              "\(name): \(px(a, 30, 160)) \(px(a, 120, 160)) \(px(b, 30, 160)) \(px(b, 120, 160))")
    }
    // a photo Auto finds nothing in: its strokes on nothing, Auto's way otherwise
    var auto = kept as! [String: Any]; auto["cutout"] = nil
    let nothing = Renderer(try edit(piece: auto, overlay: nil), media: media)
    nothing.setTestMask { _ in nil }
    let street = try await nothing.frame(at: 0.5, scale: 1)
    #expect(isRed(px(street, 30, 160)) && isGreen(px(street, 120, 160)), "\(px(street, 30, 160)) \(px(street, 120, 160))")
    var plainAuto = auto; plainAuto["strokes"] = nil
    let unbrushed = Renderer(try edit(piece: plainAuto, overlay: nil), media: media)
    unbrushed.setTestMask { _ in nil }
    let wholeStreet = try await unbrushed.frame(at: 0.5, scale: 1)
    #expect(isRed(px(wholeStreet, 120, 160)), "nothing brushed and nothing stands out: whole")
    // a chunk's key changes with what's brushed
    let resolved = doc.resolvingPhotos(media), plain = try edit(piece: none, overlay: none).resolvingPhotos(media)
    func key(_ d: EditDocument, _ f: Int) -> String { ChunkedRender.descriptor(d, renderer: Renderer(d, media: media), frame: f, graphicsKey: "") }
    #expect(key(resolved, 15) != key(plain, 15) && key(resolved, 45) != key(plain, 45))
  }
}
