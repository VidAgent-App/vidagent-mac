// Keyframes in the timeline editor:
// - The diamond in the row under the preview, beside Undo, while a clip or photo is selected with the playhead on it: +
//   adds a keyframe at the playhead, − (the playhead on one) takes it off, each one undo step;
// - The diamonds on the selected clip, gold under the playhead, white elsewhere (none drawn when it isn't selected);
// - The selected clip moved, pinched and turned on the preview, which with keyframes changes the one under the playhead
//   or adds one there by itself, as Transform's rulers and Opacity's slider do.
// - The same for a selected overlay: the diamond, the diamonds on its block, and its place, size, turn and Opacity
//   changed at the playhead.
// - And for a selected text or sticker: the diamond, its diamonds on its block, and its place, size, turn and Opacity
//   (the preview's gestures, Basic, Size and Opacity) at the playhead.
import SwiftUI
import VideoAgentCore

extension TimelineEditorModel {
  /// The selected text or sticker, for its keyframes (not Add text's draft, which isn't on the timeline yet).
  var layerKeyframeOwner: TimelineCut.KeyframeOwner? {
    if textDraft == nil, let j = selectedText, cut.texts.indices.contains(j) { return .text(j) }
    if let j = selectedOverlay, cut.overlays.indices.contains(j) { return .sticker(j) }
    return nil
  }
  var trackKeyframeIndex: Int? {
    guard let j = selectedTrack, cut.tracks.indices.contains(j), cut.tracks[j].sound == nil else { return nil }
    return j
  }
  /// The selected auto-caption line on the timeline, for its keyframes.
  var selectedCaptionLine: TimelineCaption? {
    guard let key = selectedCaption else { return nil }
    return captionLines.first { $0.key == key }
  }
  /// Whether the diamond shows: a clip, photo, overlay, text, sticker, sound or auto-caption selected, the playhead on it.
  var keyframeButtonShows: Bool {
    if let line = selectedCaptionLine { return time >= line.start - 0.001 && time <= line.end + 0.001 }
    if let j = trackKeyframeIndex { return time >= cut.tracks[j].from - 0.001 && time <= cut.tracks[j].to + 0.001 }
    if let owner = layerKeyframeOwner, let span = cut.keyframeSpan(owner) { return time >= span.lowerBound - 0.001 && time <= span.upperBound + 0.001 }
    if let j = selectedEffectIndex {
      guard cut.creatorEffects.indices.contains(j), !cut.creatorEffects[j].sliderKeys.isEmpty else { return false }
      return time >= cut.creatorEffects[j].from - 0.001 && time <= cut.creatorEffects[j].to + 0.001
    }
    if let j = selectedClipOverlay {
      guard cut.clipOverlays.indices.contains(j) else { return false }
      return time >= cut.clipOverlays[j].from - 0.001 && time <= cut.clipOverlays[j].to + 0.001
    }
    guard let i = selected, cut.pieces.indices.contains(i) else { return false }
    let start = cut.starts[i]
    return time >= start - 0.001 && time <= start + cut.pieces[i].length + 0.001
  }
  /// Whether the playhead is on one of the selected clip's, overlay's, or caption's keyframes (the diamond reads −).
  var onKeyframe: Bool {
    if let line = selectedCaptionLine { return cut.captionKeyframe(line: line, at: time) != nil }
    if let j = trackKeyframeIndex { return cut.layerKeyframe(.track(j), at: time) != nil }
    if let owner = layerKeyframeOwner { return cut.layerKeyframe(owner, at: time) != nil }
    if let j = selectedEffectIndex { return cut.effectKeyframe(j, at: time) != nil }
    if let j = selectedClipOverlay { return cut.clipOverlayKeyframe(j, at: time) != nil }
    return selected.flatMap { cut.keyframe($0, at: time) } != nil
  }
  /// The diamond: a keyframe added at the playhead, or the one under it taken off. One undo step. A clip already
  /// holding the most keyframes says so instead.
  func toggleKeyframe() {
    if let line = selectedCaptionLine {
      guard keyframeButtonShows else { return }
      pause()
      let at = time
      if cut.captionKeyframe(line: line, at: at) != nil {
        change("Delete keyframe", remake: false) { $0.removeCaptionKeyframe(line: line, at: at) }
      } else if cut.captionEdits.keyframes(for: line.key).count >= Keyframes.most {
        show("A caption can have up to \(Keyframes.most) keyframes", for: 2)
      } else {
        change("Add keyframe", remake: false) { $0.addCaptionKeyframe(line: line, at: at) }
      }
      return
    }
    if let j = trackKeyframeIndex {
      guard keyframeButtonShows else { return }
      pause()
      let at = time
      if cut.layerKeyframe(.track(j), at: at) != nil {
        change("Delete keyframe", remake: false) { $0.removeTrackKeyframe(j, at: at) }
      } else if cut.tracks[j].keyframes.count >= Keyframes.most {
        keyframesFull(.full)
      } else {
        change("Add keyframe", remake: false) { $0.addTrackKeyframe(j, at: at) }
      }
      remix()
      return
    }
    if let owner = layerKeyframeOwner {
      guard keyframeButtonShows else { return }
      pause()
      let at = time
      if cut.layerKeyframe(owner, at: at) != nil {
        change("Delete keyframe", remake: false) { $0.removeLayerKeyframe(owner, at: at) }
      } else if cut.keyframes(owner).count >= Keyframes.most {
        keyframesFull(.full)
      } else {
        change("Add keyframe", remake: false) { $0.addLayerKeyframe(owner, at: at) }
      }
      return
    }
    if let j = selectedEffectIndex {
      guard keyframeButtonShows else { return }
      pause()
      let at = time
      if cut.effectKeyframe(j, at: at) != nil {
        change("Delete keyframe", remake: false) { $0.removeEffectKeyframe(j, at: at) }
      } else if (cut.creatorEffects[j].keyframes?.count ?? 0) >= Keyframes.most {
        show("An effect can have up to \(Keyframes.most) keyframes", for: 2)
      } else {
        change("Add keyframe", remake: false) { $0.addEffectKeyframe(j, at: at) }
      }
      redraw()
      return
    }
    if let j = selectedClipOverlay {
      guard keyframeButtonShows else { return }
      pause()
      let at = time
      if cut.clipOverlayKeyframe(j, at: at) != nil {
        change("Delete keyframe", remake: false) { $0.removeClipOverlayKeyframe(j, at: at) }
      } else if cut.clipOverlays[j].keyframes.count >= Keyframes.most {
        show("An overlay can have up to \(Keyframes.most) keyframes", for: 2)
      } else {
        change("Add keyframe", remake: false) { $0.addClipOverlayKeyframe(j, at: at) }
      }
      syncClipOverlayPlayers()
      return
    }
    guard let i = selected, keyframeButtonShows else { return }
    pause()
    let at = time
    if cut.keyframe(i, at: at) != nil {
      change("Delete keyframe", remake: false) { $0.removeKeyframe(i, at: at) }
    } else if cut.pieces[i].keyframes.count >= Keyframes.most {
      show("A clip can have up to \(Keyframes.most) keyframes", for: 2)
    } else {
      change("Add keyframe", remake: false) { $0.addKeyframe(i, at: at) }
    }
    redraw()
    remix()
  }
  /// The keyframe under the playhead as a name, for the desktop's row diamonds: whose it is (in the order
  /// toggleKeyframe looks) and when, to a thirtieth of a second. Nil off a keyframe.
  var desktopKeyframeKey: String? {
    guard keyframeButtonShows, onKeyframe else { return nil }
    let whose: String
    if let line = selectedCaptionLine { whose = "caption\(line.key)" }
    else if let j = trackKeyframeIndex { whose = "track\(j)" }
    else if let owner = layerKeyframeOwner { whose = "layer\(owner)" }
    else if let j = selectedEffectIndex { whose = "effect\(j)" }
    else if let j = selectedClipOverlay { whose = "overlay\(j)" }
    else if let i = selected { whose = "piece\(i)" }
    else { return nil }
    let tick = Int((time * 30).rounded())
    return "\(whose)@\(tick)"
  }
  /// Whether a row's diamond in the desktop inspector is lit: on a keyframe, the rows clicked on it; every row on a
  /// keyframe made any other way (its rows aren't kept, and it does hold every value).
  func desktopRowKeyed(_ row: String) -> Bool {
    if adjustRowUnkeyed(row) { return false }
    guard let key = desktopKeyframeKey else { return false }
    if let kept = desktopKeyedRows, kept.key == key { return kept.rows.contains(row) }
    if let remembered = desktopKeyedRowHistory[key] { return remembered.contains(row) }
    return true
  }
  /// A row's diamond in the desktop inspector. Off a keyframe it adds one, with that row lit. On the keyframe the rows
  /// were clicked on, another row only lights (the keyframe already holds its value: Scale then Position is one
  /// keyframe, not one added and taken off again), a lit row goes out, and the keyframe is taken off with its last
  /// lit row. Remembers keyed rows per tick across scrubbing away and back so adding a second property never wipes
  /// the entire keyframe.
  func toggleKeyframeRow(_ row: String) {
    if adjustRowUnkeyed(row), let i = selected { keyAdjustRow(row, i); return }
    guard let key = desktopKeyframeKey else {
      desktopKeyedRows = nil
      toggleKeyframe()
      if let made = desktopKeyframeKey {
        desktopKeyedRows = (key: made, rows: [row])
        desktopKeyedRowHistory[made] = [row]
      }
      return
    }
    if var kept = (desktopKeyedRows?.key == key ? desktopKeyedRows : desktopKeyedRowHistory[key].map { (key: key, rows: $0) }) {
      if kept.rows.contains(row) { kept.rows.remove(row) } else { kept.rows.insert(row) }
      if kept.rows.isEmpty {
        desktopKeyedRows = nil
        desktopKeyedRowHistory.removeValue(forKey: key)
        toggleKeyframe()
      } else {
        desktopKeyedRows = kept
        desktopKeyedRowHistory[key] = kept.rows
      }
      return
    }
    desktopKeyedRows = nil
    desktopKeyedRowHistory.removeValue(forKey: key)
    toggleKeyframe()
  }
  /// Whether `row` is one of Adjust's sliders on the selected clip in the desktop inspector, the clip's Adjust not yet on
  /// its keyframes.
  private func adjustRowUnkeyed(_ row: String) -> Bool {
    guard trackKeyframeIndex == nil, layerKeyframeOwner == nil, selectedEffectIndex == nil, selectedClipOverlay == nil,
          let i = selected, cut.pieces.indices.contains(i), Adjust.tools.contains(where: { $0.name == row }) else { return false }
    return !cut.adjustKeyed(i)
  }
  /// An Adjust row's diamond on a clip whose Adjust isn't keyed: Adjust put on its keyframes (one added at the playhead off
  /// a keyframe), the row lit. One undo step; the picture doesn't change.
  private func keyAdjustRow(_ row: String, _ i: Int) {
    guard keyframeButtonShows else { return }
    pause()
    let at = time, wasOn = desktopKeyframeKey
    var result = TimelineCut.KeyframeEdit.unchanged
    change("Add keyframe", remake: false) { result = $0.keyAdjust(i, at: at); return result == .changed }
    keyframesFull(result)
    if let made = desktopKeyframeKey {
      if var kept = desktopKeyedRows, kept.key == made { kept.rows.insert(row); desktopKeyedRows = kept }
      else if wasOn == nil { desktopKeyedRows = (key: made, rows: [row]) }
    }
    redraw()
  }
  /// What a change refused for the most keyframes says.
  func keyframesFull(_ result: TimelineCut.KeyframeEdit) {
    let what: String
    switch trackKeyframeIndex.map({ TimelineCut.KeyframeOwner.track($0) }) ?? layerKeyframeOwner {
    case .track?: what = "A sound"
    case .text?: what = "A text"
    case .sticker?: what = "A sticker"
    default: what = selectedEffectIndex != nil ? "An effect" : selectedClipOverlay != nil ? "An overlay" : "A clip"
    }
    if result == .full { show("\(what) can have up to \(Keyframes.most) keyframes", for: 2) }
  }
  /// A selected text's or sticker's diamonds on its block: where each sits from its start (seconds) and whether the
  /// playhead is on it.
  func layerKeyframeMarks(_ owner: TimelineCut.KeyframeOwner) -> [(offset: Double, here: Bool)] {
    guard let span = cut.keyframeSpan(owner) else { return [] }
    let here = cut.layerKeyframe(owner, at: time)
    return cut.keyframeTimes(owner).map { ($0.time - span.lowerBound, $0.index == here) }
  }
  /// A selected auto-caption's diamonds on its block: where each sits from its start (seconds) and whether the playhead is on it.
  func captionKeyframeMarks(_ line: TimelineCaption) -> [(offset: Double, here: Bool)] {
    let here = cut.captionKeyframe(line: line, at: time)
    return cut.captionKeyframeTimes(line: line).map { ($0.time - line.start, $0.index == here) }
  }
  /// The selected overlay's diamonds on its block: where each sits from its start (seconds) and whether the playhead is
  /// on it.
  func clipOverlayKeyframeMarks(_ j: Int) -> [(offset: Double, here: Bool)] {
    guard cut.clipOverlays.indices.contains(j) else { return [] }
    let from = cut.clipOverlays[j].from, here = cut.clipOverlayKeyframe(j, at: time)
    return cut.clipOverlayKeyframeTimes(j).map { ($0.time - from, $0.index == here) }
  }
  /// Overlay `j` as it is at the playhead: its place, size, turn and Opacity as its keyframes have them now (what the
  /// preview draws and a gesture on it starts from).
  func clipOverlayShown(_ j: Int) -> TimelineCut.ClipOverlayItem {
    var o = clipOverlayDisplayed(cut.clipOverlays[j])
    if o.reframed, let whole = clipOverlayWholes[o.clip], whole.width > 0, let c = o.crop(atSource: min(max(o.source(at: time), o.a), o.b), whole: whole) {
      o.crop = EditDocument.Rect(c)
    }
    guard !o.keyframes.isEmpty, let p = cut.clipOverlayPlace(j, at: time) else { return o }
    if o.mask != nil, o.keyframes.contains(where: { $0.mask != nil }) { o.mask = ShapeMasks.tidy(o.mask(atSource: cut.clipOverlayKeyframeTime(j, at: time))) }
    o.x = p.x; o.y = p.y; o.size = p.size
    o.rotate = abs(p.rotate) < 1e-9 ? nil : p.rotate
    o.opacity = p.opacity >= 0.9995 ? nil : p.opacity
    return o
  }
  /// The currently active keyframe owner across all track types.
  var activeKeyframeOwner: TimelineCut.KeyframeOwner? {
    if let j = trackKeyframeIndex { return .track(j) }
    if let owner = layerKeyframeOwner { return owner }
    if let j = selectedEffectIndex, cut.creatorEffects.indices.contains(j) { return .effect(j) }
    if let j = selectedClipOverlay, cut.clipOverlays.indices.contains(j) { return .clipOverlay(j) }
    if let i = selected, cut.pieces.indices.contains(i) { return .piece(i) }
    return nil
  }
  /// Number of keyframes on the currently selected item.
  var activeKeyframeCount: Int {
    guard let owner = activeKeyframeOwner else { return 0 }
    return cut.keyframeTimes(owner).count
  }
  /// The selected clip's diamonds on the timeline: where each sits from the clip's start (seconds) and whether the
  /// playhead is on it.
  func keyframeMarks(_ i: Int) -> [(offset: Double, here: Bool)] {
    guard cut.pieces.indices.contains(i) else { return [] }
    let start = cut.starts[i], here = cut.keyframe(i, at: time)
    return cut.keyframeTimes(i).map { ($0.time - start, $0.index == here) }
  }
  /// A gesture began on the selected clip on the preview: what each change is worked out from.
  func beginClipPlace() {
    markLayerGestureActive(true)
    pause()
    if clipPlaceBase == nil { clipPlaceBase = cut }
  }
  /// The selected clip placed on the preview (dragged, pinched, turned): its place in the edit's pixels, size and turn
  /// (the turn as the gesture took it, past a full turn too), worked out from the cut when the gesture began. With
  /// keyframes, on the one under the playhead or one added there; back where it began, nothing changed and no keyframe.
  func placeSelected(x: Double, y: Double, zoom: Double, rotate: Double) {
    guard let base = clipPlaceBase, let i = placing, base.pieces.indices.contains(i) else { return }   // (the selected clip, or under Aspect ratio's row the one at the playhead)
    let at = time, W = frameSize.width, H = frameSize.height
    let z = (min(TimelineCut.largestZoom, max(0.1, zoom)) * 1000).rounded() / 1000
    // (as far as its zoom needs to bring any part of it to the middle: a clip grown 20 times moves 20 frames)
    let reach = max(1, z)
    let x = (min(W * reach, max(-W * reach, x)) * 10).rounded() / 10, y = (min(H * reach, max(-H * reach, y)) * 10).rounded() / 10
    let r = (min(Keyframes.turns, max(-Keyframes.turns, rotate)) * 10).rounded() / 10
    var next = base
    let keyed = !next.pieces[i].shownKeyframes.isEmpty
    let result = next.setTransform(i, at: at, nearestTurn: false, keepShown: true) { t in
      // (a clip without keyframes keeps one turn of the circle, as before)
      let turn = keyed ? r : LayerPlace.tidy(r)
      t.x = x == 0 ? nil : x; t.y = y == 0 ? nil : y; t.zoom = z == 1 ? nil : z; t.rotate = turn == 0 ? nil : turn
    }
    keyframesFull(result)
    setPlacementCut(next, at: i)
  }
  /// A gesture's step left open (a cancelled one) closed before any other change, so nothing else joins it.
  func closeClipPlace() { endClipPlace("Move") }
  /// The gesture ended (or was cancelled): one undo step named by what was done, none when nothing changed.
  func endClipPlace(_ name: String) {
    guard let base = clipPlaceBase else { return }
    clipPlaceBase = nil
    markLayerGestureActive(false)
    finishPhotoPlacement()
    recordStep(from: base, name: name)
  }
}

