// Caption animations: every caption's In, Out and Loop, kept on the edit's captions, and the table of poses the page
// script puts on the caption items (CaptionAnimations.swift).
import Testing
import Foundation
@testable import VideoAgentCore

/// A motion doc with two captions (one at 1 s for 1.5 s, one at 3 s for 1 s) and a graphic.
private func motion() -> [String: Any] {
  func caption(_ id: String, _ start: Double, _ dur: Double, _ words: [(String, Double, Double)]) -> [String: Any] {
    ["id": id, "type": "caption", "start": start, "duration": dur, "box": ["x": 81, "y": 1200, "w": 918, "h": 130],
     "fields": ["style": "hype", "size": 90, "words": words.map { ["w": $0.0, "a": $0.1, "b": $0.2, "line": 0] }]]
  }
  return ["v": 1, "items": [
    ["id": "b1", "type": "graphic", "start": 0, "duration": 2, "fields": [:]],
    caption("cap:A:1.000", 1, 1.5, [("Hello", 0.05, 0.4), ("there", 0.5, 0.9)]),
    caption("cap:A:3.000", 3, 1, [("Bye", 0.05, 0.3)]),
  ]]
}

@Test func theTableHasEveryCaptionsMovingFrames() throws {
  #expect(CaptionAnimations.table(motion: motion(), enter: nil, exit: nil, loop: nil, fps: 30) == nil, "no animations: no table")
  #expect(CaptionAnimations.table(motion: motion(), enter: .init(kind: "wave", dur: 0.5), exit: nil, loop: .init(kind: "dance"), fps: 30) == nil,
          "letter by letter isn't drawn on captions")
  let t = try #require(CaptionAnimations.table(motion: motion(), enter: .init(kind: "fade", dur: 0.5), exit: nil, loop: nil, fps: 30))
  #expect(Set(t.keys) == ["cap:A:1.000", "cap:A:3.000"], "the captions, not the graphic")
  let e = try #require(t["cap:A:1.000"] as? [String: Any])
  #expect(e["o"] as? Int == 30 && e["s"] as? Double == 1 && e["d"] as? Double == 1.5 && e["f"] as? Double == 30)
  let p = try #require(e["p"] as? [String: [Double]])
  #expect(p.count == 15, "half a second at 30 fps moves, the rest is still: \(p.keys.sorted())")
  // the pose is the text's own (TextAnimations.frame): faded at the start, a fade and nothing else
  var b = EditDocument.TextBlock(lines: ["Hello there"], size: 90, top: 0, from: 1, to: 2.5)
  b.enter = .init(kind: "fade", dur: 0.5); b.exit = .off
  let want = try #require(TextAnimations.frame(b, at: 31.0 / 30, letters: 11))
  #expect(abs(p["1"]![0] - want.opacity) < 1e-4 && p["1"]!.dropFirst() == [0, 0, 1, 0, 0, 1, 1, 1])
  #expect(p["0"]![0] < p["10"]![0] && p["10"]![0] < 1)
  #expect(e["t"] == nil)
}

@Test func outLoopAndTypeOnInTheTable() throws {
  let t = try #require(CaptionAnimations.table(motion: motion(), enter: .init(kind: "type", dur: 0.6), exit: .init(kind: "slide-left", dur: 0.3),
                                               loop: .init(kind: "beat", speed: 1), fps: 30))
  let p = try #require((t["cap:A:3.000"] as? [String: Any])?["p"] as? [String: [Double]])
  // Type on: the share of its letters out, a letter at a time
  #expect(p["1"]![7] > 0 && p["1"]![7] < 0.5, "\(p["1"]!)")
  // Out: off to the left as it fades, at its last frame
  let last = p[String(29)]!
  #expect(last[1] < 0 && last[0] < 1)
  // Loop: it beats somewhere in the middle
  #expect(p.values.contains { $0[3] > 1.01 })
}

