// Caption animations: In, Out and Loop for every caption of the set, the edit's `captions.enter`, `exit` and `loop` (as a
// text's: {kind, dur} and {kind, speed}). They are the texts' own animations (TextAnimations), the ones that move the
// caption's whole picture (fade, slide, zoom, spin, blur, a wipe, a type-on, a beat…), and Typing: its letters one by one
// with a cursor, timed to its words as they're said.
import Foundation

public enum CaptionAnimations {
  /// Typing's kind (an In): the caption's letters one by one, with a cursor, as its words are said.
  public static let typing = "typing"
  /// Single Line's kind: each word alone as it's said, in the middle of where the caption sits, its letters the picture
  /// behind them in inverted colours (a difference blend). The page script va-caption-one.js shows the word and draws it
  /// white; the saved video lays that layer on with a difference blend (Renderer.overlayDifference).
  public static let singleLine = "single-line"
  /// The typing family, a tile each: each is Typing's renderer with its own options (the page script's `typing`): a
  /// letter at a time or a word at a time, with or without the cursor, faster, or typed in and erased again.
  public static let typingFamily: [(id: String, name: String)] = [
    (typing, "Typewriter"), ("typing-plain", "Type 1"), ("typing-words", "Type 2"), ("typing-erase", "Type & Erase"),
    ("typing-fast", "Relentless Typing"),
  ]
  static let typingKinds = Set(typingFamily.map(\.id))
  /// Whether `kind` is one of the typing family (Typing and its variations).
  public static func isTyping(_ kind: String?) -> Bool { typingKinds.contains(kind ?? "") }
  /// How a typing kind types (the page script's options; Typing's own are its defaults): seconds a letter, the least a
  /// word takes, whether the cursor shows, a word at a time, and whether it's erased again at the caption's end. `speed`
  /// (the panel's slider, 1 as it comes) makes the letters come faster or slower.
  public static func typingStyle(_ kind: String, speed: Double? = nil) -> (rate: Double, least: Double, cursor: Bool, words: Bool, erase: Bool) {
    let k = max(0.25, min(4, (speed ?? 1).isFinite ? speed ?? 1 : 1))
    switch kind {
    case "typing-plain": return (0.06 / k, 0.12 / k, false, false, false)
    case "typing-words": return (0.06 / k, 0.12 / k, false, true, false)
    case "typing-erase": return (0.06 / k, 0.12 / k, true, false, true)
    case "typing-fast": return (0.03 / k, 0.06 / k, true, false, false)
    default: return (0.06 / k, 0.12 / k, true, false, false)
    }
  }
  /// The In and Out offered on captions: the texts' animations that move the whole picture (none that moves each letter
  /// or draws an effect: a caption's letters are the runtime's), Typing first among the Ins.
  public static let moves: [(id: String, name: String)] = TextAnimations.moves.filter { wholeMoves.contains($0.id) }
  public static let ins: [(id: String, name: String)] = [typingFamily[0], (singleLine, "Single Line")] + typingFamily.dropFirst() + moves
  public static let loops: [(id: String, name: String)] = TextAnimations.loops.filter { wholeLoops.contains($0.id) }
  static let wholeMoves: Set = ["fade", "rise", "drop", "slide-left", "slide-right", "zoom-in", "zoom-out", "spin", "blur", "pop", "type", "wipe", "skid", "bouncy"]
  static let wholeLoops: Set = ["beat", "tremble", "flash", "float", "wobble", "glow", "rotate", "twirl", "flip", "orbit"]

