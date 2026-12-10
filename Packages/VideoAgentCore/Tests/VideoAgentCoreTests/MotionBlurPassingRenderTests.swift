import Testing
import Foundation
import CoreImage
import AVFoundation
@testable import VideoAgentCore

/// A sped-up clip's Motion blur in the saved video made from the footage frames each frame of it passes: a flat-coloured
/// subject in the middle of a zoom out stays as sharp as without Motion blur, where one frame's movement stretched over
/// five footage frames made her a mosaic of blocks, and the textured ground round her streaks.
@Suite(.media) struct MotionBlurPassingRenderTests {
  static let w = 180, h = 320

  /// Frame n of a zoom out over textured ground (3 % a frame) with a flat-coloured subject in the middle.
  static func grey(_ n: Double, _ x: Int, _ y: Int) -> UInt8 {
    let cx = 90.0, cy = 160.0, fx = Double(x) + 0.5, fy = Double(y) + 0.5
    let dx = fx - cx, dy = fy - cy
    if hypot(dx, dy + 40) < 16 { return 210 }
    if abs(dx) < 26 && dy > -24 && dy < -18 { return 242 }
    if abs(dx) < 26 && dy >= -18 && dy < 40 { return 76 }
    let z = pow(1.03, -n), sx = cx + dx / z, sy = cy + dy / z
    let gx = Int((sx / 8).rounded(.down)), gy = Int((sy / 8).rounded(.down))
    let r = Double(((gx &* 73_856_093) ^ (gy &* 19_349_663)) & 0xFFFF) / 65_535
    return UInt8(40 + 175 * r)
  }

  /// `step`: how far each frame moves on, in frames of the 3 % zoom (a tenth: 0.3 % a frame).
  /// `fps`: its frames a second. `units`: the file's time unit (frames a second it counts in), each frame's time
  /// rounded down to it: 600 for 240 fps gives the uneven 2, 3, 2, 3 gaps such footage has, the same on every run.
  /// `half`: at half the size (90 × 160), the same picture: its movement worked out four times as fast (tests that
  /// need many footage frames).
  static func writeClip(_ url: URL, frames: Int, step: Double = 1, fps: Int = 30, units: Int? = nil, half: Bool = false) async throws {
    let k = half ? 2 : 1, w = Self.w / k, h = Self.h / k
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vIn, sourcePixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
    vIn.expectsMediaDataInRealTime = false
    if let units { vIn.mediaTimeScale = CMTimeScale(units) }
    writer.add(vIn)
    guard writer.startWriting() else { throw writer.error ?? RenderError("writer failed") }
    writer.startSession(atSourceTime: .zero)
    for n in 0..<frames {
      while !vIn.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
      var pb: CVPixelBuffer?
      CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
      CVPixelBufferLockBaseAddress(pb!, [])
      let base = CVPixelBufferGetBaseAddress(pb!)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(pb!)
      for y in 0..<h { for x in 0..<w {
        let g = grey(Double(n) * step, x * k, y * k), p = base + y * row + x * 4
        p[0] = g; p[1] = g; p[2] = g; p[3] = 255
      } }
      CVPixelBufferUnlockBaseAddress(pb!, [])
      let at = units.map { CMTime(value: CMTimeValue((Double(n) * Double($0) / Double(fps)).rounded(.down)), timescale: CMTimeScale($0)) }
        ?? CMTime(value: CMTimeValue(n), timescale: CMTimeScale(fps))
      guard adaptor.append(pb!, withPresentationTime: at) else { throw writer.error ?? RenderError("append failed") }
    }
    vIn.markAsFinished()
    await writer.finishWriting()
    if writer.status != .completed { throw writer.error ?? RenderError("writer didn't finish") }
  }

  /// Grey values of a render's frame `n`.
  static func grid(_ url: URL, _ n: Int) async throws -> [Int] {
    let g = AVAssetImageGenerator(asset: AVURLAsset(url: url))
    g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
    return sampled(try await g.image(at: CMTime(value: CMTimeValue(n), timescale: 30)).image)
  }

  /// A picture's grey values (red, as seen) on the w × h grid, rows from the top: read in one render, as
  /// ShapeMaskTests.pixel reads a single pixel (the same space and format), not one render a pixel (57,600 renders a
  /// frame made these tests take minutes, longer on a busy GPU).
  static func sampled(_ img: CGImage) -> [Int] {
    let iw = img.width, ih = img.height
    var rgba = [UInt8](repeating: 0, count: iw * ih * 4)
    PictureColor.context.render(CIImage(cgImage: img), toBitmap: &rgba, rowBytes: iw * 4, bounds: CGRect(x: 0, y: 0, width: iw, height: ih),
                                format: .RGBA8, colorSpace: PictureColor.delivery)
    var out: [Int] = []
    out.reserveCapacity(w * h)
    for y in 0..<h { for x in 0..<w { out.append(Int(rgba[((y * ih / h) * iw + x * iw / w) * 4])) } }
    return out
  }

