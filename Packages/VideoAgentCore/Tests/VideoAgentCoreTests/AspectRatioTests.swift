// Each clip goes on showing what it showed, whole in the new frame with bars; a pinched clip keeps its size against
// fitting whole; texts, stickers, overlays and captions keep their share of the frame's width and their middle's place;
// after a shape and back a clip of the edit's shape, a crop, a text and a sticker are what they were; and a frame, the
// saved video and the chunked saved video all come out in the new shape with the clip whole.
import Testing
import Foundation
import AVFoundation
import CoreGraphics
@testable import VideoAgentCore

@Suite struct AspectRatioTests {
  static let tall = CGSize(width: 1080, height: 1920), wide = CGSize(width: 1920, height: 1080)
  static let frames = ["a": tall, "b": wide, "p": CGSize(width: 4000, height: 3000)]
  static func edit(_ extra: String = "") -> [String: Any] {
    try! JSONSerialization.jsonObject(with: Data("""
    {"format": {"width": 1080, "height": 1920, "fps": 30},
     "pieces": [{"clip": "a", "in": 0, "out": 4}, {"clip": "b", "in": 1, "out": 3, "crop": {"x": 656, "y": 0, "w": 608, "h": 1080}},
                {"clip": "p", "in": 0, "out": 2}, {"clip": "b", "in": 3, "out": 5}]\(extra)}
    """.utf8)) as! [String: Any]
  }
  static func cut(_ e: [String: Any] = edit()) -> TimelineCut { TimelineCut(edit: e, photos: ["p"], sourceLength: ["a": 10, "b": 10]) }
  static func shape(_ name: String) -> TimelineCut.Shape { let s = AutoReframe.shape(named: name)!; return .init(width: s.width, height: s.height) }

  static func picture(_ p: TimelineCut.Piece, clip: CGSize) -> CGRect { p.crop?.cg ?? CGRect(origin: .zero, size: clip) }
  /// How many times bigger than fitting whole in the frame a piece's picture is drawn: the scale the renderer draws its
  /// box at (Framing: a piece with no crop is the centred box of the frame's shape, filling it), by its Transform, against
  /// the scale at which its picture fits whole.
  static func timesWhole(_ p: TimelineCut.Piece, clip: CGSize, in s: TimelineCut.Shape) -> Double {
    let out = CGSize(width: s.width, height: s.height)
    let drawn = p.crop?.cg ?? (p.photo ? CGRect(origin: .zero, size: clip) : Framing.centred(clip, aspect: s.aspect))
    let pic = picture(p, clip: clip)
    return Framing.shown(drawn, out).width / drawn.width * (p.transform?.zoom ?? 1) / min(out.width / pic.width, out.height / pic.height)
  }

  // MARK: the clips

