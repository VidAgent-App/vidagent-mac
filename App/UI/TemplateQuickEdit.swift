// Videos just made from a template: which of them the editor may still offer to discard (TemplateQuick).
import SwiftUI
import AVFoundation
import VideoAgentCore

/// Which videos were just made from a template, and which ones the editor may still ask "Save to projects?" about on
/// leaving, with Discard taking the video away again.
///
/// Discard belongs to one editor session: the editor that Next opened (`takeStart` hands it a session), and only while
/// that session lasts. Everything else counts as kept, for good:
/// - The video saved by any path (Save, Export to file: TimelineEditorModel.save calls `saved`);
/// - That editor ending any way but Discard (✕, Save, the editor's close, another video opened into the screen): its
///   host calls `endSession` as it goes;
/// - Any other editor opening on the video (a second window, the video opened again): no session, so `kept`. And at the
///   moment of deleting, `mayDelete` checks the video itself: its edit as the fill wrote it, no version, no render on
///   disk or running. In any doubt nothing is deleted, and the screen says the video was kept in
///   Projects.
@MainActor enum TemplateQuick {
  private static var starting: Set<String> = []
  /// project → the template it was made from, its edit file's date as the fill wrote it, and the editor session that
  /// may offer Discard (nil until the editor Next opened takes it).
  private static var fresh: [String: (template: String, edit: Date?, session: UUID?)] = [:]
  private static var discarded: (project: String, template: String, edit: Date?)?
  private static let videosKey = "templateVideos"

  /// A video just made from template `template`: the editor Next opens on it gets a session that may offer Discard on
  /// its leave.
  static func startIn(_ store: ProjectStore, template: String) {
    starting.insert(store.name)
    fresh[store.name] = (template, editDate(store), nil)
    var known = Set(UserDefaults.standard.stringArray(forKey: videosKey) ?? [])
    known.insert(store.name)
    UserDefaults.standard.set(Array(known), forKey: videosKey)
  }
  /// An editor opening on `project`: the one Next asked for gets the session; any other makes the video kept.
  static func takeStart(_ project: String) -> UUID? {
    guard starting.remove(project) != nil, var f = fresh[project], f.session == nil else { kept(project); return nil }
    let session = UUID()
    f.session = session
    fresh[project] = f
    return session
  }
  /// Whether the video was just made from a template and nothing has kept it yet (its editor may not have opened).
  static func justMade(_ project: String) -> Bool { fresh[project] != nil }
  /// Whether Discard may be offered: the video is still fresh, in the session that Next opened.
  static func isFresh(_ project: String) -> Bool { fresh[project]?.session != nil }
  /// The editor that held `session` is going (any way): the video is kept, unless Discard already took it.
  static func endSession(_ project: String, _ session: UUID?) {
    guard let session, fresh[project]?.session == session else { return }
    fresh[project] = nil
  }
  /// Saved by any path: the video is the person's, and a Discard waiting to happen is called off.
  static func saved(_ project: String) {
    fresh[project] = nil
    if discarded?.project == project { discarded = nil }
  }
  /// The editor left another way than Discard: never offered again.
  static func kept(_ project: String) { fresh[project] = nil }
  /// Discard: the editor goes, then the video's page takes the video away (takeDiscard) if `mayDelete` agrees.
  static func discard(_ project: String) {
    guard isFresh(project), let f = fresh.removeValue(forKey: project) else { return }
    discarded = (project, f.template, f.edit)
  }
  /// The template whose page to show, and whether the video may be deleted, once the editor has gone.
  static func takeDiscard(_ store: ProjectStore) -> (template: String, delete: Bool)? {
    guard let d = discarded, d.project == store.name else { return nil }
    discarded = nil
    return (d.template, mayDelete(store, editWas: d.edit))
  }

  /// The video itself, at the moment of deleting: still as Use template made it.
  static func mayDelete(_ store: ProjectStore, editWas: Date?) -> Bool {
    let renders = store.dir.appendingPathComponent("renders")
    return mayDelete(editWas: editWas, editNow: editDate(store), versions: Exporter.readVersions(renders).count,
                     renderFiles: (try? FileManager.default.contentsOfDirectory(atPath: renders.path)) ?? [],
                     rendering: Exporter.shared.progress != nil || Exporter.shared.isWaitingForCutout(store.name))
  }
  /// The rule itself: every condition must hold, and any one of them alone refuses.
  nonisolated static func mayDelete(editWas: Date?, editNow: Date?, versions: Int, renderFiles: [String], rendering: Bool) -> Bool {
    guard let was = editWas, let now = editNow, abs(now.timeIntervalSince(was)) < 0.001 else { return false }   // saved since (or no edit)
    guard versions == 0 else { return false }                                                                // a version made
    guard !renderFiles.contains(where: { f in [".mp4", ".mov", ".m4v", ".gif"].contains { f.lowercased().hasSuffix($0) } }) else { return false }   // a render on disk
    guard !rendering else { return false }                                                                   // a render going
    return true
  }
  static func editDate(_ store: ProjectStore) -> Date? {
    (try? FileManager.default.attributesOfItem(atPath: store.editURL.path))?[.modificationDate] as? Date
  }
}
