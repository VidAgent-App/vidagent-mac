// Where the playhead comes to rest: on a frame of the edit, so what's done at it (Split, Freeze, a picture, sound, text
// or effect added there) lands on a frame. While a drag or a glide moves it, it goes smoothly; it's put on a frame
// when it stops.
import Foundation

extension TimelineCut {
  /// The playhead at rest near `t`: the start of the frame nearest it, unless it's on a cut, the start or the end (within a
  /// thousandth), where it stays, so a playhead caught on a cut that isn't on a frame still splits there.
  public func playheadAtRest(_ t: Double) -> Double {
    guard t.isFinite, t > 0.0005 else { return max(0, t.isFinite ? t : 0) }
    let marks = starts + [duration, videoLength]
    if marks.contains(where: { abs($0 - t) < 0.001 }) { return t }
    let f = frameStartEdge((t * Double(fps)).rounded())
    return min(f, videoLength)
  }
}
