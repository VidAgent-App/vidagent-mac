import CoreGraphics
import CoreImage
import Foundation
import Testing
@testable import VideoAgentCore

@Suite("Auto captions in Arrange layers")
struct CaptionsLayerOrderTests {
  @Test("Auto captions sit in front by default, move behind an overlay in Arrange layers, and clear layer when returned to front")
  func arrangeCaptionsBehindOverlayAndBack() throws {
    let edit: [String: Any] = [
      "format": ["width": 1080, "height": 1920, "fps": 30],
      "pieces": [["clip": "A", "in": 0.0, "out": 4.0]],
      "clipOverlays": [["clip": "B", "in": 0.0, "out": 4.0, "from": 0.0, "x": 0.5, "y": 0.5, "size": 0.6]],
      "captions": ["style": "hype"],
    ]
    var cut = TimelineCut(edit: edit, photos: ["A", "B"])
    #expect(cut.drawnOrder == [.clipOverlay(0), .captions])
    #expect(cut.layersShowing(at: 1.0) == [.drawn(.captions), .drawn(.clipOverlay(0))])
    #expect(cut.captionEdits.layer == nil)

    // Send Auto captions to the back (behind the cut-out overlay)
    cut.arrangeLayer(.drawn(.captions), front: false, at: 1.0)
    #expect(cut.drawnOrder == [.captions, .clipOverlay(0)])
    #expect(cut.layersShowing(at: 1.0) == [.drawn(.clipOverlay(0)), .drawn(.captions)])
    #expect(cut.captionEdits.layer == 0)
    #expect(cut.clipOverlays[0].layer == 1)

    // Round-trip through edit JSON + EditDocument
    let out = cut.apply(to: edit)
    let data = try JSONSerialization.data(withJSONObject: out)
    let doc = try JSONDecoder().decode(EditDocument.self, from: data)
    #expect(doc.captions?.layer == 0)
    #expect(doc.layered == true)
    #expect(doc.drawnOrder() == [.captions, .clipOverlay(0)])

    // Reordering a text behind an overlay while captions stay in front leaves captions.layer nil
    var cutWithText = TimelineCut(edit: [
      "format": ["width": 1080, "height": 1920, "fps": 30],
      "pieces": [["clip": "A", "in": 0.0, "out": 4.0]],
      "clipOverlays": [["clip": "B", "in": 0.0, "out": 4.0, "from": 0.0, "x": 0.5, "y": 0.5, "size": 0.6]],
      "texts": [["lines": ["Title"], "size": 60, "top": 200, "from": 0.0, "to": 4.0]],
      "captions": ["style": "hype"],
    ], photos: ["A", "B"])
    cutWithText.arrangeLayer(.drawn(.text(0)), front: false, at: 1.0)
    #expect(cutWithText.drawnOrder == [.text(0), .clipOverlay(0), .captions])
    #expect(cutWithText.captionEdits.layer == nil)

    // Bringing Auto captions back to the front clears all layer numbers back to nil
    cut.arrangeLayer(.drawn(.captions), front: true, at: 1.0)
    #expect(cut.drawnOrder == [.clipOverlay(0), .captions])
    #expect(cut.captionEdits.layer == nil)
    #expect(cut.clipOverlays[0].layer == nil)
  }

