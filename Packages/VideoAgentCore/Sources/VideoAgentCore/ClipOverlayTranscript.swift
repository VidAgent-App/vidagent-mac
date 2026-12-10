// Transcript on a video overlay: the overlay's own words, and Edit's Remove cutting a word's footage out of that overlay
// alone. The list is the main track's (TimelineCut.transcript, TimelineCutWords.swift) made from the overlay's own
// footage and timing as one piece (ClipOverlayItem.timing: its trim, speed, curve, velocity effect, Reverse), placed
// where the overlay starts: so a word's time goes through the same mapping a piece's does. A reversed overlay lists
// nothing (its speech plays backwards, as a reversed piece's), nor does a muted one (as captions skip it); a photo has no
// Transcript. Remove: the overlay split at the removed words and the gap closed on its own row only. It is the main
// track's cutFootage on one overlay (cutClipOverlayFootage): the picked words' footage less the words that stay, a part
// left shorter than the shortest length going with the cut unless it holds speech that stays; each part kept cut as a
// split cuts it (its keyframes with one added at each new edge, a curve cut, a velocity effect's beats kept on their
// footage; its crop, mask, grade, beats, Auto reframe and the rest as they were); the parts laid back to back from where
// it started, in play order (reversed: its later footage first). Its In on the first part and its Out on the last (it
// doesn't go out and come back in mid-sentence, as Freeze leaves them). Effects on it alone stay on their footage: one
// across a cut made two there, those over what went gone, the rest moved up with their part. Nothing else moves: the main
// track, the other rows, and an overlay later on the same row.
import Foundation

extension TimelineCut {
  /// Whether overlay j takes Transcript: a video (a photo overlay has none).
  public func clipOverlayTakesTranscript(_ j: Int) -> Bool { clipOverlays.indices.contains(j) && !clipOverlays[j].photo }

  /// Whether overlay j's sound is off (its Volume at 0, or so low captions don't hear it: -40 dB, as the list skips a
  /// muted piece).
  public func clipOverlayMuted(_ j: Int) -> Bool { clipOverlays.indices.contains(j) && (clipOverlays[j].gainDb ?? 0) <= -40 }

  /// Overlay j's words and pauses in timeline order, as its Transcript lists them: the main track's list
  /// (transcript(words:dips:corrections:)) of its footage played as it plays it, from where it starts. Empty for a photo,
  /// a reversed or muted overlay, or a clip with no words.
  public func clipOverlayTranscript(_ j: Int, words: [String: [Word]], dips: [String: [Double]], corrections: [String: String] = [:]) -> [TranscriptItem] {
    guard clipOverlayTakesTranscript(j) else { return [] }
    let o = clipOverlays[j]
    var solo = self
    var p = o.timing
    p.gainDb = o.gainDb
    solo.pieces = [p]
    solo.tracks = []                                     // (no track makes it heard: an overlay's sound is its own)
    return solo.transcript(words: words, dips: dips, corrections: corrections).map { item in
      var m = item
      m.start += o.from; m.end += o.from
      return m
    }
  }

  /// The part of overlay `o` from footage `x` to `y`, timed as it was there (a split's way): its keyframes with one at
  /// each new edge (those a trim hid beyond its old edges kept), its curve or velocity effect cut to the footage left.
  static func overlayPart(of o: ClipOverlayItem, _ x: Double, _ y: Double) -> ClipOverlayItem {
    guard x != o.a || y != o.b else { return o }
    var q = o
    q.a = x; q.b = y
    q.keyframes = Keyframes.part(o.keyframes, from: x == o.a ? nil : x, to: y == o.b ? nil : y, rest: o.keyframeRest, shown: x...y, fine: true)
    q.cutTiming(from: o, to: x, y)
    return q
  }

  /// Stretches of footage cut out of overlay i and the gap closed on its own row (this file's header). `keep` (the words
  /// not picked) is never cut, whatever the stretches. Returns the timeline seconds the overlay got shorter by; 0, and
  /// nothing changed, when nothing would be cut, when it would leave no footage, or when its effects would be more blocks
  /// than an edit holds.
  @discardableResult
  public mutating func cutClipOverlayFootage(_ i: Int, _ spans: [FootageSpan], keep: [FootageSpan] = []) -> Double {
    guard clipOverlays.indices.contains(i) else { return 0 }
    var next = self
    guard let r = next.cutOverlay(i, spans, keep: keep, gone: false), r.cut > 0 else { return 0 }
    self = next
    return r.cut
  }

  /// Transcript's Remove on overlay i: the picked words' and pauses' footage cut out of it, every other word of its clip
  /// kept whole (speech(_:outside:)). Seconds it got shorter by.
  @discardableResult
  public mutating func cutClipOverlayWords(_ i: Int, _ picked: [FootageSpan], words: [String: [Word]]) -> Double {
    guard clipOverlays.indices.contains(i) else { return 0 }
    return cutClipOverlayWords(tags: [clipOverlays[i].tag.value], picked, words: words)
  }

