// The brand kit's fonts: a font file of the person's own is known by its PostScript name (what a text keeps) and its
// family, and a file that isn't a font isn't taken. Drawing a text in it goes through Graphics.extraFont, as a downloaded
// font does (TextLaneTests.aTextTakesADownloadedFont).
import Testing
import Foundation
@testable import VideoAgentCore

@Suite struct BrandKitTests {
  static let fonts = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Sources/VideoAgentCore/Resources")

  @Test func aFontFilesNames() throws {
    let grotesk = try #require(Graphics.fontFileNames(at: Self.fonts.appendingPathComponent("SchibstedGrotesk.ttf")))
    #expect(grotesk.family == "Schibsted Grotesk")
    #expect(Graphics.fontFileNames(at: Self.fonts.appendingPathComponent("SchibstedGrotesk-OFL.txt")) == nil, "a licence isn't a font")
    #expect(Graphics.fontFileNames(at: Self.fonts.appendingPathComponent("nothing.ttf")) == nil)
  }
}
