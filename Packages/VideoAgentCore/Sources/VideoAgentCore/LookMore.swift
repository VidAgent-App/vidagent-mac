// Still more of the look: device frames (a phone, a desktop window), stepped edges, triangle / hatch / newsprint
// patterns, ribbed glass, halftone, photo stickers (the subject lifted out of a B-roll) and a swirl. All drawn here.
import Foundation
import CoreImage
import CoreGraphics
import Vision

public extension Renderer {
  // MARK: devices

  /// A device around a card: "phone" (a dark bezel with a notch), "window" (a light title bar with three dots).
  func device(_ kind: String, card: CIImage, rect r: CGRect, radius: Double, frame e: CGRect, scale k: Double) -> CIImage {
    switch kind {
    case "phone":
      let b = 16 * k, outer = r.insetBy(dx: -b, dy: -b)
      let bezel = masked(colorLayer(CIColor(red: 0.07, green: 0.07, blue: 0.08), e), shapeMask("rounded", outer, radius: radius + b, frame: e))
      let rim = masked(colorLayer(CIColor(red: 0.35, green: 0.35, blue: 0.38), e), shapeMask("rounded", outer.insetBy(dx: -2 * k, dy: -2 * k), radius: radius + b + 2 * k, frame: e))
      let notch = CGRect(x: r.midX - r.width * 0.15, y: r.maxY - 30 * k, width: r.width * 0.3, height: 20 * k)
      let pill = masked(colorLayer(CIColor(red: 0.04, green: 0.04, blue: 0.05), e), shapeMask("rounded", notch, radius: 10 * k, frame: e))
      return pill.composited(over: card).composited(over: bezel.composited(over: rim))
    case "window":
      let bar = CGRect(x: r.minX, y: r.maxY, width: r.width, height: 46 * k)
      let all = r.union(bar).insetBy(dx: -2 * k, dy: -2 * k)
      var out = masked(colorLayer(CIColor(red: 0.79, green: 0.79, blue: 0.81), e), shapeMask("rounded", all, radius: 10 * k, frame: e))
      out = masked(colorLayer(CIColor(red: 0.93, green: 0.93, blue: 0.94), e), shapeMask("rounded", bar, radius: 8 * k, frame: e)).composited(over: out)
      for (i, c) in [CIColor(red: 1, green: 0.37, blue: 0.34), CIColor(red: 1, green: 0.74, blue: 0.18), CIColor(red: 0.16, green: 0.78, blue: 0.25)].enumerated() {
        let d = 18 * k, dot = CGRect(x: bar.minX + 18 * k + Double(i) * (d + 10 * k), y: bar.midY - d / 2, width: d, height: d)
        out = masked(colorLayer(c, e), shapeMask("circle", dot, radius: 0, frame: e)).composited(over: out)
      }
      return card.composited(over: out)
    default: return card
    }
  }

  // MARK: shapes and patterns

  /// A box whose top edge climbs in steps (block layouts).
  func stepsPath(_ r: CGRect, steps n: Int = 6) -> CGPath {
    let p = CGMutablePath(), h = r.height * 0.05, w = r.width / Double(n)
    p.move(to: CGPoint(x: r.minX, y: r.minY))
    p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
    for i in (0..<n).reversed() {                      // CI space: the top is maxY; the left step is the lowest
      let y = r.maxY - Double(n - 1 - i) * h
      p.addLine(to: CGPoint(x: r.minX + Double(i + 1) * w, y: y)); p.addLine(to: CGPoint(x: r.minX + Double(i) * w, y: y))
    }
    p.closeSubpath()
    return p
  }

  /// Pattern paths over a frame: "triangles" (a tiling of half-filled squares), "hatch" (diagonal lines),
  /// "newsprint" (columns of grey lines like printed text).
  func patternPath(_ kind: String, frame e: CGRect, scale k: Double) -> CGPath? {
    let p = CGMutablePath()
    switch kind {
    case "triangles":
      let s = 120 * k
      var y = e.minY, row = 0
      while y < e.maxY {
        var x = e.minX, col = 0
        while x < e.maxX {
          let flip = (row + col) % 2 == 0
          p.move(to: CGPoint(x: x, y: y)); p.addLine(to: CGPoint(x: x + s, y: flip ? y : y + s)); p.addLine(to: CGPoint(x: flip ? x + s : x, y: y + s)); p.closeSubpath()
          x += s; col += 1
        }
        y += s; row += 1
      }
    case "hatch":
      let step = 26 * k, w = 5 * k
      var x = e.minX - e.height
      while x < e.maxX {
        p.move(to: CGPoint(x: x, y: e.minY)); p.addLine(to: CGPoint(x: x + w, y: e.minY))
        p.addLine(to: CGPoint(x: x + w + e.height, y: e.maxY)); p.addLine(to: CGPoint(x: x + e.height, y: e.maxY)); p.closeSubpath()
        x += step
      }
    case "newsprint":
      let col = (e.width - 80 * k) / 3, lh = 18 * k
      for c in 0..<3 {
        var y = e.maxY - 60 * k, i = 0
        while y > e.minY + 40 * k {
          let len = col * (0.6 + 0.35 * (LookMath.noise(Double(c * 97 + i)) + 1) / 2)
          p.addRect(CGRect(x: e.minX + 30 * k + Double(c) * (col + 10 * k), y: y, width: (i % 9 == 8) ? col * 0.3 : len, height: 7 * k))
          y -= lh; i += 1
          if i % 14 == 13 { y -= lh * 1.5 }           // paragraph breaks
        }
      }
    default: return nil
    }
    return p
  }

