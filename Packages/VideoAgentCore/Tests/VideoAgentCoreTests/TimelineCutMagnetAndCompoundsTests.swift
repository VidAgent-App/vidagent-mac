import Foundation
import Testing
@testable import VideoAgentCore

@Test func mainTrackMagnetOffDeleteTrimSlideAndCloseGaps() {
  var cut = TimelineCut.firstCut([
    (clip: "c1", length: 4.0, photo: false),
    (clip: "c2", length: 3.0, photo: false),
    (clip: "c3", length: 5.0, photo: false),
  ], photoLength: 3.0)
  let gapID = "__gap-black"
  _ = cut.addText(["Pinned"], size: 60, top: 200, at: 7.5, length: 2.0)

  // 1. Delete interior clip with Magnet OFF leaves a silent black gap so c3 and upper text stay pinned at 7.0s / 7.5s
  let delOk = cut.deleteLeavingGap(1, gapClip: gapID)
  #expect(delOk)
  #expect(cut.pieces.count == 3)
  #expect(cut.pieces[1].isGap)
  #expect(abs(cut.pieces[1].length - 3.0) < 0.01)
  #expect(cut.pieces[1].gainDb == TimelineCut.muted)
  #expect(cut.pieces[1].pushIn == 0)
  #expect(abs(cut.starts[2] - 7.0) < 0.01)
  #expect(abs(cut.texts[0].from - 7.5) < 0.01)
  #expect(cut.hasGaps)

  // Gap pieces cannot be split or duplicated
  let splitGap = cut.split(at: 5.5)
  #expect(!splitGap)
  let dupGap = cut.duplicate(1)
  #expect(!dupGap)

  // Gap pieces are ignored by Auto-Ducking videoClips speech intervals
  let videoSpeech = cut.speechIntervals(for: .videoClips, excludingTrack: -1)
  #expect(!videoSpeech.contains(where: { $0.from < 6.5 && $0.to > 4.5 }))

  // 2. Trim c3 leading shorter (by +2.0s) expands the preceding gap from 3.0s -> 5.0s and keeps c3 end pinned at 12.0s
  let trimmedIdx = cut.trimLeavingGap(2, leading: true, by: 2.0, gapClip: gapID)
  #expect(trimmedIdx == 2)
  #expect(cut.pieces[1].isGap && cut.pieces[1].a == 0)
  #expect(abs(cut.pieces[1].length - 5.0) < 0.01)
  #expect(abs(cut.starts[2] - 9.0) < 0.01)
  #expect(abs(cut.duration - 12.0) < 0.01)

  // 3. Trim c3 leading longer (by -1.5s) consumes gap space back down to 3.5s (c3.a moves 2.0 -> 0.5)
  let extendedIdx = cut.trimLeavingGap(2, leading: true, by: -1.5, gapClip: gapID)
  #expect(extendedIdx == 2)
  #expect(cut.pieces[1].a == 0)
  #expect(abs(cut.pieces[1].length - 3.5) < 0.01)
  #expect(abs(cut.starts[2] - 7.5) < 0.01)

  // 3b. Extending further by -2.0s clamps cleanly at source a = 0.0 (only 0.5s headroom), shrinking gap 3.5s -> 3.0s
  let clampedIdx = cut.trimLeavingGap(2, leading: true, by: -2.0, gapClip: gapID)
  #expect(clampedIdx == 2)
  #expect(cut.pieces[1].a == 0)
  #expect(abs(cut.pieces[1].length - 3.0) < 0.01)
  #expect(abs(cut.starts[2] - 7.0) < 0.01)

  // 4. Trim c1 trailing shorter (by -1.0s) merges into adjacent gap (3.0s -> 4.0s) keeping c3 pinned at 7.0s
  let c1Trim = cut.trimLeavingGap(0, leading: false, by: -1.0, gapClip: gapID)
  #expect(c1Trim == 0)
  #expect(abs(cut.pieces[0].length - 3.0) < 0.01)
  #expect(abs(cut.pieces[1].length - 4.0) < 0.01)
  #expect(abs(cut.starts[2] - 7.0) < 0.01)

  // 5. Slide c1 right by +1.5s into gap space keeps c3 & its text pinned at 7.0s/7.5s and creates 1.5s leading + 2.5s middle gap
  let slidIdx = cut.slidePiece(0, to: 1.5, gapClip: gapID)
  #expect(slidIdx == 1)
  #expect(cut.pieces[0].isGap && abs(cut.pieces[0].length - 1.5) < 0.01)
  #expect(abs(cut.starts[1] - 1.5) < 0.01)
  #expect(cut.pieces[2].isGap && abs(cut.pieces[2].length - 2.5) < 0.01)
  #expect(abs(cut.starts[3] - 7.0) < 0.01)
  #expect(abs(cut.texts[0].from - 7.5) < 0.01)

  // 6. Close a single gap (index 0) ripples c1 back to 0.0s AND shifts downstream linked text left by 1.5s (7.5 -> 6.0) without teleporting
  let closeOne = cut.closeGap(0)
  #expect(closeOne)
  #expect(abs(cut.starts[0] - 0.0) < 0.01)
  #expect(cut.pieces[1].isGap && abs(cut.pieces[1].length - 2.5) < 0.01)
  #expect(abs(cut.texts[0].from - 6.0) < 0.01)

  // 7. Close All Gaps collapses every remaining gap in one atomic call and shifts linked text left by 2.5s (6.0 -> 3.5)
  let closedCount = cut.closeAllGaps()
  #expect(closedCount == 1)
  #expect(!cut.hasGaps)
  #expect(cut.pieces.count == 2)
  #expect(abs(cut.starts[1] - 3.0) < 0.01)
  #expect(abs(cut.texts[0].from - 3.5) < 0.01)
}

