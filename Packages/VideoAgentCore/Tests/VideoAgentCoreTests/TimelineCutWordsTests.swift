// Cutting the video by its words (TimelineCut.cutFootage, TimelineCutWords.swift): the Transcript's and Remove filler
// words' Delete. Each case checks the cut against the same stretches split and deleted by hand (split, split, delete,
// from the last stretch back), the timeline's length, what's after moving by exactly what was cut, the timing of every
// frame left, save and reopen, and that the cut before (the undo step) still writes the edit byte for byte.
import Testing
import Foundation
@testable import VideoAgentCore

@Suite struct TimelineCutWordsTests {
  /// A (normal speed, then 2x), B (a Montage curve), C (a velocity effect): every way a piece can be timed.
  static func edit() -> [String: Any] {
    [
      "format": ["width": 1080, "height": 1920, "fps": 30],
      "pieces": [
        ["clip": "A", "in": 0.0, "out": 4.0, "crop": ["x": 10, "y": 0, "w": 900, "h": 1600]],
        ["clip": "A", "in": 6.0, "out": 10.0, "speed": 2.0],
        ["clip": "B", "in": 0.0, "out": 6.0],
        ["clip": "C", "in": 0.0, "out": 6.0],
      ],
      "broll": [["clip": "X", "srcIn": 0, "from": 13.0, "to": 13.5]],
      "texts": [["lines": ["Late"], "size": 60, "top": 300, "from": 15.0, "to": 16.0],
                ["lines": ["Over"], "size": 60, "top": 300, "from": 0.9, "to": 3.0],
                ["lines": ["In it"], "size": 60, "top": 300, "from": 1.1, "to": 1.2]],
      "overlays": [["image": "https://x/s.webp", "x": 0.5, "y": 0.5, "size": 0.3, "from": 2.5, "to": 3.5]],
      "creatorEffects": [["id": "e", "kind": "moody", "from": 0.8, "to": 2.0, "options": [String: String](), "images": [String]()]],
      "audio": ["tracks": [["clip": "M", "from": 0.0, "to": 12.0, "title": "Music"]], "sounds": [["sound": "pop", "at": 14.0]]],
      "captions": ["style": "bold", "wordCorrections": ["A:1.700": "THERE"]],
      "cover": ["clip": "A", "at": 2.0],
    ]
  }
  static let words: [String: [Word]] = [
    "A": [Word(w: "Hi", a: 0.5, b: 0.8), Word(w: "um", a: 1.0, b: 1.3), Word(w: "uh,", a: 1.32, b: 1.6), Word(w: "there", a: 1.7, b: 2.2),
          Word(w: "so", a: 6.5, b: 6.8), Word(w: "um", a: 7.0, b: 7.4), Word(w: "ok", a: 9.0, b: 9.6)],
    "B": [Word(w: "well", a: 0.4, b: 0.8), Word(w: "yes", a: 3.0, b: 3.5), Word(w: "Um", a: 5.0, b: 5.4)],
    "C": [Word(w: "um", a: 1.0, b: 1.8), Word(w: "go", a: 2.0, b: 2.5), Word(w: "now", a: 4.0, b: 4.4)],
  ]
  static let lengths = ["A": 12.0, "B": 8.0, "C": 8.0]

  /// The edit the cuts are made on: B's curve and C's velocity effect written in (and what's on the footage moved with them).
  static let baseJSON: String = {
    var c = TimelineCut(edit: edit(), sourceLength: lengths)
    _ = c.setCurve(2, "montage")
    _ = c.setVelocity(3, VelocityEffect(kind: "rainbow", beats: [0.1, 0.35, 0.6, 0.85]))
    return json(c.apply(to: edit()))
  }()
  static func base() -> [String: Any] { try! JSONSerialization.jsonObject(with: Data(baseJSON.utf8)) as! [String: Any] }
  static func cut() -> TimelineCut { TimelineCut(edit: base(), sourceLength: lengths) }

  static func span(_ clip: String, _ i: Int) -> FootageSpan { TimelineCut.wordSpan(clip: clip, words: words[clip]!, at: i, dips: []) }

  /// The same stretches split and deleted by hand: for each stretch on each piece showing it, the last first, a split at
  /// each end inside the piece and the middle deleted.
  static func byHand(_ start: TimelineCut, _ spans: [FootageSpan]) -> TimelineCut {
    var c = start
    var stretches: [(Double, Double)] = []
    let s = c.starts
    for (clip, ranges) in FootageSpan.merged(spans) {
      for (i, p) in c.pieces.enumerated() where p.clip == clip {
        for r in ranges where r.b > p.a && r.a < p.b {
          let a = r.a <= p.a + 0.0005 ? p.a : TimelineCut.ceilMs(r.a), b = r.b >= p.b - 0.0005 ? p.b : TimelineCut.floorMs(r.b)
          stretches.append((s[i] + p.offset(of: a), s[i] + p.offset(of: b)))
        }
      }
    }
    for (t0, t1) in stretches.sorted(by: { $0.0 > $1.0 }) {
      let st = c.starts
      guard let i = c.index(at: t0 + 1e-6) else { continue }
      let end = st[i] + c.pieces[i].length
      if t1 < end - 1e-6 { let ok = c.split(at: t1); #expect(ok, "split at \(t1)") }
      if t0 > st[i] + 1e-6 { let ok = c.split(at: t0); #expect(ok, "split at \(t0)") }
      guard let j = c.index(at: t0 + 1e-6) else { continue }
      let ok = c.delete(j); #expect(ok)
    }
    return c
  }

  static func json(_ o: Any) -> String {
    String(decoding: try! JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]), as: UTF8.self)
  }
  /// Two JSON values the same, numbers within a millisecond (a stretch cut in one step rounds once, by hand twice).
  static func same(_ x: Any?, _ y: Any?, _ path: String = "") -> String? {
    switch (x, y) {
    case let (a as [String: Any], b as [String: Any]):
      for k in Set(a.keys).union(b.keys) where k != "id" { if let d = same(a[k], b[k], path + "." + k) { return d } }
      return nil
    case let (a as [Any], b as [Any]):
      guard a.count == b.count else { return "\(path): \(a.count) items, by hand \(b.count)" }
      for (i, (p, q)) in zip(a, b).enumerated() { if let d = same(p, q, path + "[\(i)]") { return d } }
      return nil
    case let (a as NSNumber, b as NSNumber) where !(a is Bool):
      return abs(a.doubleValue - b.doubleValue) <= 0.0011 ? nil : "\(path): \(a), by hand \(b)"
    case (nil, nil): return nil
    default:
      return "\(String(describing: x))" == "\(String(describing: y))" ? nil : "\(path): \(String(describing: x)), by hand \(String(describing: y))"
    }
  }

  /// The common checks: the length, the hand-made oracle (when given), the frames' timing, reopening and the undo.
  static func check(_ spans: [FootageSpan], oracle: Bool = true, _ comment: Comment? = nil) -> (TimelineCut, Double) {
    let before = cut(), was = base()
    var c = before
    let cutBy = c.cutFootage(spans)
    #expect(cutBy > 0, comment)
    #expect(abs(before.duration - c.duration - cutBy) < 0.0011, comment)
    let out = c.apply(to: was)
    if oracle {
      let hand = byHand(before, spans)
      #expect(abs(hand.duration - c.duration) < 0.0011, comment)
      if let d = same(out, hand.apply(to: was)) { Issue.record("not as split and deleted by hand: \(d)") }
    }
    // every frame left plays as it did: each new piece against the old one it came from
    for p in c.pieces {
      guard let o = p.origin, before.pieces.indices.contains(o) else { continue }
      let q = before.pieces[o]
      for k in 0...20 {
        let s = p.a + (p.b - p.a) * Double(k) / 20
        let dn = p.offset(of: s) - p.offset(of: p.a), dq = q.offset(of: s) - q.offset(of: p.a)
        // (a velocity clip's timing is made again from its beats: the same to within microseconds, as VelocityInvariantTests allow)
        #expect(abs(dn - dq) < (q.velocity != nil ? 1e-4 : 1e-6), "footage \(s) of \(p.clip): \(dn) s in, was \(dq)")
        #expect(abs(p.speed(atSource: s) - q.speed(atSource: s)) < (q.velocity != nil ? 1e-3 : 1e-6), "speed at \(s) of \(p.clip)")
      }
      #expect(p.length >= TimelineCut.shortest - 1e-9, "no sliver: \(p.clip) \(p.a)–\(p.b)")
    }
    // saved and reopened, the same pieces and lengths
    let back = TimelineCut(edit: out, sourceLength: lengths)
    #expect(back.pieces.count == c.pieces.count)
    #expect(zip(back.pieces, c.pieces).allSatisfy { abs($0.length - $1.length) < 1e-6 && $0.a == $1.a && $0.b == $1.b })
    // the undo step (the cut as it was) writes the edit it was made on, byte for byte
    #expect(json(before.apply(to: was)) == json(was))
    return (c, cutBy)
  }

