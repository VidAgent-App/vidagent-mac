import Foundation

/// A project-scoped background choice for a source clip, in the normalized form the renderer reads.
struct ClipBackgroundSetting: Codable, Equatable, Sendable {
  var background: String?
  var pattern: String?
  var patternColor: String?
  var image: String?
  var off: Bool?

  var isActive: Bool { off != true }

  var dictionary: [String: Any] {
    var result: [String: Any] = [:]
    if let background { result["background"] = background }
    if let pattern { result["pattern"] = pattern }
    if let patternColor { result["patternColor"] = patternColor }
    if let image { result["image"] = image }
    if let off { result["off"] = off }
    return result
  }

  /// Turn the saved renderer look back into the shared picker/tool controls.
  var backgroundPayload: [String: Any] {
    if let image { return ["kind": "photo", "clip": image] }
    if background == "blur" { return ["kind": "blur"] }
    if let background, background.hasPrefix("gradient:") {
      let parts = background.dropFirst(9).split(separator: "@", maxSplits: 1)
      let colors = parts.first.map { $0.split(separator: ",").map(String.init) } ?? []
      return ["kind": "gradient", "colors": colors, "angle": parts.count > 1 ? Double(parts[1]) ?? 180 : 180]
    }
    if let pattern { return ["kind": "pattern", "pattern": pattern, "color": background ?? "#f4efe6"] }
    if background == "paper" || background == "newsprint" {
      return ["kind": "pattern", "pattern": background!]
    }
    return ["kind": "color", "color": background ?? "#2f6bff"]
  }
}
