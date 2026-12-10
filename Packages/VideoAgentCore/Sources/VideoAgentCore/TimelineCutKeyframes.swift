// Keyframes on the timeline editor's clips and photos:
// - The diamond button adds a keyframe at the playhead holding the clip's place, size, turn and Opacity there; with the
//   playhead on a keyframe (within half a frame of the timeline) it takes that keyframe off. A clip already holding the
//   most keyframes (1000) refuses another.
// - Everything the person does is judged by the keyframes the clip shows (those on the footage it plays; a trim hides the
//   rest and keeps them). Taking off the last one showing takes the hidden ones too, and the clip keeps the values it had
//   there as its own, so nothing jumps.
// - Changing a value (moving, pinching or turning on the preview, Transform's rulers, Opacity's slider) with the playhead
//   on a keyframe changes that keyframe; between keyframes, on a clip showing any, adds one at the playhead by itself;
//   with none showing, changes the whole clip: hidden keyframes go, and the clip keeps what it was drawing there plus the
//   change. A change that comes to what's there already does nothing.
// - Flip (Mirror) and the quarter turns (Rotate) aren't keyframed: they stay the whole clip's.
// - A keyframe sits on a moment of the footage, so it moves with it: a split gives each half the keyframes on its own
//   footage and adds one on each side of the cut holding the values there, in play order (TimelineCut.split; a reversed
//   clip's first half is its later footage); a trim hides those cut off and keeps them (dragging the edge back brings
//   them back, and the motion inside doesn't change); a speed, a curve, a velocity effect or Reverse changes when they
//   come, not where they are on the footage (reversed, the motion plays backwards with the picture); Duplicate and
//   reorder carry them; Replace keeps them on the same moments of the clip on the timeline (the new picture takes the old
//   one's keyframed place); Freeze's still takes the values at its frame.
// - Adjust's sliders go on the keyframes the same way: a slider moved with the playhead on a keyframe changes that
//   keyframe's Adjust, between keyframes adds one there, with none showing changes the whole clip. Keyframes hold no
//   Adjust until a slider first changes one; then every keyframe is given the Adjust it showed (the clip's own), so the
//   change runs from the neighbours into it and back out. Reset puts the sliders
//   back to 0 there (and HSL, Graphs, Color wheel and the Smart tools off for the whole clip: they aren't keyframed);
//   Apply to all gives every other clip the Adjust at the playhead, whole.
// - The Mask's place, size, turn, feather and round corners (its handles on the preview and its sliders) the same way,
//   lazily as Adjust; a turn written on a keyframe is the same turn nearest what showed there, so it doesn't spin back.
//   Which shape and Invert stay the whole clip's: another shape, None or Invert sets the whole clip's mask and takes the
//   keyframes' masks off.
// - Chroma key's sliders (Intensity, Shadow, Feather edge, Clean up edge) the same way, lazily as Adjust; the colour
//   taken out stays the whole clip's (another colour sets the whole clip's key and takes the keyframes' off; Reset takes
//   the key off).
// - A filter's strength (Filters' slider) the same way, lazily as Adjust. Which filter it is stays the whole clip's:
//   choosing one (or None) sets the whole clip's strength again and takes the keyframes' strengths off; Apply to all
//   gives every other clip the filter at the strength the playhead shows.
import Foundation

extension TimelineCut.Piece {
  /// What its keyframes fall back on: its own place, size, turn and Opacity.
  public var keyframeRest: EditDocument.Keyframe { Keyframes.rest(transform, opacity: opacity) }
  /// Its Transform at footage second `s` (its keyframes' values there).
  public func transform(atSource s: Double) -> EditDocument.PieceTransform? {
    keyframes.isEmpty ? transform : Keyframes.transform(transform, keyframes, at: s)
  }
  /// Its Opacity at footage second `s`, nil when it's all there.
  public func opacity(atSource s: Double) -> Double? {
    keyframes.isEmpty ? opacity : Keyframes.opacity(opacity, keyframes, at: s)
  }
  /// Its Adjust (the grade fields its sliders set) at footage second `s`: as its keyframes have it there (`under`: the
  /// edit's own grade's, which an unset one shows), its own when none holds one.
  public func adjust(atSource s: Double, under: [String: Double] = [:]) -> [String: Double] {
    keyframes.isEmpty ? adjust : Keyframes.adjust(keyframes, at: s, under: under, ownTint: adjust["tint"]) ?? adjust
  }
  /// Its Mask at footage second `s`: its place, size, turn, feather and corners as its keyframes have them there.
  public func mask(atSource s: Double) -> EditDocument.ShapeMask? {
    keyframes.isEmpty ? mask : Keyframes.mask(mask, keyframes, at: s)
  }
  /// Its Chroma key at footage second `s`: its colour, its sliders as its keyframes have them there.
  public func chroma(atSource s: Double) -> EditDocument.Chroma? {
    keyframes.isEmpty ? chroma : Keyframes.chroma(chroma, keyframes, at: s)
  }
  /// Its filter's strength (0…1) at footage second `s`: as its keyframes have it there, its own when none sets it.
  public func filterAmount(atSource s: Double) -> Double {
    keyframes.isEmpty ? filterAmount : Keyframes.filterAmount(keyframes, at: s) ?? filterAmount
  }
  /// The keyframes it shows: those on the footage it plays (a trim hides the rest).
  public var shownKeyframes: [EditDocument.Keyframe] {
    keyframes.filter { $0.t >= a - Keyframes.same && $0.t <= b + Keyframes.same }
  }
}

