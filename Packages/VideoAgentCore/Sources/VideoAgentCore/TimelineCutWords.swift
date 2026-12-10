// Cutting the video by its words (Transcript, Remove filler words): the words said on the main track as a transcript,
// with the pauses between them, the stretch of footage that goes with each, and those stretches cut out of the pieces
// and the gaps closed in one step (TimelineCut.cutFootage). All on the device, from the clips' own analysis (their words
// and pause maps): no AI.
//
// How much goes with a word: from 30 ms before the word to 30 ms after it, or to a quiet dip in the sound within 0.15 s
// of its edge. Here a dip only counts outside the word, and the stretch never reaches into a neighbouring word that
// stays, so the whole word goes and nothing of the next. A pause goes but for 0.12 s of quiet left either side of it, or
// all the way to the piece's edge when it is at one (the quiet before the first word, after the last).
import Foundation

/// A stretch of a clip's footage, in source seconds.
public struct FootageSpan: Equatable, Hashable, Sendable {
  public var clip: String
  public var a: Double
  public var b: Double
  public init(clip: String, a: Double, b: Double) { self.clip = clip; self.a = a; self.b = b }

  /// By clip, sorted, with stretches that touch or overlap made one (so footage goes once, however many words cover it).
  static func merged(_ spans: [FootageSpan]) -> [String: [FootageSpan]] {
    var out: [String: [FootageSpan]] = [:]
    for (clip, list) in Dictionary(grouping: spans.filter { $0.b > $0.a && $0.b > 0 }, by: \.clip) {
      var m: [FootageSpan] = []
      for s in list.sorted(by: { $0.a < $1.a }) {
        let s = FootageSpan(clip: clip, a: max(0, s.a), b: s.b)
        if let last = m.last, s.a <= last.b + 1e-6 { m[m.count - 1].b = max(last.b, s.b) } else { m.append(s) }
      }
      out[clip] = m
    }
    return out
  }
}

/// A word or a pause of the main track as the Transcript lists it.
public struct TranscriptItem: Equatable, Sendable, Identifiable {
  public enum Kind: Equatable, Sendable {
    /// What's shown (its spelling fix, if any) and its caption key (`clip:source start`, captionWordKey's).
    case word(String, key: String)
    /// Seconds of quiet on the timeline.
    case pause(Double)
  }
  public var kind: Kind
  /// Where it is on the timeline now.
  public var start: Double
  public var end: Double
  /// The footage that goes when it's deleted.
  public var span: FootageSpan
  /// Whether Identify filler picks it: a filler word (CaptionWordMarks.isFiller), or a pause.
  public var filler: Bool
  /// Unique in the list and stable: its key (`clip:source start`, a pause's `pause:clip:source start`), with `#2`, `#3`…
  /// for the second and later showings of footage shown more than once, in timeline order (TimelineCut.transcript).
  public var id: String
  public var text: String {
    switch kind {
    case let .word(w, _): w
    case let .pause(s): "[...\(String(format: "%.1f", s))s]"
    }
  }
  public var isPause: Bool { if case .pause = kind { true } else { false } }
}

/// A clip's words indexed once (sorted by start, with the latest end before each and the earliest start after each), so
/// a whole transcript, or every word's span, is worked out in n·log n rather than a scan of every word for each word.
struct WordIndex {
  let words: [Word]          // sorted by start
  /// For each word: the latest end of the words before it, and the earliest start of the words after it.
  let endBefore: [Double], startAfter: [Double]
  /// The longest word, so the words overlapping a stretch are found by a binary search on starts.
  let longest: Double
  let dips: [Double]          // sorted

  init(_ words: [Word], dips: [Double]) {
    let w = words.sorted { $0.a != $1.a ? $0.a < $1.a : $0.b < $1.b }
    self.words = w
    var before = [Double](repeating: 0, count: w.count), after = [Double](repeating: .infinity, count: w.count)
    var m = 0.0
    for i in w.indices { before[i] = m; m = max(m, w[i].b) }
    var n = Double.infinity
    for i in w.indices.reversed() { after[i] = n; n = min(n, w[i].a) }
    endBefore = before; startAfter = after
    longest = w.map { $0.b - $0.a }.max() ?? 0
    self.dips = dips.sorted()
  }

