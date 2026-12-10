// Captions made from a script or a subtitle file: each line of the script is a caption, laid end to end from 0:00 on a
// lane of their own under the texts, and they run on past the main track's end when there are more of them than video,
// the video going on with them over the edit's background. Each is a text marked `caption` (TextItem.caption): drawn as
// any text is, in the editor and the saved video, so nothing new is drawn; small white words with an
// outline, low in the middle of the picture, where captions sit. Unlike the captions made from speech
// (TimelineCutCaptions.swift), these have no words said behind them, so they're kept as they're typed.
import Foundation

extension TimelineCut {
  /// The texts that are captions made from a script or a subtitle file, in the list's order.
  public var captionTexts: [Int] { texts.indices.filter { texts[$0].caption == true } }
  /// Where the last of them ends (0 with none).
  public var captionTextsEnd: Double { texts.reduce(0) { $1.caption == true ? max($0, $1.to) : $0 } }
  /// Where the last text ends, a caption or any other (0 with none): the video goes on to here.
  public var textsEnd: Double { texts.reduce(0) { max($0, $1.to) } }
  /// How long the video is without text `i` (where a caption can be slid to, as an overlay can: no stretch of nothing
  /// before it).
  func videoLength(withoutText i: Int) -> Double {
    let overlays = max(clipOverlays.reduce(duration) { max($0, $1.to) }, tracksEnd)
    return texts.indices.reduce(overlays) { $1 == i ? $0 : max($0, texts[$1].to) }
  }

