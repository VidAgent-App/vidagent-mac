// Media kinds besides video. A project can hold photos and audio (recordings, music) next to its clips:
//   photos  - used like clips in `pieces` / `broll` (in = 0, out = how long it shows), silent; the renderer turns each
//             into a still. On the main track it shows whole on the edit's background, pushing in slowly unless it's
//             marked to hold still (Piece.pushIn 0, a photo placed by hand). A full-frame B-roll photo fills the frame
//             when its shape is close, else sits over a blurred copy, and pushes in.
//   audio   - laid under the picture with `audio.tracks` (voice-over, music); a video's sound can go there too.
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

public enum MediaKind: String, Codable, Sendable {
  case video, photo, audio

  /// By the file's extension. Anything it doesn't recognise is video, which is what the analyser and the renderer expect.
  /// The Mac Media shelf uses `MediaShelf` instead: that one reads the file, and a file that isn't media stays "other".
  public static func of(_ url: URL) -> MediaKind {
    switch url.pathExtension.lowercased() {
    case "jpg", "jpeg", "heic", "heif", "png", "tif", "tiff", "webp", "gif", "dng": return .photo
    case "m4a", "mp3", "wav", "aac", "caf", "aif", "aiff", "flac": return .audio
    default: return .video
    }
  }
}

/// Where a file sits on the Mac's Media shelf. The bytes decide: a JPEG named `.mp4` is a photo, an `.m4a` is audio
/// even inside an MPEG-4 box, and a PDF or a text file is `.other`. The name is only a fallback when the header
/// isn't a format we know.
public enum MediaShelf: String, Sendable, CaseIterable {
  case video, photo, audio, other

  public static func of(_ url: URL) -> MediaShelf {
    if let found = sniff(url) { return found }
    return fromType(url)
  }

  /// The first bytes, when they are a format we know. Nil lets the file's type decide.
  private static func sniff(_ url: URL) -> MediaShelf? {
    guard let bytes = header(url), bytes.count >= 3 else { return nil }
    if bytes.starts(with: [0xFF, 0xD8, 0xFF]) { return .photo }                                  // JPEG
    if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return .photo }   // PNG
    if bytes.starts(with: [0x47, 0x49, 0x46, 0x38]) { return .photo }                            // GIF
    if bytes.starts(with: [0x49, 0x49, 0x2A, 0x00]) || bytes.starts(with: [0x4D, 0x4D, 0x00, 0x2A]) { return .photo } // TIFF, DNG
    if bytes.starts(with: [0x25, 0x50, 0x44, 0x46]) { return .other }                            // %PDF
    if bytes.starts(with: [0x50, 0x4B, 0x03, 0x04]) { return .other }                            // zip (and the documents that are zips)
    if bytes.starts(with: [0x49, 0x44, 0x33]) { return .audio }                                  // MP3 with an ID3 tag
    if bytes.starts(with: [0x66, 0x4C, 0x61, 0x43]) { return .audio }                            // fLaC
    if bytes.starts(with: [0x63, 0x61, 0x66, 0x66]) { return .audio }                            // caff
    if bytes.count >= 12, bytes.starts(with: [0x52, 0x49, 0x46, 0x46]) {
      switch String(bytes: bytes[8..<12], encoding: .ascii) {
      case "WAVE": return .audio
      case "WEBP": return .photo
      case "AVI ": return .video
      default: return nil
      }
    }
    if bytes.count >= 12, bytes.starts(with: [0x46, 0x4F, 0x52, 0x4D]) {                         // FORM
      switch String(bytes: bytes[8..<12], encoding: .ascii) {
      case "AIFF", "AIFC": return .audio
      default: return nil
      }
    }
    // ISO BMFF: box size, then "ftyp", then a 4-character brand. An .m4a is audio even when someone named it .mp4.
    if bytes.count >= 12, String(bytes: bytes[4..<8], encoding: .ascii) == "ftyp" {
      switch String(bytes: bytes[8..<12], encoding: .ascii) {
      case "M4A ", "M4B ", "M4P ": return .audio
      case "heic", "heix", "hevc", "hevx", "heim", "heis", "hevm", "hevs", "mif1", "msf1", "avif": return .photo
      default: return .video
      }
    }
    return nil
  }

  private static func header(_ url: URL) -> [UInt8]? {
    guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? handle.close() }
    return (try? handle.read(upToCount: 16)).map { [UInt8]($0) }
  }

  /// The system type (the extension, when the header said nothing). `public.data` and the other catch-alls are not media.
  private static func fromType(_ url: URL) -> MediaShelf {
    let type = (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType) ?? UTType(filenameExtension: url.pathExtension)
    guard let type, type != .data, type != .content, type != .item else { return .other }
    // Audio before movies: `.m4a` conforms to audio, and some MPEG-4 audio types also sit near a movie type.
    if type.conforms(to: .audio), !type.conforms(to: .movie), !type.conforms(to: .video) { return .audio }
    if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
    if type.conforms(to: .image) { return .photo }
    if type.conforms(to: .audio) { return .audio }
    return .other
  }
}

