// Keyframes on a text or sticker: the diamond, a change on a keyframe, between keyframes and with none, the values
// between them, every edit that carries them (a trim of the start, Lasting, split, Auto split, Duplicate, a new
// shape), dragging one and a curve on one, saved and reopened, and what the renderer draws.
import Testing
import Foundation
@testable import VideoAgentCore

@Suite struct TextKeyframeTests {
  typealias K = EditDocument.Keyframe
  /// Two clips (7 s), a text "Abc" from 1 s to 5 s (70 px, 800 px down) and a sticker from 2 s to 6 s.
  static let edit: [String: Any] = ["format": ["width": 1080, "height": 1920, "fps": 30],
                                    "pieces": [["clip": "c", "in": 1.0, "out": 5.0], ["clip": "d", "in": 0.0, "out": 3.0]],
                                    "texts": [["lines": ["Abc"], "size": 70.0, "top": 800.0, "from": 1.0, "to": 5.0]],
                                    "overlays": [["image": "star", "x": 0.5, "y": 0.5, "size": 0.3, "from": 2.0, "to": 6.0]]]
  static func cut(_ edit: [String: Any] = edit) -> TimelineCut { TimelineCut(edit: edit, photos: [], sourceLength: ["c": 10, "d": 10]) }
  static func reopened(_ c: TimelineCut) -> TimelineCut {
    let json = try! JSONSerialization.data(withJSONObject: c.apply(to: edit))
    return cut(try! JSONSerialization.jsonObject(with: json) as! [String: Any])
  }
  /// The text keyframed at 1.5 s (as it is) and 3.5 s (moved right 100 px, down 200, 140 px, turned 30°, at half).
  static func moving() -> TimelineCut {
    var c = cut()
    do { let r = c.addLayerKeyframe(.text(0), at: 1.5); #expect(r) }
    let m1 = c.placeText(0, size: 140, top: 1000, x: 100, rotate: 30, at: 3.5)
    #expect(m1 == .changed)
    let m2 = c.setTextOpacity(0, 0.5, at: 3.5)
    #expect(m2 == .changed)
    return c
  }

  /// the playhead all the way to nothing, saved as a keyframe at 0 and shown at 0 there; its own size, the Size slider's,
  /// stays 16 px and up, and so does a text with no keyframes.
  @Test func aTextScalesDownToNothingOnItsKeyframes() throws {
    var c = Self.cut()
    do { let r = c.addLayerKeyframe(.text(0), at: 2); #expect(r) }
    let pinched = c.placeText(0, size: 0, top: 800, x: 0, rotate: 0, at: 3)      // (a pinch to nothing, a second on)
    #expect(pinched == .changed)
    // (nothing: a keyframe keeps a size of at least 0.01, Keyframes.tidy, far under what's drawn at all)
    let nothing = { (size: Double?) in (size ?? 1) < Graphics.smallestDrawnText }
    #expect(c.texts[0].keyframes.first?.zoom == 70 && nothing(c.texts[0].keyframes.last?.zoom), "the keyframe reaches nothing: \(c.texts[0].keyframes)")
    #expect(nothing(c.textShown(0, at: 3)?.size) && nothing(c.textShown(0, at: 4)?.size), "shown at nothing there and after")
    #expect(abs((c.textShown(0, at: 2.5)?.size ?? 0) - 35) < 0.01, "half way down half way between")
    #expect(c.texts[0].size == 70, "its own size stays")
    let sized = c.setTextSize(0, 3, at: 2)                                       // (Size on its first keyframe: small, not nothing)
    #expect(sized == .changed && c.texts[0].keyframes[0].zoom == 3)
    let kept = Self.reopened(c).texts[0].keyframes
    #expect(kept.first?.zoom == 3 && nothing(kept.last?.zoom), "saved and reopened at nothing: \(kept)")
    // the document's drawing of it: nothing there (EditDocument.TextBlock.shown), and nothing to draw
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: c.apply(to: Self.edit)))
    #expect(nothing(doc.texts[0].shown(at: 4).size))
    let block = doc.texts[0].shown(at: 4)
    let drawn = try #require(Graphics.textBlock(block, frameW: 1080))
    #expect(drawn.image.width == 1 && drawn.image.height == 1, "drawn as nothing, not at a font's default size")
    #expect(Graphics.textBounds(block, frameW: 1080).size == .zero)
    // without keyframes, its own size: 16 px and up, as before
    var plain = Self.cut()
    plain.placeText(0, size: 2, top: 800, x: 0, rotate: 0)
    #expect(plain.texts[0].size == 16)
  }

