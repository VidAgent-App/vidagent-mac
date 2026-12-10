// Save the video as a GIF: the export settings' GIF tab. The GIF is made from the same render as the saved video (the
// Renderer, at the GIF's size and frame rate, with no sound), its frames then written one by one into an animated GIF
// that plays on a loop (GIFWriter: a frame at a time, so memory stays at about one frame whatever the length).
//
// A GIF is many times the size of the same video (every frame is a picture of its own, in at most 256 colours), so it's
// made at 320p and 15 frames a second unless picked otherwise, and from at most the first `longestSeconds` of the video.
import Foundation
import AVFoundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers

public struct GIFExport: Sendable, Equatable {
  /// The resolution stops, the GIF's shorter side in pixels (as the video's resolution is counted).
  public static let shortSides = [240, 320, 480, 640]
  /// The frame rate stops. A GIF counts time in hundredths of a second, and 10, 20 and 25 fit it exactly; 15 is close
  /// (its frames alternate 7 and 6 hundredths, so the whole is the right length).
  public static let frameRates = [10, 15, 20, 25]
  public static let defaultShortSide = 320
  public static let defaultFPS = 15
  /// The longest GIF made: a longer video gives the GIF of its first this many seconds (the panel says so).
  public static let longestSeconds = 30.0

  public var shortSide: Int
  public var fps: Int

  /// Off-stop values land on the nearest stop.
  public init(shortSide: Int = GIFExport.defaultShortSide, fps: Int = GIFExport.defaultFPS) {
    self.shortSide = Self.nearest(shortSide, in: Self.shortSides)
    self.fps = Self.nearest(fps, in: Self.frameRates)
  }

  static func nearest(_ v: Int, in stops: [Int]) -> Int { stops.min { abs($0 - v) < abs($1 - v) } ?? stops[0] }

  /// The GIF's picture for an edit of this size: the short side `shortSide`, the long side in proportion (even, as the
  /// render it's made from is), as the video's resolution is worked out (ExportSettings.output).
  public func output(width: Int, height: Int) -> (scale: Double, width: Int, height: Int) {
    ExportSettings.output(width: width, height: height, shortSide: shortSide)
  }

  /// How long the GIF is for a video of `duration` seconds: all of it, up to `longestSeconds`.
  public static func seconds(_ duration: Double) -> Double { max(0, min(duration, longestSeconds)) }
  /// The video is longer than a GIF is made: the GIF is its beginning.
  public static func isCut(_ duration: Double) -> Bool { duration > longestSeconds + 0.001 }

  /// The frames in a GIF of `seconds`.
  public func frames(seconds: Double) -> Int { Int((Self.seconds(seconds) * Double(fps)).rounded()) }

  /// About how big the GIF of a video `seconds` long comes out, for an edit `width` × `height`. A rough figure: a GIF
  /// keeps every frame as a picture, and how small each one packs depends on the picture: flat colour packs to almost
  /// nothing (a hundredth of this), fresh noise in every pixel, the worst there is, to about 1.2 bytes a pixel (2.4 times
  /// this; GIFExportTests measures both). Half a byte a pixel is the figure used: a guess for ordinary footage, between them.
  public func estimatedBytes(seconds: Double, width: Int, height: Int) -> Int64 {
    let o = output(width: width, height: height)
    return Int64(Double(o.width * o.height) * Double(frames(seconds: seconds)) * Self.bytesPerPixel)
  }
  static let bytesPerPixel = 0.5

  /// The edit as its GIF renders it: at the GIF's frame rate (the footage sampled at each frame, as a video saved at a
  /// lower rate is).
  public func prepared(_ doc: EditDocument) -> EditDocument {
    var d = doc
    d.format.fps = fps
    return d
  }

  /// The render the GIF is made from: at its size, no sound, the first `longestSeconds` at most.
  public func options(for doc: EditDocument) -> RenderOptions {
    var o = RenderOptions()
    o.scale = output(width: doc.format.width, height: doc.format.height).scale
    o.evenSize = true
    o.audio = false
    o.bitrate = 40_000_000                        // (at scale 1: the renderer scales it by the area, 3.5 Mb/s at 320p, plenty for a GIF's 256 colours)
    if Self.isCut(doc.duration) { o.to = Self.longestSeconds }
    return o
  }

  public struct Report: Sendable, Equatable {
    public var frames: Int
    public var width: Int
    public var height: Int
    public var seconds: Double
    public var bytes: Int64
  }

  /// Writes the frames of `video` (a render made at `fps`) into an animated GIF at `url` that loops for ever.
  public static func write(video: URL, to url: URL, fps: Int) async throws -> Report {
    let asset = AVURLAsset(url: video)
    guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw RenderError("the video to make the GIF from has no picture") }
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    output.alwaysCopiesSampleData = false
    reader.add(output)
    guard reader.startReading() else { throw reader.error ?? RenderError("the video to make the GIF from couldn't be read") }
    // a frame at a time (GIFWriter): ImageIO's own animated GIF keeps every frame until the end
    let gif: GIFWriter
    do { gif = try GIFWriter(url: url) } catch { reader.cancelReading(); throw error }
    let context = CIContext(options: [.cacheIntermediates: false])
    while let sample = output.copyNextSampleBuffer() {
      if Task.isCancelled { reader.cancelReading(); throw CancellationError() }
      try autoreleasepool {
        guard let buffer = CMSampleBufferGetImageBuffer(sample) else { return }
        let image = CIImage(cvPixelBuffer: buffer)
        guard let picture = context.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) else { return }
        try gif.add(picture, delay: frameDelay(gif.frames, fps: fps))
      }
    }
    if reader.status == .failed { throw reader.error ?? RenderError("the video to make the GIF from couldn't be read") }
    guard gif.frames > 0 else { throw RenderError("this video has no frames to make a GIF from") }
    try gif.finish()
    let bytes = Int64((try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0)
    return Report(frames: gif.frames, width: gif.width, height: gif.height, seconds: Double(gif.frames) / Double(fps), bytes: bytes)
  }

  /// Frame `i`'s time on screen, in seconds, in the GIF's hundredths: each frame ends at the hundredth nearest its true
  /// end, so the frames add up to the right length (at 15 a second: 7, 6, 7, 7, 6, 7 … hundredths).
  public static func frameDelay(_ i: Int, fps: Int) -> Double {
    let end = (Double(i + 1) * 100 / Double(fps)).rounded(), start = (Double(i) * 100 / Double(fps)).rounded()
    return (end - start) / 100
  }

  /// The frames, size and length of the GIF at `url`, read back (tests and the app's checks).
  public static func read(_ url: URL) -> Report? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetType(source) as String? == UTType.gif.identifier else { return nil }
    let n = CGImageSourceGetCount(source)
    guard n > 0, let first = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return nil }
    var seconds = 0.0
    for i in 0..<n {
      let gif = (CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [CFString: Any])?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
      seconds += (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double) ?? (gif?[kCGImagePropertyGIFDelayTime] as? Double) ?? 0
    }
    let bytes = Int64((try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0)
    return Report(frames: n, width: first[kCGImagePropertyPixelWidth] as? Int ?? 0, height: first[kCGImagePropertyPixelHeight] as? Int ?? 0,
                  seconds: seconds, bytes: bytes)
  }

  /// Whether the GIF at `url` loops for ever.
  public static func loops(_ url: URL) -> Bool {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let gif = (CGImageSourceCopyProperties(source, nil) as? [CFString: Any])?[kCGImagePropertyGIFDictionary] as? [CFString: Any] else { return false }
    return (gif[kCGImagePropertyGIFLoopCount] as? Int) == 0
  }
}
