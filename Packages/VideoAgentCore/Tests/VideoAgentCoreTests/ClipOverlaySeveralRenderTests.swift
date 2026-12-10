// Several overlays at once in the saved video: of two that show together the one the lane has on the lower row (the
// later in the edit's list) is drawn in front, in a single frame, the full render and the chunked render; Layers and a
// drag to another row change it there too; the chunk's key changes when the order does; and as many overlay videos as
// can show at once (six) are read and drawn together.
import Testing
import Foundation
import CoreImage
import AVFoundation
@testable import VideoAgentCore

@Suite(.media) struct ClipOverlaySeveralRenderTests {
  typealias Base = ClipOverlayRenderTests

  /// A blue photo for 2 s, 180 × 320, as the editor's cut.
  static func cut(photos: Set<String>) -> (edit: [String: Any], cut: TimelineCut) {
    let e: [String: Any] = ["format": ["width": 180, "height": 320, "fps": 30], "pieces": [["clip": "bg", "in": 0.0, "out": 2.0, "pushIn": 0.0]]]
    return (e, TimelineCut(edit: e, photos: photos.union(["bg"])))
  }
  static func doc(_ cut: TimelineCut, _ e: [String: Any]) throws -> EditDocument {
    try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: cut.apply(to: e)))
  }

  @Test func theOverlayInFrontIsTheOneTheLaneShowsLowest() async throws {
    TimelineCut.clipOverlayVideosForTests = 6           // (written for six: every device takes six)
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("overlay-several-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let bg = root.appendingPathComponent("bg.png"), red = root.appendingPathComponent("r.png"), green = root.appendingPathComponent("g.png")
    try Base.writePhoto(bg, r: 0, g: 0, b: 1)
    try Base.writePhoto(red, r: 1, g: 0, b: 0)
    try Base.writePhoto(green, r: 0, g: 1, b: 0)
    let media = ["bg": bg, "r": red, "g": green]
    let px = ShapeMaskTests.pixel

    // red from 0.2 s, green from 0.6 s, both to the end: red at the left of the middle, green at the right, the two
    // over each other across the frame's middle (x 68…112); red alone at x 30, green alone at x 150
    var (e, cut) = Self.cut(photos: ["r", "g"])
    let rMade = cut.addClipOverlay("r", length: 1.8, photo: true, aspect: 180.0 / 320, at: 0.2)
    let gMade = cut.addClipOverlay("g", length: 1.4, photo: true, aspect: 180.0 / 320, at: 0.6)
    var r = try #require(rMade), g = try #require(gMade)
    cut.placeClipOverlay(r, x: 0.375, y: 0.5, size: 0.5, rotate: 0)
    cut.placeClipOverlay(g, x: 0.625, y: 0.5, size: 0.5, rotate: 0)
    #expect(cut.clipOverlayRows == [0, 1], "green, added over red, is on the row below it")
    func frame(_ c: TimelineCut, at t: Double = 1.0) async throws -> CGImage { try await Renderer(try Self.doc(c, e), media: media).frame(at: t, scale: 1) }
    /// Which of the two is in front where they overlap, with each showing where it's alone and the main track round them.
    func front(_ f: CGImage, _ what: String) -> String {
      #expect(Base.red(px(f, 30, 160)) && Base.green(px(f, 150, 160)) && Base.blue(px(f, 90, 20)), "\(what): the two aren't where they were put")
      return Base.green(px(f, 90, 160)) ? "green" : Base.red(px(f, 90, 160)) ? "red" : "neither \(px(f, 90, 160))"
    }
    var f = try await frame(cut)
    #expect(front(f, "as added") == "green")
    // before green starts, red shows whole
    f = try await frame(cut, at: 0.4)
    #expect(Base.red(px(f, 90, 160)))

    // Layers › Front on red: red in front, on the lower row
    let asAdded = cut
    r = cut.arrangeClipOverlay(r, front: true)
    g = try #require(cut.clipOverlays.firstIndex { $0.clip == "g" })
    #expect(cut.clipOverlayRows[r] == 1 && cut.clipOverlayRows[g] == 0)
    f = try await frame(cut)
    #expect(front(f, "red to the front") == "red")
    // Back puts it behind again; and red dragged down a row (green's is taken: the next) is in front once more
    var back = cut
    back.arrangeClipOverlay(r, front: false)
    f = try await frame(back)
    #expect(front(f, "red to the back") == "green" && back == asAdded)
    var dragged = asAdded
    let rr = dragged.moveClipOverlay(0, rows: 1)
    f = try await frame(dragged)
    #expect(dragged.clipOverlayRows[rr] == 1 && front(f, "red dragged a row down") == "red")

    // the saved video, whole and in chunks (two workers), draws the same one in front, for each order
    for (order, c, want) in [("as added", asAdded, "green"), ("red in front", cut, "red")] {
      let d = try Self.doc(c, e)
      let full = root.appendingPathComponent("full-\(want).mp4"), chunked = root.appendingPathComponent("chunked-\(want).mp4")
      var o = RenderOptions(); o.audio = false
      _ = try await Renderer(d, media: media).render(to: full, options: o)
      _ = try await ChunkedRender.render(d, media: media, to: chunked, chunkDir: root.appendingPathComponent("chunks-\(want)"), workers: 2)
      for (name, url) in [("full render", full), ("chunked render", chunked)] {
        let both = try await KeyframeRenderTests.frame(url, at: 1.0), alone = try await KeyframeRenderTests.frame(url, at: 0.4)
        #expect(front(both, "\(name), \(order)") == want, "\(name), \(order)")
        #expect(Base.red(px(alone, 90, 160)), "\(name), \(order): red alone before green starts")
      }
    }

    // a chunk is kept by what it shows: the two the other way round is another picture where they both show, the same
    // one where only red does
    let a = try Self.doc(asAdded, e).resolvingPhotos(media), b = try Self.doc(cut, e).resolvingPhotos(media)
    func key(_ d: EditDocument, _ frame: Int) -> String { ChunkedRender.descriptor(d, renderer: Renderer(d, media: media), frame: frame, graphicsKey: "") }
    #expect(key(a, 30) != key(b, 30), "the order changed and the chunk's key didn't")
    #expect(key(a, 12) == key(b, 12), "a frame with one overlay on it shouldn't change with the order")
    #expect(key(a, 3) == key(b, 3))
    // the same order again is the same key (a reorder undone keeps its chunks)
    let again = try Self.doc(back, e).resolvingPhotos(media)
    #expect(key(a, 30) == key(again, 30))
  }

  @Test func asManyOverlayVideosAsCanShowAtOnceAreDrawnTogether() async throws {
    TimelineCut.clipOverlayVideosForTests = 6           // (written for six: every device takes six)
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("overlay-six-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let bg = root.appendingPathComponent("bg.png"), video = root.appendingPathComponent("v.mov"), photo = root.appendingPathComponent("p.png")
    try Base.writePhoto(bg, r: 0, g: 0, b: 1)
    try Base.writePhoto(photo, r: 0, g: 1, b: 0)
    try await KeyframeRenderTests.writeClip(video)              // red, a white square at its top left; 180 × 320
    let media = ["bg": bg, "v": video, "p": photo]
    let px = ShapeMaskTests.pixel
    let n = TimelineCut.clipOverlayVideosAtOnce

    // six videos from 0.4 s, each a sixth of the frame wide in a row across it (x 15, 45 … 165), and a seventh refused
    var (e, cut) = Self.cut(photos: ["p"])
    for k in 0..<n {
      let made = cut.addClipOverlay("v", length: 2, photo: false, aspect: 180.0 / 320, at: 0.4)
      let j = try #require(made)
      cut.placeClipOverlay(j, x: (Double(k) + 0.5) / Double(n), y: 0.5, size: 1 / Double(n), rotate: 0)
    }
    let refused = cut.addClipOverlay("v", length: 2, photo: false, aspect: 180.0 / 320, at: 0.4)
    #expect(refused == nil && cut.clipOverlays.count == n && cut.clipOverlayRows == Array(0..<n))
    let d = try Self.doc(cut, e)
    #expect(d.clipOverlayVideoPeak(media: media) == n)

    // each of the six shows its own picture at its place: its red, the main track above and below it
    func check(_ f: CGImage, _ what: String) {
      for k in 0..<n {
        let x = Int((Double(k) + 0.5) / Double(n) * 180)
        #expect(Base.red(px(f, x + 6, 172)), "\(what): overlay \(k + 1) isn't drawn at x \(x + 6): \(px(f, x + 6, 172))")
      }
      #expect(Base.blue(px(f, 90, 60)) && Base.blue(px(f, 90, 260)), "\(what): the main track doesn't show round them")
    }
    check(try await Renderer(d, media: media).frame(at: 1.0, scale: 1), "a frame")
    let full = root.appendingPathComponent("full.mp4"), chunked = root.appendingPathComponent("chunked.mp4")
    var o = RenderOptions(); o.audio = false
    let t0 = Date()
    _ = try await Renderer(d, media: media).render(to: full, options: o)
    let t1 = Date()
    _ = try await ChunkedRender.render(d, media: media, to: chunked, chunkDir: root.appendingPathComponent("chunks"), workers: 2)
    print(String(format: "six overlay videos at once, 2 s at 180 × 320: full render %.2f s, chunked %.2f s", t1.timeIntervalSince(t0), Date().timeIntervalSince(t1)))
    check(try await KeyframeRenderTests.frame(full, at: 1.0), "the full render")
    check(try await KeyframeRenderTests.frame(chunked, at: 1.0), "the chunked render")
    let early = try await KeyframeRenderTests.frame(chunked, at: 0.2)
    #expect(Base.blue(px(early, 20, 172)), "before they start, the main track")

    // under a limit of three readers the chunked save keeps the decoders open at once: two workers up to three overlay
    // videos at a moment, one worker past that; photos need no decoder. (That limit asked for by name: a Mac shares
    // up to twelve between two workers, so this Mac's own answer is two for all of these.)
    #expect(ChunkedRender.readersForTwoWorkers == 12 && ChunkedRender.workers(2, for: d, media: media) == 2)
    #expect(ChunkedRender.workers(2, for: d, media: media, readers: 3) == 1)
    var three = d; three.clipOverlays = Array(d.clipOverlays.prefix(3))
    #expect(three.clipOverlayVideoPeak(media: media) == 3 && ChunkedRender.workers(2, for: three, media: media, readers: 3) == 2)
    var four = d; four.clipOverlays = Array(d.clipOverlays.prefix(4))
    #expect(ChunkedRender.workers(2, for: four, media: media, readers: 3) == 1 && ChunkedRender.workers(1, for: three, media: media, readers: 3) == 1)
    var apart = four                                             // four videos, never more than two at a moment
    apart.clipOverlays[2].from = 1.2; apart.clipOverlays[3].from = 1.2
    apart.clipOverlays[0].out = 0.8; apart.clipOverlays[1].out = 0.8
    #expect(apart.clipOverlayVideoPeak(media: media) == 2 && ChunkedRender.workers(2, for: apart, media: media, readers: 3) == 2)
    var stills = d
    for j in stills.clipOverlays.indices { stills.clipOverlays[j].clip = "p"; stills.clipOverlays[j].in = 0; stills.clipOverlays[j].out = 1.5 }
    #expect(stills.clipOverlayVideoPeak(media: media) == 0 && ChunkedRender.workers(2, for: stills, media: media, readers: 3) == 2)
    // a B-roll showing with them is a reader too, and the speaker over it another: two overlay videos with one is four
    var e2 = cut.apply(to: e)
    e2["broll"] = [["clip": "v", "srcIn": 0.0, "from": 0.4, "to": 1.0]]
    var cutaway = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: e2))
    cutaway.clipOverlays = Array(cutaway.clipOverlays.prefix(2))
    #expect(cutaway.clipOverlayReaderPeak(media: media) == 4 && ChunkedRender.workers(2, for: cutaway, media: media, readers: 3) == 1)
    cutaway.clipOverlays = Array(cutaway.clipOverlays.prefix(1))
    #expect(cutaway.clipOverlayReaderPeak(media: media) == 3 && ChunkedRender.workers(2, for: cutaway, media: media, readers: 3) == 2)
    // a B-roll that starts while three overlay videos show is counted where it starts, not only where they do
    var later = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: e2))
    later.clipOverlays = Array(later.clipOverlays.prefix(3))
    later.broll[0].from = 0.9; later.broll[0].to = 1.5
    #expect(later.clipOverlayVideoPeak(media: media) == 3 && later.clipOverlayReaderPeak(media: media) == 5 && ChunkedRender.workers(2, for: later, media: media, readers: 3) == 1)
    later.broll[0].from = 0.0; later.broll[0].to = 0.3                // gone before they start: three readers, two workers
    #expect(later.clipOverlayReaderPeak(media: media) == 3 && ChunkedRender.workers(2, for: later, media: media, readers: 3) == 2)
    // with no overlay video the B-roll alone renders as it always did
    cutaway.clipOverlays = []
    #expect(cutaway.clipOverlayReaderPeak(media: media) == 0 && ChunkedRender.workers(2, for: cutaway, media: media, readers: 3) == 2)
  }
}
