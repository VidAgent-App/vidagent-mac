// A video filled from a template, in the editor: every piece and overlay that came from a slot carries `slot`, so
// the slots can be listed with the pieces of each, and the footage of one slot at a time swapped or slid, wherever the
// full editor has since split, moved or duplicated its pieces. And a filled template put at the very start of an open video.
import Foundation
import CoreGraphics

extension TimelineCut {
  /// One slot of the template a video was filled from, as the video has it now.
  public struct TemplateSlot: Identifiable, Equatable, Sendable {
    public var number: Int
    public var id: Int { number }
    public var pieces: [Int]
    public var overlays: [Int]
    public var clip: String
    public var photo: Bool
    public var from: Double
    public var seconds: Double
    public var start: Double
    public var footage: Double
  }

  /// What a slot is filled with: a clip of the video's media.
  public struct SlotFootage: Equatable, Sendable {
    public var clip: String
    public var photo: Bool
    public var start: Double
    public var length: Double?
    public var frame: CGSize?
    public init(clip: String, photo: Bool, start: Double = 0, length: Double? = nil, frame: CGSize? = nil) {
      self.clip = clip; self.photo = photo; self.start = start; self.length = length; self.frame = frame
    }
  }

  /// The slots of the template this video was filled from, by number; empty for a video that wasn't.
  public var templateSlots: [TemplateSlot] {
    var byNumber: [Int: (pieces: [Int], overlays: [Int])] = [:]
    for (i, p) in pieces.enumerated() { if let n = p.slot, !p.isGap { byNumber[n, default: ([], [])].pieces.append(i) } }
    for (j, o) in clipOverlays.enumerated() { if let n = o.slot { byNumber[n, default: ([], [])].overlays.append(j) } }
    let st = starts
    return byNumber.keys.sorted().map { n in
      let (ps, os) = byNumber[n]!
      let froms = ps.map { st[$0] } + os.map { clipOverlays[$0].from }
      let tos = ps.map { st[$0] + pieces[$0].length } + os.map { clipOverlays[$0].to }
      let a = (ps.map { pieces[$0].a } + os.map { clipOverlays[$0].a }).min() ?? 0
      let b = (ps.map { pieces[$0].b } + os.map { clipOverlays[$0].b }).max() ?? 0
      let from = froms.min() ?? 0
      return TemplateSlot(number: n, pieces: ps, overlays: os, clip: ps.first.map { pieces[$0].clip } ?? os.first.map { clipOverlays[$0].clip } ?? "",
                          photo: ps.first.map { pieces[$0].photo } ?? os.first.map { clipOverlays[$0].photo } ?? false,
                          from: from, seconds: Self.round((tos.max() ?? from) - from), start: a, footage: Self.round(b - a))
    }
  }

