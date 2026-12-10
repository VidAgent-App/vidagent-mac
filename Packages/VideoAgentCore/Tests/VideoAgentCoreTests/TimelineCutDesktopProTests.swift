import Foundation
import Testing
@testable import VideoAgentCore

private func proBaseEdit() -> [String: Any] {
  [
    "format": ["width": 1080, "height": 1920, "fps": 30],
    "pieces": [
      ["clip": "A", "in": 0.0, "out": 4.0],
      ["clip": "B", "in": 0.0, "out": 4.0],
      ["clip": "C", "in": 0.0, "out": 4.0],
    ],
    "audio": [String: Any](),
  ]
}

@Test func copyAndPasteAttributesAcrossPiecesAndOverlaysRespectsGroupsAndPhotos() {
  var cut = TimelineCut(edit: proBaseEdit(), photos: ["P"], sourceLength: ["A": 10, "B": 10, "C": 10])
  cut.insert("P", at: 3, length: 3.0, photo: true)
  _ = cut.addClipOverlay("V", length: 3.0, photo: false, aspect: 16.0 / 9.0, at: 1.0)
  _ = cut.addClipOverlay("V", length: 2.0, photo: false, aspect: 16.0 / 9.0, at: 5.0)

  // Configure rich attributes on piece 0
  cut.pieces[0].adjust["exposure"] = 0.4
  cut.pieces[0].filter = "warm"
  cut.pieces[0].filterAmount = 0.75
  cut.pieces[0].gainDb = -6.0
  cut.pieces[0].speed = 2.0
  cut.pieces[0].opacity = 0.8
  var tx = EditDocument.PieceTransform()
  tx.zoom = 1.35
  tx.rotate = 15
  cut.pieces[0].transform = tx
  cut.pieces[0].combo = "pendulum"

  let attrs = cut.copiedAttributes(piece: 0)!
  #expect(!attrs.sourceIsPhoto)

  // Selective paste: color ONLY onto piece 1 leaves transform/audio/speed untouched
  let colorChanged = cut.pasteAttributes(attrs, toPiece: 1, groups: [.color])
  #expect(colorChanged)
  #expect(cut.pieces[1].adjust["exposure"] == 0.4)
  #expect(cut.pieces[1].filter == "warm")
  #expect(cut.pieces[1].filterAmount == 0.75)
  #expect(cut.pieces[1].gainDb == nil)
  #expect(cut.pieces[1].speed == 1.0)
  #expect(cut.pieces[1].transform == nil)

  // Full paste onto photo piece 3 applies visual attributes but never audio or speed
  let photoChanged = cut.pasteAttributes(attrs, toPiece: 3, groups: .all)
  #expect(photoChanged)
  #expect(cut.pieces[3].adjust["exposure"] == 0.4)
  #expect(cut.pieces[3].opacity == 0.8)
  #expect(cut.pieces[3].transform?.zoom == 1.35)
  #expect(cut.pieces[3].gainDb == nil)
  #expect(cut.pieces[3].speed == 1.0)

  // Copying from a photo and pasting .all onto video piece 0 must NOT wipe piece 0's audio or speed
  cut.pieces[3].filter = "cool"
  let photoAttrs = cut.copiedAttributes(piece: 3)!
  #expect(photoAttrs.sourceIsPhoto)
  let pastedFromPhoto = cut.pasteAttributes(photoAttrs, toPiece: 0, groups: .all)
  #expect(pastedFromPhoto)
  #expect(cut.pieces[0].filter == "cool")
  #expect(cut.pieces[0].gainDb == -6.0)
  #expect(cut.pieces[0].speed == 2.0)

  // Batch paste onto piece 2 + overlay 0 updates both in one call
  let batchCount = cut.pasteAttributes(attrs, pieces: [2], clipOverlays: [0], groups: [.color, .audio, .animationAndFX])
  #expect(batchCount == 2)
  #expect(cut.pieces[2].filter == "warm")
  #expect(cut.pieces[2].gainDb == -6.0)
  #expect(cut.pieces[2].combo == "pendulum")
  #expect(cut.clipOverlays[0].filter == "warm")
  #expect(cut.clipOverlays[0].gainDb == -6.0)
  #expect(cut.clipOverlays[0].combo == "pendulum")

  // Normal blend (nil) copied from overlay 1 resets screen blend on overlay 0
  cut.setClipOverlayBlend(0, .screen)
  #expect(cut.clipOverlays[0].blend == "screen")
  let normalOverlayAttrs = cut.copiedAttributes(clipOverlay: 1)!
  let blendReset = cut.pasteAttributes(normalOverlayAttrs, toClipOverlay: 0, groups: [.animationAndFX])
  #expect(blendReset)
  #expect(cut.clipOverlays[0].blend == nil)

  // Re-pasting identical attributes is a clean no-op
  let repeatPaste = cut.pasteAttributes(normalOverlayAttrs, toClipOverlay: 0, groups: [.animationAndFX])
  #expect(!repeatPaste)
}

