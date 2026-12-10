// A script made into speech on the device. The voice model makes a sentence or two at a time, so a script is split into
// pieces first, and it gives no word times, so afterwards the script's own words are timed by what Apple's transcriber
// heard in the result, with each piece's place in the sound to fall back on.
import Foundation
import NaturalLanguage

public enum SpeechScript {
  /// A piece of the script, and whether a line break follows it (a longer pause, as a new caption line would have).
  public struct Piece: Equatable, Sendable {
    public var text: String
    public var lineEnd: Bool
    public init(text: String, lineEnd: Bool) { self.text = text; self.lineEnd = lineEnd }
  }

  /// A piece as it came out: its text, and when it's said in the whole sound.
  public struct Spoken: Equatable, Sendable {
    public var text: String
    public var a: Double, b: Double
    public init(text: String, a: Double, b: Double) { self.text = text; self.a = a; self.b = b }
  }

  /// The script in pieces of whole sentences, each up to about `most` characters. A line break always ends one; a
  /// sentence longer than that is split at commas, semicolons or dashes, and at spaces if it must be. Pieces only ever
  /// split where there's a space or a line break, so their words, put together, are the script's words.
  public static func pieces(_ script: String, most: Int = 240) -> [Piece] {
    var out: [Piece] = []
    let lines = script.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    for line in lines {
      var current = ""
      for sentence in sentences(line).flatMap({ shorter($0, most: most) }) {
        if current.isEmpty { current = sentence }
        else if current.count + 1 + sentence.count <= most { current += " " + sentence }
        else { out.append(Piece(text: current, lineEnd: false)); current = sentence }
      }
      if !current.isEmpty { out.append(Piece(text: current, lineEnd: true)) }
    }
    if let last = out.indices.last { out[last].lineEnd = false }   // nothing follows the last one
    return out
  }

  private static func sentences(_ line: String) -> [String] {
    let tokenizer = NLTokenizer(unit: .sentence)
    tokenizer.string = line
    var out: [String] = []
    tokenizer.enumerateTokens(in: line.startIndex..<line.endIndex) { range, _ in
      let s = line[range].trimmingCharacters(in: .whitespaces)
      if !s.isEmpty { out.append(s) }
      return true
    }
    return out.isEmpty ? [line] : out
  }

  /// A sentence too long for one piece, in parts: at a comma, semicolon, colon or dash where it can be, else at spaces.
  private static func shorter(_ sentence: String, most: Int) -> [String] {
    guard sentence.count > most else { return [sentence] }
    var parts: [String] = [], current = ""
    for word in sentence.split(separator: " ").map(String.init) {
      let next = current.isEmpty ? word : current + " " + word
      if next.count > most, !current.isEmpty { parts.append(current); current = word; continue }
      current = next
      if current.count >= most / 2, let last = word.last, ",;:—–".contains(last) { parts.append(current); current = "" }
    }
    if !current.isEmpty { parts.append(current) }
    return parts
  }

  /// The script's words, as the captions show them, each timed in the sound: by the word the transcriber heard where the
  /// two line up (the same word, ignoring case and punctuation), and the words between those placed in proportion to
  /// their letters, inside their piece's time. With nothing heard, each piece's words share its time by their letters.
  public static func timedWords(_ script: String, heard: [Word], spoken: [Spoken]) -> [Word] {
    let tokens = script.split(whereSeparator: \.isWhitespace).map(String.init)
    guard !tokens.isEmpty else { return [] }
    let base = baseTimes(tokens, spoken: spoken)
    let keys = tokens.map(key), heardKeys = heard.map { key($0.w) }
    // anchors: script word i is heard word j
    var anchor = [Int?](repeating: nil, count: tokens.count)
    for (i, j) in align(keys, heardKeys) where !keys[i].isEmpty && keys[i] == heardKeys[j] { anchor[i] = j }
    let anchored = anchor.indices.filter { anchor[$0] != nil }
    guard !anchored.isEmpty else { return zip(tokens, base).map { Word(w: $0, a: $1.a, b: $1.b) } }
    let end = max(spoken.last?.b ?? 0, base.last?.b ?? 0, heard.last?.b ?? 0)
    var out = base
    for i in anchored { let w = heard[anchor[i]!]; out[i] = (w.a, max(w.a, w.b)) }
    // the words before the first anchor, between two, and after the last: their estimate fitted into the gap
    var bounds: [(from: Int, to: Int, start: Double, stop: Double)] = []
    bounds.append((0, anchored[0], min(base[0].a, out[anchored[0]].a), out[anchored[0]].a))
    for (l, r) in zip(anchored, anchored.dropFirst()) where r > l + 1 { bounds.append((l + 1, r, out[l].b, out[r].a)) }
    if let last = anchored.last, last < tokens.count - 1 { bounds.append((last + 1, tokens.count, out[last].b, max(out[last].b, end))) }
    for g in bounds where g.to > g.from {
      let from = base[g.from].a, to = base[g.to - 1].b
      for i in g.from..<g.to {
        guard to > from, g.stop > g.start else { out[i] = (g.start, g.start); continue }
        let scale = (g.stop - g.start) / (to - from)
        out[i] = (g.start + (base[i].a - from) * scale, g.start + (base[i].b - from) * scale)
      }
    }
    return zip(tokens, out).map { Word(w: $0, a: r3($1.a), b: r3($1.b)) }
  }

  /// Each word's time from its piece's alone: the piece's time shared by letters (the script's words, piece by piece).
  private static func baseTimes(_ tokens: [String], spoken: [Spoken]) -> [(a: Double, b: Double)] {
    var out: [(a: Double, b: Double)] = []
    for p in spoken {
      let words = p.text.split(whereSeparator: \.isWhitespace).map(String.init)
      out += TimelineCut.scriptWords(p.text, length: max(0, p.b - p.a)).prefix(words.count).map { (p.a + $0.a, p.a + $0.b) }
    }
    if out.count < tokens.count {                                  // pieces that don't cover the script: the rest at the end
      let from = out.last?.b ?? 0
      out += (out.count..<tokens.count).map { _ in (from, from) }
    }
    return Array(out.prefix(tokens.count))
  }

  /// A word as compared: lower case, letters, digits and apostrophes only.
  static func key(_ w: String) -> String {
    String(w.lowercased().replacingOccurrences(of: "’", with: "'").unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == "'" })
  }

  /// The pairs (script word, heard word) of the cheapest line-up of two word lists (edit distance: a word kept, changed,
  /// left out or added costs 0, 1, 1 and 1), in order.
  static func align(_ a: [String], _ b: [String]) -> [(Int, Int)] {
    guard !a.isEmpty, !b.isEmpty else { return [] }
    let n = a.count, m = b.count
    var d = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
    for i in 0...n { d[i][0] = i }
    for j in 0...m { d[0][j] = j }
    for i in 1...n {
      for j in 1...m {
        d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
      }
    }
    var pairs: [(Int, Int)] = [], i = n, j = m
    while i > 0, j > 0 {
      if d[i][j] == d[i - 1][j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1) { pairs.append((i - 1, j - 1)); i -= 1; j -= 1 }
      else if d[i][j] == d[i - 1][j] + 1 { i -= 1 }
      else { j -= 1 }
    }
    return pairs.reversed()
  }

  static func r3(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }
}