  /// Swaps one template slot's footage across all its pieces and overlays.
  @discardableResult
  public mutating func replaceSlot(_ number: Int, with new: SlotFootage, was: CGSize? = nil) -> Bool {
    guard let slot = templateSlots.first(where: { $0.number == number }) else { return false }
    var start = 0.0
    if !new.photo {
      if let length = new.length {
        guard length >= slot.footage - VideoTemplate.slack else { return false }
        sourceLength[new.clip] = length
        start = min(max(0, new.start.isFinite ? new.start : 0), max(0, length - slot.footage))
      } else { start = max(0, new.start.isFinite ? new.start : 0) }
    }
    let st = starts, output = CGSize(width: shape.width, height: shape.height)
    let old = Set(slot.pieces.map { pieces[$0].clip } + slot.overlays.map { clipOverlays[$0].clip })
    for i in slot.pieces {
      var p = pieces[i]
      let wasPhoto = p.photo, length = p.length, map = p.footageMap(), into = Self.round(st[i] - slot.from)
      let fitted = p.crop.flatMap { c in was.flatMap { w in new.frame.map { VideoTemplate.refit(c.cg, from: w, to: $0) } } }
      p.clip = new.clip; p.photo = new.photo
      Self.forget(&p)
      if new.photo {
        p.keyframes = Keyframes.tidy(p.keyframes.map { k in
          var k = k; k.t = Self.round(into + min(length, max(0, wasPhoto ? k.t - p.a : map.timeline(k.t)))); return k
        })
        p.a = into; p.b = Self.round(into + length)
        p.speed = 1; p.changePitch = false; p.curve = nil; p.velocity = nil; p.smooth = nil; p.motionBlur = nil; p.reversed = false
        p.voiceFilter = nil; p.gainDb = nil; p.normalizeDb = nil; p.channelMode = nil
        if !wasPhoto { p.pushIn = 0 }
        p.crop = (fitted ?? (wasPhoto ? nil : new.frame.map { Framing.centred($0, aspect: output.width / max(1, output.height)) })).map(EditDocument.Rect.init)
      } else {
        let a = Self.footage(start + (p.a - slot.start), p.speed), shift = a - p.a
        p.keyframes = Keyframes.tidy(p.keyframes.map { k in var k = k; k.t = Self.micro(k.t + shift); return k })
        p.b = Self.footage(a + (p.b - p.a), p.speed); p.a = a
        if wasPhoto { p.pushIn = nil }
        p.crop = fitted.map(EditDocument.Rect.init)
      }
      pieces[i] = p
    }
    for j in slot.overlays {
      var o = clipOverlays[j]
      let wasPhoto = o.photo, length = o.length
      let shown = o.crop?.cg ?? was.map { CGRect(origin: .zero, size: $0) }
      let times = o.keyframes.map { wasPhoto ? $0.t : o.timeline(of: $0.t) - o.from }
      o.clip = new.clip; o.photo = new.photo
      o.reframe = nil; o.beatMarks = nil; o.chroma = nil; o.frozen = nil; o.normalizeDb = nil; o.channelMode = nil
      o.keyframes = o.keyframes.map { k in var k = k; k.chroma = nil; return k }
      if var q = o.quality { q.stabilize = nil; q.deflicker = nil; q.motion = nil; q.spin = nil; q.light = nil; o.quality = q.isEmpty ? nil : q }
      if let b = o.background { o.background = Self.forgetStrokes(b) }
      if new.photo {
        o.keyframes = Keyframes.tidy(zip(o.keyframes, times).map { k, t in var k = k; k.t = Self.round(min(length, max(0, t))); return k })
        o.a = 0; o.b = Self.round(length)
        o.speed = 1; o.curve = nil; o.velocity = nil; o.smooth = nil; o.reversed = false; o.changePitch = false; o.voiceFilter = nil
        o.motionBlur = nil; o.gainDb = nil; o.preMuteGainDb = nil
      } else {
        let a = Self.footage(start + (o.a - slot.start), o.speed), shift = a - o.a
        o.keyframes = Keyframes.tidy(o.keyframes.map { k in var k = k; k.t = Self.micro(k.t + shift); return k })
        o.b = Self.footage(a + (o.b - o.a), o.speed); o.a = a
      }
      if let shown, let was, let to = new.frame {
        let fitted = VideoTemplate.refit(shown, from: was, to: to)
        o.crop = VideoTemplate.whole(fitted, of: to) ? nil : EditDocument.Rect(fitted)
      } else { o.crop = nil }
      clipOverlays[j] = o
    }
    for clip in old { moveVoice(from: clip, to: new.clip, photo: new.photo) }
    return true
  }

  /// Slides one template slot's footage to start at `start`.
  @discardableResult
  public mutating func retrimSlot(_ number: Int, to start: Double) -> Bool {
    guard let slot = templateSlots.first(where: { $0.number == number }), !slot.photo, start.isFinite else { return false }
    let limit = sourceLength[slot.clip].map { max(0, $0 - slot.footage) } ?? .infinity
    let by = min(max(0, start), limit) - slot.start
    guard abs(by) > 0.0005 else { return false }
    for i in slot.pieces where !pieces[i].photo {
      let p = pieces[i]
      pieces[i].a = Self.footage(p.a + by, p.speed); pieces[i].b = Self.footage(p.b + by, p.speed)
      pieces[i].keyframes = Keyframes.tidy(p.keyframes.map { k in var k = k; k.t = Self.micro(k.t + by); return k })
      pieces[i].beatMarks = nil; pieces[i].reframe = nil
    }
    for j in slot.overlays where !clipOverlays[j].photo {
      let o = clipOverlays[j]
      clipOverlays[j].a = Self.footage(o.a + by, o.speed); clipOverlays[j].b = Self.footage(o.b + by, o.speed)
      clipOverlays[j].keyframes = Keyframes.tidy(o.keyframes.map { k in var k = k; k.t = Self.micro(k.t + by); return k })
      clipOverlays[j].beatMarks = nil; clipOverlays[j].reframe = nil
    }
    return true
  }

