// Keyframes on an overlay, as a clip's (TimelineCutKeyframes.swift; the format is Keyframes.swift's, an overlay's values
// its own fields: `x`, `y` its middle as shares of the frame, `zoom` its size, `rotate` its turn, `opacity` its Opacity):
// - The diamond adds a keyframe at the playhead holding where the overlay is there; with the playhead on one it takes it
//   off. Taking off the last one it shows leaves the overlay where that keyframe had it.
// - Moving, pinching or turning it on the preview, or its Opacity (Opacity's slider, Blend's strength), with the playhead
//   on a keyframe changes that keyframe; between keyframes it adds one at the playhead by itself; with none showing it
//   changes the whole overlay. Mirror isn't keyframed (the whole overlay's), and Rotate turns every keyframe too.
// - A keyframe sits on a moment of its footage, as a clip's: a split gives each half its own with one on each side of the
//   cut holding the values there, a trim hides the ones it cuts off and keeps them, Speed changes when they come;
//   Duplicate carries them, Replace keeps them on the same moments of the timeline, Crop and a change of the video's
//   shape scale the sizes they hold as the overlay's own. Overlay and Maintrack carry them between the main track and the
//   lane.
// - It can go wholly off the frame: a place is any share.
// - Chroma key's sliders as a clip's (TimelineCutKeyframes.swift's setChroma): on the keyframe under the playhead, on one
//   added there between them, or with none showing the whole overlay's; the colour taken out stays the whole overlay's
//   (another colour, a first key or Reset sets the whole overlay's and takes the keyframes' sliders off). Taking off the
//   last keyframe keeps the key the overlay showed there, as a clip's.
// - The Mask's place, size, turn, feather and round corners as a clip's (TimelineCutKeyframes.swift's setMask): on the
//   keyframe under the playhead, on one added there between them, or with none showing the whole overlay's; which shape
//   and Invert stay the whole overlay's (another shape, None or Invert sets the whole overlay's mask and takes the
//   keyframes' masks off). The first time, every keyframe is given the mask the overlay had. Taking off the last keyframe
//   keeps the mask it showed there.
import Foundation

extension TimelineCut.ClipOverlayItem {
  /// Its own place, size, turn and Opacity, which its keyframes fall back on.
  public var restingPlace: Keyframes.OverlayPlace { Keyframes.OverlayPlace(x: x, y: y, size: size, rotate: rotate ?? 0, opacity: opacity ?? 1) }
  /// The same as a keyframe holds it.
  public var keyframeRest: EditDocument.Keyframe { restingPlace.keyframe }
  /// Where it is at footage second `s` (its keyframes' values there).
  public func placed(atSource s: Double) -> Keyframes.OverlayPlace {
    keyframes.isEmpty ? restingPlace : Keyframes.overlayPlace(restingPlace, keyframes, at: s)
  }
  /// Its Chroma key at footage second `s`: its own colour, the sliders as its keyframes have them there.
  public func chroma(atSource s: Double) -> EditDocument.Chroma? {
    keyframes.isEmpty ? chroma : Keyframes.chroma(chroma, keyframes, at: s)
  }
  /// Its Mask at footage second `s`: its own shape and Invert, the place, size, turn, feather and corners as its
  /// keyframes have them there.
  public func mask(atSource s: Double) -> EditDocument.ShapeMask? {
    keyframes.isEmpty ? mask : Keyframes.mask(mask, keyframes, at: s)
  }
  /// The keyframes it shows: those on the footage it plays (a trim hides the rest).
  public var shownKeyframes: [EditDocument.Keyframe] {
    keyframes.filter { $0.t >= a - Keyframes.same && $0.t <= b + Keyframes.same }
  }
}

extension TimelineCut {
  /// The footage second of overlay `j` at timeline time `t`, kept on it (its first frame before it, its last after).
  public func clipOverlayKeyframeTime(_ j: Int, at t: Double) -> Double {
    let o = clipOverlays[j]
    return (min(o.b, max(o.a, o.source(at: t))) * 1_000_000).rounded() / 1_000_000
  }

  /// Where each keyframe overlay `j` shows sits on the timeline (seconds), with its place in the overlay's list.
  public func clipOverlayKeyframeTimes(_ j: Int) -> [(index: Int, time: Double)] {
    guard clipOverlays.indices.contains(j) else { return [] }
    let o = clipOverlays[j]
    return o.keyframes.enumerated().compactMap { k, f in
      f.t >= o.a - Keyframes.same && f.t <= o.b + Keyframes.same ? (k, o.timeline(of: f.t)) : nil
    }
  }

