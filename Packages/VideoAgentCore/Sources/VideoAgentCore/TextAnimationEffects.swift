// A hook for the text animations that draw effects on a text's picture (particles, fire, glitches, bends). None are
// bundled, so it draws nothing; the moves, fades and letter-by-letter animations live in TextAnimations.swift.
import Foundation
import CoreGraphics
import CoreImage

public struct TextFX: Equatable, Sendable {
  public var kind: String
  public var amount: Double
  public var loop: Bool
  public init(kind: String, amount: Double, loop: Bool) { self.kind = kind; self.amount = amount; self.loop = loop }
}

public enum TextAnimationEffects {
  public static let moves: [(id: String, name: String)] = []
  public static let loops: [(id: String, name: String)] = []
  public static let drawn: Set<String> = []
  public static let lookEffects: [String] = []
  public static let fonts: [String] = []

  static func drawingKey(_ kind: String) -> String { "" }

  public static func trailPath(_ t: Double) -> (x: Double, y: Double) { (0, 0) }
  public static func drawsTile(_ kind: String, loop: Bool) -> Bool { false }

  static func smooth(_ a: Double, _ b: Double, _ x: Double) -> Double {
    guard b > a else { return x >= b ? 1 : 0 }
    let t = max(0, min(1, (x - a) / (b - a)))
    return t * t * (3 - 2 * t)
  }

  public static func seed(_ b: EditDocument.TextBlock) -> Int {
    var h: UInt32 = 2_166_136_261
    for u in b.lines.joined(separator: "\n").unicodeScalars { h = (h ^ u.value) &* 16_777_619 }
    return Int(h % 100_000) + Int((b.from * 100).rounded())
  }

  public static func apply(_ fx: TextFX, to layer: CIImage, words: CGRect, size: Double, scale k: Double, seed: Int, canvas: CGRect? = nil) -> CIImage {
    layer
  }

  public static func applyLook(_ kind: String, to layer: CIImage, words: CGRect, size: Double, scale k: Double, seconds: Double, seed: Int) -> CIImage {
    layer
  }

  static let context = CIContext(options: [.workingColorSpace: PictureColor.working, .cacheIntermediates: false])

  public static func preview(
    _ fx: TextFX?, picture: CGImage, shape: CGImage? = nil, wordsAlone: CGImage? = nil,
    cells: [Graphics.LetterCell]? = nil, poses: [LetterPose]? = nil, words rect: CGRect, size: Double, seed: Int,
    frame: TextFrame? = nil, look: (kind: String, seconds: Double)? = nil, canvas: CGRect? = nil
  ) -> (image: CGImage, origin: CGPoint)? {
    let h = Double(picture.height)
    let up = CGRect(x: rect.minX, y: h - rect.maxY, width: rect.width, height: rect.height)
    var layer = CIImage(cgImage: picture)
    if let cells, let poses, cells.count == poses.count {
      let centre = CGPoint(x: up.midX, y: up.midY)
      if let wordsAlone, let shape {
        let mean = poses.map(\.opacity).reduce(0, +) / Double(max(1, poses.count))
        layer = Renderer.lettered(CIImage(cgImage: wordsAlone), cells: cells, poses: poses, scale: 1, centre: centre)
          .composited(over: Framing.faded(CIImage(cgImage: shape), mean))
      } else {
        layer = Renderer.lettered(layer, cells: cells, poses: poses, scale: 1, centre: centre)
      }
    }
    if let frame, frame.treated { layer = Renderer.treated(layer, frame, words: up, scale: 1) }
    let area = layer.extent.integral
    guard !area.isEmpty, !area.isInfinite,
          let image = context.createCGImage(layer, from: area, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) else { return nil }
    return (image, CGPoint(x: area.minX, y: h - area.maxY))
  }

  public static func tile(_ kind: String, loop: Bool, out: Bool, at t: Double) -> (image: CGImage, origin: CGPoint, frame: TextFrame, middle: CGPoint)? {
    nil
  }

  public static func lookTile(_ look: Cover.Look, at t: Double) -> (image: CGImage, words: CGRect)? {
    nil
  }
}
