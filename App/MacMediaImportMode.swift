// Mac General › Media Import Mode: lets Mac editors choose between copying imported footage into the project
// folder (default, portable) or leaving large source files in place via security-scoped bookmarks
// stored in `linked-media.json`. Unlinking/removing a linked clip NEVER deletes or modifies the user's original file.
import Foundation

enum MacMediaImportMode: String, CaseIterable, Identifiable {
  case copy = "copy"
  case leaveInPlace = "leaveInPlace"

  static let storageKey = "mac.mediaImportMode"

  var id: String { rawValue }

  var title: String {
    switch self {
    case .copy: "Copy into project"
    case .leaveInPlace: "Leave files in place"
    }
  }

  var subtitle: String {
    switch self {
    case .copy: "Duplicates footage into the project folder, so the project doesn't depend on files elsewhere."
    case .leaveInPlace: "Uses footage where it is, without copying it. A project archive still includes it."
    }
  }

  static var current: MacMediaImportMode {
    let raw = UserDefaults.standard.string(forKey: storageKey)
    return raw.flatMap(MacMediaImportMode.init(rawValue:)) ?? .copy
  }
}

struct LinkedMediaEntry: Codable, Equatable, Sendable {
  var id: String
  var originalName: String
  var bookmark: Data
}

enum LinkedMediaStore {
  static let fileName = "linked-media.json"

  static func fileURL(in projectDir: URL) -> URL {
    projectDir.appendingPathComponent(fileName)
  }

  static func load(from projectDir: URL) -> [LinkedMediaEntry] {
    let url = fileURL(in: projectDir)
    guard let data = try? Data(contentsOf: url),
          let entries = try? JSONDecoder().decode([LinkedMediaEntry].self, from: data) else {
      return []
    }
    return entries
  }

  static func save(_ entries: [LinkedMediaEntry], to projectDir: URL) {
    let url = fileURL(in: projectDir)
    if entries.isEmpty {
      try? FileManager.default.removeItem(at: url)
      return
    }
    guard let data = try? JSONEncoder().encode(entries) else { return }
    try? data.write(to: url, options: .atomic)
  }

  /// Creates a persistent bookmark for a regular external file (never for temporary files or files already inside the
  /// VidAgent projects folder, where a direct project copy is always preferred).
  nonisolated static func createBookmark(for url: URL, projectDir: URL) -> Data? {
    guard url.isFileURL else { return nil }
    let stdURL = url.standardizedFileURL
    let realPath = stdURL.resolvingSymlinksInPath().path
    let tmpPath = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path
    let basePath = ProjectLibrary.base.resolvingSymlinksInPath().path
    let projPath = projectDir.resolvingSymlinksInPath().path
    if realPath.hasPrefix(tmpPath + "/") || realPath.hasPrefix(basePath + "/") || realPath.hasPrefix(projPath + "/") {
      return nil
    }
    let vals = try? stdURL.resourceValues(forKeys: [.isRegularFileKey])
    guard vals?.isRegularFile == true else { return nil }
    return try? stdURL.bookmarkData(
      options: .minimalBookmark,
      includingResourceValuesForKeys: nil,
      relativeTo: nil
    )
  }

  /// Resolves a saved bookmark and begins security-scoped access (caller must balance with
  /// `stopAccessingSecurityScopedResource()` on teardown or unlink).
  nonisolated static func resolve(_ entry: LinkedMediaEntry) -> (url: URL, scoped: Bool, refreshedBookmark: Data?)? {
    var stale = false
    // (no prompt and no mounting: a drive that's away leaves the clip missing instead of stalling the project's opening)
    guard let resolved = try? URL(
      resolvingBookmarkData: entry.bookmark,
      options: [.withoutUI, .withoutMounting],
      relativeTo: nil,
      bookmarkDataIsStale: &stale
    ), resolved.isFileURL else {
      return nil
    }
    let scoped = resolved.startAccessingSecurityScopedResource()
    var isDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: resolved.path, isDirectory: &isDir), !isDir.boolValue else {
      if scoped { resolved.stopAccessingSecurityScopedResource() }
      return nil
    }
    let refreshed: Data? = stale
      ? (try? resolved.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil))
      : nil
    return (resolved, scoped, refreshed)
  }
}