@Test func shiftSelectionPreservesRelativeSpacingClampsAtZeroAndDeduplicatesSpeechLinks() {
  var cut = TimelineCut(edit: proBaseEdit(), sourceLength: ["A": 10, "B": 10, "C": 10])
  let t0 = cut.addTrack(clip: "M1", from: 1.0, length: 2.0)!
  let t1 = cut.addTrack(clip: "speech-1", from: 3.0, length: 1.5)!
  let x0 = cut.addText(["Hello"], size: 70, top: 300, at: 3.0, length: 1.5)!
  cut.texts[x0].speech = "speech-1"
  let xLasting = cut.addText(["Banner"], size: 70, top: 300, at: 0.0, length: 12.0)!
  cut.texts[xLasting].lasting = true
  let ov0 = cut.addClipOverlay("V", length: 2.0, photo: false, aspect: 16.0 / 9.0, at: 2.5)!

  // Shift right by +2.0s: relative gaps preserved, speech-linked track shifted ONLY ONCE, lasting text untouched
  let deltaRight = cut.shiftSelection(tracks: [t0, t1], texts: [x0, xLasting], overlays: [], clipOverlays: [ov0], by: 2.0)
  #expect(abs(deltaRight - 2.0) < 0.001)
  #expect(abs(cut.tracks[t0].from - 3.0) < 0.001)
  #expect(abs(cut.tracks[t1].from - 5.0) < 0.001)
  #expect(abs(cut.texts[x0].from - 5.0) < 0.001)
  #expect(abs(cut.clipOverlays[ov0].from - 4.5) < 0.001)
  #expect(cut.texts[xLasting].from == 0.0)

  // Locked speech track prevents moving its linked text indirectly
  let deltaWithLock = cut.shiftSelection(tracks: [t0], texts: [x0], overlays: [], clipOverlays: [], lockedTracks: [t1], by: 1.0)
  #expect(abs(deltaWithLock - 1.0) < 0.001)
  #expect(abs(cut.tracks[t0].from - 4.0) < 0.001)
  #expect(abs(cut.tracks[t1].from - 5.0) < 0.001)
  #expect(abs(cut.texts[x0].from - 5.0) < 0.001)

  // Shift left by -10.0s: clamped by earliest item (t0 at 4.0 -> 0.0), so everything shifts by exactly -4.0s
  let deltaLeft = cut.shiftSelection(tracks: [t0, t1], texts: [x0], overlays: [], clipOverlays: [ov0], by: -10.0)
  #expect(abs(deltaLeft - (-4.0)) < 0.001)
  #expect(abs(cut.tracks[t0].from - 0.0) < 0.001)
  #expect(abs(cut.tracks[t1].from - 1.0) < 0.001)
  #expect(abs(cut.texts[x0].from - 1.0) < 0.001)
  #expect(abs(cut.clipOverlays[ov0].from - 0.5) < 0.001)
}

@Test func moveSelectedPiecesReordersNonContiguousGroupAsOneBlock() {
  var cut = TimelineCut(edit: proBaseEdit(), sourceLength: ["A": 10, "B": 10, "C": 10])
  cut.insert("D", at: 3, length: 4.0, photo: false)
  // Pieces: [A, B, C, D]; move {A, C} to end (cut slot 4) -> [B, D, A, C]
  let moved = cut.moveSelectedPieces([0, 2], to: 4)
  #expect(moved)
  #expect(cut.pieces.map(\.clip) == ["B", "D", "A", "C"])

  // Move {A, C} (indices 2, 3) back to start (slot 0) -> [A, C, B, D]
  let movedBack = cut.moveSelectedPieces([2, 3], to: 0)
  #expect(movedBack)
  #expect(cut.pieces.map(\.clip) == ["A", "C", "B", "D"])
}

