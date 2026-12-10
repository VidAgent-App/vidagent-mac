// A piece's Video quality, all done on the device: Enhance quality (Core Image's sharpening and noise reduction), Reduce
// image noise (Core Image's, and in the render across frames: FrameBetween), Super resolution (Apple's super resolution
// model where the footage is shown bigger than filmed, in the saved video: SuperScaler; a sharper upscale elsewhere),
// Stabilize and Remove flickers (the clip looked at once, QualityAnalysis, then each frame moved and turned against the
// shake or brightened against the flicker) and Optical flow (a slowed piece's in-between frames made by following the
// motion, in the render: FrameBetween). Each is a level, 0 off.
import Foundation
import CoreImage

extension EditDocument {
  public struct Quality: Codable, Sendable, Equatable {
    public var enhance: Int?        // Enhance quality: 1 HD, 2 Ultra HD, 3 Portrait HD (faces found: PortraitHD)
    public var denoise: Int?        // Reduce image noise: 1 weak, 2 recommended, 3 strong
    public var stabilize: Int?      // 1 minimal cropping, 2 recommended, 3 most stable
    public var flow: Int?           // Optical flow: the frames a second a slowed piece is blended to (30, 50, 60)
    public var superRes: Int?       // Super resolution: 2 (2K) or 4 (4K)
    public var deflicker: Int?      // Remove flickers: 1 weak, 2 recommended, 3 strong
    public var motion: [Double]?    // what Stabilize found: [start, step, x0, y0, x1, y1…], where the picture had drifted
                                    // to at each source time (a share of the frame, x right, y down)
    public var spin: [Double]?      // and how far it had turned: [start, step, a0, a1…], radians clockwise
    public var light: [Double]?     // what Remove flickers found: [start, step, l0, l1…], each frame's brightness 0…1

    public init() {}

    /// What a save's chunk key needs past these values: the version of Super resolution's scalers, or of Portrait HD's
    /// face model, that draws it, so a chunk saved with an older one is drawn again, not kept (the low-latency scaler
    /// for clips, from 2.5×, is Super resolution's version 2).
    static let modelVersion = 1, superResVersion = 2
    var modelKey: String { (superRes ?? 0) > 0 ? "|models:v\(Self.superResVersion)" : enhance == 3 ? "|models:v\(Self.modelVersion)" : "" }

    /// Nothing on.
    public var isEmpty: Bool { [enhance, denoise, stabilize, flow, superRes, deflicker].allSatisfy { ($0 ?? 0) == 0 } }

    /// What of it a still picture keeps: Enhance quality, Reduce image noise and Super resolution, which work on one
    /// picture; the tools across frames (Stabilize, Optical flow, Remove flickers) and what the clip was looked at for
    /// go, as a photo's Video quality greys them. Nil when nothing's left.
    public var onAStill: Quality? {
      var q = Quality()
      q.enhance = enhance; q.denoise = denoise; q.superRes = superRes
      return q.isEmpty ? nil : q
    }

    /// How far Stabilize may move the picture each way (it zooms in that much to keep the edges covered).
    static func margin(_ level: Int) -> Double { [0, 0.025, 0.05, 0.09][min(3, max(0, level))] }

    /// Reduce image noise in the picture alone (Core Image's): less after the render took noise out across frames.
    /// No sharpening: it brought the noise back (measured on noisy footage).
    static func light(_ img: CIImage, level: Int, acrossFrames: Bool = true) -> CIImage {
      let levels = acrossFrames ? [0, 0.015, 0.03, 0.045] : [0, 0.02, 0.04, 0.06]
      return img.applyingFilter("CINoiseReduction", parameters: ["inputNoiseLevel": levels[min(3, max(0, level))], "inputSharpness": 0]).cropped(to: img.extent)
    }

    /// The picture's shift and turn at source time `t` that cancel the shake: the way from where the camera was to a
    /// steady path through it (Steady). Shift a share of the clip's frame (before Stabilize's zoom), x right, y down;
    /// turn radians clockwise.
    /// `aspect`: the frame's width over height.
    /// `backwards`: the clip plays reversed (Reverse), so the frame showing at `t` is the one ending there, not starting.
    public func steadying(at t: Double, aspect: Double = 9.0 / 16, backwards: Bool = false) -> (x: Double, y: Double, angle: Double) {
      guard let level = stabilize, level > 0, let m = motion, m.count >= 4, m[1] > 0 else { return (0, 0, 0) }
      let s = Steady.of(motion: m, spin: spin, level: level, aspect: aspect)
      let i = min(s.x.count - 1, max(0, Int(((t - (backwards ? 0.75 * m[1] : 0) - m[0]) / m[1]).rounded())))
      return (s.x[i], s.y[i], s.angle[i])
    }

