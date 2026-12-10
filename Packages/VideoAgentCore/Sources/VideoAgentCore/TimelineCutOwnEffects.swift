import Foundation

// An overlay's own effect. The editor holds it on the overlay (ClipOverlayItem.ownEffect), so a trim, a move, a split, a
// duplicate, a freeze or a transcript cut carries it as it carries the rest of the overlay, and nothing done to the main
// track or the effects lane touches it. A save writes it as an effect on the overlay alone (`object` "overlay:<id>") from
// the overlay's start to its end, marked `attached`: drawn as such an effect always was. Opened, an effect marked so is put back on its overlay.
//
// A main-track clip's own effect is the same (Piece.ownEffect): picked from the clip's Effects, it lasts from the clip's
// start to its end and goes with it (a trim, a speed, a move, a split's halves, a duplicate or a paste each with an
// effect of its own; a freeze's still has none). A save writes it as an effect on the main video (`object` nil) over the
// clip, marked `attached`: what a lane block over the clip draws, so the saved video is unchanged everywhere. Opened, one
// whose start and end are a clip's goes back on that clip; one that isn't stays a lane block.
extension TimelineCut {
  /// Overlay i's own effect as it plays: for the overlay's whole time, on it alone. Nil for none.
  public func clipOverlayOwnEffect(_ i: Int) -> EditDocument.CreatorEffect? {
    guard clipOverlays.indices.contains(i), var e = clipOverlays[i].ownEffect else { return nil }
    let o = clipOverlays[i]
    e.from = Self.round(o.from); e.to = Self.round(o.to)
    e.object = savedID(o).map { EditDocument.CreatorEffect.overlayPrefix + $0 }
    e.attached = true
    return e
  }

  /// Overlay i's own effect set to `e` (its times are the overlay's), nil to take it off. False, with nothing changed,
  /// for an effect that can't play on an overlay alone (VidAgent's own video effects only, as Object › this overlay).
  @discardableResult public mutating func setClipOverlayOwnEffect(_ i: Int, _ e: EditDocument.CreatorEffect?) -> Bool {
    guard clipOverlays.indices.contains(i) else { return false }
    guard var e else { clipOverlays[i].ownEffect = nil; return true }
    // (one more than an edit can hold, counting every overlay's own: no)
    guard EditDocument.CreatorEffect.playsOnAnOverlay(e.kind), clipOverlays[i].ownEffect != nil || drawnEffects.count < CreatorEffects.limit,
          clipOverlayID(i) != nil else { return false }
    let o = clipOverlays[i]
    e.from = Self.round(o.from); e.to = Self.round(o.to); e.attached = true
    e.object = EditDocument.CreatorEffect.overlayPrefix + (o.id ?? "")
    clipOverlays[i].ownEffect = e
    return true
  }

  /// The overlay whose own effect has this id.
  public func clipOverlayOwning(effect id: String) -> Int? { clipOverlays.firstIndex { $0.ownEffect?.id == id } }

  /// Clip i's own effect as it plays: from the clip's start to its end, on the main video. Nil for none.
  public func pieceOwnEffect(_ i: Int) -> EditDocument.CreatorEffect? {
    guard pieces.indices.contains(i), pieces[i].ownEffect != nil else { return nil }
    return pieceOwnEffect(i, start: starts[i])
  }
  /// (Clip i's, starting at `start`: the clips' starts worked out once for all of them.)
  private func pieceOwnEffect(_ i: Int, start: Double) -> EditDocument.CreatorEffect? {
    guard var e = pieces[i].ownEffect else { return nil }
    e.from = Self.round(start); e.to = Self.round(start + pieces[i].length)
    e.object = nil; e.attached = true
    return e
  }
  /// Every clip's own effect as it plays, in the clips' order.
  var pieceOwnEffects: [EditDocument.CreatorEffect] {
    guard pieces.contains(where: { $0.ownEffect != nil }) else { return [] }
    return zip(pieces.indices, starts).compactMap { pieceOwnEffect($0, start: $1) }
  }

  /// Clip i's own effect set to `e` (its times are the clip's), nil to take it off. False, with nothing changed, for an
  /// effect this build can't draw, or one more than an edit can hold. Any effect the main video takes can be one (a
  /// creator effect, Stop Motion: it's drawn on the main video, as a lane block over the clip is).
  @discardableResult public mutating func setPieceOwnEffect(_ i: Int, _ e: EditDocument.CreatorEffect?) -> Bool {
    guard pieces.indices.contains(i) else { return false }
    guard var e else { pieces[i].ownEffect = nil; return true }
    guard CreatorEffects.template(e.kind) != nil, pieces[i].ownEffect != nil || drawnEffects.count < CreatorEffects.limit else { return false }
    let s = starts[i]
    e.from = Self.round(s); e.to = Self.round(s + pieces[i].length); e.object = nil; e.attached = true
    pieces[i].ownEffect = e
    return true
  }

