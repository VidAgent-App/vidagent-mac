// Per-word caption highlights: picked words in the captions rendered with their own font, colour, outline and size
// (for example, a yellow script font on emphasized words while surrounding words keep the base caption font).
//
// The edit keeps the highlighted word keys (clip:source-start, matching captions.wordCorrections so highlights follow
// each word even if lines regroup) and their style in `captions.highlights`:
//   { words: ["clip:1.250", ...], style: { fontFamily, textColor, outlineColor, scale, bold, italic } }
//
// The motion runtime draws the captions, so `table(motion:lines:)` resolves each caption item's highlighted word
// indices and va-caption-highlights.js (App/Resources/hyperframes) styles those `.w` spans in both the editor's live
// preview and the saved video's WebKit captures.
import Foundation

public struct CaptionHighlights: Equatable, Sendable, Codable {
  public struct Style: Equatable, Sendable, Codable {
    public static let defaultColor = "#F6D93B"
    public static let defaultOutline = "#000000"
    public static let defaultScale = 1.35
    public static let scaleRange = 1.0...1.8

    public var fontFamily: String?
    public var textColor: String?
    /// Hex colour for the highlighted word's outline; "" turns the outline off, nil keeps the default black outline.
    public var outlineColor: String?
    /// Hex/rgba background pill colour behind the highlighted word; "" or nil turns the pill off.
    public var backgroundColor: String?
    /// Hex/rgba glow colour around the highlighted word; "" or nil turns glow off.
    public var glowColor: String?
    public var scale: Double?
    public var bold: Bool?
    public var italic: Bool?
    public var underline: Bool?
    /// Optional single emoji rendered above this highlighted word ("" or nil for none).
    public var emoji: String?

    public init(fontFamily: String? = nil, textColor: String? = nil, outlineColor: String? = nil,
                backgroundColor: String? = nil, glowColor: String? = nil,
                scale: Double? = nil, bold: Bool? = nil, italic: Bool? = nil,
                underline: Bool? = nil, emoji: String? = nil) {
      self.fontFamily = fontFamily
      self.textColor = textColor
      self.outlineColor = outlineColor
      self.backgroundColor = backgroundColor
      self.glowColor = glowColor
      self.scale = scale
      self.bold = bold
      self.italic = italic
      self.underline = underline
      self.emoji = emoji
    }

    public var isEmpty: Bool {
      fontFamily == nil && textColor == nil && outlineColor == nil && backgroundColor == nil && glowColor == nil
        && scale == nil && bold == nil && italic == nil && underline == nil && emoji == nil
    }

    /// Merges an optional per-word override on top of this base style.
    public func merged(with override: Style?) -> Style {
      guard let ov = override else { return self }
      return Style(
        fontFamily: ov.fontFamily ?? fontFamily,
        textColor: ov.textColor ?? textColor,
        outlineColor: ov.outlineColor ?? outlineColor,
        backgroundColor: ov.backgroundColor ?? backgroundColor,
        glowColor: ov.glowColor ?? glowColor,
        scale: ov.scale ?? scale,
        bold: ov.bold ?? bold,
        italic: ov.italic ?? italic,
        underline: ov.underline ?? underline,
        emoji: ov.emoji ?? emoji
      )
    }

    public var resolvedColor: String { textColor ?? Self.defaultColor }
    public var resolvedOutline: String { outlineColor ?? Self.defaultOutline }
    public var resolvedScale: Double {
      let s = scale ?? Self.defaultScale
      return s.isFinite ? min(Self.scaleRange.upperBound, max(Self.scaleRange.lowerBound, s)) : Self.defaultScale
    }

