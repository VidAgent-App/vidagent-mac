// Adjust's Smart tools: Auto adjust (exposure, contrast, saturation and tones set from the picture), Color correction
// (a white balance that makes the picture's average neutral) and Color match (this clip's colours moved to another
// clip's: each channel's level and spread). Each looks at a frame of the clip once, when it's tapped, and keeps what
// it found in the grade field `smart` (name: [strength, numbers…]), so the render needn't look again; the strength
// (0…1) scales it.
import Foundation
import CoreImage

public enum SmartColor {
  public static let names = ["auto", "correct", "match"]
  /// A tool's strength when it's tapped.
  public static let standardStrength = 0.8

  /// What the tools need to know about a picture, in gamma-encoded sRGB 0…1: each channel's mean and spread, and
  /// the brightness at the 2nd, 50th and 98th percentiles.
  public struct Stats: Sendable, Equatable {
    public var mean: [Double], spread: [Double]
    public var low: Double, mid: Double, high: Double
    public var saturation: Double
  }

  public static func stats(_ img: CIImage, context: CIContext = CIContext()) -> Stats? {
    let side = 64.0, e = img.extent
    guard e.width > 0, e.height > 0 else { return nil }
    let small = img.transformed(by: CGAffineTransform(scaleX: side / e.width, y: side / e.height))
    let n = Int(side)
    var px = [UInt8](repeating: 0, count: n * n * 4)
    context.render(small, toBitmap: &px, rowBytes: n * 4, bounds: CGRect(x: small.extent.minX, y: small.extent.minY, width: side, height: side),
                   format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    var sum = [0.0, 0, 0], sq = [0.0, 0, 0], lumas: [Double] = [], sat = 0.0
    for i in 0..<(n * n) {
      let c = (0..<3).map { Double(px[i * 4 + $0]) / 255 }
      for k in 0..<3 { sum[k] += c[k]; sq[k] += c[k] * c[k] }
      lumas.append(0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2])
      sat += (c.max()! - c.min()!)
    }
    let count = Double(n * n)
    let mean = sum.map { $0 / count }
    let spread = (0..<3).map { (max(0, sq[$0] / count - mean[$0] * mean[$0])).squareRoot() }
    lumas.sort()
    func pct(_ p: Double) -> Double { lumas[min(lumas.count - 1, Int(p * Double(lumas.count)))] }
    return Stats(mean: mean, spread: spread, low: pct(0.02), mid: pct(0.5), high: pct(0.98), saturation: sat / count)
  }

  /// Auto adjust's numbers: [exposure, contrast, saturation, shadows, highlights], as grade fields.
  public static func auto(_ s: Stats) -> [Double] {
    // the middle towards mid-grey (in stops, gently), the range towards the full range, dull colour livelier
    let exposure = min(1, max(-1, log2(0.45 / max(0.05, s.mid)) * 0.6))
    // the tones as they'll be after the exposure (a stop is about ×1.37 in gamma-encoded values)
    let lift = pow(2, exposure / 2.2)
    let low = s.low * lift, high = min(1, s.high * lift), range = high - low
    // a flat or washed-out picture gets more contrast, a full one none; a flat one (one colour, fog) is left
    // flat, as stretching it would only show noise
    let contrast = range < 0.1 || range > 0.7 ? 1 : min(1.3, 1 + (0.7 - range) * 0.5)
    let saturation = min(1.35, max(0.9, 1 + (0.22 - s.saturation) * 1.5))
    // crushed shadows lifted, clipped highlights held back; the middle is never pushed down
    let shadows = low < 0.05 ? min(0.35, (0.05 - low) * 6) : 0
    let highlights = high > 0.96 ? max(-0.4, (0.96 - high) * 8) : 0
    return [exposure, contrast, saturation, shadows, highlights].map { ($0 * 1000).rounded() / 1000 }
  }

  /// Color correction's numbers: [temperature, tint], the white balance that brings the average to grey.
  public static func correct(_ s: Stats) -> [Double] {
    let (r, g, b) = (s.mean[0], s.mean[1], s.mean[2])
    // bluer than red: warm it (temperature +); greener than red and blue: towards magenta (tint +)
    let temperature = min(1, max(-1, (b - r) * 2.2))
    let tint = min(1, max(-1, (g - (r + b) / 2) * 3))
    return [temperature, tint].map { ($0 * 1000).rounded() / 1000 }
  }

  /// Color match's numbers: for red, green and blue, the gain and offset that give this picture the other's level
  /// and spread: [gainR, gainG, gainB, offsetR, offsetG, offsetB].
  public static func match(_ s: Stats, to ref: Stats) -> [Double] {
    let gains = (0..<3).map { min(2, max(0.5, ref.spread[$0] / max(0.02, s.spread[$0]))) }
    let offsets = (0..<3).map { ref.mean[$0] - s.mean[$0] * gains[$0] }
    return (gains + offsets).map { ($0 * 1000).rounded() / 1000 }
  }

  /// The grade fields a tool's numbers stand for at a strength (Auto adjust and Color correction).
  static func grade(_ name: String, _ v: [Double]) -> EditDocument.Grade? {
    guard let s = v.first, s > 0 else { return nil }
    var g = EditDocument.Grade()
    switch name {
    case "auto" where v.count >= 6:
      g.exposure = v[1] * s; g.contrast = 1 + (v[2] - 1) * s; g.saturation = 1 + (v[3] - 1) * s
      g.shadows = v[4] * s; g.highlights = v[5] * s
    case "correct" where v.count >= 3:
      g.temperature = v[1] * s; g.tint = v[2] * s
    default: return nil
    }
    return g
  }

  /// Color match on a picture (Core Image's linear working space): the gains and offsets in gamma-encoded sRGB, by
  /// its strength.
  static func matched(_ img: CIImage, _ v: [Double]) -> CIImage {
    guard v.count >= 7, v[0] > 0 else { return img }
    let s = v[0]
    let gain = (1...3).map { 1 + (v[$0] - 1) * s }, off = (4...6).map { v[$0] * s }
    return img.applyingFilter("CILinearToSRGBToneCurve")
      .applyingFilter("CIColorMatrix", parameters: [
        "inputRVector": CIVector(x: gain[0], y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: gain[1], z: 0, w: 0),
        "inputBVector": CIVector(x: 0, y: 0, z: gain[2], w: 0), "inputBiasVector": CIVector(x: off[0], y: off[1], z: off[2], w: 0)])
      .applyingFilter("CIColorClamp")
      .applyingFilter("CISRGBToneCurveToLinear")
  }
}