  @Test(.slow) func aFlatSubjectInASpedUpZoomOutStaysSharpInTheSavedVideo() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("mb-passing-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let clip = root.appendingPathComponent("v.mov")
    try await Self.writeClip(clip, frames: 60)
    func doc(_ blur: Bool) throws -> EditDocument {
      var p: [String: Any] = ["clip": "v", "in": 0.5, "out": 1.5, "speed": 5.0]
      if blur { p["motionBlur"] = ["blur": 100.0] }
      return try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: ["format": ["width": Self.w, "height": Self.h, "fps": 30], "pieces": [p]]))
    }
    var o = RenderOptions(); o.audio = false
    let sharp = root.appendingPathComponent("sharp.mp4"), blurred = root.appendingPathComponent("blurred.mp4")
    _ = try await Renderer(try doc(false), media: ["v": clip]).render(to: sharp, options: o)
    _ = try await Renderer(try doc(true), media: ["v": clip]).render(to: blurred, options: o)
    let a = try await Self.grid(sharp, 3), b = try await Self.grid(blurred, 3)
    func mean(_ inside: (Int, Int) -> Bool) -> Double {
      var s = 0.0, n = 0
      for y in 0..<Self.h { for x in 0..<Self.w where inside(x, y) { s += Double(abs(a[y * Self.w + x] - b[y * Self.w + x])); n += 1 } }
      return s / Double(max(1, n)) / 255
    }
    // her own pixels, 3 px in from every edge of her (she barely moves: as sharp as without Motion blur there), her box
    // with a strip of the ground beside and above her, and the ground well round her (smeared)
    func hers(_ x: Int, _ y: Int) -> Bool {
      func inside(_ fx: Double, _ fy: Double) -> Bool {
        let dx = fx - 90, dy = fy - 160
        return hypot(dx, dy + 40) < 16 || (abs(dx) < 26 && dy > -24 && dy < 40)
      }
      let fx = Double(x) + 0.5, fy = Double(y) + 0.5
      return [(0.0, 0.0), (3, 0), (-3, 0), (0, 3), (0, -3), (2.2, 2.2), (-2.2, 2.2), (2.2, -2.2), (-2.2, -2.2)].allSatisfy { inside(fx + $0.0, fy + $0.1) }
    }
    let her = mean { x, y in hers(x, y) }
    let box = mean { x, y in abs(Double(x) - 90) < 30 && Double(y) - 160 > -58 && Double(y) - 160 < 42 }
    let ground = mean { x, y in let r = hypot(Double(x) - 90, Double(y) - 160); return r > 70 && r < 85 }
    // Measured, her own pixels and her box: 0.0021 and 0.0299 to 0.0302 (the ground's smear in the box comes out a
    // little different on each machine's decode and encode); one frame's movement stretched (the mosaic) gives 0.0069
    // and 0.0512. Her own pixels are what "as sharp" means: the bound is
    // about twice the measured value, and the mosaic is half as much again over it. The box, the ground beside her
    // smeared too, is held a third over the measured value and still well under the mosaic's.
    #expect(her < 0.0045, "the subject as sharp as without Motion blur: \(her)")
    #expect(box < 0.04, "the subject's box, the ground beside her smeared: \(box)")
    #expect(ground > 0.06, "the ground round her streaks: \(ground)")
  }

  /// Past 30x each frame of the saved video jumps over a second of footage and its reader starts again there: it
  /// starts far enough back for the footage frames the smear reaches before the frame showing, so the saved video's
  /// smear is the single frame's (which reads them) at 50x and 100x as at 5x.
  @Test(.slow) func aSaveFasterThan30xSmearsAsItsSingleFrame() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("mb-past30-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let clip = root.appendingPathComponent("v.mov")
    try await Self.writeClip(clip, frames: 600, step: 0.05)     // (20 s; 0.15 % a frame)
    for speed in [50.0, 100.0] {
      let p: [String: Any] = ["clip": "v", "in": 0.0, "out": 19.9, "speed": speed, "motionBlur": ["blur": 100.0]]
      let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: ["format": ["width": Self.w, "height": Self.h, "fps": 30], "pieces": [p]]))
      var o = RenderOptions(); o.audio = false
      let saved = root.appendingPathComponent("saved-\(Int(speed)).mp4")
      _ = try await Renderer(doc, media: ["v": clip]).render(to: saved, options: o)
      // (and the same piece without Motion blur, so the smear is there to compare)
      var plain = p; plain["motionBlur"] = nil
      let sharpDoc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: ["format": ["width": Self.w, "height": Self.h, "fps": 30], "pieces": [plain]]))
      func ring(_ a: [Int], _ image: CGImage) -> Double {
        let b = Self.sampled(image)
        var d = 0.0, k = 0
        for y in 0..<Self.h { for x in 0..<Self.w where (60.0...85.0).contains(hypot(Double(x) - 90, Double(y) - 160)) {
          d += Double(abs(a[y * Self.w + x] - b[y * Self.w + x])); k += 1
        } }
        return d / Double(k) / 255
      }
      var worst = 0.0, smear = 1.0
      for n in [2, 4] {
        let frame = try await Self.grid(saved, n)
        let still = try await Renderer(doc, media: ["v": clip]).frame(at: Double(n) / 30, scale: 1)
        let sharp = try await Renderer(sharpDoc, media: ["v": clip]).frame(at: Double(n) / 30, scale: 1)
        let d = ring(frame, still), s = ring(frame, sharp)
        print("\(Int(speed))x saved frame \(n) against its single frame, round her: \(d) (against no Motion blur: \(s))")
        worst = max(worst, d); smear = min(smear, s)
      }
      #expect(worst < 0.004, "at \(Int(speed))x the saved smear is the single frame's: \(worst)")
      #expect(smear > 0.01, "at \(Int(speed))x there's a smear to compare: \(smear)")   // (0.019 to 0.021)
    }
  }

  /// A single frame (Renderer.frame(at:): a still for the editor, `va-render --frames`) of a sped-up piece with Motion
  /// blur draws its smear as the saved video does, from the footage frames it passes: it's near the saved video's
  /// frame there. (It stretched one footage frame's movement instead, the blocky smear.)
  @Test(.slow) func aSingleFrameOfASpedUpPieceIsTheSavedVideos() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("mb-single-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let clip = root.appendingPathComponent("v.mov")
    try await Self.writeClip(clip, frames: 60)
    let p: [String: Any] = ["clip": "v", "in": 0.5, "out": 1.5, "speed": 5.0, "motionBlur": ["blur": 100.0]]
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: ["format": ["width": Self.w, "height": Self.h, "fps": 30], "pieces": [p]]))
    var o = RenderOptions(); o.audio = false
    let saved = root.appendingPathComponent("saved.mp4")
    _ = try await Renderer(doc, media: ["v": clip]).render(to: saved, options: o)
    let frame = try await Self.grid(saved, 3)
    let still = try await Renderer(doc, media: ["v": clip]).frame(at: 3.0 / 30, scale: 1)
    let single = Self.sampled(still)
    // the ground well round her, where the smear is (her middle barely moves either way)
    var d = 0.0, n = 0
    for y in 0..<Self.h { for x in 0..<Self.w where (60.0...85.0).contains(hypot(Double(x) - 90, Double(y) - 160)) {
      d += Double(abs(frame[y * Self.w + x] - single[y * Self.w + x])); n += 1
    } }
    d /= Double(n) * 255
    print("single frame against the saved video's, round her: \(d)")
    #expect(d < 0.01, "the single frame's smear is the saved video's: \(d)")
  }

  /// Combining sped-up Motion blur (`accumulated`) with a mirrored-edge video effect (`rebound-swing`) must not collapse
  /// into flat or horizontally-streaked frames in Core Image's fused Metal graph.
  @Test func spedUpMotionBlurWithMirroredVideoEffectDoesNotStreak() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("mb-rebound-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let clip = root.appendingPathComponent("v.mov")
    try await Self.writeClip(clip, frames: 60)
    let p: [String: Any] = ["clip": "v", "in": 0.2, "out": 1.6, "speed": 3.0, "motionBlur": ["blur": 65.0, "blend": 55.0]]
    let fx: [String: Any] = ["id": "wiggle", "kind": "rebound-swing", "from": 0.0, "to": 0.4, "options": ["speed": "45", "amount": "45"], "images": []]
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: [
      "format": ["width": Self.w, "height": Self.h, "fps": 30], "pieces": [p], "creatorEffects": [fx],
    ]))
    let img = try await Renderer(doc, media: ["v": clip]).frame(at: 0.15, scale: 1)
    let g = Self.sampled(img)
    // Measure average horizontal adjacent-pixel delta across the middle band; barcode streaking collapses this to ~0.
    var hDiff = 0.0, count = 0
    for y in (Self.h / 4)..<(Self.h * 3 / 4) {
      for x in 1..<(Self.w - 1) {
        hDiff += Double(abs(g[y * Self.w + x] - g[y * Self.w + x - 1]))
        count += 1
      }
    }
    let meanHorizontalDelta = hDiff / Double(max(1, count))
    #expect(meanHorizontalDelta > 2.5, "frame must preserve horizontal detail under motion blur + rebound-swing, got \(meanHorizontalDelta)")
  }
}