  /// A piece without what was only true of the footage it showed (as VideoTemplate.clean takes it off a slot).
  private static func forget(_ p: inout Piece) {
    p.reframe = nil; p.ownCrop = nil; p.beatMarks = nil; p.normalizeDb = nil; p.channelMode = nil; p.chroma = nil; p.frozen = nil
    p.keyframes = p.keyframes.map { k in var k = k; k.chroma = nil; return k }
    if var q = p.quality { q.stabilize = nil; q.deflicker = nil; q.motion = nil; q.spin = nil; q.light = nil; p.quality = q.isEmpty ? nil : q }
    if let b = p.background { p.background = forgetStrokes(b) }
    if let c = p.changeBG, p.ground?.image == c.image { p.ground = c.ground }   // (a made background was the old picture's)
    p.changeBG = nil
    p.key = FootageKey()
  }
  /// A cut-out as another clip takes it: cut out on the device as it's drawn, without the strokes painted on the old
  /// one; nil for Custom removal, which is nothing but its strokes.
  private static func forgetStrokes(_ b: EditDocument.ClipBackground) -> EditDocument.ClipBackground? {
    guard b.cutout != "custom" else { return nil }
    var b = b
    b.strokes = nil; b.cutout = nil
    return b
  }

  // MARK: a template put into an open video

  /// What `insertTemplate` added, by the items' tokens: what a block named "Templates" holds (the Mac's Compound Clip).
  public struct TemplateInsert: Equatable, Sendable {
    public var pieces: Set<UUID> = []
    public var clipOverlays: Set<UUID> = []
    public var texts: Set<UUID> = []
    public var tracks: Set<UUID> = []
    public var stickers: Set<UUID> = []
    /// How long it is: how much later everything that was there now plays.
    public var seconds = 0.0
  }

