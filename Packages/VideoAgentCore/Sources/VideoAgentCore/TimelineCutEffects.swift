// The effects lane: a picked effect is a block of its own on a lane under the main track, named for what it plays on and
// what it is ("Main video | Zoom Lens"), that starts at the playhead, runs for about three seconds, and is slid along the
// lane and trimmed by its ends, across cuts, as far as the video's end. Two at the same moment sit on two rows. A block
// is the edit's `creatorEffects` entry as it always was (a timed thing over the whole video, EditDocument.CreatorEffect),
// so an edit from before the lane opens with its effects as blocks at the same times, and the render didn't change for
// them. The list is back to front: a later one is drawn on top of the ones before it (Renderer.creatorEffects draws them
// in order, each on the one before), and the lane shows that order as the overlay lane does (LaneOrder.rows): an effect
// sits one row under the lowest of those behind it that it overlaps in time, so the lower of two at one moment is the one
// on top. Layers moves one to the top or the bottom of them all. A block slid or trimmed keeps its row while that row has
// room where it now is, and otherwise takes the next row down. They stay on their footage as the main track changes
// (TimelineCut.soundsFollow), and splitting a clip leaves a block over the cut whole (it isn't the clip's any more).
// Deleting a clip takes only the part of a block over that clip.
import Foundation

/// A lane's rows read off its order (the overlay lane's rule, for any blocks with a start and an end): each block one row
/// under the lowest of those before it in the list that it overlaps in time, on the first row when there are none.
public enum LaneOrder {
  public typealias Span = (from: Double, to: Double)

  public static func overlap(_ a: Span, _ b: Span) -> Bool { a.from < b.to - 1e-9 && b.from < a.to - 1e-9 }

  public static func rows(_ spans: [Span]) -> [Int] {
    var rows: [Int] = []
    for (j, s) in spans.enumerated() {
      var r = 0
      for k in 0..<j where overlap(spans[k], s) { r = max(r, rows[k] + 1) }
      rows.append(r)
    }
    return rows
  }

  /// The order (the blocks' places now) with block i on row `row`, the others' rows being `rows`: after those it overlaps
  /// on the rows above, before those on the rows below. The others keep their order where they can; when they can't they
  /// go by row, which changes nothing between any two that show together.
  static func order(_ i: Int, onRow row: Int, spans: [Span], rows: [Int]) -> [Int] {
    let over = spans.indices.filter { $0 != i && overlap(spans[$0], spans[i]) }
    let behind = over.filter { rows[$0] < row }, front = over.filter { rows[$0] > row }
    var others = spans.indices.filter { $0 != i }
    func place(_ list: [Int]) -> Int? {
      let lo = (behind.compactMap { list.firstIndex(of: $0) }.max() ?? -1) + 1
      let hi = front.compactMap { list.firstIndex(of: $0) }.min() ?? list.count
      return lo <= hi ? min(max(min(i, list.count), lo), hi) : nil
    }
    if place(others) == nil { others.sort { rows[$0] != rows[$1] ? rows[$0] < rows[$1] : $0 < $1 } }
    others.insert(i, at: place(others) ?? others.count)
    return others
  }

  /// Block i given a row among the others (whose rows are `rows`): row `want` when none of those it overlaps is on it,
  /// otherwise the next row with room below (`up`, dragged upwards: the next with room above first). The new order.
  public static func seat(_ i: Int, wanting want: Int, spans: [Span], rows: [Int], up: Bool = false) -> [Int] {
    guard spans.indices.contains(i), rows.count == spans.count else { return Array(spans.indices) }
    let taken = Set(spans.indices.filter { $0 != i && overlap(spans[$0], spans[i]) }.map { rows[$0] })
    var row = max(0, want)
    if up, let above = stride(from: row, through: 0, by: -1).first(where: { !taken.contains($0) }) { row = above }
    while taken.contains(row) { row += 1 }
    return order(i, onRow: row, spans: spans, rows: rows)
  }
}

extension TimelineCut {
  public static let effectLength = 3.0
  /// The shortest a handle makes a block (one already shorter keeps its length).
  public static let effectLeast = 0.3

