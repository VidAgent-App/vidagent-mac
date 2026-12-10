// Native renderer v0: draws an EditDocument to a video (export, 540p preview) or to single frames (render_preview).
// Video: each source is read through an SDR Rec.709 video composition (tone-maps iPhone HLG, applies rotation),
// composed per frame in Core Image on Metal (crop/scale, B-roll, freezes with push-in over a blurred copy,
// highlights, text), encoded with the hardware H.264 encoder.
import Foundation
import AVFoundation
import CoreImage
import CoreGraphics
import Metal
import Vision
import VideoToolbox

public struct RenderOptions: Sendable {
  public var scale = 1.0               // 0.5 = 540×960 preview
  public var from = 0.0
  public var to: Double? = nil
  public var bitrate = 16_000_000      // at scale 1
  /// The video's bits per second as they are (the export settings' bitrate), in place of `bitrate` scaled by area.
  public var videoBitrate: Int? = nil
  /// Constant bitrate (CBR) encoding when true; variable bitrate (VBR, default) when false.
  public var constantBitrate = false
  /// A side that rounds to an odd number of pixels goes down to even (ExportSettings.presetSize): the export settings'
  /// preset resolutions. Off, every size rounds as it always has (custom sizes, previews, stills).
  public var evenSize = false
  public var audio = true              // false = video-only file (chunks; the voice is muxed in once at the end)
  /// Leave the source readers open at the end, for a render that picks up where this one stopped (the next chunk on
  /// the same renderer): it reads on instead of seeking back to a keyframe. `closeReaders()` closes them.
  public var keepReaders = false
  /// A see-through file: HEVC with alpha in a MOV, for frames left transparent where nothing is drawn (the edit's
  /// graphics alone, on a "#00000000" background).
  public var alpha = false
  /// Save in HDR: where the edit shows HDR footage (an iPhone's HLG and Dolby Vision, PQ), keep it HDR in the file,
  /// HEVC 10-bit tagged HLG and Rec.2020, with everything else (ordinary clips, texts, graphics) at ordinary white.
  /// An edit with no HDR footage, and a see-through file, are saved as they always are (Renderer.savesHDR).
  public var hdr = false
  public init() {}
}

public struct RenderReport: Codable, Sendable {
  public var frames: Int
  public var seconds: Double
  public var renderSeconds: Double
  public var lufs: Double
  public var limiterTouched: Double    // share of samples the limiter reduced
  public var clipGainsDb: [String: Double]
  public var stageSeconds: [String: Double] = [:]   // where the time went: overlay wait, compose+render, encoder wait
  /// The sound's true peak (dBTP) where the edit sets a loudness (audio.loudness); nil otherwise.
  public var truePeak: Double? = nil
}

public final class Renderer {
  public private(set) var doc: EditDocument    // highlights given by words get their boxes once the still is read
  /// Clip ids (and the files made from them: reversed copies, masks made ahead) to files.
  public private(set) var media: [String: URL]
  /// What it's drawing right now (the frame's time, the layer, the file being read), so a render that stops can say
  /// where (RenderFailure; renders/render-error.json).
  public internal(set) var mark = RenderMark()
  /// Where it makes the reversed copies its edit needs that `media` hasn't got (ReversedFootage).
  public var reversedDir = ReversedFootage.cacheDir
  private var reversedCopies: [String: ReversedFootage.Copy] = [:]
  /// The reversed copies this renderer made itself (in `reversedDir`): deleted when its render ends, done or failed, or
  /// when it goes, so a long clip's copies (gigabytes) don't stay in the temporary folder.
  private var madeCopies: [URL] = []
  /// Reversed pieces (clip|in|out) whose copy couldn't be made: frame(at:) doesn't try them again.
  private var reversedFailed: Set<String> = []
  /// Overlays' pictures, once loaded.
  private var overlayCache: [String: CIImage] = [:]
  public let ctx: CIContext
  public let outSpace = PictureColor.delivery
  /// Whether the render under way keeps HDR footage HDR (RenderOptions.hdr, on an edit that shows some): its HDR
  /// clips, read as they're stored (10-bit, as they always are), are then left that way and not tone-mapped as
  /// they're read. Single frames (`frame(at:)`, stills for the AI and the graphics page) are always ordinary colour.
  private(set) var savingHDR = false
  /// Whether the picture being drawn runs brighter than white: an HDR save, or a frame of the editor's HDR preview.
  public var hdrPicture: Bool { savingHDR || HDRPicture.drawing }
  /// Renders drawing frames on this renderer now (a chunk's file may still be finishing after its count drops).
  private var drawing = 0
  private var transfers: [String: HDRToneMap.Transfer?] = [:]
  private var assets: [String: AVURLAsset] = [:]
  private struct AssetMeta {
    let duration: Double
    let tracks: [AVAssetTrack]
    let fps: Double
    let naturalSize: CGSize
    let preferredTransform: CGAffineTransform
    let videoEnd: Double
    let transfer: HDRToneMap.Transfer?
    let hasAlpha: Bool
  }
  private var assetMeta: [String: AssetMeta] = [:]
  private var comps: [String: AVVideoComposition] = [:]
  var stills: [Int: (img: CIImage, size: CGSize, bg: CIImage)] = [:]
  private var texts: [Int: Graphics.Raster] = [:]
  /// A moving look's pictures, one a step: "text|step".
  private var movingTexts: [String: Graphics.Raster] = [:]
  private var textLetters: [Int: [Graphics.LetterCell]?] = [:]   // a text's picture cut into its letters (letter-by-letter moves)
  private var textParts: [Int: (shape: CIImage, words: CIImage)?] = [:]   // a label's shape and words apart (the same)
  /// A text drawn in another font for now (Font change), by "index|font": at the size it was last drawn at, replaced when
  /// its keyframes give another (one kept per text and font, not one per size: a growing text used to keep a picture a
  /// frame and run a long save out of memory).
  private var textInFont: [String: (size: Double, raster: Graphics.Raster)] = [:]
  private var textsGlowLight = 1.0                    // how bright the kept texts' glows were drawn (Graphics.hdrGlowLight in HDR)
  private var textAtSizeStep: [Int: Int] = [:]       // (and a moving look's step it was drawn at)
  private var textAtSize: [Int: (size: Double, raster: Graphics.Raster)] = [:]
  private var previewScale: Double?                 // the size the preview's texts were drawn at (previewPlacedEffects)
  private let previewLock = NSLock()
  /// Whether an effect on every video has a place among the texts and stickers (previewPlacedEffects: none, nothing to do).
  public var hasPlacedEffect: Bool { doc.creatorEffects.contains { $0.onAllVideos && $0.layer != nil } }
  /// Whether a sticker's picture is here to draw (a shape or a drawing always; a picture only once it's in the media).
  public func stickerDrawable(_ o: EditDocument.Overlay) -> Bool {
    o.shape != nil || o.strokes != nil || media["overlay:" + o.image] != nil || media[o.image] != nil
  }
  private var outgoing: [Int: CIImage] = [:]          // transitions that blend: the outgoing shot's last frame
  private var layerStills: [Int: CIImage] = [:]       // boxed B-roll photos
  var clipOverlayStills: [Int: CIImage] = [:]         // photos on the overlay lane (RendererClipOverlays.swift)
  var clipOverlayWholes: [String: CGSize] = [:]        // an overlay clip's upright size in its own pixels (what its Crop is in)
  var frameGrounds: [String: CIImage] = [:]            // photos behind the speaker (frames[].image), by clip
  private var treatedPhotos: [String: CIImage] = [:]
  /// Test seam for deterministic masks. Production uses the same native person segmentation as speaker cutouts.
  public var clipBackgroundMask: ((CIImage) -> CIImage?)?
  /// Stop motion holds the main video's footage by reading it at the step's moment (a save, a single frame: footageMoment);
  /// the preview's player can't, so there the effect holds the picture it was handed.
  public var footageHeldByReading = false
  /// Per-renderer opaque storage for registered CoreExtensions providers.
  private let extensionLock = NSLock()
  private var extensionBag: [ObjectIdentifier: AnyObject] = [:]
  public func extensionState<T: AnyObject>(for type: T.Type, make: () -> T) -> T {
    extensionLock.lock(); defer { extensionLock.unlock() }
    let key = ObjectIdentifier(type)
    if let existing = extensionBag[key] as? T { return existing }
    let created = make()
    extensionBag[key] = created
    return created
  }
  public var masks: [String: CIImage] = [:]                    // shape masks (Look.swift), drawn once
  var lastCards: (t: Double, img: CIImage?) = (-1, nil) // this frame's boxed B-roll, for graphics behind them
  private var readers: [String: SequentialReader] = [:]  // one open reader per running segment (kept between chunks)
  private var between: FrameBetween?                    // Optical flow and Reduce image noise's frame processor
  private var betweenFailed: Set<String> = []           // sizes it can't do
  private var overlayBetweens: [String: FrameBetween] = [:]   // the overlays' own, by size (overlayFrameBetween)
  private var overlayBetweensWanted: Set<String> = []          // the sizes this frame's slowed overlays use
  var acrossFrames = false                      // this frame's noise already reduced across frames
  /// Super resolution's scalers (SuperScaler): the clips' by frame size, the sizes they failed on, and
  /// photos already scaled.
  private var superScalers: [String: SuperScaler] = [:]
  private var superFailed: Set<String> = []
  private var superStills: [Int: (image: CIImage, factor: Double)?] = [:]
  private var superClips: Set<String> = []              // the clips this save reads as filmed for the scaler
  private var superModels = (video: false, image: false) // and which of its modes it has
  private var superDownloadTried = false
  /// Frames this renderer has drawn through the model (a test's look).
  var superFramesDrawn = 0
  var motionMissing = false                             // a frame needed Motion blur's movement and had none
  /// The reader time of the footage frame a render is drawing (the main picture's, and the speaker's over a B-roll), so
  /// Motion blur smears that frame by its own movement, not the one at the output frame's start (renderFrames sets them).
  var shownFrameTime: Double?, shownSpeakerTime: Double?
  /// The footage frames the main picture's frame of the video passes, while it's a sped-up piece with Motion blur (the
  /// render's reader keeps them): its smear is made from them.
  var passing: (at: Double, step: Double, passed: Double, frames: [(image: CIImage, time: Double)])?
  /// The same for the speaker drawn over a full-frame B-roll, and for each overlay video (by its index), from their own
  /// readers.
  var speakerPassing: (at: Double, step: Double, passed: Double, frames: [(image: CIImage, time: Double)])?
  var overlayPassing: [Int: (step: Double, passed: Double, frames: [(image: CIImage, time: Double)])] = [:]
  /// While a blending transition's other shot is drawn (RendererTransitionOverlap.swift): its frame isn't smeared by
  /// Motion blur (its movement past the trim isn't worked out ahead) nor cleaned across frames.
  var drawingPartner = false
  /// Each clip's length in seconds, for a transition's other shot running past its trim (held on its last frame there).
  var partnerSeconds: [String: Double] = [:]
  /// The second of its footage each overlay video's reader showed for this frame (by its index in the edit), for its Motion blur.
  var clipOverlayShown: [Int: Double] = [:]
  /// Clips read whole only for Motion blur, shrunk by the decoder: the size read and the clip's own upright size.
  var shrinks: [String: (scaled: CGSize, native: CGSize)] = [:]
  var motionMissingClip = ""                            // (that frame's clip)
  /// Optional graphics layer drawn over everything (e.g. HyperFrames frames captured from a web view), one image
  /// per timeline time, as wide as the output (any scale). Return the same CIImage for repeated frames: one built
  /// on an IOSurface (Renderer.surfaceImage) is uploaded to the GPU once, not every frame.
  public var overlay: ((Double) async throws -> CIImage?)?
  /// The graphics marked "behind" (text behind someone), drawn under the person during the edit's cutouts: the
  /// picture, then these, then the person cut out of the picture, then `overlay`.
  public var overlayBehind: ((Double) async throws -> CIImage?)?
  /// The graphics laid on with a difference blend, last, over everything. As wide as the output.
  public var overlayDifference: ((Double) async throws -> CIImage?)?
  /// Auto captions when Arrange layers placed them behind an overlay, text, sticker or effect: drawn at
  /// `.captions` inside `compose` instead of over everything in `layered`.
  public var captionsOverlay: ((Double) async throws -> CIImage?)?
  public var captionsDifference: ((Double) async throws -> CIImage?)?
  /// First-class HTML graphic clips (`doc.graphicClips[i]`) rendered at their clip-local clock `localT = srcIn + (t - from)`.
  public var graphicClipFrame: ((Int, Double) async throws -> CIImage?)?

  /// Decodes a CGImage once into an IOSurface-backed pixel buffer the GPU reads without copying.
  public static func surfaceImage(_ cg: CGImage) -> CIImage {
    var pb: CVPixelBuffer?
    CVPixelBufferCreate(nil, cg.width, cg.height, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pb)
    guard let pb else { return CIImage(cgImage: cg) }
    CVPixelBufferLockBaseAddress(pb, [])
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    if let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: cg.width, height: cg.height, bitsPerComponent: 8,
                           bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: space,
                           bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
      ctx.clear(CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
      ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
    }
    CVPixelBufferUnlockBaseAddress(pb, [])
    return CIImage(cvPixelBuffer: pb, options: [.colorSpace: space])
  }

  /// `media` maps clip ids to files (the app's imported clips, or the original MOVs on the Mac).
  public init(_ doc: EditDocument, media: [String: URL]) {
    self.doc = doc.resolvingPhotos(media)
    self.media = media
    ctx = PictureColor.context
  }

  /// Worker initializer with a dedicated Metal CIContext and shared immutable mask indices.
  init(_ doc: EditDocument, media: [String: URL], context: CIContext, sharedMasks: [String: [MaskFile]]? = nil) {
    self.doc = doc.resolvingPhotos(media)
    self.media = media
    self.ctx = context
    if let sharedMasks {
      self.cutoutFiles = sharedMasks.mapValues { $0.map { $0.sharedCopy() } }
    }
  }

  /// Opens all precomputed `.vamask` files once so chunked workers can share the mapped data and decoded index.
  func loadedCutoutFiles() -> [String: [MaskFile]] {
    if let cutoutFiles { return cutoutFiles }
    var files: [String: [MaskFile]] = [:]
    for (key, url) in media where key.hasPrefix("cutout:") {
      let parts = key.split(separator: ":", maxSplits: 3).map(String.init)
      guard parts.count == 4, parts[2] != PersonFaces.kind, let f = try? MaskFile(url) else { continue }
      files[parts[1] + ":" + parts[2], default: []].append(f)
    }
    cutoutFiles = files
    return files
  }

  // MARK: sources

  public func asset(_ clip: String) throws -> AVURLAsset {
    if let a = assets[clip] { return a }
    guard let url = media[clip] else { throw RenderError("no media for clip \(clip)") }
    let a = AVURLAsset(url: url); assets[clip] = a; return a
  }

  private func loadAssetMeta(_ clip: String) async throws -> (asset: AVURLAsset, meta: AssetMeta) {
    let a = try asset(clip)
    if let m = assetMeta[clip] { return (a, m) }
    async let durTask = a.load(.duration)
    async let tracksTask = a.loadTracks(withMediaType: .video)
    let dur = try await durTask.seconds
    let tracks = try await tracksTask
    let rate: Double
    let natSize: CGSize
    let prefXf: CGAffineTransform
    let videoEnd: Double
    let transfer: HDRToneMap.Transfer?
    let hasAlpha: Bool
    if let track = tracks.first {
      async let rateTask = try? track.load(.nominalFrameRate)
      async let shapeTask = try? track.load(.naturalSize, .preferredTransform, .timeRange)
      async let fmtTask = try? track.load(.formatDescriptions)
      async let trTask = HDRToneMap.transfer(of: track)
      rate = Double((await rateTask) ?? 0)
      if let (s, xf, range) = await shapeTask {
        natSize = s; prefXf = xf
        videoEnd = range.end.seconds.isFinite ? min(dur, range.end.seconds) : dur
      } else {
        natSize = .zero; prefXf = .identity; videoEnd = dur
      }
      transfer = await trTask
      let fmts = (await fmtTask) ?? []
      hasAlpha = fmts.contains { f in
        let sub = CMFormatDescriptionGetMediaSubType(f)
        if sub == kCMVideoCodecType_AppleProRes4444 || sub == kCMVideoCodecType_AppleProRes4444XQ || sub == kCMVideoCodecType_HEVCWithAlpha { return true }
        if let ext = CMFormatDescriptionGetExtension(f, extensionKey: kCMFormatDescriptionExtension_ContainsAlphaChannel) as? Bool, ext { return true }
        return false
      }
    } else {
      rate = 0; natSize = .zero; prefXf = .identity; videoEnd = dur; transfer = nil; hasAlpha = false
    }
    let meta = AssetMeta(duration: dur, tracks: tracks, fps: rate, naturalSize: natSize, preferredTransform: prefXf, videoEnd: videoEnd, transfer: transfer, hasAlpha: hasAlpha)
    assetMeta[clip] = meta
    transfers[clip] = .some(transfer)
    return (a, meta)
  }

