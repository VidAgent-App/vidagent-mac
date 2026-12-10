// The Library's moving pieces: drawn on the device in code when one is picked, at the video's own size, and written as
// a silent video that joins the video's media like a clip of your own.
// - Background: 10-second loops (the last frame leads into the first, so a copy laid after it carries on);
// - Green Screen: a graphic (a subscribe button, a heart, an arrow…) over plain green, for Chroma key on an overlay;
// - Intro & End: a countdown, The End, a title band, a circle opening or closing over green;
// - Transitions: shapes over green that cover the frame at their middle and leave it at their end, laid over a cut.
// Drawn the same every time (fixed seeds), so one made before at that size is used again rather than made twice. The
// newer styles are drawn in LibraryMotionMore.swift.
import Foundation
import CoreGraphics
import AVFoundation

public struct LibraryMotion: Sendable, Equatable, Identifiable {
  public enum Style: String, Sendable {
    /// A soft gradient of two colours slowly turning round.
    case turning
    /// Blurred lights drifting up over a dark ground, twinkling.
    case bokeh
    /// Snow falling over a dark blue night.
    case snow
    /// Bands of colour waving across a dark ground.
    case waves
    // more backgrounds (LibraryMotionMore.swift)
    case particles, lightLeaks, stars, confetti, grid, blobs
    // green screen
    case subscribe, heart, arrow, burst, confettiPop, tap
    // intro & end
    case countdown, theEnd, thanks, titleBars, circleOpen, circleClose
    // transitions
    case circleWipe, diagonalBars, stripes, doors
  }

  public enum Category: String, Sendable, CaseIterable {
    case greenScreen = "Green Screen", background = "Background", introEnd = "Intro & End", transitions = "Transitions"
    /// What its file is called after ("subscribe-green-screen.mp4").
    var suffix: String {
      switch self { case .background: "-background"; case .greenScreen: "-green-screen"; case .introEnd: "-title"; case .transitions: "-transition" }
    }
  }

  public let id: String
  public let name: String
  public let style: Style
  /// Its colours: the ground's, then what moves over it.
  public let colors: [LibraryCard.RGB]
  public let category: Category
  /// How long it is, seconds (a background 10).
  public let seconds: Double

  public init(id: String, name: String, style: Style, colors: [LibraryCard.RGB], category: Category = .background, seconds: Double = 10) {
    self.id = id; self.name = name; self.style = style; self.colors = colors; self.category = category; self.seconds = seconds
  }

  public static let fps = 30
  /// The green the green-screen pieces are drawn over, as a green screen's: Chroma key takes it out.
  public static let green = LibraryCard.RGB(hex: "#00FF00")!

  /// Whether it loops (a background), its end leading into its start.
  public var loops: Bool { category == .background }
  /// The moment its tile shows: where its graphic is in view.
  public var stillAt: Double {
    switch category { case .background: seconds * 0.3; case .greenScreen: seconds * 0.5; case .introEnd: seconds * 0.6; case .transitions: seconds * 0.25 }
  }

  /// The name its video has in the video's media ("bokeh-background.mp4", "heart-green-screen.mp4").
  public var fileStem: String { id + category.suffix }

  /// Those in `category`, in the Library's order.
  public static func all(in category: Category) -> [LibraryMotion] { all.filter { $0.category == category } }

  private static func rgb(_ hexes: [String]) -> [LibraryCard.RGB] { hexes.map { LibraryCard.RGB(hex: $0)! } }

  /// The first set, in the Library's order.
  public static let all: [LibraryMotion] = [
    LibraryMotion(id: "turning", name: "Turning gradient, moving", style: .turning, colors: rgb(["#6A5CFF", "#FF7AB6"])),
    LibraryMotion(id: "bokeh", name: "Bokeh lights, moving", style: .bokeh, colors: rgb(["#0B0B14", "#FFD27A", "#FF8FB1", "#8FD3FF"])),
    LibraryMotion(id: "snow", name: "Snow, moving", style: .snow, colors: rgb(["#0E1A3A", "#24407A", "#FFFFFF"])),
    LibraryMotion(id: "waves", name: "Waves, moving", style: .waves, colors: rgb(["#071A2B", "#22D3B6", "#3B82F6", "#A855F7"])),
  ] + more

  // MARK: drawing

