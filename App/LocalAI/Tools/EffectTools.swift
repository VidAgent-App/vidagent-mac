// Edit Pilot's effect tools (LocalToolGroups.swift): the editor's video effects (the effects lane, a clip's or an
// overlay's own effect) and its filters (the filter lane, a clip's or an overlay's own filter), each made with the same
// TimelineCut functions the Effects and Filters panels use, so the preview and the Mac renderer agree.
//   list_effects / list_filters read the app's own catalogs (CreatorEffects.offered, Filters.all and the person's looks)
// and what's on the video now, by the indexes apply_effect, remove_effect and apply_filter take.
import Foundation
import VideoAgentCore

extension LocalTimelineBridge {
  nonisolated static let effectToolDefinitions: [[String: Any]] = [
    tool("list_effects", "List the editor's video effects (the Effects panel: shake, flash, glitch, zoom blur, VHS, light leaks, openings, the creator effects …) with each one's id, name, category, what it looks like and its adjustable params, and the effects already on the video (`applied`, with the indexes remove_effect and apply_effect take). Search with plain words (\"shake\", \"glitch\", \"black and white\", \"vhs\", \"zoom\").", properties: [
      "query": ["type": "string", "description": "Words to search names, categories and what people call them (e.g. \"shake\", \"glitch\", \"vhs\", \"flash\")."],
      "category": ["type": "string", "description": "Only this category (e.g. Trending, Motion, Glitch, Retro, Light, Basic, Openings)."],
      "id": ["type": "string", "description": "One effect's full entry by its id or name."],
      "appliedOnly": ["type": "boolean", "description": "Only what's on the video now."],
      "limit": ["type": "integer", "description": "Most effects to return (default 30, at most 100)."],
      "offset": ["type": "integer", "description": "Skip this many (paging)."]
    ]),
    tool("apply_effect", "Add a video effect exactly as the editor's Effects panel does, or change one already on the video. By default it is a block on the effects lane over the main video from `from` (default the playhead) for the effect's own length (about 3 s; `to`/`duration` to set it, `wholeVideo` for all of it). `on: \"all\"` also plays it over overlay clips; `clipIndex` makes it that clip's own effect (its whole length, moving with it); `overlayIndex` an overlay's own (VidAgent's own effects only). `intensity` 0–100 sets its main slider (Strength/Intensity); `params` sets any of its params from list_effects (sliders 0–100 as the panel shows them, colour \"#rrggbb\", look, text). Pass `index` (list_effects.applied.lane) to change that block: another `effect`, its times, params or `on`. One undo step.", properties: [
      "effect": ["type": "string", "description": "The effect's id or name from list_effects (e.g. \"shake\", \"flash\", \"vhs\", \"zoom-lens\")."],
      "index": ["type": "integer", "description": "Change this effects-lane block instead of adding one (list_effects.applied.lane[].index)."],
      "on": ["type": "string", "enum": ["main", "all", "clip", "overlay"], "description": "main (the main video, default), all (every video, over overlay clips too), clip (a main-track clip's own), overlay (an overlay's own)."],
      "clipIndex": ["type": "integer", "description": "Main-track clip whose own effect it becomes (get_timeline_state.clips[].index)."],
      "overlayIndex": ["type": "integer", "description": "Overlay clip whose own effect it becomes (get_timeline_state.overlays[].index)."],
      "from": ["type": "number", "description": "Timeline second it starts (default the playhead)."],
      "to": ["type": "number", "description": "Timeline second it ends."],
      "duration": ["type": "number", "description": "Seconds it runs (instead of `to`)."],
      "wholeVideo": ["type": "boolean", "description": "Run it from the start of the video to the end."],
      "intensity": ["type": "number", "description": "Its main slider, 0–100 (as the Adjust panel shows it)."],
      "params": ["type": "object", "description": "Param key (or name) to value, from list_effects params: sliders 0–100, number settings in their own range, \"color\": \"#rrggbb\", \"look\": one of its looks, text as a string (lines as an array)."],
      "images": ["type": "array", "items": ["type": "string"], "description": "For an effect that shows pictures (images: true): media ids from get_timeline_state.availableMedia (up to 12). Left out, it takes stills from the video."]
    ]),
    tool("remove_effect", "Remove video effects: an effects-lane block by `index` (or several by `indices`, or by `id`), a clip's or an overlay's own effect (`clipIndex` / `overlayIndex`), every lane block over a `from`–`to` range (optionally only one `effect`), or `all: true` for every effect. Indexes are list_effects.applied's. One undo step.", properties: [
      "index": ["type": "integer"],
      "indices": ["type": "array", "items": ["type": "integer"]],
      "id": ["type": "string", "description": "A block's id (list_effects.applied.lane[].id)."],
      "clipIndex": ["type": "integer"],
      "overlayIndex": ["type": "integer"],
      "from": ["type": "number"],
      "to": ["type": "number"],
      "effect": ["type": "string", "description": "With a range or all: only this effect (id or name)."],
      "all": ["type": "boolean"]
    ]),
    tool("list_filters", "List the editor's filters (colour looks, by group), the person's own imported looks, and the filters already on the video (`applied`: filter-lane blocks with their indexes, each clip's and overlay's own filter). Search with plain words (\"warm\", \"film\", \"black and white\", \"vintage\").", properties: [
      "query": ["type": "string"],
      "group": ["type": "string"],
      "appliedOnly": ["type": "boolean"]
    ]),
    tool("apply_filter", "Put a filter (a colour look) on the video as the editor's Filters panel does. With `from`/`to` it is a block on the filter lane over that stretch, across cuts (the Filters panel with nothing selected); with no target, the whole video (one block from start to end); `clipIndex` or `allClips` sets the clips' own filter; `overlayIndex` an overlay's own. `intensity` 0–100 (default 80, the panel's). A filter-lane block can also carry Adjust values (`adjust`, the Adjust panel's slider numbers: brightness, contrast, saturation, temperature, … −50…50 or 0…100), with or without a filter. `index` changes that filter-lane block (name, intensity, adjust, times). Remove with `name: \"none\"` or `action: \"remove\"` on the same target (`index`, `clipIndex`, `allClips`, `overlayIndex`, a range, or `all: true`). One undo step.", properties: [
      "name": ["type": "string", "description": "A name from list_filters (a built-in filter or one of the person's own looks), or \"none\"."],
      "action": ["type": "string", "enum": ["apply", "remove"]],
      "intensity": ["type": "number", "description": "Strength 0–100 (default 80)."],
      "index": ["type": "integer", "description": "A filter-lane block (list_filters.applied.filterBlocks[].index)."],
      "clipIndex": ["type": "integer"],
      "allClips": ["type": "boolean"],
      "overlayIndex": ["type": "integer"],
      "from": ["type": "number"],
      "to": ["type": "number"],
      "wholeVideo": ["type": "boolean"],
      "all": ["type": "boolean", "description": "With remove: every filter block and every clip's and overlay's own filter."],
      "adjust": ["type": "object", "description": "Filter-lane blocks only: Adjust slider numbers by key or name (brightness, contrast, saturation, brilliance, sharpen, clarity, highlights, shadows, whites, blacks, temperature, tint (Hue: green to magenta), fade, vignette, grain), 0 to unset."],
      "mine": ["type": "boolean", "description": "Prefer the person's own look when it shares a name with one of ours."]
    ])
  ]

  /// What the AI is told about effects and filters: the effects part only when this build has an effects library.
  static var effectToolGuideline: String {
    let filters = "Filters and looks: `list_filters` (the person's own looks, and any built in) then `apply_filter` on a range, a clip, all clips or the whole video; with no look to hand, grade with `set_color_adjust`. A filter on a range is an adjustment layer: it colours the main video and the overlay clips showing then, not the texts and stickers over them. The list shows what's already applied, with the indexes `apply_filter` takes; check the look with `render_preview`."
    guard Offered.effects else { return filters }
    return "Video effects: `list_effects` (search plain words) then `apply_effect` on a time range, the whole video, one clip or an overlay, with `intensity`/`params`; for \"when I say X\" find the word's time in `get_transcript` first. `list_effects` shows what's already applied, with the indexes `remove_effect` takes. " + filters
  }

