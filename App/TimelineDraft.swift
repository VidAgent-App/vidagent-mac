// What the timeline editor keeps of an edit not saved yet: the edit as it stands, on this device only, so the video opens
// as it was left. Kept as it's made (a moment after each change, and as the app leaves the screen: TimelineEditorModel's
// draft saving), so a force-quit or a crash loses at most the last second; ✕ keeps
// it too. Save still makes the new version and renders. A draft made on an older version of the edit isn't dropped when a
// newer one arrives (from an AI tool): it opens on the draft with "AI updated this video · Reload" over it, and Save
// warns before replacing the newer one.
import Foundation
import CryptoKit
import VideoAgentCore

enum TimelineDraft {
  private static func url(_ dir: URL) -> URL { dir.appendingPathComponent("timeline-draft.json") }

  /// A short fingerprint of an edit's bytes.
  static func fingerprint(_ data: Data) -> String {
    SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
  }

  /// The edit kept (its JSON), the fingerprint of the saved edit it was made on, and whether its words were read again in
  /// another language (something to save even if the edit looks the same).
  /// `keys`: Reverse's bookkeeping for what rides along (TimelineCut.footageKeys), which the edit doesn't save.
  /// `type`: how many times bigger type is in the draft than in the saved edit (TimelineCut.shapeType, when its shape
  /// was changed), which the cover's layers follow on Save; nil in a draft kept before this was written (its shape can
  /// only have been changed by Auto reframe then: the same size against the shorter side).
  static func load(_ dir: URL) -> (edit: Data, base: String?, reRead: Bool, keys: [[Double]]?, type: Double?)? {
    queue.sync {}                                      // (a draft still being written lands first)
    guard let d = try? Data(contentsOf: url(dir)), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
          let edit = o["edit"], let bytes = try? JSONSerialization.data(withJSONObject: edit) else { return nil }
    let type = (o["type"] as? NSNumber)?.doubleValue
    return (bytes, o["base"] as? String, o["reRead"] as? Bool == true, o["keys"] as? [[Double]], type.flatMap { $0.isFinite && $0 > 0 ? $0 : nil })
  }

  static func keep(_ edit: [String: Any], base: String?, reRead: Bool = false, keys: [[Double]]? = nil, type: Double = 1, dir: URL) {
    var o: [String: Any] = ["edit": edit, "type": type]
    if let base { o["base"] = base }
    if reRead { o["reRead"] = true }
    // (only when Reverse turned a piece round this session: otherwise every key is the plain one)
    if let keys, keys.contains(where: { $0 != [1, 0] }) { o["keys"] = keys }
    guard let d = try? JSONSerialization.data(withJSONObject: o) else { return }
    try? d.write(to: url(dir), options: .atomic)      // (written beside it, then moved into place: never half a draft)
  }

  static func clear(_ dir: URL) { try? FileManager.default.removeItem(at: url(dir)) }

  /// Every draft written or cleared while editing goes through here, one at a time and in the order asked, off the main
  /// thread: a later change (or ✕, or Save's clear) always lands after an earlier one.
  private static let queue = DispatchQueue(label: "com.vidagent.timeline-draft", qos: .utility)

  /// What a draft is made from, taken on the main thread as the edit stands (cheap: copies of values).
  struct Snapshot: @unchecked Sendable {             // (`original` is the saved edit's JSON, only read)
    let cut: TimelineCut
    let opened: TimelineCut
    let original: [String: Any]
    let base: String?
    let reRead: Bool
    let type: Double
    let dir: URL
    /// ✕'s own say on whether anything changed (it counts a text still being typed); nil: the cut against what opened.
    var changed: Bool? = nil
  }

  /// Keeps the draft for `s`, or clears it when the edit is as it opened (as ✕ does), on the draft queue; `done` after.
  static func write(_ s: Snapshot, done: (@Sendable () -> Void)? = nil) {
    queue.async {
      if s.changed ?? (s.cut.unnamed != s.opened.unnamed || s.reRead) {
        keep(s.cut.apply(to: s.original), base: s.base, reRead: s.reRead, keys: s.cut.footageKeys, type: s.type, dir: s.dir)
      } else {
        clear(s.dir)
      }
      done?()
    }
  }

  /// Clears the draft on the draft queue, after anything asked before it.
  static func clearLater(_ dir: URL, done: (@Sendable () -> Void)? = nil) {
    queue.async { clear(dir); done?() }
  }

  /// Waits for every draft asked for so far to be on disk (or cleared).
  static func flushed() async {
    await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in queue.async { c.resume() } }
  }
}
