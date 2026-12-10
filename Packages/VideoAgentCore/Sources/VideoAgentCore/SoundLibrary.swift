// The built-in sound effects library (audio.sounds, tracks whose clip is "sound:<name>").
// Standalone builds ship with no bundled sound files; host applications may register catalogs via CoreExtensions.
import Foundation
import AVFoundation

public enum SoundLibrary {
  public static var families: [(title: String, sounds: [String])] { CoreExtensions.sounds.families }
  public static var names: [String] { CoreExtensions.sounds.names }
  public static var timing: [String: (length: Double, peak: Double)] { CoreExtensions.sounds.timing }

  public static func title(_ name: String) -> String {
    CoreExtensions.sounds.title(name)
  }

  public static let clipPrefix = "sound:"
  public static func clip(_ name: String) -> String { clipPrefix + name }
  public static func name(clip: String) -> String? {
    clip.hasPrefix(clipPrefix) ? String(clip.dropFirst(clipPrefix.count)) : nil
  }

  public struct Sound: Sendable {
    public var samples: [Float]
    public var peak: Int
    public init(samples: [Float], peak: Int) {
      self.samples = samples
      self.peak = peak
    }
  }

  public static func url(_ name: String) -> URL? { CoreExtensions.sounds.url(name) }
  public static func sound(_ name: String, sampleRate: Double) async throws -> Sound? {
    try await CoreExtensions.sounds.load(name, sampleRate)
  }
}
