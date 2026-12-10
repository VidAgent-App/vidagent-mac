// Overlay on a clip and Maintrack on an overlay: a clip, a photo and a frozen frame each go up onto the overlay
// lane where they were, looking the same on the frame, the main track closing up behind, and back; every field of a
// piece and of an overlay has a decision either way; and the saved video draws the lifted clip where it was.
import Testing
import Foundation
import CoreImage
@testable import VideoAgentCore

@Suite struct ClipOverlaySwitchTests {
  static let wide = CGSize(width: 1920, height: 1080)        // a video's upright pixels
  static let square = CGSize(width: 1000, height: 1000)      // a photo's

  /// A, B (a video, 3 s) and C, on a tall frame: 4 + 3 + 3 = 10 s, B from 4 to 7.
  static func edit(_ b: [String: Any] = [:]) -> [String: Any] {
    var mid: [String: Any] = ["clip": "B", "in": 2.0, "out": 5.0]
    for (k, v) in b { mid[k] = v }
    return ["format": ["width": 1080, "height": 1920, "fps": 30],
            "pieces": [["clip": "A", "in": 0.0, "out": 4.0], mid, ["clip": "C", "in": 0.0, "out": 3.0]]]
  }

  // MARK: every field has a decision

  /// Every field of a piece (EditDocument.Piece) has a decision for going up, and every field of an
  /// overlay (EditDocument.ClipOverlay) one for coming back: a field added without one fails here.
  @Test func everyFieldHasADecisionEitherWay() throws {
    let up = Set(TimelineCut.overlayFields.keys), down = Set(TimelineCut.mainTrackFields.keys)
    let piece = try JSONDecoder().decode(EditDocument.Piece.self, from: Data(#"{"clip":"A","in":0,"out":1}"#.utf8))
    let pieceModel = Set(Mirror(reflecting: piece).children.compactMap { $0.label })
    #expect(pieceModel == up, "EditDocument.Piece: \(pieceModel.subtracting(up)) undecided, \(up.subtracting(pieceModel)) gone")
    let overlay = EditDocument.ClipOverlay(clip: "A", in: 0, out: 1, from: 0, x: 0.5, y: 0.5, size: 1)
    let overlayModel = Set(Mirror(reflecting: overlay).children.compactMap { $0.label })
    #expect(overlayModel == down, "EditDocument.ClipOverlay: \(overlayModel.subtracting(down)) undecided, \(down.subtracting(overlayModel)) gone")
  }

  /// A fully loaded piece lifted: what's carried is saved on the overlay as it was on the piece (the whole grade with it,
  /// a field nobody knows yet too), what's adjusted is there, and the editor names what was left off.
  @Test func aFullyLoadedPieceGoesUpAsDecided() throws {
    var src = TimelineCutFreezeTests.fullPiece()
    src["reverse"] = nil; src["velocity"] = nil; src["curve"] = nil; src["speed"] = 2.0       // (an overlay's speed is plain: tested below)
    let e: [String: Any] = ["format": ["width": 1080, "height": 1920], "pieces": [["clip": "A", "in": 0.0, "out": 4.0], src]]
    var c = TimelineCut(edit: e, sourceLength: ["V": 9, "A": 9])
    let left = c.leftOffOverlay(1)
    #expect(left == ["Auto reframe", "Background"], "\(left)")
    let madeMade = c.movePieceToOverlay(1, upright: TimelineCutFreezeTests.upright)
    let made = try #require(madeMade)
    #expect(c.pieces.count == 1)
    let out = c.apply(to: e), list = try #require(out["clipOverlays"] as? [[String: Any]]), o = list[made]
    for (key, decision) in TimelineCut.overlayFields {
      guard case .carried = decision else { continue }
      #expect(TimelineCutFreezeTests.json([o[key] as Any]) == TimelineCutFreezeTests.json([src[key] as Any]), "\(key): \(String(describing: o[key]))")
    }
    // Adjusted: twice as fast for its 3 s; its keyframes' place and size and Opacity at its first frame
    #expect(o["speed"] as? Double == 2 && o["out"] as? Double == 6 && o["from"] as? Double == 4)
    // its Video quality as it was, but Optical flow (an overlay plays its footage's own frames)
    var quality = try #require(src["quality"] as? [String: Any]); quality["flow"] = nil
    #expect(TimelineCutFreezeTests.json([o["quality"] as Any]) == TimelineCutFreezeTests.json([quality]), "\(String(describing: o["quality"]))")
    #expect(o["opacity"] as? Double == 0.8 && o["crop"] != nil && o["x"] != nil && o["size"] != nil && (o["keyframes"] as? [Any])?.count == 2)
    // no field an overlay doesn't have
    let allowed = Set(TimelineCut.mainTrackFields.keys)
    #expect(Set(o.keys).isSubset(of: allowed), "\(Set(o.keys).subtracting(allowed))")
    // reopened, the overlay is read back the same
    let back = TimelineCut(edit: out, sourceLength: ["V": 9, "A": 9])
    #expect(back.clipOverlay(made) == c.clipOverlay(made))
  }

  // MARK: up and back

  /// A video clip goes up where it was, the main track closing up; its box is the part it showed, filling the frame;
  /// back with Maintrack it's the clip it was, at its cut.
  @Test func aClipGoesUpWhereItWasAndBack() throws {
    let e = Self.edit(["gainDb": -6.0, "grade": ["exposure": 0.3, "bloom": 0.5, "filter": "Warm"], "mask": ["kind": "circle", "w": 0.5, "h": 0.5],
                       "enter": ["kind": "fadeIn", "dur": 0.5], "opacity": 0.6])
    let before = TimelineCut(edit: e, sourceLength: ["A": 9, "B": 9, "C": 9])
    var c = before
    let jMade = c.movePieceToOverlay(1, upright: Self.wide)
    let j = try #require(jMade)
    #expect(c.pieces.map(\.clip) == ["A", "C"] && c.duration == 7)
    let o = c.clipOverlays[j]
    #expect(o.clip == "B" && o.a == 2 && o.b == 5 && o.from == 4 && o.length == 3 && !o.photo && o.speed == 1)
    // the centred crop of the frame's shape it showed, as wide as the frame, in the middle
    let centred = Framing.centred(Self.wide, aspect: 1080.0 / 1920)
    #expect(o.crop.map { abs($0.x - centred.minX) < 0.01 && abs($0.w - centred.width) < 0.01 && $0.y == 0 && $0.h == 1080 } == true, "\(String(describing: o.crop))")
    #expect(o.x == 0.5 && o.y == 0.5 && o.size == 1 && o.rotate == nil && o.flipX == nil)
    // what it had: its volume, grade (the AI's bloom too), Mask, In and Opacity
    #expect(o.gainDb == -6 && o.adjust["exposure"] == 0.3 && o.filter == "Warm" && o.gradeRest == #"{"bloom":0.5}"# && o.mask?.kind == "circle")
    #expect(o.enter?.kind == "fadeIn" && o.opacity == 0.6)
    #expect(c.clipOverlay(j)?.grade?.bloom == 0.5, "the preview and the saved video draw its whole grade")
    // back: at the cut where it was, the same clip
    let kMade = c.moveOverlayToMainTrack(j, upright: Self.wide)
    let k = try #require(kMade)
    #expect(k == 1 && c.clipOverlays.isEmpty && c.pieces.map(\.clip) == ["A", "B", "C"] && c.duration == 10)
    let p = c.pieces[1], was = before.pieces[1]
    #expect(p.a == was.a && p.b == was.b && p.speed == 1 && p.gainDb == -6 && p.crop == nil && p.transform == nil, "\(String(describing: p.crop)) \(String(describing: p.transform))")
    #expect(p.adjust == was.adjust && p.filter == was.filter && p.mask == was.mask && p.enter == was.enter && p.opacity == was.opacity)
    // saved: its grade whole again, the AI's bloom with it
    let out = c.apply(to: e), saved = (out["pieces"] as! [[String: Any]])[1]
    #expect(TimelineCutFreezeTests.json(saved["grade"]!) == TimelineCutFreezeTests.json(["exposure": 0.3, "bloom": 0.5, "filter": "Warm"]))
  }

  /// A deactivated clip (Deactivate clip) stays deactivated going up and coming back, its Channels with it; a frozen
  /// still of it is deactivated too.
  @Test func aDeactivatedClipStaysDeactivated() throws {
    let e = Self.edit(["disabled": true, "channelMode": "fillLeftWithRight"])
    var c = TimelineCut(edit: e, sourceLength: ["A": 9, "B": 9, "C": 9])
    let jMade = c.movePieceToOverlay(1, upright: Self.wide)
    let j = try #require(jMade)
    #expect(c.clipOverlays[j].disabled && c.clipOverlays[j].channelMode == .fillLeftWithRight)
    let saved = try #require(c.apply(to: e)["clipOverlays"] as? [[String: Any]])
    #expect(saved[j]["disabled"] as? Bool == true && saved[j]["channelMode"] as? String == "fillLeftWithRight")
    let kMade = c.moveOverlayToMainTrack(j, upright: Self.wide)
    let k = try #require(kMade)
    #expect(c.pieces[k].disabled && c.pieces[k].channelMode == .fillLeftWithRight)
    var f = TimelineCut(edit: e, sourceLength: ["A": 9, "B": 9, "C": 9])
    #expect(f.freeze(1, at: 5.5, still: "freeze-1", upright: Self.wide, frame: CGSize(width: 1080, height: 1920)) == 2)
    #expect(f.pieces[1].disabled && f.pieces[2].disabled && f.pieces[3].disabled && f.pieces[2].channelMode == nil)
  }

  /// What sat on the lifted clip stays where it was, with the overlay; what's after it comes up as the main track closes.
  @Test func whatSatOnItStaysAndWhatsAfterComesUp() throws {
    var e = Self.edit()
    e["texts"] = [["lines": ["on B"], "size": 60.0, "top": 100.0, "from": 5.0, "to": 6.0], ["lines": ["on C"], "size": 60.0, "top": 100.0, "from": 8.0, "to": 9.0]]
    e["clipOverlays"] = [["clip": "P", "in": 0.0, "out": 1.0, "from": 4.5, "x": 0.5, "y": 0.5, "size": 0.3]]
    var c = TimelineCut(edit: e, photos: ["P"], sourceLength: ["A": 9, "B": 9, "C": 9])
    let jMade = c.movePieceToOverlay(1, upright: Self.wide)
    let j = try #require(jMade)
    #expect(c.texts.map(\.from) == [5, 5], "\(c.texts.map(\.from))")
    let other = try #require(c.clipOverlays.firstIndex { $0.clip == "P" })
    #expect(c.clipOverlays[other].from == 4.5 && c.clipOverlays[j].from == 4)
    // the photo was there first: the lifted clip is on the row with room, behind nothing it shares, so it's in front
    #expect(c.clipOverlayRows[j] != c.clipOverlayRows[other])
  }

  /// A photo goes up where it was, as big as it showed; the last clip, and a video longer than what's after it, go up
  /// where they were, all of them, past the main track's end; the only clip, or a moment that already shows as many
  /// overlays as can, stays where it is.
  @Test func aPhotoAndTheLastClipAndWhereItCant() throws {
    let e: [String: Any] = ["format": ["width": 1080, "height": 1920, "fps": 30],
                            "pieces": [["clip": "A", "in": 0.0, "out": 4.0], ["clip": "P", "in": 0.0, "out": 3.0], ["clip": "B", "in": 2.0, "out": 5.0]]]
    var cut = TimelineCut(edit: e, photos: ["P"])
    let iMade = cut.movePieceToOverlay(1, upright: Self.square)
    let i = try #require(iMade)
    #expect(cut.pieces.map(\.clip) == ["A", "B"] && cut.duration == 7)
    let o = cut.clipOverlays[i]
    // a square photo shows whole, fitted to the frame's width
    #expect(o.photo && o.from == 4 && o.length == 3 && o.a == 0 && o.b == 3 && o.crop == nil && o.size == 1 && o.x == 0.5 && o.y == 0.5)
    // back: a photo placed by hand holds still
    let kMade = cut.moveOverlayToMainTrack(i, upright: Self.square)
    let k = try #require(kMade)
    #expect(k == 1 && cut.pieces[1].photo && cut.pieces[1].pushIn == 0 && cut.pieces[1].crop == nil && cut.pieces[1].transform == nil)
    // the last clip has nothing after it to sit over: where it was, whole, past the main track's end
    var last = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 4.0], ["clip": "P", "in": 0.0, "out": 3.0]]], photos: ["P"])
    let jMade = last.movePieceToOverlay(1, upright: Self.square)
    let j = try #require(jMade)
    #expect(last.duration == 4 && last.clipOverlays[j].from == 4 && last.clipOverlays[j].length == 3 && last.videoLength == 7)
    // a video longer than what's left: all of it
    var long = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 2.0], ["clip": "B", "in": 1.0, "out": 6.0]]], sourceLength: ["A": 9, "B": 9])
    let mMade = long.movePieceToOverlay(1, upright: Self.wide)
    let m = try #require(mMade)
    #expect(long.clipOverlays[m].from == 2 && long.clipOverlays[m].a == 1 && long.clipOverlays[m].b == 6 && long.videoLength == 7)
    // the only clip stays
    var only = TimelineCut(edit: ["pieces": [["clip": "P", "in": 0.0, "out": 3.0]]], photos: ["P"])
    let alone = only.movePieceToOverlay(0, upright: Self.square)
    #expect(alone == nil && only.pieces.count == 1)
  }

  /// A still made with Freeze at a clip's first frame goes up over the clip exactly where it was (its crop, its grade
  /// from the clip), then is placed just before the clip and trimmed.
  @Test func aFrozenFrameGoesUpOverItsClip() throws {
    let e: [String: Any] = ["format": ["width": 1080, "height": 1920, "fps": 30],
                            "pieces": [["clip": "A", "in": 0.0, "out": 4.0],
                                       ["clip": "V", "in": 1.0, "out": 7.0, "grade": ["contrast": 0.2, "duotone": ["#101020", "#f0e0c0"]]]]]
    var c = TimelineCut(edit: e, sourceLength: ["A": 9, "V": 9])
    let sMade = c.freeze(1, at: 4, still: "freeze-1", upright: Self.wide, frame: CGSize(width: 1080, height: 1920))
    let s = try #require(sMade)
    #expect(s == 1 && c.pieces[1].photo && c.duration == 13)
    let still = c.pieces[1]
    let jMade = c.movePieceToOverlay(1, upright: Self.wide)
    let j = try #require(jMade)
    #expect(c.pieces.map(\.clip) == ["A", "V"] && c.duration == 10)
    let o = c.clipOverlays[j]
    #expect(o.clip == "freeze-1" && o.photo && o.from == 4 && o.length == 3 && o.crop == still.crop && o.size == 1 && o.x == 0.5 && o.y == 0.5)
    #expect(o.adjust["contrast"] == 0.2 && o.gradeRest == ##"{"duotone":["#101020","#f0e0c0"]}"##, "the clip's grade comes with the still")
    // just before the clip, 0.6 s long
    let trimmed = c.trimClipOverlayEnd(j, to: 4.6)
    #expect(trimmed)
    let slid = c.moveClipOverlay(j, to: 3.4)
    #expect(slid)
    #expect(c.clipOverlays[j].from == 3.4 && c.clipOverlays[j].to == 4)
  }

  /// A clip goes up at its own speed, past 10x too, and along its own curve, and comes back with them; a placed, turned,
  /// mirrored clip keeps its place, size and turn.
  @Test func speedsAndPlaces() throws {
    // 4 s of footage at 20x is 0.2 s on the timeline, all of it up there too
    var fast = TimelineCut(edit: Self.edit(["in": 0.0, "out": 4.0, "speed": 20.0]), sourceLength: ["A": 9, "B": 9, "C": 9])
    let fMade = fast.movePieceToOverlay(1, upright: Self.wide)
    let f = try #require(fMade)
    #expect(fast.clipOverlays[f].speed == 20 && abs(fast.clipOverlays[f].length - 0.2) < 0.001 && abs(fast.clipOverlays[f].b - 4) < 0.001)
    // a curve: the same curve along the same footage, and back
    let curve = SpeedCurve(points: [[0, 0.5], [0.5, 2], [1, 0.5]])
    var curved = TimelineCut(edit: Self.edit(["curve": TimelineCut.encode(curve)!]), sourceLength: ["A": 9, "B": 9, "C": 9])
    let length = curved.pieces[1].length
    #expect(curved.leftOffOverlay(1) == [])
    let gMade = curved.movePieceToOverlay(1, upright: Self.wide)
    let g = try #require(gMade)
    #expect(curved.clipOverlays[g].curve == curve && curved.clipOverlays[g].speed == 1)
    #expect(abs(curved.clipOverlays[g].length - length) < 0.001 && abs(curved.clipOverlays[g].b - 5) < 0.0001)
    let hMade = curved.moveOverlayToMainTrack(g, upright: Self.wide)
    let h = try #require(hMade)
    #expect(curved.pieces[h].curve == curve && abs(curved.pieces[h].length - length) < 0.001)
    // (a velocity effect goes up with its beats and its look: ClipOverlayVelocityTests)
    // placed: zoomed out to half, moved, turned a quarter and 10° more, mirrored
    var placed = TimelineCut(edit: Self.edit(["transform": ["zoom": 0.5, "x": 108.0, "y": -192.0, "rotate": 10.0, "mirror": true, "turns": 1]]), sourceLength: ["A": 9, "B": 9, "C": 9])
    let pMade = placed.movePieceToOverlay(1, upright: Self.wide)
    let p = try #require(pMade)
    let o = placed.clipOverlays[p]
    // on its side its 1080 × 1920 picture is fitted into the frame: 1080 / 1920 of its width, then halved
    #expect(abs(o.size - 0.5 * 1080 / 1920) < 0.0001 && o.x == 0.6 && o.y == 0.4 && o.rotate == 100 && o.flipX == true, "\(o)")
    // back: the same place on the frame
    let kMade = placed.moveOverlayToMainTrack(p, upright: Self.wide)
    let k = try #require(kMade)
    let t = try #require(placed.pieces[k].transform)
    #expect(t.mirror == true && t.rotate == 100 && t.x == 108 && t.y == -192 && t.turns == nil && abs((t.zoom ?? 1) - 0.5 * 1080 / 1920) < 0.0001, "\(t)")
  }

  /// The edit's own look (its grade, which the main track draws every clip with) comes up with the clip,
  /// under its own, so it looks the same on the overlay lane; back down it's the clip's own again.
  @Test func theEditsLookComesUpWithIt() throws {
    var e = Self.edit(["grade": ["exposure": 0.3, "contrast": -0.1]])
    e["grade"] = ["contrast": 0.2, "bloom": 0.4]
    var c = TimelineCut(edit: e, sourceLength: ["A": 9, "B": 9, "C": 9])
    let made = c.movePieceToOverlay(1, upright: Self.wide)
    let j = try #require(made)
    // its own contrast wins over the edit's, as the main track draws it; the edit's bloom comes under it
    let rest = c.clipOverlays[j].gradeRest.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Double] }
    #expect(c.clipOverlays[j].adjust == ["exposure": 0.3, "contrast": -0.1] && rest == ["bloom": 0.4], "\(c.clipOverlays[j])")
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: e))
    let drawn = (doc.grade ?? EditDocument.Grade()).merged(doc.pieces[1].grade)
    #expect(c.clipOverlay(j)?.grade == drawn, "the overlay's grade is the one the main track drew")
  }

  /// The clip's own extracted sound stays with the overlay (the last clip, where it was, past the main track's end, still
  /// heard: the video is as long); and Maintrack puts the last clip back at the end, not before the clip it sat over.
  @Test func theLastClipsSoundAndItsWayBack() throws {
    var c = TimelineCut(edit: ["format": ["width": 1080, "height": 1920], "pieces": [["clip": "A", "in": 0.0, "out": 4.0], ["clip": "B", "in": 1.0, "out": 4.0]]],
                        sourceLength: ["A": 9, "B": 9])
    let t = c.extractAudio(1)
    #expect(t != nil && c.tracks.count == 1 && c.tracks[0].from == 4 && c.tracks[0].to == 7)
    let made = c.movePieceToOverlay(1, upright: Self.wide)
    let j = try #require(made)
    #expect(c.clipOverlays[j].from == 4 && c.clipOverlays[j].to == 7 && c.duration == 4 && c.videoLength == 7)
    #expect(c.tracks.count == 1 && c.tracks[0].from == 4 && c.tracks[0].to == 7 && c.tracks[0].srcIn == 1, "its sound stayed with it: \(c.tracks)")
    let down = c.moveOverlayToMainTrack(j, upright: Self.wide)
    #expect(down == 1 && c.pieces.map(\.clip) == ["A", "B"])
  }

  /// A clip put back from the overlay lane with an AI's bloom on it, then frozen: the still has the bloom too; and the
  /// note names a photo's slow zoom and a transition into the clip, which an overlay doesn't have.
  @Test func whatsLeftOffAndAFreezeAfter() throws {
    var e = Self.edit()
    e["clipOverlays"] = [["clip": "V", "in": 1.0, "out": 4.0, "from": 4.0, "x": 0.5, "y": 0.5, "size": 1.0, "grade": ["bloom": 0.6]]]
    var c = TimelineCut(edit: e, sourceLength: ["A": 9, "B": 9, "C": 9, "V": 9])
    let down = c.moveOverlayToMainTrack(0, upright: Self.wide)
    let k = try #require(down)
    let s = c.freeze(k, at: c.starts[k] + 1.5, still: "freeze-1", upright: Self.wide, frame: CGSize(width: 1080, height: 1920))
    let still = try #require(s)
    let saved = (c.apply(to: e)["pieces"] as! [[String: Any]])[still]
    #expect((saved["grade"] as? [String: Any])?["bloom"] as? Double == 0.6, "\(saved)")
    var photo = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 4.0], ["clip": "P", "in": 0.0, "out": 3.0]]], photos: ["P"])
    photo.setTransition(1, TimelineCut.CutTransition(kind: "dissolve", dur: 0.5))
    #expect(photo.leftOffOverlay(1) == ["Slow zoom", "Transition"])
  }

  /// A Freeze's still lifted onto the lane keeps where it was frozen from (an HDR save draws it from there), saved and
  /// read back; a split's halves and a duplicate keep it, a Replace drops it, and put back it's the piece's again.
  @Test func aFreezesStillKeepsItsMarkOnTheLane() throws {
    let e = Self.edit()
    var c = TimelineCut(edit: e, sourceLength: ["A": 9, "B": 9, "C": 9, "V": 9])
    let made = c.freeze(0, at: c.starts[0] + 1.5, still: "freeze-1", upright: Self.wide, frame: CGSize(width: 1080, height: 1920))
    let k = try #require(made)
    let mark = try #require(c.pieces[k].frozen)
    #expect(mark.still == "freeze-1")
    let lifted = c.movePieceToOverlay(k, upright: Self.wide)
    let j = try #require(lifted)
    #expect(c.clipOverlays[j].frozen == mark)
    let saved = c.apply(to: e)
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: saved))
    #expect(doc.clipOverlays[j].frozen == mark && doc.clipOverlays[j].frozenStill == mark, "\(String(describing: doc.clipOverlays[j].frozen))")
    let reopened = TimelineCut(edit: saved, photos: ["freeze-1"], sourceLength: ["A": 9, "B": 9, "C": 9, "V": 9])
    #expect(reopened.clipOverlays[j].frozen == mark)
    // a split's two halves, and a duplicate, are the same still
    var split = c
    let half = split.splitClipOverlay(j, at: split.clipOverlays[j].from + split.clipOverlays[j].length / 2)
    let other = try #require(half)
    #expect(split.clipOverlays.count == 2 && split.clipOverlays[j].frozen == mark && split.clipOverlays[other].frozen == mark)
    var twice = c
    let copied = twice.duplicateClipOverlay(j)
    let copy = try #require(copied)
    #expect(twice.clipOverlays[copy].frozen == mark)
    // another picture: no longer that still
    let replaced = twice.replaceClipOverlay(copy, with: "P", length: 3, photo: true, aspect: 1080.0 / 1920, was: 1080.0 / 1920)
    #expect(replaced)
    #expect(twice.clipOverlays[copy].frozen == nil)
    // and a stale mark on an overlay showing another picture isn't its (an HDR save draws its own)
    var stale = doc.clipOverlays[j]; stale.clip = "P"
    #expect(stale.frozenStill == nil)
    // back on the main track
    let back = c.moveOverlayToMainTrack(j, upright: Self.wide)
    let p = try #require(back)
    #expect(c.pieces[p].frozen == mark && c.pieces[p].clip == "freeze-1")
  }

  /// An overlay that was never on the main track goes there at the cut nearest its start, as big as it was (a video with
  /// no crop shows all of its picture), its Blend left off; what's after the cut moves along.
  @Test func anOverlayGoesToTheNearestCut() throws {
    var e = Self.edit()
    e["clipOverlays"] = [["clip": "V", "in": 1.0, "out": 3.0, "from": 6.0, "x": 0.5, "y": 0.5, "size": 0.8, "blend": "screen", "grade": ["tint": 0.2, "halation": 0.4]]]
    e["texts"] = [["lines": ["on C"], "size": 60.0, "top": 100.0, "from": 8.0, "to": 9.0]]
    var c = TimelineCut(edit: e, sourceLength: ["A": 9, "B": 9, "C": 9, "V": 9])
    #expect(c.leftOffMainTrack(0) == ["Blend"])
    let kMade = c.moveOverlayToMainTrack(0, upright: Self.wide)
    let k = try #require(kMade)
    // 6 is nearer 7 than 4
    #expect(k == 2 && c.pieces.map(\.clip) == ["A", "B", "V", "C"] && c.duration == 12)
    let p = c.pieces[k]
    #expect(p.crop == EditDocument.Rect(x: 0, y: 0, w: 1920, h: 1080), "a video with no crop shows all of its picture")
    // 0.8 of the frame's width, against the 1080 its whole picture is fitted to
    #expect(abs((p.transform?.zoom ?? 1) - 0.8) < 0.0001 && p.transform?.x == nil)
    #expect(c.texts[0].from == 10, "what's after the cut moves along")
    let saved = (c.apply(to: e)["pieces"] as! [[String: Any]])[2]
    #expect(TimelineCutFreezeTests.json(saved["grade"]!) == TimelineCutFreezeTests.json(["tint": 0.2, "halation": 0.4]))
  }
}