  /// Where a caption animation goes on the edit: `captions.enter`, `exit` or `loop`.
  public enum Slot: String, Sendable { case enter, exit, loop }
  /// Every caption animation as one tile each, in one list: the typing family, Single Line, the Ins, the Outs (named as
  /// they play, "Fade out"), then the Loops. A tile is a kind in one slot; picking one takes the other slots off. `id` is
  /// unique across the list ("enter.fade", "exit.fade").
  public static let captionList: [(id: String, name: String, slot: Slot, kind: String)] = {
    var out: [(id: String, name: String, slot: Slot, kind: String)] = []
    for k in typingFamily { out.append(("enter.\(k.id)", k.name, .enter, k.id)) }
    out.append(("enter.\(singleLine)", "Single Line", .enter, singleLine))
    for k in moves { out.append(("enter.\(k.id)", k.name, .enter, k.id)) }
    let inNames = Set(moves.map(\.name))
    for k in moves {
      let named = TextAnimations.name(k, out: true)
      // (an Out with the In's own name says it's the Out: "Fade out", as Zoom in's Out is "Zoom out")
      out.append(("exit.\(k.id)", named == k.name && inNames.contains(named) ? "\(named) out" : named, .exit, k.id))
    }
    for k in loops { out.append(("loop.\(k.id)", k.name, .loop, k.id)) }
    return out
  }()
  /// The tile a caption's animations show as picked in the one list: its In, else its Out, else its Loop (an edit may
  /// have more than one; they all still play until another tile is picked).
  public static func captionTile(enter: EditDocument.TextMotion?, exit: EditDocument.TextMotion?, loop: EditDocument.TextMotion?) -> String? {
    if let k = enter?.kind, isIn(k) { return "enter.\(k)" }
    if let k = exit?.kind, isOut(k) { return "exit.\(k)" }
    if let k = loop?.kind, isLoop(k) { return "loop.\(k)" }
    return nil
  }
  /// How long a caption's In or Out runs, or how long Typing takes to type it: nil for none; a Loop runs the whole
  /// caption.
  public static func markLength(enter: EditDocument.TextMotion?, exit: EditDocument.TextMotion?, loop: EditDocument.TextMotion?,
                                captionLength: Double) -> Double? {
    guard captionLength > 0 else { return nil }
    if let e = enter, isIn(e.kind) {
      if isTyping(e.kind) || e.kind == singleLine { return captionLength }
      return min(captionLength, e.dur ?? TextAnimations.defaultDuration)
    }
    if let x = exit, isOut(x.kind) { return min(captionLength, x.dur ?? TextAnimations.defaultDuration) }
    if let l = loop, isLoop(l.kind) { return captionLength }
    return nil
  }

  public static func isIn(_ kind: String?) -> Bool { isTyping(kind) || kind == singleLine || wholeMoves.contains(kind ?? "") }
  public static func isOut(_ kind: String?) -> Bool { wholeMoves.contains(kind ?? "") }
  public static func isLoop(_ kind: String?) -> Bool { wholeLoops.contains(kind ?? "") }
  /// Whether a text animation picked for a typed, split or imported caption is one every caption can take, the spoken
  /// ones too: none, or one that moves the whole caption (`loop`: a Loop, else an In or Out). Any other (Wave, Shine,
  /// Scroll up…) moves a text's letters, which only a text can do.
  public static func reachesEveryCaption(_ kind: String?, loop: Bool) -> Bool {
    guard let kind else { return true }
    return loop ? wholeLoops.contains(kind) : wholeMoves.contains(kind)
  }

  /// Resolves a caption line's effective In, Out and Loop from global motions plus any per-line override (`overrides`).
  /// A line override with `kind == "none"` explicitly turns off a global motion for that line.
  public static func resolved(key: String, enter: EditDocument.TextMotion?, exit: EditDocument.TextMotion?,
                              loop: EditDocument.TextMotion?,
                              overrides: [String: EditDocument.CaptionMotions.LineMotion]) -> (enter: EditDocument.TextMotion?, exit: EditDocument.TextMotion?, loop: EditDocument.TextMotion?) {
    let ov = overrideMotion(for: key, in: overrides)
    func pick(_ own: EditDocument.TextMotion?, _ global: EditDocument.TextMotion?, _ ok: (String?) -> Bool) -> EditDocument.TextMotion? {
      if let own { return own.kind == "none" ? nil : (ok(own.kind) ? own : nil) }
      return ok(global?.kind) ? global : nil
    }
    return (pick(ov?.enter, enter, isIn), pick(ov?.exit, exit, isOut), pick(ov?.loop, loop, isLoop))
  }

  /// Looks up a line's (or its duplicate copy `base+N`'s) per-line animation override.
  public static func overrideMotion(for key: String, in overrides: [String: EditDocument.CaptionMotions.LineMotion]) -> EditDocument.CaptionMotions.LineMotion? {
    guard !overrides.isEmpty else { return nil }
    let (base, copy) = TimelineCut.captionKey(key)
    guard let o = overrides[base] else { return nil }
    if let copy {
      guard let copies = o.copies, copies.indices.contains(copy) else { return nil }
      return copies[copy]
    }
    return o
  }