@Test func typingCarriesTheWordsTimes() throws {
  let t = try #require(CaptionAnimations.table(motion: motion(), enter: .init(kind: "typing"), exit: nil, loop: nil, fps: 30))
  let e = try #require(t["cap:A:1.000"] as? [String: Any])
  #expect(e["t"] as? [[Double]] == [[0.05, 0.4, 5], [0.5, 0.9, 5]])
  #expect((e["p"] as? [String: [Double]])?.isEmpty == true, "Typing has no pose of its own: the page types it")
  #expect(CaptionAnimations.script(t)?.hasPrefix("window.__VA_CAPTION_MOVES__ = {") == true)
  #expect(CaptionAnimations.script(nil) == nil)
}

/// Single Line: offered among the Ins after Typing; the page gets each caption's words and their times (to show one at a
/// time), and the caption no rise or fade of its own.
@Test func singleLineCarriesEachCaptionsWords() throws {
  #expect(CaptionAnimations.ins.prefix(2).map(\.id) == ["typing", "single-line"] && CaptionAnimations.ins[1].name == "Single Line")
  #expect(CaptionAnimations.isIn("single-line") && !CaptionAnimations.isOut("single-line") && !CaptionAnimations.isLoop("single-line"))
  let one = try #require(CaptionAnimations.singleLineTable(motion: motion(), enter: .init(kind: "single-line"), fps: 30))
  #expect(Set(one.keys) == ["cap:A:1.000", "cap:A:3.000"], "the captions, not the graphic")
  let e = try #require(one["cap:A:1.000"] as? [String: Any])
  #expect(e["w"] as? [[Double]] == [[0.05, 0.4, 5], [0.5, 0.9, 5]] && e["s"] as? Double == 1 && e["d"] as? Double == 1.5 && e["f"] as? Double == 30)
  #expect(e["x"] as? [String] == ["Hello", "there"], "the words, for the page to share out a caption's letters if it must")
  // a word with no time of its own keeps its place, at the one before's
  var m = motion()
  var items = m["items"] as! [[String: Any]]
  var f = items[1]["fields"] as! [String: Any]
  f["words"] = [["w": "No.", "a": 0.05, "b": 0.3], ["w": "I"], ["w": "said", "a": 0.6, "b": 0.9]]
  items[1]["fields"] = f; m["items"] = items
  let gap = try #require(CaptionAnimations.singleLineTable(motion: m, enter: .init(kind: "single-line"), fps: 30)?["cap:A:1.000"] as? [String: Any])
  #expect(gap["w"] as? [[Double]] == [[0.05, 0.3, 3], [0.05, 0.05, 1], [0.6, 0.9, 4]] && gap["x"] as? [String] == ["No.", "I", "said"])
  #expect(CaptionAnimations.singleLineTable(motion: motion(), enter: .init(kind: "typing"), fps: 30) == nil, "another In: none")
  #expect(CaptionAnimations.singleLineTable(motion: motion(), enter: nil, fps: 30) == nil)
  #expect(CaptionAnimations.singleLineScript(one)?.hasPrefix("window.__VA_CAPTION_ONE__ = {") == true)
  // the moves table still has the captions (so the runtime's painter leaves them to the page), with no pose of their own
  let t = try #require(CaptionAnimations.table(motion: motion(), enter: .init(kind: "single-line"), exit: nil, loop: nil, fps: 30))
  #expect((t["cap:A:1.000"] as? [String: Any]).flatMap { $0["p"] as? [String: [Double]] }?.isEmpty == true, "no rise or fade")
  // with an Out too, that Out's pose
  let out = try #require(CaptionAnimations.table(motion: motion(), enter: .init(kind: "single-line"), exit: .init(kind: "fade", dur: 0.5), loop: nil, fps: 30))
  #expect(((out["cap:A:1.000"] as? [String: Any])?["p"] as? [String: [Double]])?.isEmpty == false)
  // kept on the edit as the captions' In
  let edit: [String: Any] = ["pieces": [["clip": "A", "in": 0.0, "out": 4.0]], "captions": ["style": "hype"]]
  var cut = TimelineCut(edit: edit)
  cut.setCaptionMotion(enter: .some(.init(kind: "single-line")))
  #expect((cut.apply(to: edit)["captions"] as? [String: Any])?["enter"] as? [String: String] == ["kind": "single-line"])
}

