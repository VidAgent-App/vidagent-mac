import Foundation
import VideoAgentCore

extension CreatorEffects.Template {
  var aiPrompt: String {
    let settings = defaults.keys.sorted().map { key in
      "- `\(key)`: \(defaults[key]!)"
    }.joined(separator: "\n")
    return """
      Add the "\(name)" effect to my video: \(summary.prefix(1).lowercased() + summary.dropFirst()).
      \(settings.isEmpty ? "" : "\nSettings:\n" + settings)
      """
  }
}
