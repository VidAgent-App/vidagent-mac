// Auto reframe on a video overlay: its box takes the shape picked about the same middle at the same width, its crop
// the largest box of that shape following the person (a piece's path); its Mask and keyframes stay on the box; Crop
// and Auto reframe are never on together; kept in the edit and read back the same, by the render's document too; kept
// through a split and Duplicate, dropped by Replace, none on a photo; up from and down to the main track; and drawn
// following the path in a single frame, the full and the chunked render, the chunk's key changing with where the
// person is.
import Testing
import Foundation
import CoreGraphics
@testable import VideoAgentCore

@Suite(.media) struct ClipOverlayReframeTests {
  typealias Base = ClipOverlayRenderTests

  static let edit: [String: Any] = ["format": ["width": 1080, "height": 1920, "fps": 30], "pieces": [["clip": "A", "in": 0.0, "out": 4.0], ["clip": "B", "in": 0.0, "out": 4.0]]]
  /// A 1920 by 1080 clip.
  static let whole = CGSize(width: 1920, height: 1080)
  /// The person from the left third to the right, between footage seconds 1 and 3.
  static let path = EditDocument.AutoReframe(path: [[0, 400, 540], [1, 400, 540], [3, 1500, 600], [9, 1500, 600]])

  /// "V" (16:9) on the lane from 1 s, its footage 0 to 4, with a circle Mask and a keyframe.
  static func cut() throws -> (TimelineCut, Int) {
    var c = TimelineCut(edit: edit, sourceLength: ["A": 9, "B": 9, "V": 9, "W": 9])
    let made = c.addClipOverlay("V", length: 9, photo: false, aspect: 16.0 / 9, at: 1, part: 0...4)
    let i = try #require(made)
    c.setClipOverlayMask(i, EditDocument.ShapeMask(kind: "circle", w: 0.5, h: 0.5))
    return (c, i)
  }

  @Test func itsBoxTakesTheShapeAboutTheSameMiddleAtTheSameWidth() throws {
    var (c, i) = try Self.cut()
    let before = c.clipOverlays[i]
    let ok = c.setClipOverlayReframe(i, Self.path, aspect: 9.0 / 16, whole: Self.whole)
    #expect(ok)
    let o = c.clipOverlays[i]
    // the same middle and width; its crop the largest 9:16 box in the picture, where the person is at its first frame
    #expect(o.x == before.x && o.y == before.y && o.size == before.size)
    let crop = try #require(o.crop)
    #expect(abs(crop.w - 607.5) < 0.1 && abs(crop.h - 1080) < 0.1 && abs(crop.x - (400 - 303.75)) < 0.1 && crop.y == 0, "\(crop)")
    #expect(o.reframed && o.reframe == Self.path)
    // its Mask and keyframes as they were: they place the box, not the person
    #expect(o.mask == before.mask && o.keyframes == before.keyframes)
    // the part it shows follows the person: still, then to the right, kept inside the picture
    #expect(abs((o.crop(atSource: 0.5, whole: Self.whole)?.midX ?? 0) - 400) < 0.5)
    #expect(abs((o.crop(atSource: 2, whole: Self.whole)?.midX ?? 0) - 950) < 0.5)
    let late = try #require(o.crop(atSource: 3.5, whole: Self.whole))
    #expect(abs(late.midX - 1500) < 0.5 && late.minY == 0 && late.maxY == 1080, "kept inside the picture: \(late)")
    // the preview's part is the same box at each frame
    #expect(o.part.crop(at: 2, whole: Self.whole) == o.crop(atSource: 2, whole: Self.whole))
    c.setClipOverlayReframe(i, Self.path, aspect: 1, whole: Self.whole)
    #expect(c.clipOverlays[i].crop.map { abs($0.w - 1080) < 0.1 && abs($0.h - 1080) < 0.1 } == true && c.clipOverlays[i].size == before.size)
    // Original: the whole picture again, the box its own shape, as wide; Mask kept as a share of the box
    let off = c.setClipOverlayReframe(i, nil, aspect: nil, whole: Self.whole)
    #expect(off && c.clipOverlays[i].crop == nil && c.clipOverlays[i].reframe == nil && c.clipOverlays[i].size == before.size && c.clipOverlays[i].mask == before.mask)
    let again = c.setClipOverlayReframe(i, nil, aspect: nil, whole: Self.whole)
    #expect(!again, "nothing to take off")
  }

