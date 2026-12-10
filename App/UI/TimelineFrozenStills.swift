// Freezes as frozen photo blocks on the overlay lane. An AI's freeze arrives as a photo overlay whose still isn't made
// yet: `frozen` names the clip and moment, the overlay's clip is the still's own name (TimelineCutFrozenStills.swift in
// the core). When the timeline editor opens the video it reads each such frame here, the clip's frame upright at its full
// size, as its own Freeze reads one (Frames.freezeStill), and keeps it in the video's media under that name: from then on
// it's a photo overlay like any other (its picture in the preview, its block's thumbnail, its photo tools). Until then
// the saved video draws it from the clip (Renderer.unmadeStill). A frame that can't be read (the clip's file missing) is
// tried again a few times, then left: the overlay shows nothing in the preview and the saved video still draws it from
// the clip wherever the clip is.
import Foundation
import VideoAgentCore

extension TimelineEditorModel {
  /// How many times a still's frame is tried before it's left.
  static let frozenStillLimit = 3

  /// Makes the next frozen still the edit names and the video lacks, then the next, one at a time.
  func makeMissingFrozenStills() {
    guard shown, !closed, frozenStillTask == nil else { return }
    let media = store.media
    guard let next = cut.stillsToMake(have: Set(media.keys)).first(where: { frozenStillFailures[$0.still, default: 0] < Self.frozenStillLimit }),
          let file = media[next.frame.clip], FileManager.default.fileExists(atPath: file.path) else { return }
    let rotate = clipRotate(next.frame.clip)
    frozenStillTask = Task { [weak self] in
      let read = await Self.stillFrame(file, at: next.frame.t, rotate: rotate)
      guard let self, !Task.isCancelled, !self.closed else { return }
      self.frozenStillTask = nil
      if let read, let still = self.store.adoptStill(read.jpeg, id: next.still) {
        self.frozenStillFailures[next.still] = nil
        self.filmstrip.add(still.id, file: still.file, photo: true)
        self.clipOverlayWholes[still.id] = read.upright
        self.invalidateOverlayMediaCache()
        await self.remakePreview()
        self.syncClipOverlayPlayers()
        return
      }
      self.frozenStillFailures[next.still, default: 0] += 1
      self.makeMissingFrozenStills()                                  // (the next one, or this one again up to the limit)
    }
  }
}