  /// Resolves a caption line's effective static rotation, opacity, and keyframes from global caption transform plus
  /// any per-line override (`overrides`).
  public static func resolvedTransform(key: String, rotation: Double?, opacity: Double?,
                                       overrides: [String: EditDocument.CaptionMotions.LineMotion])
      -> (rotation: Double, opacity: Double, keyframes: [EditDocument.Keyframe]) {
    let ov = overrideMotion(for: key, in: overrides)
    let rawRot = ov?.rotation ?? rotation ?? 0
    let rot = rawRot.isFinite ? min(Keyframes.turns, max(-Keyframes.turns, rawRot)) : 0
    let rawOp = ov?.opacity ?? opacity ?? 1
    let op = rawOp.isFinite ? min(1, max(0, rawOp)) : 1
    let kf = ov?.keyframes.map(Keyframes.tidy) ?? []
    return (abs(rot) < 1e-4 ? 0 : rot, op >= 0.9995 ? 1 : op, kf)
  }

  /// The pose of every caption item of `motion` (a MotionDoc: its items of type "caption") at every frame of `fps` that
  /// isn't still, for the page script, keyed by item id: {s: start, d: length, f: fps, z: size, p: {frame: [opacity, dx,
  /// dy, scale, turn, blur, wipe, typed, squash]}, t: [[a, b, letters]…] for Typing (its words, seconds into it), and for
  /// the typing family's other ways: tr (seconds a letter), tm (the least a word takes), tc: 0 (no cursor), tw: 1 (a word
  /// at a time), te: [from, length] (erased again, seconds into it)}. Moves
  /// and blur are px of the edit's frame; wipe and typed are shares of the words (1 all). Nil when the captions have no
  /// animation, rotation, opacity, or keyframes.
  public static func table(motion: [String: Any], enter: EditDocument.TextMotion?, exit: EditDocument.TextMotion?,
                           loop: EditDocument.TextMotion?,
                           overrides: [String: EditDocument.CaptionMotions.LineMotion] = [:],
                           rotation: Double? = nil, opacity: Double? = nil,
                           fps: Double) -> [String: Any]? {
    let globalEnter = isIn(enter?.kind) ? enter : nil, globalExit = isOut(exit?.kind) ? exit : nil, globalLoop = isLoop(loop?.kind) ? loop : nil
    let hasGlobalTransform = (rotation.map { $0.isFinite && abs($0) >= 1e-4 } ?? false) || (opacity.map { $0.isFinite && $0 < 0.9995 } ?? false)
    guard (globalEnter != nil || globalExit != nil || globalLoop != nil || hasGlobalTransform || !overrides.isEmpty), fps > 0 else { return nil }
    var out: [String: Any] = [:]
    for item in (motion["items"] as? [[String: Any]]) ?? [] where item["type"] as? String == "caption" {
      guard let id = item["id"] as? String, let start = TimelineCut.num(item["start"]), let dur = TimelineCut.num(item["duration"]), dur > 0 else { continue }
      let key = item["key"] as? String ?? (id.hasPrefix("cap:") ? String(id.dropFirst(4)) : id)
      let (itemEnter, itemExit, itemLoop) = resolved(key: key, enter: globalEnter, exit: globalExit, loop: globalLoop, overrides: overrides)
      let (itemRot, itemOp, itemKf) = resolvedTransform(key: key, rotation: rotation, opacity: opacity, overrides: overrides)
      let hasTransform = abs(itemRot) >= 1e-4 || itemOp < 0.9995 || !itemKf.isEmpty
      guard itemEnter != nil || itemExit != nil || itemLoop != nil || hasTransform else { continue }
      let fields = (item["fields"] as? [String: Any]) ?? [:]
      let words = (fields["words"] as? [[String: Any]]) ?? []
      let text = words.compactMap { $0["w"] as? String }.joined(separator: " ")
      let size = TimelineCut.num(fields["size"]) ?? 80
      var entry: [String: Any] = ["s": start, "d": dur, "f": fps, "z": size]
      if let e = itemEnter, isTyping(e.kind) {
        entry["t"] = words.compactMap { w -> [Double]? in
          guard let s = w["w"] as? String, let a = TimelineCut.num(w["a"]), let b = TimelineCut.num(w["b"]) else { return nil }
          return [a, b, Double(s.count)]
        }
        // the typing family's own ways (Typing's are the page's defaults, so its table is as it always was)
        let st = typingStyle(e.kind, speed: e.speed)
        if abs(st.rate - 0.06) > 1e-9 { entry["tr"] = (st.rate * 1e6).rounded() / 1e6 }
        if abs(st.least - 0.12) > 1e-9 { entry["tm"] = (st.least * 1e6).rounded() / 1e6 }
        if !st.cursor { entry["tc"] = 0 }
        if st.words { entry["tw"] = 1 }
        if st.erase {
          // erased over the caption's last stretch: a letter every half the typing's time, at least a quarter second,
          // at most two fifths of the caption
          let span = min(0.4 * dur, max(0.25, st.rate / 2 * Double(max(1, text.count))))
          entry["te"] = [((dur - span) * 1e4).rounded() / 1e4, (span * 1e4).rounded() / 1e4]
        }
      }
      // the caption as a text with these animations: its own In, Out and Loop and nothing else (no rise and fade)
      var b = EditDocument.TextBlock(lines: [text], size: size, top: 0, from: start, to: start + dur)
      b.enter = isTyping(itemEnter?.kind) || itemEnter?.kind == singleLine ? .off : itemEnter ?? .off
      b.exit = itemExit ?? .off
      b.loop = itemLoop.map { EditDocument.TextMotion(kind: $0.kind, speed: $0.speed) }     // (no head start)
      let letters = max(1, text.count)
      let rest = Keyframes.OverlayPlace(x: 0, y: 0, size: 1, rotate: itemRot, opacity: itemOp)
      var poses: [String: [Double]] = [:]
      // the frames the runtime shows it on: from a microsecond before its start to one before its end
      let first = Int((start * fps - 1e-6 * fps).rounded(.up)), last = Int(((start + dur) * fps - 1e-6 * fps).rounded(.up)) - 1
      if first <= last {
        for n in first...last {
          let t = Double(n) / fps
          // (the runtime draws a caption's letters itself, from the whole line's pose: In › Zoom in grows the line)
          guard let f = TextAnimations.frame(b, at: t, letters: letters, lettersDrawn: false) else { continue }
          let kp = itemKf.isEmpty ? rest : Keyframes.overlayPlace(rest, itemKf, at: min(dur, max(0, t - start)))
          let opacity = min(1, max(0, f.opacity * kp.opacity))
          let dx = f.dx + kp.x
          let dy = f.dy + kp.y
          let scale = f.scale * kp.size
          let rotate = f.rotate + kp.rotate
          let typed = f.typed.map { Double($0) / Double(letters) } ?? 1
          let pose = [opacity, dx, dy, scale, rotate, f.blur, f.reveal, typed, f.squashX].map { ($0 * 10_000).rounded() / 10_000 }
          if pose != still { poses[String(n - first)] = pose }
        }
      }
      entry["p"] = poses
      entry["o"] = first                      // (frame `o` of the video is the item's frame 0)
      out[id] = entry
    }
    return out.isEmpty ? nil : out
  }
  static let still: [Double] = [1, 0, 0, 1, 0, 0, 1, 1, 1]

