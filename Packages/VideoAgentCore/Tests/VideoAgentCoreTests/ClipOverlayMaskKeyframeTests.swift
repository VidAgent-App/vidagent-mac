// Keyframes on an overlay's Mask, as a main-track clip's: its place, size, turn, feather and corners go on the overlay's
// keyframes (on the one under the playhead, on one added there between them, or the whole overlay's with none showing),
// moving between them with the keyframes' graph; which shape and Invert stay the whole overlay's; split, Freeze, the last
// keyframe off, Replace, Overlay and Maintrack carry them; saved and read back by the editor and the renderer's document;
// and the saved video draws the mask in two places at two moments, in a single frame, the whole video and a chunked save.
import Testing
import Foundation
import CoreImage
@testable import VideoAgentCore

@Suite struct ClipOverlayMaskKeyframeTests {
  typealias M = EditDocument.ShapeMask
  static let e: [String: Any] = ["format": ["width": 1080, "height": 1920], "pieces": [["clip": "A", "in": 0.0, "out": 6.0]]]
  static let circle = M(kind: "circle", x: -0.25, w: 0.4, h: 0.3)

  /// A cut with one 4 s video overlay from 1 s, a circle on its left, keyframes at 1 s and 4 s of the timeline.
  static func keyed() throws -> (TimelineCut, Int) {
    var c = TimelineCut(edit: e, sourceLength: ["A": 9, "V": 9, "W": 9])
    let made = c.addClipOverlay("V", length: 4, photo: false, aspect: 9.0 / 16, at: 1)
    let j = try #require(made)
    #expect(c.setClipOverlayMask(j, circle, at: 1) == .changed)
    #expect(c.addClipOverlayKeyframe(j, at: 1) && c.addClipOverlayKeyframe(j, at: 4))
    return (c, j)
  }