  /// The first index whose start is at least `t`.
  func firstStart(atLeast t: Double) -> Int {
    var lo = 0, hi = words.count
    while lo < hi { let mid = (lo + hi) / 2; if words[mid].a < t { lo = mid + 1 } else { hi = mid } }
    return lo
  }
  /// The words heard in source `x`…`y` (overlapping it at all), in order of start.
  func overlapping(_ x: Double, _ y: Double) -> ArraySlice<Word> {
    let from = firstStart(atLeast: x - longest), to = firstStart(atLeast: y)
    return words[from..<max(from, to)].filter { $0.b > x && $0.a < y }[...]
  }
  /// The word starting within half a millisecond of `s`, by its index here.
  func word(startingAt s: Double) -> Int? {
    let i = firstStart(atLeast: s - 5e-4)
    return i < words.count && abs(words[i].a - s) < 5e-4 ? i : nil
  }
  /// The dip nearest `t` within `lo`…`hi`, nil for none.
  func dip(near t: Double, in lo: Double, _ hi: Double) -> Double? {
    var a = 0, b = dips.count
    while a < b { let mid = (a + b) / 2; if dips[mid] < lo { a = mid + 1 } else { b = mid } }
    var best: Double?
    while a < dips.count, dips[a] <= hi { if best == nil || abs(dips[a] - t) < abs(best! - t) { best = dips[a] }; a += 1 }
    return best
  }

  /// How much of word `i` goes with it (the top of this file): 30 ms either side, or to a dip within 0.15 s outside the
  /// word, never into a neighbour (the latest end before it, the earliest start after it).
  func span(_ i: Int, clip: String) -> FootageSpan {
    let w = words[i]
    let lead = dip(near: w.a, in: w.a - 0.15, w.a) ?? w.a - 0.03
    let trail = dip(near: w.b, in: w.b, w.b + 0.15) ?? w.b + 0.03
    return FootageSpan(clip: clip, a: max(0, min(w.a, max(lead, endBefore[i]))), b: max(w.b, min(trail, startAfter[i])))
  }
}

extension TimelineCut {
  /// How much of a word's footage goes with it: see the top of this file. `words` are the clip's words (sorted or not),
  /// `i` the word's index among them, `dips` the times of its pause map's dips.
  public static func wordSpan(clip: String, words: [Word], at i: Int, dips: [Double]) -> FootageSpan {
    let index = WordIndex(words, dips: dips)
    let w = words[i]
    let k = index.words.indices.first { index.words[$0].a == w.a && index.words[$0].b == w.b && index.words[$0].w == w.w } ?? 0
    return index.span(k, clip: clip)
  }

  /// The clip and word a caption word key names (`clip:source start`, three decimals): the clip's word starting within
  /// half a millisecond of it. Nil when there's none (a key from a voice-over the words don't list, a made-up key).
  public static func word(forKey key: String, in words: [String: [Word]]) -> (clip: String, index: Int)? {
    guard let colon = key.lastIndex(of: ":"), let src = Double(key[key.index(after: colon)...]) else { return nil }
    let clip = String(key[..<colon])
    guard let list = words[clip], let i = list.indices.min(by: { abs(list[$0].a - src) < abs(list[$1].a - src) }),
          abs(list[i].a - src) < 5e-4 else { return nil }
    return (clip, i)
  }

