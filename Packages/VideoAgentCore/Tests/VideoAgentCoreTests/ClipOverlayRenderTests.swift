// The overlay lane in the saved video: a video or photo laid over the main track shows in its box, the right way up,
// over the footage and for as long as its block runs, in a single frame (what the editor's still and the full render
// draw through), in the full render and in the chunked render; and its sound is heard where it sits.
import Testing
import Foundation
import CoreImage
import AVFoundation
@testable import VideoAgentCore

@Suite(.media) struct ClipOverlayRenderTests {
  /// A plain picture, 180 × 320.
  static func writePhoto(_ url: URL, r: Double, g: Double, b: Double) throws {
    let c = try #require(CGContext(data: nil, width: 180, height: 320, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                   bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    c.setFillColor(CGColor(red: r, green: g, blue: b, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 180, height: 320))
    try Frames.writePNG(#require(c.makeImage()), to: url)
  }

  /// A blue photo for 2 s, 180 × 320, with `overlay` on the lane.
  static func doc(_ overlay: [String: Any]?) throws -> EditDocument {
    var e: [String: Any] = ["format": ["width": 180, "height": 320, "fps": 30], "pieces": [["clip": "bg", "in": 0.0, "out": 2.0, "pushIn": 0.0]]]
    if let overlay { e["clipOverlays"] = [overlay] }
    return try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: e))
  }

  static func red(_ p: [Int]) -> Bool { p[0] > 170 && p[1] < 90 && p[2] < 90 }
  static func blue(_ p: [Int]) -> Bool { p[2] > 170 && p[0] < 90 && p[1] < 90 }
  static func white(_ p: [Int]) -> Bool { p.allSatisfy { $0 > 170 } }
  static func green(_ p: [Int]) -> Bool { p[1] > 170 && p[0] < 90 && p[2] < 90 }

  @Test func anOverlayShowsInItsBoxOverTheMainTrack() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("overlay-render-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let bg = root.appendingPathComponent("bg.png"), photo = root.appendingPathComponent("p.png"), video = root.appendingPathComponent("v.mov")
    try Self.writePhoto(bg, r: 0, g: 0, b: 1)
    try Self.writePhoto(photo, r: 0, g: 1, b: 0)
    try await KeyframeRenderTests.writeClip(video)              // red, a white square at its top left
    let media = ["bg": bg, "p": photo, "v": video]
    // the video half the frame's width, in the middle, from 0.5 s to 1.5 s: its box is x 45…135, y 80…240
    let over: [String: Any] = ["clip": "v", "in": 0.2, "out": 1.2, "from": 0.5, "x": 0.5, "y": 0.5, "size": 0.5]
    func frame(_ o: [String: Any]?, at t: Double) async throws -> CGImage { try await Renderer(try Self.doc(o), media: media).frame(at: t, scale: 1) }
    let px = ShapeMaskTests.pixel

    // before it starts and after it ends: the main track alone
    for t in [0.2, 1.7] {
      let f = try await frame(over, at: t)
      #expect(Self.blue(px(f, 90, 160)) && Self.blue(px(f, 10, 10)), "at \(t) s the overlay shouldn't show")
    }
    // while it runs: its picture in its box, the right way up, the main track round it
    var f = try await frame(over, at: 1.0)
    #expect(Self.white(px(f, 60, 95)), "its top left isn't the clip's top left: \(px(f, 60, 95))")
    #expect(Self.red(px(f, 120, 220)) && Self.red(px(f, 60, 220)), "its picture isn't in the box")
    #expect(Self.blue(px(f, 10, 10)) && Self.blue(px(f, 170, 310)) && Self.blue(px(f, 30, 160)) && Self.blue(px(f, 90, 60)), "the main track doesn't show round it")
    // mirrored: its white square is on the right; turned half way round: at the bottom right
    var changed = over; changed["flipX"] = true
    f = try await frame(changed, at: 1.0)
    #expect(Self.white(px(f, 120, 95)) && Self.red(px(f, 60, 95)), "mirrored, the square should be at its top right")
    changed = over; changed["rotate"] = 180.0
    f = try await frame(changed, at: 1.0)
    #expect(Self.white(px(f, 120, 225)) && Self.red(px(f, 60, 95)), "turned 180°, the square should be at its bottom right")
    // moved to the top left corner and smaller
    changed = over; changed["x"] = 0.25; changed["y"] = 0.25; changed["size"] = 0.25
    f = try await frame(changed, at: 1.0)
    #expect(Self.red(px(f, 55, 100)) && Self.blue(px(f, 90, 160)), "it didn't move with its place")
    // faded: neither its colour nor the background's alone
    changed = over; changed["opacity"] = 0.5
    let faded = px(try await frame(changed, at: 1.0), 120, 220)
    #expect(faded[0] > 90 && faded[0] < 235 && faded[2] > 90 && faded[2] < 235 && faded[1] < 60, "half see-through should mix the two: \(faded)")

    // a photo on the lane the same
    let pic: [String: Any] = ["clip": "p", "in": 0.0, "out": 1.0, "from": 0.5, "x": 0.5, "y": 0.5, "size": 0.5]
    f = try await frame(pic, at: 1.0)
    #expect(Self.green(px(f, 90, 160)) && Self.blue(px(f, 10, 10)))
    #expect(Self.blue(px(try await frame(pic, at: 1.6), 90, 160)))
    // one whose clip isn't in the video's media draws nothing, and the frame still comes
    let missing: [String: Any] = ["clip": "gone", "in": 0.0, "out": 1.0, "from": 0.5, "x": 0.5, "y": 0.5, "size": 0.5]
    #expect(Self.blue(px(try await frame(missing, at: 1.0), 90, 160)))

    // the saved video, whole and in chunks, shows the same
    let keyed = try Self.doc(over)
    let full = root.appendingPathComponent("full.mp4"), chunked = root.appendingPathComponent("chunked.mp4")
    var o = RenderOptions(); o.audio = false
    _ = try await Renderer(keyed, media: media).render(to: full, options: o)
    _ = try await ChunkedRender.render(keyed, media: media, to: chunked, chunkDir: root.appendingPathComponent("chunks"), workers: 1)
    for (name, url) in [("full render", full), ("chunked render", chunked)] {
      let before = try await KeyframeRenderTests.frame(url, at: 0.2), during = try await KeyframeRenderTests.frame(url, at: 1.0), after = try await KeyframeRenderTests.frame(url, at: 1.7)
      #expect(Self.blue(px(before, 90, 160)) && Self.blue(px(after, 90, 160)), "\(name): it shows outside its time")
      #expect(Self.white(px(during, 60, 95)) && Self.red(px(during, 120, 220)) && Self.blue(px(during, 10, 10)), "\(name): it isn't in its box")
    }
    // the chunks are kept by what they show: with it and without it, and moved, are different pictures
    let resolved = keyed.resolvingPhotos(media), plain = try Self.doc(nil).resolvingPhotos(media)
    var moved = over; moved["x"] = 0.4
    let movedDoc = try Self.doc(moved).resolvingPhotos(media)
    func key(_ d: EditDocument, _ frame: Int) -> String { ChunkedRender.descriptor(d, renderer: Renderer(d, media: media), frame: frame, graphicsKey: "") }
    #expect(key(resolved, 30) != key(plain, 30) && key(resolved, 30) != key(movedDoc, 30) && key(resolved, 30) != key(resolved, 31))
    #expect(key(resolved, 6) == key(plain, 6), "a frame it isn't on shouldn't change")
    // only its volume changed: the same pictures
    var quiet = over; quiet["gainDb"] = -12.0
    #expect(key(resolved, 30) == key(try Self.doc(quiet).resolvingPhotos(media), 30))
    // its edges start new chunks, so a change to it leaves the rest of the video's chunks alone
    let starts = Set(ChunkedRender.ranges(resolved).map(\.lowerBound))
    #expect(starts.contains(15) && starts.contains(45))
  }

  @Test func anOverlaysSoundIsHeardWhereItSits() async throws {
    // a second of silence, then a second of tone. The main clip plays all of it, so its tone is in the video's second
    // half; the overlay plays half a second of the tone from 0.25 s, in the silent first half
    let sr = 48_000.0
    let samples = (0..<96_000).map { i -> Float in i >= 48_000 ? Float(sin(2 * .pi * 440 * Double(i) / sr) * 0.5) : 0 }
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("overlay-sound-\(UUID().uuidString).wav")
    defer { try? FileManager.default.removeItem(at: url) }
    try AudioDecoder.writeWAV(MonoAudio(sampleRate: sr, samples: samples), to: url)
    func mix(_ overlay: String?) async throws -> [Float] {
      let lane = overlay.map { #","clipOverlays":[{"clip":"o","in":1,"out":1.5,"from":0.25,"x":0.5,"y":0.5,"size":0.5"# + $0 + "}]" } ?? ""
      let doc = try JSONDecoder().decode(EditDocument.self, from: Data((#"{"pieces":[{"clip":"v","in":0,"out":2}]"# + lane + "}").utf8))
      return try await VoiceBuilder(doc: doc, asset: { _ in AVURLAsset(url: url) }).build().samples
    }
    func peak(_ s: [Float], _ a: Double, _ b: Double) -> Float { s[Int(a * sr)..<Int(b * sr)].map(abs).max() ?? 0 }
    // without it the first half is silent
    let alone = try await mix(nil)
    #expect(alone.count == 96_000 && peak(alone, 0, 0.95) < 0.001 && peak(alone, 1.1, 1.9) > 0.05)
    // with it: heard where it sits and nowhere else, about as loud as the main clip (each is levelled on what it plays)
    let heard = try await mix("")
    let own = peak(heard, 0.3, 0.7), main = peak(heard, 1.1, 1.9)
    #expect(peak(heard, 0, 0.24) < 0.001 && peak(heard, 0.76, 0.95) < 0.001, "it's heard outside its time")
    #expect(own > main * 0.5 && own < main * 2, "it should be about as loud as the main clip: \(own) against \(main)")
    // turned down 12 dB it's about a quarter as loud against the main clip; muted it's silent
    let quiet = try await mix(#","gainDb":-12"#)
    let ratio = peak(quiet, 0.3, 0.7) / peak(quiet, 1.1, 1.9)
    #expect(ratio > 0.15 * own / main && ratio < 0.4 * own / main, "12 dB down should be about a quarter: \(ratio)")
    let muted = try await mix(#","gainDb":-60"#)
    #expect(peak(muted, 0, 0.95) < 0.001 && peak(muted, 1.1, 1.9) > 0.05)
  }

  @Test func aSplitOverlaysHalvesKeepTheirLevelsAgainstEachOther() async throws {
    // a loud second, then a quiet one (a tenth as loud). One overlay cut in two where the level changes: in the saved
    // video the second half is still about a tenth as loud, not brought up to the first half's loudness
    let sr = 48_000.0
    let samples = (0..<96_000).map { i -> Float in Float(sin(2 * .pi * 440 * Double(i) / sr)) * (i < 48_000 ? 0.5 : 0.05) }
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("overlay-split-\(UUID().uuidString).wav")
    defer { try? FileManager.default.removeItem(at: url) }
    try AudioDecoder.writeWAV(MonoAudio(sampleRate: sr, samples: samples), to: url)
    let json = #"{"pieces":[{"clip":"v","in":0,"out":2}],"audio":{"muteClips":true},"clipOverlays":["#
      + #"{"clip":"o","in":0,"out":1,"from":0,"x":0.5,"y":0.5,"size":0.5},{"clip":"o","in":1,"out":2,"from":1,"x":0.5,"y":0.5,"size":0.5}]}"#
    let doc = try JSONDecoder().decode(EditDocument.self, from: Data(json.utf8))
    let mix = try await VoiceBuilder(doc: doc, asset: { _ in AVURLAsset(url: url) }).build().samples
    func peak(_ a: Double, _ b: Double) -> Float { mix[Int(a * sr)..<Int(b * sr)].map(abs).max() ?? 0 }
    let loud = peak(0.2, 0.8), quiet = peak(1.2, 1.8)
    #expect(loud > 0.05 && quiet > 0.001)
    #expect(quiet / loud > 0.05 && quiet / loud < 0.2, "the quiet half should stay about a tenth as loud: \(quiet / loud)")
  }

  /// A picture black on its left half and white on its right, 180 × 320.
  static func writeHalves(_ url: URL) throws {
    let c = try #require(CGContext(data: nil, width: 180, height: 320, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                   bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    c.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 90, height: 320))
    c.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); c.fill(CGRect(x: 90, y: 0, width: 90, height: 320))
    try Frames.writePNG(#require(c.makeImage()), to: url)
  }
  /// The test's mid grey as the render delivers it.
  static func grey(_ p: [Int]) -> Bool { p.allSatisfy { abs($0 - 135) < 14 } }
  static func black(_ p: [Int]) -> Bool { p.allSatisfy { $0 < 30 } }

  @Test func anOverlaysBlendMixesItWithThePictureUnderIt() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("overlay-blend-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let grey = root.appendingPathComponent("grey.png"), blue = root.appendingPathComponent("blue.png")
    let halves = root.appendingPathComponent("halves.png"), mid = root.appendingPathComponent("mid.png")
    try Self.writePhoto(grey, r: 0.5, g: 0.5, b: 0.5)
    try Self.writePhoto(blue, r: 0, g: 0, b: 1)
    try Self.writeHalves(halves)
    try Self.writePhoto(mid, r: 0.5, g: 0.5, b: 0.5)
    let px = ShapeMaskTests.pixel
    /// A 2 s video of `ground`, with `picture` over all of it from 0.5 s to 1.5 s, blended.
    func doc(ground: String, picture: String, blend: String?, opacity: Double? = nil) throws -> EditDocument {
      var o: [String: Any] = ["clip": picture, "in": 0.0, "out": 1.0, "from": 0.5, "x": 0.5, "y": 0.5, "size": 1.0]
      o["blend"] = blend; o["opacity"] = opacity
      let e: [String: Any] = ["format": ["width": 180, "height": 320, "fps": 30], "pieces": [["clip": ground, "in": 0.0, "out": 2.0, "pushIn": 0.0]], "clipOverlays": [o]]
      return try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: e))
    }
    let media = ["grey": grey, "blue": blue, "halves": halves, "mid": mid]
    func frame(_ d: EditDocument, at t: Double = 1.0) async throws -> CGImage { try await Renderer(d, media: media).frame(at: t, scale: 1) }

    // black and white over mid grey: (left, where the overlay is black) and (right, where it's white)
    func sides(_ blend: String?) async throws -> (left: [Int], right: [Int]) {
      let f = try await frame(try doc(ground: "grey", picture: "halves", blend: blend))
      return (px(f, 45, 160), px(f, 135, 160))
    }
    // none: it covers the picture
    var s = try await sides(nil)
    #expect(Self.black(s.left) && Self.white(s.right), "plain: \(s)")
    // Screen: the picture under it unchanged where the overlay is black, white where it's white
    s = try await sides("screen")
    #expect(Self.grey(s.left) && Self.white(s.right), "screen: \(s)")
    // Multiply: black where it's black, the picture unchanged where it's white
    s = try await sides("multiply")
    #expect(Self.black(s.left) && Self.grey(s.right), "multiply: \(s)")
    // Lighten keeps whichever is brighter, Darken whichever is darker
    s = try await sides("lighten")
    #expect(Self.grey(s.left) && Self.white(s.right), "lighten: \(s)")
    s = try await sides("darken")
    #expect(Self.black(s.left) && Self.grey(s.right), "darken: \(s)")
    // a name this build doesn't know covers the picture, as none does
    s = try await sides("somethingNewer")
    #expect(Self.black(s.left) && Self.white(s.right), "an unknown mode: \(s)")
    // before it starts and after it ends, the picture alone
    #expect(Self.grey(px(try await frame(try doc(ground: "grey", picture: "halves", blend: "screen"), at: 0.2), 135, 160)))

    // Overlay, Hard light and Soft light: a mid grey over blue keeps the blue (plain, it would be grey; the test's
    // grey is a little over the middle, so Hard light lifts the red and green a little)
    #expect(Self.grey(px(try await frame(try doc(ground: "blue", picture: "mid", blend: nil)), 90, 160)))
    for blend in ["overlay", "hardLight", "softLight"] {
      let p = px(try await frame(try doc(ground: "blue", picture: "mid", blend: blend)), 90, 160)
      #expect(p[0] < 70 && p[1] < 110 && p[2] > 150 && !Self.grey(p), "\(blend) over blue should stay blue: \(p)")
    }
    // which is the overlay and which the picture under it: Overlay goes by the picture under (the grey, a little over the
    // middle, never goes to black under the overlay's black), Hard light by the overlay (its black is black)
    s = try await sides("overlay")
    #expect(!Self.black(s.left) && s.left[0] < 110 && Self.white(s.right), "overlay: \(s)")
    s = try await sides("hardLight")
    #expect(Self.black(s.left) && Self.white(s.right), "hard light: \(s)")
    // an overlay smaller than the frame mixes where it is, and the picture round it is as it was
    var small = try doc(ground: "grey", picture: "halves", blend: "multiply")
    small.clipOverlays[0].size = 0.5
    let part = try await frame(small)
    #expect(Self.black(px(part, 70, 160)) && Self.grey(px(part, 110, 160)), "inside: \(px(part, 70, 160)) \(px(part, 110, 160))")
    #expect(Self.grey(px(part, 20, 160)) && Self.grey(px(part, 160, 160)) && Self.grey(px(part, 90, 20)) && Self.grey(px(part, 90, 300)), "the picture round a blended overlay changed")
    // a blend that isn't a name (a number, from another tool) is read as none: the overlay still shows
    let odd = try JSONDecoder().decode(EditDocument.self, from: Data(#"{"pieces":[{"clip":"grey","in":0,"out":2}],"clipOverlays":[{"clip":"halves","in":0,"out":1,"from":0.5,"x":0.5,"y":0.5,"size":1,"blend":3}]}"#.utf8))
    #expect(odd.clipOverlays.count == 1 && odd.clipOverlays[0].blend == nil)

    // Mixed on the pictures' own values, as the editor's preview mixes them: a mid grey Screened over the same grey is
    // well over half the way to white, about 202
    let both = px(try await frame(try doc(ground: "grey", picture: "mid", blend: "screen")), 90, 160)
    #expect(both.allSatisfy { abs($0 - 202) < 9 }, "a grey Screened over itself: \(both)")

    // Burn (linear burn), Color burn and Dodge (colour dodge), as a photo editor mixes them on the pictures' own values:
    // black and white over grey first
    s = try await sides("linearBurn")
    #expect(Self.black(s.left) && Self.grey(s.right), "burn: \(s)")
    s = try await sides("colorBurn")
    #expect(Self.black(s.left) && Self.grey(s.right), "color burn: \(s)")
    s = try await sides("colorDodge")
    #expect(Self.grey(s.left) && Self.white(s.right), "dodge: \(s)")
    // then a mid grey over the grey: what each formula gives, on the pictures as a screen shows them (sRGB's values, as
    // the other modes mix: Screen's 202 above), b under, o over
    let under = px(try await frame(try doc(ground: "grey", picture: "mid", blend: "screen"), at: 0.2), 90, 160)
    let over = px(try await frame(try doc(ground: "grey", picture: "mid", blend: nil)), 90, 160)
    let formulas: [(String, (Double, Double) -> Double)] = [
      ("linearBurn", { b, o in b + o - 1 }), ("colorBurn", { b, o in o <= 0 ? 0 : 1 - (1 - b) / o }), ("colorDodge", { b, o in o >= 1 ? 1 : b / (1 - o) })]
    for (blend, f) in formulas {
      let got = px(try await frame(try doc(ground: "grey", picture: "mid", blend: blend)), 90, 160)
      for c in 0..<3 {
        let F = FadeRenderTests.self, onScreen = { (v: Int) in F.screen(F.light(v)) }
        let want = Double(F.stored(F.fromScreen(min(1, max(0, f(onScreen(under[c]), onScreen(over[c])))))))
        #expect(abs(Double(got[c]) - want) < 12, "\(blend) channel \(c): \(got[c]), the formula \(Int(want)) (under \(under), over \(over))")
      }
    }
    // the strength: Screen's white at 18 % only lifts the grey a little
    let faint = px(try await frame(try doc(ground: "grey", picture: "halves", blend: "screen", opacity: 0.18)), 135, 160)
    #expect(faint[0] > 145 && faint[0] < 170, "a faint Screen should lift it a little: \(faint)")
    // and with no blend, a half see-through white is a light veil over the grey, never darker than it (only how
    // see-through it is changes, not its colour)
    let veil = px(try await frame(try doc(ground: "grey", picture: "halves", blend: nil, opacity: 0.5)), 135, 160)
    #expect(veil[0] > 180 && veil[0] < 206, "half see-through white over grey should be light: \(veil)")
    let thin = px(try await frame(try doc(ground: "grey", picture: "halves", blend: nil, opacity: 0.18)), 135, 160)
    #expect(thin[0] > 145 && thin[0] < 170, "white at 18 % should lighten the grey a little, not darken it: \(thin)")
    #expect(Self.grey(px(try await frame(try doc(ground: "grey", picture: "halves", blend: "screen", opacity: 0.18)), 45, 160)))

    // the saved video, whole and in chunks, mixes it the same
    let screened = try doc(ground: "grey", picture: "halves", blend: "screen")
    let full = root.appendingPathComponent("full.mp4"), chunked = root.appendingPathComponent("chunked.mp4")
    var o = RenderOptions(); o.audio = false
    _ = try await Renderer(screened, media: media).render(to: full, options: o)
    _ = try await ChunkedRender.render(screened, media: media, to: chunked, chunkDir: root.appendingPathComponent("chunks"), workers: 1)
    for (name, url) in [("full render", full), ("chunked render", chunked)] {
      // (the encoder shifts the grey a little: the picture under Screen's black is the same grey the video shows
      // before the overlay starts)
      let during = try await KeyframeRenderTests.frame(url, at: 1.0), before = px(try await KeyframeRenderTests.frame(url, at: 0.2), 45, 160)
      let left = px(during, 45, 160)
      #expect(zip(left, before).allSatisfy { abs($0 - $1) < 6 } && !Self.black(left) && Self.white(px(during, 135, 160)), "\(name): Screen isn't mixed in: \(left) against \(before)")
    }
    // the chunks are kept by what they show: the same overlay plain, screened and multiplied are three pictures
    func key(_ d: EditDocument) -> String { let r = d.resolvingPhotos(media); return ChunkedRender.descriptor(r, renderer: Renderer(r, media: media), frame: 30, graphicsKey: "") }
    let plain = try doc(ground: "grey", picture: "halves", blend: nil), multiplied = try doc(ground: "grey", picture: "halves", blend: "multiply")
    #expect(key(screened) != key(plain) && key(screened) != key(multiplied))
  }
}
