// Auto reframe (AutoReframe.swift): the camera's path on made-up faces at each Camera
// moving speed (smooth, on the face, inside the picture), no face, two people, every shape; the setting through the
// timeline's edits, saving and reopening; the edit's shape changed for the other clips, texts and stickers; a seeded run
// of random edits; and the preview's crop drawn the same by a frame, the full render and the chunked render.
import Testing
import Foundation
import AVFoundation
import CoreGraphics
@testable import VideoAgentCore

@Suite(.media) struct AutoReframeTests {
  static let wide = CGSize(width: 1920, height: 1080)
  static let tall = 9.0 / 16

  /// A face 200 px wide at `x(t)` (y 400), sampled four times a second from 0 to `to`.
  static func faces(to: Double = 10, frame: CGSize = wide, step: Double = 0.25, _ x: (Double) -> Double?) -> AutoReframe.Faces {
    let samples = stride(from: 0.0, through: to, by: step).map { t -> AutoReframe.Sample in
      AutoReframe.Sample(t: t, faces: x(t).map { [CGRect(x: $0 - 100, y: 300, width: 200, height: 200)] } ?? [])
    }
    return AutoReframe.Faces(frame: frame, samples: samples)
  }

  /// The crop every frame (30 a second) from 0 to `to`.
  static func crops(_ r: EditDocument.AutoReframe, to: Double = 10, frame: CGSize = wide, aspect: Double = tall) -> [(t: Double, box: CGRect)] {
    stride(from: 0.0, through: to, by: 1.0 / 30).map { ($0, AutoReframe.crop(r, at: $0, frame: frame, aspect: aspect)) }
  }

  // MARK: the camera at each speed

