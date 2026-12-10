// Keyframes: diamonds on a clip, each holding the values it sets at a moment, the values moving from one diamond to the
// next as it plays.
//
// The stored format is one list for anything that changes over time by hand, so anything new slots in without a format
// change:
// - `t` is a moment on the owner's own clock. A clip's or photo's keyframes (EditDocument.Piece.keyframes) are at seconds
//   of its footage (a photo's: seconds into it, as its `in`/`out` are), so a split, a trim, a speed change, a speed
//   curve, 100x or a velocity effect leaves each where it was on the footage. A text's or sticker's are seconds into its
//   own time on screen, an audio clip's seconds of its sound.
// - The values are optional fields, each meaning what the owner's own field means: a clip's `x`, `y`, `zoom` and `rotate`
//   are its Transform's (edit pixels from where it sits, its size, degrees clockwise), `opacity` its Opacity (0…1),
//   `volume` its sound's level in dB. An overlay's are its own fields: `x` and `y` its middle as shares of the frame,
//   `zoom` its `size` (its width, a share of the frame's), `rotate` its turn and `opacity` its Opacity.
// - Adjust's sliders are one value of their own, `grade`: the grade's fields the sliders set (Adjust.keys, as the owner's
//   grade holds them). Present, the keyframe sets every slider: a field it holds is that number, one it leaves out is
//   unset (its slider's 0: what the edit's own grade has there, as with no keyframes, else contrast and saturation 1 and
//   the rest 0); left out, it sets none of them. Each field moves evenly between the nearest keyframes that have a
//   `grade`, from what each shows (an unset one from the edit's grade's), so nothing jumps at a keyframe; a field neither
//   of them holds stays unset. A keyframe gets one only once Adjust is keyframed on its clip: the first slider moved with
//   the playhead on or between its keyframes gives every keyframe the Adjust it showed there
//   (TimelineCutKeyframes.swift), and from then on the diamond records it too; a clip whose Adjust was never keyframed
//   saves its keyframes as before. Only a clip's or photo's are drawn: an overlay's are kept for when it goes back to the
//   main track (Maintrack) and not drawn yet. HSL, Graphs, Color wheel and the Smart tools stay the whole clip's.
// - `mask` is the clip's Mask's numbers here: its place `x`, `y`, size `w`, `h`, turn `rotate` (plain degrees, as a
//   keyframe's turn), `feather` and the rectangle's round `corners`, as its ShapeMask holds them; one it leaves out is
//   the clip's own mask's; left out, it sets none of them. Each moves evenly between the nearest keyframes that have one.
//   Which shape and Invert stay the whole clip's: choosing another shape (or None) or Invert takes them off. As Adjust, a
//   keyframe holds one only once the mask is keyframed on its clip.
// - `chroma` is the clip's Chroma key sliders here: `intensity`, `shadow`, `feather` (Feather edge) and `clean` (Clean up
//   edge), each 0…1 as its Chroma holds them; one it leaves out is the clip's own; left out, it sets none of them. The
//   colour taken out stays the whole clip's: picking another (or Reset) takes them off. As Adjust, a keyframe holds one
//   only once the key is keyframed on its clip.
// - `filterAmount` is the strength of the clip's filter (Filters, 0…1), a value as Opacity is; which filter stays the
//   whole clip's, and choosing another (or None) sets the strength of the whole clip again. As Adjust, a keyframe holds
//   one only once the strength is keyframed on its clip.
// - A value left out means the keyframe doesn't set it. Each value moves between the nearest keyframes that set it;
//   before the first that sets it and after the last, that one's holds; a value no keyframe sets is the owner's own. So a
//   later Volume-only or Opacity-only keyframe doesn't pin the place or size. The diamond records every value.
// - A turn is a plain number of degrees (720 is two full turns), moving evenly from one keyframe to the next, so a spin
//   can be set. Written from Transform's ruler or on a new keyframe it takes the same turn nearest its neighbour's, so
//   the change goes the short way unless the gesture on the preview turned it further.
// - `ease` is how the change runs from this keyframe to the next: a named curve, its own points once dragged on Edit, and
//   the part of it the stretch runs once a split or a keyframe added in the middle has cut it. "original" (a new
//   keyframe's) slows into the next keyframe; nil (an edit's from before that), "linear" and any name this build doesn't
//   know run evenly.
// - At most 1000 a thing: adding past that is refused; a split's or trim's new edge keyframe always stays, the furthest
//   hidden ones going first (capped).
import Foundation