  /// A change at a keyframe goes on it; between keyframes one is added there; the overlay's own mask stays; the renderer's
  /// document reads the same moving mask.
  @Test func itsMaskGoesOnItsKeyframes() throws {
    var (c, j) = try Self.keyed()
    #expect(!c.clipOverlays[j].keyframes.contains { $0.mask != nil }, "not keyframed until it's changed on a keyframe")
    var right = Self.circle; right.x = 0.25; right.w = 0.6; right.rotate = 30; right.feather = 40
    #expect(c.setClipOverlayMask(j, right, at: 4) == .changed)
    #expect(c.clipOverlays[j].keyframes.count == 2 && c.clipOverlays[j].keyframes.allSatisfy { $0.mask != nil }, "every keyframe holds one the first time")
    #expect(c.clipOverlays[j].mask == Self.circle, "the overlay's own stays")
    #expect(c.clipOverlayMask(j, at: 1)?.x == -0.25 && c.clipOverlayMask(j, at: 4)?.x == 0.25)
    let mid = try #require(c.clipOverlayMask(j, at: 2.5))
    #expect(abs((mid.x ?? 0) - 0) < 1e-6 && abs((mid.w ?? 0) - 0.5) < 1e-6 && abs((mid.rotate ?? 0) - 15) < 1e-6 && abs((mid.feather ?? 0) - 20) < 1e-6, "halfway: \(mid)")
    #expect(c.clipOverlayMask(j, at: 0.5)?.x == -0.25 && c.clipOverlayMask(j, at: 5.5)?.x == 0.25, "held outside them")
    #expect(c.setClipOverlayMask(j, right, at: 4) == .unchanged, "the same mask changes nothing")
    // the keyframes' graph: Ease in holds back the start of the change, as with its place
    var eased = c
    eased.clipOverlays[j].keyframes[0].ease = EditDocument.KeyframeEase(kind: "easeIn")
    let slow = try #require(eased.clipOverlayMask(j, at: 1.75)?.x), even = try #require(c.clipOverlayMask(j, at: 1.75)?.x)
    #expect(slow < even - 0.01, "the graph shapes the mask's move too: \(slow) vs \(even)")
    // saved, read back by the editor and by the renderer's document
    let out = c.apply(to: Self.e)
    let saved = try #require((out["clipOverlays"] as? [[String: Any]])?.first)
    #expect(((saved["keyframes"] as? [[String: Any]])?.last?["mask"] as? [String: Any])?["x"] as? Double == 0.25)
    let back = TimelineCut(edit: out, sourceLength: ["A": 9, "V": 9])
    #expect(back.clipOverlayMask(0, at: 2.5) == mid)
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: out))
    #expect(doc.clipOverlays[0].mask(atSource: 1.5) == c.clipOverlays[j].mask(atSource: 1.5))
    // between keyframes a change adds one there, holding what showed but the number that moved
    var lower = mid; lower.y = 0.2
    #expect(c.setClipOverlayMask(j, lower, at: 2.5) == .changed && c.clipOverlays[j].keyframes.count == 3)
    #expect(c.clipOverlayMask(j, at: 2.5)?.y == 0.2 && abs((c.clipOverlayMask(j, at: 2.5)?.x ?? 1) - 0) < 1e-6)
    #expect((c.clipOverlayMask(j, at: 1)?.y ?? 0) == 0 && (c.clipOverlayMask(j, at: 4)?.y ?? 0) == 0, "its neighbours keep theirs")
  }

  /// Which shape and Invert are the whole overlay's: another shape, Invert or None takes the keyframes' masks off (the
  /// keyframes stay); with no keyframe showing a change is the whole overlay's; at the most keyframes, refused.
  @Test func shapeInvertAndNoneAreTheWholeOverlays() throws {
    var (c, j) = try Self.keyed()
    var right = Self.circle; right.x = 0.25
    c.setClipOverlayMask(j, right, at: 4)
    var inverted = right; inverted.invert = true
    var s = c
    #expect(s.setClipOverlayMask(j, inverted, at: 2.5) == .changed)
    #expect(s.clipOverlays[j].mask?.invert == true && s.clipOverlays[j].keyframes.count == 2 && s.clipOverlays[j].keyframes.allSatisfy { $0.mask == nil })
    s = c
    #expect(s.setClipOverlayMask(j, M(kind: "heart"), at: 4) == .changed)
    #expect(s.clipOverlays[j].mask?.kind == "heart" && s.clipOverlays[j].keyframes.allSatisfy { $0.mask == nil })
    s = c
    #expect(s.setClipOverlayMask(j, nil, at: 4) == .changed && s.clipOverlays[j].mask == nil && s.clipOverlays[j].keyframes.allSatisfy { $0.mask == nil })
    // no keyframes: the whole overlay's
    var plain = TimelineCut(edit: Self.e, sourceLength: ["A": 9, "V": 9])
    let added = plain.addClipOverlay("V", length: 4, photo: false, aspect: 9.0 / 16, at: 1)
    let k = try #require(added)
    plain.setClipOverlayMask(k, Self.circle, at: 2)
    #expect(plain.setClipOverlayMask(k, right, at: 3) == .changed && plain.clipOverlays[k].mask == right && plain.clipOverlays[k].keyframes.isEmpty)
    // the most keyframes: a change between them is refused
    var full = c
    full.clipOverlays[j].keyframes = (0..<Keyframes.most).map { EditDocument.Keyframe(t: Double($0) * 0.003, x: 0.5, y: 0.5, zoom: 0.5, rotate: 0, opacity: 1) }
    full.clipOverlays[j].keyframes[Keyframes.most - 1].t = 3.5
    var moved = right; moved.x = 0.4
    #expect(full.setClipOverlayMask(j, moved, at: 4.2) == .full, "(footage 3.2 s: between its last two keyframes)")
  }

  /// A split gives each half one at the cut holding the mask there; the last keyframe off leaves the mask it showed; a
  /// Freeze's still holds the mask at its frame; Replace takes the mask and the keyframes' masks off (the old picture's).
  @Test func splitLastOneOffFreezeAndReplace() throws {
    var (c, j) = try Self.keyed()
    var right = Self.circle; right.x = 0.25
    c.setClipOverlayMask(j, right, at: 4)
    var split = c
    let cut = split.splitClipOverlay(j, at: 2.5)
    let r = try #require(cut)
    #expect(abs(split.clipOverlays[j].mask(atSource: split.clipOverlays[j].b)?.x ?? 1) < 1e-6)
    #expect(split.clipOverlays[r].keyframes.first?.mask?["x"].map { abs($0) < 1e-6 } == true)
    var off = c
    off.removeClipOverlayKeyframe(j, at: 1)
    let gone = off.removeClipOverlayKeyframe(j, at: 4)
    #expect(gone)
    #expect(off.clipOverlays[j].keyframes.isEmpty && off.clipOverlays[j].mask?.x == 0.25, "\(String(describing: off.clipOverlays[j].mask))")
    var frozen = c
    let made = frozen.freezeClipOverlay(j, at: 2.5, still: "S", upright: CGSize(width: 1080, height: 1920))
    let still = try #require(made)
    // (halfway between, its place is the middle: 0, which a tidied mask leaves unset)
    #expect(frozen.clipOverlays[still].mask?.kind == "circle" && abs(frozen.clipOverlays[still].mask?.x ?? 0) < 1e-6 && frozen.clipOverlays[still].keyframes.isEmpty)
    var replaced = c
    let swapped = replaced.replaceClipOverlay(j, with: "W", length: 5, photo: false, aspect: 9.0 / 16, was: 9.0 / 16)
    #expect(swapped)
    #expect(replaced.clipOverlays[j].mask == nil && replaced.clipOverlays[j].keyframes.allSatisfy { $0.mask == nil })
  }

  /// A keyframe's mask that leaves numbers out (as the AI may write it) holds the overlay's own for them.
  @Test func aKeyframesMissingNumbersAreTheOverlaysOwn() throws {
    var o: [String: Any] = ["clip": "V", "in": 0.0, "out": 4.0, "from": 0.0, "x": 0.5, "y": 0.5, "size": 0.5,
                            "mask": ["kind": "circle", "x": -0.2, "y": 0.1, "w": 0.4, "h": 0.4]]
    o["keyframes"] = [["t": 0.0, "mask": ["x": -0.2]], ["t": 2.0, "mask": ["x": 0.2]]]
    var e = Self.e; e["clipOverlays"] = [o]
    let c = TimelineCut(edit: e, sourceLength: ["A": 9, "V": 9])
    let m = try #require(c.clipOverlayMask(0, at: 1))
    #expect(abs(m.x ?? 1) < 1e-6 && m.y == 0.1 && m.w == 0.4, "\(m)")
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: e))
    let d = try #require(doc.clipOverlays[0].mask(atSource: 1))
    #expect(abs(d.x ?? 1) < 1e-6 && d.y == 0.1 && d.w == 0.4, "\(d)")
  }

  /// A clip whose mask is keyframed lifted onto the lane moves its mask there as it did on the main track, and back down
  /// with Maintrack; a mask changed on the lane goes back.
  @Test func overlayAndMaintrackCarryAMovingMask() throws {
    var e = ClipOverlaySwitchTests.edit()
    var pieces = e["pieces"] as! [[String: Any]]
    pieces[0]["mask"] = TimelineCut.encode(Self.circle)
    pieces[0]["keyframes"] = [["t": 0.0, "mask": ["x": -0.25, "w": 0.4, "h": 0.3]], ["t": 1.0, "mask": ["x": 0.25, "w": 0.4, "h": 0.3]]]
    e["pieces"] = pieces
    var c = TimelineCut(edit: e, sourceLength: ["A": 9, "B": 9, "C": 9])
    let at = try #require(c.mask(0, at: 0.5))
    let up = c.movePieceToOverlay(0, upright: ClipOverlaySwitchTests.wide)
    let j = try #require(up)
    #expect(c.clipOverlays[j].mask(atSource: 0.5) == at, "the lane draws the mask where the clip had it")
    #expect(c.clipOverlays[j].mask(atSource: 0)?.x == -0.25 && c.clipOverlays[j].mask(atSource: 1)?.x == 0.25)
    // moved again on the lane, at its second keyframe, then put back
    let second = try #require(c.clipOverlayKeyframeTimes(j).last?.time)
    var further = try #require(c.clipOverlayMask(j, at: second)); further.x = 0.4
    #expect(c.setClipOverlayMask(j, further, at: second) == .changed)
    let down = c.moveOverlayToMainTrack(j, upright: ClipOverlaySwitchTests.wide)
    let k = try #require(down)
    #expect(c.pieces[k].mask(atSource: 1)?.x == 0.4 && c.pieces[k].mask(atSource: 0)?.x == -0.25)
  }

  /// A chunk is drawn again where the overlay's mask has moved.
  @Test func aChunksKeyHoldsTheMaskAtItsFrame() throws {
    var o: [String: Any] = ["clip": "v", "in": 0.0, "out": 1.0, "from": 0.0, "x": 0.5, "y": 0.5, "size": 0.5, "mask": ["kind": "circle", "x": -0.25]]
    o["keyframes"] = [["t": 0.0, "mask": ["x": -0.25]], ["t": 1.0, "mask": ["x": 0.25]]]
    let d = try ClipOverlayRenderTests.doc(o)
    let media = ["bg": URL(fileURLWithPath: "/tmp/bg.png"), "v": URL(fileURLWithPath: "/tmp/v.mov")]
    func key(_ f: Int) -> String { ChunkedRender.descriptor(d.resolvingPhotos(media), renderer: Renderer(d, media: media), frame: f, graphicsKey: "") }
    #expect(key(3) != key(20))
  }
}

