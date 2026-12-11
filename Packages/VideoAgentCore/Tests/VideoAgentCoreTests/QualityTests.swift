import Testing
import Foundation
import AVFoundation
import CoreImage
@testable import VideoAgentCore

/// Video quality: what Stabilize and Remove flickers find in a clip, and how a frame is moved and brightened by it.
@Suite(.media) struct QualityTests {
  @Test func stabilizeFindsTheCameraMoving() async throws {
    // a textured picture (blocks of different greys) moving right 2 px a frame and up 1 px
    let url = try await clip { f, ctx in
      for bx in -2..<12 {
        for by in -2..<18 {
          let g = Double((bx * 7 + by * 13) % 10) / 10 * 0.8 + 0.1
          ctx.setFillColor(gray: g, alpha: 1)
          ctx.fill(CGRect(x: CGFloat(bx) * 18 + f * 2, y: CGFloat(by) * 20 + f, width: 18, height: 20))
        }
      }
    }
    defer { try? FileManager.default.removeItem(at: url) }
    let r = try await QualityAnalysis.analyse(url, from: 0, to: 1)
    let n = (r.motion.count - 2) / 2
    #expect(n >= 25, "a frame each: \(n)")
    let dx = r.motion[2 + (n - 1) * 2] - r.motion[2], dy = r.motion[3 + (n - 1) * 2] - r.motion[3]
    // CGContext's y is up, so the square moving +1 a frame moves up the picture: y (down) goes negative
    #expect(dx > 0.2, "drifted right by about 2 px × \(n) / 180: \(dx)")
    #expect(dy < -0.04, "and up: \(dy)")
  }

  @Test func stabilizeFindsTheCameraTurning() async throws {
    // the textured picture turning clockwise 0.4° a frame about the middle (CGContext's y is up: clockwise is negative)
    let url = try await clip { f, ctx in
      ctx.translateBy(x: 90, y: 160); ctx.rotate(by: -f * 0.4 * .pi / 180); ctx.translateBy(x: -90, y: -160)
      for bx in -8..<18 {
        for by in -6..<24 {
          let g = Double((bx * 7 + by * 13) % 10) / 10 * 0.8 + 0.1
          ctx.setFillColor(gray: g, alpha: 1)
          ctx.fill(CGRect(x: CGFloat(bx) * 18, y: CGFloat(by) * 20, width: 18, height: 20))
        }
      }
    }
    defer { try? FileManager.default.removeItem(at: url) }
    let r = try await QualityAnalysis.analyse(url, from: 0, to: 1)
    let n = r.spin.count - 2, turned = (r.spin[n + 1] - r.spin[2]) * 180 / .pi
    #expect(turned > 0.4 * Double(n - 1) * 0.7 && turned < 0.4 * Double(n - 1) * 1.3, "turned clockwise about 0.4° a frame × \(n - 1): \(turned)°")
  }