  /// 9:16 to 1:1: the clip nobody touched (the edit's own shape, no crop) is whole in the square with bars beside it,
  /// never cropped to fill; one the AI cropped to fill keeps that crop and sits whole too; a photo is whole as ever; a
  /// wide clip nobody cropped shows all of itself, with bars above and below. Back to 9:16 the clip of the edit's shape,
  /// the cropped one, the photo, the text and the sticker are exactly what they were; the wide clip stays whole.
  @Test func everyClipIsWholeWithBars() throws {
    let before = Self.cut(Self.edit(Self.layers))
    var c = before
    let changed = c.setShape(Self.shape("1:1"), frames: Self.frames, rule: .whole)
    #expect(changed && c.shape == Self.shape("1:1"))
    #expect(c.pieces[0].crop == EditDocument.Rect(x: 0, y: 0, w: 1080, h: 1920), "the untouched clip isn't whole: \(String(describing: c.pieces[0].crop))")
    let square = CGSize(width: 1080, height: 1080)
    let shown = Framing.shown(c.pieces[0].crop!.cg, square)
    #expect(abs(shown.width - 607.5) < 0.01 && shown.height == 1080 && abs(shown.midX - 540) < 0.01, "bars left and right: \(shown)")
    #expect(c.pieces[1].crop == before.pieces[1].crop, "a crop set before changed")
    #expect(!Framing.fills(c.pieces[1].crop!.cg, square), "the cropped clip was made to fill")
    #expect(c.pieces[2].crop == nil, "the photo got a crop")
    #expect(c.pieces[3].crop == EditDocument.Rect(x: 0, y: 0, w: 1920, h: 1080), "the wide clip nobody cropped isn't whole: \(String(describing: c.pieces[3].crop))")
    let wide = Framing.shown(c.pieces[3].crop!.cg, square)
    #expect(wide.width == 1080 && abs(wide.height - 607.5) < 0.01 && abs(wide.midY - 540) < 0.01, "bars above and below: \(wide)")
    #expect(c.texts != before.texts, "the fixture's text didn't move with the shape: nothing to compare coming back")
    // 16:9: the wide clip fills it with all of itself, and needs no crop
    var w = c
    w.setShape(Self.shape("16:9"), frames: Self.frames, rule: .whole)
    #expect(w.pieces[3].crop == nil && w.pieces[0].crop == EditDocument.Rect(x: 0, y: 0, w: 1080, h: 1920))
    // and back to 9:16
    c.setShape(Self.shape("9:16"), frames: Self.frames, rule: .whole)
    #expect(Array(c.pieces[0...2]) == Array(before.pieces[0...2]), "a clip of the edit's shape, a cropped one or the photo came back different")
    #expect(c.pieces[3].crop == EditDocument.Rect(x: 0, y: 0, w: 1920, h: 1080), "the wide clip was cropped to fill again")
    #expect(c.texts == before.texts && c.overlays == before.overlays && c.clipOverlays == before.clipOverlays)
    let line = c.captionEdits.overrides["a:1.000"]!.box!, was = before.captionEdits.overrides["a:1.000"]!.box!
    #expect(abs(line.x - was.x) < 1e-6 && abs(line.y - was.y) < 1e-6 && abs(line.w - was.w) < 1e-6 && c.captionEdits.size == before.captionEdits.size)
  }

  /// A clip pinched bigger keeps how many times bigger than fitting whole it is, through all ten shapes and back (1.79
  /// and 3.18): the clip of the edit's shape, the cropped one, the wide one nobody cropped and the
  /// photo. One nobody pinched is at exactly fitting whole, never filling a frame of another shape.
  @Test func aPinchedClipKeepsItsSizeAgainstFittingWhole() {
    for zoom in [1.0, 1.79, 3.18] {
      var c = Self.cut()
      if zoom != 1 { for i in 0..<4 { c.setTransform(i) { $0.zoom = zoom } } }
      for s in AutoReframe.shapes.map(\.name).reversed() + ["9:16"] {
        c.setShape(Self.shape(s), frames: Self.frames, rule: .whole)
        for (i, clip) in [(0, Self.tall), (1, Self.wide), (2, Self.frames["p"]!), (3, Self.wide)] {
          #expect(abs(Self.timesWhole(c.pieces[i], clip: clip, in: c.shape) - zoom) < 0.011, "piece \(i) in \(s): \(Self.timesWhole(c.pieces[i], clip: clip, in: c.shape)) for \(zoom)")
        }
        // whole: all of an uncropped clip's picture, none of it outside the frame at 1x
        for (i, clip) in [(0, Self.tall), (3, Self.wide)] where zoom == 1 {
          let out = CGSize(width: c.shape.width, height: c.shape.height)
          let drawn = c.pieces[i].crop?.cg ?? Framing.centred(clip, aspect: c.shape.aspect)
          #expect(abs(drawn.width - clip.width) < clip.width * 0.011 && abs(drawn.height - clip.height) < clip.height * 0.011, "\(s): piece \(i) shows \(drawn) of \(clip)")
          // fitted: it reaches the frame one way, and no further the other
          let k = min(out.width / clip.width, out.height / clip.height), on = Framing.shown(drawn, out)
          #expect(abs(on.width - clip.width * k) < out.width * 0.011 && abs(on.height - clip.height * k) < out.height * 0.011, "\(s): piece \(i) is drawn \(on.size)")
        }
      }
    }
    // the check itself: with no crop written, a tall clip in a square fills it, 1.78 times fitting whole
    let filled = TimelineCut(edit: ["format": ["width": 1080, "height": 1080], "pieces": [["clip": "a", "in": 0.0, "out": 4.0]]], sourceLength: ["a": 10])
    #expect(abs(Self.timesWhole(filled.pieces[0], clip: Self.tall, in: filled.shape) - 1920.0 / 1080) < 1e-9)
  }

