// Chunked export: the video is rendered in short chunks keyed by what their frames show, so a re-render only
// redraws chunks whose content changed (an edit to one section re-renders that section). Missing chunks render
// on several workers at once; the chunks and the voice are then joined without re-encoding (passthrough).
import Foundation
import AVFoundation
import CoreImage
import CryptoKit

public struct ChunkedReport: Codable, Sendable {
  public var chunks: Int
  public var rendered: Int
  public var reused: Int
  public var seconds: Double
  public var renderSeconds: Double
  public var stageSeconds: [String: Double]
  public var lufs: Double
  /// The sound's true peak (dBTP) where the edit sets a loudness (audio.loudness); nil otherwise.
  public var truePeak: Double? = nil
}

public enum ChunkedRender {
  public static let maxChunkFrames = 90          // 3 s at 30 fps

  /// Frame ranges: a new chunk at every piece/B-roll/freeze boundary, and at least every `maxChunkFrames`.
  /// Chunks follow the edit's own structure, so trimming one piece leaves the other pieces' chunks reusable.
  static func ranges(_ doc: EditDocument) -> [Range<Int>] {
    // (the video's frames, as far as a video goes: one whose times add up to more than `EditSafety.longest` is planned
    // that far; and a time as a frame number only where it is one, since `Int` traps on a number that isn't finite or
    // doesn't fit, which an edit made off the device can hold)
    let fps = Double(doc.format.fps), length = doc.duration
    let total = Int((min(EditSafety.longest, max(0, length.isFinite ? length : 0)) * fps).rounded())
    func frame(_ seconds: Double) -> Int? {
      let f = (seconds * fps).rounded()
      return f.isFinite && f >= 0 && f <= Double(total) ? Int(f) : nil
    }
    var cuts = Set<Int>([0, total])
    for s in doc.pieceStarts { if let f = frame(s) { cuts.insert(f) } }
    for b in doc.broll { for t in [b.from, b.to] { if let f = frame(t) { cuts.insert(f) } } }
    for o in doc.clipOverlays where o.valid { for t in [o.from, o.to] { if let f = frame(t) { cuts.insert(f) } } }
    for b in doc.filterBlocks where b.valid { for t in [b.from, b.to] { if let f = frame(t) { cuts.insert(f) } } }
    for g in doc.graphicClips where g.valid && g.disabled != true { for t in [g.from, g.to] { if let f = frame(t) { cuts.insert(f) } } }
    for z in doc.freezes { for t in [z.from, z.to] { if let f = frame(t) { cuts.insert(f) } } }
    let sorted = cuts.filter { $0 >= 0 && $0 <= total }.sorted()
    var out: [Range<Int>] = []
    for (a, b) in zip(sorted, sorted.dropFirst()) where b > a {
      var s = a
      while s < b { let e = min(b, s + maxChunkFrames); out.append(s..<e); s = e }
    }
    return out
  }

  /// What a frame shows, as a string: the source frame (or freeze state), native text states and the graphics key.
  /// The source frame is keyed as it always was (on a 29.97 grid); where the frame the render picks (Renderer.framePick:
  /// the middle of the output frame at the piece's speed, never past its out point) isn't the one picked before the
  /// export settings (half a 30th on, whatever the rate or speed, no bound), the frame it picks is added, so a chunk's key
  /// changes exactly when its frames do. `frameRates`: each clip's own frame rate, for working that out.
  /// The footage frame (of footage at `rate`) showing at reader time `limit`: the last starting at or before it, and
  /// before `before` when there's a bound.
  static func gridPick(_ limit: Double, rate: Double, before: Double?) -> Int {
    var k = Int((limit * rate + 1e-9).rounded(.down))
    if let before { k = min(k, Int((before * rate - 1e-6).rounded(.up)) - 1) }
    return max(0, k)
  }

  /// It's made in parts, each a function of its own: a debug build gives each function one stack frame holding every
  /// value it ever makes, and a Swift concurrency thread has 512 KB of stack. As one function this was 236 KB, and with
  /// what it calls (transitionPartner, piece(at:)) a frame at a blending transition could run out of stack.
  /// Split, its parts run one after another, not on top of each other.
  static func descriptor(_ doc: EditDocument, renderer: Renderer, frame f: Int, graphicsKey: String, frameRates: [String: Double] = [:]) -> String {
    let fps = Double(doc.format.fps), t = Double(f) / fps
    var d = sourceKey(doc, renderer: renderer, at: t, fps: fps, frameRates: frameRates)
    d += pieceKey(doc, renderer: renderer, at: t)
    d += pieceBehindKey(doc, renderer: renderer, at: t)
    d += speakerKey(doc, renderer: renderer, at: t)
    d += stickersKey(doc, at: t)
    d += clipOverlaysKey(doc, renderer: renderer, at: t)
    d += filtersAndTextsKey(doc, at: t)
    d += surroundKey(doc, renderer: renderer, at: t)
    return d + fadeKey(doc, renderer: renderer, at: t) + "|g:" + graphicsKey
  }

  /// descriptor's part for the source frame (or the freeze) showing at t.
  private static func sourceKey(_ doc: EditDocument, renderer: Renderer, at t: Double, fps: Double, frameRates: [String: Double]) -> String {
    var d = ""
    if let fi = renderer.activeFreeze(at: t) {
      let fz = doc.freezes[fi]
      d = "fz:\(json(fz))@\(String(format: "%.4f", t - fz.from))"
      if fz.piece == true { d += "|photo:" + photoKey(doc, renderer: renderer, at: t) }
      // (its outlines' and highlighters' colours when they give none: the edit's own)
      if let mc = doc.markColors, fz.highlights.contains(where: { $0.kind == .outline || $0.kind == .highlighter }) { d += "|markColors:" + json(mc) }
      // (a Freeze's still, drawn from its clip in an HDR save: that clip's turn too; its file is in the sources)
      if let fr = fz.frozen { d += "|frozen-r\(doc.clips[fr.clip]?.rotate ?? 0)" }
    } else if let s = renderer.source(at: t) {
      // which source frame a player shows at this time (29.97 fps iPhone footage)
      let srcFrame = Int(((s.time + 0.5 / fps) * 30000 / 1001).rounded(.down))
      d = "src:\(s.clip)#\(srcFrame)|\(s.crop.map { "\($0.x),\($0.y),\($0.w),\($0.h)" } ?? "c")|r\(doc.clips[s.clip]?.rotate ?? 0)"
      // a reversed piece shows the frame ending at its source time, not the one starting there (ReversedFootage)
      if let p = renderer.piece(at: t)?.piece, p.reversed, p.clip == s.clip {
        d += "|rev#\(Int(((s.time - 0.5 / fps) * 30000 / 1001).rounded(.down)))"
      } else if let p = renderer.piece(at: t)?.piece, p.clip == s.clip, let pick = renderer.framePick(at: t, under: false, fps: fps) {
        let rate = frameRates[s.clip].flatMap { $0 > 0 ? $0 : nil } ?? 30000 / 1001
        let tie = fps == 30 && (29...31).contains(rate) ? 0 : Renderer.tieBreak
        let now = gridPick(s.time + pick.half + tie, rate: rate, before: pick.before)
        if now != gridPick(s.time + 0.5 / 30, rate: rate, before: nil) { d += "|pick:\(now)" }
      }
    }
    return d
  }

  /// descriptor's part for what's done to the piece showing at t, past its source frame.
  private static func pieceKey(_ doc: EditDocument, renderer: Renderer, at t: Double) -> String {
    var d = ""
    // a clip's tilt and Video quality are drawn in Core Image, past what its source frame says
    if renderer.activeFreeze(at: t) == nil, let (p, st) = renderer.piece(at: t) {
      if let tilt = p.tilt, tilt != 0 { d += "|tilt:\(tilt)" }
      if let q = p.quality, !q.isEmpty { d += "|quality:" + json(q) + q.modelKey }
      // Smooth slow-mo (or Optical flow) makes this frame between two of the footage's: how, and exactly where between
      // them (the source frame alone doesn't say: a slowed clip shows each one for several frames)
      if let way = Renderer.smoothing(p, atSource: st) { d += "|smooth:\(way.rawValue)@" + String(format: "%.5f", st) }
      // (a curve's fast stretches keep the footage's own frames: before 100x, Optical flow blended those too)
      else if p.smoothing != nil || (p.quality?.flow ?? 0) > 0 && p.slowed { d += "|smooth:-" }
      if let m = p.transform(atSource: st), !m.isEmpty { d += "|transform:" + json(m) }   // (its keyframes' at this frame)
      if let m = p.mask(atSource: st) { d += "|mask:" + json(m) }   // (its keyframes' at this frame)
      // Motion blur: how it's set (the movement it follows comes from the footage, already in the key)
      if MotionBlurs.drawn(p.motionBlur), let m = p.motionBlur {
        d += "|motionBlur:v\(MotionFields.version):" + json(m) + (MotionBlurs.fast(rate: p.rate, curve: p.curved) ? "|on-screen|passed|reach" : "")
        if MotionBlurs.hasKeyframedMove(p.keyframes) {
          let dt = (p.reversed ? -1.0 : 1.0) * MotionBlurs.rate(of: p, atSource: st) / Double(max(1, doc.format.fps))
          d += "|kmb:" + json(p.transform(atSource: max(p.in, min(p.out, st - dt)))) + "->" + json(p.transform(atSource: max(p.in, min(p.out, st + dt))))
        }
      }
      // an Auto reframe's crop moves along its path: where it is on this frame
      if let r = p.reframe { d += "|reframe:" + reframeKey(r, at: st) }
    }
    return d
  }

