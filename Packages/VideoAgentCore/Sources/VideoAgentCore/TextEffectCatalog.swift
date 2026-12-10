// Text effect presets, each a named text look.
// Standalone builds ship with an empty catalog; host applications may register presets via CoreExtensions.
import Foundation

public enum TextEffectCatalog {
  public struct Effect: Codable, Equatable, Sendable {
    public var id: String
    public var look: Cover.Look

    public init(id: String, look: Cover.Look) {
      self.id = id
      self.look = look
    }
  }

  public static var all: [Effect] { CoreExtensions.textEffects }
}
