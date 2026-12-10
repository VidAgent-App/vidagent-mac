// A video clip's Freeze: first in the timeline toolbar's clip menu, it splits the selected clip at the
// playhead and puts a 3.0 s still of that frame in between, a photo piece (selected afterwards), one
// undo step "Freeze". No wait, notice or cost: the frame is read on the device. The still's picture is the clip's frame
// upright at its full size (the clip's turn applied, as its crop is measured), a JPEG kept in the video's media as any
// added photo is (ProjectStore.adoptData, "freeze-N.jpg"); how it looks and what moves is the cut's
// (TimelineCutFreeze.swift). If the frame can't be read (the clip's file missing) nothing changes and it says so.
import AVFoundation
import CoreImage
import ImageIO
import UIKit
import UniformTypeIdentifiers
import VideoAgentCore

extension TimelineEditorModel {
  /// Whether Freeze can work now: a video clip selected with the playhead on it.
  var canFreeze: Bool {
    guard let i = selected, cut.pieces.indices.contains(i), !cut.pieces[i].isGap, !freezing else { return false }
    return cut.freezeSpot(i, at: time) != nil
  }

  /// Freeze the selected clip at the playhead: the still selected after, the playhead on its first frame.
  func freezeSelected(beforeCommit: (@MainActor () -> Bool)? = nil) async {
    guard !closed, beforeCommit?() ?? true else { return }
    guard let i = selected, cut.pieces.indices.contains(i), !cut.pieces[i].isGap, !freezing else { return }
    if isRowLocked(.main, row: 0) { show("Main track is locked", for: 1.4); return }
    pause()
    let before = cut, t = time, p = cut.pieces[i]
    guard let spot = cut.freezeSpot(i, at: t) else { show("Move the playhead onto the clip"); return }
    guard let file = store.media[p.clip], FileManager.default.fileExists(atPath: file.path) else { show("Couldn't read this clip"); return }
    freezing = true
    defer { freezing = false }
    let rotate = clipRotate(p.clip)
    var read = await Self.stillFrame(file, at: spot.source, rotate: rotate)
    #if DEBUG
    // UI tests: a frame that can't be read, and one read slowly enough to change the cut meanwhile
    if ProcessInfo.processInfo.arguments.contains("-uiTestFreezeUnreadable") { read = nil }
    if ProcessInfo.processInfo.arguments.contains("-uiTestFreezeSlow") { try? await Task.sleep(for: .seconds(10)) }
    #endif
    guard !closed, beforeCommit?() ?? true else { return }
    guard let frame = read else { show("Couldn't read this clip"); return }
    // (anything changed while it was read: left as it is now, nothing half done)
    guard cut == before, selected == i else { return }
    if isRowLocked(.main, row: 0) { show("Main track is locked", for: 1.4); return }
    // the frame tried first on a copy, so a picture is never kept for a freeze that can't happen
    var trial = cut
    guard trial.freeze(i, at: t, still: "freeze-check", upright: frame.upright, frame: frameSize) != nil else { return }
    guard !closed, beforeCommit?() ?? true else { return }
    guard let still = store.adoptData(frame.jpeg, prefix: "freeze", ext: "jpg") else { show("Couldn't save the frame"); return }
    filmstrip.add(still.id, file: still.file, photo: true)
    var at: Int?
    change("Freeze") { c in at = c.freeze(i, at: t, still: still.id, upright: frame.upright, frame: frameSize); return at != nil }
    guard let at, cut.pieces.indices.contains(at) else { return }
    selected = at
    scrub(to: cut.starts[at])
  }

  var canFreezeOverlay: Bool {
    guard let j = selectedClipOverlay, cut.clipOverlays.indices.contains(j), !freezing else { return false }
    return cut.clipOverlayFreezeSpot(j, at: time) != nil
  }

  /// Freeze on a video overlay: a 3.0 s still of the frame at the playhead, a photo overlay that keeps its Crop, Mask
  /// and Adjust, in at the playhead (on its row, or a new row below with the rest of it: TimelineCut's
  /// freezeClipOverlay), one undo step "Freeze"; the still selected after, the playhead on its first frame.
  func freezeSelectedOverlay(beforeCommit: (@MainActor () -> Bool)? = nil) async {
    guard !closed, beforeCommit?() ?? true else { return }
    guard let j = selectedClipOverlay, cut.clipOverlays.indices.contains(j), !freezing else { return }
    if isRowLocked(.overlay, row: clampedRow(.overlay, index: j)) { show("Overlay track is locked", for: 1.4); return }
    pause()
    let before = cut, t = time, o = cut.clipOverlays[j], tag = o.tag.value
    guard let spot = cut.clipOverlayFreezeSpot(j, at: t) else { show("Move the playhead onto the overlay"); return }
    guard let file = store.media[o.clip], FileManager.default.fileExists(atPath: file.path) else { show("Couldn't read this clip"); return }
    freezing = true
    defer { freezing = false }
    let read = await Self.stillFrame(file, at: spot.source, rotate: clipRotate(o.clip))
    guard !closed, beforeCommit?() ?? true else { return }
    guard let frame = read else { show("Couldn't read this clip"); return }
    // (anything changed while it was read: left as it is now, nothing half done)
    guard cut == before, selectedClipOverlayTag == tag else { return }
    if isRowLocked(.overlay, row: clampedRow(.overlay, index: j)) { show("Overlay track is locked", for: 1.4); return }
    // tried first on a copy, so a picture is never kept for a freeze that can't happen
    var trial = cut
    guard trial.freezeClipOverlay(j, at: t, still: "freeze-check", upright: frame.upright) != nil else { show(Self.clipOverlayLimitNote, for: 2); return }
    guard !closed, beforeCommit?() ?? true else { return }
    guard let still = store.adoptData(frame.jpeg, prefix: "freeze", ext: "jpg") else { show("Couldn't save the frame"); return }
    filmstrip.add(still.id, file: still.file, photo: true)
    var at: Int?
    change("Freeze") { c in at = c.freezeClipOverlay(j, at: t, still: still.id, upright: frame.upright); return at != nil }
    guard let at, cut.clipOverlays.indices.contains(at) else { return }
    // (its size, what its crop is in: as the frame was read)
    clipOverlayWholes[still.id] = frame.upright
    selectedClipOverlay = at
    scrub(to: cut.clipOverlays[at].from)
    syncClipOverlayPlayers()
  }

  /// The clip's frame at footage second `t` exactly (the frame showing then), upright at its full size with the clip's
  /// turn (`rotate`, degrees clockwise) applied: a JPEG, and its size in pixels, the size the clip's crop is measured in.
  nonisolated static func stillFrame(_ file: URL, at t: Double, rotate: Int) async -> (jpeg: Data, upright: CGSize)? {
    await Frames.freezeStill(file, at: t, rotate: rotate)       // (an HDR clip's as the render reads it)
  }
}