extension EditDocument {
  /// A keyframe: a moment on its owner's clock and the values it sets there (this file's header).
  public struct Keyframe: Codable, Sendable, Equatable {
    /// The moment: a clip's or photo's footage second.
    public var t: Double
    /// Transform's place (edit pixels right and down from where it sits), size (1 as it sits) and turn (degrees clockwise).
    public var x: Double?, y: Double?
    public var zoom: Double?
    public var rotate: Double?
    /// Opacity, 0…1.
    public var opacity: Double?
    /// Volume, dB on top of the owner's levelling.
    public var volume: Double?
    /// How the change runs from here to the next keyframe; nil: evenly (Linear).
    public var ease: KeyframeEase?
    /// Adjust's sliders here, as the grade's fields they set (Adjust.keys), each left out at its slider's 0; nil: it sets
    /// none of them (the header).
    public var grade: [String: Double]?
    /// The strength of the clip's filter here, 0…1.
    public var filterAmount: Double?
    /// Its Mask's place, size, turn, feather and round corners here (Keyframes.maskKeys, as its ShapeMask holds them);
    /// one left out is the clip's own mask's; nil: it sets none of them (the header).
    public var mask: [String: Double]?
    /// Its Chroma key's sliders here (Keyframes.chromaKeys, 0…1); one left out is the clip's own; nil: it sets none of them.
    public var chroma: [String: Double]?
    /// An effect block's keyframe (EditDocument.CreatorEffect.keyframes): its sliders here, by key, each in the effect's
    /// own unit as its options keep it (CreatorEffects.Slider); one left out is the block's own.
    public var effect: [String: Double]?
    /// True when created automatically rather than by hand; cleared as soon as the user manually edits or drags the keyframe.
    public var auto: Bool? = nil
    public init(t: Double, x: Double? = nil, y: Double? = nil, zoom: Double? = nil, rotate: Double? = nil, opacity: Double? = nil,
                volume: Double? = nil, ease: KeyframeEase? = nil, grade: [String: Double]? = nil, filterAmount: Double? = nil,
                mask: [String: Double]? = nil, chroma: [String: Double]? = nil, effect: [String: Double]? = nil, auto: Bool? = nil) {
      self.t = t; self.x = x; self.y = y; self.zoom = zoom; self.rotate = rotate; self.opacity = opacity; self.volume = volume; self.ease = ease
      self.grade = grade; self.filterAmount = filterAmount; self.mask = mask; self.chroma = chroma; self.effect = effect; self.auto = auto
    }
    /// True when no animated property is set on this keyframe.
    public var isEmpty: Bool {
      x == nil && y == nil && zoom == nil && rotate == nil &&
      opacity == nil && volume == nil && grade == nil &&
      filterAmount == nil && mask == nil && chroma == nil && effect == nil
    }
  }
  /// How the change runs between a keyframe and the next: a curve's name, its own points once edited ([[x, y]…], x
  /// along the stretch's time and y along the change), and `range`, the part of the curve the stretch runs ([lo, hi],
  /// shares of the curve's time) once a cut has split it.
  public struct KeyframeEase: Codable, Sendable, Equatable {
    public var kind: String
    public var points: [[Double]]?
    public var range: [Double]?
    public init(kind: String, points: [[Double]]? = nil, range: [Double]? = nil) { self.kind = kind; self.points = points; self.range = range }
    /// How far through the change it is `f` of the way through the stretch (0…1): 0 at its start and 1 at its end, a
    /// Rebound going a little either side between.
    public func progress(_ f: Double) -> Double {
      let f = min(1, max(0, f))
      guard !KeyframeCurves.isEven(self) else { return f }
      guard let r = range, r.count == 2, r[0].isFinite, r[1].isFinite, r[1] > r[0] else { return whole(f) }
      let lo = min(1, max(0, r[0])), hi = min(1, max(lo, r[1])), a = whole(lo), b = whole(hi)
      // (a part where the curve comes back to where it began: its change is none, so it holds)
      guard abs(b - a) > 1e-6 else { return f }
      return (whole(lo + (hi - lo) * f) - a) / (b - a)
    }
  }
}

public enum Keyframes {
  public typealias Keyframe = EditDocument.Keyframe
  /// The most keyframes one thing keeps.
  public static let most = 1000
  /// Two keyframes nearer than this (seconds of the owner's clock) are one moment: times are kept to the millisecond.
  public static let same = 0.0005
  /// How far through a stretch's change it is `f` of the way through its time, by its curve: Original slows the place
  /// (x and y) into the next keyframe and changes the rest evenly; none is the even change.
  static func share(_ e: EditDocument.KeyframeEase?, _ f: Double, place: Bool) -> Double {
    guard let e else { return min(1, max(0, f)) }
    if e.kind == "original", e.points?.isEmpty ?? true, !place { return min(1, max(0, f)) }
    return e.progress(f)
  }
  /// The values a keyframe can hold, by name.
  public static var values: [(key: WritableKeyPath<Keyframe, Double?>, name: String)] = [
    (\.x, "x"), (\.y, "y"), (\.zoom, "zoom"), (\.rotate, "rotate"), (\.opacity, "opacity"), (\.volume, "volume"),
    (\.filterAmount, "filterAmount"),
  ]
  /// The furthest a turn goes either way (degrees): ten full turns.
  public static let turns = 3600.0

  /// A list as it's kept: moments that are numbers, in time order, one keyframe a moment (the later one in the list
  /// wins), values that are numbers within their range (Opacity 0…1, a size from 0.01, a turn within ±3600°). It never
  /// drops a keyframe for being one too many: `capped` does that, choosing which.
  public static func tidy(_ list: [Keyframe]) -> [Keyframe] {
    var out: [Keyframe] = []
    for var k in list where k.t.isFinite && abs(k.t) < 1e7 {
      k.t = (k.t * 1000).rounded() / 1000
      for v in values where k[keyPath: v.key].map({ !$0.isFinite || abs($0) > 1e7 }) == true { k[keyPath: v.key] = nil }
      k.opacity = k.opacity.map { min(1, max(0, $0)) }
      k.filterAmount = k.filterAmount.map { min(1, max(0, $0)) }
      k.zoom = k.zoom.map { max(0.01, $0) }
      k.volume = k.volume.map { min(40, max(-96, $0)) }   // (dB)
      k.rotate = k.rotate.map { min(turns, max(-turns, $0)) }   // (a plain number: 720 is two full turns)
      if let e = k.ease, e.kind.isEmpty || e.kind.count > 40 { k.ease = nil }
      if var e = k.ease {
        if let p = e.points { e.points = p.isEmpty ? nil : KeyframeCurves.tidy(p) }
        if let r = e.range, !(r.count == 2 && r[0].isFinite && r[1].isFinite && r[0] >= 0 && r[1] <= 1 && r[1] > r[0]) || r == [0, 1] { e.range = nil }
        k.ease = e
      }
      k.grade = k.grade.map(tidyAdjust)
      k.mask = k.mask.map(tidyMask)
      k.chroma = k.chroma.map(tidyChroma)
      k.effect = k.effect.map { $0.filter { $0.value.isFinite && abs($0.value) < 1e7 } }
      if let i = out.firstIndex(where: { abs($0.t - k.t) < same }) { out[i] = k } else { out.append(k) }
    }
    out.sort { $0.t < $1.t }
    return out
  }

