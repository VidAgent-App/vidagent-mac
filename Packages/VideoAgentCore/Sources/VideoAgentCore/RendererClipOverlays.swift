// The overlay lane in the render (EditDocument.ClipOverlay, the timeline's Overlay): each video or photo laid over the
// main track is drawn over the footage and its effects, under the texts and stickers, a later one in front (the edit's
// list is back to front: the editor's lane shows the one in front on the lower row, and Layers changes it), in a box
// placed as a sticker's is. A video's frames come from a reader of its own (Renderer.renderFrames) or one frame at a time
// (Renderer.frame), read whole at about the size it's shown; a photo is loaded once. Its sound is VoiceBuilder's. Its
// row's tools are drawn on its own picture before it's placed (ClipOverlayPictures: its Video quality, its Crop, its
// Adjust and filter, its Mask, which the editor's preview draws with the same code), its In or Out moves it about its own
// middle, and its Speed picks the frame of its footage. Its keyframes place, size, turn and fade it at each frame. Its
// Remove BG cuts its whole frame out first, as a piece's (overlayCutOut), what it takes away see-through.
import AVFoundation
import CoreImage

/// An overlay's own picture as it's laid: its Video quality on its whole picture, the part its Crop shows, graded (Adjust
/// and Filters), inside its Mask. The saved video and the editor's preview both draw it here, so they draw the same.
public enum ClipOverlayPictures {

  public static func frameAround(_ box: CGRect, place: Keyframes.OverlayPlace, aspect: Double) -> CGRect? {
    guard box.width > 0, box.height > 0, place.size > 0.001, aspect.isFinite, aspect > 0 else { return nil }
    let w = box.width / place.size, h = w * aspect
    return CGRect(x: box.midX - place.x * w, y: box.midY + place.y * h - h, width: w, height: h)
  }

  /// What a video overlay shows of its picture: its crop (the clip's own upright pixels, y down; nil: all of it) and
  /// Crop's Rotate inside it. The editor's preview hands it to each frame its player draws (`playerFrame`).
  public struct Part: Equatable, Sendable {
    public var crop: CGRect?
    public var tilt: Double
    public var reframe: EditDocument.AutoReframe?
    public init(crop: CGRect? = nil, tilt: Double = 0, reframe: EditDocument.AutoReframe? = nil) { self.crop = crop; self.tilt = tilt; self.reframe = reframe }
    /// The crop at footage second `s` of a picture `whole` big: its Auto reframe's box there, else its crop.
    public func crop(at s: Double, whole: CGSize) -> CGRect? {
      guard let c = crop, let r = reframe, tilt == 0 else { return crop }
      return AutoReframe.moving(r, box: c, at: s, frame: whole)
    }
  }

