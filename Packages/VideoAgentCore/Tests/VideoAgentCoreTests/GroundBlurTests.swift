// Background's four blurs and its Apply to all: a piece's `ground.blur` (1 to 4, nil the one blur there was, 3) is drawn
// in a single frame and reaches the saved video's chunk key; Apply to all gives every clip on the main track the same
// Background.
import Testing
import Foundation
import CoreGraphics
import CoreImage
import ImageIO
import UniformTypeIdentifiers
@testable import VideoAgentCore

@Suite(.serialized, .media) struct GroundBlurTests {
  private func document(_ json: String) throws -> EditDocument { try JSONDecoder().decode(EditDocument.self, from: Data(json.utf8)) }

  /// A 4:3 photo, red with blue from halfway across: covering the 9:16 frame behind it, red meets blue in the bar's middle.
  private func photo(_ root: URL) throws -> URL {
    let size = CGSize(width: 120, height: 90)
    let c = try #require(CGContext(data: nil, width: 120, height: 90, bitsPerComponent: 8, bytesPerRow: 0,
                                   space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    c.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1)); c.fill(CGRect(origin: .zero, size: size))
    c.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1)); c.fill(CGRect(x: 60, y: 0, width: 60, height: 90))
    let url = root.appendingPathComponent("a.png")
    let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(dest, try #require(c.makeImage()), nil)
    #expect(CGImageDestinationFinalize(dest))
    return url
  }

  private func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> [Int] {
    var rgba = [UInt8](repeating: 0, count: 4)
    PictureColor.context.render(CIImage(cgImage: image), toBitmap: &rgba, rowBytes: 4,
      bounds: CGRect(x: x, y: image.height - 1 - y, width: 1, height: 1), format: .RGBA8, colorSpace: PictureColor.delivery)
    return [Int(rgba[0]), Int(rgba[1]), Int(rgba[2])]
  }

  /// A 9:16 frame with the 4:3 photo whole across it: bars above and below, where the Background shows.
  private func edit(_ ground: String) -> String {
    #"{"format":{"width":90,"height":160,"fps":20},"pieces":[{"clip":"a","in":0,"out":2,"pushIn":0,"ground":\#(ground)}]}"#
  }

  @Test func theFourStrengthsRiseAndTheOldBlurIsThree() {
    let s = (1...4).map { Renderer.groundBlurSigma($0) }
    #expect(s == s.sorted() && Set(s).count == 4, "\(s)")
    #expect(Renderer.groundBlurSigma(nil) == Renderer.groundBlurSigma(3), "a blur saved before them looks as it did")
  }

  @Test func aStrongerBlurMixesMoreOfThePhotoIntoTheBar() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("ground-blur-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let media = ["a": try photo(root)]
    func frame(_ ground: String) async throws -> CGImage { try await Renderer(try document(edit(ground)), media: media).frame(at: 1, scale: 1) }
    // the top bar, just on the red side of where red meets blue (x 45 of 90)
    let light = pixel(try await frame(#"{"background":"blur","blur":1}"#), 38, 10)
    let heavy = pixel(try await frame(#"{"background":"blur","blur":4}"#), 38, 10)
    #expect(light[0] > heavy[0] + 15, "the light blur keeps the red strip, the heavy one mixes in the blue: \(light) \(heavy)")
    let old = pixel(try await frame(#"{"background":"blur"}"#), 38, 10), three = pixel(try await frame(#"{"background":"blur","blur":3}"#), 38, 10)
    #expect(old == three, "\(old) \(three)")
  }

  @Test func theStrengthIsInTheChunkKey() throws {
    func key(_ ground: String) throws -> String {
      let media = ["a": URL(fileURLWithPath: "/tmp/a.png")]
      let doc = try document(edit(ground)).resolvingPhotos(media)
      return ChunkedRender.descriptor(doc, renderer: Renderer(doc, media: media), frame: 10, graphicsKey: "")
    }
    #expect(try key(#"{"background":"blur","blur":1}"#) != key(#"{"background":"blur","blur":4}"#), "a new strength must not reuse an old chunk")
  }

  @Test func applyToAllGivesEveryClipTheSameBackground() {
    var cut = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 2.0], ["clip": "B", "in": 0.0, "out": 2.0],
                                            ["clip": "C", "in": 0.0, "out": 2.0, "ground": ["background": "#ff0000"]]]],
                          sourceLength: ["A": 10, "B": 10, "C": 10])
    cut.setGround(1, EditDocument.ClipBackground(background: "blur", blur: 2))
    cut.applyGroundToAll(from: 1)
    #expect(cut.pieces.map(\.ground) == Array(repeating: EditDocument.ClipBackground(background: "blur", blur: 2), count: 3))
    cut.setGround(0, nil)
    cut.applyGroundToAll(from: 0)
    #expect(cut.pieces.allSatisfy { $0.ground == nil }, "None, applied to all, takes every Background off")
  }
}