  /// Computes the Core Image (y-up) transform and upright output size equivalent to `croppedComposition`,
  /// enabling direct `AVAssetReaderTrackOutput` decoding without `VTMetalTransferSession` per-frame sync stalls.
  private func directTrackPlan(_ clip: String, meta: AssetMeta, crop: EditDocument.Rect?, tilt: Double, output: CGSize, whole: Bool) -> (size: CGSize, ciTransform: CGAffineTransform)? {
    guard meta.tracks.count == 1, !meta.hasAlpha, meta.naturalSize.width > 0, meta.naturalSize.height > 0 else { return nil }
    let extraRotation = doc.clips[clip]?.rotate ?? 0
    let t = meta.preferredTransform.concatenating(CGAffineTransform(rotationAngle: CGFloat(extraRotation) * .pi / 180))
    let r = CGRect(origin: .zero, size: meta.naturalSize).applying(t)
    var place = t.concatenating(CGAffineTransform(translationX: -r.minX, y: -r.minY))
    var render = CGSize(width: abs(r.width).rounded(), height: abs(r.height).rounded())
    guard render.width > 0, render.height > 0 else { return nil }

    let targetCrop: CGRect?
    let targetOutput: CGSize?
    if !whole, blurredOnly(clip), Framing.plain(crop?.cg, tilt: tilt, output) {
      let rect = crop?.cg ?? Framing.centred(render, aspect: output.width / max(1, output.height))
      let f = output.width / max(1, rect.width)
      if f < 0.999 {
        let scaled = CGSize(width: (render.width * f).rounded(), height: (render.height * f).rounded())
        shrinks[clip] = (scaled, render)
        targetCrop = nil; targetOutput = scaled
      } else {
        targetCrop = nil; targetOutput = nil
      }
    } else if whole || segmented(clip) || !Framing.plain(crop?.cg, tilt: tilt, output) {
      targetCrop = nil; targetOutput = nil
    } else {
      targetCrop = crop?.cg ?? Framing.centred(render, aspect: output.width / max(1, output.height))
      targetOutput = output
    }

    if let targetOutput, targetOutput.width > 0, targetOutput.height > 0 {
      let from = targetCrop ?? CGRect(origin: .zero, size: render)
      guard from.width > 0, from.height > 0 else { return nil }
      place = place.concatenating(CGAffineTransform(translationX: -from.minX, y: -from.minY))
                   .concatenating(CGAffineTransform(scaleX: targetOutput.width / from.width, y: targetOutput.height / from.height))
      render = targetOutput
    }

    let flipIn = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: meta.naturalSize.height)
    let flipOut = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: render.height)
    let ciTransform = flipIn.concatenating(place).concatenating(flipOut)
    return (render, ciTransform)
  }

  /// The HDR curve a clip's file is stored with, nil for ordinary footage, a photo or a sound (asked once a file).
  func transfer(_ clip: String) async -> HDRToneMap.Transfer? {
    if let known = transfers[clip] { return known }
    var found: HDRToneMap.Transfer?
    if let url = media[clip], MediaKind.of(url) != .photo, let a = try? asset(clip) { found = await HDRToneMap.transfer(of: a) }
    transfers[clip] = .some(found)
    return found
  }

  /// Whether the main video at `t` is HDR footage in an HDR picture (its piece's clip is stored HDR, as far as its file has
  /// been read: an HDR save reads them all before it starts, `savesHDR`). An ordinary clip or a photo in an HDR save sits
  /// at ordinary white, as in an ordinary save. In the editor's preview of an HDR save, a file not read yet is taken to be
  /// HDR (the preview is HDR only where the cut shows HDR footage).
  public func showsHDRFootage(at t: Double) -> Bool {
    guard hdrPicture else { return false }
    guard let clip = piece(at: t)?.piece.clip, let known = transfers[clip] else { return HDRPicture.drawing }
    return known != nil
  }

  /// The clips an edit shows: its pieces', cutaways', the overlay lane's (the ones that are drawn) and its freezes'
  /// (where the still is the clip's frame, not a file of its own).
  static func shownClips(_ doc: EditDocument) -> Set<String> {
    Set(doc.pieces.map(\.clip) + doc.broll.map(\.clip) + doc.clipOverlays.filter(\.valid).map(\.clip)
        + doc.clipOverlays.filter(\.valid).compactMap { $0.stillOfFrame?.clip }   // (a frozen still's clip, read where the still isn't made)
        + doc.freezes.compactMap { $0.still.file == nil ? $0.still.clip : nil })
  }

  /// Whether a save asked to be HDR is one: the edit shows HDR footage and the file isn't a see-through one. Anything
  /// else is saved exactly as an ordinary save is, whatever was asked.
  public func savesHDR(_ o: RenderOptions) async -> Bool {
    guard o.hdr, !o.alpha else { return false }
    for clip in Self.shownClips(doc).sorted() { if await transfer(clip) != nil { return true } }
    return false
  }
  /// How an HDR save is drawn: in its chunks' keys, so a change to it draws them again (and move the app's render stamp,
  /// `Exporter.renderStamp`'s `renderer=`, with it, or a saved video of an unchanged edit is kept as it was).
  public static let hdrVersion = 3                  // (2: a text's glow drawn brighter than white; 3: Crystal Prism's rainbow kept)
  /// How HDR footage is read for an ordinary save: in the keys of an edit's chunks when it shows any. 2: read as
  /// stored and tone-mapped by the table, the first frame of each read like the rest.
  public static let hdrReadVersion = 2
  /// Whether an ordinary save of the edit reads HDR footage at all: a clip it shows, a video whose first frame is a
  /// background or a creator effect's picture, or a freeze's clip (read where its still's file can't be). Wider than
  /// what's drawn, on purpose: one it needn't have counted costs a redraw, one it missed keeps a chunk drawn the old way.
  public func readsHDR() async -> Bool {
    let stills = doc.pieces.compactMap { $0.ground?.image } + doc.pieces.compactMap { $0.background?.image }
      + doc.clipBackgrounds.values.compactMap(\.image) + doc.frames.compactMap(\.image)
      + doc.creatorEffects.flatMap(\.images) + doc.freezes.compactMap(\.still.clip)
    for clip in Self.shownClips(doc).union(stills).sorted() { if await transfer(clip) != nil { return true } }
    return false
  }
  /// The same for an edit and its files, before there's a renderer (the export settings' switch, the chunks' keys).
  public static func showsHDRFootage(_ doc: EditDocument, media: [String: URL]) async -> Bool {
    var o = RenderOptions(); o.hdr = true
    return await Renderer(doc, media: media).savesHDR(o)
  }

  /// Going from an ordinary render to an HDR one (or back) on the same renderer: what was read the other way is let go.
  func setSaving(hdr: Bool) {
    guard hdr != savingHDR else { return }
    savingHDR = hdr
    closeReaders()
    comps.removeAll(); stills.removeAll(); outgoing.removeAll()
    clipOverlayStills.removeAll()                       // (a Freeze's still on the lane is drawn from its clip in an HDR save)
  }

  /// `file`: the media key read for `clip` (a reversed copy of it: ReversedFootage), drawn as the clip is.
  func composition(_ clip: String, file: String? = nil) async throws -> AVVideoComposition {
    let file = file ?? clip
    if let c = comps[file] { return c }
    let c = try await SDRComposition.make(try asset(file), extraRotation: doc.clips[clip]?.rotate ?? 0, asStored: true)
    comps[file] = c; return c
  }

  /// The clip's SDR composition with the crop and scale baked in, so the decoder hands over output-sized frames
  /// (1080×1920) instead of 4K ones: a quarter of the pixels to tone-map, copy and composite.
  func croppedComposition(_ clip: String, file: String? = nil, crop: EditDocument.Rect?, tilt: Double = 0, output: CGSize, whole: Bool = false) async throws -> AVVideoComposition {
    // A selected source must be segmented before its crop or card placement. Its crop is applied in Core Image, as is
    // a turned picture or a crop of another shape than the frame (bars): the decoder can't clip those. So is an Auto
    // reframe's (`whole`), which moves every frame.
    // A clip read whole only for Motion blur is read whole at the size its crop is shown at, shrunk by the decoder as
    // the same clip without Motion blur is (so the two look the same where nothing moves), and cropped after its smear.
    if !whole, blurredOnly(clip), Framing.plain(crop?.cg, tilt: tilt, output) {
      let file = file ?? clip
      let full = try await composition(clip, file: file), R = full.renderSize
      let rect = crop?.cg ?? Framing.centred(R, aspect: output.width / output.height)
      let f = output.width / rect.width
      guard f < 0.999 else { return full }
      let scaled = CGSize(width: (R.width * f).rounded(), height: (R.height * f).rounded())
      let key = "\(file)|whole|\(Int(scaled.width))x\(Int(scaled.height))"
      shrinks[clip] = (scaled, R)
      if let c = comps[key] { return c }
      let c = try await SDRComposition.make(try asset(file), extraRotation: doc.clips[clip]?.rotate ?? 0, output: scaled, asStored: true)
      comps[key] = c; return c
    }
    if whole || segmented(clip) || !Framing.plain(crop?.cg, tilt: tilt, output) { return try await composition(clip, file: file) }
    let file = file ?? clip
    let key = "\(file)|\(crop.map { "\($0.x),\($0.y),\($0.w),\($0.h)" } ?? "centre")|\(Int(output.width))x\(Int(output.height))"
    if let c = comps[key] { return c }
    let full = try await composition(clip, file: file)
    let rect = crop?.cg ?? Framing.centred(full.renderSize, aspect: output.width / output.height)
    let c = try await SDRComposition.make(try asset(file), extraRotation: doc.clips[clip]?.rotate ?? 0, crop: rect, output: output, asStored: true)
    comps[key] = c; return c
  }

  /// The clip whole and upright at `output` (the overlay lane's videos: RendererClipOverlays): its own composition, kept
  /// apart from the main track's, so reading the same clip as an overlay changes nothing about how its pieces are read.
  func wholeComposition(_ clip: String, file: String? = nil, output: CGSize) async throws -> AVVideoComposition {
    let key = "\(file ?? clip)|overlay|\(Int(output.width))x\(Int(output.height))"
    if let c = comps[key] { return c }
    let c = try await SDRComposition.make(try asset(file ?? clip), extraRotation: doc.clips[clip]?.rotate ?? 0, output: output, asStored: true)
    comps[key] = c; return c
  }

  /// Where the frame of `clip` at source time `time` is read from: the clip itself, or for a reversed piece (`piece`, the
  /// one showing) its reversed copy at the mirrored time, which shows the same frame and reads forwards as the piece
  /// plays. Without a copy (prepareReversed makes them first; a single frame whose copy couldn't be made) the clip itself,
  /// a hair before the time: the frame ending there, as the copy shows it.
  func reading(clip: String, time: Double, piece p: EditDocument.Piece?) -> (file: String, time: Double) {
    guard let p, p.reversed, p.clip == clip else { return (clip, time) }
    let id = "\(p.clip)|\(p.in)|\(p.out)"
    if reversedCopies[id] == nil, let c = ReversedFootage.copy(for: p, media: media) { reversedCopies[id] = c }
    guard let c = reversedCopies[id] else { return (clip, max(0, time - 0.001)) }
    return (c.key, c.time(time))
  }

  /// Where an overlay video's frame at timeline second `t` is read from: its clip at the footage second showing, or a
  /// reversed overlay's reversed copy at the mirrored time (as a piece's, `reading`).
  func overlayReading(_ o: EditDocument.ClipOverlay, at t: Double) -> (file: String, time: Double) {
    let s = o.source(at: t)
    guard o.reversed else { return (o.clip, s) }
    let id = "\(o.clip)|\(o.in)|\(o.out)"
    if reversedCopies[id] == nil, let c = ReversedFootage.copy(clip: o.clip, a: o.in, b: o.out, media: media) { reversedCopies[id] = c }
    guard let c = reversedCopies[id] else { return (o.clip, max(0, s - 0.001)) }
    return (c.key, max(0, c.time(s)))
  }

  /// An overlay video's in and out as its reader reads them: its footage's, or a reversed one's copy's (the copy
  /// overlayReading reads, kept).
  func overlayPassingEnds(_ o: EditDocument.ClipOverlay) -> [Double] {
    guard o.reversed else { return [o.in, o.out] }
    let id = "\(o.clip)|\(o.in)|\(o.out)"
    if reversedCopies[id] == nil, let c = ReversedFootage.copy(clip: o.clip, a: o.in, b: o.out, media: media) { reversedCopies[id] = c }
    guard let c = reversedCopies[id] else { return [o.in, o.out] }
    return [max(0, c.time(o.out)), c.time(o.in)]
  }

  /// Makes the reversed copies the edit's reversed pieces (and reversed overlay videos) need that `media` hasn't got
  /// (into `reversedDir`), so they read forwards from their copies. Each is made once.
  public func prepareReversed(progress: (@Sendable (Double) -> Void)? = nil) async throws {
    guard doc.pieces.contains(where: \.reversed) || doc.clipOverlays.contains(where: \.reversed) else { return }
    media = try await ReversedFootage.prepare(doc, media: media, dir: reversedDir, progress: progress) { [weak self] in self?.madeCopies.append($0) }
  }

  /// Deletes the copies this renderer made, and forgets them (a later frame or render makes them again).
  func removeMadeCopies() {
    guard !madeCopies.isEmpty else { return }
    let gone = Set(madeCopies.map(\.lastPathComponent))
    for u in madeCopies { try? FileManager.default.removeItem(at: u) }
    madeCopies = []
    media = media.filter { !($0.key.hasPrefix(ReversedFootage.prefix) && gone.contains($0.value.lastPathComponent)) }
    reversedCopies = [:]
  }
  deinit { for u in madeCopies { try? FileManager.default.removeItem(at: u) } }

  /// The copies one frame at timeline t reads (frame(at:)): its piece's, the piece's under a full-frame B-roll, and the
  /// pieces' either side (a transition holds the outgoing clip's last frame), each made on its own, so a frame makes only
  /// what it shows. One that can't be made isn't tried again, and its frames are read from the clip itself (reading).
  func prepareReversed(around t: Double) async throws {
    for o in doc.clipOverlays where o.valid && o.reversed && t >= o.from && t < o.to && !reversedFailed.contains("\(o.clip)|\(o.in)|\(o.out)") {
      do { media = try await ReversedFootage.prepare([], overlays: [o], media: media, dir: reversedDir) { [weak self] in self?.madeCopies.append($0) } }
      catch is CancellationError { throw CancellationError() }
      catch { reversedFailed.insert("\(o.clip)|\(o.in)|\(o.out)") }
    }
    guard doc.pieces.contains(where: \.reversed) else { return }
    var start = 0.0, near: [EditDocument.Piece] = []
    for (i, p) in doc.pieces.enumerated() {
      if t < start + p.length - Self.edgeHair {
        near = Array(doc.pieces[max(0, i - 1)...min(doc.pieces.count - 1, i + 1)])
        break
      }
      start += p.length
    }
    if near.isEmpty, let last = doc.pieces.last { near = [last] }
    for p in near where p.reversed && !reversedFailed.contains("\(p.clip)|\(p.in)|\(p.out)") {
      do { media = try await ReversedFootage.prepare([p], media: media, dir: reversedDir) { [weak self] in self?.madeCopies.append($0) } }
      catch is CancellationError { throw CancellationError() }
      catch { reversedFailed.insert("\(p.clip)|\(p.in)|\(p.out)") }
    }
  }

  /// What the base layer shows at timeline time t: a full-frame B-roll if one is active, else the piece under t.
  public func source(at t: Double) -> (clip: String, time: Double, crop: EditDocument.Rect?, tilt: Double)? {
    if let b = doc.broll.last(where: { t >= $0.from && t < $0.to && !$0.boxed }) { return (b.clip, b.srcIn + t - b.from, b.crop, 0) }
    return pieceSource(at: t)
  }

  /// The piece over timeline t, whatever covers it, and where it starts: the last piece whose end (as near as a sum of
  /// lengths gets, `edgeHair`) is past t. A loop of its own, reading only lengths, so the functions that ask (piece(at:),
  /// source(at:)) don't each copy every piece into a debug build's stack frame on the render's path.
  public func pieceIndex(at t: Double) -> (index: Int, start: Double)? {
    var start = 0.0
    for i in doc.pieces.indices {
      let d = doc.pieces[i].length
      if t < start + d - Self.edgeHair { return (i, start) }
      start += d
    }
    return nil
  }

  /// The piece showing at timeline t (none under a full-frame B-roll, unless `under`), with its source time.
  public func piece(at t: Double, under: Bool = false) -> (piece: EditDocument.Piece, time: Double)? {
    if !under, doc.broll.contains(where: { t >= $0.from && t < $0.to && !$0.boxed }) { return nil }
    guard let (i, start) = pieceIndex(at: t) else { return nil }
    let p = doc.pieces[i]
    return p.disabled == true ? nil : (p, p.source(at: t - start))
  }

  /// The Auto reframe of the piece showing at t (the speaker under a full-frame B-roll too, with `under`), and its
  /// source time; nil when it has none (a photo never has).
  public func reframed(at t: Double, under: Bool = false) -> (reframe: EditDocument.AutoReframe, time: Double)? {
    guard let (p, st) = piece(at: t, under: under), let r = p.reframe, photoFile(p.clip) == nil else { return nil }
    return (r, st)
  }

  /// A hair added to the middle of an output frame, so a footage frame starting exactly there counts as showing.
  static let tieBreak = 1e-6
  /// A frame whose time is a piece's end, as near as a sum of lengths gets (a cut on a frame, 4.1 s at 30 fps), is the
  /// next piece's, as a piece over [start, end) has it, whatever the sum's last bit.
  public static let edgeHair = 1e-9

  /// How the frame showing at timeline t is picked from its piece's footage, in the time its reader reads (the clip's, or
  /// a reversed piece's copy's): `half` is how far on the middle of the output frame falls (half an output frame, at any
  /// speed: a curve's fast stretches still show the frame the curve puts at the frame's time, SpeedCurveTests), and
  /// `before` the time its frames must start before, its out point (a frame the person trimmed off never shows at a cut,
  /// whatever the speed). nil: the default.
  func framePick(at t: Double, under: Bool, fps: Double) -> (half: Double, before: Double?)? {
    if !under, doc.broll.contains(where: { t >= $0.from && t < $0.to && !$0.boxed }) { return nil }
    var start = 0.0
    for (i, p) in doc.pieces.enumerated() {
      if t < start + p.length - Self.edgeHair {
        let half = 0.5 / fps
        // a split, not a cut: the next piece carries on from the same footage, so the frame at the out point wasn't
        // trimmed off (a piece split in two shows what the whole one did)
        let next = i + 1 < doc.pieces.count ? doc.pieces[i + 1] : nil
        if let n = next, n.clip == p.clip, !n.reversed, !p.reversed, abs(n.in - p.out) < 1e-6 { return (half, nil) }
        let before: Double?
        if p.reversed {
          let r = reading(clip: p.clip, time: p.in, piece: p)
          before = r.file == p.clip ? nil : r.time           // (no copy: read from the clip, no bound)
        } else { before = p.out }
        return (half, before)
      }
      start += p.length
    }
    return nil
  }

  /// The piece under timeline t, whatever covers it (the speaker under a full-frame B-roll).
  func pieceSource(at t: Double) -> (clip: String, time: Double, crop: EditDocument.Rect?, tilt: Double)? {
    guard let (i, start) = pieceIndex(at: t) else { return nil }
    let p = doc.pieces[i]
    return p.disabled == true ? nil : (p.clip, p.source(at: t - start), p.crop, p.tilt ?? 0)
  }

  /// Explicit freeze edits win. Automatic photo freezes follow the visible source, so a full-frame
  /// cutaway can cover a photo piece just as it covers a video piece.
  func activeFreeze(at t: Double) -> Int? {
    if let explicit = doc.freezes.firstIndex(where: { $0.photo != true && t >= $0.from && t < $0.to }) { return explicit }
    let clip = source(at: t)?.clip
    // A photo piece's freeze spans its piece, and its piece starts where `source` says it does: a frame at its start, as
    // near as a sum of lengths gets, is its (Self.edgeHair). Without the hair, a photo piece whose start summed to 182.00000000000006 s
    // lost frame 5460 (182 s): `source` gave it to the photo, the freeze didn't take it, and the render opened the
    // photo's JPEG as footage and stopped.
    func covers(_ f: EditDocument.Freeze) -> Bool {
      f.piece == true ? t >= f.from - Self.edgeHair && t < f.to - Self.edgeHair : t >= f.from && t < f.to
    }
    let matching = doc.freezes.indices.filter { doc.freezes[$0].photo == true && doc.freezes[$0].still.clip == clip && covers(doc.freezes[$0]) }
    // the same photo can be on the main track and, over it, a full-frame B-roll: the one showing, framed as it should be
    let overBRoll = doc.broll.contains { t >= $0.from && t < $0.to && !$0.boxed }
    return matching.first { (doc.freezes[$0].piece == true) != overBRoll } ?? matching.first
  }

  /// A speaker frame drawn over a full-frame B-roll at t (a face circle or cut-out on the B-roll): needs the
  /// speaker's own footage as well as the B-roll's.
  func speakerOverBroll(at t: Double) -> Bool {
    guard let f = doc.frames.last(where: { t >= $0.from && t < $0.to }), f.overBroll == true else { return false }
    return doc.broll.contains { t >= $0.from && t < $0.to && !$0.boxed }
  }

  /// The boxed B-rolls showing at t (split screens, cards, picture-in-picture), bottom first, with their boxes.
  public func boxed(at t: Double) -> [(i: Int, b: EditDocument.BRoll, box: EditDocument.Rect)] {
    let W = Double(doc.format.width), H = Double(doc.format.height)
    return doc.broll.enumerated().compactMap { i, b in
      guard b.boxed, t >= b.from, t < b.to, let box = b.frameBox(width: W, height: H) else { return nil }
      return (i, b, box)
    }
  }

  /// The grade on the footage at t: the edit's, with the piece's or full-frame B-roll's own on top.
  func grade(at t: Double) -> EditDocument.Grade? {
    var own: EditDocument.Grade?
    if let b = doc.broll.last(where: { t >= $0.from && t < $0.to && !$0.boxed }) { own = b.grade }
    else {
      let starts = doc.pieceStarts
      if let i = Array(zip(starts, doc.pieces)).firstIndex(where: { s, p in t >= s - Self.edgeHair && t < s + p.length - Self.edgeHair }) {
        let p = doc.pieces[i]
        own = p.keyframesGrade ? p.grade(atSource: p.source(at: t - starts[i]), under: doc.grade) : p.grade
      }
    }
    guard doc.grade != nil || own != nil else { return nil }
    return (doc.grade ?? EditDocument.Grade()).merged(own)
  }

  var hasLook: Bool { doc.clipOverlays.contains { $0.under != nil } || !doc.creatorEffects.isEmpty || !doc.frames.isEmpty || !doc.moves.isEmpty || !doc.transitions.isEmpty || doc.grade != nil || !doc.effects.isEmpty || doc.broll.contains { $0.boxed || $0.zoom != nil || $0.grade != nil } || doc.pieces.contains { $0.grade != nil || $0.keyframesGrade } }

  // MARK: per-frame composition

  /// Loads (once) the still of every freeze that overlaps [a, b), so per-frame composition stays synchronous and can
  /// run inside an autorelease pool.
  func prepareStills(from a: Double, to b: Double, scale k: Double) async throws {
    let frame = CGSize(width: Double(doc.format.width) * k, height: Double(doc.format.height) * k)
    // what's behind a piece: its Background's photo or Remove BG's custom photo
    for id in Set(doc.pieces.compactMap { $0.ground?.image } + doc.pieces.compactMap { $0.background?.image }) where frameGrounds[id] == nil && media[id] != nil {
      frameGrounds[id] = CIImage(cgImage: try await stillFrame(clip: id, t: 0))
    }
    let visualIDs = Set(doc.pieces.map(\.clip) + doc.broll.map(\.clip) + doc.freezes.compactMap { $0.still.clip })
    for (clip, look) in doc.clipBackgrounds where visualIDs.contains(clip) && look.off != true {
      guard let id = look.image, frameGrounds[id] == nil else { continue }
      guard media[id] != nil else { throw RenderError("missing background photo \(id)") }
      frameGrounds[id] = CIImage(cgImage: try await stillFrame(clip: id, t: 0))
    }
    for (i, br) in doc.broll.enumerated() where br.boxed && br.to > a && br.from < b && layerStills[i] == nil {
      if let url = media[br.clip], MediaKind.of(url) == .photo, let cg = PhotoLoader.load(url) { layerStills[i] = CIImage(cgImage: cg) }
    }
    for (j, o) in doc.clipOverlays.enumerated() where o.valid && o.to + overlayTransitionReach > a && o.from - overlayTransitionReach < b && clipOverlayStills[j] == nil {
      var read: (cg: CGImage, whole: CGSize)?
      if let url = media[o.clip], MediaKind.of(url) == .photo, let cg = PhotoLoader.load(url) {
        let whole = PhotoLoader.size(url) ?? CGSize(width: cg.width, height: cg.height)
        // (a Freeze's still lifted onto the lane, in an HDR save: drawn from its clip there, as on the main track)
        clipOverlayStills[j] = await frozenHDR(o.frozenStill, size: whole) ?? CIImage(cgImage: cg)
        clipOverlayWholes[o.clip] = whole
        read = (cg, whole)
      } else if let fz = unmadeStill(o) {
        // a frozen still no file has yet (a freeze moved onto the lane): the clip's frame there, upright at its full
        // size, as a freeze's still is read (and as the editor keeps it when it opens the video); brighter than white
        // kept in an HDR save
        let cg = try await stillFrame(clip: fz.clip, t: fz.t)
        let whole = CGSize(width: cg.width, height: cg.height)
        clipOverlayStills[j] = await frozenHDR(fz, size: whole) ?? CIImage(cgImage: cg)
        clipOverlayWholes[o.clip] = whole
        read = (cg, whole)
      }
      // its label marks given by words with no boxes yet (no reading of the still yet): read here, in the still's pixels,
      // as a photo piece's are
      if let read, let marks = o.highlights, marks.contains(where: { LabelMarks.boxes($0).isEmpty && $0.words != nil }), read.cg.width > 0, read.cg.height > 0 {
        doc.clipOverlays[j].highlights = LabelMarks.resolved(marks, read: LabelReader.ocr(read.cg),
                                                             sx: read.whole.width / Double(read.cg.width), sy: read.whole.height / Double(read.cg.height))
      }
    }
    for f in doc.frames where f.to > a && f.from < b {
      guard let id = f.image, frameGrounds[id] == nil, media[id] != nil, let cg = try? await stillFrame(clip: id, t: 0) else { continue }
      frameGrounds[id] = CIImage(cgImage: cg)
    }
    // Pause effects sample footage too; its selected photo background must already be available.
    try await prepareCreatorEffects(from: a, to: b, scale: k)
    // A chunk or preview can start after an outgoing photo has ended. Load that still as well:
    // blending transitions hold its last composed frame while the incoming shot appears.
    // (and an incoming photo that hasn't started yet: it shows from half a transition before its cut)
    let transitionStills = Set(doc.transitions.flatMap { tr -> [Int] in
      guard Self.blending(tr.kind), tr.at + Self.halfWindow(tr) > a, tr.at - Self.halfWindow(tr) < b else { return [] }
      let eps = 1 / Double(doc.format.fps)
      return [activeFreeze(at: tr.at - eps), activeFreeze(at: tr.at + eps / 2)].compactMap { $0 }
    })
    for (i, f) in doc.freezes.enumerated() where ((f.to > a && f.from < b) || transitionStills.contains(i)) && stills[i] == nil {
      mark.drawing = f.piece == true ? pieceItem(at: f.from, clip: f.still.clip) : .init(kind: "freeze", index: i, clip: f.still.clip)
      mark.source = f.still.clip.flatMap { media[$0] } ?? f.still.file.map { URL(fileURLWithPath: $0) }
      let (img, size, bg, cg) = try await loadStill(f.still, frame: frame, backdrop: f.piece != true, frozen: f.frozen)
      stills[i] = (img, size, bg)
      // highlights by words: read the still once and box each phrase (a phrase that isn't found is left out)
      if f.highlights.contains(where: { $0.box == nil && $0.words != nil }) {
        let read = LabelReader.ocr(cg)
        let found = doc.freezes[i].highlights.map { h in h.box == nil ? h.words.map { LabelReader.boxes(of: $0, in: read) } ?? [] : [] }
        // phrases printed once anchor the rest: a repeated phrase takes the copy nearest `near`, else nearest the
        // anchors (the same package), else the biggest
        let anchors = zip(doc.freezes[i].highlights, found).compactMap { h, f in h.box ?? (f.count == 1 ? f[0] : nil) }
        let centre = anchors.isEmpty ? nil : [anchors.map { ($0[0] + $0[2]) / 2 }.reduce(0, +) / Double(anchors.count),
                                              anchors.map { ($0[1] + $0[3]) / 2 }.reduce(0, +) / Double(anchors.count)]
        for k in doc.freezes[i].highlights.indices where doc.freezes[i].highlights[k].box == nil {
          let options = found[k], h = doc.freezes[i].highlights[k]
          // (near words: the copy nearest where they're printed)
          let nearWords = h.nearWords.flatMap { LabelReader.box(of: $0, in: read) }.map { [($0[0] + $0[2]) / 2, ($0[1] + $0[3]) / 2] }
          if let target = h.near ?? nearWords ?? centre {
            doc.freezes[i].highlights[k].box = options.min { hypot(($0[0] + $0[2]) / 2 - target[0], ($0[1] + $0[3]) / 2 - target[1])
                                                           < hypot(($1[0] + $1[2]) / 2 - target[0], ($1[1] + $1[3]) / 2 - target[1]) }
          } else {
            doc.freezes[i].highlights[k].box = options.max { ($0[2] - $0[0]) * ($0[3] - $0[1]) < ($1[2] - $1[0]) * ($1[3] - $1[1]) }
          }
          if options.isEmpty { FileHandle.standardError.write("highlight: \"\(h.words ?? "")\" not found on freeze \(i)\n".data(using: .utf8)!) }
        }
      }
      // a photo piece's label marks given by words with no boxes yet (no reading of the still yet): read it here, in the
      // pixels its crop and marks are in (a photo over 4096 px is loaded smaller)
      if f.piece == true, let j = markedPiece(of: f), let marks = doc.pieces[j].highlights,
         marks.contains(where: { LabelMarks.boxes($0).isEmpty && $0.words != nil }), cg.width > 0, cg.height > 0 {
        doc.pieces[j].highlights = LabelMarks.resolved(marks, read: LabelReader.ocr(cg), sx: size.width / Double(cg.width), sy: size.height / Double(cg.height))
      }
    }
    try await prepareTransitions(from: a, to: b, scale: k)
  }

  /// Whether a clip's frames are cut out somewhere in the edit (its background replaced everywhere, or a piece's Remove
  /// BG), or blurred behind it (a piece's Background): its composition is then the full upright frame, cropped in Core
  /// Image, so the whole frame is there to work from.
  func segmented(_ clip: String) -> Bool {
    doc.clipBackgrounds[clip] != nil || doc.pieces.contains { $0.clip == clip && ($0.background != nil || $0.ground?.background == "blur" || MotionBlurs.drawn($0.motionBlur)) }
  }

  /// Where a piece's footage frame at source time `st` is read from for Motion blur: the clip, or for a reversed piece its
  /// reversed copy at the mirrored time (`reading`), whose movement runs the way it plays, so Forward follows it on screen.
  /// The copy is its own file, so its movement is kept under it, apart from the clip's.
  func motionSource(_ p: EditDocument.Piece, at st: Double) -> (url: URL, rotate: Int, time: Double)? {
    let r = reading(clip: p.clip, time: st, piece: p)
    guard let url = media[r.file], MediaKind.of(url) != .photo else { return nil }
    return (url, doc.clips[p.clip]?.rotate ?? 0, r.time)
  }

  /// A piece's Motion blur on its upright footage frame at source time `st` (MotionBlurs), with the movement kept for
  /// that frame (worked out ahead: `prepareMotionBlur`). A frame that needs it and has none is noted (`motionMissing`): an
  /// export then fails rather than draw it sharp.
  func motionBlurred(_ frame: CIImage, piece p: EditDocument.Piece, at st: Double, outputScale: Double = 1, shown: Double? = nil, main: Bool = false) -> CIImage {
    guard !drawingPartner, MotionBlurs.drawn(p.motionBlur), let m = motionSource(p, at: st) else { return frame }
    // (the frame the render picked, a hair inside it; a single frame without one: the frame at its time)
    guard let field = MotionFields.field(m.url, rotate: m.rotate, at: shown.map { $0 + 1e-4 } ?? m.time) else { motionMissing = true; motionMissingClip = p.clip; return frame }
    // sped up, in a render that read the frames it passes (this frame's, `passing`): those, each smeared by its own
    // movement, averaged (MotionBlurs.accumulated)
    // (the speaker over a B-roll: the frames its own reader passed, `speakerPassing`)
    if let passing = main ? passing : speakerPassing, passing.frames.count >= 2, abs(passing.at - st) < 1e-9, MotionBlurs.rate(of: p, atSource: st) > 1, let shown {
      let frames = passing.frames.map { f in
        (image: f.image, field: MotionFields.field(m.url, rotate: m.rotate, at: f.time + 1e-4), offset: (f.time - shown) / passing.step)
      }
      if let made = MotionBlurs.accumulated(frames, p.motionBlur, outputScale: outputScale, passed: passing.passed) { return made }
    }
    return MotionBlurs.applied(frame, p.motionBlur, field: field, outputScale: outputScale, rate: MotionBlurs.rate(of: p, atSource: st))
  }

  /// Works out (once, kept) the movement of every footage frame a piece with Motion blur shows in [a, b), and of the
  /// frames drawn ahead for it: a blending transition's held last frame, a pause effect's still. Every one of them is
  /// then there, or it throws (a failed read is never "done" with frames missing). An overlay video's too: every frame of
  /// its footage it shows in [a, b).
  func prepareMotionBlur(from a: Double, to b: Double, progress: ((Double) -> Void)? = nil) async throws {
    guard usesMotionBlur else { return }
    let fps = Double(doc.format.fps)
    // the moments the render draws: a, then a frame apart (as renderFrames steps)
    var moments = [a]
    while a + Double(moments.count) / fps < b - 0.0001 { moments.append(a + Double(moments.count) / fps) }
    for tr in doc.transitions where Self.blending(tr.kind) && tr.at + Self.halfWindow(tr) > a && tr.at < b && tr.at - 1 / fps >= 0 {
      moments.append(tr.at - 1 / fps)                    // (prepareTransitions holds this frame)
    }
    for e in doc.creatorEffects where e.kind == "pause-point" && e.to > a && e.from < b { moments.append(e.from) }
    var times: [String: (url: URL, rotate: Int, clip: String, times: [Double])] = [:]
    for t in moments {
      // each overlay video showing with Motion blur: the frame of its footage there (its reader reads the one at it)
      for (_, o) in clipOverlayVideos(at: t) where MotionBlurs.drawn(o.motionBlur) {
        guard let m = overlayMotionSource(o, at: t) else { continue }
        // and the frame its reader shows there: the middle of the output frame (a render's reader), or of a 30th (a
        // single frame's), as for a piece
        times[m.url.path, default: (m.url, m.rotate, o.clip, [])].times += [m.time, m.time + 0.5 / fps + Self.tieBreak, m.time + 0.5 / 30 + Self.tieBreak]
        // (sped up, every footage frame its frames of the video pass, as a piece's; a reversed one's in its copy's times)
        if overlayPasses(o, at: t), let mb = o.motionBlur { times[m.url.path]!.times += MotionBlurs.passingFieldTimes(at: m.time, rate: MotionBlurs.rate(of: o, atSource: o.source(at: t)), blur: mb) }
      }
      guard let (p, st) = piece(at: t, under: true), MotionBlurs.drawn(p.motionBlur), let m = motionSource(p, at: st) else { continue }
      times[m.url.path, default: (m.url, m.rotate, p.clip, [])].times.append(m.time)
      // sped up, every footage frame its frames of the video pass (each smeared by its own movement: `passing`); a 120th
      // apart reaches every frame of footage up to 120 fps
      let rate = MotionBlurs.rate(of: p, atSource: st)
      if rate > 1, let mb = p.motionBlur { times[m.url.path]!.times += MotionBlurs.passingFieldTimes(at: m.time, rate: rate, blur: mb) }
      // and the frame the render shows there (the middle of the output frame, never past the out point)
      if let pick = framePick(at: t, under: true, fps: fps) {
        times[m.url.path]!.times.append(min(m.time + pick.half + Self.tieBreak, (pick.before ?? .infinity) - 1e-4))
      }
    }
    // the share each clip's work is of all of it, for the progress
    let jobs = times.values.filter { !MotionFields.ready($0.url, rotate: $0.rotate, times: $0.times) }
    let total = Double(max(1, jobs.reduce(0) { $0 + $1.times.count }))
    var done = 0.0
    for job in jobs {
      let before = done, share = Double(job.times.count)
      do {
        try await MotionFields.make(job.url, rotate: job.rotate, times: job.times) { p in progress?((before + p * share) / total) }
      } catch is CancellationError { throw CancellationError() } catch {
        throw RenderError(MotionBlurs.message(for: error, clip: job.clip))
      }
      guard MotionFields.ready(job.url, rotate: job.rotate, times: job.times) else { throw RenderError(MotionBlurs.failure(job.clip)) }
      done += share
    }
  }

  /// Whether any piece or overlay has Motion blur (nothing to work out ahead without one).
  var usesMotionBlur: Bool { doc.pieces.contains { MotionBlurs.drawn($0.motionBlur) } || doc.clipOverlays.contains { $0.valid && MotionBlurs.drawn($0.motionBlur) } }

  /// Whether [a, b) needs Motion blur's movement worked out still (the export's bar then shows that first).
  func motionBlurPending(from a: Double, to b: Double) -> Bool {
    guard usesMotionBlur else { return false }
    let fps = Double(doc.format.fps)
    var t = a
    while t < b - 0.0001 {
      for (_, o) in clipOverlayVideos(at: t) where MotionBlurs.drawn(o.motionBlur) {
        if let m = overlayMotionSource(o, at: t), !MotionFields.ready(m.url, rotate: m.rotate, times: [m.time]) { return true }
      }
      if let (p, st) = piece(at: t, under: true), MotionBlurs.drawn(p.motionBlur), let m = motionSource(p, at: st),
         !MotionFields.ready(m.url, rotate: m.rotate, times: [m.time]) { return true }
      t += 1 / fps
    }
    return false
  }

  /// The background treatment of the footage at timeline t: the piece's own Remove BG (with its source time), else
  /// its clip's. `clip` is the source being drawn (B-roll in a box, a held frame): a piece's own applies to its own
  /// footage on the main track only.
  func backgroundLook(at t: Double, clip: String?, main: Bool) -> (look: EditDocument.ClipBackground, time: Double?)? {
    if main, let (p, st) = piece(at: t), let look = p.background, clip == nil || clip == p.clip {
      return look.off == true ? nil : (look, st)
    }
    guard let clip, let look = doc.clipBackgrounds[clip], look.off != true else { return nil }
    return (look, nil)
  }

  /// Masks made ahead (Cutout.swift), by clip and kind, opened once.
  private var cutoutFiles: [String: [MaskFile]]?
  /// The mask made ahead for `clip`'s source time t, stretched over `frame`; nil when none covers t.
  public func cutoutMask(clip: String, kind: String, at t: Double, frame: CGRect, backwards: Bool = false) -> CIImage? {
    guard let f = cutoutFile(clip: clip, kind: kind, at: t), let m = f.image(at: t, backwards: backwards) else { return nil }
    return m.transformed(by: CGAffineTransform(scaleX: frame.width / m.extent.width, y: frame.height / m.extent.height)
      .concatenating(CGAffineTransform(translationX: frame.minX, y: frame.minY)))
  }

  /// The mask file made ahead of `kind` for `clip` that covers its source time t (the person effects read its share kept
  /// too: VideoEffectsPerson.swift).
  public func cutoutFile(clip: String, kind: String, at t: Double) -> MaskFile? {
    if cutoutFiles == nil {
      var files: [String: [MaskFile]] = [:]
      for (key, url) in media where key.hasPrefix("cutout:") {
        let parts = key.split(separator: ":", maxSplits: 3).map(String.init)
        // (a face track beside the masks is no mask: PersonFaces reads it)
        guard parts.count == 4, parts[2] != PersonFaces.kind, let f = try? MaskFile(url) else { continue }
        files[parts[1] + ":" + parts[2], default: []].append(f)
      }
      cutoutFiles = files
    }
    return cutoutFiles?[clip + ":" + kind]?.first(where: { $0.covers(t) })
  }

  /// Remove BG's brush strokes' tracks (Cutout.swift's StrokeTracker), by "clip:id", read once.
  private var strokeTracks: [String: StrokeTrack?] = [:]
  func strokeTrack(clip: String, id: String) -> StrokeTrack? {
    let key = clip + ":" + id
    if let t = strokeTracks[key] { return t }
    let t = media[Cutout.strokeKey(clip: clip, id: id)].flatMap(StrokeTrack.read)
    strokeTracks[key] = t
    return t
  }

  /// A piece's cut-out at source time t, drawn now (the mask made ahead, else this frame alone), refined by Auto removal's
  /// Feather, Expand and Invert (Cutout.refined), with its brush strokes over it.
  func pieceCutout(_ image: CIImage, clip: String, look: EditDocument.ClipBackground, at t: Double, backwards: Bool = false) -> CIImage? {
    // a photo doesn't change from frame to frame: its mask is worked out once, whatever the time (and for each size it's
    // drawn at: a photo piece is read at its full size, a photo overlay at up to 4096 on its long side)
    let key = photoFile(clip).map { _ in clip + "|" + ChunkedRender.json(look) + "|\(Int(image.extent.width))x\(Int(image.extent.height))" }
    if let key, let known = photoCutouts[key] { return known }
    // Custom removal alone: nothing kept but what's brushed; otherwise the strokes go over the cut-out
    let mask = Cutout.isCustom(look) ? Cutout.customMask(look, frame: image.extent, at: t) { strokeTrack(clip: clip, id: $0) }
      : pieceMask(image, clip: clip, look: look, at: t, backwards: backwards).map { m in Cutout.brushed(Cutout.refined(m, look), strokes: look.strokes, at: t) { strokeTrack(clip: clip, id: $0) } }
        ?? (photoFile(clip) != nil ? Cutout.customMask(look, frame: image.extent, at: t) { _ in nil } : nil)
    if let key { photoCutouts[key] = .some(mask) }
    return mask
  }
  private var photoCutouts: [String: CIImage?] = [:]
  /// Photos' strokes, drawn once (by clip, look and size).
  private var photoOutlines: [String: CIImage?] = [:]

  /// An overlay's picture (`image`, its clip's whole upright frame at source time `t`) cut out by its Remove BG, as a
  /// piece is (pieceCutout: its masks made ahead, Only people, its strokes): what's taken away is see-through, so the
  /// picture under the overlay shows there, and its Stroke (CutoutOutline) is drawn round what's kept, under it. On a
  /// video overlay, Auto removal with nothing standing out in front clears the frame (matching CutoutMaker's empty
  /// mask), respecting Invert and any Keep brush strokes; photo overlays where nothing stands out and unbrushed Custom
  /// removal leave the picture whole (matching preview).
  func overlayCutOut(_ image: CIImage, clip: String, look: EditDocument.ClipBackground, at t: Double) -> CIImage {
    let frame = image.extent
    let mask: CIImage
    if let found = pieceCutout(image, clip: clip, look: look, at: t) {
      mask = found
    } else if Cutout.isCustom(look) || photoFile(clip) != nil {
      return image
    } else {
      let empty = CIImage(color: .black).cropped(to: frame)
      mask = Cutout.brushed(Cutout.refined(empty, look), strokes: look.strokes, at: t) { strokeTrack(clip: clip, id: $0) }
    }
    var out = Cutout.decontaminate(image, mask: mask)
    if let o = look.outline {
      let photo = media[clip].map { MediaKind.of($0) == .photo } ?? false
      let key = photo ? clip + "|" + ChunkedRender.json(look) + "|\(Int(frame.width))x\(Int(frame.height))" : nil
      let drawn: CIImage?
      if let key, let known = photoOutlines[key] { drawn = known } else {
        drawn = CutoutOutline.drawn(o, mask: mask.cropped(to: frame), image: image.cropped(to: frame)).map { photo ? $0.insertingIntermediate(cache: true) : $0 }
        if let key { photoOutlines[key] = .some(drawn) }
      }
      if let drawn { out = out.composited(over: drawn) }
    }
    return out.cropped(to: frame)
  }

  /// A piece's mask at source time t: the one made ahead, else Apple's cut-out of this frame alone (Person only: times
  /// its person mask). HD falls back to Auto's.
  private func pieceMask(_ image: CIImage, clip: String, look: EditDocument.ClipBackground, at t: Double, backwards: Bool = false) -> CIImage? {
    let e = image.extent
    for kind in [Cutout.kind(look), Cutout.kind(hd: false, person: look.subject == "person")] {
      if let m = cutoutMask(clip: clip, kind: kind, at: t, frame: e, backwards: backwards) { return m }
    }
    if let provider = clipBackgroundMask { return provider(image) }
    guard let fg = foregroundMask(image) else { return nil }
    let base: CIImage
    if look.subject == "person" {
      guard let person = personMask(image) else { return nil }
      // where the person mask is sure (Cutout.personFrom…personTo)
      let sure = person.applyingFilter("CIColorMatrix", parameters: [
        "inputRVector": CIVector(x: 4, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 4, z: 0, w: 0),
        "inputBVector": CIVector(x: 0, y: 0, z: 4, w: 0), "inputBiasVector": CIVector(x: -2.4, y: -2.4, z: -2.4, w: 0)])
        .applyingFilter("CIColorClamp")
      base = fg.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: sure]).cropped(to: e)
    } else {
      base = fg
    }
    return base
  }

  /// In UI test runs, a stand-in for the cut-out: for `stillMask`.
  public func setTestMask(_ provider: @escaping (CIImage) -> CIImage?) { clipBackgroundMask = provider }

  /// A photo's cut-out for Remove BG (`look`'s Only people too): the mask, as big as the picture; nil when nothing stands out.
  public func stillMask(of image: CIImage, look: EditDocument.ClipBackground) -> CIImage? {
    pieceMask(image, clip: "", look: look, at: 0)
  }

  /// A photo cut out as its piece's Remove BG has it, as the render and the preview draw it (Only people, and the brush's
  /// strokes painted over it): the mask, stretched to the picture; nil when nothing stands out. Change BG's panel shows the
  /// photo this way, so what's placed is what's kept.
  /// `clip` and `t`: a video clip's frame at its source second `t`, its brush strokes moved by their tracks (`media`'s
  /// "stroke:<clip>:<id>", as the render reads them).
  public func stillCutoutMask(of image: CIImage, look: EditDocument.ClipBackground, clip: String = "", at t: Double = 0) -> CIImage? {
    // (its strokes moved by their tracks at that second, as the render paints them; a photo's stay where they're painted)
    let track: (String) -> StrokeTrack? = { clip.isEmpty ? nil : self.strokeTrack(clip: clip, id: $0) }
    if Cutout.isCustom(look) { return Cutout.customMask(look, frame: image.extent, at: t, track: track) }   // (nothing kept but what's brushed)
    guard let m = stillMask(of: image, look: look), m.extent.width > 0, m.extent.height > 0 else { return nil }
    let e = image.extent, me = m.extent
    let fit = m.transformed(by: CGAffineTransform(translationX: -me.minX, y: -me.minY)
      .concatenating(CGAffineTransform(scaleX: e.width / me.width, y: e.height / me.height))
      .concatenating(CGAffineTransform(translationX: e.minX, y: e.minY))).cropped(to: e)
    return Cutout.brushed(Cutout.refined(fit, look), strokes: look.strokes, at: t, track: track)   // (refined as the render's, pieceCutout)
  }

  /// Apple's cut-out of everything in front in one frame, the frame's size; nil when it finds nothing.
  func foregroundMask(_ img: CIImage) -> CIImage? {
    let e = img.extent
    let s = min(1, Cutout.side / max(e.width, e.height))
    let small = img.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY).concatenating(CGAffineTransform(scaleX: s, y: s)))
    let req = VNGenerateForegroundInstanceMaskRequest()
    let handler = VNImageRequestHandler(ciImage: small, options: [.ciContext: ctx])
    guard (try? handler.perform([req])) != nil, let r = req.results?.first,
          let pb = try? r.generateScaledMaskForImage(forInstances: r.allInstances, from: handler) else { return nil }
    let m = Cutout.holdingEdges(CIImage(cvPixelBuffer: pb))      // (Vision's mask fades at the frame's edges: Cutout.edgeFade)
    return m.transformed(by: CGAffineTransform(scaleX: e.width / m.extent.width, y: e.height / m.extent.height)
      .concatenating(CGAffineTransform(translationX: e.minX, y: e.minY))).cropped(to: e)
  }

  /// The selected source, still in its original coordinate space. Missing/empty person masks leave it intact.
  /// Photos are immutable within a renderer, so their segmentation is reused by repeated pieces and B-roll.
  func replacingBackground(_ image: CIImage, clip: String?, t: Double, main: Bool = true, cache: Bool = true) -> CIImage {
    guard let clip, let (look, sourceTime) = backgroundLook(at: t, clip: clip, main: main) else { return image }
    let photo = media[clip].map { MediaKind.of($0) == .photo } ?? false
    // a piece's Remove BG (its source time known) is the piece's own; the clip-wide one is the same on every use
    let own = sourceTime != nil
    if photo, !own, cache, let treated = treatedPhotos[clip] { return treated }
    let mask: CIImage?
    // (a reversed piece shows the frame ending at its source time: its mask made ahead is that frame's)
    if let sourceTime { mask = pieceCutout(image, clip: clip, look: look, at: sourceTime, backwards: main && piece(at: t)?.piece.reversed == true) }
    else if let provider = clipBackgroundMask { mask = provider(image) } else { mask = personMask(image, confirmPerson: true) }
    guard let mask else {
      if photo, !own, cache { treatedPhotos[clip] = image }
      return image
    }
    let frame = image.extent
    var background = ground(look.background, pattern: look.pattern, patternColor: look.patternColor,
                            footage: image, frame: frame, scale: frame.width / Double(doc.format.width), t: t)
    if let id = look.image {
      guard let picture = frameGrounds[id] else { return image } // prepareStills reports a missing dependency
      background = covering(picture, frame: frame)
    }
    // Stroke (CutoutOutline): round what's kept, over what goes behind, under the cut-out; a photo's drawn once
    if let o = look.outline {
      let key = photo ? clip + "|" + ChunkedRender.json(look) + "|\(Int(frame.width))x\(Int(frame.height))" : nil
      let drawn: CIImage?
      if let key, let known = photoOutlines[key] { drawn = known } else {
        drawn = CutoutOutline.drawn(o, mask: mask.cropped(to: frame), image: image.cropped(to: frame)).map { photo ? $0.insertingIntermediate(cache: true) : $0 }
        if let key { photoOutlines[key] = .some(drawn) }
      }
      if let drawn { background = drawn.composited(over: background) }
    }
    let result = Cutout.decontaminate(image, mask: mask).composited(over: background).cropped(to: frame)
    if photo, !own, cache { treatedPhotos[clip] = result }
    return result
  }

  /// The footage at t on the full frame: cropped and scaled, graded, with the camera move.
  public func footage(t: Double, base: CIImage, baseSize: CGSize, crop: EditDocument.Rect?, tilt: Double? = nil, scale k: Double, clip: String? = nil) -> CIImage {
    let W = Double(doc.format.width) * k, H = Double(doc.format.height) * k
    let frame = CGRect(x: 0, y: 0, width: W, height: H)
    let source = clip.map { id in (clip: id, time: t, crop: crop, tilt: tilt ?? 0) } ?? self.source(at: t)
    let selected = source.map { segmented($0.clip) || superResolved($0.clip) } ?? false
    // Motion blur first, on the clip's own upright footage
    // (read whole at the size it's shown at: the crop scaled down with it)
    let shrink = source.flatMap { s in shrinks[s.clip].flatMap { abs($0.scaled.width - baseSize.width) < 1 && abs($0.scaled.height - baseSize.height) < 1 ? $0 : nil } }
    var footage = base
    if let (p, st) = piece(at: t, under: clip != nil), clip == nil || clip == p.clip, MotionBlurs.drawn(p.motionBlur) {
      // (how much the frame shrinks on its way out: the output's width over the part shown)
      var box = (crop ?? p.crop)?.cg ?? Framing.centred(shrink?.native ?? baseSize, aspect: W / H)
      if let shrink { let f = shrink.scaled.width / shrink.native.width; box = CGRect(x: box.minX * f, y: box.minY * f, width: box.width * f, height: box.height * f) }
      footage = motionBlurred(base, piece: p, at: st, outputScale: box.width > 0 ? W / box.width : 1, shown: clip == nil ? shownFrameTime : shownSpeakerTime, main: clip == nil)
    }
    // Chroma key, on its own footage (the main track's, a speaker drawn over a B-roll too), before Remove BG
    // (an HDR save: keyed on the picture up to white, its highlights kept where the picture is kept)
    let keyed: CIImage
    if let (p, st) = piece(at: t, under: clip != nil), clip == nil || clip == p.clip, let chroma = p.chroma(atSource: st) { keyed = ChromaKey.applied(footage, chroma, hdr: hdrPicture) } else { keyed = footage }   // (its keyframes' sliders at this frame)
    let base = replacingBackground(keyed, clip: source?.clip, t: t, main: clip == nil)
    let turn = tilt ?? source?.tilt ?? 0
    // an Auto reframe moves the crop every frame (its footage comes whole: croppedComposition's `whole`)
    let following = reframed(at: t, under: clip != nil).flatMap { r in clip == nil || clip == pieceSource(at: t)?.clip ? r : nil }
    let wanted = following.map { EditDocument.Rect(AutoReframe.crop($0.reframe, at: $0.time, frame: baseSize, aspect: W / H)) }
      ?? crop ?? (selected || !Framing.plain(source?.crop?.cg, tilt: turn, frame.size) ? source?.crop : nil)
    var img: CIImage, shownOn = frame, superDone = false
    if baseSize == frame.size && !selected && following == nil && Framing.plain(wanted?.cg, tilt: turn, frame.size) {
      img = base                                        // already cropped and scaled by the decoder
    } else {
      let box = wanted?.cg ?? Framing.centred(baseSize, aspect: W / H)
      shownOn = Framing.shown(box, frame.size)
      if let shrink, following == nil {
        // read whole for Motion blur at the size it's shown at: its crop, scaled down with it, needs no more shrinking
        let nativeBox = wanted?.cg ?? Framing.centred(shrink.native, aspect: W / H), f = shrink.scaled.width / shrink.native.width
        let scaledBox = CGRect(x: nativeBox.minX * f, y: nativeBox.minY * f, width: nativeBox.width * f, height: nativeBox.height * f)
        shownOn = Framing.shown(scaledBox, frame.size)
        img = placed(base, upright: baseSize, crop: scaledBox, tilt: turn, in: frame.size)
      } else if let up = superScaled(base, size: baseSize, box: box, frame: frame, t: t, under: clip != nil) {
        // Super resolution's model: the frame made bigger with added detail, then framed as ever (its crop as many times bigger)
        let f = up.factor
        img = placed(up.image, upright: CGSize(width: baseSize.width * f, height: baseSize.height * f),
                     crop: CGRect(x: box.minX * f, y: box.minY * f, width: box.width * f, height: box.height * f), tilt: turn, in: frame.size)
        superDone = true
      } else {
        img = placed(base, upright: baseSize, crop: box, tilt: turn, in: frame.size)
      }
    }
    // the piece's Video quality (stabilized, flicker taken out, sharpened…) and its Transform, on its own footage only
    var placeSmeared = false
    if let (p, st) = piece(at: t, under: clip != nil), clip == nil || clip == p.clip {
      if let q = p.quality, !q.isEmpty { img = q.applied(img, at: st, frame: frame, scale: k, acrossFrames: acrossFrames, backwards: p.reversed, superResolved: superDone) }
      img = ShapeMasks.applied(img, p.mask(atSource: st), shownDown: shownOn, height: frame.height)   // its Mask, on the picture as framed (its keyframes' at this frame)
      let place = p.transform(atSource: st)
      img = Framing.apply(place, to: img, shown: shownOn, output: frame.size, scale: k)   // (its keyframes' at this frame)
      if MotionBlurs.hasDirectional(p.motionBlur) {
        let hasAlpha = p.background != nil || p.chroma != nil || p.mask != nil || !Framing.fills(wanted?.cg ?? Framing.centred(baseSize, aspect: W / H), frame.size) || (place.map { !$0.isEmpty } ?? false)
        img = MotionBlurs.directionalSmeared(img, p.motionBlur, canvas: frame, scale: k, clampEdges: !hasAlpha)
        placeSmeared = true
      }
      if MotionBlurs.drawn(p.motionBlur), MotionBlurs.hasKeyframedMove(p.keyframes) {
        let rate = (p.reversed ? -1.0 : 1.0) * MotionBlurs.rate(of: p, atSource: st)
        let r = MotionBlurs.transformSmeared(img, p.motionBlur, canvas: frame, fps: Double(doc.format.fps)) { dt in
          let stSample = min(p.out, max(p.in, st + rate * dt))
          return Framing.ciPlacement(p.transform(atSource: stSample), shown: shownOn, output: frame.size, scale: k)
        }
        img = r.image
        if r.smeared { placeSmeared = true }
      }
    }
    guard hasLook else { return img }
    if let g = grade(at: t) {
      img = graded(img, g, scale: k)
      // its Mask again over its look, so a glow doesn't spread into what the mask hides
      if !placeSmeared, let (p, st) = piece(at: t, under: clip != nil), clip == nil || clip == p.clip, p.mask != nil {
        img = upToWhite(img) { ShapeMasks.recut($0, p.mask(atSource: st), shownDown: shownOn, transform: p.transform(atSource: st), output: frame.size, scale: k) }
      }
    }
    if let b = doc.broll.last(where: { t >= $0.from && t < $0.to && !$0.boxed }), let z = b.zoom, !z.isEmpty {
      let s = LookMath.along(z, (t - b.from) / max(0.001, b.to - b.from), ease: "linear", rest: 1)
      img = img.clampedToExtent().transformed(by: CGAffineTransform(translationX: -W / 2, y: -H / 2).concatenating(CGAffineTransform(scaleX: s, y: s))
        .concatenating(CGAffineTransform(translationX: W / 2, y: H / 2))).cropped(to: frame)
    }
    return moved(img, t: t, frame: frame)
  }

  /// A piece's picture at t laid on `ground` (what's behind it): its In and Out, or its Combo, moving it, and its
  /// Opacity fading it (`Framing.laid`).
  func onFrame(_ picture: CIImage, t: Double, frame: CGRect, over ground: CIImage) -> CIImage {
    guard let (p, st) = piece(at: t) else { return picture.composited(over: ground) }
    let at = p.timeline(of: st)
    // its velocity effect's look on the beat (Velocity), before it moves in or out
    let looked = p.velocity.map { v in
      upToWhite(picture) { Velocity.applied($0, v, at: Velocity.moment(v, piece: p, at: at, sourceTime: st), scale: frame.width / 1080) }
    } ?? picture
    let moved = ClipAnimations.state(enter: p.enter, exit: p.exit, combo: p.combo, at: at, length: p.length)
    var placed = moved.map { ClipAnimations.applied(looked, $0, output: frame.size) } ?? looked
    // a named In preset (Rose puff, Tape frame…): its video effect drawn on the clip's picture over the In, from the clip's
    // start, so the same frame draws the same in the preview, a single frame, a save and a chunk
    if let pre = ClipAnimations.presetIn(enter: p.enter, exit: p.exit, combo: p.combo, at: at, length: p.length) {
      placed = presetDrawn(placed, kind: pre.kind, elapsed: pre.elapsed, dur: pre.dur, frame: frame, scale: frame.width / Double(max(1, doc.format.width)))
    }
    return Framing.laid(fade(placed, p.opacity(atSource: st) ?? 1), at: moved?.opacity ?? 1, over: ground)
  }

  /// A clip's named In preset `elapsed` seconds into it: its video effect over the whole frame with the clip's picture
  /// in it (what's round the picture clear), on the clip's own clock (the effect from 0 to `dur`), so it draws the same
  /// wherever the clip sits on the timeline; `scale` the frame's width over the edit's. The editor's preview draws it
  /// with this too.
  public func presetDrawn(_ picture: CIImage, kind: String, elapsed: Double, dur: Double, frame: CGRect, scale k: Double) -> CIImage {
    let fx = EditDocument.CreatorEffect(kind: kind, from: 0, to: max(0.01, dur), id: "clip-in-" + kind)
    let whole = picture.cropped(to: frame).composited(over: CIImage(color: .clear).cropped(to: frame))
    return videoEffect(fx, on: whole, t: elapsed, scale: k).cropped(to: frame)
  }

  /// An overlay's named In preset `elapsed` seconds into it, on the overlay's own picture (the part it shows with its
  /// look and Mask, before it's sized, turned and placed): the clip's (`presetDrawn`) with the picture's box as the
  /// frame, so it plays inside the overlay as an effect on the overlay alone does, held inside its box and sized as
  /// that is (the picture's width over the edit's, `editWidth`). The editor's preview draws it with this too.
  public func overlayPresetDrawn(_ pic: CIImage, kind: String, elapsed: Double, dur: Double, editWidth: Double) -> CIImage {
    let box = pic.extent
    guard box.width >= 1, box.height >= 1, !box.isInfinite else { return pic }
    let atOrigin = pic.transformed(by: CGAffineTransform(translationX: -box.minX, y: -box.minY))
    let drawn = presetDrawn(atOrigin, kind: kind, elapsed: elapsed, dur: dur, frame: CGRect(origin: .zero, size: box.size), scale: box.width / max(1, editWidth))
    // (held inside its box: a crop alone lets some openings, drawn by our own kernels or set opaque, run out over the
    // main video once it's laid, as an effect on the overlay alone did: Framing.heldInside)
    return Framing.heldInside(drawn.transformed(by: CGAffineTransform(translationX: box.minX, y: box.minY)), box)
  }

  /// What shows round the piece under t, as big as the frame: its Background (a colour, a photo, or `source` blurred); nil
  /// for the edit's own.
  func pieceGround(at t: Double, source: CIImage?, frame: CGRect, scale k: Double) -> CIImage? {
    guard let (p, _) = piece(at: t), let g = p.ground, g.off != true else { return nil }
    if let id = g.image { return frameGrounds[id].map { covering($0, frame: frame) } }
    guard g.background != nil else { return nil }
    return ground(g.background, pattern: g.pattern, patternColor: g.patternColor, footage: source.map { covering($0, frame: frame) }, frame: frame, scale: k, t: t, blur: g.blur)
  }

  /// Whether a clip is read whole only because of Motion blur (nothing else needs its whole frame).
  func blurredOnly(_ clip: String) -> Bool {
    doc.pieces.contains { $0.clip == clip && MotionBlurs.drawn($0.motionBlur) } && doc.clipBackgrounds[clip] == nil
      && !doc.pieces.contains { $0.clip == clip && ($0.background != nil || $0.ground?.background == "blur") } && !superResolved(clip)
  }

  /// Whether a clip on the main track is read at its own size for Super resolution's model (SuperScaler): a video whose
  /// pieces use Super resolution, in a save that will use the model on it (`prepareSuperResolution` decides, before
  /// the save reads anything: the model is on the device, the save isn't HDR, and the clip is small enough for the model
  /// and has room to grow). Its crop is then applied in Core Image, as a cut-out clip's is (`whole` in
  /// croppedComposition), so the model gets the frame as filmed; a frame where it isn't used after all (not shown
  /// bigger) is framed from that as ever. Everywhere else the decoder crops and scales it, as before.
  func superResolved(_ clip: String) -> Bool { superClips.contains(clip) }

  /// Super resolution's model on a piece's footage frame (`base`, `size` as filmed, upright), in a save: the frame made
  /// up to four times bigger with the model's detail, kept at most 2K or 4K across its longer side, and how much bigger
  /// that is. Nil where it isn't used: not saving, an HDR save, no Super resolution, its part shown (`box`) not shown
  /// bigger than filmed on `frame`, a picture that may be see-through (a Chroma key or Remove BG: the model makes every
  /// pixel solid), the model not there or failing (Super resolution's sharpening then stands in).
  func superScaled(_ base: CIImage, size: CGSize, box: CGRect, frame: CGRect, t: Double, under: Bool) -> (image: CIImage, factor: Double)? {
    guard drawing > 0, !hdrPicture, let (p, st) = piece(at: t, under: under), let level = p.quality?.superRes, level > 0,
          superResolved(p.clip), p.chroma(atSource: st) == nil, p.background == nil, doc.clipBackgrounds[p.clip] == nil,
          SuperScaler.wanted(shown: box.size, onto: Framing.shown(box, frame.size).width, level: level, whole: size)
    else { return nil }
    // (the factor the scaler offers this size that best fits how much bigger it's shown, within the 2K/4K size)
    let shownWidth = Framing.shown(box, frame.size).width
    let need = min(shownWidth / box.width, SuperScaler.longest(level) / max(size.width, size.height))
    guard let factor = SuperScaler.pick(enlargement: need, offered: SuperScaler.offered(size)) else { return nil }
    let key = "\(Int(size.width))x\(Int(size.height))@\(factor)"
    guard !superFailed.contains(key) else { return nil }
    if superScalers[key] == nil {
      guard let made = SuperScaler(size: size, video: true, factor: factor, context: ctx) else { superFailed.insert(key); return nil }
      // (two sizes kept at most, the speaker's and a B-roll's say: each holds its buffers, so a save with clips of many
      // sizes lets the ones it's done with go, once the new one is made)
      if superScalers.count >= 2 { superScalers.removeAll() }
      superScalers[key] = made
    }
    guard let scaler = superScalers[key] else { return nil }
    guard let big = scaler.scaled(base.cropped(to: CGRect(origin: .zero, size: size))) else {
      if scaler.broken { superFailed.insert(key) }       // (the scaler failed: not asked again; a missing buffer, this frame only)
      return nil
    }
    superFramesDrawn += 1
    return Self.superKept(big, size: size, level: level, made: scaler.made)
  }

  /// The scaler's picture of footage `size` (`made` times bigger), brought down to Super resolution's 2K or 4K where
  /// that's smaller.
  static func superKept(_ big: CIImage, size: CGSize, level: Int, made: Double = Double(SuperScaler.factor)) -> (image: CIImage, factor: Double) {
    let f = SuperScaler.scale(for: size, level: level, made: made), n = made
    guard f < n - 0.001 else { return (big, n) }
    // (clamped first, so the edge pixels stay solid)
    let kept = big.clampedToExtent().applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: f / n, kCIInputAspectRatioKey: 1])
    return (kept.cropped(to: CGRect(x: 0, y: 0, width: size.width * f, height: size.height * f)), f)
  }

  /// A photo piece's still through Super resolution's model (its picture mode), once per still; nil where it isn't used
  /// (as for a clip, and a photo that has see-through parts: a cut-out PNG).
  func superStill(_ i: Int, _ p: EditDocument.Piece, base: CIImage, size: CGSize, box: CGRect, frame: CGRect) -> (image: CIImage, factor: Double)? {
    guard drawing > 0, superModels.image, !hdrPicture, let level = p.quality?.superRes, level > 0, p.background == nil, doc.clipBackgrounds[p.clip] == nil,
          SuperScaler.wanted(shown: box.size, onto: Framing.shown(box, frame.size).width, level: level, whole: size) else { return nil }
    if let known = superStills[i] { return known }
    let seeThrough = media[p.clip].flatMap { CGImageSourceCreateWithURL($0 as CFURL, nil) }
      .flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] }?[kCGImagePropertyHasAlpha] as? Bool ?? false
    let made = seeThrough ? nil : SuperScaler(size: size, video: false, context: ctx)?.scaled(base.cropped(to: CGRect(origin: .zero, size: size)))
      .map { Self.superKept($0.insertingIntermediate(cache: true), size: size, level: level) }
    superStills[i] = .some(made)
    return made
  }

  /// Before a save reads its first frame: whether the save uses a super resolution scaler, and on which clips
  /// (`superClips`, `superModels`): a clip the low-latency scaler takes, one of whose pieces with Super resolution is
  /// shown at least 1.2 times bigger than filmed on this save's frame (`k`: its scale from the edit's); photos once the
  /// system has the photo model, downloaded first if it hasn't (from Apple, once; waited for up to 90 s, once a
  /// renderer, after which the sharpening stands in; `download` false: not asked, for the estimate).
  func prepareSuperResolution(scale k: Double, download: Bool = true) async {
    // (worked out apart and set at the end, so nothing reads a half-made answer)
    var clips: Set<String> = [], models = (video: false, image: false)
    defer { superClips = clips; superModels = models }
    guard !savingHDR else { return }
    let used = doc.pieces.filter { ($0.quality?.superRes ?? 0) > 0 }
    guard !used.isEmpty else { return }
    let isPhoto = { (clip: String) in self.media[clip].map { MediaKind.of($0) == .photo } ?? false }
    let videos = Set(used.map(\.clip).filter { media[$0] != nil && !isPhoto($0) }), photos = used.contains { isPhoto($0.clip) }
    if photos {
      let first = download && !superDownloadTried
      if first { superDownloadTried = true }
      models.image = first ? await SuperScaler.preparePhotoModel() : SuperScaler.photoModelReady
    }
    let frame = CGSize(width: Double(doc.format.width) * k, height: Double(doc.format.height) * k)
    for clip in videos.sorted() {
      // (the clip as filmed and upright, a size the scaler takes, and a piece shown at least 1.2 times bigger with room
      // to grow that much at its level)
      guard let size = try? await composition(clip).renderSize, SuperScaler.available(size, video: true) else { continue }
      let shownBigger = used.contains { p in
        guard p.clip == clip, let level = p.quality?.superRes else { return false }
        let box = Self.superBox(p, size: size, frame: frame, photo: false)
        return SuperScaler.wanted(shown: box.size, onto: Framing.shown(box, frame).width, level: level, whole: size)
      }
      if shownBigger { clips.insert(clip) }
    }
    models.video = !clips.isEmpty
  }

  /// The part of a piece's upright picture (`size`) it shows on `frame`, as `footage` places it, for deciding whether
  /// it's shown bigger than filmed: its Auto reframe's crop (at its start: the reframe moves the box, not its size),
  /// else its crop, else the centred crop of the frame's shape; a photo with none, whole.
  static func superBox(_ p: EditDocument.Piece, size: CGSize, frame: CGSize, photo: Bool) -> CGRect {
    let aspect = frame.width / max(1, frame.height)
    if let r = p.reframe, !photo { return AutoReframe.crop(r, at: p.in, frame: size, aspect: aspect) }
    return p.crop?.cg ?? (photo ? CGRect(origin: .zero, size: size) : Framing.centred(size, aspect: aspect))
  }

  /// What Super resolution's scalers add to saving `doc` at `scale` and `fps` on this device, timed on it (each clip
  /// size's scaler run on a plain frame), for the question before a save: about how many seconds, over how many frames,
  /// and whether the photo model still has to download. nil when the save wouldn't use a scaler (no Super resolution,
  /// nothing shown bigger than filmed, no scaler here: then it costs nothing more than before).
  public static func superResolutionCost(_ doc: EditDocument, media: [String: URL], scale k: Double, fps: Int, hdr: Bool = false) async -> SuperResolutionCost? {
    let used = doc.pieces.filter { ($0.quality?.superRes ?? 0) > 0 }
    guard !used.isEmpty else { return nil }
    let r = Renderer(doc, media: media)
    // (an HDR save uses no scaler)
    if hdr { var o = RenderOptions(); o.hdr = true; if await r.savesHDR(o) { return nil } }
    await r.prepareSuperResolution(scale: k, download: false)
    var seconds = 0.0, frames = 0, photos = 0
    let frame = CGSize(width: Double(doc.format.width) * k, height: Double(doc.format.height) * k)
    // each piece as the save decides it (superScaled, superStill): shown bigger, nothing see-through, a scaler for it
    for p in used where p.background == nil && doc.clipBackgrounds[p.clip] == nil && p.chroma == nil {
      guard let level = p.quality?.superRes, let url = media[p.clip] else { continue }
      let photo = MediaKind.of(url) == .photo
      let size: CGSize
      if photo { guard r.superModels.image, let s = PhotoLoader.size(url) else { continue }; size = s }
      else { guard r.superClips.contains(p.clip), let s = try? await r.composition(p.clip).renderSize else { continue }; size = s }
      let box = Self.superBox(p, size: size, frame: frame, photo: photo)
      let shown = Framing.shown(box, frame).width
      guard SuperScaler.wanted(shown: box.size, onto: shown, level: level, whole: size) else { continue }
      if photo {
        let seeThrough = CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] }?[kCGImagePropertyHasAlpha] as? Bool ?? false
        guard !seeThrough, SuperScaler.fits(size, video: false), let each = SuperScaler.secondsAFrame(size, video: false, context: r.ctx) else { continue }
        photos += 1; seconds += each
      } else {
        let need = min(shown / box.width, SuperScaler.longest(level) / max(size.width, size.height))
        guard let factor = SuperScaler.pick(enlargement: need, offered: SuperScaler.offered(size)),
              let each = SuperScaler.secondsAFrame(size, video: true, factor: factor, context: r.ctx) else { continue }
        let n = Int((p.length * Double(fps)).rounded(.up))
        // (the frame read at its own size and placed in Core Image as well: about half as much again, measured on an M4)
        frames += n; seconds += Double(n) * each * 1.5
      }
    }
    let download = used.contains { media[$0.clip].map { MediaKind.of($0) == .photo } ?? false } && SuperScaler.photoModelSupported && !SuperScaler.photoModelReady
    guard frames > 0 || photos > 0 || download else { return nil }
    return SuperResolutionCost(seconds: seconds, frames: frames, photos: photos, download: download)
  }


  /// The main track's piece at timeline time `t`, as a failure names it (its index in `pieces`).
  func pieceItem(at t: Double, clip: String? = nil) -> RenderFailure.Item? {
    RenderFailure.pieceIndex(doc, at: t).map { .init(kind: "piece", index: $0, clip: doc.pieces[$0].clip) } ?? clip.map { .init(kind: "piece", clip: $0) }
  }

  /// A footage reader about to open: what it's for and its file, so a failure opening it says so.
  func markReading(_ clip: String, file: String, layer: Int?, at t: Double) {
    mark.source = media[file] ?? media[clip]
    if layer == nil || layer == -1 { mark.drawing = pieceItem(at: t, clip: clip) }
    else if let l = layer, l == Self.partnerLayer { mark.drawing = .init(kind: "transition", clip: clip) }
    else if let l = layer, l >= Self.clipOverlayLayer(0) { mark.drawing = .init(kind: "clipOverlay", index: l - Self.clipOverlayLayer(0), clip: clip) }
    else if let l = layer { mark.drawing = .init(kind: "broll", index: l, clip: clip) }
  }

  /// An upright picture placed on the frame as Framing says (turned, fitted with bars), in Core Image's y-up pixels.
  func placed(_ base: CIImage, upright size: CGSize, crop c: CGRect, tilt: Double, in output: CGSize) -> CIImage {
    let place = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: size.height)
      .concatenating(Framing.transform(c, tilt: tilt, output))
      .concatenating(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: output.height))
    let shown = Framing.shown(c, output)
    return base.transformed(by: place).cropped(to: CGRect(x: shown.minX, y: output.height - shown.maxY, width: shown.width, height: shown.height))
  }

  /// Loads the outgoing shot's last frame for each blending transition whose second half overlaps [a, b): drawn after
  /// the cut where the outgoing shot's own picture can't be had.
  func prepareTransitions(from a: Double, to b: Double, scale k: Double) async throws {
    let eps = 1.0 / Double(doc.format.fps)
    try await preparePartners(from: a, to: b)
    for (i, tr) in doc.transitions.enumerated() where Self.blending(tr.kind) && outgoing[i] == nil
      && tr.at + Self.halfWindow(tr) > a && tr.at < b {
      let tp = tr.at - eps
      guard tp >= 0 else { continue }
      var img: CIImage, groundSource: CIImage?, framed = false
      if let fi = activeFreeze(at: tp) {
        // Photo pieces are resolved into freezes. Preserve the actual fit, camera and highlights
        // instead of treating the file as cropped video footage (or silently cutting past it).
        img = try frozen(fi, t: tp, scale: k)
      } else {
        guard let s = source(at: tp) else { continue }
        // A frame past the clip's end (B-roll that runs out) or one that can't be read: cut.
        // (a reversed piece's last frame from its copy, as its frames were read: `reading`)
        let r = reading(clip: s.clip, time: s.time, piece: piece(at: tp)?.piece)
        let read: CGImage? = r.file == s.clip
          ? try? await stillFrame(clip: s.clip, t: min(s.time, max(0, (try? await asset(s.clip).load(.duration).seconds).map { $0 - 0.05 } ?? s.time)))
          : try? delivered(try await buffer(clip: r.file, at: r.time, composition: try await composition(s.clip, file: r.file)))
        guard let cg = read else { continue }
        // (an HDR save: an HDR clip's frame as its footage is read, brighter than white kept, or a cross-fade would dip
        // through its tone-mapped picture on the way out of a highlight)
        var shot = CIImage(cgImage: cg)
        if savingHDR, await transfer(s.clip) != nil,
           let kept = try? await buffer(clip: r.file, at: r.file == s.clip ? min(s.time, max(0, (try? await asset(s.clip).load(.duration).seconds).map { $0 - 0.05 } ?? s.time)) : r.time,
                                        composition: try await composition(s.clip, file: r.file), hdr: true) { shot = kept }
        groundSource = shot
        img = footage(t: tp, base: shot, baseSize: CGSize(width: cg.width, height: cg.height), crop: s.crop, scale: k)
        // As it was on screen: in its speaker frame, if it had one (its Opacity and Background under the frame, as compose has them).
        if doc.frames.contains(where: { tp >= $0.from && tp < $0.to }) {
          let frame = CGRect(x: 0, y: 0, width: Double(doc.format.width) * k, height: Double(doc.format.height) * k)
          let behind = pieceGround(at: tp, source: groundSource, frame: frame, scale: k) ?? colorLayer(LookMath.color(doc.background) ?? .black, frame)
          img = framedSpeaker(onFrame(img, t: tp, frame: frame, over: behind).cropped(to: frame), t: tp, frame: frame, scale: k)
          framed = true
        }
      }
      // render it once: it's shown for the whole transition
      // A zoomed still can extend outside the canvas; caching that extent would shift its origin.
      let frame = CGRect(x: 0, y: 0, width: Double(doc.format.width) * k, height: Double(doc.format.height) * k)
      // Match compose's opaque canvas. Otherwise a cutout PNG loses its background at the cut
      // and the video encoder turns those transparent pixels black during the dissolve.
      let background = pieceGround(at: tp, source: activeFreeze(at: tp).flatMap { doc.freezes[$0].piece == true ? stills[$0]?.img : nil } ?? groundSource,
                                   frame: frame, scale: k)
        ?? (LookMath.color(doc.background).map { CIImage(color: $0) } ?? CIImage(color: .black)).cropped(to: frame)
      img = framed ? img.composited(over: background) : onFrame(img, t: tp, frame: frame, over: background)
      // (kept as drawn; in an HDR save at a depth that holds what's brighter than white, or a cross-fade would dip
      // through ordinary white on its way out of a highlight)
      if let done = savingHDR ? ctx.createCGImage(img, from: frame, format: .RGBAh, colorSpace: PictureColor.working) : ctx.createCGImage(img, from: frame) {
        outgoing[i] = CIImage(cgImage: done)
      }
    }
  }

  /// Text `i` drawn over `img` at `t`, at scale `k` of the edit's size.
  func drawnText(_ i: Int, over img: CIImage, t: Double, scale k: Double, still: Bool = false) -> CIImage {
    let W = Double(doc.format.width) * k
    let H = Double(doc.format.height) * k
    let frame = CGRect(x: 0, y: 0, width: W, height: H)
    var img = img
    // Where its keyframes have it now: drawn at its own top and moved down by the difference (its picture keeps its
    // top), at its keyframes' size (a new size, a new picture), sideways, turned and faded as they say
    let whole = doc.texts[i], shown = whole.shown(at: t), sized = shown.size != whole.size, down = shown.top - whole.top
    // (wrapped to the frame before it moves, so a letter-by-letter move has the lines that are drawn: Graphics.fitted,
    // which also moves a wrapped block up to grow about its middle)
    let fit = Graphics.fitted(shown, frameW: Int(W), scale: k)
    var own = fit
    own.top = whole.top + (fit.top - shown.top)
    guard var f = still ? Optional(TextFrame.still) : TextAnimations.frame(own, at: t, frameHeight: H / k) else { return img }
    f.dy += down
    var b = own
    let r: Graphics.Raster
    // In an HDR save a glow is drawn brighter than white, so it lights bright footage as it does ordinary
    // footage; the letters keep their own colours, at ordinary white
    let glowLight = hdrPicture ? Graphics.hdrGlowLight : 1
    if glowLight != textsGlowLight {                  // (pictures kept from the other way let go)
      texts.removeAll(); movingTexts.removeAll(); textInFont.removeAll(); textAtSize.removeAll(); textAtSizeStep.removeAll()
      textsGlowLight = glowLight
    }
    // a moving look's step at this moment (Cover.Look.move; 0 for one that doesn't move): each step drawn once and kept
    let step = b.look == nil ? 0 : b.resolvedLook.step(at: t - whole.from)
    // a text bigger than the frame's own (past Graphics.wholeUpTo, or zoomed wider than the frame with wrapSize):
    // only the part on screen drawn, each frame (its place moves it), not kept
    let windowed = Graphics.needsWindow(b, frameW: Int(W), scale: k)
    if windowed {
      if let font = f.font { b.font = font }
      let words = Graphics.textBounds(b, frameW: Int(W), scale: k)
      let window = Graphics.textWindow(frame: frame, centre: CGPoint(x: words.midX, y: words.midY), dx: ((b.x ?? 0) + f.dx) * k, dy: f.dy * k,
                                       turn: (b.rotate ?? 0) + f.rotate, scaleX: f.scale * f.squashX, scaleY: f.scale)
        // (with room for what's drawn over the picture afterwards: a blur, a glow, an effect)
        .insetBy(dx: -Graphics.effectReach(f, size: b.size, scale: k, lookEffect: b.look?.fx.map { TextAnimationEffects.lookEffects.contains($0) } ?? false),
                 dy: -Graphics.effectReach(f, size: b.size, scale: k, lookEffect: b.look?.fx.map { TextAnimationEffects.lookEffects.contains($0) } ?? false))
      guard let made = Graphics.textBlock(b, frameW: Int(W), scale: k, step: step, glowLight: glowLight, window: window) else { return img }
      r = made
    } else if let font = f.font {                            // Font change: drawn in another font for now (each kept, at its size now)
      b.font = font
      let key = "\(i)|\(font)|\(step)"
      if textInFont[key]?.size != own.size, let made = Graphics.textBlock(b, frameW: Int(W), scale: k, step: step, glowLight: glowLight) { textInFont[key] = (own.size, made) }
      guard let made = textInFont[key], made.size == own.size else { return img }
      r = made.raster
    } else if sized {                                // keyframed to another size: drawn at that size, as the preview does
      if textAtSize[i]?.size != own.size || textAtSizeStep[i] != step, let made = Graphics.textBlock(b, frameW: Int(W), scale: k, step: step, glowLight: glowLight) {
        textAtSize[i] = (own.size, made); textAtSizeStep[i] = step
      }
      guard let made = textAtSize[i], made.size == own.size else { return img }
      r = made.raster
    } else if b.look != nil, b.resolvedLook.move != nil {
      if movingTexts["\(i)|\(step)"] == nil { movingTexts["\(i)|\(step)"] = Graphics.textBlock(b, frameW: Int(W), scale: k, step: step, glowLight: glowLight) }
      guard let made = movingTexts["\(i)|\(step)"] else { return img }
      r = made
    } else {
      if texts[i] == nil { texts[i] = Graphics.textBlock(b, frameW: Int(W), scale: k, glowLight: glowLight) }
      guard let made = texts[i] else { return img }
      r = made
    }
    // (a picture drawn smaller than the frame's pixels, its window too big: shown enlarged to its size, Raster.scale)
    let h = Double(r.image.height) / r.scale
    var layer = r.scale == 1 ? CIImage(cgImage: r.image) : CIImage(cgImage: r.image).transformed(by: CGAffineTransform(scaleX: 1 / r.scale, y: 1 / r.scale))
    let words = Graphics.textBounds(b, frameW: Int(W), scale: k)
    let c = CGPoint(x: words.midX - r.origin.x, y: h - (words.midY - r.origin.y))
    // (a keyframed size or a picture drawn only where it's on screen: its letters cut anew from this frame's picture)
    let fresh = sized || windowed
    if let poses = f.letters {                        // letter by letter: each letter's piece of the picture moved on its own
      // (at a keyframed size: cut anew from this frame's picture, not kept)
      let cutCells = { Graphics.letterCells(b, frameW: Int(W), scale: k, origin: r.origin, size: CGSize(width: r.image.width, height: r.image.height)) }
      if !fresh, textLetters[i] == nil, f.font == nil {        // (cut from its own font's picture only)
        textLetters[i] = .some(cutCells())
      }
      let mean = poses.map(\.opacity).reduce(0, +) / Double(max(1, poses.count))
      let letterCells = b.size * k > Graphics.wholeUpTo * k ? nil : fresh ? (f.font == nil ? Optional(cutCells()) : nil) : textLetters[i]
      // (not a text past Graphics.wholeUpTo: its picture is only the part on screen, its letters' rest places off it; it
      // fades as a whole, as the preview shows it)
      if b.size * k <= Graphics.wholeUpTo * k, let cells = letterCells ?? nil, cells.count == poses.count, f.font == nil {   // (cut for its own font)
        if Graphics.labelled(b), b.size * k <= Graphics.wholeUpTo * k {   // a label: its shape stays whole, fading as its letters do on average
          let cutParts = { Graphics.textBlock(b, frameW: Int(W), scale: k, part: .shape).flatMap { shape in
            Graphics.textBlock(b, frameW: Int(W), scale: k, part: .words).map { (shape: CIImage(cgImage: shape.image), words: CIImage(cgImage: $0.image)) } } }
          if !fresh, textParts[i] == nil { textParts[i] = .some(cutParts()) }
          if let parts = fresh ? cutParts() : textParts[i] ?? nil {
            layer = Self.lettered(parts.words, cells: cells, poses: poses, scale: k, centre: c).composited(over: Framing.faded(parts.shape, mean))
          } else { layer = Self.lettered(layer, cells: cells, poses: poses, scale: k, centre: c) }
        } else { layer = Self.lettered(layer, cells: cells, poses: poses, scale: k, centre: c) }
      } else { f.opacity *= mean }                    // (a curved text: faded as a whole)
    }
    // a moving look's flames, fire or flickering glow, drawn anew each frame (Cover.Look.fx), before a type-on or a wipe
    // cuts what's shown, as the editor's preview draws it and then masks it
    if let kind = b.look?.fx, TextAnimationEffects.lookEffects.contains(kind) {
      let up = CGRect(x: words.minX - r.origin.x, y: h - (words.maxY - r.origin.y), width: words.width, height: words.height)
      layer = TextAnimationEffects.applyLook(kind, to: layer, words: up, size: b.size, scale: k, seconds: t - whole.from, seed: TextAnimationEffects.seed(own))
    }
    if let n = f.typed {                              // a type-on: the letters out so far, whole, a line after a line
      let picture = layer
      layer = Graphics.typedRects(b, frameW: Int(W), scale: k, letters: n).reduce(CIImage.empty()) { shown, q in
        picture.cropped(to: CGRect(x: q.minX - r.origin.x, y: h - (q.maxY - r.origin.y), width: q.width, height: q.height)).composited(over: shown)
      }
    } else if f.reveal < 1 {                          // a wipe: the words shown so far (left to right, or right to left for Wipe Left)
      if f.revealFromRight {
        let left = words.maxX - r.origin.x - words.width * f.reveal
        layer = layer.cropped(to: CGRect(x: left, y: -100_000, width: 200_000, height: 200_000))
      } else {
        // (as far up, down and left as letters moving on their own may have gone)
        let right = words.minX - r.origin.x + words.width * f.reveal
        layer = layer.cropped(to: CGRect(x: -100_000, y: -100_000, width: 100_000 + max(0, right), height: 200_000))
      }
    }
    let cursorBox = f.cursor.map { $0.box(words: words, unit: TextCursor.letterHeight * b.size * k) }
    if let cur = f.cursor, cur.wipes, let box = cursorBox {
      layer = layer.cropped(to: CGRect(x: -100_000, y: -100_000, width: 100_000 + max(0, box.midX - r.origin.x), height: 200_000))
    }
    let wordsUp = CGRect(x: words.minX - r.origin.x, y: h - (words.maxY - r.origin.y), width: words.width, height: words.height)
    if f.treated { layer = Self.treated(layer, f, words: wordsUp, scale: k) }   // a named preset's tint, grey, blocks, shine or glow
    // an effect one's particles, fire, electricity, glitch or bend (the same as the editor's preview draws)
    // (with where the frame is in the text's picture, before it's turned or sized, for an effect that fills the frame:
    // Wisp's swell)
    if let fx = f.fx {
      let frameInPicture = CGRect(x: -(r.origin.x + ((b.x ?? 0) + f.dx) * k), y: -(H - (r.origin.y + f.dy * k) - h), width: W, height: H)
      layer = TextAnimationEffects.apply(fx, to: layer, words: wordsUp, size: b.size, scale: k, seed: TextAnimationEffects.seed(own), canvas: frameInPicture)
    }
    // its cursor over the words, after their tint, glow or effect as the editor's preview draws it (TimelineText): a
    // yellow rounded box, then blurred, turned, sized and placed with them
    if let cur = f.cursor, let box = cursorBox {
      let up = CGRect(x: box.minX - r.origin.x, y: h - (box.maxY - r.origin.y), width: box.width, height: box.height)
      let colour = CIColor(red: TextCursor.colour.r, green: TextCursor.colour.g, blue: TextCursor.colour.b, alpha: max(0, min(1, cur.opacity)))
      if let dot = CIFilter(name: "CIRoundedRectangleGenerator", parameters: ["inputExtent": CIVector(cgRect: up), "inputRadius": min(up.width, up.height) / 2,
                                                                              "inputColor": colour])?.outputImage {
        layer = dot.composited(over: layer)
      }
    }
    if f.blur > 0 { layer = layer.clampedToExtent().applyingGaussianBlur(sigma: f.blur * k).cropped(to: layer.extent.insetBy(dx: -f.blur * k * 3, dy: -f.blur * k * 3)) }
    let turn = (b.rotate ?? 0) + f.rotate
    if turn != 0 || f.scale != 1 || f.squashX != 1 {  // about the words' middle: clockwise on screen is negative here
      layer = layer.transformed(by: CGAffineTransform(translationX: c.x, y: c.y).rotated(by: -turn * .pi / 180).scaledBy(x: f.scale * f.squashX, y: f.scale).translatedBy(x: -c.x, y: -c.y))
    }
    layer = layer.transformed(by: CGAffineTransform(translationX: r.origin.x + ((b.x ?? 0) + f.dx) * k, y: H - (r.origin.y + f.dy * k) - h))
    // (letters fading one by one are mixed as the editor shows them: in the stored values)
    let strength = f.opacity * (b.opacity ?? 1)
    if let blend = b.blend.flatMap(EditDocument.OverlayBlend.init(rawValue:)) {
      let frame = CGRect(x: 0, y: 0, width: W, height: H)
      img = upToWhite(img) { under in
        Framing.faded(layer, strength).applyingFilter("CILinearToSRGBToneCurve")
          .applyingFilter(blend.filter, parameters: [kCIInputBackgroundImageKey: under.applyingFilter("CILinearToSRGBToneCurve")])
          .applyingFilter("CISRGBToneCurveToLinear").cropped(to: frame)
      }
    } else {
      img = Framing.laid(layer, at: strength, over: img, gamma: f.letters?.contains { $0.opacity < 0.999 } ?? false)
    }
    return img
  }

  /// Sticker `k` drawn over `img` at `t`, at scale `zoom` of the edit's size (compose's, and the editor's preview's).
  func drawnSticker(_ k: Int, over img: CIImage, t: Double, scale zoom: Double) -> CIImage {
    let W = Double(doc.format.width) * zoom
    let H = Double(doc.format.height) * zoom
    var img = img
    let o = doc.overlays[k].shown(at: t)
    let drawnWidth = doc.overlays[k].size * W         // (a drawing painted at its own size and scaled: not one a width)
    guard t >= o.from && t < o.to else { return img }
    let frameAspect = W > 0 ? H / W : 16.0 / 9.0
    // its In, Out and Loop (StickerAnimations): none leaves it as stickers always were
    let initialF = StickerAnimations.moves(o) ? StickerAnimations.frame(o, at: t, frameAspect: frameAspect) ?? .still : .still
    // a drawing drawing itself on: only the strokes so far (not kept: each frame has its own)
    let sofar = initialF.drawn.flatMap { share in o.strokes.map { DrawPainter.drawnSoFar($0, share: share, reversed: initialF.drawnReversed, aspect: o.aspect ?? 1) } }
    // (a plain shape is drawn in code at the size it's shown, as a drawing is: ShapeStickers.swift)
    guard var pic = o.shape.map({ shapePicture($0, aspect: o.aspect.flatMap { $0 > 0 ? $0 : nil } ?? ShapeSticker.aspect($0.kind), width: drawnWidth) })
            ?? sofar.map({ drawing($0, aspect: o.aspect ?? 1, width: drawnWidth, keep: false) })
            ?? o.strokes.map({ drawing($0, aspect: o.aspect ?? 1, width: drawnWidth) }) ?? overlayImage(o.image, cutout: o.cutout == true), pic.extent.width > 0 else { return img }
    let picAspect = o.aspect ?? (pic.extent.height > 0 ? Double(pic.extent.width / pic.extent.height) : 1)
    let f = StickerAnimations.moves(o) && o.aspect == nil
      ? StickerAnimations.frame(o, at: t, aspect: picAspect, frameAspect: frameAspect) ?? .still
      : initialF
    let scale = o.size * W / pic.extent.width
    // a drawing's height is its own (its picture's sides were rounded to whole pixels separately)
    let tall = o.aspect.map { (o.size * W / $0) / pic.extent.height } ?? scale
    let mid = CGPoint(x: pic.extent.midX, y: pic.extent.midY)   // (placed by its whole picture's middle, wiped or not)
    if f.reveal < 1 {                                 // a wipe: its picture shown so far, left to right as it's seen
      let e = pic.extent, shown = e.width * max(0, f.reveal)
      pic = pic.cropped(to: o.flipX == true ? CGRect(x: e.maxX - shown, y: e.minY, width: shown, height: e.height) : CGRect(x: e.minX, y: e.minY, width: shown, height: e.height))
    }
    var layer = pic.transformed(by: CGAffineTransform(translationX: -mid.x, y: -mid.y))
    layer = layer.transformed(by: CGAffineTransform(scaleX: (o.flipX == true ? -1 : 1) * scale * f.scale, y: (o.flipY == true ? -1 : 1) * tall * f.scale))
    let turn = (o.rotate ?? 0) + f.rotate
    if turn != 0 { layer = layer.transformed(by: CGAffineTransform(rotationAngle: -turn * .pi / 180)) }
    // (outside its picture is see-through already: no clamp, which would smear an opaque photo's edges outward)
    if f.blur > 0 { layer = layer.applyingGaussianBlur(sigma: f.blur * W).cropped(to: layer.extent.insetBy(dx: -3 * f.blur * W, dy: -3 * f.blur * W)) }
    layer = layer.transformed(by: CGAffineTransform(translationX: (o.x + f.dx) * W, y: H - o.y * H - f.dy * W))
    img = Framing.laid(layer, at: (o.opacity ?? 1) * f.opacity, over: img)
    return img
  }

  /// A moving look's kept steps let go once its text has ended (up to 16 pictures a text): compose's and the preview's.
  private func releaseEndedMovingTexts(at t: Double) {
    guard !movingTexts.isEmpty else { return }
    let ended = Set(doc.texts.indices.filter { t >= doc.texts[$0].to })
    if !ended.isEmpty { movingTexts = movingTexts.filter { key, _ in Int(key.prefix { $0 != "|" }).map { !ended.contains($0) } ?? false } }
  }

  /// For the editor's preview: there texts and stickers are views over the picture, so an effect on every video placed in
  /// front of one in Arrange layers can't change it. While such an effect shows at `t` with a text or sticker behind it,
  /// this draws the picture the saved video does up to it: the main video's effects and the unplaced ones on every video
  /// (over the main picture, as the preview had them), then, back to front in Arrange layers' order up to the front-most
  /// placed effect showing, each text and sticker showing and each placed effect (overlay clips are left out: they're the
  /// preview's views). It says which texts and stickers it drew, for the preview to hide those views. Nil (no cost) when
  /// nothing placed has anything showing behind it: the preview draws its effects as before. `still`: paused, a text is
  /// drawn where it settles (as its view shows it to edit), not part way in or out. `lanes`: what's laid between the main
  /// video's effects and those on every video (the preview's filter blocks, at compose's place for them:
  /// LayerOrder.laneSlot).
  public func previewPlacedEffects(_ base: CIImage, at t: Double, among ids: Set<String>? = nil,
                                   hiddenTexts: Set<Int> = [], hiddenStickers: Set<Int> = [],
                                   still: Bool = false, lanes: ((CIImage) -> CIImage)? = nil) throws -> (image: CIImage, texts: Set<Int>, stickers: Set<Int>)? {
    guard hasPlacedEffect, base.extent.width > 0 else { return nil }
    let order = doc.drawnOrder()
    func on(_ fx: EditDocument.CreatorEffect) -> Bool { ids?.contains(fx.id) != false }
    let clips = Set(clipOverlaysShowing(at: t).map(\.j))
    guard let (front, behindTexts, behindStickers) = LayerOrder.behindPlacedEffect(order, effect: { e in
      let fx = doc.creatorEffects[e]; return t >= fx.from && t < fx.to && on(fx)
    }, clip: { clips.contains($0) },
       text: { j in !hiddenTexts.contains(j) && doc.texts.indices.contains(j) && t >= doc.texts[j].from && t < doc.texts[j].to },
       sticker: { j in !hiddenStickers.contains(j) && doc.overlays.indices.contains(j) && t >= doc.overlays[j].from && t < doc.overlays[j].to },
       drawable: { j in stickerDrawable(doc.overlays[j]) }) else { return nil }
    // (the composition's frames and a paused photo's may be drawn at once: the kept texts are this drawer's alone)
    previewLock.lock(); defer { previewLock.unlock() }
    let k = base.extent.width / max(1, Double(doc.format.width))
    if previewScale != k {                          // (the preview's picture another size: its kept texts let go)
      previewScale = k
      texts = [:]; movingTexts = [:]; textLetters = [:]; textParts = [:]; textInFont = [:]; textAtSize = [:]; textAtSizeStep = [:]
    }
    releaseEndedMovingTexts(at: t)
    let placed = Set(order.compactMap { i -> String? in if case .effect(let e) = i { return doc.creatorEffects[e].id }; return nil })
    let loose = Set(doc.creatorEffects.filter { $0.onAllVideos && !placed.contains($0.id) && on($0) }.map(\.id))
    var img = try creatorEffects(base, at: t, among: ids, allVideos: false)
    if let lanes { img = lanes(img) }
    img = try creatorEffects(img, at: t, among: loose, allVideos: true)
    for item in order[...front] {
      switch item {
      case .clipOverlay, .graphicClip, .captions: break
      case .text(let j): if behindTexts.contains(j) { img = drawnText(j, over: img, t: t, scale: k, still: still) }
      case .sticker(let j): if behindStickers.contains(j) { img = drawnSticker(j, over: img, t: t, scale: k) }
      case .effect(let e): if on(doc.creatorEffects[e]) { img = try creatorEffects(img, at: t, among: [doc.creatorEffects[e].id], allVideos: true) }
      }
    }
    return (img, behindTexts, behindStickers)
  }

  /// For the same preview: the texts and stickers in front of an overlay clip and behind an effect on every video placed
  /// over them (LayerOrder.overClipsBehindPlacedEffect) can't go in the picture previewPlacedEffects draws, which is
  /// under the overlay clips' views. This draws them on a see-through picture of the video's frame of their own, back to
  /// front, with each effect placed among them that can play on a picture alone (CreatorEffect.playsOnAnOverlay, as on an
  /// overlay clip's own picture: drawEffectsOver) drawn on what's there by then and held to its shape, for the preview to
  /// lay at that effect's place in front of the overlay clip, its views of those texts and stickers hidden. Nil when
  /// there's nothing so. `scale`: the size to draw at, when the preview's picture hasn't given one yet (its texts are
  /// kept at one size: previewPlacedEffects).
  public func previewOverClips(at t: Double, scale: Double, among ids: Set<String>? = nil,
                               hiddenTexts: Set<Int> = [], hiddenStickers: Set<Int> = [],
                               still: Bool = false) -> (image: CIImage, texts: Set<Int>, stickers: Set<Int>)? {
    guard hasPlacedEffect else { return nil }
    let order = doc.drawnOrder()
    func on(_ fx: EditDocument.CreatorEffect) -> Bool { ids?.contains(fx.id) != false }
    func showing(_ fx: EditDocument.CreatorEffect) -> Bool { t >= fx.from && t < fx.to && on(fx) }
    let clips = Set(clipOverlaysShowing(at: t).map(\.j))
    guard let (front, from, overTexts, overStickers) = LayerOrder.overClipsBehindPlacedEffect(order, effect: { e in showing(doc.creatorEffects[e]) },
      clip: { clips.contains($0) },
      text: { j in !hiddenTexts.contains(j) && doc.texts.indices.contains(j) && t >= doc.texts[j].from && t < doc.texts[j].to },
      sticker: { j in !hiddenStickers.contains(j) && doc.overlays.indices.contains(j) && t >= doc.overlays[j].from && t < doc.overlays[j].to },
      drawable: { j in stickerDrawable(doc.overlays[j]) }) else { return nil }
    previewLock.lock(); defer { previewLock.unlock() }
    let k: Double
    if let s = previewScale { k = s } else { k = max(0.05, scale); previewScale = k }
    releaseEndedMovingTexts(at: t)
    let frame = CGRect(x: 0, y: 0, width: Double(doc.format.width) * k, height: Double(doc.format.height) * k)
    var img = CIImage(color: .clear).cropped(to: frame)
    for item in order[(from + 1)...front] {
      switch item {
      case .text(let j): if overTexts.contains(j) { img = drawnText(j, over: img, t: t, scale: k, still: still) }
      case .sticker(let j): if overStickers.contains(j) { img = drawnSticker(j, over: img, t: t, scale: k) }
      case .effect(let e):
        let fx = doc.creatorEffects[e]
        guard showing(fx), EditDocument.CreatorEffect.playsOnAnOverlay(fx.kind) else { break }
        let before = img
        img = videoEffect(fx, on: img, t: t, scale: k).cropped(to: frame)
        if fillsSeeThrough(fx) { img = Self.keptToShape(img, of: before) }
      case .clipOverlay, .graphicClip, .captions: break
      }
    }
    return (img.cropped(to: frame), overTexts, overStickers)
  }


  /// `cardsOver`: graphics go behind this frame's cards, so `layered` lays the cards again over them. A see-through
  /// card (one fading in or out) is then left for `layered` to lay: laid here as well it would show twice over, at
  /// 1 − (1 − a)² of its strength, three quarters where it should be a half.
  func compose(t: Double, base: CIImage?, baseSize: CGSize, crop: EditDocument.Rect?, scale k: Double, layers: [Int: CIImage] = [:], cardsOver: Bool = false,
               captions: CIImage? = nil, captionsDifference: CIImage? = nil, graphicClips: [Int: CIImage] = [:]) throws -> CIImage {
    let W = Double(doc.format.width) * k, H = Double(doc.format.height) * k
    let frame = CGRect(x: 0, y: 0, width: W, height: H)
    var img = (LookMath.color(doc.background).map { CIImage(color: $0) } ?? CIImage(color: .black)).cropped(to: frame)
    let fi = activeFreeze(at: t)
    mark.drawing = pieceItem(at: t, clip: fi.flatMap { doc.freezes[$0].still.clip }) ?? fi.map { .init(kind: "freeze", index: $0, clip: doc.freezes[$0].still.clip) }
    if let g = pieceGround(at: t, source: fi.flatMap { doc.freezes[$0].piece == true ? stills[$0]?.img : nil } ?? base, frame: frame, scale: k) { img = g }
    if let fi {
      img = onFrame(try frozen(fi, t: t, scale: k), t: t, frame: frame, over: img)
    } else if let base {
      img = onFrame(footage(t: t, base: base, baseSize: baseSize, crop: crop, scale: k), t: t, frame: frame, over: img)
    }
    var cards: CIImage? = nil                           // the boxed B-roll alone, drawn again over graphics behind them
    if hasLook {
      if !doc.frames.isEmpty && activeFreeze(at: t) == nil {
        // over a full-frame B-roll the frame shows the speaker (layer -1), on the B-roll as its ground
        let speakerSource = pieceSource(at: t)
        // (its own Opacity: the B-roll over it isn't the piece, so `onFrame` doesn't fade this)
        let speaker = speakerOverBroll(at: t) ? layers[-1].map { fade(footage(t: t, base: $0, baseSize: $0.extent.size, crop: speakerSource?.crop, tilt: speakerSource?.tilt, scale: k, clip: speakerSource?.clip), piece(at: t, under: true).flatMap { $0.piece.opacity(atSource: $0.time) } ?? 1) } : nil
        img = framedSpeaker(img, t: t, frame: frame, scale: k, speaker: speaker)
      }
      if let tr = transition(at: t) {
        // a blending one: the other shot, still moving (the incoming one before the cut, the outgoing one after it); the
        // outgoing one's last frame held if its picture can't be had
        let other = Self.blending(tr.tr.kind) ? (partnerPicture(at: t, base: layers[Self.partnerLayer], scale: k) ?? (tr.before ? nil : outgoing[tr.i])) : nil
        img = transitioned(img, t: t, prev: other, frame: frame, scale: k)
      }
      let boxes = boxed(at: t)
      // the speaker behind a card: blurred or dimmed as it comes in (once, however many cards are up); an overlay clip's
      // `under` the same, here, before the effects and the overlays
      let unders: [(from: Double, to: Double, enter: Double?, exit: Double?, under: String)] =
        boxes.compactMap { x in x.b.under.map { (x.b.from, x.b.to, x.b.enter?.dur, x.b.exit?.dur, $0) } }
        + doc.clipOverlays.compactMap { o in
          guard let u = o.under, o.valid, o.disabled != true, t >= o.from, t < o.to, media[o.clip] != nil else { return nil }
          return (o.from, o.to, o.enter?.dur, o.exit?.dur, u)
        }
      if let b = unders.max(by: { min(t - $0.from, $0.to - t) < min(t - $1.from, $1.to - t) }) {
        let p = min(1, (t - b.from) / max(0.05, b.enter ?? 0.3), (b.to - t) / max(0.05, b.exit ?? 0.2))
        // (dimmed to 0.55 twice over, 0.3 of its light: how dark it has always come out, kept now that a fade is true)
        img = b.under == "dim" ? fade(img, pow(1 - 0.45 * p, 2)).composited(over: colorLayer(.black, frame))
                               : img.clampedToExtent().applyingGaussianBlur(sigma: 22 * k * p).cropped(to: frame)
      }
      img = effects(img, t: t, scale: k, under: true)
      for (i, b, box) in boxes {
        guard let original = layers[i] ?? layerStills[i] else { continue }
        var pic = replacingBackground(original, clip: b.clip, t: t, main: false)
        if doc.clipBackgrounds[b.clip] != nil, let crop = b.crop {
          pic = pic.cropped(to: CGRect(x: crop.x, y: pic.extent.height - crop.y - crop.h, width: crop.w, height: crop.h))
        }
        if b.glass == true {                            // a frosted panel a little bigger than the card
          let pad = 28 * k, H = frame.height
          let r = CGRect(x: box.x * k - pad, y: H - (box.y + box.h) * k - pad, width: box.w * k + 2 * pad, height: box.h * k + 2 * pad)
          img = glassPanel(img, box: r, radius: ((b.radius ?? 24) + 20) * k, tint: nil, frame: frame, scale: k)
        }
        for i in stride(from: b.trail ?? 0, through: 1, by: -1) {   // echoes where it just was
          // (dimmed as well as thinned, as every fade once was: an echo was tuned by eye on that, so it's kept)
          img = Framing.dimmed(boxedLayer(pic, b, box: box, t: t - Double(i) * 0.07, frame: frame, scale: k), pow(0.55, Double(i))).composited(over: img)
        }
        let card = boxedCard(pic, b, box: box, t: t, frame: frame, scale: k)
        let layer = fade(card.picture, card.strength)
        // (a card at full strength is laid here too, as it always was: the second lay covers the first)
        if !(cardsOver && card.strength < 0.999) { img = layer.composited(over: img) }
        cards = layer.composited(over: cards ?? CIImage.empty())
      }
      // the vignette and grain of what's on screen: the edit's, or a piece's or B-roll's own (Adjust)
      img = effects(finished(img.cropped(to: frame), grade(at: t), t: t, scale: k), t: t, scale: k)
    }
    img = try creatorEffects(img, at: t, allVideos: false)
    lastCards = (t, cards)
    // a text, over what's drawn so far
    // a moving look's kept steps let go once its text has ended (up to 16 pictures a text)
    releaseEndedMovingTexts(at: t)
    func drawText(_ i: Int) { mark.drawing = .init(kind: "text", index: i); img = drawnText(i, over: img, t: t, scale: k) }
    func drawSticker(_ s: Int) { mark.drawing = .init(kind: "overlay", index: s); img = drawnSticker(s, over: img, t: t, scale: k) }
    if doc.layered {
      // What's over the main track, back to front where Arrange layers put each: a text can sit behind an overlay clip.
      // An effect on every video plays just in front of the front-most overlay clip showing, as it always has over them
      // all. An effect on every video put in that order plays where it is, on all that's drawn behind it, texts and
      // stickers too. The filter lane's blocks go there too, just before those effects, so they grade the main track and
      // the overlay clips beneath them and not the texts and stickers in front
      let order = doc.drawnOrder(), showing = Set(clipOverlaysShowing(at: t).map(\.j))
      let last = LayerOrder.laneSlot(order) { showing.contains($0) }
      let placed = Set(order.compactMap { i -> String? in if case .effect(let e) = i { return doc.creatorEffects[e].id }; return nil })
      let loose = Set(doc.creatorEffects.filter { $0.onAllVideos && !placed.contains($0.id) }.map(\.id))
      if last == nil { img = try creatorEffects(filterBlocksOver(img, frame: frame, at: t, scale: k), at: t, among: loose, allVideos: true) }
      for (n, item) in order.enumerated() {
        switch item {
        case .clipOverlay(let j): if showing.contains(j) { mark.drawing = .init(kind: "clipOverlay", index: j, clip: doc.clipOverlays[j].clip); img = clipOverlaysDrawn(over: img, t: t, frame: frame, layers: layers, only: j) }
        case .text(let i): drawText(i)
        case .sticker(let k): drawSticker(k)
        case .graphicClip(let g):
          if let gImg = graphicClips[g] {
            mark.drawing = .init(kind: "graphicClip", index: g)
            img = drawnGraphicClip(g, image: gImg, over: img, frame: frame, t: t, scale: k)
          }
        case .captions:
          if let captions { img = overlaid(img, captions, scale: k) }
          if let captionsDifference { img = differenced(img, captionsDifference, scale: k) }
        case .effect(let e): img = try creatorEffects(img, at: t, among: [doc.creatorEffects[e].id], allVideos: true)
        }
        if n == last { img = try creatorEffects(filterBlocksOver(img, frame: frame, at: t, scale: k), at: t, among: loose, allVideos: true) }
      }
    } else {
      img = clipOverlaysDrawn(over: img, t: t, frame: frame, layers: layers)
      // the filter lane's blocks: over the main video, the bars round it and the overlay clips, on top of each one's own
      // look, under the texts and stickers (FilterBlocks.swift; LayerOrder.laneSlot)
      img = filterBlocksOver(img, frame: frame, at: t, scale: k)
      // an effect on every video (Object › All videos) plays over the overlay lane's clips too
      img = try creatorEffects(img, at: t, allVideos: true)
      for i in doc.texts.indices { drawText(i) }
      for k in doc.overlays.indices { drawSticker(k) }
      for g in doc.graphicClips.indices {
        if let gImg = graphicClips[g] {
          mark.drawing = .init(kind: "graphicClip", index: g)
          img = drawnGraphicClip(g, image: gImg, over: img, frame: frame, t: t, scale: k)
        }
      }
    }
    return img.cropped(to: frame)
  }

  /// A text's picture (`picture`, its extent its whole raster, y up) with each letter's piece moved by its pose: turned and
  /// grown about the letter's middle, moved (edit px times `scale`), tinted, faded; another letter shown in its place for a
  /// scramble. At rest it's the picture as it was (the pieces tile it).
  /// `centre`: the middle of the text's words in the picture (y up), where a gathered pose (Donut's ring) moves from.
  public static func lettered(_ picture: CIImage, cells: [Graphics.LetterCell], poses: [LetterPose], scale k: Double, centre: CGPoint? = nil) -> CIImage {
    let h = picture.extent.height
    func flipped(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: h - r.maxY, width: r.width, height: r.height) }
    var out = CIImage.empty()
    // gathered depth rings draw back-to-front so nearer letters cleanly occlude the far arc
    let order = poses.contains(where: { $0.gather > 0 })
      ? (0..<min(cells.count, poses.count)).sorted { poses[$0].scale < poses[$1].scale }
      : Array(0..<min(cells.count, poses.count))
    for i in order {
      let cell = cells[i], pose = poses[i]
      guard pose.opacity > 0.001 else { continue }
      let mid = CGPoint(x: cell.glyph.midX, y: h - cell.glyph.midY)
      var piece: CIImage
      if let j = pose.shows, cells.indices.contains(j) {   // another letter stands in: its letter, middle on this one's
        let from = flipped(cells[j].glyph.integral)
        piece = picture.cropped(to: from).transformed(by: CGAffineTransform(translationX: mid.x - from.midX, y: mid.y - from.midY))
      } else {
        piece = picture.cropped(to: flipped(cell.piece))
      }
      if let hue = pose.tint { piece = Self.tinted(piece, hue) }
      if pose.rotate != 0 || pose.scale != 1 || pose.squash != 1 {   // about the letter's middle: clockwise on screen is negative here
        piece = piece.transformed(by: CGAffineTransform(translationX: mid.x, y: mid.y).rotated(by: -pose.rotate * .pi / 180)
          .scaledBy(x: pose.scale * pose.squash, y: pose.scale).translatedBy(x: -mid.x, y: -mid.y))
      }
      // (a gathered pose moves from the words' middle, or part way there: its letter's middle is taken there first)
      let toward = centre ?? mid, from = CGPoint(x: mid.x + (toward.x - mid.x) * pose.gather, y: mid.y + (toward.y - mid.y) * pose.gather)
      if pose.dx != 0 || pose.dy != 0 || from != mid {
        piece = piece.transformed(by: CGAffineTransform(translationX: from.x - mid.x + pose.dx * k, y: from.y - mid.y - pose.dy * k))
      }
      out = Framing.faded(piece, pose.opacity).composited(over: out)
    }
    return out
  }

  /// A picture times a bright colour at `hue` (TextAnimations.tint; in light, the picture's working space).
  static func tinted(_ img: CIImage, _ hue: Double) -> CIImage {
    let c = TextAnimations.tint(hue), lin = { (v: Double) in v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
    return img.applyingFilter("CIColorMatrix", parameters: [
      "inputRVector": CIVector(x: lin(c.r), y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: lin(c.g), z: 0, w: 0),
      "inputBVector": CIVector(x: 0, y: 0, z: lin(c.b), w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
  }

  /// A text's picture with a named preset's treatment (TextFrame's tint, grey, pixel, shine and glow), in that order.
  /// `words`: where its words are in the picture (y up); `k` the picture's px per edit px.
  public static func treated(_ layer: CIImage, _ f: TextFrame, words: CGRect, scale k: Double) -> CIImage {
    var out = layer
    let extent = layer.extent
    if let hue = f.tint { out = tinted(out, hue) }
    // grey from the stored (gamma) values, as the editor's preview takes it
    if f.grey > 0 {
      out = out.applyingFilter("CILinearToSRGBToneCurve").applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: max(0, 1 - f.grey)])
        .applyingFilter("CISRGBToneCurveToLinear")
    }
    if f.pixel > 0 {                                    // blocks, the grid from the picture's top-left corner, each its average
      // (made small, each block a pixel of it, and drawn back up unsmoothed, as the preview's Graphics.pixelated does)
      let block = max(1, f.pixel * k), corner = CGAffineTransform(translationX: -extent.minX, y: -extent.maxY)
      let small = out.transformed(by: corner).applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: 1 / block, kCIInputAspectRatioKey: 1])
      out = small.samplingNearest().transformed(by: CGAffineTransform(scaleX: block, y: block)).transformed(by: corner.inverted()).cropped(to: extent)
    }
    if let at = f.shine {                               // a soft white band, leaning, across the words, on the letters only
      let band = shineBand(at: at, words: words, scale: k)
      let lit = band.applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: out]).cropped(to: extent)
      let halo = lit.applyingGaussianBlur(sigma: max(1, words.height * 0.08)).cropped(to: extent.insetBy(dx: -words.height * 0.3, dy: -words.height * 0.3))
      out = lit.composited(over: halo.composited(over: out))
    }
    if f.glow > 0 {                                     // the picture (or its shape in the glow's colour), blurred, under it
      var source = out
      if let hue = f.glowHue {
        let c = TextAnimations.tint(hue)
        source = CIImage(color: CIColor(red: c.r, green: c.g, blue: c.b)).cropped(to: out.extent)
          .applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: out])
      }
      let r = f.glow * k
      let soft = source.applyingGaussianBlur(sigma: r / 2).cropped(to: out.extent.insetBy(dx: -r * 1.5, dy: -r * 1.5))
      out = out.composited(over: soft.composited(over: soft))
    }
    return out
  }

  /// Shine's band: white at its middle `at` of the way across `words` (y up), fading to nothing an eighth of their
  /// width either side (8 edit px at least), leaning 20° (TextFrame.shine).
  static func shineBand(at: Double, words: CGRect, scale k: Double = 1) -> CIImage {
    let x = words.minX + words.width * at, half = max(8 * k, words.width * 0.12), lean = 20 * Double.pi / 180
    let dir = CGVector(dx: cos(lean), dy: -sin(lean))             // across the band, leaning back from upright
    let mid = CGPoint(x: x, y: words.midY)
    func point(_ d: Double) -> CIVector { CIVector(x: mid.x + dir.dx * d, y: mid.y + dir.dy * d) }
    let clear = CIColor(red: 1, green: 1, blue: 1, alpha: 0), white = CIColor(red: 1, green: 1, blue: 1, alpha: 0.9)
    let rising = CIFilter(name: "CISmoothLinearGradient", parameters: ["inputPoint0": point(-half), "inputPoint1": point(0), "inputColor0": clear, "inputColor1": white])!.outputImage!
    let falling = CIFilter(name: "CISmoothLinearGradient", parameters: ["inputPoint0": point(0), "inputPoint1": point(half), "inputColor0": white, "inputColor1": clear])!.outputImage!
    return falling.applyingFilter("CIMinimumCompositing", parameters: [kCIInputBackgroundImageKey: rising])
  }

  /// A plain shape at the width it's shown, kept (its sides whole pixels, as a drawing's).
  private func shapePicture(_ shape: EditDocument.StickerShape, aspect: Double, width: Double) -> CIImage {
    let key = "shape:\(shape.hashValue):\(aspect):\(Int(width))"
    if let hit = overlayCache[key] { return hit }
    let tall = width / max(0.0001, aspect), fit = min(1, 4096 / max(width, tall, 1))
    guard let cg = ShapeSticker.image(shape, width: max(1, Int((width * fit).rounded(.up))), height: max(1, Int((tall * fit).rounded()))) else { return CIImage.empty() }
    let i = CIImage(cgImage: cg)
    overlayCache[key] = i
    return i
  }

  /// A drawing at the width it's shown, kept.
  private func drawing(_ strokes: [DrawStroke], aspect: Double, width: Double, keep: Bool = true) -> CIImage {
    let key = "draw:\(strokes.hashValue):\(Int(width))"
    if keep, let hit = overlayCache[key] { return hit }
    // its own shape however thin; a very long one is made smaller and drawn back up to size
    let tall = width / max(0.0001, aspect), fit = min(1, 4096 / max(width, tall, 1))
    guard let cg = DrawPainter.image(strokes, width: max(1, Int((width * fit).rounded(.up))), height: max(1, Int((tall * fit).rounded()))) else { return CIImage.empty() }
    let i = CIImage(cgImage: cg)
    if keep { overlayCache[key] = i }
    return i
  }

  /// An overlay's picture from the media it was given (`overlay:<address>`, a sticker the export fetched; or a media clip), kept.
  private func overlayImage(_ image: String, cutout: Bool) -> CIImage? {
    let key = cutout ? image + "|cut" : image
    if let hit = overlayCache[key] { return hit }
    guard let url = media["overlay:" + image] ?? media[image] else { return nil }
    let cut = cutout ? CoverPhoto.picture(url, side: 1600).flatMap(CoverPhoto.cutout).map { CIImage(cgImage: $0) } : nil
    guard let i = cut ?? CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else { return nil }
    overlayCache[key] = i
    return i
  }

  /// The picture with its graphics: during a cutout, the "behind" graphics go under the person cut out of the picture;
  /// `difference` last, with a difference blend.
  func layered(_ picture: CIImage, behind: CIImage?, front: CIImage?, difference: CIImage? = nil, t: Double, scale k: Double) -> CIImage {
    var img = picture
    if let behind {
      img = overlaid(img, behind, scale: k)
      let span = doc.cutouts.first { t >= $0.from && t < $0.to }
      if span?.person != false, let who = person(picture) { img = who.composited(over: img) }
      // cards stay in front (a see-through one is laid here only: `compose` left it out, told `cardsOver`)
      if abs(lastCards.t - t) < 0.0001, let cards = lastCards.img { img = cards.composited(over: img) }
    }
    if let front { img = overlaid(img, front, scale: k) }
    if let difference { img = differenced(img, difference, scale: k) }
    // transitions drawn over the graphics too (non-blending kinds: sweeps, flashes)
    if transition(at: t, over: true) != nil {
      img = transitioned(img, t: t, prev: nil, frame: CGRect(x: 0, y: 0, width: Double(doc.format.width) * k, height: Double(doc.format.height) * k), scale: k, over: true)
    }
    return img
  }

  func overlaid(_ img: CIImage, _ ov: CIImage, scale k: Double) -> CIImage {
    let W = Double(doc.format.width) * k
    let s = W / ov.extent.width
    return (s == 1 ? ov : ov.transformed(by: CGAffineTransform(scaleX: s, y: s))).composited(over: img).cropped(to: img.extent)
  }

  /// `ov` laid on `img` with a difference blend, on the values the saved video stores (its 1.961 power curve: as an
  /// editor's Difference on the file's own values, white over a stored 153 shows 102), where `ov` covers it; what it
  /// covers partly, partly.
  func differenced(_ img: CIImage, _ ov: CIImage, scale k: Double) -> CIImage {
    let W = Double(doc.format.width) * k
    let s = W / ov.extent.width
    return Self.differenced(img, s == 1 ? ov : ov.transformed(by: CGAffineTransform(scaleX: s, y: s)))
  }
  /// `top` laid on `img` with a difference blend as the saved video does it (the editor's preview too), both already
  /// the same size.
  public static func differenced(_ img: CIImage, _ top: CIImage) -> CIImage {
    func encoded(_ i: CIImage) -> CIImage { i.applyingFilter("CIGammaAdjust", parameters: ["inputPower": 1 / Self.storedPower]) }
    // (the blend of its colour, opaque, then that mixed in by how much it covers: a blend of a see-through colour
    // through the curve came out far too faint over black and too strong over white)
    // (CIColorMatrix works on the colour unpremultiplied, and gives it back premultiplied: here opaque)
    let colour = top.applyingFilter("CIColorMatrix", parameters: [
      "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
    let under = encoded(img)
    let blended = encoded(colour).applyingFilter("CIDifferenceBlendMode", parameters: [kCIInputBackgroundImageKey: under])
    return blended.applyingFilter("CIBlendWithAlphaMask", parameters: [kCIInputBackgroundImageKey: under, kCIInputMaskImageKey: top])
      .applyingFilter("CIGammaAdjust", parameters: ["inputPower": Self.storedPower]).cropped(to: img.extent)
  }
  /// The power of the curve a saved frame's values are stored on (Core Video's Rec.709, as ShapeMaskTests.pixel reads).
  static let storedPower = 1.961

  public func fade(_ i: CIImage, _ a: Double) -> CIImage { Framing.faded(i, a) }

  func centredCrop(_ size: CGSize, aspect: Double) -> CGRect {
    let w = min(size.width, size.height * aspect), h = w / aspect
    return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
  }

  /// Auto camera: frame the highlights (+90 px) around (W/2, focusY), zoom ≤ 1.45, push in 7 %;
  /// when the still covers the frame, clamp so no edge shows.
  func camera(_ f: EditDocument.Freeze, still: CGSize, progress p: Double) -> EditDocument.Camera {
    let W = Double(doc.format.width), H = Double(doc.format.height)
    if let a = f.cameraFrom, let b = f.cameraTo {
      return .init(x: a.x + (b.x - a.x) * p, y: a.y + (b.y - a.y) * p, scale: a.scale + (b.scale - a.scale) * p)
    }
    if f.photo == true && f.highlights.isEmpty {
      // a full-frame B-roll photo: fill the frame when its shape is close (a 3:4 photo in 9:16 crops a little),
      // otherwise show it whole over the blurred copy; centred, pushing in over the shot. (A photo on the main track
      // is drawn by photoPiece.)
      let w = Double(still.width), h = Double(still.height)
      let cover = max(W / w, H / h), fit = min(W / w, H / h)
      let base = cover / fit < 1.45 ? cover : fit
      let s = base * (1 + (f.pushIn ?? 0.07) * p)
      return .init(x: W / 2 - w / 2 * s, y: H / 2 - h / 2 * s, scale: s)
    }
    var bx0 = 0.0, by0 = 0.0, bx1 = Double(still.width), by1 = Double(still.height)
    if !f.highlights.isEmpty {
      let boxes = f.highlights.compactMap(\.box)
      if !boxes.isEmpty {
        bx0 = boxes.map { $0[0] }.min()! - 90; by0 = boxes.map { $0[1] }.min()! - 90
        bx1 = boxes.map { $0[2] }.max()! + 90; by1 = boxes.map { $0[3] }.max()! + 90
      }
    }
    let s1 = min(1.45, (W - 120) / (bx1 - bx0), 1000 / (by1 - by0) * H / 1920), s0 = s1 * (1 - (f.pushIn ?? 0.07))
    let s = s0 + (s1 - s0) * p
    var x = W / 2 - (bx0 + bx1) / 2 * s, y = (f.focusY ?? 760 * H / 1920) - (by0 + by1) / 2 * s
    if s >= H / Double(still.height) {
      x = min(0, max(W - Double(still.width) * s, x)); y = min(0, max(H - Double(still.height) * s, y))
    }
    return .init(x: x, y: y, scale: s)
  }

  /// Freeze `i` at t as it goes on the frame: a photo on the main track with what's been done to it, any other with
  /// the edit's grade.
  func frozen(_ i: Int, t: Double, scale k: Double) throws -> CIImage {
    if doc.freezes[i].piece == true, let (p, st) = piece(at: t, under: true) { return try photoPiece(i, p, source: st, t: t, scale: k) }
    let img = try freeze(i, t: t, scale: k)
    return doc.grade.map { graded(img, $0, scale: k) } ?? img
  }

  /// A photo on the main track, drawn as `footage` draws a clip: cut out by its Remove BG on the whole picture, shown
  /// whole or as its crop says (Framing: bars, its tilt), its Video quality and grade, pushing in over the shot unless it
  /// holds still. Clear round it, so the edit's background shows.
  /// `pushAt`: the moment its push-in is at, when that isn't `t` (a transition's other shot, drawn past its end or
  /// before its start: RendererTransitionOverlap.swift; held at its start before it, carried on past its end).
  func photoPiece(_ i: Int, _ p: EditDocument.Piece, source st: Double, t: Double, scale k: Double, pushAt: Double? = nil) throws -> CIImage {
    guard let (still, size, _) = stills[i] else { throw RenderError("freeze \(i) still not loaded") }
    let f = doc.freezes[i]
    let frame = CGRect(x: 0, y: 0, width: Double(doc.format.width) * k, height: Double(doc.format.height) * k)
    // (a keyed picture is this piece's own, so it's left out of the clip-wide cache)
    let key = p.chroma(atSource: st)
    let base = replacingBackground(key.map { ChromaKey.applied(still, $0) } ?? still, clip: p.clip, t: t, main: true, cache: key == nil)
    let box = p.crop?.cg ?? CGRect(origin: .zero, size: size)
    var img: CIImage, superDone = false
    // (Super resolution's model on a small photo shown bigger: once, kept; a keyed picture is this piece's own, so not)
    if key == nil, let up = superStill(i, p, base: base, size: size, box: box, frame: frame) {
      let f = up.factor
      img = placed(up.image, upright: CGSize(width: size.width * f, height: size.height * f),
                   crop: CGRect(x: box.minX * f, y: box.minY * f, width: box.width * f, height: box.height * f), tilt: p.tilt ?? 0, in: frame.size)
      superDone = true
    } else {
      img = placed(base, upright: size, crop: box, tilt: p.tilt ?? 0, in: frame.size)
    }
    if let q = p.quality, !q.isEmpty { img = q.applied(img, at: st, frame: frame, scale: k, acrossFrames: false, backwards: p.reversed, superResolved: superDone) }
    let shape = p.mask(atSource: st), shownOn = Framing.shown(box, frame.size)
    img = ShapeMasks.applied(img, shape, shownDown: shownOn, height: frame.height)
    let place = p.transform(atSource: st)          // (its keyframes' at this moment)
    img = Framing.apply(place, to: img, shown: shownOn, output: frame.size, scale: k)
    var placeSmeared = false
    if MotionBlurs.hasDirectional(p.motionBlur) {
      let hasAlpha = p.background != nil || p.chroma != nil || p.mask != nil || !Framing.fills(box, frame.size) || (place.map { !$0.isEmpty } ?? false)
      // If Remove BG cut out the photo onto a transparent or separate ground (`p.background`), streak the cut-out subject over its ground
      if let look = p.background, look.off != true, let mask = pieceCutout(key.map { ChromaKey.applied(still, $0) } ?? still, clip: p.clip, look: look, at: st) {
        let cutOnly = placed(masked(key.map { ChromaKey.applied(still, $0) } ?? still, mask), upright: size, crop: box, tilt: p.tilt ?? 0, in: frame.size)
        let cutMasked = ShapeMasks.applied(cutOnly, shape, shownDown: shownOn, height: frame.height)
        let cutPlaced = Framing.apply(place, to: cutMasked, shown: shownOn, output: frame.size, scale: k)
        var bgImg = ground(look.background, pattern: look.pattern, patternColor: look.patternColor,
                           footage: still, frame: CGRect(origin: .zero, size: size), scale: size.width / Double(doc.format.width), t: t)
        if let id = look.image, let picture = frameGrounds[id] { bgImg = covering(picture, frame: CGRect(origin: .zero, size: size)) }
        let bgPlaced = Framing.apply(place, to: ShapeMasks.applied(placed(bgImg, upright: size, crop: box, tilt: p.tilt ?? 0, in: frame.size), shape, shownDown: shownOn, height: frame.height), shown: shownOn, output: frame.size, scale: k)
        img = MotionBlurs.directionalSmeared(cutPlaced, p.motionBlur, canvas: frame, scale: k, clampEdges: false).composited(over: bgPlaced)
      } else {
        img = MotionBlurs.directionalSmeared(img, p.motionBlur, canvas: frame, scale: k, clampEdges: !hasAlpha)
      }
      placeSmeared = true
    }
    if MotionBlurs.drawn(p.motionBlur), MotionBlurs.hasKeyframedMove(p.keyframes) {
      let r = MotionBlurs.transformSmeared(img, p.motionBlur, canvas: frame, fps: Double(doc.format.fps)) { dt in
        let stSample = min(p.out, max(p.in, st + dt))
        return Framing.ciPlacement(p.transform(atSource: stSample), shown: shownOn, output: frame.size, scale: k)
      }
      img = r.image
      if r.smeared { placeSmeared = true }
    }
    if let g = grade(at: t) {
      img = graded(img, g, scale: k)
      if !placeSmeared {
        img = upToWhite(img) { ShapeMasks.recut($0, shape, shownDown: shownOn, transform: place, output: frame.size, scale: k) }
      }
    }
    let push = 1 + (f.pushIn ?? 0.07) * (pushAt.map { max(0, $0 - f.from) } ?? (t - f.from)) / max(f.to - f.from, 0.001)
    if push != 1 {
      img = img.transformed(by: CGAffineTransform(translationX: -frame.midX, y: -frame.midY)
        .concatenating(CGAffineTransform(scaleX: push, y: push))
        .concatenating(CGAffineTransform(translationX: frame.midX, y: frame.midY)))
    }
    // its label marks, in the still's pixels through all of that (its crop, tilt, Transform at this moment and push-in),
    // over its look: a zoom never moves one off its words (LabelMarks)
    if let marks = p.highlights, !marks.isEmpty {
      let toFrame = LabelMarks.photoPlace(still: size, crop: box, tilt: p.tilt ?? 0, transform: place, output: frame.size, scale: k, push: push)
      img = LabelMarks.drawn(marks, over: img, at: (pushAt ?? t) - f.from, start: 0, end: f.to - f.from, place: toFrame, frame: frame.size,
                             colors: doc.markColors, upToWhite: { upToWhite($0, $1) })
    }
    return img
  }

  /// The main-track piece a photo freeze (`piece`) stands for: the one of its photo starting where it does.
  func markedPiece(of f: EditDocument.Freeze) -> Int? {
    guard f.piece == true, let clip = f.still.clip else { return nil }
    return zip(doc.pieceStarts, doc.pieces).enumerated().first { _, sp in sp.1.clip == clip && abs(sp.0 - f.from) < 1e-6 }?.offset
  }

  func freeze(_ i: Int, t: Double, scale k: Double) throws -> CIImage {
    let f = doc.freezes[i]
    let H = Double(doc.format.height) * k
    guard let (still, size, bg) = stills[i] else { throw RenderError("freeze \(i) still not loaded") }
    let cam = camera(f, still: size, progress: (t - f.from) / max(f.to - f.from, 0.001))
    let s = cam.scale * k
    var img = still.transformed(by: CGAffineTransform(scaleX: s, y: s)
      .concatenating(CGAffineTransform(translationX: cam.x * k, y: H - cam.y * k - s * size.height)))
      .composited(over: bg)
    // the label marks' outline and highlighter, in the still's pixels through the camera (LabelMarks)
    let marks = f.highlights.filter { $0.kind == .outline || $0.kind == .highlighter }
    if !marks.isEmpty {
      let place = CGAffineTransform(scaleX: s, y: s).concatenating(CGAffineTransform(translationX: cam.x * k, y: cam.y * k))
      img = LabelMarks.drawn(marks, over: img, at: t, start: f.from, end: f.to, place: place,
                             frame: CGSize(width: Double(doc.format.width) * k, height: H), colors: doc.markColors, upToWhite: { upToWhite($0, $1) })
    }
    for h in f.highlights where h.kind == .oval || h.kind == .marker {
      guard let box = h.box else { continue }
      let at = h.at ?? f.from + 0.3
      let p = t < at ? 0 : (at < f.from ? 1 : (t - at) / (h.kind == .oval ? 0.32 : 0.3))
      guard p > 0 else { continue }
      switch h.kind {
      case .oval:
        if let r = Graphics.oval(box, progress: p, camera: cam, scale: k) {
          img = CIImage(cgImage: r.image).transformed(by: CGAffineTransform(translationX: r.origin.x, y: H - r.origin.y - Double(r.image.height))).composited(over: img)
        }
      case .marker:
        let r = Graphics.markerRect(box, progress: p, camera: cam, scale: k)
        let m = CIImage(color: CIColor(red: 0.6, green: 0.6 * 0xE0 / 255, blue: 0.6 * 0x4B / 255, alpha: 0.6))
          .cropped(to: CGRect(x: r.minX, y: H - r.maxY, width: r.width, height: r.height))
        img = upToWhite(img) { m.applyingFilter("CIMultiplyBlendMode", parameters: [kCIInputBackgroundImageKey: $0]) }
      case .outline, .highlighter: break
      }
    }
    return img
  }

  /// An HDR save of a Freeze's still (on the main track, or lifted onto the overlay lane): the clip's frame where it was
  /// frozen, as its footage is read (brighter than white kept), at the photo's size; nil for an ordinary save, footage
  /// that can't be read, or one of another shape now (the clip turned since), where the photo is drawn.
  func frozenHDR(_ frozen: EditDocument.Frozen?, size: CGSize) async -> CIImage? {
    guard savingHDR, let fz = frozen, media[fz.clip] != nil, await transfer(fz.clip) != nil,
          let asset = try? asset(fz.clip), let comp = try? await composition(fz.clip) else { return nil }
    return await Frames.frozenHDRSource(asset, composition: comp, at: fz.t, upright: size)
  }

  /// `frozen`: the photo is a still the timeline's Freeze made, from that clip and moment (an HDR save reads it there).
  func loadStill(_ s: EditDocument.Still, frame: CGSize, backdrop: Bool = true, frozen: EditDocument.Frozen? = nil) async throws -> (CIImage, CGSize, CIImage, CGImage) {
    var cg: CGImage
    var hdrStill: CIImage?
    if let clip = s.clip, let url = media[clip], MediaKind.of(url) == .photo {
      guard let i = PhotoLoader.load(url) else { throw RenderError("can't read photo \(clip)") }
      cg = i
    } else if let file = s.file, let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: file) as CFURL, nil), let i = CGImageSourceCreateImageAtIndex(src, 0, nil) {
      cg = i
    } else if let clip = s.clip {
      cg = try await stillFrame(clip: clip, t: s.t ?? 0)
      // (an HDR save: the clip's frame as its footage is read, brighter than white kept; `cg` is its ordinary copy,
      // for reading labels and sizes)
      if savingHDR, await transfer(clip) != nil { hdrStill = try await buffer(clip: clip, at: s.t ?? 0, composition: try await composition(clip), hdr: true) }
    } else { throw RenderError("freeze still needs a clip+t or a file") }
    guard backdrop else {
      // a photo on the main track (photoPiece): the picture as it is, in the file's upright pixels, as its crop is (a
      // photo over 4096 px is loaded smaller)
      let loaded = CGSize(width: cg.width, height: cg.height)
      let size = s.clip.flatMap { media[$0] }.flatMap(PhotoLoader.size) ?? loaded
      // (an HDR save of a Freeze's still: the clip's frame there as its footage is read, brighter than white kept, so
      // the still doesn't drop to ordinary colour between the footage either side; the frame the photo was made of
      // (the one showing at t, as Frames.freezeStill reads it), at the photo's size, where its crop is measured. If
      // the footage can't be read, or it's another shape now (the clip turned since), the photo.)
      if let fitted = await frozenHDR(frozen, size: size) { return (fitted, size, CIImage.empty(), cg) }
      let up = CIImage(cgImage: cg).transformed(by: CGAffineTransform(scaleX: size.width / loaded.width, y: size.height / loaded.height))
      return (up, size, CIImage.empty(), cg)
    }
    let img = replacingBackground(hdrStill ?? CIImage(cgImage: cg), clip: s.clip, t: s.t ?? 0, main: false)
    let size = CGSize(width: cg.width, height: cg.height)
    // blurred backdrop: cover the frame + 80 px each side, blur 40 px, brightness 0.5, saturation 1.15
    let k = frame.height / 1920
    let cover = max((frame.width + 160 * k) / size.width, (frame.height + 160 * k) / size.height)
    let bg = img.transformed(by: CGAffineTransform(scaleX: cover, y: cover)
        .concatenating(CGAffineTransform(translationX: (frame.width - size.width * cover) / 2, y: (frame.height - size.height * cover) / 2)))
      .clampedToExtent().applyingGaussianBlur(sigma: 40 * k)
      .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.15, kCIInputBrightnessKey: 0])
      .applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 0.5, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0.5, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: 0.5, w: 0)])
      .cropped(to: CGRect(origin: .zero, size: frame))
    // render the backdrop once; it doesn't move
    guard let bgCG = ctx.createCGImage(bg, from: bg.extent) else { throw RenderError("backdrop render failed") }
    return (img, size, CIImage(cgImage: bgCG), cg)
  }

  /// The edit's mixed voice (pieces + audio tracks, levelled and limited), 48 kHz mono: what "listen" transcribes (its
  /// two sides together, when they differ).
  public func voiceSamples() async throws -> [Float] {
    let v = try await VoiceBuilder(doc: doc, asset: { try self.asset($0) }).build()
    return v.samples == v.right ? v.samples : zip(v.samples, v.right).map { ($0 + $1) / 2 }
  }

  /// Loudness, peak, clipping, silence-gap and per-second speech-over-music margin inspection (`inspect_audio_mix`).
  public func inspectAudioMix(from: Double? = nil, to: Double? = nil) async throws -> AudioMixReport {
    try await VoiceBuilder(doc: doc, asset: { try self.asset($0) }).analyze(from: from, to: to)
  }

  /// A full-resolution SDR frame of a clip at t, orientation fixed (what freezes use; also served to the graphics page).
  /// A photo clip's file (nil for a video): what a page gets as it is when its transparency matters (a cut-out PNG).
  public func photoFile(_ clip: String) -> URL? {
    guard let url = media[clip], MediaKind.of(url) == .photo else { return nil }
    return url
  }

  public func stillFrame(clip: String, t: Double) async throws -> CGImage {
    if let url = media[clip], MediaKind.of(url) == .photo {
      guard let i = PhotoLoader.load(url) else { throw RenderError("can't read photo \(clip)") }
      return i
    }
    // (ordinary colour whatever is being saved)
    return try delivered(try await buffer(clip: clip, at: t, composition: try await composition(clip)))
  }

  /// One frame of a clip through `composition`, as the export reads it: ordinary colour (an HDR clip tone-mapped), or
  /// with `hdr` an HDR clip's frame as it's stored, for an HDR save.
  func buffer(clip: String, at t: Double, composition: AVVideoComposition, hdr: Bool = false) async throws -> CIImage {
    CIImage(cvPixelBuffer: try await SequentialReader.oneFrame(asset: try asset(clip), composition: composition, at: t, toneMapped: !hdr))
  }

  func delivered(_ img: CIImage) throws -> CGImage {
    guard let cg = ctx.createCGImage(img, from: img.extent, format: .BGRA8, colorSpace: outSpace) else { throw RenderError("frame render failed") }
    return cg
  }

  // MARK: single frames (render_preview, frame checks)

  public func frame(at t: Double, scale: Double = 0.5) async throws -> CGImage {
    // a single frame is always ordinary colour. (Never asked of a renderer in the middle of an HDR save: going back
    // to ordinary reading would close that save's readers under it.)
    if drawing > 0, savingHDR { throw RenderError("this renderer is saving in HDR: a single frame needs a renderer of its own") }
    setSaving(hdr: false)
    try await prepareReversed(around: t)
    var base: CIImage? = nil, size = CGSize.zero, crop: EditDocument.Rect? = nil
    footageHeldByReading = true
    if activeFreeze(at: t) == nil, case let ft = footageMoment(t), let s = source(at: ft) {
      let out = CGSize(width: (Double(doc.format.width) * scale).rounded(), height: (Double(doc.format.height) * scale).rounded())
      if photoFile(s.clip) != nil {
        let photo = CIImage(cgImage: try await stillFrame(clip:s.clip,t:s.time))
        base = photo; size = photo.extent.size; crop = s.crop
      } else {
        let r = reading(clip: s.clip, time: s.time, piece: piece(at: ft)?.piece)
        let composition = try await croppedComposition(s.clip, file: r.file, crop: s.crop, tilt: s.tilt, output: out, whole: reframed(at: ft) != nil || superResolved(s.clip))
        // A sped-up piece with Motion blur: the footage frames this frame passes, read as the save reads them, so its
        // smear is the save's
        if let (p, st) = piece(at: t), let mb = p.motionBlur, MotionBlurs.drawn(mb), MotionBlurs.rate(of: p, atSource: st) > 1 {
          let rate = MotionBlurs.rate(of: p, atSource: st), fps = Double(doc.format.fps), ends = passingEnds(p)
          let pick = framePick(at: ft, under: false, fps: fps)
          if let got = try await SequentialReader.passing(asset: try asset(r.file), composition: composition, at: r.time, half: pick?.half ?? (0.5 / fps), before: pick?.before,
                                                          window: { shown, step in Self.passingWindow(rate: rate, fps: fps, step: step, shown: shown, blur: mb, ends: ends, before: pick?.before) }) {
            base = CIImage(cvPixelBuffer: got.shown); size = base?.extent.size ?? .zero; crop = s.crop; shownFrameTime = got.time
            if got.frames.count >= 2, let w = got.window {
              passing = (at: st, step: got.step, passed: w.passed, frames: got.frames.map { (image: CIImage(cvPixelBuffer: $0.0), time: $0.1) })
            }
          }
        }
        if base == nil {
          let img = try await buffer(clip: r.file, at: r.time, composition: composition)
          base = img; size = img.extent.size; crop = s.crop
        }
      }
    }
    defer { passing = nil; shownFrameTime = nil; speakerPassing = nil; overlayPassing = [:]; shownSpeakerTime = nil }
    var layers: [Int: CIImage] = [:]
    if speakerOverBroll(at: t), let s = pieceSource(at: t) {
      let out = CGSize(width: (Double(doc.format.width) * scale).rounded(), height: (Double(doc.format.height) * scale).rounded())
      let r = reading(clip: s.clip, time: s.time, piece: piece(at: t, under: true)?.piece)
      let composition = try await croppedComposition(s.clip, file: r.file, crop: s.crop, tilt: s.tilt, output: out, whole: reframed(at: t, under: true) != nil || superResolved(s.clip))
      // sped up with Motion blur: the footage frames this frame passes, as the save reads them (as the main picture's)
      if let (p, st) = piece(at: t, under: true), let mb = p.motionBlur, MotionBlurs.drawn(mb), MotionBlurs.rate(of: p, atSource: st) > 1 {
        let rate = MotionBlurs.rate(of: p, atSource: st), fps = Double(doc.format.fps), ends = passingEnds(p)
        let pick = framePick(at: t, under: true, fps: fps)
        if let got = try await SequentialReader.passing(asset: try asset(r.file), composition: composition, at: r.time, half: pick?.half ?? (0.5 / fps), before: pick?.before,
                                                        window: { shown, step in Self.passingWindow(rate: rate, fps: fps, step: step, shown: shown, blur: mb, ends: ends, before: pick?.before) }) {
          layers[-1] = CIImage(cvPixelBuffer: got.shown); shownSpeakerTime = got.time
          if got.frames.count >= 2, let w = got.window { speakerPassing = (at: st, step: got.step, passed: w.passed, frames: got.frames.map { (image: CIImage(cvPixelBuffer: $0.0), time: $0.1) }) }
        }
      }
      if layers[-1] == nil { layers[-1] = try await buffer(clip: r.file, at: r.time, composition: composition) }
    }
    try await preparePartners(from: t, to: t + 0.001)
    if let q = transitionPartner(at: t), q.freeze == nil, let clip = q.clip {
      let out = CGSize(width: (Double(doc.format.width) * scale).rounded(), height: (Double(doc.format.height) * scale).rounded())
      let r = reading(clip: clip, time: partnerTime(q), piece: q.piece)
      layers[Self.partnerLayer] = try? await buffer(clip: r.file, at: r.time, composition: try await croppedComposition(clip, file: r.file, crop: q.crop, tilt: q.tilt, output: out, whole: reframed(at: q.proxy) != nil || superResolved(clip)))
    }
    for (i, b, box) in boxed(at: t) {
      guard let url = media[b.clip], MediaKind.of(url) != .photo else { continue }
      layers[i] = try await buffer(clip: b.clip, at: b.srcIn + t - b.from, composition: try await croppedComposition(b.clip, crop: b.crop, output: CGSize(width: (box.w * scale).rounded(), height: (box.h * scale).rounded())))
    }
    var overlayShownHere: [Int: Double] = [:]          // (the frame a sped-up overlay's read showed: its smear's)
    for (j, o) in clipOverlayVideos(at: t) {
      // (a reversed overlay's frame from its reversed copy: overlayReading)
      let r = overlayReading(o, at: t)
      let composition = try await wholeComposition(o.clip, file: r.file, output: try await clipOverlaySize(o, scale: scale))
      // sped up with Motion blur: the footage frames this frame passes, as the save reads them (a reversed one's from its
      // reversed copy, forwards, in the copy's times: overlayReading)
      let st = o.source(at: t)
      if overlayPasses(o, at: t), let mb = o.motionBlur {
        let rate = MotionBlurs.rate(of: o, atSource: st), fps = Double(doc.format.fps), ends = overlayPassingEnds(o)
        if let got = try await SequentialReader.passing(asset: try asset(r.file), composition: composition, at: r.time, half: 0.5 / fps, before: nil,
                                                        window: { shown, step in Self.passingWindow(rate: rate, fps: fps, step: step, shown: shown, blur: mb, ends: ends, before: nil) }) {
          layers[Self.clipOverlayLayer(j)] = CIImage(cvPixelBuffer: got.shown)
          overlayShownHere[j] = got.time                 // (its picture is that read's frame, smeared or not)
          if got.frames.count >= 2, let w = got.window {
            overlayPassing[j] = (step: got.step, passed: w.passed, frames: got.frames.map { (image: CIImage(cvPixelBuffer: $0.0), time: $0.1) })
          }
        }
      }
      if layers[Self.clipOverlayLayer(j)] == nil { layers[Self.clipOverlayLayer(j)] = try await buffer(clip: r.file, at: r.time, composition: composition) }
    }
    try await prepareMotionBlur(from: t, to: t + 0.001)
    motionMissing = false
    clipOverlayShown = [:]                              // (a single frame's overlays are read a 30th's middle on)
    for (j, s) in overlayShownHere { clipOverlayShown[j] = s }   // (but a sped-up one's smear from the frame its read showed)
    try await prepareStills(from: t, to: t + 0.001, scale: scale)
    let behind = cutoutActive(t) ? try await overlayBehind?(t) : nil
    let capOv = doc.captions?.layer != nil ? try await captionsOverlay?(t) : nil
    let capDiff = doc.captions?.layer != nil ? try await captionsDifference?(t) : nil
    let gcImages = try await gatherGraphicClips(at: t)
    var img = try compose(t: t, base: base, baseSize: size, crop: crop, scale: scale, layers: layers, cardsOver: behind != nil, captions: capOv, captionsDifference: capDiff, graphicClips: gcImages)
    if motionMissing { throw RenderError(MotionBlurs.interrupted(motionMissingClip)) }
    img = layered(img, behind: behind, front: try await overlay?(t), difference: try await overlayDifference?(t), t: t, scale: scale)
    // the whole frame, as a save writes it (`from: frame` there): an effect that leaves the frame's edges see-through
    // (Player 3 tilted or pitched back) shrinks the picture's extent, and the frame mustn't shrink with it
    let frame = CGRect(x: 0, y: 0, width: Double(doc.format.width) * scale, height: Double(doc.format.height) * scale)
    guard let cg = ctx.createCGImage(img, from: frame, format: .BGRA8, colorSpace: outSpace) else { throw RenderError("frame render failed") }
    return cg
  }

  /// The footage frames a frame of a sped-up piece with Motion blur passes (piece `p` at source time `st`, the frame
  /// showing `shown`, `step` apart), read by `reader` and kept in `passing` for its smear: the save's frame loop.
  func gatherPassing(_ p: EditDocument.Piece, at st: Double, blur mb: EditDocument.MotionBlur, shown: Double, step: Double, before: Double?,
                     reader: SequentialReader) {
    guard let w = Self.passingWindow(rate: MotionBlurs.rate(of: p, atSource: st), fps: Double(doc.format.fps), step: step, shown: shown,
                                     blur: mb, ends: passingEnds(p), before: before) else { return }
    let got = reader.framesImages(from: w.first, to: w.last)
    passing = (at: st, step: step, passed: w.passed, frames: got.map { (image: $0.0, time: $0.1) })
  }
  /// The piece's footage from its in point to its out, as read (its reversed copy's times when it has one).
  func passingEnds(_ p: EditDocument.Piece) -> [Double] {
    [reading(clip: p.clip, time: p.in, piece: p).time, reading(clip: p.clip, time: p.out, piece: p).time]
  }
  /// Which footage frames a frame of a sped-up piece passes: how many (its speed `rate`, times the footage's frame rate
  /// over the video's `fps`), and the times from the first to the last read for it round the frame showing `shown`,
  /// `step` apart: half the frames passed either side at Blur 100, no more than 10, never past the piece's own footage
  /// (`ends`: its in and out as read) or `before`. Nil when it passes fewer than two.
  static func passingWindow(rate: Double, fps: Double, step: Double, shown: Double, blur mb: EditDocument.MotionBlur, ends: [Double],
                            before: Double?) -> (first: Double, last: Double, passed: Double)? {
    let passed = rate / fps / step, half = min(10, max(1, passed / 2))
    let reach = MotionBlurs.spread(mb)
    let first = max(shown + (max(-10, reach.lo * half) - 0.5) * step, (ends.min() ?? 0) - 1e-4)
    let last = min(shown + (min(10, reach.hi * half) + 0.5) * step, (before ?? (ends.max() ?? .infinity)) - 1e-4)
    return passed >= 2 && last > first ? (first, last, passed) : nil
  }

  // MARK: export

  public func render(to url: URL, options o: RenderOptions = RenderOptions(), progress: ((Double) -> Void)? = nil) async throws -> RenderReport {
    defer { removeMadeCopies() }        // (the reversed copies it made for this render: ReversedFootage)
    return try await renderFrames(to: url, options: o, progress: progress).run()
  }

  /// The frames of `render`, then the rest (the encoder's last frames, the file's end) handed back to run separately,
  /// so a chunked render can start its next chunk while this one's file finishes.
  func renderFrames(to url: URL, options o: RenderOptions, chunkEncoder: ChunkEncoder? = nil, progress: ((Double) -> Void)? = nil) async throws -> RenderFinish {
    let t0 = Date()
    passing = nil; shownFrameTime = nil
    defer { passing = nil }
    let fps = Double(doc.format.fps), k = o.scale
    // a preset resolution (the export settings) takes a side that rounds odd down to even (encoders want even sizes);
    // every other render rounds as it always has
    let W = o.evenSize ? ExportSettings.presetSize(Double(doc.format.width) * k) : Int((Double(doc.format.width) * k).rounded())
    let H = o.evenSize ? ExportSettings.presetSize(Double(doc.format.height) * k) : Int((Double(doc.format.height) * k).rounded())
    let end = min(o.to ?? doc.duration, doc.duration), start = max(0, min(o.from, end))
    let frames = Int(((end - start) * fps).rounded())

    let tVoice = Date()
    let voice = o.audio ? try await VoiceBuilder(doc: doc, asset: { try self.asset($0) }).build() : (samples: [Float](), lufs: 0.0, limiterTouched: 0.0, gains: [String: Double](), right: [Float](), truePeak: Double?.none)
    let voiceBuild = Date().timeIntervalSince(tVoice)
    let a0 = Int(start * 48_000), a1 = min(voice.samples.count, voice.right.count, Int(end * 48_000))
    let pcm: [Float]
    let pcmRight: [Float]
    if a0 == 0 && a1 == voice.samples.count && a1 == voice.right.count {
      pcm = voice.samples
      pcmRight = voice.right
    } else if a1 > a0 {
      pcm = Array(voice.samples[a0..<a1])
      pcmRight = Array(voice.right[a0..<a1])
    } else {
      pcm = []
      pcmRight = []
    }

    let hdr = await savesHDR(o)
    setSaving(hdr: hdr)
    await prepareSuperResolution(scale: k)
    drawing += 1
    defer { drawing -= 1 }
    try? FileManager.default.removeItem(at: url)

    // Persistent VTCompressionSession path for SDR chunked encodes (zero per-chunk encoder teardown/restart).
    let activeChunkEncoder: ChunkEncoder? = (!hdr && !o.alpha && !o.audio && frames > 0 && chunkEncoder?.width == W && chunkEncoder?.height == H) ? chunkEncoder : nil
    let chunkID = activeChunkEncoder?.beginChunk(frameCount: frames)

    var writer: AVAssetWriter?
    var vIn: AVAssetWriterInput?
    var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    var audio: PCMFeeder?
    if activeChunkEncoder == nil {
      let madeWriter = try AVAssetWriter(outputURL: url, fileType: o.alpha ? .mov : .mp4)
      let hevc = hdr || W * H > 1920 * 1088              // above 1080p: HEVC (smaller files, the hardware's 4K path); HDR: always (H.264 can't hold it)
      let targetBps = o.videoBitrate ?? Int(Double(o.bitrate) * k * k)
      let codec: AVVideoCodecType = o.alpha ? .hevcWithAlpha : hevc ? .hevc : .h264
      func settings(_ compression: [String: Any]) -> [String: Any] {
        [AVVideoCodecKey: codec, AVVideoWidthKey: W, AVVideoHeightKey: H,
         AVVideoCompressionPropertiesKey: compression,
         AVVideoColorPropertiesKey: hdr
           ? [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
              AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020]
           : [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
              AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
              AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]]
      }
      var baseCompression: [String: Any] = [
        // no B-frames: chunks are joined without re-encoding, and reordered
        // frames give duplicate decode times at the joins
        AVVideoAllowFrameReorderingKey: false,
        AVVideoExpectedSourceFrameRateKey: doc.format.fps,
      ]
      if !hevc && !o.alpha { baseCompression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel }
      if hdr { baseCompression[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel as String }

      var compression = baseCompression
      if o.constantBitrate && !o.alpha {
        // Hardware CBR: prefer VideoToolbox ConstantBitRate when accepted by the writer;
        // fall back to AverageBitRate + 1s DataRateLimits if accepted, else plain AverageBitRate.
        var cbrCandidate = baseCompression
        cbrCandidate[kVTCompressionPropertyKey_ConstantBitRate as String] = targetBps
        if madeWriter.canApply(outputSettings: settings(cbrCandidate), forMediaType: .video) {
          compression = cbrCandidate
        } else {
          var cappedCandidate = baseCompression
          cappedCandidate[AVVideoAverageBitRateKey] = targetBps
          cappedCandidate[kVTCompressionPropertyKey_DataRateLimits as String] = [max(1, targetBps / 8), 1]
          if madeWriter.canApply(outputSettings: settings(cappedCandidate), forMediaType: .video) {
            compression = cappedCandidate
          } else {
            compression[AVVideoAverageBitRateKey] = targetBps
          }
        }
      } else {
        compression[AVVideoAverageBitRateKey] = targetBps
      }
      // (asked first: settings a writer can't take raise an exception when the input is made, and an HDR save needs
      // the 10-bit HEVC encoder)
      if hdr, !madeWriter.canApply(outputSettings: settings(compression), forMediaType: .video) { throw RenderError("this device can't save HDR video") }
      let madeVIn = AVAssetWriterInput(mediaType: .video, outputSettings: settings(compression))
      madeVIn.expectsMediaDataInRealTime = false
      // HDR frames are drawn straight into the encoder's own 10-bit format: handed RGB, it converts with the wrong
      // colour matrix (a red of 0.75, 0.20, 0.20 came back 0.72, 0.17, 0.20)
      let madeAdaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: madeVIn, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: hdr ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: W,
        kCVPixelBufferHeightKey as String: H, kCVPixelBufferIOSurfacePropertiesKey as String: [:]])
      let aIn = AVAssetWriterInput(mediaType: .audio, outputSettings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 192_000])
      aIn.expectsMediaDataInRealTime = false
      madeWriter.add(madeVIn); if o.audio { madeWriter.add(aIn) }
      guard madeWriter.startWriting() else { throw madeWriter.error ?? RenderError("writer failed to start") }
      madeWriter.startSession(atSourceTime: .zero)
      writer = madeWriter
      vIn = madeVIn
      adaptor = madeAdaptor
      audio = PCMFeeder(left: pcm, right: pcmRight, input: aIn, enabled: o.audio)
    }
    // a render that stops early (cancelled, or an error) leaves no half-written file
    var handedOff = false
    defer {
      if !handedOff {
        if let writer, writer.status == .writing { writer.cancelWriting() }
        try? FileManager.default.removeItem(at: url)
      }
    }

    let trace = ProcessInfo.processInfo.environment["VA_TRACE"] != nil || ProcessInfo.processInfo.arguments.contains("-trace")
    func tr(_ m: @autoclosure () -> String) { if trace { FileHandle.standardError.write("[render] \(m())\n".data(using: .utf8)!) } }
    var stage: [String: Double] = ["voice": voiceBuild]
    let outSize = CGSize(width: W, height: H)
    // Two frames in flight on the GPU so decode, Metal compose, and hardware encode stay overlapped.
    var inFlight: [(pb: CVPixelBuffer, frame: Int, task: CIRenderTask)] = []
    func appendOldestInFlight() throws {
      guard !inFlight.isEmpty else { return }
      let p = inFlight.removeFirst()
      _ = try p.task.waitUntilCompleted()
      if let enc = activeChunkEncoder, let cid = chunkID {
        let te = Date()
        try enc.encode(pixelBuffer: p.pb, chunkID: cid, localFrame: p.frame)
        stage["encoderWait", default: 0] += Date().timeIntervalSince(te)
      } else if let adaptor, let writer {
        if !adaptor.append(p.pb, withPresentationTime: CMTime(value: CMTimeValue(p.frame), timescale: CMTimeScale(doc.format.fps))) {
          throw writer.error ?? RenderError("append failed at frame \(p.frame)")
        }
      }
    }
    let tp = Date()
    footageHeldByReading = true
    try await prepareReversed()
    // Motion blur's movement before the stills: a transition's held frame and a pause still are drawn with it
    let tm = Date()
    // working a long clip's movement out takes a while: it's the first part of the bar when there's any to do
    let motionShare = motionBlurPending(from: start, to: end) ? 0.3 : 0
    try await prepareMotionBlur(from: start, to: end) { p in progress?(p * motionShare) }
    stage["motionBlur"] = Date().timeIntervalSince(tm)
    motionMissing = false
    try await prepareStills(from: start, to: end, scale: k)
    stage["prepare"] = Date().timeIntervalSince(tp)
    if motionMissing { throw RenderError(MotionBlurs.interrupted(motionMissingClip)) }
    for f in 0..<frames {
      try Task.checkCancellation()
      let t = start + Double(f) / fps
      mark = RenderMark(); mark.time = t
      // async steps first (opening a reader, waiting for the encoder), then one autorelease pool per frame:
      // without it every decoded frame stays alive until the loop ends (5.5 GB for 5 s; the app is killed).
      var src: (reader: SequentialReader, time: Double)? = nil
      var srcPick: (half: Double, before: Double?)? = nil, speakerPick: (half: Double, before: Double?)? = nil
      var layerSrc: [Int: (reader: SequentialReader, time: Double)] = [:]
      // the readers this frame needs: the main picture, and one per boxed B-roll video showing. Only those stay
      // open: each holds a HEVC decoder, and iPhone's media server resets (-11819) once about ten are open
      var wanted: [(key: String, clip: String, file: String, time: Double, crop: EditDocument.Rect?, tilt: Double, size: CGSize, layer: Int?, whole: Bool)] = []
      var sharedOverlayWithMain: [Int] = []
      var mainShare: (file: String, time: Double, size: CGSize)? = nil
      // (Stop motion holds the footage on a frame for a step: VideoEffectsClassic.swift, footageMoment)
      if activeFreeze(at: t) == nil, case let ft = footageMoment(t), let s = source(at: ft) {
        srcPick = framePick(at: ft, under: false, fps: fps)
        // (a reversed piece reads its reversed copy, forwards: `reading`; an Auto reframe's footage comes whole, one
        // reader however its crop moves)
        let r = reading(clip: s.clip, time: s.time, piece: piece(at: ft)?.piece)
        let whole = reframed(at: ft) != nil || superResolved(s.clip)   // (Super resolution's model: read as filmed)
        wanted.append(("\(r.file)|\(whole ? "whole" : s.crop.map { "\($0.x),\($0.y),\($0.w),\($0.h)" } ?? "c")|\(s.tilt)", s.clip, r.file, r.time, s.crop, s.tilt, outSize, nil, whole))
        if s.crop == nil, s.tilt == 0, !whole,
           srcPick?.before.map({ r.time + (srcPick?.half ?? 0.5 / fps) < $0 }) ?? true {
          mainShare = (r.file, r.time, outSize)
        }
      }
      for (i, b, box) in boxed(at: t) where layerStills[i] == nil {
        wanted.append(("\(b.clip)|box\(i)", b.clip, b.clip, b.srcIn + t - b.from, b.crop, 0, CGSize(width: (box.w * k).rounded(), height: (box.h * k).rounded()), i, false))
      }
      var overlaySlots: [String: Int] = [:]
      for (j, o) in clipOverlayVideos(at: t) {
        // (a reversed overlay reads its reversed copy, forwards: overlayReading)
        let r = overlayReading(o, at: t)
        let ovSize = try await clipOverlaySize(o, scale: k)
        // Reuse the main track's already-decoded frame when a duplicated full-frame overlay reads the exact same clip,
        // source timestamp, aspect ratio, and pixel size without Motion blur frame-gathering or Smooth slow-mo blending.
        let sameAspect = clipOverlayWholes[o.clip].map { whole in
          whole.width > 0 && whole.height > 0 && ovSize.height > 0
            && abs((whole.width / whole.height) - (ovSize.width / ovSize.height)) < 1e-3
        } ?? false
        if let m = mainShare, sameAspect, m.file == r.file, abs(m.time - r.time) < 1e-4, m.size == ovSize,
           !overlayPasses(o, at: t), o.smoothing(atSource: r.time) == nil {
          sharedOverlayWithMain.append(j)
        } else {
          // Key by (file, size, simultaneous slot) so consecutive cuts of the same overlay clip reuse one open reader
          // instead of closing and re-seeking large ProRes/HEVC files at every overlay cut.
          let baseKey = "\(r.file)|overlay|\(Int(ovSize.width))x\(Int(ovSize.height))"
          let slot = overlaySlots[baseKey, default: 0]
          overlaySlots[baseKey] = slot + 1
          wanted.append(("\(baseKey)|\(slot)", o.clip, r.file, r.time, nil, 0, ovSize, Self.clipOverlayLayer(j), false))
        }
      }
      // a blending transition's other shot, read past its trim (the outgoing one) or from before it (the incoming one)
      if let q = transitionPartner(at: t), q.freeze == nil, let clip = q.clip {
        let r = reading(clip: clip, time: partnerTime(q), piece: q.piece)
        let whole = reframed(at: q.proxy) != nil || superResolved(clip)
        wanted.append(("\(r.file)|partner|\(whole ? "whole" : q.crop.map { "\($0.x),\($0.y),\($0.w),\($0.h)" } ?? "c")|\(q.tilt)", clip, r.file, r.time, q.crop, q.tilt, outSize, Self.partnerLayer, whole))
      }
      if speakerOverBroll(at: t), let s = pieceSource(at: t) {
        speakerPick = framePick(at: t, under: true, fps: fps)
        let r = reading(clip: s.clip, time: s.time, piece: piece(at: t, under: true)?.piece)
        let whole = reframed(at: t, under: true) != nil || superResolved(s.clip)
        wanted.append(("\(r.file)|speaker|\(s.tilt)\(whole ? "|whole" : "")", s.clip, r.file, r.time, s.crop, s.tilt, outSize, -1, whole))
      }
      for key in readers.keys where !wanted.contains(where: { $0.key == key }) { readers[key]!.reader.cancelReading(); readers[key] = nil }
      for w in wanted {
        if readers[w.key] == nil || !(readers[w.key]!.covers(w.time)) {
          markReading(w.clip, file: w.file, layer: w.layer, at: t)
          readers[w.key]?.reader.cancelReading()
          let to = Date()
          // a transition's other shot that can't be read is left out (the outgoing one's held last frame, or no blend
          // before the cut), as a single frame leaves it, rather than failing the save
          if w.layer == Self.partnerLayer {
            do {
              let (assetObj, meta) = try await loadAssetMeta(w.file)
              if let plan = directTrackPlan(w.clip, meta: meta, crop: w.crop, tilt: w.tilt, output: w.size, whole: w.whole),
                 let track = meta.tracks.first,
                 meta.transfer == nil || !savingHDR ? (meta.transfer == nil || HDRToneMap.cube(meta.transfer!, again: true) != nil) : true {
                readers[w.key] = try SequentialReader(asset: assetObj, track: track, from: w.time, to: w.time + 30,
                                                      lastFrame: meta.videoEnd, outputSize: plan.size, ciTransform: plan.ciTransform,
                                                      transfer: meta.transfer, toneMapped: !savingHDR, context: ctx)
              } else {
                let comp = try await croppedComposition(w.clip, file: w.file, crop: w.crop, tilt: w.tilt, output: w.size, whole: w.whole)
                readers[w.key] = try SequentialReader(asset: assetObj, composition: comp, from: w.time, to: w.time + 30,
                                                      duration: meta.duration, tracks: meta.tracks, toneMapped: !savingHDR, context: ctx)
              }
              readers[w.key]!.halfFrame = 0.5 / fps
            } catch is CancellationError { throw CancellationError() } catch { readers[w.key] = nil; continue }
            layerSrc[w.layer!] = (readers[w.key]!, w.time)
            continue
          }
          let (assetObj, meta) = try await loadAssetMeta(w.file)
          let rate = meta.fps
          // The main track's piece sped up with Motion blur (or the speaker over a B-roll, or an overlay video, a
          // reversed one through its copy): read from far enough back for the footage frames its smear reaches before the
          // frame showing (at most 10 of them and a frame and a half more, less the tenth of a second the reader steps
          // back anyway: none for high-frame-rate footage). Past 30x every frame of the video jumps over a second and a
          // reader starts again here: from only a tenth of a second back it had none of them, and the smear came out
          // one-sided
          var fast = false
          if w.layer == nil, let (p, st) = piece(at: t) {
            fast = MotionBlurs.drawn(p.motionBlur) && MotionBlurs.rate(of: p, atSource: st) > 1
          } else if w.layer == -1, let (p, st) = piece(at: t, under: true) {
            fast = MotionBlurs.drawn(p.motionBlur) && MotionBlurs.rate(of: p, atSource: st) > 1
          } else if let l = w.layer, l >= Self.clipOverlayLayer(0), doc.clipOverlays.indices.contains(l - Self.clipOverlayLayer(0)) {
            let o = doc.clipOverlays[l - Self.clipOverlayLayer(0)]
            fast = overlayPasses(o, at: t)
          }
          let back = fast ? max(0, 11.5 / (rate > 1 ? rate : 24) - 0.1) : 0
          if let plan = directTrackPlan(w.clip, meta: meta, crop: w.crop, tilt: w.tilt, output: w.size, whole: w.whole),
             let track = meta.tracks.first,
             (meta.transfer == nil || savingHDR || HDRToneMap.cube(meta.transfer!, again: true) != nil) {
            readers[w.key] = try SequentialReader(asset: assetObj, track: track, from: max(0, w.time - back), to: w.time + 30,
                                                  lastFrame: meta.videoEnd, outputSize: plan.size, ciTransform: plan.ciTransform,
                                                  transfer: meta.transfer, toneMapped: !savingHDR, context: ctx)
          } else {
            let comp = try await croppedComposition(w.clip, file: w.file, crop: w.crop, tilt: w.tilt, output: w.size, whole: w.whole)
            readers[w.key] = try SequentialReader(asset: assetObj, composition: comp, from: max(0, w.time - back), to: w.time + 30,
                                                  duration: meta.duration, tracks: meta.tracks, toneMapped: !savingHDR, context: ctx)
          }
          readers[w.key]!.halfFrame = 0.5 / fps               // the frame showing at the middle of each output frame
          // where the middle falls exactly on a footage frame's start (60 fps footage at 30, 50 at 25: every frame), the
          // later one, not whichever the rounding picks; 30 fps footage at 30 keeps its rule to the bit
          if !(fps == 30 && (29...31).contains(rate)) { readers[w.key]!.tieBreak = Self.tieBreak }
          stage["readerOpen", default: 0] += Date().timeIntervalSince(to)
        }
        if let l = w.layer { layerSrc[l] = (readers[w.key]!, w.time) } else { src = (readers[w.key]!, w.time) }
      }
      if let vIn, let writer {
        let te = Date()
        while !vIn.isReadyForMoreMediaData {
          if writer.status == .failed { throw writer.error ?? RenderError("writer failed") }
          audio?.feed(until: .infinity)   // the writer holds video until it has audio far enough ahead
          try await Task.sleep(nanoseconds: 250_000)
        }
        stage["encoderWait", default: 0] += Date().timeIntervalSince(te)
      }
      tr("f\(f)")
      let tw = Date()
      let ov = try await overlay?(t)
      let ovBehind = cutoutActive(t) ? try await overlayBehind?(t) : nil
      let ovDifference = try await overlayDifference?(t)
      let capOv = doc.captions?.layer != nil ? try await captionsOverlay?(t) : nil
      let capDiff = doc.captions?.layer != nil ? try await captionsDifference?(t) : nil
      let gcImages = try await gatherGraphicClips(at: t)
      stage["overlayWait", default: 0] += Date().timeIntervalSince(tw)
      let tc = Date()
      try autoreleasepool {
        var base: CIImage? = nil, size = CGSize.zero
        acrossFrames = false
        passing = nil
        // (a sped-up piece with Motion blur: its frames read past kept, for the smear below)
        let gathering: (p: EditDocument.Piece, st: Double, mb: EditDocument.MotionBlur)? = piece(at: t).flatMap { p, st in
          p.motionBlur.flatMap { mb in MotionBlurs.drawn(mb) && MotionBlurs.rate(of: p, atSource: st) > 1 ? (p, st, mb) : nil }
        }
        if let src, let g = gathering { src.reader.keepsPassed = max(src.reader.keepsPassed, min(3, 2 * MotionBlurs.rate(of: g.p, atSource: g.st) / fps + 0.2)) }
        shownFrameTime = nil; shownSpeakerTime = nil; clipOverlayShown = [:]
        speakerPassing = nil; overlayPassing = [:]
        // (the speaker's and the overlays' readers keep the frames they read past too, where they're sped up with Motion blur)
        for (i, l) in layerSrc {
          if i == -1, let (p, st) = piece(at: t, under: true), MotionBlurs.drawn(p.motionBlur), MotionBlurs.rate(of: p, atSource: st) > 1 {
            l.reader.keepsPassed = max(l.reader.keepsPassed, min(3, 2 * MotionBlurs.rate(of: p, atSource: st) / fps + 0.2))
          } else if i >= Self.clipOverlayLayer(0), doc.clipOverlays.indices.contains(i - Self.clipOverlayLayer(0)) {
            let o = doc.clipOverlays[i - Self.clipOverlayLayer(0)]
            if overlayPasses(o, at: t) { l.reader.keepsPassed = max(l.reader.keepsPassed, min(3, 2 * MotionBlurs.rate(of: o, atSource: o.source(at: t)) / fps + 0.2)) }
          }
        }
        var rawMain: CIImage? = nil
        if let src, let (imgMain, rawPB, sz) = src.reader.frameImage(at: src.time, half: srcPick?.half, before: srcPick?.before) {
          rawMain = imgMain
          base = imgMain; size = sz
          shownFrameTime = src.reader.shownTime
          // A sped-up piece with Motion blur: the footage frames this frame of the video passes, for its smear
          if let (p, st, mb) = gathering, let shown = shownFrameTime, let step = src.reader.frameStep {
            gatherPassing(p, at: st, blur: mb, shown: shown, step: step, before: srcPick?.before, reader: src.reader)
          }
          // (an HDR clip's frame in an HDR save: the frame processor is handed it in HLG's encoding, so its in-between
          // frames and its noise reduction keep what's brighter than white and colours past ordinary colour: FrameBetween)
          // (an HDR clip's frame left as stored in an ordinary save, where it couldn't be tone-mapped: blended and not
          // denoised across frames, as before)
          let rawFmt = CVPixelBufferGetPixelFormatType(rawPB)
          let rawStored = rawFmt == kCVPixelFormatType_ARGB2101010LEPacked || rawFmt == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
          let asHDR = rawStored && savingHDR, plain = rawStored && !savingHDR && !src.reader.isToneMapping
          if let (p, st) = piece(at: t), let smooth = Self.smoothing(p, atSource: st) {
            if smooth == .flow, !plain, let (a, b, w) = src.reader.around(src.time) {
              let ia = CIImage(cvPixelBuffer: a), ib = CIImage(cvPixelBuffer: b)
              base = w <= 0.01 ? ia : w >= 0.99 ? ib
                : frameBetween(sz)?.frame(ia, ib, at: w, hdr: asHDR) ?? EditDocument.blended(ia, ib, w)
            } else if let (ia, ib, w) = src.reader.aroundImages(src.time) {
              base = w <= 0.01 ? ia : w >= 0.99 ? ib : EditDocument.blended(ia, ib, w)
            }
          } else if !plain, let (p, _) = piece(at: t), let q = p.quality {
            if let d = q.denoise, d > 0, let (a, b, w) = src.reader.neighbours(),
                      let clean = frameBetween(sz)?.denoised(CIImage(cvPixelBuffer: a), CIImage(cvPixelBuffer: src.reader.ordinaryBuffer(rawPB)), CIImage(cvPixelBuffer: b), at: w, level: d, hdr: asHDR) {
              // Reduce image noise across frames; Quality.applied then only takes a little more out
              base = clean; acrossFrames = true
            }
          }
        }
        var layers: [Int: CIImage] = [:]
        if let rawMain {
          for j in sharedOverlayWithMain {
            layers[Self.clipOverlayLayer(j)] = rawMain
            if let shown = shownFrameTime { clipOverlayShown[j] = shown }
          }
        }
        for (i, l) in layerSrc {
          let pick = i == -1 ? speakerPick : nil
          if let (imgLayer, rawPB, sz) = l.reader.frameImage(at: l.time, half: pick?.half, before: pick?.before) {
            layers[i] = imgLayer
            if i == -1 { shownSpeakerTime = l.reader.shownTime }
            // sped up with Motion blur: the footage frames this frame passes, for its smear (as the main picture's)
            if i == -1, let (p, st) = piece(at: t, under: true), let mb = p.motionBlur, MotionBlurs.drawn(mb), MotionBlurs.rate(of: p, atSource: st) > 1,
               let shown = l.reader.shownTime, let step = l.reader.frameStep,
               let w = Self.passingWindow(rate: MotionBlurs.rate(of: p, atSource: st), fps: fps, step: step, shown: shown, blur: mb, ends: passingEnds(p), before: pick?.before) {
              speakerPassing = (at: st, step: step, passed: w.passed, frames: l.reader.framesImages(from: w.first, to: w.last).map { (image: $0.0, time: $0.1) })
            }
            if i >= Self.clipOverlayLayer(0), doc.clipOverlays.indices.contains(i - Self.clipOverlayLayer(0)), let shown = l.reader.shownTime, let step = l.reader.frameStep {
              let o = doc.clipOverlays[i - Self.clipOverlayLayer(0)], st = o.source(at: t)
              if overlayPasses(o, at: t), let mb = o.motionBlur,
                 let w = Self.passingWindow(rate: MotionBlurs.rate(of: o, atSource: st), fps: fps, step: step, shown: shown, blur: mb, ends: overlayPassingEnds(o), before: nil) {
                overlayPassing[i - Self.clipOverlayLayer(0)] = (step: step, passed: w.passed, frames: l.reader.framesImages(from: w.first, to: w.last).map { (image: $0.0, time: $0.1) })
              }
            }
            // (the second its reader showed: a reversed overlay's is its copy's, where its movement and frames passed are
            // kept and read: overlayMotionSource)
            if i >= Self.clipOverlayLayer(0), let shown = l.reader.shownTime { clipOverlayShown[i - Self.clipOverlayLayer(0)] = shown }
            // An overlay's Smooth slow-mo: where it's slowed, its frame made between the two either side of its time, as
            // a piece's (followed motion for Better quality, blended for Faster process and where the frame processor
            // isn't supported, or an HDR frame left as stored in an ordinary save)
            let j = i - Self.clipOverlayLayer(0)
            // (its frame processor is kept while it's on a slowed stretch, whether or not this very frame needs making)
            if j >= 0, doc.clipOverlays.indices.contains(j), doc.clipOverlays[j].smoothing(atSource: l.time) == .flow { overlayBetweensWanted.insert(Self.betweenKey(sz)) }
            if j >= 0, doc.clipOverlays.indices.contains(j), let smooth = doc.clipOverlays[j].smoothing(atSource: l.time) {
              let rawFmt = CVPixelBufferGetPixelFormatType(rawPB)
              let rawStored = rawFmt == kCVPixelFormatType_ARGB2101010LEPacked || rawFmt == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
              let plain = rawStored && !savingHDR && !l.reader.isToneMapping
              if smooth == .flow, !plain, let (a, b, w) = l.reader.around(l.time) {
                let ia = CIImage(cvPixelBuffer: a), ib = CIImage(cvPixelBuffer: b)
                layers[i] = w <= 0.01 ? ia : w >= 0.99 ? ib
                  : overlayFrameBetween(sz)?.frame(ia, ib, at: w, hdr: rawStored && savingHDR) ?? EditDocument.blended(ia, ib, w)
              } else if let (ia, ib, w) = l.reader.aroundImages(l.time) {
                layers[i] = w <= 0.01 ? ia : w >= 0.99 ? ib : EditDocument.blended(ia, ib, w)
              }
            }
          }
        }
        // an overlay's frame processor goes once no overlay showing wants it (each is a VideoToolbox session of its size:
        // only those in use are kept, however many slowed overlays the video has one after another)
        if !overlayBetweens.isEmpty { overlayBetweens = overlayBetweens.filter { overlayBetweensWanted.contains($0.key) } }
        overlayBetweensWanted.removeAll(keepingCapacity: true)
        let td = Date()
        stage["decode", default: 0] += td.timeIntervalSince(tc)
        var img = try compose(t: t, base: base, baseSize: size, crop: nil, scale: k, layers: layers, cardsOver: ovBehind != nil, captions: capOv, captionsDifference: capDiff, graphicClips: gcImages)
        // never a frame drawn sharp in a blurred export (nor a chunk kept under a blurred key): the render fails instead
        if motionMissing { throw RenderError(MotionBlurs.interrupted(motionMissingClip)) }
        img = layered(img, behind: ovBehind, front: ov, difference: ovDifference, t: t, scale: k)
        let pb: CVPixelBuffer
        if let enc = activeChunkEncoder {
          pb = try enc.nextPixelBuffer()
        } else if let pool = adaptor?.pixelBufferPool {
          var alloc: CVPixelBuffer?
          CVPixelBufferPoolCreatePixelBuffer(nil, pool, &alloc)
          guard let alloc else { throw RenderError("pixel buffer alloc failed") }
          pb = alloc
        } else {
          throw writer?.error ?? RenderError("no pixel buffer pool")
        }
        let dest = CIRenderDestination(pixelBuffer: pb)
        dest.colorSpace = hdr ? PictureColor.hdrDelivery : outSpace
        let task = try ctx.startTask(toRender: img, to: dest)
        let tg = Date()
        stage["compose", default: 0] += tg.timeIntervalSince(td)
        inFlight.append((pb, f, task))
        if inFlight.count >= 2 {
          try appendOldestInFlight()
        }
        stage["gpuWait", default: 0] += Date().timeIntervalSince(tg)
        audio?.feed(until: t + 1)
      }
      stage["composeRender", default: 0] += Date().timeIntervalSince(tc)
      if f % 15 == 0 { progress?(motionShare + (1 - motionShare) * Double(f) / Double(frames)) }
    }
    while !inFlight.isEmpty {
      if let vIn {
        while !vIn.isReadyForMoreMediaData { audio?.feed(until: .infinity); try await Task.sleep(nanoseconds: 250_000) }
      }
      try appendOldestInFlight()
    }
    if !o.keepReaders { closeReaders() }
    let stages = stage
    let fpsInt = doc.format.fps
    if let enc = activeChunkEncoder, let cid = chunkID {
      handedOff = true
      return RenderFinish {
        var stage = stages
        let tf = Date()
        let samples = try await enc.awaitChunk(cid)
        try await ChunkEncoder.muxChunk(samples: samples, fps: fpsInt, to: url)
        stage["finish"] = Date().timeIntervalSince(tf)
        progress?(1)
        return RenderReport(frames: frames, seconds: end - start, renderSeconds: (Date().timeIntervalSince(t0) * 10).rounded() / 10,
                            lufs: (voice.lufs * 10).rounded() / 10, limiterTouched: voice.limiterTouched, clipGainsDb: voice.gains,
                            stageSeconds: stage.mapValues { ($0 * 10).rounded() / 10 }, truePeak: voice.truePeak.map { ($0 * 10).rounded() / 10 })
      }
    }
    guard let writer, let vIn, let audio else { throw RenderError("writer missing") }
    vIn.markAsFinished()
    handedOff = true
    return RenderFinish {
      var stage = stages
      var finished = false
      defer { if !finished { if writer.status == .writing { writer.cancelWriting() }; try? FileManager.default.removeItem(at: url) } }
      while !audio.done {
        if writer.status == .failed { throw writer.error ?? RenderError("writer failed") }
        if let e = audio.error { throw RenderError("audio append failed at \(audio.pos) samples: \(e)") }
        audio.feed(until: .infinity)
        if !audio.done { try await Task.sleep(nanoseconds: 250_000) }
      }
      let tf = Date()
      await writer.finishWriting()
      stage["finish"] = Date().timeIntervalSince(tf)
      if writer.status != .completed { throw writer.error ?? RenderError("writer status \(writer.status.rawValue)") }
      finished = true
      progress?(1)
      return RenderReport(frames: frames, seconds: end - start, renderSeconds: (Date().timeIntervalSince(t0) * 10).rounded() / 10,
                          lufs: (voice.lufs * 10).rounded() / 10, limiterTouched: voice.limiterTouched, clipGainsDb: voice.gains,
                          stageSeconds: stage.mapValues { ($0 * 10).rounded() / 10 }, truePeak: voice.truePeak.map { ($0 * 10).rounded() / 10 })
    }
  }

  /// Closes the readers a `keepReaders` render left open.
  public func closeReaders() {
    for r in readers.values { r.reader.cancelReading() }
    readers.removeAll()
  }
}