extension TimelineCut {
  /// How near the playhead has to be to a keyframe to be on it: half a frame of the timeline at 30 fps.
  public static let onKeyframe = 0.5 / 30

  /// The footage second of piece `i` at timeline time `t`, kept on the piece (its first frame before it, its last after).
  public func keyframeTime(_ i: Int, at t: Double) -> Double {
    let p = pieces[i], offset = min(max(0, t - starts[i]), p.length)
    return Self.round(min(p.b, max(p.a, p.source(at: offset))))
  }

  /// Where each keyframe piece `i` shows sits on the timeline (seconds), with its place in the piece's list.
  public func keyframeTimes(_ i: Int) -> [(index: Int, time: Double)] {
    guard pieces.indices.contains(i) else { return [] }
    let p = pieces[i], start = starts[i], map = p.footageMap()
    return p.keyframes.enumerated().compactMap { k, f in
      f.t >= p.a - Keyframes.same && f.t <= p.b + Keyframes.same ? (k, start + min(p.length, max(0, map.timeline(f.t)))) : nil
    }
  }

  /// The keyframe of piece `i` the playhead at `t` is on (within half a frame), nil for none or when `t` isn't on it.
  public func keyframe(_ i: Int, at t: Double) -> Int? {
    guard pieces.indices.contains(i) else { return nil }
    let start = starts[i]
    guard t >= start - Self.onKeyframe, t <= start + pieces[i].length + Self.onKeyframe else { return nil }
    return keyframeTimes(i).filter { abs($0.time - t) <= Self.onKeyframe }.min { abs($0.time - t) < abs($1.time - t) }?.index
  }

  /// Whether the diamond can add a keyframe to piece `i` at `t`: the playhead on it, not on a keyframe, room for one.
  public func canAddKeyframe(_ i: Int, at t: Double) -> Bool {
    guard pieces.indices.contains(i), keyframe(i, at: t) == nil, pieces[i].keyframes.count < Keyframes.most else { return false }
    let start = starts[i]
    return t >= start - 0.0005 && t <= start + pieces[i].length + 0.0005
  }

  /// The diamond's +: a keyframe on piece `i` at the playhead, holding its place, size, turn and Opacity there. False
  /// when it can't (canAddKeyframe).
  @discardableResult
  public mutating func addKeyframe(_ i: Int, at t: Double) -> Bool {
    guard canAddKeyframe(i, at: t) else { return false }
    let before = pieces[i].keyframes
    pieces[i].keyframes = Keyframes.adding(before, at: keyframeTime(i, at: t), rest: pieces[i].keyframeRest, under: editAdjust)
    return pieces[i].keyframes != before
  }

  /// The diamond's −: the keyframe of piece `i` under the playhead taken off. Taking off the last one showing takes the
  /// hidden ones (those a trim cut off) with it, and leaves the piece as that keyframe had it: its place, size, turn and
  /// Opacity there become the whole clip's. False when there's none there.
  @discardableResult
  public mutating func removeKeyframe(_ i: Int, at t: Double) -> Bool {
    guard let k = keyframe(i, at: t) else { return false }
    if pieces[i].shownKeyframes.count == 1 {
      let at = pieces[i].keyframes[k].t
      let place = pieces[i].transform(atSource: at), fade = pieces[i].opacity(atSource: at), look = pieces[i].adjust(atSource: at, under: editAdjust)
      let strength = pieces[i].filterAmount(atSource: at), shape = ShapeMasks.tidy(pieces[i].mask(atSource: at))
      let key = pieces[i].chroma(atSource: at).map(Self.tidyChroma)
      if let level = Keyframes.volumeDb(pieces[i].keyframes, at: at) { pieces[i].gainDb = level <= Self.muted ? Self.muted : abs(level) < 0.05 ? nil : (level * 10).rounded() / 10 }
      pieces[i].mask = shape
      pieces[i].chroma = key
      pieces[i].transform = place
      pieces[i].opacity = fade
      pieces[i].adjust = look
      pieces[i].filterAmount = strength
      pieces[i].keyframes = []
      return true
    }
    pieces[i].keyframes = Keyframes.removing(pieces[i].keyframes, at: k)
    return true
  }

