import Foundation

/// Transform › Advanced's X and Y: X in thousandths of the frame's width (X ±500 at its left and right edges, counting
/// right), Y in thousandths of the frame's height (Y ±500 at its top and bottom, counting down). The edit keeps pixels
/// from the frame's middle, right and down; these are only what the rulers show and take.
public enum PositionUnits {
  public static let across = 1000.0

  /// What a ruler shows for `px` of the edit (from the frame's middle, right and down).
  public static func shown(_ px: Double, y: Bool, width: Double, height: Double) -> Double {
    px * across / max(1, y ? height : width)
  }
  /// The edit's pixels for `units` on a ruler.
  public static func pixels(_ units: Double, y: Bool, width: Double, height: Double) -> Double {
    units * max(1, y ? height : width) / across
  }

  /// The desktop inspector's Position: two units to a pixel of the project, X counting right and Y counting up, so a
  /// layer with its middle on the frame's edge reads plus or minus the project's width or height. Only what the
  /// desktop's rows show and take: the edit keeps pixels, right and down.
  public static func desktopShown(_ px: Double, y: Bool) -> Double {
    let v = y ? -2 * px : 2 * px
    return v == 0 ? 0 : v                              // (never a minus nought)
  }
  /// The edit's pixels (from the frame's middle, right and down) for `units` in the desktop inspector.
  public static func desktopPixels(_ units: Double, y: Bool) -> Double {
    let v = y ? -units / 2 : units / 2
    return v == 0 ? 0 : v
  }
}
