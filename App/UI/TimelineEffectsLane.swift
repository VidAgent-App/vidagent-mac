// The effects lane: Effects (the tool finder's Video Effects) opens its row, ‹ · Video effects, and the lane. A picked
// effect is a purple block at the playhead, about three seconds long, named for what it plays on and what it is ("Main
// video | Zoom Lens"), not selected (the row stays up); one picked in the Browser's Effects tab lands selected. Tapped,
// a block is selected: its ends trim it, a drag slides it along the lane and up or down a row, across cuts, as far as
// the video's end; two at the same moment sit on two rows. Its row: « · Adjust · Replace effect · Duplicate · Object ·
// Delete · Layers. Picked in the Browser's Effects tab with a clip or an overlay selected, an effect is that one's own.
// The blocks are the edit's effects (TimelineCutEffects.swift), each at its own times.
import SwiftUI
import VideoAgentCore

/// A block on one of the lanes under the main track that are selected by their own id.
enum LaneBlock: Equatable {
  case effect(String)
  case filter(String)
  case graphic(String)
}

/// The panel open for those lanes: Video effects' tiles (a pick, or Replace effect), Object, Layers (the
/// selected block's lane), or a filter block's Filters · Adjust.
enum BlockPanel: Equatable {
  /// `effectAdjust`: the selected effect block's Adjust (EffectAdjustPanel), the preview looping the block.
  case pickEffect, replaceEffect, effectObject, layers, filterLook, effectAdjust
}

/// Whose own effect a Video effects panel picks, or an Adjust sets: an overlay, by its name (ClipOverlayTag, which
/// follows it through Layers and a drag to another row), or a main-track clip, by its place (the clip stays selected
/// while its Effects is open, so it doesn't move meanwhile).
enum EffectOwner: Equatable {
  case overlay(Int)
  case clip(Int)
  var overlayTag: Int? { if case .overlay(let t) = self { return t }; return nil }
}

/// How the block lanes sit in the strip, under the overlay lane: a row each (three at most shown, deeper ones sharing the
/// last).
enum BlockLanes {
  static let rowStep: CGFloat = 34
  static let blockHeight: CGFloat = 30
  static let rowsShown = 3
  /// The effects lane's purple ("Main video" sits in a lighter chip on it).
  static let effectColor = Color(red: 0.45, green: 0.38, blue: 0.98)

  @MainActor static func effectRows(_ m: TimelineEditorModel) -> Int {
    guard !m.cut.creatorEffects.isEmpty else { return 0 }
    return desktopEffectRows(m).lower
  }
  /// The Mac's places for effects rows among its upper tracks, bottom to top: under the text rows (0), over them and
  /// under the auto captions' (1), over those and under the stickers' (2), over everything (3). DesktopTrackLayout lays
  /// them.
  static let effectPlaces = 4
  /// The bands the Mac shows, bottom to top (TimelineCut.layerBands, the captions' when it has their rows).
  static func desktopBands(cut: TimelineCut, hasCaptions: Bool) -> [LayerBand] {
    (cut.texts.isEmpty ? [] : [.texts]) + (hasCaptions && cut.captionEdits.on ? [.captions] : [])
      + (cut.overlays.isEmpty ? [] : [.stickers])
  }
  @MainActor static func desktopBands(_ m: TimelineEditorModel) -> [LayerBand] {
    desktopBands(cut: m.cut, hasCaptions: !m.captionLines.isEmpty)
  }
  /// The place of gap g among `bands` (TimelineCut.effectGap): under them all, just over band g − 1, over them all.
  static func place(ofGap g: Int, bands: [LayerBand]) -> Int {
    g <= 0 ? 0 : g >= bands.count ? effectPlaces - 1 : bands[g - 1].rawValue + 1
  }
  /// The gap among `bands` a place stands at: how many of them are under it.
  static func gap(ofPlace p: Int, bands: [LayerBand]) -> Int { bands.filter { $0.rawValue < p }.count }
  /// Each of the Mac's `effectPlaces` places' row count, from `cut` and whether captions have rows (for `LaneShape`).
  static func desktopEffectPlaces(cut: TimelineCut, hasCaptions: Bool) -> [Int] {
    guard !cut.creatorEffects.isEmpty else { return [Int](repeating: 0, count: effectPlaces) }
    let bands = desktopBands(cut: cut, hasCaptions: hasCaptions)
    let gaps = cut.effectGaps(bands: bands)
    var places = [Int](repeating: 0, count: effectPlaces)
    for g in gaps {
      let p = place(ofGap: g.gap, bands: bands)
      places[p] = max(places[p], min(g.row, rowsShown - 1) + 1)
    }
    return places
  }
  /// On the Mac: each effect's row as the track headers number them, place by place (`places`: each one's row count,
  /// `effectPlaces` of them), those under the text rows first (0..<lower), then those over them, over the captions' and
  /// over everything (lower..<lower + over): an effect covers what's drawn behind it (TimelineCut.effectGap), so its
  /// block sits over those rows and under the rest. Each place `rowsShown` rows at most.
  @MainActor static func desktopEffectRows(_ m: TimelineEditorModel) -> (rows: [Int], places: [Int], lower: Int, over: Int) {
    let bands = desktopBands(m)
    let gaps = m.cut.effectGaps(bands: bands)
    let at = gaps.map { place(ofGap: $0.gap, bands: bands) }
    var places = [Int](repeating: 0, count: effectPlaces)
    for (j, g) in gaps.enumerated() { places[at[j]] = max(places[at[j]], min(g.row, rowsShown - 1) + 1) }
    let first = places.indices.map { places[..<$0].reduce(0, +) }
    return (gaps.indices.map { first[at[$0]] + min(gaps[$0].row, rowsShown - 1) }, places, places[0], places[1...].reduce(0, +))
  }
  @MainActor static func filterRows(_ m: TimelineEditorModel) -> Int {
    guard !m.cut.filterBlocks.isEmpty else { return 0 }
    return min(rowsShown, (m.cut.filterRows.max() ?? 0) + 1)
  }
  /// The filter lane's magenta, and the darker chip its name sits in.
  static let filterColor = Color(red: 0.835, green: 0.208, blue: 0.976)
  static let filterChip = Color(red: 0.62, green: 0.1, blue: 0.75)
  /// Native timeline Graphics lane teal and chip accent.
  static let graphicColor = Color(red: 0.12, green: 0.68, blue: 0.72)
  static let graphicChip = Color(red: 0.08, green: 0.45, blue: 0.50)
  @MainActor static func graphicRows(_ m: TimelineEditorModel) -> Int {
    guard !m.cut.graphicClips.isEmpty else { return 0 }
    return min(rowsShown, (m.cut.graphicRows.max() ?? 0) + 1)
  }
  /// How tall the block lanes are: the effects lane, then the filter lane, then the graphics lane under it.
  @MainActor static func height(_ m: TimelineEditorModel) -> CGFloat {
    rowStep * CGFloat(effectRows(m) + (!m.cut.creatorEffects.isEmpty ? desktopEffectRows(m).over : 0) + filterRows(m) + graphicRows(m))
  }

}