/// The lifted clip in the saved video: where its picture was on the main track (zoomed out, moved, mirrored), the overlay
/// draws the same, in a single frame, the whole saved video and a chunked save; round it, what's under it now shows.
@Suite(.media) struct ClipOverlaySwitchRenderTests {
  @Test func aLiftedClipDrawsWhereItWas() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("overlay-switch-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let bg = root.appendingPathComponent("bg.png"), video = root.appendingPathComponent("v.mov")
    try ClipOverlayRenderTests.writePhoto(bg, r: 0, g: 0, b: 1)
    try await KeyframeRenderTests.writeClip(video)              // red, a white square at its top left
    let media = ["bg": bg, "v": video]
    // the clip at half size, its middle at (120, 120), mirrored: x 75…165, y 40…200, its white square at the top right
    let e: [String: Any] = ["format": ["width": 180, "height": 320, "fps": 30],
                            "pieces": [["clip": "v", "in": 0.0, "out": 2.0, "transform": ["zoom": 0.5, "x": 30.0, "y": -40.0, "mirror": true]],
                                       ["clip": "bg", "in": 0.0, "out": 2.0, "pushIn": 0.0]]]
    var cut = TimelineCut(edit: e, photos: ["bg"], sourceLength: ["v": 2.2])
    let made = cut.movePieceToOverlay(0, upright: CGSize(width: 180, height: 320))
    let j = try #require(made)
    #expect(cut.clipOverlays[j].from == 0 && cut.pieces.map(\.clip) == ["bg"])
    let doc = { (d: [String: Any]) in try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: d)) }
    let main = try doc(e), lifted = try doc(cut.apply(to: e))
    let px = ShapeMaskTests.pixel, red = ClipOverlayRenderTests.red, white = ClipOverlayRenderTests.white, blue = ClipOverlayRenderTests.blue
    func black(_ p: [Int]) -> Bool { p.allSatisfy { $0 < 60 } }
    let before = try await Renderer(main, media: media).frame(at: 0.5, scale: 1), after = try await Renderer(lifted, media: media).frame(at: 0.5, scale: 1)
    for (x, y) in [(150, 60), (130, 75)] { #expect(white(px(before, x, y)) && white(px(after, x, y)), "(\(x), \(y)): \(px(before, x, y)) \(px(after, x, y))") }
    for (x, y) in [(90, 150), (100, 60), (150, 180)] { #expect(red(px(before, x, y)) && red(px(after, x, y)), "(\(x), \(y)): \(px(before, x, y)) \(px(after, x, y))") }
    // round it: the frame's colour on the main track, the photo under it once it's an overlay
    #expect(black(px(before, 20, 300)) && blue(px(after, 20, 300)) && blue(px(after, 60, 120)))
    // the saved video, whole and in chunks
    let full = root.appendingPathComponent("full.mp4"), chunked = root.appendingPathComponent("chunked.mp4")
    var o = RenderOptions(); o.audio = false
    _ = try await Renderer(lifted, media: media).render(to: full, options: o)
    _ = try await ChunkedRender.render(lifted, media: media, to: chunked, chunkDir: root.appendingPathComponent("chunks"), workers: 1)
    for (name, url) in [("full render", full), ("chunked render", chunked)] {
      let f = try await KeyframeRenderTests.frame(url, at: 0.5)
      #expect(white(px(f, 150, 60)) && red(px(f, 90, 150)) && blue(px(f, 20, 300)), "\(name): \(px(f, 150, 60)) \(px(f, 90, 150)) \(px(f, 20, 300))")
    }
  }
}
