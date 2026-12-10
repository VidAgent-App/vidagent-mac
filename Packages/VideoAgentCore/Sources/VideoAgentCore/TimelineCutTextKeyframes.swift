// Keyframes on a text or a sticker, as a clip's (TimelineCutKeyframes.swift; the format is Keyframes.swift's): `t` is
// seconds into its own time (from its start), so a move of its block keeps them where they are on it, and each value is
// its own field: a text's `x` its x (px sideways), `y` its top (px), `zoom` its size (font px); a sticker's (or a
// drawing's) `x`, `y` its middle and `zoom` its size, as an overlay clip's.
// - The diamond adds a keyframe at the playhead holding where it is there; on one, it takes it off. Taking off the last
//   one it shows leaves it as that keyframe had it.
// - Moving, pinching or turning it on the preview, Basic's rulers, and Size and Opacity, with the playhead on a keyframe
//   change that keyframe; between keyframes they add one there by itself; with none showing they change the whole of it.
//   A change that comes to what's there already does nothing.
// - Its In, Out and Loop still play on top, multiplied onto the keyframed place, size, turn and Opacity.
// - A trim of its start keeps them where they were on it (those it cuts off hidden and kept), as does Lasting text; a
//   split gives each half those on its own time with one at the cut holding what showed there, as Auto split does each
//   line; Duplicate copies them; a change of the video's shape moves and sizes them as the text or sticker itself.
import Foundation

extension TimelineCut.TextItem {
  /// Its own place, size, turn and Opacity, which its keyframes fall back on (x its x, y its top, size its font size).
  public var restingPlace: Keyframes.OverlayPlace { Keyframes.OverlayPlace(x: x ?? 0, y: top, size: size, rotate: rotate ?? 0, opacity: opacity ?? 1) }
  public var keyframeRest: EditDocument.Keyframe { restingPlace.keyframe }
  /// Where it is `s` seconds into it.
  public func placed(atOwn s: Double) -> Keyframes.OverlayPlace {
    keyframes.isEmpty ? restingPlace : Keyframes.overlayPlace(restingPlace, keyframes, at: s)
  }
  /// The keyframes it shows: those on its own time (a trim of its start or end hides the rest).
  public var shownKeyframes: [EditDocument.Keyframe] { keyframes.filter { $0.t >= -Keyframes.same && $0.t <= length + Keyframes.same } }
  /// It as it shows `s` seconds into it: its place, size, turn and Opacity its keyframes' there (and no keyframes, so
  /// nothing draws them twice).
  public func shown(atOwn s: Double) -> Self {
    guard !keyframes.isEmpty else { return self }
    var t = self
    t.apply(placed(atOwn: s), smallest: TimelineCut.keyframedTextSizes.lowerBound)   // (where they have it: down to nothing)
    t.keyframes = []
    return t
  }
  /// Its own fields set to `p`, kept as a text keeps them (its own size 16 px and up).
  mutating func apply(_ p: Keyframes.OverlayPlace, smallest: Double = TimelineCut.textSizes.lowerBound) {
    TimelineCut.place(&self, size: p.size, top: p.y, x: p.x, rotate: p.rotate, smallest: smallest)
    opacity = p.opacity >= 0.995 ? nil : (p.opacity * 100).rounded() / 100
  }
}

extension TimelineCut.OverlayItem {
  /// Its own middle, size, turn and Opacity, which its keyframes fall back on.
  public var restingPlace: Keyframes.OverlayPlace { Keyframes.OverlayPlace(x: x, y: y, size: size, rotate: rotate ?? 0, opacity: opacity ?? 1) }
  public var keyframeRest: EditDocument.Keyframe { restingPlace.keyframe }
  public func placed(atOwn s: Double) -> Keyframes.OverlayPlace {
    keyframes.isEmpty ? restingPlace : Keyframes.overlayPlace(restingPlace, keyframes, at: s)
  }
  public var shownKeyframes: [EditDocument.Keyframe] { keyframes.filter { $0.t >= -Keyframes.same && $0.t <= length + Keyframes.same } }
  public func shown(atOwn s: Double) -> Self {
    guard !keyframes.isEmpty else { return self }
    var o = self
    o.apply(placed(atOwn: s))
    o.keyframes = []
    return o
  }
  mutating func apply(_ p: Keyframes.OverlayPlace) {
    x = p.x; y = p.y; size = min(3, max(min(0.02, size), p.size)); rotate = abs(p.rotate) < 0.05 ? nil : p.rotate
    opacity = p.opacity >= 0.995 ? nil : (p.opacity * 100).rounded() / 100
  }
}

