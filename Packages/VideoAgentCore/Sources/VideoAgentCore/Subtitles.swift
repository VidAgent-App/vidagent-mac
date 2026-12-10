// Subtitle files (.srt, the common kind: a number, "00:00:01,000 --> 00:00:02,500", the words, a blank line), brought in
// as captions and saved from them. Brought in, each entry is a caption made from a script
// (TimelineCutScriptCaptions.swift) at its own times, so they may run on past the video's end, as Add captions' do;
// saved, every caption on the timeline is an entry, in time order.
import Foundation

public enum Subtitles {
  /// A subtitle's entry: when it shows (seconds) and its words, its lines joined by a space.
  public struct Entry: Equatable, Sendable {
    public var start: Double, end: Double, text: String
    public init(start: Double, end: Double, text: String) { self.start = start; self.end = end; self.text = text }
  }

  /// An .srt file's text read as entries, in time order: each with a time line and some words (its number may be
  /// missing; a comma or a full stop before the milliseconds, hours left out, Windows line ends and a byte-order mark
  /// are all taken). Tags (<i>, <font …>, {\an8}) come off the words. One with no words, or ending before it starts, is
  /// left out.
  public static func read(_ file: String) -> [Entry] {
    let text = file.replacingOccurrences(of: "\u{FEFF}", with: "").replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    var out: [Entry] = []
    var current: (start: Double, end: Double)?
    var words: [String] = []
    func close() {
      if let c = current {
        let joined = words.map(clean).filter { !$0.isEmpty }.joined(separator: " ")
        if !joined.isEmpty, c.end > c.start { out.append(Entry(start: c.start, end: c.end, text: joined)) }
      }
      current = nil; words = []
    }
    for raw in text.components(separatedBy: "\n") {
      let line = raw.trimmingCharacters(in: .whitespaces)
      // (no blank line before it: the number just read was this entry's, not the last one's words)
      if let times = timing(line) { if let last = words.last, last.allSatisfy(\.isNumber) { words.removeLast() }; close(); current = times; continue }
      if line.isEmpty { close(); continue }
      guard current != nil else { continue }             // the entry's number, or anything before the first time line
      words.append(line)
    }
    close()
    return out.enumerated().sorted { $0.element.start != $1.element.start ? $0.element.start < $1.element.start : $0.offset < $1.offset }.map(\.element)
  }

  /// "00:00:01,000 --> 00:00:02,500" (with anything after it, as a position some files add), nil for anything else.
  static func timing(_ line: String) -> (start: Double, end: Double)? {
    let parts = line.components(separatedBy: "-->")
    guard parts.count == 2, let a = seconds(parts[0]), let b = seconds(parts[1].split(whereSeparator: \.isWhitespace).first.map(String.init) ?? "") else { return nil }
    return (a, b)
  }

  /// "01:02:03,456", "02:03.456" or "3,5": seconds, nil when it isn't a time.
  static func seconds(_ s: String) -> Double? {
    let t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
    let fields = t.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
    guard (1...3).contains(fields.count), !t.isEmpty else { return nil }
    var total = 0.0
    for (i, f) in fields.enumerated() {
      guard !f.isEmpty, f.allSatisfy({ $0.isNumber || $0 == "." }), let v = Double(f), v >= 0 else { return nil }
      if i < fields.count - 1, f.contains(".") { return nil }
      total = total * 60 + v
    }
    return total
  }

  /// A subtitle's words without the tags some files carry.
  static func clean(_ line: String) -> String {
    var s = line
    for pattern in ["<[^>]*>", "\\{[^}]*\\}"] { s = s.replacingOccurrences(of: pattern, with: "", options: .regularExpression) }
    return s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }

  /// Entries as an .srt file: numbered from 1, times to the millisecond, the words on one line (a caption shown on two
  /// lines is one entry, its words on one line).
  public static func write(_ entries: [Entry]) -> String {
    entries.enumerated().map { i, e in "\(i + 1)\n\(stamp(e.start)) --> \(stamp(e.end))\n\(e.text)\n" }.joined(separator: "\n")
  }

  /// "00:01:02,345".
  static func stamp(_ t: Double) -> String {
    let ms = Int((max(0, t) * 1000).rounded())
    return String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60, ms % 1000)
  }

  /// Safe base filename (without `.srt`) for the subtitle save sheet, named after the project's human-readable `title`
  /// and falling back to `fallback` when the title sanitizes to nothing.
  public static func filename(title: String, fallback: String) -> String {
    let bad = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/:\\"))
    var cleaned = String(title.unicodeScalars.map { bad.contains($0) ? Character("-") : Character($0) })
      .split(whereSeparator: \.isWhitespace)
      .joined(separator: " ")
      .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
    if cleaned.lowercased().hasSuffix(".srt") {
      cleaned = String(cleaned.dropLast(4)).trimmingCharacters(in: CharacterSet(charactersIn: ". "))
    }
    if !cleaned.isEmpty { return String(cleaned.prefix(120)) }
    let fb = fallback.trimmingCharacters(in: CharacterSet(charactersIn: ". /:\\"))
    return fb.isEmpty ? "Subtitles" : fb
  }
}

extension TimelineCut {
  /// A caption made from a script or a file given new words: shown on as many lines as they need, its last line staying
  /// where it was (as Add captions lays one).
  public mutating func setCaptionTextWords(_ i: Int, _ words: String) {
    guard texts.indices.contains(i), texts[i].caption == true else { return }
    let shown = Self.captionShownLines(words)
    guard !shown.isEmpty else { return }
    let bottom = texts[i].top + Double(texts[i].lines.count - 1) * texts[i].size * 1.32
    texts[i].typography = nil                          // (styled letters don't follow new words)
    texts[i].lines = shown
    texts[i].top = Self.round(bottom - Double(shown.count - 1) * texts[i].size * 1.32)
  }
}
