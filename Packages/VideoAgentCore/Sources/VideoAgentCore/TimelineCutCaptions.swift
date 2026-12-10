// The captions lane of the timeline editor: the edit's word captions as they're made from the speech, each line a
// block. What the person changes by hand is kept through every remake of them: a word's text in `captions.wordCorrections` (by the word's clip and source start, so it stays with the word
// however the lines regroup; "" leaves the word out), and a line's own timing, place, style or deletion in
// `captions.overrides` (by the line's key, its first word's clip and source start). Changing the style of every line
// is `captions.style`, and its look (font, colours, size) `captions.appearance` and `captions.size`; a line's own
// look is in its override.
import Foundation

/// A caption line as made for the cut now (the lane's block): its key, when it shows, its words and its style.
public struct TimelineCaption: Equatable, Sendable {
  public struct Word: Equatable, Sendable {
    /// As shown (spelling fixes applied), as said, and its spelling key (nil when it can't be told).
    public var text: String
    public var raw: String
    public var key: String?
    /// When it's said on the timeline (seconds), nil when not told.
    public var start: Double?
    public init(text: String, raw: String, key: String?, start: Double? = nil) { self.text = text; self.raw = raw; self.key = key; self.start = start }
  }
  public var key: String
  public var start: Double
  public var end: Double
  public var words: [Word]
  /// The style it's drawn in (its own, or every caption's), its font size (px of the edit's frame) and its look (the
  /// runtime's appearance: fontFamily, fontWeight, textColor, activeColor…), as drawn.
  public var style: String?
  public var size: Double?
  var appearanceJSON = ""
  public var appearance: [String: Any] { CaptionEdits.object(appearanceJSON) ?? [:] }
  /// Where it sits in the frame (px of the edit's frame): x, y, w, h.
  public var box: EditDocument.Rect?
  /// The height the runtime gave it (px of the edit's frame: captions.top's middle of a line), which its box's middle
  /// is off by a little in a look that wobbles its lines; nil when not told (its box's middle stands for it).
  public var top: Double?
  /// The word the runtime picks out as its keyword (drawn in another colour by styles with keywords on), nil for none.
  public var keyword: Int?
  public var text: String { words.map(\.text).joined(separator: " ") }
  /// Each word's id in a list of its words (Remove filler words' chips): its key, with `#2`, `#3`… for the same footage
  /// again in the line (footage shown twice), or its place when it has no key.
  public var wordIDs: [String] {
    var seen: [String: Int] = [:]
    return words.enumerated().map { j, w in
      guard let k = w.key else { return "#\(j)" }
      let n = seen[k, default: 0] + 1
      seen[k] = n
      return n == 1 ? k : "\(k)#\(n)"
    }
  }
  public var length: Double { end - start }

  public init(key: String, start: Double, end: Double, words: [Word], style: String? = nil, box: EditDocument.Rect? = nil) {
    self.key = key; self.start = start; self.end = end; self.words = words; self.style = style; self.box = box
  }

  /// From the runtime's line ({key, start, duration, style, box, words: [{w, raw, key, at}]}).
  public init?(_ d: [String: Any]) {
    guard let key = d["key"] as? String, let start = TimelineCut.num(d["start"]), let dur = TimelineCut.num(d["duration"]) else { return nil }
    let words = ((d["words"] as? [[String: Any]]) ?? []).compactMap { w -> Word? in
      guard let text = w["w"] as? String else { return nil }
      return Word(text: text, raw: w["raw"] as? String ?? text, key: w["key"] as? String, start: TimelineCut.num(w["at"]))
    }
    let box = (d["box"] as? [String: Any]).flatMap { b -> EditDocument.Rect? in
      guard let x = TimelineCut.num(b["x"]), let y = TimelineCut.num(b["y"]), let w = TimelineCut.num(b["w"]), let h = TimelineCut.num(b["h"]) else { return nil }
      return EditDocument.Rect(x: x, y: y, w: w, h: h)
    }
    self.init(key: key, start: start, end: start + dur, words: words, style: d["style"] as? String, box: box)
    size = TimelineCut.num(d["size"])
    top = TimelineCut.num(d["top"])
    appearanceJSON = CaptionEdits.json(d["appearance"]) ?? ""
    if let k = TimelineCut.num(d["keyword"]), k >= 0, Int(k) < words.count { keyword = Int(k) }
  }
}

/// What captions are made from: the video clips' own speech, the voice-over's, or both (a voice-over winning where it
/// plays).
public enum CaptionSource: String, Equatable, Sendable, CaseIterable {
  case all, video, voiceover
}

/// The person's changes to the captions, as the edit keeps them (`captions`).
public struct CaptionEdits: Equatable, Sendable {
  /// A line's own changes (captions.overrides[key]): its window moved (seconds on its start and end), deleted, its
  /// own style, place, size (px of the edit's frame) and look (its whole appearance, as JSON), and its copies
  /// (Duplicate: each the line's words again on a window of its own, `key+n` on the lane); anything else it had comes
  /// along as it was.
  public struct Override: Equatable, Sendable {
    public var dStart = 0.0
    public var dEnd = 0.0
    public var hidden = false
    public var style: String?
    public var box: EditDocument.Rect?
    public var size: Double?
    var appearance: String?
    /// Per-caption In, Out and Loop overrides (when Apply to all captions is off); `{kind: "none"}` turns off a global motion.
    public var enter: EditDocument.TextMotion?
    public var exit: EditDocument.TextMotion?
    public var loop: EditDocument.TextMotion?
    /// Per-caption rotation (degrees clockwise), opacity (0…1), and transform/opacity keyframes (`t` seconds into line).
    public var rotation: Double?
    public var opacity: Double?
    public var keyframes: [EditDocument.Keyframe] = []
    var copies: [Override] = []
    /// Its other fields as JSON, as they came.
    var rest: String = ""
    public var isEmpty: Bool {
      dStart == 0 && dEnd == 0 && !hidden && style == nil && box == nil && size == nil && appearance == nil
        && enter == nil && exit == nil && loop == nil && rotation == nil && opacity == nil && keyframes.isEmpty
        && copies.isEmpty && rest.isEmpty
    }
    public init() {}