// MARK: - the model's side

extension TimelineEditorModel {
  /// The Inspector shows one of the lanes' rows or panels (BlockBar).
  var blockBarShown: Bool { blockPanel != nil || selectedEffectIndex != nil || selectedFilterIndex != nil || selectedGraphicIndex != nil || effectsOpen || filtersOpen }

  /// The selected effect block, by its place in the list.
  var selectedEffectIndex: Int? {
    guard case .effect(let id)? = selectedBlock else { return nil }
    return cut.effectIndex(id: id)
  }

  /// Effects opened (`effectsOpen`), with the selection let go.
  func openEffects() {
    pause()
    selected = nil; selectedTrack = nil; selectedText = nil; selectedCaption = nil; selectedOverlay = nil; selectedClipOverlay = nil
    selectedBlock = nil
    effectsOpen = true
  }

  /// Effects' row closed (its ‹), or given way to something else.
  func closeEffects() {
    effectsOpen = false
    filtersOpen = false
    if selectedBlock != nil { selectedBlock = nil }
    if blockPanel != nil { closeBlockPanel() }
  }

  /// Video effects' tiles: from Effects' row or the Browser's Effects tab (its pick a block on the effects lane).
  func openEffectPicker() {
    pause()
    effectPicked = nil
    blockPanel = .pickEffect
  }

  /// The lanes' panel closed (its ✓).
  func closeBlockPanel() {
    if blockPanel == .effectAdjust { endEffectAdjust() }   // (its changes one undo step, the playhead back)
    pause()
    if blockPanel == .filterLook { finishFilterLook() }
    blockPanel = nil
    effectPicked = nil
  }

  /// A tile picked in Video effects. From Effects (openEffects) the first lands as a block at the playhead, not
  /// selected; another pick while the panel's open changes that block (and its length, the new pick's own), and None
  /// takes it off. In Replace effect, the selected block becomes the pick, at its times. Each is one undo step; the
  /// block plays once its effect can be drawn.
  func pickEffect(_ t: CreatorEffects.Template?) {
    if let t, !EditorHostRuntime.shared.requestAssetAccess(.effect, id: t.id, builtIn: true) { return }
    pause()
    if blockPanel == .replaceEffect {
      guard let t, let i = selectedEffectIndex else { return }
      if cut.creatorEffects[i].overlayID != nil, !EditDocument.CreatorEffect.playsOnAnOverlay(t.effect().kind) {
        show("That effect plays on the main video only", for: 2); return
      }
      let id = cut.creatorEffects[i].id
      change("Replace effect", remake: false) { c in c.replaceEffect(i, with: t); return true }
      effectReplay = id
      return
    }
    // (on an overlay alone: one of VidAgent's own video effects, which draw on any picture)
    if let t, effectPicked.flatMap(cut.effectIndex(id:)).map({ cut.creatorEffects[$0].overlayID != nil }) == true,
       !EditDocument.CreatorEffect.playsOnAnOverlay(t.effect().kind) {
      show("That effect plays on the main video only", for: 2); return
    }
    if let id = effectPicked, let i = cut.effectIndex(id: id) {
      if let t {
        change("Effect", remake: false) { c in c.replaceEffect(i, with: t, length: t.length ?? TimelineCut.effectLength); return true }
        effectReplay = id
      } else {
        change("Effect", remake: false) { $0.deleteEffect(i) }
        effectPicked = nil
      }
      return
    }
    guard let t else { return }
    var at = time
    if let i = selected, cut.pieces.indices.contains(i) {
      // (a clip's start, tidied to the thousandth: a sum of clip lengths can be a hair under one, 0.7 + 0.1 being 0.7999…,
      // and addEffect, rounding a playhead down, would take it a thousandth into the clip before)
      let s = (cut.starts[i] * 1000).rounded() / 1000
      if time < s - 1e-9 || time >= s + cut.pieces[i].length - 1e-9 { at = s }
    }
    var made: Int?
    change("Effect", remake: false) { c in
      made = c.addEffect(t.effect(), at: at, length: t.length ?? TimelineCut.effectLength)
      if let m = made { c.coverEverything(effect: m) }
      return made != nil
    }
    guard let made else { show(CreatorEffects.limitMessage, for: 3); return }
    effectPicked = cut.creatorEffects[made].id
    effectReplay = effectPicked
  }

  /// The block just picked plays once, from its start to its end, as soon as its effect can be drawn (called when the
  /// preview's effects are ready), unless something's moved on since.
  func playPickedEffect() {
    guard let id = effectReplay else { return }
    effectReplay = nil
    guard !playing, let e = cut.drawnEffects.first(where: { $0.id == id }) else { return }
    #if DEBUG
    lastReplay = look.effectActive(e.from + 0.01) ? "effect ready" : "effect not ready"
    #endif
    playOnce(from: e.from, to: e.to)
  }

