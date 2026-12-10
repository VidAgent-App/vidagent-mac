import Testing
@testable import VideoAgentCore

/// The licence notices of what the package carries are there to show on a credits screen.
@Suite struct BundledNoticesTests {
  @Test func theVoiceCleanUpNoticeComesWithTheLicencesItNames() throws {
    let text = try #require(BundledNotices.voiceEnhance)
    #expect(text.contains("DeepFilterNet3"))
    #expect(text.contains("The MIT License (MIT)"))
    #expect(text.contains("Apache License"))
  }

  @Test func everyFontTheGraphicsUseHasItsLicence() throws {
    let text = try #require(BundledNotices.fonts)
    for name in ["Anton", "Archivo Black", "Instrument Serif", "Inter", "Montserrat", "Playfair Display", "Space Mono", "Schibsted"] {
      #expect(text.contains(name), "no notice for \(name)")
    }
    #expect(text.contains("SIL OPEN FONT LICENSE"))
    #expect(text.contains("LICENSE-PermanentMarker.txt"))
  }
}