    init(_ value: [String: Any]) {
      var o = value
      dStart = TimelineCut.num(o.removeValue(forKey: "dStart")) ?? 0
      dEnd = TimelineCut.num(o.removeValue(forKey: "dEnd")) ?? 0
      hidden = o.removeValue(forKey: "hidden") as? Bool == true
      style = o.removeValue(forKey: "style") as? String
      size = TimelineCut.num(o.removeValue(forKey: "size"))
      let look = o.removeValue(forKey: "appearance") as? [String: Any]
      appearance = look?.isEmpty == true ? "{}" : CaptionEdits.json(look)    // an empty look kept as one (a preset's)
      enter = CaptionEdits.motion(o.removeValue(forKey: "enter"))
      exit = CaptionEdits.motion(o.removeValue(forKey: "exit"))
      loop = CaptionEdits.motion(o.removeValue(forKey: "loop"))
      rotation = TimelineCut.num(o.removeValue(forKey: "rotation"))
      opacity = TimelineCut.num(o.removeValue(forKey: "opacity"))
      keyframes = CaptionEdits.parseKeyframes(o.removeValue(forKey: "keyframes"))
      copies = ((o.removeValue(forKey: "copies") as? [Any]) ?? []).compactMap { ($0 as? [String: Any]).map(Override.init) }
      if let b = o["box"] as? [String: Any], let x = TimelineCut.num(b["x"]), let y = TimelineCut.num(b["y"]),
         let w = TimelineCut.num(b["w"]), let h = TimelineCut.num(b["h"]) {
        box = EditDocument.Rect(x: x, y: y, w: w, h: h)
        o["box"] = nil
      }
      if !o.isEmpty, let d = try? JSONSerialization.data(withJSONObject: o, options: .sortedKeys) { rest = String(decoding: d, as: UTF8.self) }
    }

    static func r2(_ v: Double) -> Double { (v * 100).rounded() / 100 }
    var json: [String: Any] {
      var d = (rest.isEmpty ? nil : (try? JSONSerialization.jsonObject(with: Data(rest.utf8))) as? [String: Any]) ?? [:]
      if dStart != 0 { d["dStart"] = TimelineCut.round(dStart) }
      if dEnd != 0 { d["dEnd"] = TimelineCut.round(dEnd) }
      if hidden { d["hidden"] = true }
      if let s = style { d["style"] = s }
      // (a place in whole pixels, as it's dragged; a size to a hundredth, so a change of shape and back gives it back)
      if let b = box { d["box"] = ["x": b.x.rounded(), "y": b.y.rounded(), "w": b.w.rounded(), "h": b.h.rounded()] }
      if let z = size { d["size"] = Self.r2(z) }
      if let a = CaptionEdits.object(appearance) { d["appearance"] = a }
      if let m = enter { d["enter"] = CaptionEdits.json(m) }
      if let m = exit { d["exit"] = CaptionEdits.json(m) }
      if let m = loop { d["loop"] = CaptionEdits.json(m) }
      if let r = rotation { d["rotation"] = Self.r2(r) }
      if let op = opacity { d["opacity"] = Self.r2(op) }
      if !keyframes.isEmpty { d["keyframes"] = CaptionEdits.keyframesJSON(keyframes) }
      if !copies.isEmpty { d["copies"] = copies.map(\.json) }
      return d
    }

    var lineMotion: EditDocument.CaptionMotions.LineMotion {
      let c = copies.map(\.lineMotion)
      return EditDocument.CaptionMotions.LineMotion(
        enter: enter, exit: exit, loop: loop,
        rotation: rotation, opacity: opacity, keyframes: keyframes.isEmpty ? nil : keyframes,
        copies: c.allSatisfy(\.isEmpty) ? nil : c
      )
    }
  }
  /// Word fixes by spelling key (`clip:source-start`, three decimals); "" leaves the word out.
  public var corrections: [String: String] = [:]
  public var overrides: [String: Override] = [:]
  /// Every caption's style (captions.style); nil when the edit has no captions. Their size (px of a 1080-wide frame)
  /// and look (captions.appearance, as JSON), nil for the style's own.
  public var style: String?
  public var size: Double?
  var appearance: String?
  /// Every caption's In, Out and Loop (captions.enter, exit, loop: CaptionAnimations), nil for none.
  public var enter: EditDocument.TextMotion?
  public var exit: EditDocument.TextMotion?
  public var loop: EditDocument.TextMotion?
  /// Every caption's resting rotation (degrees clockwise) and opacity (0…1), nil for 0° / 100%.
  public var rotation: Double?
  public var opacity: Double?
  /// Where every caption sits (captions.top: the middle of a line, px of the edit's frame from its top), nil for the
  /// style's own height, clear of faces and graphics. Set by dragging a caption on the preview; across, it's the look's
  /// `x` (a share of the width, 0.1 to 0.9).
  public var top: Double?
  /// What the captions are made from (captions.source, Auto captions' Generate from); `.all` is left out of the edit,
  /// so an edit made before the setting captions as it always did.
  public var source: CaptionSource = .all
  /// Bilingual captions' translated second lines (captions.translation: CaptionTranslation), nil for none.
  public var translation: CaptionTranslation?
  /// Per-word caption highlights (captions.highlights: CaptionHighlights), nil for none.
  public var highlights: CaptionHighlights?
  public var layer: Int?
  /// Whether the edit has captions on.
  public var on: Bool { style != nil }
  /// Per-caption animation, transform, and keyframe overrides extracted from `overrides`, keyed by base caption key.
  public var lineMotionOverrides: [String: EditDocument.CaptionMotions.LineMotion] {
    var out: [String: EditDocument.CaptionMotions.LineMotion] = [:]
    for (k, o) in overrides {
      let m = o.lineMotion
      if !m.isEmpty { out[k] = m }
    }
    return out
  }
  /// Snapshot of all global and per-caption animations, transforms, and keyframes, for preview change detection.
  public struct MotionState: Equatable, Sendable {
    public var enter: EditDocument.TextMotion?, exit: EditDocument.TextMotion?, loop: EditDocument.TextMotion?
    public var rotation: Double?, opacity: Double?
    public var overrides: [String: EditDocument.CaptionMotions.LineMotion]
    public init(enter: EditDocument.TextMotion? = nil, exit: EditDocument.TextMotion? = nil, loop: EditDocument.TextMotion? = nil,
                rotation: Double? = nil, opacity: Double? = nil,
                overrides: [String: EditDocument.CaptionMotions.LineMotion] = [:]) {
      self.enter = enter; self.exit = exit; self.loop = loop
      self.rotation = rotation; self.opacity = opacity; self.overrides = overrides
    }
  }
  public var motionState: MotionState {
    MotionState(enter: enter, exit: exit, loop: loop, rotation: rotation, opacity: opacity, overrides: lineMotionOverrides)
  }
  /// Whether any caption uses an In, Out or Loop animation, rotation, opacity, or keyframes.
  public var hasAnyMotion: Bool {
    enter != nil || exit != nil || loop != nil
      || (rotation.map { abs($0) >= 0.05 } ?? false)
      || (opacity.map { $0 < 0.995 } ?? false)
      || !lineMotionOverrides.isEmpty
  }
  /// Whether any caption comes in as Single Line (globally or via a per-caption override).
  public var hasSingleLine: Bool {
    enter?.kind == CaptionAnimations.singleLine || lineMotionOverrides.values.contains { $0.hasSingleLine }
  }
  /// The effective In, Out and Loop for caption `key` (or global when `key` is nil).
  public func effectiveMotion(for key: String?) -> (enter: EditDocument.TextMotion?, exit: EditDocument.TextMotion?, loop: EditDocument.TextMotion?) {
    guard let key else { return (enter, exit, loop) }
    return CaptionAnimations.resolved(key: key, enter: enter, exit: exit, loop: loop, overrides: lineMotionOverrides)
  }
  /// The effective resting rotation, opacity, and keyframes for caption `key` (or global when `key` is nil).
  public func effectiveTransform(for key: String?) -> (rotation: Double, opacity: Double, keyframes: [EditDocument.Keyframe]) {
    guard let key else {
      let rot = (rotation ?? 0).isFinite ? min(Keyframes.turns, max(-Keyframes.turns, rotation ?? 0)) : 0
      let op = (opacity ?? 1).isFinite ? min(1, max(0, opacity ?? 1)) : 1
      return (abs(rot) < 1e-4 ? 0 : rot, op >= 0.9995 ? 1 : op, [])
    }
    return CaptionAnimations.resolvedTransform(key: key, rotation: rotation, opacity: opacity, overrides: lineMotionOverrides)
  }
  /// The keyframes kept on caption `key` (or its duplicate copy `base+N`).
  public func keyframes(for key: String) -> [EditDocument.Keyframe] {
    let (base, copy) = TimelineCut.captionKey(key)
    guard let o = overrides[base] else { return [] }
    if let copy { return o.copies.indices.contains(copy) ? o.copies[copy].keyframes : [] }
    return o.keyframes
  }
  public init() {}