  /// The footage that goes with each of these caption words (by key), and the keys that name no word of the main track's
  /// clips (a voice-over's: its words aren't cut out of the video, only out of the captions).
  public func footageSpans(forKeys keys: some Sequence<String>, words: [String: [Word]], dips: [String: [Double]]) -> (spans: [FootageSpan], unmatched: Set<String>) {
    var indexes: [String: WordIndex] = [:]
    var spans: [FootageSpan] = [], unmatched = Set<String>()
    for k in Set(keys) {
      guard let colon = k.lastIndex(of: ":"), let src = Double(k[k.index(after: colon)...]) else { unmatched.insert(k); continue }
      let clip = String(k[..<colon])
      guard let list = words[clip] else { unmatched.insert(k); continue }
      if indexes[clip] == nil { indexes[clip] = WordIndex(list, dips: dips[clip] ?? []) }
      guard let index = indexes[clip], let i = index.word(startingAt: src), heardFromFootage(clip: clip, word: index.words[i], words: words) else {
        unmatched.insert(k); continue
      }
      spans.append(index.span(i, clip: clip))
    }
    return (spans, unmatched)
  }

  /// Whether the captions take this word from the video's own sound, so cutting its footage takes it out of what's heard:
  /// from a piece, or from a track that is that picture's own sound (Extract audio's, synced: cutFootage cuts it with the
  /// picture). A word heard from a voice-over, or from footage a voice-over covers, isn't: deleting it takes it out of
  /// the captions only.
  func heardFromFootage(clip: String, word w: Word, words: [String: [Word]]) -> Bool {
    let source = captionEdits.source, synced = syncedTracks()
    let heard = source == .video ? [] : tracks.indices.filter { tracks[$0].sound == nil && tracks[$0].heard && !(words[tracks[$0].clip] ?? []).isEmpty }
    if source != .voiceover {
      let s = starts
      for (i, p) in pieces.enumerated() where p.clip == clip && !p.photo && !p.reversed && max(p.gainDb ?? 0, p.keyframes.compactMap(\.volume).max() ?? -96) > -40 {
        let mid = (w.a + w.b) / 2
        guard mid >= p.a, mid <= p.b else { continue }
        let at = max(s[i], s[i] + p.offset(of: w.a))
        if !heard.contains(where: { at + 0.05 >= tracks[$0].from && at < tracks[$0].to }) { return true }
      }
    }
    if source != .video {
      for k in heard where tracks[k].clip == clip && synced[k] != nil {
        let t = tracks[k]
        if w.a >= t.srcIn - 1e-9, w.a < t.srcIn + t.srcLength { return true }
      }
    }
    return false
  }

  /// The words' own footage (each word's start to end) not inside any of `spans`: what a delete of `spans` must leave,
  /// whatever the pieces' edges (cutFootage's `keep`). A word a stretch only partly covers is kept whole.
  public static func speech(_ words: [String: [Word]], outside spans: [FootageSpan]) -> [FootageSpan] {
    let cut = FootageSpan.merged(spans)
    var out: [FootageSpan] = []
    for (clip, list) in words {
      let ranges = cut[clip] ?? []
      for w in list where w.b > w.a {
        // inside one cut stretch (they're merged, so one is enough): it's a picked word, or in a picked pause
        var lo = 0, hi = ranges.count
        while lo < hi { let mid = (lo + hi) / 2; if ranges[mid].b < w.b - 1e-9 { lo = mid + 1 } else { hi = mid } }
        let inside = lo < ranges.count && ranges[lo].a <= w.a + 1e-9 && ranges[lo].b >= w.b - 1e-9
        if !inside { out.append(FootageSpan(clip: clip, a: w.a, b: w.b)) }
      }
    }
    return out
  }

  /// A caption word's key as the runtime makes it (`${clip}:${at.toFixed(3)}`): JavaScript's toFixed rounds the exact
  /// value, as %.3f does, but an exact tie (a multiple of 1/16 ending in 5) goes up where %.3f goes to even.
  public static func wordKey(clip: String, source s: Double) -> String {
    let sixteenths = s * 16
    let tie = sixteenths == sixteenths.rounded() && Int(sixteenths.rounded()) % 2 != 0
    return "\(clip):\(String(format: "%.3f", tie ? s + 1e-7 : s))"
  }

  /// Picked words and pauses cut out of the video (cutFootage), every other word of these clips kept whole whatever the
  /// pieces' edges (`keep`: speech(_:outside:)). What the Transcript's and Remove filler words' Delete call. Seconds cut.
  @discardableResult public mutating func cutWords(_ picked: [FootageSpan], words: [String: [Word]]) -> Double {
    cutFootage(picked, keep: Self.speech(words, outside: picked))
  }