  func selectEffectBlock(_ i: Int) {
    guard cut.creatorEffects.indices.contains(i) else { return }
    pause()
    let e = cut.creatorEffects[i]
    // (Video effects' next pick would change the block it picked, and the filter panel would make or change a filter block)
    if blockPanel == .pickEffect || blockPanel == .filterLook || blockPanel == .effectAdjust { closeBlockPanel() }
    if selectedEffectIndex == i { return }   // (the desktop's click keeps it, as a clip's)
    selectedBlock = .effect(e.id)
    if time < e.from - 1e-9 || time >= e.to - 1e-9 { scrub(to: e.from) }
  }

  func duplicateEffectBlock() {
    guard let i = selectedEffectIndex else { return }
    pause()
    var made: Int?
    change("Duplicate", remake: false) { c in made = c.duplicateEffect(i); return made != nil }
    guard let made else { show(CreatorEffects.limitMessage, for: 3); return }
    selectedBlock = .effect(cut.creatorEffects[made].id)
  }

  func deleteEffectBlock() {
    guard let i = selectedEffectIndex else { return }
    pause()
    change("Delete", remake: false) { $0.deleteEffect(i) }
    selectedBlock = nil
  }

  /// Layers' Front and Back.
  func arrangeEffectBlock(front: Bool) {
    guard let i = selectedEffectIndex else { return }
    change("Layers", remake: false) { c in c.arrangeEffect(i, front: front); return true }
  }

  func setEffectObject(overlay j: Int) {
    guard let i = selectedEffectIndex, cut.clipOverlays.indices.contains(j) else { return }
    guard EditDocument.CreatorEffect.playsOnAnOverlay(cut.creatorEffects[i].kind) else { show("That effect plays on the main video only", for: 2); return }
    change("Object: Overlay", remake: false) { c in c.setEffectOverlay(i, overlay: j) }
    syncClipOverlayPlayers()
  }

  /// Object: every video, or the main video.
  func setEffectObject(allVideos: Bool) {
    guard let i = selectedEffectIndex else { return }
    let wasOverlay = cut.creatorEffects[i].overlayID != nil
    change(allVideos ? "Object: All videos" : "Object: Main video", remake: false) { c in c.setEffectObject(i, allVideos: allVideos); return true }
    if wasOverlay { syncClipOverlayPlayers() }
  }

  /// Adjust: the block's settings while its panel is open, one undo step when it closes. The preview plays the block
  /// round and round, so a slider is set watching the effect. A block with keyframes isn't played: its sliders go on the
  /// keyframe at the playhead, which has to stay put. A pick in the Browser's Effects tab with an overlay or a clip
  /// selected: its own effect, for as long as it and going with it; another pick changes it, None
  /// takes it off, and its tile tapped again opens its Adjust. Each is one undo step; it plays once, over the overlay or
  /// the clip, when it can be drawn.
  @discardableResult
  func pickOwnEffect(_ t: CreatorEffects.Template?, on owner: EffectOwner) -> Bool {
    let own = ownEffect(of: owner)
    if let t, let own, own.kind == t.effect().kind {
      return true
    }
    guard let t else {
      guard own != nil else { return false }
      change("Effect", remake: false) { c in self.setOwnEffect(&c, owner, nil) }
      effectPicked = nil
      if owner.overlayTag != nil { syncClipOverlayPlayers() }
      return true
    }
    let e = t.effect()
    var set = false
    change("Effect", remake: false) { c in set = self.setOwnEffect(&c, owner, e); return set }
    guard set else { show(CreatorEffects.limitMessage, for: 3); return false }
    if owner.overlayTag != nil { syncClipOverlayPlayers() }
    effectPicked = e.id
    effectReplay = e.id
    return true
  }

  /// The own effect of an overlay (by its name) or a clip (by its place) as it plays, nil for none or when it's gone.
  func ownEffect(of owner: EffectOwner) -> EditDocument.CreatorEffect? {
    switch owner {
    case .overlay(let tag): return clipOverlayIndex(tag: tag).flatMap(cut.clipOverlayOwnEffect)
    case .clip(let i): return cut.pieceOwnEffect(i)
    }
  }
  /// Its own effect set to `e` in `c` (nil takes it off): false when it can't be.
  private func setOwnEffect(_ c: inout TimelineCut, _ owner: EffectOwner, _ e: EditDocument.CreatorEffect?) -> Bool {
    switch owner {
    case .overlay(let tag):
      guard let j = c.clipOverlays.firstIndex(where: { $0.tag.value == tag }) else { return false }
      return c.setClipOverlayOwnEffect(j, e)
    case .clip(let i): return c.setPieceOwnEffect(i, e)
    }
  }

  func beginEffectAdjust() {
    guard let i = selectedEffectIndex else { return }
    pause(); beginPanel("Adjust")
    blockPanel = .effectAdjust
    let e = cut.creatorEffects[i], to = min(e.to, cut.videoLength)
    if (e.keyframes ?? []).isEmpty, to - e.from > 0.1 {
      effectLoop = (from: e.from, to: to, back: time)
      playEffectLoop()
    }
  }
  /// Adjust's ✓, or its block let go: the loop stops and the playhead goes back where it was when Adjust opened.
  func endEffectAdjust() {
    guard blockPanel == .effectAdjust else { return }
    blockPanel = nil
    if let l = effectLoop { effectLoop = nil; pause(); scrub(to: l.back) }
    endPanel("Adjust")
  }
  func adjustEffect(_ e: EditDocument.CreatorEffect) {
    // (at the playhead: a slider on its keyframe there, or on one added there between keyframes; with none, the whole
    // block's)
    guard let i = cut.effectIndex(id: e.id) else { return }
    // (a block with keyframes takes a slider on the keyframe at the playhead: playing, it's stopped first, or each tick
    // would add another)
    if playing, !(cut.creatorEffects[i].keyframes ?? []).isEmpty { pause() }
    var next = cut
    keyframesFull(next.setEffect(i, e, at: time))
    setCut(next)
  }
  /// The selected effect block's diamonds on its lane: where each sits from its start (seconds) and whether the playhead
  /// is on it.
  func effectKeyframeMarks(_ j: Int) -> [(offset: Double, here: Bool)] {
    guard cut.creatorEffects.indices.contains(j) else { return [] }
    let from = cut.creatorEffects[j].from, here = cut.effectKeyframe(j, at: time)
    return cut.effectKeyframeTimes(j).map { ($0.time - from, $0.index == here) }
  }

