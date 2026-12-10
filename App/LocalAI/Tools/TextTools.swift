// Edit Pilot's text tools (LocalToolGroups.swift). `manage_text` adds, restyles, animates or deletes one text in one
// undoable step, through the same TimelineCut setters the editor's Text panel uses (Templates, Styles, Effects, Bubbles,
// Fonts, Animations, Basic), so the preview and the Mac's render draw it alike; it saves no field the editor
// can't. `list_text_styles` lists what it takes: the In/Out/Loop animations, the fonts, the looks, the effects, the
// templates, the bubbles and its own presets. Every name it's given is checked against those lists, with the valid ones
// in the error, and common words for them ("typewriter", "handwritten", "pop in") are understood.
import CoreGraphics
import Foundation
import VideoAgentCore

extension LocalTimelineBridge {
  nonisolated static let textToolDefinitions: [[String: Any]] = [
    tool("manage_text", "Add, restyle, animate or delete a text on the timeline's Text lane in one undoable step, with everything the editor's Text panel can do: words (\\n for lines), font, size, colour, bold/italic/underline, spacing, curve, case, outline, glow, shadow, background box, fill opacity, moving fx, the bubbles, effects and templates list_text_styles has, place, rotate, opacity, blend, time and In/Out/Loop animations (typewriter, pop, fade, rise, letter by letter, particles…). action add (default without an index), update (by `index` from get_timeline_state.texts, or the selected text; only what you pass changes) or delete; get returns a text's full style. Positions are shares of the frame: x, y the text's middle (0.5, 0.5 the centre). Names are checked against list_text_styles (call it for the full catalogs). Use it for titles, lower thirds, callouts and styled words; caption speech with generate_captions instead.", properties: [
      "action": ["type": "string", "description": "add, update, delete or get (default: update with an index, else add)."],
      "index": ["type": "integer", "description": "0-based text index (get_timeline_state.texts) for update/delete/get; defaults to the selected text."],
      "text": ["type": "string", "description": "The words; \\n starts a new line."],
      "preset": ["type": "string", "description": "A starting look and place, each part overridable: title, subtitle, lower-third, caption (caption-like: white with a black outline, low), callout (black on a yellow tag), hook (big yellow outlined capitals)."],
      "card": ["type": "object", "description": "add only: makes it a title CARD, not just words over footage — a full-frame backdrop (a shape on the Stickers lane, same time as the text, fading in and out) drawn over the video and its overlays, with the text in front. {color?: \"#rrggbb\" (default #111111), opacity?: 0..1 (default 1; 0.6 lets the footage show through)}. Use it for any intro, outro or title card."],
      "template": ["type": "string", "description": "An editor Text template id (list_text_styles templates): its look, font, size and turn."],
      "style": ["type": "string", "description": "A one-tap look from Styles: none (plain), label, outline, shadow, ink-outline, paper-outline, double-outline, pop, drop, soft, white-glow, cyan-neon, pink-neon, white-tag, black-tag, yellow-tag."],
      "effect": ["type": "string", "description": "An Effects look id (list_text_styles effects, e.g. comic-flames, electric-glow, neon-pink, gold-3d, chrome), or none to take the look off."],
      "font": ["type": "string", "description": "A font family (list_text_styles fonts), or a kind: handwritten, script, marker, serif, mono, condensed, comic, rounded, bold, clean; default for the standard font."],
      "size": ["type": "number", "description": "Font size in px of the edit's frame (about 70 on a 1080-wide video); a value up to 1 is read as a share of the frame's width."],
      "color": ["type": "string", "description": "The letters' colour, \"#rrggbb\" or a plain name (white, yellow, red…)."],
      "fillOpacity": ["type": "number", "description": "How much of the letters' fill shows, 0..1 (0: hollow, only the outline/glow/shadow)."],
      "bold": ["type": "boolean"], "italic": ["type": "boolean"], "underline": ["type": "boolean"],
      "spacing": ["type": "number", "description": "Letter spacing, -10..100 (0 none)."],
      "lineSpacing": ["type": "number", "description": "Line spacing, -10..100 (0 none)."],
      "curve": ["type": "number", "description": "Arch each line bends round, degrees -360..360 (below 0 bends down; 0 off)."],
      "letterCase": ["type": "string", "description": "upper, lower or title (rewrites the words)."],
      "align": ["type": "string", "description": "left, center or right."],
      "outline": ["type": "number", "description": "Outline width as a share of the font size, 0.01..0.4 (0 takes it off; about 0.09 usual)."],
      "outlineColor": ["type": "string", "description": "Outline colour (default black)."],
      "glow": ["type": "number", "description": "Glow strength 0.05..1.2 (0 takes it off; about 0.3 usual)."],
      "glowColor": ["type": "string", "description": "Glow colour (default white)."],
      "glowStyle": ["type": "string", "description": "soft or rays (streaks fanning out)."],
      "shadow": ["type": "string", "description": "soft, drop (hard offset) or none."],
      "shadowColor": ["type": "string", "description": "Shadow colour (default black)."],
      "box": ["type": "string", "description": "A background box behind each line: its colour, or none."],
      "boxRadius": ["type": "number", "description": "The box's corner rounding 0..1."],
      "boxPadding": ["type": "number", "description": "The box's padding 0..1 of the font size."],
      "fx": ["type": "string", "description": "A moving look drawn every frame: flames, burning, electric or none."],
      "bubble": ["type": "string", "description": "A shape behind the words (list_text_styles bubbles: balloon, thought, burst, pill, tag, ribbon…) or none."],
      "bubbleFlip": ["type": "boolean", "description": "Mirror the bubble left to right."],
      "styleWords": ["type": "array", "items": ["type": "object"], "description": "Some words styled on their own: [{match: \"FREE\", all?: true, color?, scale? (0.2..5 times), bold?, italic?, underline?, font?, fillOpacity?}] (match is found case-insensitively in the words)."],
      "x": ["type": "number", "description": "The text's middle across, 0..1 of the frame's width."],
      "y": ["type": "number", "description": "The text's middle down, 0..1 of the frame's height (add: 0.5 by default)."],
      "position": ["type": "string", "description": "Shortcut for y (and align): top, upper-third, center, lower-third, bottom, optionally with -left/-right."],
      "rotate": ["type": "number", "description": "Degrees clockwise."],
      "opacity": ["type": "number", "description": "The whole text's opacity 0..1."],
      "blend": ["type": "string", "description": "normal, screen, multiply, overlay, darken, lighten, softLight, hardLight, colorBurn, colorDodge, linearBurn or difference."],
      "from": ["type": "number", "description": "Timeline start in seconds (add: the playhead)."],
      "to": ["type": "number", "description": "Timeline end in seconds."],
      "duration": ["type": "number", "description": "Seconds on screen when `to` isn't given (add: 3)."],
      "lasting": ["type": "boolean", "description": "true: on screen for the whole video."],
      "enter": ["type": "string", "description": "In animation (list_text_styles animations): fade, rise, drop, pop, zoom-in, type (typewriter), wave, random-pop, bounce, script-emerge, glitch… or none."],
      "exit": ["type": "string", "description": "Out animation (same kinds, played backwards) or none."],
      "loop": ["type": "string", "description": "While on screen: beat, tremble, flash, float, wobble, glow, wave, dance, bounce, rotate, scroll-up, neon-throb… or none."],
      "enterDuration": ["type": "number", "description": "Seconds for the In, 0.1..3 (default: the animation's own length)."],
      "exitDuration": ["type": "number", "description": "Seconds for the Out, 0.1..3."],
      "loopSpeed": ["type": "number", "description": "Loop speed 0.25..3 (1 as made)."],
      "keyframes": ["type": "array", "items": ["type": "object"], "description": "Advanced: [{t (seconds into the text), x?, y? (its middle, shares of the frame), size? (px), rotate?, opacity?, ease? (linear, easeIn, easeOut, ease, reboundOut…)}]; [] clears them."]
    ]),
    tool("list_text_styles", "The catalogs manage_text takes: In/Out/Loop text animations with short descriptions, fonts (the curated ones and the ones carried in the app; search with query), Styles looks and look options, Effects looks, Text templates, bubbles and manage_text's presets.", properties: [
      "category": ["type": "string", "description": "animations, fonts, looks, effects, templates, bubbles, presets or all (default all: everything but the long font and effect lists, which are summarised)."],
      "slot": ["type": "string", "description": "animations only: enter, exit or loop (default all three)."],
      "query": ["type": "string", "description": "Filter by words in the name or id (fonts: searches the whole library; also a kind such as script, serif, mono)."],
      "limit": ["type": "integer", "description": "Most entries per list (default 80, at most 400)."]
    ])
  ]

  static let textToolGuideline = "For any text on screen (titles, lower thirds, callouts, styled or animated words) use `manage_text`: one call adds or restyles a text with its font, look (outline, glow, shadow, box), typography and In/Out/Loop animations; `list_text_styles` names the animations, fonts, effects and templates. Check a styled title once with render_preview."

  func runTextTool(name: String, args: [String: Any], model: TimelineEditorModel, desktop: MacEditorState) async -> ToolOutcome? {
    switch name {
    case "manage_text": return await toolManageText(args: args, model: model)
    case "list_text_styles": return ToolOutcome(ok: true, text: Self.encodeJSON(Self.textStylesCatalog(args)), stepSummary: "Listed text styles")
    default: return nil
    }
  }