@Test func autoDuckTrackGeneratesSmoothEditableVolumeKeyframesAndPersistsAcrossSave() {
  let e = proBaseEdit()
  var cut = TimelineCut(edit: e, sourceLength: ["A": 10, "B": 10, "C": 10])
  let music = cut.addTrack(clip: "music-1", from: 0.0, length: 12.0, gainDb: -2.0)!
  _ = cut.addTrack(clip: "voice-1", from: 2.0, length: 2.5, gainDb: 0.0)!
  _ = cut.addTrack(clip: "voice-2", from: 7.0, length: 2.0, gainDb: 0.0)!

  let spans = cut.autoDuckTrack(music, options: .init(duckDb: -12.0, fadeSeconds: 0.3, minGapSeconds: 0.5, source: .voiceTracks))
  #expect(spans == 2)
  #expect(cut.tracks[music].keyframes.count == 8)

  // Before speech: stays at authored base gain (-2 dB)
  #expect(abs(cut.tracks[music].volumeDb(atSource: 0.5) - (-2.0)) < 0.1)
  // Middle of first voiceover (t=3.0): ducked to -14 dB
  #expect(abs(cut.tracks[music].volumeDb(atSource: 3.0) - (-14.0)) < 0.1)
  // Gap between voiceovers (t=5.5): swells back up to -2 dB
  #expect(abs(cut.tracks[music].volumeDb(atSource: 5.5) - (-2.0)) < 0.1)
  // Middle of second voiceover (t=8.0): ducked to -14 dB again
  #expect(abs(cut.tracks[music].volumeDb(atSource: 8.0) - (-14.0)) < 0.1)
  // After second voiceover (t=10.5): back to -2 dB
  #expect(abs(cut.tracks[music].volumeDb(atSource: 10.5) - (-2.0)) < 0.1)

  // Persists verbatim through edit JSON save & reload (no renderer changes needed)
  let saved = cut.apply(to: e)
  let reopened = TimelineCut(edit: saved)
  let mIdx = reopened.tracks.firstIndex { $0.clip == "music-1" }!
  #expect(abs(reopened.tracks[mIdx].volumeDb(atSource: 3.0) - (-14.0)) < 0.1)
  #expect(abs(reopened.tracks[mIdx].volumeDb(atSource: 5.5) - (-2.0)) < 0.1)

  // Captions source ducks strictly under spoken caption intervals (never swallowed by voice/extracted tracks)
  let capSpans = cut.autoDuckTrack(music, options: .init(duckDb: -10.0, fadeSeconds: 0.25, source: .captions), captionSpans: [(0.5, 1.5)])
  #expect(capSpans == 1)
  #expect(abs(cut.tracks[music].volumeDb(atSource: 1.0) - (-12.0)) < 0.1)
  // Outside the caption span (even where voice-1 sits at 3.0), Captions mode stays at base -2 dB
  #expect(abs(cut.tracks[music].volumeDb(atSource: 3.0) - (-2.0)) < 0.1)

  // Video clips source ignores keyframed-muted main clips and includes audible video overlays
  var vidCut = TimelineCut(edit: e, sourceLength: ["A": 10, "B": 10, "C": 10])
  let bg = vidCut.addTrack(clip: "music-1", from: 0.0, length: 12.0, gainDb: 0.0)!
  // Mute all 3 main pieces via keyframes on piece 0 and gainDb on pieces 1 & 2
  vidCut.pieces[0].keyframes = [EditDocument.Keyframe(t: 0.0, volume: TimelineCut.muted), EditDocument.Keyframe(t: 4.0, volume: TimelineCut.muted)]
  vidCut.pieces[1].gainDb = TimelineCut.muted
  vidCut.pieces[2].gainDb = TimelineCut.muted
  _ = vidCut.addClipOverlay("V", length: 2.0, photo: false, aspect: 16.0 / 9.0, at: 5.0)
  let vidSpans = vidCut.autoDuckTrack(bg, options: .init(duckDb: -10.0, fadeSeconds: 0.25, source: .videoClips))
  #expect(vidSpans == 1)
  #expect(abs(vidCut.tracks[bg].volumeDb(atSource: 1.0) - 0.0) < 0.1)
  #expect(abs(vidCut.tracks[bg].volumeDb(atSource: 6.0) - (-10.0)) < 0.1)

  // Clearing ducking removes volume keyframes and keeps base gain
  let cleared = cut.clearTrackDucking(music)
  #expect(cleared)
  #expect(cut.tracks[music].keyframes.isEmpty)
  #expect(cut.tracks[music].gainDb == -2.0)
}

