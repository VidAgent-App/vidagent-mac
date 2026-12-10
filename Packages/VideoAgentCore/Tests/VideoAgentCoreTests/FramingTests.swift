import Testing
import Foundation
import AVFoundation
import CoreGraphics
@testable import VideoAgentCore

/// A piece's crop: the frame's shape fills the frame, another shape fits in it with bars, and the picture turns
/// inside its crop.
@Suite(.media) struct FramingTests {
  let out = CGSize(width: 180, height: 320)

  @Test func aCropOfTheFramesShapeFillsItAsBefore() {
    let crop = CGRect(x: 10, y: 20, width: 90, height: 160)
    #expect(Framing.fills(crop, out))
    #expect(Framing.shown(crop, out) == CGRect(origin: .zero, size: out))
    #expect(CGPoint(x: 10, y: 20).applying(Framing.transform(crop, out)).equalTo(.zero))
    #expect(Framing.plain(crop, tilt: 0, out) && !Framing.plain(crop, tilt: 5, out))
  }

  @Test func anotherShapeFitsWithBars() {
    let square = CGRect(x: 0, y: 70, width: 180, height: 180)
    #expect(!Framing.fills(square, out))
    #expect(Framing.shown(square, out) == CGRect(x: 0, y: 70, width: 180, height: 180))
    let wide = CGRect(x: 0, y: 0, width: 160, height: 90)       // 16:9 in a 9:16 frame: a band across the middle
    let band = Framing.shown(wide, out)
    #expect(band.width == 180 && abs(band.height - 101.25) < 0.01 && abs(band.midY - 160) < 0.01)
    #expect(!Framing.plain(square, tilt: 0, out))
  }

  @Test func tiltTurnsThePictureClockwiseAboutTheCropsCentre() {
    let crop = CGRect(x: 0, y: 0, width: 180, height: 320)
    let t = Framing.transform(crop, tilt: 90, out)
    // the picture's top middle turns to the right of the centre
    let p = CGPoint(x: 90, y: 60).applying(t)
    #expect(abs(p.x - 190) < 0.01 && abs(p.y - 160) < 0.01)
  }