@Test func theCaptionsAnimationsAreKeptOnTheEdit() throws {
  let e: [String: Any] = ["pieces": [["clip": "A", "in": 0.0, "out": 4.0]], "captions": ["style": "hype", "loop": ["kind": "float", "speed": 2]]]
  let opened = TimelineCut(edit: e)
  #expect(opened.captionEdits.loop == .init(kind: "float", speed: 2))
  #expect(NSDictionary(dictionary: opened.apply(to: e)).isEqual(to: e), "untouched: as it came")
  var cut = opened
  cut.setCaptionMotion(enter: .some(.init(kind: "typing")), exit: .some(.init(kind: "zoom-out", dur: 0.4)))
  var c = try #require(cut.apply(to: e)["captions"] as? [String: Any])
  #expect(c["enter"] as? [String: String] == ["kind": "typing"])
  #expect(NSDictionary(dictionary: c["exit"] as! [String: Any]).isEqual(to: ["kind": "zoom-out", "dur": 0.4]))
  #expect(NSDictionary(dictionary: c["loop"] as! [String: Any]).isEqual(to: ["kind": "float", "speed": 2]), "the Loop it had stays")
  // one that captions don't draw isn't kept; None takes one off
  cut.setCaptionMotion(enter: .some(.init(kind: "wave", dur: 0.5)), loop: .some(nil))
  c = try #require(cut.apply(to: e)["captions"] as? [String: Any])
  #expect(c["enter"] == nil && c["loop"] == nil && c["exit"] != nil)
}