/// The end of a render whose frames are all in (`Renderer.renderFrames`): it touches only that render's writer, so
/// it can run while the same renderer starts its next render.
struct RenderFinish: @unchecked Sendable {
  let run: () async throws -> RenderReport
}

extension Renderer {
  /// Runs renderer work on a background thread. The render loop blocks on AVAssetReader, which needs the main thread
  /// free (run on it, a phone's watchdog killed the app at about frame 100).
  /// Cancelling the caller cancels the work.
  /// `priority`: a render nobody is waiting on yet (the app's render while the AI works) passes `.utility`, so it yields
  /// the cores to the editor, the AI and the rest of the computer.
  public static func offMain<T>(priority: TaskPriority = .userInitiated, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
    let task = Task.detached(priority: priority) { try await work() }
    return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
  }
}

/// A private copy of a reader buffer, attachments included, so it survives the reader closing.
enum PixelCopy {
  static func detach(_ src: CVPixelBuffer) -> CVPixelBuffer {
    let w = CVPixelBufferGetWidth(src), h = CVPixelBufferGetHeight(src)
    var dst: CVPixelBuffer?
    CVPixelBufferCreate(kCFAllocatorDefault, w, h, CVPixelBufferGetPixelFormatType(src),
                        [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &dst)
    guard let dst else { return src }
    CVPixelBufferLockBaseAddress(src, .readOnly)
    CVPixelBufferLockBaseAddress(dst, [])
    defer { CVPixelBufferUnlockBaseAddress(src, .readOnly); CVPixelBufferUnlockBaseAddress(dst, []) }
    if let s = CVPixelBufferGetBaseAddress(src), let d = CVPixelBufferGetBaseAddress(dst) {
      let srcRow = CVPixelBufferGetBytesPerRow(src), dstRow = CVPixelBufferGetBytesPerRow(dst)
      let n = min(srcRow, dstRow)
      for y in 0..<h {
        memcpy(d.advanced(by: y * dstRow), s.advanced(by: y * srcRow), n)
      }
    }
    if let atts = CVBufferCopyAttachments(src, .shouldPropagate) {
      CVBufferSetAttachments(dst, atts, .shouldPropagate)
    }
    return dst
  }
}

public struct RenderError: LocalizedError {
  public var errorDescription: String?
  public init(_ s: String) { errorDescription = s }
}

/// One working space and one delivery space for every picture: Core Image composites in linear light, and the
/// frame that previews, thumbnails and the encoder share is SDR Rec.709 (the same tags the file is written with).
public enum PictureColor {
  static let working = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
  /// The Rec.709 space Core Image reads a video frame with: the colour space Core Video makes from a frame's Rec.709
  /// tags (every ordinary frame the renderer reads comes tagged so, and Core Image reads it by them). Written back
  /// into that same space, footage comes out as it went in.
  static let delivery: CGColorSpace = {
    let tags = [kCVImageBufferColorPrimariesKey: kCVImageBufferColorPrimaries_ITU_R_709_2, kCVImageBufferTransferFunctionKey: kCVImageBufferTransferFunction_ITU_R_709_2,
                kCVImageBufferYCbCrMatrixKey: kCVImageBufferYCbCrMatrix_ITU_R_709_2] as CFDictionary
    return CVImageBufferCreateColorSpaceFromAttachments(tags)?.takeRetainedValue() ?? CGColorSpace(name: CGColorSpace.itur_709)!
  }()
  /// An HDR save's frames: HLG, Rec.2020. Core Image puts ordinary white at HLG's reference white (a signal of 0.75,
  /// 203 nits) and lets footage run to its peak, 4.9 times that.
  static let hdrDelivery = CGColorSpace(name: CGColorSpace.itur_2100_HLG)!
  public static let context: CIContext = {
    let opts: [CIContextOption: Any] = [.workingColorSpace: working, .cacheIntermediates: false]
    let dev = MTLCreateSystemDefaultDevice()
    return dev.map { CIContext(mtlDevice: $0, options: opts) } ?? CIContext(options: opts)
  }()
  /// Dedicated Metal command-queue-backed CIContext so parallel export workers never contend on a shared CIContext lock.
  static func makeWorkerContext() -> CIContext {
    let opts: [CIContextOption: Any] = [.workingColorSpace: working, .cacheIntermediates: false]
    if let dev = MTLCreateSystemDefaultDevice(), let queue = dev.makeCommandQueue() {
      return CIContext(mtlCommandQueue: queue, options: opts)
    }
    return context
  }
}

/// SDR Rec.709 video composition, with an optional extra clockwise rotation. Shared by the proxy, the renderer and
/// stills. Whatever is given it turns HLG and Dolby Vision into Rec.709 by itself (tone-mapped), but for the first
/// frame of each read, which comes through as it's stored (macOS 27; HDRToneMap): so the renderer and stills ask for
/// an HDR clip `asStored` and tone-map every frame themselves, and what plays one draws through FrameCompositor.
public enum SDRComposition {
  /// Core Video's Rec.709 color space used by FrameCompositor and freezeStill so SDR photo previews match video cuts without a gamma jump.
  public static var deliveryColorSpace: CGColorSpace { PictureColor.delivery }
  /// `crop` (display pixels after rotation) and `output` bake a crop-and-scale into the composition.
  /// `output` on its own scales the whole frame to that size.
  /// `asStored`: an HDR clip is handed over in its own colours (HLG or PQ, Rec.2020), not converted, and whoever reads
  /// it tone-maps it for an ordinary picture (HDRToneMap) or keeps it for an HDR save; an ordinary clip is read as
  /// ever. The renderer and stills read this way. Left to convert an HDR clip to Rec.709 itself, the system hands the
  /// first frame of every read over unconverted (macOS 27; a saved video's first frame of a clip used from its very
  /// start was pale and bright, and so was a still of a clip's first moments). And its own way of bringing an
  /// ordinary clip up to HLG puts white at HDR's peak, so ordinary clips are never read as HDR: Core Image holds
  /// ordinary white and HLG's reference white at the same level, and a frame's layers meet there.
  public static func make(_ asset: AVAsset, extraRotation: Int = 0, crop: CGRect? = nil, output: CGSize? = nil, asStored: Bool = false) async throws -> AVVideoComposition {
    let comp = try await AVMutableVideoComposition.videoComposition(withPropertiesOf: asset)
    if extraRotation % 360 != 0 || crop != nil || output != nil, let track = try await asset.loadTracks(withMediaType: .video).first {
      let (size, xf, range) = try await track.load(.naturalSize, .preferredTransform, .timeRange)
      let t = xf.concatenating(CGAffineTransform(rotationAngle: CGFloat(extraRotation) * .pi / 180))
      let r = CGRect(origin: .zero, size: size).applying(t)
      var place = t.concatenating(CGAffineTransform(translationX: -r.minX, y: -r.minY))
      var render = CGSize(width: abs(r.width).rounded(), height: abs(r.height).rounded())
      if let output {
        let from = crop ?? CGRect(origin: .zero, size: render)
        place = place.concatenating(CGAffineTransform(translationX: -from.minX, y: -from.minY))
                     .concatenating(CGAffineTransform(scaleX: output.width / from.width, y: output.height / from.height))
        render = output
      }
      let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
      layer.setTransform(place, at: .zero)
      let ins = AVMutableVideoCompositionInstruction()
      ins.timeRange = range
      ins.layerInstructions = [layer]
      comp.instructions = [ins]
      comp.renderSize = render
    }
    if asStored, let transfer = await HDRToneMap.transfer(of: asset) {
      comp.colorPrimaries = AVVideoColorPrimaries_ITU_R_2020
      comp.colorTransferFunction = transfer == .hlg ? AVVideoTransferFunction_ITU_R_2100_HLG : AVVideoTransferFunction_SMPTE_ST_2084_PQ
      comp.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_2020
      return comp
    }
    comp.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
    // a clip tagged with the sRGB curve handed over with its values as coded (no conversion to Rec.709's curve, which
    // darkens it): its frames are taken as Rec.709's as they're read (SequentialReader, SRGBVideo)
    let srgb = asStored ? await SRGBVideo.tagged(asset) : false
    comp.colorTransferFunction = srgb ? AVVideoTransferFunction_IEC_sRGB : AVVideoTransferFunction_ITU_R_709_2
    comp.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
    return comp
  }
}

extension Renderer {
  /// How a slowed piece's in-between frames are made at source time `st`, nil where none are: its Smooth slow-mo, else
  /// Video quality's Optical flow (made by following the motion). Only where it plays slower than normal (a curve's
  /// fast stretches keep the footage's own frames).
  static func smoothing(_ p: EditDocument.Piece, atSource st: Double) -> SmoothSlowMo? {
    guard let way = p.smoothing ?? ((p.quality?.flow ?? 0) > 0 && p.slowed ? .flow : nil) else { return nil }
    let v = p.curved.map { $0.speed(atSource: p.playedOffset(st), span: p.out - p.in) } ?? p.rate
    return v < 1 ? way : nil
  }