    public init(_ d: [String: Any]) {
      let f = (d["fontFamily"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
      fontFamily = f?.isEmpty == false ? f : nil
      let c = (d["textColor"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
      textColor = c?.isEmpty == false ? c : nil
      if let o = d["outlineColor"] as? String { outlineColor = o.trimmingCharacters(in: .whitespacesAndNewlines) }
      if let bg = d["backgroundColor"] as? String {
        let t = bg.trimmingCharacters(in: .whitespacesAndNewlines)
        backgroundColor = t.isEmpty ? "" : t
      }
      if let gl = d["glowColor"] as? String {
        let t = gl.trimmingCharacters(in: .whitespacesAndNewlines)
        glowColor = t.isEmpty ? "" : t
      }
      if let s = TimelineCut.num(d["scale"]), s.isFinite {
        scale = ((min(Self.scaleRange.upperBound, max(Self.scaleRange.lowerBound, s))) * 100).rounded() / 100
      }
      bold = d["bold"] as? Bool
      italic = d["italic"] as? Bool
      underline = d["underline"] as? Bool
      if let e = d["emoji"] as? String {
        let t = String(e.trimmingCharacters(in: .whitespacesAndNewlines).prefix(8))
        emoji = t.isEmpty ? nil : t
      }
    }

    public var json: [String: Any] {
      var d: [String: Any] = [:]
      if let fontFamily, !fontFamily.isEmpty { d["fontFamily"] = fontFamily }
      if let textColor, !textColor.isEmpty { d["textColor"] = textColor }
      if let outlineColor { d["outlineColor"] = outlineColor }
      if let backgroundColor { d["backgroundColor"] = backgroundColor }
      if let glowColor { d["glowColor"] = glowColor }
      if let scale, scale.isFinite {
        d["scale"] = ((min(Self.scaleRange.upperBound, max(Self.scaleRange.lowerBound, scale))) * 100).rounded() / 100
      }
      if let bold { d["bold"] = bold }
      if let italic { d["italic"] = italic }
      if let underline { d["underline"] = underline }
      if let emoji, !emoji.isEmpty { d["emoji"] = emoji }
      return d
    }

    fileprivate func resolvedTableEntry() -> [String: Any] {
      var st: [String: Any] = [
        "textColor": resolvedColor,
        "outlineColor": resolvedOutline,
        "scale": resolvedScale,
      ]
      if let fam = fontFamily, !fam.isEmpty {
        st["fontFamily"] = fam
        if let opt = CaptionHighlights.fontOption(for: fam) {
          st["fontFile"] = opt.file
          st["fontWeight"] = opt.weight
        }
      }
      if let backgroundColor, !backgroundColor.isEmpty { st["backgroundColor"] = backgroundColor }
      if let glowColor, !glowColor.isEmpty { st["glowColor"] = glowColor }
      if let bold { st["bold"] = bold }
      if let italic { st["italic"] = italic }
      if let underline { st["underline"] = underline }
      if let emoji, !emoji.isEmpty { st["emoji"] = emoji }
      return st
    }
  }

  /// Bundled offline font choices for highlighted words (all shipped in App/Resources/hyperframes and served via va://font/).
  public struct FontOption: Equatable, Sendable, Identifiable {
    public let family: String
    public let file: String
    public let weight: Int
    public let category: String
    public var id: String { family }
    public init(family: String, file: String, weight: Int = 400, category: String) {
      self.family = family; self.file = file; self.weight = weight; self.category = category
    }
  }

  public static let fonts: [FontOption] = [
    // Script & handwritten (first for quick highlight accent styling)
    FontOption(family: "Caveat", file: "Caveat.ttf", weight: 700, category: "Script"),
    FontOption(family: "Pacifico", file: "Pacifico-Regular.ttf", weight: 400, category: "Script"),
    FontOption(family: "Yellowtail", file: "Yellowtail-Regular.ttf", weight: 400, category: "Script"),
    FontOption(family: "Vujahday Script", file: "VujahdayScript-Regular.ttf", weight: 400, category: "Script"),
    FontOption(family: "Dancing Script", file: "DancingScript.woff2", weight: 700, category: "Script"),
    FontOption(family: "Sacramento", file: "Sacramento-400.woff2", weight: 400, category: "Script"),
    FontOption(family: "Satisfy", file: "Satisfy-400.woff2", weight: 400, category: "Script"),
    FontOption(family: "Great Vibes", file: "GreatVibes-400.woff2", weight: 400, category: "Script"),
    FontOption(family: "Gloria Hallelujah", file: "GloriaHallelujah.ttf", weight: 400, category: "Script"),
    FontOption(family: "Shantell Sans", file: "ShantellSans.ttf", weight: 600, category: "Script"),
    // Serif & display
    FontOption(family: "Playfair Display", file: "PlayfairDisplay.ttf", weight: 700, category: "Serif"),
    FontOption(family: "Instrument Serif", file: "InstrumentSerif-Italic.ttf", weight: 400, category: "Serif"),
    FontOption(family: "Anton", file: "Anton-Regular.ttf", weight: 400, category: "Display"),
    FontOption(family: "Bebas Neue", file: "BebasNeue-Regular.ttf", weight: 400, category: "Display"),
    FontOption(family: "Bangers", file: "Bangers.ttf", weight: 400, category: "Display"),
    FontOption(family: "Poppins", file: "Poppins-ExtraBold.ttf", weight: 800, category: "Sans"),
  ]

  public static func fontOption(for family: String?) -> FontOption? {
    guard let family = family?.trimmingCharacters(in: .whitespacesAndNewlines), !family.isEmpty else { return nil }
    return fonts.first { $0.family.caseInsensitiveCompare(family) == .orderedSame }
  }

  /// Highlighted word keys (`clip:source-start`, sorted and unique).
  public var words: [String]
  public var style: Style
  /// Optional per-word accent overrides (`clip:source-start` → Style merged on top of `style`).
  public var wordStyles: [String: Style]?

  public var isEmpty: Bool { words.isEmpty }

  public func style(for wordKey: String) -> Style {
    style.merged(with: wordStyles?[wordKey])
  }

  public init(words: [String] = [], style: Style = Style(), wordStyles: [String: Style]? = nil) {
    self.words = Array(Set(words.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })).sorted()
    self.style = style
    if let ws = wordStyles {
      let cleaned = ws.filter { !$0.key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !$0.value.isEmpty }
      self.wordStyles = cleaned.isEmpty ? nil : cleaned
    } else {
      self.wordStyles = nil
    }
  }

  enum CodingKeys: String, CodingKey { case words, style, wordStyles }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    let raw = (try? c.decodeIfPresent([String].self, forKey: .words)) ?? []
    words = Array(Set(raw.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })).sorted()
    style = (try? c.decodeIfPresent(Style.self, forKey: .style)) ?? Style()
    if let rawWS = try? c.decodeIfPresent([String: Style].self, forKey: .wordStyles) {
      let cleaned = rawWS.filter { !$0.key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !$0.value.isEmpty }
      wordStyles = cleaned.isEmpty ? nil : cleaned
    } else {
      wordStyles = nil
    }
  }

