// Freeze: a clip split at the playhead and a 3 s still of that frame put in as a photo piece. Each case checks the
// length (3 s more), the halves' timing against the piece they came from (through its own mapping: a speed, a curve with
// either timing, a velocity effect), everything after the playhead moved by exactly 3 s and everything before left
// alone, what rides along, the clip's own extracted sound kept in step, save and reopen, and that the cut before (the
// undo step) still writes the edit byte for byte.
import CoreGraphics
import Foundation
import Testing
@testable import VideoAgentCore

@Suite struct TimelineCutFreezeTests {
  static let upright = CGSize(width: 1920, height: 1080), frame = CGSize(width: 1080, height: 1920)
  static let lengths = ["A": 12.0, "B": 9.0, "C": 9.0]

  /// A (normal speed), B (normal), with a text, a sticker, an effect and a sound after the playhead (B, 6 s in: 2 s into
  /// B), a text before it, a text over it, music and a voice-over.
  static func edit() -> [String: Any] {
    [
      "format": ["width": 1080, "height": 1920, "fps": 30],
      "pieces": [["clip": "A", "in": 0.0, "out": 4.0], ["clip": "B", "in": 1.0, "out": 7.0]],
      "texts": [["lines": ["Before"], "size": 60, "top": 300, "from": 1.0, "to": 2.0],
                ["lines": ["Over"], "size": 60, "top": 300, "from": 5.5, "to": 6.5],
                ["lines": ["After"], "size": 60, "top": 300, "from": 7.0, "to": 8.0],
                ["lines": ["At"], "size": 60, "top": 300, "from": 6.0, "to": 6.4]],
      "overlays": [["image": "https://x/s.webp", "x": 0.5, "y": 0.5, "size": 0.3, "from": 8.0, "to": 9.0]],
      "creatorEffects": [["id": "e", "kind": "moody", "from": 5.0, "to": 7.0, "options": [String: String](), "images": [String]()],
                         ["id": "f", "kind": "moody", "from": 8.5, "to": 9.5, "options": [String: String](), "images": [String]()]],
      "audio": ["tracks": [["clip": "M", "from": 0.0, "to": 10.0, "title": "Music"], ["clip": "voice-1", "from": 6.5, "to": 8.0]]],
      "captions": ["style": "bold"],
    ]
  }