  static func betweenKey(_ size: CGSize) -> String { "\(Int(size.width))x\(Int(size.height))" }

  /// The frame processor for an overlay's frames of `size` (one a size, made once and kept beside the main clip's while
  /// an overlay showing is on a slowed stretch, so two sizes in the same frame don't make each other's again; let go
  /// by renderFrames once none wants it; nil where it isn't supported).
  func overlayFrameBetween(_ size: CGSize) -> FrameBetween? {
    let key = Self.betweenKey(size)
    if let b = overlayBetweens[key] { return b }
    guard !betweenFailed.contains("overlay:" + key) else { return nil }
    let made = FrameBetween(size: size, context: ctx)
    if made == nil { betweenFailed.insert("overlay:" + key) } else { overlayBetweens[key] = made }
    return made
  }

  /// The frame processor for frames of `size` (made once; nil where it isn't supported).
  func frameBetween(_ size: CGSize) -> FrameBetween? {
    if let b = between, b.size == size { return b }
    let key = "\(Int(size.width))x\(Int(size.height))"
    guard !betweenFailed.contains(key) else { return nil }
    between = FrameBetween(size: size, context: ctx)
    if between == nil { betweenFailed.insert(key) }
    return between
  }
}

/// Reads one clip forward through its composition (SDRComposition) and hands out the frame showing at a source time:
/// an ordinary Rec.709 frame, or for an HDR save an HDR clip's as it's stored.
final class SequentialReader {
  let reader: AVAssetReader
  let output: AVAssetReaderOutput
  let from: Double, to: Double
  let lastFrame: Double              // where the clip's picture ends (seconds); later times hold its last frame
  let size: CGSize
  /// Core Image (y-up) transform applied lazily on direct track reads (nil when `AVAssetReaderVideoCompositionOutput` already transformed).
  private let ciTransform: CGAffineTransform?
  /// Whether this reader outputs raw hardware track buffers directly (bypassing `VTMetalTransferSession`).
  private let directTrack: Bool
  /// The HDR curve of the frames handed over as stored, when they're to be made ordinary as they're read.
  private let toneMap: HDRToneMap.Transfer?
  private let context: CIContext
  /// Those frames made ordinary: only the ones handed out (a sped-up piece passes most by), the last few kept.
  private var made: [(stored: CVPixelBuffer, ordinary: CVPixelBuffer)] = []
  private var previous: (CVPixelBuffer, Double)?
  private var current: (CVPixelBuffer, Double)?
  private var next: (CVPixelBuffer, Double)?
  private var lastAsked: Double
  /// Frames read past and frames read ahead, kept while a sped-up piece with Motion blur needs the footage frames a frame
  /// of the video passes: this many seconds back are kept.
  var keepsPassed = 0.0
  private var passed: [(CVPixelBuffer, Double)] = []
  private var pending: [(CVPixelBuffer, Double)] = []
  /// The frames either side of the time `frame(at:)` was last asked for: the last at or before it and the first after.
  private var straddle: (at: Double, below: (CVPixelBuffer, Double)?, above: (CVPixelBuffer, Double)?)?
  /// The frames passed on the way, from the last at or before the time asked on (a few at most: those within half an
  /// output frame after it).
  private var trail: [(CVPixelBuffer, Double)] = []

