// The look of the footage: camera moves (zooms, punch-ins, pans), transitions at cuts, colour grades, timed effects
// and B-roll in boxes (split screens, cards, picture-in-picture). The renderer draws them in Core Image, under the
// captions and graphics. `moves`, `transitions` and `effects` use timeline seconds. Sizes are output pixels on the
// edit's format.
import Foundation
import CoreImage
import CoreGraphics

extension EditDocument {
  /// A camera move on the footage over [from, to]: zoom (and optional pan x/y, as a share of the frame, and rotation
  /// in degrees) runs through its values, evenly spaced, with `ease` between each pair. Outside every move the
  /// camera is at rest (zoom 1). One value = held for the whole move (a punch-in).
  public struct Move: Codable, Sendable {
    public var from: Double, to: Double
    public var zoom: [Double]?
    public var x: [Double]?, y: [Double]?
    public var rot: [Double]?
    public var ease: String?               // linear | in | out | inOut | back | snap | spring
    public var focus: [Double]?            // the frame point that stays put, 0…1 (default: the upper-middle, where faces are)
  }

  /// What happens at a cut (`at`, timeline seconds). Blending kinds (fade, slide, push, wipe) run over
  /// [at − dur/2, at + dur/2], centred on the cut, from the outgoing shot to the incoming one with both still moving:
  /// each runs on past its end (or from before its start) by half the length, from its footage beyond the trim,
  /// holding its last (or first) frame only where the file has none; the video's length doesn't change. The others
  /// (flash, dip) peak at the cut over [at − dur/2, at + dur/2] on whichever shot is showing.
  public struct Transition: Codable, Sendable {
    public var at: Double
    public var kind: String
    public var dur: Double?
    public var dir: String?                // left | right | up | down: where the new shot moves
    public var color: String?
    public var over: Bool?                 // drawn over the graphics too (a panel sweeping across a title card)
  }

  /// A colour grade. Every field is optional; a piece's or B-roll's own grade overrides the edit's field by field.
  public struct Grade: Codable, Sendable, Equatable {
    public var exposure: Double?           // stops
    public var brightness: Double?         // −1…1, sRGB lift/dim (Adjust › Brightness: 1 − (1 − s)^(2.8^b))
    public var contrast: Double?           // 1 = unchanged
    public var saturation: Double?         // 1 = unchanged, 0 = black and white
    public var temperature: Double?        // −1…1, warmer +
    public var tint: Double?               // −1…1, magenta +
    public var fade: Double?               // lifted blacks (matte), in linear light: 0.01 is gentle, 0.06 strong
    public var tintColor: String?          // a colour wash…
    public var tintAmount: Double?         // …this strong (0…1)
    public var duotone: [String]?          // [shadows, highlights]
    public var vignette: Double?           // −1…1: darker edges (+), lighter (−)
    public var grain: Double?              // 0…1
    public var bloom: Double?              // 0…1: glow around highlights
    public var sharpen: Double?            // 0…1
    public var blur: Double?               // px on a 1080-wide frame
    public var halation: Double?           // 0…1: red-orange glow on highlights (film)
    public var chroma: Double?             // 0…1: RGB fringe
    public var brilliance: Double?         // −1…1: shadows lifted and highlights held (+), flatter (−)
    public var clarity: Double?            // 0…1: local contrast
    public var highlights: Double?         // −1…1: the bright tones up or down
    public var shadows: Double?            // −1…1: the dark tones up or down
    public var whites: Double?             // −1…1: the white point
    public var blacks: Double?             // −1…1: the black point
    public var hue: Double?                // −1…1: every colour turned round the wheel (±30°)
    public var hsl: [String: [Double]]?    // red orange yellow green cyan blue purple magenta: [hue, saturation, lightness], −1…1
    public var curves: [String: [Double]]? // luma red green blue: points x0, y0, x1, y1… in 0…1 (gamma-encoded), left to right
    public var wheels: [String: [Double]]? // shadows midtones highlights offset: [x, y, luma]; x, y a point in the unit circle
                                           // (the colour pushed: its direction the hue, red at the top), luma −1…1
    public var smart: [String: [Double]]?  // auto | correct | match: [strength 0…1, what the tool found…] (SmartColor.swift)
    public var filter: String?             // a ready-made look by name (Filters.swift, or a .cube look: Looks.swift)…
    public var filterAmount: Double?       // …this strong, 0…1 (default 1)
    /// The filter is the built-in one even where a person's own look has its name: written only then, when the
    /// built-in one is picked. A bare name is the person's own look when one is registered under it, else the built-in
    /// one (`builtInFilter`), so an edit saved with a person's look under a name a built-in one later took keeps
    /// drawing it.
    public var filterBuiltin: Bool?
    /// The built-in filter this grade draws, nil for none or for a person's own look.
    public var builtInFilter: Filters.Filter? { Filters.builtIn(filter, marked: filterBuiltin == true) }

    public init() {}
    /// `other`'s fields win where set.
    public func merged(_ other: Grade?) -> Grade {
      guard let o = other else { return self }
      var g = self
      g.exposure = o.exposure ?? exposure; g.brightness = o.brightness ?? brightness; g.contrast = o.contrast ?? contrast; g.saturation = o.saturation ?? saturation
      g.temperature = o.temperature ?? temperature; g.tint = o.tint ?? tint; g.fade = o.fade ?? fade
      g.tintColor = o.tintColor ?? tintColor; g.tintAmount = o.tintAmount ?? tintAmount; g.duotone = o.duotone ?? duotone
      g.vignette = o.vignette ?? vignette; g.grain = o.grain ?? grain; g.bloom = o.bloom ?? bloom
      g.sharpen = o.sharpen ?? sharpen; g.blur = o.blur ?? blur; g.halation = o.halation ?? halation; g.chroma = o.chroma ?? chroma
      g.brilliance = o.brilliance ?? brilliance; g.clarity = o.clarity ?? clarity; g.highlights = o.highlights ?? highlights
      g.shadows = o.shadows ?? shadows; g.whites = o.whites ?? whites; g.blacks = o.blacks ?? blacks; g.hue = o.hue ?? hue
      g.hsl = o.hsl ?? hsl; g.curves = o.curves ?? curves; g.wheels = o.wheels ?? wheels
      g.smart = o.smart ?? smart; g.filter = o.filter ?? filter; g.filterAmount = o.filterAmount ?? filterAmount
      g.filterBuiltin = o.filter != nil ? o.filterBuiltin : filterBuiltin   // (the marker goes with the filter it marks)
      return g
    }
  }

  /// A timed effect over the footage: flash, leak, shake, blur, glow, rgb, zoomBlur, strobe, bw, tint, grain, vhs,
  /// letterbox / bars (black bars, amount = share of the height), frame (style paper | film | polaroid | rounded | tape).
  public struct Effect: Codable, Sendable {
    public var kind: String
    public var from: Double, to: Double
    public var amount: Double?
    public var color: String?
    public var style: String?
    public var under: Bool?                // on the footage under boxed B-roll (a blurred speaker behind a card)
    public var count: Int?                 // ribbed: how many slats
    public var box: Rect?                  // glass: where the panel is
    public var radius: Double?
  }

  /// How a boxed B-roll (or a pop-up) comes in or goes out: slide | pop | fade | wipe | zoom | drop.
  public struct LayerMotion: Codable, Sendable {
    public var kind: String                // slide | pop | fade | wipe | zoom | drop | flip | carousel | scale (frames)
    public var dir: String?
    public var dur: Double?
    public var delay: Double?              // after the layer's start (stacked cards coming in one after another)
  }

  public struct Border: Codable, Sendable, Equatable {
    public var width: Double
    public var color: String?
    public init(width: Double, color: String? = nil) { self.width = width; self.color = color }
  }

  /// A coloured card behind a boxed B-roll, offset by [dx, dy] px (scrapbook stacks).
  public struct Backing: Codable, Sendable, Equatable {
    public var color: String
    public var offset: [Double]?
    public var tilt: Double?
    public init(color: String, offset: [Double]? = nil, tilt: Double? = nil) { self.color = color; self.offset = offset; self.tilt = tilt }
    /// How far it's moved from the card, right and down, in the edit's pixels ([dx, dy], one number for both; 18 each when
    /// it has none), as boxedCard moves it.
    public var shift: (dx: Double, dy: Double) {
      let o = offset.flatMap { $0.isEmpty || !$0.allSatisfy(\.isFinite) ? nil : $0 } ?? [18, 18]
      return (o[0], o.count > 1 ? o[1] : o[0])
    }
  }

  /// The speaker drawn in a box over a ground for a while: a card on a colour, one half of a split, an arch window.
  /// The footage fills the box, centred on the face. `enter` "scale" grows it out of the full frame.
  public struct Frame: Codable, Sendable {
    public var role: String?           // identifies legacy whole-video background removal
    public var from: Double, to: Double
    public var box: Rect
    public var shape: String?          // rect | rounded | circle | arch | slant | slantLeft
    public var radius: Double?
    public var border: Border?
    public var shadow: Bool?
    public var tilt: Double?
    public var background: String?     // "#hex" | "blur" (the footage, blurred) | "paper" | "black"
    public var image: String?          // a photo (or a video's first frame) in the project as the ground, filling the frame
    public var pattern: String?        // grid | dots | lines (drawn on the ground)
    public var patternColor: String?
    public var zoom: [Double]?         // the footage inside the box
    public var enter: LayerMotion?, exit: LayerMotion?
    public var cutout: Bool?           // just the person, on the ground (no background behind them)
    public var overBroll: Bool?        // during a full-frame B-roll: true, the speaker, in the box, on the B-roll;
                                       // false, the frame steps aside (the B-roll shows as it is: a removed background)
    public var opacity: Double?        // see-through (a ghosted speaker over B-roll)
    public var device: String?         // drawn as a device: "phone" (a dark bezel with a notch) | "window" (a title bar)
    public var focus: [Double]?        // the frame point kept in the box (a face), 0…1
  }
}

