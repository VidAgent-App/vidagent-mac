// Collage from the media picker: with two or more ticked in the timeline's + picker, Collage beside Add (n) puts them in
// a grid on one screen instead of one after another. A layout is picked for how many there are (rows or columns of cells
// that fill the frame), and the picks fill its cells in the order tapped.
// - What it becomes: the first pick is a clip on the main track at the nearest cut, placed and cropped into the first
//   cell (its Transform and crop, as Maintrack puts an overlay's box back); each other pick is an overlay from that
//   clip's start, its box the cell and its crop the middle of its picture at the cell's shape (it fills the cell, as a
//   collage's pictures do).
// - How long: as long as the shortest video among them (the part kept with the picker's Trim), so every cell plays the
//   whole time; photos only, a photo's usual length.
// - How many: up to 7 (collageMost: its layouts, and a main clip and six overlay videos, which every device takes).
//   Refused, nothing changed, when the overlays already showing there would make one too many.
import CoreGraphics
import Foundation

/// A collage's layout: its cells on the frame (shares of its width and height, from the top left), in the order the
/// picks fill them.
public struct CollageLayout: Equatable, Sendable, Identifiable {
  /// Its name for the picker ("rows-1-2": a row of one over a row of two).
  public let id: String
  public let cells: [CGRect]

  /// Rows from the top, each `n` cells across, every row as tall.
  public static func rows(_ counts: [Int]) -> CollageLayout {
    let h = 1 / Double(counts.count)
    let cells = counts.enumerated().flatMap { r, n in
      (0..<n).map { k in CGRect(x: Double(k) / Double(n), y: Double(r) * h, width: 1 / Double(n), height: h) }
    }
    return CollageLayout(id: "rows-" + counts.map(String.init).joined(separator: "-"), cells: cells)
  }

  /// Columns from the left, each `n` cells down, every column as wide.
  public static func columns(_ counts: [Int]) -> CollageLayout {
    let w = 1 / Double(counts.count)
    let cells = counts.enumerated().flatMap { c, n in
      (0..<n).map { k in CGRect(x: Double(c) * w, y: Double(k) / Double(n), width: w, height: 1 / Double(n)) }
    }
    return CollageLayout(id: "columns-" + counts.map(String.init).joined(separator: "-"), cells: cells)
  }

  /// The layouts for `count` picks, the first the default; none outside 2…TimelineCut.collageMost.
  public static func layouts(for count: Int) -> [CollageLayout] {
    switch count {
    case 2: return [rows([1, 1]), columns([1, 1])]
    case 3: return [rows([1, 1, 1]), columns([1, 1, 1]), rows([1, 2]), columns([1, 2])]
    case 4: return [rows([2, 2]), rows([1, 1, 1, 1]), rows([1, 3]), columns([1, 3])]
    case 5: return [rows([2, 3]), rows([3, 2]), rows([1, 2, 2]), columns([2, 3])]
    case 6: return [rows([2, 2, 2]), rows([3, 3]), rows([1, 2, 3]), columns([3, 3])]
    case 7: return [rows([2, 3, 2]), rows([1, 3, 3]), rows([3, 1, 3]), columns([3, 4])]
    default: return []
    }
  }
}

extension TimelineCut {
  /// The most a collage takes: one on the main track and as many overlays as can show at once.
  /// (Seven: the layouts there are, `CollageLayout.layouts(for:)`, and a main clip and six overlays, which every device takes.)
  public static let collageMost = 7

  /// One of a collage's picks: a video (`length`: all of its footage; `part`: the source seconds kept with the picker's
  /// Trim, nil for all) or a photo, and its upright pixels.
  public struct CollagePick: Equatable, Sendable {
    public var clip: String
    public var photo: Bool
    public var length: Double
    public var part: ClosedRange<Double>?
    public var upright: CGSize
    public init(clip: String, photo: Bool, length: Double, part: ClosedRange<Double>? = nil, upright: CGSize) {
      self.clip = clip; self.photo = photo; self.length = length; self.part = part; self.upright = upright
    }
  }

  /// The middle of a picture `upright` at the shape of a cell of the frame (`cell`: shares of it): what fills the cell.
  public func collageCrop(_ upright: CGSize, cell: CGRect) -> CGRect {
    let aspect = (cell.width * Double(shape.width)) / max(1e-9, cell.height * Double(shape.height))
    let r = Framing.centred(upright, aspect: aspect)
    return CGRect(x: (r.minX * 1000).rounded() / 1000, y: (r.minY * 1000).rounded() / 1000,
                  width: (r.width * 1000).rounded() / 1000, height: (r.height * 1000).rounded() / 1000)
  }

  /// How long a collage of `picks` is: its shortest video (the part kept), or `photoLength` with photos only.
  public static func collageLength(_ picks: [CollagePick], photoLength: Double) -> Double {
    let videos = picks.filter { !$0.photo }.map { p in part(p.part, of: p.length) }.map { $0.b - $0.a }
    return round(videos.min() ?? photoLength)
  }

  /// Collage: `picks` in `layout`'s cells, in order: the first a clip on the main track at place `i` placed and cropped
  /// into the first cell, the rest overlays from its start in theirs, all as long as collageLength. The clip's index;
  /// nil, and nothing changed, when the picks don't match the layout, it would be too short, or the overlays already
  /// showing there would make more than can show at once.
  @discardableResult
  public mutating func addCollage(_ picks: [CollagePick], layout: CollageLayout, at i: Int, photoLength: Double) -> Int? {
    guard (2...Self.collageMost).contains(picks.count), layout.cells.count == picks.count, (0...pieces.count).contains(i),
          picks.allSatisfy({ $0.upright.width > 0 && $0.upright.height > 0 && $0.length.isFinite }) else { return nil }
    let length = Self.collageLength(picks, photoLength: photoLength)
    guard length >= Self.shortest - 1e-9 else { return nil }
    let before = self
    // each pick as an overlay boxed in its cell, showing the middle of its picture at the cell's shape
    let boxed: [ClipOverlayItem] = zip(picks, layout.cells).map { p, cell in
      let a = p.photo ? 0 : Self.part(p.part, of: p.length).a
      var o = ClipOverlayItem(clip: p.clip, a: a, b: Self.round(a + length), from: 0,
                              x: ((cell.midX) * 1_000_000).rounded() / 1_000_000, y: ((cell.midY) * 1_000_000).rounded() / 1_000_000,
                              size: ((cell.width) * 1_000_000).rounded() / 1_000_000, photo: p.photo)
      let crop = collageCrop(p.upright, cell: cell)
      let whole = abs(crop.width - p.upright.width) < 0.5 && abs(crop.height - p.upright.height) < 0.5
      o.crop = whole ? nil : EditDocument.Rect(crop)
      return o
    }
    for p in picks where !p.photo { sourceLength[p.clip] = max(sourceLength[p.clip] ?? 0, p.length) }
    // the first goes on the main track, its box as its Transform (what sat on the footage after the cut moves along)
    let old = pieces
    pieces.insert(Self.putBack(boxed[0], upright: picks[0].upright, shape: shape), at: i)
    soundsFollow(old)
    let start = starts[i]
    for var o in boxed.dropFirst() {
      o.from = Self.round(start)
      o.tag = freshClipOverlayTag
      let rowsNow = clipOverlayRows
      clipOverlays.append(o)
      guard clipOverlayFits(clipOverlays.count - 1) else { self = before; return nil }
      _ = seatClipOverlay(clipOverlays.count - 1, wanting: 0, among: rowsNow + [0])
    }
    return i
  }
}