  @Test func savedReadBackAndByTheRendersDocument() throws {
    var (c, i) = try Self.cut()
    c.setClipOverlayReframe(i, EditDocument.AutoReframe(speed: 1, path: Self.path.path), aspect: 9.0 / 16, whole: Self.whole)
    let saved = c.apply(to: Self.edit)
    let list = try #require(saved["clipOverlays"] as? [[String: Any]])
    let r = try #require(list[i]["reframe"] as? [String: Any])
    #expect(r["speed"] as? Double == 1 && (r["path"] as? [[Double]])?.count == 4)
    let back = TimelineCut(edit: saved, sourceLength: ["V": 9])
    #expect(back.clipOverlays[i].reframe == c.clipOverlays[i].reframe && back.clipOverlays[i].crop == c.clipOverlays[i].crop)
    #expect(back.clipOverlay(i) == c.clipOverlay(i))
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: saved))
    #expect(doc.clipOverlays[i].reframe == c.clipOverlays[i].reframe)
    #expect(doc.clipOverlays[i].cropped(at: 2, whole: Self.whole) == c.clipOverlays[i].crop(atSource: 2, whole: Self.whole))
    // a path with a tilt, or with no crop, is none (it's read as nothing to move)
    var items = list; items[i]["tilt"] = 10.0
    var turned = saved; turned["clipOverlays"] = items
    #expect(TimelineCut(edit: turned, sourceLength: ["V": 9]).clipOverlays[i].reframe == nil)
    items = list; items[i]["crop"] = nil
    var bare = saved; bare["clipOverlays"] = items
    #expect(TimelineCut(edit: bare, sourceLength: ["V": 9]).clipOverlays[i].reframe == nil)
    // something that isn't a path reads as no points (the box holds still), and the overlay is still read
    items = list; items[i]["reframe"] = "lots"
    var wrong = saved; wrong["clipOverlays"] = items
    let wrongDoc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: wrong))
    #expect(wrongDoc.clipOverlays.count == 1 && wrongDoc.clipOverlays[i].cropped(at: 2, whole: Self.whole) == wrongDoc.clipOverlays[i].cropped)
  }

  /// Crop and Auto reframe are never on together: a crop by hand takes Auto reframe off (the editor asks first), and
  /// Auto reframe takes a crop and its Rotate off.
  @Test func cropAndAutoReframeAreNeverOnTogether() throws {
    var (c, i) = try Self.cut()
    c.setClipOverlayCrop(i, CGRect(x: 100, y: 100, width: 800, height: 600), whole: Self.whole, tilt: 8)
    #expect(c.clipOverlays[i].tilt == 8)
    c.setClipOverlayReframe(i, Self.path, aspect: 9.0 / 16, whole: Self.whole)
    #expect(c.clipOverlays[i].reframed && c.clipOverlays[i].tilt == 0 && abs((c.clipOverlays[i].crop?.w ?? 0) - 607.5) < 0.1)
    c.setClipOverlayCrop(i, CGRect(x: 100, y: 100, width: 800, height: 600), whole: Self.whole)
    #expect(c.clipOverlays[i].reframe == nil && c.clipOverlays[i].crop?.w == 800)
  }

  @Test func keptThroughASplitAndDuplicateDroppedByReplaceNoneOnAPhoto() throws {
    var (c, i) = try Self.cut()
    c.setClipOverlayReframe(i, Self.path, aspect: 9.0 / 16, whole: Self.whole)
    let rightMade = c.splitClipOverlay(i, at: 3)
    let right = try #require(rightMade)
    #expect(c.clipOverlays[i].reframe == Self.path && c.clipOverlays[right].reframe == Self.path && c.clipOverlays[right].crop == c.clipOverlays[i].crop)
    #expect(c.clipOverlays[right].crop(atSource: 2, whole: Self.whole) == c.clipOverlays[i].crop(atSource: 2, whole: Self.whole), "the same path on the same footage")
    let copyMade = c.duplicateClipOverlay(i)
    let copy = try #require(copyMade)
    #expect(c.clipOverlays[copy].reframe == Self.path)
    let replaced = c.replaceClipOverlay(i, with: "W", length: 9, photo: false, aspect: 16.0 / 9, was: 9.0 / 16)
    #expect(replaced && c.clipOverlays[i].reframe == nil && c.clipOverlays[i].crop == nil)
    let made = c.addClipOverlay("P", length: 3, photo: true, aspect: 1, at: 6)
    let photo = try #require(made)
    let onPhoto = c.setClipOverlayReframe(photo, Self.path, aspect: 1, whole: CGSize(width: 1000, height: 1000))
    #expect(!onPhoto && c.clipOverlays[photo].reframe == nil)
  }

  /// A clip following its person goes up onto the lane still following them (its box the edit's shape); an overlay goes
  /// down with it while its box is the edit's shape, and another shape is left off and named.
  @Test func itGoesUpAndDownWithTheClip() throws {
    var c = TimelineCut(edit: Self.edit, sourceLength: ["A": 9, "B": 9])
    c.setReframe(1, Self.path)
    #expect(!c.leftOffOverlay(1).contains("Auto reframe"))
    let upMade = c.movePieceToOverlay(1, upright: Self.whole)
    let up = try #require(upMade)
    #expect(c.clipOverlays[up].reframe == Self.path && c.clipOverlays[up].reframed)
    let crop = try #require(c.clipOverlays[up].crop)
    #expect(abs(crop.w / crop.h - 9.0 / 16) < 0.01, "its box is the edit's shape: \(crop)")
    #expect(c.leftOffMainTrack(up).isEmpty)
    let downMade = c.moveOverlayToMainTrack(up, upright: Self.whole)
    let down = try #require(downMade)
    #expect(c.pieces[down].reframe == Self.path)
    var (d, j) = try Self.cut()
    d.setClipOverlayReframe(j, Self.path, aspect: 1, whole: Self.whole)
    #expect(d.leftOffMainTrack(j).contains("Auto reframe"))
    let gone = d.moveOverlayToMainTrack(j, upright: Self.whole)
    let p = try #require(gone)
    #expect(d.pieces[p].reframe == nil)
  }

  /// The two-colour clip (white at its top left, 90 by 100, red under it) in a box 90 by 100 that follows a path from its
  /// left half to its right: white in the box at first, red once the box has moved over (a single frame, the full and the
  /// chunked render alike), and the chunk's key holding where the person is.
  @Test func itsDrawnFollowingThePath() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("overlay-reframe-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let bg = root.appendingPathComponent("bg.png"), video = root.appendingPathComponent("v.mov")
    try Base.writePhoto(bg, r: 0, g: 0, b: 1)
    try await ClipOverlayToolsRenderTests.writeTwoColours(video)
    let media = ["bg": bg, "v": video]
    let px = ShapeMaskTests.pixel
    let over: [String: Any] = ["clip": "v", "in": 0.0, "out": 2.0, "from": 0.0, "x": 0.5, "y": 0.5, "size": 0.5,
                               "crop": ["x": 0.0, "y": 0.0, "w": 90.0, "h": 100.0],
                               "reframe": ["path": [[0.0, 45.0, 50.0], [0.4, 45.0, 50.0], [0.6, 135.0, 50.0], [2.0, 135.0, 50.0]]]]
    let doc = try Base.doc(over)
    let full = root.appendingPathComponent("full.mp4"), chunked = root.appendingPathComponent("chunked.mp4")
    var options = RenderOptions(); options.audio = false
    _ = try await Renderer(doc, media: media).render(to: full, options: options)
    _ = try await ChunkedRender.render(doc, media: media, to: chunked, chunkDir: root.appendingPathComponent("chunks"), workers: 1)
    for (name, early, late) in [("a single frame", try await Renderer(doc, media: media).frame(at: 0.2, scale: 1), try await Renderer(doc, media: media).frame(at: 0.8, scale: 1)),
                                ("full render", try await KeyframeRenderTests.frame(full, at: 0.2), try await KeyframeRenderTests.frame(full, at: 0.8)),
                                ("chunked render", try await KeyframeRenderTests.frame(chunked, at: 0.2), try await KeyframeRenderTests.frame(chunked, at: 0.8))] {
      // (the box 90 by 100 about the frame's middle: x 45…135, y 110…210)
      #expect(Base.white(px(early, 90, 160)), "\(name): the box isn't on the person's first place: \(px(early, 90, 160))")
      #expect(Base.red(px(late, 90, 160)), "\(name): the box didn't follow the person: \(px(late, 90, 160))")
      #expect(Base.blue(px(late, 20, 160)) && Base.blue(px(late, 160, 160)), "\(name): the box changed size: \(px(late, 20, 160)) \(px(late, 160, 160))")
    }
    func key(_ o: [String: Any], frame: Int) throws -> String {
      let d = try Base.doc(o).resolvingPhotos(media)
      return ChunkedRender.descriptor(d, renderer: Renderer(d, media: media), frame: frame, graphicsKey: "")
    }
    var still = over; still["reframe"] = nil
    #expect(try key(over, frame: 24) != key(still, frame: 24), "where the person is isn't in the chunk's key")
    // and it holds where the person is at that frame: still on the left at 0.2 s, over on the right at 0.8 s
    func reframePart(_ k: String) -> String { k.components(separatedBy: "|").first { $0.hasPrefix("reframe:") } ?? "" }
    let early = reframePart(try key(over, frame: 6)), late = reframePart(try key(over, frame: 24))
    #expect(early == "reframe:45.0,50.0" && late == "reframe:135.0,50.0", "the key doesn't follow the person: \(early) \(late)")
  }
}
