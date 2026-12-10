// Edit Pilot's and the local connector's timeline and inspector tools (LocalToolGroups.swift):
//
// Timeline mechanics (6 tools):
//  - `manage_tracks`: list/lock/unlock/hide/show/mute/unmute lanes & track rows (a locked track otherwise blocks the AI's edits)
//  - `manage_compound_clip`: list/create/ungroup/rename/enter/exit compound clips
//  - `manage_link_group`: list/create/ungroup/rename non-destructive clip link groups (Combo A/B)
//  - `timeline_settings`: magnet, linkage, skimming, close_all_gaps, In/Out range, play/pause/seek, preview quality, browser/inspector tabs
//  - `clip_operations`: replace clip, move V1<->Overlay, split all tracks, delete left/right (Q/W), deactivate/activate (V),
//    copy/paste attributes, extract audio, sync video to sound, arrange layer z-order
//  - `manage_clip_markers`: full CRUD on both ruler timeline markers and source-attached cyan clip markers
//
// The Mac inspector's controls (10 tools, all ⌘Z undoable via `model.change`, targeting main pieces & V2+ overlays):
//  - `set_mask`: ShapeMask (horizontal/mirror/circle/rectangle/heart/star/text/pen, position/size/rotate/feather/corners/expand/invert)
//  - `set_chroma_key`: Chroma key (color, intensity, shadow, feather, spill clean, clear)
//  - `set_cutout`: Remove BG cutout (auto/person, cutoutModel, feather/expand/invert, background color/blur/image, 7 Stroke outline styles)
//  - `set_video_enhance`: Video quality (enhance/denoise/stabilize/flow/superRes/deflicker), Motion blur, Canvas ground, Auto reframe
//  - `set_speed_advanced`: 0.1x–100x speed, changePitch, reverse, Smooth slow-mo (blend/flow), Speed Curves (presets & custom), Velocity effects
//  - `set_clip_animation`: In/Out moves, named In presets, and Combo animations (+ catalog search)
//  - `set_color_advanced`: 15 Adjust sliders, HSL/Curves/Color Wheels (`maps`), `.cube` filter/look + strength, reset/inspect
//  - `set_audio_advanced`: 30+ Voice filters & Voice characters (+ catalog), normalizeDb, stereo channelMode, fades, noise reduction, voice isolation/enhance
//  - `manage_keyframes`: list/add/remove/set_value/set_ease/clear keyframes across pieces, overlays, tracks, texts, stickers, effects
//  - `manage_stickers_and_text_advanced`: image stickers CRUD, text lasting/blend/layer/caption/behind-subject cutout, auto-split text script
import AVFoundation
import CoreGraphics
import Foundation
import VideoAgentCore

extension LocalTimelineBridge {
  nonisolated static let nleInspectorToolDefinitions: [[String: Any]] = [
    // MARK: Timeline Mechanics
    tool("manage_tracks", "Inspect or control timeline tracks: lock/unlock, hide/show, or mute/unmute any lane (`main`, `overlays`, `effects`, `audio`, `text`) or specific track row (`rowKind` + 0-based `row`). Use `unlock_all` if a locked track blocks an edit.", properties: [
      "action": ["type": "string", "enum": ["list", "lock", "unlock", "hide", "show", "mute", "unmute", "unlock_all", "unhide_all"]],
      "lane": ["type": "string", "enum": ["main", "overlays", "effects", "audio", "text"], "description": "Whole lane target for lock/unlock/hide/show (or `main` for mute/unmute)."],
      "rowKind": ["type": "string", "enum": ["main", "overlay", "effect", "filter", "text", "caption", "sticker", "audio"], "description": "Specific track row kind (used with `row`)."],
      "row": ["type": "integer", "description": "0-based row index within `rowKind` (e.g. 0 = V2 for overlay, 0 = A1 for audio)."]
    ], required: ["action"]),

    tool("manage_compound_clip", "List, create, ungroup, rename, enter, or exit desktop compound clips.", properties: [
      "action": ["type": "string", "enum": ["list", "create", "ungroup", "rename", "enter", "exit"]],
      "id": ["type": "string", "description": "Compound clip UUID string (for ungroup/rename/enter)."],
      "name": ["type": "string", "description": "Compound clip name (optional on create; target lookup or new name on rename)."],
      "newName": ["type": "string", "description": "New name when action is `rename`."],
      "pieceIndices": ["type": "array", "items": ["type": "integer"], "description": "Main-track piece indices to include in compound."],
      "overlayIndices": ["type": "array", "items": ["type": "integer"], "description": "Clip overlay indices to include."],
      "textIndices": ["type": "array", "items": ["type": "integer"], "description": "Text block indices to include."],
      "trackIndices": ["type": "array", "items": ["type": "integer"], "description": "Audio track indices to include."],
      "stickerIndices": ["type": "array", "items": ["type": "integer"], "description": "Sticker/shape overlay indices to include."]
    ], required: ["action"]),

    tool("manage_link_group", "List, create, ungroup, or rename non-destructive clip link groups (Combo A/B) so clips, overlays, and audio tracks move together.", properties: [
      "action": ["type": "string", "enum": ["list", "create", "ungroup", "rename"]],
      "id": ["type": "string", "description": "Link group UUID string."],
      "name": ["type": "string", "description": "Group name (optional on create; lookup on ungroup/rename)."],
      "newName": ["type": "string", "description": "New name when action is `rename`."],
      "pieceIndices": ["type": "array", "items": ["type": "integer"]],
      "overlayIndices": ["type": "array", "items": ["type": "integer"]],
      "trackIndices": ["type": "array", "items": ["type": "integer"]]
    ], required: ["action"]),

    tool("timeline_settings", "Inspect or change desktop timeline settings (mainTrackMagnet, linkageEnabled, skimEnabled, previewQuality, browserTab, inspectorSection, videoSubTab, In/Out range), close all gaps, or control playback (play/pause/toggle_play/seek).", properties: [
      "action": ["type": "string", "enum": ["get", "set", "close_all_gaps", "play", "pause", "toggle_play", "seek"]],
      "mainTrackMagnet": ["type": "boolean"],
      "linkageEnabled": ["type": "boolean"],
      "skimEnabled": ["type": "boolean"],
      "previewQuality": ["type": "string", "enum": ["performance", "quality"]],
      "browserTab": ["type": "string", "enum": ["media", "audio", "text", "stickers", "effects", "transitions", "captions", "filters", "adjustment", "ai"]],
      "inspectorSection": ["type": "string", "enum": ["video", "audio", "speed", "animation", "adjust"]],
      "videoSubTab": ["type": "string", "enum": ["basic", "cutout", "mask", "canvas"]],
      "inPoint": ["type": "number", "description": "Set timeline Mark In (seconds)."],
      "outPoint": ["type": "number", "description": "Set timeline Mark Out (seconds)."],
      "clearInOut": ["type": "boolean", "description": "Clear timeline Mark In/Out range."],
      "time": ["type": "number", "description": "Playhead timestamp in seconds (for `seek`)."]
    ], required: ["action"]),

    tool("clip_operations", "Pro NLE timeline operations (all ⌘Z undoable): `replace` clip/overlay media, `move_to_overlay` (V1→V2+), `move_to_main` (V2+→V1), `split_all` (all unlocked tracks at `at`/playhead), `delete_left`/`delete_right` (Q/W quick trim), `deactivate`/`activate` (V shortcut), `copy_paste_attributes` between clips/overlays, `extract_audio`, `sync_video_to_sound`, or `arrange_layer` (front/back).", properties: [
      "action": ["type": "string", "enum": ["replace", "move_to_overlay", "move_to_main", "split_all", "delete_left", "delete_right", "deactivate", "activate", "copy_paste_attributes", "extract_audio", "sync_video_to_sound", "arrange_layer"]],
      "pieceIndex": ["type": "integer", "description": "0-based main-track clip index."],
      "overlayIndex": ["type": "integer", "description": "0-based V2+ clip overlay index."],
      "trackIndex": ["type": "integer", "description": "0-based audio track index."],
      "textIndex": ["type": "integer", "description": "0-based text overlay index."],
      "stickerIndex": ["type": "integer", "description": "0-based sticker/shape index."],
      "filterIndex": ["type": "integer", "description": "0-based filter block index."],
      "effectIndex": ["type": "integer", "description": "0-based effect block index."],
      "clip": ["type": "string", "description": "Replacement project media clip id (for `replace`)."],
      "in": ["type": "number", "description": "Source start time in seconds (for `replace`)."],
      "keepEffects": ["type": "boolean", "description": "Preserve effects/mask when replacing (default false)."],
      "at": ["type": "number", "description": "Timeline timestamp in seconds (defaults to playhead)."],
      "row": ["type": "integer", "description": "Target V2+ overlay row (0 = V2) for `move_to_overlay`."],
      "duplicate": ["type": "boolean", "description": "Duplicate to overlay instead of moving (for `move_to_overlay`)."],
      "title": ["type": "string", "description": "Optional audio track title (for `extract_audio`)."],
      "sourcePieceIndex": ["type": "integer", "description": "Source piece for `copy_paste_attributes`."],
      "sourceOverlayIndex": ["type": "integer", "description": "Source clip overlay for `copy_paste_attributes`."],
      "targetPieceIndices": ["type": "array", "items": ["type": "integer"], "description": "Destination pieces for `copy_paste_attributes`."],
      "targetOverlayIndices": ["type": "array", "items": ["type": "integer"], "description": "Destination clip overlays for `copy_paste_attributes`."],
      "groups": ["type": "array", "items": ["type": "string"], "description": "Attribute groups: `all` or subset of `transform`, `color`, `audio`, `speed`, `maskAndChroma`, `animationAndFX`."],
      "front": ["type": "boolean", "description": "For `arrange_layer`: true = bring to front, false = send to back."]
    ], required: ["action"]),

    tool("manage_clip_markers", "List, add, update, delete, or clear both timeline ruler markers (`scope: \"timeline\"`) and source-attached cyan clip markers (`scope: \"clip\"`).", properties: [
      "action": ["type": "string", "enum": ["list", "add", "update", "delete", "clear"]],
      "scope": ["type": "string", "enum": ["all", "timeline", "clip"], "description": "Target marker store (`timeline`, `clip`, or `all` for list/clear)."],
      "id": ["type": "string", "description": "Marker UUID string (for update/delete)."],
      "time": ["type": "number", "description": "Timeline second (for timeline markers; defaults to playhead)."],
      "clip": ["type": "string", "description": "Source media clip id (for clip markers)."],
      "pieceIndex": ["type": "integer", "description": "Optional piece index to derive `clip` + `sourceTime` from playhead/`time`."],
      "sourceTime": ["type": "number", "description": "Source second inside `clip` (for clip markers)."],
      "label": ["type": "string", "description": "Marker label text."],
      "colorHex": ["type": "string", "description": "Hex color for timeline marker (e.g. `#56BECA`, `#EF4444`, `#22C55E`)."]
    ], required: ["action"]),

    // MARK: Mac Inspector Tools
    tool("set_mask", "Set, edit, or clear a Shape Mask on a main-track clip (`pieceIndex`) or V2+ overlay (`overlayIndex`). Supports horizontal, mirror, circle, rectangle, heart, star, text, and pen polygon masks.", properties: [
      "pieceIndex": ["type": "integer"],
      "overlayIndex": ["type": "integer"],
      "kind": ["type": "string", "enum": ["none", "horizontal", "mirror", "circle", "rectangle", "heart", "star", "text", "pen"]],
      "x": ["type": "number", "description": "Center X offset from frame center (-0.5..0.5 share of width)."],
      "y": ["type": "number", "description": "Center Y offset from frame center (-0.5..0.5 share of height)."],
      "w": ["type": "number", "description": "Width share (0.001..2.0)."],
      "h": ["type": "number", "description": "Height share (0.001..2.0; band thickness for mirror)."],
      "rotate": ["type": "number", "description": "Rotation in degrees clockwise (-180..180)."],
      "feather": ["type": "number", "description": "Edge softness (0..100)."],
      "corners": ["type": "number", "description": "Rectangle corner rounding (0..100)."],
      "expand": ["type": "number", "description": "Mask boundary expansion (-100..100)."],
      "invert": ["type": "boolean"],
      "text": ["type": "string", "description": "Text string for `kind: \"text\"` mask."],
      "font": ["type": "string", "description": "Font name for `kind: \"text\"` mask."],
      "points": ["type": "array", "items": ["type": "array", "items": ["type": "number"]], "description": "Normalized `[[u, v], ...]` polygon vertices (0..1) for `kind: \"pen\"`."],
      "closed": ["type": "boolean", "description": "Whether pen polygon is closed (default true)."]
    ]),

    tool("set_chroma_key", "Set, adjust, or clear Chroma Key (green/blue screen removal) on a main-track clip (`pieceIndex`) or V2+ overlay (`overlayIndex`).", properties: [
      "pieceIndex": ["type": "integer"],
      "overlayIndex": ["type": "integer"],
      "clear": ["type": "boolean", "description": "Set true to remove Chroma Key."],
      "color": ["type": "string", "description": "Key color hex `#rrggbb` (e.g. `#00FF00` for green screen)."],
      "intensity": ["type": "number", "description": "Key strength (0..1, default 0.25)."],
      "shadow": ["type": "number", "description": "Preserve shadows (0..1)."],
      "feather": ["type": "number", "description": "Edge feathering (0..1)."],
      "clean": ["type": "number", "description": "Color spill suppression (0..1)."]
    ]),

    tool("set_cutout", "Configure on-device Remove BG cutout, edge refinement (feather/expand/invert), subject mode (`auto`/`person`), Mac cutout quality model, replacement background (color/blur/photo), and Stroke outline styles on a main-track clip (`pieceIndex`) or V2+ overlay (`overlayIndex`).", properties: [
      "pieceIndex": ["type": "integer"],
      "overlayIndex": ["type": "integer"],
      "enabled": ["type": "boolean", "description": "True to enable Remove BG, false to disable/clear it."],
      "subject": ["type": "string", "enum": ["auto", "person"], "description": "`auto` keeps foreground subject + props; `person` keeps people only."],
      "cutoutModel": ["type": "string", "enum": ["fast", "balanced", "highQuality"], "description": "Optional Mac on-device cutout model quality."],
      "feather": ["type": "number", "description": "Edge feather (0..100)."],
      "expand": ["type": "number", "description": "Mask expand/shrink (-100..100)."],
      "invert": ["type": "boolean"],
      "background": ["type": "string", "description": "Main track only: `#rrggbb` color, `blur`, or `none`."],
      "blur": ["type": "integer", "description": "Background blur intensity 1..4 (when background is `blur`)."],
      "image": ["type": "string", "description": "Main track only: project photo clip id behind the cutout (or `none` to clear)."],
      "outlineStyle": ["type": "string", "enum": ["none", "paper", "luminescence", "handDrawn", "straightCut", "solid", "offset", "dotted"]],
      "outlineColor": ["type": "string", "description": "Hex `#rrggbb` color for the outline stroke."],
      "outlineSize": ["type": "number", "description": "Outline size (0..100)."],
      "outlineDistance": ["type": "number", "description": "Outline distance (0..100)."],
      "outlineTexture": ["type": "number", "description": "Paper outline texture (0..100)."],
      "outlineOpacity": ["type": "number", "description": "Outline opacity (0..100)."],
      "outlineX": ["type": "number", "description": "Offset stroke horizontal (0..100)."],
      "outlineY": ["type": "number", "description": "Offset stroke vertical (0..100)."]
    ]),

    tool("set_video_enhance", "Configure Video Quality (enhance/denoise/stabilize/optical flow/super resolution/deflicker), Motion Blur, Canvas Ground (background behind zoomed-out clip), or Auto Reframe on a main-track clip (`pieceIndex`) or V2+ overlay (`overlayIndex`).", properties: [
      "pieceIndex": ["type": "integer"],
      "overlayIndex": ["type": "integer"],
      "enhance": ["type": "integer", "description": "Enhance quality: 0 off, 1 HD, 2 Ultra HD, 3 Portrait HD."],
      "denoise": ["type": "integer", "description": "Reduce image noise: 0 off, 1 weak, 2 recommended, 3 strong."],
      "stabilize": ["type": "integer", "description": "Stabilize level: 0 off, 1 minimal crop, 2 recommended, 3 most stable."],
      "flow": ["type": "integer", "description": "Optical flow target fps on slowed clips: 0 off, 30, 50, or 60."],
      "superRes": ["type": "integer", "description": "Super resolution: 0 off, 2 (2K), or 4 (4K)."],
      "deflicker": ["type": "integer", "description": "Remove flickers: 0 off, 1 weak, 2 recommended, 3 strong."],
      "clearQuality": ["type": "boolean"],
      "motionBlur": ["type": "number", "description": "Motion blur amount (0..100)."],
      "motionBlurBlend": ["type": "number", "description": "Multi-pass blend (0..100)."],
      "motionBlurDirection": ["type": "string", "enum": ["both", "forward", "backward"]],
      "motionBlurTimes": ["type": "integer", "description": "Passes: 1, 2, 4, or 6."],
      "motionBlurAngle": ["type": "number", "description": "Directional streak angle (-180..180 degrees)."],
      "clearMotionBlur": ["type": "boolean"],
      "groundBackground": ["type": "string", "description": "Main track canvas ground: `#rrggbb`, `blur`, or `none`."],
      "groundBlur": ["type": "integer", "description": "Canvas blur strength 1..4."],
      "groundImage": ["type": "string", "description": "Main track canvas photo clip id (or `none`)."],
      "autoReframe": ["type": "boolean", "description": "True to track faces on-device and enable Auto Reframe; false to clear Auto Reframe."],
      "autoReframeSpeed": ["type": "number", "description": "Auto Reframe camera speed (0 = Slow, 0.5 = Normal, 1 = Fast)."]
    ]),

    tool("set_speed_advanced", "Full Speed Inspector control for a main-track clip (`pieceIndex`) or V2+ overlay (`overlayIndex`): 0.1x–100x rate, changePitch, reverse, Smooth slow-mo (`blend`/`flow`), Speed Curves (presets or custom `[x, speed]` points), and Velocity beat effects (`flash`, `blurshake`, `fadeblur`, `rainbow`).", properties: [
      "pieceIndex": ["type": "integer"],
      "overlayIndex": ["type": "integer"],
      "speed": ["type": "number", "description": "Constant speed rate 0.1–100 (clears curve/velocity)."],
      "changePitch": ["type": "boolean", "description": "True to let pitch follow speed; false to keep natural pitch."],
      "reversed": ["type": "boolean", "description": "True to play clip backwards (up to 10x, no curve/velocity)."],
      "smooth": ["type": "string", "enum": ["none", "blend", "flow"], "description": "Smooth slow-mo interpolation: `blend` (Faster) or `flow` (Better quality)."],
      "curvePreset": ["type": "string", "enum": ["none", "montage", "hero", "bullet", "jumpcut", "flashin", "flashout", "custom"]],
      "curvePoints": ["type": "array", "items": ["type": "array", "items": ["type": "number"]], "description": "Custom speed curve `[[x, speed], ...]` where x is 0..1 and speed is 0.1..10."],
      "velocityKind": ["type": "string", "enum": ["none", "flash", "blurshake", "fadeblur", "rainbow"]],
      "velocityBeats": ["type": "array", "items": ["type": "number"], "description": "Normalized beat positions (0..1 along footage) for velocity effect."],
      "velocityIntensity": ["type": "number", "description": "Velocity look intensity (0..1)."],
      "velocitySpeed": ["type": "number", "description": "Velocity ramp speed (0..1, default 0.5)."],
      "velocityFrequency": ["type": "integer", "description": "Beat frequency stop 1..5 (default 5)."]
    ]),

    tool("set_clip_animation", "Set or clear In, Out, or Combo animations on a main-track clip (`pieceIndex`) or V2+ overlay (`overlayIndex`), or search/list the full animation catalog (`listCatalog: true`).", properties: [
      "listCatalog": ["type": "boolean", "description": "When true, lists available moves, named In presets, and Combo animations (optionally filtered by `query`)."],
      "query": ["type": "string", "description": "Optional search filter when `listCatalog: true`."],
      "pieceIndex": ["type": "integer"],
      "overlayIndex": ["type": "integer"],
      "enterKind": ["type": "string", "description": "In animation id (move like `fade`, `zoom-in`, `pop` or preset id), or `none` to clear."],
      "enterDur": ["type": "number", "description": "In duration in seconds (default 0.5 or preset length)."],
      "exitKind": ["type": "string", "description": "Out animation move id (`fade`, `slide-left`, `zoom-out`, etc.), or `none` to clear."],
      "exitDur": ["type": "number", "description": "Out duration in seconds (default 0.5)."],
      "combo": ["type": "string", "description": "Combo animation id (replaces In/Out), or `none` to clear."]
    ]),

    tool("set_color_advanced", "Full Color & Adjustment Inspector control on a main-track clip (`pieceIndex`) or V2+ overlay (`overlayIndex`): inspect current grade (`inspect: true`), set any of the 15 Adjust sliders, edit HSL / RGB Curves / Color Wheels (`maps`), apply a built-in or saved Look/LUT filter + strength, or `reset: true`.", properties: [
      "pieceIndex": ["type": "integer"],
      "overlayIndex": ["type": "integer"],
      "inspect": ["type": "boolean", "description": "Return current adjust values, HSL/curves/wheels maps, and filter without modifying."],
      "reset": ["type": "boolean", "description": "Reset all adjust sliders, maps, and filter on this clip."],
      "adjust": ["type": "object", "description": "Dictionary of adjust slider values (e.g. `brightness`, `contrast`, `saturation`, `brilliance`, `exposure`, `sharpen`, `clarity`, `highlights`, `shadows`, `whites`, `blacks`, `temperature`, `tint`, `hue`, `vignette`, `fade`, `grain`)."],
      "maps": ["type": "object", "description": "HSL, Curves, and Color Wheels map tables (`hsl`, `curves`, `wheels` -> channel -> numeric array). Merged with existing unless `replaceMaps: true`."],
      "replaceMaps": ["type": "boolean", "description": "When true, replaces `maps` completely instead of merging."],
      "filter": ["type": "string", "description": "Filter or saved Look name, or `none` to clear."],
      "filterAmount": ["type": "number", "description": "Filter strength (0..1, default 1.0)."]
    ]),

    tool("set_audio_advanced", "Full Audio Inspector control on a main-track clip (`pieceIndex`), V2+ overlay (`overlayIndex`), or audio track (`trackIndex`): list voice filters & voice characters (`listVoiceFilters: true`), apply voice filter/character, loudness normalization (`normalizeDb`), stereo channel routing (`channelMode`), fades (`fadeInMs`/`fadeOutMs`), noise reduction, voice isolation (`keep`/`remove`/`none`), and voice enhance strength (0..1).", properties: [
      "listVoiceFilters": ["type": "boolean", "description": "List all built-in voice filters and voice characters with their ids."],
      "pieceIndex": ["type": "integer"],
      "overlayIndex": ["type": "integer"],
      "trackIndex": ["type": "integer"],
      "voiceFilter": ["type": "string", "description": "Voice filter or voice character id (or `none` to clear)."],
      "normalizeDb": ["type": "number", "description": "Loudness normalization offset in dB (e.g. -14 to +12)."],
      "clearNormalize": ["type": "boolean", "description": "Turn off loudness normalization."],
      "channelMode": ["type": "string", "enum": ["none", "fillRightWithLeft", "fillLeftWithRight", "swap", "mono"]],
      "fadeInMs": ["type": "number", "description": "Audio track fade-in duration in milliseconds (audio tracks only)."],
      "fadeOutMs": ["type": "number", "description": "Audio track fade-out duration in milliseconds (audio tracks only)."],
      "reduceNoise": ["type": "boolean"],
      "voiceIsolation": ["type": "string", "enum": ["none", "keep", "remove"]],
      "voiceEnhance": ["type": "number", "description": "Voice enhancement strength (0..1; 0 turns off)."]
    ]),

    tool("manage_keyframes", "Inspect, add, edit values, set easing curves (Graphs), remove, or clear keyframes on any piece, clip overlay, audio track, text block, sticker, or effect block.", properties: [
      "action": ["type": "string", "enum": ["list", "add", "set_value", "set_ease", "remove", "clear"]],
      "ownerKind": ["type": "string", "enum": ["piece", "clipOverlay", "track", "text", "sticker", "effect"]],
      "index": ["type": "integer", "description": "0-based index of the piece, clipOverlay, track, text, sticker, or effect."],
      "time": ["type": "number", "description": "Timeline timestamp in seconds (for `add` or locating nearest keyframe; defaults to playhead)."],
      "keyframeIndex": ["type": "integer", "description": "0-based keyframe index (from `list`)."],
      "x": ["type": "number"],
      "y": ["type": "number"],
      "zoom": ["type": "number"],
      "rotate": ["type": "number"],
      "opacity": ["type": "number"],
      "volume": ["type": "number", "description": "Volume in dB (-96..40)."],
      "filterAmount": ["type": "number", "description": "Filter strength (0..1)."],
      "channel": ["type": "string", "enum": ["volume", "scale", "opacity", "rotation"], "description": "Value channel for `set_value`."],
      "value": ["type": "number", "description": "New numeric value for `set_value`."],
      "ease": ["type": "string", "description": "Ease curve preset (`original`, `linear`, `easeIn`, `quadIn`, `cubicIn`, `easeOut`, `quadOut`, `cubicOut`, `ease`, `quadEase`, `cubicEase`, `circular`, `reboundIn`, `reboundOut`, `flow1`, `flow2`, `flow3`)."],
      "easePoints": ["type": "array", "items": ["type": "array", "items": ["type": "number"]], "description": "Optional custom ease curve control points `[[x, y], ...]`."]
    ], required: ["action", "ownerKind", "index"]),

    tool("manage_stickers_and_text_advanced", "Add/edit/delete image stickers (project photo or sticker URL, with cutout/animations/layer), set advanced text options (lasting whole-video text, blend mode, z-layer, caption flag), or auto-split a text block into timed script segments.", properties: [
      "action": ["type": "string", "enum": ["list_stickers", "add_image_sticker", "edit_sticker", "delete_sticker", "set_text_advanced", "split_text_script"]],
      "stickerIndex": ["type": "integer"],
      "textIndex": ["type": "integer"],
      "image": ["type": "string", "description": "Project photo clip id or sticker image URL (for `add_image_sticker`)."],
      "from": ["type": "number"],
      "to": ["type": "number"],
      "x": ["type": "number", "description": "Normalized X center (0..1, default 0.5)."],
      "y": ["type": "number", "description": "Normalized Y center (0..1, default 0.5)."],
      "size": ["type": "number", "description": "Normalized width share (0.05..2.0, default 0.35)."],
      "rotate": ["type": "number"],
      "flipX": ["type": "boolean"],
      "flipY": ["type": "boolean"],
      "opacity": ["type": "number"],
      "cutout": ["type": "boolean", "description": "Remove background from image sticker."],
      "enterKind": ["type": "string"],
      "enterDur": ["type": "number"],
      "exitKind": ["type": "string"],
      "exitDur": ["type": "number"],
      "loopKind": ["type": "string"],
      "loopSpeed": ["type": "number"],
      "layer": ["type": "integer", "description": "Explicit z-order layer index (or pass `clearLayer: true`)."],
      "clearLayer": ["type": "boolean"],
      "lasting": ["type": "boolean", "description": "For text: true to span the entire video (Lasting text)."],
      "blend": ["type": "string", "description": "For text: blend mode (`none`, `screen`, `darken`, `overlay`, `multiply`, `lighten`, `hardLight`, `softLight`, `linearBurn`, `colorBurn`, `colorDodge`, `difference`)."],
      "caption": ["type": "boolean", "description": "Mark text block as a script/subtitle caption."],
      "script": ["type": "string", "description": "Multi-line script text to split across timed blocks (for `split_text_script`)."]
    ], required: ["action"]),
  ]