  /// The keyframe of overlay `j` the playhead at `t` is on (within half a frame), nil for none or when `t` isn't on it.
  public func clipOverlayKeyframe(_ j: Int, at t: Double) -> Int? {
    guard clipOverlays.indices.contains(j) else { return nil }
    let o = clipOverlays[j]
    guard t >= o.from - Self.onKeyframe, t <= o.to + Self.onKeyframe else { return nil }
    return clipOverlayKeyframeTimes(j).filter { abs($0.time - t) <= Self.onKeyframe }.min { abs($0.time - t) < abs($1.time - t) }?.index
  }

  /// Whether the diamond can add a keyframe to overlay `j` at `t`: the playhead on it, not on a keyframe, room for one.
  public func canAddClipOverlayKeyframe(_ j: Int, at t: Double) -> Bool {
    guard clipOverlays.indices.contains(j), clipOverlayKeyframe(j, at: t) == nil, clipOverlays[j].keyframes.count < Keyframes.most else { return false }
    return t >= clipOverlays[j].from - 0.0005 && t <= clipOverlays[j].to + 0.0005
  }

  /// The diamond's +: a keyframe on overlay `j` at the playhead holding where it is there. False when it can't.
  @discardableResult
  public mutating func addClipOverlayKeyframe(_ j: Int, at t: Double) -> Bool {
    guard canAddClipOverlayKeyframe(j, at: t) else { return false }
    let before = clipOverlays[j].keyframes
    clipOverlays[j].keyframes = Keyframes.adding(before, at: clipOverlayKeyframeTime(j, at: t), rest: clipOverlays[j].keyframeRest, fine: true)
    return clipOverlays[j].keyframes != before
  }

  /// The diamond's −: overlay `j`'s keyframe under the playhead taken off. The last one it shows takes the hidden ones
  /// with it and leaves the overlay where that keyframe had it. False when there's none there.
  @discardableResult
  public mutating func removeClipOverlayKeyframe(_ j: Int, at t: Double) -> Bool {
    guard let k = clipOverlayKeyframe(j, at: t) else { return false }
    if clipOverlays[j].shownKeyframes.count == 1 {
      settle(j, at: clipOverlays[j].keyframes[k].t)
      return true
    }
    clipOverlays[j].keyframes = Keyframes.removing(clipOverlays[j].keyframes, at: k)
    return true
  }

  /// Overlay `j` where it is at timeline time `t` (kept on it), as its keyframes have it there.
  public func clipOverlayPlace(_ j: Int, at t: Double) -> Keyframes.OverlayPlace? {
    guard clipOverlays.indices.contains(j) else { return nil }
    return clipOverlays[j].placed(atSource: clipOverlayKeyframeTime(j, at: t))
  }

  /// Overlay `j`'s Chroma key at timeline time `t` (kept on it), as its keyframes have it there: what its sliders show
  /// (on a keyframe, that keyframe's own).
  public func clipOverlayChroma(_ j: Int, at t: Double) -> EditDocument.Chroma? {
    guard clipOverlays.indices.contains(j) else { return nil }
    let s = clipOverlayKeyframe(j, at: t).map { clipOverlays[j].keyframes[$0].t } ?? clipOverlayKeyframeTime(j, at: t)
    return clipOverlays[j].chroma(atSource: s)
  }

  /// Overlay `j`'s Mask at timeline time `t` (kept on it), as its keyframes have it there: what its handles and numbers
  /// show (on a keyframe, that keyframe's own).
  public func clipOverlayMask(_ j: Int, at t: Double) -> EditDocument.ShapeMask? {
    guard clipOverlays.indices.contains(j) else { return nil }
    let s = clipOverlayKeyframe(j, at: t).map { clipOverlays[j].keyframes[$0].t } ?? clipOverlayKeyframeTime(j, at: t)
    return clipOverlays[j].mask(atSource: s)
  }

  /// Overlay `j`'s keyframes gone, the overlay left where they had it at footage second `s` (its Chroma key's sliders and
  /// its Mask too).
  mutating func settle(_ j: Int, at s: Double) {
    let p = clipOverlays[j].placed(atSource: s)
    clipOverlays[j].chroma = clipOverlays[j].chroma(atSource: s).map(Self.tidyChroma)
    clipOverlays[j].mask = ShapeMasks.tidy(clipOverlays[j].mask(atSource: s))
    clipOverlays[j].keyframes = []
    clipOverlays[j].x = p.x; clipOverlays[j].y = p.y
    clipOverlays[j].size = min(Self.largestZoom, max(0.02, p.size))
    clipOverlays[j].rotate = abs(p.rotate) < 0.05 ? nil : p.rotate
    clipOverlays[j].opacity = p.opacity >= 0.995 ? nil : p.opacity
  }

