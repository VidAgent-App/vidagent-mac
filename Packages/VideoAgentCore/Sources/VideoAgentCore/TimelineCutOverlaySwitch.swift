// Overlay and Maintrack: Overlay on a main-track clip lifts the clip off the main track onto the overlay lane at
// the same moment, and the main track closes up behind it; Maintrack on an overlay puts it back on the main track.
// Each is one undo step.
// - It looks the same on the frame: the overlay's box is where the clip's picture was (the part of its picture it showed,
//   its place, size, turn and mirror), so a still frozen from a clip lands exactly over the clip. Back on the main track,
//   its box becomes the clip's Transform.
// - It keeps what an overlay can hold: its footage and speed (its curve or velocity effect too), volume, Adjust, its
//   screens and filter (and the rest of its grade, which an AI may have written, and the edit's own look under it,
//   which the main track draws every clip with and the overlay lane doesn't), crop, Mask, Remove BG,
//   Chroma key, Opacity and Animations. What an overlay can't hold yet is left off, and the editor says what
//   (leftOffOverlay): overlayFields says what each of a piece's fields does, field by field, and mainTrackFields an
//   overlay's.
// - Where it lands: the overlay where the clip started, all of it, on the first row with room there (as a new overlay);
//   the last clip, or any clip longer than what's after it, runs past the main track's end and the video stays as long.
//   Back on the main track it goes where it came from while it and the main track haven't changed since, otherwise in at
//   the cut nearest its start.
// - What else is on the timeline: what sat on the lifted clip (a text, a sticker, an effect, another overlay, a sound
//   effect) stays where it was, with the overlay; what's after it comes up with its footage as the main track closes up.
//   The edit's own items that only the AI places (B-roll, its blocks) go with the clip's footage, as a delete takes them.
//   Music and a voice-over stay where they are; the clip's own extracted sound moves with the overlay (and is cut where
//   the overlay is). Put back, the footage after its cut moves along, as a clip added there moves it.
// - Not when it's the only clip on the main track, or when as many overlays as can show at once already do there.
import CoreGraphics
import Foundation

extension TimelineCut {
  /// What a clip lifted onto the overlay lane does with each field a piece can carry in the saved edit: every field has a
  /// decision, and a core test fails when a field is added without one. (The same kinds of decision as a still's:
  /// StillField.)
  public static let overlayFields: [String: StillField] = [
    "clip": .carried, "in": .carried,
    "out": .adjusted("all of its footage, to the thousandth of a second it shows for (an overlay plays as fast as a clip)"),
    "speed": .adjusted("its own; a reversed clip's velocity effect's average, so it lasts as long"),
    "gainDb": .carried, "grade": .carried, "exit": .carried,
    "normalizeDb": .carried,
    "combo": .carried,                                              // Animations › Combo: the same one over its whole length, about its own middle
    "enter": .carried,
    "mask": .adjusted("its shape and Invert, its numbers as its first frame has them; its keyframes' masks move it on the lane as on the main track"),
    "background": .carried,                                         // its Remove BG: the same cut-out, what it took away now showing the picture under it
    "crop": .adjusted("the part of its picture it showed: its crop, the centred crop of the frame's shape a video shows with none, or its Auto reframe's at its first frame; a photo with none shows whole"),
    "transform": .adjusted("its place, size, turn and mirror on the frame become the overlay's box"),
    "opacity": .carried,
    "keyframes": .adjusted("on the same moments of its footage, each value in the overlay's own terms: its middle, size and turn on the frame; their Chroma key's sliders and their Mask's numbers as they are; their Adjust and filter strength carried for Maintrack, the overlay drawn with those of its first frame (an overlay's Adjust isn't keyframed yet)"),
    "changePitch": .carried,
    "voiceFilter": .carried,
    "curve": .adjusted("its speed curve along its footage; a reversed clip's velocity effect's is left off with it"),
    "velocity": .adjusted("its velocity effect, its beats and its look on each; a reversed clip's is left off (its beats are counted along footage played backwards, and an overlay plays forwards): it plays at their average speed"),
    "smooth": .adjusted("its own; with none, Better quality when its Video quality had Optical flow, which makes the same frames"),
    "tilt": .carried,
    "quality": .adjusted("its Video quality, steadying and sharpening its whole picture before its crop; its Optical flow goes up as Smooth slow-mo's Better quality, which makes the same frames (an overlay's Video quality has no Optical flow); a photo's, what works on one picture (Enhance quality, Reduce image noise, Super resolution), as its panel offers"),
    "pushIn": .dropped("an overlay photo holds still"),
    "ground": .dropped("round an overlay is the video under it"),
    "chroma": .carried,
    "changeBG": .dropped("Change BG's picture goes behind a photo on the main track"),
    "beatMarks": .carried,
    "reverse": .adjusted("its Reverse, at one speed; a reversed clip with a curve or a velocity effect goes up forwards, and that's said"),
    "reframe": .adjusted("its Auto reframe, the same path, its box the edit's shape; with Crop's Rotate too (an overlay's box never has both), left off and named"),
    "ownCrop": .dropped("the overlay's crop is what it showed"),
    "motionBlur": .carried,
    "frozen": .carried,                                             // a Freeze's still: an HDR save draws it from its clip there, on the lane too
    "disabled": .carried,                                           // Deactivate clip: still hidden and muted up on the lane
    "channelMode": .adjusted("its Channels, on a video's sound; a photo has none"),
    "highlights": .dropped("a photo piece's marks stay with its own place in the edit; an overlay photo draws marks of its own (a freeze moved onto the lane), but a lifted clip's aren't carried up yet"),
  ]

