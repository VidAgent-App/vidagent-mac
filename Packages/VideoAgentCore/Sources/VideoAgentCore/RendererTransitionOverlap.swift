import AVFoundation
import CoreImage

// A blending transition straddles its cut: a 0.5 s Dissolve blends from 0.25 s before the cut to 0.25 s after it, with
// both shots still moving and the video's length unchanged. Before the cut the shot showing is the outgoing one, and the
// incoming one is read from before its start (its footage ahead of its trim); after the cut the shot showing is the
// incoming one, and the outgoing one runs on past its end (its footage beyond its trim). Where a file has no more footage
// that way, its first (or last) frame is held for what's missing; a photo always has. Look.transition(at:) has the
// timing, Look.transitioned the drawing.
extension Renderer {
  /// The layer a transition's other shot's footage frame comes in on (`compose`'s `layers`).
  static let partnerLayer = -2

  /// Half a blending transition's length as set: the furthest it reaches either side of its cut.
  static func halfWindow(_ tr: EditDocument.Transition) -> Double { max(0.04, tr.dur ?? unsetLength(tr.kind)) / 2 }
  /// A transition's length when its edit gives none: the editor's for the kinds with a length of their own (TimelineCut
  /// reads it the same), 0.3 s for the older kinds, as before.
  static func unsetLength(_ kind: String) -> Double { TimelineCut.ownLengths[kind] ?? 0.3 }

  /// How far blending transition i reaches either side of its cut: half its length, but no further than the middle of
  /// the piece on either side (so it never reaches past a short piece to another shot, and two never overlap), as
  /// TimelineCut.transitionLength keeps it in the editor. (Not kept: the preview asks from two threads at once.)
  func blendHalf(_ tr: EditDocument.Transition) -> Double {
    var h = min(Self.halfWindow(tr), drawnLength(tr) / 2), start = 0.0
    for p in doc.pieces {
      let end = start + p.length
      if abs(end - tr.at) < 1e-3 || abs(start - tr.at) < 1e-3 { h = min(h, p.length / 2) }
      start = end
    }
    return max(0.01, h)
  }

  /// How long transition `tr` runs as drawn: its length, up to the cap at its cut between the pieces either side
  /// (TimelineCut.transitionCap: half the shorter), so a saved edit's reaches no further than the editor's
  /// does. Its cut is the piece start nearest `at`, within 0.05 s as the editor reads one (TimelineCut's edit reading). Where it isn't at a cut between two pieces, and for one over the picture (`over`: a
  /// card's or a B-roll's edge, not a cut's), its length.
  func drawnLength(_ tr: EditDocument.Transition) -> Double {
    let d = max(0.04, tr.dur ?? Self.unsetLength(tr.kind))
    guard tr.over != true else { return d }
    var start = 0.0, before: Double?, best: (gap: Double, cap: Double)?
    for p in doc.pieces {
      if let b = before, abs(start - tr.at) < 0.05, abs(start - tr.at) < (best?.gap ?? .infinity) {
        best = (abs(start - tr.at), TimelineCut.transitionCap(before: b, after: p.length))
      }
      before = p.length
      start += p.length
    }
    return best.map { min(d, $0.cap) } ?? d
  }

  /// The shot of a blending transition that isn't the one showing at t.
  struct TransitionPartner {
    let i: Int                       // the transition
    let incoming: Bool               // the other shot is the incoming one (t is before the cut)
    /// A timeline moment inside the other shot (a frame either side of the cut), where its piece, its keyframes, its look
    /// and its Background are read from.
    let proxy: Double
    /// The second of its footage it shows at t (a video's, as `source(at:)` gives it; a photo piece's source second),
    /// not before 0: runs on at its speed from where it is at the cut. A video's is held at its file's end on reading
    /// (`partnerTime`).
    let time: Double
    let freeze: Int?                 // a photo (or a Freeze): its freeze, drawn from its still
    let piece: EditDocument.Piece?   // its piece (none under a full-frame B-roll)
    let clip: String?, crop: EditDocument.Rect?, tilt: Double
  }

  /// The other shot of the blending transition at t, if t is in one on the main track.
  func transitionPartner(at t: Double) -> TransitionPartner? {
    guard let (i, tr, _, _, before) = transition(at: t), Self.blending(tr.kind) else { return nil }
    let eps = 1 / Double(max(1, doc.format.fps))
    // (half a frame into the incoming shot, a whole one before the cut for the outgoing one: its last frame's moment)
    let proxy = before ? tr.at + eps / 2 : tr.at - eps
    guard proxy >= 0, proxy < doc.duration else { return nil }
    if let fi = activeFreeze(at: proxy) { return photoPartner(i, freeze: fi, at: t, proxy: proxy, eps: eps, before: before) }
    return footagePartner(i, at: t, proxy: proxy, eps: eps, before: before)
  }

  /// How fast a partner's footage runs at its cut: the source seconds a timeline second, from source time `a` at its
  /// proxy and `b` at the frame next to the cut (on the far side from the cut: `before`, the incoming shot's).
  private static func partnerRate(_ a: Double?, _ b: Double?, eps: Double, before: Bool) -> Double {
    guard let a, let b else { return 1 }
    return max(0, (before ? b - a : a - b) / eps)    // (a reversed piece's footage runs back: held)
  }