  /// Fast direct-track initializer: decodes raw NV12 / 10-bit YUV straight from the hardware Media Engine without
  /// `AVAssetReaderVideoCompositionOutput` / `VTMetalTransferSessionCompositeImageSync`, fusing orientation, crop,
  /// scale, and HDR tone-mapping directly into Core Image's single Metal pass.
  init(asset: AVAsset, track: AVAssetTrack, from: Double, to: Double, lastFrame: Double, outputSize: CGSize,
       ciTransform: CGAffineTransform, transfer: HDRToneMap.Transfer?, toneMapped: Bool, context: CIContext = PictureColor.context) throws {
    self.context = context
    self.directTrack = true
    self.ciTransform = ciTransform
    self.lastFrame = lastFrame
    self.to = min(lastFrame, to)
    self.from = max(0, min(from - 0.1, self.to - 0.1))
    self.lastAsked = from
    self.toneMap = toneMapped ? transfer : nil
    self.size = outputSize
    reader = try AVAssetReader(asset: asset)
    reader.timeRange = CMTimeRange(start: CMTime(seconds: self.from, preferredTimescale: 600), end: CMTime(seconds: self.to, preferredTimescale: 600))
    let pixFmt: OSType = transfer != nil ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
    let trackOutput = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: pixFmt])
    trackOutput.alwaysCopiesSampleData = false
    output = trackOutput
    reader.add(trackOutput)
    guard reader.startReading() else { throw reader.error ?? RenderError("reader failed") }
    next = read()
  }

  convenience init(asset: AVAsset, composition: AVVideoComposition, from: Double, to: Double, toneMapped: Bool = true, context: CIContext = PictureColor.context) async throws {
    let dur = try await asset.load(.duration).seconds, tracks = try await asset.loadTracks(withMediaType: .video)
    try self.init(asset: asset, composition: composition, from: from, to: to, duration: dur, tracks: tracks, toneMapped: toneMapped, context: context)
  }

  /// Opening reads the first frame: a blocking call that waits for the composition to draw it (see `oneFrame`).
  /// `toneMapped` (a composition that hands an HDR clip over as stored: SDRComposition, `asStored`): each frame is made
  /// an ordinary Rec.709 one as it's read, by the reader's own conversion held as a table (HDRToneMap), so everything
  /// after it sees the frames it always saw; false keeps them as stored, for an HDR save. Where the table can't be
  /// made, the clip is read as it was before there was one: converted by the system, whose first frame is as stored.
  init(asset: AVAsset, composition asked: AVVideoComposition, from: Double, to: Double, duration dur: Double, tracks: [AVAssetTrack], toneMapped: Bool = true, context: CIContext = PictureColor.context) throws {
    self.context = context
    self.directTrack = false
    self.ciTransform = nil
    var composition = asked
    var stored: HDRToneMap.Transfer? = composition.colorTransferFunction == AVVideoTransferFunction_ITU_R_2100_HLG ? .hlg
      : composition.colorTransferFunction == AVVideoTransferFunction_SMPTE_ST_2084_PQ ? .pq : nil
    if toneMapped, let curve = stored, HDRToneMap.cube(curve, again: true) == nil, let plain = composition.mutableCopy() as? AVMutableVideoComposition {
      plain.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
      plain.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
      plain.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
      composition = plain; stored = nil
    }
    reader = try AVAssetReader(asset: asset)
    // Only the range the composition draws: its instructions cover the video track, which can end before the file
    // does (the audio often runs a few frames longer), and a time range past them fails the whole reader (-11841).
    lastFrame = composition.instructions.map { $0.timeRange.end.seconds }.filter(\.isFinite).max().map { min(dur, $0) } ?? dur
    self.to = min(lastFrame, to); self.from = max(0, min(from - 0.1, self.to - 0.1)); lastAsked = from
    reader.timeRange = CMTimeRange(start: CMTime(seconds: self.from, preferredTimescale: 600), end: CMTime(seconds: self.to, preferredTimescale: 600))
    // (an HDR clip handed over as stored: 10 bits a colour, packed like BGRA; anything else 8-bit as ever)
    let asHDR = stored != nil
    toneMap = toneMapped ? stored : nil
    let compOutput = AVAssetReaderVideoCompositionOutput(videoTracks: tracks,
                                                         videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: asHDR ? kCVPixelFormatType_ARGB2101010LEPacked : kCVPixelFormatType_32BGRA])
    compOutput.videoComposition = composition
    // On macOS / Mac Catalyst vended buffers are safe without an extra 8.3 MB per-frame copy.
    compOutput.alwaysCopiesSampleData = false
    output = compOutput
    size = composition.renderSize
    reader.add(compOutput)
    guard reader.startReading() else { throw reader.error ?? RenderError("reader failed") }
    next = read()
  }

  /// The frame showing at `t` through `composition`, as a private copy, for a single still (a thumbnail, a preview).
  /// Reading blocks until the composition has drawn the frame, so it runs on its own queue, never on Swift's shared
  /// threads: a dozen thumbnails reading at once there took every one of them, and the compositor and the
  /// rest of the app's async work then waited forever. At most 3 at a time.
  /// `half`: how far past t a frame may start and still be the one showing (SequentialReader.frame; half a 30th when nil).
  static func oneFrame(asset: AVAsset, composition: AVVideoComposition, at t: Double, half: Double? = nil, toneMapped: Bool = true) async throws -> CVPixelBuffer {
    let dur = try await asset.load(.duration).seconds, tracks = try await asset.loadTracks(withMediaType: .video)
    return try await withCheckedThrowingContinuation { done in
      stills.addOperation {
        done.resume(with: Result {
          let r = try SequentialReader(asset: asset, composition: composition, from: max(0, t - 0.08), to: t + 0.25, duration: dur, tracks: tracks, toneMapped: toneMapped)
          defer { r.reader.cancelReading() }
          guard let (pb, _) = r.frame(at: t, half: half) else { throw RenderError("no frame at \(t)") }
          return PixelCopy.detach(pb)
        })
      }
    }
  }
  /// The frame showing at `t` and the footage frames round it a sped-up piece's Motion blur is made from (`window`: from
  /// the frame showing and the footage's step, the first and last time to read; Renderer.passingWindow), as private
  /// copies, read on the single frames' queue as `oneFrame` is. Nil when there's no frame there.
  static func passing(asset: AVAsset, composition: AVVideoComposition, at t: Double, half: Double, before: Double?,
                      window: @escaping @Sendable (Double, Double) -> (first: Double, last: Double, passed: Double)?) async throws
    -> (shown: CVPixelBuffer, time: Double, step: Double, window: (first: Double, last: Double, passed: Double)?, frames: [(CVPixelBuffer, Double)])? {
    let dur = try await asset.load(.duration).seconds, tracks = try await asset.loadTracks(withMediaType: .video)
    return try await withCheckedThrowingContinuation { done in
      stills.addOperation {
        done.resume(with: Result {
          // (10 frames either side of 15 fps footage, at most: 0.75 s each way)
          let r = try SequentialReader(asset: asset, composition: composition, from: max(0, t - 0.75), to: t + 0.75, duration: dur, tracks: tracks)
          defer { r.reader.cancelReading() }
          r.halfFrame = half
          r.keepsPassed = 1.6
          guard let (pb, _) = r.frame(at: t, before: before), let shown = r.shownTime, let step = r.frameStep else { return nil }
          let w = window(shown, step)
          let frames = w.map { r.frames(from: $0.first, to: $0.last).map { (PixelCopy.detach($0.0), $0.1) } } ?? []
          return (PixelCopy.detach(pb), shown, step, w, frames)
        })
      }
    }
  }
  private static let stills: OperationQueue = {
    let q = OperationQueue()
    q.name = "VidAgent single frames"; q.maxConcurrentOperationCount = 3; q.qualityOfService = .userInitiated
    return q
  }()

  /// Forward-only: a jump back, or more than a second ahead (the next piece of the same clip), opens a new reader.
  /// Past the end of the picture it covers whatever's asked: it holds the last frame (no new reader per frame).
  func covers(_ t: Double) -> Bool { t >= lastAsked - 0.001 && t <= lastAsked + 1 && (t < to || to >= lastFrame) }

  private func read() -> (CVPixelBuffer, Double)? {
    if !pending.isEmpty { return pending.removeFirst() }
    return readStored()
  }
  private func readStored() -> (CVPixelBuffer, Double)? {
    guard let sb = output.copyNextSampleBuffer(), let pb = CMSampleBufferGetImageBuffer(sb) else { return nil }
    SRGBVideo.asCoded(pb)                     // (an sRGB-tagged clip's frame, handed over as coded: taken as Rec.709's)
    return (pb, CMSampleBufferGetPresentationTimeStamp(sb).seconds)
  }

  /// A frame as it's handed out as a CVPixelBuffer (materialized at `size` when tone-mapping or direct-track transforming).
  private func shown(_ pb: CVPixelBuffer) -> CVPixelBuffer {
    if directTrack {
      if let have = made.first(where: { $0.stored === pb }) { return have.ordinary }
      let w = max(1, Int(size.width.rounded())), h = max(1, Int(size.height.rounded()))
      let isHDRBuffer = toneMap == nil && CVPixelBufferGetPixelFormatType(pb) == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
      var out: CVPixelBuffer?
      CVPixelBufferCreate(nil, w, h, isHDRBuffer ? kCVPixelFormatType_ARGB2101010LEPacked : kCVPixelFormatType_32BGRA,
                          [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &out)
      guard let out else { return pb }
      let img = imageOf(pb)
      let colorSpace = isHDRBuffer ? PictureColor.hdrDelivery : HDRToneMap.rec709
      context.render(img, to: out, bounds: CGRect(x: 0, y: 0, width: w, height: h), colorSpace: colorSpace)
      if isHDRBuffer {
        CVBufferSetAttachment(out, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_2020, .shouldPropagate)
        CVBufferSetAttachment(out, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_2100_HLG, .shouldPropagate)
        CVBufferSetAttachment(out, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_2020, .shouldPropagate)
      } else {
        CVBufferSetAttachment(out, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(out, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(out, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
      }
      made.append((pb, out))
      if made.count > 24 { made.removeFirst() }
      return out
    }
    guard let toneMap else { return pb }
    if let have = made.first(where: { $0.stored === pb }) { return have.ordinary }
    guard let ordinary = HDRToneMap.ordinary(pb, toneMap, context: context) else { return pb }
    made.append((pb, ordinary))
    if made.count > 24 { made.removeFirst() }      // (the frame showing, the ones either side of it, and a sped-up frame's passed ones)
    return ordinary
  }

  /// Lazy GPU-fused image view of a decoded buffer: applies HDRToneMap's color cube and any direct-track
  /// orientation/crop/scale directly inside the compose pass without allocating an intermediate CVPixelBuffer.
  private func imageOf(_ pb: CVPixelBuffer) -> CIImage {
    var img: CIImage
    if let toneMap {
      img = HDRToneMap.mapped(CIImage(cvPixelBuffer: pb, options: [.colorSpace: HDRToneMap.rec709]), toneMap)
    } else if directTrack {
      let tagged = CVBufferCopyAttachment(pb, kCVImageBufferTransferFunctionKey, nil) != nil || CVBufferCopyAttachment(pb, kCVImageBufferColorPrimariesKey, nil) != nil
      if SRGBVideo.tagged(pb) {
        img = CIImage(cvPixelBuffer: pb, options: [.colorSpace: SRGBVideo.codedSpace(pb)])
      } else if tagged {
        img = CIImage(cvPixelBuffer: pb)
      } else {
        img = CIImage(cvPixelBuffer: pb, options: [.colorSpace: HDRToneMap.rec709])
      }
    } else {
      img = CIImage(cvPixelBuffer: pb)
    }
    if let xf = ciTransform {
      let target = CGRect(origin: .zero, size: size)
      img = img.clampedToExtent().transformed(by: xf).cropped(to: target)
    }
    return img
  }

  /// Whether this reader is tone-mapping stored HDR frames lazily to SDR.
  var isToneMapping: Bool { toneMap != nil }

  /// The two frames either side of t as lazy CIImages (for fast linear blending without synchronous HDR materialization).
  func aroundImages(_ t: Double) -> (CIImage, CIImage, Double)? {
    if let s = straddle, abs(s.at - t) < 1e-9, let a = s.below, let b = s.above, b.1 > a.1 {
      return (imageOf(a.0), imageOf(b.0), min(1, max(0, (t - a.1) / (b.1 - a.1))))
    }
    guard let c = current else { return nil }
    if c.1 > t, let p = previous, c.1 > p.1 { return (imageOf(p.0), imageOf(c.0), min(1, max(0, (t - p.1) / (c.1 - p.1)))) }
    guard let n = next, n.1 > c.1 else { return nil }
    return (imageOf(c.0), imageOf(n.0), min(1, max(0, (t - c.1) / (n.1 - c.1))))
  }

  /// The two frames either side of t and how far t is between them (0…1), for blending. The frame showing can be
  /// up to half a frame after t (see `frame(at:)`): then it's the frame before it and that one.
  func around(_ t: Double) -> (CVPixelBuffer, CVPixelBuffer, Double)? {
    // The footage's frames either side of t, as `frame(at:)` passed them on its way (footage whose frames are closer than
    // half an output frame, 120 fps slowed to a tenth, say: the frame showing and the one before can both be past t, and
    // a blend between them clamped to the one before, held whole)
    if let s = straddle, abs(s.at - t) < 1e-9, let a = s.below, let b = s.above, b.1 > a.1 {
      return (shown(a.0), shown(b.0), min(1, max(0, (t - a.1) / (b.1 - a.1))))
    }
    guard let c = current else { return nil }
    if c.1 > t, let p = previous, c.1 > p.1 { return (shown(p.0), shown(c.0), min(1, max(0, (t - p.1) / (c.1 - p.1)))) }
    guard let n = next, n.1 > c.1 else { return nil }
    return (shown(c.0), shown(n.0), min(1, max(0, (t - c.1) / (n.1 - c.1))))
  }

  /// The frames before and after the one showing, and how far between them it falls (0…1), for Reduce image noise.
  func neighbours() -> (CVPixelBuffer, CVPixelBuffer, Double)? {
    guard let p = previous, let c = current, let n = next, n.1 > p.1 else { return nil }
    return (shown(p.0), shown(n.0), min(1, max(0, (c.1 - p.1) / (n.1 - p.1))))
  }

  /// The footage frames with times from `a` to `b` (seconds), as lazy CIImages, oldest first.
  public func framesImages(from a: Double, to b: Double) -> [(CIImage, Double)] {
    keepsPassed = max(keepsPassed, min(3, (b - a) + 0.1))
    while (pending.last ?? next).map({ $0.1 <= b }) ?? false, let f = readStored() { pending.append(f) }
    var seen = Set<Double>(), out: [(CIImage, Double)] = []
    for f in passed + [previous, current, next].compactMap({ $0 }) + pending where f.1 >= a - 1e-6 && f.1 <= b + 1e-6 && !seen.contains(f.1) {
      seen.insert(f.1); out.append((imageOf(f.0), f.1))
    }
    return out.sorted { $0.1 < $1.1 }
  }

  /// The footage frames with times from `a` to `b` (seconds), as they're handed out, oldest first: those passed (kept while
  /// `keepsPassed`), the ones either side of the frame showing, and ones read ahead for it (handed out later as usual).
  func frames(from a: Double, to b: Double) -> [(CVPixelBuffer, Double)] {
    keepsPassed = max(keepsPassed, min(3, (b - a) + 0.1))
    while (pending.last ?? next).map({ $0.1 <= b }) ?? false, let f = readStored() { pending.append(f) }
    var seen = Set<Double>(), out: [(CVPixelBuffer, Double)] = []
    for f in passed + [previous, current, next].compactMap({ $0 }) + pending where f.1 >= a - 1e-6 && f.1 <= b + 1e-6 && !seen.contains(f.1) {
      seen.insert(f.1); out.append((shown(f.0), f.1))
    }
    return out.sorted { $0.1 < $1.1 }
  }

  /// The footage's time between frames, from the frame showing and the next (nil before two are read).
  var frameStep: Double? { if let c = current, let n = next, n.1 > c.1 { return n.1 - c.1 }; if let p = previous, let c = current, c.1 > p.1 { return c.1 - p.1 }; return nil }

  /// The time of the frame `frame(at:)` last gave.
  var shownTime: Double? { current?.1 }
  /// Half an output frame: the render's (Renderer.renderFrames sets it from its frame rate); a single still keeps 30's.
  var halfFrame = 0.5 / 30
  /// A hair added to it, so a footage frame starting exactly at the middle counts as showing (not left to rounding).
  var tieBreak = 0.0

  private func advance(to t: Double, half: Double?, before: Double?) -> CVPixelBuffer? {
    lastAsked = t
    while let n = next, n.1 <= t + (half ?? halfFrame) + tieBreak, before.map({ n.1 < $0 - 1e-6 }) ?? true {
      if keepsPassed > 0, let old = previous { passed.append(old) }
      previous = current; current = n; next = read()
      // (pruned as it goes: a sped-up piece of 240 fps footage passes dozens of frames in one call)
      if n.1 <= t { trail = [n] } else { trail.append(n) }
    }
    if keepsPassed > 0 { passed.removeAll { $0.1 < t - keepsPassed } }
    if current == nil, let n = next { current = n; if n.1 <= t { trail = [n] } else { trail.append(n) } }
    // (the frames passed, from the last at or before t on: the one before t may have been passed on an earlier call)
    while trail.count > 1, trail[1].1 <= t { trail.removeFirst() }
    let below = trail.first.flatMap { $0.1 <= t ? $0 : nil }
    straddle = (t, below, trail.first { $0.1 > t } ?? next.flatMap { $0.1 > t ? $0 : nil })
    return current?.0
  }

  /// Advances the reader and returns a GPU-fused CIImage (avoiding synchronous HDRToneMap.ordinary materialization).
  public func frameImage(at t: Double, half: Double? = nil, before: Double? = nil) -> (image: CIImage, raw: CVPixelBuffer, size: CGSize)? {
    guard let raw = advance(to: t, half: half, before: before) else { return nil }
    return (imageOf(raw), raw, size)
  }

  /// Materializes the current frame as an ordinary CVPixelBuffer (only needed by Vision/FrameBetween consumers).
  func ordinaryBuffer(_ raw: CVPixelBuffer) -> CVPixelBuffer {
    shown(raw)
  }

  /// The latest frame at or before t plus half an output frame: the footage frame showing at the middle of the output
  /// frame, like a player showing time t. At 30 this is what it always was; at 60 it's exact for 60 fps footage and even
  /// pairs for 30 (it used to be half of a 30th whatever the rate: a frame early at 60, and an uneven cadence).
  /// `half`: how far on the output frame's middle falls in this footage (its speed's; `halfFrame` when nil); `before`: a
  /// frame starting at or after this time (its piece's out point) isn't the one showing, the last before it is.
  func frame(at t: Double, half: Double? = nil, before: Double? = nil) -> (CVPixelBuffer, CGSize)? {
    guard let raw = advance(to: t, half: half, before: before) else { return nil }
    return (shown(raw), size)
  }
}

/// Feeds Float PCM to an AAC writer input as stereo, in 4096-frame buffers: `mono` on the left and `right` on the right
/// (nil: the one sound on both, dual mono).
final class PCMFeeder {
  let mono: [Float]
  let right: [Float]?
  let input: AVAssetWriterInput
  var pos = 0
  var error: String?
  private var finished = false
  var done: Bool { !enabled || pos >= mono.count }
  let fmt: CMAudioFormatDescription

  let enabled: Bool

  convenience init(mono: [Float], input: AVAssetWriterInput, enabled: Bool = true) {
    self.init(left: mono, right: nil, input: input, enabled: enabled)
  }

  init(left: [Float], right: [Float]?, input: AVAssetWriterInput, enabled: Bool = true) {
    self.mono = left; self.right = right.flatMap { $0.count >= left.count ? $0 : nil }; self.input = input; self.enabled = enabled
    var asbd = AudioStreamBasicDescription(mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
                                           mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                                           mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2,
                                           mBitsPerChannel: 32, mReserved: 0)
    var f: CMAudioFormatDescription?
    CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &f)
    fmt = f!
  }

  /// Once the last sample is in, the input is marked finished right away: the writer holds video back while it
  /// expects more audio, so waiting until the video is done deadlocks near the end.
  func feed(until t: Double) {
    guard enabled else { return }
    defer { if done && !finished { finished = true; input.markAsFinished() } }
    while !done && input.isReadyForMoreMediaData && Double(pos) / 48_000 < t {
      let n = min(4096, mono.count - pos)
      var inter = [Float](repeating: 0, count: n * 2)
      let other = right ?? mono
      for i in 0..<n { inter[2 * i] = mono[pos + i]; inter[2 * i + 1] = other[pos + i] }
      var bb: CMBlockBuffer?
      let bytes = n * 8
      CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil, customBlockSource: nil,
                                         offsetToData: 0, dataLength: bytes, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &bb)
      guard let bb else { return }
      inter.withUnsafeBytes { _ = CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: bb, offsetIntoDestination: 0, dataLength: bytes) }
      var sb: CMSampleBuffer?
      CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: bb, formatDescription: fmt, sampleCount: n,
                                                           presentationTimeStamp: CMTime(value: CMTimeValue(pos), timescale: 48_000),
                                                           packetDescriptions: nil, sampleBufferOut: &sb)
      guard let sb else { error = "no sample buffer"; return }
      guard input.append(sb) else { error = "append returned false"; return }
      pos += n
    }
  }
}