  /// descriptor's part for what's behind the piece showing at t, how it comes in and goes, and its velocity effect.
  private static func pieceBehindKey(_ doc: EditDocument, renderer: Renderer, at t: Double) -> String {
    var d = ""
    // what's behind the piece, and how much of it shows through
    if let (p, st) = renderer.piece(at: t) {
      if let g = p.ground { d += "|ground:" + json(g) }
      if let a = p.opacity(atSource: st), a < 0.999 { d += "|opacity:\(a)" }
      if let c = p.chroma(atSource: st) { d += "|chroma:" + json(c) }   // (its keyframes' sliders at this frame)
      // how far through its In, Out or Combo this frame is: a trim changes that without changing the frame's source
      if p.enter != nil || p.exit != nil || p.combo != nil {
        let s = ClipAnimations.state(enter: p.enter, exit: p.exit, combo: p.combo, at: p.timeline(of: st), length: p.length)
        d += "|motion:" + (s.map(\.key) ?? "rest")
        // a preset In: which, and how far through it (it draws on the picture, so a trim changes the frame)
        if let pre = ClipAnimations.presetIn(enter: p.enter, exit: p.exit, combo: p.combo, at: p.timeline(of: st), length: p.length) { d += "|preset:\(pre.kind):\(pre.elapsed):\(pre.dur)" + VideoEffects.drawingKey(pre.kind) }
      }
      // its velocity effect (look, intensity, beats, first beat's number) and where this frame is between its beats
      if let v = p.velocity { d += "|velocity:" + velocityKey(v, piece: p, sourceTime: st) }
    }
    return d
  }

  /// descriptor's part for a speaker drawn over a full-frame B-roll at t.
  private static func speakerKey(_ doc: EditDocument, renderer: Renderer, at t: Double) -> String {
    var d = ""
    // a speaker drawn over a full-frame B-roll keeps the piece's Opacity, which `piece(at:)` can't see under the B-roll
    if renderer.speakerOverBroll(at: t), let (p, st) = renderer.piece(at: t, under: true) {
      if let a = p.opacity(atSource: st), a < 0.999 { d += "|speaker-opacity:\(a)" }
      if let c = p.chroma(atSource: st) { d += "|speaker-chroma:" + json(c) }
      if let m = p.mask(atSource: st) { d += "|speaker-mask:" + json(m) }
      if MotionBlurs.drawn(p.motionBlur), let m = p.motionBlur { d += "|speaker-motionBlur:v\(MotionFields.version):" + json(m) + (MotionBlurs.fast(rate: p.rate, curve: p.curved) ? "|on-screen|passed" : "") }
      if let (sp, st) = renderer.piece(at: t, under: true), let r = sp.reframe { d += "|speaker-reframe:" + reframeKey(r, at: st) }
    }
    return d
  }

  /// descriptor's part for the stickers showing at t.
  private static func stickersKey(_ doc: EditDocument, at t: Double) -> String {
    var d = ""
    let frameAspect = doc.format.width > 0 ? Double(doc.format.height) / Double(doc.format.width) : 16.0 / 9.0
    for o in doc.overlays where t >= o.from && t < o.to {
      d += "|ov:\(json(o.shown(at: t)))"   // (where its keyframes have it this frame: one without keeps the key it had)
      // how far through its In, Out or Loop this frame is (a sticker with none keeps the key it had)
      if StickerAnimations.moves(o), let f = StickerAnimations.frame(o, at: t, frameAspect: frameAspect) {
        d += String(format: "@%.3f,%.4f,%.4f,%.3f,%.2f,%.4f,%.3f", f.opacity, f.dx, f.dy, f.scale, f.rotate, f.blur, f.reveal)
        if let share = f.drawn { d += String(format: ",drawn%@%.4f", f.drawnReversed ? "-" : "", share) }   // a drawing part-way drawn
      }
    }
    return d
  }

  /// descriptor's part for the overlay clips showing at t.
  private static func clipOverlaysKey(_ doc: EditDocument, renderer: Renderer, at t: Double) -> String {
    var d = ""
    // an overlay clip's picture: where it sits and which frame of its footage shows (not its volume, which no frame has)
    d += renderer.overlayTransitionKey(at: t)          // (a transition at a join of two: OverlayTransitions.swift)
    for (_, o) in renderer.clipOverlaysShowing(at: t) {
      // (where its keyframes have it at this frame: one without keyframes keeps the key it had)
      let place = o.placed(at: t)
      d += "|co:\(o.clip)@\(String(format: "%.3f", o.source(at: t))):\(place.x),\(place.y),\(place.size),\(place.rotate),\(o.flipX == true),\(place.opacity),\(o.blend ?? "")"
      // its other tools, each only when it's set (an overlay with none keeps the key it had)
      if let c = o.cropped { d += "|crop:\(c.minX),\(c.minY),\(c.width),\(c.height)" }
      // (its Auto reframe: where the person is at this frame, which moves its box over the picture)
      if let r = o.reframe, o.tilt == nil, let at = AutoReframe.point(r, at: o.source(at: t)) { d += String(format: "|reframe:%.1f,%.1f", at.x, at.y) }
      if let g = o.grade {
        // (one of the person's looks: whether it's here and which colours it has, as a clip's grade is keyed)
        d += "|grade:" + json(g) + Looks.key(grade: g)
        // its grain moves with the frame's time, which a photo's key doesn't otherwise hold
        if (g.grain ?? 0) + (g.builtInFilter?.grade.grain ?? 0) * (g.filterAmount ?? 1) > 0 { d += String(format: "@%.4f", t) }
      }
      if let m = o.mask(atSource: o.source(at: t)) { d += "|mask:" + json(m) }   // (its keyframes' at this frame)
      if let b = o.cutout { d += "|cutout:" + json(b) }
      // (its Chroma key as its keyframes have it at this frame)
      if let c = o.chroma(atSource: o.source(at: t)) { d += "|chroma:" + json(c) }
      if let q = o.quality, !q.isEmpty { d += "|quality:" + json(q) + q.modelKey }
      if let tilt = o.tilt { d += "|tilt:\(tilt)" }
      // a frozen still drawn from its clip's frame (a freeze moved onto the lane), and its label marks and how far each is
      // on at this frame (as a photo piece's are keyed)
      if let fz = renderer.unmadeStill(o) { d += "|frame:\(fz.clip)@" + String(format: "%.3f", fz.t) }
      if let marks = o.highlights, !marks.isEmpty {
        d += "|marks:" + json(marks) + (doc.markColors.map { "|markColors:" + json($0) } ?? "")
        d += "@" + LabelMarks.showing(marks, at: t - o.from, start: 0, end: o.length)
        if LabelMarks.moving(marks, at: t - o.from, start: 0, end: o.length, colors: doc.markColors) { d += String(format: "@%.4f", t) }
      }
      // its Smooth slow-mo makes this frame between two of its footage's: how, and exactly where between them (as a piece's)
      // (nothing where it isn't slowed: a curve's fast stretches draw the same with it on or off)
      if let way = o.smoothing(atSource: o.source(at: t)) { d += "|smooth:\(way.rawValue)@" + String(format: "%.5f", o.source(at: t)) }
      // its velocity effect and where this frame is between its beats (as a piece's: velocityKey)
      if let v = o.velocity, ClipOverlayPictures.hasBeat(o) {
        d += "|velocity:" + json(v) + (o.velocityMoment(at: t).map { "@\($0.index)," + String(format: "%.4f", $0.cycleTime) } ?? "@-")
      }
      // Its Motion blur, with the version of the movement it follows (as a piece's)
      if MotionBlurs.drawn(o.motionBlur), let m = o.motionBlur {
        d += "|motionBlur:v\(MotionFields.version):" + json(m) + (MotionBlurs.fast(rate: o.rate, curve: o.curved) ? "|on-screen|passed" : "") + (o.reversed ? "|copy" : "")
        if MotionBlurs.hasKeyframedMove(o.keyframes) {
          let dt = 1.0 / Double(max(1, doc.format.fps))
          let a = o.placed(at: max(o.from, min(o.to, t - dt))), b = o.placed(at: max(o.from, min(o.to, t + dt)))
          d += "|kmb:\(a.x),\(a.y),\(a.size),\(a.rotate)->\(b.x),\(b.y),\(b.size),\(b.rotate)"
        }
      }
      // a Freeze's still: where it was frozen from, and that clip's turn (an HDR save draws it from there; its file is in
      // the sources), as a freeze's is keyed
      if let fr = o.frozenStill { d += "|frozen:\(fr.clip)@\(fr.t)-r\(doc.clips[fr.clip]?.rotate ?? 0)" }
      // (where Arrange layers put it among the texts and stickers, which carry theirs in their own keys)
      if let l = o.layer { d += "|layer:\(l)" }
      // how far through its In, Out or Combo this frame is: a trim changes that without changing the frame of its footage
      if o.enter != nil || o.exit != nil || o.combo != nil {
        let s = ClipOverlayPictures.motion(o, at: t)
        d += "|motion:" + (s.map(\.key) ?? "rest")
        // a preset In: which, and how far through it (it draws on the picture, so a trim changes the frame), as a piece's
        if let pre = ClipOverlayPictures.presetIn(o, at: t) { d += "|preset:\(pre.kind):\(pre.elapsed):\(pre.dur)" + VideoEffects.drawingKey(pre.kind) }
      }
    }
    return d
  }