  /// Where `crop` cuts a picture `size` big (Core Image's y up, the picture at the origin; `whole`: the clip's size in the
  /// crop's own pixels), and whether the picture, turned by `tilt` about the box's middle, covers all of it. Nil when
  /// there's nothing to cut: no crop and no turn, a box with no size, or a straight box that isn't on the picture at all.
  static func box(in size: CGSize, crop: CGRect?, whole: CGSize, tilt: Double) -> (box: CGRect, covered: Bool)? {
    guard whole.width > 0, whole.height > 0, size.width > 0, size.height > 0, crop != nil || tilt != 0 else { return nil }
    let kx = size.width / whole.width, ky = size.height / whole.height
    let c = crop ?? CGRect(origin: .zero, size: whole)
    let box = CGRect(x: c.minX * kx, y: (whole.height - c.maxY) * ky, width: c.width * kx, height: c.height * ky)
    let picture = CGRect(origin: .zero, size: size)
    guard box.width >= 1, box.height >= 1, tilt != 0 || box.intersection(picture).width >= 1 && box.intersection(picture).height >= 1 else { return nil }
    // (covered: each corner of the box, turned back the way the picture is turned, lies on the picture; half a pixel's slack)
    let back = CGAffineTransform(translationX: -box.midX, y: -box.midY).concatenating(CGAffineTransform(rotationAngle: tilt * .pi / 180))
      .concatenating(CGAffineTransform(translationX: box.midX, y: box.midY))
    let on = picture.insetBy(dx: -0.5, dy: -0.5)
    let covered = [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY), CGPoint(x: box.minX, y: box.maxY), CGPoint(x: box.maxX, y: box.maxY)]
      .allSatisfy { on.contains(tilt == 0 ? $0 : $0.applying(back)) }
    return (box, covered)
  }

  /// The part of `picture` (upright, Core Image's y up, at any size) that `crop` shows, at the origin. `crop` is in the
  /// clip's own upright pixels, y down, and `whole` is the clip's size in them; nil: all of it.
  /// `tilt`: Crop's Rotate, degrees clockwise the picture turns about the box's middle before it's cut (the box stays
  /// upright; outside the turned picture is see-through, which the crop screen keeps the box clear of).
  /// The box is drawn as it's saved, turned or not: where it reaches past the picture it's see-through, as a piece's
  /// crop past its picture shows the ground there (the crop screen keeps a straight box on the picture; a clip lifted
  /// off the main track with such a crop, or an edit written elsewhere, a turned box with its turn taken off, may not),
  /// and the picture in it keeps its place and its size. The result is the box's size, at the origin (to the pixel:
  /// what's laid over nothing is rounded out to whole pixels).
  public static func cropped(_ picture: CIImage, crop: CGRect?, whole: CGSize, tilt: Double = 0) -> CIImage { cut(picture, crop: crop, whole: whole, tilt: tilt).pic }

  /// `cropped`, and with it where the picture is in the box when it doesn't cover all of it (`cover`: white there, clear
  /// past it, the box's size at the origin; nil when it covers the box): what's drawn on the box afterwards is kept to it.
  static func cut(_ picture: CIImage, crop: CGRect?, whole: CGSize, tilt: Double = 0) -> (pic: CIImage, cover: CIImage?) {
    let e = picture.extent
    var pic = e.origin == .zero ? picture : picture.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
    guard let (box, covered) = Self.box(in: e.size, crop: crop, whole: whole, tilt: tilt) else { return (pic, nil) }
    // (clockwise on screen: Core Image's y is up)
    let turn = tilt == 0 ? CGAffineTransform.identity : CGAffineTransform(translationX: -box.midX, y: -box.midY)
      .concatenating(CGAffineTransform(rotationAngle: -tilt * .pi / 180))
      .concatenating(CGAffineTransform(translationX: box.midX, y: box.midY))
    let home = CGAffineTransform(translationX: -box.minX, y: -box.minY)
    if tilt != 0 { pic = pic.transformed(by: turn) }
    pic = pic.cropped(to: box)
    guard !covered else { return (pic.transformed(by: home), nil) }
    // the whole box, whatever of it the picture covers (what's drawn on it, and how big it's laid, go by the box): laid
    // over nothing, and cut to the box again (laying it rounds the edges out to whole pixels)
    let clear = CIImage(color: .clear).cropped(to: box)
    let cover = CIImage(color: .white).cropped(to: CGRect(origin: .zero, size: e.size)).transformed(by: turn).cropped(to: box).composited(over: clear).cropped(to: box)
    return (pic.composited(over: clear).cropped(to: box).transformed(by: home), cover.transformed(by: home))
  }

  /// `picture` as the overlay lays it: its Video quality (`quality`, at second `source` of its footage) on the whole
  /// picture, then cropped, graded by `grade` (the caller's own grader: the render's, or Grade.applied in the preview),
  /// then inside its mask. At the origin, the size of the part shown. `beat`: its velocity effect's look on the beat,
  /// put on the part shown after its grade and before its mask, as a piece's goes on its framed picture. Where its box
  /// reaches past its picture, its look is kept to the picture: grain, a colour wash or a look on the beat would
  /// otherwise fill the see-through part.
  public static func drawn(_ picture: CIImage, crop: CGRect?, whole: CGSize, grade: EditDocument.Grade?, mask: EditDocument.ShapeMask?, at t: Double,
                           quality: EditDocument.Quality? = nil, source: Double = 0, tilt: Double = 0, beat: ((CIImage) -> CIImage)? = nil, zoom: Double = 1,
                           grader: (CIImage, EditDocument.Grade, Double) -> CIImage = { $1.applied(to: $0, t: $2) }) -> CIImage {
    var (cropped, cover) = cut(improved(picture, quality, at: source), crop: crop, whole: whole, tilt: tilt)
    // its zoom inside its box (EditDocument.ClipOverlay.innerZoom): the part shown scaled about its middle and cut to the
    // box again, before its grade and mask, as boxedCard zooms a B-roll card's picture
    if zoom > 1.0001 {
      let b = cropped.extent
      let about = CGAffineTransform(translationX: -b.midX, y: -b.midY).concatenating(CGAffineTransform(scaleX: zoom, y: zoom))
        .concatenating(CGAffineTransform(translationX: b.midX, y: b.midY))
      cropped = cropped.transformed(by: about).cropped(to: b)
      cover = cover?.transformed(by: about).cropped(to: b)
    }
    var pic = cropped
    let box = pic.extent
    if let grade { pic = grader(pic, grade, t).cropped(to: box) }
    if let beat { pic = beat(pic).cropped(to: box) }
    if let cover, grade != nil || beat != nil { pic = pic.applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: cover]).cropped(to: box) }
    return ShapeMasks.applied(pic, mask, shown: box)
  }

  /// A video overlay's whole frame as the editor's preview hands it to the view its player draws in (`base`: upright, at
  /// the origin, at the clip's own size, after its Motion blur, cut-out and Video quality): the part its Crop shows,
  /// drawn as the saved video draws it (`drawn`: turned inside its box by its tilt, its Adjust and filter, its look on
  /// the beat `beat`, then the effects on it alone, `effects`), put back where that part sits in the frame. The view lays
  /// the whole frame so that part fills its box, turned by the tilt about the box's middle, and clips the rest away: so a
  /// turned part is put back turned the other way, and the view's own turn stands it up in its box, its look on the box
  /// as the saved video has it (a vignette, grain, a blur or an effect drawn on the unturned picture sat differently).
  /// `cutOut`: its Remove BG is on (the part alone is laid, over nothing: over its ungraded self a soft edge would show
  /// twice as strong).
  public static func playerFrame(_ base: CIImage, part shown: Part, grade: EditDocument.Grade?, at t: Double,
                                 beat: ((CIImage) -> CIImage)? = nil, effects: ((CIImage) -> CIImage)? = nil, cutOut: Bool = false) -> CIImage {
    let frame = base.extent, whole = frame.size
    // (its Auto reframe's box where the person is at this frame: `t` is its footage's second)
    let crop = shown.crop(at: t, whole: whole)
    var part = drawn(base, crop: crop, whole: whole, grade: grade, mask: nil, at: t, tilt: shown.tilt, beat: beat)
    if let effects { part = effects(part).cropped(to: part.extent) }
    // where the part sits in the frame (Core Image's y up): its box, or all of the frame when nothing was cut
    let box = Self.box(in: whole, crop: crop, whole: whole, tilt: shown.tilt)?.box
    var moved = part.transformed(by: CGAffineTransform(translationX: frame.minX + (box?.minX ?? 0), y: frame.minY + (box?.minY ?? 0)))
    if shown.tilt != 0, let box {
      let mid = CGPoint(x: frame.minX + box.midX, y: frame.minY + box.midY)
      moved = moved.transformed(by: CGAffineTransform(translationX: -mid.x, y: -mid.y)
        .concatenating(CGAffineTransform(rotationAngle: shown.tilt * .pi / 180))
        .concatenating(CGAffineTransform(translationX: mid.x, y: mid.y)))
    }
    let under = cutOut ? CIImage(color: .clear).cropped(to: frame) : base
    return moved.composited(over: under).cropped(to: frame)
  }

  /// An overlay's picture (the part shown, at the origin) with its velocity effect's look as it is at timeline second
  /// `t` (EditDocument.ClipOverlay.velocityMoment; Velocity.applied): its blurs and shake sized by the picture's own
  /// width, as a piece's by the frame's. The picture itself with no effect, or between beats.
  public static func onBeat(_ pic: CIImage, _ o: EditDocument.ClipOverlay, at t: Double) -> CIImage {
    guard let v = o.velocity, v.known, !pic.extent.isEmpty, !pic.extent.isInfinite else { return pic }
    return Velocity.applied(pic, v, at: o.velocityMoment(at: t), scale: pic.extent.width / 1080)
  }

  /// Whether an overlay's picture needs its velocity effect's look drawn (a video's alone).
  public static func hasBeat(_ o: EditDocument.ClipOverlay) -> Bool { o.velocity?.known == true }

  /// `picture` (upright, any size) with an overlay's Video quality at second `source` of its footage: steadied, its
  /// flicker taken out, its noise reduced, sharpened, as a piece's is (Quality.applied), on the whole picture (its Crop
  /// is then a part of the steadied picture). Its own noise only: an overlay's frames aren't read with their neighbours.
  public static func improved(_ picture: CIImage, _ quality: EditDocument.Quality?, at source: Double) -> CIImage {
    guard let q = quality, !q.isEmpty, picture.extent.width >= 1, picture.extent.height >= 1, !picture.extent.isInfinite else { return picture }
    return q.applied(picture, at: source, frame: picture.extent, scale: picture.extent.width / 1080)
  }

  /// Whether an overlay's picture needs drawing at all (anything `drawn` would change).
  public static func changes(crop: CGRect?, grade: EditDocument.Grade?, mask: EditDocument.ShapeMask?, quality: EditDocument.Quality? = nil, tilt: Double = 0) -> Bool {
    crop != nil || grade != nil || mask != nil || quality.map { !$0.isEmpty } == true || tilt != 0
  }

  /// How its In or Out, or its Combo, has it at timeline second `t`: nil when none is moving then (ClipAnimations, a piece's).
  public static func motion(_ o: EditDocument.ClipOverlay, at t: Double) -> ClipAnimations.State? {
    ClipAnimations.state(enter: o.enter, exit: o.exit, combo: o.combo, at: t - o.from, length: o.length)
  }

  /// Its named In preset playing at timeline second `t`: from its start, sharing its length with its Out, none under a
  /// Combo. Which, how far into it and how long it lasts; nil when none plays then.
  public static func presetIn(_ o: EditDocument.ClipOverlay, at t: Double) -> (kind: String, elapsed: Double, dur: Double)? {
    ClipAnimations.presetIn(enter: o.enter, exit: o.exit, combo: o.combo, at: t - o.from, length: o.length)
  }

  /// Where a photo overlay sends its still's pixels (upright, y down, in `whole`'s terms, as its crop and its marks are)
  /// on a frame `frame` big (y down): into its picture as cut (`picture` big, the part `crop` shows: all of it with none),
  /// then by `placement` (placementTransform: the picture's Core Image y up onto the frame's). For its label marks
  /// (LabelMarks.drawn). A Crop's Rotate isn't turned in (the marks sit as the picture would unturned).
  public static func markPlace(crop: CGRect?, whole: CGSize, picture: CGSize, placement: CGAffineTransform, frame: CGSize) -> CGAffineTransform {
    let c = crop ?? CGRect(origin: .zero, size: whole)
    let sx = picture.width / max(1e-6, c.width), sy = picture.height / max(1e-6, c.height)
    // still pixels (y down) into the picture's Core Image y up, at its origin
    let toPicture = CGAffineTransform(a: sx, b: 0, c: 0, d: -sy, tx: -c.minX * sx, ty: picture.height + c.minY * sy)
    let toFrameDown = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: frame.height)
    return toPicture.concatenating(placement).concatenating(toFrameDown)
  }

  /// What's drawn round an overlay's picture for its card look, as Look.swift's boxedCard draws a boxed B-roll's, under
  /// it and without it: its border, a coloured copy of its shape grown `border.width` of the edit's pixels all round,
  /// under that its cards behind (`backing`), and under those its drop shadow, its shape in black at 0.45, 14 px lower,
  /// blurred 22. `pic` is its picture as it's laid, at its size on the frame (Core Image's y up), and `unit` the frame's pixels to one of
  /// the edit's. Its shape is its picture's outline (its Mask, its Remove BG); `plain`: a whole box, whose border keeps
  /// square corners as a B-roll's does. Nil with neither.
  public static func cardSurround(_ pic: CIImage, border: EditDocument.Border?, shadow: Bool, backing: [EditDocument.Backing]? = nil, sticker: Bool = false, unit u: Double, plain: Bool) -> CIImage? {
    let box = pic.extent
    guard box.width >= 1, box.height >= 1, !box.isInfinite, border != nil || shadow || backing?.isEmpty == false || sticker else { return nil }
    // (its silhouette in a colour: the whole box, or its picture's coverage)
    func shape(_ c: CIColor) -> CIImage {
      let fill = CIImage(color: c).cropped(to: box)
      return plain ? fill : fill.applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: pic])
    }
    var out: CIImage? = nil
    if let b = border, b.width > 0, b.width.isFinite {
      let w = b.width * u, c = LookMath.color(b.color) ?? .white
      let grown = box.insetBy(dx: -w, dy: -w)
      // a plain box grown square; any other shape grown round, by a disk w across (a rounded box's corners w rounder,
      // as a B-roll's border is drawn: its shape w larger, its radius w more)
      out = plain ? CIImage(color: c).cropped(to: grown)
        : shape(c).composited(over: CIImage(color: .clear).cropped(to: grown.insetBy(dx: -2, dy: -2)))
          .applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: w]).cropped(to: grown)
    }
    // cards behind it, under its border: the last one listed nearest it, each its shape moved by its offset and then turned
    // about the box's middle (boxedCard's order)
    for bk in (backing ?? []).reversed() {
      let (dx, dy) = bk.shift
      var card = shape(LookMath.color(bk.color) ?? .white).transformed(by: CGAffineTransform(translationX: dx * u, y: -dy * u))
      if let tl = bk.tilt, tl.isFinite, tl != 0 {
        card = card.transformed(by: CGAffineTransform(translationX: -box.midX, y: -box.midY).concatenating(CGAffineTransform(rotationAngle: -tl * .pi / 180))
          .concatenating(CGAffineTransform(translationX: box.midX, y: box.midY)))
      }
      out = out.map { $0.composited(over: card) } ?? card
    }
    if shadow {
      let sh = shape(CIColor(red: 0, green: 0, blue: 0, alpha: 0.45)).transformed(by: CGAffineTransform(translationX: 0, y: -14 * u))
        .applyingGaussianBlur(sigma: 22 * u)
      out = out.map { $0.composited(over: sh) } ?? sh
    }
    // a photo sticker's edge over all that (LookMore.sticker): its outline (always its picture's coverage) grown 10 px
    // round in white, kept to its box (where the subject meets the box's edge there's none past it), and under the
    // edge its shadow, the edge in black at 0.4, 6 px right and 10 px lower, blurred 10, kept within 30 px of the box
    if sticker {
      let reach = box.insetBy(dx: -10 * u - 2, dy: -10 * u - 2)
      func edge(_ c: CIColor) -> CIImage {
        CIImage(color: c).cropped(to: box).applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: pic])
          .composited(over: CIImage(color: .clear).cropped(to: reach)).applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: 10 * u]).cropped(to: box)
      }
      let sh = edge(CIColor(red: 0, green: 0, blue: 0, alpha: 0.4)).transformed(by: CGAffineTransform(translationX: 6 * u, y: -10 * u)).applyingGaussianBlur(sigma: 10 * u)
      let lifted = edge(.white).composited(over: sh).cropped(to: box.insetBy(dx: -30 * u, dy: -30 * u))
      out = out.map { lifted.composited(over: $0) } ?? lifted
    }
    return out
  }

  /// `pic` laid on the frame by `placement` (placementTransform) with its card look under it (`cardSurround`), drawn at
  /// its size on the frame (`size`: its width there, before its In or Out grows it) and moved with it: turned, flipped,
  /// grown and faded as it is, as a B-roll's card carries its border and shadow. The picture itself is laid exactly as
  /// without one. Just the laid picture when it has none.
  public static func cardLaid(_ pic: CIImage, _ o: EditDocument.ClipOverlay, placement: CGAffineTransform, size: Double, unit u: Double, plain: Bool) -> CIImage {
    let laid = pic.transformed(by: placement), e = pic.extent
    guard o.carded, e.width >= 1, size > 0 else { return laid }
    let pre = CGAffineTransform(translationX: -e.minX, y: -e.minY).concatenating(CGAffineTransform(scaleX: size / e.width, y: size / e.width))
    guard let round = cardSurround(pic.transformed(by: pre), border: o.border, shadow: o.shadow == true, backing: o.backing, sticker: o.sticker == true, unit: u, plain: plain) else { return laid }
    return laid.composited(over: round.transformed(by: pre.inverted().concatenating(placement)))
  }

  /// Where an overlay's frosted-glass pane goes (EditDocument.ClipOverlay.glass): its box where it rests at timeline second
  /// `t` (its keyframes' place and size; not turned, nor moved by its In or Out), `pic` its picture as laid (for its
  /// height), 28 px bigger each way, and the pane's corner radius: its own Round corners' and 20 px more, 44 with none
  /// (a B-roll's: Renderer.compose). Core Image's y up, in the frame's pixels; `unit` the frame's pixels to the edit's.
  public static func glassPane(_ o: EditDocument.ClipOverlay, picture pic: CGRect, at t: Double, frame: CGRect, unit u: Double) -> (box: CGRect, radius: Double)? {
    guard pic.width >= 1, pic.height >= 1 else { return nil }
    let place = o.placed(at: t)
    let w = place.size * frame.width, h = w * pic.height / pic.width, pad = 28 * u
    let r = CGRect(x: place.x * frame.width - w / 2 - pad, y: frame.height - place.y * frame.height - h / 2 - pad, width: w + 2 * pad, height: h + 2 * pad)
    // (a rectangle mask's Round corners: a quarter of its short side round at 100, ShapeMasks)
    let own = o.mask.flatMap { m -> Double? in
      guard m.kind == "rectangle", let c = m.corners, c > 0 else { return nil }
      return min(w * (m.w ?? 1), h * (m.h ?? 1)) / 4 * min(100, c) / 100
    }
    return (r, (own ?? 24 * u) + 20 * u)
  }

  /// Core Image y-up placement transform sending `pic` (`picExtent`) onto `frame` at timeline second `t` (with optional `moved` In/Out state).
  public static func placementTransform(_ o: EditDocument.ClipOverlay, picExtent: CGRect, moved: ClipAnimations.State? = nil, at t: Double, frame: CGRect) -> CGAffineTransform {
    let place = o.placed(at: t)
    let scale = place.size * frame.width / max(1e-6, picExtent.width) * (moved?.scale ?? 1)
    var xf = CGAffineTransform(translationX: -picExtent.midX, y: -picExtent.midY)
      .concatenating(CGAffineTransform(scaleX: (o.flipX == true ? -1 : 1) * scale * max(0.001, moved?.flipX ?? 1), y: scale))
    let turn = place.rotate + (moved?.rotate ?? 0)
    if turn != 0 { xf = xf.concatenating(CGAffineTransform(rotationAngle: -turn * .pi / 180)) }   // clockwise on screen
    return xf.concatenating(CGAffineTransform(translationX: (place.x + (moved?.dx ?? 0)) * frame.width, y: frame.height - (place.y + (moved?.dy ?? 0)) * frame.height))
  }
}

