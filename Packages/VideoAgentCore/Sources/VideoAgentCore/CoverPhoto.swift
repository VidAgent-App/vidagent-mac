// A photo on the cover (the cover editor's Add photo): its picture from its file, and with Remove BG, Apple's cut-out
// of whatever stands out in front (a person, a product), the rest see-through and the photo's size kept. The same for
// the cover editor's canvas and the saved cover (CoverPainter draws what these give it).
import Foundation
import CoreGraphics
import CoreImage
import ImageIO
import Vision

public enum CoverPhoto {
  private static let ctx = CIContext(options: [.cacheIntermediates: false])

  /// The photo at `url`, upright, at most `side` pixels on its longer side; nil when it can't be read.
  public static func picture(_ url: URL, side: Int) -> CGImage? {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    return CGImageSourceCreateThumbnailAtIndex(src, 0, [
      kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: side,
    ] as CFDictionary)
  }

  /// `image` with only what's in front kept (every subject Apple finds), its size kept; nil when nothing stands out.
  public static func cutout(_ image: CGImage) -> CGImage? {
    let req = VNGenerateForegroundInstanceMaskRequest()
    let handler = VNImageRequestHandler(cgImage: image, options: [:])
    guard (try? handler.perform([req])) != nil, let r = req.results?.first, !r.allInstances.isEmpty,
          let masked = try? r.generateMaskedImage(ofInstances: r.allInstances, from: handler, croppedToInstancesExtent: false)
    else { return nil }
    let ci = CIImage(cvPixelBuffer: masked)
    return ctx.createCGImage(ci, from: ci.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
  }
}