@Test func theRendererReadsTheCaptionsAnimationsLeniently() throws {
  func doc(_ captions: String) throws -> EditDocument {
    try JSONDecoder().decode(EditDocument.self, from: Data(#"{"pieces": [], "captions": \#(captions)}"#.utf8))
  }
  #expect(try doc(#"{"style": "hype", "enter": {"kind": "fade", "dur": 0.5}}"#).captions?.enter == .init(kind: "fade", dur: 0.5))
  #expect(try doc(#"{"style": "hype", "enter": "fade", "loop": {"kind": "beat"}}"#).captions?.enter == nil)
  #expect(try doc(#"{"style": "hype", "enter": "fade", "loop": {"kind": "beat"}}"#).captions?.loop?.kind == "beat")
  #expect(try doc("5").captions == nil, "a captions that isn't one: the edit still opens")
}

/// The preview takes Single Line words as pictures: one a word, at its middle, with no Out or Loop; cut where the
/// caption moves under an Out (only its last frames) or a Loop (every frame that moves), so a moving word is drawn
/// moving. Each slice inside its word, in time order, its picture taken inside it.
@Test func singleLineSlicesFollowAnOutOrALoop() throws {
  let words = try #require(CaptionAnimations.singleLineTable(motion: motion(), enter: .init(kind: "single-line"), fps: 30))
  let still = CaptionAnimations.singleLineSlices(words, moves: nil)
  #expect(still.filter { $0.id.hasPrefix("cap:A:1.000#") }.count == 2, "a picture a word: \(still.map(\.id))")
  let hello = try #require(still.first { $0.id == "cap:A:1.000#0" })
  #expect(abs(hello.from - 1) < 1e-9 && abs(hello.to - 1.5) < 1e-9 && abs(hello.at - 1.25) < 1e-9)
  for (exit, loop) in [(EditDocument.TextMotion(kind: "fade"), nil), (nil, EditDocument.TextMotion(kind: "beat"))] as [(EditDocument.TextMotion?, EditDocument.TextMotion?)] {
    let moves = CaptionAnimations.table(motion: motion(), enter: .init(kind: "single-line"), exit: exit, loop: loop, fps: 30)
    let cut = CaptionAnimations.singleLineSlices(words, moves: moves)
    #expect(cut.map(\.from) == cut.map(\.from).sorted(), "in time order")
    for sl in cut { #expect(sl.to > sl.from && sl.at >= sl.from && sl.at < sl.to, "a slice and its picture inside it: \(sl)") }
    let first = cut.filter { $0.id.hasPrefix("cap:A:1.000#0") }, last = cut.filter { $0.id.hasPrefix("cap:A:1.000#1") }
    if exit != nil {
      // an Out moves only the caption's end: the first word one picture, the last word cut over its end frames
      #expect(first.count == 1 && last.count > 1, "Out: \(first.count) and \(last.count)")
    } else {
      // a Loop moves it all along: both words cut
      #expect(first.count > 1 && last.count > 1, "Loop: \(first.count) and \(last.count)")
    }
    // the slices of a word cover its time, end to end, from its own start (never a frame with no picture)
    for word in [first, last] where !word.isEmpty {
      for (x, y) in zip(word, word.dropFirst()) { #expect(abs(x.to - y.from) < 1e-9, "\(x.to) then \(y.from)") }
    }
    let hello2 = try #require(first.first), there = try #require(last.first)
    #expect(abs(hello2.from - 1) < 1e-9, "the first word's first slice from its start: \(hello2.from)")
    #expect(abs(there.from - 1.5) < 1e-9 && abs((first.last?.to ?? 0) - 1.5) < 1e-9, "the words meet with no gap")
    if loop != nil {
      // a Beat comes back to its poses: fewer pictures than slices
      #expect(Set(cut.map(\.pose)).count < cut.count, "a pose that comes back shares its picture")
    }
  }
}

/// A moving word that starts between two frames of a 24 fps project: its first slice from the word's own start, its
/// picture taken in the frame the page shows then (frame n from n / fps).
@Test func singleLineSlicesStartWithTheWord() throws {
  var m = motion()
  var items = m["items"] as! [[String: Any]]
  var f = items[1]["fields"] as! [String: Any]
  f["words"] = [["w": "Hello", "a": 0.0, "b": 0.4], ["w": "there", "a": 0.52, "b": 0.9]]
  items[1]["fields"] = f; m["items"] = items
  let words = try #require(CaptionAnimations.singleLineTable(motion: m, enter: .init(kind: "single-line"), fps: 24))
  let moves = CaptionAnimations.table(motion: m, enter: .init(kind: "single-line"), exit: nil, loop: .init(kind: "beat"), fps: 24)
  let there = CaptionAnimations.singleLineSlices(words, moves: moves).filter { $0.id.hasPrefix("cap:A:1.000#1") }
  let firstSlice = try #require(there.first)
  #expect(abs(firstSlice.from - 1.52) < 1e-9, "from the word's start (1.52 s), not the next frame (1.5417 s): \(firstSlice.from)")
  #expect(Int((firstSlice.at * 24 + 1e-9).rounded(.down)) == Int((1.52 * 24 + 1e-9).rounded(.down)), "its picture in the frame showing then")
}

/// Per-caption animation scope (Apply to all captions off): one caption can get its own In/Out/Loop or turn off a
/// global animation with `{kind: "none"}`, while other captions keep the global animation. Turning Apply to all back on
/// clears per-caption overrides on that slot.
@Test func perCaptionAnimationOverridesAndScopeToggle() throws {
  let e: [String: Any] = ["pieces": [["clip": "A", "in": 0.0, "out": 5.0]], "captions": ["style": "hype"]]
  var cut = TimelineCut(edit: e)
  cut.setCaptionMotion(enter: .some(.init(kind: "fade", dur: 0.5)))
  cut.setCaptionLineMotion(["A:1.000"], enter: .some(.init(kind: "zoom-in", dur: 0.4)))
  cut.setCaptionLineMotion(["A:2.500"], enter: .some(nil))   // turns off global fade on A:2.500 only
  #expect(cut.captionEdits.effectiveMotion(for: "A:1.000").enter == .init(kind: "zoom-in", dur: 0.4))
  #expect(cut.captionEdits.effectiveMotion(for: "A:2.500").enter == nil)
  #expect(cut.captionEdits.effectiveMotion(for: "A:4.000").enter == .init(kind: "fade", dur: 0.5))
  // round-trips through saved edit & EditDocument
  let saved = cut.apply(to: e)
  let reopened = TimelineCut(edit: saved)
  #expect(reopened.captionEdits == cut.captionEdits)
  let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: [
    "format": ["width": 1080, "height": 1920, "fps": 30], "pieces": [], "captions": saved["captions"]!,
  ]))
  let ov = try #require(doc.captions?.overrides)
  #expect(ov["A:1.000"]?.enter == .init(kind: "zoom-in", dur: 0.4))
  #expect(ov["A:2.500"]?.enter?.kind == "none")
  // CaptionAnimations.table respects per-line overrides on a 3-caption motion doc
  let m: [String: Any] = ["items": [
    ["id": "cap:A:1.000", "type": "caption", "start": 1.0, "duration": 1.0, "fields": ["words": [["w": "One", "a": 0.0, "b": 0.8]]]],
    ["id": "cap:A:2.500", "type": "caption", "start": 2.5, "duration": 1.0, "fields": ["words": [["w": "Two", "a": 0.0, "b": 0.8]]]],
    ["id": "cap:A:4.000", "type": "caption", "start": 4.0, "duration": 1.0, "fields": ["words": [["w": "Three", "a": 0.0, "b": 0.8]]]],
  ]]
  let t = try #require(CaptionAnimations.table(motion: m, enter: doc.captions?.enter, exit: nil, loop: nil, overrides: ov, fps: 30))
  let p1 = try #require((t["cap:A:1.000"] as? [String: Any])?["p"] as? [String: [Double]])
  let p3 = try #require((t["cap:A:4.000"] as? [String: Any])?["p"] as? [String: [Double]])
  #expect(t["cap:A:2.500"] == nil, "explicit none override skips animation on that line")
  #expect((p1["0"]?[3] ?? 1) < 0.7, "A:1.000 zooms in (scale < 0.7 at frame 0)")
  #expect(abs((p3["0"]?[3] ?? 0) - 1) < 1e-4 && (p3["0"]?[0] ?? 1) < 0.1, "A:4.000 keeps global fade (scale 1, opacity ~0)")
  // Setting global again clears per-caption overrides on that slot
  cut.setCaptionMotion(enter: .some(.init(kind: "rise", dur: 0.5)))
  #expect(cut.captionEdits.lineMotionOverrides.isEmpty)
  #expect(cut.captionEdits.effectiveMotion(for: "A:1.000").enter?.kind == "rise")
  #expect(cut.captionEdits.effectiveMotion(for: "A:2.500").enter?.kind == "rise")
}

@Test func captionRotationOpacityAndKeyframes() throws {
  let e: [String: Any] = ["pieces": [["clip": "A", "in": 0.0, "out": 5.0]], "captions": ["style": "hype"]]
  var cut = TimelineCut(edit: e)
  let line1 = TimelineCaption(key: "A:1.000", start: 1.0, end: 2.5, words: [.init(text: "Hello", raw: "Hello", key: "A:1.000")])
  let line2 = TimelineCaption(key: "A:3.000", start: 3.0, end: 4.0, words: [.init(text: "Bye", raw: "Bye", key: "A:3.000")])

  // Global rotation & opacity + per-line override back to 0° / 100%
  cut.setCaptionRotation(-12.5, all: true)
  cut.setCaptionOpacity(0.75, all: true)
  cut.setCaptionRotation(0, keys: [line2.key], all: false)
  cut.setCaptionOpacity(1, keys: [line2.key], all: false)
  #expect(cut.captionEdits.hasAnyMotion)
  let eff1 = cut.captionEdits.effectiveTransform(for: line1.key)
  let eff2 = cut.captionEdits.effectiveTransform(for: line2.key)
  #expect(abs(eff1.rotation - (-12.5)) < 1e-4 && abs(eff1.opacity - 0.75) < 1e-4)
  #expect(abs(eff2.rotation) < 1e-4 && abs(eff2.opacity - 1.0) < 1e-4)

  // Keyframes on line1: add at start & mid, change mid values, drag mid keyframe
  let added1 = cut.addCaptionKeyframe(line: line1, at: 1.0)
  let added2 = cut.addCaptionKeyframe(line: line1, at: 2.0)
  #expect(added1 && added2)
  #expect(cut.captionKeyframeTimes(line: line1).count == 2)
  let editResult = cut.changeCaptionKeyframe(line: line1, at: 2.0) { p in
    p.x = 60; p.y = -40; p.size = 1.4; p.rotate = 15; p.opacity = 0.5
  }
  #expect(editResult == .changed)
  // Auto-insert keyframe when changing between existing keyframes
  let midEdit = cut.changeCaptionKeyframe(line: line1, at: 1.5) { p in p.rotate = 0 }
  #expect(midEdit == .changed)
  #expect(cut.captionKeyframeTimes(line: line1).count == 3)
  // Drag middle keyframe from 1.5s to 1.6s
  let movedIdx = cut.moveCaptionKeyframe(line: line1, 1, to: 1.6)
  #expect(movedIdx == 1)
  #expect(abs(cut.captionKeyframeTimes(line: line1)[1].time - 1.6) < 0.01)

  // Round-trip through edit JSON & EditDocument
  let saved = cut.apply(to: e)
  let reopened = TimelineCut(edit: saved)
  #expect(reopened.captionEdits == cut.captionEdits)
  let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: [
    "format": ["width": 1080, "height": 1920, "fps": 30], "pieces": [], "captions": saved["captions"]!,
  ]))
  #expect(doc.captions?.rotation == -12.5 && doc.captions?.opacity == 0.75)
  #expect(doc.captions?.overrides?[line1.key]?.keyframes?.count == 3)

  // CaptionAnimations.table composes rotation, opacity, and keyframes with animations
  let tbl = try #require(CaptionAnimations.table(
    motion: motion(), enter: .init(kind: "fade", dur: 0.5), exit: nil, loop: nil,
    overrides: doc.captions?.overrides ?? [:], rotation: doc.captions?.rotation, opacity: doc.captions?.opacity, fps: 30
  ))
  let p1 = try #require((tbl["cap:A:1.000"] as? [String: Any])?["p"] as? [String: [Double]])
  // Frame 30 (t = 2.0s, after fade finishes) sits on the keyframe at t = 1.0s local: opacity 0.5, dx 60, dy -40, scale 1.4, rotate 15
  let at2s = try #require(p1["30"])
  #expect(abs(at2s[0] - 0.5) < 1e-3 && abs(at2s[1] - 60) < 1e-2 && abs(at2s[2] - (-40)) < 1e-2)
  #expect(abs(at2s[3] - 1.4) < 1e-3 && abs(at2s[4] - 15) < 1e-2)
  // Without animation, line2 (overridden back to 0° / 100%) has no entry in the table, while line1 does
  let noAnim = try #require(CaptionAnimations.table(
    motion: motion(), enter: nil, exit: nil, loop: nil,
    overrides: doc.captions?.overrides ?? [:], rotation: doc.captions?.rotation, opacity: doc.captions?.opacity, fps: 30
  ))
  #expect(noAnim["cap:A:1.000"] != nil && noAnim["cap:A:3.000"] == nil)

  // Removing all keyframes settles rotation & opacity onto the line
  let rm1 = cut.removeCaptionKeyframe(line: line1, at: 1.0)
  let rm2 = cut.removeCaptionKeyframe(line: line1, at: 1.6)
  let rm3 = cut.removeCaptionKeyframe(line: line1, at: 2.0)
  #expect(rm1 && rm2 && rm3)
  #expect(cut.captionEdits.keyframes(for: line1.key).isEmpty)
  let settled = cut.captionEdits.effectiveTransform(for: line1.key)
  #expect(abs(settled.rotation - 15) < 1e-3 && abs(settled.opacity - 0.5) < 1e-3)
}

