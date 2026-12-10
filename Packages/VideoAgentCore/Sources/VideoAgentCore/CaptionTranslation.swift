// Bilingual captions: a translated second line under each caption. The
// edit keeps the translations as `captions.translation`: {lang, lines: {key: {from, to}}}, by caption key (a line's
// first word's clip and source time, as the runtime keys it), each with the caption's words it was made from. A line
// whose words have changed since (a word fixed, the captions regrouped by another style) has no second line until it's
// translated again, so a translation never sits under words it doesn't match.
//
// The motion runtime draws the captions, so the second line is put on each caption item as it's drawn: `subs` works out
// every item's line from the motion doc, and the page script va-caption-subs.js (App/Resources/hyperframes) puts it
// under the caption's words, in its style, in the editor's preview and the saved video's captures.
import Foundation

public struct CaptionTranslation: Equatable, Sendable, Codable {
  /// One caption's translation: the caption's words it was made from (as shown), and the translated line.
  public struct Line: Equatable, Sendable, Codable {
    public var from: String
    public var to: String
    public init(from: String, to: String) { self.from = from; self.to = to }
  }
  /// The language translated into (a BCP-47 code, "es", "zh-Hans"…).
  public var lang: String
  /// By caption key.
  public var lines: [String: Line]
  /// Translated for the captions picked only: a caption with no line of its own isn't translated by itself when the
  /// captions change; one whose words changed still is. Nil (false): every caption has one.
  public var picked: Bool?
  public init(lang: String, lines: [String: Line] = [:], picked: Bool? = nil) { self.lang = lang; self.lines = lines; self.picked = picked == true ? true : nil }

  enum CodingKeys: String, CodingKey { case lang, lines, picked }
  struct Key: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
  }
  /// (a line that isn't one is left out, not the whole translation)
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    lang = try c.decode(String.self, forKey: .lang)
    var lines: [String: Line] = [:]
    if let l = try? c.nestedContainer(keyedBy: Key.self, forKey: .lines) {
      for k in l.allKeys {
        if let line = try? l.decode(Line.self, forKey: k), !line.to.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { lines[k.stringValue] = line }
      }
    }
    self.lines = lines
    picked = (try? c.decodeIfPresent(Bool.self, forKey: .picked)) == true ? true : nil
  }
  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(lang, forKey: .lang)
    try c.encode(lines, forKey: .lines)
    if picked == true { try c.encode(true, forKey: .picked) }
  }

  /// From the edit's `captions.translation`; nil when it isn't one (no language).
  public init?(_ value: Any?) {
    guard let d = value as? [String: Any], let lang = d["lang"] as? String, !lang.isEmpty else { return nil }
    self.lang = lang
    var lines: [String: Line] = [:]
    for (key, v) in (d["lines"] as? [String: Any]) ?? [:] {
      guard let l = v as? [String: Any], let from = l["from"] as? String, let to = l["to"] as? String,
            !to.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
      lines[key] = Line(from: from, to: to)
    }
    self.lines = lines
    picked = d["picked"] as? Bool == true ? true : nil
  }
  /// As the edit keeps it.
  public var json: [String: Any] {
    var out: [String: Any] = ["lang": lang, "lines": lines.mapValues { ["from": $0.from, "to": $0.to] }]
    if picked == true { out["picked"] = true }
    return out
  }

  /// A caption's words as compared: letters and digits only, lower-cased (so a style that writes them in capitals or
  /// drops the punctuation still matches).
  public static func plain(_ s: String) -> String {
    String(String.UnicodeScalarView(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }))
  }

  /// The second line of the caption with `key` (its copies' too: `src`, the line it copies) showing `text`, nil when
  /// it has none or its words have changed since it was translated.
  public func line(key: String, src: String? = nil, text: String) -> String? {
    let said = Self.plain(text)
    for k in [key, src].compactMap({ $0 }) {
      if let l = lines[k], Self.plain(l.from) == said { return l.to.trimmingCharacters(in: .whitespacesAndNewlines) }
    }
    return nil
  }

  /// Every caption item's second line in `motion` (a MotionDoc: its items of type "caption"), keyed by item id; nil
  /// when none has one.
  public func subs(motion: [String: Any]) -> [String: String]? {
    var out: [String: String] = [:]
    for item in (motion["items"] as? [[String: Any]]) ?? [] where item["type"] as? String == "caption" {
      guard let id = item["id"] as? String else { continue }
      let key = item["key"] as? String ?? (id.hasPrefix("cap:") ? String(id.dropFirst(4)) : id)
      let src = (item["src"] as? [String: Any])?["caption"] as? String
      let words = (((item["fields"] as? [String: Any])?["words"]) as? [[String: Any]]) ?? []
      let text = words.compactMap { $0["w"] as? String }.joined(separator: " ")
      if let to = line(key: key, src: src, text: text), !to.isEmpty { out[id] = to }
    }
    return out.isEmpty ? nil : out
  }

  /// The lines as the page script reads them (`window.__VA_CAPTION_SUBS__ = …`), nil without any.
  public static func script(_ subs: [String: String]?) -> String? {
    guard let subs, !subs.isEmpty, let d = try? JSONSerialization.data(withJSONObject: subs, options: .sortedKeys) else { return nil }
    return "window.__VA_CAPTION_SUBS__ = " + String(decoding: d, as: UTF8.self).replacingOccurrences(of: "</", with: "<\\/") + ";"
  }

  public static let languages = ["en", "es", "fr", "de", "it", "pt", "ja", "ko", "zh-Hans", "zh-Hant", "ar", "hi", "id", "vi",
                                 "th", "tr", "ru", "uk", "pl", "nl", "sv", "fil", "ms"]
}

extension TimelineCut {
  /// Bilingual captions set, taken off (nil), or given more lines (`adding`, kept with the
  /// ones it has when it's the same language).
  public mutating func setCaptionTranslation(_ t: CaptionTranslation?) { captionEdits.translation = t }

  public mutating func addCaptionTranslations(_ lines: [String: CaptionTranslation.Line], lang: String) {
    guard var t = captionEdits.translation, t.lang == lang else { return }
    t.lines.merge(lines) { _, new in new }
    captionEdits.translation = t
  }

  public func untranslatedCaptions(_ lines: [TimelineCaption], asking: Set<String>? = nil) -> [(key: String, text: String)] {
    guard let t = captionEdits.translation else { return [] }
    var seen = Set<String>()
    return lines.compactMap { l in
      let base = TimelineCut.captionKey(l.key).base
      if let asking, !asking.contains(base) { return nil }
      if t.picked == true, asking == nil, t.lines[base] == nil { return nil }
      guard !CaptionTranslation.plain(l.text).isEmpty, t.line(key: l.key, src: base, text: l.text) == nil, seen.insert(base).inserted else { return nil }
      return (base, l.text)
    }
  }
}