/// The voice track: each clip's, track's and overlay's sound at its own level times its volume, as the preview plays it:
/// pieces cut with linear fades and joined, the tracks, overlays and sound effects added in place; only peaks over
/// full scale are caught (a limiter at -1.5 dBFS, room for the AAC encoder). Enhance voice and the other cleanings a
/// person switches on keep their own levels. Stereo out at 48 kHz: a stereo source keeps its left and right, a mono one
/// is in the middle of both, a channel routed (Fill right with left) is on both; a sound the preview plays from a made
/// one-channel file (cleaned, a voice filter, a speed curve, reversed, past 10x; a sound on the lane at another speed) is
/// mixed from its one reading into both.
struct VoiceBuilder {
  /// Where the saved sound's peaks are caught: only overs (sounds adding up past full scale, or a volume over 100%), so
  /// each file keeps its own level; -1.5 dBFS on the samples leaves room for the AAC encoder's overshoot, as TakeLevel's
  /// ceiling does.
  static let overCeiling = Float(pow(10, -1.5 / 20))
  let doc: EditDocument
  let asset: (String) throws -> AVURLAsset

  /// `samples` is the left channel, `right` the right (the same when nothing in the edit is stereo). `truePeak`: what the
  /// finished sound peaks at in dBTP, measured when the edit sets a loudness (audio.loudness), nil otherwise.
  func build() async throws -> (samples: [Float], lufs: Double, limiterTouched: Double, gains: [String: Double], right: [Float], truePeak: Double?) {
    let sr = 48_000.0
    func isPhoto(_ c: String) -> Bool { (try? asset(c)).map { MediaKind.of($0.url) == .photo } ?? false }
    // -60 dB and below is the edit format’s mute range: left out altogether.
    func audible(_ gain: Double?) -> Bool { (gain ?? 0) > -60 }
    // Mute clip audio: the pieces silent, as if each were at -60
    let clipsOn = doc.audio.muteClips != true
    func voices(_ p: EditDocument.Piece) -> Bool { clipsOn && p.disabled != true && (audible(p.gainDb) || p.keyframes?.contains { audible($0.volume ?? -96) } == true) }
    func channelKey(_ clip: String, _ mode: EditDocument.AudioChannelMode?) -> String {
      guard let mode, mode == .fillRightWithLeft || mode == .fillLeftWithRight else { return clip }
      return "\(clip)#ch:\(mode.rawValue)"
    }
    let voicedPieces = doc.pieces.filter { voices($0) && !isPhoto($0.clip) }
    let voiced = Set(voicedPieces.map(\.clip))        // photo pieces are silent
    var decoded: [String: [Float]] = [:]
    // the overlay lane's videos are heard too (a photo there has no sound)
    let overlaid = doc.clipOverlays.enumerated().filter { $0.element.valid && $0.element.disabled != true && $0.element.audible && !isPhoto($0.element.clip) && (try? asset($0.element.clip)) != nil }
    let activeTracks = doc.audio.tracks.filter { $0.heard && $0.disabled != true }
    var decodeSpecs: [(clip: String, mode: EditDocument.AudioChannelMode?)] = []
    var seenKeys: Set<String> = []
    func registerSpec(_ clip: String, _ mode: EditDocument.AudioChannelMode?) {
      let k = channelKey(clip, mode)
      if seenKeys.insert(k).inserted { decodeSpecs.append((clip, mode)) }
    }
    for p in voicedPieces { registerSpec(p.clip, p.channelMode) }
    for tr in activeTracks { registerSpec(tr.clip, tr.channelMode) }
    for (_, o) in overlaid { registerSpec(o.clip, o.channelMode) }
    var sidesL: [String: [Float]] = [:], sidesR: [String: [Float]] = [:]
    for spec in decodeSpecs {
      try Task.checkCancellation()
      let key = channelKey(spec.clip, spec.mode)
      let a = try asset(spec.clip)
      let routed = spec.mode == .fillRightWithLeft || spec.mode == .fillLeftWithRight
      if !routed, let both = try await AudioDecoder.decodeStereo(a, sampleRate: sr) {
        if both.left == both.right { decoded[key] = both.left; if let cleaning = doc.audio.cleaning(spec.clip), !both.left.isEmpty { decoded[key] = try await cleaning.apply(to: both.left) }; continue }
        // (cleaned: from its one reading, into both, as the preview plays its cleaned file)
        if let cleaning = doc.audio.cleaning(spec.clip) {
          decoded[key] = try await cleaning.apply(to: zip(both.left, both.right).map { ($0 + $1) / 2 }); continue
        }
        sidesL[key] = both.left; sidesR[key] = both.right
        continue
      }
      // (at the level it plays at: a stereo file's mono reading is 3 dB up otherwise, AudioDecoder.stereoToOwnLevel)
      let original = try await AudioDecoder.decodeMonoOwnLevel(a, sampleRate: sr, channelMode: spec.mode).samples
      // Reduce noise, Enhance voice, Keep voice or Remove voice: the whole source, once, before it's cut
      var ready: [Float]
      if let cleaning = doc.audio.cleaning(spec.clip), !original.isEmpty {
        ready = try await cleaning.apply(to: original)
      } else { ready = original }
      let pan = AudioDecoder.monoPanToStereo(await AudioDecoder.channelCount(a))
      if pan != 1 { for i in ready.indices { ready[i] *= pan } }
      decoded[key] = ready
    }
    func slice(_ src: [String: [Float]], _ c: String, _ a: Double, _ b: Double) -> [Float] {
      let s = src[c] ?? [], i = max(0, Int(a * sr)), j = min(s.count, Int(b * sr))
      return i < j ? Array(s[i..<j]) : []
    }
    // what each source is turned up or down by before its own volume: nothing (reported as 0 dB, by source, as before)
    var gains: [String: Double] = [:]
    for c in voiced { gains[c] = 0 }
    let fade = Int(doc.audio.fadeMs / 1000 * sr)
    // what a sound played from its one reading came to, made in the left's pass and taken again in the right's
    var made: [String: [Float]] = [:]
    /// The pieces, tracks, overlays and sound effects from `src`, each at its own level times its volume; `side` is the
    /// channel this pass makes (0 left, 1 right) of a stereo source, `mono` for a sound heard from its one reading.
    func mix(_ src: [String: [Float]], side: Int = 0) async throws -> [Float] {
      func heard(_ c: String, _ a: Double, _ b: Double, mono: Bool) -> [Float] {
        guard sidesL[c] != nil else { return slice(src, c, a, b) }
        if !mono { return slice(side == 0 ? sidesL : sidesR, c, a, b) }
        return zip(slice(sidesL, c, a, b), slice(sidesR, c, a, b)).map { ($0 + $1) / 2 }
      }
      var out: [Float] = []
      for (pi, p) in doc.pieces.enumerated() {
        let mono = p.reversed || p.curved != nil || p.rate > 10 || VoiceFilters.named(p.voiceFilter) != nil
        var seg: [Float]
        if mono, let done = made["p\(pi)"] { seg = done } else {
        seg = voices(p) ? heard(channelKey(p.clip, p.channelMode), p.in, p.out, mono: mono) : []
        if p.reversed { seg.reverse() }             // Reverse: its sound backwards with its picture, sample by sample (both passes)
        if let c = p.curved, !seg.isEmpty { seg = try TimeStretch.warp(seg, curve: c, span: p.out - p.in, sampleRate: sr, changePitch: p.pitchFollowsSpeed) }
        else if p.rate != 1, !seg.isEmpty { seg = try TimeStretch.stretch(seg, rate: p.rate, sampleRate: sr, changePitch: p.pitchFollowsSpeed) }
        if let f = VoiceFilters.named(p.voiceFilter), !seg.isEmpty { seg = try VoiceFilters.apply(seg, sampleRate: sr, filter: f) }
        if mono { made["p\(pi)"] = seg }
        }
        let g = Float(pow(10, ((gains[p.clip] ?? 0) + (p.gainDb ?? 0) + (p.normalizeDb ?? 0)) / 20))
        let n = seg.count
        // Its level as its keyframes have it at each moment: the footage second each sample plays, in steps of a
        // hundredth of a second (the level between is the step's, evenly in dB)
        let keyed = p.keyframesVolume, level = (gains[p.clip] ?? 0) + (p.normalizeDb ?? 0)
        var stepGain = g, stepAt = -1
        for i in 0..<n {
          if keyed, i / 480 != stepAt {
            stepAt = i / 480
            let db = p.volumeDb(atSource: p.source(at: Double(i) / sr))
            stepGain = db <= -60 ? 0 : Float(pow(10, (level + db) / 20))
          }
          var v = seg[i] * stepGain
          if i < fade { v *= Float(i) / Float(fade) }
          if i >= n - fade { v *= Float(n - 1 - i) / Float(fade) }
          seg[i] = v
        }
        // keep the timeline exact: pad/trim each piece to its nominal length
        let want = Int((p.length * sr).rounded())
        if seg.count < want { seg += [Float](repeating: 0, count: want - seg.count) } else if seg.count > want { seg.removeLast(seg.count - want) }
        out += seg
      }
      // a video with no pieces (graphics only) is silent until the tracks and sounds go in
      let total = Int((doc.duration * sr).rounded())
      if out.count < total { out += [Float](repeating: 0, count: total - out.count) }
      // extra tracks (voice-over, music): each at its own level times its gain, faded, added in place; a voice filter
      // goes on just the part used, so that nothing trimmed off echoes into it
      for (ti, tr) in activeTracks.enumerated() {
        let key = channelKey(tr.clip, tr.channelMode)
        let whole = src[key] ?? sidesL[key] ?? [], rate = tr.rate
        let end = min(doc.duration, tr.to ?? (tr.from + (Double(whole.count) / sr - tr.srcIn) / rate))
        guard end > tr.from else { continue }
        // (at another speed or through a voice filter, the preview plays a made one-channel file: FilteredVoice)
        let mono = rate != 1 || VoiceFilters.named(tr.filter) != nil
        var seg: [Float]
        if mono, let done = made["t\(ti)"] { seg = done } else {
        seg = heard(key, tr.srcIn, tr.srcIn + (end - tr.from) * rate, mono: mono)
        // its Speed: the part it plays stretched to the time it plays in (the pitch kept, or following with Change audio
        // pitch), before its voice filter, as the preview makes it (TrackSound)
        if rate != 1, !seg.isEmpty { seg = try TrackSound.stretch(seg, rate: rate, changePitch: tr.changePitch == true, length: end - tr.from, sampleRate: sr) }
        if let f = VoiceFilters.named(tr.filter), !seg.isEmpty { seg = try VoiceFilters.apply(seg, sampleRate: sr, filter: f) }
        if mono { made["t\(ti)"] = seg }
        }
        gains["track:" + tr.clip] = 0                         // (its own level: reported by source, as before)
        let level = tr.normalizeDb ?? 0                       // (its own level, Normalize loudness on it: its keyframes below go from it)
        let g = Float(pow(10, (level + tr.gainDb) / 20))
        // its own fade in and out (0: none), each at most half of it, as the preview plays them
        let n = seg.count, fi = min(n / 2, max(0, Int(tr.fadeIn / 1000 * sr))), fo = min(n / 2, max(0, Int(tr.fadeOut / 1000 * sr)))
        let keyed = tr.keyframes?.contains { $0.volume != nil } == true
        var stepGain = g, stepAt = -1
        for i in 0..<n {
          if keyed, i / 480 != stepAt {
            stepAt = i / 480
            let db = tr.volumeDb(atSource: tr.srcIn + Double(i) / sr * rate)
            stepGain = db <= -60 ? 0 : Float(pow(10, (level + db) / 20))
          }
          var v = seg[i] * stepGain
          if i < fi { v *= Float(FadeCurve.gain(Double(i) / Double(fi))) }
          if i >= n - fo { v *= Float(FadeCurve.gain(Double(n - 1 - i) / Double(fo))) }
          seg[i] = v
        }
        let at = Int(tr.from * sr)
        for i in 0..<n where at + i < out.count { out[at + i] += seg[i] }
      }
      // the overlay lane's videos: each levelled on the part it plays, as a track is, then its own volume, with the
      // pieces' short fade at each end, added where it sits (nothing past the video's end)
      func addOverlay(_ part: [Float], _ o: EditDocument.ClipOverlay) {
        var seg = part
        let g = Float(pow(10, ((o.gainDb ?? 0) + (o.normalizeDb ?? 0)) / 20))   // (at its own level times its volume, Normalize loudness on it)
        let n = seg.count, f = min(fade, n / 2)
        for i in 0..<n {
          var v = seg[i] * g
          if i < f { v *= Float(i) / Float(f) }
          if i >= n - f { v *= Float(n - 1 - i) / Float(f) }
          seg[i] = v
        }
        let at = Int(o.from * sr)
        for i in 0..<n where at + i < out.count { out[at + i] += seg[i] }
      }
      for (j, o) in overlaid {
        let end = min(doc.duration, o.to)
        guard end > o.from else { continue }
        let key = channelKey(o.clip, o.channelMode)
        let mono = o.curved != nil || o.reversed || o.rate > 10 || VoiceFilters.named(o.voiceFilter) != nil
        if mono, let done = made["o\(j)"] { addOverlay(done, o); continue }
        // what it plays: a curved one's whole footage (warped below), a reversed one's footage backwards from its end,
        // sample by sample, else as much as plays
        var seg = o.curved != nil ? heard(key, o.in, o.out, mono: mono)
          : o.reversed ? Array(heard(key, max(o.in, o.out - (end - o.from) * o.rate), o.out, mono: mono).reversed())
          : heard(key, o.in, o.in + (end - o.from) * o.rate, mono: mono)
        guard !seg.isEmpty else { continue }
        // its Speed: its sound as fast, the pitch kept, exactly as long as it plays; along its curve as a piece's is
        if let c = o.curved {
          seg = try TimeStretch.warp(seg, curve: c, span: o.out - o.in, sampleRate: sr, changePitch: o.changePitch == true)
          let want = Int(((end - o.from) * sr).rounded())
          if seg.count > want { seg.removeLast(seg.count - want) }
        } else if o.rate != 1 {
          seg = try TimeStretch.stretch(seg, rate: o.rate, sampleRate: sr, changePitch: o.changePitch == true)   // (its pitch kept, or following its speed)
          let want = Int(((end - o.from) * sr).rounded())
          if seg.count > want { seg.removeLast(seg.count - want) }
        }
        if let f = VoiceFilters.named(o.voiceFilter), !seg.isEmpty { seg = try VoiceFilters.apply(seg, sampleRate: sr, filter: f) }
        if mono { made["o\(j)"] = seg }
        addOverlay(seg, o)
      }
      // Sound effects: not levelled here (each plays at its own `gainDb`); each one's loudest moment
      // lands on its time; `srcIn` skips the start of it (a split or trimmed one), `dur` cuts it short with a fade-out of
      // `fadeMs`, and `fadeInMs` brings it in
      for fx in doc.audio.sounds where audible(fx.gainDb) {
        guard let s = try await SoundLibrary.sound(fx.sound, sampleRate: sr) else { continue }
        let skip = min(s.samples.count, max(0, Int(((fx.srcIn ?? 0) * sr).rounded())))
        let g = Float(pow(10, fx.gainDb / 20)), at = Int((fx.at * sr).rounded()) - s.peak + skip
        let left = s.samples.count - skip
        let n = min(left, fx.dur.map { max(0, Int(($0 * sr).rounded())) } ?? left)
        let fade = min(n, Int((fx.fadeMs ?? (n < left ? 40 : 0)) / 1000 * sr))
        let fadeIn = min(n, Int(max(0, fx.fadeInMs ?? 0) / 1000 * sr))
        for i in 0..<n where at + i >= 0 && at + i < out.count {
          var v = s.samples[skip + i] * g
          if i < fadeIn { v *= Float(FadeCurve.gain(Double(i) / Double(fadeIn))) }
          if fade > 0 && i >= n - fade { v *= Float(FadeCurve.gain(Double(n - i) / Double(fade))) }
          out[at + i] += v
        }
      }
      return out
    }
    let out = try await mix(decoded)
    // a loudness for the whole video (audio.loudness): the finished mix by one gain to its target, a true-peak limiter
    // only where that gain takes a peak past its ceiling (which also catches what goes over full scale); each sound's
    // level against the others stays as the edit has it
    let loud = doc.audio.loudness
    // (nothing in it stereo: both sides the one mix)
    guard !sidesL.isEmpty else {
      guard out.contains(where: { $0 != 0 }) else { return (out, -70, 0, gains, out, nil) }
      if let loud {
        let l = Loudness.level(out, nil, target: loud.targetLufs, truePeak: loud.ceilingDbtp)
        return (l.left, l.lufs, l.limiterTouched, gains, l.right, l.truePeak)
      }
      // nothing brought to a loudness: only what goes over full scale (where sounds add up) is caught, just under it
      let (final, touched) = Loudness.limit(out, ceiling: VoiceBuilder.overCeiling)
      let lufs = Loudness.integrated([final, final])
      return (final, lufs, touched, gains, final, nil)
    }
    let right = try await mix(decoded, side: 1)
    guard out.contains(where: { $0 != 0 }) || right.contains(where: { $0 != 0 }) else { return (out, -70, 0, gains, right, nil) }
    if let loud {
      let l = Loudness.level(out, right, target: loud.targetLufs, truePeak: loud.ceilingDbtp)
      return (l.left, l.lufs, l.limiterTouched, gains, l.right, l.truePeak)
    }
    // (one limiter on both sides, linked, so a peak on one side doesn't move the picture)
    let (finalL, finalR, touched) = Loudness.limitStereo(out, right, ceiling: VoiceBuilder.overCeiling)
    return (finalL, Loudness.integrated([finalL, finalR]), touched, gains, finalR, nil)
  }

