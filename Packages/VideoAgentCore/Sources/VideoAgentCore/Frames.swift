// Frame grabbing, JPEG writing and a sharpness score (variance of the Laplacian on a small grey copy).
import Foundation
import AVFoundation
import CoreImage
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

public enum Frames {
  private static let orientContext = CIContext(options: [.cacheIntermediates: false])

  public static func generator(_ asset: AVAsset, maxSize: Int? = nil, tolerance: Double = 1.0 / 60) -> AVAssetImageGenerator {
    let g = AVAssetImageGenerator(asset: asset)
    g.appliesPreferredTrackTransform = true
    let tol = CMTime(seconds: tolerance, preferredTimescale: 600)
    g.requestedTimeToleranceBefore = tol
    g.requestedTimeToleranceAfter = tol
    if let m = maxSize { g.maximumSize = CGSize(width: m, height: m) }
    return g
  }

  /// Frames at the given times, in order; times that fail to decode are skipped.
  public static func images(_ g: AVAssetImageGenerator, at times: [Double]) async -> [(t: Double, image: CGImage)] {
    var out: [(Double, CGImage)] = []
    for await r in g.images(for: times.map { CMTime(seconds: $0, preferredTimescale: 600) }) {
      if let img = try? r.image { out.append((r.requestedTime.seconds, img)) }
    }
    return out.sorted { $0.0 < $1.0 }
  }

  /// Like `images`, but hands each frame over as it's decoded and keeps none: for long clips, where holding every
  /// sample frame at once runs out of memory (a 7-minute clip at 4 frames a second is ~1,700 frames).
  public static func each(_ g: AVAssetImageGenerator, at times: [Double], _ body: (Double, CGImage) async throws -> Void) async rethrows {
    for await r in g.images(for: times.map { CMTime(seconds: $0, preferredTimescale: 600) }) {
      guard let img = try? r.image else { continue }
      try await body(r.requestedTime.seconds, img)
    }
  }

  /// Every `step` seconds over [a, b), but never more than `cap` samples (long clips are sampled more sparsely).
  public static func sampleTimes(from a: Double, to b: Double, step: Double, cap: Int) -> [Double] {
    let s = max(step, (b - a) / Double(max(cap, 1)))
    return b > a ? Array(stride(from: a, to: b, by: s)) : []
  }

  /// The frame the renderer would encode, at `t`: read as the renderer reads it (an HDR clip as stored, tone-mapped
  /// by HDRToneMap's table) and drawn in the same Core Image setup as the export, so a thumbnail matches the finished
  /// video.
  public static func deliveredStill(_ asset: AVAsset, at t: Double, maxSide: Int? = nil, extraRotation: Int = 0) async throws -> CGImage {
    let full = try await SDRComposition.make(asset, extraRotation: extraRotation, asStored: true)
    var output: CGSize?
    if let maxSide {
      let s = full.renderSize, m = CGFloat(maxSide)
      if max(s.width, s.height) > m {
        let k = m / max(s.width, s.height)
        output = CGSize(width: max(2, (s.width * k).rounded()), height: max(2, (s.height * k).rounded()))
      }
    }
    let comp = output == nil ? full : try await SDRComposition.make(asset, extraRotation: extraRotation, output: output, asStored: true)
    let img = CIImage(cvPixelBuffer: try await SequentialReader.oneFrame(asset: asset, composition: comp, at: t))
    guard let cg = PictureColor.context.createCGImage(img, from: img.extent, format: .BGRA8, colorSpace: PictureColor.delivery) else {
      throw RenderError("frame render failed")
    }
    return cg
  }