@Suite(.media) struct ClipOverlayMaskKeyframeRenderTests {
  /// A wipe: a green photo overlay over the main track's blue, half the frame's width in its middle (its box
  /// x 45…135, y 80…240), with a circle keyframed from its left side (0.5 s) to its right side (1.5 s): the green shows on
  /// the left at the first, on the right at the second, through the middle between, the blue elsewhere; the same in a
  /// single frame, the whole saved video and a chunked one.
  @Test(.slow) func theMaskIsDrawnInTwoPlacesAtTwoMoments() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("overlay-mask-kf-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let bg = root.appendingPathComponent("bg.png"), screen = root.appendingPathComponent("green.png")
    try ClipOverlayRenderTests.writePhoto(bg, r: 0, g: 0, b: 1)
    try ClipOverlayRenderTests.writePhoto(screen, r: 0, g: 1, b: 0)
    let media = ["bg": bg, "s": screen]
    // (a photo overlay's keyframes count from its own start: 0 is 0.5 s of the timeline)
    let over: [String: Any] = ["clip": "s", "in": 0.0, "out": 1.5, "from": 0.5, "x": 0.5, "y": 0.5, "size": 0.5,
                               "mask": ["kind": "circle", "x": -0.25, "w": 0.4, "h": 0.2],
                               "keyframes": [["t": 0.0, "mask": ["x": -0.25, "w": 0.4, "h": 0.2]], ["t": 1.0, "mask": ["x": 0.25, "w": 0.4, "h": 0.2]]]]
    let doc = try ClipOverlayRenderTests.doc(over)
    let px = ShapeMaskTests.pixel, green = ClipOverlayRenderTests.green, blue = ClipOverlayRenderTests.blue
    // the box's left quarter, middle and right quarter, on its middle line
    let left = (68, 160), middle = (90, 160), rightSide = (112, 160)
    func check(_ g: CGImage, _ name: String) {
      #expect(green(px(g, left.0, left.1)) && blue(px(g, rightSide.0, rightSide.1)), "\(name), first keyframe: \(px(g, left.0, left.1)) \(px(g, rightSide.0, rightSide.1))")
    }
    func checkLater(_ g: CGImage, _ name: String) {
      #expect(blue(px(g, left.0, left.1)) && green(px(g, rightSide.0, rightSide.1)), "\(name), second keyframe: \(px(g, left.0, left.1)) \(px(g, rightSide.0, rightSide.1))")
    }
    let r = Renderer(doc, media: media)
    check(try await r.frame(at: 0.5, scale: 1), "frame")
    checkLater(try await r.frame(at: 1.5, scale: 1), "frame")
    let between = try await r.frame(at: 1.0, scale: 1)
    #expect(green(px(between, middle.0, middle.1)) && blue(px(between, left.0 - 12, left.1)) && blue(px(between, rightSide.0 + 12, rightSide.1)),
            "between: through the middle \(px(between, middle.0, middle.1))")
    let full = root.appendingPathComponent("full.mp4"), chunked = root.appendingPathComponent("chunked.mp4")
    var o = RenderOptions(); o.audio = false
    _ = try await Renderer(doc, media: media).render(to: full, options: o)
    _ = try await ChunkedRender.render(doc, media: media, to: chunked, chunkDir: root.appendingPathComponent("chunks"), workers: 1)
    for (name, url) in [("full render", full), ("chunked render", chunked)] {
      check(try await KeyframeRenderTests.frame(url, at: 0.55), name)
      checkLater(try await KeyframeRenderTests.frame(url, at: 1.5), name)
    }
  }
}
