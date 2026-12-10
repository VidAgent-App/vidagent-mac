// TimelineProbe: opens an edit the way the timeline editor and the exporter do, with no media, and reports what the
// timeline holds. `va-timeline` (Sources/va-timeline) runs it from the command line, so many edits can be thrown at the
// app's real model in a child process, where a trap is a result rather than a crash.
//
// What it does, in the order the app does it:
//   1. Reads the JSON as the editor does (JSONSerialization → [String: Any]) and as the renderer does (EditDocument);
//   2. Makes the cut, TimelineCut(edit:photos:sourceLength:), and everything the editor reads off it on opening: each
//      lane's rows, the pieces' starts, the lengths, each text's look, the captions' lines, the transitions' preview;
//   3. Plans the export's chunks (ChunkedRender.ranges), which turns the edit's times into frame numbers;
//   4. Writes the cut back (apply(to:)), checks that what it wrote is JSON (the editor's save serialises it, and a
//      number that isn't finite raises there), and opens what it wrote again;
//   5. with `ops`, makes that many of the edits a person could make (on every lane), seeded so a run repeats, writing
//      the cut back and opening it again after each.
import CoreGraphics
import Foundation

public enum TimelineProbe {
  /// A small seeded generator (SplitMix64), so a run can be repeated from its seed.
  struct Dice {
    var state: UInt64
    mutating func next() -> UInt64 {
      state &+= 0x9E37_79B9_7F4A_7C15
      var z = state
      z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
      z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
      return z ^ (z >> 31)
    }
    /// 0 ..< 1
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    /// 0 ..< n (0 when n is 0 or less)
    mutating func below(_ n: Int) -> Int { n <= 0 ? 0 : Int(next() % UInt64(n)) }
    mutating func between(_ a: Double, _ b: Double) -> Double { a + (b - a) * unit() }
  }

  private static func ms(_ v: Double) -> Double { v.isFinite ? (v * 1000).rounded() / 1000 : (v.isNaN ? -1 : (v < 0 ? -2 : -3)) }
  private static func now() -> Double { Date().timeIntervalSinceReferenceDate }

  /// The timeline as the editor shows it: each lane's blocks with their times and rows. Times in seconds, to the
  /// millisecond (a time that isn't finite is written as -1, -2 or -3: never in a healthy edit).
  public static func view(_ cut: TimelineCut) -> [String: Any] {
    let starts = cut.starts
    let overlayRows = cut.clipOverlayRows, textRows = cut.textRows, stickerRows = cut.overlayRows
    let effectRows = cut.effectRows, filterRows = cut.filterRows, graphicRows = cut.graphicRows, trackRows = cut.trackRows
    func row(_ rows: [Int], _ i: Int) -> Int { rows.indices.contains(i) ? rows[i] : -1 }
    var v: [String: Any] = [
      "duration": ms(cut.duration), "videoLength": ms(cut.videoLength), "fps": cut.fps,
      "shape": ["width": cut.shape.width, "height": cut.shape.height],
    ]
    v["pieces"] = cut.pieces.enumerated().map { i, p -> [String: Any] in
      var d: [String: Any] = ["clip": p.clip, "in": ms(p.a), "out": ms(p.b), "start": ms(starts.indices.contains(i) ? starts[i] : -1),
                              "length": ms(p.length), "speed": ms(p.speed), "photo": p.photo]
      if let t = p.transition { d["transition"] = t.auto ? ["kind": t.kind, "dur": ms(t.dur), "auto": true] : ["kind": t.kind, "dur": ms(t.dur)] }
      if let e = p.ownEffect { d["ownEffect"] = e.kind }       // (an effect picked on the clip: it isn't a block of the effects lane)
      return d
    }
    v["clipOverlays"] = cut.clipOverlays.enumerated().map { i, o -> [String: Any] in
      var d: [String: Any] = ["clip": o.clip, "in": ms(o.a), "out": ms(o.b), "from": ms(o.from), "to": ms(o.to), "row": row(overlayRows, i), "photo": o.photo]
      if let e = o.ownEffect { d["ownEffect"] = e.kind }
      return d
    }
    v["texts"] = cut.texts.enumerated().map { i, t -> [String: Any] in
      ["from": ms(t.from), "to": ms(t.to), "row": row(textRows, i), "lines": t.lines]
    }
    v["stickers"] = cut.overlays.enumerated().map { i, o -> [String: Any] in
      ["from": ms(o.from), "to": ms(o.to), "row": row(stickerRows, i)]
    }
    v["effects"] = cut.creatorEffects.enumerated().map { i, e -> [String: Any] in
      ["id": e.id, "kind": e.kind, "from": ms(e.from), "to": ms(e.to), "row": row(effectRows, i)]
    }
    v["filters"] = cut.filterBlocks.enumerated().map { i, b -> [String: Any] in
      ["id": b.id, "from": ms(b.from), "to": ms(b.to), "row": row(filterRows, i)]
    }
    v["graphics"] = cut.graphicClips.enumerated().map { i, g -> [String: Any] in
      ["id": g.id, "from": ms(g.from), "to": ms(g.to), "row": row(graphicRows, i)]
    }
    v["tracks"] = cut.tracks.enumerated().map { i, t -> [String: Any] in
      ["clip": t.clip, "from": ms(t.from), "to": ms(t.to), "row": row(trackRows, i)]
    }
    return v
  }

