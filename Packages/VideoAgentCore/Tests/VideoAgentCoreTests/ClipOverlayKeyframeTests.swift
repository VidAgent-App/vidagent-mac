// Keyframes on an overlay: the diamond adds and takes off keyframes; moving, pinching, turning or fading it with the
// playhead elsewhere adds the next by itself; it moves between them (wholly off the frame too), in a single frame, the
// whole saved video and a chunked save; a split, a trim, Speed, Replace, Crop, Rotate and Overlay and Maintrack keep
// them where they belong; saved and read back.
import Testing
import Foundation
import CoreImage
@testable import VideoAgentCore

@Suite struct ClipOverlayKeyframeTests {
  /// A 10 s main track and a 4 s video overlay from 2 s (its footage 1…5), in the middle at 0.8 of the frame's width.
  static func cut() throws -> (TimelineCut, Int) {
    var c = TimelineCut(edit: ["format": ["width": 1080, "height": 1920], "pieces": [["clip": "A", "in": 0.0, "out": 10.0]]], sourceLength: ["A": 10, "V": 9])
    let made = c.addClipOverlay("V", length: 9, photo: false, aspect: 9.0 / 16, at: 2)
    let j = try #require(made)
    let r1 = c.trimClipOverlayStart(j, to: 2)
    let r2 = c.trimClipOverlayEnd(j, to: 6)
    #expect(r1 && r2)
    c.clipOverlays[j].a = 1; c.clipOverlays[j].b = 5
    return (c, j)
  }

  @Test func theDiamondAndTheFingers() throws {
    var (c, j) = try Self.cut()
    // a keyframe at its start, dragged off the frame's left
    #expect(c.canAddClipOverlayKeyframe(j, at: 2))
    let r3 = c.addClipOverlayKeyframe(j, at: 2)
    #expect(r3 && c.clipOverlays[j].keyframes.count == 1 && c.clipOverlays[j].keyframes[0].t == 1)
    #expect(c.clipOverlayKeyframe(j, at: 2.01) == 0 && !c.canAddClipOverlayKeyframe(j, at: 2))
    let r4 = c.placeClipOverlay(j, x: -0.5, y: 0.5, size: 0.8, rotate: 0, at: 2)
    #expect(r4 == .changed)
    #expect(c.clipOverlays[j].keyframes.count == 1 && c.clipOverlays[j].keyframes[0].x == -0.5 && c.clipOverlays[j].x == 0.5, "on its keyframe, not the whole overlay")
    // 0.2 s later, moved back into place: a keyframe added by itself
    let r5 = c.placeClipOverlay(j, x: 0.5, y: 0.5, size: 0.8, rotate: 0, at: 2.2)
    #expect(r5 == .changed)
    #expect(c.clipOverlays[j].keyframes.map(\.t) == [1, 1.2] && c.clipOverlays[j].keyframes[1].x == 0.5)
    // between: half way; before the first and after the last, theirs hold
    // (half way in time, the place slowing in: Original's, -0.5 + sin of a quarter turn)
    #expect(abs((c.clipOverlayPlace(j, at: 2.1)?.x ?? 9) - (-0.5 + sin(Double.pi / 4))) < 1e-9 && c.clipOverlayPlace(j, at: 1)?.x == -0.5 && c.clipOverlayPlace(j, at: 5)?.x == 0.5)
    // where it already is changes nothing and adds nothing
    let r6 = c.placeClipOverlay(j, x: 0.5, y: 0.5, size: 0.8, rotate: 0, at: 4)
    #expect(r6 == .unchanged && c.clipOverlays[j].keyframes.count == 2)
    // its Opacity at the playhead: a third keyframe
    let r7 = c.setClipOverlayOpacity(j, 0.4, at: 4)
    #expect(r7 == .changed && c.clipOverlays[j].keyframes.count == 3 && c.clipOverlayPlace(j, at: 4)?.opacity == 0.4)
    #expect(c.clipOverlays[j].opacity == nil, "its own Opacity isn't changed")
    // the diamond's −: off; the last one shown leaves it where it had it
    let r8 = c.removeClipOverlayKeyframe(j, at: 4)
    #expect(r8 && c.clipOverlays[j].keyframes.count == 2)
    let r9 = c.removeClipOverlayKeyframe(j, at: 2.2)
    let r10 = c.removeClipOverlayKeyframe(j, at: 2)
    #expect(r9 && r10)
    #expect(c.clipOverlays[j].keyframes.isEmpty && c.clipOverlays[j].x == -0.5, "left where its last keyframe had it")
    // with none, a change is the whole overlay's
    let r11 = c.placeClipOverlay(j, x: 0.3, y: 0.4, size: 0.5, rotate: 10, at: 3)
    #expect(r11 == .changed && c.clipOverlays[j].x == 0.3 && c.clipOverlays[j].keyframes.isEmpty)
  }

