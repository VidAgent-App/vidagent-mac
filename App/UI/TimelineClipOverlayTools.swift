// An overlay's own row of tools: after Split, Volume and Blend it has a clip's own tools (Animations, Speed, Crop,
// Duplicate, Replace, Transform, Adjust, Filters, Opacity, Mask…), each working on the overlay's settings in the edit
// (EditDocument.ClipOverlay).
// The panels are the clip's own (ClipAnimationsPanel, AdjustControls, FilterControls, OpacitySlider, MaskPanel and its
// handles, CropEditor, ReplacePicker, the speed ruler): the model's tool functions go to the selected overlay when one is
// (TimelineEditor.swift: adjust, setFilter, setMotion, setMask…), and what's an overlay's alone is here. The preview
// draws them as the saved video does: a photo's picture through ClipOverlayPictures (its Crop, Adjust and filter, its
// Mask), a video's Crop by where its player sits in its box, its Adjust and filter on each frame its player draws (the
// same code), its Mask as the same shape over the player;
// its In or Out moves the view about its own middle, and its Speed is its player's.
import SwiftUI
import AVFoundation
import CoreImage
import VideoAgentCore

/// The look each video overlay's player draws its frames with, read as a frame is drawn (off the main thread).
final class ClipOverlayLooks: @unchecked Sendable {
  struct Look { var part = ClipOverlayPictures.Part(); var grade: EditDocument.Grade?; var key: String; var cutout: EditDocument.ClipBackground? = nil; var clip = ""
    var quality: EditDocument.Quality? = nil
    var chroma: EditDocument.Chroma? = nil; var chromaKeys: [EditDocument.Keyframe] = []
    var motionBlur: (blur: EditDocument.MotionBlur, file: URL, rotate: Int)? = nil
    var directionalBlur: EditDocument.MotionBlur? = nil
    var rotateDegrees: Double = 0
    /// Its Motion blur's movement is a reversed overlay's reversed copy's (`reversedTo`), read at the copy's second, as the
    /// saved video reads it (Renderer.overlayMotionSource): it runs the way the overlay plays.
    var motionOnCopy = false
    /// Its clip's upright size when its player plays its smeared copy (made smaller: SmearedFootage.defaultSide): the
    /// look is drawn at the clip's size, where its Crop, masks and sizes are, then the frame goes back to the copy's.
    var copyOf: CGSize? = nil
    var effects: String? = nil; var from = 0.0; var a = 0.0; var speed = 1.0
    /// A reversed overlay's copy's end: its player plays the copy, whose second t shows footage second
    /// `reversedTo - t`. Nil when it plays the clip's own file.
    var reversedTo: Double? = nil; var b = 0.0
    /// The overlay itself when its player plays a track of its own along its curve or past 10x: the player's seconds
    /// are then the timeline's from its start, and its footage's second and the timeline's are read through it. Nil
    /// when the player plays the clip's own file (its seconds are the footage's).
    var ownTrack: TimelineCut.ClipOverlayItem? = nil
    /// Its velocity effect: the overlay as the saved video draws it, for its look on each beat at the timeline second
    /// showing. Nil for none.
    var beat: EditDocument.ClipOverlay? = nil
    /// Its named In preset: its In and Out and its length, for the preset playing at the timeline second showing
    /// (ClipAnimations.presetIn, from its start `from`). Nil when its In isn't one.
    var preset: (enter: EditDocument.ClipMotion, exit: EditDocument.ClipMotion?, length: Double)? = nil
    /// The edit's width its preset is sized against (the saved video's `doc.format.width`; it changes with the aspect ratio).
    var editWidth = 1080.0
    /// What's laid over it as a layer applies to the picture beneath it: the filter lane's blocks and the effects on
    /// every video without a place, and these placed in front of it (their ids). Nil for none.
    var lanes: Set<String>? = nil
    /// The overlay as the saved video draws it, and the frame's height over its width, for where its picture lies in the
    /// frame: a block's grain, vignette and sizes are laid in the frame's terms. Nil: on its own.
    var placement: EditDocument.ClipOverlay? = nil; var frameAspect = 0.0
    /// The footage second and the timeline second of the player's second `t`.
    func clock(_ t: Double) -> (source: Double, timeline: Double) {
      if let o = ownTrack { return (o.source(at: o.from + min(max(0, t), o.length)), o.from + t) }
      if let to = reversedTo { let s = to - t; return (s, from + (b - s) / max(0.01, speed)) }
      return (t, from + (t - a) / max(0.01, speed))
    } }
  private let lock = NSLock()
  private var looks: [String: Look] = [:]
  func set(_ id: String, _ look: Look?) { lock.lock(); looks[id] = look; lock.unlock() }
  func look(_ id: String) -> Look? { lock.lock(); defer { lock.unlock() }; return looks[id] }
  func matchesKey(_ id: String, _ key: String) -> Bool { lock.lock(); defer { lock.unlock() }; return looks[id]?.key == key }
  /// Where an overlay's cut-out comes from: its clip's mask at a source second, its strokes painted over it (the
  /// preview's own masks, TimelinePreview's look); nil before they're made. Set once (it's read on the frames' thread).
  /// The last number is the frame's height over its width (Custom removal alone's strokes are drawn on a frame that shape).
  private var maskSource: (@Sendable (EditDocument.ClipBackground, String, Double, Double) -> CIImage?)?
  func setMasks(_ f: @escaping @Sendable (EditDocument.ClipBackground, String, Double, Double) -> CIImage?) {
    lock.lock(); if maskSource == nil { maskSource = f }; lock.unlock()
  }
  /// What draws the effects on one overlay alone (its picture, a timeline second, its id): the preview's own effects drawer.
  private var effectsSource: (@Sendable (CIImage, Double, String) -> CIImage)?
  func setEffects(_ f: @escaping @Sendable (CIImage, Double, String) -> CIImage) {
    lock.lock(); if effectsSource == nil { effectsSource = f }; lock.unlock()
  }
  private func effects(_ img: CIImage, _ t: Double, _ id: String) -> CIImage {
    lock.lock(); let f = effectsSource; lock.unlock()
    return f?(img, t, id) ?? img
  }
  /// What draws the layers over an overlay (its picture, a timeline second, the effects placed in front of it, where
  /// its picture lies in the video's frame): the preview's (PreviewLook.drawLanesOver).
  private var lanesSource: (@Sendable (CIImage, Double, Set<String>, ClipOverlayPictures.InFrame?) -> CIImage)?
  func setLanes(_ f: @escaping @Sendable (CIImage, Double, Set<String>, ClipOverlayPictures.InFrame?) -> CIImage) {
    lock.lock(); if lanesSource == nil { lanesSource = f }; lock.unlock()
  }
  private func lanes(_ img: CIImage, _ t: Double, _ placed: Set<String>, place: ClipOverlayPictures.InFrame?) -> CIImage {
    lock.lock(); let f = lanesSource; lock.unlock()
    return f?(img, t, placed, place) ?? img
  }
  /// What draws an overlay's named In preset on its picture (Renderer.overlayPresetDrawn: the preview's preset drawer),
  /// with the edit's width it's sized against.
  private var presetSource: (@Sendable (CIImage, String, Double, Double, Double) -> CIImage)?
  func setPresets(_ f: @escaping @Sendable (CIImage, String, Double, Double, Double) -> CIImage) {
    lock.lock(); if presetSource == nil { presetSource = f }; lock.unlock()
  }
  private func preset(_ img: CIImage, _ kind: String, _ elapsed: Double, _ dur: Double, editWidth: Double) -> CIImage {
    lock.lock(); let f = presetSource; lock.unlock()
    return f?(img, kind, elapsed, dur, editWidth) ?? img
  }
  private func mask(_ b: EditDocument.ClipBackground, _ clip: String, _ t: Double, aspect: Double) -> CIImage? {
    lock.lock(); let f = maskSource; lock.unlock()
    return f?(b, clip, t, aspect)
  }
  /// A video overlay's frame (upright, Core Image's y up) with its look on it: smeared by its Motion blur (the movement
  /// kept for that frame of its footage; none yet, sharp), cut out by its Remove BG (what's taken away see-through),
  /// its Video quality on the whole frame (`t` is its footage's second: the player plays the clip's own file), then its
  /// Adjust and filter on the part its Crop shows, put back where that part sits in the frame (the view shows only it).
  /// The frame itself with none of them.
  func drawn(_ id: String, _ source: CIImage, at seconds: Double) -> CIImage {
    guard let look = look(id), !source.extent.isEmpty, !source.extent.isInfinite else { return source }
    // (a smeared copy smaller than its clip: drawn at the clip's size, then back to the copy's)
    let e = source.extent
    if let full = look.copyOf, full.width > 0, full.height > 0, abs(full.width - e.width) > 0.5 || abs(full.height - e.height) > 0.5 {
      let up = CGAffineTransform(translationX: -e.minX, y: -e.minY).concatenating(CGAffineTransform(scaleX: full.width / e.width, y: full.height / e.height))
      return drawn(look, source.transformed(by: up), at: seconds).transformed(by: up.inverted()).cropped(to: e)
    }
    return drawn(look, source, at: seconds)
  }