extension EditDocument {
  /// The most overlay videos showing at one moment (it's reached at some overlay's start): each is a decoder open while
  /// the video renders. A photo needs none.
  func clipOverlayVideoPeak(media: [String: URL]) -> Int {
    let videos = clipOverlayVideos(media)
    return videos.map { o in videos.filter { $0.from <= o.from + 1e-9 && o.from < $0.to - 1e-9 }.count }.max() ?? 0
  }
  private func clipOverlayVideos(_ media: [String: URL]) -> [ClipOverlay] {
    clipOverlays.filter { o in o.valid && (media[o.clip].map { MediaKind.of($0) != .photo } ?? false) }
  }
  /// The most readers a moment with an overlay video on it keeps open beside the main clip's: the overlay videos
  /// showing, and with them every B-roll showing then and the speaker drawn over it (each may be a reader of its own:
  /// Renderer.renderFrames). 0 with no overlay video.
  func clipOverlayReaderPeak(media: [String: URL]) -> Int {
    let videos = clipOverlayVideos(media)
    // (the most is reached where one of them starts: an overlay video, or a B-roll that begins while one shows)
    return (videos.map(\.from) + broll.map(\.from)).map { t in
      let showing = videos.filter { $0.from <= t + 1e-9 && t < $0.to - 1e-9 }.count
      guard showing > 0 else { return 0 }
      let cutaways = broll.filter { $0.from <= t + 1e-9 && t < $0.to - 1e-9 }.count
      return showing + cutaways + (cutaways > 0 ? 1 : 0)
    }.max() ?? 0
  }
}

