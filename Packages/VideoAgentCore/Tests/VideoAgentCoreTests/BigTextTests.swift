// A text far past the frame, to zoom through a letter: drawn only where it's on screen past Graphics.wholeUpTo, its
// lines kept as they break at 300.
import Testing
import CoreGraphics
import CoreImage
import Foundation
import Darwin
@testable import VideoAgentCore

@Suite(.serialized) struct BigTextTests {
  private let frame = CGRect(x: 0, y: 0, width: 1080, height: 1920)

  @Test func theWindowIsTheFrameMappedBack() {
    // unmoved: the frame itself (a pixel's room round it)
    let still = Graphics.textWindow(frame: frame, centre: CGPoint(x: 540, y: 960), dx: 0, dy: 0, turn: 0, scaleX: 1, scaleY: 1)
    #expect(still == frame.insetBy(dx: -1, dy: -1))
    // moved 100 right: the window is 100 to the left in the text's own place
    let moved = Graphics.textWindow(frame: frame, centre: CGPoint(x: 540, y: 960), dx: 100, dy: 0, turn: 0, scaleX: 1, scaleY: 1)
    #expect(abs(moved.minX - -101) < 1e-9 && abs(moved.maxX - 981) < 1e-9)
    // scaled 2 about the middle: half the frame round the middle
    let grown = Graphics.textWindow(frame: frame, centre: CGPoint(x: 540, y: 960), dx: 0, dy: 0, turn: 0, scaleX: 2, scaleY: 2)
    #expect(abs(grown.minX - 269) < 1e-9 && abs(grown.width - 542) < 1e-9 && abs(grown.minY - 479) < 1e-9)
    // turned a quarter: the frame lies on its side
    let turned = Graphics.textWindow(frame: frame, centre: CGPoint(x: 540, y: 960), dx: 0, dy: 0, turn: 90, scaleX: 1, scaleY: 1)
    #expect(abs(turned.width - 1922) < 1e-6 && abs(turned.height - 1082) < 1e-6)
  }

  @Test func aBigPlainTextIsDrawnOnlyOnScreen() throws {
    // white words, 5000 px: its letters many times the frame; drawn for the frame only
    var b = EditDocument.TextBlock(lines: ["ZOOM"], size: 5000, top: -1500, from: 0, to: 3)
    b.style = "plain"
    let r = try #require(Graphics.textBlock(b, frameW: 1080, window: frame))
    #expect(r.image.width <= 1080 + 2 * 40 + 2 && r.image.height <= 1920 + 2 * 40 + 2, "\(r.image.width)×\(r.image.height)")
    #expect(r.origin.x >= -41 && r.origin.y >= -41)
    // it isn't empty: the letters' white is in it
    #expect(Self.lit(r.image) > 0.01, "nothing drawn")
    // no window: the whole picture as always (a text no bigger than wholeUpTo ignores one)
    var small = b; small.size = 120; small.top = 800
    let whole = try #require(Graphics.textBlock(small, frameW: 1080)), withWindow = try #require(Graphics.textBlock(small, frameW: 1080, window: frame))
    #expect(whole.image.width == withWindow.image.width && whole.image.height == withWindow.image.height && whole.origin == withWindow.origin)
  }

  @Test func aBigStyledTextIsDrawnEnlargedOnScreen() throws {
    var b = EditDocument.TextBlock(lines: ["ZOOM"], size: 4000, top: -1200, from: 0, to: 3)
    b.look = Cover.Look(fill: "#FFFFFF", outline: 0.08)
    let r = try #require(Graphics.textBlock(b, frameW: 1080, window: frame))
    #expect(r.image.width <= 1082 && r.image.height <= 1922)
    #expect(Self.lit(r.image) > 0.01, "nothing drawn")
  }

  @Test func itsLinesBreakAsAt300() {
    // two words on one line at 300 stay on one line far past it (a plain text and a label: measured at their own size
    // they'd break word by word and move the letter zoomed into)
    for style in ["plain", "label"] {
      var b = EditDocument.TextBlock(lines: ["I AM"], size: 300, top: 800, from: 0, to: 3)
      b.style = style
      var big = b; big.size = 2000
      #expect(Graphics.fitted(b, frameW: 1080).lines == ["I AM"], "\(style) at 300")
      #expect(Graphics.fitted(big, frameW: 1080).lines == ["I AM"] && Graphics.fitted(big, frameW: 1080).top == 800, "\(style) at 2000")
    }
    // and one that breaks at 300 breaks the same way past it
    var long = EditDocument.TextBlock(lines: ["ZOOM THROUGH"], size: 300, top: 800, from: 0, to: 3)
    long.style = "plain"
    var big = long; big.size = 6000
    #expect(Graphics.fitted(big, frameW: 1080).lines == Graphics.fitted(long, frameW: 1080).lines)
  }

