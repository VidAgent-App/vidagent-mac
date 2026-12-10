// A removed word's punctuation stays in the Transcript: removing "Lisbon." from "I'm about to check out Lisbon." reads
// "I'm about to check out .", on the main track and on an overlay; removing the word before as well moves it on
// ("check ."); a sentence's end is never doubled and a comma only goes on a word with none; a trim, a word taken out of
// the captions or a cut at a piece's end gives nothing; the words' keys, footage and the captions' word fixes are as
// they were.
import Testing
import Foundation
@testable import VideoAgentCore

@Suite struct TranscriptPunctuationTests {
  static let words: [String: [Word]] = [
    "V": [Word(w: "I'm", a: 0.05, b: 0.3), Word(w: "about", a: 0.45, b: 0.7), Word(w: "to", a: 0.72, b: 0.8), Word(w: "check", a: 0.82, b: 1.0),
          Word(w: "out", a: 1.02, b: 1.2), Word(w: "Lisbon.", a: 1.25, b: 1.75), Word(w: "And", a: 2.2, b: 2.4), Word(w: "there's,", a: 2.45, b: 2.8),
          Word(w: "one", a: 2.85, b: 3.0), Word(w: "app.", a: 3.05, b: 3.3), Word(w: "You", a: 3.4, b: 3.6), Word(w: "need", a: 3.65, b: 4.0),
          Word(w: "it", a: 4.05, b: 4.3)],
  ]
  static func cut() -> TimelineCut {
    TimelineCut(edit: ["format": ["width": 1080, "height": 1920, "fps": 30], "pieces": [["clip": "V", "in": 0.0, "out": 4.5]]], sourceLength: ["V": 9])
  }
  static func list(_ c: TimelineCut) -> [TranscriptItem] { c.transcript(words: words, dips: [:], corrections: c.captionEdits.corrections) }
  static func said(_ c: TimelineCut) -> [String] { list(c).filter { !$0.isPause }.map(\.text) }
  /// Remove, as the Transcript's: the picked words' spans cut, every other word kept whole.
  static func remove(_ c: inout TimelineCut, _ picked: [String]) throws {
    let items = list(c)
    let spans = try picked.map { w in try #require(items.first { $0.text == w }, "no \(w) in \(items.map(\.text))").span }
    #expect(c.cutWords(spans, words: words) > 0)
  }

  @Test func aRemovedWordsFullStopStaysOnTheWordBefore() throws {
    var c = Self.cut()
    let before = Self.list(c)
    try Self.remove(&c, ["Lisbon."])
    #expect(Array(Self.said(c).prefix(6)) == ["I'm", "about", "to", "check", "out .", "And"], "\(Self.said(c))")
    // only what's shown: "out" keeps its key, id, footage and filler mark
    let out0 = try #require(before.first { $0.text == "out" }), out1 = try #require(Self.list(c).first { $0.id == out0.id })
    #expect(out1.span == out0.span && out1.filler == out0.filler && out1.kind == .word("out .", key: "V:1.020"))
    #expect(c.captionEdits.corrections.isEmpty, "the captions' word fixes changed")
    // the word before removed too: the full stop moves on to "check"
    try Self.remove(&c, ["out ."])
    #expect(Array(Self.said(c).prefix(5)) == ["I'm", "about", "to", "check .", "And"], "\(Self.said(c))")
    // a run removed at once gives the last punctuation in it
    var run = Self.cut()
    try Self.remove(&run, ["one", "app.", "You"])
    #expect(Self.said(run).contains("there's, ."), "\(Self.said(run))")
  }

  @Test func aSentencesEndIsNeverDoubledAndACommaOnlyGoesOnAWordWithNone() throws {
    // "And" has none to give
    var c = Self.cut()
    try Self.remove(&c, ["And"])
    #expect(Self.said(c).contains("Lisbon.") && Self.said(c).contains("there's,"), "\(Self.said(c))")
    // "there's," gives a comma to "And", which has none
    c = Self.cut()
    try Self.remove(&c, ["there's,"])
    #expect(Self.said(c).contains("And ,"), "\(Self.said(c))")
    // "app." after "one": a full stop; then "one ." removed: "there's," ends in a comma, and a full stop still goes on it
    try Self.remove(&c, ["one"])
    #expect(Self.said(c).contains("And ,"), "\(Self.said(c))")
    c = Self.cut()
    try Self.remove(&c, ["one", "app."])
    #expect(Self.said(c).contains("there's, ."), "\(Self.said(c))")
    // a word ending a sentence already takes no second one
    c = Self.cut()
    try Self.remove(&c, ["You"])
    #expect(Self.said(c).contains("app.") && !Self.said(c).contains { $0.hasPrefix("app. ") }, "\(Self.said(c))")
  }

  @Test func aTrimACaptionsDeletionOrACutAtTheEndGivesNothing() throws {
    // the last word cut: no piece after it, so nothing to keep it between
    var c = Self.cut()
    try Self.remove(&c, ["it"])
    #expect(Self.said(c).last == "need", "\(Self.said(c))")
    // the clip trimmed to end before "Lisbon.": not a removed word
    var t = TimelineCut(edit: ["format": ["width": 1080, "height": 1920, "fps": 30], "pieces": [["clip": "V", "in": 0.0, "out": 1.22]]], sourceLength: ["V": 9])
    #expect(Self.said(t).last == "out", "\(Self.said(t))")
    // a word taken out of the captions (its fix empty) isn't a removed word, and a fix's own punctuation is the one kept
    // ("Lisbon." blanked in the captions isn't on the Transcript: its footage cut by its span, as a Remove would)
    c = Self.cut()
    c.captionEdits.corrections["V:1.250"] = ""
    #expect(c.cutWords([TimelineCut.wordSpan(clip: "V", words: Self.words["V"]!, at: 5, dips: [])], words: Self.words) > 0)
    #expect(Self.said(c).contains("out") && !Self.said(c).contains { $0.hasSuffix(" .") }, "\(Self.said(c))")
    // (and the same cut with "Lisbon." not blanked does give it: the case above isn't passing for another reason)
    c = Self.cut()
    #expect(c.cutWords([TimelineCut.wordSpan(clip: "V", words: Self.words["V"]!, at: 5, dips: [])], words: Self.words) > 0)
    #expect(Self.said(c).contains("out ."), "\(Self.said(c))")
    c = Self.cut()
    c.captionEdits.corrections["V:1.250"] = "Lisbon!"
    try Self.remove(&c, ["Lisbon!"])
    #expect(Self.said(c).contains("out !"), "\(Self.said(c))")
    // a split at each end of "Lisbon." and the middle deleted by hand is the same cut: it gives it too
    t = TimelineCut(edit: ["format": ["width": 1080, "height": 1920, "fps": 30],
                           "pieces": [["clip": "V", "in": 0.0, "out": 1.22], ["clip": "V", "in": 1.78, "out": 4.5]]], sourceLength: ["V": 9])
    #expect(Self.said(t).contains("out ."), "\(Self.said(t))")
    // two pieces of the clip put out of order by hand: no gap between them in the footage
    t = TimelineCut(edit: ["format": ["width": 1080, "height": 1920, "fps": 30],
                           "pieces": [["clip": "V", "in": 2.0, "out": 4.5], ["clip": "V", "in": 0.0, "out": 1.22]]], sourceLength: ["V": 9])
    #expect(!Self.said(t).contains { $0.contains(" ") }, "\(Self.said(t))")
  }

  @Test func onAnOverlayTheFullStopStaysAcrossItsParts() throws {
    var c = TimelineCut(edit: ["format": ["width": 1080, "height": 1920, "fps": 30], "pieces": [["clip": "A", "in": 0.0, "out": 6.0]]],
                        sourceLength: ["A": 9, "V": 9])
    let made = c.addClipOverlay("V", length: 9, photo: false, aspect: 9.0 / 16, at: 1, part: 0...4.5)
    let i = try #require(made)
    let tag = c.clipOverlays[i].tag.value
    let lisbon = try #require(c.clipOverlayTranscript(i, words: Self.words, dips: [:]).first { $0.text == "Lisbon." })
    #expect(c.cutClipOverlayWords(i, [lisbon.span], words: Self.words) > 0)
    let tags = c.clipOverlays.filter { $0.clip == "V" }.map(\.tag.value)
    #expect(tags.count == 2 && tags.contains(tag))
    var cache = TranscriptCache()
    let both = cache.transcript(c, overlays: c.clipOverlays.indices.filter { tags.contains(c.clipOverlays[$0].tag.value) }, wordsRevision: 1) { (Self.words, [:]) }
    #expect(Array(both.filter { !$0.isPause }.map(\.text).prefix(6)) == ["I'm", "about", "to", "check", "out .", "And"], "\(both.map(\.text))")
  }
}