extension Renderer {
  /// Where an overlay's frame goes among the frame's layers (B-roll boxes are their index, the speaker -1).
  static func clipOverlayLayer(_ j: Int) -> Int { 100_000 + j }

  /// A frozen still no file has yet (EditDocument.ClipOverlay.stillOfFrame: a freeze moved onto the lane): the clip and
  /// moment whose frame it is, when this render has that clip's footage and no file of the still's own. Nil otherwise.
  func unmadeStill(_ o: EditDocument.ClipOverlay) -> EditDocument.Frozen? {
    guard media[o.clip] == nil, let fz = o.stillOfFrame, let url = media[fz.clip], MediaKind.of(url) != .photo else { return nil }
    return fz
  }

  /// Whether an overlay is a photo: its file is one, or it's a frozen still drawn from its clip's frame.
  func clipOverlayIsPhoto(_ o: EditDocument.ClipOverlay) -> Bool {
    media[o.clip].map { MediaKind.of($0) == .photo } ?? (unmadeStill(o) != nil)
  }

  /// The overlays on screen at t, in the edit's order (the last in front).
  func clipOverlaysShowing(at t: Double) -> [(j: Int, o: EditDocument.ClipOverlay)] {
    let own: [(j: Int, o: EditDocument.ClipOverlay)] = doc.clipOverlays.enumerated().compactMap { j, o in o.valid && o.disabled != true && t >= o.from && t < o.to && (media[o.clip] != nil || unmadeStill(o) != nil) ? (j, o) : nil }
    // (and the other one of a transition at a join of two, drawn with it there: OverlayTransitions.swift)
    let more = overlayTransitionPartners(at: t).filter { q in !own.contains { $0.j == q.j } }
    return more.isEmpty ? own : (own + more).sorted { $0.j < $1.j }
  }

