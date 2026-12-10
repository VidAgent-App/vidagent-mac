// Edit Pilot's guide tools (LocalToolGroups.swift): `get_capabilities`, a compact catalogue of what VidAgent's editor can
// do and which Edit Pilot tool does each everyday request, so the AI stops faking things it has a tool for. Each line
// names the tools it needs: when one isn't in this session the line's fallback is shown instead, so the guide never
// sends the AI to a tool it can't call. The whole guide is about 5k tokens; a topic returns its own section.
import Foundation
import VideoAgentCore

/// The catalogue itself: pure data and text, so tests can check every topic and the size.
enum CapabilityGuide {
  struct Line {
    let intent: String
    /// Every tool this way needs; when one is missing the fallback is shown (or the line is left out).
    let tools: [String]
    let how: String
    let fallback: String?

    init(_ intent: String, _ tools: [String], _ how: String, else fallback: String? = nil) {
      self.intent = intent
      self.tools = tools
      self.how = how
      self.fallback = fallback
    }
  }

  struct Section {
    let id: String
    let aliases: [String]
    let title: String
    let lines: [Line]
    /// Always shown: limits, gotchas, what isn't possible.
    let notes: [String]
  }

  static let sections: [Section] = [
    Section(id: "basics", aliases: ["start", "workflow", "patch", "json", "overview"], title: "How to work", lines: [
      Line("see the edit", ["get_timeline_state"], "get_timeline_state (indices, times, media ids, stickers); get_transcript for words and pauses; get_local_edit for the full JSON."),
      Line("look before placing", ["export_item_frame"], "export_item_frame {target:\"piece\", index:0, timelineTime:5} or get_frames {clip, times:[…]}; read_text for words on screen; best_frame for a sharp still."),
      Line("check after editing", ["render_preview"], "render_preview {from:4, to:6, frames:2}: the composed frame (texts, stickers, effects, grade). Fix what looks wrong."),
      Line("anything without its own tool", ["patch_local_edit"], "patch_local_edit {patch:{…}, why:\"…\"}: an RFC 7396 merge patch on the edit (get_local_edit first)."),
    ], notes: [
      "Times: timeline seconds (0 = start) everywhere, except pieces[].in/out and pieces[].keyframes[].t, which are SOURCE seconds of that clip.",
      "A merge patch REPLACES whole arrays: to add one text/sticker/effect, send the full array from get_local_edit with yours added (keep every other item and its id).",
      "Positions: stickers, shapes and overlays use shares of the frame (x, y their middle, 0..1); texts use pixels (top from the frame's top edge).",
      "Never fake a feature with a text box (a highlight, an arrow, a button). Call get_capabilities {topic} before saying something can't be done.",
      "To change only part of a clip (speed, zoom, colour) split_clip at its edges first, then change the middle piece.",
    ]),
    Section(id: "text", aliases: ["title", "titles", "lower third", "typewriter", "font", "callout", "words", "animation", "text animation"], title: "Text and titles", lines: [
      Line("title, callout, styled or animated text", ["manage_text", "list_text_styles"], "list_text_styles for the looks and animations, then manage_text to add/change one (style, font, colour, outline, enter/exit/loop).",
           else: "add_text_overlay {text:\"MY TITLE\", start:0, duration:3, size:110, topFraction:0.2}; style it with patch_local_edit on texts[i] (below)."),
      Line("change or remove a text", ["edit_text_overlay"], "edit_text_overlay {textIndex, text?, colorHex?, size?, start?, end?}; delete_text_overlay {textIndex}."),
      Line("typewriter / animated in or out", ["patch_local_edit"], "texts[i].enter {kind:\"type\" (typewriter; also type-1, dotty-cursor, random-type)|\"fade\"|\"rise\"|\"pop\"|\"wipe\"|\"wave\"|\"bounce\", dur:1}; exit the same kinds; loop {kind:\"float\"|\"beat\"|\"wobble\"|\"glow\"|\"wave\", speed:1}."),
      Line("look", ["patch_local_edit"], "texts[i].look {fill:\"#ffffff\", outline:4, outlineColor:\"#000000\", shadow, glow, glowColor, box (a background box)}; typography {bold, italic, spacing, curve, runs:[{line:0, from:4, to:9, color:\"#ffe14d\", scale:1.2}]} colours one word."),
      Line("lower third (name + role)", ["manage_shape"], "two texts low on the frame (name size ~70 at topFraction 0.78, role size ~44 just under it) plus manage_shape {kind:\"rounded\", color, opacity:0.8} behind them as a bar (layer below the texts)."),
      Line("intro title card / outro card (\"follow for more\")", ["manage_shape", "manage_text"], "manage_text {action:\"add\", preset:\"title\", text, from, to, enter:\"pop\", card:{color:\"#111111\"}} — `card` adds the full-frame backdrop behind the words in the same step (opacity 0.6 lets the footage show). Text alone over live footage isn't a card."),
    ], notes: [
      "Emoji work inside any text (\"🔥\"), so an emoji sticker can be a large text when no sticker tool is available.",
    ]),
    Section(id: "shapes", aliases: ["highlight", "box", "circle", "arrow", "underline", "point", "shape", "progress bar"], title: "Shapes: highlight, box, circle, arrow, underline", lines: [
      Line("highlight words on screen", ["manage_shape"], "look first (read_text / export_item_frame), then manage_shape {preset:\"highlight\", x, y, width, height (≈ the letters' height), from, to, enter:\"wipe\"}."),
      Line("outline or highlight words on a freeze or photo", ["patch_local_edit"], "patch_local_edit pieces/<i>/highlights [{kind:\"outline\"|\"highlighter\", words:\"ORGANIC CANE SUGAR\", near?:\"INGREDIENTS\", at (seconds into the piece), to?}]: placed on the printed words and kept on them through the piece's zoom and keyframes."),
      Line("circle / box / point / underline something", ["manage_shape"], "manage_shape {preset:\"circle\"|\"box\"|\"arrow\"|\"underline\", x, y, width, height, rotate (arrow points right at 0°), color:\"#ff3b30\", enter:\"pop\", loop:\"beat\"}."),
      Line("progress bar", ["manage_shape", "patch_local_edit"], "manage_shape {kind:\"square\", x:-0.5, y:0.99, width:1, height:0.012, from:0, to:<end>}, then patch overlays[i].keyframes [{t:0, x:-0.5}, {t:<length>, x:0.5}] so it slides in across the video."),
      Line("change / delete a shape", ["manage_shape"], "manage_shape {action:\"update\"|\"delete\", index} (index from get_timeline_state.stickers)."),
    ], notes: [
      "Shapes are real Stickers-lane layers drawn everywhere (preview and export). Kinds: square, rounded, circle, triangle, line, arrow; outline:true for an outline only.",
    ]),
    Section(id: "effects", aliases: ["effect", "shake", "glitch", "flash", "vhs", "grain", "blur", "spotlight"], title: "Video effects", lines: [
      Line("an effect (shake, glitch, flash, blur, VHS…)", ["list_effects", "apply_effect"], "list_effects (search by word), then apply_effect over a time range or on one clip; remove_effect to take it off.",
           else: "patch_local_edit creatorEffects:[{id:\"fx1\", kind:\"shake\"|\"flash\"|\"blur\"|\"zoomBlur\"|\"rgb\"|\"strobe\"|\"vhs\"|\"grain\"|\"glow\"|\"leak\"|\"bw\", from, to, options:{amount:\"1\"}, images:[]}]."),
      Line("shake / flash on the beat", ["find_beats"], "find_beats {clip} on the music, then one short effect (≈0.25 s) per beat, or a velocity effect on the piece."),
      Line("a named video effect", ["patch_local_edit", "library:effects"], "creatorEffects:[{id:\"fx1\", kind:<id from list_effects>, from, to, options:{}, images:[]}]; object \"all\" also covers overlays."),
    ], notes: []),
    Section(id: "filters", aliases: ["filter", "color", "colour", "grade", "warm", "black and white", "b&w", "bw", "mono", "look", "lut"], title: "Filters and colour", lines: [
      Line("a filter on the video", ["list_filters", "apply_filter"], "list_filters, then apply_filter (whole video, a clip, or a time range). A filter on a range is an adjustment layer: it colours the main video and the overlay clips showing then, not the texts and stickers over them.",
           else: "set_color_adjust {allClips:true, filter:<a look's name>, filterAmount:0.8}, or its adjust numbers for a grade with no look to hand."),
      Line("warm / cool / brighter / punchier", ["set_color_adjust"], "set_color_adjust {allClips:true, adjust:{temperature:0.25, saturation:1.1, contrast:1.05, brightness:0.05, highlights, shadows, vignette, fade}} (contrast, saturation rest at 1; the rest at 0)."),
      Line("black and white (or a filter) for one section only", ["apply_filter"], "apply_filter {name:<a name from list_filters>, from:5, to:9, intensity:100}: an adjustment layer over the main video and the overlays showing then; for black and white with no look to hand, apply_filter {from:5, to:9, adjust:{saturation:-50}}.",
           else: "filterBlocks:[{id:\"fb1\", from:5, to:9, kind:\"adjust\", name:\"Adjust\", grade:{saturation:0}}] (across cuts, over the overlays too)."),
      Line("match or check colour", ["inspect_color_scopes"], "inspect_color_scopes (skin tone, clipping, shot-match deltas)."),
    ], notes: []),
    Section(id: "transitions", aliases: ["transition", "dissolve", "whip", "between clips"], title: "Transitions", lines: [
      Line("transition between clips", ["set_transition"], "set_transition {kind:\"dissolve\"|\"fade\"|\"zoom\"|\"slide\"|\"whip\"|\"blur\", duration:0.4, clipIndex:<incoming clip>} or allCuts:true; kind \"none\" removes."),
      Line("more kinds", ["patch_local_edit"], "transitions:[{at:<cut time>, kind:\"push\"|\"wipe\"|\"flash\"|\"dip\"|\"zoomIn\"|\"spin\"|\"glitch\"|\"leak\"|\"iris\"|\"pageTurn\"…, dur:0.3, dir:\"left\"}]."),
    ], notes: [
      "A transition sits on a cut: a video with one clip has none; split_clip first to make a cut.",
    ]),
    Section(id: "zoom", aliases: ["keyframes", "keyframe", "punch in", "ken burns", "pan", "zoom in", "camera", "move"], title: "Zoom, pan and keyframes", lines: [
      Line("zoom in on a face / a moment", ["zoom_in"], "zoom_in (a punch-in or a smooth push at a time, centred where you say; look at the frame first).",
           else: "split_clip at the moment's edges, then set_clip_transform {target:\"piece\", index, fromZoom:1, toZoom:1.3, fromX:0, toX:<px>, ease:\"ease\"}; static: zoom:1.4 with x/y in pixels."),
      Line("keyframed move on a clip", ["patch_local_edit"], "pieces[i].keyframes [{t:<source s>, zoom:1, x:0, y:0}, {t:<source s>, zoom:1.5, x:-80, y:120, ease:{kind:\"ease\"}}] (x, y px; t SOURCE seconds)."),
      Line("keyframes on text / sticker / overlay", ["patch_local_edit"], "texts[i]/overlays[i]/clipOverlays[i].keyframes [{t (seconds into it), x, y, zoom, rotate, opacity}]."),
    ], notes: [
      "set_clip_transform on a piece: x/y pixels, zoom a multiplier; on an overlay: x/y shares, zoom its width share.",
    ]),
    Section(id: "layouts", aliases: ["split screen", "split", "side by side", "grid", "layout", "pip", "picture in picture", "overlays", "overlay"], title: "Split screen, picture in picture, overlays", lines: [
      Line("split screen (two clips)", ["split_screen"], "split_screen (top/bottom or left/right with the clips you name).",
           else: "keep clip A on the main track and crop_item it to the top half; manage_overlay {action:\"add\", clip:<B>, from, duration, x:0.5, y:0.75, size:1} and crop_item {target:\"overlay\", index, top:0.25, height:0.5} so each fills half."),
      Line("picture in picture", ["manage_overlay"], "manage_overlay {action:\"add\", clip:<media id>, from:3, duration:5, x:0.78, y:0.2, size:0.35}; round it with clipOverlays[i].mask {kind:\"rectangle\", corners:30}."),
      Line("move / resize / fade an overlay", ["manage_overlay"], "manage_overlay {action:\"update\", overlayIndex, x, y, size, rotate, opacity, blend:\"screen\"}; delete with action \"delete\"."),
      Line("B-roll cutaway", ["manage_overlay"], "manage_overlay {action:\"add\", clip:<media id>, from, duration, x:0.5, y:0.5, size:1} (or smaller size/box for PIP/card — always use clipOverlays, never legacy broll).",
           else: "patch_local_edit clipOverlays:[{clip, in:0, out:3, from, x:0.5, y:0.5, size:1}]."),
    ], notes: [
      "Media ids come from get_timeline_state.media; add_media brings in what the person picked and Library pieces (topic \"media\").",
    ]),
    Section(id: "media", aliases: ["add media", "add clip", "insert", "import", "library", "selected", "picked", "selected media",
                                   "attachment", "colour card", "color card", "background card", "gradient", "b-roll clip"], title: "Adding media", lines: [
      Line("put media on the timeline", ["add_media"], "add_media {ids:[<media id>…], to:\"main\"|\"overlay\", at:<s>} (main: at the cut nearest at, or position \"start\"/\"end\"; in/out keep part of one video)."),
      Line("the clips the person picked (\"add these\", \"use the one I selected\")", ["add_media"], "get_timeline_state.selectedMedia, then add_media {selected:true, to, at} (their trims come along)."),
      Line("a colour card, gradient, moving background, green-screen graphic, intro/end title", ["list_library", "add_media"], "list_library {category, query}, then add_media {ids:[\"library.black\"], duration:3} (library.shade + color:\"#hex\" for any colour); drawn on this Mac at the video's shape."),
      Line("a picture attached to the message", ["add_media"], "add_media {attachment:0} (it joins the project's media)."),
    ], notes: [
      "Their photo library isn't reachable from AI Edit: ask them to import from it in the Media panel (Import), then it's project media.",
    ]),
    Section(id: "graphics", aliases: ["graphic", "subscribe", "countdown", "timer", "chart", "bar chart", "stat", "motion graphics", "button"], title: "Graphics (subscribe, countdown, charts…)", lines: [
      Line("a subscribe button, countdown or chart", ["manage_shape", "manage_text"], "build it from texts + manage_shape: a subscribe button is a red rounded shape + white \"SUBSCRIBE\" text (pop in, beat loop); a countdown is 3 one-second texts 3, 2, 1 (pop); a bar chart is one shape per bar with its value as text."),
    ], notes: []),
    Section(id: "captions", aliases: ["caption", "subtitles", "subtitle"], title: "Captions", lines: [
      Line("captions from the speech", ["generate_captions"], "generate_captions {style:\"bold\"|\"clean\"|\"minimal\"|\"hype\", highlightKeywords:true} (on the device; it captions the main track, voice-overs and talking overlay clips)."),
      Line("caption colour, font, size, all caps, box", ["style_captions"], "style_captions {textColor:\"yellow\", highlightColor, backgroundColor:\"none\", outlineColor, font, bold:true, uppercase:true, size:72} (every line, or from/to for some); style_captions {list:true} names styles and fonts."),
      Line("a named caption style", ["style_captions"], "style_captions {style:<id>} switches among the caption styles on this Mac (style_captions {list:true} names them)."),
    ], notes: [
      "Captions come from the transcript: a clip with no speech gets none. Don't type captions as texts.",
    ]),
    Section(id: "audio", aliases: ["music", "sound", "sfx", "voice", "duck", "volume", "silence", "silences", "filler", "noise", "fade audio", "voiceover"], title: "Music, sound and voice", lines: [
      Line("add music", ["add_media", "auto_duck_music"], "a song in the project's media: add_media {ids:[<clipId>], at:0}, then auto_duck_music (no song there: ask the person to import one in the Media panel). A song with a few sung words is music to the captions; one sung all the way through counts as a voice-over and its lyrics replace the video's captions where it plays, so pick an instrumental one when the video has captions."),
      Line("sound effects (whoosh, pop, click…)", ["patch_local_edit", "library:sounds"], "audio.sounds:[{sound:\"whoosh\", at:<s>}] (built-in, levelled for you)."),
      Line("duck music under the voice", ["auto_duck_music"], "auto_duck_music {duckDb:-14, fadeSeconds:0.35}."),
      Line("volume / fades / mute", ["manage_audio_track"], "manage_audio_track {trackIndex, volumePercent, fadeInSeconds, fadeOutSeconds}; clips: set_clip_audio {clipIndex|allClips, volumePercent:0..200}."),
      Line("clean up the voice", ["set_clip_audio"], "set_clip_audio {allClips:true, reduceNoise:true, voiceEnhance:0.6}."),
      Line("remove silences / filler words", ["remove_silences"], "remove_silences {minPauseSeconds:0.5}; remove_filler_words; check the joins with listen."),
      Line("check the mix", ["inspect_audio_mix"], "inspect_audio_mix (loudness, speech masked by music)."),
    ], notes: [
      "Live mic recordings aren't captured from AI Edit.",
    ]),
    Section(id: "speed", aliases: ["slow motion", "slow-mo", "slowmo", "fast", "speed up", "reverse", "freeze", "freeze frame", "boring"], title: "Speed, freeze frames, cutting", lines: [
      Line("slow-mo / speed up a part", ["split_clip", "set_clip_speed"], "split_clip {times:[a, b]}, then set_clip_speed {clipIndex:<middle>, speed:0.5 or 2}; smooth slow-mo: pieces[i].smooth \"flow\"; reverse:true plays it backwards."),
      Line("speed ramp", ["patch_local_edit"], "pieces[i].curve {points:[[0,1],[0.5,0.3],[1,1]], timing:\"time\"}."),
      Line("freeze frame (+ title)", ["freeze_frame_at"], "freeze_frame_at {time} (adds a 3 s still), then add a text over it."),
      Line("cut / trim / reorder", ["cut_range"], "cut_range {from, to}; split_clip; trim_clip {clipIndex, trimStartBySeconds}; delete_clips; reorder_clip; duplicate_clip."),
      Line("undo", ["undo_last_edit"], "undo_last_edit {steps} / redo_last_edit."),
    ], notes: []),
    Section(id: "crop", aliases: ["masks", "mask", "chroma", "green screen", "background", "blur background", "remove background", "cutout", "reframe", "crop to face"], title: "Crop, masks, chroma key, background", lines: [
      Line("crop / crop to a face", ["crop_item"], "export_item_frame to see it, then crop_item {target:\"piece\", index, left, top, width, height} (0..1 of the upright frame); or a zoom with set_clip_transform."),
      Line("mask (circle, heart, text…)", ["patch_local_edit"], "pieces[i].mask / clipOverlays[i].mask {kind:\"circle\"|\"rectangle\"|\"heart\"|\"star\"|\"text\"|\"horizontal\"|\"mirror\", x, y (−0.5..0.5 from the middle), w, h, feather, corners, invert}."),
      Line("green screen", ["patch_local_edit"], "clipOverlays[i].chroma {color:\"#00ff00\", intensity:0.5, shadow:0, feather:0.1}."),
      Line("blur / replace the background behind a person", ["patch_local_edit"], "pieces[i].background {subject:\"person\", background:\"blur\"} (or \"#1e90ff\") via patch_local_edit: on-device Auto removal; check with render_preview."),
      Line("blur the room behind a cut-out person on an overlay (a talking head on V2)", ["blur_behind"], "blur_behind {overlayIndex, strength:3}: an overlay's own Background isn't drawn, so this puts a blurred copy of the clip just under it (every cut-out overlay of that clip)."),
      Line("check a cut-out", ["inspect_cutout"], "inspect_cutout {piece|overlay, at}."),
    ], notes: []),
    Section(id: "stickers", aliases: ["sticker", "emoji", "gif"], title: "Stickers and emoji", lines: [
      Line("a sticker (emoji, arrow, icon…)", ["add_text_overlay", "manage_shape"], "an emoji in a big text (add_text_overlay {text:\"😂\", size:180}), manage_shape for arrows and circles, or a picture from the project's media with manage_stickers_and_text_advanced {action:\"add_image_sticker\"}."),
    ], notes: []),
    Section(id: "format", aliases: ["aspect", "aspect ratio", "1:1", "16:9", "9:16", "canvas", "square", "fade out", "fade to black", "ending"], title: "Format, canvas, fades", lines: [
      Line("change aspect ratio", ["set_aspect_ratio"], "set_aspect_ratio {ratio:\"9:16\"|\"16:9\"|\"1:1\"|\"4:3\"|\"4:5\"} (crops refit); then check framing with render_preview."),
      Line("fade out at the end", ["patch_local_edit"], "pieces[last].exit {kind:\"fade\", dur:1} (fades to the background, black); music: manage_audio_track {fadeOutSeconds:1.5}."),
      Line("fade in / clip animations / combos", ["set_clip_animation"], "set_clip_animation {pieceIndex, enterKind:\"fade\", enterDur:0.6} or {listCatalog:true} for moves, presets, and combos."),
      Line("markers (timeline & clip)", ["manage_clip_markers"], "manage_clip_markers {action:\"add\", scope:\"timeline\"|\"clip\", time, label}; timeline_settings {action:\"set\", inPoint, outPoint}."),
      Line("tracks (lock/hide/mute), compounds, link groups, gaps", ["manage_tracks", "manage_compound_clip", "manage_link_group", "timeline_settings"], "manage_tracks (unlock_all/lock/hide/mute), manage_compound_clip, manage_link_group, timeline_settings (magnet/linkage/close_all_gaps/playback)."),
      Line("pro clip operations (replace, V1↔Overlay, split all, Q/W, deactivate, paste attributes, extract audio)", ["clip_operations"], "clip_operations {action: \"replace\"|\"move_to_overlay\"|\"move_to_main\"|\"split_all\"|\"delete_left\"|\"delete_right\"|\"deactivate\"|\"copy_paste_attributes\"|\"extract_audio\"|\"sync_video_to_sound\"|\"arrange_layer\"}."),
      Line("mask, chroma key, cutout, video enhance, advanced speed/color/audio, keyframes", ["set_mask", "set_chroma_key", "set_cutout", "set_video_enhance", "set_speed_advanced", "set_color_advanced", "set_audio_advanced", "manage_keyframes"], "Direct inspector tools work on both main-track pieces (`pieceIndex`) and V2+ overlays (`overlayIndex`), all ⌘Z undoable."),
    ], notes: []),
    Section(id: "cover", aliases: ["thumbnail", "cover image"], title: "Cover", lines: [
      Line("set the cover / thumbnail", ["patch_local_edit"], "cover {time:<s>, layers:[{kind:\"text\", text:\"Two lines\\nof words\", x:0.5, y:0.35, size:0.075}]}."),
    ], notes: []),
    Section(id: "export", aliases: ["render", "save video", "share"], title: "Export", lines: [
      Line("export the video", ["export"], "export {} renders and saves it on this Mac (graphics_only:true for a transparent graphics .mov)."),
    ], notes: []),
    Section(id: "limits", aliases: ["not possible", "limits", "can't", "cannot"], title: "What isn't possible, and what isn't obvious", lines: [], notes: [
      "Work with the project's own media, shapes and texts: there is no stock music, sticker or graphics library to draw on, and nothing here generates pictures, video or voices.",
      "Possible but not obvious: a highlight or arrow (manage_shape), a progress bar (a shape with x keyframes via manage_keyframes), a countdown (timed texts), one coloured word (texts[i].typography.runs), a section in black and white (apply_filter over a range), footage inside letters (set_mask kind:\"text\"), HSL/curves/wheels (set_color_advanced), voice filters (set_audio_advanced).",
    ]),
  ]

