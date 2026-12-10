// A layer turned by its corner handle or two fingers catches straight: within a couple of degrees of 0°, 90°, 180° or
// 270° it sits exactly on it, so a picture stretched to fill ends straight.
import Foundation

public enum TurnCatch {
  /// How near a right angle a turn catches on it, in degrees.
  public static let reach = 2.0
  /// `degrees` on the nearest right angle when it's within `reach` of it, else as it is.
  public static func caught(_ degrees: Double) -> Double {
    guard degrees.isFinite else { return degrees }
    let right = (degrees / 90).rounded() * 90
    return abs(degrees - right) < reach ? right : degrees
  }
  /// Whether `degrees` is on a right angle (so the box can tick and show it once as it catches).
  public static func isCaught(_ degrees: Double) -> Bool { degrees.isFinite && abs(degrees - (degrees / 90).rounded() * 90) < reach }
}
