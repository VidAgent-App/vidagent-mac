// Edit Pilot's layout tools (LocalToolGroups.swift): `zoom_in`, a punch-in or a slow push on the main track or an overlay
// over a stretch of time, and `split_screen`, two or more clips side by side, top and bottom, in a grid, or one in a
// corner over the main track (picture in picture). Each is one undo step (one ⌘Z takes the whole zoom or layout off), and
// neither saves anything new: each writes what the editor's own tools write, so the preview and the Mac's renderer
// already draw it, and the person can select, move, trim or delete every part of it on the timeline.
//
// - zoom_in is keyframes, the editor's diamond's (TimelineCutKeyframes.swift for a clip, TimelineCutOverlayKeyframes.swift
//   for an overlay), with a curve on each stretch (TimelineCutKeyframeCurves.swift). A zoom inside part of a clip sits on
//   keyframes at those moments of it, with no split, as the editor's do: one at the start holding the clip as it is, one
//   where the zoom has arrived, and (easing back out) one where it starts back and one at the end holding it as it was. A
//   stretch that runs over a cut puts keyframes on each clip it covers, at the cut too, so the zoom carries on across it.
//   The edit also has `moves` (the look's camera moves), but the timeline editor neither shows nor edits them, so a zoom
//   written there couldn't be seen, trimmed or undone on the timeline the way the person's own keyframes are.
//   Zooming toward a point keeps that point where it is on the screen while the picture grows round it (so a picture
//   that filled the frame still does); `center` slides it toward the middle as far as the picture still covers the frame.
//   "face" finds the person on this Mac: the face track the clip's analysis kept, else Vision on the footage
//   (AutoReframe.track, the editor's own Auto reframe finder). Nothing leaves the Mac.
// - split_screen is overlays on the overlay lane (V2, V3…), boxed and cropped as the editor's Collage makes them
//   (TimelineCutCollage.swift: each pick an overlay, its box the cell, its crop the middle of its picture at the cell's
//   shape, so it fills the cell). Collage puts its first pick on the main track instead, through that clip's Transform and
//   crop, but a Transform lasts the whole clip: a layout over part of one would need the clip split, which renumbers the
//   clips the AI and the person are working with. Overlays carry their own stretch, so a layout lasts exactly from..to,
//   the main track under it is left as it is (its sound plays on: the speaker's voice), and deleting the overlays (or
//   one ⌘Z) brings back what was there. A cell showing the clip that's on the main track then is the same footage in
//   step with it, muted (its sound is the main track's). Picture in picture is one such overlay in a corner, the main
//   track full frame behind it.
import AVFoundation
import CoreGraphics
import Foundation
import VideoAgentCore

/// A zoom as moments on the timeline: how much bigger the picture is at each (1 as it is), and the curve from each to the
/// next.
struct EditPilotZoomPlan: Equatable {
  struct Stop: Equatable {
    var t: Double
    var factor: Double
  }
  var stops: [Stop]
  /// The curve from each stop to the next (KeyframeCurves' kinds): stops.count − 1 of them.
  var eases: [String]
  var from: Double { stops.first?.t ?? 0 }
  var to: Double { stops.last?.t ?? 0 }
  /// Whether it eases back to the picture as it was by `to` (else it stays zoomed in after it).
  var returns: Bool
  /// How far it zooms (the stop furthest from 1).
  var amount: Double { stops.map(\.factor).max { abs($0 - 1) < abs($1 - 1) } ?? 1 }

  /// The stretch `t` is in (clamped to the first and last).
  func segment(at t: Double) -> Int {
    guard stops.count >= 2 else { return 0 }
    return stops.indices.dropLast().last { stops[$0].t <= t + 1e-9 } ?? 0
  }
  /// How much bigger the picture is at `t`, along the curves.
  func factor(at t: Double) -> Double {
    guard let first = stops.first, let last = stops.last else { return 1 }
    if t <= first.t { return first.factor }
    if t >= last.t { return last.factor }
    let k = segment(at: t), a = stops[k], b = stops[k + 1]
    guard b.t > a.t else { return b.factor }
    let p = KeyframeCurves.shape(eases.indices.contains(k) ? eases[k] : "linear", (t - a.t) / (b.t - a.t))
    return a.factor + (b.factor - a.factor) * p
  }
  /// The curve of the stretch `t` is in.
  func ease(at t: Double) -> String { eases.indices.contains(segment(at: t)) ? eases[segment(at: t)] : "linear" }
}

/// What a split-screen cell shows: a clip's footage from `start` (a source second) at `speed`, its upright pixels, and
/// where in its picture to keep (upright pixels, nil for the middle).
struct EditPilotLayoutSource: Equatable {
  var clip: String
  var photo: Bool
  /// All of a video's footage (seconds); unused for a photo.
  var length: Double
  var start: Double = 0
  var speed: Double = 1
  var upright: CGSize
  var focus: CGPoint?
  /// Fit the whole picture inside the cell (bars round it) instead of filling it.
  var fit = false
  var mute = false
}

struct EditPilotLayoutError: Error {
  let message: String
  init(_ message: String) { self.message = message }
}

