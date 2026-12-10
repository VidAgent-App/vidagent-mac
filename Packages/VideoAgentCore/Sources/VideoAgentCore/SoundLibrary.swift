// The built-in sound effects an edit can place (audio.sounds, a track whose clip is "sound:<name>"). None are bundled,
// so the library is empty; people can import their own audio files instead.
import Foundation
import AVFoundation

public enum SoundLibrary {
  public static let families: [(title: String, sounds: [String])] = []
  public static let names: [String] = []
  public static let timing: [String: (length: Double, peak: Double)] = [:]

  public static func title(_ name: String) -> String {
    name.prefix(1).uppercased() + name.dropFirst()
  }

  public static let clipPrefix = "sound:"
  public static func clip(_ name: String) -> String { clipPrefix + name }
  public static func name(clip: String) -> String? {
    clip.hasPrefix(clipPrefix) ? String(clip.dropFirst(clipPrefix.count)) : nil
  }

  public struct Sound: Sendable {
    public var samples: [Float]
    public var peak: Int
  }

  public static func url(_ name: String) -> URL? { nil }
  public static func sound(_ name: String, sampleRate: Double) async throws -> Sound? { nil }
}