  @Test func oneWord() {
    let um = Self.span("A", 1)
    #expect(um == FootageSpan(clip: "A", a: 0.97, b: 1.32))      // 30 ms before, and up to the next word (20 ms after)
    let (c, by) = Self.check([um])
    #expect(abs(by - 0.35) < 0.0011)
    #expect(c.pieces.prefix(2).map(\.a) == [0, 1.32] && c.pieces.prefix(2).map(\.b) == [0.97, 4])
    // what's after moved up by exactly that: the late text, the sound effect, the B-roll
    let was = Self.base(), out = c.apply(to: was)
    func late(_ e: [String: Any]) -> Double { (e["texts"] as! [[String: Any]]).first { ($0["lines"] as? [String]) == ["Late"] }!["from"] as! Double }
    func pop(_ e: [String: Any]) -> Double { ((e["audio"] as! [String: Any])["sounds"] as! [[String: Any]])[0]["at"] as! Double }
    func broll(_ e: [String: Any]) -> Double { (e["broll"] as! [[String: Any]])[0]["from"] as! Double }
    #expect(abs(late(out) - (late(was) - by)) < 0.0011)
    #expect(abs(pop(out) - (pop(was) - by)) < 0.0011)
    #expect(abs(broll(out) - (broll(was) - by)) < 0.0011)
    // music stays where it is on the timeline (as a delete leaves it); the text in the word goes; the one over it stays
    #expect(((out["audio"] as! [String: Any])["tracks"] as! [[String: Any]])[0]["from"] as? Double == 0)
    let texts = (out["texts"] as! [[String: Any]]).compactMap { ($0["lines"] as? [String])?.first }
    #expect(texts.contains("Over") && !texts.contains("In it"))
    // the cover keeps its footage (clip and source second), and a word's spelling fix keeps its key
    #expect((out["cover"] as? [String: Any])?["at"] as? Double == 2)
    #expect(((out["captions"] as? [String: Any])?["wordCorrections"] as? [String: String])?["A:1.700"] == "THERE")
  }

  @Test func adjacentWordsAreOneCut() {
    let (c, by) = Self.check([Self.span("A", 1), Self.span("A", 2)])
    #expect(c.pieces.count == 5)                                   // one cut, so one new piece
    #expect(abs(by - (1.63 - 0.97)) < 0.0011)
    // the same word twice (as from two lists) goes once
    var twice = Self.cut()
    let again = twice.cutFootage([Self.span("A", 1), Self.span("A", 1), Self.span("A", 2)])
    #expect(abs(again - by) < 0.0011)
  }

  @Test func wordsInDifferentClips() {
    let (c, _) = Self.check([Self.span("A", 1), Self.span("B", 2), Self.span("C", 0)])
    #expect(c.pieces.map(\.clip) == ["A", "A", "A", "B", "B", "C", "C"])
  }

  @Test func theEffectOverTheCutIsSplitAsBySplit() {
    let (c, _) = Self.check([Self.span("A", 1)])
    // shake 0.8–2.0 over the cut 0.97–1.32: its part before stays, the part after moves up, the cut part goes
    #expect(c.creatorEffects.count == 2)
    #expect(abs(c.creatorEffects[0].from - 0.8) < 0.0011 && abs(c.creatorEffects[0].to - 0.97) < 0.0011)
    #expect(abs(c.creatorEffects[1].from - 0.97) < 0.0011 && abs(c.creatorEffects[1].to - 1.65) < 0.0011)
  }

  @Test func aWordOnASpedUpClip() {
    let (_, by) = Self.check([Self.span("A", 5)])                 // "um" 7.0–7.4 at 2x
    #expect(abs(by - 0.23) < 0.0011)                               // 0.46 s of footage is 0.23 s at 2x
  }

  @Test func aWordOnACurveClip() {
    let c0 = Self.cut(), p = c0.pieces[2], s = Self.span("B", 2)
    let (_, by) = Self.check([s])
    #expect(abs(by - (p.offset(of: TimelineCut.floorMs(s.b)) - p.offset(of: TimelineCut.ceilMs(s.a)))) < 0.0011, "through the curve, not its average speed")
    #expect(abs(by - (s.b - s.a) / p.edgeSpeed(leading: true)) > 0.01, "the average would be wrong here")
  }

  @Test func aWordOnAVelocityClip() {
    let (c, _) = Self.check([Self.span("C", 1)])
    let parts = c.pieces.filter { $0.clip == "C" }
    #expect(parts.count == 2 && parts.allSatisfy { $0.velocity != nil && $0.speed == 1 })
  }

  @Test func theFirstAndLastWords() {
    // a word right at the start of the video, and one up to the end of the last piece
    var e = Self.edit()
    e["pieces"] = [["clip": "A", "in": 0.0, "out": 2.2], ["clip": "C", "in": 0.0, "out": 4.4]]
    var c = TimelineCut(edit: e, sourceLength: Self.lengths)
    let first = TimelineCut.wordSpan(clip: "A", words: [Word(w: "So", a: 0.0, b: 0.3), Word(w: "Hi", a: 0.5, b: 0.8)], at: 0, dips: [])
    #expect(first.a == 0)
    let last = Self.span("C", 2)                                  // "now" 4.0–4.4: the piece ends at 4.4
    let by = c.cutFootage([first, last])
    #expect(c.pieces.first?.a == 0.33 && c.pieces.last?.b == 3.97)
    #expect(abs(by - 0.33 - 0.43) < 0.0011)
  }

  @Test func aWordAcrossAClipBoundary() {
    var e = Self.edit()
    e["pieces"] = [["clip": "A", "in": 0.0, "out": 4.0], ["clip": "A", "in": 4.0, "out": 8.0]]   // split at 4
    let before = TimelineCut(edit: e, sourceLength: Self.lengths)
    var c = before
    let w = [Word(w: "um", a: 3.8, b: 4.3)]
    let by = c.cutFootage([TimelineCut.wordSpan(clip: "A", words: w, at: 0, dips: [])])
    #expect(c.pieces.map(\.a) == [0, 4.33] && c.pieces.map(\.b) == [3.77, 8])
    #expect(abs(by - 0.56) < 0.0011)
  }

  @Test func everyWordOfAClipTakesTheClip() {
    var e = Self.edit()
    e["pieces"] = [["clip": "A", "in": 0.0, "out": 4.0], ["clip": "D", "in": 0.0, "out": 2.0], ["clip": "B", "in": 0.0, "out": 3.0]]
    var c = TimelineCut(edit: e, sourceLength: Self.lengths)
    let d = [Word(w: "um", a: 0.0, b: 0.9), Word(w: "uh", a: 0.95, b: 2.0)]
    let by = c.cutFootage([0, 1].map { TimelineCut.wordSpan(clip: "D", words: d, at: $0, dips: []) })
    #expect(c.pieces.map(\.clip) == ["A", "B"])
    #expect(abs(by - 2) < 0.0011)
    // but never every clip: a video needs something on its timeline
    var only = TimelineCut(edit: ["pieces": [["clip": "D", "in": 0.0, "out": 2.0]]])
    let none = only.cutFootage([FootageSpan(clip: "D", a: 0, b: 2)])
    #expect(none == 0 && only.pieces.count == 1)
  }

  @Test func aCutThatWouldLeaveASliverTakesIt() {
    // "ok" 9.0–9.6 on A 6–10 at 2x, its span to 9.63: 0.37 s of footage (0.185 s) is left, kept; a word ending 9.85 would
    // leave 0.12 s of footage, 0.06 s on the timeline: under the shortest, so it goes with the cut
    let (kept, _) = Self.check([Self.span("A", 6)])
    #expect(kept.pieces.contains { $0.clip == "A" && $0.a == 9.63 && $0.b == 10 })
    var c = Self.cut()
    let w = [Word(w: "ok", a: 9.0, b: 9.85)]
    let by = c.cutFootage([TimelineCut.wordSpan(clip: "A", words: w, at: 0, dips: [])])
    #expect(!c.pieces.contains { $0.clip == "A" && $0.a > 9 })
    #expect(c.pieces.contains { $0.clip == "A" && $0.a == 6 && $0.b == 8.97 })
    #expect(abs(by - (10 - 8.97) / 2) < 0.0011, "the sliver went too")
  }

  @Test func aTransitionGoesWithItsCutAndNewCutsHaveNone() {
    var e = Self.edit()
    e["transitions"] = [["at": 6.0, "kind": "dissolve", "dur": 0.5]]        // into B (A 4 s + A 2 s at 2x)
    // a word at B's very start takes the cut into B, and its transition
    var c = TimelineCut(edit: e, sourceLength: Self.lengths)
    #expect(c.pieces[2].transition?.kind == "dissolve")
    c.cutFootage([FootageSpan(clip: "B", a: 0, b: 0.5)])
    #expect(c.pieces.allSatisfy { $0.transition == nil })
    // a word inside B keeps it on B's first part, and the new cut has none
    var d = TimelineCut(edit: e, sourceLength: Self.lengths)
    d.cutFootage([FootageSpan(clip: "B", a: 2, b: 2.5)])
    #expect(d.pieces[2].transition?.kind == "dissolve" && d.pieces[3].transition == nil)
  }

  @Test func wordSpansReachADipOr30msButNeverTheNextWord() {
    let w = [Word(w: "a", a: 1.0, b: 1.4), Word(w: "um", a: 1.6, b: 2.0), Word(w: "b", a: 2.05, b: 2.5)]
    // 30 ms either side, but never into the next word that stays
    #expect(TimelineCut.wordSpan(clip: "A", words: w, at: 1, dips: []) == FootageSpan(clip: "A", a: 1.57, b: 2.03))
    #expect(TimelineCut.wordSpan(clip: "A", words: [w[1]] + [Word(w: "b", a: 2.01, b: 2.5)], at: 0, dips: []).b == 2.01)
    // a dip within 0.15 s outside the word, never one inside it
    #expect(TimelineCut.wordSpan(clip: "A", words: w, at: 1, dips: [1.5, 1.7, 2.02]) == FootageSpan(clip: "A", a: 1.5, b: 2.02))
    #expect(TimelineCut.wordSpan(clip: "A", words: w, at: 1, dips: [1.3, 1.9]).a == 1.57)
  }