  /// descriptor's part for the filter lane's blocks and the texts at t.
  private static func filtersAndTextsKey(_ doc: EditDocument, at t: Double) -> String {
    var d = ""
    // the filter lane's blocks over this frame, in their order (an edit without any keeps the key it had); `over`: laid
    for b in doc.filterBlocks where b.valid && t >= b.from && t < b.to {
      d += "|fb:over:" + json(b.grade) + Looks.key(grade: b.grade)
      // its grain moves with the frame's time
      if (b.grade.grain ?? 0) + (b.grade.builtInFilter?.grade.grain ?? 0) * (b.grade.filterAmount ?? 1) > 0 { d += String(format: "@%.4f", t) }
    }
    for g in doc.graphicClips where g.valid && g.disabled != true && g.isHTML && t >= g.from && t < g.to {
      let p = g.placed(at: t)
      d += String(format: "|gc:%@:%.4f:%.3f,%.3f,%.3f,%.2f,%.3f:%@:%d:%dx%d:",
                  g.id, g.localTime(at: t), p.x, p.y, p.size, p.rotate, p.opacity,
                  g.blend ?? "", g.layer ?? -1, g.width ?? 0, g.height ?? 0)
        + (g.html ?? "")
    }
    for k in doc.texts {
      // (where its keyframes have it this frame: one without keeps the key it had), wrapped to the frame as it's drawn
      // (Graphics.fitted): a long text saved before it wrapped draws its chunks again, and its letters are the drawn ones
      let b = Graphics.fitted(k.shown(at: t), frameW: Int(doc.format.width))
      guard let f = TextAnimations.frame(b, at: t, frameHeight: Double(doc.format.height)) else { continue }
      // (a font of the person's own: which file, so one replaced under the same name draws anew; Graphics.fontRevision)
      d += "|tx:\(json(b))" + (Graphics.fontRevision(b.font).map { "~" + $0 } ?? "")
        + (b.typography?.runs ?? []).compactMap { Graphics.fontRevision($0.font).map { "~" + $0 } }.joined() + "@\(String(format: "%.3f,%.2f,%.2f,%.3f,%.2f,%.2f,%.3f", f.opacity, f.dx, f.dy, f.scale, f.rotate, f.blur, f.reveal))" + (f.revealFromRight ? "R" : "") + (f.cursor.map { c in String(format: "c%.3f,%.3f,%.3f,%.3f,%.3f,%.3f,%d", c.at, c.offset, c.dy, c.w, c.h, c.opacity, c.wipes ? 1 : 0) } ?? "")
      // each letter's own move (only while a letter-by-letter one is under way: a text without keeps the key it had)
      if let l = f.letters {
        d += "|ltr:" + l.map { String(format: "%.3f,%.2f,%.2f,%.3f,%.2f,%.1f,%d%@", $0.opacity, $0.dx, $0.dy, $0.scale, $0.rotate, $0.tint ?? -1, $0.shows ?? -1, $0.gather == 0 ? "" : String(format: "g%.3f", $0.gather)) + ($0.squash == 1 ? "" : String(format: "s%.3f", $0.squash)) }.joined(separator: ";")
      }
      // a named preset's treatment and squash (only while one is on: other texts keep their keys)
      // an effect one (drawn anew each frame) and Font change's font, only while one is on
      if let fx = f.fx { d += String(format: "|tfx:%@,%.4f", fx.kind, fx.amount) + TextAnimationEffects.drawingKey(fx.kind) }
      // a moving look (drawn anew each frame from the seconds since the text appeared: two chunks with the same footage
      // and text are different pictures), only on a text that has one
      if let kind = b.look?.fx, TextAnimationEffects.lookEffects.contains(kind) { d += String(format: "|lfx:%@,%.4f", kind, t - k.from) + TextAnimationEffects.drawingKey(kind) }
      if let font = f.font { d += "|font:" + font + (Graphics.fontRevision(font).map { "~" + $0 } ?? "") }
      if f.treated || f.squashX != 1 {
        d += String(format: "|fx:%.1f,%.2f,%.1f,%.2f,%.2f,%.3f,%.3f", f.tint ?? -1, f.glow, f.glowHue ?? -1, f.grey, f.pixel, f.shine ?? -1, f.squashX)
      }
    }
    return d
  }

  /// descriptor's part for the look over the frame, the sources' Backgrounds and the captions' layer.
  private static func surroundKey(_ doc: EditDocument, renderer: Renderer, at t: Double) -> String {
    var d = ""
    if renderer.hasLook || renderer.cutoutActive(t) { d += "|look:" + lookKey(doc, renderer: renderer, t: t) + (renderer.cutoutActive(t) ? "|cut" : "") }
    // Source-level looks survive timeline changes and also affect held outgoing frames.
    for id in sourceDependencies(doc, renderer: renderer, at: t).sorted() {
      if let look = doc.clipBackgrounds[id] { d += "|clip-background:\(id):" + json(look) }
    }
    // a piece's Remove BG (its masks made ahead are among the sources, sourceDependencies)
    if let (p, _) = renderer.piece(at: t), let look = p.background { d += "|piece-background:" + json(look) }
    if let cl = doc.captions?.layer { d += "|caplayer:\(cl)" }
    return d
  }

  /// How a fade is drawn (Framing.fadeVersion), on a frame that shows one: a clip, a text, a sticker or an overlay
  /// under full Opacity or fading in or out, a card or a speaker frame coming in or going, a card's echoes (theirs
  /// while the card comes in), the dust transition. Empty on any other frame, so a chunk with nothing faded keeps the key it had. A chunk saved when a
  /// fade dimmed the picture as well as thinning it has no such mark, and is drawn again. A card coming in or going
  /// over graphics that go behind it is marked `cards:once` as well (Renderer.compose › `cardsOver`).
  static func fadeKey(_ doc: EditDocument, renderer: Renderer, at t: Double) -> String {
    // (in two parts, each a function of its own, to keep a debug build's stack frames small: descriptor)
    var shows = fadesShowing(doc, renderer: renderer, at: t)
    var cardsOnce = false
    if renderer.hasLook {
      let look = fadesInLook(doc, renderer: renderer, at: t)
      if look.shows { shows = true }
      cardsOnce = look.cardsOnce
    }
    return shows ? "|fade:v\(Framing.fadeVersion)" + (cardsOnce ? "|cards:once" : "") : ""
  }

  private static func faint(_ a: Double?) -> Bool { (a ?? 1) < 0.999 }
  private static func fades(_ p: EditDocument.Piece, _ st: Double) -> Bool {
    if faint(p.opacity(atSource: st)) { return true }
    guard p.enter != nil || p.exit != nil || p.combo != nil else { return false }
    return faint(ClipAnimations.state(enter: p.enter, exit: p.exit, combo: p.combo, at: p.timeline(of: st), length: p.length)?.opacity)
  }
  // a card's or a speaker frame's way in or out, while it's under way or waiting to start. (This errs towards the
  // mark: a card that slides in, or one still waiting, shows nothing faded, and its chunk is drawn again once anyway.)
  private static func moving(_ m: EditDocument.LayerMotion?, _ since: Double, _ dur: Double) -> Bool {
    guard let m, m.kind != "cut" else { return false }
    return since < (m.delay ?? 0) + (m.dur ?? dur)
  }