  /// Where a change at the playhead goes: the keyframe under it, one added there, the whole overlay (none showing), or
  /// refused (the most it can have).
  private enum OverlayTarget { case keyframe(Int), add, whole, full }
  private func overlayTarget(_ j: Int, at t: Double) -> OverlayTarget {
    guard !clipOverlays[j].shownKeyframes.isEmpty else { return .whole }
    if let k = clipOverlayKeyframe(j, at: t) { return .keyframe(k) }
    return clipOverlays[j].keyframes.count >= Keyframes.most ? .full : .add
  }
  private mutating func overlayKeyframe(for target: OverlayTarget, _ j: Int, at s: Double) -> Int? {
    switch target {
    case .keyframe(let k): return k
    case .add:
      clipOverlays[j].keyframes = Keyframes.adding(clipOverlays[j].keyframes, at: s, rest: clipOverlays[j].keyframeRest, fine: true)
      return Keyframes.index(clipOverlays[j].keyframes, at: s)
    case .whole, .full: return nil
    }
  }

  /// Overlay `j` placed (its middle, size and turn) at the playhead `t`: on its keyframe there, or one added there by
  /// itself between the keyframes it shows; with none showing, the whole overlay's (placeClipOverlay). Where it is
  /// already changes nothing and adds no keyframe. `nearestTurn`: a turn written on a keyframe takes the same turn
  /// nearest its neighbour's; false keeps it as given (the fingers, turned on and on). `keepShown`: the caller hands over
  /// the values it didn't change as the playhead shows them (Advanced's rulers, the fingers), so on a keyframe those keep
  /// the keyframe's own; false sets every value as given (Reset).
  @discardableResult
  public mutating func placeClipOverlay(_ j: Int, x: Double, y: Double, size: Double, rotate: Double, at t: Double, nearestTurn: Bool = false, keepShown: Bool = false) -> KeyframeEdit {
    guard clipOverlays.indices.contains(j), x.isFinite, y.isFinite, size.isFinite, rotate.isFinite else { return .unchanged }
    let s = clipOverlayKeyframeTime(j, at: t), aim = overlayTarget(j, at: t)
    let atKey: Double
    if case .keyframe(let k) = aim { atKey = clipOverlays[j].keyframes[k].t } else { atKey = s }
    let now = clipOverlays[j].placed(atSource: atKey)
    var x = x, y = y, size = size, rotate = rotate
    // On a keyframe (the playhead within half a frame of it), a value given as the playhead shows it, in between, was
    // left alone: it keeps the keyframe's own.
    if keepShown, case .keyframe = aim, atKey != s {
      let here = clipOverlays[j].placed(atSource: s)
      if abs(x - here.x) < 1e-7 { x = now.x }
      if abs(y - here.y) < 1e-7 { y = now.y }
      if abs(size - here.size) < 1e-7 { size = now.size }
      if abs(rotate - here.rotate) < 1e-6 { rotate = now.rotate }
    }
    let z = min(Self.largestZoom, max(0.05, size))
    if abs(now.x - x) < 1e-7 && abs(now.y - y) < 1e-7 && abs(now.size - z) < 1e-7 && abs(now.rotate - rotate) < 1e-6 { return .unchanged }
    if case .full = aim { return .full }
    if case .whole = aim {
      if !clipOverlays[j].keyframes.isEmpty { settle(j, at: s) }   // (hidden ones go, as a clip's)
      placeClipOverlay(j, x: x, y: y, size: size, rotate: rotate)
      return .changed
    }
    guard let k = overlayKeyframe(for: aim, j, at: s) else { return .unchanged }
    var changed = clipOverlays[j].keyframes[k]
    changed.x = x; changed.y = y; changed.zoom = z
    var turn = rotate
    if nearestTurn, abs(now.rotate - rotate) > 1e-6 {
      let others = clipOverlays[j].keyframes.enumerated().filter { $0.offset != k && $0.element.rotate != nil }
      if let near = others.min(by: { abs($0.element.t - changed.t) < abs($1.element.t - changed.t) }) { turn = Keyframes.nearestTurn(turn, to: near.element.rotate!) }
    }
    changed.rotate = turn
    clipOverlays[j].keyframes[k] = Keyframes.rounded(changed, fine: true)
    clipOverlays[j].keyframes = Keyframes.tidy(clipOverlays[j].keyframes)
    return .changed
  }

