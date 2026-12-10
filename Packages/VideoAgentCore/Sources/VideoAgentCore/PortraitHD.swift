// Video quality's Portrait HD with a face model: Vision's face landmarks (Apple's, on the device, free)
// find each face in the frame and its eyes, brows and lips. The skin of a face is smoothed, its eyes, brows and lips
// sharpened, and the rest of the picture gets HD's lighter clean-up. Where no face is found the whole frame gets that
// clean-up, so a frame where the face is missed (turned away, blurred by a fast move) changes only where the face was,
// not the whole picture. (Before the face model, Portrait HD smoothed the whole frame.) It runs on each frame drawn,
// in the preview and the saved video alike (Quality.applied), on a copy at most 640 pixels across, so a frame's look
// follows its own faces.
import Foundation
import CoreImage
import CoreGraphics
import Vision

public enum PortraitHD {
  /// A face found: its box and its eyes, brows and lips (each an outline), as shares of the frame, y up (Core Image's
  /// and Vision's way).
  public struct Face: Sendable, Equatable {
    public var box: CGRect
    public var features: [[CGPoint]]
  }

  /// How wide the copy the faces are looked for in is at most.
  static let lookWidth = 640.0

  /// The faces in `img` (none when Vision finds none or fails).
  public static func faces(in img: CIImage) -> [Face] {
    let e = img.extent
    guard e.width >= 16, e.height >= 16, e.width.isFinite, e.height.isFinite else { return [] }
    let s = min(1, lookWidth / max(e.width, e.height))
    let small = img.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY).concatenating(CGAffineTransform(scaleX: s, y: s)))
    let size = CGSize(width: (e.width * s).rounded(), height: (e.height * s).rounded())
    let request = VNDetectFaceLandmarksRequest()
    do { try VNImageRequestHandler(ciImage: small.cropped(to: CGRect(origin: .zero, size: size)), options: [:]).perform([request]) } catch { return [] }
    return (request.results ?? []).compactMap { o in
      guard o.boundingBox.width > 0.02 else { return nil }      // too small to do anything for
      let parts = [o.landmarks?.leftEye, o.landmarks?.rightEye, o.landmarks?.leftEyebrow, o.landmarks?.rightEyebrow, o.landmarks?.outerLips]
      let features = parts.compactMap { r -> [CGPoint]? in
        guard let r, r.pointCount > 1 else { return nil }
        return r.pointsInImage(imageSize: CGSize(width: 1, height: 1))
      }
      return Face(box: o.boundingBox, features: features)
    }
  }

  /// The masks for `faces` on a frame `extent`: where the skin is (each face's oval, its eyes, brows and lips left
  /// out, soft at the edges) and where those features are (a little round them), white on black.
  static func masks(_ faces: [Face], extent: CGRect) -> (skin: CIImage, features: CIImage)? {
    guard !faces.isEmpty else { return nil }
    let s = min(1, 512 / max(extent.width, extent.height))
    let w = max(1, Int((extent.width * s).rounded())), h = max(1, Int((extent.height * s).rounded()))
    func draw(_ paint: (CGContext) -> Void) -> CIImage? {
      guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                              bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
      c.setFillColor(gray: 0, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
      paint(c)
      return c.makeImage().map { CIImage(cgImage: $0) }
    }
    let W = Double(w), H = Double(h)
    func outline(_ c: CGContext, _ pts: [CGPoint]) {
      c.beginPath(); c.move(to: CGPoint(x: pts[0].x * W, y: pts[0].y * H))
      for p in pts.dropFirst() { c.addLine(to: CGPoint(x: p.x * W, y: p.y * H)) }
      c.closePath()
    }
    let skin = draw { c in
      for f in faces {
        // the face's oval: Vision's box runs from the brows to the chin, so up a fifth more for the forehead
        let b = CGRect(x: f.box.minX * W, y: f.box.minY * H, width: f.box.width * W, height: f.box.height * H)
        c.setFillColor(gray: 1, alpha: 1)
        c.fillEllipse(in: CGRect(x: b.minX + b.width * 0.04, y: b.minY - b.height * 0.02, width: b.width * 0.92, height: b.height * 1.2))
        c.setFillColor(gray: 0, alpha: 1); c.setStrokeColor(gray: 0, alpha: 1); c.setLineWidth(max(1, b.width * 0.05)); c.setLineJoin(.round)
        for pts in f.features { outline(c, pts); c.drawPath(using: .fillStroke) }
      }
    }
    let features = draw { c in
      for f in faces {
        c.setFillColor(gray: 1, alpha: 1); c.setStrokeColor(gray: 1, alpha: 1); c.setLineWidth(max(1, f.box.width * W * 0.04)); c.setLineJoin(.round)
        for pts in f.features { outline(c, pts); c.drawPath(using: .fillStroke) }
      }
    }
    guard let skin, let features else { return nil }
    // up to the frame's size, softened by a share of the biggest face so the change fades in
    let up = CGAffineTransform(scaleX: extent.width / W, y: extent.height / H).concatenating(CGAffineTransform(translationX: extent.minX, y: extent.minY))
    let face = (faces.map(\.box.width).max() ?? 0.2) * extent.width
    func soft(_ m: CIImage, _ r: Double) -> CIImage {
      m.transformed(by: up).clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: max(1, r)]).cropped(to: extent)
    }
    return (soft(skin, face * 0.05), soft(features, face * 0.02))
  }

  /// What's not a face: HD's clean-up (a touch of noise out, crisper detail), a little lighter.
  static func rest(_ img: CIImage, scale k: Double) -> CIImage {
    img.applyingFilter("CINoiseReduction", parameters: ["inputNoiseLevel": 0.008, "inputSharpness": 0.5])
      .applyingFilter("CISharpenLuminance", parameters: [kCIInputSharpnessKey: 0.4, kCIInputRadiusKey: 1.5 * k]).cropped(to: img.extent)
  }

  /// `img` with Portrait HD: its faces' skin smoothed and their eyes, brows and lips sharpened, the rest given HD's
  /// clean-up (all of it, with no face). `k`: the frame's width over 1080. `faces`: found already.
  public static func applied(_ img: CIImage, scale k: Double, faces found: [Face]? = nil) -> CIImage {
    let e = img.extent
    let found = found ?? faces(in: img)
    let rest = rest(img, scale: k)
    guard let m = masks(found, extent: e) else { return rest }
    let face = (found.map(\.box.width).max() ?? 0.2) * e.width
    // the skin: the noise taken well down, then a soft blur a hundredth of the face across mixed in, so pores and
    // blemishes fade but the face's shape and light stay
    let quiet = img.applyingFilter("CINoiseReduction", parameters: ["inputNoiseLevel": 0.06, "inputSharpness": 0.2]).cropped(to: e)
    let blurred = quiet.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: max(1, face * 0.012)]).cropped(to: e)
    let half = CIVector(x: 0, y: 0, z: 0, w: 0.55)
    let smooth = blurred.applyingFilter("CIColorMatrix", parameters: ["inputAVector": half]).composited(over: quiet).cropped(to: e)
    // the eyes, brows and lips: crisper
    let sharp = img.applyingFilter("CISharpenLuminance", parameters: [kCIInputSharpnessKey: 0.8, kCIInputRadiusKey: 1.5 * k])
      .clampedToExtent().applyingFilter("CIUnsharpMask", parameters: [kCIInputRadiusKey: max(1, face * 0.01), kCIInputIntensityKey: 0.5]).cropped(to: e)
    let skinned = smooth.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: rest, kCIInputMaskImageKey: m.skin])
    return sharp.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: skinned, kCIInputMaskImageKey: m.features]).cropped(to: e)
  }
}
