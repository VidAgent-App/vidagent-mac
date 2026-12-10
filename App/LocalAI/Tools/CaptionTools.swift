// Edit Pilot's caption look tool (LocalToolGroups.swift): the captions' style, colours, font, size and case, as the Mac
// inspector's caption Style tab sets them (TimelineEditorModel.styleCaptions and lookCaptions: `captions.style`,
// `captions.appearance`, `captions.size`, or one line's own override), so they're drawn the same in the preview and the
// Mac's save.
import Foundation
import VideoAgentCore

extension LocalTimelineBridge {
  nonisolated static let captionToolDefinitions: [[String: Any]] = [
    tool("style_captions", "Change how the captions look, as the caption Style tab does (one undo step): `style` (a caption style id or name, e.g. bold, clean, minimal, hype; list:true names them), colours (`textColor` the words, `highlightColor` the word being said or keywords, `backgroundColor` the box behind them or \"none\", `outlineColor`), `font` (a family from list:true), `bold`, `italic`, `uppercase`, `size` (px of a 1080-wide frame, about 40–120). Every caption by default; `from`/`to` (timeline seconds) restyles only the lines showing then. Colours are \"#rrggbb\" or a plain name (yellow, white, red…). Make captions first with generate_captions.", properties: [
      "list": ["type": "boolean", "description": "Only list the caption styles, the fonts and the colours the current style can change."],
      "style": ["type": "string"],
      "textColor": ["type": "string"],
      "highlightColor": ["type": "string"],
      "backgroundColor": ["type": "string", "description": "\"#rrggbb\", a name, or \"none\" for no box."],
      "outlineColor": ["type": "string"],
      "font": ["type": "string"],
      "bold": ["type": "boolean"],
      "italic": ["type": "boolean"],
      "uppercase": ["type": "boolean"],
      "size": ["type": "number"],
      "from": ["type": "number"],
      "to": ["type": "number"]
    ]),
  ]

  /// What the AI is told about captions: restyling with `style_captions` only when this build has caption styles.
  static var captionToolGuideline: String {
    Offered.captionStyles
      ? "Caption looks (a colour, a font, bigger, all caps, another caption style): `style_captions` after `generate_captions`; never type captions as texts."
      : "Captions: `generate_captions` makes plain captions from the speech. They are texts on the timeline (get_timeline_state.texts), so change their look with `manage_text`."
  }

  func runCaptionTool(name: String, args: [String: Any], model: TimelineEditorModel, desktop: MacEditorState) async -> ToolOutcome? {
    switch name {
    case "style_captions": return toolStyleCaptions(args: args, model: model)
    default: return nil
    }
  }

