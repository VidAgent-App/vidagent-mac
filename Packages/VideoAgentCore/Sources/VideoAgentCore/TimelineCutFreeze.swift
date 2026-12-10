// Freeze: with a video clip selected and the playhead on it, the clip splits at the playhead and a still of the frame
// shown there goes in between, a photo piece 3 s long, so the edit gets 3 s longer. The still's picture is read by the
// app (TimelineFreeze.swift) and kept in the video's media like any added photo; this is the cut's part: where it goes,
// how the still looks, and what moves.
// - The split is the timeline's own (`split(at:)`): each half keeps its footage's timing through the clip's own mapping
//   (a speed, a curve, a velocity effect's beats), so every frame left plays and looks as before.
// - Within the shortest piece's length (0.1 s) of the clip's start or end there's no split (it would leave a sliver): the
//   still goes in before the clip, of its first frame, or after it, of its last.
// - The still is a photo piece: no sound, no speed, a photo's row. It looks as the frame did on the preview: the clip's
//   framing (its crop, or the centred crop it showed with none; its tilt; Stabilize's move at that frame folded into the
//   crop), its whole grade (Adjust, its screens, Auto adjust, Color match, the filter, and what only an AI or a video
//   style sets: duotone, bloom, halation…), its per-frame Video quality (Enhance, Reduce image noise, Super resolution),
//   Remove BG (cut out on the device, as a photo is), Stroke, Chroma key, Mask, Transform, Background and Opacity
//   (Transform and Opacity as its keyframes give them at that frame), each still the still's own to change. Not carried:
//   Animations (they belong to the clip's ends), Video quality's tools across frames (a photo greys them: Stabilize goes
//   into the crop instead; Remove flickers' brightening and Optical flow are left behind), Remove BG's brush strokes
//   (they follow the footage) and its HD way (the still is cut out on the device). stillFields lists every
//   piece field and what the still does with it.
// - What sits on the footage after the playhead (texts, stickers, effects, sound effects, beat marks, captions) moves 3 s
//   later with it, as inserting a clip moves it; music and voice-over stay where they are. A clip's own extracted sound
//   (Extract audio's track, in step with its picture) is cut with the picture, as cutFootage cuts it, so the half after
//   the still still hears its own sound in step.
// - Animations: the first half keeps the clip's In, the second its Out, the still neither. At an edge the clip keeps
//   both.
// - A transition into the clip, when the still goes in before it, stays on that cut, now into the still; the cut between
//   a still and its clip is new and has none, as a split's.
import CoreGraphics
import Foundation

extension TimelineCut {
  /// Where a Freeze of piece `i` at timeline time `t` goes: the place the still is inserted, the footage second of its
  /// frame, and whether the piece is split there. Nil when `t` isn't on the piece, or it's a photo.
  public struct FreezeSpot: Equatable, Sendable {
    /// The piece frozen.
    public let piece: Int
    /// The still's place among the pieces once it's in.
    public let still: Int
    /// The footage second of the frame it shows (the piece's own mapping of the playhead; its first frame, or the frame
    /// shown just before its end, at an edge).
    public let source: Double
    /// Whether the piece is split there (false at an edge).
    public let splits: Bool
  }