  /// Stabilize end to end: a picture panning slowly with a random shake and wobble on top comes out with most of the
  /// shake gone (measured the same way on the render).
  @Test func stabilizeTakesOutAShake() async throws {
    var state: UInt64 = 11
    func r() -> Double { state = state &* 6364136223846793005 &+ 1442695040888963407; return Double(state >> 11) / Double(1 << 53) - 0.5 }
    let shake = (0..<30).map { _ in (x: r() * 8, y: r() * 8, a: r() * 0.02) }
    let url = try await clip { f, ctx in
      let s = shake[Int(f)]
      ctx.translateBy(x: 90 + s.x + f * 0.5, y: 160 + s.y); ctx.rotate(by: s.a); ctx.translateBy(x: -90, y: -160)
      for bx in -8..<18 {
        for by in -6..<24 {
          let g = Double((bx * 7 + by * 13) % 10) / 10 * 0.8 + 0.1
          ctx.setFillColor(gray: g, alpha: 1)
          ctx.fill(CGRect(x: CGFloat(bx) * 18, y: CGFloat(by) * 20, width: 18, height: 20))
        }
      }
    }
    defer { try? FileManager.default.removeItem(at: url) }
    func wobble(_ r: QualityAnalysis.Result) -> (Double, Double) {
      // frame to frame: mean |second difference| of position and turn
      let n = (r.motion.count - 2) / 2
      var p = 0.0, a = 0.0
      for i in 1..<(n - 1) {
        for c in 0..<2 { p += abs(r.motion[2 + (i + 1) * 2 + c] - 2 * r.motion[2 + i * 2 + c] + r.motion[2 + (i - 1) * 2 + c]) }
        a += abs(r.spin[2 + i + 1] - 2 * r.spin[2 + i] + r.spin[2 + i - 1])
      }
      return (p / Double(n - 2), a / Double(n - 2))
    }
    let found = try await QualityAnalysis.analyse(url, from: 0, to: 1)
    var q = EditDocument.Quality()
    q.stabilize = 2; q.motion = found.motion; q.spin = found.spin
    let out = FileManager.default.temporaryDirectory.appendingPathComponent("va-steady-\(UUID().uuidString).mp4")
    defer { try? FileManager.default.removeItem(at: out) }
    let doc = try JSONDecoder().decode(EditDocument.self, from: Data("""
    {"format": {"width": 180, "height": 320, "fps": 30}, "pieces": [{"clip": "c", "in": 0, "out": 1, "quality": \(String(decoding: try JSONEncoder().encode(q), as: UTF8.self))}]}
    """.utf8))
    _ = try await Renderer(doc, media: ["c": url]).render(to: out)
    let before = wobble(found), after = wobble(try await QualityAnalysis.analyse(out, from: 0, to: 1))
    #expect(after.0 < before.0 * 0.5, "the shake mostly gone: \(before.0) → \(after.0)")
    #expect(after.1 < before.1 * 0.6, "the wobble too: \(before.1) → \(after.1)")
  }

  @Test func steadyingTurnsBackAJolt() {
    var q = EditDocument.Quality()
    q.stabilize = 2
    q.motion = [0, 0.1] + Array(repeating: 0, count: 40)
    // still, then turned 2° clockwise for one frame
    let spinSamples: [Double] = (0..<20).map { $0 == 10 ? 2.0 * .pi / 180.0 : 0.0 }
    q.spin = [0.0, 0.1] + spinSamples
    let jolt = q.steadying(at: 1.0, aspect: 9.0 / 16), still = q.steadying(at: 0.2, aspect: 9.0 / 16)
    #expect(jolt.angle < -0.005, "turned back anticlockwise: \(jolt.angle)")
    #expect(abs(still.angle) < abs(jolt.angle) / 2, "the steady path eases around it, far less away from it: \(still.angle)")
    #expect(abs(jolt.angle) <= EditDocument.Quality.margin(2) * 9 / 16 + 1e-9, "within what the zoom leaves for a tall frame")
  }

