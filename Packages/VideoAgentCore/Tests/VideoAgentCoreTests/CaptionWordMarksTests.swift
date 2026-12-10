import Testing
import Foundation
@testable import VideoAgentCore

/// Captions with fixed words, and the word Auto highlight picks in each (nil: none).
private let picks: [([String], Int?)] = [
  (["your", "videos", "but", "they", "always", "come", "out", "looking", "bad"], 7),   // the longest meaningful word
  (["Claude", "can", "edit", "your", "videos"], 0),                                   // six letters each: the first
  (["we", "made", "$40", "in", "a", "day"], 2),                                        // a number beats words
  (["it", "took", "12", "hours,", "really."], 2),
  (["because", "people", "really", "think"], nil),                                     // little words only
  (["this", "is", "red."], nil),                                                       // nothing of six letters
  (["talking", "now."], 0),
  (["Brilliant!", "absolutely"], 1),                                                   // punctuation doesn't count
  (["café", "naïveté", "là"], 1),
  ([], nil),
]

@Test func autoHighlightPicksOneWordByFixedRules() {
  for (words, want) in picks { #expect(CaptionWordMarks.keyword(words) == want, "\(words)") }
}

@Test func fillerWordsAreFound() {
  for w in ["um", "Um,", "UH", "uhm", "umm", "er.", "erm", "ah", "hmm", "mm", "huh,"] { #expect(CaptionWordMarks.isFiller(w), "\(w)") }
  for w in ["umbrella", "her", "a", "hum", "like", "so", ""] { #expect(!CaptionWordMarks.isFiller(w), "\(w)") }
}

/// Two captions: "um so we made $40" (clip A from 1 s) and "uh honestly incredible" (clip B from 4 s), a word every half second.
private func lines() -> [TimelineCaption] {
  func line(_ clip: String, _ at: Double, _ said: [String]) -> TimelineCaption {
    TimelineCaption(key: String(format: "%@:%.3f", clip, at), start: at, end: at + Double(said.count) * 0.5, words: said.enumerated().map { i, w in
      .init(text: w, raw: w, key: String(format: "%@:%.3f", clip, at + Double(i) * 0.5))
    })
  }
  return [line("A", 1, ["um", "so", "we", "made", "$40"]), line("B", 4, ["uh", "honestly", "incredible"])]
}

@Test func autoHighlightPutsTheWordInCapitalsAsAWordFix() {
  var cut = TimelineCut(edit: ["pieces": []])
  // "$40" is already as it shows in capitals: only the second caption changes
  #expect(cut.highlightKeywords(lines()) == 1)
  #expect(cut.captionEdits.corrections == ["B:5.000": "INCREDIBLE"])
  // a word fixed by hand before is put in capitals as fixed
  var fixed = lines()
  fixed[1].words[2].text = "unbelievable!"
  cut = TimelineCut(edit: ["pieces": []])
  cut.highlightKeywords(fixed)
  #expect(cut.captionEdits.corrections == ["B:5.000": "UNBELIEVABLE!"])
  // a copy of a line isn't highlighted twice, and a word said in capitals needs no fix
  var copy = lines()[1]; copy.key += "+1"
  var said = lines()[1]; said.words[2].raw = "INCREDIBLE"; said.words[2].text = "INCREDIBLE"
  cut = TimelineCut(edit: ["pieces": []])
  #expect(cut.highlightKeywords([copy, said]) == 0 && cut.captionEdits.corrections.isEmpty)
}

@Test func fillerWordsComeOutInOneChange() {
  var cut = TimelineCut(edit: ["pieces": []])
  #expect(cut.removeCaptionWords(TimelineCut.fillerKeys(in: lines())) == 2)
  #expect(cut.captionEdits.corrections == ["A:1.000": "", "B:4.000": ""])
  // kept on the edit, and read back the same
  let e: [String: Any] = ["pieces": [], "captions": ["style": "classic"]]
  let saved = cut.apply(to: e)
  #expect((saved["captions"] as? [String: Any])?["wordCorrections"] as? [String: String] == ["A:1.000": "", "B:4.000": ""])
  #expect(TimelineCut(edit: saved).captionEdits.corrections == cut.captionEdits.corrections)
  // nothing left to take out
  var again = TimelineCut(edit: saved)
  var shown = lines(); shown[0].words.removeFirst(); shown[1].words.removeFirst()
  #expect(TimelineCut.fillerKeys(in: shown).isEmpty && again.removeCaptionWords(TimelineCut.fillerKeys(in: shown)) == 0)
}

@Test func autoHighlightIsSavedAndKeptThroughAStyleChange() {
  var cut = TimelineCut(edit: ["pieces": [], "captions": ["style": "classic"]])
  cut.setCaptionStyleEverywhere("classic")
  cut.setCaptionLookEverywhere(change: ["keywords": true])
  cut.highlightKeywords(lines())
  let saved = cut.apply(to: ["pieces": []])
  let c = saved["captions"] as! [String: Any]
  #expect((c["appearance"] as? [String: Bool]) == ["keywords": true])
  #expect((c["wordCorrections"] as? [String: String]) == ["B:5.000": "INCREDIBLE"])
  var back = TimelineCut(edit: saved)
  #expect(back.captionEdits == cut.captionEdits)
  // another style for every caption keeps the keywords switched on, not the rest of the look
  back.setCaptionLookEverywhere(change: ["textColor": "#FF0000"])
  back.setCaptionStyleEverywhere("hype")
  #expect(((back.apply(to: ["pieces": []])["captions"] as! [String: Any])["appearance"] as? [String: Bool]) == ["keywords": true])
}

/// Remove filler words: Auto identify picks the filler words' keys, more can be picked by hand, and Delete takes the
/// picked words out of the captions in one change, kept on the edit.
@Test func pickedWordsComeOutInOneChange() {
  #expect(TimelineCut.fillerKeys(in: lines()) == ["A:1.000", "B:4.000"])
  var cut = TimelineCut(edit: ["pieces": []])
  // the filler words and a word picked by hand ("so"), one picked twice
  #expect(cut.removeCaptionWords(["A:1.000", "B:4.000", "A:1.500", "A:1.000"]) == 3)
  #expect(cut.captionEdits.corrections == ["A:1.000": "", "A:1.500": "", "B:4.000": ""])
  #expect(cut.removeCaptionWords(["A:1.000"]) == 0)                    // already out
  let saved = cut.apply(to: ["pieces": [], "captions": ["style": "classic"]])
  #expect(TimelineCut(edit: saved).captionEdits.corrections == cut.captionEdits.corrections)
}

/// Generate from (captions.source): what the captions are made from, kept on the edit; All is
/// left out, so an edit made before the setting (and one set back to All) reads and saves as it always did.
@Test func captionSourceIsSavedAndReadBack() {
  for source in [CaptionSource.video, .voiceover] {
    var cut = TimelineCut(edit: ["pieces": [], "captions": ["style": "classic"]])
    cut.setCaptionSource(source)
    let saved = cut.apply(to: ["pieces": [], "captions": ["style": "classic"]])
    #expect((saved["captions"] as? [String: Any])?["source"] as? String == source.rawValue)
    var back = TimelineCut(edit: saved)
    #expect(back.captionEdits.source == source && back.captionEdits == cut.captionEdits)
    // a style for every caption keeps it; All takes it off the edit
    back.setCaptionStyleEverywhere("hype")
    #expect((back.apply(to: saved)["captions"] as? [String: Any])?["source"] as? String == source.rawValue)
    back.setCaptionSource(.all)
    #expect((back.apply(to: saved)["captions"] as? [String: Any])?["source"] == nil)
  }
  // an old edit, and one with a value this build doesn't know: All
  #expect(TimelineCut(edit: ["pieces": [], "captions": ["style": "hype"]]).captionEdits.source == .all)
  #expect(TimelineCut(edit: ["pieces": [], "captions": ["style": "hype", "source": "music"]]).captionEdits.source == .all)
  // an old edit saved again gains no source
  let old: [String: Any] = ["pieces": [], "captions": ["style": "hype"]]
  #expect((TimelineCut(edit: old).apply(to: old)["captions"] as? [String: Any])?["source"] == nil)
}