  /// Transcript's Remove on an overlay that is already in parts (an earlier Remove made them; the panel lists them all, by
  /// their names, `tags`): each part cut as above, and each part that started where the one before it ended (they were one
  /// overlay) moved up to where that one ends now, so the overlay closes up as one; a part apart from the others (moved
  /// away by hand) stays where it starts. A part all of whose footage goes is taken off the lane, unless it's the last
  /// left. One step: 0, and nothing changed, when nothing would be cut or nothing would be left.
  @discardableResult
  public mutating func cutClipOverlayWords(tags: [Int], _ picked: [FootageSpan], words: [String: [Word]]) -> Double {
    let order = clipOverlays.filter { tags.contains($0.tag.value) && !$0.photo }.sorted { $0.from < $1.from }
    guard let clip = order.first?.clip else { return 0 }
    let spans = picked.filter { $0.clip == clip }, keep = Self.speech(words.filter { $0.key == clip }, outside: picked)
    var next = self, total = 0.0, end: (was: Double, now: Double)?
    for o in order {
      guard let k = next.clipOverlays.firstIndex(where: { $0.tag.value == o.tag.value }) else { continue }
      // (straight after the part before it, as it was: where that one ends now)
      let start = end.flatMap { abs(o.from - $0.was) < 0.002 ? Self.ceilMs($0.now) : nil }
      guard let r = next.cutOverlay(k, spans, keep: keep, from: start, gone: true) else { return 0 }
      total += r.cut
      end = (o.to, r.end)
    }
    // (none of it left at all: nothing done)
    let had = Set(clipOverlays.map(\.tag.value))
    guard total > 0, next.clipOverlays.contains(where: { tags.contains($0.tag.value) || !had.contains($0.tag.value) }) else { return 0 }
    self = next
    return Self.round(total)
  }

  /// Overlay i cut (cutFootage's way, on it alone) and laid out from `start` (nil: where it starts), its effects on it
  /// alone following their footage: how much shorter it got and where it ends now; (0, its end) when nothing changes. Nil
  /// when it can't: its effects would be more blocks than an edit holds, or (`gone` false) none of it would be left. With
  /// `gone`, a part none of which is left comes off the lane (with what was on it alone over it).
  mutating func cutOverlay(_ i: Int, _ spans: [FootageSpan], keep: [FootageSpan], from start: Double? = nil, gone: Bool) -> (cut: Double, end: Double)? {
    guard clipOverlays.indices.contains(i), !clipOverlays[i].photo else { return nil }
    let o = clipOverlays[i], begin = start ?? o.from
    var kept = [o]
    if o.b > o.a, let ranges = FootageSpan.merged(spans)[o.clip] {
      let mustStay = (FootageSpan.merged(keep)[o.clip] ?? []).filter { $0.b > o.a && $0.a < o.b }
      // the cuts inside it, on the millisecond but never past their stretch, and never into what must stay (cutFootage's)
      var cuts: [(a: Double, b: Double)] = []
      for r in ranges where r.b > o.a + 0.0005 && r.a < o.b - 0.0005 {
        var bits = [(a: r.a <= o.a + 0.0005 ? o.a : Self.ceilMs(r.a), b: r.b >= o.b - 0.0005 ? o.b : Self.floorMs(r.b))]
        for k in mustStay {
          bits = bits.flatMap { c -> [(a: Double, b: Double)] in
            guard k.b > c.a, k.a < c.b else { return [c] }
            return [(c.a, min(c.b, Self.floorMs(k.a))), (max(c.a, Self.ceilMs(k.b)), c.b)]
          }
        }
        cuts += bits.filter { $0.b > $0.a + 0.0005 }
      }
      if !cuts.isEmpty {
        cuts.sort { $0.a < $1.a }
        var footage: [(a: Double, b: Double)] = [], x = o.a
        for c in cuts { if c.a > x + 0.0005 { footage.append((x, c.a)) }; x = max(x, c.b) }
        if x < o.b - 0.0005 { footage.append((x, o.b)) }
        func holds(_ x: Double, _ y: Double) -> Bool { mustStay.contains { $0.b > x && $0.a < y } }
        // a part shorter than the shortest length goes with the cut, unless it holds speech that must stay (and under
        // 2 ms it goes anyway), as cutFootage's
        kept = footage.map { Self.overlayPart(of: o, $0.a, $0.b) }.filter { q in
          q.length >= Self.shortest - 1e-9 || holds(q.a, q.b) && q.length >= Self.tiniest
        }
        if kept.isEmpty && !gone { return nil }
        if o.reversed { kept.reverse() }               // (a reversed overlay plays its later footage first)
      }
    }
    if kept == [o] && abs(begin - o.from) < 1e-9 { return (0, o.to) }
    // where each part was on the timeline, and where it goes: back to back from `begin` (each from the first thousandth
    // at or past the one before's end, so two never overlap and the lane's rows don't change)
    var moves: [(old0: Double, old1: Double, new0: Double)] = []
    let base = freshClipOverlayTag.value, onlyMoved = kept == [o]
    var ownRoom = CreatorEffects.limit - drawnEffects.count
    for n in kept.indices {
      let first = o.reversed ? kept[n].b : kept[n].a, last = o.reversed ? kept[n].a : kept[n].b
      let new0 = n == 0 ? begin : Self.ceilMs(kept[n - 1].to)
      moves.append((o.timeline(of: first), o.timeline(of: last), new0))
      kept[n].from = new0
      guard !onlyMoved else { continue }                          // (only moved: still the clip it was)
      kept[n].tag = n == 0 ? o.tag : ClipOverlayTag(base + n - 1)   // (the first keeps its name: it stays selected)
      if n > 0, kept[n].ownEffect != nil {
        if ownRoom > 0 { kept[n].ownEffect?.id = UUID().uuidString; ownRoom -= 1 } else { kept[n].ownEffect = nil }
      }
      kept[n].lift = LiftMark()                                       // (not the clip it was)
      if n > 0 { kept[n].enter = nil }
      if n < kept.count - 1 { kept[n].exit = nil }
    }
    // the effects on it alone stay on their footage: cut at each part's old edges and the overlay's own, those over
    // what went gone, the rest moved with their part (others, another part of it among them, untouched)
    if let id = o.id {
      var list = creatorEffects
      for t in Set([o.from, o.to] + moves.flatMap { [$0.old0, $0.old1] }).sorted() { list = Self.cutEffects(list, on: id, at: t) }
      list = list.compactMap { e in
        guard e.overlayID == id, e.from >= o.from - 0.001, e.to <= o.to + 0.001 else { return e }
        let mid = (e.from + e.to) / 2
        guard let m = moves.first(where: { mid >= $0.old0 - 1e-9 && mid <= $0.old1 + 1e-9 }) else { return nil }
        var moved = e
        moved.from = Self.round(e.from + m.new0 - m.old0); moved.to = Self.round(e.to + m.new0 - m.old0)
        return moved
      }
      guard list.count + ownEffectsCount <= CreatorEffects.limit else { return nil }
      creatorEffects = list
    }
    clipOverlays.replaceSubrange(i...i, with: kept)
    settleLayers()                                       // (the parts where the overlay was among the texts and stickers)
    let end = kept.last?.to ?? begin
    return (Self.round(o.length - (end - begin)), end)
  }

