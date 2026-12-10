// Smooth slow-mo: where a clip plays slower than normal, frames are made between the footage's own, so it glides
// instead of holding each frame. Saved on the piece as `smooth` (EditDocument.Piece.smoothing). Made in the saved
// video, as Video quality's Optical flow is (Renderer: the frame processor, FrameBetween, for Better quality; the blend
// for Faster process and where the processor isn't supported); the editor's preview shows the footage's own frames.
import Foundation

public enum SmoothSlowMo: String, Codable, Sendable, CaseIterable {
  /// "Faster process": the two frames either side mixed by how far between them the moment falls.
  case blend
  /// "Better quality": the frame made by following how everything in the two moves (VideoToolbox's frame rate
  /// conversion), the blend where it isn't supported.
  case flow

  public var title: String { self == .blend ? "Faster process" : "Better quality" }
}
