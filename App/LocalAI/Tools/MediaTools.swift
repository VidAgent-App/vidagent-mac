// Edit Pilot's media tools (LocalToolGroups.swift): bringing media onto the timeline as the Mac editor's own Media panel
// and media picker do, and the blurred copy behind a cut-out.
//   list_library names what the picker's Library tab (colour cards, gradients, moving backgrounds, green-screen
// graphics, intro and end titles, transitions, all drawn on the device: TimelineLibrary.swift) holds, by the ids
// add_media takes.
//   add_media puts any of them on the main track (at the cut nearest a time, at the start or the end) or on the overlay
// lane (at a time): the project's own media by id, what's picked in the Media panel (`selected`: MacEditorState
// .pickedMedia, or the clip open in its preview), a Library piece, or a picture attached to the message. Each joins the
// video's media the way the picker's Add makes it join, and lands through the same TimelineEditorModel functions
// (addClips, addClipOverlays, addImportedAudio), so it's one undo step drawn everywhere. The person's photo library isn't
// reachable from here: its pictures would go to the AI, so a photo from it comes in through the Media panel (Import) and
// is then project media.
//   blur_behind gives a cut-out overlay (Remove BG on a V2+ clip, a talking head) a blurred room behind it: an overlay's
// own Background isn't drawn (only a main-track piece's is), so a blurred copy of the clip, made on this Mac at a
// quarter of its size (a blur shows no detail; a 3-minute 1080p clip takes about a minute and a half, where its full size
// took over eight), goes in as project media and sits just under it with the same place, timing, crop (scaled) and
// keyframes, muted.
import AVFoundation
import CoreImage
import Foundation
import UIKit
import VideoAgentCore

extension LocalTimelineBridge {
  nonisolated static let mediaToolDefinitions: [[String: Any]] = [
    tool("list_library", "List what the media picker's Library tab can add (ids for add_media): colour cards and gradients (`library.<id>`, any colour with `library.shade` plus `color`), moving backgrounds, green-screen graphics (subscribe, heart, arrow, confetti…), intro and end titles (countdown, the end, thanks…) and transitions, all drawn on this Mac at the video's shape. The project's own media is get_timeline_state.media; what the person picked in the Media panel is get_timeline_state.selectedMedia.", properties: [
      "category": ["type": "string", "enum": ["Background", "Green Screen", "Intro & End", "Transitions"], "description": "Only this category."],
      "query": ["type": "string", "description": "Words to match names (\"black\", \"gradient\", \"snow\", \"subscribe\", \"countdown\")."]
    ]),
    tool("add_media", "Put media on the timeline as the Media panel's + and the media picker's Add do (one undo step). What: `ids` (project media ids from get_timeline_state.media and Library ids `library.…` from list_library), `selected: true` (what the person picked in the Media panel, or the clip open in its preview, with any trim they set), or `attachment` (the index of a picture attached to this message; it joins the project's media). Where: `to` \"main\" (default; at the cut nearest `at` seconds, default the playhead, or `position` \"start\"/\"end\") or \"overlay\" (from `at`, default the playhead; place it after with manage_overlay). Audio goes on an audio track at `at`. `in`/`out` (source seconds) keep part of one video. Photos and colour cards last `duration` seconds (default 3).", properties: [
      "ids": ["type": "array", "items": ["type": "string"], "description": "In order: project media ids, library.<id>."],
      "selected": ["type": "boolean", "description": "Add what's picked in the Media panel (get_timeline_state.selectedMedia)."],
      "attachment": ["type": "integer", "description": "A picture attached to this message (0 = the first)."],
      "to": ["type": "string", "enum": ["main", "overlay"], "description": "main (the main track, default) or overlay (V2+ lane)."],
      "at": ["type": "number", "description": "Timeline second: main, the cut nearest it; overlay, where it starts; audio, where it starts. Default the playhead."],
      "position": ["type": "string", "enum": ["start", "end"], "description": "Main track only: at the very start or after the last clip."],
      "in": ["type": "number", "description": "One video only: source second the part starts."],
      "out": ["type": "number", "description": "One video only: source second the part ends."],
      "duration": ["type": "number", "description": "Seconds a photo or colour card lasts (default 3)."],
      "color": ["type": "string", "description": "With library.shade: the card's colour, \"#rrggbb\"."]
    ]),
    tool("blur_behind", "Blur the background behind a cut-out person: for an overlay clip with Remove BG on (a talking head on V2), a blurred copy of the same clip goes just under it, same place, size, timing, crop and keyframes, muted, so the room behind them shows soft instead of what's under the overlay. Made on this Mac, once (about 30 s a minute of footage; the copy joins the project's media): when a call answers `pending`, call it again to place it. Covers every overlay of that clip with Remove BG on unless `only` is true. `strength` 1 (light) to 4 (heaviest), default 3. Remove it with manage_overlay delete on the copies.", properties: [
      "overlayIndex": ["type": "integer", "description": "The cut-out overlay (get_timeline_state.overlays[].index); default the selected one."],
      "strength": ["type": "integer", "description": "1 light … 4 heaviest (default 3)."],
      "only": ["type": "boolean", "description": "Only this overlay, not the clip's other cut-out overlays."]
    ]),
  ]