  @Test func editsKeepThemWhereTheyBelong() throws {
    var (c, j) = try Self.cut()
    _ = c.addClipOverlayKeyframe(j, at: 2)
    _ = c.placeClipOverlay(j, x: 0.1, y: 0.5, size: 0.4, rotate: 0, at: 5)          // footage 4
    #expect(c.clipOverlays[j].keyframes.map(\.t) == [1, 4])
    // saved and read back
    let e: [String: Any] = ["format": ["width": 1080, "height": 1920], "pieces": [["clip": "A", "in": 0.0, "out": 10.0]]]
    let out = c.apply(to: e), back = TimelineCut(edit: out, sourceLength: ["A": 10, "V": 9])
    #expect(back.clipOverlays[0].keyframes == c.clipOverlays[j].keyframes)
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: out))
    #expect(doc.clipOverlays[0].keyframes == c.clipOverlays[j].keyframes)
    #expect(abs(doc.clipOverlays[0].placed(at: 3.5).x - (0.5 - 0.4 * sin(Double.pi / 4))) < 1e-6 && abs(doc.clipOverlays[0].placed(at: 3.5).size - (TimelineCut.clipOverlayStart + 0.4) / 2) < 1e-6)   // (halfway from its starting size)
    // a split: each half moves as the whole did
    var split = c
    let r12 = split.splitClipOverlay(j, at: 3.5)
    let right = try #require(r12)
    for t in [2.5, 3.4, 3.6, 4.5] {
      let half = t < 3.5 ? j : right
      #expect(abs((split.clipOverlayPlace(half, at: t)?.x ?? 9) - (c.clipOverlayPlace(j, at: t)?.x ?? 0)) < 1e-6, "at \(t)")
    }
    // twice as fast: the same footage moments, so it gets there in half the time
    var fast = c
    _ = fast.setClipOverlaySpeed(j, 2)
    #expect(abs((fast.clipOverlayPlace(j, at: 3.5)?.x ?? 9) - 0.1) < 1e-6, "footage 4 at 3.5 s")
    // a trim hides and keeps them
    var trimmed = c
    _ = trimmed.trimClipOverlayEnd(j, to: 4)
    #expect(trimmed.clipOverlays[j].keyframes.count == 2 && trimmed.clipOverlays[j].shownKeyframes.count == 1)
    // Rotate turns every keyframe too; Crop to half its width halves their sizes
    var turned = c
    turned.turnClipOverlay(j)
    #expect(turned.clipOverlays[j].keyframes.allSatisfy { $0.rotate == 90 })
    var cropped = c
    cropped.setClipOverlayCrop(j, CGRect(x: 0, y: 0, width: 540, height: 1920), whole: CGSize(width: 1080, height: 1920))
    #expect(abs((cropped.clipOverlays[j].keyframes[1].zoom ?? 0) - 0.2) < 1e-6)
  }

  /// A photo overlay's keyframes are seconds into it: trimming its start keeps them where they were on it.
  @Test func aPhotosKeyframesStayOnItWhenItsTrimmed() throws {
    var c = TimelineCut(edit: ["format": ["width": 1080, "height": 1920], "pieces": [["clip": "A", "in": 0.0, "out": 10.0]]], photos: ["P"], sourceLength: ["A": 10])
    let made = c.addClipOverlay("P", length: 3, photo: true, at: 2)
    let j = try #require(made)
    _ = c.addClipOverlayKeyframe(j, at: 2)
    _ = c.placeClipOverlay(j, x: 0.9, y: 0.5, size: 0.8, rotate: 0, at: 4.5)
    let before = (0..<5).map { c.clipOverlayPlace(j, at: 3 + Double($0) * 0.4)?.x ?? 9 }
    _ = c.trimClipOverlayStart(j, to: 2.5)
    let after = (0..<5).map { c.clipOverlayPlace(j, at: 3 + Double($0) * 0.4)?.x ?? 9 }
    #expect(zip(before, after).allSatisfy { abs($0 - $1) < 1e-6 }, "\(before) \(after)")
  }

  /// A photo's keyframes are seconds into it, counted from its start: one saved with an `in` is read with its
  /// keyframes from there, as the render draws it; a split photo's second half lifted keeps its motion where it was.
  @Test func aPhotosSecondsCountFromItsStart() throws {
    let e: [String: Any] = ["format": ["width": 1080, "height": 1920], "pieces": [["clip": "A", "in": 0.0, "out": 10.0]],
                            "clipOverlays": [["clip": "P", "in": 1.0, "out": 4.0, "from": 2.0, "x": 0.5, "y": 0.5, "size": 0.5,
                                              "keyframes": [["t": 1.0, "x": 0.2], ["t": 4.0, "x": 0.8]]]]]
    let c = TimelineCut(edit: e, photos: ["P"], sourceLength: ["A": 10])
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: e))
    for t in [2.0, 3.5, 4.99] {
      #expect(abs((c.clipOverlayPlace(0, at: t)?.x ?? 9) - doc.clipOverlays[0].placed(at: t).x) < 1e-6, "at \(t)")
    }
    // written back from 0, it draws the same
    let again = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: c.apply(to: e)))
    #expect(abs(again.clipOverlays[0].placed(at: 3.5).x - doc.clipOverlays[0].placed(at: 3.5).x) < 1e-6)
    // a 6 s photo split at 2 s, its second half keyframed, lifted (a clip after it, so it stays where it was): the same
    // motion at the same moments
    var split = TimelineCut(edit: ["format": ["width": 1080, "height": 1920],
                                   "pieces": [["clip": "A", "in": 0.0, "out": 4.0], ["clip": "P", "in": 0.0, "out": 6.0, "pushIn": 0.0], ["clip": "A", "in": 4.0, "out": 8.0]]],
                            photos: ["P"], sourceLength: ["A": 10])
    let didSplit = split.split(at: 6)
    #expect(didSplit)
    split.pieces[2].keyframes = [EditDocument.Keyframe(t: 2.5, x: -54), EditDocument.Keyframe(t: 5, x: 54)]
    let before = (0..<4).map { split.transform(2, at: 6.5 + Double($0) * 0.8)?.x ?? 0 }
    let made = split.movePieceToOverlay(2, upright: CGSize(width: 1080, height: 1920))
    let j = try #require(made)
    let after = (0..<4).map { ((split.clipOverlayPlace(j, at: 6.5 + Double($0) * 0.8)?.x ?? 9) - 0.5) * 1080 }
    #expect(zip(before, after).allSatisfy { abs($0 - $1) < 0.01 }, "\(before) \(after)")
  }

  /// A keyframed clip lifted onto the lane moves the same: each value in the overlay's terms; and back again.
  @Test func overlayAndMaintrackCarryTheMotion() throws {
    let e = ClipOverlaySwitchTests.edit(["keyframes": [["t": 2.0, "x": 108.0, "zoom": 0.5], ["t": 5.0, "x": -108.0, "zoom": 1.0]]])
    var c = TimelineCut(edit: e, sourceLength: ["A": 9, "B": 9, "C": 9])
    let made = c.movePieceToOverlay(1, upright: ClipOverlaySwitchTests.wide)
    let j = try #require(made)
    let k = c.clipOverlays[j].keyframes
    #expect(k.map(\.t) == [2, 5] && k[0].x == 0.6 && k[0].zoom == 0.5 && k[1].x == 0.4 && k[1].zoom == 1, "\(k)")
    let mid = try #require(c.clipOverlayPlace(j, at: 5.5))
    #expect(abs(mid.x - 0.5) < 1e-9 && abs(mid.size - 0.75) < 1e-9)
    let down = c.moveOverlayToMainTrack(j, upright: ClipOverlaySwitchTests.wide)
    let i = try #require(down)
    #expect(c.pieces[i].keyframes.map(\.x) == [108, -108] && c.pieces[i].keyframes.map(\.zoom) == [0.5, 1])
  }
}

