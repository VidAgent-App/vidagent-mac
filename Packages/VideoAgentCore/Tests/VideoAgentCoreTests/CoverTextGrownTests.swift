// CoverText.grown (a mask grown all round: the text effects' outlines and shadows) gives, pixel for pixel, what it gave
// when it looked through every pixel in reach of every pixel: it now skips a pixel with nothing covered near it and
// stops once a pixel has all it can have.
import CoreGraphics
import CoreText
import Foundation
import Testing
@testable import VideoAgentCore

@Suite struct CoverTextGrownTests {
  /// A grey picture's pixels, read as `grown` reads its mask.
  static func pixels(_ image: CGImage) -> [UInt8] {
    let w = image.width, h = image.height
    var px = [UInt8](repeating: 0, count: w * h)
    px.withUnsafeMutableBytes { buf in
      CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue)?.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    }
    return px
  }

  /// The narrow reach as it was worked out before: every covered pixel in reach of every pixel, nearest first, to the
  /// reach's end. The box's pixels and the box (x0, y0, width, height; rows down).
  static func before(_ cover: [UInt8], _ w: Int, _ h: Int, by r: Double) -> (out: [UInt8], box: [Int])? {
    let R = Int((r + 1).rounded(.up))
    var cx0 = w, cy0 = h, cx1 = -1, cy1 = -1
    for y in 0..<h { for x in 0..<w where cover[y * w + x] > 0 { cx0 = min(cx0, x); cx1 = max(cx1, x); cy0 = min(cy0, y); cy1 = max(cy1, y) } }
    guard cx1 >= 0 else { return nil }
    let x0 = max(0, cx0 - R), y0 = max(0, cy0 - R), x1 = min(w - 1, cx1 + R), y1 = min(h - 1, cy1 + R), bw = x1 - x0 + 1, bh = y1 - y0 + 1
    var out = [UInt8](repeating: 0, count: bw * bh)
    var reaches: [(dx: Int, dy: Int, d: Double)] = []
    for dy in -R...R { for dx in -R...R { let d = (Double(dx * dx + dy * dy)).squareRoot(); if r + 1 - d > 0 { reaches.append((dx, dy, d)) } } }
    reaches.sort { $0.d < $1.d }
    for y in y0...y1 { for x in x0...x1 {
      var most = 0.0
      for (dx, dy, d) in reaches {
        if r + 1 - d <= most { break }
        let sx = x + dx, sy = y + dy
        if sx < 0 || sy < 0 || sx >= w || sy >= h { continue }
        let c = Double(cover[sy * w + sx]) / 255
        if c <= 0 { continue }
        most = max(most, min(1, r + c - d))
      }
      out[(y - y0) * bw + (x - x0)] = UInt8((most * 255).rounded())
    } }
    for y in y0...y1 { for x in x0...x1 { let i = (y - y0) * bw + (x - x0); out[i] = max(out[i], cover[y * w + x]) } }
    return (out, [x0, y0, bw, bh])
  }

  /// A mask to grow: words (soft edges, counters, thin strokes), a ring, a hairline, a faint wash and a speck by the
  /// picture's edge, on nothing.
  static func mask(_ w: Int, _ h: Int, size: Double, words: String) -> CGImage {
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
    c.setFillColor(gray: 0, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
    let font = CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: words, attributes: [
      NSAttributedString.Key(kCTFontAttributeName as String): font, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true]))
    c.setFillColor(gray: 1, alpha: 1)
    c.textPosition = CGPoint(x: Double(w) * 0.08, y: Double(h) * 0.45)
    CTLineDraw(line, c)
    c.setStrokeColor(gray: 1, alpha: 1); c.setLineWidth(1.3)
    c.strokeEllipse(in: CGRect(x: Double(w) * 0.7, y: Double(h) * 0.1, width: Double(h) * 0.3, height: Double(h) * 0.22))
    c.move(to: CGPoint(x: 3, y: 5.5)); c.addLine(to: CGPoint(x: Double(w) * 0.5, y: Double(h) * 0.12)); c.strokePath()
    c.setFillColor(gray: 0.2, alpha: 1); c.fill(CGRect(x: Double(w) * 0.1, y: Double(h) * 0.8, width: Double(w) * 0.2, height: Double(h) * 0.1))
    c.setFillColor(gray: 1, alpha: 1); c.fill(CGRect(x: w - 2, y: h - 2, width: 2, height: 2))
    return c.makeImage()!
  }

  @Test(arguments: [0.4, 1.0, 2.7, 5.0, 8.3, 11.0, 14.0]) func thePictureIsWhatItWas(r: Double) throws {
    for (w, h, size, words) in [(260, 120, 54.0, "Og & 8"), (91, 77, 30.0, "ij"), (40, 12, 9.0, "x")] {
      let m = Self.mask(w, h, size: size, words: words), cover = Self.pixels(m)
      let was = try #require(Self.before(cover, w, h, by: r))
      let now = try #require(CoverText.grown(m, by: r))
      #expect(now.image.width == was.box[2] && now.image.height == was.box[3], "\(w)×\(h) by \(r): a box \(now.image.width)×\(now.image.height), was \(was.box[2])×\(was.box[3])")
      #expect(now.box == CGRect(x: was.box[0], y: h - 1 - (was.box[1] + was.box[3] - 1), width: was.box[2], height: was.box[3]))
      let got = Self.pixels(now.image)
      let differ = zip(got, was.out).enumerated().filter { $0.element.0 != $0.element.1 }
      #expect(differ.isEmpty, "\(w)×\(h) by \(r): \(differ.count) of \(got.count) pixels differ, the first at \(differ.first.map { "\($0.offset % was.box[2]), \($0.offset / was.box[2]): \($0.element.0), was \($0.element.1)" } ?? "")")
      // (the big one has soft edges left however far it's grown: the check is checking something)
      if w == 260 { #expect(got.contains { $0 > 0 && $0 < 255 } && got.contains(255) && got.contains(0), "nothing grown: the check is checking nothing") }
    }
  }

  /// Nothing covered: none, as before. A reach of nothing: the mask itself.
  @Test func nothingToGrow() {
    let c = CGContext(data: nil, width: 30, height: 20, bitsPerComponent: 8, bytesPerRow: 30, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
    c.setFillColor(gray: 0, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: 30, height: 20))
    #expect(CoverText.grown(c.makeImage()!, by: 4) == nil)
    let m = Self.mask(60, 40, size: 20, words: "a")
    #expect(CoverText.grown(m, by: 0)?.image === m)
  }

  /// A line of words as wide as the frame, an outline 8 pixels wide: a fraction of the time it took.
  @Test func aTextsOutlineTakesAFractionOfTheTime() throws {
    let w = 1000, h = 220, m = Self.mask(w, h, size: 120, words: "Stress text 12"), cover = Self.pixels(m)
    let a = Date(); let was = try #require(Self.before(cover, w, h, by: 8)); let slow = Date().timeIntervalSince(a)
    let b = Date(); let now = try #require(CoverText.grown(m, by: 8)); let quick = Date().timeIntervalSince(b)
    #expect(Self.pixels(now.image) == was.out)
    print(String(format: "GROWN an outline of 8 round a line of words 1,000 wide: %.1f ms, was %.1f ms", quick * 1000, slow * 1000))
    #expect(quick < slow / 3, "it took \(quick * 1000) ms; looking through everything took \(slow * 1000) ms")
  }
}
