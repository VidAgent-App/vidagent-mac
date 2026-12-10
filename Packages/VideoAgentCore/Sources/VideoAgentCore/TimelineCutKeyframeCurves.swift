// Graphs on the timeline editor's keyframes: a curve picked for the stretch between two keyframes the playhead is in, on
// whatever has keyframes (TimelineCut.KeyframeOwner):
// - A curve belongs to one stretch, from a keyframe to the next as they play. With the playhead between two keyframes
//   it's theirs; on a keyframe (within half a frame), the one starting there; before the first, the first; on or after
//   the last, the last. A thing with fewer than two keyframes showing has no stretch.
// - The curve is kept on the keyframe the stretch starts at on the owner's own clock (the earlier moment of its footage:
//   on a reversed clip the later one as it plays), and runs from it to the next on that clock.
// - Original (a new keyframe's: the place slowing into the next keyframe) saves as "original"; Linear as "linear", the
//   even change; no curve (an edit's from before Original eased) is even too, its tile Linear.
import Foundation

extension TimelineCut {
  /// The keyframe of `owner` whose curve runs the stretch the playhead at `t` is in, nil when it shows fewer than two.
  public func keyframeStretch(_ owner: KeyframeOwner, at t: Double) -> Int? {
    let times = keyframeTimes(owner).sorted { $0.time < $1.time }
    guard times.count >= 2 else { return nil }
    // (on a keyframe: exactly there)
    let at = times.first(where: { abs($0.time - t) <= Self.onKeyframe })?.time ?? t
    let k = times.indices.dropLast().last(where: { times[$0].time <= at }) ?? 0
    // (the curve is the earlier one's on the owner's clock: the one with the lower place in its list)
    return min(times[k].index, times[k + 1].index)
  }
  public func keyframeStretch(_ i: Int, at t: Double) -> Int? { keyframeStretch(.piece(i), at: t) }

  /// The curve of the stretch the playhead at `t` is in (nil: an even change, or no stretch).
  public func keyframeCurve(_ owner: KeyframeOwner, at t: Double) -> EditDocument.KeyframeEase? {
    keyframeStretch(owner, at: t).flatMap { keyframes(owner)[$0].ease }
  }

  /// Whether any of the stretches `owner` shows runs a curve (the "Graphs" mark on its block).
  public func hasKeyframeCurves(_ owner: KeyframeOwner) -> Bool {
    let list = keyframes(owner), shown = keyframeTimes(owner).map(\.index).sorted()
    // (a stretch's curve is on its earlier keyframe: every shown one but the last on the owner's clock)
    return shown.dropLast().contains { KeyframeCurves.picked(list[$0].ease) }
  }

  /// The curve `e` set on the stretch the playhead at `t` is in. False when there's no stretch, or it's that curve
  /// already.
  @discardableResult
  public mutating func setKeyframeCurve(_ owner: KeyframeOwner, _ e: EditDocument.KeyframeEase?, at t: Double) -> Bool {
    guard let k = keyframeStretch(owner, at: t) else { return false }
    var list = keyframes(owner)
    var next = e
    if var n = next {
      n.points = n.points.map(KeyframeCurves.tidy).flatMap { $0.isEmpty ? nil : $0 }
      if n.range == [0, 1] { n.range = nil }
      next = n
    }
    guard list[k].ease != next else { return false }
    list[k].ease = next
    setKeyframeList(owner, Keyframes.tidy(list))
    return true
  }
  @discardableResult
  public mutating func setKeyframeCurve(_ i: Int, _ e: EditDocument.KeyframeEase?, at t: Double) -> Bool { setKeyframeCurve(.piece(i), e, at: t) }

  /// Where the playhead at `t` is along the curve of the stretch it's in, 0…1 of its time on the owner's clock (Edit's
  /// upright line; a reversed clip's goes from right to left as it plays), nil for none.
  public func keyframeStretchShare(_ owner: KeyframeOwner, at t: Double) -> Double? {
    guard let k = keyframeStretch(owner, at: t) else { return nil }
    let list = keyframes(owner)
    guard list.indices.contains(k + 1), list[k + 1].t - list[k].t > 1e-9 else { return nil }
    return min(1, max(0, (ownKeyframeTime(owner, at: t) - list[k].t) / (list[k + 1].t - list[k].t)))
  }
  /// Where the stretch the playhead at `t` is in sits on the timeline, as it plays.
  public func keyframeStretchSpan(_ owner: KeyframeOwner, at t: Double) -> ClosedRange<Double>? {
    guard let k = keyframeStretch(owner, at: t) else { return nil }
    let times = keyframeTimes(owner)
    guard let a = times.first(where: { $0.index == k })?.time, let b = times.first(where: { $0.index == k + 1 })?.time else { return nil }
    return min(a, b)...max(a, b)
  }

  /// The timeline second the stretch the playhead at `t` is in reaches `f` of the way along its curve's time (a tap on
  /// Edit's graph moves the playhead there), nil for none.
  public func keyframeStretchTime(_ owner: KeyframeOwner, at t: Double, share f: Double) -> Double? {
    guard let k = keyframeStretch(owner, at: t) else { return nil }
    let list = keyframes(owner)
    guard list.indices.contains(k + 1) else { return nil }
    let s = list[k].t + (list[k + 1].t - list[k].t) * min(1, max(0, f))
    switch owner {
    case .piece(let i):
      let p = pieces[i]
      return starts[i] + min(p.length, max(0, p.footageMap().timeline(s)))
    case .clipOverlay(let j):
      let o = clipOverlays[j]
      return o.timeline(of: s)
    case .effect(let j):
      return creatorEffects[j].from + s
    case .track(let j):
      let tr = tracks[j]
      return tr.from + min(tr.length, max(0, (s - tr.srcIn) / tr.speed))
    case .text, .sticker:
      guard let span = keyframeSpan(owner) else { return nil }
      return span.lowerBound + min(span.upperBound - span.lowerBound, max(0, s))
    }
  }
}
