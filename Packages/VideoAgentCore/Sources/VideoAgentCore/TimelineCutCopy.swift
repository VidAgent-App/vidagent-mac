// Copy and paste on the timeline: ⌘C keeps the selected clip, text, sound or sticker with everything set on it, and ⌘V
// puts a copy in at the playhead, on the lane it belongs to, in the same video.
import Foundation

extension TimelineCut {
  /// What ⌘C keeps: one item off its lane, as it was then, with all its settings. Its media is the video's own, so it
  /// pastes only into the video it came from.
  public enum Copied: Equatable, Sendable {
    case clip(Piece), clipOverlay(ClipOverlayItem), text(TextItem), sound(Track), sticker(OverlayItem)
  }

  /// Where a paste landed: the lane, and the copy's place on it.
  public enum Pasted: Equatable, Sendable {
    case clip(Int), clipOverlay(Int), text(Int), sound(Int), sticker(Int)
  }

  public func copied(clip i: Int) -> Copied? { pieces.indices.contains(i) && !pieces[i].isGap ? .clip(pieces[i]) : nil }
  public func copied(clipOverlay i: Int) -> Copied? { clipOverlays.indices.contains(i) ? .clipOverlay(clipOverlays[i]) : nil }
  public func copied(text i: Int) -> Copied? { texts.indices.contains(i) ? .text(texts[i]) : nil }
  public func copied(track i: Int) -> Copied? { tracks.indices.contains(i) ? .sound(tracks[i]) : nil }
  public func copied(sticker i: Int) -> Copied? { overlays.indices.contains(i) ? .sticker(overlays[i]) : nil }

  /// A copy of `item` at timeline time `t` (the playhead), on its own lane: nil when there's no room for it (a text or a
  /// sticker with less than the shortest length of video left after `t`).
  @discardableResult
  public mutating func paste(_ item: Copied, at t: Double) -> Pasted? {
    switch item {
    case .clip(let p): return pasteClip(p, at: t).map(Pasted.clip)
    case .clipOverlay(let o): return pasteClipOverlay(o, at: t).map(Pasted.clipOverlay)
    case .text(let x): return pasteText(x, at: t).map(Pasted.text)
    case .sound(let x): return pasteTrack(x, at: t).map(Pasted.sound)
    case .sticker(let x): return pasteSticker(x, at: t).map(Pasted.sticker)
    }
  }

  /// A video/photo overlay pasted to start at `t`, with fresh identity, cleared transition, and checked against the
  /// concurrent overlay limit.
  mutating func pasteClipOverlay(_ o: ClipOverlayItem, at t: Double) -> Int? {
    guard o.b > o.a, o.length >= Self.shortest - 1e-9 else { return nil }
    if o.ownEffect != nil, drawnEffects.count >= CreatorEffects.limit { return nil }
    var copy = o
    copy.tag = freshClipOverlayTag
    copy.token = ItemToken()
    copy.lift = LiftMark()
    copy.transition = nil
    copy.id = nil
    copy.layer = nil
    copy.laneRow = LaneRow()
    copy.ownEffect?.id = UUID().uuidString
    let start = Self.roundDown(max(0, t))
    copy.from = start
    let end = copy.to
    copy.ownEffect?.from = start
    copy.ownEffect?.to = end
    clipOverlays.append(copy)
    let idx = clipOverlays.count - 1
    guard clipOverlayFits(idx) else { clipOverlays.remove(at: idx); return nil }
    if copy.ownEffect != nil {
      let oid = clipOverlayID(idx)
      clipOverlays[idx].ownEffect?.object = oid
    }
    settleLayers()
    return clipOverlays.firstIndex { $0.tag.value == copy.tag.value } ?? idx
  }