  // MARK: - manage_text

  /// A title card's backdrop: a full-frame square shape for the text's time, fading in and out, over the video and its
  /// overlays, with the text then brought in front of it (Arrange layers' Front).
  static func addCardBackdrop(_ card: [String: Any], behindText i: Int, in c: inout TimelineCut, frameW: Double, frameH: Double) {
    guard c.texts.indices.contains(i) else { return }
    let from = c.texts[i].from, to = c.texts[i].to
    let hex = (card["color"] as? String).flatMap { Graphics.color(hex: $0) == nil ? nil : $0 } ?? "#111111"
    guard let s = c.addShape(EditDocument.StickerShape(kind: "square", color: hex), at: from) else { return }
    let side = 1.04
    c.placeOverlay(s, x: 0.5, y: 0.5, size: side, rotate: 0)
    c.setShapeAspect(s, (side * frameW) / (side * frameH))
    c.trimOverlayEnd(s, to: to)
    if let op = doubleArg(card["opacity"]), op < 1 { c.setOverlayOpacity(s, max(0, op)) }
    c.setOverlayMotion(s, "enter", kind: "fade")
    c.setOverlayMotion(s, "exit", kind: "fade")
    c.arrangeLayer(.drawn(.text(i)), front: true, at: from + min(0.1, max(0, (to - from) / 2)))
  }