  private func drawn(_ look: Look, _ source: CIImage, at seconds: Double) -> CIImage {
    // (`t`: its footage's second, the player's own unless it plays a track of its own along a curve)
    let (t, onTimeline) = look.clock(seconds)
    var base = source
    if let m = look.motionBlur {
      // (as the saved video makes it: first, on its whole frame, before its cut-out)
      // (smeared by its movement on screen: a sped-up overlay's over as many footage frames as a frame of the video passes)
      let at = look.motionOnCopy ? (look.reversedTo ?? t) - t : t
      base = MotionBlurs.applied(base, m.blur, field: MotionFields.field(m.file, rotate: m.rotate, at: at), outputScale: 0.5,
                                 rate: look.ownTrack.map { o in o.curve.map { $0.speed(atSource: t - o.a, span: o.b - o.a) } ?? o.speed } ?? look.speed)
    }
    // its Chroma key, on its own footage before its cut-out, as the saved video draws it (its keyframes' sliders at `t`)
    if let c = look.chroma {
      let key = look.chromaKeys.isEmpty ? c : Keyframes.chroma(c, look.chromaKeys, at: t) ?? c
      base = ChromaKey.applied(base, key, hdr: HDRPicture.drawing)
    }
    if let b = look.cutout, let m = mask(b, look.clip, t, aspect: source.extent.height / max(1, source.extent.width)) {
      base = Cutout.cutOut(base, mask: m, outline: b.outline)       // (its Motion blur's smear cut out with it, as the saved video)
    }
    base = ClipOverlayPictures.improved(base, look.quality, at: t)        // (as the saved video draws it: after its cut-out)
    if let dir = look.directionalBlur, MotionBlurs.hasDirectional(dir) {
      let hasAlpha = look.cutout != nil || look.chroma != nil
      base = MotionBlurs.directionalSmeared(base, dir, canvas: base.extent, scale: base.extent.width / 1080, clampEdges: !hasAlpha, extraAngle: -look.rotateDegrees)
    }
    let pre = look.preset.flatMap { ClipAnimations.presetIn(enter: $0.enter, exit: $0.exit, at: onTimeline - look.from, length: $0.length) }
    guard look.grade != nil || look.effects != nil || look.beat != nil || pre != nil || look.lanes != nil else { return base }
    // The part it shows with its Adjust and filter, its velocity effect's look on the beat (after its grade) and its
    // effects alone (at the timeline's second: the player plays its footage's own), back where it sits in the frame;
    // then the layers over it
    let alone: ((CIImage) -> CIImage)? = look.effects == nil && pre == nil && look.lanes == nil ? nil : { img in
      var out = look.effects.map { self.effects(img, onTimeline, $0) } ?? img
      if let pre { out = self.preset(out.cropped(to: img.extent), pre.kind, pre.elapsed, pre.dur, editWidth: look.editWidth) }
      if let placed = look.lanes {
        // (laid in the frame's terms, where its picture lies; its player draws its own box alone, so a blur stops at its edge)
        let place = look.placement.flatMap { ClipOverlayPictures.inFrame($0, picture: img.extent, at: onTimeline, aspect: look.frameAspect) }
        out = self.lanes(out.cropped(to: img.extent), onTimeline, placed, place: place)
      }
      return out
    }
    return ClipOverlayPictures.playerFrame(base, part: look.part, grade: look.grade, at: t,
                                           beat: look.beat.map { o in { ClipOverlayPictures.onBeat($0, o, at: onTimeline) } },
                                           // (laid over nothing while a preset plays: what it leaves see-through shows the
                                           // picture under the overlay, as in the saved video, not its own frame)
                                           effects: alone, cutOut: look.cutout != nil || look.chroma != nil || pre != nil)
  }
  func keep(_ ids: Set<String>) { lock.lock(); looks = looks.filter { ids.contains($0.key) }; lock.unlock() }
  /// A player's composition is being made: true the first time it's asked, until it's made (or couldn't be).
  private var making: Set<String> = []
  func startMaking(_ id: String) -> Bool { lock.lock(); defer { lock.unlock() }; return making.insert(id).inserted }
  func madeOrNot(_ id: String) { lock.lock(); making.remove(id); lock.unlock() }
}