  /// Everything about one edit. `ops`: how many of a person's edits to make after opening it; `seed`: which ones.
  /// `keep`: also return the edit as the editor would save it after those edits (`saved`, JSON text), for a seed of the
  /// fuzzer's that is the editor's own writing.
  public static func run(edit data: Data, photos: Set<String> = [], sourceLength: [String: Double] = [:], ops: Int = 0, seed: UInt64 = 1, keep: Bool = false) -> [String: Any] {
    var out: [String: Any] = [:]
    guard let edit = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
      out["json"] = false
      return out
    }
    out["json"] = true

    // the renderer's reading (the editor's preview and Save need it too: App/ProjectStore.swift editDocument)
    var doc: EditDocument?
    do {
      doc = try EditDocument.decode(data)
      out["decodes"] = true
    } catch {
      out["decodes"] = false
      out["decodeError"] = String(String(describing: error).prefix(400))
    }

    // the editor's reading
    var began = now()
    var cut = TimelineCut(edit: edit, photos: photos, sourceLength: sourceLength)
    let opened = (now() - began) * 1000
    began = now()
    out["timeline"] = view(cut)
    let laidOut = (now() - began) * 1000

    // what else the editor reads off it as it opens
    began = now()
    let motion = edit["motion"] as? [String: Any]
    let captionLines = ((motion?["items"] as? [[String: Any]]) ?? []).compactMap(TimelineCaption.init).count
    _ = cut.graphicsMotion(motion, from: cut).count
    _ = cut.captionMotion(motion, from: cut)
    _ = cut.drawnEffects.count
    _ = cut.hasGaps
    for i in cut.pieces.indices { _ = cut.transitionLength(i) }
    for i in cut.texts.indices { _ = cut.textBlock(i) }
    if let doc { _ = cut.previewTransitions(doc) }
    out["captionLines"] = captionLines