  /// A clip moved off the middle keeps its place as a share of the frame; its keyframes' places too.
  @Test func aMovedClipKeepsItsShareOfTheFrame() {
    var c = Self.cut()
    c.setTransform(0) { $0.x = 108; $0.y = -192; $0.zoom = 2; $0.rotate = -5 }
    c.setShape(Self.shape("16:9"), frames: Self.frames, rule: .whole)
    let t = c.pieces[0].transform
    #expect(t?.x == 192 && t?.y == -108 && t?.zoom == 2 && t?.rotate == -5, "\(String(describing: t))")
  }

  /// What can't be refitted is left alone: a clip whose size isn't known here keeps no crop, and an Auto reframe goes
  /// on following its person in the new shape (no crop written over it).
  @Test func anUnknownClipAndAnAutoReframeAreLeftAlone() {
    var c = Self.cut()
    c.setReframe(3, EditDocument.AutoReframe(speed: 1, path: [[0, 400, 540], [4, 1500, 540]]))
    c.setShape(Self.shape("1:1"), frames: ["b": Self.wide], rule: .whole)
    #expect(c.pieces[0].crop == nil, "a clip of unknown size got a crop")
    #expect(c.pieces[3].crop == nil && c.pieces[3].reframe != nil)
  }

  /// A crop Auto reframe's ✓ refitted from the person's own (a tall crop of a wide clip, made the whole picture for
  /// 16:9) isn't taken for no crop by the row, though it is all of the clip in a frame of the clip's shape: Auto reframe
  /// still finds its way back to the person's crop afterwards.
  @Test func aCropAutoReframeRefittedKeepsItsWayBack() {
    var c = Self.cut()
    c.setCrop(3, EditDocument.Rect(x: 200, y: 0, w: 608, h: 1080), tilt: 0)
    let own = c.pieces[3].crop
    c.setShape(Self.shape("16:9"), frames: Self.frames)
    #expect(c.pieces[3].crop == EditDocument.Rect(x: 0, y: 0, w: 1920, h: 1080) && c.pieces[3].ownCrop != nil, "the fixture: \(String(describing: c.pieces[3].crop))")
    c.setShape(Self.shape("1:1"), frames: Self.frames, rule: .whole)
    c.setShape(Self.shape("16:9"), frames: Self.frames, rule: .whole)
    #expect(c.pieces[3].crop == EditDocument.Rect(x: 0, y: 0, w: 1920, h: 1080) && c.pieces[3].ownCrop != nil, "the row dropped it: \(String(describing: c.pieces[3].crop))")
    c.setShape(Self.shape("9:16"), frames: Self.frames)
    #expect(c.pieces[3].crop == own, "Auto reframe didn't come back to the person's crop: \(String(describing: c.pieces[3].crop))")
  }

  /// A crop turned inside its box (Crop's Rotate) isn't taken for no crop, even when its box is all of the clip in a
  /// frame of the clip's shape; without the turn it is no crop again.
  @Test func aTiltedCropStaysACrop() {
    var c = Self.cut()
    c.setShape(Self.shape("1:1"), frames: Self.frames, rule: .whole)
    var plain = c
    c.setCrop(0, EditDocument.Rect(x: 0, y: 0, w: 1080, h: 1920), tilt: 12)
    c.setShape(Self.shape("9:16"), frames: Self.frames, rule: .whole)
    #expect(c.pieces[0].crop != nil && c.pieces[0].tilt == 12)
    plain.setShape(Self.shape("9:16"), frames: Self.frames, rule: .whole)
    #expect(plain.pieces[0].crop == nil)
    // a crop someone set that isn't all of the clip stays, whatever the frame
    var own = Self.cut()
    own.setCrop(0, EditDocument.Rect(x: 0, y: 420, w: 1080, h: 1080), tilt: 0)
    for s in ["16:9", "1:1", "9:16"] { own.setShape(Self.shape(s), frames: Self.frames, rule: .whole) }
    #expect(own.pieces[0].crop == EditDocument.Rect(x: 0, y: 420, w: 1080, h: 1080))
  }

