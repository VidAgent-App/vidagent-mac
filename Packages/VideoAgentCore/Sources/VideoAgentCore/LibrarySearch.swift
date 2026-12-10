// The libraries' search: Video effects, Filters, Animations and Transitions find a tile by what people call it, not
// only by its name. Each item carries a few plain search words beside it in its catalogue (`words`: Cinema Bars has
// movie, film, letterbox, widescreen…), shipped with the app, so it needs no network and no AI. A search matches the
// name, the category and those words: case and accents don't matter, a plural finds the singular (movies, glitches,
// parties), and a word typed in part finds the whole one (cine finds cinema). Every word typed has to be found. An
// exact name comes first, then a name that starts with what was typed, then names with a word that starts with it, then
// the tab, then the search words; last, a name or tab that holds it inside a word (old in Golden Flip), each in the
// catalogue's own order.
import Foundation

public enum LibrarySearch {
  /// What a search reads of an item.
  public struct Item: Sendable {
    public var name: String, category: String, words: [String]
    public init(name: String, category: String = "", words: [String] = []) {
      self.name = name; self.category = category; self.words = words
    }
  }

  /// Lower case, accents off, apostrophes dropped (80's is 80s), and everything but letters, digits and & a space.
  public static func fold(_ text: String) -> String {
    let lowered = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
      .replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "\u{2019}", with: "")
    let spaced = String(lowered.unicodeScalars.map { s -> Character in
      CharacterSet.alphanumerics.contains(s) || s == "&" ? Character(s) : " "
    })
    return spaced.split(separator: " ").joined(separator: " ")
  }

  /// Whether nothing searchable was typed (only spaces or punctuation).
  public static func isBlank(_ query: String) -> Bool { terms(query).isEmpty }

  /// The words typed, folded; joining words (and, &, the, of) left out when there's anything else.
  static func terms(_ query: String) -> [String] {
    let all = fold(query).split(separator: " ").map(String.init)
    let kept = all.filter { !joiners.contains($0) }
    return kept.isEmpty ? all : kept
  }
  private static let joiners: Set<String> = ["and", "&", "the", "of"]

  /// A word as typed and as its singular: movies → movie, glitches → glitch, glasses → glass, parties → party,
  /// roses → rose, bars → bar (not glass, and nothing cut below three letters).
  static func forms(_ word: String) -> [String] {
    var out = [word]
    func add(_ s: String) { if s.count >= 3, !out.contains(s) { out.append(s) } }
    if word.hasSuffix("ies") { add(String(word.dropLast(3)) + "y") }
    if ["sses", "xes", "zes", "ches", "shes"].contains(where: word.hasSuffix) { add(String(word.dropLast(2))) }
    if word.hasSuffix("s"), !word.hasSuffix("ss") { add(String(word.dropLast())) }
    return out
  }

  /// How well an item answers a search, lower first; nil when it doesn't (or nothing was typed).
  /// 0 the name exactly, 1 a name that starts with it, 2 every word starts a word of the name, 3 of the name or the tab,
  /// 4 the whole search is one of its words, 5 every word starts a word of its name, tab or words, 6 found only inside a
  /// word of its name or tab.
  public static func rank(_ query: String, _ item: Item) -> Int? {
    let typed = terms(query)
    guard !typed.isEmpty else { return nil }
    let name = fold(item.name), category = fold(item.category)
    let words = item.words.map(fold)
    func tokens(_ s: String) -> [String] { s.split(separator: " ").map(String.init) }
    let nameTokens = tokens(name), categoryTokens = tokens(category), wordTokens = Set(words.flatMap(tokens))
    func starts(_ t: String, _ list: some Sequence<String>) -> Bool { forms(t).contains { f in list.contains { $0.hasPrefix(f) } } }
    func inName(_ t: String) -> Bool { starts(t, nameTokens) }
    func inCategory(_ t: String) -> Bool { starts(t, categoryTokens) }
    func inWords(_ t: String) -> Bool { starts(t, wordTokens) }
    func inside(_ t: String) -> Bool { forms(t).contains { name.contains($0) || category.contains($0) } }
    guard typed.allSatisfy({ inName($0) || inCategory($0) || inWords($0) || inside($0) }) else { return nil }
    // the whole search, as typed (Black & White, Zoom in and out) and without its joining words
    let wholeForms = Set(forms(fold(query)) + forms(typed.joined(separator: " ")))
    if wholeForms.contains(name) { return 0 }
    if wholeForms.contains(where: { name.hasPrefix($0) }) { return 1 }
    if typed.allSatisfy(inName) { return 2 }
    if typed.allSatisfy({ inName($0) || inCategory($0) }) { return 3 }
    if words.contains(where: wholeForms.contains) { return 4 }
    if typed.allSatisfy({ inName($0) || inCategory($0) || inWords($0) }) { return 5 }
    return 6
  }

  public static func matches(_ query: String, _ item: Item) -> Bool { rank(query, item) != nil }

  /// The items a search finds, best first, ties in their own order.
  public static func ranked<T>(_ items: [T], _ query: String, _ item: (T) -> Item) -> [T] {
    items.enumerated().compactMap { i, x in rank(query, item(x)).map { (rank: $0, at: i, x: x) } }
      .sorted { ($0.rank, $0.at) < ($1.rank, $1.at) }.map(\.x)
  }
}