  /// After an undo or a redo: a selected block that isn't in the cut any more is let go (a redo would bring it back
  /// selected without its row showing properly).
  func dropMissingBlock() {
    if case .effect(let id)? = selectedBlock, cut.effectIndex(id: id) == nil { selectedBlock = nil }
    if case .filter(let id)? = selectedBlock, cut.filterIndex(id: id) == nil { selectedBlock = nil }
    if case .graphic(let id)? = selectedBlock, cut.graphicIndex(id: id) == nil { selectedBlock = nil }
  }

  /// What a block is called on the lane: what it plays on, and its effect.
  static func effectName(_ e: EditDocument.CreatorEffect) -> (on: String, name: String) {
    (e.onAllVideos ? "All videos" : e.overlayID != nil ? "Overlay" : "Main video", CreatorEffects.template(e.kind)?.name ?? e.kind)
  }

  /// A block moved or trimmed on its lane, catching on the playhead, the cuts and the other lanes' edges: one undo step
  /// when the drag ends (endEffectDrag). Moved, it also goes to the row the pointer is over (`effectDragRows` down from
  /// its own); slid or trimmed, it keeps its row while that has room, and otherwise takes the next row down.
  func dragEffect(_ id: String, _ how: TrackDrag, by moved: Double) {
    pause()
    // (a drag of another block, or one whose end never came: it starts from the cut as it is now)
    if effectDrag?.id != id {
      if let startIdx = cut.effectIndex(id: id), isRowLocked(.effect, row: clampedRow(.effect, index: startIdx)) { return }
      if let startIdx = cut.filterIndex(id: id), isRowLocked(.filter, row: clampedRow(.filter, index: startIdx)) { return }
      if let startIdx = cut.graphicIndex(id: id), isRowLocked(.graphic, row: clampedRow(.graphic, index: startIdx)) { return }
      effectDrag = (cut, id); effectDragRows = 0; effectDragTop = nil
      // (the rows the pointer is read against stay as they were when the drag began, so a block that changes places
      // mid-drag, the rows moving with it, doesn't flick back)
      effectDragLayout = cut.effectIndex(id: id) != nil ? DesktopTrackLayout(model: self) : nil
    }
    guard let d = effectDrag, let j = d.base.effectIndex(id: d.id) else {
      if effectDrag?.base.graphicIndex(id: id) != nil { dragGraphic(id, how, by: moved) } else { dragFilter(id, how, by: moved) }
      return
    }
    var next = d.base
    let e = d.base.creatorEffects[j]
    let points = d.base.snapPoints().filter { abs($0 - e.from) > 1e-6 && abs($0 - e.to) > 1e-6 } + (how == .move ? [time] : [])
    let edges = how == .move ? [e.from + moved, e.to + moved] : [(how == .start ? e.from : e.to) + moved]
    let seconds = moved + snapShift(edges, to: points)
    switch how {
    case .move: next.moveEffect(j, to: e.from + seconds)
    case .start: next.trimEffectStart(j, to: e.from + seconds)
    case .end: next.trimEffectEnd(j, to: e.to + seconds)
    }
    // Moved to another place among the text, caption and sticker rows it goes there in the order they're
    // drawn in, covering those under it and not those over it; while it changes places, it keeps its row there
    let bands = BlockLanes.desktopBands(self)
    let gap = how == .move ? effectDragY.flatMap { y in effectDragLayout.flatMap { Self.effectDragGap(from: d.base, j, fingerY: y, layout: $0, bands: bands) } } : nil
    let beforeSettle = next
    var at = next.settleEffect(j, from: d.base, rows: how == .move && gap == nil ? effectDragRows : 0)
    if !respectsRowLocks(.effect, baseRows: d.base.effectRows, nextRows: next.effectRows, draggedIndex: at, baseIDs: d.base.creatorEffects.map(\.id), nextIDs: next.creatorEffects.map(\.id), maxRow: BlockLanes.rowsShown - 1) {
      var fallback = beforeSettle
      let fallbackAt = fallback.settleEffect(j, from: d.base, rows: 0)
      guard respectsRowLocks(.effect, baseRows: d.base.effectRows, nextRows: fallback.effectRows, draggedIndex: fallbackAt, baseIDs: d.base.creatorEffects.map(\.id), nextIDs: fallback.creatorEffects.map(\.id), maxRow: BlockLanes.rowsShown - 1) else { return }
      next = fallback
      at = fallbackAt
    }
    if let gap { next.placeEffect(at, gap: gap, bands: bands) }
    setCut(next)
    // the playhead stays on the edge being trimmed and the preview shows that moment, as a text's
    if how == .start { scrub(to: next.creatorEffects[at].from) } else if how == .end { scrub(to: max(next.creatorEffects[at].from, next.creatorEffects[at].to - 1.0 / 30)) }
  }
  /// A Mac effect block (`base`'s effect j) dragged with the pointer at strip y `fingerY`: the gap among `bands` the place
  /// it's over stands at (DesktopTrackLayout.effectPlace, in the layout as the drag began), when that isn't where it is.
  /// Nil: it stays at its gap.
  static func effectDragGap(from base: TimelineCut, _ j: Int, fingerY y: CGFloat, layout dl: DesktopTrackLayout, bands: [LayerBand]) -> Int? {
    guard base.creatorEffects.indices.contains(j) else { return nil }
    let want = BlockLanes.gap(ofPlace: dl.effectPlace(atY: y), bands: bands)
    return want == base.effectGap(j, bands: bands) ? nil : want
  }
  func endEffectDrag(_ name: String) {
    finishDrag()
    effectDragRows = 0; effectDragTop = nil; effectDragY = nil; effectDragLayout = nil
    guard let d = effectDrag else { return }
    effectDrag = nil
    recordStep(from: d.base, name: name)
  }
  /// Where the strip's top was on the screen when the drag began, and how far it has moved since (down: positive): the
  /// strip moves when the lane gains or loses a row mid-drag, which a level pointer mustn't read as a row.
  func effectDragDrift(top: CGFloat) -> CGFloat {
    guard let from = effectDragTop else { effectDragTop = top; return 0 }
    return top - from
  }
}

