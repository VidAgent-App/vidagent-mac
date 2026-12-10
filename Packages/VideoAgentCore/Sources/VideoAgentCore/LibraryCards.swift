// The media picker's Library: ready-made pieces to add like your own clip, made on the device when picked: plain colour
// cards (black, white, a highlighter yellow and the rest) or any other shade, and gradients. A card is drawn at the
// video's own size and written as a PNG into the video's media, where it is a photo like any other, drawn as any photo
// is. A card picked again at the same size is the same file, not another copy.
import Foundation
import CoreGraphics

public struct LibraryCard: Sendable, Equatable, Identifiable {
  /// A colour as sRGB, 0…1 each.
  public struct RGB: Sendable, Equatable, Hashable {
    public var r: Double, g: Double, b: Double
    public init(r: Double, g: Double, b: Double) { self.r = Self.unit(r); self.g = Self.unit(g); self.b = Self.unit(b) }
    /// "#F8B7BB" or "f8b7bb"; nil for anything else.
    public init?(hex: String) {
      var s = hex.trimmingCharacters(in: .whitespaces)
      if s.hasPrefix("#") { s.removeFirst() }
      guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
      self.init(r: Double((v >> 16) & 0xFF) / 255, g: Double((v >> 8) & 0xFF) / 255, b: Double(v & 0xFF) / 255)
    }
    /// "f8b7bb": its bytes, as a file name has them.
    public var hex: String { String(format: "%02x%02x%02x", byte(r), byte(g), byte(b)) }
    public var cg: CGColor { CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [CGFloat(r), CGFloat(g), CGFloat(b), 1])! }
    private func byte(_ v: Double) -> Int { Int((v * 255).rounded()) }
    private static func unit(_ v: Double) -> Double { v.isFinite ? min(1, max(0, v)) : 0 }
  }

  public enum Fill: Sendable, Equatable {
    case color(RGB)
    /// From the first colour to the last, evenly, top to bottom; turned `degrees`, its end swings to the right (45: top
    /// left to bottom right).
    case gradient([RGB], degrees: Double)
  }

  /// "black", "highlighter", "sunset", or "c-f8b7bb" for a shade picked by hand.
  public let id: String
  /// What it's called to someone using VoiceOver, and on the tile.
  public let name: String
  public let fill: Fill

  public init(id: String, name: String, fill: Fill) { self.id = id; self.name = name; self.fill = fill }

  /// A plain card of any shade (the Library's colour wheel).
  public static func color(_ c: RGB) -> LibraryCard {
    if let named = colors.first(where: { $0.fill == .color(c) }) { return named }
    return LibraryCard(id: "c-" + c.hex, name: "Colour " + c.hex.uppercased(), fill: .color(c))
  }

  /// The name its picture has in the video's media ("black-card.png"): a short id the AI and Layers show too.
  public var fileStem: String { id + "-card" }

  /// Its colour when it's one plain colour.
  public var plain: RGB? { if case .color(let c) = fill { return c }; return nil }

  // MARK: the Library's cards

  private static func card(_ id: String, _ name: String, _ hex: String) -> LibraryCard {
    LibraryCard(id: id, name: name, fill: .color(RGB(hex: hex)!))
  }
  private static func gradient(_ id: String, _ name: String, _ hexes: [String], _ degrees: Double = 0) -> LibraryCard {
    LibraryCard(id: id, name: name, fill: .gradient(hexes.map { RGB(hex: $0)! }, degrees: degrees))
  }

  /// The plain colour cards, in the Library's order: black and white first, the ones people reach for (a black card
  /// under text, a white one behind a cut-out).
  public static let colors: [LibraryCard] = [
    card("black", "Black", "#000000"),
    card("white", "White", "#FFFFFF"),
    card("highlighter", "Highlighter yellow", "#FFF200"),
    card("pink", "Pink", "#F8B7BB"),
    card("cream", "Cream", "#F1E1A6"),
    card("lilac", "Lilac", "#D7DBFE"),
    card("sage", "Sage", "#D7D7CB"),
    card("cyan", "Cyan", "#00C2E0"),
    card("orange", "Orange", "#FF8A1F"),
    card("navy", "Navy", "#1D2B53"),
    card("hotpink", "Hot pink", "#FF4F9A"),
    card("red", "Red", "#E8382F"),
  ]

  /// Gradients, top to bottom unless turned.
  public static let gradients: [LibraryCard] = [
    gradient("sunset", "Sunset gradient", ["#FF7E5F", "#FEB47B"]),
    gradient("ocean", "Ocean gradient", ["#1E8FB5", "#7FDCEF"]),
    gradient("dusk", "Dusk gradient", ["#2B1F5C", "#C04D8B", "#F7A26B"]),
    gradient("mint", "Mint gradient", ["#43E97B", "#38F9D7"], 45),
    gradient("peach", "Peach gradient", ["#FFE1E6", "#F3A0AE"]),
    gradient("night", "Night gradient", ["#0F2027", "#203A43", "#2C5364"]),
  ]

  /// Every card the Library shows, plain ones first.
  public static let all: [LibraryCard] = colors + gradients

  // MARK: its picture

  /// Its picture, `width` × `height` pixels, sRGB and opaque.
  public func picture(width: Int, height: Int) -> CGImage? {
    let w = max(1, width), h = max(1, height)
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
    let box = CGRect(x: 0, y: 0, width: w, height: h)
    switch fill {
    case .color(let rgb):
      c.setFillColor(rgb.cg); c.fill(box)
    case .gradient(let stops, let degrees):
      guard let first = stops.first else { return nil }
      c.setFillColor(first.cg); c.fill(box)
      guard stops.count > 1,
            let g = CGGradient(colorsSpace: space, colors: stops.map(\.cg) as CFArray,
                               locations: stops.indices.map { CGFloat($0) / CGFloat(stops.count - 1) }) else { break }
      let (from, to) = Self.line(width: Double(w), height: Double(h), degrees: degrees)
      c.drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
    return c.makeImage()
  }

  /// A gradient's line through the middle of a `width` × `height` picture, from top to bottom turned `degrees` (its end
  /// to the right), long enough that its ends reach the picture's farthest corners (as CSS's linear-gradient). In the
  /// context's own coordinates, y up.
  public static func line(width w: Double, height h: Double, degrees: Double) -> (CGPoint, CGPoint) {
    let a = degrees * .pi / 180
    let dx = sin(a), dy = -cos(a)                           // down on the picture is -y in the context
    let half = (abs(w * dx) + abs(h * dy)) / 2
    let cx = w / 2, cy = h / 2
    return (CGPoint(x: cx - dx * half, y: cy - dy * half), CGPoint(x: cx + dx * half, y: cy + dy * half))
  }

  /// Writes its picture, `width` × `height`, as a PNG at `url`.
  public func write(to url: URL, width: Int, height: Int) throws {
    guard let image = picture(width: width, height: height) else { throw CocoaError(.fileWriteUnknown) }
    try Frames.writePNG(image, to: url)
  }

  /// The video's own media already holding this card at `width` × `height`, made earlier: its id. The card's file is
  /// named `<fileStem>.png`, or `<fileStem>-2.png` and so on when another size was made first.
  public func made(in media: [(id: String, file: URL)], width: Int, height: Int) -> String? {
    media.first { m in
      guard m.id == fileStem || (m.id.hasPrefix(fileStem + "-") && Int(m.id.dropFirst(fileStem.count + 1)) != nil),
            m.file.pathExtension.lowercased() == "png", let size = PhotoLoader.size(m.file),
            Int(size.width) == width && Int(size.height) == height else { return false }
      return looksLike(m.file)                         // (a picture of someone's own that happens to have the name isn't it)
    }?.id
  }

  /// Whether the picture at `url` is this card: a small copy of it against a small drawing of the card.
  func looksLike(_ url: URL) -> Bool {
    guard let small = PhotoLoader.load(url, maxSide: 16), let mine = picture(width: small.width, height: small.height),
          let a = Self.bytes(small), let b = Self.bytes(mine), a.count == b.count, !a.isEmpty else { return false }
    let off = zip(a, b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
    return Double(off) / Double(a.count) < 6
  }

  /// A picture's sRGB bytes, RGBX.
  private static func bytes(_ image: CGImage) -> [UInt8]? {
    var px = [UInt8](repeating: 0, count: image.width * image.height * 4)
    let ok = px.withUnsafeMutableBytes { buf -> Bool in
      guard let c = CGContext(data: buf.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
      c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
      return true
    }
    return ok ? px : nil
  }
}

extension LibraryCard {
  /// The shape a Library card or motion picked into the video is made at: when a new video takes its first item's shape
  /// (`followsPicks`), the shape of the first photo or video picked with it, so a black card first and landscape clips
  /// after open a landscape video; otherwise, or with no picture in the pick, the video's own.
  public static func videoShape(_ current: TimelineCut.Shape, followsPicks: Bool, firstPicture: CGSize?) -> TimelineCut.Shape {
    guard followsPicks, let p = firstPicture, let s = TimelineCut.shape(forPicture: p) else { return current }
    return s
  }
}
