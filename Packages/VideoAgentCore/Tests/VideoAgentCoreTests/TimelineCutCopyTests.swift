import Testing
import Foundation
@testable import VideoAgentCore

@Suite struct TimelineCutCopyTests {
  /// Clip a 0–4 (graded), b 0–3, c 0–2: 9 s; a text on b, a song from the start, a sound effect on c.
  private let edit: [String: Any] = [
    "pieces": [
      ["clip": "a", "in": 0.0, "out": 4.0, "gainDb": -6.0, "grade": ["exposure": 0.2, "tint": 0.3]],
      ["clip": "b", "in": 0.0, "out": 3.0],
      ["clip": "c", "in": 0.0, "out": 2.0],
    ],
    "texts": [["lines": ["on b"], "size": 0.08, "top": 0.4, "from": 5.0, "to": 6.0, "color": "#FF0000"]],
    "overlays": [["image": "star", "x": 0.3, "y": 0.6, "size": 0.2, "from": 1.0, "to": 3.0, "rotate": 15.0]],
    "audio": ["tracks": [["clip": "song", "from": 0.0, "to": 9.0, "gainDb": -3.0]]],
  ]

  @Test func aClipPastedOnACutGoesInThereAndWhatFollowsMovesAlong() {
    var cut = TimelineCut(edit: edit)
    let copy = cut.copied(clip: 0)!
    #expect(cut.paste(copy, at: 7) == .clip(2))                       // the cut between b and c
    #expect(cut.pieces.map(\.clip) == ["a", "b", "a", "c"])
    #expect(cut.duration == 13)
    #expect(cut.pieces[2].gainDb == -6 && cut.pieces[2].a == 0 && cut.pieces[2].b == 4)
    #expect(cut.texts[0].from == 5)                                   // b's text was before it: it stays
    #expect(cut.tracks[0].from == 0 && cut.tracks[0].to == 9)          // the song stays where it is
    let out = cut.apply(to: edit)
    let pieces = out["pieces"] as! [[String: Any]]
    // the copy looks as the original does, the grade's fields the editor doesn't set too
    #expect((pieces[2]["grade"] as? [String: Any])?["tint"] as? Double == 0.3)
    #expect(pieces[2]["gainDb"] as? Double == -6)
  }

  @Test func aClipPastedInsideAClipSplitsItThere() {
    var cut = TimelineCut(edit: edit)
    let copy = cut.copied(clip: 2)!
    #expect(cut.paste(copy, at: 2) == .clip(1))
    #expect(cut.pieces.map(\.clip) == ["a", "c", "a", "b", "c"])
    #expect(cut.pieces[0].b == 2 && cut.pieces[2].a == 2 && cut.pieces[2].b == 4)
    #expect(cut.starts[1] == 2 && cut.duration == 11)
    #expect(cut.texts[0].from == 7 && cut.texts[0].to == 8)            // on b, which moved along by the copy's 2 s
    #expect(cut.overlays[0].from == 1)                                // on a's first half: stays
  }

  @Test func nearAClipsEdgeItGoesAtThatEdgeRatherThanASliver() {
    var cut = TimelineCut(edit: edit)
    let copy = cut.copied(clip: 1)!
    #expect(cut.paste(copy, at: 4.05) == .clip(1))                    // just inside b: before b, no split
    #expect(cut.pieces.map(\.clip) == ["a", "b", "b", "c"])
    #expect(cut.pieces.allSatisfy { $0.length >= 2 })
    var end = TimelineCut(edit: edit)
    #expect(end.paste(copy, at: 9) == .clip(3))                       // at the very end: after the last clip
    #expect(end.pieces.map(\.clip) == ["a", "b", "c", "b"])
  }

  @Test func thePastedClipLeavesWhatsOnTheOriginalWithTheOriginal() {
    // a text on b's footage, and b pasted before itself: the text stays on b (which moved along), not on the copy
    var cut = TimelineCut(edit: edit)
    #expect(cut.paste(cut.copied(clip: 1)!, at: 0) == .clip(0))
    #expect(cut.pieces.map(\.clip) == ["b", "a", "b", "c"])
    #expect(cut.texts[0].from == 8)
    // and a later change finds it on the original too: a second off a, and the text goes back with b, not onto the copy
    cut.trimEnd(1, to: 3)
    #expect(cut.texts[0].from == 7)
    let again = cut.apply(to: edit)
    #expect((again["pieces"] as! [[String: Any]]).count == 4)
    #expect((again["texts"] as! [[String: Any]])[0]["from"] as? Double == 7)
  }

  @Test func whatsPutOnTheCopyStaysOnItThroughLaterChanges() {
    var cut = TimelineCut(edit: edit)
    #expect(cut.paste(cut.copied(clip: 1)!, at: 9) == .clip(3))       // b again, at 9–12
    let j = cut.addText(["on the copy"], size: 0.08, top: 0.4, at: 10, length: 1)!
    cut.split(at: 2)                                                   // a change before both
    #expect(cut.texts[j].from == 10)                                  // still on the copy, not moved onto b at 5
    #expect(cut.texts[0].from == 5)                                   // b's own text stays on b
    cut.trimEnd(0, to: 1)                                             // a second off the start: everything moves up
    #expect(cut.texts[j].from == 9 && cut.texts[0].from == 4)
  }