@Test func compoundClipTokenIdentitySurvivesEditsRipplesAndRebind() {
  var cut = TimelineCut.firstCut([
    (clip: "v1", length: 6.0, photo: false),
    (clip: "v2", length: 6.0, photo: false),
  ], photoLength: 3.0)
  _ = cut.addClipOverlay("ov1", length: 2.0, photo: false, at: 1.0)
  _ = cut.addText(["Same"], size: 64, top: 200, at: 1.5, length: 2.0)
  _ = cut.addText(["Same"], size: 64, top: 200, at: 1.5, length: 2.0) // identical fingerprint duplicate!
  _ = cut.addTrack(clip: "sfx", from: 1.0, length: 2.5)
  _ = cut.addOverlay(image: "st1.png", at: 2.0, length: 1.5)

  // 1. Compound the SECOND identical text (index 1) + overlay + track + sticker: live token captures exact index 1, never index 0
  guard var compound = cut.createCompound(
    name: "Compound Clip 1",
    clipOverlays: [0],
    texts: [1],
    tracks: [0],
    stickers: [0]
  ) else {
    Issue.record("Expected compound creation to succeed")
    return
  }

  let m0 = cut.resolveCompound(compound)
  #expect(m0.layerCount == 4)
  #expect(m0.texts == [1])
  #expect(abs(m0.from - 1.0) < 0.01)
  #expect(abs(m0.to - 3.5) < 0.01)

  // 2. Editing text & moving an item inside the compound keeps live membership 100% intact (no self-lockout!)
  cut.moveText(1, to: 2.2)
  let mEdited = cut.resolveCompound(compound)
  #expect(mEdited.layerCount == 4 && mEdited.texts == [1])

  // 3. Upstream magnetic trim on v1 ripples downstream pieces & linked layers, yet compound stays 100% intact via live tokens!
  cut.trimEnd(0, to: 4.0)
  let mRippled = cut.resolveCompound(compound)
  #expect(mRippled.layerCount == 4)

  // 4. Shift compound right by +2.0s: all 4 layers move rigidly
  let beforeFrom = mRippled.from
  let shifted = cut.shiftCompound(&compound, by: 2.0)
  #expect(abs(shifted - 2.0) < 0.01)
  let m1 = cut.resolveCompound(compound)
  #expect(m1.layerCount == 4)
  #expect(abs(m1.from - (beforeFrom + 2.0)) < 0.02)

  // 5. Duplicate compound creates an independent 4-layer copy with distinct tokens
  guard let copy = cut.duplicateCompound(compound) else {
    Issue.record("Expected compound duplication to succeed")
    return
  }
  let mCopy = cut.resolveCompound(copy)
  #expect(mCopy.layerCount == 4)
  #expect(mCopy.texts.isDisjoint(with: m1.texts))

  // 6. Session persistence round-trip via rebindCompoundsAfterLoad binds both compounds 1-to-1 with zero overlap
  let refreshed = [cut.refreshCompound(compound), cut.refreshCompound(copy)]
  let encoded = try! JSONEncoder().encode(refreshed)
  let decoded = try! JSONDecoder().decode([TimelineCut.CompoundClip].self, from: encoded)
  #expect(!decoded[0].hasLiveTokens)
  let rebound = cut.rebindCompoundsAfterLoad(decoded)
  #expect(rebound.count == 2)
  #expect(rebound[0].hasLiveTokens && rebound[1].hasLiveTokens)
  let r0 = cut.resolveCompound(rebound[0]), r1 = cut.resolveCompound(rebound[1])
  #expect(r0.layerCount == 4 && r1.layerCount == 4)
  #expect(r0.texts.isDisjoint(with: r1.texts))

  // 7. Delete duplicated compound removes only its 4 copied layers, keeping original intact
  let delCopy = cut.deleteCompound(copy)
  #expect(delCopy)
  #expect(cut.resolveCompound(compound).layerCount == 4)

  // 8. Compound containing a main-track piece slides rigidly into gap space when Magnet OFF
  _ = cut.deleteLeavingGap(1, gapClip: "__gap-black")
  let insOk = cut.insert("v3", at: 1, length: 2.0, photo: false)
  #expect(insOk)
  let slid = cut.slidePiece(1, to: 6.0, gapClip: "__gap-black")
  #expect(slid == 2) // pieces: [v1 0..4, gap 4..6, v3 6..8]
  guard var mainCompound = cut.createCompound(name: "Main Compound", pieces: [2], texts: [0]) else {
    Issue.record("Expected main compound creation")
    return
  }
  let origText0 = cut.texts[0].from
  let mainShift = cut.shiftCompound(&mainCompound, by: -1.0, gapClip: "__gap-black")
  #expect(abs(mainShift - (-1.0)) < 0.01)
  let mMain = cut.resolveCompound(mainCompound)
  #expect(mMain.pieces.count == 1 && mMain.texts.count == 1)
  #expect(abs(cut.starts[mMain.pieces.first!] - 5.0) < 0.02)
  #expect(abs(cut.texts[0].from - (origText0 - 1.0)) < 0.02)

  // 9. Duplicating a compound with 2 tracks + an upper text starting at origLastEnd preserves original & avoids double-shift
  var dupCut = TimelineCut.firstCut([
    (clip: "a", length: 3.0, photo: false),
    (clip: "b", length: 3.0, photo: false),
  ], photoLength: 3.0)
  _ = dupCut.addTrack(clip: "bgm1", from: 0.2, length: 1.0)
  _ = dupCut.addTrack(clip: "bgm2", from: 1.0, length: 1.0)
  _ = dupCut.addText(["Tail"], size: 60, top: 200, at: 3.0, length: 1.0) // starts right at origLastEnd (3.0)
  guard let multi = dupCut.createCompound(name: "Multi", pieces: [0], texts: [0], tracks: [0, 1]) else {
    Issue.record("Expected multi-track compound")
    return
  }
  guard let multiCopy = dupCut.duplicateCompound(multi, gapClip: "__gap-black") else {
    Issue.record("Expected multi-track compound duplication")
    return
  }
  let origRes = dupCut.resolveCompound(multi)
  let copyRes = dupCut.resolveCompound(multiCopy)
  #expect(origRes.tracks.count == 2 && copyRes.tracks.count == 2)
  #expect(origRes.tracks.isDisjoint(with: copyRes.tracks))
  // Original tail text stays at 3.0 (not shifted by soundsFollow), copy sits cleanly at 6.0 (not 9.0!)
  #expect(abs(dupCut.texts[origRes.texts.first!].from - 3.0) < 0.02)
  #expect(abs(dupCut.texts[copyRes.texts.first!].from - 6.0) < 0.02)

  // 10. Deleting the sole remaining real clip after a leading gap clears the timeline cleanly
  var soleCut = TimelineCut.firstCut([
    (clip: "a", length: 3.0, photo: false),
    (clip: "b", length: 3.0, photo: false),
  ], photoLength: 3.0)
  let soleDel0 = soleCut.deleteLeavingGap(0, gapClip: "__gap-black")
  #expect(soleDel0)
  #expect(soleCut.pieces.count == 2 && soleCut.pieces[0].isGap)
  let soleDel1 = soleCut.deleteLeavingGap(1, gapClip: "__gap-black")
  #expect(soleDel1)
  #expect(soleCut.pieces.isEmpty)
}
