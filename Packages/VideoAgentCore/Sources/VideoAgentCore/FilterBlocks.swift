// The filter lane: a filter, or a set of Adjust values, as a block of its own on a lane under the main track. It colours
// the picture beneath it for as long as it runs, across cuts, on top of each clip's own look: the main video, the bars
// round it and the overlay clips, not the texts and stickers in front (LayerOrder.laneSlot: where it's laid among them).
// No fade: it starts and stops at once. A new block covers the whole clip under the playhead, from that clip's start to
// its end. Blocks over the same moment stack: the list is back to front, a later one applied on top of those before it,
// and the lane shows that order as the effects lane does (LaneOrder.rows: the lower of two at one moment is on top).
// Layers moves one to the top or the bottom of them all. Saved as the edit's `filterBlocks`; an edit without any renders
// as it always did.
import Foundation
import CoreImage

extension EditDocument {
  /// A filter or a set of adjustments over [from, to] (timeline seconds): its `grade` (a filter and its strength, or Adjust's
  /// values, as a piece's grade holds them) applied to the whole frame there.
  public struct FilterBlock: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var from: Double, to: Double
    /// "filter" or "adjust": which of the panel's tabs it was made on (and opens on).
    public var kind: String?
    /// What the lane calls it: the filter's name, or "Adjust 1", "Adjust 2" …
    public var name: String?
    public var grade: Grade
    /// True when generated automatically rather than made by hand; cleared as soon as the user manually edits the block.
    public var auto: Bool? = nil
    public init(id: String = UUID().uuidString, from: Double, to: Double, kind: String? = nil, name: String? = nil, grade: Grade = Grade(), auto: Bool? = nil) {
      self.id = id; self.from = from; self.to = to; self.kind = kind; self.name = name; self.grade = grade; self.auto = auto
    }
    /// Drawn: a stretch of time to colour.
    public var valid: Bool { from.isFinite && to.isFinite && to > from }
    public var isAdjust: Bool { kind == "adjust" }
  }
}

extension Renderer {
  /// The filter blocks over t applied to the frame, in the edit's order (each on top of those before it): each block's
  /// grade as a piece's is drawn, its colour and then its vignette and grain.
  func filterBlocksDrawn(_ img: CIImage, at t: Double, scale k: Double) -> CIImage {
    var out = img
    for b in doc.filterBlocks where b.valid && t >= b.from && t < b.to {
      out = finished(graded(out, b.grade, scale: k), b.grade, t: t, scale: k).cropped(to: img.extent)
    }
    return out
  }
  /// The blocks over t laid on the picture composed so far, at the lanes' place among the overlay clips, texts and
  /// stickers (compose; LayerOrder.laneSlot): the picture as it is with none.
  func filterBlocksOver(_ img: CIImage, frame: CGRect, at t: Double, scale k: Double) -> CIImage {
    doc.filterBlocks.isEmpty ? img : filterBlocksDrawn(img.cropped(to: frame), at: t, scale: k)
  }
}

extension TimelineCut {
  /// The most filter blocks one video can have.
  public static let filterBlockLimit = 100

  private var filterSpans: [LaneOrder.Span] { filterBlocks.map { ($0.from, $0.to) } }
  /// Each block's row on the lane, read off the order (the lower of two at one moment is applied on top).
  public var filterRows: [Int] { LaneOrder.rows(filterSpans) }
  public func filterIndex(id: String) -> Int? { filterBlocks.firstIndex { $0.id == id } }
  /// The filter block under timeline second t (on `row`, or any), the top one first, nil for none.
  public func filterBlock(at t: Double, row: Int? = nil) -> Int? {
    let rows = filterRows
    return filterBlocks.indices.last { filterBlocks[$0].from <= t + 1e-9 && t < filterBlocks[$0].to - 1e-9 && (row == nil || rows[$0] == row) }
  }

  /// The name a new Adjust block gets: "Adjust" and the next number.
  public var nextAdjustName: String {
    let used = filterBlocks.compactMap { $0.name }.compactMap { n -> Int? in n.hasPrefix("Adjust ") ? Int(n.dropFirst(7)) : nil }
    return "Adjust \((used.max() ?? 0) + 1)"
  }

  /// A block holding `grade` over the whole clip under timeline second t, on the first row with room there (on top of
  /// those on the rows above it). Its index; nil with no clip, or when the video has as many as it can.
  public mutating func addFilterBlock(kind: String, name: String, grade: EditDocument.Grade, at t: Double) -> Int? {
    guard filterBlocks.count < Self.filterBlockLimit, let i = index(at: min(max(0, t), duration)) else { return nil }
    let start = starts[i]
    let b = EditDocument.FilterBlock(from: Self.round(start), to: Self.round(min(duration, start + pieces[i].length)), kind: kind, name: name, grade: grade)
    guard b.to - b.from >= Self.shortest - 1e-9 else { return nil }
    let rows = filterRows
    filterBlocks.append(b)
    return seatFilterBlock(filterBlocks.count - 1, wanting: 0, among: rows + [0])
  }