  @Test func theDiamondAndAChangeBetweenKeyframes() throws {
    var c = Self.cut()
    #expect(c.canAddLayerKeyframe(.text(0), at: 1.5) && !c.canAddLayerKeyframe(.text(0), at: 0.5), "on the text only")
    do { let r = c.addLayerKeyframe(.text(0), at: 1.5); #expect(r) }
    #expect(c.texts[0].keyframes == [K(t: 0.5, x: 0, y: 800, zoom: 70, rotate: 0, opacity: 1, ease: .init(kind: "original"))], "seconds into it, its own values: \(c.texts[0].keyframes)")
    #expect(c.layerKeyframe(.text(0), at: 1.51) == 0 && c.layerKeyframe(.text(0), at: 1.6) == nil)
    // placed between keyframes: one added there by itself; the text's own place stays
    let m3 = c.placeText(0, size: 140, top: 1000, x: 100, rotate: 30, at: 3.5)
    #expect(m3 == .changed)
    #expect(c.texts[0].keyframes.map(\.t) == [0.5, 2.5] && c.texts[0].top == 800 && c.texts[0].size == 70)
    let k = c.texts[0].keyframes[1]
    #expect(k.x == 100 && k.y == 1000 && k.zoom == 140 && k.rotate == 30 && k.opacity == 1)
    // half way in time: the place slowing into the next keyframe (Original: sin of a quarter turn of the way), the rest half
    let mid = try #require(c.textShown(0, at: 2.5)), e = sin(Double.pi / 4)
    #expect(abs((mid.x ?? 0) - 100 * e) < 0.06 && abs(mid.top - (800 + 200 * e)) < 1e-6 && mid.size == 105 && mid.rotate == 15, "\(mid)")
    // where it is already: nothing
    let m4 = c.placeText(0, size: 140, top: 1000, x: 100, rotate: 30, at: 3.5)
    #expect(m4 == .unchanged)
    // Opacity and Size on a keyframe change it, between them add one
    let m5 = c.setTextOpacity(0, 0.5, at: 3.5)
    #expect(m5 == .changed && c.texts[0].keyframes[1].opacity == 0.5)
    let m6 = c.setTextSize(0, 90, at: 4.5)
    #expect(m6 == .changed && c.texts[0].keyframes.map(\.t) == [0.5, 2.5, 3.5] && c.texts[0].keyframes[2].zoom == 90)
    // the diamond's −: off; the last one left behind as it was there
    do { let r = c.removeLayerKeyframe(.text(0), at: 4.5) && c.removeLayerKeyframe(.text(0), at: 1.5); #expect(r) }
    do { let r = c.removeLayerKeyframe(.text(0), at: 3.5); #expect(r) }
    #expect(c.texts[0].keyframes.isEmpty && c.texts[0].size == 140 && c.texts[0].top == 1000 && c.texts[0].x == 100 && c.texts[0].opacity == 0.5)
    // with none: the whole text, as before
    let m7 = c.setTextSize(0, 80, at: 2)
    #expect(m7 == .changed && c.texts[0].size == 80 && c.texts[0].keyframes.isEmpty)
  }

  @Test func aStickersToo() throws {
    var c = Self.cut()
    do { let r = c.addLayerKeyframe(.sticker(0), at: 2); #expect(r) }
    let m8 = c.placeOverlay(0, x: 0.2, y: 0.7, size: 0.6, rotate: -20, at: 4)
    #expect(m8 == .changed)
    #expect(c.overlays[0].keyframes.map(\.t) == [0, 2] && c.overlays[0].x == 0.5)
    let mid = try #require(c.stickerShown(0, at: 3)), k = c.overlays[0].keyframes
    #expect(abs(mid.x - (k[0].x! + (k[1].x! - k[0].x!) * sin(Double.pi / 4))) < 1e-9 && abs(mid.size - 0.45) < 1e-9 && mid.rotate == -10, "\(mid)")
    let m9 = c.setOverlayOpacity(0, 0.2, at: 4)
    #expect(m9 == .changed && c.overlays[0].keyframes[1].opacity == 0.2)
    #expect(c.stickerShown(0, at: 3)?.opacity == 0.6)
  }

  @Test func editsCarryThem() throws {
    // a trim of its start: they stay where they were on it, the ones it cut off hidden
    var t = Self.moving()
    t.trimTextStart(0, to: 2)
    #expect(t.texts[0].keyframes.map(\.t) == [-0.5, 1.5] && t.layerKeyframeTimes(.text(0)).map(\.time) == [3.5])
    #expect(t.textShown(0, at: 3.5)?.size == 140)
    // Lasting: from the video's start, still where they were on the timeline
    var l = Self.moving()
    l.setTextLasting(0)
    #expect(l.layerKeyframeTimes(.text(0)).map(\.time) == [1.5, 3.5])
    // split at 2.5: each half its own, one at the cut holding what showed there
    var s = Self.moving()
    let m10 = s.splitText(0, at: 2.5)
    let right = try #require(m10)
    #expect(s.texts[0].keyframes.map(\.t) == [0.5, 1.5] && s.texts[right].keyframes.map(\.t) == [0, 1])
    #expect(s.texts[0].keyframes[1].zoom == 105 && s.texts[right].keyframes[0].zoom == 105)
    for at in [1.7, 2.2, 2.6, 3.4] {
      let whole = Self.moving().textShown(0, at: at)!, half = s.textShown(at < 2.5 ? 0 : right, at: at)!
      #expect(abs(whole.size - half.size) < 0.01 && abs(whole.top - half.top) < 0.01, "split, \(at)")
    }
    // Duplicate copies them: the copy starts where the text starts, whole (the text runs 1-5 s of a 7 s video; put
    // after it, the copy was cut to 2 s and lost its second keyframe), on the row under it, and moves as it does all
    // along
    var d = Self.moving()
    let m11 = d.duplicateText(0)
    let copy = try #require(m11)
    #expect(d.texts[copy].from == d.texts[0].from && d.texts[copy].to == d.texts[0].to, "at the same moment, whole: \(d.texts[copy].from)-\(d.texts[copy].to)")
    #expect(d.texts[copy].keyframes == d.texts[0].keyframes && d.texts[copy].keyframes.count == 2)
    #expect(d.textRows[copy] == d.textRows[0] + 1, "on the row under it: \(d.textRows)")
    for at in [1.2, 2.5, 3.5, 4.8] {
      let a = try #require(d.textShown(0, at: at)), b = try #require(d.textShown(copy, at: at))
      #expect(abs(a.size - b.size) < 0.01 && abs(a.top - b.top) < 0.01 && abs((a.x ?? 0) - (b.x ?? 0)) < 0.01, "the copy moves as it does, \(at)")
    }
    // Auto split: each line its own part
    var a = Self.cut(Self.edit.merging(["texts": [["lines": ["One", "Two"], "size": 70.0, "top": 800.0, "from": 1.0, "to": 5.0]]]) { $1 })
    _ = a.addLayerKeyframe(.text(0), at: 1); _ = a.placeText(0, size: 140, top: 800, x: 0, rotate: 0, at: 5)
    let m12 = a.autoSplitText(0)
    let lines = try #require(m12)
    #expect(lines.last == 1 && a.texts[1].keyframes.first?.t == 0 && a.texts[1].keyframes.last?.zoom == 140)
    #expect(abs((a.textShown(1, at: a.texts[1].from)?.size ?? 0) - 105) < 0.5, "the second line starts where the whole was there")
    // a new shape: sized and placed as the text itself
    var w = Self.moving()
    let changed = w.setShape(TimelineCut.Shape(width: 1080, height: 1080), rule: .whole)
    #expect(changed)
    #expect(w.texts[0].keyframes[1].zoom == 140 && w.texts[0].keyframes[1].x == 100, "by the width, the same width")
    #expect(w.texts[0].keyframes[1].y! < 1000, "higher in a shorter frame")
  }

  @Test func applyDuplicateAndANewShapeKeepTheKeyframes() throws {
    // the ⤢ page's Apply: the first line keeps the motion on its own time, the others don't replay it
    let c = Self.moving()
    let lines = c.scriptTexts(c.texts[0], script: "One\nTwo")
    #expect(lines.count == 2 && !lines[0].keyframes.isEmpty && lines[1].keyframes.isEmpty)
    // Duplicate puts a keyframed sticker's copy beside it all along
    var d = Self.cut()
    _ = d.addLayerKeyframe(.sticker(0), at: 2); _ = d.placeOverlay(0, x: 0.2, y: 0.5, size: 0.3, rotate: 0, at: 4)
    let dup = d.duplicateOverlay(0)
    let copy = try #require(dup)
    #expect(abs((d.stickerShown(copy, at: 3)?.x ?? 0) - (d.stickerShown(0, at: 3)?.x ?? 0) - 0.04) < 1e-9)
    // a new shape keeps a text keyframe's size within a text's range
    var w = Self.cut()
    _ = w.addLayerKeyframe(.text(0), at: 1.5); _ = w.setTextSize(0, 20, at: 3.5)
    _ = w.setShape(TimelineCut.Shape(width: 1920, height: 1080), rule: .whole)
    _ = w.setShape(TimelineCut.Shape(width: 1080, height: 1920), rule: .whole)
    #expect(w.texts[0].keyframes.allSatisfy { ($0.zoom ?? 16) >= 16 && ($0.zoom ?? 300) <= 300 }, "\(w.texts[0].keyframes.map(\.zoom))")
  }

  @Test func draggedAndCurved() throws {
    var c = Self.moving()
    c.moveKeyframe(.text(0), 1, to: 3)
    #expect(c.texts[0].keyframes.map(\.t) == [0.5, 2])
    #expect(c.keyframeStretch(.text(0), at: 2) == 0)
    do { let r = c.setKeyframeCurve(.text(0), EditDocument.KeyframeEase(kind: "easeIn"), at: 2); #expect(r) }
    #expect((c.textShown(0, at: 2.25)?.size ?? 0) < 105, "Ease In: less than half way at half time")
    var s = Self.cut()
    _ = s.addLayerKeyframe(.sticker(0), at: 2); _ = s.placeOverlay(0, x: 0.2, y: 0.5, size: 0.3, rotate: 0, at: 4)
    s.moveKeyframe(.sticker(0), 1, to: 5)
    #expect(s.overlays[0].keyframes.map(\.t) == [0, 3])
  }

  @Test func savedReopenedAndDrawn() throws {
    let c = Self.moving()
    let back = Self.reopened(c)
    #expect(back.texts[0].keyframes == c.texts[0].keyframes)
    // the saved edit's text, drawn at a moment: its keyframes' values there
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: c.apply(to: Self.edit)))
    let b = doc.texts[0].shown(at: 2.5)
    let e = sin(Double.pi / 4)
    #expect(b.size == 105 && abs(b.top - (800 + 200 * e)) < 1e-6 && abs((b.x ?? 0) - 100 * e) < 1e-6 && b.rotate == 15 && abs((b.opacity ?? 1) - 0.75) < 1e-9 && b.keyframes == nil)
    #expect(doc.texts[0].shown(at: 0.2).size == 70 && doc.texts[0].shown(at: 9).size == 140, "held outside")
    var s = Self.cut()
    _ = s.addLayerKeyframe(.sticker(0), at: 2); _ = s.placeOverlay(0, x: 0.2, y: 0.5, size: 0.6, rotate: 0, at: 4)
    let sd = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: s.apply(to: Self.edit)))
    #expect(abs(sd.overlays[0].shown(at: 3).size - 0.45) < 1e-9 && Self.reopened(s).overlays[0].keyframes == s.overlays[0].keyframes)
  }
}
