// The licence notices of what this package carries, as plain text for an app's credits screen: the voice clean-up model
// and its runtime (Resources/VoiceEnhance) and the fonts (Resources/Fonts, Schibsted Grotesk). The files stay beside
// what they cover; this only reads them.
import Foundation

public enum BundledNotices {
  /// Voice clean-up (DeepFilterNet3): its notice, then the licences it names.
  public static var voiceEnhance: String? {
    guard let dir = Bundle.module.url(forResource: "VoiceEnhance", withExtension: nil) else { return nil }
    return joined(["NOTICE.txt", "LICENSE-MIT", "Swift-LICENSE-MIT", "LICENSE-APACHE"].map { dir.appendingPathComponent($0) })
  }

  /// The fonts the package carries: each one's copyright and licence.
  public static var fonts: String? {
    var files: [URL] = []
    if let dir = Bundle.module.url(forResource: "Fonts", withExtension: nil),
       let found = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
      files = found.filter { $0.pathExtension == "txt" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
    if let own = Bundle.module.url(forResource: "SchibstedGrotesk-OFL", withExtension: "txt") { files.append(own) }
    return joined(files)
  }

  /// Each file under its name, with a rule between them; nil when none could be read.
  private static func joined(_ files: [URL]) -> String? {
    let texts = files.compactMap { url in
      (try? String(contentsOf: url, encoding: .utf8)).map { "\(url.lastPathComponent)\n\n\($0.trimmingCharacters(in: .newlines))" }
    }
    return texts.isEmpty ? nil : texts.joined(separator: "\n\n" + String(repeating: "=", count: 78) + "\n\n") + "\n"
  }
}