  /// The person walks across the shot (a sixth of a crop a second), stops, and walks back: at every speed the crop stays
  /// inside the picture, keeps the face in it, and moves smoothly (never faster than the speed allows, no jumps).
  @Test(arguments: [0.0, 0.5, 1.0])
  func theCropFollowsAMovingFaceSmoothlyInsideThePicture(speed: Double) {
    let box = Framing.centred(Self.wide, aspect: Self.tall).size              // 607.5 × 1080
    let walk = box.width / 6
    let f = Self.faces { t in t < 4 ? 500 + walk * t : t < 6 ? 500 + walk * 4 : 500 + walk * 4 - walk * (t - 6) }
    let r = AutoReframe.make(f, aspect: Self.tall, speed: speed, from: 0, to: 10)
    #expect(!r.path.isEmpty)
    let shown = Self.crops(r)
    let follow = AutoReframe.Follow(speed: speed)
    var lastX: Double?, lastV: Double?
    for (t, c) in shown {
      #expect(c.minX >= -0.5 && c.maxX <= Self.wide.width + 0.5 && c.minY >= -0.5 && c.maxY <= Self.wide.height + 0.5, "outside the picture at \(t)")
      #expect(abs(c.width / c.height - Self.tall) < 0.01)
      let face = f.samples.last { $0.t <= t + 1e-9 }!.faces[0]
      #expect(c.minX <= face.midX && face.midX <= c.maxX, "the face left the crop at \(t) (speed \(speed))")
      if let lastX {
        let v = (c.midX - lastX) * 30
        #expect(abs(v) <= follow.most * box.width * 1.05 + 1, "faster than it may go at \(t)")
        if let lastV { #expect(abs(v - lastV) <= follow.most * box.width / follow.settle * 0.2 + 30, "a jump at \(t): \(lastV) → \(v)") }
        lastV = v
      }
      lastX = c.midX
    }
  }

  /// Slow moves the camera least and Fast keeps the face closest to the middle; a face that only wobbles leaves Slow
  /// still while Fast follows the wobble a little.
  @Test func slowerMovesLessAndFasterStaysCloser() {
    let walk = Framing.centred(Self.wide, aspect: Self.tall).width / 5
    let f = Self.faces { t in 500 + walk * min(t, 6) }
    func travel(_ r: EditDocument.AutoReframe) -> (moves: Int, error: Double) {
      let c = Self.crops(r)
      var moves = 0, moving = false, error = 0.0
      for k in c.indices.dropFirst() {
        let now = abs(c[k].box.midX - c[k - 1].box.midX) > 0.5
        if now && !moving { moves += 1 }
        moving = now
        error += abs(c[k].box.midX - f.samples.last { $0.t <= c[k].t + 1e-9 }!.faces[0].midX)
      }
      return (moves, error / Double(c.count))
    }
    let slow = travel(AutoReframe.make(f, aspect: Self.tall, speed: 0, from: 0, to: 10))
    let normal = travel(AutoReframe.make(f, aspect: Self.tall, speed: 0.5, from: 0, to: 10))
    let fast = travel(AutoReframe.make(f, aspect: Self.tall, speed: 1, from: 0, to: 10))
    #expect(slow.error > normal.error && normal.error > fast.error, "slow \(slow.error), normal \(normal.error), fast \(fast.error)")
    #expect(slow.moves >= 1)

    // a face wobbling 10 px about one place
    let wobble = Self.faces { t in 900 + 10 * sin(t * 7) }
    func spread(_ s: Double) -> Double {
      let xs = Self.crops(AutoReframe.make(wobble, aspect: Self.tall, speed: s, from: 0, to: 10)).map(\.box.midX)
      return xs.max()! - xs.min()!
    }
    #expect(spread(0) < 0.5, "Slow shook with a wobble: \(spread(0))")
    #expect(spread(0) <= spread(0.5) && spread(0.5) <= spread(1) + 0.5)
  }

  /// A face near the picture's edge: the crop stops at the edge rather than leaving it, and the path itself never asks
  /// for more than the picture has (no time spent "moving" against the edge).
  @Test func aFaceAtTheEdgeKeepsTheCropInside() {
    let f = Self.faces { t in t < 5 ? 100 : 1880 }
    let r = AutoReframe.make(f, aspect: Self.tall, speed: 1, from: 0, to: 10)
    let half = Framing.centred(Self.wide, aspect: Self.tall).width / 2
    for p in r.path { #expect(p[1] >= half - 0.5 && p[1] <= Self.wide.width - half + 0.5) }
    let c = AutoReframe.crop(r, at: 1, frame: Self.wide, aspect: Self.tall)
    #expect(abs(c.minX) < 0.5)
    #expect(abs(AutoReframe.crop(r, at: 9.5, frame: Self.wide, aspect: Self.tall).maxX - Self.wide.width) < 0.5)
  }

  /// No face anywhere: no path, and the crop is the middle of the picture (as a clip with no crop).
  @Test func noFaceKeepsTheCropInTheMiddle() {
    let r = AutoReframe.make(Self.faces { _ in nil }, aspect: Self.tall, speed: 0.5, from: 0, to: 10)
    #expect(r.path.isEmpty)
    #expect(AutoReframe.crop(r, at: 3, frame: Self.wide, aspect: Self.tall) == Framing.centred(Self.wide, aspect: Self.tall))
  }

  /// A face that comes and goes: where it isn't seen the camera holds where it last was.
  @Test func aFaceOutOfSightHoldsTheCrop() {
    let f = Self.faces { t in t < 3 ? 600 : t < 6 ? nil : 600 }
    let r = AutoReframe.make(f, aspect: Self.tall, speed: 1, from: 0, to: 10)
    let xs = Self.crops(r).map(\.box.midX)
    #expect(xs.max()! - xs.min()! < 1)
  }

  /// A very short clip (a third of a second, two samples): a path all the same, inside the picture; one with no frames
  /// read at all, the middle.
  @Test func aVeryShortClipStillGetsAPath() {
    let f = Self.faces(to: 0.3) { _ in 700 }
    let r = AutoReframe.make(f, aspect: Self.tall, speed: 1, from: 0, to: 0.3)
    #expect(!r.path.isEmpty)
    let c = AutoReframe.crop(r, at: 0.1, frame: Self.wide, aspect: Self.tall)
    #expect(abs(c.midX - 700) < 1 && c.minX >= 0)
    let none = AutoReframe.make(AutoReframe.Faces(frame: Self.wide, samples: []), aspect: Self.tall, from: 0, to: 0.3)
    #expect(none.path.isEmpty)
    #expect(AutoReframe.make(f, aspect: Self.tall, from: 1, to: 1).path.isEmpty, "a clip of no length")
  }

  // MARK: two people

  /// Two people about the same size: it stays with the one it started on (the larger) instead of hopping, even when
  /// the other is a little bigger for a while; it moves to the other only when they're clearly the main person (half
  /// as wide again for a second), or when the first has gone.
  @Test func twoPeopleItSticksWithOne() {
    func at(_ x: Double, _ w: Double) -> CGRect { CGRect(x: x - w / 2, y: 300, width: w, height: w) }
    // left 210 wide, right 200 (then 230 from 2 s: a little bigger), then right 360 from 5 s (clearly the main one)
    var samples: [AutoReframe.Sample] = []
    for t in stride(from: 0.0, through: 9, by: 0.25) {
      let right = t < 2 ? 200.0 : t < 5 ? 230 : 360
      samples.append(.init(t: t, faces: [at(1500, right), at(400, 210)]))
    }
    let picked = AutoReframe.subject(.init(frame: Self.wide, samples: samples))
    for p in picked where p.t < 5 { #expect(p.at?.x == 400, "hopped to the other person at \(p.t)") }
    #expect(picked.first { $0.t >= 6.25 }?.at?.x == 1500, "never moved to the clearly larger person")
    #expect(picked.first { $0.t == 5.5 }?.at?.x == 400, "moved before a second had passed")

    // the first person walks out at 3 s: after half a second the camera takes the other
    var gone: [AutoReframe.Sample] = []
    for t in stride(from: 0.0, through: 6, by: 0.25) { gone.append(.init(t: t, faces: t < 3 ? [at(400, 300), at(1500, 200)] : [at(1500, 200)])) }
    let after = AutoReframe.subject(.init(frame: Self.wide, samples: gone))
    #expect(after.first { $0.t == 3 }?.at == nil, "took the other person at once")
    #expect(after.first { $0.t == 3.5 }?.at?.x == 1500)
  }

  // MARK: every shape

  @Test func everyShapeIsACropOfThatShapeInsideThePicture() {
    #expect(AutoReframe.shapes.map(\.name) == ["9:16", "16:9", "1:1", "4:3", "3:4", "5.8\"", "2:1", "2.35:1", "1.85:1"])
    for frame in [Self.wide, CGSize(width: 1080, height: 1920), CGSize(width: 1000, height: 1000)] {
      let f = Self.faces(frame: frame) { t in frame.width * (0.2 + 0.06 * t) }
      for s in AutoReframe.shapes {
        #expect(s.width % 2 == 0 && s.height % 2 == 0, "\(s.name): an odd size")
        #expect(AutoReframe.shape(width: s.width, height: s.height) == s)
        let r = AutoReframe.make(f, aspect: s.aspect, speed: 0.5, from: 0, to: 10)
        for (t, c) in Self.crops(r, frame: frame, aspect: s.aspect) {
          #expect(abs(c.width / c.height / s.aspect - 1) < 0.01, "\(s.name) isn't its shape")
          #expect(c.minX >= -0.5 && c.maxX <= frame.width + 0.5 && c.minY >= -0.5 && c.maxY <= frame.height + 0.5, "\(s.name) outside at \(t)")
          #expect(c.width >= frame.width - 0.5 || c.height >= frame.height - 0.5, "\(s.name) isn't the largest box")
        }
      }
    }
    #expect(abs(AutoReframe.shape(named: "5.8\"")!.aspect - 1125.0 / 2436) < 0.001)
    #expect(abs(AutoReframe.shape(named: "2.35:1")!.aspect - 2.35) < 0.01)
  }

  // MARK: what's written

  /// Whatever's written (by the AI too) is tidied: bad points dropped, the rest in time order, the speed within 0…1.
  @Test func aBadPathIsTidied() throws {
    let r = AutoReframe.tidy(.init(speed: 7, path: [[2, 300, 400], [1, 100], [0.5, .nan, 3], [-1, 3, 3], [1, 200, 400]]))!
    #expect(r.path == [[1, 200, 400], [2, 300, 400]])
    #expect(r.speed == 1)
    #expect(AutoReframe.tidy(.init(speed: 0.5, path: []))?.speed == nil)
    // an edit with a broken reframe still opens and renders (the field just does nothing)
    let doc = try JSONDecoder().decode(EditDocument.self, from: Data(#"{"pieces":[{"clip":"a","in":0,"out":1,"reframe":{"path":"nope"}},{"clip":"a","in":1,"out":2,"reframe":3}]}"#.utf8))
    #expect(doc.pieces.count == 2 && doc.pieces[0].reframe?.path == [] && doc.pieces[1].reframe?.path == [])
  }

  // MARK: through the timeline's edits

  static let path = EditDocument.AutoReframe(speed: 1, path: [[0, 400, 540], [4, 1500, 540]])
  static func edit(_ extra: String = "") -> [String: Any] {
    try! JSONSerialization.jsonObject(with: Data("""
    {"format": {"width": 1080, "height": 1920, "fps": 30},
     "pieces": [{"clip": "a", "in": 0, "out": 4}, {"clip": "b", "in": 1, "out": 3, "crop": {"x": 656, "y": 0, "w": 608, "h": 1080}}, {"clip": "p", "in": 0, "out": 2}]\(extra)}
    """.utf8)) as! [String: Any]
  }
  static func cut(_ e: [String: Any] = edit()) -> TimelineCut { TimelineCut(edit: e, photos: ["p"], sourceLength: ["a": 10, "b": 10]) }

  @Test func theSettingGoesThroughSplitTrimDuplicateSpeedAndSaving() throws {
    var c = Self.cut()
    c.setReframe(0, Self.path)
    #expect(c.pieces[0].reframe == Self.path)
    c.setReframe(2, Self.path)
    #expect(c.pieces[2].reframe == nil, "a photo got a reframe")

    var split = c
    let didSplit = split.split(at: 1.5)
    #expect(didSplit)
    #expect(split.pieces[0].reframe == Self.path && split.pieces[1].reframe == Self.path, "a half lost it")
    var trimmed = c
    trimmed.trimStart(0, to: 1); trimmed.trimEnd(0, to: 3)
    #expect(trimmed.pieces[0].reframe == Self.path)
    var duplicated = c
    let didDuplicate = duplicated.duplicate(0)
    #expect(didDuplicate)
    #expect(duplicated.pieces[1].reframe == Self.path)
    var faster = c
    faster.setSpeed(0, 2)
    #expect(faster.pieces[0].reframe == Self.path)
    _ = faster.setCurve(0, "montage")
    #expect(faster.pieces[0].reframe == Self.path)

    // undo and redo are the editor keeping cuts: the cut before compares equal, and changed again
    #expect(c != Self.cut())

    // saved and opened again: the same, and the renderer reads it
    let saved = c.apply(to: Self.edit())
    let data = try JSONSerialization.data(withJSONObject: saved)
    #expect(Self.cut(try JSONSerialization.jsonObject(with: data) as! [String: Any]) == c)
    let doc = try JSONDecoder().decode(EditDocument.self, from: data)
    #expect(doc.pieces[0].reframe == Self.path)
    #expect(doc.pieces[1].reframe == nil)

    // Replace takes it off (it followed the old footage's person); a crop set by hand takes its place; off brings the
    // piece's own crop back
    var replaced = c
    replaced.replace(0, with: "b", from: 0, photo: false)
    #expect(replaced.pieces[0].reframe == nil)
    var cropped = c
    cropped.setCrop(0, EditDocument.Rect(x: 0, y: 0, w: 608, h: 1080))
    #expect(cropped.pieces[0].reframe == nil)
    var reframedB = c
    reframedB.setReframe(1, Self.path)
    reframedB.setReframe(1, nil)
    #expect(reframedB.pieces[1].crop == c.pieces[1].crop && reframedB.pieces[1].reframe == nil)
  }

  /// Freeze on a reframed clip: the still holds the crop where the Auto reframe had it at that frame, and carries no path.
  @Test func aFreezeHoldsTheCropWhereItWas() {
    var c = Self.cut()
    c.setReframe(0, Self.path)
    let still = TimelineCut.still(of: c.pieces[0], clip: "freeze-1", at: 2, upright: Self.wide, frame: CGSize(width: 1080, height: 1920), length: 3)
    #expect(still.reframe == nil)
    let want = AutoReframe.crop(Self.path, at: 2, frame: Self.wide, aspect: 1080.0 / 1920)
    #expect(still.crop.map { abs($0.cg.midX - want.midX) < 0.5 && abs($0.w - want.width) < 0.5 } == true, "\(String(describing: still.crop)) vs \(want)")
  }

  // MARK: the edit's shape

  /// ✓ on 1:1 from 9:16: the format, the other clips (the centred one stays centred, the one cropped to fill refills
  /// round its middle, one cropped to another shape keeps its bars), texts and stickers at the same shares, B-roll
  /// boxes and the captions' height too.
  @Test func theEditsShapeChangesTheRest() throws {
    var c = Self.cut(Self.edit("""
    , "texts": [{"lines": ["Hello"], "size": 80, "top": 1500, "from": 0, "to": 2, "x": 100}],
      "overlays": [{"image": "s", "x": 0.5, "y": 0.8, "size": 0.3, "from": 0, "to": 2}],
      "broll": [{"clip": "b", "srcIn": 0, "from": 0, "to": 1, "box": {"x": 100, "y": 1000, "w": 400, "h": 400}}],
      "captions": {"top": 1400}
    """))
    var bars = c
    bars.setCrop(1, EditDocument.Rect(x: 0, y: 0, w: 1920, h: 1080))   // 16:9 in a 9:16 edit: bars on purpose
    let square = TimelineCut.Shape(width: 1080, height: 1080)
    let changed = c.setShape(square, frames: ["b": Self.wide]), again = c.setShape(square)
    #expect(changed)
    #expect(!again, "the same shape changed something")
    #expect(c.shape == square)
    #expect(c.pieces[0].crop == nil)
    let b = try #require(c.pieces[1].crop)
    #expect(b.w == 1080 && b.h == 1080 && abs(b.cg.midX - 960) <= 1, "the cropped clip didn't refill round its middle: \(b)")
    let barsChanged = bars.setShape(square, frames: ["b": Self.wide])
    #expect(barsChanged)
    #expect(bars.pieces[1].crop == EditDocument.Rect(x: 0, y: 0, w: 1920, h: 1080))
    // texts: the same share of the height (middle), the same size against the shorter side (1080 both)
    let t = c.texts[0]
    #expect(t.size == 80)
    #expect(abs((t.top + 1.32 * 80 / 2) / 1080 - (1500 + 1.32 * 80 / 2) / 1920) < 0.002)
    #expect(t.x == 100)
    #expect(c.overlays[0].size == 0.3 && c.overlays[0].y == 0.8)
    let out = c.apply(to: Self.edit("""
    , "texts": [{"lines": ["Hello"], "size": 80, "top": 1500, "from": 0, "to": 2, "x": 100}],
      "overlays": [{"image": "s", "x": 0.5, "y": 0.8, "size": 0.3, "from": 0, "to": 2}],
      "broll": [{"clip": "b", "srcIn": 0, "from": 0, "to": 1, "box": {"x": 100, "y": 1000, "w": 400, "h": 400}}],
      "captions": {"top": 1400}
    """))
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: out))
    #expect(doc.format.width == 1080 && doc.format.height == 1080 && doc.format.fps == 30)
    #expect(doc.broll[0].box == EditDocument.Rect(x: 100, y: 562.5, w: 400, h: 225))
    #expect((out["captions"] as? [String: Any])?["top"] as? Double == 788)

    // to a wide 2.35:1: a text keeps its size against the shorter side (818 of 1080), a sticker its size likewise
    var wide = Self.cut(Self.edit(#", "texts": [{"lines": ["Hi"], "size": 100, "top": 900, "from": 0, "to": 2}], "overlays": [{"image": "s", "x": 0.5, "y": 0.5, "size": 0.5, "from": 0, "to": 2}]"#))
    let s = AutoReframe.shape(named: "2.35:1")!
    wide.setShape(.init(width: s.width, height: s.height))
    #expect(abs(wide.texts[0].size - 100 * 818 / 1080) < 0.1)
    #expect(abs(wide.overlays[0].size * 1920 - 0.5 * 1080 * 818 / 1080) < 1)
  }

  /// A new video's first cut keeps the video's own shape (a 4:5 project stays 4:5), and a cut whose shape nobody
  /// changed never writes one over the edit's.
  @Test func aCutNobodyReshapedLeavesTheFormatAlone() {
    let first = TimelineCut.firstCut([("A", 4, false)], photoLength: 3, shape: .init(width: 1080, height: 1350))
    #expect(first.shape == .init(width: 1080, height: 1350))
    let bare = TimelineCut.firstCut([("A", 4, false)], photoLength: 3)
    let out = bare.apply(to: ["format": ["width": 1080, "height": 1350, "fps": 30]])
    #expect((out["format"] as? [String: Int])?["height"] == 1350)
  }

  /// A crop zoomed in by hand keeps its zoom in the new shape: 2× on a 1080×1920 clip in a 9:16
  /// edit is 540×540 round the same middle in 1:1, not the largest square.
  @Test func zoomedCropIsKept() throws {
    var c = Self.cut(Self.edit())
    c.setCrop(1, EditDocument.Rect(x: 270, y: 480, w: 540, h: 960))
    c.setShape(.init(width: 1080, height: 1080), frames: ["b": CGSize(width: 1080, height: 1920)])
    #expect(c.pieces[1].crop == EditDocument.Rect(x: 270, y: 690, w: 540, h: 540))
  }

  /// A crop set by hand comes back exactly after any round of shapes (one against the picture's
  /// edge used to drift), and a clip whose size can't be read keeps its crop untouched rather than losing it.
  @Test func handCropRoundTrip() throws {
    var c = Self.cut(Self.edit())
    let own = EditDocument.Rect(x: 0, y: 0, w: 608, h: 1080)
    c.setCrop(1, own)
    let wide = ["b": Self.wide]
    for s in ["1:1", "9:16"] { let x = AutoReframe.shape(named: s)!; c.setShape(.init(width: x.width, height: x.height), frames: wide) }
    #expect(c.pieces[1].crop == own && c.pieces[1].ownCrop == nil, "\(String(describing: c.pieces[1].crop))")
    // every shape and back, saved and reopened on the way
    for s in ["16:9", "2.35:1", "3:4", "5.8\"", "1:1", "4:3", "9:16"] {
      let x = AutoReframe.shape(named: s)!
      c.setShape(.init(width: x.width, height: x.height), frames: wide)
      let data = try JSONSerialization.data(withJSONObject: c.apply(to: Self.edit()))
      c = Self.cut(try JSONSerialization.jsonObject(with: data) as! [String: Any])
      #expect(abs(c.pieces[1].crop!.w / c.pieces[1].crop!.h - x.aspect) < 0.01, "\(s): not its shape")
    }
    #expect(c.pieces[1].crop == own, "after every shape: \(String(describing: c.pieces[1].crop))")
    // not measurable here: left as it is
    var unknown = Self.cut(Self.edit())
    let before = unknown.pieces[1].crop
    unknown.setShape(.init(width: 1080, height: 1080))
    #expect(unknown.pieces[1].crop == before)
    // a crop changed after the refit (by hand, by the AI) is the one the next shape starts from
    var moved = Self.cut(Self.edit())
    moved.setCrop(1, own)
    moved.setShape(.init(width: 1080, height: 1080), frames: wide)
    moved.setCrop(1, EditDocument.Rect(x: 840, y: 0, w: 1080, h: 1080))
    moved.setShape(.init(width: 1080, height: 1920), frames: wide)
    #expect(moved.pieces[1].crop.map { abs($0.cg.midX - 1380) < 1 } == true, "\(String(describing: moved.pieces[1].crop))")
  }

  /// The things placed in the frame's pixels move with the shape: a caption line placed and sized by hand, the
  /// captions' own size (against the shorter side, from the style's when none was set), the AI's graphics blocks, a
  /// freeze's camera (still filling the frame), Change BG's Transform and the cover's layers; and all of it comes back
  /// after a round of shapes.
  @Test func pixelPlacedThingsMoveWithTheShape() throws {
    let extra = """
    , "captions": {"style": "hype", "top": 1400, "overrides": {"a:1.000": {"box": {"x": 140, "y": 1700, "w": 800, "h": 120}, "size": 90}}},
      "blocks": [{"type": "text", "from": 0, "to": 2, "lines": ["Hi"], "top": 1180, "size": 96}, {"type": "picture", "from": 0, "to": 2, "box": {"x": 100, "y": 400, "w": 880, "h": 600}}, {"type": "chips", "from": 0, "to": 2, "items": ["A"]}],
      "freezes": [{"still": {"clip": "a", "t": 1}, "from": 0, "to": 1, "highlights": [], "cameraFrom": {"x": 0, "y": 0, "scale": 1}, "cameraTo": {"x": -54, "y": -96, "scale": 1.1}}]
    """
    var c = Self.cut(Self.edit(extra))
    c.setShape(.init(width: 1920, height: 1080))
    let o = c.captionEdits.overrides["a:1.000"]!
    #expect(o.size == (90 * 1080.0 / 1080).rounded() && o.box!.y + o.box!.h <= 1080, "the line ended below the frame: \(o.box!)")
    #expect(abs((o.box!.y + o.box!.h / 2) / 1080 - 1760.0 / 1920) < 0.01)
    #expect(c.captionEdits.size == nil, "none set stays none: format.textScale draws the style's own against the shorter side")
    let out = c.apply(to: Self.edit(extra))
    #expect((out["format"] as? [String: Any])?["textScale"] as? String == "short")
    let blocks = out["blocks"] as! [[String: Any]]
    #expect(blocks[0]["top"] as? Double == (1180.0 * 1080 / 1920 * 10).rounded() / 10 && blocks[0]["size"] as? Double == 96)
    #expect((blocks[1]["box"] as? [String: Any])?["h"] as? Double == 337.5)
    // one left without a place gets the runtime's own (1460 on 1920 high) written in at the new frame's share
    let top2 = blocks[2]["top"] as? Double
    let expectedTop2 = (1460.0 * 1080.0 / 1920.0).rounded()
    #expect(top2 == expectedTop2, "whole pixels: \(String(describing: blocks[2]["top"]))")
    // the freeze: still filling the frame (its scale grown by the most either side grew), the same point in the middle
    let cam = (out["freezes"] as! [[String: Any]])[0]["cameraTo"] as! [String: Any]
    let k = cam["scale"] as! Double
    #expect(abs(k - 1.1 * 1920 / 1080) < 0.001)
    let mid = ((960 - (cam["x"] as! Double)) / k, (540 - (cam["y"] as! Double)) / k)
    #expect(abs(mid.0 - (540 + 54) / 1.1) < 0.5 && abs(mid.1 - (960 + 96) / 1.1) < 0.5)
    // the cover: its text the same size against the shorter side
    let cover = Cover(time: 0, layers: [Cover.Layer(id: "t", kind: .text, x: 0.5, y: 0.8, size: 0.08)])
    let wide = TimelineCut.reshaped(cover, from: .init(width: 1080, height: 1920), to: .init(width: 1920, height: 1080))
    #expect(abs(wide.layers[0].size * 1920 - 0.08 * 1080) < 0.01)
    #expect(TimelineCut.reshaped(wide, from: .init(width: 1920, height: 1080), to: .init(width: 1080, height: 1920)).layers[0].size == 0.08)
    // Change BG's Transform moves as the piece's own does
    var bg = Self.cut(Self.edit())
    bg.setTransform(0) { $0.x = 100; $0.y = 200 }
    bg.setShape(.init(width: 1080, height: 1080))
    #expect(bg.pieces[0].transform?.y == 112.5)
    // and back again: the caption line, the blocks and the captions' size where they were
    c.setShape(.init(width: 1080, height: 1920))
    #expect(c.captionEdits.size == nil && c.captionEdits.overrides["a:1.000"]!.size == 90)
    let back = c.apply(to: Self.edit(extra))
    #expect((back["blocks"] as! [[String: Any]])[0]["top"] as? Double == 1180)
  }

  /// The captions' size holds however it's set on a reframed edit: one set by hand comes back
  /// exactly after a round of shapes (nothing rounded); with none set, the style's own is drawn against the shorter side,
  /// also after a new style is picked (which sets none) or captions are turned on after ✓; a portrait edit, or one whose
  /// shape the editor never changed, draws as before.
  @Test func captionSizeHoldsHoweverItsSet() throws {
    // set by hand: 9:16 → 16:9 → 9:16, exact
    var c = Self.cut(Self.edit(#", "captions": {"style": "hype", "size": 77}"#))
    c.setShape(.init(width: 1920, height: 1080)); c.setShape(.init(width: 1080, height: 1920))
    #expect(c.captionEdits.size == 77)
    let style = { (_: String) -> Double? in 80 }
    func drawnSize(_ edit: [String: Any]) -> Double? {      // px on the frame, as the runtime reads `size` (× width / 1080)
      let d = TimelineCut.captionsForDrawing(edit, styleSize: style)
      let f = d["format"] as! [String: Any], W = (f["width"] as! NSNumber).doubleValue
      return ((d["captions"] as? [String: Any])?["size"] as? Double).map { $0 * W / 1080 } ?? 80 * W / 1080
    }
    // a new style picked after ✓ to 16:9 (it sets no size): 80 px against the shorter side, as on 9:16, not 142
    var wide = Self.cut(Self.edit(#", "captions": {"style": "hype"}"#))
    wide.setShape(.init(width: 1920, height: 1080))
    wide.setCaptionStyleEverywhere("pop")
    let restyled = wide.apply(to: Self.edit(#", "captions": {"style": "hype"}"#))
    #expect(drawnSize(restyled) == 80, "\(String(describing: drawnSize(restyled)))")
    // captions off at ✓, turned on later (without a size): the same
    var off = Self.cut(Self.edit())
    off.setShape(.init(width: 1920, height: 1080))
    var later = off.apply(to: Self.edit())
    later["captions"] = ["style": "hype"]
    #expect(drawnSize(later) == 80)
    // a line restyled on its own (a style, no size) keeps taking the captions' size, as the runtime has it: given none,
    // after 16:9 and back too, at 9:16 with or without textScale
    let sizes = { (s: String) -> Double? in s == "hype" ? 112 : 84 }
    var restyled9x16 = Self.cut(Self.edit(#", "captions": {"style": "hype", "overrides": {"k": {"style": "pop"}}}"#))
    restyled9x16.setShape(.init(width: 1920, height: 1080)); restyled9x16.setShape(.init(width: 1080, height: 1920))
    let back = TimelineCut.captionsForDrawing(restyled9x16.apply(to: Self.edit(#", "captions": {"style": "hype", "overrides": {"k": {"style": "pop"}}}"#)), styleSize: sizes)
    let caps = back["captions"] as! [String: Any], line = (caps["overrides"] as! [String: Any])["k"] as! [String: Any]
    #expect(line["size"] == nil, "the line got a size of its own: it would draw at its style's 84, not the captions' 112")
    #expect((caps["size"] as? Double ?? 112) == 112, "the captions draw at 112: \(caps)")
    // and with textScale written (a 9:16 edit that was reframed and set back by the AI, say): the same
    var flagged = back
    flagged["format"] = ["width": 1080, "height": 1920, "textScale": "short"]
    let fc = TimelineCut.captionsForDrawing(flagged, styleSize: sizes)["captions"] as! [String: Any]
    #expect(fc["size"] as? Double == 112 && ((fc["overrides"] as! [String: Any])["k"] as! [String: Any])["size"] == nil)
    // no captions' style: nothing to size
    later["captions"] = ["overrides": ["k": ["style": "pop"]]]
    #expect(NSDictionary(dictionary: TimelineCut.captionsForDrawing(later, styleSize: sizes)).isEqual(to: later))
    // never reshaped, or portrait: untouched
    let plain: [String: Any] = ["format": ["width": 1920, "height": 1080], "captions": ["style": "hype"]]
    #expect(NSDictionary(dictionary: TimelineCut.captionsForDrawing(plain, styleSize: style)).isEqual(to: plain))
  }

  /// A malformed `ownCrop` (a key missing, a fraction of a pixel for the edit's height) is dropped, never stopping the
  /// edit opening or the cut reading it.
  @Test func aBadOwnCropIsDropped() throws {
    for bad in [#"{"x": 0, "y": 0, "w": 608, "h": 1080, "width": 1080}"#, #"{"x": 0, "y": 0, "w": 608, "h": 1080, "width": 1080, "height": 1920.5}"#,
                #"{"x": 0, "y": 0, "w": -5, "h": 1080, "width": 1080, "height": 1920}"#, #""nope""#] {
      let json = #"{"pieces": [{"clip": "b", "in": 0, "out": 2, "crop": {"x": 0, "y": 0, "w": 608, "h": 1080}, "ownCrop": \#(bad)}]}"#
      let doc = try JSONDecoder().decode(EditDocument.self, from: Data(json.utf8))
      #expect(doc.pieces.count == 1)
      let cut = TimelineCut(edit: try JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any])
      #expect(cut.pieces[0].ownCrop == nil, "\(bad) wasn't dropped")
    }
  }

  /// What a touch on the preview maps to (Remove BG's brush): the Auto reframe's crop at the playhead, not the clip's own
  /// crop or the middle.
  @Test func aTouchMapsThroughTheReframedCrop() {
    var c = Self.cut()
    c.setReframe(0, Self.path)
    let p = c.pieces[0], aspect = 1080.0 / 1920
    for s in [0.5, 2.0, 3.5] {
      #expect(p.shownBox(atSource: s, upright: Self.wide, aspect: aspect) == AutoReframe.crop(Self.path, at: s, frame: Self.wide, aspect: aspect))
    }
    #expect(c.pieces[1].shownBox(atSource: 1, upright: Self.wide, aspect: aspect) == c.pieces[1].crop!.cg)
    #expect(c.pieces[0].shownBox(atSource: 1, upright: Self.wide, aspect: aspect).midX != Framing.centred(Self.wide, aspect: aspect).midX)
  }

  // MARK: a seeded run of random edits

  /// Two hundred random edits (split, trim, duplicate, delete, speed, reframe on and off, the shape) from a fixed seed:
  /// a reframed clip always keeps a tidy path, a photo never has one, each crop of every reframed clip is its edit's
  /// shape and inside the picture, and saving and reopening changes nothing.
  @Test func aSeededRunOfRandomEditsKeepsItWhole() throws {
    var rng = ReframeSeed(0x5eed_2026_1110)
    var c = Self.cut()
    let shapes = AutoReframe.shapes
    for step in 0..<200 {
      let n = c.pieces.count, i = Int(rng.next() % UInt64(n))
      switch rng.next() % 8 {
      case 0: _ = c.split(at: Double(rng.next() % 1000) / 1000 * c.duration)
      case 1: if !c.pieces[i].photo { c.trimStart(i, to: c.pieces[i].a + Double(rng.next() % 300) / 1000) }
      case 2: _ = c.duplicate(i)
      case 3: if n > 2 { _ = c.delete(i) }
      case 4: if !c.pieces[i].photo { c.setSpeed(i, [0.5, 1, 2, 3][Int(rng.next() % 4)]) }
      case 5: c.setReframe(i, rng.next() % 3 == 0 ? nil : .init(speed: Double(rng.next() % 3) / 2, path: [[0, Double(rng.next() % 1920), 540], [5, Double(rng.next() % 1920), 540]]))
      case 6: let s = shapes[Int(rng.next() % UInt64(shapes.count))]; c.setShape(.init(width: s.width, height: s.height), frames: ["a": Self.wide, "b": Self.wide])
      default: if !c.pieces[i].photo { c.trimEnd(i, to: c.pieces[i].b - Double(rng.next() % 300) / 1000) }
      }
      for p in c.pieces {
        if p.photo { #expect(p.reframe == nil, "a photo has a reframe at step \(step)") }
        guard let r = p.reframe else { continue }
        #expect(AutoReframe.tidy(r) == r)
        for s in [p.a, (p.a + p.b) / 2, p.b] {
          let box = AutoReframe.crop(r, at: s, frame: Self.wide, aspect: c.shape.aspect)
          #expect(abs(box.width / box.height / c.shape.aspect - 1) < 0.01 && box.minX >= -0.5 && box.maxX <= 1920.5)
        }
      }
      if step % 20 == 19 {
        let data = try JSONSerialization.data(withJSONObject: c.apply(to: Self.edit()))
        // (what it is, not which of the saved pieces each came from)
        func kept(_ c: TimelineCut) -> [TimelineCut.Piece] { c.pieces.map { var p = $0; p.origin = nil; p.transitionOrigin = nil; return p } }
        let back = Self.cut(try JSONSerialization.jsonObject(with: data) as! [String: Any])
        #expect(kept(back) == kept(c) && back.shape == c.shape && back.texts == c.texts && back.overlays == c.overlays, "saving changed it at step \(step)")
      }
    }
  }

  // MARK: the render

  /// The chunked render keeps a chunk by where the crop is: a different path is a different chunk.
  @Test func aChunkRecordsWhereTheCropIs() throws {
    func key(_ path: String) throws -> String {
      let d = try JSONDecoder().decode(EditDocument.self, from: Data(#"{"format":{"fps":30},"pieces":[{"clip":"v","in":0,"out":2,"reframe":{"path":\#(path)}}]}"#.utf8))
      return ChunkedRender.descriptor(d, renderer: Renderer(d, media: [:]), frame: 30, graphicsKey: "")
    }
    let a = try key("[[0,100,90],[2,300,90]]")
    #expect(a == (try key("[[0,100,90],[2,300,90]]")))
    #expect(a != (try key("[[0,100,90],[2,310,90]]")))
    #expect(a.contains("reframe:200.0,90.0"))
  }

  /// A white bar crossing a dark wide clip, the crop following it into a tall edit: a single frame, the whole export
  /// and the chunked export all show the bar in the middle (and a clip without the reframe shows the centred crop).
  @Test func theFrameTheExportAndTheChunksDrawTheSame() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("va-reframe-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let clip = dir.appendingPathComponent("bar.mov")
    try await writeMovingBar(clip)                      // 320×180, 2 s: a 20 px bar from x 40 (t 0) to x 280 (t 2)
    let json = #"{"format": {"width": 90, "height": 160, "fps": 30}, "pieces": [{"clip": "c", "in": 0, "out": 2, "reframe": {"speed": 1, "path": [[0, 40, 90], [2, 280, 90]]}}]}"#
    let doc = try JSONDecoder().decode(EditDocument.self, from: Data(json.utf8))
    for t in [0.3, 1.0, 1.7] {
      let f = try await Renderer(doc, media: ["c": clip]).frame(at: t, scale: 1)
      #expect(grey(f, 45, 80) > 180, "the bar isn't in the middle at \(t)")
      #expect(grey(f, 5, 80) < 60 && grey(f, 85, 80) < 60, "more than the bar at \(t)")
    }
    let plain = try JSONDecoder().decode(EditDocument.self, from: Data(#"{"format": {"width": 90, "height": 160, "fps": 30}, "pieces": [{"clip": "c", "in": 0, "out": 2}]}"#.utf8))
    #expect(grey(try await Renderer(plain, media: ["c": clip]).frame(at: 0.3, scale: 1), 45, 80) < 60, "the centred crop showed the bar")

    var o = RenderOptions(); o.audio = false
    let whole = dir.appendingPathComponent("whole.mp4")
    _ = try await Renderer(doc, media: ["c": clip]).render(to: whole, options: o)
    let chunked = dir.appendingPathComponent("chunked.mp4")
    _ = try await ChunkedRender.render(doc, media: ["c": clip], to: chunked, chunkDir: dir.appendingPathComponent("chunks"), workers: 1)
    for file in [whole, chunked] {
      let gen = AVAssetImageGenerator(asset: AVURLAsset(url: file))
      gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
      for t in [0.3, 1.0, 1.7] {
        let f = try await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
        #expect(grey(f, 45, 80) > 160, "\(file.lastPathComponent): the bar isn't in the middle at \(t)")
        #expect(grey(f, 5, 80) < 70 && grey(f, 85, 80) < 70, "\(file.lastPathComponent): more than the bar at \(t)")
      }
    }
  }
}

extension AutoReframeTests {
  /// A reversed clip (Reverse, read from its reversed copy at the mirrored time) still follows its person: the path is on
  /// the clip's own seconds, read at the moment playing, so the bar crossing it backwards stays in the middle in a frame,
  /// the export and the chunked export; the editor's mapping agrees.
  @Test func aReversedClipFollowsThePersonBackwards() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("va-reframe-rev-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let clip = dir.appendingPathComponent("bar.mov")
    try await writeMovingBar(clip)
    let json = #"{"format": {"width": 90, "height": 160, "fps": 30}, "pieces": [{"clip": "c", "in": 0, "out": 2, "reverse": true, "reframe": {"speed": 1, "path": [[0, 40, 90], [2, 280, 90]]}}]}"#
    let doc = try JSONDecoder().decode(EditDocument.self, from: Data(json.utf8))
    #expect(abs(doc.pieces[0].source(at: 0.3) - 1.7) < 1e-9, "the reversed piece's footage at 0.3 s")
    let cut = TimelineCut(edit: try JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any], sourceLength: ["c": 2])
    let box = cut.pieces[0].shownBox(atSource: cut.pieces[0].source(at: 0.3), upright: CGSize(width: 320, height: 180), aspect: 90.0 / 160)
    #expect(abs(box.midX - (40 + 240 * 0.85)) < 1)
    for t in [0.3, 1.0, 1.7] {
      let r = Renderer(doc, media: ["c": clip]); r.reversedDir = dir
      let f = try await r.frame(at: t, scale: 1)
      #expect(grey(f, 45, 80) > 180, "the bar isn't in the middle at \(t)")
      #expect(grey(f, 5, 80) < 60 && grey(f, 85, 80) < 60, "more than the bar at \(t)")
    }
    var o = RenderOptions(); o.audio = false
    let whole = dir.appendingPathComponent("whole.mp4")
    let r = Renderer(doc, media: ["c": clip]); r.reversedDir = dir
    _ = try await r.render(to: whole, options: o)
    let gen = AVAssetImageGenerator(asset: AVURLAsset(url: whole))
    gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
    for t in [0.3, 1.0, 1.7] {
      let f = try await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
      #expect(grey(f, 45, 80) > 160, "export: the bar isn't in the middle at \(t)")
    }
  }
}

/// A fixed-seed random number generator (SplitMix64), so a failing run can be replayed.
struct ReframeSeed: RandomNumberGenerator {
  var state: UInt64
  init(_ seed: UInt64) { state = seed }
  mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var z = state
    z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
    z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
    return z ^ (z >> 31)
  }
}

/// The grey level at (x, y), y from the top.
private func grey(_ image: CGImage, _ x: Int, _ y: Int) -> Double {
  var px: [UInt8] = [0, 0, 0, 0]
  let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  ctx.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
  return (Double(px[0]) + Double(px[1]) + Double(px[2])) / 3
}

/// A 2-second 320×180 clip, dark, with a white bar 20 px wide whose middle goes from x 40 to x 280. Picture only.
private func writeMovingBar(_ url: URL) async throws {
  let w = 320, h = 180, fps = 30
  let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
  let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h])
  let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vIn, sourcePixelBufferAttributes: [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
  vIn.expectsMediaDataInRealTime = false
  writer.add(vIn)
  guard writer.startWriting() else { throw writer.error ?? RenderError("writer failed") }
  writer.startSession(atSourceTime: .zero)
  for f in 0..<(2 * fps) {
    while !vIn.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
    var pb: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
    CVPixelBufferLockBaseAddress(pb!, [])
    let row = CVPixelBufferGetBytesPerRow(pb!), base = CVPixelBufferGetBaseAddress(pb!)!.assumingMemoryBound(to: UInt8.self)
    let mid = 40 + 240 * Double(f) / Double(2 * fps)
    for y in 0..<h { for x in 0..<w { let v: UInt8 = abs(Double(x) + 0.5 - mid) <= 10 ? 250 : 15; for c in 0..<3 { base[y * row + x * 4 + c] = v }; base[y * row + x * 4 + 3] = 255 } }
    CVPixelBufferUnlockBaseAddress(pb!, [])
    guard adaptor.append(pb!, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps))) else {
      throw writer.error ?? RenderError("video append failed")
    }
  }
  vIn.markAsFinished()
  await writer.finishWriting()
  if writer.status != .completed { throw writer.error ?? RenderError("writer didn't finish") }
}
