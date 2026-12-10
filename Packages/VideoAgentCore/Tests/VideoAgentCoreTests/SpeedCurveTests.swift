import Testing
import Foundation
import AVFoundation
import CoreVideo
@testable import VideoAgentCore

/// Speed › Curve: a piece's speed changing along it. The mapping between the timeline and the footage, a split's
/// halves, the sound warped along the curve (pitch kept or following), and whole and chunked renders in which every
/// frame and every click of the footage lands where the curve puts it.
@Suite(.serialized, .media) struct SpeedCurveTests {   // (one at a time: with the rest of the suite reading media at once, too many readers block each other)
  static let sr = 48_000.0
  /// A preset as this app first made it: its own points, timed along the footage; what an edit saved then holds.
  static func first(_ kind: String) -> SpeedCurve { SpeedCurve(kind: kind, points: SpeedCurve.firstPresets[kind]!) }

  @Test(arguments: SpeedCurve.presets.map(\.kind))
  func theMappingGoesBothWaysAndMatchesTheIntegral(kind: String) throws {
    let c = try #require(SpeedCurve.preset(kind)), span = 3.0
    // the length is ∫ ds / v, summed finely
    var sum = 0.0
    let n = 200_000
    for i in 0..<n { let s = (Double(i) + 0.5) / Double(n) * span; sum += span / Double(n) / c.speed(atSource: s, span: span) }
    #expect(abs(c.length(span: span) - sum) < 1e-4, "\(kind): \(c.length(span: span)) vs \(sum)")
    for s in stride(from: 0.0, through: span, by: 0.07) {
      #expect(abs(c.source(at: c.timeline(of: s, span: span), span: span) - s) < 1e-9)
    }
    let map = c.mapper(span: span)
    for t in stride(from: 0.0, through: c.length(span: span), by: 0.05) { #expect(abs(map(t).s - c.source(at: t, span: span)) < 1e-9) }
  }

  @Test func aSplitCurvePlaysAsTheWholeOne() throws {
    let c = try #require(SpeedCurve.preset("hero")), span = 3.0, cut = 1.234
    let left = c.restricted(0, cut / span), right = c.restricted(cut / span, 1)
    #expect(abs(left.length(span: cut) + right.length(span: span - cut) - c.length(span: span)) < 1e-9)
    let at = c.timeline(of: cut, span: span)
    for t in stride(from: 0.0, to: c.length(span: span), by: 0.03) {
      let whole = c.source(at: t, span: span)
      let halves = t < at ? left.source(at: t, span: cut) : cut + right.source(at: t - at, span: span - cut)
      #expect(abs(whole - halves) < 1e-9, "at \(t)")
    }
  }

  @Test func theEditAndTheTimelineEditorTimeACurvedPiece() throws {
    let doc = try JSONDecoder().decode(EditDocument.self, from: Data(#"""
      {"pieces":[{"clip":"a","in":1,"out":4,"speed":1.7,"curve":{"kind":"bullet","points":[[0,4],[0.25,4],[0.38,0.25],[0.62,0.25],[0.75,4],[1,4]]}}]}
      """#.utf8))
    let old = Self.first("bullet")
    #expect(abs(doc.duration - old.length(span: 3)) < 1e-9 && doc.pieces[0].curve?.timing == nil)
    #expect(abs(doc.pieces[0].source(at: 0.1) - 1.4) < 1e-9)             // 4x at the start
    #expect(doc.pieces[0].slowed && !doc.pieces[0].normalSpeed)
    // The timeline editor: Curve sets it, a split keeps each half's part, saving writes it with the average speed
    let c = try #require(SpeedCurve.preset("bullet"))
    var cut = TimelineCut(edit: ["pieces": [["clip": "a", "in": 1.0, "out": 4.0], ["clip": "b", "in": 0.0, "out": 2.0]]])
    cut.setCurve(0, "bullet")
    #expect(abs(cut.pieces[0].length - c.length(span: 3)) < 1e-9 && cut.pieces[0].curve?.timing == SpeedCurve.evenTime)
    let whole = cut.pieces[0].length
    let out = cut.apply(to: ["pieces": [["clip": "a", "in": 1.0, "out": 4.0], ["clip": "b", "in": 0.0, "out": 2.0]]])
    let saved = (out["pieces"] as! [[String: Any]])[0]
    #expect((saved["curve"] as? [String: Any])?["kind"] as? String == "bullet")
    #expect((saved["curve"] as? [String: Any])?["timing"] as? String == "time")
    #expect(abs((saved["speed"] as? Double ?? 0) - 3 / whole) < 1e-9)
    var back = TimelineCut(edit: out)
    #expect(back.pieces[0].curve?.kind == "bullet")
    let didSplit = back.split(at: whole * 0.4)
    #expect(didSplit)
    #expect(abs(back.pieces[0].length + back.pieces[1].length - whole) < 0.002)
    #expect(back.pieces[0].curve != nil && back.pieces[1].curve != nil)
    // None: back to normal speed
    cut.setCurve(0, nil)
    #expect(cut.pieces[0].curve == nil && cut.pieces[0].speed == 1 && cut.pieces[0].length == 3)
    // Normal's speed replaces a curve
    cut.setCurve(0, "hero")
    cut.setSpeed(0, 2)
    #expect(cut.pieces[0].curve == nil && cut.pieces[0].length == 1.5)
  }

  /// Dragging a curved clip's edge: the trim keeps every remaining frame's timing (the curve cut to the footage left,
  /// CustomCurveTests), so a timeline distance is footage through the curve (Piece.footage(atTimeline:)), and the edge
  /// stays under the finger.
  @Test func aCurvedClipsEdgeFollowsTheDrag() {
    var cut = TimelineCut(edit: ["pieces": [["clip": "a", "in": 5.0, "out": 15.0]]], sourceLength: ["a": 60])
    cut.setCurve(0, curve: Self.first("bullet"))
    let before = cut.pieces[0].length, p = cut.pieces[0]
    #expect(abs(before - 12.772) < 0.01)
    cut.trimEnd(0, to: p.footage(atTimeline: p.length + 1))           // the right edge dragged 1 s out
    #expect(abs(cut.pieces[0].length - (before + 1)) < 0.005, "\(cut.pieces[0].length)")
    let q = cut.pieces[0], was = q.length
    cut.trimStart(0, to: q.footage(atTimeline: 0.5))                  // the left edge dragged 0.5 s in
    #expect(abs(cut.pieces[0].length - (was - 0.5)) < 0.005, "\(cut.pieces[0].length)")
  }

  /// The preview's captions on a curved clip: each moment of a caption (its end, its words) goes through the curve,
  /// not one factor taken where it starts.
  @Test func previewCaptionsFollowTheCurve() throws {
    let edit: [String: Any] = ["pieces": [["clip": "a", "in": 0.0, "out": 3.0]]]
    let opened = TimelineCut(edit: edit)
    var cut = opened
    cut.setCurve(0, "bullet")
    let motion: [String: Any] = ["items": [["type": "caption", "id": "c", "start": 0.0, "duration": 3.0,
                                            "fields": ["words": [["w": "one", "a": 0.0, "b": 1.5], ["w": "two", "a": 1.5, "b": 3.0]]]]]]
    let items = try #require(cut.captionMotion(motion, from: opened)?["items"] as? [[String: Any]])
    let c = try #require(SpeedCurve.preset("bullet"))
    #expect(abs((items[0]["duration"] as? Double ?? 0) - c.length(span: 3)) < 0.002, "\(items[0]["duration"] ?? "")")
    let words = (items[0]["fields"] as! [String: Any])["words"] as! [[String: Any]]
    #expect(abs((words[0]["b"] as? Double ?? 0) - c.timeline(of: 1.5, span: 3)) < 0.002)
    #expect(abs((words[1]["b"] as? Double ?? 0) - c.length(span: 3)) < 0.002)
  }

  /// Custom removal's brush on a curved clip: a stroke painted at a timeline moment belongs to the footage frame the
  /// curve shows then: 10 s under Bullet, 0.5 s in, is footage second 2.
  @Test func aBrushStrokeLandsOnTheFootageTheCurveShows() {
    var cut = TimelineCut(edit: ["pieces": [["clip": "x", "in": 0.0, "out": 4.0], ["clip": "a", "in": 0.0, "out": 10.0]]])
    cut.setCurve(1, curve: Self.first("bullet"))
    #expect(cut.footageTime(1, at: 4.5) == 2)
    #expect(abs(cut.footageTime(1, at: 4 + 4) - cut.pieces[1].source(at: 4)) < 0.0006)
    cut.setCurve(1, nil); cut.setSpeed(1, 2)
    #expect(cut.footageTime(1, at: 4.5) == 1)
  }

  /// Trimming a short curved clip keeps its footage inside the clip: 0.3 s of footage under
  /// Bullet lasts 0.383 s, so its least footage is the shortest length at its average speed, not at its top speed,
  /// and neither edge leaves the footage, even for a clip that already spans all of it.
  @Test func trimmingAShortCurvedClipStaysInsideItsFootage() {
    var cut = TimelineCut(edit: ["pieces": [["clip": "a", "in": 0.0, "out": 0.3]]], sourceLength: ["a": 0.3])
    cut.setCurve(0, curve: Self.first("bullet"))
    #expect(abs(cut.pieces[0].length - 0.383) < 0.001)
    cut.trimStart(0, to: 0)
    #expect(cut.pieces[0].a == 0 && cut.pieces[0].b == 0.3)
    cut.trimStart(0, to: -1)
    #expect(cut.pieces[0].a == 0)
    cut.trimEnd(0, to: 0.3)
    #expect(cut.pieces[0].b == 0.3)
    cut.trimEnd(0, to: 5)
    #expect(cut.pieces[0].b == 0.3)
    // dragged in as far as it goes: the shortest length (TimelineCut.shortest), not more footage than it has
    cut.trimStart(0, to: 0.29)
    #expect(cut.pieces[0].a >= 0 && cut.pieces[0].b == 0.3 && cut.pieces[0].length >= TimelineCut.shortest - 0.002, "\(cut.pieces[0])")
    var end = TimelineCut(edit: ["pieces": [["clip": "a", "in": 0.0, "out": 0.3]]], sourceLength: ["a": 0.3])
    end.setCurve(0, curve: Self.first("bullet"))
    end.trimEnd(0, to: 0.01)
    #expect(end.pieces[0].a == 0 && end.pieces[0].b <= 0.3 && end.pieces[0].length >= TimelineCut.shortest - 0.002, "\(end.pieces[0])")
    // a longer clip spanning all its footage: neither edge goes past it
    var whole = TimelineCut(edit: ["pieces": [["clip": "b", "in": 0.0, "out": 8.0]]], sourceLength: ["b": 8])
    whole.setCurve(0, "hero")
    whole.trimStart(0, to: -2); whole.trimEnd(0, to: 9)
    #expect(whole.pieces[0].a == 0 && whole.pieces[0].b == 8)
  }

  /// The sound along Bullet (4x, then 0.25x in the middle, then 4x): a 440 Hz tone stays at 440 Hz with the pitch
  /// kept, or follows the speed (1760 Hz, then 110 Hz) with Change audio pitch on; clicks at known footage times land
  /// where the curve puts them either way.
  @Test(arguments: [false, true])
  func theSoundFollowsTheCurve(changePitch: Bool) throws {
    let c = Self.first("bullet"), span = 3.0, sr = Self.sr          // (4x and 0.25x: the range the pitch is put back over)
    let tone = (0..<Int(span * sr)).map { Float(0.3 * sin(2 * .pi * 440 * Double($0) / sr)) }
    let out = try TimeStretch.warp(tone, curve: c, span: span, sampleRate: sr, changePitch: changePitch)
    #expect(out.count == Int((c.length(span: span) * sr).rounded()))
    for (s, v) in [(0.35, 4.0), (1.5, 0.25), (2.6, 4.0)] {
      let t = c.timeline(of: s, span: span)
      let hz = pitch(out, at: t, window: v > 1 ? 0.04 : 0.15)
      let want = changePitch ? 440 * v : 440
      print("curve sound: footage \(s) s at \(v)x -> \(String(format: "%.3f", t)) s, \(String(format: "%.1f", hz)) Hz (want \(want)), Change audio pitch \(changePitch ? "on" : "off")")
      #expect(abs(hz - want) < want * 0.04, "\(hz) Hz at \(s) s, want \(want)")
    }
    var clicks = [Float](repeating: 0, count: Int(span * sr))
    let at = [0.3, 0.9, 1.5, 2.1, 2.7]
    for s in at { for i in 0..<48 { clicks[Int(s * sr) + i] = 0.8 * Float(sin(Double(i) / 48 * .pi)) } }
    let heard = try TimeStretch.warp(clicks, curve: c, span: span, sampleRate: sr, changePitch: changePitch)
    for s in at {
      let want = c.timeline(of: s + 0.0005, span: span)
      let got = peak(heard, near: want, within: 0.05)
      print("curve click: footage \(s) s -> want \(String(format: "%.4f", want)) s, got \(String(format: "%.4f", got)) s, Change audio pitch \(changePitch ? "on" : "off")")
      #expect(abs(got - want) < 0.004, "click at footage \(s) s heard at \(got), want \(want)")
    }
  }

  /// A whole render and a chunked render of one piece under Hero: every output frame shows the footage frame the
  /// curve puts there, and every click of the footage's sound is heard where the curve puts it.
  @Test func bothRendersPutTheFootageWhereTheCurvePutsIt() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("va-curve-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let clip = dir.appendingPathComponent("c.mov"), seconds = 3.0, clicks = [0.45, 1.05, 1.5, 1.95, 2.55]
    try await writeRampWithClicks(clip, seconds: seconds, clicks: clicks)
    let doc = try JSONDecoder().decode(EditDocument.self, from: Data("""
    {"format": {"width": 180, "height": 320, "fps": 30}, "audio": {"fadeMs": 0},
     "pieces": [{"clip": "c", "in": 0, "out": 3, "curve": {"kind": "hero", "timing": "time", "points": \(try String(data: JSONEncoder().encode(SpeedCurve.preset("hero")!.points), encoding: .utf8)!)}}]}
    """.utf8))
    let p = doc.pieces[0]
    let whole = dir.appendingPathComponent("whole.mp4"), chunked = dir.appendingPathComponent("chunked.mp4")
    // the footage rendered at normal speed: each footage frame's grey as the render's colour pipeline writes it
    let plain = try JSONDecoder().decode(EditDocument.self, from: Data(#"{"format": {"width": 180, "height": 320, "fps": 30}, "pieces": [{"clip": "c", "in": 0, "out": 3}]}"#.utf8))
    let reference = dir.appendingPathComponent("reference.mp4")
    var silent = RenderOptions(); silent.audio = false
    _ = try await Renderer(plain, media: ["c": clip]).render(to: reference, options: silent)
    let ramp = try await greys(reference)
    #expect(ramp.count == 90)
    /// The footage frame whose grey is nearest (the ramp read back), between frames by their greys.
    func footageFrame(_ g: Double) -> Double {
      guard let j = ramp.indices.dropFirst().first(where: { ramp[$0] >= g }) else { return Double(ramp.count - 1) }
      let lo = ramp[j - 1], hi = ramp[j]
      return Double(j - 1) + (hi > lo ? min(1, max(0, (g - lo) / (hi - lo))) : 0)
    }
    _ = try await Renderer(doc, media: ["c": clip]).render(to: whole)
    _ = try await ChunkedRender.render(doc, media: ["c": clip], to: chunked, chunkDir: dir.appendingPathComponent("chunks"), workers: 1)
    for (name, url) in [("whole", whole), ("chunked", chunked)] {
      let frames = try await greys(url)
      #expect(abs(Double(frames.count) - (doc.duration * 30).rounded()) <= 1, "\(name): \(frames.count) frames for \(doc.duration) s")
      var worst = 0.0
      for (k, g) in frames.enumerated() {
        let t = Double(k) / 30
        let want = min(89, (p.source(at: t) * 30 + 0.001).rounded(.down))       // the footage frame showing then
        let got = footageFrame(g)
        worst = max(worst, abs(got - want))
        if abs(got - want) >= 1.5 { print("curve render \(name) frame \(k): footage frame \(String(format: "%.1f", got)), want \(want)") }
      }
      print("curve render \(name): \(frames.count) frames, worst footage frame off by \(String(format: "%.2f", worst))")
      #expect(worst < 1.5, "\(name): a frame off by \(worst) footage frames")
      let sound = try await AudioDecoder.decodeMono(AVURLAsset(url: url), sampleRate: Self.sr).samples
      for s in clicks {
        // (slowed, a click's loudest sample can land on a copy the pitch unit's grains make: where its energy is centred)
        let slow = p.curved!.speed(atSource: s, span: 3) < 1
        let want = p.timeline(of: s + 0.0005), got = slow ? centre(sound, near: want, within: 0.03) : peak(sound, near: want, within: 0.06)
        print("curve render \(name) click: footage \(s) s -> want \(String(format: "%.4f", want)) s, got \(String(format: "%.4f", got)) s")
        // (a click is stretched where the footage is slowed: 4x at 0.25x, and the pitch put back blurs its peak by up to
        // a few milliseconds there)
        // (0.5x straight after Hero's 5.6x: the pitch unit, swung from two octaves down to one up within 0.3 s, lets a
        // slowed click through about 11 ms late; with Change audio pitch on it's exact: theSoundFollowsTheCurve)
        #expect(abs(got - want) < (slow ? 0.015 : 0.003), "\(name): click at footage \(s) s heard at \(got), want \(want)")
      }
    }
  }

  /// A curved piece split in the middle of its curve: the two halves, rendered, show the same footage frames and
  /// sound the same clicks at the same times as the whole piece.
  @Test func aSplitCurveRendersAsTheWholeOne() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("va-curve-split-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let clip = dir.appendingPathComponent("c.mov"), clicks = [0.45, 1.05, 1.5, 1.95, 2.55]
    try await writeRampWithClicks(clip, seconds: 3, clicks: clicks)
    let edit: [String: Any] = ["format": ["width": 180, "height": 320, "fps": 30], "audio": ["fadeMs": 0], "pieces": [["clip": "c", "in": 0.0, "out": 3.0]]]
    var cut = TimelineCut(edit: edit)
    cut.setCurve(0, "montage")
    let whole = cut.apply(to: edit)
    let didSplit = cut.split(at: cut.pieces[0].length * 0.47)
    #expect(didSplit)
    let split = cut.apply(to: edit)
    func render(_ e: [String: Any], _ name: String) async throws -> (greys: [Double], sound: [Float]) {
      let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: e))
      let out = dir.appendingPathComponent(name + ".mp4")
      _ = try await Renderer(doc, media: ["c": clip]).render(to: out)
      return (try await greys(out), try await AudioDecoder.decodeMono(AVURLAsset(url: out), sampleRate: Self.sr).samples)
    }
    let a = try await render(whole, "whole"), b = try await render(split, "split")
    #expect(a.greys.count == b.greys.count)
    let worst = zip(a.greys, b.greys).map { abs($0 - $1) }.max() ?? 0
    print("curve split: \(a.greys.count) frames, worst grey difference \(String(format: "%.1f", worst)) (a footage frame is about 2)")
    #expect(worst < 2.5)
    let p = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: whole)).pieces[0]
    for c in clicks {
      let want = p.timeline(of: c + 0.0005)
      // (where its energy is centred: a click slowed to 0.25x is stretched 4x, and the pitch put back spreads it over
      // the unit's grains, which start afresh at a cut, so its loudest sample can move by a grain)
      let x = centre(a.sound, near: want, within: 0.03), y = centre(b.sound, near: want, within: 0.03)
      print("curve split click: footage \(c) s -> whole \(String(format: "%.4f", x)) s, split \(String(format: "%.4f", y)) s")
      // within 2.5 ms of footage (10 ms on the timeline at 0.25x): the pitch unit starts afresh at the cut
      let v = min(1, p.curved!.speed(atSource: c, span: 3))
      #expect(abs(x - y) * v < 0.0025, "click at footage \(c) s: whole \(x), split \(y)")
    }
  }

  /// The frequency over `window` seconds around t, from upward zero crossings.
  private func pitch(_ s: [Float], at t: Double, window: Double) -> Double {
    let a = max(0, Int((t - window / 2) * Self.sr)), b = min(s.count, Int((t + window / 2) * Self.sr))
    let mid = s[a..<b]
    let ups = zip(mid, mid.dropFirst()).filter { $0 < 0 && $1 >= 0 }.count
    return Double(ups) / (Double(mid.count) / Self.sr)
  }

  /// The energy-weighted middle of the sound within `within` seconds of `t`, in seconds.
  private func centre(_ s: [Float], near t: Double, within: Double) -> Double {
    let a = max(0, Int((t - within) * Self.sr)), b = min(s.count, Int((t + within) * Self.sr))
    var w = 0.0, m = 0.0
    for i in a..<b { let e = Double(s[i] * s[i]); w += e; m += e * Double(i) }
    return w > 0 ? m / w / Self.sr : -1
  }

  /// When the loudest moment within `within` seconds of `t` comes, in seconds.
  private func peak(_ s: [Float], near t: Double, within: Double) -> Double {
    let a = max(0, Int((t - within) * Self.sr)), b = min(s.count, Int((t + within) * Self.sr))
    guard a < b else { return -1 }
    let i = (a..<b).max { abs(s[$0]) < abs(s[$1]) }!
    return Double(i) / Self.sr
  }
}

/// Each decoded frame's mean grey (the middle of the frame).
func greys(_ url: URL) async throws -> [Double] {
  let asset = AVURLAsset(url: url)
  let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
  let reader = try AVAssetReader(asset: asset)
  let out = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
  reader.add(out)
  #expect(reader.startReading())
  var g: [Double] = []
  while let sb = out.copyNextSampleBuffer() {
    guard let pb = CMSampleBufferGetImageBuffer(sb) else { continue }
    CVPixelBufferLockBaseAddress(pb, .readOnly)
    let base = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(pb)
    let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
    var sum = 0.0, n = 0
    for y in stride(from: h / 3, to: 2 * h / 3, by: 4) { for x in stride(from: w / 3, to: 2 * w / 3, by: 4) {
      let px = base + y * row + x * 4; sum += (Double(px[0]) + Double(px[1]) + Double(px[2])) / 3; n += 1 } }
    CVPixelBufferUnlockBaseAddress(pb, .readOnly)
    g.append(sum / Double(n))
  }
  return g
}

/// A 30 fps clip whose grey brightens one step a frame (40 → 220 over its length) and whose sound is silence with a
/// short click at each of `clicks` seconds.
func writeRampWithClicks(_ url: URL, seconds: Double, clicks: [Double]) async throws {
  let w = 180, h = 320, fps = 30, sr = 48_000.0
  let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
  let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h])
  let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vIn, sourcePixelBufferAttributes: [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
  let aIn = AVAssetWriterInput(mediaType: .audio, outputSettings: [
    AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sr, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
    AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
  vIn.expectsMediaDataInRealTime = true; aIn.expectsMediaDataInRealTime = true     // (offline, the writer holds one back waiting for the other)
  writer.add(vIn); writer.add(aIn)
  guard writer.startWriting() else { throw writer.error ?? RenderError("writer failed") }
  writer.startSession(atSourceTime: .zero)
  var pcm = [Int16](repeating: 0, count: Int(seconds * sr))
  for c in clicks { for i in 0..<48 { pcm[Int(c * sr) + i] = Int16(26_000 * sin(Double(i) / 48 * .pi)) } }
  var fmt: CMAudioFormatDescription?
  var asbd = AudioStreamBasicDescription(mSampleRate: sr, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
                                         mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
  CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &fmt)
  // picture and sound interleaved, a frame and its 1600 samples at a time (the writer waits for both to keep pace)
  let frames = Int(seconds * Double(fps)), per = Int(sr) / fps
  for f in 0..<frames {
    while !vIn.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
    var pb: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
    CVPixelBufferLockBaseAddress(pb!, [])
    memset(CVPixelBufferGetBaseAddress(pb!)!, Int32(40 + 2 * f), CVPixelBufferGetBytesPerRow(pb!) * h)
    CVPixelBufferUnlockBaseAddress(pb!, [])
    guard adaptor.append(pb!, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps))) else { throw writer.error ?? RenderError("video append failed") }
    while !aIn.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
    let pos = f * per, n = min(per, pcm.count - pos)
    var bb: CMBlockBuffer?
    CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: n * 2, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: n * 2, flags: 0, blockBufferOut: &bb)
    pcm[pos..<(pos + n)].withUnsafeBytes { _ = CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: bb!, offsetIntoDestination: 0, dataLength: n * 2) }
    var sb: CMSampleBuffer?
    CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: bb!, formatDescription: fmt!, sampleCount: n,
                                                         presentationTimeStamp: CMTime(value: CMTimeValue(pos), timescale: 48_000), packetDescriptions: nil, sampleBufferOut: &sb)
    guard aIn.append(sb!) else { throw writer.error ?? RenderError("audio append failed") }
  }
  vIn.markAsFinished()
  aIn.markAsFinished()
  await writer.finishWriting()
  if writer.status != .completed { throw writer.error ?? RenderError("writer didn't finish") }
}