extension TimelineCut {
  /// A text's or sticker's keyframes split `cut` seconds into it (its length `length`): the first half's and the second's
  /// (moved onto its own time), each with one at the cut holding what showed there, those a trim hid kept on their side.
  static func splitOwnKeyframes(_ list: [EditDocument.Keyframe], at cut: Double, length: Double, rest: EditDocument.Keyframe, fine: Bool = false)
      -> (first: [EditDocument.Keyframe], second: [EditDocument.Keyframe]) {
    guard !list.isEmpty else { return ([], []) }
    let halves = Keyframes.split(list, at: cut, reversed: false, rest: rest, a: 0, b: length, fine: fine)
    return (halves.first, Keyframes.shifted(halves.second, by: -cut))
  }
  /// The part of a text's or sticker's keyframes from `x` to `y` seconds into it, moved onto a block that starts at `x`.
  static func ownPart(_ list: [EditDocument.Keyframe], from x: Double, to y: Double, length: Double, rest: EditDocument.Keyframe) -> [EditDocument.Keyframe] {
    guard !list.isEmpty else { return list }
    let part = Keyframes.part(list, from: x <= 0 ? nil : x, to: y >= length ? nil : y, rest: rest, shown: x...y)
    return Keyframes.shifted(part, by: -x)
  }

  // MARK: the diamond on a text or sticker

  /// Seconds into text or sticker `owner` at timeline second `t`, kept on it, to the millisecond.
  func layerKeyframeTime(_ owner: KeyframeOwner, at t: Double) -> Double {
    guard let span = keyframeSpan(owner) else { return 0 }
    return Self.round(min(span.upperBound - span.lowerBound, max(0, t - span.lowerBound)))
  }
  /// Where each keyframe text or sticker `owner` shows sits on the timeline, with its place in its list.
  func layerKeyframeTimes(_ owner: KeyframeOwner) -> [(index: Int, time: Double)] {
    guard let span = keyframeSpan(owner) else { return [] }
    let length = span.upperBound - span.lowerBound
    return keyframes(owner).enumerated().compactMap { k, f in
      f.t >= -Keyframes.same && f.t <= length + Keyframes.same ? (k, span.lowerBound + min(length, max(0, f.t))) : nil
    }
  }

  /// The keyframe of `owner` the playhead at `t` is on (within half a frame), nil for none.
  public func layerKeyframe(_ owner: KeyframeOwner, at t: Double) -> Int? {
    guard let span = keyframeSpan(owner), t >= span.lowerBound - Self.onKeyframe, t <= span.upperBound + Self.onKeyframe else { return nil }
    return keyframeTimes(owner).filter { abs($0.time - t) <= Self.onKeyframe }.min { abs($0.time - t) < abs($1.time - t) }?.index
  }
  /// Whether the diamond can add a keyframe to text or sticker `owner` at `t`.
  public func canAddLayerKeyframe(_ owner: KeyframeOwner, at t: Double) -> Bool {
    guard let span = keyframeSpan(owner), layerKeyframe(owner, at: t) == nil, keyframes(owner).count < Keyframes.most else { return false }
    return t >= span.lowerBound - 0.0005 && t <= span.upperBound + 0.0005
  }
  /// The diamond's +: a keyframe on text or sticker `owner` at the playhead, holding where it is there.
  @discardableResult
  public mutating func addLayerKeyframe(_ owner: KeyframeOwner, at t: Double) -> Bool {
    guard canAddLayerKeyframe(owner, at: t), let rest = layerRest(owner) else { return false }
    let before = keyframes(owner)
    setKeyframeList(owner, Keyframes.adding(before, at: layerKeyframeTime(owner, at: t), rest: rest.keyframe, fine: isSticker(owner)))
    return keyframes(owner) != before
  }
  /// The diamond's −: the keyframe under the playhead taken off; the last one it shows takes the hidden ones with it and
  /// leaves it as that keyframe had it.
  @discardableResult
  public mutating func removeLayerKeyframe(_ owner: KeyframeOwner, at t: Double) -> Bool {
    guard let k = layerKeyframe(owner, at: t) else { return false }
    if keyframeTimes(owner).count == 1 { settleLayer(owner, atOwn: keyframes(owner)[k].t); return true }
    setKeyframeList(owner, Keyframes.removing(keyframes(owner), at: k))
    return true
  }