  /// A script's captions: a caption for each line that has words, spaces tidied.
  public static func captionLines(_ script: String) -> [String] {
    script.split(whereSeparator: \.isNewline).map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }.filter { !$0.isEmpty }
  }

  public static let captionPiece = 42

  /// Whether Next asks "Split text automatically?": a script of one line (no line breaks) that Split would make more than
  /// one caption of.
  public static func asksToSplit(_ script: String) -> Bool {
    let lines = captionLines(script)
    return lines.count == 1 && captionLines(splitScript(script)).count > 1
  }

  /// Split: the script a caption a line, at the ends of its sentences, a sentence longer than `captionPiece` in pieces of
  /// about the same length (never splitting a word).
  public static func splitScript(_ script: String) -> String {
    var out: [String] = []
    for raw in captionLines(script) {
      // (a sentence end with no space after it, as Chinese and Japanese are written, ends a sentence too)
      let line = raw.replacingOccurrences(of: "。", with: "。 ").replacingOccurrences(of: "！", with: "！ ").replacingOccurrences(of: "？", with: "？ ")
      var sentence: [String] = []
      func close() {
        guard !sentence.isEmpty else { return }
        out += pieces(of: sentence)
        sentence = []
      }
      for word in line.split(separator: " ").map(String.init) {
        sentence.append(word)
        if let last = word.last, ".!?…。！？".contains(last) { close() }
      }
      close()
    }
    return out.joined(separator: "\n")
  }

  /// Words in as few pieces of at most `captionPiece` characters as they fit, the pieces about the same length.
  static func pieces(of words: [String]) -> [String] {
    // (a run with no spaces longer than a piece, as Chinese or Japanese is written: in pieces of characters)
    let words = words.flatMap { w in w.count <= captionPiece || !spaceless(w) ? [w] : stride(from: 0, to: w.count, by: captionPiece).map { i in
      String(w.dropFirst(i).prefix(captionPiece)) } }
    let text = words.joined(separator: " ")
    guard text.count > captionPiece else { return [text] }
    let count = Int((Double(text.count) / Double(captionPiece)).rounded(.up))
    let target = Double(text.count) / Double(count)
    var out: [String] = [], current: [String] = []
    for w in words {
      let next = (current + [w]).joined(separator: " ")
      if !current.isEmpty, (Double(next.count) > target + 4 || next.count > captionPiece), out.count < count - 1 || next.count > captionPiece {
        out.append(current.joined(separator: " "))
        current = [w]
      } else {
        current.append(w)
      }
    }
    if !current.isEmpty { out.append(current.joined(separator: " ")) }
    return out
  }

  /// How long a caption shows with no voice reading it (Voiceover off): its reading time (0.04 s a character, never
  /// under 1 s: `readingTime`, as a pasted script's texts).
  public static func captionReadingLength(_ line: String) -> Double { readingTime(line) }

  /// The captions' times from 0: with a voice (`length` its sound's, `words` when it said when each word is), a caption
  /// for each line while it's said, as Text to audio's are timed; without, each line for its reading time, end to end.
  public static func captionTimes(_ lines: [String], words: [Word]?, length: Double?) -> [ScriptLine] {
    if let length, length > 0 {
      return scriptLines(lines.joined(separator: "\n"), words: words, length: length, maxWords: .max)
    }
    var at = 0.0
    return lines.map { line in
      defer { at = round(at + captionReadingLength(line)) }
      return ScriptLine(text: line, from: at, to: round(at + captionReadingLength(line)))
    }
  }

  /// Whether a run of letters is written without spaces (Chinese, Japanese, Korean): it's split by its characters.
  static func spaceless(_ w: String) -> Bool {
    w.unicodeScalars.contains { $0.properties.isIdeographic || (0x3040...0x30FF).contains($0.value) || (0xAC00...0xD7AF).contains($0.value) }
  }

  /// The longest line of a caption on screen, in characters: a longer caption is shown on more lines.
  public static let captionLineWidth = 28

  /// A caption's words as the lines it's shown on (at most `captionLineWidth` characters each, a longer word on its own).
  public static func captionShownLines(_ text: String) -> [String] {
    var out: [String] = [], current = ""
    // (a run with no spaces longer than a line, as Chinese or Japanese is written, on lines of half as many characters:
    // their letters are about twice as wide)
    let half = captionLineWidth / 2
    for w in text.split(whereSeparator: \.isWhitespace).map(String.init) {
      if w.count > half, spaceless(w) {
        if !current.isEmpty { out.append(current); current = "" }
        out += stride(from: 0, to: w.count, by: half).map { String(w.dropFirst($0).prefix(half)) }
        continue
      }
      if current.isEmpty { current = w } else if current.count + 1 + w.count <= captionLineWidth { current += " " + w } else { out.append(current); current = w }
    }
    if !current.isEmpty { out.append(current) }
    return out
  }

  /// Add captions (or a subtitle file brought in): these captions from `from` (their times from 0), as captions sit
  /// (`size` px, the last line's top `bottom` px down the frame, white with an outline, no In or Out); any made this way
  /// before are taken off first, and nothing is cut at the main track's end. One is never shorter than the shortest, nor
  /// runs into the next. The new captions' indices (none for no words).
  @discardableResult
  /// The voice-over the old ones were read in goes with them; `voiceover` is the new ones'.
  public mutating func addCaptions(_ lines: [ScriptLine], at from: Double = 0, size: Double, bottom: Double, voiceover: String? = nil) -> [Int] {
    let old = Set(captionTexts)
    let voices = Set(old.compactMap { texts[$0].voiceover }).subtracting([voiceover].compactMap { $0 })
    if !voices.isEmpty { tracks.removeAll { voices.contains($0.clip) } }
    if !old.isEmpty { texts = texts.enumerated().filter { !old.contains($0.offset) }.map(\.element) }
    var made: [Int] = []
    let kept = lines.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    for (i, l) in kept.enumerated() {
      let shown = Self.captionShownLines(l.text)
      guard !shown.isEmpty else { continue }
      let start = Self.round(max(0, from + l.from))
      let next = i + 1 < kept.count ? Self.round(max(0, from + kept[i + 1].from)) : .infinity
      let end = Self.round(max(start + Self.shortest, min(max(from + l.to, start + Self.shortest), max(next, start + Self.shortest))))
      var t = TextItem(lines: shown, size: size, top: Self.round(bottom - Double(shown.count - 1) * size * 1.32), from: start, to: end)
      t.style = Graphics.TextStyle.outline.rawValue
      t.enter = .off; t.exit = .off
      t.caption = true
      t.voiceover = voiceover
      texts.append(t)
      made.append(texts.count - 1)
    }
    settleLayers()
    return made
  }

  /// Appends one standalone timed caption text block without clearing existing captions
  /// (used when splitting or adding a caption cue in the desktop Captions batch editor).
  @discardableResult
  public mutating func appendScriptCaption(
    text: String,
    from: Double,
    to: Double,
    size: Double,
    bottom: Double,
    font: String? = nil,
    color: String? = nil,
    style: String? = nil,
    align: String? = nil,
    edge: String? = nil,
    look: Cover.Look? = nil,
    enter: EditDocument.TextMotion? = nil,
    exit: EditDocument.TextMotion? = nil,
    loop: EditDocument.TextMotion? = nil,
    x: Double? = nil
  ) -> Int? {
    let shown = Self.captionShownLines(text)
    guard !shown.isEmpty else { return nil }
    let start = Self.round(max(0, from))
    let end = Self.round(max(start + Self.shortest, to))
    var t = TextItem(lines: shown, size: size, top: Self.round(bottom - Double(shown.count - 1) * size * 1.32), from: start, to: end)
    t.font = font
    t.color = color
    t.style = style ?? Graphics.TextStyle.outline.rawValue
    t.align = align
    t.edge = edge
    // (a box behind the words is a look, which takes over from the style, colour and edge)
    if let look { t.look = look; t.style = nil; t.color = nil; t.edge = nil }
    t.enter = enter ?? .off
    t.exit = exit ?? .off
    t.loop = loop
    t.x = x
    t.caption = true
    texts.append(t)
    settleLayers()
    return texts.count - 1
  }

  /// A caption colour as the caption runtime writes one (#rgb, #rrggbb, #rrggbbaa, rgb(), rgba() or "transparent") as
  /// "#rrggbb" and how solid it is (0–1); nil for anything else (a gradient).
  public static func captionColor(_ css: String?) -> (hex: String, alpha: Double)? {
    guard let css else { return nil }
    let s = css.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if s == "transparent" { return ("#000000", 0) }
    if s.hasPrefix("#") {
      var d = String(s.dropFirst())
      guard d.allSatisfy(\.isHexDigit) else { return nil }
      if d.count == 3 || d.count == 4 { d = String(d.flatMap { [$0, $0] }) }
      guard d.count == 6 || d.count == 8, let v = UInt64(d, radix: 16) else { return nil }
      let rgb = UInt32(truncatingIfNeeded: d.count == 8 ? v >> 8 : v)
      let alpha = d.count == 8 ? Double(v & 0xFF) / 255 : 1.0
      return (String(format: "#%06x", rgb), alpha)
    }
    guard s.hasPrefix("rgb"), let lp = s.firstIndex(of: "("), let rp = s.lastIndex(of: ")"), lp < rp else { return nil }
    let inner = s[s.index(after: lp)..<rp]
    let parts = inner.split(whereSeparator: { $0 == "," || $0 == "/" || $0 == " " }).map(String.init)
    guard parts.count == 3 || parts.count == 4 else { return nil }
    func number(_ p: String) -> Double? {
      let v = p.hasSuffix("%") ? Double(String(p.dropLast())) : Double(p)
      return v.flatMap { $0.isFinite ? $0 : nil }
    }
    func channel(_ p: String) -> Int? {
      guard let v = number(p) else { return nil }
      return Int(min(255, max(0, p.hasSuffix("%") ? v * 2.55 : v)).rounded())
    }
    guard let r = channel(parts[0]), let g = channel(parts[1]), let b = channel(parts[2]) else { return nil }
    var alpha = 1.0
    if parts.count == 4 {
      guard let a = number(parts[3]) else { return nil }
      alpha = min(1, max(0, parts[3].hasSuffix("%") ? a / 100 : a))
    }
    return (String(format: "#%02x%02x%02x", r, g, b), alpha)
  }

  /// How a text is drawn to look like a speech caption (a caption cut in two becomes two of these): with a box behind
  /// its words (`box` a colour that shows) a look with that box, the words in `text`'s colour and an outline when one is
  /// given; without, the outline style in the words' colour and the outline's.
  public static func scriptCaptionStyle(text: String?, box: String?, outline: String?) -> (style: String, color: String?, edge: String?, look: Cover.Look?) {
    let textHex = captionColor(text)?.hex
    let edgeHex = captionColor(outline).flatMap { $0.alpha >= 0.05 ? $0.hex : nil }
    let outlined = Graphics.TextStyle.outline.rawValue
    guard let b = captionColor(box), b.alpha >= 0.05 else { return (outlined, textHex, edgeHex, nil) }
    // (a see-through box keeps how see-through it is: "#rrggbbaa")
    let solid = b.alpha >= 0.995
    let boxColor = solid ? b.hex : b.hex + String(format: "%02x", Int((b.alpha * 255).rounded()))
    var look = Cover.Look(fill: textHex ?? "#ffffff", box: boxColor, boxRadius: 0.12, boxPad: [0.34, 0.08])
    if let edgeHex { look.outline = 0.09; look.outlineColor = edgeHex }
    return (outlined, textHex, edgeHex, look)
  }

  /// A caption's In, Out or Loop as a text's: one that moves the whole caption is the text's own; Typing is the text's
  /// Type on; anything a text can't do (Single Line, none) is nil.
  public static func scriptCaptionMotion(_ m: EditDocument.TextMotion?, loop: Bool) -> EditDocument.TextMotion? {
    guard let m else { return nil }
    if loop { return CaptionAnimations.wholeLoops.contains(m.kind) ? m : nil }
    if CaptionAnimations.isTyping(m.kind) { return EditDocument.TextMotion(kind: "type", dur: m.dur) }
    return CaptionAnimations.wholeMoves.contains(m.kind) ? m : nil
  }

  /// Every typed, split or imported caption's In, Out or Loop, as a change to every caption gives the spoken ones (the
  /// desktop's Apply to all captions): `.some(nil)` takes one off, nil leaves it as it is. One a text can't do (Single
  /// Line) takes it off.
  public mutating func setScriptCaptionMotion(enter: EditDocument.TextMotion?? = nil, exit: EditDocument.TextMotion?? = nil,
                                              loop: EditDocument.TextMotion?? = nil) {
    for i in captionTexts {
      if let enter { texts[i].enter = Self.scriptCaptionMotion(enter, loop: false) ?? .off }
      if let exit { texts[i].exit = Self.scriptCaptionMotion(exit, loop: false) ?? .off }
      if let loop { texts[i].loop = Self.scriptCaptionMotion(loop, loop: true) }
    }
  }

  /// Every typed, split or imported caption's size (px of the edit's frame, its middle staying where it is), its words'
  /// colour and its font (the desktop's Apply to all captions). A boxed cue's words are its look's fill; a label's colour
  /// is its box's, so it's left; a font the texts can't be drawn in leaves the cue's font as it is.
  public mutating func setScriptCaptionLook(size: Double? = nil, textColor: String? = nil, font: String? = nil) {
    let hex = Self.captionColor(textColor)?.hex
    for i in captionTexts {
      if let size {
        let old = texts[i].size
        setTextSize(i, size)
        let grown = texts[i].size - old
        texts[i].top = Self.round(texts[i].top - grown * 1.32 * Double(texts[i].lines.count) / 2)
      }
      if let hex {
        let style = Graphics.TextStyle(rawValue: texts[i].style ?? "") ?? .label
        if texts[i].look != nil { texts[i].look?.fill = hex } else if style != .label { texts[i].color = hex }
      }
      if let font, Graphics.hasTextFont(font) { texts[i].font = font }
    }
  }

  /// Splits an existing script caption (`texts[index]`) at timeline time `mid` into two consecutive captions,
  /// preserving font/style/color/size/position and returning the index of the newly appended second caption.
  @discardableResult
  public mutating func splitScriptCaption(_ index: Int, first: String, second: String, at mid: Double) -> Int? {
    guard texts.indices.contains(index), texts[index].caption == true else { return nil }
    let firstLines = Self.captionShownLines(first)
    let secondLines = Self.captionShownLines(second)
    guard !firstLines.isEmpty, !secondLines.isEmpty else { return nil }
    let orig = texts[index]
    let splitAt = Self.round(min(max(orig.from + Self.shortest, mid), max(orig.from + Self.shortest, orig.to - Self.shortest)))
    let endAt = Self.round(max(splitAt + Self.shortest, orig.to))
    texts[index].lines = firstLines
    texts[index].to = splitAt
    var next = orig
    next.lines = secondLines
    next.from = splitAt
    next.to = endAt
    texts.append(next)
    settleLayers()
    return texts.count - 1
  }

  /// Updates a script caption's text in place (returning false if unchanged or invalid).
  @discardableResult
  public mutating func setScriptCaptionText(_ index: Int, _ text: String) -> Bool {
    guard texts.indices.contains(index), texts[index].caption == true else { return false }
    let shown = Self.captionShownLines(text)
    guard !shown.isEmpty, texts[index].lines != shown else { return false }
    texts[index].lines = shown
    return true
  }
}
