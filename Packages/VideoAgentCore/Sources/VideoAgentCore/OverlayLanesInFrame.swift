// The filter lane's blocks on an overlay clip's own picture, in the editor's preview, laid as the saved video lays them.
// The saved video grades the composed frame once (Renderer.compose, LayerOrder.laneSlot); the preview's overlay clips are
// views of their own over its picture, so each one's picture is graded by itself. Worked out on the overlay's picture
// alone, a picture-in-picture's grain came out as small as the picture is (its size read off the picture's width, not the
// frame's) and placed by its own corner, its blur stopped at its own edge, and its vignette sat where the frame's would
// be with the overlay unturned. Here the picture is graded in the frame's terms: sizes by the frame's width, the grain,
// the vignette and the darkening toward the edges laid in the frame's own pixels and taken onto the picture through where
// the overlay lies (its place, size, turn, flip and In or Out: the transform the saved video lays it with), and a blur
// spreads it into see-through room round it, which the preview lays over the picture beneath as the saved video's blur
// mixes the two at its edge.
import CoreImage

extension ClipOverlayPictures {
  /// Where an overlay's own picture lies in the video's frame: the frame in the picture's own pixels' scale (its corner at
  /// the origin, Core Image's y up), and the way from the picture's pixels to the frame's (a turn, a flip and a move, no
  /// change of size).
  public struct InFrame: Equatable, Sendable {
    public var frame: CGRect
    public var toFrame: CGAffineTransform
    public init(frame: CGRect, toFrame: CGAffineTransform) { self.frame = frame; self.toFrame = toFrame }
    /// From the frame's pixels to the picture's.
    public var toPicture: CGAffineTransform { toFrame.inverted() }
    /// The frame's size as Adjust's sizes go (a blur's pixels, the grain's size: each on a 1080-wide frame).
    public var scale: Double { frame.width / 1080 }
  }

  /// Where overlay `o`'s picture (`box`: the part it shows, at the size it's drawn) lies at timeline second `t` in a frame
  /// `aspect` high (its height over its width): as the saved video lays it (placementTransform, with its keyframes and
  /// its In or Out at `t`). Nil when it has no size there.
  public static func inFrame(_ o: EditDocument.ClipOverlay, picture box: CGRect, at t: Double, aspect: Double) -> InFrame? {
    guard box.width > 0, box.height > 0, !box.isInfinite, aspect > 0, aspect.isFinite else { return nil }
    let unit = CGRect(x: 0, y: 0, width: 1, height: aspect)
    let xf = placementTransform(o, picExtent: box, moved: motion(o, at: t), at: t, frame: unit)
    let s = (abs(xf.a * xf.d - xf.b * xf.c)).squareRoot()
    guard s > 1e-9, s.isFinite else { return nil }
    return InFrame(frame: CGRect(x: 0, y: 0, width: 1 / s, height: aspect / s), toFrame: xf.concatenating(CGAffineTransform(scaleX: 1 / s, y: 1 / s)))
  }

  /// How far (sigma, in the frame's pixels on a 1080-wide frame) the blurs of these grades spread a picture, one after
  /// another: a grade's own and its filter's by its strength.
  static func blurSpread(_ grades: [EditDocument.Grade]) -> Double {
    grades.reduce(0) { sum, g in
      let own = max(0, g.blur ?? 0)
      let filter = (g.filterAmount ?? 1) > 0 ? max(0, g.builtInFilter?.grade.blur ?? 0) : 0
      return sum + own * own + filter * filter
    }.squareRoot()
  }

  /// How far round an overlay's picture its blur reaches, as shares of its width and height (each side), on a picture
  /// lying at `place`: what the preview lays round its box (none without a blur).
  public static func spill(_ grades: [EditDocument.Grade], picture box: CGRect, place: InFrame) -> CGSize {
    let px = (3 * blurSpread(grades) * place.scale).rounded(.up)
    guard px > 0, box.width > 0, box.height > 0 else { return .zero }
    return CGSize(width: px / box.width, height: px / box.height)
  }

  /// Grades `grades` (the filter lane's blocks over an overlay at timeline second `t`, in their order) laid on overlay
  /// picture `pic` as the saved video lays them on the composed frame, the picture lying at `place` (nil: on its own, as
  /// a picture with no frame round it). With a blur the result reaches past the picture by `spill` on each side, the
  /// picture spread into it and see-through beyond, and is otherwise the picture's size; it's never more opaque than the
  /// picture (spread by the blur) is, so a grade's lifted blacks or grain don't fill what its cut-out or mask leaves
  /// see-through. `spill` false: kept to the picture's own box, its blur stopping at its edge as before (a video overlay's
  /// player draws its own box alone).
  public static func lanesGraded(_ pic: CIImage, grades: [EditDocument.Grade], at t: Double, place: InFrame?, spill: Bool = true) -> CIImage {
    let e = pic.extent
    guard !grades.isEmpty, !e.isEmpty, !e.isInfinite else { return pic }
    guard let place else {
      var out = pic
      for g in grades { out = g.applied(to: out, t: t).cropped(to: e) }
      return Renderer.keptToShape(out, of: pic)
    }
    let k = place.scale, toPicture = place.toPicture
    let sigma = spill ? blurSpread(grades) * k : 0
    let room = sigma > 0 ? e.insetBy(dx: -(3 * sigma).rounded(.up), dy: -(3 * sigma).rounded(.up)) : e
    // (with a blur: laid on see-through room, the picture's colour kept to its shape until the blur spreads it there)
    let open = room != e
    let base = open ? pic.composited(over: CIImage.clear.cropped(to: room)) : pic
    var out = base, spread = 0.0
    for g in grades {
      out = EditDocument.Grade.grader.finished(EditDocument.Grade.grader.graded(out, g, scale: k, open: open), g, t: t, scale: k,
                                               frame: place.frame, toPicture: toPicture).cropped(to: room)
      // no more opaque than the picture spread by the blurs so far: its colour as it is, its see-through as they left it
      if open { spread = (spread * spread + pow(blurSpread([g]) * k, 2)).squareRoot() }
      out = keptToSpread(out, of: spread > 0 ? base.applyingGaussianBlur(sigma: spread).cropped(to: room) : base)
    }
    return out
  }

  /// `image` no more opaque than `shape`, its colour (unpremultiplied) kept where it comes down.
  static func keptToSpread(_ image: CIImage, of shape: CIImage) -> CIImage {
    guard let k = spreadKernel, let out = k.apply(extent: image.extent, arguments: [image, shape]) else { return Renderer.keptToShape(image, of: shape) }
    return out
  }
  private static let spreadKernel: CIColorKernel? = {
    let source = """
    #include <CoreImage/CoreImage.h>
    extern "C" { [[stitchable]] float4 vaKeepSpread(coreimage::sample_t o, coreimage::sample_t s) { return o.a > s.a ? float4(o.rgb * (s.a / max(o.a, 0.00001)), s.a) : o; } }
    """
    return try? CIKernel.kernels(withMetalString: source).compactMap { $0 as? CIColorKernel }.first
  }()
}