  /// Its frame at `t` seconds (0…seconds), `width` × `height`, into `c` (y up, sRGB).
  func draw(_ c: CGContext, width w: Double, height h: Double, at t: Double) {
    // 0…1 over the clip, everything moving a whole number of cycles in it, so its end is its start
    let loop = (t / seconds).truncatingRemainder(dividingBy: 1)
    let box = CGRect(x: 0, y: 0, width: w, height: h)
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let ground = colors.first ?? LibraryCard.RGB(r: 0, g: 0, b: 0)
    c.setFillColor(ground.cg); c.fill(box)
    let unit = min(w, h)
    switch style {
    case .turning:
      guard colors.count > 1, let g = CGGradient(colorsSpace: space, colors: colors.map(\.cg) as CFArray, locations: nil) else { return }
      let (from, to) = LibraryCard.line(width: w, height: h, degrees: 360 * loop)
      c.drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    case .bokeh:
      var rng = Seeded(7)
      let lights = Array(colors.dropFirst())
      guard !lights.isEmpty else { return }
      for i in 0..<22 {
        let r = unit * (0.05 + 0.13 * rng.next())
        let x0 = rng.next() * w, y0 = rng.next() * (h + 2 * r)
        let sway = unit * 0.04 * rng.next(), phase = rng.next() * 2 * .pi
        // one trip up the frame in the clip's time, swaying side to side
        let y = (y0 + loop * (h + 2 * r)).truncatingRemainder(dividingBy: h + 2 * r) - r
        let x = x0 + sway * sin(2 * .pi * loop * 2 + phase)
        let twinkle = 0.55 + 0.45 * sin(2 * .pi * loop * Double(1 + i % 3) + phase)
        let col = lights[i % lights.count]
        let alpha = (0.35 + 0.4 * rng.next()) * twinkle
        soft(c, space: space, at: CGPoint(x: x, y: y), radius: r, color: col, alpha: alpha, core: 0.55)
      }
    case .snow:
      if colors.count > 1, let g = CGGradient(colorsSpace: space, colors: [colors[0].cg, colors[1].cg] as CFArray, locations: nil) {
        c.drawLinearGradient(g, start: CGPoint(x: w / 2, y: h), end: CGPoint(x: w / 2, y: 0), options: [])
      }
      var rng = Seeded(11)
      let flake = colors.last ?? LibraryCard.RGB(r: 1, g: 1, b: 1)
      for _ in 0..<140 {
        let r = unit * (0.003 + 0.009 * rng.next())
        let x0 = rng.next() * w, y0 = rng.next() * (h + 2 * r)
        let laps = Double(1 + Int(rng.next() * 3))
        let sway = unit * 0.02 * rng.next(), phase = rng.next() * 2 * .pi
        let y = (y0 - laps * loop * (h + 2 * r)).truncatingRemainder(dividingBy: h + 2 * r)
        let x = x0 + sway * sin(2 * .pi * loop * laps * 2 + phase)
        soft(c, space: space, at: CGPoint(x: x, y: (y < 0 ? y + h + 2 * r : y) - r), radius: r, color: flake, alpha: 0.5 + 0.45 * rng.next(), core: 0.6)
      }
    case .waves:
      let bands = Array(colors.dropFirst())
      for (i, col) in bands.enumerated() {                // the highest first, so each lower one waves in front of it
        let base = h * (0.72 - 0.2 * Double(i)), amp = h * 0.06, cycles = 1.0 + Double(i) * 0.5
        let phase = 2 * .pi * loop * Double(i % 2 == 0 ? 1 : -1) + Double(i)
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 0, y: 0))
        for s in stride(from: 0.0, through: w, by: max(2, w / 120)) {
          p.addLine(to: CGPoint(x: s, y: base + amp * sin(2 * .pi * cycles * s / w + phase)))
        }
        p.addLine(to: CGPoint(x: w, y: base + amp * sin(2 * .pi * cycles + phase)))
        p.addLine(to: CGPoint(x: w, y: 0))
        p.closeSubpath()
        c.addPath(p)
        c.setFillColor(CGColor(colorSpace: space, components: [CGFloat(col.r), CGFloat(col.g), CGFloat(col.b), 0.55])!)
        c.fillPath()
      }
    default:
      drawMore(c, width: w, height: h, at: t)
    }
  }

  /// A soft round light: full colour in its middle (`core` of its radius), fading to nothing at its edge.
  func soft(_ c: CGContext, space: CGColorSpace, at p: CGPoint, radius r: Double, color: LibraryCard.RGB, alpha: Double, core: Double) {
    let a = CGFloat(min(1, max(0, alpha))), rgb = [CGFloat(color.r), CGFloat(color.g), CGFloat(color.b)]
    guard let g = CGGradient(colorsSpace: space, colors: [
      CGColor(colorSpace: space, components: rgb + [a])!,
      CGColor(colorSpace: space, components: rgb + [a])!,
      CGColor(colorSpace: space, components: rgb + [0])!] as CFArray, locations: [0, CGFloat(core), 1]) else { return }
    c.drawRadialGradient(g, startCenter: p, startRadius: 0, endCenter: p, endRadius: r, options: [])
  }

  /// Its frame at `t` as a picture (the Library's tile, the tests).
  public func picture(width: Int, height: Int, at t: Double) -> CGImage? {
    guard let c = CGContext(data: nil, width: max(1, width), height: max(1, height), bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
    draw(c, width: Double(width), height: Double(height), at: t)
    return c.makeImage()
  }

  // MARK: the video

  /// Writes it as a video, `width` × `height` (rounded down to even), its `seconds` long, no sound: H.264, or HEVC past
  /// 1080p as the saved video (H.264 can't hold the biggest frames). `progress` 0…1. Cancelling stops it and leaves no
  /// file; so does the encoder failing (or stalling for half a minute), which throws.
  public func write(to url: URL, width: Int, height: Int, progress: (@Sendable (Double) -> Void)? = nil) async throws {
    let w = max(2, width / 2 * 2), h = max(2, height / 2 * 2), fps = Self.fps
    let frames = Int((seconds * Double(fps)).rounded())
    try? FileManager.default.removeItem(at: url)
    try Task.checkCancellation()                         // (stopped before it began: no encoder opened)
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let pixels = Double(w * h)
    let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [
      AVVideoCodecKey: Self.codec(width: w, height: h), AVVideoWidthKey: w, AVVideoHeightKey: h,
      AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: Int(pixels * Double(fps) * 0.1),   // 6 Mbps at 1080 × 1920
                                        AVVideoExpectedSourceFrameRateKey: fps],
      AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                  AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                  AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]])
    vIn.expectsMediaDataInRealTime = false
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vIn, sourcePixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
    writer.add(vIn)
    guard writer.startWriting() else { throw writer.error ?? RenderError("couldn't start writing the background") }
    writer.startSession(atSourceTime: .zero)
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    do {
      for f in 0..<frames {
        try Task.checkCancellation()
        let waiting = Date()
        while !vIn.isReadyForMoreMediaData {             // (a writer that failed is never ready again)
          guard writer.status == .writing else { throw writer.error ?? RenderError("the encoder stopped") }
          guard Date().timeIntervalSince(waiting) < 30 else { throw RenderError("the encoder stalled") }
          try await Task.sleep(for: .milliseconds(2))
        }
        guard let pool = adaptor.pixelBufferPool else { throw writer.error ?? RenderError("no frames to draw into") }
        var made: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
        guard let pb = made else { throw RenderError("no frame to draw into") }
        CVPixelBufferLockBaseAddress(pb, [])
        if let c = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
                             space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
          draw(c, width: Double(w), height: Double(h), at: Double(f) / Double(fps))
        }
        CVPixelBufferUnlockBaseAddress(pb, [])
        guard adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps))) else {
          throw writer.error ?? RenderError("couldn't write the background")
        }
        progress?(Double(f + 1) / Double(frames))
      }
    } catch {
      writer.cancelWriting(); try? FileManager.default.removeItem(at: url); throw error
    }
    vIn.markAsFinished()
    writer.endSession(atSourceTime: CMTime(value: CMTimeValue(frames), timescale: CMTimeScale(fps)))   // the last frame its 1/30 s
    await writer.finishWriting()
    guard writer.status == .completed else { try? FileManager.default.removeItem(at: url); throw writer.error ?? RenderError("couldn't finish the background") }
  }

  /// H.264 up to 1080p, HEVC past it, as the saved video's encoder is picked (Renderer: `hevc`).
  static func codec(width: Int, height: Int) -> AVVideoCodecType { width * height > 1920 * 1088 ? .hevc : .h264 }

  /// The video's own media already holding this background at `width` × `height`, made earlier: its id. Named
  /// `<fileStem>.mp4`, or `<fileStem>-2.mp4` and so on when another size was made first.
  public func made(in media: [(id: String, file: URL)], width: Int, height: Int) async -> String? {
    let w = max(2, width / 2 * 2), h = max(2, height / 2 * 2)
    for m in media where m.id == fileStem || (m.id.hasPrefix(fileStem + "-") && Int(m.id.dropFirst(fileStem.count + 1)) != nil) {
      let asset = AVURLAsset(url: m.file)
      guard m.file.pathExtension.lowercased() == "mp4",
            let track = try? await asset.loadTracks(withMediaType: .video).first,
            let size = try? await track.load(.naturalSize),
            let length = try? await asset.load(.duration).seconds else { continue }
      // (and as long as one, so a clip of someone's own that happens to have the name isn't taken for it)
      if Int(size.width) == w && Int(size.height) == h && abs(length - seconds) < 0.05 { return m.id }
    }
    return nil
  }
}

/// The same numbers every time from the same seed (xorshift), 0…1.
struct Seeded {
  private var s: UInt64
  init(_ seed: UInt64) { s = seed &* 0x9E3779B97F4A7C15 | 1 }
  mutating func next() -> Double {
    s ^= s << 13; s ^= s >> 7; s ^= s << 17
    return Double(s >> 11) / Double(1 << 53)
  }
}
