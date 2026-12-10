// Freeze on a video overlay: one tap, no panel, one undo step. The overlay is split at the playhead and a 3.0 s still of
// the frame shown there goes in between, a photo overlay (the frame read on the device, as a main-track clip's Freeze
// reads it: TimelineFreeze.swift) that keeps how the overlay looked: its Crop (where its Auto reframe had it at that
// frame) and Crop's Rotate, its Adjust and filter, its Mask, its Remove BG and Chroma key, its Blend and Opacity, its
// Video quality's Enhance quality, Reduce image noise and Super resolution, and where its keyframes had it then (held).
// What moves: with nothing later on the overlay's row the still goes in at the playhead on that row and the rest of the
// overlay moves 3 s later on it; with another overlay later on that row (one the rest would run into) that one doesn't
// move: the part before the playhead stays, and the still and the rest go onto a new row below, the still at the playhead
// and the rest straight after it. Within the shortest length (0.1 s) of its start there's no split: the still goes in
// before it, of its first frame; of its end, after it, of its last.
import CoreGraphics
import Foundation

extension TimelineCut {
  /// Where a Freeze of overlay `i` at timeline second `t` goes: the footage second of the frame the still shows, whether
  /// the overlay is split there, and where the still starts. Nil when `t` isn't on it, or it's a photo.
  public struct OverlayFreezeSpot: Equatable, Sendable {
    public let overlay: Int
    /// The footage second of the frame it shows.
    public let source: Double
    /// Whether the overlay is split there (false at an edge).
    public let splits: Bool
    /// Where the still starts on the timeline.
    public let at: Double
    /// Whether the still goes before the whole overlay (at its start), so all of it moves.
    public let before: Bool
  }

  public func clipOverlayFreezeSpot(_ i: Int, at t: Double) -> OverlayFreezeSpot? {
    guard clipOverlays.indices.contains(i), !clipOverlays[i].photo, t.isFinite else { return nil }
    let o = clipOverlays[i], offset = t - o.from
    guard offset >= -0.001, offset <= o.length + 0.001 else { return nil }
    // (its first frame and the one shown just before its end: a reversed one's are its footage's last and first; at its
    // end, on the first thousandth at or past it, never on top of it, however its speed rounds)
    let first = o.reversed ? max(o.a, o.b - 0.001) : o.a, last = o.reversed ? o.a : max(o.a, o.b - 0.001)
    if offset < Self.shortest { return OverlayFreezeSpot(overlay: i, source: first, splits: false, at: o.from, before: true) }
    if o.length - offset < Self.shortest { return OverlayFreezeSpot(overlay: i, source: last, splits: false, at: Self.ceilMs(o.to), before: false) }
    let cut = Self.round(t)
    // (where Split cuts it, so the two agree: a cut that would leave a half too short has no Freeze there; the frame is
    // the rest's first: a reversed one's the frame ending at the cut, read a millisecond before it, as a piece's)
    var trial = self
    guard let right = trial.splitClipOverlay(i, at: cut) else { return nil }
    let r = trial.clipOverlays[right]
    return OverlayFreezeSpot(overlay: i, source: r.reversed ? max(r.a, r.b - 0.001) : r.a, splits: true, at: cut, before: false)
  }