extension LocalTimelineBridge {
  nonisolated static let layoutToolDefinitions: [[String: Any]] = [
    tool("zoom_in", "Punch in or slowly push in (or out) on the main track (default) or a V2/V3 overlay over a stretch of time, with the editor's own keyframes (no split; one ⌘Z undoes it). Use it for \"zoom in on my face when I say the punchline\" (style punch, focus face, from/to the punchline's words from get_transcript), \"slow push-in over the first 3 seconds\" (style push, from 0, to 3), \"smooth zoom on the product\" (style smooth, focus x/y from a look at the frame). A stretch over a cut zooms each clip it covers. Existing keyframes inside the stretch are replaced. Check it with render_preview.", properties: [
      "from": ["type": "number", "description": "Timeline seconds where the zoom starts (defaults to the start of clipIndex's clip, else the playhead)."],
      "to": ["type": "number", "description": "Timeline seconds where it ends: back to normal there (punch/smooth), or fully zoomed there (push). Defaults: from + duration, else the end of clipIndex's clip, else from + rampIn + hold + rampOut."],
      "duration": ["type": "number", "description": "Seconds, used when `to` isn't given."],
      "clipIndex": ["type": "integer", "description": "Main-track clip (0-based): its whole length when from/to aren't given."],
      "overlayIndex": ["type": "integer", "description": "Zoom a V2/V3 overlay (its box grows) instead of the main track."],
      "amount": ["type": "number", "description": "How much bigger: 1.3 = 30% punch-in (default 1.3 for punch/smooth, 1.15 for push); below 1 zooms out (0.2..5)."],
      "style": ["type": "string", "description": "punch (cut in instantly, hold, cut back: default), smooth (eased zoom in, hold, ease back out) or push (one slow continuous push over the whole stretch, staying in after)."],
      "focus": ["type": "string", "description": "What to zoom toward: \"center\" (default) or \"face\" (the person's face, found on this Mac; video clips on the main track). For another point give x and y instead (look at the frame first)."],
      "x": ["type": "number", "description": "Point to zoom toward, 0..1 across the frame from the left."],
      "y": ["type": "number", "description": "Point to zoom toward, 0..1 down the frame from the top."],
      "center": ["type": "boolean", "description": "Also slide the focus toward the middle of the frame as it zooms (as far as the picture still covers the frame). Default false: the focus stays where it is on screen."],
      "rampIn": ["type": "number", "description": "Seconds to zoom in (punch: one frame; smooth: 0.4; push: the whole stretch)."],
      "rampOut": ["type": "number", "description": "Seconds to zoom back out at the end (punch: one frame; smooth: 0.4)."],
      "hold": ["type": "number", "description": "Seconds to hold zoomed in, used to work out `to` when neither to nor duration is given (default 1.5)."],
      "returnToNormal": ["type": "boolean", "description": "Ease back to normal by `to` (default true for punch/smooth, false for push, which stays zoomed in after)."],
      "ease": ["type": "string", "description": "Curve of the zoom: linear, easeIn, easeOut, ease (smooth in-out), quadEase, cubicEase… (default: linear for punch/push, ease for smooth)."]
    ]),
    tool("split_screen", "Lay clips out on one screen for a stretch of time: side by side, top and bottom, a grid (2×2 and other collages of 2–7), or picture in picture (one clip in a corner over the main track). Each cell is a V2/V3 overlay boxed and cropped as the editor's Collage makes them (the main track underneath is left as it is and keeps playing its sound); one ⌘Z undoes the whole layout. Cells take main-track clip indices, project clip IDs (get_timeline_state.media), \"main\" (whatever is on the main track at `from`, in step with it), or objects. Check it with render_preview.", properties: [
      "layout": ["type": "string", "description": "side_by_side (columns), top_bottom (rows), grid (2×2 for 4 clips; a collage for 2–7) or pip."],
      "clips": ["type": "array", "description": "One per cell, in reading order (left to right, top to bottom; for pip the one in the corner).", "items": [
        "type": "object",
        "properties": [
          "clipIndex": ["type": "integer", "description": "A main-track clip (0-based). The one playing at `from` stays in step with the main track."],
          "clip": ["type": "string", "description": "A project clip ID (get_timeline_state.media), or \"main\": whatever is on the main track at `from`, in step with it."],
          "start": ["type": "number", "description": "Source second of its footage to start from (default: in step for the clip playing at `from`, else its own start)."],
          "focus": ["type": "string", "description": "\"face\": keep the person's face in the cell (found on this Mac); default the middle of its picture."],
          "focusX": ["type": "number", "description": "Or the point of its picture to keep in the cell, 0..1 across."],
          "focusY": ["type": "number", "description": "0..1 down."],
          "fit": ["type": "boolean", "description": "true: its whole picture fitted inside the cell (bars round it) instead of filling it."]
        ] as [String: Any]
      ] as [String: Any]],
      "from": ["type": "number", "description": "Timeline seconds the layout starts (default the playhead)."],
      "to": ["type": "number", "description": "Timeline seconds it ends (default from + duration, else the end of the main-track clip at `from`)."],
      "duration": ["type": "number", "description": "Seconds, used when `to` isn't given."],
      "variant": ["type": "integer", "description": "grid only: which collage for that many clips (0 default; e.g. 3 clips: 0 three rows, 1 three columns, 2 one over two, 3 one beside two)."],
      "corner": ["type": "string", "description": "pip: top-left, top-right (default), bottom-left or bottom-right."],
      "size": ["type": "number", "description": "pip: its width as a share of the frame's (default 0.35)."],
      "margin": ["type": "number", "description": "pip: gap to the frame's edges as a share of its width (default 0.04)."],
      "aspect": ["type": "number", "description": "pip: its box's width over height, cropped from the middle of its picture (default the clip's own shape; 1 for a square)."],
      "audio": ["type": "string", "description": "main (default: only the main track is heard; the cells are muted) or all (each cell's own sound too; a cell showing the main track's own clip stays muted)."]
    ], required: ["layout", "clips"])
  ]

  static let layoutToolGuideline = """
  Zooms and layouts: for a punch-in, a slow push or a zoom toward someone's face use `zoom_in` (keyframes on the clip, no split; focus "face" finds the person on this Mac); for side by side, top and bottom, a 2×2 grid or picture in picture use `split_screen` (overlays boxed like the editor's Collage). Don't build these by hand from set_clip_transform or manage_overlay + crop_item steps.
  """

  func runLayoutTool(name: String, args: [String: Any], model: TimelineEditorModel, desktop: MacEditorState) async -> ToolOutcome? {
    switch name {
    case "zoom_in": return await toolZoomIn(args: args, model: model)
    case "split_screen": return await toolSplitScreen(args: args, model: model)
    default: return nil
    }
  }

  // MARK: zoom_in