  /// Piece `i`'s Transform at timeline time `t` (kept on the piece), as its keyframes have it there.
  public func transform(_ i: Int, at t: Double) -> EditDocument.PieceTransform? {
    guard pieces.indices.contains(i) else { return nil }
    return pieces[i].transform(atSource: keyframeTime(i, at: t))
  }
  /// Piece `i`'s Opacity at timeline time `t`, 0…1.
  public func opacity(_ i: Int, at t: Double) -> Double {
    guard pieces.indices.contains(i) else { return 1 }
    return pieces[i].opacity(atSource: keyframeTime(i, at: t)) ?? 1
  }
  /// The footage second a tool's panel shows piece `i` at, the playhead at `t`: the keyframe's own when the playhead is
  /// on one (within half a frame), so what a change starts from is that keyframe's, not a moment beside it.
  public func toolSource(_ i: Int, at t: Double) -> Double {
    keyframe(i, at: t).map { pieces[i].keyframes[$0].t } ?? keyframeTime(i, at: t)
  }
  /// Piece `i`'s Chroma key at timeline time `t` (kept on the piece), as its keyframes have it there: what its sliders show.
  public func chroma(_ i: Int, at t: Double) -> EditDocument.Chroma? {
    guard pieces.indices.contains(i) else { return nil }
    return pieces[i].chroma(atSource: toolSource(i, at: t))
  }
  /// Piece `i`'s Mask at timeline time `t` (kept on the piece), as its keyframes have it there: what its handles show.
  public func mask(_ i: Int, at t: Double) -> EditDocument.ShapeMask? {
    guard pieces.indices.contains(i) else { return nil }
    return pieces[i].mask(atSource: toolSource(i, at: t))
  }
  /// Piece `i`'s filter's strength at timeline time `t` (kept on the piece), as its keyframes have it there.
  public func filterAmount(_ i: Int, at t: Double) -> Double {
    guard pieces.indices.contains(i) else { return 1 }
    return pieces[i].filterAmount(atSource: keyframeTime(i, at: t))
  }
  /// Piece `i`'s Adjust at timeline time `t` (kept on the piece), as its keyframes have it there: what its sliders show.
  public func adjust(_ i: Int, at t: Double) -> [String: Double] {
    guard pieces.indices.contains(i) else { return [:] }
    return pieces[i].adjust(atSource: keyframeTime(i, at: t), under: editAdjust)
  }

  /// What a change of a value did.
  public enum KeyframeEdit: Equatable, Sendable {
    /// It changed (on a keyframe, on one added at the playhead, or the whole clip).
    case changed
    /// It came to what was already there: nothing changed, no keyframe was added.
    case unchanged
    /// Between keyframes on a clip that already has the most it can: refused (nothing changed).
    case full
  }

  /// Where a change at footage second `s` goes, judged by the keyframes the piece shows: the keyframe under the playhead
  /// (`k`), one to add at `s`, or the whole clip (none showing).
  private enum Target { case keyframe(Int), add, whole, full }
  private func target(_ i: Int, at t: Double) -> Target {
    guard !pieces[i].shownKeyframes.isEmpty else { return .whole }
    if let k = keyframe(i, at: t) { return .keyframe(k) }
    return pieces[i].keyframes.count >= Keyframes.most ? .full : .add
  }

  /// A change with no keyframe showing: the whole clip's. Hidden keyframes (those a trim cut off) go, and the clip keeps
  /// what it was drawing at the playhead as its own place, size, turn and Opacity first.
  private mutating func flatten(_ i: Int, at s: Double) {
    guard !pieces[i].keyframes.isEmpty else { return }
    let place = pieces[i].transform(atSource: s), fade = pieces[i].opacity(atSource: s), look = pieces[i].adjust(atSource: s, under: editAdjust)
    let strength = pieces[i].filterAmount(atSource: s), shape = ShapeMasks.tidy(pieces[i].mask(atSource: s))
    let key = pieces[i].chroma(atSource: s).map(Self.tidyChroma)
    if let level = Keyframes.volumeDb(pieces[i].keyframes, at: s) { pieces[i].gainDb = level <= Self.muted ? Self.muted : abs(level) < 0.05 ? nil : (level * 10).rounded() / 10 }
    pieces[i].mask = shape
    pieces[i].chroma = key
    pieces[i].keyframes = []
    pieces[i].transform = place
    pieces[i].opacity = fade
    pieces[i].adjust = look
    pieces[i].filterAmount = strength
  }

  /// The keyframe the change goes on, added at `s` when there's none there. Nil: the whole clip.
  private mutating func keyframe(for target: Target, _ i: Int, at s: Double) -> Int? {
    switch target {
    case .keyframe(let k):
      pieces[i].keyframes[k].auto = nil
      return k
    case .add:
      pieces[i].keyframes = Keyframes.adding(pieces[i].keyframes, at: s, rest: pieces[i].keyframeRest, under: editAdjust)
      return Keyframes.index(pieces[i].keyframes, at: s)
    case .whole, .full: return nil
    }
  }