public enum PhotoLoader {
  /// The photo upright (EXIF orientation applied), longest side at most `maxSide`.
  public static func load(_ url: URL, maxSide: Int = 4096) -> CGImage? {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    return CGImageSourceCreateThumbnailAtIndex(src, 0, [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: maxSide,
    ] as CFDictionary)
  }

  /// JPEG of the upright photo, colour profile kept (Display P3 stays Display P3). What the editor is served for a HEIC.
  public static func jpegData(_ url: URL, maxSide: Int = 4096, quality: Double = 0.9) -> Data? {
    guard let img = load(url, maxSide: maxSide) else { return nil }
    let data = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(dest, img, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
    return CGImageDestinationFinalize(dest) ? (data as Data) : nil
  }

  /// A smaller copy (aspect kept), or the image itself when it's already small enough.
  public static func resize(_ img: CGImage, maxSide: Int) -> CGImage {
    let k = Double(maxSide) / Double(max(img.width, img.height))
    guard k < 1, let ctx = CGContext(data: nil, width: Int(Double(img.width) * k), height: Int(Double(img.height) * k), bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue) else { return img }
    ctx.interpolationQuality = .high
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
    return ctx.makeImage() ?? img
  }

  /// Upright pixel size without decoding, kept for each file while it's unchanged: the preview asks it for every photo in
  /// the edit on every change (TimelinePreview.build), and reading a photo's header each time was about half of each
  /// change's rebuild on a video with a dozen photos.
  public static func size(_ url: URL) -> CGSize? {
    let path = url.path
    let attrs = try? FileManager.default.attributesOfItem(atPath: path)
    let stamp = "\((attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)|\((attrs?[.size] as? NSNumber)?.intValue ?? -1)"
    sizeLock.lock()
    if let kept = sizes[path], kept.stamp == stamp { sizeLock.unlock(); return kept.size }
    sizeLock.unlock()
    let size = readSize(url)
    sizeLock.lock(); sizes[path] = (stamp, size); sizeLock.unlock()
    return size
  }
  private static let sizeLock = NSLock()
  nonisolated(unsafe) private static var sizes: [String: (stamp: String, size: CGSize?)] = [:]

  private static func readSize(_ url: URL) -> CGSize? {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
          let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int else { return nil }
    let o = p[kCGImagePropertyOrientation] as? Int ?? 1
    return o >= 5 ? CGSize(width: h, height: w) : CGSize(width: w, height: h)
  }
}

extension EditDocument {
  /// Photos in `pieces` and `broll` become freezes of that photo over the same time (marked `photo`), so the frame
  /// loop never has to decode them as video. Idempotent.
  public func resolvingPhotos(_ media: [String: URL]) -> EditDocument {
    func isPhoto(_ c: String) -> Bool { media[c].map { MediaKind.of($0) == .photo } ?? false }
    var d = self
    var added: [Freeze] = []
    func add(_ clip: String, _ from: Double, _ to: Double, piece: Bool? = nil, pushIn: Double? = nil, frozen: Frozen? = nil) {
      guard to > from, !freezes.contains(where: { $0.photo == true && $0.still.clip == clip && abs($0.from - from) < 1e-6 }) else { return }
      added.append(Freeze(photo: clip, from: from, to: to, piece: piece, pushIn: pushIn, frozen: frozen))
    }
    // (a Freeze's still: where it was frozen from, while the piece shows that still and no Change BG picture)
    for (p, s) in zip(pieces, pieceStarts) where isPhoto(p.clip) {
      add(p.clip, s, s + p.length, piece: true, pushIn: ClipAnimations.isCombo(p.combo) ? 0 : p.pushIn, frozen: p.frozen.flatMap { $0.still == p.clip && p.changeBG == nil ? $0 : nil })
    }
    for b in broll where isPhoto(b.clip) && !b.boxed { add(b.clip, b.from, b.to) }   // boxed ones are drawn as layers
    d.freezes += added                     // after the edit's own freezes, which win where they overlap
    return d
  }
}
