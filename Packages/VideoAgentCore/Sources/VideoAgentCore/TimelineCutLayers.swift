// Arrange layers across kinds: the texts, stickers, overlay clips, effects and filter blocks showing at the playhead,
// front-most first, with Front and Back and a chip dragged to another place. The order of what's drawn over the main
// track is LayerOrder's (the overlay clips, texts and stickers, each a `layer`). A move here moves that one thing only,
// so what isn't showing keeps its place; it writes every one's `layer` from the new order and keeps each kind's list in
// it (so the overlay lane's rows, which read the overlays' list, and Text's order agree), and takes the `layer`s off
// again when the order is back to the one with none. After any other change to the lists, the editor settles them the
// same way (settleLayers). An effect on every video moves among them too: moved, every effect on every video gets a
// `layer` and is drawn there, changing what's behind it; until then each stays just in front of the front-most overlay
// clip showing. Effects on the main video move among their own group only, behind the overlays; filter blocks among
// theirs, just behind those unplaced effects on every video, in front of the overlay clips they grade.
import Foundation

/// A chip in Arrange layers: a thing drawn over the main track, or an effect or filter block by its id.
public enum LayerRef: Hashable, Sendable {
  case drawn(LayerItem)
  case effect(String)
  case filter(String)
}

/// How each list's places moved when the order changed (old place → new), for what's selected to follow.
public struct LayerMoves: Equatable, Sendable {
  public var overlays: [Int: Int] = [:], texts: [Int: Int] = [:], stickers: [Int: Int] = [:], graphics: [Int: Int] = [:]
}

extension TimelineCut {
  /// Everything drawn over the main track, back to front (LayerOrder).
  public var drawnOrder: [LayerItem] {
    LayerOrder.merged(overlays: clipOverlays.map(\.layer), texts: texts.map(\.layer), stickers: overlays.map(\.layer),
                      captions: captionEdits.on ? .some(captionEdits.layer) : nil,
                      effects: creatorEffects.map { $0.onAllVideos ? $0.layer : nil },
                      graphics: graphicClips.map(\.layer))
  }
  /// Whether an effect on every video has a place among the texts and stickers (Arrange layers).
  public var hasPlacedEffect: Bool { creatorEffects.contains { $0.onAllVideos && $0.layer != nil } }
  /// The texts and stickers the editor's preview draws into its picture at `t` (and hides the views of), behind an effect on
  /// every video placed in front of them (LayerOrder.behindPlacedEffect, Renderer.previewPlacedEffects); `ids`: the effects
  /// still on while the preview's drawer gets ready; `drawable`: whether the drawer has a sticker's picture (one from the
  /// web it hasn't is left to its view). Nil (the views as always) for an edit with no effect placed.
  public func drawnBehindPlacedEffect(at t: Double, among ids: Set<String>? = nil,
                                      hiddenTexts: Set<Int> = [], hiddenStickers: Set<Int> = [],
                                      drawable: (OverlayItem) -> Bool = { _ in true }) -> (texts: Set<Int>, stickers: Set<Int>)? {
    guard hasPlacedEffect else { return nil }
    return LayerOrder.behindPlacedEffect(drawnOrder, effect: { e in
      creatorEffects.indices.contains(e) && t >= creatorEffects[e].from && t < creatorEffects[e].to && ids?.contains(creatorEffects[e].id) != false
    }, clip: { j in showing(.clipOverlay(j), at: t) },
       text: { j in !hiddenTexts.contains(j) && texts.indices.contains(j) && texts[j].from <= t && t < texts[j].to },
       sticker: { j in !hiddenStickers.contains(j) && overlays.indices.contains(j) && overlays[j].from <= t && t < overlays[j].to },
       drawable: { j in drawable(overlays[j]) }).map { ($0.texts, $0.stickers) }
  }
  /// The texts and stickers in front of an overlay clip and behind an effect on every video placed over them at `t`
  /// (LayerOrder.overClipsBehindPlacedEffect), which the preview draws on a picture of their own at that effect's place
  /// (Renderer.previewOverClips) and hides the views of; `effect`: that effect, by its place in the effects' list. Nil
  /// for none. The same arguments as drawnBehindPlacedEffect.
  public func drawnOverClipsBehindPlacedEffect(at t: Double, among ids: Set<String>? = nil,
                                               hiddenTexts: Set<Int> = [], hiddenStickers: Set<Int> = [],
                                               drawable: (OverlayItem) -> Bool = { _ in true }) -> (effect: Int, texts: Set<Int>, stickers: Set<Int>)? {
    guard hasPlacedEffect else { return nil }
    let order = drawnOrder
    guard let r = LayerOrder.overClipsBehindPlacedEffect(order, effect: { e in
      creatorEffects.indices.contains(e) && t >= creatorEffects[e].from && t < creatorEffects[e].to && ids?.contains(creatorEffects[e].id) != false
    }, clip: { j in showing(.clipOverlay(j), at: t) },
       text: { j in !hiddenTexts.contains(j) && texts.indices.contains(j) && texts[j].from <= t && t < texts[j].to },
       sticker: { j in !hiddenStickers.contains(j) && overlays.indices.contains(j) && overlays[j].from <= t && t < overlays[j].to },
       drawable: { j in drawable(overlays[j]) }), case .effect(let e) = order[r.front] else { return nil }
    return (e, r.texts, r.stickers)
  }
  /// The same with every effect on every video in it, as it's drawn at timeline second `t`: those without a `layer`
  /// just in front of the front-most overlay clip showing then (behind everything, with none), in their list's order.
  func fullOrder(at t: Double) -> [LayerItem] {
    var order = drawnOrder
    let loose = creatorEffects.indices.filter { creatorEffects[$0].onAllVideos && creatorEffects[$0].layer == nil }.map(LayerItem.effect)
    let last = LayerOrder.laneSlot(order) { showing(.clipOverlay($0), at: t) }
    order.insert(contentsOf: loose, at: last.map { $0 + 1 } ?? 0)
    return order
  }