@Suite(.media) struct ClipOverlayKeyframeRenderTests {
  /// The saved video: an overlay keyframed from off the frame's left to the middle draws there, in a single frame, the
  /// whole saved video and a chunked save; a frame between draws it between; its chunks differ where it moves.
  @Test func anOverlayMovesBetweenItsKeyframes() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("overlay-keyframes-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let bg = root.appendingPathComponent("bg.png"), photo = root.appendingPathComponent("p.png")
    try ClipOverlayRenderTests.writePhoto(bg, r: 0, g: 0, b: 1)
    try ClipOverlayRenderTests.writePhoto(photo, r: 0, g: 1, b: 0)
    let media = ["bg": bg, "p": photo]
    // a green photo half the frame's width, from 0.5 s for 1 s: off the left at its start, in the middle a second later
    let moving: [String: Any] = ["clip": "p", "in": 0.0, "out": 1.0, "from": 0.5, "x": 0.5, "y": 0.5, "size": 0.5,
                                 "keyframes": [["t": 0.0, "x": -0.5], ["t": 1.0, "x": 0.5]]]
    let doc = try ClipOverlayRenderTests.doc(moving)
    let px = ShapeMaskTests.pixel, green = ClipOverlayRenderTests.green, blue = ClipOverlayRenderTests.blue
    let r = Renderer(doc, media: media)
    // its start: wholly off the frame
    let start = try await r.frame(at: 0.5, scale: 1)
    #expect(blue(px(start, 20, 160)) && blue(px(start, 90, 160)), "it should be off the frame")
    // half way (x 0): its right half on the frame's left
    let half = try await r.frame(at: 1.0, scale: 1)
    #expect(green(px(half, 20, 160)) && blue(px(half, 120, 160)), "half way: \(px(half, 20, 160)) \(px(half, 120, 160))")
    // near its end: in the middle
    let end = try await r.frame(at: 1.46, scale: 1)
    #expect(green(px(end, 90, 160)) && blue(px(end, 20, 160)), "near the end: \(px(end, 90, 160))")
    // the saved video, whole and in chunks
    let full = root.appendingPathComponent("full.mp4"), chunked = root.appendingPathComponent("chunked.mp4")
    var o = RenderOptions(); o.audio = false
    _ = try await Renderer(doc, media: media).render(to: full, options: o)
    _ = try await ChunkedRender.render(doc, media: media, to: chunked, chunkDir: root.appendingPathComponent("chunks"), workers: 1)
    for (name, url) in [("full render", full), ("chunked render", chunked)] {
      let f = try await KeyframeRenderTests.frame(url, at: 1.0)
      #expect(green(px(f, 20, 160)) && blue(px(f, 120, 160)), "\(name): \(px(f, 20, 160)) \(px(f, 120, 160))")
    }
    // chunk keys: the frames it moves on differ; one without keyframes keeps the key it had
    let resolved = doc.resolvingPhotos(media)
    func key(_ d: EditDocument, _ frame: Int) -> String { ChunkedRender.descriptor(d, renderer: Renderer(d, media: media), frame: frame, graphicsKey: "") }
    #expect(key(resolved, 20) != key(resolved, 30))
    var still = moving; still["keyframes"] = nil
    let plain = try ClipOverlayRenderTests.doc(still).resolvingPhotos(media)
    #expect(key(plain, 30).contains("|co:p@0.500:0.5,0.5,0.5,0.0,false,1.0,"), "\(key(plain, 30))")
  }
}
