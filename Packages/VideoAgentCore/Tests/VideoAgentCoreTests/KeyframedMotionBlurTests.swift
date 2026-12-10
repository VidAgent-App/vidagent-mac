// Keyframed transform Motion blur and directional still/cut-out streak:
// 1. Keyframed x, y, zoom/size and rotate movement smears main-track clips, photos and overlays across the shutter
//    window.
// 2. Directional `angle` streaks stills and cut-outs in a chosen direction with `blur`, `blend`, `direction` and `times`.
import Testing
import Foundation
import CoreImage
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import VideoAgentCore

@Suite(.media) struct KeyframedMotionBlurTests {
  typealias MB = EditDocument.MotionBlur

  static func writeBarPhoto(_ url: URL, w: Int = 180, h: Int = 320, transparentGround: Bool = false) throws {
    var px = [UInt8](repeating: 0, count: w * h * 4)
    let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    if !transparentGround {
      ctx.setFillColor(CGColor(srgbRed: 0.2, green: 0.2, blue: 0.2, alpha: 1))
      ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    }
    ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
    ctx.fill(CGRect(x: w / 2 - 6, y: 40, width: 12, height: h - 80))
    let cg = ctx.makeImage()!
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, cg, nil)
    #expect(CGImageDestinationFinalize(dest))
  }

  static func greenRow(_ cg: CGImage, y: Int) -> [Double] {
    let w = cg.width, h = cg.height
    var px = [UInt8](repeating: 0, count: w * h * 4)
    let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
    return (0..<w).map { Double(px[(y * w + $0) * 4 + 1]) }
  }

  static func steepness(_ row: [Double]) -> Double {
    (1..<row.count).reduce(0.0) { s, x in let d = row[x] - row[x - 1]; return s + d * d }
  }

  @Test func tidyWrapsAngleAndPreservesZeroDegrees() {
    #expect(MotionBlurs.tidy(MB(blur: 60, angle: 0)) == MB(blur: 60, angle: 0))
    #expect(MotionBlurs.tidy(MB(blur: 60, angle: 270)) == MB(blur: 60, angle: -90))
    #expect(MotionBlurs.tidy(MB(blur: 60, angle: -180)) == MB(blur: 60, angle: 180))
    #expect(MotionBlurs.tidy(MB(blur: 60)) == MB(blur: 60))
    #expect(MotionBlurs.hasDirectional(MB(blur: 60, angle: 0)))
    #expect(!MotionBlurs.hasDirectional(MB(blur: 60)))
    #expect(!MotionBlurs.hasDirectional(MB(blur: 0, angle: 0)))
  }

  @Test func directionalStreakSmearsPhotoAndHonorsDirection() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("va-kmb-dir-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let photo = dir.appendingPathComponent("bar.png")
    try Self.writeBarPhoto(photo)
    let media = ["p": photo]

    func renderMid(_ mb: [String: Any]?) async throws -> [Double] {
      var piece: [String: Any] = ["clip": "p", "in": 0.0, "out": 1.0, "pushIn": 0.0]
      if let mb { piece["motionBlur"] = mb }
      let raw = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: [
        "format": ["width": 180, "height": 320, "fps": 30], "pieces": [piece]
      ]))
      let doc = try raw.resolvingPhotos(media)
      let cg = try await Renderer(doc, media: media).frame(at: 0.5, scale: 1)
      return Self.greenRow(cg, y: 160)
    }

    let sharp = try await renderMid(nil)
    let both = try await renderMid(["blur": 100, "angle": 0])
    let fwd = try await renderMid(["blur": 100, "angle": 0, "direction": "forward"])
    let bwd = try await renderMid(["blur": 100, "angle": 0, "direction": "backward"])

    #expect(Self.steepness(both) < Self.steepness(sharp) * 0.4, "horizontal directional streak softens vertical bar edges")
    func centre(_ row: [Double]) -> Double {
      var w = 0.0, m = 0.0
      for (x, v) in row.enumerated() { let lift = max(0, v - 60); w += lift; m += lift * Double(x) }
      return m / max(1, w)
    }
    #expect(centre(fwd) - centre(sharp) > 2.0, "Forward at 0° streaks right (\(centre(fwd)) vs \(centre(sharp)))")
    #expect(centre(bwd) - centre(sharp) < -2.0, "Backward at 0° trails left (\(centre(bwd)) vs \(centre(sharp)))")
  }

  @Test func keyframedPhotoAndOverlaySmearAlongMovement() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("va-kmb-ov-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let bg = dir.appendingPathComponent("bg.png"), cutout = dir.appendingPathComponent("cut.png")
    try ClipOverlayRenderTests.writePhoto(bg, r: 0.1, g: 0.1, b: 0.15)
    try Self.writeBarPhoto(cutout, transparentGround: true)
    let media = ["bg": bg, "cut": cutout]

    func overlayRow(_ blurred: Bool) async throws -> [Double] {
      var ov: [String: Any] = [
        "clip": "cut", "in": 0.0, "out": 1.0, "from": 0.0, "x": 0.5, "y": 0.5, "size": 0.8,
        "keyframes": [["t": 0.0, "x": 0.1], ["t": 1.0, "x": 0.9]]
      ]
      if blurred { ov["motionBlur"] = ["blur": 100, "blend": 80, "times": 4] }
      let raw = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: [
        "format": ["width": 180, "height": 320, "fps": 30],
        "pieces": [["clip": "bg", "in": 0.0, "out": 1.0, "pushIn": 0.0]],
        "clipOverlays": [ov]
      ]))
      let doc = try raw.resolvingPhotos(media)
      let cg = try await Renderer(doc, media: media).frame(at: 0.5, scale: 1)
      return Self.greenRow(cg, y: 160)
    }

    let sharp = try await overlayRow(false)
    let smeared = try await overlayRow(true)
    #expect(Self.steepness(smeared) < Self.steepness(sharp) * 0.4,
            "keyframed overlay smears as it flies across the frame (\(Self.steepness(smeared)) vs \(Self.steepness(sharp)))")
  }
}
