// The overlay lane: a video or photo on a lane of its own under the main track, shown over the main clip in a box that's
// moved with a drag and sized and turned with a pinch and a twist (the box the texts and stickers use). Overlay on a
// selected clip lifts the clip itself onto the lane, and an overlay dragged onto the main track goes back there. A new
// overlay starts selected, a little smaller than the frame. Each is one undo step. The preview draws an overlay as a
// view over the player (as it draws a photo clip): a photo as its picture, a video on a silent player of its own kept
// in step with the playhead, its sound in the preview's own mix (TimelinePreview). The saved video draws and mixes it
// exactly (RendererClipOverlays). Blend mixes it with the picture under it: Filter (Screen), Darken, Overlay, Slide
// (Multiply), Lighten, Hard, Soft, Burn, Color burn or Dodge, and a slider for how strongly it shows; the preview mixes
// it as the saved video does. The rest of its tools (a clip's own tools on the overlay) are
// TimelineClipOverlayTools.swift. Several at once (which is in front, the lane's
// rows, Layers, the most that show together) are TimelineClipOverlayLayers.swift: the preview lays them in the edit's
// order, the last in front, as the saved video does, and a click picks the one in front under the pointer. A drag anywhere
// on the picture moves the selected one, a pinch sizes it and a twist turns it, in front or not, on the frame or off
// it (ClipOverlayPreviewFingers).
import SwiftUI
import AVFoundation
import VideoAgentCore

extension TimelineEditorModel {
  static func clipOverlayID(_ j: Int) -> String { "c\(j)" }
  static func clipOverlayIndex(_ id: String) -> Int? { id.first == "c" ? Int(id.dropFirst()) : nil }

  /// An overlay clip's width over its height, upright, once it's known (square till then).
  func clipOverlayAspect(_ clip: String) -> Double { clipOverlayAspects[clip] ?? 1 }

  /// How wide overlay `j` is when it just fits inside the frame (a share of the frame's width): the size the desktop's
  /// Transform reset goes back to, and what its Scale calls 100%. Nil for none.
  func clipOverlayFitSize(_ j: Int) -> Double? {
    guard cut.clipOverlays.indices.contains(j) else { return nil }
    return cut.clipOverlayFitSize(aspect: clipOverlayShownAspect(cut.clipOverlays[j]))
  }

  /// The desktop inspector's Transform reset on a layer: in the middle, unturned, and its starting size (an upper-track
  /// clip's the size that fits the frame, a text's `referenceSize`, a sticker's half the width). One undo step.
  func desktopResetLayerTransform(_ id: String, referenceSize: Double? = nil, sized: Bool = true) {
    beginLayerGesture()
    if var p = layerPlace(id) {
      p.x = 0.5; p.y = 0.5; p.rotate = 0
      if let j = Self.clipOverlayIndex(id), let fit = clipOverlayFitSize(j) { p.size = fit }
      else if let ref = referenceSize { p.size = ref }
      else if sized { p.size = 0.5 }
      setLayerPlace(id, p, part: .size)
      // (several selected: each goes back to the middle at its own fitted size, whatever the lead had already)
      if let j = Self.clipOverlayIndex(id), marqueeClipOverlays.count > 1, marqueeClipOverlays.contains(j) {
        var next = cut
        for k in marqueeClipOverlays.sorted() where k != j && next.clipOverlays.indices.contains(k) {
          let fit: Double = clipOverlayFitSize(k) ?? p.size
          _ = next.placeClipOverlay(k, x: 0.5, y: 0.5, size: fit, rotate: 0, at: next.clipOverlays[k].from, keepShown: true)
        }
        setCut(next)
      }
      clearTextWrap(id)
    }
    endLayerGesture("Reset Transform")
  }

  /// Add overlay's picks, each on the lane from the playhead (a video whole or the part kept with the picker's Trim, a
  /// photo for 3 s), the last one selected, one undo step. `row` (a desktop drop on the upper tracks): the lane row the pointer was over; each takes it when
  /// it's free there, otherwise the next row with room above it, in front of what's on the rows below.
  func addClipOverlays(_ picks: [ReplacePick], row wantRow: Int? = nil) async {
    guard !picks.isEmpty else { return }
    pause()
    guard cut.duration >= TimelineCut.shortest else { show("Add a clip first, then your overlay"); return }
    // each one's shape first, so it starts the right size
    var shapes: [String: Double] = [:]
    for p in picks {
      let size = await Self.uprightSize(p.file, photo: p.photo)
      shapes[p.clip] = size.map { Double($0.width / $0.height) } ?? 1
      if let size { clipOverlayWholes[p.clip] = size }
    }
    for (clip, a) in shapes { clipOverlayAspects[clip] = a }
    // each lands on the first row with room at the playhead (TimelineCut.addClipOverlay); the last one added is selected,
    // found by its name, since a later one can land behind it in the order
    var made: Int?, left = 0
    let at = time
    let desktopPhotoDur: Double = {
      let saved = UserDefaults.standard.double(forKey: "mac.defaultImageDuration")
      return saved >= 0.5 && saved <= 60 ? saved : Self.photoLength
    }()
    // (it fills the frame it fits in, 100%)
    let startShare: Double? = 1
    change("Add overlay") { c in
      for p in picks {
        let length = p.photo ? desktopPhotoDur : p.sourceLength ?? 0
        // (a part kept with the picker's Trim lands as that part)
        let part = p.photo ? nil : p.part
        if let i = c.addClipOverlay(p.clip, length: length, photo: p.photo, aspect: shapes[p.clip] ?? 1, at: at, part: part, startShare: startShare) {
          var k = i
          if let wantRow {
            let rowsNow = c.clipOverlayRows
            if rowsNow.indices.contains(i), wantRow != rowsNow[i] { k = c.moveClipOverlay(i, rows: wantRow - rowsNow[i]) }
          }
          made = c.clipOverlays[k].tag.value
        } else if c.clipOverlaysFull(adding: part.map { $0.upperBound - $0.lowerBound } ?? length, at: at, photo: p.photo) { left += 1 }
      }
      return made != nil
    }
    // as many as can show at once already do there: said, with whatever did fit added
    let full = left > 0
    guard let made, let j = clipOverlayIndex(tag: made) else {
      if full { show(Self.clipOverlayLimitNote, for: 2) } else { show("Couldn't add that here") }
      return
    }
    if full { show(Self.clipOverlayLimitNote, for: 2) }
    for p in picks { filmstrip.add(p.clip, file: p.file, photo: p.photo) }       // (its picture for Layers' list)
    selectedClipOverlay = j
    syncClipOverlayPlayers()
  }

  /// A clip's upright pixels, as its crop is measured: a video's with the edit's extra turn, a photo's (a still Freeze
  /// made too, which isn't among the cut's photos until the edit is opened again) as it's loaded.
  func uprightPixels(_ clip: String, photo: Bool) async -> CGSize? {
    guard let file = store.media[clip] else { return nil }
    return photo ? await Self.uprightSize(file, photo: true) : await uprightSize(clip)
  }

  /// Overlay on a selected clip: the clip itself (a video, a photo, a still Freeze made) goes up onto the lane where it
  /// was, looking the same on the frame, and the main track closes up behind it (TimelineCut.movePieceToOverlay). One
  /// undo step; the overlay is selected after. What an overlay can't hold yet is said, by name.
  func moveSelectedToOverlay() async {
    guard let i = selected, cut.pieces.indices.contains(i) else { return }
    guard cut.pieces.count > 1 else { show("Add another clip first"); return }
    pause()
    let p = cut.pieces[i]
    guard let upright = await uprightPixels(p.clip, photo: p.photo) else { show("Couldn't move that clip"); return }
    guard selected == i, cut.pieces.indices.contains(i), cut.pieces[i] == p else { return }   // (changed while its size was read)
    let left = cut.leftOffOverlay(i)
    var made: Int?
    change("Overlay") { c in made = c.movePieceToOverlay(i, upright: upright); return made != nil }
    // (with another clip on the main track, the one thing that stops it is a moment where it would make one overlay too
    // many: where it lands, the overlays after it come up as the main track closes)
    guard let made else { show(Self.clipOverlayLimitNote, for: 2); return }
    selectedClipOverlay = made
    scrub(to: cut.clipOverlays[made].from)
    syncClipOverlayPlayers()
    if !left.isEmpty { show(Self.leftOffNote(left, on: "the overlay"), for: 3) }
  }

