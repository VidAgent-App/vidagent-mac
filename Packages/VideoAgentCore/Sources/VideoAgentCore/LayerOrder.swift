// One order for everything drawn over the main track: the overlay clips, the texts and the stickers, so a text can sit
// behind a video overlay and come out from behind it as the clip moves away.
// - Each keeps its own list (the overlays back to front, as the lane's rows read them; the texts and stickers in the
//   order they're drawn), and each may carry a `layer`: its place among all three.
// - With some, each kind is drawn in its own list's order, in the places its `layer`s give it among the others. One
//   without a `layer` between placed ones of its kind goes just after the one before it in the list (just before the one
//   after it, at the start); one after every placed one of its kind (one added since) goes where a new one of its kind
//   would: just in front of the front-most of its kind and the kinds drawn behind it (an overlay in front of the
//   overlays, a text in front of the overlays and texts, a sticker in front of everything), or, with none of those
//   placed, behind everything placed.
// - The editor keeps every one's `layer` a whole number from that order after each change (TimelineCut.settleLayers), and
//   takes them off when the order is the one with none. Arrange layers moves one thing at a time
//   (TimelineCut.reorderLayers), so what isn't showing there keeps its place.
// - An effect on every video joins this order once it's put somewhere in Arrange layers: it changes everything drawn
//   behind it, a text or a sticker too. Placed effects are each at their own `layer` (not shared out in the list's order:
//   the effects' list holds other kinds too). One with none is left out of this order and drawn where it always was, just
//   in front of the front-most overlay clip showing.
// - The filter lane's blocks and effects on the main video aren't in this order. An effect on the main video changes the
//   main picture alone, behind the overlays. A filter block grades the picture beneath it: it sits where an unplaced
//   effect on every video does (`laneSlot`), so it grades the main track and the overlay clips and not the texts and
//   stickers in front, as the Mac's filter lane sits over every video row and under the text rows. Arrange layers lists
//   them, and moves one among its own kind.
import Foundation

/// A thing drawn over the main track, by its place in its own list.
public enum LayerItem: Hashable, Sendable {
  case clipOverlay(Int), text(Int), sticker(Int), graphicClip(Int), captions, effect(Int)
}

/// The Mac's upper tracks an effect on every video sits among, bottom to top as the Mac lays them: the text rows, the
/// auto captions' rows, the sticker rows.
public enum LayerBand: Int, CaseIterable, Hashable, Sendable {
  case texts, captions, stickers
  /// The band an item is drawn on (nil: an overlay clip, graphic clip, or an effect, which keep to rows of their own).
  public init?(_ item: LayerItem) {
    switch item {
    case .text: self = .texts
    case .captions: self = .captions
    case .sticker: self = .stickers
    case .clipOverlay, .graphicClip, .effect: return nil
    }
  }
}

public enum LayerOrder {
  /// The kinds in the order they're drawn when nothing says otherwise.
  static func rank(_ i: LayerItem) -> Int {
    switch i { case .clipOverlay: 0; case .text: 1; case .sticker: 2; case .graphicClip: 3; case .captions: 4; case .effect: 5 }
  }

  /// What an effect on every video placed among them has behind it at a moment: the front-most such effect showing (its
  /// place in `order`) and the texts and stickers showing behind it. Nil when none shows, or nothing shows behind it.
  /// Only those behind every overlay clip showing (`clip`): the preview's overlay clips are views over its picture, so
  /// one in front of an overlay clip drawn into the picture would go under it; it's left to its view, as it always was.
  /// The same for a sticker showing that can't be drawn into it (`drawable`: one from the web the drawer hasn't), which
  /// stays a view.
  public static func behindPlacedEffect(_ order: [LayerItem], effect: (Int) -> Bool, clip: (Int) -> Bool, text: (Int) -> Bool,
                                        sticker: (Int) -> Bool, drawable: (Int) -> Bool = { _ in true }) -> (front: Int, texts: Set<Int>, stickers: Set<Int>)? {
    guard let front = order.lastIndex(where: { if case .effect(let e) = $0 { return effect(e) }; return false }) else { return nil }
    let under = order[..<front].firstIndex {
      switch $0 { case .clipOverlay(let j): clip(j); case .sticker(let j): sticker(j) && !drawable(j); default: false }
    } ?? front
    var texts = Set<Int>(), stickers = Set<Int>()
    for item in order[..<under] {
      switch item {
      case .text(let j) where text(j): texts.insert(j)
      case .sticker(let j) where sticker(j): stickers.insert(j)
      default: break
      }
    }
    return texts.isEmpty && stickers.isEmpty ? nil : (front, texts, stickers)
  }

  /// The rest of what such an effect has behind it, for the same preview: the texts and stickers showing between the
  /// front-most placed effect showing and the front-most overlay clip showing behind it (or a sticker that can't be
  /// drawn, which stays a view). The preview draws them on a picture of their own over that overlay clip's view, the
  /// effects among them on it too (Renderer.previewOverClips). `from`: that clip's (or sticker's) place in `order`. Nil
  /// when nothing stands between them, or no overlay clip or such sticker shows behind it (behindPlacedEffect then has
  /// them all).
  public static func overClipsBehindPlacedEffect(_ order: [LayerItem], effect: (Int) -> Bool, clip: (Int) -> Bool, text: (Int) -> Bool,
                                                 sticker: (Int) -> Bool, drawable: (Int) -> Bool = { _ in true }) -> (front: Int, from: Int, texts: Set<Int>, stickers: Set<Int>)? {
    guard let front = order.lastIndex(where: { if case .effect(let e) = $0 { return effect(e) }; return false }),
          let from = order[..<front].lastIndex(where: {
            switch $0 { case .clipOverlay(let j): clip(j); case .sticker(let j): sticker(j) && !drawable(j); default: false }
          }) else { return nil }
    var texts = Set<Int>(), stickers = Set<Int>()
    for item in order[(from + 1)..<front] {
      switch item {
      case .text(let j) where text(j): texts.insert(j)
      case .sticker(let j) where sticker(j): stickers.insert(j)
      default: break
      }
    }
    return texts.isEmpty && stickers.isEmpty ? nil : (front, from, texts, stickers)
  }