  /// The editor preview's pictures of Single Line's words: each word's time (from `singleLineTable`) cut where the
  /// caption's pose changes under its Out or Loop (`moves`, the `table` of the captions' animations: each frame's pose
  /// where it isn't still), so a word that moves is drawn moving. A slice runs over the frames the page shows that pose
  /// on (frame n from n / fps, as the page counts them), the first from the word's own start; `at` is when to take its
  /// picture (inside the slice and its first frame); `pose` names the picture, the same for every slice of a word with
  /// the same pose (a Beat repeats its poses: one picture each). With no Out or Loop, one slice a word, its picture at
  /// its middle. In time order.
  public static func singleLineSlices(_ words: [String: Any], moves: [String: Any]?) -> [(id: String, from: Double, to: Double, at: Double, pose: String)] {
    var out: [(id: String, from: Double, to: Double, at: Double, pose: String)] = []
    for (c, v) in words.sorted(by: { $0.key < $1.key }) {
      guard let e = v as? [String: Any], let s = TimelineCut.num(e["s"]), let d = TimelineCut.num(e["d"]), let w = e["w"] as? [[Double]] else { continue }
      let m = moves?[c] as? [String: Any]
      let fps = TimelineCut.num(m?["f"]) ?? TimelineCut.num(e["f"]) ?? 30
      let poses = m?["p"] as? [String: Any] ?? [:], first = (m?["o"] as? Int) ?? Int(TimelineCut.num(m?["o"]) ?? 0)
      func pose(_ n: Int) -> [Double] { (poses[String(n - first)] as? [Double]) ?? still }
      for k in w.indices {
        // (the first word from the caption's start; each until the next one's time; the last to the caption's end)
        let from = s + (k == 0 ? 0 : w[k][0]), to = min(s + d, k + 1 < w.count ? s + w[k + 1][0] : s + d)
        guard to > from else { continue }
        let word = "\(c)#\(k)"
        // the frames the word shows on: the one its start falls in to the one before its end (as the page counts them)
        let n0 = Int((from * fps + 1e-9).rounded(.down)), n1 = max(n0, Int((to * fps - 1e-9).rounded(.up)) - 1)
        guard !poses.isEmpty, (n0...n1).contains(where: { pose($0) != still }) else {
          out.append((word, from, to, (from + to) / 2, word)); continue
        }
        var a = n0
        while a <= n1 {
          var b = a
          while b + 1 <= n1, pose(b + 1) == pose(a) { b += 1 }
          let sf = max(from, Double(a) / fps), st = min(to, Double(b + 1) / fps)
          if st > sf {
            let key = word + "|" + pose(a).map { String($0) }.joined(separator: ",")
            out.append(("\(word)@\(a)", sf, st, min(st - 1e-6, max(sf, (Double(a) + 0.25) / fps)), key))
          }
          a = b + 1
        }
      }
    }
    return out.sorted { $0.from < $1.from }
  }

