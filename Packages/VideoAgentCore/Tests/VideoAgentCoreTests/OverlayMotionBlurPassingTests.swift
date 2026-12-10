import Testing
import Foundation
import CoreImage
import AVFoundation
@testable import VideoAgentCore

/// A sped-up overlay video's Motion blur, made from the footage frames each frame of it passes as the main clip's is:
/// the same zoom out at 5x as a full-frame overlay comes out as it does as the main clip, in the saved video and in a
/// single frame. (It stretched one footage frame's movement by the speed: the mosaic.)
@Suite(.media) struct OverlayMotionBlurPassingTests {
  typealias Z = MotionBlurPassingRenderTests
  static func doc(_ overlay: Bool, reversed: Bool = false) throws -> EditDocument {
    var blurred: [String: Any] = ["clip": "v", "in": 0.5, "out": 1.5, "speed": 5.0, "motionBlur": ["blur": 100.0]]
    if reversed { blurred["reverse"] = true }
    var e: [String: Any] = ["format": ["width": Z.w, "height": Z.h, "fps": 30]]
    if overlay {
      e["pieces"] = [["clip": "v", "in": 0.0, "out": 1.0]]
      e["clipOverlays"] = [blurred.merging(["from": 0.0, "x": 0.5, "y": 0.5, "size": 1.0]) { a, _ in a }]
    } else {
      e["pieces"] = [blurred]
    }
    return try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: e))
  }
  static func ring(_ a: [Int], _ b: [Int]) -> Double {
    var d = 0.0, k = 0
    for y in 0..<Z.h { for x in 0..<Z.w where (60.0...85.0).contains(hypot(Double(x) - 90, Double(y) - 160)) {
      d += Double(abs(a[y * Z.w + x] - b[y * Z.w + x])); k += 1
    } }
    return d / Double(k) / 255
  }

  @Test(.slow) func aSpedUpOverlaySmearsAsTheMainClipDoes() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("ov-passing-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let clip = root.appendingPathComponent("v.mov")
    try await Z.writeClip(clip, frames: 60)
    var o = RenderOptions(); o.audio = false
    let main = root.appendingPathComponent("main.mp4"), over = root.appendingPathComponent("overlay.mp4")
    _ = try await Renderer(try Self.doc(false), media: ["v": clip]).render(to: main, options: o)
    _ = try await Renderer(try Self.doc(true), media: ["v": clip]).render(to: over, options: o)
    var saved = 0.0, single = 0.0
    for n in [1, 3, 5] {
      let m = try await Z.grid(main, n), v = try await Z.grid(over, n)
      let still = Z.sampled(try await Renderer(try Self.doc(true), media: ["v": clip]).frame(at: Double(n) / 30, scale: 1))
      let a = Self.ring(m, v), b = Self.ring(v, still)
      print("overlay frame \(n): against the main clip's \(a), its single frame against its saved \(b)")
      saved = max(saved, a); single = max(single, b)
    }
    #expect(saved < 0.01, "the overlay's saved smear is the main clip's: \(saved)")
    #expect(single < 0.01, "the overlay's single frame is its saved video's: \(single)")
  }

  /// A reversed sped-up overlay smears as the same reversed piece does on the main track: from the frames of its reversed
  /// copy each frame of it passes, read forwards, each smeared by the copy's own movement, in the saved video and in a
  /// single frame.
  @Test(.slow) func aReversedSpedUpOverlaySmearsAsTheMainClipDoes() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("ov-passing-rev-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let clip = root.appendingPathComponent("v.mov")
    try await Z.writeClip(clip, frames: 60)
    var o = RenderOptions(); o.audio = false
    func renderer(_ overlay: Bool) throws -> Renderer {
      let r = Renderer(try Self.doc(overlay, reversed: true), media: ["v": clip]); r.reversedDir = root; return r
    }
    let main = root.appendingPathComponent("main.mp4"), over = root.appendingPathComponent("overlay.mp4")
    _ = try await renderer(false).render(to: main, options: o)
    _ = try await renderer(true).render(to: over, options: o)
    var saved = 0.0, single = 0.0
    for n in [1, 3, 5] {
      let m = try await Z.grid(main, n), v = try await Z.grid(over, n)
      let still = Z.sampled(try await renderer(true).frame(at: Double(n) / 30, scale: 1))
      let a = Self.ring(m, v), b = Self.ring(v, still)
      print("reversed overlay frame \(n): against the main clip's \(a), its single frame against its saved \(b)")
      saved = max(saved, a); single = max(single, b)
    }
    #expect(saved < 0.01, "the reversed overlay's saved smear is the main clip's: \(saved)")
    #expect(single < 0.01, "the reversed overlay's single frame is its saved video's: \(single)")
  }

  /// Past 30x each frame of the video jumps over a second of the overlay's footage and its reader starts again there:
  /// from far enough back for the footage frames its smear reaches before the frame showing, so its saved smear is its
  /// single frame's (which reads them) at 50x as at 5x.
  @Test(.slow) func aSpedUpOverlayPast30xSmearsAsItsSingleFrame() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("ov-past30-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let clip = root.appendingPathComponent("v.mov")
    try await Z.writeClip(clip, frames: 600, step: 0.05)     // (20 s; 0.15 % a frame)
    let over: [String: Any] = ["clip": "v", "in": 0.0, "out": 19.9, "speed": 50.0, "motionBlur": ["blur": 100.0],
                               "from": 0.0, "x": 0.5, "y": 0.5, "size": 1.0]
    func doc(_ o: [String: Any]) throws -> EditDocument {
      try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: [
        "format": ["width": Z.w, "height": Z.h, "fps": 30], "pieces": [["clip": "v", "in": 0.0, "out": 1.0]], "clipOverlays": [o]]))
    }
    var plain = over; plain["motionBlur"] = nil
    let blurred = try doc(over), sharp = try doc(plain)
    var o = RenderOptions(); o.audio = false
    let saved = root.appendingPathComponent("saved.mp4")
    _ = try await Renderer(blurred, media: ["v": clip]).render(to: saved, options: o)
    var worst = 0.0, smear = 1.0
    for n in [2, 4] {
      let frame = try await Z.grid(saved, n)
      let still = Z.sampled(try await Renderer(blurred, media: ["v": clip]).frame(at: Double(n) / 30, scale: 1))
      let none = Z.sampled(try await Renderer(sharp, media: ["v": clip]).frame(at: Double(n) / 30, scale: 1))
      let d = Self.ring(frame, still), s = Self.ring(frame, none)
      print("50x overlay saved frame \(n) against its single frame: \(d) (against no Motion blur: \(s))")
      worst = max(worst, d); smear = min(smear, s)
    }
    #expect(worst < 0.004, "at 50x the overlay's saved smear is its single frame's: \(worst)")
    #expect(smear > 0.01, "at 50x there's a smear to compare: \(smear)")
  }
}