  /// What an overlay put back on the main track does with each of its fields (EditDocument.ClipOverlay): every
  /// field has a decision, as overlayFields.
  public static let mainTrackFields: [String: StillField] = [
    "clip": .carried, "in": .carried, "out": .carried, "speed": .carried, "gainDb": .carried, "opacity": .carried,
    "normalizeDb": .carried,
    "curve": .carried,                                              // Speed › Curve: the same curve along the same footage
    "velocity": .carried,                                           // Speed › Velocity effects: the same beats and look
    "smooth": .carried,                                             // Smooth slow-mo: the same way of making its in-between frames
    "grade": .carried, "enter": .carried, "exit": .carried, "combo": .carried, "mask": .carried,
    "background": .carried,                                         // its Remove BG: the same cut-out, on the colour the look says (black with none)
    "chroma": .carried,
    "frozen": .carried,                                             // a Freeze's still lifted and put back: still drawn from its clip in an HDR save
    "quality": .adjusted("its Video quality, steadying and sharpening the framed picture as a clip's does"),
    "tilt": .carried,                                               // Crop's Rotate: the same turn inside the same crop
    "changePitch": .carried,                                        // Change audio pitch: its pitch following its speed
    "voiceFilter": .carried,
    "motionBlur": .carried,                                         // Motion blur: the same smear on its footage
    "beatMarks": .carried,                                          // Beats: the same marks on the same footage
    "reverse": .carried,                                            // Reverse: the same footage backwards
    "reframe": .adjusted("its Auto reframe, while its box is the edit's shape (a clip's follows the person in the edit's shape); another shape is left off and said"),
    "id": .dropped("a clip on the main track isn't named; the effects on the overlay alone play on the main video there"),
    "from": .own,                                                   // it goes in at the cut nearest its start
    "x": .adjusted("its box becomes its Transform: placed where it was"),
    "y": .adjusted("its box becomes its Transform: placed where it was"),
    "size": .adjusted("its box becomes its Transform: as big as it was"),
    "rotate": .adjusted("its box becomes its Transform: turned as it was"),
    "flipX": .adjusted("its box becomes its Transform: mirrored as it was"),
    "crop": .adjusted("a video with none shows all of its picture, as it did, with the frame round it"),
    "keyframes": .adjusted("on the same moments of its footage, each value as its Transform's: edit pixels from where it sits, its size, its turn; their Chroma key's sliders and Mask's numbers as they are"),
    "blend": .dropped("the main track has no Blend"),
    "layer": .dropped("a clip on the main track is drawn under everything over it (Arrange layers' place is the lane's)"),
    "preMuteGainDb": .dropped("a piece on the main track keeps no volume to come back to: it comes down at the volume it has"),
    "transition": .adjusted("the transition into it from the overlay before it becomes the one at the cut it goes in at (none beside a gap), as long as that cut allows"),
    "disabled": .carried,                                           // Deactivate clip: still hidden and muted back on the main track
    "channelMode": .adjusted("its Channels, on a video's sound; a photo has none"),
    "highlights": .dropped("an overlay photo's marks (a freeze moved onto the lane) stay with its own place in the edit: they aren't put back on the main track's photo yet"),
    "border": .dropped("overlay-only decorative border"),
    "shadow": .dropped("overlay-only drop shadow"),
    "backing": .dropped("overlay-only backing"),
    "glass": .dropped("overlay-only glass frame"),
    "innerZoom": .dropped("overlay-only inner zoom"),
    "trail": .dropped("overlay-only motion trail"),
    "sticker": .dropped("overlay-only sticker flag"),
    "under": .dropped("overlay-only depth placement"),
  ]