// MARK: - the lane in the strip

/// The effects lane's blocks and the selected one's handles, drawn in the strip from `top` (under the overlay lane), in
/// the lanes' own points (TimelineStrip: a time's place is time × pps; the strip scrolls them under the playhead).
struct EffectLane: View, Equatable {
  let model: TimelineEditorModel
  let effects: [EditDocument.CreatorEffect]
  var hiddenIDs: Set<String> = []
  let rows: [Int]
  let pps: Double
  let top: CGFloat
  /// Where the strip's top is on the screen.
  let stripTop: CGFloat
  let selectedIndex: Int?
  var dragID: String? = nil
  var viewportHeight: CGFloat = 600
  let lockedRows: Set<MacTrackRowID>
  let lockedLanes: Set<MacLaneKind>
  let hiddenRows: Set<MacTrackRowID>
  let hiddenLanes: Set<MacLaneKind>
  /// Each block's y in the strip (its row's in either FX band: DesktopTrackLayout.effectRowY), its row then
  /// the headers' number (BlockLanes.desktopEffectRows).
  let rowYs: [CGFloat]

  static func == (a: Self, b: Self) -> Bool {
    a.model === b.model && arrayEqualFast(a.effects, b.effects) && a.hiddenIDs == b.hiddenIDs && arrayEqualFast(a.rows, b.rows) && a.rowYs == b.rowYs
      && a.pps == b.pps && a.top == b.top && a.stripTop == b.stripTop
      && a.selectedIndex == b.selectedIndex && a.dragID == b.dragID && a.viewportHeight == b.viewportHeight
      && ((a.lockedRows == b.lockedRows && a.lockedLanes == b.lockedLanes
          && a.hiddenRows == b.hiddenRows && a.hiddenLanes == b.hiddenLanes))
  }

  var body: some View {
    let viewH = max(200, viewportHeight)
    StripPageReader(model: model) { page in
      ZStack(alignment: .topLeading) {
        ForEach(Array(effects.enumerated()), id: \.element.id) { j, e in
          if !hiddenIDs.contains(e.id) {
            let x = e.from * pps, w = max(24, (e.to - e.from) * pps)
            let visualRow = visualRow(j)
            let by = y(j, visualRow)
            let pinned = selectedIndex == j || dragID == e.id
            let visibleY = by + BlockLanes.blockHeight >= -40 && by <= viewH + 40
            if (visibleY && page.overlaps(from: x, width: w)) || pinned {
              block(j, e, x: x, y: by, row: rows[j], visualRow: visualRow)
                .opacity(model.isRowHidden(.effect, row: visualRow) ? 0.35 : 1)
            }
          }
        }
        if let j = selectedIndex, effects.indices.contains(j) {
          let visualRow = visualRow(j)
          if !model.isRowLocked(.effect, row: visualRow) {
            let e = effects[j], x = e.from * pps + 1, w = max(24, (e.to - e.from) * pps)
            let y = y(j, visualRow) - 2
            handle(e.id, .start).offset(x: x - 20, y: y)
            handle(e.id, .end).offset(x: x + w, y: y)
          }
        }
      }
    }
  }

  /// Block j's row as shown (and as the headers number them), and its y.
  private func visualRow(_ j: Int) -> Int { rows[j] }
  private func y(_ j: Int, _ visualRow: Int) -> CGFloat {
    rowYs.indices.contains(j) ? rowYs[j] : top + BlockLanes.rowStep * CGFloat(visualRow)
  }