  // MARK: texts, stickers, overlays, captions

  static let layers = """
  , "texts": [{"lines": ["HELLO"], "size": 96, "top": 160, "from": 0, "to": 4, "x": 204}],
    "overlays": [{"image": "s", "x": 0.69, "y": 0.115, "size": 0.3, "from": 0, "to": 2}],
    "clipOverlays": [{"clip": "b", "in": 0, "out": 2, "from": 0, "x": 0.5, "y": 0.4, "size": 0.45}],
    "broll": [{"clip": "b", "srcIn": 0, "from": 0, "to": 1, "box": {"x": 100, "y": 1000, "w": 400, "h": 400}}],
    "blocks": [{"type": "text", "from": 0, "to": 2, "lines": ["Hi"], "top": 1180, "size": 96}],
    "captions": {"style": "hype", "size": 77, "top": 1400, "overrides": {"a:1.000": {"box": {"x": 140, "y": 1700, "w": 800, "h": 120}, "size": 90}}}
  """

  /// A text keeps its share of the frame's width and its middle's place, so it grows with a
  /// wider frame. Back at 9:16 it's as it was.
  @Test func aTextKeepsItsShareOfTheWidthAndItsPlace() {
    let before = Self.cut(Self.edit(Self.layers))
    var c = before
    let t0 = before.texts[0], tall = 1.32
    for s in AutoReframe.shapes.map(\.name).reversed() + ["9:16"] {
      let from = c.shape
      let was = c.texts[0]
      c.setShape(Self.shape(s), frames: Self.frames, rule: .whole)
      let t = c.texts[0], W = Double(c.shape.width), H = Double(c.shape.height)
      #expect(abs(t.size / W - was.size / Double(from.width)) < 0.06 / W, "\(s): the size's share of the width moved")   // (kept to a tenth of a pixel)
      #expect(abs((t.x ?? 0) / W - (was.x ?? 0) / Double(from.width)) < 0.06 / W, "\(s): sideways")
      // its middle's share of the height, also where that puts its top above the frame
      let mid = (t.top + tall * t.size / 2) / H, wasMid = (was.top + tall * was.size / 2) / Double(from.height)
      #expect(abs(mid - wasMid) < 0.002, "\(s): its middle moved from \(wasMid) to \(mid)")
    }
    #expect(abs(c.texts[0].size - t0.size) < 0.11 && abs((c.texts[0].x ?? 0) - (t0.x ?? 0)) < 0.11 && abs(c.texts[0].top - t0.top) < 1, "\(c.texts[0]) vs \(t0)")
    // one hop there and back is exactly where it was, the wide ones too, where its top is above the frame's
    for s in ["1:1", "16:9", "2.35:1"] {
      var once = before
      once.setShape(Self.shape(s), frames: Self.frames, rule: .whole)
      if s == "2.35:1" { #expect(once.texts[0].top < 0, "its top isn't cut off by the frame's top edge: \(once.texts[0].top)") }
      once.setShape(Self.shape("9:16"), frames: Self.frames, rule: .whole)
      #expect(once.texts == before.texts, "\(s) and back: \(once.texts[0]) vs \(before.texts[0])")
    }
    // wider: bigger by the width's own change
    var w = before
    w.setShape(Self.shape("16:9"), frames: Self.frames, rule: .whole)
    #expect(abs(w.texts[0].size - 96 * 1920.0 / 1080) < 0.06)
  }

  /// Stickers and overlays are placed and sized as shares of the frame already: untouched, in every shape.
  @Test func stickersAndOverlaysKeepTheirShares() {
    let before = Self.cut(Self.edit(Self.layers))
    var c = before
    for s in AutoReframe.shapes.map(\.name) {
      c.setShape(Self.shape(s), frames: Self.frames, rule: .whole)
      #expect(c.overlays == before.overlays && c.clipOverlays == before.clipOverlays, "\(s) changed a sticker or an overlay")
    }
  }

  /// Captions, the AI's blocks and B-roll boxes: a caption line placed by hand keeps its share of the width and its
  /// middle, the captions' own size (a share of the width already) is exactly as set, a block's type follows the
  /// width, a box keeps its shares; and the saved edit has the new width and height, with no `textScale` written (that
  /// is Auto reframe's, for sizes against the shorter side).
  @Test func captionsBlocksAndBoxesFollowTheWidth() throws {
    var c = Self.cut(Self.edit(Self.layers))
    c.setShape(Self.shape("16:9"), frames: Self.frames, rule: .whole)
    let k = 1920.0 / 1080
    #expect(c.captionEdits.size == 77)
    let o = try #require(c.captionEdits.overrides["a:1.000"]), box = try #require(o.box)
    #expect(abs((o.size ?? 0) - 90 * k) < 1e-9 && abs(box.w - 800 * k) < 1e-9)
    #expect(abs((box.x + box.w / 2) / 1920 - 540.0 / 1080) < 1e-9 && abs((box.y + box.h / 2) / 1080 - 1760.0 / 1920) < 1e-9)
    let out = c.apply(to: Self.edit(Self.layers))
    let f = try #require(out["format"] as? [String: Any])
    #expect(f["width"] as? Int == 1920 && f["height"] as? Int == 1080 && f["textScale"] == nil, "\(f)")
    let block = (out["blocks"] as! [[String: Any]])[0]
    #expect(block["size"] as? Double == (96 * k * 10).rounded() / 10 && block["top"] as? Double == (1180.0 * 1080 / 1920 * 10).rounded() / 10)
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: out))
    #expect(doc.format.width == 1920 && doc.format.height == 1080)
    #expect(doc.broll[0].box == EditDocument.Rect(x: (100 * k * 10).rounded() / 10, y: 562.5, w: (400 * k * 10).rounded() / 10, h: 225))
    #expect((out["captions"] as? [String: Any])?["top"] as? Double == 788)
    #expect(doc.pieces[0].crop == EditDocument.Rect(x: 0, y: 0, w: 1080, h: 1920), "the saved edit lost the clip's whole box")
    // an edit Auto reframe already marked keeps its mark
    var marked = Self.edit(Self.layers)
    marked["format"] = ["width": 1080, "height": 1920, "fps": 30, "textScale": "short"]
    var m = Self.cut(marked)
    m.setShape(Self.shape("1:1"), frames: Self.frames, rule: .whole)
    #expect((m.apply(to: marked)["format"] as? [String: Any])?["textScale"] as? String == "short")
    // the cover's layers are shares of the width: as they are
    let cover = Cover(time: 0, layers: [Cover.Layer(id: "t", kind: .text, x: 0.5, y: 0.8, size: 0.08)])
    #expect(TimelineCut.reshaped(cover, from: Self.shape("9:16"), to: Self.shape("16:9"), type: c.shapeType) == cover)
  }

  // MARK: the tile's name, and the two rules side by side

  /// "Original" is a name for a shape, kept so the lit tile and the undo message follow the tap: picking it when the
  /// edit already has that shape is still a change (the name), picking it again isn't, and Auto reframe's ✓ drops it.
  @Test func theNameTheShapeWasPickedBy() {
    var c = Self.cut()
    #expect(c.shapeName == nil)
    let named = c.setShape(Self.shape("9:16"), frames: Self.frames, rule: .whole, name: "Original")
    #expect(named, "Original on the shape it has changed nothing")
    #expect(c.shapeName == "Original" && c.pieces == Self.cut().pieces)
    let again = c.setShape(Self.shape("9:16"), frames: Self.frames, rule: .whole, name: "Original")
    #expect(!again)
    #expect(c.apply(to: Self.edit())["format"] as? [String: Int] == ["width": 1080, "height": 1920, "fps": 30], "a name alone rewrote the format")
    let plain = c.setShape(Self.shape("9:16"), frames: Self.frames, rule: .whole)
    #expect(plain, "9:16 after Original")
    #expect(c.shapeName == nil)
    c.setShape(Self.shape("1:1"), frames: Self.frames, rule: .whole, name: "Original")
    #expect(c.shapeName == "Original" && c.shapeRule == .whole)
    c.setShape(Self.shape("16:9"), frames: Self.frames)
    #expect(c.shapeName == nil && c.shapeRule == .fill)
    let same = c.setShape(Self.shape("16:9"))
    #expect(!same, "Auto reframe's ✓ on the shape it has")
  }

  /// Auto reframe's ✓ is as it was: the same change by its rule still fills the square and sizes a text against the
  /// shorter side.
  @Test func autoReframesRuleIsUnchanged() {
    var fill = Self.cut(Self.edit(Self.layers)), whole = fill
    fill.setShape(Self.shape("16:9"), frames: Self.frames)
    whole.setShape(Self.shape("16:9"), frames: Self.frames, rule: .whole)
    #expect(fill.pieces[0].crop == nil && fill.texts[0].size == 96 && whole.texts[0].size != 96)
    #expect(Framing.fills(fill.pieces[1].crop!.cg, Self.wide), "Auto reframe's rule no longer fills")
    #expect(abs(fill.overlays[0].size - 0.3 * 1080 / 1920) < 1e-4)
  }

  /// Both rules in one sitting: the AI's blocks and the cover's layers follow the texts through the whole path, not the
  /// last rule alone. The Ratio row to 16:9 (type 1.78 times bigger), then Auto reframe's ✓ to 1:1 (the same size against
  /// the shorter side): a text, a block and a cover layer are all 1.78 times what they were against the width.
  @Test func bothRulesInOneSittingKeepBlocksAndTheCoverWithTheTexts() throws {
    var c = Self.cut(Self.edit(Self.layers))
    c.setShape(Self.shape("16:9"), frames: Self.frames, rule: .whole)
    c.setShape(Self.shape("1:1"), frames: Self.frames)
    let k = 1920.0 / 1080
    #expect(abs(c.shapeType - k) < 1e-9)
    #expect(abs(c.texts[0].size - 96 * k) < 0.11)
    let block = (c.apply(to: Self.edit(Self.layers))["blocks"] as! [[String: Any]])[0]
    #expect(abs((block["size"] as! Double) - 96 * k) < 0.11, "the block's type is \(String(describing: block["size"])), the text's \(c.texts[0].size)")
    let cover = Cover(time: 0, layers: [Cover.Layer(id: "t", kind: .text, x: 0.5, y: 0.8, size: 0.08)])
    let moved = TimelineCut.reshaped(cover, from: Self.shape("9:16"), to: c.shape, type: c.shapeType)
    #expect(abs(moved.layers[0].size - 0.08 * k) < 1e-4, "\(moved.layers[0].size)")
    // the other order: Auto reframe to 16:9 (a sticker 0.5625 of its share of the width), then the row to 4:3 (kept)
    var d = Self.cut(Self.edit(Self.layers))
    d.setShape(Self.shape("16:9"), frames: Self.frames)
    d.setShape(Self.shape("4:3"), frames: Self.frames, rule: .whole)
    #expect(abs(d.overlays[0].size - 0.3 * 0.5625) < 1e-4)
    let after = TimelineCut.reshaped(cover, from: Self.shape("9:16"), to: d.shape, type: d.shapeType)
    #expect(abs(after.layers[0].size - 0.08 * 0.5625) < 1e-4, "\(after.layers[0].size)")
    // a path of both rules that ends on the shape it began in: the texts are 1.78 times bigger, and so is the block
    var round = Self.cut(Self.edit(Self.layers))
    round.setShape(Self.shape("16:9"), frames: Self.frames, rule: .whole)
    round.setShape(Self.shape("9:16"), frames: Self.frames)
    #expect(round.shape == Self.shape("9:16") && abs(round.texts[0].size - 96 * k) < 0.11)
    let same = (round.apply(to: Self.edit(Self.layers))["blocks"] as! [[String: Any]])[0]
    #expect(abs((same["size"] as! Double) - 96 * k) < 0.11, "back in 9:16 the block's type is \(String(describing: same["size"]))")
    #expect(abs(TimelineCut.reshaped(cover, from: Self.shape("9:16"), to: round.shape, type: round.shapeType).layers[0].size - 0.08 * k) < 1e-4)
    #expect(round.unnamed != Self.cut(Self.edit(Self.layers)).unnamed)
    // a shape and back by one rule: nothing bigger or smaller, and nothing to save
    // (on clips of the edit's shape, a crop and a photo: a wide clip nobody cropped stays whole, which is a change)
    var tallOnly = Self.edit(Self.layers)
    tallOnly["pieces"] = Array((tallOnly["pieces"] as! [[String: Any]]).prefix(3))
    var back = Self.cut(tallOnly)
    for s in ["2.35:1", "3:4", "9:16"] { back.setShape(Self.shape(s), frames: Self.frames, rule: .whole) }
    #expect(back.shapeType == 1)
    #expect(back.unnamed == Self.cut(tallOnly).unnamed, "a shape and back counts as a change")
    #expect(back != Self.cut(tallOnly), "the fixture: the cut remembers its shape was set")
    #expect(back.apply(to: tallOnly)["format"] as? [String: Int] == ["width": 1080, "height": 1920, "fps": 30])
    // and the name a shape was picked by is never what makes a cut changed
    var named = Self.cut()
    named.setShape(Self.shape("9:16"), frames: Self.frames, rule: .whole, name: "Original")
    #expect(named != Self.cut() && named.unnamed == Self.cut().unnamed)
  }

  /// A seeded run of shapes by both rules, crops, pinches and undo-like copies: the shape is always the last one set,
  /// every crop stays inside its clip, and nothing ends up not a number.
  @Test func aRunOfShapesByBothRulesStaysSound() {
    var rng = ReframeSeed(0xA5EC7)
    var c = Self.cut(Self.edit(Self.layers))
    for step in 0..<400 {
      let s = AutoReframe.shapes[Int(rng.next() % UInt64(AutoReframe.shapes.count))]
      switch rng.next() % 5 {
      case 0: c.setShape(.init(width: s.width, height: s.height), frames: Self.frames)
      case 1: c.setTransform(Int(rng.next() % 4)) { $0.zoom = 0.5 + Double(rng.next() % 30) / 10 }
      case 2: c.setCrop(Int(rng.next() % 2) * 3, rng.next() % 2 == 0 ? nil : EditDocument.Rect(x: 0, y: 100, w: 600, h: 600), tilt: 0)
      default:
        c.setShape(.init(width: s.width, height: s.height), frames: Self.frames, rule: .whole)
        #expect(c.shape == TimelineCut.Shape(width: s.width, height: s.height), "step \(step)")
      }
      for p in c.pieces {
        guard let r = p.crop?.cg, let clip = Self.frames[p.clip] else { continue }
        #expect(r.minX >= -0.02 && r.minY >= -0.02 && r.maxX <= clip.width + 0.02 && r.maxY <= clip.height + 0.02 && r.width > 0 && r.height > 0, "step \(step): \(r)")
      }
      #expect(c.texts.allSatisfy { $0.size.isFinite && $0.top.isFinite && $0.size > 0 }, "step \(step)")
    }
  }
}