  /// fadeKey's part for the clip, speaker, stickers, overlay clips and texts at t.
  private static func fadesShowing(_ doc: EditDocument, renderer: Renderer, at t: Double) -> Bool {
    var shows = false
    if let (p, st) = renderer.piece(at: t), fades(p, st) { shows = true }
    if renderer.speakerOverBroll(at: t), let (p, st) = renderer.piece(at: t, under: true), faint(p.opacity(atSource: st)) { shows = true }
    if doc.overlays.map({ $0.shown(at: t) }).contains(where: { o in
      t >= o.from && t < o.to && faint((o.opacity ?? 1) * (StickerAnimations.moves(o) ? StickerAnimations.frame(o, at: t)?.opacity ?? 1 : 1))
    }) { shows = true }
    if renderer.clipOverlaysShowing(at: t).contains(where: { faint($0.1.placed(at: t).opacity) || faint(ClipOverlayPictures.motion($0.1, at: t)?.opacity) }) { shows = true }
    if doc.texts.map({ $0.shown(at: t) }).contains(where: { b in
      TextAnimations.frame(b, at: t).map { f in faint(f.opacity * (b.opacity ?? 1)) || (f.letters?.contains { faint($0.opacity) } ?? false) || f.fx != nil } ?? false
    }) { shows = true }
    return shows
  }

  /// fadeKey's part for the cards, speaker frames and transitions at t (an edit with a look).
  private static func fadesInLook(_ doc: EditDocument, renderer: Renderer, at t: Double) -> (shows: Bool, cardsOnce: Bool) {
    var shows = false, cardsOnce = false
    for (_, b, _) in renderer.boxed(at: t) where (b.trail ?? 0) > 0 || moving(b.enter, t - b.from, 0.3) || moving(b.exit, b.to - t, 0.3) { shows = true }
    // a card coming in or going where graphics go behind the cards: a see-through card was laid twice there (in the
    // picture, and again over the graphics), and is laid once now, so those frames are drawn again
    if renderer.cutoutActive(t), renderer.boxed(at: t).contains(where: { moving($0.b.enter, t - $0.b.from, 0.3) || moving($0.b.exit, $0.b.to - t, 0.3) }) { cardsOnce = true }
    func framed(_ t: Double) -> Bool {
      doc.frames.contains { f in t >= f.from && t < f.to && (faint(f.opacity) || moving(f.enter, t - f.from, 0.35) || moving(f.exit, f.to - t, 0.35)) }
    }
    if framed(t) { shows = true }
    for over in [false, true] {
      guard let tr = renderer.transition(at: t, over: over) else { continue }
      if tr.tr.kind == "dust" { shows = true }
      // a blending transition draws its other shot, faded as that piece and its speaker frames are at the cut
      guard Renderer.blending(tr.tr.kind), !over, let q = renderer.transitionPartner(at: t) else { continue }
      if let (p, st) = renderer.piece(at: q.proxy, under: true), fades(p, st) { shows = true }
      if framed(q.proxy) { shows = true }
    }
    return (shows, cardsOnce)
  }

  /// What's been done to the photo on the main track at t, which its freeze doesn't say; for an outgoing clip's held
  /// last frame (a blending transition), its velocity look at that frame too.
  static func photoKey(_ doc: EditDocument, renderer: Renderer, at t: Double) -> String {
    guard let (p, st) = renderer.piece(at: t, under: true) else { return "" }
    return [p.crop.map(json), p.tilt.map { "\($0)" }, p.quality.map { json($0) + $0.modelKey }, p.smooth, p.grade(atSource: st, under: doc.grade).map { json($0) + Looks.key(grade: $0) }, p.background.map(json), p.transform(atSource: st).map(json),
            p.ground.map(json), p.opacity(atSource: st).map { "\($0)" }, p.chroma(atSource: st).map(json), p.enter.map(json), p.exit.map(json),
            p.velocity.map { velocityKey($0, piece: p, sourceTime: st) }, p.mask(atSource: st).map(json), MotionBlurs.drawn(p.motionBlur) ? p.motionBlur.map(json) : nil]
      .map { $0 ?? "-" }.joined(separator: "|")
      + (MotionBlurs.drawn(p.motionBlur) && MotionBlurs.hasKeyframedMove(p.keyframes)
          ? "|kmb:" + json(p.transform(atSource: max(p.in, min(p.out, st - 1.0 / Double(max(1, doc.format.fps)))))) + "->"
            + json(p.transform(atSource: max(p.in, min(p.out, st + 1.0 / Double(max(1, doc.format.fps)))))) : "")
      // its Combo, and how long it runs (Handheld's last pose depends on it): only when it has one, so a photo without
      // keeps the key it had
      + (p.combo.map { "|combo:\($0)@\(p.length)" } ?? "")
      // its label marks (LabelMarks; where each is on or off comes with the time into it, already in the key): only when
      // it has some, so a photo without keeps the key it had
      + (p.highlights.map { $0.isEmpty ? "" : "|marks:" + json($0) + (doc.markColors.map { json($0) } ?? "") } ?? "")
  }

  /// Where an Auto reframe's crop is at source time `st` (the edit's shape and the clip's size do the rest).
  static func reframeKey(_ r: EditDocument.AutoReframe, at st: Double) -> String {
    AutoReframe.point(r, at: st).map { String(format: "%.1f,%.1f", $0.x, $0.y) } ?? "middle"
  }

  /// A piece's velocity effect as it's drawn on the frame showing source time `st`: the effect itself and where the
  /// frame is between its beats (Velocity.moment).
  static func velocityKey(_ v: VelocityEffect, piece p: EditDocument.Piece, sourceTime st: Double) -> String {
    let m = Velocity.moment(v, piece: p, at: p.timeline(of: st), sourceTime: st)
    return json(v) + (m.map { "@\($0.index)," + String(format: "%.4f", $0.cycleTime) } ?? "@-")
  }

  /// Everything of the look that shows at t (Look.swift), with the time: grain and moves change every frame.
  static func lookKey(_ doc: EditDocument, renderer: Renderer, t: Double) -> String {
    var k = String(format: "%.4f", t)
    if let g = doc.grade { k += json(g) + Looks.key(grade: g) }
    for m in doc.moves where t >= m.from && t < m.to { k += json(m) }
    for tr in doc.transitions where abs(t - tr.at) < 2 || abs(t - tr.at) <= Renderer.halfWindow(tr) {
      k += json(tr) + (tr.kind == "fade" && tr.over != true && abs(t - tr.at) <= Renderer.halfWindow(tr) ? "|mix:even2" : "")
      // (capped beside a short clip, its saved length unchanged: keyed only where the cap bites)
      let drawn = renderer.drawnLength(tr)
      if drawn < max(0.04, tr.dur ?? 0.3) - 1e-9 { k += String(format: "|cap:v1:%.3f", drawn) }
    }
    // a blending transition's other shot (centred on the cut, both shots moving)
    if let q = renderer.transitionPartner(at: t) {
      k += "|overlap:v1|" + (q.incoming ? "incoming" : "outgoing") + String(format: "@%.4f", q.time)
      if let fi = q.freeze {
        let freeze = doc.freezes[fi]
        k += "|partner-freeze:" + json(freeze)
        if freeze.piece == true { k += "|partner-photo:" + photoKey(doc, renderer: renderer, at: q.proxy) }
      } else {
        // the other clip's frame is drawn with what's been done to it too
        k += "|partner-piece:" + photoKey(doc, renderer: renderer, at: q.proxy)
      }
      // and as it is on screen at its edge: its speaker frame, a full-frame B-roll's look, its clip's turn, its grade
      for f in doc.frames where q.proxy >= f.from && q.proxy < f.to { k += "|partner-frame:" + json(f) }
      if let b = doc.broll.last(where: { q.proxy >= $0.from && q.proxy < $0.to && !$0.boxed }) { k += "|partner-broll:" + json(b) }
      if let clip = q.clip, let c = doc.clips[clip] { k += "|partner-clip:" + json(c) }
      if let g = renderer.grade(at: q.proxy) { k += "|partner-grade:" + json(g) + Looks.key(grade: g) }
      // its Auto reframe's crop where it's drawn from (the other clip's, at the cut)
      if let r = renderer.reframed(at: q.proxy) { k += "|partner-reframe:" + reframeKey(r.reframe, at: r.time) }
    }
    for e in doc.creatorEffects where t >= e.from && t < e.to {
      k += "creator-v\(CreatorEffects.pixelVersion)" + VideoEffects.drawingKey(e.kind) + json(e)
      // (on one overlay alone: held to its box, Framing.heldInside)
      if e.overlayID != nil { k += "|held1|shape" }
      // (Stop Motion: where the footage is read, which a B-roll's start or end before t can move)
      if e.kind == "stop-motion" { k += String(format: "@held%.4f", renderer.footageMoment(t)) }
      if CreatorEffects.template(e.kind)?.images == true || e.kind == "pause-point" {
        k += json(doc.clips)
        // Automatic cards and the pause still can sample a different part of the timeline than this frame.
        if e.images.isEmpty || e.kind == "pause-point" { k += json(doc.pieces) + json(doc.broll) }
      }
    }
    for e in doc.effects where t >= e.from && t < e.to { k += json(e) }
    for f in doc.frames where t >= f.from && t < f.to { k += json(f) }
    for (_, b, _) in renderer.boxed(at: t) { k += json(b) + Looks.key(grade: b.grade) + "@\(String(format: "%.4f", b.srcIn + t - b.from))" }
    if let g = renderer.grade(at: t) { k += json(g) + Looks.key(grade: g) }
    return k
  }