  /// Text `j` as it shows at timeline second `t` (its keyframes' place, size, turn and Opacity there).
  public func textShown(_ j: Int, at t: Double) -> TextItem? {
    guard texts.indices.contains(j) else { return nil }
    return texts[j].shown(atOwn: layerKeyframeTime(.text(j), at: t))
  }
  /// Sticker `j` as it shows at timeline second `t`.
  public func stickerShown(_ j: Int, at t: Double) -> OverlayItem? {
    guard overlays.indices.contains(j) else { return nil }
    return overlays[j].shown(atOwn: layerKeyframeTime(.sticker(j), at: t))
  }

  // MARK: a change at the playhead

  private func isSticker(_ owner: KeyframeOwner) -> Bool { if case .sticker = owner { return true }; return false }
  private func layerRest(_ owner: KeyframeOwner) -> Keyframes.OverlayPlace? {
    switch owner {
    case .text(let j): return texts.indices.contains(j) ? texts[j].restingPlace : nil
    case .sticker(let j): return overlays.indices.contains(j) ? overlays[j].restingPlace : nil
    default: return nil
    }
  }
  private func layerPlaced(_ owner: KeyframeOwner, atOwn s: Double) -> Keyframes.OverlayPlace? {
    switch owner {
    case .text(let j): return texts.indices.contains(j) ? texts[j].placed(atOwn: s) : nil
    case .sticker(let j): return overlays.indices.contains(j) ? overlays[j].placed(atOwn: s) : nil
    default: return nil
    }
  }
  /// Its own fields set to `p`.
  private mutating func setLayerWhole(_ owner: KeyframeOwner, _ p: Keyframes.OverlayPlace) {
    switch owner {
    case .text(let j): texts[j].apply(p)
    case .sticker(let j): overlays[j].apply(p)
    default: break
    }
  }
  /// Its keyframes gone, it left as they had it `s` seconds into it.
  mutating func settleLayer(_ owner: KeyframeOwner, atOwn s: Double) {
    guard let p = layerPlaced(owner, atOwn: s) else { return }
    setKeyframeList(owner, [])
    setLayerWhole(owner, p)
  }

