// Delete everything before or after the playhead in a clip (Q and W), from the keyboard. Each is Split then Delete in
// one step, so everything those two do to the footage and what sits on it is the same.
import Foundation

extension TimelineCut {
  /// Piece `i` from its start up to timeline time `t` taken out (Q), or from `t` to its end (W, `before` false), and what
  /// follows closes up, as Split at `t` then Delete of that part would: texts, stickers, effects and sound effects on the
  /// part taken out go with it, those after move up with their footage, music and voice-over stay put. A transition into
  /// the clip stays on it (its first frame is now another, the cut before it the same cut), and a photo's push-in stays as
  /// it was (a trim's way: a split holds each half still). False when `t` isn't at least
  /// the shortest length inside the piece from both its ends (nothing would be left on one side).
  @discardableResult
  public mutating func deleteSide(_ i: Int, at t: Double, before: Bool) -> Bool {
    guard pieces.indices.contains(i) else { return false }
    let into = t - starts[i]
    guard into >= Self.shortest, pieces[i].length - into >= Self.shortest, index(at: t) == i else { return false }
    let tok = pieces[i].token
    let transition = pieces[i].transition, transitionOrigin = pieces[i].transitionOrigin, pushIn = pieces[i].pushIn
    guard split(at: t), pieces.count > i + 1 else { return false }
    guard delete(before ? i : i + 1) else { return false }
    if before {
      pieces[i].token = tok
      pieces[i].transition = transition
      pieces[i].transitionOrigin = transitionOrigin
    }
    pieces[i].pushIn = pushIn                          // (a photo pushing in goes on doing so: a split stops it, a trim doesn't)
    return true
  }

  /// Trims audio track `i` by removing the side before (`Q`) or after (`W`) playhead `t` in one step.
  @discardableResult
  public mutating func deleteTrackSide(_ i: Int, at t: Double, before: Bool) -> Bool {
    guard tracks.indices.contains(i), t > tracks[i].from + Self.shortest - 1e-9, t < tracks[i].to - Self.shortest + 1e-9 else { return false }
    let origMark = tracks[i].mark, origTok = tracks[i].token
    let origIn = tracks[i].fadeInMs, origOut = tracks[i].fadeOutMs
    let beforeCount = tracks.count
    guard splitTrack(i, at: t), tracks.count == beforeCount + 1 else { return false }
    deleteTrack(before ? i : i + 1)
    if before && tracks.indices.contains(i) {
      tracks[i].mark = origMark
      tracks[i].token = origTok
    }
    // (a trim keeps the fade its sound had at the end that's kept, as dragging that edge does: the split's "no fade at
    // the cut" is for two halves that play as one, and here one of them is gone)
    if tracks.indices.contains(i) {
      setTrackFade(i, in: before ? origIn : tracks[i].fadeInMs, out: before ? tracks[i].fadeOutMs : origOut)
    }
    return true
  }

  /// Trims clip overlay `i` by removing the side before (`Q`) or after (`W`) playhead `t` in one step.
  @discardableResult
  public mutating func deleteClipOverlaySide(_ i: Int, at t: Double, before: Bool) -> Bool {
    guard clipOverlays.indices.contains(i), t > clipOverlays[i].from + Self.shortest - 1e-9, t < clipOverlays[i].to - Self.shortest + 1e-9 else { return false }
    let origTag = clipOverlays[i].tag, origTok = clipOverlays[i].token
    guard let right = splitClipOverlay(i, at: t) else { return false }
    let rightTag = clipOverlays[right].tag
    guard deleteClipOverlay(before ? i : right) else { return false }
    if before, let j = clipOverlays.indices.first(where: { clipOverlays[$0].tag == rightTag }) {
      clipOverlays[j].tag = origTag
      clipOverlays[j].token = origTok
    }
    return true
  }

  /// Trims text block `i` by removing the side before (`Q`) or after (`W`) playhead `t` in one step.
  @discardableResult
  public mutating func deleteTextSide(_ i: Int, at t: Double, before: Bool) -> Bool {
    guard texts.indices.contains(i), t > texts[i].from + Self.shortest - 1e-9, t < texts[i].to - Self.shortest + 1e-9 else { return false }
    guard let right = splitText(i, at: t) else { return false }
    return deleteText(before ? i : right)
  }

  /// Trims sticker/shape overlay `i` by removing the side before (`Q`) or after (`W`) playhead `t` in one step.
  @discardableResult
  public mutating func deleteOverlaySide(_ i: Int, at t: Double, before: Bool) -> Bool {
    guard overlays.indices.contains(i), t > overlays[i].from + Self.shortest - 1e-9, t < overlays[i].to - Self.shortest + 1e-9 else { return false }
    guard let right = splitOverlay(i, at: t) else { return false }
    return deleteOverlay(before ? i : right)
  }

  /// Trims filter/adjustment block `i` by removing the side before (`Q`) or after (`W`) playhead `t` in one step.
  @discardableResult
  public mutating func deleteFilterBlockSide(_ i: Int, at t: Double, before: Bool) -> Bool {
    guard filterBlocks.indices.contains(i), t > filterBlocks[i].from + Self.shortest - 1e-9, t < filterBlocks[i].to - Self.shortest + 1e-9 else { return false }
    guard let right = splitFilterBlock(i, at: t) else { return false }
    return deleteFilterBlock(before ? i : right)
  }

  /// Trims standalone effect block `i` by removing the side before (`Q`) or after (`W`) playhead `t` in one step.
  @discardableResult
  public mutating func deleteEffectBlockSide(_ i: Int, at t: Double, before: Bool) -> Bool {
    guard creatorEffects.indices.contains(i), t > creatorEffects[i].from + Self.shortest - 1e-9, t < creatorEffects[i].to - Self.shortest + 1e-9 else { return false }
    guard let right = splitEffectBlock(i, at: t) else { return false }
    return deleteEffect(before ? i : right)
  }
}
