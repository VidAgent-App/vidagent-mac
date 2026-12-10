// The timeline's blocks as what a selection or a menu is about, and footage dragged onto the editor from another app.
//
// Menus: each block has the system's right-click menu, built where the block is drawn (TimelineEditor.swift and the
// lanes' files). `TimelineBlockTarget` names the block.
//
// Drops: videos, photos and sounds dragged from another app onto the timeline land where they're let go
// (TimelineDrop): a video or photo on the main track at the nearest cut, or below the main track on an overlay row; a
// sound on the audio lane from that moment. Onto the preview, at the playhead. They're brought in as Add media's are
// (copied into the video, analysed, their pictures made), and anything else is turned away with a word while it's
// still over the editor.
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - a block

/// A block on the timeline.
enum TimelineBlockTarget: Equatable {
  case clip(Int), clipOverlay(Int), text(Int), sticker(Int), sound(Int), caption(String), effect(String), filter(String), graphic(String)
}

extension TimelineEditorModel {

  /// Copy's then Delete's, the one undo step being Delete's (copying changes nothing in the edit).
  func cutSelected(delete: () -> Void) {
    guard copySelected() else { return }
    delete()
  }
}

// MARK: - drops from other apps

/// Where footage dropped on the timeline goes, and what it is.
enum TimelineDrop {
  enum Kind: Equatable { case video, photo, audio }

  /// The files the editor brings in, by their names' endings (the desktop's drops' list).
  static let videoTypes: Set<String> = ["mp4", "mov", "m4v", "mkv", "avi", "webm"]
  static let photoTypes: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "webp", "gif", "bmp", "tiff"]
  static let audioTypes: Set<String> = ["m4a", "mp3", "wav", "aac", "flac", "aiff", "aif", "ogg"]
  static var supportedTypes: Set<String> { videoTypes.union(photoTypes).union(audioTypes) }

  static func kind(of url: URL) -> Kind? {
    let ext = url.pathExtension.lowercased()
    if videoTypes.contains(ext) { return .video }
    if photoTypes.contains(ext) { return .photo }
    if audioTypes.contains(ext) { return .audio }
    return nil
  }

  /// Where the videos and photos of a drop go: the main track, an overlay row (nil: the first with room), or nowhere (`skip`).
  enum Visuals: Equatable { case main, overlay(row: Int?), skip }

  /// Where a drop at `y` on the strip lands, by its lanes from the top: on the ruler or the main track, the
  /// main track; below it, an overlay (on the overlay lane's row under the drop, a new row just past the last, or the
  /// first row with room when it's let go further down); a drop of sounds alone, the audio lane. With no clips yet a
  /// video or photo can only start the main track (an overlay needs a clip under it).
  static func visuals(atY y: CGFloat, clipsBottom: CGFloat, overlayTop: CGFloat, overlayRows: Int, rowStep: CGFloat, rowsShown: Int, hasClips: Bool) -> Visuals {
    guard hasClips, y >= clipsBottom else { return .main }
    let lane = overlayTop + rowStep * CGFloat(min(rowsShown, overlayRows + 1))   // its rows, and room for one more
    guard y < lane else { return .overlay(row: nil) }
    return .overlay(row: min(max(0, Int((y - overlayTop) / rowStep)), min(overlayRows, rowsShown - 1)))
  }

  /// What a drag over the editor holds, as far as can be told before it's let go.
  enum Holding: Equatable { case media, soundsOnly, nothingUsable }

  static func holding(_ info: DropInfo) -> Holding {
    let visual = info.hasItemsConforming(to: [.movie, .image]), sound = info.hasItemsConforming(to: [.audio])
    if visual { return .media }
    if sound { return .soundsOnly }
    // (a file's link alone, as some apps send: what it is shows once it's opened, after the drop)
    return info.hasItemsConforming(to: [.fileURL]) ? .media : .nothingUsable
  }

  /// What's said when a drop brought nothing in, or only some of it.
  static func refusal(skipped: Int, of total: Int) -> String? {
    guard skipped > 0 else { return nil }
    if skipped >= total { return total == 1 ? "That file isn't a video, photo or sound" : "Those files aren't videos, photos or sounds" }
    return skipped == 1 ? "1 file skipped: not a video, photo or sound" : "\(skipped) files skipped: not videos, photos or sounds"
  }
}
