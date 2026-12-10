// A fade in the saved video. Until Framing.fadeVersion 2 a fade dimmed the picture as well as thinning it, so a faded
// clip, text, sticker or overlay saved darker than it should. Now a clip or a card at half strength is half of it and
// half of what's behind it, in light (as the editor's preview draws a clip); a text, a sticker or an overlay is mixed
// as a screen mixes it, in the stored values (as the editor's preview shows those). A single frame of each, the full
// and the chunked saved video, the two built-in looks drawn as they were (the dim under a card, a card's echoes), and
// the chunk keys: a frame showing a fade is keyed again, any other keeps its key.
import Testing
import Foundation
import CoreImage
import AVFoundation
@testable import VideoAgentCore

@Suite(.media) struct FadeRenderTests {
  static let px = ShapeMaskTests.pixel
  /// A value these tests read as light, and back.
  static func light(_ v: Int) -> Double { let c = Double(v) / 255; return c < 0.0558 ? c / 16 : pow(c, 1.961) }
  static func stored(_ l: Double) -> Int { Int(((l < 0.0558 / 16 ? max(0, l) * 16 : pow(l, 1 / 1.961)) * 255).rounded()) }
  /// Light as a screen's (sRGB's) stored value, 0…1, and back.
  static func screen(_ l: Double) -> Double { l <= 0.0031308 ? l * 12.92 : 1.055 * pow(l, 1 / 2.4) - 0.055 }
  static func fromScreen(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
  /// `a` of `over` on `under`, mixed in light: what a true fade stores.
  static func mixed(_ over: Int, _ a: Double, on under: Int) -> Int { stored(a * light(over) + (1 - a) * light(under)) }
  /// `a` of `over` on `under`, mixed as a screen mixes a see-through layer (Framing.laid).
  static func laid(_ over: Int, _ a: Double, on under: Int) -> Int { stored(fromScreen(a * screen(light(over)) + (1 - a) * screen(light(under)))) }
  /// The same the old way: the picture's light scaled by `a` twice.
  static func dimmedTwice(_ over: Int, _ a: Double, on under: Int) -> Int { stored(a * a * light(over) + (1 - a) * light(under)) }
  /// The brightest pixel's dimmest channel: a white thing's brightness on a darker frame.
  static func brightest(_ image: CGImage) -> Int {
    var rgba = [UInt8](repeating: 0, count: image.width * image.height * 4)
    PictureColor.context.render(CIImage(cgImage: image), toBitmap: &rgba, rowBytes: image.width * 4,
      bounds: CGRect(x: 0, y: 0, width: image.width, height: image.height), format: .RGBA8, colorSpace: PictureColor.delivery)
    return stride(from: 0, to: rgba.count, by: 4).map { Int(min(rgba[$0], rgba[$0 + 1], rgba[$0 + 2])) }.max() ?? 0
  }
  static func near(_ a: Int, _ b: Int, _ by: Int = 9) -> Bool { abs(a - b) <= by }

  /// A 2 s video of the photo `main`, 180 × 320, with `more` in the edit.
  static func doc(main: String = "black", piece: [String: Any] = [:], _ more: [String: Any] = [:]) throws -> EditDocument {
    var p: [String: Any] = ["clip": main, "in": 0.0, "out": 2.0, "pushIn": 0.0]
    p.merge(piece) { $1 }
    var e: [String: Any] = ["format": ["width": 180, "height": 320, "fps": 30], "pieces": [p]]
    e.merge(more) { $1 }
    return try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: e))
  }
  static func text(_ more: [String: Any] = [:]) -> [String: Any] {
    var t: [String: Any] = ["lines": ["HI"], "size": 60, "top": 120, "from": 0.0, "to": 2.0, "color": "#ffffff"]
    t.merge(more) { $1 }
    return t
  }
  static func media(_ root: URL) throws -> [String: URL] {
    var m: [String: URL] = [:]
    for (name, v) in [("black", 0.0), ("grey", 0.6), ("white", 1.0)] {
      m[name] = root.appendingPathComponent(name + ".png")
      try ClipOverlayRenderTests.writePhoto(m[name]!, r: v, g: v, b: v)
    }
    return m
  }
  static func folder() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("fade-render-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
  }

  @Test func aFadeIsHalfOfItAndHalfOfWhatsBehind() throws {
    // the one place a fade is drawn (the render's and the editor preview's): white at half over black, and over grey
    let frame = CGRect(x: 0, y: 0, width: 8, height: 8)
    func shown(_ a: Double, on ground: CIColor) -> Int {
      let img = Framing.faded(CIImage(color: .white).cropped(to: frame), a).composited(over: CIImage(color: ground).cropped(to: frame))
      var rgba = [UInt8](repeating: 0, count: 4)
      PictureColor.context.render(img, toBitmap: &rgba, rowBytes: 4, bounds: CGRect(x: 4, y: 4, width: 1, height: 1), format: .RGBA8, colorSpace: PictureColor.delivery)
      return Int(rgba[0])
    }
    let grey = shown(0, on: CIColor(red: 0.6, green: 0.6, blue: 0.6))
    #expect(Self.near(shown(1, on: .black), 255, 2) && shown(0, on: .black) < 3)
    for a in [0.25, 0.5, 0.75] {
      #expect(Self.near(shown(a, on: .black), Self.mixed(255, a, on: 0), 8), "white at \(a) over black: \(shown(a, on: .black)), a true fade is \(Self.mixed(255, a, on: 0))")
      #expect(Self.near(shown(a, on: CIColor(red: 0.6, green: 0.6, blue: 0.6)), Self.mixed(255, a, on: grey), 8), "white at \(a) over grey: \(shown(a, on: CIColor(red: 0.6, green: 0.6, blue: 0.6)))")
    }
    // a picture that's see-through itself keeps its own share: half of a half
    let half = Framing.faded(Framing.faded(CIImage(color: .white).cropped(to: frame), 0.5), 0.5).composited(over: CIImage(color: .black).cropped(to: frame))
    var rgba = [UInt8](repeating: 0, count: 4)
    PictureColor.context.render(half, toBitmap: &rgba, rowBytes: 4, bounds: CGRect(x: 4, y: 4, width: 1, height: 1), format: .RGBA8, colorSpace: PictureColor.delivery)
    #expect(Self.near(Int(rgba[0]), Self.mixed(255, 0.25, on: 0), 8), "half of a half: \(rgba[0])")

    // laid as a screen lays it: white at half over black is mid grey, darker than half its light; whole, it's whole
    func laid(_ a: Double, on ground: CIColor, size: CGFloat = 8) -> [Int] {
      let img = Framing.laid(CIImage(color: .white).cropped(to: CGRect(x: 2, y: 2, width: size, height: size)), at: a, over: CIImage(color: ground).cropped(to: frame))
      return [CGPoint(x: 4, y: 4), CGPoint(x: 0, y: 0)].map { p in
        var rgba = [UInt8](repeating: 0, count: 4)
        PictureColor.context.render(img, toBitmap: &rgba, rowBytes: 4, bounds: CGRect(x: p.x, y: p.y, width: 1, height: 1), format: .RGBA8, colorSpace: PictureColor.delivery)
        return Int(rgba[0])
      }
    }
    let ground = CIColor(red: 0.6, green: 0.6, blue: 0.6)
    for a in [0.25, 0.5, 0.75] {
      #expect(Self.near(laid(a, on: .black)[0], Self.laid(255, a, on: 0), 4), "white laid at \(a) over black: \(laid(a, on: .black)[0]), a screen shows \(Self.laid(255, a, on: 0))")
      #expect(Self.near(laid(a, on: ground)[0], Self.laid(255, a, on: grey), 4), "white laid at \(a) over grey: \(laid(a, on: ground)[0]), a screen shows \(Self.laid(255, a, on: grey))")
      #expect(Self.near(laid(a, on: ground)[1], grey, 1), "round it the ground is as it was: \(laid(a, on: ground)[1]) for \(grey)")
      #expect(laid(a, on: .black)[0] < shown(a, on: .black) - 20, "laid, it's darker than that share of its light")
    }
    #expect(Self.near(laid(1, on: ground)[0], 255, 2) && Self.near(laid(0, on: ground)[0], grey, 1) && Self.near(laid(1, on: ground)[1], grey, 1))
    // a picture reaching past the ground is laid where the ground is, and nothing is drawn past it
    #expect(Self.near(laid(0.5, on: ground, size: 40)[0], Self.laid(255, 0.5, on: grey), 4))
    #expect(Framing.laid(CIImage(color: .white).cropped(to: CGRect(x: 2, y: 2, width: 40, height: 40)), at: 0.5, over: CIImage(color: ground).cropped(to: frame)).extent == frame)

    // dimmed as well as thinned (how every fade once was, kept for a card's echoes): white at 0.55 over grey
    let echo = Framing.dimmed(CIImage(color: .white).cropped(to: frame), 0.55).composited(over: CIImage(color: ground).cropped(to: frame))
    PictureColor.context.render(echo, toBitmap: &rgba, rowBytes: 4, bounds: CGRect(x: 4, y: 4, width: 1, height: 1), format: .RGBA8, colorSpace: PictureColor.delivery)
    #expect(Self.near(Int(rgba[0]), Self.stored(0.55 * 0.55 + 0.45 * Self.light(grey)), 4), "an echo over grey: \(rgba[0])")
  }

  @Test func aFadedClipTextStickerAndOverlaySaveAsBrightAsTheyShould() async throws {
    let root = try Self.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let media = try Self.media(root)
    func frame(_ d: EditDocument, at t: Double = 1.0) async throws -> CGImage { try await Renderer(d, media: media).frame(at: t, scale: 1) }
    // (`laid`: mixed as a screen mixes it, which a text, a sticker and an overlay are; else in light, a clip and a card)
    func check(_ what: String, _ got: Int, full: Int, a: Double, on under: Int, laid: Bool = false) {
      let want = laid ? Self.laid(full, a, on: under) : Self.mixed(full, a, on: under), old = Self.dimmedTwice(full, a, on: under)
      #expect(Self.near(got, want, 7), "\(what) at \(a): \(got); it should be \(want) (dimmed twice it was \(old))")
      // (over black, what a screen shows happens to be near what dimming twice gave)
      if abs(want - old) > 20 { #expect(abs(got - old) > 12, "\(what) at \(a) is still dimmed twice: \(got)") }
    }

    for ground in ["black", "grey"] {
      let under = Self.px(try await frame(try Self.doc(main: ground)), 90, 160)[0]
      // a text: its white label, whole, then at half and at a quarter
      let whole = Self.brightest(try await frame(try Self.doc(main: ground, ["texts": [Self.text()]])))
      #expect(whole > 240, "the label isn't white: \(whole)")
      for a in [0.5, 0.25] {
        check("a text over \(ground)", Self.brightest(try await frame(try Self.doc(main: ground, ["texts": [Self.text(["opacity": a])]]))), full: whole, a: a, on: under, laid: true)
      }
      // a sticker (a picture over the video), half the frame wide in the middle
      let sticker: [String: Any] = ["image": "white", "x": 0.5, "y": 0.5, "size": 0.5, "from": 0.0, "to": 2.0]
      #expect(Self.px(try await frame(try Self.doc(main: ground, ["overlays": [sticker]])), 90, 160)[0] > 240)
      for a in [0.5, 0.25] {
        let f = try await frame(try Self.doc(main: ground, ["overlays": [sticker.merging(["opacity": a]) { $1 }]]))
        check("a sticker over \(ground)", Self.px(f, 90, 160)[0], full: 255, a: a, on: under, laid: true)
        #expect(Self.near(Self.px(f, 8, 8)[0], under, 3), "round the sticker the video should be as it was")
      }
      // a clip on the overlay lane
      let lane: [String: Any] = ["clip": "white", "in": 0.0, "out": 2.0, "from": 0.0, "x": 0.5, "y": 0.5, "size": 0.5]
      for a in [0.5, 0.25] {
        let f = try await frame(try Self.doc(main: ground, ["clipOverlays": [lane.merging(["opacity": a]) { $1 }]]))
        check("an overlay over \(ground)", Self.px(f, 90, 160)[0], full: 255, a: a, on: under, laid: true)
      }
    }
    // a clip's own Opacity: the white clip over the black behind it
    for a in [0.5, 0.25] {
      check("a clip", Self.px(try await frame(try Self.doc(main: "white", piece: ["opacity": a])), 90, 160)[0], full: 255, a: a, on: 0)
    }
    // A clip fading in (Animations › In): part way, it's that share of itself, mixed as a screen mixes it
    let fading = try Self.doc(main: "white", piece: ["enter": ["kind": "fade", "dur": 1.0]])
    let piece = fading.pieces[0]
    let share = try #require(ClipAnimations.state(enter: piece.enter, exit: piece.exit, at: 0.3, length: piece.length)?.opacity)
    #expect(abs(share - 0.3) < 1e-9, "three tenths of the way through its In the clip should be three tenths faded in: \(share)")
    check("a clip fading in", Self.px(try await frame(fading, at: 0.3), 90, 160)[0], full: 255, a: share, on: 0, laid: true)
    // a card over the speaker fading in (a boxed B-roll's enter)
    let card: [String: Any] = ["clip": "white", "srcIn": 0.0, "from": 0.5, "to": 1.9, "box": ["x": 40, "y": 100, "w": 100, "h": 100], "radius": 0, "enter": ["kind": "fade", "dur": 0.6]]
    let eased = LookMath.ease(0.2, "out")                   // a fifth of the way in, at 0.62 s
    #expect(eased > 0.2 && eased < 0.8)
    check("a card fading in", Self.px(try await frame(try Self.doc(["broll": [card]]), at: 0.62), 90, 150)[0], full: 255, a: eased, on: 0)
  }

  /// A 2 s Fade In or Out on a white clip over black, and on an overlay, rises or falls in a straight line. Read in the
  /// saved frame's stored values, within 5% of full, at a quarter, a half and three quarters. Eased out as it was, a
  /// quarter of the way in read three quarters.
  @Test func aFadeRisesAndFallsEvenlyOverItsLength() async throws {
    let root = try Self.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let media = try Self.media(root)
    func value(_ d: EditDocument, at t: Double) async throws -> Int { Self.px(try await Renderer(d, media: media).frame(at: t, scale: 1), 90, 160)[0] }
    let fadeIn = try Self.doc(main: "white", piece: ["enter": ["kind": "fade", "dur": 2.0]])
    let fadeOut = try Self.doc(main: "white", piece: ["exit": ["kind": "fade", "dur": 2.0]])
    let lane: [String: Any] = ["clip": "white", "in": 0.0, "out": 2.0, "from": 0.0, "x": 0.5, "y": 0.5, "size": 0.5]
    let overlayIn = try Self.doc(main: "black", ["clipOverlays": [lane.merging(["enter": ["kind": "fade", "dur": 2.0]]) { $1 }]])
    for share in [0.25, 0.5, 0.75] {
      let want = Int((255 * share).rounded())
      let rising = try await value(fadeIn, at: 2 * share)
      #expect(abs(rising - want) <= 13, "a clip \(share) of the way into its Fade In: \(rising), a straight line is \(want)")
      let falling = try await value(fadeOut, at: 2 * (1 - share))
      #expect(abs(falling - want) <= 13, "a clip with \(share) of its Fade Out left: \(falling), a straight line is \(want)")
      let overlay = try await value(overlayIn, at: 2 * share)
      #expect(abs(overlay - want) <= 13, "an overlay \(share) of the way into its Fade In: \(overlay), a straight line is \(want)")
    }
    // and evenly in its numbers: the share is the time's share, In or Out
    for p in stride(from: 0.0, through: 1.0, by: 0.1) {
      #expect(abs(ClipAnimations.state("fade", p, out: false).opacity - p) < 1e-9)
      #expect(abs(ClipAnimations.state("fade", p, out: true).opacity - p) < 1e-9)
    }
  }

  @Test func theDimUnderACardAndItsEchoesKeepTheirStrength() async throws {
    let root = try Self.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let media = try Self.media(root)
    // a card over a dimmed speaker: the speaker comes out at 0.55 × 0.55 of its light, as it always has
    var card: [String: Any] = ["clip": "black", "srcIn": 0.0, "from": 0.2, "to": 1.8, "box": ["x": 40, "y": 100, "w": 100, "h": 100], "radius": 0, "under": "dim", "enter": ["kind": "cut"], "exit": ["kind": "cut"]]
    var f = try await Renderer(try Self.doc(main: "white", ["broll": [card]]), media: media).frame(at: 1.0, scale: 1)
    #expect(Self.near(Self.px(f, 8, 8)[0], Self.stored(0.55 * 0.55), 6), "the dimmed speaker: \(Self.px(f, 8, 8)[0]), it has always been \(Self.stored(0.55 * 0.55))")
    #expect(Self.px(f, 90, 150)[0] < 12, "the card itself isn't dimmed or faded")
    // a narrow white card sliding in from the right over grey with one echo, which trails clear of it: the echo is
    // 0.55 × 0.55 of the card's light over 0.45 of the grey's, dimmed as well as thinned as it always was
    card = ["clip": "white", "srcIn": 0.0, "from": 0.2, "to": 1.8, "box": ["x": 40, "y": 100, "w": 20, "h": 100], "radius": 0, "trail": 1,
            "enter": ["kind": "slide", "dir": "left", "dur": 0.6], "exit": ["kind": "cut"]]
    f = try await Renderer(try Self.doc(main: "grey", ["broll": [card]]), media: media).frame(at: 0.4, scale: 1)
    let grey = Self.px(f, 8, 8)[0]
    var row = [Int](), x = 0
    while x < 180 { row.append(Self.px(f, x, 150)[0]); x += 1 }
    #expect(row.filter { $0 > 240 }.count >= 12, "the card isn't on the frame: \(Set(row).sorted())")
    let echo = Self.stored(0.55 * 0.55 + 0.45 * Self.light(grey)), truly = Self.mixed(255, 0.55, on: grey), thin = Self.mixed(255, 0.55 * 0.55, on: grey)
    #expect(abs(echo - truly) > 12 && abs(echo - thin) > 8, "the test can't tell an echo from a true fade: \(echo), \(truly), \(thin)")
    #expect(row.filter { Self.near($0, echo, 4) }.count >= 12, "its echo should be \(echo), as it has always been (a true fade at 0.55 is \(truly), at 0.3 \(thin)): \(Set(row).sorted())")
  }

  /// A see-through speaker frame (a ghosted speaker) is drawn as it always was: dimmed to its share as
  /// well as thinned to it, over what's behind it.
  @Test func aSeeThroughSpeakerFrameIsDrawnAsItWas() async throws {
    let root = try Self.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    // two speaker frames side by side on a red video (a photo is held as a freeze, which has no speaker frames): the
    // second sits over the grey the first put down, see-through
    var media = try Self.media(root)
    media["v"] = root.appendingPathComponent("v.mov")
    try await KeyframeRenderTests.writeClip(media["v"]!)
    let clips = media
    func shot(_ opacity: Double?) async throws -> CGImage {
      let first: [String: Any] = ["from": 0.0, "to": 1.2, "box": ["x": 0, "y": 0, "w": 90, "h": 320], "background": "#808080", "enter": ["kind": "cut"], "exit": ["kind": "cut"]]
      var second: [String: Any] = ["from": 0.0, "to": 1.2, "box": ["x": 90, "y": 0, "w": 90, "h": 320], "enter": ["kind": "cut"], "exit": ["kind": "cut"]]
      if let opacity { second["opacity"] = opacity }
      let e: [String: Any] = ["format": ["width": 180, "height": 320, "fps": 30], "pieces": [["clip": "v", "in": 0.0, "out": 1.2]],
                              "frames": opacity == 0 ? [first] : [first, second]]
      let d = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: e))
      return try await Renderer(d, media: clips).frame(at: 0.6, scale: 1)
    }
    let under = Self.px(try await shot(0), 135, 240)[0], whole = Self.px(try await shot(nil), 135, 240)[0]
    #expect(whole > 235 && under > 60 && under < 200, "the second frame whole \(whole), what's under it \(under)")
    for a in [0.55, 0.4] {
      let got = Self.px(try await shot(a), 135, 240)[0]
      let asItWas = Self.stored(a * a * Self.light(whole) + (1 - a) * Self.light(under)), truly = Self.mixed(whole, a, on: under)
      #expect(abs(asItWas - truly) > 12, "the test can't tell the two apart: \(asItWas), \(truly)")
      #expect(Self.near(got, asItWas, 5), "a speaker frame at \(a) is \(got); it has always been \(asItWas) (a true fade is \(truly))")
    }
  }

  @Test func aFrameShowingAFadeIsKeyedAgainAndAnyOtherKeepsItsKey() async throws {
    let root = try Self.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let media = try Self.media(root)
    func key(_ d: EditDocument, _ frame: Int = 30) -> String {
      let r = d.resolvingPhotos(media)
      return ChunkedRender.descriptor(r, renderer: Renderer(r, media: media), frame: frame, graphicsKey: "")
    }
    let mark = "|fade:v\(Framing.fadeVersion)"
    #expect(Framing.fadeVersion == 4)
    let sticker: [String: Any] = ["image": "white", "x": 0.5, "y": 0.5, "size": 0.5, "from": 0.0, "to": 2.0]
    let lane: [String: Any] = ["clip": "white", "in": 0.0, "out": 2.0, "from": 0.0, "x": 0.5, "y": 0.5, "size": 0.5]
    let card: [String: Any] = ["clip": "white", "srcIn": 0.0, "from": 0.5, "to": 1.9, "box": ["x": 40, "y": 100, "w": 100, "h": 100], "under": "dim", "enter": ["kind": "cut"], "exit": ["kind": "cut"]]
    // nothing faded: no mark, so the chunks saved before keep their keys
    let plain: [(String, EditDocument)] = [
      ("a clip alone", try Self.doc()), ("a text at full strength", try Self.doc(["texts": [Self.text()]])),
      ("a sticker", try Self.doc(["overlays": [sticker]])), ("an overlay", try Self.doc(["clipOverlays": [lane]])),
      ("a clip at full Opacity", try Self.doc(piece: ["opacity": 1.0])), ("a card over a dimmed speaker", try Self.doc(["broll": [card]])),
    ]
    for (what, d) in plain { #expect(!key(d).contains("|fade"), "\(what) has nothing faded: \(key(d))") }
    // something faded on the frame: marked
    let faded: [(String, EditDocument, Int)] = [
      ("a text at half", try Self.doc(["texts": [Self.text(["opacity": 0.5])]]), 30),
      ("a text fading in", try Self.doc(["texts": [Self.text()]]), 3),
      ("a sticker at half", try Self.doc(["overlays": [sticker.merging(["opacity": 0.5]) { $1 }]]), 30),
      ("an overlay at half", try Self.doc(["clipOverlays": [lane.merging(["opacity": 0.5]) { $1 }]]), 30),
      ("a clip at half", try Self.doc(piece: ["opacity": 0.5]), 30),
      ("a clip fading in", try Self.doc(piece: ["enter": ["kind": "fade", "dur": 1.0]]), 6),
      ("a card fading in", try Self.doc(["broll": [card.merging(["enter": ["kind": "fade", "dur": 0.6]]) { $1 }]]), 20),
      ("a card with echoes", try Self.doc(["broll": [card.merging(["trail": 2]) { $1 }]]), 30),
    ]
    for (what, d, frame) in faded { #expect(key(d, frame).hasSuffix(mark + "|g:"), "\(what) shows a fade: \(key(d, frame))") }
    // after the cut a blending transition draws the outgoing shot as it is at the cut: a see-through speaker frame on it
    // fades the transition, though it has ended by then
    func cut(_ frames: [[String: Any]]) throws -> EditDocument {
      let e: [String: Any] = ["format": ["width": 180, "height": 320, "fps": 30],
        "pieces": [["clip": "white", "in": 0.0, "out": 1.0, "pushIn": 0.0], ["clip": "grey", "in": 0.0, "out": 1.0, "pushIn": 0.0]],
        "transitions": [["at": 1.0, "kind": "fade", "dur": 0.4]], "frames": frames]
      return try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: e))
    }
    let whole: [String: Any] = ["from": 0.0, "to": 1.0, "box": ["x": 0, "y": 0, "w": 90, "h": 320], "enter": ["kind": "cut"], "exit": ["kind": "cut"]]
    let ghost: [String: Any] = ["from": 0.0, "to": 1.0, "box": ["x": 90, "y": 0, "w": 90, "h": 320], "opacity": 0.5, "enter": ["kind": "cut"], "exit": ["kind": "cut"]]
    let held = key(try cut([whole]), 33), heldGhost = key(try cut([whole, ghost]), 33), before = key(try cut([whole, ghost]), 15)
    #expect(!held.contains("|fade"), "a whole speaker frame held through a fade: \(held)")
    #expect(heldGhost.contains(mark), "a see-through speaker frame held through a fade: \(heldGhost)")
    #expect(before.contains(mark))
    // once it's fully in, a clip, a text or a card that faded in shows nothing faded
    #expect(!key(try Self.doc(piece: ["enter": ["kind": "fade", "dur": 0.5]]), 45).contains("|fade"))
    #expect(!key(try Self.doc(["texts": [Self.text()]]), 30).contains("|fade"))
    #expect(!key(try Self.doc(["broll": [card.merging(["enter": ["kind": "fade", "dur": 0.3]]) { $1 }]]), 40).contains("|fade"))
  }

  /// Graphics that go behind the cards (a cutout stretch with no person cut out): the cards are laid again over them.
  /// A see-through card laid there as well as in the picture showed at 1 − (1 − a)² of its strength, three quarters
  /// where it should be a half. It's laid once: its share of itself, and the rest of what's behind it.
  @Test func aFadingCardOverGraphicsBehindItIsLaidOnce() async throws {
    let root = try Self.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let media = try Self.media(root)
    let frame = CGRect(x: 0, y: 0, width: 180, height: 320)
    // the graphics: a grey band across rows 100…140 (Core Image's y runs up), clear everywhere else
    let band = CIImage(color: CIColor(red: 0.6, green: 0.6, blue: 0.6)).cropped(to: CGRect(x: 0, y: 320 - 140, width: 180, height: 40))
      .composited(over: CIImage(color: .clear).cropped(to: frame))
    let clear = CIImage(color: .clear).cropped(to: frame)
    let box: [String: Any] = ["x": 40, "y": 100, "w": 100, "h": 100]
    let card: [String: Any] = ["clip": "white", "srcIn": 0.0, "from": 0.5, "to": 1.9, "box": box, "radius": 0, "enter": ["kind": "fade", "dur": 0.6], "exit": ["kind": "cut"]]
    let cutouts: [String: Any] = ["cutouts": [["from": 0.0, "to": 2.0, "person": false]]]
    func shot(_ more: [String: Any], behind: CIImage?, at t: Double) async throws -> CGImage {
      let r = Renderer(try Self.doc(more), media: media)
      if let behind { r.overlayBehind = { _ in behind } }
      return try await r.frame(at: t, scale: 1)
    }
    func same(_ a: CGImage, _ b: CGImage) -> Bool { a.dataProvider?.data as Data? == b.dataProvider?.data as Data? }
    let eased = LookMath.ease(0.2, "out")                   // a fifth of the way in, at 0.62 s
    let twice = 1 - (1 - eased) * (1 - eased)
    #expect(eased > 0.4 && eased < 0.6 && Self.mixed(255, twice, on: 0) - Self.mixed(255, eased, on: 0) > 25, "the test can't tell once from twice")

    // nothing behind it but the black speaker: that share of white, with clear graphics and with the band elsewhere
    for (what, behind) in [("clear graphics", clear), ("a band of graphics", band)] {
      let f = try await shot(["broll": [card]].merging(cutouts) { $1 }, behind: behind, at: 0.62)
      let got = Self.px(f, 90, 170)[0]
      #expect(Self.near(got, Self.mixed(255, eased, on: 0), 7),
              "a card fading in, \(what) behind it: \(got); once it's \(Self.mixed(255, eased, on: 0)), twice \(Self.mixed(255, twice, on: 0))")
    }
    // over the band it's that share of white and the rest of the band, and round the card the band and the speaker are as they were
    let f = try await shot(["broll": [card]].merging(cutouts) { $1 }, behind: band, at: 0.62)
    let grey = Self.px(f, 8, 120)[0]
    #expect(grey > 120 && grey < 230 && Self.px(f, 8, 170)[0] < 6, "the band \(grey), the speaker \(Self.px(f, 8, 170)[0])")
    #expect(Self.near(Self.px(f, 90, 120)[0], Self.mixed(255, eased, on: grey), 7), "over the band: \(Self.px(f, 90, 120)[0]) for \(Self.mixed(255, eased, on: grey))")

    // two cards, the lower one whole and the upper fading in over half of it: the upper is laid once on both
    let lower: [String: Any] = ["clip": "grey", "srcIn": 0.0, "from": 0.0, "to": 2.0, "box": ["x": 40, "y": 150, "w": 100, "h": 100], "radius": 0, "enter": ["kind": "cut"], "exit": ["kind": "cut"]]
    let two = try await shot(["broll": [lower, card]].merging(cutouts) { $1 }, behind: clear, at: 0.62)
    let under = Self.px(two, 90, 230)[0]                    // the lower card alone
    #expect(under > 150 && under < 230)
    #expect(Self.near(Self.px(two, 90, 120)[0], Self.mixed(255, eased, on: 0), 7), "the upper card over the speaker: \(Self.px(two, 90, 120)[0])")
    #expect(Self.near(Self.px(two, 90, 180)[0], Self.mixed(255, eased, on: under), 7), "the upper card over the lower: \(Self.px(two, 90, 180)[0]) for \(Self.mixed(255, eased, on: under))")
    // and the other way up: a whole card over a fading one covers it
    let upper: [String: Any] = ["clip": "grey", "srcIn": 0.0, "from": 0.0, "to": 2.0, "box": ["x": 40, "y": 150, "w": 100, "h": 100], "radius": 0, "enter": ["kind": "cut"], "exit": ["kind": "cut"]]
    let covered = try await shot(["broll": [card, upper]].merging(cutouts) { $1 }, behind: clear, at: 0.62)
    #expect(Self.near(Self.px(covered, 90, 180)[0], under, 2) && Self.near(Self.px(covered, 90, 120)[0], Self.mixed(255, eased, on: 0), 7),
            "a whole card over the fading one: \(Self.px(covered, 90, 180)[0]), the fading one clear of it \(Self.px(covered, 90, 120)[0])")

    // once it's in, it's white whatever is behind it
    let whole = try await shot(["broll": [card]].merging(cutouts) { $1 }, behind: band, at: 1.5)
    #expect(Self.px(whole, 90, 120)[0] > 250 && Self.px(whole, 90, 170)[0] > 250 && Self.near(Self.px(whole, 8, 120)[0], grey, 1))
    // a stretch with no graphics to go behind draws nothing again: the frame is the one without the stretch
    let none = try await shot(["broll": [card]].merging(cutouts) { $1 }, behind: nil, at: 0.62)
    #expect(same(none, try await shot(["broll": [card]], behind: nil, at: 0.62)), "a cutout stretch with no graphics behind changed the frame")

    // the saved video, whole and in chunks, lays it once too: its frame at 0.6 s, a sixth of the way in
    // (a saved video's own levels: white and black are read from the same file)
    let d = try Self.doc(["broll": [card]].merging(cutouts) { $1 })
    let full = root.appendingPathComponent("card-full.mp4"), chunked = root.appendingPathComponent("card-chunked.mp4")
    var o = RenderOptions(); o.audio = false
    let r = Renderer(d, media: media)
    r.overlayBehind = { _ in CIImage(color: .clear).cropped(to: CGRect(x: 0, y: 0, width: 180, height: 320)) }
    _ = try await r.render(to: full, options: o)
    _ = try await ChunkedRender.render(d, media: media, to: chunked, chunkDir: root.appendingPathComponent("card-chunks"), workers: 1,
      overlayBehindFor: { _ in { _ in CIImage(color: .clear).cropped(to: CGRect(x: 0, y: 0, width: 180, height: 320)) } })
    let sixth = LookMath.ease(1.0 / 6, "out")
    for (name, url) in [("full render", full), ("chunked render", chunked)] {
      let white = Self.px(try await KeyframeRenderTests.frame(url, at: 1.5), 90, 170)[0]
      let saved = try await KeyframeRenderTests.frame(url, at: 0.6167)
      let got = Self.px(saved, 90, 170)[0], black = Self.px(saved, 8, 170)[0]
      let once = Self.mixed(white, sixth, on: black), laidTwice = Self.mixed(white, 1 - (1 - sixth) * (1 - sixth), on: black)
      #expect(white > 225 && black < 30, "\(name): the card \(white), the speaker \(black)")
      #expect(Self.near(got, once, 12) && abs(got - laidTwice) > 15, "\(name): a card a sixth of the way in is \(got); once it's \(once), twice \(laidTwice)")
    }

    // the saved chunks: a frame with a card coming in or going over such a stretch is keyed again, no other is
    func key(_ more: [String: Any], _ frame: Int) throws -> String {
      let r = try Self.doc(more).resolvingPhotos(media)
      return ChunkedRender.descriptor(r, renderer: Renderer(r, media: media), frame: frame, graphicsKey: "")
    }
    let mark = "|fade:v\(Framing.fadeVersion)|cards:once"
    #expect(try key(["broll": [card]].merging(cutouts) { $1 }, 20).contains(mark), "a card fading in over graphics behind it")
    #expect(try !key(["broll": [card]].merging(cutouts) { $1 }, 45).contains("|cards:once"), "the card is in: nothing see-through")
    #expect(try !key(["broll": [card]], 20).contains("|cards:once"), "no graphics go behind this card")
    #expect(try !key(cutouts, 20).contains("|cards:once") && !key(cutouts, 20).contains("|fade"), "no card at all")
  }

  @Test func theSavedVideoShowsTheFadeWholeAndInChunks() async throws {
    let root = try Self.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let media = try Self.media(root)
    let sticker: [String: Any] = ["image": "white", "x": 0.5, "y": 0.5, "size": 0.5, "from": 0.0, "to": 2.0]
    func saved(_ d: EditDocument, _ name: String) async throws -> [(String, URL)] {
      let full = root.appendingPathComponent(name + "-full.mp4"), chunked = root.appendingPathComponent(name + "-chunked.mp4")
      var o = RenderOptions(); o.audio = false
      _ = try await Renderer(d, media: media).render(to: full, options: o)
      _ = try await ChunkedRender.render(d, media: media, to: chunked, chunkDir: root.appendingPathComponent(name + "-chunks"), workers: 1)
      return [("full render", full), ("chunked render", chunked)]
    }
    let whole = try await saved(try Self.doc(main: "grey", ["overlays": [sticker]]), "whole")
    let half = try await saved(try Self.doc(main: "grey", ["overlays": [sticker.merging(["opacity": 0.5]) { $1 }]]), "half")
    for ((name, w), (_, h)) in zip(whole, half) {
      // (a saved video's own levels: the sticker at full strength and the video round it are read from the same file)
      let full = Self.px(try await KeyframeRenderTests.frame(w, at: 1.0), 90, 160)[0]
      let f = try await KeyframeRenderTests.frame(h, at: 1.0)
      let under = Self.px(f, 8, 8)[0], got = Self.px(f, 90, 160)[0]
      let want = Self.laid(full, 0.5, on: under), old = Self.dimmedTwice(full, 0.5, on: under)
      #expect(full > 225 && under > 100 && under < 200, "\(name): the sticker \(full), the video round it \(under)")
      #expect(Self.near(got, want, 12), "\(name): a sticker at half is \(got); a screen shows \(want) (dimmed twice it was \(old))")
      #expect(abs(got - old) > 15, "\(name): still dimmed twice: \(got)")
    }
  }
}