  func analyze(from rawFrom: Double? = nil, to rawTo: Double? = nil) async throws -> AudioMixReport {
    let sr = 48_000.0
    func isPhoto(_ c: String) -> Bool { (try? asset(c)).map { MediaKind.of($0.url) == .photo } ?? false }
    func audible(_ gain: Double?) -> Bool { (gain ?? 0) > -60 }
    let clipsOn = doc.audio.muteClips != true
    func voices(_ p: EditDocument.Piece) -> Bool { clipsOn && p.disabled != true && (audible(p.gainDb) || p.keyframes?.contains { audible($0.volume ?? -96) } == true) }
    let voiced = Set(doc.pieces.filter(voices).map(\.clip)).filter { !isPhoto($0) }
    var decoded: [String: [Float]] = [:]
    let overlaid = doc.clipOverlays.enumerated().filter { $0.element.valid && $0.element.disabled != true && $0.element.audible && !isPhoto($0.element.clip) && (try? asset($0.element.clip)) != nil }
    let activeTracks = doc.audio.tracks.filter { $0.heard && $0.disabled != true }
    for c in voiced.union(activeTracks.map(\.clip)).union(overlaid.map(\.element.clip)) {
      try Task.checkCancellation()
      let a = try asset(c)
      let original = try await AudioDecoder.decodeMonoOwnLevel(a, sampleRate: sr).samples
      var ready: [Float]
      if let cleaning = doc.audio.cleaning(c), !original.isEmpty {
        ready = try await cleaning.apply(to: original)
      } else {
        ready = original
      }
      let pan = AudioDecoder.monoPanToStereo(await AudioDecoder.channelCount(a))
      if pan != 1 { for i in ready.indices { ready[i] *= pan } }
      decoded[c] = ready
    }
    func slice(_ src: [String: [Float]], _ c: String, _ a: Double, _ b: Double) -> [Float] {
      let s = src[c] ?? [], i = max(0, Int(a * sr)), j = min(s.count, Int(b * sr))
      return i < j ? Array(s[i..<j]) : []
    }
    let fade = Int(doc.audio.fadeMs / 1000 * sr)
    let total = max(0, Int((doc.duration * sr).rounded()))

    var speechStem: [Float] = []
    speechStem.reserveCapacity(total)
    for p in doc.pieces {
      var seg = voices(p) ? slice(decoded, p.clip, p.in, p.out) : []
      if p.reversed { seg.reverse() }
      if let c = p.curved, !seg.isEmpty { seg = try TimeStretch.warp(seg, curve: c, span: p.out - p.in, sampleRate: sr, changePitch: p.pitchFollowsSpeed) }
      else if p.rate != 1, !seg.isEmpty { seg = try TimeStretch.stretch(seg, rate: p.rate, sampleRate: sr, changePitch: p.pitchFollowsSpeed) }
      if let f = VoiceFilters.named(p.voiceFilter), !seg.isEmpty { seg = try VoiceFilters.apply(seg, sampleRate: sr, filter: f) }
      let norm = p.normalizeDb ?? 0
      let g = Float(pow(10, ((p.gainDb ?? 0) + norm) / 20))
      let n = seg.count, keyed = p.keyframesVolume
      var stepGain = g, stepAt = -1
      for i in 0..<n {
        if keyed, i / 480 != stepAt {
          stepAt = i / 480
          let db = p.volumeDb(atSource: p.source(at: Double(i) / sr))
          stepGain = db <= -60 ? 0 : Float(pow(10, (db + norm) / 20))
        }
        var v = seg[i] * stepGain
        if i < fade { v *= Float(i) / Float(fade) }
        if i >= n - fade { v *= Float(n - 1 - i) / Float(fade) }
        seg[i] = v
      }
      let want = Int((p.length * sr).rounded())
      if seg.count < want { seg += [Float](repeating: 0, count: want - seg.count) }
      else if seg.count > want { seg.removeLast(seg.count - want) }
      speechStem += seg
    }
    if speechStem.count < total { speechStem += [Float](repeating: 0, count: total - speechStem.count) }
    else if speechStem.count > total { speechStem.removeLast(speechStem.count - total) }

    var musicAndSfxStem = [Float](repeating: 0, count: speechStem.count)
    for tr in doc.audio.tracks where tr.heard {
      let whole = decoded[tr.clip] ?? [], rate = tr.rate
      let end = min(doc.duration, tr.to ?? (tr.from + (Double(whole.count) / sr - tr.srcIn) / rate))
      guard end > tr.from else { continue }
      var seg = slice(decoded, tr.clip, tr.srcIn, tr.srcIn + (end - tr.from) * rate)
      if rate != 1, !seg.isEmpty { seg = try TrackSound.stretch(seg, rate: rate, changePitch: tr.changePitch == true, length: end - tr.from, sampleRate: sr) }
      if let f = VoiceFilters.named(tr.filter), !seg.isEmpty { seg = try VoiceFilters.apply(seg, sampleRate: sr, filter: f) }
      let norm = tr.normalizeDb ?? 0
      let g = Float(pow(10, (tr.gainDb + norm) / 20))
      let n = seg.count, fi = min(n / 2, max(0, Int(tr.fadeIn / 1000 * sr))), fo = min(n / 2, max(0, Int(tr.fadeOut / 1000 * sr)))
      let keyed = tr.keyframes?.contains { $0.volume != nil } == true
      var stepGain = g, stepAt = -1
      for i in 0..<n {
        if keyed, i / 480 != stepAt {
          stepAt = i / 480
          let db = tr.volumeDb(atSource: tr.srcIn + Double(i) / sr * rate)
          stepGain = db <= -60 ? 0 : Float(pow(10, (db + norm) / 20))
        }
        var v = seg[i] * stepGain
        if i < fi { v *= Float(FadeCurve.gain(Double(i) / Double(fi))) }
        if i >= n - fo { v *= Float(FadeCurve.gain(Double(n - 1 - i) / Double(fo))) }
        seg[i] = v
      }
      let at = Int(tr.from * sr)
      if tr.voiceOf != nil {
        for i in 0..<n where at + i >= 0 && at + i < speechStem.count { speechStem[at + i] += seg[i] }
      } else {
        for i in 0..<n where at + i >= 0 && at + i < musicAndSfxStem.count { musicAndSfxStem[at + i] += seg[i] }
      }
    }

    for (_, o) in overlaid {
      let end = min(doc.duration, o.to)
      guard end > o.from else { continue }
      var seg = o.curved != nil ? slice(decoded, o.clip, o.in, o.out)
        : o.reversed ? Array(slice(decoded, o.clip, max(o.in, o.out - (end - o.from) * o.rate), o.out).reversed())
        : slice(decoded, o.clip, o.in, o.in + (end - o.from) * o.rate)
      guard !seg.isEmpty else { continue }
      if let c = o.curved {
        seg = try TimeStretch.warp(seg, curve: c, span: o.out - o.in, sampleRate: sr, changePitch: o.changePitch == true)
        let want = Int(((end - o.from) * sr).rounded())
        if seg.count > want { seg.removeLast(seg.count - want) }
      } else if o.rate != 1 {
        seg = try TimeStretch.stretch(seg, rate: o.rate, sampleRate: sr, changePitch: o.changePitch == true)
        let want = Int(((end - o.from) * sr).rounded())
        if seg.count > want { seg.removeLast(seg.count - want) }
      }
      if let f = VoiceFilters.named(o.voiceFilter), !seg.isEmpty { seg = try VoiceFilters.apply(seg, sampleRate: sr, filter: f) }
      let g = Float(pow(10, ((o.gainDb ?? 0) + (o.normalizeDb ?? 0)) / 20))
      let n = seg.count, f = min(fade, n / 2)
      for i in 0..<n {
        var v = seg[i] * g
        if i < f { v *= Float(i) / Float(f) }
        if i >= n - f { v *= Float(n - 1 - i) / Float(f) }
        seg[i] = v
      }
      let at = Int(o.from * sr)
      for i in 0..<n where at + i >= 0 && at + i < musicAndSfxStem.count { musicAndSfxStem[at + i] += seg[i] }
    }

    for fx in doc.audio.sounds where audible(fx.gainDb) {
      guard let s = try await SoundLibrary.sound(fx.sound, sampleRate: sr) else { continue }
      let skip = min(s.samples.count, max(0, Int(((fx.srcIn ?? 0) * sr).rounded())))
      let g = Float(pow(10, fx.gainDb / 20)), at = Int((fx.at * sr).rounded()) - s.peak + skip
      let left = s.samples.count - skip
      let n = min(left, fx.dur.map { max(0, Int(($0 * sr).rounded())) } ?? left)
      let fxFade = min(n, Int((fx.fadeMs ?? (n < left ? 40 : 0)) / 1000 * sr))
      let fadeIn = min(n, Int(max(0, fx.fadeInMs ?? 0) / 1000 * sr))
      for i in 0..<n where at + i >= 0 && at + i < musicAndSfxStem.count {
        var v = s.samples[skip + i] * g
        if i < fadeIn { v *= Float(FadeCurve.gain(Double(i) / Double(fadeIn))) }
        if fxFade > 0 && i >= n - fxFade { v *= Float(FadeCurve.gain(Double(n - i) / Double(fxFade))) }
        musicAndSfxStem[at + i] += v
      }
    }

    var rawMix = [Float](repeating: 0, count: speechStem.count)
    for i in rawMix.indices { rawMix[i] = speechStem[i] + musicAndSfxStem[i] }

    let totalSeconds = Double(rawMix.count) / sr
    let winStart = min(max(0, rawFrom ?? 0), totalSeconds)
    let winEnd = min(max(winStart, rawTo ?? totalSeconds), totalSeconds)
    let i0 = min(rawMix.count, max(0, Int((winStart * sr).rounded())))
    let i1 = min(rawMix.count, max(i0, Int((winEnd * sr).rounded())))

    let rawSlice = Array(rawMix[i0..<i1])
    let speechSlice = Array(speechStem[i0..<i1])
    let musicSlice = Array(musicAndSfxStem[i0..<i1])
    guard rawSlice.contains(where: { $0 != 0 }) else {
      return AudioMixReport(
        from: winStart,
        to: winEnd,
        integratedLufs: -70,
        speechLufs: -70,
        musicAndSfxLufs: -70,
        samplePeakDb: -70,
        postLimiterPeakDb: -70,
        limiterTouched: 0,
        clippingSamples: 0,
        silenceGaps: winEnd - winStart >= 0.4 ? [AudioMixSilenceGap(from: winStart, to: winEnd)] : [],
        segments: [],
        maskedSegmentCount: 0
      )
    }

    let (limitedFull, _) = Loudness.limit(rawMix, ceiling: VoiceBuilder.overCeiling)
    let (_, sliceTouched) = Loudness.limit(rawSlice, ceiling: VoiceBuilder.overCeiling)
    let limitedSlice = Array(limitedFull[i0..<i1])

    func peakDb(_ buf: [Float]) -> Double {
      var m: Float = 0
      for v in buf { let a = abs(v); if a > m { m = a } }
      return m <= 1e-7 ? -70 : 20 * log10(Double(m))
    }
    func rmsDb(_ buf: ArraySlice<Float>) -> Double {
      guard !buf.isEmpty else { return -70 }
      var acc = 0.0
      for v in buf { let d = Double(v); acc += d * d }
      let rms = (acc / Double(buf.count)).squareRoot()
      return rms <= 1e-7 ? -70 : 20 * log10(rms)
    }

    let clipping = rawSlice.reduce(0) { $0 + (abs($1) >= 1.0 ? 1 : 0) }
    let lufs = Loudness.integrated([limitedSlice, limitedSlice])
    let speechLufs = speechSlice.contains(where: { $0 != 0 }) ? Loudness.integrated([speechSlice, speechSlice]) : -70
    let musicLufs = musicSlice.contains(where: { $0 != 0 }) ? Loudness.integrated([musicSlice, musicSlice]) : -70

    // Contiguous silence gaps >= 0.40 s using 50 ms hops (< -50 dBFS).
    let hopSamples = Int(0.05 * sr)
    var gaps: [AudioMixSilenceGap] = []
    var quietFrom: Double? = nil
    var pos = 0
    while pos < limitedSlice.count {
      let endPos = min(limitedSlice.count, pos + hopSamples)
      let db = rmsDb(limitedSlice[pos..<endPos])
      let tNow = winStart + Double(pos) / sr
      if db < -50 {
        if quietFrom == nil { quietFrom = tNow }
      } else if let qf = quietFrom {
        if tNow - qf >= 0.4 { gaps.append(AudioMixSilenceGap(from: qf, to: tNow)) }
        quietFrom = nil
      }
      pos = endPos
    }
    if let qf = quietFrom, winEnd - qf >= 0.4 {
      gaps.append(AudioMixSilenceGap(from: qf, to: winEnd))
    }

    // 1-second windowed speech-over-music margin analysis.
    let segSamples = Int(1.0 * sr)
    var segments: [AudioMixSegment] = []
    var maskedCount = 0
    var segPos = 0
    while segPos < rawSlice.count {
      let segEnd = min(rawSlice.count, segPos + segSamples)
      if segEnd - segPos >= Int(0.15 * sr) {
        let mDb = rmsDb(limitedSlice[segPos..<segEnd])
        let sDb = rmsDb(speechSlice[segPos..<segEnd])
        let bgDb = rmsDb(musicSlice[segPos..<segEnd])
        let hasSpeech = sDb > -42
        let hasBg = bgDb > -48
        let margin: Double? = (hasSpeech && hasBg) ? (sDb - bgDb) : nil
        let masked = (margin ?? 99) < 6.0
        if masked { maskedCount += 1 }
        segments.append(AudioMixSegment(
          from: winStart + Double(segPos) / sr,
          to: winStart + Double(segEnd) / sr,
          mixDb: mDb,
          speechDb: sDb,
          musicAndSfxDb: bgDb,
          speechMarginDb: margin,
          masked: masked
        ))
      }
      segPos = segEnd
    }

    return AudioMixReport(
      from: winStart,
      to: winEnd,
      integratedLufs: lufs,
      speechLufs: speechLufs,
      musicAndSfxLufs: musicLufs,
      samplePeakDb: peakDb(rawSlice),
      postLimiterPeakDb: peakDb(limitedSlice),
      limiterTouched: sliceTouched,
      clippingSamples: clipping,
      silenceGaps: gaps,
      segments: segments,
      maskedSegmentCount: maskedCount
    )
  }
}