  private func toolZoomIn(args: [String: Any], model: TimelineEditorModel) async -> ToolOutcome {
    model.pause()
    let cut = model.cut
    let style = ((args["style"] as? String) ?? "punch").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let overlay = Self.intArg(args["overlayIndex"])
    if let overlay, !cut.clipOverlays.indices.contains(overlay) {
      return ToolOutcome(ok: false, text: "No overlay \(overlay): overlayIndex is 0…\(cut.clipOverlays.count - 1) (get_timeline_state.overlays).", stepSummary: "Zoom failed (no such overlay)")
    }
    let clipIndex = Self.intArg(args["clipIndex"])
    if let clipIndex, !cut.pieces.indices.contains(clipIndex) || cut.pieces[clipIndex].isGap {
      return ToolOutcome(ok: false, text: "No clip \(clipIndex) on the main track: clipIndex is 0…\(cut.pieces.count - 1).", stepSummary: "Zoom failed (no such clip)")
    }
    // the stretch: given, else the clip's (or overlay's) own, else from the ramps and hold
    let starts = cut.starts
    var from = Self.doubleArg(args["from"])
    var to = Self.doubleArg(args["to"])
    if from == nil {
      if let overlay { from = cut.clipOverlays[overlay].from } else if let clipIndex { from = starts[clipIndex] } else { from = model.time }
    }
    if to == nil, let d = Self.doubleArg(args["duration"]) { to = from! + d }
    if to == nil, args["hold"] == nil {
      if let overlay { to = cut.clipOverlays[overlay].to } else if let clipIndex { to = starts[clipIndex] + cut.pieces[clipIndex].length }
    }
    if to == nil {
      let hold = max(0, Self.doubleArg(args["hold"]) ?? 1.5)
      let frame = Self.zoomFrame
      switch style {
      case "smooth": to = from! + (Self.doubleArg(args["rampIn"]) ?? 0.4) + hold + (Self.doubleArg(args["rampOut"]) ?? 0.4)
      case "push": to = from! + (Self.doubleArg(args["rampIn"]) ?? 3) + hold
      default: to = from! + max(frame, Self.doubleArg(args["rampIn"]) ?? frame) + hold + max(frame, Self.doubleArg(args["rampOut"]) ?? frame)
      }
    }
    guard let from, let to else { return ToolOutcome(ok: false, text: "Give `from` and `to` (timeline seconds).", stepSummary: "Zoom failed") }
    let end = overlay.map { cut.clipOverlays[$0].to } ?? cut.duration
    guard from >= -0.001, from < end - Self.zoomFrame else {
      return ToolOutcome(ok: false, text: "`from` (\(Self.fmt(from))s) must be inside the \(overlay == nil ? "main track" : "overlay") (it ends at \(Self.fmt(end))s).", stepSummary: "Zoom failed (outside the video)")
    }
    let plan: EditPilotZoomPlan
    do {
      plan = try Self.makeZoomPlan(
        from: max(0, from), to: min(to, end), amount: Self.doubleArg(args["amount"]) ?? (style == "push" ? 1.15 : 1.3), style: style,
        rampIn: Self.doubleArg(args["rampIn"]), rampOut: Self.doubleArg(args["rampOut"]),
        returns: args["returnToNormal"] as? Bool, ease: args["ease"] as? String)
    } catch {
      let message = (error as? EditPilotLayoutError)?.message ?? "\(error)"
      return ToolOutcome(ok: false, text: message, stepSummary: "Zoom failed")
    }

    // what to zoom toward
    let W = Double(cut.shape.width), H = Double(cut.shape.height)
    var share: CGPoint?
    var wantsFace = false
    if let f = args["focus"] as? String {
      switch f.lowercased() {
      case "face", "person", "speaker": wantsFace = true
      case "center", "centre", "middle", "": share = CGPoint(x: 0.5, y: 0.5)
      default: return ToolOutcome(ok: false, text: "focus is \"center\", \"face\" or {\"x\":…,\"y\":…} (shares of the frame).", stepSummary: "Zoom failed (focus)")
      }
    } else if let f = args["focus"] as? [String: Any] {
      share = CGPoint(x: Self.doubleArg(f["x"]) ?? 0.5, y: Self.doubleArg(f["y"]) ?? 0.5)
    } else if args["x"] != nil || args["y"] != nil {
      share = CGPoint(x: Self.doubleArg(args["x"]) ?? 0.5, y: Self.doubleArg(args["y"]) ?? 0.5)
    }
    if let s = share, !(0...1).contains(s.x) || !(0...1).contains(s.y) {
      return ToolOutcome(ok: false, text: "Focus x and y are shares of the frame, 0…1 from the top left.", stepSummary: "Zoom failed (focus)")
    }
    let recenter = (args["center"] as? Bool) == true
    var notes: [String] = []

    // an overlay: its box grows about the focus (its own middle by default)
    if let overlay {
      guard !model.isRowLocked(.overlay, row: model.clampedRow(.overlay, index: overlay)) else {
        return ToolOutcome(ok: false, text: "That overlay's track is locked.", stepSummary: "Overlay track locked")
      }
      if wantsFace { notes.append("focus \"face\" is for the main track; the overlay zooms about its own middle") }
      var result: EditPilotZoomResult?
      var failure: String?
      model.change("AI Edit: Zoom", remake: false) { c in
        do { result = try Self.applyOverlayZoom(plan, overlay: overlay, to: &c, focus: wantsFace ? nil : share); return true } catch {
          failure = (error as? EditPilotLayoutError)?.message ?? "\(error)"; return false
        }
      }
      guard let result else { return ToolOutcome(ok: false, text: failure ?? "The zoom changed nothing.", stepSummary: "Zoom failed") }
      model.selectOnly(clipOverlay: overlay)
      model.redraw()
      return zoomOutcome(plan, result, target: "overlay", style: style, focus: share.map { ["x": Self.round3($0.x), "y": Self.round3($0.y)] as Any } ?? "its middle", notes: notes)
    }

    guard !model.isRowLocked(.main, row: 0) else {
      return ToolOutcome(ok: false, text: "The main track is locked.", stepSummary: "Main track locked")
    }
    // the focus on screen for each clip the zoom covers (edit pixels): the face found in its footage there, or the share
    var points: [Int: CGPoint] = [:]
    var faceFound: [Int: Bool] = [:]
    for i in cut.pieces.indices where !cut.pieces[i].isGap {
      let lo = max(plan.from, starts[i]), hi = min(plan.to, starts[i] + cut.pieces[i].length)
      guard hi - lo > 1e-3 else { continue }
      var p = CGPoint(x: (share?.x ?? 0.5) * W, y: (share?.y ?? 0.5) * H)
      if wantsFace {
        let piece = cut.pieces[i]
        let s0 = cut.keyframeTime(i, at: lo), s1 = cut.keyframeTime(i, at: hi)
        if let upright = await model.uprightPixels(piece.clip, photo: piece.photo),
           let face = await Self.facePoint(clip: piece.clip, photo: piece.photo, from: min(s0, s1), to: max(s0, s1), upright: upright, model: model) {
          p = Self.screenPoint(ofUpright: face, piece: piece, atSource: cut.keyframeTime(i, at: (lo + hi) / 2), upright: upright, cut: cut)
          faceFound[i] = true
        } else {
          faceFound[i] = false
        }
      }
      points[i] = p
    }
    guard !points.isEmpty else {
      return ToolOutcome(ok: false, text: "No clip on the main track between \(Self.fmt(plan.from))s and \(Self.fmt(plan.to))s.", stepSummary: "Zoom failed (nothing there)")
    }
    if wantsFace {
      let missed = faceFound.filter { !$0.value }.keys.sorted()
      if !missed.isEmpty { notes.append("no face found in clip\(missed.count == 1 ? "" : "s") \(missed.map(String.init).joined(separator: ", ")): zoomed toward the middle there") }
    }
    guard isActiveToolCallAuthorized(model: model) else { return Self.sessionRevokedOutcome("Session changed") }
    guard model.cut == cut else { return ToolOutcome(ok: false, text: "The timeline changed while looking for the face; try again.", stepSummary: "Zoom skipped") }
    var result: EditPilotZoomResult?
    var failure: String?
    model.change("AI Edit: Zoom", remake: false) { c in
      do {
        result = try Self.applyZoom(plan, to: &c, focus: { points[$0] ?? CGPoint(x: W / 2, y: H / 2) }, recenter: recenter)
        return true
      } catch {
        failure = (error as? EditPilotLayoutError)?.message ?? "\(error)"; return false
      }
    }
    guard let result else { return ToolOutcome(ok: false, text: failure ?? "The zoom changed nothing.", stepSummary: "Zoom failed") }
    if let first = result.pieces.first { model.selectOnly(piece: first) }
    model.redraw()
    let focusJSON: Any = wantsFace
      ? ["face": result.pieces.map { i -> [String: Any] in
          let p = points[i] ?? .zero
          return ["clipIndex": i, "found": faceFound[i] == true, "x": Self.round3(p.x / W), "y": Self.round3(p.y / H)]
        }]
      : ["x": Self.round3(Double(share?.x ?? 0.5)), "y": Self.round3(Double(share?.y ?? 0.5))]
    return zoomOutcome(plan, result, target: "piece", style: style, focus: focusJSON, notes: notes)
  }