  private var effectSpans: [LaneOrder.Span] { creatorEffects.map { ($0.from, $0.to) } }
  /// Each effect's row on the lane, read off the order (the lower of two at one moment is drawn on top).
  public var effectRows: [Int] { LaneOrder.rows(effectSpans) }
  /// The effect with this id, by its place in the list.
  public func effectIndex(id: String) -> Int? { creatorEffects.firstIndex { $0.id == id } }
  /// The effect under timeline second t (on `row`, or any), the top one first, nil for none.
  public func effect(at t: Double, row: Int? = nil) -> Int? {
    let rows = effectRows
    return creatorEffects.indices.last { creatorEffects[$0].from <= t + 1e-9 && t < creatorEffects[$0].to - 1e-9 && (row == nil || rows[$0] == row) }
  }

  /// `e` laid on the lane from the playhead `t` for `length` seconds, what's left of the video at most (near the end it
  /// starts early enough to run a second, or all of a shorter video), on the first row with room at its moment (on top of
  /// what's on the rows above it there). Its index; nil when the video already has as many effects as it can.
  public mutating func addEffect(_ e: EditDocument.CreatorEffect, at t: Double, length: Double = TimelineCut.effectLength) -> Int? {
    guard drawnEffects.count < CreatorEffects.limit, duration >= Self.shortest, length >= Self.shortest else { return nil }
    let room = min(duration, length, max(Self.shortest, 1))
    var e = e
    // (at or before the playhead: drawn there at once, as a sticker. A clip's start the editor snaps it to is tidied to
    // the thousandth first, by the caller: a sum of clip lengths can be a hair under one)
    e.from = min(Self.roundDown(max(0, t)), Self.round(duration - room))
    e.to = Self.round(min(duration, e.from + length))
    guard e.to - e.from >= Self.shortest - 1e-9 else { return nil }
    let rows = effectRows
    creatorEffects.append(e)
    return seatEffect(creatorEffects.count - 1, wanting: 0, among: rows + [0])
  }

  /// Effect i given a row among the others (TimelineCut's `LaneOrder.seat`): its new index.
  @discardableResult mutating func seatEffect(_ i: Int, wanting want: Int, among rows: [Int], up: Bool = false) -> Int {
    let order = LaneOrder.seat(i, wanting: want, spans: effectSpans, rows: rows, up: up)
    creatorEffects = order.map { creatorEffects[$0] }
    return order.firstIndex(of: i) ?? i
  }

  /// Effect i slid along the lane, whole, kept inside the video. Its row is given afterwards (settleEffect).
  public mutating func moveEffect(_ i: Int, to from: Double) {
    guard creatorEffects.indices.contains(i) else { return }
    let length = creatorEffects[i].to - creatorEffects[i].from
    let f = Self.round(min(max(0, from), max(0, duration - length)))
    creatorEffects[i].from = f
    creatorEffects[i].to = Self.round(min(duration, f + length))
    creatorEffects[i].auto = nil
  }

  /// Its start dragged to `from`: no earlier than the video's start, and leaving it `effectLeast` long (or as it is, when
  /// it's shorter).
  public mutating func trimEffectStart(_ i: Int, to from: Double) {
    guard creatorEffects.indices.contains(i) else { return }
    let e = creatorEffects[i], least = min(Self.effectLeast, e.to - e.from)
    creatorEffects[i].from = Self.round(min(max(0, from), e.to - least))
    creatorEffects[i].auto = nil
    keepEffectKeyframes(i, startMovedFrom: e.from)                 // (on the same moments of the timeline)
  }

  public mutating func trimEffectEnd(_ i: Int, to: Double) {
    guard creatorEffects.indices.contains(i) else { return }
    let e = creatorEffects[i], least = min(Self.effectLeast, e.to - e.from)
    creatorEffects[i].to = Self.round(max(min(duration, to), e.from + least))
    creatorEffects[i].auto = nil
  }

