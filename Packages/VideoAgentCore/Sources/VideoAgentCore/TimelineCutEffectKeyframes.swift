// Keyframes on an effect block on the effects lane, as a clip's (TimelineCutKeyframes.swift), on the block's own time
// (seconds from its start, Keyframe.effect holding its sliders' values in the effect's own units):
// - The diamond, with the block selected and the playhead on it, adds a keyframe holding its sliders there; on one, it
//   takes it off. Taking off the last one leaves the block's sliders as that keyframe had them.
// - A slider in the block's Adjust with the playhead on a keyframe changes that keyframe; between keyframes it adds one
//   there by itself; with none, it changes the whole block, as before. Its other settings (words, a look, a colour,
//   pictures) stay the whole block's.
// - They ride with the block: a move keeps them, a trim of its start keeps them on the same moments of the timeline (a
//   trim hides those past its ends and keeps them), a split gives each part its own with one at the cut holding the
//   sliders there, Duplicate carries them, Replace effect drops them (another effect's sliders).
import Foundation

extension TimelineCut {
  /// Effect `i`'s own time at timeline second `t`, kept on it (0 before it, its length after), to the millisecond.
  public func effectKeyframeTime(_ i: Int, at t: Double) -> Double {
    let e = creatorEffects[i]
    return Self.round(min(e.to - e.from, max(0, t - e.from)))
  }
  /// Where each of effect `i`'s keyframes on it sits on the timeline, with its place in the list.
  public func effectKeyframeTimes(_ i: Int) -> [(index: Int, time: Double)] {
    guard creatorEffects.indices.contains(i) else { return [] }
    let e = creatorEffects[i], length = e.to - e.from
    return (e.keyframes ?? []).enumerated().compactMap { k, f in
      f.t >= -Keyframes.same && f.t <= length + Keyframes.same ? (k, e.from + f.t) : nil
    }
  }
  /// The keyframe of effect `i` the playhead at `t` is on (within half a frame), nil for none.
  public func effectKeyframe(_ i: Int, at t: Double) -> Int? {
    guard creatorEffects.indices.contains(i), t >= creatorEffects[i].from - Self.onKeyframe, t <= creatorEffects[i].to + Self.onKeyframe else { return nil }
    return effectKeyframeTimes(i).filter { abs($0.time - t) <= Self.onKeyframe }.min { abs($0.time - t) < abs($1.time - t) }?.index
  }
  /// Whether the diamond can add a keyframe to effect `i` at `t`: it has sliders, the playhead's on it and not on a
  /// keyframe, and there's room.
  public func canAddEffectKeyframe(_ i: Int, at t: Double) -> Bool {
    guard creatorEffects.indices.contains(i), !creatorEffects[i].sliderKeys.isEmpty, effectKeyframe(i, at: t) == nil,
          (creatorEffects[i].keyframes?.count ?? 0) < Keyframes.most else { return false }
    return t >= creatorEffects[i].from - 0.0005 && t <= creatorEffects[i].to + 0.0005
  }
  /// The diamond's +: a keyframe on effect `i` at the playhead holding its sliders there.
  @discardableResult public mutating func addEffectKeyframe(_ i: Int, at t: Double) -> Bool {
    guard canAddEffectKeyframe(i, at: t) else { return false }
    let e = creatorEffects[i]
    creatorEffects[i].keyframes = Keyframes.adding(e.keyframes ?? [], at: effectKeyframeTime(i, at: t), rest: e.keyframeRest)
    return creatorEffects[i].keyframes != e.keyframes
  }
  /// The diamond's −: effect `i`'s keyframe under the playhead taken off; the last one it shows leaves the block's
  /// sliders as it had them (and takes the hidden ones too).
  @discardableResult public mutating func removeEffectKeyframe(_ i: Int, at t: Double) -> Bool {
    guard let k = effectKeyframe(i, at: t) else { return false }
    if effectKeyframeTimes(i).count == 1 { settleEffectKeyframes(i, atOwn: creatorEffects[i].keyframes![k].t); return true }
    creatorEffects[i].keyframes = Keyframes.removing(creatorEffects[i].keyframes!, at: k)
    return true
  }
  /// Effect `i`'s keyframes gone, its sliders as they had them `s` seconds into it.
  mutating func settleEffectKeyframes(_ i: Int, atOwn s: Double) {
    let settled = creatorEffects[i].settled(atOwn: s)
    creatorEffects[i].options = settled.options
    creatorEffects[i].keyframes = nil
  }
  /// Effect `i` as its Adjust shows it with the playhead at `t`: its sliders as its keyframes have them there (the
  /// keyframe's own with the playhead on one).
  public func settledEffect(_ i: Int, at t: Double) -> EditDocument.CreatorEffect? {
    guard creatorEffects.indices.contains(i) else { return nil }
    let s = effectKeyframe(i, at: t).map { creatorEffects[i].keyframes![$0].t } ?? effectKeyframeTime(i, at: t)
    return creatorEffects[i].settled(atOwn: s)
  }