  /// Desktop direct drag: lifts (or ⌥-duplicates) main-track piece `i` directly onto the Overlay lane
  /// at `dropTime` and `targetRow` in a single undo step, preserving crop, grade, filter, speed, and audio.
  @discardableResult
  func movePieceToOverlayAt(_ i: Int, time dropTime: Double, row targetRow: Int = 0, duplicate: Bool = false, muteAudio: Bool = false) async -> Int? {
    let destRow = min(max(0, targetRow), TimelineStrip.clipOverlayRowsShown - 1)
    if isRowLocked(.main, row: 0) { show("Main track is locked", for: 1.4); return nil }
    if isRowLocked(.overlay, row: destRow) { show("Overlay track is locked", for: 1.4); return nil }
    guard cut.pieces.indices.contains(i) else { return nil }
    if !duplicate && cut.pieces.count <= 1 {
      show("Keep at least one clip on the main track", for: 1.8)
      return nil
    }
    pause()
    let p = cut.pieces[i]
    guard let upright = await uprightPixels(p.clip, photo: p.photo) else { show("Couldn't move that clip"); return nil }
    // Re-verify invariants after async upright lookup
    guard !((isRowLocked(.main, row: 0) || isRowLocked(.overlay, row: destRow))) else { return nil }
    guard duplicate || cut.pieces.count > 1 else { return nil }
    guard cut.pieces.indices.contains(i), cut.pieces[i] == p else { return nil }
    let left = cut.leftOffOverlay(i)
    let clampedDrop = max(0, dropTime)
    var madeTag: Int?
    change(duplicate ? "Duplicate to Overlay" : "Overlay") { c in
      let liftIdx: Int
      if duplicate {
        guard c.duplicate(i) else { return false }
        liftIdx = i + 1
      } else {
        liftIdx = i
      }
      guard let liftedIdx = c.movePieceToOverlay(liftIdx, upright: upright) else { return false }
      let tag = c.clipOverlays[liftedIdx].tag.value
      let beforeMove = c
      let alreadyAtTime = abs(c.clipOverlays[liftedIdx].from - clampedDrop) < 1e-6
      if !alreadyAtTime {
        guard c.moveClipOverlay(liftedIdx, to: clampedDrop, allowGapPastEnd: true) else { return false }
      }
      if muteAudio && !c.clipOverlays[liftedIdx].photo {
        c.setClipOverlayVolume(liftedIdx, 0)
      }
      let currentRow = beforeMove.clipOverlayRows.indices.contains(liftedIdx) ? beforeMove.clipOverlayRows[liftedIdx] : 0
      if !alreadyAtTime || targetRow != currentRow {
        _ = c.settleClipOverlay(liftedIdx, from: beforeMove, rows: targetRow - currentRow)
      }
      madeTag = tag
      return true
    }
    guard let tag = madeTag, let finalIdx = clipOverlayIndex(tag: tag) else {
      show(Self.clipOverlayLimitNote, for: 2)
      return nil
    }
    selectedClipOverlay = finalIdx
    scrub(to: cut.clipOverlays[finalIdx].from)
    syncClipOverlayPlayers()
    if !left.isEmpty { show(Self.leftOffNote(left, on: "the overlay"), for: 3) }
    return finalIdx
  }

  /// One-click "Text Behind Subject" workflow: duplicates the main-track clip under the selected text to an
  /// aligned full-frame muted overlay, enables Auto Remove BG cutout on the duplicate, and brings the cutout
  /// overlay in front of the text in Layer Order so the subject cleanly occludes the title — all in one undo step.
  func placeSelectedTextBehindSubject() async {
    guard let ti = selectedText, cut.texts.indices.contains(ti) else { return }
    let txt = cut.texts[ti]
    let sampleTime = min(max(txt.from, time), max(txt.from, txt.to - 0.05))
    guard let pieceIdx = cut.index(at: sampleTime) ?? cut.index(at: (txt.from + txt.to) / 2),
          cut.pieces.indices.contains(pieceIdx),
          !cut.pieces[pieceIdx].isGap else {
      show("Place text over a video or photo clip first", for: 2.0)
      return
    }
    pause()
    let p = cut.pieces[pieceIdx]
    guard let upright = await uprightPixels(p.clip, photo: p.photo) else { show("Couldn't move that clip"); return }
    guard cut.pieces.indices.contains(pieceIdx), cut.pieces[pieceIdx] == p else { return }
    let startT = cut.starts[pieceIdx]
    var madeTag: Int?
    change("Text behind subject") { c in
      guard c.duplicate(pieceIdx) else { return false }
      let liftIdx = pieceIdx + 1
      guard let liftedIdx = c.movePieceToOverlay(liftIdx, upright: upright) else { return false }
      let tag = c.clipOverlays[liftedIdx].tag.value
      let beforeMove = c
      if abs(c.clipOverlays[liftedIdx].from - startT) >= 1e-6 {
        guard c.moveClipOverlay(liftedIdx, to: startT, allowGapPastEnd: true) else { return false }
      }
      if !c.clipOverlays[liftedIdx].photo {
        c.setClipOverlayVolume(liftedIdx, 0)
      }
      let currentRow = beforeMove.clipOverlayRows.indices.contains(liftedIdx) ? beforeMove.clipOverlayRows[liftedIdx] : 0
      if abs(beforeMove.clipOverlays[liftedIdx].from - startT) >= 1e-6 || currentRow != 0 {
        _ = c.settleClipOverlay(liftedIdx, from: beforeMove, rows: -currentRow)
      }
      guard let ovIdx = c.clipOverlays.firstIndex(where: { $0.tag.value == tag }) else { return false }
      Self.setCutoutLook(&c, .overlay(ovIdx), EditDocument.ClipBackground(background: "#000000"))
      _ = c.arrangeLayer(.drawn(.clipOverlay(ovIdx)), front: true, at: sampleTime)
      madeTag = tag
      return true
    }
    guard let tag = madeTag, let ovIdx = clipOverlayIndex(tag: tag) else {
      show(Self.clipOverlayLimitNote, for: 2)
      return
    }
    clipOverlayCutoutsChanged()
    makeMasks(.overlay(ovIdx))
    syncClipOverlayPlayers()
    scrub(to: sampleTime)
    if cut.texts.indices.contains(ti) {
      selectedText = ti
    }
    show("Text placed behind subject (Auto Remove BG active)", for: 2.4)
  }

  /// Adds an Adjustment layer spanning the exact `[from, to]` range of a Compound Clip so users can grade the whole group at once.
  func addAdjustmentLayerForCompound(_ compoundID: UUID) {
    guard let comp = compounds.first(where: { $0.id == compoundID }) else { return }
    let members = cut.resolveCompound(comp)
    let span = members.to - members.from
    guard span >= TimelineCut.shortest, !cut.pieces.isEmpty else { return }
    pause()
    var madeID: String?
    change("Adjustment layer") { c in
      guard let idx = c.addFilterBlock(kind: "adjust", name: "\(comp.name) Grade", grade: .init(), at: members.from) else { return false }
      c.trimFilterBlockEnd(idx, to: members.to)
      c.trimFilterBlockStart(idx, to: members.from)
      madeID = c.filterBlocks[idx].id
      return true
    }
    if let id = madeID {
      selectedCompoundID = nil
      selectedBlock = .filter(id)
      scrub(to: members.from)
      show("Added Adjustment layer over \(comp.name)", for: 1.8)
    }
  }

  /// Toggles mute on all main-track clips, overlays, and audio tracks belonging to a Compound Clip.
  func toggleCompoundMute(_ compoundID: UUID) {
    guard let comp = compounds.first(where: { $0.id == compoundID }) else { return }
    let members = cut.resolveCompound(comp)
    let at = time
    let anyAudible = members.pieces.contains { cut.pieces.indices.contains($0) && !cut.pieces[$0].photo && cut.volume($0, at: at) > 0.001 }
      || members.clipOverlays.contains { cut.clipOverlays.indices.contains($0) && !cut.clipOverlays[$0].photo && cut.clipOverlayVolume($0) > 0.001 }
      || members.tracks.contains { cut.tracks.indices.contains($0) && cut.trackVolume($0, at: at) > 0.001 }
    let targetVol = anyAudible ? 0.0 : 1.0
    pause()
    change(anyAudible ? "Mute compound" : "Unmute compound") { c in
      var changed = false
      for i in members.pieces where c.pieces.indices.contains(i) && !c.pieces[i].photo {
        c.setVolume(i, targetVol)
        changed = true
      }
      for j in members.clipOverlays where c.clipOverlays.indices.contains(j) && !c.clipOverlays[j].photo {
        c.setClipOverlayVolume(j, targetVol)
        changed = true
      }
      for k in members.tracks where c.tracks.indices.contains(k) {
        c.setTrackVolume(k, targetVol)
        changed = true
      }
      return changed
    }
    show(anyAudible ? "Muted \(comp.name)" : "Unmuted \(comp.name)", for: 1.5)
  }

  /// Desktop direct drag: moves (or ⌥-duplicates) overlay `j` directly onto the Main Track
  /// at cut slot `targetIndex` in a single undo step. With no slot it stays at the cut nearest its start (or back where
  /// it was lifted from); with Main Track Magnet off it then goes into the empty space under it (at `gapStart`, or where
  /// it starts) when a gap holds all of it, and no other main clip moves.
  func moveOverlayToMainTrackAt(_ j: Int, index targetIndex: Int? = nil, gapStart: Double? = nil, duplicate: Bool = false) async {
    guard cut.clipOverlays.indices.contains(j) else { return }
    let srcRow = clampedRow(.overlay, index: j)
    if isRowLocked(.overlay, row: srcRow) { show("Overlay track is locked", for: 1.4); return }
    if isRowLocked(.main, row: 0) { show("Main track is locked", for: 1.4); return }
    pause()
    let o = cut.clipOverlays[j], tag = o.tag.value
    guard let upright = await uprightPixels(o.clip, photo: o.photo) else { show("Couldn't move that overlay"); return }
    // Re-verify invariants after async upright lookup
    guard !((isRowLocked(.main, row: 0) || isRowLocked(.overlay, row: srcRow))) else { return }
    guard let k = clipOverlayIndex(tag: tag), cut.clipOverlays[k] == o else { return }
    let left = cut.leftOffMainTrack(k)
    var finalPiece: Int?
    let fillsGap = !mainTrackMagnet && targetIndex == nil && !duplicate
    let gapID: String? = fillsGap ? ensureGapClipID() : nil
    change(duplicate ? "Duplicate to Main Track" : "Maintrack") { c in
      let convertIdx: Int
      if duplicate {
        // Preserve full overlay conversion semantics (speed, crop, grade, transform, keyframes, audio);
        // refuse cleanly rather than silently inserting an unedited raw clip if overlay capacity is full.
        guard let copyIdx = c.duplicateClipOverlay(k) else { return false }
        convertIdx = copyIdx
      } else {
        convertIdx = k
      }
      guard let inserted = c.moveOverlayToMainTrack(convertIdx, upright: upright, fillingGapWith: gapID, at: gapStart) else { return false }
      guard let targetIndex else { finalPiece = inserted; return true }
      let dest = min(c.pieces.count - 1, max(0, targetIndex))
      if inserted != dest {
        _ = c.move(inserted, to: dest)
        finalPiece = dest
      } else {
        finalPiece = inserted
      }
      return true
    }
    guard let pieceIdx = finalPiece, cut.pieces.indices.contains(pieceIdx) else {
      show(duplicate ? Self.clipOverlayLimitNote : "Couldn't move that overlay", for: 2)
      return
    }
    selected = pieceIdx
    scrub(to: cut.starts[pieceIdx])
    syncClipOverlayPlayers()
    if !left.isEmpty { show(Self.leftOffNote(left, on: "the main track"), for: 3) }
  }

