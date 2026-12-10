// A keyframe dragged along what it's on to retime it.
// - On the selected clip or photo, a diamond held for a quarter of a second is picked up (a tick) and slides along the
//   clip as the pointer moves, between its neighbours, a frame from each. The playhead and the preview follow it, so the
//   picture shows the frame the change now happens on, and the diamond stays gold under the playhead.
// - On a selected overlay or effect block, which a drag already moves, a drag that starts on one of its diamonds takes
//   the diamond instead of the block.
// - It catches, with a tick and the snap line, on where the playhead was when it was picked up and on the cuts.
// - One undo step, "Move keyframe"; none when it's let go where it was.
import SwiftUI
import VideoAgentCore

/// The keyframe being dragged: what it's on, its place in that's list, the cut when it was picked up, where it was then
/// (timeline seconds) and where the playhead was.
struct KeyframeDragging {
  let owner: TimelineCut.KeyframeOwner
  let index: Int
  let base: TimelineCut
  let from: Double
  let playhead: Double
}

extension TimelineEditorModel {
  /// How near a diamond a press has to land to take it, in points either side of its middle.
  static let keyframeGrabReach: CGFloat = 14

  /// The keyframe of `owner` whose diamond is nearest `offset` points from the owner's leading edge on the strip, within
  /// reach; nil for none.
  func keyframeGrab(_ owner: TimelineCut.KeyframeOwner, atOffset offset: CGFloat) -> Int? {
    guard let span = cut.keyframeSpan(owner) else { return nil }
    let near = cut.keyframeTimes(owner).map { ($0.index, abs(CGFloat(($0.time - span.lowerBound) * pps) - offset)) }.min { $0.1 < $1.1 }
    return near.flatMap { $0.1 <= Self.keyframeGrabReach ? $0.0 : nil }
  }

  /// Keyframe `k` of `owner` picked up: false when it can't move (no room between its neighbours).
  @discardableResult
  func beginKeyframeDrag(_ owner: TimelineCut.KeyframeOwner, _ k: Int) -> Bool {
    if isInlineKeyframeOwnerLocked(owner) { return false }
    // (a drag the system cancelled before it ended: its own step first)
    if keyframeDragging != nil { endKeyframeDrag() }
    guard cut.keyframeDragRange(owner, k) != nil,
          let here = cut.keyframeTimes(owner).first(where: { $0.index == k })?.time else { return false }
    pause()
    settlePanel()
    keyframeDragging = KeyframeDragging(owner: owner, index: k, base: cut, from: here, playhead: time)
    scrub(to: here)
    redraw()
    return true
  }

  /// The keyframe being dragged moved `seconds` along the timeline from where it was picked up, caught on the playhead
  /// it was picked up at and the cuts; the playhead and the preview follow it.
  func dragKeyframe(by seconds: Double) {
    guard let d = keyframeDragging, let span = d.base.keyframeSpan(d.owner), let range = d.base.keyframeDragRange(d.owner, d.index) else { return }
    // (kept between its neighbours first, and caught only where it can go, so the snap line is where it is)
    let aim = min(range.upperBound, max(range.lowerBound, d.from + seconds))
    let points = ([d.playhead, span.lowerBound, span.upperBound] + d.base.starts + [d.base.duration]).filter { range.contains($0) }
    var next = d.base
    next.moveKeyframe(d.owner, d.index, to: aim + snapShift([aim], to: points))
    setCut(next)
    if let now = next.keyframeTimes(d.owner).first(where: { $0.index == d.index })?.time { scrub(to: now) }
    redraw()
  }

  /// The dragged keyframe let go: one undo step, none when it's where it was. False when none was being dragged.
  @discardableResult
  func endKeyframeDrag() -> Bool {
    blockDragStart = nil
    guard let d = keyframeDragging else { return false }
    keyframeDragging = nil
    finishDrag()
    recordStep(from: d.base, name: "Move keyframe")
    rebasePanel()
    switch d.owner { case .piece, .track: remix(); default: break }
    return true
  }

  /// A drag on a selected block (an overlay, an effect): true when it's a keyframe's, which it moves (taken when the drag
  /// begins on one of the block's diamonds, `startOffset` points from its leading edge); false for the block's own.
  /// `start`: where the drag began on the strip, which tells one drag from the next (one the system cancelled never ends).
  func blockKeyframeDrag(_ owner: TimelineCut.KeyframeOwner, selected: Bool, start: CGPoint, startOffset: CGFloat, translation: CGFloat) -> Bool {
    if blockDragStart != start {
      if keyframeDragging != nil { endKeyframeDrag() }       // (a cancelled one's)
      blockDragStart = start
      if selected, let k = keyframeGrab(owner, atOffset: startOffset) { beginKeyframeDrag(owner, k) }
    }
    guard let d = keyframeDragging, d.owner == owner else { return false }
    dragKeyframe(by: Double(translation) / pps)
    return true
  }
}