/// The saved video in the new shape: a frame, the whole export and the chunked export of an edit changed from 9:16 to
/// 1:1 and to 16:9 by the Ratio panel's rule are that size, with the clip whole in the middle (its white corner and its
/// red both there) and the background beside it; a pinched clip is as much bigger in each.
@Suite(.media) struct AspectRatioRenderTests {
  static func doc(_ shape: TimelineCut.Shape, zoom: Double? = nil) throws -> EditDocument {
    let edit = try JSONSerialization.jsonObject(with: Data(#"{"format": {"width": 90, "height": 160, "fps": 30}, "pieces": [{"clip": "c", "in": 0, "out": 2}]}"#.utf8)) as! [String: Any]
    var cut = TimelineCut(edit: edit, sourceLength: ["c": 2])
    if let zoom { cut.setTransform(0) { $0.zoom = zoom } }
    let changed = cut.setShape(shape, frames: ["c": CGSize(width: 180, height: 320)], rule: .whole)
    #expect(changed)
    return try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: cut.apply(to: edit)))
  }

  /// (r, g, b) at (x, y), y from the top.
  static func rgb(_ image: CGImage, _ x: Int, _ y: Int) -> [Int] {
    var px: [UInt8] = [0, 0, 0, 0]
    let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
    return [Int(px[0]), Int(px[1]), Int(px[2])]
  }
  static func isRed(_ p: [Int]) -> Bool { p[0] > 170 && p[1] < 90 && p[2] < 90 }
  static func isWhite(_ p: [Int]) -> Bool { p.allSatisfy { $0 > 190 } }
  static func isBlack(_ p: [Int]) -> Bool { p.allSatisfy { $0 < 40 } }

