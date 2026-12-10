// Chroma key on an overlay: its key is saved on the overlay (`chroma`), kept through a split, a duplicate and a Freeze,
// dropped by Replace (it was the old picture's), carried by Overlay and Maintrack both ways; its sliders go on its
// keyframes as a clip's do; and the saved video takes the colour out of the overlay's own picture, the main track
// showing there, in a single frame, the whole video and a chunked save.
import Testing
import Foundation
import CoreImage
@testable import VideoAgentCore

@Suite struct ClipOverlayChromaKeyTests {
  static let key = EditDocument.Chroma(color: "#00ff00", intensity: 0.3)
  static let e: [String: Any] = ["format": ["width": 1080, "height": 1920], "pieces": [["clip": "A", "in": 0.0, "out": 6.0]]]

  /// A cut with one 4 s video overlay from 1 s.
  static func cut() throws -> (TimelineCut, Int) {
    var c = TimelineCut(edit: e, sourceLength: ["A": 9, "V": 9, "W": 9])
    let made = c.addClipOverlay("V", length: 4, photo: false, aspect: 9.0 / 16, at: 1)
    return (c, try #require(made))
  }

  @Test func itsKeyIsSavedAndFollowsTheOverlay() throws {
    var (c, j) = try Self.cut()
    #expect(c.setClipOverlayChroma(j, Self.key, at: 2) == .changed)
    #expect(c.clipOverlay(j)?.chroma == Self.key && c.clipOverlayChroma(j, at: 2) == Self.key)
    #expect(c.setClipOverlayChroma(j, Self.key, at: 2) == .unchanged, "the same key changes nothing")
    // saved and read back, by the editor and by the renderer's document
    let out = c.apply(to: Self.e)
    let saved = try #require((out["clipOverlays"] as? [[String: Any]])?.first)
    #expect((saved["chroma"] as? [String: Any])?["color"] as? String == "#00ff00")
    #expect(TimelineCut(edit: out, sourceLength: ["A": 9, "V": 9]).clipOverlays[0].chroma == Self.key)
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: out))
    #expect(doc.clipOverlays.first?.chroma == Self.key)
    // a split's halves and a duplicate keep it
    var split = c
    let right = split.splitClipOverlay(j, at: 3)
    #expect(right.map { split.clipOverlays[$0].chroma } == Self.key && split.clipOverlays[j].chroma == Self.key)
    var copied = c
    let copy = copied.duplicateClipOverlay(j)
    #expect(copy.map { copied.clipOverlays[$0].chroma } == Self.key)
    // Replace: another picture, so its key goes
    var replaced = c
    #expect(replaced.replaceClipOverlay(j, with: "W", length: 5, photo: false, aspect: 9.0 / 16, was: 9.0 / 16) && replaced.clipOverlays[j].chroma == nil)
    // (and with keyframes holding its sliders, those go too: a key written later doesn't pick up the old one's)
    var keyed = c
    #expect(keyed.addClipOverlayKeyframe(j, at: 1) && keyed.addClipOverlayKeyframe(j, at: 4))
    var high = Self.key; high.intensity = 0.8
    keyed.setClipOverlayChroma(j, high, at: 4)
    #expect(keyed.clipOverlays[j].keyframes.contains { $0.chroma != nil })
    let swapped = keyed.replaceClipOverlay(j, with: "W", length: 5, photo: false, aspect: 9.0 / 16, was: 9.0 / 16)
    #expect(swapped)
    #expect(keyed.clipOverlays[j].chroma == nil && !keyed.clipOverlays[j].keyframes.isEmpty && keyed.clipOverlays[j].keyframes.allSatisfy { $0.chroma == nil })
    // Freeze: the still keeps it
    var frozen = c
    let still = frozen.freezeClipOverlay(j, at: 2.5, still: "S", upright: CGSize(width: 1080, height: 1920))
    #expect(still.map { frozen.clipOverlays[$0].chroma } == Self.key)
    // Reset takes it off, and no field is written
    #expect(c.setClipOverlayChroma(j, nil, at: 2) == .changed)
    #expect((c.apply(to: Self.e)["clipOverlays"] as? [[String: Any]])?.first?["chroma"] == nil)
  }

  /// Its sliders on its keyframes, as a clip's: with a keyframe under the playhead the change goes on it, between
  /// keyframes one is added there, the colour stays the whole overlay's; another colour takes the keyframes' sliders
  /// off; the last keyframe taken off leaves the key it showed there.
  @Test func itsSlidersGoOnItsKeyframes() throws {
    var (c, j) = try Self.cut()
    c.setClipOverlayChroma(j, Self.key, at: 1)
    // keyframes at 1 s and 4 s of the timeline (its footage's 0 and 3)
    #expect(c.addClipOverlayKeyframe(j, at: 1) && c.addClipOverlayKeyframe(j, at: 4))
    var high = Self.key; high.intensity = 0.8
    #expect(c.setClipOverlayChroma(j, high, at: 4) == .changed)
    #expect(c.clipOverlays[j].chroma?.intensity == 0.3, "the overlay's own stays")
    #expect(c.clipOverlayChroma(j, at: 1)?.intensity == 0.3 && c.clipOverlayChroma(j, at: 4)?.intensity == 0.8)
    let mid = try #require(c.clipOverlayChroma(j, at: 2.5)?.intensity)
    #expect(abs(mid - 0.55) < 0.011, "halfway between: \(mid)")
    // the renderer's document reads the same
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: c.apply(to: Self.e)))
    #expect(doc.clipOverlays[0].chroma(atSource: 1.5)?.intensity == mid)
    // between keyframes a slider's change adds one there
    var shadow = try #require(c.clipOverlayChroma(j, at: 2)); shadow.shadow = 0.5
    let count = c.clipOverlays[j].keyframes.count
    #expect(c.setClipOverlayChroma(j, shadow, at: 2) == .changed && c.clipOverlays[j].keyframes.count == count + 1)
    #expect(c.clipOverlayChroma(j, at: 2)?.shadow == 0.5)
    // another colour: the whole overlay's, the keyframes' sliders gone
    var blue = Self.key; blue.color = "#0000ff"
    #expect(c.setClipOverlayChroma(j, blue, at: 2) == .changed)
    #expect(c.clipOverlays[j].chroma?.color == "#0000ff" && !c.clipOverlays[j].keyframes.contains { $0.chroma != nil })
    // the keyframes taken off one by one: the last leaves the key it showed there (its Intensity on the overlay)
    var last = blue; last.intensity = 0.9
    #expect(c.setClipOverlayChroma(j, last, at: 4) == .changed)
    var s = c
    while let k = s.clipOverlayKeyframeTimes(j).first, s.clipOverlays[j].keyframes.count > 1 { s.removeClipOverlayKeyframe(j, at: k.time) }
    let only = try #require(s.clipOverlayKeyframeTimes(j).first)
    let shown = s.clipOverlayChroma(j, at: only.time)
    s.removeClipOverlayKeyframe(j, at: only.time)
    #expect(s.clipOverlays[j].keyframes.isEmpty && s.clipOverlays[j].chroma == shown && shown?.color == "#0000ff", "\(String(describing: shown))")
  }

  /// A keyframe's Chroma key that leaves a slider out (as the AI may write it) holds the overlay's own for it.
  @Test func aKeyframesMissingSliderIsTheOverlaysOwn() throws {
    var o: [String: Any] = ["clip": "V", "in": 0.0, "out": 4.0, "from": 0.0, "x": 0.5, "y": 0.5, "size": 0.5,
                            "chroma": ["color": "#00ff00", "intensity": 0.3, "shadow": 0.4]]
    o["keyframes"] = [["t": 0.0, "chroma": ["intensity": 0.1]], ["t": 2.0, "chroma": ["intensity": 0.9]]]
    var e = Self.e; e["clipOverlays"] = [o]
    // halfway, Intensity is the keyframes' (0.5, not the overlay's 0.3), Shadow the overlay's own
    let c = TimelineCut(edit: e, sourceLength: ["A": 9, "V": 9])
    #expect(c.clipOverlayChroma(0, at: 1)?.shadow == 0.4 && c.clipOverlayChroma(0, at: 1)?.intensity == 0.5)
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: e))
    #expect(doc.clipOverlays[0].chroma(atSource: 1)?.shadow == 0.4 && doc.clipOverlays[0].chroma(atSource: 1)?.intensity == 0.5)
  }

  /// A keyed clip lifted onto the overlay lane keeps its key and its keyframes' sliders, and back down with Maintrack.
  @Test func overlayAndMaintrackCarryIt() throws {
    var e = ClipOverlaySwitchTests.edit()
    var pieces = e["pieces"] as! [[String: Any]]
    pieces[0]["chroma"] = TimelineCut.encode(Self.key)
    pieces[0]["keyframes"] = [["t": 0.0, "chroma": ["intensity": 0.2]], ["t": 1.0, "chroma": ["intensity": 0.6]]]
    e["pieces"] = pieces
    var c = TimelineCut(edit: e, sourceLength: ["A": 9, "B": 9, "C": 9])
    #expect(!c.leftOffOverlay(0).contains("Chroma key"))
    let at = c.chroma(0, at: 0.5)
    let made = c.movePieceToOverlay(0, upright: ClipOverlaySwitchTests.wide)
    let j = try #require(made)
    #expect(c.clipOverlays[j].chroma == Self.key)
    #expect(c.clipOverlays[j].chroma(atSource: 0.5) == at, "its keyframes' sliders went up with it")
    let down = c.moveOverlayToMainTrack(j, upright: ClipOverlaySwitchTests.wide)
    let k = try #require(down)
    #expect(c.pieces[k].chroma == Self.key && c.pieces[k].chroma(atSource: 0.5) == at)
  }

  /// A chunk is drawn again when its overlay is keyed, or its key changes.
  @Test func itsKeyIsInItsChunk() throws {
    func key(_ chroma: [String: Any]?) throws -> String {
      var o: [String: Any] = ["clip": "v", "in": 0.0, "out": 1.0, "from": 0.0, "x": 0.5, "y": 0.5, "size": 0.5]
      o["chroma"] = chroma
      let d = try ClipOverlayRenderTests.doc(o)
      // (an overlay is drawn, and keyed, only when its clip is there)
      let media = ["bg": URL(fileURLWithPath: "/tmp/bg.png"), "v": URL(fileURLWithPath: "/tmp/v.mov")]
      return ChunkedRender.descriptor(d.resolvingPhotos(media), renderer: Renderer(d, media: media), frame: 10, graphicsKey: "")
    }
    let plain = try key(nil), keyed = try key(["color": "#00ff00", "intensity": 0.2]), more = try key(["color": "#00ff00", "intensity": 0.6])
    #expect(plain != keyed && keyed != more)
  }
}