  func runEffectTool(name: String, args: [String: Any], model: TimelineEditorModel, desktop: MacEditorState) async -> ToolOutcome? {
    switch name {
    case "list_effects": return toolListEffects(args: args, model: model)
    case "apply_effect": return toolApplyEffect(args: args, model: model)
    case "remove_effect": return toolRemoveEffect(args: args, model: model)
    case "list_filters": return toolListFilters(args: args, model: model)
    case "apply_filter": return toolApplyFilter(args: args, model: model)
    default: return nil
    }
  }

  // MARK: - The effects catalog

  /// An offered effect by its id, its name or a slug of its name ("Zoom Lens", "zoom lens", "zoom-lens"); a replaced id
  /// (a favourite kept from before) as its replacement. Hidden effects aren't offered.
  static func effectTemplate(_ raw: String) -> CreatorEffects.Template? {
    let q = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !q.isEmpty else { return nil }
    let offered = CreatorEffects.offered, lower = q.lowercased()
    if let t = offered.first(where: { $0.id == q }) { return t }
    if let r = CreatorEffects.replaced[q], let t = offered.first(where: { $0.id == r }) { return t }
    if let t = offered.first(where: { $0.id.lowercased() == lower || $0.name.lowercased() == lower }) { return t }
    let slug = lower.split(whereSeparator: { $0 == " " || $0 == "_" }).joined(separator: "-")
    return offered.first { $0.id == slug }
  }

  /// The offered effects a search finds, best first: Video effects' own search (LibrarySearch: names, tabs and the
  /// words people call them), or failing that the effects matching most of the words anywhere, what they look like too.
  static func searchEffects(_ query: String, in list: [CreatorEffects.Template] = CreatorEffects.offered) -> [CreatorEffects.Template] {
    let ranked = LibrarySearch.ranked(list, query, CreatorEffects.searchItem)
    if !ranked.isEmpty { return ranked }
    let terms = query.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { $0.count > 1 }
    guard !terms.isEmpty else { return [] }
    let scored: [(Int, Int, CreatorEffects.Template)] = list.enumerated().compactMap { i, t in
      let hay = ([t.name, t.category, t.summary] + (t.words ?? [])).joined(separator: " ").lowercased()
      let n = terms.filter { hay.contains($0) }.count
      return n > 0 ? (n, i, t) : nil
    }
    return scored.sorted { ($0.0, -$0.1) > ($1.0, -$1.1) }.map(\.2)
  }

  /// The slider `intensity` sets: its Strength or Intensity (`amount`), else its only slider, else the first that isn't Speed.
  static func primarySlider(_ t: CreatorEffects.Template) -> CreatorEffects.Slider? {
    guard let sliders = t.sliders, !sliders.isEmpty else { return nil }
    if let s = sliders.first(where: { $0.key == "amount" || ["strength", "intensity"].contains($0.name.lowercased()) }) { return s }
    if sliders.count == 1 { return sliders[0] }
    return sliders.first { $0.key != "speed" } ?? sliders[0]
  }

  /// What an effect's Adjust shows, as params: its sliders 0–100, its number settings in their own range, its text, its
  /// colour and its looks (EffectSettings, the panel's own fields).
  static func effectParamsJSON(_ t: CreatorEffects.Template) -> [[String: Any]] {
    var out: [[String: Any]] = []
    for field in EffectSettings.fields(t) {
      switch field {
      case .level(let s):
        let kept = Double(t.defaults[s.key] ?? "") ?? s.low
        out.append(["key": s.key, "name": s.name, "type": "slider", "min": 0, "max": 100, "default": Int(s.shown(kept).rounded())])
      case .slider(let key, let label, let range, _):
        var p: [String: Any] = ["key": key, "name": label, "type": "number", "min": range.lowerBound, "max": range.upperBound]
        if let d = Double(t.defaults[key] ?? "") { p["default"] = d }
        out.append(p)
      case .number(let key, let label):
        var p: [String: Any] = ["key": key, "name": label, "type": "number"]
        if let d = t.defaults[key] { p["default"] = d }
        out.append(p)
      case .text(let key, let label, let lines):
        var p: [String: Any] = ["key": key, "name": label, "type": lines ? "lines" : "text"]
        if let d = t.defaults[key] { p["default"] = lines ? d.components(separatedBy: "|") as Any : d as Any }
        out.append(p)
      }
    }
    if EffectSettings.colored(t) {
      var p: [String: Any] = ["key": "color", "name": "Color", "type": "color"]
      if let d = t.defaults["color"] { p["default"] = d }
      out.append(p)
    }
    if !t.looks.isEmpty { out.append(["key": "look", "name": "Look", "type": "choice", "options": ["original"] + t.looks]) }
    return out
  }

  static func effectCatalogJSON(_ t: CreatorEffects.Template, full: Bool) -> [String: Any] {
    var d: [String: Any] = ["id": t.id, "name": t.name, "category": t.category, "looksLike": t.summary]
    let params = effectParamsJSON(t)
    if full {
      d["params"] = params
      if let w = t.words, !w.isEmpty { d["words"] = w }
      d["defaultLength"] = round3(t.length ?? TimelineCut.effectLength)
      d["playsOnAnOverlay"] = EditDocument.CreatorEffect.playsOnAnOverlay(t.id)
      if t.images { d["images"] = true }
    } else if !params.isEmpty {
      d["params"] = params.compactMap { $0["key"] as? String }
    }
    if let s = primarySlider(t) { d["intensityParam"] = s.key }
    return d
  }

  /// An effect's settings as the AI reads them: sliders shown 0–100, the rest as kept.
  static func effectParamsShown(_ e: EditDocument.CreatorEffect) -> [String: Any] {
    let t = CreatorEffects.template(e.kind)
    var out: [String: Any] = [:]
    let sliders = t?.sliders ?? []
    for s in sliders {
      if let v = Double(e.options[s.key] ?? t?.defaults[s.key] ?? ""), v.isFinite { out[s.key] = Int(s.shown(v).rounded()) }
    }
    for (k, v) in e.options where !sliders.contains(where: { $0.key == k }) {
      out[k] = v.count > 200 ? String(v.prefix(200)) + "…" : v
    }
    return out
  }

  static func appliedEffectJSON(_ e: EditDocument.CreatorEffect) -> [String: Any] {
    var d: [String: Any] = ["id": e.id, "effect": e.kind, "name": CreatorEffects.template(e.kind)?.name ?? e.kind,
                            "from": round3(e.from), "to": round3(e.to)]
    let p = effectParamsShown(e)
    if !p.isEmpty { d["params"] = p }
    if let k = e.keyframes, !k.isEmpty { d["keyframes"] = k.count }
    if !e.images.isEmpty { d["images"] = e.images }
    return d
  }

  /// Every effect on the video: the effects lane's blocks (by their place, as get_timeline_state.creatorEffects), and
  /// each clip's and each overlay's own.
  static func appliedEffectsJSON(_ c: TimelineCut) -> [String: Any] {
    let rows = c.effectRows
    let lane: [[String: Any]] = c.creatorEffects.enumerated().map { i, e in
      var d = appliedEffectJSON(e)
      d["index"] = i
      d["row"] = rows.indices.contains(i) ? rows[i] : 0
      if let id = e.overlayID {
        d["on"] = "overlay"
        if let j = c.clipOverlays.firstIndex(where: { $0.id == id }) { d["overlayIndex"] = j }
      } else {
        d["on"] = e.onAllVideos ? "all" : "main"
      }
      return d
    }
    let clips: [[String: Any]] = c.pieces.indices.compactMap { i in
      c.pieceOwnEffect(i).map { appliedEffectJSON($0).merging(["clipIndex": i, "on": "clip"]) { a, _ in a } }
    }
    let overlays: [[String: Any]] = c.clipOverlays.indices.compactMap { j in
      c.clipOverlayOwnEffect(j).map { appliedEffectJSON($0).merging(["overlayIndex": j, "on": "overlay"]) { a, _ in a } }
    }
    return ["lane": lane, "clipEffects": clips, "overlayEffects": overlays, "count": c.drawnEffects.count, "limit": CreatorEffects.limit]
  }

