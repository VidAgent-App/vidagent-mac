// Graphs, how the change runs from one keyframe to the next: a row of named curves, and a picked one's points dragged on
// Edit. Each keyframe's `ease` is the curve of the stretch from it to the next keyframe (Keyframes.swift):
// - `kind` names a curve. Original slows the place into the next keyframe; Linear, no curve (an edit's from before that)
//   and a name this build doesn't know run evenly.
// - `points` ([[x, y]…], x the share of the stretch's time, y the share of the change, each kept within -0.5…1.5 and x in
//   order inside 0…1) is the curve once its points have been dragged on Edit: a smooth line from (0, 0) through them to
//   (1, 1). Its `kind` stays the preset's name, so Reset puts the preset back.
// - `range` ([lo, hi], shares of the curve's time) is the part of the curve the stretch runs: a split, a trim's new edge
//   or a keyframe added in the middle of a stretch cuts its curve there, and each side runs its own part, so nothing
//   moves differently than before (the change over each part is that part's, scaled to it).
// The Ease curves are a sine's quarter, the Quad and Cubic ones a square and a cube, Circular a quarter circle each way,
// the Rebound ones go a little past and come back (as a "back" ease), and the Flow ones are point curves with two points.
import Foundation

public enum KeyframeCurves {
  /// The Graphs panel's tiles in order: the stored name and the tile's title.
  public static let presets: [(kind: String, title: String)] = [
    ("original", "Original"), ("linear", "Linear"), ("easeIn", "Ease In"), ("quadIn", "Quad In"), ("cubicIn", "Cubic In"),
    ("easeOut", "Ease Out"), ("quadOut", "Quad Out"), ("cubicOut", "Cubic Out"), ("ease", "Ease"), ("quadEase", "Quad Ease"),
    ("cubicEase", "Cubic Ease"), ("circular", "Circular"), ("reboundIn", "Rebound In"), ("reboundOut", "Rebound Out"),
    ("flow1", "Flow 1"), ("flow2", "Flow 2"), ("flow3", "Flow 3"),
  ]
  /// A curve's title ("Ease In"), its stored name for one this build doesn't know.
  public static func title(_ kind: String?) -> String { presets.first { $0.kind == (kind ?? "linear") }?.title ?? kind ?? "Linear" }
  /// Whether a curve runs evenly (no curve): nil (an edit's from before Original eased, kept as it was made), Linear and
  /// the names this build doesn't know. Original eases into the next keyframe.
  public static func isEven(_ e: EditDocument.KeyframeEase?) -> Bool {
    guard let e else { return true }
    if let p = e.points, !p.isEmpty { return false }
    return !curved.contains(e.kind)
  }
  /// Whether a stretch runs a graph picked in Graphs (its block's mark): a curve other than Original, the default, which
  /// shows no mark.
  public static func picked(_ e: EditDocument.KeyframeEase?) -> Bool {
    guard let e, !isEven(e) else { return false }
    return e.kind != "original" || !(e.points?.isEmpty ?? true)
  }
  /// The curve a new keyframe `k`'s stretch runs: Original where it holds a place (what Original eases); none in a list
  /// from before Original eased (every keyframe saved with no curve), so an old edit keeps its even change on every
  /// stretch, or on a keyframe with no place (a sound's level, an effect's or filter's strength), which changes evenly.
  public static func newEase(in list: [EditDocument.Keyframe], for k: EditDocument.Keyframe) -> EditDocument.KeyframeEase? {
    guard k.x != nil || k.y != nil else { return nil }
    return !list.isEmpty && list.allSatisfy({ $0.ease == nil }) ? nil : EditDocument.KeyframeEase(kind: "original")
  }
  /// The names that aren't an even change.
  static let curved: Set<String> = Set(presets.map(\.kind)).subtracting(["linear"])

  /// The Flow curves' points (as Edit drags them).
  static let flows: [String: [[Double]]] = [
    "flow1": [[0.3, 0.1], [0.7, 0.9]],      // a soft S: slow, quick, slow
    "flow2": [[0.3, 0.6], [0.7, 0.4]],      // quick, a pause half way, quick
    "flow3": [[0.45, 0.05], [0.55, 0.95]],  // a sharp S: almost a jump half way
  ]