  /// What piece i has that an overlay can't hold yet and that shows or is heard, by the names its tools and panels give
  /// them: what Overlay leaves off, for the editor to say. Empty for none.
  public func leftOffOverlay(_ i: Int) -> [String] {
    guard pieces.indices.contains(i) else { return [] }
    let p = pieces[i]
    var out: [String] = []
    if p.velocity != nil && p.reversed { out.append("Velocity") }   // (its beats are along footage played backwards)
    // (an overlay plays backwards at one speed up to 10x: a curved or faster clip goes up forwards)
    if p.reversed && !p.photo && (p.curve != nil || (p.velocity == nil && p.length > 0 && (p.b - p.a) / p.length > 10)) { out.append("Reverse") }
    if p.reframe != nil && !p.photo && p.tilt != 0 { out.append("Auto reframe") }   // (an overlay's never turns inside its box)
    // (an overlay photo's Video quality is what works on one picture, as a main-track photo's panel offers: its
    // Stabilize or Remove flickers, which the AI could write there, would be left off)
    if p.photo, let q = p.quality, (q.stabilize ?? 0) > 0 || (q.deflicker ?? 0) > 0 || (q.flow ?? 0) > 0 { out.append("Video quality") }
    if p.changeBG != nil { out.append("Change BG") }
    if p.ground != nil { out.append("Background") }
    if p.photo && p.pushIn == nil { out.append("Slow zoom") }             // (the AI's push-in on a photo it placed)
    if i > 0 && p.transition != nil { out.append("Transition") }          // (the one into it: its cut goes)
    if let e = p.ownEffect, !EditDocument.CreatorEffect.playsOnAnOverlay(e.kind) { out.append("Effects") }
    return out
  }

  /// What overlay j has that the main track can't hold (its Blend), by its tool's name; empty for none.
  public func leftOffMainTrack(_ j: Int) -> [String] {
    guard clipOverlays.indices.contains(j) else { return [] }
    return (clipOverlays[j].blend == nil ? [] : ["Blend"])
      + (clipOverlays[j].reframed && !reframeGoesDown(j) ? ["Auto reframe"] : [])
  }

  /// Whether overlay j's Auto reframe can go down with it: its box is the edit's shape (within 1 %), as a clip's Auto
  /// reframe's crop is.
  func reframeGoesDown(_ j: Int) -> Bool {
    guard clipOverlays.indices.contains(j) else { return false }
    return Self.reframeFits(clipOverlays[j], shape: shape)
  }
  static func reframeFits(_ o: ClipOverlayItem, shape: Shape) -> Bool {
    guard o.reframed, let c = o.crop, c.w > 0, c.h > 0, shape.width > 0, shape.height > 0 else { return false }
    return abs((c.w / c.h) / (Double(shape.width) / Double(shape.height)) - 1) < 0.01
  }