extension EditDocument.Grade {
  static let grader = Renderer(EditDocument(), media: [:])   // an empty edit: only its grading is used

  /// This grade on one picture (Core Image's linear working space), drawn as the renderer draws it: colour, then
  /// vignette and grain. The VidAgent camera records its looks with it.
  public func applied(to img: CIImage, t: Double = 0) -> CIImage { applied(to: img, t: t, frame: nil) }
  /// `frame`: the video's frame, where the picture is one clip placed in it (the editor's preview): a filter's vignette
  /// and darkening toward the edges sit on the frame's edges, as the render draws them, not the clip's.
  public func applied(to img: CIImage, t: Double, frame: CGRect?) -> CIImage {
    let k = img.extent.width / 1080
    return Self.grader.finished(Self.grader.graded(img, self, scale: k), self, t: t, scale: k, frame: frame)
  }
}

// MARK: - colours and easing

public enum LookMath {
  public static func color(_ s: String?, alpha: Double = 1) -> CIColor? {
    guard var h = s?.trimmingCharacters(in: .whitespaces), !h.isEmpty else { return nil }
    if h.lowercased().hasPrefix("rgb") {
      let n = h.components(separatedBy: CharacterSet(charactersIn: "0123456789.").inverted).compactMap(Double.init)
      guard n.count >= 3 else { return nil }
      return CIColor(red: n[0] / 255, green: n[1] / 255, blue: n[2] / 255, alpha: (n.count > 3 ? n[3] : 1) * alpha)
    }
    switch h.lowercased() { case "white": h = "#ffffff"; case "black": h = "#000000"; case "red": h = "#ff2a2a"; default: break }
    h = h.replacingOccurrences(of: "#", with: "")
    if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }
    guard h.count >= 6, let v = UInt64(h.prefix(6), radix: 16) else { return nil }
    let a = h.count == 8 ? Double(UInt64(h.suffix(2), radix: 16) ?? 255) / 255 : 1
    return CIColor(red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255, alpha: a * alpha)
  }

  public static func ease(_ p: Double, _ kind: String?) -> Double {
    let p = min(1, max(0, p))
    switch kind ?? "inOut" {
    case "linear": return p
    case "in": return p * p * p
    case "out": return 1 - pow(1 - p, 3)
    case "snap": return p > 0 ? 1 : 0
    case "back":                                  // overshoot, then settle
      let c1 = 1.70158, c3 = c1 + 1
      return 1 + c3 * pow(p - 1, 3) + c1 * pow(p - 1, 2)
    case "spring": return 1 - exp(-7 * p) * cos(10 * p)
    default: return p < 0.5 ? 4 * p * p * p : 1 - pow(-2 * p + 2, 3) / 2
    }
  }

  /// A value along evenly spaced keyframes at progress p.
  public static func along(_ v: [Double]?, _ p: Double, ease: String?, rest: Double) -> Double {
    guard let v, !v.isEmpty else { return rest }
    if v.count == 1 { return v[0] }
    let x = min(1, max(0, p)) * Double(v.count - 1)
    let i = min(v.count - 2, Int(x))
    return v[i] + (v[i + 1] - v[i]) * LookMath.ease(x - Double(i), ease)
  }

  /// Deterministic noise in −1…1 (shake, glitch slices): the same frame always looks the same.
  public static func noise(_ x: Double) -> Double {
    let s = sin(x * 12.9898 + 78.233) * 43758.5453
    return (s - floor(s)) * 2 - 1
  }

  public static func vector(_ dir: String?) -> CGVector {
    switch dir { case "right": return CGVector(dx: 1, dy: 0); case "up": return CGVector(dx: 0, dy: -1); case "down": return CGVector(dx: 0, dy: 1)
    default: return CGVector(dx: -1, dy: 0) }
  }
}

extension EditDocument.BRoll {
  /// Where a B-roll sits, in output pixels from the top-left (nil = the whole frame, replacing the speaker).
  public func frameBox(width W: Double, height H: Double) -> EditDocument.Rect? {
    if let box { return box }
    switch layout ?? "full" {
    case "top": return EditDocument.Rect(x: 0, y: 0, w: W, h: H / 2)
    case "bottom": return EditDocument.Rect(x: 0, y: H / 2, w: W, h: H / 2)
    case "left": return EditDocument.Rect(x: 0, y: 0, w: W / 2, h: H)
    case "right": return EditDocument.Rect(x: W / 2, y: 0, w: W / 2, h: H)
    case "card": return EditDocument.Rect(x: W * 0.08, y: H * 0.2, w: W * 0.84, h: W * 0.84 * 1.0)
    case "pip": return EditDocument.Rect(x: W * 0.56, y: H * 0.08, w: W * 0.38, h: W * 0.38 * 16 / 9)
    case "circle": return EditDocument.Rect(x: W * 0.2, y: H * 0.18, w: W * 0.6, h: W * 0.6)
    case "wide": return EditDocument.Rect(x: W * 0.06, y: H * 0.3, w: W * 0.88, h: W * 0.88 * 9 / 16)
    default: return nil
    }
  }
  public var boxed: Bool { box != nil || !(layout == nil || layout == "full") }
}

// MARK: - drawing

public extension Renderer {
  /// The camera (zoom, pan, rotation) at timeline t: the move covering t, else at rest.
  func camera(at t: Double) -> (zoom: Double, x: Double, y: Double, rot: Double, focus: CGPoint)? {
    guard let m = doc.moves.last(where: { t >= $0.from && t < $0.to }) else { return nil }
    let p = (t - m.from) / max(m.to - m.from, 0.001)
    let f = m.focus ?? [0.5, 0.4]
    return (LookMath.along(m.zoom, p, ease: m.ease, rest: 1), LookMath.along(m.x, p, ease: m.ease, rest: 0),
            LookMath.along(m.y, p, ease: m.ease, rest: 0), LookMath.along(m.rot, p, ease: m.ease, rest: 0),
            CGPoint(x: f[0], y: f.count > 1 ? f[1] : 0.4))
  }

  /// Applies the camera at t to a full-frame picture (Core Image space: origin bottom-left).
  func moved(_ img: CIImage, t: Double, frame: CGRect) -> CIImage {
    guard let (c, tr) = cameraMove(t: t, frame: frame) else { return img }
    // zoomed out: the picture as a card on the edit's ground (no smeared edges)
    if c.zoom < 1 { return img.transformed(by: tr).composited(over: ground(doc.background, pattern: nil, patternColor: nil, footage: img, frame: frame, scale: frame.width / Double(doc.format.width))).cropped(to: frame) }
    return img.clampedToExtent().transformed(by: tr).cropped(to: frame)
  }

  /// The camera at t as a move of the full frame (Core Image space), nil when it holds still: what `moved` draws, and
  /// what a person effect's mask follows (VideoEffectsPerson.swift).
  func cameraMove(t: Double, frame: CGRect) -> (camera: (zoom: Double, x: Double, y: Double, rot: Double, focus: CGPoint), move: CGAffineTransform)? {
    guard let c = camera(at: t), c.zoom != 1 || c.x != 0 || c.y != 0 || c.rot != 0 else { return nil }
    let W = frame.width, H = frame.height
    let fx = c.focus.x * W, fy = H - c.focus.y * H
    var tr = CGAffineTransform(translationX: -fx, y: -fy)
      .concatenating(CGAffineTransform(rotationAngle: -c.rot * .pi / 180))
      .concatenating(CGAffineTransform(scaleX: c.zoom, y: c.zoom))
      .concatenating(CGAffineTransform(translationX: fx + c.x * W, y: fy - c.y * H))
    // zoomed in around a point near the edge: keep the frame covered
    if c.zoom >= 1 && c.rot == 0 {
      let r = frame.applying(tr)
      var dx = 0.0, dy = 0.0
      if r.minX > 0 { dx = -r.minX } else if r.maxX < W { dx = W - r.maxX }
      if r.minY > 0 { dy = -r.minY } else if r.maxY < H { dy = H - r.maxY }
      tr = tr.concatenating(CGAffineTransform(translationX: dx, y: dy))
    }
    return (c, tr)
  }