  /// From the edit's `captions.highlights`; nil when empty or unreadable.
  public init?(_ value: Any?) {
    guard let d = value as? [String: Any] else { return nil }
    let raw = (d["words"] as? [Any])?.compactMap { $0 as? String } ?? []
    let cleaned = Array(Set(raw.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })).sorted()
    let st = (d["style"] as? [String: Any]).map(Style.init) ?? Style()
    var ws: [String: Style] = [:]
    if let rawWS = d["wordStyles"] as? [String: Any] {
      for (k, v) in rawWS {
        let tk = k.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tk.isEmpty, let obj = v as? [String: Any] else { continue }
        let parsed = Style(obj)
        if !parsed.isEmpty { ws[tk] = parsed }
      }
    }
    guard !cleaned.isEmpty || !st.json.isEmpty || !ws.isEmpty else { return nil }
    self.words = cleaned
    self.style = st
    self.wordStyles = ws.isEmpty ? nil : ws
  }

  public var json: [String: Any] {
    var d: [String: Any] = ["words": words]
    let st = style.json
    if !st.isEmpty { d["style"] = st }
    if let ws = wordStyles, !ws.isEmpty {
      let mapped = ws.reduce(into: [String: Any]()) { acc, pair in
        let j = pair.value.json
        if !j.isEmpty { acc[pair.key] = j }
      }
      if !mapped.isEmpty { d["wordStyles"] = mapped }
    }
    return d
  }

  /// Parses `"clip:1.250"` into `(clip, sourceSeconds)`.
  private static func parseKey(_ key: String) -> (clip: String, src: Double)? {
    guard let colon = key.lastIndex(of: ":") else { return nil }
    let clip = String(key[..<colon]), rest = String(key[key.index(after: colon)...])
    // strip any copy suffix (e.g. "+1")
    let numPart = rest.split(separator: "+", maxSplits: 1).first.map(String.init) ?? rest
    guard let src = Double(numPart), src.isFinite else { return nil }
    return (clip, src)
  }

  /// Resolves highlighted word indices for each caption item in `motion` (`{ items: { id: [Int] }, style: {...}, wordStyles?: { id: { "idx": {...} } } }`),
  /// or nil when no caption item has any highlighted words.
  public func table(motion: [String: Any], lines: [TimelineCaption]? = nil) -> [String: Any]? {
    guard !words.isEmpty else { return nil }
    let set = Set(words)
    let parsed: [(key: String, clip: String, src: Double)] = words.compactMap { k in
      guard let p = Self.parseKey(k) else { return nil }
      return (k, p.clip, p.src)
    }
    let lineByKey = lines.map { Dictionary($0.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a }) }