  static let nleInspectorToolGuideline = "Desktop NLE & Inspector parity: use `manage_tracks` to inspect/lock/unlock/hide/show/mute tracks (unlock tracks first if blocked), `manage_compound_clip` & `manage_link_group` for compounds/groups, `timeline_settings` for magnet/linkage/gaps/playback/preview quality/tabs, `clip_operations` for replace/move V1↔Overlay/split-all/Q-W delete sides/deactivate/copy-paste attributes/extract audio/sync/arrange layers, `manage_clip_markers` for ruler & cyan clip markers, and direct Inspector tools (`set_mask`, `set_chroma_key`, `set_cutout`, `set_video_enhance`, `set_speed_advanced`, `set_clip_animation`, `set_color_advanced`, `set_audio_advanced`, `manage_keyframes`, `manage_stickers_and_text_advanced`)."

  func runNLEInspectorTool(name: String, args: [String: Any], model: TimelineEditorModel, desktop: MacEditorState) async -> ToolOutcome? {
    switch name {
    case "manage_tracks": return toolManageTracks(args: args, model: model, desktop: desktop)
    case "manage_compound_clip": return toolManageCompoundClip(args: args, model: model, desktop: desktop)
    case "manage_link_group": return toolManageLinkGroup(args: args, model: model, desktop: desktop)
    case "timeline_settings": return toolTimelineSettings(args: args, model: model, desktop: desktop)
    case "clip_operations": return await toolClipOperations(args: args, model: model, desktop: desktop)
    case "manage_clip_markers": return toolManageClipMarkers(args: args, model: model, desktop: desktop)
    case "set_mask": return toolSetMask(args: args, model: model)
    case "set_chroma_key": return toolSetChromaKey(args: args, model: model)
    case "set_cutout": return toolSetCutout(args: args, model: model, desktop: desktop)
    case "set_video_enhance": return await toolSetVideoEnhance(args: args, model: model)
    case "set_speed_advanced": return toolSetSpeedAdvanced(args: args, model: model)
    case "set_clip_animation": return toolSetClipAnimation(args: args, model: model)
    case "set_color_advanced": return toolSetColorAdvanced(args: args, model: model)
    case "set_audio_advanced": return toolSetAudioAdvanced(args: args, model: model)
    case "manage_keyframes": return toolManageKeyframes(args: args, model: model)
    case "manage_stickers_and_text_advanced": return toolManageStickersAndTextAdvanced(args: args, model: model)
    default: return nil
    }
  }

  // MARK: Shared helpers

  private func persistDesktopState(model: TimelineEditorModel, desktop: MacEditorState) {
    MacDesktopSessionState.save(MacDesktopSessionState.capture(desktop: desktop, cut: model.cut), to: model.store.dir)
  }

  private enum ClipOrOverlayTarget {
    case piece(Int)
    case overlay(Int)
  }

  private enum ClipOrOverlayResolution {
    case resolved(ClipOrOverlayTarget)
    case failed(ToolOutcome)
  }

  private func resolveClipOrOverlayTarget(_ args: [String: Any], model: TimelineEditorModel) -> ClipOrOverlayResolution {
    if let j = Self.intArg(args["overlayIndex"]) {
      guard model.cut.clipOverlays.indices.contains(j) else {
        return .failed(ToolOutcome(ok: false, text: "Invalid overlayIndex \(j) (0..<\(model.cut.clipOverlays.count)).", stepSummary: "Invalid overlay"))
      }
      return .resolved(.overlay(j))
    }
    if let i = Self.intArg(args["pieceIndex"]) {
      guard model.cut.pieces.indices.contains(i), !model.cut.pieces[i].isGap else {
        return .failed(ToolOutcome(ok: false, text: "Invalid pieceIndex \(i) (0..<\(model.cut.pieces.count)).", stepSummary: "Invalid piece"))
      }
      return .resolved(.piece(i))
    }
    if let j = model.selectedClipOverlay, model.cut.clipOverlays.indices.contains(j) {
      return .resolved(.overlay(j))
    }
    if let i = model.selected, model.cut.pieces.indices.contains(i), !model.cut.pieces[i].isGap {
      return .resolved(.piece(i))
    }
    if let i = model.cut.index(at: model.time), model.cut.pieces.indices.contains(i), !model.cut.pieces[i].isGap {
      return .resolved(.piece(i))
    }
    if let i = model.cut.pieces.firstIndex(where: { !$0.isGap }) {
      return .resolved(.piece(i))
    }
    return .failed(ToolOutcome(ok: false, text: "No clip or overlay found on the timeline; pass `pieceIndex` or `overlayIndex`.", stepSummary: "No target clip"))
  }