  /// Piece `i`'s Transform changed at the playhead `t`: on its keyframe there, or one added there by itself between the
  /// keyframes it shows; with none showing, the whole clip's (setTransform(_:_:)). Flip and quarter turns are always the
  /// whole clip's. A change that comes to what's there already changes nothing and adds no keyframe. `nearestTurn`: a
  /// turn written on a keyframe takes the same turn nearest its neighbour's (Transform's ruler); false keeps it as given
  /// (a turn gesture, turned on and on). `keepShown`: the caller sets every value from what the playhead shows (a gesture),
  /// so on a keyframe the ones it didn't change keep the keyframe's own; false takes every value `f` sets as given.
  @discardableResult
  public mutating func setTransform(_ i: Int, at t: Double, nearestTurn: Bool = true, keepShown: Bool = false, _ f: (inout EditDocument.PieceTransform) -> Void) -> KeyframeEdit {
    guard pieces.indices.contains(i) else { return .unchanged }
    let s = keyframeTime(i, at: t), aim = target(i, at: t)
    let atKey: Double
    if case .keyframe(let k) = aim { atKey = pieces[i].keyframes[k].t } else { atKey = s }
    let now = pieces[i].transform(atSource: atKey) ?? EditDocument.PieceTransform()
    var next = now
    f(&next)
    func same(_ a: Double?, _ b: Double?, _ rest: Double) -> Bool { abs((a ?? rest) - (b ?? rest)) < 1e-6 }
    // On a keyframe (the playhead within half a frame of it), a value given as the playhead shows it, in between, was
    // left alone (a gesture hands over all four, rounded as the preview rounds them: a tenth of a pixel or degree, a
    // thousandth of the size): it keeps the keyframe's own.
    if keepShown, case .keyframe = aim, atKey != s {
      let here = pieces[i].transform(atSource: s) ?? EditDocument.PieceTransform()
      func near(_ a: Double?, _ b: Double?, _ rest: Double, _ step: Double) -> Bool { abs((a ?? rest) - (b ?? rest)) <= step / 2 + 1e-9 }
      if !same(now.x, next.x, 0), near(here.x, next.x, 0, 0.1) { next.x = now.x }
      if !same(now.y, next.y, 0), near(here.y, next.y, 0, 0.1) { next.y = now.y }
      if !same(now.zoom, next.zoom, 1), near(here.zoom, next.zoom, 1, 0.001) { next.zoom = now.zoom }
      if !same(now.rotate, next.rotate, 0), near(here.rotate, next.rotate, 0, 0.1) { next.rotate = now.rotate }
    }
    if same(now.x, next.x, 0) && same(now.y, next.y, 0) && same(now.zoom, next.zoom, 1) && same(now.rotate, next.rotate, 0)
       && (now.mirror == true) == (next.mirror == true) && ((now.turns ?? 0) % 4 + 4) % 4 == ((next.turns ?? 0) % 4 + 4) % 4 {
      return .unchanged
    }
    // only the flip or the quarter turns: the whole clip's, never a keyframe
    if same(now.x, next.x, 0) && same(now.y, next.y, 0) && same(now.zoom, next.zoom, 1) && same(now.rotate, next.rotate, 0) {
      var base = pieces[i].transform ?? EditDocument.PieceTransform()
      base.mirror = next.mirror; base.turns = next.turns
      pieces[i].transform = base.isEmpty ? nil : base
      return .changed
    }
    if case .full = aim { return .full }
    if case .whole = aim { flatten(i, at: s); setTransform(i, f); return .changed }
    guard let k = keyframe(for: aim, i, at: s) else { return .unchanged }
    // the flip and quarter turns on the clip, the place, size and turn on the keyframe
    var base = pieces[i].transform ?? EditDocument.PieceTransform()
    base.mirror = next.mirror; base.turns = next.turns
    pieces[i].transform = base.isEmpty ? nil : base
    var changed = pieces[i].keyframes[k]
    changed.x = next.x ?? 0; changed.y = next.y ?? 0; changed.zoom = next.zoom ?? 1
    var turn = next.rotate ?? 0
    if nearestTurn, !same(now.rotate, next.rotate, 0) {
      let others = pieces[i].keyframes.enumerated().filter { $0.offset != k && $0.element.rotate != nil }
      if let near = others.min(by: { abs($0.element.t - changed.t) < abs($1.element.t - changed.t) }) { turn = Keyframes.nearestTurn(turn, to: near.element.rotate!) }
    }
    changed.rotate = turn
    pieces[i].keyframes[k] = Keyframes.rounded(changed)
    pieces[i].keyframes = Keyframes.tidy(pieces[i].keyframes)
    return .changed
  }

  /// Piece `i`'s Opacity set at the playhead `t`: on its keyframe there, one added there between the keyframes it shows,
  /// or with none showing the whole clip's (setOpacity(_:_:)). The same Opacity changes nothing and adds no keyframe.
  @discardableResult
  public mutating func setOpacity(_ i: Int, _ a: Double, at t: Double) -> KeyframeEdit {
    guard pieces.indices.contains(i) else { return .unchanged }
    let s = keyframeTime(i, at: t), aim = target(i, at: t), value = (min(1, max(0, a)) * 100).rounded() / 100
    let atKey: Double
    if case .keyframe(let k) = aim { atKey = pieces[i].keyframes[k].t } else { atKey = s }
    if abs((pieces[i].opacity(atSource: atKey) ?? 1) - value) < 1e-6 { return .unchanged }
    if case .full = aim { return .full }
    if case .whole = aim { flatten(i, at: s); setOpacity(i, a); return .changed }
    guard let k = keyframe(for: aim, i, at: s) else { return .unchanged }
    pieces[i].keyframes[k].opacity = value
    return .changed
  }