  init(_ captions: [String: Any]?) {
    guard let c = captions else { return }
    if c["off"] as? Bool != true, (c["style"] as? String) != "none" { style = c["style"] as? String ?? "hype" }
    corrections = ((c["wordCorrections"] as? [String: Any]) ?? [:]).compactMapValues { $0 as? String }
    size = TimelineCut.num(c["size"])
    top = TimelineCut.num(c["top"])
    appearance = Self.json(c["appearance"])
    source = (c["source"] as? String).flatMap(CaptionSource.init(rawValue:)) ?? .all
    translation = CaptionTranslation(c["translation"])
    highlights = CaptionHighlights(c["highlights"])
    if style != nil {
      layer = TimelineCut.num(c["layer"]).flatMap { $0.isFinite && $0 == $0.rounded() && abs($0) < 1e9 ? Int($0) : nil }
    }
    enter = Self.motion(c["enter"]); exit = Self.motion(c["exit"]); loop = Self.motion(c["loop"])
    rotation = TimelineCut.num(c["rotation"]); opacity = TimelineCut.num(c["opacity"])
    for (key, value) in (c["overrides"] as? [String: Any]) ?? [:] {
      if let o = value as? [String: Any] { overrides[key] = Override(o) }
    }
  }

  /// The captions in the edit's new shape (TimelineCut.setShape), on the timeline texts' rule: the same size against
  /// the frame's shorter side, a line moved by hand at the same share of the frame. The captions' own size is px of a
  /// 1080-wide frame, which the motion runtime scales by the frame's width, so one that was set is set to what keeps the
  /// size it was drawn at; none set stays none, and the edit's `format.textScale` "short" (written with the shape) has the
  /// style's own size drawn against the shorter side too (TimelineCut.captionsForDrawing), whenever captions are on or
  /// restyled. A line's own size and box are px of the frame. Nothing is rounded to whole pixels, so a round trip is exact.
  /// (`short`: what sizes follow. By the Ratio panel's rule it's the width's own change, `sx`: the captions' size, a
  /// share of the width already, is left exactly as it is, and with none set the runtime draws the style's by the width.)
  mutating func reshape(sx: Double, sy: Double, short: Double) {
    if short != sx { size = size.map { $0 * short / sx } }
    // (a shape and back is no change: a value a hair off a thousandth, from the sums, is that thousandth)
    top = top.map { v in let r = v * sy, t = (r * 1000).rounded() / 1000; return abs(r - t) < 1e-7 ? t : r }
    func moved(_ o: Override) -> Override {
      var o = o
      o.size = o.size.map { $0 * short }
      if let b = o.box {
        let w = b.w * short, h = b.h * short, cx = (b.x + b.w / 2) * sx, cy = (b.y + b.h / 2) * sy
        o.box = EditDocument.Rect(x: cx - w / 2, y: cy - h / 2, w: w, h: h)
        // (by the Ratio panel's rule a shape and back is no change to save: a value a hair off a thousandth, from the
        // sums above, is that thousandth)
        if short == sx, let r = o.box {
          func near(_ v: Double) -> Double { let t = (v * 1000).rounded() / 1000; return abs(v - t) < 1e-7 ? t : v }
          o.box = EditDocument.Rect(x: near(r.x), y: near(r.y), w: near(r.w), h: near(r.h))
          o.size = o.size.map(near)
        }
      }
      if !o.keyframes.isEmpty {
        o.keyframes = o.keyframes.map { k in
          var k = k
          k.x = k.x.map { $0 * sx }
          k.y = k.y.map { $0 * sy }
          return Keyframes.rounded(k)
        }
      }
      o.copies = o.copies.map(moved)
      return o
    }
    overrides = overrides.mapValues(moved)
  }