  /// A grade applied to one picture (colour only; vignette and grain go on the whole frame afterwards).
  /// `open`: the picture is an overlay's own, with see-through room round it (the editor's preview grading it as the saved
  /// video grades the composed frame: ClipOverlayPictures.lanesGraded): its colour is kept to its shape before its blur,
  /// which then spreads it into that room, as the saved video's blur spreads it into the picture round it.
  func graded(_ input: CIImage, _ g: EditDocument.Grade, scale k: Double, open: Bool = false) -> CIImage {
    var img = input
    let ext = input.extent
    // the Smart tools first: corrections the rest of the grade builds on
    if let sm = g.smart {
      if let m = sm["match"] { img = upToWhite(img) { SmartColor.matched($0, m) } }
      for n in ["correct", "auto"] { if let v = sm[n], let sg = SmartColor.grade(n, v) { img = graded(img, sg, scale: k, open: open) } }
    }
    if let e = g.exposure, e != 0 { img = img.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: e]) }
    if let b = g.brightness, b != 0 {
      // Adjust › Brightness: smooth sRGB curve y = 1 − (1 − s)^(2.8^b) that lifts shadows and midtones strongly
      // while keeping black at 0 and white at 1 with no hard highlight clipping; HDR highlights carry on top.
      let p = pow(2.8, min(3, max(-3, b)))
      img = upToWhite(img) {
        $0.applyingFilter("CILinearToSRGBToneCurve")
          .applyingFilter("CIColorClamp", parameters: ["inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 0), "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1)])
          .applyingFilter("CIColorInvert")
          .applyingFilter("CIGammaAdjust", parameters: ["inputPower": p])
          .applyingFilter("CIColorInvert")
          .applyingFilter("CISRGBToneCurveToLinear")
      }
    }
    if g.contrast != nil || g.saturation != nil {
      // in gamma-encoded sRGB, where contrast pivots on mid-grey as in any editor (the working space is linear)
      img = img.applyingFilter("CILinearToSRGBToneCurve")
        .applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: g.contrast ?? 1, kCIInputSaturationKey: g.saturation ?? 1, kCIInputBrightnessKey: 0])
        .applyingFilter("CISRGBToneCurveToLinear")
    }
    let tones = [g.blacks, g.shadows, g.highlights, g.whites].map { $0 ?? 0 }
    if tones.contains(where: { $0 != 0 }) {
      // the black point, shadows, highlights and white point as a tone curve (Core Image applies it to gamma-encoded tones)
      let (b, sh, hi, w) = (tones[0], tones[1], tones[2], tones[3])
      // a black point up lifts the blacks, down crushes them; a white point up clips the brightest, down dims them
      let x = [max(0, -b * 0.12), 0.25, 0.5, 0.75, 1 - max(0, w) * 0.12]
      let y = [max(0, b * 0.12), 0.25 + sh * 0.12, 0.5, 0.75 + hi * 0.12, 1 + min(0, w) * 0.15]
      img = upToWhite(img) { $0.applyingFilter("CIToneCurve", parameters: [
        "inputPoint0": CIVector(x: x[0], y: y[0]), "inputPoint1": CIVector(x: x[1], y: y[1]), "inputPoint2": CIVector(x: x[2], y: y[2]),
        "inputPoint3": CIVector(x: x[3], y: min(1, y[3])), "inputPoint4": CIVector(x: x[4], y: y[4])]) }
    }
    if let b = g.brilliance, b != 0 {
      img = b > 0
        ? img.applyingFilter("CIHighlightShadowAdjust", parameters: ["inputShadowAmount": b * 0.7, "inputHighlightAmount": 1 - b * 0.35, kCIInputRadiusKey: 0])
        : img.applyingFilter("CIHighlightShadowAdjust", parameters: ["inputShadowAmount": b * 0.4, "inputHighlightAmount": 1, kCIInputRadiusKey: 0])
    }
    if ColorCube.needed(g) { img = hdrPicture ? HDRCarry.through(img) { ColorCube.applied($0, g, byHand: true) } : ColorCube.applied(img, g) }
    if let h = g.hue, h != 0 { img = img.applyingFilter("CIHueAdjust", parameters: [kCIInputAngleKey: h * .pi / 6]) }
    if let t = g.temperature, t != 0 {
      // Core Image moves the picture away from the target: a lower target warms it (AdjustTests checks the direction)
      img = img.applyingFilter("CITemperatureAndTint", parameters: [
        "inputNeutral": CIVector(x: 6500, y: 0), "inputTargetNeutral": CIVector(x: 6500 - 2500 * t, y: 0)])
    }
    if let t = g.tint, t != 0 { img = upToWhite(img) { Self.hueTinted($0, t) } }
    if let d = g.duotone, d.count == 2, let a = LookMath.color(d[0]), let b = LookMath.color(d[1]) {
      img = img.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
        .applyingFilter("CIFalseColor", parameters: ["inputColor0": a, "inputColor1": b])
    }
    if let c = LookMath.color(g.tintColor), let a = g.tintAmount, a > 0 {
      img = upToWhite(img) { under in
        let wash = CIImage(color: c).cropped(to: ext).applyingFilter("CIMultiplyBlendMode", parameters: [kCIInputBackgroundImageKey: under])
        return mix(under, wash.applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: 0.08]), a)
      }
    }
    if let f = g.fade, f > 0 {
      img = img.applyingFilter("CIColorMatrix", parameters: [
        "inputRVector": CIVector(x: 1 - f, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 1 - f, z: 0, w: 0),
        "inputBVector": CIVector(x: 0, y: 0, z: 1 - f, w: 0), "inputBiasVector": CIVector(x: f * 0.9, y: f * 0.9, z: f * 0.95, w: 0)])
    }
    if let b = g.blur, b > 0 {
      // (an open picture: what its colours did to the room round it taken off first, so only the picture spreads)
      if open { img = Self.keptToShape(img, of: input) }
      img = img.clampedToExtent().applyingGaussianBlur(sigma: b * k).cropped(to: ext)
    }
    if let s = g.sharpen, s > 0 { img = img.applyingFilter("CISharpenLuminance", parameters: [kCIInputSharpnessKey: s * 0.8, kCIInputRadiusKey: 1.5 * k]) }
    if let c = g.clarity, c > 0 {
      img = img.clampedToExtent().applyingFilter("CIUnsharpMask", parameters: [kCIInputRadiusKey: 24 * k, kCIInputIntensityKey: c * 0.9]).cropped(to: ext)
    }
    if let b = g.bloom, b > 0 { img = glow(img, amount: b, scale: k) }
    if let h = g.halation, h > 0 {
      // clamped: the darkened copy goes below zero in the shadows, which would take red away there instead of adding it
      let hi = img.applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 2.2, kCIInputBrightnessKey: -0.35])
        .applyingFilter("CIColorClamp").clampedToExtent().applyingGaussianBlur(sigma: 14 * k).cropped(to: ext)
        .applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: h, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: h * 0.35, z: 0, w: 0),
                                                      "inputBVector": CIVector(x: 0, y: 0, z: h * 0.15, w: 0)])
      img = hi.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: img]).cropped(to: ext)
    }
    if let c = g.chroma, c > 0 { img = rgbSplit(img, px: c * 8 * k) }
    // a filter: its recipe over this colour, mixed in by its strength
    if (g.filterAmount ?? 1) > 0 {
      if let f = g.builtInFilter {
        // (a colour table, as a .cube look is, mixed in by its strength as the colours are seen, so the standard 0.8
        // gives its default; in an HDR picture the part up to white is drawn and mixed so, and the light past it carried
        // on top; else its recipe)
        if let cube = f.cube {
          let amount = g.filterAmount ?? 1
          img = upToWhite(img) { up in self.mixSeen(up, (self.hdrPicture ? cube.applied(to: up, byHand: true) : cube.applied(to: up)).cropped(to: ext), amount) }
        } else {
          img = mix(img, graded(img, f.grade, scale: k, open: open), g.filterAmount ?? 1)
        }
      }
      else if let cube = Looks.cube(g.filter) { img = mix(img, (hdrPicture ? HDRCarry.through(img) { cube.applied(to: $0, byHand: true) } : cube.applied(to: img)).cropped(to: ext), g.filterAmount ?? 1) }   // a .cube look
    }
    return img.cropped(to: ext)
  }

  /// Whole-frame finish from the grade on screen (the edit's, merged with a piece's own): vignette and grain.
  /// `toPicture`: the picture is an overlay's own, `frame` the video's frame in the frame's own pixels, and this takes
  /// those to the picture's (a turn, a flip and a move: ClipOverlayPictures.InFrame). The vignette, the darkening toward
  /// the edges and the grain are laid as the saved video lays them on the composed frame, turned with the overlay, and
  /// the grain goes on the picture's own colour where it's partly see-through.
  func finished(_ input: CIImage, _ g: EditDocument.Grade?, t: Double, scale k: Double, frame: CGRect? = nil, toPicture: CGAffineTransform? = nil) -> CIImage {
    guard let g else { return input }
    var img = input
    let edges = frame ?? input.extent                       // (whose edges the vignette and darkening follow)
    // a filter's vignette and grain, by its strength, on top of the grade's own
    let f = g.builtInFilter?.grade, amount = g.filterAmount ?? 1
    let v = (g.vignette ?? 0) + (f?.vignette ?? 0) * amount, n = (g.grain ?? 0) + (f?.grain ?? 0) * amount
    if v != 0 { img = vignette(img, v, in: edges, toPicture: toPicture) }
    // (the filter's own darkening toward the edges, by its strength)
    if let s = g.builtInFilter?.shade, amount > 0 { img = upToWhite(img) { shaded($0, s, amount: amount, in: edges, toPicture: toPicture) } }
    if n > 0 {
      if let toPicture {
        // (on its colour as it is where it's partly see-through, then as see-through as it was)
        let shape = img, e = img.extent
        let opaque = img.unpremultiplyingAlpha().settingAlphaOne(in: e)
        img = grain(opaque, amount: n, t: t, scale: k, toPicture: toPicture)
          .applyingFilter("CIBlendWithAlphaMask", parameters: [kCIInputBackgroundImageKey: CIImage.clear.cropped(to: e), kCIInputMaskImageKey: shape]).cropped(to: e)
      } else {
        img = upToWhite(img) { grain($0, amount: n, t: t, scale: k) }
      }
    }
    return img
  }

  /// Adjust › Hue, the tint, green (−) to magenta (+): a 3 × 3 matrix on gamma-encoded sRGB that grows evenly with the
  /// slider, I + t × `hueTintStep` for t = tint (−1…1, the slider's −50…50), clamped to black and white. On greys it is
  /// about as strong as Core Image's tint was; on strong colours it moves much less (green at +50 takes red 18, not 85).
  static let hueTintStep: [[Double]] = [[0.0410, 0.0926, 0.0011], [-0.0040, -0.0443, -0.0038], [0.0014, 0.0111, 0.0960]]
  static func hueTinted(_ img: CIImage, _ t: Double) -> CIImage {
    let m = (0..<3).map { i in (0..<3).map { j in (i == j ? 1 : 0) + t * hueTintStep[i][j] } }
    let row = { (i: Int) in CIVector(x: m[i][0], y: m[i][1], z: m[i][2], w: 0) }
    return img.applyingFilter("CILinearToSRGBToneCurve")
      .applyingFilter("CIColorMatrix", parameters: ["inputRVector": row(0), "inputGVector": row(1), "inputBVector": row(2),
                                                     "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1), "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 0)])
      .applyingFilter("CIColorClamp", parameters: ["inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 0), "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1)])
      .applyingFilter("CISRGBToneCurveToLinear")
  }

  /// A tool that only knows black to white, on a picture that in an HDR save runs brighter: it's given the picture up
  /// to white and the rest is carried through on top (HDRCarry). In an ordinary save the tool is handed the picture
  /// as it always was.
  func upToWhite(_ img: CIImage, _ tool: (CIImage) -> CIImage) -> CIImage {
    hdrPicture ? HDRCarry.through(img, tool) : tool(img)
  }

  /// A tool that stops at white but only moves or mixes pixels (a mirror, colour channels pulled apart): in an HDR save
  /// it's given the picture brought down under white and the result is brought back up, so highlights move with the
  /// picture (HDRCarry.scaled). In an ordinary save the tool is handed the picture as it always was.
  func movedOnly(_ img: CIImage, _ tool: (CIImage) -> CIImage) -> CIImage {
    hdrPicture ? HDRCarry.scaled(img, tool) : tool(img)
  }

  /// `amount` of b over a, mixed in the values the saved video stores (its delivery space: Rec.709, or an HDR save's HLG,
  /// which keeps highlights past white), so a Dissolve's frames in the file step evenly (half way, half of each).
  func evenMix(_ a: CIImage, _ b: CIImage, _ amount: Double) -> CIImage {
    guard amount > 0.001 else { return a }
    guard amount < 0.999 else { return b }
    let space = hdrPicture ? PictureColor.hdrDelivery : PictureColor.delivery
    guard let ga = a.matchedFromWorkingSpace(to: space), let gb = b.matchedFromWorkingSpace(to: space) else { return mix(a, b, amount) }
    let mixed = gb.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: gb, kCIInputImageKey: ga, kCIInputTimeKey: amount])
    return (mixed.matchedToWorkingSpace(from: space) ?? mixed).cropped(to: a.extent)
  }

  func mix(_ a: CIImage, _ b: CIImage, _ amount: Double) -> CIImage {
    amount >= 0.999 ? b : b.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: b, kCIInputImageKey: a, kCIInputTimeKey: max(0, amount)]).cropped(to: a.extent)
  }

  /// `mix`, as the colours are seen (sRGB-encoded) rather than as light.
  func mixSeen(_ a: CIImage, _ b: CIImage, _ amount: Double) -> CIImage {
    amount >= 0.999 ? b : mix(a.applyingFilter("CILinearToSRGBToneCurve"), b.applyingFilter("CILinearToSRGBToneCurve"), amount).applyingFilter("CISRGBToneCurveToLinear").cropped(to: a.extent)
  }

  func glow(_ img: CIImage, amount: Double, scale k: Double) -> CIImage {
    img.clampedToExtent().applyingFilter("CIBloom", parameters: [kCIInputRadiusKey: 18 * k, kCIInputIntensityKey: amount * 1.2]).cropped(to: img.extent)
  }

  /// `toPicture`: `frame` is in the frame's own pixels, and this takes them to the picture's (a turn, a flip, a move).
  func vignette(_ img: CIImage, _ v: Double, in frame: CGRect? = nil, toPicture: CGAffineTransform? = nil) -> CIImage {
    let e = img.extent, f = frame ?? e
    let c = CGPoint(x: f.midX, y: f.midY).applying(toPicture ?? .identity)
    return img.applyingFilter("CIVignetteEffect", parameters: [kCIInputCenterKey: CIVector(x: c.x, y: c.y),
      // below 0 (Adjust's white vignette) Core Image lightens much harder than it darkens: a third as much
      kCIInputRadiusKey: hypot(f.width, f.height) * 0.42, kCIInputIntensityKey: v > 0 ? v * 1.1 : v * 0.35, "inputFalloff": 0.6]).cropped(to: e)
  }

  /// A filter's darkening toward the frame's edges (`Filters.Shade`), as the colours are seen; the picture as it is if
  /// the kernel can't be made.
  /// `frame`: whose edges it follows (the picture's own by default). `toPicture`: `frame` is in the frame's own pixels,
  /// and this takes them to the picture's (a turn, a flip, a move): the darkening is laid turned with it.
  func shaded(_ img: CIImage, _ s: Filters.Shade, amount: Double, in frame: CGRect? = nil, toPicture: CGAffineTransform? = nil) -> CIImage {
    let e = img.extent, f = frame ?? e
    guard !e.isInfinite, f.width > 1, f.height > 1, !f.isInfinite else { return img }
    let seen = img.applyingFilter("CILinearToSRGBToneCurve")
    let law = CIVector(x: min(1, max(0, amount)) * s.depth, y: s.start, z: s.power)
    let out: CIImage?
    if let toPicture {
      // (its middle where the frame's is on the picture, and each pixel taken back into the frame's own axes)
      let c = CGPoint(x: f.midX, y: f.midY).applying(toPicture), back = toPicture.inverted()
      out = Self.shadeTurnedKernel?.apply(extent: e, arguments: [seen, CIVector(x: c.x, y: c.y, z: f.width / 2, w: f.height / 2),
                                                                  CIVector(x: back.a, y: back.c, z: back.b, w: back.d), law])
    } else {
      guard let k = Self.shadeKernel else { return img }
      out = k.apply(extent: e, arguments: [seen, CIVector(x: f.midX, y: f.midY, z: f.width / 2, w: f.height / 2), law])
    }
    return (out ?? seen).applyingFilter("CISRGBToneCurveToLinear").cropped(to: e)
  }
  /// The darkening toward the edges on an overlay's own picture, turned (ClipOverlayPictures.lanesGraded): `turn` takes a
  /// pixel's place from the frame's middle into the frame's own axes.
  static let shadeTurnedKernel: CIColorKernel? = {
    let source = """
    #include <CoreImage/CoreImage.h>
    extern "C" {
      [[stitchable]] float4 vaFilterShadeTurned(coreimage::sample_t s, float4 frame, float4 turn, float3 law, coreimage::destination d) {
        float2 p = d.coord() - frame.xy;
        float2 uv = float2(dot(turn.xy, p), dot(turn.zw, p)) / frame.zw;
        float r = length(uv) / 1.41421356;
        float x = clamp((r - law.y) / max(0.01, 1.0 - law.y), 0.0, 1.0);
        float kept = 1.0 - law.x * pow(x, law.z);
        return float4(s.rgb * kept, s.a);
      }
    }
    """
    do { return try CIKernel.kernels(withMetalString: source).compactMap { $0 as? CIColorKernel }.first }
    catch { FileHandle.standardError.write(Data("Look: the turned filter darkening's kernel didn't compile (\(error)); drawn without it\n".utf8)); return nil }
  }()
  static let shadeKernel: CIColorKernel? = {
    let source = """
    #include <CoreImage/CoreImage.h>
    extern "C" {
      [[stitchable]] float4 vaFilterShade(coreimage::sample_t s, float4 frame, float3 law, coreimage::destination d) {
        float2 uv = (d.coord() - frame.xy) / frame.zw;
        float r = length(uv) / 1.41421356;
        float x = clamp((r - law.y) / max(0.01, 1.0 - law.y), 0.0, 1.0);
        float kept = 1.0 - law.x * pow(x, law.z);
        return float4(s.rgb * kept, s.a);
      }
    }
    """
    do { return try CIKernel.kernels(withMetalString: source).compactMap { $0 as? CIColorKernel }.first }
    catch { FileHandle.standardError.write(Data("Look: the filter darkening's kernel didn't compile (\(error)); drawn without it\n".utf8)); return nil }
  }()

  /// `toPicture`: the grain laid in the frame's own pixels (`k` the frame's), taken to the picture's by this (an overlay's
  /// own picture, turned with it: ClipOverlayPictures.lanesGraded).
  func grain(_ img: CIImage, amount: Double, t: Double, scale k: Double, toPicture: CGAffineTransform? = nil) -> CIImage {
    let e = img.extent
    let f = (t * 30).rounded()
    // grey value from the noise's green channel: g' = 0.5 + (g - 0.5) * amount
    var noise = CIFilter(name: "CIRandomGenerator")!.outputImage!
      .transformed(by: CGAffineTransform(translationX: CGFloat(LookMath.noise(f) * 900), y: CGFloat(LookMath.noise(f + 7) * 900)))
      .transformed(by: CGAffineTransform(scaleX: max(1, 1.6 * k), y: max(1, 1.6 * k)))
    if let toPicture { noise = noise.transformed(by: toPicture) }
    let grey = noise
      .applyingFilter("CIColorMatrix", parameters: [
        "inputRVector": CIVector(x: 0, y: amount * 0.6, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: amount * 0.6, z: 0, w: 0),
        "inputBVector": CIVector(x: 0, y: amount * 0.6, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
        "inputBiasVector": CIVector(x: 0.5 - amount * 0.3, y: 0.5 - amount * 0.3, z: 0.5 - amount * 0.3, w: 1)])
      .cropped(to: e)
    // the overlay blend turns values past white (a glow or halation before it) negative, black: clamped first
    return grey.applyingFilter("CIOverlayBlendMode", parameters: [kCIInputBackgroundImageKey: img.applyingFilter("CIColorClamp")]).cropped(to: e)
  }

  func rgbSplit(_ img: CIImage, px: Double) -> CIImage {
    let e = img.extent
    func channel(_ r: Double, _ g: Double, _ b: Double, dx: Double) -> CIImage {
      img.clampedToExtent().applyingFilter("CIColorMatrix", parameters: [
        "inputRVector": CIVector(x: r, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: g, z: 0, w: 0),
        "inputBVector": CIVector(x: 0, y: 0, z: b, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
        .transformed(by: CGAffineTransform(translationX: dx, y: 0))
    }
    // (an HDR save: each colour taken straight from its shifted copy, highlights, wide colours and clear parts as they are)
    if hdrPicture, let split = HDRCarry.channels(red: img.clampedToExtent().transformed(by: CGAffineTransform(translationX: px, y: 0)), green: img,
                                                blue: img.clampedToExtent().transformed(by: CGAffineTransform(translationX: -px, y: 0)), extent: e) { return split.cropped(to: e) }
    let r = channel(1, 0, 0, dx: px), g = channel(0, 1, 0, dx: 0), b = channel(0, 0, 1, dx: -px)
    // the three copies' alphas add up: back to an opaque picture
    return r.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: g])
      .applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: b])
      .settingAlphaOne(in: e)      // (the copies' alphas added up to three: set back to one as it stands; a colour clamp would first divide by it)
      .applyingFilter("CIColorClamp", parameters: ["inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 0), "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1)]).cropped(to: e)
  }

  func colorLayer(_ c: CIColor, _ e: CGRect) -> CIImage { CIImage(color: c).cropped(to: e) }

  /// A warm light leak: a soft orange-pink glow drifting across the frame, `a` strong (screen blend).
  func leak(_ img: CIImage, amount a: Double, progress p: Double, color: CIColor?) -> CIImage {
    let e = img.extent
    let c = color ?? CIColor(red: 1, green: 0.55, blue: 0.25)
    let centre = CIVector(x: e.minX + e.width * (-0.1 + 1.2 * p), y: e.minY + e.height * (0.75 - 0.3 * p))
    let g = CIFilter(name: "CIRadialGradient", parameters: [
      "inputCenter": centre, "inputRadius0": e.width * 0.1, "inputRadius1": e.width * 0.95,
      "inputColor0": CIColor(red: c.red * a, green: c.green * a, blue: c.blue * a, alpha: 1),
      "inputColor1": CIColor(red: 0, green: 0, blue: 0, alpha: 1)])!.outputImage!.cropped(to: e)
    return g.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: img]).cropped(to: e)
  }

  /// A shape's mask (white inside) over `frame`, for a box in Core Image space: drawn once with Core Graphics and kept.
  func shapeMask(_ shape: String?, _ r: CGRect, radius: Double, frame: CGRect) -> CIImage {
    let key = "\(shape ?? "rect")|\(Int(r.minX)),\(Int(r.minY)),\(Int(r.width)),\(Int(r.height))|\(Int(radius))"
    if let m = masks[key] { return m }
    let w = Int(frame.width.rounded()), h = Int(frame.height.rounded())
    guard let cg = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                             bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return roundedMask(r, radius: radius) }
    cg.setFillColor(gray: 1, alpha: 1)
    let path = CGMutablePath()
    switch shape ?? "rect" {
    case "torn": path.addPath(tornPath(r, amount: max(6, min(r.width, r.height) * 0.018)))
    case "steps": path.addPath(stepsPath(r))
    case "blob": path.addPath(blobPath(r))
    case "circle": path.addEllipse(in: r)
    case "arch":                                       // round top (Core Graphics space is bottom-up, like Core Image)
      let rad = r.width / 2
      path.move(to: CGPoint(x: r.minX, y: r.minY)); path.addLine(to: CGPoint(x: r.minX, y: r.maxY - rad))
      path.addArc(center: CGPoint(x: r.midX, y: r.maxY - rad), radius: rad, startAngle: .pi, endAngle: 0, clockwise: true)
      path.addLine(to: CGPoint(x: r.maxX, y: r.minY)); path.closeSubpath()
    case "slantTop", "slantTopLeft":                   // the top edge on a slant (rising to the right, or the left)
      let d = r.height * 0.1, left = shape == "slantTopLeft"
      path.move(to: CGPoint(x: r.minX, y: r.minY)); path.addLine(to: CGPoint(x: r.maxX, y: r.minY))
      path.addLine(to: CGPoint(x: r.maxX, y: r.maxY - (left ? d : 0))); path.addLine(to: CGPoint(x: r.minX, y: r.maxY - (left ? 0 : d))); path.closeSubpath()
    case "slant", "slantLeft":                         // a parallelogram: one side leans by 12% of the width
      let d = r.width * 0.12, left = shape == "slantLeft"
      path.move(to: CGPoint(x: r.minX + (left ? d : 0), y: r.minY)); path.addLine(to: CGPoint(x: r.maxX, y: r.minY))
      path.addLine(to: CGPoint(x: r.maxX - (left ? 0 : d), y: r.maxY)); path.addLine(to: CGPoint(x: r.minX, y: r.maxY)); path.closeSubpath()
    default:
      let rr = min(radius, min(r.width, r.height) / 2)
      if rr > 0 { path.addRoundedRect(in: r, cornerWidth: rr, cornerHeight: rr) } else { path.addRect(r) }
    }
    cg.addPath(path); cg.fillPath()
    guard let img = cg.makeImage() else { return roundedMask(r, radius: radius) }
    let m = CIImage(cgImage: img)
    if masks.count > 60 { masks.removeAll() }
    masks[key] = m
    return m
  }

  /// Background's Blur, strengths 1 to 4, as the Gaussian blur's sigma in pixels of a 1080-wide frame. nil (and
  /// anything else) is 3: the one blur there was before them.
  public static func groundBlurSigma(_ strength: Int?) -> Double {
    switch strength { case 1: 12; case 2: 24; case 4: 64; default: 40 }
  }

  /// A ground: a colour, paper (warm off-white with grain), with an optional grid, dots or lines pattern.
  /// `blur`: with "blur", how strongly (1…4, Background's four tiles; nil the one blur there was before them).
  func ground(_ bg: String?, pattern: String?, patternColor: String?, footage: CIImage?, frame e: CGRect, scale k: Double, t: Double = 0, blur: Int? = nil) -> CIImage {
    var g: CIImage
    if let bg, let f = fancyGround(bg, footage: footage, frame: e, t: t, scale: k) { g = f } else {
    switch bg ?? "black" {
    case "blur": g = (footage ?? colorLayer(.black, e)).clampedToExtent().applyingGaussianBlur(sigma: Self.groundBlurSigma(blur) * k).cropped(to: e)
      .applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: -0.6])
    case "paper": g = grain(colorLayer(CIColor(red: 0.95, green: 0.93, blue: 0.88), e), amount: 0.22, t: 0, scale: k)
    case "newsprint": g = newsprint(e, scale: k)
    default: g = colorLayer(LookMath.color(bg) ?? .black, e)
    }
    }
    if let pattern, let path = patternPath(pattern, frame: e, scale: k) {     // triangles, hatch, newsprint
      return masked(colorLayer(LookMath.color(patternColor) ?? CIColor(red: 0, green: 0, blue: 0, alpha: 0.12), e), pathMask(path, frame: e)).composited(over: g).cropped(to: e)
    }
    if let pattern, pattern != "none" {
      let c = LookMath.color(patternColor) ?? CIColor(red: 0, green: 0, blue: 0, alpha: 0.12)
      let step = 64 * k, lineW = max(1.2, 2 * k)
      var lines = CIImage.empty()
      if pattern == "grid" || pattern == "lines" {
        var y = e.minY; while y < e.maxY { lines = colorLayer(c, CGRect(x: e.minX, y: y, width: e.width, height: lineW)).composited(over: lines); y += step }
      }
      if pattern == "grid" {
        var x = e.minX; while x < e.maxX { lines = colorLayer(c, CGRect(x: x, y: e.minY, width: lineW, height: e.height)).composited(over: lines); x += step }
      }
      if pattern == "dots" {
        var y = e.minY + step / 2
        while y < e.maxY { var x = e.minX + step / 2; while x < e.maxX { lines = colorLayer(c, CGRect(x: x, y: y, width: 3 * k, height: 3 * k)).composited(over: lines); x += step }; y += step }
      }
      g = lines.composited(over: g).cropped(to: e)
    }
    return g
  }

  /// The speaker's frame at t (a box over a ground), drawn from the full-frame footage.
  func framedSpeaker(_ picture: CIImage, t: Double, frame e: CGRect, scale k: Double, speaker: CIImage? = nil) -> CIImage {
    // over a full-frame B-roll: the speaker's footage in the box, the B-roll as the ground
    let img = speaker ?? picture
    let fullBroll = doc.broll.contains { t >= $0.from && t < $0.to && !$0.boxed }
    let sourceID = (speaker != nil ? pieceSource(at: t) : source(at: t))?.clip
    let selectedBackground = sourceID.map { doc.clipBackgrounds[$0] != nil } ?? false
    let active = doc.frames.filter {
      t >= $0.from && t < $0.to && !($0.overBroll == false && fullBroll)
        && !($0.role == "removeBackground" && selectedBackground)
    }
    guard !active.isEmpty else { return img }
    // several at once (a collage of phones): the first sets the ground, the rest sit on top of what's there
    var out = picture
    for (i, f) in active.enumerated() {
      out = drawFrame(f, picture: out, footage: img, keepGround: i > 0 || speaker != nil, t: t, frame: e, scale: k)
    }
    return out
  }

  /// One speaker frame over `picture`: the footage in its box (face kept in it), its ground, border, device, shadow.
  func drawFrame(_ f: EditDocument.Frame, picture: CIImage, footage img: CIImage, keepGround: Bool, t: Double, frame e: CGRect, scale k: Double) -> CIImage {
    let H = e.height
    var target = CGRect(x: f.box.x * k, y: H - (f.box.y + f.box.h) * k, width: f.box.w * k, height: f.box.h * k)
    var alpha = f.opacity ?? 1
    for (m, entering) in [(f.enter, true), (f.exit, false)] {
      guard let m, m.kind != "cut" else { continue }
      let d = m.dur ?? 0.35, p = entering ? (t - f.from - (m.delay ?? 0)) / d : (f.to - t) / d
      guard p < 1 else { continue }
      if p < 0 { return picture }                      // not in yet (enter.delay)
      let q = LookMath.ease(p, m.kind == "pop" ? "back" : "out")
      switch m.kind {
      case "scale":                                    // grows out of (or back into) the full frame
        target = CGRect(x: e.minX + (target.minX - e.minX) * q, y: e.minY + (target.minY - e.minY) * q,
                        width: e.width + (target.width - e.width) * q, height: e.height + (target.height - e.height) * q)
      case "slide":
        let v = LookMath.vector(m.dir ?? "up"), dist = (v.dx != 0 ? e.width : H) * (1 - q)
        target = target.offsetBy(dx: (entering ? -v.dx : v.dx) * dist, dy: (entering ? v.dy : -v.dy) * dist)
      case "pop": let s = 0.6 + 0.4 * q; target = target.insetBy(dx: target.width * (1 - s) / 2, dy: target.height * (1 - s) / 2); alpha *= min(1, p * 2.5)
      default: alpha *= q
      }
    }
    // the footage covers the box, the face (the frame's focus, else the camera's) kept in it
    let s = max(target.width / e.width, target.height / e.height) * LookMath.along(f.zoom, (t - f.from) / max(0.001, f.to - f.from), ease: "linear", rest: 1)
    let focus = f.focus.map { CGPoint(x: $0[0], y: $0.count > 1 ? $0[1] : 0.4) } ?? camera(at: t)?.focus ?? CGPoint(x: 0.5, y: 0.4)
    var dx = target.midX - focus.x * e.width * s, dy = target.midY - (1 - focus.y) * e.height * s
    dx = min(target.minX, max(target.maxX - e.width * s, dx)); dy = min(target.minY, max(target.maxY - e.height * s, dy))
    var pic = img.transformed(by: CGAffineTransform(scaleX: s, y: s).concatenating(CGAffineTransform(translationX: dx, y: dy)))
    let radius = (f.radius ?? (f.device == "phone" ? 70 : 0)) * k
    pic = masked(pic, shapeMask(f.shape ?? (radius > 0 ? "rounded" : nil), target, radius: radius, frame: e))
    var out = keepGround && (f.background == nil || f.background == "picture") && f.image == nil ? picture
      : ground(f.background, pattern: f.pattern, patternColor: f.patternColor, footage: img, frame: e, scale: k, t: t)
    if let id = f.image, let photo = frameGrounds[id] { out = covering(photo, frame: e) }   // a photo behind them
    if f.cutout == true, let who = person(img) {         // just the person on the ground, placed like the footage would be
      pic = who.transformed(by: CGAffineTransform(scaleX: s, y: s).concatenating(CGAffineTransform(translationX: dx, y: dy)))
    }
    // the card (picture, border, device, shadow) turns as one
    var card = pic
    if let b = f.border, b.width > 0 {
      let w = b.width * k
      card = pic.composited(over: masked(colorLayer(LookMath.color(b.color) ?? .white, e), shapeMask(f.shape ?? (radius > 0 ? "rounded" : nil), target.insetBy(dx: -w, dy: -w), radius: radius + w, frame: e)))
    }
    if let d = f.device { card = device(d, card: card, rect: target, radius: radius, frame: e, scale: k) }
    if f.shadow == true {
      card = card.composited(over: masked(colorLayer(CIColor(red: 0, green: 0, blue: 0, alpha: 0.4), e), shapeMask(f.shape ?? (radius > 0 ? "rounded" : nil), target, radius: radius, frame: e))
        .transformed(by: CGAffineTransform(translationX: 0, y: -14 * k)).applyingGaussianBlur(sigma: 20 * k))
    }
    if let tilt = f.tilt, tilt != 0 {
      card = card.transformed(by: CGAffineTransform(translationX: -target.midX, y: -target.midY).concatenating(CGAffineTransform(rotationAngle: -tilt * .pi / 180))
        .concatenating(CGAffineTransform(translationX: target.midX, y: target.midY)))
    }
    // a see-through (ghosted) speaker: dimmed as well as thinned (Framing.dimmed)
    if alpha < 1 && keepGround { return Framing.dimmed(card, alpha).composited(over: out).cropped(to: e) }
    out = card.composited(over: out).cropped(to: e)
    return alpha < 1 ? mix(picture, out, alpha) : out
  }

  /// Rounded-rectangle (or circle) mask in Core Image space.
  func roundedMask(_ r: CGRect, radius: Double) -> CIImage {
    CIFilter(name: "CIRoundedRectangleGenerator", parameters: ["inputExtent": CIVector(cgRect: r), "inputRadius": radius, "inputColor": CIColor.white])!.outputImage!
  }

  func masked(_ img: CIImage, _ mask: CIImage) -> CIImage {
    // masks are white inside on black (or clear): read by luminance
    img.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: mask])
  }

  // MARK: transitions

  /// The transition whose window holds t, with its progress (0…1 over the window, centred on the cut for every kind;
  /// the peaking kinds also the envelope, 1 on the cut), and which side of the cut t is on (before it, a blending kind's live shot is the outgoing one and the other is the incoming one).
  func transition(at t: Double, over: Bool = false) -> (i: Int, tr: EditDocument.Transition, p: Double, env: Double, before: Bool)? {
    for (i, tr) in doc.transitions.enumerated() where (tr.over ?? false) == over {
      guard abs(t - tr.at) <= Self.halfWindow(tr) else { continue }   // (far from its cut: the cap only shortens it)
      if Self.blending(tr.kind) {
        // (within the pieces either side; worked out only near its cut)
        guard abs(t - tr.at) <= Self.halfWindow(tr) else { continue }
        let h = blendHalf(tr)
        if t >= tr.at - h && t < tr.at + h { return (i, tr, (t - (tr.at - h)) / (2 * h), 0, t < tr.at) }
      } else if case let d = drawnLength(tr), t >= tr.at - d / 2 && t < tr.at + d / 2 {   // (capped at its cut: half the shorter clip beside it)
        let q = (t - (tr.at - d / 2)) / d
        return (i, tr, q, 1 - abs(2 * q - 1), t < tr.at)
      }
    }
    return nil
  }

  public static func blending(_ kind: String) -> Bool {
    ["fade", "slide", "push", "wipe"].contains(kind) || CoreExtensions.transitions.blendingKinds.contains(kind)
  }

  /// The footage at t through the edit's transitions, for the timeline editor's preview: `frame` the render's size at
  /// scale `frame.width / format width`, `prev` the other shot of a blending transition (`transitionSide`): the
  /// incoming one before the cut, the outgoing one after it.
  public func transitionPreview(_ cur: CIImage, at t: Double, prev other: CIImage?, frame: CGRect) -> CIImage {
    transitioned(cur, t: t, prev: other, frame: frame, scale: frame.width / Double(max(1, doc.format.width)))
  }
  /// For the preview: whether t is in a blending transition, and on which side of its cut (`before`: the shot showing
  /// is the outgoing one, so the other is the incoming one).
  public func transitionSide(_ t: Double) -> (before: Bool, at: Double)? {
    guard let tr = transition(at: t), Self.blending(tr.tr.kind) else { return nil }
    return (tr.before, tr.tr.at)
  }
  /// Whether t is in one of the edit's transitions.
  public func inTransition(_ t: Double) -> Bool { transition(at: t) != nil }

  /// The footage at t through a transition. `cur`: the shot showing at t; `prev`: for a blending kind, the other shot at
  /// t (the incoming one before the cut, the outgoing one after it). Each blending kind draws from `prev` (the outgoing)
  /// to `cur` (the incoming), so before the cut the two are swapped first.
  /// `given`: the transition, its progress, envelope and side, when it isn't the edit's at a cut (one at a join of two
  /// overlays: OverlayTransitions.swift).
  func transitioned(_ cur: CIImage, t: Double, prev: CIImage?, frame: CGRect, scale k: Double, over: Bool = false,
                    given: (tr: EditDocument.Transition, p: Double, env: Double, before: Bool)? = nil) -> CIImage {
    guard let (_, tr, p, env, before) = given.map({ (0, $0.tr, $0.p, $0.env, $0.before) }) ?? transition(at: t, over: over) else { return cur }
    var cur = cur, prev = prev
    if Self.blending(tr.kind), before {
      guard let incoming = prev else { return cur }    // (no incoming picture: the outgoing shot, as a cut would show)
      (prev, cur) = (cur, incoming)
    }
    let W = frame.width, H = frame.height
    let v = LookMath.vector(tr.dir)
    if let custom = CoreExtensions.transitions.render(CoreExtensions.TransitionRenderContext(
      renderer: self, prev: prev, cur: cur, transition: tr, time: t, progress: p, envelope: env, before: before, frame: frame, scale: k
    )) {
      return custom
    }
    switch tr.kind {
    case "fade":
      guard let prev else { return cur }
      return evenMix(prev, cur, p)
    case "slide", "push":
      guard let prev else { return cur }
      let e = LookMath.ease(p, "out")
      let inc = cur.transformed(by: CGAffineTransform(translationX: -v.dx * W * (1 - e), y: v.dy * H * (1 - e)))
      let out = tr.kind == "slide" ? prev : prev.transformed(by: CGAffineTransform(translationX: v.dx * W * e, y: -v.dy * H * e))
      return inc.composited(over: out).composited(over: colorLayer(.black, frame)).cropped(to: frame)
    case "wipe":
      guard let prev else { return cur }
      let e = LookMath.ease(p, "inOut")
      let rect: CGRect
      switch tr.dir {
      case "right": rect = CGRect(x: 0, y: 0, width: W * e, height: H)
      case "up": rect = CGRect(x: 0, y: 0, width: W, height: H * e)
      case "down": rect = CGRect(x: 0, y: H * (1 - e), width: W, height: H * e)
      default: rect = CGRect(x: W * (1 - e), y: 0, width: W * e, height: H)
      }
      return cur.cropped(to: rect).composited(over: prev).cropped(to: frame)
    case "flash", "dip":
      let c = LookMath.color(tr.color) ?? (tr.kind == "flash" ? CIColor.white : CIColor.black)
      let a = tr.kind == "flash" ? pow(env, 0.6) : LookMath.ease(env, "inOut")
      return colorLayer(CIColor(red: c.red, green: c.green, blue: c.blue, alpha: a * (tr.kind == "flash" ? 0.95 : 1)), frame).composited(over: cur)
    default:
      return cur
    }
  }

  // MARK: effects

  /// The timed effects at t: `under` ones on the footage below boxed B-roll, the rest on the whole picture.
  func effects(_ input: CIImage, t: Double, scale k: Double, under: Bool = false) -> CIImage {
    var img = input
    for fx in doc.effects where t >= fx.from && t < fx.to && (fx.under ?? false) == under { img = timedEffect(fx, on: img, t: t, scale: k) }
    return img
  }

  /// One timed effect on the picture at t (inside its span). The effects lane draws these kinds the same way when a
  /// block is one of them (VideoEffects.swift).
  func timedEffect(_ fx: EditDocument.Effect, on input: CIImage, t: Double, scale k: Double) -> CIImage {
    var img = input
    let e = input.extent
    do {
      let d = max(0.001, fx.to - fx.from), p = (t - fx.from) / d
      let a = fx.amount ?? 1
      let bell = sin(.pi * min(1, max(0, p)))                     // rises and falls over the effect
      switch fx.kind {
      case "flash":
        let c = LookMath.color(fx.color) ?? .white
        // decay: from full, fading out; hold: a colour wash held for the whole span (0.25 s fades); else in fast, out slowly
        let env = fx.style == "decay" ? 1 - p : fx.style == "hold" ? max(0, min(1, (t - fx.from) / 0.25, (fx.to - t) / 0.25))
          : p < 0.15 ? p / 0.15 : 1 - (p - 0.15) / 0.85
        img = colorLayer(CIColor(red: c.red, green: c.green, blue: c.blue, alpha: a * env), e).composited(over: img)
      case "leak": img = upToWhite(img) { leak($0, amount: a * bell, progress: p, color: LookMath.color(fx.color)) }
      case "shake":
        let f = t * 30, px = (fx.amount ?? 12) * k
        let dx = LookMath.noise(f) * px, dy = LookMath.noise(f + 31) * px
        let s = 1 + 2.2 * px / e.width
        img = img.clampedToExtent().transformed(by: CGAffineTransform(translationX: -e.midX, y: -e.midY)
          .concatenating(CGAffineTransform(scaleX: s, y: s)).concatenating(CGAffineTransform(translationX: e.midX + dx, y: e.midY + dy))).cropped(to: e)
      case "blur": img = img.clampedToExtent().applyingGaussianBlur(sigma: (fx.amount ?? 16) * k * bell).cropped(to: e)
      case "glow": img = glow(img, amount: a, scale: k)
      case "rgb": img = rgbSplit(img, px: a * 14 * k * max(0.3, bell))
      case "zoomBlur":
        img = img.clampedToExtent().applyingFilter("CIZoomBlur", parameters: [kCIInputCenterKey: CIVector(x: e.midX, y: e.midY), kCIInputAmountKey: a * 24 * k * bell]).cropped(to: e)
      case "strobe":
        if Int(t * 12) % 2 == 0 { img = img.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: a * 0.9]) }
      case "bw": img = mix(img, img.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0, kCIInputContrastKey: 1.1]), a)
      case "tint":
        if let c = LookMath.color(fx.color ?? "#ff2a2a") {
          img = upToWhite(img) { under in mix(under, CIImage(color: c).cropped(to: e).applyingFilter("CIMultiplyBlendMode", parameters: [kCIInputBackgroundImageKey: under]), a) }
        }
      case "grain": img = upToWhite(img) { grain($0, amount: a, t: t, scale: k) }
      case "vhs":
        let lines = CIFilter(name: "CIStripesGenerator", parameters: ["inputColor0": CIColor(red: 0, green: 0, blue: 0, alpha: 0.18 * a),
          "inputColor1": CIColor(red: 0, green: 0, blue: 0, alpha: 0), "inputWidth": 2 * k, "inputSharpness": 1])!.outputImage!
          .transformed(by: CGAffineTransform(rotationAngle: .pi / 2)).cropped(to: e)
        let wob = sin(t * 9) * 3 * k * a
        img = lines.composited(over: rgbSplit(img, px: 3 * k * a).transformed(by: CGAffineTransform(translationX: wob, y: 0)).clampedToExtent().cropped(to: e))
      case "letterbox", "bars":
        let h = e.height * (fx.amount ?? 0.1)
        let black = CIColor.black
        img = colorLayer(black, CGRect(x: e.minX, y: e.maxY - h, width: e.width, height: h))
          .composited(over: colorLayer(black, CGRect(x: e.minX, y: e.minY, width: e.width, height: h)).composited(over: img)).cropped(to: e)
      case "frame": img = framed(img, style: fx.style ?? "rounded", amount: fx.amount, color: fx.color, scale: k)
      case "prism": img = movedOnly(img) { prism($0, amount: a * max(0.35, bell), t: t, scale: k) }
      case "ribbed": img = ribbed(img, amount: a, t: t, frame: e, scale: k, count: fx.count)
      case "halftone": img = upToWhite(img) { halftone($0, amount: a, scale: k) }
      case "kaleido": img = movedOnly(img) { kaleido($0, amount: a * bell, t: t, scale: k) }
      case "iridescent":
        let sheen = fancyGround("iridescent", footage: nil, frame: e, t: t, scale: k)!
        img = upToWhite(img) { under in mix(under, sheen.applyingFilter("CISoftLightBlendMode", parameters: [kCIInputBackgroundImageKey: under]), a) }
      case "glass":
        let b = fx.box ?? EditDocument.Rect(x: 60, y: 1180, w: Double(doc.format.width) - 120, h: 420)
        let H = e.height, rect = CGRect(x: b.x * k, y: H - (b.y + b.h) * k, width: b.w * k, height: b.h * k)
        img = glassPanel(img, box: rect, radius: (fx.radius ?? 36) * k, tint: LookMath.color(fx.color), frame: e, scale: k)
      default: break
      }
    }
    return img
  }

  /// The picture inset in a border: paper (off-white, soft shadow), polaroid (thick white, deeper at the bottom),
  /// film (black with a thin rule), rounded (rounded corners on a dark ground), tape (white border, tilted a touch).
  func framed(_ img: CIImage, style: String, amount: Double?, color: String?, scale k: Double) -> CIImage {
    let e = img.extent, W = e.width, H = e.height
    let inset = (amount ?? (style == "polaroid" ? 0.07 : style == "rounded" ? 0.04 : 0.05)) * W
    let bottomExtra = style == "polaroid" ? inset * 2.2 : 0
    let bgColor = LookMath.color(color) ?? (style == "film" || style == "rounded" ? CIColor(red: 0.06, green: 0.06, blue: 0.06)
                                             : style == "paper" ? CIColor(red: 0.95, green: 0.93, blue: 0.88) : .white)
    let box = CGRect(x: e.minX + inset, y: e.minY + inset + bottomExtra, width: W - 2 * inset, height: H - 2 * inset - bottomExtra)
    let s = min(box.width / W, box.height / H)
    var pic = img.transformed(by: CGAffineTransform(translationX: -e.midX, y: -e.midY).concatenating(CGAffineTransform(scaleX: s, y: s))
      .concatenating(CGAffineTransform(translationX: box.midX, y: box.midY)))
    let pr = pic.extent
    if style == "rounded" { pic = masked(pic, roundedMask(pr, radius: 36 * k)) }
    var ground = colorLayer(bgColor, e)
    if style == "paper" { ground = grain(ground, amount: 0.25, t: 0, scale: k) }
    let shadow = colorLayer(CIColor(red: 0, green: 0, blue: 0, alpha: 0.35), pr.offsetBy(dx: 0, dy: -8 * k)).applyingGaussianBlur(sigma: 14 * k)
    var out = pic.composited(over: shadow.composited(over: ground))
    if style == "tape" {
      out = out.transformed(by: CGAffineTransform(translationX: -e.midX, y: -e.midY).concatenating(CGAffineTransform(rotationAngle: 0.02))
        .concatenating(CGAffineTransform(translationX: e.midX, y: e.midY))).composited(over: ground)
    }
    return out.cropped(to: e)
  }

  // MARK: boxed B-roll

  /// A boxed B-roll's picture placed on the frame (Core Image space), with its zoom, grade, corners, border, shadow,
  /// tilt and entrance/exit at t. `pic` is the source already scaled to fill the box.
  func boxedLayer(_ pic: CIImage, _ b: EditDocument.BRoll, box r: EditDocument.Rect, t: Double, frame: CGRect, scale k: Double) -> CIImage {
    let card = boxedCard(pic, b, box: r, t: t, frame: frame, scale: k)
    return fade(card.picture, card.strength)
  }

  /// The same before its fade, and how strong it is at t (0…1): under 1 only while it fades, pops, zooms, spins or
  /// swirls in or out, or waits its turn. `compose` needs the strength: a see-through card is laid once.
  func boxedCard(_ pic: CIImage, _ b: EditDocument.BRoll, box r: EditDocument.Rect, t: Double, frame: CGRect, scale k: Double) -> (picture: CIImage, strength: Double) {
    let H = frame.height
    let rect = CGRect(x: r.x * k, y: H - (r.y + r.h) * k, width: r.w * k, height: r.h * k)
    // fill the box (the decoder hands it at the box size; a still may not be)
    let fill = max(rect.width / pic.extent.width, rect.height / pic.extent.height)
    var img = pic.transformed(by: CGAffineTransform(translationX: -pic.extent.midX, y: -pic.extent.midY)
      .concatenating(CGAffineTransform(scaleX: fill, y: fill)).concatenating(CGAffineTransform(translationX: rect.midX, y: rect.midY)))
    if let z = b.zoom, !z.isEmpty {
      let s = LookMath.along(z, (t - b.from) / max(0.001, b.to - b.from), ease: "linear", rest: 1)
      img = img.transformed(by: CGAffineTransform(translationX: -rect.midX, y: -rect.midY).concatenating(CGAffineTransform(scaleX: s, y: s))
        .concatenating(CGAffineTransform(translationX: rect.midX, y: rect.midY)))
    }
    img = img.cropped(to: rect)
    let g = (doc.grade ?? EditDocument.Grade()).merged(b.grade)
    if g != EditDocument.Grade() { img = graded(img, g, scale: k) }
    if b.sticker == true { img = sticker(img, scale: k) }   // the subject lifted out, white edge (no box)
    let shape = b.sticker == true ? "rect" : b.layout == "circle" ? "circle" : b.shape ?? ((b.radius ?? 0) > 0 ? "rounded" : "rect")
    let radius = (b.radius ?? 0) * k
    if shape != "rect" { img = masked(img, shapeMask(shape, rect, radius: radius, frame: frame)) }
    if let bd = b.border, bd.width > 0 {
      let w = bd.width * k, c = LookMath.color(bd.color) ?? .white
      img = img.composited(over: masked(colorLayer(c, frame), shapeMask(shape, rect.insetBy(dx: -w, dy: -w), radius: radius + w, frame: frame)))
    }
    for bk in (b.backing ?? []).reversed() {             // cards behind: the last one listed sits nearest the card
      let o = bk.offset ?? [18, 18]
      var card = masked(colorLayer(LookMath.color(bk.color) ?? .white, frame), shapeMask(shape, rect, radius: radius, frame: frame))
        .transformed(by: CGAffineTransform(translationX: o[0] * k, y: -(o.count > 1 ? o[1] : o[0]) * k))
      if let tl = bk.tilt { card = card.transformed(by: CGAffineTransform(translationX: -rect.midX, y: -rect.midY).concatenating(CGAffineTransform(rotationAngle: -tl * .pi / 180)).concatenating(CGAffineTransform(translationX: rect.midX, y: rect.midY))) }
      img = img.composited(over: card)
    }
    if b.shadow == true {
      let sh = masked(colorLayer(CIColor(red: 0, green: 0, blue: 0, alpha: 0.45), frame), shapeMask(shape, rect, radius: radius, frame: frame))
        .transformed(by: CGAffineTransform(translationX: 0, y: -14 * k)).applyingGaussianBlur(sigma: 22 * k)
      img = img.composited(over: sh)
    }
    var tr = CGAffineTransform.identity, alpha = 1.0
    func about(_ s: Double, _ rot: Double = 0) -> CGAffineTransform {
      CGAffineTransform(translationX: -rect.midX, y: -rect.midY).concatenating(CGAffineTransform(rotationAngle: rot))
        .concatenating(CGAffineTransform(scaleX: s, y: s)).concatenating(CGAffineTransform(translationX: rect.midX, y: rect.midY))
    }
    if let tilt = b.tilt, tilt != 0 { tr = about(1, -tilt * .pi / 180) }
    for (m, entering) in [(b.enter, true), (b.exit, false)] {
      guard let m, m.kind != "cut" else { continue }
      let d = m.dur ?? 0.3
      let p = entering ? (t - b.from - (m.delay ?? 0)) / d : (b.to - t) / d
      guard p < 1 else { continue }
      if p < 0 { alpha = 0; continue }                 // waiting for its turn (stacked cards)
      let e = LookMath.ease(p, m.kind == "pop" || m.kind == "drop" ? "back" : "out")
      let v = LookMath.vector(m.dir ?? (entering ? "up" : "down"))
      switch m.kind {
      case "swirl":                                    // unwinds out of a twist
        img = swirl(img.clampedToExtent().cropped(to: rect.insetBy(dx: -rect.width * 0.3, dy: -rect.height * 0.3)), amount: 1 - e, clockwise: m.dir != "left",
                    frame: rect, scale: k).cropped(to: rect)
        alpha = min(1, p * 2.5)
      case "spin":                                     // spins in from small, a turn and a half
        let sgn = m.dir == "right" ? -1.0 : 1.0
        tr = tr.concatenating(CGAffineTransform(translationX: -rect.midX, y: -rect.midY).concatenating(CGAffineTransform(rotationAngle: sgn * (1 - e) * 3 * .pi))
          .concatenating(CGAffineTransform(scaleX: 0.2 + 0.8 * e, y: 0.2 + 0.8 * e)).concatenating(CGAffineTransform(translationX: rect.midX, y: rect.midY)))
        alpha = min(1, p * 3)
      case "flip":                                     // turns in about its vertical axis
        img = turned(img, rect: rect.insetBy(dx: -40 * k, dy: -40 * k), angle: (1 - e) * (m.dir == "right" ? -1 : 1) * .pi / 2)
      case "carousel":                                 // swings in from the side, turned, like a card on a wheel
        let side = m.dir == "right" ? -1.0 : 1.0
        img = turned(img, rect: rect.insetBy(dx: -40 * k, dy: -40 * k), angle: (1 - e) * side * 0.9)
        tr = tr.concatenating(CGAffineTransform(translationX: side * (1 - e) * frame.width * 0.7, y: 0))
      case "slide":
        // in: from off the frame on the side opposite its direction; out: on toward its direction
        let dist = (v.dx != 0 ? frame.width : H) * (1 - e)
        let sx = entering ? -v.dx * dist : v.dx * dist, sy = entering ? v.dy * dist : -v.dy * dist
        tr = tr.concatenating(CGAffineTransform(translationX: sx, y: sy))
      case "pop": tr = tr.concatenating(about(0.55 + 0.45 * e)); alpha = min(1, p * 2.5)
      case "zoom": tr = tr.concatenating(about(1.25 - 0.25 * e)); alpha = e
      case "drop": tr = tr.concatenating(CGAffineTransform(translationX: 0, y: (1 - e) * 0.25 * H))
      case "wipe": img = img.cropped(to: CGRect(x: rect.minX, y: rect.minY, width: rect.width * e, height: rect.height).insetBy(dx: -200 * k, dy: -200 * k).offsetBy(dx: 200 * k, dy: 0))
      default: alpha = e                                   // fade
      }
    }
    return (img.transformed(by: tr), alpha)
  }
}