  /// Desktop ⌥+Drag on the Main Track: duplicates piece `i` and places the copy at `targetIndex` in one undo step.
  func duplicateClipAt(_ i: Int, to targetIndex: Int) {
    if isRowLocked(.main, row: 0) { show("Main track is locked", for: 1.4); return }
    guard cut.pieces.indices.contains(i) else { return }
    pause()
    var destIdx: Int?
    change("Duplicate") { c in
      guard c.duplicate(i) else { return false }
      let copyAt = i + 1
      let dest = min(c.pieces.count - 1, max(0, targetIndex))
      if copyAt != dest { _ = c.move(copyAt, to: dest) }
      destIdx = dest
      return true
    }
    if let dest = destIdx, cut.pieces.indices.contains(dest) {
      selected = dest
      scrub(to: cut.starts[dest])
    }
  }

  /// Desktop ⌥ + Arrow fine-nudges the active selected visual layer (Main Clip, Overlay, Text, or Sticker)
  /// by `(dx, dy)` edit pixels (1px normal, 10px with Shift).
  func nudgeSelectedLayer(dx: Double, dy: Double) {
    pause()
    let fw = max(1, Double(frameSize.width)), fh = max(1, Double(frameSize.height))
    if let i = selected, cut.pieces.indices.contains(i) {
      if isRowLocked(.main, row: 0) { show("Main track is locked", for: 1.4); return }
      let t = selectedTransform
      beginClipPlace()
      placeSelected(x: (t.x ?? 0) + dx, y: (t.y ?? 0) + dy, zoom: t.zoom ?? 1, rotate: t.rotate ?? 0)
      endClipPlace("Nudge")
      return
    }
    let layerID: String?
    if let j = selectedClipOverlay, cut.clipOverlays.indices.contains(j) {
      if isRowLocked(.overlay, row: clampedRow(.overlay, index: j)) { show("Overlay track is locked", for: 1.4); return }
      layerID = Self.clipOverlayID(j)
    } else if let j = selectedText, cut.texts.indices.contains(j) {
      if isRowLocked(.text, row: clampedRow(.text, index: j)) { show("Text track is locked", for: 1.4); return }
      layerID = "\(j)"
    } else if let j = selectedOverlay, cut.overlays.indices.contains(j) {
      if isRowLocked(.sticker, row: clampedRow(.sticker, index: j)) { show("Sticker track is locked", for: 1.4); return }
      layerID = Self.overlayID(j)
    } else {
      layerID = nil
    }
    guard let id = layerID, var place = layerPlace(id) else { return }
    beginLayerGesture()
    place.x += dx / fw
    place.y += dy / fh
    // Bypass magnetic drag snapping so 1px / 10px keyboard nudges move centered layers immediately
    setLayerPlace(id, place, part: .move, snap: false)
    endLayerGesture("Nudge")
  }

  /// Additive ⌘/⇧ + Click multi-selection on desktop clips, overlay clips, audio tracks, texts, and stickers.
  func toggleDesktopMarquee(piece i: Int) {
    guard cut.pieces.indices.contains(i) else { return }
    pause()
    promoteSingleSelectionToMarquee()
    if marqueePieces.contains(i) { marqueePieces.remove(i) } else { marqueePieces.insert(i) }
  }

  func toggleDesktopMarquee(clipOverlay j: Int) {
    guard cut.clipOverlays.indices.contains(j) else { return }
    pause()
    promoteSingleSelectionToMarquee()
    if marqueeClipOverlays.contains(j) { marqueeClipOverlays.remove(j) } else { marqueeClipOverlays.insert(j) }
  }

  func toggleDesktopMarquee(track j: Int) {
    guard cut.tracks.indices.contains(j) else { return }
    pause()
    promoteSingleSelectionToMarquee()
    if marqueeTracks.contains(j) { marqueeTracks.remove(j) } else { marqueeTracks.insert(j) }
  }

  func toggleDesktopMarquee(text j: Int) {
    guard cut.texts.indices.contains(j) else { return }
    pause()
    promoteSingleSelectionToMarquee()
    if marqueeTexts.contains(j) { marqueeTexts.remove(j) } else { marqueeTexts.insert(j) }
  }

  func toggleDesktopMarquee(sticker j: Int) {
    guard cut.overlays.indices.contains(j) else { return }
    pause()
    promoteSingleSelectionToMarquee()
    if marqueeOverlays.contains(j) { marqueeOverlays.remove(j) } else { marqueeOverlays.insert(j) }
  }

  /// Whether a block is in the desktop timeline's marquee selection.
  func inDesktopSelection(_ t: TimelineBlockTarget) -> Bool {
    switch t {
    case .clip(let i): return marqueePieces.contains(i)
    case .clipOverlay(let j): return marqueeClipOverlays.contains(j)
    case .text(let j): return marqueeTexts.contains(j)
    case .sticker(let j): return marqueeOverlays.contains(j)
    case .sound(let j): return marqueeTracks.contains(j)
    case .caption, .effect, .filter, .graphic: return false
    }
  }

  func clearDesktopMarquee() {
    if isMultiEdgeTrimming { endMultiEdgeDrag() }          // (its undo step, before what it trims is let go)
    marqueeDragState = nil
    marqueeKeptCounts = nil
    marqueePieces = []; marqueeClipOverlays = []; marqueeTracks = []; marqueeTexts = []; marqueeOverlays = []
    clearDesktopCaptionPicks()
  }

  /// ⌘A on the desktop timeline: every clip, overlay, sound, text and sticker (not a gap, nor what's folded away inside
  /// a compound clip) as a marquee selection, which ⌫ then deletes in one step. How many; nothing off the desktop.
  @discardableResult func selectAllTimelineItems() -> Int {
    let hidden = compoundHiddenMembers, active = activeCompoundMembers
    func shown(_ set: KeyPath<TimelineCut.CompoundMembers, Set<Int>>, _ i: Int) -> Bool {
      if let active { return active[keyPath: set].contains(i) }
      return !hidden[keyPath: set].contains(i)
    }
    // (a single selection goes first: the editor drops the marquee whenever there is one)
    selected = nil; selectedTrack = nil; selectedText = nil; selectedOverlay = nil; selectedClipOverlay = nil
    selectedCaption = nil; selectedBlock = nil; selectedCompoundID = nil
    marqueeDragState = nil
    marqueePieces = Set(cut.pieces.indices.filter { !cut.pieces[$0].isGap && shown(\.pieces, $0) })
    marqueeClipOverlays = Set(cut.clipOverlays.indices.filter { shown(\.clipOverlays, $0) })
    marqueeTracks = Set(cut.tracks.indices.filter { shown(\.tracks, $0) })
    marqueeTexts = Set(cut.texts.indices.filter { shown(\.texts, $0) })
    marqueeOverlays = Set(cut.overlays.indices.filter { shown(\.stickers, $0) })
    return marqueeTotalCount
  }

  /// Everything on the desktop timeline from `t` to the end (or from the start to `t`, `leftward`) as a marquee
  /// selection: whatever reaches past `t` (or starts before it), as the Select Rightward and Select Leftward tools'
  /// click and the empty timeline's Select to End and Select to Start pick. Not what's
  /// folded away inside a compound clip. How many; nothing off the desktop.
  @discardableResult func selectDesktopItems(from t: Double, leftward: Bool) -> Int {
    let starts = displayStarts, hidden = compoundHiddenMembers, active = activeCompoundMembers
    func shown(_ set: KeyPath<TimelineCut.CompoundMembers, Set<Int>>, _ i: Int) -> Bool {
      if let active { return active[keyPath: set].contains(i) }
      return !hidden[keyPath: set].contains(i)
    }
    func reaches(_ from: Double, _ to: Double) -> Bool { leftward ? from <= t + 0.02 : to >= t - 0.02 }
    selected = nil; selectedTrack = nil; selectedText = nil; selectedOverlay = nil; selectedClipOverlay = nil
    selectedCompoundID = nil
    clearDesktopCaptionPicks()
    marqueeDragState = nil
    marqueePieces = Set(cut.pieces.indices.filter {
      starts.indices.contains($0) && !cut.pieces[$0].isGap && shown(\.pieces, $0) && reaches(starts[$0], starts[$0] + cut.pieces[$0].length)
    })
    marqueeClipOverlays = Set(cut.clipOverlays.indices.filter { shown(\.clipOverlays, $0) && reaches(cut.clipOverlays[$0].from, cut.clipOverlays[$0].to) })
    marqueeTracks = Set(cut.tracks.indices.filter { shown(\.tracks, $0) && reaches(cut.tracks[$0].from, cut.tracks[$0].to) })
    marqueeTexts = Set(cut.texts.indices.filter { shown(\.texts, $0) && reaches(cut.texts[$0].from, cut.texts[$0].to) })
    marqueeOverlays = Set(cut.overlays.indices.filter { shown(\.stickers, $0) && reaches(cut.overlays[$0].from, cut.overlays[$0].to) })
    return marqueeTotalCount
  }