  /// What a still does with each field a piece can carry in the saved edit: every field has a decision, and a core
  /// test fails when a field is added without one.
  public enum StillField: Sendable, Equatable {
    /// The still's own (its photo, its 0–3 s, holding still).
    case own
    /// The clip's, as it is.
    case carried
    /// The clip's, changed so the still looks as the frame did (the reason says how).
    case adjusted(String)
    /// Not on the still (the reason says why).
    case dropped(String)
  }
  public static let stillFields: [String: StillField] = [
    "clip": .own, "in": .own, "out": .own,
    "pushIn": .own,                                                 // 0: a still holds still, as a photo placed by hand
    "frozen": .own,                                                 // the clip and moment it's a still of (an HDR save draws it from there)
    "crop": .adjusted("the clip's crop, or the centred crop of the frame's shape a video shows with none (a photo with none shows whole), with Stabilize's move at that frame folded in"),
    "tilt": .adjusted("the clip's, plus Stabilize's turn at that frame"),
    "grade": .adjusted("the whole grade, the fields the editor doesn't set too, Adjust's sliders and its filter's strength as its keyframes give them at that frame"),
    "quality": .adjusted("Enhance quality, Reduce image noise and Super resolution kept; Stabilize goes into the crop; Optical flow, Remove flickers and what the clip was looked at for dropped (a photo greys them)"),
    "background": .adjusted("Remove BG kept, cut out on the device as a photo is: the HD way and the brush strokes (which follow the footage) dropped"),
    "transform": .adjusted("the clip's, its place, size and turn as its keyframes give them at that frame"),
    "opacity": .adjusted("the clip's, as its keyframes give it at that frame"),
    "ground": .carried,
    "chroma": .adjusted("the clip's colour, its sliders as its keyframes give them at that frame"),
    "mask": .adjusted("the clip's shape, its place, size, turn, feather and corners as its keyframes give them at that frame"),
    "gainDb": .dropped("a photo has no sound"), "normalizeDb": .dropped("a photo has no sound"),
    "speed": .dropped("a photo has no speed"), "changePitch": .dropped("a photo has no sound or speed"), "voiceFilter": .dropped("a photo has no sound"),
    "curve": .dropped("a photo has no speed"), "velocity": .dropped("a photo has no speed (its flashes are the clip's motion)"),
    "smooth": .dropped("a photo has no speed"), "beatMarks": .dropped("a photo has no sound"),
    "enter": .dropped("Animations belong to the clip's ends"), "exit": .dropped("Animations belong to the clip's ends"),
    "combo": .dropped("a Combo belongs to the clip it moves over (each half keeps it)"),
    "changeBG": .dropped("Change BG's made picture is a photo's own, never a video's"),
    "motionBlur": .dropped("a still doesn't move, and a photo has no Motion blur: the frame as it was shot"),
    "reframe": .dropped("a photo holds still: the still's crop is where the Auto reframe had it at that frame"),
    "ownCrop": .dropped("the still's crop is its own, as it shows now"),
    "reverse": .dropped("a still has no direction: it shows the frame the reversed clip showed at the playhead"),
    "keyframes": .dropped("a still holds still: the place, size, turn, Opacity and Adjust its keyframes give at that frame become the still's own Transform, Opacity, Adjust and filter strength"),
    "disabled": .carried,                                           // Deactivate clip: a still of a hidden clip is hidden too, as both halves are
    "channelMode": .dropped("a photo has no sound"),
    "highlights": .dropped("label marks are a photo's, placed in its own pixels: a video clip has none, and the still starts with none of its own"),
  ]

  public static let freezeLength = 3.0

  public func freezeSpot(_ i: Int, at t: Double) -> FreezeSpot? {
    guard pieces.indices.contains(i), !pieces[i].photo, pieces[i].b > pieces[i].a, t.isFinite else { return nil }
    let p = pieces[i], offset = t - starts[i]
    guard offset >= -0.001, offset <= p.length + 0.001 else { return nil }     // (a millisecond either way: times are rounded to it)
    // (a reversed clip plays from its footage's end: its first frame is the one ending at `b`, its last the one at `a`)
    let first = p.reversed ? max(p.a, p.b - 0.001) : p.a, last = p.reversed ? p.a : max(p.a, p.b - 0.001)
    if offset < Self.shortest { return FreezeSpot(piece: i, still: i, source: first, splits: false) }
    if p.length - offset < Self.shortest { return FreezeSpot(piece: i, still: i + 1, source: last, splits: false) }
    // the second half's first frame, as split(at:) cuts it: the frame shown at the playhead (on a reversed clip the frame
    // ending at the cut, read a millisecond before it)
    let cut = Self.round(p.source(at: offset))
    guard cut > p.a, cut < p.b else { return nil }
    return FreezeSpot(piece: i, still: i + 1, source: p.reversed ? Self.round(cut - 0.001) : cut, splits: true)
  }