  @Test func aClipAddedHereAndPastedBeforeItselfKeepsItsOwnItems() {
    // a clip with no place in the saved edit (added with +): its text stays on it when its copy goes before it
    var cut = TimelineCut(edit: edit, sourceLength: ["x": 5])
    let added = cut.insert("x", at: 3, length: 5, photo: false)       // x at 9–14
    #expect(added)
    let j = cut.addText(["on x"], size: 0.08, top: 0.4, at: 10, length: 1)!
    #expect(cut.paste(cut.copied(clip: 3)!, at: 0) == .clip(0))       // its copy first: x moves to 14–19
    #expect(cut.texts[j].from == 15)
    cut.trimEnd(1, to: 3)                                             // a second off a
    #expect(cut.texts[j].from == 14)                                  // still on x, not on the copy at the start
  }

  @Test func aTextPastesAtThePlayheadWithItsLook() {
    var cut = TimelineCut(edit: edit)
    let copy = cut.copied(text: 0)!
    #expect(cut.paste(copy, at: 1.5) == .text(1))
    #expect(cut.texts.count == 2)
    #expect(cut.texts[1].from == 1.5 && cut.texts[1].to == 2.5 && cut.texts[1].lines == ["on b"] && cut.texts[1].color == "#FF0000")
    #expect(cut.paste(copy, at: 8.5) == .text(2))
    #expect(cut.texts[2].to == 9.5)
    #expect(cut.paste(copy, at: 8.95) == .text(3))
    #expect(cut.texts[3].to == 9.95 && cut.texts.count == 4)
  }

  @Test func aSpokenTextsCopyLeavesTheSpeechWithTheOriginal() {
    var e = edit
    e["texts"] = [["lines": ["hi"], "size": 0.08, "top": 0.4, "from": 1.0, "to": 2.0, "speech": "tts1", "voice": "v"]]
    var cut = TimelineCut(edit: e)
    #expect(cut.paste(cut.copied(text: 0)!, at: 5) == .text(1))
    #expect(cut.texts[0].speech == "tts1" && cut.texts[1].speech == nil && cut.texts[1].voice == nil)
  }

  @Test func aStickerPastesInTheSamePlaceOnThePicture() {
    var cut = TimelineCut(edit: edit)
    #expect(cut.paste(cut.copied(sticker: 0)!, at: 6) == .sticker(1))
    let o = cut.overlays[1]
    #expect(o.from == 6 && o.to == 8 && o.x == 0.3 && o.y == 0.6 && o.size == 0.2 && o.rotate == 15 && o.image == "star")
  }

  @Test func aSoundPastesWholeAtThePlayhead() {
    var cut = TimelineCut(edit: edit)
    #expect(cut.paste(cut.copied(track: 0)!, at: 3) == .sound(1))
    #expect(cut.tracks[1].clip == "song" && cut.tracks[1].from == 3 && cut.tracks[1].to == 12 && cut.tracks[1].gainDb == -3)
    let audio = cut.apply(to: edit)["audio"] as! [String: Any]
    #expect((audio["tracks"] as! [[String: Any]]).count == 2)
  }

  @Test func aCopyIsWhatTheItemWasWhenCopied() {
    var cut = TimelineCut(edit: edit)
    let copy = cut.copied(clip: 0)!
    cut.setVolume(0, 1)                                               // changed after ⌘C
    cut.paste(copy, at: 9)
    #expect(cut.pieces[3].gainDb == -6)
    #expect(cut.copied(clip: 9) == nil && cut.copied(text: 3) == nil)
  }

  @Test func clipOverlayCopiesWithFreshIdentityAndGapClipCannotBeCopied() {
    var cut = TimelineCut(edit: edit, sourceLength: ["a": 4, "b": 3, "c": 2, "ov": 4])
    guard let idx = cut.addClipOverlay("ov", length: 2.0, photo: false, aspect: 16.0 / 9.0, at: 0.5) else {
      Issue.record("Failed to add clip overlay")
      return
    }
    cut.clipOverlays[idx].ownEffect = EditDocument.CreatorEffect(
      kind: "glow",
      from: 0.5,
      to: 2.5,
      options: ["intensity": "0.7"],
      id: "eff-orig"
    )
    cut.clipOverlays[idx].transition = TimelineCut.CutTransition(kind: "dissolve", dur: 0.4)

    let copy = cut.copied(clipOverlay: idx)
    #expect(copy != nil)
    let pasted = copy.flatMap { cut.paste($0, at: 4.0) }
    #expect(pasted == .clipOverlay(1))
    #expect(cut.clipOverlays.count == 2)
    #expect(cut.clipOverlays[1].from == 4.0)
    #expect(cut.clipOverlays[1].tag.value != cut.clipOverlays[0].tag.value)
    #expect(cut.clipOverlays[1].token.id != cut.clipOverlays[0].token.id)
    #expect(cut.clipOverlays[1].transition == nil)
    #expect(cut.clipOverlays[1].ownEffect?.id != "eff-orig")
    #expect(cut.clipOverlays[1].ownEffect?.kind == "glow")
    #expect(cut.clipOverlays[1].id != nil)
    #expect(cut.clipOverlays[1].ownEffect?.object == cut.clipOverlays[1].id)
    #expect(cut.clipOverlays[1].ownEffect?.from == cut.clipOverlays[1].from)

    // Gap pieces must never be copyable as clips.
    var gapCut = cut
    let madeGap = gapCut.deleteLeavingGap(1, gapClip: "\(TimelineCut.gapClipPrefix)copy")
    #expect(madeGap)
    #expect(gapCut.pieces[1].isGap)
    #expect(gapCut.copied(clip: 1) == nil)
    #expect(gapCut.copiedAttributes(piece: 1) == nil)
  }
}
