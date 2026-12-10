import Foundation

/// The shape of a sound's Fade in and Fade out: a quarter sine. It holds up longer than a straight line and drops late,
/// where a straight fade-out thinned the sound out early. The saved video and the preview use it.
public enum FadeCurve {
  /// The gain at `x` (0…1) of the way from silence to full: sin(π/2·x). A fade-in's gain is this of the share passed,
  /// a fade-out's this of the share left (cos(π/2·x) of the share passed).
  public static func gain(_ x: Double) -> Double { x <= 0 ? 0 : x >= 1 ? 1 : sin(.pi / 2 * x) }
}
