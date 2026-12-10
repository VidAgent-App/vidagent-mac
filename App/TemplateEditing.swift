// Templates in an open video: the slots of a video filled from a template, with Replace and Trim for one slot at a time,
// and a filled template put at the very start of the video. Each is one undo step, as any change in the editor is.
import Foundation
import CoreGraphics
import VideoAgentCore

extension TimelineEditorModel {

  /// A template filled and put at the very start of this video, as one undo step ("Add template"): its clips before
  /// the video's own, its texts, stickers, overlays, effects and sounds over them, and everything that was there that
  /// much later. On the Mac's desktop timeline it's one block named "Templates" (a Compound Clip: Ungroup leaves its
  /// pieces as they are, each editable). The picks are brought into this video's media first (one already in it is
  /// used as it is).
  func insertTemplate(_ id: String, picks: [TemplatePick],
                      progress: (@MainActor (Double) -> Void)? = nil) async throws {
    let library = TemplateLibrary.shared
    // the copies it brought into the video's media go again whenever it stops before the edit takes them
    pause()
    let (filled, brought) = try await library.prepareInsert(id, picks: picks, into: store, progress: progress)
    var used = false
    defer { if !used { library.discard(brought, from: store) } }
    guard !closed else { return }
    var photos = Set<String>(), lengths: [String: Double] = [:]
    for clip in VideoTemplate.clips(in: filled) {
      guard let file = store.clips.first(where: { $0.id == clip })?.file, let p = await TemplateLibrary.probe(file) else { continue }
      guard !closed else { return }
      if p.photo { photos.insert(clip) } else { lengths[clip] = p.seconds }
      filmstrip.add(clip, file: file, photo: p.photo)
    }
    guard !closed else { return }
    var added: TimelineCut.TemplateInsert?
    change("Add template") { c in
      added = c.insertTemplate(filled, photos: photos, sourceLength: lengths)
      return added != nil
    }
    guard let added else { return }
    used = true
    let c = cut
    func places<T>(_ items: [T], _ token: (T) -> UUID, in set: Set<UUID>) -> Set<Int> { Set(items.indices.filter { set.contains(token(items[$0])) }) }
    if let block = c.createCompound(name: "Templates", pieces: places(c.pieces, { $0.token.id }, in: added.pieces),
                                    clipOverlays: places(c.clipOverlays, { $0.token.id }, in: added.clipOverlays),
                                    texts: places(c.texts, { $0.token.id }, in: added.texts), tracks: places(c.tracks, { $0.token.id }, in: added.tracks),
                                    stickers: places(c.overlays, { $0.token.id }, in: added.stickers)) {
      compounds.append(block)
    }
    scrub(to: 0)
    progress?(1)
  }
}