  @Test func removeFlickersFindsTheFlicker() async throws {
    let url = try await clip { f, ctx in
      ctx.setFillColor(gray: Int(f) % 2 == 0 ? 0.4 : 0.55, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: 180, height: 320))
    }
    defer { try? FileManager.default.removeItem(at: url) }
    let r = try await QualityAnalysis.analyse(url, from: 0, to: 1)
    var q = EditDocument.Quality()
    q.deflicker = 2; q.light = r.light
    let dark = q.steadyLight(at: r.light[0] + 10 * r.light[1]), bright = q.steadyLight(at: r.light[0] + 11 * r.light[1])
    #expect(dark > 1.05 && bright < 0.95, "dark frames brightened, bright ones dimmed: \(dark) \(bright)")
  }

  @Test func steadyingCancelsTheShakeWithinTheMargin() {
    var q = EditDocument.Quality()
    q.stabilize = 2
    // still, then a 3 % jolt right for one frame
    var m: [Double] = [0, 0.1]
    for i in 0..<20 { m += [i == 10 ? 0.03 : 0, 0] }
    q.motion = m
    let jolt = q.steadying(at: 1.0), still = q.steadying(at: 0.2)
    #expect(jolt.x < -0.02, "moved back left: \(jolt)")
    #expect(abs(still.x) < 0.01)
    q.stabilize = 1
    #expect(q.steadying(at: 1.0).x >= -EditDocument.Quality.margin(1) - 1e-9, "never past the margin")
  }

  @Test func everyToolDrawsAFrame() {
    let frame = CGRect(x: 0, y: 0, width: 90, height: 160)
    let img = CIImage(color: CIColor(red: 0.5, green: 0.3, blue: 0.2)).cropped(to: frame)
    var q = EditDocument.Quality()
    q.enhance = 2; q.denoise = 3; q.superRes = 4; q.stabilize = 3; q.motion = [0, 0.1, 0, 0, 0.01, 0.02]
    let out = q.applied(img, at: 0.05, frame: frame, scale: 1)
    #expect(out.extent == frame)
    var px: [UInt8] = [0, 0, 0, 0]
    CIContext().render(out, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 45, y: 80, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
    #expect(px[0] > px[2], "still the same colour: \(px)")
  }

  /// Optical flow: a slowed piece of alternating black and white frames renders with in-between greys, where without
  /// it each source frame is just held.
  @Test func opticalFlowBlendsASlowedPiece() async throws {
    let url = try await clip { f, ctx in
      ctx.setFillColor(gray: Int(f) % 2 == 0 ? 0 : 1, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: 180, height: 320))
    }
    defer { try? FileManager.default.removeItem(at: url) }
    func greys(_ flow: Bool) async throws -> Int {
      let out = FileManager.default.temporaryDirectory.appendingPathComponent("va-flow-\(UUID().uuidString).mp4")
      defer { try? FileManager.default.removeItem(at: out) }
      let doc = try JSONDecoder().decode(EditDocument.self, from: Data("""
      {"format": {"width": 180, "height": 320, "fps": 30}, "pieces": [{"clip": "c", "in": 0, "out": 0.2, "speed": 0.25\(flow ? #", "quality": {"flow": 60}"# : "")}]}
      """.utf8))
      _ = try await Renderer(doc, media: ["c": url]).render(to: out)
      let gen = AVAssetImageGenerator(asset: AVURLAsset(url: out))
      gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
      var n = 0
      for i in 0..<20 {
        let cg = try await gen.image(at: CMTime(value: CMTimeValue(i * 2 + 1), timescale: 60)).image
        var px: [UInt8] = [0, 0, 0, 0]
        let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        if px[1] > 40 && px[1] < 215 { n += 1 }
      }
      return n
    }
    let held = try await greys(false), blended = try await greys(true)
    #expect(held <= 2, "without it, black or white: \(held) greys")
    #expect(blended >= 6, "with it, frames in between: \(blended) greys")
  }

  /// Optical flow's frame processor: the frame halfway between a square on the left and the same square further
  /// right has one square in the middle, where a blend has two faint ones.
  @Test func frameBetweenFollowsTheMotion() throws {
    let size = CGSize(width: 192, height: 108)
    guard let between = FrameBetween(size: size, context: CIContext()) else { return }    // not on this machine
    func square(_ x: CGFloat) -> CIImage {
      CIImage(color: .white).cropped(to: CGRect(x: x, y: 34, width: 40, height: 40))
        .composited(over: CIImage(color: CIColor(red: 0.1, green: 0.1, blue: 0.1)).cropped(to: CGRect(origin: .zero, size: size)))
    }
    let made = try #require(between.frame(square(30), square(90), at: 0.5))
    func grey(_ img: CIImage, _ x: CGFloat) -> UInt8 {
      var px: [UInt8] = [0, 0, 0, 0]
      CIContext().render(img, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: x, y: 54, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
      return px[1]
    }
    #expect(grey(made, 80) > 200, "the square halfway, at 60…100: \(grey(made, 80))")
    #expect(grey(made, 40) < 100 && grey(made, 120) < 100, "and not where it was or will be: \(grey(made, 40)) \(grey(made, 120))")
    let blend = EditDocument.blended(square(30), square(90), 0.5)
    #expect(grey(blend, 40) > 100 && grey(blend, 120) > 100, "a blend ghosts both")
  }

  /// The same in an HDR save (`hdr`): a square brighter than white (three times, in linear light) moving over grey,
  /// with a green past ordinary colour beside it. Halfway, the square is in the middle at its own brightness and the
  /// green is the same green. (Handed over in HLG's encoding, everything is in 0…1, as the processor's model expects
  /// a picture; in sRGB's, a highlight would be over 1 and that green below 0.)
  @Test func frameBetweenKeepsWhatsBrighterThanWhiteInAnHDRSave() throws {
    let size = CGSize(width: 192, height: 108)
    guard let between = FrameBetween(size: size, context: PictureColor.context) else { return }    // not on this machine
    let working = PictureColor.working, rec2020 = CGColorSpace(name: CGColorSpace.itur_2020)!
    // a Rec.2020 green, as linear light in the working space (Core Image's extended sRGB: a negative red)
    let green = CIImage(color: CIColor(red: 0.1, green: 0.6, blue: 0.1, colorSpace: rec2020)!).cropped(to: CGRect(x: 150, y: 10, width: 30, height: 30))
    func frame(_ x: CGFloat) -> CIImage {
      CIImage(color: CIColor(red: 3, green: 3, blue: 3, colorSpace: working)!).cropped(to: CGRect(x: x, y: 50, width: 40, height: 40))
        .composited(over: green)
        .composited(over: CIImage(color: CIColor(red: 0.2, green: 0.2, blue: 0.2, colorSpace: working)!).cropped(to: CGRect(origin: .zero, size: size)))
    }
    func value(_ img: CIImage, _ x: CGFloat, _ y: CGFloat) -> [Float] {
      var px = [Float](repeating: 0, count: 4)
      PictureColor.context.render(img, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBAf, colorSpace: working)
      return Array(px[0..<3])
    }
    let made = try #require(between.frame(frame(30), frame(90), at: 0.5, hdr: true))
    let middle = value(made, 80, 70), before = value(made, 40, 70), wanted = value(frame(30), 165, 25), got = value(made, 165, 25)
    print("HDR: the frame processor halfway: the square \(middle) (3 as filmed), where it was \(before); the green \(got) for \(wanted)")
    #expect(middle.allSatisfy { abs($0 - 3) < 0.25 }, "the square halfway keeps its brightness: \(middle)")
    #expect(before.allSatisfy { $0 < 1 }, "and isn't where it was: \(before)")
    #expect(zip(got, wanted).allSatisfy { abs($0 - $1) < 0.03 }, "a colour past ordinary colour stays itself: \(got) for \(wanted)")
  }

  /// Reduce image noise's mix in an HDR save: the same noise on a highlight (three times white) as on a mid grey is
  /// taken out of both, as it is from ordinary pictures; where two frames really differ, nothing is mixed in.
  @Test func reduceNoiseMixesHighlightsAsTheRestInAnHDRSave() throws {
    let box = CGRect(x: 0, y: 0, width: 16, height: 16), working = PictureColor.working
    func grey(_ v: Double) -> CIImage { CIImage(color: CIColor(red: v, green: v, blue: v, colorSpace: working)!).cropped(to: box) }
    func value(_ img: CIImage) -> Double {
      var px = [Float](repeating: 0, count: 4)
      PictureColor.context.render(img, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: 8, y: 8, width: 1, height: 1), format: .RGBAf, colorSpace: working)
      return Double(px[1])
    }
    // 3 % apart: noise, at either brightness
    let high = value(FrameBetween.mixed(grey(3), grey(3.09), level: 2, hdr: true)), mid = value(FrameBetween.mixed(grey(0.5), grey(0.515), level: 2, hdr: true))
    #expect(high > 3.02 && mid > 0.505, "the frame made is mixed into a highlight (\(high)) and a mid grey (\(mid))")
    // 30 % apart: something moved, left alone
    #expect(abs(value(FrameBetween.mixed(grey(3), grey(3.9), level: 2, hdr: true)) - 3) < 0.001)
    // an ordinary picture: as ever
    #expect(abs(value(FrameBetween.mixed(grey(0.5), grey(0.515), level: 2)) - value(FrameBetween.mixed(grey(0.5), grey(0.515), level: 2, hdr: true))) < 0.0005)
  }

  /// Reduce image noise across frames: three frames of a moving texture, each with its own noise; the middle one
  /// made again from the other two and mixed in comes out much closer to the clean frame (then the render's light
  /// noise reduction on top, as Quality.applied does after it).
  @Test func reduceNoiseAcrossFrames() throws {
    let size = CGSize(width: 320, height: 180), space = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let between = FrameBetween(size: size, context: CIContext()) else { return }    // not on this machine
    func frame(_ f: Int, noise: Bool) -> CIImage {
      let w = 320, h = 180
      var px = [UInt8](repeating: 255, count: w * h * 4)
      var state = UInt64(f * 7919 + 1)
      for y in 0..<h {
        for x in 0..<w {
          // soft stripes and blobs drifting right 3 px a frame
          let u = Double(x - f * 3), v = Double(y)
          let base = [0.5 + 0.3 * sin(u / 9) * cos(v / 13), 0.45 + 0.25 * sin(u / 17 + v / 11), 0.5 + 0.3 * cos(u / 23 - v / 7)]
          for c in 0..<3 {
            var n = 0.0
            if noise { state = state &* 6364136223846793005 &+ 1442695040888963407; n = (Double(state >> 11) / Double(1 << 53) - 0.5) * 0.12 }
            px[(y * w + x) * 4 + c] = UInt8(max(0, min(255, (base[c] + n) * 255)))
          }
        }
      }
      return CIImage(bitmapData: Data(px), bytesPerRow: w * 4, size: size, format: .RGBA8, colorSpace: space)
    }
    func psnr(_ a: CIImage, _ b: CIImage) -> Double {
      let r = CGRect(x: 20, y: 20, width: 280, height: 140)
      var pa = [UInt8](repeating: 0, count: 280 * 140 * 4), pb = pa
      CIContext().render(a, toBitmap: &pa, rowBytes: 280 * 4, bounds: r, format: .RGBA8, colorSpace: space)
      CIContext().render(b, toBitmap: &pb, rowBytes: 280 * 4, bounds: r, format: .RGBA8, colorSpace: space)
      var sum = 0.0
      for i in pa.indices where i % 4 != 3 { let d = Double(pa[i]) - Double(pb[i]); sum += d * d }
      return 10 * log10(255 * 255 / (sum / Double(pa.count / 4 * 3)))
    }
    let clean = frame(1, noise: false), noisy = frame(1, noise: true)
    let made = try #require(between.denoised(frame(0, noise: true), noisy, frame(2, noise: true), at: 0.5, level: 2))
    let after = EditDocument.Quality.light(made, level: 2)
    let before = psnr(noisy, clean), across = psnr(made, clean), spatialOnly = psnr(EditDocument.Quality.light(noisy, level: 2, acrossFrames: false), clean)
    #expect(across > before + 1.5, "across frames: \(before) → \(across) dB")
    #expect(psnr(after, clean) > spatialOnly, "and with the light pass, better than the preview's noise reduction alone: \(psnr(after, clean)) vs \(spatialOnly) dB")
  }

  /// A render with Reduce image noise (across frames) looks like the clip, not a broken frame.
  @Test func aRenderWithNoiseReductionKeepsThePicture() async throws {
    let url = try await clip { f, ctx in
      for bx in -2..<12 { for by in -2..<18 {
        let g = Double((bx * 7 + by * 13) % 10) / 10 * 0.6 + 0.2
        ctx.setFillColor(red: g, green: g * 0.8, blue: 1 - g, alpha: 1)
        ctx.fill(CGRect(x: CGFloat(bx) * 18 + f * 1.5, y: CGFloat(by) * 20, width: 18, height: 20))
      } }
    }
    defer { try? FileManager.default.removeItem(at: url) }
    func middle(_ quality: String) async throws -> [UInt8] {
      let out = FileManager.default.temporaryDirectory.appendingPathComponent("va-noise-\(UUID().uuidString).mp4")
      defer { try? FileManager.default.removeItem(at: out) }
      let doc = try JSONDecoder().decode(EditDocument.self, from: Data("""
      {"format": {"width": 180, "height": 320, "fps": 30}, "pieces": [{"clip": "c", "in": 0, "out": 0.5\(quality)}]}
      """.utf8))
      _ = try await Renderer(doc, media: ["c": url]).render(to: out)
      let gen = AVAssetImageGenerator(asset: AVURLAsset(url: out))
      gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
      let cg = try await gen.image(at: CMTime(value: 21, timescale: 60)).image
      var buf = [UInt8](repeating: 0, count: 180 * 320 * 4)
      let ctx = CGContext(data: &buf, width: 180, height: 320, bitsPerComponent: 8, bytesPerRow: 180 * 4, space: CGColorSpaceCreateDeviceRGB(),
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
      ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 180, height: 320))
      return buf
    }
    let plain = try await middle(""), reduced = try await middle(#", "quality": {"denoise": 2}"#)
    var sum = 0.0
    for i in plain.indices where i % 4 != 3 { let d = Double(plain[i]) - Double(reduced[i]); sum += d * d }
    let db = 10 * log10(255 * 255 / (sum / Double(plain.count / 4 * 3)))
    #expect(db > 28, "the same picture, a little smoother: \(db) dB")
  }

  @Test func aPieceKeepsItsQuality() throws {
    let doc = try JSONDecoder().decode(EditDocument.self, from: Data("""
    {"format": {"width": 180, "height": 320, "fps": 30}, "pieces": [{"clip": "c", "in": 0, "out": 1, "quality": {"stabilize": 2, "motion": [0, 0.1, 0, 0]}}]}
    """.utf8))
    #expect(doc.pieces[0].quality?.stabilize == 2)
    let edit: [String: Any] = ["pieces": [["clip": "a", "in": 0.0, "out": 2.0, "quality": ["denoise": 1]]]]
    var cut = TimelineCut(edit: edit)
    #expect(cut.pieces[0].quality?.denoise == 1)
    var q = cut.pieces[0].quality!
    q.stabilize = 3; q.motion = [0, 0.1, 0, 0]
    cut.setQuality(0, q)
    cut.split(at: 1)
    let pieces = cut.apply(to: edit)["pieces"] as! [[String: Any]]
    #expect(pieces.count == 2 && (pieces[1]["quality"] as? [String: Any])?["stabilize"] as? Int == 3, "both halves keep it")
    cut.setQuality(0, EditDocument.Quality())
    #expect((cut.apply(to: edit)["pieces"] as! [[String: Any]])[0]["quality"] == nil, "nothing on is none")
    _ = cut.replace(1, with: "b", from: 0, photo: false)
    #expect(cut.pieces[1].quality == nil, "new footage starts without")
  }
}

/// A 1-second 180×320 clip drawn frame by frame. Picture only.
private func clip(_ draw: (CGFloat, CGContext) -> Void) async throws -> URL {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent("va-quality-\(UUID().uuidString).mov")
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
    // (the pool is gone once the writer has failed, which a loaded Mac's encoder sometimes does: a failed test, not a
    var made: CVPixelBuffer?
    guard let pool = adaptor.pixelBufferPool else { throw writer.error ?? RenderError("the writer has no pixel buffers") }
    CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
    guard let pb = made else { throw writer.error ?? RenderError("no pixel buffer") }
    CVPixelBufferLockBaseAddress(pb, [])
    let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    draw(CGFloat(f), ctx)
    CVPixelBufferUnlockBaseAddress(pb, [])
    guard adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps))) else {
      throw writer.error ?? RenderError("video append failed")
    }
  }
  vIn.markAsFinished()
  await writer.finishWriting()                      // awaited: a blocked shared thread can stall the whole run
  if writer.status != .completed { throw writer.error ?? RenderError("writer didn't finish") }
  return url
}