  /// Remove filler words' Delete (Edit captions), by the captions' word keys: each word heard from the video's own sound
  /// (heardFromFootage) cut out with its footage (cutWords), and of the rest the ones the captions would still show taken
  /// out of the captions (as a word deleted by hand). `stillShown` gives the keys the captions show for a cut (the app's
  /// caption maker); without one, every key that wasn't cut (a voice-over's) is taken out. Seconds cut, and how many
  /// words were taken out of the captions.
  @discardableResult
  public mutating func deleteCaptionWords(_ keys: Set<String>, words: [String: [Word]], dips: [String: [Double]],
                                          stillShown: ((TimelineCut) -> Set<String>?)? = nil) -> (cut: Double, hidden: Int) {
    let found = footageSpans(forKeys: keys, words: words, dips: dips)
    let cut = cutWords(found.spans, words: words)
    let hide = stillShown?(self).map { $0.intersection(keys) } ?? found.unmatched
    return (cut, removeCaptionWords(hide))
  }

  /// The pause margin left, and the shortest quiet the Transcript lists as a pause.
  public static let pauseMargin = 0.12
  public static let shortestPause = 0.5

  /// The main track's words and pauses in timeline order, as the Transcript lists them: each piece's words, timed through
  /// its own mapping, their spelling fixes shown (a word taken out of the captions is still said, so it's listed as
  /// said); and the quiet stretches of each piece at least `shortestPause` long on the timeline. Quiet is worked out from
  /// all the speech the piece shows, a word whose middle is in another piece included: a piece cut inside a word still
  /// holds the end of it, which is heard, so it's never taken for quiet. A muted piece (as captions skip it), a photo, or
  /// a clip with no words lists nothing. Indexed once per clip (WordIndex): n·log n in the words, however many.
  public func transcript(words: [String: [Word]], dips: [String: [Double]], corrections: [String: String] = [:]) -> [TranscriptItem] {
    var out: [TranscriptItem] = []
    let starts = self.starts
    var indexes: [String: WordIndex] = [:]
    // each listed piece's last word (its place in `out`), for the punctuation of words cut between pieces
    var shown: [(piece: Piece, last: Int?)] = []
    // a piece muted because its sound was extracted is still heard, from its synced track
    let voiced = Set(syncedTracks().filter { tracks[$0.key].gainDb > Self.muted }.values.flatMap { $0 })
    for (i, p) in pieces.enumerated() {
      // (a reversed piece's speech plays backwards: no words are said, as its captions have none)
      guard !p.photo, !p.reversed, (p.gainDb ?? 0) > -40 || voiced.contains(i), let list = words[p.clip], !list.isEmpty else {
        shown.append((p, nil)); continue
      }
      if indexes[p.clip] == nil { indexes[p.clip] = WordIndex(list, dips: dips[p.clip] ?? []) }
      let index = indexes[p.clip]!, all = index.words
      let s0 = starts[i], len = p.length
      let had = out.count
      defer { shown.append((p, out.indices.last { $0 >= had && !out[$0].isPause })) }
      func at(_ s: Double) -> Double { s0 + min(len, max(0, p.offset(of: min(max(s, p.a), p.b)))) }
      // the speech the piece shows, all of it, and the quiet between (before the first, after the last)
      let heard = index.overlapping(p.a, p.b)
      var edge = p.a, leading = true
      func pause(to y: Double, trailing: Bool) {
        defer { leading = false }
        let x = edge, t0 = at(x), t1 = at(y)
        guard y > x, t1 - t0 >= Self.shortestPause - 1e-9 else { return }
        let a = leading ? p.a : Self.round(x + Self.pauseMargin), b = trailing ? p.b : Self.round(y - Self.pauseMargin)
        guard b > a else { return }
        // a pause that is the whole piece, or would leave it no footage, is listed but never picked for the person (a shot
        // with no one talking isn't a filler: Identify filler doesn't offer to delete it, and doesn't count it)
        let left = len - (at(b) - at(a))
        out.append(TranscriptItem(kind: .pause(((t1 - t0) * 10).rounded() / 10), start: t0, end: t1, span: FootageSpan(clip: p.clip, a: a, b: b),
                                  filler: left >= Self.shortest - 1e-9, id: "pause:\(p.clip):\(Self.round(x))"))
      }
      for w in heard {
        if w.a > edge { pause(to: min(w.a, p.b), trailing: false) } else { leading = false }
        edge = max(edge, w.b)
      }
      if edge < p.b { pause(to: p.b, trailing: true) }
      // the words it shows: those whose middle it holds
      let from = index.firstStart(atLeast: p.a - index.longest), to = index.firstStart(atLeast: p.b)
      for k in from..<max(from, to) {
        let w = all[k], m = (w.a + w.b) / 2
        guard m >= p.a, m <= p.b else { continue }
        let key = Self.wordKey(clip: p.clip, source: w.a)
        let fix = corrections[key].flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0.trimmingCharacters(in: .whitespaces) }
        let shown = fix ?? w.w
        guard !shown.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
        out.append(TranscriptItem(kind: .word(shown, key: key), start: max(s0, at(w.a)), end: min(s0 + len, at(w.b)),
                                  span: index.span(k, clip: p.clip), filler: CaptionWordMarks.isFiller(shown), id: key))
      }
    }
    Self.keepPunctuation(of: shown, in: &out, words: words, corrections: corrections)
    // in timeline order; a pause before the word it ends at
    out.sort { $0.start != $1.start ? $0.start < $1.start : $0.isPause && !$1.isPause }
    // each item's id: its own key (the clip and source time, as captions' word fixes are keyed), and for footage shown
    // more than once, which showing of it in timeline order. A delete takes a word from every showing (footage goes from
    // every piece showing it), so ids never move to another word when other words go, come back (undo, redo) or the
    // pieces are cut: never a place in the list
    var seen: [String: Int] = [:]
    for i in out.indices {
      let base = out[i].id, k = seen[base, default: 0]
      seen[base] = k + 1
      if k > 0 { out[i].id = "\(base)#\(k + 1)" }
    }
    return out
  }
}