/// Every tile is an In, an Out or a Loop the captions draw, each once, the Outs named as they play.
@Test func theCaptionListIsOneListOfEveryCaptionAnimation() throws {
  let list = CaptionAnimations.captionList
  #expect(Set(list.map(\.id)).count == list.count, "each tile once")
  #expect(Array(list.prefix(6).map(\.name)) == ["Typewriter", "Type 1", "Type 2", "Type & Erase", "Relentless Typing", "Single Line"])
  for t in list {
    switch t.slot {
    case .enter: #expect(CaptionAnimations.isIn(t.kind), "\(t.id)")
    case .exit: #expect(CaptionAnimations.isOut(t.kind), "\(t.id)")
    case .loop: #expect(CaptionAnimations.isLoop(t.kind), "\(t.id)")
    }
  }
  #expect(list.count == CaptionAnimations.ins.count + CaptionAnimations.moves.count + CaptionAnimations.loops.count, "nothing left out")
  #expect(list.first { $0.id == "exit.fade" }?.name == "Fade out" && list.first { $0.id == "exit.zoom-in" }?.name == "Zoom out")
  #expect(list.first { $0.id == "enter.fade" }?.name == "Fade" && list.first { $0.id == "loop.beat" }?.name == "Beat")
  // the tile shown as picked: the In, else the Out, else the Loop
  #expect(CaptionAnimations.captionTile(enter: nil, exit: nil, loop: nil) == nil)
  #expect(CaptionAnimations.captionTile(enter: .init(kind: "typing"), exit: .init(kind: "fade", dur: 0.4), loop: .init(kind: "beat")) == "enter.typing")
  #expect(CaptionAnimations.captionTile(enter: nil, exit: .init(kind: "fade", dur: 0.4), loop: .init(kind: "beat")) == "exit.fade")
  #expect(CaptionAnimations.captionTile(enter: .init(kind: "wave"), exit: nil, loop: .init(kind: "beat")) == "loop.beat", "one captions don't draw isn't shown")
  // the timeline's arrow: an In's length, the whole caption for typing or a Loop
  #expect(CaptionAnimations.markLength(enter: .init(kind: "fade", dur: 0.4), exit: nil, loop: nil, captionLength: 2) == 0.4)
  #expect(CaptionAnimations.markLength(enter: .init(kind: "typing-erase"), exit: nil, loop: nil, captionLength: 2) == 2)
  #expect(CaptionAnimations.markLength(enter: nil, exit: nil, loop: .init(kind: "beat"), captionLength: 1.5) == 1.5)
  #expect(CaptionAnimations.markLength(enter: nil, exit: nil, loop: nil, captionLength: 1.5) == nil)
}