  /// Match the renderer's visible native layers, including sampled outgoing frames and effect cards.
  static func sourceDependencies(_ doc: EditDocument, renderer: Renderer, at t: Double) -> Set<String> {
    var ids = nativeSources(doc, renderer: renderer, at: t)
    ids.formUnion(effectSources(doc, renderer: renderer, at: t))
    return ids.union(drawnSources(doc, renderer: renderer, at: t, ids))
  }

  /// sourceDependencies' part for the creator effects at t (the frames their cards and face tracking read). (Its parts
  /// are functions of their own to keep a debug build's stack frames small: descriptor.)
  private static func effectSources(_ doc: EditDocument, renderer: Renderer, at t: Double) -> Set<String> {
    var ids = Set<String>()
    for e in doc.creatorEffects where t >= e.from && t < e.to {
      if CreatorEffects.template(e.kind)?.images == true {
        if e.images.isEmpty {
          for p in [0.05, 0.3, 0.55, 0.8] {
            if let source = renderer.source(at: min(doc.duration - 0.01, e.from + (e.to - e.from) * p)) { ids.insert(source.clip) }
          }
        } else { ids.formUnion(e.images) }
      }
      ids.formUnion(CoreExtensions.effects.chunkedExtraSources(doc, renderer, e, t))
    }
    return ids
  }

  /// sourceDependencies' part for the pictures drawn with the sources `found` so far: their Background photos, the
  /// stickers', the speaker frames', cut-outs' masks and strokes.
  private static func drawnSources(_ doc: EditDocument, renderer: Renderer, at t: Double, _ found: Set<String>) -> Set<String> {
    var ids = found
    ids.formUnion(ids.compactMap { doc.clipBackgrounds[$0]?.image })
    // a sticker's picture (its download failed once: not the same chunk as with it)
    for o in doc.overlays where t >= o.from && t < o.to { ids.insert(renderer.media["overlay:" + o.image] != nil ? "overlay:" + o.image : o.image) }
    for frame in doc.frames where t >= frame.from && t < frame.to { if let image = frame.image { ids.insert(image) } }
    // (its strokes' tracks too: a chunk drawn before one was made isn't the same, Custom removal alone has nothing else)
    if let (p, _) = renderer.piece(at: t), p.background != nil {
      ids.formUnion(renderer.media.keys.filter { $0.hasPrefix("cutout:\(p.clip):") || $0.hasPrefix("stroke:\(p.clip):") })
    }
    // an overlay cut out: its masks made ahead and its strokes' tracks (a chunk drawn before they were made isn't the same)
    for (_, o) in renderer.clipOverlaysShowing(at: t) where o.cutout != nil {
      ids.formUnion(renderer.media.keys.filter { $0.hasPrefix("cutout:\(o.clip):") || $0.hasPrefix("stroke:\(o.clip):") })
    }
    if let (p, _) = renderer.piece(at: t) {
      if let id = p.ground?.image { ids.insert(id) }
      if p.background?.off != true, let id = p.background?.image { ids.insert(id) }
    }
    return ids
  }

  public static func nativeSources(_ doc: EditDocument, renderer: Renderer, at t: Double) -> Set<String> {
    var ids = Set<String>()
    if let fi = renderer.activeFreeze(at: t) {
      let freeze = doc.freezes[fi]
      if let clip = freeze.still.clip { ids.insert(clip) }
      if let file = freeze.still.file { ids.insert(MediaFingerprint.stillFileID(file)) }
      if let clip = freeze.frozen?.clip { ids.insert(clip) }             // (what an HDR save draws a Freeze's still from)
    } else {
      if let source = renderer.source(at: t) { ids.insert(source.clip) }
      if renderer.speakerOverBroll(at: t), let source = renderer.pieceSource(at: t) { ids.insert(source.clip) }
    }
    for (_, broll, _) in renderer.boxed(at: t) { ids.insert(broll.clip) }
    for (_, o) in renderer.clipOverlaysShowing(at: t) {
      ids.insert(o.clip)
      if let clip = o.frozenStill?.clip { ids.insert(clip) }            // (what an HDR save draws a Freeze's still on the lane from)
    }
    // a blending transition's other shot (the incoming one before the cut, the outgoing one after it)
    if let q = renderer.transitionPartner(at: t) {
      if let fi = q.freeze {
        let freeze = doc.freezes[fi]
        if let clip = freeze.still.clip { ids.insert(clip) }
        if let file = freeze.still.file { ids.insert(MediaFingerprint.stillFileID(file)) }
        if let clip = freeze.frozen?.clip { ids.insert(clip) }
      } else if let clip = q.clip { ids.insert(clip) }
      // its piece's Background photo or Remove BG custom photo, drawn behind it
      if let p = renderer.piece(at: q.proxy)?.piece {
        if let id = p.ground?.image { ids.insert(id) }
        if p.background?.off != true, let id = p.background?.image { ids.insert(id) }
      }
    }
    return ids
  }

  static func json<T: Encodable>(_ v: T) -> String {
    let key = "va.chunked.jsonEncoder"
    let dict = Thread.current.threadDictionary
    let e: JSONEncoder
    if let cached = dict[key] as? JSONEncoder {
      e = cached
    } else {
      let made = JSONEncoder()
      made.outputFormatting = .sortedKeys
      dict[key] = made
      e = made
    }
    return (try? e.encode(v)).map { String(decoding: $0, as: UTF8.self) } ?? ""
  }

