// Looks from .cube files (3D LUTs, the format colourists and filter packs use): read, kept by name, drawn as a colour
// cube. A look someone imports is registered here by the app and picked like any filter (grade field `filter` with
// its name, `filterAmount` its strength).
import Foundation
import CoreImage
import CryptoKit

/// A 3D LUT from a .cube file: `size`³ colours, red changing fastest, for inputs in `domain` (gamma-encoded).
public struct CubeLUT: Sendable {
  public let title: String?
  public let size: Int
  public let data: Data            // RGBA Float32, as CIColorCubeWithColorSpace takes it
  /// Its colours' fingerprint (the start of a SHA-256): a render made with one look isn't taken for one made with another.
  public let digest: String

  /// Reads a .cube file's text (LUT_3D_SIZE, optional TITLE and DOMAIN_MIN / DOMAIN_MAX, then size³ "r g b" lines).
  public init(text: String) throws {
    var size = 0, title: String?, lo: [Float] = [0, 0, 0], hi: [Float] = [1, 1, 1]
    var values: [Float] = []
    let cleanedText = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
    for raw in cleanedText.split(whereSeparator: \.isNewline) {
      let trimmedRaw = raw.trimmingCharacters(in: .whitespaces)
      if trimmedRaw.isEmpty || trimmedRaw.hasPrefix("#") { continue }
      if trimmedRaw.hasPrefix("TITLE") && (trimmedRaw.count == 5 || trimmedRaw.dropFirst(5).first?.isWhitespace == true) {
        let rest = trimmedRaw.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if rest.hasPrefix("\""), let closeIdx = rest.dropFirst().firstIndex(of: "\"") {
          title = String(rest[rest.index(after: rest.startIndex)..<closeIdx])
        } else {
          let noComment = rest.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first ?? rest[...]
          title = noComment.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        }
        continue
      }
      let stripped = trimmedRaw.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first ?? trimmedRaw[...]
      let line = stripped.trimmingCharacters(in: .whitespaces)
      if line.isEmpty { continue }
      let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
      switch parts.first.map(String.init) {
      case "LUT_3D_SIZE": size = Int(parts.dropFirst().first ?? "") ?? 0
      case "LUT_1D_SIZE": throw RenderError("a 1D look isn't supported, only 3D (LUT_3D_SIZE)")
      case "DOMAIN_MIN": lo = parts.dropFirst().compactMap { Float($0) }
      case "DOMAIN_MAX": hi = parts.dropFirst().compactMap { Float($0) }
      case "LUT_3D_INPUT_RANGE":
        let r = parts.dropFirst().compactMap { Float($0) }
        if r.count == 2 { lo = [r[0], r[0], r[0]]; hi = [r[1], r[1], r[1]] }
      default:
        let nums = parts.compactMap { Float($0) }
        if nums.count == 3, parts.count == 3 { values.append(contentsOf: nums) }
      }
    }
    guard (2...65).contains(size) else { throw RenderError("not a 3D look: LUT_3D_SIZE missing or out of range") }
    guard values.count == size * size * size * 3 else {
      throw RenderError("the look has \(values.count / 3) colours, not \(size)³ = \(size * size * size)")
    }
    guard lo.count == 3, hi.count == 3, (0..<3).allSatisfy({ hi[$0] > lo[$0] }) else { throw RenderError("the look's domain is broken") }
    // Core Image's CIColorCube / CIColorCubeWithColorSpace accepts inputCubeDimension <= 64 only.
    // Standard 65³ cinema/camera .cube LUTs (e.g., Sony S-Log3) map exact even indices (0, 2, ..., 64) onto 33³.
    let finalSize: Int
    var out: [Float]
    if size == 65 {
      finalSize = 33
      out = [Float](repeating: 1, count: finalSize * finalSize * finalSize * 4)
      var dst = 0
      for b in 0..<finalSize {
        let sb = b * 2
        for g in 0..<finalSize {
          let sg = g * 2
          for r in 0..<finalSize {
            let sr = r * 2
            let src = ((sb * size + sg) * size + sr) * 3
            for c in 0..<3 { out[dst * 4 + c] = min(1, max(0, (values[src + c] - lo[c]) / (hi[c] - lo[c]))) }
            dst += 1
          }
        }
      }
    } else {
      finalSize = size
      out = [Float](repeating: 1, count: size * size * size * 4)
      for i in 0..<(size * size * size) {
        // outputs in the domain's range taken back to 0…1
        for c in 0..<3 { out[i * 4 + c] = min(1, max(0, (values[i * 3 + c] - lo[c]) / (hi[c] - lo[c]))) }
      }
    }
    self.size = finalSize
    self.title = title
    self.data = out.withUnsafeBufferPointer { Data(buffer: $0) }
    self.digest = SHA256.hash(data: data).prefix(12).map { String(format: "%02x", $0) }.joined()
  }

  public init(contentsOf url: URL) throws {
    try self.init(text: try String(contentsOf: url, encoding: .utf8))
  }

  /// The look on a picture (Core Image's linear working space; the cube works on gamma-encoded sRGB, as .cube files do).
  /// `byHand`: for an HDR save's picture up to white (see ColorCube.applied).
  public func applied(to img: CIImage, byHand: Bool = false) -> CIImage {
    if byHand {
      return img.applyingFilter("CILinearToSRGBToneCurve").applyingFilter("CIColorCube", parameters: ["inputCubeDimension": size, "inputCubeData": data])
        .applyingFilter("CISRGBToneCurveToLinear")
    }
    return img.applyingFilter("CIColorCubeWithColorSpace", parameters: [
      "inputCubeDimension": size, "inputCubeData": data, "inputColorSpace": CGColorSpace(name: CGColorSpace.sRGB)!])
  }
}

/// The looks from .cube files that can be picked by name: the person's own, registered by the app at launch.
public enum Looks {
  private static let lock = NSLock()
  nonisolated(unsafe) private static var cubes: [String: CubeLUT] = [:]

  public static func register(_ name: String, _ cube: CubeLUT) { lock.lock(); cubes[name] = cube; lock.unlock() }
  public static func remove(_ name: String) { lock.lock(); cubes[name] = nil; lock.unlock() }
  public static func cube(_ name: String?) -> CubeLUT? {
    guard let name else { return nil }
    lock.lock(); defer { lock.unlock() }
    return cubes[name]
  }
  /// For a render's cache key: a .cube look a grade names, with whether it's here and which colours it has, so frames drawn
  /// while it was missing (or a different look under the same name) aren't reused. Empty for no filter or a built-in
  /// recipe; a built-in drawn from a colour table gives its table's colours (a later build's better table draws again).
  public static func key(_ name: String?) -> String { key(name, builtIn: false) }
  /// The same for a grade: its marker says whether a name a person's own look shares is the built-in one's.
  public static func key(grade g: EditDocument.Grade?) -> String { key(g?.filter, builtIn: g?.filterBuiltin == true) }
  static func key(_ name: String?, builtIn marked: Bool) -> String {
    guard let name else { return "" }
    if let f = Filters.builtIn(name, marked: marked) {
      guard f.table != nil else { return "" }
      // (its darkening toward the edges too: frames saved with one aren't reused with another)
      let shade = f.shade.map { "|shade:\($0.depth),\($0.start),\($0.power)" } ?? ""
      return "|table:" + (f.cube?.digest ?? "missing") + shade
    }
    return "|cube:\(name)=" + (cube(name)?.digest ?? "missing")
  }
  /// The registered looks' names, A to Z.
  public static var names: [String] { lock.lock(); defer { lock.unlock() }; return cubes.keys.sorted() }
}