  /// Written onto the edit's `captions` (everything else in it kept).
  func write(_ captions: [String: Any]?) -> [String: Any] {
    var c = captions ?? [:]
    if let style {
      c["style"] = style; c["off"] = nil
    }
    c["size"] = size.map(Override.r2)
    // (in whole pixels; one that's the same as it came stays as it came)
    if let t = top?.rounded() { if TimelineCut.num(c["top"]) != t { c["top"] = t } } else { c["top"] = nil }
    c["appearance"] = Self.object(appearance)
    c["wordCorrections"] = corrections.isEmpty ? nil : corrections
    c["source"] = source == .all ? nil : source.rawValue
    c["translation"] = translation?.json
    c["highlights"] = highlights?.isEmpty == false ? highlights?.json : nil
    c["layer"] = on ? layer : nil
    c["enter"] = enter.map(Self.json); c["exit"] = exit.map(Self.json); c["loop"] = loop.map(Self.json)
    c["rotation"] = rotation.map(Override.r2)
    c["opacity"] = opacity.map(Override.r2)
    let o = overrides.filter { !$0.value.isEmpty }.mapValues(\.json)
    c["overrides"] = o.isEmpty ? nil : o
    return c
  }

  /// An In, Out or Loop as the edit keeps it ({kind, dur} or {kind, speed}), nil when it isn't one.
  static func motion(_ v: Any?) -> EditDocument.TextMotion? {
    guard let d = v as? [String: Any], let kind = d["kind"] as? String, !kind.isEmpty else { return nil }
    return EditDocument.TextMotion(kind: kind, dur: TimelineCut.num(d["dur"]), speed: TimelineCut.num(d["speed"]))
  }
  static func json(_ m: EditDocument.TextMotion) -> [String: Any] {
    var d: [String: Any] = ["kind": m.kind]
    d["dur"] = m.dur.map(TimelineCut.round); d["speed"] = m.speed.map(TimelineCut.round)
    return d
  }
  static func parseKeyframes(_ v: Any?) -> [EditDocument.Keyframe] {
    guard let arr = v as? [Any], !arr.isEmpty,
          let data = try? JSONSerialization.data(withJSONObject: arr),
          let list = try? JSONDecoder().decode([EditDocument.Keyframe].self, from: data) else { return [] }
    return Keyframes.tidy(list)
  }
  static func keyframesJSON(_ list: [EditDocument.Keyframe]) -> [[String: Any]] {
    guard !list.isEmpty,
          let data = try? JSONEncoder().encode(list),
          let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
    return arr
  }

  /// A JSON object as text (keys sorted, so the same look compares equal), nil when it isn't one.
  static func json(_ v: Any?) -> String? {
    guard let o = v as? [String: Any], !o.isEmpty, let d = try? JSONSerialization.data(withJSONObject: o, options: .sortedKeys) else { return nil }
    return String(decoding: d, as: UTF8.self)
  }
  static func object(_ s: String?) -> [String: Any]? {
    guard let s, !s.isEmpty else { return nil }
    return (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any]
  }
}

extension TimelineCut {
  /// The words a caption should show after its text was changed to `typed`: each of its words keeps, changes or loses
  /// its text (a word typed in between joins the word before it), as `wordCorrections` (a word back to what was said
  /// loses its fix). Empty text deletes the line. A word whose key isn't known keeps its text.
  public mutating func setCaptionText(_ line: TimelineCaption, _ typed: String) {
    let new = typed.split(whereSeparator: \.isWhitespace).map(String.init)
    guard !new.isEmpty else { hideCaption(line.key); return }
    let old = line.words.map(\.text)
    for (i, tokens) in Self.align(old, new).enumerated() where line.words[i].key != nil {
      let w = line.words[i], key = w.key!
      let text = String(tokens.joined(separator: " ").prefix(120))
      captionEdits.corrections[key] = text == w.raw ? nil : text
    }
  }

  /// Each old word's new words: a word-by-word alignment (fewest changes, a word respelt counting less than another
  /// word); words typed in between go with the word before them (the first word's, at the start).
  static func align(_ old: [String], _ new: [String]) -> [[String]] {
    let n = old.count, m = new.count
    guard n > 0 else { return [] }
    let letters = { (s: String) in s.lowercased().filter(\.isLetter) }
    let change = { (a: String, b: String) in a == b ? 0 : !letters(a).isEmpty && letters(a) == letters(b) ? 1 : 2 }
    // cost[i][j]: changes to turn old[i...] into new[j...]
    var cost = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
    for i in stride(from: n, through: 0, by: -1) {
      for j in stride(from: m, through: 0, by: -1) {
        if i == n { cost[i][j] = m - j; continue }
        if j == m { cost[i][j] = n - i; continue }
        cost[i][j] = min(cost[i + 1][j + 1] + change(old[i], new[j]), cost[i + 1][j] + 1, cost[i][j + 1] + 1)
      }
    }
    var out = Array(repeating: [String](), count: n)
    var i = 0, j = 0
    while i < n || j < m {
      if i < n, j < m, cost[i][j] == cost[i + 1][j + 1] + change(old[i], new[j]) {
        out[i].append(new[j]); i += 1; j += 1                // kept or changed
      } else if i < n, cost[i][j] == cost[i + 1][j] + 1 {
        i += 1                                               // the word goes
      } else {
        out[max(0, i - 1)].append(new[j]); j += 1            // typed in between: with the word before
      }
    }
    return out
  }

  /// A lane key's override and, for a copy (`key+n`), which of its copies.
  public static func captionKey(_ key: String) -> (base: String, copy: Int?) {
    guard let plus = key.lastIndex(of: "+"), let n = Int(key[key.index(after: plus)...]), n >= 1 else { return (key, nil) }
    return (String(key[..<plus]), n - 1)
  }

  /// Changes the override of a lane key: the line's own, or its copy's.
  private mutating func change(_ key: String, _ f: (inout CaptionEdits.Override) -> Void) {
    let (base, copy) = Self.captionKey(key)
    var o = captionEdits.overrides[base] ?? .init()
    if let copy {
      guard o.copies.indices.contains(copy) else { return }
      f(&o.copies[copy])
    } else {
      f(&o)
    }
    captionEdits.overrides[base] = o
  }

