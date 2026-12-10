// Speed's Curve and speeds over 10x on an overlay: an overlay's `curve` (a piece's) times it in place of its speed, kept
// in the edit with its average in `speed` and read back; its trims, its split, Duplicate and Replace go through the
// curve as a piece's do; it goes up and down with a clip between the main track and the lane; its keyframes sit where
// the curve puts their footage; and the saved video picks its frames and warps its sound along it, in a single frame,
// the full render and the chunked render alike. An overlay's Speed goes to 100x, as a piece's.
import Testing
import Foundation
import CoreImage
import AVFoundation
@testable import VideoAgentCore

@Suite(.media) struct ClipOverlayCurveTests {
  typealias Base = ClipOverlayRenderTests

  private static func edit() -> [String: Any] {
    ["format": ["width": 1080, "height": 1920, "fps": 30], "pieces": [["clip": "A", "in": 0.0, "out": 6.0], ["clip": "B", "in": 0.0, "out": 6.0]]]
  }
  /// 1x for the first half of its footage, then quickly up to 4x for the rest (timed along the footage).
  private static let late = SpeedCurve(points: [[0, 1], [0.49, 1], [0.51, 4], [1, 4]])

  @Test func itsKeptAndReadBack() throws {
    var cut = TimelineCut(edit: Self.edit(), photos: ["P"], sourceLength: ["V": 8])
    let made = cut.addClipOverlay("V", length: 8, photo: false, aspect: 9.0 / 16, at: 1)
    let i = try #require(made)
    let set = cut.setClipOverlayCurve(i, "montage")
    #expect(set)
    let o = cut.clipOverlays[i], montage = try #require(SpeedCurve.preset("montage"))
    #expect(o.curve == montage && o.speed == 1 && o.a == 0 && o.b == 8 && o.from == 1, "its footage and its start stay")
    #expect(abs(o.length - montage.length(span: 8)) < 1e-9 && abs(o.source(at: o.from + 2) - montage.source(at: 2, span: 8)) < 1e-9)
    #expect(abs(o.timeline(of: o.source(at: o.from + 2)) - (o.from + 2)) < 1e-6, "the footage showing at a moment shows at that moment")
    // saved: the curve, and its average in `speed` for what doesn't know curves
    let saved = cut.apply(to: Self.edit())
    let d = try #require((saved["clipOverlays"] as? [[String: Any]])?[i])
    #expect(TimelineCutFreezeTests.json([d["curve"] as Any]) == TimelineCutFreezeTests.json([TimelineCut.encode(montage) as Any]))
    #expect(abs((d["speed"] as? Double ?? 0) - 8 / o.length) < 1e-9)
    // read back the same, by the editor and by the render's document
    let back = TimelineCut(edit: saved, photos: ["P"], sourceLength: ["V": 8])
    #expect(back.clipOverlays[i].curve == montage && back.clipOverlays[i].speed == 1 && abs(back.clipOverlays[i].length - o.length) < 1e-9)
    #expect(abs(back.videoLength - cut.videoLength) < 1e-9)
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: saved))
    #expect(doc.clipOverlays[i].curved == montage && abs(doc.clipOverlays[i].length - o.length) < 1e-9)
    #expect(abs(doc.clipOverlays[i].source(at: 3) - o.source(at: 3)) < 1e-9 && abs(doc.clipOverlays[i].timeline(of: o.source(at: 3)) - 3) < 1e-6)
    #expect(cut.clipOverlay(i)?.curved == montage)
    // a curve with no usable point is none, for both
    var bad = saved
    bad["clipOverlays"] = [["clip": "V", "in": 0.0, "out": 8.0, "from": 1.0, "x": 0.5, "y": 0.5, "size": 0.5, "speed": 2.0, "curve": ["points": [["x"]]]]]
    #expect(TimelineCut(edit: bad, sourceLength: ["V": 8]).clipOverlays[0].curve == nil && TimelineCut(edit: bad, sourceLength: ["V": 8]).clipOverlays[0].speed == 2)
    let badDoc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: bad))
    #expect(badDoc.clipOverlays.count == 1 && badDoc.clipOverlays[0].curved == nil && badDoc.clipOverlays[0].length == 4)
    // Normal's speed replaces it, and None goes back to normal speed
    cut.setClipOverlaySpeed(i, 2)
    #expect(cut.clipOverlays[i].curve == nil && cut.clipOverlays[i].speed == 2 && cut.clipOverlays[i].length == 4)
    #expect((cut.apply(to: Self.edit())["clipOverlays"] as? [[String: Any]])?[i]["curve"] == nil)
    _ = cut.setClipOverlayCurve(i, "hero")
    #expect(cut.clipOverlays[i].speed == 1)
    let none = cut.setClipOverlayCurve(i, nil)
    #expect(none && cut.clipOverlays[i].curve == nil && cut.clipOverlays[i].length == 8)
    // a photo has none
    let pMade = cut.addClipOverlay("P", length: 3, photo: true, at: 0)
    let p = try #require(pMade)
    let onPhoto = cut.setClipOverlayCurve(p, "montage")
    #expect(!onPhoto && cut.clipOverlays[p].curve == nil)
    // too short for it: refused, nothing changed
    var short = TimelineCut(edit: Self.edit(), sourceLength: ["V": 8])
    let sMade = short.addClipOverlay("V", length: 0.3, photo: false, at: 0)
    let s = try #require(sMade)
    let before = short
    let tooShort = short.setClipOverlayCurve(s, curve: SpeedCurve(points: [[0, 10], [1, 10]]))
    #expect(!tooShort && short == before)
    // Replace with a photo drops it; with a video the same length of footage plays along it
    _ = cut.setClipOverlayCurve(i, "montage")
    var again = cut
    let replaced = again.replaceClipOverlay(i, with: "W", from: 1, length: 20, photo: false, aspect: 9.0 / 16, was: 9.0 / 16)
    #expect(replaced)
    #expect(again.clipOverlays[i].curve == montage && again.clipOverlays[i].a == 1 && again.clipOverlays[i].b == 9 && abs(again.clipOverlays[i].length - o.length) < 1e-9)
    // (a shorter video: as far as it goes, along the part of the curve that footage had)
    var less = cut
    let shorter = less.replaceClipOverlay(i, with: "X", length: 4, photo: false, aspect: 9.0 / 16, was: 9.0 / 16)
    #expect(shorter)
    #expect(less.clipOverlays[i].b == 4 && abs(less.clipOverlays[i].length - montage.timeline(of: 4, span: 8)) < 1e-6)
    let aPhoto = cut.replaceClipOverlay(i, with: "P", length: 3, photo: true, aspect: 1, was: 0.5)
    #expect(aPhoto)
    #expect(cut.clipOverlays[i].curve == nil && cut.clipOverlays[i].speed == 1)
  }

  /// A split's halves and a trimmed overlay play every frame left exactly as the whole did.
  @Test func itsTrimsAndSplitsGoThroughTheCurve() throws {
    var cut = TimelineCut(edit: Self.edit(), sourceLength: ["V": 10])
    let made = cut.addClipOverlay("V", length: 10, photo: false, at: 1, part: 1...9)
    let i = try #require(made)
    _ = cut.setClipOverlayCurve(i, "hero")
    let whole = cut.clipOverlays[i]
    // split in the middle of its time: the two halves meet at the cut and show what the whole showed
    var halves = cut
    let rMade = halves.splitClipOverlay(i, at: whole.from + 1.5)
    let r = try #require(rMade)
    let left = halves.clipOverlays[i], right = halves.clipOverlays[r]
    #expect(right.from == whole.from + 1.5 && abs(left.to - right.from) < 1e-4 && abs(right.to - whole.to) < 1e-4, "\(left.to) \(right.from) \(right.to) \(whole.to)")
    #expect(left.b == right.a && left.curve != nil && right.curve != nil)
    for t in stride(from: whole.from, to: whole.to, by: 0.1) {
      let half = t < right.from ? left : right
      #expect(abs(half.source(at: t) - whole.source(at: t)) < 2e-4, "at \(t): \(half.source(at: t)) for \(whole.source(at: t))")
    }
    // its end dragged in: the frames left play as before, and back out no further than its footage goes
    var trimmed = cut
    let endIn = trimmed.trimClipOverlayEnd(i, to: whole.from + 2)
    #expect(endIn)
    var o = trimmed.clipOverlays[i]
    #expect(abs(o.to - (whole.from + 2)) < 1e-4 && o.a == whole.a && abs(o.b - whole.source(at: whole.from + 2)) < 1e-5)
    for t in stride(from: o.from, to: o.to, by: 0.1) { #expect(abs(o.source(at: t) - whole.source(at: t)) < 2e-4) }
    let endOut = trimmed.trimClipOverlayEnd(i, to: 100)
    #expect(endOut)
    #expect(trimmed.clipOverlays[i].b == 10, "as far as its footage goes: \(trimmed.clipOverlays[i].b)")
    // its start dragged later: its end stays, the frames left play as before; back out no further than its first frame
    trimmed = cut
    let startIn = trimmed.trimClipOverlayStart(i, to: whole.from + 1)
    #expect(startIn)
    o = trimmed.clipOverlays[i]
    #expect(abs(o.from - (whole.from + 1)) < 1e-3 && abs(o.to - whole.to) < 1e-3 && o.b == whole.b)
    for t in stride(from: o.from + 0.05, to: o.to, by: 0.1) { #expect(abs(o.source(at: t) - whole.source(at: t)) < 2e-3, "at \(t)") }
    let startOut = trimmed.trimClipOverlayStart(i, to: 0)
    #expect(startOut)
    #expect(trimmed.clipOverlays[i].a >= 0 && abs(trimmed.clipOverlays[i].to - whole.to) < 2e-3)
    // too short a half: refused
    let sliver = cut.splitClipOverlay(i, at: whole.from + 0.05)
    #expect(sliver == nil)
    // an edge dragged past the other stops at the shortest length, never refused for a rounding: a curved overlay's end
    // isn't on a thousandth of a second, and where it's slow a millionth of footage is several of time
    for kind in ["montage", "hero", "bullet", "jumpcut", "flashin", "flashout"] {
      var short = TimelineCut(edit: Self.edit(), sourceLength: ["V": 10])
      let sMade = short.addClipOverlay("V", length: 10, photo: false, at: 1)
      let s = try #require(sMade)
      _ = short.setClipOverlayCurve(s, kind)
      var atStart = short
      let latest = atStart.trimClipOverlayStart(s, to: 100)
      #expect(latest, "\(kind): its start dragged past its end was refused")
      #expect(atStart.clipOverlays[s].length >= TimelineCut.shortest - 1e-6 && atStart.clipOverlays[s].length < TimelineCut.shortest + 0.002, "\(kind): \(atStart.clipOverlays[s].length)")
      #expect(abs(atStart.clipOverlays[s].to - short.clipOverlays[s].to) < 1e-4, "\(kind): its end moved")
      var atEnd = short
      let earliest = atEnd.trimClipOverlayEnd(s, to: 0)
      #expect(earliest, "\(kind): its end dragged past its start was refused")
      #expect(atEnd.clipOverlays[s].length >= TimelineCut.shortest - 1e-6 && atEnd.clipOverlays[s].length < TimelineCut.shortest + 0.002, "\(kind): \(atEnd.clipOverlays[s].length)")
    }
    // Replace by a photo: its keyframes stay on the moments of the timeline the curve had them at
    var keyed2 = TimelineCut(edit: Self.edit(), photos: ["P"], sourceLength: ["V": 10])
    let kMade = keyed2.addClipOverlay("V", length: 10, photo: false, at: 1)
    let k = try #require(kMade)
    _ = keyed2.setClipOverlayCurve(k, "flashin")
    keyed2.clipOverlays[k].keyframes = [EditDocument.Keyframe(t: 2, opacity: 0.2), EditDocument.Keyframe(t: 8, opacity: 1)]
    let was = keyed2.clipOverlays[k]
    let swapped = keyed2.replaceClipOverlay(k, with: "P", length: 3, photo: true, aspect: 1, was: 0.5)
    #expect(swapped)
    let photo = keyed2.clipOverlays[k]
    #expect(photo.keyframes.count == 2 && abs(photo.length - was.length) < 0.001)
    for (j, s) in [2.0, 8.0].enumerated() {
      #expect(abs(photo.keyframes[j].t - (was.timeline(of: s) - was.from)) < 0.001, "the keyframe on footage second \(s) is at \(photo.keyframes[j].t) of the photo's \(photo.length) s")
    }
    // Duplicate keeps it
    let dMade = cut.duplicateClipOverlay(i)
    let dup = try #require(dMade)
    #expect(cut.clipOverlays[dup].curve == whole.curve && abs(cut.clipOverlays[dup].length - whole.length) < 1e-9)
    // its keyframes sit where the curve puts their footage
    var keyed = TimelineCut(edit: Self.edit(), sourceLength: ["V": 10])
    keyed.clipOverlays = [whole]
    keyed.clipOverlays[0].keyframes = [EditDocument.Keyframe(t: 3, opacity: 0.2), EditDocument.Keyframe(t: 7, opacity: 1)]
    let times = keyed.clipOverlayKeyframeTimes(0)
    #expect(times.count == 2 && abs(times[0].time - whole.timeline(of: 3)) < 1e-9 && abs(whole.source(at: times[1].time) - 7) < 1e-6)
  }

  /// An overlay's Speed goes to 100x, as a piece's: kept, read back, and by the render's document.
  @Test func itsSpeedGoesToAHundred() throws {
    var cut = TimelineCut(edit: Self.edit(), sourceLength: ["V": 30])
    let made = cut.addClipOverlay("V", length: 30, photo: false, at: 1)
    let i = try #require(made)
    let forty = cut.setClipOverlaySpeed(i, 40)
    #expect(forty)
    #expect(cut.clipOverlays[i].speed == 40 && abs(cut.clipOverlays[i].length - 0.75) < 1e-9)
    let saved = cut.apply(to: Self.edit())
    #expect((saved["clipOverlays"] as? [[String: Any]])?[i]["speed"] as? Double == 40)
    #expect(TimelineCut(edit: saved, sourceLength: ["V": 30]).clipOverlays[i].speed == 40)
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: saved))
    #expect(doc.clipOverlays[i].rate == 40 && abs(doc.clipOverlays[i].to - 1.75) < 1e-9)
    // no faster than leaves it the shortest length: 30 s at 100x is 0.3 s; 5 s would be 0.05 s, so 50x
    let hundred = cut.setClipOverlaySpeed(i, 100)
    #expect(hundred && cut.clipOverlays[i].speed == 100)
    #expect(TimelineCut.fittingOverlaySpeed(100, footage: 5) == 50)
  }

  @Test func itsDrawnAndHeardInTheSavedVideo() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("overlay-curve-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let bg = root.appendingPathComponent("bg.png"), video = root.appendingPathComponent("v.mov")
    try Base.writePhoto(bg, r: 0, g: 0, b: 1)
    try await ClipOverlayToolsRenderTests.writeTwoColours(video)      // red for a second, then green
    let media = ["bg": bg, "v": video]
    let px = ShapeMaskTests.pixel
    func frame(_ o: [String: Any], at t: Double) async throws -> CGImage { try await Renderer(try Base.doc(o), media: media).frame(at: t, scale: 1) }
    // its two seconds along the curve: the red second at 1x (to about 1.48 s on the timeline), then the green one at 4x
    // (over by about 1.75 s). At its average speed, 1.6x, it would be green from 1.1 s
    let length = Self.late.length(span: 2)
    #expect(length > 1.2 && length < 1.3)
    let curved: [String: Any] = ["clip": "v", "in": 0.0, "out": 2.0, "from": 0.5, "x": 0.5, "y": 0.5, "size": 0.5, "speed": 2 / length,
                                 "curve": try #require(TimelineCut.encode(Self.late))]
    let doc = try Base.doc(curved)
    let full = root.appendingPathComponent("full.mp4"), chunked = root.appendingPathComponent("chunked.mp4")
    var options = RenderOptions(); options.audio = false
    _ = try await Renderer(doc, media: media).render(to: full, options: options)
    _ = try await ChunkedRender.render(doc, media: media, to: chunked, chunkDir: root.appendingPathComponent("chunks"), workers: 1)
    for (name, early, late, after) in [
      ("a single frame", try await frame(curved, at: 1.3), try await frame(curved, at: 1.6), try await frame(curved, at: 1.9)),
      ("full render", try await KeyframeRenderTests.frame(full, at: 1.3), try await KeyframeRenderTests.frame(full, at: 1.6), try await KeyframeRenderTests.frame(full, at: 1.9)),
      ("chunked render", try await KeyframeRenderTests.frame(chunked, at: 1.3), try await KeyframeRenderTests.frame(chunked, at: 1.6), try await KeyframeRenderTests.frame(chunked, at: 1.9)),
    ] {
      #expect(Base.red(px(early, 120, 220)), "\(name): 0.8 s in it's still on its first second, at 1x: \(px(early, 120, 220))")
      #expect(Base.green(px(late, 120, 220)), "\(name): 1.1 s in it's on its second second: \(px(late, 120, 220))")
      #expect(Base.blue(px(after, 120, 220)), "\(name): it's over by 1.4 s in: \(px(after, 120, 220))")
    }
    // the chunk's key follows the curve (the frame of its footage showing), and its end starts a chunk
    func key(_ o: [String: Any], _ frame: Int) throws -> String {
      let d = try Base.doc(o).resolvingPhotos(media)
      return ChunkedRender.descriptor(d, renderer: Renderer(d, media: media), frame: frame, graphicsKey: "")
    }
    var plain = curved; plain["curve"] = nil
    #expect(try key(curved, 36) != key(plain, 36))
    #expect(Set(ChunkedRender.ranges(doc.resolvingPhotos(media)).map(\.lowerBound)).contains(Int(((0.5 + length) * 30).rounded())))
    // over 10x: its two seconds in a tenth of a second at 20x, red then green, then gone
    let fast: [String: Any] = ["clip": "v", "in": 0.0, "out": 2.0, "from": 0.5, "x": 0.5, "y": 0.5, "size": 0.5, "speed": 20.0]
    #expect(Base.red(px(try await frame(fast, at: 0.51), 120, 220)))
    #expect(Base.green(px(try await frame(fast, at: 0.57), 120, 220)), "at 20x it should be on its second half")
    #expect(Base.blue(px(try await frame(fast, at: 0.65), 120, 220)), "at 20x it's over in a tenth of a second")
  }

  /// A second of silence, then a second of a 440 Hz tone, along the curve: the silence lasts about a second (1x), the tone
  /// about a quarter (4x), its pitch kept, and nothing after; at 20x it's over in a tenth of a second.
  @Test func itsSoundFollowsTheCurve() async throws {
    let sr = 48_000.0
    let samples = (0..<96_000).map { i -> Float in i >= 48_000 ? Float(sin(2 * .pi * 440 * Double(i) / sr) * 0.5) : 0 }
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("overlay-curve-\(UUID().uuidString).wav")
    defer { try? FileManager.default.removeItem(at: url) }
    try AudioDecoder.writeWAV(MonoAudio(sampleRate: sr, samples: samples), to: url)
    func mix(_ overlay: [String: Any]) async throws -> [Float] {
      let e: [String: Any] = ["pieces": [["clip": "v", "in": 0.0, "out": 2.0]], "audio": ["muteClips": true], "clipOverlays": [overlay]]
      let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: e))
      return try await VoiceBuilder(doc: doc, asset: { _ in AVURLAsset(url: url) }).build().samples
    }
    let length = Self.late.length(span: 2)
    let curved = try await mix(["clip": "o", "in": 0.0, "out": 2.0, "from": 0.0, "x": 0.5, "y": 0.5, "size": 0.5, "speed": 2 / length,
                                "curve": try #require(TimelineCut.encode(Self.late))])
    func peak(_ m: [Float], _ a: Double, _ b: Double) -> Float { m[Int(a * sr)..<Int(b * sr)].map(abs).max() ?? 0 }
    #expect(curved.count == 96_000)
    #expect(peak(curved, 0.05, 0.9) < 0.01, "its silence plays at 1x, for about a second: \(peak(curved, 0.05, 0.9))")
    #expect(peak(curved, 1.05, 1.2) > 0.05, "its tone should be heard from about a second in")
    #expect(peak(curved, length + 0.05, 1.95) < 0.001, "it's over after \(length) s: \(peak(curved, length + 0.05, 1.95))")
    let part = Array(curved[Int(1.05 * sr)..<Int(1.2 * sr)])
    let ups = zip(part, part.dropFirst()).filter { $0 <= 0 && $1 > 0 }.count
    #expect(ups > 50 && ups < 90, "its pitch should stay where it was at 4x: \(ups) crossings in 0.15 s")
    let fast = try await mix(["clip": "o", "in": 0.0, "out": 2.0, "from": 0.0, "x": 0.5, "y": 0.5, "size": 0.5, "speed": 20.0])
    #expect(peak(fast, 0.06, 0.09) > 0.02, "at 20x its tone is in the second twentieth of a second: \(peak(fast, 0.06, 0.09))")
    #expect(peak(fast, 0.15, 1.95) < 0.001, "at 20x it's over in a tenth of a second: \(peak(fast, 0.15, 1.95))")
  }
}