  var marqueeTotalCount: Int {
    marqueePieces.count + marqueeClipOverlays.count + marqueeTracks.count + marqueeTexts.count + marqueeOverlays.count
  }

  func isInMarqueeGroup(track j: Int) -> Bool { marqueeTotalCount > 1 && marqueeTracks.contains(j) }
  func isInMarqueeGroup(text j: Int) -> Bool { marqueeTotalCount > 1 && marqueeTexts.contains(j) }
  func isInMarqueeGroup(sticker j: Int) -> Bool { marqueeTotalCount > 1 && marqueeOverlays.contains(j) }
  func isInMarqueeGroup(clipOverlay j: Int) -> Bool { marqueeTotalCount > 1 && marqueeClipOverlays.contains(j) }

  func promoteSingleSelectionToMarquee() {
    if let s = selected { marqueePieces.insert(s); selected = nil }
    if let o = selectedClipOverlay { marqueeClipOverlays.insert(o); selectedClipOverlay = nil }
    if let t = selectedTrack { marqueeTracks.insert(t); selectedTrack = nil }
    if let x = selectedText { marqueeTexts.insert(x); selectedText = nil }
    if let st = selectedOverlay { marqueeOverlays.insert(st); selectedOverlay = nil }
    selectedCaption = nil
    selectedBlock = nil
  }

  /// "Left off on the overlay: Reverse, Background": what a move between the main track and the overlay lane couldn't take.
  static func leftOffNote(_ names: [String], on place: String) -> String { "Left off on \(place): " + names.joined(separator: ", ") }

  func deleteClipOverlay() {
    guard let j = selectedClipOverlay else { return }
    change("Delete") { $0.deleteClipOverlay(j) }
    selectedClipOverlay = nil
    syncClipOverlayPlayers()
  }

  /// Whether Split would cut the selected overlay at the playhead.
  var canSplitClipOverlay: Bool {
    guard let j = selectedClipOverlay, cut.clipOverlays.indices.contains(j) else { return false }
    let o = cut.clipOverlays[j], least = o.timed ? TimelineCut.shortest : cut.oneFrame
    return time - o.from >= least - 1e-9 && o.to - time >= least - 1e-9
  }

  /// The selected overlay cut in two at the playhead, the right half selected, as a clip's Split.
  func splitClipOverlay() {
    guard let j = selectedClipOverlay else { return }
    pause()
    var right: Int?
    change("Split") { right = $0.splitClipOverlay(j, at: time); return right != nil }
    if let right { selectedClipOverlay = right } else { show("Move the playhead onto the overlay to split it") }
  }

  /// The selected overlay's volume, as the Volume slider has it (0…2).
  var clipOverlayVolume: Double { selectedClipOverlay.map { cut.clipOverlayVolume($0) } ?? 1 }
  /// How strongly the selected overlay shows, 0…1 (Blend's slider).
  var clipOverlayStrength: Double {
    guard let j = selectedClipOverlay, cut.clipOverlays.indices.contains(j) else { return 1 }
    return min(1, max(0, clipOverlayShown(j).opacity ?? 1))           // (its keyframes' at the playhead)
  }
  /// A file's width over its height the right way up.
  nonisolated static func uprightAspect(_ file: URL, photo: Bool) async -> Double? {
    await uprightSize(file, photo: photo).map { Double($0.width / $0.height) }
  }

  // MARK: the overlays on screen

  /// The playhead past the last clip, an overlay running on there: the preview shows the edit's background under it,
  /// as the saved video does.
  var pastMainTrack: Bool { cut.videoLength > cut.duration + 1e-6 && time >= cut.duration - 1e-6 }

  /// The overlays showing at the playhead, the last in front.
  var clipOverlaysShowing: [Int] {
    cut.clipOverlays.indices.filter { !cut.clipOverlays[$0].disabled && cut.clipOverlays[$0].from <= time && time < cut.clipOverlays[$0].to }
  }

  /// Video overlays starting within the next second whose players the warm pool already holds (syncClipOverlayPlayers):
  /// laid out unseen on the preview so their picture is already on screen the frame they start. A player's layer
  /// attached only at the cut shows nothing for its first few frames, so a talking head cut into back-to-back pieces
  /// vanished (or went black) for a moment at every cut.
  var clipOverlaysUpcoming: [Int] {
    cut.clipOverlays.indices.filter { j in
      let o = cut.clipOverlays[j]
      return !o.disabled && !o.photo && o.from > time && o.from - time <= 1.0 && clipOverlayPlayers[clipOverlayPlayerKey(o)] != nil
    }
  }

  /// The selected overlay, while it shows at the playhead: what a drag on the preview moves.
  var selectedClipOverlayShowing: Int? {
    guard let j = selectedClipOverlay, cut.clipOverlays.indices.contains(j), cut.clipOverlays[j].from <= time, time < cut.clipOverlays[j].to else { return nil }
    return j
  }

  /// Clears the cached project media map used by `syncClipOverlayPlayers` (called when a reversed/smoothed copy is written).
  func invalidateOverlayMediaCache() {
    overlayMediaCache = nil
    overlayMediaCacheRev = -1
  }

  /// Cached `store.media` lookup for `syncClipOverlayPlayers`: avoids scanning `media/`, `cutouts/`, and `reversed/`
  /// directories on disk on every 60 fps scrub/play tick (~530 ms across a big speed run).
  private func overlayMedia(for showing: [Int]) -> [String: URL] {
    guard !showing.isEmpty else { return [:] }
    let rev = store.editRevision
    if let cached = overlayMediaCache, overlayMediaCacheRev == rev {
      var hit = true
      for j in showing {
        let o = cut.clipOverlays[j]
        if cached[o.clip] == nil { hit = false; break }
        if o.reversed, !o.photo, ReversedFootage.copy(clip: o.clip, a: o.a, b: o.b, media: cached) == nil { hit = false; break }
      }
      if hit { return cached }
    }
    let fresh = store.media
    overlayMediaCache = fresh
    overlayMediaCacheRev = rev
    return fresh
  }

  private func overlayMedia(for o: TimelineCut.ClipOverlayItem) -> [String: URL] {
    let rev = store.editRevision
    if let cached = overlayMediaCache, overlayMediaCacheRev == rev, cached[o.clip] != nil,
       (!o.reversed || o.photo || ReversedFootage.copy(clip: o.clip, a: o.a, b: o.b, media: cached) != nil) {
      return cached
    }
    let fresh = store.media
    overlayMediaCache = fresh
    overlayMediaCacheRev = rev
    return fresh
  }

  /// An overlay's player is kept by the overlay's own name, not its place in the order: Layers or a drag to another
  /// row moves it in the list and its picture plays on. (A reversed overlay's player plays its reversed copy: another
  /// player for each copy, its times that copy's.)
  func clipOverlayPlayerKey(_ o: TimelineCut.ClipOverlayItem) -> String {
    guard o.reversed else { return "\(o.tag.value)|\(o.clip)" }
    return clipOverlayPlayerKey(o, media: overlayMedia(for: o))
  }

  func clipOverlayPlayerKey(_ o: TimelineCut.ClipOverlayItem, media: [String: URL]) -> String {
    guard o.reversed else { return "\(o.tag.value)|\(o.clip)" }
    return "\(o.tag.value)|\(o.clip)|reversed|" + (clipOverlayReversed(o, media: media)?.copy.key ?? "")
  }

  /// A reversed video overlay's copy (ReversedFootage) and its file, nil when it plays forwards or has no copy yet (it
  /// shows black until one's made, never its footage forwards: makeMissingReversed).
  func clipOverlayReversed(_ o: TimelineCut.ClipOverlayItem) -> (copy: ReversedFootage.Copy, file: URL)? {
    guard o.reversed, !o.photo else { return nil }
    return clipOverlayReversed(o, media: overlayMedia(for: o))
  }

  func clipOverlayReversed(_ o: TimelineCut.ClipOverlayItem, media: [String: URL]) -> (copy: ReversedFootage.Copy, file: URL)? {
    guard o.reversed, !o.photo, let c = ReversedFootage.copy(clip: o.clip, a: o.a, b: o.b, media: media), let f = media[c.key] else { return nil }
    return (c, f)
  }

  /// The start of a timing whose item is the overlay's smeared copy (the copy's file name follows).
  static let clipOverlaySmearTiming = "smear|"

  /// How a video overlay's player times its footage: "" when it plays the clip's own file at the overlay's speed (to
  /// 10x); along a speed curve, or past 10x, its item is a track of its own with its footage squeezed and stretched to
  /// the time it plays (TimelinePreview.overlayItem), played at 1x, and this is what that item was made for (its footage
  /// and timing).
  static func clipOverlayTimingKey(_ o: TimelineCut.ClipOverlayItem) -> String {
    guard !o.photo, o.curve != nil || o.speed > 10 else { return "" }
    return "\(o.a)|\(o.b)|\(o.speed)|" + (o.curve.map { "\($0.points)|\($0.timing ?? "")" } ?? "")
  }