  /// A line's window moved by `dStart` and `dEnd` seconds (both: moved; one: an edge dragged), on top of what it had.
  public mutating func retimeCaption(_ key: String, dStart: Double, dEnd: Double) {
    change(key) { o in o.dStart = Self.round(o.dStart + dStart); o.dEnd = Self.round(o.dEnd + dEnd) }
  }

  /// A line deleted (it stays out through later saves; its words keep their fixes); a copy goes.
  public mutating func hideCaption(_ key: String) {
    let (base, copy) = Self.captionKey(key)
    if let copy {
      guard var o = captionEdits.overrides[base], o.copies.indices.contains(copy) else { return }
      o.copies.remove(at: copy)
      captionEdits.overrides[base] = o
    } else {
      change(key) { $0.hidden = true }
    }
  }

  /// Duplicate: a copy of the line at the same time (the lane puts it in the row below), looking the same (its words
  /// again). `root` is the line it's a copy of, as drawn now (itself when it isn't a copy); the copy's key.
  public mutating func duplicateCaption(_ line: TimelineCaption, root: TimelineCaption) -> String {
    let (base, copy) = Self.captionKey(line.key)
    var o = captionEdits.overrides[base] ?? .init()
    // copies sit on the line's window as it's made, before its own move
    let made = (start: root.start - o.dStart, end: root.end - o.dEnd)
    var c = copy.flatMap { o.copies.indices.contains($0) ? o.copies[$0] : nil } ?? .init()
    if copy == nil {
      c = .init()
      c.style = o.style; c.box = o.box; c.size = o.size; c.appearance = o.appearance
      c.enter = o.enter; c.exit = o.exit; c.loop = o.loop
      c.rotation = o.rotation; c.opacity = o.opacity; c.keyframes = o.keyframes
    }
    c.dStart = Self.round(line.start - made.start); c.dEnd = Self.round(line.end - made.end); c.hidden = false
    o.copies.append(c)
    captionEdits.overrides[base] = o
    return "\(base)+\(o.copies.count)"
  }

  /// A line's own style (nil: every caption's again).
  public mutating func setCaptionStyle(_ key: String, _ style: String?) {
    change(key) { $0.style = style }
  }

  /// Every caption in `style`, as it comes (as picking a style in Plan does): the lines' own styles and looks go, and
  /// so does the look of the style before, except Auto highlight's keywords switched on (a choice about the words, not
  /// the look) and the place across they were dragged to.
  public mutating func setCaptionStyleEverywhere(_ style: String) {
    captionEdits.style = style
    // (and where they sit across, which is a place, not a look: the captions stay where they were dragged)
    let look = CaptionEdits.object(captionEdits.appearance) ?? [:]
    var kept: [String: Any] = [:]
    if look["keywords"] as? Bool == true { kept["keywords"] = true }
    if let x = look["x"] { kept["x"] = x }
    captionEdits.size = nil; captionEdits.appearance = CaptionEdits.json(kept)
    for k in captionEdits.overrides.keys {
      captionEdits.overrides[k]?.clearLook(style: true)
    }
  }

  /// A line's own look: `change` (the runtime's appearance keys, as fontFamily, fontWeight, textColor; NSNull takes one
  /// off) over the look it's drawn with now, and its size (px of the edit's frame).
  public mutating func setCaptionLook(_ line: TimelineCaption, change look: [String: Any] = [:], size: Double? = nil) {
    change(line.key) { o in
      if !look.isEmpty { o.appearance = CaptionEdits.json(Self.merged(line.appearance, look)) }
      if let size { o.size = min(400, max(8, size)) }
    }
  }

  /// A saved look in place of a line's own: its style, its whole look and its size, nothing of the line's own left.
  public mutating func setCaptionPreset(_ key: String, style: String, appearance: [String: Any], size: Double?) {
    change(key) { o in
      o.style = style
      // an empty look is said out loud: left out, the line would take the video's own colours instead of none
      o.appearance = appearance.isEmpty ? "{}" : CaptionEdits.json(appearance)
      o.size = size.map { min(400, max(8, $0)) }
    }
  }

  /// Every caption's look (Apply to all): `change` on their appearance and their size (px of a 1080-wide frame); the
  /// lines' own looks go.
  public mutating func setCaptionLookEverywhere(change: [String: Any] = [:], size: Double? = nil) {
    if !change.isEmpty { captionEdits.appearance = CaptionEdits.json(Self.merged(CaptionEdits.object(captionEdits.appearance) ?? [:], change)) }
    if let size { captionEdits.size = min(240, max(16, size)).rounded() }
    for k in captionEdits.overrides.keys {
      captionEdits.overrides[k]?.clearLook(appearance: !change.isEmpty, size: size != nil)
    }
  }

  /// The look change that puts the box behind the words back after it was switched off with "transparent" (the
  /// desktop's Background › On). For every caption the key is taken off the set's look, and the style's own colour
  /// shows again. For some captions alone the style's own colour is written on them: taking the key off would leave
  /// them no look of their own, which means every caption's look again, and that may be the transparent one.
  public static func captionBackgroundOn(everyCaption: Bool, styleColor: String) -> [String: Any] {
    ["backgroundColor": everyCaption ? NSNull() as Any : styleColor as Any]
  }

  static func merged(_ a: [String: Any], _ change: [String: Any]) -> [String: Any] {
    var out = a
    for (k, v) in change { out[k] = v is NSNull ? nil : v }
    return out
  }

  /// Every caption's In, Out or Loop (Style › Animations, with Apply to all on): `.some(nil)` takes one off, nil leaves
  /// it as it is. Clears per-caption overrides on the changed slot(s), as `setCaptionLookEverywhere` does.
  public mutating func setCaptionMotion(enter: EditDocument.TextMotion?? = nil, exit: EditDocument.TextMotion?? = nil,
                                        loop: EditDocument.TextMotion?? = nil) {
    if let enter {
      captionEdits.enter = enter.flatMap { CaptionAnimations.isIn($0.kind) ? $0 : nil }
      for k in captionEdits.overrides.keys { captionEdits.overrides[k]?.clearMotion(enter: true) }
    }
    if let exit {
      captionEdits.exit = exit.flatMap { CaptionAnimations.isOut($0.kind) ? $0 : nil }
      for k in captionEdits.overrides.keys { captionEdits.overrides[k]?.clearMotion(exit: true) }
    }
    if let loop {
      captionEdits.loop = loop.flatMap { CaptionAnimations.isLoop($0.kind) ? $0 : nil }
      for k in captionEdits.overrides.keys { captionEdits.overrides[k]?.clearMotion(loop: true) }
    }
  }

