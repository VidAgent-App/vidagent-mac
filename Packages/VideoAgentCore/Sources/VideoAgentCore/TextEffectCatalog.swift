// The text effect presets, each a named text look. None are bundled, so the list is empty.
import Foundation

public enum TextEffectCatalog {
  public struct Effect: Codable, Equatable, Sendable {
    public var id: String
    public var look: Cover.Look
  }

  public static let all: [Effect] = []
}