  private func zoomOutcome(_ plan: EditPilotZoomPlan, _ r: EditPilotZoomResult, target: String, style: String, focus: Any, notes: [String]) -> ToolOutcome {
    var json: [String: Any] = [
      "ok": true, "target": target, "style": style, "amount": Self.round3(plan.amount),
      "from": Self.round3(plan.from), "to": Self.round3(plan.to), "returnsToNormal": plan.returns,
      "focus": focus, "keyframes": r.keyframes
    ]
    json[target == "overlay" ? "overlayIndex" : "clipIndices"] = target == "overlay" ? (r.pieces.first ?? 0) as Any : r.pieces as Any
    if r.replaced > 0 { json["replacedKeyframes"] = r.replaced }
    if !notes.isEmpty { json["notes"] = notes }
    let pct = Int(((plan.amount - 1) * 100).rounded())
    let what = style == "push" ? "Pushed \(pct >= 0 ? "in" : "out")" : "Zoomed \(pct >= 0 ? "in" : "out")"
    let on = target == "overlay" ? "overlay \(r.pieces.first.map { $0 + 1 } ?? 1)" : (r.pieces.count == 1 ? "clip \(r.pieces[0] + 1)" : "\(r.pieces.count) clips")
    return ToolOutcome(ok: true, text: Self.encodeJSON(json),
                       stepSummary: "\(what) \(abs(pct))% on \(on), \(Self.fmt(plan.from))–\(Self.fmt(plan.to))s")
  }

  // MARK: split_screen

