// Which Macs show the on-device voice, Ivy: the one rule, in one place. She shows only where she runs well; everywhere
// else Text to audio doesn't offer her. App/FreeVoice.swift asks this with the Mac's own numbers; FreeVoiceDevicesTests
// holds a few Macs to it.
//
// She takes about 2.1 GB of memory at the most, and an M2 Ultra Mac runs 5.7× faster than real time. Macs with less
// than 8 GB are left out.
import Foundation

public enum FreeVoiceDevices {
  /// The least memory she's shown with. An 8 GB Mac may report a little under 8 GB.
  public static let leastMemory: UInt64 = 7_000_000_000

  /// Whether this device shows the free voice: Apple silicon, not a Simulator, with 8 GB of memory or more.
  public static func shows(memory: UInt64, appleSilicon: Bool, simulator: Bool = false) -> Bool {
    appleSilicon && !simulator && memory >= leastMemory
  }
}