  /// The rest of piece p's grade (the fields the editor doesn't set), as its JSON: the edit's piece it came from, or
  /// what it was put back with.
  func gradeRest(of p: Piece) -> String? {
    if let o = p.origin { return pieceGrades.rest[o] }
    if let o = p.lookOrigin { return pieceGrades.rest[o] }
    return p.gradeRest
  }

  /// Overlay on piece i: the clip lifted onto the overlay lane where it started, its box where its picture was
  /// (`upright`: the clip's upright pixels, as its crop is measured), keeping what an overlay can hold
  /// (overlayFields), and the main track closed up behind it. The overlay's index; nil, and nothing changed, when it's
  /// the only clip, or as many overlays (or overlay videos) as can show at once already do there (clipOverlaysAtOnce,
  /// clipOverlayVideosAtOnce).
  public mutating func movePieceToOverlay(_ i: Int, upright: CGSize) -> Int? {
    guard pieces.indices.contains(i), pieces.count > 1, upright.width > 0, upright.height > 0 else { return nil }
    let before = self, p = pieces[i], start = starts[i], length = p.length
    var o = Self.lifted(p, upright: upright, shape: shape, gradeRest: gradeRest(of: p), editGrade: pieceGrades.edit)
    o.tag = freshClipOverlayTag
    // its own extracted sound (in step with it alone): it moves with the overlay
    let own = syncedTracks().filter { $0.value == [i] }.keys.map { tracks[$0] }
    let old = pieces
    pieces.remove(at: i)
    // Where it sits: where it started, all of it (its start tidied to the thousandth first: a sum of the clips before
    // it can be a hair under one, 0.7 + 0.1 being 0.7999…, which clipOverlayStretch, rounding a playhead down, would
    // take a thousandth early)
    guard let (from, shown) = clipOverlayStretch(length: o.length, at: Self.round(start)) else { self = before; return nil }
    let shift = from - start, end = start + length
    // what sat on it stays with it, what's after it comes up as the main track closes (a millisecond either way: times
    // are rounded to it, and one at the cut belongs to the clip that starts there)
    soundsFollow(old, map: { t in
      t < start - 0.0005 ? t : t < end - 0.0005 ? Self.round(max(0, t + shift)) : Self.round(t - length)
    })
    o.from = from
    o.lift = LiftMark(place: i, pieces: pieces.count, from: from)
    if o.photo { o.b = shown } else if !o.timed { o.b = min(o.b, Self.footage(o.a + shown * o.speed, o.speed)) }
    // (as far as the overlay goes, when it's shown for less than it was)
    if shift != 0 || shown < length - 1e-9 {
      // (found again by what it is: the sound effects that follow the footage may have gone from among them)
      for t in own {
        guard let k = tracks.firstIndex(of: t) else { continue }
        tracks[k].from = Self.round(t.from + shift); tracks[k].to = Self.round(min(t.to + shift, from + shown))
        if tracks[k].length < Self.shortest - 1e-9 { tracks.remove(at: k) }
      }
    }
    let rowsNow = clipOverlayRows
    clipOverlays.append(o)
    guard clipOverlayFits(clipOverlays.count - 1) else { self = before; return nil }
    let seated = seatClipOverlay(clipOverlays.count - 1, wanting: 0, among: rowsNow + [0])
    // its own effect, the overlay's own now (one that plays on the main video only is left off: leftOffOverlay)
    if let e = p.ownEffect { setClipOverlayOwnEffect(seated, e) }
    return seated
  }