  /// An overlay's player given the item its timing now needs (clipOverlayTimingKey): its own track along its curve or
  /// past 10x, or the clip's file again. One retimed over and over (a point dragged, the ruler) is made once it rests;
  /// until then it plays what it had. Its look is put on the new item.
  private func retimeClipOverlayPlayer(_ o: TimelineCut.ClipOverlayItem, key: String, player p: AVPlayer, to timing: String, media: [String: URL]? = nil) {
    if clipOverlayItemTasks[key]?.want == timing { return }               // (already being made, or it couldn't be: not tried again)
    // (the first one at once; one that follows another while that is still being made waits for it to rest)
    let rests = clipOverlayItemTasks[key] == nil && (clipOverlayItemKeys[key, default: ""].isEmpty || timing.isEmpty) ? 0.0 : 0.12
    clipOverlayItemTasks[key]?.task.cancel()
    let resolved = media ?? overlayMedia(for: o)
    guard let file = resolved[o.clip] else { return }
    // (back to its plain item: a reversed one's is its reversed copy, as its player started, never its footage forwards;
    // keep the lighter 1080p working copy when available so retimed 4K overlays don't jump back to raw 4K.)
    let reversed = clipOverlayReversed(o, media: resolved)
    let plain = reversed?.file ?? (PreviewProxyMonitor.shared.preferProxies ? PreviewCopies.made(file) : nil) ?? file
    let retimedStart = reversed?.copy.placement(a: o.a, b: o.b).start ?? o.a
    let smeared = timing.hasPrefix(Self.clipOverlaySmearTiming) ? store.smoothedDir.appendingPathComponent(String(timing.dropFirst(Self.clipOverlaySmearTiming.count))) : nil
    let task = Task { [weak self, weak p] in
      if rests > 0 { try? await Task.sleep(for: .seconds(rests)) }
      guard !Task.isCancelled else { return }
      // (a sped-up one with Motion blur: its smeared copy, timed as the timeline plays it, as an own track is)
      let item: AVPlayerItem?
      if timing.isEmpty { item = AVPlayerItem(url: plain) }
      else if let copy = smeared { item = AVPlayerItem(url: copy) }
      else { item = await TimelinePreview.overlayItem(plain, o, sourceStart: retimedStart) }
      guard !Task.isCancelled, let self, let p, self.clipOverlayPlayers[key] === p, self.clipOverlayItemTasks[key]?.want == timing else { return }
      // (one that couldn't be made keeps its place here, so the same timing isn't asked for again on every tick)
      guard let item else { return }
      self.clipOverlayItemTasks[key] = nil
      // (stopped, so the next sync puts the new item on the moment showing and starts it again: a player keeps neither
      // its place nor a sure rate across a new item)
      p.pause()
      p.replaceCurrentItem(with: item)
      self.clipOverlaySeekers[key] = nil
      self.clipOverlayAnchors[key] = nil
      self.clipOverlayItemKeys[key] = timing
      self.dressClipOverlayItem(item, key: key)
      // its look goes on the new item: a composition still being made for the old one is no longer in the way
      self.clipOverlayLooks.madeOrNot(key)
      self.clipOverlayLooks.set(key, nil)
      self.syncClipOverlayPlayers()
    }
    clipOverlayItemTasks[key] = (timing, task)
  }

  /// An overlay player's item made ready: an HDR clip plays as the render saves it (tone-mapped on every frame, by a
  /// compositor of the app's own: HDRToneMap.playbackComposition), not brighter than the picture round it; its look is drawn
  /// there too.
  private func dressClipOverlayItem(_ item: AVPlayerItem, key: String) {
    let looks = clipOverlayLooks
    Task { [weak self] in
      guard let ordinary = await HDRToneMap.playbackComposition(item.asset, draw: { looks.drawn(key, $0, at: $1.seconds) }),
            let self, !self.closed,
            let p = self.clipOverlayPlayers[key], p.currentItem === item else { return }
      item.videoComposition = ordinary
      if !self.playing { p.pause() }
      self.clipOverlayAnchors[key] = nil
      self.syncClipOverlayPlayers()
    }
  }

  /// An overlay as the preview draws it: while Auto reframe's panel is open on it (`clipOverlayWholeTag`), its whole
  /// picture in a box of the picture's own shape (no crop, no turn inside it), the panel's box drawn over it.
  func clipOverlayDisplayed(_ o: TimelineCut.ClipOverlayItem) -> TimelineCut.ClipOverlayItem {
    guard clipOverlayWholeTag == o.tag.value else { return o }
    var w = o
    w.crop = nil; w.reframe = nil; w.tilt = 0
    return w
  }

  /// Keeps what the overlay lane shows in step with the playhead: a silent player for each video on screen, at its
  /// footage's moment (playing with the video, held on its frame when it's paused), the others let go; a photo's
  /// picture and each clip's shape loaded once.
  func teardownClipOverlayPlayers() {
    for (_, task) in clipOverlayItemTasks { task.task.cancel() }
    clipOverlayItemTasks.removeAll()
    for (_, p) in clipOverlayPlayers {
      p.pause()
      p.replaceCurrentItem(with: nil)
    }
    clipOverlayPlayers.removeAll()
    clipOverlaySeekers.removeAll()
    clipOverlayAnchors.removeAll()
    clipOverlayItemKeys.removeAll()
    clipOverlayLooks.keep([])
  }