@Test func round3SanitizeTransitionsExtractAudioSplitTrackLiftGapAndGapPasteGuard() {
  let e: [String: Any] = [
    "pieces": [
      ["clip": "A", "in": 0.0, "out": 4.0],
      ["clip": "B", "in": 0.0, "out": 4.0],
      ["clip": "C", "in": 0.0, "out": 4.0],
    ],
  ]

  // 1. Deleting pieces[0] must clear the impossible transition on the new pieces[0].
  var delCut = TimelineCut(edit: e, sourceLength: ["A": 10, "B": 10, "C": 10])
  delCut.setTransition(1, TimelineCut.CutTransition(kind: "dissolve", dur: 0.8))
  delCut.setTransition(2, TimelineCut.CutTransition(kind: "dissolve", dur: 0.6))
  #expect(delCut.pieces[1].transition != nil)
  let deleted = delCut.delete(0)
  #expect(deleted)
  #expect(delCut.pieces[0].clip == "B")
  #expect(delCut.pieces[0].transition == nil)
  #expect(delCut.pieces[0].transitionOrigin == nil)

  // 2. Moving a transitioned piece to index 0 (single move and multi-piece move) must clear pieces[0].transition.
  var moveCut = TimelineCut(edit: e, sourceLength: ["A": 10, "B": 10, "C": 10])
  moveCut.setTransition(1, TimelineCut.CutTransition(kind: "dissolve", dur: 0.8))
  let moved = moveCut.move(1, to: 0)
  #expect(moved)
  #expect(moveCut.pieces[0].clip == "B")
  #expect(moveCut.pieces[0].transition == nil)

  var multiMoveCut = TimelineCut(edit: e, sourceLength: ["A": 10, "B": 10, "C": 10])
  multiMoveCut.setTransition(1, TimelineCut.CutTransition(kind: "dissolve", dur: 0.8))
  let multiMoved = multiMoveCut.moveSelectedPieces([1], to: 0)
  #expect(multiMoved)
  #expect(multiMoveCut.pieces[0].clip == "B")
  #expect(multiMoveCut.pieces[0].transition == nil)

  // 3. extractAudio tidies empty volume-only keyframes, preserves mixed keyframes, transfers normalizeDb + channelMode.
  var exCut = TimelineCut(edit: e, sourceLength: ["A": 10, "B": 10, "C": 10])
  exCut.pieces[0].keyframes = [
    EditDocument.Keyframe(t: 1.0, volume: -6.0),
    EditDocument.Keyframe(t: 2.0, x: 42.0, volume: -3.0),
  ]
  exCut.pieces[0].normalizeDb = -14.0
  exCut.pieces[0].channelMode = .fillRightWithLeft
  let exTrackIdx = exCut.extractAudio(0, title: "A Audio")
  #expect(exTrackIdx != nil)
  #expect(exCut.pieces[0].keyframes.count == 1, "Volume-only keyframe must be stripped while mixed keyframe survives")
  #expect(exCut.pieces[0].keyframes.first?.x == 42.0)
  #expect(exCut.pieces[0].keyframes.first?.volume == nil)
  #expect(exCut.pieces[0].normalizeDb == nil)
  #expect(exCut.pieces[0].channelMode == nil)
  if let tIdx = exTrackIdx {
    #expect(exCut.tracks[tIdx].normalizeDb == -14.0)
    #expect(exCut.tracks[tIdx].channelMode == .fillRightWithLeft)
    #expect(exCut.tracks[tIdx].keyframes.count == 2)
  }

  // 4. extractClipOverlayAudio clears normalizeDb and transfers normalizeDb + channelMode.
  var ovCut = TimelineCut(edit: e, sourceLength: ["A": 10, "B": 10, "C": 10, "OV": 5])
  if let ovIdx = ovCut.addClipOverlay("OV", length: 3.0, photo: false, aspect: 16.0 / 9.0, at: 1.0) {
    ovCut.clipOverlays[ovIdx].normalizeDb = -16.0
    ovCut.clipOverlays[ovIdx].channelMode = .swap
    let ovTrackIdx = ovCut.extractClipOverlayAudio(ovIdx, title: "OV Audio")
    #expect(ovTrackIdx != nil)
    #expect(ovCut.clipOverlays[ovIdx].normalizeDb == nil)
    #expect(ovCut.clipOverlays[ovIdx].channelMode == nil)
    if let tIdx = ovTrackIdx {
      #expect(ovCut.tracks[tIdx].normalizeDb == -16.0)
      #expect(ovCut.tracks[tIdx].channelMode == .swap)
    }
  } else {
    Issue.record("Failed to add overlay")
  }

  // 5. splitTrack assigns a fresh token to the right half.
  var splitCut = TimelineCut(edit: e, sourceLength: ["A": 10, "B": 10, "C": 10])
  if let tIdx = splitCut.addTrack(clip: "A", from: 0.0, length: 6.0, gainDb: 0.0) {
    let origTokenID = splitCut.tracks[tIdx].token.id
    let didSplit = splitCut.splitTrack(tIdx, at: 3.0)
    #expect(didSplit)
    #expect(splitCut.tracks.count == 2)
    #expect(splitCut.tracks[0].token.id == origTokenID)
    #expect(splitCut.tracks[1].token.id != origTokenID)
  } else {
    Issue.record("Failed to add track")
  }

  // 6. liftRangeLeavingGap must NOT overwrite an earlier gap of similar length (even sharing the same gapClip ID!),
  // and must clear a transition on piece C when the newly lifted gap directly borders C.
  var liftCut = TimelineCut(edit: e, sourceLength: ["A": 10, "B": 10, "C": 10])
  let splitPiece = liftCut.split(at: 2.0)
  #expect(splitPiece)
  let sharedGapClip = "\(TimelineCut.gapClipPrefix)shared"
  let earlierGap = liftCut.deleteLeavingGap(1, gapClip: sharedGapClip)
  #expect(earlierGap)
  // Timeline now: A(0..2), __gap-shared(2..4, len 2.0), B(4..8), C(8..12) with transition on C!
  liftCut.setTransition(3, TimelineCut.CutTransition(kind: "dissolve", dur: 0.6))
  #expect(liftCut.pieces[3].transition != nil)
  // Lift 5.97..8.00 (len 2.03, within 0.05s of the earlier 2.0s gap AND directly bordering C at 8.0!).
  let lifted = liftCut.liftRangeLeavingGap(from: 5.97, to: 8.0, gapClip: sharedGapClip)
  #expect(lifted)
  let gapPieces = liftCut.pieces.filter(\.isGap)
  #expect(gapPieces.count == 2)
  if gapPieces.count == 2 {
    #expect(abs(gapPieces[0].length - 2.0) < 0.005, "Earlier gap length must stay 2.0s (not overwritten by new 2.03s gap)")
    #expect(abs(gapPieces[1].length - 2.03) < 0.05, "Newly inserted gap must hold the lifted ~2.03s span")
  }
  let cPiece = liftCut.pieces.first { $0.clip == "C" }
  #expect(cPiece != nil)
  #expect(cPiece?.transition == nil, "Transition on C directly bordering the newly lifted gap must be cleared")
  #expect(cPiece?.transitionOrigin == nil)

  // 7. pasteAttributes and copiedAttributes must both reject gap pieces.
  var pasteCut = TimelineCut(edit: e, sourceLength: ["A": 10, "B": 10, "C": 10])
  pasteCut.pieces[0].adjust["brightness"] = 0.25
  let madePasteGap = pasteCut.deleteLeavingGap(1, gapClip: "\(TimelineCut.gapClipPrefix)1")
  #expect(madePasteGap)
  #expect(pasteCut.copiedAttributes(piece: 1) == nil)
  if let attrs = pasteCut.copiedAttributes(piece: 0) {
    let pastedToGap = pasteCut.pasteAttributes(attrs, toPiece: 1, groups: .all)
    #expect(!pastedToGap)
    #expect(pasteCut.pieces[1].adjust.isEmpty)
  } else {
    Issue.record("Failed to copy attributes")
  }
}