  @Test func aSquashOrAFlipMapsEachWayOnItsOwn() {
    // squashed 2 across about a middle 3000 px to the left: the frame is half as far out and half as wide
    let squashed = Graphics.textWindow(frame: frame, centre: CGPoint(x: -3000, y: 960), dx: 0, dy: 0, turn: 0, scaleX: 2, scaleY: 1)
    #expect(abs(squashed.minX - (-3000 + 3000 / 2 - 1)) < 1e-6 && abs(squashed.width - (1080 / 2 + 2)) < 1e-6)
    #expect(abs(squashed.height - 1922) < 1e-6)
    // flipped (−1 across): mirrored about the middle
    let flipped = Graphics.textWindow(frame: frame, centre: CGPoint(x: 0, y: 960), dx: 0, dy: 0, turn: 0, scaleX: -1, scaleY: 1)
    #expect(abs(flipped.minX - -1081) < 1e-6 && abs(flipped.maxX - 1) < 1e-6)
  }

  @Test func anEffectsReachWidensTheWindow() {
    var f = TextFrame.still
    #expect(Graphics.effectReach(f, size: 6000, scale: 1, lookEffect: false) == 0)
    f.glow = 20; f.blur = 4
    #expect(Graphics.effectReach(f, size: 6000, scale: 0.5, lookEffect: false) == 3 * 24 * 0.5)
    #expect(Graphics.effectReach(.still, size: 6000, scale: 1, lookEffect: true) == 3000, "a moving look's flames: half its size")
  }

  @Test func aHugeWindowIsDrawnSmaller() throws {
    // a 6000 px label scaled down to a hundredth: its window is enormous; it's drawn under largestWindow's pixels and
    // shown enlarged
    var b = EditDocument.TextBlock(lines: ["ZOOM"], size: 6000, top: 0, from: 0, to: 3)
    b.color = "#FF0000"
    // (its words' middle, about 3960 px down, moved to the frame's middle)
    let window = Graphics.textWindow(frame: frame, centre: CGPoint(x: 540, y: 3960), dx: 0, dy: -3000, turn: 0, scaleX: 0.01, scaleY: 0.01)
    let r = try #require(Graphics.textBlock(b, frameW: 1080, window: window))
    #expect(Double(r.image.width * r.image.height) <= Graphics.largestWindow * 1.01 && r.scale < 1, "\(r.image.width)×\(r.image.height) at \(r.scale)")
    #expect(Self.lit(r.image) > 0.05)
  }

  @Test func theLimitIsFarPastTheFrame() {
    #expect(TimelineCut.largestText == 10_000)
    #expect(TimelineCut.keyframedTextSizes.upperBound == 10_000 && TimelineCut.textSizes.upperBound == 10_000)
  }

  /// The worst case, measured: a styled text (outline and glow) at the top, 10 000 px, in a 4K save (2160 × 3840), its
  /// middle on the frame, turned a little; each frame's time and how much more memory the process holds. Printed, and
  /// held only to 3 s a frame and 1 GB more (the whole process's memory: other suites run beside this one in
  /// a full run), far above what it takes, so only a gross change fails.
  @Test func theWorstCaseCostsAFramesPicture() throws {
    let json = ##"{"format":{"width":2160,"height":3840,"fps":30},"pieces":[{"clip":"a","in":0,"out":3}],"texts":[{"lines":["ZOOM"],"size":10000,"top":-4000,"from":0,"to":3,"rotate":5,"look":{"fill":"#FFFFFF","outline":0.08,"outlineColor":"#000000","glow":0.3,"glowColor":"#00AAFF"}}]}"##
    let doc = try JSONDecoder().decode(EditDocument.self, from: Data(json.utf8))
    let f = CGRect(x: 0, y: 0, width: 2160, height: 3840), ctx = CIContext()
    let renderer = Renderer(doc, media: [:])
    let before = Self.footprint()
    var times: [Double] = [], peak = before
    for n in 0..<3 {
      let start = Date()
      let drawn = renderer.drawnText(0, over: CIImage(color: .black).cropped(to: f), t: 1 + Double(n) / 30, scale: 1)
      _ = ctx.createCGImage(drawn, from: f)
      times.append(Date().timeIntervalSince(start))
      peak = max(peak, Self.footprint())
    }
    let more = Double(peak - before) / 1_000_000
    print("WORST CASE 4K styled 10000 px: frames \(times.map { String(format: "%.0f ms", $0 * 1000) }), +\(String(format: "%.0f", more)) MB")
    #expect(times.max()! < 3.0 && more < 1000, "\(times) s, +\(more) MB")
  }

  /// The process's memory footprint, bytes.
  static func footprint() -> UInt64 {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let r = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
    return r == KERN_SUCCESS ? info.phys_footprint : 0
  }

