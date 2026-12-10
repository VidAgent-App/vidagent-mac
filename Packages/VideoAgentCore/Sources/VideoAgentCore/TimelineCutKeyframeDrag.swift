// A keyframe dragged along what it's on to retime it: a diamond on the selected clip, photo, overlay or effect block is
// picked up and slides along it between its neighbours, one frame of the timeline from each, and no further than its
// ends. Its values and its ease go with it; only its moment changes, on its owner's own clock (a clip's footage second,
// an overlay's, an effect block's own time), so a trim, a split or a speed change afterwards treats it as any other
// keyframe. Only a keyframe the owner shows can be dragged (a trim's hidden ones stay where they are). The editor makes
// the drag one undo step ("Move keyframe") and catches it on the playhead and the cuts (TimelineKeyframeDrag.swift).
import Foundation

extension TimelineCut {
  /// What a keyframe is on, for dragging it.
  public enum KeyframeOwner: Equatable, Hashable, Sendable {
    /// A clip or photo on the main track, by its place.
    case piece(Int)
    /// A video or photo on the overlay lane.
    case clipOverlay(Int)
    /// An effect block on the effects lane.
    case effect(Int)
    case text(Int)
    /// A sticker or a drawing.
    case sticker(Int)
    case track(Int)
  }

  /// The closest two keyframes can be dragged together, timeline seconds: a frame at 30 fps.
  public static let keyframeGap = 1.0 / 30

  /// Where `owner` is on the timeline, nil when it isn't in the cut.
  public func keyframeSpan(_ owner: KeyframeOwner) -> ClosedRange<Double>? {
    switch owner {
    case .piece(let i): return pieces.indices.contains(i) ? starts[i]...(starts[i] + pieces[i].length) : nil
    case .clipOverlay(let j): return clipOverlays.indices.contains(j) ? clipOverlays[j].from...max(clipOverlays[j].from, clipOverlays[j].to) : nil
    case .effect(let j): return creatorEffects.indices.contains(j) ? creatorEffects[j].from...max(creatorEffects[j].from, creatorEffects[j].to) : nil
    case .text(let j): return texts.indices.contains(j) ? texts[j].from...max(texts[j].from, texts[j].to) : nil
    case .sticker(let j): return overlays.indices.contains(j) ? overlays[j].from...max(overlays[j].from, overlays[j].to) : nil
    case .track(let j): return tracks.indices.contains(j) ? tracks[j].from...max(tracks[j].from, tracks[j].to) : nil
    }
  }

  /// Where each keyframe `owner` shows sits on the timeline, with its place in the owner's list.
  public func keyframeTimes(_ owner: KeyframeOwner) -> [(index: Int, time: Double)] {
    switch owner {
    case .piece(let i): return keyframeTimes(i)
    case .clipOverlay(let j): return clipOverlayKeyframeTimes(j)
    case .effect(let j): return effectKeyframeTimes(j)
    case .text, .sticker: return layerKeyframeTimes(owner)
    case .track(let j): return trackKeyframeTimes(j)
    }
  }

  /// The owner's keyframes, as they're kept.
  public func keyframes(_ owner: KeyframeOwner) -> [EditDocument.Keyframe] {
    switch owner {
    case .piece(let i): return pieces.indices.contains(i) ? pieces[i].keyframes : []
    case .clipOverlay(let j): return clipOverlays.indices.contains(j) ? clipOverlays[j].keyframes : []
    case .effect(let j): return creatorEffects.indices.contains(j) ? creatorEffects[j].keyframes ?? [] : []
    case .text(let j): return texts.indices.contains(j) ? texts[j].keyframes : []
    case .sticker(let j): return overlays.indices.contains(j) ? overlays[j].keyframes : []
    case .track(let j): return tracks.indices.contains(j) ? tracks[j].keyframes : []
    }
  }

  /// The moment on the owner's own clock at timeline second `t` (kept on it).
  func ownKeyframeTime(_ owner: KeyframeOwner, at t: Double) -> Double {
    switch owner {
    case .piece(let i): return keyframeTime(i, at: t)
    case .clipOverlay(let j): return clipOverlayKeyframeTime(j, at: t)
    case .effect(let j): return effectKeyframeTime(j, at: t)
    case .text, .sticker: return layerKeyframeTime(owner, at: t)
    case .track(let j): return trackKeyframeTime(j, at: t)
    }
  }

  /// The owner's keyframes set as given.
  public mutating func setKeyframeList(_ owner: KeyframeOwner, _ list: [EditDocument.Keyframe]) {
    switch owner {
    case .piece(let i): pieces[i].keyframes = list
    case .clipOverlay(let j): clipOverlays[j].keyframes = list
    case .effect(let j): creatorEffects[j].keyframes = list.isEmpty ? nil : list
    case .text(let j): texts[j].keyframes = list
    case .sticker(let j): overlays[j].keyframes = list
    case .track(let j): tracks[j].keyframes = list
    }
  }

  /// Where keyframe `k` of `owner` can be dragged to on the timeline: between the keyframes either side of it that the
  /// owner shows, a frame from each (keyframeGap), within the owner. Nil when it isn't one the owner shows, or there's
  /// no room to move it.
  public func keyframeDragRange(_ owner: KeyframeOwner, _ k: Int) -> ClosedRange<Double>? {
    guard let span = keyframeSpan(owner) else { return nil }
    let times = keyframeTimes(owner)
    guard let here = times.first(where: { $0.index == k })?.time else { return nil }
    let others = times.filter { $0.index != k }.map(\.time)
    let lo = others.filter { $0 < here }.max().map { $0 + Self.keyframeGap } ?? span.lowerBound
    let hi = others.filter { $0 > here }.min().map { $0 - Self.keyframeGap } ?? span.upperBound
    // (two at one moment of the timeline, as a reversed or fast clip can give: neither side has room)
    guard lo <= hi, !others.contains(where: { abs($0 - here) < 1e-9 }) else { return nil }
    return max(span.lowerBound, lo)...min(span.upperBound, hi)
  }

  /// Keyframe `k` of `owner` moved to timeline second `t` (kept within keyframeDragRange): the same values and ease at a
  /// new moment. Its new place in the owner's list, which is its old one (it stays between its neighbours); nil when it
  /// can't move, or comes to where it was.
  @discardableResult
  public mutating func moveKeyframe(_ owner: KeyframeOwner, _ k: Int, to t: Double) -> Int? {
    guard t.isFinite, let range = keyframeDragRange(owner, k) else { return nil }
    var list = keyframes(owner)
    guard list.indices.contains(k) else { return nil }
    let s = ownKeyframeTime(owner, at: min(range.upperBound, max(range.lowerBound, t)))
    guard abs(s - list[k].t) >= Keyframes.same else { return nil }
    // (another keyframe on that moment of the owner's own clock, as a very fast clip can give: no move)
    guard !list.indices.contains(where: { $0 != k && abs(list[$0].t - s) < Keyframes.same }) else { return nil }
    list[k].t = s
    list[k].auto = nil
    list = Keyframes.tidy(list)
    setKeyframeList(owner, list)
    return Keyframes.index(list, at: s)
  }
}