  private static func intArrayArg(_ v: Any?) -> [Int] {
    guard let arr = v as? [Any] else { return [] }
    return arr.compactMap { intArg($0) }
  }

  private static func doubleMatrixArg(_ v: Any?) -> [[Double]]? {
    guard let arr = v as? [Any] else { return nil }
    var out: [[Double]] = []
    for item in arr {
      guard let row = item as? [Any] else { return nil }
      let nums = row.compactMap { doubleArg($0) }
      guard nums.count == row.count else { return nil }
      out.append(nums)
    }
    return out
  }

  // MARK: 1. manage_tracks

  private func toolManageTracks(args: [String: Any], model: TimelineEditorModel, desktop: MacEditorState) -> ToolOutcome {
    guard let action = (args["action"] as? String)?.lowercased() else {
      return ToolOutcome(ok: false, text: "Provide `action`.", stepSummary: "Missing action")
    }
    func snapshot() -> [String: Any] {
      let overlayRowCount = max(1, (model.cut.clipOverlayRows.max() ?? -1) + 1)
      let audioRowCount = max(1, (model.cut.trackRows.max() ?? -1) + 1)
      let mutedOverlayRows = (0..<overlayRowCount).filter { model.isOverlayRowMuted($0) }
      let mutedAudioRows = (0..<audioRowCount).filter { model.isAudioRowMuted($0) }
      return [
        "ok": true,
        "lockedLanes": desktop.lockedLanes.map(\.rawValue).sorted(),
        "hiddenLanes": desktop.hiddenLanes.map(\.rawValue).sorted(),
        "lockedRows": desktop.lockedRows.map { ["kind": $0.kind.rawValue, "row": $0.row] as [String: Any] },
        "hiddenRows": desktop.hiddenRows.map { ["kind": $0.kind.rawValue, "row": $0.row] as [String: Any] },
        "mainClipsMuted": model.cut.muteClips,
        "mutedOverlayRows": mutedOverlayRows,
        "mutedAudioRows": mutedAudioRows
      ]
    }

    if action == "list" {
      return ToolOutcome(ok: true, text: Self.encodeJSON(snapshot()), stepSummary: "Listed timeline tracks")
    }
    if action == "unlock_all" {
      desktop.lockedLanes.removeAll()
      desktop.lockedRows.removeAll()
      model.lockedLanes = desktop.lockedLanes
      model.lockedRows = desktop.lockedRows
      persistDesktopState(model: model, desktop: desktop)
      return ToolOutcome(ok: true, text: Self.encodeJSON(snapshot()), stepSummary: "Unlocked all tracks")
    }
    if action == "unhide_all" {
      desktop.hiddenLanes.removeAll()
      desktop.hiddenRows.removeAll()
      model.hiddenLanes = desktop.hiddenLanes
      model.hiddenRows = desktop.hiddenRows
      model.redraw()
      persistDesktopState(model: model, desktop: desktop)
      return ToolOutcome(ok: true, text: Self.encodeJSON(snapshot()), stepSummary: "Unhid all tracks")
    }

    let laneRaw = (args["lane"] as? String)?.lowercased()
    let rowKindRaw = (args["rowKind"] as? String)?.lowercased()
    let rowIdx = max(0, Self.intArg(args["row"]) ?? 0)

    if action == "mute" || action == "unmute" {
      let wantMuted = (action == "mute")
      if laneRaw == "main" || rowKindRaw == "main" || (laneRaw == nil && rowKindRaw == nil) {
        if model.cut.muteClips != wantMuted {
          model.toggleMuteClips()
          model.remix()
        }
        return ToolOutcome(ok: true, text: Self.encodeJSON(snapshot()), stepSummary: wantMuted ? "Muted main track" : "Unmuted main track")
      }
      if rowKindRaw == "overlay" || laneRaw == "overlays" {
        if model.isOverlayRowMuted(rowIdx) != wantMuted {
          model.pause()
          model.change(wantMuted ? "Mute" : "Unmute") { c in
            c.setClipOverlayRowMuted(rowIdx, wantMuted, shown: TimelineStrip.clipOverlayRowsShown)
            return true
          }
          model.remix()
        }
        persistDesktopState(model: model, desktop: desktop)
        return ToolOutcome(ok: true, text: Self.encodeJSON(snapshot()), stepSummary: wantMuted ? "Muted V\(rowIdx + 2)" : "Unmuted V\(rowIdx + 2)")
      }
      if rowKindRaw == "audio" || laneRaw == "audio" {
        if model.isAudioRowMuted(rowIdx) != wantMuted {
          model.pause()
          model.change(wantMuted ? "Mute" : "Unmute") { c in
            c.setTrackRowMuted(rowIdx, wantMuted, shown: DesktopTrackLayout.maxCompactRows)
            return true
          }
          model.remix()
        }
        persistDesktopState(model: model, desktop: desktop)
        return ToolOutcome(ok: true, text: Self.encodeJSON(snapshot()), stepSummary: wantMuted ? "Muted A\(rowIdx + 1)" : "Unmuted A\(rowIdx + 1)")
      }
      return ToolOutcome(ok: false, text: "Mute/unmute applies to `main`, `overlay`, or `audio` tracks.", stepSummary: "Invalid mute target")
    }

    if let rowKindRaw, let rk = MacTrackRowKind(rawValue: rowKindRaw) {
      let rid = MacTrackRowID(kind: rk, row: rowIdx)
      switch action {
      case "lock": desktop.lockedRows.insert(rid)
      case "unlock": desktop.lockedRows.remove(rid); desktop.lockedLanes.remove(rk.parentLane)
      case "hide": desktop.hiddenRows.insert(rid)
      case "show": desktop.hiddenRows.remove(rid); desktop.hiddenLanes.remove(rk.parentLane)
      default: break
      }
      model.lockedLanes = desktop.lockedLanes
      model.hiddenLanes = desktop.hiddenLanes
      model.lockedRows = desktop.lockedRows
      model.hiddenRows = desktop.hiddenRows
      model.redraw()
      persistDesktopState(model: model, desktop: desktop)
      return ToolOutcome(ok: true, text: Self.encodeJSON(snapshot()), stepSummary: "\(action.capitalized) \(rk.rawValue) row \(rowIdx)")
    }

    if let laneRaw, let lane = MacLaneKind(rawValue: laneRaw) {
      switch action {
      case "lock": desktop.lockedLanes.insert(lane)
      case "unlock":
        desktop.lockedLanes.remove(lane)
        desktop.lockedRows = desktop.lockedRows.filter { $0.kind.parentLane != lane }
      case "hide": desktop.hiddenLanes.insert(lane)
      case "show":
        desktop.hiddenLanes.remove(lane)
        desktop.hiddenRows = desktop.hiddenRows.filter { $0.kind.parentLane != lane }
      default: break
      }
      model.lockedLanes = desktop.lockedLanes
      model.hiddenLanes = desktop.hiddenLanes
      model.lockedRows = desktop.lockedRows
      model.hiddenRows = desktop.hiddenRows
      model.redraw()
      persistDesktopState(model: model, desktop: desktop)
      return ToolOutcome(ok: true, text: Self.encodeJSON(snapshot()), stepSummary: "\(action.capitalized) \(lane.rawValue) lane")
    }

    return ToolOutcome(ok: false, text: "Provide `lane` or `rowKind` (+ optional `row`) for `\(action)`.", stepSummary: "Missing track target")
  }

  // MARK: 2. manage_compound_clip

  private func toolManageCompoundClip(args: [String: Any], model: TimelineEditorModel, desktop: MacEditorState) -> ToolOutcome {
    guard let action = (args["action"] as? String)?.lowercased() else {
      return ToolOutcome(ok: false, text: "Provide `action`.", stepSummary: "Missing action")
    }
    func compoundList() -> [[String: Any]] {
      model.compounds.map { c in
        let m = model.cut.resolveCompound(c)
        return [
          "id": c.id.uuidString,
          "name": c.name,
          "from": Self.round3(m.from),
          "to": Self.round3(m.to),
          "pieces": m.pieces.sorted(),
          "overlays": m.clipOverlays.sorted(),
          "texts": m.texts.sorted(),
          "tracks": m.tracks.sorted(),
          "stickers": m.stickers.sorted(),
          "active": model.activeCompoundID == c.id
        ]
      }
    }
    func findCompound() -> TimelineCut.CompoundClip? {
      if let idStr = args["id"] as? String, let uuid = UUID(uuidString: idStr) {
        return model.compounds.first { $0.id == uuid }
      }
      if let name = (args["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
        return model.compounds.first { $0.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
      }
      if let active = model.activeCompoundID { return model.compounds.first { $0.id == active } }
      if let sel = model.selectedCompoundID { return model.compounds.first { $0.id == sel } }
      return nil
    }

    switch action {
    case "list":
      return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "activeId": model.activeCompoundID?.uuidString ?? NSNull(), "compounds": compoundList()]), stepSummary: "Listed \(model.compounds.count) compound clip(s)")

    case "create":
      if model.activeCompoundID != nil {
        return ToolOutcome(ok: false, text: "Exit the active compound clip first before creating another.", stepSummary: "Inside compound clip")
      }
      let pSet = Set(Self.intArrayArg(args["pieceIndices"]).filter { model.cut.pieces.indices.contains($0) && !model.cut.pieces[$0].isGap })
      let oSet = Set(Self.intArrayArg(args["overlayIndices"]).filter { model.cut.clipOverlays.indices.contains($0) })
      let tSet = Set(Self.intArrayArg(args["textIndices"]).filter { model.cut.texts.indices.contains($0) })
      let trSet = Set(Self.intArrayArg(args["trackIndices"]).filter { model.cut.tracks.indices.contains($0) })
      let sSet = Set(Self.intArrayArg(args["stickerIndices"]).filter { model.cut.overlays.indices.contains($0) })
      let customName = (args["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
      if !pSet.isEmpty || !oSet.isEmpty || !tSet.isEmpty || !trSet.isEmpty || !sSet.isEmpty {
        model.marqueePieces = pSet
        model.marqueeClipOverlays = oSet
        model.marqueeTexts = tSet
        model.marqueeTracks = trSet
        model.marqueeOverlays = sSet
      }
      let ok = model.createCompoundFromActiveSelection()
      guard ok, let lastIdx = model.compounds.indices.last else {
        return ToolOutcome(ok: false, text: "Couldn't create compound clip (ensure indices are valid, unlocked, and not already inside another compound).", stepSummary: "Compound creation failed")
      }
      if let customName, !customName.isEmpty {
        model.compounds[lastIdx].name = String(customName.prefix(80))
      }
      desktop.compounds = model.compounds
      persistDesktopState(model: model, desktop: desktop)
      let made = model.compounds[lastIdx]
      return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "id": made.id.uuidString, "name": made.name, "compounds": compoundList()]), stepSummary: "Created compound clip “\(made.name)”")