  static func hash(_ s: String) -> String {
    SHA256.hash(data: Data(s.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
  }

  /// How many workers render at once: as many as asked, but one when a moment with an overlay video on it needs more than
  /// three readers beside the main clip's (the overlay videos showing, and any B-roll and the speaker over it). Each
  /// worker keeps a decoder open per reader, and an iPhone's media server resets once about ten are open
  /// (Renderer.renderFrames): two workers with three is eight, one worker with six overlay videos is seven. An edit with
  /// no overlay video renders as it always did. `readers` is the limit: this device's, unless a test asks for another's.
  static func workers(_ asked: Int, for doc: EditDocument, media: [String: URL], readers: Int = readersForTwoWorkers) -> Int {
    doc.clipOverlayReaderPeak(media: media) > readers ? 1 : asked
  }

  /// The most readers beside the main clip's that two workers render with at a moment: twelve.
  static let readersForTwoWorkers = 12

  /// Renders `doc` to `out`. `graphicsKey(frame)` describes the graphics layer at a frame ("" when none);
  /// `overlayFor(worker)` gives each worker its graphics source (or nil). `chunkDir` keeps chunks between renders.
  /// Set `graphicsKeysIncludeMedia` when the overlay pump already includes its referenced files in each frame key;
  /// this avoids conservatively including the unused legacy HTML fallback when the motion runtime draws the page.
  public static func render(_ doc: EditDocument, media: [String: URL], to out: URL, chunkDir: URL, scale: Double = 1, bitrate: Int = 16_000_000, videoBitrate: Int? = nil, evenSize: Bool = false,
                            hdr: Bool = false, constantBitrate: Bool = false, workers: Int = 2, graphicsKey: (Int) -> String = { _ in "" }, graphicsKeysIncludeMedia: Bool = false,
                            overlayFor: @escaping @Sendable (Int) async throws -> ((Double) async throws -> CIImage?)? = { _ in nil },
                            overlayBehindFor: @escaping @Sendable (Int) async throws -> ((Double) async throws -> CIImage?)? = { _ in nil },
                            overlayDifferenceFor: @escaping @Sendable (Int) async throws -> ((Double) async throws -> CIImage?)? = { _ in nil },
                            captionsOverlayFor: @escaping @Sendable (Int) async throws -> ((Double) async throws -> CIImage?)? = { _ in nil },
                            captionsDifferenceFor: @escaping @Sendable (Int) async throws -> ((Double) async throws -> CIImage?)? = { _ in nil },
                            graphicClipFrameFor: @escaping @Sendable (Int) async throws -> ((Int, Double) async throws -> CIImage?)? = { _ in nil },
                            beforeRendering: ((_ missingSeconds: Double) throws -> Void)? = nil,
                            onFailure: (@Sendable (RenderFailure) -> Void)? = nil,
                            progress: (@Sendable (Double) -> Void)? = nil) async throws -> ChunkedReport {
    let t0 = Date()
    let doc = doc.resolvingPhotos(media)     // chunk ranges and keys see photo pieces as the freezes they render as
    let chunks = ranges(doc)
    // A failure, said once (the first: the other workers stop with a cancellation): its stage, the chunk, and where the
    // renderer was (RenderFailure). The error itself is thrown on unchanged, so callers see what they always did.
    let said = FirstFailure()
    @Sendable func failed(_ error: Error, _ stage: RenderFailure.Stage, chunk i: Int? = nil, mark: RenderMark? = nil) -> Error {
      guard let onFailure, !(error is CancellationError), said.claim() else { return error }
      var f = RenderFailure(stage: stage, error: error)
      let fps = Double(doc.format.fps)
      if let i, chunks.indices.contains(i) { f.chunk = i; f.chunkFrom = Double(chunks[i].lowerBound) / fps; f.chunkTo = Double(chunks[i].upperBound) / fps }
      f.time = mark?.time ?? f.chunkFrom
      f.drawing = mark?.drawing
      f.source = (mark?.source ?? RenderFailure.fileNamed(by: error))?.absoluteString
      if let t = f.time { f.onScreen = RenderFailure.onScreen(doc, at: t) }
      onFailure(f)
      return error
    }
    do { try FileManager.default.createDirectory(at: chunkDir, withIntermediateDirectories: true) } catch { throw failed(error, .prepare) }
    // reversed pieces' copies, made once for every worker (ReversedFootage), and those made here deleted when it ends
    let made = MadeCopies()
    defer { made.remove() }
    let given = media, media: [String: URL]
    do {
      media = doc.pieces.contains(where: \.reversed) || doc.clipOverlays.contains(where: \.reversed) ? try await ReversedFootage.prepare(doc, media: given, dir: ReversedFootage.cacheDir) { made.add($0) } : given
    } catch { throw failed(error, .prepare) }
    let workers = Self.workers(workers, for: doc, media: media)
    let fps = Double(doc.format.fps)
    let probe = Renderer(doc, media: media)
    // The same clip ID can refer to a replaced file. Read metadata once, then include only
    // sources visible in each chunk so an unused import or a change elsewhere keeps this chunk.
    var sources = media
    for f in doc.freezes { if let path = f.still.file { sources[MediaFingerprint.stillFileID(path)] = URL(fileURLWithPath: path) } }
    let sourceKeys = MediaFingerprint.fileKeys(sources)
    let graphicsIDs = graphicsKeysIncludeMedia ? [] : MediaFingerprint.graphicsReferences(doc.graphics?.html ?? "", available: Set(media.keys))
    let motionRefs = graphicsKeysIncludeMedia ? [:] : MediaFingerprint.motionItemReferences(doc.motion, available: Set(media.keys))
    let motionItems = doc.motion.flatMap { try? JSONSerialization.jsonObject(with: Data($0.json.utf8)) as? [String: Any] }?["items"] as? [[String: Any]] ?? []
    let motionSources: [(from: Double, to: Double, ids: Set<String>)] = motionItems.compactMap { item in
      guard let id = item["id"] as? String, let refs = motionRefs[id], !refs.isEmpty else { return nil }
      let start = (item["start"] as? NSNumber)?.doubleValue ?? 0
      return (start, start + ((item["duration"] as? NSNumber)?.doubleValue ?? doc.duration), refs)
    }
    let tk = Date()
    // (a preset's side taken down to even is another picture size: keyed only when it changes one, so every other
    // chunk keeps the key it always had)
    let evened = evenSize && [doc.format.width, doc.format.height].contains { Int((Double($0) * scale).rounded()) % 2 != 0 }
    // (an HDR save, RenderOptions.hdr, is another file altogether: keyed only where the edit shows HDR footage, so an
    // edit without any keeps every chunk it has whether the switch is on or off)
    var asked = RenderOptions(); asked.hdr = hdr
    let hdr = await probe.savesHDR(asked)
    let readsHDR = await probe.readsHDR()
    let settings = "\(doc.format.width)x\(doc.format.height)@\(doc.format.fps)|k\(scale)|b\(videoBitrate.map { "\($0)v" } ?? "\(bitrate)")|background:\(doc.background ?? "black")|v7" + (evened ? "|even" : "")
      + (constantBitrate ? "|cbr" : "")
      + (hdr ? "|hdr:v\(Renderer.hdrVersion)" : "")
      // (Super resolution draws a photo with the photo model only once the system has it: chunks saved before it came are
      // drawn again; clips' scaler needs no download)
      + (doc.pieces.contains { ($0.quality?.superRes ?? 0) > 0 } && SuperScaler.photoModelReady ? "|superres-model" : "")
      // (how HDR footage is read changed: an edit that shows any draws its chunks again, once)
      + (readsHDR ? "|hdrread:v\(Renderer.hdrReadVersion)" : "")
    let videoClips = Array(Set(doc.pieces.map(\.clip) + doc.broll.map(\.clip) + doc.clipOverlays.map(\.clip)))
    var frameRates: [String: Double] = [:]
    var hdrTransfers = Set<HDRToneMap.Transfer>()
    await withTaskGroup(of: (String, Double?, HDRToneMap.Transfer?).self) { group in
      for clip in videoClips {
        guard let url = media[clip], MediaKind.of(url) == .video else { continue }
        group.addTask {
          let asset = AVURLAsset(url: url)
          guard let track = try? await asset.loadTracks(withMediaType: .video).first else { return (clip, nil, nil) }
          async let rate = try? track.load(.nominalFrameRate)
          async let transfer = readsHDR && !hdr ? HDRToneMap.transfer(of: track) : nil
          return (clip, (await rate).map(Double.init), await transfer)
        }
      }
      for await (clip, rate, transfer) in group {
        if let rate { frameRates[clip] = rate }
        if let transfer { hdrTransfers.insert(transfer) }
      }
    }
    if !hdr, !hdrTransfers.isEmpty {
      await HDRToneMap.prepare(hdrTransfers)
    }
    let totalFrames = chunks.last?.upperBound ?? 0
    let frameGraphicsKeys = (0..<totalFrames).map(graphicsKey)
    let frozenRates = frameRates
    let keys: [String]
    if chunks.count >= 8 {
      var computed = [String](repeating: "", count: chunks.count)
      await withTaskGroup(of: (Int, String).self) { group in
        for (idx, range) in chunks.enumerated() {
          group.addTask {
            let localProbe = Renderer(doc, media: media)
            var ids = graphicsIDs
            let frames = range.map { f in
              let t = Double(f) / fps
              ids.formUnion(sourceDependencies(doc, renderer: localProbe, at: t))
              for motion in motionSources where motion.from < t + 1 / fps && motion.to > t { ids.formUnion(motion.ids) }
              return descriptor(doc, renderer: localProbe, frame: f, graphicsKey: frameGraphicsKeys[f], frameRates: frozenRates)
            }
            return (idx, hash(settings + "|media:" + MediaFingerprint.combined(sourceKeys, ids: ids) + frames.joined(separator: "\n")))
          }
        }
        for await (idx, key) in group { computed[idx] = key }
      }
      keys = computed
    } else {
      keys = chunks.map { range in
        var ids = graphicsIDs
        let frames = range.map { f in
          let t = Double(f) / fps
          ids.formUnion(sourceDependencies(doc, renderer: probe, at: t))
          // Graphics motion blur samples the whole frame interval, not just its first instant.
          for motion in motionSources where motion.from < t + 1 / fps && motion.to > t { ids.formUnion(motion.ids) }
          return descriptor(doc, renderer: probe, frame: f, graphicsKey: frameGraphicsKeys[f], frameRates: frozenRates)
        }
        return hash(settings + "|media:" + MediaFingerprint.combined(sourceKeys, ids: ids) + frames.joined(separator: "\n"))
      }
    }
    let files = keys.map { chunkDir.appendingPathComponent("\($0).mp4") }
    let stages = StageSum()
    stages.add(["keys": Date().timeIntervalSince(tk)])
    // the same footage twice (a duplicated clip) is the same chunk: render it once, both use it
    var seen = Set<String>()
    let missing = chunks.indices.filter { !FileManager.default.fileExists(atPath: files[$0].path) && seen.insert(keys[$0]).inserted }
    // what's left to render, for a caller that checks the room for it first (the export settings' free-space check)
    do { try beforeRendering?(Double(missing.reduce(0) { $0 + chunks[$1].count }) / fps) } catch { throw failed(error, .prepare) }

    // missing chunks split into `workers` contiguous runs of similar length, each rendered in order
    let totalMissing = missing.reduce(0) { $0 + chunks[$1].count }
    var groups: [[Int]] = [[]], acc = 0
    for i in missing {
      if acc >= totalMissing * groups.count / max(workers, 1) && !groups[groups.count - 1].isEmpty && groups.count < workers { groups.append([]) }
      groups[groups.count - 1].append(i); acc += chunks[i].count
    }
    let done = Counter()
    // the voice is built in memory while the video chunks render (avoids a 77 MB PCM disk write + read roundtrip)
    async let voiceBuilt = buildVoiceSamples(doc, media: media, stages: stages)
    // Motion blur's movement worked out first, all of it, as the first part of the bar (a long clip takes a while; the
    // workers then find it kept). A reversed clip's is worked out by the workers, from the copies they read.
    var motionShare = 0.0
    if !missing.isEmpty, !doc.pieces.contains(where: { $0.reversed && MotionBlurs.drawn($0.motionBlur) }), probe.motionBlurPending(from: 0, to: doc.duration) {
      motionShare = 0.3
      let tm = Date()
      do { try await probe.prepareMotionBlur(from: 0, to: doc.duration) { p in progress?(p * 0.3) } } catch { throw failed(error, .prepare, mark: probe.mark) }
      stages.add(["motionBlur": Date().timeIntervalSince(tm)])
    }
    let sharedMasks = missing.isEmpty ? [:] : probe.loadedCutoutFiles()
    let outW = evenSize ? ExportSettings.presetSize(Double(doc.format.width) * scale) : Int((Double(doc.format.width) * scale).rounded())
    let outH = evenSize ? ExportSettings.presetSize(Double(doc.format.height) * scale) : Int((Double(doc.format.height) * scale).rounded())
    let targetBps = videoBitrate ?? Int(Double(bitrate) * scale * scale)
    let tv = Date()
    try await withThrowingTaskGroup(of: Void.self) { g in
      for (w, group) in groups.enumerated() where !group.isEmpty {
        g.addTask {
          let r = Renderer(doc, media: media, context: PictureColor.makeWorkerContext(), sharedMasks: sharedMasks)
          r.overlay = try await overlayFor(w)
          r.overlayBehind = try await overlayBehindFor(w)
          r.overlayDifference = try await overlayDifferenceFor(w)
          r.captionsOverlay = try await captionsOverlayFor(w)
          r.captionsDifference = try await captionsDifferenceFor(w)
          r.graphicClipFrame = try await graphicClipFrameFor(w)
          defer { r.closeReaders() }
          // One persistent VideoToolbox hardware encoder per worker across all SDR chunks in its group.
          let chunkEncoder: ChunkEncoder? = !hdr ? (try? ChunkEncoder(width: outW, height: outH, fps: doc.format.fps, bitrate: targetBps, constantBitrate: constantBitrate)) : nil
          defer { chunkEncoder?.invalidate() }
          // Overlap passthrough chunk muxing/finishing while the worker renders subsequent chunks.
          var finishing: [Task<Void, Error>] = []
          let maxOverlap = chunkEncoder != nil ? 4 : 2
          do {
            for i in group {
              let tmp = files[i].deletingPathExtension().appendingPathExtension("\(UUID().uuidString.prefix(8)).part.mp4")
              var o = RenderOptions(); o.scale = scale; o.bitrate = bitrate; o.videoBitrate = videoBitrate; o.evenSize = evenSize; o.hdr = hdr; o.constantBitrate = constantBitrate; o.audio = false; o.keepReaders = true
              o.from = Double(chunks[i].lowerBound) / fps; o.to = Double(chunks[i].upperBound) / fps
              let finish: RenderFinish
              do { finish = try await r.renderFrames(to: tmp, options: o, chunkEncoder: chunkEncoder) } catch { throw failed(error, .compose, chunk: i, mark: r.mark) }
              if finishing.count >= maxOverlap {
                try await finishing.removeFirst().value
              }
              finishing.append(Task {
                do {
                  let rep = try await finish.run()
                  stages.add(rep.stageSeconds)
                  try? FileManager.default.removeItem(at: files[i])
                  do { try FileManager.default.moveItem(at: tmp, to: files[i]) } catch { try? FileManager.default.removeItem(at: tmp); throw error }
                } catch { throw failed(error, .encode, chunk: i) }
                progress?(motionShare + (0.95 - motionShare) * Double(done.add(chunks[i].count)) / Double(max(totalMissing, 1)))
              })
            }
            chunkEncoder?.flush()
            for task in finishing { try await task.value }
          } catch {
            // a stopped render (cancelled, or a failure) invalidates the persistent encoder so waiting mux tasks unwind
            chunkEncoder?.invalidate()
            for task in finishing { _ = try? await task.value }
            throw error
          }
        }
      }
      try await g.waitForAll()
    }
    stages.add(["chunks": Date().timeIntervalSince(tv)])

    // then the passthrough join
    try Task.checkCancellation()
    let ta = Date()
    let voice: (left: [Float], right: [Float], lufs: Double, truePeak: Double?)
    do { voice = try await voiceBuilt } catch { throw failed(error, .voice) }
    stages.add(["voiceWait": Date().timeIntervalSince(ta)])
    let tj = Date()
    do {
      try await join(chunks: zip(chunks, files).map { ($0.0.count, $0.1) }, fps: doc.format.fps, left: voice.left, right: voice.right, to: out)
    } catch { throw failed(error, .join) }
    stages.add(["join": Date().timeIntervalSince(tj)])
    progress?(1)
    return ChunkedReport(chunks: chunks.count, rendered: missing.count, reused: chunks.count - missing.count, seconds: doc.duration,
                         renderSeconds: (Date().timeIntervalSince(t0) * 10).rounded() / 10, stageSeconds: stages.value, lufs: (voice.lufs * 10).rounded() / 10,
                         truePeak: voice.truePeak.map { ($0 * 10).rounded() / 10 })
  }

  /// Builds the edit's stereo voice samples directly in memory so `join` can encode AAC without a disk roundtrip.
  static func buildVoiceSamples(_ doc: EditDocument, media: [String: URL], stages: StageSum) async throws -> (left: [Float], right: [Float], lufs: Double, truePeak: Double?) {
    let ta = Date()
    let r = Renderer(doc, media: media)
    let voice = try await VoiceBuilder(doc: doc, asset: { try r.asset($0) }).build()
    stages.add(["voiceBuild": Date().timeIntervalSince(ta)])
    return (voice.samples, voice.right, voice.lufs, voice.truePeak)
  }

  /// The edit's voice (VoiceBuilder), as the file of samples the join encodes under the video; returns its loudness.
  static func buildVoice(_ doc: EditDocument, media: [String: URL], to url: URL, stages: StageSum) async throws -> Double {
    var ta = Date()
    let r = Renderer(doc, media: media)
    let voice = try await VoiceBuilder(doc: doc, asset: { try r.asset($0) }).build()
    stages.add(["voiceBuild": Date().timeIntervalSince(ta)]); ta = Date()
    try writeVoice(voice.samples, right: voice.right, to: url)
    stages.add(["voiceWrite": Date().timeIntervalSince(ta)])
    return voice.lufs
  }

  /// Stereo AAC (192 kb/s) from the voice: `mono` on the left, `right` on the right (nil: dual mono).
  static func writeAAC(_ mono: [Float], right: [Float]? = nil, to url: URL) async throws {
    try? FileManager.default.removeItem(at: url)
    let w = try AVAssetWriter(outputURL: url, fileType: .m4a)
    let a = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000,
                                                                   AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 192_000])
    a.expectsMediaDataInRealTime = false
    w.add(a)
    guard w.startWriting() else { throw w.error ?? RenderError("voice writer failed") }
    w.startSession(atSourceTime: .zero)
    let feeder = PCMFeeder(left: mono, right: right, input: a)
    do {
      while !feeder.done {
        // a writer that failed on its own (a full disk) takes no more: say why rather than wait on it for ever
        if w.status == .failed { throw w.error ?? RenderError("voice writer failed") }
        feeder.feed(until: .infinity)
        if let e = feeder.error { throw w.error ?? RenderError("voice: \(e)") }   // (the writer's own error says why)
        if !feeder.done { try await Task.sleep(nanoseconds: 1_000_000) }
      }
    } catch {
      if w.status == .writing { w.cancelWriting() }
      throw error
    }
    await w.finishWriting()
    if w.status != .completed { throw w.error ?? RenderError("voice writer status \(w.status.rawValue)") }
  }

