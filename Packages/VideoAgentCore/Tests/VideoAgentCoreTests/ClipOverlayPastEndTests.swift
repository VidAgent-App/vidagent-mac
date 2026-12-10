// An overlay longer than what's left of the main track: it keeps its length and runs past the main track's end, and the
// video gets longer (TimelineCut.videoLength, EditDocument.duration), the edit's background behind it after the last
// clip. Added at the playhead, slid, trimmed, slowed, duplicated, lifted off the main track with Overlay, and kept as
// the main track changes under it; saved, it's as long in the whole saved video, a single frame and a chunked save.
import Testing
import Foundation
import AVFoundation
@testable import VideoAgentCore

@Suite struct ClipOverlayPastEndTests {
  /// A 4 s clip then a 3 s photo: 7 s.
  static func edit() -> [String: Any] {
    ["format": ["width": 1080, "height": 1920, "fps": 30], "pieces": [["clip": "A", "in": 0.0, "out": 4.0], ["clip": "P", "in": 0.0, "out": 3.0]]]
  }
  static func cut() -> TimelineCut { TimelineCut(edit: edit(), photos: ["P"], sourceLength: ["A": 9, "V": 6, "W": 2]) }

  /// Add overlay at the playhead keeps all of a video or a photo (a 40 s light added at 0:06 makes
  /// a 22 s video 46 s); at the very end it starts there; the main track's length is its own.
  @Test func addedWholeFromThePlayhead() throws {
    var c = Self.cut()
    let vMade = c.addClipOverlay("V", length: 6, photo: false, at: 5)
    let v = try #require(vMade)
    #expect(c.clipOverlays[v].from == 5 && c.clipOverlays[v].length == 6 && c.clipOverlays[v].b == 6)
    #expect(c.duration == 7 && c.videoLength == 11)
    // at the end of the video (the playhead can go no further): from there
    let pMade = c.addClipOverlay("Q", length: 3, photo: true, at: 11)
    let p = try #require(pMade)
    #expect(c.clipOverlays[p].from == 11 && c.clipOverlays[p].length == 3 && c.videoLength == 14)
    // never later than the video's end, never before its start
    var d = Self.cut()
    let late = d.addClipOverlay("Q", length: 3, photo: true, at: 50).map { d.clipOverlays[$0].from }
    let early = d.addClipOverlay("Q", length: 3, photo: true, at: -2).map { d.clipOverlays[$0].from }
    #expect(late == 7 && early == 0)
    // nothing on a video with no clips, nothing with no length
    var none = TimelineCut(edit: ["pieces": [] as [Any]])
    #expect(none.addClipOverlay("Q", length: 3, photo: true, at: 0) == nil)
    #expect(c.addClipOverlay("V", length: 0, photo: false, at: 1) == nil)
  }

  /// Slid: past the main track's end too, as far as where the video ends without it; trimmed: a photo's end as far as
  /// it's dragged, a video's as far as its footage; slowed: all its footage, longer.
  @Test func slidTrimmedAndSlowed() throws {
    var c = Self.cut()
    let vMade = c.addClipOverlay("V", length: 6, photo: false, at: 0)
    let v = try #require(vMade)
    #expect(c.videoLength == 7)
    #expect(c.moveClipOverlay(v, to: 5) && c.clipOverlays[v].from == 5 && c.videoLength == 11)
    // no further than the video's end without it (the main track's): no stretch of nothing before it
    #expect(c.moveClipOverlay(v, to: 20) && c.clipOverlays[v].from == 7 && c.videoLength == 13)
    #expect(c.videoLength(without: v) == 7)
    // its end: a video no further than its footage
    #expect(c.moveClipOverlay(v, to: 1) && c.trimClipOverlayEnd(v, to: 4))
    #expect(c.clipOverlays[v].to == 4 && c.videoLength == 7)
    #expect(c.trimClipOverlayEnd(v, to: 30) && c.clipOverlays[v].to == 7 && c.clipOverlays[v].b == 6)
    // slowed to half: all 6 s of its footage over 12 s
    #expect(c.setClipOverlaySpeed(v, 0.5) && c.clipOverlays[v].b == 6 && c.clipOverlays[v].length == 12 && c.videoLength == 13)
    // a photo's end as far as it's dragged
    let pMade = c.addClipOverlay("Q", length: 3, photo: true, at: 2)
    let p = try #require(pMade)
    #expect(c.trimClipOverlayEnd(p, to: 20) && c.clipOverlays[p].to == 20 && c.videoLength == 20)
    // with another overlay past the end, one can be slid as far as that one's end
    #expect(c.videoLength(without: v) == 20)
    // a photo shows 600 s at most
    #expect(c.trimClipOverlayEnd(p, to: 10_000) && c.clipOverlays[p].length == TimelineCut.longestPhotoOverlay)
  }