/// The add-keyframe diamond: a diamond with the edge behind it and a + or − sign.
struct KeyframeButtonIcon: View {
  let minus: Bool
  var size: CGFloat = 40
  var body: some View {
    Canvas { ctx, size in
      let c = CGPoint(x: size.width / 2 - 2, y: size.height / 2), r: CGFloat = 8
      var d = Path()
      d.move(to: CGPoint(x: c.x, y: c.y - r)); d.addLine(to: CGPoint(x: c.x + r, y: c.y)); d.addLine(to: CGPoint(x: c.x, y: c.y + r))
      d.addLine(to: CGPoint(x: c.x - r, y: c.y)); d.closeSubpath()
      ctx.stroke(d, with: .color(VA.text), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
      var back = Path()                                // the edge behind, to its right
      back.move(to: CGPoint(x: c.x + 4, y: c.y - r + 1)); back.addLine(to: CGPoint(x: c.x + r + 4, y: c.y)); back.addLine(to: CGPoint(x: c.x + 4, y: c.y + r - 1))
      ctx.stroke(back, with: .color(VA.text), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
      var sign = Path()
      let s = CGPoint(x: c.x - r - 1, y: c.y - r)
      sign.move(to: CGPoint(x: s.x - 3, y: s.y)); sign.addLine(to: CGPoint(x: s.x + 3, y: s.y))
      if !minus { sign.move(to: CGPoint(x: s.x, y: s.y - 3)); sign.addLine(to: CGPoint(x: s.x, y: s.y + 3)) }
      ctx.stroke(sign, with: .color(VA.text), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
    }
    .frame(width: size, height: size)
  }
}

/// The selected clip's keyframes on its block: gold under the playhead, white elsewhere.
struct KeyframeDiamonds: View, Equatable {
  let marks: [(offset: Double, here: Bool)]
  let pps: Double
  /// Optional click-to-snap callback (receives the tapped diamond's offset in seconds from block start).
  var onTap: ((Double) -> Void)? = nil
  static let red = Color(red: 0xfe / 255, green: 0x26 / 255, blue: 0x4c / 255)
  /// The same diamonds: drawn again only when one moves or the active one changes, not on every tick of the playhead that
  /// works them out (TimelineStrip's PlayheadReader).
  static func == (a: Self, b: Self) -> Bool {
    a.pps == b.pps && a.marks.count == b.marks.count && zip(a.marks, b.marks).allSatisfy { $0.offset == $1.offset && $0.here == $1.here }
  }
  var body: some View {
    ZStack(alignment: .topLeading) {
      Canvas { ctx, size in
        let w: CGFloat = 15, h: CGFloat = 22, mid = size.height / 2
        let activeFill = VA.gold
        let activeStroke: Color = .white
        // the white ones first, so the active one is on top where two touch
        for m in marks.sorted(by: { !$0.here && $1.here }) {
          let x = CGFloat(m.offset * pps)
          guard x > -w, x < size.width + w else { continue }
          var d = Path()
          d.move(to: CGPoint(x: x, y: mid - h / 2)); d.addLine(to: CGPoint(x: x + w / 2, y: mid)); d.addLine(to: CGPoint(x: x, y: mid + h / 2))
          d.addLine(to: CGPoint(x: x - w / 2, y: mid)); d.closeSubpath()
          ctx.fill(d, with: .color(m.here ? activeFill : .white))
          ctx.stroke(d, with: .color(m.here ? activeStroke : .black.opacity(0.35)), lineWidth: m.here ? 1.5 : 0.75)
        }
      }
      .allowsHitTesting(false)
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}

/// The selected clip moved with a drag, pinched and turned, wherever the gesture is on the preview (including over
/// an unselected guide text, sticker, or overlay), alongside child clicks (mirroring `ClipOverlayPreviewFingers`).
/// `PlaceFingers` (VideoAgentCore) keeps each part's start and says when the gesture's one undo step comes.
struct ClipPlacePreviewFingers: ViewModifier {
  let model: TimelineEditorModel
  let panelAllows: Bool
  let sampling: Bool
  @State private var size = CGSize.zero
  @State private var fingers = PlaceFingers()
  @GestureState private var dragging = false
  @GestureState private var pinching = false
  @GestureState private var twisting = false

  private var active: Bool { ClipPlaceLayer.isActive(model: model, panelAllows: panelAllows, sampling: sampling) }

  func body(content: Content) -> some View {
    let k = size.width > 0 ? model.frameSize.width / size.width : 1          // the edit's pixels a point
    let drag = DragGesture(minimumDistance: 6)
      .updating($dragging) { _, state, _ in state = true }
      .onChanged { v in update { fingers.move(dx: Double(v.translation.width * k), dy: Double(v.translation.height * k), now: $0) } }
      .onEnded { _ in ended(.move) }
    let pinch = MagnifyGesture()
      .updating($pinching) { _, state, _ in state = true }
      .onChanged { v in update { fingers.size(Double(v.magnification), now: $0) } }
      .onEnded { _ in ended(.size) }
    let twist = RotateGesture()
      .updating($twisting) { _, state, _ in state = true }
      .onChanged { v in update { fingers.turn(v.rotation.degrees, now: $0) } }
      .onEnded { _ in ended(.turn) }
    let on = active
    content
      .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
      .simultaneousGesture(on ? drag : nil)
      .simultaneousGesture(on ? pinch : nil)
      .simultaneousGesture(on ? twist : nil)
      .onChange(of: on) { _, now in if !now, fingers.going { fingers.reset(); model.closeClipPlace() } }
      .onChange(of: dragging) { _, going in if !going, fingers.going { ended(.move) } }
      .onChange(of: pinching) { _, going in if !going, fingers.going { ended(.size) } }
      .onChange(of: twisting) { _, going in if !going, fingers.going { ended(.turn) } }
      .onDisappear { if fingers.going { fingers.reset(); model.closeClipPlace() } }
  }

  /// The clip's place now, changed by a part, sent to the model (worked out there from the cut the gesture began on).
  private func update(_ f: (PlaceFingers.Place) -> PlaceFingers.Place?) {
    // (a step the model closed for another change, a cancelled gesture's: this one begins anew)
    if fingers.going, model.clipPlaceBase == nil { fingers.reset() }
    if !fingers.going { model.beginClipPlace() }
    let t = model.placingTransform
    guard let p = f(PlaceFingers.Place(x: t.x ?? 0, y: t.y ?? 0, zoom: t.zoom ?? 1, rotate: t.rotate ?? 0)) else { return }
    model.placeSelected(x: p.x, y: p.y, zoom: p.zoom, rotate: p.rotate)
  }
  /// A part ended: the one undo step once none are left.
  private func ended(_ part: PlaceFingers.Part) {
    if let name = fingers.end(part) { model.endClipPlace(name) }
  }
}
