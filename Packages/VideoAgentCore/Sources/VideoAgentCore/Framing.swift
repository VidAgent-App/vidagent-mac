// How a piece's crop sits in the video's frame: the crop box (in the clip's upright pixels) with the picture turned
// `tilt` degrees clockwise about the box's centre, the box scaled to fit the frame. A box of the frame's shape fills
// it (within 1 %: crops made for the frame always did, stretched to it exactly); any other shape sits in the middle
// with the background around it. The renderer, the timeline editor's preview and its crop screen all place footage
// through here.
import CoreGraphics
import CoreImage

public enum Framing {
  /// Whether a box of this shape fills the frame (no bars).
  public static func fills(_ crop: CGRect, _ output: CGSize) -> Bool {
    guard crop.width > 0, crop.height > 0, output.width > 0, output.height > 0 else { return true }
    return abs((crop.width / crop.height) / (output.width / output.height) - 1) < 0.01
  }

  /// The part of the frame the picture covers, in output pixels (y down); the rest is bars.
  public static func shown(_ crop: CGRect, _ output: CGSize) -> CGRect {
    if fills(crop, output) { return CGRect(origin: .zero, size: output) }
    let s = min(output.width / crop.width, output.height / crop.height)
    let w = crop.width * s, h = crop.height * s
    return CGRect(x: (output.width - w) / 2, y: (output.height - h) / 2, width: w, height: h)
  }

  /// Upright source pixels → output pixels (both y down): the box's centre to the shown part's centre, the picture
  /// turned by `tilt` (clockwise on screen), scaled so the box covers the shown part.
  public static func transform(_ crop: CGRect, tilt: Double = 0, _ output: CGSize) -> CGAffineTransform {
    let shown = shown(crop, output)
    return CGAffineTransform(translationX: -crop.midX, y: -crop.midY)
      .concatenating(CGAffineTransform(rotationAngle: tilt * .pi / 180))
      .concatenating(CGAffineTransform(scaleX: shown.width / crop.width, y: shown.height / crop.height))
      .concatenating(CGAffineTransform(translationX: shown.midX, y: shown.midY))
  }

  /// The centred crop of the frame's shape: what no crop means.
  public static func centred(_ size: CGSize, aspect: Double) -> CGRect {
    let w = min(size.width, size.height * aspect), h = w / aspect
    return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
  }

  /// Where a piece's Transform sends its picture once it's on the frame (`shown`, y-down pixels of `output`), about the
  /// frame's middle: mirrored, turned by quarters and refitted, rotated, sized, then moved (`k`: the edit's pixels to
  /// `output`'s).
  public static func placement(_ t: EditDocument.PieceTransform?, shown: CGRect, output: CGSize, scale k: Double) -> CGAffineTransform {
    guard let t, !t.isEmpty else { return .identity }
    var m = CGAffineTransform(translationX: -output.width / 2, y: -output.height / 2)
    if t.mirror == true { m = m.concatenating(CGAffineTransform(scaleX: -1, y: 1)) }
    let turns = ((t.turns ?? 0) % 4 + 4) % 4
    if turns != 0 {
      m = m.concatenating(CGAffineTransform(rotationAngle: Double(turns) * .pi / 2))
      if turns % 2 == 1, shown.width > 0, shown.height > 0 {   // on its side: its sides swapped, fitted in the frame
        let fit = min(output.width / shown.height, output.height / shown.width)
        m = m.concatenating(CGAffineTransform(scaleX: fit, y: fit))
      }
    }
    m = m.concatenating(CGAffineTransform(rotationAngle: (t.rotate ?? 0) * .pi / 180))
    let z = t.zoom ?? 1
    m = m.concatenating(CGAffineTransform(scaleX: z, y: z))
    return m.concatenating(CGAffineTransform(translationX: output.width / 2 + (t.x ?? 0) * k, y: output.height / 2 + (t.y ?? 0) * k))
  }

  /// A crop keeps the part kept as big and where it was on the screen: a 9:16 clip sitting whole in a square video,
  /// cropped to its centre square, stays a 607-pixel square in the 1080 frame rather than filling it (a pinch afterwards
  /// fills it). The Transform that does it, for a piece going from `oldCrop` (with `oldTilt` and `old`, its Transform) to `newCrop`,
  /// on a frame of `output` (the edit's pixels): sized so the new crop's pixels come out as big as they were, and moved
  /// so its middle stays where it was. A Transform that turns the picture on its side is left as it is (its refit makes
  /// no single size to keep). Nil when nothing's left to move or size.
  public static func keptTransform(oldCrop: CGRect, oldTilt: Double = 0, old: EditDocument.PieceTransform?, newCrop: CGRect, output: CGSize) -> EditDocument.PieceTransform? {
    guard oldCrop.width > 0, oldCrop.height > 0, newCrop.width > 0, newCrop.height > 0, output.width > 0, output.height > 0 else { return old }
    if let o = old, ((o.turns ?? 0) % 4 + 4) % 4 != 0 { return old }
    let shownOld = shown(oldCrop, output), shownNew = shown(newCrop, output)
    // where the new crop's middle was on the screen, through the old crop, tilt and Transform
    let middle = CGPoint(x: newCrop.midX, y: newCrop.midY)
    let was = middle.applying(transform(oldCrop, tilt: oldTilt, output)).applying(placement(old, shown: shownOld, output: output, scale: 1))
    // its size there: source pixels to the screen's, the old crop's scale and the old Transform's zoom
    let before = shownOld.width / oldCrop.width * (old?.zoom ?? 1), base = shownNew.width / newCrop.width
    var t = old ?? EditDocument.PieceTransform()
    let zoom = (min(TimelineCut.largestZoom, before / base) * 1000).rounded() / 1000   // (no bigger than a Transform goes)
    t.zoom = abs(zoom - 1) < 0.0005 ? nil : zoom
    // (the new crop's middle sits at the frame's middle before its Transform, which zooms about there, then moves it)
    let dx = ((was.x - output.width / 2) * 10).rounded() / 10, dy = ((was.y - output.height / 2) * 10).rounded() / 10
    t.x = abs(dx) < 0.05 ? nil : dx
    t.y = abs(dy) < 0.05 ? nil : dy
    return t.isEmpty ? nil : t
  }