    case "ungroup":
      guard let comp = findCompound() else {
        return ToolOutcome(ok: false, text: "Compound clip not found (pass `id` or `name` from `list`).", stepSummary: "Compound not found")
      }
      let prevCount = model.compounds.count
      model.ungroupCompoundClip(comp.id)
      guard model.compounds.count < prevCount else {
        return ToolOutcome(ok: false, text: "Couldn't ungroup “\(comp.name)” (unlock its tracks first).", stepSummary: "Ungroup blocked")
      }
      desktop.compounds = model.compounds
      persistDesktopState(model: model, desktop: desktop)
      return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "ungrouped": comp.name, "compounds": compoundList()]), stepSummary: "Ungrouped “\(comp.name)”")

    case "rename":
      guard let comp = findCompound(), let idx = model.compounds.firstIndex(where: { $0.id == comp.id }) else {
        return ToolOutcome(ok: false, text: "Compound clip not found.", stepSummary: "Compound not found")
      }
      let nextName = ((args["newName"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      guard !nextName.isEmpty else {
        return ToolOutcome(ok: false, text: "Provide non-empty `newName`.", stepSummary: "Missing newName")
      }
      model.compounds[idx].name = String(nextName.prefix(80))
      desktop.compounds = model.compounds
      persistDesktopState(model: model, desktop: desktop)
      return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "id": comp.id.uuidString, "name": model.compounds[idx].name]), stepSummary: "Renamed compound to “\(model.compounds[idx].name)”")

    case "enter":
      guard let comp = findCompound() else {
        return ToolOutcome(ok: false, text: "Compound clip not found.", stepSummary: "Compound not found")
      }
      model.enterCompoundClip(comp.id)
      return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "activeId": model.activeCompoundID?.uuidString ?? NSNull(), "name": comp.name]), stepSummary: "Entered “\(comp.name)”")

    case "exit":
      guard model.activeCompoundID != nil else {
        return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "alreadyExited": true]), stepSummary: "No active compound")
      }
      model.exitCompoundClip()
      desktop.compounds = model.compounds
      persistDesktopState(model: model, desktop: desktop)
      return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "activeId": NSNull()]), stepSummary: "Exited compound clip")

    default:
      return ToolOutcome(ok: false, text: "Unknown manage_compound_clip action `\(action)`.", stepSummary: "Invalid action")
    }
  }

  // MARK: 3. manage_link_group

  private func toolManageLinkGroup(args: [String: Any], model: TimelineEditorModel, desktop: MacEditorState) -> ToolOutcome {
    guard let action = (args["action"] as? String)?.lowercased() else {
      return ToolOutcome(ok: false, text: "Provide `action`.", stepSummary: "Missing action")
    }
    func groupsJSON() -> [[String: Any]] {
      model.desktopClipGroups.map { g in
        [
          "id": g.id.uuidString,
          "name": g.name,
          "members": g.members.map { m in
            ["kind": m.kind.rawValue, "clip": m.clip, "srcIn": Double(m.srcInMs) / 1000.0, "from": Double(m.fromMs) / 1000.0] as [String: Any]
          }
        ]
      }
    }
    func findGroupIndex() -> Int? {
      if let idStr = args["id"] as? String, let uuid = UUID(uuidString: idStr) {
        return model.desktopClipGroups.firstIndex { $0.id == uuid }
      }
      if let name = (args["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
        return model.desktopClipGroups.firstIndex { $0.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
      }
      return nil
    }

    switch action {
    case "list":
      return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "groups": groupsJSON()]), stepSummary: "Listed \(model.desktopClipGroups.count) link group(s)")

    case "create":
      let pSet = Set(Self.intArrayArg(args["pieceIndices"]).filter { model.cut.pieces.indices.contains($0) && !model.cut.pieces[$0].isGap })
      let oSet = Set(Self.intArrayArg(args["overlayIndices"]).filter { model.cut.clipOverlays.indices.contains($0) })
      let trSet = Set(Self.intArrayArg(args["trackIndices"]).filter { model.cut.tracks.indices.contains($0) })
      guard pSet.count + oSet.count + trSet.count >= 2 else {
        return ToolOutcome(ok: false, text: "Pass at least 2 valid clips across `pieceIndices`, `overlayIndices`, and/or `trackIndices` to create a link group.", stepSummary: "Need 2+ clips")
      }
      model.marqueePieces = pSet
      model.marqueeClipOverlays = oSet
      model.marqueeTracks = trSet
      model.marqueeTexts = []
      model.marqueeOverlays = []
      let beforeCount = model.desktopClipGroups.count
      model.groupActiveSelection()
      guard let idx = model.desktopClipGroups.indices.last, model.desktopClipGroups.count > beforeCount || !model.desktopClipGroups.isEmpty else {
        return ToolOutcome(ok: false, text: "Couldn't create link group.", stepSummary: "Group failed")
      }
      if let custom = (args["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
        model.desktopClipGroups[idx].name = String(custom.prefix(60))
      }
      desktop.clipGroups = model.desktopClipGroups
      persistDesktopState(model: model, desktop: desktop)
      let made = model.desktopClipGroups[idx]
      return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "id": made.id.uuidString, "name": made.name, "groups": groupsJSON()]), stepSummary: "Created link group “\(made.name)”")

    case "ungroup":
      guard let idx = findGroupIndex() else {
        return ToolOutcome(ok: false, text: "Link group not found (pass `id` or `name` from `list`).", stepSummary: "Group not found")
      }
      let removed = model.desktopClipGroups.remove(at: idx)
      desktop.clipGroups = model.desktopClipGroups
      persistDesktopState(model: model, desktop: desktop)
      return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "ungrouped": removed.name, "groups": groupsJSON()]), stepSummary: "Ungrouped “\(removed.name)”")

    case "rename":
      guard let idx = findGroupIndex() else {
        return ToolOutcome(ok: false, text: "Link group not found.", stepSummary: "Group not found")
      }
      let next = ((args["newName"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      guard !next.isEmpty else {
        return ToolOutcome(ok: false, text: "Provide non-empty `newName`.", stepSummary: "Missing newName")
      }
      model.desktopClipGroups[idx].name = String(next.prefix(60))
      desktop.clipGroups = model.desktopClipGroups
      persistDesktopState(model: model, desktop: desktop)
      return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "id": model.desktopClipGroups[idx].id.uuidString, "name": model.desktopClipGroups[idx].name]), stepSummary: "Renamed link group")

    default:
      return ToolOutcome(ok: false, text: "Unknown manage_link_group action `\(action)`.", stepSummary: "Invalid action")
    }
  }

  // MARK: 4. timeline_settings

  private func toolTimelineSettings(args: [String: Any], model: TimelineEditorModel, desktop: MacEditorState) -> ToolOutcome {
    guard let action = (args["action"] as? String)?.lowercased() else {
      return ToolOutcome(ok: false, text: "Provide `action`.", stepSummary: "Missing action")
    }
    func stateJSON() -> [String: Any] {
      let range = desktop.effectiveRange(duration: model.cut.videoLength)
      return [
        "ok": true,
        "playing": model.playing,
        "time": Self.round3(model.time),
        "duration": Self.round3(model.cut.videoLength),
        "mainTrackMagnet": desktop.mainTrackMagnet,
        "linkageEnabled": desktop.linkageEnabled,
        "skimEnabled": desktop.skimEnabled,
        "previewQuality": desktop.previewQuality == .performance ? "performance" : "quality",
        "browserTab": desktop.browserTab.rawValue,
        "inspectorSection": desktop.inspectorSection.rawValue,
        "videoSubTab": desktop.videoSubTab.rawValue,
        "inPoint": range.map { Self.round3($0.lo) } ?? NSNull(),
        "outPoint": range.map { Self.round3($0.hi) } ?? NSNull()
      ]
    }

    switch action {
    case "get":
      return ToolOutcome(ok: true, text: Self.encodeJSON(stateJSON()), stepSummary: "Read timeline settings")
    case "close_all_gaps":
      model.closeAllGaps()
      persistDesktopState(model: model, desktop: desktop)
      return ToolOutcome(ok: true, text: Self.encodeJSON(stateJSON()), stepSummary: "Closed all timeline gaps")
    case "play":
      if !model.playing { model.togglePlay() }
      return ToolOutcome(ok: true, text: Self.encodeJSON(stateJSON()), stepSummary: "Started playback")
    case "pause":
      model.pause()
      return ToolOutcome(ok: true, text: Self.encodeJSON(stateJSON()), stepSummary: "Paused playback")
    case "toggle_play":
      model.togglePlay()
      return ToolOutcome(ok: true, text: Self.encodeJSON(stateJSON()), stepSummary: model.playing ? "Playing" : "Paused")
    case "seek":
      guard let t = Self.doubleArg(args["time"]) else {
        return ToolOutcome(ok: false, text: "Provide `time` in seconds for `seek`.", stepSummary: "Missing time")
      }
      model.pause()
      model.scrub(to: min(model.cut.videoLength, max(0, t)))
      return ToolOutcome(ok: true, text: Self.encodeJSON(stateJSON()), stepSummary: "Seeked to \(Self.fmt(model.time))s")
    case "set":
      if let v = args["mainTrackMagnet"] as? Bool {
        desktop.mainTrackMagnet = v
        model.mainTrackMagnet = v
      }
      if let v = args["linkageEnabled"] as? Bool {
        desktop.linkageEnabled = v
        model.linkageEnabled = v
      }
      if let v = args["skimEnabled"] as? Bool {
        desktop.skimEnabled = v
      }
      if let q = (args["previewQuality"] as? String)?.lowercased() {
        let pq: MacPreviewQuality = (q == "performance") ? .performance : .quality
        desktop.previewQuality = pq
        model.setPreviewQuality(pq)
      }
      if let b = (args["browserTab"] as? String)?.lowercased(), let tab = MacBrowserTab(rawValue: b) {
        desktop.browserTab = tab
      }
      if let sec = (args["inspectorSection"] as? String)?.lowercased(), let s = MacInspectorSection(rawValue: sec) {
        desktop.inspectorSection = s
      }
      if let sub = (args["videoSubTab"] as? String)?.lowercased(), let v = MacVideoSubTab(rawValue: sub) {
        desktop.videoSubTab = v
      }
      if (args["clearInOut"] as? Bool) == true {
        desktop.clearInOut()
      } else {
        let dur = model.cut.videoLength
        if let lo = Self.doubleArg(args["inPoint"]) { desktop.markIn(at: lo, maxDuration: dur) }
        if let hi = Self.doubleArg(args["outPoint"]) { desktop.markOut(at: hi, maxDuration: dur) }
      }
      if let t = Self.doubleArg(args["time"]) {
        model.pause()
        model.scrub(to: min(model.cut.videoLength, max(0, t)))
      }
      persistDesktopState(model: model, desktop: desktop)
      return ToolOutcome(ok: true, text: Self.encodeJSON(stateJSON()), stepSummary: "Updated timeline settings")
    default:
      return ToolOutcome(ok: false, text: "Unknown timeline_settings action `\(action)`.", stepSummary: "Invalid action")
    }
  }

  // MARK: 5. clip_operations

  private func toolClipOperations(args: [String: Any], model: TimelineEditorModel, desktop: MacEditorState) async -> ToolOutcome {
    guard let action = (args["action"] as? String)?.lowercased() else {
      return ToolOutcome(ok: false, text: "Provide `action`.", stepSummary: "Missing action")
    }

    switch action {
    case "split_all":
      model.pause()
      if let at = Self.doubleArg(args["at"]) {
        model.scrub(to: min(model.cut.videoLength, max(0, at)))
      }
      let beforeCounts = (model.cut.pieces.count, model.cut.clipOverlays.count, model.cut.tracks.count, model.cut.texts.count)
      model.splitAllAtPlayhead()
      let afterCounts = (model.cut.pieces.count, model.cut.clipOverlays.count, model.cut.tracks.count, model.cut.texts.count)
      return ToolOutcome(ok: true, text: Self.encodeJSON([
        "ok": true,
        "at": Self.round3(model.time),
        "pieces": afterCounts.0,
        "overlays": afterCounts.1,
        "tracks": afterCounts.2,
        "texts": afterCounts.3,
        "changed": beforeCounts != afterCounts
      ]), stepSummary: "Split all tracks at \(Self.fmt(model.time))s")

    case "delete_left", "delete_right":
      let before = (action == "delete_left")
      let at = Self.doubleArg(args["at"]) ?? model.time
      model.pause()
      var didChange = false
      if let i = Self.intArg(args["pieceIndex"]) {
        model.change(before ? "Delete left" : "Delete right") { c in didChange = c.deleteSide(i, at: at, before: before); return didChange }
      } else if let j = Self.intArg(args["overlayIndex"]) {
        model.change(before ? "Delete left" : "Delete right") { c in didChange = c.deleteClipOverlaySide(j, at: at, before: before); return didChange }
      } else if let j = Self.intArg(args["trackIndex"]) {
        model.change(before ? "Delete left" : "Delete right") { c in didChange = c.deleteTrackSide(j, at: at, before: before); return didChange }
      } else if let j = Self.intArg(args["textIndex"]) {
        model.change(before ? "Delete left" : "Delete right") { c in didChange = c.deleteTextSide(j, at: at, before: before); return didChange }
      } else if let j = Self.intArg(args["stickerIndex"]) {
        model.change(before ? "Delete left" : "Delete right") { c in didChange = c.deleteOverlaySide(j, at: at, before: before); return didChange }
      } else if let j = Self.intArg(args["filterIndex"]) {
        model.change(before ? "Delete left" : "Delete right") { c in didChange = c.deleteFilterBlockSide(j, at: at, before: before); return didChange }
      } else if let j = Self.intArg(args["effectIndex"]) {
        model.change(before ? "Delete left" : "Delete right") { c in didChange = c.deleteEffectBlockSide(j, at: at, before: before); return didChange }
      } else if let i = model.cut.index(at: at) {
        model.change(before ? "Delete left" : "Delete right") { c in didChange = c.deleteSide(i, at: at, before: before); return didChange }
      } else {
        return ToolOutcome(ok: false, text: "No clip or layer found at \(Self.fmt(at))s; pass an explicit index.", stepSummary: "No clip at time")
      }
      guard didChange else {
        return ToolOutcome(ok: false, text: "Playhead \(Self.fmt(at))s is too close to the clip's edge to trim that side.", stepSummary: "Trim edge too close")
      }
      model.syncClipOverlayPlayers()
      model.remix()
      return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "action": action, "at": Self.round3(at), "duration": Self.round3(model.cut.videoLength)]), stepSummary: before ? "Deleted left of \(Self.fmt(at))s" : "Deleted right of \(Self.fmt(at))s")

    case "deactivate", "activate":
      let disable = (action == "deactivate")
      model.pause()
      var didChange = false
      if let i = Self.intArg(args["pieceIndex"]), model.cut.pieces.indices.contains(i) {
        model.change(disable ? "Deactivate clip" : "Activate clip") { c in c.setPieceDisabled(i, disable); didChange = true; return true }
      } else if let j = Self.intArg(args["overlayIndex"]), model.cut.clipOverlays.indices.contains(j) {
        model.change(disable ? "Deactivate overlay" : "Activate overlay") { c in c.setClipOverlayDisabled(j, disable); didChange = true; return true }
      } else if let j = Self.intArg(args["trackIndex"]), model.cut.tracks.indices.contains(j) {
        model.change(disable ? "Deactivate track" : "Activate track") { c in c.setTrackDisabled(j, disable); didChange = true; return true }
      } else if let i = model.selected, model.cut.pieces.indices.contains(i) {
        model.change(disable ? "Deactivate clip" : "Activate clip") { c in c.setPieceDisabled(i, disable); didChange = true; return true }
      } else {
        return ToolOutcome(ok: false, text: "Pass `pieceIndex`, `overlayIndex`, or `trackIndex`.", stepSummary: "Missing target")
      }
      model.remix()
      model.redraw()
      return ToolOutcome(ok: didChange, text: Self.encodeJSON(["ok": didChange, "disabled": disable]), stepSummary: disable ? "Deactivated clip" : "Activated clip")

    case "replace":
      guard let newClipID = (args["clip"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
            let imported = model.store.clips.first(where: { $0.id == newClipID }),
            let file = model.store.media[newClipID] else {
        return ToolOutcome(ok: false, text: "Replacement `clip` id wasn't found in project media.", stepSummary: "Clip not found")
      }
      guard imported.kind == .video || imported.kind == .photo else {
        return ToolOutcome(ok: false, text: "Replacement `clip` must be a video or photo.", stepSummary: "Unsupported media kind")
      }
      let isPhoto = (imported.kind == .photo)
      let startIn = max(0, Self.doubleArg(args["in"]) ?? 0)
      let keepEffects = (args["keepEffects"] as? Bool) ?? false
      let upright = await model.uprightPixels(newClipID, photo: isPhoto)
      var srcDur: Double? = nil
      if !isPhoto {
        let dur = (try? await AVURLAsset(url: file).load(.duration).seconds) ?? 0
        if dur.isFinite, dur > 0 { srcDur = dur }
      }
      guard isActiveToolCallAuthorized(model: model) else { return Self.sessionRevokedOutcome("Session changed") }
      model.pause()
      var ok = false
      if let j = Self.intArg(args["overlayIndex"]), model.cut.clipOverlays.indices.contains(j) {
        let prevLen = model.cut.clipOverlays[j].length
        let prevAspect = (upright.map { $0.width / max(1, $0.height) }) ?? (Double(model.cut.shape.width) / Double(max(1, model.cut.shape.height)))
        let useLen = isPhoto ? prevLen : min(prevLen, max(TimelineCut.shortest, (srcDur ?? prevLen) - startIn))
        model.change("Replace overlay") { c in
          ok = c.replaceClipOverlay(j, with: newClipID, from: isPhoto ? 0 : startIn, length: useLen, photo: isPhoto, aspect: prevAspect, was: prevAspect, keepMask: keepEffects)
          return ok
        }
      } else {
        let i = Self.intArg(args["pieceIndex"]) ?? model.selected ?? 0
        guard model.cut.pieces.indices.contains(i), !model.cut.pieces[i].isGap else {
          return ToolOutcome(ok: false, text: "Invalid `pieceIndex` \(i).", stepSummary: "Invalid piece")
        }
        model.change("Replace clip") { c in
          ok = c.replace(i, with: newClipID, from: isPhoto ? 0 : startIn, photo: isPhoto, sourceLength: srcDur, frame: upright, keepEffects: keepEffects)
          return ok
        }
      }
      guard ok else {
        return ToolOutcome(ok: false, text: "Couldn't replace clip (check source duration and start `in` offset).", stepSummary: "Replace failed")
      }
      model.filmstrip.add(newClipID, file: file, photo: isPhoto)
      model.syncClipOverlayPlayers()
      model.remix()
      return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "clip": newClipID, "duration": Self.round3(model.cut.videoLength)]), stepSummary: "Replaced clip with \(newClipID)")

    case "move_to_overlay":
      let i = Self.intArg(args["pieceIndex"]) ?? model.selected ?? -1
      guard model.cut.pieces.indices.contains(i), !model.cut.pieces[i].isGap else {
        return ToolOutcome(ok: false, text: "Invalid `pieceIndex`.", stepSummary: "Invalid piece")
      }
      let duplicate = (args["duplicate"] as? Bool) ?? false
      let dropTime = Self.doubleArg(args["at"]) ?? (model.cut.starts.indices.contains(i) ? model.cut.starts[i] : model.time)
      let row = max(0, Self.intArg(args["row"]) ?? 0)
      guard let made = await model.movePieceToOverlayAt(i, time: dropTime, row: row, duplicate: duplicate) else {
        return ToolOutcome(ok: false, text: "Couldn't move piece \(i) to overlay track (keep at least one clip on main track unless duplicating, and ensure tracks aren't locked).", stepSummary: "Move to overlay failed")
      }
      return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "overlayIndex": made, "from": Self.round3(model.cut.clipOverlays[made].from), "row": row]), stepSummary: duplicate ? "Duplicated clip to V\(row + 2)" : "Moved clip to V\(row + 2)")

    case "move_to_main":
      let j = Self.intArg(args["overlayIndex"]) ?? model.selectedClipOverlay ?? -1
      guard model.cut.clipOverlays.indices.contains(j) else {
        return ToolOutcome(ok: false, text: "Invalid `overlayIndex`.", stepSummary: "Invalid overlay")
      }
      let o = model.cut.clipOverlays[j]
      guard let upright = await model.uprightPixels(o.clip, photo: o.photo) else {
        return ToolOutcome(ok: false, text: "Couldn't read overlay dimensions.", stepSummary: "Missing dimensions")
      }
      guard isActiveToolCallAuthorized(model: model) else { return Self.sessionRevokedOutcome("Session changed") }
      let at = Self.doubleArg(args["at"])
      model.pause()
      var made: Int?
      model.change("Move to main track") { c in
        made = c.moveOverlayToMainTrack(j, upright: upright, at: at)
        return made != nil
      }
      guard let made else {
        return ToolOutcome(ok: false, text: "Couldn't move overlay \(j) to main track.", stepSummary: "Move to main failed")
      }
      model.selected = made
      model.syncClipOverlayPlayers()
      model.remix()
      return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "pieceIndex": made, "from": Self.round3(model.cut.starts[made])]), stepSummary: "Moved overlay to main track")

    case "copy_paste_attributes":
      let attrs: TimelineCut.ClipAttributes?
      if let sj = Self.intArg(args["sourceOverlayIndex"]) {
        attrs = model.cut.copiedAttributes(clipOverlay: sj)
      } else if let si = Self.intArg(args["sourcePieceIndex"]) {
        attrs = model.cut.copiedAttributes(piece: si)
      } else if let si = model.selected {
        attrs = model.cut.copiedAttributes(piece: si)
      } else {
        attrs = nil
      }
      guard let attrs else {
        return ToolOutcome(ok: false, text: "Provide valid `sourcePieceIndex` or `sourceOverlayIndex`.", stepSummary: "Invalid source")
      }
      let targetPieces = Self.intArrayArg(args["targetPieceIndices"]).filter { model.cut.pieces.indices.contains($0) && !model.cut.pieces[$0].isGap }
      let targetOverlays = Self.intArrayArg(args["targetOverlayIndices"]).filter { model.cut.clipOverlays.indices.contains($0) }
      guard !targetPieces.isEmpty || !targetOverlays.isEmpty else {
        return ToolOutcome(ok: false, text: "Provide at least one destination in `targetPieceIndices` or `targetOverlayIndices`.", stepSummary: "Missing targets")
      }
      var groupMask: TimelineCut.AttributeGroups = []
      let rawGroups = (args["groups"] as? [Any])?.compactMap { ($0 as? String)?.lowercased() } ?? ["all"]
      for g in rawGroups {
        switch g {
        case "all": groupMask.formUnion(.all)
        case "transform": groupMask.insert(.transform)
        case "color": groupMask.insert(.color)
        case "audio": groupMask.insert(.audio)
        case "speed": groupMask.insert(.speed)
        case "maskandchroma", "mask", "chroma": groupMask.insert(.maskAndChroma)
        case "animationandfx", "animation", "fx": groupMask.insert(.animationAndFX)
        default: break
        }
      }
      if groupMask.isEmpty { groupMask = .all }
      model.pause()
      var applied = 0
      model.change("Paste attributes") { c in
        for pi in targetPieces { if c.pasteAttributes(attrs, toPiece: pi, groups: groupMask) { applied += 1 } }
        for oi in targetOverlays { if c.pasteAttributes(attrs, toClipOverlay: oi, groups: groupMask) { applied += 1 } }
        return applied > 0
      }
      model.syncClipOverlayPlayers()
      model.remix()
      return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "appliedCount": applied]), stepSummary: "Pasted attributes to \(applied) clip(s)")

    case "extract_audio":
      let i = Self.intArg(args["pieceIndex"]) ?? model.selected ?? -1
      guard model.cut.pieces.indices.contains(i), !model.cut.pieces[i].isGap, !model.cut.pieces[i].photo else {
        return ToolOutcome(ok: false, text: "Provide a valid video `pieceIndex` for `extract_audio`.", stepSummary: "Invalid video piece")
      }
      let title = (args["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
      model.pause()
      var madeTrack: Int?
      model.change("Extract audio") { c in
        madeTrack = c.extractAudio(i, title: title?.isEmpty == false ? title : nil)
        return madeTrack != nil
      }
      guard let madeTrack else {
        return ToolOutcome(ok: false, text: "Couldn't extract audio from piece \(i).", stepSummary: "Extract audio failed")
      }
      model.remix()
      return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "trackIndex": madeTrack, "from": Self.round3(model.cut.tracks[madeTrack].from), "to": Self.round3(model.cut.tracks[madeTrack].to)]), stepSummary: "Extracted audio to track \(madeTrack)")

    case "sync_video_to_sound":
      await model.syncVideoToSound()
      return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "duration": Self.round3(model.cut.videoLength)]), stepSummary: "Synced video to sound")

    case "arrange_layer":
      let front = (args["front"] as? Bool) ?? true
      let at = Self.doubleArg(args["at"]) ?? model.time
      let ref: LayerRef
      if let j = Self.intArg(args["overlayIndex"]), model.cut.clipOverlays.indices.contains(j) {
        ref = .drawn(.clipOverlay(j))
      } else if let j = Self.intArg(args["textIndex"]), model.cut.texts.indices.contains(j) {
        ref = .drawn(.text(j))
      } else if let j = Self.intArg(args["stickerIndex"]), model.cut.overlays.indices.contains(j) {
        ref = .drawn(.sticker(j))
      } else if let j = Self.intArg(args["effectIndex"]), model.cut.creatorEffects.indices.contains(j) {
        ref = .effect(model.cut.creatorEffects[j].id)
      } else if let j = Self.intArg(args["filterIndex"]), model.cut.filterBlocks.indices.contains(j) {
        ref = .filter(model.cut.filterBlocks[j].id)
      } else if let j = Self.intArg(args["graphicIndex"]), model.cut.graphicClips.indices.contains(j) {
        ref = .drawn(.graphicClip(j))
      } else {
        return ToolOutcome(ok: false, text: "Pass `overlayIndex`, `textIndex`, `stickerIndex`, `graphicIndex`, `effectIndex`, or `filterIndex` for `arrange_layer`.", stepSummary: "Missing layer target")
      }
      model.pause()
      model.change(front ? "Bring to front" : "Send to back") { c in
        _ = c.arrangeLayer(ref, front: front, at: at)
        return true
      }
      model.redraw()
      return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "front": front, "at": Self.round3(at)]), stepSummary: front ? "Brought layer to front" : "Sent layer to back")

    default:
      return ToolOutcome(ok: false, text: "Unknown clip_operations action `\(action)`.", stepSummary: "Invalid action")
    }
  }

  // MARK: 6. manage_clip_markers

  private func toolManageClipMarkers(args: [String: Any], model: TimelineEditorModel, desktop: MacEditorState) -> ToolOutcome {
    guard let action = (args["action"] as? String)?.lowercased() else {
      return ToolOutcome(ok: false, text: "Provide `action`.", stepSummary: "Missing action")
    }
    let scope = ((args["scope"] as? String)?.lowercased()) ?? (args["clip"] != nil || args["sourceTime"] != nil || args["pieceIndex"] != nil ? "clip" : "all")
    func timelineJSON() -> [[String: Any]] {
      desktop.markers.map { ["id": $0.id.uuidString, "time": Self.round3($0.time), "label": $0.label, "colorHex": $0.colorHex] }
    }
    func clipJSON() -> [[String: Any]] {
      model.desktopClipMarkers.map { ["id": $0.id.uuidString, "clip": $0.clipID, "sourceTime": Self.round3($0.sourceTime), "label": $0.label] }
    }

    switch action {
    case "list":
      var out: [String: Any] = ["ok": true]
      if scope == "all" || scope == "timeline" { out["timelineMarkers"] = timelineJSON() }
      if scope == "all" || scope == "clip" { out["clipMarkers"] = clipJSON() }
      return ToolOutcome(ok: true, text: Self.encodeJSON(out), stepSummary: "Listed markers")

    case "add":
      let label = (args["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      if scope == "clip" {
        var clipID = (args["clip"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        var srcTime = Self.doubleArg(args["sourceTime"])
        if clipID == nil || srcTime == nil {
          let t = Self.doubleArg(args["time"]) ?? model.time
          let idx = Self.intArg(args["pieceIndex"]) ?? model.cut.index(at: t)
          if let i = idx, model.cut.pieces.indices.contains(i), !model.cut.pieces[i].isGap {
            let p = model.cut.pieces[i]
            clipID = clipID ?? p.clip
            if srcTime == nil {
              let s = model.cut.starts[i]
              srcTime = p.source(at: min(p.length, max(0, t - s)))
            }
          }
        }
        guard let clipID, !clipID.isEmpty, let srcTime, srcTime.isFinite, srcTime >= 0 else {
          return ToolOutcome(ok: false, text: "Provide `clip` + `sourceTime` (or `pieceIndex` + `time`) for a clip marker.", stepSummary: "Missing clip marker args")
        }
        var next = model.desktopClipMarkers
        let marker = MacClipMarker(clipID: clipID, sourceTime: MacEditorState.clipMarkerTime(srcTime), label: String(label.prefix(80)))
        next.append(marker)
        next.sort { $0.sourceTime < $1.sourceTime }
        model.setClipMarkers(next, name: "Add clip marker")
        desktop.clipMarkers = model.desktopClipMarkers
        persistDesktopState(model: model, desktop: desktop)
        return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "scope": "clip", "id": marker.id.uuidString, "clip": clipID, "sourceTime": Self.round3(marker.sourceTime), "label": marker.label]), stepSummary: "Added clip marker")
      } else {
        let t = min(model.cut.videoLength, max(0, Self.doubleArg(args["time"]) ?? model.time))
        let colorHex = (args["colorHex"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? MacTimelineMarker.defaultColorHex
        let m = MacTimelineMarker(time: t, label: String(label.prefix(80)), colorHex: colorHex.isEmpty ? MacTimelineMarker.defaultColorHex : colorHex)
        desktop.markers.append(m)
        desktop.markers.sort { $0.time < $1.time }
        persistDesktopState(model: model, desktop: desktop)
        return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "scope": "timeline", "id": m.id.uuidString, "time": Self.round3(m.time), "label": m.label, "colorHex": m.colorHex]), stepSummary: "Added timeline marker")
      }

    case "update":
      guard let idStr = args["id"] as? String, let uuid = UUID(uuidString: idStr) else {
        return ToolOutcome(ok: false, text: "Provide marker `id` UUID to update.", stepSummary: "Missing id")
      }
      if let idx = desktop.markers.firstIndex(where: { $0.id == uuid }) {
        let label = (args["label"] as? String) ?? desktop.markers[idx].label
        let color = (args["colorHex"] as? String) ?? desktop.markers[idx].colorHex
        if let t = Self.doubleArg(args["time"]) { desktop.markers[idx].time = min(model.cut.videoLength, max(0, t)) }
        desktop.updateMarker(uuid, label: label, colorHex: color)
        desktop.markers.sort { $0.time < $1.time }
        persistDesktopState(model: model, desktop: desktop)
        return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "scope": "timeline", "id": idStr]), stepSummary: "Updated timeline marker")
      }
      if let idx = model.desktopClipMarkers.firstIndex(where: { $0.id == uuid }) {
        var next = model.desktopClipMarkers
        if let label = args["label"] as? String { next[idx].label = String(label.prefix(80)) }
        if let st = Self.doubleArg(args["sourceTime"]), st >= 0 { next[idx].sourceTime = MacEditorState.clipMarkerTime(st) }
        next.sort { $0.sourceTime < $1.sourceTime }
        model.setClipMarkers(next, name: "Update clip marker")
        desktop.clipMarkers = model.desktopClipMarkers
        persistDesktopState(model: model, desktop: desktop)
        return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "scope": "clip", "id": idStr]), stepSummary: "Updated clip marker")
      }
      return ToolOutcome(ok: false, text: "Marker `\(idStr)` not found.", stepSummary: "Marker not found")

    case "delete":
      guard let idStr = args["id"] as? String, let uuid = UUID(uuidString: idStr) else {
        return ToolOutcome(ok: false, text: "Provide marker `id` UUID to delete.", stepSummary: "Missing id")
      }
      if desktop.markers.contains(where: { $0.id == uuid }) {
        desktop.removeMarker(uuid)
        persistDesktopState(model: model, desktop: desktop)
        return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "scope": "timeline", "deleted": idStr]), stepSummary: "Deleted timeline marker")
      }
      if model.desktopClipMarkers.contains(where: { $0.id == uuid }) {
        let next = model.desktopClipMarkers.filter { $0.id != uuid }
        model.setClipMarkers(next, name: "Delete clip marker")
        desktop.clipMarkers = model.desktopClipMarkers
        persistDesktopState(model: model, desktop: desktop)
        return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "scope": "clip", "deleted": idStr]), stepSummary: "Deleted clip marker")
      }
      return ToolOutcome(ok: false, text: "Marker `\(idStr)` not found.", stepSummary: "Marker not found")

    case "clear":
      if scope == "all" || scope == "timeline" { desktop.markers.removeAll() }
      if scope == "all" || scope == "clip" {
        model.setClipMarkers([], name: "Clear clip markers")
        desktop.clipMarkers = []
      }
      persistDesktopState(model: model, desktop: desktop)
      return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "cleared": scope]), stepSummary: "Cleared markers")

    default:
      return ToolOutcome(ok: false, text: "Unknown manage_clip_markers action `\(action)`.", stepSummary: "Invalid action")
    }
  }

  // MARK: 7. set_mask

  private func toolSetMask(args: [String: Any], model: TimelineEditorModel) -> ToolOutcome {
    let target: ClipOrOverlayTarget
    switch resolveClipOrOverlayTarget(args, model: model) {
    case .resolved(let t): target = t
    case .failed(let err): return err
    }

    let kindRaw = (args["kind"] as? String)?.lowercased()
    let existing: EditDocument.ShapeMask? = switch target {
    case .piece(let i): model.cut.pieces[i].mask
    case .overlay(let j): model.cut.clipOverlays[j].mask
    }

    let nextMask: EditDocument.ShapeMask?
    if kindRaw == "none" {
      nextMask = nil
    } else {
      let resolvedKind = kindRaw ?? existing?.kind ?? "circle"
      guard ShapeMasks.Kind(rawValue: resolvedKind) != nil else {
        return ToolOutcome(ok: false, text: "Unsupported mask kind `\(resolvedKind)`. Use none, horizontal, mirror, circle, rectangle, heart, star, text, or pen.", stepSummary: "Invalid mask kind")
      }
      var m = (existing?.kind == resolvedKind ? existing : nil) ?? EditDocument.ShapeMask(kind: resolvedKind)
      if let x = Self.doubleArg(args["x"]) { m.x = x }
      if let y = Self.doubleArg(args["y"]) { m.y = y }
      if let w = Self.doubleArg(args["w"]) { m.w = w }
      if let h = Self.doubleArg(args["h"]) { m.h = h }
      if let r = Self.doubleArg(args["rotate"]) { m.rotate = r }
      if let f = Self.doubleArg(args["feather"]) { m.feather = min(100, max(0, f)) }
      if let c = Self.doubleArg(args["corners"]) { m.corners = min(100, max(0, c)) }
      if let e = Self.doubleArg(args["expand"]) { m.expand = min(100, max(-100, e)) }
      if let inv = args["invert"] as? Bool { m.invert = inv ? true : nil }
      if let txt = args["text"] as? String { m.text = txt }
      if let font = args["font"] as? String { m.font = font }
      if let pts = Self.doubleMatrixArg(args["points"]) { m.points = pts }
      if let closed = args["closed"] as? Bool { m.closed = closed ? nil : false }
      nextMask = ShapeMasks.tidy(m) ?? m
    }

    model.pause()
    model.change(nextMask == nil ? "Remove mask" : "Mask") { c in
      switch target {
      case .piece(let i): c.setMask(i, nextMask)
      case .overlay(let j): c.setClipOverlayMask(j, nextMask)
      }
      return true
    }
    model.redraw()
    return ToolOutcome(ok: true, text: Self.encodeJSON([
      "ok": true,
      "kind": nextMask?.kind ?? "none",
      "invert": nextMask?.invert == true
    ]), stepSummary: nextMask == nil ? "Removed mask" : "Applied \(nextMask!.kind) mask")
  }

  // MARK: 8. set_chroma_key

  private func toolSetChromaKey(args: [String: Any], model: TimelineEditorModel) -> ToolOutcome {
    let target: ClipOrOverlayTarget
    switch resolveClipOrOverlayTarget(args, model: model) {
    case .resolved(let t): target = t
    case .failed(let err): return err
    }

    let clear = (args["clear"] as? Bool) == true
    let existing: EditDocument.Chroma? = switch target {
    case .piece(let i): model.cut.pieces[i].chroma
    case .overlay(let j): model.cut.clipOverlays[j].chroma
    }

    let next: EditDocument.Chroma?
    if clear {
      next = nil
    } else {
      let color = (args["color"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? existing?.color ?? "#00ff00"
      let intensity = min(1, max(0, Self.doubleArg(args["intensity"]) ?? existing?.intensity ?? 0.25))
      var c = EditDocument.Chroma(color: color, intensity: intensity)
      c.shadow = Self.doubleArg(args["shadow"]).map { min(1, max(0, $0)) } ?? existing?.shadow
      c.feather = Self.doubleArg(args["feather"]).map { min(1, max(0, $0)) } ?? existing?.feather
      c.clean = Self.doubleArg(args["clean"]).map { min(1, max(0, $0)) } ?? existing?.clean
      next = c
    }

    model.pause()
    model.change(next == nil ? "Remove chroma key" : "Chroma key") { c in
      switch target {
      case .piece(let i): c.setChroma(i, next)
      case .overlay(let j): _ = c.setClipOverlayChroma(j, next, at: model.time)
      }
      return true
    }
    model.redraw()
    return ToolOutcome(ok: true, text: Self.encodeJSON([
      "ok": true,
      "cleared": next == nil,
      "color": next?.color ?? NSNull(),
      "intensity": next?.intensity ?? NSNull()
    ]), stepSummary: next == nil ? "Cleared chroma key" : "Set chroma key (\(next!.color))")
  }

  // MARK: 9. set_cutout

  private func toolSetCutout(args: [String: Any], model: TimelineEditorModel, desktop: MacEditorState) -> ToolOutcome {
    let target: ClipOrOverlayTarget
    switch resolveClipOrOverlayTarget(args, model: model) {
    case .resolved(let t): target = t
    case .failed(let err): return err
    }

    if let mRaw = (args["cutoutModel"] as? String)?.lowercased() {
      switch mRaw {
      case "fast": desktop.cutoutModel = .fast
      case "balanced": desktop.cutoutModel = .balanced
      case "highquality", "high_quality", "hq": desktop.cutoutModel = .highQuality
      default: break
      }
      UserDefaults.standard.set(desktop.cutoutModel.rawValue, forKey: "mac.cutoutModel")
    }

    let enabled = args["enabled"] as? Bool
    let existing: EditDocument.ClipBackground? = switch target {
    case .piece(let i): model.cut.pieces[i].background
    case .overlay(let j): model.cut.clipOverlays[j].background
    }

    let next: EditDocument.ClipBackground?
    if enabled == false {
      next = nil
    } else {
      var bg = (existing?.off == true ? nil : existing) ?? EditDocument.ClipBackground()
      bg.off = nil
      if let subj = (args["subject"] as? String)?.lowercased() {
        bg.subject = (subj == "person") ? "person" : nil
      }
      if let f = Self.doubleArg(args["feather"]) { bg.feather = min(100, max(0, f)) == 0 ? nil : min(100, max(0, f)) }
      if let e = Self.doubleArg(args["expand"]) { bg.expand = min(100, max(-100, e)) == 0 ? nil : min(100, max(-100, e)) }
      if let inv = args["invert"] as? Bool { bg.invert = inv ? true : nil }
      if case .piece = target {
        if let b = (args["background"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) {
          bg.background = b.lowercased() == "none" || b.isEmpty ? nil : b
        }
        if let bl = Self.intArg(args["blur"]) { bg.blur = min(4, max(1, bl)) }
        if let img = (args["image"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) {
          bg.image = img.lowercased() == "none" || img.isEmpty ? nil : img
        }
      }
      if let osRaw = (args["outlineStyle"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) {
        if osRaw.lowercased() == "none" || osRaw.isEmpty {
          bg.outline = nil
        } else if let style = CutoutOutline.Style.allCases.first(where: { $0.rawValue.caseInsensitiveCompare(osRaw) == .orderedSame }) {
          var o = (bg.outline?.style == style.rawValue ? bg.outline : nil) ?? EditDocument.Outline(style: style.rawValue)
          if let col = args["outlineColor"] as? String { o.color = col }
          if let s = Self.doubleArg(args["outlineSize"]) { o.size = min(100, max(0, s)) }
          if let d = Self.doubleArg(args["outlineDistance"]) { o.distance = min(100, max(0, d)) }
          if let tx = Self.doubleArg(args["outlineTexture"]) { o.texture = min(100, max(0, tx)) }
          if let op = Self.doubleArg(args["outlineOpacity"]) { o.opacity = min(100, max(0, op)) }
          if let ox = Self.doubleArg(args["outlineX"]) { o.x = min(100, max(0, ox)) }
          if let oy = Self.doubleArg(args["outlineY"]) { o.y = min(100, max(0, oy)) }
          bg.outline = o
        } else {
          return ToolOutcome(ok: false, text: "Unknown outlineStyle `\(osRaw)`.", stepSummary: "Invalid outline style")
        }
      }
      next = bg
    }

    model.pause()
    model.change(next == nil ? "Remove BG off" : "Remove BG") { c in
      switch target {
      case .piece(let i): c.setBackground(i, next)
      case .overlay(let j): c.setClipOverlayBackground(j, next)
      }
      return true
    }
    model.redraw()
    return ToolOutcome(ok: true, text: Self.encodeJSON([
      "ok": true,
      "enabled": next != nil,
      "subject": next?.subject ?? "auto",
      "cutoutModel": desktop.cutoutModel.rawValue,
      "outline": next?.outline?.style ?? NSNull()
    ]), stepSummary: next == nil ? "Disabled Remove BG" : "Configured Remove BG")
  }

  // MARK: 10. set_video_enhance

  private func toolSetVideoEnhance(args: [String: Any], model: TimelineEditorModel) async -> ToolOutcome {
    let target: ClipOrOverlayTarget
    switch resolveClipOrOverlayTarget(args, model: model) {
    case .resolved(let t): target = t
    case .failed(let err): return err
    }

    let isPhoto: Bool = switch target {
    case .piece(let i): model.cut.pieces[i].photo
    case .overlay(let j): model.cut.clipOverlays[j].photo
    }

    var q: EditDocument.Quality? = switch target {
    case .piece(let i): model.cut.pieces[i].quality
    case .overlay(let j): model.cut.clipOverlays[j].quality
    }
    let touchQuality = (args["clearQuality"] as? Bool) == true || args["enhance"] != nil || args["denoise"] != nil || args["stabilize"] != nil || args["flow"] != nil || args["superRes"] != nil || args["deflicker"] != nil
    if (args["clearQuality"] as? Bool) == true {
      q = nil
    } else if touchQuality {
      var cur = q ?? EditDocument.Quality()
      if let v = Self.intArg(args["enhance"]) { cur.enhance = v <= 0 ? nil : min(3, v) }
      if let v = Self.intArg(args["denoise"]) { cur.denoise = v <= 0 ? nil : min(3, v) }
      if !isPhoto {
        if let v = Self.intArg(args["stabilize"]) { cur.stabilize = v <= 0 ? nil : min(3, v) }
        if let v = Self.intArg(args["flow"]) { cur.flow = [30, 50, 60].contains(v) ? v : nil }
        if let v = Self.intArg(args["deflicker"]) { cur.deflicker = v <= 0 ? nil : min(3, v) }
      }
      if let v = Self.intArg(args["superRes"]) { cur.superRes = (v == 2 || v == 4) ? v : nil }
      q = cur.isEmpty ? nil : cur
    }

    var mb: EditDocument.MotionBlur? = switch target {
    case .piece(let i): model.cut.pieces[i].motionBlur
    case .overlay(let j): model.cut.clipOverlays[j].motionBlur
    }
    let touchMB = (args["clearMotionBlur"] as? Bool) == true || args["motionBlur"] != nil || args["motionBlurBlend"] != nil || args["motionBlurDirection"] != nil || args["motionBlurTimes"] != nil || args["motionBlurAngle"] != nil
    if (args["clearMotionBlur"] as? Bool) == true {
      mb = nil
    } else if touchMB && !isPhoto {
      var cur = mb ?? EditDocument.MotionBlur()
      if let v = Self.doubleArg(args["motionBlur"]) { cur.blur = v }
      if let v = Self.doubleArg(args["motionBlurBlend"]) { cur.blend = v }
      if let d = args["motionBlurDirection"] as? String { cur.direction = d }
      if let t = Self.intArg(args["motionBlurTimes"]) { cur.times = t }
      if let a = Self.doubleArg(args["motionBlurAngle"]) { cur.angle = a }
      mb = MotionBlurs.tidy(cur)
    }

    let touchGround = args["groundBackground"] != nil || args["groundBlur"] != nil || args["groundImage"] != nil
    var nextGround: EditDocument.ClipBackground? = nil
    if case .piece(let i) = target, touchGround {
      var g = model.cut.pieces[i].ground ?? EditDocument.ClipBackground()
      if let b = (args["groundBackground"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) {
        g.background = b.lowercased() == "none" || b.isEmpty ? nil : b
      }
      if let bl = Self.intArg(args["groundBlur"]) { g.blur = min(4, max(1, bl)) }
      if let img = (args["groundImage"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) {
        g.image = img.lowercased() == "none" || img.isEmpty ? nil : img
      }
      nextGround = (g.background == nil && g.image == nil && g.pattern == nil) ? nil : g
    }

    let touchReframe = args["autoReframe"] != nil || args["autoReframeSpeed"] != nil
    var computedReframe: EditDocument.AutoReframe?? = nil
    if touchReframe && !isPhoto {
      let speed = Self.doubleArg(args["autoReframeSpeed"]).map { min(1, max(0, $0)) }
      if (args["autoReframe"] as? Bool) == false {
        computedReframe = .some(nil)
      } else if (args["autoReframe"] as? Bool) == true {
        let clipID: String
        let rangeA: Double
        let rangeB: Double
        switch target {
        case .piece(let i): clipID = model.cut.pieces[i].clip; rangeA = model.cut.pieces[i].a; rangeB = model.cut.pieces[i].b
        case .overlay(let j): clipID = model.cut.clipOverlays[j].clip; rangeA = model.cut.clipOverlays[j].a; rangeB = model.cut.clipOverlays[j].b
        }
        if let file = model.store.media[clipID], let faces = try? await AutoReframe.track(AVURLAsset(url: file), from: rangeA, to: rangeB) {
          let aspect = Double(model.cut.shape.width) / Double(max(1, model.cut.shape.height))
          let made = AutoReframe.make(faces, aspect: aspect, speed: speed ?? AutoReframe.normal, from: rangeA, to: rangeB)
          computedReframe = .some(AutoReframe.tidy(made))
        } else {
          return ToolOutcome(ok: false, text: "Couldn't run Auto Reframe face tracking on clip \"\(clipID)\".", stepSummary: "Auto Reframe failed")
        }
      } else if let speed {
        let existing: EditDocument.AutoReframe? = switch target {
        case .piece(let i): model.cut.pieces[i].reframe
        case .overlay(let j): model.cut.clipOverlays[j].reframe
        }
        if var r = existing {
          r.speed = speed
          computedReframe = .some(AutoReframe.tidy(r))
        }
      }
    }

    guard isActiveToolCallAuthorized(model: model) else { return Self.sessionRevokedOutcome("Session changed") }
    let overlayWhole = CGSize(width: model.cut.shape.width, height: model.cut.shape.height)
    let overlayAspect = Double(model.cut.shape.width) / Double(max(1, model.cut.shape.height))
    model.pause()
    model.change("Video enhance") { c in
      switch target {
      case .piece(let i):
        if touchQuality { c.setQuality(i, q) }
        if touchMB && !isPhoto { c.setMotionBlur(i, mb) }
        if touchGround { c.setGround(i, nextGround) }
        if let rf = computedReframe { c.setReframe(i, rf) }
      case .overlay(let j):
        if touchQuality { c.setClipOverlayQuality(j, q) }
        if touchMB && !isPhoto { c.setClipOverlayMotionBlur(j, mb) }
        if let rf = computedReframe { _ = c.setClipOverlayReframe(j, rf, aspect: rf == nil ? nil : overlayAspect, whole: overlayWhole) }
      }
      return true
    }
    model.redraw()
    return ToolOutcome(ok: true, text: Self.encodeJSON([
      "ok": true,
      "hasQuality": q != nil,
      "hasMotionBlur": mb != nil,
      "hasGround": nextGround != nil
    ]), stepSummary: "Updated video enhance settings")
  }

  // MARK: 11. set_speed_advanced

  private func toolSetSpeedAdvanced(args: [String: Any], model: TimelineEditorModel) -> ToolOutcome {
    let target: ClipOrOverlayTarget
    switch resolveClipOrOverlayTarget(args, model: model) {
    case .resolved(let t): target = t
    case .failed(let err): return err
    }

    let isPhoto: Bool = switch target {
    case .piece(let i): model.cut.pieces[i].photo
    case .overlay(let j): model.cut.clipOverlays[j].photo
    }
    guard !isPhoto else {
      return ToolOutcome(ok: false, text: "Speed controls apply to video clips only.", stepSummary: "Not a video clip")
    }

    model.pause()
    var ok = true
    model.change("Speed") { c in
      if let rate = Self.doubleArg(args["speed"]) {
        let clamped = min(EditDocument.Piece.rates.upperBound, max(EditDocument.Piece.rates.lowerBound, rate))
        switch target {
        case .piece(let i):
          _ = c.setCurve(i, curve: nil)
          _ = c.setVelocity(i, nil)
          c.setSpeed(i, clamped)
        case .overlay(let j):
          _ = c.setClipOverlayCurve(j, curve: nil)
          _ = c.setClipOverlayVelocity(j, nil)
          _ = c.setClipOverlaySpeed(j, clamped)
        }
      }
      if let preset = (args["curvePreset"] as? String)?.lowercased() {
        let curve: SpeedCurve?
        if preset == "none" {
          curve = nil
        } else if let pts = Self.doubleMatrixArg(args["curvePoints"]), pts.count >= 2 {
          curve = SpeedCurve(kind: preset == "custom" ? SpeedCurve.custom : preset, points: pts, timing: SpeedCurve.evenTime)
        } else {
          curve = SpeedCurve.preset(preset)
        }
        switch target {
        case .piece(let i): ok = c.setCurve(i, curve: curve) && ok
        case .overlay(let j): ok = c.setClipOverlayCurve(j, curve: curve) && ok
        }
      } else if let pts = Self.doubleMatrixArg(args["curvePoints"]), pts.count >= 2 {
        let curve = SpeedCurve(kind: SpeedCurve.custom, points: pts, timing: SpeedCurve.evenTime)
        switch target {
        case .piece(let i): ok = c.setCurve(i, curve: curve) && ok
        case .overlay(let j): ok = c.setClipOverlayCurve(j, curve: curve) && ok
        }
      }
      if let vKind = (args["velocityKind"] as? String)?.lowercased() {
        let vel: VelocityEffect?
        if vKind == "none" {
          vel = nil
        } else {
          let rawBeats = (args["velocityBeats"] as? [Any])?.compactMap { Self.doubleArg($0) } ?? [0.2, 0.4, 0.6, 0.8]
          vel = VelocityEffect(
            kind: vKind,
            beats: rawBeats,
            intensity: Self.doubleArg(args["velocityIntensity"]),
            speed: Self.doubleArg(args["velocitySpeed"]),
            frequency: Self.intArg(args["velocityFrequency"])
          )
        }
        switch target {
        case .piece(let i): ok = c.setVelocity(i, vel) && ok
        case .overlay(let j): ok = c.setClipOverlayVelocity(j, vel) && ok
        }
      }
      if let smRaw = (args["smooth"] as? String)?.lowercased() {
        let way: SmoothSlowMo? = (smRaw == "none") ? nil : SmoothSlowMo(rawValue: smRaw)
        switch target {
        case .piece(let i): _ = c.setSmooth(i, way)
        case .overlay(let j): _ = c.setClipOverlaySmooth(j, way)
        }
      }
      if let cp = args["changePitch"] as? Bool {
        switch target {
        case .piece(let i): c.setChangePitch(i, cp)
        case .overlay(let j): c.setClipOverlayChangePitch(j, cp)
        }
      }
      if let rev = args["reversed"] as? Bool {
        switch target {
        case .piece(let i):
          if c.pieces[i].reversed != rev { ok = c.reverse(i) && ok }
        case .overlay(let j):
          if c.clipOverlays[j].reversed != rev { ok = c.reverseClipOverlay(j) && ok }
        }
      }
      return true
    }
    if (args["reversed"] as? Bool) == true { model.makeMissingReversed() }
    model.syncClipOverlayPlayers()
    model.remix()
    return ToolOutcome(ok: ok, text: Self.encodeJSON(["ok": ok, "duration": Self.round3(model.cut.videoLength)]), stepSummary: "Updated clip speed settings")
  }

  // MARK: 12. set_clip_animation

  private func toolSetClipAnimation(args: [String: Any], model: TimelineEditorModel) -> ToolOutcome {
    if (args["listCatalog"] as? Bool) == true {
      let q = ((args["query"] as? String) ?? "").lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
      func hit(_ id: String, _ name: String, _ words: [String]) -> Bool {
        q.isEmpty || id.lowercased().contains(q) || name.lowercased().contains(q) || words.contains { $0.lowercased().contains(q) }
      }
      let moves = ClipAnimations.moves.filter { hit($0.id, $0.name, $0.words) }.map { ["id": $0.id, "name": $0.name] }
      let presets = ClipAnimations.presets.filter { hit($0.id, $0.name, $0.words) }.prefix(80).map {
        ["id": $0.id, "name": $0.name, "category": $0.category, "defaultDur": $0.length] as [String: Any]
      }
      let combos = ClipAnimations.combos.filter { hit($0.id, $0.name, $0.words) }.map {
        ["id": $0.id, "name": $0.name, "category": $0.category]
      }
      return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "moves": moves, "inPresets": Array(presets), "combos": combos]), stepSummary: "Listed clip animations")
    }

    let target: ClipOrOverlayTarget
    switch resolveClipOrOverlayTarget(args, model: model) {
    case .resolved(let t): target = t
    case .failed(let err): return err
    }

    var enterArg: EditDocument.ClipMotion?? = nil
    if let k = (args["enterKind"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) {
      if k.lowercased() == "none" || k.isEmpty {
        enterArg = .some(nil)
      } else {
        let defDur = ClipAnimations.preset(k)?.length ?? ClipAnimations.defaultDuration
        let dur = max(0.05, Self.doubleArg(args["enterDur"]) ?? defDur)
        enterArg = .some(EditDocument.ClipMotion(kind: k, dur: dur))
      }
    }
    var exitArg: EditDocument.ClipMotion?? = nil
    if let k = (args["exitKind"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) {
      if k.lowercased() == "none" || k.isEmpty {
        exitArg = .some(nil)
      } else {
        let dur = max(0.05, Self.doubleArg(args["exitDur"]) ?? ClipAnimations.defaultDuration)
        exitArg = .some(EditDocument.ClipMotion(kind: k, dur: dur))
      }
    }
    var comboArg: String?? = nil
    if let k = (args["combo"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) {
      comboArg = (k.lowercased() == "none" || k.isEmpty) ? .some(nil) : .some(k)
    }

    model.pause()
    model.change("Animation") { c in
      switch target {
      case .piece(let i): c.setMotion(i, enter: enterArg, exit: exitArg, combo: comboArg)
      case .overlay(let j): c.setClipOverlayMotion(j, enter: enterArg, exit: exitArg, combo: comboArg)
      }
      return true
    }
    model.redraw()
    return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true]), stepSummary: "Updated clip animation")
  }

  // MARK: 13. set_color_advanced

  private func toolSetColorAdvanced(args: [String: Any], model: TimelineEditorModel) -> ToolOutcome {
    let target: ClipOrOverlayTarget
    switch resolveClipOrOverlayTarget(args, model: model) {
    case .resolved(let t): target = t
    case .failed(let err): return err
    }

    func gradeJSON() -> [String: Any] {
      switch target {
      case .piece(let i):
        let p = model.cut.pieces[i]
        return ["ok": true, "adjust": p.adjust, "maps": p.maps, "filter": p.filter ?? NSNull(), "filterAmount": p.filterAmount]
      case .overlay(let j):
        let o = model.cut.clipOverlays[j]
        return ["ok": true, "adjust": o.adjust, "maps": o.maps, "filter": o.filter ?? NSNull(), "filterAmount": o.filterAmount]
      }
    }

    if (args["inspect"] as? Bool) == true {
      return ToolOutcome(ok: true, text: Self.encodeJSON(gradeJSON()), stepSummary: "Inspected clip color grade")
    }

    model.pause()
    if (args["reset"] as? Bool) == true {
      model.change("Reset color") { c in
        switch target {
        case .piece(let i):
          c.setAdjust(i, all: [:], maps: [:])
          c.setFilter(i, nil)
        case .overlay(let j):
          c.setClipOverlayAdjust(j, all: [:], maps: [:])
          c.setClipOverlayFilter(j, nil)
        }
        return true
      }
      model.redraw()
      return ToolOutcome(ok: true, text: Self.encodeJSON(gradeJSON()), stepSummary: "Reset clip color grade")
    }

    var curAdjust: [String: Double]
    var curMaps: [String: [String: [Double]]]
    switch target {
    case .piece(let i): curAdjust = model.cut.pieces[i].adjust; curMaps = model.cut.pieces[i].maps
    case .overlay(let j): curAdjust = model.cut.clipOverlays[j].adjust; curMaps = model.cut.clipOverlays[j].maps
    }

    let touchAdjust = args["adjust"] != nil || args["maps"] != nil
    if let adjObj = args["adjust"] as? [String: Any] {
      for (k, raw) in adjObj {
        if let v = Self.doubleArg(raw) { curAdjust[k] = v }
      }
    }
    if let mapsObj = args["maps"] as? [String: Any] {
      if (args["replaceMaps"] as? Bool) == true { curMaps = [:] }
      for (group, rawChannels) in mapsObj {
        guard let chDict = rawChannels as? [String: Any] else { continue }
        var parsed: [String: [Double]] = curMaps[group] ?? [:]
        for (ch, rawVals) in chDict {
          if let arr = rawVals as? [Any] {
            parsed[ch] = arr.compactMap { Self.doubleArg($0) }
          }
        }
        curMaps[group] = parsed
      }
    }
    let filterArg = args["filter"] as? String
    let filterAmount = Self.doubleArg(args["filterAmount"])

    model.change("Color adjust") { c in
      switch target {
      case .piece(let i):
        if touchAdjust { c.setAdjust(i, all: curAdjust, maps: curMaps) }
        if let f = filterArg {
          let resolved = (f.lowercased() == "none" || f.isEmpty) ? nil : (Filters.named(f)?.name ?? f)
          let isBuiltIn = resolved.map { Filters.named($0) != nil } ?? false
          c.setFilter(i, resolved, amount: filterAmount ?? Filters.standardAmount, builtIn: isBuiltIn)
        } else if let amt = filterAmount, let existing = c.pieces[i].filter {
          c.setFilter(i, existing, amount: amt, builtIn: c.pieces[i].filterBuiltin)
        }
      case .overlay(let j):
        if touchAdjust { c.setClipOverlayAdjust(j, all: curAdjust, maps: curMaps) }
        if let f = filterArg {
          let resolved = (f.lowercased() == "none" || f.isEmpty) ? nil : (Filters.named(f)?.name ?? f)
          let isBuiltIn = resolved.map { Filters.named($0) != nil } ?? false
          c.setClipOverlayFilter(j, resolved, amount: filterAmount ?? Filters.standardAmount, builtIn: isBuiltIn)
        } else if let amt = filterAmount, let existing = c.clipOverlays[j].filter {
          c.setClipOverlayFilter(j, existing, amount: amt, builtIn: c.clipOverlays[j].filterBuiltin)
        }
      }
      return true
    }
    model.syncClipOverlayPlayers()
    model.redraw()
    return ToolOutcome(ok: true, text: Self.encodeJSON(gradeJSON()), stepSummary: "Updated clip color grade")
  }

  // MARK: 14. set_audio_advanced

  private func toolSetAudioAdvanced(args: [String: Any], model: TimelineEditorModel) -> ToolOutcome {
    if (args["listVoiceFilters"] as? Bool) == true {
      let filters = VoiceFilters.all.map { ["id": $0.id, "name": $0.name] }
      let chars = VoiceFilters.characters.map { ["id": $0.id, "name": $0.name] }
      return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "voiceFilters": filters, "freeVoiceCharacters": chars]), stepSummary: "Listed voice filters & characters")
    }

    let trackIdx = Self.intArg(args["trackIndex"])
    let overlayIdx = Self.intArg(args["overlayIndex"])
    let pieceIdx = Self.intArg(args["pieceIndex"])

    let vfRaw = (args["voiceFilter"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    if let vfRaw, !vfRaw.isEmpty, vfRaw.lowercased() != "none", VoiceFilters.named(vfRaw) == nil {
      return ToolOutcome(ok: false, text: "Unknown voiceFilter `\(vfRaw)`. Call set_audio_advanced(listVoiceFilters: true) to see valid ids.", stepSummary: "Unknown voice filter")
    }
    let vfNext: String?? = vfRaw.map { $0.isEmpty || $0.lowercased() == "none" ? nil : $0 }

    let chRaw = (args["channelMode"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    let chNext: EditDocument.AudioChannelMode?? = chRaw.map { raw in
      raw.lowercased() == "none" || raw.isEmpty ? nil : EditDocument.AudioChannelMode(rawValue: raw)
    }

    let isoRaw = (args["voiceIsolation"] as? String)?.lowercased()
    let isoNext: TimelineCut.Isolation? = isoRaw.flatMap { r in
      switch r {
      case "keep": return .keep
      case "remove": return .remove
      case "none": return TimelineCut.Isolation.none
      default: return nil
      }
    }
    let reduceNoise = args["reduceNoise"] as? Bool
    let voiceEnhance = Self.doubleArg(args["voiceEnhance"])
    let normDb = Self.doubleArg(args["normalizeDb"])
    let clearNorm = (args["clearNormalize"] as? Bool) == true

    model.pause()
    if let ti = trackIdx {
      guard model.cut.tracks.indices.contains(ti) else {
        return ToolOutcome(ok: false, text: "Invalid trackIndex \(ti).", stepSummary: "Invalid audio track")
      }
      model.change("Audio settings") { c in
        if let vf = vfNext { c.setTrackFilter(ti, vf) }
        if clearNorm { c.setTrackNormalize(ti, nil) } else if let db = normDb { c.setTrackNormalize(ti, db) }
        if let ch = chNext { c.setTrackChannelMode(ti, ch) }
        if args["fadeInMs"] != nil || args["fadeOutMs"] != nil {
          let fi = max(0, Self.doubleArg(args["fadeInMs"]) ?? c.tracks[ti].fadeInMs)
          let fo = max(0, Self.doubleArg(args["fadeOutMs"]) ?? c.tracks[ti].fadeOutMs)
          c.setTrackFade(ti, in: fi, out: fo)
        }
        if let rn = reduceNoise { _ = c.setTrackReduceNoise(ti, rn) }
        if let iso = isoNext { _ = c.setTrackIsolation(ti, iso) }
        if let ve = voiceEnhance { c.setTrackEnhance(ti, ve <= 0 ? nil : min(1, ve)) }
        return true
      }
      model.remix()
      return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "target": "track", "index": ti]), stepSummary: "Updated audio track \(ti)")
    }

    if let oi = overlayIdx {
      guard model.cut.clipOverlays.indices.contains(oi) else {
        return ToolOutcome(ok: false, text: "Invalid overlayIndex \(oi).", stepSummary: "Invalid overlay")
      }
      model.change("Overlay audio settings") { c in
        if let vf = vfNext { c.setClipOverlayVoiceFilter(oi, vf) }
        if clearNorm { c.setClipOverlayNormalize(oi, nil) } else if let db = normDb { c.setClipOverlayNormalize(oi, db) }
        if let ch = chNext { c.setClipOverlayChannelMode(oi, ch) }
        if let rn = reduceNoise { c.setClipOverlayReduceNoise(oi, rn) }
        if let iso = isoNext { c.setClipOverlayIsolation(oi, iso) }
        if let ve = voiceEnhance { c.setClipOverlayEnhance(oi, ve <= 0 ? nil : min(1, ve)) }
        return true
      }
      model.remix()
      return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "target": "overlay", "index": oi]), stepSummary: "Updated overlay \(oi) audio")
    }

    let pi = pieceIdx ?? model.selected ?? model.cut.index(at: model.time) ?? 0
    guard model.cut.pieces.indices.contains(pi), !model.cut.pieces[pi].isGap else {
      return ToolOutcome(ok: false, text: "Invalid pieceIndex \(pi).", stepSummary: "Invalid piece")
    }
    model.change("Clip audio settings") { c in
      if let vf = vfNext { c.setPieceVoiceFilter(pi, vf) }
      if clearNorm { c.setNormalize(pi, nil) } else if let db = normDb { c.setNormalize(pi, db) }
      if let ch = chNext { c.setPieceChannelMode(pi, ch) }
      if let rn = reduceNoise { c.setReduceNoise(pi, rn) }
      if let iso = isoNext { c.setIsolation(pi, iso) }
      if let ve = voiceEnhance { c.setPieceEnhance(pi, ve <= 0 ? nil : min(1, ve)) }
      return true
    }
    model.remix()
    return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "target": "piece", "index": pi]), stepSummary: "Updated clip \(pi) audio")
  }

  // MARK: 15. manage_keyframes

  private func toolManageKeyframes(args: [String: Any], model: TimelineEditorModel) -> ToolOutcome {
    guard let action = (args["action"] as? String)?.lowercased(),
          let kindStr = (args["ownerKind"] as? String),
          let idx = Self.intArg(args["index"]) else {
      return ToolOutcome(ok: false, text: "Provide `action`, `ownerKind`, and `index`.", stepSummary: "Missing keyframe target")
    }
    let owner: TimelineCut.KeyframeOwner
    switch kindStr {
    case "piece":
      guard model.cut.pieces.indices.contains(idx), !model.cut.pieces[idx].isGap else { return ToolOutcome(ok: false, text: "Invalid piece index \(idx).", stepSummary: "Invalid piece") }
      owner = .piece(idx)
    case "clipOverlay":
      guard model.cut.clipOverlays.indices.contains(idx) else { return ToolOutcome(ok: false, text: "Invalid clipOverlay index \(idx).", stepSummary: "Invalid overlay") }
      owner = .clipOverlay(idx)
    case "track":
      guard model.cut.tracks.indices.contains(idx) else { return ToolOutcome(ok: false, text: "Invalid track index \(idx).", stepSummary: "Invalid track") }
      owner = .track(idx)
    case "text":
      guard model.cut.texts.indices.contains(idx) else { return ToolOutcome(ok: false, text: "Invalid text index \(idx).", stepSummary: "Invalid text") }
      owner = .text(idx)
    case "sticker":
      guard model.cut.overlays.indices.contains(idx) else { return ToolOutcome(ok: false, text: "Invalid sticker index \(idx).", stepSummary: "Invalid sticker") }
      owner = .sticker(idx)
    case "effect":
      guard model.cut.creatorEffects.indices.contains(idx) else { return ToolOutcome(ok: false, text: "Invalid effect index \(idx).", stepSummary: "Invalid effect") }
      owner = .effect(idx)
    default:
      return ToolOutcome(ok: false, text: "Invalid ownerKind `\(kindStr)`.", stepSummary: "Invalid ownerKind")
    }

    func listJSON() -> [[String: Any]] {
      let list = model.cut.keyframes(owner)
      let shown = model.cut.keyframeTimes(owner)
      let timeByIdx = Dictionary(uniqueKeysWithValues: shown.map { ($0.index, $0.time) })
      return list.enumerated().map { k, kf in
        var d: [String: Any] = ["index": k, "sourceTime": Self.round3(kf.t)]
        if let tl = timeByIdx[k] { d["time"] = Self.round3(tl) }
        if let v = kf.x { d["x"] = Self.round3(v) }
        if let v = kf.y { d["y"] = Self.round3(v) }
        if let v = kf.zoom { d["zoom"] = Self.round3(v) }
        if let v = kf.rotate { d["rotate"] = Self.round3(v) }
        if let v = kf.opacity { d["opacity"] = Self.round3(v) }
        if let v = kf.volume { d["volume"] = Self.round3(v) }
        if let v = kf.filterAmount { d["filterAmount"] = Self.round3(v) }
        if let e = kf.ease { d["ease"] = e.kind }
        return d
      }
    }

    switch action {
    case "list":
      let presets = KeyframeCurves.presets.map { ["kind": $0.kind, "title": $0.title] }
      return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "keyframes": listJSON(), "easePresets": presets]), stepSummary: "Listed \(model.cut.keyframes(owner).count) keyframe(s)")

    case "add":
      let t = Self.doubleArg(args["time"]) ?? model.time
      model.pause()
      var added = false
      model.change("Add keyframe") { c in
        added = c.addKeyframe(for: owner, at: t)
        guard added else { return false }
        let shown = c.keyframeTimes(owner)
        if let hit = shown.min(by: { abs($0.time - t) < abs($1.time - t) }) {
          var list = c.keyframes(owner)
          if list.indices.contains(hit.index) {
            if let v = Self.doubleArg(args["x"]) { list[hit.index].x = v }
            if let v = Self.doubleArg(args["y"]) { list[hit.index].y = v }
            if let v = Self.doubleArg(args["zoom"]) { list[hit.index].zoom = v }
            if let v = Self.doubleArg(args["rotate"]) { list[hit.index].rotate = v }
            if let v = Self.doubleArg(args["opacity"]) { list[hit.index].opacity = v }
            if let v = Self.doubleArg(args["volume"]) { list[hit.index].volume = v }
            if let v = Self.doubleArg(args["filterAmount"]) { list[hit.index].filterAmount = v }
            if let easeKind = args["ease"] as? String {
              list[hit.index].ease = EditDocument.KeyframeEase(kind: easeKind, points: Self.doubleMatrixArg(args["easePoints"]))
            }
            c.setKeyframeList(owner, Keyframes.tidy(list))
          }
        }
        return true
      }
      guard added else {
        return ToolOutcome(ok: false, text: "Couldn't add keyframe at \(Self.fmt(t))s (ensure `time` falls inside the item's timeline range).", stepSummary: "Add keyframe failed")
      }
      model.remix()
      model.redraw()
      return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "keyframes": listJSON()]), stepSummary: "Added keyframe at \(Self.fmt(t))s")

    case "set_value":
      let list = model.cut.keyframes(owner)
      let k: Int
      if let explicit = Self.intArg(args["keyframeIndex"]), list.indices.contains(explicit) {
        k = explicit
      } else if let t = Self.doubleArg(args["time"]), let hit = model.cut.keyframeTimes(owner).min(by: { abs($0.time - t) < abs($1.time - t) }) {
        k = hit.index
      } else {
        return ToolOutcome(ok: false, text: "Provide valid `keyframeIndex` (from `list`) or `time`.", stepSummary: "Invalid keyframe index")
      }
      model.pause()
      var ok = false
      model.change("Edit keyframe") { c in
        if let chRaw = (args["channel"] as? String)?.lowercased(),
           let ch = TimelineCut.InlineKeyframeChannel(rawValue: chRaw),
           let v = Self.doubleArg(args["value"]) {
          ok = c.setInlineKeyframeValue(owner, index: k, channel: ch, value: v)
          return ok
        }
        var cur = c.keyframes(owner)
        guard cur.indices.contains(k) else { return false }
        if let v = Self.doubleArg(args["x"]) { cur[k].x = v; ok = true }
        if let v = Self.doubleArg(args["y"]) { cur[k].y = v; ok = true }
        if let v = Self.doubleArg(args["zoom"]) { cur[k].zoom = v; ok = true }
        if let v = Self.doubleArg(args["rotate"]) { cur[k].rotate = v; ok = true }
        if let v = Self.doubleArg(args["opacity"]) { cur[k].opacity = v; ok = true }
        if let v = Self.doubleArg(args["volume"]) { cur[k].volume = v; ok = true }
        if let v = Self.doubleArg(args["filterAmount"]) { cur[k].filterAmount = v; ok = true }
        if ok { c.setKeyframeList(owner, Keyframes.tidy(cur)) }
        return ok
      }
      model.remix()
      model.redraw()
      return ToolOutcome(ok: ok, text: Self.encodeJSON(["ok": ok, "keyframes": listJSON()]), stepSummary: ok ? "Updated keyframe \(k)" : "No keyframe values updated")

    case "set_ease":
      guard let k = Self.intArg(args["keyframeIndex"]), let easeKind = args["ease"] as? String else {
        return ToolOutcome(ok: false, text: "Provide `keyframeIndex` and `ease` preset name.", stepSummary: "Missing ease args")
      }
      let ease = EditDocument.KeyframeEase(kind: easeKind, points: Self.doubleMatrixArg(args["easePoints"]))
      model.pause()
      var ok = false
      model.change("Keyframe curve") { c in
        ok = c.setKeyframeStretchEase(owner, keyframeIndex: k, ease: ease)
        return ok
      }
      model.redraw()
      return ToolOutcome(ok: ok, text: Self.encodeJSON(["ok": ok, "keyframes": listJSON()]), stepSummary: ok ? "Set keyframe curve \(easeKind)" : "Couldn't set ease curve (need 2+ keyframes)")

    case "remove":
      guard let k = Self.intArg(args["keyframeIndex"]) else {
        return ToolOutcome(ok: false, text: "Provide `keyframeIndex` to remove.", stepSummary: "Missing keyframeIndex")
      }
      model.pause()
      var ok = false
      model.change("Remove keyframe") { c in
        ok = c.removeKeyframe(owner, index: k)
        return ok
      }
      model.remix()
      model.redraw()
      return ToolOutcome(ok: ok, text: Self.encodeJSON(["ok": ok, "keyframes": listJSON()]), stepSummary: ok ? "Removed keyframe \(k)" : "Keyframe not found")

    case "clear":
      model.pause()
      model.change("Clear keyframes") { c in
        c.setKeyframeList(owner, [])
        return true
      }
      model.remix()
      model.redraw()
      return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "keyframes": []]), stepSummary: "Cleared all keyframes")

    default:
      return ToolOutcome(ok: false, text: "Unknown manage_keyframes action `\(action)`.", stepSummary: "Invalid action")
    }
  }

  // MARK: 16. manage_stickers_and_text_advanced

  private func toolManageStickersAndTextAdvanced(args: [String: Any], model: TimelineEditorModel) -> ToolOutcome {
    guard let action = (args["action"] as? String)?.lowercased() else {
      return ToolOutcome(ok: false, text: "Provide `action`.", stepSummary: "Missing action")
    }
    func stickersJSON() -> [[String: Any]] {
      model.cut.overlays.enumerated().map { idx, o in
        [
          "index": idx,
          "image": o.image,
          "from": Self.round3(o.from),
          "to": Self.round3(o.to),
          "x": Self.round3(o.x),
          "y": Self.round3(o.y),
          "size": Self.round3(o.size),
          "rotate": Self.round3(o.rotate ?? 0),
          "opacity": Self.round3(o.opacity ?? 1),
          "cutout": o.cutout == true,
          "layer": o.layer ?? NSNull(),
          "isShape": o.shape != nil,
          "isDrawing": o.strokes?.isEmpty == false
        ]
      }
    }

    switch action {
    case "list_stickers":
      return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "stickers": stickersJSON()]), stepSummary: "Listed \(model.cut.overlays.count) sticker(s)")

    case "add_image_sticker":
      guard let image = (args["image"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !image.isEmpty else {
        return ToolOutcome(ok: false, text: "Provide `image` (project photo clip id or sticker image URL).", stepSummary: "Missing image")
      }
      let from = max(0, Self.doubleArg(args["from"]) ?? model.time)
      let to = Self.doubleArg(args["to"]) ?? min(model.cut.videoLength, from + 3.0)
      let length = max(TimelineCut.shortest, to - from)
      let size = min(2.0, max(0.05, Self.doubleArg(args["size"]) ?? 0.35))
      model.pause()
      var madeIdx: Int?
      model.change("Add sticker") { c in
        guard let idx = c.addOverlay(image: image, at: from, size: size, length: length) else { return false }
        let cur = c.overlays[idx]
        c.placeOverlay(
          idx,
          x: Self.doubleArg(args["x"]) ?? cur.x,
          y: Self.doubleArg(args["y"]) ?? cur.y,
          size: size,
          rotate: Self.doubleArg(args["rotate"]) ?? (cur.rotate ?? 0)
        )
        if (args["flipX"] as? Bool) == true { c.flipOverlay(idx) }
        if (args["flipY"] as? Bool) == true { c.flipOverlayVertical(idx) }
        if let op = Self.doubleArg(args["opacity"]) { c.setOverlayOpacity(idx, op) }
        if let cut = args["cutout"] as? Bool { c.setOverlayCutout(idx, cut) }
        if let ek = args["enterKind"] as? String, !ek.isEmpty, ek.lowercased() != "none" {
          c.setOverlayMotion(idx, "enter", kind: ek)
          if let dur = Self.doubleArg(args["enterDur"]) { c.setOverlayMotionLengths(idx, enter: dur) }
        }
        if let xk = args["exitKind"] as? String, !xk.isEmpty, xk.lowercased() != "none" {
          c.setOverlayMotion(idx, "exit", kind: xk)
          if let dur = Self.doubleArg(args["exitDur"]) { c.setOverlayMotionLengths(idx, exit: dur) }
        }
        if let lk = args["loopKind"] as? String, !lk.isEmpty, lk.lowercased() != "none" {
          c.setOverlayMotion(idx, "loop", kind: lk)
          if let spd = Self.doubleArg(args["loopSpeed"]) { c.setOverlayLoopCycle(idx, spd) }
        }
        if let layer = Self.intArg(args["layer"]) { c.setOverlayLayer(idx, layer) }
        madeIdx = idx
        return true
      }
      guard let madeIdx else {
        return ToolOutcome(ok: false, text: "Couldn't add sticker at \(Self.fmt(from))s.", stepSummary: "Add sticker failed")
      }
      model.redraw()
      return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "stickerIndex": madeIdx, "stickers": stickersJSON()]), stepSummary: "Added sticker")

    case "edit_sticker":
      guard let idx = Self.intArg(args["stickerIndex"]), model.cut.overlays.indices.contains(idx) else {
        return ToolOutcome(ok: false, text: "Provide valid `stickerIndex`.", stepSummary: "Invalid stickerIndex")
      }
      model.pause()
      model.change("Edit sticker") { c in
        if let f = Self.doubleArg(args["from"]) { c.trimOverlayStart(idx, to: max(0, f)) }
        if let t = Self.doubleArg(args["to"]) { c.trimOverlayEnd(idx, to: max(c.overlays[idx].from + TimelineCut.shortest, t)) }
        let cur = c.overlays[idx]
        if args["x"] != nil || args["y"] != nil || args["size"] != nil || args["rotate"] != nil {
          c.placeOverlay(
            idx,
            x: Self.doubleArg(args["x"]) ?? cur.x,
            y: Self.doubleArg(args["y"]) ?? cur.y,
            size: Self.doubleArg(args["size"]).map { min(2.0, max(0.05, $0)) } ?? cur.size,
            rotate: Self.doubleArg(args["rotate"]) ?? (cur.rotate ?? 0)
          )
        }
        if let fx = args["flipX"] as? Bool, fx != (c.overlays[idx].flipX == true) { c.flipOverlay(idx) }
        if let fy = args["flipY"] as? Bool, fy != (c.overlays[idx].flipY == true) { c.flipOverlayVertical(idx) }
        if let op = Self.doubleArg(args["opacity"]) { c.setOverlayOpacity(idx, op) }
        if let cut = args["cutout"] as? Bool { c.setOverlayCutout(idx, cut) }
        if let ek = args["enterKind"] as? String {
          c.setOverlayMotion(idx, "enter", kind: (ek.lowercased() == "none" || ek.isEmpty) ? nil : ek)
          if let dur = Self.doubleArg(args["enterDur"]) { c.setOverlayMotionLengths(idx, enter: dur) }
        } else if let dur = Self.doubleArg(args["enterDur"]) {
          c.setOverlayMotionLengths(idx, enter: dur)
        }
        if let xk = args["exitKind"] as? String {
          c.setOverlayMotion(idx, "exit", kind: (xk.lowercased() == "none" || xk.isEmpty) ? nil : xk)
          if let dur = Self.doubleArg(args["exitDur"]) { c.setOverlayMotionLengths(idx, exit: dur) }
        } else if let dur = Self.doubleArg(args["exitDur"]) {
          c.setOverlayMotionLengths(idx, exit: dur)
        }
        if let lk = args["loopKind"] as? String {
          c.setOverlayMotion(idx, "loop", kind: (lk.lowercased() == "none" || lk.isEmpty) ? nil : lk)
          if let spd = Self.doubleArg(args["loopSpeed"]) { c.setOverlayLoopCycle(idx, spd) }
        } else if let spd = Self.doubleArg(args["loopSpeed"]) {
          c.setOverlayLoopCycle(idx, spd)
        }
        if (args["clearLayer"] as? Bool) == true { c.setOverlayLayer(idx, nil) }
        else if let layer = Self.intArg(args["layer"]) { c.setOverlayLayer(idx, layer) }
        return true
      }
      model.redraw()
      return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "stickerIndex": idx]), stepSummary: "Edited sticker \(idx)")

    case "delete_sticker":
      guard let idx = Self.intArg(args["stickerIndex"]), model.cut.overlays.indices.contains(idx) else {
        return ToolOutcome(ok: false, text: "Provide valid `stickerIndex`.", stepSummary: "Invalid stickerIndex")
      }
      model.pause()
      var ok = false
      model.change("Delete sticker") { c in ok = c.deleteOverlay(idx); return ok }
      model.redraw()
      return ToolOutcome(ok: ok, text: Self.encodeJSON(["ok": ok, "remaining": model.cut.overlays.count]), stepSummary: "Deleted sticker \(idx)")

    case "set_text_advanced":
      guard let idx = Self.intArg(args["textIndex"]), model.cut.texts.indices.contains(idx) else {
        return ToolOutcome(ok: false, text: "Provide valid `textIndex`.", stepSummary: "Invalid textIndex")
      }
      model.pause()
      model.change("Text settings") { c in
        if let lasting = args["lasting"] as? Bool {
          if lasting { c.setTextLasting(idx) }
          else { c.clearTextLasting(idx) }
        }
        if let blend = (args["blend"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) {
          if blend.lowercased() == "none" || blend.isEmpty {
            c.setTextBlend(idx, nil)
          } else if let mode = EditDocument.OverlayBlend.allCases.first(where: { $0.rawValue.caseInsensitiveCompare(blend) == .orderedSame }) {
            c.setTextBlend(idx, mode)
          }
        }
        if (args["clearLayer"] as? Bool) == true { c.setTextLayer(idx, nil) }
        else if let layer = Self.intArg(args["layer"]) { c.setTextLayer(idx, layer) }
        if let cap = args["caption"] as? Bool { c.setTextCaption(idx, cap) }
        return true
      }
      model.redraw()
      return ToolOutcome(ok: true, text: Self.encodeJSON([
        "ok": true,
        "textIndex": idx,
        "lasting": model.cut.texts[idx].lasting == true,
        "blend": model.cut.texts[idx].blend ?? NSNull(),
        "layer": model.cut.texts[idx].layer ?? NSNull(),
        "caption": model.cut.texts[idx].caption == true
      ]), stepSummary: "Updated advanced text settings")

    case "split_text_script":
      guard let idx = Self.intArg(args["textIndex"]), model.cut.texts.indices.contains(idx) else {
        return ToolOutcome(ok: false, text: "Provide valid `textIndex`.", stepSummary: "Invalid textIndex")
      }
      guard let script = (args["script"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !script.isEmpty else {
        return ToolOutcome(ok: false, text: "Provide non-empty `script` text.", stepSummary: "Missing script")
      }
      model.pause()
      var range: (first: Int, last: Int)?
      model.change("Split text script") { c in
        range = c.replaceTextWithScript(idx, script: script)
        return range != nil
      }
      guard let range else {
        return ToolOutcome(ok: false, text: "Couldn't split text block with script.", stepSummary: "Split script failed")
      }
      model.redraw()
      return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "firstIndex": range.first, "lastIndex": range.last, "count": range.last - range.first + 1]), stepSummary: "Split script into \(range.last - range.first + 1) text block(s)")

    default:
      return ToolOutcome(ok: false, text: "Unknown manage_stickers_and_text_advanced action `\(action)`.", stepSummary: "Invalid action")
    }
  }
}