  func syncClipOverlayPlayers() {
    guard !closed else { teardownClipOverlayPlayers(); return }
    if cut.clipOverlays.isEmpty && clipOverlayPlayers.isEmpty { return }
    let showing = clipOverlaysShowing
    var wanted: Set<String> = []
    // Cached project media map: avoids listing media/, cutouts/, and reversed/ on disk on every scrub/play tick
    let media = overlayMedia(for: showing)
    let master = clipOverlayMaster()
    for j in showing {
      let o = clipOverlayDisplayed(cut.clipOverlays[j])
      guard let file = media[o.clip] else { continue }
      if clipOverlayAspects[o.clip] == nil || clipOverlayWholes[o.clip] == nil {
        if clipOverlayAspects[o.clip] == nil { clipOverlayAspects[o.clip] = 1 }   // (asked once)
        clipOverlayWholes[o.clip] = clipOverlayWholes[o.clip] ?? .zero
        Task { [weak self] in
          guard let self, !self.closed, let size = await self.uprightPixels(o.clip, photo: o.photo) else { return }
          self.clipOverlayAspects[o.clip] = Double(size.width / size.height)
          self.clipOverlayWholes[o.clip] = size
        }
      }
      if o.photo {
        // (decoded ahead off the main thread when it could be: TimelineEditorModel.decodePhotosAhead)
        if clipOverlayPhotos[o.clip] == nil, let image = photosAhead.removeValue(forKey: o.clip) ?? TimelinePreview.photo(file) { clipOverlayPhotos[o.clip] = image }
        if (clipOverlayWholes[o.clip]?.width ?? 0) <= 0, let size = PhotoLoader.size(file) { clipOverlayWholes[o.clip] = size }   // (what its Crop is in)
        continue
      }
      // a reversed overlay plays its reversed copy forwards (none yet: black, and the copy made); its player is the copy's
      // (another copy covering it, after a trim or an undo, is another player: its times are that copy's)
      let reversed = clipOverlayReversed(o, media: media)
      if o.reversed, reversed == nil { makeMissingReversed(); continue }
      let key = clipOverlayPlayerKey(o, media: media)
      wanted.insert(key)
      let p: AVPlayer
      if let have = clipOverlayPlayers[key] { p = have } else {
        // Use the lighter 1080p working copy when available and Proxy mode is on so stacked 4K overlays scrub smoothly.
        let playFile = reversed?.file ?? (PreviewProxyMonitor.shared.preferProxies ? PreviewCopies.made(file) : nil) ?? file
        p = AVPlayer(url: playFile)
        p.isMuted = true
        p.automaticallyWaitsToMinimizeStalling = false
        p.actionAtItemEnd = .pause
        clipOverlayPlayers[key] = p
        clipOverlayItemKeys[key] = ""
        if let item = p.currentItem { dressClipOverlayItem(item, key: key) }
      }
      // Along a curve or past 10x its item is a track of its own, timed as the overlay is (made when its timing changes);
      // sped up with Motion blur, its smeared copy once it's made, likewise a track of its own at 1x
      let smearedCopy = clipOverlaySmeared(o, media: media)
      let timing = smearedCopy.map { Self.clipOverlaySmearTiming + $0.lastPathComponent } ?? Self.clipOverlayTimingKey(o)
      if clipOverlayItemKeys[key, default: ""] != timing { retimeClipOverlayPlayer(o, key: key, player: p, to: timing, media: media) }
      else if let waiting = clipOverlayItemTasks[key] { waiting.task.cancel(); clipOverlayItemTasks[key] = nil }   // (back where it was)
      let ownTrack = !clipOverlayItemKeys[key, default: ""].isEmpty
      // its Adjust and filter, drawn on each frame (not its Motion blur where its smeared copy plays: that's in it)
      setClipOverlayLook(o, key: key, player: p, ownTrack: ownTrack, smeared: clipOverlayItemKeys[key, default: ""].hasPrefix(Self.clipOverlaySmearTiming), media: media)
      // where its player should be, and how fast: its own track's seconds are the timeline's from its start, at 1x; the
      // clip's file plays the footage showing, at its Speed (a curve's average until its own track is made)
      // (a reversed one's copy shows footage second s at copy.time(s), read forwards)
      if playing, clipOverlayItemKeys[key, default: ""] != timing || !overlayMatchesPlayedTiming(o) {
        if p.rate != 0 { p.pause() }
        clipOverlayAnchors[key] = nil
        continue
      }

      let t = min(max(o.from, master?.seconds ?? time), max(o.from, o.to - 0.0001))
      let source = o.source(at: t)
      let expected = max(0, ownTrack ? t - o.from : reversed.map { $0.copy.time(source) } ?? source)
      let speed = ownTrack ? 1 : min(10, o.averageSpeed)
      let at = CMTime(seconds: expected, preferredTimescale: 60_000)
      let seeker = clipOverlaySeekers[key] ?? { let s = ExactSeeker(p); clipOverlaySeekers[key] = s; return s }()
      guard let master, p.currentItem?.status == .readyToPlay else {
        if p.rate != 0 { p.pause() }
        clipOverlayAnchors[key] = nil
        let headed = seeker.target?.seconds ?? p.currentTime().seconds
        if !headed.isFinite || abs(headed - expected) > speed / 60 { seeker.seek(to: at) }
        continue
      }

      var anchor = clipOverlayAnchors[key] ?? OverlayPlaybackAnchor()
      let rate = Float(master.rate * speed)
      let frame = speed / 30
      let now = p.currentItem?.timebase.map {
        CMSyncConvertTime(master.host, from: CMClockGetHostTimeClock(), to: $0).seconds
      } ?? p.currentTime().seconds
      let drift = now.isFinite ? abs(now - expected) : .infinity
      if !anchor.primed {
        anchor.primed = true
        clipOverlayAnchors[key] = anchor
        if seeker.target == nil, drift > frame { seeker.seek(to: at) }
      }
      guard seeker.target == nil else { continue }
      let advancing = p.timeControlStatus == .playing
      let since = anchor.host.map { (master.host - $0).seconds } ?? .infinity
      if anchor.host == nil || (advancing && abs(p.rate - rate) > 0.001)
        || (since >= 0.2 && (!advancing || drift > frame)) {
        p.setRate(rate, time: at, atHostTime: master.host)
        anchor.host = master.host
        clipOverlayAnchors[key] = anchor
      }
    }
    // Warm-pool nearby non-showing video overlays (especially split halves on V2/V3) so crossing a split cut or hover-skimming
    // onto an adjacent overlay segment already has a decoded, readyToPlay AVPlayerItem with zero cold-open blink or black flash.
    // Cap warm players tightly so large multi-overlay projects don't hold 8 simultaneous VideoToolbox decoders in RAM.
    let warmLimit = 3
    let warmReach = 15.0
    let warmBudget = max(0, min(warmLimit, TimelineCut.clipOverlayVideosAtOnce) - wanted.count)
    if warmBudget > 0 {
      let showingSet = Set(showing)
      let candidates = cut.clipOverlays.indices
        .filter { j in
          guard !showingSet.contains(j) else { return false }
          let o = cut.clipOverlays[j]
          guard !o.photo, !o.disabled else { return false }
          if o.reversed {
            guard let cached = overlayMediaCache, ReversedFootage.copy(clip: o.clip, a: o.a, b: o.b, media: cached) != nil else { return false }
          }
          let dist = min(abs(o.from - time), abs(o.to - time))
          return dist <= warmReach
        }
        .sorted { a, b in
          let oa = cut.clipOverlays[a], ob = cut.clipOverlays[b]
          let da = (oa.from >= time ? 0.0 : 4.0) + min(abs(oa.from - time), abs(oa.to - time))
          let db = (ob.from >= time ? 0.0 : 4.0) + min(abs(ob.from - time), abs(ob.to - time))
          return da < db
        }
        .prefix(warmBudget)
      if !candidates.isEmpty {
        let warmMedia = overlayMedia(for: Array(candidates))
        for j in candidates {
          let o = clipOverlayDisplayed(cut.clipOverlays[j])
          guard let file = warmMedia[o.clip] else { continue }
          if clipOverlayAspects[o.clip] == nil || clipOverlayWholes[o.clip] == nil {
            if clipOverlayAspects[o.clip] == nil { clipOverlayAspects[o.clip] = 1 }
            clipOverlayWholes[o.clip] = clipOverlayWholes[o.clip] ?? .zero
            Task { [weak self] in
              guard let self, !self.closed, let size = await self.uprightPixels(o.clip, photo: false) else { return }
              self.clipOverlayAspects[o.clip] = Double(size.width / size.height)
              self.clipOverlayWholes[o.clip] = size
            }
          }
          let reversed = clipOverlayReversed(o, media: warmMedia)
          if o.reversed, reversed == nil { continue }
          let key = clipOverlayPlayerKey(o, media: warmMedia)
          wanted.insert(key)
          let p: AVPlayer
          if let have = clipOverlayPlayers[key] { p = have } else {
            let playFile = reversed?.file ?? (PreviewProxyMonitor.shared.preferProxies ? PreviewCopies.made(file) : nil) ?? file
            p = AVPlayer(url: playFile)
            p.isMuted = true
            p.automaticallyWaitsToMinimizeStalling = false
            p.actionAtItemEnd = .pause
            clipOverlayPlayers[key] = p
            clipOverlayItemKeys[key] = ""
            if let item = p.currentItem { dressClipOverlayItem(item, key: key) }
          }
          let smearedCopy = clipOverlaySmeared(o, media: warmMedia)
          let timing = smearedCopy.map { Self.clipOverlaySmearTiming + $0.lastPathComponent } ?? Self.clipOverlayTimingKey(o)
          if clipOverlayItemKeys[key, default: ""] != timing { retimeClipOverlayPlayer(o, key: key, player: p, to: timing, media: warmMedia) }
          else if let waiting = clipOverlayItemTasks[key] { waiting.task.cancel(); clipOverlayItemTasks[key] = nil }
          let ownTrack = !clipOverlayItemKeys[key, default: ""].isEmpty
          setClipOverlayLook(o, key: key, player: p, ownTrack: ownTrack, smeared: clipOverlayItemKeys[key, default: ""].hasPrefix(Self.clipOverlaySmearTiming), media: warmMedia)
          if p.rate != 0 { p.pause() }
          clipOverlayAnchors[key] = nil
          let entryT = time <= o.from ? o.from : max(o.from, o.to - 1.0 / 30.0)
          let entrySource = o.source(at: entryT)
          var expectedEntry = max(0, ownTrack ? entryT - o.from : reversed.map { $0.copy.time(entrySource) } ?? entrySource)
          if let itemDur = p.currentItem?.duration.seconds, itemDur.isFinite, itemDur > 0 {
            expectedEntry = min(expectedEntry, max(0, itemDur - 0.04))
          }
          let speed = ownTrack ? 1 : min(10, o.averageSpeed)
          let entryAt = CMTime(seconds: expectedEntry, preferredTimescale: 60_000)
          let seeker = clipOverlaySeekers[key] ?? { let s = ExactSeeker(p); clipOverlaySeekers[key] = s; return s }()
          let headed = seeker.target?.seconds ?? p.currentTime().seconds
          if !headed.isFinite || abs(headed - expectedEntry) > speed / 30 {
            seeker.seek(to: entryAt)
          }
        }
      }
    }

    var removed = false
    for (key, p) in clipOverlayPlayers where !wanted.contains(key) {
      p.pause()
      p.replaceCurrentItem(with: nil)
      clipOverlayPlayers[key] = nil
      clipOverlaySeekers[key] = nil
      clipOverlayAnchors[key] = nil
      clipOverlayItemKeys[key] = nil
      clipOverlayItemTasks[key]?.task.cancel(); clipOverlayItemTasks[key] = nil
      removed = true
    }
    if removed { clipOverlayLooks.keep(wanted) }
    pruneClipOverlayPhotos(showing: showing)
  }

  /// Bounds full-res decoded overlay photos in RAM (at most `maxCachedOverlayPhotos`) so 30-photo slideshows don't
  /// accumulate 1+ GB of uncompressed images while keeping everything near the playhead instant.
  static let maxCachedOverlayPhotos = 12
  func pruneClipOverlayPhotos(showing: [Int]) {
    let referenced = Set(cut.clipOverlays.filter(\.photo).map(\.clip))
    for key in Array(clipOverlayPhotos.keys) where !referenced.contains(key) {
      clipOverlayPhotos.removeValue(forKey: key)
    }
    guard clipOverlayPhotos.count > Self.maxCachedOverlayPhotos else { return }
    var keep = Set(showing.compactMap { j -> String? in
      guard cut.clipOverlays.indices.contains(j), cut.clipOverlays[j].photo else { return nil }
      return cut.clipOverlays[j].clip
    })
    let nearest = cut.clipOverlays
      .filter { $0.photo && clipOverlayPhotos[$0.clip] != nil && !keep.contains($0.clip) }
      .sorted { min(abs($0.from - time), abs($0.to - time)) < min(abs($1.from - time), abs($1.to - time)) }
    for o in nearest where keep.count < Self.maxCachedOverlayPhotos {
      keep.insert(o.clip)
    }
    for key in Array(clipOverlayPhotos.keys) where !keep.contains(key) {
      clipOverlayPhotos.removeValue(forKey: key)
    }
  }

  private func overlayMatchesPlayedTiming(_ o: TimelineCut.ClipOverlayItem) -> Bool {
    guard let previous = played?.clipOverlays.first(where: { $0.tag.value == o.tag.value }) else { return false }
    return !previous.disabled && previous.clip == o.clip && previous.from == o.from
      && previous.a == o.a && previous.b == o.b && previous.speed == o.speed
      && previous.curve == o.curve && previous.reversed == o.reversed
  }
}

/// The overlay lane's clips on screen at the playhead, over the preview (or, `box`, the selected one's box over the
/// preview's edges).
struct TimelineClipOverlays: View {
  let model: TimelineEditorModel
  var box = false
  /// These alone (where Arrange layers put them among the texts and stickers: TimelineDrawnLayers); nil for all.
  var only: Set<Int>? = nil
  /// The selected one moved by its own gesture: when the preview's isn't on (ClipOverlayPreviewFingers), as while Mask's
  /// handles are over it.
  var ownFingers = true

