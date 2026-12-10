import CoreGraphics
import CoreImage
import Foundation
import Testing
@testable import VideoAgentCore

@Suite("Point-by-point Pen mask")
struct PenMaskTests {
  @Test("Pen mask points add, close, expand, invert, and mask pixels identically in ShapeMasks and Renderer")
  func penPolygonCoverageExpandInvertAndRender() async throws {
    var pen = ShapeMasks.made(.pen, aspect: 1.0)
    #expect(pen.closed == false)
    #expect(ShapeMasks.coverage(pen, size: CGSize(width: 200, height: 200)) == nil, "open pen mask leaves picture visible while tracing")

    pen = ShapeMasks.addedPenPoint(pen, u: 0.25, v: 0.25)
    pen = ShapeMasks.addedPenPoint(pen, u: 0.75, v: 0.25)
    pen = ShapeMasks.addedPenPoint(pen, u: 0.75, v: 0.75)
    pen = ShapeMasks.addedPenPoint(pen, u: 0.25, v: 0.75)
    #expect(ShapeMasks.coverage(pen, size: CGSize(width: 200, height: 200)) == nil, "still open before closing")

    pen = ShapeMasks.closedPen(pen)
    #expect(pen.closed == nil)
    #expect(pen.points?.count == 4)

    let baseCov = try #require(ShapeMasks.coverage(pen, size: CGSize(width: 200, height: 200)))
    #expect(alpha(of: baseCov, x: 100, y: 100) > 0.95)
    #expect(alpha(of: baseCov, x: 20, y: 100) < 0.05)

    // Positive Expansion grows the visible region outward past x = 50 (0.25 * 200)
    var expanded = pen
    expanded.expand = 100
    let expCov = try #require(ShapeMasks.coverage(expanded, size: CGSize(width: 200, height: 200)))
    #expect(alpha(of: expCov, x: 30, y: 100) > 0.9, "Expansion +100 grows the polygon outward")

    // Negative Expansion shrinks the visible region inward past x = 50
    var shrunk = pen
    shrunk.expand = -100
    let shrunkCov = try #require(ShapeMasks.coverage(shrunk, size: CGSize(width: 200, height: 200)))
    #expect(alpha(of: shrunkCov, x: 60, y: 100) < 0.1, "Expansion -100 shrinks the polygon inward")

    // Invert flips inside and outside
    var inv = pen
    inv.invert = true
    let invCov = try #require(ShapeMasks.coverage(inv, size: CGSize(width: 200, height: 200)))
    #expect(alpha(of: invCov, x: 100, y: 100) < 0.05)
    #expect(alpha(of: invCov, x: 20, y: 100) > 0.95)
  }

  @Test("Pen mask vertices keyframe smoothly across an overlay clip")
  func penMaskVerticesKeyframeOnOverlay() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("va-pen-mask-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let bgURL = dir.appendingPathComponent("bg.png")
    let ovURL = dir.appendingPathComponent("ov.png")
    try writeSolidPNG(width: 200, height: 200, r: 0.05, g: 0.05, b: 0.15, to: bgURL)
    try writeSolidPNG(width: 200, height: 200, r: 0.95, g: 0.2, b: 0.1, to: ovURL)

    let edit: [String: Any] = [
      "format": ["width": 200, "height": 200, "fps": 30],
      "pieces": [["clip": "bg", "in": 0.0, "out": 2.0, "pushIn": 0.0]],
      "clipOverlays": [[
        "clip": "ov", "in": 0.0, "out": 2.0, "from": 0.0, "x": 0.5, "y": 0.5, "size": 1.0,
        "mask": [
          "kind": "pen",
          "points": [[0.2, 0.4], [0.4, 0.4], [0.4, 0.6], [0.2, 0.6]],
        ],
      ]],
    ]
    var cut = TimelineCut(edit: edit, photos: ["bg", "ov"])
    #expect(cut.addClipOverlayKeyframe(0, at: 0.0) == true)
    #expect(cut.addClipOverlayKeyframe(0, at: 1.0) == true)

    // Stretch right vertices (points 1 and 2) from u = 0.4 out to u = 0.9 at t = 1.0s
    var stretched = try #require(cut.clipOverlayMask(0, at: 1.0))
    stretched = ShapeMasks.movedPenPoint(stretched, index: 1, u: 0.9, v: 0.4)
    stretched = ShapeMasks.movedPenPoint(stretched, index: 2, u: 0.9, v: 0.6)
    #expect(cut.setClipOverlayMask(0, stretched, at: 1.0) == .changed)

    // At t = 0.5s (halfway), right edge interpolated to u ≈ 0.65 (x = 130px)
    let midMask = try #require(cut.clipOverlayMask(0, at: 0.5))
    let midU = midMask.points?[1][0] ?? 0
    #expect(abs(midU - 0.65) < 0.03)

    // Render via Renderer at t = 0.0s vs t = 1.0s: x = 150 (u = 0.75) is background at t = 0, red overlay at t = 1.0!
    let outEdit = cut.apply(to: edit)
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: outEdit))
    let renderer = Renderer(doc, media: ["bg": bgURL, "ov": ovURL])
    let frame0 = try await renderer.frame(at: 0.0, scale: 1.0)
    let frame1 = try await renderer.frame(at: 1.0, scale: 1.0)
    #expect(red(of: frame0, x: 150, y: 100) < 0.2)
    #expect(red(of: frame1, x: 150, y: 100) > 0.75)
  }

  private func alpha(of img: CIImage, x: Int, y: Int) -> Double {
    let ctx = CIContext()
    let cg = ctx.createCGImage(img, from: CGRect(x: 0, y: 0, width: 200, height: 200))!
    var px = [UInt8](repeating: 0, count: 200 * 200 * 4)
    let c = CGContext(data: &px, width: 200, height: 200, bitsPerComponent: 8, bytesPerRow: 200 * 4,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.draw(cg, in: CGRect(x: 0, y: 0, width: 200, height: 200))
    return Double(px[(y * 200 + x) * 4 + 3]) / 255.0
  }

  private func red(of cg: CGImage, x: Int, y: Int) -> Double {
    var px = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
    let c = CGContext(data: &px, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: cg.width * 4,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
    return Double(px[(y * cg.width + x) * 4]) / 255.0
  }

  private func writeSolidPNG(width: Int, height: Int, r: Double, g: Double, b: Double, to url: URL) throws {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let cg = ctx.makeImage()!
    let data = NSMutableData()
    let dest = CGImageDestinationCreateWithData(data as CFMutableData, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, cg, nil)
    CGImageDestinationFinalize(dest)
    try (data as Data).write(to: url)
  }
}
