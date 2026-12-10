// Single Line captions in the saved video: their words come as a layer of their own, drawn white (va-caption-one.js),
// and the renderer lays it on last with a difference blend (Renderer.overlayDifference), so each word shows the picture
// behind it in inverted colours, on the values the file stores.
import Testing
import Foundation
import CoreImage
@testable import VideoAgentCore

@Suite(.media) struct SingleLineRenderTests {
  static let frame = CGRect(x: 0, y: 0, width: 180, height: 320)
  /// A block of `colour` at `alpha` over rows 100…140 and columns 40…140 (Core Image's y runs up), clear elsewhere.
  static func block(_ colour: CIColor, alpha: Double = 1) -> CIImage {
    CIImage(color: CIColor(red: colour.red, green: colour.green, blue: colour.blue, alpha: alpha))
      .cropped(to: CGRect(x: 40, y: 320 - 140, width: 100, height: 40))
      .composited(over: CIImage(color: .clear).cropped(to: frame))
  }

  @Test func aWhiteWordShowsThePictureBehindItInvertedAndNothingElseChanges() async throws {
    let root = try FadeRenderTests.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let media = try FadeRenderTests.media(root)
    func shot(_ main: String, front: CIImage? = nil, difference: CIImage?) async throws -> CGImage {
      let r = Renderer(try FadeRenderTests.doc(main: main), media: media)
      if let front { r.overlay = { _ in front } }
      if let difference { r.overlayDifference = { _ in difference } }
      return try await r.frame(at: 1, scale: 1)
    }
    let px = FadeRenderTests.px
    for ground in ["grey", "black", "white"] {
      let plain = try await shot(ground, difference: nil)
      let under = px(plain, 90, 120)[0]
      let word = try await shot(ground, difference: Self.block(.white))
      #expect(abs(px(word, 90, 120)[0] - (255 - under)) <= 3, "\(ground): white over \(under) shows \(px(word, 90, 120)[0]), 255 − it")
      #expect(px(word, 90, 60) == px(plain, 90, 60) && px(word, 10, 120) == px(plain, 10, 120), "\(ground): nothing else changes")
      // half see-through (a word's soft edge): half of each
      let soft = try await shot(ground, difference: Self.block(.white, alpha: 0.5))
      let half = (under + (255 - under)) / 2
      #expect(abs(px(soft, 90, 120)[0] - half) <= 6, "\(ground): a half-see-through word over \(under): \(px(soft, 90, 120)[0]), about \(half)")
    }
    // laid on last: over the other graphics too (a red block there comes out its opposite, cyan)
    let red = try await shot("black", front: Self.block(.red), difference: Self.block(.white))
    let c = px(red, 90, 120)
    #expect(c[0] < 10 && c[1] > 245 && c[2] > 245, "over red graphics: \(c)")
    // a picture as wide as the output at any size: one at half size covers the same place
    let small = Self.block(.white).transformed(by: CGAffineTransform(scaleX: 0.5, y: 0.5))
    let halfSize = try await shot("grey", difference: small)
    #expect(abs(px(halfSize, 90, 120)[0] - (255 - px(try await shot("grey", difference: nil), 90, 120)[0])) <= 3)
  }
}