  /// One or more captions' own In, Out or Loop (Style › Animations, with Apply to all off): `.some(nil)` turns that
  /// animation off for those captions alone (writing `{kind: "none"}` when a global motion is active so the rest keep it).
  public mutating func setCaptionLineMotion(_ keys: [String], enter: EditDocument.TextMotion?? = nil,
                                            exit: EditDocument.TextMotion?? = nil, loop: EditDocument.TextMotion?? = nil) {
    let globalEnter = captionEdits.enter, globalExit = captionEdits.exit, globalLoop = captionEdits.loop
    for k in keys {
      change(k) { o in
        if let enter {
          if let m = enter, CaptionAnimations.isIn(m.kind) { o.enter = m }
          else { o.enter = globalEnter != nil ? .off : nil }
        }
        if let exit {
          if let m = exit, CaptionAnimations.isOut(m.kind) { o.exit = m }
          else { o.exit = globalExit != nil ? .off : nil }
        }
        if let loop {
          if let m = loop, CaptionAnimations.isLoop(m.kind) { o.loop = m }
          else { o.loop = globalLoop != nil ? .off : nil }
        }
      }
    }
  }

  /// A line placed at `box` in the frame on its own (the AI's per-line place; the preview moves them all, below).
  public mutating func placeCaption(_ key: String, _ box: EditDocument.Rect) {
    change(key) { $0.box = box }
  }

  /// These lines placed on their own (the desktop, with Apply to all captions off): each takes the box it's drawn in now,
  /// moved by `dx`, `dy`, or its middle put at `centerX`, `centerY` (px of the frame; nil leaves that way alone), kept
  /// inside the frame. captions.top, the look's x and every other line stay as they are.
  public mutating func placeCaptions(_ lines: [TimelineCaption], dx: Double = 0, dy: Double = 0, centerX: Double? = nil, centerY: Double? = nil,
                                     frame: (width: Double, height: Double)) {
    for l in lines {
      guard let b = l.box else { continue }
      let left: Double = (centerX.map { $0 - b.w / 2 } ?? b.x) + dx
      let top: Double = (centerY.map { $0 - b.h / 2 } ?? b.y) + dy
      let x: Double = min(max(left, 0), max(0, frame.width - b.w))
      let y: Double = min(max(top, 0), max(0, frame.height - b.h))
      placeCaption(l.key, EditDocument.Rect(x: x, y: y, w: b.w, h: b.h))
    }
  }

  /// Every caption moved by `dx`, `dy` (px of the edit's frame): a drag on any auto caption moves them all, so they stay
  /// in one place. `lines` are the captions as drawn now and `key` the one dragged. The set's place is `captions.top`
  /// (and its look's `x` across, once it's moved sideways past a few px), which the runtime gives every line, in the
  /// preview and the save alike; a line placed on its own before (an override's box, or a copy's it takes
  /// from its line) keeps its offset and moves as far as the set does. The dragged line stays in the frame.
  public mutating func moveCaptionsTogether(_ lines: [TimelineCaption], from key: String, dx: Double, dy: Double,
                                            frame: (width: Double, height: Double)) {
    guard let line = lines.first(where: { $0.key == key }), let box = line.box, frame.width > 0, frame.height > 0 else { return }
    let overrides = captionEdits.overrides
    let own = { (l: TimelineCaption) in
      let (base, copy) = Self.captionKey(l.key)
      guard let o = overrides[base] else { return false }
      return copy.map { o.copies.indices.contains($0) && (o.copies[$0].box ?? o.box) != nil } ?? (o.box != nil)
    }
    // the set's place now: its top, else the height of a line that sits where the set does (not one placed on its own)
    guard let anchor = own(line) ? lines.first(where: { !own($0) && $0.box != nil }) : line, let a = anchor.box else {
      // (every line placed on its own: they move, the set has none to move)
      shiftOwnBoxes(dx: dx, dy: dy)
      return
    }
    // up and down: the dragged line stays in the frame
    var movedY = 0.0
    let dy = min(max(dy, -box.y), frame.height - box.h - box.y)
    if dy != 0 {
      let top = captionEdits.top ?? anchor.top ?? (a.y + a.h / 2), half = a.h / 2
      let next = min(max(half, top + dy), frame.height - half)
      movedY = next - top
      captionEdits.top = next
    }
    // Across: a share of the width, 0.1 to 0.9 (the runtime's limit), past a few px of a drag's wobble; back near the
    // middle it's the middle again, so the look's own width comes back
    var movedX = 0.0
    var look = CaptionEdits.object(captionEdits.appearance) ?? [:]
    let was = TimelineCut.num(look["x"])
    if was != nil || abs(dx) >= frame.width * Self.acrossDeadZone {
      let from = was ?? (a.x + a.w / 2) / frame.width
      var x = (min(0.9, max(0.1, from + dx / frame.width)) * 1000).rounded() / 1000
      if abs(x - 0.5) < Self.acrossDeadZone { x = 0.5 }
      movedX = (x - from) * frame.width
      look["x"] = x == 0.5 ? nil : x
      captionEdits.appearance = CaptionEdits.json(look)
    }
    shiftOwnBoxes(dx: movedX, dy: movedY)
  }
  /// How far across (a share of the width) a drag must go before the captions move sideways, and how near the middle
  /// snaps back to it.
  static let acrossDeadZone = 0.02

  /// The lines placed on their own (and copies with boxes of their own) moved by `dx`, `dy`.
  private mutating func shiftOwnBoxes(dx: Double, dy: Double) {
    guard dx != 0 || dy != 0 else { return }
    func shift(_ b: EditDocument.Rect?) -> EditDocument.Rect? { b.map { EditDocument.Rect(x: $0.x + dx, y: $0.y + dy, w: $0.w, h: $0.h) } }
    for k in captionEdits.overrides.keys {
      guard var o = captionEdits.overrides[k] else { continue }
      o.box = shift(o.box)
      for i in o.copies.indices { o.copies[i].box = shift(o.copies[i].box) }
      captionEdits.overrides[k] = o
    }
  }

