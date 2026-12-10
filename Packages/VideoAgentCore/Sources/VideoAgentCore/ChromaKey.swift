// Chroma key on a piece: a colour taken out of the picture on the device, Core Image only. A colour cube of the distance
// from the picked colour, measured in chromaticity (its share of each channel, so a shadow on the colour still counts as
// the colour), with brightness counting too when the colour is near grey. The same in the preview and the render.
import Foundation
import CoreImage

public extension EditDocument {
  /// A colour taken out of a piece (Remove BG › Chroma key).
  struct Chroma: Codable, Sendable, Equatable {
    public var color: String           // the colour taken out, "#rrggbb"
    public var intensity: Double       // 0…1: how far from it goes too
    public var shadow: Double?         // 0…1: the shadows that fell on it stay
    public var feather: Double?        // 0…1: a softer edge
    public var clean: Double?          // 0…1: the colour's tint taken off what's left near it
    public init(color: String, intensity: Double = 0.2) { self.color = color; self.intensity = intensity }
  }
}

public enum ChromaKey {
  static let size = 48
  private static let lock = NSLock()
  nonisolated(unsafe) private static var cubes: [String: Data] = [:]

  /// The picture with the piece's colour taken out, on a picture that may run brighter than white (`hdr`: an HDR
  /// save, the editor's HDR preview): keyed on the picture up to white, its highlights kept where the picture is kept.
  public static func applied(_ img: CIImage, _ c: EditDocument.Chroma, hdr: Bool) -> CIImage {
    hdr ? HDRCarry.through(img) { applied($0, c, byHand: true) } : applied(img, c)
  }

  /// The picture with the piece's colour taken out (clear where it was).
  /// `byHand`: for an HDR save's picture up to white (see ColorCube.applied).
  public static func applied(_ img: CIImage, _ c: EditDocument.Chroma, byHand: Bool = false) -> CIImage {
    guard let data = cube(c) else { return img }
    if byHand {
      return img.applyingFilter("CILinearToSRGBToneCurve").applyingFilter("CIColorCube", parameters: ["inputCubeDimension": size, "inputCubeData": data])
        .applyingFilter("CISRGBToneCurveToLinear")
    }
    return img.applyingFilter("CIColorCubeWithColorSpace", parameters: [
      "inputCubeDimension": size, "inputCubeData": data, "inputColorSpace": CGColorSpace(name: CGColorSpace.sRGB)!])
  }

  /// RGBA floats, premultiplied, the size³ of them; kept for the few looks in use at once.
  static func cube(_ c: EditDocument.Chroma) -> Data? {
    let key = "\(c.color)|\(c.intensity)|\(c.shadow ?? 0)|\(c.feather ?? 0)|\(c.clean ?? 0)"
    lock.lock(); defer { lock.unlock() }
    if let d = cubes[key] { return d }
    guard let k = LookMath.color(c.color) else { return nil }
    let n = size
    let ky = 0.2126 * k.red + 0.7152 * k.green + 0.0722 * k.blue
    let keySum = k.red + k.green + k.blue + 0.04, kr = k.red / keySum, kg = k.green / keySum
    let keySaturation = min(1, 3 * hypot(kr - 1 / 3, kg - 1 / 3))            // 0 for a grey, 1 for a strong colour
    let brightnessCounts = 0.6 * (1 - keySaturation)                          // a white or grey is told apart by brightness alone
    let t = min(1, max(0, c.intensity)) * 0.6, f = 0.02 + min(1, max(0, c.feather ?? 0)) * 0.25
    let shadow = min(1, max(0, c.shadow ?? 0)), clean = min(1, max(0, c.clean ?? 0))
    var v = [Float](repeating: 0, count: n * n * n * 4)
    var i = 0
    for b in 0..<n {
      let bl = CGFloat(b) / CGFloat(n - 1)
      for g in 0..<n {
        let gr = CGFloat(g) / CGFloat(n - 1)
        for r in 0..<n {
          let re = CGFloat(r) / CGFloat(n - 1)
          let y = 0.2126 * re + 0.7152 * gr + 0.0722 * bl, sum = re + gr + bl + 0.04
          let dr = re / sum - kr, dg = gr / sum - kg, dy = (y - ky) * brightnessCounts
          let d = (dr * dr + dg * dg + dy * dy).squareRoot()
          // 1 where it's the colour, 0 past the feather
          let e = min(1, max(0, (d - t) / f)), keep = e * e * (3 - 2 * e), keyed = 1 - keep
          // what's left near the colour loses its tint towards grey
          let spill = clean * max(0, 1 - d / (2 * (t + f)))
          let out = (y + (re - y) * (1 - spill), y + (gr - y) * (1 - spill), y + (bl - y) * (1 - spill))
          // a shadow on the colour stays as a dark veil
          let veil = shadow * keyed * max(0, ky - y) / max(ky, 0.01)
          let a = keep + veil * (1 - keep)
          v[i] = Float(out.0 * keep); v[i + 1] = Float(out.1 * keep); v[i + 2] = Float(out.2 * keep); v[i + 3] = Float(a)
          i += 4
        }
      }
    }
    let data = v.withUnsafeBufferPointer { Data(buffer: $0) }
    if cubes.count > 16 { cubes.removeAll() }
    cubes[key] = data
    return data
  }
}