  /// A clip's frame for Freeze: the frame showing at footage second `t`, upright at its full size with the clip's turn
  /// (`rotate`, degrees clockwise) applied, as a JPEG, and its size in pixels (the size the clip's crop is measured in).
  /// An HDR clip's is read as the render reads its footage (the reader's tone-map): the still-maker's own picture of
  /// HDR isn't the same one (mid-tones 5 to 10 of 255 darker, the colours a little off), so the still used to jump
  /// against the footage it was frozen from. An SDR clip's is the still-maker's, as it always was.
  public static func freezeStill(_ file: URL, at t: Double, rotate: Int) async -> (jpeg: Data, upright: CGSize)? {
    let asset = AVURLAsset(url: file)
    guard let track = try? await asset.loadTracks(withMediaType: .video).first,
          let (natural, xf) = try? await track.load(.naturalSize, .preferredTransform) else { return nil }
    let r = CGRect(origin: .zero, size: natural).applying(xf.concatenating(CGAffineTransform(rotationAngle: CGFloat(rotate) * .pi / 180)))
    let upright = CGSize(width: abs(r.width).rounded(), height: abs(r.height).rounded())
    var cg: CGImage
    // (the frame at or before t, as the still-maker picks it; a hair on, so one starting exactly at t counts. Kept in
    // the colour the render delivers: labelled as video stores Rec.709, the JPEG's own noise near black came back
    // 8 of 255 up on a colour's empty channels. If the reader can't give the frame, the still-maker's picture, as
    // before: a little dark beats no freeze.)
    // (an sRGB-tagged clip too: the still-maker would read it with the sRGB curve, darker than the clip plays: SRGBVideo)
    // Always read through SequentialReader + SDRComposition + PictureColor.delivery (with AVAssetImageGenerator fallback)
    // so SDR Rec.709, sRGB-tagged, and HDR freeze frames share the exact same color space & gamma curve as video playback.
    if let comp = try? await SDRComposition.make(asset, extraRotation: rotate, asStored: true),
       let pb = try? await SequentialReader.oneFrame(asset: asset, composition: comp, at: t, half: 1e-4),
       let read = PictureColor.context.createCGImage(CIImage(cvPixelBuffer: pb), from: CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(pb), height: CVPixelBufferGetHeight(pb)),
                                                     format: .RGBA8, colorSpace: PictureColor.delivery) {
      cg = read
    } else {
      let gen = AVAssetImageGenerator(asset: asset)
      if let mapped = await HDRToneMap.playbackComposition(asset) {
        gen.videoComposition = mapped
      } else {
        gen.appliesPreferredTrackTransform = true
      }
      gen.requestedTimeToleranceBefore = .zero
      gen.requestedTimeToleranceAfter = .zero
      guard let made = try? await gen.image(at: CMTime(seconds: t, preferredTimescale: 60_000)).image else { return nil }
      cg = made
      let turn = ((rotate % 360) + 360) % 360
      if turn != 0, let o: CGImagePropertyOrientation = [90: .right, 180: .down, 270: .left][turn] {
        let ci = CIImage(cgImage: cg).oriented(o)
        guard let turned = Self.orientContext.createCGImage(ci, from: ci.extent) else { return nil }
        cg = turned
      }
    }
    // (the decoder's picture is the track's upright size; drawn to it exactly if a codec rounded it, so the crop fits)
    if cg.width != Int(upright.width) || cg.height != Int(upright.height) {
      guard let c = CGContext(data: nil, width: Int(upright.width), height: Int(upright.height), bitsPerComponent: 8, bytesPerRow: 0,
                              space: PictureColor.delivery, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
      c.interpolationQuality = .high
      c.draw(cg, in: CGRect(origin: .zero, size: upright))
      guard let drawn = c.makeImage() else { return nil }
      cg = drawn
    }
    let data = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { return nil }
    return (data as Data, upright)
  }

  /// The original HDR frame at a freeze's source time, in the still's upright pixel coordinates.
  public static func frozenHDRSource(_ asset: AVAsset, composition: AVVideoComposition, at t: Double,
                                     upright size: CGSize) async -> CIImage? {
    guard size.width > 0, size.height > 0,
          let pb = try? await SequentialReader.oneFrame(asset: asset, composition: composition, at: t,
                                                        half: 1e-4, toneMapped: false) else { return nil }
    let read = CIImage(cvPixelBuffer: pb), e = read.extent
    guard e.width > 0, e.height > 0, abs(e.width / e.height - size.width / size.height) < 0.01 else { return nil }
    return read.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY)
      .concatenating(CGAffineTransform(scaleX: size.width / e.width, y: size.height / e.height)))
  }

  public static func writeJPEG(_ img: CGImage, to url: URL, quality: Double = 0.8) throws {
    guard let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(d, img, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
    if !CGImageDestinationFinalize(d) { throw CocoaError(.fileWriteUnknown) }
  }

  public static func writePNG(_ img: CGImage, to url: URL) throws {
    guard let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(d, img, nil)
    if !CGImageDestinationFinalize(d) { throw CocoaError(.fileWriteUnknown) }
  }

  /// Variance of the 4-neighbour Laplacian on a ~320 px wide greyscale copy. Higher = sharper.
  public static func sharpness(_ img: CGImage) -> Double {
    let w = 320, h = max(1, Int(Double(img.height) * 320 / Double(img.width)))
    var px = [UInt8](repeating: 0, count: w * h)
    let ok = px.withUnsafeMutableBytes { buf -> Bool in
      guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
      ctx.interpolationQuality = .medium
      ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
      return true
    }
    guard ok, w > 2, h > 2 else { return 0 }
    var sum = 0.0, sum2 = 0.0, n = 0.0
    for y in 1..<(h - 1) {
      for x in 1..<(w - 1) {
        let c = Double(px[y * w + x])
        let l = Double(px[y * w + x - 1]) + Double(px[y * w + x + 1]) + Double(px[(y - 1) * w + x]) + Double(px[(y + 1) * w + x]) - 4 * c
        sum += l; sum2 += l * l; n += 1
      }
    }
    let mean = sum / n
    return sum2 / n - mean * mean
  }
}