/// The typing family's tiles: each is Typing's words with its own ways on the page's table; Typing's own table is as it
/// always was.
@Test func theTypingFamilyCarriesItsWays() throws {
  func entry(_ m: EditDocument.TextMotion) throws -> [String: Any] {
    let t = try #require(CaptionAnimations.table(motion: motion(), enter: m, exit: nil, loop: nil, fps: 30))
    return try #require(t["cap:A:1.000"] as? [String: Any])
  }
  let typing = try entry(.init(kind: "typing"))
  #expect(typing["tr"] == nil && typing["tm"] == nil && typing["tc"] == nil && typing["tw"] == nil && typing["te"] == nil)
  for k in ["typing-plain", "typing-words", "typing-erase", "typing-fast"] {
    let e = try entry(.init(kind: k))
    #expect(e["t"] as? [[Double]] == [[0.05, 0.4, 5], [0.5, 0.9, 5]], "\(k) types the words as they're said")
    #expect((e["p"] as? [String: [Double]])?.isEmpty == true, "\(k) has no pose of its own")
  }
  let plain = try entry(.init(kind: "typing-plain"))
  #expect(plain["tc"] as? Int == 0 && plain["tw"] == nil)
  let words = try entry(.init(kind: "typing-words"))
  #expect(words["tc"] as? Int == 0 && words["tw"] as? Int == 1)
  let fast = try entry(.init(kind: "typing-fast"))
  #expect(fast["tr"] as? Double == 0.03 && fast["tm"] as? Double == 0.06 && fast["tc"] == nil)
  // erased over the end: a letter every 0.03 s of its 11 ("Hello there"), at least a quarter second
  let erase = try entry(.init(kind: "typing-erase"))
  let span = min(0.4 * 1.5, max(0.25, 0.03 * 11))
  #expect(erase["te"] as? [Double] == [((1.5 - span) * 1e4).rounded() / 1e4, (span * 1e4).rounded() / 1e4])
  // the slider: Typing at half speed
  let slower = try entry(.init(kind: "typing", speed: 0.5))
  #expect(slower["tr"] as? Double == 0.12 && slower["tm"] as? Double == 0.24)
  // a script caption (a text) takes them as Type on
  #expect(TimelineCut.scriptCaptionMotion(.init(kind: "typing-erase"), loop: false)?.kind == "type")
}