@Suite(.media) struct ClipOverlayChromaKeyRenderTests {
  /// A green screen: a green photo overlay over the main track's blue, keyed; the green goes, the blue shows
  /// through it, round it as before.
  @Test func aGreenPhotoOverlayKeyedShowsTheMainTrack() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("overlay-chroma-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let bg = root.appendingPathComponent("bg.png"), screen = root.appendingPathComponent("green.png")
    try ClipOverlayRenderTests.writePhoto(bg, r: 0, g: 0, b: 1)
    try ClipOverlayRenderTests.writePhoto(screen, r: 0, g: 1, b: 0)
    let media = ["bg": bg, "s": screen]
    let over: [String: Any] = ["clip": "s", "in": 0.0, "out": 1.0, "from": 0.5, "x": 0.5, "y": 0.5, "size": 0.5]
    var keyed = over; keyed["chroma"] = ["color": "#00ff00", "intensity": 0.2]
    let px = ShapeMaskTests.pixel, green = ClipOverlayRenderTests.green, blue = ClipOverlayRenderTests.blue
    func frame(_ o: [String: Any], at t: Double) async throws -> CGImage { try await Renderer(try ClipOverlayRenderTests.doc(o), media: media).frame(at: t, scale: 1) }
    let whole = try await frame(over, at: 1.0), out = try await frame(keyed, at: 1.0)
    #expect(green(px(whole, 90, 160)), "without a key it's green: \(px(whole, 90, 160))")
    #expect(blue(px(out, 90, 160)), "keyed, the main track shows through: \(px(out, 90, 160))")
    #expect(blue(px(out, 10, 10)), "round it as before")
  }