  /// Freeze: piece `i` split at timeline time `t` (or not, at an edge: freezeSpot) and a still of its frame there put in,
  /// a photo piece of `stillClip` (the frame read upright at its full size, `upright` pixels) `length` seconds long that
  /// looks as the frame did on a frame of `frame` pixels (still(of:)). What's on the footage after it moves along; the
  /// clip's own extracted sound is cut with its picture. The still's index, nil (nothing changed) when it can't.
  @discardableResult
  public mutating func freeze(_ i: Int, at t: Double, still stillClip: String, upright: CGSize, frame: CGSize,
                              length: Double = freezeLength) -> Int? {
    guard let spot = freezeSpot(i, at: t), length >= Self.shortest, upright.width > 0, upright.height > 0,
          frame.width > 0, frame.height > 0, !stillClip.isEmpty else { return nil }
    var next = self
    // (the tracks as they are now, with the extracted ones found among them: cut with their pictures from this list, by
    // these places, before the sound effects follow the footage, which can drop one and move the places, as cutFootage does)
    let old = pieces, oldStarts = starts, tracks0 = tracks, synced = syncedTracks()
    var still = Self.still(of: pieces[i], clip: stillClip, at: spot.source, upright: upright, frame: frame, length: length, under: editAdjust)
    var partsOf: [[Int]]
    if spot.splits {
      // (the second half starts at the cut: its footage's start, or on a reversed clip its footage's end)
      let cut = Self.round(old[i].source(at: t - oldStarts[i]))
      guard next.split(at: t), next.pieces.count == old.count + 1,
            old[i].reversed ? next.pieces[i + 1].b == cut : next.pieces[i + 1].a == spot.source else { return nil }
      partsOf = old.indices.map { $0 < i ? [$0] : $0 == i ? [i, i + 2] : [$0 + 2] }
      // The clip's In on the first half and its Out on the second, so it doesn't go out into the still and come in again
      // after it. A plain split keeps both on each half.
      next.pieces[i].exit = nil
      next.pieces[i + 1].enter = nil
      // an effect block over the playhead is made two there, so its second part stays on its footage after the still (a
      // split leaves a block whole; a freeze puts seconds in the middle of it)
      if next.linkage { next.splitEffects(at: Self.round(t)) }
    } else {
      partsOf = old.indices.map { $0 < spot.still ? [$0] : [$0 + 1] }
      // a transition into the clip stays on its cut, now into the still
      if spot.still == i, i > 0, let tr = next.pieces[i].transition {
        still.transition = tr; still.transitionOrigin = next.pieces[i].transitionOrigin
        next.pieces[i].transition = nil; next.pieces[i].transitionOrigin = nil
      }
    }
    let split = next.pieces
    // a filter block over the playhead colours the still too: it grows by the still's length (an effect is split instead)
    let over = Set(filterBlocks.filter { $0.from < t - 0.001 && $0.to > t + 0.001 }.map(\.id))
    next.pieces.insert(still, at: spot.still)
    next.soundsFollow(split)
    if next.linkage {
      let end = next.duration
      for i in next.filterBlocks.indices where over.contains(next.filterBlocks[i].id) {
        next.filterBlocks[i].to = Self.round(min(end, next.filterBlocks[i].to + still.length))
      }
      // the extracted sound cut with its picture from the tracks before anything moved them, then the sound effects on the
      // footage moved from the cut before to this one (the split's and the insert's own moves of them are dropped with
      // the list they made)
      next.tracks = Self.cutSynced(tracks0, synced: synced, old: old, oldStarts: oldStarts, partsOf: partsOf, new: next.pieces)
      next.soundsFollow(old, soundsOnly: true)
    }
    self = next
    return spot.still
  }