  /// Every caption `scale` times the size it's drawn at: a pinch on any auto caption sizes them all. The set's size (px
  /// of a 1080-wide frame) from what a line of the set's own size is drawn at; a line with a size of its own keeps its
  /// difference, scaled the same.
  public mutating func sizeCaptionsTogether(_ lines: [TimelineCaption], from key: String, scale: Double, frameWidth: Double) {
    guard scale > 0, scale != 1, frameWidth > 0, lines.contains(where: { $0.key == key }) else { return }
    let overrides = captionEdits.overrides
    let ownSize = { (l: TimelineCaption) in
      let (base, copy) = Self.captionKey(l.key)
      guard let o = overrides[base] else { return false }
      return copy.map { o.copies.indices.contains($0) && (o.copies[$0].size ?? o.size) != nil } ?? (o.size != nil)
    }
    if let base = captionEdits.size ?? lines.first(where: { !ownSize($0) && $0.size != nil })?.size.map({ $0 * 1080 / frameWidth }) {
      captionEdits.size = min(240, max(16, base * scale))
    }
    for k in captionEdits.overrides.keys {
      guard var o = captionEdits.overrides[k] else { continue }
      o.size = o.size.map { min(400, max(8, $0 * scale)) }
      for i in o.copies.indices { o.copies[i].size = o.copies[i].size.map { min(400, max(8, $0 * scale)) } }
      captionEdits.overrides[k] = o
    }
  }

  // MARK: Caption rotation, opacity & keyframes

  /// Sets caption rotation (degrees clockwise) either globally (`all: true`) or for `keys` alone (`all: false`).
  public mutating func setCaptionRotation(_ rotation: Double, keys: [String] = [], all: Bool = true) {
    guard rotation.isFinite else { return }
    let r = (min(Keyframes.turns, max(-Keyframes.turns, rotation)) * 10).rounded() / 10
    if all {
      captionEdits.rotation = abs(r) < 0.05 ? nil : r
      for k in captionEdits.overrides.keys { captionEdits.overrides[k]?.clearMotion(rotation: true) }
    } else {
      let global = captionEdits.rotation
      for k in keys {
        change(k) { $0.rotation = (global == nil && abs(r) < 0.05) ? nil : r }
      }
    }
  }

  /// Sets caption opacity (`0...1`) either globally (`all: true`) or for `keys` alone (`all: false`).
  public mutating func setCaptionOpacity(_ opacity: Double, keys: [String] = [], all: Bool = true) {
    guard opacity.isFinite else { return }
    let op = (min(1, max(0, opacity)) * 100).rounded() / 100
    if all {
      captionEdits.opacity = op >= 0.995 ? nil : op
      for k in captionEdits.overrides.keys { captionEdits.overrides[k]?.clearMotion(opacity: true) }
    } else {
      let global = captionEdits.opacity
      for k in keys {
        change(k) { $0.opacity = (global == nil && op >= 0.995) ? nil : op }
      }
    }
  }

  /// Local seconds into `line` at timeline second `t`, clamped to `[0, line.length]`.
  public func captionKeyframeTime(line: TimelineCaption, at t: Double) -> Double {
    Self.round(min(max(0, line.length), max(0, t - line.start)))
  }

  /// Timeline times of every visible keyframe on `line`, paired with its index in `keyframes`.
  public func captionKeyframeTimes(line: TimelineCaption) -> [(index: Int, time: Double)] {
    let list = captionEdits.keyframes(for: line.key)
    let len = max(0, line.length)
    return list.enumerated().compactMap { idx, f in
      f.t >= -Keyframes.same && f.t <= len + Keyframes.same ? (idx, line.start + min(len, max(0, f.t))) : nil
    }
  }

  /// Index of the keyframe on `line` under the playhead at `t` (within half a frame), or nil.
  public func captionKeyframe(line: TimelineCaption, at t: Double) -> Int? {
    guard t >= line.start - Self.onKeyframe, t <= line.end + Self.onKeyframe else { return nil }
    return captionKeyframeTimes(line: line).filter { abs($0.time - t) <= Self.onKeyframe }.min { abs($0.time - t) < abs($1.time - t) }?.index
  }

  /// Effective transform offset (`x`, `y` px), `size` multiplier, `rotate` degrees, and `opacity` (0…1) of `line` at `t`.
  public func captionPlaced(line: TimelineCaption, at t: Double) -> Keyframes.OverlayPlace {
    let eff = captionEdits.effectiveTransform(for: line.key)
    let rest = Keyframes.OverlayPlace(x: 0, y: 0, size: 1, rotate: eff.rotation, opacity: eff.opacity)
    guard !eff.keyframes.isEmpty else { return rest }
    return Keyframes.overlayPlace(rest, eff.keyframes, at: captionKeyframeTime(line: line, at: t))
  }

  /// Whether a keyframe can be added to `line` at `t`.
  public func canAddCaptionKeyframe(line: TimelineCaption, at t: Double) -> Bool {
    guard captionKeyframe(line: line, at: t) == nil, captionEdits.keyframes(for: line.key).count < Keyframes.most else { return false }
    return t >= line.start - 0.0005 && t <= line.end + 0.0005
  }

  /// Adds a keyframe on `line` at timeline second `t` holding its current interpolated transform/opacity.
  @discardableResult
  public mutating func addCaptionKeyframe(line: TimelineCaption, at t: Double) -> Bool {
    guard canAddCaptionKeyframe(line: line, at: t) else { return false }
    let eff = captionEdits.effectiveTransform(for: line.key)
    let rest = Keyframes.OverlayPlace(x: 0, y: 0, size: 1, rotate: eff.rotation, opacity: eff.opacity)
    let before = captionEdits.keyframes(for: line.key)
    let next = Keyframes.adding(before, at: captionKeyframeTime(line: line, at: t), rest: rest.keyframe)
    guard next != before else { return false }
    change(line.key) { $0.keyframes = next }
    return true
  }