  /// Maintrack on overlay j: it goes back onto the main track where it was lifted from while nothing has moved
  /// since, otherwise at the cut nearest its start, its box becoming the clip's Transform (`upright`: the clip's upright
  /// pixels), keeping what a clip can hold (mainTrackFields). What's on the footage after the cut moves along. The
  /// piece's index; nil, and nothing changed, when it can't. `gapClip` (the desktop's Main Track Magnet off; the gap
  /// still's clip): where a gap on the main track holds all of it at `start` (nil: where the overlay starts), it goes
  /// into that gap instead, which shrinks by its length, and no other clip moves. With no such gap, as without; and with
  /// no `start` given (the menu's Move to Main Track), one going back where it was lifted from goes there. A drop that
  /// names a place fills the gap it named, lifted or not.
  public mutating func moveOverlayToMainTrack(_ j: Int, upright: CGSize, fillingGapWith gapClip: String? = nil, at start: Double? = nil) -> Int? {
    guard clipOverlays.indices.contains(j), upright.width > 0, upright.height > 0 else { return nil }
    let o = clipOverlays[j]
    guard o.length >= Self.shortest - 1e-9 else { return nil }
    let p = Self.putBack(o, upright: upright, shape: shape)
    if let gapClip {
      var goesBack = false
      if let place = o.lift.place, place <= pieces.count, o.lift.pieces == pieces.count, abs(o.lift.from - o.from) < 0.0005 { goesBack = true }
      let want: Double = start ?? o.from
      let gapStarts = starts
      var fit: Int?
      for g in pieces.indices where pieces[g].isGap {
        let gapFrom = gapStarts[g], gapTo = gapFrom + pieces[g].length
        if gapFrom <= want + 0.002 && gapTo >= want + p.length - 0.002 { fit = g; break }
      }
      if start != nil || !goesBack, let g = fit {
        let before = self
        let gap = pieces[g], gapLength = gap.length
        // (a sliver under the tiniest length before it isn't kept: it starts at the gap's start)
        let room = max(0.0, gapLength - p.length)
        var lead = Self.round(min(max(0.0, want - gapStarts[g]), room))
        if lead < Self.tiniest { lead = 0 }
        let tail = Self.round(max(0.0, gapLength - lead - p.length))
        let own = clipOverlayOwnEffect(j)
        clipOverlays.remove(at: j)
        if let id = o.id, !clipOverlays.contains(where: { $0.id == id }) {
          for e in creatorEffects.indices where creatorEffects[e].overlayID == id { creatorEffects[e].object = nil }
        }
        settleLayers()
        var filled: [Piece] = []
        if lead >= Self.tiniest { filled.append(Self.gapPiece(clip: gap.clip, length: lead, token: gap.token)) }
        var placed: Int? = g + filled.count
        filled.append(p)
        if tail >= Self.tiniest { filled.append(Self.gapPiece(clip: gapClip, length: tail)) }
        pieces.replaceSubrange(g...g, with: filled)
        coalesceGaps(tracking: &placed)                    // (no gap left at the very end, as every other edit leaves it)
        guard let k = placed else { self = before; return nil }
        if !o.photo { sourceLength[o.clip] = max(sourceLength[o.clip] ?? 0, o.b) }
        // (nothing else moved, so nothing follows; its own effect becomes a block over the clip it now is, as below)
        if var own, drawnEffects.count < CreatorEffects.limit {
          own.object = nil; own.attached = nil
          own.from = Self.round(starts[k]); own.to = Self.round(starts[k] + pieces[k].length)
          creatorEffects.append(own)
        }
        return k
      }
    }
    // back where it was lifted from while it and the main track are as they were left (the last clip, which sat over the
    // end of what was left, goes back at the end); otherwise the cut nearest its start (a tie: the earlier)
    let cuts = starts + [duration]
    let k: Int
    if let place = o.lift.place, place <= pieces.count, o.lift.pieces == pieces.count, abs(o.lift.from - o.from) < 0.0005 { k = place }
    else { k = cuts.indices.min { abs(cuts[$0] - o.from) < abs(cuts[$1] - o.from) } ?? pieces.count }
    let old = pieces
    let own = clipOverlayOwnEffect(j)
    clipOverlays.remove(at: j)
    if let id = o.id, !clipOverlays.contains(where: { $0.id == id }) {
      for e in creatorEffects.indices where creatorEffects[e].overlayID == id { creatorEffects[e].object = nil }
    }
    settleLayers()
    pieces.insert(p, at: k)
    // (the transition into it from the overlay before it: the one at the cut it goes in at, as long as that cut allows)
    if k > 0, let t = o.transition { setTransition(k, t) }
    if !o.photo { sourceLength[o.clip] = max(sourceLength[o.clip] ?? 0, o.b) }
    soundsFollow(old)
    // Its own effect too, a block on the effects lane over the clip it now is, put there once the footage after it has
    // moved on
    if var own, drawnEffects.count < CreatorEffects.limit {
      own.object = nil; own.attached = nil
      own.from = Self.round(starts[k]); own.to = Self.round(starts[k] + pieces[k].length)
      creatorEffects.append(own)
    }
    return k
  }

