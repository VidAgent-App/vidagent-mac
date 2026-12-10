import AVFoundation
import CoreImage
import CoreVideo

/// A video tagged with the sRGB transfer curve (IEC 61966-2-1: screen recorders, web downloads, some editing apps) taken
/// as it's coded, as if Rec.709: its saved video has the file's own values. Read with the sRGB curve and written with
/// Rec.709's, as the system's colour management does, such a clip came out 8–12 levels darker (skin, whites and greys
/// alike). Only the curve is taken as Rec.709's: its primaries and matrix are read as tagged. HDR clips, and Rec.709 or
/// untagged ones, are untouched.
public enum SRGBVideo {
  /// The clip's first video track is tagged with the sRGB curve.
  public static func tagged(_ asset: AVAsset) async -> Bool {
    guard let track = try? await asset.loadTracks(withMediaType: .video).first else { return false }
    return await tagged(track)
  }

  /// The video track is tagged with the sRGB curve.
  public static func tagged(_ track: AVAssetTrack) async -> Bool {
    guard let format = try? await track.load(.formatDescriptions).first else { return false }
    return CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String
      == kCMFormatDescriptionTransferFunction_sRGB as String
  }

  /// The frame is tagged with the sRGB curve.
  public static func tagged(_ buffer: CVPixelBuffer) -> Bool {
    (CVBufferCopyAttachment(buffer, kCVImageBufferTransferFunctionKey, nil) as? String) == kCVImageBufferTransferFunction_sRGB as String
  }

  /// A frame of ours (read by our own reader) tagged with the sRGB curve, tagged Rec.709's instead: whatever reads it
  /// after takes its values as coded.
  public static func asCoded(_ buffer: CVPixelBuffer) {
    guard tagged(buffer) else { return }
    CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
    // (and the colour space made from the sRGB tag, which Core Image reads before the tags: without it, it's made
    // again from the tags as they are now)
    CVBufferRemoveAttachment(buffer, kCVImageBufferCGColorSpaceKey)
    CVBufferRemoveAttachment(buffer, kCVImageBufferICCProfileKey)
  }

  /// The colour space to read an sRGB-tagged frame in, as coded: its own tags (primaries, matrix) with Rec.709's curve.
  public static func codedSpace(_ buffer: CVPixelBuffer) -> CGColorSpace {
    guard let tags = CVBufferCopyAttachments(buffer, .shouldPropagate) as? [String: Any] else { return HDRToneMap.rec709 }
    var coded = tags
    coded[kCVImageBufferTransferFunctionKey as String] = kCVImageBufferTransferFunction_ITU_R_709_2
    coded[kCVImageBufferCGColorSpaceKey as String] = nil
    coded[kCVImageBufferICCProfileKey as String] = nil
    return CVImageBufferCreateColorSpaceFromAttachments(coded as CFDictionary)?.takeRetainedValue() ?? HDRToneMap.rec709
  }

  /// A picture Core Image made from an sRGB-tagged frame (by its tags: a filter composition's source image) read again
  /// as coded: back to its coded values by the sRGB curve, then taken by Rec.709's.
  public static func asCoded(_ image: CIImage) -> CIImage {
    guard let srgb = CGColorSpace(name: CGColorSpace.sRGB), let back = image.matchedFromWorkingSpace(to: srgb),
          let coded = back.matchedToWorkingSpace(from: HDRToneMap.rec709) else { return image }
    return coded
  }
}
