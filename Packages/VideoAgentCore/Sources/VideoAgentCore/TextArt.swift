// Decorative artwork drawn behind or under text lines.
// Standalone builds ship with no bundled artwork; host applications may register pieces via CoreExtensions.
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

    public init(id: String, file: String, name: String, ink: String, fit: Fit) {
      self.id = id
      self.file = file
      self.name = name
      self.ink = ink
      self.fit = fit
    }
  }

  public static var bubbles: [Piece] { CoreExtensions.textArt.bubbles }
  public static var effects: [Piece] { CoreExtensions.textArt.effects }
  public static let reach = 1.5

  public static func piece(_ id: String) -> Piece? {
    (bubbles + effects).first { $0.id == id }
  }

  public static func draw(_ id: String, around r: CGRect, size: Double, in ctx: CGContext) {
    guard let p = piece(id), let art = image(p.file) else { return }
    let box: CGRect
    switch p.fit {
    case let .behind(x, y): box = r.insetBy(dx: -x * size, dy: -y * size)
    case .under: box = CGRect(x: r.minX - size * 0.2, y: r.maxY - size * 0.22, width: r.width + size * 0.4, height: size * 0.5)
    }
    ctx.saveGState()
    ctx.interpolationQuality = .high
    ctx.translateBy(x: box.minX, y: box.maxY)
    ctx.scaleBy(x: 1, y: -1)
    ctx.draw(art, in: CGRect(origin: .zero, size: box.size))
    ctx.restoreGState()
  }

  public static func image(_ file: String) -> CGImage? {
    CoreExtensions.textArt.image(file)
  }
}