  @discardableResult mutating func seatFilterBlock(_ i: Int, wanting want: Int, among rows: [Int], up: Bool = false) -> Int {
    let order = LaneOrder.seat(i, wanting: want, spans: filterSpans, rows: rows, up: up)
    filterBlocks = order.map { filterBlocks[$0] }
    return order.firstIndex(of: i) ?? i
  }

  /// Block i slid along the lane, whole, inside the video (its row comes after: settleFilterBlock).
  public mutating func moveFilterBlock(_ i: Int, to from: Double) {
    guard filterBlocks.indices.contains(i) else { return }
    let length = filterBlocks[i].to - filterBlocks[i].from
    let f = Self.round(min(max(0, from), max(0, duration - length)))
    filterBlocks[i].from = f
    filterBlocks[i].to = Self.round(min(duration, f + length))
    filterBlocks[i].auto = nil
  }
  /// Its start dragged: no earlier than the video's start, leaving it as long as the shortest clip can be.
  public mutating func trimFilterBlockStart(_ i: Int, to from: Double) {
    guard filterBlocks.indices.contains(i) else { return }
    let b = filterBlocks[i], least = min(Self.shortest, b.to - b.from)
    filterBlocks[i].from = Self.round(min(max(0, from), b.to - least))
    filterBlocks[i].auto = nil
  }
  /// Its end dragged: no further than the video's end.
  public mutating func trimFilterBlockEnd(_ i: Int, to: Double) {
    guard filterBlocks.indices.contains(i) else { return }
    let b = filterBlocks[i], least = min(Self.shortest, b.to - b.from)
    filterBlocks[i].to = Self.round(max(min(duration, to), b.from + least))
    filterBlocks[i].auto = nil
  }
  /// Block i's row after it was slid, trimmed or dragged `by` rows (as settleEffect): its new index.
  @discardableResult public mutating func settleFilterBlock(_ i: Int, from base: TimelineCut, rows by: Int = 0) -> Int {
    guard filterBlocks.indices.contains(i), base.filterBlocks.count == filterBlocks.count else { return i }
    let rows = base.filterRows
    return seatFilterBlock(i, wanting: rows[i] + by, among: rows, up: by < 0)
  }

  /// Duplicate: a copy at the same moment on the row under it (on top of it: the two looks stack). Its index; nil
  /// when the video has as many as it can.
  public mutating func duplicateFilterBlock(_ i: Int) -> Int? {
    guard filterBlocks.indices.contains(i), filterBlocks.count < Self.filterBlockLimit else { return nil }
    let rows = filterRows
    var copy = filterBlocks[i]
    copy.id = UUID().uuidString
    copy.auto = nil
    filterBlocks.insert(copy, at: i + 1)
    return seatFilterBlock(i + 1, wanting: rows[i] + 1, among: Array(rows[...i]) + [rows[i] + 1] + Array(rows[(i + 1)...]))
  }

  /// Split at timeline second t: two blocks with the same name and look; the right one's index (straight after the left,
  /// on the same row), nil when a part would be too short or the video has as many as it can.
  public mutating func splitFilterBlock(_ i: Int, at t: Double) -> Int? {
    guard filterBlocks.indices.contains(i), filterBlocks.count < Self.filterBlockLimit else { return nil }
    let b = filterBlocks[i], cut = Self.round(t)
    guard cut - b.from >= Self.shortest - 1e-9, b.to - cut >= Self.shortest - 1e-9 else { return nil }
    var right = b
    right.id = UUID().uuidString
    right.from = cut
    right.auto = nil
    filterBlocks[i].to = cut
    filterBlocks[i].auto = nil
    filterBlocks.insert(right, at: i + 1)
    return i + 1
  }

  @discardableResult public mutating func deleteFilterBlock(_ i: Int) -> Bool {
    guard filterBlocks.indices.contains(i) else { return false }
    filterBlocks.remove(at: i)
    return true
  }

  /// Layers' Front and Back: block i applied on top of every other, or under them all. Its new index.
  @discardableResult public mutating func arrangeFilterBlock(_ i: Int, front: Bool) -> Int {
    guard filterBlocks.indices.contains(i) else { return i }
    let b = filterBlocks.remove(at: i)
    filterBlocks.insert(b, at: front ? filterBlocks.count : 0)
    return front ? filterBlocks.count - 1 : 0
  }

  /// What the lane calls it (a filter block takes its filter's name when the filter changes).
  public mutating func renameFilterBlock(_ i: Int, _ name: String) {
    guard filterBlocks.indices.contains(i) else { return }
    filterBlocks[i].name = name
    filterBlocks[i].auto = nil
  }

  /// Its look (the panel's Filters, strength and Adjust values, on this block).
  public mutating func setFilterBlockGrade(_ i: Int, _ g: EditDocument.Grade) {
    guard filterBlocks.indices.contains(i) else { return }
    filterBlocks[i].grade = g
    filterBlocks[i].auto = nil
  }