    // the export's plan: the edit's times as frame numbers
    if let doc {
      out["docDuration"] = ms(doc.duration)
      _ = doc.pieceStarts
      out["chunks"] = ChunkedRender.ranges(doc).count
      // what the renderer has on each lane (some it reads all or nothing: one item it can't decode and the lane is
      // empty in the saved video, while the timeline, which reads item by item, still shows the rest)
      var drawn: [String: Any] = [:]
      drawn["pieces"] = doc.pieces.count
      drawn["clipOverlays"] = doc.clipOverlays.filter(\.valid).count
      drawn["texts"] = doc.texts.count
      drawn["stickers"] = doc.overlays.count
      drawn["effects"] = doc.creatorEffects.count
      drawn["filters"] = doc.filterBlocks.filter(\.valid).count
      drawn["graphics"] = doc.graphicClips.filter(\.valid).count
      // (a graphic clip drawn as one of the motion runtime's blocks keeps its block: counted are
      // the clips that have nothing to lose there, none or one it read, so one whose block it couldn't read shows as a
      // loss and a clip without one doesn't)
      let rawClips = (edit["graphicClips"] as? [Any]) ?? []
      drawn["graphicBlocks"] = doc.graphicClips.indices.filter { i in
        let raw = rawClips.indices.contains(i) ? (rawClips[i] as? [String: Any])?["block"] : nil
        return raw == nil || raw is NSNull || doc.graphicClips[i].block != nil
      }.count
      drawn["tracks"] = doc.audio.tracks.count
      drawn["sounds"] = doc.audio.sounds.count
      drawn["transitions"] = doc.transitions.count
      drawn["broll"] = doc.broll.count
      drawn["freezes"] = doc.freezes.count
      drawn["frames"] = doc.frames.count
      drawn["moves"] = doc.moves.count
      drawn["legacyEffects"] = doc.effects.count
      drawn["cutouts"] = doc.cutouts.count
      drawn["clips"] = doc.clips.count
      drawn["clipBackgrounds"] = doc.clipBackgrounds.count
      // the edit's own settings (not blocks): how much of each the reader kept. The ones it reads leniently (a cover, the
      // mark colours, the captions' animations, a loudness target) are left out when they can't be read, which costs
      // nothing else, so it shows only as fewer values here
      func values(_ v: Any) -> Int {
        if let d = v as? [String: Any] { return d.values.reduce(0) { $0 + values($1) } }
        if let a = v as? [Any] { return a.reduce(0) { $0 + values($1) } }
        return v is NSNull ? 0 : 1
      }
      func kept<T: Encodable>(_ part: T?) -> Int {
        guard let part, let data = try? JSONEncoder().encode(part), let any = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return 0 }
        return values(any)
      }
      drawn["grade"] = kept(doc.grade)
      drawn["coverKept"] = kept(doc.cover)
      drawn["markColors"] = kept(doc.markColors)
      drawn["captionsKept"] = kept(doc.captions)
      drawn["audioSettings"] = (doc.audio.muteClips == true ? 1 : 0) + doc.audio.voiceEnhance.count + doc.audio.removeVoice.count + kept(doc.audio.loudness)
      drawn["settings"] = [doc.style, doc.background].compactMap { $0 }.count + (doc.length != nil ? 1 : 0) + (doc.motionBlur != nil ? 1 : 0)
      drawn["captions"] = doc.captions != nil
      drawn["cover"] = doc.cover != nil
      drawn["motion"] = doc.motion?.itemCount ?? -1
      out["drawn"] = drawn
    }
    let read = (now() - began) * 1000

    // written back, as Save does, and opened again
    began = now()
    out["roundTrip"] = roundTrip(cut, edit: edit, photos: photos, sourceLength: sourceLength)
    let wrote = (now() - began) * 1000
    out["ms"] = ["open": ms(opened / 1000) * 1000, "rows": ms(laidOut / 1000) * 1000, "read": ms(read / 1000) * 1000, "write": ms(wrote / 1000) * 1000]

    if ops > 0 {
      out["ops"] = exercise(&cut, edit: edit, photos: photos, sourceLength: sourceLength, count: ops, seed: seed)
    }
    if keep {
      let applied = cut.apply(to: edit)
      if JSONSerialization.isValidJSONObject(applied), let d = try? JSONSerialization.data(withJSONObject: applied, options: [.sortedKeys]) { out["saved"] = String(decoding: d, as: UTF8.self) }
    }
    return out
  }

  /// The cut written into its edit, checked to be JSON, serialised, and opened again.
  private static func roundTrip(_ cut: TimelineCut, edit: [String: Any], photos: Set<String>, sourceLength: [String: Double]) -> [String: Any] {
    let applied = cut.apply(to: edit)
    // (JSONSerialization.data raises an Objective-C exception on a number that isn't finite, which Swift can't catch:
    // the editor's save would go down there)
    guard JSONSerialization.isValidJSONObject(applied), let data = try? JSONSerialization.data(withJSONObject: applied) else {
      return ["json": false]
    }
    let again = TimelineCut(edit: applied, photos: photos, sourceLength: sourceLength)
    var r: [String: Any] = ["json": true, "same": again == cut]
    r["decodes"] = (try? EditDocument.decode(data)) != nil
    return r
  }

  /// `count` edits a person could make, on every lane, each followed by writing the cut back and opening it again.
  private static func exercise(_ cut: inout TimelineCut, edit: [String: Any], photos: Set<String>, sourceLength: [String: Double],
                               count: Int, seed: UInt64) -> [String: Any] {
    var dice = Dice(state: seed)
    var ran: [String: Int] = [:], badJSON: [String] = [], undecodable: [String] = []
    let frame = CGSize(width: max(1, cut.shape.width), height: max(1, cut.shape.height))
    let clips = Array(Set(cut.pieces.map(\.clip) + cut.clipOverlays.map(\.clip))).sorted()
    let grade = try? JSONDecoder().decode(EditDocument.Grade.self, from: Data(#"{"contrast":1.1,"saturation":1.2}"#.utf8))
    // a moment on (or just off) the video; now and then exactly on an edge
    func moment(_ c: TimelineCut, _ d: inout Dice) -> Double {
      let end = max(c.videoLength, 0.5)
      switch d.below(10) {
      case 0: return 0
      case 1: return end
      case 2: return d.between(-1, 0)
      case 3: return d.between(end, end + 3)
      default: return d.between(0, end)
      }
    }
    for _ in 0..<max(0, count) {
      let t = moment(cut, &dice)
      let p = dice.below(cut.pieces.count), o = dice.below(cut.clipOverlays.count), x = dice.below(cut.texts.count)
      let s = dice.below(cut.overlays.count), e = dice.below(cut.creatorEffects.count), f = dice.below(cut.filterBlocks.count)
      let g = dice.below(cut.graphicClips.count), a = dice.below(cut.tracks.count)
      let clip = clips.isEmpty ? "wide" : clips[dice.below(clips.count)]
      let isPhoto = photos.contains(clip), length = sourceLength[clip] ?? 4
      let name: String
      switch dice.below(62) {
      case 0: name = "split"; _ = cut.split(at: t)
      case 1: name = "delete"; _ = cut.delete(p)
      case 2: name = "duplicate"; _ = cut.duplicate(p)
      case 3: name = "move"; _ = cut.move(p, to: dice.below(cut.pieces.count + 1))
      case 4: name = "trimStart"; if cut.pieces.indices.contains(p) { cut.trimStart(p, to: cut.pieces[p].a + dice.between(-1, 1.5)) }
      case 5: name = "trimEnd"; if cut.pieces.indices.contains(p) { cut.trimEnd(p, to: cut.pieces[p].b + dice.between(-1.5, 1)) }
      case 6: name = "setSpeed"; cut.setSpeed(p, [0.1, 0.5, 1, 2, 8, 100][dice.below(6)])
      case 7: name = "reverse"; _ = cut.reverse(p)
      case 8: name = "setTransition"; cut.setTransition(p, dice.below(3) == 0 ? nil : .init(kind: ["fade", "whip", "glitch"][dice.below(3)], dur: dice.between(0.1, 2)))
      case 9: name = "setTransitionEverywhere"; cut.setTransitionEverywhere(.init(kind: "fade", dur: 0.4))
      case 10: name = "rippleDeleteRange"; _ = cut.rippleDeleteRange(from: t, to: t + dice.between(-0.5, 3))
      case 11: name = "closeAllGaps"; _ = cut.closeAllGaps()
      case 12: name = "deleteSide"; _ = cut.deleteSide(p, at: t, before: dice.below(2) == 0)
      case 13: name = "insert"; _ = cut.insert(clip, at: dice.below(cut.pieces.count + 1), length: isPhoto ? 3 : length, photo: isPhoto, frame: frame)
      case 14: name = "setVolume"; cut.setVolume(p, dice.between(0, 2))
      case 15: name = "setOpacity"; cut.setOpacity(p, dice.between(0, 1))
      case 16: name = "movePieceToOverlay"; _ = cut.movePieceToOverlay(p, upright: frame)
      case 17: name = "addKeyframe"; _ = cut.addKeyframe(p, at: t)
      case 18: name = "removeKeyframe"; _ = cut.removeKeyframe(p, at: t)
      case 19: name = "addClipOverlay"; _ = cut.addClipOverlay(clip, length: isPhoto ? 3 : length, photo: isPhoto, at: t)
      case 20: name = "moveClipOverlay"; _ = cut.moveClipOverlay(o, to: t)
      case 21: name = "trimClipOverlayStart"; _ = cut.trimClipOverlayStart(o, to: t)
      case 22: name = "trimClipOverlayEnd"; _ = cut.trimClipOverlayEnd(o, to: t)
      case 23: name = "splitClipOverlay"; _ = cut.splitClipOverlay(o, at: t)
      case 24: name = "duplicateClipOverlay"; _ = cut.duplicateClipOverlay(o)
      case 25: name = "deleteClipOverlay"; _ = cut.deleteClipOverlay(o)
      case 26: name = "setClipOverlaySpeed"; _ = cut.setClipOverlaySpeed(o, [0.1, 0.5, 2, 10][dice.below(4)])
      case 27: name = "moveClipOverlayRows"; _ = cut.moveClipOverlay(o, rows: dice.below(5) - 2)
      case 28: name = "moveOverlayToMainTrack"; _ = cut.moveOverlayToMainTrack(o, upright: frame)
      case 29: name = "addText"; _ = cut.addText(["Hello", "there"], size: 64, top: dice.between(0, Double(cut.shape.height)), at: t)
      case 30: name = "moveText"; cut.moveText(x, to: t)
      case 31: name = "trimTextStart"; cut.trimTextStart(x, to: t)
      case 32: name = "trimTextEnd"; cut.trimTextEnd(x, to: t)
      case 33: name = "splitText"; _ = cut.splitText(x, at: t)
      case 34: name = "duplicateText"; _ = cut.duplicateText(x)
      case 35: name = "deleteText"; _ = cut.deleteText(x)
      case 36: name = "addOverlay"; _ = cut.addOverlay(image: "emoji:1f600", at: t)
      case 37: name = "moveOverlay"; cut.moveOverlay(s, to: t)
      case 38: name = "trimOverlayStart"; cut.trimOverlayStart(s, to: t)
      case 39: name = "trimOverlayEnd"; cut.trimOverlayEnd(s, to: t)
      case 40: name = "splitOverlay"; _ = cut.splitOverlay(s, at: t)
      case 41: name = "duplicateOverlay"; _ = cut.duplicateOverlay(s)
      case 42: name = "deleteOverlay"; _ = cut.deleteOverlay(s)
      case 43: name = "addEffect"; _ = cut.addEffect(.init(kind: ["vhs", "zoom-lens", "glow-2"][dice.below(3)], from: 0, to: 1), at: t)
      case 44: name = "moveEffect"; cut.moveEffect(e, to: t)
      case 45: name = "trimEffectStart"; cut.trimEffectStart(e, to: t)
      case 46: name = "trimEffectEnd"; cut.trimEffectEnd(e, to: t)
      case 47: name = "splitEffectBlock"; _ = cut.splitEffectBlock(e, at: t)
      case 48: name = "duplicateEffect"; _ = cut.duplicateEffect(e)
      case 49: name = "deleteEffect"; _ = cut.deleteEffect(e)
      case 50: name = "addFilterBlock"; if let grade { _ = cut.addFilterBlock(kind: "adjust", name: "Adjust", grade: grade, at: t) }
      case 51: name = "moveFilterBlock"; cut.moveFilterBlock(f, to: t)
      case 52: name = "trimFilterBlock"; if dice.below(2) == 0 { cut.trimFilterBlockStart(f, to: t) } else { cut.trimFilterBlockEnd(f, to: t) }
      case 53: name = "splitFilterBlock"; _ = cut.splitFilterBlock(f, at: t)
      case 54: name = "deleteFilterBlock"; if dice.below(2) == 0 { _ = cut.deleteFilterBlock(f) } else { _ = cut.duplicateFilterBlock(f) }
      case 55: name = "addGraphicClip"; _ = cut.addGraphicClip(.init(from: max(0, t), to: max(0, t) + dice.between(0.2, 4), template: "big-stat"))
      case 56: name = "moveGraphicClip"; cut.moveGraphicClip(g, to: t)
      case 57: name = "trimGraphicClip"; if dice.below(2) == 0 { cut.trimGraphicClipStart(g, to: t) } else { cut.trimGraphicClipEnd(g, to: t) }
      case 58: name = "splitGraphicClip"; if dice.below(3) == 0 { _ = cut.deleteGraphicClip(g) } else if dice.below(2) == 0 { _ = cut.duplicateGraphicClip(g) } else { _ = cut.splitGraphicClip(g, at: t) }
      case 59: name = "addSound"; if dice.below(2) == 0 { _ = cut.addSound("pop", at: t) } else { _ = cut.addTrack(clip: clip, from: t, length: dice.between(0.2, 6)) }
      case 60: name = "moveTrack"; if dice.below(3) == 0 { cut.moveTrack(a, to: t) } else if dice.below(2) == 0 { cut.trimTrackStart(a, to: t) } else { cut.trimTrackEnd(a, to: t) }
      default: name = "splitTrack"; if dice.below(3) == 0 { _ = cut.splitTrack(a, at: t) } else if dice.below(2) == 0 { _ = cut.deleteTrack(a) } else { _ = cut.duplicateTrack(a) }
      }
      ran[name, default: 0] += 1
      // every lane's rows, as the editor lays them out again after each change
      _ = view(cut)
      let r = roundTrip(cut, edit: edit, photos: photos, sourceLength: sourceLength)
      if r["json"] as? Bool != true { badJSON.append(name) } else if r["decodes"] as? Bool != true { undecodable.append(name) }
    }
    var r: [String: Any] = ["ran": ran.values.reduce(0, +), "kinds": ran.count]
    if !badJSON.isEmpty { r["notJSONAfter"] = Array(Set(badJSON)).sorted() }
    if !undecodable.isEmpty { r["undecodableAfter"] = Array(Set(undecodable)).sorted() }
    r["end"] = ["pieces": cut.pieces.count, "duration": ms(cut.duration)]
    return r
  }
}
