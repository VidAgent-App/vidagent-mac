// An animated GIF written a frame at a time, for Save as a GIF.
//
// ImageIO's own animated GIF keeps every frame it's given until the end and only then encodes them all: 300 frames at 640
// × 1138 came to 2.4 GB at that moment. So each frame is encoded by ImageIO on its
// own, as a one-frame GIF (its colours picked and its pixels packed there, as they would be in the animation), and its
// picture is lifted out of that file and appended to this one straight away, with its own colour table and its time on
// screen. Memory stays at about one frame whatever the length.
//
// A GIF file is a header, then blocks: extensions (0x21), pictures (0x2C) and the end (0x3B). A picture is its descriptor
// (place, size, flags), an optional colour table of its own, then its packed pixels as sub-blocks of up to 255 bytes
// ending in a zero. A one-frame GIF from ImageIO carries its colours in the file's global table; here they become the
// picture's own (local) table, so every frame keeps the colours picked for it.
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

public final class GIFWriter {
  public struct Failure: LocalizedError { public var errorDescription: String? }

  private let handle: FileHandle
  private var size: (width: Int, height: Int)?
  public private(set) var frames = 0
  private var finished = false

  /// Starts a GIF at `url` (replacing a file there).
  public init(url: URL) throws {
    try? FileManager.default.removeItem(at: url)
    guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw Failure(errorDescription: "the GIF couldn't be written") }
    handle = try FileHandle(forWritingTo: url)
  }
  deinit { if !finished { try? handle.close() } }

  public var width: Int { size?.width ?? 0 }
  public var height: Int { size?.height ?? 0 }

  /// Appends `image`, on screen for `delay` seconds (in the GIF's hundredths: rounded). The first frame sets the GIF's
  /// size; every frame is drawn at the top left.
  public func add(_ image: CGImage, delay: Double) throws {
    let picture = try Self.picture(of: image)
    var out = Data()
    if size == nil {
      size = (image.width, image.height)
      out.append(contentsOf: Array("GIF89a".utf8))
      out.append(le16(image.width)); out.append(le16(image.height))
      out.append(contentsOf: [0x00, 0x00, 0x00])                          // no global colour table, background 0, square pixels
      // loop for ever (the NETSCAPE2.0 application extension, which every player reads)
      out.append(contentsOf: [0x21, 0xFF, 0x0B]); out.append(contentsOf: Array("NETSCAPE2.0".utf8)); out.append(contentsOf: [0x03, 0x01, 0x00, 0x00, 0x00])
    }
    // its time on screen: the graphic control extension (disposal "leave in place", no transparency)
    let hundredths = max(0, min(65_535, Int((delay * 100).rounded())))
    out.append(contentsOf: [0x21, 0xF9, 0x04, 0x04]); out.append(le16(hundredths)); out.append(contentsOf: [0x00, 0x00])
    out.append(picture)
    try handle.write(contentsOf: out)
    frames += 1
  }

  /// Ends the GIF and closes its file.
  public func finish() throws {
    guard !finished else { return }
    finished = true
    try handle.write(contentsOf: Data([0x3B]))
    try handle.close()
  }

  /// `image` encoded by ImageIO as a one-frame GIF, and its picture block taken out of it with its colours as its own table.
  static func picture(of image: CGImage) throws -> Data {
    let one = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(one, UTType.gif.identifier as CFString, 1, nil) else { throw Failure(errorDescription: "a GIF couldn't be made here") }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { throw Failure(errorDescription: "a frame of the GIF couldn't be written") }
    return try picture(inGIF: one as Data)
  }

  /// The first picture block of the GIF `g`: its descriptor, with the file's global colour table made its own when it
  /// has none, then its packed pixels to their closing zero.
  static func picture(inGIF g: Data) throws -> Data {
    let b = [UInt8](g)
    func bad() -> Failure { Failure(errorDescription: "a frame of the GIF came out unreadable") }
    guard b.count > 13, b[0] == 0x47, b[1] == 0x49, b[2] == 0x46 else { throw bad() }
    var i = 13
    var global: ArraySlice<UInt8>?
    let screen = b[10]
    if screen & 0x80 != 0 {
      let n = 3 << (Int(screen & 0x07) + 1)
      guard i + n <= b.count else { throw bad() }
      global = b[i..<(i + n)]
      i += n
    }
    /// Skips sub-blocks from `j` through their closing zero; returns the index after it.
    func skipSubBlocks(_ j: Int) throws -> Int {
      var j = j
      while true {
        guard j < b.count else { throw bad() }
        let n = Int(b[j]); j += 1
        if n == 0 { return j }
        j += n
      }
    }
    while i < b.count {
      switch b[i] {
      case 0x21:                                                  // an extension: not carried over (each frame gets its own control)
        guard i + 2 <= b.count else { throw bad() }
        i = try skipSubBlocks(i + 2)
      case 0x2C:
        guard i + 10 <= b.count else { throw bad() }
        var out = Data(b[i..<(i + 9)])
        var flags = b[i + 9]
        var j = i + 10
        var table: ArraySlice<UInt8>?
        if flags & 0x80 != 0 {
          let n = 3 << (Int(flags & 0x07) + 1)
          guard j + n <= b.count else { throw bad() }
          table = b[j..<(j + n)]
          j += n
        } else if let global {
          // the global table becomes this picture's own: same size, no interlace or sort change
          let bits = UInt8(screen & 0x07)
          flags = (flags & 0x40) | 0x80 | bits
          table = global
        }
        out.append(flags)
        if let table { out.append(contentsOf: table) }
        guard j < b.count else { throw bad() }
        let start = j                                              // the minimum code size, then the sub-blocks
        let end = try skipSubBlocks(j + 1)
        out.append(contentsOf: b[start..<end])
        return out
      default:
        throw bad()
      }
    }
    throw bad()
  }

  private func le16(_ v: Int) -> Data { Data([UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)]) }
}
