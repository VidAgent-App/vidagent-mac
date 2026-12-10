// Chroma key: the colour goes, the rest stays, its sliders do what they say.
import Testing
import Foundation
import CoreImage
import CoreGraphics
@testable import VideoAgentCore

@Suite(.media) struct ChromaKeyTests {
  /// One colour, the filter run over it, read back premultiplied: [r, g, b, a].
  private func keyed(_ c: EditDocument.Chroma, on color: CIColor) throws -> [Double] {
    let img = ChromaKey.applied(CIImage(color: color).cropped(to: CGRect(x: 0, y: 0, width: 4, height: 4)), c)
    var px = [UInt8](repeating: 0, count: 4)
    PictureColor.context.render(img, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 1, y: 1, width: 1, height: 1), format: .RGBA8,
                                colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
    return px.map { Double($0) / 255 }
  }

  private let green = CIColor(red: 0, green: 1, blue: 0), red = CIColor(red: 1, green: 0, blue: 0)

  @Test func thePickedColourGoesAndOthersStay() throws {
    let c = EditDocument.Chroma(color: "#00ff00")
    #expect(try keyed(c, on: green)[3] < 0.05, "the colour is taken out")
    #expect(try keyed(c, on: red)[3] > 0.95, "a different colour stays")
  }

  @Test func moreIntensityTakesMoreColoursWithIt() throws {
    let near = CIColor(red: 0.2, green: 0.8, blue: 0.2)
    var c = EditDocument.Chroma(color: "#00ff00", intensity: 0.05)
    #expect(try keyed(c, on: near)[3] > 0.9, "little intensity: only the colour itself")
    c.intensity = 0.9
    #expect(try keyed(c, on: near)[3] < 0.1, "a lot: what's near it goes too")
  }

  @Test func aShadowOnTheColourStaysAsAVeil() throws {
    let shade = CIColor(red: 0, green: 0.3, blue: 0)
    var c = EditDocument.Chroma(color: "#00ff00", intensity: 0.6)
    #expect(try keyed(c, on: shade)[3] < 0.05, "with no Shadow it's taken out")
    c.shadow = 1
    #expect(try keyed(c, on: shade)[3] > 0.3, "with Shadow, a dark veil")
  }

  @Test func aKeyedPhotoStaysOutOfTheClipWideCache() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("chroma-cache-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("a.png")
    let c = try #require(CGContext(data: nil, width: 160, height: 90, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    c.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 160, height: 90))    // exactly the key's red
    try Frames.writePNG(#require(c.makeImage()), to: file)
    // the same photo twice under a clip-wide treatment: the first piece keys its red out, the second doesn't
    let doc = try JSONDecoder().decode(EditDocument.self, from: Data(##"{"format":{"width":160,"height":90,"fps":20},"clipBackgrounds":{"a":{"background":"#0000ff"}},"pieces":[{"clip":"a","in":0,"out":1,"pushIn":0,"chroma":{"color":"#ff0000","intensity":0.2}},{"clip":"a","in":1,"out":2,"pushIn":0}]}"##.utf8))
    let r = Renderer(doc, media: ["a": file])
    r.clipBackgroundMask = { CIImage(color: .white).cropped(to: $0.extent) }
    func red(_ t: Double) async throws -> Int {
      let f = try await r.frame(at: t, scale: 1)
      var px = [UInt8](repeating: 0, count: 4)
      PictureColor.context.render(CIImage(cgImage: f), toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 80, y: 45, width: 1, height: 1), format: .RGBA8, colorSpace: PictureColor.delivery)
      return Int(px[0])
    }
    let keyed = try await red(0.5), plain = try await red(1.5)
    #expect(keyed < 80, "the keyed piece has no red left: \(keyed)")
    #expect(plain > 200, "the other piece keeps its red, not the first's keyed picture: \(plain)")
  }

  @Test func aSpeakersChromaOverBRollIsInItsChunk() throws {
    func edit(_ extra: String) -> String {
      #"{"format":{"fps":20},"pieces":[{"clip":"v","in":0,"out":2\#(extra)}],"broll":[{"clip":"w","srcIn":0,"from":0,"to":2}],"frames":[{"from":0,"to":2,"overBroll":true,"box":{"x":0,"y":0,"w":100,"h":100}}]}"#
    }
    func key(_ json: String) throws -> String { let d = try JSONDecoder().decode(EditDocument.self, from: Data(json.utf8)); return ChunkedRender.descriptor(d, renderer: Renderer(d, media: [:]), frame: 10, graphicsKey: "") }
    #expect(try key(edit("")) != key(edit(##","chroma":{"color":"#00ff00","intensity":0.2}"##)))
  }

  @Test func aPhotoPieceKeepsChromaInItsChunk() throws {
    func doc(_ extra: String) throws -> EditDocument { try JSONDecoder().decode(EditDocument.self, from: Data(#"{"format":{"fps":20},"pieces":[{"clip":"a","in":0,"out":2\#(extra)}]}"#.utf8)) }
    let media = ["a": URL(fileURLWithPath: "/tmp/a.png")]
    func key(_ d: EditDocument) -> String { let r = d.resolvingPhotos(media); return ChunkedRender.descriptor(r, renderer: Renderer(d, media: media), frame: 10, graphicsKey: "") }
    #expect(key(try doc("")) != key(try doc(##","chroma":{"color":"#00ff00","intensity":0.2}"##)))
  }
}