  /// The blocks over each of the timeline seconds `at` made two there, each part with its own id (a deleted clip's edges),
  /// as the effects are (splitEffects): `dropping` a stretch being deleted, whose parts go now; when the video has room.
  mutating func splitFilterBlocks(at times: [Double], dropping gone: (Double, Double)? = nil) {
    var parts = filterBlocks
    for t in times {
      parts = parts.flatMap { b -> [EditDocument.FilterBlock] in
        guard b.from < t - 0.001, b.to > t + 0.001 else { return [b] }
        var left = b, right = b
        right.id = UUID().uuidString
        left.to = t; right.from = t
        return [left, right]
      }
    }
    if let (a, b) = gone { parts.removeAll { $0.from >= a - 0.001 && $0.to <= b + 0.001 } }
    if parts.count <= Self.filterBlockLimit { filterBlocks = parts }
  }
  mutating func splitFilterBlocks(at t: Double) { splitFilterBlocks(at: [t]) }

  /// Presets' None (Filters › Presets): the blocks as they were before the first preset went on (one a
  /// preset made goes again).
  public mutating func restoreFilterBlocks(_ blocks: [EditDocument.FilterBlock]) { filterBlocks = blocks }

  /// The blocks kept on their moments of the footage after the pieces changed (as effects are): one whose start was cut
  /// out goes, one that now runs past the end is shortened.
  mutating func filterBlocksFollow(_ map: (Double) -> Double?, end: Double) {
    filterBlocks = filterBlocks.compactMap { b in
      guard let f = map(b.from) else { return nil }
      var m = b
      m.from = f; m.to = Self.round(min(end, f + (b.to - b.from)))
      let left = Self.round(m.to - m.from)
      return left > 0 && left >= min(Self.shortest, Self.round(b.to - b.from)) ? m : nil
    }
  }

  static func filterBlocks(in edit: [String: Any]) -> [EditDocument.FilterBlock] {
    (edit["filterBlocks"] as? [Any]).map { Array($0.prefix(EditSafety.most(on: "filterBlocks"))) }.flatMap(EditSafety.data)
      .flatMap { try? JSONDecoder().decode([EditDocument.FilterBlock].self, from: $0) } ?? []
  }
}

extension EditDocument.Grade {
  /// The grade as the edit writes it (its fields by name).
  private var fields: [String: Any] {
    (try? JSONEncoder().encode(self)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
  }
  private static func from(_ fields: [String: Any]) -> EditDocument.Grade {
    (try? JSONSerialization.data(withJSONObject: fields)).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self()
  }
  /// Its Adjust values by grade field (Adjust.keys), as a piece's `adjust` holds them.
  public var adjustValues: [String: Double] {
    // (field by field, not through JSON: the preview asks on every frame of a clip whose keyframes hold Adjust)
    var out: [String: Double] = [:]
    for key in Adjust.keys { if let v = self[adjust: key] { out[key] = v } }
    return out
  }
  /// Its HSL, Graphs and Color wheel (Adjust.mapKeys), as a piece's `maps` holds them.
  public var adjustMaps: [String: [String: [Double]]] {
    fields.reduce(into: [:]) { d, kv in
      guard Adjust.mapKeys.contains(kv.key), let m = kv.value as? [String: Any] else { return }
      let named = m.compactMapValues { v in (v as? [Any]).map { $0.compactMap { ($0 as? NSNumber)?.doubleValue } } }
      if !named.isEmpty { d[kv.key] = named }
    }
  }
  /// One Adjust field set (nil: unset), to a thousandth, as a piece's.
  public func adjusting(_ key: String, _ v: Double?) -> Self {
    guard Adjust.keys.contains(key) else { return self }
    var f = fields
    f[key] = v.map { ($0 * 1000).rounded() / 1000 }
    return Self.from(f)
  }
  /// One name on HSL, Graphs or Color wheel: nil, the resting numbers or all zeros unset it, as a piece's.
  public func adjustingMap(_ key: String, _ name: String, _ v: [Double]?, resting: [Double] = []) -> Self {
    guard Adjust.mapKeys.contains(key) else { return self }
    var f = fields
    f[key] = Adjust.setting(adjustMaps[key], key, name, v, resting: resting)
    return Self.from(f)
  }
  /// A saved preset (Filters › Presets): its Adjust becomes these values and screens; its filter kept.
  public func withAdjust(_ values: [String: Double], maps: [String: [String: [Double]]]) -> Self {
    var f = withoutAdjust.fields
    for (k, v) in values where Adjust.keys.contains(k) { f[k] = (v * 1000).rounded() / 1000 }
    for (k, m) in maps where Adjust.mapKeys.contains(k) && k != "smart" && !m.isEmpty { f[k] = m }
    return Self.from(f)
  }
  /// Adjust's Reset: every Adjust field and screen off; its filter kept.
  public var withoutAdjust: Self {
    var g = Self()
    g.filter = filter; g.filterAmount = filterAmount; g.filterBuiltin = filterBuiltin
    return g
  }
  /// The desktop's Reset on Adjust's first tab: its sliders off; its HSL, Graphs, Color wheel and filter kept.
  public var withoutAdjustSliders: Self {
    var g = self
    for k in Adjust.keys { g[adjust: k] = nil }
    return g
  }
}
