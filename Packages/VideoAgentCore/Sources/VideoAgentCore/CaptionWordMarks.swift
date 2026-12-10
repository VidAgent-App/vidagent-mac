// Auto captions' Advanced options: Auto highlight picks one word of each caption out, and Identify filler words finds the
// ums and uhs so they can be picked and taken out of the captions in one step. Both work on the device with no AI.
//
// Auto highlight's word is the one the motion runtime itself picks as a caption's keyword (its keywordOf): a number
// first, else the longest word of six or more letters that isn't a little word ("the", "because", "people"…), the
// earlier one on a tie, and none when a caption has neither. It's chosen here the same way so the capitals this puts on
// it (a spelling fix, `captions.wordCorrections`) land on the word the runtime colours, in the styles that colour
// keywords (`keywords` in their look). CaptionWordMarksTests checks the two agree.
import Foundation

public enum CaptionWordMarks {
  /// The runtime's little words, never picked.
  public static let littleWords: Set<String> = Set(("a an the and or but so to of in on at for with from by as is are was were be been being am i im you youre " +
    "he she it its we they me him her us them my your his our their this that these those there here what when where who how why do does did done " +
    "have has had not no yes just very really can will would could should about into over than then too also up out if all some any more most much " +
    "because before after again only even still back down off get got going gonna want like know think thing things people youll dont cant")
    .split(separator: " ").map(String.init))

  /// The filler words Identify filler words finds.
  public static let fillerWords: Set<String> = ["um", "uh", "uhm", "umm", "er", "erm", "ah", "hmm", "mm", "huh"]

  /// A word as the runtime weighs it: trailing punctuation off (shownWord), then only letters, numbers, $ and %.
  static func bare(_ word: String) -> String {
    var w = word
    while let last = w.last, ".,;:!?…".contains(last) { w.removeLast() }
    if w.isEmpty { w = word }
    var out = String.UnicodeScalarView()
    for s in w.unicodeScalars where s == "$" || s == "%" || kept(s.properties.generalCategory) { out.append(s) }
    return String(out)
  }
  /// \p{L} and \p{N}.
  private static func kept(_ c: Unicode.GeneralCategory) -> Bool {
    switch c {
    case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .decimalNumber, .letterNumber, .otherNumber: true
    default: false
    }
  }

  /// Which of a caption's words is its keyword (nil: none), as the runtime's keywordOf picks it.
  public static func keyword(_ words: [String]) -> Int? {
    var best: Int?, score = 5
    for (j, w) in words.enumerated() {
      let s = bare(w)
      // JavaScript's length counts UTF-16 units, and its \d is 0-9
      let n = s.unicodeScalars.contains(where: { ("0"..."9").contains($0) }) ? s.utf16.count + 10 : littleWords.contains(s.lowercased()) ? 0 : s.utf16.count
      if n > score { best = j; score = n }
    }
    return best
  }

  /// Whether a word is a filler word ("Um," and "uh" are; "umbrella" isn't).
  public static func isFiller(_ word: String) -> Bool { fillerWords.contains(bare(word).lowercased()) }
}

extension TimelineCut {
  /// Auto highlight: each caption's keyword in capitals (a spelling fix on that word, so it's undone, retyped or kept
  /// like any other). The words' keys come with `lines` (the captions as made now). How many words it changed.
  @discardableResult public mutating func highlightKeywords(_ lines: [TimelineCaption]) -> Int {
    var n = 0
    for line in lines where Self.captionKey(line.key).copy == nil {
      guard let j = CaptionWordMarks.keyword(line.words.map(\.text)), let key = line.words[j].key else { continue }
      let w = line.words[j], caps = w.text.uppercased()
      guard caps != w.text else { continue }                       // a number, or already in capitals
      captionEdits.corrections[key] = caps == w.raw ? nil : caps
      n += 1
    }
    return n
  }

  /// The keys of the filler words in `lines` (Remove filler words' Auto identify picks these).
  public static func fillerKeys(in lines: [TimelineCaption]) -> [String] {
    var seen = Set<String>()
    return lines.flatMap { $0.words.compactMap { w in w.key.flatMap { CaptionWordMarks.isFiller(w.text) && seen.insert($0).inserted ? $0 : nil } } }
  }

  /// These words (by key) taken out of the captions, as a word deleted by hand is (fixed to nothing; a caption left
  /// with no words goes): Remove filler words' Delete. How many it took out.
  @discardableResult public mutating func removeCaptionWords(_ keys: some Sequence<String>) -> Int {
    var n = 0
    for k in Set(keys) where captionEdits.corrections[k] != "" { captionEdits.corrections[k] = ""; n += 1 }
    return n
  }

  /// Generate from: what the captions are made from (captions.source).
  public mutating func setCaptionSource(_ source: CaptionSource) { captionEdits.source = source }
}