  /// Freeze: overlay `i` split at timeline second `t` (or not, at an edge) and a still of its frame there put in, a photo
  /// overlay of `stillClip` (the frame read upright at its full size, `upright` pixels, the size its crop is measured
  /// in) `length` seconds long; the rest of the overlay after it, on its row or a new one below (this file's header).
  /// The still's index, nil (nothing changed) when it can't (one more overlay than can show at once, among them).
  @discardableResult
  public mutating func freezeClipOverlay(_ i: Int, at t: Double, still stillClip: String, upright: CGSize, length: Double = freezeLength) -> Int? {
    guard let spot = clipOverlayFreezeSpot(i, at: t), length >= Self.shortest, upright.width > 0, upright.height > 0, !stillClip.isEmpty else { return nil }
    var next = self
    let rows = clipOverlayRows, row = rows[i], o = clipOverlays[i]
    // (its place where its keyframes have it on the frame the still shows)
    var still = Self.overlayStill(of: o, place: clipOverlayPlace(i, at: min(max(o.timeline(of: spot.source), o.from), o.to - 0.001)), clip: stillClip, at: spot.source, upright: upright, length: length)
    // the overlay's parts: the one before the still (stays) and the one after it (moves), by their places in `next`
    var rest: Int?
    if spot.splits {
      guard let right = next.splitClipOverlay(i, at: spot.at) else { return nil }
      // (its In on the part before, its Out on the part after: it doesn't go out into the still and come in again)
      next.clipOverlays[i].exit = nil
      next.clipOverlays[right].enter = nil
      rest = right
    } else if spot.before {
      rest = i
    }
    // does the rest, moved on by the still's length, run into another overlay on its row? (the overlay itself and its
    // own parts aside); with no rest, does the still?
    // (the still starts on the first thousandth at or past the part before it, which a curve's split can end a hair past
    // the cut: the two never overlap, nor the still and the rest)
    let starts = spot.splits ? Self.ceilMs(max(spot.at, next.clipOverlays[i].to)) : spot.at
    still.from = starts
    let moved = rest.map { r in (next.clipOverlays[r].from, max(next.clipOverlays[r].to + length, starts + length + next.clipOverlays[r].length)) } ?? (starts, starts + length)
    let others = clipOverlays.indices.filter { $0 != i && rows[$0] == row }
    let room = !others.contains { j in clipOverlays[j].from < moved.1 - 1e-9 && moved.0 < clipOverlays[j].to - 1e-9 }
    if let r = rest { next.clipOverlays[r].from = Self.round(starts + length) }
    // the effects on it alone (Object › this overlay) stay on its footage: those over the part that moves (from the
    // playhead to where the overlay ended) move on with it, one across either end made two there; those before it, and
    // after its end (another half of it, split before, has the same name and doesn't move), stay. None on the still.
    if let id = o.id, let r = rest {
      let at = spot.splits ? spot.at : o.from, end = o.to, by = next.clipOverlays[r].from - at
      func cut(_ list: [EditDocument.CreatorEffect], at t: Double) -> [EditDocument.CreatorEffect] {
        list.flatMap { e -> [EditDocument.CreatorEffect] in
          guard e.overlayID == id, e.from < t - 0.001, e.to > t + 0.001 else { return [e] }
          var left = e, right = e
          right.id = UUID().uuidString
          left.to = Self.round(t); right.from = Self.round(t)
          // (an effect's keyframes count from its own start)
          (left.keyframes, right.keyframes) = Self.splitEffectKeyframes(e, at: t)
          return [left, right]
        }
      }
      var parts = cut(cut(next.creatorEffects, at: at), at: end)
      parts = parts.map { e in
        guard e.overlayID == id, e.from >= at - 0.001, e.to <= end + 0.001 else { return e }
        var m = e; m.from = Self.round(e.from + by); m.to = Self.round(e.to + by); return m
      }
      // (more blocks than an edit can hold: no Freeze, rather than one whose effects don't follow its footage)
      guard parts.count + next.ownEffectsCount <= CreatorEffects.limit else { return nil }
      next.creatorEffects = parts
    }
    // (its own name, after the split's right half has had one)
    still.tag = next.freshClipOverlayTag
    // the still in just behind the rest (or after the overlay at its end), so the two are drawn as the overlay was
    let at = rest ?? (i + 1)
    next.clipOverlays.insert(still, at: at)
    let stillTag = still.tag.value, restTag = rest.map { next.clipOverlays[$0 + 1].tag.value }
    let left = spot.before ? nil : Optional(o.tag.value)
    // rows: every other overlay keeps the row it had, the part before stays on the overlay's row, and the still and the
    // rest go on that row with room, else the one below (each seated among the rows the others had, by name: the list's
    // order, which the rows are read from, changes as each is seated)
    let want = room ? row : row + 1
    var rowOf: [Int: Int] = Dictionary(uniqueKeysWithValues: clipOverlays.indices.map { (clipOverlays[$0].tag.value, rows[$0]) })
    rowOf[stillTag] = want
    if let r = restTag { rowOf[r] = want }
    if let l = left { rowOf[l] = row }
    for tag in [stillTag, restTag].compactMap({ $0 }) {
      guard let k = next.clipOverlays.firstIndex(where: { $0.tag.value == tag }) else { continue }
      let among = next.clipOverlays.map { rowOf[$0.tag.value] ?? 0 }
      let now = next.seatClipOverlay(k, wanting: want, among: among)
      rowOf[tag] = Self.clipOverlayRows(next.clipOverlays)[now]          // (the row it's on now, for the next one's seat)
    }
    // (no more showing at once than can: the still, and the rest where it went)
    guard let k = next.clipOverlays.firstIndex(where: { $0.tag.value == stillTag }), next.clipOverlayFits(k, was: clipOverlaysShowing(with: i)) else { return nil }
    if let tag = restTag, let r = next.clipOverlays.firstIndex(where: { $0.tag.value == tag }), !next.clipOverlayFits(r, was: clipOverlaysShowing(with: i)) { return nil }
    self = next
    return k
  }

