// Several overlays at once. The edit's list of overlays is back to front, and the lane shows it as rows under the main
// track, the lower the row the further in front (TimelineCut.clipOverlayRows): of two that show together, the one drawn
// in front is always the lower block. Changing which is in front: a selected block held and dragged up or down to
// another row (TimelineEditorModel.dragClipOverlay), or Layers, which opens Arrange layers across kinds
// (TimelineLayers.swift: the texts, stickers, overlays, effects and filter blocks showing at the playhead). Each change
// is one undo step. A block slid or trimmed keeps its row while that has room where it now is, and otherwise takes the
// next row down (TimelineCut.settleClipOverlay); slowed in Speed, the same when the panel closes. The most that show
// together is TimelineCut.clipOverlaysAtOnce (twelve), of them TimelineCut.clipOverlayVideosAtOnce videos (also
// twelve): adding, duplicating, sliding or trimming one into a moment that's
// already full is refused with a note, and nothing changes. An overlay is followed by its own name
// (ClipOverlayItem.tag) as its place in the order changes: the selection, its block on the lane, its view and its
// player on the preview.
import SwiftUI
import VideoAgentCore

extension TimelineEditorModel {
  /// What's said when one more overlay would show than can at once: this device's numbers.
  static var clipOverlayLimitNote: String {
    let all = TimelineCut.clipOverlaysAtOnce, videos = TimelineCut.clipOverlayVideosAtOnce
    return videos >= all ? "Up to \(all) overlays can show at the same time"
                         : "Up to \(all) overlays can show at the same time, \(videos) of them videos"
  }

  /// Where the overlay with this name is in the order now, nil when it's gone.
  func clipOverlayIndex(tag: Int) -> Int? { cut.clipOverlays.firstIndex { $0.tag.value == tag } }

  /// The selected overlay's name, to find it again after the order changes.
  var selectedClipOverlayTag: Int? {
    guard let j = selectedClipOverlay, cut.clipOverlays.indices.contains(j) else { return nil }
    return cut.clipOverlays[j].tag.value
  }

  /// The overlays front-most first, as Layers lists them: their places in the order.
  var clipOverlaysFrontFirst: [Int] { Array(cut.clipOverlays.indices.reversed()) }

  /// Speed's panel opened on the selected overlay: which one, so it's given its row when the panel closes.
  func beginClipOverlaySpeed() {
    clipOverlaySpeeding = selectedClipOverlayTag
    clipOverlaySpeedStart = cut
    beginPanel("Speed")
  }
  /// Speed's panel closing. Slowed, the overlay runs longer, as if its end were dragged out: it keeps its row while that
  /// has room and otherwise takes the next row down, the other blocks staying put, as a trim does. Part of the panel's
  /// one undo step. (Not while the ruler moves: the panel works out each tick from the cut it opened on.)
  func endClipOverlaySpeed() {
    let wasSpeeding = clipOverlaySpeeding != nil || clipOverlaySpeedStart != nil
    defer {
      clipOverlaySpeeding = nil
      clipOverlaySpeedStart = nil
      if wasSpeeding { endPanel("Speed") }
    }
    let order = { (c: TimelineCut) in c.clipOverlays.map(\.tag.value) }
    // (against the cut the panel opened on: a curve's point dragged on the way took its own undo step and started the
    // panel's again, and what it lengthened is settled here too)
    guard let tag = clipOverlaySpeeding, let base = clipOverlaySpeedStart ?? panelStart, let j = clipOverlayIndex(tag: tag), order(base) == order(cut) else { return }
    var next = cut
    let at = next.settleClipOverlay(j, from: base)
    guard order(next) != order(cut) else { return }
    setCut(next)
    if selectedClipOverlay == j { selectedClipOverlay = at }
  }
}