  /// Where a piece's Transform sends its already-framed picture in Core Image's y-up pixels.
  public static func ciPlacement(_ t: EditDocument.PieceTransform?, shown: CGRect, output: CGSize, scale k: Double) -> CGAffineTransform {
    guard let t, !t.isEmpty else { return .identity }
    let flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: output.height)
    return flip.concatenating(placement(t, shown: shown, output: output, scale: k)).concatenating(flip)
  }

  /// A picture already on the frame through its Transform, in Core Image's y-up pixels.
  public static func apply(_ t: EditDocument.PieceTransform?, to img: CIImage, shown: CGRect, output: CGSize, scale k: Double) -> CIImage {
    guard let t, !t.isEmpty else { return img }
    return img.transformed(by: ciPlacement(t, shown: shown, output: output, scale: k))
  }

  /// A picture at `a` of its strength (0…1), what's behind it showing through: over a picture it's `a` of this and
  /// 1 − `a` of that, in light. Only its alpha is scaled. Core Image's colour matrix works on colours taken back out
  /// of their alpha, so scaling the colours as well (as this did until `fadeVersion` 2) dims the picture twice: white
  /// at half strength over mid grey came out darker than a true half.
  public static func faded(_ img: CIImage, _ a: Double) -> CIImage {
    a >= 0.999 ? img : img.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: max(0, a))])
  }

  /// `img` held inside `box`: exactly as it is there (its alpha too), clear outside. A crop alone isn't always kept: once
  /// laid over another picture, Core Image lets some pictures cover all of it, whatever their extent says. One whose
  /// alpha was set to one (`settingAlphaOne(in:)`: Prism Wobble, TV Noise) turns everything under it outside its box
  /// black, and one drawn by our own Metal kernels (Ring Tunnel, Golden Smoke) runs its edges out over it. Mixed in
  /// through a mask of the box, it stays inside.
  public static func heldInside(_ img: CIImage, _ box: CGRect) -> CIImage {
    guard !box.isInfinite, !box.isEmpty else { return img.cropped(to: box) }
    return img.cropped(to: box).applyingFilter("CIBlendWithAlphaMask", parameters: [
      kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: box), kCIInputMaskImageKey: CIImage(color: .white).cropped(to: box)]).cropped(to: box)
  }

  /// A picture at `a` of its strength laid over `ground` the way a screen lays a see-through layer: mixed in the
  /// stored (gamma) values, not in light. It's how the editor shows a text, a sticker or an overlay at an Opacity
  /// (SwiftUI's), so the saved video shows the same: white at half over black is mid grey (128 of 255), where half its
  /// light would be 188. At full strength it's laid as it always was. Only the part of `ground` under the picture is
  /// taken through the curve and back.
  /// `gamma`: mixed in the stored values even at full strength (a picture with see-through parts the editor fades on
  /// screen: a text's letters fading one by one).
  public static func laid(_ img: CIImage, at a: Double, over ground: CIImage, gamma: Bool = false) -> CIImage {
    guard a < 0.999 || gamma else { return img.composited(over: ground) }
    let area = img.extent.intersection(ground.extent).integral
    guard a > 0, !area.isEmpty, !area.isInfinite else { return ground }
    let under = ground.cropped(to: area).applyingFilter("CILinearToSRGBToneCurve")
    return faded(img.cropped(to: area), a).applyingFilter("CILinearToSRGBToneCurve").composited(over: under)
      .applyingFilter("CISRGBToneCurveToLinear").cropped(to: area).composited(over: ground)
  }

  /// A picture dimmed to `a` of its light as well as thinned to `a`: how every fade was drawn before `fadeVersion` 2.
  /// Kept for the built-in looks that were tuned by eye on it: a card's echoes and a see-through speaker frame.
  public static func dimmed(_ img: CIImage, _ a: Double) -> CIImage {
    a >= 0.999 ? img : img.applyingFilter("CIColorMatrix", parameters: [
      "inputRVector": CIVector(x: a, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: a, z: 0, w: 0),
      "inputBVector": CIVector(x: 0, y: 0, z: a, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: a)])
  }

  /// How a fade is drawn: 2 since `faded` stopped dimming the picture as well as thinning it, and a text, a sticker
  /// and an overlay are `laid`. In a saved chunk's key wherever a frame shows something faded (ChunkedRender.fadeKey),
  /// so chunks drawn the old way are drawn again. (3: a see-through speaker frame is `dimmed` again, as it was before
  /// 2. 4: a clip's In or Out fades it as a screen mixes it, `laid`, and Fade rises evenly.)
  public static let fadeVersion = 4

  /// Whether the decoder can bake this framing (a plain crop that fills the frame); otherwise it's drawn in Core
  /// Image, which can turn the picture and leave bars.
  public static func plain(_ crop: CGRect?, tilt: Double, _ output: CGSize) -> Bool {
    tilt == 0 && (crop.map { fills($0, output) } ?? true)
  }
}