extension TimelineEditorModel {
  // MARK: its picture on the preview

  /// The width over the height of what an overlay shows: its crop's, or its clip's.
  func clipOverlayShownAspect(_ o: TimelineCut.ClipOverlayItem) -> Double {
    if let c = o.crop, c.w > 0, c.h > 0 { return c.w / c.h }
    return clipOverlayAspect(o.clip)
  }

  /// The part of its picture an overlay shows, as shares of the whole (0…1, y down): all of it with no crop, or until
  /// its clip's size is known.
  func clipOverlayShownPart(_ o: TimelineCut.ClipOverlayItem) -> CGRect {
    guard let c = o.crop?.cg, let whole = clipOverlayWholes[o.clip], whole.width > 0, whole.height > 0 else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
    return CGRect(x: c.minX / whole.width, y: c.minY / whole.height, width: c.width / whole.width, height: c.height / whole.height)
  }

  /// What an overlay's picture is drawn with, as a key: the same look is made once.
  static func clipOverlayLookKey(_ o: TimelineCut.ClipOverlayItem) -> String {
    if o.adjust.isEmpty && o.maps.isEmpty && o.crop == nil && o.tilt == 0 && !o.reframed
      && o.filter == nil && o.gradeRest == nil && o.mask == nil && o.background == nil
      && o.quality == nil && o.motionBlur == nil && o.chroma == nil {
      return o.clip + "|plain"
    }
    let adjust = o.adjust.keys.sorted().map { "\($0)=\(o.adjust[$0] ?? 0)" }.joined(separator: ",")
    let maps = o.maps.keys.sorted().map { k in k + ":" + (o.maps[k] ?? [:]).keys.sorted().map { "\($0)=\(o.maps[k]?[$0] ?? [])" }.joined(separator: ",") }.joined(separator: ";")
    let crop = (o.crop.map { "\($0.x),\($0.y),\($0.w),\($0.h)" } ?? "") + (o.tilt == 0 ? "" : "@\(o.tilt)")
      + (o.reframed ? "~\(o.reframe?.speed ?? -1):\(o.reframe?.path.count ?? 0):\(o.reframe?.path.hashValue ?? 0)" : "")
    // (one of the person's looks draws once it's on this device: made again then)
    let filter = o.filter.map { "\($0)@\(o.filterAmount)" + (Looks.cube($0) == nil ? "" : "|cube") + (o.filterBuiltin ? "|ours" : "") } ?? ""
    return "\(o.clip)|\(crop)|\(adjust)|\(maps)|\(filter)|\(o.gradeRest ?? "")|\(o.mask.map { String(describing: $0) } ?? "")"
      + "|\(o.background.map { String(describing: $0) } ?? "")" + "|\(o.quality.map { String(describing: $0) } ?? "")"
      + "|\(o.motionBlur.map { String(describing: $0) } ?? "")"
      + "|\(o.chroma.map { String(describing: $0) } ?? "")" + (o.chroma == nil ? "" : o.keyframes.compactMap { k in k.chroma.map { "\(k.t):\($0.sorted { $0.key < $1.key })" } }.joined(separator: ";"))
  }

  /// An overlay's Remove BG at its source second `t`: its clip's mask with its strokes painted over it, as the saved
  /// video cuts it; nil for none, or before its masks are made. `aspect`: its picture's height over its width (Custom
  /// removal alone's strokes are drawn on a frame that shape).
  func clipOverlayCutoutMask(_ o: TimelineCut.ClipOverlayItem, at t: Double, aspect: Double? = nil) -> CIImage? {
    guard let b = o.background, b.off != true else { return nil }
    return look.cutout(look: b, clip: o.clip, at: t, aspect: aspect)?.mask
  }

  /// An overlay's cut-out changed, or its masks arrived: its pictures are drawn again (a paused video's frame too).
  func clipOverlayCutoutsChanged() {
    clipOverlayDrawn = [:]
    clipOverlayCutouts += 1
    clipOverlayLooks.setMasks { [look] b, clip, t, aspect in look.cutout(look: b, clip: clip, at: t, aspect: aspect)?.mask }
    redrawPausedClipOverlays()
    syncClipOverlayPlayers()
  }

  private static let clipOverlayContext = CIContext(options: [.cacheIntermediates: false])
  private static let sharedOverlayVideoCIContext = CIContext(options: [.useSoftwareRenderer: false, .cacheIntermediates: false])

  /// A photo overlay's picture as it's laid: its Video quality, its Crop, its Adjust and filter, its Mask, drawn as the
  /// saved video draws them (ClipOverlayPictures) and kept until its look changes. Nil until the photo's loaded. Whether
  /// an overlay's Mask moves along its keyframes: its picture is then made once without it, and the mask laid over it as
  /// a picture of its own each moment (clipOverlayMaskPicture), as a video's is.
  func clipOverlayMaskMoves(_ o: TimelineCut.ClipOverlayItem) -> Bool { o.mask != nil && o.keyframes.contains { $0.mask != nil } }

