// Remove BG on an overlay: its cut-out is saved on the overlay (`background`), kept through a split and a duplicate,
// dropped by Replace (it was the old picture's), carried by Overlay and Maintrack; and the saved video cuts the overlay's
// own picture out with its masks made ahead, what's taken away showing the main track under it, in a single frame, the
// whole video and a chunked save, a chunk drawn again when it changes.
import Testing
import Foundation
import CoreImage
@testable import VideoAgentCore

@Suite struct ClipOverlayRemoveBGTests {
  static let look = EditDocument.ClipBackground(background: "#000000", subject: "person",
                                                strokes: [EditDocument.Stroke(id: "s1", t: 1.2, size: 0.05, points: [[0.2, 0.3], [0.25, 0.35]])])

  @Test func itsCutOutIsSavedAndFollowsTheOverlay() throws {
    let e: [String: Any] = ["format": ["width": 1080, "height": 1920], "pieces": [["clip": "A", "in": 0.0, "out": 6.0]]]
    var c = TimelineCut(edit: e, sourceLength: ["A": 9, "V": 9])
    let made = c.addClipOverlay("V", length: 4, photo: false, aspect: 9.0 / 16, at: 1)
    let j = try #require(made)
    c.setClipOverlayBackground(j, Self.look)
    #expect(c.clipOverlay(j)?.background == Self.look && c.clipOverlay(j)?.cutout == Self.look)
    // saved and read back
    let out = c.apply(to: e)
    let saved = try #require((out["clipOverlays"] as? [[String: Any]])?.first)
    #expect(saved["background"] != nil)
    let back = TimelineCut(edit: out, sourceLength: ["A": 9, "V": 9])
    #expect(back.clipOverlays[0].background == Self.look)
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: out))
    #expect(doc.clipOverlays.first?.background == Self.look)
    // a split's halves and a duplicate keep it
    var split = c
    let right = split.splitClipOverlay(j, at: 3)
    #expect(right.map { split.clipOverlays[$0].background } == Self.look && split.clipOverlays[j].background == Self.look)
    var copied = c
    let copy = copied.duplicateClipOverlay(j)
    #expect(copy.map { copied.clipOverlays[$0].background } == Self.look)
    // Replace: another picture, so its cut-out goes
    var replaced = c
    let swapped = replaced.replaceClipOverlay(j, with: "W", length: 5, photo: false, aspect: 9.0 / 16, was: 9.0 / 16)
    #expect(swapped && replaced.clipOverlays[j].background == nil)
    // off cuts nothing out; none at all is no field
    c.setClipOverlayBackground(j, EditDocument.ClipBackground(off: true))
    #expect(c.clipOverlay(j)?.cutout == nil)
    c.setClipOverlayBackground(j, nil)
    #expect((c.apply(to: e)["clipOverlays"] as? [[String: Any]])?.first?["background"] == nil)
  }

  /// The render's stamp (what a kept render is made from) has an overlay's masks and strokes' tracks once it's cut out, so
  /// a render made before they were is made again when they arrive.
  @Test func itsMasksAreAmongWhatTheRenderIsMadeFrom() throws {
    func doc(_ cut: Bool) throws -> EditDocument {
      var o: [String: Any] = ["clip": "v", "in": 0.0, "out": 1.0, "from": 0.0, "x": 0.5, "y": 0.5, "size": 0.5]
      if cut { o["background"] = ["strokes": [["id": "s1", "t": 0.5, "size": 0.05, "points": [[0.2, 0.2]]]]] }
      return try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: ["pieces": [["clip": "A", "in": 0.0, "out": 2.0]], "clipOverlays": [o]]))
    }
    let dir = URL(fileURLWithPath: "/tmp")
    let media = ["A": dir.appendingPathComponent("a.mov"), "v": dir.appendingPathComponent("v.mov"),
                 "cutout:v:auto:auto_0_2000": dir.appendingPathComponent("m.vamask"), "stroke:v:s1": dir.appendingPathComponent("s1.vastroke")]
    let with = MediaFingerprint.referencedMedia(try doc(true), media: media), without = MediaFingerprint.referencedMedia(try doc(false), media: media)
    #expect(with["cutout:v:auto:auto_0_2000"] != nil && with["stroke:v:s1"] != nil)
    #expect(without["cutout:v:auto:auto_0_2000"] == nil && without["stroke:v:s1"] == nil)
  }

  /// A clip cut out on the main track, then lifted; its cut-out (its strokes too) goes up with
  /// it, and back down with Maintrack.
  @Test func overlayAndMaintrackCarryIt() throws {
    var e = ClipOverlaySwitchTests.edit()
    var pieces = e["pieces"] as! [[String: Any]]
    pieces[0]["background"] = TimelineCut.encode(Self.look)
    e["pieces"] = pieces
    var c = TimelineCut(edit: e, sourceLength: ["A": 9, "B": 9, "C": 9])
    #expect(!c.leftOffOverlay(0).contains("Remove BG"))
    let made = c.movePieceToOverlay(0, upright: ClipOverlaySwitchTests.wide)
    let j = try #require(made)
    #expect(c.clipOverlays[j].background == Self.look)
    let down = c.moveOverlayToMainTrack(j, upright: ClipOverlaySwitchTests.wide)
    let k = try #require(down)
    #expect(c.pieces[k].background == Self.look)
  }
}