  /// A clip pasted onto the main track at `t`: on a cut it goes in there; inside a clip it splits that clip at `t` and goes
  /// between the halves (within the shortest length of either end of the clip, at that end instead, where a split can't
  /// go). Everything after it on the timeline moves along by its length, as an insert moves it; music and voice-over stay.
  mutating func pasteClip(_ p: Piece, at t: Double) -> Int? {
    guard p.b > p.a, p.length > 0 else { return nil }
    // (its own effect comes along, an effect of its own: not past the most an edit can hold, the split for it counted)
    if p.ownEffect != nil, drawnEffects.count >= CreatorEffects.limit { return nil }
    let unpasted = self
    var k = pieces.count
    if let i = index(at: t), t < duration - 1e-9 {
      let into = t - starts[i]
      if into < Self.shortest { k = i }
      else if pieces[i].length - into < Self.shortest { k = i + 1 }
      else if split(at: t) { k = i + 1 }
      else { k = into < pieces[i].length / 2 ? i : i + 1 }
    }
    let old = pieces, at = k < pieces.count ? starts[k] : duration
    var copy = p
    // a new piece looking like the one copied, as Freeze's still is: the original's whole grade comes along when it was
    // read from the edit (its `origin` stays the original's alone, so what rides on that footage stays on the original)
    copy.lookOrigin = p.origin ?? p.lookOrigin
    if copy.lookOrigin == nil { copy.gradeRest = p.gradeRest }
    copy.origin = nil
    copy.pasted = UUID()                                     // (what rides on it, and on the original, each stays put)
    copy.transition = nil; copy.transitionOrigin = nil       // the cuts either side of it are new ones
    if copy.ownEffect != nil {
      guard drawnEffects.count < CreatorEffects.limit else { self = unpasted; return nil }
      copy.ownEffect?.id = UUID().uuidString
    }
    pieces.insert(copy, at: k)
    let len = copy.length
    // (by hand rather than by footage: the copy shows footage that's on the timeline elsewhere too, and the moments on it
    // stay with the original; later changes tell the two apart by `pasted`)
    soundsFollow(old, map: { $0 < at - 1e-9 ? $0 : Self.round($0 + len) })
    return k
  }

  /// A text pasted at `t` with its look, as long as it was or what's left of the video after `t`; a text on the whole
  /// video (Lasting text) stays on the whole video. Its speech stays with the text it was read from, as Duplicate leaves it.
  mutating func pasteText(_ x: TextItem, at t: Double) -> Int? {
    var copy = x
    copy.origin = nil; copy.delay = nil
    copy.speech = nil; copy.voice = nil; copy.spoken = nil
    copy.mark = TextMark()
    copy.layer = nil                                    // (a new one, where a new text goes)
    if copy.lasting == true {
      guard duration >= Self.shortest else { return nil }
      copy.from = 0; copy.to = Self.round(duration)
    } else {
      let start = Self.roundDown(max(0, t)), len = copy.length
      guard len >= Self.shortest - 1e-9 else { return nil }
      copy.from = start; copy.to = Self.round(start + len)
    }
    texts.append(copy)
    settleLayers()
    return texts.count - 1
  }

  /// A sticker pasted at `t`, in the same place on the picture, as long as it was or what's left of the video after `t`.
  mutating func pasteSticker(_ x: OverlayItem, at t: Double) -> Int? {
    var copy = x
    copy.origin = nil
    copy.layer = nil                                    // (in front, where a new one goes)
    let start = Self.roundDown(max(0, t)), len = min(copy.length, duration - start)   // (at or before the playhead: drawn there at once)
    guard len >= Self.shortest - 1e-9 else { return nil }
    copy.from = start; copy.to = Self.round(start + len)
    overlays.append(copy)
    settleLayers()
    return overlays.count - 1
  }

  /// A sound pasted to start at `t`, its whole length (it may run past the video's end, where it isn't heard, as
  /// Duplicate's copy may).
  mutating func pasteTrack(_ x: Track, at t: Double) -> Int? {
    guard x.length > 0 else { return nil }
    var copy = x
    copy.mark = TrackMark()
    let len = copy.length
    copy.from = Self.round(max(0, t)); copy.to = Self.round(copy.from + len)
    tracks.append(copy)
    return tracks.count - 1
  }
}