  /// A list cut down to `most`, keeping the keyframes at `keep` (a split's or a trim's new edges) and those inside
  /// `shown` (the footage the piece plays) first: the hidden ones furthest from the shown footage go first, then the
  /// shown ones furthest from the edges kept. A list within the limit comes back as it was.
  public static func capped(_ list: [Keyframe], keep: [Double], shown: ClosedRange<Double>) -> [Keyframe] {
    guard list.count > most else { return list }
    func kept(_ k: Keyframe) -> Bool { keep.contains { abs($0 - k.t) < same } }
    func distance(_ k: Keyframe) -> (Int, Double) {
      if kept(k) { return (0, 0) }
      if shown.contains(k.t) { return (1, keep.map { abs($0 - k.t) }.min() ?? 0) }
      return (2, max(shown.lowerBound - k.t, k.t - shown.upperBound))
    }
    let order = list.indices.sorted { distance(list[$0]) < distance(list[$1]) }
    let stay = Set(order.prefix(most))
    return list.indices.filter(stay.contains).map { list[$0] }
  }

  /// Adjust's values kept tidy: only the fields its sliders set, as numbers (one at its slider's 0 that's set is kept: it
  /// stands for that number, not the edit's).
  static func tidyAdjust(_ g: [String: Double]) -> [String: Double] {
    g.filter { Adjust.keys.contains($0.key) && $0.value.isFinite && abs($0.value) < 1e7 }
  }

  /// The values at moment `t`. Each value comes from the nearest keyframes either side that set it, moving evenly from
  /// one to the other (the ease of the one before); before the first that sets it or after the last, that one's holds; a
  /// value no keyframe sets is `rest`'s (the owner's own; a value `rest` doesn't hold either stays out). A turn is a
  /// plain number, so from 0 to 720 it goes round twice. Adjust's `grade` is one value, each of its fields moving on its
  /// own (asked for with `only` nil). Nil when there are no keyframes.
  /// `under`: the edit's own grade's Adjust fields, which an unset field of a keyframe's Adjust shows.
  public static func at(_ list: [Keyframe], _ t: Double, rest: Keyframe, only keys: [WritableKeyPath<Keyframe, Double?>]? = nil,
                        under: [String: Double]? = nil) -> Keyframe? {
    var n = 0
    return at(list, t, rest: rest, only: keys, under: under, comparisons: &n)
  }
  /// The values a clip's picture is drawn with (a value no keyframe sets is looked for all along the list, so the
  /// drawing asks only for these).
  public static let picture: [WritableKeyPath<Keyframe, Double?>] = [\.x, \.y, \.zoom, \.rotate, \.opacity]
  /// `at` for `keys` only (nil: every value), counting the keyframes it looks at (a test checks a long list is searched
  /// by halving, whatever the machine).
  static func at(_ list: [Keyframe], _ t: Double, rest: Keyframe, only keys: [WritableKeyPath<Keyframe, Double?>]? = nil,
                 under: [String: Double]? = nil, comparisons: inout Int) -> Keyframe? {
    guard !list.isEmpty else { return nil }
    var k = rest
    k.t = t; k.ease = nil
    // the first keyframe after t, by halving (a list may be long)
    var lo = 0, hi = list.count
    while lo < hi { comparisons += 1; let m = (lo + hi) / 2; if list[m].t <= t { lo = m + 1 } else { hi = m } }
    for v in values where keys?.contains(v.key) ?? true {
      // the nearest keyframes either side that set this value (a keyframe needn't set them all)
      var before = lo - 1, after = lo
      while before >= 0, list[before][keyPath: v.key] == nil { comparisons += 1; before -= 1 }
      while after < list.count, list[after][keyPath: v.key] == nil { comparisons += 1; after += 1 }
      let hasBefore = before >= 0, hasAfter = after < list.count
      if !hasBefore && !hasAfter { continue }             // none sets it: the owner's own (rest's)
      if !hasAfter { k[keyPath: v.key] = list[before][keyPath: v.key]; continue }
      if !hasBefore { k[keyPath: v.key] = list[after][keyPath: v.key]; continue }
      let a = list[before], b = list[after], span = b.t - a.t
      let f = span > 0 ? (v.key == \.volume ? min(1, max(0, (t - a.t) / span)) : share(a.ease, (t - a.t) / span, place: v.key == \.x || v.key == \.y)) : 1
      let x = a[keyPath: v.key]!, y = b[keyPath: v.key]!
      k[keyPath: v.key] = x + (y - x) * f
    }
    if keys == nil, let g = adjust(list, after: lo, t, under: under, comparisons: &comparisons) { k.grade = g }
    if keys == nil, let m = mask(list, after: lo, t, own: rest.mask, comparisons: &comparisons) { k.mask = m }
    if keys == nil, let c = group(list, after: lo, t, \.chroma, own: rest.chroma, comparisons: &comparisons) { k.chroma = tidyChroma(c) }
    if keys == nil, let e = group(list, after: lo, t, \.effect, own: rest.effect, comparisons: &comparisons) { k.effect = e }
    return k
  }


  /// The Chroma key sliders a keyframe can hold (Chroma's fields, each 0…1).
  public static let chromaKeys: Set<String> = ["intensity", "shadow", "feather", "clean"]
  static func tidyChroma(_ c: [String: Double]) -> [String: Double] {
    c.filter { chromaKeys.contains($0.key) && $0.value.isFinite }.mapValues { min(1, max(0, $0)) }
  }
  /// A group of numbers (`at`: a keyframe's `chroma`) at moment `t` (`lo`: the first keyframe after it), from the nearest
  /// keyframes either side that have one, each number moving evenly from one to the other (one a keyframe leaves out is
  /// `own`'s, else the other's); nil when none has one.
  static func group(_ list: [Keyframe], after lo: Int, _ t: Double, _ at: KeyPath<Keyframe, [String: Double]?>, own: [String: Double]?,
                    comparisons: inout Int) -> [String: Double]? {
    var before = lo - 1, after = lo
    while before >= 0, list[before][keyPath: at] == nil { comparisons += 1; before -= 1 }
    while after < list.count, list[after][keyPath: at] == nil { comparisons += 1; after += 1 }
    let hasBefore = before >= 0, hasAfter = after < list.count
    if !hasBefore && !hasAfter { return nil }
    func filled(_ g: [String: Double]) -> [String: Double] { (own ?? [:]).merging(g.filter { $0.value.isFinite }) { $1 } }
    if !hasAfter { return filled(list[before][keyPath: at]!) }
    if !hasBefore { return filled(list[after][keyPath: at]!) }
    let a = list[before], b = list[after], span = b.t - a.t, ga = filled(a[keyPath: at]!), gb = filled(b[keyPath: at]!)
    let f = span > 0 ? share(a.ease, (t - a.t) / span, place: false) : 1
    var out: [String: Double] = [:]
    for key in Set(ga.keys).union(gb.keys) {
      guard let x = ga[key] ?? gb[key], let y = gb[key] ?? ga[key] else { continue }
      out[key] = x + (y - x) * f
    }
    return out
  }
  /// A thing's Chroma key at footage second `s`: its own colour with the sliders its keyframes give there; its own
  /// without keyframes that set them (or without a key: a keyframe's sliders alone take no colour out).
  public static func chroma(_ base: EditDocument.Chroma?, _ list: [Keyframe], at s: Double) -> EditDocument.Chroma? {
    guard let base, list.contains(where: { $0.chroma != nil }) else { return base }
    var lo = 0, hi = list.count, n = 0
    while lo < hi { let m = (lo + hi) / 2; if list[m].t <= s { lo = m + 1 } else { hi = m } }
    guard let v = group(list, after: lo, s, \.chroma, own: base.sliders, comparisons: &n) else { return base }
    // (to a hundredth, the sliders' own step: what's drawn between keyframes repeats, so fewer colour tables are made)
    return base.with(sliders: tidyChroma(v).mapValues { ($0 * 100).rounded() / 100 })
  }