  private func toolManageText(args: [String: Any], model: TimelineEditorModel) async -> ToolOutcome {
    let index = Self.intArg(args["index"] ?? args["textIndex"])
    let given = Self.textString(args["action"])?.lowercased()
    let action = given ?? (index != nil ? "update" : args["text"] != nil || args["template"] != nil ? "add" : model.selectedText != nil ? "update" : "add")
    let frameW = max(1, model.cut.shape.width), frameH = max(1, model.cut.shape.height)
    func target() -> Int? {
      guard let i = index ?? model.selectedText, model.cut.texts.indices.contains(i) else { return nil }
      return i
    }
    func locked(_ c: TimelineCut, _ i: Int) -> Bool {          // (its row in `c`, the cut being changed)
      let rows = c.textRows, row = rows.indices.contains(i) ? min(rows[i], DesktopTrackLayout.maxCompactRows - 1) : 0
      return c.texts[i].caption != true && model.isRowLocked(.text, row: row)
    }
    model.pause()

    switch action {
    case "get", "read", "inspect":
      if index == nil && model.selectedText == nil {
        let all = model.cut.texts.indices.map { Self.textJSON(model.cut, $0, frameW: frameW, frameH: frameH) }
        return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "texts": all]), stepSummary: "Read \(all.count) text\(all.count == 1 ? "" : "s")")
      }
      guard let i = target() else { return Self.textFail("Specify a valid text `index` (get_timeline_state.texts).", "Read text failed") }
      return ToolOutcome(ok: true, text: Self.encodeJSON(Self.textJSON(model.cut, i, frameW: frameW, frameH: frameH).merging(["ok": true]) { a, _ in a }),
                         stepSummary: "Read text \(i + 1)")

    case "delete", "remove":
      guard let i = target() else { return Self.textFail("Specify a valid text `index` (get_timeline_state.texts).", "Delete text failed") }
      guard !locked(model.cut, i) else { return Self.textFail("That Text track is locked.", "Text track locked") }
      let words = Self.preview(model.cut.texts[i].lines)
      var deleted = false
      model.change("AI Edit: Delete text", remake: false) { c in deleted = c.deleteText(i); return deleted }
      if deleted { clampPlayheadAndSelection(model: model); model.redraw() }
      return ToolOutcome(ok: deleted, text: Self.encodeJSON(["ok": deleted, "action": "delete", "index": i]), stepSummary: deleted ? "Deleted text \"\(words)\"" : "Delete text failed")

    case "add", "update", "edit", "style", "change":
      let adding = action == "add"
      let edit: TextEdit
      do { edit = try Self.parseTextEdit(Self.withTextPreset(args, frameW: frameW)) } catch let e as TextToolError {
        return Self.textFail(e.message, adding ? "Add text failed" : "Update text failed")
      } catch { return Self.textFail("\(error)", "Text failed") }
      // a library font not on this Mac yet: fetched first, as the font list's tap does
      for name in edit.downloads {
        guard await FontDownloads.fetchText(name) else { return Self.textFail("Couldn't download the font \"\(name)\". Pick another (list_text_styles fonts) or try again.", "Font download failed") }
      }
      guard isActiveToolCallAuthorized(model: model) else { return Self.sessionRevokedOutcome("Session changed") }
      if adding {
        var lines = edit.lines
        if lines == nil, let id = edit.templateID, let words = CoverTemplate.named(id)?.words { lines = [words] }
        guard let lines, !TimelineCut.textLines(lines).isEmpty else {
          return Self.textFail("Provide `text` (the words to show).", "Add text failed")
        }
        let from = max(0, min(model.cut.videoLength, edit.from ?? model.time))
        let length = max(TimelineCut.shortest, edit.to.map { $0 - from } ?? edit.duration ?? TimelineCut.textLength)
        var made: Int?
        var wasLocked = false
        model.change("AI Edit: Add text", remake: false) { c in
          let before = c
          guard let i = c.addText(lines, size: model.newTextSize, top: Double(frameH) * 0.3, at: from, length: length) else { return false }
          if locked(c, i) { c = before; wasLocked = true; return false }
          c.setTextStyle(i, .plain)                       // the editor's first text: plain bold white, in the middle
          var e = edit
          e.lines = nil; e.from = nil; e.to = nil; e.duration = nil
          if e.y == nil && e.top == nil { e.y = 0.5 }
          Self.applyTextEdit(e, to: &c, i, frameW: frameW, frameH: frameH)
          if let card = args["card"] as? [String: Any] { Self.addCardBackdrop(card, behindText: i, in: &c, frameW: Double(frameW), frameH: Double(frameH)) }
          made = i
          return true
        }
        if wasLocked { return Self.textFail("The Text track the text would go on is locked.", "Text track locked") }
        guard let made, model.cut.texts.indices.contains(made) else {
          return Self.textFail("Couldn't add the text (the video may be too short).", "Add text failed")
        }
        model.selectOnly(text: made)
        model.redraw()
        let t = model.cut.texts[made]
        return ToolOutcome(ok: true, text: Self.encodeJSON(Self.textJSON(model.cut, made, frameW: frameW, frameH: frameH).merging(["ok": true, "action": "add"]) { a, _ in a }),
                           stepSummary: "Added text \"\(Self.preview(t.lines))\" at \(Self.fmt(t.from))s\(Self.motionSummary(t))")
      }
      guard let i = target() else { return Self.textFail("Specify a valid text `index` (get_timeline_state.texts), or select a text.", "Update text failed") }
      guard !locked(model.cut, i) else { return Self.textFail("That Text track is locked.", "Text track locked") }
      guard !edit.isEmpty else { return Self.textFail("Nothing to change: pass what to change (text, font, color, enter…).", "Nothing to change") }
      model.change("AI Edit: Style text", remake: false) { c in
        guard c.texts.indices.contains(i) else { return false }
        Self.applyTextEdit(edit, to: &c, i, frameW: frameW, frameH: frameH)
        return true
      }
      model.selectOnly(text: i)
      model.redraw()
      return ToolOutcome(ok: true, text: Self.encodeJSON(Self.textJSON(model.cut, i, frameW: frameW, frameH: frameH).merging(["ok": true, "action": "update"]) { a, _ in a }),
                         stepSummary: "Changed text \"\(Self.preview(model.cut.texts[i].lines))\"\(Self.motionSummary(model.cut.texts[i]))")

    default:
      return Self.textFail("Unknown action \"\(action)\". Use add, update, delete or get.", "Unknown text action")
    }
  }

  private static func textFail(_ message: String, _ summary: String) -> ToolOutcome { ToolOutcome(ok: false, text: message, stepSummary: summary) }
  private static func preview(_ lines: [String]) -> String {
    let s = lines.joined(separator: " ")
    return s.count > 28 ? String(s.prefix(27)) + "…" : s
  }
  private static func motionSummary(_ t: TimelineCut.TextItem) -> String {
    var parts: [String] = []
    if let m = t.enter, m != .off, let k = TextAnimations.moves.first(where: { $0.id == m.kind }) { parts.append("in: \(k.name)") }
    if let m = t.exit, m != .off, let k = TextAnimations.moves.first(where: { $0.id == m.kind }) { parts.append("out: \(TextAnimations.name(k, out: true))") }
    if let m = t.loop, m != .off, let k = TextAnimations.loops.first(where: { $0.id == m.kind }) { parts.append("loop: \(k.name)") }
    return parts.isEmpty ? "" : " (" + parts.joined(separator: ", ") + ")"
  }

  // MARK: - What a call asks for (checked, before anything changes)

  struct TextToolError: Error, Equatable { let message: String }

  /// An In, Out or Loop: its kind ("none" takes it off) and, if given, its length (In, Out: seconds) or speed (Loop).
  struct TextMotionChange: Equatable { var kind: String; var amount: Double? }

  struct TextWordStyle {
    var match: String
    var all = false
    var color: String?, scale: Double?, bold: Bool?, italic: Bool?, underline: Bool?, font: String??, fillOpacity: Double?
  }

  struct TextKeyframe {
    var t: Double
    var x: Double?, y: Double?, size: Double?, rotate: Double?, opacity: Double?
    var ease: String?
  }

  /// One manage_text call, checked: nil leaves a part as it is; a double optional's `.some(nil)` takes it off.
  struct TextEdit {
    var lines: [String]?
    var templateID: String?
    var styleID: String?
    var effectID: String?                 // "none": the look off
    var bubble: String??
    var bubbleFlip: Bool?
    var font: String??                    // .some(nil): the standard font
    var downloads: [String] = []          // library fonts to fetch before it's applied
    var size: Double?                     // px of the frame
    var color: String?
    var fillOpacity: Double?
    var outline: Double?, outlineColor: String?          // 0: off
    var glow: Double?, glowColor: String?, glowStyle: String??
    var shadow: [Double]?, shadowColor: String?          // []: off
    var box: String??, boxRadius: Double?, boxPadding: Double?
    var fx: String??
    var bold: Bool?, italic: Bool?, underline: Bool?
    var spacing: Double?, lineSpacing: Double?, curve: Double?
    var letterCase: String?
    var align: String?
    var words: [TextWordStyle] = []
    var opacity: Double?
    var blend: EditDocument.OverlayBlend??
    var from: Double?, to: Double?, duration: Double?, lasting: Bool?
    var enter: TextMotionChange?, exit: TextMotionChange?, loop: TextMotionChange?
    var x: Double?, y: Double?, top: Double?, rotate: Double?
    var keyframes: [TextKeyframe]?

    /// Any of the look's own parts (they make or change the text's richer look).
    var touchesLookParts: Bool {
      fillOpacity != nil || outline != nil || outlineColor != nil || glow != nil || glowColor != nil || glowStyle != nil
        || shadow != nil || shadowColor != nil || box != nil || boxRadius != nil || boxPadding != nil || fx != nil
    }
    var isEmpty: Bool {
      lines == nil && templateID == nil && styleID == nil && effectID == nil && bubble == nil && bubbleFlip == nil && font == nil
        && size == nil && color == nil && !touchesLookParts && bold == nil && italic == nil && underline == nil && spacing == nil
        && lineSpacing == nil && curve == nil && letterCase == nil && align == nil && words.isEmpty && opacity == nil && blend == nil
        && from == nil && to == nil && duration == nil && lasting == nil && enter == nil && exit == nil && loop == nil
        && x == nil && y == nil && top == nil && rotate == nil && keyframes == nil
    }
  }

  /// manage_text's presets: a look and a place to start from, each part overridable (sizes are shares of the frame's width).
  static let textPresets: [(id: String, about: String, args: [String: Any])] = [
    ("title", "big bold title in the upper middle, soft shadow, pops in and fades out",
     ["font": "Archivo Black", "size": 0.095, "y": 0.32, "style": "soft", "enter": "pop", "exit": "fade"]),
    ("subtitle", "smaller clean line under a title, soft shadow, fades in and out",
     ["font": "Inter", "size": 0.05, "y": 0.42, "style": "soft", "enter": "fade", "exit": "fade"]),
    ("lower-third", "name or label low on the left, white on a black tag, slides in from the left",
     ["font": "Montserrat", "size": 0.045, "y": 0.8, "align": "left", "style": "black-tag", "enter": "slide-left", "exit": "fade"]),
    ("caption", "caption-like words low in the frame, white with a black outline, no animation",
     ["font": "Montserrat", "size": 0.055, "y": 0.74, "style": "ink-outline", "enter": "none", "exit": "none"]),
    ("callout", "short note on a yellow tag, black words, pops in",
     ["font": "Poppins", "size": 0.05, "y": 0.25, "style": "yellow-tag", "enter": "pop", "exit": "fade"]),
    ("hook", "big yellow outlined capitals near the top for an opening hook, zooms in",
     ["font": "Anton", "size": 0.1, "y": 0.2, "style": "pop", "letterCase": "upper", "enter": "zoom-in", "exit": "fade"]),
  ]

  /// The call's arguments over its preset's (what it passes wins).
  static func withTextPreset(_ args: [String: Any], frameW: Int) -> [String: Any] {
    guard let raw = textString(args["preset"]) else { return args }
    let key = textKey(raw)
    let aliases = ["lower-thirds": "lower-third", "lowerthird": "lower-third", "name": "lower-third", "captions": "caption", "caption-like": "caption",
                   "subtitles": "subtitle", "headline": "title", "heading": "title", "note": "callout", "label": "callout", "tag": "callout"]
    guard let preset = textPresets.first(where: { $0.id == (aliases[key] ?? key) }) else { return args }
    var merged = preset.args
    if let share = doubleArg(merged["size"]) { merged["size"] = share * Double(frameW) }
    for (k, v) in args where k != "preset" { merged[k] = v }
    return merged
  }

  /// Reads a manage_text call into a TextEdit, checking every name and number against the editor's own lists.
  static func parseTextEdit(_ a: [String: Any]) throws -> TextEdit {
    var e = TextEdit()
    if let p = textString(a["preset"]) {      // (withTextPreset took a known one out)
      throw TextToolError(message: "Unknown preset \"\(p)\". Presets: \(textPresets.map(\.id).joined(separator: ", ")).")
    }
    if let v = a["text"] ?? a["words"] {
      if let s = v as? String { e.lines = s.replacingOccurrences(of: "\\n", with: "\n").components(separatedBy: .newlines) }
      else if let l = v as? [Any] { e.lines = l.compactMap { $0 as? String } }
      if let l = e.lines, TimelineCut.textLines(l).isEmpty { throw TextToolError(message: "`text` is empty.") }
    }
    if let t = textString(a["template"]) {
      guard let found = CoverTemplate.all.first(where: { textKey($0.id) == textKey(t) || textKey($0.name) == textKey(t) }) else {
        throw TextToolError(message: "Unknown template \"\(t)\". Templates: \(CoverTemplate.all.map(\.id).joined(separator: ", ")).")
      }
      e.templateID = found.id
    }
    if let s = textString(a["style"] ?? a["look"]) {
      let key = textKey(s) == "plain" ? "none" : textKey(s)
      guard let found = TextStripItem.all.first(where: { $0.id == key }) else {
        throw TextToolError(message: "Unknown style \"\(s)\". Styles: \(TextStripItem.all.map(\.id).joined(separator: ", ")).")
      }
      e.styleID = found.id
    }
    if let s = textString(a["effect"]) {
      let key = textKey(s)
      if ["none", "off", "remove"].contains(key) { e.effectID = "none" }
      else if let found = TextEffects.all.first(where: { $0.id == key }) { e.effectID = found.id }
      else {
        let near = TextEffects.all.map(\.id).filter { id in id.contains(key) || key.split(separator: "-").contains { w in w.count > 2 && id.contains(w) } }.prefix(12)
        throw TextToolError(message: "Unknown effect \"\(s)\".\(near.isEmpty ? "" : " Close: " + near.joined(separator: ", ") + ".") See list_text_styles effects.")
      }
    }
    if let s = textString(a["bubble"]) {
      let key = textKey(s)
      if ["none", "off", "remove"].contains(key) { e.bubble = .some(nil) }
      else if let d = Bubbles.designs.first(where: { $0.id == key || textKey($0.name) == key }) { e.bubble = .some(d.id) }
      else { throw TextToolError(message: "Unknown bubble \"\(s)\". Bubbles: none, \(Bubbles.designs.map(\.id).joined(separator: ", ")).") }
    }
    e.bubbleFlip = boolValue(a["bubbleFlip"])
    if let f = textString(a["font"]) {
      let r = try resolveTextFont(f)
      e.font = .some(r.name)
      if r.download, let n = r.name { e.downloads.append(n) }
    }
    if let s = doubleArg(a["size"]) {
      guard s > 0 else { throw TextToolError(message: "`size` must be above 0 (font px, or up to 1 as a share of the frame's width).") }
      e.size = s
    }
    e.color = try textColor(a["color"] ?? a["colorHex"] ?? a["fill"], "color")
    e.fillOpacity = try unit(a["fillOpacity"], "fillOpacity")
    e.outline = try lookAmount(a["outline"], "outline", usual: 0.09, range: 0.01...0.4)
    e.outlineColor = try textColor(a["outlineColor"], "outlineColor")
    e.glow = try lookAmount(a["glow"], "glow", usual: 0.3, range: 0.05...1.2)
    e.glowColor = try textColor(a["glowColor"], "glowColor")
    if let g = textString(a["glowStyle"]) {
      switch textKey(g) {
      case "rays", "rayed", "streaks": e.glowStyle = .some(Cover.Look.glowRays)
      case "soft", "halo", "none", "default": e.glowStyle = .some(nil)
      default: throw TextToolError(message: "glowStyle is soft or rays (got \"\(g)\").")
      }
    }
    e.shadow = try textShadow(a["shadow"])
    e.shadowColor = try textColor(a["shadowColor"], "shadowColor")
    if let v = a["box"] ?? a["background"] {
      if let on = v as? Bool { e.box = on ? .some("#000000") : .some(nil) }
      else if let s = textString(v), ["none", "off", "no", "false", "remove"].contains(textKey(s)) { e.box = .some(nil) }
      else if let c = try textColor(v, "box") { e.box = .some(c) }
    }
    e.boxRadius = try unit(a["boxRadius"], "boxRadius", percent: true)
    e.boxPadding = try unit(a["boxPadding"] ?? a["boxPad"], "boxPadding", percent: true)
    if let f = textString(a["fx"]) {
      let key = textKey(f)
      let fxs = ["flames": "flames", "flame": "flames", "fire": "flames", "burning": "burning", "burn": "burning", "electric": "electric", "lightning": "electric"]
      if ["none", "off", "remove"].contains(key) { e.fx = .some(nil) }
      else if let k = fxs[key] { e.fx = .some(k) }
      else { throw TextToolError(message: "fx is flames, burning, electric or none (got \"\(f)\").") }
    }
    e.bold = boolValue(a["bold"]); e.italic = boolValue(a["italic"]); e.underline = boolValue(a["underline"])
    e.spacing = try ranged(a["spacing"] ?? a["letterSpacing"], "spacing", -10...100)
    e.lineSpacing = try ranged(a["lineSpacing"], "lineSpacing", -10...100)
    e.curve = try ranged(a["curve"], "curve", -360...360)
    if let c = textString(a["letterCase"] ?? a["case"]) {
      switch textKey(c) {
      case "upper", "uppercase", "caps", "all-caps", "capitals": e.letterCase = "upper"
      case "lower", "lowercase": e.letterCase = "lower"
      case "title", "title-case", "capitalize", "capitalized": e.letterCase = "title"
      default: throw TextToolError(message: "letterCase is upper, lower or title (got \"\(c)\").")
      }
    }
    if let al = textString(a["align"]) {
      switch textKey(al) {
      case "left": e.align = "left"
      case "right": e.align = "right"
      case "center", "centre", "middle": e.align = "center"
      default: throw TextToolError(message: "align is left, center or right (got \"\(al)\").")
      }
    }
    if let list = a["styleWords"] as? [Any] {
      for item in list {
        guard let d = item as? [String: Any], let m = textString(d["match"] ?? d["words"] ?? d["text"]) else {
          throw TextToolError(message: "Each styleWords entry needs `match`: the words to style.")
        }
        var w = TextWordStyle(match: m)
        w.all = boolValue(d["all"]) ?? false
        w.color = try textColor(d["color"], "styleWords color")
        if let s = doubleArg(d["scale"]) { w.scale = min(5, max(0.2, s)) }
        w.bold = boolValue(d["bold"]); w.italic = boolValue(d["italic"]); w.underline = boolValue(d["underline"])
        w.fillOpacity = try unit(d["fillOpacity"], "styleWords fillOpacity")
        if let f = textString(d["font"]) {
          let r = try resolveTextFont(f)
          w.font = .some(r.name)
          if r.download, let n = r.name, !e.downloads.contains(n) { e.downloads.append(n) }
        }
        e.words.append(w)
      }
    }
    if let o = doubleArg(a["opacity"]) { e.opacity = o > 1 && o <= 100 ? o / 100 : min(1, max(0, o)) }
    if let b = textString(a["blend"]) {
      let key = b.lowercased().replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "-", with: "")
      if ["normal", "none", "off"].contains(key) { e.blend = .some(nil) }
      else if let mode = EditDocument.OverlayBlend.allCases.first(where: { $0.rawValue.lowercased() == key || $0.title.lowercased().replacingOccurrences(of: " ", with: "") == key }) { e.blend = .some(mode) }
      else { throw TextToolError(message: "Unknown blend \"\(b)\". Blends: normal, \(EditDocument.OverlayBlend.allCases.map(\.rawValue).joined(separator: ", ")).") }
    }
    e.from = doubleArg(a["from"] ?? a["start"]).map { max(0, $0) }
    e.to = doubleArg(a["to"] ?? a["end"])
    if let d = doubleArg(a["duration"]) {
      guard d > 0 else { throw TextToolError(message: "`duration` must be above 0 seconds.") }
      e.duration = d
    }
    if let f = e.from, let t = e.to, t <= f { throw TextToolError(message: "`to` must be after `from`.") }
    e.lasting = boolValue(a["lasting"] ?? a["wholeVideo"])
    e.enter = try textMotion(a["enter"] ?? a["in"], amount: a["enterDuration"], slot: .enter)
    e.exit = try textMotion(a["exit"] ?? a["out"], amount: a["exitDuration"], slot: .exit)
    e.loop = try textMotion(a["loop"], amount: a["loopSpeed"], slot: .loop)
    e.x = doubleArg(a["x"]).map { min(1.5, max(-0.5, $0)) }
    e.y = doubleArg(a["y"]).map { min(1.5, max(-0.5, $0)) }
    e.top = doubleArg(a["top"] ?? a["topFraction"]).map { min(1.5, max(-0.5, $0)) }
    if let p = textString(a["position"]) {
      let parts = Set(textKey(p).split(separator: "-").map(String.init))
      let k = textKey(p)
      if k.hasPrefix("upper-third") || k == "upper" { e.y = e.y ?? 0.3 }
      else if k.hasPrefix("lower-third") || k == "lower" { e.y = e.y ?? 0.75 }
      else if parts.contains("top") { e.y = e.y ?? 0.15 }
      else if parts.contains("bottom") { e.y = e.y ?? 0.85 }
      else if parts.contains("center") || parts.contains("centre") || parts.contains("middle") { e.y = e.y ?? 0.5 }
      else if !parts.contains("left") && !parts.contains("right") {
        throw TextToolError(message: "position is top, upper-third, center, lower-third or bottom, optionally with -left or -right (got \"\(p)\").")
      }
      if parts.contains("left") { e.align = e.align ?? "left" } else if parts.contains("right") { e.align = e.align ?? "right" }
    }
    e.rotate = doubleArg(a["rotate"] ?? a["rotation"]).map { min(360, max(-360, $0)) }
    if let list = a["keyframes"] as? [Any] {
      e.keyframes = try list.map { (item: Any) throws -> TextKeyframe in
        guard let d = item as? [String: Any], let t = doubleArg(d["t"] ?? d["time"]) else {
          throw TextToolError(message: "Each keyframe needs `t`: seconds into the text.")
        }
        var k = TextKeyframe(t: max(0, t))
        k.x = doubleArg(d["x"]); k.y = doubleArg(d["y"]); k.size = doubleArg(d["size"] ?? d["zoom"])
        k.rotate = doubleArg(d["rotate"]); k.opacity = doubleArg(d["opacity"]).map { min(1, max(0, $0)) }
        if let ease = textString(d["ease"]) {
          guard let kind = KeyframeCurves.presets.first(where: { $0.kind.lowercased() == ease.lowercased() || textKey($0.title) == textKey(ease) })?.kind else {
            throw TextToolError(message: "Unknown ease \"\(ease)\". Eases: \(KeyframeCurves.presets.map(\.kind).joined(separator: ", ")).")
          }
          k.ease = kind
        }
        return k
      }
    }
    return e
  }

  enum TextSlot { case enter, exit, loop }

  private static func textMotion(_ v: Any?, amount: Any?, slot: TextSlot) throws -> TextMotionChange? {
    var raw: String?, n = doubleArg(amount)
    if let d = v as? [String: Any] {                     // {kind, dur} or {kind, speed}, as the edit keeps it
      raw = textString(d["kind"]); n = n ?? doubleArg(d["dur"] ?? d["duration"] ?? d["speed"])
    } else if let b = v as? Bool, !b { raw = "none" }
    else { raw = textString(v) }
    guard let raw else {
      if n != nil { throw TextToolError(message: "Pass `\(slot == .enter ? "enter" : slot == .exit ? "exit" : "loop")` with its \(slot == .loop ? "speed" : "duration").") }
      return nil
    }
    guard let kind = resolveTextAnimation(raw, slot: slot) else {
      let list = slot == .loop ? TextAnimations.loops : TextAnimations.moves
      throw TextToolError(message: "Unknown \(slot == .enter ? "enter" : slot == .exit ? "exit" : "loop") animation \"\(raw)\". Use none or: \(list.map(\.id).joined(separator: ", ")).")
    }
    if let x = n { n = slot == .loop ? min(3, max(0.25, x)) : min(TextAnimations.longest, max(0.1, x)) }
    return TextMotionChange(kind: kind, amount: n)
  }

  private static func ranged(_ v: Any?, _ name: String, _ r: ClosedRange<Double>) throws -> Double? {
    guard v != nil else { return nil }
    guard let n = doubleArg(v) else { throw TextToolError(message: "`\(name)` must be a number (\(Int(r.lowerBound)) to \(Int(r.upperBound))).") }
    return min(r.upperBound, max(r.lowerBound, n))
  }

  /// 0…1 (a value past 1 up to 100 read as a percentage when `percent`).
  private static func unit(_ v: Any?, _ name: String, percent: Bool = true) throws -> Double? {
    guard v != nil else { return nil }
    guard let n = doubleArg(v) else { throw TextToolError(message: "`\(name)` must be a number from 0 to 1.") }
    return min(1, max(0, percent && n > 1 && n <= 100 ? n / 100 : n))
  }

  /// A look part's amount (em): a number (0 off; past 2 read as hundredths, as the panel's sliders show it), true for its
  /// usual one, false or "none" for off.
  private static func lookAmount(_ v: Any?, _ name: String, usual: Double, range: ClosedRange<Double>) throws -> Double? {
    guard let v else { return nil }
    if let n = doubleArg(v) {
      if n <= 0 { return 0 }
      return min(range.upperBound, max(range.lowerBound, n > 2 ? n / 100 : n))
    }
    if let b = boolValue(v) { return b ? usual : 0 }
    if let s = textString(v) {
      switch textKey(s) {
      case "none", "off", "remove": return 0
      case "thin": return range.lowerBound + (usual - range.lowerBound) / 2
      case "on", "yes", "normal", "default", "medium": return usual
      case "thick", "strong", "heavy": return min(range.upperBound, usual * 1.8)
      default: break
      }
    }
    throw TextToolError(message: "`\(name)` must be a number (\(range.lowerBound)…\(range.upperBound), 0 to take it off).")
  }

  private static func textShadow(_ v: Any?) throws -> [Double]? {
    guard let v else { return nil }
    if let b = boolValue(v) { return b ? [0, 0.05, 0.12] : [] }
    if let n = v as? [Any] {
      let xs = n.compactMap { doubleArg($0) }
      guard xs.count == 3 else { throw TextToolError(message: "`shadow` as numbers is [x, y, blur] in shares of the font size.") }
      return xs
    }
    if let d = v as? [String: Any] {
      return [doubleArg(d["x"]) ?? 0, doubleArg(d["y"]) ?? 0.05, doubleArg(d["blur"]) ?? 0.12]
    }
    if let s = textString(v) {
      switch textKey(s) {
      case "none", "off", "remove", "false": return []
      case "soft", "on", "true", "yes", "default": return [0, 0.05, 0.12]
      case "drop", "hard", "offset", "solid": return [0.06, 0.06, 0]
      case "long", "deep": return [0.1, 0.1, 0]
      case "glow", "diffuse": return [0, 0.03, 0.22]
      default: break
      }
    }
    throw TextToolError(message: "`shadow` is soft, drop or none (or [x, y, blur]).")
  }

  /// Plain colour names an AI (or a person) says, as "#rrggbb".
  static let textColorNames: [String: String] = [
    "white": "#ffffff", "black": "#000000", "red": "#ff3b30", "yellow": "#ffd60a", "gold": "#ffc300", "orange": "#ff9500",
    "green": "#34c759", "lime": "#a3ff12", "blue": "#0a84ff", "navy": "#1d3a8a", "cyan": "#22d3ee", "teal": "#14b8a6",
    "purple": "#bf5af2", "violet": "#8b5cf6", "pink": "#ff2d92", "magenta": "#ff00ff", "gray": "#8e8e93", "grey": "#8e8e93",
    "silver": "#c7c7cc", "brown": "#8b5a2b", "beige": "#f5f5dc", "cream": "#fff8e1", "maroon": "#800000", "mint": "#98ff98",
  ]

  /// "#rrggbb" (also "#rgb", "rrggbb" or a plain name), lower-cased; nil when not given.
  static func textColor(_ v: Any?, _ name: String) throws -> String? {
    guard let raw = textString(v) else { return nil }
    var s = raw.lowercased()
    if let named = textColorNames[s.replacingOccurrences(of: " ", with: "")] { return named }
    if !s.hasPrefix("#") { s = "#" + s }
    if s.count == 4 { s = "#" + s.dropFirst().map { "\($0)\($0)" }.joined() }
    guard Graphics.color(hex: s) != nil else { throw TextToolError(message: "`\(name)` must be \"#rrggbb\" or a colour name (got \"\(raw)\").") }
    return s
  }

  nonisolated static func textString(_ v: Any?) -> String? {
    guard let s = (v as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
    return s
  }

  nonisolated static func boolValue(_ v: Any?) -> Bool? {
    if let n = v as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue }
    if let b = v as? Bool { return b }
    if let s = v as? String {
      switch s.lowercased() { case "true", "yes", "on": return true; case "false", "no", "off": return false; default: return nil }
    }
    return nil
  }

  /// A name as the catalogs' ids are written: lower case, words joined by hyphens.
  nonisolated static func textKey(_ s: String) -> String {
    let words = s.lowercased().replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
      .split(whereSeparator: \.isWhitespace)
    return words.joined(separator: "-")
  }

  // MARK: Animations

  /// Everyday words for the animations, by slot, to the editor's ids.
  nonisolated static let textMoveAliases: [String: String] = [
    "typewriter": "type", "typing": "type", "type-on": "type", "typewrite": "type", "typed": "type", "type-writer": "type", "typewriter-effect": "type",
    "slide-up": "rise", "rise-up": "rise", "up": "rise", "move-up": "rise", "float-up": "rise",
    "slide-down": "drop", "fall": "drop", "down": "drop", "drop-down": "drop",
    "from-left": "slide-left", "slide-in-left": "slide-left", "left": "slide-left", "slide-from-left": "slide-left",
    "from-right": "slide-right", "slide-in-right": "slide-right", "right": "slide-right", "slide-from-right": "slide-right",
    "zoom": "zoom-in", "scale": "zoom-in", "scale-up": "zoom-in", "grow": "zoom-in",
    "pop-up": "pop", "popup": "pop", "punch": "pop",
    "letter-by-letter": "random-pop", "letters": "wave", "bounce-letters": "bounce",
    "burn": "flame", "fire": "flame", "disintegrate": "sand", "dust": "sand", "particles": "sand",
    "handwriting": "script-emerge", "write-on": "script-emerge", "write": "script-emerge", "writing": "script-emerge", "draw-on": "script-emerge", "handwritten": "script-emerge",
    "cursor": "dotty-cursor", "reveal": "wipe", "flicker": "flicker-in", "scramble": "random-type", "decode": "random-type",
    "shutter": "text-flash", "unfold": "cursor-unfold", "squeeze": "unstretched", "lightning": "electric",
    "stretch": "morph", "elastic": "morph", "warp": "morph", "morph-text": "morph",
  ]
  nonisolated static let textLoopAliases: [String: String] = [
    "pulse": "beat", "heartbeat": "beat", "beating": "beat", "throb": "beat", "pulsing": "beat",
    "shake": "tremble", "shaking": "tremble", "vibrate": "tremble", "jitter": "tremble",
    "hover": "float", "bob": "float", "floating": "float",
    "spin": "rotate", "spinning": "rotate", "rotating": "rotate",
    "blinking": "blink", "credits": "scroll-up", "scroll": "scroll-up", "rolling-credits": "scroll-up", "end-credits": "scroll-up",
    "neon": "neon-throb", "rainbow": "neon-throb", "glowing": "glow", "shine": "glow",
    "sway": "swing", "swaying": "swing", "wiggle": "wobble", "wobbly": "wobble", "dancing": "dance", "bouncing": "bounce",
    "waving": "wave", "wavy": "wave", "flashing": "flash", "strobe": "flash", "fire": "ablaze", "flames": "ablaze", "burning": "ablaze",
  ]

  /// The editor's id for an animation named `raw` in a slot ("none" takes it off), nil for one it doesn't have.
  nonisolated static func resolveTextAnimation(_ raw: String, slot: TextSlot) -> String? {
    let key = textKey(raw)
    if ["none", "off", "no", "remove", "nothing", "false"].contains(key) { return "none" }
    let list = slot == .loop ? TextAnimations.loops : TextAnimations.moves
    let aliases = slot == .loop ? textLoopAliases : textMoveAliases
    // an Out named in words as the Out slot shows it ("Zoom out" is zoom-in played backwards); an id as written stays itself
    let inWords = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() != key
    func find(_ k: String) -> String? {
      if slot == .exit, inWords, let hit = list.first(where: { TextAnimations.name($0, out: true) != $0.name && textKey(TextAnimations.name($0, out: true)) == k }) { return hit.id }
      if let hit = list.first(where: { $0.id == k }) { return hit.id }
      if let hit = list.first(where: { textKey(TextAnimations.name($0, out: slot == .exit)) == k || textKey($0.name) == k }) { return hit.id }
      if let a = aliases[k], list.contains(where: { $0.id == a }) { return a }
      return nil
    }
    if let hit = find(key) { return hit }
    // "pop in", "fade out", "bounce-in", "loop wobble": the slot's own word dropped
    for suffix in ["-in", "-out", "-on", "-off", "-loop", "-animation", "-effect"] where key.hasSuffix(suffix) {
      if let hit = find(String(key.dropLast(suffix.count))) { return hit }
    }
    for prefix in ["loop-", "in-", "out-"] where key.hasPrefix(prefix) {
      if let hit = find(String(key.dropFirst(prefix.count))) { return hit }
    }
    let matched = list.filter { TextAnimations.matches($0, query: raw, out: slot == .exit) }
    return matched.count == 1 ? matched[0].id : nil
  }

  /// A line on each animation for list_text_styles: what it looks like.
  nonisolated static let textAnimationNotes: [String: String] = [
    "fade": "fades in", "rise": "rises into place", "drop": "drops into place from above", "slide-left": "slides in from the left",
    "slide-right": "slides in from the right", "zoom-in": "grows in from small (as an exit: shrinks away)", "zoom-out": "shrinks in from big (as an exit: grows away)",
    "spin": "spins in", "blur": "comes into focus", "pop": "pops in with a quick overshoot", "type": "typewriter: typed on letter by letter",
    "wipe": "wiped on from the left", "wave": "letters ride in on a wave", "random-type": "typed in, the newest letters scrambled",
    "random-pop": "letters pop in in a random order", "bounce": "letters bounce in", "fly-out": "letters flip off their own way (best as an exit)",
    "mosaic": "written left to right, its head in glowing green blocks", "skid": "skids in from the left, leaning",
    "heart-skid": "written out behind a red heart skidding in", "shine": "a shine sweeps across as it fades in", "bouncy": "a hop, then down and away",
    "shiny-erase": "a shine sweeps across, the words gone behind it", "flicker-in": "each letter flickers on", "dotty-cursor": "typed behind a yellow cursor",
    "text-flash": "rapid shutter flicker-on", "cursor-unfold": "a cursor bar sweeps across unfolding the words", "toy-drop": "playful bouncy letter drop",
    "script-emerge": "smooth handwritten letter-by-letter write-on", "unstretched": "wide letters close in to normal spacing", "wipe-left": "uncovered from right to left",
    "morph": "letters stretch in one by one, out of shape and springing back",
    "type-1": "snappy character-by-character type-on", "spiral": "letters spiral in, turning", "spin-letters": "each letter spins off down and away (best as an exit)",
    "fall-apart": "letters drop out tumbling (best as an exit)", "open-out": "shown from the middle outwards (as an exit: closes in)",
    "dissolve": "comes in out of grain (as an exit: breaks up)", "shine-streak": "a bright streak, then stretched and flashed away (best as an exit)",
    "feather": "a white feather sweeps across, the words floating off (best as an exit)", "sand": "particles: sand (best as an exit)",
    "smoke": "particles: smoke", "dandelion": "particles: dandelion seeds", "cloud": "dissolves into cloud", "blow-away": "letters blown away",
    "golden-dust": "golden sandstorm", "petals": "sakura petals", "butterflies": "butterflies", "wisp": "a wisp of light", "spell": "a magic spell",
    "portal": "a glowing hoop", "flame": "burns in or out", "electric": "electric crackle", "sparks": "sparks fly", "electric-wipe": "an electric wiper",
    "glitch": "digital glitch", "sphere": "letters gather on a ball",
    // loops
    "beat": "pulses like a heartbeat", "tremble": "shakes", "flash": "flashes", "float": "floats up and down", "wobble": "wobbles", "glow": "glow pulses",
    "dance": "letters hop in changing colours", "rotate": "turns round", "twirl": "twirls", "flip": "flip flap", "scroll-up": "end credits: scrolls up past the frame",
    "orbit": "circles round a small orbit", "donut": "letters round a turning ring", "retro": "black and white, flickering", "chameleon": "glides glowing in changing colours",
    "blink": "fully off and on twice a second", "flicker": "letters blink out at random", "warning": "glowing orange letters going off and on",
    "see-saw": "tilts well over each way", "swing": "arched words swinging", "drunken": "sways, blurred, flashes of colour", "jiggle": "letters bob and tilt",
    "boil": "letters jitter as if hand-drawn", "twirl-letters": "each letter turns on its own", "random-fade": "letters fade out and back at random",
    "wave-across": "rides in on a wave from the left and out right", "circle": "letters round a turning circle", "ring": "letters round a tilted ring turning in depth",
    "neon-throb": "rainbow neon, glowing and throbbing", "font-change": "the font keeps changing", "ablaze": "on fire", "road": "a perspective crawl",
    "3d-scroller": "scrolls across a 3D plane", "starry": "stars twinkle round it", "trail": "a figure of eight, copies trailing", "pixel-bounce": "pixel bounce",
    "echo": "echoes", "page-turn": "page turns", "fold": "folds",
  ]

  // MARK: Fonts

  /// Kinds of font an ask names, to a face the app carries (so it needs no download).
  nonisolated static let textFontKinds: [String: String] = [
    "handwritten": "Caveat", "handwriting": "Caveat", "hand": "Caveat", "script": "Pacifico", "cursive": "Pacifico", "calligraphy": "Yellowtail",
    "marker": "Permanent Marker", "brush": "Permanent Marker", "serif": "Playfair Display", "elegant": "Playfair Display", "classy": "Instrument Serif",
    "mono": "Space Mono", "monospace": "Space Mono", "typewriter": "Space Mono", "code": "Space Mono",
    "condensed": "Anton", "impact": "Anton", "tall": "Bebas Neue", "comic": "Bangers", "cartoon": "Bangers",
    "rounded": "Lilita One", "bubbly": "Titan One", "bold": "Archivo Black", "heavy": "Archivo Black", "block": "Archivo Black",
    "clean": "Inter", "sans": "Inter", "sans-serif": "Inter", "modern": "Inter", "geometric": "Montserrat",
  ]

  /// The family a text can be set in for `raw` (nil: the standard font), and whether it has to be fetched first.
  static func resolveTextFont(_ raw: String) throws -> (name: String?, download: Bool) {
    let key = textKey(raw)
    if ["default", "standard", "system", "none", "normal"].contains(key) { return (nil, false) }
    func squash(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
    let want = squash(raw)
    if let f = Graphics.textFonts.first(where: { squash($0.name) == want }) { return (f.name == Graphics.textFonts[0].name ? nil : f.name, false) }
    if let f = CoverFonts.bundled.keys.first(where: { squash($0) == want }) { return (f, false) }
    if let f = MyFonts.shared.fonts.first(where: { squash($0.name) == want || squash($0.title) == want }) { return (f.name, false) }
    if let fam = FontDownloads.catalog?.families.first(where: { squash($0.name) == want }), !CoverFonts.hidden.contains(fam.name) {
      return (fam.name, !FontDownloads.hasText(fam.name))
    }
    if let kind = textFontKinds[key] ?? textFontKinds[key.replacingOccurrences(of: "-font", with: "")] { return (kind, false) }
    let near = textFontNames(matching: raw, limit: 10)
    throw TextToolError(message: "Unknown font \"\(raw)\".\(near.isEmpty ? "" : " Close: " + near.joined(separator: ", ") + ".") Search with list_text_styles category fonts, or name a kind: \(textFontKinds.keys.sorted().prefix(14).joined(separator: ", ")).")
  }

  /// Every family offered (as the font list offers them: ours, the app's, the person's own, the library, minus other
  /// companies' by name), with its kind.
  static func textFontRows() -> [(name: String, kind: String, here: Bool, group: String)] {
    var rows: [(name: String, kind: String, here: Bool, group: String)] = []
    var seen = Set<String>()
    for f in Graphics.textFonts where seen.insert(f.name).inserted { rows.append((f.name, "", true, "curated")) }
    for n in CoverFonts.trending where seen.insert(n).inserted { rows.append((n, RuntimeFonts.table[n]?.kind ?? "", true, "curated")) }
    for f in MyFonts.shared.fonts where seen.insert(f.name).inserted { rows.append((f.name, "mine", true, "mine")) }
    for n in CoverFonts.bundled.keys.sorted() where !CoverFonts.hidden.contains(n) && seen.insert(n).inserted {
      rows.append((n, RuntimeFonts.table[n]?.kind ?? "", true, "in the app"))
    }
    for fam in FontDownloads.catalog?.families ?? [] where !CoverFonts.hidden.contains(fam.name) && seen.insert(fam.name).inserted {
      rows.append((fam.name, fam.category, FontDownloads.hasText(fam.name), "library"))
    }
    return rows
  }

  static func textFontNames(matching q: String, limit: Int) -> [String] {
    let s = q.lowercased().trimmingCharacters(in: .whitespaces)
    guard !s.isEmpty else { return [] }
    return Array(textFontRows().filter { $0.name.lowercased().contains(s) || $0.kind.lowercased() == s }.map(\.name).prefix(limit))
  }

  // MARK: - Applying it (the editor's own setters)

  /// `e` on text `i`, through the setters the Text panel uses, in the panel's order: a template or a whole look first,
  /// then its parts, the type, the words' own styles, time, animations, and last its place (which needs its size).
  static func applyTextEdit(_ e: TextEdit, to c: inout TimelineCut, _ i: Int, frameW: Int, frameH: Int) {
    guard c.texts.indices.contains(i) else { return }
    let W = Double(frameW), H = Double(frameH)
    if let lines = e.lines { c.setText(i, lines: lines) }
    if let id = e.templateID, let t = CoverTemplate.named(id) {
      c.applyTextTemplate(i, id: t.id, look: t.look, font: t.font, size: t.size * W, rotate: t.rotate)
    }
    if let id = e.styleID, let item = TextStripItem.all.first(where: { $0.id == id }) {
      switch item.kind {
      case .none: c.setTextLook(i, nil); c.setTextStyle(i, .plain)
      case .label: c.setTextLook(i, nil); c.setTextStyle(i, .label)
      case .outline: c.setTextLook(i, nil); c.setTextStyle(i, .outline)
      case .shadow: c.setTextLook(i, nil); c.setTextStyle(i, .shadow)
      case .look(let l): c.setTextLook(i, l)
      }
    }
    if let id = e.effectID {
      if id == "none" { c.takeTextLookOff(i) } else if let fx = TextEffects.all.first(where: { $0.id == id }) { c.setTextEffect(i, fx.look) }
    }
    if let b = e.bubble {
      let ink = b.flatMap { id in Bubbles.designs.first { $0.id == id }?.ink }
      c.setTextBubble(i, b, flip: e.bubbleFlip, ink: e.color == nil ? ink : nil)
    } else if let flip = e.bubbleFlip, let b = c.texts[i].bubble {
      c.setTextBubble(i, b, flip: flip)
    }
    // the look's parts, as Styles' Text, Stroke, Glow, Background and Shadow set them (one look, made from what it is now)
    if e.touchesLookParts || (e.color != nil && c.texts[i].style == nil && c.texts[i].look == nil) || (e.color != nil && c.texts[i].look != nil) {
      c.changeTextLook(i) { l in
        if let color = e.color { l.fill = color; l.gradient = nil }
        if let f = e.fillOpacity { l.fillOpacity = f >= 0.995 ? nil : f }
        if let w = e.outline {
          if w <= 0 { l.outline = nil; l.outlineColor = nil; l.outline2 = nil; l.outline2Color = nil }
          else { l.outline = w; l.outlineColor = e.outlineColor ?? l.outlineColor ?? "#000000" }
        } else if let oc = e.outlineColor { l.outline = l.outline ?? 0.09; l.outlineColor = oc }
        if let g = e.glow {
          if g <= 0 { l.glow = nil; l.glowColor = nil; l.glowStyle = nil }
          else { l.glow = g; l.glowColor = e.glowColor ?? l.glowColor ?? "#ffffff" }
        } else if let gc = e.glowColor { l.glow = l.glow ?? 0.3; l.glowColor = gc }
        if let gs = e.glowStyle, e.glow.map({ $0 > 0 }) ?? true {
          l.glowStyle = gs
          if gs != nil { l.glow = l.glow ?? 0.3; l.glowColor = l.glowColor ?? "#ffffff" }
        }
        if let s = e.shadow {
          if s.isEmpty { l.shadow = nil; l.shadowColor = nil } else { l.shadow = s; l.shadowColor = e.shadowColor ?? l.shadowColor ?? "#000000" }
        } else if let sc = e.shadowColor { l.shadow = l.shadow ?? [0, 0.05, 0.12]; l.shadowColor = sc }
        if let b = e.box {
          if let b { l.box = b; l.boxRadius = l.boxRadius ?? 0.2; l.boxPad = l.boxPad ?? [0.3, 0.1]; l.boxEach = nil; l.boxColors = nil; l.boxPicture = nil }
          else { l.box = nil; l.boxRadius = nil; l.boxPad = nil; l.boxEach = nil; l.boxColors = nil; l.boxPicture = nil }
        }
        if l.box != nil {
          if let r = e.boxRadius { l.boxRadius = r }
          if let p = e.boxPadding { l.boxPad = [p, p / 3] }
        }
        if let fx = e.fx { l.fx = fx }
      }
    } else if let color = e.color {
      c.setTextColor(i, color)                          // a plain look: its words' colour (an outline or shadow kept)
    }
    if let f = e.font { c.setTextFont(i, f) }
    if let s = e.size { c.setTextSize(i, s <= 1 ? s * W : s) }
    if e.bold != nil || e.italic != nil || e.underline != nil || e.spacing != nil || e.lineSpacing != nil || e.curve != nil {
      c.setTypography(i) { ty in
        if let b = e.bold { ty.bold = b ? true : nil }
        if let b = e.italic { ty.italic = b ? true : nil }
        if let b = e.underline { ty.underline = b ? true : nil }
        if let s = e.spacing { ty.spacing = s.rounded() == 0 ? nil : s.rounded() }
        if let s = e.lineSpacing { ty.lineSpacing = s.rounded() == 0 ? nil : s.rounded() }
        if let s = e.curve { ty.curve = s.rounded() == 0 ? nil : s.rounded() }
        ty = ty.bounded
      }
    }
    if let a = e.align { c.setTextAlign(i, a) }
    if let k = e.letterCase { c.setTextCase(i, k) }
    for w in e.words {
      for r in textRanges(of: w.match, in: c.texts[i].lines, all: w.all) {
        let own = c.texts[i].font ?? Graphics.textFonts[0].name
        c.styleWords(i, r) { run in
          if let v = w.color { run.color = v }
          if let v = w.scale { run.scale = abs(v - 1) < 0.001 ? nil : v }
          if let v = w.bold { run.bold = v }
          if let v = w.italic { run.italic = v }
          if let v = w.underline { run.underline = v }
          if let v = w.fillOpacity { run.fillOpacity = v >= 0.995 ? nil : v }
          if let f = w.font { run.font = (f ?? Graphics.textFonts[0].name) == own ? nil : (f ?? Graphics.textFonts[0].name) }
        }
      }
    }
    if let o = e.opacity { c.setTextOpacity(i, o) }
    if let b = e.blend { c.setTextBlend(i, b) }
    // time
    if e.lasting == true { c.setTextLasting(i) }
    else {
      if let f = e.from { c.moveText(i, to: f) }
      if let t = e.to { c.trimTextEnd(i, to: t) } else if let d = e.duration { c.trimTextEnd(i, to: c.texts[i].from + d) }
    }
    applyTextMotions(e, to: &c, i)
    // place: its middle at x, y (shares of the frame), measured as it's now drawn
    if e.x != nil || e.y != nil || e.top != nil || e.rotate != nil {
      let t = c.texts[i]
      let b = Graphics.textBounds(TimelineCut.textBlock(t), frameW: frameW)
      var top = t.top, x = t.x ?? 0
      if let tp = e.top { top = tp * H } else if let y = e.y { top = y * H - b.height / 2 + (t.top - b.minY) }
      if let xs = e.x { x = xs * W - b.midX }
      c.placeText(i, size: t.size, top: top, x: x, rotate: e.rotate ?? t.rotate ?? 0)
    }
    if let kfs = e.keyframes {
      let t = c.texts[i]
      let b = Graphics.textBounds(TimelineCut.textBlock(t), frameW: frameW)
      let list: [EditDocument.Keyframe] = kfs.map { k in
        let size = k.size.map { $0 <= 1 ? $0 * W : $0 }.map { min(TimelineCut.keyframedTextSizes.upperBound, max(TimelineCut.keyframedTextSizes.lowerBound, $0)) }
        let grow = (size ?? t.size) / max(1, t.size)
        let y = k.y.map { $0 * H - b.height * grow / 2 + (t.top - b.minY) }
        let x = k.x.map { $0 * W - b.midX }
        return EditDocument.Keyframe(t: min(t.length, k.t), x: x, y: y, zoom: size, rotate: k.rotate, opacity: k.opacity, ease: k.ease.map { EditDocument.KeyframeEase(kind: $0) })
      }
      c.setTextKeyframes(i, list)
    }
  }

  /// In, Out and Loop, each fitted to the text as the Animations page fits a pick: its own length unless one's given,
  /// no longer than what the other leaves on screen.
  private static func applyTextMotions(_ e: TextEdit, to c: inout TimelineCut, _ i: Int) {
    let t = c.texts[i], len = t.length, delay = t.delay ?? 0
    func live(_ m: EditDocument.TextMotion?) -> EditDocument.TextMotion? { m == nil || m == .off ? nil : m }
    var enter = live(t.enter), exit = live(t.exit)
    if let m = e.enter {
      enter = m.kind == "none" ? nil : EditDocument.TextMotion(kind: m.kind, dur: m.amount ?? (m.kind == t.enter?.kind ? t.enter?.dur : nil)
        ?? TextAnimations.startLength(m.kind, out: false, textLength: len, delay: delay, beside: e.exit == nil ? exit : nil))
    }
    if let m = e.exit {
      exit = m.kind == "none" ? nil : EditDocument.TextMotion(kind: m.kind, dur: m.amount ?? (m.kind == t.exit?.kind ? t.exit?.dur : nil)
        ?? TextAnimations.startLength(m.kind, out: true, textLength: len, delay: delay, beside: enter))
    }
    // the two together no longer than the text is on screen
    let room = max(0.2, len - delay)
    if var en = enter, var ex = exit, (en.dur ?? 0) + (ex.dur ?? 0) > room {
      let k = room / ((en.dur ?? 0) + (ex.dur ?? 0))
      en.dur = max(0.1, ((en.dur ?? 0) * k * 100).rounded(.down) / 100); ex.dur = max(0.1, ((ex.dur ?? 0) * k * 100).rounded(.down) / 100)
      enter = en; exit = ex
    } else if var en = enter, (en.dur ?? 0) > room { en.dur = room; enter = en }
    else if var ex = exit, (ex.dur ?? 0) > room { ex.dur = room; exit = ex }
    if e.enter != nil || (e.exit != nil && enter != live(t.enter)) { c.setTextMotion(i, enter: .some(enter ?? .off)) }
    if e.exit != nil || (e.enter != nil && exit != live(t.exit)) { c.setTextMotion(i, exit: .some(exit ?? .off)) }
    if let m = e.loop {
      if m.kind == "none" { c.setTextMotion(i, loop: .some(nil)) }
      else { c.setTextMotion(i, loop: .some(EditDocument.TextMotion(kind: m.kind, speed: m.amount ?? (m.kind == t.loop?.kind ? t.loop?.speed : nil) ?? 1))) }
    }
  }

  /// Where `match` is in a text's lines joined with a new line (character counts, as styleWords takes them): the first,
  /// or every one.
  static func textRanges(of match: String, in lines: [String], all: Bool) -> [Range<Int>] {
    let joined = lines.joined(separator: "\n")
    var out: [Range<Int>] = []
    var from = joined.startIndex
    while from < joined.endIndex, let r = joined.range(of: match, options: [.caseInsensitive], range: from..<joined.endIndex) {
      let a = joined.distance(from: joined.startIndex, to: r.lowerBound), b = joined.distance(from: joined.startIndex, to: r.upperBound)
      if b > a { out.append(a..<b) }
      if !all { break }
      from = r.upperBound
    }
    return out
  }

  // MARK: - What a text is, as manage_text speaks of it

  static func textJSON(_ c: TimelineCut, _ i: Int, frameW: Int, frameH: Int) -> [String: Any] {
    let t = c.texts[i], W = Double(frameW), H = Double(frameH)
    let b = Graphics.textBounds(TimelineCut.textBlock(t), frameW: frameW)
    var d: [String: Any] = [
      "index": i, "text": t.lines.joined(separator: "\n"), "from": round3(t.from), "to": round3(t.to), "duration": round3(t.length),
      "size": round3(t.size), "font": t.font ?? Graphics.textFonts[0].name, "align": t.align ?? "center",
      "x": round3((b.midX + (t.x ?? 0)) / W), "y": round3(b.midY / H), "width": round3(b.width / W), "height": round3(b.height / H),
      "opacity": round3(t.opacity ?? 1),
    ]
    if let r = t.rotate { d["rotate"] = round3(r) }
    if let s = t.style { d["style"] = s } else if t.look == nil { d["style"] = "label" }
    if let col = t.color { d["color"] = col }
    if let tp = t.template { d["template"] = tp }
    if let bu = t.bubble { d["bubble"] = bu }
    if let bl = t.blend { d["blend"] = bl }
    if t.lasting == true { d["lasting"] = true }
    if t.caption == true { d["caption"] = true }
    if let l = t.look {
      var look: [String: Any] = [:]
      if let v = l.fill { look["fill"] = v }
      if let v = l.gradient { look["gradient"] = v }
      if let v = l.fillOpacity { look["fillOpacity"] = round3(v) }
      if let v = l.outline { look["outline"] = round3(v); look["outlineColor"] = l.outlineColor ?? "#000000" }
      if let v = l.glow { look["glow"] = round3(v); look["glowColor"] = l.glowColor ?? "#ffffff"; if let s = l.glowStyle { look["glowStyle"] = s } }
      if let v = l.shadow { look["shadow"] = v.map { round3($0) }; look["shadowColor"] = l.shadowColor ?? "#000000" }
      if let v = l.box { look["box"] = v; if let r = l.boxRadius { look["boxRadius"] = round3(r) } }
      if let v = l.fx { look["fx"] = v }
      if l.depth != nil { look["depth"] = true }
      if l.sparkle != nil { look["sparkle"] = true }
      if let effect = TextEffects.all.first(where: { $0.look == l }) { look["effect"] = effect.id }
      d["look"] = look
    }
    if let ty = t.typography {
      var type: [String: Any] = [:]
      if ty.bold == true { type["bold"] = true }
      if ty.italic == true { type["italic"] = true }
      if ty.underline == true { type["underline"] = true }
      if let v = ty.spacing { type["spacing"] = v }
      if let v = ty.lineSpacing { type["lineSpacing"] = v }
      if let v = ty.curve { type["curve"] = v }
      if let runs = ty.runs, !runs.isEmpty { type["styledRuns"] = runs.count }
      if !type.isEmpty { d["typography"] = type }
    }
    func motion(_ m: EditDocument.TextMotion?, loop: Bool) -> Any? {
      guard let m, m != .off else { return nil }
      return loop ? ["kind": m.kind, "speed": round3(m.speed ?? 1)] as [String: Any] : ["kind": m.kind, "duration": round3(m.dur ?? TextAnimations.defaultDuration)] as [String: Any]
    }
    d["enter"] = motion(t.enter, loop: false) ?? (t.enter == nil ? "rise (an older text's default)" : "none")
    d["exit"] = motion(t.exit, loop: false) ?? (t.exit == nil ? "fade (an older text's default)" : "none")
    d["loop"] = motion(t.loop, loop: true) ?? "none"
    if !t.keyframes.isEmpty { d["keyframes"] = t.keyframes.count }
    return d
  }

  // MARK: - list_text_styles

  static func textStylesCatalog(_ args: [String: Any]) -> [String: Any] {
    let category = textKey(textString(args["category"]) ?? "all")
    let q = textString(args["query"])?.lowercased()
    let limit = max(1, min(400, intArg(args["limit"]) ?? 80))
    func hit(_ parts: String...) -> Bool { q.map { q in parts.contains { $0.lowercased().contains(q) } } ?? true }
    var out: [String: Any] = ["units": "size: font px of the edit's frame; x, y: the text's middle as shares of the frame; outline, glow, shadow, box padding: shares of the font size"]

    func animations(_ slot: TextSlot) -> [[String: Any]] {
      let list = slot == .loop ? TextAnimations.loops : TextAnimations.moves
      return list.filter { hit($0.id, $0.name, textAnimationNotes[$0.id] ?? "") }.prefix(limit).map { k -> [String: Any] in
        var d: [String: Any] = ["id": k.id, "name": TextAnimations.name(k, out: slot == .exit)]
        if let n = textAnimationNotes[k.id] { d["about"] = n }
        if slot == .loop ? TextAnimations.letterLoops.contains(k.id) : TextAnimations.letterMoves.contains(k.id) { d["letterByLetter"] = true }
        if slot != .loop, let s = TextAnimations.startIns[k.id] { d["length"] = s }
        return d
      }
    }
    let all = category == "all"
    if all || category.hasPrefix("animation") {
      let slot = textString(args["slot"]).map(textKey)
      var a: [String: Any] = ["note": "An exit is its enter played backwards; durations 0.1–3 s (enterDuration, exitDuration), loop speed 0.25–3. Common words work too: typewriter → type, pop in → pop, pulse → beat, shake → tremble."]
      if slot == nil || slot == "enter" || slot == "in" { a["enter"] = animations(.enter) }
      if slot == nil || slot == "exit" || slot == "out" { a["exit"] = slot == nil ? "the same kinds as enter" as Any : animations(.exit) as Any }
      if slot == nil || slot == "loop" { a["loop"] = animations(.loop) }
      out["animations"] = a
    }
    if all || category.hasPrefix("font") {
      let rows = textFontRows()
      if let q, !q.isEmpty {
        let found = rows.filter { $0.name.lowercased().contains(q) || $0.kind.lowercased() == q || (q == "handwritten" && $0.kind == "script") }
        out["fonts"] = found.prefix(limit).map { r -> [String: Any] in
          var d: [String: Any] = ["name": r.name, "group": r.group]
          if !r.kind.isEmpty { d["kind"] = r.kind }
          if !r.here { d["downloadsFirst"] = true }
          return d
        }
        out["fontMatches"] = found.count
      } else {
        out["fonts"] = [
          "curated": rows.filter { $0.group == "curated" }.map(\.name),
          "yourOwn": rows.filter { $0.group == "mine" }.map(\.name),
          "inTheApp": rows.filter { $0.group == "in the app" }.prefix(all ? 60 : limit).map { $0.kind.isEmpty ? $0.name : "\($0.name) (\($0.kind))" },
          "libraryCount": rows.filter { $0.group == "library" }.count,
          "kinds": textFontKinds.sorted { $0.key < $1.key }.map { "\($0.key) → \($0.value)" },
          "note": "The standard font is \(Graphics.textFonts[0].name). Search with query (a name, or a kind: sans, serif, script, headline, mono, decorative, handwritten).",
        ] as [String: Any]
      }
    }
    if all || category.hasPrefix("look") || category.hasPrefix("style") {
      out["looks"] = [
        "styles": TextStripItem.all.map(\.id).filter { hit($0) },
        "parts": "color (letters), fillOpacity, outline + outlineColor, glow + glowColor + glowStyle (soft, rays), shadow (soft, drop, none) + shadowColor, box (colour behind each line) + boxRadius + boxPadding, fx (flames, burning, electric), bold, italic, underline, spacing, lineSpacing, curve, letterCase, align, opacity, blend, styleWords",
        "blends": ["normal"] + EditDocument.OverlayBlend.allCases.map(\.rawValue),
      ] as [String: Any]
    }
    if all || category.hasPrefix("effect") {
      let ids = TextEffects.all.map(\.id).filter { hit($0) }
      let moving = TextEffects.moving.map(\.id)
      out["effects"] = ["moving": moving, "count": ids.count, "ids": Array(ids.prefix(all ? 40 : limit)),
                        "note": "Effects are whole looks (fill, outlines, shadows, glows, 3D, textures); pass one as `effect`, then change parts on top. Filter with query (a colour, neon, 3d, glow, outline, gold…)."] as [String: Any]
    }
    if all || category.hasPrefix("template") {
      out["templates"] = CoverTemplate.all.filter { hit($0.id, $0.name, $0.words ?? "") }.map { t -> [String: Any] in
        var d: [String: Any] = ["id": t.id, "name": t.name]
        if let w = t.words { d["words"] = w }
        if let f = t.font { d["font"] = f }
        return d
      }
    }
    if all || category.hasPrefix("bubble") {
      out["bubbles"] = Bubbles.designs.filter { hit($0.id, $0.name) }.map { ["id": $0.id, "name": $0.name] }
    }
    if all || category.hasPrefix("preset") {
      out["presets"] = textPresets.filter { hit($0.id, $0.about) }.map { ["id": $0.id, "about": $0.about] }
    }
    if out.count == 1 {
      out["error"] = "Unknown category \"\(category)\". Use animations, fonts, looks, effects, templates, bubbles, presets or all."
    }
    return out
  }
}