  /// "#ffd400", "ffd400", "#fd0" or a plain colour name as "#RRGGBB"; nil for anything else.
  nonisolated static func captionHex(_ raw: String) -> String? {
    let s = raw.trimmingCharacters(in: .whitespaces).lowercased()
    let names = ["yellow": "#FFD400", "white": "#FFFFFF", "black": "#000000", "red": "#FF3B30", "green": "#34C759", "blue": "#0A84FF",
                 "orange": "#FF9500", "pink": "#FF2D92", "purple": "#AF52DE", "cyan": "#32D2F5", "lime": "#B6F500", "gold": "#FFC300",
                 "grey": "#8E8E93", "gray": "#8E8E93", "teal": "#30B0C7", "magenta": "#FF00FF"]
    if let n = names[s] { return n }
    var h = s.hasPrefix("#") ? String(s.dropFirst()) : s
    if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }
    guard h.count == 6, h.allSatisfy(\.isHexDigit) else { return nil }
    return "#" + h.uppercased()
  }

  private func toolStyleCaptions(args: [String: Any], model: TimelineEditorModel) -> ToolOutcome {
    model.pause()
    let current = model.cut.captionEdits.style
    let styles = CaptionStyle.all
    if (args["list"] as? Bool) == true {
      var out: [String: Any] = [
        "styles": styles.map { ["id": $0.id, "name": $0.name, "group": $0.group] },
        "fonts": model.captionFonts.map(\.family),
      ]
      if let current {
        out["current"] = current
        out["colors"] = model.captionColors(current).map { ["key": $0.key, "label": $0.label, "value": $0.value] }
      }
      return ToolOutcome(ok: true, text: Self.encodeJSON(out), stepSummary: "Listed caption styles")
    }
    guard current != nil, !model.captionLines.isEmpty else {
      return ToolOutcome(ok: false, text: "The video has no captions yet: make them with generate_captions first.", stepSummary: "No captions")
    }
    // which lines: all, or those showing in a range
    let from = Self.doubleArg(args["from"]), to = Self.doubleArg(args["to"])
    let all = from == nil && to == nil
    let keys = all ? model.captionLines.map(\.key)
      : model.captionLines.filter { $0.end > (from ?? 0) && $0.start < (to ?? .infinity) }.map(\.key)
    guard !keys.isEmpty else { return ToolOutcome(ok: false, text: "No caption shows between those times.", stepSummary: "No captions there") }

    var changed: [String] = []
    if let raw = (args["style"] as? String)?.trimmingCharacters(in: .whitespaces), !raw.isEmpty {
      guard let s = styles.first(where: { $0.id.lowercased() == raw.lowercased() || $0.name.lowercased() == raw.lowercased() }) else {
        let near = styles.filter { $0.name.lowercased().contains(raw.lowercased()) || $0.id.contains(raw.lowercased()) }.prefix(8).map(\.id)
        return ToolOutcome(ok: false, text: "No caption style \"\(raw)\".\(near.isEmpty ? " list:true names them." : " Close: \(near.joined(separator: ", ")).")", stepSummary: "Unknown caption style")
      }
      model.styleCaptions(keys, s.id, all: all)
      changed.append("style \(s.name)")
    }
    var look: [String: Any] = [:]
    for (arg, key) in [("textColor", "textColor"), ("highlightColor", "activeColor"), ("backgroundColor", "backgroundColor"), ("outlineColor", "outlineColor")] {
      guard let raw = args[arg] as? String, !raw.isEmpty else { continue }
      if key == "backgroundColor", ["none", "off", "transparent", "no"].contains(raw.lowercased()) { look[key] = "transparent"; changed.append("no box"); continue }
      guard let hex = Self.captionHex(raw) else {
        return ToolOutcome(ok: false, text: "`\(arg)` \"\(raw)\" isn't a colour: use \"#rrggbb\" or a name like yellow.", stepSummary: "Invalid colour")
      }
      look[key] = hex
      changed.append("\(arg) \(hex)")
    }
    if let raw = (args["font"] as? String)?.trimmingCharacters(in: .whitespaces), !raw.isEmpty {
      guard let f = model.captionFonts.first(where: { $0.family.lowercased() == raw.lowercased() })
              ?? model.captionFonts.first(where: { $0.family.lowercased().contains(raw.lowercased()) }) else {
        return ToolOutcome(ok: false, text: "No caption font \"\(raw)\"; list:true names them.", stepSummary: "Unknown font")
      }
      look["fontFamily"] = f.family
      look["fontWeight"] = f.weight
      changed.append("font \(f.family)")
    }
    if let bold = args["bold"] as? Bool {
      // a weight goes with its font (the runtime draws no caption for a weight without one): the font asked for or the
      // captions' own, at its heaviest (or regular) weight
      let line = model.captionLines.first { keys.contains($0.key) }
      let family: String? = (look["fontFamily"] as? String) ?? (line?.appearance["fontFamily"] as? String)
      if let f = model.captionFonts.first(where: { $0.family == family }) {
        let weights = f.weights.isEmpty ? [f.weight] : f.weights
        look["fontFamily"] = f.family
        look["fontWeight"] = bold ? (weights.max() ?? f.weight) : (weights.min { abs($0 - 400) < abs($1 - 400) } ?? f.weight)
        changed.append(bold ? "bold" : "not bold")
      } else {
        changed.append(bold ? "bold (the style's own weight; pick a font to change it)" : "weight unchanged")
      }
    }
    if let italic = args["italic"] as? Bool { look["italic"] = italic; changed.append(italic ? "italic" : "not italic") }
    if let upper = args["uppercase"] as? Bool { look["case"] = upper ? "upper" as Any : NSNull(); changed.append(upper ? "all caps" : "as said") }
    let size = Self.doubleArg(args["size"]).map { min(240, max(16, $0)) }
    if let size { changed.append("size \(Int(size))") }
    let linesBefore = model.captionLines.count
    let undoBefore = model.undo.count
    if !look.isEmpty || size != nil { model.lookCaptions(keys, change: look, size: size, all: all) }
    // a look the runtime can't draw leaves no captions at all: take it back rather than leave them gone
    if linesBefore > 0, model.captionLines.isEmpty {
      while model.undo.count > undoBefore { model.undoLast() }
      return ToolOutcome(ok: false, text: "That look (\(changed.joined(separator: ", "))) left the captions undrawable, so it was taken back. Try another font or colour (list:true).", stepSummary: "Caption look taken back")
    }
    guard !changed.isEmpty else {
      return ToolOutcome(ok: false, text: "Say what to change: style, textColor, highlightColor, backgroundColor, outlineColor, font, bold, italic, uppercase or size.", stepSummary: "Nothing to change")
    }
    model.redraw()
    let sample = model.captionLines.first { keys.contains($0.key) }
    var out: [String: Any] = ["ok": true, "lines": keys.count, "changed": changed, "style": model.cut.captionEdits.style ?? ""]
    if let sample { out["look"] = sample.appearance.filter { ["textColor", "activeColor", "backgroundColor", "outlineColor", "fontFamily", "fontWeight", "italic", "case"].contains($0.key) } }
    return ToolOutcome(ok: true, text: Self.encodeJSON(out), stepSummary: "Captions: \(changed.joined(separator: ", "))")
  }
}