  /// Removes the keyframe on `line` at `t`; removing the last visible keyframe settles its rotation and opacity onto the line.
  @discardableResult
  public mutating func removeCaptionKeyframe(line: TimelineCaption, at t: Double) -> Bool {
    guard let k = captionKeyframe(line: line, at: t) else { return false }
    let shown = captionKeyframeTimes(line: line)
    let list = captionEdits.keyframes(for: line.key)
    if shown.count <= 1 {
      let eff = captionEdits.effectiveTransform(for: line.key)
      let rest = Keyframes.OverlayPlace(x: 0, y: 0, size: 1, rotate: eff.rotation, opacity: eff.opacity)
      let settled = Keyframes.overlayPlace(rest, list, at: list[k].t)
      let globalRot = captionEdits.rotation, globalOp = captionEdits.opacity
      let r = (settled.rotate * 10).rounded() / 10
      let op = (settled.opacity * 100).rounded() / 100
      change(line.key) { o in
        o.keyframes = []
        o.rotation = (globalRot == nil && abs(r) < 0.05) ? nil : r
        o.opacity = (globalOp == nil && op >= 0.995) ? nil : op
      }
      return true
    }
    change(line.key) { $0.keyframes = Keyframes.removing(list, at: k) }
    return true
  }

  /// Updates the keyframe on `line` at `t` (or inserts one if `line` already has keyframes), returning whether it changed.
  /// Returns `.unchanged` if `line` has no keyframes yet (caller handles normal non-keyframed editing).
  @discardableResult
  public mutating func changeCaptionKeyframe(line: TimelineCaption, at t: Double, nearestTurn: Bool = false,
                                             _ edit: (inout Keyframes.OverlayPlace) -> Void) -> KeyframeEdit {
    let shown = captionKeyframeTimes(line: line)
    guard !shown.isEmpty else { return .unchanged }
    let s = captionKeyframeTime(line: line, at: t)
    let on = captionKeyframe(line: line, at: t)
    var list = captionEdits.keyframes(for: line.key)
    let eff = captionEdits.effectiveTransform(for: line.key)
    let rest = Keyframes.OverlayPlace(x: 0, y: 0, size: 1, rotate: eff.rotation, opacity: eff.opacity)
    let atKey = on.map { list[$0].t } ?? s
    let now = Keyframes.overlayPlace(rest, list, at: atKey)
    var next = now
    edit(&next)
    let fields: [(WritableKeyPath<EditDocument.Keyframe, Double?>, Double, Double)] = [
      (\.x, now.x, next.x), (\.y, now.y, next.y), (\.zoom, now.size, next.size),
      (\.rotate, now.rotate, next.rotate), (\.opacity, now.opacity, next.opacity),
    ]
    let moved = fields.filter { $0.2.isFinite && abs($0.1 - $0.2) > 1e-7 }
    guard !moved.isEmpty else { return .unchanged }
    let k: Int
    if let on {
      k = on
    } else {
      guard list.count < Keyframes.most else { return .full }
      list = Keyframes.adding(list, at: s, rest: rest.keyframe)
      guard let added = Keyframes.index(list, at: s) else { return .unchanged }
      k = added
    }
    var changed = list[k]
    for f in moved { changed[keyPath: f.0] = f.2 }
    if let r = changed.rotate, nearestTurn, moved.contains(where: { $0.0 == \.rotate }) {
      let others = list.enumerated().filter { $0.offset != k && $0.element.rotate != nil }
      if let near = others.min(by: { abs($0.element.t - changed.t) < abs($1.element.t - changed.t) }) {
        changed.rotate = Keyframes.nearestTurn(r, to: near.element.rotate!)
      }
    }
    changed.zoom = changed.zoom.map { min(6, max(0.05, $0)) }
    changed.opacity = changed.opacity.map { (min(1, max(0, $0)) * 100).rounded() / 100 }
    list[k] = Keyframes.rounded(changed)
    change(line.key) { $0.keyframes = Keyframes.tidy(list) }
    return .changed
  }

  /// Drags keyframe `k` of `line` to timeline second `t` (clamped between neighbors by `keyframeGap`).
  @discardableResult
  public mutating func moveCaptionKeyframe(line: TimelineCaption, _ k: Int, to t: Double) -> Int? {
    guard t.isFinite else { return nil }
    var list = captionEdits.keyframes(for: line.key)
    guard list.indices.contains(k) else { return nil }
    let times = captionKeyframeTimes(line: line)
    guard let here = times.first(where: { $0.index == k })?.time else { return nil }
    let others = times.filter { $0.index != k }.map(\.time)
    let lo = max(line.start, others.filter { $0 < here }.max().map { $0 + Self.keyframeGap } ?? line.start)
    let hi = min(line.end, others.filter { $0 > here }.min().map { $0 - Self.keyframeGap } ?? line.end)
    guard lo <= hi, !others.contains(where: { abs($0 - here) < 1e-9 }) else { return nil }
    let s = captionKeyframeTime(line: line, at: min(hi, max(lo, t)))
    guard abs(s - list[k].t) >= Keyframes.same else { return nil }
    guard !list.indices.contains(where: { $0 != k && abs(list[$0].t - s) < Keyframes.same }) else { return nil }
    list[k].t = s
    let tidied = Keyframes.tidy(list)
    change(line.key) { $0.keyframes = tidied }
    return Keyframes.index(tidied, at: s)
  }

  /// Sets the easing curve on keyframe `k` of caption `key`.
  public mutating func setCaptionKeyframeEase(_ key: String, _ k: Int, _ ease: EditDocument.KeyframeEase?) {
    change(key) { o in
      guard o.keyframes.indices.contains(k) else { return }
      o.keyframes[k].ease = ease
      o.keyframes = Keyframes.tidy(o.keyframes)
    }
  }

  /// Clears all keyframes from caption `key`.
  public mutating func clearCaptionKeyframes(_ key: String) {
    change(key) { $0.keyframes = [] }
  }
}

extension CaptionEdits.Override {
  /// Its own style, look and size taken off (and its copies'), for a change to every caption.
  mutating func clearLook(style: Bool = false, appearance: Bool = true, size: Bool = true) {
    if style { self.style = nil }
    if appearance { self.appearance = nil }
    if size { self.size = nil }
    for i in copies.indices { copies[i].clearLook(style: style, appearance: appearance, size: size) }
  }
  /// Its own animation or transform overrides taken off (and its copies'), for a change to every caption.
  mutating func clearMotion(enter: Bool = false, exit: Bool = false, loop: Bool = false, rotation: Bool = false, opacity: Bool = false) {
    if enter { self.enter = nil }
    if exit { self.exit = nil }
    if loop { self.loop = nil }
    if rotation { self.rotation = nil }
    if opacity { self.opacity = nil }
    for i in copies.indices { copies[i].clearMotion(enter: enter, exit: exit, loop: loop, rotation: rotation, opacity: opacity) }
  }
}