@Suite(.media) struct ClipOverlayRemoveBGRenderTests {
  /// A mask file for `clip`'s source seconds 0…2.2 at 30 frames a second, keeping its left half.
  static func leftHalfMask(_ url: URL, w: Int = 90, h: Int = 160) throws {
    let writer = try MaskFile.Writer(url, w: w, h: h)
    var bytes = [UInt8](repeating: 0, count: w * h)
    for y in 0..<h { for x in 0..<(w / 2) { bytes[y * w + x] = 255 } }
    for f in 0...66 { try writer.add(bytes, time: Double(f) / 30) }
    try writer.finish()
  }

  @Test func anOverlayCutOutShowsTheMainTrackWhereItsTakenAway() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("overlay-cutout-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let bg = root.appendingPathComponent("bg.png"), video = root.appendingPathComponent("v.mov"), mask = root.appendingPathComponent("auto_0_2200.vamask")
    try ClipOverlayRenderTests.writePhoto(bg, r: 0, g: 0, b: 1)
    try await KeyframeRenderTests.writeClip(video)              // red, a white square at its top left
    try Self.leftHalfMask(mask)
    let media = ["bg": bg, "v": video, Cutout.mediaKey(clip: "v", kind: "auto", name: "auto_0_2200"): mask]
    // half the frame's width, in the middle, from 0.5 s to 1.5 s: its box is x 45…135, y 80…240
    let over: [String: Any] = ["clip": "v", "in": 0.2, "out": 1.2, "from": 0.5, "x": 0.5, "y": 0.5, "size": 0.5]
    var cut = over; cut["background"] = ["background": "#00ff00"]          // (what goes behind a piece isn't drawn on an overlay)
    let px = ShapeMaskTests.pixel, red = ClipOverlayRenderTests.red, white = ClipOverlayRenderTests.white, blue = ClipOverlayRenderTests.blue
    func frame(_ o: [String: Any], at t: Double) async throws -> CGImage { try await Renderer(try ClipOverlayRenderTests.doc(o), media: media).frame(at: t, scale: 1) }
    let whole = try await frame(over, at: 1.0), cutOut = try await frame(cut, at: 1.0)
    #expect(red(px(whole, 120, 220)) && red(px(whole, 60, 220)), "without Remove BG it's whole")
    // its left half kept, its right half taken away: the main track's blue there, not the green a piece would have behind
    #expect(red(px(cutOut, 60, 220)) && white(px(cutOut, 60, 95)), "its left half: \(px(cutOut, 60, 220))")
    #expect(blue(px(cutOut, 120, 220)) && blue(px(cutOut, 120, 95)), "its right half shows the main track: \(px(cutOut, 120, 220))")
    #expect(blue(px(cutOut, 10, 10)), "round it as before")
    // switched off: whole again
    var off = cut; off["background"] = ["off": true]
    #expect(red(px(try await frame(off, at: 1.0), 120, 220)))
    // the saved video, whole and in chunks
    let doc = try ClipOverlayRenderTests.doc(cut)
    let full = root.appendingPathComponent("full.mp4"), chunked = root.appendingPathComponent("chunked.mp4")
    var o = RenderOptions(); o.audio = false
    _ = try await Renderer(doc, media: media).render(to: full, options: o)
    _ = try await ChunkedRender.render(doc, media: media, to: chunked, chunkDir: root.appendingPathComponent("chunks"), workers: 1)
    for (name, url) in [("full render", full), ("chunked render", chunked)] {
      let f = try await KeyframeRenderTests.frame(url, at: 1.0)
      #expect(red(px(f, 60, 220)) && blue(px(f, 120, 220)) && blue(px(f, 10, 10)), "\(name): \(px(f, 60, 220)) \(px(f, 120, 220))")
    }
    // a chunk is drawn again when it's cut out; a frame it isn't on keeps its key
    let resolved = doc.resolvingPhotos(media), plain = try ClipOverlayRenderTests.doc(over).resolvingPhotos(media)
    func key(_ d: EditDocument, _ frame: Int, _ m: [String: URL]) -> String { ChunkedRender.descriptor(d, renderer: Renderer(d, media: m), frame: frame, graphicsKey: "") }
    #expect(key(resolved, 30, media) != key(plain, 30, media))
    #expect(key(resolved, 6, media) == key(plain, 6, media))
    // its masks are among what the chunk is made from (their files' fingerprints are in its key), only while it shows
    let maskKey = Cutout.mediaKey(clip: "v", kind: "auto", name: "auto_0_2200")
    #expect(ChunkedRender.sourceDependencies(resolved, renderer: Renderer(resolved, media: media), at: 1.0).contains(maskKey))
    #expect(!ChunkedRender.sourceDependencies(resolved, renderer: Renderer(resolved, media: media), at: 0.2).contains(maskKey))
    #expect(!ChunkedRender.sourceDependencies(plain, renderer: Renderer(plain, media: media), at: 1.0).contains(maskKey))
  }
}