  /// The clip whose own effect has this id.
  public func pieceOwning(effect id: String) -> Int? { pieces.firstIndex { $0.ownEffect?.id == id } }

  /// How many own effects the clips and overlays hold: they count towards the most an edit can hold with the lane's
  /// blocks (CreatorEffects.limit), as a save writes them all.
  public var ownEffectsCount: Int { pieces.filter { $0.ownEffect != nil }.count + clipOverlays.filter { $0.ownEffect != nil }.count }

  /// What's drawn: each clip's own effect, the effects lane's blocks and each overlay's own effect, in the order a save
  /// writes them (the preview's, a save's: `apply`).
  public var drawnEffects: [EditDocument.CreatorEffect] { pieceOwnEffects + creatorEffects + clipOverlays.indices.compactMap(clipOverlayOwnEffect) }

  /// Each clip's own effect and then each overlay's as they're saved, each with an id of its own (a split's halves each
  /// have the effect, under ids of their own; one that has another's, as an AI or an older build may leave it, gets that
  /// one's with its place after it). The clips' are on the main video (`object` nil), the overlays' on them alone.
  var ownEffectsSaved: [EditDocument.CreatorEffect] {
    var seen = Set(creatorEffects.map(\.id))
    func unique(_ e: EditDocument.CreatorEffect, _ tag: String) -> EditDocument.CreatorEffect {
      var e = e
      while seen.contains(e.id) { e.id += tag }
      seen.insert(e.id)
      return e
    }
    let clips = zip(pieces.indices, starts).compactMap { i, s in pieceOwnEffect(i, start: s).map { unique($0, "-c\(i)") } }
    return clips + clipOverlays.indices.compactMap { i -> EditDocument.CreatorEffect? in
      guard let e = clipOverlayOwnEffect(i), e.object != nil else { return nil }
      return unique(e, "-\(i)")
    }
  }

  /// Pieces with no own effects, to tell whether anything else about them changed.
  static func ownless(_ p: [Piece]) -> [Piece] {
    p.contains { $0.ownEffect != nil } ? p.map { var q = $0; q.ownEffect = nil; return q } : p
  }

  /// The name overlay o is saved under: its own, or for one with an effect of its own and no name yet (none of the ways
  /// to make one leaves it so, but the save mustn't lose the effect if one does), one made from its place in the editor.
  func savedID(_ o: ClipOverlayItem) -> String? {
    if let id = o.id { return id }
    guard o.ownEffect != nil else { return nil }
    let taken = Set(clipOverlays.compactMap(\.id))
    var id = "own\(o.tag.value)"
    while taken.contains(id) { id += "x" }
    return id
  }

  /// On opening: each effect marked as an overlay's own goes back on that overlay (the one with its name lying where the
  /// effect plays, or of those with its name the one it plays most over). One whose overlay isn't there, or already has
  /// one, stays a block on the effects lane, playing as it did. One marked so on the main video goes back on the clip
  /// whose start and end it has (within a hundredth of a second); one that matches no clip, or a clip that already has
  /// one, stays a lane block the same way.
  mutating func liftOwnEffects() {
    guard creatorEffects.contains(where: { $0.attached == true }) else { return }
    var kept: [EditDocument.CreatorEffect] = []
    let s = starts
    for e in creatorEffects {
      guard e.attached == true else { kept.append(e); continue }
      if e.object == nil {
        if let k = pieces.indices.first(where: { pieces[$0].ownEffect == nil && abs(s[$0] - e.from) < 0.01 && abs(s[$0] + pieces[$0].length - e.to) < 0.01 }) {
          pieces[k].ownEffect = e
        } else {
          var lane = e; lane.attached = nil; kept.append(lane)
        }
        continue
      }
      guard let id = e.overlayID else { kept.append(e); continue }
      let named = clipOverlays.indices.filter { clipOverlays[$0].id == id && clipOverlays[$0].ownEffect == nil }
      func over(_ j: Int) -> Double { min(e.to, clipOverlays[j].to) - max(e.from, clipOverlays[j].from) }
      let exact = named.first { abs(clipOverlays[$0].from - e.from) < 0.01 && abs(clipOverlays[$0].to - e.to) < 0.01 }
      guard let j = exact ?? named.filter({ over($0) > 0 }).max(by: { over($0) < over($1) }) else {
        var lane = e; lane.attached = nil; kept.append(lane); continue
      }
      clipOverlays[j].ownEffect = e
    }
    creatorEffects = kept
  }
}