/// Apply to all main captions with one tile (the panel takes the other slots off): every caption has it, and nothing
/// else. With it off, only the picked caption, the rest keep what every caption has.
@Test func oneAnimationAppliedToEveryCaption() throws {
  let e: [String: Any] = ["pieces": [["clip": "A", "in": 0.0, "out": 4.0]],
                          "captions": ["style": "hype", "enter": ["kind": "fade", "dur": 0.5], "exit": ["kind": "rise", "dur": 0.4], "loop": ["kind": "beat"]]]
  var cut = TimelineCut(edit: e)
  cut.setCaptionMotion(enter: .some(.init(kind: "typing-erase")), exit: .some(nil), loop: .some(nil))
  let c = try #require(cut.apply(to: e)["captions"] as? [String: Any])
  #expect(c["enter"] as? [String: String] == ["kind": "typing-erase"] && c["exit"] == nil && c["loop"] == nil)
  let edits = cut.captionEdits
  let t = try #require(CaptionAnimations.table(motion: motion(), enter: edits.enter, exit: edits.exit, loop: edits.loop, fps: 30))
  #expect(Set(t.keys) == ["cap:A:1.000", "cap:A:3.000"], "every caption")
  #expect(t.values.allSatisfy { ($0 as? [String: Any])?["te"] != nil }, "each typed and erased")
  // Apply to all off: one caption's own, the others go on with every caption's
  cut.setCaptionLineMotion(["A:1.000"], enter: .some(.init(kind: "fade", dur: 0.3)), exit: .some(nil), loop: .some(nil))
  #expect(cut.captionEdits.effectiveMotion(for: "A:1.000").enter == .init(kind: "fade", dur: 0.3))
  #expect(cut.captionEdits.effectiveMotion(for: "A:3.000").enter?.kind == "typing-erase")
}

