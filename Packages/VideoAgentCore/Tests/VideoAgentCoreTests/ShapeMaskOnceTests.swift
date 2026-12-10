import Testing
import Foundation
import CoreImage
import AVFoundation
@testable import VideoAgentCore

/// A mask's coverage is applied exactly once, whatever else is on the clip: a half-covered pixel's alpha
/// is the same with and without each look that goes through the mask's path, on a photo and on a video clip. The alpha is
/// read from two renders, over black and over white (a = 1 − (white − black), in linear light), so a look's colour change
/// doesn't matter. And one function fills in a saved mask's left-out fields for the drawing, the numbers and every
/// gesture.
@Suite(.media) struct ShapeMaskOnceTests {
  static func linear(_ image: CGImage, _ x: Int, _ y: Int) -> [Double] {
    var px = [Float](repeating: 0, count: 4)
    PictureColor.context.render(CIImage(cgImage: image), toBitmap: &px, rowBytes: 16, bounds: CGRect(x: x, y: image.height - 1 - y, width: 1, height: 1),
                                format: .RGBAf, colorSpace: CGColorSpace(name: CGColorSpace.linearSRGB))
    return px.prefix(3).map(Double.init)
  }
  /// How much of the piece covers (x, y) at t: over black and over white.
  static func alpha(_ doc: (String) throws -> EditDocument, media: [String: URL], at t: Double, _ points: [(Int, Int)],
                    cutout: Bool = false) async throws -> [Double] {
    func render(_ bg: String) async throws -> CGImage {
      let r = Renderer(try doc(bg), media: media)
      if cutout {          // Remove BG keeps the left half of the picture
        r.clipBackgroundMask = { image in
          let e = image.extent
          return CIImage(color: .white).cropped(to: CGRect(x: e.minX, y: e.minY, width: e.width / 2, height: e.height)).composited(over: CIImage(color: .black).cropped(to: e))
        }
      }
      return try await r.frame(at: t, scale: 1)
    }
    let black = try await render("#000000"), white = try await render("#ffffff")
    return points.map { p in
      let b = linear(black, p.0, p.1), w = linear(white, p.0, p.1)
      return 1 - zip(w, b).map { $0 - $1 }.reduce(0, +) / 3
    }
  }
  static func decode(_ edit: [String: Any]) throws -> EditDocument {
    try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: edit))
  }

  /// The looks that go through the mask's path, as piece fields, and what each should leave the alpha at (a share of
  /// the mask's own).
  static let looks: [(String, [String: Any], Double, Bool)] = [
    ("adjustments", ["grade": ["exposure": 0.6, "contrast": 1.3, "saturation": 1.4, "temperature": 0.3, "fade": 0.3]], 1, false),
    ("a filter that glows", ["grade": ["filter": "Glow"]], 1, false),
    ("a blur in its look (it spreads)", ["grade": ["blur": 20]], 1, false),
    ("Video quality", ["quality": ["enhance": 2, "denoise": 2]], 1, false),
    ("Remove BG", ["background": ["background": "#00ff00"]], 1, true),
    ("Remove BG with Stroke", ["background": ["background": "#00ff00", "outline": ["style": "solid", "color": "#ffd60a", "size": 60]]], 1, true),
    ("Opacity 50 %", ["opacity": 0.5], 0.5, false),
  ]

  /// Each point's alpha is the mask's own (times Opacity). A blur in the look softens the edge itself, so there it only
  /// has to stay half way on the line and never cover more than the mask does (nothing spreads past it).
  static func check(_ path: String, _ name: String, _ points: [(Int, Int)], _ got: [Double], _ plain: [Double], _ share: Double) {
    for (i, p) in points.enumerated() {
      if name.contains("blur") && i != 0 {
        #expect(got[i] <= plain[i] + 0.02, "\(path), \(name), \(p): \(got[i]) covers more than the mask's \(plain[i])")
      } else {
        #expect(abs(got[i] - plain[i] * share) < 0.035, "\(path), \(name), \(p): \(got[i]) against \(plain[i] * share)")
      }
    }
  }

  @Test func aPhotosMaskCoversOnceWhateverLookItHas() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("mask-once-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let a = try ShapeMaskTests.photo(in: root, CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    // a feathered line across the middle: half covered on it, about three quarters 15 px above, a sliver 25 px below
    let points = [(80, 90), (80, 75), (80, 115), (240, 90)]
    func doc(_ extra: [String: Any]) -> (String) throws -> EditDocument {
      { bg in
        var p: [String: Any] = ["clip": "a", "in": 0.0, "out": 2.0, "pushIn": 0.0, "mask": ["kind": "horizontal", "feather": 60]]
        for (k, v) in extra { p[k] = v }
        return try Self.decode(["format": ["width": 320, "height": 180, "fps": 20], "background": bg, "pieces": [p]])
      }
    }
    let plain = try await Self.alpha(doc([:]), media: ["a": a], at: 1, points)
    #expect(abs(plain[0] - 0.5) < 0.1 && plain[1] > plain[0] + 0.1 && plain[2] < plain[0] - 0.1, "a feathered edge to test on: \(plain)")
    for (name, extra, share, cutout) in Self.looks {
      let got = try await Self.alpha(doc(extra), media: ["a": a], at: 1, points, cutout: cutout)
      Self.check("photo", name, points, got, plain, share)
    }
  }

  @Test func aVideoClipsMaskCoversOnceWhateverLookItHas() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("va-mask-once-\(UUID().uuidString).mov")
    defer { try? FileManager.default.removeItem(at: url) }
    try await ShapeMaskTests.writeClip(url)
    let points = [(45, 160), (45, 145), (45, 185), (135, 160)]
    func doc(_ extra: [String: Any]) -> (String) throws -> EditDocument {
      { bg in
        var p: [String: Any] = ["clip": "v", "in": 0.0, "out": 1.0, "crop": ["x": 0, "y": 0, "w": 180, "h": 320], "mask": ["kind": "horizontal", "feather": 60]]
        for (k, v) in extra { p[k] = v }
        return try Self.decode(["format": ["width": 180, "height": 320, "fps": 30], "background": bg, "pieces": [p]])
      }
    }
    let plain = try await Self.alpha(doc([:]), media: ["v": url], at: 0.5, points)
    #expect(abs(plain[0] - 0.5) < 0.1 && plain[1] > plain[0] + 0.1, "a feathered edge to test on: \(plain)")
    for (name, extra, share, cutout) in Self.looks {
      let got = try await Self.alpha(doc(extra), media: ["v": url], at: 0.5, points, cutout: cutout)
      Self.check("clip", name, points, got, plain, share)
    }
  }

  /// Through a fade out of a graded, masked photo: it covers as the frame before the fade did. Read from
  /// how much of the background shows in the blend, against the same with a mask that hides everything.
  @Test func aTransitionOutOfAMaskedClipCoversOnce() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("mask-once-tr-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let a = try ShapeMaskTests.photo(in: root, CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    let b = root.appendingPathComponent("b.png")
    let c = try #require(CGContext(data: nil, width: 320, height: 180, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                   bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    c.setFillColor(CGColor(red: 0, green: 0.5, blue: 0, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 320, height: 180))
    try Frames.writePNG(#require(c.makeImage()), to: b)
    let points = [(80, 90), (80, 75)]
    func doc(_ mask: [String: Any], transition: Bool = true) -> (String) throws -> EditDocument {
      { bg in
        try Self.decode(["format": ["width": 320, "height": 180, "fps": 20], "background": bg,
                         "pieces": [["clip": "a", "in": 0.0, "out": 2.0, "pushIn": 0.0, "mask": mask, "grade": ["exposure": 0.5]],
                                    ["clip": "b", "in": 0.0, "out": 2.0, "pushIn": 0.0]],
                         "transitions": transition ? [["at": 2.0, "kind": "fade", "dur": 0.6]] : []])
      }
    }
    let media = ["a": a, "b": b]
    let before = try await Self.alpha(doc(["kind": "horizontal", "feather": 60], transition: false), media: media, at: 1.9, points)
    func showing(_ mask: [String: Any]) async throws -> [Double] { try await Self.alpha(doc(mask), media: media, at: 1.85, points).map { 1 - $0 } }
    let masked = try await showing(["kind": "horizontal", "feather": 60]), hidden = try await showing(["kind": "horizontal", "y": -0.5])
    for i in points.indices {
      let held = 1 - masked[i] / max(0.001, hidden[i])
      #expect(hidden[i] > 0.1 && abs(held - before[i]) < 0.05, "\(points[i]): held \(held), before the cut \(before[i]) (\(masked[i]) of \(hidden[i]))")
    }
  }

  // MARK: one geometry

  @Test func aMaskSavedWithOnlyItsKindIsDrawnReadAndMovedFromOneGeometry() {
    let aspect = 9.0 / 16.0, box = CGRect(x: 0, y: 0, width: 540, height: 960)
    for k in ShapeMasks.Kind.allCases {
      let bare = EditDocument.ShapeMask(kind: k.rawValue), full = ShapeMasks.made(k, aspect: aspect)
      let g = ShapeMasks.geometry(bare, aspect: aspect)!
      #expect(g == ShapeMasks.geometry(full, aspect: aspect)!, "\(k): its left-out fields are its first ones")
      #expect(ShapeMaskTests.drawn(bare) == ShapeMaskTests.drawn(full), "\(k): drawn the same")
      #expect(ShapeMasks.halfSize(bare, in: box) == ShapeMasks.halfSize(full, in: box))
      // every gesture at rest leaves it where it was
      for (name, after) in [("pinch at 1", ShapeMasks.pinched(bare, aspect: aspect, scale: 1)),
                            ("move by 0", ShapeMasks.moved(bare, aspect: aspect, dx: 0, dy: 0)),
                            ("turn by 0", ShapeMasks.turned(bare, aspect: aspect, degrees: 0)),
                            ("↔ and ↕ by 0", ShapeMasks.stretched(bare, in: box)),
                            ("feather by 0", ShapeMasks.feathered(bare, aspect: aspect, by: 0)),
                            ("corners by 0", ShapeMasks.rounded(bare, aspect: aspect, by: 0)),
                            ("a number set to itself", ShapeMasks.with(bare, aspect: aspect) { _ in })] {
        #expect(ShapeMasks.geometry(after, aspect: aspect) == g, "\(k): \(name)")
      }
      if k.sized {
        let big = ShapeMasks.geometry(ShapeMasks.pinched(bare, aspect: aspect, scale: 1.5), aspect: aspect)!
        #expect(abs(big.w - g.w * 1.5) < 0.002 && abs(big.h - g.h * 1.5) < 0.002, "\(k): a pinch keeps its shape: \(big) from \(g)")
        let taller = ShapeMasks.geometry(ShapeMasks.stretched(bare, in: box, up: 48), aspect: aspect)!
        #expect(abs(taller.h - (g.h + 0.1)) < 0.002 && taller.w == g.w, "\(k): ↕ from what's drawn")
      }
      // a shape picked after it starts from it too
      let next = ShapeMasks.geometry(ShapeMasks.made(.heart, aspect: aspect, from: bare), aspect: aspect)!
      if k.sized { #expect(next.w == g.w && next.h == g.h, "\(k) → heart keeps the drawn size") }
    }
    #expect(ShapeMasks.geometry(EditDocument.ShapeMask(kind: "circle"), aspect: aspect)?.h == 0.141, "on 9:16 a circle starts 0.141 of the height tall: round, a quarter of the width")
  }
}
