// Freezes as frozen photo blocks on the overlay lane. An AI's freeze can be saved on the overlay lane as a photo overlay
// of its still: `frozen` names the clip and moment the still is a frame of, and the overlay's clip is the
// still's own name (`frozen.still`, "still-<clip>-<ms>"), which no file in the project has until a device makes it.
// Until then it's that frame: the renderer reads it from the clip (Renderer.unmadeStill), and the timeline editor reads
// it and keeps it as a photo in the video when it opens it (TimelineFrozenStills.swift in the app), after which it's a
// photo like any other. Its label marks (`highlights`, a photo piece's) are drawn on it, in its still's pixels, `at` and
// `to` seconds into it. The cut carries them as a photo piece's are: with the overlay's own place in the edit, through a
// trim, a move, a split or a duplicate.
import Foundation

extension TimelineCut {
  /// Whether an overlay as the edit has it (`d`, clip `clip`) is a still of another clip's frame: its `frozen.still` is its
  /// own clip and `frozen.clip` another (EditDocument.ClipOverlay.stillOfFrame). A photo on
  /// the timeline whatever the project's files say.
  public static func isStillOfFrame(_ d: [String: Any], clip: String) -> Bool {
    guard let fz = d["frozen"] as? [String: Any], let still = fz["still"] as? String, still == clip,
          let of = fz["clip"] as? String, !of.isEmpty, of != clip else { return false }
    return true
  }

  /// The label marks overlay `j` carries, as `edit` (the edit the cut was made from) has them on it: empty for none, for
  /// one the cut made itself, or for a video (whose marks are never drawn).
  public func clipOverlayMarks(_ j: Int, edit: [String: Any]) -> [EditDocument.Highlight] {
    guard clipOverlays.indices.contains(j), clipOverlays[j].photo, let o = clipOverlays[j].origin,
          let list = edit["clipOverlays"] as? [[String: Any]], list.indices.contains(o), let marks = list[o]["highlights"] as? [Any], !marks.isEmpty,
          let data = try? JSONSerialization.data(withJSONObject: marks),
          let decoded = try? JSONDecoder().decode([Lenient<EditDocument.Highlight>].self, from: data) else { return [] }
    return decoded.compactMap(\.value)
  }

  /// The frozen stills the edit names that `have` (the project's clips) lacks, and the clip and moment each is a frame of:
  /// what the timeline editor makes when it opens the video. Each once, in the lane's order.
  public func stillsToMake(have: Set<String>) -> [(still: String, frame: EditDocument.Frozen)] {
    var seen: Set<String> = [], out: [(still: String, frame: EditDocument.Frozen)] = []
    for o in clipOverlays where o.photo && !have.contains(o.clip) {
      guard let fz = o.frozen, fz.still == o.clip, !fz.clip.isEmpty, fz.clip != o.clip, have.contains(fz.clip), seen.insert(o.clip).inserted else { continue }
      out.append((o.clip, fz))
    }
    return out
  }
}