  /// Topic ids, in order.
  static var topicIDs: [String] { sections.map(\.id) }

  /// The section a topic names (its id, an alias, or a word of either), nil when none matches.
  static func section(for rawTopic: String) -> Section? {
    let topic = rawTopic.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    guard !topic.isEmpty else { return nil }
    if let s = sections.first(where: { $0.id == topic || $0.aliases.contains(topic) }) { return s }
    // "zoom/keyframes", "layouts / split screen": try each part
    let parts = topic.split(whereSeparator: { "/,;|".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    for p in parts where p != topic {
      if let s = sections.first(where: { $0.id == p || $0.aliases.contains(p) }) { return s }
    }
    // a plural or a longer phrase: an id or alias inside it, or it inside one
    for s in sections {
      for name in [s.id] + s.aliases where topic.contains(name) || (topic.count >= 4 && name.contains(topic)) {
        return s
      }
    }
    return nil
  }

  static func render(_ s: Section, available: Set<String>) -> String {
    var out = ["## \(s.title) (topic \"\(s.id)\")"]
    for line in s.lines {
      if line.tools.allSatisfy(available.contains) {
        out.append("- \(line.intent): \(line.how)")
      } else if let fb = line.fallback {
        out.append("- \(line.intent): \(fb)")
      }
    }
    out.append(contentsOf: s.notes.map { "- Note: \($0)" })
    return out.joined(separator: "\n")
  }

  /// The guide for a topic (its section), or the whole guide with no topic. An unknown topic gets the topic list.
  static func text(topic: String?, available: Set<String>) -> String {
    let header = "VidAgent capabilities for AI Edit. Topics: \(topicIDs.joined(separator: ", ")). Lines name the tool to call; patch_local_edit lines name edit-document fields."
    if let topic, !topic.trimmingCharacters(in: .whitespaces).isEmpty {
      guard let s = section(for: topic) else {
        return "No topic \"\(topic)\". \(header)\nCall get_capabilities with no topic for everything."
      }
      return render(s, available: available)
    }
    return ([header] + sections.map { render($0, available: available) }).joined(separator: "\n\n")
  }
}

extension LocalTimelineBridge {
  nonisolated static let guideToolDefinitions: [[String: Any]] = [
    tool("get_capabilities", "What VidAgent's editor can do and which tool does each everyday request (titles, highlights, shapes, effects, filters, transitions, zoom/keyframes, split screen/PiP, graphics, captions, music/voice, speed, crop/masks/background, stickers, aspect ratio, cover, export), with example calls and the edit-document fields for patch_local_edit. Call it with a topic before saying something can't be done, or before using patch_local_edit for something unfamiliar.", properties: [
      "topic": ["type": "string", "description": "Optional: \(CapabilityGuide.topicIDs.joined(separator: ", ")) (or a word like highlight, lower third, split screen, music). Leave out for the whole guide."]
    ])
  ]

  static let guideToolGuideline = "Before saying something can't be done, or before reaching for `patch_local_edit` for a feature you haven't used, call `get_capabilities` with a topic (e.g. {\"topic\":\"shapes\"}): it says which tool does it."

  /// Every tool this session can call: Edit Pilot's own and the on-device ones.
  func availableToolNames() -> Set<String> {
    var names = Set((Self.toolDefinitions + Self.onDeviceToolFallbackDefinitions).compactMap { $0["name"] as? String })
    // the libraries this build has, so the guide's lines about one it lacks are left out (CapabilityGuide.Line.tools)
    if Offered.effects { names.insert("library:effects") }
    if Offered.sounds { names.insert("library:sounds") }
    return names
  }

  func runGuideTool(name: String, args: [String: Any], model: TimelineEditorModel, desktop: MacEditorState) async -> ToolOutcome? {
    guard name == "get_capabilities" else { return nil }
    let topic = (args["topic"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    let text = CapabilityGuide.text(topic: topic, available: availableToolNames())
    let label = (topic?.isEmpty == false) ? "Read the guide: \(topic!)" : "Read the capability guide"
    return ToolOutcome(ok: true, text: text, stepSummary: label)
  }
}
