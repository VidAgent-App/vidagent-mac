// The timeline editor's Adjust: its tools, their slider ranges (−50…50 from the middle, or 0…100 from the left) and
// what each number means in the edit's grade (EditDocument.Grade). A piece keeps its Adjust as grade fields, so it
// renders like any grade and the AI reads it.
import Foundation

public enum Adjust {
  public struct Tool: Sendable, Equatable {
    public let name: String
    /// The grade field it sets.
    public let key: String
    /// From the middle (−50…50), or from the left (0…100).
    public let centred: Bool
    public init(name: String, key: String, centred: Bool) { self.name = name; self.key = key; self.centred = centred }
    /// A number on the slider as the grade field's value (nil at 0: unset), and back.
    public func grade(_ v: Double) -> Double? {
      guard v != 0 else { return nil }
      switch key {
      case "exposure": return v / 50 * 0.8
      case "contrast": return 1 + v / 50 * 0.5
      case "saturation": return 1 + v / 50
      case "fade": return v / 100 * 0.08
      default: return centred ? v / 50 : v / 100
      }
    }
    public func slider(_ g: Double?) -> Double {
      guard let g else { return 0 }
      let v: Double
      switch key {
      case "exposure": v = g / 0.8 * 50
      case "contrast": v = (g - 1) / 0.5 * 50
      case "saturation": v = (g - 1) * 50
      case "fade": v = g / 0.08 * 100
      default: v = centred ? g * 50 : g * 100
      }
      return min(centred ? 50 : 100, max(centred ? -50 : 0, v.rounded()))
    }
  }

  /// The sliders, in the order shown. HSL, Graphs and Color wheel are not among them: they open screens of their own.
  public static let tools: [Tool] = [
    Tool(name: "Brightness", key: "brightness", centred: true), Tool(name: "Contrast", key: "contrast", centred: true),
    Tool(name: "Saturation", key: "saturation", centred: true), Tool(name: "Exposure", key: "exposure", centred: true),
    Tool(name: "Brilliance", key: "brilliance", centred: true),
    Tool(name: "Sharpen", key: "sharpen", centred: false), Tool(name: "Clarity", key: "clarity", centred: false),
    Tool(name: "Highlights", key: "highlights", centred: true), Tool(name: "Shadows", key: "shadows", centred: true),
    Tool(name: "Whites", key: "whites", centred: true), Tool(name: "Blacks", key: "blacks", centred: true),
    // (Hue is the tint, green to magenta beside Temp; turning every colour round the wheel is HSL's. The old turn,
    // `hue`, is still drawn for edits saved with it: `keys` below.)
    Tool(name: "Temp", key: "temperature", centred: true), Tool(name: "Hue", key: "tint", centred: true),
    Tool(name: "Fade", key: "fade", centred: false), Tool(name: "Vignette", key: "vignette", centred: true),
    Tool(name: "Grain", key: "grain", centred: false),
  ]

  /// The grade fields Adjust's sliders set (keeping legacy `exposure`, and `hue`, the turn round the wheel the Hue slider
  /// set before it was the tint, so older edits round-trip, keep their look and reset cleanly).
  public static let keys = Set(tools.map(\.key)).union(["exposure", "hue"])
  /// A slider field's value at the slider's 0 (unset): contrast and saturation 1, the rest 0.
  public static func resting(_ key: String) -> Double { key == "contrast" || key == "saturation" ? 1 : 0 }
  /// The grade fields its own screens set, each a few numbers per name: HSL (a colour's hue, saturation, lightness),
  /// Graphs (a curve's points) and Color wheel (a wheel's point and luma).
  /// And the Smart tools' findings (SmartColor).
  public static let mapKeys: Set<String> = ["hsl", "curves", "wheels", "smart"]
  /// Every grade field Adjust sets (its Filters tab's too).
  public static let allKeys = keys.union(mapKeys).union(["filter", "filterAmount", "filterBuiltin"])

  /// HSL's colours, Graphs' curves and Color wheel's wheels, in the order shown.
  public static let hslColours = ColorCube.hues.map(\.name)
  /// Where each of HSL's colours sits on the colour wheel, degrees.
  public static let hslAngles = ColorCube.hues.map(\.at)
  public static let curveNames = ["luma", "red", "green", "blue"]
  public static let wheelNames = ["shadows", "midtones", "highlights", "offset"]

  /// One name set on HSL, Graphs or Color wheel, to a thousandth: nil, the resting numbers or all zeros unset it; nil
  /// when nothing's left. On Graphs, new work is Graphs' own: the first curve set where there were none brings the mark,
  /// curves saved before it keep their maths when touched (so an old edit doesn't change the moment a point moves), and
  /// the mark goes with the last curve.
  public static func setting(_ m: [String: [Double]]?, _ key: String, _ name: String, _ v: [Double]?, resting: [Double] = []) -> [String: [Double]]? {
    let v = v.map { $0.map { ($0 * 1000).rounded() / 1000 } }
    var out = m ?? [:]
    out[name] = v == nil || v! == resting || v!.allSatisfy({ $0 == 0 }) ? nil : v
    if key == "curves" {
      let anyCurve = { (d: [String: [Double]]) in d.keys.contains { $0 != Curve.graphsMark } }
      if !anyCurve(out) { out[Curve.graphsMark] = nil } else if !anyCurve(m ?? [:]) { out[Curve.graphsMark] = [1] }
    }
    return out.isEmpty ? nil : out
  }

  /// A grade with these fields set (the rest unset).
  public static func grade(_ values: [String: Any]) -> EditDocument.Grade? {
    guard !values.isEmpty, let data = try? JSONSerialization.data(withJSONObject: values) else { return nil }
    return try? JSONDecoder().decode(EditDocument.Grade.self, from: data)
  }
}