  /// The first time Adjust goes on piece `i`'s keyframes: each given the Adjust it shows (the clip's own), so from then on
  /// every keyframe holds one, as the diamond's next ones will (Keyframes.at). Nothing when one already does.
  private mutating func keyframeAdjust(_ i: Int) {
    if let tint = pieces[i].adjust["tint"], pieces[i].keyframes.contains(where: { $0.grade != nil }), !pieces[i].keyframes.contains(where: { $0.grade?["tint"] != nil }) {
      for k in pieces[i].keyframes.indices where pieces[i].keyframes[k].grade != nil { pieces[i].keyframes[k].grade?["tint"] = tint }
      pieces[i].adjust["tint"] = nil
    }
    guard !pieces[i].keyframes.contains(where: { $0.grade != nil }) else { return }
    let own = Keyframes.tidyAdjust(pieces[i].adjust)
    for k in pieces[i].keyframes.indices { pieces[i].keyframes[k].grade = own }
    pieces[i].adjust["tint"] = nil                       // (the keyframes hold it now: one left at 0 everywhere is 0, not the clip's)
  }

  /// Whether piece `i`'s Adjust is on its keyframes: one of them holds Adjust.
  public func adjustKeyed(_ i: Int) -> Bool {
    pieces.indices.contains(i) && pieces[i].keyframes.contains { $0.grade != nil }
  }
  /// The desktop's Adjust row diamond: Adjust put on piece `i`'s keyframes, a keyframe added at the playhead `t` when it
  /// isn't on one; every keyframe holds the Adjust it showed, so nothing changes yet. `.unchanged` when its Adjust is
  /// keyed already, `.full` when a keyframe is needed and it has the most.
  @discardableResult
  public mutating func keyAdjust(_ i: Int, at t: Double) -> KeyframeEdit {
    guard pieces.indices.contains(i), !adjustKeyed(i) else { return .unchanged }
    if keyframe(i, at: t) == nil {
      guard pieces[i].keyframes.count < Keyframes.most else { return .full }
      pieces[i].keyframes = Keyframes.adding(pieces[i].keyframes, at: keyframeTime(i, at: t), rest: pieces[i].keyframeRest, under: editAdjust)
    }
    keyframeAdjust(i)
    return .changed
  }

  /// One of piece `i`'s Adjust sliders (`key`, a grade field: nil unsets it) set at the playhead `t`: on its keyframe
  /// there, on one added there between the keyframes it shows, or with none showing the whole clip's (setAdjust(_:_:_:)).
  /// The value it has there already changes nothing and adds no keyframe. `keyAdjust` false: a clip whose keyframes hold
  /// no Adjust yet takes the change whole, its keyframes (place, size…) left as they are; once its Adjust is keyed (the
  /// row diamond: keyAdjust) it goes on them.
  @discardableResult
  public mutating func setAdjust(_ i: Int, _ key: String, _ v: Double?, at t: Double, keyAdjust: Bool = true) -> KeyframeEdit {
    guard pieces.indices.contains(i), Adjust.keys.contains(key), v?.isFinite ?? true else { return .unchanged }
    let s = keyframeTime(i, at: t), aim = target(i, at: t), value = v.map { ($0 * 1000).rounded() / 1000 }
    let atKey: Double
    if case .keyframe(let k) = aim { atKey = pieces[i].keyframes[k].t } else { atKey = s }
    // (unset shows the edit's own grade's, else its slider's 0)
    let shows = editAdjust[key] ?? Adjust.resting(key)
    if abs((pieces[i].adjust(atSource: atKey, under: editAdjust)[key] ?? shows) - (value ?? shows)) < 1e-9 { return .unchanged }
    let keyed = keyAdjust || adjustKeyed(i)
    if case .full = aim, keyed { return .full }
    if case .whole = aim { flatten(i, at: s); setAdjust(i, key, v); return .changed }
    if !keyed { setAdjust(i, key, v); return .changed }
    keyframeAdjust(i)
    guard let k = keyframe(for: aim, i, at: s) else { return .unchanged }
    var g = pieces[i].keyframes[k].grade ?? pieces[i].adjust(atSource: pieces[i].keyframes[k].t, under: editAdjust)
    g[key] = value
    pieces[i].keyframes[k].grade = Keyframes.tidyAdjust(g)
    return .changed
  }

