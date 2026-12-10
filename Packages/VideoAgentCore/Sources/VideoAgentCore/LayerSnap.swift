import Foundation

/// Where a box moved on the preview catches: its left or right edge on the frame's left edge, middle line or right edge,
/// its centre on the middle line, and the same up and down, each within `reach` of the frame (a share of its width or
/// height). The nearest catch on each axis wins. All in shares of the frame (0…1), the box given by its centre and half
/// its size. `guides` are the frame's lines it caught on, to draw while it holds.
public enum LayerSnap {
  public struct Result: Equatable, Sendable {
    public var x: Double, y: Double
    /// The frame's vertical lines (x shares: 0, 0.5, 1) and horizontal lines (y shares) it caught on.
    public var vertical: Double?, horizontal: Double?
  }

  public static let reach = 0.012

  public static func snap(x: Double, y: Double, halfWidth: Double, halfHeight: Double, reach: Double = Self.reach) -> Result {
    let (nx, v) = axis(x, half: halfWidth, reach: reach)
    let (ny, h) = axis(y, half: halfHeight, reach: reach)
    return Result(x: nx, y: ny, vertical: v, horizontal: h)
  }

  /// One axis: the box's start edge, centre and end edge against the frame's lines 0, 0.5 and 1; the nearest within reach.
  static func axis(_ c: Double, half: Double, reach: Double) -> (Double, Double?) {
    var best: (gap: Double, centre: Double, line: Double)?
    for line in [0.0, 0.5, 1.0] {
      for offset in [-half, 0, half] {                      // (the start edge, the centre, the end edge)
        let gap = abs(c + offset - line)
        // (a tie, as a box half the frame wide in a quarter has, goes to the first: a hair nearer by rounding doesn't
        // swap the line it holds on, so the guide doesn't flicker)
        if gap < reach, gap < (best?.gap ?? .infinity) - 1e-9 { best = (gap, line - offset, line) }
      }
    }
    return best.map { ($0.centre, $0.line) } ?? (c, nil)
  }

  /// Half the box's size on screen, in shares of the frame, for its edges to catch: from its width share, its picture's
  /// aspect (width over height) and the frame's size. Turned a half turn it has the same edges; a quarter turn swaps them;
  /// any other turn leaves its edges out of square with the frame's, so it catches by its centre only (0, 0).
  public static func halves(size: Double, aspect: Double, frameWidth: Double, frameHeight: Double, turn: Double) -> (Double, Double) {
    var r = turn.truncatingRemainder(dividingBy: 360)
    if r > 180 { r -= 360 } else if r <= -180 { r += 360 }
    let a = abs(r)
    let wide = size * frameWidth, high = wide / max(0.01, aspect)          // (in points)
    let fw = max(1, frameWidth), fh = max(1, frameHeight)
    if a < 0.5 || abs(a - 180) < 0.5 { return (wide / 2 / fw, high / 2 / fh) }
    if abs(a - 90) < 0.5 { return (high / 2 / fw, wide / 2 / fh) }
    return (0, 0)
  }
}