  static let mediaToolGuideline = "Bringing media in: `add_media` puts project media, what the person picked in the Media panel (`selected: true`; get_timeline_state.selectedMedia says what), a picture they attached, a Library piece (colour cards, gradients, moving backgrounds, green-screen graphics, intro/end titles; `list_library`) on the main track or the overlay lane. \"This\", \"these\" or \"the clip I picked\" means selectedMedia when it's there. The person's photo library isn't reachable here: ask them to import from it in the Media panel. To blur the room behind a cut-out talking head, `blur_behind`."

  func runMediaTool(name: String, args: [String: Any], model: TimelineEditorModel, desktop: MacEditorState) async -> ToolOutcome? {
    switch name {
    case "list_library": return toolListLibrary(args: args, model: model)
    case "add_media": return await toolAddMedia(args: args, model: model, desktop: desktop)
    case "blur_behind": return await toolBlurBehind(args: args, model: model)
    default: return nil
    }
  }

  /// What's picked in the Media panel, for get_timeline_state: the picks, or the clip open in its preview.
  static func selectedMediaJSON(_ desktop: MacEditorState, store: ProjectStore) -> [[String: Any]] {
    let ids = !desktop.pickedMedia.isEmpty ? desktop.pickedMedia : desktop.previewingSourceClip.map { [$0.id] } ?? []
    return ids.compactMap { id in
      guard let c = store.clips.first(where: { $0.id == id }) else { return nil }
      var d: [String: Any] = ["id": id, "kind": c.kind.rawValue]
      if let t = desktop.pickedMediaTrims[id] { d["in"] = round3(t.lowerBound); d["out"] = round3(t.upperBound) }
      return d
    }
  }

  // MARK: list_library

  private func toolListLibrary(args: [String: Any], model: TimelineEditorModel) -> ToolOutcome {
    let category = (args["category"] as? String)?.lowercased()
    let words = ((args["query"] as? String) ?? "").lowercased().split(separator: " ").map(String.init)
    func hit(_ s: String) -> Bool { words.isEmpty || words.allSatisfy { s.lowercased().contains($0) } }
    var out: [String: Any] = [:]
    if category == nil || category == "background" {
      var cards: [[String: Any]] = LibraryCard.all.filter { hit($0.name) }.map { ["id": LibraryPick.id($0), "name": $0.name, "kind": "card"] }
      if words.isEmpty || hit("colour color shade any") { cards.insert(["id": LibraryPick.shadeID, "name": "Any colour (pass color)", "kind": "card"], at: 0) }
      out["cards"] = cards
    }
    var moving: [[String: Any]] = []
    for c in LibraryMotion.Category.allCases where category == nil || category == c.rawValue.lowercased() {
      moving += LibraryMotion.all(in: c).filter { hit($0.name) }.map {
        ["id": LibraryPick.id($0), "name": $0.name, "category": c.rawValue, "seconds": Self.round3($0.seconds)] as [String: Any]
      }
    }
    if !moving.isEmpty { out["moving"] = moving }
    out["shape"] = "\(model.cut.shape.width)x\(model.cut.shape.height)"
    let n = ((out["cards"] as? [Any])?.count ?? 0) + moving.count
    return ToolOutcome(ok: true, text: Self.encodeJSON(out), stepSummary: "Listed \(n) library item\(n == 1 ? "" : "s")")
  }