  /// Effect i's row after it was slid or trimmed, or dragged `by` rows down the lane (up: negative): `base` is the cut
  /// before (the same effects in the same order; only i's times differ). It keeps the row it was on, or the one it was
  /// dragged to, when none of those it now shows with is on that row; otherwise the next row with room below (dragged
  /// upwards: above). The others stay on their rows. Its new index.
  @discardableResult public mutating func settleEffect(_ i: Int, from base: TimelineCut, rows by: Int = 0) -> Int {
    guard creatorEffects.indices.contains(i), base.creatorEffects.count == creatorEffects.count else { return i }
    let rows = base.effectRows
    return seatEffect(i, wanting: rows[i] + by, among: rows, up: by < 0)
  }

  /// Duplicate: a copy at the same moment on the row under it (so on top of it), the others staying on their rows. Its
  /// index; nil when the video has as many effects as it can.
  public mutating func duplicateEffect(_ i: Int) -> Int? {
    guard creatorEffects.indices.contains(i), drawnEffects.count < CreatorEffects.limit else { return nil }
    let rows = effectRows
    var copy = creatorEffects[i]
    copy.id = UUID().uuidString
    copy.auto = nil
    creatorEffects.insert(copy, at: i + 1)
    return seatEffect(i + 1, wanting: rows[i] + 1, among: Array(rows[...i]) + [rows[i] + 1] + Array(rows[(i + 1)...]))
  }

  /// Delete: the block goes.
  @discardableResult public mutating func deleteEffect(_ i: Int) -> Bool {
    guard creatorEffects.indices.contains(i) else { return false }
    creatorEffects.remove(at: i)
    return true
  }

  /// Replace effect: another effect in its place, at its times, on what it played on, with that effect's own settings.
  public mutating func replaceEffect(_ i: Int, with template: CreatorEffects.Template) {
    guard creatorEffects.indices.contains(i) else { return }
    let old = creatorEffects[i]
    var e = template.effect(from: old.from, to: old.to)             // (another effect's sliders: no keyframes)
    e.id = old.id; e.object = old.object; e.layer = old.layer
    creatorEffects[i] = e
  }

  /// A new pick for the block just placed (Video effects still open): the pick's effect at the block's start, as long as
  /// the pick's own (an opening's In length), inside the video, on a row with room. Its new index.
  @discardableResult public mutating func replaceEffect(_ i: Int, with template: CreatorEffects.Template, length: Double) -> Int {
    guard creatorEffects.indices.contains(i) else { return i }
    let base = self
    replaceEffect(i, with: template)
    trimEffectEnd(i, to: creatorEffects[i].from + length)
    return settleEffect(i, from: base)
  }

  /// Layers' Front and Back: effect i on top of every other, or under them all. Its new index.
  @discardableResult public mutating func arrangeEffect(_ i: Int, front: Bool) -> Int {
    guard creatorEffects.indices.contains(i) else { return i }
    let e = creatorEffects.remove(at: i)
    creatorEffects.insert(e, at: front ? creatorEffects.count : 0)
    return front ? creatorEffects.count - 1 : 0
  }

  /// Object: on every video (drawn over the overlay lane's clips too) or on the main video.
  public mutating func setEffectObject(_ i: Int, allVideos: Bool) {
    guard creatorEffects.indices.contains(i) else { return }
    creatorEffects[i].object = allVideos ? "all" : nil
    creatorEffects[i].auto = nil
  }

  /// Effect i on every video, laid in front of everything drawn over the main track. Those drawn over the main track get
  /// their places as Arrange layers gives them (setDrawnOrder), the rest as they're drawn at its start.
  public mutating func coverEverything(effect i: Int) {
    guard creatorEffects.indices.contains(i) else { return }
    creatorEffects[i].object = "all"
    var order = fullOrder(at: creatorEffects[i].from)
    order.removeAll { $0 == .effect(i) }
    order.append(.effect(i))
    _ = setDrawnOrder(order)
  }