  /// The Mask's numbers a keyframe can hold (ShapeMask's fields, plus Pen vertex keys `p0x..p63y`).
  public static let maskKeys: Set<String> = ["x", "y", "w", "h", "rotate", "feather", "corners", "expand"]
  public static func penPointIndex(_ key: String) -> (index: Int, isY: Bool)? {
    guard key.count >= 3, key.hasPrefix("p"), let last = key.last, last == "x" || last == "y",
          let idx = Int(key.dropFirst().dropLast()), idx >= 0, idx < ShapeMasks.penMostPoints else { return nil }
    return (idx, last == "y")
  }
  /// A keyframe's mask kept tidy: only those numbers, each in its range (a turn a plain number within ±3600°).
  static func tidyMask(_ m: [String: Double]) -> [String: Double] {
    var out: [String: Double] = [:]
    for (key, v) in m where v.isFinite {
      if penPointIndex(key) != nil {
        out[key] = min(2, max(-1, v))
        continue
      }
      guard maskKeys.contains(key) else { continue }
      switch key {
      case "x", "y": out[key] = min(0.5, max(-0.5, v))
      case "w", "h": out[key] = min(2, max(ShapeMasks.smallest, v))
      case "feather", "corners": out[key] = min(100, max(0, v))
      case "expand": out[key] = min(100, max(-100, v))
      default: out[key] = min(turns, max(-turns, v))
      }
    }
    return out
  }
  /// The Mask's numbers at moment `t` (`lo`: the first keyframe after it), from the nearest keyframes either side with a
  /// `mask`, each moving evenly from one to the other (one a keyframe leaves out is `own`'s, the clip's own mask's, else
  /// the other's); nil when none has one.
  static func mask(_ list: [Keyframe], after lo: Int, _ t: Double, own: [String: Double]?, comparisons: inout Int) -> [String: Double]? {
    var before = lo - 1, after = lo
    while before >= 0, list[before].mask == nil { comparisons += 1; before -= 1 }
    while after < list.count, list[after].mask == nil { comparisons += 1; after += 1 }
    let hasBefore = before >= 0, hasAfter = after < list.count
    if !hasBefore && !hasAfter { return nil }
    func filled(_ m: [String: Double]) -> [String: Double] { (own ?? [:]).merging(tidyMask(m)) { $1 } }
    if !hasAfter { return filled(list[before].mask!) }
    if !hasBefore { return filled(list[after].mask!) }
    let a = list[before], b = list[after], span = b.t - a.t, ma = filled(a.mask!), mb = filled(b.mask!)
    let f = span > 0 ? share(a.ease, (t - a.t) / span, place: false) : 1
    var out: [String: Double] = [:]
    for key in Set(ma.keys).union(mb.keys) {
      guard let x = ma[key] ?? mb[key], let y = mb[key] ?? ma[key] else { continue }
      out[key] = x + (y - x) * f
    }
    return out
  }
  /// A thing's Mask at footage second `s`: its own shape and Invert with the place, size, turn, feather and corners its
  /// keyframes give there; its own without keyframes that set them (or without a mask: a keyframe's numbers alone are no
  /// shape).
  public static func mask(_ base: EditDocument.ShapeMask?, _ list: [Keyframe], at s: Double) -> EditDocument.ShapeMask? {
    guard let base, list.contains(where: { $0.mask != nil }) else { return base }
    var lo = 0, hi = list.count, n = 0
    while lo < hi { let m = (lo + hi) / 2; if list[m].t <= s { lo = m + 1 } else { hi = m } }
    guard let v = mask(list, after: lo, s, own: base.numbers, comparisons: &n) else { return base }
    return base.with(numbers: v)
  }