  private func toolSplitScreen(args: [String: Any], model: TimelineEditorModel) async -> ToolOutcome {
    model.pause()
    let cut = model.cut
    let layout = ((args["layout"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      .replacingOccurrences(of: "-", with: "_").replacingOccurrences(of: " ", with: "_")
    guard let rawClips = args["clips"] as? [Any], !rawClips.isEmpty else {
      return ToolOutcome(ok: false, text: "Give `clips`: one per cell (main-track clip indices, project clip IDs, \"main\", or objects).", stepSummary: "Split screen failed (no clips)")
    }
    let from = max(0, Self.doubleArg(args["from"]) ?? model.time)
    var to = Self.doubleArg(args["to"]) ?? Self.doubleArg(args["duration"]).map { from + $0 }
    let starts = cut.starts
    let under = cut.index(at: from).flatMap { cut.pieces[$0].isGap ? nil : $0 }
    if to == nil, let under { to = starts[under] + cut.pieces[under].length }
    guard let to, to - from >= TimelineCut.shortest else {
      return ToolOutcome(ok: false, text: "Give `to` or `duration` (the layout must last at least \(TimelineCut.shortest)s).", stepSummary: "Split screen failed (no time range)")
    }
    let audioAll = (args["audio"] as? String)?.lowercased() == "all"

    // the cells
    let W = Double(cut.shape.width), H = Double(cut.shape.height)
    let isPip = ["pip", "picture_in_picture", "pictureinpicture", "corner"].contains(layout)
    if isPip && rawClips.count != 1 {
      return ToolOutcome(ok: false, text: "pip takes one clip (the one in the corner); the main track stays full frame behind it.", stepSummary: "Split screen failed (pip takes one clip)")
    }

    // what each cell shows
    var sources: [EditPilotLayoutSource] = []
    var described: [[String: Any]] = []
    for (n, raw) in rawClips.enumerated() {
      var spec: [String: Any] = [:]
      if let o = raw as? [String: Any] { spec = o } else if let i = Self.intArg(raw), !(raw is String) { spec["clipIndex"] = i } else if let s = raw as? String {
        if s.lowercased() == "main" { spec["main"] = true } else if let i = Int(s), model.store.media[s] == nil { spec["clipIndex"] = i } else { spec["clip"] = s }
      }
      if (spec["clip"] as? String)?.lowercased() == "main" { spec["clip"] = nil; spec["main"] = true }
      var src: EditPilotLayoutSource
      var info: [String: Any] = ["cell": n]
      if (spec["main"] as? Bool) == true || Self.intArg(spec["clipIndex"]) != nil {
        let k: Int
        if let i = Self.intArg(spec["clipIndex"]) { k = i } else if let under { k = under } else {
          return ToolOutcome(ok: false, text: "Cell \(n): there's no clip on the main track at \(Self.fmt(from))s for \"main\".", stepSummary: "Split screen failed (no main clip)")
        }
        guard cut.pieces.indices.contains(k), !cut.pieces[k].isGap else {
          return ToolOutcome(ok: false, text: "Cell \(n): no clip \(k) on the main track (0…\(cut.pieces.count - 1)).", stepSummary: "Split screen failed (no such clip)")
        }
        let p = cut.pieces[k]
        guard let upright = await model.uprightPixels(p.clip, photo: p.photo) else {
          return ToolOutcome(ok: false, text: "Cell \(n): couldn't read clip \(k)'s picture size.", stepSummary: "Split screen failed")
        }
        // the clip playing under the layout: the same footage in step with it, muted (its sound is the main track's)
        let playing = k == under
        let length = p.photo ? 0 : (cut.sourceLength[p.clip] ?? p.b)
        src = EditPilotLayoutSource(clip: p.clip, photo: p.photo, length: max(length, p.b),
                                    start: Self.doubleArg(spec["start"]) ?? (playing ? cut.keyframeTime(k, at: from) : p.a),
                                    speed: p.curve == nil ? p.speed : 1, upright: upright, mute: playing || !audioAll)
        info["clipIndex"] = k
        if p.curve != nil { info["note"] = "clip \(k)'s speed curve isn't copied: it plays at normal speed here" }
        if p.reversed { info["note"] = "clip \(k) is reversed on the main track: it plays forwards here" }
      } else if let id = (spec["clip"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty {
        guard let file = model.store.media[id], let item = model.store.clips.first(where: { $0.id == id }) else {
          return ToolOutcome(ok: false, text: "Cell \(n): no clip \"\(id)\" in this project (get_timeline_state.media).", stepSummary: "Split screen failed (clip not found)")
        }
        guard item.kind != .audio else {
          return ToolOutcome(ok: false, text: "Cell \(n): \"\(id)\" is audio only.", stepSummary: "Split screen failed (audio clip)")
        }
        let photo = item.kind == .photo
        var length = 0.0
        if !photo {
          length = model.store.analysis(for: id)?.duration ?? 0
          if length <= 0 { length = (try? await AVURLAsset(url: file).load(.duration).seconds) ?? 0 }
          guard length >= TimelineCut.shortest else {
            return ToolOutcome(ok: false, text: "Cell \(n): couldn't read how long \"\(id)\" is.", stepSummary: "Split screen failed")
          }
        }
        guard let upright = await model.uprightPixels(id, photo: photo) else {
          return ToolOutcome(ok: false, text: "Cell \(n): couldn't read \"\(id)\"'s picture size.", stepSummary: "Split screen failed")
        }
        src = EditPilotLayoutSource(clip: id, photo: photo, length: length, start: Self.doubleArg(spec["start"]) ?? 0,
                                    upright: upright, mute: !audioAll)
        info["clip"] = id
      } else {
        return ToolOutcome(ok: false, text: "Cell \(n): give a main-track clip index, a project clip ID, \"main\", or {\"clipIndex\"|\"clip\", …}.", stepSummary: "Split screen failed (bad cell)")
      }
      src.fit = (spec["fit"] as? Bool) == true
      if let f = spec["focus"] as? String, ["face", "person", "speaker"].contains(f.lowercased()) {
        let s0 = src.start, s1 = src.start + (to - from) * src.speed
        if let face = await Self.facePoint(clip: src.clip, photo: src.photo, from: s0, to: s1, upright: src.upright, model: model) {
          src.focus = face
          info["face"] = true
        } else {
          info["face"] = false
        }
      } else {
        let f = spec["focus"] as? [String: Any]
        let fx = Self.doubleArg(spec["focusX"] ?? f?["x"]), fy = Self.doubleArg(spec["focusY"] ?? f?["y"])
        if fx != nil || fy != nil {
          src.focus = CGPoint(x: min(1, max(0, fx ?? 0.5)) * src.upright.width, y: min(1, max(0, fy ?? 0.5)) * src.upright.height)
        }
      }
      info["muted"] = src.mute
      sources.append(src)
      described.append(info)
    }

    let cells: [CGRect]
    do {
      if isPip {
        let aspect = Self.doubleArg(args["aspect"]) ?? Double(sources[0].upright.width / max(1, sources[0].upright.height))
        cells = [try Self.pipCell(corner: (args["corner"] as? String) ?? "top-right", size: Self.doubleArg(args["size"]) ?? 0.35,
                                  margin: Self.doubleArg(args["margin"]) ?? 0.04, aspect: aspect, frame: CGSize(width: W, height: H))]
      } else {
        cells = try Self.layoutCells(layout, count: sources.count, variant: Self.intArg(args["variant"]) ?? 0)
      }
    } catch {
      return ToolOutcome(ok: false, text: (error as? EditPilotLayoutError)?.message ?? "\(error)", stepSummary: "Split screen failed")
    }
    guard isActiveToolCallAuthorized(model: model) else { return Self.sessionRevokedOutcome("Session changed") }
    guard model.cut == cut else { return ToolOutcome(ok: false, text: "The timeline changed while reading the clips; try again.", stepSummary: "Split screen skipped") }

    var made: [Int] = []
    var failure: String?
    var lockedRow: Int?
    model.change("AI Edit: \(isPip ? "Picture in picture" : "Split screen")") { c in
      let before = c
      do {
        made = try Self.addLayout(sources, cells: cells, from: from, to: to, to: &c)
      } catch {
        failure = (error as? EditPilotLayoutError)?.message ?? "\(error)"
        c = before
        return false
      }
      let rows = c.clipOverlayRows
      if let locked = made.map({ rows.indices.contains($0) ? rows[$0] : 0 }).first(where: { model.isRowLocked(.overlay, row: $0) }) {
        lockedRow = locked + 2
        c = before
        made = []
        return false
      }
      return true
    }
    if let lockedRow { return ToolOutcome(ok: false, text: "Overlay track V\(lockedRow) is locked.", stepSummary: "Overlay track locked") }
    guard !made.isEmpty else { return ToolOutcome(ok: false, text: failure ?? "The layout changed nothing.", stepSummary: "Split screen failed") }
    for s in sources {
      if let file = model.store.media[s.clip] { model.filmstrip.add(s.clip, file: file, photo: s.photo) }
      model.clipOverlayWholes[s.clip] = s.upright
      model.clipOverlayAspects[s.clip] = Double(s.upright.width / max(1, s.upright.height))
    }
    model.selectOnly(clipOverlay: made[0])
    model.syncClipOverlayPlayers()
    let rows = model.cut.clipOverlayRows
    for (k, j) in made.enumerated() where model.cut.clipOverlays.indices.contains(j) && described.indices.contains(k) {
      let o = model.cut.clipOverlays[j]
      described[k]["overlayIndex"] = j
      described[k]["track"] = "V\((rows.indices.contains(j) ? rows[j] : 0) + 2)"
      described[k]["box"] = ["x": Self.round3(cells[k].minX), "y": Self.round3(cells[k].minY), "width": Self.round3(cells[k].width), "height": Self.round3(cells[k].height)]
      if let crop = o.crop { described[k]["crop"] = ["x": crop.x, "y": crop.y, "w": crop.w, "h": crop.h] }
    }
    let name = isPip ? "pip" : layout
    let json: [String: Any] = ["ok": true, "layout": name, "from": Self.round3(from), "to": Self.round3(to), "cells": described]
    let label = isPip ? "Picture in picture" : (["side_by_side", "left_right", "columns"].contains(layout) ? "Side by side" : ["top_bottom", "rows", "stacked"].contains(layout) ? "Top and bottom" : "Grid of \(made.count)")
    return ToolOutcome(ok: true, text: Self.encodeJSON(json), stepSummary: "\(label), \(Self.fmt(from))–\(Self.fmt(to))s")
  }

  // MARK: finding the face (on this Mac)

  /// The person's face middle in clip `clip`'s upright pixels over source seconds `from`…`to`: from the face track its
  /// analysis kept, else found with Vision on the footage (the editor's Auto reframe finder). The middle of where they
  /// are through it (the median), nil when no one's found or it's a photo with no analysis.
  private static func facePoint(clip: String, photo: Bool, from s0: Double, to s1: Double, upright: CGSize, model: TimelineEditorModel) async -> CGPoint? {
    if let track = model.store.analysis(for: clip)?.faces, track.frameWidth > 0, track.frameHeight > 0 {
      let kx = Double(upright.width) / Double(track.frameWidth), ky = Double(upright.height) / Double(track.frameHeight)
      let near = track.samples.filter { photo || ($0.t >= s0 - 0.25 && $0.t <= s1 + 0.25) }
      let points = near.compactMap { s -> CGPoint? in
        guard let x = s.x, let y = s.y, let w = s.w, let h = s.h else { return nil }
        return CGPoint(x: (x + w / 2) * kx, y: (y + h / 2) * ky)
      }
      if let m = median(points) { return m }
    }
    guard !photo, let file = model.store.media[clip] else { return nil }
    guard let faces = try? await AutoReframe.track(AVURLAsset(url: file), from: max(0, s0 - 0.1), to: max(s0 + 0.3, s1), step: 0.25) else { return nil }
    let kx = faces.frame.width > 0 ? upright.width / faces.frame.width : 1, ky = faces.frame.height > 0 ? upright.height / faces.frame.height : 1
    return median(AutoReframe.subject(faces).compactMap(\.at).map { CGPoint(x: $0.x * kx, y: $0.y * ky) })
  }

  nonisolated static func median(_ points: [CGPoint]) -> CGPoint? {
    guard !points.isEmpty else { return nil }
    let xs = points.map(\.x).sorted(), ys = points.map(\.y).sorted()
    return CGPoint(x: xs[xs.count / 2], y: ys[ys.count / 2])
  }

  /// Where a point of piece `piece`'s upright picture (`upright` pixels) is on the screen at source second `s`, in the
  /// edit's pixels: through the part of the picture it shows (its Auto reframe, crop or the centred crop), its crop's turn
  /// and its Transform there, as the render places it (Framing).
  nonisolated static func screenPoint(ofUpright p: CGPoint, piece: TimelineCut.Piece, atSource s: Double, upright: CGSize, cut: TimelineCut) -> CGPoint {
    let out = CGSize(width: Double(cut.shape.width), height: Double(cut.shape.height))
    let box = piece.shownBox(atSource: s, upright: upright, aspect: Double(out.width / max(1, out.height)))
    let framed = p.applying(Framing.transform(box, tilt: piece.tilt, out))
    let placed = framed.applying(Framing.placement(piece.transform(atSource: s), shown: Framing.shown(box, out), output: out, scale: 1))
    return CGPoint(x: min(max(0, placed.x), out.width), y: min(max(0, placed.y), out.height))
  }

  // MARK: the zoom's keyframes (pure: tested in EditPilotLayoutToolsTests)

  nonisolated static func lfmt(_ x: Double) -> String { String(format: "%.2f", x) }
  nonisolated static func lround3(_ x: Double) -> Double { (x * 1000).rounded() / 1000 }

  /// One frame at 30 fps: a punch's cut in, and the closest two of a zoom's keyframes come.
  nonisolated static let zoomFrame = 1.0 / 30

  /// A zoom over timeline seconds `from`…`to` by `amount` (1.3: 30 % bigger). punch: in over one frame (or `rampIn`),
  /// held, back over one frame (or `rampOut`) by `to`; smooth: the same eased over 0.4 s each way (a third of the stretch
  /// at most); push: one slow zoom over the whole stretch, staying in after it (`returns` true eases back by `to`).
  /// Ramps longer than the stretch are shrunk to fit it, in proportion.
  nonisolated static func makeZoomPlan(from: Double, to: Double, amount: Double, style: String, rampIn: Double?, rampOut: Double?,
                                       returns: Bool?, ease: String?) throws -> EditPilotZoomPlan {
    guard from.isFinite, to.isFinite, to - from >= 2 * zoomFrame - 1e-9 else {
      throw EditPilotLayoutError("The zoom needs `to` at least two frames after `from` (got \(lfmt(from))s to \(lfmt(to))s).")
    }
    guard amount.isFinite, (0.2...5).contains(amount) else { throw EditPilotLayoutError("amount is how much bigger, 0.2…5 (1.3: a 30% punch-in).") }
    guard abs(amount - 1) >= 0.005 else { throw EditPilotLayoutError("amount 1 is no zoom: 1.3 punches in 30%, 0.8 zooms out.") }
    let span = to - from
    let back: Bool, rin: Double, rout: Double, kind: String
    let given = ease.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : resolveEaseKind($0) }
    switch style {
    case "punch", "cut", "snap":
      back = returns ?? true; rin = rampIn ?? 0; rout = rampOut ?? 0; kind = given ?? "linear"
    case "smooth", "ease":
      back = returns ?? true
      let d = min(0.4, span / 3)
      rin = rampIn ?? d; rout = rampOut ?? d; kind = given ?? "ease"
    case "push", "slow", "kenburns", "ken_burns":
      back = returns ?? false
      rout = back ? (rampOut ?? min(0.4, span / 3)) : 0
      rin = rampIn ?? (span - rout); kind = given ?? "linear"
    default:
      throw EditPilotLayoutError("Unknown style \"\(style)\": punch, smooth or push.")
    }
    var i = max(zoomFrame, rin.isFinite ? rin : 0), o = back ? max(zoomFrame, rout.isFinite ? rout : 0) : 0
    if i + o > span + 1e-9 { let k = span / (i + o); i *= k; o *= k }
    func ms(_ t: Double) -> Double { (t * 1000).rounded() / 1000 }
    var stops = [EditPilotZoomPlan.Stop(t: ms(from), factor: 1), .init(t: ms(from + i), factor: amount)]
    var eases = [kind]
    if back {
      let holdEnd = ms(to - o)
      if holdEnd > stops[1].t + 0.002 { stops.append(.init(t: holdEnd, factor: amount)); eases.append("linear") }
      stops.append(.init(t: ms(to), factor: 1)); eases.append(kind)
    }
    return EditPilotZoomPlan(stops: stops, eases: eases, returns: back)
  }

  /// A piece's Transform `base` zoomed `f` times about `focus` (the edit's pixels on the screen, where that point is with
  /// `base`): the focus stays where it is while the picture grows round it, so a picture that covered the frame still does.
  /// `recenter` (0…1): that share of the way to bringing the focus to the frame's middle, no further than the picture
  /// still covers the frame. Flip, quarter turns and rotation are kept.
  nonisolated static func zoomed(_ base: EditDocument.PieceTransform, factor f: Double, focus: CGPoint, recenter: Double, frame: CGSize) -> EditDocument.PieceTransform {
    var t = base
    let z0 = base.zoom ?? 1
    let z = min(5, max(0.1, z0 * f)), a = z / z0
    let cx = Double(frame.width) / 2, cy = Double(frame.height) / 2
    let x0 = base.x ?? 0, y0 = base.y ?? 0
    // (Framing.placement: the picture is sized about the frame's middle, then moved; a point at P moves to
    // c + a·(P − c − t₀) + t, so it stays at P with t = (P − c)(1 − a) + a·t₀)
    var x = (Double(focus.x) - cx) * (1 - a) + a * x0
    var y = (Double(focus.y) - cy) * (1 - a) + a * y0
    if recenter > 0 {
      let room = max(0, z - 1)
      let xc = min(room * cx, max(-room * cx, -a * (Double(focus.x) - cx - x0)))
      let yc = min(room * cy, max(-room * cy, -a * (Double(focus.y) - cy - y0)))
      let w = min(1, recenter)
      x += (xc - x) * w; y += (yc - y) * w
    }
    t.zoom = (z * 1000).rounded() / 1000
    t.x = (max(-4000, min(4000, x)) * 10).rounded() / 10
    t.y = (max(-4000, min(4000, y)) * 10).rounded() / 10
    return t
  }

  /// The main track zoomed along `plan`: on every clip it covers, keyframes at the plan's moments inside the clip and at
  /// its edges where the stretch runs over a cut, each holding the clip's own place there zoomed by the plan's factor about
  /// `focus(i)` (the edit's pixels on the screen), and each stretch between them on the plan's curve. Keyframes the clip
  /// already had inside the stretch are taken off (the zoom replaces their motion; the place at the stretch's ends is
  /// kept). Throws, with nothing to undo, when no clip is there or one has as many keyframes as it can hold.
  nonisolated static func applyZoom(_ plan: EditPilotZoomPlan, to c: inout TimelineCut, focus: (Int) -> CGPoint, recenter: Bool) throws -> EditPilotZoomResult {
    let original = c
    let frame = CGSize(width: Double(c.shape.width), height: Double(c.shape.height))
    let starts = original.starts
    var result = EditPilotZoomResult()
    for i in original.pieces.indices where !original.pieces[i].isGap {
      let ps = starts[i], pe = ps + original.pieces[i].length
      let lo = max(plan.from, ps), hi = min(plan.to, pe)
      guard hi - lo > 1e-3 else { continue }
      let times = momentsOn(plan, lo: lo, hi: hi)
      let bases = times.map { original.transform(i, at: $0) ?? EditDocument.PieceTransform() }
      // (keyframes it had inside the stretch: their motion is the zoom's now)
      let inner = c.keyframeTimes(i).map(\.time).filter { $0 > lo + TimelineCut.onKeyframe && $0 < hi - TimelineCut.onKeyframe }
      for t in inner.sorted(by: >) { if c.removeKeyframe(i, at: t) { result.replaced += 1 } }
      for t in times { _ = c.addKeyframe(i, at: t) }
      guard times.allSatisfy({ c.keyframe(i, at: $0) != nil }) else {
        throw EditPilotLayoutError("Clip \(i) already has as many keyframes as it can hold (\(Keyframes.most)).")
      }
      let p = focus(i), peak = plan.amount
      for (k, t) in times.enumerated() {
        let f = plan.factor(at: t)
        let share = abs(peak - 1) < 1e-9 ? 0 : min(1, max(0, (f - 1) / (peak - 1)))
        let target = zoomed(bases[k], factor: f, focus: p, recenter: recenter ? share : 0, frame: frame)
        _ = c.setTransform(i, at: t, nearestTurn: false) { tr in
          tr.x = target.x; tr.y = target.y; tr.zoom = target.zoom; tr.rotate = target.rotate
        }
        result.keyframes.append(["clipIndex": i, "t": lround3(t), "zoom": lround3(target.zoom ?? 1), "x": target.x ?? 0, "y": target.y ?? 0])
      }
      for k in times.indices.dropLast() {
        let m = (times[k] + times[k + 1]) / 2
        _ = c.setKeyframeCurve(.piece(i), EditDocument.KeyframeEase(kind: plan.ease(at: m)), at: m)
        result.keyframes[result.keyframes.count - times.count + k]["ease"] = plan.ease(at: m)
      }
      result.pieces.append(i)
    }
    guard !result.pieces.isEmpty else {
      throw EditPilotLayoutError("No clip on the main track between \(lfmt(plan.from))s and \(lfmt(plan.to))s.")
    }
    return result
  }

  /// Overlay `j` zoomed along `plan`: its box grows by the plan's factor about `focus` (shares of the frame; nil: its own
  /// middle), on keyframes at the plan's moments inside its stretch, as applyZoom does for a clip.
  nonisolated static func applyOverlayZoom(_ plan: EditPilotZoomPlan, overlay j: Int, to c: inout TimelineCut, focus: CGPoint?) throws -> EditPilotZoomResult {
    guard c.clipOverlays.indices.contains(j) else { throw EditPilotLayoutError("No overlay \(j).") }
    let original = c
    let o = original.clipOverlays[j]
    let lo = max(plan.from, o.from), hi = min(plan.to, o.to)
    guard hi - lo > 1e-3 else {
      throw EditPilotLayoutError("Overlay \(j) runs \(lfmt(o.from))–\(lfmt(o.to))s, outside the zoom's \(lfmt(plan.from))–\(lfmt(plan.to))s.")
    }
    var result = EditPilotZoomResult()
    let times = momentsOn(plan, lo: lo, hi: hi)
    let places = times.map { original.clipOverlayPlace(j, at: $0) }
    let inner = c.clipOverlayKeyframeTimes(j).map(\.time).filter { $0 > lo + TimelineCut.onKeyframe && $0 < hi - TimelineCut.onKeyframe }
    for t in inner.sorted(by: >) { if c.removeClipOverlayKeyframe(j, at: t) { result.replaced += 1 } }
    for t in times { _ = c.addClipOverlayKeyframe(j, at: t) }
    guard times.allSatisfy({ c.clipOverlayKeyframe(j, at: $0) != nil }) else {
      throw EditPilotLayoutError("Overlay \(j) already has as many keyframes as it can hold (\(Keyframes.most)).")
    }
    for (k, t) in times.enumerated() {
      guard let place = places[k] else { continue }
      let f = plan.factor(at: t)
      let px = focus.map { Double($0.x) } ?? place.x, py = focus.map { Double($0.y) } ?? place.y
      let x = px + (place.x - px) * f, y = py + (place.y - py) * f
      let size = min(TimelineCut.largestZoom, max(0.05, place.size * f))
      _ = c.placeClipOverlay(j, x: x, y: y, size: size, rotate: place.rotate, at: t)
      result.keyframes.append(["overlayIndex": j, "t": lround3(t), "size": lround3(size), "x": lround3(x), "y": lround3(y)])
    }
    for k in times.indices.dropLast() {
      let m = (times[k] + times[k + 1]) / 2
      _ = c.setKeyframeCurve(.clipOverlay(j), EditDocument.KeyframeEase(kind: plan.ease(at: m)), at: m)
      if result.keyframes.indices.contains(k) { result.keyframes[k]["ease"] = plan.ease(at: m) }
    }
    result.pieces = [j]
    return result
  }

  /// The moments a zoom puts keyframes at on something showing `lo`…`hi`: its stops inside, and the two ends (a stop
  /// closer to an end than a keyframe can sit beside another is left to that end's keyframe, which holds the zoom there).
  nonisolated static func momentsOn(_ plan: EditPilotZoomPlan, lo: Double, hi: Double) -> [Double] {
    let apart = 1.2 * TimelineCut.onKeyframe
    let inside = plan.stops.map(\.t).filter { $0 > lo + apart && $0 < hi - apart }
    return [lo] + inside + [hi]
  }

  // MARK: the layout's overlays (pure: tested in EditPilotLayoutToolsTests)

  /// The cells of a layout for `count` clips, shares of the frame from its top left, in reading order: Collage's own
  /// (CollageLayout) — columns side by side, rows top and bottom, or a grid (2×2 for four; `variant` picks among
  /// Collage's layouts for that many).
  nonisolated static func layoutCells(_ layout: String, count: Int, variant: Int) throws -> [CGRect] {
    switch layout {
    case "side_by_side", "left_right", "columns", "split_vertical", "vertical_split":
      guard (2...4).contains(count) else { throw EditPilotLayoutError("side_by_side takes 2–4 clips (got \(count)).") }
      return CollageLayout.columns(Array(repeating: 1, count: count)).cells
    case "top_bottom", "rows", "stacked", "split_horizontal", "horizontal_split", "over_under":
      guard (2...4).contains(count) else { throw EditPilotLayoutError("top_bottom takes 2–4 clips (got \(count)).") }
      return CollageLayout.rows(Array(repeating: 1, count: count)).cells
    case "grid", "2x2", "grid_2x2", "collage", "quad":
      let options = CollageLayout.layouts(for: count)
      guard !options.isEmpty else { throw EditPilotLayoutError("A grid takes 2–\(TimelineCut.collageMost) clips (got \(count)).") }
      guard options.indices.contains(variant) else { throw EditPilotLayoutError("variant is 0…\(options.count - 1) for \(count) clips.") }
      return options[variant].cells
    default:
      throw EditPilotLayoutError("Unknown layout \"\(layout)\": side_by_side, top_bottom, grid or pip.")
    }
  }

  /// Picture in picture's box (shares of the frame): `size` of the frame's width wide, `aspect` wide for its height, in
  /// `corner`, `margin` of the frame's width from its edges (the same pixels top and bottom).
  nonisolated static func pipCell(corner: String, size: Double, margin: Double, aspect: Double, frame: CGSize) throws -> CGRect {
    guard size.isFinite, (0.1...0.9).contains(size) else { throw EditPilotLayoutError("pip size is a share of the frame's width, 0.1…0.9.") }
    guard aspect.isFinite, (0.2...5).contains(aspect) else { throw EditPilotLayoutError("pip aspect is its width over its height, 0.2…5.") }
    let m = min(0.2, max(0, margin.isFinite ? margin : 0.04))
    let W = Double(frame.width), H = Double(frame.height)
    let w = size, h = size * W / aspect / H
    guard h + 2 * m * W / H <= 1 + 1e-9 else { throw EditPilotLayoutError("That pip box is taller than the frame: make it smaller.") }
    let mx = m, my = m * W / H
    let c = corner.lowercased().replacingOccurrences(of: "_", with: "-").replacingOccurrences(of: " ", with: "-")
    let left: Bool, top: Bool
    switch c {
    case "top-left", "topleft", "tl": left = true; top = true
    case "top-right", "topright", "tr": left = false; top = true
    case "bottom-left", "bottomleft", "bl": left = true; top = false
    case "bottom-right", "bottomright", "br": left = false; top = false
    default: throw EditPilotLayoutError("Unknown corner \"\(corner)\": top-left, top-right, bottom-left or bottom-right.")
    }
    return CGRect(x: left ? mx : 1 - mx - w, y: top ? my : 1 - my - h, width: w, height: h)
  }

  /// The part of a picture (`upright` pixels) that fills a cell of the frame: Collage's crop (the cell's shape, as big as
  /// the picture takes), round `focus` (upright pixels) where given, kept inside the picture; else the middle.
  nonisolated static func cellCrop(_ upright: CGSize, cell: CGRect, in cut: TimelineCut, focus: CGPoint?) -> CGRect {
    var r = cut.collageCrop(upright, cell: cell)
    if let f = focus {
      r.origin.x = min(max(0, f.x - r.width / 2), max(0, upright.width - r.width))
      r.origin.y = min(max(0, f.y - r.height / 2), max(0, upright.height - r.height))
    }
    return CGRect(x: r.minX.rounded(), y: r.minY.rounded(), width: r.width.rounded(), height: r.height.rounded())
  }

  /// The layout: each source an overlay from `from` to `to` (timeline seconds), boxed in its cell and cropped to fill it
  /// (or fitted inside it, whole), as Collage boxes its picks; muted where asked. The overlays' indices, in the cells'
  /// order. Throws, nothing kept, when one can't be added (more would show at once than can) or a clip's footage runs out
  /// before the cell's start.
  nonisolated static func addLayout(_ sources: [EditPilotLayoutSource], cells: [CGRect], from: Double, to: Double, to c: inout TimelineCut) throws -> [Int] {
    guard sources.count == cells.count, !sources.isEmpty else { throw EditPilotLayoutError("One clip per cell (\(cells.count) cells, \(sources.count) clips).") }
    guard to - from >= TimelineCut.shortest - 1e-9 else { throw EditPilotLayoutError("The layout must last at least \(TimelineCut.shortest)s.") }
    let before = c
    let W = Double(c.shape.width), H = Double(c.shape.height)
    let length = to - from
    var tags: [Int] = []
    func index(_ tag: Int) -> Int? { c.clipOverlays.firstIndex { $0.tag.value == tag } }
    for (n, (s, cell)) in zip(sources, cells).enumerated() {
      let aspect = Double(s.upright.width / max(1, s.upright.height))
      let added: Int?
      if s.photo {
        added = c.addClipOverlay(s.clip, length: length, photo: true, aspect: aspect, at: from)
      } else {
        let speed = min(10, max(0.1, s.speed))
        let a = (max(0, s.start) * 1000).rounded() / 1000
        let b = min(s.length, a + length * speed)
        guard b - a >= TimelineCut.shortest * speed - 1e-6 else {
          c = before
          throw EditPilotLayoutError("Cell \(n): \"\(s.clip)\"'s footage ends at \(lfmt(s.length))s, before \(lfmt(a))s where its cell would start.")
        }
        added = c.addClipOverlay(s.clip, length: s.length, photo: false, aspect: aspect, at: from, part: a...b)
        if let added, abs(speed - 1) > 0.001 { _ = c.setClipOverlaySpeed(added, speed) }
      }
      guard let added else {
        c = before
        throw EditPilotLayoutError("Cell \(n) would put more overlays on screen at once than can show (at most \(TimelineCut.clipOverlaysAtOnce), \(TimelineCut.clipOverlayVideosAtOnce) of them videos).")
      }
      let tag = c.clipOverlays[added].tag.value
      guard let i = index(tag) else { c = before; throw EditPilotLayoutError("Cell \(n) couldn't be placed.") }
      if s.fit {
        let w = min(Double(cell.width), Double(cell.height) * H * aspect / W)
        c.placeClipOverlay(i, x: Double(cell.midX), y: Double(cell.midY), size: w, rotate: 0)
      } else {
        c.setClipOverlayCrop(i, cellCrop(s.upright, cell: cell, in: c, focus: s.focus), whole: s.upright)
        c.placeClipOverlay(i, x: Double(cell.midX), y: Double(cell.midY), size: Double(cell.width), rotate: 0)
      }
      if s.mute && !s.photo { c.setClipOverlayVolume(i, 0) }
      tags.append(tag)
    }
    let found = tags.compactMap(index)
    guard found.count == tags.count else { c = before; throw EditPilotLayoutError("The layout's overlays couldn't be placed.") }
    return found
  }
}

/// What a zoom put on the timeline: the clips (or the overlay) it's on, each keyframe (for the AI's reply), and how many
/// keyframes it took the place of.
struct EditPilotZoomResult {
  var pieces: [Int] = []
  var keyframes: [[String: Any]] = []
  var replaced = 0
}