extension TimelineCut {
  /// The punctuation that ends a word ("Lisbon." → "."): its trailing run of . , ! ? ; : and …, or "" for none.
  static func trailingPunctuation(_ w: String) -> String {
    String(w.reversed().prefix { ".,!?;:…".contains($0) }.reversed())
  }

  /// A removed word's punctuation stays in the Transcript: removing "Lisbon." from "I'm about to check out Lisbon." reads
  /// "I'm about to check out .". Remove cuts a word as a split at each of its ends and a delete of the middle would, so a
  /// removed word is one whose footage lies between two pieces of the same clip that follow each other in the list, the
  /// second starting later in the footage than the first ends (`shown`: the pieces in timeline order, with each one's
  /// last listed word). Of the words heard in that gap (by their middle, as the list takes words), the last one ending in
  /// punctuation gives it, and the word before the gap shows it after a space ("out ."). A sentence's end (. ! ? …) is
  /// shown unless that word already ends one; a comma, semicolon or colon only when it ends in no punctuation at all. A
  /// word taken out of the captions (its fix empty) isn't a removed word. So a split and delete by hand between two
  /// pieces of a clip counts as Remove (it is the same cut), and so does a trim of a piece with a later piece of the same
  /// clip right after it; a trim of a clip's last piece, a cut at its end, or pieces put out of order give nothing.
  /// (Footage shown twice: a word in the gap gives its mark even where another piece still shows it.) Only what the
  /// Transcript shows: the captions, the words' keys and their footage are as they were.
  static func keepPunctuation(of shown: [(piece: Piece, last: Int?)], in items: inout [TranscriptItem],
                              words: [String: [Word]], corrections: [String: String]) {
    for (x, y) in zip(shown, shown.dropFirst()) {
      let p = x.piece, q = y.piece
      guard let n = x.last, items.indices.contains(n), case let .word(text, key) = items[n].kind,
            p.clip == q.clip, !p.photo, !q.photo, !p.reversed, !q.reversed, q.a > p.b, let list = words[p.clip] else { continue }
      let gone = list.filter { let m = ($0.a + $0.b) / 2; return m > p.b && m < q.a }.sorted { $0.a < $1.a }
      let marks = gone.compactMap { w -> String? in
        let fix = corrections[wordKey(clip: p.clip, source: w.a)]?.trimmingCharacters(in: .whitespaces)
        if fix?.isEmpty == true { return nil }
        let m = trailingPunctuation(fix ?? w.w)
        return m.isEmpty ? nil : m
      }
      guard let mark = marks.last else { continue }
      let has = trailingPunctuation(text)
      let ends = { (m: String) in m.contains { ".!?…".contains($0) } }
      guard has != mark, ends(mark) ? !ends(has) : has.isEmpty else { continue }
      items[n].kind = .word("\(text) \(mark)", key: key)
    }
  }
}