  /// The ones that are videos: each needs a frame read.
  func clipOverlayVideos(at t: Double) -> [(j: Int, o: EditDocument.ClipOverlay)] {
    clipOverlaysShowing(at: t).filter { media[$0.o.clip].map { MediaKind.of($0) != .photo } ?? false }
  }

  /// The size an overlay video is read at: its whole upright frame, the part it shows (its Crop) as wide as it's shown
  /// (never more than it has).
  func clipOverlaySize(_ o: EditDocument.ClipOverlay, scale k: Double) async throws -> CGSize {
    let whole = try await composition(o.clip).renderSize
    guard whole.width > 0, whole.height > 0 else { return whole }
    clipOverlayWholes[o.clip] = whole
    let part = o.cropped.map { min(whole.width, max(1, $0.width)) / whole.width } ?? 1
    // (as wide as it's shown at its biggest: its keyframes may grow it)
    let size = max(o.size, o.keyframes?.compactMap(\.zoom).max() ?? 0)
    let w = min(whole.width, max(2, (size * Double(doc.format.width) * k / part).rounded()))
    return CGSize(width: w, height: max(2, (w * whole.height / whole.width).rounded()))
  }

  /// Where an overlay video's frame at timeline second `t` is read from for Motion blur: its clip, at the second of its
  /// footage showing then, with the clip's turn (as its composition reads it). Nil for a photo.
  /// A reversed one's from its reversed copy at the mirrored time (overlayReading), as a reversed piece's (motionSource):
  /// the copy's movement runs the way it plays, so Forward follows it on screen, and its frames passed are the copy's.
  func overlayMotionSource(_ o: EditDocument.ClipOverlay, at t: Double) -> (url: URL, rotate: Int, time: Double)? {
    let r = overlayReading(o, at: t)
    guard let url = media[r.file], MediaKind.of(url) != .photo else { return nil }
    return (url, doc.clips[o.clip]?.rotate ?? 0, r.time)
  }