  /// A red video overlay (a white square at its top left) with its red keyed out: the main track's blue where the red was,
  /// the white square kept, in a frame, the whole saved video and a chunked one.
  @Test func aVideoOverlayKeyedInEverySave() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("overlay-chroma-video-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let bg = root.appendingPathComponent("bg.png"), video = root.appendingPathComponent("v.mov")
    try ClipOverlayRenderTests.writePhoto(bg, r: 0, g: 0, b: 1)
    try await KeyframeRenderTests.writeClip(video)              // red, a white square at its top left
    let media = ["bg": bg, "v": video]
    // half the frame's width, in the middle, from 0.5 s to 1.5 s: its box is x 45…135, y 80…240
    let over: [String: Any] = ["clip": "v", "in": 0.2, "out": 1.2, "from": 0.5, "x": 0.5, "y": 0.5, "size": 0.5,
                               // (its red as the video's coding leaves it isn't exactly #ff0000: a little more Intensity takes it all)
                               "chroma": ["color": "#ff0000", "intensity": 0.5]]
    let px = ShapeMaskTests.pixel, white = ClipOverlayRenderTests.white, blue = ClipOverlayRenderTests.blue
    let f = try await Renderer(try ClipOverlayRenderTests.doc(over), media: media).frame(at: 1.0, scale: 1)
    #expect(blue(px(f, 120, 220)) && blue(px(f, 60, 220)), "its red taken out: \(px(f, 120, 220))")
    #expect(white(px(f, 60, 95)), "its white square kept: \(px(f, 60, 95))")
    let doc = try ClipOverlayRenderTests.doc(over)
    let full = root.appendingPathComponent("full.mp4"), chunked = root.appendingPathComponent("chunked.mp4")
    var o = RenderOptions(); o.audio = false
    _ = try await Renderer(doc, media: media).render(to: full, options: o)
    _ = try await ChunkedRender.render(doc, media: media, to: chunked, chunkDir: root.appendingPathComponent("chunks"), workers: 1)
    for (name, url) in [("full render", full), ("chunked render", chunked)] {
      let g = try await KeyframeRenderTests.frame(url, at: 1.0)
      #expect(blue(px(g, 120, 220)) && white(px(g, 60, 95)), "\(name): \(px(g, 120, 220)) \(px(g, 60, 95))")
    }
  }
}