  static func json(_ o: Any) -> String { String(decoding: try! JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]), as: UTF8.self) }

  /// The common checks on a freeze of piece `i` at `t`: what it returns, the length, the still, the halves' timing, save
  /// and reopen, and the undo step. The cut after.
  @discardableResult
  /// `undone`: what the cut before writes on `was` (the undo step's edit), when it isn't `was` itself (a cut changed since
  /// it was opened).
  static func check(_ before: TimelineCut, _ i: Int, at t: Double, edit was: [String: Any], _ label: String = "", undone: String? = nil) -> TimelineCut? {
    guard let spot = before.freezeSpot(i, at: t) else { Issue.record("\(label): no spot"); return nil }
    var c = before
    let k = c.freeze(i, at: t, still: "freeze-1", upright: upright, frame: frame)
    #expect(k == spot.still, "\(label)")
    guard let k else { return nil }
    #expect(abs(c.duration - before.duration - 3) < 0.0011, "\(label): \(before.duration) → \(c.duration)")
    #expect(c.pieces.count == before.pieces.count + (spot.splits ? 2 : 1), "\(label)")
    let still = c.pieces[k]
    #expect(still.photo && still.clip == "freeze-1" && still.a == 0 && still.b == 3 && still.length == 3 && still.pushIn == 0, "\(label): the still")
    #expect(still.gainDb == nil && still.curve == nil && still.velocity == nil && still.beatMarks == nil && still.enter == nil && still.exit == nil, "\(label)")
    // where it was frozen from (an HDR save draws it from there): the clip and the frame's second, kept through save and reopen
    #expect(still.frozen == EditDocument.Frozen(clip: before.pieces[i].clip, t: spot.source, still: "freeze-1"), "\(label): \(String(describing: still.frozen))")
    let saved = c.apply(to: was), reopened = TimelineCut(edit: saved, sourceLength: lengths)
    #expect(reopened.pieces[k].frozen == still.frozen, "\(label): reopened")
    let doc = try? JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: saved))
    #expect(doc?.pieces[k].frozen == still.frozen, "\(label): the edit document reads it")
    // the still starts where the playhead was (or at the clip's edge)
    let p = before.pieces[i], s0 = before.starts[i]
    let at = spot.splits ? t : spot.still == i ? s0 : s0 + p.length
    #expect(abs(c.starts[k] - at) < 0.0011, "\(label): still at \(c.starts[k]), playhead \(t)")
    // its frame: the one shown at the playhead, through the piece's own mapping
    // (on a reversed clip the frame ending at the playhead's footage second, read a millisecond before it)
    if spot.splits { #expect(abs(spot.source + (p.reversed ? 0.001 : 0) - p.source(at: t - s0)) <= 0.00051, "\(label): frame \(spot.source)") }
    // every frame of the halves plays as it did, and no sliver
    let halves = spot.splits ? [k - 1, k + 1] : [spot.still == i ? k + 1 : k - 1]
    var footage = 0.0
    for h in halves {
      let q = c.pieces[h]
      #expect(q.clip == p.clip && q.length >= min(TimelineCut.shortest, p.length) - 1e-9, "\(label): half \(h)")
      footage += q.b - q.a
      for n in 0...20 {
        let s = q.a + (q.b - q.a) * Double(n) / 20
        #expect(abs((q.offset(of: s) - q.offset(of: q.a)) - (p.offset(of: s) - p.offset(of: q.a))) < (p.velocity != nil ? 1e-4 : 1e-6), "\(label): footage \(s)")
        #expect(abs(q.speed(atSource: s) - p.speed(atSource: s)) < (p.velocity != nil ? 1e-3 : 1e-6), "\(label): speed at \(s)")
      }
    }
    #expect(abs(footage - (p.b - p.a)) < 1e-9, "\(label): footage kept")
    // the other pieces as they were, in order
    let others = c.pieces.indices.filter { !halves.contains($0) && $0 != k }
    #expect(others.map { c.pieces[$0].clip } == before.pieces.indices.filter { $0 != i }.map { before.pieces[$0].clip }, "\(label)")
    // saved and reopened: the same pieces, the still a photo
    let out = c.apply(to: was)
    let back = TimelineCut(edit: out, photos: before.photos.union(["freeze-1"]), sourceLength: lengths)
    #expect(back.pieces.count == c.pieces.count, "\(label): reopened")
    #expect(zip(back.pieces, c.pieces).allSatisfy { $0.clip == $1.clip && $0.photo == $1.photo && $0.a == $1.a && $0.b == $1.b && abs($0.length - $1.length) < 1e-6 }, "\(label): reopened")
    #expect(back.pieces[k].crop == still.crop && back.pieces[k].tilt == still.tilt, "\(label): the still's framing reopened")
    // the undo step writes the edit it was made on, byte for byte
    #expect(json(before.apply(to: was)) == (undone ?? json(was)), "\(label): undo")
    return c
  }

  @Test func aPlainClip() {
    let was = Self.edit(), before = TimelineCut(edit: was, sourceLength: Self.lengths)
    guard let c = Self.check(before, 1, at: 6, edit: was) else { return }
    #expect(c.pieces.map(\.clip) == ["A", "B", "freeze-1", "B"])
    #expect(c.pieces.map(\.a) == [0, 1, 0, 3] && c.pieces.map(\.b) == [4, 3, 3, 7])
    #expect(abs(c.duration - 13) < 1e-9)
    // texts: before and over stay where they start (one over keeps its length, as an insert leaves it); at and after +3
    #expect(c.texts.map(\.from) == [1, 5.5, 10, 9] && c.texts.map(\.to) == [2, 6.5, 11, 9.4])
    #expect(c.overlays.map(\.from) == [11] && c.overlays.map(\.to) == [12])
    // the effect over the playhead split there, its second half 3 s later; the one after, 3 s later
    #expect(c.creatorEffects.map(\.from) == [5, 9, 11.5] && c.creatorEffects.map(\.to) == [6, 10, 12.5])
    // music and the voice-over stay where they are
    #expect(c.tracks.filter { $0.sound == nil }.map { [$0.from, $0.to] } == [[0, 10], [6.5, 8]])
    // written into the edit too
    let out = c.apply(to: was)
    #expect((out["texts"] as! [[String: Any]]).compactMap { $0["from"] as? Double }.sorted() == [1, 5.5, 9, 10])
    #expect((out["pieces"] as! [[String: Any]])[2]["clip"] as? String == "freeze-1")
  }

  /// A sped-up clip, a curve and a velocity effect: each half keeps its timing, the still is the frame at the playhead,
  /// and what's after moves by exactly 3 s.
  @Test(arguments: ["speed", "curve", "oldCurve", "velocity"])
  func aTimedClip(kind: String) {
    var e = Self.edit()
    var ps = e["pieces"] as! [[String: Any]]
    if kind == "speed" { ps[1]["speed"] = 2.0 }
    e["pieces"] = ps
    e["texts"] = []; e["overlays"] = []; e["creatorEffects"] = nil
    e["audio"] = ["tracks": [["clip": "M", "from": 0.0, "to": 10.0, "title": "Music"]]]
    var c0 = TimelineCut(edit: e, sourceLength: Self.lengths)
    switch kind {
    case "curve": _ = c0.setCurve(1, "montage")
    case "oldCurve": _ = c0.setCurve(1, curve: SpeedCurve(points: [[0, 1], [0.4, 3], [0.7, 0.5], [1, 1.5]]))
    case "velocity": _ = c0.setVelocity(1, VelocityEffect(kind: "flash", beats: [0.1, 0.35, 0.6, 0.85]))
    default: break
    }
    // texts, stickers and sounds all along B, once it's timed (the edit's own may sit past a sped-up B's end)
    let b0 = c0.starts[1], bl = c0.pieces[1].length
    for f in [0.03, 0.2, 0.45, 0.7, 0.9, 0.99] {
      _ = c0.addText(["T"], size: 60, top: 300, at: TimelineCut.round(b0 + bl * f), length: 0.1)
      _ = c0.addOverlay(image: "https://x/s.webp", at: TimelineCut.round(b0 + bl * f), length: 0.1)
    }
    let was = c0.apply(to: e), before = TimelineCut(edit: was, sourceLength: Self.lengths)
    #expect(before.texts.count == 6 && before.overlays.count == 6, "\(kind): items")
    let s1 = before.starts[1], len = before.pieces[1].length
    for f in [0.17, 0.5, 0.83] {
      let t = TimelineCut.round(s1 + len * f)
      guard let c = Self.check(before, 1, at: t, edit: was, "\(kind) at \(f)") else { continue }
      // every text, sticker and sound effect after the playhead 3 s later; before it, where it was
      #expect(c.texts.count == before.texts.count, "\(kind) at \(f): texts \(before.texts.map(\.from)) → \(c.texts.map(\.from)), t \(t), B \(s1)–\(s1 + len) pieces \(c.pieces.map { ($0.a, $0.b) })")
      for (o, n) in zip(before.texts, c.texts) {
        #expect(abs(n.from - (o.from >= t - 0.0005 ? o.from + 3 : o.from)) < 0.0011, "\(kind) at \(f): text \(o.lines) \(o.from) → \(n.from)")
      }
      for (o, n) in zip(before.overlays, c.overlays) { #expect(abs(n.from - (o.from >= t ? o.from + 3 : o.from)) < 0.0011, "\(kind): sticker") }
      let os = before.tracks.filter { $0.sound != nil }.map(\.at), ns = c.tracks.filter { $0.sound != nil }.map(\.at)
      for (o, n) in zip(os, ns) { #expect(abs(n - (o >= t ? o + 3 : o)) < 0.0011, "\(kind) at \(f): sound \(o) → \(n)") }
    }
  }

  /// Things placed in a fast clip's last few frames (and a slow-ending curve's) ride along with it, never lost.
  @Test(arguments: [5.0, 20.0, 40.0])
  func theLastFramesOfAFastClipRideAlong(speed: Double) {
    var e = Self.edit()
    e["pieces"] = [["clip": "A", "in": 0.0, "out": 4.0], ["clip": "B", "in": 0.0, "out": 9.0, "speed": speed], ["clip": "C", "in": 0.0, "out": 2.0]]
    let end = 4 + 9 / speed
    e["texts"] = [["lines": ["Tail"], "size": 60, "top": 300, "from": TimelineCut.round(end - 0.03), "to": TimelineCut.round(end + 0.5)]]
    e["overlays"] = [["image": "https://x/s.webp", "x": 0.5, "y": 0.5, "size": 0.3, "from": TimelineCut.round(end - 0.02), "to": TimelineCut.round(end + 0.5)]]
    e["audio"] = nil
    e["creatorEffects"] = nil
    let before = TimelineCut(edit: e, sourceLength: ["A": 12, "B": 9, "C": 9])
    let t = TimelineCut.round(4 + (9 / speed) * 0.5)
    guard before.freezeSpot(1, at: t)?.splits == true else { return }      // (a clip under 0.2 s has no middle)
    var c = before
    #expect(c.freeze(1, at: t, still: "freeze-1", upright: Self.upright, frame: Self.frame) == 2)
    #expect(c.texts.count == 1 && abs(c.texts[0].from - (before.texts[0].from + 3)) < 0.0011, "text: \(c.texts.map(\.from))")
    #expect(c.overlays.count == 1 && abs(c.overlays[0].from - (before.overlays[0].from + 3)) < 0.0011)
  }

  /// The playhead on an edge: no zero-length or sliver half. At the clip's start (or within 0.1 s of it) the still goes
  /// in before the clip, of its first frame, and a transition into the clip stays on that cut (now into the still); at its
  /// end, after it, of its last frame; exactly on a cut, by whichever clip is selected.
  @Test func thePlayheadOnAnEdge() {
    var c0 = TimelineCut(edit: Self.edit(), sourceLength: Self.lengths)
    c0.setTransition(1, TimelineCut.CutTransition(kind: "dissolve", dur: 0.5))
    let was = c0.apply(to: Self.edit()), before = TimelineCut(edit: was, sourceLength: Self.lengths)
    #expect(before.pieces[1].transition != nil)
    for (t, i, still, src) in [(4.0, 1, 1, 1.0), (4.05, 1, 1, 1.0), (4.0, 0, 1, 3.999), (3.95, 0, 1, 3.999), (10.0, 1, 2, 6.999), (9.92, 1, 2, 6.999), (0.0, 0, 0, 0.0)] {
      let spot = before.freezeSpot(i, at: t)
      #expect(spot == TimelineCut.FreezeSpot(piece: i, still: still, source: src, splits: false), "\(t) on \(i): \(String(describing: spot))")
      guard let c = Self.check(before, i, at: t, edit: was, "edge \(t) on \(i)") else { continue }
      #expect(c.pieces.allSatisfy { $0.length >= TimelineCut.shortest - 1e-9 })
      if i == 1 && still == 1 {
        // into the still now; the still's cut into the clip has none
        #expect(c.pieces[1].transition?.kind == "dissolve" && c.pieces[2].transition == nil)
        let out = c.apply(to: was)
        let tr = (out["transitions"] as? [[String: Any]]) ?? []
        #expect(tr.count == 1 && tr[0]["at"] as? Double == 4 && tr[0]["kind"] as? String == "dissolve")
      } else if i == 0 && still == 1 {
        // after the first clip: the transition stays on its cut, now from the still into the second clip
        #expect(c.pieces[1].transition == nil && c.pieces[2].transition?.kind == "dissolve")
        let out = c.apply(to: was)
        #expect(((out["transitions"] as? [[String: Any]]) ?? []).first?["at"] as? Double == 7)
      }
    }
    // a split in the middle: neither new cut has a transition, the old one stays put
    guard let c = Self.check(before, 1, at: 6, edit: was, "middle") else { return }
    #expect(c.pieces.map { $0.transition?.kind } == [nil, "dissolve", nil, nil])
    // off the clip, or a photo: nothing
    #expect(before.freezeSpot(1, at: 2) == nil && before.freezeSpot(0, at: 6) == nil && before.freezeSpot(5, at: 1) == nil)
    var p = TimelineCut(edit: ["pieces": [["clip": "P", "in": 0.0, "out": 3.0]]], photos: ["P"])
    #expect(p.freezeSpot(0, at: 1) == nil && p.freeze(0, at: 1, still: "freeze-1", upright: Self.upright, frame: Self.frame) == nil)
    var q = before
    #expect(q.freeze(1, at: 6, still: "", upright: Self.upright, frame: Self.frame) == nil && q == before)
    #expect(q.freeze(1, at: 6, still: "freeze-1", upright: .zero, frame: Self.frame) == nil && q == before)
  }

  /// A muted clip whose sound was extracted: its track is cut with its picture, the half after the still 3 s later,
  /// in step; a later clip's extracted sound moves along too; a voice-over doesn't.
  @Test func extractedSoundStaysInStep() {
    let e: [String: Any] = ["pieces": [["clip": "V", "in": 0.0, "out": 5.0, "gainDb": -60.0], ["clip": "W", "in": 1.0, "out": 3.0, "gainDb": -60.0]],
                            "audio": ["tracks": [["clip": "V", "srcIn": 0.0, "from": 0.0, "to": 5.0, "fadeInMs": 12.0, "fadeOutMs": 12.0],
                                                 ["clip": "W", "srcIn": 1.0, "from": 5.0, "to": 7.0, "fadeInMs": 12.0, "fadeOutMs": 12.0],
                                                 ["clip": "VO", "srcIn": 0.0, "from": 1.0, "to": 4.0]]]]
    let before = TimelineCut(edit: e, sourceLength: ["V": 9, "W": 9, "VO": 9])
    #expect(before.syncedTracks() == [0: [0], 1: [1]])
    guard let c = Self.check(before, 0, at: 2, edit: e, "extracted") else { return }
    let v = c.tracks.filter { $0.clip == "V" }, w = c.tracks.filter { $0.clip == "W" }, vo = c.tracks.filter { $0.clip == "VO" }
    #expect(v.map(\.from) == [0, 5] && v.map(\.to) == [2, 8] && v.map(\.srcIn) == [0, 2], "\(v.map { ($0.from, $0.to, $0.srcIn) })")
    #expect(v.map(\.fadeInMs) == [12, 0] && v.map(\.fadeOutMs) == [0, 12])
    #expect(w.map(\.from) == [8] && w.map(\.to) == [10] && w.map(\.srcIn) == [1])
    #expect(vo.map(\.from) == [1] && vo.map(\.to) == [4])
    // in step with their pictures after it, as Extract audio left them
    #expect(c.syncedTracks().count == 3, "\(c.syncedTracks())")
  }

  /// The still looks as the frame did: the clip's framing (the centred crop with none), its look and its settings a photo
  /// has; not its animations, Stabilize's frames-across tools (folded into the crop), Remove BG's HD way or strokes.
  @Test func theStillCarriesTheClipsLook() {
    let stroke = EditDocument.Stroke(id: "s1", t: 2, size: 0.05, points: [[0.2, 0.2], [0.3, 0.3]])
    let e: [String: Any] = [
      "pieces": [["clip": "V", "in": 0.0, "out": 6.0, "tilt": 4.0, "crop": ["x": 100.0, "y": 0.0, "w": 607.5, "h": 1080.0],
                  "grade": ["exposure": 0.3, "filter": "Warm", "filterAmount": 0.6, "hsl": ["red": [10.0, 0, 0]]],
                  "quality": ["enhance": 1, "denoise": 2, "deflicker": 2, "light": [0, 0.5, 0.5, 0.5], "superRes": 2],
                  "background": TimelineCut.encode(EditDocument.ClipBackground(background: "#00ff00", cutout: "hd", subject: "person", strokes: [stroke]))!,
                  "transform": ["zoom": 1.2, "x": 30.0], "ground": ["background": "blur"], "opacity": 0.8,
                  "chroma": ["color": "#00ff00", "intensity": 0.3], "mask": ["kind": "circle", "w": 0.5, "h": 0.5],
                  "enter": ["kind": "fadeIn", "dur": 0.5], "exit": ["kind": "fadeOut", "dur": 0.5], "gainDb": -6.0]],
      "format": ["width": 1080, "height": 1920]]
    let before = TimelineCut(edit: e, sourceLength: ["V": 9])
    var c = before
    #expect(c.freeze(0, at: 3, still: "freeze-1", upright: Self.upright, frame: Self.frame) == 1)
    let p = before.pieces[0], s = c.pieces[1]
    #expect(s.crop == p.crop && s.tilt == 4)
    #expect(s.adjust == p.adjust && s.maps == p.maps && s.filter == "Warm" && s.filterAmount == 0.6)
    #expect(s.quality?.enhance == 1 && s.quality?.denoise == 2 && s.quality?.superRes == 2 && s.quality?.deflicker == nil && s.quality?.light == nil)
    #expect(s.background?.background == "#00ff00" && s.background?.subject == "person" && s.background?.cutout == nil && s.background?.strokes == nil)
    #expect(s.transform == p.transform && s.ground == p.ground && s.opacity == 0.8 && s.chroma == p.chroma && s.mask == p.mask)
    #expect(s.enter == nil && s.exit == nil && s.gainDb == nil && p.enter != nil)
    // the halves keep everything, as a split's do
    #expect(c.pieces[0].crop == p.crop && c.pieces[2].filter == "Warm" && c.pieces[2].background == p.background)
    // no crop: the centred crop of the frame's shape a video shows (a photo with none would show whole)
    var plain = TimelineCut(edit: ["pieces": [["clip": "V", "in": 0.0, "out": 6.0]]], sourceLength: ["V": 9])
    plain.freeze(0, at: 3, still: "freeze-1", upright: Self.upright, frame: Self.frame)
    #expect(plain.pieces[1].crop?.cg == Framing.centred(Self.upright, aspect: 1080.0 / 1920))
    #expect(plain.pieces[1].crop.map { Framing.fills($0.cg, Self.frame) } == true && plain.pieces[1].quality == nil && plain.pieces[1].background == nil)
  }

  /// Stabilize's move at the frozen frame folded into the still's crop: the still's framing lands every point where the
  /// stabilized frame put it.
  @Test(arguments: [1, 2, 3])
  func stabilizeIsFoldedIntoTheCrop(level: Int) {
    var motion: [Double] = [0, 0.1], spin: [Double] = [0, 0.1]
    for k in 0..<60 { motion += [0.01 * sin(Double(k) * 0.7), 0.008 * cos(Double(k) * 0.4)]; spin.append(0.01 * sin(Double(k))) }
    let quality: [String: Any] = ["stabilize": level, "motion": motion, "spin": spin]
    for crop in [nil, ["x": 200.0, "y": 40.0, "w": 540.0, "h": 960.0] as [String: Any]?] {
      var piece: [String: Any] = ["clip": "V", "in": 0.0, "out": 6.0, "quality": quality, "tilt": 2.0]
      piece["crop"] = crop
      var c = TimelineCut(edit: ["pieces": [piece]], sourceLength: ["V": 9])
      let p = c.pieces[0]
      guard let spot = c.freezeSpot(0, at: 2.345), c.freeze(0, at: 2.345, still: "freeze-1", upright: Self.upright, frame: Self.frame) == 1 else { Issue.record("no freeze"); continue }
      let s = c.pieces[1]
      #expect(s.quality == nil, "Stabilize goes into the crop")
      let box = p.crop?.cg ?? Framing.centred(Self.upright, aspect: 1080.0 / 1920)
      let (x, y, a) = p.quality!.steadying(at: spot.source, aspect: 1080.0 / 1920), z = 1 + 2 * EditDocument.Quality.margin(level)
      let m = CGPoint(x: 540, y: 960)
      let steady = CGAffineTransform(translationX: -m.x, y: -m.y).concatenating(CGAffineTransform(rotationAngle: a))
        .concatenating(CGAffineTransform(scaleX: z, y: z)).concatenating(CGAffineTransform(translationX: m.x + z * x * 1080, y: m.y + z * y * 1920))
      let video = Framing.transform(box, tilt: p.tilt, Self.frame).concatenating(steady)
      let still = Framing.transform(s.crop!.cg, tilt: s.tilt, Self.frame)
      for pt in [CGPoint(x: 0, y: 0), CGPoint(x: 1920, y: 1080), CGPoint(x: 700, y: 300), box.origin, CGPoint(x: box.midX, y: box.midY)] {
        let u = pt.applying(video), v = pt.applying(still)
        #expect(abs(u.x - v.x) < 0.5 && abs(u.y - v.y) < 0.5, "level \(level) crop \(crop != nil): \(pt) → \(u) vs \(v)")
      }
      #expect(Framing.fills(s.crop!.cg, Self.frame))
    }
  }

  // MARK: every field a piece can carry

  /// A piece with every field the saved edit can give it, each set, its grade with every grade field and one it doesn't
  /// know yet.
  static let fullGrade: [String: Any] = [
    "exposure": 0.2, "contrast": 0.1, "saturation": -1.0, "temperature": 0.1, "tint": 0.2, "fade": 0.1, "tintColor": "#ff8800",
    "tintAmount": 0.4, "duotone": ["#101020", "#f0e0c0"], "vignette": 0.3, "grain": 0.2, "bloom": 0.5, "sharpen": 0.2, "blur": 0.1,
    "halation": 0.6, "chroma": 0.3, "brilliance": 0.1, "clarity": 0.2, "highlights": -0.1, "shadows": 0.1, "whites": 0.05,
    "blacks": -0.05, "hue": 0.02, "hsl": ["red": [0.1, 0.0, 0.0]], "curves": ["luma": [0.0, 0.0, 1.0, 1.0]],
    "wheels": ["lift": [0.1, 0.2, 0.0]], "smart": ["auto": [0.5, 0.1]], "filter": "Warm", "filterAmount": 0.6, "notYet": 7.0,
  ]
  static func fullPiece() -> [String: Any] {
    [
      "clip": "V", "in": 0.0, "out": 6.0, "crop": ["x": 100.0, "y": 0.0, "w": 607.5, "h": 1080.0], "gainDb": -6.0, "normalizeDb": 4.5, "grade": fullGrade,
      "speed": 1.0, "changePitch": true, "voiceFilter": "echo", "curve": TimelineCut.encode(SpeedCurve(points: [[0, 1], [0.5, 1], [1, 1]]))!,
      "velocity": TimelineCut.encode(VelocityEffect(kind: "flash", beats: [0.3, 0.6]))!, "smooth": "blend", "tilt": 4.0,
      "quality": ["enhance": 1, "denoise": 2, "superRes": 2, "deflicker": 2, "light": [0, 0.5, 0.5, 0.5], "flow": 30],
      "background": TimelineCut.encode(EditDocument.ClipBackground(background: "#00ff00", cutout: "hd", subject: "person",
                                                                   strokes: [EditDocument.Stroke(id: "s1", t: 2, size: 0.05, points: [[0.2, 0.2]])]))!,
      "pushIn": 0.07, "transform": ["zoom": 1.2, "x": 30.0], "ground": ["background": "blur"], "opacity": 0.8,
      "chroma": ["color": "#00ff00", "intensity": 0.3], "enter": ["kind": "fadeIn", "dur": 0.5], "exit": ["kind": "fadeOut", "dur": 0.5],
      "combo": "combo-swing",
      "changeBG": ["picture": "x"], "mask": ["kind": "circle", "w": 0.5, "h": 0.5], "beatMarks": ["marks": [1.0, 2.0]], "motionBlur": ["blur": 60, "times": 2],
      "reframe": ["path": [[0.0, 960.0, 540.0]]],
      "ownCrop": ["x": 100.0, "y": 0.0, "w": 607.5, "h": 1080.0, "width": 1080, "height": 1920],
      "reverse": true,
      "keyframes": [["t": 1.0, "x": 30.0, "zoom": 1.2, "opacity": 0.8], ["t": 4.0, "x": 130.0, "zoom": 1.2, "opacity": 0.8]],
      "frozen": ["clip": "U", "t": 1.0, "still": "freeze-0"],
      "disabled": true, "channelMode": "fillRightWithLeft",
      "highlights": [["kind": "outline", "words": "RAW HONEY"]],
    ]
  }

  /// Every field of a piece (EditDocument.Piece) has a decision for the still (TimelineCut.stillFields): a field added
  /// without one fails here.
  @Test func everyPieceFieldHasADecision() throws {
    let decided = Set(TimelineCut.stillFields.keys)
    let piece = try JSONDecoder().decode(EditDocument.Piece.self, from: Data(#"{"clip":"A","in":0,"out":1}"#.utf8))
    let model = Set(Mirror(reflecting: piece).children.compactMap { $0.label })
    #expect(model == decided, "EditDocument.Piece: \(model.subtracting(decided)) undecided, \(decided.subtracting(model)) gone")
    #expect(Set(Self.fullPiece().keys) == decided, "the full piece sets every field")
  }

  /// A fully loaded piece frozen: the still written as decided, field by field; its whole grade (the AI's duotone, bloom,
  /// halation… and a field nobody knows yet) as the clip's; the halves keep everything.
  @Test func aFullyLoadedPieceGivesTheStillWhatWasDecided() {
    let e: [String: Any] = ["format": ["width": 1080, "height": 1920], "pieces": [Self.fullPiece()]]
    let before = TimelineCut(edit: e, sourceLength: ["V": 9])
    var c = before
    #expect(c.freeze(0, at: 2.5, still: "freeze-1", upright: Self.upright, frame: Self.frame) == 1)
    let out = c.apply(to: e), ps = out["pieces"] as! [[String: Any]], still = ps[1], src = Self.fullPiece()
    #expect(ps.count == 3)
    for (key, decision) in TimelineCut.stillFields {
      switch decision {
      case .own: continue
      case .carried: #expect(Self.json([still[key] as Any]) == Self.json([src[key] as Any]), "\(key): \(String(describing: still[key]))")
      case .dropped: #expect(still[key] == nil, "\(key) should be dropped: \(String(describing: still[key]))")
      case .adjusted: #expect(still[key] != nil, "\(key) should be there, adjusted")
      }
    }
    #expect(still["clip"] as? String == "freeze-1" && still["in"] as? Double == 0 && still["out"] as? Double == 3 && still["pushIn"] as? Double == 0)
    #expect(Self.json(still["grade"]!) == Self.json(Self.fullGrade))
    let q = still["quality"] as! [String: Any], bg = still["background"] as! [String: Any]
    #expect(Set(q.keys) == ["enhance", "denoise", "superRes"] && bg["cutout"] == nil && bg["strokes"] == nil && bg["subject"] as? String == "person")
    // the halves keep the whole grade too
    for h in [0, 2] { #expect(Self.json(ps[h]["grade"]!) == Self.json(Self.fullGrade), "half \(h)") }
    // saved and reopened, the still's grade is still all there
    let back = TimelineCut(edit: out, photos: ["freeze-1"], sourceLength: ["V": 9])
    #expect(Self.json((back.apply(to: out)["pieces"] as! [[String: Any]])[1]["grade"]!) == Self.json(Self.fullGrade))
  }


  /// Freeze on a reversed clip: split as the timeline splits it (the first half the later footage), the still the frame
  /// shown at the playhead (the one ending at its footage second), the still with no direction, at either edge the
  /// frame the clip shows first or last there; plain, sped up, along a curve and with a velocity effect.
  @Test(arguments: ["plain", "speed", "curve", "velocity"])
  func aReversedClip(kind: String) {
    let was = Self.edit()
    var before = TimelineCut(edit: was, sourceLength: Self.lengths)
    switch kind {
    case "speed": before.setSpeed(1, 2)
    case "curve": before.setCurve(1, "bullet")
    case "velocity": _ = before.setVelocity(1, VelocityEffect(kind: "flash", beats: [0.2, 0.5, 0.8]))
    default: break
    }
    let turned = before.reverse(1)
    #expect(turned)
    let p = before.pieces[1], s0 = before.starts[1], t = Self.roundMs(s0 + p.length * 0.4)
    guard let spot = before.freezeSpot(1, at: t), spot.splits else { Issue.record("\(kind): no split"); return }
    #expect(abs(spot.source - (TimelineCut.round(p.source(at: t - s0)) - 0.001)) < 1e-9, "\(kind): the frame ending at the playhead")
    guard let c = Self.check(before, 1, at: t, edit: was, "reversed \(kind)", undone: Self.json(before.apply(to: was))) else { return }
    #expect(c.pieces[1].reversed && c.pieces[3].reversed && !c.pieces[2].reversed, "\(kind): the halves still play backwards")
    #expect(c.pieces[1].a == c.pieces[3].b && c.pieces[1].b == p.b && c.pieces[3].a == p.a, "\(kind): the first half is the later footage")
    #expect((c.apply(to: was)["pieces"] as! [[String: Any]])[2]["reverse"] == nil, "\(kind): a still has no direction")
    // at its edges: the frame it shows first (its footage's last) before it, the one it shows last (its first) after it
    let start = before.freezeSpot(1, at: s0), end = before.freezeSpot(1, at: s0 + p.length)
    #expect(start?.still == 1 && start?.splits == false && start?.source == max(p.a, p.b - 0.001), "\(kind): \(String(describing: start))")
    #expect(end?.still == 2 && end?.splits == false && end?.source == p.a, "\(kind): \(String(describing: end))")
    var edge = before
    #expect(edge.freeze(1, at: s0, still: "freeze-1", upright: Self.upright, frame: Self.frame) == 1)
  }

  static func roundMs(_ x: Double) -> Double { (x * 1000).rounded() / 1000 }

  /// Animations around the still: the first half keeps the clip's In, the second its Out, the still neither; a plain
  /// split keeps both on each half; at an edge the clip keeps both.
  @Test func inAndOutAroundTheStill() {
    let e: [String: Any] = ["pieces": [["clip": "V", "in": 0.0, "out": 6.0, "enter": ["kind": "fadeIn", "dur": 0.5], "exit": ["kind": "fadeOut", "dur": 0.5]]]]
    let before = TimelineCut(edit: e, sourceLength: ["V": 9])
    var c = before
    #expect(c.freeze(0, at: 3, still: "freeze-1", upright: Self.upright, frame: Self.frame) == 1)
    #expect(c.pieces.map { $0.enter?.kind } == ["fadeIn", nil, nil] && c.pieces.map { $0.exit?.kind } == [nil, nil, "fadeOut"])
    var s = before
    let didSplit = s.split(at: 3)
    #expect(didSplit && s.pieces.map { $0.enter?.kind } == ["fadeIn", "fadeIn"] && s.pieces.map { $0.exit?.kind } == ["fadeOut", "fadeOut"])
    var edge = before
    #expect(edge.freeze(0, at: 0, still: "freeze-1", upright: Self.upright, frame: Self.frame) == 0)
    #expect(edge.pieces[1].enter?.kind == "fadeIn" && edge.pieces[1].exit?.kind == "fadeOut" && edge.pieces[0].enter == nil)
  }

  /// Two parts of an extracted track whose footage is a millisecond apart (a word cut clipped by its neighbour) stay two
  /// blocks: only parts that follow on to within half a millisecond of footage are joined.
  @Test func partsAMillisecondApartInFootageStayTwoBlocks() {
    var c = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 6.0]]], sourceLength: ["A": 9])
    let ex = c.extractAudio(0)
    #expect(ex != nil)
    let n = c.cutFootage([FootageSpan(clip: "A", a: 3.0, b: 3.001)])
    #expect(n > 0)
    #expect(c.tracks.count == 2, "\(c.tracks.map { ($0.from, $0.to, $0.srcIn) })")
  }

  /// A clip's extracted track over two of its pieces (Extract audio, then a split) stays one block when another clip is
  /// frozen or cut by its words; cut inside its own footage it becomes two,
  /// and the parts after the cut that still follow on stay one.
  @Test func anUntouchedExtractedTrackStaysOneBlock() {
    var c = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 6.0], ["clip": "B", "in": 0.0, "out": 4.0]]], sourceLength: ["A": 9, "B": 9])
    let ex = c.extractAudio(0)
    #expect(ex != nil)
    let didSplit = c.split(at: 3)
    #expect(didSplit && c.syncedTracks() == [0: [0, 1]])
    var f = c
    #expect(f.freeze(2, at: 8, still: "freeze-1", upright: Self.upright, frame: Self.frame) == 3)
    #expect(f.tracks.count == 1 && f.tracks[0].from == 0 && f.tracks[0].to == 6 && f.tracks[0].srcIn == 0, "\(f.tracks.map { ($0.from, $0.to) })")
    var w = c
    let wb = w.cutFootage([FootageSpan(clip: "B", a: 1, b: 2)])
    #expect(wb > 0)
    #expect(w.tracks.count == 1 && w.tracks[0].to == 6, "a cut in B: \(w.tracks.map { ($0.from, $0.to) })")
    var a = c
    let wa = a.cutFootage([FootageSpan(clip: "A", a: 1, b: 2)])
    #expect(wa > 0)
    #expect(a.tracks.map(\.from) == [0, 1] && a.tracks.map(\.to) == [1, 5] && a.tracks.map(\.srcIn) == [0, 2], "a cut in A: \(a.tracks.map { ($0.from, $0.to, $0.srcIn) })")
    // freezing A itself: two blocks around the still, each in step
    var g = c
    #expect(g.freeze(0, at: 1.5, still: "freeze-1", upright: Self.upright, frame: Self.frame) == 1)
    #expect(g.tracks.map(\.from) == [0, 4.5] && g.tracks.map(\.to) == [1.5, 9], "\(g.tracks.map { ($0.from, $0.to) })")
  }

  // MARK: random timelines

  struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {          // SplitMix64
      state &+= 0x9E3779B97F4A7C15
      var z = state
      z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
      z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
      return z ^ (z >> 31)
    }
  }

  /// Random timelines (1–4 pieces of three clips, normal, sped up, curved with either timing, velocity; some muted with
  /// their sound extracted; texts, stickers, effects and sound effects anywhere; a voice-over and music), a random clip
  /// frozen at a random moment on it (edges included): 3 s longer, the halves timed as before, everything from the still
  /// on 3 s later and everything before it where it was, extracted sound in step, the voice-over and music unmoved, save
  /// and reopen, and the undo.
  @Test(arguments: 0..<12)
  func randomFreezes(batch: Int) {
    for seed in 0..<60 {
      var rng = Seeded(state: UInt64(70_000 + batch * 1000 + seed))
      let label = "batch \(batch) seed \(seed)"
      var pieces: [[String: Any]] = []
      for _ in 0..<Int.random(in: 1...4, using: &rng) {
        let clip = ["A", "B", "C"].randomElement(using: &rng)!, a = TimelineCut.round(Double.random(in: 0...3, using: &rng))
        var p: [String: Any] = ["clip": clip, "in": a, "out": TimelineCut.round(a + Double.random(in: 0.3...5, using: &rng))]
        if Int.random(in: 0..<4, using: &rng) == 0 { p["speed"] = [0.5, 2.0, 5.0].randomElement(using: &rng)! }
        p["beatMarks"] = ["marks": (0..<3).map { _ in TimelineCut.round(Double.random(in: 0...8, using: &rng)) }.sorted()]
        pieces.append(p)
      }
      // a third of them end on a photo, a third on a still (a Freeze at the end of the last clip, before anything else)
      let ending = Int.random(in: 0..<3, using: &rng)
      if ending == 1 { pieces.append(["clip": "P", "in": 0.0, "out": TimelineCut.round(Double.random(in: 1...3, using: &rng))]) }
      let edit0: [String: Any] = ["pieces": pieces, "audio": ["tracks": [["clip": "VO", "srcIn": 0.0, "from": 0.5, "to": 2.5], ["clip": "M", "srcIn": 0.0, "from": 0.0, "to": 4.0]]]]
      let lengths = ["A": 9.0, "B": 9, "C": 9, "VO": 60, "M": 60]
      let photos: Set<String> = ["P", "freeze-0"]
      var c0 = TimelineCut(edit: edit0, photos: photos, sourceLength: lengths)
      if ending == 2 { _ = c0.freeze(c0.pieces.count - 1, at: c0.duration, still: "freeze-0", upright: Self.upright, frame: Self.frame) }
      // as a person would in one session: sound effects added (one peaking past the end), then some normal-speed pieces'
      // sound extracted (up to every one: two or more extracted tracks), then more sound effects; then curves and velocity
      // effects on pieces whose sound wasn't taken
      let total0 = c0.duration
      _ = c0.addSound("pop", at: TimelineCut.round(max(0, total0 - 0.001)))
      _ = c0.addSound("pop", at: TimelineCut.round(Double.random(in: 0...max(0, total0 - 0.01), using: &rng)))
      var extracted: Set<Int> = []
      for i in c0.pieces.indices where !c0.pieces[i].photo && c0.pieces[i].speed == 1 && Int.random(in: 0..<3, using: &rng) > 0 {
        if c0.extractAudio(i) != nil { extracted.insert(i) }
      }
      _ = c0.addSound("pop", at: TimelineCut.round(Double.random(in: 0...max(0, total0 - 0.01), using: &rng)))
      for i in c0.pieces.indices where !extracted.contains(i) && !c0.pieces[i].photo && c0.pieces[i].speed == 1 {
        switch Int.random(in: 0..<5, using: &rng) {
        case 1: _ = c0.setCurve(i, SpeedCurve.presets.randomElement(using: &rng)!.kind)
        case 2: _ = c0.setCurve(i, curve: SpeedCurve(points: [[0, 1], [0.4, 3], [0.7, 0.5], [1, 1.5]]))
        case 3: _ = c0.setVelocity(i, VelocityEffect(kind: "flash", beats: (0..<Int.random(in: 0...5, using: &rng)).map { _ in Double.random(in: -0.2...1.2, using: &rng) }.sorted()))
        default: break
        }
      }
      let total = c0.duration
      // items anywhere (one at the moment the still goes in is left to rounding by moved(), below)
      for _ in 0..<4 { _ = c0.addText(["T"], size: 60, top: 300, at: TimelineCut.round(Double.random(in: 0...max(0, total - 0.2), using: &rng)), length: 0.2) }
      for _ in 0..<2 { _ = c0.addOverlay(image: "https://x/s.webp", at: TimelineCut.round(Double.random(in: 0...max(0, total - 0.2), using: &rng)), length: 0.2) }
      let was = c0.apply(to: edit0)
      // half the time frozen in the same session (sound effects before the extracted tracks on the lane), half reopened
      let reopen = Bool.random(using: &rng)
      let before = reopen ? TimelineCut(edit: was, photos: photos, sourceLength: lengths) : c0
      let i = before.pieces.indices.filter { !before.pieces[$0].photo }.randomElement(using: &rng)!, p = before.pieces[i], s0 = before.starts[i]
      let at = TimelineCut.round(s0 + p.length * [0, 0.02, Double.random(in: 0...1, using: &rng), 0.98, 1].randomElement(using: &rng)!)
      let label2 = label + (reopen ? " (reopened)" : " (same session)") + ["", " ending on a photo", " ending on a still"][ending]
      guard let spot = before.freezeSpot(i, at: at) else { Issue.record("\(label2): no spot at \(at) on \(i)"); continue }
      let T = spot.splits ? at : spot.still == i ? s0 : s0 + p.length       // where the still goes in
      let synced = before.syncedTracks()
      guard let c = Self.check(before, i, at: at, edit: reopen ? was : edit0, label2, undone: reopen ? nil : Self.json(was)) else { continue }
      // everything from the still on 3 s later, before it where it was (a millisecond either side left to rounding)
      func moved(_ o: Double, _ n: Double, _ what: String) {
        guard abs(o - T) > 0.002 else { return }
        #expect(abs(n - (o > T ? o + 3 : o)) < 0.0011, "\(label2): \(what) \(o) → \(n), still at \(T) total \(before.duration) pieces \(before.pieces.map { ($0.clip, $0.a, $0.b, $0.speed, $0.curve != nil, $0.velocity != nil) }) starts \(before.starts)")
      }
      #expect(c.texts.count == before.texts.count && c.overlays.count == before.overlays.count, "\(label2): nothing lost")
      for (o, n) in zip(before.texts, c.texts) { moved(o.from, n.from, "text") }
      for (o, n) in zip(before.overlays, c.overlays) { moved(o.from, n.from, "sticker") }
      // every sound effect kept (the one peaking past the end too) and moved with its footage
      let os = before.tracks.filter { $0.sound != nil }, ns = c.tracks.filter { $0.sound != nil }
      #expect(os.count == ns.count, "\(label2): sounds \(os.map(\.at)) → \(ns.map(\.at)), T \(T)")
      let oldEnd = before.duration
      for (o, n) in zip(os, ns) {
        // one peaking past the old end keeps its distance from the end's footage (a curve's timeMap clamps it onto the end
        // itself, a couple of milliseconds): 3 s later unless the still went in after the last clip
        if o.at > oldEnd + 0.0005 {
          #expect(abs(n.at - (T < oldEnd - 0.0005 ? o.at + 3 : o.at)) < 0.005, "\(label2): sound past the end \(o.at) → \(n.at), still at \(T), end \(oldEnd): \(os.map(\.at)) → \(ns.map(\.at))")
        } else { moved(o.at, n.at, "sound") }
      }
      // the voice-over and the music where they were
      for clip in ["VO", "M"] {
        let o = before.tracks.first { $0.clip == clip }!, n = c.tracks.filter { $0.clip == clip }
        #expect(n.count == 1 && n[0].from == o.from && n[0].to == o.to, "\(label2): \(clip) moved")
      }
      // each picture's own sound: every part of an extracted track that was in step still in step (with the same footage
      // in all); one that wasn't (a curve set on an earlier piece moved its picture) where it was
      let nowSynced = c.syncedTracks()
      var syncedFootage = 0.0
      for (k, tr) in c.tracks.enumerated() where tr.sound == nil && tr.clip != "VO" && tr.clip != "M" {
        if nowSynced[k] != nil { syncedFootage += tr.length; continue }
        #expect(before.tracks.indices.contains { synced[$0] == nil && before.tracks[$0] == tr }, "\(label2): track \(k) \(tr.clip) \(tr.srcIn) at \(tr.from)–\(tr.to) out of step with its picture: \(c.pieces.map { ($0.clip, $0.a, $0.b) }) starts \(c.starts)")
      }
      let wasFootage = synced.keys.reduce(0) { $0 + before.tracks[$1].length }
      #expect(abs(syncedFootage - wasFootage) < 0.003 * Double(max(1, synced.count)), "\(label2): in-step sound \(wasFootage) → \(syncedFootage)")
      #expect(c.pieces[spot.still].beatMarks == nil)
    }
  }
}
