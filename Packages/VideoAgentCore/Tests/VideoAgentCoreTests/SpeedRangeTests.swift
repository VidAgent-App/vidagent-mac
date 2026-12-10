import Testing
import Foundation
import AVFoundation
import CoreImage
@testable import VideoAgentCore

/// Speed › Normal up to 100x and Smooth slow-mo: lengths and mappings across the range, the shortest-length rule, the
/// saved round trip, the sound at 20x, 50x and 100x, the in-between frames Smooth slow-mo makes, and the saved renders'
/// keys.
@Suite(.serialized, .media) struct SpeedRangeTests {
  /// The moving square and where it is in a frame, for Smooth slow-mo on an overlay (ClipOverlaySmoothTests).
  static func movingSquareClip() async throws -> URL { try await squareClip() }
  static func squareCentre(_ cg: CGImage) -> Double { centre(cg) }
  private static let sr = 48_000.0
  private let edit: [String: Any] = [
    "pieces": [["clip": "a", "in": 0.0, "out": 9.5], ["clip": "b", "in": 0.0, "out": 4.0]],
    "texts": [["from": 10.5, "to": 11.0, "lines": ["1 s into b"], "size": 60, "top": 900]],
  ]

  // MARK: lengths, mapping, the shortest length, saving

  @Test(arguments: [20.0, 36.3, 50, 65.8, 95])
  func aFastPieceLastsItsFootageOverItsSpeed(speed: Double) throws {
    var cut = TimelineCut(edit: edit)
    cut.setSpeed(0, speed)
    #expect(cut.pieces[0].speed == speed)
    #expect(abs(cut.pieces[0].length - 9.5 / speed) < 1e-9)
    #expect(abs(cut.starts[1] - 9.5 / speed) < 1e-9)
    // every moment of its footage where the speed puts it, both ways
    for t in stride(from: 0.0, through: cut.pieces[0].length, by: cut.pieces[0].length / 7) {
      let s = cut.pieces[0].source(at: t)
      #expect(abs(s - t * speed) < 1e-9)
      #expect(abs(cut.pieces[0].offset(of: s) - t) < 1e-9)
    }
    // the text on b stays on its moment of b
    let out = cut.apply(to: edit)
    #expect(abs(((out["texts"] as! [[String: Any]])[0]["from"] as! Double) - (cut.starts[1] + 1)) < 0.002)
    // the render's document agrees
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: out))
    #expect(doc.pieces[0].rate == speed)
    #expect(abs(doc.pieces[0].length - 9.5 / speed) < 1e-9)
    #expect(abs(doc.pieces[0].source(at: 0.05) - 0.05 * speed) < 1e-9)
  }

  @Test func theRulerStopsAt100xAndAtTheShortestLength() {
    var cut = TimelineCut(edit: edit)
    cut.setSpeed(0, 250)
    #expect(cut.pieces[0].speed == 95, "9.5 s of footage can't be shorter than 0.1 s: 95x, not 100x")
    #expect(cut.pieces[0].length >= TimelineCut.shortest - 1e-9)
    cut.setSpeed(1, 100)
    #expect(cut.pieces[1].speed == 40, "4 s: 40x")
    cut.setSpeed(1, 36.34)
    #expect(cut.pieces[1].speed == 36.3)
    // a long clip goes the whole way
    var long = TimelineCut(edit: ["pieces": [["clip": "a", "in": 0.0, "out": 600.0]]])
    long.setSpeed(0, 100)
    #expect(long.pieces[0].speed == 100 && long.pieces[0].length == 6)
    long.setSpeed(0, 1000)
    #expect(long.pieces[0].speed == 100)
    long.setSpeed(0, 0.01)
    #expect(long.pieces[0].speed == 0.1)
    // a clip too short even for 0.1 s at 0.1x keeps the slowest
    #expect(TimelineCut.fittingSpeed(5, footage: 0.005) == 0.1)
  }

  @Test func theShortestRuleFollowsTheClipsOwnTiming() {
    // A trimmed clip at 50x: the trims leave it at least a frame through its speed, and setting a speed after a trim
    // works from the footage it has now
    var cut = TimelineCut(edit: edit, sourceLength: ["a": 9.5, "b": 4])
    cut.setSpeed(0, 50)
    cut.trimEnd(0, to: 0.2)
    #expect(abs(cut.pieces[0].length - 1.0 / 30) < 0.0011, "the earliest end leaving a frame at 50x, got \(cut.pieces[0].length)")
    cut.trimEnd(0, to: 5)
    #expect(cut.pieces[0].b == 5 && abs(cut.pieces[0].length - 0.1) < 1e-9, "5 s of footage at 50x: 0.1 s")
    cut.setSpeed(0, 80)
    #expect(cut.pieces[0].speed == 50, "5 s of footage: 50x at most")
    cut.trimStart(0, to: 4.99)
    #expect(cut.pieces[0].length >= 1.0 / 30 - 0.0011, "a frame at least: \(cut.pieces[0].length)")
  }

  @Test func aSpeedOver10IsSavedAndReadBack() throws {
    var cut = TimelineCut(edit: edit)
    cut.setSpeed(0, 36.3)
    let out = cut.apply(to: edit)
    #expect((out["pieces"] as! [[String: Any]])[0]["speed"] as? Double == 36.3)
    let back = TimelineCut(edit: out)
    #expect(back.pieces[0].speed == 36.3)
    #expect(back == TimelineCut(edit: back.apply(to: out)))
    // out of range: the edit's limits (100x at most, 0.1x at least)
    let wild = try JSONDecoder().decode(EditDocument.self, from: Data(#"{"pieces":[{"clip":"a","in":0,"out":1000,"speed":5000},{"clip":"a","in":0,"out":1,"speed":0.001}]}"#.utf8))
    #expect(wild.pieces[0].rate == 100 && wild.pieces[0].length == 10)
    #expect(wild.pieces[1].rate == 0.1)
    #expect(TimelineCut(edit: ["pieces": [["clip": "a", "in": 0.0, "out": 1000.0, "speed": 5000.0]]]).pieces[0].speed == 100)
    #expect(EditDocument.Piece.speeds.upperBound == 10)
  }

  @Test func aCurveOrVelocityClipSwitchedToNormalOver10AndBack() throws {
    var cut = TimelineCut(edit: edit)
    let took1 = cut.setCurve(0, "hero")
    #expect(took1)
    let curved = cut
    cut.setSpeed(0, 50)
    #expect(cut.pieces[0].curve == nil && cut.pieces[0].speed == 50 && abs(cut.pieces[0].length - 0.19) < 1e-9)
    // from the panel's start, back to the curve: exactly as it was
    let back = cut.retiming(0, from: curved) { $0.setCurve(0, "hero") }
    #expect(back == curved)
    // a velocity effect switched to 50x: none of it is left
    var v = TimelineCut(edit: edit)
    let took2 = v.setVelocity(0, VelocityEffect(kind: "flash", beats: [0.2, 0.4, 0.6, 0.8]))
    #expect(took2)
    v.setSpeed(0, 50)
    #expect(v.pieces[0].velocity == nil && v.pieces[0].curve == nil && v.pieces[0].speed == 50)
    let saved = v.apply(to: edit)["pieces"] as! [[String: Any]]
    #expect(saved[0]["velocity"] == nil && saved[0]["curve"] == nil && saved[0]["speed"] as? Double == 50)
  }

  @Test func aDragOnTheRulerWorksFromTouchDown() {
    // a text near the end of b, which a moment at 95x pulls in and then lets go again: from the panel's start, it comes back
    let base = TimelineCut(edit: edit)
    var cut = base
    for v in [5.0, 50, 95, 20, 1] {
      cut = cut.retiming(0, from: base) { $0.setSpeed(0, v); return true }!
    }
    #expect(cut == base)
  }

  @Test func splittingA50xPieceKeepsEveryFrame() {
    var cut = TimelineCut(edit: ["pieces": [["clip": "a", "in": 0.0, "out": 60.0]]])
    cut.setSpeed(0, 50)
    cut.setSmooth(0, .blend)
    let whole = cut.pieces[0]
    let took3 = cut.split(at: 0.5)
    #expect(took3)
    #expect(cut.pieces[0].b == 25 && cut.pieces[1].a == 25)
    #expect(cut.pieces.allSatisfy { $0.speed == 50 && $0.smooth == .blend })
    for t in stride(from: 0.0, to: whole.length, by: 0.05) {
      let i = t < cut.pieces[0].length ? 0 : 1
      #expect(abs(cut.pieces[i].source(at: t - cut.starts[i]) - whole.source(at: t)) < 1e-9)
    }
  }

  // MARK: the sound

  /// A tone that goes up an octave half way, `seconds` long.
  private func twoTones(_ hz: Double, seconds: Double) -> [Float] {
    let n = Int(seconds * Self.sr)
    return (0..<n).map { i in Float(0.3 * sin(2 * .pi * (i < n / 2 ? hz : 2 * hz) * Double(i) / Self.sr)) }
  }
  private func pitch(_ s: ArraySlice<Float>) -> Double {
    let m = s.dropFirst(s.count / 10).dropLast(s.count / 10)
    let ups = zip(m, m.dropFirst()).filter { $0 < 0 && $1 >= 0 }.count
    return Double(ups) / (Double(m.count) / Self.sr)
  }
  private func rms(_ s: ArraySlice<Float>) -> Double { (s.reduce(0) { $0 + Double($1 * $1) } / Double(max(1, s.count))).squareRoot() }

  /// At 20x, 50x and 100x, with Change audio pitch off and on: exactly as long as the piece, each half of the footage
  /// in its own half (where Apple's unit, asked for over 32x, played the start and lost the rest), at the tone's
  /// pitch (off) or moved by the speed (on), at full level and without clicks.
  @Test(arguments: [(20.0, false), (50.0, false), (100.0, false), (20.0, true), (50.0, true), (100.0, true)])
  func theSoundAtHighSpeeds(speed: Double, changePitch: Bool) throws {
    let hz = changePitch ? 50.0 : 300.0, seconds = 100.0
    let out = try TimeStretch.stretch(twoTones(hz, seconds: seconds), rate: speed, sampleRate: Self.sr, changePitch: changePitch)
    #expect(out.count == Int((seconds * Self.sr / speed).rounded()))
    let h = out.count / 2, gap = Int(0.03 * Self.sr)
    let first = out[0..<(h - gap)], second = out[(h + gap)...]
    let want = changePitch ? hz * speed : hz
    let p1 = pitch(first), p2 = pitch(second)
    print("sound: \(speed)x, Change audio pitch \(changePitch ? "on" : "off"): \(out.count) samples, \(String(format: "%.0f", p1)) Hz then \(String(format: "%.0f", p2)) Hz (want \(want), \(2 * want)), level \(String(format: "%.3f", rms(first))) / \(String(format: "%.3f", rms(second))) of 0.212")
    #expect(abs(p1 - want) < want * 0.05, "first half \(p1) Hz, want \(want)")
    #expect(abs(p2 - 2 * want) < want * 0.1, "second half \(p2) Hz, want \(2 * want)")
    #expect(rms(first) > 0.15 && rms(second) > 0.15, "full level: \(rms(first)), \(rms(second))")
    // no clicks: no step between samples much bigger than the tone itself makes
    let steepest = 0.3 * 2 * .pi * 2 * want / Self.sr
    let jumps = zip(out.dropFirst(gap), out.dropFirst(gap + 1)).map { abs(Double($1 - $0)) }
    let worst = jumps.dropLast(gap).max() ?? 0
    print("  steepest step \(String(format: "%.4f", worst)) (the tone's own \(String(format: "%.4f", steepest)))")
    #expect(worst < steepest * 1.6 + 0.01, "a click: \(worst) against the tone's \(steepest)")
  }

  /// The render's sound (VoiceBuilder) for a piece at 50x: as long as the piece.
  @Test func theRenderPlaysA50xPieceAtItsLength() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("speed100-\(UUID().uuidString).wav")
    defer { try? FileManager.default.removeItem(at: url) }
    let format = AVAudioFormat(standardFormatWithSampleRate: Self.sr, channels: 1)!
    let tone = twoTones(300, seconds: 20)
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(tone.count))!
    buffer.frameLength = buffer.frameCapacity
    for (i, v) in tone.enumerated() { buffer.floatChannelData![0][i] = v }
    try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
    let doc = try JSONDecoder().decode(EditDocument.self, from: Data(#"{"pieces":[{"clip":"t","in":0,"out":20,"speed":50},{"clip":"t","in":0,"out":1}]}"#.utf8))
    let voice = try await VoiceBuilder(doc: doc, asset: { _ in AVURLAsset(url: url) }).build()
    #expect(voice.samples.count == Int((0.4 + 1) * Self.sr))
    // the preview's made file is the render's own
    let made = FileManager.default.temporaryDirectory.appendingPathComponent("speed100-made-\(UUID().uuidString).wav")
    defer { try? FileManager.default.removeItem(at: made) }
    #expect(try await CurvedSound.write(AVURLAsset(url: url), in: 0, out: 20, rate: 50, changePitch: false, to: made))
    let file = try AVAudioFile(forReading: made)
    #expect(file.length == AVAudioFramePosition((0.4 * Self.sr).rounded()))
  }

  // MARK: Smooth slow-mo

  @Test func smoothSlowMoIsSavedAndKeptThroughEdits() throws {
    var cut = TimelineCut(edit: edit, sourceLength: ["a": 9.5, "b": 4])
    cut.setSpeed(0, 0.5)
    let took4 = cut.setSmooth(0, .flow)
    #expect(took4)
    var out = cut.apply(to: edit)
    #expect((out["pieces"] as! [[String: Any]])[0]["smooth"] as? String == "flow")
    var back = TimelineCut(edit: out, sourceLength: ["a": 9.5, "b": 4])
    #expect(back.pieces[0].smooth == .flow)
    // split, both trims, duplicate, replace and a move keep it
    let took5 = back.split(at: 4)
    #expect(took5)
    back.trimStart(0, to: 1)
    back.trimEnd(1, to: 9)
    let took6 = back.duplicate(1)
    #expect(took6)
    let took7 = back.replace(2, with: "b", from: 0, photo: false)
    #expect(took7)
    #expect(back.pieces.prefix(3).allSatisfy { $0.smooth == .flow })
    #expect(back.pieces[3].smooth == nil)
    // A speed change keeps it; the render makes frames only where it's slowed
    back.setSpeed(0, 2)
    #expect(back.pieces[0].smooth == .flow)
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: back.apply(to: out)))
    #expect(doc.pieces[0].smooth == "flow" && doc.pieces[0].smoothing == nil)
    #expect(doc.pieces[1].smoothing == .flow)
    // off: the field goes
    cut.setSmooth(0, nil)
    out = cut.apply(to: edit)
    #expect((out["pieces"] as! [[String: Any]])[0]["smooth"] == nil)
    // a photo has none, and one swapped in drops it; an unknown way is read as off
    var photo = TimelineCut(edit: edit, photos: ["b"])
    let took8 = photo.setSmooth(1, .blend)
    #expect(!took8)
    let swapped = photo.replace(0, with: "b", from: 0, photo: true)
    #expect(swapped && photo.pieces[0].smooth == nil)
    #expect(TimelineCut(edit: ["pieces": [["clip": "a", "in": 0.0, "out": 2.0, "speed": 0.5, "smooth": "warp"]]]).pieces[0].smooth == nil)
    let odd = try JSONDecoder().decode(EditDocument.self, from: Data(#"{"pieces":[{"clip":"a","in":0,"out":2,"speed":0.5,"smooth":"warp"}]}"#.utf8))
    #expect(odd.pieces[0].smoothing == nil)
  }

  /// A square moving 8 px a frame, slowed to 0.25x: off, each of its frames is held four times; with Smooth slow-mo
  /// (Faster process and Better quality) three of every four frames are made between two of the footage's, the square
  /// between where it was and where it goes next, differing from both.
  @Test func smoothSlowMoMakesInBetweenFrames() async throws {
    let url = try await squareClip()
    defer { try? FileManager.default.removeItem(at: url) }
    func centres(_ smooth: String?) async throws -> [Double] {
      let out = FileManager.default.temporaryDirectory.appendingPathComponent("va-smooth-\(UUID().uuidString).mp4")
      defer { try? FileManager.default.removeItem(at: out) }
      let doc = try JSONDecoder().decode(EditDocument.self, from: Data("""
      {"format": {"width": 180, "height": 320, "fps": 30}, "pieces": [{"clip": "c", "in": 0, "out": 0.4, "speed": 0.25\(smooth.map { #", "smooth": "\#($0)""# } ?? "")}]}
      """.utf8))
      let started = Date()
      _ = try await Renderer(doc, media: ["c": url]).render(to: out)
      print("smooth slow-mo \(smooth ?? "off"): 48 frames rendered in \(String(format: "%.2f", Date().timeIntervalSince(started))) s")
      let gen = AVAssetImageGenerator(asset: AVURLAsset(url: out))
      gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
      var xs: [Double] = []
      for i in 0..<44 {
        let cg = try await gen.image(at: CMTime(value: CMTimeValue(i * 2 + 1), timescale: 60)).image
        xs.append(centre(cg))
      }
      return xs
    }
    let off = try await centres(nil), blend = try await centres("blend"), flow = try await centres("flow")
    // where the square is in the footage's own frames: off, each is held four times
    var positions: [Double] = []
    for x in off where positions.allSatisfy({ abs($0 - x) > 1.5 }) { positions.append(x) }
    func between(_ xs: [Double]) -> Int {
      xs.filter { x in positions.allSatisfy { abs($0 - x) > 1.5 } }.count
    }
    print("smooth slow-mo, square centres: off \(off.map { Int($0.rounded()) })\n  blend \(blend.map { Int($0.rounded()) })\n  flow \(flow.map { Int($0.rounded()) })")
    #expect(positions.count <= 12, "off: the footage's own frames, each held: \(positions.count) places")
    for (name, xs) in [("blend", blend), ("flow", flow)] {
      #expect(between(xs) >= 25, "\(name): three of every four frames made between: \(between(xs))")
      // each sits between the frames either side of it: the square only ever moves on
      #expect(zip(xs, xs.dropFirst()).allSatisfy { $1 >= $0 - 0.75 }, "\(name) goes back: \(xs)")
      #expect(zip(xs, xs.dropFirst()).filter { abs($1 - $0) < 0.5 }.count <= 12, "\(name) still holds frames")
    }
    // at normal speed it makes nothing (the setting kept, the frames the footage's own)
    let normal = FileManager.default.temporaryDirectory.appendingPathComponent("va-smooth-1x-\(UUID().uuidString).mp4")
    defer { try? FileManager.default.removeItem(at: normal) }
    let doc = try JSONDecoder().decode(EditDocument.self, from: Data(#"{"format": {"width": 180, "height": 320, "fps": 30}, "pieces": [{"clip": "c", "in": 0, "out": 0.4, "smooth": "blend"}]}"#.utf8))
    _ = try await Renderer(doc, media: ["c": url]).render(to: normal)
    let gen = AVAssetImageGenerator(asset: AVURLAsset(url: normal))
    gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
    var xs: [Double] = []
    for i in 0..<12 { xs.append(centre(try await gen.image(at: CMTime(value: CMTimeValue(i * 2 + 1), timescale: 60)).image)) }
    #expect(between(xs) <= 1, "1x: the footage's own frames \(xs)")
    #expect(zip(xs, xs.dropFirst()).allSatisfy { $1 - $0 > 5 }, "each one once: \(xs)")
  }

  /// The saved renders' chunk keys: a slowed frame's changes with Smooth slow-mo on, off and its way, and with where it
  /// falls between two of the footage's frames; a frame at normal speed, or Smooth slow-mo off, keys as before.
  @Test func cacheKeysFollowSmoothSlowMo() throws {
    func doc(_ smooth: String?, speed: Double = 0.25) throws -> EditDocument {
      try JSONDecoder().decode(EditDocument.self, from: Data("""
      {"format": {"width": 180, "height": 320, "fps": 30}, "pieces": [{"clip": "c", "in": 0, "out": 1, "speed": \(speed)\(smooth.map { #", "smooth": "\#($0)""# } ?? "")}]}
      """.utf8))
    }
    let url = URL(fileURLWithPath: "/nonexistent/c.mov")
    func keys(_ d: EditDocument) -> [String] {
      let r = Renderer(d, media: ["c": url])
      return (0..<24).map { ChunkedRender.descriptor(d, renderer: r, frame: $0, graphicsKey: "") }
    }
    let off = try keys(doc(nil)), blend = try keys(doc("blend")), flow = try keys(doc("flow"))
    #expect(zip(off, blend).allSatisfy { $0 != $1 } && zip(blend, flow).allSatisfy { $0 != $1 })
    // with it on, two frames showing the same footage frame (0.25x: four do) key apart
    #expect(Set(blend).count == blend.count)
    #expect(Set(off).count < off.count)
    // at 2x the setting does nothing, and the keys say so
    #expect(try keys(doc("blend", speed: 2)) == keys(doc(nil, speed: 2)))
    // an unknown way keys as off
    #expect(try keys(doc("warp")) == off)
    // a curve slowed and then fast: frames made only in its slowed stretch, and its fast stretch's keys say so
    let curved = try JSONDecoder().decode(EditDocument.self, from: Data(#"{"format": {"width": 180, "height": 320, "fps": 30}, "pieces": [{"clip": "c", "in": 0, "out": 1, "smooth": "blend", "curve": {"points": [[0, 0.5], [0.4, 0.5], [0.6, 3], [1, 3]], "timing": "time"}}]}"#.utf8))
    let r = Renderer(curved, media: ["c": url])
    let ck = (0..<Int(curved.duration * 30)).map { ChunkedRender.descriptor(curved, renderer: r, frame: $0, graphicsKey: "") }
    #expect(ck.first!.contains("|smooth:blend@") && ck.last!.contains("|smooth:-"), "\(ck.first!) … \(ck.last!)")
    #expect(Renderer.smoothing(curved.pieces[0], atSource: 0.1) == .blend && Renderer.smoothing(curved.pieces[0], atSource: 0.9) == nil)
  }
}

/// The middle of the bright square in a frame, in pixels from the left (the brightness-weighted mean along a row band).
private func centre(_ cg: CGImage) -> Double {
  let w = cg.width, h = cg.height
  var px = [UInt8](repeating: 0, count: w * h * 4)
  let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
  var sum = 0.0, weight = 0.0
  for y in (h / 2 - 10)..<(h / 2 + 10) {
    for x in 0..<w {
      let g = max(0, Double(px[(y * w + x) * 4 + 1]) - 40)
      sum += g * Double(x); weight += g
    }
  }
  return weight > 0 ? sum / weight : 0
}

/// A 1-second 180×320 clip of a white 30 px square moving right 8 px a frame on dark grey, from x 20.
private func squareClip() async throws -> URL {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent("va-square-\(UUID().uuidString).mov")
  let w = 180, h = 320, fps = 30
  let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
  let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h])
  let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vIn, sourcePixelBufferAttributes: [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
  vIn.expectsMediaDataInRealTime = false
  writer.add(vIn)
  guard writer.startWriting() else { throw writer.error ?? RenderError("writer failed") }
  writer.startSession(atSourceTime: .zero)
  for f in 0..<fps {
    while !vIn.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
    var pb: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
    CVPixelBufferLockBaseAddress(pb!, [])
    let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb!), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pb!),
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    ctx.setFillColor(gray: 0.1, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: 20 + CGFloat(f) * 8, y: CGFloat(h) / 2 - 15, width: 30, height: 30))
    CVPixelBufferUnlockBaseAddress(pb!, [])
    guard adaptor.append(pb!, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps))) else {
      throw writer.error ?? RenderError("video append failed")
    }
  }
  vIn.markAsFinished()
  await writer.finishWriting()
  if writer.status != .completed { throw writer.error ?? RenderError("writer didn't finish") }
  return url
}