  public func effectCoversTexts(_ i: Int) -> Bool {
    guard creatorEffects.indices.contains(i), creatorEffects[i].onAllVideos, creatorEffects[i].layer != nil else { return false }
    let order = drawnOrder
    guard let at = order.firstIndex(of: .effect(i)) else { return false }
    return !order[(at + 1)...].contains { item in
      switch item { case .text, .sticker, .captions: return true; case .clipOverlay, .graphicClip, .effect: return false }
    }
  }

  public mutating func sendEffectUnderTexts(_ i: Int) {
    guard creatorEffects.indices.contains(i) else { return }
    creatorEffects[i].object = "all"
    var order = fullOrder(at: creatorEffects[i].from)
    guard order.contains(where: { if case .text = $0 { return true }; if case .sticker = $0 { return true }; return $0 == .captions }) else { return }
    order.removeAll { $0 == .effect(i) }
    let first = order.firstIndex { item in
      switch item { case .text, .sticker, .captions: return true; case .clipOverlay, .graphicClip, .effect: return false }
    } ?? order.count
    order.insert(.effect(i), at: first)
    _ = setDrawnOrder(order)
  }

  /// The bands of the Mac's upper tracks with something in them, bottom to top: the text rows when there's a text, the
  /// auto captions' when they're on, the sticker rows when there's a sticker.
  public var layerBands: [LayerBand] {
    (texts.isEmpty ? [] : [.texts]) + (captionEdits.on ? [.captions] : []) + (overlays.isEmpty ? [] : [.stickers])
  }

  /// Where effect i is among the bands (bottom to top; nil: the edit's own, layerBands): 0 under them all, k just over
  /// the k-th, bands.count over them all. One on the main video, or on every video without a place, is under them all
  /// (it's drawn just in front of the overlay clips). A placed one is at the gap that agrees most with what it covers:
  /// the fewest of the bands under the gap drawn in front of it and of those over it drawn behind it (none, after a drag
  /// to that gap: placeEffect); between two of one band (Layer Order's steps can put it there) the lower gap of two that
  /// agree as well.
  public func effectGap(_ i: Int, bands: [LayerBand]? = nil) -> Int {
    guard creatorEffects.indices.contains(i), creatorEffects[i].onAllVideos, creatorEffects[i].layer != nil else { return 0 }
    let bands = bands ?? layerBands
    let order = drawnOrder
    guard let at = order.firstIndex(of: .effect(i)) else { return 0 }
    // (each band's count behind it and in front of it)
    var behind = [Int](repeating: 0, count: bands.count), ahead = behind
    for (n, item) in order.enumerated() where n != at {
      guard let b = LayerBand(item), let k = bands.firstIndex(of: b) else { continue }
      if n < at { behind[k] += 1 } else { ahead[k] += 1 }
    }
    var best = 0, least = Int.max
    for g in 0...bands.count {
      let cost = ahead[..<g].reduce(0, +) + behind[g...].reduce(0, +)
      if cost < least { (best, least) = (g, cost) }
    }
    return best
  }

  /// Effect i on every video, put at gap `gap` among `bands` (bottom to top, nil: layerBands; effectGap numbers them):
  /// in front of everything of the bands under it, behind everything of those over it, as the Mac's effects rows it was
  /// dragged to stand. The overlay clips and the other effects keep their places. Where the order has one of a band over
  /// the gap drawn behind one of a band under it (Arrange layers can put a sticker behind a text, and the auto captions
  /// are drawn in front of the stickers while their rows are under the stickers'), the fewer of those come to the
  /// effect's side of it, in their own order, so what it covers is what's under its row. Over them all: coverEverything.
  public mutating func placeEffect(_ i: Int, gap: Int, bands: [LayerBand]? = nil) {
    guard creatorEffects.indices.contains(i) else { return }
    let bands = bands ?? layerBands
    let g = min(max(0, gap), bands.count)
    if g == bands.count { coverEverything(effect: i); return }
    creatorEffects[i].object = "all"
    var order = fullOrder(at: creatorEffects[i].from)
    order.removeAll { $0 == .effect(i) }
    let under = Set(bands[..<g]), over = Set(bands[g...])
    func isUnder(_ x: LayerItem) -> Bool { LayerBand(x).map(under.contains) ?? false }
    func isOver(_ x: LayerItem) -> Bool { LayerBand(x).map(over.contains) ?? false }
    // just in front of the front-most under it, those over it behind there coming in front of it
    var inFront: (order: [LayerItem], moved: Int)? = nil
    if let last = order.lastIndex(where: isUnder) {
      let back = order[...last]
      let up = back.filter(isOver)
      inFront = (back.filter { !isOver($0) } + [.effect(i)] + up + Array(order[(last + 1)...]), up.count)
    }
    // just behind the back-most over it, those under it in front of there going behind it
    var behind: (order: [LayerItem], moved: Int)? = nil
    if let first = order.firstIndex(where: isOver) {
      let front = order[first...]
      let down = front.filter(isUnder)
      behind = (Array(order[..<first]) + down + [.effect(i)] + front.filter { !isUnder($0) }, down.count)
    }
    let pick: [LayerItem]
    switch (inFront, behind) {
    case let (a?, b?): pick = b.moved < a.moved ? b.order : a.order
    case let (a?, nil): pick = a.order
    case let (nil, b?): pick = b.order
    case (nil, nil): pick = order + [.effect(i)]
    }
    _ = setDrawnOrder(pick)
  }