  /// Text or sticker `owner` changed at the playhead `t` (`change` sets where it is, from where it is there): on its
  /// keyframe there, on one added there between the keyframes it shows, or with none showing on the whole of it. Where
  /// it is already changes nothing and adds no keyframe. A keyframe holds the values that changed (a new one holds them
  /// all). `nearestTurn`: a turn written on a keyframe takes the same turn nearest its neighbour's (a ruler); false keeps
  /// it as given (the fingers, turned on and on). `keepShown`: `change` sets every value from what the playhead shows (the
  /// fingers), so on a keyframe the ones it didn't change keep the keyframe's own; false takes what it sets as given.
  @discardableResult
  public mutating func changeLayer(_ owner: KeyframeOwner, at t: Double, nearestTurn: Bool = false, keepShown: Bool = false, _ change: (inout Keyframes.OverlayPlace) -> Void) -> KeyframeEdit {
    guard keyframeSpan(owner) != nil else { return .unchanged }
    let s = layerKeyframeTime(owner, at: t), shown = keyframeTimes(owner)
    let on = layerKeyframe(owner, at: t), atKey = on.map { keyframes(owner)[$0].t } ?? s
    guard let now = layerPlaced(owner, atOwn: atKey) else { return .unchanged }
    var next = now
    change(&next)
    // On a keyframe (the playhead within half a frame of it), a value set to what the playhead shows, in between, was
    // left alone (the fingers hand over all four): it keeps the keyframe's own.
    if keepShown, on != nil, atKey != s, let here = layerPlaced(owner, atOwn: s) {
      if abs(next.x - here.x) < 1e-6 { next.x = now.x }
      if abs(next.y - here.y) < 1e-6 { next.y = now.y }
      if abs(next.size - here.size) < 1e-6 { next.size = now.size }
      if abs(next.rotate - here.rotate) < 1e-6 { next.rotate = now.rotate }
      if abs(next.opacity - here.opacity) < 1e-6 { next.opacity = now.opacity }
    }
    let fields: [(WritableKeyPath<EditDocument.Keyframe, Double?>, Double, Double)] = [
      (\.x, now.x, next.x), (\.y, now.y, next.y), (\.zoom, now.size, next.size), (\.rotate, now.rotate, next.rotate), (\.opacity, now.opacity, next.opacity),
    ]
    let moved = fields.filter { $0.2.isFinite && abs($0.1 - $0.2) > 1e-7 }
    if moved.isEmpty { return .unchanged }
    if shown.isEmpty {
      if !keyframes(owner).isEmpty { settleLayer(owner, atOwn: s) }   // (hidden ones go, as a clip's)
      guard var whole = layerRest(owner) else { return .unchanged }
      for f in moved {
        switch f.0 {
        case \.x: whole.x = f.2
        case \.y: whole.y = f.2
        case \.zoom: whole.size = f.2
        case \.rotate: whole.rotate = f.2
        default: whole.opacity = f.2
        }
      }
      setLayerWhole(owner, whole)
      return .changed
    }
    var list = keyframes(owner)
    let k: Int
    if let on { k = on } else {
      guard list.count < Keyframes.most, let rest = layerRest(owner) else { return .full }
      list = Keyframes.adding(list, at: s, rest: rest.keyframe, fine: isSticker(owner))
      guard let added = Keyframes.index(list, at: s) else { return .unchanged }
      k = added
    }
    var changed = list[k]
    for f in moved { changed[keyPath: f.0] = f.2 }
    if let r = changed.rotate, nearestTurn, moved.contains(where: { $0.0 == \.rotate }) {
      let others = list.enumerated().filter { $0.offset != k && $0.element.rotate != nil }
      if let near = others.min(by: { abs($0.element.t - changed.t) < abs($1.element.t - changed.t) }) { changed.rotate = Keyframes.nearestTurn(r, to: near.element.rotate!) }
    }
    // (a text's size within 0…300 px: down to nothing; a sticker's from 0.02 of the frame)
    if case .text = owner { changed.zoom = changed.zoom.map { min(TimelineCut.largestText, max(0, $0)) } } else { changed.zoom = changed.zoom.map { min(3, max(0.02, $0)) } }
    changed.opacity = changed.opacity.map { (min(1, max(0, $0)) * 100).rounded() / 100 }
    list[k] = Keyframes.rounded(changed, fine: isSticker(owner))
    setKeyframeList(owner, Keyframes.tidy(list))
    return .changed
  }