  /// The effects on every video placed in front of overlay clip j, by id (LayerOrder.placedEffects): with the filter
  /// blocks and the unplaced effects on every video, what's laid over it as the saved video draws it.
  public func effectsPlacedOver(clipOverlay j: Int) -> Set<String> {
    Set(LayerOrder.placedEffects(over: .clipOverlay(j), in: drawnOrder).compactMap { creatorEffects.indices.contains($0) ? creatorEffects[$0].id : nil })
  }

  /// Whether `item` shows at timeline second `t`.
  public func showing(_ item: LayerItem, at t: Double) -> Bool {
    switch item {
    case .clipOverlay(let j): return clipOverlays.indices.contains(j) && clipOverlays[j].from <= t + 1e-9 && t < clipOverlays[j].to - 1e-9
    case .text(let i): return texts.indices.contains(i) && texts[i].from <= t + 1e-9 && t < texts[i].to - 1e-9
    case .sticker(let k): return overlays.indices.contains(k) && overlays[k].from <= t + 1e-9 && t < overlays[k].to - 1e-9
    case .graphicClip(let g): return graphicClips.indices.contains(g) && graphicClips[g].disabled != true && graphicClips[g].from <= t + 1e-9 && t < graphicClips[g].to - 1e-9
    case .captions: return captionEdits.on
    case .effect(let e): return creatorEffects.indices.contains(e) && effectShowing(creatorEffects[e], at: t)
    }
  }
  private func effectShowing(_ e: EditDocument.CreatorEffect, at t: Double) -> Bool { e.from <= t + 1e-9 && t < e.to - 1e-9 }

  /// Arrange layers' chips at timeline second `t`, front-most first: what's drawn over the main track where it's drawn,
  /// the filter blocks and then an effect on every video just in front of the front-most overlay clip showing (in front
  /// of none, behind the rest: LayerOrder.laneSlot), then the effects on the main video behind them all, each kind in its
  /// own order.
  public func layersShowing(at t: Double) -> [LayerRef] {
    let drawn = drawnOrder.filter { showing($0, at: t) }
    let lastOverlay = LayerOrder.laneSlot(drawn) { _ in true }
    let all = filterBlocks.filter { $0.from <= t + 1e-9 && t < $0.to - 1e-9 }.map { LayerRef.filter($0.id) }
      + creatorEffects.filter { $0.object == "all" && $0.layer == nil && effectShowing($0, at: t) }.map { LayerRef.effect($0.id) }
    let back: [LayerRef] = creatorEffects.filter { $0.object != "all" && effectShowing($0, at: t) }.map { .effect($0.id) }
    var front: [LayerRef] = []
    if lastOverlay == nil { front += all }
    for (n, item) in drawn.enumerated() {
      if case .effect(let e) = item { front.append(.effect(creatorEffects[e].id)) } else { front.append(.drawn(item)) }
      if n == lastOverlay { front += all }
    }
    return Array((back + front).reversed())
  }