  /// The effects rows: each effect's gap among `bands` (effectGap) and its row among the effects at that gap,
  /// read off their order there (the lower of two at one moment is drawn on top).
  public func effectGaps(bands: [LayerBand]? = nil) -> [(gap: Int, row: Int)] {
    let bands = bands ?? layerBands
    let gaps = creatorEffects.indices.map { effectGap($0, bands: bands) }
    var rows = [Int](repeating: 0, count: creatorEffects.count)
    for g in Set(gaps) {
      let ids = creatorEffects.indices.filter { gaps[$0] == g }
      for (n, r) in LaneOrder.rows(ids.map { (creatorEffects[$0].from, creatorEffects[$0].to) }).enumerated() { rows[ids[n]] = r }
    }
    return creatorEffects.indices.map { (gaps[$0], rows[$0]) }
  }

  /// The effects over each of the timeline seconds `at` made two there, each part with its own id (as a deleted clip's
  /// edges leave them): when the video has room for them all, counted once all the cuts are made; otherwise nothing changes.
  /// `dropping`: a stretch being deleted, whose parts go now (they would anyway) and so aren't counted.
  mutating func splitEffects(at times: [Double], dropping gone: (Double, Double)? = nil) {
    var parts = creatorEffects
    for t in times {
      parts = parts.flatMap { e -> [EditDocument.CreatorEffect] in
        guard e.from < t - 0.001, e.to > t + 0.001 else { return [e] }
        var left = e, right = e
        right.id = UUID().uuidString
        left.to = t; right.from = t
        (left.keyframes, right.keyframes) = Self.splitEffectKeyframes(e, at: t)   // (each part its own, one at the cut)
        return [left, right]
      }
    }
    if let (a, b) = gone { parts.removeAll { $0.from >= a - 0.001 && $0.to <= b + 0.001 } }
    if parts.count + ownEffectsCount <= CreatorEffects.limit { creatorEffects = parts }
  }
  mutating func splitEffects(at t: Double) { splitEffects(at: [t]) }

  /// Splits standalone effect block `i` in two at `t`, preserving keyframes on both halves; returns the right half's index.
  public mutating func splitEffectBlock(_ i: Int, at t: Double) -> Int? {
    guard creatorEffects.indices.contains(i), creatorEffects.count + ownEffectsCount < CreatorEffects.limit else { return nil }
    let e = creatorEffects[i]
    let cutT = Self.round(t)
    guard cutT - e.from >= Self.shortest - 1e-9, e.to - cutT >= Self.shortest - 1e-9 else { return nil }
    var left = e, right = e
    right.id = UUID().uuidString
    left.to = cutT
    right.from = cutT
    (left.keyframes, right.keyframes) = Self.splitEffectKeyframes(e, at: cutT)
    creatorEffects[i] = left
    creatorEffects.insert(right, at: i + 1)
    settleLayers()
    return i + 1
  }
}
