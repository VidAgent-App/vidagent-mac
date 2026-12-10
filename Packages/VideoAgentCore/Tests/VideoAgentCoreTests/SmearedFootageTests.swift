import Testing
import Foundation
import CoreImage
import AVFoundation
@testable import VideoAgentCore

/// The preview's copy of a sped-up piece with Motion blur: each of its frames is the saved video's frame at the same
/// moment, the smear made from the footage frames it passes, where the preview's own smear stretched one footage
/// frame's movement by the speed (blocks and holes on fast frames).
@Suite(.media) struct SmearedFootageTests {
  typealias Z = MotionBlurPassingRenderTests
  static let edit: [String: Any] = ["format": ["width": Z.w, "height": Z.h, "fps": 30]]

  static func piece(_ extra: [String: Any]) -> TimelineCut.Piece {
    var p: [String: Any] = ["clip": "v", "in": 0.5, "out": 1.5, "speed": 5.0, "motionBlur": ["blur": 100.0]]
    for (k, v) in extra { p[k] = v }
    return TimelineCut(edit: ["pieces": [p]], sourceLength: ["v": 2]).pieces[0]
  }

  @Test func wantedOnlyWhereTheSaveSmearsFromTheFramesPassed() {
    #expect(SmearedFootage.wanted(Self.piece([:])))
    #expect(!SmearedFootage.wanted(Self.piece(["speed": 1.0])), "normal speed: one frame's movement, as the save")
    #expect(!SmearedFootage.wanted(Self.piece(["speed": 0.5])))
    #expect(!SmearedFootage.wanted(Self.piece(["motionBlur": ["blur": 0.0]])))
    #expect(SmearedFootage.wanted(Self.piece(["reverse": true])), "made from its reversed copy, played forwards")
    let flash: [String: Any] = ["kind": "flashin", "points": [[0, 10], [1, 0.1]], "timing": "time"]
    #expect(SmearedFootage.wanted(Self.piece(["curve": flash, "smooth": "blend"])), "a curve slowed with Smooth slow-mo and sped up: one copy")
    // a different Motion blur, speed or trim wants another copy
    let a = SmearedFootage.name(Self.piece([:]), source: "s", rotate: 0, fps: 30)
    #expect(a != SmearedFootage.name(Self.piece(["motionBlur": ["blur": 60.0]]), source: "s", rotate: 0, fps: 30))
    #expect(a != SmearedFootage.name(Self.piece(["speed": 4.0]), source: "s", rotate: 0, fps: 30))
    #expect(a != SmearedFootage.name(Self.piece([:]), source: "s", rotate: 90, fps: 30))
    let plain = SmearedFootage.name(Self.piece(["curve": flash]), source: "s", rotate: 0, fps: 30)
    #expect(plain != SmearedFootage.name(Self.piece(["curve": flash, "smooth": "blend"]), source: "s", rotate: 0, fps: 30), "Smooth slow-mo's frames are in it")
    #expect(SmearedFootage.name(Self.piece(["curve": flash, "smooth": "blend"]), source: "s", rotate: 0, fps: 30)
            != SmearedFootage.name(Self.piece(["curve": flash, "smooth": "flow"]), source: "s", rotate: 0, fps: 30))
    // different phases within an edit frame get distinct cache keys; the same alignment shares a copy
    let p05 = SmearedFootage.phase(from: 0.05, fps: 30)
    let p105 = SmearedFootage.phase(from: 1.05, fps: 30)
    let p034 = SmearedFootage.phase(from: 0.034, fps: 30)
    let p033 = SmearedFootage.phase(from: 0.033, fps: 30)
    #expect(a != SmearedFootage.name(Self.piece([:]), source: "s", rotate: 0, fps: 30, phase: p05))
    #expect(SmearedFootage.name(Self.piece([:]), source: "s", rotate: 0, fps: 30, phase: p05)
            == SmearedFootage.name(Self.piece([:]), source: "s", rotate: 0, fps: 30, phase: p105), "same alignment shares a copy")
    #expect(SmearedFootage.name(Self.piece([:]), source: "s", rotate: 0, fps: 30, phase: p05)
            != SmearedFootage.name(Self.piece([:]), source: "s", rotate: 0, fps: 30, phase: p034))
    #expect(SmearedFootage.name(Self.piece([:]), source: "s", rotate: 0, fps: 30, phase: p034)
            != SmearedFootage.name(Self.piece([:]), source: "s", rotate: 0, fps: 30, phase: p033))
    #expect(a == SmearedFootage.name(Self.piece([:]), source: "s", rotate: 0, fps: 30, phase: SmearedFootage.phase(from: 0.1 + 0.1 + 0.1, fps: 30)))
  }

  /// Phase calculation and frame planning for on-frame, between-frame, near-boundary and ultra-short pieces.
  @Test func phaseAndPlanAlignWithEditFrames() {
    // on-frame starts (including floating-point sums like 0.1 + 0.1 + 0.1) have phase 0
    #expect(SmearedFootage.phase(from: 0, fps: 30) == 0)
    #expect(SmearedFootage.phase(from: 0.1, fps: 30) == 0)
    #expect(SmearedFootage.phase(from: 1.0 / 30, fps: 30) == 0)
    #expect(SmearedFootage.phase(from: 0.1 + 0.1 + 0.1, fps: 30) == 0)
    // between-frame starts at 30, 24 and 60 fps
    #expect(abs(SmearedFootage.phase(from: 0.05, fps: 30) - 0.5 / 30) < 1e-9)
    #expect(abs(SmearedFootage.phase(from: 0.034, fps: 30) - (2.0 / 30 - 0.034)) < 1e-9)
    #expect(abs(SmearedFootage.phase(from: 0.033, fps: 30) - (1.0 / 30 - 0.033)) < 1e-9)
    #expect(abs(SmearedFootage.phase(from: 0.025, fps: 24) - (1.0 / 24 - 0.025)) < 1e-9)
    #expect(abs(SmearedFootage.phase(from: 0.025, fps: 60) - 0.5 / 60) < 1e-9)

    let p = Self.piece([:])   // length 0.2 s (0.5..1.5 at 5x)
    for from in [0.0, 0.033, 0.05, 0.034] {
      let ph = SmearedFootage.phase(from: from, fps: 30)
      let plan = SmearedFootage.plan(p, fps: 30, phase: ph)
      #expect(plan.count == 6, "from=\(from): \(plan.count) edit frames in 0.2 s")
      #expect(plan[0].at == 0)
      for k in plan.indices {
        let expectedT = ph + Double(k) / 30
        #expect(abs(plan[k].t - expectedT) < 1e-9)
        #expect(abs(plan[k].source - p.source(at: expectedT)) < 1e-9)
        // each edit frame t lands strictly inside frame k's [at_k, at_{k+1}) window with ~half-frame margin
        #expect(plan[k].at <= plan[k].t + 1e-9)
        if k + 1 < plan.count {
          #expect(plan[k + 1].at > plan[k].at)
          #expect(abs((plan[k + 1].at - plan[k].t) - 0.5 / 30) < 1e-9)
        }
      }
    }
    // an ultra-short piece shorter than phase still yields at least one valid frame
    let tiny = Self.piece(["in": 0.5, "out": 0.55, "speed": 5.0])   // length 0.01 s
    let tinyPlan = SmearedFootage.plan(tiny, fps: 30, phase: 0.025)
    #expect(tinyPlan.count == 1 && tinyPlan[0].at == 0 && abs(tinyPlan[0].t - tiny.length) < 1e-9)
  }

  /// A reversed piece played forwards through its reversed copy shows the copy's frame at each moment that the piece
  /// shows, at the same speed (a curve's too).
  @Test func aReversedPieceForwardsThroughItsCopy() {
    let flash: [String: Any] = ["kind": "flashin", "points": [[0, 10], [1, 0.1]], "timing": "time"]
    for extra in [["reverse": true] as [String: Any], ["reverse": true, "curve": flash]] {
      let p = Self.piece(extra), copy = ReversedFootage.Copy(key: "r", from: 0.4, to: 1.6)
      let q = SmearedFootage.forward(p, copy: copy)
      #expect(!q.reversed)
      for k in 0...10 {
        let t = p.length * Double(k) / 10
        #expect(abs(q.source(at: t) - copy.time(p.source(at: t))) < 1e-9, "at \(t)")
        #expect(abs(q.speed(atSource: q.source(at: t)) - p.speed(atSource: p.source(at: t))) < 1e-9, "speed at \(t)")
      }
      #expect(abs(q.length - p.length) < 1e-9)
    }
    let ahead = Self.piece([:])
    #expect(SmearedFootage.forward(ahead, copy: ReversedFootage.Copy(key: "r", from: 0, to: 2)).a == ahead.a, "a piece played forwards as it is")
  }

  @Test func uprightTurnsAndComesBack() {
    // a portrait iPhone clip stored landscape (a quarter turn), 320 by 180 stored
    let turn = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 180, ty: 0)
    let (up, size) = SmearedFootage.upright(size: CGSize(width: 320, height: 180), transform: turn, rotate: 0)
    #expect(size == CGSize(width: 180, height: 320))
    #expect(CGRect(x: 0, y: 0, width: 320, height: 180).applying(up) == CGRect(x: 0, y: 0, width: 180, height: 320))
    #expect(CGRect(x: 0, y: 0, width: 180, height: 320).applying(up.inverted()) == CGRect(x: 0, y: 0, width: 320, height: 180))
    let (none, same) = SmearedFootage.upright(size: CGSize(width: 180, height: 320), transform: .identity, rotate: 0)
    #expect(none == .identity && same == CGSize(width: 180, height: 320))
  }

  /// The copy's frame against the saved video's at the same moment, round the subject where the smear is.
  @Test(.slow) func aCopysFrameIsTheSavedVideos() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("mb-smeared-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let clip = root.appendingPathComponent("v.mov")
    try await Z.writeClip(clip, frames: 60)
    var e = Self.edit
    e["pieces"] = [["clip": "v", "in": 0.5, "out": 1.5, "speed": 5.0, "motionBlur": ["blur": 100.0]] as [String: Any]]
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: e))
    var o = RenderOptions(); o.audio = false
    let saved = root.appendingPathComponent("saved.mp4")
    _ = try await Renderer(doc, media: ["v": clip]).render(to: saved, options: o)

    let p = Self.piece([:])
    try await MotionFields.make(clip, times: SmearedFootage.fieldTimes(p, fps: 30))
    let copy = root.appendingPathComponent("copy.mov")
    var said: [Double] = []
    try await SmearedFootage.make(p, file: clip, rotate: 0, fps: 30, to: copy) { said.append($0) }
    #expect(said.last == 1)
    let asset = AVURLAsset(url: copy)
    let seconds = try await asset.load(.duration).seconds
    #expect(abs(seconds - p.length) < 0.05, "as long as the piece on the timeline: \(seconds)")

    // the ground well round her, where the smear is (her middle barely moves either way); and the stretched smear of one
    // footage frame for the same frame, as the preview drew it before
    func ring(_ a: [Int], _ b: [Int]) -> Double {
      var d = 0.0, n = 0
      for y in 0..<Z.h { for x in 0..<Z.w where (60.0...85.0).contains(hypot(Double(x) - 90, Double(y) - 160)) {
        d += Double(abs(a[y * Z.w + x] - b[y * Z.w + x])); n += 1
      } }
      return d / Double(n) / 255
    }
    var worst = 0.0
    for n in [1, 3, 5] {
      let s = try await Z.grid(saved, n), c = try await Z.grid(copy, n)
      let d = ring(s, c)
      print("copy frame \(n) against the saved video's, round her: \(d)")
      worst = max(worst, d)
    }
    #expect(worst < 0.01, "the copy's smear is the saved video's: \(worst)")
  }

  /// At 50x, 50 footage frames pass a frame of the video and its smear reaches 21 of them: the ones in between are read
  /// past, not kept (memory), and each copy frame is still the save's smear: compared with the single frame
  /// (Renderer.frame(at:)), which `MotionBlurPassingRenderTests.aSaveFasterThan30xSmearsAsItsSingleFrame` ties to the
  /// saved video past 30x.
  @Test(.slow) func aVeryFastCopysFrameIsTheSaveSmear() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("mb-smeared-fast-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let clip = root.appendingPathComponent("v.mov")
    try await Z.writeClip(clip, frames: 300, step: 0.1)   // (0.3 % a frame: 15 % a frame of the video, as the 5x test)
    var e = Self.edit
    e["pieces"] = [["clip": "v", "in": 0.0, "out": 9.9, "speed": 50.0, "motionBlur": ["blur": 100.0]] as [String: Any]]
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: e))
    let p = TimelineCut(edit: ["pieces": [["clip": "v", "in": 0.0, "out": 9.9, "speed": 50.0, "motionBlur": ["blur": 100.0]]]], sourceLength: ["v": 10]).pieces[0]
    try await MotionFields.make(clip, times: SmearedFootage.fieldTimes(p, fps: 30))
    let copy = root.appendingPathComponent("copy.mov")
    try await SmearedFootage.make(p, file: clip, rotate: 0, fps: 30, to: copy)
    var worst = 0.0
    for n in [1, 3, 5] {
      let c = try await Z.grid(copy, n)
      let still = try await Renderer(doc, media: ["v": clip]).frame(at: Double(n) / 30, scale: 1)
      let sv = Z.sampled(still)
      var d = 0.0, k = 0
      for y in 0..<Z.h { for x in 0..<Z.w where (60.0...85.0).contains(hypot(Double(x) - 90, Double(y) - 160)) {
        d += Double(abs(sv[y * Z.w + x] - c[y * Z.w + x])); k += 1
      } }
      d /= Double(k) * 255
      print("50x copy frame \(n) against the single frame, round her: \(d)")
      worst = max(worst, d)
    }
    #expect(worst < 0.01, "the copy's smear is the save's at 50x: \(worst)")
  }

  /// The copy's frames against the saved video's at the same moments, round the subject, for an edit of `pieces` (one
  /// piece) over the zoom clip, made from `source(media)` (the piece as the copy is made from it, and its file).
  static func compare(_ name: String, _ piece: [String: Any], frames: [Int], reversed: Bool = false, footage: (frames: Int, step: Double, fps: Int, units: Int?, half: Bool) = (60, 1, 30, nil, false)) async throws -> Double {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("mb-smeared-\(name)-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let clip = root.appendingPathComponent("v.mov")
    let started = Date()
    try await Z.writeClip(clip, frames: footage.frames, step: footage.step, fps: footage.fps, units: footage.units, half: footage.half)
    var e = Self.edit
    // (a half-size clip is saved at its own size, as the copy is made at it: the two compared without resampling)
    if footage.half { e["format"] = ["width": Z.w / 2, "height": Z.h / 2, "fps": 30] }
    e["pieces"] = [piece]
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: e))
    // (a reversed piece's copy of its footage, as the editor and the save make it)
    let media = reversed ? try await ReversedFootage.prepare(doc, media: ["v": clip], dir: root) : ["v": clip]
    var o = RenderOptions(); o.audio = false
    let saved = root.appendingPathComponent("saved.mp4")
    _ = try await Renderer(doc, media: media).render(to: saved, options: o)
    let saveDone = Date()
    let p = TimelineCut(edit: ["pieces": [piece]], sourceLength: ["v": 2]).pieces[0]
    let f = try #require(MotionBlurs.footage(clip: "v", a: p.a, b: p.b, reversed: p.reversed, media: media))
    let q = SmearedFootage.forward(p, copy: f.copy)
    try await MotionFields.make(f.url, times: SmearedFootage.fieldTimes(q, fps: 30))
    let copy = root.appendingPathComponent("copy.mov")
    try await SmearedFootage.make(q, file: f.url, rotate: 0, fps: 30, to: copy)
    print("\(name): saved in \(Int(saveDone.timeIntervalSince(started))) s, copy in \(Int(Date().timeIntervalSince(saveDone))) s")
    var worst = 0.0
    for n in frames {
      let a = try await Z.grid(saved, n), b = try await Z.grid(copy, n)
      var d = 0.0, k = 0
      for y in 0..<Z.h { for x in 0..<Z.w where (60.0...85.0).contains(hypot(Double(x) - 90, Double(y) - 160)) {
        d += Double(abs(a[y * Z.w + x] - b[y * Z.w + x])); k += 1
      } }
      d /= Double(k) * 255
      print("\(name) copy frame \(n) against the saved video's, round her: \(d)")
      worst = max(worst, d)
    }
    return worst
  }

  /// A curve sped up then slowed with Smooth slow-mo (Flash in): one copy, its fast frames smeared from the
  /// frames passed and its slowed frames made between the footage's, each as the saved video has it.
  @Test(.slow) func aCurveSlowedAndSpedUpIsTheSavedVideos() async throws {
    let flash: [String: Any] = ["kind": "flashin", "points": [[0, 10], [1, 0.1]], "timing": "time"]
    // (a second of footage, 30 frames: its fast start and its slowed end, kept short so it runs in seconds)
    let p: [String: Any] = ["clip": "v", "in": 0.0, "out": 0.95, "curve": flash, "smooth": "blend", "motionBlur": ["blur": 100.0]]
    let length = TimelineCut(edit: ["pieces": [p]], sourceLength: ["v": 1]).pieces[0].length
    let last = Int((length * 30).rounded(.down)) - 2
    let worst = try await Self.compare("curve", p, frames: [1, last / 2, last], footage: (30, 2, 30, nil, true))
    #expect(worst < 0.01, "the copy is the saved video along the curve: \(worst)")
  }

  /// The same on 240 fps footage, where the frame showing is several footage frames past a slowed frame's time: its two
  /// frames either side are still kept for it. The clip's frames are 240 a second in a file timed in 600ths, so they
  /// fall 2 and 3 units apart by turns, as such footage does: the copy keeps every frame
  /// the save's smear reaches even where the frame showing's gap is the wider one (it read past the oldest three before,
  /// on the runs where that frame's gap was 0.005 and the last one read 0.0033: 0.010 to 0.013 off the saved video's).
  @Test(.slow) func aCurveOnHighFrameRateFootageIsTheSavedVideos() async throws {
    let flash: [String: Any] = ["kind": "flashin", "points": [[0, 10], [1, 0.1]], "timing": "time"]
    let p: [String: Any] = ["clip": "v", "in": 0.0, "out": 0.95, "curve": flash, "smooth": "blend", "motionBlur": ["blur": 100.0]]
    let length = TimelineCut(edit: ["pieces": [p]], sourceLength: ["v": 1]).pieces[0].length
    let last = Int((length * 30).rounded(.down)) - 1
    // (240 frames at 240 fps, a second at half size, the zoom a quarter as fast a frame as the 30 fps clip's: the same
    // movement a second; every frame of the video compared, so whichever falls on a wide gap is in it. Half a second left
    // only two frames, neither on one, and missed the old copy's gap)
    let worst = try await Self.compare("curve-240", p, frames: Array(0...last), footage: (240, 0.25, 240, 600, true))
    #expect(worst < 0.004, "the copy is the saved video along the curve on 240 fps footage: \(worst)")
  }

  /// A reversed sped-up piece: its copy made from its reversed copy, played forwards, is the saved video's.
  @Test(.slow) func aReversedCopysFrameIsTheSavedVideos() async throws {
    let p: [String: Any] = ["clip": "v", "in": 0.5, "out": 1.5, "speed": 5.0, "reverse": true, "motionBlur": ["blur": 100.0]]
    let worst = try await Self.compare("reversed", p, frames: [1, 3, 5], reversed: true)
    #expect(worst < 0.01, "the reversed piece's copy is the saved video's: \(worst)")
  }

  /// A piece or overlay starting between two of the edit's frames (not on a multiple of 1/fps): the saved video samples
  /// it at `n/fps - from` (`phase + k/fps`), so a copy made with `from`'s phase matches the saved video's frames both
  /// when read directly (an overlay player seeking to `t - from`) and when placed into an `AVMutableComposition` at
  /// `from` (the main-track preview), even near a frame edge (`0.034`) where timescale-600 rounding lands on `1/30`.
  @Test(.slow) func aPieceOrOverlayStartingBetweenFramesMatchesTheSavedVideo() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("mb-smeared-phase-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let clip = root.appendingPathComponent("v.mov")
    try await Z.writeClip(clip, frames: 60, half: true)
    let halfEdit: [String: Any] = ["format": ["width": Z.w / 2, "height": Z.h / 2, "fps": 30]]

    func ring(_ a: [Int], _ b: [Int]) -> Double {
      var d = 0.0, k = 0
      for y in 0..<Z.h { for x in 0..<Z.w where (60.0...85.0).contains(hypot(Double(x) - 90, Double(y) - 160)) {
        d += Double(abs(a[y * Z.w + x] - b[y * Z.w + x])); k += 1
      } }
      return d / Double(k) / 255
    }
    func copyGrid(_ asset: AVAsset, at seconds: Double, rotate: Int = 0) async throws -> [Int] {
      let g = AVAssetImageGenerator(asset: asset)
      g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
      var img = try await g.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
      if rotate != 0 {
        let orient: CGImagePropertyOrientation = rotate == 90 ? .right : rotate == 180 ? .down : rotate == 270 ? .left : .up
        let ci = CIImage(cgImage: img).oriented(orient)
        img = PictureColor.context.createCGImage(ci, from: ci.extent)!
      }
      return Z.sampled(img)
    }

    // Two off-frame starts at 30 fps: halfway between frames (0.05 = 1.5/30) and just past frame 1 (0.034 = 1.02/30,
    // nearly a full output frame of phase where timescale-600 rounding lands right on 1/30).
    for from in [0.05, 0.034] {
      let blurred: [String: Any] = ["clip": "v", "in": 0.5, "out": 1.5, "speed": 5.0, "motionBlur": ["blur": 100.0]]
      var mainEdit = halfEdit
      mainEdit["pieces"] = [["clip": "v", "in": 0.0, "out": from] as [String: Any], blurred]
      var overEdit = halfEdit
      overEdit["pieces"] = [["clip": "v", "in": 0.0, "out": 1.0] as [String: Any]]
      overEdit["clipOverlays"] = [blurred.merging(["from": from, "x": 0.5, "y": 0.5, "size": 1.0]) { a, _ in a }]

      var o = RenderOptions(); o.audio = false
      let mainSaved = root.appendingPathComponent("main-\(from).mp4")
      let overSaved = root.appendingPathComponent("over-\(from).mp4")
      let mainDoc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: mainEdit))
      let overDoc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: overEdit))
      _ = try await Renderer(mainDoc, media: ["v": clip]).render(to: mainSaved, options: o)
      _ = try await Renderer(overDoc, media: ["v": clip]).render(to: overSaved, options: o)

      let p = Self.piece([:]), phase = SmearedFootage.phase(from: from, fps: 30)
      try await MotionFields.make(clip, times: SmearedFootage.fieldTimes(p, fps: 30, phase: phase))
      let copy = root.appendingPathComponent("copy-\(from).mov")
      try await SmearedFootage.make(p, file: clip, rotate: 0, fps: 30, phase: phase, to: copy)
      let copyAsset = AVURLAsset(url: copy)
      let copySeconds = try await copyAsset.load(.duration).seconds
      #expect(copySeconds >= p.length - 1e-3, "copy covers piece length at from=\(from): \(copySeconds)")

      // also verify placement in an AVMutableComposition at CMTime(seconds: from, preferredTimescale: 600),
      // as TimelinePreview.build inserts a piece's smeared copy
      let comp = AVMutableComposition()
      let compTrack = try #require(comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid))
      let copyTrack = try #require(try await copyAsset.loadTracks(withMediaType: .video).first)
      let at = CMTime(seconds: from, preferredTimescale: 600), len = CMTime(seconds: p.length, preferredTimescale: 600)
      compTrack.insertEmptyTimeRange(CMTimeRange(start: .zero, duration: at))
      try compTrack.insertTimeRange(CMTimeRange(start: .zero, duration: len), of: copyTrack, at: at)

      var worstMain = 0.0, worstComp = 0.0, worstOver = 0.0
      for n in [2, 4, 6] {
        let t = Double(n) / 30, local = t - from
        let direct = try await copyGrid(copyAsset, at: local)
        let composed = try await copyGrid(comp, at: t)
        let ms = try await Z.grid(mainSaved, n), os = try await Z.grid(overSaved, n)
        let dm = ring(ms, direct), dc = ring(ms, composed), dv = ring(os, direct)
        print("from=\(from) frame \(n) (local=\(local)): main=\(dm) comp=\(dc) overlay=\(dv)")
        worstMain = max(worstMain, dm); worstComp = max(worstComp, dc); worstOver = max(worstOver, dv)
      }
      // (without the phase: 0.108 at from=0.05 and 0.156 at from=0.034)
      #expect(worstMain < 0.01, "main piece at from=\(from) matches saved video: \(worstMain)")
      #expect(worstComp < 0.01, "composed main piece at from=\(from) matches saved video: \(worstComp)")
      #expect(worstOver < 0.01, "overlay at from=\(from) matches saved video: \(worstOver)")
    }

    // Reversed, curved (with Smooth slow-mo) and turned (180°) pieces starting between frames (from = 0.04 = 1.2/30,
    // phase = 0.8/30: away from the 0.5-frame tie where 5x + half-frame lands on an exact integer 30 fps frame edge)
    let from = 0.04, phase = SmearedFootage.phase(from: from, fps: 30)
    let flash: [String: Any] = ["kind": "flashin", "points": [[0, 10], [1, 0.1]], "timing": "time"]
    let curvePiece: [String: Any] = ["clip": "v", "in": 0.0, "out": 0.95, "curve": flash, "smooth": "blend", "motionBlur": ["blur": 100.0]]
    let curveLen = TimelineCut(edit: ["pieces": [curvePiece]], sourceLength: ["v": 2]).pieces[0].length
    let curveLast = Int(((from + curveLen) * 30).rounded(.down)) - 1
    let variants: [(label: String, piece: [String: Any], reversed: Bool, rotate: Int, frames: [Int])] = [
      ("reversed", ["clip": "v", "in": 0.5, "out": 1.5, "speed": 5.0, "reverse": true, "motionBlur": ["blur": 100.0]], true, 0, [2, 4, 6]),
      ("curve", curvePiece, false, 0, [2, (2 + curveLast) / 2, curveLast]),
      ("turned", ["clip": "v", "in": 0.5, "out": 1.5, "speed": 5.0, "motionBlur": ["blur": 100.0]], false, 180, [2, 4, 6]),
    ]
    for v in variants {
      var e = halfEdit
      e["pieces"] = [["clip": "v", "in": 0.0, "out": from] as [String: Any], v.piece]
      if v.rotate != 0 { e["clips"] = ["v": ["rotate": v.rotate]] }
      let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: e))
      let media = v.reversed ? try await ReversedFootage.prepare(doc, media: ["v": clip], dir: root) : ["v": clip]
      var o = RenderOptions(); o.audio = false
      let saved = root.appendingPathComponent("saved-\(v.label).mp4")
      _ = try await Renderer(doc, media: media).render(to: saved, options: o)

      let p = TimelineCut(edit: ["pieces": [v.piece]], sourceLength: ["v": 2]).pieces[0]
      let f = try #require(MotionBlurs.footage(clip: "v", a: p.a, b: p.b, reversed: p.reversed, media: media))
      let q = SmearedFootage.forward(p, copy: f.copy)
      try await MotionFields.make(f.url, rotate: v.rotate, times: SmearedFootage.fieldTimes(q, fps: 30, phase: phase))
      let copy = root.appendingPathComponent("copy-\(v.label).mov")
      try await SmearedFootage.make(q, file: f.url, rotate: v.rotate, fps: 30, phase: phase, to: copy)
      let copyAsset = AVURLAsset(url: copy)
      var worst = 0.0
      for n in v.frames {
        let c = try await copyGrid(copyAsset, at: Double(n) / 30 - from, rotate: v.rotate)
        let d = ring(try await Z.grid(saved, n), c)
        print("between-frames \(v.label) frame \(n): \(d)")
        worst = max(worst, d)
      }
      #expect(worst < 0.01, "between-frames \(v.label) matches saved video: \(worst)")
    }
  }

  /// No copy from footage whose movement isn't worked out: never a sharp copy kept as if it were smeared.
  @Test(.slow) func noCopyWithoutTheMovement() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("mb-smeared-none-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let clip = root.appendingPathComponent("v.mov")
    try await Z.writeClip(clip, frames: 60)
    let copy = root.appendingPathComponent("copy.mov")
    await #expect(throws: (any Error).self) { try await SmearedFootage.make(Self.piece([:]), file: clip, rotate: 0, fps: 30, to: copy) }
    #expect(!FileManager.default.fileExists(atPath: copy.path))
  }

  /// At a continuous split (the next piece continuing from `p.out` on the same forward footage), the frame at `p.out`
  /// wasn't trimmed off, so `Renderer` (`framePick.before == nil`) and `SmearedFootage(..., continuesAtEnd: true)` both
  /// show it on the piece's last frame; at a real cut (`continuesAtEnd: false`), both stay strictly before `p.out`.
  @Test(.slow) func aSplitCopysLastFrameMatchesTheSavedVideoAndACutStaysBeforeOut() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("mb-smeared-split-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let clip = root.appendingPathComponent("v.mov")
    try await Z.writeClip(clip, frames: 60, step: 2.0, half: true)
    let halfEdit: [String: Any] = ["format": ["width": Z.w / 2, "height": Z.h / 2, "fps": 30]]

    // Piece 0: in 0.295, out 0.600 at 3x -> length 0.10167 s (4 edit frames: k = 0, 1, 2, 3).
    // At k = 3 (t = 3/30 = 0.100 s), source = 0.595 s and source + 0.5/30 = 0.6117 s >= 0.600 s (footage frame 18).
    let first: [String: Any] = ["clip": "v", "in": 0.295, "out": 0.600, "speed": 3.0, "motionBlur": ["blur": 100.0]]
    let contNext: [String: Any] = ["clip": "v", "in": 0.600, "out": 1.200, "speed": 3.0, "motionBlur": ["blur": 100.0]]
    let cutNext: [String: Any] = ["clip": "v", "in": 0.900, "out": 1.500, "speed": 3.0, "motionBlur": ["blur": 100.0]]
    let p = TimelineCut(edit: ["pieces": [first]], sourceLength: ["v": 2]).pieces[0]

    #expect(SmearedFootage.name(p, source: "s", rotate: 0, fps: 30, continuesAtEnd: false)
            != SmearedFootage.name(p, source: "s", rotate: 0, fps: 30, continuesAtEnd: true),
            "a split and a cut get distinct cache names")

    func ring(_ a: [Int], _ b: [Int]) -> Double {
      var d = 0.0, k = 0
      for y in 0..<Z.h { for x in 0..<Z.w where (60.0...85.0).contains(hypot(Double(x) - 90, Double(y) - 160)) {
        d += Double(abs(a[y * Z.w + x] - b[y * Z.w + x])); k += 1
      } }
      return d / Double(k) / 255
    }

    for (label, next, cont) in [("split", contNext, true), ("cut", cutNext, false)] {
      var e = halfEdit
      e["pieces"] = [first, next]
      let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: e))
      var o = RenderOptions(); o.audio = false
      let saved = root.appendingPathComponent("saved-\(label).mp4")
      let renderer = Renderer(doc, media: ["v": clip])
      _ = try await renderer.render(to: saved, options: o)
      let single = try await renderer.frame(at: 3.0 / 30, scale: 1)

      try await MotionFields.make(clip, times: SmearedFootage.fieldTimes(p, fps: 30, continuesAtEnd: cont))
      let copy = root.appendingPathComponent("copy-\(label).mov")
      try await SmearedFootage.make(p, file: clip, rotate: 0, fps: 30, continuesAtEnd: cont, to: copy)

      let sGrid = try await Z.grid(saved, 3)
      let cGrid = try await Z.grid(copy, 3)
      let fGrid = Z.sampled(single)
      let dCopy = ring(sGrid, cGrid)
      let dSingle = ring(sGrid, fGrid)
      #expect(dCopy < 0.01, "\(label) copy frame 3 matches saved video: \(dCopy)")
      #expect(dSingle < 0.01, "\(label) single frame 3 matches saved video: \(dSingle)")
    }
  }
}