  /// Whether an overlay video at timeline second `t` is smeared from the footage frames each frame of it passes: sped up
  /// with Motion blur, played forwards or reversed through its reversed copy (read forwards; without one, a single frame
  /// whose copy couldn't be made, it keeps the one frame's smear).
  func overlayPasses(_ o: EditDocument.ClipOverlay, at t: Double) -> Bool {
    guard MotionBlurs.drawn(o.motionBlur), MotionBlurs.rate(of: o, atSource: o.source(at: t)) > 1 else { return false }
    return !o.reversed || overlayReading(o, at: t).file != o.clip
  }

  /// An overlay video's frame `raw` (upright, at the size it was read) smeared by its Motion blur, with the movement kept
  /// for that frame of its footage (worked out ahead: prepareMotionBlur): `shown`, the second its reader showed (a
  /// render's), else the one a single frame's read shows (the middle of a 30th on). One that needs it and has none is
  /// noted (`motionMissing`): an export then fails rather than draw it sharp, as a piece's.
  func overlayMotionBlurred(_ raw: CIImage, _ o: EditDocument.ClipOverlay, at t: Double, frame: CGRect, shown: Double? = nil, index j: Int? = nil) -> CIImage {
    guard let m = overlayMotionSource(o, at: t) else { return raw }
    // (a hair inside the frame shown)
    let at = shown.map { $0 + 1e-4 } ?? m.time + 0.5 / 30 + Self.tieBreak
    guard let field = MotionFields.field(m.url, rotate: m.rotate, at: at) else { motionMissing = true; motionMissingClip = o.clip; return raw }
    // (how much it shrinks on its way out: the width it's shown at over the width of the part of it shown)
    let whole = clipOverlayWholes[o.clip] ?? raw.extent.size
    let part = o.cropped.map { min(whole.width, max(1, $0.width)) / max(1, whole.width) } ?? 1
    let shown = o.placed(at: t).size * frame.width, read = raw.extent.width * part
    let outputScale = read > 0 ? shown / read : 1
    // sped up, with the footage frames this frame passes read (`overlayPassing`): those, each smeared by its own
    // movement, averaged, as a piece's (MotionBlurs.accumulated)
    let rate = MotionBlurs.rate(of: o, atSource: o.source(at: t))      // (its footage's second: a reversed one's `m.time` is its copy's)
    if let j, let passing = overlayPassing[j], passing.frames.count >= 2, let at0 = clipOverlayShown[j], rate > 1 {
      let frames = passing.frames.map { f in (image: f.image, field: MotionFields.field(m.url, rotate: m.rotate, at: f.time + 1e-4), offset: (f.time - at0) / passing.step) }
      if let made = MotionBlurs.accumulated(frames, o.motionBlur, outputScale: outputScale, passed: passing.passed) { return made }
    }
    return MotionBlurs.applied(raw, o.motionBlur, field: field, outputScale: outputScale, rate: rate)
  }