  /// Which chips move among each other: what's drawn over the main track, the effects on every video, the effects on the
  /// main video, the filter blocks (an effect or a block colours what's under it, so it keeps to its own).
  private func layerGroup(_ r: LayerRef) -> Int? {
    switch r {
    case .drawn: return 0
    case .effect(let id): return creatorEffects.first { $0.id == id }.map { $0.object == "all" ? 0 : 2 }
    case .filter(let id): return filterBlocks.contains { $0.id == id } ? 3 : nil
    }
  }

  /// A chip dragged (or stepped) in Arrange layers: `moved` where it is in `frontFirst`, the chips in their new order,
  /// front-most first (all those showing at `t`, or one kind's). Only it moves: just in front of the next of its group
  /// behind it there, or, at the back of its group, just behind the one in front of it; everything else keeps its place,
  /// what isn't showing too. How each list's places moved.
  @discardableResult
  public mutating func reorderLayers(_ moved: LayerRef, frontFirst: [LayerRef], at t: Double) -> LayerMoves {
    guard let i = frontFirst.firstIndex(of: moved), let g = layerGroup(moved) else { return LayerMoves() }
    func same(_ r: LayerRef) -> Bool { r != moved && layerGroup(r) == g }
    let target: LayerRef, inFront: Bool
    if let behind = frontFirst[(i + 1)...].first(where: same) { (target, inFront) = (behind, true) }
    else if let ahead = frontFirst[..<i].last(where: same) { (target, inFront) = (ahead, false) }
    else { return LayerMoves() }
    // (each list back to front: in front of one is just after it)
    func placed<T>(_ list: [T], _ id: (T) -> String, _ a: String, _ b: String) -> [T]? {
      var next = list
      guard let from = next.firstIndex(where: { id($0) == a }) else { return nil }
      let item = next.remove(at: from)
      guard let to = next.firstIndex(where: { id($0) == b }) else { return nil }
      next.insert(item, at: inFront ? to + 1 : to)
      return next.map(id) == list.map(id) ? nil : next
    }
    // an effect on every video among the rest: the whole order, every such effect in it, the one moved where it goes
    func item(_ r: LayerRef) -> LayerItem? {
      switch r {
      case .drawn(let i): return i
      case .effect(let id): return creatorEffects.firstIndex { $0.id == id && $0.onAllVideos }.map(LayerItem.effect)
      case .filter: return nil
      }
    }
    // (two effects neither of which has a place yet: only their list's order, as before, so the edit isn't given places)
    func loose(_ i: LayerItem) -> Bool { if case .effect(let e) = i { return creatorEffects[e].layer == nil }; return false }
    func effect(_ i: LayerItem) -> Bool { if case .effect = i { return true }; return false }
    if g == 0, let m = item(moved), let n = item(target), effect(m) || effect(n), !(loose(m) && loose(n)) {
      var order = fullOrder(at: t)
      let was = order
      order.removeAll { $0 == m }
      guard let at = order.firstIndex(of: n), was.contains(m) else { return LayerMoves() }
      order.insert(m, at: inFront ? at + 1 : at)
      return order == was ? LayerMoves() : setDrawnOrder(order)
    }
    switch (moved, target) {
    case (.drawn(let m), .drawn(let n)):
      var order = drawnOrder
      let was = order
      order.removeAll { $0 == m }
      guard let at = order.firstIndex(of: n), was.contains(m) else { return LayerMoves() }
      order.insert(m, at: inFront ? at + 1 : at)
      return order == was ? LayerMoves() : setDrawnOrder(order)
    case (.effect(let a), .effect(let b)):
      if let next = placed(creatorEffects, \.id, a, b) { creatorEffects = next }
    case (.filter(let a), .filter(let b)):
      if let next = placed(filterBlocks, \.id, a, b) { filterBlocks = next }
    default: break
    }
    return LayerMoves()
  }

  /// Front or Back on a chip: `ref` in front of everything of its group showing at `t`, or behind it all. How each list's
  /// places moved.
  @discardableResult
  public mutating func arrangeLayer(_ ref: LayerRef, front: Bool, at t: Double) -> LayerMoves {
    var list = layersShowing(at: t)
    guard let at = list.firstIndex(of: ref) else { return LayerMoves() }
    list.remove(at: at)
    if front { list.insert(ref, at: 0) } else { list.append(ref) }
    return reorderLayers(ref, frontFirst: list, at: t)
  }

