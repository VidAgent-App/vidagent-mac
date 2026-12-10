// Where the app keeps its own files outside its projects: one folder under Application Support and one under Caches,
// each named by the app's bundle identifier. A Mac app that isn't sandboxed shares ~/Library with every other app, so
// nothing is written straight into it.
import Foundation
import VideoAgentCore

enum AppFolders {
  nonisolated static let name = Bundle.main.bundleIdentifier ?? "com.vidagent.open"

  /// Files to keep: downloaded models, the person's own fonts and looks, Edit Pilot's chats.
  nonisolated static var support: URL {
    if let override = EditorHostRuntime.config.supportDirectoryOverride { return override }
    return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent(name, isDirectory: true)
  }

  /// Files the app can make again.
  nonisolated static let caches: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    .appendingPathComponent(name, isDirectory: true)

  /// Points the core package's caches at the app's folder. Called once, before anything renders.
  nonisolated static func install() {
    try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
    try? FileManager.default.createDirectory(at: caches, withIntermediateDirectories: true)
    CacheFolder.base = caches
  }
}