  /// The voice as it is, 32-bit floats at 48 kHz, left and right one after the other, for the join to encode once, into
  /// the saved file.
  static func writeVoice(_ left: [Float], right: [Float], to url: URL) throws {
    let n = min(left.count, right.count)
    var data = Data(count: n * 2 * MemoryLayout<Float>.size)
    data.withUnsafeMutableBytes { raw in
      let dst = raw.bindMemory(to: Float.self)
      for i in 0..<n {
        dst[2 * i] = left[i]
        dst[2 * i + 1] = right[i]
      }
    }
    try data.write(to: url)
  }

  /// `writeVoice`'s file: its left and its right, read straight from the mapped bytes without an extra interleaved copy.
  static func readVoice(_ url: URL) throws -> (left: [Float], right: [Float]) {
    let d = try Data(contentsOf: url, options: .alwaysMapped)
    return d.withUnsafeBytes { raw in
      let both = raw.bindMemory(to: Float.self)
      let n = both.count / 2
      var left = [Float](repeating: 0, count: n), right = [Float](repeating: 0, count: n)
      for i in 0..<n { left[i] = both[2 * i]; right[i] = both[2 * i + 1] }
      return (left, right)
    }
  }

  /// Concatenates video chunks (exactly `frames` each), their frames copied as they are, and encodes the voice under them
  /// (stereo AAC, 192 kb/s, as `writeAAC`). The voice is encoded here, into the saved file, rather than copied in from an
  /// AAC file of its own: a copied AAC track loses where its sound starts (the encoder's 2112 samples of lead-in, which
  /// the sound track's edit list says to skip), and players other than Apple's then play the sound 44 ms late.
  static func join(chunks: [(frames: Int, url: URL)], fps: Int, voice: URL, to out: URL) async throws {
    let (mono, right) = try readVoice(voice)
    try await join(chunks: chunks, fps: fps, left: mono, right: right, to: out)
  }