public struct AudioMixSilenceGap: Sendable, Equatable {
  public let from: Double
  public let to: Double
  public init(from: Double, to: Double) { self.from = from; self.to = to }
}

public struct AudioMixSegment: Sendable, Equatable {
  public let from: Double
  public let to: Double
  public let mixDb: Double
  public let speechDb: Double
  public let musicAndSfxDb: Double
  public let speechMarginDb: Double?
  public let masked: Bool
}

public struct AudioMixReport: Sendable, Equatable {
  public let from: Double
  public let to: Double
  public let integratedLufs: Double
  public let speechLufs: Double
  public let musicAndSfxLufs: Double
  public let samplePeakDb: Double
  public let postLimiterPeakDb: Double
  public let limiterTouched: Double
  public let clippingSamples: Int
  public let silenceGaps: [AudioMixSilenceGap]
  public let segments: [AudioMixSegment]
  public let maskedSegmentCount: Int
}

/// What Super resolution adds to a save (Renderer.superResolutionCost): about how many seconds on this device, over how
/// many of the video's frames and how many photos, and whether the photo model has to download first (then the save
/// waits up to a minute and a half for it).
public struct SuperResolutionCost: Sendable, Equatable {
  public let seconds: Double
  public let frames: Int
  public let photos: Int
  public let download: Bool
  /// Worth asking before the save: ten seconds or more, or a download.
  public var worthAsking: Bool { seconds >= 10 || download }
  /// "about 2 minutes", "about 40 seconds".
  public var words: String {
    let s = max(1, seconds)
    if s < 55 { return "about \(Int((s / 5).rounded(.up)) * 5) seconds" }
    let m = Int((s / 60).rounded())
    return m <= 1 ? "about a minute" : "about \(m) minutes"
  }
}