  /// transitionPartner's photo (or Freeze) `fi`: its own source second (its keyframes'), carried on past its end or
  /// back before its start.
  private func photoPartner(_ i: Int, freeze fi: Int, at t: Double, proxy: Double, eps: Double, before: Bool) -> TransitionPartner {
    let edge = before ? proxy + eps : proxy - eps
    let shown = piece(at: proxy, under: true)
    var st: Double?
    if let s = shown {
      let next = piece(at: edge, under: true)
      let b = next.map { $0.piece.clip == s.piece.clip ? $0.time : s.time }
      st = s.time + (t - proxy) * Self.partnerRate(s.time, b, eps: eps, before: before)
    }
    return TransitionPartner(i: i, incoming: before, proxy: proxy, time: max(0, st ?? 0), freeze: fi, piece: shown?.piece,
                             clip: nil, crop: nil, tilt: 0)
  }

  /// transitionPartner's video: its footage's second at t, running on at its speed from where it is at the cut.
  private func footagePartner(_ i: Int, at t: Double, proxy: Double, eps: Double, before: Bool) -> TransitionPartner? {
    guard let s = source(at: proxy) else { return nil }
    let edge = before ? proxy + eps : proxy - eps
    let next = source(at: edge).flatMap { $0.clip == s.clip ? $0.time : nil }
    let shown = piece(at: proxy)?.piece
    let r = (shown?.reversed ?? false) ? 0 : Self.partnerRate(s.time, next, eps: eps, before: before)
    return TransitionPartner(i: i, incoming: before, proxy: proxy, time: max(0, s.time + (t - proxy) * r), freeze: nil,
                             piece: shown, clip: s.clip, crop: s.crop, tilt: s.tilt)
  }

  /// The second of its file a video partner is read at: its own, held on its last frame past the file's end.
  func partnerTime(_ q: TransitionPartner) -> Double {
    guard let clip = q.clip, let length = partnerSeconds[clip] else { return q.time }
    return min(q.time, max(0, length - 0.05))
  }

  /// Learns the length of each clip a transition's other shot may run past the end of, for [a, b).
  func preparePartners(from a: Double, to b: Double) async throws {
    await prepareOverlayPartners(from: a, to: b)          // (an overlay's at a join: OverlayTransitions.swift)
    for tr in doc.transitions where Self.blending(tr.kind) && tr.at + Self.halfWindow(tr) > a && tr.at - Self.halfWindow(tr) < b {
      let eps = 1 / Double(max(1, doc.format.fps))
      for moment in [tr.at - eps, tr.at + eps / 2] where moment >= 0 {
        guard let s = source(at: moment), partnerSeconds[s.clip] == nil, photoFile(s.clip) == nil, media[s.clip] != nil else { continue }
        if let d = try? await asset(s.clip).load(.duration).seconds, d.isFinite, d > 0 { partnerSeconds[s.clip] = d }
      }
    }
  }

  /// The other shot of the blending transition at t as it would be on screen (its footage framed, its look, its In or
  /// Out, its Background), `base` being its footage frame (a video's: the `partnerLayer`). nil: none to draw.
  func partnerPicture(at t: Double, base: CIImage?, scale k: Double) -> CIImage? {
    guard let q = transitionPartner(at: t) else { return nil }
    let frame = CGRect(x: 0, y: 0, width: Double(doc.format.width) * k, height: Double(doc.format.height) * k)
    let wasDrawing = drawingPartner, wasAcross = acrossFrames, wasShown = shownFrameTime
    drawingPartner = true; acrossFrames = false; shownFrameTime = nil
    defer { drawingPartner = wasDrawing; acrossFrames = wasAcross; shownFrameTime = wasShown }
    var img: CIImage, groundSource: CIImage? = nil, framed = false
    if let fi = q.freeze {
      guard stills[fi] != nil else { return nil }
      if doc.freezes[fi].piece == true, let p = q.piece {
        guard let photo = try? photoPiece(fi, p, source: q.time, t: q.proxy, scale: k, pushAt: t) else { return nil }
        img = photo
      } else {
        guard let still = try? frozen(fi, t: q.proxy, scale: k) else { return nil }
        img = still
      }
    } else {
      guard let base, !base.extent.isEmpty, !base.extent.isInfinite else { return nil }
      groundSource = base
      img = footage(t: q.proxy, base: base, baseSize: base.extent.size, crop: nil, scale: k)
      // as it is on screen: in its speaker frame, if it has one (its Opacity and Background under the frame)
      if doc.frames.contains(where: { q.proxy >= $0.from && q.proxy < $0.to }) {
        let behind = pieceGround(at: q.proxy, source: groundSource, frame: frame, scale: k) ?? colorLayer(LookMath.color(doc.background) ?? .black, frame)
        img = framedSpeaker(onFrame(img, t: q.proxy, frame: frame, over: behind).cropped(to: frame), t: q.proxy, frame: frame, scale: k)
        framed = true
      }
    }
    // on the edit's opaque canvas, as compose draws the shot showing (a cut-out photo keeps its ground)
    let background = pieceGround(at: q.proxy, source: q.freeze.flatMap { doc.freezes[$0].piece == true ? stills[$0]?.img : nil } ?? groundSource,
                                 frame: frame, scale: k)
      ?? (LookMath.color(doc.background).map { CIImage(color: $0) } ?? CIImage(color: .black)).cropped(to: frame)
    return (framed ? img.composited(over: background) : onFrame(img, t: q.proxy, frame: frame, over: background)).cropped(to: frame)
  }
}
