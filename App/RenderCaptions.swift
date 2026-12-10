// The captions in the app's renders (Exporter: the version made when a video opens or its edit changes, Save, the
// render made while an AI on this Mac works). The renderer draws captions only from the caption items in the edit's
// `motion`, which the timeline editor's Save makes from the clips' words (TimelineEditorModel's save). An edit can say
// captions are on with none of those items made: when an edit carries a caption style without derived items, it
// rendered a first version with no captions while the editor, which makes its captions from the words itself
// (CaptionDeriver), showed them. So a render of such an edit makes its captions here first, exactly as Save does: what
// the editor shows is what the render draws. Caption items the edit has are never replaced.
import Foundation
import CryptoKit
import VideoAgentCore

@MainActor
enum RenderCaptions {
  /// `edit` (edit.json as the renderer reads it) with its captions made from the project's words when it has captions
  /// on and no caption items; as it was otherwise, or when there are no words to make them from.
  static func filled(_ edit: Data, store: ProjectStore) -> Data {
    // the same answer for the same edit, words and runtime: renderLatest asks on every change and at every opening,
    // and an edit with captions on and no words (a video with no speech) would otherwise load the runtime each time
    let words = (try? store.analysisURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate?.timeIntervalSince1970 ?? 0
    let key = "\(store.dir.path)|\(words)|\(MotionFiles.build ?? "")|" + SHA256.hash(data: edit).map { String(format: "%02x", $0) }.joined()
    if let last, last.key == key { return last.out }
    let out = filled(edit) { o in
      guard let analysis = try? Data(contentsOf: store.analysisURL), let deriver = CaptionDeriver(analysis: analysis),
            let data = try? JSONSerialization.data(withJSONObject: o), let doc = try? store.editDocument(data: data),
            let made = deriver.derive(o, duration: doc.duration), !made.lines.isEmpty else { return nil }
      return made.motion
    }
    last = (key, out)
    return out
  }
  private static var last: (key: String, out: Data)?

  /// The rule, with the caption maker given (`derive`: the edit's caption items as a motion document, nil for none).
  static func filled(_ edit: Data, derive: ([String: Any]) -> [String: Any]?) -> Data {
    guard var o = (try? JSONSerialization.jsonObject(with: edit)) as? [String: Any], wantsCaptions(o) else { return edit }
    // a hand-written graphics page draws its captions itself, and the renderer draws either motion items or the page:
    // caption items here would take the page's place
    guard (o["graphics"] as? [String: Any])?["html"] as? String == nil else { return edit }
    let motion = o["motion"] as? [String: Any]
    let items = motion?["items"] as? [[String: Any]] ?? []
    guard !items.contains(where: { $0["type"] as? String == "caption" }) else { return edit }
    guard let made = derive(o), let captions = made["items"] as? [[String: Any]], !captions.isEmpty else { return edit }
    if var m = motion {
      // after the graphics, as Save puts them; the runtime contract the newer of the two needs
      m["items"] = items + captions
      if let core = made["core"] as? Int, core > (m["core"] as? Int ?? 0) { m["core"] = core }
      if let d = made["duration"] { m["duration"] = d }    // (the edit's length now, as Save sets it)
      o["motion"] = m
    } else {
      o["motion"] = made
    }
    return (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])) ?? edit
  }

  /// Whether the edit has captions on: `captions` with a style, not turned off and not "none".
  static func wantsCaptions(_ edit: [String: Any]) -> Bool {
    guard let c = edit["captions"] as? [String: Any], c["off"] as? Bool != true, let style = c["style"] as? String else { return false }
    return !style.isEmpty && style != "none"
  }
}