  /// Single Line's words for every caption item of `motion` whose effective In is Single Line, keyed by item id:
  /// {s: start, d: length, f: fps, w: [[a, b, letters]…] (its words, seconds into it), x: [the words]}. A word with no
  /// time of its own comes at the one before's (so each word the runtime draws has its place). Nil otherwise.
  public static func singleLineTable(motion: [String: Any], enter: EditDocument.TextMotion?,
                                     overrides: [String: EditDocument.CaptionMotions.LineMotion] = [:],
                                     fps: Double) -> [String: Any]? {
    let any = enter?.kind == singleLine || overrides.values.contains { $0.hasSingleLine }
    guard any, fps > 0 else { return nil }
    var out: [String: Any] = [:]
    for item in (motion["items"] as? [[String: Any]]) ?? [] where item["type"] as? String == "caption" {
      guard let id = item["id"] as? String, let start = TimelineCut.num(item["start"]), let dur = TimelineCut.num(item["duration"]), dur > 0 else { continue }
      let key = item["key"] as? String ?? (id.hasPrefix("cap:") ? String(id.dropFirst(4)) : id)
      guard resolved(key: key, enter: enter, exit: nil, loop: nil, overrides: overrides).enter?.kind == singleLine else { continue }
      let words = (((item["fields"] as? [String: Any]) ?? [:])["words"] as? [[String: Any]]) ?? []
      var times: [[Double]] = [], texts: [String] = [], last = 0.0
      for w in words {
        guard let s = w["w"] as? String, !s.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
        let a = TimelineCut.num(w["a"]) ?? last, b = TimelineCut.num(w["b"]) ?? a
        times.append([a, b, Double(s.count)]); texts.append(s); last = a
      }
      guard !times.isEmpty else { continue }
      out[id] = ["s": start, "d": dur, "f": fps, "w": times, "x": texts] as [String: Any]
    }
    return out.isEmpty ? nil : out
  }

  /// The Single Line table as its page script reads it (`window.__VA_CAPTION_ONE__ = …`), nil without one.
  public static func singleLineScript(_ table: [String: Any]?) -> String? {
    guard let table, let d = try? JSONSerialization.data(withJSONObject: table, options: .sortedKeys) else { return nil }
    return "window.__VA_CAPTION_ONE__ = " + String(decoding: d, as: UTF8.self).replacingOccurrences(of: "</", with: "<\\/") + ";"
  }

  /// The table as the page script reads it (`window.__VA_CAPTION_MOVES__ = …`), nil without one.
  public static func script(_ table: [String: Any]?) -> String? {
    guard let table, let d = try? JSONSerialization.data(withJSONObject: table, options: .sortedKeys) else { return nil }
    return "window.__VA_CAPTION_MOVES__ = " + String(decoding: d, as: UTF8.self).replacingOccurrences(of: "</", with: "<\\/") + ";"
  }
}

