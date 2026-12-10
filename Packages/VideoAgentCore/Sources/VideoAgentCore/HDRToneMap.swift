// HDR footage (HLG, Dolby Vision or PQ) in the SDR picture the app edits and saves.
//
// Left to turn an HDR clip into Rec.709 for a composition, the system tone-maps it (highlights brought down into the
// picture, not cut off) on every frame but the first of each playback, read or still: that one comes through as it's
// stored, with a Rec.709 label on it, pale and bright. So:
//   - The renderer and stills read HDR clips as stored and tone-map them here, by the system's own conversion measured
//     once on this device as a colour table (`ordinary`, `mapped`): every frame alike;
//   - What plays or grabs an HDR clip (the editor's preview, the cover, a source clip's player) draws through a
//     compositor of our own, which is handed every frame as stored and tone-maps it the same way (FrameCompositor).
import Foundation
import AVFoundation
import CoreImage
import CoreVideo
import VideoToolbox

public enum HDRToneMap {
  /// An HDR clip's curve.
  public enum Transfer: String, Sendable, CaseIterable {
    case hlg, pq
    var tag: CFString { self == .hlg ? kCVImageBufferTransferFunction_ITU_R_2100_HLG : kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ }
  }

  /// The curve a clip's video is stored with, nil when it's ordinary (SDR) footage.
  public static func transfer(of track: AVAssetTrack) async -> Transfer? {
    guard let formats = try? await track.load(.formatDescriptions) else { return nil }
    for f in formats {
      let t = CMFormatDescriptionGetExtension(f, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String
      if t == (kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String) { return .hlg }
      if t == (kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String) { return .pq }
    }
    return nil
  }
  public static func transfer(of asset: AVAsset) async -> Transfer? {
    guard let track = try? await asset.loadTracks(withMediaType: .video).first else { return nil }
    return await transfer(of: track)
  }

  /// The colour space Core Image reads a Rec.709 video frame with (the reader's frames and a player's alike).
  /// (The space every ordinary picture is delivered in, too: PictureColor.delivery.)
  public static var rec709: CGColorSpace { PictureColor.delivery }

  /// `image`, an HDR clip's frame as it's stored (its own values, whatever colour label is on them), as the renderer
  /// reads that frame: tone-mapped to SDR. Unchanged when the table can't be made.
  public static func mapped(_ image: CIImage, _ transfer: Transfer) -> CIImage {
    guard let cube = cube(transfer) else { return image }
    return stored(image).applyingFilter("CIColorCubeWithColorSpace", parameters: [
      "inputCubeDimension": cube.side, "inputCubeData": cube.table, "inputColorSpace": rec709])
  }

  /// An HDR clip's frame as it's stored (10-bit, read through a composition that leaves it alone), as the ordinary
  /// Rec.709 frame the renderer works on: tone-mapped by the table, 8-bit BGRA. nil when the table can't be made.
  /// (A buffer of its own each time, never one handed out before: a frame still being drawn keeps its picture.)
  static func ordinary(_ stored: CVPixelBuffer, _ transfer: Transfer, context: CIContext = PictureColor.context) -> CVPixelBuffer? {
    guard cube(transfer) != nil else { return nil }
    let w = CVPixelBufferGetWidth(stored), h = CVPixelBufferGetHeight(stored)
    var out: CVPixelBuffer?
    CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &out)
    guard let out else { return nil }
    let image = mapped(CIImage(cvPixelBuffer: stored, options: [.colorSpace: rec709]), transfer)
    context.render(image, to: out, bounds: CGRect(x: 0, y: 0, width: w, height: h), colorSpace: rec709)
    CVBufferSetAttachment(out, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
    CVBufferSetAttachment(out, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
    CVBufferSetAttachment(out, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
    return out
  }

  /// Makes the tables for these curves now, off the caller's thread, so the first frame that needs one doesn't wait
  /// for it (a fifth of a second each on a Mac).
  public static func prepare(_ transfers: Set<Transfer>) async {
    guard !transfers.isEmpty else { return }
    await Task.detached(priority: .userInitiated) { for t in transfers { _ = cube(t, again: true) } }.value
  }

  /// A frame's stored values read as Rec.709, whatever label it was handed over with (the table goes by the stored
  /// values): from its pixel buffer where it has one, as a player's frame does.
  static func stored(_ image: CIImage) -> CIImage {
    if let buffer = image.pixelBuffer { return CIImage(cvPixelBuffer: buffer, options: [.colorSpace: rec709]) }
    guard let space = image.colorSpace, space != rec709 else { return image }
    // (no buffer: its values as its own label stores them, taken as Rec.709's)
    return image.matchedFromWorkingSpace(to: space)?.matchedToWorkingSpace(from: rec709) ?? image
  }

  // MARK: the table

  /// (`table`: the same values as one object, so Core Image sees the same table every frame.)
  struct Cube { let side: Int; let data: Data; let table: NSData }
  /// 64 a side: within a level of the reader on test patches, colours at the edge of what Rec.709 can show included
  /// (32 is up to 9 out there, where the conversion has a corner). 4 MB, measured in about a fifth of a second.
  static let side = 64
  private static let lock = NSLock()
  nonisolated(unsafe) private static var cubes: [Transfer: Cube] = [:]
  nonisolated(unsafe) private static var failed: Set<Transfer> = []

  /// The reader's conversion as a colour table: for each stored HDR colour, the Rec.709 colour the reader gives.
  /// One that couldn't be made isn't tried again for every frame, only when asked to (`again`: `prepare`, each time a
  /// preview is built).
  static func cube(_ transfer: Transfer, again: Bool = false) -> Cube? {
    lock.lock(); defer { lock.unlock() }
    if let made = cubes[transfer] { return made }
    if failed.contains(transfer), !again { return nil }
    guard let made = measure(transfer, side: side) else { failed.insert(transfer); return nil }
    failed.remove(transfer)
    cubes[transfer] = made
    return made
  }

  /// (The table is for Rec.2020 footage, which HLG and PQ video is; a clip tagged with one of those curves and other
  /// primaries would be a little off in colour in the preview alone.)
  /// Every colour of a `side`³ grid as one HDR frame (10-bit, Rec.2020, as footage is stored), converted to Rec.709
  /// by the converter the reader uses (VTPixelTransferSession: the same picture as the reader's to within a level,
  /// on test patches and on real iPhone Dolby Vision footage), and read back.
  static func measure(_ transfer: Transfer, side n: Int) -> Cube? {
    let w = n * n, h = n
    var source: CVPixelBuffer?
    let attrs = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
    CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_444YpCbCr10BiPlanarVideoRange, attrs, &source)
    var dest: CVPixelBuffer?
    CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, attrs, &dest)
    guard let source, let dest else { return nil }
    CVBufferSetAttachment(source, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_2020, .shouldPropagate)
    CVBufferSetAttachment(source, kCVImageBufferTransferFunctionKey, transfer.tag, .shouldPropagate)
    CVBufferSetAttachment(source, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_2020, .shouldPropagate)
    CVPixelBufferLockBaseAddress(source, [])
    guard let luma = CVPixelBufferGetBaseAddressOfPlane(source, 0), let chroma = CVPixelBufferGetBaseAddressOfPlane(source, 1) else {
      CVPixelBufferUnlockBaseAddress(source, []); return nil
    }
    let lumaRow = CVPixelBufferGetBytesPerRowOfPlane(source, 0), chromaRow = CVPixelBufferGetBytesPerRowOfPlane(source, 1)
    let kr = 0.2627, kb = 0.0593, top = Double(n - 1)
    for g in 0..<n {
      for b in 0..<n {
        for r in 0..<n {
          let R = Double(r) / top, G = Double(g) / top, B = Double(b) / top
          let y = kr * R + (1 - kr - kb) * G + kb * B, cb = (B - y) / (2 * (1 - kb)), cr = (R - y) / (2 * (1 - kr))
          let x = b * n + r
          luma.storeBytes(of: UInt16((64 + 876 * y).rounded()) << 6, toByteOffset: g * lumaRow + x * 2, as: UInt16.self)
          chroma.storeBytes(of: UInt16((512 + 896 * cb).rounded()) << 6, toByteOffset: g * chromaRow + x * 4, as: UInt16.self)
          chroma.storeBytes(of: UInt16((512 + 896 * cr).rounded()) << 6, toByteOffset: g * chromaRow + x * 4 + 2, as: UInt16.self)
        }
      }
    }
    CVPixelBufferUnlockBaseAddress(source, [])
    var session: VTPixelTransferSession?
    VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &session)
    guard let session else { return nil }
    defer { VTPixelTransferSessionInvalidate(session) }
    VTSessionSetProperty(session, key: kVTPixelTransferPropertyKey_DestinationColorPrimaries, value: kCVImageBufferColorPrimaries_ITU_R_709_2)
    VTSessionSetProperty(session, key: kVTPixelTransferPropertyKey_DestinationTransferFunction, value: kCVImageBufferTransferFunction_ITU_R_709_2)
    VTSessionSetProperty(session, key: kVTPixelTransferPropertyKey_DestinationYCbCrMatrix, value: kCVImageBufferYCbCrMatrix_ITU_R_709_2)
    guard VTPixelTransferSessionTransferImage(session, from: source, to: dest) == noErr else { return nil }
    CVPixelBufferLockBaseAddress(dest, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(dest, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(dest) else { return nil }
    let row = CVPixelBufferGetBytesPerRow(dest), bytes = base.assumingMemoryBound(to: UInt8.self)
    // Core Image's order: red fastest, then green, then blue
    var table = [Float](repeating: 1, count: n * n * n * 4)
    for b in 0..<n {
      for g in 0..<n {
        for r in 0..<n {
          let o = g * row + (b * n + r) * 4, i = (b * n * n + g * n + r) * 4
          table[i] = Float(bytes[o + 2]) / 255; table[i + 1] = Float(bytes[o + 1]) / 255; table[i + 2] = Float(bytes[o]) / 255
        }
      }
    }
    let data = table.withUnsafeBufferPointer { Data(buffer: $0) }
    return Cube(side: n, data: data, table: data as NSData)
  }

  public static func cubeText(_ transfer: Transfer, side n: Int) -> String? {
    guard let cube = measure(transfer, side: n) else { return nil }
    let v = cube.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    var out = "# \(transfer.rawValue.uppercased()), Rec.2020, as stored (0 to 1) -> Rec.709 as VidAgent's renderer reads it. Made by va-render --hdr-cube.\nLUT_3D_SIZE \(n)\n"
    for i in stride(from: 0, to: v.count, by: 4) { out += String(format: "%.4f %.4f %.4f\n", v[i], v[i + 1], v[i + 2]) }
    return out
  }

  // MARK: playing or grabbing an HDR clip on its own

  /// A composition for playing an HDR clip on its own, or grabbing frames of it: each frame as the renderer reads it
  /// (tone-mapped by the table, Rec.709), the picture upright. nil for an SDR clip, which needs none. `draw` is what
  /// else is done to each frame (the upright picture, at its time), if anything.
  /// Drawn by a compositor of our own (FrameCompositor): a player or the still-maker left to convert HDR itself hands
  /// the first frame of each read over unconverted.
  public static func playbackComposition(_ asset: AVAsset, draw: ((CIImage, CMTime) -> CIImage)? = nil) async -> AVVideoComposition? {
    guard let transfer = await transfer(of: asset), let track = try? await asset.loadTracks(withMediaType: .video).first,
          let natural = try? await track.load(.naturalSize), let turn = try? await track.load(.preferredTransform),
          let duration = try? await asset.load(.duration) else { return nil }
    await prepare([transfer])
    // the track's transform is in video's coordinates (y down), Core Image's y is up: flipped in, turned, flipped out
    let box = CGRect(origin: .zero, size: natural).applying(turn)
    let size = CGSize(width: abs(box.width).rounded(), height: abs(box.height).rounded())
    let upright = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: natural.height)
      .concatenating(turn).concatenating(CGAffineTransform(translationX: -box.minX, y: -box.minY))
      .concatenating(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: size.height))
    // (a clip that gives no frame rate plays at 30, never a frame a second)
    let named = (try? await track.load(.nominalFrameRate)).map(Double.init) ?? 0, rate = named >= 1 ? min(120, named.rounded()) : 30
    let vc = FrameCompositor.composition(renderSize: size, frameDuration: CMTime(value: 1, timescale: CMTimeScale(rate)))
    vc.instructions = [FrameCompositor.Instruction(track: track.trackID, timeRange: CMTimeRange(start: .zero, duration: duration)) { frame in
      guard var source = frame.source, !source.extent.isEmpty, !source.extent.isInfinite else { return nil }
      // (a frame stored at another size than the track shows it at, non-square pixels: brought to the track's size)
      let stored = source.extent.size
      if abs(stored.width - natural.width) >= 1 || abs(stored.height - natural.height) >= 1 {
        source = source.transformed(by: CGAffineTransform(scaleX: natural.width / stored.width, y: natural.height / stored.height))
      }
      let picture = source.transformed(by: upright)
      return draw?(picture, frame.time) ?? picture
    }]
    return vc
  }

  /// The HDR curve of a frame, by its buffer's own tag: nil for an ordinary one.
  static func transfer(of buffer: CVPixelBuffer) -> Transfer? {
    guard let tag = CVBufferCopyAttachment(buffer, kCVImageBufferTransferFunctionKey, nil) as? String else { return nil }
    if tag == kCVImageBufferTransferFunction_ITU_R_2100_HLG as String { return .hlg }
    if tag == kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ as String { return .pq }
    return nil
  }
}
