// The way into the timeline editor for someone new: New project goes straight to picking media and
// on into the editor. Home's New project offers "Edit it yourself" first (CreateSheet), which makes a new video and
// opens it in the editor, where an empty edit opens the media picker. And the first time a video's own screen shows,
// a small note under the scissors button says what it is, until the editor has been opened once or the note is
// closed.
import SwiftUI

enum FirstRun {
  /// Pending 1-click editor opens keyed per window scene (`sceneID -> projectName`) so overlapping card clicks
  /// across multiple Mac windows never overwrite each other or open in the wrong window.
  @MainActor private static var sceneEditors: [String: String] = [:]
  @MainActor private static var fallbackEditor: String?

  /// New project › Edit it yourself or 1-click card open: the video `name` opens in the editor in `sceneID`.
  @MainActor static func openInEditor(_ name: String, sceneID: String? = nil) {
    let resolvedScene = sceneID
      ?? FrontProbe.keyUserSceneID()
      ?? (FrontProbe.userSceneIDs().count == 1 ? FrontProbe.userSceneIDs().first : nil)
    if let resolvedScene {
      sceneEditors[resolvedScene] = name
    } else {
      fallbackEditor = name
    }
  }

  /// Whether the video `name` was requested to open in the editor in `sceneID` (consumed once by the matching window).
  @MainActor static func takeEditor(_ name: String, sceneID: String? = nil) -> Bool {
    if let sid = sceneID, sceneEditors[sid] == name {
      sceneEditors.removeValue(forKey: sid)
      return true
    }
    if fallbackEditor == name, FrontProbe.userSceneIDs().count <= 1 {
      fallbackEditor = nil
      return true
    }
    return false
  }

  /// The scissors note: shown until the editor has been opened once (any way) or the note closed.
  static let hintKey: String = {
    #if DEBUG
    if let id = ProjectLibrary.uiTestLibraryID { return "firstRun.editorHintSeen.\(id.uuidString)" }   // a test's own library: its own note
    #endif
    return "firstRun.editorHintSeen"
  }()
}
