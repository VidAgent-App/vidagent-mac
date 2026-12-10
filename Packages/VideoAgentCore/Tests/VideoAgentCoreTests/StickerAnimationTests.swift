import Testing
import Foundation
import CoreGraphics
@testable import VideoAgentCore

/// A sticker's In, Out and Loop: saved, kept from overlapping, drawn by the renderer in the frame, keyed in the chunks,
/// and nothing changed for a sticker without them.
@Suite(.media) struct StickerAnimationTests {
  /// One 11 s edit with one sticker, 2 s to 5 s.
  private func cutWithSticker() -> (TimelineCut, [String: Any]) {
    let e: [String: Any] = ["pieces": [["clip": "A", "in": 0.0, "out": 11.0]],
                            "overlays": [["image": "https://x/a.webp", "x": 0.5, "y": 0.5, "size": 0.3, "from": 2.0, "to": 5.0]]]
    return (TimelineCut(edit: e), e)
  }

  @Test func aStickerWithoutAnimationsIsSavedAndKeyedAsBefore() throws {
    let (cut, e) = cutWithSticker()
    #expect(cut.overlays[0].enter == nil && cut.overlays[0].loop == nil)
    let o = try #require(cut.overlay(0))
    #expect(!StickerAnimations.moves(o))
    let json = String(data: try JSONEncoder().encode(o), encoding: .utf8)!
    #expect(!json.contains("enter") && !json.contains("loop"), "an existing sticker's chunk key doesn't change")
    let saved = cut.apply(to: e)
    #expect((saved["overlays"] as? [[String: Any]])?.first?["enter"] == nil)
  }