  /// Overlay `j`'s Opacity (Blend's strength) at the playhead `t`: on its keyframe there, one added there between the
  /// keyframes it shows, or with none showing the whole overlay's (setClipOverlayOpacity). The same changes nothing.
  @discardableResult
  public mutating func setClipOverlayOpacity(_ j: Int, _ a: Double, at t: Double) -> KeyframeEdit {
    guard clipOverlays.indices.contains(j), a.isFinite else { return .unchanged }
    let s = clipOverlayKeyframeTime(j, at: t), aim = overlayTarget(j, at: t), value = (min(1, max(0, a)) * 100).rounded() / 100
    let atKey: Double
    if case .keyframe(let k) = aim { atKey = clipOverlays[j].keyframes[k].t } else { atKey = s }
    if abs(clipOverlays[j].placed(atSource: atKey).opacity - value) < 1e-6 { return .unchanged }
    if case .full = aim { return .full }
    if case .whole = aim {
      if !clipOverlays[j].keyframes.isEmpty { settle(j, at: s) }
      setClipOverlayOpacity(j, a)
      return .changed
    }
    guard let k = overlayKeyframe(for: aim, j, at: s) else { return .unchanged }
    clipOverlays[j].keyframes[k].opacity = value
    return .changed
  }
  /// Overlay `j`'s Chroma key set at the playhead `t`, as a clip's (setChroma(_:_:at:)): a slider's change goes on its
  /// keyframe there, on one added there between the keyframes it shows, or with none showing on the whole overlay;
  /// another colour, a first key or none (Reset) is the whole overlay's, and takes the keyframes' sliders off. The first
  /// time, every keyframe is given the sliders the overlay had. The key it has there changes nothing.
  @discardableResult
  public mutating func setClipOverlayChroma(_ j: Int, _ c: EditDocument.Chroma?, at t: Double) -> KeyframeEdit {
    guard clipOverlays.indices.contains(j) else { return .unchanged }
    let next = c.map(Self.tidyChroma), s = clipOverlayKeyframeTime(j, at: t), aim = overlayTarget(j, at: t)
    let atKey: Double
    if case .keyframe(let k) = aim { atKey = clipOverlays[j].keyframes[k].t } else { atKey = s }
    let now = clipOverlays[j].chroma(atSource: atKey).map(Self.tidyChroma)
    guard let next, let now, next.color.lowercased() == now.color.lowercased() else {
      let keyed = clipOverlays[j].keyframes.contains { $0.chroma != nil }
      if next == now && !keyed { return .unchanged }
      clipOverlays[j].chroma = next
      for k in clipOverlays[j].keyframes.indices { clipOverlays[j].keyframes[k].chroma = nil }
      return .changed
    }
    // only the sliders that changed (the panel's are to a hundredth): the others stay as the keyframe or the moment has them
    let shown = clipOverlays[j].chroma(atSource: atKey)?.sliders ?? [:]
    let moved = next.sliders.filter { abs($0.value - (shown[$0.key] ?? .nan)) > 0.0051 || shown[$0.key] == nil }
    if moved.isEmpty { return .unchanged }
    if case .full = aim { return .full }
    if case .whole = aim {
      if !clipOverlays[j].keyframes.isEmpty { settle(j, at: s) }   // (hidden ones go, as a clip's)
      clipOverlays[j].chroma = (clipOverlays[j].chroma ?? next).with(sliders: moved)
      return .changed
    }
    if !clipOverlays[j].keyframes.contains(where: { $0.chroma != nil }), let own = clipOverlays[j].chroma?.sliders {
      for k in clipOverlays[j].keyframes.indices { clipOverlays[j].keyframes[k].chroma = own }
    }
    guard let k = overlayKeyframe(for: aim, j, at: s) else { return .unchanged }
    clipOverlays[j].keyframes[k].chroma = (clipOverlays[j].keyframes[k].chroma ?? shown).merging(moved) { $1 }
    return .changed
  }