  /// Adjust's Reset at the playhead `t`: HSL, Graphs, Color wheel and the Smart tools off on the whole of piece `i` (they
  /// aren't keyframed), and every slider back to 0 where a slider's change would go (its keyframe there, one added there,
  /// or with none showing the whole clip). `keyAdjust` false (the desktop's): on a clip whose keyframes hold no Adjust,
  /// the whole clip's, as setAdjust's.
  @discardableResult
  public mutating func resetAdjust(_ i: Int, at t: Double, keyAdjust: Bool = true) -> KeyframeEdit {
    guard pieces.indices.contains(i) else { return .unchanged }
    let s = keyframeTime(i, at: t), aim = target(i, at: t), keyed = keyAdjust || adjustKeyed(i)
    let atKey: Double
    if case .keyframe(let k) = aim { atKey = pieces[i].keyframes[k].t } else { atKey = s }
    let sliders = !pieces[i].adjust(atSource: atKey, under: editAdjust).isEmpty
    // (between keyframes on a clip that has the most: nothing at all, not the screens alone)
    if sliders, keyed, case .full = aim { return .full }
    let screens = !pieces[i].maps.isEmpty
    pieces[i].maps = [:]
    if !sliders { return screens ? .changed : .unchanged }
    if !keyed { pieces[i].adjust = [:]; return .changed }   // (its keyframes stay)
    switch aim {
    case .full: return .full
    case .whole:
      flatten(i, at: s)
      pieces[i].adjust = [:]
      return .changed
    case .keyframe, .add:
      keyframeAdjust(i)
      guard let k = keyframe(for: aim, i, at: s) else { return .unchanged }
      pieces[i].keyframes[k].grade = [:]
      return .changed
    }
  }


  /// Piece `i`'s Mask set at the playhead `t` (its handles, its sliders, Reset): a change of its place, size, turn,
  /// feather or corners goes on its keyframe there, on one added there between the keyframes it shows, or with none
  /// showing on the whole clip; another shape, None or Invert is the whole clip's, and takes the keyframes' masks off. The
  /// first time, every keyframe is given the mask it showed (the clip's own), as Adjust's. The mask it has there already
  /// changes nothing.
  @discardableResult
  public mutating func setMask(_ i: Int, _ m: EditDocument.ShapeMask?, at t: Double, aspect: Double? = nil, absoluteTurn: Bool = false) -> KeyframeEdit {
    var worded = false
    if let next = ShapeMasks.tidy(m), pieces.indices.contains(i), let cur = pieces[i].mask, cur.kind == next.kind,
       cur.text != next.text || cur.font != next.font {
      pieces[i].mask?.text = next.text; pieces[i].mask?.font = next.font; worded = true
    }
    let edit = setMaskNumbers(i, m, at: t, aspect: aspect, absoluteTurn: absoluteTurn)
    return worded && edit == .unchanged ? .changed : edit
  }
  private mutating func setMaskNumbers(_ i: Int, _ m: EditDocument.ShapeMask?, at t: Double, aspect: Double? = nil, absoluteTurn: Bool = false) -> KeyframeEdit {
    guard pieces.indices.contains(i) else { return .unchanged }
    let next = ShapeMasks.tidy(m), s = keyframeTime(i, at: t), aim = target(i, at: t)
    let atKey: Double
    if case .keyframe(let k) = aim { atKey = pieces[i].keyframes[k].t } else { atKey = s }
    let raw = pieces[i].mask(atSource: atKey), now = ShapeMasks.tidy(raw)
    guard let next, let now, let raw, next.kind == now.kind, (next.invert == true) == (now.invert == true),
          (next.closed != false) == (now.closed != false), (next.points?.count ?? 0) == (now.points?.count ?? 0) else {
      // another shape, None, Invert, a first mask, or adding/closing Pen points: the whole clip's
      let keyed = pieces[i].keyframes.contains { $0.mask != nil }
      if next == now && !keyed { return .unchanged }
      setMask(i, next)
      for k in pieces[i].keyframes.indices { pieces[i].keyframes[k].mask = nil }
      return .changed
    }
    // only the numbers that changed: the others stay as the keyframe (or the moment) has them, so a handle, a ruler or a
    // slider moved with the playhead a little off a keyframe doesn't drag the rest towards its neighbour, and a number
    // the handles round (a feather between keyframes) doesn't count as a change
    var shown = raw.numbers
    // (a mask saved without its size: the size it's drawn at, `aspect` the picture's width for its height)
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
    if case .whole = aim { flatten(i, at: s); setMask(i, raw.with(numbers: v)); return .changed }
    if !pieces[i].keyframes.contains(where: { $0.mask != nil }), let own = pieces[i].mask {
      // (a mask saved without its size gets the size it's drawn at, so the first keyframe doesn't jump)
      let whole = aspect.flatMap { ShapeMasks.geometry(own, aspect: $0)?.mask } ?? own
      for k in pieces[i].keyframes.indices { pieces[i].keyframes[k].mask = whole.numbers }
    }
    guard let k = keyframe(for: aim, i, at: s) else { return .unchanged }
    // (a new keyframe takes what showed there; one there already keeps its own numbers that didn't change)
    var held = pieces[i].keyframes[k].mask ?? shown
    for (key, value) in v where abs(value - (shown[key] ?? .nan)) > 1e-12 || shown[key] == nil { held[key] = value }
    pieces[i].keyframes[k].mask = Keyframes.tidyMask(held.mapValues { ($0 * 1_000_000).rounded() / 1_000_000 })
    return .changed
  }


  /// A key's sliders as the whole clip's keeps them: each to a hundredth (the sliders' steps), 0 unset.
  static func tidyChroma(_ c: EditDocument.Chroma) -> EditDocument.Chroma {
    func r(_ v: Double) -> Double { (min(1, max(0, v)) * 100).rounded() / 100 }
    var k = c
    k.intensity = r(c.intensity)
    k.shadow = c.shadow.map(r).flatMap { $0 == 0 ? nil : $0 }; k.feather = c.feather.map(r).flatMap { $0 == 0 ? nil : $0 }
    k.clean = c.clean.map(r).flatMap { $0 == 0 ? nil : $0 }
    return k
  }

