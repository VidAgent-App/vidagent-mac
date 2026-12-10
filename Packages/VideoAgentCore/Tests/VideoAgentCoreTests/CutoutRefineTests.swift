import Testing
import Foundation
import CoreImage
@testable import VideoAgentCore

/// Auto removal's Feather, Expand and Invert: each one's effect on a known mask, the defaults costing nothing, the same
/// share of the picture at any mask size (the preview's and the render's), the frame's edges held, and the render's
/// cut-out using it under the brush.
@Suite struct CutoutRefineTests {
  /// 400 × 200, the left half kept (x below 200), as Apple's cut-out of someone on the left would be.
  private func half(width: CGFloat = 400, height: CGFloat = 200) -> CIImage {
    CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: width / 2, height: height))
      .composited(over: CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: width, height: height)))
  }
  private func look(feather: Double? = nil, expand: Double? = nil, invert: Bool? = nil, cutout: String? = nil) -> EditDocument.ClipBackground {
    EditDocument.ClipBackground(background: "#000000", cutout: cutout, feather: feather, expand: expand, invert: invert)
  }
  private static let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
  /// The mask's value at pixel (x, y) of its own extent, y up.
  private func value(_ img: CIImage, _ x: CGFloat, _ y: CGFloat = 100) -> Int {
    var v = [UInt8](repeating: 0, count: 4)
    let e = img.extent
    Self.context.render(img, toBitmap: &v, rowBytes: 4, bounds: CGRect(x: e.minX + x, y: e.minY + y, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
    return Int(v[0])
  }

  @Test func theDefaultsLeaveTheMaskAsItIs() {
    let m = half()
    for l in [nil, look(), look(feather: 0, expand: 0, invert: false)] { #expect(Cutout.refined(m, l) === m, "\(String(describing: l))") }
    #expect(!Cutout.refines(look(feather: 0, expand: 0, invert: false)))
    // Custom removal alone has none of them (they're Auto removal's)
    #expect(Cutout.refined(m, look(feather: 50, expand: 50, invert: true, cutout: Cutout.custom)) === m)
    #expect(Cutout.refines(look(feather: 1)) && Cutout.refines(look(expand: -1)) && Cutout.refines(look(invert: true)))
  }

  @Test func expandGrowsOrShrinksWhatsKeptByAShareOfThePicture() {
    // at 100 the edge moves 2 % of the long side: 8 px on 400
    let grown = Cutout.refined(half(), look(expand: 100))
    #expect(grown.extent == half().extent)
    #expect(value(grown, 205) > 250, "5 px past the edge is kept: \(value(grown, 205))")
    #expect(value(grown, 212) < 5, "12 px past it isn't: \(value(grown, 212))")
    #expect(value(grown, 100) > 250 && value(grown, 350) < 5)
    let shrunk = Cutout.refined(half(), look(expand: -100))
    #expect(value(shrunk, 195) < 5, "5 px inside the edge goes: \(value(shrunk, 195))")
    #expect(value(shrunk, 188) > 250, "12 px inside stays: \(value(shrunk, 188))")
    // half way: half as far (4 px)
    let some = Cutout.refined(half(), look(expand: 50))
    #expect(value(some, 202) > 250 && value(some, 207) < 5, "\(value(some, 202)) \(value(some, 207))")
  }

  @Test func featherSoftensTheEdgeOnly() {
    // at 100 the blur's sigma is 1.2 % of the long side: 4.8 px on 400
    let soft = Cutout.refined(half(), look(feather: 100))
    let at = value(soft, 199), out = value(soft, 201)
    #expect(at > 100 && at < 220 && out > 40 && out < 160, "the edge is part kept: \(at) \(out)")
    #expect(value(soft, 193) > value(soft, 199) && value(soft, 207) < value(soft, 201), "and fades across it")
    #expect(value(soft, 100) > 250 && value(soft, 300) < 5, "away from the edge as it was")
    let hard = half()
    #expect(value(hard, 199) > 250 && value(hard, 201) < 5, "(the mask's own edge is hard)")
  }

  @Test func invertKeepsWhatWentAndAfterExpand() {
    let inverted = Cutout.refined(half(), look(invert: true))
    #expect(value(inverted, 100) < 5 && value(inverted, 300) > 250, "\(value(inverted, 100)) \(value(inverted, 300))")
    // Expand first, then Invert: the person grown, then taken away (what's kept is the background, less of it)
    let both = Cutout.refined(half(), look(expand: 100, invert: true))
    #expect(value(both, 205) < 5 && value(both, 212) > 250, "\(value(both, 205)) \(value(both, 212))")
  }

  @Test func theSameShareOfThePictureAtAnySize() {
    // the preview's mask (up to 1280) and the render's (the frame's size, here bigger than 1280: worked on smaller, then
    // stretched back) move the edge by the same share of the picture
    for width in [CGFloat(400), 2560] {
      let m = Cutout.refined(half(width: width, height: width / 2), look(expand: 100))
      #expect(m.extent.width == width)
      #expect(value(m, width * 0.513, width / 4) > 240, "\(width): 1.3 % past the edge is kept")
      #expect(value(m, width * 0.527, width / 4) < 15, "\(width): 2.7 % past it isn't")
    }
  }

  @Test func theFramesEdgesAreHeld() {
    // someone reaching the foot of the frame (y 0 here, y up): shrunk or softened, they still reach it
    let foot = CIImage(color: .white).cropped(to: CGRect(x: 100, y: 0, width: 200, height: 120))
      .composited(over: CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 400, height: 200)))
    #expect(value(Cutout.refined(foot, look(expand: -100)), 200, 0) > 250, "shrunk")
    #expect(value(Cutout.refined(foot, look(feather: 100)), 200, 0) > 245, "softened")
    #expect(value(Cutout.refined(foot, look(expand: -100)), 200, 115) < 5, "(its top does move in)")
  }

  @Test func theRendersCutOutRefinesItUnderTheBrush() throws {
    // the render's cut-out of a photo (pieceCutout, a piece's and an overlay's) and Change BG's (stillCutoutMask): the mask
    // refined, then the brush over it, so a Keep stroke keeps what it covers even inverted
    let renderer = Renderer(EditDocument(), media: [:])
    renderer.setTestMask { image in
      let e = image.extent
      return CIImage(color: .white).cropped(to: CGRect(x: e.minX, y: e.minY, width: e.width / 2, height: e.height))
        .composited(over: CIImage(color: .black).cropped(to: e))
    }
    let photo = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 400, height: 200))
    var l = look(invert: true)
    let drawn = try #require(renderer.pieceCutout(photo, clip: "", look: l, at: 0))
    #expect(value(drawn, 100) < 5 && value(drawn, 300) > 250, "inverted")
    let still = try #require(renderer.stillCutoutMask(of: photo, look: l))
    #expect(value(still, 100) < 5 && value(still, 300) > 250, "Change BG's the same")
    // (an id of its own: the brush keeps its shapes by stroke id, and CutoutTests paints a "k" elsewhere at the same time)
    l.strokes = [EditDocument.Stroke(id: "refine-keep", t: 0, size: 0.1, points: [[0.25, 0.5]])]
    let brushed = try #require(renderer.pieceCutout(photo, clip: "", look: l, at: 0))
    #expect(value(brushed, 100) > 250, "the Keep stroke over it")
    #expect(value(brushed, 30) < 5 && value(brushed, 300) > 250, "the rest inverted")
    // and an overlay's (the same cut-out, see-through where it's taken away)
    let overlay = renderer.overlayCutOut(photo, clip: "", look: look(expand: -100), at: 0)
    var px = [UInt8](repeating: 0, count: 4)
    Self.context.render(overlay, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 195, y: 100, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
    #expect(px[3] < 5, "shrunk: see-through 5 px inside the edge (\(px))")
    Self.context.render(overlay, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 100, y: 100, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
    #expect(px[3] > 250 && px[0] > 250, "kept further in (\(px))")
  }

  @Test func compositeDrawsCustomPhotoBehindCutout() {
    let fg = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 400, height: 200))
    let bg = CIImage(color: .blue).cropped(to: CGRect(x: 0, y: 0, width: 200, height: 200))
    let look = EditDocument.ClipBackground(image: "bg-photo")
    let out = Cutout.composite(fg, mask: half(), look: look, scale: 1, picture: bg)
    var left = [UInt8](repeating: 0, count: 4), right = [UInt8](repeating: 0, count: 4)
    Self.context.render(out, toBitmap: &left, rowBytes: 4, bounds: CGRect(x: 100, y: 100, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
    Self.context.render(out, toBitmap: &right, rowBytes: 4, bounds: CGRect(x: 300, y: 100, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
    #expect(left[0] > 240 && left[2] < 15, "left half keeps foreground red: \(left)")
    #expect(right[2] > 240 && right[0] < 15, "right half shows custom blue photo: \(right)")
  }

  @Test func overlayAutoCutoutClearsEmptyFrameAndRespectsInvert() {
    let renderer = Renderer(EditDocument(), media: [
      "vid": URL(fileURLWithPath: "/tmp/vid.mp4"),
      "still": URL(fileURLWithPath: "/tmp/still.png"),
    ])
    renderer.setTestMask { _ in nil }
    let frame = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 200, height: 200))
    func alpha(_ img: CIImage, _ x: Int, _ y: Int) -> UInt8 {
      var px = [UInt8](repeating: 0, count: 4)
      Self.context.render(img, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
      return px[3]
    }
    let cleared = renderer.overlayCutOut(frame, clip: "vid", look: look(), at: 0)
    #expect(alpha(cleared, 100, 100) < 5, "empty Auto frame on video overlay must be transparent")
    let inverted = renderer.overlayCutOut(frame, clip: "vid", look: look(invert: true), at: 0)
    #expect(alpha(inverted, 100, 100) > 250, "inverted empty Auto frame keeps full picture")
    var brushedLook = look()
    brushedLook.strokes = [EditDocument.Stroke(id: "empty-overlay-keep", t: 0, size: 0.2, points: [[0.5, 0.5]])]
    let brushed = renderer.overlayCutOut(frame, clip: "vid", look: brushedLook, at: 0)
    #expect(alpha(brushed, 100, 100) > 250 && alpha(brushed, 10, 10) < 5, "Keep stroke over empty Auto frame stays visible")
    var customEmpty = EditDocument.ClipBackground(background: "#000000")
    customEmpty.cutout = Cutout.custom
    let customWhole = renderer.overlayCutOut(frame, clip: "vid", look: customEmpty, at: 0)
    #expect(alpha(customWhole, 100, 100) > 250, "unbrushed Custom removal keeps picture whole")
    let photoWhole = renderer.overlayCutOut(frame, clip: "still", look: look(), at: 0)
    #expect(alpha(photoWhole, 100, 100) > 250, "photo overlay where nothing stands out stays visible (matches preview)")
  }

  @Test func pieceBackgroundPhotoTrackedInMediaFingerprintAndChunkDependencies() throws {
    let json = ##"{"format":{"fps":20},"pieces":[{"clip":"a","in":0,"out":1,"background":{"image":"cutout-bg"}},{"clip":"b","in":0,"out":1,"background":{"image":"disabled-bg","off":true}},{"clip":"c","in":0,"out":1}],"transitions":[{"at":1,"kind":"fade","dur":0.4}]}"##
    let doc = try JSONDecoder().decode(EditDocument.self, from: Data(json.utf8))
    let media = ["a", "b", "c", "cutout-bg", "disabled-bg", "unused"].reduce(into: [String: URL]()) {
      $0[$1] = URL(fileURLWithPath: "/tmp/\($1).png")
    }
    let referenced = Set(MediaFingerprint.referencedMedia(doc, media: media).keys)
    #expect(referenced == ["a", "b", "c", "cutout-bg"], "active piece.background.image is referenced; off:true and unused are omitted: \(referenced)")

    let r = Renderer(doc, media: [:])
    #expect(ChunkedRender.sourceDependencies(doc, renderer: r, at: 0.2) == ["a", "cutout-bg"])
    // inside the fade from piece a into piece b: a is the outgoing transition partner, so its cutout photo stays a dependency
    #expect(ChunkedRender.sourceDependencies(doc, renderer: r, at: 1.1) == ["a", "b", "cutout-bg"])
    // inside piece b after the fade: its background has off:true so disabled-bg is not tracked
    #expect(ChunkedRender.sourceDependencies(doc, renderer: r, at: 1.5) == ["b"])
    // piece c has no cutout photo
    #expect(ChunkedRender.sourceDependencies(doc, renderer: r, at: 2.5) == ["c"])
  }
}
