// Reverse on a video overlay: its footage plays backwards, from its end to its start, where it was on its row and as
// long; at one speed (refused with a curve or a velocity effect, or past 10x, and turned off by them); its trims and
// split taking footage off the end each plays; saved and read back, by the render's document too; dropped by Replace; up
// from and down to the main track; frozen on the frame it shows; and drawn backwards from its reversed copy in a single
// frame, the full and the chunked render.
import Testing
import Foundation
import CoreGraphics
import AVFoundation
@testable import VideoAgentCore

@Suite(.media) struct ClipOverlayReverseTests {
  typealias Base = ClipOverlayRenderTests

  static let edit: [String: Any] = ["format": ["width": 1080, "height": 1920, "fps": 30], "pieces": [["clip": "A", "in": 0.0, "out": 4.0], ["clip": "B", "in": 0.0, "out": 4.0]]]
  static func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-6 }

  /// "V" on the lane from 1 s, its footage 2 to 6, played backwards.
  static func cut() throws -> (TimelineCut, Int) {
    var c = TimelineCut(edit: edit, sourceLength: ["A": 9, "B": 9, "V": 9, "W": 9])
    let made = c.addClipOverlay("V", length: 9, photo: false, aspect: 16.0 / 9, at: 1, part: 2...6)
    let i = try #require(made)
    let ok = c.reverseClipOverlay(i)
    #expect(ok && c.clipOverlays[i].reversed)
    return (c, i)
  }

  @Test func itPlaysBackwardsWhereItWasAndAsLong() throws {
    var (c, i) = try Self.cut()
    let o = c.clipOverlays[i]
    #expect(Self.near(o.from, 1) && Self.near(o.length, 4) && o.a == 2 && o.b == 6)
    #expect(Self.near(o.source(at: 1), 6) && Self.near(o.source(at: 3), 4) && Self.near(o.source(at: 4.9), 2.1))
    #expect(Self.near(o.timeline(of: 5), 2) && Self.near(o.timeline(of: 2.5), 4.5))
    // its timing as a piece's: the clip's own maps mirrored (its beat marks and keyframes go through them)
    #expect(o.timing.reversed && Self.near(o.timing.footage(atTimeline: 1), 5))
    // at 2x, still from its end
    do { let ok = c.setClipOverlaySpeed(i, 2); #expect(ok) }
    #expect(c.clipOverlays[i].reversed && Self.near(c.clipOverlays[i].source(at: 2), 4) && Self.near(c.clipOverlays[i].length, 2))
    // forwards again
    do { let ok = c.reverseClipOverlay(i); #expect(ok) }
    #expect(!c.clipOverlays[i].reversed && Self.near(c.clipOverlays[i].source(at: 2), 4))
  }

  /// At one speed: a curve, a velocity effect or past 10x refuse it, and each turns it off.
  @Test func atOneSpeedUpTo10x() throws {
    var (c, i) = try Self.cut()
    do { let ok = c.setClipOverlayCurve(i, "montage"); #expect(ok) }
    #expect(!c.clipOverlays[i].reversed, "a curve plays it forwards")
    #expect(c.clipOverlayReverseRefusal(i) == .timed)
    let refused = c.reverseClipOverlay(i)
    #expect(!refused && !c.clipOverlays[i].reversed)
    var (d, j) = try Self.cut()
    do { let ok = d.setClipOverlaySpeed(j, 20); #expect(ok) }
    #expect(!d.clipOverlays[j].reversed && d.clipOverlayReverseRefusal(j) == .fast)
    var (e, k) = try Self.cut()
    let photoMade = e.addClipOverlay("P", length: 3, photo: true, aspect: 1, at: 6)
    let p = try #require(photoMade)
    #expect(e.clipOverlayReverseRefusal(p) == .photo)
    _ = k
  }

  /// A trim at its start takes footage off its end (which its start plays), one at its end off its start; a split's
  /// first half plays the end of its footage, the second its start.
  @Test func itsTrimsAndSplitCutTheEndEachPlays() throws {
    var (c, i) = try Self.cut()
    do { let ok = c.trimClipOverlayStart(i, to: 2); #expect(ok) }
    var o = c.clipOverlays[i]
    #expect(Self.near(o.from, 2) && Self.near(o.b, 5) && Self.near(o.a, 2) && Self.near(o.to, 5) && Self.near(o.source(at: 2), 5))
    do { let ok = c.trimClipOverlayStart(i, to: 0.5); #expect(ok) }
    o = c.clipOverlays[i]
    #expect(Self.near(o.from, 0.5) && Self.near(o.b, 6.5), "trimmed back out, the footage after its end comes back: \(o.from) \(o.b)")
    do { let ok = c.trimClipOverlayEnd(i, to: 4); #expect(ok) }
    o = c.clipOverlays[i]
    #expect(Self.near(o.to, 4) && Self.near(o.a, 3) && Self.near(o.b, 6.5), "its end trimmed: footage off its start: \(o.a)")
    var (d, j) = try Self.cut()
    let rightMade = d.splitClipOverlay(j, at: 3)
    let r = try #require(rightMade)
    let left = d.clipOverlays[j], right = d.clipOverlays[r]
    #expect(left.reversed && right.reversed)
    #expect(Self.near(left.a, 4) && Self.near(left.b, 6) && Self.near(left.from, 1) && Self.near(right.a, 2) && Self.near(right.b, 4) && Self.near(right.from, 3))
    #expect(Self.near(left.source(at: 2), d.clipOverlays[j].source(at: 2)) && Self.near(right.source(at: 4), 3), "each plays what the whole did there")
  }

  @Test func savedReadBackAndByTheRendersDocument() throws {
    let (c, i) = try Self.cut()
    let saved = c.apply(to: Self.edit)
    let list = try #require(saved["clipOverlays"] as? [[String: Any]])
    #expect(list[i]["reverse"] as? Bool == true && list[i]["in"] as? Double == 2 && list[i]["out"] as? Double == 6)
    let back = TimelineCut(edit: saved, sourceLength: ["V": 9])
    #expect(back.clipOverlays[i].reversed && back.clipOverlay(i) == c.clipOverlay(i))
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: saved))
    #expect(doc.clipOverlays[i].reversed && Self.near(doc.clipOverlays[i].source(at: 3), 4) && Self.near(doc.clipOverlays[i].timeline(of: 4), 3))
    // written with a curve, it's read forwards (as it's drawn)
    var items = list; items[i]["curve"] = ["points": [[0.0, 1.0], [1.0, 2.0]]]
    var curved = saved; curved["clipOverlays"] = items
    #expect(!TimelineCut(edit: curved, sourceLength: ["V": 9]).clipOverlays[i].reversed)
    let curvedDoc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: curved))
    #expect(!curvedDoc.clipOverlays[i].reversed)
    // forwards: no field
    var f = c; _ = f.reverseClipOverlay(i)
    #expect((f.apply(to: Self.edit)["clipOverlays"] as? [[String: Any]])?[i]["reverse"] == nil)
  }

  @Test func replaceDropsItAndItGoesUpAndDownWithTheClip() throws {
    var (c, i) = try Self.cut()
    let replaced = c.replaceClipOverlay(i, with: "W", length: 9, photo: false, aspect: 16.0 / 9, was: 16.0 / 9)
    #expect(replaced && !c.clipOverlays[i].reversed)
    var d = TimelineCut(edit: Self.edit, sourceLength: ["A": 9, "B": 9])
    do { let ok = d.reverse(1); #expect(ok) }
    #expect(!d.leftOffOverlay(1).contains("Reverse"))
    let upright = CGSize(width: 1920, height: 1080)
    let upMade = d.movePieceToOverlay(1, upright: upright)
    let up = try #require(upMade)
    #expect(d.clipOverlays[up].reversed && d.clipOverlays[up].a == 0 && d.clipOverlays[up].b == 4)
    let downMade = d.moveOverlayToMainTrack(up, upright: upright)
    let down = try #require(downMade)
    #expect(d.pieces[down].reversed)
  }

  @Test func frozenOnTheFrameItShows() throws {
    var (c, i) = try Self.cut()
    let spot = try #require(c.clipOverlayFreezeSpot(i, at: 2))
    #expect(spot.splits && abs(spot.source - 5) < 0.0015, "the frame ending at the cut: \(spot.source)")
    let first = try #require(c.clipOverlayFreezeSpot(i, at: 1.02))
    #expect(!first.splits && first.source > 5.99, "its first frame is its footage's last: \(first.source)")
    let made = c.freezeClipOverlay(i, at: 2, still: "S", upright: CGSize(width: 1920, height: 1080))
    let k = try #require(made)
    #expect(c.clipOverlays[k].frozen.map { abs($0.t - 5) < 0.0015 } == true)
    let parts = c.clipOverlays.filter { !$0.photo }.sorted { $0.from < $1.from }
    #expect(parts.count == 2 && Self.near(parts[0].a, 5) && Self.near(parts[0].b, 6) && Self.near(parts[1].a, 2) && Self.near(parts[1].b, 5) && parts.allSatisfy(\.reversed))
  }

  /// Edge cases: past 10x it plays forwards everywhere (read back, the render's document, lifted); Replace keeps
  /// its keyframes where they were on the timeline; Extract audio refuses it; the Speed ruler, moved back from past 10x,
  /// brings Reverse back; a reversed clip faster than 10x goes up forwards and says so.
  @Test func edgeCases() throws {
    var (c, i) = try Self.cut()
    // past 10x, written by hand: forwards in the editor and in the render's document
    var e = c.apply(to: Self.edit)
    var items = try #require(e["clipOverlays"] as? [[String: Any]]); items[i]["speed"] = 20.0; e["clipOverlays"] = items
    #expect(!TimelineCut(edit: e, sourceLength: ["V": 9]).clipOverlays[i].reversed)
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: e))
    #expect(!doc.clipOverlays[i].reversed && Self.near(doc.clipOverlays[i].source(at: 1.1), 4))
    // Replace: a keyframe 1 s into it on the timeline (footage 5, played backwards) stays 1 s in on the new footage
    c.addClipOverlayKeyframe(i, at: 2)
    #expect(c.clipOverlays[i].keyframes.first.map { Self.near($0.t, 5) } == true)
    var r = c
    let replaced = r.replaceClipOverlay(i, with: "W", length: 9, photo: false, aspect: 16.0 / 9, was: 16.0 / 9)
    #expect(replaced && !r.clipOverlays[i].reversed)
    #expect(r.clipOverlays[i].keyframes.first.map { Self.near(r.clipOverlays[i].timeline(of: $0.t), 2) } == true, "the keyframe moved on the timeline: \(r.clipOverlays[i].keyframes)")
    // Extract audio refused (its sound plays backwards)
    var x = c
    let extracted = x.extractClipOverlayAudio(i)
    #expect(extracted == nil)
    // the Speed ruler: past 10x and back, from where it opened, Reverse back
    var s = c
    let base = s
    _ = s.setClipOverlaySpeed(i, 20)
    #expect(!s.clipOverlays[i].reversed)
    s.restoreClipOverlayFootage(i, from: base)
    _ = s.setClipOverlaySpeed(i, 2)
    #expect(s.clipOverlays[i].reversed, "the ruler moved back left it forwards")
    // a reversed clip at 20x goes up forwards, and says so
    var d = TimelineCut(edit: Self.edit, sourceLength: ["A": 9, "B": 9])
    _ = d.reverse(1)
    d.setSpeed(1, 20)
    #expect(d.leftOffOverlay(1).contains("Reverse"))
    let lifted = d.movePieceToOverlay(1, upright: CGSize(width: 1920, height: 1080))
    let up = try #require(lifted)
    #expect(!d.clipOverlays[up].reversed)
  }

  /// Its sound backwards in the saved video: half a second of a tone, then silence, played backwards is silence first and
  /// the tone at its end; and levelled as it plays forwards (the same loudness either way).
  @Test func itsSoundIsBackwardsAndLevelledInTheSavedVideo() async throws {
    let sr = 48_000.0
    let samples = (0..<96_000).map { i -> Float in i < 24_000 ? Float(sin(2 * .pi * 440 * Double(i) / sr) * 0.5) : 0 }
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("overlay-reverse-\(UUID().uuidString).wav")
    defer { try? FileManager.default.removeItem(at: url) }
    try AudioDecoder.writeWAV(MonoAudio(sampleRate: sr, samples: samples), to: url)
    func mix(_ reverse: Bool) async throws -> [Float] {
      let json = #"{"pieces":[{"clip":"v","in":0,"out":2}],"audio":{"muteClips":true},"clipOverlays":["#
        + #"{"clip":"o","in":0,"out":2,"from":0,"x":0.5,"y":0.5,"size":0.5"# + (reverse ? #","reverse":true"# : "") + "}]}"
      let doc = try JSONDecoder().decode(EditDocument.self, from: Data(json.utf8))
      return try await VoiceBuilder(doc: doc, asset: { _ in AVURLAsset(url: url) }).build().samples
    }
    func peak(_ m: [Float], _ a: Double, _ b: Double) -> Float { m[Int(a * sr)..<Int(b * sr)].map(abs).max() ?? 0 }
    let fwd = try await mix(false), back = try await mix(true)
    #expect(peak(fwd, 0.1, 0.4) > 0.05 && peak(fwd, 1.6, 1.9) < 0.005, "forwards: the tone first")
    #expect(peak(back, 0.1, 0.4) < 0.005 && peak(back, 1.6, 1.9) > 0.05, "backwards: silence first, the tone at its end: \(peak(back, 0.1, 0.4)) \(peak(back, 1.6, 1.9))")
    #expect(abs(peak(back, 1.6, 1.9) - peak(fwd, 0.1, 0.4)) < 0.02, "levelled differently backwards: \(peak(back, 1.6, 1.9)) \(peak(fwd, 0.1, 0.4))")
  }

  /// The two-colour clip (red its first second, green after) as an overlay over its first 2 s, played backwards: green
  /// first (its footage's end), red after, in a single frame, the full and the chunked render, read from its reversed copy.
  @Test func itsDrawnBackwards() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("overlay-reverse-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let bg = root.appendingPathComponent("bg.png"), video = root.appendingPathComponent("v.mov")
    try Base.writePhoto(bg, r: 0, g: 0, b: 1)
    try await ClipOverlayToolsRenderTests.writeTwoColours(video)
    let media = ["bg": bg, "v": video]
    let px = ShapeMaskTests.pixel
    let over: [String: Any] = ["clip": "v", "in": 0.0, "out": 2.0, "from": 0.0, "x": 0.5, "y": 0.5, "size": 0.5, "reverse": true]
    let doc = try Base.doc(over)
    #expect(doc.clipOverlays[0].reversed)
    let full = root.appendingPathComponent("full.mp4"), chunked = root.appendingPathComponent("chunked.mp4")
    var options = RenderOptions(); options.audio = false
    let r = Renderer(doc, media: media)
    r.reversedDir = root.appendingPathComponent("reversed")
    _ = try await r.render(to: full, options: options)
    _ = try await ChunkedRender.render(doc, media: media, to: chunked, chunkDir: root.appendingPathComponent("chunks"), workers: 1)
    let single = Renderer(doc, media: media)
    single.reversedDir = root.appendingPathComponent("reversed-frames")
    for (name, early, late) in [("a single frame", try await single.frame(at: 0.3, scale: 1), try await single.frame(at: 1.6, scale: 1)),
                                ("full render", try await KeyframeRenderTests.frame(full, at: 0.3), try await KeyframeRenderTests.frame(full, at: 1.6)),
                                ("chunked render", try await KeyframeRenderTests.frame(chunked, at: 0.3), try await KeyframeRenderTests.frame(chunked, at: 1.6))] {
      #expect(Base.green(px(early, 90, 200)), "\(name): it doesn't start from its footage's end: \(px(early, 90, 200))")
      #expect(Base.red(px(late, 90, 200)), "\(name): it doesn't end on its footage's start: \(px(late, 90, 200))")
    }
  }
}
