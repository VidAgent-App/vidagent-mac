// Remove BG's Stroke: an outline round what a piece's cut-out keeps, drawn from its mask over what goes behind and under
// the cut-out, in the preview (Cutout.composite) and the render (Renderer.replacingBackground) alike. Drawn with Core
// Image alone (cheap enough for a mask that changes every frame): Solid Color (the mask grown: blurred and cut at a low
// level), Luminescence (two blurs of it), Offset (it, moved) and Paper (grown, torn by noise). Drawn along the mask's
// outline: Hand-drawn (a wobbly, grainy line a little way off), Straight Cut (the grown outline with its corners cut
// straight) and Dotted (a dashed line a little way off).
import Foundation
import CoreImage
import CoreGraphics

public enum CutoutOutline {
  public enum Style: String, CaseIterable, Sendable {
    case paper, luminescence, handDrawn, straightCut, solid, offset, dotted

    public var title: String {
      switch self {
      case .paper: "Paper Stroke"
      case .luminescence: "Luminescence"
      case .handDrawn: "Hand-drawn"
      case .straightCut: "Straight Cut Stroke"
      case .solid: "Solid Color Stroke"
      case .offset: "Offset Stroke"
      case .dotted: "Dotted Stroke"
      }
    }
    /// Its sliders, top to bottom.
    public var sliders: [Slider] {
      switch self {
      case .paper: [.size, .distance, .texture]
      case .luminescence, .straightCut, .solid: [.size, .opacity]
      case .handDrawn, .dotted: [.size, .distance]
      case .offset: [.horizontal, .vertical]
      }
    }
    public func standard(_ s: Slider) -> Double {
      switch (self, s) {
      case (.paper, .size): 35
      case (.paper, .distance): 25
      case (.paper, .texture): 60
      case (.luminescence, .size): 30
      case (.luminescence, .opacity): 60
      case (.handDrawn, .size): 10
      case (.handDrawn, .distance): 33
      case (.straightCut, .size): 10
      case (.solid, .size): 34
      case (.offset, .horizontal): 37
      case (.offset, .vertical): 52
      case (.dotted, .size): 10
      case (.dotted, .distance): 10
      case (_, .opacity): 100
      default: 50
      }
    }
    /// Its own colour (nil: Paper, whose colour can't change). Luminescence glows blue, the rest are white.
    public var standardColor: String? {
      switch self {
      case .paper: nil
      case .luminescence: "#64a0f5"
      default: "#ffffff"
      }
    }
    public var hasColor: Bool { self != .paper }
  }

  public enum Slider: String, CaseIterable, Sendable {
    case size, distance, texture, opacity, horizontal, vertical
    public var title: String {
      switch self {
      case .size: "Size"
      case .distance: "Distance"
      case .texture: "Texture"
      case .opacity: "Opacity"
      case .horizontal: "Horizontal"
      case .vertical: "Vertical"
      }
    }
    public var keyPath: WritableKeyPath<EditDocument.Outline, Double?> {
      switch self {
      case .size: \.size
      case .distance: \.distance
      case .texture: \.texture
      case .opacity: \.opacity
      case .horizontal: \.x
      case .vertical: \.y
      }
    }
  }

  /// A slider's value on an outline: its own, else the style's, 0…100.
  public static func value(_ o: EditDocument.Outline, _ s: Slider) -> Double {
    let style = Style(rawValue: o.style) ?? .solid
    return min(100, max(0, o[keyPath: s.keyPath] ?? style.standard(s)))
  }
  /// The colour it's drawn in, "#rrggbb" (nil for Paper).
  public static func color(_ o: EditDocument.Outline) -> String? {
    guard let style = Style(rawValue: o.style), style.hasColor else { return nil }
    return o.color.flatMap { rgb($0) != nil ? $0 : nil } ?? style.standardColor
  }