  /// Effect `i`'s Adjust changed to `e` with the playhead at `t`: a slider's new value goes on its keyframe there, on one
  /// added there between the keyframes it shows, or with none showing on the whole block; everything else (words, a look,
  /// a colour, pictures) on the whole block. The same values change nothing.
  @discardableResult
  public mutating func setEffect(_ i: Int, _ e: EditDocument.CreatorEffect, at t: Double) -> KeyframeEdit {
    guard creatorEffects.indices.contains(i), let shown = settledEffect(i, at: t) else { return .unchanged }
    let block = creatorEffects[i], keys = block.sliderKeys
    var result = KeyframeEdit.unchanged
    // the rest of its settings: the whole block's
    var whole = block
    whole.options = e.options.filter { !keys.contains($0.key) }.merging(block.options.filter { keys.contains($0.key) }) { a, _ in a }
    whole.images = e.images; whole.object = e.object
    if whole != block { creatorEffects[i] = whole; result = .changed }
    // its sliders
    func value(_ x: EditDocument.CreatorEffect, _ k: String) -> Double? { Double(x.options[k] ?? "").flatMap { $0.isFinite ? $0 : nil } }
    let moved = keys.compactMap { k -> (String, Double)? in
      guard let v = value(e, k) else { return nil }
      return abs(v - (value(shown, k) ?? .nan)) > 1e-9 || value(shown, k) == nil ? (k, v) : nil
    }
    guard !moved.isEmpty else { return result }
    let showing = effectKeyframeTimes(i)
    if showing.isEmpty {
      // none showing: the whole block (hidden ones go, its sliders as it was drawing them first)
      if creatorEffects[i].keyframes?.isEmpty == false { settleEffectKeyframes(i, atOwn: effectKeyframeTime(i, at: t)) }
      for (k, v) in moved { creatorEffects[i].options[k] = String(format: "%g", v) }
      return .changed
    }
    let k: Int
    if let on = effectKeyframe(i, at: t) { k = on } else {
      guard (creatorEffects[i].keyframes?.count ?? 0) < Keyframes.most else { return result == .changed ? .changed : .full }
      let s = effectKeyframeTime(i, at: t)
      creatorEffects[i].keyframes = Keyframes.adding(creatorEffects[i].keyframes ?? [], at: s, rest: creatorEffects[i].keyframeRest)
      guard let added = Keyframes.index(creatorEffects[i].keyframes!, at: s) else { return result }
      k = added
    }
    var held = creatorEffects[i].keyframes![k].effect ?? creatorEffects[i].sliderValues
    for (key, v) in moved { held[key] = v }
    creatorEffects[i].keyframes![k].effect = held
    return .changed
  }

  /// Its keyframes kept on the same moments of the timeline when its start moves from `old` to `new` (a trim of its start).
  mutating func keepEffectKeyframes(_ i: Int, startMovedFrom old: Double) {
    guard let list = creatorEffects[i].keyframes, !list.isEmpty else { return }
    creatorEffects[i].keyframes = Keyframes.shifted(list, by: old - creatorEffects[i].from)
  }
  /// An effect's keyframes cut at timeline second `t` into its two parts (`left` keeps its start, `right` starts at `t`):
  /// each keeps those on its own time with one at the cut holding the sliders there.
  static func splitEffectKeyframes(_ e: EditDocument.CreatorEffect, at t: Double) -> (left: [EditDocument.Keyframe]?, right: [EditDocument.Keyframe]?) {
    guard let list = e.keyframes, !list.isEmpty else { return (e.keyframes, e.keyframes) }
    let cut = Self.round(t - e.from)
    let (a, b) = Keyframes.split(list, at: cut, reversed: false, rest: e.keyframeRest, a: 0, b: e.to - e.from)
    return (a, Keyframes.shifted(b, by: -cut))
  }
}
