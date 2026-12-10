// Generated transitions and effects as blocks on the lanes. Whatever generates them marks what it makes `auto` and may
// make those again later: an item the person changed is theirs and stays. So when the edit is written:
//   - A generated effect whose settings were changed (Adjust, keyframes, Object, layers…) loses its `auto`, as one
//     moved or trimmed already does (TimelineCutEffects.swift);
//   - One the person removed, or took over, is remembered in the edit's `styleRemoved` ({lane, kind, at}), so it isn't
//     put back (or another copy beside theirs). A transition they took over needs nothing: theirs is on that
//     cut, and a cut that has one is left alone.
//   - A generated title (an `auto` Graphics-lane clip holding a text block) the person
//     removed, or changed in any way (moved, trimmed, split, hidden, renamed, restyled: each clears its `auto`), is
//     remembered as {lane: "titles", kind: its block's kind, at: where it started}, so it isn't made again
//     beside theirs or where they took it off. The records sit on moments of the footage and move with it (remapTimes),
//     as the items did.
import Foundation

extension TimelineCut {
  /// What the edit is to remember of the generated items, from `before` (the cut the edit was read as) to this one:
  /// the effects and title clips whose `auto` comes off, by id, and the records to add to `styleRemoved`, on this cut's
  /// timeline.
  func styleItemsTaken(before: TimelineCut) -> (cleared: Set<String>, removed: [[String: Any]]) {
    var cleared = Set<String>(), removed: [[String: Any]] = []
    // effects: on the moment of the footage the style put it on (gone with that moment, nothing to remember)
    let map: (Double) -> Double? = before.pieces == pieces ? { $0 } : Self.timeMap(old: before.pieces, new: pieces)
    for b in before.creatorEffects where b.auto == true {
      let now = creatorEffects.first { $0.id == b.id }
      if var n = now, n.auto == true {
        n.from = b.from; n.to = b.to                 // (where it sits moves with the footage: that's no change of theirs)
        if n == b { continue }
        cleared.insert(b.id)
      }
      guard let at = map(b.from) else { continue }
      removed.append(["lane": "effects", "kind": b.kind, "at": Self.round(at)])
    }
    // transitions: one taken off its cut (its clip still there, with nothing on the cut into it)
    let s = starts
    for p in before.pieces {
      guard let t = p.transition, t.auto, let k = p.transitionOrigin,
            let j = pieces.firstIndex(where: { $0.transitionOrigin == k }), j > 0, pieces[j].transition == nil else { continue }
      removed.append(["lane": "transitions", "kind": t.kind, "at": Self.round(s[j])])
    }
    // titles: a style's title clip gone, or no longer the style's (the lane's edits clear `auto`), or changed while it
    // still says `auto`; one moved with the footage alone is no change of theirs
    for b in before.graphicClips where b.auto == true && b.blockType == "styleText" {
      if var n = graphicClips.first(where: { $0.id == b.id }), n.auto == true {
        n.from = b.from; n.to = b.to
        if n == b { continue }
        cleared.insert(b.id)                         // (changed while it said `auto`, as Arrange layers does: theirs)
      }
      guard let at = map(b.from) else { continue }
      let kind: String
      if case .string(let k)? = b.block?["kind"] { kind = k } else { kind = "titleCard" }
      removed.append(["lane": "titles", "kind": kind, "at": Self.round(at)])
    }
    return (cleared, removed)
  }
}

extension TimelineCut {
  /// A generated B-roll overlay lists the fields that were set for it in its `autoKeys`, which may be set again
  /// later. What the person changes is theirs: an overlay written as `d` (from `was`, as the edit had it) loses
  /// from its `autoKeys` each field that's now different, and its whole place (x, y, size and its crop, which "fillCrop"
  /// stands for) when any of that moved, so half of where they put it isn't put back. Nothing for an overlay
  /// the person didn't change (`changed` false): writing it again needn't come out byte for byte the same. A field taken
  /// off altogether (the style's border removed) stays off: it's written as "-<field>" in `autoKeys` ("-place" for a
  /// place moved), which the style reads as "leave it" on its next save.
  static func styleKeysKept(_ d: inout [String: Any], was: [String: Any]?, changed: Bool) {
    guard changed, let all = d["autoKeys"] as? [String], !all.isEmpty, let was else { return }
    let keptOff = all.filter { $0.hasPrefix("-") }, keys = all.filter { !$0.hasPrefix("-") }
    let field: (String) -> String = { $0 == "fillCrop" ? "crop" : $0 }
    let same: (Any?, Any?) -> Bool = { a, b in
      switch (a, b) {
      case (nil, nil): return true
      case let (x as NSObject, y as NSObject): return x.isEqual(y)
      default: return false
      }
    }
    let place: Set<String> = ["x", "y", "size", "crop", "fillCrop"]
    let moved = Set(keys.filter { !same(was[field($0)], d[field($0)]) })
    // (moved at all, by a field the style set or not, its place is theirs)
    let replaced = ["x", "y", "size", "crop"].contains { !same(was[$0], d[$0]) }
    let left = keys.filter { !moved.contains($0) && !(place.contains($0) && replaced) }
    let off = moved.filter { !place.contains($0) && d[field($0)] == nil }.sorted().map { "-" + $0 }
      + (replaced && keys.contains(where: place.contains) ? ["-place"] : [])
    let now = keptOff + off.filter { !keptOff.contains($0) } + left
    d["autoKeys"] = now.isEmpty ? nil : now
  }
}