  /// Where text `j` sits (its size, top, x in px of the edit's frame, its turn) at the playhead `t`, on its keyframes.
  /// `keepShown`: the values it didn't change are as the playhead shows them (the fingers), and keep a keyframe's own.
  @discardableResult
  public mutating func placeText(_ j: Int, size: Double, top: Double, x: Double, rotate: Double, at t: Double, keepShown: Bool = false) -> KeyframeEdit {
    guard texts.indices.contains(j) else { return .unchanged }
    if texts[j].keyframes.isEmpty { let was = texts[j]; placeText(j, size: size, top: top, x: x, rotate: rotate); return texts[j] == was ? .unchanged : .changed }
    // On a keyframe (the playhead on it, or within half a frame of it), a value as the playhead shows it was left alone
    // and keeps the keyframe's own, exactly: not rounded to a tenth as a value given is
    var own: Keyframes.OverlayPlace?, keep = (size: false, top: false, x: false, rotate: false)
    let s = layerKeyframeTime(.text(j), at: t)
    if keepShown, let on = layerKeyframe(.text(j), at: t) {
      let here = texts[j].placed(atOwn: s), mine = texts[j].placed(atOwn: texts[j].keyframes[on].t)
      own = mine
      keep = (abs(size - here.size) < 1e-4, abs(top - here.y) < 1e-4, abs(x - here.x) <= 0.05 + 1e-9, abs(rotate - here.rotate) <= 0.05 + 1e-9)
    }
    var p = Keyframes.OverlayPlace(x: 0, y: 0, size: 0, rotate: 0, opacity: 1)
    var probe = texts[j]
    Self.place(&probe, size: size, top: top, x: x, rotate: rotate, smallest: Self.keyframedTextSizes.lowerBound)   // (kept as a text keeps its place; down to nothing)
    p.x = probe.x ?? 0; p.y = probe.top; p.size = probe.size; p.rotate = probe.rotate ?? 0
    if let own {
      if keep.size { p.size = own.size }
      if keep.top { p.y = own.y }
      if keep.x { p.x = own.x }
      if keep.rotate { p.rotate = own.rotate }
    }
    return changeLayer(.text(j), at: t, keepShown: keepShown) { $0.x = p.x; $0.y = p.y; $0.size = p.size; $0.rotate = p.rotate }
  }
  /// Text `j`'s size (px) at the playhead `t`, on its keyframes.
  @discardableResult
  public mutating func setTextSize(_ j: Int, _ size: Double, at t: Double) -> KeyframeEdit {
    guard texts.indices.contains(j), size.isFinite else { return .unchanged }
    if texts[j].keyframes.isEmpty { let was = texts[j]; setTextSize(j, size); return texts[j] == was ? .unchanged : .changed }
    return changeLayer(.text(j), at: t) { $0.size = min(TimelineCut.largestText, max(0, size)) }
  }
  /// Text `j`'s Opacity at the playhead `t`, on its keyframes.
  @discardableResult
  public mutating func setTextOpacity(_ j: Int, _ o: Double, at t: Double) -> KeyframeEdit {
    guard texts.indices.contains(j), o.isFinite else { return .unchanged }
    if texts[j].keyframes.isEmpty { let was = texts[j]; setTextOpacity(j, o); return texts[j] == was ? .unchanged : .changed }
    return changeLayer(.text(j), at: t) { $0.opacity = (min(1, max(0, o)) * 100).rounded() / 100 }
  }
  /// Sticker `j`'s middle, size and turn at the playhead `t`, on its keyframes. `keepShown`: as placeText's.
  @discardableResult
  public mutating func placeOverlay(_ j: Int, x: Double, y: Double, size: Double, rotate: Double, at t: Double, keepShown: Bool = false) -> KeyframeEdit {
    guard overlays.indices.contains(j), x.isFinite, y.isFinite, size.isFinite, rotate.isFinite else { return .unchanged }
    if overlays[j].keyframes.isEmpty { let was = overlays[j]; placeOverlay(j, x: x, y: y, size: size, rotate: rotate); return overlays[j] == was ? .unchanged : .changed }
    return changeLayer(.sticker(j), at: t, keepShown: keepShown) { $0.x = x; $0.y = y; $0.size = size; $0.rotate = rotate }
  }
  /// Sticker `j`'s Opacity at the playhead `t`, on its keyframes.
  @discardableResult
  public mutating func setOverlayOpacity(_ j: Int, _ o: Double, at t: Double) -> KeyframeEdit {
    guard overlays.indices.contains(j), o.isFinite else { return .unchanged }
    if overlays[j].keyframes.isEmpty { let was = overlays[j]; setOverlayOpacity(j, o); return overlays[j] == was ? .unchanged : .changed }
    return changeLayer(.sticker(j), at: t) { $0.opacity = (min(1, max(0, o)) * 100).rounded() / 100 }
  }