  /// Adjust's values at moment `t` (`lo`: the first keyframe after it), from the nearest keyframes either side with a
  /// `grade`, each field moving evenly from what one shows to what the other does (an unset one shows `under`'s, the edit's
  /// own grade's, else its slider's 0); a field neither holds stays unset. Nil when none has one (the owner's own hold).
  static func adjust(_ list: [Keyframe], after lo: Int, _ t: Double, under: [String: Double]?, comparisons: inout Int) -> [String: Double]? {
    var before = lo - 1, after = lo
    while before >= 0, list[before].grade == nil { comparisons += 1; before -= 1 }
    while after < list.count, list[after].grade == nil { comparisons += 1; after += 1 }
    let hasBefore = before >= 0, hasAfter = after < list.count
    if !hasBefore && !hasAfter { return nil }
    if !hasAfter { return tidyAdjust(list[before].grade!) }
    if !hasBefore { return tidyAdjust(list[after].grade!) }
    let a = list[before], b = list[after], span = b.t - a.t, ga = tidyAdjust(a.grade!), gb = tidyAdjust(b.grade!)
    let f = span > 0 ? share(a.ease, (t - a.t) / span, place: false) : 1
    var out: [String: Double] = [:]
    for key in Set(ga.keys).union(gb.keys) {
      let shows = under?[key] ?? Adjust.resting(key), x = ga[key] ?? shows, y = gb[key] ?? shows, v = x + (y - x) * f
      if abs(v - shows) > 1e-9 { out[key] = v }          // (what an unset one shows: left unset)
    }
    return out
  }
  /// The strength of a thing's filter at footage second `s` as its keyframes have it, nil when none sets it (its own holds).
  public static func filterAmount(_ list: [Keyframe], at s: Double) -> Double? {
    guard list.contains(where: { $0.filterAmount != nil }) else { return nil }
    return at(list, s, rest: Keyframe(t: 0), only: [\.filterAmount])?.filterAmount.map { min(1, max(0, $0)) }
  }
  /// Adjust's values at footage second `s` as a thing's keyframes have them (the grade's fields, each unset at its
  /// slider's 0); nil when no keyframe sets them, so its own Adjust holds.
  /// `under`: the edit's own grade's Adjust fields (what an unset one shows).
  public static func adjust(_ list: [Keyframe], at s: Double, under: [String: Double]? = nil) -> [String: Double]? {
    guard list.contains(where: { $0.grade != nil }) else { return nil }
    var lo = 0, hi = list.count, n = 0
    while lo < hi { let m = (lo + hi) / 2; if list[m].t <= s { lo = m + 1 } else { hi = m } }
    return adjust(list, after: lo, s, under: under, comparisons: &n)
  }
  /// The same, with `ownTint`, the owner's own tint, where none of its keyframes holds a tint: the tint became Adjust's
  /// Hue after keyframes held Adjust, so a clip keyframed before keeps its own tint all along, as it was drawn (Adjust
  /// put on keyframes since gives them the clip's tint: TimelineCut.keyframeAdjust).
  public static func adjust(_ list: [Keyframe], at s: Double, under: [String: Double]? = nil, ownTint: Double?) -> [String: Double]? {
    guard var v = adjust(list, at: s, under: under) else { return nil }
    if let ownTint, !list.contains(where: { $0.grade?["tint"] != nil }) { v["tint"] = ownTint }
    return v
  }

  /// `angle`, or the same turn a whole number of turns away, whichever is nearest `near` (degrees): a turn set from
  /// Transform's ruler or on a new keyframe goes the short way from its neighbour.
  public static func nearestTurn(_ angle: Double, to near: Double) -> Double {
    angle + 360 * ((near - angle) / 360).rounded()
  }

  /// The keyframe at moment `t` (within `within`, the nearest), nil for none.
  public static func index(_ list: [Keyframe], at t: Double, within: Double = same) -> Int? {
    let near = list.indices.min { abs(list[$0].t - t) < abs(list[$1].t - t) }
    return near.flatMap { abs(list[$0].t - t) <= within ? $0 : nil }
  }

  /// The list with a keyframe added at `t` holding the values there (rest's where there are no keyframes yet), its
  /// numbers kept tidy; the same list when one's already at `t` or the list is full.
  public static func adding(_ list: [Keyframe], at t: Double, rest: Keyframe, fine: Bool = false, under: [String: Double]? = nil) -> [Keyframe] {
    guard index(list, at: t) == nil, list.count < most else { return list }
    var k = at(list, t, rest: rest, under: under) ?? rest
    k.t = t; k.ease = KeyframeCurves.newEase(in: list, for: k)
    // a new keyframe in the middle of a stretch cuts its curve there: each half runs its own part of it
    var list = list
    let c = cutting(list, at: t)
    if c.cut { list = c.list; k.ease = c.ease }
    return tidy(list + [rounded(k, fine: fine)])
  }

  /// The list without keyframe `k`. The stretches either side of it, when they're two parts of one curve a cut made (the
  /// same curve, the first part ending where the second begins), are one again: the whole curve back across them.
  public static func removing(_ list: [Keyframe], at k: Int) -> [Keyframe] {
    guard list.indices.contains(k) else { return list }
    var out = list
    // (the part before is on the keyframe before, or further back when the stretch was a value's that keyframe doesn't
    // set: `cutting`)
    func continues(_ a: EditDocument.KeyframeEase?, _ b: EditDocument.KeyframeEase) -> Bool {
      guard let a, a.kind == b.kind, a.points == b.points else { return false }
      return abs((a.range ?? [0, 1])[1] - (b.range ?? [0, 1])[0]) < 1e-6
    }
    // (further back only past keyframes that don't set any of its values: then its stretch ran across them)
    let sets = curving
    func reaches(_ j: Int) -> Bool {
      j == k - 1 || !sets.contains { set in set(list[j]) && list[(j + 1)..<k].contains(where: set) }
    }
    if let b = list[k].ease, let j = (0..<k).last(where: { continues(list[$0].ease, b) }), reaches(j), let a = list[j].ease {
      let ra = a.range ?? [0, 1], rb = b.range ?? [0, 1]
      var joined = a
      joined.range = ra[0] <= 1e-9 && rb[1] >= 1 - 1e-9 ? nil : [ra[0], rb[1]]
      out[j].ease = joined
    }
    out.remove(at: k)
    return out
  }

  /// What a keyframe sets that runs its curve, each read on its own by `at` (a sound's level moves evenly: not one).
  static var curving: [(Keyframe) -> Bool] {
    var out: [(Keyframe) -> Bool] = []
    for v in values where v.key != \.volume {
      let key = v.key
      out.append { (k: Keyframe) -> Bool in k[keyPath: key] != nil }
    }
    out.append { (k: Keyframe) -> Bool in k.grade != nil }
    out.append { (k: Keyframe) -> Bool in k.mask != nil }
    out.append { (k: Keyframe) -> Bool in k.chroma != nil }
    out.append { (k: Keyframe) -> Bool in k.effect != nil }
    return out
  }