  private func block(_ j: Int, _ e: EditDocument.CreatorEffect, x: CGFloat, y: CGFloat, row: Int, visualRow: Int) -> some View {
    let w = max(24, (e.to - e.from) * pps), selected = selectedIndex == j
    let named = TimelineEditorModel.effectName(e)
    let locked = model.isRowLocked(.effect, row: visualRow)
    return HStack(spacing: 4) {
      Text(named.on).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white)
        .padding(.horizontal, 4).padding(.vertical, 1)
        .background(.white.opacity(0.28), in: RoundedRectangle(cornerRadius: 3))
        .lineLimit(1).fixedSize()
      Text(named.name).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white).lineLimit(1).fixedSize()
      Spacer(minLength: 0)
    }
    .padding(.leading, 6)
    .frame(width: w, height: BlockLanes.blockHeight, alignment: .leading)
    .background {
      RoundedRectangle(cornerRadius: 3).fill(BlockLanes.effectColor)
    }
    .clipShape(RoundedRectangle(cornerRadius: 3))
    .overlay {
      if selected {
        RoundedRectangle(cornerRadius: 3)
          .strokeBorder(.white, lineWidth: 2).padding(-2).allowsHitTesting(false)
      }
    }
    .overlay(alignment: .leading) {
      if selected, e.keyframes?.isEmpty == false {
        PlayheadReader(model: model) { _ in KeyframeDiamonds(marks: model.effectKeyframeMarks(j), pps: model.pps).equatable() }.frame(width: w, height: BlockLanes.blockHeight)
      }
    }
    .contentShape(Rectangle())
    .onTapGesture(coordinateSpace: .named("strip")) { loc in
      model.commitDesktopClickTime(model.stripTime(at: loc.x))
      model.selectEffectBlock(j)
    }
    .highPriorityGesture(
      DragGesture(minimumDistance: 6, coordinateSpace: .named("strip"))
        .onChanged { g in
          if model.effectDrag == nil && locked { return }
          // The rows the pointer has come down (or up): none until it's most of a row away, so a slide along the lane
          // with a pointer that drifts doesn't change which is on top
          if model.blockKeyframeDrag(.effect(j), selected: selected, start: g.startLocation, startOffset: g.startLocation.x - model.stripX(at: e.from) - 1, translation: g.translation.width) { return }
          let down = (g.translation.height + model.effectDragDrift(top: stripTop)) / BlockLanes.rowStep
          model.effectDragRows = abs(down) < 0.75 ? 0 : Int(down.rounded())
          model.effectDragY = g.location.y
          model.edgeDrag(x: g.location.x, translation: g.translation.width) { model.dragEffect(e.id, .move, by: $0) }
        }
        .onEnded { _ in if !model.endKeyframeDrag() { model.endEffectDrag("Move effect") } },
      including: .all
    )
    .overlay {
      if !locked {
        DesktopHoverTrimEdges(
          width: w,
          height: BlockLanes.blockHeight,
          pillBelow: true,
          currentLength: {
            if let idx = model.cut.effectIndex(id: e.id) { return model.cut.creatorEffects[idx].to - model.cut.creatorEffects[idx].from }
            return e.to - e.from
          },
          onBegin: { model.selectedBlock = .effect(e.id) },
          onTrim: { leading, loc, moved in
            model.edgeDrag(x: loc.x, translation: moved) { model.dragEffect(e.id, leading ? .start : .end, by: $0) }
          },
          onEnd: { _ in model.endEffectDrag("Trim effect") }
        )
      }
    }
    .padding(.horizontal, 1)
    .accessibilityElement()
    .accessibilityLabel("Effect \(j + 1), \(named.on), \(named.name), \(String(format: "%.1f", e.to - e.from)) seconds"
                        + (model.cut.effectKeyframeTimes(j).isEmpty ? "" : ", \(model.cut.effectKeyframeTimes(j).count) keyframe\(model.cut.effectKeyframeTimes(j).count == 1 ? "" : "s")"))
    .accessibilityValue(String(format: "from %.1f, row %d", e.from, row + 1))
    .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    .accessibilityIdentifier("timeline.effectBlock.\(j)")
    .accessibilityAction { model.selectEffectBlock(j) }
    .contextMenu {
      if !locked {
        Button("Duplicate") { model.selectedBlock = .effect(e.id); model.duplicateEffectBlock() }
        Divider()
        Button("Delete", role: .destructive) { model.selectedBlock = .effect(e.id); model.deleteEffectBlock() }
      } else {
        Text("Effects track is locked")
      }
    }
    // Mounted AFTER block drag gesture, cursor, and context menu (and BEFORE .offset) so instant diamond dragging & right-click always win in block-local coordinates
    .overlay(alignment: .leading) {
      if selected, !locked, e.keyframes?.isEmpty == false {
        DesktopKeyframeDiamondTargets(model: model, owner: .effect(j), width: w, height: BlockLanes.blockHeight)
          .padding(.horizontal, 1)
      }
    }
    .offset(x: x, y: y)
  }

  private func handle(_ id: String, _ how: TimelineEditorModel.TrackDrag) -> some View {
    ZStack {
      UnevenRoundedRectangle(cornerRadii: how == .start ? .init(topLeading: 4, bottomLeading: 4) : .init(bottomTrailing: 4, topTrailing: 4))
        .fill(.white)
      Capsule().fill(Color(white: 0.78)).frame(width: 2, height: 8)
    }
    .frame(width: 20, height: BlockLanes.blockHeight + 4)
    .contentShape(Rectangle().inset(by: -6))
    .highPriorityGesture(
      // (held at the strip's edge, the timeline scrolls under it, so one drag reaches the end; read in the screen's
      // space, as TimelineEditorModel.edgeDrag(screen:) says why)
      DragGesture(minimumDistance: 1, coordinateSpace: .global)
        .onChanged { g in model.edgeDrag(screen: g) { model.dragEffect(id, how, by: $0) } }
        .onEnded { _ in model.endEffectDrag("Trim effect") }
    )
    .accessibilityElement()
    .accessibilityLabel(how == .start ? "Start of the effect" : "End of the effect")
    .accessibilityIdentifier(how == .start ? "timeline.effectStart" : "timeline.effectEnd")
    .accessibilityAdjustableAction { d in
      model.dragEffect(id, how, by: d == .increment ? 0.1 : -0.1)
      model.endEffectDrag("Trim effect")
    }
  }
}

// MARK: - the lanes' rows and panels

/// Effects' row, a selected block's row, or the lanes' panels.
struct BlockBar: View {
  let model: TimelineEditorModel
  /// A filter block's Filters › Mine › Import: the editor's Files picker (its look then picked on the block).
  var importLook: () -> Void = {}
  var manageLooks: () -> Void = {}

  var body: some View {
    Group {
      switch model.blockPanel {
      case .pickEffect?, .replaceEffect?:
        EmptyView()
      case .effectObject?:
        EffectObjectPanel(model: model)
      case .layers?:
        BlockLayersPanel(model: model)
      case .filterLook?:
        FilterLookPanel(model: model, importLook: importLook, manageLooks: manageLooks)
      case .effectAdjust?:                             // (its panel, EffectAdjustPanel, is shown instead of this row)
        if let j = model.selectedEffectIndex { effectRow(j) }
      case nil:
        if let j = model.selectedEffectIndex { effectRow(j) }
        else if model.selectedFilterIndex != nil { FilterBlockRow(model: model) }
        else if model.selectedGraphicIndex != nil { GraphicClipRow(model: model) }
        else if model.filtersOpen { FiltersRow(model: model) }
        else { effectsRow }
      }
    }
    // the block let go (deleted, undone, « tapped): the panels that were on it close
    .onChange(of: model.selectedFilterIndex) {
      if model.selectedEffectIndex == nil, model.selectedFilterIndex == nil, model.selectedGraphicIndex == nil, model.blockPanel == .layers { model.blockPanel = nil }
    }
    .onChange(of: model.selectedGraphicIndex) {
      if model.selectedEffectIndex == nil, model.selectedFilterIndex == nil, model.selectedGraphicIndex == nil, model.blockPanel == .layers { model.blockPanel = nil }
    }
    .onChange(of: model.selectedEffectIndex) {
      if model.selectedEffectIndex == nil, model.blockPanel == .effectAdjust { model.endEffectAdjust() }
      if model.selectedEffectIndex == nil, [.replaceEffect, .effectObject].contains(model.blockPanel) { model.blockPanel = nil }
      if model.selectedEffectIndex == nil, model.selectedFilterIndex == nil, model.selectedGraphicIndex == nil, model.blockPanel == .layers { model.blockPanel = nil }
    }
  }