  var body: some View {
    GeometryReader { g in
      ZStack(alignment: .topLeading) {
        if box { selectedBox(in: g.size) } else {
          // in the edit's order, the last in front (each kept by its own name, so a change of order moves its view)
          let ovRows = model.cut.clipOverlayRows
          // (in a transition at a join of two, the saved video's own picture of it in place of the overlays' views:
          // TimelineOverlayTransitions.swift; its picture there from within reach of one, to draw its frames ahead)
          let joined = model.cut.clipOverlayTransitionWindows(at: model.time).map { (out: $0.out, into: $0.into) }
          let near = model.cut.clipOverlayTransitionWindows(near: model.time, reach: TimelinePreview.edgeReach)
          let drawnJoin = !joined.isEmpty && OverlayTransitionFrames.of(model).picture(joined, at: model.time) != nil
          // (with the video overlays about to start, unseen, so their picture is up the frame they start)
          let upcoming = drawnJoin ? [] : model.clipOverlaysUpcoming
          // the speaker behind an overlay blurred or dimmed while it's up (its `under`), under every overlay: dimmed as
          // the saved video dims it; blurred by the system's thin material standing in for its blur
          if only == nil, let u = underNow() {
            Group {
              if u.dim { Color.black.opacity(1 - pow(1 - 0.45 * u.p, 2)) } else { Rectangle().fill(.ultraThinMaterial).opacity(u.p) }
            }
            .frame(width: g.size.width, height: g.size.height)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
          }
          ForEach((model.clipOverlaysShowing + upcoming).filter { j in
            !drawnJoin && (only?.contains(j) ?? true) && !(ovRows.indices.contains(j) && model.isRowHidden(.overlay, row: min(ovRows[j], TimelineStrip.clipOverlayRowsShown - 1)))
          }.map { (j: $0, tag: model.cut.clipOverlays[$0].tag.value, unseen: upcoming.contains($0)) }, id: \.tag) { showing in
            ZStack(alignment: .topLeading) {
              glassPane(showing.j, in: g.size)
              item(showing.j, in: g.size)
            }
              .opacity(showing.unseen ? 0 : 1)
              .allowsHitTesting(!showing.unseen)
              .accessibilityHidden(showing.unseen)
          }
          if !near.isEmpty, only.map({ only in near.contains { only.contains($0.out) || only.contains($0.into) } }) ?? true {
            OverlayTransitionPicture(model: model).frame(width: g.size.width, height: g.size.height)
          }
        }
      }
    }
    .coordinateSpace(.named(LayerCanvas.space))
  }