  // MARK: add_media

  private func toolAddMedia(args: [String: Any], model: TimelineEditorModel, desktop: MacEditorState) async -> ToolOutcome {
    model.pause()
    let store = model.store
    var ids = (args["ids"] as? [Any])?.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } ?? []
    if let one = args["id"] as? String, !one.isEmpty { ids.append(one) }
    var trims: [String: ClosedRange<Double>] = [:]
    if (args["selected"] as? Bool) == true {
      let picked = Self.selectedMediaJSON(desktop, store: store)
      guard !picked.isEmpty else {
        return ToolOutcome(ok: false, text: "Nothing is picked in the Media panel. Ask the person to ⌘-click the clips they mean there, or name them.", stepSummary: "Nothing selected")
      }
      for p in picked {
        guard let id = p["id"] as? String else { continue }
        ids.append(id)
        if let t = desktop.pickedMediaTrims[id] { trims[id] = t }
      }
    }
    var clips: [ImportedClip] = []
    var failed: [String] = []
    if let a = Self.intArg(args["attachment"]) {
      guard attachments.indices.contains(a) else {
        return ToolOutcome(ok: false, text: attachments.isEmpty ? "No picture is attached to this message." : "Attachment \(a) isn't there (0…\(attachments.count - 1)).", stepSummary: "No attachment")
      }
      if let c = store.adoptData(attachments[a], prefix: "attachment", ext: "jpg") { clips.append(c) } else { failed.append("attachment \(a)") }
    }
    guard !ids.isEmpty || !clips.isEmpty else {
      return ToolOutcome(ok: false, text: "Say what to add: `ids`, `selected: true` or `attachment`.", stepSummary: "Nothing to add")
    }
    let shade = (args["color"] as? String).flatMap { LibraryCard.RGB(hex: $0) } ?? LibraryCard.RGB(r: 0, g: 0, b: 0)
    let shape = model.cut.shape
    for raw in ids {
      let id = raw.hasPrefix("library.") ? raw
        : (LibraryCard.all.contains { $0.id == raw } || LibraryMotion.all.contains { $0.id == raw }) && store.clips.first(where: { $0.id == raw }) == nil ? LibraryPick.prefix + raw : raw
      if let c = store.clips.first(where: { $0.id == id }) { clips.append(c); continue }
      if let card = LibraryPick.card(id, shade: shade) {
        if let c = await store.libraryCard(card, width: shape.width, height: shape.height) { clips.append(c) } else { failed.append(card.name) }
      } else if let motion = LibraryPick.motion(id) {
        if let c = await store.libraryMotion(motion, width: shape.width, height: shape.height, progress: { _ in }) { clips.append(c) } else { failed.append(motion.name) }
      } else {
        failed.append(id)
      }
    }
    guard !clips.isEmpty else {
      return ToolOutcome(ok: false, text: "Couldn't find or make: \(failed.joined(separator: ", ")). Project media ids are get_timeline_state.media; Library ids are list_library's.", stepSummary: "Media not found")
    }

    // the part to keep, for one video
    let inArg = Self.doubleArg(args["in"]), outArg = Self.doubleArg(args["out"])
    func pick(_ c: ImportedClip) async -> ReplacePick? {
      if c.kind == .photo { return ReplacePick(clip: c.id, file: c.file, photo: true, start: 0, sourceLength: nil) }
      var dur = model.cut.sourceLength[c.id] ?? store.analysis(for: c.id)?.duration ?? 0
      if dur <= 0 || !dur.isFinite { dur = (try? await AVURLAsset(url: c.file).load(.duration).seconds) ?? 0 }
      guard dur > 0, dur.isFinite else { return nil }
      var part = trims[c.id]
      if part == nil, inArg != nil || outArg != nil {
        let lo = min(max(0, inArg ?? 0), dur), hi = max(lo, min(dur, outArg ?? dur))   // (in past out or the end: no range, no crash)
        part = lo...hi
      }
      if let part, part.upperBound - part.lowerBound >= TimelineCut.shortest, part.lowerBound > 0.01 || part.upperBound < dur - 0.01 {
        return ReplacePick(clip: c.id, file: c.file, photo: false, start: part.lowerBound, sourceLength: dur, end: part.upperBound)
      }
      return ReplacePick(clip: c.id, file: c.file, photo: false, start: 0, sourceLength: dur)
    }
    let to = (args["to"] as? String)?.lowercased() == "overlay" ? "overlay" : "main"
    let at = Self.doubleArg(args["at"]).map { max(0, $0) }
    let photoLength = Self.doubleArg(args["duration"]).map { min(60, max(0.5, $0)) }
    let audio = clips.filter { $0.kind == .audio }, visual = clips.filter { $0.kind != .audio }
    var picks: [ReplacePick] = []
    for c in visual {
      guard isActiveToolCallAuthorized(model: model) else { return Self.sessionRevokedOutcome("Session changed") }
      if let p = await pick(c) { picks.append(p) } else { failed.append(c.id) }
    }
    guard isActiveToolCallAuthorized(model: model) else { return Self.sessionRevokedOutcome("Session changed") }

