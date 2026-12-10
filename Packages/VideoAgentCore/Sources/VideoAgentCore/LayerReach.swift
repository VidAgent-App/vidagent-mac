import CoreGraphics

/// How far a text, a sticker or an overlay clip can be dragged on the preview: until it's wholly off the frame and no
/// further, so it can be moved (and keyframed) right out of the picture to fly in or out from there. Its block on the
/// lane still picks it there, and Basic's Reset brings it back. Never past ±`TimelineCut.largestZoom` frames: far
/// enough for an overlay grown to 50 times the frame to put any part of itself in the middle.
public enum LayerReach {
  /// `x`, `y`: its middle as shares of the frame (0…1 inside it); `box`: its size on the frame, in the frame's points;
  /// `frame`: the frame's size. Its middle kept within half its diagonal (so turned any way it's still wholly out) and a
  /// little more (2% of the frame's width) past each edge, and never less than a quarter of the frame.
  public static func clamped(x: Double, y: Double, box: CGSize, frame: CGSize) -> (x: Double, y: Double) {
    let fw = max(1, Double(frame.width)), fh = max(1, Double(frame.height))
    let half = 0.5 * (Double(box.width * box.width + box.height * box.height)).squareRoot() + 0.02 * fw
    // (never less than the quarter frame past each edge a text and a sticker always had: one shrunk to nothing on its
    // keyframes still goes as far as it did)
    let hx = max(0.25, half / fw), hy = max(0.25, half / fh)
    let most = TimelineCut.largestZoom
    return (min(min(most, 1 + hx), max(max(-most, -hx), x)), min(min(most, 1 + hy), max(max(-most, -hy), y)))
  }
}