  @Test func keysNameTheWordsAndVoiceOverWordsAreLeftToTheCaptions() {
    let c = Self.cut()
    let r = c.footageSpans(forKeys: ["A:1.000", "B:5.000", "V:0.500", "A:5.000"], words: Self.words.merging(["V": [Word(w: "um", a: 0.5, b: 0.8)]]) { a, _ in a }, dips: [:])
    #expect(Set(r.spans) == [Self.span("A", 1), Self.span("B", 2)])
    #expect(r.unmatched == ["V:0.500", "A:5.000"])                 // a voice-over's, and a word that isn't there
    #expect(TimelineCut.wordKey(clip: "A", source: 1.0625) == "A:1.063")   // JavaScript's toFixed on a tie
    #expect(TimelineCut.wordKey(clip: "A", source: 1.0005) == String(format: "A:%.3f", 1.0005))
  }

  @Test func theTranscriptListsWordsAndPausesThroughEachPiecesTiming() {
    let c = Self.cut()
    let t = c.transcript(words: Self.words, dips: [:], corrections: ["A:1.700": "THERE"])
    // the quiet before "Hi" (0.5 s, just long enough), then the words, then the quiet after "there" to A's end at 4 s
    #expect(t.prefix(6).map(\.text) == ["[...0.5s]", "Hi", "um", "uh,", "THERE", "[...1.8s]"])
    #expect(t[0].span == FootageSpan(clip: "A", a: 0, b: 0.38))   // from the piece's edge, 0.12 s left before the word
    #expect(t.filter(\.filler).map(\.text).filter { !$0.hasPrefix("[") } == ["um", "uh,", "um", "Um", "um"])
    // the pause after "there" is cut but for 0.12 s after the word, to the piece's edge
    let pause = t[5]
    #expect(pause.span == FootageSpan(clip: "A", a: 2.32, b: 4))
    // a word on the 2x piece sits at its place through the speed
    let um = t.first { $0.id == "A:7.000" }!
    #expect(abs(um.start - (4 + 0.5)) < 1e-9 && abs(um.end - (4 + 0.7)) < 1e-9)
    // deleting the transcript's fillers: their footage goes and the transcript made again lists none of them
    var d = c
    d.cutFootage(t.filter(\.filler).map(\.span))
    let after = d.transcript(words: Self.words, dips: [:])
    #expect(!after.contains { $0.filler && !$0.isPause })
    #expect(after.filter { !$0.isPause }.map(\.text) == ["Hi ,", "there", "so", "ok", "well", "yes", "go", "now"])
  }

  /// Pieces split at 0.7 s inside "hello" (0.2–1.0 s), the next word at 2.0 s. The second piece
  /// still holds the end of "hello": its quiet starts after the word, so Identify filler's pauses never take any of it.
  @Test func aPieceCutInsideAWordDoesntTakeItsEndForQuiet() {
    let e: [String: Any] = ["pieces": [["clip": "A", "in": 0.0, "out": 0.7], ["clip": "A", "in": 0.7, "out": 4.0]]]
    let words = ["A": [Word(w: "hello", a: 0.2, b: 1.0), Word(w: "there", a: 2.0, b: 2.4)]]
    var c = TimelineCut(edit: e, sourceLength: ["A": 9])
    let t = c.transcript(words: words, dips: [:])
    let pauses = t.filter(\.isPause)
    #expect(pauses.map(\.span) == [FootageSpan(clip: "A", a: 1.12, b: 1.88), FootageSpan(clip: "A", a: 2.52, b: 4)], "\(pauses.map(\.span))")
    // deleting every pause leaves all of "hello" (0.2–1.0) on the timeline
    c.cutWords(pauses.map(\.span), words: words)
    #expect(c.pieces.map(\.a) == [0, 0.7, 1.88] && c.pieces.map(\.b) == [0.7, 1.12, 2.52], "\(c.pieces.map { ($0.a, $0.b) })")
  }