extension EditDocument {
  /// The captions' In, Out and Loop (the edit's `captions.enter`, `exit`, `loop`, plus any per-line overrides under
  /// `captions.overrides`); the rest of `captions` is the motion runtime's and the timeline's (CaptionEdits), not read
  /// here. A value that isn't one is left out.
  public struct CaptionMotions: Codable, Equatable, Sendable {
    public struct LineMotion: Codable, Equatable, Sendable {
      public var enter: TextMotion?, exit: TextMotion?, loop: TextMotion?
      public var rotation: Double?, opacity: Double?
      public var keyframes: [Keyframe]?
      public var copies: [LineMotion]?
      public var isEmpty: Bool {
        enter == nil && exit == nil && loop == nil && rotation == nil && opacity == nil
          && (keyframes?.isEmpty ?? true) && (copies?.allSatisfy(\.isEmpty) ?? true)
      }
      public var hasSingleLine: Bool {
        enter?.kind == CaptionAnimations.singleLine || (copies?.contains { $0.hasSingleLine } ?? false)
      }
      public init(enter: TextMotion? = nil, exit: TextMotion? = nil, loop: TextMotion? = nil,
                  rotation: Double? = nil, opacity: Double? = nil, keyframes: [Keyframe]? = nil,
                  copies: [LineMotion]? = nil) {
        self.enter = enter; self.exit = exit; self.loop = loop
        self.rotation = rotation; self.opacity = opacity; self.keyframes = keyframes
        self.copies = copies
      }
      enum CodingKeys: String, CodingKey { case enter, exit, loop, rotation, opacity, keyframes, copies }
      public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enter = try? c.decodeIfPresent(TextMotion.self, forKey: .enter)
        exit = try? c.decodeIfPresent(TextMotion.self, forKey: .exit)
        loop = try? c.decodeIfPresent(TextMotion.self, forKey: .loop)
        rotation = try? c.decodeIfPresent(Double.self, forKey: .rotation)
        opacity = try? c.decodeIfPresent(Double.self, forKey: .opacity)
        if let rawKf = try? c.decodeIfPresent([Keyframe].self, forKey: .keyframes) {
          let tidy = Keyframes.tidy(rawKf)
          keyframes = tidy.isEmpty ? nil : tidy
        } else {
          keyframes = nil
        }
        copies = try? c.decodeIfPresent([LineMotion].self, forKey: .copies)
      }
    }
    public var enter: TextMotion?, exit: TextMotion?, loop: TextMotion?
    /// Every auto caption's resting rotation (degrees clockwise) and opacity (0…1), nil for 0° / 100%.
    public var rotation: Double?, opacity: Double?
    /// Per-caption animation, transform, and keyframe overrides from `captions.overrides`.
    public var overrides: [String: LineMotion]?
    /// Bilingual captions' second lines (`captions.translation`: CaptionTranslation), put on the caption items as they're
    /// drawn (va-caption-subs.js).
    public var translation: CaptionTranslation?
    /// Per-word caption highlights (`captions.highlights`: CaptionHighlights), put on picked words (va-caption-highlights.js).
    public var highlights: CaptionHighlights?
    /// Its place among everything drawn over the main track; nil: over everything, where auto captions always were.
    @LayerPlace public var layer: Int? = nil
    public var hasSingleLine: Bool {
      enter?.kind == CaptionAnimations.singleLine || (overrides?.values.contains { $0.hasSingleLine } ?? false)
    }
    public init(enter: TextMotion? = nil, exit: TextMotion? = nil, loop: TextMotion? = nil,
                rotation: Double? = nil, opacity: Double? = nil, overrides: [String: LineMotion]? = nil,
                translation: CaptionTranslation? = nil, highlights: CaptionHighlights? = nil, layer: Int? = nil) {
      self.enter = enter; self.exit = exit; self.loop = loop
      self.rotation = rotation; self.opacity = opacity; self.overrides = overrides
      self.translation = translation; self.highlights = highlights; self.layer = layer
    }
    enum CodingKeys: String, CodingKey { case enter, exit, loop, rotation, opacity, overrides, translation, highlights, layer }
    public init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      enter = try? c.decodeIfPresent(TextMotion.self, forKey: .enter)
      exit = try? c.decodeIfPresent(TextMotion.self, forKey: .exit)
      loop = try? c.decodeIfPresent(TextMotion.self, forKey: .loop)
      rotation = try? c.decodeIfPresent(Double.self, forKey: .rotation)
      opacity = try? c.decodeIfPresent(Double.self, forKey: .opacity)
      if let raw = try? c.decodeIfPresent([String: LineMotion].self, forKey: .overrides) {
        let kept = raw.filter { !$0.value.isEmpty }
        overrides = kept.isEmpty ? nil : kept
      } else {
        overrides = nil
      }
      translation = try? c.decodeIfPresent(CaptionTranslation.self, forKey: .translation)   // unreadable: no second lines
      highlights = try? c.decodeIfPresent(CaptionHighlights.self, forKey: .highlights)
      _layer = try c.decode(LayerPlace.self, forKey: .layer)
    }
  }
}