    /// The gain at source time `t` that takes a flicker out: the brightness smoothed over a few frames (more at a
    /// higher level) over the frame's own.
    public func steadyLight(at t: Double, backwards: Bool = false) -> Double {
      guard let level = deflicker, level > 0, let l = light, l.count >= 3, l[1] > 0 else { return 1 }
      let n = l.count - 2, i = min(n - 1, max(0, Int(((t - (backwards ? 0.75 * l[1] : 0) - l[0]) / l[1]).rounded())))
      let half = [0, 1, 3, 7][min(3, level)]
      var s = 0.0, c = 0.0
      for j in max(0, i - half)...min(n - 1, i + half) { s += l[2 + j]; c += 1 }
      guard l[2 + i] > 0.01 else { return 1 }
      return min(1.5, max(0.67, (s / c) / l[2 + i]))
    }

    /// The footage framed on the output (`frame`, Core Image's y-up pixels) at source time `t`, with this quality.
    /// `acrossFrames`: the render already took noise out across frames (FrameBetween), so only a little more here.
    /// `superResolved`: the render made the footage bigger with the super resolution model (SuperScaler), so Super
    /// resolution's sharpening, which stands in for it elsewhere, is left off.
    public func applied(_ input: CIImage, at t: Double, frame: CGRect, scale k: Double, acrossFrames: Bool = false, backwards: Bool = false,
                        superResolved: Bool = false) -> CIImage {
      var img = input
      if let level = stabilize, level > 0 {
        // zoomed in by the margin each side, so a shift and turn within it keep the edges covered (y up in Core
        // Image, so a clockwise turn is a negative angle)
        let (x, y, a) = steadying(at: t, aspect: frame.width / max(1, frame.height), backwards: backwards), z = 1 + 2 * Self.margin(level)
        // (the zoom moves the shake by z too, so the shift is z times the way back)
        let move = CGAffineTransform(translationX: -frame.midX, y: -frame.midY)
          .concatenating(CGAffineTransform(rotationAngle: -a))
          .concatenating(CGAffineTransform(scaleX: z, y: z))
          .concatenating(CGAffineTransform(translationX: frame.midX + z * x * frame.width, y: frame.midY - z * y * frame.height))
        img = img.clampedToExtent().transformed(by: move).cropped(to: frame)
      }
      if deflicker ?? 0 > 0 {
        // brightness was measured gamma-encoded; Core Image works in linear light
        let g = pow(steadyLight(at: t, backwards: backwards), 2.2)
        if abs(g - 1) > 0.005 {
          img = img.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: g, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: g, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: g, w: 0)])
        }
      }
      if let d = denoise, d > 0 { img = Self.light(img, level: d, acrossFrames: acrossFrames) }
      switch enhance ?? 0 {
      case 1:   // HD: crisper detail, a touch of noise taken out first
        img = img.applyingFilter("CINoiseReduction", parameters: ["inputNoiseLevel": 0.008, "inputSharpness": 0.5])
          .applyingFilter("CISharpenLuminance", parameters: [kCIInputSharpnessKey: 0.45, kCIInputRadiusKey: 1.5 * k])
      case 2:   // Ultra HD: that and local contrast
        img = img.applyingFilter("CINoiseReduction", parameters: ["inputNoiseLevel": 0.012, "inputSharpness": 0.6])
          .applyingFilter("CISharpenLuminance", parameters: [kCIInputSharpnessKey: 0.6, kCIInputRadiusKey: 1.5 * k])
          .clampedToExtent().applyingFilter("CIUnsharpMask", parameters: [kCIInputRadiusKey: 12 * k, kCIInputIntensityKey: 0.35]).cropped(to: img.extent)
      case 3:   // Portrait HD: each face's skin smoother, its eyes, brows and lips crisper (Vision's face landmarks)
        img = PortraitHD.applied(img, scale: k)
      default: break
      }
      if let s = superRes, s > 0, !superResolved {
        // an upscaled clip's soft edges sharpened, finer for 4K (where the model didn't make it bigger)
        img = img.applyingFilter("CISharpenLuminance", parameters: [kCIInputSharpnessKey: s >= 4 ? 0.7 : 0.45, kCIInputRadiusKey: (s >= 4 ? 1 : 1.5) * k])
      }
      return img.cropped(to: input.extent)
    }
  }

  // MARK: - Stabilize

  /// Stabilize's moves for a whole clip, frame by frame: a steady path through where the camera was (its drift and
  /// turn), kept within the room the zoom leaves, minus where it was. The path is the drift smoothed over a window
  /// (longer at a higher level) again and again, pulled back inside the room after each pass, so it glides where it
  /// can and bends only where it has to (smoothing once and clamping jumped along the edge on a moving shot). The turn
  /// takes up to half the room (a frame's corner moves by angle × the other side / this side / 2), the shift the
  /// rest. Worked out once per clip and level, then looked up.
  struct Steady {
    let x: [Double], y: [Double], angle: [Double]

    private struct Key: Hashable { let motion: [Double], spin: [Double]?, level: Int, aspect: Double }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var made: [Key: Steady] = [:]

    static func of(motion m: [Double], spin: [Double]?, level: Int, aspect: Double) -> Steady {
      let key = Key(motion: m, spin: spin, level: level, aspect: (aspect * 1000).rounded() / 1000)
      lock.lock(); defer { lock.unlock() }
      if let s = made[key] { return s }
      if made.count > 32 { made.removeAll() }
      let s = Steady(motion: m, spin: spin, level: level, aspect: aspect)
      made[key] = s
      return s
    }

    init(motion m: [Double], spin: [Double]?, level: Int, aspect: Double) {
      // the room each way, in the clip's own shares (the zoom of 1 + 2 × margin makes a move z times as far)
      let lim = Quality.margin(level) / (1 + 2 * Quality.margin(level)), window = [0, 0.25, 0.6, 1.5][min(3, level)]
      let n = (m.count - 2) / 2, half = max(1, Int((window / m[1]).rounded()))
      var angle = [Double](repeating: 0, count: n)
      if let sp = spin, sp.count >= 3, sp[1] > 0 {
        let turned = (0..<n).map { i in sp[2 + min(sp.count - 3, max(0, Int((m[0] + Double(i) * m[1] - sp[0]) / sp[1] + 0.5)))] }
        let most = lim / max(aspect, 1 / aspect)
        let path = Steady.path(turned, half: half) { _ in most }
        angle = path.indices.map { path[$0] - turned[$0] }
      }
      let dx = (0..<n).map { m[2 + $0 * 2] }, dy = (0..<n).map { m[3 + $0 * 2] }
      let px = Steady.path(dx, half: half) { lim - abs(angle[$0]) / aspect / 2 }
      let py = Steady.path(dy, half: half) { lim - abs(angle[$0]) * aspect / 2 }
      x = px.indices.map { px[$0] - dx[$0] }; y = py.indices.map { py[$0] - dy[$0] }
      self.angle = angle
    }

    /// A steady path through `raw` that stays within `room(i)` of it.
    static func path(_ raw: [Double], half: Int, room: (Int) -> Double) -> [Double] {
      let n = raw.count
      guard n > 2 else { return raw }
      let lo = raw.indices.map { raw[$0] - max(0, room($0)) }, hi = raw.indices.map { raw[$0] + max(0, room($0)) }
      var p = raw
      for _ in 0..<60 {
        // a box average over ±half (fewer at the ends), then back inside the room
        var sum = [Double](repeating: 0, count: n + 1)
        for i in 0..<n { sum[i + 1] = sum[i] + p[i] }
        for i in 0..<n {
          let a = max(0, i - half), b = min(n - 1, i + half)
          p[i] = min(hi[i], max(lo[i], (sum[b + 1] - sum[a]) / Double(b - a + 1)))
        }
      }
      return p
    }
  }

  // MARK: - Optical flow

  /// Two neighbouring frames of a slowed piece mixed by how far between them `t` falls, so it moves smoothly instead
  /// of repeating each frame: Optical flow where the frame processor (FrameBetween) isn't supported.
  static func blended(_ a: CIImage, _ b: CIImage, _ w: Double) -> CIImage {
    w <= 0.01 ? a : w >= 0.99 ? b : b.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: b, kCIInputImageKey: a, kCIInputTimeKey: w]).cropped(to: a.extent)
  }
}