  /// Piece `i`'s Chroma key set at the playhead `t`: a slider's change goes on its keyframe there, on one added there
  /// between the keyframes it shows, or with none showing on the whole clip; another colour, a first key or none (Reset)
  /// is the whole clip's, and takes the keyframes' keys off. The first time, every keyframe is given the sliders it showed
  /// (the clip's own), as Adjust's. The key it has there already changes nothing.
  @discardableResult
  public mutating func setChroma(_ i: Int, _ c: EditDocument.Chroma?, at t: Double) -> KeyframeEdit {
    guard pieces.indices.contains(i) else { return .unchanged }
    let next = c.map(Self.tidyChroma), s = keyframeTime(i, at: t), aim = target(i, at: t)
    let atKey: Double
    if case .keyframe(let k) = aim { atKey = pieces[i].keyframes[k].t } else { atKey = s }
    let now = pieces[i].chroma(atSource: atKey).map(Self.tidyChroma)
    guard let next, let now, next.color.lowercased() == now.color.lowercased() else {
      let keyed = pieces[i].keyframes.contains { $0.chroma != nil }
      if next == now && !keyed { return .unchanged }
      setChroma(i, next)
      for k in pieces[i].keyframes.indices { pieces[i].keyframes[k].chroma = nil }
      return .changed
    }
    // only the sliders that changed (the panel's are to a hundredth): the others stay as the keyframe or the moment has them
    let shown = pieces[i].chroma(atSource: atKey)?.sliders ?? [:]
    let moved = next.sliders.filter { abs($0.value - (shown[$0.key] ?? .nan)) > 0.0051 || shown[$0.key] == nil }
    if moved.isEmpty { return .unchanged }
    if case .full = aim { return .full }
    if case .whole = aim {
      flatten(i, at: s)
      setChroma(i, (pieces[i].chroma ?? next).with(sliders: moved))
      return .changed
    }
    if !pieces[i].keyframes.contains(where: { $0.chroma != nil }), let own = pieces[i].chroma?.sliders {
      for k in pieces[i].keyframes.indices { pieces[i].keyframes[k].chroma = own }
    }
    guard let k = keyframe(for: aim, i, at: s) else { return .unchanged }
    pieces[i].keyframes[k].chroma = (pieces[i].keyframes[k].chroma ?? shown).merging(moved) { $1 }
    return .changed
  }


  /// Piece `i`'s filter's strength (Filters' slider, 0…1) set at the playhead `t`: on its keyframe there, on one added
  /// there between the keyframes it shows, or with none showing the whole clip's. The first time, every keyframe is
  /// given the strength it showed (the clip's own), as Adjust's. Nothing without a filter; the same strength changes
  /// nothing.
  @discardableResult
  public mutating func setFilterAmount(_ i: Int, _ v: Double, at t: Double) -> KeyframeEdit {
    guard pieces.indices.contains(i), let name = pieces[i].filter, v.isFinite else { return .unchanged }
    let s = keyframeTime(i, at: t), aim = target(i, at: t), value = (min(1, max(0, v)) * 100).rounded() / 100
    let atKey: Double
    if case .keyframe(let k) = aim { atKey = pieces[i].keyframes[k].t } else { atKey = s }
    if abs(pieces[i].filterAmount(atSource: atKey) - value) < 1e-6 { return .unchanged }
    if case .full = aim { return .full }
    if case .whole = aim { flatten(i, at: s); setFilter(i, name, amount: value, builtIn: pieces[i].filterBuiltin); return .changed }
    if !pieces[i].keyframes.contains(where: { $0.filterAmount != nil }) {
      let own = pieces[i].filterAmount
      for k in pieces[i].keyframes.indices { pieces[i].keyframes[k].filterAmount = own }
    }
    guard let k = keyframe(for: aim, i, at: s) else { return .unchanged }
    pieces[i].keyframes[k].filterAmount = value
    return .changed
  }

  /// Filters' Apply to all: piece `i`'s filter, at the strength the playhead `t` shows, on the whole of every other clip
  /// and photo (their keyframes' strengths go); piece `i` keeps its own.
  public mutating func applyFilterToAll(from i: Int, at t: Double) {
    guard pieces.indices.contains(i) else { return }
    let name = pieces[i].filter, amount = filterAmount(i, at: t), builtIn = pieces[i].filterBuiltin
    for j in pieces.indices where j != i { setFilter(j, name, amount: amount, builtIn: builtIn) }
  }