  @Test func aCopyGoesStraightAfter() throws {
    var c = Self.cut()
    let vMade = c.addClipOverlay("V", length: 6, photo: false, at: 0)
    let v = try #require(vMade)
    let kMade = c.duplicateClipOverlay(v)
    let k = try #require(kMade)
    #expect(c.clipOverlays[k].from == 6 && c.clipOverlays[k].length == 6 && c.videoLength == 12)
    #expect(c.clipOverlayRows[k] == c.clipOverlayRows[v], "on the same row")
  }

  /// The main track changing under them: one over it stays on its footage and keeps its length (running on past the end
  /// when the main track gets shorter); one that starts after the main track's end has nothing under it and stays at its
  @Test func theyKeepTheirLengthAsTheMainTrackChanges() throws {
    var c = Self.cut()
    let vMade = c.addClipOverlay("V", length: 6, photo: false, at: 3)
    let v = try #require(vMade)
    let pMade = c.addClipOverlay("Q", length: 2, photo: true, at: 9)
    let p = try #require(pMade)
    let vTag = c.clipOverlays[v].tag.value, pTag = c.clipOverlays[p].tag.value
    #expect(c.videoLength == 11)
    // the photo deleted: the main track 3 s shorter
    let old = c.pieces
    c.pieces.remove(at: 1)
    c.soundsFollow(old)
    let v2 = try #require(c.clipOverlays.firstIndex { $0.tag.value == vTag }), p2 = try #require(c.clipOverlays.firstIndex { $0.tag.value == pTag })
    #expect(c.clipOverlays[v2].from == 3 && c.clipOverlays[v2].length == 6 && c.clipOverlays[v2].b == 6)
    #expect(c.clipOverlays[p2].from == 9 && c.clipOverlays[p2].length == 2, "at its time: \(c.clipOverlays[p2].from) \(c.clipOverlays[p2].length)")
    #expect(c.duration == 4 && c.videoLength == 11)
    // a clip added at the end: the one over the main track stays on its footage, the copy straight after it stays there
    var d = Self.cut()
    let aMade = d.addClipOverlay("V", length: 6, photo: false, at: 3)
    let a = try #require(aMade)
    let bMade = d.duplicateClipOverlay(a)
    let b = try #require(bMade)
    let aTag = d.clipOverlays[a].tag.value, bTag = d.clipOverlays[b].tag.value
    let before = d.pieces
    d.pieces.append(d.pieces[0])
    d.soundsFollow(before)
    let a2 = try #require(d.clipOverlays.first { $0.tag.value == aTag }), b2 = try #require(d.clipOverlays.first { $0.tag.value == bTag })
    #expect(a2.from == 3 && a2.to == 9 && b2.from == 9 && b2.to == 15, "\(a2.from) \(b2.from)")
  }

  /// Overlay on a clip: the clip goes up where it was, all of it, the video staying as long; the last clip too,
  /// and one longer than what's after it.
  @Test func liftedWholeWhereItWas() throws {
    var pop = TimelineCut(edit: ["format": ["width": 720, "height": 1280, "fps": 30],
                                 "pieces": [["clip": "S", "in": 0.0, "out": 3.0], ["clip": "V", "in": 0.0, "out": 6.1]]], photos: ["S"], sourceLength: ["V": 6.1])
    let made = pop.movePieceToOverlay(1, upright: CGSize(width: 720, height: 1280))
    let j = try #require(made)
    #expect(pop.duration == 3 && pop.clipOverlays[j].from == 3 && pop.clipOverlays[j].a == 0 && pop.clipOverlays[j].b == 6.1)
    #expect(abs(pop.videoLength - 9.1) < 1e-9, "the video stays 9.1 s")
    // then slid to the start, under the photo: the video is the overlay's 6.1 s
    #expect(pop.moveClipOverlay(j, to: 0) && abs(pop.videoLength - 6.1) < 1e-9)
    // the last clip lifted with an overlay already after it: that one stays where it is
    var after = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 3.0], ["clip": "B", "in": 0.0, "out": 3.0]]], sourceLength: ["A": 9, "B": 9, "X": 9])
    let xMade = after.addClipOverlay("X", length: 3, photo: false, at: 6)
    let x = try #require(xMade)
    let xTag = after.clipOverlays[x].tag.value
    let liftMade = after.movePieceToOverlay(1, upright: CGSize(width: 1920, height: 1080))
    let lift = try #require(liftMade)
    let x2 = try #require(after.clipOverlays.first { $0.tag.value == xTag })
    #expect(after.clipOverlays[lift].from == 3 && x2.from == 6 && after.videoLength == 9, "\(after.clipOverlays[lift].from) \(x2.from)")
    // a clip in the middle longer than what's after it: where it was, all of it
    var mid = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 2.0], ["clip": "B", "in": 1.0, "out": 6.0], ["clip": "C", "in": 0.0, "out": 1.0]]],
                          sourceLength: ["A": 9, "B": 9, "C": 9])
    let mMade = mid.movePieceToOverlay(1, upright: CGSize(width: 1920, height: 1080))
    let m = try #require(mMade)
    #expect(mid.clipOverlays[m].from == 2 && mid.clipOverlays[m].a == 1 && mid.clipOverlays[m].b == 6 && mid.duration == 3 && mid.videoLength == 7)
  }

  /// Saved and read back: the edit's overlay runs past the pieces, and the saved video's length takes it in.
  @Test func savedTheVideoIsAsLong() throws {
    var c = Self.cut()
    _ = c.addClipOverlay("V", length: 6, photo: false, at: 5)
    let out = c.apply(to: Self.edit())
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: out))
    #expect(doc.mainDuration == 7 && doc.duration == 11)
    let back = TimelineCut(edit: out, photos: ["P"], sourceLength: ["A": 9, "V": 6])
    #expect(back.clipOverlays.first?.length == 6 && back.videoLength == 11)
    // music with no end of its own plays to the video's end, past the main track's with the overlay, as the render plays it
    var music = out
    music["audio"] = ["tracks": [["clip": "M", "from": 0.0]]]
    let heard = TimelineCut(edit: music, photos: ["P"], sourceLength: ["A": 9, "V": 6, "M": 60])
    #expect(heard.tracks.first?.to == 11)
    // an overlay that can't be drawn doesn't make it longer
    var bad = doc
    bad.clipOverlays.append(EditDocument.ClipOverlay(clip: "V", in: 2, out: 1, from: 30, x: 0.5, y: 0.5, size: 1))
    #expect(bad.duration == 11)
  }
}