  /// The things drawn over the main track in this order (back to front, every one of them, once): each list put in it,
  /// and every one's `layer` its place, or none at all when that's the order with none (and no effect is in it). An effect
  /// on every video in it gets its place too; one not in it, none. How each list's places moved.
  mutating func setDrawnOrder(_ order: [LayerItem]) -> LayerMoves {
    var order = order
    if captionEdits.on {
      let capCount = order.filter { $0 == .captions }.count
      if capCount == 0 { order.append(.captions) } else if capCount > 1 { return LayerMoves() }
    } else {
      order.removeAll { $0 == .captions }
    }
    let effects = order.compactMap { i -> Int? in if case .effect(let e) = i { return e }; return nil }
    guard effects.allSatisfy({ creatorEffects.indices.contains($0) && creatorEffects[$0].onAllVideos }) else { return LayerMoves() }
    let o = order.compactMap { i -> Int? in if case .clipOverlay(let j) = i { return j }; return nil }
    let t = order.compactMap { i -> Int? in if case .text(let j) = i { return j }; return nil }
    let s = order.compactMap { i -> Int? in if case .sticker(let j) = i { return j }; return nil }
    let g = order.compactMap { i -> Int? in if case .graphicClip(let j) = i { return j }; return nil }
    guard o.sorted() == Array(clipOverlays.indices), t.sorted() == Array(texts.indices),
          s.sorted() == Array(overlays.indices), g.sorted() == Array(graphicClips.indices) else { return LayerMoves() }
    var moves = LayerMoves()
    moves.overlays = Dictionary(uniqueKeysWithValues: o.enumerated().map { ($1, $0) })
    moves.texts = Dictionary(uniqueKeysWithValues: t.enumerated().map { ($1, $0) })
    moves.stickers = Dictionary(uniqueKeysWithValues: s.enumerated().map { ($1, $0) })
    moves.graphics = Dictionary(uniqueKeysWithValues: g.enumerated().map { ($1, $0) })
    clipOverlays = o.map { clipOverlays[$0] }
    if o != Array(o.indices) { rowsFromOrder() }
    texts = t.map { texts[$0] }
    overlays = s.map { overlays[$0] }
    graphicClips = g.map { graphicClips[$0] }
    let placed = order.map { i -> LayerItem in
      switch i {
      case .clipOverlay(let j): return .clipOverlay(moves.overlays[j]!)
      case .text(let j): return .text(moves.texts[j]!)
      case .sticker(let j): return .sticker(moves.stickers[j]!)
      case .graphicClip(let j): return .graphicClip(moves.graphics[j]!)
      case .captions: return .captions
      case .effect(let e): return .effect(e)
      }
    }
    let plain = LayerOrder.merged(overlays: clipOverlays.map { _ in nil }, texts: texts.map { _ in nil },
                                  stickers: overlays.map { _ in nil }, captions: captionEdits.on ? .some(nil) : nil,
                                  graphics: graphicClips.map { _ in nil })
    let none = effects.isEmpty && placed == plain
    let captionsAtDefaultFront = placed.last == .captions
    for i in creatorEffects.indices where !effects.contains(i) { creatorEffects[i].layer = nil }
    if !captionEdits.on { captionEdits.layer = nil }
    for (rank, item) in placed.enumerated() {
      let layer: Int? = none ? nil : rank
      switch item {
      case .clipOverlay(let j): clipOverlays[j].layer = layer
      case .text(let j): texts[j].layer = layer
      case .sticker(let j): overlays[j].layer = layer
      case .graphicClip(let j): graphicClips[j].layer = layer
      case .captions: captionEdits.layer = (none || captionsAtDefaultFront) ? nil : rank
      case .effect(let e): creatorEffects[e].layer = layer
      }
    }
    return moves
  }

  /// After any change to the lists (a thing added, taken off, split, duplicated, a list put in another order): every
  /// one's `layer` a whole number, its place in the order they're drawn in (LayerOrder: each kind in its own list's order,
  /// in the places its `layer`s give it; one without, where a new one of its kind goes), or none at all when that's the
  /// order with none. An edit with no `layer` is left as it is.
  public mutating func settleLayers() {
    guard clipOverlays.contains(where: { $0.layer != nil }) || texts.contains(where: { $0.layer != nil }) || overlays.contains(where: { $0.layer != nil })
      || graphicClips.contains(where: { $0.layer != nil })
      || captionEdits.layer != nil || creatorEffects.contains(where: { $0.layer != nil }) else { return }
    _ = setDrawnOrder(drawnOrder)
  }
}