  /// Where the lanes' layers without a place of their own are laid among `order` at a moment: the filter lane's blocks,
  /// then the effects on every video with no `layer`, just in front of the front-most overlay clip showing
  /// (`clipShowing`), so everything drawn up to there is beneath them. Its place in `order`, nil for behind everything
  /// (over the main track alone).
  public static func laneSlot(_ order: [LayerItem], clipShowing: (Int) -> Bool) -> Int? {
    order.lastIndex { if case .clipOverlay(let j) = $0 { return clipShowing(j) }; return false }
  }

  /// The effects on every video placed in front of `item` in `order` (by their place in the effects' list): with the lanes'
  /// layers at `laneSlot`, what lies over that item as the saved video draws it (an overlay clip showing is always behind
  /// the slot, so every filter block and unplaced effect on every video showing is over it too).
  public static func placedEffects(over item: LayerItem, in order: [LayerItem]) -> [Int] {
    guard let at = order.firstIndex(of: item) else { return [] }
    return order[(at + 1)...].compactMap { if case .effect(let e) = $0 { return e }; return nil }
  }

  /// Every item, back to front, from each list's `layer`s (nil: none) in its own order (this file's header). `captions`:
  /// nil when the edit has no auto captions in this order, `.some(nil)` when they sit in front of everything by default,
  /// or `.some(l)` when Arrange layers placed them at `l`. `effects`: each effect's `layer`, nil for one that isn't
  /// placed (or doesn't play on every video): those placed are each at their own, the rest left out.
  public static func merged(overlays: [Int?], texts: [Int?], stickers: [Int?], captions: Int?? = nil, effects: [Int?] = [], graphics: [Int?] = []) -> [LayerItem] {
    let lists = [overlays, texts, stickers, graphics]
    let make: [(Int) -> LayerItem] = [LayerItem.clipOverlay, LayerItem.text, LayerItem.sticker, LayerItem.graphicClip]
    let capPlaced = captions.flatMap { $0 }
    let placed = lists.flatMap { $0.compactMap { $0 } } + effects.compactMap { $0 } + (capPlaced.map { [$0] } ?? [])
    guard let back = placed.min() else {
      // none placed: as they always were
      return lists.enumerated().flatMap { r, list in list.indices.map { make[r]($0) } } + (captions != nil ? [.captions] : [])
    }
    var all: [(key: Double, rank: Int, at: Int)] = []
    for (r, list) in lists.enumerated() {
      // one without a place: next to its neighbours in the list, or, after every placed one of its kind, just in front of
      // its kind and the kinds behind it (or behind everything placed)
      // (a sticker or graphic clip, in front of overlays, texts and placed effects; captions sit in front by default)
      let front = (lists[0...r].flatMap { $0.compactMap { $0 } } + (r >= 2 ? effects.compactMap { $0 } : [])).max()
      let lastPlaced = list.lastIndex { $0 != nil }
      var n = 0
      let keys = list.indices.map { i -> Double in
        if let l = list[i] { return Double(l) }
        if let lp = lastPlaced, i < lp {
          if let p = list[..<i].lastIndex(where: { $0 != nil }) { return Double(list[p]!) + 0.001 * Double(i - p) }
          let s = list[(i + 1)...].firstIndex { $0 != nil } ?? lp       // (before the first placed: just behind it)
          return Double(list[s]!) - 0.001 * Double(s - i)
        }
        n += 1
        return front.map { Double($0) + 0.5 + 0.001 * Double(n) } ?? Double(back) - 1 + 0.001 * Double(n)
      }
      // each item keeps its own layer key; ties preserve its kind's list order via `at`
      for (at, key) in keys.enumerated() { all.append((key, r, at)) }
    }
    if let cap = captions {
      if let l = cap {
        all.append((Double(l), 4, 0))
      } else {
        let front = (lists.flatMap { $0.compactMap { $0 } } + effects.compactMap { $0 }).max() ?? back
        all.append((Double(front) + 1.0, 4, 0))
      }
    }
    for (at, l) in effects.enumerated() { if let l { all.append((Double(l), 5, at)) } }
    return all.sorted { a, b in a.key != b.key ? a.key < b.key : a.rank != b.rank ? a.rank < b.rank : a.at < b.at }
      .map { $0.rank == 4 ? .captions : $0.rank == 5 ? .effect($0.at) : make[$0.rank]($0.at) }
  }
}

extension EditDocument {
  /// Everything drawn over the main track, back to front (LayerOrder).
  public func drawnOrder() -> [LayerItem] {
    LayerOrder.merged(overlays: clipOverlays.map(\.layer), texts: texts.map(\.layer), stickers: overlays.map(\.layer),
                      captions: captions?.layer != nil ? .some(captions?.layer) : nil,
                      effects: creatorEffects.map { $0.onAllVideos ? $0.layer : nil },
                      graphics: graphicClips.map(\.layer))
  }
  /// Whether anything carries a place of its own (otherwise every kind is drawn where it always was).
  public var layered: Bool {
    clipOverlays.contains { $0.layer != nil } || texts.contains { $0.layer != nil } || overlays.contains { $0.layer != nil }
      || graphicClips.contains { $0.layer != nil }
      || captions?.layer != nil || creatorEffects.contains { $0.onAllVideos && $0.layer != nil }
  }
}