  /// A new keyframe at `t` cutting the curve it falls in, as `at` reads it: each value runs from the nearest keyframe
  /// before that sets it to the nearest after (a keyframe needn't set every value, and the AI's edits don't always), so
  /// the keyframe starting the stretch has its curve cut where `t` falls in that stretch, and the new keyframe runs the
  /// rest. Exact when the stretches crossing `t` all start at one keyframe and end at one. Where they start at several,
  /// one new keyframe can't carry them all: the one starting latest is cut and the new keyframe runs its rest (the one
  /// before `t`'s, as before: an even one there stays even), and of the values one keyframe starts, the stretch ending
  /// soonest decides. A keyframe further back than the one before `t` is
  /// cut only when everything it starts runs past `t` (`removing` joins it back the same way). `cut` false: no keyframe
  /// either side of `t`.
  static func cutting(_ list: [Keyframe], at t: Double) -> (list: [Keyframe], ease: EditDocument.KeyframeEase?, cut: Bool) {
    let lo = list.firstIndex { $0.t > t } ?? list.count        // the first keyframe after t
    guard lo > 0, lo < list.count else { return (list, nil, false) }
    let sets = curving
    var ends: [Int: Int] = [:]                                // a keyframe starting a stretch across t: its soonest end
    for set in sets {
      guard let a = list[..<lo].lastIndex(where: set), let b = list[lo...].firstIndex(where: set) else { continue }
      ends[a] = min(ends[a] ?? b, b)
    }
    var out = list
    // the stretch starting latest (one further back only when everything it starts runs past t)
    let latest = ends.keys.max()
    let a = latest.flatMap { a in a == lo - 1 || !sets.contains { set in set(list[a]) && list[(a + 1)..<lo].contains(where: set) } ? a : nil }
    guard let a, let end = ends[a] else {                     // none: the stretch to the next keyframe, as before
      let halves = cutCurve(list[lo - 1].ease, at: (t - list[lo - 1].t) / (list[lo].t - list[lo - 1].t))
      out[lo - 1].ease = halves.first
      return (out, halves.second, true)
    }
    let halves = cutCurve(list[a].ease, at: (t - list[a].t) / (list[end].t - list[a].t))
    out[a].ease = halves.first
    return (out, halves.second, true)
  }

  /// A stretch's curve cut `g` of the way through its time: the part each side runs (an even change stays as it is).
  public static func cutCurve(_ e: EditDocument.KeyframeEase?, at g: Double) -> (first: EditDocument.KeyframeEase?, second: EditDocument.KeyframeEase?) {
    guard let e, !KeyframeCurves.isEven(e), g.isFinite, g > 0, g < 1 else { return (e, e) }
    return (e.cut(0, g), e.cut(g, 1))
  }

  /// The values a keyframe holds rounded as they're saved: a thousandth of a pixel and of a degree, a ten-thousandth of
  /// a size and of Opacity (a keyframe a split adds holds the value between two exactly enough). `fine`: an overlay's,
  /// whose place is shares of the frame, to a millionth (a millionth of a share, a thousandth of a pixel or so) and its
  /// size to a millionth.
  public static func rounded(_ k: Keyframe, fine: Bool = false) -> Keyframe {
    var k = k
    func r(_ v: Double?, _ by: Double) -> Double? { v.map { ($0 * by).rounded() / by } }
    let place = fine ? 1_000_000.0 : 1000
    k.x = r(k.x, place); k.y = r(k.y, place); k.rotate = r(k.rotate, 1000); k.zoom = r(k.zoom, fine ? 1_000_000 : 10_000); k.opacity = r(k.opacity, 10_000)
    k.volume = r(k.volume, 100)
    k.filterAmount = r(k.filterAmount, 10_000)
    k.mask = k.mask.map { tidyMask($0.mapValues { ($0 * 1_000_000).rounded() / 1_000_000 }) }
    k.chroma = k.chroma.map { tidyChroma($0.mapValues { ($0 * 1_000_000).rounded() / 1_000_000 }) }
    k.effect = k.effect.map { $0.mapValues { ($0 * 1_000_000).rounded() / 1_000_000 } }
    k.grade = k.grade.map { tidyAdjust($0.mapValues { ($0 * 1_000_000).rounded() / 1_000_000 }) }
    return k
  }

  /// The part of a list from `x` to `y` (nil: everything beyond that side is kept, as a trim keeps what it hides), with
  /// a keyframe added at each new edge holding the values there, so the part moves exactly as the whole did. Empty stays
  /// empty.
  public static func part(_ list: [Keyframe], from x: Double?, to y: Double?, rest: Keyframe, shown: ClosedRange<Double>? = nil, fine: Bool = false,
                          under: [String: Double]? = nil) -> [Keyframe] {
    guard !list.isEmpty else { return list }
    // each new edge added to the whole list in turn, cutting the curve of the stretch it falls in (the keyframe before
    // it runs the first part, the edge's own the rest), so two edges in one stretch each cut it
    var whole = list
    let edges = [x, y].compactMap { $0 }
    for edge in edges where index(whole, at: edge) == nil {
      var k = at(whole, edge, rest: rest, under: under)!
      k.t = edge
      // (before every keyframe there's no stretch to take a curve from: a new one's, Original in a new edit)
      k.ease = whole.last(where: { $0.t < edge }).map(\.ease) ?? KeyframeCurves.newEase(in: whole, for: k)
      let c = cutting(whole, at: edge)
      if c.cut { whole = c.list; k.ease = c.ease }
      whole = tidy(whole + [rounded(k, fine: fine)])
    }
    let out = whole.filter { k in (x.map { k.t >= $0 - same } ?? true) && (y.map { k.t <= $0 + same } ?? true) }
    // (one too many after a new edge: the new edges stay, the furthest hidden ones go first)
    let lo = x ?? shown?.lowerBound ?? out.map(\.t).min() ?? 0, hi = y ?? shown?.upperBound ?? out.map(\.t).max() ?? 0
    return capped(tidy(out), keep: edges, shown: min(lo, hi)...max(lo, hi))
  }

  /// A piece's keyframes split at footage second `cut` into its first and second halves in play order (a reversed
  /// piece plays the footage after the cut first): each keeps those on its own footage and those a trim hid beyond its
  /// outer end, with one at the cut holding the values there, so the two move exactly as the whole did.
  public static func split(_ list: [Keyframe], at cut: Double, reversed: Bool, rest: Keyframe, a: Double, b: Double, fine: Bool = false,
                           under: [String: Double]? = nil) -> (first: [Keyframe], second: [Keyframe]) {
    let before = part(list, from: nil, to: cut, rest: rest, shown: a...cut, fine: fine, under: under)
    let after = part(list, from: cut, to: nil, rest: rest, shown: cut...b, fine: fine, under: under)
    return reversed ? (after, before) : (before, after)
  }

