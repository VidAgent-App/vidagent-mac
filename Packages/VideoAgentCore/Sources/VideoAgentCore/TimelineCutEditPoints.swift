// Jump to the previous or next cut (↑ and ↓ on the keyboard).
import Foundation

extension TimelineCut {
  /// The moments ↑ and ↓ stop at, in order, each once: the video's start and end, each cut between clips on the main
  /// track, and the start and end of each text, sticker, sound and overlay clip, within the video.
  public var editPoints: [Double] {
    let end = videoLength
    var all = [0, end] + starts.dropFirst() + [duration]
    all += texts.flatMap { [$0.from, $0.to] } + overlays.flatMap { [$0.from, $0.to] }
    all += tracks.flatMap { [$0.from, $0.to] } + clipOverlays.flatMap { [$0.from, $0.to] }
    // (each exactly where it is, not rounded: a cut after a sped-up clip isn't on a millisecond, and the playhead put a hair
    // before it would be on the clip before; moments within a millisecond and a half of each other are one stop, the first)
    var out: [Double] = []
    for t in all.filter({ $0 >= -0.0005 && $0 <= end + 0.0005 }).sorted() where out.last.map({ t - $0 > 0.0015 }) ?? true {
      out.append(min(max(0, t), end))
    }
    return out
  }

  /// The edit point (editPoints) nearest before `t` (`forward` false) or after it: one at `t` itself, within a millisecond
  /// and a half, doesn't count, so a press from a cut goes on to the next. Nil when there's none that way (the playhead at
  /// the start or the end).
  public func editPoint(from t: Double, forward: Bool) -> Double? {
    let points = editPoints
    return forward ? points.first { $0 > t + 0.0015 } : points.last { $0 < t - 0.0015 }
  }
}