  /// A stretch asked to reach into a word that wasn't picked (in another piece, past a piece's edge) stops short of it, and
  /// a sliver holding the end of a word stays rather than going.
  @Test func aDeleteNeverTakesAWordThatWasntPicked() {
    // the stretch 0.5–1.5 asked for, "keep" 0.9–1.1 inside it: two cuts round it
    var c = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 3.0]]], sourceLength: ["A": 9])
    c.cutFootage([FootageSpan(clip: "A", a: 0.5, b: 1.5)], keep: [FootageSpan(clip: "A", a: 0.9, b: 1.1)])
    #expect(c.pieces.map(\.a) == [0, 0.9, 1.5] && c.pieces.map(\.b) == [0.5, 1.1, 3])
    // a piece starting 40 ms before the end of "so" (an unpicked word), then "um" picked: the 40 ms can't go as a sliver
    // (it holds the end of "so"), so it stays, shorter than the shortest length, and all of um's cut goes
    var d = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.96, "out": 3.0]]], sourceLength: ["A": 9])
    let w = ["A": [Word(w: "so", a: 0.5, b: 1.0), Word(w: "um", a: 1.0, b: 1.4), Word(w: "yes", a: 2.0, b: 2.5)]]
    d.cutWords([TimelineCut.wordSpan(clip: "A", words: w["A"]!, at: 1, dips: [])], words: w)
    #expect(d.pieces.map(\.a) == [0.96, 1.43] && d.pieces.map(\.b) == [1.0, 3], "\(d.pieces.map { ($0.a, $0.b) })")
  }

  /// Each item's id is its own word (`clip:source start`, as captions' word fixes are keyed), never its place in the list:
  /// after a filler before two words alike ("um go go") goes, each "go" keeps its id and so its own time and footage; picks
  /// made before a delete, an undo or a redo still name the same words; footage shown twice gets `#2` on its second showing.
  @Test func idsAreTheWordsOwnAndPicksStayOnTheirWords() {
    let words = ["A": [Word(w: "Hello", a: 0.3, b: 0.6), Word(w: "um", a: 0.62, b: 0.9), Word(w: "go", a: 1.0, b: 1.3),
                       Word(w: "go", a: 1.5, b: 1.8), Word(w: "this", a: 2.0, b: 2.3)]]
    let before = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 3.0]]], sourceLength: ["A": 9])
    let t0 = before.transcript(words: words, dips: [:]).filter { !$0.isPause }
    #expect(t0.map(\.id) == ["A:0.300", "A:0.620", "A:1.000", "A:1.500", "A:2.000"])
    let picked: Set<String> = ["A:1.500"]                                    // the second "go", picked first
    var c = before
    c.cutWords(t0.filter { $0.id == "A:0.620" }.map(\.span), words: words)  // um goes (0.6–0.93)
    let t1 = c.transcript(words: words, dips: [:]).filter { !$0.isPause }
    #expect(t1.map(\.id) == ["A:0.300", "A:1.000", "A:1.500", "A:2.000"])
    let gos = t1.filter { $0.text == "go" }
    #expect(gos.map(\.id) == ["A:1.000", "A:1.500"])
    #expect(abs(gos[0].start - 0.67) < 1e-6 && abs(gos[1].start - 1.17) < 1e-6, "\(gos.map(\.start))")
    // the pick made before names the same word: its footage, not the word now at its old place in the list
    #expect(t1.first { picked.contains($0.id) }?.span == t0.first { $0.id == "A:1.500" }?.span)
    #expect(t1.firstIndex { picked.contains($0.id) } != t0.firstIndex { picked.contains($0.id) })
    // undo (the cut as it was) and redo give the same ids for the same words
    #expect(before.transcript(words: words, dips: [:]).filter { !$0.isPause }.map(\.id) == t0.map(\.id))
    #expect(c.transcript(words: words, dips: [:]).filter { !$0.isPause }.map(\.id) == t1.map(\.id))
    // footage shown twice: unique ids, the second showing's with #2, and the same after a cut elsewhere
    var twice = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.9, "out": 1.9], ["clip": "A", "in": 0.9, "out": 1.9]]], sourceLength: ["A": 9])
    let d0 = twice.transcript(words: words, dips: [:]).filter { !$0.isPause }.map(\.id)
    #expect(d0 == ["A:1.000", "A:1.500", "A:1.000#2", "A:1.500#2"])
    twice.cutWords(twice.transcript(words: words, dips: [:]).filter { $0.id == "A:1.000" }.map(\.span), words: words)
    #expect(twice.transcript(words: words, dips: [:]).filter { !$0.isPause }.map(\.id) == ["A:1.500", "A:1.500#2"])
  }

  // MARK: sound that's been separated from its picture

  static let vWords = ["V": [Word(w: "So", a: 0.3, b: 0.8), Word(w: "um", a: 1.0, b: 1.3), Word(w: "yes", a: 1.5, b: 1.9), Word(w: "and", a: 3.0, b: 3.4)],
                       "VO": [Word(w: "Voice", a: 0.2, b: 0.6), Word(w: "um", a: 0.8, b: 1.1), Word(w: "over", a: 1.3, b: 1.8)]]

  /// After Extract audio the piece is muted and its sound is a track of the same clip, in step with it: deleting "um"
  /// (heard from that track) cuts the picture and the track alike, so they stay in step and the um isn't heard.
  @Test func extractedSoundIsCutWithItsPicture() {
    var c = TimelineCut(edit: ["pieces": [["clip": "V", "in": 0.0, "out": 5.0, "gainDb": -60.0]],
                               "audio": ["tracks": [["clip": "V", "srcIn": 0.0, "from": 0.0, "to": 5.0, "fadeInMs": 12.0, "fadeOutMs": 12.0]]]],
                        sourceLength: ["V": 9])
    #expect(c.syncedTracks() == [0: [0]])
    let r = c.deleteCaptionWords(["V:1.000"], words: Self.vWords, dips: [:])
    #expect(abs(r.cut - 0.36) < 0.0011 && r.hidden == 0)
    #expect(c.pieces.map(\.a) == [0, 1.33] && c.pieces.map(\.b) == [0.97, 5])
    #expect(c.tracks.map(\.from) == [0, 0.97] && c.tracks.map(\.to) == [0.97, 4.64] && c.tracks.map(\.srcIn) == [0, 1.33])
    #expect(c.tracks.map(\.fadeInMs) == [12, 0] && c.tracks.map(\.fadeOutMs) == [0, 12])
    // the Transcript lists the muted piece's words (they're heard, from its track)
    #expect(c.transcript(words: Self.vWords, dips: [:]).filter { !$0.isPause }.map(\.text) == ["So", "yes", "and"])
    // a later piece's synced track moves up with its picture when footage before it goes
    var d = TimelineCut(edit: ["pieces": [["clip": "W", "in": 0.0, "out": 2.0], ["clip": "V", "in": 0.0, "out": 5.0, "gainDb": -60.0]],
                               "audio": ["tracks": [["clip": "V", "srcIn": 0.0, "from": 2.0, "to": 7.0]]]], sourceLength: ["V": 9, "W": 9])
    d.cutFootage([FootageSpan(clip: "W", a: 0.5, b: 1.0)])
    #expect(d.tracks.map(\.from) == [1.5] && d.tracks.map(\.to) == [6.5])
  }

  /// A voice-over's words, and a piece's words a voice-over covers (the captions take the voice-over there), aren't the
  /// video's to cut: Delete takes them out of the captions only, and the footage and the voice-over stay. Music stays put.
  @Test func aVoiceOverAndMusicStayAndTheirWordsLeaveTheCaptionsOnly() {
    let e: [String: Any] = ["pieces": [["clip": "V", "in": 0.0, "out": 5.0]],
                            "audio": ["tracks": [["clip": "VO", "srcIn": 0.0, "from": 0.9, "to": 2.9], ["clip": "M", "srcIn": 0.0, "from": 0.0, "to": 5.0]]]]
    var c = TimelineCut(edit: e, sourceLength: ["V": 9, "VO": 3, "M": 60])
    #expect(c.syncedTracks().isEmpty)
    let r = c.deleteCaptionWords(["VO:0.800", "V:1.000"], words: Self.vWords, dips: [:])     // um of the voice-over; um under it
    #expect(r.cut == 0 && r.hidden == 2, "\(r)")
    #expect(c.pieces.count == 1 && c.tracks.map(\.from) == [0.9, 0])
    #expect(c.captionEdits.corrections == ["VO:0.800": "", "V:1.000": ""])
    // a word of the piece not under the voice-over is cut; the voice-over and the music stay where they were
    let r2 = c.deleteCaptionWords(["V:3.000"], words: Self.vWords, dips: [:])
    #expect(r2.cut > 0 && c.tracks.map(\.from) == [0.9, 0] && c.tracks.map(\.to) == [2.9, 5])
    // with the app's caption maker telling which keys still show, only those are hidden
    var d = TimelineCut(edit: e, sourceLength: ["V": 9, "VO": 3, "M": 60])
    let r3 = d.deleteCaptionWords(["VO:0.800"], words: Self.vWords, dips: [:], stillShown: { _ in ["VO:0.800", "V:0.300"] })
    #expect(r3.hidden == 1 && d.captionEdits.corrections == ["VO:0.800": ""])
  }

  /// Without the app's caption maker (no deriver), a picked voice-over word is hidden even when other picked words cut
  /// footage.
  @Test func withoutACaptionMakerVoiceOverWordsAreStillHidden() {
    var c = TimelineCut(edit: ["pieces": [["clip": "V", "in": 0.0, "out": 5.0]], "audio": ["tracks": [["clip": "VO", "srcIn": 0.0, "from": 3.5, "to": 5.0]]]],
                        sourceLength: ["V": 9, "VO": 3])
    let r = c.deleteCaptionWords(["V:1.000", "VO:0.800"], words: Self.vWords, dips: [:], stillShown: nil)
    #expect(r.cut > 0 && r.hidden == 1 && c.captionEdits.corrections == ["VO:0.800": ""])
  }

  /// An effect over a cut on a fast piece keeps its halves at the right lengths, at any millisecond edges (at 5x a half
  /// was once dropped, or the cut part landed on the end of the part before).
  @Test(arguments: [(1.0, 2.0), (1.0, 2.003), (1.0, 2.002), (1.0011, 2.002), (0.9997, 1.4441)])
  func anEffectOverACutOnAFastPiece(cut: (Double, Double)) {
    let e: [String: Any] = ["pieces": [["clip": "B", "in": 0.0, "out": 6.0, "speed": 5.0]],
                            "creatorEffects": [["id": "e", "kind": "moody", "from": 0.1, "to": 1.0, "options": [String: String](), "images": [String]()]]]
    var c = TimelineCut(edit: e, sourceLength: ["B": 9])
    c.cutFootage([FootageSpan(clip: "B", a: cut.0, b: cut.1)])
    let t0 = TimelineCut.round(TimelineCut.ceilMs(cut.0) / 5), gone = (TimelineCut.floorMs(cut.1) - TimelineCut.ceilMs(cut.0)) / 5
    let fx = c.creatorEffects.map { (TimelineCut.round($0.from), TimelineCut.round($0.to)) }
    #expect(fx.count == 2, "\(cut): \(fx)")
    #expect(fx.count == 2 && abs(fx[0].0 - 0.1) < 0.0011 && abs(fx[0].1 - t0) < 0.0011 && abs(fx[1].0 - t0) < 0.0011 && abs(fx[1].1 - (1.0 - gone)) < 0.0021, "\(cut): \(fx)")
  }

  /// A quiet stretch that is a whole shot (a piece with no words in it), or would leave a piece no footage, is listed but
  /// not picked by Identify filler, nor counted.
  @Test func aShotWithNoWordsIsntPickedAsAPause() {
    let c = TimelineCut(edit: ["pieces": [["clip": "V", "in": 0.0, "out": 2.0], ["clip": "V", "in": 10.0, "out": 15.0], ["clip": "V", "in": 2.9, "out": 3.6]]],
                        sourceLength: ["V": 20])
    let pauses = c.transcript(words: Self.vWords, dips: [:]).filter(\.isPause)
    let whole = pauses.first { $0.span == FootageSpan(clip: "V", a: 10, b: 15) }
    #expect(whole?.text == "[...5.0s]" && whole?.filler == false, "\(pauses.map { ($0.text, $0.span, $0.filler) })")
    // 2.9–3.6 holds "and" (3.0–3.4) and quiet after it to 3.6: 0.2 s, not listed; 0–2 s's quiet after "yes" (1.9–2.0) too short;
    // the pause 0.8–1.0 inside it too short: the only pause is the whole shot
    #expect(pauses.count == 1)
    // a pause leaving its piece under the shortest length isn't picked either: at 2x, "yes" ending 1.9 s and 0.12 s of
    // quiet after it are 0.085 s on the timeline
    let d = TimelineCut(edit: ["pieces": [["clip": "V", "in": 1.85, "out": 3.0, "speed": 2.0]]], sourceLength: ["V": 20])
    let p = d.transcript(words: Self.vWords, dips: [:]).filter(\.isPause)
    #expect(p.count == 1 && p[0].filler == false, "\(p.map { ($0.span, $0.filler) })")
  }

  /// The same footage twice in one caption line gets two chip ids on Remove filler words' page.
  @Test func chipIDsAreUniqueInALine() {
    let line = TimelineCaption(key: "k", start: 0, end: 1, words: [.init(text: "go", raw: "go", key: "A:1.000"), .init(text: "go", raw: "go", key: "A:1.000"),
                                                                   .init(text: "x", raw: "x", key: nil)])
    #expect(line.wordIDs == ["A:1.000", "A:1.000#2", "#2"])
  }

  /// What the Transcript does each frame while playing: find the word said (a binary search) and which paragraph holds it
  /// (the paragraphs made once with the list). At 3,600 words that's well under a millisecond a frame.
  @Test func aFrameOfTheTranscriptIsCheap() {
    let items = (0..<3600).map { k in
      TranscriptItem(kind: k % 40 == 39 ? .pause(0.6) : .word("w\(k)", key: "A:\(k)"), start: Double(k) * 0.4, end: Double(k) * 0.4 + 0.3,
                     span: FootageSpan(clip: "A", a: 0, b: 0), filler: false, id: "A:\(k)")
    }
    let paragraphs = TranscriptItem.paragraphs(items)
    #expect(paragraphs.count == 180 && paragraphs.allSatisfy { !$0.isEmpty })
    let clock = ContinuousClock(), start = clock.now
    var found = 0
    for f in 0..<300 {
      let now = TranscriptItem.said(items, at: Double(f) * 4.8 + 0.1)
      for r in paragraphs where now.map(r.contains) == true { found += 1 }
    }
    let perFrame = (clock.now - start) / 300
    #expect(found > 250)
    #expect(perFrame < .milliseconds(2), "a frame took \(perFrame)")
  }

  /// A few thousand words (the Transcript's list is made in n·log n): within a budget a debug build meets with room.
  @Test func aLongTranscriptIsQuick() {
    var words: [String: [Word]] = [:]
    for clip in ["A", "B", "C"] {
      words[clip] = (0..<1200).map { k in Word(w: k % 9 == 0 ? "um" : "word\(k)", a: Double(k) * 0.5, b: Double(k) * 0.5 + 0.35) }
    }
    let pieces: [[String: Any]] = (0..<12).map { (k: Int) -> [String: Any] in
      let from: Double = Double(k / 3) * 150
      return ["clip": ["A", "B", "C"][k % 3], "in": from, "out": from + 150]
    }
    var c = TimelineCut(edit: ["pieces": pieces], sourceLength: ["A": 700, "B": 700, "C": 700])
    _ = c.setCurve(1, "montage")
    let clock = ContinuousClock(), start = clock.now
    let t = c.transcript(words: words, dips: [:])
    let took = clock.now - start
    #expect(t.filter { !$0.isPause }.count == 3600)
    #expect(took < .milliseconds(500), "3,600 words took \(took)")
  }

  /// The Transcript's list is made again by what it's made from (a cut, an undo, a word fix, the words read again) and by
  /// nothing else: asked again with the same cut and words (the playhead moving, play and pause ask it 30 times a second,
  /// and pass neither), it's the list it had.
  @Test func theTranscriptCacheDropsOnlyForWhatItsMadeFrom() {
    var cache = TranscriptCache()
    var reads = 0
    let w = { () -> (words: [String: [Word]], dips: [String: [Double]]) in reads += 1; return (Self.words, [:]) }
    var c = Self.cut()
    let first = cache.transcript(c, wordsRevision: 1, words: w)
    for _ in 0..<30 { #expect(cache.transcript(c, wordsRevision: 1, words: w) == first) }
    #expect(cache.derivations == 1 && reads == 1, "made again with nothing changed")
    let before = c
    c.cutWords([Self.span("A", 1)], words: Self.words)                      // a cut
    _ = cache.transcript(c, wordsRevision: 1, words: w)
    #expect(cache.derivations == 2)
    c = before                                                              // an undo
    #expect(cache.transcript(c, wordsRevision: 1, words: w) == first)
    #expect(cache.derivations == 3)
    var fixed = c
    fixed.captionEdits.corrections["A:0.500"] = "HI"                        // a word fix
    #expect(cache.transcript(fixed, wordsRevision: 1, words: w).first { !$0.isPause }?.text == "HI")
    #expect(cache.derivations == 4)
    _ = cache.transcript(fixed, wordsRevision: 2, words: w)                 // the words read again (another language)
    #expect(cache.derivations == 5)
    var styled = fixed
    styled.setCaptionStyleEverywhere("bold")                                // not what it's made from
    _ = cache.transcript(styled, wordsRevision: 2, words: w)
    #expect(cache.derivations == 5, "a caption style made it again")
  }

  // MARK: random timelines, random words

  struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {          // SplitMix64
      state &+= 0x9E3779B97F4A7C15
      var z = state
      z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
      z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
      return z ^ (z >> 31)
    }
  }

  @Test(arguments: 0..<6)
  func randomWordsOnRandomTimelines(batch: Int) {
    for seed in 0..<80 {
      var rng = Seeded(state: UInt64(batch * 1000 + seed))
      // 1–4 pieces of three clips, each normal, sped, curved or with a velocity effect; words on each clip
      var pieces: [[String: Any]] = []
      for _ in 0..<Int.random(in: 1...4, using: &rng) {
        let clip = ["A", "B", "C"].randomElement(using: &rng)!, a = TimelineCut.round(Double.random(in: 0...3, using: &rng))
        var p: [String: Any] = ["clip": clip, "in": a, "out": TimelineCut.round(a + Double.random(in: 0.8...5, using: &rng))]
        if Bool.random(using: &rng) { p["speed"] = [0.5, 1.5, 2, 3].randomElement(using: &rng)! }
        pieces.append(p)
      }
      let edit: [String: Any] = ["pieces": pieces, "texts": [["lines": ["End"], "size": 60, "top": 300, "from": 0.0, "to": 0.25]],
                                 "audio": ["sounds": [["sound": "pop", "at": 0.2]]]]
      var before = TimelineCut(edit: edit, sourceLength: ["A": 9, "B": 9, "C": 9])
      for i in before.pieces.indices {
        switch Int.random(in: 0..<5, using: &rng) {
        case 1: _ = before.setCurve(i, SpeedCurve.presets.randomElement(using: &rng)!.kind)
        case 3: _ = before.setCurve(i, curve: SpeedCurve(points: [[0, 1], [0.4, 3], [0.7, 0.5], [1, 1.5]]))
        case 2: _ = before.setVelocity(i, VelocityEffect(kind: "flash", beats: (0..<Int.random(in: 0...5, using: &rng)).map { _ in Double.random(in: -0.2...1.2, using: &rng) }.sorted()))
        default: break
        }
      }
      // the end text and sound sit on the last piece's last 0.3 s, which is kept: they move by exactly what's cut
      let total = before.duration
      before.moveText(0, to: total - 0.3)
      let was = before.apply(to: edit)
      before = TimelineCut(edit: was, sourceLength: ["A": 9, "B": 9, "C": 9])
      let lastPiece = before.pieces.last!, tailFrom = lastPiece.source(at: lastPiece.length - 0.35)
      var words: [String: [Word]] = [:]
      for clip in ["A", "B", "C"] {
        var t = Double.random(in: 0...0.3, using: &rng), list: [Word] = []
        while t < 8.5 {
          let len = Double.random(in: 0.1...0.5, using: &rng)
          list.append(Word(w: Bool.random(using: &rng) ? "um" : "word", a: TimelineCut.round(t), b: TimelineCut.round(t + len)))
          t += len + Double.random(in: 0...0.4, using: &rng)
        }
        // nothing said in the tail kept for the end text
        words[clip] = list.filter { !(clip == lastPiece.clip && $0.b > tailFrom - 0.2) }
      }
      let items = before.transcript(words: words, dips: [:])
      // (nothing whose footage reaches into that tail: a trailing pause would)
      let picked = items.filter { Double.random(in: 0...1, using: &rng) < 0.35 && !($0.span.clip == lastPiece.clip && $0.span.b > tailFrom - 0.05 && $0.span.a < lastPiece.b) }
      var c = before
      let by = c.cutWords(picked.map(\.span), words: words)
      let label = "batch \(batch) seed \(seed)"
      #expect(abs(before.duration - c.duration - by) < 0.0011, "\(label)")
      if by == 0 { #expect(c == before, "\(label): nothing cut, nothing changed"); continue }
      let gonePicked = Set(picked.compactMap { i -> String? in if case let .word(_, k) = i.kind { return k } else { return nil } })
      // each frame left keeps its timing; no sliver but one holding a word that stays
      for p in c.pieces {
        let q = before.pieces[p.origin!]
        #expect(p.a >= q.a - 1e-9 && p.b <= q.b + 1e-9, "\(label)")
        for k in 0...12 {
          let s = p.a + (p.b - p.a) * Double(k) / 12
          #expect(abs((p.offset(of: s) - p.offset(of: p.a)) - (q.offset(of: s) - q.offset(of: p.a))) < (q.velocity != nil ? 1e-4 : 1e-6), "\(label): footage \(s) of \(p.clip)")
        }
        let holds = words[p.clip]!.contains { $0.b > p.a && $0.a < p.b && !gonePicked.contains(TimelineCut.wordKey(clip: p.clip, source: $0.a)) }
        #expect(p.length >= TimelineCut.shortest - 1e-9 || holds, "\(label): a sliver holding no word")
      }
      // the words picked are gone from the transcript made again
      let left = Set(c.transcript(words: words, dips: [:]).compactMap { i -> String? in if case let .word(_, k) = i.kind { return k } else { return nil } })
      let gone = picked.compactMap { i -> String? in if case let .word(_, k) = i.kind { return k } else { return nil } }
      #expect(left.isDisjoint(with: gone), "\(label): \(left.intersection(gone))")
      // the end text and sound moved up by exactly what was cut
      let out = c.apply(to: was)
      let text = (out["texts"] as? [[String: Any]])?.first
      #expect(abs((text?["from"] as? Double ?? -1) - (total - 0.3 - by)) < 0.0021, "\(label): end text")
      #expect(abs((c.texts.first?.from ?? -1) - (total - 0.3 - by)) < 0.0021, "\(label): end text on the lane")
      // reopened the same, and the undo step writes the edit byte for byte
      let back = TimelineCut(edit: out, sourceLength: ["A": 9, "B": 9, "C": 9])
      #expect(back.pieces.count == c.pieces.count && zip(back.pieces, c.pieces).allSatisfy { abs($0.length - $1.length) < 1e-6 }, "\(label): reopened")
      #expect(Self.json(before.apply(to: was)) == Self.json(was), "\(label): undo")
    }
  }

  /// What a delete must never do, whatever the pieces' edges: take any part of a word that wasn't picked.
  /// Random timelines with splits inside words, footage shown twice, pieces out of order, sped-up and curved (both curve
  /// timings) pieces; Identify filler's picks (filler words and pauses) and a few other words deleted; then every word not
  /// picked still has all of the footage each piece showed of it, in that piece's parts.
  @Test(arguments: 0..<6)
  func aDeleteKeepsEveryWordNotPicked(batch: Int) {
    for seed in 0..<100 {
      var rng = Seeded(state: UInt64(70_000 + batch * 1000 + seed))
      var words: [String: [Word]] = [:]
      for clip in ["A", "B"] {
        var t = Double.random(in: 0...0.4, using: &rng), list: [Word] = []
        while t < 8.5 {
          let len = Double.random(in: 0.08...0.6, using: &rng)
          list.append(Word(w: Int.random(in: 0..<3, using: &rng) == 0 ? "um" : "word", a: TimelineCut.round(t), b: TimelineCut.round(t + len)))
          t += len + (Bool.random(using: &rng) ? Double.random(in: 0...0.05, using: &rng) : Double.random(in: 0...1.2, using: &rng))
        }
        words[clip] = list
      }
      // ranges of the clips; some split inside a word (two pieces meeting there), some shown twice; then shuffled
      var pieces: [[String: Any]] = []
      for _ in 0..<Int.random(in: 1...3, using: &rng) {
        let clip = ["A", "B"].randomElement(using: &rng)!, a = TimelineCut.round(Double.random(in: 0...3, using: &rng))
        let b = TimelineCut.round(a + Double.random(in: 1...5, using: &rng))
        let inside = words[clip]!.filter { $0.a > a + 0.15 && $0.b < b - 0.15 }
        if let w = inside.randomElement(using: &rng), Bool.random(using: &rng) {
          let cut = TimelineCut.round(Double.random(in: w.a...w.b, using: &rng))
          pieces += [["clip": clip, "in": a, "out": cut], ["clip": clip, "in": cut, "out": b]]
        } else {
          pieces.append(["clip": clip, "in": a, "out": b])
        }
      }
      if Bool.random(using: &rng), let p = pieces.randomElement(using: &rng) { pieces.append(p) }
      pieces.shuffle(using: &rng)
      var start = TimelineCut(edit: ["pieces": pieces], sourceLength: ["A": 9, "B": 9])
      for i in start.pieces.indices {
        switch Int.random(in: 0..<4, using: &rng) {
        case 1: start.setSpeed(i, [0.5, 1.5, 2, 3].randomElement(using: &rng)!)
        case 2: _ = start.setCurve(i, SpeedCurve.presets.randomElement(using: &rng)!.kind)
        case 3: _ = start.setCurve(i, curve: SpeedCurve(points: [[0, 1], [0.4, 3], [0.7, 0.5], [1, 1.5]]))
        default: break
        }
      }
      let before = TimelineCut(edit: start.apply(to: ["pieces": pieces]), sourceLength: ["A": 9, "B": 9])
      let items = before.transcript(words: words, dips: [:])
      let picked = items.filter { $0.filler ? Double.random(in: 0...1, using: &rng) < 0.7 : Double.random(in: 0...1, using: &rng) < 0.1 }
      let pickedKeys = Set(picked.compactMap { i -> String? in if case let .word(_, k) = i.kind { return k } else { return nil } })
      var c = before
      c.cutWords(picked.map(\.span), words: words)
      let label = "batch \(batch) seed \(seed)"
      // a leftover shorter than the shortest length: a trim inward never brings back cut footage nor reaches the next
      // piece's, and a speed asked for never makes it the slowest
      for (i, p) in c.pieces.enumerated() where p.length < TimelineCut.shortest {
        var t = c
        t.trimStart(i, to: p.a + 0.001)
        #expect(t.pieces[i].a >= p.a - 1e-9 && t.pieces[i].b == p.b, "\(label): trimming a short piece's start grew it: \(p.a)–\(p.b) → \(t.pieces[i].a)–\(t.pieces[i].b)")
        t = c
        t.trimEnd(i, to: p.b - 0.001)
        #expect(t.pieces[i].b <= p.b + 1e-9 && t.pieces[i].a == p.a, "\(label): trimming a short piece's end grew it: \(p.a)–\(p.b) → \(t.pieces[i].a)–\(t.pieces[i].b)")
        #expect(p.length >= TimelineCut.tiniest - 1e-9, "\(label): a leftover under 2 ms")
      }
      for (k, p) in before.pieces.enumerated() {
        let parts = c.pieces.filter { $0.origin == p.origin }
        for w in words[p.clip]! where !pickedKeys.contains(TimelineCut.wordKey(clip: p.clip, source: w.a)) {
          let lo = max(w.a, p.a), hi = min(w.b, p.b)
          // (a fragment under TimelineCut.tiniest on the timeline, the tail of a word in a piece cut inside it, goes: it
          // can't be shown or heard)
          guard hi > lo + 1e-6, p.offset(of: hi) - p.offset(of: lo) >= TimelineCut.tiniest + 1e-6 else { continue }
          for j in 0...10 {
            let s = lo + (hi - lo) * Double(j) / 10
            if !parts.contains(where: { s >= $0.a - 0.0011 && s <= $0.b + 0.0011 }) {
              Issue.record("\(label): piece \(k) (\(p.clip) \(p.a)–\(p.b)) lost \(w.w) \(w.a)–\(w.b) at \(s); parts \(parts.map { ($0.a, $0.b) })")
              break
            }
          }
        }
      }
    }
  }

  /// Picture and sound that were in step before a delete are in step after it: random timelines with
  /// extracted tracks (muted pieces, their sound on the lane in step), a voice-over and music; random deletes through the
  /// Transcript (cutWords) and through Remove filler words (deleteCaptionWords, voice-over words among the keys). Every
  /// track that was a picture's own sound is still in step with that picture wherever both remain, has none of the
  /// footage the picture lost, and keeps all the footage the picture kept; the voice-over and the music don't move.
  @Test(arguments: 0..<6)
  func pictureAndItsSoundStayInStep(batch: Int) {
    for seed in 0..<60 {
      var rng = Seeded(state: UInt64(90_000 + batch * 1000 + seed))
      var words: [String: [Word]] = [:]
      for clip in ["V", "W", "VO"] {
        var t = Double.random(in: 0...0.4, using: &rng), list: [Word] = []
        while t < 8.5 {
          let len = Double.random(in: 0.1...0.5, using: &rng)
          list.append(Word(w: Int.random(in: 0..<3, using: &rng) == 0 ? "um" : "word", a: TimelineCut.round(t), b: TimelineCut.round(t + len)))
          t += len + Double.random(in: 0...0.9, using: &rng)
        }
        words[clip] = list
      }
      var pieces: [[String: Any]] = []
      for _ in 0..<Int.random(in: 1...4, using: &rng) {
        let clip = ["V", "W"].randomElement(using: &rng)!, a = TimelineCut.round(Double.random(in: 0...3, using: &rng))
        var p: [String: Any] = ["clip": clip, "in": a, "out": TimelineCut.round(a + Double.random(in: 1...4, using: &rng))]
        if Int.random(in: 0..<4, using: &rng) == 0 { p["speed"] = 2.0 }
        pieces.append(p)
      }
      // extract some normal-speed pieces' sound: muted, their sound a track in step under them
      var t = 0.0, tracks: [[String: Any]] = []
      for i in pieces.indices {
        let a = pieces[i]["in"] as! Double, b = pieces[i]["out"] as! Double, sp = pieces[i]["speed"] as? Double ?? 1
        if sp == 1, Bool.random(using: &rng) {
          pieces[i]["gainDb"] = -60.0
          tracks.append(["clip": pieces[i]["clip"]!, "srcIn": a, "from": TimelineCut.round(t), "to": TimelineCut.round(t + b - a), "fadeInMs": 12.0, "fadeOutMs": 12.0])
        }
        t += (b - a) / sp
      }
      let vo: [String: Any] = ["clip": "VO", "srcIn": 0.0, "from": TimelineCut.round(Double.random(in: 0...max(0.1, t - 2), using: &rng)), "to": 0.0]
      var voT = vo; voT["to"] = TimelineCut.round((vo["from"] as! Double) + 2)
      let music: [String: Any] = ["clip": "M", "srcIn": 0.0, "from": 0.0, "to": TimelineCut.round(t)]
      tracks += [voT, music]
      let edit: [String: Any] = ["pieces": pieces, "audio": ["tracks": tracks]]
      let before = TimelineCut(edit: edit, sourceLength: ["V": 9, "W": 9, "VO": 9, "M": 60])
      let synced = before.syncedTracks()
      let label = "batch \(batch) seed \(seed)"
      #expect(synced.count == tracks.count - 2, "\(label): every extracted track is in step")
      var c = before
      if Bool.random(using: &rng) {
        let items = c.transcript(words: words, dips: [:])
        c.cutWords(items.filter { $0.filler ? Double.random(in: 0...1, using: &rng) < 0.7 : Double.random(in: 0...1, using: &rng) < 0.15 }.map(\.span), words: words)
      } else {
        let keys = Set(words.flatMap { clip, list in list.compactMap { w in Double.random(in: 0...1, using: &rng) < 0.2 ? TimelineCut.wordKey(clip: clip, source: w.a) : nil } })
        c.deleteCaptionWords(keys, words: words, dips: [:])
      }
      // the voice-over and the music where they were
      for clip in ["VO", "M"] {
        let was = before.tracks.first { $0.clip == clip }!, now = c.tracks.filter { $0.clip == clip }
        #expect(now.count == 1 && now[0].from == was.from && now[0].to == was.to && now[0].srcIn == was.srcIn, "\(label): \(clip) moved")
      }
      // each picture's own sound: in step, and the same footage as its picture
      let s = c.starts
      for (k, with) in synced {
        let tr = before.tracks[k], origins = Set(with.map { before.pieces[$0].origin })
        let segs = c.tracks.filter { $0.origin == tr.origin }
        let parts = c.pieces.indices.filter { origins.contains(c.pieces[$0].origin) }
        for seg in segs {
          for j in 0...8 {
            let src = seg.srcIn + seg.length * Double(j) / 8, at = seg.from + (src - seg.srcIn)
            let shown = parts.contains { i in src >= c.pieces[i].a - 0.0015 && src <= c.pieces[i].b + 0.0015 && abs(s[i] + c.pieces[i].offset(of: src) - at) < 0.0015 }
            if !shown { Issue.record("\(label): track \(k) at footage \(src) (\(at) s) isn't in step with its picture: segs \(segs.map { ($0.srcIn, $0.from, $0.to) }) parts \(parts.map { (c.pieces[$0].a, c.pieces[$0].b, s[$0]) })"); break }
          }
        }
        for i in parts {
          let p = c.pieces[i], lo = max(p.a, tr.srcIn), hi = min(p.b, tr.srcIn + tr.length)
          guard hi > lo + 0.002 else { continue }
          for j in 0...8 {
            let src = lo + (hi - lo) * Double(j) / 8
            if !segs.contains(where: { src >= $0.srcIn - 0.0015 && src <= $0.srcIn + $0.length + 0.0015 }) {
              Issue.record("\(label): picture kept footage \(src) its sound lost"); break
            }
          }
        }
      }
    }
  }

  /// Effects, texts, stickers and sounds over a cut on a fast, curved (both timings) or velocity piece, at any millisecond
  /// edges, land as splitting at each end and deleting the middle by hand puts them (at 5x an effect's half once
  /// went, or came out the wrong length).
  @Test(arguments: 0..<6)
  func whatRidesAlongOnFastAndCurvedPiecesIsAsByHand(batch: Int) {
    for seed in 0..<60 {
      var rng = Seeded(state: UInt64(110_000 + batch * 1000 + seed))
      // beat marks on its footage too: a cut keeps them on their footage moments, as a split and delete does
      var p0: [String: Any] = ["clip": "B", "in": 0.0, "out": 6.0,
                               "beatMarks": ["marks": (0..<6).map { _ in TimelineCut.round(Double.random(in: 0...6, using: &rng)) }.sorted()]]
      let kind = Int.random(in: 0..<5, using: &rng)
      if kind == 1 { p0["speed"] = [2.0, 3.0, 5.0, 0.5].randomElement(using: &rng)! }
      var start = TimelineCut(edit: ["pieces": [p0, ["clip": "C", "in": 0.0, "out": 3.0]]], sourceLength: ["B": 9, "C": 9])
      switch kind {
      case 2: _ = start.setCurve(0, SpeedCurve.presets.randomElement(using: &rng)!.kind)
      case 3: _ = start.setCurve(0, curve: SpeedCurve(points: [[0, 1], [0.4, 4], [0.7, 0.5], [1, 2]]))
      case 4: _ = start.setVelocity(0, VelocityEffect(kind: "flash", beats: [0.1, 0.3, 0.55, 0.8]))
      default: break
      }
      let p = start.pieces[0], len = p.length
      guard len > 1.2 else { continue }
      // a cut at any millisecond edges of footage, at least 0.2 s on the timeline, 0.2 s from the piece's ends
      let t0 = Double.random(in: 0.2...(len - 0.6), using: &rng), t1 = min(len - 0.2, t0 + Double.random(in: 0.2...0.8, using: &rng))
      let a = TimelineCut.round(p.source(at: t0)), b = TimelineCut.round(p.source(at: t1))
      let ca = p.offset(of: a), cb = p.offset(of: b)
      guard cb - ca >= 0.15, ca >= 0.15, len - cb >= 0.15 else { continue }
      func fx(_ from: Double, _ to: Double, _ id: String) -> [String: Any] {
        ["id": id, "kind": "moody", "from": TimelineCut.round(from), "to": TimelineCut.round(to), "options": [String: String](), "images": [String]()]
      }
      let r = { (lo: Double, hi: Double) in TimelineCut.round(Double.random(in: lo...hi, using: &rng)) }
      let edit: [String: Any] = [
        "pieces": start.apply(to: ["pieces": [p0, ["clip": "C", "in": 0.0, "out": 3.0]]])["pieces"]!,
        "creatorEffects": [fx(ca - 0.1, cb + 0.1, "over"), fx(ca + 0.03, cb + 0.3, "inside"), fx(r(0, ca - 0.05), r(ca, len + 1), "across"), fx(cb, cb + 0.4, "at")],
        "texts": [["lines": ["Over"], "size": 60, "top": 300, "from": TimelineCut.round(ca - 0.05), "to": TimelineCut.round(cb + 0.2)],
                  ["lines": ["After"], "size": 60, "top": 300, "from": r(cb + 0.01, len + 1), "to": TimelineCut.round(len + 1.5)]],
        "overlays": [["image": "https://x/s.webp", "x": 0.5, "y": 0.5, "size": 0.3, "from": r(cb, len + 0.5), "to": TimelineCut.round(len + 1.8)]],
        "audio": ["sounds": [["sound": "pop", "at": r(cb + 0.01, len + 1)]]],
      ]
      let before = TimelineCut(edit: edit, sourceLength: ["B": 9, "C": 9])
      var c = before
      c.cutFootage([FootageSpan(clip: "B", a: a, b: b)])
      let hand = Self.byHand(before, [FootageSpan(clip: "B", a: a, b: b)])
      if let d = Self.same(c.apply(to: edit), hand.apply(to: edit)) {
        Issue.record("batch \(batch) seed \(seed) (piece kind \(kind), cut \(a)–\(b), \(ca)–\(cb) s): not as by hand: \(d) mine \(c.creatorEffects.map { ($0.id.prefix(6), $0.from, $0.to) }) hand \(hand.creatorEffects.map { ($0.id.prefix(6), $0.from, $0.to) }) before \(before.creatorEffects.map { ($0.id, $0.from, $0.to) })")
      }
      // and the effect over the whole cut has its two halves (by source: before the cut and after it)
      let over = c.creatorEffects.filter { $0.kind == "moody" && abs($0.to - TimelineCut.round(cb + 0.1 - (cb - ca))) < 0.0021 || abs($0.from - TimelineCut.round(ca - 0.1)) < 0.0011 }
      #expect(over.count >= 2, "batch \(batch) seed \(seed): \(c.creatorEffects.map { ($0.from, $0.to) })")
    }
  }

  /// A leftover shorter than the shortest length (a delete by words keeping the end of a word in a piece cut inside it): its
  /// trims never grow it (back over the cut "um", or over the next piece's footage), a speed asked for is taken (or the
  /// nearest that doesn't make it shorter), and a leftover under 2 ms goes with the cut.
  @Test(arguments: [false, true])
  func aShortLeftoverBehaves(velocity: Bool) {
    let words = ["A": [Word(w: "um", a: 0.2, b: 0.9), Word(w: "so", a: 0.9, b: 1.4), Word(w: "yes", a: 2.0, b: 2.5)]]
    var c = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 0.905], ["clip": "A", "in": 0.905, "out": 3.0]]], sourceLength: ["A": 9])
    if velocity { _ = c.setVelocity(0, VelocityEffect(kind: "flash", beats: [0.2, 0.6])) }
    c.cutWords([TimelineCut.wordSpan(clip: "A", words: words["A"]!, at: 0, dips: [])], words: words)
    // um's cut 0.17–0.9 leaves 0–0.17, and 0.9–0.905 (5 ms holding the start of "so"): kept, short
    #expect(c.pieces.map(\.a) == [0, 0.9, 0.905] && c.pieces.map(\.b) == [0.17, 0.905, 3], "\(c.pieces.map { ($0.a, $0.b) })")
    var t = c
    t.trimStart(1, to: 0.901)
    #expect(t.pieces[1].a == 0.9 && t.pieces[1].b == 0.905, "trim start: \(t.pieces[1].a)–\(t.pieces[1].b)")
    t = c
    t.trimEnd(1, to: 0.904)
    #expect(t.pieces[1].a == 0.9 && t.pieces[1].b == 0.905, "trim end: \(t.pieces[1].a)–\(t.pieces[1].b)")
    // outwards still works (bringing back what was cut, if the person asks)
    t = c
    t.trimStart(1, to: 0.8)
    #expect(t.pieces[1].a == 0.8)
    if !velocity {
      t = c
      t.setSpeed(1, 1)
      #expect(t.pieces[1].speed == 1, "1x asked: \(t.pieces[1].speed)")
      t.setSpeed(1, 2)
      #expect(t.pieces[1].speed == 1, "2x would make it shorter than it is: \(t.pieces[1].speed)")
      t.setSpeed(1, 0.5)
      #expect(t.pieces[1].speed == 0.5)
    }
    // a leftover under 2 ms goes with the cut, even holding the end of a word
    var d = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 0.9015], ["clip": "A", "in": 0.9015, "out": 3.0]]], sourceLength: ["A": 9])
    d.cutWords([TimelineCut.wordSpan(clip: "A", words: words["A"]!, at: 0, dips: [])], words: words)
    #expect(d.pieces.map(\.a) == [0, 0.9015] && d.pieces.map(\.b) == [0.17, 3], "\(d.pieces.map { ($0.a, $0.b) })")
    #expect(c.pieces[1].length < TimelineCut.shortest && c.pieces[1].length >= TimelineCut.tiniest)
  }

  // MARK: what ordinary edits do to things near a clip's end

  /// The earlier timeMap, word for word: what an ordinary edit did to what rides on the footage,
  /// for the tests below to hold the new one to.
  static func earlierTimeMap(old: [TimelineCut.Piece], new: [TimelineCut.Piece]) -> (Double) -> Double? {
    func spans(_ ps: [TimelineCut.Piece]) -> [(p: TimelineCut.Piece, start: Double)] {
      var t = 0.0
      return ps.map { p in defer { t += p.length }; return (p, t) }
    }
    let o = spans(old), n = spans(new)
    return { t in
      guard let s = o.first(where: { t >= $0.start && t < $0.start + $0.p.length }) ?? o.last(where: { t >= $0.start }) else { return t }
      let atEnd = t >= s.start + s.p.length - 0.001
      if s.p.photo {
        let same = n.filter { $0.p.photo && $0.p.clip == s.p.clip && $0.p.origin == s.p.origin }
        let along = s.p.a + (t - s.start) * s.p.speed
        guard let m = same.first(where: { along >= $0.p.a - 0.001 && along < $0.p.b - 0.001 }) ?? same.first else { return nil }
        let into = along - m.p.a
        return into >= -0.001 && (atEnd ? into <= m.p.length : into < m.p.length - 0.001) ? TimelineCut.round(m.start + max(0, into)) : nil
      }
      let src = s.p.source(at: t - s.start)
      let has = { (m: (p: TimelineCut.Piece, start: Double)) in !m.p.photo && m.p.clip == s.p.clip && src >= m.p.a - 0.001 && (atEnd ? src <= m.p.b + 0.001 : src < m.p.b - 0.001) }
      guard let m = n.first(where: { has($0) && s.p.origin != nil && $0.p.origin == s.p.origin }) ?? n.first(where: has) else { return nil }
      return TimelineCut.round(m.start + max(0, m.p.offset(of: max(m.p.a, src))))
    }
  }

  static func texts(_ times: [Double], length: Double = 0.2) -> [[String: Any]] {
    times.enumerated().map { k, t in ["lines": ["T\(k)"], "size": 60, "top": 300, "from": TimelineCut.round(t), "to": TimelineCut.round(t + length)] }
  }

  /// A speed change to 100x or 20x keeps what starts in the clip's last tenth of a second of
  /// footage (texts, a sticker, a sound).
  @Test(arguments: [100.0, 20.0])
  func aSpeedChangeKeepsWhatsNearTheClipsEnd(speed: Double) {
    let e: [String: Any] = ["pieces": [["clip": "A", "in": 0.0, "out": 10.0], ["clip": "B", "in": 0.0, "out": 3.0]],
                            "texts": Self.texts([9.5, 9.95, 9.99]),
                            "overlays": [["image": "https://x/s.webp", "x": 0.5, "y": 0.5, "size": 0.3, "from": 9.96, "to": 10.5]]]
    var c = TimelineCut(edit: e, sourceLength: ["A": 10, "B": 9])
    c.setSpeed(0, speed)
    #expect(c.texts.count == 3, "texts left: \(c.texts.map(\.from))")
    #expect(c.overlays.count == 1)
    for (t, k) in zip([9.5, 9.95, 9.99], c.texts.indices) { #expect(abs(c.texts[k].from - TimelineCut.round(t / speed)) < 0.0011) }
  }

  /// A curve whose speed ends slow: texts 8, 13, 20 and 30 ms before the clip's end stay when another clip is split.
  @Test func aSplitElsewhereKeepsTextsAtTheEndOfASlowEndingCurve() {
    var c = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 4.0], ["clip": "B", "in": 0.0, "out": 3.0]]], sourceLength: ["A": 9, "B": 9])
    _ = c.setCurve(0, curve: SpeedCurve(points: [[0, 1], [0.5, 10], [1, 0.3]]))
    let end = c.pieces[0].length
    let base = c.apply(to: ["pieces": [["clip": "A", "in": 0.0, "out": 4.0], ["clip": "B", "in": 0.0, "out": 3.0]]])
    var e = base; e["texts"] = Self.texts([0.008, 0.013, 0.020, 0.030].map { end - $0 })
    var d = TimelineCut(edit: e, sourceLength: ["A": 9, "B": 9])
    let before = d.texts.map(\.from)
    _ = d.split(at: end + 1.5)
    #expect(d.texts.map(\.from) == before, "\(before) → \(d.texts.map(\.from))")
  }

  /// Trimming the end of a clip at 1x followed by more of its footage at 50x: a text in the trimmed-off part goes,
  /// rather than jumping to the 100x piece.
  @Test func aTrimDoesntSendATextToAFastPieceOfTheSameFootage() {
    var c = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 5.0], ["clip": "A", "in": 5.0, "out": 15.0, "speed": 50.0]],
                               "texts": Self.texts([4.96, 2.0], length: 0.15)], sourceLength: ["A": 15])
    c.trimEnd(0, to: 4.9)
    #expect(c.texts.map(\.from) == [2.0], "\(c.texts.map(\.from))")
  }

  /// Ordinary edits (a speed change, a split, a trim of another clip, a clip moved) on timelines of fast and curved (both
  /// timings) clips with texts in their last few frames: whatever the earlier timeMap kept, the new code keeps, at the
  /// same place (within a millisecond).
  @Test(arguments: 0..<6)
  func ordinaryEditsKeepWhatTheEarlierTimeMapKept(batch: Int) {
    var compared = 0
    for seed in 0..<60 {
      var rng = Seeded(state: UInt64(130_000 + batch * 1000 + seed))
      var pieces: [[String: Any]] = []
      for _ in 0..<Int.random(in: 2...4, using: &rng) {
        let clip = ["A", "B", "C"].randomElement(using: &rng)!, a = TimelineCut.round(Double.random(in: 0...3, using: &rng))
        var p: [String: Any] = ["clip": clip, "in": a, "out": TimelineCut.round(a + Double.random(in: 1...5, using: &rng))]
        if Int.random(in: 0..<3, using: &rng) == 0 { p["speed"] = [2.0, 5.0, 20.0, 0.5].randomElement(using: &rng)! }
        pieces.append(p)
      }
      var start = TimelineCut(edit: ["pieces": pieces], sourceLength: ["A": 9, "B": 9, "C": 9])
      for i in start.pieces.indices {
        switch Int.random(in: 0..<5, using: &rng) {
        case 1: _ = start.setCurve(i, SpeedCurve.presets.randomElement(using: &rng)!.kind)
        case 2: _ = start.setCurve(i, curve: SpeedCurve(points: [[0, 1], [0.5, 10], [1, 0.3]]))
        default: break
        }
      }
      // texts in each clip's last four frames (and a hair before its end), and a few anywhere
      let s = start.starts
      var times: [Double] = []
      for (i, p) in start.pieces.enumerated() {
        let end = s[i] + p.length
        times += [0.0004, 0.008, 0.013, 1.0 / 30, 2.0 / 30, 3.0 / 30].map { end - $0 }.filter { $0 > s[i] }
      }
      times += (0..<3).map { _ in Double.random(in: 0...start.duration, using: &rng) }
      var e = start.apply(to: ["pieces": pieces]); e["texts"] = Self.texts(times)
      var before = TimelineCut(edit: e, sourceLength: ["A": 9, "B": 9, "C": 9])
      for k in before.texts.indices { before.markText(k, k) }
      var after = before
      let n = before.pieces.count, i = Int.random(in: 0..<n, using: &rng), other = (i + 1 + Int.random(in: 0..<(n - 1), using: &rng)) % n
      let op = Int.random(in: 0..<5, using: &rng)
      switch op {
      case 0: after.setSpeed(i, [0.5, 2, 20, 100].randomElement(using: &rng)!)
      case 1: _ = after.split(at: s[other] + after.pieces[other].length * Double.random(in: 0.2...0.8, using: &rng))
      case 2: after.trimStart(other, to: after.pieces[other].a + (after.pieces[other].b - after.pieces[other].a) * 0.3)
      case 3: after.trimEnd(other, to: after.pieces[other].b - (after.pieces[other].b - after.pieces[other].a) * 0.3)
      default: _ = after.move(i, to: other)
      }
      let map = Self.earlierTimeMap(old: before.pieces, new: after.pieces), end = after.duration
      for (k, t) in before.texts.enumerated() {
        // (a text that starts on or after the clips' end, as one of these can when the edit is read back, has no
        // footage under it to follow, and stays at its time: texts may run past the end)
        guard t.from < before.duration - 1e-6 else { continue }
        // (the earlier rule for a text: kept where its start went, unless that leaves it shorter than the shortest length)
        guard let f = map(t.from), TimelineCut.round(min(end, f + t.length)) - f >= TimelineCut.shortest else { continue }
        compared += 1
        guard let j = after.text(marked: k) else {
          Issue.record("batch \(batch) seed \(seed) op \(op): the text at \(t.from) was kept by the earlier timeMap (at \(f)) and is dropped now"); continue
        }
        if abs(after.texts[j].from - f) > 0.0011 {
          Issue.record("batch \(batch) seed \(seed) op \(op): the text at \(t.from) went to \(after.texts[j].from), the earlier timeMap to \(f)")
        }
      }
    }
    #expect(compared > 300, "only \(compared) texts compared")
  }
}
