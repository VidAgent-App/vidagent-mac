// Crop's Rotate on an overlay: its picture turned inside its crop (`tilt`, a piece's), kept in the edit and read back
// the same, carried up and down between the main track and the lane, dropped by Replace with its crop; and drawn turned
// inside its box in a single frame, the full render and the chunked render alike, the chunk's key changing with it.
import Testing
import Foundation
import CoreImage
@testable import VideoAgentCore

@Suite(.media) struct ClipOverlayTiltTests {
  typealias Base = ClipOverlayRenderTests

  private static func edit() -> [String: Any] {
    ["format": ["width": 1080, "height": 1920, "fps": 30], "pieces": [["clip": "A", "in": 0.0, "out": 4.0], ["clip": "B", "in": 0.0, "out": 4.0]]]
  }

  @Test func itsTurnIsKeptCarriedAndDropped() throws {
    var cut = TimelineCut(edit: Self.edit())
    let made = cut.addClipOverlay("V", length: 6, photo: false, aspect: 9.0 / 16, at: 1)
    let i = try #require(made)
    let whole = CGSize(width: 1080, height: 1920)
    // the crop screen's ✓: a box and its turn; the same box with another turn changes the turn alone
    cut.setClipOverlayCrop(i, CGRect(x: 100, y: 200, width: 600, height: 1000), whole: whole, tilt: 12.34)
    #expect(cut.clipOverlays[i].tilt == 12.3 && cut.clipOverlays[i].crop?.w == 600)
    var size = cut.clipOverlays[i].size
    // turned, the crop screen keeps the box on the picture, smaller and the same shape: the overlay keeps its size, its
    // picture zooming in
    cut.setClipOverlayCrop(i, CGRect(x: 200, y: 366.7, width: 400, height: 666.7), whole: whole, tilt: 20)
    #expect(cut.clipOverlays[i].tilt == 20 && cut.clipOverlays[i].crop?.w == 400 && cut.clipOverlays[i].size == size)
    cut.setClipOverlayCrop(i, CGRect(x: 100, y: 200, width: 600, height: 1000), whole: whole, tilt: 12.3)
    size = cut.clipOverlays[i].size
    cut.setClipOverlayCrop(i, CGRect(x: 100, y: 200, width: 600, height: 1000), whole: whole, tilt: -8)
    #expect(cut.clipOverlays[i].tilt == -8 && cut.clipOverlays[i].size == size)
    // saved, read back, and read by the render's document
    let saved = cut.apply(to: Self.edit())
    let list = try #require(saved["clipOverlays"] as? [[String: Any]])
    #expect(list[i]["tilt"] as? Double == -8)
    #expect(TimelineCut(edit: saved, sourceLength: ["V": 6]).clipOverlays[i].tilt == -8)
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: saved))
    #expect(doc.clipOverlays[i].tilt == -8)
    // a wrong value is none; 0 is none
    var items = list; items[i]["tilt"] = "lots"; var wrong = saved; wrong["clipOverlays"] = items
    #expect(TimelineCut(edit: wrong).clipOverlays[i].tilt == 0)
    cut.setClipOverlayCrop(i, CGRect(x: 100, y: 200, width: 600, height: 1000), whole: whole, tilt: 0)
    #expect((cut.apply(to: Self.edit())["clipOverlays"] as? [[String: Any]])?[i]["tilt"] == nil)
    // Replace drops it with the crop (they were the old picture's)
    cut.setClipOverlayCrop(i, CGRect(x: 100, y: 200, width: 600, height: 1000), whole: whole, tilt: 5)
    let replaced = cut.replaceClipOverlay(i, with: "W", length: 6, photo: false, aspect: 9.0 / 16, was: 0.5)
    #expect(replaced && cut.clipOverlays[i].tilt == 0 && cut.clipOverlays[i].crop == nil)
  }

  /// Turned, the crop screen lets a long thin box reach past the picture's edge, its corners still on the turned picture
  /// (CropEditor.covered: only a box longer than it is wide by more than 1 / tan(half the turn) can): the box is kept as
  /// the screen showed it, not cut down to the unturned picture, in the edit and when it's drawn, filled to its corners.
  @Test func aTurnedBoxPastTheEdgeIsKeptAsShown() throws {
    var cut = TimelineCut(edit: Self.edit())
    let made = cut.addClipOverlay("V", length: 6, photo: false, aspect: 9.0 / 16, at: 1)
    let i = try #require(made)
    let whole = CGSize(width: 1080, height: 1920)
    // 1000 by 100 from 20 px past the left edge, the picture turned 25°: its middle 480 px in, its corners on the turned
    // picture (the screen allows down to about 26 px past)
    let box = CGRect(x: -20, y: 900, width: 1000, height: 100)
    cut.setClipOverlayCrop(i, box, whole: whole, tilt: 25)
    let c = try #require(cut.clipOverlays[i].crop)
    #expect(c.x == -20 && c.w == 1000 && c.h == 100, "the box was cut down to the unturned picture: \(c)")
    // drawn: the whole box, the turned picture filling it to its corners
    let picture = CIImage(color: .red).cropped(to: CGRect(origin: .zero, size: whole))
    let shown = ClipOverlayPictures.cropped(picture, crop: box, whole: whole, tilt: 25)
    #expect(abs(shown.extent.width - 1000) < 1 && abs(shown.extent.height - 100) < 1, "drawn narrower than the box: \(shown.extent)")
    let ctx = CIContext()
    func alpha(_ x: CGFloat, _ y: CGFloat) -> UInt8 {
      var px = [UInt8](repeating: 0, count: 4)
      ctx.render(shown, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
      return px[3]
    }
    for (x, y) in [(2.0, 2.0), (997.0, 2.0), (2.0, 97.0), (997.0, 97.0)] {
      #expect(alpha(x, y) > 230, "the box's corner at \(x), \(y) isn't covered by the picture: \(alpha(x, y))")
    }
    // straight, a box past the edge is the part of the picture there
    cut.setClipOverlayCrop(i, box, whole: whole, tilt: 0)
    let straight = try #require(cut.clipOverlays[i].crop)
    #expect(straight.x == 0 && straight.w == 980)
  }

  /// A turned box wider than the unturned picture, moved a pixel: the overlay stays the size it was (its size is scaled by
  /// the box's own width before and after, not the picture's).
  @Test func aWideTurnedBoxMovedKeepsItsSize() throws {
    var cut = TimelineCut(edit: Self.edit())
    let made = cut.addClipOverlay("V", length: 6, photo: false, aspect: 9.0 / 16, at: 1)
    let i = try #require(made)
    let whole = CGSize(width: 1080, height: 1920)
    cut.setClipOverlayCrop(i, CGRect(x: -20, y: 900, width: 1120, height: 100), whole: whole, tilt: 25)
    let wide = try #require(cut.clipOverlays[i].crop)
    #expect(wide.w == 1120)
    let size = cut.clipOverlays[i].size
    cut.setClipOverlayCrop(i, CGRect(x: -19, y: 900, width: 1120, height: 100), whole: whole)
    let moved = try #require(cut.clipOverlays[i].crop)
    #expect(moved.x == -19 && moved.w == 1120)
    #expect(abs(cut.clipOverlays[i].size - size) < 0.0001, "moved a pixel, it grew: \(size) → \(cut.clipOverlays[i].size)")
  }

  /// One pixel of a picture, alpha included (no colour management: the pictures compared are drawn the same way).
  private static func rgba(_ img: CIImage, _ x: CGFloat, _ y: CGFloat) -> [Int] {
    var px = [UInt8](repeating: 0, count: 4)
    PictureColor.context.render(img, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
    return px.map(Int.init)
  }

  /// What the editor's view shows of a video overlay's frame: the whole frame turned about its crop's middle, the box
  /// cut out of it (TimelineClipOverlays' `video`: the player turned by its tilt, clipped to its box).
  private static func viewShows(_ frame: CIImage, _ box: CGRect, whole: CGSize, tilt: Double) -> CIImage {
    let b = CGRect(x: box.minX, y: whole.height - box.maxY, width: box.width, height: box.height)
    var pic = frame
    if tilt != 0 {
      pic = pic.transformed(by: CGAffineTransform(translationX: -b.midX, y: -b.midY).concatenating(CGAffineTransform(rotationAngle: -tilt * .pi / 180))
        .concatenating(CGAffineTransform(translationX: b.midX, y: b.midY)))
    }
    return pic.cropped(to: b).transformed(by: CGAffineTransform(translationX: -b.minX, y: -b.minY))
  }

  /// A picture in four colours meeting at `at` (Core Image's y up): red and green above it, blue and yellow below.
  private static func quarters(_ whole: CGSize, at: CGPoint) -> CIImage {
    func block(_ c: CIColor, _ r: CGRect) -> CIImage { CIImage(color: c).cropped(to: r) }
    return block(CIColor(red: 0.8, green: 0.2, blue: 0.2), CGRect(x: 0, y: at.y, width: at.x, height: whole.height - at.y))
      .composited(over: block(CIColor(red: 0.2, green: 0.7, blue: 0.2), CGRect(x: at.x, y: at.y, width: whole.width - at.x, height: whole.height - at.y)))
      .composited(over: block(CIColor(red: 0.2, green: 0.3, blue: 0.8), CGRect(x: 0, y: 0, width: at.x, height: at.y)))
      .composited(over: block(CIColor(red: 0.8, green: 0.8, blue: 0.2), CGRect(x: at.x, y: 0, width: whole.width - at.x, height: at.y)))
  }

  /// A turned video overlay's Adjust in the editor's preview: drawn on the turned box, as the saved
  /// video draws it, not on the unturned picture. A vignette on a box in the picture's corner, turned 20°: the preview's
  /// frame, turned and cut by its view, is the saved video's picture, its corners as dark as each other. The picture is
  /// four colours meeting at the box's middle, so a part put back the wrong way round shows too.
  @Test func aTurnedOverlaysAdjustIsDrawnInThePreviewAsTheSavedVideoDrawsIt() throws {
    let whole = CGSize(width: 1080, height: 1920), box = CGRect(x: 600, y: 100, width: 400, height: 400)
    let picture = Self.quarters(whole, at: CGPoint(x: box.midX, y: whole.height - box.midY))
    var grade = EditDocument.Grade(); grade.vignette = 1
    // what the preview is handed is the overlay's own crop and turn, both
    var cut = TimelineCut(edit: Self.edit())
    let made = cut.addClipOverlay("V", length: 6, photo: false, aspect: 9.0 / 16, at: 1)
    let i = try #require(made)
    cut.setClipOverlayCrop(i, box, whole: whole, tilt: 20)
    let part = cut.clipOverlays[i].part
    #expect(part == ClipOverlayPictures.Part(crop: box, tilt: 20), "the preview isn't handed the crop with its turn: \(part)")
    let saved = ClipOverlayPictures.drawn(picture, crop: box, whole: whole, grade: grade, mask: nil, at: 0, tilt: 20)
    let frame = ClipOverlayPictures.playerFrame(picture, part: part, grade: grade, at: 0)
    #expect(frame.extent == CGRect(origin: .zero, size: whole), "the player's frame isn't the picture's size: \(frame.extent)")
    let shown = Self.viewShows(frame, box, whole: whole, tilt: 20)
    // (the saved video's own: each colour darker at its corner than near the middle, the four colours each in its place)
    let near = Self.rgba(saved, 150, 250), corner = Self.rgba(saved, 12, 388)
    #expect(near[0] > near[2] + 60 && near[0] - corner[0] > 20, "no vignette on the saved video's box, or its red isn't top left: \(near) \(corner)")
    #expect(Self.rgba(saved, 250, 150)[0] > Self.rgba(saved, 150, 150)[0] + 60, "its yellow isn't bottom right")
    for (x, y) in [(100.0, 100.0), (300.0, 100.0), (100.0, 300.0), (300.0, 300.0), (12.0, 12.0), (388.0, 12.0), (12.0, 388.0), (388.0, 388.0), (200.0, 60.0), (60.0, 200.0)] {
      let a = Self.rgba(saved, x, y), b = Self.rgba(shown, x, y)
      #expect(zip(a, b).allSatisfy { abs($0 - $1) <= 6 }, "at \(x), \(y) the preview shows \(b), the saved video \(a)")
    }
    // the same with its Remove BG on (the part alone is laid), and with no crop at all (the whole picture turned)
    let alone = Self.viewShows(ClipOverlayPictures.playerFrame(picture, part: part, grade: grade, at: 0, cutOut: true), box, whole: whole, tilt: 20)
    for (x, y) in [(100.0, 100.0), (300.0, 300.0), (20.0, 380.0)] { #expect(zip(Self.rgba(saved, x, y), Self.rgba(alone, x, y)).allSatisfy { abs($0 - $1) <= 6 }) }
    let all = CGRect(origin: .zero, size: whole)
    let turnedWhole = ClipOverlayPictures.drawn(picture, crop: nil, whole: whole, grade: grade, mask: nil, at: 0, tilt: 10)
    let viewedWhole = Self.viewShows(ClipOverlayPictures.playerFrame(picture, part: .init(crop: nil, tilt: 10), grade: grade, at: 0), all, whole: whole, tilt: 10)
    for (x, y) in [(540.0, 960.0), (300.0, 500.0), (800.0, 1500.0), (700.0, 1750.0)] {
      #expect(zip(Self.rgba(turnedWhole, x, y), Self.rgba(viewedWhole, x, y)).allSatisfy { abs($0 - $1) <= 6 }, "no crop, turned 10°, at \(x), \(y)")
    }
  }

  /// A straight box past the picture's edge (an AI's edit that set a turned crop's turn back to 0, or a clip lifted off
  /// the main track with such a crop): drawn as the box it is, see-through past the picture, as a
  /// piece's crop past the edge shows the ground there. It used to be cut down to the picture and stretched back to the
  /// overlay's width.
  @Test func aStraightBoxPastTheEdgeIsDrawnAsItIs() async throws {
    let whole = CGSize(width: 1080, height: 1920), box = CGRect(x: -20, y: 900, width: 1000, height: 100)
    let picture = CIImage(color: .red).cropped(to: CGRect(origin: .zero, size: whole))
    let shown = ClipOverlayPictures.cropped(picture, crop: box, whole: whole)
    #expect(abs(shown.extent.width - 1000) < 1 && abs(shown.extent.height - 100) < 1 && shown.extent.origin == .zero, "cut down to the picture: \(shown.extent)")
    #expect(Self.rgba(shown, 8, 50)[3] < 20 && Self.rgba(shown, 30, 50)[3] > 230 && Self.rgba(shown, 990, 50)[3] > 230, "the picture isn't where the box has it")
    // its look is drawn on the box (the saved video's, and a photo overlay's in the preview), and a video overlay's
    // frame in the preview, cut by its view, is the same picture
    var grade = EditDocument.Grade(); grade.vignette = 1
    let saved = ClipOverlayPictures.drawn(picture, crop: box, whole: whole, grade: grade, mask: nil, at: 0)
    #expect(abs(saved.extent.width - 1000) < 1)
    let viewed = Self.viewShows(ClipOverlayPictures.playerFrame(picture, part: .init(crop: box), grade: grade, at: 0), box, whole: whole, tilt: 0)
    for (x, y) in [(8.0, 50.0), (30.0, 50.0), (500.0, 50.0), (990.0, 50.0), (500.0, 5.0)] {
      let a = Self.rgba(saved, x, y), b = Self.rgba(viewed, x, y)
      #expect(zip(a, b).allSatisfy { abs($0 - $1) <= 6 }, "at \(x), \(y) the preview shows \(b), the saved video \(a)")
    }
    // a box that isn't on whole pixels (a lifted clip's is kept to a thousandth; an AI's may be anything): still
    // the box, and put back in the preview's frame where it belongs, not at the frame's corner
    let odd = CGRect(x: -20.75, y: 900.2, width: 1000.5, height: 100.5)
    let oddCut = ClipOverlayPictures.cropped(picture, crop: odd, whole: whole)
    // (to the pixel: Core Image rounds what's laid over nothing out to whole pixels)
    #expect(abs(oddCut.extent.width - 1000.5) < 1 && abs(oddCut.extent.height - 100.5) < 1 && abs(oddCut.extent.minX) < 0.01 && abs(oddCut.extent.minY) < 0.01, "not the box's own size: \(oddCut.extent)")
    let grey = CIImage(color: CIColor(red: 0.6, green: 0.6, blue: 0.6)).cropped(to: CGRect(origin: .zero, size: whole))
    let oddSaved = ClipOverlayPictures.drawn(grey, crop: odd, whole: whole, grade: grade, mask: nil, at: 0)
    let oddFrame = ClipOverlayPictures.playerFrame(grey, part: .init(crop: odd), grade: grade, at: 0)
    // (the box's right end is where its vignette is dark: in the frame that's 969 from the left and 969 up, and the same
    // spot counted from the frame's corner, 990 along and 50 up, is outside the box: the picture as it was)
    #expect(Self.rgba(oddSaved, 990, 50)[0] < Self.rgba(oddSaved, 500, 50)[0] - 15, "the vignette doesn't darken the box's end: \(Self.rgba(oddSaved, 990, 50)) \(Self.rgba(oddSaved, 500, 50))")
    #expect(abs(Self.rgba(oddFrame, 969, 969)[0] - Self.rgba(oddSaved, 990, 50)[0]) <= 6, "the graded part isn't in its box in the preview's frame: \(Self.rgba(oddFrame, 969, 969))")
    #expect(abs(Self.rgba(oddFrame, 990, 50)[0] - Self.rgba(grey, 990, 50)[0]) <= 2, "the graded part was laid at the frame's corner: \(Self.rgba(oddFrame, 990, 50))")
    // grain and a colour wash stay on the picture: the part of the box past it stays see-through (a blend over nothing
    // would fill it), in the saved video's picture and the preview's
    var rough = EditDocument.Grade(); rough.grain = 1; rough.tintColor = "#ff8800"; rough.tintAmount = 0.5
    let roughSaved = ClipOverlayPictures.drawn(grey, crop: box, whole: whole, grade: rough, mask: nil, at: 0.4)
    #expect(Self.rgba(roughSaved, 8, 50)[3] < 20 && Self.rgba(roughSaved, 4, 90)[3] < 20, "the look filled the part past the picture: \(Self.rgba(roughSaved, 8, 50))")
    #expect(Self.rgba(roughSaved, 500, 50)[3] > 230 && Self.rgba(roughSaved, 500, 50)[0] > Self.rgba(roughSaved, 500, 50)[2] + 20, "the look isn't on the picture: \(Self.rgba(roughSaved, 500, 50))")
    // turned, a box wholly off the unturned picture is still cut and turned as it was (only hand-written edits have one)
    let off = CGRect(x: 1100, y: 100, width: 200, height: 200)
    #expect(abs(ClipOverlayPictures.cropped(picture, crop: off, whole: whole, tilt: 30).extent.width - 200) < 1)
    #expect(ClipOverlayPictures.cropped(picture, crop: off, whole: whole).extent.size == whole, "straight and off the picture: no crop, as before")
    // in the saved video: the two-colour clip (white at its top left, red under it) in a box that starts 45 px left of
    // it, shown at x 45…135 over the blue frame: the box's left half is past the picture (the blue shows), its right
    // half the picture's first 45 px at their own size
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("overlay-crop-edge-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let bg = root.appendingPathComponent("bg.png"), video = root.appendingPathComponent("v.mov")
    try Base.writePhoto(bg, r: 0, g: 0, b: 1)
    try await ClipOverlayToolsRenderTests.writeTwoColours(video)
    let media = ["bg": bg, "v": video]
    let px = ShapeMaskTests.pixel
    let over: [String: Any] = ["clip": "v", "in": 0.0, "out": 2.0, "from": 0.0, "x": 0.5, "y": 0.5, "size": 0.5,
                               "crop": ["x": -45.0, "y": 0.0, "w": 90.0, "h": 320.0]]
    let doc = try Base.doc(over)
    let full = root.appendingPathComponent("full.mp4"), chunked = root.appendingPathComponent("chunked.mp4")
    var options = RenderOptions(); options.audio = false
    _ = try await Renderer(doc, media: media).render(to: full, options: options)
    _ = try await ChunkedRender.render(doc, media: media, to: chunked, chunkDir: root.appendingPathComponent("chunks"), workers: 1)
    for (name, f) in [("a single frame", try await Renderer(doc, media: media).frame(at: 0.5, scale: 1)), ("full render", try await KeyframeRenderTests.frame(full, at: 0.5)),
                      ("chunked render", try await KeyframeRenderTests.frame(chunked, at: 0.5))] {
      #expect(Base.blue(px(f, 60, 20)) && Base.blue(px(f, 60, 200)), "\(name): the part of the box past the picture isn't see-through: \(px(f, 60, 20)) \(px(f, 60, 200))")
      #expect(Base.white(px(f, 120, 20)) && Base.red(px(f, 120, 200)), "\(name): the picture isn't where the box has it, at its own size: \(px(f, 120, 20)) \(px(f, 120, 200))")
    }
  }

  @Test func itGoesUpAndDownWithTheClip() throws {
    var cut = TimelineCut(edit: Self.edit())
    cut.setCrop(1, EditDocument.Rect(CGRect(x: 0, y: 0, width: 1080, height: 1920)), tilt: 366)
    #expect(!cut.leftOffOverlay(1).contains("Crop's rotate"), "Crop's Rotate goes up with it now")
    let upMade = cut.movePieceToOverlay(1, upright: CGSize(width: 1080, height: 1920))
    let up = try #require(upMade)
    #expect(cut.clipOverlays[up].tilt == 6)
    let downMade = cut.moveOverlayToMainTrack(up, upright: CGSize(width: 1080, height: 1920))
    let down = try #require(downMade)
    #expect(cut.pieces[down].tilt == 6)
  }

  /// The two-colour clip's left half (white at its top, red under it) in a box x 45…135 over the blue frame: turned 30°
  /// clockwise about the box's middle, its white comes into the box's top right and its top left is past the picture
  /// (see-through: the blue shows), the other way round from a turn the other way.
  @Test func itsDrawnTurnedInsideItsBox() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("overlay-tilt-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let bg = root.appendingPathComponent("bg.png"), video = root.appendingPathComponent("v.mov")
    try Base.writePhoto(bg, r: 0, g: 0, b: 1)
    try await ClipOverlayToolsRenderTests.writeTwoColours(video)
    let media = ["bg": bg, "v": video]
    let px = ShapeMaskTests.pixel
    func frame(_ o: [String: Any], at t: Double) async throws -> CGImage { try await Renderer(try Base.doc(o), media: media).frame(at: t, scale: 1) }
    let over: [String: Any] = ["clip": "v", "in": 0.0, "out": 2.0, "from": 0.0, "x": 0.5, "y": 0.5, "size": 0.5,
                               "crop": ["x": 0.0, "y": 0.0, "w": 90.0, "h": 320.0]]
    let straight = try await frame(over, at: 0.5)
    #expect(Base.white(px(straight, 50, 20)) && Base.white(px(straight, 130, 20)) && Base.red(px(straight, 90, 200)), "straight, it isn't in its box")
    var turned = over; turned["tilt"] = 30.0
    let keyed = try Base.doc(turned)
    let full = root.appendingPathComponent("full.mp4"), chunked = root.appendingPathComponent("chunked.mp4")
    var options = RenderOptions(); options.audio = false
    _ = try await Renderer(keyed, media: media).render(to: full, options: options)
    _ = try await ChunkedRender.render(keyed, media: media, to: chunked, chunkDir: root.appendingPathComponent("chunks"), workers: 1)
    for (name, f) in [("a single frame", try await frame(turned, at: 0.5)), ("full render", try await KeyframeRenderTests.frame(full, at: 0.5)),
                      ("chunked render", try await KeyframeRenderTests.frame(chunked, at: 0.5))] {
      #expect(Base.white(px(f, 130, 20)) && Base.blue(px(f, 50, 20)), "\(name): not turned clockwise about the box's middle: \(px(f, 130, 20)) \(px(f, 50, 20))")
      #expect(Base.red(px(f, 90, 200)), "\(name): its picture isn't in its box: \(px(f, 90, 200))")
    }
    func key(_ o: [String: Any]) throws -> String {
      let d = try Base.doc(o).resolvingPhotos(media)
      return ChunkedRender.descriptor(d, renderer: Renderer(d, media: media), frame: 15, graphicsKey: "")
    }
    #expect(try key(turned) != key(over), "the turn didn't change the chunk's key")
  }
}