    var itemsOut: [String: [Int]] = [:]
    var overridesOut: [String: [String: Any]] = [:]
    for item in (motion["items"] as? [[String: Any]]) ?? [] where item["type"] as? String == "caption" {
      guard let id = item["id"] as? String else { continue }
      let key = item["key"] as? String ?? (id.hasPrefix("cap:") ? String(id.dropFirst(4)) : id)
      let baseKey = TimelineCut.captionKey(key).base
      let fieldWords = ((item["fields"] as? [String: Any])?["words"] as? [[String: Any]]) ?? []
      guard !fieldWords.isEmpty else { continue }

      var indices: [Int] = []
      var itemOverrides: [String: Any] = [:]
      func record(_ j: Int, wordKey: String) {
        indices.append(j)
        if let ov = wordStyles?[wordKey], !ov.isEmpty {
          itemOverrides[String(j)] = style.merged(with: ov).resolvedTableEntry()
        }
      }
      if let line = lineByKey?[key] ?? lineByKey?[baseKey], line.words.count == fieldWords.count {
        for (j, w) in line.words.enumerated() where w.key.map(set.contains) == true {
          record(j, wordKey: w.key!)
        }
      } else {
        let clip = Self.parseKey(baseKey)?.clip
        for (j, fw) in fieldWords.enumerated() {
          if let wk = fw["key"] as? String, set.contains(wk) {
            record(j, wordKey: wk)
            continue
          }
          guard let src = TimelineCut.num(fw["src"]) else { continue }
          if let clip, let hit = parsed.first(where: { $0.clip == clip && abs($0.src - src) < 5e-4 }) {
            record(j, wordKey: hit.key)
          } else if clip == nil, let hit = parsed.first(where: { abs($0.src - src) < 5e-4 }) {
            record(j, wordKey: hit.key)
          }
        }
      }
      if !indices.isEmpty {
        itemsOut[id] = indices
        if !itemOverrides.isEmpty { overridesOut[id] = itemOverrides }
      }
    }
    guard !itemsOut.isEmpty else { return nil }

    var out: [String: Any] = ["items": itemsOut, "style": style.resolvedTableEntry()]
    if !overridesOut.isEmpty { out["wordStyles"] = overridesOut }
    return out
  }

  /// The highlighted caption item ids from a `table(...)` payload (for excluding from native painter).
  public static func itemIDs(_ table: [String: Any]?) -> Set<String> {
    guard let items = table?["items"] as? [String: Any] else { return [] }
    return Set(items.keys)
  }

  /// The table as the page script reads it (`window.__VA_CAPTION_HIGHLIGHTS__ = …`), nil without any.
  public static func script(_ table: [String: Any]?) -> String? {
    guard let table, !table.isEmpty,
          let d = try? JSONSerialization.data(withJSONObject: table, options: .sortedKeys) else { return nil }
    return "window.__VA_CAPTION_HIGHLIGHTS__ = " + String(decoding: d, as: UTF8.self).replacingOccurrences(of: "</", with: "<\\/") + ";"
  }
}

extension TimelineCut {
  /// Sets or clears per-word caption highlights.
  public mutating func setCaptionHighlights(_ highlights: CaptionHighlights?) {
    if let h = highlights, !h.isEmpty {
      captionEdits.highlights = h
    } else {
      captionEdits.highlights = nil
    }
  }

  /// Toggles highlight on a single word key, preserving any chosen highlight style.
  public mutating func toggleCaptionHighlight(_ wordKey: String) {
    let k = wordKey.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !k.isEmpty else { return }
    var h = captionEdits.highlights ?? CaptionHighlights()
    var set = Set(h.words)
    if set.contains(k) {
      set.remove(k)
      h.wordStyles?.removeValue(forKey: k)
      if h.wordStyles?.isEmpty == true { h.wordStyles = nil }
    } else {
      set.insert(k)
    }
    h.words = set.sorted()
    captionEdits.highlights = h.isEmpty ? nil : h
  }

  /// Sets or clears a per-word accent style override (automatically highlights `wordKey` when setting a non-empty style).
  public mutating func setCaptionWordHighlightStyle(_ wordKey: String, _ override: CaptionHighlights.Style?) {
    let k = wordKey.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !k.isEmpty else { return }
    var h = captionEdits.highlights ?? CaptionHighlights()
    if let ov = override, !ov.isEmpty {
      var set = Set(h.words)
      set.insert(k)
      h.words = set.sorted()
      var ws = h.wordStyles ?? [:]
      ws[k] = ov
      h.wordStyles = ws
    } else {
      h.wordStyles?.removeValue(forKey: k)
      if h.wordStyles?.isEmpty == true { h.wordStyles = nil }
    }
    captionEdits.highlights = h.isEmpty ? nil : h
  }

  /// Picks each caption line's keyword automatically via CaptionWordMarks.keyword and highlights it.
  @discardableResult public mutating func autoHighlightCaptions(_ lines: [TimelineCaption]) -> Int {
    var h = captionEdits.highlights ?? CaptionHighlights()
    var set = Set(h.words)
    let before = set.count
    for line in lines where Self.captionKey(line.key).copy == nil {
      guard let j = CaptionWordMarks.keyword(line.words.map(\.text)), let key = line.words[j].key else { continue }
      set.insert(key)
    }
    h.words = set.sorted()
    captionEdits.highlights = h.isEmpty ? nil : h
    return set.count - before
  }

  /// Removes all highlighted words while keeping captions intact.
  public mutating func clearCaptionHighlights() {
    captionEdits.highlights = nil
  }
}