/// An edit made before the one list, with an In, an Out and a Loop on every caption, opens with all three, keeps them
/// as it came, and still plays each (the renderer reads them; the table has the In's Typing and the Out's and Loop's poses).
@Test func anEditWithInOutAndLoopStillPlays() throws {
  let e: [String: Any] = ["pieces": [["clip": "A", "in": 0.0, "out": 4.0]],
                          "captions": ["style": "hype", "enter": ["kind": "typing"], "exit": ["kind": "fade", "dur": 0.4], "loop": ["kind": "beat", "speed": 1.5]]]
  let opened = TimelineCut(edit: e)
  #expect(opened.captionEdits.enter == .init(kind: "typing") && opened.captionEdits.exit == .init(kind: "fade", dur: 0.4)
          && opened.captionEdits.loop == .init(kind: "beat", speed: 1.5))
  #expect(NSDictionary(dictionary: opened.apply(to: e)).isEqual(to: e), "untouched: kept as it came")
  let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: e))
  #expect(doc.captions?.enter?.kind == "typing" && doc.captions?.exit?.kind == "fade" && doc.captions?.loop?.kind == "beat")
  let t = try #require(CaptionAnimations.table(motion: motion(), enter: doc.captions?.enter, exit: doc.captions?.exit, loop: doc.captions?.loop, fps: 30))
  let a = try #require(t["cap:A:1.000"] as? [String: Any])
  #expect(a["t"] != nil, "typed")
  let p = try #require(a["p"] as? [String: [Double]])
  #expect(p.values.contains { $0[3] > 1.01 }, "it beats")
  #expect(p.values.contains { $0[0] < 0.99 }, "it fades out")
  #expect(CaptionAnimations.captionTile(enter: doc.captions?.enter, exit: doc.captions?.exit, loop: doc.captions?.loop) == "enter.typing")
}