    var landed: [[String: Any]] = []
    if !picks.isEmpty {
      // photos and cards at the asked length, as the desktop's own default image length is read
      let key = "mac.defaultImageDuration", was = UserDefaults.standard.object(forKey: key)
      if let photoLength { UserDefaults.standard.set(photoLength, forKey: key) }
      defer { if photoLength != nil { if let was { UserDefaults.standard.set(was, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) } } }
      if to == "overlay" {
        guard model.cut.duration >= TimelineCut.shortest else {
          return ToolOutcome(ok: false, text: "The main track is empty: add to the main track first.", stepSummary: "No main track")
        }
        let before = Set(model.cut.clipOverlays.map(\.tag.value))
        model.scrub(to: min(at ?? model.time, max(0, model.cut.duration - TimelineCut.shortest)))
        await model.addClipOverlays(picks)
        for (i, o) in model.cut.clipOverlays.enumerated() where !before.contains(o.tag.value) {
          landed.append(["overlayIndex": i, "clip": o.clip, "from": Self.round3(o.from), "to": Self.round3(o.to)])
        }
      } else {
        let before = model.cut.pieces.count
        let cuts = model.cut.starts + [model.cut.duration]
        let insertAt: Int?
        switch (args["position"] as? String)?.lowercased() {
        case "start": insertAt = 0
        case "end": insertAt = Int.max
        default: insertAt = at.map { t in cuts.indices.min { abs(cuts[$0] - t) < abs(cuts[$1] - t) } ?? cuts.count - 1 }
        }
        await model.addClips(picks, insertAt: insertAt, keepPlayhead: true)
        let added = model.cut.pieces.count - before
        if added > 0, let first = model.selected, model.cut.pieces.indices.contains(first) {
          for i in first..<min(model.cut.pieces.count, first + added) {
            landed.append(["clipIndex": i, "clip": model.cut.pieces[i].clip, "start": Self.round3(model.cut.starts[i]), "length": Self.round3(model.cut.pieces[i].length)])
          }
        } else if added > 0 {
          landed.append(["added": added])
        }
      }
    }
    for c in audio {
      let tracks = model.cut.tracks.count
      await model.addImportedAudio(c, range: trims[c.id], at: at ?? model.time)
      if model.cut.tracks.count > tracks { landed.append(["trackIndex": model.cut.tracks.count - 1, "clip": c.id]) } else { failed.append(c.id) }
    }
    guard !landed.isEmpty else {
      return ToolOutcome(ok: false, text: "Nothing was added\(failed.isEmpty ? "" : " (\(failed.joined(separator: ", ")))"); a locked track or a full overlay lane can stop it.", stepSummary: "Add media failed")
    }
    var out: [String: Any] = ["ok": true, "to": audio.count == clips.count ? "audio" : to, "added": landed]
    if !failed.isEmpty { out["notAdded"] = failed }
    let n = landed.count
    return ToolOutcome(ok: true, text: Self.encodeJSON(out),
                       stepSummary: "Added \(n) item\(n == 1 ? "" : "s") to the \(to == "overlay" ? "overlay lane" : audio.count == clips.count ? "audio" : "main track")")
  }

  // MARK: blur_behind

  private func toolBlurBehind(args: [String: Any], model: TimelineEditorModel) async -> ToolOutcome {
    model.pause()
    guard let idx = Self.intArg(args["overlayIndex"]) ?? model.selectedClipOverlay, model.cut.clipOverlays.indices.contains(idx) else {
      return ToolOutcome(ok: false, text: "Give the cut-out overlay's `overlayIndex` (get_timeline_state.overlays).", stepSummary: "No overlay")
    }
    let o = model.cut.clipOverlays[idx]
    guard o.background.map({ $0.off != true }) == true else {
      return ToolOutcome(ok: false, text: "Overlay \(idx) isn't cut out (Remove BG is off), so there's no background behind the person to blur: its whole picture already shows. For a blur over the whole video use apply_effect.", stepSummary: "Overlay isn't cut out")
    }
    guard let file = model.store.media[o.clip] else {
      return ToolOutcome(ok: false, text: "The overlay's clip \"\(o.clip)\" isn't in the project's media.", stepSummary: "Clip not found")
    }
    let strength = min(4, max(1, Self.intArg(args["strength"]) ?? 3))
    let blurredID = "\(o.clip) blurred \(strength)"
    var blurred = model.store.clips.first { $0.id == blurredID }
    if blurred == nil {
      // made once, in the background (a long clip takes longer than an AI's tool call waits): this call waits up to
      // `blurWait` for it, and a call while it's being made waits on the same one
      let key = model.store.name + "/" + blurredID
      let job: BlurJob
      if let running = Self.blurJobs[key] {
        job = running
      } else {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("blur-\(UUID().uuidString)", isDirectory: true)
        let dst = tmp.appendingPathComponent(blurredID + (o.photo ? ".jpg" : ".mp4"))
        let share = [0.012, 0.02, 0.03, 0.045][strength - 1], photo = o.photo
        let work = Task.detached(priority: .userInitiated) {
          try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
          if photo { try await Self.blurredPhoto(file, to: dst, share: share) } else { try await Self.blurredVideo(file, to: dst, share: share) }
        }
        job = BlurJob(started: Date(), file: dst, task: work)
        Self.blurJobs[key] = job
        Task { @MainActor in _ = await work.result; Self.blurFinished.insert(key) }   // (seen by the wait below)
      }
      // waits up to blurWait, looking every half second (awaiting the work itself would wait for all of it)
      let deadline = Date().addingTimeInterval(Self.blurWait)
      while !Self.blurFinished.contains(key), Date() < deadline { try? await Task.sleep(for: .milliseconds(500)) }
      guard Self.blurFinished.contains(key) else {
        let secs = Int(Date().timeIntervalSince(job.started))
        return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "pending": true, "secondsSoFar": secs,
          "note": "Still making the blurred copy (\(secs) s so far; about 30 s a minute of footage). Call blur_behind again with the same overlayIndex to place it; nothing has changed yet."]),
                           stepSummary: "Making the blurred copy (\(secs) s)")
      }
      Self.blurJobs[key] = nil
      Self.blurFinished.remove(key)
      defer { try? FileManager.default.removeItem(at: job.file.deletingLastPathComponent()) }
      if case .failure(let error) = await job.task.result {
        return ToolOutcome(ok: false, text: "Couldn't make the blurred copy: \(error.localizedDescription)", stepSummary: "Blur failed")
      }
      guard isActiveToolCallAuthorized(model: model) else { return Self.sessionRevokedOutcome("Session changed") }
      blurred = model.store.clips.first { $0.id == blurredID } ?? model.store.adoptNamed(job.file)
    }
    guard isActiveToolCallAuthorized(model: model) else { return Self.sessionRevokedOutcome("Session changed") }
    guard let blurred else { return ToolOutcome(ok: false, text: "Couldn't add the blurred copy to the project's media.", stepSummary: "Blur failed") }

    // every cut-out overlay of the clip (a talking head split in two), or only this one; none that has a copy already
    let only = (args["only"] as? Bool) == true
    let cut = model.cut
    let covered = Set(cut.clipOverlays.filter { $0.clip.hasPrefix(o.clip + " blurred") }.map { "\(Self.round3($0.from))-\(Self.round3($0.to))" })
    let targets = cut.clipOverlays.filter {
      (only ? $0.tag.value == o.tag.value : $0.clip == o.clip) && $0.background.map { $0.off != true } == true
        && !covered.contains("\(Self.round3($0.from))-\(Self.round3($0.to))")
    }.map(\.tag.value)
    guard !targets.isEmpty else {
      return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "note": "Already blurred behind (a blurred copy sits under it)."]), stepSummary: "Already blurred")
    }
    var made = 0, stuck = false
    model.change("AI Edit: Blur behind") { c in
      for tag in targets {
        guard let i = c.clipOverlays.firstIndex(where: { $0.tag.value == tag }), c.addClipOverlayCopyBehind(i, showing: blurred.id, scale: Self.blurScale) != nil else { stuck = true; continue }
        made += 1
      }
      return made > 0
    }
    guard made > 0 else {
      return ToolOutcome(ok: false, text: "Couldn't place the blurred copy under the overlay (the overlay lane may be full or its rows locked).", stepSummary: "Blur failed")
    }
    model.filmstrip.add(blurred.id, file: blurred.file, photo: o.photo)
    if let whole = model.clipOverlayWholes[o.clip] {
      model.clipOverlayWholes[blurred.id] = CGSize(width: (whole.width * Self.blurScale).rounded(), height: (whole.height * Self.blurScale).rounded())
    }
    if let aspect = model.clipOverlayAspects[o.clip] { model.clipOverlayAspects[blurred.id] = aspect }
    model.syncClipOverlayPlayers()
    model.redraw()
    let copies = model.cut.clipOverlays.enumerated().filter { $0.element.clip == blurred.id }.map(\.offset)
    return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "blurredMedia": blurred.id, "strength": strength, "copies": copies,
                                                         "note": stuck ? "One overlay couldn't take a copy." : "Muted copies sit just under each cut-out overlay."]),
                       stepSummary: "Blurred the background behind \(made == 1 ? "the overlay" : "\(made) overlays")")
  }

  /// A blurred copy being made: when it started, where it's written, the work.
  struct BlurJob: Sendable {
    let started: Date
    let file: URL
    let task: Task<Void, Error>
  }
  /// The copies being made, by project and copy name (one at a time each, however often blur_behind is called).
  static var blurJobs: [String: BlurJob] = [:]
  /// The copies whose work has ended (made or failed), not yet picked up.
  static var blurFinished: Set<String> = []
  /// Seconds one blur_behind call waits for its copy (under what an AI's tool call waits).
  nonisolated static let blurWait = 40.0

  /// How big the blurred copy is, per the clip's own pixels (the copy's crop is scaled by it).
  nonisolated static let blurScale = 0.25

  /// A blurred copy of a video at `blurScale` of its size, picture only.
  nonisolated static func blurredVideo(_ src: URL, to dst: URL, share: Double) async throws {
    let asset = AVURLAsset(url: src)
    guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw BlurError("the clip has no picture") }
    let duration = try await asset.load(.duration)
    let comp = AVMutableComposition()
    guard let ct = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw BlurError("no track") }
    try ct.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: track, at: .zero)
    ct.preferredTransform = try await track.load(.preferredTransform)
    let k = blurScale
    let video = try await AVMutableVideoComposition.videoComposition(with: comp) { request in
      let small = request.sourceImage.transformed(by: CGAffineTransform(scaleX: k, y: k))
      let sigma = min(small.extent.width, small.extent.height) * share
      request.finish(with: small.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: small.extent), context: nil)
    }
    video.renderSize = CGSize(width: max(2, (video.renderSize.width * k / 2).rounded() * 2), height: max(2, (video.renderSize.height * k / 2).rounded() * 2))
    guard let session = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetMediumQuality) else { throw BlurError("can't export") }
    session.videoComposition = video
    try await session.export(to: dst, as: .mp4)
  }

  nonisolated static func blurredPhoto(_ src: URL, to dst: URL, share: Double) async throws {
    try await Task.detached(priority: .userInitiated) {
      guard let whole = CIImage(contentsOf: src, options: [.applyOrientationProperty: true]) else { throw BlurError("can't read the photo") }
      let img = whole.transformed(by: CGAffineTransform(scaleX: blurScale, y: blurScale))
      let sigma = min(img.extent.width, img.extent.height) * share
      let out = img.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: img.extent)
      try CIContext().writeJPEGRepresentation(of: out, to: dst, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, options: [:])
    }.value
  }

  struct BlurError: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
  }
}