  @Test func theRendererLeavesBarsAndTurnsThePicture() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("va-framing-\(UUID().uuidString).mov")
    defer { try? FileManager.default.removeItem(at: url) }
    try await writeTwoTone(url)                                             // left half white, right half dark
    func render(_ piece: String) async throws -> CGImage {
      let doc = try JSONDecoder().decode(EditDocument.self, from: Data("""
      {"format": {"width": 180, "height": 320, "fps": 30}, "pieces": [{"clip": "c", "in": 0, "out": 1\(piece)}]}
      """.utf8))
      return try await Renderer(doc, media: ["c": url]).frame(at: 0.5, scale: 1)
    }
    let plain = try await render("")
    #expect(grey(plain, 45, 160) > 200 && grey(plain, 135, 160) < 60)
    // 1:1: black bars above and below, the picture between them
    let square = try await render(#", "crop": {"x": 0, "y": 70, "w": 180, "h": 180}"#)
    #expect(grey(square, 90, 20) < 10 && grey(square, 90, 300) < 10, "bars")
    #expect(grey(square, 45, 160) > 200 && grey(square, 135, 160) < 60, "the picture between them")
    // turned half way round: the white half is on the right
    let turned = try await render(#", "tilt": 180"#)
    #expect(grey(turned, 45, 160) < 60 && grey(turned, 135, 160) > 200)
    // the whole export (it reads frames another way): the same bars
    let doc = try JSONDecoder().decode(EditDocument.self, from: Data("""
    {"format": {"width": 180, "height": 320, "fps": 30}, "pieces": [{"clip": "c", "in": 0, "out": 1, "crop": {"x": 0, "y": 70, "w": 180, "h": 180}, "tilt": 180}]}
    """.utf8))
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("va-framing-out-\(UUID().uuidString).mp4")
    defer { try? FileManager.default.removeItem(at: file) }
    var o = RenderOptions(); o.audio = false
    _ = try await Renderer(doc, media: ["c": url]).render(to: file, options: o)
    let gen = AVAssetImageGenerator(asset: AVURLAsset(url: file))
    gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
    let frame = try await gen.image(at: CMTime(seconds: 0.5, preferredTimescale: 600)).image
    #expect(grey(frame, 90, 20) < 16 && grey(frame, 90, 300) < 16, "bars in the export")
    #expect(grey(frame, 45, 160) < 60 && grey(frame, 135, 160) > 200, "turned in the export")
  }


  /// A 9:16 clip sitting whole in a square video, cropped to its centre square, stays as big as it was
  /// on the screen, not filling the frame: its Transform's zoom is the whole clip's scale against the square's; centred,
  /// it doesn't move.
  @Test func aCentredSquareOfAClipSittingWholeKeepsItsSize() {
    let square = CGSize(width: 180, height: 180)
    let t = Framing.keptTransform(oldCrop: CGRect(x: 0, y: 0, width: 180, height: 320), old: nil, newCrop: CGRect(x: 0, y: 70, width: 180, height: 180), output: square)
    #expect(t?.zoom == 0.563, "\(String(describing: t))")                 // 180/320, as 607.5 of 1080
    #expect(t?.x == nil && t?.y == nil)
    // on a 1080 frame
    let big = Framing.keptTransform(oldCrop: CGRect(x: 0, y: 0, width: 1080, height: 1920), old: nil, newCrop: CGRect(x: 0, y: 420, width: 1080, height: 1080), output: CGSize(width: 1080, height: 1080))
    #expect(abs(1080 * (big?.zoom ?? 1) - 607.5) < 1, "\(String(describing: big))")
  }

  /// A filling 9:16 clip in a 9:16 video cropped to its centre square: a square as wide as the clip, with bars above
  /// and below, which a square crop already fits as: no Transform.
  @Test func aCentredSquareOfAFillingClipNeedsNoTransform() {
    let t = Framing.keptTransform(oldCrop: Framing.centred(CGSize(width: 180, height: 320), aspect: 180.0 / 320), old: nil,
                                  newCrop: CGRect(x: 0, y: 70, width: 180, height: 180), output: out)
    #expect(t == nil, "\(String(describing: t))")
  }

  /// Off the middle, the part kept stays where it was: the top square of the whole clip in a square video moves up by
  /// where its middle was; a Transform the clip already had is kept and built on.
  @Test func anOffCentreCropStaysWhereItWas() {
    let square = CGSize(width: 180, height: 180)
    let top = Framing.keptTransform(oldCrop: CGRect(x: 0, y: 0, width: 180, height: 320), old: nil, newCrop: CGRect(x: 0, y: 0, width: 180, height: 180), output: square)
    // the whole clip sat 101.25 wide from x 39.375; its top square's middle (90, 90) was at (90, 50.6): 39.4 up
    #expect(top?.zoom == 0.563 && top?.x == nil && abs((top?.y ?? 0) + 39.4) < 0.11, "\(String(describing: top))")
    var mine = EditDocument.PieceTransform(); mine.zoom = 2; mine.x = 10; mine.mirror = true
    let kept = Framing.keptTransform(oldCrop: CGRect(x: 0, y: 0, width: 180, height: 320), old: mine, newCrop: CGRect(x: 0, y: 70, width: 180, height: 180), output: square)
    #expect(kept?.mirror == true && kept?.zoom == 1.125 && kept?.x == 10, "\(String(describing: kept))")
    var turned = EditDocument.PieceTransform(); turned.turns = 1
    #expect(Framing.keptTransform(oldCrop: CGRect(x: 0, y: 0, width: 180, height: 320), old: turned, newCrop: CGRect(x: 0, y: 70, width: 180, height: 180), output: square) == turned)
  }

  /// The timeline's ✓ (TimelineCut.setCropKeepingSize): the crop saved (as its box, even the centred one) and the
  /// Transform set; a tilt alone keeps the Transform; Transform keyframes are left to place it.
  @Test func theCropScreensDoneKeepsTheSize() {
    func cut(_ piece: [String: Any]) -> TimelineCut {
      TimelineCut(edit: ["format": ["width": 1080, "height": 1080, "fps": 30], "pieces": [piece]], photos: [], sourceLength: ["c": 10])
    }
    let whole = CGRect(x: 0, y: 0, width: 1080, height: 1920), none = Framing.centred(whole.size, aspect: 1)
    var c = cut(["clip": "c", "in": 0.0, "out": 4.0, "crop": ["x": 0.0, "y": 0.0, "w": 1080.0, "h": 1920.0]])
    c.setCropKeepingSize(0, EditDocument.Rect(x: 0, y: 420, w: 1080, h: 1080), was: whole, none: none, output: CGSize(width: 1080, height: 1080))
    #expect(c.pieces[0].crop == EditDocument.Rect(x: 0, y: 420, w: 1080, h: 1080) && c.pieces[0].transform?.zoom == 0.563)
    // the crop screen's own "no crop" (its centred box) is saved as that box when the size is kept, so a later change of
    // Aspect ratio doesn't put the kept size on another box (no crop is the centred box of whatever shape the video has)
    var d = cut(["clip": "c", "in": 0.0, "out": 4.0, "crop": ["x": 0.0, "y": 0.0, "w": 1080.0, "h": 1920.0]])
    d.setCropKeepingSize(0, nil, was: whole, none: none, output: CGSize(width: 1080, height: 1080))
    #expect(d.pieces[0].crop == EditDocument.Rect(x: 0, y: 420, w: 1080, h: 1080) && d.pieces[0].transform?.zoom == 0.563)
    // reopened and ✓ with nothing changed (the screen hands its centred box back as no crop): the square kept stays, its
    // Transform too
    d.setCropKeepingSize(0, nil, was: CGRect(x: 0, y: 420, width: 1080, height: 1080), none: none, output: CGSize(width: 1080, height: 1080))
    #expect(d.pieces[0].crop == EditDocument.Rect(x: 0, y: 420, w: 1080, h: 1080) && d.pieces[0].transform?.zoom == 0.563, "\(String(describing: d.pieces[0].crop))")
    // under an Auto reframe (an old hand crop kept beneath it), ✓ with the shown box unchanged keeps the box that was shown,
    // not the hidden one
    var r = cut(["clip": "c", "in": 0.0, "out": 4.0, "crop": ["x": 0.0, "y": 0.0, "w": 600.0, "h": 600.0]])
    r.setCropKeepingSize(0, nil, was: CGRect(x: 0.4, y: 420.2, width: 1080, height: 1080), none: none, output: CGSize(width: 1080, height: 1080))
    #expect(r.pieces[0].crop == EditDocument.Rect(x: 0, y: 420, w: 1080, h: 1080), "\(String(describing: r.pieces[0].crop))")
    // nothing changed: no crop stays no crop
    var n = cut(["clip": "c", "in": 0.0, "out": 4.0])
    n.setCropKeepingSize(0, nil, was: nil, none: none, output: CGSize(width: 1080, height: 1080))
    #expect(n.pieces[0].crop == nil && n.pieces[0].transform == nil)
    // a tilt alone: the Transform as it was
    var e = cut(["clip": "c", "in": 0.0, "out": 4.0, "crop": ["x": 0.0, "y": 420.0, "w": 1080.0, "h": 1080.0], "transform": ["zoom": 0.8]])
    e.setCropKeepingSize(0, EditDocument.Rect(x: 0, y: 420, w: 1080, h: 1080), tilt: 5, was: CGRect(x: 0, y: 420, width: 1080, height: 1080), none: none, output: CGSize(width: 1080, height: 1080))
    #expect(e.pieces[0].transform?.zoom == 0.8 && e.pieces[0].tilt == 5)
    // Transform keyframes place it themselves
    var k = cut(["clip": "c", "in": 0.0, "out": 4.0, "crop": ["x": 0.0, "y": 0.0, "w": 1080.0, "h": 1920.0], "keyframes": [["t": 0.0, "zoom": 1.2], ["t": 2.0, "zoom": 1.0]]])
    k.setCropKeepingSize(0, EditDocument.Rect(x: 0, y: 420, w: 1080, h: 1080), was: whole, none: none, output: CGSize(width: 1080, height: 1080))
    #expect(k.pieces[0].transform == nil)
  }

  /// Drawn: the square of the whole clip at its kept size sits in the middle of the square frame with the background
  /// round it, in a frame and in the saved file.
  @Test func theRendererDrawsTheKeptSize() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("va-kept-\(UUID().uuidString).mov")
    defer { try? FileManager.default.removeItem(at: url) }
    try await writeTwoTone(url)                                             // left half white, right half dark
    let json = """
    {"format": {"width": 180, "height": 180, "fps": 30}, "pieces": [{"clip": "c", "in": 0, "out": 1, "crop": {"x": 0, "y": 70, "w": 180, "h": 180}, "transform": {"zoom": 0.5625}}]}
    """
    let doc = try JSONDecoder().decode(EditDocument.self, from: Data(json.utf8))
    let frame = try await Renderer(doc, media: ["c": url]).frame(at: 0.5, scale: 1)
    // the square spans x and y 39.4…140.6: background outside it, the white half and the dark half inside
    #expect(grey(frame, 20, 90) < 16 && grey(frame, 160, 90) < 16 && grey(frame, 90, 20) < 16 && grey(frame, 90, 160) < 16, "not round it")
    #expect(grey(frame, 60, 90) > 200 && grey(frame, 120, 90) < 60, "the square isn't in the middle at its size")
  }
}