  // MARK: the picture, either way

  /// Piece p as an overlay showing the same on the frame (from 0: the caller places it), what overlayFields says.
  static func lifted(_ p: Piece, upright: CGSize, shape: Shape, gradeRest: String?, editGrade: String? = nil) -> ClipOverlayItem {
    let W = Double(max(1, shape.width)), H = Double(max(1, shape.height))
    let first = p.source(at: 0)
    // the part of its picture it shows there, and where that sits on the frame (filling it, or fitted with bars round it)
    let box = p.shownBox(atSource: first, upright: upright, aspect: W / H)
    let shown = Framing.shown(box, CGSize(width: W, height: H))
    // its Transform: mirrored, turned by quarters and refitted, turned, sized, moved, about the frame's middle, as
    // Framing.placement places it; each of its keyframes' values the same way (they're the Transform's, field by field)
    let t = p.transform ?? EditDocument.PieceTransform()
    let turns = ((t.turns ?? 0) % 4 + 4) % 4
    let fit = turns % 2 == 1 && shown.width > 0 && shown.height > 0 ? min(W / shown.height, H / shown.width) : 1
    let sized = { (zoom: Double) in min(Self.largestZoom, max(0.02, ((shown.width / W * fit * zoom) * 1_000_000).rounded() / 1_000_000)) }
    let size = sized(t.zoom ?? 1)
    var turn = (Double(turns) * 90 + (t.rotate ?? 0)).truncatingRemainder(dividingBy: 360)
    if turn > 180 { turn -= 360 } else if turn <= -180 { turn += 360 }
    let x = ((0.5 + (t.x ?? 0) / W) * 1_000_000).rounded() / 1_000_000, y = ((0.5 + (t.y ?? 0) / H) * 1_000_000).rounded() / 1_000_000
    let all = CGRect(origin: .zero, size: upright)
    let whole = abs(box.minX) < 0.5 && abs(box.minY) < 0.5 && abs(box.width - all.width) < 0.5 && abs(box.height - all.height) < 0.5
    let crop = whole ? nil : EditDocument.Rect(x: (box.minX * 1000).rounded() / 1000, y: (box.minY * 1000).rounded() / 1000,
                                               w: (box.width * 1000).rounded() / 1000, h: (box.height * 1000).rounded() / 1000)
    // its footage, as long on the timeline as it was: at its speed or along its curve (a velocity effect's average speed)
    var a = p.a, b = p.b, speed = 1.0
    // (a reversed clip's velocity effect is left off: it plays at its average speed)
    let velocity = p.photo || p.reversed ? nil : p.velocity
    let curve = p.photo || (p.velocity != nil && velocity == nil) ? nil : p.curve
    if p.photo {
      a = 0; b = Self.round(p.length)
    } else if curve == nil && velocity == nil {
      let average = p.length > 0 ? (p.b - p.a) / p.length : 1
      speed = min(Self.overlayRates.upperBound, max(Self.overlayRates.lowerBound, (average * 1_000_000).rounded() / 1_000_000))
      // (reversed, it plays from its footage's end: what the rounding leaves off comes off its start)
      if p.reversed { a = max(p.a, Self.footage(p.b - p.length * speed, speed)) } else { b = min(p.b, Self.footage(p.a + p.length * speed, speed)) }
    }
    let opacity = p.opacity.flatMap { $0 >= 0.9995 ? nil : min(1, max(0, $0)) }
    var o = ClipOverlayItem(clip: p.clip, a: a, b: b, from: 0, x: x, y: y, size: size, rotate: abs(turn) < 0.05 ? nil : turn,
                            flipX: t.mirror == true ? true : nil, opacity: opacity, gainDb: p.photo ? nil : p.gainDb, blend: nil, photo: p.photo)
    o.speed = speed
    o.curve = curve                                               // (a reversed clip's times its footage as it plays: forwards up here)
    o.velocity = velocity
    o.reversed = p.reversed && !p.photo && curve == nil && velocity == nil && speed <= 10   // Reverse goes up with it, at one speed up to 10x
    // (Video quality's Optical flow is the same frames made: it goes up as Smooth slow-mo's Better quality)
    o.smooth = p.photo ? nil : p.smooth ?? ((p.quality?.flow ?? 0) > 0 ? .flow : nil)
    o.changePitch = p.changePitch && !p.photo
    o.voiceFilter = p.photo ? nil : p.voiceFilter
    o.normalizeDb = p.photo ? nil : p.normalizeDb
    o.disabled = p.disabled                                       // (a deactivated clip stays deactivated up here)
    o.channelMode = p.photo ? nil : p.channelMode
    o.motionBlur = p.motionBlur
    o.beatMarks = p.photo ? nil : p.beatMarks                     // (on its footage's own seconds: the same moments up here)
    o.enter = p.enter; o.exit = p.exit; o.combo = p.combo
    // (Adjust as its first frame shows it: its keyframes' Adjust is carried for Maintrack, not drawn on the lane yet)
    let under = editGrade.flatMap { try? JSONDecoder().decode(EditDocument.Grade.self, from: Data($0.utf8)) }?.adjustValues ?? [:]
    o.adjust = p.adjust(atSource: first, under: under); o.maps = p.maps; o.filter = p.filter; o.filterBuiltin = p.filterBuiltin; o.filterAmount = p.filterAmount(atSource: first)
    o.gradeRest = gradeRest
    // the edit's own grade under its own (which the main track draws every clip with and the
    // overlay lane doesn't), each of its fields the clip doesn't set itself: it looks the same up there, and the same
    // again back on the main track (its own then wins over the edit's, field for field, as it does now)
    if let e = editGrade.flatMap({ try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }) {
      var whole = e
      // (the edit's mark goes with the edit's filter: a clip with a filter of its own keeps its own mark, or none)
      if o.gradeFields["filter"] != nil { whole["filterBuiltin"] = nil }
      for (k, v) in o.gradeFields { whole[k] = v }
      readGrade(whole, into: &o)
    }
    o.crop = crop
    if let r = p.reframe, !p.photo, crop != nil, p.tilt == 0 { o.reframe = r }
    o.mask = ShapeMasks.tidy(p.mask(atSource: first))
    o.background = p.background
    o.chroma = p.chroma
    if p.photo { o.quality = p.quality?.onAStill }                // (a photo's: what works on one picture)
    else { var q = p.quality; q?.flow = nil; o.quality = q.flatMap { $0.isEmpty ? nil : $0 } }
    // (Crop's Rotate: inside the crop it showed; a piece's can be past half a turn, an overlay's within it)
    o.tilt = (p.tilt.truncatingRemainder(dividingBy: 360) + 540).truncatingRemainder(dividingBy: 360) - 180
    if abs(o.tilt) < 1e-9 { o.tilt = 0 }
    o.frozen = p.frozen
    // (a photo's seconds counted from its own start, as an overlay photo's are: a split photo's second half starts at its cut)
    o.keyframes = Keyframes.tidy(Keyframes.shifted(p.keyframes, by: p.photo ? -p.a : 0).map { k in
      var m = k
      m.x = k.x.map { 0.5 + $0 / W }; m.y = k.y.map { 0.5 + $0 / H }; m.zoom = k.zoom.map(sized)
      m.rotate = k.rotate.map { Double(turns) * 90 + $0 }
      return Keyframes.rounded(m, fine: true)
    })
    return o
  }