  /// The effects on overlay `id` alone, one across timeline second `t` made two there (as a split makes it).
  static func cutEffects(_ list: [EditDocument.CreatorEffect], on id: String, at t: Double) -> [EditDocument.CreatorEffect] {
    list.flatMap { e -> [EditDocument.CreatorEffect] in
      guard e.overlayID == id, e.from < t - 0.001, e.to > t + 0.001 else { return [e] }
      var left = e, right = e
      right.id = UUID().uuidString
      left.to = Self.round(t); right.from = Self.round(t)
      (left.keyframes, right.keyframes) = Self.splitEffectKeyframes(e, at: t)
      return [left, right]
    }
  }
}

extension TranscriptCache {
  /// The list of an overlay in parts (`overlays`, by their places now: TimelineCut.clipOverlayTranscript of each, in
  /// timeline order), kept until one of them, the clip's words or the captions' word fixes change. A cache is used for one
  /// kind of list: the editor keeps one for the main track and one for an overlay.
  public mutating func transcript(_ cut: TimelineCut, overlays js: [Int], wordsRevision: Int,
                                  words: () -> (words: [String: [Word]], dips: [String: [Double]])) -> [TranscriptItem] {
    let js = js.filter { cut.clipOverlays.indices.contains($0) }.sorted { cut.clipOverlays[$0].from < cut.clipOverlays[$1].from }
    return transcript(keyedBy: OverlayKey(items: js.map { cut.clipOverlays[$0] }, words: wordsRevision, corrections: cut.captionEdits.corrections)) {
      guard !js.isEmpty else { return [] }
      let (w, d) = words()
      // the parts in timeline order, each with its last word, so a word Remove cut between two parts leaves its
      // punctuation on the word before, as on the main track (TimelineCut.keepPunctuation)
      var items: [TranscriptItem] = [], shown: [(piece: TimelineCut.Piece, last: Int?)] = []
      for j in js {
        let had = items.count
        items += cut.clipOverlayTranscript(j, words: w, dips: d, corrections: cut.captionEdits.corrections)
        shown.append((cut.clipOverlays[j].timing, items.indices.last { $0 >= had && !items[$0].isPause }))
      }
      TimelineCut.keepPunctuation(of: shown, in: &items, words: w, corrections: cut.captionEdits.corrections)
      return items.sorted { $0.start != $1.start ? $0.start < $1.start : $0.isPause && !$1.isPause }
    }
  }
  struct OverlayKey: Equatable { var items: [TimelineCut.ClipOverlayItem]; var words: Int; var corrections: [String: String] }
}