  /// Overlay `j`'s Mask set at the playhead `t`, as a clip's (setMask(_:_:at:aspect:absoluteTurn:)): a change of its
  /// place, size, turn, feather or corners goes on its keyframe there, on one added there between the keyframes it shows,
  /// or with none showing on the whole overlay; another shape, None or Invert is the whole overlay's, and takes the
  /// keyframes' masks off (a lifted clip's, kept for Maintrack, too). The first time, every keyframe is given the mask
  /// the overlay had. The mask it has there already changes nothing. `aspect`: its box's width for its height (a mask
  /// saved without its size gets the size it's drawn at).
  @discardableResult
  public mutating func setClipOverlayMask(_ j: Int, _ m: EditDocument.ShapeMask?, at t: Double, aspect: Double? = nil, absoluteTurn: Bool = false) -> KeyframeEdit {
    var worded = false
    if let next = ShapeMasks.tidy(m), clipOverlays.indices.contains(j), let cur = clipOverlays[j].mask, cur.kind == next.kind,
       cur.text != next.text || cur.font != next.font {
      clipOverlays[j].mask?.text = next.text; clipOverlays[j].mask?.font = next.font; worded = true
    }
    let edit = setClipOverlayMaskNumbers(j, m, at: t, aspect: aspect, absoluteTurn: absoluteTurn)
    return worded && edit == .unchanged ? .changed : edit
  }
  private mutating func setClipOverlayMaskNumbers(_ j: Int, _ m: EditDocument.ShapeMask?, at t: Double, aspect: Double? = nil, absoluteTurn: Bool = false) -> KeyframeEdit {
    guard clipOverlays.indices.contains(j) else { return .unchanged }
    let next = ShapeMasks.tidy(m), s = clipOverlayKeyframeTime(j, at: t), aim = overlayTarget(j, at: t)
    let atKey: Double
    if case .keyframe(let k) = aim { atKey = clipOverlays[j].keyframes[k].t } else { atKey = s }
    let raw = clipOverlays[j].mask(atSource: atKey), now = ShapeMasks.tidy(raw)
    guard let next, let now, let raw, next.kind == now.kind, (next.invert == true) == (now.invert == true),
          (next.closed != false) == (now.closed != false), (next.points?.count ?? 0) == (now.points?.count ?? 0) else {
      // another shape, None, Invert, a first mask, or adding/closing Pen points: the whole overlay's
      let keyed = clipOverlays[j].keyframes.contains { $0.mask != nil }
      if next == now && !keyed { return .unchanged }
      clipOverlays[j].mask = next
      for k in clipOverlays[j].keyframes.indices { clipOverlays[j].keyframes[k].mask = nil }
      return .changed
    }
    // only the numbers that changed, as a clip's: the others stay as the keyframe (or the moment) has them
    var shown = raw.numbers
    if let a = aspect, let g = ShapeMasks.geometry(raw, aspect: a) {
      if shown["w"] == nil, g.kind.sized { shown["w"] = g.w }
      if shown["h"] == nil, g.kind != .horizontal && g.kind != .pen { shown["h"] = g.h }
    }
    var v = shown, changed = false
    for (key, value) in next.numbers {
      guard let was = shown[key] else { v[key] = value; changed = true; continue }
      if key == "rotate" {
        // (the same turn nearest what showed there, so a turn past half a turn stays one; Reset's 0 is 0)
        let d = Keyframes.nearestTurn(value, to: was) - was
        if absoluteTurn ? abs(value - was) > 0.0015 : abs(d) > 0.0015 { v[key] = absoluteTurn ? value : was + d; changed = true }
      } else if abs(value - was) > (key == "feather" || key == "corners" || key == "expand" ? 0.5 : (Keyframes.penPointIndex(key) != nil ? 0.0005 : 0.0015)) {
        v[key] = value; changed = true
      }
    }
    if !changed { return .unchanged }
    if case .full = aim { return .full }
    if case .whole = aim {
      if !clipOverlays[j].keyframes.isEmpty { settle(j, at: s) }   // (hidden ones go, as a clip's)
      clipOverlays[j].mask = ShapeMasks.tidy(raw.with(numbers: v))
      return .changed
    }
    if !clipOverlays[j].keyframes.contains(where: { $0.mask != nil }), let own = clipOverlays[j].mask {
      // (a mask saved without its size gets the size it's drawn at, so the first keyframe doesn't jump)
      let whole = aspect.flatMap { ShapeMasks.geometry(own, aspect: $0)?.mask } ?? own
      for k in clipOverlays[j].keyframes.indices { clipOverlays[j].keyframes[k].mask = whole.numbers }
    }
    guard let k = overlayKeyframe(for: aim, j, at: s) else { return .unchanged }
    // (a new keyframe takes what showed there; one there already keeps its own numbers that didn't change)
    var held = clipOverlays[j].keyframes[k].mask ?? shown
    for (key, value) in v where abs(value - (shown[key] ?? .nan)) > 1e-12 || shown[key] == nil { held[key] = value }
    clipOverlays[j].keyframes[k].mask = Keyframes.tidyMask(held.mapValues { ($0 * 1_000_000).rounded() / 1_000_000 })
    return .changed
  }
}