  /// Newsprint paper: off-white with grey columns of print.
  func newsprint(_ e: CGRect, scale k: Double, tint: CIColor? = nil) -> CIImage {
    let paper = grain(colorLayer(tint ?? CIColor(red: 0.93, green: 0.91, blue: 0.86), e), amount: 0.25, t: 0, scale: k)
    guard let path = patternPath("newsprint", frame: e, scale: k) else { return paper }
    return masked(colorLayer(CIColor(red: 0.3, green: 0.3, blue: 0.32, alpha: 0.55), e), pathMask(path, frame: e)).composited(over: paper)
  }

  // MARK: effects

  /// Ribbed glass: the picture through vertical glass slats, each bending its strip a little.
  func ribbed(_ img: CIImage, amount a: Double, t: Double, frame e: CGRect, scale k: Double, count: Int? = nil) -> CIImage {
    let n = max(2, count ?? Int(14 / max(0.3, a))), w = e.width / Double(n)
    var out = img
    for i in 0..<n {
      let strip = CGRect(x: e.minX + Double(i) * w, y: e.minY, width: w + 1, height: e.height)
      let s = 1 + 0.08 * a, dx = sin(Double(i) * 1.7 + t * 0.8) * 10 * k * a
      let bent = img.clampedToExtent().transformed(by: CGAffineTransform(translationX: -strip.midX, y: -strip.midY)
        .concatenating(CGAffineTransform(scaleX: s, y: 1)).concatenating(CGAffineTransform(translationX: strip.midX + dx, y: strip.midY))).cropped(to: strip)
      let sheen = CIFilter(name: "CILinearGradient", parameters: ["inputPoint0": CIVector(x: strip.minX, y: 0), "inputPoint1": CIVector(x: strip.maxX, y: 0),
        "inputColor0": CIColor(red: 1, green: 1, blue: 1, alpha: 0.16 * a), "inputColor1": CIColor(red: 0, green: 0, blue: 0, alpha: 0.18 * a)])!.outputImage!.cropped(to: strip)
      out = sheen.composited(over: bent).composited(over: out)
    }
    return out.cropped(to: e)
  }

  /// Halftone: printed dots (colour), mixed in `a` strong.
  func halftone(_ img: CIImage, amount a: Double, scale k: Double) -> CIImage {
    let dots = img.applyingFilter("CICMYKHalftone", parameters: [kCIInputWidthKey: max(3, 9 * k), kCIInputSharpnessKey: 0.7, kCIInputAngleKey: 0.4]).cropped(to: img.extent)
    return mix(img, dots, min(1, a))
  }

  // MARK: stickers

  /// A photo sticker: the subject lifted out of the picture (Vision's foreground mask), a white edge, a shadow.
  func sticker(_ img: CIImage, scale k: Double) -> CIImage {
    let e = img.extent
    let req = VNGenerateForegroundInstanceMaskRequest()
    let handler = VNImageRequestHandler(ciImage: img.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY)), options: [.ciContext: ctx])
    guard (try? handler.perform([req])) != nil, let r = req.results?.first,
          let pb = try? r.generateScaledMaskForImage(forInstances: r.allInstances, from: handler) else { return img }
    let m = CIImage(cvPixelBuffer: pb).transformed(by: CGAffineTransform(scaleX: e.width / Double(CVPixelBufferGetWidth(pb)), y: e.height / Double(CVPixelBufferGetHeight(pb))))
      .transformed(by: CGAffineTransform(translationX: e.minX, y: e.minY))
    let edge = m.applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: 10 * k]).cropped(to: e)
    let white = masked(colorLayer(.white, e), edge)
    let shadow = masked(colorLayer(CIColor(red: 0, green: 0, blue: 0, alpha: 0.4), e), edge).transformed(by: CGAffineTransform(translationX: 6 * k, y: -10 * k)).applyingGaussianBlur(sigma: 10 * k)
    return masked(img, m).composited(over: white).composited(over: shadow).cropped(to: e.insetBy(dx: -30 * k, dy: -30 * k))
  }

  // MARK: swirl

  /// A twist about the centre, `a` strong (0…1), with a little blur at the peak.
  func swirl(_ img: CIImage, amount a: Double, clockwise: Bool, frame e: CGRect, scale k: Double) -> CIImage {
    guard a > 0.01 else { return img }
    let tw = img.clampedToExtent().applyingFilter("CITwirlDistortion", parameters: [kCIInputCenterKey: CIVector(x: e.midX, y: e.midY),
      kCIInputRadiusKey: hypot(e.width, e.height) * 0.6, kCIInputAngleKey: (clockwise ? -1 : 1) * a * a * 3.2 * .pi])
    return tw.applyingFilter("CIZoomBlur", parameters: [kCIInputCenterKey: CIVector(x: e.midX, y: e.midY), kCIInputAmountKey: a * 14 * k]).cropped(to: e)
  }

}
