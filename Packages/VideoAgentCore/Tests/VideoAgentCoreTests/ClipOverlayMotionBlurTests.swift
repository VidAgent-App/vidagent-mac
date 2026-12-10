// Motion blur on an overlay: a piece's Motion blur on a video overlay (`motionBlur`), kept in the edit and read back the
// same, none on a photo, carried up and down between the main track and the lane, kept by Replace with a video and
// dropped with a photo; and drawn on its footage alike in a single frame, the full render and the chunked render (its
// movement worked out ahead in each), the chunk's key changing with it.
import Testing
import Foundation
import CoreImage
@testable import VideoAgentCore

@Suite(.media) struct ClipOverlayMotionBlurTests {
  typealias MB = EditDocument.MotionBlur
  private static func edit() -> [String: Any] {
    ["format": ["width": 1080, "height": 1920, "fps": 30], "pieces": [["clip": "A", "in": 0.0, "out": 4.0], ["clip": "B", "in": 0.0, "out": 4.0]]]
  }
  static let set = MB(blur: 47, blend: 30, direction: "forward", times: 4)

  @Test func itsKeptReadBackAndNoneOnAPhoto() throws {
    var cut = TimelineCut(edit: Self.edit())
    let made = cut.addClipOverlay("V", length: 6, photo: false, aspect: 9.0 / 16, at: 1)
    let i = try #require(made)
    cut.setClipOverlayMotionBlur(i, MB(blur: 47.4, blend: 30, direction: "Forward", times: 5))
    #expect(cut.clipOverlays[i].motionBlur == Self.set, "tidied as a piece's: \(String(describing: cut.clipOverlays[i].motionBlur))")
    // saved, read back, and read by the render's document
    let saved = cut.apply(to: Self.edit())
    let list = try #require(saved["clipOverlays"] as? [[String: Any]])
    #expect((list[i]["motionBlur"] as? [String: Any])?["blur"] as? Double == 47)
    #expect(TimelineCut(edit: saved, sourceLength: ["V": 6]).clipOverlays[i].motionBlur == Self.set)
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: saved))
    #expect(doc.clipOverlays[i].motionBlur == Self.set)
    #expect(cut.clipOverlay(i)?.motionBlur == Self.set)
    // a nonsense value is tidied; all at their defaults is none
    var items = list; items[i]["motionBlur"] = ["blur": 400, "times": "lots"]; var wrong = saved; wrong["clipOverlays"] = items
    #expect(TimelineCut(edit: wrong).clipOverlays[i].motionBlur == MB(blur: 100))
    cut.setClipOverlayMotionBlur(i, MB(blur: 0))
    #expect(cut.clipOverlays[i].motionBlur == nil && (cut.apply(to: Self.edit())["clipOverlays"] as? [[String: Any]])?[i]["motionBlur"] == nil)
    // a photo overlay can hold directional or keyframed Motion blur, and round-trips cleanly
    let photoMade = cut.addClipOverlay("P", length: 3, photo: true, aspect: 1, at: 0)
    let p = try #require(photoMade)
    let dirSet = MB(blur: 60, direction: "backward", angle: 0)
    cut.setClipOverlayMotionBlur(p, dirSet)
    #expect(cut.clipOverlays[p].motionBlur == dirSet)
    let savedPhoto = cut.apply(to: Self.edit())
    #expect(TimelineCut(edit: savedPhoto, photos: ["P"]).clipOverlays[p].motionBlur == dirSet)
    cut.setClipOverlayMotionBlur(p, nil)
    #expect(cut.clipOverlays[p].motionBlur == nil)
  }

  @Test func replaceKeepsItForAVideoAndDropsItForAPhoto() throws {
    var cut = TimelineCut(edit: Self.edit())
    let made = cut.addClipOverlay("V", length: 6, photo: false, aspect: 9.0 / 16, at: 1)
    let i = try #require(made)
    cut.setClipOverlayMotionBlur(i, Self.set)
    // (its movement is the new footage's, worked out when it's needed)
    let video = cut.replaceClipOverlay(i, with: "W", length: 6, photo: false, aspect: 9.0 / 16, was: 0.5)
    #expect(video && cut.clipOverlays[i].motionBlur == Self.set)
    let photo = cut.replaceClipOverlay(i, with: "P", length: 3, photo: true, aspect: 1, was: 0.5)
    #expect(photo && cut.clipOverlays[i].motionBlur == nil)
  }

  @Test func itGoesUpAndDownWithTheClip() throws {
    var cut = TimelineCut(edit: Self.edit())
    cut.setMotionBlur(1, Self.set)
    #expect(!cut.leftOffOverlay(1).contains("Motion blur"), "Motion blur goes up with it now")
    let upMade = cut.movePieceToOverlay(1, upright: CGSize(width: 1080, height: 1920))
    let up = try #require(upMade)
    #expect(cut.clipOverlays[up].motionBlur == Self.set)
    let downMade = cut.moveOverlayToMainTrack(up, upright: CGSize(width: 1080, height: 1920))
    let down = try #require(downMade)
    #expect(cut.pieces[down].motionBlur == Self.set)
  }

  /// The moving bar (MotionBlurEditTests.writeBarClip: a white bar crossing grey, 2 px a frame at 180 × 320) as an
  /// overlay over the whole of a blue frame: with Motion blur its edges are soft, and a single frame, the full render and
  /// the chunked render draw it alike.
  @Test(.slow) func itsDrawnAlikeInEachRender() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("overlay-mb-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let bg = root.appendingPathComponent("bg.png"), bar = root.appendingPathComponent("bar.mov")
    try ClipOverlayRenderTests.writePhoto(bg, r: 0, g: 0, b: 1)
    try await MotionBlurEditTests.writeBarClip(bar)
    let media = ["bg": bg, "v": bar]
    let sharp: [String: Any] = ["clip": "v", "in": 0.12, "out": 1.9, "from": 0.0, "x": 0.5, "y": 0.5, "size": 1.0]
    var blurred = sharp; blurred["motionBlur"] = ["blur": 100]
    let doc = try ClipOverlayRenderTests.doc(blurred), plainDoc = try ClipOverlayRenderTests.doc(sharp)
    var o = RenderOptions(); o.audio = false
    let full = root.appendingPathComponent("full.mp4"), plain = root.appendingPathComponent("plain.mp4"), chunked = root.appendingPathComponent("chunked.mp4")
    _ = try await Renderer(doc, media: media).render(to: full, options: o)
    _ = try await Renderer(plainDoc, media: media).render(to: plain, options: o)
    _ = try await ChunkedRender.render(doc, media: media, to: chunked, chunkDir: root.appendingPathComponent("chunks"), workers: 2)
    let w = try await MotionBlurEditTests.frames(full), p = try await MotionBlurEditTests.frames(plain), k = try await MotionBlurEditTests.frames(chunked)
    #expect(w.count == p.count && w.count == k.count && w.count >= 50, "\(w.count) \(p.count) \(k.count)")
    // it's drawn: the bar's edges softened
    for f in [2, 15, 30, 45] where f < w.count {
      #expect(MotionBlurEditTests.steepness(w[f]) < MotionBlurEditTests.steepness(p[f]) * 0.6,
              "frame \(f): \(MotionBlurEditTests.steepness(w[f])) against sharp \(MotionBlurEditTests.steepness(p[f]))")
    }
    // the chunked render (two workers, readers of their own) and a single frame draw it as the full render does
    var worst = 0.0
    for f in 0..<min(w.count, k.count) { worst = max(worst, MotionBlurEditTests.meanDifference(w[f], k[f])) }
    #expect(worst < 0.6, "chunked: frames differ by up to \(worst)")
    let single = try await Renderer(doc, media: media).frame(at: 24.0 / 30, scale: 1)
    let ci = CIImage(cgImage: single)
    var px = [UInt8](repeating: 0, count: 180 * 320 * 4)
    MotionBlurTests.ctx.render(ci, toBitmap: &px, rowBytes: 180 * 4, bounds: ci.extent, format: .RGBA8, colorSpace: PictureColor.delivery)
    let g = (0..<(180 * 320)).map { px[$0 * 4 + 1] }
    #expect(MotionBlurEditTests.meanDifference(g, w[24]) < 2.5, "a single frame: \(MotionBlurEditTests.meanDifference(g, w[24]))")
    // the chunk's key changes with it (and the movement's version is in it)
    func key(_ d: EditDocument) throws -> String {
      let r = try d.resolvingPhotos(media)
      return ChunkedRender.descriptor(r, renderer: Renderer(r, media: media), frame: 15, graphicsKey: "")
    }
    #expect(try key(doc) != key(plainDoc), "Motion blur didn't change the chunk's key")
    #expect(try key(doc).contains("motionBlur:v\(MotionFields.version)"))
  }
}