  /// What the picture must show in a frame `w` × 160 with the clip (90 wide when whole) in its middle.
  static func check(_ f: CGImage, width w: Int, _ what: String) {
    #expect(f.width == w && f.height == 160, "\(what): \(f.width) × \(f.height)")
    let left = (w - 90) / 2
    #expect(isWhite(rgb(f, left + 12, 12)), "\(what): the clip's top left corner isn't there: \(rgb(f, left + 12, 12))")
    #expect(isRed(rgb(f, left + 78, 12)) && isRed(rgb(f, left + 12, 148)) && isRed(rgb(f, w / 2, 80)), "\(what): the clip isn't whole")
    #expect(isBlack(rgb(f, left - 12, 80)) && isBlack(rgb(f, w - left + 12, 80)) && isBlack(rgb(f, 4, 4)), "\(what): no bars beside it")
  }

  @Test func theFrameTheExportAndTheChunksComeOutInTheNewShape() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("va-ratio-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let clip = dir.appendingPathComponent("clip.mov")
    try await KeyframeRenderTests.writeClip(clip)        // 180 × 320, red, a white square at its top left
    for (name, shape) in [("1:1", TimelineCut.Shape(width: 160, height: 160)), ("16:9", TimelineCut.Shape(width: 284, height: 160))] {
      let doc = try Self.doc(shape)
      #expect(doc.format.width == shape.width && doc.format.height == shape.height)
      Self.check(try await Renderer(doc, media: ["c": clip]).frame(at: 1, scale: 1), width: shape.width, "\(name) frame")
      var o = RenderOptions(); o.audio = false
      let whole = dir.appendingPathComponent("whole-\(shape.width).mp4"), chunked = dir.appendingPathComponent("chunked-\(shape.width).mp4")
      _ = try await Renderer(doc, media: ["c": clip]).render(to: whole, options: o)
      // (both shapes' chunks go in one folder, as a video's do: a chunk is kept under the edit's width and height, so the
      // square's chunks aren't taken for the wide video's)
      _ = try await ChunkedRender.render(doc, media: ["c": clip], to: chunked, chunkDir: dir.appendingPathComponent("chunks"), workers: 1)
      for file in [whole, chunked] {
        let asset = AVURLAsset(url: file)
        let size = try await asset.loadTracks(withMediaType: .video)[0].load(.naturalSize)
        #expect(Int(size.width) == shape.width && Int(size.height) == shape.height, "\(file.lastPathComponent): \(size)")
        let gen = AVAssetImageGenerator(asset: asset)
        gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
        Self.check(try await gen.image(at: CMTime(seconds: 1, preferredTimescale: 600)).image, width: shape.width, "\(name) \(file.lastPathComponent)")
      }
    }
  }

  /// Pinched to 1.5 times before the change: 1.5 times fitting whole in the square too (135 of its 160 wide).
  @Test func aPinchedClipIsAsMuchBiggerInTheSavedFrame() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("va-ratio-zoom-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let clip = dir.appendingPathComponent("clip.mov")
    try await KeyframeRenderTests.writeClip(clip)
    let f = try await Renderer(try Self.doc(.init(width: 160, height: 160), zoom: 1.5), media: ["c": clip]).frame(at: 1, scale: 1)
    #expect(f.width == 160 && f.height == 160)
    #expect(Self.isRed(Self.rgb(f, 142, 80)) && Self.isRed(Self.rgb(f, 80, 80)), "not 1.5 times as wide: \(Self.rgb(f, 142, 80))")
    #expect(Self.isBlack(Self.rgb(f, 5, 80)) && Self.isBlack(Self.rgb(f, 155, 80)), "wider than 1.5 times")
  }
}