  private var effectsRow: some View {
    HStack(spacing: 0) {
      back("chevron.left", "Back", "timeline.effectsBack") { model.closeEffects() }
      HStack(spacing: 0) {
        BarTool(title: "Video effects", icon: "sparkles", id: "timeline.videoEffects") { model.openEffectPicker() }
        Spacer(minLength: 0)
      }
    }
    .padding(.horizontal, 10)
  }

  private func effectRow(_ j: Int) -> some View {
    let e = model.cut.creatorEffects[j], adjustable = CreatorEffects.template(e.kind).map { !EffectSettings.changes($0).isEmpty } ?? false
    return HStack(spacing: 0) {
      back("chevron.left.2", "Done with this effect", "timeline.effectBack") { model.selectedBlock = nil }
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 0) {
          BarTool(title: "Adjust", icon: "slider.horizontal.3", id: "timeline.effectAdjust") { model.beginEffectAdjust() }
            .disabled(!adjustable)
          BarTool(title: "Replace effect", icon: "arrow.triangle.2.circlepath", id: "timeline.effectReplace", width: 76) { model.pause(); model.blockPanel = .replaceEffect }
          BarTool(title: "Duplicate", icon: "plus.square.on.square", id: "timeline.effectDuplicate") { model.duplicateEffectBlock() }
            .keyboardShortcut("d", modifiers: .command)
          BarTool(title: "Object", icon: "square.stack.3d.up", id: "timeline.effectObject") { model.pause(); model.blockPanel = .effectObject }
          BarTool(title: "Delete", icon: "trash", id: "timeline.effectDelete") { model.deleteEffectBlock() }
            .keyboardShortcut(.delete, modifiers: [])
          BarTool(title: "Layers", icon: "square.3.layers.3d", id: "timeline.effectLayers") { model.pause(); model.blockPanel = .layers }
        }
      }
    }
    .padding(.horizontal, 10)
  }

  private func back(_ icon: String, _ label: String, _ id: String, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(VA.text)
        .frame(width: 36, height: 52).background(VA.card, in: RoundedRectangle(cornerRadius: 8))
    }
    .accessibilityLabel(label)
    .accessibilityIdentifier(id)
    .padding(.trailing, 6)
  }
}

/// A tool in a lane's row, as the editor's own: its icon over its name.
struct BarTool: View {
  /// Every tool's width in the editor's rows, a long name on two lines. It grows with the text size as the names do (the row scrolls), up to xxLarge, where the
  /// names stop growing so two lines still fit the row's height.
  static var width: CGFloat {
    let metrics = UIFontMetrics(forTextStyle: .caption2)
    return min(metrics.scaledValue(for: 54), metrics.scaledValue(for: 54, compatibleWith: UITraitCollection(preferredContentSizeCategory: .extraExtraLarge)))
  }
  /// A tool's name under its icon: centred, two lines at most, wrapped within the tool's width; a single word on one
  /// line, shrunk a little rather than broken ("Background"). Every name takes two lines' height, so the icons in a row
  /// sit level whether a name has one line or two. Text no bigger than xxLarge, so two lines fit the row.
  static func label(_ title: String) -> some View {
    ZStack(alignment: .top) {
      Text("A\nA").font(.caption2).hidden().accessibilityHidden(true)              // (two lines' height)
      Text(title).font(.caption2).lineLimit(title.contains(" ") ? 2 : 1).multilineTextAlignment(.center).minimumScaleFactor(0.75)
        .frame(maxWidth: .infinity)                                             // (the name across the tool's width, as its frame)
    }
    .frame(width: width - 3).fixedSize(horizontal: false, vertical: true)
    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
  }
  let title: String
  let icon: String
  let id: String
  let action: () -> Void
  init(title: String, icon: String, id: String, width: CGFloat = 64, action: @escaping () -> Void) {
    self.title = title; self.icon = icon; self.id = id; self.action = action   // (`width`: the old per-tool widths, unused)
  }
  @Environment(\.isEnabled) private var enabled

  var body: some View {
    Button(action: action) {
      VStack(spacing: 5) {
        Image(systemName: icon).font(.system(size: 19)).frame(height: 22)
        Self.label(title)
      }
      .foregroundStyle(enabled ? VA.text : VA.dim.opacity(0.5)).frame(width: Self.width).frame(minHeight: 52)
      .contentShape(Rectangle())                           // (tapped anywhere across the tool's width)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(title)
    .accessibilityIdentifier(id)
  }
}

/// Object: what the selected effect plays on, All videos (over the overlay lane's clips too) or Main video.
struct EffectObjectPanel: View {
  let model: TimelineEditorModel