  /// Overlay o as a piece showing the same on the frame, what mainTrackFields says.
  static func putBack(_ o: ClipOverlayItem, upright: CGSize, shape: Shape) -> Piece {
    let W = Double(max(1, shape.width)), H = Double(max(1, shape.height))
    var p = Piece(clip: o.clip, a: o.a, b: o.b, gainDb: o.photo ? nil : o.rowMuted ? o.preMuteGainDb : o.gainDb, photo: o.photo, pushIn: o.photo ? 0 : nil)
    p.speed = o.photo ? 1 : o.speed
    p.normalizeDb = o.photo ? nil : o.normalizeDb
    p.disabled = o.disabled                                       // (a deactivated overlay stays deactivated on the main track)
    p.channelMode = o.photo ? nil : o.channelMode
    p.curve = o.photo ? nil : o.curve
    p.velocity = o.photo ? nil : o.velocity
    p.smooth = o.photo ? nil : o.smooth
    p.enter = o.enter; p.exit = o.exit; p.combo = o.combo
    p.adjust = o.adjust; p.maps = o.maps; p.filter = o.filter; p.filterBuiltin = o.filterBuiltin; p.filterAmount = o.filterAmount
    p.gradeRest = o.gradeRest
    p.mask = o.mask
    p.background = o.background
    p.chroma = o.chroma
    p.quality = o.photo ? o.quality?.onAStill : o.quality
    p.tilt = o.tilt
    p.changePitch = o.changePitch && !o.photo
    p.voiceFilter = o.photo ? nil : o.voiceFilter
    p.motionBlur = o.motionBlur
    p.beatMarks = o.photo ? nil : o.beatMarks
    p.reversed = o.reversed && !o.photo
    p.frozen = o.frozen
    p.opacity = o.opacity
    // what it shows: its crop, or all of its picture (a video then sits in the frame with the frame round it, as the
    // overlay showed it); a video's crop that is the centred crop of the frame's shape is what none means
    let all = CGRect(origin: .zero, size: upright)
    let box = o.crop?.cg ?? all
    let centred = Framing.centred(upright, aspect: W / H)
    let isCentred = abs(box.minX - centred.minX) < 0.5 && abs(box.minY - centred.minY) < 0.5 && abs(box.width - centred.width) < 0.5
      && abs(box.height - centred.height) < 0.5
    if o.photo { p.crop = o.crop } else { p.crop = isCentred ? nil : o.crop ?? EditDocument.Rect(all) }
    // its Auto reframe, while its box is the edit's shape (a clip's crop follows the person in the edit's shape); its crop
    // is then where the box is at its first frame, the clip's own crop when Auto reframe is taken off
    if reframeFits(o, shape: shape) { p.reframe = o.reframe }
    // its box, as the Transform that puts the picture there (Framing.placement): mirrored, turned, sized, moved
    let shown = Framing.shown(box, CGSize(width: W, height: H))
    var t = EditDocument.PieceTransform()
    if o.flipX == true { t.mirror = true }
    if let r = o.rotate, abs(r) >= 0.05 { t.rotate = r }
    // (no bigger than a clip's Transform goes: a tall picture fits by its height, so its zoom is more than its size)
    let zoom = shown.width > 0 ? ((min(TimelineCut.largestZoom, o.size * W / shown.width)) * 10_000).rounded() / 10_000 : 1
    if abs(zoom - 1) >= 0.0001 { t.zoom = zoom }
    let dx = ((o.x - 0.5) * W * 100).rounded() / 100, dy = ((o.y - 0.5) * H * 100).rounded() / 100
    if dx != 0 { t.x = dx }
    if dy != 0 { t.y = dy }
    p.transform = t.isEmpty ? nil : t
    p.keyframes = Keyframes.tidy(o.keyframes.map { k in
      var m = k
      m.x = k.x.map { ($0 - 0.5) * W }; m.y = k.y.map { ($0 - 0.5) * H }
      m.zoom = k.zoom.map { shown.width > 0 ? min(TimelineCut.largestZoom, $0 * W / shown.width) : 1 }
      return Keyframes.rounded(m)
    })
    return p
  }
}