/// The saved video goes on past the main track's end while an overlay does: the overlay over the edit's background there,
/// in a single frame, the whole saved video (as long as the overlay) and a chunked save.
@Suite(.media) struct ClipOverlayPastEndRenderTests {
  @Test func theSavedVideoGoesOnWithTheOverlay() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("overlay-past-end-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let bg = root.appendingPathComponent("bg.png"), video = root.appendingPathComponent("v.mov")
    try ClipOverlayRenderTests.writePhoto(bg, r: 0, g: 0, b: 1)
    try await KeyframeRenderTests.writeClip(video)              // red, a white square at its top left, 2.2 s
    let media = ["bg": bg, "v": video]
    // a 1 s blue photo, the red clip at half size in the middle from 0.5 s for 2 s: the video is 2.5 s
    var cut = TimelineCut(edit: ["format": ["width": 180, "height": 320, "fps": 30], "pieces": [["clip": "bg", "in": 0.0, "out": 1.0, "pushIn": 0.0]]],
                          photos: ["bg"], sourceLength: ["v": 2.2])
    let made = cut.addClipOverlay("v", length: 2, photo: false, aspect: 180.0 / 320, at: 0.5)
    let j = try #require(made)
    cut.placeClipOverlay(j, x: 0.5, y: 0.5, size: 0.5, rotate: 0)
    let e = cut.apply(to: ["format": ["width": 180, "height": 320, "fps": 30], "pieces": [["clip": "bg", "in": 0.0, "out": 1.0, "pushIn": 0.0]]])
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: e))
    #expect(doc.duration == 2.5)
    let px = ShapeMaskTests.pixel, red = ClipOverlayRenderTests.red, blue = ClipOverlayRenderTests.blue
    func black(_ p: [Int]) -> Bool { p.allSatisfy { $0 < 40 } }
    // on the photo: blue round it; past it: the edit's background (black) round it
    let on = try await Renderer(doc, media: media).frame(at: 0.7, scale: 1), past = try await Renderer(doc, media: media).frame(at: 2.0, scale: 1)
    #expect(red(px(on, 90, 160)) && blue(px(on, 10, 10)), "\(px(on, 90, 160)) \(px(on, 10, 10))")
    #expect(red(px(past, 90, 160)) && black(px(past, 10, 10)), "\(px(past, 90, 160)) \(px(past, 10, 10))")
    let full = root.appendingPathComponent("full.mp4"), chunked = root.appendingPathComponent("chunked.mp4")
    var o = RenderOptions(); o.audio = false
    _ = try await Renderer(doc, media: media).render(to: full, options: o)
    _ = try await ChunkedRender.render(doc, media: media, to: chunked, chunkDir: root.appendingPathComponent("chunks"), workers: 1)
    for (name, url) in [("full render", full), ("chunked render", chunked)] {
      let length = try await AVURLAsset(url: url).load(.duration).seconds
      #expect(abs(length - 2.5) < 0.05, "\(name) is \(length) s")
      let f = try await KeyframeRenderTests.frame(url, at: 2.0)
      #expect(red(px(f, 90, 160)) && black(px(f, 10, 10)), "\(name): \(px(f, 90, 160)) \(px(f, 10, 10))")
      let g = try await KeyframeRenderTests.frame(url, at: 0.7)
      #expect(red(px(g, 90, 160)) && blue(px(g, 10, 10)), "\(name): \(px(g, 90, 160)) \(px(g, 10, 10))")
    }
  }
}
