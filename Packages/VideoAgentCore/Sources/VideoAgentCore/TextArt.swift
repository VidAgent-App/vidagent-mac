// Pictures words can sit on (Bubbles' paper and tape, Effects' swipes and underlines). None are bundled, so the lists
// are empty and nothing is drawn.
import CoreGraphics
import Foundation

public enum TextArt {
  public enum Fit: Sendable {
    case behind(x: Double, y: Double)
    case under
  }

  public struct Piece: Sendable {
    public let id: String, file: String, name: String
    public let ink: String
    public let fit: Fit
  }

  public static let bubbles: [Piece] = []
  public static let effects: [Piece] = []
  static let reach = 1.5

  public static func piece(_ id: String) -> Piece? { nil }
  public static func draw(_ id: String, around r: CGRect, size: Double, in ctx: CGContext) {}
  public static func image(_ file: String) -> CGImage? { nil }
}