  /// The saved video's drawing of a red label 6000 px over black: the frame's corners are in it (label or letters), and
  /// none of it took a picture bigger than the frame's.
  @Test func theRendererFillsTheFrameWithIt() throws {
    var t = EditDocument.TextBlock(lines: ["O"], size: 6000, top: -3000, from: 0, to: 3)
    t.color = "#FF0000"
    let json = """
    {"format":{"width":1080,"height":1920,"fps":30},"pieces":[{"clip":"a","in":0,"out":3}],"texts":[]}
    """
    var doc = try JSONDecoder().decode(EditDocument.self, from: Data(json.utf8))
    doc.texts = [t]
    let drawn = Renderer(doc, media: [:]).drawnText(0, over: CIImage(color: .black).cropped(to: frame), t: 1, scale: 1)
    let ctx = CIContext()
    let px = try #require(ctx.createCGImage(drawn, from: CGRect(x: 0, y: 0, width: 4, height: 4)))
    #expect(Self.lit(px) > 0.5, "the bottom-left corner should be under the label")
  }

  /// Zooming a multi-word title via Basic › Zoom or pinch locks `wrapSize` so lines stay horizontal instead of stacking
  /// vertically; `needsWindow` triggers for wide single-line titles even under `wholeUpTo` so ends aren't clipped.
  @Test func zoomedMultiWordTitleStaysOneLineWithWrapSize() throws {
    var b = EditDocument.TextBlock(lines: ["MOMENTS OF 2026"], size: 520, top: 60, from: 0, to: 7)
    b.font = "Archivo Black"; b.style = "plain"; b.color = "#ffffff"; b.align = "center"
    // Without wrapSize: legacy behavior breaks into multiple lines at wrapsUpTo (300 px)
    #expect(Graphics.fitted(b, frameW: 1280).lines.count > 1)
    // With wrapSize locked at default text size (~83 px): stays one horizontal line far wider than the 1280 px frame
    b.wrapSize = 83.2
    let fit = Graphics.fitted(b, frameW: 1280)
    #expect(fit.lines == ["MOMENTS OF 2026"] && fit.top == 60)
    let bounds = Graphics.textBounds(b, frameW: 1280)
    #expect(bounds.width > 3000, "single-line 520 px title should span >3000 px, got \(bounds.width)")
    #expect(Graphics.needsWindow(b, frameW: 1280))
    // Even under wholeUpTo (220 px), wide unwrapped title still needs windowed drawing so ends aren't cropped
    var mid = b; mid.size = 220
    #expect(Graphics.fitted(mid, frameW: 1280).lines == ["MOMENTS OF 2026"])
    #expect(Graphics.needsWindow(mid, frameW: 1280))
    let midFrame = CGRect(x: 0, y: 0, width: 1280, height: 720)
    let midBounds = Graphics.textBounds(mid, frameW: 1280)
    let midWin = Graphics.textWindow(frame: midFrame, centre: CGPoint(x: midBounds.midX, y: midBounds.midY), dx: -800, dy: 0, turn: 0, scaleX: 1, scaleY: 1)
    let r = try #require(Graphics.textBlock(mid, frameW: 1280, window: midWin))
    #expect(Self.lit(r.image) > 0.05, "shifted right end of 220 px wide single-line title must draw unclipped")
    // TimelineCut round-trip: preserves wrapSize through JSON apply, split, and duplicate; Styles › Size clears it
    let raw: [String: Any] = [
      "format": ["width": 1280, "height": 720, "fps": 30],
      "pieces": [["clip": "c", "in": 0.0, "out": 7.0]],
      "texts": [["lines": ["MOMENTS OF 2026"], "size": 520.0, "top": 60.0, "from": 0.0, "to": 7.0, "wrapSize": 83.2]],
    ]
    var cut = TimelineCut(edit: raw, sourceLength: ["c": 7.0])
    #expect(cut.texts.count == 1 && cut.texts[0].wrapSize == 83.2)
    let out = cut.apply(to: raw)
    let saved = (out["texts"] as? [[String: Any]])?.first
    #expect(saved?["wrapSize"] as? Double == 83.2)
    #expect(cut.splitText(0, at: 3.5) != nil)
    #expect(cut.texts.count == 2 && cut.texts[0].wrapSize == 83.2 && cut.texts[1].wrapSize == 83.2)
    cut.setTextSize(0, 120)
    #expect(cut.texts[0].wrapSize == nil, "Styles › Size clears wrapSize lock")
  }

  /// The share of `image`'s pixels that aren't black or clear.
  static func lit(_ image: CGImage) -> Double {
    let w = image.width, h = image.height
    guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = c.data else { return 0 }
    c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    let p = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
    var n = 0
    for i in 0..<(w * h) where Int(p[i * 4]) + Int(p[i * 4 + 1]) + Int(p[i * 4 + 2]) > 60 { n += 1 }
    return Double(n) / Double(max(1, w * h))
  }
}