  func clipOverlayPicture(_ shown: TimelineCut.ClipOverlayItem) -> UIImage? {
    // (a mask moving along its keyframes is laid over the picture, not drawn into it: the picture isn't made again each moment)
    var o = shown
    if clipOverlayMaskMoves(shown) { o.mask = nil }
    _ = clipOverlayCutouts                               // (drawn again when its cut-out's mask arrives)
    guard let photo = clipOverlayPhotos[o.clip] else { return nil }
    let cut = clipOverlayCutoutMask(o, at: 0, aspect: photo.size.height / max(1, photo.size.width))   // (a photo's one mask, whatever the time)
    let fx = clipOverlayEffectsOn(o).flatMap { id in clipOverlayEffectPlays(id) ? id : nil }
    // Its named In preset playing at the playhead: drawn on it then, as the effects are (the playhead read only
    // for one with a preset: the others aren't drawn again as it moves)
    let pre = ClipAnimations.isPreset(o.enter?.kind) ? ClipAnimations.presetIn(enter: o.enter, exit: o.exit, combo: o.combo, at: time - o.from, length: o.length) : nil
    let quality = o.quality?.onAStill
    // Its Chroma key, its sliders where its keyframes have them at the playhead (the playhead is read only when they
    // change them)
    let chroma = o.keyframes.contains { $0.chroma != nil } ? o.chroma(atSource: min(o.b, max(o.a, o.source(at: time)))) : o.chroma
    let hasDir = MotionBlurs.hasDirectional(o.motionBlur)
    // The layers over it playing at the playhead: drawn on it then, a picture each moment while an effect (or a
    // block's grain) moves
    let placed = clipOverlayLanesOver(o)
    let lanes = placed.flatMap { clipOverlayLanesNow($0, at: time) }
    let placement = lanes == nil ? nil : clipOverlayIndex(tag: o.tag.value).flatMap { self.cut.clipOverlay($0) }
    let place = placement?.placed(at: time), moved = placement.flatMap { ClipOverlayPictures.motion($0, at: time) }
    func inFrame(_ img: CIImage) -> ClipOverlayPictures.InFrame? {
      placement.flatMap { ClipOverlayPictures.inFrame($0, picture: img.extent, at: time, aspect: frameSize.height / max(1, frameSize.width)) }
    }
    // (a blur reaching past its box is laid round it, unless its mask moves or it's smeared by its keyframes: those views
    // lay the picture at its box's size)
    let spills = !clipOverlayMaskMoves(shown) && !MotionBlurs.drawn(o.motionBlur)
    // its label marks (a freeze moved onto the lane, or any photo there), in its still's pixels on its picture, drawn
    // on as the playhead passes their moment (LabelMarks); a picture each moment while one comes on or fades
    let marks = clipOverlayIndex(tag: o.tag.value).map { clipOverlayMarks($0) } ?? []
    let markAt = time - o.from
    let marksMoving = !marks.isEmpty && LabelMarks.moving(marks, at: markAt, start: 0, end: o.length, colors: doc.markColors)
    guard o.crop != nil || o.mask != nil || o.graded || cut != nil || o.tilt != 0 || fx != nil || pre != nil || quality != nil || chroma != nil || hasDir || lanes != nil || !marks.isEmpty, let cg = photo.cgImage else { return photo }
    let key = "photo|" + Self.clipOverlayLookKey(o) + (cut == nil ? "" : "|cut") + (fx == nil ? "" : "|fx:\(clipOverlayEffectsKey(o))@\(time)")
      + (chroma.map { "|key:\($0)" } ?? "") + (pre.map { "|preset:\($0.kind)@\($0.elapsed)/\($0.dur)" } ?? "")
      + (hasDir ? "|rot:\(Int((o.rotate ?? 0).rounded()))" : "")
      + (lanes.map { "|lanes:\($0.key)" + ($0.moving ? "@\(time)" : "") } ?? "")
      + (place.map { "|at:\($0.x),\($0.y),\($0.size),\($0.rotate),\(o.flipX == true)" } ?? "")
      + (moved.map { "|moved:\(String(describing: $0))" } ?? "")
      + (marks.isEmpty ? "" : "|marks:\(marks.count):" + LabelMarks.showing(marks, at: markAt, start: 0, end: o.length) + (marksMoving ? "@\(time)" : ""))
    if let made = clipOverlayDrawn[key] { clipOverlaySpills[o.tag.value] = clipOverlayDrawnSpills[key] ?? .zero; return made }
    clipOverlaySpills[o.tag.value] = .zero
    // its crop is in the photo's own pixels: until its size is known (a moment), it shows as it is, and nothing's kept
    let known = clipOverlayWholes[o.clip].flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil }
    if o.crop != nil, known == nil { return photo }
    let whole = known ?? CGSize(width: cg.width, height: cg.height)
    // its Chroma key first, then its Remove BG, on the whole photo, as the saved video draws them
    let source = chroma.map { ChromaKey.applied(CIImage(cgImage: cg), $0) } ?? CIImage(cgImage: cg)
    let picture = cut.map { Cutout.cutOut(source, mask: $0, outline: o.background?.outline) } ?? source
    var img = ClipOverlayPictures.drawn(picture, crop: o.crop?.cg, whole: whole, grade: o.grade, mask: o.mask, at: 0, quality: quality, tilt: o.tilt)
    if !marks.isEmpty, img.extent.width > 0, img.extent.height > 0 {
      // (still pixels, y down, into the part of it shown, at the size it's drawn; widths as the frame's would be at that size)
      let c = o.crop?.cg ?? CGRect(origin: .zero, size: whole), size = img.extent.size
      let sx = size.width / max(1e-6, c.width), sy = size.height / max(1e-6, c.height)
      let place = CGAffineTransform(a: sx, b: 0, c: 0, d: sy, tx: -c.minX * sx, ty: -c.minY * sy)
      img = LabelMarks.drawn(marks, over: img, at: markAt, start: 0, end: o.length, place: place, frame: size, colors: doc.markColors).cropped(to: img.extent)
    }
    if hasDir {
      let hasAlpha = cut != nil || chroma != nil || o.mask != nil
      img = MotionBlurs.directionalSmeared(img, o.motionBlur, canvas: img.extent, scale: img.extent.width / 1080, clampEdges: !hasAlpha, extraAngle: -(o.rotate ?? 0))
    }
    // the layers over it, laid in the frame's terms; a blur's reach past its box (shares of its width and height) noted
    var spill = CGSize.zero
    func laid(_ pic: CIImage, _ placed: Set<String>) -> CIImage {
      let box = pic.extent
      let out = look.drawLanesOver(pic, at: time, placed: placed, place: inFrame(pic), spill: spills)
      guard out.extent.width > box.width + 0.5, box.width > 0, box.height > 0 else { return out.cropped(to: box) }
      spill = CGSize(width: (out.extent.width - box.width) / 2 / box.width, height: (out.extent.height - box.height) / 2 / box.height)
      return out
    }
    if fx != nil || pre != nil || lanes?.moving == true || marksMoving {
      // a picture each moment while its effect or its In preset plays: capped at 1920px so 2× Retina Catalyst never rasterizes 3840px in body
      let w = img.extent.width, most = min(1920, max(1, frameSize.width * UITraitCollection.current.displayScale))
      if w > most { img = img.transformed(by: CGAffineTransform(scaleX: most / w, y: most / w)) }
      if let fx { img = look.drawOverlayEffects(img, at: time, overlay: fx).cropped(to: img.extent) }
      if let pre { img = look.presetDrawer().overlayPresetDrawn(img, kind: pre.kind, elapsed: pre.elapsed, dur: pre.dur, editWidth: Double(frameSize.width)) }
      if lanes != nil, let placed { img = laid(img, placed) }
      guard !img.extent.isEmpty, !img.extent.isInfinite, let out = Self.clipOverlayContext.createCGImage(img, from: img.extent) else { return photo }
      clipOverlaySpills[o.tag.value] = spill
      return UIImage(cgImage: out)
    }
    if lanes != nil, let placed { img = laid(img, placed) }
    guard !img.extent.isEmpty, !img.extent.isInfinite, let out = Self.clipOverlayContext.createCGImage(img, from: img.extent) else { return photo }
    if clipOverlayDrawn.count > 16 { clipOverlayDrawn = [:]; clipOverlayDrawnSpills = [:] }
    let made = UIImage(cgImage: out)
    clipOverlayDrawn[key] = made
    clipOverlayDrawnSpills[key] = spill
    clipOverlaySpills[o.tag.value] = spill
    return made
  }

  /// How far a photo overlay's picture (the one clipOverlayPicture last made of it) reaches past its box on each side, as
  /// shares of the box's width and height: a filter block's blur laid round it, as the saved video's spreads it into the
  /// picture round it. Zero for none.
  func clipOverlayPictureSpill(_ o: TimelineCut.ClipOverlayItem) -> CGSize { clipOverlaySpills[o.tag.value] ?? .zero }

  /// A video overlay's Mask (or a photo overlay's moving one) as a picture the view shows it through (white where it shows), the shape the saved video
  /// cuts; nil for no mask.
  func clipOverlayMaskPicture(_ o: TimelineCut.ClipOverlayItem) -> UIImage? {
    guard let m = o.mask else { return nil }
    let aspect = clipOverlayShownAspect(o)
    let key = "mask|\(String(describing: m))|\(aspect)"
    if let made = clipOverlayMaskDrawn[key] { return made }
    let box = CGRect(x: 0, y: 0, width: 540, height: max(2, (540 / max(0.01, aspect)).rounded()))
    let img = ShapeMasks.applied(CIImage(color: .white).cropped(to: box), m, shown: box)
    guard let out = Self.clipOverlayContext.createCGImage(img, from: box) else { return nil }
    if clipOverlayMaskDrawn.count > 24 { clipOverlayMaskDrawn = [:] }
    let made = UIImage(cgImage: out)
    clipOverlayMaskDrawn[key] = made
    return made
  }

  /// Paused, each video overlay's frame drawn again by its composition (its look's inputs changed under the same key: a
  /// cut-out's masks arrived, the effects' drawer was replaced).
  func redrawPausedClipOverlays() {
    guard !playing else { return }
    for p in clipOverlayPlayers.values {
      if let item = p.currentItem, let vc = item.videoComposition, let again = vc.mutableCopy() as? AVVideoComposition { item.videoComposition = again }
    }
  }

  /// One of the person's looks arrived or went: the pictures made with it are made again.
  func clipOverlayLooksChanged() {
    clipOverlayDrawn = [:]
    syncClipOverlayPlayers()
  }

  /// The overlay's named In preset with what times it: its In, its Out and its length; nil when its In isn't one, or a
  /// Combo is on in its place.
  func clipOverlayPresetIn(_ o: TimelineCut.ClipOverlayItem) -> (enter: EditDocument.ClipMotion, exit: EditDocument.ClipMotion?, length: Double)? {
    guard let e = o.enter, ClipAnimations.isPreset(e.kind), !ClipAnimations.isCombo(o.combo) else { return nil }
    return (e, o.exit, o.length)
  }

  /// The overlay's id when effects play on it alone, nil when none do.
  func clipOverlayEffectsOn(_ o: TimelineCut.ClipOverlayItem) -> String? {
    guard !cut.drawnEffects.isEmpty, let id = o.id else { return nil }
    return cut.drawnEffects.contains { $0.overlayID == id } ? id : nil
  }
  /// What's laid over an overlay as a layer applies to the picture beneath it: the effects on every video placed in front
  /// of it, by id (TimelineCut.effectsPlacedOver; the filter blocks and the unplaced effects on every video are over
  /// every overlay clip showing, LayerOrder.laneSlot). Nil when the edit has no filter block and no effect on every video
  /// that can be drawn on a picture alone: its picture is drawn as it always was.
  func clipOverlayLanesOver(_ o: TimelineCut.ClipOverlayItem) -> Set<String>? {
    guard !cut.filterBlocks.isEmpty || cut.creatorEffects.contains(where: { $0.onAllVideos && EditDocument.CreatorEffect.playsOnAnOverlay($0.kind) }) else { return nil }
    return clipOverlayIndex(tag: o.tag.value).map { cut.effectsPlacedOver(clipOverlay: $0) } ?? []
  }
  /// The layers over it playing at timeline second t, as a key (nil when none plays then), and whether they move (an
  /// effect, or a block's grain): its photo's picture is then drawn again each moment.
  func clipOverlayLanesNow(_ placed: Set<String>, at t: Double) -> (key: String, moving: Bool)? {
    let blocks = cut.filterBlocks.filter { $0.valid && t >= $0.from && t < $0.to }
    let fx = cut.creatorEffects.filter { $0.onAllVideos && t >= $0.from && t < $0.to && ($0.layer == nil || placed.contains($0.id)) && EditDocument.CreatorEffect.playsOnAnOverlay($0.kind) }
    guard !blocks.isEmpty || !fx.isEmpty else { return nil }
    let grain = blocks.contains { ($0.grade.grain ?? 0) > 0 || ($0.grade.builtInFilter?.grade.grain ?? 0) > 0 }
    return (blocks.map { "\($0.id):\(String(describing: $0.grade))" }.joined(separator: ";") + "#" + fx.map(\.id).joined(separator: ";"), !fx.isEmpty || grain)
  }
  /// The layers over it, whenever they play, as a key: a video overlay's look is made again when they change.
  func clipOverlayLanesKey(_ placed: Set<String>) -> String {
    cut.filterBlocks.map { "\($0.id)|\($0.from)|\($0.to)|\(String(describing: $0.grade))" }.joined(separator: ";") + "#"
      + cut.creatorEffects.filter { $0.onAllVideos && ($0.layer == nil || placed.contains($0.id)) && EditDocument.CreatorEffect.playsOnAnOverlay($0.kind) }
        .map { "\($0.id)|\($0.kind)|\($0.from)|\($0.to)|\($0.options)|\(String(describing: $0.keyframes))" }.joined(separator: ";")
  }
  /// Whether an effect on the overlay with this id alone plays at the playhead.
  private func clipOverlayEffectPlays(_ id: String) -> Bool { cut.drawnEffects.contains { $0.overlayID == id && time >= $0.from && time < $0.to } }
  /// What the effects on it alone are, as a key: its pictures are made again when they change.
  func clipOverlayEffectsKey(_ o: TimelineCut.ClipOverlayItem) -> String {
    guard let id = o.id else { return "" }
    // (and the overlay's own clock: its footage's seconds to the timeline's)
    return "\(o.from)|\(o.a)|\(o.speed);" + cut.drawnEffects.filter { $0.overlayID == id }.map { "\($0.id)|\($0.kind)|\($0.from)|\($0.to)|\($0.options)|\(String(describing: $0.keyframes))" }.joined(separator: ";")
  }

  /// A video overlay's look handed to its player: its Adjust and filter are drawn on each frame as the saved video draws
  /// them (on the part its Crop shows). The player gets its composition the first time the overlay has a grade (an HDR
  /// clip's has one from the start, which tone-maps it and draws the look too: syncClipOverlayPlayers); a paused frame
  /// is drawn again when the look changes.
  /// `ownTrack`: its player plays a track of its own along its curve or past 10x (its seconds the timeline's from its
  /// start): the look reads its footage's second through the overlay, and is set again whenever its timing changes.
  /// `smeared`: its player plays its smeared copy (a sped-up overlay with Motion blur, SmearedFootage), whose frames have
  /// the saved video's smear in them: its Motion blur isn't drawn again.
  func setClipOverlayLook(_ o: TimelineCut.ClipOverlayItem, key: String, player p: AVPlayer, ownTrack: Bool = false, smeared: Bool = false, media: [String: URL]? = nil) {
    let fx = clipOverlayEffectsOn(o)
    let preset = clipOverlayPresetIn(o)
    // avoid scanning store.media on every 60 fps scrub/play tick: only resolve reversed copy when o.reversed, using cached media
    let reversed = o.reversed ? (media.map { clipOverlayReversed(o, media: $0) } ?? clipOverlayReversed(o)) : nil
    let dirBlur: EditDocument.MotionBlur? = o.photo ? nil : (MotionBlurs.hasDirectional(o.motionBlur) ? o.motionBlur : nil)
    let lanes = clipOverlayLanesOver(o)
    let lookKey = Self.clipOverlayLookKey(o) + (fx == nil ? "" : "|fx:" + clipOverlayEffectsKey(o))
      + (lanes.map { "|lanes:" + clipOverlayLanesKey($0) + "|at:\(o.x),\(o.y),\(o.size),\(o.rotate ?? 0),\(o.flipX == true),\(o.from),\(String(describing: o.keyframes))"
        + "|moves:\(String(describing: o.enter)),\(String(describing: o.exit)),\(o.combo ?? "")" } ?? "")
      + (ownTrack ? "|own:\(o.from)|" + Self.clipOverlayTimingKey(o) : "") + (smeared ? "|smeared:\(clipOverlayWholes[o.clip] ?? .zero)" : "")
      + (o.velocity.map { "|velocity:\(o.from)|\(o.a)|\(o.b)|\(String(describing: $0))" } ?? "")
      + (reversed.map { "|reversed:\($0.copy.key)|\(o.from)|\(o.b)|\(o.speed)" } ?? "")
      + (preset.map { "|preset:\($0.enter.kind)@\($0.enter.dur)|\($0.exit?.dur ?? 0)|\($0.length)|\(o.from)|\(frameSize.width)" } ?? "")
      + (dirBlur == nil ? "" : "|dir:\(Int((o.rotate ?? 0).rounded()))")
    guard !clipOverlayLooks.matchesKey(key, lookKey) else { return }
    let cutOut = o.background.map { $0.off != true } ?? false
    let improved = o.quality.map { !$0.isEmpty } ?? false
    // (a clip with the edit's extra turn plays here as its file is tagged, unturned, so the movement worked out for the
    // turned picture wouldn't line up: it shows sharp in the preview, smeared in the saved video; sped up, its smeared copy
    // is smeared turned and written back unturned: clipOverlaySmearSource)
    // (a reversed one's movement is its reversed copy's, at the copy's second, as the saved video reads it)
    let blurred: (blur: EditDocument.MotionBlur, file: URL, rotate: Int)? = o.photo || clipRotate(o.clip) != 0 || smeared ? nil : o.motionBlur.flatMap { m in
      MotionBlurs.drawn(m) ? (reversed?.file ?? media?[o.clip] ?? store.media[o.clip]).map { (m, $0, 0) } : nil
    }
    if fx != nil { clipOverlayLooks.setEffects { [look] img, t, id in look.drawOverlayEffects(img, at: t, overlay: id) } }
    if lanes != nil { clipOverlayLooks.setLanes { [look] img, t, placed, place in look.drawLanesOver(img, at: t, placed: placed, place: place) } }
    if preset != nil {
      clipOverlayLooks.setPresets { [look] img, kind, elapsed, dur, width in look.presetDrawer().overlayPresetDrawn(img, kind: kind, elapsed: elapsed, dur: dur, editWidth: width) }
    }
    let beat = o.velocity == nil || o.photo ? nil : clipOverlayIndex(tag: o.tag.value).flatMap { cut.clipOverlay($0) }
    let graded = o.graded || cutOut || improved || blurred != nil || dirBlur != nil || fx != nil || beat != nil || o.chroma != nil || preset != nil   // (drawn on each frame: its look, its cut-out, its Video quality, its Motion blur, its effects, its look on the beat, its Chroma key or its In preset)
      || lanes != nil                                     // (or the layers over it)
    if cutOut { clipOverlayLooks.setMasks { [look] b, clip, t, aspect in look.cutout(look: b, clip: clip, at: t, aspect: aspect)?.mask } }
    clipOverlayLooks.set(key, .init(part: o.part, grade: o.graded ? o.grade : nil, key: lookKey, cutout: cutOut ? o.background : nil, clip: o.clip,
                                    quality: improved ? o.quality : nil,
                                    chroma: o.chroma, chromaKeys: o.chroma == nil ? [] : o.keyframes.filter { $0.chroma != nil }, motionBlur: blurred, directionalBlur: dirBlur, rotateDegrees: o.rotate ?? 0, motionOnCopy: reversed != nil,
                                    copyOf: smeared ? clipOverlayWholes[o.clip].flatMap { $0.width > 0 ? $0 : nil } : nil, effects: fx, from: o.from, a: o.a, speed: o.speed,
                                    reversedTo: reversed?.copy.to, b: o.b, ownTrack: ownTrack ? o : nil, beat: beat, preset: preset, editWidth: Double(frameSize.width),
                                    lanes: lanes, placement: lanes == nil ? nil : clipOverlayIndex(tag: o.tag.value).flatMap { cut.clipOverlay($0) },
                                    frameAspect: Double(frameSize.height / max(1, frameSize.width))))
    guard let item = p.currentItem else { return }
    if let vc = item.videoComposition {
      if !playing, let again = vc.mutableCopy() as? AVVideoComposition { item.videoComposition = again }
      return
    }
    guard graded, clipOverlayLooks.startMaking(key) else { return }      // (one composition made, however many ticks of a drag ask)
    let looks = clipOverlayLooks
    Task { [weak self, weak p] in
      defer { looks.madeOrNot(key) }
      // (an sRGB-tagged clip's picture taken as coded, as the saved video takes it: SRGBVideo)
      let srgb = await SRGBVideo.tagged(item.asset)
      let videoCtx = Self.sharedOverlayVideoCIContext
      guard let vc = try? await AVMutableVideoComposition.videoComposition(with: item.asset, applyingCIFiltersWithHandler: { request in
        let source = srgb ? SRGBVideo.asCoded(request.sourceImage) : request.sourceImage
        request.finish(with: looks.drawn(key, source, at: request.compositionTime.seconds), context: videoCtx)
      }) else { return }
      guard let self, let p, self.clipOverlayPlayers[key] === p,
            p.currentItem === item, item.videoComposition == nil else { return }
      item.videoComposition = vc
      p.pause()
      self.clipOverlayAnchors[key] = nil
      self.syncClipOverlayPlayers()
    }
  }

  /// Where an overlay's picture sits on the frame before it's flipped and turned (the edit's pixels, y down: the box
  /// its Mask's shares are of), and where its flip and turn then send it: what Mask's handles are placed by.
  func clipOverlayMaskFrame(_ j: Int) -> (box: CGRect, place: CGAffineTransform)? {
    guard cut.clipOverlays.indices.contains(j) else { return nil }
    let o = clipOverlayShown(j), W = Double(frameSize.width), H = Double(frameSize.height)
    let w = o.size * W, h = w / max(0.01, clipOverlayShownAspect(o)), c = CGPoint(x: o.x * W, y: o.y * H)
    let place = CGAffineTransform(translationX: -c.x, y: -c.y)
      .concatenating(CGAffineTransform(scaleX: o.flipX == true ? -1 : 1, y: 1))
      .concatenating(CGAffineTransform(rotationAngle: (o.rotate ?? 0) * .pi / 180))
      .concatenating(CGAffineTransform(translationX: c.x, y: c.y))
    return (CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h), place)
  }

  // MARK: its tools

  /// Opacity's slider on the selected overlay (the value Blend's slider has): one undo step a drag.
  func setClipOverlayOpacity(_ v: Double, editing: Bool) {
    guard let j = selectedClipOverlay else { return }
    let at = time
    var result = TimelineCut.KeyframeEdit.unchanged
    overlayAdjusting(editing: editing, name: "Opacity") { result = $0.setClipOverlayOpacity(j, v, at: at) }
    keyframesFull(result)
  }

  /// What a clip's Speed panels read (its footage, its speed and its curve): piece `index`, or (`overlay`) overlay
  /// `index` as a piece with its timing.
  func speedSubject(_ index: Int, overlay: Bool) -> TimelineCut.Piece? {
    if overlay { return cut.clipOverlays.indices.contains(index) && !cut.clipOverlays[index].photo ? cut.clipOverlays[index].timing : nil }
    return cut.pieces.indices.contains(index) ? cut.pieces[index] : nil
  }

  /// Speed's ruler on the selected overlay, live: worked out from the panel's start each time, so what a slower speed
  /// cut off at the video's end comes back as the ruler goes back. Its sound is made again when it's let go
  /// (speedLetGo); the panel's one undo step is taken when it closes.
  func setClipOverlaySpeed(_ v: Double) {
    guard let j = selectedClipOverlay else { return }
    cancelVelocity()                                   // (picked last, it wins over an effect still finding its beats)
    pause()
    var next = cut
    if let base = panelStart, base.clipOverlays.indices.contains(j), next.clipOverlays.indices.contains(j), base.clipOverlays[j].clip == next.clipOverlays[j].clip {
      next.restoreClipOverlayFootage(j, from: base)
    }
    // (slowed into a moment that already shows as many overlays as can: it keeps the speed it had, and says why)
    guard next.setClipOverlaySpeed(j, v) else { show(Self.clipOverlayLimitNote, for: 2); return }
    guard next != cut else { return }
    setCut(next)
    syncClipOverlayPlayers()
  }

  /// Speed's Change audio pitch on the selected overlay, as a clip's: in the Speed panel, part of its one undo step.
  func setClipOverlayChangePitch(_ on: Bool) {
    guard let j = selectedClipOverlay, cut.clipOverlays.indices.contains(j), !cut.clipOverlays[j].photo else { return }
    pause()
    var next = cut
    next.setClipOverlayChangePitch(j, on)
    guard next != cut else { return }
    // (its sound plays at its own pitch or a record's: the preview's sound is made again)
    if panelStart == nil { change("Change audio pitch") { $0 = next; return true } } else { setCut(next); speedLetGo() }
  }

  /// Duplicate: a copy of the selected overlay, selected, the playhead on its start.
  func duplicateClipOverlay() {
    guard let j = selectedClipOverlay else { return }
    pause()
    var made: Int?
    change("Duplicate") { made = $0.duplicateClipOverlay(j); return made != nil }
    guard let made, cut.clipOverlays.indices.contains(made) else {
      // (no room after it, and over it would be one more than can show at once)
      if cut.clipOverlayPeak >= TimelineCut.clipOverlaysAtOnce || cut.clipOverlayVideoPeak >= TimelineCut.clipOverlayVideosAtOnce { show(Self.clipOverlayLimitNote, for: 2) }
      return
    }
    selectedClipOverlay = made
    scrub(to: cut.clipOverlays[made].from)
  }

  var clipOverlayPhotoClip: String? { selectedClipOverlay.flatMap { cut.clipOverlays.indices.contains($0) && cut.clipOverlays[$0].photo ? cut.clipOverlays[$0].clip : nil } }

  /// Replace: another video or photo in the selected overlay's place.
  func replaceClipOverlay(with pick: ReplacePick, keepEffects: Bool = true) async {
    guard let j = selectedClipOverlay, cut.clipOverlays.indices.contains(j) else { return }
    pause()
    let old = cut.clipOverlays[j], was = clipOverlayShownAspect(old)
    let size = await Self.uprightSize(pick.file, photo: pick.photo)
    let shape = size.map { Double($0.width / $0.height) } ?? 1
    clipOverlayAspects[pick.clip] = shape
    if let size { clipOverlayWholes[pick.clip] = size }
    guard selectedClipOverlay == j, cut.clipOverlays.indices.contains(j), cut.clipOverlays[j] == old else { return }   // (changed while its shape was read)
    var done = false
    change("Replace") { c in
      done = c.replaceClipOverlay(j, with: pick.clip, from: pick.start, length: pick.photo ? old.length : pick.sourceLength ?? 0, photo: pick.photo, aspect: shape, was: was, keepMask: keepEffects)
      if done && !keepEffects { c.clearClipOverlayEffects(j) }
      return done
    }
    // (a photo turned into a video where six videos already show: the limit's note)
    guard done else { show(old.photo && !pick.photo && cut.clipOverlayVideoPeak >= TimelineCut.clipOverlayVideosAtOnce ? Self.clipOverlayLimitNote : "Couldn't put that there"); return }
    filmstrip.add(pick.clip, file: pick.file, photo: pick.photo)
    syncClipOverlayPlayers()
    show("Replaced overlay clip", for: 1.4)
  }

  /// Transform's Mirror and Rotate on the selected overlay: one undo step a tap.
  func mirrorClipOverlay() {
    guard let j = selectedClipOverlay else { return }
    change("Mirror", remake: false) { $0.flipClipOverlay(j); return true }
  }
  func turnClipOverlay() {
    guard let j = selectedClipOverlay else { return }
    change("Rotate", remake: false) { $0.turnClipOverlay(j); return true }
  }

  /// The selected overlay for Crop: its frame under the playhead (or its middle), upright, and its crop. With none it
  /// shows whole.
  func clipOverlayCropSession() async -> CropSession? {
    guard let j = selectedClipOverlay, cut.clipOverlays.indices.contains(j), let file = store.media[cut.clipOverlays[j].clip] else { return nil }
    pause()
    let o = cut.clipOverlays[j]
    if o.photo {
      guard let image = TimelinePreview.photo(file, side: 1400), let size = PhotoLoader.size(file) else { return nil }
      clipOverlayWholes[o.clip] = size
      return CropSession(file: file, rotate: 0, range: 0...max(0.1, o.b), at: 0, image: image, size: size, crop: o.crop?.cg, tilt: o.tilt, aspect: aspect, photo: true, overlay: true)
    }
    let src = time >= o.from && time < o.to ? o.source(at: time) : (o.a + o.b) / 2
    let rotate = clipRotation(o.clip)
    guard let (image, size) = await CropSession.frame(file, at: src, rotate: rotate) else { return nil }
    clipOverlayWholes[o.clip] = size
    return CropSession(file: file, rotate: rotate, range: o.a...max(o.a + 0.1, o.b), at: src, image: image, size: size, crop: o.crop?.cg, tilt: o.tilt, aspect: aspect, overlay: true)
  }

  /// Whether the selected overlay follows its person (Auto reframe), and whether it has a crop by hand: never both.
  var selectedClipOverlayReframed: Bool { selectedClipOverlay.map { cut.clipOverlays.indices.contains($0) && cut.clipOverlays[$0].reframed } ?? false }
  var selectedClipOverlayCropped: Bool {
    selectedClipOverlay.map { cut.clipOverlays.indices.contains($0) && (cut.clipOverlays[$0].crop != nil || cut.clipOverlays[$0].tilt != 0) && !cut.clipOverlays[$0].reframed } ?? false
  }
  /// Confirm on "Auto reframe will be removed if you crop the video": taken off at once, one undo step, whatever Crop
  /// does then (the box back to its picture's own shape, as wide).
  func removeClipOverlayReframe() async {
    guard let j = selectedClipOverlay, cut.clipOverlays.indices.contains(j), let whole = await uprightPixels(cut.clipOverlays[j].clip, photo: false) else { return }
    change("Remove auto reframe", remake: false) { $0.setClipOverlayReframe(j, nil, aspect: nil, whole: whole) }
  }
  /// Apply on "Apply auto reframe?": the crop by hand (and Crop's Rotate) taken off, one undo step, and the panel opens.
  func removeClipOverlayCrop() async {
    guard let j = selectedClipOverlay, cut.clipOverlays.indices.contains(j), let whole = await uprightPixels(cut.clipOverlays[j].clip, photo: false) else { return }
    change("Remove crop", remake: false) { $0.setClipOverlayCrop(j, nil, whole: whole, tilt: 0); return true }
  }

  /// The selected overlay's crop (nil: none) and Rotate inside it, one undo step. `whole`: its clip's upright size, what
  /// the crop is in.
  func setClipOverlayCrop(_ r: CGRect?, whole: CGSize, tilt: Double = 0) {
    guard let j = selectedClipOverlay else { return }
    change("Crop", remake: false) { $0.setClipOverlayCrop(j, r, whole: whole, tilt: tilt); return true }
    syncClipOverlayPlayers()
  }

  /// A file's size the right way up, in its own pixels.
  nonisolated static func uprightSize(_ file: URL, photo: Bool) async -> CGSize? {
    if photo {
      guard let size = PhotoLoader.size(file), size.width > 0, size.height > 0 else { return nil }
      return size
    }
    guard let track = try? await AVURLAsset(url: file).loadTracks(withMediaType: .video).first,
          let (size, xf) = try? await track.load(.naturalSize, .preferredTransform) else { return nil }
    let r = CGRect(origin: .zero, size: size).applying(xf)
    return r.width != 0 && r.height != 0 ? CGSize(width: abs(r.width), height: abs(r.height)) : nil
  }
}