  /// `params` (and `intensity`) set on an effect's options as its Adjust panel sets them. Errors name what's valid.
  static func applyEffectParams(_ e: inout EditDocument.CreatorEffect, _ t: CreatorEffects.Template, intensity: Double?, params: [String: Any]?) -> (errors: [String], notes: [String]) {
    var errors: [String] = [], notes: [String] = []
    if let intensity {
      if let s = primarySlider(t) {
        e.options[s.key] = String(format: "%g", s.value(min(100, max(0, intensity)).rounded()))
      } else {
        notes.append("\(t.name) has no strength slider; intensity was left out.")
      }
    }
    guard let params, !params.isEmpty else { return (errors, notes) }
    let fields = EffectSettings.fields(t)
    func key(of f: EffectSettings.Field) -> (key: String, name: String) {
      switch f {
      case .level(let s): return (s.key, s.name)
      case .slider(let k, let l, _, _): return (k, l)
      case .number(let k, let l): return (k, l)
      case .text(let k, let l, _): return (k, l)
      }
    }
    let colored = EffectSettings.colored(t)
    var valid = fields.map { key(of: $0).key }
    if colored { valid.append("color") }
    if !t.looks.isEmpty { valid.append("look") }
    for (rawKey, value) in params.sorted(by: { $0.key < $1.key }) {
      let lower = rawKey.lowercased()
      if lower == "color" || lower == "colour" {
        guard colored else { errors.append("\(t.name) has no colour."); continue }
        guard let hex = (value as? String)?.trimmingCharacters(in: .whitespaces), Graphics.color(hex: hex) != nil else {
          errors.append("color must be \"#rrggbb\"."); continue
        }
        e.options["color"] = hex
        continue
      }
      if lower == "look" {
        guard !t.looks.isEmpty else { errors.append("\(t.name) has no looks."); continue }
        let look = ((value as? String) ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        if look.isEmpty || look == "original" || look == "none" { e.options["look"] = nil; continue }
        guard let match = t.looks.first(where: { $0.lowercased() == look }) else {
          errors.append("Unknown look \"\(look)\" for \(t.name). Looks: original, \(t.looks.joined(separator: ", "))."); continue
        }
        e.options["look"] = match
        continue
      }
      guard let field = fields.first(where: { key(of: $0).key.lowercased() == lower || key(of: $0).name.lowercased() == lower }) else {
        errors.append("Unknown param \"\(rawKey)\" for \(t.name). Params: \(valid.isEmpty ? "none" : valid.joined(separator: ", "))."); continue
      }
      switch field {
      case .level(let s):
        guard let v = doubleArg(value) else { errors.append("\(s.name) takes a number 0–100."); continue }
        e.options[s.key] = String(format: "%g", s.value(min(100, max(0, v)).rounded()))
      case .slider(let k, let l, let range, let step):
        guard let v = doubleArg(value) else { errors.append("\(l) takes a number \(range.lowerBound)–\(range.upperBound)."); continue }
        let c = min(range.upperBound, max(range.lowerBound, v))
        e.options[k] = step >= 1 ? String(Int(c.rounded())) : String(format: "%g", (c / step).rounded() * step)
      case .number(let k, let l):
        guard let v = doubleArg(value) else { errors.append("\(l) takes a number."); continue }
        e.options[k] = String(format: "%g", v)
      case .text(let k, _, let lines):
        if let list = value as? [Any] {
          e.options[k] = list.map { "\($0)" }.joined(separator: "|")
        } else if let s = value as? String {
          e.options[k] = lines ? s.replacingOccurrences(of: "\n", with: "|") : s
        } else {
          errors.append("\(k) takes text.")
        }
      }
    }
    return (errors, notes)
  }

  // MARK: - list_effects

  func toolListEffects(args: [String: Any], model: TimelineEditorModel) -> ToolOutcome {
    let applied = Self.appliedEffectsJSON(model.cut)
    if (args["appliedOnly"] as? Bool) == true {
      return ToolOutcome(ok: true, text: Self.encodeJSON(["applied": applied]), stepSummary: "Read the video's effects")
    }
    if let raw = args["id"] as? String, !raw.trimmingCharacters(in: .whitespaces).isEmpty {
      guard let t = Self.effectTemplate(raw) else {
        let near = Self.searchEffects(raw).prefix(8).map { "\($0.id) (\($0.name))" }
        return ToolOutcome(ok: false, text: "No effect \"\(raw)\".\(near.isEmpty ? "" : " Close: \(near.joined(separator: ", ")).")", stepSummary: "Unknown effect")
      }
      return ToolOutcome(ok: true, text: Self.encodeJSON(["effect": Self.effectCatalogJSON(t, full: true), "applied": applied]), stepSummary: "Read \(t.name)")
    }
    var list = CreatorEffects.offered
    let categories = list.reduce(into: [String]()) { if !$0.contains($1.category) { $0.append($1.category) } }
    if let cat = (args["category"] as? String)?.trimmingCharacters(in: .whitespaces), !cat.isEmpty {
      guard let match = categories.first(where: { $0.lowercased() == cat.lowercased() }) else {
        return ToolOutcome(ok: false, text: "Unknown category \"\(cat)\". Categories: \(categories.joined(separator: ", ")).", stepSummary: "Unknown effect category")
      }
      list = list.filter { $0.category == match }
    }
    if let q = (args["query"] as? String)?.trimmingCharacters(in: .whitespaces), !q.isEmpty { list = Self.searchEffects(q, in: list) }
    let limit = min(100, max(1, Self.intArg(args["limit"]) ?? 30)), offset = max(0, Self.intArg(args["offset"]) ?? 0)
    let page = list.dropFirst(offset).prefix(limit)
    let counts = categories.map { c in ["category": c, "count": CreatorEffects.offered.filter { $0.category == c }.count] as [String: Any] }
    let out: [String: Any] = [
      "total": list.count, "offset": offset, "returned": page.count,
      "effects": page.map { Self.effectCatalogJSON($0, full: true) },
      "categories": counts,
      "applied": applied,
      "note": "Sliders are 0–100 as the Adjust panel shows them; `intensity` on apply_effect sets intensityParam."
    ]
    return ToolOutcome(ok: true, text: Self.encodeJSON(out), stepSummary: "Listed \(page.count) of \(list.count) effects")
  }

  // MARK: - apply_effect

  /// Where apply_effect puts an effect.
  enum EffectPlace: Equatable {
    case lane(all: Bool)
    case clip(Int)
    case overlay(Int)
  }

  func toolApplyEffect(args: [String: Any], model: TimelineEditorModel) -> ToolOutcome {
    model.pause()
    let effectArg = (args["effect"] as? String) ?? (args["name"] as? String)
    var template: CreatorEffects.Template?
    if let effectArg, !effectArg.trimmingCharacters(in: .whitespaces).isEmpty {
      guard let t = Self.effectTemplate(effectArg) else {
        let near = Self.searchEffects(effectArg).prefix(8).map { "\($0.id) (\($0.name))" }
        return ToolOutcome(ok: false, text: "Unknown effect \"\(effectArg)\".\(near.isEmpty ? " Use list_effects to find one." : " Did you mean: \(near.joined(separator: ", "))?")",
                           stepSummary: "Unknown effect")
      }
      template = t
    }
    let onArg = (args["on"] as? String)?.lowercased()
    if let onArg, !["main", "video", "main video", "all", "all videos", "clip", "overlay"].contains(onArg) {
      return ToolOutcome(ok: false, text: "`on` must be main, all, clip or overlay.", stepSummary: "Invalid effect target")
    }
    let intensity = Self.doubleArg(args["intensity"])
    let params = args["params"] as? [String: Any]
    if args["params"] != nil && params == nil {
      return ToolOutcome(ok: false, text: "`params` must be an object of param key to value (list_effects).", stepSummary: "Invalid effect params")
    }
    var images: [String]?
    if let raw = args["images"] {
      guard let list = raw as? [Any] else { return ToolOutcome(ok: false, text: "`images` must be a list of media ids.", stepSummary: "Invalid effect images") }
      let ids = list.compactMap { $0 as? String }
      let known = Set(model.store.media.keys)
      let missing = ids.filter { !known.contains($0) }
      guard missing.isEmpty, ids.count <= 12 else {
        return ToolOutcome(ok: false, text: missing.isEmpty ? "Up to 12 images." : "Unknown media: \(missing.joined(separator: ", ")) (get_timeline_state.availableMedia).", stepSummary: "Invalid effect images")
      }
      images = ids
    }

    // Changing a block already on the effects lane.
    if let i = Self.intArg(args["index"]) {
      return updateLaneEffect(i, template: template, onArg: onArg, intensity: intensity, params: params, images: images, args: args, model: model)
    }
    guard let t = template else {
      return ToolOutcome(ok: false, text: "Say which `effect` (an id or name from list_effects), or an `index` to change one on the video.", stepSummary: "No effect given")
    }
    let cut = model.cut
    guard !cut.pieces.isEmpty, cut.duration >= TimelineCut.shortest else {
      return ToolOutcome(ok: false, text: "The video has no clips to put an effect on.", stepSummary: "No video")
    }

    let place: EffectPlace
    let clipArg = Self.intArg(args["clipIndex"]), overlayArg = Self.intArg(args["overlayIndex"])
    switch onArg {
    case "clip"?:
      guard let i = clipArg ?? model.selected, cut.pieces.indices.contains(i) else {
        return ToolOutcome(ok: false, text: "Give a valid `clipIndex` (0…\(cut.pieces.count - 1)).", stepSummary: "No clip for the effect")
      }
      place = .clip(i)
    case "overlay"?:
      guard let j = overlayArg ?? model.selectedClipOverlay, cut.clipOverlays.indices.contains(j) else {
        return ToolOutcome(ok: false, text: cut.clipOverlays.isEmpty ? "The video has no overlay clips." : "Give a valid `overlayIndex` (0…\(cut.clipOverlays.count - 1)).", stepSummary: "No overlay for the effect")
      }
      place = .overlay(j)
    case "all"?, "all videos"?: place = .lane(all: true)
    case "main"?, "video"?, "main video"?: place = .lane(all: false)
    default:
      if let i = clipArg {
        guard cut.pieces.indices.contains(i) else { return ToolOutcome(ok: false, text: "No clip \(i) (0…\(cut.pieces.count - 1)).", stepSummary: "No clip for the effect") }
        place = .clip(i)
      } else if let j = overlayArg {
        guard cut.clipOverlays.indices.contains(j) else { return ToolOutcome(ok: false, text: "No overlay \(j).", stepSummary: "No overlay for the effect") }
        place = .overlay(j)
      } else {
        place = .lane(all: false)
      }
    }
    if case .overlay = place, !EditDocument.CreatorEffect.playsOnAnOverlay(t.id) {
      return ToolOutcome(ok: false, text: "\(t.name) plays on the main video only (it follows the main video's face or footage). Put it on the main video, or pick one of VidAgent's own effects for the overlay.", stepSummary: "Effect plays on the main video only")
    }

    var e = t.effect()
    if let images { e.images = images }
    let (errors, notes) = Self.applyEffectParams(&e, t, intensity: intensity, params: params)
    guard errors.isEmpty else { return ToolOutcome(ok: false, text: errors.joined(separator: " "), stepSummary: "Invalid effect params") }

    switch place {
    case .lane(let all):
      let whole = (args["wholeVideo"] as? Bool) == true
      let from = whole ? 0 : max(0, Self.doubleArg(args["from"]) ?? model.time)
      guard from < cut.duration - TimelineCut.shortest + 1e-9 else {
        return ToolOutcome(ok: false, text: "`from` (\(Self.fmt(from))s) is past the video's end (\(Self.fmt(cut.duration))s).", stepSummary: "Effect past the end")
      }
      var length = t.length ?? TimelineCut.effectLength
      if whole { length = cut.duration }
      else if let to = Self.doubleArg(args["to"]) { length = to - from }
      else if let d = Self.doubleArg(args["duration"]) { length = d }
      guard length >= TimelineCut.shortest - 1e-9 else {
        return ToolOutcome(ok: false, text: "An effect runs at least \(TimelineCut.shortest)s (`to` must be after `from`).", stepSummary: "Effect too short")
      }
      var made: Int?, locked = false
      model.change("AI Edit: Effect", remake: false) { c in
        let before = c
        guard let m = c.addEffect(e, at: from, length: length) else { return false }
        if all { c.setEffectObject(m, allVideos: true) }
        if model.isRowLocked(.effect, row: min(c.effectRows[m], BlockLanes.rowsShown - 1)) { c = before; locked = true; return false }
        made = m
        return true
      }
      if locked { return ToolOutcome(ok: false, text: "The effects lane row it would go on is locked.", stepSummary: "Effects lane locked") }
      guard let made, model.cut.creatorEffects.indices.contains(made) else {
        let full = model.cut.drawnEffects.count >= CreatorEffects.limit
        return ToolOutcome(ok: false, text: full ? CreatorEffects.limitMessage : "Couldn't add the effect there.", stepSummary: "Add effect failed")
      }
      let placed = model.cut.creatorEffects[made]
      model.selectedBlock = .effect(placed.id)
      var out = Self.appliedEffectJSON(placed)
      out["ok"] = true; out["action"] = "add"; out["index"] = made; out["on"] = all ? "all" : "main"
      if !notes.isEmpty { out["notes"] = notes }
      return ToolOutcome(ok: true, text: Self.encodeJSON(out), stepSummary: "Added \(t.name) \(Self.fmt(placed.from))–\(Self.fmt(placed.to))s\(all ? " on all videos" : "")")

    case .clip(let i):
      let existing = cut.pieceOwnEffect(i)
      var set = false
      model.change("AI Edit: Effect", remake: false) { c in
        if var own = existing, own.kind == t.id {
          // the same effect again: its settings changed, as its Adjust does
          let (errs, _) = Self.applyEffectParams(&own, t, intensity: intensity, params: params)
          if let images { own.images = images }
          guard errs.isEmpty else { return false }
          c.updateEffect(own)
          set = true
        } else {
          set = c.setPieceOwnEffect(i, e)
        }
        return set
      }
      guard set, let own = model.cut.pieceOwnEffect(i) else {
        return ToolOutcome(ok: false, text: model.cut.drawnEffects.count >= CreatorEffects.limit ? CreatorEffects.limitMessage : "Couldn't put the effect on clip \(i).", stepSummary: "Clip effect failed")
      }
      var out = Self.appliedEffectJSON(own)
      out["ok"] = true; out["action"] = existing == nil ? "add" : "change"; out["clipIndex"] = i; out["on"] = "clip"
      if let old = existing, old.kind != t.id { out["replaced"] = old.kind }
      if !notes.isEmpty { out["notes"] = notes }
      return ToolOutcome(ok: true, text: Self.encodeJSON(out), stepSummary: "\(t.name) on clip \(i + 1)")

    case .overlay(let j):
      let existing = cut.clipOverlayOwnEffect(j)
      var set = false
      model.change("AI Edit: Effect", remake: false) { c in
        if var own = existing, own.kind == t.id {
          let (errs, _) = Self.applyEffectParams(&own, t, intensity: intensity, params: params)
          guard errs.isEmpty else { return false }
          c.updateEffect(own)
          set = true
        } else {
          set = c.setClipOverlayOwnEffect(j, e)
        }
        return set
      }
      guard set, let own = model.cut.clipOverlayOwnEffect(j) else {
        return ToolOutcome(ok: false, text: model.cut.drawnEffects.count >= CreatorEffects.limit ? CreatorEffects.limitMessage : "Couldn't put the effect on overlay \(j).", stepSummary: "Overlay effect failed")
      }
      model.syncClipOverlayPlayers()
      var out = Self.appliedEffectJSON(own)
      out["ok"] = true; out["action"] = existing == nil ? "add" : "change"; out["overlayIndex"] = j; out["on"] = "overlay"
      if !notes.isEmpty { out["notes"] = notes }
      return ToolOutcome(ok: true, text: Self.encodeJSON(out), stepSummary: "\(t.name) on overlay \(j + 1)")
    }
  }

  /// apply_effect with an `index`: that effects-lane block as Replace effect, its Adjust, a drag of it and its Object
  /// change it, in one undo step.
  private func updateLaneEffect(_ i: Int, template: CreatorEffects.Template?, onArg: String?, intensity: Double?, params: [String: Any]?, images: [String]?,
                                args: [String: Any], model: TimelineEditorModel) -> ToolOutcome {
    let cut = model.cut
    guard cut.creatorEffects.indices.contains(i) else {
      return ToolOutcome(ok: false, text: cut.creatorEffects.isEmpty ? "The effects lane is empty." : "No effects-lane block \(i) (0…\(cut.creatorEffects.count - 1); list_effects.applied.lane).", stepSummary: "No such effect")
    }
    if model.isRowLocked(.effect, row: model.clampedRow(.effect, index: i)) {
      return ToolOutcome(ok: false, text: "That effects lane row is locked.", stepSummary: "Effects lane locked")
    }
    let id = cut.creatorEffects[i].id
    let newKind = template.map(\.id).flatMap { $0 == cut.creatorEffects[i].kind ? nil : $0 }
    let finalTemplate = template ?? CreatorEffects.template(cut.creatorEffects[i].kind)
    guard let finalTemplate else { return ToolOutcome(ok: false, text: "This build can't change that effect.", stepSummary: "Unknown effect") }
    var overlayTarget: Int?
    if onArg == "overlay" {
      guard let j = Self.intArg(args["overlayIndex"]), cut.clipOverlays.indices.contains(j) else {
        return ToolOutcome(ok: false, text: "Give a valid `overlayIndex` for the block to play on.", stepSummary: "No overlay for the effect")
      }
      guard EditDocument.CreatorEffect.playsOnAnOverlay(finalTemplate.id) else {
        return ToolOutcome(ok: false, text: "\(finalTemplate.name) plays on the main video only.", stepSummary: "Effect plays on the main video only")
      }
      overlayTarget = j
    } else if onArg == "clip" {
      return ToolOutcome(ok: false, text: "To make it a clip's own effect, remove this block and apply the effect with `clipIndex`.", stepSummary: "Invalid effect target")
    }
    // (checked before the step: a bad param changes nothing)
    var probe = cut.creatorEffects[i]
    if let t = template, newKind != nil { probe = t.effect(from: probe.from, to: probe.to) }
    let (errors, notes) = Self.applyEffectParams(&probe, finalTemplate, intensity: intensity, params: params)
    guard errors.isEmpty else { return ToolOutcome(ok: false, text: errors.joined(separator: " "), stepSummary: "Invalid effect params") }

    let from = Self.doubleArg(args["from"]), to = Self.doubleArg(args["to"]), duration = Self.doubleArg(args["duration"])
    let whole = (args["wholeVideo"] as? Bool) == true
    let at = model.time
    model.change("AI Edit: Change effect", remake: false) { c in
      guard var k = c.effectIndex(id: id) else { return false }
      if let newKind, let t = CreatorEffects.template(newKind) { c.replaceEffect(k, with: t) }
      // its settings, as its Adjust sets them (a slider on its keyframe at the playhead when it has keyframes)
      var e = c.creatorEffects[k]
      _ = Self.applyEffectParams(&e, finalTemplate, intensity: intensity, params: params)
      if let images { e.images = images }
      c.setEffect(k, e, at: at)
      // its times, as a drag of it (slid, then its end trimmed), then its row
      if from != nil || to != nil || duration != nil || whole {
        let base = c
        if whole {
          c.moveEffect(k, to: 0); c.trimEffectEnd(k, to: c.duration)
        } else {
          // (both ends: as its handles drag them; a start alone slides it whole)
          let end = to ?? duration.map { (from ?? c.creatorEffects[k].from) + $0 }
          if let from, let end { c.trimEffectEnd(k, to: end); c.trimEffectStart(k, to: from); c.trimEffectEnd(k, to: end) }
          else if let from { c.moveEffect(k, to: from) }
          else if let end { c.trimEffectEnd(k, to: end) }
        }
        k = c.settleEffect(k, from: base)
      }
      switch onArg {
      case "all"?, "all videos"?: c.setEffectObject(k, allVideos: true)
      case "main"?, "video"?, "main video"?: c.setEffectObject(k, allVideos: false)
      default: break
      }
      if let j = overlayTarget { c.setEffectOverlay(k, overlay: j) }
      return true
    }
    if onArg != nil { model.syncClipOverlayPlayers() }
    guard let k = model.cut.effectIndex(id: id) else {
      return ToolOutcome(ok: false, text: "The effect is no longer on the lane.", stepSummary: "Change effect failed")
    }
    let e = model.cut.creatorEffects[k]
    model.selectedBlock = .effect(e.id)
    var out = Self.appliedEffectJSON(e)
    out["ok"] = true; out["action"] = "change"; out["index"] = k
    out["on"] = e.overlayID != nil ? "overlay" : e.onAllVideos ? "all" : "main"
    if !notes.isEmpty { out["notes"] = notes }
    return ToolOutcome(ok: true, text: Self.encodeJSON(out), stepSummary: "Changed \(finalTemplate.name) (\(Self.fmt(e.from))–\(Self.fmt(e.to))s)")
  }

  // MARK: - remove_effect

  func toolRemoveEffect(args: [String: Any], model: TimelineEditorModel) -> ToolOutcome {
    model.pause()
    let cut = model.cut
    var kindFilter: String?
    if let raw = args["effect"] as? String, !raw.trimmingCharacters(in: .whitespaces).isEmpty {
      // (one on the video that's no longer offered still answers to its id)
      let onVideo = cut.drawnEffects.contains(where: { $0.kind == raw })
      guard let k = Self.effectTemplate(raw)?.id ?? (onVideo ? raw : nil) else {
        return ToolOutcome(ok: false, text: "Unknown effect \"\(raw)\".", stepSummary: "Unknown effect")
      }
      kindFilter = k
    }
    func matches(_ e: EditDocument.CreatorEffect) -> Bool {
      guard let kindFilter else { return true }
      return e.kind == kindFilter || CreatorEffects.replaced[e.kind] == kindFilter
    }

    var lane: [Int] = []
    var clips: [Int] = [], overlays: [Int] = []
    let all = (args["all"] as? Bool) == true
    if let i = Self.intArg(args["index"]) { lane.append(i) }
    if let list = args["indices"] as? [Any] { lane += list.compactMap { Self.intArg($0) } }
    if let id = args["id"] as? String {
      guard let i = cut.effectIndex(id: id) else {
        // (an own effect's id)
        if let i = cut.pieceOwning(effect: id) { clips.append(i) }
        else if let j = cut.clipOverlayOwning(effect: id) { overlays.append(j) }
        else { return ToolOutcome(ok: false, text: "No effect with id \(id).", stepSummary: "No such effect") }
        return removeEffects(lane: [], clips: clips, overlays: overlays, model: model)
      }
      lane.append(i)
    }
    if let i = Self.intArg(args["clipIndex"]) {
      guard cut.pieces.indices.contains(i), cut.pieceOwnEffect(i) != nil else {
        return ToolOutcome(ok: false, text: "Clip \(i) has no effect of its own (list_effects.applied.clipEffects).", stepSummary: "No clip effect")
      }
      clips.append(i)
    }
    if let j = Self.intArg(args["overlayIndex"]) {
      guard cut.clipOverlays.indices.contains(j), cut.clipOverlayOwnEffect(j) != nil else {
        return ToolOutcome(ok: false, text: "Overlay \(j) has no effect of its own (list_effects.applied.overlayEffects).", stepSummary: "No overlay effect")
      }
      overlays.append(j)
    }
    let from = Self.doubleArg(args["from"]), to = Self.doubleArg(args["to"])
    if all {
      lane += cut.creatorEffects.indices.filter { matches(cut.creatorEffects[$0]) }
      clips += cut.pieces.indices.filter { cut.pieceOwnEffect($0).map(matches) == true }
      overlays += cut.clipOverlays.indices.filter { cut.clipOverlayOwnEffect($0).map(matches) == true }
    } else if from != nil || to != nil {
      let a = from ?? 0, b = to ?? cut.videoLength
      guard b > a else { return ToolOutcome(ok: false, text: "`to` must be after `from`.", stepSummary: "Invalid range") }
      lane += cut.creatorEffects.indices.filter { LaneOrder.overlap((cut.creatorEffects[$0].from, cut.creatorEffects[$0].to), (a, b)) && matches(cut.creatorEffects[$0]) }
    }
    let bad = lane.filter { !cut.creatorEffects.indices.contains($0) }
    guard bad.isEmpty else {
      return ToolOutcome(ok: false, text: "No effects-lane block \(bad.map(String.init).joined(separator: ", ")) (0…\(max(0, cut.creatorEffects.count - 1)); list_effects.applied.lane).", stepSummary: "No such effect")
    }
    guard !lane.isEmpty || !clips.isEmpty || !overlays.isEmpty else {
      let anyGiven = args["index"] != nil || args["indices"] != nil || from != nil || to != nil || all
      return ToolOutcome(ok: false, text: anyGiven ? "No effects there to remove." : "Say which: `index`, `indices`, `id`, `clipIndex`, `overlayIndex`, a `from`–`to` range, or `all: true`.",
                         stepSummary: "No effect removed")
    }
    return removeEffects(lane: lane, clips: clips, overlays: overlays, model: model)
  }

  private func removeEffects(lane: [Int], clips: [Int], overlays: [Int], model: TimelineEditorModel) -> ToolOutcome {
    let cut = model.cut
    let laneSet = Array(Set(lane)).sorted(by: >)
    if let locked = laneSet.first(where: { model.isRowLocked(.effect, row: model.clampedRow(.effect, index: $0)) }) {
      return ToolOutcome(ok: false, text: "Effects-lane block \(locked) is on a locked row.", stepSummary: "Effects lane locked")
    }
    var removed: [[String: Any]] = []
    for i in laneSet.reversed() { removed.append(Self.appliedEffectJSON(cut.creatorEffects[i]).merging(["index": i, "on": "lane"]) { a, _ in a }) }
    for i in Set(clips).sorted() { if let e = cut.pieceOwnEffect(i) { removed.append(Self.appliedEffectJSON(e).merging(["clipIndex": i, "on": "clip"]) { a, _ in a }) } }
    for j in Set(overlays).sorted() { if let e = cut.clipOverlayOwnEffect(j) { removed.append(Self.appliedEffectJSON(e).merging(["overlayIndex": j, "on": "overlay"]) { a, _ in a }) } }
    model.change("AI Edit: Remove effect", remake: false) { c in
      var changed = false
      for i in laneSet { changed = c.deleteEffect(i) || changed }       // (from the last, so the earlier keep their places)
      for i in Set(clips) { changed = c.setPieceOwnEffect(i, nil) || changed }
      for j in Set(overlays) { changed = c.setClipOverlayOwnEffect(j, nil) || changed }
      return changed
    }
    if !overlays.isEmpty { model.syncClipOverlayPlayers() }
    if case .effect(let id)? = model.selectedBlock, model.cut.effectIndex(id: id) == nil { model.selectedBlock = nil }
    let names = removed.compactMap { $0["name"] as? String }
    let summary = removed.count == 1 ? "Removed \(names.first ?? "effect")" : "Removed \(removed.count) effects"
    return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "removed": removed, "applied": Self.appliedEffectsJSON(model.cut)]), stepSummary: summary)
  }

  // MARK: - Filters

  /// A filter by name (any case; a former name as the one it has now), one of ours or one of the person's own looks:
  /// its name and whether it's ours. `mine`: their look first where it shares a name with ours.
  static func resolveFilter(_ raw: String, myLooks: [String], mine: Bool = false) -> (name: String, ours: Bool)? {
    let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !lower.isEmpty else { return nil }
    let theirs = myLooks.first { $0.lowercased() == lower }
    if mine, let theirs { return (theirs, false) }
    if let f = Filters.all.first(where: { $0.name.lowercased() == lower }) { return (f.name, true) }
    if let now = Filters.formerNames.first(where: { $0.key.lowercased() == lower })?.value { return (now, true) }
    if let theirs { return (theirs, false) }
    return nil
  }

  static func searchFilters(_ query: String) -> [Filters.Filter] {
    let ranked = LibrarySearch.ranked(Filters.all, query, \.searchItem)
    if !ranked.isEmpty { return ranked }
    let terms = query.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "&" }).map(String.init).filter { $0.count > 1 }
    return Filters.all.filter { f in
      let hay = ([f.name, f.group] + f.words).joined(separator: " ").lowercased()
      return terms.contains { hay.contains($0) }
    }
  }

  static func filterBlockJSON(_ b: EditDocument.FilterBlock, index: Int, row: Int) -> [String: Any] {
    var d: [String: Any] = ["index": index, "id": b.id, "kind": b.kind ?? "filter", "name": b.name ?? (b.isAdjust ? "Adjust" : "Filter"),
                            "from": round3(b.from), "to": round3(b.to), "row": row]
    if let f = b.grade.filter {
      d["filter"] = Filters.shownName(f) ?? f
      d["intensity"] = Int(((b.grade.filterAmount ?? 1) * 100).rounded())
    }
    let adjust = b.grade.adjustValues
    if !adjust.isEmpty {
      var shown: [String: Any] = [:]
      for (k, v) in adjust {
        if let tool = Adjust.tools.first(where: { $0.key == k }) { shown[k] = tool.slider(v) } else { shown[k] = round3(v) }
      }
      d["adjust"] = shown
    }
    return d
  }

  /// Every filter on the video: the filter lane's blocks (by their place), each clip's and each overlay's own.
  static func appliedFiltersJSON(_ c: TimelineCut) -> [String: Any] {
    let rows = c.filterRows
    let blocks = c.filterBlocks.enumerated().map { filterBlockJSON($1, index: $0, row: rows.indices.contains($0) ? rows[$0] : 0) }
    let clips: [[String: Any]] = c.pieces.enumerated().compactMap { i, p in
      p.filter.map { ["clipIndex": i, "filter": Filters.shownName($0) ?? $0, "intensity": Int((p.filterAmount * 100).rounded())] as [String: Any] }
    }
    let overlays: [[String: Any]] = c.clipOverlays.enumerated().compactMap { j, o in
      o.filter.map { ["overlayIndex": j, "filter": Filters.shownName($0) ?? $0, "intensity": Int((o.filterAmount * 100).rounded())] as [String: Any] }
    }
    return ["filterBlocks": blocks, "clips": clips, "overlays": overlays]
  }

  func toolListFilters(args: [String: Any], model: TimelineEditorModel) -> ToolOutcome {
    let applied = Self.appliedFiltersJSON(model.cut)
    if (args["appliedOnly"] as? Bool) == true {
      return ToolOutcome(ok: true, text: Self.encodeJSON(["applied": applied]), stepSummary: "Read the video's filters")
    }
    var list = Filters.all
    if let g = (args["group"] as? String)?.trimmingCharacters(in: .whitespaces), !g.isEmpty {
      guard let match = Filters.groups.first(where: { $0.lowercased() == g.lowercased() }) else {
        return ToolOutcome(ok: false, text: "Unknown group \"\(g)\". Groups: \(Filters.groups.joined(separator: ", ")).", stepSummary: "Unknown filter group")
      }
      list = list.filter { $0.group == match }
    }
    var out: [String: Any] = ["applied": applied, "standardIntensity": Int(Filters.standardAmount * 100), "myLooks": MyLooks.shared.names]
    if let q = (args["query"] as? String)?.trimmingCharacters(in: .whitespaces), !q.isEmpty {
      let found = Self.searchFilters(q).filter { f in list.contains { $0.name == f.name } }
      out["filters"] = found.map { ["name": $0.name, "group": $0.group, "words": $0.words] as [String: Any] }
      out["total"] = found.count
      let lower = q.lowercased()
      let looks = MyLooks.shared.names.filter { $0.lowercased().contains(lower) }
      if !looks.isEmpty { out["myLooksFound"] = looks }
      return ToolOutcome(ok: true, text: Self.encodeJSON(out), stepSummary: "Found \(found.count) filters")
    }
    var groups: [[String: Any]] = []
    for g in Filters.groups {
      let names = list.filter { $0.group == g }.map(\.name)
      if !names.isEmpty { groups.append(["group": g, "filters": names]) }
    }
    out["groups"] = groups
    out["total"] = list.count
    return ToolOutcome(ok: true, text: Self.encodeJSON(out), stepSummary: "Listed \(list.count) filters")
  }

  /// `adjust` (the Adjust panel's slider numbers by key or name) as grade fields, or an error naming the keys.
  static func adjustValues(_ raw: [String: Any]) -> (values: [(key: String, value: Double?)], error: String?) {
    var out: [(key: String, value: Double?)] = []
    for (k, v) in raw.sorted(by: { $0.key < $1.key }) {
      let lower = k.lowercased()
      guard let tool = Adjust.tools.first(where: { $0.key.lowercased() == lower || $0.name.lowercased() == lower }) else {
        return ([], "Unknown adjust \"\(k)\". Use: \(Adjust.tools.map(\.key).joined(separator: ", ")).")
      }
      guard let n = doubleArg(v) else { return ([], "adjust.\(k) takes a number.") }
      let clamped = tool.centred ? min(50, max(-50, n)) : min(100, max(0, n))
      out.append((key: tool.key, value: tool.grade(clamped)))
    }
    return (out, nil)
  }

  func toolApplyFilter(args: [String: Any], model: TimelineEditorModel) -> ToolOutcome {
    model.pause()
    let cut = model.cut
    let rawName = (args["name"] as? String) ?? (args["filter"] as? String)
    let action = (args["action"] as? String)?.lowercased() ?? "apply"
    guard action == "apply" || action == "remove" else {
      return ToolOutcome(ok: false, text: "`action` must be apply or remove.", stepSummary: "Invalid filter action")
    }
    let removing = action == "remove" || rawName.map { ["none", "off", ""].contains($0.trimmingCharacters(in: .whitespaces).lowercased()) } == true
    let looks = MyLooks.shared.names
    var picked: (name: String, ours: Bool)?
    if !removing, let rawName {
      guard let p = Self.resolveFilter(rawName, myLooks: looks, mine: (args["mine"] as? Bool) == true) else {
        let near = Self.searchFilters(rawName).prefix(8).map(\.name)
        return ToolOutcome(ok: false, text: "Unknown filter \"\(rawName)\".\(near.isEmpty ? " Use list_filters to find one." : " Close: \(near.joined(separator: ", ")).")", stepSummary: "Unknown filter")
      }
      picked = p
    }
    let marked = picked.map { TimelineEditorModel.marksOurs($0.name, $0.ours) } ?? false
    let intensityArg = Self.doubleArg(args["intensity"])
    let amount = min(1, max(0, (intensityArg ?? Filters.standardAmount * 100) / 100))
    var adjust: [(key: String, value: Double?)] = []
    if let raw = args["adjust"] {
      guard let dict = raw as? [String: Any] else { return ToolOutcome(ok: false, text: "`adjust` must be an object of slider numbers.", stepSummary: "Invalid adjust") }
      let (vals, err) = Self.adjustValues(dict)
      if let err { return ToolOutcome(ok: false, text: err, stepSummary: "Invalid adjust") }
      adjust = vals
    }

    let index = Self.intArg(args["index"]), clip = Self.intArg(args["clipIndex"]), overlay = Self.intArg(args["overlayIndex"])
    let allClips = (args["allClips"] as? Bool) == true, all = (args["all"] as? Bool) == true
    let from = Self.doubleArg(args["from"]), to = Self.doubleArg(args["to"])
    let whole = (args["wholeVideo"] as? Bool) == true
    if let index, !cut.filterBlocks.indices.contains(index) {
      return ToolOutcome(ok: false, text: cut.filterBlocks.isEmpty ? "The filter lane is empty." : "No filter block \(index) (0…\(cut.filterBlocks.count - 1); list_filters.applied.filterBlocks).", stepSummary: "No such filter block")
    }
    if let clip, !cut.pieces.indices.contains(clip) { return ToolOutcome(ok: false, text: "No clip \(clip) (0…\(max(0, cut.pieces.count - 1))).", stepSummary: "No such clip") }
    if let overlay, !cut.clipOverlays.indices.contains(overlay) { return ToolOutcome(ok: false, text: "No overlay \(overlay).", stepSummary: "No such overlay") }
    if !adjust.isEmpty && (clip != nil || allClips || overlay != nil) {
      return ToolOutcome(ok: false, text: "`adjust` goes on filter-lane blocks (a range, the whole video or an `index`); for a clip's own Adjust use set_color_adjust.", stepSummary: "Invalid adjust target")
    }

    // MARK: remove
    if removing {
      var blocks: [Int] = [], clips: [Int] = [], overlays: [Int] = []
      if let index { blocks.append(index) }
      if let clip { clips.append(clip) }
      if allClips || all { clips += cut.pieces.indices.filter { cut.pieces[$0].filter != nil } }
      if let overlay { overlays.append(overlay) }
      if all {
        blocks += cut.filterBlocks.indices
        overlays += cut.clipOverlays.indices.filter { cut.clipOverlays[$0].filter != nil }
      } else if from != nil || to != nil {
        let a = from ?? 0, b = to ?? cut.videoLength
        blocks += cut.filterBlocks.indices.filter { LaneOrder.overlap((cut.filterBlocks[$0].from, cut.filterBlocks[$0].to), (a, b)) }
      } else if whole {
        blocks += cut.filterBlocks.indices
      }
      let anyTarget = index != nil || clip != nil || overlay != nil || allClips || all || from != nil || to != nil || whole
      guard anyTarget else {
        return ToolOutcome(ok: false, text: "Say which filter to remove: `index`, `clipIndex`, `allClips`, `overlayIndex`, a `from`–`to` range, `wholeVideo` (the filter lane's blocks) or `all: true`.", stepSummary: "No filter removed")
      }
      let blockSet = Array(Set(blocks)).sorted(by: >)
      if let locked = blockSet.first(where: { model.isRowLocked(.filter, row: model.clampedRow(.filter, index: $0)) }) {
        return ToolOutcome(ok: false, text: "Filter block \(locked) is on a locked row.", stepSummary: "Filter lane locked")
      }
      var changed = false
      model.change("AI Edit: Remove filter", remake: false) { c in
        for i in blockSet { changed = c.deleteFilterBlock(i) || changed }
        for i in Set(clips) where c.pieces[i].filter != nil { c.setFilter(i, nil); changed = true }
        for j in Set(overlays) where c.clipOverlays[j].filter != nil { c.setClipOverlayFilter(j, nil); changed = true }
        return changed
      }
      if !overlays.isEmpty { model.syncClipOverlayPlayers() }
      if case .filter(let id)? = model.selectedBlock, model.cut.filterIndex(id: id) == nil { model.selectedBlock = nil }
      model.redraw()
      let n = blockSet.count + Set(clips).count + Set(overlays).count
      return ToolOutcome(ok: changed, text: Self.encodeJSON(["ok": changed, "removedBlocks": blockSet.count, "clipsCleared": Set(clips).count,
                                                             "overlaysCleared": Set(overlays).count, "applied": Self.appliedFiltersJSON(model.cut)]),
                         stepSummary: changed ? "Removed \(n) filter\(n == 1 ? "" : "s")" : "No filter to remove")
    }

    guard picked != nil || !adjust.isEmpty || (index != nil && intensityArg != nil) || (index != nil && (from != nil || to != nil)) else {
      return ToolOutcome(ok: false, text: "Give a filter `name` (list_filters), `adjust` values, or `name: \"none\"` to remove.", stepSummary: "No filter given")
    }
    let shownName = picked.map { $0.ours ? $0.name : (MyLooks.shared.current($0.name) ?? $0.name) }

    // MARK: a clip's or clips' own filter
    if clip != nil || allClips {
      guard let picked else { return ToolOutcome(ok: false, text: "Give a filter `name` for the clips.", stepSummary: "No filter given") }
      let targets = allClips ? Array(cut.pieces.indices) : [clip!]
      model.change("AI Edit: Filter", remake: false) { c in
        for i in targets { c.setFilter(i, picked.name, amount: amount, builtIn: marked) }
        return true
      }
      model.redraw()
      let what = allClips ? "all \(targets.count) clips" : "clip \(targets[0] + 1)"
      return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "filter": shownName ?? picked.name, "intensity": Int((amount * 100).rounded()),
                                                          "clips": targets, "applied": Self.appliedFiltersJSON(model.cut)]),
                         stepSummary: "\(shownName ?? picked.name) filter on \(what)")
    }

    // MARK: an overlay's own filter
    if let overlay {
      guard let picked else { return ToolOutcome(ok: false, text: "Give a filter `name` for the overlay.", stepSummary: "No filter given") }
      model.change("AI Edit: Filter", remake: false) { c in c.setClipOverlayFilter(overlay, picked.name, amount: amount, builtIn: marked); return true }
      model.syncClipOverlayPlayers()
      model.redraw()
      return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "filter": shownName ?? picked.name, "intensity": Int((amount * 100).rounded()), "overlayIndex": overlay]),
                         stepSummary: "\(shownName ?? picked.name) filter on overlay \(overlay + 1)")
    }

    /// A block's look: the filter picked (at `amount`, or its own strength when only the strength or times change), Adjust.
    func graded(_ g: EditDocument.Grade, isNew: Bool) -> EditDocument.Grade {
      var g = g
      if let picked {
        g.filter = picked.name
        g.filterBuiltin = marked ? true : nil
        g.filterAmount = intensityArg != nil || isNew || g.filterAmount == nil ? amount : g.filterAmount
      } else if intensityArg != nil, g.filter != nil {
        g.filterAmount = amount
      }
      for (k, v) in adjust { g = g.adjusting(k, v) }
      return g
    }

    // MARK: change a filter-lane block
    if let index {
      if model.isRowLocked(.filter, row: model.clampedRow(.filter, index: index)) {
        return ToolOutcome(ok: false, text: "That filter lane row is locked.", stepSummary: "Filter lane locked")
      }
      let id = cut.filterBlocks[index].id
      model.change("AI Edit: Change filter", remake: false) { c in
        guard var k = c.filterIndex(id: id) else { return false }
        c.setFilterBlockGrade(k, graded(c.filterBlocks[k].grade, isNew: false))
        if let shownName, !c.filterBlocks[k].isAdjust { c.renameFilterBlock(k, shownName) }
        if from != nil || to != nil || whole {
          let base = c
          if whole { c.moveFilterBlock(k, to: 0); c.trimFilterBlockEnd(k, to: c.duration) }
          else if let from, let to { c.trimFilterBlockEnd(k, to: to); c.trimFilterBlockStart(k, to: from); c.trimFilterBlockEnd(k, to: to) }
          else if let from { c.moveFilterBlock(k, to: from) }
          else if let to { c.trimFilterBlockEnd(k, to: to) }
          k = c.settleFilterBlock(k, from: base)
        }
        return true
      }
      model.redraw()
      guard let k = model.cut.filterIndex(id: id) else { return ToolOutcome(ok: false, text: "The block is gone.", stepSummary: "Change filter failed") }
      model.selectedBlock = .filter(id)
      let b = model.cut.filterBlocks[k]
      var out = Self.filterBlockJSON(b, index: k, row: model.cut.filterRows[k])
      out["ok"] = true; out["action"] = "change"
      return ToolOutcome(ok: true, text: Self.encodeJSON(out), stepSummary: "Changed \(TimelineEditorModel.filterBlockName(b)) (\(Self.fmt(b.from))–\(Self.fmt(b.to))s)")
    }

    // MARK: a new filter-lane block over a range or the whole video
    guard !cut.pieces.isEmpty, cut.duration >= TimelineCut.shortest else {
      return ToolOutcome(ok: false, text: "The video has no clips to filter.", stepSummary: "No video")
    }
    let a: Double, b: Double
    if whole || (from == nil && to == nil) { a = 0; b = cut.duration }
    else {
      a = max(0, from ?? model.time)
      b = min(cut.duration, to ?? cut.duration)
    }
    guard b - a >= TimelineCut.shortest - 1e-9, a < cut.duration else {
      return ToolOutcome(ok: false, text: "The range must be inside the video (0–\(Self.fmt(cut.duration))s) and at least \(TimelineCut.shortest)s long.", stepSummary: "Invalid filter range")
    }
    let kind = picked != nil ? "filter" : "adjust"
    var made: String?, locked = false, full = false
    model.change("AI Edit: Filter", remake: false) { c in
      let before = c
      let name = kind == "adjust" ? c.nextAdjustName : (shownName ?? "Filter")
      guard let i = c.addFilterBlock(kind: kind, name: name, grade: graded(EditDocument.Grade(), isNew: true), at: a) else {
        full = c.filterBlocks.count >= TimelineCut.filterBlockLimit
        return false
      }
      // its ends set as a drag of them sets them (the end first: the block starts at the clip's start, before `a`), then its row
      let placed = c
      c.trimFilterBlockEnd(i, to: b)
      c.trimFilterBlockStart(i, to: a)
      c.trimFilterBlockEnd(i, to: b)
      let k = c.settleFilterBlock(i, from: placed)
      if model.isRowLocked(.filter, row: min(c.filterRows[k], BlockLanes.rowsShown - 1)) { c = before; locked = true; return false }
      made = c.filterBlocks[k].id
      return true
    }
    if locked { return ToolOutcome(ok: false, text: "The filter lane row it would go on is locked.", stepSummary: "Filter lane locked") }
    guard let made, let k = model.cut.filterIndex(id: made) else {
      return ToolOutcome(ok: false, text: full ? "Use up to \(TimelineCut.filterBlockLimit) filter blocks in one video." : "Couldn't add a filter block there.", stepSummary: "Add filter failed")
    }
    model.selectedBlock = .filter(made)
    model.redraw()
    let block = model.cut.filterBlocks[k]
    var out = Self.filterBlockJSON(block, index: k, row: model.cut.filterRows[k])
    out["ok"] = true; out["action"] = "add"
    let span = abs(block.from) < 0.001 && abs(block.to - model.cut.duration) < 0.001 ? "the whole video" : "\(Self.fmt(block.from))–\(Self.fmt(block.to))s"
    return ToolOutcome(ok: true, text: Self.encodeJSON(out), stepSummary: "\(TimelineEditorModel.filterBlockName(block)) on \(span)")
  }
}
