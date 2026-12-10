// Video quality on an overlay: a piece's (Enhance quality, Reduce image noise, Stabilize, Super resolution, Remove
// flickers; not Optical flow) kept on the overlay in the edit and read back the same, carried up and down between the
// main track and the lane, dropped by Replace (what Stabilize found was the old footage's), on a photo only what works on
// one picture (Enhance quality, Reduce image noise, Super resolution); and drawn on the overlay's own picture in a single
// frame, the full render and the chunked render alike, with the chunk's key changing for it.
import Testing
import Foundation
import CoreImage
@testable import VideoAgentCore

@Suite(.media) struct ClipOverlayQualityTests {
  typealias Base = ClipOverlayRenderTests

  private static func edit() -> [String: Any] {
    ["format": ["width": 1080, "height": 1920, "fps": 30], "pieces": [["clip": "A", "in": 0.0, "out": 4.0], ["clip": "B", "in": 0.0, "out": 4.0]]]
  }
  /// What Stabilize found on a still camera, every half second for 3 s: nothing moved.
  static let still: [Double] = [0, 0.5] + Array(repeating: 0, count: 14)

  @Test func anOverlaysVideoQualityIsKeptCarriedAndDropped() throws {
    var cut = TimelineCut(edit: Self.edit(), photos: ["P"])
    let made = cut.addClipOverlay("V", length: 6, photo: false, aspect: 9.0 / 16, at: 1)
    let i = try #require(made)
    var q = EditDocument.Quality()
    q.enhance = 2; q.stabilize = 3; q.flow = 60; q.motion = Self.still
    cut.setClipOverlayQuality(i, q)
    // kept, without Optical flow (an overlay plays its footage's own frames)
    #expect(cut.clipOverlays[i].quality?.enhance == 2 && cut.clipOverlays[i].quality?.stabilize == 3 && cut.clipOverlays[i].quality?.flow == nil)
    let saved = cut.apply(to: Self.edit())
    let list = try #require(saved["clipOverlays"] as? [[String: Any]])
    let d = try #require(list[i]["quality"] as? [String: Any])
    #expect(d["enhance"] as? Int == 2 && d["stabilize"] as? Int == 3 && d["flow"] == nil && (d["motion"] as? [Double])?.count == 16)
    // read back the same, and by the render's document
    let back = TimelineCut(edit: saved, photos: ["P"], sourceLength: ["V": 6])
    #expect(back.clipOverlays[i].quality == cut.clipOverlays[i].quality)
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: saved))
    #expect(doc.clipOverlays[i].quality?.stabilize == 3)
    // nothing on is none; a wrong value is read as none, the overlay still there
    cut.setClipOverlayQuality(i, EditDocument.Quality())
    #expect(cut.clipOverlays[i].quality == nil)
    var wrong = saved
    var items = list; items[i]["quality"] = "sharp"; wrong["clipOverlays"] = items
    #expect(TimelineCut(edit: wrong, photos: ["P"]).clipOverlays.count == 1 && TimelineCut(edit: wrong, photos: ["P"]).clipOverlays[0].quality == nil)
    let wrongDoc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: wrong))
    #expect(wrongDoc.clipOverlays.count == 1 && wrongDoc.clipOverlays[0].quality == nil)
    // Adjust's Smart tools (Auto adjust, Color correction, Color match) are its grade's `smart`, saved and read back
    cut.setClipOverlayMap(i, "smart", "auto", [0.5, 0.1, 0.2])
    let smart = try #require((cut.apply(to: Self.edit())["clipOverlays"] as? [[String: Any]])?[i]["grade"] as? [String: Any])
    #expect((smart["smart"] as? [String: [Double]])?["auto"] == [0.5, 0.1, 0.2], "\(smart)")
    // a photo keeps what works on one picture (Enhance quality, Reduce image noise, Super resolution), as a main-track
    // photo's panel offers: its Stabilize and what was found for it go; saved and read back
    let pMade = cut.addClipOverlay("P", length: 3, photo: true, at: 0)
    let p = try #require(pMade)
    q.superRes = 4
    cut.setClipOverlayQuality(p, q)
    var still = EditDocument.Quality(); still.enhance = 2; still.superRes = 4
    #expect(cut.clipOverlays[p].quality == still, "\(String(describing: cut.clipOverlays[p].quality))")
    let pSaved = cut.apply(to: Self.edit())
    #expect(TimelineCut(edit: pSaved, photos: ["P"], sourceLength: ["V": 6]).clipOverlays[p].quality == still)
    let pDoc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: pSaved))
    #expect(pDoc.clipOverlays[p].quality == still)
    // only the tools across frames: none
    var shaky = EditDocument.Quality(); shaky.stabilize = 2; shaky.deflicker = 1; shaky.motion = Self.still
    cut.setClipOverlayQuality(p, shaky)
    #expect(cut.clipOverlays[p].quality == nil)
  }

  @Test func itGoesUpAndDownWithTheClipAndReplaceDropsIt() throws {
    var cut = TimelineCut(edit: Self.edit())
    var q = EditDocument.Quality()
    q.denoise = 2; q.deflicker = 1; q.light = [0, 0.5, 0.5, 0.5]; q.flow = 30
    cut.setQuality(1, q)
    #expect(cut.leftOffOverlay(1) == [], "its Optical flow goes up as Smooth slow-mo")
    let upMade = cut.movePieceToOverlay(1, upright: CGSize(width: 1080, height: 1920))
    let up = try #require(upMade)
    var lifted = q; lifted.flow = nil
    #expect(cut.clipOverlays[up].quality == lifted, "Video quality didn't go up with it, less Optical flow")
    #expect(cut.clipOverlays[up].smooth == .flow, "its Optical flow is Smooth slow-mo's Better quality up there")
    #expect(cut.leftOffMainTrack(up).isEmpty)
    let downMade = cut.moveOverlayToMainTrack(up, upright: CGSize(width: 1080, height: 1920))
    let down = try #require(downMade)
    #expect(cut.pieces[down].quality == lifted, "Video quality didn't come back down with it")
    // Replace: what Stabilize and Remove flickers found was the old footage's
    let oMade = cut.addClipOverlay("V", length: 6, photo: false, at: 0)
    let o = try #require(oMade)
    cut.setClipOverlayQuality(o, lifted)
    let replaced = cut.replaceClipOverlay(o, with: "W", length: 6, photo: false, aspect: 9.0 / 16, was: 0.8)
    #expect(replaced)
    #expect(cut.clipOverlays[o].quality == nil)
    // Duplicate and Split keep it
    cut.setClipOverlayQuality(o, lifted)
    let copyMade = cut.duplicateClipOverlay(o)
    let copy = try #require(copyMade)
    #expect(cut.clipOverlays[copy].quality == lifted)
    let rightMade = cut.splitClipOverlay(o, at: cut.clipOverlays[o].from + 1)
    let right = try #require(rightMade)
    #expect(cut.clipOverlays[o].quality == lifted && cut.clipOverlays[right].quality == lifted)
    var photos = TimelineCut(edit: ["format": ["width": 1080, "height": 1920], "pieces": [["clip": "A", "in": 0.0, "out": 4.0], ["clip": "P", "in": 0.0, "out": 3.0]]], photos: ["P"])
    var sharp = EditDocument.Quality(); sharp.enhance = 1; sharp.denoise = 2
    photos.setQuality(1, sharp)
    #expect(!photos.leftOffOverlay(1).contains("Video quality"), "\(photos.leftOffOverlay(1))")
    let pUpMade = photos.movePieceToOverlay(1, upright: CGSize(width: 1080, height: 1920))
    let pUp = try #require(pUpMade)
    #expect(photos.clipOverlays[pUp].photo && photos.clipOverlays[pUp].quality == sharp, "a photo's Video quality didn't go up with it")
    let pDownMade = photos.moveOverlayToMainTrack(pUp, upright: CGSize(width: 1080, height: 1920))
    let pDown = try #require(pDownMade)
    #expect(photos.pieces[pDown].quality == sharp, "a photo's Video quality didn't come back down with it")
    // its Stabilize (which the AI could write on a photo) is left off going up, and said; the rest goes up
    var shaky = sharp; shaky.stabilize = 2; shaky.motion = Self.still
    photos.setQuality(pDown, shaky)
    #expect(photos.leftOffOverlay(pDown).contains("Video quality"))
    let againMade = photos.movePieceToOverlay(pDown, upright: CGSize(width: 1080, height: 1920))
    let again = try #require(againMade)
    #expect(photos.clipOverlays[again].quality == sharp, "\(String(describing: photos.clipOverlays[again].quality))")
  }

  /// Stabilize zooms the picture in to keep its edges covered as it steadies it: on an overlay, its whole picture.
  @Test func anOverlaysVideoQualityIsDrawnInTheSavedVideo() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("overlay-quality-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let bg = root.appendingPathComponent("bg.png"), video = root.appendingPathComponent("v.mov")
    try Base.writePhoto(bg, r: 0, g: 0, b: 1)
    try await ClipOverlayToolsRenderTests.writeTwoColours(video)
    let media = ["bg": bg, "v": video]
    let px = ShapeMaskTests.pixel
    func frame(_ o: [String: Any], at t: Double) async throws -> CGImage { try await Renderer(try Base.doc(o), media: media).frame(at: t, scale: 1) }
    // the whole frame: red, its white square x 0…90, y 0…100
    let over: [String: Any] = ["clip": "v", "in": 0.0, "out": 2.0, "from": 0.0, "x": 0.5, "y": 0.5, "size": 1.0]
    #expect(Base.white(px(try await frame(over, at: 0.5), 45, 95)), "plain, its white square reaches y 100")
    // Most stable zooms it in 1.18 times about its middle: the square's foot goes up to about y 89
    var steady = over; steady["quality"] = ["stabilize": 3, "motion": Self.still, "enhance": 1]
    let keyed = try Base.doc(steady)
    let full = root.appendingPathComponent("full.mp4"), chunked = root.appendingPathComponent("chunked.mp4")
    var options = RenderOptions(); options.audio = false
    _ = try await Renderer(keyed, media: media).render(to: full, options: options)
    _ = try await ChunkedRender.render(keyed, media: media, to: chunked, chunkDir: root.appendingPathComponent("chunks"), workers: 1)
    for (name, f) in [("a single frame", try await frame(steady, at: 0.5)), ("full render", try await KeyframeRenderTests.frame(full, at: 0.5)),
                      ("chunked render", try await KeyframeRenderTests.frame(chunked, at: 0.5))] {
      #expect(Base.red(px(f, 45, 95)), "\(name): not zoomed in by Stabilize: \(px(f, 45, 95))")
      #expect(Base.white(px(f, 45, 75)) && Base.red(px(f, 135, 95)), "\(name): its picture isn't there")
    }
    // the chunks are kept by what they show
    func key(_ o: [String: Any]) throws -> String {
      let d = try Base.doc(o).resolvingPhotos(media)
      return ChunkedRender.descriptor(d, renderer: Renderer(d, media: media), frame: 15, graphicsKey: "")
    }
    #expect(try key(steady) != key(over), "Video quality didn't change the chunk's key")
    var off = over; off["quality"] = ["stabilize": 0]
    #expect(try key(off) == key(over), "nothing on should keep the key it had")
  }

  /// A photo overlay's Video quality: Enhance quality's Ultra HD sharpens the edge between its grey and white halves, in
  /// a single frame, the full render and the chunked render; a Stabilize written on it by hand draws nothing (a photo
  /// has no frames to steady: it isn't zoomed in).
  @Test func aPhotoOverlaysVideoQualityIsDrawnInTheSavedVideo() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("overlay-photo-quality-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let bg = root.appendingPathComponent("bg.png"), photo = root.appendingPathComponent("p.png")
    try Base.writePhoto(bg, r: 0, g: 0, b: 1)
    // 360 × 640: grey on its left half, white on its right, a white bar across its foot (y 600…640, y down)
    let c = try #require(CGContext(data: nil, width: 360, height: 640, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                   bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    c.setFillColor(CGColor(red: 0.4, green: 0.4, blue: 0.4, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 180, height: 640))
    c.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); c.fill(CGRect(x: 180, y: 0, width: 180, height: 640)); c.fill(CGRect(x: 0, y: 0, width: 360, height: 40))
    try Frames.writePNG(#require(c.makeImage()), to: photo)
    let media = ["bg": bg, "p": photo]
    let px = ShapeMaskTests.pixel
    func frame(_ o: [String: Any], at t: Double) async throws -> CGImage { try await Renderer(try Base.doc(o), media: media).frame(at: t, scale: 1) }
    /// The darkest grey just left of the edge (output x 80…89, at y 160): Ultra HD's local contrast darkens it.
    func darkest(_ f: CGImage) -> Int { (80..<90).map { px(f, $0, 160)[0] }.min() ?? 255 }
    let over: [String: Any] = ["clip": "p", "in": 0.0, "out": 2.0, "from": 0.0, "x": 0.5, "y": 0.5, "size": 1.0]
    let plain = try await frame(over, at: 0.5)
    var sharp = over; sharp["quality"] = ["enhance": 2]
    let full = root.appendingPathComponent("full.mp4"), chunked = root.appendingPathComponent("chunked.mp4"), plainFull = root.appendingPathComponent("plain.mp4")
    var options = RenderOptions(); options.audio = false
    _ = try await Renderer(try Base.doc(sharp), media: media).render(to: full, options: options)
    _ = try await Renderer(try Base.doc(over), media: media).render(to: plainFull, options: options)
    _ = try await ChunkedRender.render(try Base.doc(sharp), media: media, to: chunked, chunkDir: root.appendingPathComponent("chunks"), workers: 1)
    let plainSaved = try await KeyframeRenderTests.frame(plainFull, at: 0.5)
    for (name, f, was) in [("a single frame", try await frame(sharp, at: 0.5), plain),
                           ("full render", try await KeyframeRenderTests.frame(full, at: 0.5), plainSaved),
                           ("chunked render", try await KeyframeRenderTests.frame(chunked, at: 0.5), plainSaved)] {
      #expect(darkest(f) < darkest(was) - 6, "\(name): Enhance quality didn't sharpen the photo overlay's edge: \(darkest(f)) against \(darkest(was))")
      #expect(Base.white(px(f, 135, 160)) && Base.white(px(f, 90, 316)), "\(name): its picture isn't there")
    }
    // a Stabilize on it, written by hand: not zoomed in (the white bar still reaches its foot, the grey its left edge)
    var steady = over; steady["quality"] = ["stabilize": 3, "motion": Self.still]
    let s = try await frame(steady, at: 0.5)
    for (x, y) in [(1, 160), (85, 160), (95, 160), (90, 312), (90, 300)] {
      #expect(zip(px(s, x, y), px(plain, x, y)).allSatisfy { abs($0 - $1) <= 2 }, "a photo overlay's Stabilize changed its picture at \(x), \(y)")
    }
  }

  /// What the editor's preview draws a video overlay's frames with (ClipOverlayLooks.drawn calls it, as the render
  /// does): the whole picture, its size kept; and Video quality counts as a change to its picture, nothing on doesn't.
  @Test func theImprovedPictureKeepsItsSize() {
    let picture = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 180, height: 320))
      .composited(over: CIImage(color: .white).cropped(to: CGRect(x: 0, y: 220, width: 90, height: 100)))
    var q = EditDocument.Quality(); q.stabilize = 3; q.motion = Self.still
    let out = ClipOverlayPictures.improved(picture, q, at: 0.5)
    #expect(out.extent == picture.extent)
    #expect(ClipOverlayPictures.changes(crop: nil, grade: nil, mask: nil, quality: q) && !ClipOverlayPictures.changes(crop: nil, grade: nil, mask: nil, quality: EditDocument.Quality()))
  }
}