  /// An overlay's frosted-glass pane (EditDocument.ClipOverlay.glass), behind it where it rests: upright, 28 px bigger
  /// each way, its corners its own Round corners' and 20 px more (44 with none), the picture under it frosted (the
  /// system's thin material standing in for the saved video's blur), lightened, with a pale rim (ClipOverlayPictures.glassPane).
  @ViewBuilder private func glassPane(_ j: Int, in canvas: CGSize) -> some View {
    let o = model.clipOverlayShown(j)
    if o.glass {
      let u = canvas.width / max(1, model.frameSize.width), s = size(o, in: canvas), pad = 28 * u
      let own = o.mask.flatMap { m -> Double? in
        guard m.kind == "rectangle", let c = m.corners, c > 0 else { return nil }
        return min(s.width * (m.w ?? 1), s.height * (m.h ?? 1)) / 4 * min(100, c) / 100
      }
      let shape = RoundedRectangle(cornerRadius: (own ?? 24 * u) + 20 * u)
      shape.fill(.ultraThinMaterial)
        .overlay(shape.fill(Color.white.opacity(0.22)))
        .overlay(shape.stroke(Color.white.opacity(0.55), lineWidth: 1.5 * u))
        .frame(width: s.width + 2 * pad, height: s.height + 2 * pad)
        .position(x: o.x * canvas.width, y: o.y * canvas.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
  }

  /// The overlay showing now whose `under` blurs or dims the speaker behind it (of several, the one furthest from its
  /// ends, as the saved video picks), and how far it has come on (its In's length to come on, 0.3 s with none; its Out's
  /// to go, 0.2 s), as Renderer.compose has it. Nil when none.
  private func underNow() -> (dim: Bool, p: Double)? {
    let t = model.time
    let up = model.clipOverlaysShowing.compactMap { j -> TimelineCut.ClipOverlayItem? in
      guard model.cut.clipOverlays.indices.contains(j) else { return nil }
      let o = model.cut.clipOverlays[j]
      return o.under != nil && !o.disabled ? o : nil
    }
    guard let o = up.max(by: { min(t - $0.from, $0.to - t) < min(t - $1.from, $1.to - t) }) else { return nil }
    let p = min(1, max(0, min((t - o.from) / max(0.05, o.enter?.dur ?? 0.3), (o.to - t) / max(0.05, o.exit?.dur ?? 0.2))))
    return (o.under == "dim", p)
  }

  /// The box an overlay shows in: as wide as its `size` says, as tall as what it shows (its crop, or its picture).
  private func size(_ o: TimelineCut.ClipOverlayItem, in canvas: CGSize) -> CGSize {
    let w = o.size * canvas.width
    return CGSize(width: w, height: w / max(0.01, model.clipOverlayShownAspect(o)))
  }

  /// A video overlay's player in its box: the whole picture laid so that the part its Crop shows fills the box, the rest
  /// clipped away; its Mask the same shape the saved video cuts.
  @ViewBuilder private func video(_ p: AVPlayer, _ o: TimelineCut.ClipOverlayItem, box s: CGSize) -> some View {
    let part = model.clipOverlayShownPart(o)
    let whole = CGSize(width: s.width / max(0.001, part.width), height: s.height / max(0.001, part.height))
    // (see-through with its Remove BG or Chroma key on, or with a named In preset, which leaves parts of its box clear as it plays)
    let player = PlayerLayerView(player: p, seeThrough: (o.background.map { $0.off != true } ?? false) || o.chroma != nil || model.clipOverlayPresetIn(o) != nil)
      .frame(width: whole.width, height: whole.height)
      .rotationEffect(.degrees(o.tilt), anchor: UnitPoint(x: part.midX, y: part.midY))
      .offset(x: -part.minX * whole.width, y: -part.minY * whole.height)
      .frame(width: s.width, height: s.height, alignment: .topLeading)
      .clipped()
    if let mask = model.clipOverlayMaskPicture(o) {
      player.mask { Image(uiImage: mask).resizable().frame(width: s.width, height: s.height) }
    } else { player }
  }

  @ViewBuilder private func item(_ j: Int, in canvas: CGSize) -> some View {
    // (where its keyframes have it at the playhead)
    let o = model.clipOverlayShown(j), selected = model.selectedClipOverlay == j, s = size(o, in: canvas)
    // its In or Out, or its Combo, at the playhead, about its own middle (ClipAnimations, as the saved video moves it)
    let moved = ClipAnimations.state(enter: o.enter, exit: o.exit, combo: o.combo, at: model.time - o.from, length: o.length)
    let baseItem = Group {
      if o.photo {
        // (its Crop, Adjust and filter and its Mask are in the picture: TimelineEditorModel.clipOverlayPicture)
        if let image = model.clipOverlayPicture(o) {
          if model.clipOverlayMaskMoves(o), let mask = model.clipOverlayMaskPicture(o) {
            Image(uiImage: image).resizable().mask { Image(uiImage: mask).resizable().frame(width: s.width, height: s.height) }
          } else {
            let spill = model.clipOverlayPictureSpill(o)
            Image(uiImage: image).resizable().frame(width: s.width * (1 + 2 * spill.width), height: s.height * (1 + 2 * spill.height))
          }
        } else { Color.black }
      } else if let p = model.clipOverlayPlayers[model.clipOverlayPlayerKey(o)] {
        video(p, o, box: s)
      } else { Color.black }
    }
      // its zoom inside its box (innerZoom), about its middle, cut to the box (its Mask, drawn in the picture here, grows
      // with it; the saved video keeps the mask still)
      .scaleEffect(EditDocument.ClipOverlay.innerZoom(o.innerZoom, progress: (model.time - o.from) / max(0.001, o.length)))
      .frame(width: s.width, height: s.height)
      .clipShape(Rectangle().inset(by: o.photo ? -s.width * model.clipOverlayPictureSpill(o).width : 0))
      // its card look behind it, its border and drop shadow, turning and growing with it
      .modifier(OverlayCardLook(border: o.border, shadow: o.shadow, backing: o.backing ?? [], sticker: o.sticker, unit: canvas.width / max(1, model.frameSize.width), size: s,
                                silhouette: model.clipOverlayMaskPicture(o) ?? (o.photo && o.background.map { $0.off != true } == true ? model.clipOverlayPicture(o) : nil)))
      .scaleEffect(x: (o.flipX == true ? -1 : 1) * (moved?.scale ?? 1) * max(0.001, moved?.flipX ?? 1), y: moved?.scale ?? 1)
      .contentShape(Rectangle())
      .rotationEffect(.degrees((o.rotate ?? 0) + (moved?.rotate ?? 0)))
      .opacity((o.opacity ?? 1) * (moved?.opacity ?? 1))
      .blendMode(model.cut.clipOverlayBlend(j)?.mode ?? .normal)        // with the player and whatever else is under it
      .position(x: (o.x + (moved?.dx ?? 0)) * canvas.width, y: (o.y + (moved?.dy ?? 0)) * canvas.height)
      .onTapGesture {
        guard !model.shouldIgnoreLayerTap() else { return }
        model.pause()
        model.selectedClipOverlay = selected ? nil : j
      }
      // (usually the preview's own gesture moves it: ClipOverlayPreviewFingers)
      .modifier(LayerFingers(editor: model, id: TimelineEditorModel.clipOverlayID(j), canvas: canvas,
                             on: selected && ownFingers && !model.isRowLocked(.overlay, row: model.clampedRow(.overlay, index: j))))
      .accessibilityElement()
      .accessibilityLabel(o.photo ? "Overlay photo on screen" : "Overlay video on screen")
      .accessibilityValue(describe(o))
      .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
      .accessibilityIdentifier("timeline.clipOverlayOnScreen.\(j)")
    if o.photo, let mb = o.motionBlur, MotionBlurs.drawn(mb), MotionBlurs.hasKeyframedMove(o.keyframes),
       let image = model.clipOverlayPicture(o) {
      let samples = overlayKeyframedSamples(j: j, o: o, mb: mb, in: canvas)
      if samples.count >= 2 {
        ZStack {
          let share = 1.0 / Double(samples.count + 1)
          ForEach(Array(samples.enumerated()), id: \.offset) { _, p in
            let w = p.size * canvas.width, h = w / max(0.01, model.clipOverlayShownAspect(o))
            Image(uiImage: image).resizable()
              .frame(width: w, height: h)
              .scaleEffect(x: (o.flipX == true ? -1 : 1) * (moved?.scale ?? 1) * max(0.001, moved?.flipX ?? 1), y: moved?.scale ?? 1)
              .rotationEffect(.degrees(p.rotate + (moved?.rotate ?? 0)))
              .opacity(p.opacity * (moved?.opacity ?? 1) * share)
              .blendMode(model.cut.clipOverlayBlend(j)?.mode ?? .normal)
              .position(x: (p.x + (moved?.dx ?? 0)) * canvas.width, y: (p.y + (moved?.dy ?? 0)) * canvas.height)
              .allowsHitTesting(false)
          }
          baseItem.opacity(share * 2)
        }
      } else {
        baseItem
      }
    } else {
      baseItem
    }
  }

  private func overlayKeyframedSamples(j: Int, o: TimelineCut.ClipOverlayItem, mb: EditDocument.MotionBlur, in canvas: CGSize) -> [VideoAgentCore.Keyframes.OverlayPlace] {
    let sp = MotionBlurs.spread(mb)
    guard let pLo = model.cut.clipOverlayPlace(j, at: min(o.to, max(o.from, model.time + sp.lo / 30))),
          let pHi = model.cut.clipOverlayPlace(j, at: min(o.to, max(o.from, model.time + sp.hi / 30))) else { return [] }
    let move = hypot((pHi.x - pLo.x) * canvas.width, (pHi.y - pLo.y) * canvas.height)
      + abs(pHi.size - pLo.size) * canvas.width * 0.5 + abs(pHi.rotate - pLo.rotate) * 2
    guard move >= 1.0 else { return [] }
    return MotionBlurs.moments(mb, count: 8).compactMap { m in
      model.cut.clipOverlayPlace(j, at: min(o.to, max(o.from, model.time + m / 30)))
    }
  }

  private func describe(_ o: TimelineCut.ClipOverlayItem) -> String {
    var parts = ["at \(Int((o.x * 100).rounded()))% \(Int((o.y * 100).rounded()))%", "size \(Int((o.size * 100).rounded()))"]
    if let r = o.rotate { parts.append("turned \(Int(r.rounded()))°") }
    if let b = o.blend.flatMap(EditDocument.OverlayBlend.init(rawValue:)) { parts.append("blend \(b.title)") }
    if let a = o.opacity { parts.append("strength \(Int((a * 100).rounded()))") }
    // its tools, each only when it's set
    if o.flipX == true { parts.append("mirrored") }
    if o.speed != 1 { parts.append(String(format: "speed %.1fx", o.speed)) }
    if let v = o.velocity { parts.append("velocity effect \(Velocity.title(v.kind))") }
    else if let c = o.curve { parts.append("speed curve \(SpeedCurve.title(c.kind))") }
    if o.changePitch { parts.append("pitch follows speed") }
    if let s = o.smooth { parts.append("smooth slow-mo \(s.title)") }
    if MotionBlurs.drawn(o.motionBlur) { parts.append("motion blur") }
    if let m = o.enter { parts.append("in \(m.kind)") }
    if let m = o.exit { parts.append("out \(m.kind)") }
    if let c = o.combo { parts.append("combo \(c)") }
    if let c = o.crop { parts.append("crop \(Int(c.w)) by \(Int(c.h))") }
    if o.tilt != 0 { parts.append("crop turned \(Int(o.tilt.rounded()))°") }
    if o.reframed { parts.append("auto reframe") }
    if !o.adjust.isEmpty || !o.maps.isEmpty { parts.append("adjusted") }
    if let f = o.filter { parts.append("filter \(f)") }
    if let m = o.mask { parts.append("mask \(m.kind)") }
    return parts.joined(separator: ", ")
  }

  @ViewBuilder private func selectedBox(in canvas: CGSize) -> some View {
    if !model.brushing, let j = model.selectedClipOverlay, model.cut.clipOverlays.indices.contains(j), !model.playing,
       model.cut.clipOverlays[j].from <= model.time, model.time < model.cut.clipOverlays[j].to {
      let row = model.clampedRow(.overlay, index: j)
      if !model.isRowHidden(.overlay, row: row) {
        let locked = model.isRowLocked(.overlay, row: row)
        let o = model.clipOverlayShown(j)
        LayerBox(editor: model, id: TimelineEditorModel.clipOverlayID(j), center: CGPoint(x: o.x * canvas.width, y: o.y * canvas.height), turn: o.rotate ?? 0,
                 size: size(o, in: canvas), canvas: canvas, idPrefix: "timeline.clipOverlayBox.",
                 topLeft: nil,
                 buttons: !locked,
                 desktopHandles: true)
      }
    }
  }
}

/// The selected overlay moved with a drag, sized with a pinch and turned with a twist, wherever they are on the
/// picture, as the selected clip is: on another overlay in front of it, on a text or sticker, on empty picture, so one
/// behind another, or one dragged wholly off the frame (its box then under the timeline), is taken hold of again. One
/// gesture over all of them, alongside theirs: a click still picks what's under the pointer. A drag must go a few
/// points before it moves anything, so a click that drifts a little stays a click.
struct ClipOverlayPreviewFingers: ViewModifier {
  let model: TimelineEditorModel
  let on: Bool
  @State private var size = CGSize.zero

  func body(content: Content) -> some View {
    let showing = model.selectedClipOverlayShowing
    let editable = showing.map { j in
      let r = model.clampedRow(.overlay, index: j)
      return !model.isRowHidden(.overlay, row: r) && !model.isRowLocked(.overlay, row: r)
    } ?? false
    content
      .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
      .modifier(LayerFingers(editor: model, id: TimelineEditorModel.clipOverlayID(showing ?? -1), canvas: size,
                             on: on && editable, minimumDistance: 6, simultaneous: true))
  }
}

extension EditDocument.OverlayBlend {
  /// The same mix on screen.
  var mode: BlendMode {
    switch self {
    case .darken: return .darken
    case .lighten: return .lighten
    case .overlay: return .overlay
    case .screen: return .screen
    case .hardLight: return .hardLight
    case .softLight: return .softLight
    case .multiply: return .multiply
    case .linearBurn: return .plusDarker          // (linear burn: the two added, less one)
    case .colorBurn: return .colorBurn
    case .colorDodge: return .colorDodge
    case .difference: return .difference
    }
  }
}

/// An overlay's card look in the editor's preview, behind it, as the saved video draws it
/// (ClipOverlayPictures.cardSurround): its border, its shape in the border's colour `border.width` of the edit's pixels
/// bigger all round, under that its cards behind (`backing`), and under those its drop shadow, its shape in black at
/// 0.45, 14 px lower, blurred 22. `unit`: the preview's points to one of the edit's pixels; `size`: its box. Its shape
/// is `silhouette` (its Mask, or a cut-out photo's own picture), else its whole box. A cut-out video's outline changes
/// every frame: its box stands in for it here.
struct OverlayCardLook: ViewModifier {
  var border: EditDocument.Border?
  var shadow: Bool
  /// Its cards behind (EditDocument.ClipOverlay.backing), between its shadow and its border: the last nearest it.
  var backing: [EditDocument.Backing] = []
  /// A photo sticker's edge (EditDocument.ClipOverlay.sticker): its shape 10 px bigger in white, over its border, and
  /// under the edge the sticker's shadow (black at 0.4, 6 px right, 10 px lower, blurred 10).
  var sticker = false
  var unit: Double
  var size: CGSize
  var silhouette: UIImage?

  func body(content: Content) -> some View {
    content
      .background { if sticker { shape(.white, grow: 10 * unit) } }
      .background { if sticker { shape(.black, grow: 10 * unit).opacity(0.4).blur(radius: 10 * unit).offset(x: 6 * unit, y: 10 * unit) } }
      .background {
        if let b = border, b.width > 0 {
          let c = LookMath.color(b.color) ?? .white
          shape(Color(red: Double(c.red), green: Double(c.green), blue: Double(c.blue)), grow: b.width * unit)
        }
      }
      .background {
        // (each moved by its offset, then turned about the box's middle, as the saved video draws it)
        ZStack {
          ForEach(Array(backing.enumerated()), id: \.offset) { _, bk in
            let c = LookMath.color(bk.color) ?? .white, (dx, dy) = bk.shift
            shape(Color(red: Double(c.red), green: Double(c.green), blue: Double(c.blue)), grow: 0)
              .offset(x: dx * unit, y: dy * unit).rotationEffect(.degrees(bk.tilt ?? 0))
          }
        }
      }
      .background { if shadow { shape(.black, grow: 0).opacity(0.45).blur(radius: 22 * unit).offset(y: 14 * unit) } }
  }

  @ViewBuilder private func shape(_ c: Color, grow w: Double) -> some View {
    let box = CGSize(width: size.width + 2 * w, height: size.height + 2 * w)
    Group {
      if let silhouette { Image(uiImage: silhouette).renderingMode(.template).resizable().foregroundStyle(c) } else { Rectangle().fill(c) }
    }
    .frame(width: box.width, height: box.height)
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}