  /// How far through the change a named curve is `f` of the way through the stretch (f 0…1; 0 at 0 and 1 at 1, a
  /// Rebound going a little either side).
  public static func shape(_ kind: String, _ f: Double) -> Double {
    let f = min(1, max(0, f))
    switch kind {
    // Smooth sine ease-out curve.
    case "original": return sin(f * .pi / 2)
    case "easeIn": return 1 - cos(f * .pi / 2)
    case "easeOut": return sin(f * .pi / 2)
    case "ease": return (1 - cos(f * .pi)) / 2
    case "quadIn": return f * f
    case "quadOut": return 1 - (1 - f) * (1 - f)
    case "quadEase": return f < 0.5 ? 2 * f * f : 1 - pow(-2 * f + 2, 2) / 2
    case "cubicIn": return f * f * f
    case "cubicOut": return 1 - pow(1 - f, 3)
    case "cubicEase": return f < 0.5 ? 4 * f * f * f : 1 - pow(-2 * f + 2, 3) / 2
    case "circular": return f < 0.5 ? (1 - (1 - pow(2 * f, 2)).squareRoot()) / 2 : ((1 - pow(-2 * f + 2, 2)).squareRoot() + 1) / 2
    case "reboundIn": let c = 1.70158; return (c + 1) * f * f * f - c * f * f
    case "reboundOut": let c = 1.70158, g = f - 1; return 1 + (c + 1) * g * g * g + c * g * g
    default:
      if let p = flows[kind] { return through(p, f) }
      return f
    }
  }

  /// The points Edit starts a curve from: a Flow's own, the others' line at a third and two thirds of the way.
  public static func points(_ e: EditDocument.KeyframeEase) -> [[Double]] {
    if let p = e.points, !p.isEmpty, e.range == nil { return p }
    if e.range == nil, let p = flows[e.kind] { return p }
    return [1.0 / 3, 2.0 / 3].map { x in [x, (e.progress(x) * 10_000).rounded() / 10_000] }
  }

  /// Points kept tidy: numbers, x in order strictly inside 0…1 (one too near another goes, and the curve's own ends, which
  /// it always has), y within -0.5…1.5; at most 8.
  public static func tidy(_ points: [[Double]]) -> [[Double]] {
    var out: [[Double]] = []
    for p in points where p.count == 2 && p[0].isFinite && p[1].isFinite && p[0] > 0.005 && p[0] < 0.995 {
      let x = min(0.99, max(0.01, (p[0] * 10_000).rounded() / 10_000)), y = min(1.5, max(-0.5, (p[1] * 10_000).rounded() / 10_000))
      if out.contains(where: { abs($0[0] - x) < 0.02 }) { continue }
      out.append([x, y])
    }
    return Array(out.sorted { $0[0] < $1[0] }.prefix(most))
  }
  /// The most points a curve has on Edit.
  public static let most = 8

  /// A smooth line from (0, 0) through `points` (in order of x) to (1, 1) at `f`: a cubic through each point, its slope
  /// at each point the slope between its neighbours (Catmull-Rom), so it bends with the points and never jumps.
  public static func through(_ points: [[Double]], _ f: Double) -> Double {
    let p = [[0.0, 0.0]] + points.filter { $0.count == 2 } + [[1.0, 1.0]], f = min(1, max(0, f))
    guard let k = p.indices.dropFirst().first(where: { p[$0][0] >= f }) else { return 1 }
    let a = p[k - 1], b = p[k], span = b[0] - a[0]
    guard span > 1e-9 else { return b[1] }
    func slope(_ i: Int) -> Double {
      let l = p[max(0, i - 1)], r = p[min(p.count - 1, i + 1)]
      return r[0] - l[0] > 1e-9 ? (r[1] - l[1]) / (r[0] - l[0]) : 0
    }
    let s = (f - a[0]) / span, s2 = s * s, s3 = s2 * s
    let h00 = 2 * s3 - 3 * s2 + 1, h10 = s3 - 2 * s2 + s, h01 = -2 * s3 + 3 * s2, h11 = s3 - s2
    return h00 * a[1] + h10 * span * slope(k - 1) + h01 * b[1] + h11 * span * slope(k)
  }
}

extension EditDocument.KeyframeEase {
  /// The curve itself at `f` (0…1 of its whole time, before a `range` picks a part of it).
  func whole(_ f: Double) -> Double {
    if let p = points, !p.isEmpty { return KeyframeCurves.through(KeyframeCurves.tidy(p), f) }
    return KeyframeCurves.shape(kind, f)
  }
  /// This curve cut to the part of its own stretch from `lo` to `hi` (shares of it): what each side of a cut runs.
  public func cut(_ lo: Double, _ hi: Double) -> EditDocument.KeyframeEase {
    guard !KeyframeCurves.isEven(self) else { return self }
    let r = range ?? [0, 1], a = r[0] + (r[1] - r[0]) * lo, b = r[0] + (r[1] - r[0]) * hi
    var e = self
    e.range = [(a * 1_000_000).rounded() / 1_000_000, (b * 1_000_000).rounded() / 1_000_000]
    return e
  }
}