  /// Replaces sticker `j`'s keyframes with tracked `(timelineTime, x, y, size)` motion samples (capped at `Keyframes.most`).
  public mutating func setOverlayMotionTrackKeyframes(_ j: Int, samples: [(time: Double, x: Double, y: Double, size: Double)]) {
    guard overlays.indices.contains(j), !samples.isEmpty else { return }
    let o = overlays[j]
    let rot = o.rotate ?? 0
    let op = o.opacity ?? 1
    let limited: [(time: Double, x: Double, y: Double, size: Double)]
    if samples.count > Keyframes.most {
      let step = Double(samples.count - 1) / Double(max(1, Keyframes.most - 1))
      limited = (0..<Keyframes.most).map { idx in samples[min(samples.count - 1, Int((Double(idx) * step).rounded()))] }
    } else {
      limited = samples
    }
    var list: [EditDocument.Keyframe] = []
    for s in limited {
      let rel = Self.round(min(o.length, max(0, s.time - o.from)))
      let clampedSize = min(3.0, max(0.05, s.size))
      if let last = list.last, abs(last.t - rel) < Keyframes.same { continue }
      list.append(EditDocument.Keyframe(t: rel, x: s.x, y: s.y, zoom: clampedSize, rotate: rot, opacity: op))
    }
    guard !list.isEmpty else { return }
    overlays[j].keyframes = list
  }

  /// Removes all motion/transform keyframes from sticker `j`, leaving it at its base position and size.
  public mutating func clearOverlayKeyframes(_ j: Int) {
    guard overlays.indices.contains(j) else { return }
    overlays[j].keyframes = []
  }
}

// MARK: drawn (the renderer, a single frame, the whole save and the chunked one)

extension EditDocument.TextBlock {
  /// It as it's drawn at timeline second `t`: its keyframes' place, size, turn and Opacity there, and no keyframes (so its
  /// chunk's key is what shows); itself without keyframes.
  public func shown(at t: Double) -> Self {
    guard let list = keyframes, !list.isEmpty else { return self }
    let rest = Keyframes.OverlayPlace(x: x ?? 0, y: top, size: size, rotate: rotate ?? 0, opacity: opacity ?? 1)
    let p = Keyframes.overlayPlace(rest, list, at: min(to - from, max(0, t - from)))
    var b = self
    b.x = abs(p.x) < 1e-9 ? nil : p.x; b.top = p.y; b.size = min(TimelineCut.largestText, max(0, p.size))   // (down to nothing: drawn as nothing)
    b.rotate = abs(p.rotate) < 1e-9 ? nil : p.rotate; b.opacity = p.opacity >= 0.9995 ? nil : p.opacity
    b.keyframes = nil
    return b
  }
}

extension EditDocument.Overlay {
  /// It as it's drawn at timeline second `t`: its keyframes' middle, size, turn and Opacity there, and no keyframes.
  public func shown(at t: Double) -> Self {
    guard let list = keyframes, !list.isEmpty else { return self }
    let rest = Keyframes.OverlayPlace(x: x, y: y, size: size, rotate: rotate ?? 0, opacity: opacity ?? 1)
    let p = Keyframes.overlayPlace(rest, list, at: min(to - from, max(0, t - from)))
    var o = self
    o.x = p.x; o.y = p.y; o.size = min(3, max(0.005, p.size))
    o.rotate = abs(p.rotate) < 1e-9 ? nil : p.rotate; o.opacity = p.opacity >= 0.9995 ? nil : p.opacity
    o.keyframes = nil
    return o
  }
}