/// The grey level at (x, y), y from the top.
private func grey(_ image: CGImage, _ x: Int, _ y: Int) -> Double {
  var px: [UInt8] = [0, 0, 0, 0]
  let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  ctx.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
  return (Double(px[0]) + Double(px[1]) + Double(px[2])) / 3
}

/// A 1-second 180×320 clip: the left half white, the right half dark. Picture only.
private func writeTwoTone(_ url: URL) async throws {
  let w = 180, h = 320, fps = 30
  let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
  let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h])
  let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vIn, sourcePixelBufferAttributes: [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
  vIn.expectsMediaDataInRealTime = false
  writer.add(vIn)
  guard writer.startWriting() else { throw writer.error ?? RenderError("writer failed") }
  writer.startSession(atSourceTime: .zero)
  for f in 0..<fps {
    while !vIn.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
    var pb: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
    CVPixelBufferLockBaseAddress(pb!, [])
    let row = CVPixelBufferGetBytesPerRow(pb!), base = CVPixelBufferGetBaseAddress(pb!)!.assumingMemoryBound(to: UInt8.self)
    for y in 0..<h { for x in 0..<w { let v: UInt8 = x < w / 2 ? 250 : 20; for c in 0..<3 { base[y * row + x * 4 + c] = v }; base[y * row + x * 4 + 3] = 255 } }
    CVPixelBufferUnlockBaseAddress(pb!, [])
    guard adaptor.append(pb!, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps))) else {
      throw writer.error ?? RenderError("video append failed")
    }
  }
  vIn.markAsFinished()
  await writer.finishWriting()                      // awaited: a blocked shared thread can stall the whole run
  if writer.status != .completed { throw writer.error ?? RenderError("writer didn't finish") }
}