  static func join(chunks: [(frames: Int, url: URL)], fps: Int, left: [Float], right: [Float], to out: URL) async throws {
    var loaded = [ChunkFeeder.Part?](repeating: nil, count: chunks.count)
    try await withThrowingTaskGroup(of: (Int, ChunkFeeder.Part).self) { group in
      for (idx, c) in chunks.enumerated() {
        group.addTask {
          let asset = AVURLAsset(url: c.url)
          guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw RenderError("chunk has no video: \(c.url.lastPathComponent)")
          }
          return (idx, ChunkFeeder.Part(asset: asset, track: track, length: CMTime(value: CMTimeValue(c.frames), timescale: CMTimeScale(fps))))
        }
      }
      for try await (idx, part) in group { loaded[idx] = part }
    }
    let parts = loaded.compactMap { $0 }
    guard let first = parts.first else { throw RenderError("no chunks to join") }
    let hint = try await first.track.load(.formatDescriptions).first
    let length = parts.reduce(CMTime.zero) { $0 + $1.length }
    // the sound stops with the picture
    var mono = left, right = right
    let most = chunks.reduce(0) { $0 + $1.frames } * 48_000 / max(fps, 1)
    if mono.count > most { mono.removeLast(mono.count - most); right.removeLast(right.count - most) }

    try? FileManager.default.removeItem(at: out)
    let w = try AVAssetWriter(outputURL: out, fileType: .mp4)
    let v = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: hint)
    v.expectsMediaDataInRealTime = false
    w.add(v)
    var a: AVAssetWriterInput?
    if !mono.isEmpty {
      let i = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000,
                                                                     AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 192_000])
      i.expectsMediaDataInRealTime = false
      w.add(i); a = i
    }
    guard w.startWriting() else { throw w.error ?? RenderError("join writer failed") }
    w.startSession(atSourceTime: .zero)
    // picture and sound fed side by side: the writer holds one back while the other is behind
    let picture = ChunkFeeder(parts: parts, input: v)
    let sound = a.map { PCMFeeder(left: mono, right: right, input: $0) }
    do {
      while !picture.done || sound?.done == false {
        try Task.checkCancellation()
        if w.status == .failed { throw w.error ?? RenderError("join writer failed") }
        let before = (picture.appended, sound?.pos ?? 0)
        try picture.feed()
        sound?.feed(until: .infinity)
        if let e = sound?.error { throw w.error ?? RenderError("join: \(e)") }
        if (picture.appended, sound?.pos ?? 0) == before { try await Task.sleep(nanoseconds: 200_000) }
      }
    } catch {
      // (a writer that failed on its own, a full disk, says why better than the frame it didn't take)
      let why = w.status == .failed ? w.error ?? error : error
      if w.status == .writing { w.cancelWriting() }
      try? FileManager.default.removeItem(at: out)
      throw why
    }
    w.endSession(atSourceTime: length)
    await w.finishWriting()
    if w.status != .completed { try? FileManager.default.removeItem(at: out); throw w.error ?? RenderError("join writer status \(w.status.rawValue)") }
  }
}

/// The join's picture: each chunk's frames as they are (not decoded), one chunk after the next, each moved to where its
/// chunk starts and only its first `length` of them.
final class ChunkFeeder {
  struct Part { let asset: AVAsset; let track: AVAssetTrack; let length: CMTime }
  let parts: [Part]
  let input: AVAssetWriterInput
  private var next = 0, start = CMTime.zero
  private var reader: AVAssetReader?, output: AVAssetReaderTrackOutput?
  private(set) var appended = 0
  private(set) var done = false

  init(parts: [Part], input: AVAssetWriterInput) { self.parts = parts; self.input = input }

  func feed() throws {
    while !done && input.isReadyForMoreMediaData {
      guard let output, let reader else {
        guard next < parts.count else { done = true; input.markAsFinished(); return }
        let r = try AVAssetReader(asset: parts[next].asset)
        r.timeRange = CMTimeRange(start: .zero, duration: parts[next].length)
        let o = AVAssetReaderTrackOutput(track: parts[next].track, outputSettings: nil)
        o.alwaysCopiesSampleData = false
        r.add(o)
        guard r.startReading() else { throw r.error ?? RenderError("chunk unreadable") }
        self.reader = r; self.output = o
        continue
      }
      guard let b = output.copyNextSampleBuffer() else {
        if reader.status == .failed { throw reader.error ?? RenderError("chunk read failed") }
        start = start + parts[next].length; next += 1
        self.reader = nil; self.output = nil
        continue
      }
      guard CMSampleBufferGetNumSamples(b) > 0, CMSampleBufferGetPresentationTimeStamp(b) < parts[next].length else { continue }
      guard input.append(try Self.moved(b, by: start)) else { throw RenderError("join: a frame wasn't taken") }
      appended += 1
    }
  }

  static func moved(_ b: CMSampleBuffer, by t: CMTime) throws -> CMSampleBuffer {
    guard t != .zero else { return b }
    var n: CMItemCount = 0
    CMSampleBufferGetSampleTimingInfoArray(b, entryCount: 0, arrayToFill: nil, entriesNeededOut: &n)
    var info = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(), count: n)
    CMSampleBufferGetSampleTimingInfoArray(b, entryCount: n, arrayToFill: &info, entriesNeededOut: &n)
    for k in info.indices {
      if info[k].presentationTimeStamp.isValid { info[k].presentationTimeStamp = info[k].presentationTimeStamp + t }
      if info[k].decodeTimeStamp.isValid { info[k].decodeTimeStamp = info[k].decodeTimeStamp + t }
    }
    var out: CMSampleBuffer?
    let status = CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: b, sampleTimingEntryCount: n, sampleTimingArray: &info, sampleBufferOut: &out)
    guard status == noErr, let out else { throw RenderError("join: frame timing \(status)") }
    return out
  }
}

final class Counter: @unchecked Sendable {
  private let lock = NSLock(); private var v = 0
  func add(_ n: Int) -> Int { lock.lock(); defer { lock.unlock() }; v += n; return v }
}

final class StageSum: @unchecked Sendable {
  private let lock = NSLock(); private var v: [String: Double] = [:]
  func add(_ s: [String: Double]) { lock.lock(); for (k, x) in s { v[k, default: 0] += x }; lock.unlock() }
  var value: [String: Double] { lock.lock(); defer { lock.unlock() }; return v.mapValues { ($0 * 10).rounded() / 10 } }
}

/// The reversed copies a chunked render made in the temporary folder, deleted when it ends (done or failed).
/// The first failure of a render claims the report; the rest (the other workers, stopped by it) don't.
final class FirstFailure: @unchecked Sendable {
  private let lock = NSLock()
  private var taken = false
  func claim() -> Bool { lock.lock(); defer { lock.unlock() }; if taken { return false }; taken = true; return true }
}

final class MadeCopies: @unchecked Sendable {
  private var urls: [URL] = []
  private let lock = NSLock()
  func add(_ u: URL) { lock.lock(); urls.append(u); lock.unlock() }
  func remove() { lock.lock(); let all = urls; urls = []; lock.unlock(); for u in all { try? FileManager.default.removeItem(at: u) } }
}