  /// A saved preset (Filters › Presets) on piece `i`: its Adjust becomes these values and screens, the whole clip's (its
  /// keyframes' Adjust goes, as Apply to all's does).
  public mutating func applyAdjustPreset(_ i: Int, values: [String: Double], maps: [String: [String: [Double]]]) {
    guard pieces.indices.contains(i) else { return }
    pieces[i].adjust = values.filter { Adjust.keys.contains($0.key) }
    pieces[i].maps = maps.filter { Adjust.mapKeys.contains($0.key) && !$0.value.isEmpty }
    for k in pieces[i].keyframes.indices { pieces[i].keyframes[k].grade = nil }
  }
  /// What Presets' None puts back on one clip (Filters › Presets): its Adjust, its screens and each keyframe's Adjust as
  /// they were before the first preset went on it. A keyframe has nothing to tell it by but where it sits, so this is
  /// kept in step with the clip's keyframes while Presets is open (`follow`, after each change to the cut). A change that
  /// leaves as many keyframes moved or changed them where they are (a drag can't take a keyframe past its neighbours,
  /// so however many drags they're in order); one that leaves more or fewer added or took off the ones whose moments are
  /// new or gone. So a keyframe dragged since gets its own Adjust back, one added since gets none (also when another was
  /// taken off, so there are as many as before), and one taken off and put back on its moment (an undo) gets its own.
  public struct AdjustBefore: Equatable, Sendable {
    public let clip: String
    let adjust: [String: Double]
    let maps: [String: [String: [Double]]]
    /// A keyframe: the moment it sat on when last looked at, and its Adjust before the preset (nil: it held none, or
    /// it was added since).
    struct Held: Equatable, Sendable { var t: Double; var grade: [String: Double]? }
    /// The clip's keyframes, in the order they're in now.
    private(set) var held: [Held]
    /// Those taken off since, each on the moment it last sat on, the latest last (an Undo brings them back in the
    /// opposite order, so the latest at a moment is the one that comes back first).
    private(set) var gone: [Held] = []

    public init(_ piece: Piece) {
      clip = piece.clip; adjust = piece.adjust; maps = piece.maps
      held = piece.keyframes.map { Held(t: $0.t, grade: $0.grade) }
    }

    /// The clip as it is after one change of the editor's (a drag, a keyframe added or taken off, an undo). Not followed
    /// change by change, it reads the whole difference as one: as many keyframes as drags, more or fewer by their moments.
    public mutating func follow(_ piece: Piece) {
      guard piece.clip == clip else { return }
      let now = piece.keyframes
      if now.count == held.count {
        for k in now.indices { held[k].t = now[k].t }
        return
      }
      func same(_ h: Held, _ t: Double) -> Bool { abs(h.t - t) < Keyframes.same }
      var left = held, next: [Held] = []
      for f in now {
        if let k = left.firstIndex(where: { same($0, f.t) }) { next.append(left.remove(at: k)) }
        else if let k = gone.lastIndex(where: { same($0, f.t) }) { next.append(gone.remove(at: k)) }
        else { next.append(Held(t: f.t, grade: nil)) }
      }
      // (all kept, even several taken off on one moment, so an Undo of each brings back its own)
      gone += left
      held = next
    }
  }

  /// Presets' None (Filters › Presets): piece `i`'s Adjust, screens and keyframes' Adjust as `before` has them (the piece
  /// before the first preset went on, followed through the changes since). Only what the presets took comes back: a
  /// keyframe moved, added or changed since keeps that.
  public mutating func restoreAdjust(_ i: Int, from before: AdjustBefore) {
    guard pieces.indices.contains(i), pieces[i].clip == before.clip else { return }
    var before = before
    before.follow(pieces[i])                              // (in step already when it was followed: this changes nothing)
    pieces[i].adjust = before.adjust
    pieces[i].maps = before.maps
    for k in pieces[i].keyframes.indices { pieces[i].keyframes[k].grade = before.held[k].grade }
  }
  /// Adjust's Apply to all: piece `i`'s Adjust as it is at the playhead `t`, with its HSL, Graphs, Color wheel and Smart
  /// tools, on the whole of every other clip and photo (their own Adjust keyframes go; their keyframes stay); piece `i`
  /// keeps its own. `overlays` (the desktop's): the clips and photos over the main track take it too.
  public mutating func applyAdjustToAll(from i: Int, at t: Double, overlays: Bool = false) {
    guard pieces.indices.contains(i) else { return }
    let values = adjust(i, at: t), maps = pieces[i].maps
    for j in pieces.indices where j != i {
      pieces[j].adjust = values
      pieces[j].maps = maps
      for k in pieces[j].keyframes.indices { pieces[j].keyframes[k].grade = nil }
    }
    if overlays { for j in clipOverlays.indices { setClipOverlayAdjust(j, all: values, maps: maps) } }
  }
  /// The same from a clip over the main track (the desktop's): overlay `j`'s Adjust and screens on every main clip and
  /// every other overlay; it keeps its own.
  public mutating func applyClipOverlayAdjustToAll(from j: Int) {
    guard clipOverlays.indices.contains(j) else { return }
    let values = clipOverlays[j].adjust, maps = clipOverlays[j].maps
    for i in pieces.indices {
      pieces[i].adjust = values
      pieces[i].maps = maps
      for k in pieces[i].keyframes.indices { pieces[i].keyframes[k].grade = nil }
    }
    for o in clipOverlays.indices where o != j { setClipOverlayAdjust(o, all: values, maps: maps) }
  }
}