  /// The list with every moment moved by `by` (a photo whose left edge moved keeps its keyframes where they were on it).
  public static func shifted(_ list: [Keyframe], by: Double) -> [Keyframe] {
    by == 0 ? list : tidy(list.map { var k = $0; k.t += by; return k })
  }

  // MARK: a clip's or photo's keyframes

  /// What a clip's keyframes fall back on: its own Transform's place, size and turn and its Opacity. (Not its Adjust: a
  /// keyframe holds that only once Adjust is keyframed on it, TimelineCutKeyframes.swift.)
  public static func rest(_ transform: EditDocument.PieceTransform?, opacity: Double?) -> Keyframe {
    Keyframe(t: 0, x: transform?.x ?? 0, y: transform?.y ?? 0, zoom: transform?.zoom ?? 1, rotate: transform?.rotate ?? 0, opacity: opacity ?? 1)
  }
  /// A clip's Transform at footage second `s`: its own flip and quarter turns, the place, size and turn its keyframes
  /// give there (nil when that comes to nothing).
  public static func transform(_ base: EditDocument.PieceTransform?, _ list: [Keyframe], at s: Double) -> EditDocument.PieceTransform? {
    guard let k = at(list, s, rest: rest(base, opacity: nil), only: picture) else { return base }
    var t = base ?? EditDocument.PieceTransform()
    t.x = k.x == 0 ? nil : k.x; t.y = k.y == 0 ? nil : k.y
    // (a Rebound curve can take a size a little past its keyframes': never to nothing)
    t.zoom = k.zoom == 1 ? nil : k.zoom.map { max(0.01, $0) }; t.rotate = k.rotate == 0 ? nil : k.rotate
    return t.isEmpty ? nil : t
  }
  /// A clip's Opacity at footage second `s` (nil: all there).
  public static func opacity(_ base: Double?, _ list: [Keyframe], at s: Double) -> Double? {
    guard let k = at(list, s, rest: rest(nil, opacity: base), only: [\.opacity]), let a = k.opacity else { return base }
    return a >= 0.999 ? nil : a
  }
}

extension Keyframes {

  /// Where an overlay is: its middle (shares of the frame), its width (a share of the frame's), its turn (degrees
  /// clockwise) and its Opacity (0…1).
  public struct OverlayPlace: Equatable, Sendable {
    public var x: Double, y: Double, size: Double, rotate: Double, opacity: Double
    public init(x: Double, y: Double, size: Double, rotate: Double, opacity: Double) {
      self.x = x; self.y = y; self.size = size; self.rotate = rotate; self.opacity = opacity
    }
    /// As a keyframe holds it (`zoom` is its size).
    public var keyframe: Keyframe { Keyframe(t: 0, x: x, y: y, zoom: size, rotate: rotate, opacity: opacity) }
  }
  /// An overlay at footage second `s`: the place, size, turn and Opacity its keyframes give there, its own (`base`)
  /// where none sets one.
  public static func overlayPlace(_ base: OverlayPlace, _ list: [Keyframe], at s: Double) -> OverlayPlace {
    guard let k = at(list, s, rest: base.keyframe, only: picture) else { return base }
    return OverlayPlace(x: k.x ?? base.x, y: k.y ?? base.y, size: max(0.01, k.zoom ?? base.size), rotate: k.rotate ?? base.rotate,
                        opacity: min(1, max(0, k.opacity ?? base.opacity)))
  }
}

extension EditDocument.ClipOverlay {
  /// Its own place, size, turn and Opacity, with no keyframes.
  public var restingPlace: Keyframes.OverlayPlace { Keyframes.OverlayPlace(x: x, y: y, size: size, rotate: rotate ?? 0, opacity: opacity ?? 1) }
  /// Where it is at timeline second `t`: its keyframes' place, size, turn and Opacity at the footage second showing
  /// then, its own without keyframes.
  public func placed(at t: Double) -> Keyframes.OverlayPlace {
    guard let k = keyframes, !k.isEmpty else { return restingPlace }
    return Keyframes.overlayPlace(restingPlace, k, at: source(at: t))
  }
  /// Its Chroma key at footage second `s`: its own colour, the sliders as its keyframes have them there, as a piece's.
  public func chroma(atSource s: Double) -> EditDocument.Chroma? {
    guard let k = keyframes, !k.isEmpty else { return chroma }
    return Keyframes.chroma(chroma, k, at: s)
  }
  /// Its Mask at footage second `s`: its own shape and Invert, the place, size, turn, feather and corners as its
  /// keyframes have them there, as a piece's.
  public func mask(atSource s: Double) -> EditDocument.ShapeMask? {
    guard let k = keyframes, !k.isEmpty else { return mask }
    return Keyframes.mask(mask, k, at: s)
  }
}

