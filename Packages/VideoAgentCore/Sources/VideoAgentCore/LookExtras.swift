// More of the look (Look.swift): the person cut out of the picture (text behind someone, a speaker on a coloured
// ground), torn-paper and blob shapes, gradient / iridescent / frosted-glass grounds, prism and kaleidoscope looks,
// and the turn a B-roll card flips or swings in by.
import Foundation
import CoreImage
import CoreGraphics
import Vision

extension EditDocument {
  /// A stretch where the person is drawn again over the graphics marked "behind" (text behind someone).
  public struct Span: Codable, Sendable {
    public var from: Double, to: Double
    public var person: Bool?               // false: behind B-roll cards only (no person cut out)
  }
}

public extension Renderer {
  // MARK: the person

  /// The person (people) in a picture as a soft mask, white on black, the picture's size: Vision's person
  /// segmentation, on the device. nil when there's no one.
  func personMask(_ img: CIImage, confirmPerson: Bool = false) -> CIImage? {
    let e = img.extent
    // segment a smaller copy: plenty for a mask, and fast enough per frame
    let s = min(1, 720 / max(e.width, e.height))
    let small = img.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY).concatenating(CGAffineTransform(scaleX: s, y: s)))
    let req = VNGeneratePersonSegmentationRequest()
    req.qualityLevel = .balanced
    req.outputPixelFormat = kCVPixelFormatType_OneComponent8
    // Segmentation alone can produce confident foreground on an empty, flat-color image.
    // A person detection keeps no-person clips intact instead of replacing the entire picture.
    let people = VNDetectHumanRectanglesRequest()
    let handler = VNImageRequestHandler(ciImage: small, options: [.ciContext: ctx])
    do { try handler.perform(confirmPerson ? [people, req] : [req]) } catch { FileHandle.standardError.write("person segmentation: \(error)\n".data(using: .utf8)!); return nil }
    if confirmPerson, people.results?.contains(where: { $0.confidence >= 0.2 }) != true { return nil }
    guard let pb = req.results?.first?.pixelBuffer else { return nil }
    // Vision also returns a valid, all-black mask when it finds no person. Treat that as no result:
    // otherwise a landscape or product photo disappears completely behind its replacement background.
    CVPixelBufferLockBaseAddress(pb, .readOnly)
    let coverage: Double
    if let bytes = CVPixelBufferGetBaseAddress(pb)?.assumingMemoryBound(to: UInt8.self) {
      let width = CVPixelBufferGetWidth(pb), height = CVPixelBufferGetHeight(pb), stride = CVPixelBufferGetBytesPerRow(pb)
      var foreground = 0
      for y in 0..<height { for x in 0..<width { if bytes[y * stride + x] >= 128 { foreground += 1 } } }
      coverage = Double(foreground) / Double(max(1, width * height))
    } else { coverage = 0 }
    CVPixelBufferUnlockBaseAddress(pb, .readOnly)
    guard coverage >= 0.005 else { return nil }
    if ProcessInfo.processInfo.environment["VA_TRACE"] != nil { FileHandle.standardError.write("person mask \(CVPixelBufferGetWidth(pb))x\(CVPixelBufferGetHeight(pb)) from \(small.extent)\n".data(using: .utf8)!) }
    let m = Cutout.holdingEdges(CIImage(cvPixelBuffer: pb))      // (Vision's mask fades at the frame's edges: Cutout.edgeFade)
    let fit = CGAffineTransform(scaleX: e.width / m.extent.width, y: e.height / m.extent.height).concatenating(CGAffineTransform(translationX: e.minX, y: e.minY))
    return m.transformed(by: fit).clampedToExtent().applyingGaussianBlur(sigma: 1.2 * e.width / 1080).cropped(to: e)
  }

  /// Just the person from a picture (clear elsewhere).
  func person(_ img: CIImage) -> CIImage? {
    personMask(img).map { masked(img, $0) }
  }

  func cutoutActive(_ t: Double) -> Bool { doc.cutouts.contains { t >= $0.from && t < $0.to } }

  // MARK: shapes

  /// Torn paper: a rectangle whose edges wander, the same tear every frame (seeded by the box).
  func tornPath(_ r: CGRect, amount: Double) -> CGPath {
    let p = CGMutablePath(), seed = Double(Int(r.minX) &* 31 &+ Int(r.minY) &* 17 &+ Int(r.width))
    let step = max(6, min(r.width, r.height) / 40), a = amount
    func jag(_ i: Int) -> Double { LookMath.noise(seed + Double(i) * 1.37) * a + LookMath.noise(seed * 0.5 + Double(i) * 0.31) * a * 0.5 }
    var i = 0
    var x = r.minX; p.move(to: CGPoint(x: x, y: r.minY + jag(i)))
    while x < r.maxX { x = min(r.maxX, x + step); i += 1; p.addLine(to: CGPoint(x: x, y: r.minY + jag(i))) }
    var y = r.minY; while y < r.maxY { y = min(r.maxY, y + step); i += 1; p.addLine(to: CGPoint(x: r.maxX + jag(i), y: y)) }
    x = r.maxX; while x > r.minX { x = max(r.minX, x - step); i += 1; p.addLine(to: CGPoint(x: x, y: r.maxY + jag(i))) }
    y = r.maxY; while y > r.minY { y = max(r.minY, y - step); i += 1; p.addLine(to: CGPoint(x: r.minX + jag(i), y: y)) }
    p.closeSubpath()
    return p
  }

  /// A soft blob (cut paper, a sticker): an ellipse whose radius wobbles.
  func blobPath(_ r: CGRect) -> CGPath {
    let p = CGMutablePath(), n = 48, seed = Double(Int(r.width) &+ Int(r.height) &* 7)
    for i in 0...n {
      let a = Double(i) / Double(n) * 2 * .pi
      let w = 1 + 0.06 * sin(3 * a + seed) + 0.04 * sin(5 * a + seed * 0.7)
      let pt = CGPoint(x: r.midX + cos(a) * r.width / 2 * w * 0.97, y: r.midY + sin(a) * r.height / 2 * w * 0.97)
      if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
    }
    p.closeSubpath()
    return p
  }

  // MARK: grounds

  /// "gradient:#a,#b[,#c]@deg", "iridescent" (a slow shimmer of pastels) or "glass" (the footage frosted).
  func fancyGround(_ bg: String, footage: CIImage?, frame e: CGRect, t: Double, scale k: Double) -> CIImage? {
    if bg.hasPrefix("gradient:") {
      let spec = bg.dropFirst("gradient:".count)
      let parts = spec.split(separator: "@")
      let colors = parts[0].split(separator: ",").compactMap { LookMath.color(String($0).trimmingCharacters(in: .whitespaces)) }
      let deg = parts.count > 1 ? Double(parts[1]) ?? 180 : 180
      return gradient(colors, angle: deg, frame: e)
    }
    if bg == "iridescent" {
      let base = gradient([CIColor(red: 0.78, green: 0.83, blue: 1), CIColor(red: 0.95, green: 0.8, blue: 0.95), CIColor(red: 0.75, green: 0.95, blue: 0.93)], angle: 160 + 20 * sin(t * 0.8), frame: e)
      return base.applyingFilter("CIHueAdjust", parameters: [kCIInputAngleKey: 0.35 * sin(t * 0.6)])
    }
    if bg == "glass" {
      let f = (footage ?? colorLayer(.black, e)).clampedToExtent().applyingGaussianBlur(sigma: 36 * k).cropped(to: e)
      return colorLayer(CIColor(red: 1, green: 1, blue: 1, alpha: 0.28), e).composited(over: f)
    }
    return nil
  }

  /// A picture scaled to cover `frame` (centred, the overflow cropped): a photo used as a ground.
  func covering(_ img: CIImage, frame e: CGRect) -> CIImage {
    let x = img.extent, s = max(e.width / x.width, e.height / x.height)
    let tr = CGAffineTransform(translationX: -x.minX, y: -x.minY).concatenating(CGAffineTransform(scaleX: s, y: s))
      .concatenating(CGAffineTransform(translationX: e.minX + (e.width - x.width * s) / 2, y: e.minY + (e.height - x.height * s) / 2))
    return img.transformed(by: tr).cropped(to: e)
  }

  /// A straight gradient through 2 or more colours, `angle` in degrees (180 = top to bottom).
  func gradient(_ c: [CIColor], angle: Double, frame e: CGRect) -> CIImage {
    let colors = c.isEmpty ? [CIColor.black, CIColor.white] : c.count == 1 ? [c[0], c[0]] : c
    let a = (angle - 90) * .pi / 180, L = hypot(e.width, e.height) / 2
    let dx = cos(a) * L, dy = -sin(a) * L
    var out = CIImage.empty()
    let n = colors.count - 1
    for i in 0..<n {                                   // each pair over its stretch of the line
      let t0 = Double(i) / Double(n), t1 = Double(i + 1) / Double(n)
      let p0 = CIVector(x: e.midX - dx + 2 * dx * t0, y: e.midY - dy + 2 * dy * t0)
      let p1 = CIVector(x: e.midX - dx + 2 * dx * t1, y: e.midY - dy + 2 * dy * t1)
      var g = CIFilter(name: "CILinearGradient", parameters: ["inputPoint0": p0, "inputPoint1": p1, "inputColor0": colors[i], "inputColor1": colors[i + 1]])!.outputImage!.cropped(to: e)
      if i > 0 {                                        // later stretches only past their start
        let keep = CIFilter(name: "CILinearGradient", parameters: ["inputPoint0": p0, "inputPoint1": CIVector(x: p0.x + dx * 0.001, y: p0.y + dy * 0.001),
          "inputColor0": CIColor(red: 0, green: 0, blue: 0, alpha: 0), "inputColor1": CIColor.white])!.outputImage!.cropped(to: e)
        g = masked(g, keep)
      }
      out = g.composited(over: out)
    }
    return out.cropped(to: e)
  }

  /// Frosted glass in a box over the picture: the footage under it blurred and lightened, a hairline edge, a sheen.
  func glassPanel(_ img: CIImage, box r: CGRect, radius: Double, tint: CIColor?, frame e: CGRect, scale k: Double) -> CIImage {
    let m = shapeMask(radius > 0 ? "rounded" : "rect", r, radius: radius, frame: e)
    let frosted = colorLayer(tint ?? CIColor(red: 1, green: 1, blue: 1, alpha: 0.22), e)
      .composited(over: img.clampedToExtent().applyingGaussianBlur(sigma: 28 * k).cropped(to: e))
    var out = masked(frosted, m).composited(over: img)
    let edge = masked(colorLayer(CIColor(red: 1, green: 1, blue: 1, alpha: 0.55), e), shapeMask("rounded", r.insetBy(dx: -1.5 * k, dy: -1.5 * k), radius: radius + 1.5 * k, frame: e))
    out = masked(out, m).composited(over: edge.composited(over: out))
    let sheen = CIFilter(name: "CILinearGradient", parameters: ["inputPoint0": CIVector(x: r.minX, y: r.maxY), "inputPoint1": CIVector(x: r.minX + r.width * 0.6, y: r.maxY - r.height * 0.6),
      "inputColor0": CIColor(red: 1, green: 1, blue: 1, alpha: 0.18), "inputColor1": CIColor(red: 1, green: 1, blue: 1, alpha: 0)])!.outputImage!.cropped(to: e)
    return masked(sheen, m).composited(over: out).cropped(to: e)
  }

  // MARK: prism, kaleidoscope, 3D

  /// Light through a prism: three tinted copies pushed apart and screened together, `a` strong.
  func prism(_ img: CIImage, amount a: Double, t: Double, scale k: Double) -> CIImage {
    let e = img.extent, d = a * 26 * k
    func tinted(_ r: Double, _ g: Double, _ b: Double, _ dx: Double, _ dy: Double, _ s: Double) -> CIImage {
      img.clampedToExtent().applyingFilter("CIColorMatrix", parameters: [
        "inputRVector": CIVector(x: r, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: g, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: b, w: 0)])
        .transformed(by: CGAffineTransform(translationX: -e.midX, y: -e.midY).concatenating(CGAffineTransform(scaleX: s, y: s)).concatenating(CGAffineTransform(translationX: e.midX + dx, y: e.midY + dy)))
    }
    let wob = sin(t * 3) * 0.5
    let r = tinted(1, 0, 0, d, d * wob, 1 + a * 0.02), g = tinted(0, 1, 0, 0, 0, 1), b = tinted(0, 0, 1, -d, -d * wob, 1 + a * 0.04)
    return r.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: g])
      .applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: b])
      .settingAlphaOne(in: e)      // (the copies' alphas added up to three: set back to one as it stands; a colour clamp would first divide by it)
      .applyingFilter("CIColorClamp", parameters: ["inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 0), "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1)]).cropped(to: e)
  }

  /// A kaleidoscope of the picture, mixed in `a` strong, slowly turning.
  func kaleido(_ img: CIImage, amount a: Double, t: Double, scale k: Double) -> CIImage {
    let e = img.extent
    let k6 = img.clampedToExtent().applyingFilter("CIKaleidoscope", parameters: [kCIInputCenterKey: CIVector(x: e.midX, y: e.midY), "inputCount": 6, kCIInputAngleKey: t * 0.9]).cropped(to: e)
    return mix(img, rgbSplit(k6, px: a * 10 * k), min(1, a))
  }

  /// A card turned about its vertical axis by `angle` (radians), in perspective, about the rect's centre.
  func turned(_ img: CIImage, rect r: CGRect, angle: Double) -> CIImage {
    let c = cos(angle), s = sin(angle)
    let hw = r.width / 2 * c, depth = 0.22 * s                     // the far edge shrinks, the near edge grows
    let near = 1 + depth, far = 1 - depth
    let tl = CGPoint(x: r.midX - hw, y: r.midY + r.height / 2 * near), bl = CGPoint(x: r.midX - hw, y: r.midY - r.height / 2 * near)
    let tr = CGPoint(x: r.midX + hw, y: r.midY + r.height / 2 * far), br = CGPoint(x: r.midX + hw, y: r.midY - r.height / 2 * far)
    let src = img.cropped(to: r)
    return src.applyingFilter("CIPerspectiveTransformWithExtent", parameters: [
      "inputExtent": CIVector(cgRect: r),
      "inputTopLeft": CIVector(cgPoint: tl), "inputTopRight": CIVector(cgPoint: tr),
      "inputBottomLeft": CIVector(cgPoint: bl), "inputBottomRight": CIVector(cgPoint: br)])
  }

  /// A mask from a path (white inside) over `frame`, drawn with Core Graphics.
  func pathMask(_ path: CGPath, frame: CGRect) -> CIImage {
    let w = Int(frame.width.rounded()), h = Int(frame.height.rounded())
    guard let cg = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                             bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return CIImage.empty() }
    cg.setFillColor(gray: 1, alpha: 1); cg.addPath(path); cg.fillPath()
    return cg.makeImage().map { CIImage(cgImage: $0) } ?? CIImage.empty()
  }
}