  /// The still of overlay `o`'s frame at footage second `s`: a photo overlay of `clip`, `length` seconds, that looks as
  /// the frame did on the frame: `place` its place, size, turn and Opacity there (its keyframes', held), its crop where
  /// its Auto reframe had it then, and its look (this file's header says what comes along). Its start is the caller's.
  static func overlayStill(of o: ClipOverlayItem, place: Keyframes.OverlayPlace?, clip: String, at s: Double, upright: CGSize, length: Double) -> ClipOverlayItem {
    var q = o
    q.origin = nil                                      // (its own: nothing another build wrote on the video comes along)
    q.clip = clip; q.photo = true; q.a = 0; q.b = round(length)
    q.lift = LiftMark(); q.id = nil
    q.ownEffect = nil                                   // (none on the still, as the effects on the overlay alone)
    q.speed = 1; q.curve = nil; q.velocity = nil; q.smooth = nil
    q.gainDb = nil; q.changePitch = false; q.voiceFilter = nil
    q.motionBlur = nil; q.beatMarks = nil
    q.enter = nil; q.exit = nil; q.combo = nil           // (Animations belong to the overlay's ends; a Combo to its footage's length)
    // its crop where its Auto reframe had it at that frame, held (a photo's crop stays where it's put)
    q.crop = o.crop(atSource: s, whole: upright).map { EditDocument.Rect(x: ($0.minX * 10).rounded() / 10, y: ($0.minY * 10).rounded() / 10,
                                                                          w: ($0.width * 10).rounded() / 10, h: ($0.height * 10).rounded() / 10) }
    q.reframe = nil
    // its Video quality's tools that work on one picture (Enhance quality, Reduce image noise, Super resolution), as a
    // main-track clip's still keeps them; Stabilize and Remove flickers work across frames and go (a main-track still
    // folds Stabilize's zoom into its crop; an overlay's doesn't yet, so a steadied overlay's still is the frame unzoomed)
    q.quality = o.quality?.onAStill
    // Remove BG: Auto's cut-out is made again for the still; Custom removal keeps its strokes where they were painted
    q.background = o.background.map { b in var c = b; if !Cutout.isCustom(b) { c.cutout = nil; c.strokes = nil }; return c }
    // where its keyframes had it at that frame, held as its own place
    if let p = place {
      q.x = p.x; q.y = p.y; q.size = p.size
      q.rotate = abs(p.rotate) < 1e-9 ? nil : p.rotate
      q.opacity = p.opacity >= 0.9995 ? nil : p.opacity
    }
    // its Chroma key, its sliders as its keyframes had them at that frame (as a main-track clip's still keeps its key)
    q.chroma = o.chroma(atSource: s).map(Self.tidyChroma)
    q.mask = ShapeMasks.tidy(o.mask(atSource: s))
    q.keyframes = []
    q.frozen = EditDocument.Frozen(clip: o.clip, t: s, still: clip)
    return q
  }
}