  /// `img` with the overlays showing at t drawn over it (`only`: that one alone, where Arrange layers put it among the
  /// texts and stickers: LayerOrder). `alone`: each by itself, not as one of a transition at a join.
  func clipOverlaysDrawn(over img: CIImage, t: Double, frame: CGRect, layers: [Int: CIImage], only: Int? = nil, alone: Bool = false) -> CIImage {
    var out = img
    let showing = clipOverlaysShowing(at: t), joined = alone ? [] : overlayTransitions(at: t)
    for (j, o) in showing where only == nil || only == j {
      // the two of a transition at a join drawn together, at the outgoing one's place (OverlayTransitions.swift)
      if let now = joined.first(where: { $0.out == j || $0.into == j }) {
        if j == (showing.contains { $0.j == now.out } ? now.out : now.into) { out = overlayTransitionDrawn(over: out, now, t: t, frame: frame, layers: layers) }
        continue
      }
      guard var raw = layers[Self.clipOverlayLayer(j)] ?? clipOverlayStills[j], raw.extent.width > 0, raw.extent.height > 0 else { continue }
      if MotionBlurs.drawn(o.motionBlur) { raw = overlayMotionBlurred(raw, o, at: t, frame: frame, shown: clipOverlayShown[j], index: j) }
      // Its Chroma key, on its own footage before its Remove BG, as a piece's (Renderer.footage): the colour taken out
      // see-through, the picture under it showing there (its keyframes' sliders at this frame)
      if let chroma = o.chroma(atSource: o.source(at: t)) { raw = ChromaKey.applied(raw, chroma, hdr: hdrPicture) }
      // its Remove BG first, on its whole frame (where its masks and strokes are measured): what it takes away is
      // see-through, the picture under it showing there
      if let look = o.cutout { raw = overlayCutOut(raw, clip: o.clip, look: look, at: o.source(at: t)) }
      // Its own picture: the part its Crop shows, its Adjust and filter, its Mask
      let whole = clipOverlayWholes[o.clip] ?? raw.extent.size
      let crop = layers[Self.clipOverlayLayer(j)] == nil ? o.cropped : o.cropped(at: o.source(at: t), whole: whole)
      var pic = ClipOverlayPictures.drawn(raw, crop: crop, whole: whole, grade: o.grade, mask: o.mask(atSource: o.source(at: t)), at: t,
                                          quality: clipOverlayIsPhoto(o) ? o.quality?.onAStill : o.quality, source: o.source(at: t),
                                          tilt: o.tilt ?? 0,
                                          // its velocity effect's look on the beat, up to white in an HDR save,
                                          // as a piece's
                                          beat: ClipOverlayPictures.hasBeat(o) && layers[Self.clipOverlayLayer(j)] != nil
                                            ? { p in self.upToWhite(p) { ClipOverlayPictures.onBeat($0, o, at: t) } } : nil,
                                          zoom: o.innerZoom(at: t)) { p, g, t in   // (a photo overlay has none, as the editor reads it)
        let k = p.extent.width / 1080
        return self.finished(self.graded(p, g, scale: k), g, t: t, scale: k)
      }
      guard pic.extent.width > 0, pic.extent.height > 0 else { continue }
      if let id = o.id, doc.creatorEffects.contains(where: { $0.overlayID == id && t >= $0.from && t < $0.to }) {
        pic = ((try? creatorEffects(pic, at: t, overlay: id)) ?? pic).cropped(to: pic.extent)   // (kept to its shape where it would fill its box)
      }
      if let pre = ClipOverlayPictures.presetIn(o, at: t) {
        pic = overlayPresetDrawn(pic, kind: pre.kind, elapsed: pre.elapsed, dur: pre.dur, editWidth: Double(doc.format.width))
      }
      // its In or Out, about its own middle (a slide's distance is the frame's), on where its keyframes have it now
      let moved = ClipOverlayPictures.motion(o, at: t), place = o.placed(at: t)
      let picExtent = pic.extent
      // its frosted-glass pane first, on what's under it, where it rests (a B-roll's: Renderer.compose)
      if o.glass == true, let pane = ClipOverlayPictures.glassPane(o, picture: picExtent, at: t, frame: frame, unit: frame.width / Double(max(1, doc.format.width))) {
        let k = frame.width / Double(max(1, doc.format.width))
        out = glassPanel(out, box: pane.box, radius: pane.radius, tint: nil, frame: frame, scale: k)
      }
      // its card look round it, its border and drop shadow, moving with it; its shape a whole
      // box with no Mask, cut-out, Chroma key or In preset leaving parts of it clear
      let unit = frame.width / Double(max(1, doc.format.width))
      let plain = o.mask == nil && o.cutout == nil && o.chroma == nil && ClipOverlayPictures.presetIn(o, at: t) == nil
      // its trail first: echoes of it where it was 0.07 s, 0.14 s … earlier, the same picture, each dimmed as well as
      // thinned to 0.55 to the power of how far back, the furthest first, as a B-roll card's (compose: `trail`); none from
      // before it started
      for i in stride(from: o.trail ?? 0, through: 1, by: -1) where t - Double(i) * 0.07 >= o.from {
        let at = t - Double(i) * 0.07, m = ClipOverlayPictures.motion(o, at: at), p = o.placed(at: at)
        let echo = ClipOverlayPictures.cardLaid(pic, o, placement: ClipOverlayPictures.placementTransform(o, picExtent: picExtent, moved: m, at: at, frame: frame),
                                                size: p.size * frame.width, unit: unit, plain: plain)
        out = Framing.dimmed(fade(echo, min(1, max(0, p.opacity * (m?.opacity ?? 1)))), pow(0.55, Double(i))).composited(over: out)
      }
      var layer = ClipOverlayPictures.cardLaid(pic, o, placement: ClipOverlayPictures.placementTransform(o, picExtent: picExtent, moved: moved, at: t, frame: frame),
                                               size: place.size * frame.width, unit: unit, plain: plain)
      if MotionBlurs.hasDirectional(o.motionBlur) {
        layer = MotionBlurs.directionalSmeared(layer, o.motionBlur, canvas: frame, scale: frame.width / Double(max(1, doc.format.width)), clampEdges: false)
      }
      if MotionBlurs.drawn(o.motionBlur), MotionBlurs.hasKeyframedMove(o.keyframes) {
        layer = MotionBlurs.transformSmeared(layer, o.motionBlur, canvas: frame, fps: Double(doc.format.fps)) { dt in
          ClipOverlayPictures.placementTransform(o, picExtent: picExtent, moved: moved, at: min(o.to, max(o.from, t + dt)), frame: frame)
        }.image
      }
      // its label marks (a photo's: a freeze moved onto the lane, or any photo there), in its still's pixels through its
      // crop, box, turn, keyframes and In or Out at this moment, crisp at the frame's own size, as a photo piece's
      // (LabelMarks); with its Opacity and Blend
      if let marks = doc.clipOverlays[j].highlights, !marks.isEmpty, clipOverlayIsPhoto(o) {
        let toFrame = ClipOverlayPictures.markPlace(crop: o.cropped, whole: whole, picture: picExtent.size,
                                                    placement: ClipOverlayPictures.placementTransform(o, picExtent: picExtent, moved: moved, at: t, frame: frame), frame: frame.size)
        layer = LabelMarks.drawn(marks, over: layer, at: t - o.from, start: 0, end: o.length, place: toFrame, frame: frame.size,
                                 colors: doc.markColors, upToWhite: { upToWhite($0, $1) })
      }
      let strength = min(1, max(0, place.opacity * (moved?.opacity ?? 1)))
      // its Blend: mixed with what's under it where it is (the frame round it as it was); none, or a name this build
      // doesn't know, covers it
      if let blend = o.blend.flatMap(EditDocument.OverlayBlend.init(rawValue:)) {
        // mixed on the pictures' own values, as the editor's preview and a photo editor mix them (in linear light, which
        // the render works in, a mid grey isn't in the middle: Overlay with one would darken the picture)
        // (an HDR save: a blend mode stops at white, so it's given the picture under it up to white and what's
        // brighter is carried through on top; an overlay that is itself HDR blends as its picture up to white)
        out = upToWhite(out) { under in
          Framing.faded(hdrPicture ? HDRCarry.under(layer) : layer, strength).applyingFilter("CILinearToSRGBToneCurve")
            .applyingFilter(blend.filter, parameters: [kCIInputBackgroundImageKey: under.applyingFilter("CILinearToSRGBToneCurve")])
            .applyingFilter("CISRGBToneCurveToLinear").cropped(to: frame)
        }
      } else {
        // see-through with no Blend: laid as the editor shows it (Framing.laid)
        out = Framing.laid(layer, at: strength, over: out)
      }
    }
    return out
  }
}