extension EditDocument.Piece {
  /// Its Transform at footage second `s`, its keyframes' place, size and turn there.
  public func transform(atSource s: Double) -> EditDocument.PieceTransform? {
    guard let k = keyframes, !k.isEmpty else { return transform }
    return Keyframes.transform(transform, k, at: s)
  }
  /// Its Opacity at footage second `s`.
  public func opacity(atSource s: Double) -> Double? {
    guard let k = keyframes, !k.isEmpty else { return opacity }
    return Keyframes.opacity(opacity, k, at: s)
  }
  /// Its own grade at footage second `s`: Adjust's sliders as its keyframes have them there, one unset at its slider's 0
  /// (so the edit's grade, `under`, shows, as with no keyframes), and its filter's strength; its own grade where no
  /// keyframe sets them.
  public func grade(atSource s: Double, under: EditDocument.Grade? = nil) -> EditDocument.Grade? {
    guard let k = keyframes, !k.isEmpty else { return grade }
    let values = Keyframes.adjust(k, at: s, under: under?.adjustValues, ownTint: grade?.tint), amount = grade?.filter == nil ? nil : Keyframes.filterAmount(k, at: s)
    guard values != nil || amount != nil else { return grade }
    var g = grade ?? EditDocument.Grade()
    if let values { g = g.adjusted(values) }
    // (all of it is written out, never left to the edit grade's strength under it)
    if let amount { g.filterAmount = amount }
    return g == EditDocument.Grade() ? nil : g
  }
  /// Whether its keyframes change its grade: its Adjust (one has a `grade`) or its filter's strength.
  public var keyframesGrade: Bool { keyframes?.contains { $0.grade != nil || $0.filterAmount != nil } == true }
  /// Its Mask at footage second `s`: its place, size, turn, feather and corners as its keyframes have them
  /// there, its own shape and Invert.
  public func mask(atSource s: Double) -> EditDocument.ShapeMask? {
    guard let k = keyframes, !k.isEmpty else { return mask }
    return Keyframes.mask(mask, k, at: s)
  }
  /// Its Chroma key at footage second `s`: its own colour, the sliders as its keyframes have them there.
  public func chroma(atSource s: Double) -> EditDocument.Chroma? {
    guard let k = keyframes, !k.isEmpty else { return chroma }
    return Keyframes.chroma(chroma, k, at: s)
  }
}

extension EditDocument.Chroma {
  /// Its sliders as a keyframe holds them (Keyframes.chromaKeys; 0 when unset).
  public var sliders: [String: Double] { ["intensity": intensity, "shadow": shadow ?? 0, "feather": feather ?? 0, "clean": clean ?? 0] }
  /// The same colour with these sliders (a keyframe's), each 0…1 (0: unset).
  public func with(sliders v: [String: Double]) -> EditDocument.Chroma {
    var c = self
    func unit(_ x: Double) -> Double { min(1, max(0, x)) }
    if let x = v["intensity"] { c.intensity = unit(x) }
    if let x = v["shadow"] { c.shadow = unit(x) == 0 ? nil : unit(x) }
    if let x = v["feather"] { c.feather = unit(x) == 0 ? nil : unit(x) }
    if let x = v["clean"] { c.clean = unit(x) == 0 ? nil : unit(x) }
    return c
  }
}

extension EditDocument.ShapeMask {
  /// Its numbers as a keyframe holds them (Keyframes.maskKeys): those it has, and its place, turn and feather (0 when
  /// unset) and a rectangle's corners.
  public var numbers: [String: Double] {
    var out: [String: Double] = ["x": x ?? 0, "y": y ?? 0, "rotate": rotate ?? 0, "feather": feather ?? 0]
    if let w { out["w"] = w }
    if let h { out["h"] = h }
    if kind == "rectangle" { out["corners"] = corners ?? 0 }
    if kind == "pen" || expand != nil { out["expand"] = expand ?? 0 }
    if kind == "pen", let pts = points {
      for (i, pt) in pts.prefix(ShapeMasks.penMostPoints).enumerated() where pt.count >= 2 {
        out["p\(i)x"] = pt[0]
        out["p\(i)y"] = pt[1]
      }
    }
    return out
  }
  /// The same shape and Invert with these numbers (a keyframe's), each in its range.
  public func with(numbers v: [String: Double]) -> EditDocument.ShapeMask {
    var m = self
    if let x = v["x"] { m.x = min(0.5, max(-0.5, x)) }
    if let y = v["y"] { m.y = min(0.5, max(-0.5, y)) }
    if let w = v["w"] { m.w = min(2, max(ShapeMasks.smallest, w)) }
    if let h = v["h"] { m.h = min(2, max(ShapeMasks.smallest, h)) }
    if let r = v["rotate"] { m.rotate = r }
    if let f = v["feather"] { m.feather = min(100, max(0, f)) }
    if let c = v["corners"] { m.corners = min(100, max(0, c)) }
    if let e = v["expand"] { m.expand = abs(e) < 1e-6 ? nil : min(100, max(-100, e)) }
    if m.kind == "pen", var pts = m.points {
      for i in pts.indices where pts[i].count >= 2 {
        if let px = v["p\(i)x"] { pts[i][0] = min(2, max(-1, px)) }
        if let py = v["p\(i)y"] { pts[i][1] = min(2, max(-1, py)) }
      }
      m.points = pts
    }
    return m
  }
}

extension EditDocument.Grade {
  /// Adjust's slider field `key` (Adjust.keys), by name; nil for unset or another field.
  public subscript(adjust key: String) -> Double? {
    get {
      switch key {
      case "exposure": return exposure
      case "brightness": return brightness
      case "contrast": return contrast
      case "saturation": return saturation
      case "brilliance": return brilliance
      case "sharpen": return sharpen
      case "clarity": return clarity
      case "highlights": return highlights
      case "shadows": return shadows
      case "whites": return whites
      case "blacks": return blacks
      case "temperature": return temperature
      case "tint": return tint
      case "hue": return hue
      case "fade": return fade
      case "vignette": return vignette
      case "grain": return grain
      default: return nil
      }
    }
    set {
      switch key {
      case "exposure": exposure = newValue
      case "brightness": brightness = newValue
      case "contrast": contrast = newValue
      case "saturation": saturation = newValue
      case "brilliance": brilliance = newValue
      case "sharpen": sharpen = newValue
      case "clarity": clarity = newValue
      case "highlights": highlights = newValue
      case "shadows": shadows = newValue
      case "whites": whites = newValue
      case "blacks": blacks = newValue
      case "temperature": temperature = newValue
      case "tint": tint = newValue
      case "hue": hue = newValue
      case "fade": fade = newValue
      case "vignette": vignette = newValue
      case "grain": grain = newValue
      default: break
      }
    }
  }
  /// This grade with Adjust's slider fields as `values` has them (Adjust.keys; one `values` leaves out unset, or
  /// `under`'s where it has one: the grade it's drawn on top of).
  public func adjusted(_ values: [String: Double], under: EditDocument.Grade? = nil) -> EditDocument.Grade {
    var g = self
    for key in Adjust.keys { g[adjust: key] = values[key] ?? under?[adjust: key] }
    return g
  }
}