  @Test("Renderer composites an overlay cut-out in front of auto captions when captions.layer is behind the overlay")
  func rendererDrawsOverlayInFrontOfLayeredCaptions() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("va-cap-layers-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    // Dark blue background photo (A) + centered green vertical pillar cut-out photo (B, transparent sides)
    let bgURL = dir.appendingPathComponent("bg.png")
    let fgURL = dir.appendingPathComponent("fg.png")
    try writePNG(width: 200, height: 200, to: bgURL) { ctx in
      ctx.setFillColor(CGColor(srgbRed: 0.05, green: 0.08, blue: 0.25, alpha: 1))
      ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
    }
    try writePNG(width: 200, height: 200, to: fgURL) { ctx in
      ctx.clear(CGRect(x: 0, y: 0, width: 200, height: 200))
      ctx.setFillColor(CGColor(srgbRed: 0.0, green: 0.9, blue: 0.15, alpha: 1))
      ctx.fill(CGRect(x: 75, y: 20, width: 50, height: 160))
    }

    let edit: [String: Any] = [
      "format": ["width": 200, "height": 200, "fps": 30],
      "pieces": [["clip": "A", "in": 0.0, "out": 2.0, "pushIn": 0.0]],
      "clipOverlays": [["clip": "B", "in": 0.0, "out": 2.0, "from": 0.0, "x": 0.5, "y": 0.5, "size": 1.0, "layer": 1]],
      "captions": ["style": "hype", "layer": 0],
    ]
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: edit))
    let r = Renderer(doc, media: ["A": bgURL, "B": fgURL])

    // Bright red horizontal caption banner across y = 80..<120 (CI bottom-up coordinates: y = 80..<120 is middle band)
    let capURL = dir.appendingPathComponent("cap.png")
    try writePNG(width: 200, height: 200, to: capURL) { ctx in
      ctx.clear(CGRect(x: 0, y: 0, width: 200, height: 200))
      ctx.setFillColor(CGColor(srgbRed: 0.95, green: 0.1, blue: 0.1, alpha: 1))
      ctx.fill(CGRect(x: 20, y: 80, width: 160, height: 40))
    }
    let capImg = CIImage(contentsOf: capURL)!
    r.captionsOverlay = { _ in capImg }

    let cg = try await r.frame(at: 0.5, scale: 1.0)
    let center = sampleRGB(cg, x: 100, y: 100)  // Inside green overlay pillar: overlay covers red caption!
    let side = sampleRGB(cg, x: 40, y: 100)     // Left of green pillar: red caption banner shows over dark blue!

    #expect(center.g > 0.65 && center.r < 0.25)
    #expect(side.r > 0.65 && side.g < 0.25)
  }

  @Test("LayerOrder.merged preserves each item's own layer when lower-layer text comes after higher-layer texts")
  func lowerLayerTextAfterHigherLayerTextsStaysBehindCutout() {
    // Repro 3-layer-text-in-front.json: 12 texts at layers 4..6 followed by NEW SMILE at index 12 with layer 1,
    // plus flash overlay at index 0 (layer 3) and person cut-out overlay at index 1 (layer 2).
    let texts: [Int?] = [4, 4, 4, 4, 4, 4, 4, 5, 5, 5, 6, 6, 1]
    let overlays: [Int?] = [3, 2]
    let order = LayerOrder.merged(overlays: overlays, texts: texts, stickers: [])

    guard let newSmilePos = order.firstIndex(of: .text(12)),
          let cutoutPos = order.firstIndex(of: .clipOverlay(1)),
          let flashPos = order.firstIndex(of: .clipOverlay(0)),
          let firstUpperTextPos = order.firstIndex(of: .text(0)) else {
      Issue.record("Missing expected items in drawn order: \(order)")
      return
    }
    #expect(newSmilePos < cutoutPos)
    #expect(cutoutPos < flashPos)
    #expect(flashPos < firstUpperTextPos)
  }

  @Test("VARenderCLI font resolver loads families from font-library.json catalogs")
  func vaRenderFontResolverReadsFontLibraryManifest() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("va-font-lib-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    try Data("stub".utf8).write(to: dir.appendingPathComponent("BodoniModa.woff2"))
    try Data("stub".utf8).write(to: dir.appendingPathComponent("AbrilFatface-400.woff2"))
    let manifest = """
    {"families":[
      {"family":"Bodoni Moda","faces":[{"file":"BodoniModa.woff2","weight":"400 900","style":"normal"}]},
      {"family":"Abril Fatface","faces":[{"file":"AbrilFatface-400.woff2","weight":"400","style":"normal"}]}
    ]}
    """
    try manifest.write(to: dir.appendingPathComponent("font-library.json"), atomically: true, encoding: .utf8)

    let resolver = VARenderCLI.makeFontResolver(explicitDir: dir.path, searchRoots: [])
    let bodoni = resolver("Bodoni Moda")
    #expect(bodoni?.files.first?.lastPathComponent == "BodoniModa.woff2")
    #expect(bodoni?.weight == 700)

    let abril = resolver("Abril Fatface")
    #expect(abril?.files.first?.lastPathComponent == "AbrilFatface-400.woff2")
    #expect(abril?.weight == nil)
  }

  private func writePNG(width: Int, height: Int, to url: URL, draw: (CGContext) -> Void) throws {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(
      data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    draw(ctx)
    let cg = ctx.makeImage()!
    let data = NSMutableData()
    let dest = CGImageDestinationCreateWithData(data as CFMutableData, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, cg, nil)
    CGImageDestinationFinalize(dest)
    try (data as Data).write(to: url)
  }

  private func sampleRGB(_ cg: CGImage, x: Int, y: Int) -> (r: Double, g: Double, b: Double) {
    var px = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(
      data: &px, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: cg.width * 4,
      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
    let idx = (y * cg.width + x) * 4
    return (Double(px[idx]) / 255.0, Double(px[idx + 1]) / 255.0, Double(px[idx + 2]) / 255.0)
  }
}
