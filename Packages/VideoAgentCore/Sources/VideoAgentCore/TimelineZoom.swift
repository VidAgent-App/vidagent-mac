import Foundation

/// How far the timeline editor is zoomed in, in points per second, and each way it changes: a pinch on the clips, the
/// Mac's zoom keys (⌘= in, ⌘- out, ⇧Z the whole video), and a scroll with ⌘ held (a mouse has no pinch). The playhead
/// stays in the middle of the strip, so every zoom is about the playhead.
public enum TimelineZoom {
  /// As far out and in as it goes: in far enough that a frame at 30 fps is 40 points wide, to trim a piece to one
  /// frame.
  public static let range: ClosedRange<Double> = 8...1200
  /// The desktop timeline's limits: it starts at its left edge and scrolls, and a long project has to fit across it, so
  /// it goes out much further. 1 is as far as the desktop's drag sums allow (they divide by no less than 1 point a second).
  public static let desktopRange: ClosedRange<Double> = 1...1200
  /// One press of ⌘= or ⌘-: half as near again, or two thirds as near.
  public static let keyStep = 1.5
  /// How many points of scrolling with ⌘ held zoom in (or out) by e, about 1.6×: a mouse wheel's click (some 10 points)
  /// is about 5%, a long two-finger swipe a few times.
  public static let scrollPoints = 200.0
  /// The room left each side when the whole video is fitted.
  public static let fitMargin = 24.0

  public static func clamped(_ pps: Double) -> Double { min(range.upperBound, max(range.lowerBound, pps)) }
  /// The same, inside limits of the caller's choosing.
  public static func clamped(_ pps: Double, in r: ClosedRange<Double>) -> Double { min(r.upperBound, max(r.lowerBound, pps)) }

  /// The ruler's marks between timeline seconds `lo` and `hi` at `pps`: every so often, at least 56 points apart; zoomed
  /// in past half a second, every 1, 2, 5 or 10 frames of the edit (`fps`) from each whole second. A whole second reads
  /// as its clock ("00:01"), a frame mark as its frame in that second ("15f").
  public struct Mark: Equatable, Sendable { public let t: Double; public let label: String }
  public static func marks(from lo: Double, to hi: Double, pps: Double, fps: Int) -> [Mark] {
    guard pps > 0, hi >= lo, lo.isFinite, hi.isFinite else { return [] }
    let r = max(1, fps), lo = max(0, lo)
    func clock(_ s: Int) -> String { String(format: "%02d:%02d", s / 60, s % 60) }
    if let step = [1, 2, 5, 10].first(where: { Double($0) / Double(r) < 0.5 && Double($0) / Double(r) * pps >= 56 }) {
      var out: [Mark] = []
      for s in Int(lo.rounded(.down))...Int(hi.rounded(.down)) {
        // (not one closer to the next second than half a step: at 24 or 25, every 10 leaves 20f by the next second's clock)
        for f in stride(from: 0, to: r, by: step) where f == 0 || Double(r - f) >= Double(step) / 2 {
          let t = Double(s) + Double(f) / Double(r)
          if t >= lo - 1e-9 && t <= hi + 1e-9 { out.append(Mark(t: t, label: f == 0 ? clock(s) : "\(f)f")) }
        }
      }
      return out
    }
    let every = [0.5, 1, 2, 5, 10, 30, 60].first { $0 * pps >= 56 } ?? 120
    let first = Int((lo / every).rounded(.down)), last = Int((hi / every).rounded(.down))
    guard first <= last else { return [] }
    return (first...last).map { k in
      let t = Double(k) * every
      let whole = abs(t - t.rounded()) < 1e-9
      return Mark(t: t, label: whole ? clock(Int(t.rounded())) : "\(Int(((t - t.rounded(.down)) * Double(r)).rounded()))f")
    }
  }

  /// A pinch: the zoom when it began times how far the fingers have spread.
  public static func pinched(from start: Double, magnification: Double, range r: ClosedRange<Double> = TimelineZoom.range) -> Double {
    clamped(start * magnification, in: r)
  }

  /// ⌘= (`in`) or ⌘-: one step.
  public static func stepped(_ pps: Double, in zoomIn: Bool, range r: ClosedRange<Double> = TimelineZoom.range) -> Double {
    clamped(zoomIn ? pps * keyStep : pps / keyStep, in: r)
  }

  /// A scroll with ⌘ held, `points` along it: towards the content's end (right, or down) zooms in.
  public static func scrolled(_ pps: Double, by points: Double, range r: ClosedRange<Double> = TimelineZoom.range) -> Double {
    clamped(pps * exp(points / scrollPoints), in: r)
  }

  /// ⇧Z: near enough that the whole video is on the strip wherever the playhead is (half the strip each side of it, less a
  /// margin); not past `range`, so a long video fits as far as the zoom goes out.
  public static func fit(length: Double, width: Double) -> Double {
    guard length > 0, width > 0 else { return clamped(60) }
    return clamped(max(1, width / 2 - fitMargin) / length)
  }

  /// ⇧Z on a timeline that starts at its left edge and scrolls: the whole content between the `leading` margin and
  /// `trailing` points short of the right edge, so it takes up nearly the whole width.
  public static func fitLeftAnchored(length: Double, width: Double, leading: Double, trailing: Double,
                                     range r: ClosedRange<Double> = TimelineZoom.range) -> Double {
    guard length > 0, width > 0 else { return clamped(60, in: r) }
    return clamped(max(1, width - leading - trailing) / length, in: r)
  }
}