  @Test func inOutAndLoopAreSavedReadAndKeptApart() throws {
    var (cut, e) = cutWithSticker()
    cut.setOverlayMotion(0, "enter", kind: "slide-left")
    cut.setOverlayMotion(0, "exit", kind: "fade")
    cut.setOverlayMotion(0, "loop", kind: "swing")
    #expect(cut.overlays[0].enter?.dur == 0.5 && cut.overlays[0].exit?.dur == 0.5 && cut.overlays[0].loop?.dur == 1)
    // the bar's handles can't cross: In dragged to 2.8 s of a 3 s sticker stops against Out's 0.5 s
    cut.setOverlayMotionLengths(0, enter: 2.8)
    #expect(cut.overlays[0].enter?.dur == 2.5)
    cut.setOverlayMotionLengths(0, exit: 2)
    #expect(cut.overlays[0].exit?.dur == 0.5, "Out stops against In")
    cut.setOverlayMotionLengths(0, enter: 0.8)
    cut.setOverlayMotionLengths(0, exit: 2.2)
    #expect(cut.overlays[0].enter?.dur == 0.8 && cut.overlays[0].exit?.dur == 2.2)
    // Loop's speed, Fast to Slow
    cut.setOverlayLoopCycle(0, 0.01)
    #expect(cut.overlays[0].loop?.dur == StickerAnimations.fastest)
    let saved = cut.apply(to: e)
    let d = (saved["overlays"] as? [[String: Any]])?.first
    #expect((d?["enter"] as? [String: Any])?["kind"] as? String == "slide-left" && (d?["loop"] as? [String: Any])?["kind"] as? String == "swing")
    let back = TimelineCut(edit: saved)
    #expect(back.overlays[0].enter == cut.overlays[0].enter && back.overlays[0].exit == cut.overlays[0].exit && back.overlays[0].loop == cut.overlays[0].loop)
    // the render's document reads them, and Duplicate keeps them
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: ["format": ["width": 1080, "height": 1920, "fps": 30], "pieces": [], "overlays": saved["overlays"]!]))
    #expect(doc.overlays[0].enter?.kind == "slide-left" && doc.overlays[0].loop?.dur == 0.1)
    let copy = cut.duplicateOverlay(0)
    #expect(copy.map { cut.overlays[$0].enter == cut.overlays[0].enter } == true)
    // None takes one off; a kind it doesn't know isn't read
    cut.setOverlayMotion(0, "loop", kind: nil)
    #expect(cut.overlays[0].loop == nil)
    e["overlays"] = [["image": "x", "x": 0.5, "y": 0.5, "size": 0.3, "from": 2.0, "to": 5.0, "enter": ["kind": "type", "dur": 1]]]
    #expect(TimelineCut(edit: e).overlays[0].enter == nil, "a text's type-on isn't a sticker's")
  }

  @Test func aTrimOrAPickWithNoRoomLeftKeepsTheHandlesApart() {
    var (cut, _) = cutWithSticker()                      // 3 s
    cut.setOverlayMotion(0, "enter", kind: "fade")
    cut.setOverlayMotionLengths(0, enter: 2.5)
    cut.setOverlayMotion(0, "exit", kind: "fade")
    #expect(cut.overlays[0].enter!.dur! + cut.overlays[0].exit!.dur! <= 3.001)
    // trimmed to a second: both shortened together, as they play
    cut.trimOverlayEnd(0, to: 3)
    let a = cut.overlays[0].enter!.dur!, b = cut.overlays[0].exit!.dur!
    #expect(a + b <= 1.011 && a > b, "after the trim: \(a) + \(b)")
    // and Out's handle still moves: it stops against In, not at nothing
    cut.setOverlayMotionLengths(0, exit: 0.9)
    #expect(abs(cut.overlays[0].exit!.dur! - (1 - a)) < 0.02)
    // a 1 s sticker whose In fills it: a new Out leaves them fitting
    var (c2, _) = cutWithSticker()
    c2.trimOverlayEnd(0, to: 3)
    c2.setOverlayMotion(0, "enter", kind: "fade")
    c2.setOverlayMotionLengths(0, enter: 1)
    c2.setOverlayMotion(0, "exit", kind: "rise")
    #expect(c2.overlays[0].enter!.dur! + c2.overlays[0].exit!.dur! <= 1.011, "\(c2.overlays[0])")
  }

  @Test func theFrameMovesItInAndOutAndRoundItsLoop() throws {
    let fade = EditDocument.TextMotion(kind: "fade", dur: 1)
    let start = try #require(StickerAnimations.frame(enter: fade, exit: nil, loop: nil, from: 2, to: 5, at: 2))
    #expect(start.opacity < 0.01)
    #expect(StickerAnimations.frame(enter: fade, exit: nil, loop: nil, from: 2, to: 5, at: 3.5)?.opacity == 1)
    #expect(StickerAnimations.frame(enter: nil, exit: fade, loop: nil, from: 2, to: 5, at: 4.99)!.opacity < 0.05)
    #expect(StickerAnimations.frame(enter: fade, exit: nil, loop: nil, from: 2, to: 5, at: 5) == nil, "not on screen after it ends")
    let slide = StickerAnimations.frame(enter: .init(kind: "slide-left", dur: 1), exit: nil, loop: nil, from: 0, to: 3, at: 0)!
    #expect(slide.dx < -0.1)
    // a loop is back where it began after a whole turn, at its own speed
    let swing = EditDocument.TextMotion(kind: "swing", dur: 2)
    let a = StickerAnimations.frame(enter: nil, exit: nil, loop: swing, from: 0, to: 10, at: 0.5)!, b = StickerAnimations.frame(enter: nil, exit: nil, loop: swing, from: 0, to: 10, at: 2.5)!
    #expect(abs(a.rotate - b.rotate) < 0.001 && abs(a.rotate) > 5)
    // In and Out too long for a short sticker share it
    let both = StickerAnimations.lengths(enter: .init(kind: "fade", dur: 2), exit: .init(kind: "fade", dur: 2), length: 1)
    #expect(abs(both.enter - 0.5) < 0.001 && abs(both.exit - 0.5) < 0.001)
  }

  @Test func theRenderDrawsItAndItsChunkKnowsWhereItIs() async throws {
    let root = try FadeRenderTests.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let media = try FadeRenderTests.media(root)
    func doc(_ sticker: [String: Any]) throws -> EditDocument {
      try FadeRenderTests.doc(["overlays": [sticker]]).resolvingPhotos(media)
    }
    let plain: [String: Any] = ["image": "white", "x": 0.5, "y": 0.5, "size": 0.5, "from": 0.0, "to": 2.0]
    var fading = plain; fading["enter"] = ["kind": "fade", "dur": 1.0]
    func middle(_ d: EditDocument, at t: Double) async throws -> UInt8 {
      let img = try await Renderer(d, media: media).frame(at: t, scale: 1)
      var px = [UInt8](repeating: 0, count: 4)
      let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
      ctx.draw(img, in: CGRect(x: -Double(img.width) / 2, y: -Double(img.height) / 2, width: Double(img.width), height: Double(img.height)))
      return px[0]
    }
    let whole = try await middle(doc(plain), at: 0.1), early = try await middle(doc(fading), at: 0.1), late = try await middle(doc(fading), at: 1.5)
    #expect(whole > 230, "a white sticker over black: \(whole)")
    #expect(early < whole - 60, "a tenth of the way through its fade it's still faint: \(early)")
    #expect(late > 230, "after its In it's whole: \(late)")
    // the chunk: a plain sticker's key doesn't carry a frame state; a moving one's does, and differs through its In
    func key(_ d: EditDocument, _ frame: Int) -> String { ChunkedRender.descriptor(d, renderer: Renderer(d, media: media), frame: frame, graphicsKey: "") }
    let p = try doc(plain), m = try doc(fading)
    // (the sticker's part of a frame's key: its JSON and, moving, where it is)
    func sticker(_ k: String) -> String { k.components(separatedBy: "|ov:").dropFirst().first?.components(separatedBy: "|").first ?? "" }
    #expect(!sticker(key(p, 3)).isEmpty && !sticker(key(p, 3)).contains("}@"), "a still sticker carries no frame state: \(sticker(key(p, 3)))")
    #expect(sticker(key(p, 3)) == sticker(key(p, 45)))
    #expect(sticker(key(m, 3)) != sticker(key(m, 15)), "two moments of its In key apart")
    #expect(sticker(key(m, 45)) == sticker(key(m, 50)), "after its In it's at rest")
  }

  @Test func fullFrameSlidesPushEdgeToEdgeAndScaleBounceOvershoots() throws {
    // Slide down enters from off the top edge at 100% opacity (no fade)
    let downStart = try #require(StickerAnimations.frame(enter: .init(kind: "slide-screen-down", dur: 0.5), exit: nil, loop: nil, from: 0, to: 3, at: 0, x: 0.5, y: 0.35, size: 0.4, aspect: 1, frameAspect: 16.0 / 9.0))
    #expect(downStart.opacity == 1, "full-frame slide stays opaque")
    #expect(downStart.dy <= -(0.35 * (16.0 / 9.0) + 0.2), "starts off the top edge: \(downStart.dy)")
    // Push-off swap: sticker A leaves rightward with Slide right Out while sticker B enters rightward with Slide right In
    let aOut = try #require(StickerAnimations.frame(enter: nil, exit: .init(kind: "slide-screen-right", dur: 0.5), loop: nil, from: 0, to: 2, at: 1.75, x: 0.5, y: 0.5, size: 0.3, aspect: 1, frameAspect: 16.0 / 9.0))
    let bIn = try #require(StickerAnimations.frame(enter: .init(kind: "slide-screen-right", dur: 0.5), exit: nil, loop: nil, from: 1.5, to: 3.5, at: 1.75, x: 0.5, y: 0.5, size: 0.3, aspect: 1, frameAspect: 16.0 / 9.0))
    #expect(aOut.opacity == 1 && bIn.opacity == 1)
    #expect(aOut.dx > 0.3 && bIn.dx < -0.3 && abs(aOut.dx + bIn.dx) < 1e-6, "lockstep push-off swap: aOut=\(aOut.dx) bIn=\(bIn.dx)")
    let aEnd = try #require(StickerAnimations.frame(enter: nil, exit: .init(kind: "slide-screen-right", dur: 0.5), loop: nil, from: 0, to: 2, at: 1.999, x: 0.5, y: 0.5, size: 0.3, aspect: 1, frameAspect: 16.0 / 9.0))
    #expect(aEnd.dx >= 0.65, "leaves completely past the right edge: \(aEnd.dx)")
    // Elastic scale-spring Bounce in / Bounce out
    let bStart = try #require(StickerAnimations.frame(enter: .init(kind: "bounce-scale", dur: 0.5), exit: nil, loop: nil, from: 0, to: 2, at: 0))
    let bOver = try #require(StickerAnimations.frame(enter: .init(kind: "bounce-scale", dur: 0.5), exit: nil, loop: nil, from: 0, to: 2, at: 0.2))
    let bSettled = try #require(StickerAnimations.frame(enter: .init(kind: "bounce-scale", dur: 0.5), exit: nil, loop: nil, from: 0, to: 2, at: 1.0))
    let bExitPop = try #require(StickerAnimations.frame(enter: nil, exit: .init(kind: "bounce-scale", dur: 0.5), loop: nil, from: 0, to: 2, at: 1.575))
    let bExitEnd = try #require(StickerAnimations.frame(enter: nil, exit: .init(kind: "bounce-scale", dur: 0.5), loop: nil, from: 0, to: 2, at: 1.999))
    #expect(bStart.scale < 0.01 && bOver.scale > 1.08 && abs(bSettled.scale - 1) < 1e-6)
    #expect(bExitPop.scale > 1.08 && bExitEnd.scale < 0.02)
    #expect(StickerAnimations.name(("bounce-scale", "Bounce in"), out: false) == "Bounce in")
    #expect(StickerAnimations.name(("bounce-scale", "Bounce in"), out: true) == "Bounce out")
  }
}