  var body: some View {
    let effect = model.selectedEffectIndex.map { model.cut.creatorEffects[$0] }
    let all = effect?.onAllVideos ?? false, onOverlay = effect?.overlayID
    // The overlays showing while it plays: each can be its Object alone, for VidAgent's own video effects
    let overlays = effect.map { e in EditDocument.CreatorEffect.playsOnAnOverlay(e.kind) ? model.cut.clipOverlays.indices.filter { j in
      let o = model.cut.clipOverlays[j]; return o.from < e.to && o.to > e.from } : [] } ?? []
    VStack(spacing: 0) {
      ZStack {
        Text("Object").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
        Button { model.blockPanel = nil } label: {
          Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(VA.text).frame(width: 44, height: 44)
        }
        .accessibilityLabel("Done")
        .accessibilityIdentifier("timeline.effectObjectDone")
        .frame(maxWidth: .infinity, alignment: .trailing)
      }
      .padding(.horizontal, 8)
      Rectangle().fill(VA.line).frame(height: 1)
      HStack(spacing: 16) {
        choice("All videos", on: all, id: "timeline.effectObject.all") {
          Image(systemName: "square.stack.3d.up").font(.system(size: 22)).foregroundStyle(VA.text)
        } action: { model.setEffectObject(allVideos: true) }
        choice("Main video", on: !all && onOverlay == nil, id: "timeline.effectObject.main") {
          if let p = mainPicture { Image(uiImage: p).resizable().scaledToFill() } else { Image(systemName: "film").font(.system(size: 22)).foregroundStyle(VA.text) }
        } action: { model.setEffectObject(allVideos: false) }
        ForEach(overlays, id: \.self) { j in
          choice("Overlay \(j + 1)", on: onOverlay != nil && model.cut.clipOverlays[j].id == onOverlay, id: "timeline.effectObject.overlay\(j)") {
            Image(systemName: "rectangle.on.rectangle").font(.system(size: 22)).foregroundStyle(VA.text)
          } action: { model.setEffectObject(overlay: j) }
        }
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 18).padding(.top, 14)
      Spacer(minLength: 0)
    }
    .background(VA.card)
  }

  /// The main clip under the playhead's picture, for Main video's tile.
  private var mainPicture: UIImage? {
    guard let i = model.cut.index(at: model.time), model.cut.pieces.indices.contains(i) else { return nil }
    let p = model.cut.pieces[i]
    return model.filmstrip.frame(p.clip, at: p.a)
  }

  private func choice<Icon: View>(_ title: String, on: Bool, id: String, @ViewBuilder icon: () -> Icon, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      VStack(spacing: 6) {
        icon().frame(width: 64, height: 64).background(VA.text.opacity(0.08)).clipShape(RoundedRectangle(cornerRadius: 8))
          .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(on ? .white : .clear, lineWidth: 2) }
        Text(title).font(.caption2).foregroundStyle(on ? VA.text : VA.dim)
      }
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityIdentifier(id)
  }
}

/// Layers: a chip for each block on the selected block's lane, the top one first, the selected one outlined, and Front
/// and Back to put it on top of them all or under them.
struct BlockLayersPanel: View {
  let model: TimelineEditorModel
  private static let chip: CGFloat = 56

  /// The selected block's lane: each block's id, what its chip says and what it's called, in the lane's order (back to front).
  private var lane: (filters: Bool, items: [(id: String, kind: String, name: String)], at: Int?) {
    if let j = model.selectedFilterIndex {
      return (true, model.cut.filterBlocks.map { ($0.id, $0.isAdjust ? "Adjust" : "Filter", TimelineEditorModel.filterBlockName($0)) }, j)
    }
    return (false, model.cut.creatorEffects.map { ($0.id, "Effect", TimelineEditorModel.effectName($0).name) }, model.selectedEffectIndex)
  }

  var body: some View {
    let lane = lane
    // the top (the last drawn) first
    let order = Array(lane.items.indices.reversed())
    let at = lane.at.flatMap { order.firstIndex(of: $0) }
    VStack(spacing: 0) {
      ZStack {
        Text("Arrange layers").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
        Button { model.blockPanel = nil } label: {
          Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(VA.text).frame(width: 44, height: 44)
        }
        .accessibilityLabel("Done")
        .accessibilityIdentifier("timeline.blockLayersDone")
        .frame(maxWidth: .infinity, alignment: .trailing)
      }
      .padding(.horizontal, 8)
      Rectangle().fill(VA.line).frame(height: 1)
      HStack(spacing: 8) {
        end("Front", "arrow.left.to.line", on: at != nil && at != 0) { arrange(front: true, filters: lane.filters) }
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 10) {
            ForEach(Array(order.enumerated()), id: \.offset) { place, j in chip(lane.items[j], selected: j == lane.at, filters: lane.filters, place: place) }
          }
          .padding(.horizontal, 4).padding(.vertical, 6)
        }
        .frame(maxWidth: .infinity)
        end("Back", "arrow.right.to.line", on: at != nil && at != order.count - 1) { arrange(front: false, filters: lane.filters) }
      }
      .padding(.horizontal, 14).padding(.top, 14)
      Spacer(minLength: 0)
    }
    .background(VA.card)
  }

  private func arrange(front: Bool, filters: Bool) {
    if filters { model.arrangeFilterBlock(front: front) } else { model.arrangeEffectBlock(front: front) }
  }

  private func end(_ title: String, _ icon: String, on: Bool, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
      VStack(spacing: 5) {
        Image(systemName: icon).font(.system(size: 15, weight: .semibold))
          .frame(width: 40, height: 40).background(VA.text.opacity(0.1), in: Circle())
        Text(title).font(.caption2)
      }
      .foregroundStyle(on ? VA.text : VA.dim.opacity(0.5))
      .frame(width: 52)
    }
    .buttonStyle(.plain)
    .disabled(!on)
    .accessibilityIdentifier("timeline.blockLayers\(title)")
  }

  /// A block's chip: what it is ("Effect", "Filter", "Adjust") over its name; a tap selects that block.
  private func chip(_ b: (id: String, kind: String, name: String), selected: Bool, filters: Bool, place: Int) -> some View {
    Button { model.selectedBlock = filters ? .filter(b.id) : .effect(b.id) } label: {
      VStack(alignment: .leading, spacing: 2) {
        Text(b.kind).font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
          .padding(.horizontal, 4).padding(.vertical, 1).background(.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 3))
        Text(b.name).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.7)
      }
      .padding(5)
      .frame(width: Self.chip, height: Self.chip, alignment: .topLeading)
      .background(filters ? BlockLanes.filterColor : BlockLanes.effectColor, in: RoundedRectangle(cornerRadius: 8))
      .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? .white : .clear, lineWidth: 2) }
    }
    .buttonStyle(.plain)
    .accessibilityLabel("\(b.kind), \(b.name), layer \(place + 1)")
    .accessibilityAddTraits(selected ? .isSelected : [])
    .accessibilityIdentifier("timeline.blockLayersChip.\(place)")
  }
}
