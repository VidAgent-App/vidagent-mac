import Testing
@testable import VideoAgentCore

@Suite struct FreeVoiceDevicesTests {
  private let gb: UInt64 = 1 << 30

  @Test func macsWithEightGigabytesOrMoreShowHer() {
    #expect(FreeVoiceDevices.shows(memory: 7_989_000_000, appleSilicon: true), "8 GB, as the system reports it")
    #expect(FreeVoiceDevices.shows(memory: 8 * gb, appleSilicon: true), "an 8 GB Mac")
    #expect(FreeVoiceDevices.shows(memory: 192 * gb, appleSilicon: true), "Mac, M2 Ultra")
  }

  @Test func lessMemoryDoesntShowHer() {
    #expect(!FreeVoiceDevices.shows(memory: 6 * gb, appleSilicon: true), "exactly 6 GB")
    #expect(!FreeVoiceDevices.shows(memory: 4 * gb, appleSilicon: true), "4 GB")
  }

  @Test func intelMacsNeverShowHer() {
    #expect(!FreeVoiceDevices.shows(memory: 64 * gb, appleSilicon: false), "an Intel Mac")
  }
}