extension TranscriptItem {
  /// The list in paragraphs, as the Transcript lays it out: runs of words, each pause a paragraph of its own; each by the
  /// items' places in the list.
  public static func paragraphs(_ items: [TranscriptItem]) -> [Range<Int>] {
    var out: [Range<Int>] = [], start = 0
    for (n, item) in items.enumerated() where item.isPause {
      if n > start { out.append(start..<n) }
      out.append(n..<n + 1)
      start = n + 1
    }
    if items.count > start { out.append(start..<items.count) }
    return out
  }

  /// The word (by its place in the list) being said at timeline time `t`, nil between words: a binary search, the list
  /// being in timeline order.
  public static func said(_ items: [TranscriptItem], at t: Double) -> Int? {
    var lo = 0, hi = items.count
    while lo < hi { let mid = (lo + hi) / 2; if items[mid].start <= t { lo = mid + 1 } else { hi = mid } }
    var i = lo - 1
    while i >= 0, items[i].isPause { i -= 1 }                   // a pause starting at the same moment sorts first
    return i >= 0 && t < items[i].end ? i : nil
  }
}

/// The Transcript's list kept between redraws (the editor draws it 30 times a second while playing, to pick out the word
/// being said): made again only when what it's made from changes: the cut (its pieces, its audio tracks, which can make a muted piece heard, and its captions' word fixes),
/// or the clips' words (`wordsRevision`, which goes up whenever the project's analysis changes, as when Auto captions
/// reads the clips again in another language). Nothing else (the playhead, playing, pausing) touches it.
public struct TranscriptCache: Sendable {
  private var key: (cut: TimelineCut, words: Int)?
  /// An overlay's list's key (ClipOverlayTranscript.swift).
  private var overlayKey: OverlayKey?
  private var items: [TranscriptItem] = []
  /// Its paragraphs (TranscriptItem.paragraphs), made with it.
  public private(set) var paragraphs: [Range<Int>] = []
  /// How many times it has been made (for tests).
  public private(set) var derivations = 0
  public init() {}

  public mutating func transcript(_ cut: TimelineCut, wordsRevision: Int, words: () -> (words: [String: [Word]], dips: [String: [Double]])) -> [TranscriptItem] {
    if let k = key, k.words == wordsRevision, k.cut.pieces == cut.pieces, k.cut.tracks == cut.tracks, k.cut.captionEdits.corrections == cut.captionEdits.corrections { return items }
    let (w, d) = words()
    items = cut.transcript(words: w, dips: d, corrections: cut.captionEdits.corrections)
    paragraphs = TranscriptItem.paragraphs(items)
    key = (cut, wordsRevision)
    derivations += 1
    return items
  }

  /// The list kept under `k` (an overlay's: ClipOverlayTranscript.swift), made again by `make` when `k` changes.
  mutating func transcript(keyedBy k: OverlayKey, make: () -> [TranscriptItem]) -> [TranscriptItem] {
    if overlayKey == k { return items }
    items = make()
    paragraphs = TranscriptItem.paragraphs(items)
    overlayKey = k
    derivations += 1
    return items
  }
}