  static func rgb(_ hex: String) -> (r: CGFloat, g: CGFloat, b: CGFloat)? {
    var h = hex.trimmingCharacters(in: .whitespaces)
    if h.hasPrefix("#") { h.removeFirst() }
    guard h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
    return (CGFloat((v >> 16) & 255) / 255, CGFloat((v >> 8) & 255) / 255, CGFloat(v & 255) / 255)
  }

  // MARK: drawing

  /// The outline round `mask` (grey, white where kept; its extent is the frame), coloured and premultiplied, the frame's
  /// size; nil for none (no outline, an unknown style, or nothing kept). Draw it over what goes behind, then the cut-out.
  /// Pass `image` so Paper Stroke can tear a margin of the original photo inside its fibrous white border at Distance > 0.
  public static func drawn(_ o: EditDocument.Outline?, mask: CIImage, image: CIImage? = nil) -> CIImage? {
    guard let o, let style = Style(rawValue: o.style) else { return nil }
    let e = mask.extent
    guard e.width >= 2, e.height >= 2, e.width.isFinite, e.height.isFinite else { return nil }
    let short = Double(min(e.width, e.height))
    let v = { (s: Slider) in value(o, s) / 100 }
    // the mask firmed up: faint noise round a cut-out mustn't grow into blobs
    let m = mask.applyingFilter("CIColorMatrix", parameters: [
      "inputRVector": CIVector(x: 2.5, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 2.5, y: 0, z: 0, w: 0),
      "inputBVector": CIVector(x: 2.5, y: 0, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
      "inputBiasVector": CIVector(x: -0.75, y: -0.75, z: -0.75, w: 0)]).applyingFilter("CIColorClamp").cropped(to: e)
    let alpha: CIImage?
    switch style {
    case .solid:
      alpha = scaled(grown(m, by: v(.size) * 0.06 * short), v(.opacity))
    case .luminescence:
      let s1 = max(0.5, (0.002 + v(.size) * 0.035) * short)
      let near = blurred(m, s1), far = blurred(m, s1 * 3)
      let sum = near.applyingFilter("CIColorMatrix", parameters: gain(0.9 * v(.opacity)))
        .applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: far.applyingFilter("CIColorMatrix", parameters: gain(1.4 * v(.opacity)))])
      // (adding adds the alphas too: put it back to 1, or the sum is read as half)
      alpha = sum.settingAlphaOne(in: e).applyingFilter("CIColorClamp").cropped(to: e)
    case .offset:
      let dx = (v(.horizontal) - 0.5) * 2 * 0.16 * short, dy = (v(.vertical) - 0.5) * 2 * 0.16 * short
      alpha = m.clampedToExtent().transformed(by: CGAffineTransform(translationX: dx, y: dy)).cropped(to: e)
    case .paper:
      alpha = nil
    case .straightCut:
      let grow = (0.025 + v(.size) * 0.07) * short
      alpha = scaled(traced(m, grow: grow, frame: e) { ctx, loops, k in
        for loop in loops {
          let poly = simplified(loop, tolerance: 0.012 * short * k)
          guard poly.count > 2 else { continue }
          ctx.addLines(between: poly); ctx.closePath()
        }
        ctx.fillPath()
      }, v(.opacity))
    case .handDrawn:
      let width = (0.006 + v(.size) * 0.07) * short, gap = v(.distance) * 0.045 * short
      alpha = traced(m, grow: gap + width / 2, frame: e) { ctx, loops, k in
        ctx.setLineWidth(width * k); ctx.setLineCap(.round); ctx.setLineJoin(.round)
        for loop in loops {
          let line = wobbled(smoothed(loop, reach: 0.012 * short * k), amount: 0.003 * short * k, every: 0.07 * short * k)
          guard line.count > 2 else { continue }
          ctx.addLines(between: line); ctx.closePath()
        }
        ctx.strokePath()
      }.map { grainy($0, width: width, frame: e) }
    case .dotted:
      let width = (0.008 + v(.size) * 0.07) * short, gap = (0.006 + v(.distance) * 0.1) * short
      alpha = traced(m, grow: gap + width / 2, frame: e) { ctx, loops, k in
        ctx.setLineWidth(width * k); ctx.setLineCap(.round); ctx.setLineJoin(.round)
        ctx.setLineDash(phase: 0, lengths: [width * k * 2.4, width * k * 3.2])
        for loop in loops {
          // from its top, so the dashes stay put from frame to frame
          var line = smoothed(loop, reach: 0.02 * short * k)
          if let top = line.indices.max(by: { line[$0].y < line[$1].y }) { line = Array(line[top...] + line[..<top]) }
          guard line.count > 2 else { continue }
          ctx.addLines(between: line); ctx.closePath()
          ctx.strokePath()
        }
      }
    }
    if style == .paper { return paper(m, image: image, size: v(.size), distance: v(.distance), texture: v(.texture), short: short, frame: e) }
    guard let alpha, let c = color(o).flatMap(rgb) else { return nil }
    return colored(alpha, c).cropped(to: e)
  }

  /// A colour where a grey image is white, clear where it's black. The colour is an sRGB CIColor, as the render's other
  /// colours are, so a colour-managed context and a plain one draw the same colour.
  static func colored(_ a: CIImage, _ c: (r: CGFloat, g: CGFloat, b: CGFloat), alpha k: CGFloat = 1) -> CIImage {
    let e = a.extent
    let mask = k >= 0.999 ? a : a.applyingFilter("CIColorMatrix", parameters: gain(Double(k)))
    return CIImage(color: CIColor(red: c.r, green: c.g, blue: c.b)).cropped(to: e)
      .applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: e), kCIInputMaskImageKey: mask])
      .cropped(to: e)
  }
  static func gain(_ k: Double) -> [String: Any] {
    ["inputRVector": CIVector(x: k, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: k, z: 0, w: 0),
     "inputBVector": CIVector(x: 0, y: 0, z: k, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)]
  }
  static func scaled(_ a: CIImage?, _ k: Double) -> CIImage? {
    guard let a else { return nil }
    return k >= 0.999 ? a : a.applyingFilter("CIColorMatrix", parameters: gain(k))
  }
  static func blurred(_ m: CIImage, _ sigma: Double) -> CIImage {
    m.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: m.extent)
  }

  /// The mask grown by `d` pixels, edge smoothed: blurred, then cut where the blur has faded to 2 % (about 2σ out).
  /// Nil when it's nothing.
  static func grown(_ m: CIImage, by d: Double) -> CIImage? {
    guard d >= 0.5 else { return nil }
    let sigma = d / 2.05
    let b = blurred(m, sigma)
    // a cut about a pixel and a half wide: the blur falls by about 0.05/σ a pixel there. It never starts below black
    // (a thin stroke's wide cut would otherwise lift the whole background a little)
    let width = min(0.3, max(0.002, 0.07 / sigma)), from = max(0, 0.02 - width / 2)
    return b.applyingFilter("CIColorMatrix", parameters: [
      "inputRVector": CIVector(x: 1 / width, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 1 / width, z: 0, w: 0),
      "inputBVector": CIVector(x: 0, y: 0, z: 1 / width, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
      "inputBiasVector": CIVector(x: -from / width, y: -from / width, z: -from / width, w: 0)])
      .applyingFilter("CIColorClamp").cropped(to: m.extent)
  }

  // MARK: Paper

  /// A torn-paper photo collage cut-out:
  ///   - Distance (0…100, default 25) symmetrically expands the torn-out margin of the original photo around the subject
  ///     (0 hugs the silhouette tightly; 25 shows a narrow torn photo rim; 95 tears a wide photo halo).
  ///   - Size (0…100, default 35) sets the thickness of the bright-white fibrous torn-paper border around that tear.
  ///   - Texture (0…100, default 60) drives organic hand-torn edge waves, crisp micro-fibres and subtle matte paper grain
  ///     (0 gives a smooth, even paper edge), pinned to the cut-out's top so tears stay locked as the person moves.
  static func paper(_ m: CIImage, image: CIImage?, size: Double, distance: Double, texture: Double, short: Double, frame e: CGRect) -> CIImage? {
    let distPx = distance * 0.075 * short
    let borderPx = (0.002 + size * 0.030) * short
    let innerMask = distPx >= 0.5 ? (grown(m, by: distPx) ?? m) : m
    guard let outerMask = grown(m, by: max(0.5, distPx + borderPx)) else { return nil }
    // Smooth wide blur gives a clean, monotonic inward normal gradient across the full tear reach (no square noise blocks).
    let normalField = blurred(outerMask, max(6.0, 0.032 * short))
    let shadowMask = blurred(outerMask, max(1.0, 0.005 * short))
    let anchor = outlines(m, frame: e).flatMap { $0 }.max { $0.y < $1.y } ?? .zero
    guard let kernel = Self.paperKernel else { return colored(outerMask, (0.992, 0.992, 0.988)).cropped(to: e) }
    let photo = (image ?? CIImage(color: .clear)).cropped(to: e)
    let hasPhoto: CGFloat = image != nil ? 1 : 0
    let frameVec = CIVector(x: e.minX, y: e.minY, z: e.width, w: e.height)
    let anchorVec = CIVector(x: anchor.x.rounded(), y: anchor.y.rounded(), z: CGFloat(short), w: hasPhoto)
    let paramsVec = CIVector(x: CGFloat(size), y: CGFloat(distance), z: CGFloat(texture), w: CGFloat(borderPx))
    let reach = CGFloat((0.115 * texture + 0.016) * short + 8.0)
    let args: [Any] = [photo, m.cropped(to: e), innerMask.cropped(to: e), outerMask.cropped(to: e),
                       normalField.cropped(to: e), shadowMask.cropped(to: e), frameVec, anchorVec, paramsVec]
    return kernel.apply(extent: e,
                        roiCallback: { i, r in i == 0 ? r.intersection(e) : r.insetBy(dx: -reach, dy: -reach).intersection(e) },
                        arguments: args)?.cropped(to: e)
  }

  /// Metal kernel (`vaPaperStroke`) for organic hand-torn paper collage edges without blocky nearest-neighbour noise:
  /// smooth quintic multi-octave value noise displaces both the inner photo tear and the outer white fibrous paper border
  /// along the silhouette's local inward normal, adding subtle matte paper grain and a soft outer lift shadow.
  static let paperKernel: CIKernel? = {
    let source = #"""
    #include <CoreImage/CoreImage.h>
    using namespace metal;
    extern "C" {
      static float vaPaperHash(float2 p) {
        p = fract(p * float2(0.1031, 0.1030));
        p += dot(p, p.yx + 33.33);
        return fract((p.x + p.y) * p.x);
      }

      static float vaPaperNoise(float2 p) {
        float2 i = floor(p);
        float2 f = fract(p);
        float2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
        float a = vaPaperHash(i);
        float b = vaPaperHash(i + float2(1.0, 0.0));
        float c = vaPaperHash(i + float2(0.0, 1.0));
        float d = vaPaperHash(i + float2(1.0, 1.0));
        return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
      }

      static float vaPaperFbm2(float2 p) {
        float n = (vaPaperNoise(p) - 0.5) * 2.0;
        n += 0.48 * (vaPaperNoise(p * 2.17 + float2(7.3, 13.1)) - 0.5) * 2.0;
        return n / 1.48;
      }

      [[stitchable]] float4 vaPaperStroke(
        coreimage::sampler photo,
        coreimage::sampler baseM,
        coreimage::sampler innerM,
        coreimage::sampler outerM,
        coreimage::sampler normalField,
        coreimage::sampler shadowM,
        float4 frame,
        float4 anchor,
        float4 params,
        coreimage::destination d
      ) {
        float2 p = d.coord();
        float2 lo = frame.xy + 0.5;
        float2 hi = frame.xy + frame.zw - 0.5;
        float shortSide = max(1.0, anchor.z);
        float hasPhoto = anchor.w;
        float size = params.x;
        float dist = params.y;
        float tex = params.z;

        // Inward silhouette normal from the wide smooth blur of outerMask.
        float step = max(2.0, 0.005 * shortSide);
        float gx = normalField.sample(normalField.transform(clamp(p + float2(step, 0.0), lo, hi))).r
                 - normalField.sample(normalField.transform(clamp(p - float2(step, 0.0), lo, hi))).r;
        float gy = normalField.sample(normalField.transform(clamp(p + float2(0.0, step), lo, hi))).r
                 - normalField.sample(normalField.transform(clamp(p - float2(0.0, step), lo, hi))).r;
        float glen = length(float2(gx, gy));
        float2 N = (glen > 1e-4) ? (float2(gx, gy) / glen) : float2(0.0, 0.0);

        float2 q = (p - anchor.xy) / shortSide;
        float sizeGate = smoothstep(0.0, 0.05, size);

        // Smooth hand-torn contour waves + independent paper-bevel thickness variation + crisp micro-fibres.
        float coarse = vaPaperFbm2(q * 8.5) * (tex * 0.048 * shortSide);
        float extraRaw = clamp(vaPaperFbm2(q * 11.5 + float2(19.7, 37.3)) * 0.85 + 0.45, 0.0, 1.0);
        float extraBand = extraRaw * (tex * sizeGate * 0.042 * shortSide);
        float fineIn = vaPaperFbm2(q * 88.0 + float2(3.7, 11.3)) * (tex * 0.0065 * shortSide);
        float fineOut = vaPaperFbm2(q * 96.0 + float2(29.1, 5.9)) * (tex * 0.0080 * shortSide);

        float dInner = coarse + fineIn;
        if (dist < 0.01) { dInner = max(0.0, dInner * 0.25); }
        float dOuter = coarse + extraBand + fineOut;
        if (sizeGate > 0.001) { dOuter = max(dInner + 0.5, dOuter); } else { dOuter = dInner; }

        float baseA = baseM.sample(baseM.transform(clamp(p, lo, hi))).r;
        float inSample = smoothstep(0.18, 0.72, innerM.sample(innerM.transform(clamp(p + N * dInner, lo, hi))).r);
        float innerA = max(baseA, inSample);
        float outSample = smoothstep(0.18, 0.72, outerM.sample(outerM.transform(clamp(p + N * dOuter, lo, hi))).r);
        float outerA = max(innerA, outSample);

        // Soft outer lift shadow (pure black, invisible on black ground, separates white paper from bright sky).
        float shSample = shadowM.sample(shadowM.transform(clamp(p + N * dOuter + float2(0.0, 0.0035 * shortSide), lo, hi))).r;
        float shA = shSample * (1.0 - outerA) * 0.22 * sizeGate;

        if (outerA <= 0.001 && shA <= 0.001) { return float4(0.0); }

        // Matte bright-white fibrous paper surface.
        float grain = vaPaperNoise(q * 170.0 + float2(5.1, 8.7)) * 0.6
                    + vaPaperNoise(q * 340.0 + float2(13.4, 2.9)) * 0.4;
        float wVal = mix(0.996, 0.986 + 0.014 * grain, tex);
        float3 paperRGB = float3(wVal, wVal, wVal - 0.002);

        // Composite: shadow -> white torn paper -> torn-out original photo inside innerA.
        float3 rgb = paperRGB * outerA;
        float a = outerA + shA * (1.0 - outerA);

        if (hasPhoto > 0.5 && innerA > 0.001) {
          float4 pCol = photo.sample(photo.transform(p));
          float3 srcRGB = pCol.a > 1e-4 ? (pCol.rgb / pCol.a) : float3(0.0);
          float photoA = innerA * pCol.a;
          rgb = srcRGB * photoA + rgb * (1.0 - photoA);
          a = photoA + a * (1.0 - photoA);
        }
        return float4(rgb, a);
      }
    }
    """#
    do { return try CIKernel.kernels(withMetalString: source).first { $0.name == "vaPaperStroke" } }
    catch { FileHandle.standardError.write(Data("CutoutOutline: paper kernel didn't compile (\(error))\n".utf8)); return nil }
  }()

  // MARK: Hand-drawn's grain

  /// A drawn line's edges made grainy, as a crayon's: softened a little, then cut against fine noise.
  static func grainy(_ line: CIImage, width: Double, frame e: CGRect) -> CIImage {
    let soft = line.clampedToExtent().applyingGaussianBlur(sigma: max(0.6, width * 0.22)).cropped(to: e)
    let grain = CIFilter(name: "CIRandomGenerator")!.outputImage!
      .transformed(by: CGAffineTransform(scaleX: max(1, width * 0.12), y: max(1, width * 0.12)))
      .applyingFilter("CIColorMatrix", parameters: [
        "inputRVector": CIVector(x: -0.4, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: -0.4, y: 0, z: 0, w: 0),
        "inputBVector": CIVector(x: -0.4, y: 0, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
        "inputBiasVector": CIVector(x: 0.2, y: 0.2, z: 0.2, w: 0)])
      .cropped(to: e)
    // (soft − 0.5 + grain) × 5 + 0.5
    return soft.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: grain]).settingAlphaOne(in: e)
      .applyingFilter("CIColorMatrix", parameters: [
        "inputRVector": CIVector(x: 5, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 5, z: 0, w: 0),
        "inputBVector": CIVector(x: 0, y: 0, z: 5, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
        "inputBiasVector": CIVector(x: -2, y: -2, z: -2, w: 0)])
      .applyingFilter("CIColorClamp").cropped(to: e)
  }

  // MARK: along the outline

  nonisolated(unsafe) private static let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
  /// The outline is traced on a copy this many pixels on its long side.
  static let traceSide = 320.0
  /// Drawn at most this many pixels on the frame's long side.
  static let drawSide = 1440.0

  /// The mask grown by `grow` pixels, its outlines traced (the outer edge of each thing kept, in the frame's
  /// coordinates, y up), then drawn by `draw` on a grey canvas (white where drawn) scaled by k from the frame. The
  /// frame's edges don't count as an edge: what touches one carries on past it.
  static func traced(_ m: CIImage, grow: Double, frame e: CGRect, draw: (CGContext, [[CGPoint]], CGFloat) -> Void) -> CIImage? {
    let shape = grown(m, by: grow) ?? m
    let loops = outlines(shape, frame: e)
    guard !loops.isEmpty else { return nil }
    let k = CGFloat(min(1, drawSide / Double(max(e.width, e.height))))
    let w = max(1, Int((e.width * k).rounded())), h = max(1, Int((e.height * k).rounded()))
    var bytes = [UInt8](repeating: 0, count: w * h)
    bytes.withUnsafeMutableBytes { buf in
      guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
      ctx.setFillColor(gray: 1, alpha: 1); ctx.setStrokeColor(gray: 1, alpha: 1)
      // Core Graphics' y is up from the bottom row, as Core Image's
      let scaled = loops.map { $0.map { CGPoint(x: ($0.x - e.minX) * k, y: ($0.y - e.minY) * k) } }
      draw(ctx, scaled, k)
    }
    let img = CIImage(bitmapData: Data(bytes), bytesPerRow: w, size: CGSize(width: w, height: h), format: .L8, colorSpace: nil)
    return img.transformed(by: CGAffineTransform(scaleX: e.width / CGFloat(w), y: e.height / CGFloat(h))
      .concatenating(CGAffineTransform(translationX: e.minX, y: e.minY))).cropped(to: e)
  }

  /// The outer outline of each thing in a grey shape (over half white), in the frame's coordinates (y up), traced on a
  /// small copy with a margin round it; things smaller than 0.2 % of it are left out.
  static func outlines(_ shape: CIImage, frame e: CGRect) -> [[CGPoint]] {
    let g = traceSide / Double(max(e.width, e.height))
    let pad = Double(max(e.width, e.height)) * 0.05
    let b = e.insetBy(dx: -pad, dy: -pad)
    let gw = max(2, Int((b.width * g).rounded(.up))), gh = max(2, Int((b.height * g).rounded(.up)))
    let small = shape.clampedToExtent()
      .transformed(by: CGAffineTransform(translationX: -b.minX, y: -b.minY).concatenating(CGAffineTransform(scaleX: g, y: g)))
    var grey = [UInt8](repeating: 0, count: gw * gh)
    grey.withUnsafeMutableBytes { context.render(small, toBitmap: $0.baseAddress!, rowBytes: gw, bounds: CGRect(x: 0, y: 0, width: gw, height: gh), format: .L8, colorSpace: nil) }
    let on = grey.map { $0 > 127 }
    let loops = trace(on, w: gw, h: gh, least: max(8, gw * gh / 500))
    // grid (column, row down) → the frame
    return loops.map { $0.map { p in CGPoint(x: b.minX + (p.x + 0.5) / g, y: b.minY + (Double(gh) - p.y - 0.5) / g) } }
  }

  /// The outer boundary of each 8-connected thing in a grid (rows top first) at least `least` cells big, as cell
  /// positions (column, row), clockwise on screen (Moore neighbour tracing).
  static func trace(_ on: [Bool], w: Int, h: Int, least: Int) -> [[CGPoint]] {
    var label = [Int32](repeating: 0, count: w * h)
    var loops: [[CGPoint]] = []
    var next: Int32 = 0
    let dirs = [(1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0), (-1, -1), (0, -1), (1, -1)]
    func at(_ x: Int, _ y: Int) -> Bool { x >= 0 && y >= 0 && x < w && y < h && on[y * w + x] }
    var queue: [Int] = []
    for start in 0..<(w * h) where on[start] && label[start] == 0 {
      next += 1
      // the thing: filled from here (its first cell in reading order is on its outer edge)
      label[start] = next; queue.removeAll(keepingCapacity: true); queue.append(start)
      var head = 0
      while head < queue.count {
        let i = queue[head]; head += 1
        let x = i % w, y = i / w
        for (dx, dy) in dirs {
          let xx = x + dx, yy = y + dy
          guard xx >= 0, yy >= 0, xx < w, yy < h else { continue }
          let j = yy * w + xx
          if on[j] && label[j] == 0 { label[j] = next; queue.append(j) }
        }
      }
      guard queue.count >= least else { continue }
      // round its edge, clockwise, from its first cell (whose left is empty)
      let sx = start % w, sy = start / w
      var x = sx, y = sy, look = 4
      var loop: [CGPoint] = [CGPoint(x: x, y: y)]
      var first: Int?
      for _ in 0..<(8 * w * h) {
        var moved: Int?
        for n in 1...8 {
          let d = (look + n) % 8
          if at(x + dirs[d].0, y + dirs[d].1) { moved = d; break }
        }
        guard let d = moved else { break }                 // a single cell
        if x == sx && y == sy {
          if let first, first == d { break }               // round once (Jacob's stop)
          if first == nil { first = d }
        }
        x += dirs[d].0; y += dirs[d].1
        loop.append(CGPoint(x: x, y: y))
        // look again from the empty cell before this one
        look = d % 2 == 0 ? (d + 6) % 8 : (d + 5) % 8
      }
      if loop.count > 2 { loop.removeLast() }
      loops.append(loop)
    }
    return loops
  }

  /// A closed line, each point the mean of those within `reach` along it, then evened out to about a point a pixel.
  static func smoothed(_ loop: [CGPoint], reach: CGFloat) -> [CGPoint] {
    let even = resampled(loop, every: 1)
    let n = even.count, r = Int(reach.rounded())
    guard n > 4, r > 0 else { return even }
    let r2 = min(r, n / 3)
    var sx = 0.0, sy = 0.0
    for j in -r2...r2 { let p = even[(j + n) % n]; sx += p.x; sy += p.y }
    var out: [CGPoint] = []
    out.reserveCapacity(n)
    let c = Double(2 * r2 + 1)
    for i in 0..<n {
      out.append(CGPoint(x: sx / c, y: sy / c))
      let add = even[(i + r2 + 1) % n], drop = even[(i - r2 + n) % n]
      sx += add.x - drop.x; sy += add.y - drop.y
    }
    return out
  }

  /// A closed line with its points about `every` apart.
  static func resampled(_ loop: [CGPoint], every step: CGFloat) -> [CGPoint] {
    guard loop.count > 1, step > 0 else { return loop }
    var out: [CGPoint] = [loop[0]]
    var carry: CGFloat = 0
    for i in 0..<loop.count {
      let a = loop[i], b = loop[(i + 1) % loop.count]
      let len = hypot(b.x - a.x, b.y - a.y)
      guard len > 0 else { continue }
      var t = step - carry
      while t <= len { out.append(CGPoint(x: a.x + (b.x - a.x) * t / len, y: a.y + (b.y - a.y) * t / len)); t += step }
      carry = len - (t - step)
    }
    if out.count > 1, let last = out.last, hypot(last.x - out[0].x, last.y - out[0].y) < step / 2 { out.removeLast() }
    return out
  }

  /// A closed line pushed in and out across itself, slowly, as a hand does: the push changes about every `every`.
  static func wobbled(_ line: [CGPoint], amount: CGFloat, every: CGFloat) -> [CGPoint] {
    let n = line.count
    guard n > 4, amount > 0, every > 0 else { return line }
    var out = line
    var s: CGFloat = 0
    for i in 0..<n {
      if i > 0 { s += hypot(line[i].x - line[i - 1].x, line[i].y - line[i - 1].y) }
      let a = line[(i - 1 + n) % n], b = line[(i + 1) % n]
      let tx = b.x - a.x, ty = b.y - a.y, len = max(0.0001, hypot(tx, ty))
      let push = amount * (sin(s / every * 2 * .pi) * 0.6 + sin(s / every * 0.77 * 2 * .pi + 1.3) * 0.4)
      out[i] = CGPoint(x: line[i].x - ty / len * push, y: line[i].y + tx / len * push)
    }
    return out
  }

  /// A closed line with its corners cut straight: the fewest points within `tolerance` of it (Douglas–Peucker, from its
  /// two furthest-apart points).
  static func simplified(_ loop: [CGPoint], tolerance: CGFloat) -> [CGPoint] {
    let n = loop.count
    guard n > 3 else { return loop }
    let a = 0
    let b = (0..<n).max { hypot(loop[$0].x - loop[a].x, loop[$0].y - loop[a].y) < hypot(loop[$1].x - loop[a].x, loop[$1].y - loop[a].y) }!
    let first = douglas(Array(loop[a...b]), tolerance), second = douglas(Array(loop[b...]) + [loop[a]], tolerance)
    return Array(first.dropLast()) + Array(second.dropLast())
  }
  static func douglas(_ pts: [CGPoint], _ tol: CGFloat) -> [CGPoint] {
    guard pts.count > 2 else { return pts }
    var keep = [Bool](repeating: false, count: pts.count)
    keep[0] = true; keep[pts.count - 1] = true
    var stack = [(0, pts.count - 1)]
    while let (i, j) = stack.popLast() {
      guard j > i + 1 else { continue }
      let p = pts[i], q = pts[j]
      let dx = q.x - p.x, dy = q.y - p.y, len = max(0.0001, hypot(dx, dy))
      var far: CGFloat = -1, at = i
      for k in (i + 1)..<j {
        let d = abs((pts[k].x - p.x) * dy - (pts[k].y - p.y) * dx) / len
        if d > far { far = d; at = k }
      }
      if far > tol { keep[at] = true; stack.append((i, at)); stack.append((at, j)) }
    }
    return pts.indices.filter { keep[$0] }.map { pts[$0] }
  }
}