  /// A filled template put at the very start of the video: its clips before the video's own, and its texts, stickers,
  /// overlay clips, effects, filters and sounds at their times over them. Everything that was there plays as it did,
  /// that much later. `filled`: the template's edit filled (VideoTemplate.fill), `photos` and `sourceLength` its
  /// clips'. It comes in as ordinary pieces, each editable; the tokens handed back are what a block holding them all
  /// groups. Nil when it has no clips. What only an AI's edit has (camera moves, cutaways, frames, graphics blocks)
  /// isn't on the editor's lanes and doesn't come along.
  public mutating func insertTemplate(_ filled: [String: Any], photos: Set<String>, sourceLength lengths: [String: Double]) -> TemplateInsert? {
    var t = TimelineCut(edit: filled, photos: photos, sourceLength: lengths)
    guard !t.pieces.isEmpty else { return nil }
    // laid out for this video's shape (a 9:16 template into a 16:9 video)
    if t.shape != shape { _ = t.setShape(shape) }
    let d = Self.round(t.duration)
    guard d >= Self.shortest else { return nil }
    var added = TemplateInsert(seconds: d)

    // what's there plays that much later
    for i in texts.indices {
      if texts[i].lasting == true { texts[i].to = Self.round(texts[i].to + d); continue }   // (the whole video, still)
      texts[i].from = Self.round(texts[i].from + d); texts[i].to = Self.round(texts[i].to + d)
    }
    for i in overlays.indices { overlays[i].from = Self.round(overlays[i].from + d); overlays[i].to = Self.round(overlays[i].to + d) }
    for i in clipOverlays.indices { clipOverlays[i].from = Self.round(clipOverlays[i].from + d) }
    for i in tracks.indices { tracks[i].from = Self.round(tracks[i].from + d); tracks[i].to = Self.round(tracks[i].to + d) }
    for i in creatorEffects.indices { creatorEffects[i].from = Self.round(creatorEffects[i].from + d); creatorEffects[i].to = Self.round(creatorEffects[i].to + d) }
    for i in filterBlocks.indices { filterBlocks[i].from = Self.round(filterBlocks[i].from + d); filterBlocks[i].to = Self.round(filterBlocks[i].to + d) }

    // its slots numbered on from the video's own (a video filled from a template has 1, 2, 3… already), so Replace and
    // Trim on one never reach the other's pieces
    let after = (pieces.compactMap(\.slot) + clipOverlays.compactMap(\.slot)).max() ?? 0
    // its clips, each a piece of its own (told apart from the video's own pieces of the same clip, as a pasted one is)
    let mark = UUID()
    var first: [Piece] = []
    for p in t.pieces {
      var p = p
      if p.origin != nil, p.lookOrigin == nil, p.gradeRest == nil { p.gradeRest = p.origin.flatMap { t.pieceGrades.rest[$0] } }
      p.origin = nil; p.lookOrigin = nil; p.transitionOrigin = nil; p.pasted = mark; p.token = ItemToken()
      p.slot = p.slot.map { $0 + after }
      if t.muteClips, !p.photo { p.gainDb = Self.muted }
      added.pieces.insert(p.token.id)
      first.append(p)
    }
    if !first.isEmpty { first[0].transition = nil }
    pieces.insert(contentsOf: first, at: 0)
    for (clip, length) in t.sourceLength where sourceLength[clip] == nil { sourceLength[clip] = length }
    takeVoice(of: t)

    // and what plays over them, kept inside its length
    for x in t.texts where x.from < d - 0.0005 {
      var x = x
      x.origin = nil; x.token = ItemToken(); x.to = min(x.to, d)
      added.texts.insert(x.token.id)
      texts.append(x)
    }
    for x in t.overlays where x.from < d - 0.0005 {
      var x = x
      x.origin = nil; x.token = ItemToken(); x.to = min(x.to, d)
      added.stickers.insert(x.token.id)
      overlays.append(x)
    }
    var tag = (clipOverlays.map(\.tag.value).max() ?? -1) + 1
    for x in t.clipOverlays where x.from < d - 0.0005 {
      var x = x
      x.origin = nil; x.token = ItemToken(); x.tag = ClipOverlayTag(tag); tag += 1
      x.slot = x.slot.map { $0 + after }
      // (one that ran on past its clips ends with them: a photo, or a video at one speed, cut there)
      if x.to > d + 0.0005, !x.timed { x.b = Self.footage(x.a + (d - x.from) * x.speed, x.speed) }
      added.clipOverlays.insert(x.token.id)
      clipOverlays.append(x)
    }
    for x in t.tracks where x.from < d - 0.0005 {
      var x = x
      x.origin = nil; x.token = ItemToken(); x.to = min(x.to, d)
      guard x.to - x.from >= 0.02 else { continue }
      added.tracks.insert(x.token.id)
      tracks.append(x)
    }
    for e in t.creatorEffects where e.from < d - 0.0005 {
      var e = e
      e.to = min(e.to, d)
      creatorEffects.append(e)
    }
    // its own look over its own clips: the edit's grade as a filter under its filter blocks
    var blocks: [EditDocument.FilterBlock] = []
    if let look = t.pieceGrades.edit.flatMap({ try? JSONDecoder().decode(EditDocument.Grade.self, from: Data($0.utf8)) }) {
      blocks.append(EditDocument.FilterBlock(from: 0, to: d, kind: "adjust", name: "Templates", grade: look))
    }
    for b in t.filterBlocks where b.from < d - 0.0005 {
      var b = b
      b.to = min(b.to, d)
      blocks.append(b)
    }
    filterBlocks.append(contentsOf: blocks)
    return added
  }
}