  /// The still of piece `p`'s frame at footage second `s`: a photo piece of `clip`, `length` seconds, holding still, that
  /// looks as the frame did (this file's header says what comes along). `upright`: the frame's upright pixels (the
  /// clip's, at full size, as its crop is measured); `frame`: the edit's frame.
  public static func still(of p: Piece, clip: String, at s: Double, upright: CGSize, frame: CGSize, length: Double, under: [String: Double] = [:]) -> Piece {
    var q = Piece(clip: clip, a: 0, b: round(length), photo: true, pushIn: 0)
    q.frozen = p.photo ? nil : EditDocument.Frozen(clip: p.clip, t: s, still: clip)
    // its whole grade as the edit has it (the fields the editor doesn't set too: an AI's duotone, bloom, halation…)
    q.lookOrigin = p.origin ?? p.lookOrigin
    if q.lookOrigin == nil { q.gradeRest = p.gradeRest }           // (a clip put back from the overlay lane carries its own)
    // its framing: the clip's crop, or the centred crop of the frame's shape that no crop means on a video (a photo with
    // none shows whole), with Stabilize's shift, turn and zoom at that frame folded in
    // (an Auto reframe: where its crop was at that frame)
    let box = p.reframe.map { AutoReframe.crop($0, at: s, frame: upright, aspect: frame.width / frame.height) }
      ?? p.crop?.cg ?? Framing.centred(upright, aspect: frame.width / frame.height)
    var tilt = p.tilt
    var crop = box
    if let qy = p.quality, let level = qy.stabilize, level > 0 {
      // (a reversed clip's frame looked up as the render looks it up: the one ending at the time shown, read 1 ms before it)
      let (x, y, a) = p.reversed ? qy.steadying(at: s + 0.001, aspect: frame.width / frame.height, backwards: true)
        : qy.steadying(at: s, aspect: frame.width / frame.height)
      let z = 1 + 2 * EditDocument.Quality.margin(level)
      // Stabilize on the framed picture (Quality.applied, in y-down pixels): turned by a clockwise about the frame's
      // middle, zoomed by z, shifted z times the way back; after the framing, it's one framing of a box z times smaller
      // turned a further, centred on the point that lands on the frame's middle
      let m = CGPoint(x: frame.width / 2, y: frame.height / 2)
      let steady = CGAffineTransform(translationX: -m.x, y: -m.y).concatenating(CGAffineTransform(rotationAngle: a))
        .concatenating(CGAffineTransform(scaleX: z, y: z))
        .concatenating(CGAffineTransform(translationX: m.x + z * x * frame.width, y: m.y + z * y * frame.height))
      let whole = Framing.transform(box, tilt: tilt, frame).concatenating(steady)
      let c = m.applying(whole.inverted())
      let w = box.width / z, h = box.height / z
      // (to a thousandth of a pixel and of a degree, so the saved edit stays tidy)
      crop = CGRect(x: ((c.x - w / 2) * 1000).rounded() / 1000, y: ((c.y - h / 2) * 1000).rounded() / 1000,
                    width: (w * 1000).rounded() / 1000, height: (h * 1000).rounded() / 1000)
      tilt = ((tilt + a * 180 / .pi) * 1000).rounded() / 1000
    }
    q.crop = EditDocument.Rect(crop)
    q.tilt = abs(tilt) < 1e-9 ? 0 : tilt
    // (Adjust as its keyframes give it at that frame, held)
    q.adjust = p.adjust(atSource: s, under: under); q.maps = p.maps; q.filter = p.filter; q.filterBuiltin = p.filterBuiltin; q.filterAmount = p.filterAmount(atSource: s)
    if var qy = p.quality {
      qy.stabilize = nil; qy.flow = nil; qy.deflicker = nil; qy.motion = nil; qy.spin = nil; qy.light = nil
      q.quality = qy.isEmpty ? nil : qy
    }
    // (Auto's cut-out of the still; Custom removal alone keeps its strokes, where they were painted: a still doesn't move)
    q.background = p.background.map { b in var c = b; if !Cutout.isCustom(b) { c.cutout = nil; c.strokes = nil }; return c }
    q.ground = p.ground; q.chroma = p.chroma(atSource: s); q.mask = ShapeMasks.tidy(p.mask(atSource: s))   // (its keyframes' at that frame)
    // its keyframes' place, size, turn and Opacity at that frame, held
    q.transform = Keyframes.transform(p.transform, p.keyframes, at: s); q.opacity = Keyframes.opacity(p.opacity, p.keyframes, at: s)
    q.disabled = p.disabled                                         // (a deactivated clip's still is deactivated too, as its halves are)
    return q
  }
}
