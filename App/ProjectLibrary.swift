// Every project on this Mac, newest first, and which one is open. The library is a plain folder, ~/Movies/VidAgent:
// one folder per project, `Templates` for the person's own templates, and `.trash` for projects deleted in the last 30
// days. Opening a project re-points the analysis runner and the in-app render at it.
import Foundation
import Darwin
import Observation
import UIKit
import os
import VideoAgentCore

@MainActor @Observable
final class ProjectLibrary {
  struct Summary: Identifiable {
    var id: String { name }
    let name: String, title: String, updated: Date, clips: Int, thumb: URL?
    var latestRender: URL? = nil         // the newest version's video (the home screen shows its frame without a cover)
    var cover: URL? = nil                // the video's cover as drawn (VideoCover): its picture wherever the video shows
    var versions = 0
    var noMedia = false                  // started without footage on purpose
    /// Something in it: a blank "New video" isn't listed.
    var started: Bool { clips > 0 || title != "Untitled video" || versions > 0 || noMedia }
  }

  private(set) var current: ProjectStore
  var atHome = true                      // the home screen (every video) instead of the open video
  /// Counts the times `current` was swapped for a fresh copy of itself: the open video's screens are made again with it.
  private(set) var opened = 0
  struct WindowExploreRequest: Equatable {
    let id = UUID()
    let sceneID: String?
  }
  struct WindowMenuRequest: Equatable {
    let id = UUID()
    let action: MacRequest
    let sceneID: String?
    var project: String? = nil
    var fromSheet: Bool = false
  }
  struct WindowOpenProjectRequest: Equatable {
    let id = UUID()
    let project: String
    let sceneID: String?
    var fromSheet: Bool = false
  }
  var windowRequest: WindowMenuRequest?  // the Mac's menu bar asking one explicit window for something (MacLayout)
  var pendingOpenProject: WindowOpenProjectRequest? // scene-targeted project open (e.g. ⌘N New Video) so other windows keep their open editors
  var pendingOpenTimelineProject: String?
  var pendingExplore: WindowExploreRequest?
  private(set) var summaries: [Summary] = []
  /// The live copy of each project a window has shown, by name.
  @ObservationIgnored private var held: [String: ProjectStore] = [:]
  @ObservationIgnored let startup = AppStartup()
  /// The app's library, for what changes the project list from outside its views (an AI's tools).
  static weak var live: ProjectLibrary?
  #if DEBUG
  /// UI automation gets its own library inside the app container, never a supplied filesystem path.
  /// An invalid or missing UUID still isolates the launch instead of falling back to the person's projects.
  nonisolated static let uiTestLibraryID: UUID? = {
    let args = ProcessInfo.processInfo.arguments
    guard let i = args.firstIndex(of: "-uiTestLibrary") else { return nil }
    return i + 1 < args.count ? (UUID(uuidString: args[i + 1]) ?? UUID()) : UUID()
  }()
  #endif
  private static var currentProjectKey: String {
    #if DEBUG
    if let id = uiTestLibraryID { return "uiTestCurrentProject.\(id.uuidString)" }
    #endif
    return "currentProject"
  }

  // MARK: where projects live

  /// The library's folder: ~/Movies/VidAgent Open, a normal folder you can open in Finder (and AI tools on the Mac can read
  /// without special access). A build without access to ~/Movies keeps the projects in the app's own storage.
  nonisolated static let base: URL = {
    let fm = FileManager.default
    #if DEBUG
    let args = ProcessInfo.processInfo.arguments
    if let id = uiTestLibraryID {
      let url = fm.temporaryDirectory.appendingPathComponent("VidAgentUITests", isDirectory: true)
        .appendingPathComponent(id.uuidString, isDirectory: true)
      try? fm.createDirectory(at: url, withIntermediateDirectories: true)
      return url
    }
    // A check passes -projectsRoot so it can use an empty library instead of the person's own.
    if let i = args.firstIndex(of: "-projectsRoot"), i + 1 < args.count {
      let url = URL(fileURLWithPath: args[i + 1], isDirectory: true)
      try? fm.createDirectory(at: url, withIntermediateDirectories: true)
      return url
    }
    #endif
    let appSupport = AppFolders.support.appendingPathComponent("Projects")
    guard let home = getpwuid(getuid())?.pointee.pw_dir else { return appSupport }
    let folderName = EditorHostRuntime.config.projectsFolderName
    let movies = URL(fileURLWithPath: String(cString: home)).appendingPathComponent("Movies/\(folderName)", isDirectory: true)
    guard (try? fm.createDirectory(at: movies, withIntermediateDirectories: true)) != nil, fm.isWritableFile(atPath: movies.path) else { return appSupport }
    return movies
  }()

  /// The folder the projects are in (made if it isn't there).
  nonisolated static var root: URL {
    try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    return base
  }

  /// Serializes moves in and out of the library's folder (a new project published, one moved to Trash or back, a
  /// template staged), on the main actor and off it.
  nonisolated static let trashLock = OSAllocatedUnfairLock()
  nonisolated static let trashFolderName = ".trash"
  nonisolated static var trashRoot: URL { base.appendingPathComponent(trashFolderName, isDirectory: true) }
  nonisolated static let trashRetentionDays = 30

  /// A directory's identity on disk (`device:inode`), so a confirmation shown for one folder is never carried out on
  /// another that took its place at the same path.
  nonisolated static func folderIdentity(at dir: URL) -> String? {
    var st = stat()
    guard lstat(dir.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { return nil }
    return "\(st.st_dev):\(st.st_ino)"
  }

  /// Names a project can't have: the library's own folders (`Templates`, `.trash`) and anything hidden, whatever its
  /// case (the disk doesn't tell them apart).
  nonisolated static func isReservedLibraryName(_ name: String) -> Bool {
    let lower = name.lowercased()
    return lower.isEmpty || name == "." || name == ".." || name.hasPrefix(".")
      || lower == TemplateLibrary.folderName.lowercased()
  }

  /// Resolves a project's name strictly to a direct, non-symlink child directory of `rootDir`, rejecting path traversal
  /// (`..`, `/`, `\`, `:`), hidden folders and the library's own folders.
  nonisolated static func immediateProjectDirectory(named name: String, in rootDir: URL = root) -> URL? {
    guard !isReservedLibraryName(name),
          !name.contains("/"),
          !name.contains("\\"),
          !name.contains(":"),
          !name.contains("\0") else {
      return nil
    }
    let stdRoot = rootDir.standardizedFileURL
    let stdBase = base.standardizedFileURL
    let verifiedRoot: URL
    if stdRoot == stdBase {
      var baseSt = stat()
      guard lstat(stdBase.path, &baseSt) == 0, (baseSt.st_mode & S_IFMT) == S_IFDIR else { return nil }
      verifiedRoot = stdBase
    } else if stdRoot.path.hasPrefix(stdBase.path + "/") {
      guard let safeSub = verifiedLibrarySubdirectory(stdRoot) else { return nil }
      verifiedRoot = safeSub
    } else {
      var rootSt = stat()
      guard lstat(stdRoot.path, &rootSt) == 0, (rootSt.st_mode & S_IFMT) == S_IFDIR else { return nil }
      verifiedRoot = stdRoot
    }
    let candidate = verifiedRoot.appendingPathComponent(name, isDirectory: true).standardizedFileURL
    guard candidate.deletingLastPathComponent() == verifiedRoot else { return nil }
    var st = stat()
    if lstat(candidate.path, &st) == 0 {
      guard (st.st_mode & S_IFMT) == S_IFDIR else { return nil }
      let realRoot = verifiedRoot.resolvingSymlinksInPath().standardizedFileURL
      let realCandidate = candidate.resolvingSymlinksInPath().standardizedFileURL
      guard realCandidate.deletingLastPathComponent() == realRoot else { return nil }
    }
    return candidate
  }

  /// Resolves a relative thumbnail path from `analysis.json` strictly to a regular, non-symlink file inside the owning
  /// project's verified `thumbs/` directory (`projectDir/thumbs/...`), blocking `..` traversal and symlinks.
  nonisolated static func verifiedProjectThumbURL(_ relPath: String, in projectDir: URL) -> URL? {
    guard !relPath.isEmpty,
          !relPath.hasPrefix("/"),
          !relPath.contains("\\"),
          !relPath.contains("\0") else {
      return nil
    }
    let parts = relPath.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
    guard parts.count >= 2,
          parts[0] == "thumbs",
          parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
      return nil
    }
    let stdDir = projectDir.standardizedFileURL
    var dirSt = stat()
    guard lstat(stdDir.path, &dirSt) == 0, (dirSt.st_mode & S_IFMT) == S_IFDIR else { return nil }
    let realProject = stdDir.resolvingSymlinksInPath().standardizedFileURL
    let thumbsDir = stdDir.appendingPathComponent("thumbs", isDirectory: true).standardizedFileURL
    var thumbsSt = stat()
    guard lstat(thumbsDir.path, &thumbsSt) == 0, (thumbsSt.st_mode & S_IFMT) == S_IFDIR else { return nil }
    let realThumbs = thumbsDir.resolvingSymlinksInPath().standardizedFileURL
    guard realThumbs.deletingLastPathComponent() == realProject else { return nil }
    var cursor = thumbsDir
    for (idx, part) in parts.dropFirst().enumerated() {
      let isLast = idx == parts.count - 2
      cursor = cursor.appendingPathComponent(part, isDirectory: !isLast).standardizedFileURL
      var st = stat()
      guard lstat(cursor.path, &st) == 0 else { return nil }
      let mode = st.st_mode & S_IFMT
      if isLast {
        guard mode == S_IFREG else { return nil }
      } else {
        guard mode == S_IFDIR else { return nil }
      }
    }
    let realCandidate = cursor.resolvingSymlinksInPath().standardizedFileURL
    guard realCandidate.path.hasPrefix(realThumbs.path + "/") else { return nil }
    return realCandidate
  }

  /// Resolves a relative proxy path from `analysis.json` strictly to a regular, non-symlink file inside `projectDir/proxies/`.
  nonisolated static func verifiedProjectProxyURL(_ relPath: String, in projectDir: URL) -> URL? {
    guard !relPath.isEmpty,
          !relPath.hasPrefix("/"),
          !relPath.contains("\\"),
          !relPath.contains("\0") else {
      return nil
    }
    let parts = relPath.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
    guard parts.count >= 2,
          parts[0] == "proxies",
          parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
      return nil
    }
    let stdDir = projectDir.standardizedFileURL
    var dirSt = stat()
    guard lstat(stdDir.path, &dirSt) == 0, (dirSt.st_mode & S_IFMT) == S_IFDIR else { return nil }
    let realProject = stdDir.resolvingSymlinksInPath().standardizedFileURL
    let proxiesDir = stdDir.appendingPathComponent("proxies", isDirectory: true).standardizedFileURL
    var proxiesSt = stat()
    guard lstat(proxiesDir.path, &proxiesSt) == 0, (proxiesSt.st_mode & S_IFMT) == S_IFDIR else { return nil }
    let realProxies = proxiesDir.resolvingSymlinksInPath().standardizedFileURL
    guard realProxies.deletingLastPathComponent() == realProject else { return nil }
    var cursor = proxiesDir
    for (idx, part) in parts.dropFirst().enumerated() {
      let isLast = idx == parts.count - 2
      cursor = cursor.appendingPathComponent(part, isDirectory: !isLast).standardizedFileURL
      var st = stat()
      guard lstat(cursor.path, &st) == 0 else { return nil }
      let mode = st.st_mode & S_IFMT
      if isLast {
        guard mode == S_IFREG else { return nil }
      } else {
        guard mode == S_IFDIR else { return nil }
      }
    }
    let realCandidate = cursor.resolvingSymlinksInPath().standardizedFileURL
    guard realCandidate.path.hasPrefix(realProxies.path + "/") else { return nil }
    return realCandidate
  }

  /// Verifies EVERY directory component between `ProjectLibrary.base` and `dir`, creating missing components
  /// non-recursively without following symlinks, and returns `dir.standardizedFileURL` only when every component
  /// resolves strictly inside `base` as a real directory (`S_IFDIR`).
  nonisolated static func verifiedOrCreateLibrarySubdirectory(_ dir: URL) -> URL? {
    let stdBase = base.standardizedFileURL
    let stdDir = dir.standardizedFileURL
    var baseSt = stat()
    guard lstat(stdBase.path, &baseSt) == 0, (baseSt.st_mode & S_IFMT) == S_IFDIR else { return nil }
    guard stdDir.path.hasPrefix(stdBase.path + "/") else { return nil }
    let rel = String(stdDir.path.dropFirst(stdBase.path.count + 1))
    guard !rel.isEmpty else { return nil }
    let fm = FileManager.default
    var cur = stdBase
    for comp in rel.split(separator: "/") {
      let part = String(comp)
      guard !part.isEmpty, part != ".", part != ".." else { return nil }
      cur = cur.appendingPathComponent(part, isDirectory: true)
      var st = stat()
      if lstat(cur.path, &st) != 0 {
        guard errno == ENOENT else { return nil }
        do { try fm.createDirectory(at: cur, withIntermediateDirectories: false) } catch { return nil }
        guard lstat(cur.path, &st) == 0 else { return nil }
      }
      guard (st.st_mode & S_IFMT) == S_IFDIR else { return nil }
    }
    let realBase = stdBase.resolvingSymlinksInPath().standardizedFileURL
    let expectedReal = realBase.appendingPathComponent(rel, isDirectory: true).standardizedFileURL
    guard stdDir.resolvingSymlinksInPath().standardizedFileURL == expectedReal else { return nil }
    return stdDir
  }

  /// Verifies that `dir` is an existing real directory strictly inside `ProjectLibrary.base` with NO symlink on any
  /// intermediate directory component between `base` and `dir`, preventing Trash/purge sweeps from traversing out of the library.
  nonisolated static func verifiedLibrarySubdirectory(_ dir: URL) -> URL? {
    let stdBase = base.standardizedFileURL
    var baseSt = stat()
    guard lstat(stdBase.path, &baseSt) == 0, (baseSt.st_mode & S_IFMT) == S_IFDIR else { return nil }
    let stdDir = dir.standardizedFileURL
    guard stdDir.path.hasPrefix(stdBase.path + "/") else { return nil }
    let rel = String(stdDir.path.dropFirst(stdBase.path.count + 1))
    guard !rel.isEmpty else { return nil }
    var cur = stdBase
    for comp in rel.split(separator: "/") {
      let part = String(comp)
      guard !part.isEmpty, part != ".", part != ".." else { return nil }
      cur = cur.appendingPathComponent(part, isDirectory: true)
      var st = stat()
      guard lstat(cur.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { return nil }
    }
    let realBase = stdBase.resolvingSymlinksInPath().standardizedFileURL
    let expectedReal = realBase.appendingPathComponent(rel, isDirectory: true).standardizedFileURL
    guard stdDir.resolvingSymlinksInPath().standardizedFileURL == expectedReal else { return nil }
    return stdDir
  }

  /// Reads a small local metadata file strictly without following symlinks (`O_NOFOLLOW` + `fstat` `S_IFREG` +
  /// verified parent realpath), preventing symlinked metadata from authorizing permanent deletion.
  nonisolated static func readVerifiedRegularFile(at url: URL, maxBytes: Int64 = 1_048_576) -> Data? {
    let std = url.standardizedFileURL
    let fd = Darwin.open(std.path, O_RDONLY | O_NOFOLLOW)
    guard fd >= 0 else { return nil }
    defer { Darwin.close(fd) }
    var st = stat()
    guard fstat(fd, &st) == 0,
          (st.st_mode & S_IFMT) == S_IFREG,
          st.st_size >= 0,
          st.st_size <= maxBytes else {
      return nil
    }
    guard std.resolvingSymlinksInPath().standardizedFileURL.deletingLastPathComponent()
            == std.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL else {
      return nil
    }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
    return try? handle.readToEnd()
  }

  /// A new project's folder, made whole before it shows in the library: built under a hidden name, filled by `populate`,
  /// then moved into place.
  @discardableResult
  nonisolated static func createProjectDirectory(name: String, populate: ((URL) throws -> Void)? = nil) throws -> URL {
    guard !isReservedLibraryName(name), !name.contains("/"), !name.contains("\\"), !name.contains("\0") else { throw CocoaError(.fileWriteInvalidFileName) }
    let fm = FileManager.default
    let parent = root
    let dest = parent.appendingPathComponent(name, isDirectory: true)
    let staging = parent.appendingPathComponent(".staging-\(name)-\(UUID().uuidString)", isDirectory: true)
    do {
      try fm.createDirectory(at: staging, withIntermediateDirectories: true)
      try populate?(staging)
      try trashLock.withLock { try fm.moveItem(at: staging, to: dest) }
      return dest
    } catch {
      try? fm.removeItem(at: staging)
      throw error
    }
  }

  /// A folder of the app's own in the system's temporary directory (`<tmp>/<prefix>`), as a real directory and never a
  /// link to somewhere else.
  nonisolated static func tempStagingRoot(prefix: String, create: Bool) -> URL? {
    let realTmp = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL
    var tmpSt = stat()
    guard lstat(realTmp.path, &tmpSt) == 0, (tmpSt.st_mode & S_IFMT) == S_IFDIR else { return nil }
    let dir = realTmp.appendingPathComponent(prefix, isDirectory: true).standardizedFileURL
    guard dir.deletingLastPathComponent() == realTmp else { return nil }
    var st = stat()
    if lstat(dir.path, &st) == 0 {
      guard (st.st_mode & S_IFMT) == S_IFDIR,
            dir.resolvingSymlinksInPath().standardizedFileURL.deletingLastPathComponent() == realTmp else { return nil }
      return dir
    }
    guard errno == ENOENT, create else { return nil }
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)   // (made by someone else meanwhile is fine)
    var postSt = stat()
    guard lstat(dir.path, &postSt) == 0,
          (postSt.st_mode & S_IFMT) == S_IFDIR,
          dir.resolvingSymlinksInPath().standardizedFileURL.deletingLastPathComponent() == realTmp else { return nil }
    return dir
  }

  /// A new folder inside `tempStagingRoot(prefix:)`.
  nonisolated static func createTempStagingChild(prefix: String, childName: String) -> URL? {
    guard !childName.isEmpty, !childName.contains("/"), !childName.contains("\\"), !childName.contains("\0"),
          childName != ".", childName != ".." else { return nil }
    return trashLock.withLock {
      guard let rootDir = tempStagingRoot(prefix: prefix, create: true) else { return nil }
      let child = rootDir.appendingPathComponent(childName, isDirectory: true).standardizedFileURL
      guard child.deletingLastPathComponent() == rootDir else { return nil }
      do { try FileManager.default.createDirectory(at: child, withIntermediateDirectories: false) } catch { return nil }
      var st = stat()
      guard lstat(child.path, &st) == 0,
            (st.st_mode & S_IFMT) == S_IFDIR,
            child.resolvingSymlinksInPath().standardizedFileURL.deletingLastPathComponent() == rootDir.resolvingSymlinksInPath().standardizedFileURL else {
        try? FileManager.default.removeItem(at: child)
        return nil
      }
      return child
    }
  }

  /// Copies a project's folder without following links out of it, leaving behind what belongs to the folder it was
  /// copied from (its Trash note, Finder's own file).
  nonisolated private static func copyDirectorySafely(from src: URL, to dst: URL) throws {
    var srcSt = stat()
    guard lstat(src.path, &srcSt) == 0, (srcSt.st_mode & S_IFMT) == S_IFDIR else { throw CocoaError(.fileReadUnknown) }
    let fm = FileManager.default
    try fm.createDirectory(at: dst, withIntermediateDirectories: true)
    let skipNames: Set<String> = [trashMetaFile, ".DS_Store"]
    for item in try fm.contentsOfDirectory(at: src, includingPropertiesForKeys: nil) {
      let name = item.lastPathComponent
      if skipNames.contains(name) { continue }
      var itemSt = stat()
      guard lstat(item.path, &itemSt) == 0 else { continue }
      let kind = itemSt.st_mode & S_IFMT
      if kind == S_IFLNK { throw CocoaError(.fileReadUnknown) }
      let target = dst.appendingPathComponent(name)
      if kind == S_IFDIR {
        try copyDirectorySafely(from: item, to: target)
      } else if kind == S_IFREG {
        try fm.copyItem(at: item, to: target)
      }
    }
  }

  // MARK: the list

  /// Supplying a project creates an independent library without selecting or cleaning up saved projects.
  init(initialProject: ProjectStore? = nil) {
    if let initialProject { current = initialProject; return }
    #if DEBUG
    if Self.uiTestLibraryID != nil && ProcessInfo.processInfo.arguments.contains("-voiceFixture") {
      let fixture = ProjectStore.makeFixture(name: "voice-fixture")
      if fixture.clips.isEmpty {
        fixture.title = "Voice test video"
        let samples: [Float] = (0..<96_000).map { i in
          let tone = Float(sin(Double(i) * 0.02487094)) * 0.15
          return tone + Float((i * 137 % 997) - 498) / 20_000
        }
        try? AudioDecoder.writeWAV(.init(sampleRate: 48_000, samples: samples), to: fixture.dir.appendingPathComponent("media/Voice sample.wav"))
        fixture.saveMeta()
      }
    }
    if Self.uiTestLibraryID != nil && ProcessInfo.processInfo.arguments.contains("-downloadFixture") {
      // a photo (Photos) and a sound (the share sheet) for Download in a clip's menu
      let fixture = ProjectStore.makeFixture(name: "download-fixture")
      if fixture.clips.isEmpty {
        fixture.title = "Download test video"
        let media = fixture.dir.appendingPathComponent("media")
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 90, height: 160)).pngData { c in
          UIColor.systemTeal.setFill(); c.fill(CGRect(x: 0, y: 0, width: 90, height: 160))
        }
        try? photo.write(to: media.appendingPathComponent("Download photo.png"))
        try? AudioDecoder.writeWAV(.init(sampleRate: 48_000, samples: [Float](repeating: 0, count: 48_000)), to: media.appendingPathComponent("Download sound.wav"))
        fixture.saveMeta()
      }
    }
    if Self.uiTestLibraryID != nil && ProcessInfo.processInfo.arguments.contains("-mediaTapFixture") {
      // wide photos in tall tiles: each thumbnail fills its tile and runs past it
      let fixture = ProjectStore.makeFixture(name: "media-tap-fixture")
      if fixture.clips.isEmpty {
        fixture.title = "Wide media video"
        let media = fixture.dir.appendingPathComponent("media")
        for (i, colour) in [UIColor.systemRed, .systemBlue, .systemGreen, .systemOrange, .systemPurple, .systemTeal, .systemPink, .systemYellow].enumerated() {
          let photo = UIGraphicsImageRenderer(size: CGSize(width: 320, height: 90)).pngData { c in colour.setFill(); c.fill(CGRect(x: 0, y: 0, width: 320, height: 90)) }
          try? photo.write(to: media.appendingPathComponent("Wide \(i + 1).png"))
        }
        fixture.saveMeta()
      }
    }
    if Self.uiTestLibraryID != nil && ProcessInfo.processInfo.arguments.contains("-effectsFixture") {
      let fixture = ProjectStore.makeFixture(name: "effects-fixture")
      if !fixture.hasEdit {
        fixture.title="Effects test video";fixture.settings.noMedia=true;fixture.saveMeta()
        // A tiny blank timeline exercises direct application and the real export path offline.
        let json="{\"length\":4,\"format\":{\"width\":180,\"height\":320,\"fps\":10},\"captions\":{\"style\":\"hype\"},\"testPreserved\":true}"
        try? Data(json.utf8).write(to:fixture.editURL,options:.atomic)
      }
    }
    #endif
    let names = Self.names()
    let a = ProcessInfo.processInfo.arguments
    let forced = a.firstIndex(of: "-project").flatMap { $0 + 1 < a.count ? a[$0 + 1] : nil }   // test runs
    let last = forced ?? UserDefaults.standard.string(forKey: Self.currentProjectKey)
    if let chosen = last.flatMap({ names.contains($0) ? $0 : nil }) ?? names.first {
      current = ProjectStore(name: chosen)
    } else {
      let fresh = Self.newProjectName()
      _ = try? Self.createProjectDirectory(name: fresh)
      current = ProjectStore(name: fresh)
    }
    Self.live = self
    // leftover blank projects (New video, nothing added) go at launch, once they're known to be empty on disk
    for n in names where n != current.name {
      let candidate = ProjectStore(name: n)
      if candidate.isEmptyOnDisk { try? FileManager.default.removeItem(at: candidate.dir) }
    }
    Self.purgeExpiredTrash()
    refresh()
    TemplateLibrary.shared.refresh()                   // (a template save or fill the app was ended in the middle of: its folder goes)
  }

  /// The videos: every folder in the library that isn't one of its own (`Templates`, `.trash`, anything hidden).
  nonisolated static func names() -> [String] {
    let dir = root.standardizedFileURL
    var st = stat()
    guard lstat(dir.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { return [] }
    return ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
      .filter { $0.hasDirectoryPath && !isReservedLibraryName($0.lastPathComponent) }
      .map(\.lastPathComponent)
  }

  /// Keeps `store` as its project's live copy, unless one is held already: the copy to use.
  func hold(_ store: ProjectStore) -> ProjectStore {
    if let s = held[store.name] { return s }
    held[store.name] = store
    return store
  }
  /// An already-live `ProjectStore` for `name` (the open one, or one a page holds), without making one.
  func existingStore(named name: String) -> ProjectStore? {
    if name == current.name { return current }
    return held[name]
  }
  /// The one live copy of a project: the open one, the one its page holds, or a new one kept for later, so opening it
  /// afterwards finds the same copy (analysis isn't run twice).
  func store(_ name: String) -> ProjectStore {
    if name == current.name { return current }
    return hold(held[name] ?? ProjectStore(name: name))
  }

  func refresh() {
    summaries = Self.names().map { n in
      let s = n == current.name ? current : ProjectStore(name: n)
      let thumb = s.analysis.clips.first?.thumbnails.first.flatMap { Self.verifiedProjectThumbURL($0.file, in: s.dir) }
      let renders = s.dir.appendingPathComponent("renders"), versions = Exporter.readVersions(renders)
      return Summary(name: n, title: s.title, updated: s.updated, clips: s.userClips.count, thumb: thumb,
                     latestRender: versions.first.map { renders.appendingPathComponent($0.file) }, cover: VideoCover.picture(s.dir),
                     versions: versions.count, noMedia: s.settings.noMedia)
    }
    .sorted { $0.updated > $1.updated }
  }

  // MARK: what a window is asked for

  func postExplore(sceneID: String?) {
    pendingExplore = WindowExploreRequest(sceneID: sceneID)
  }

  func postRequest(_ action: MacRequest, sceneID: String?, project: String? = nil, fromSheet: Bool = false) {
    windowRequest = WindowMenuRequest(action: action, sceneID: sceneID, project: project, fromSheet: fromSheet)
  }

  func postOpenProject(_ project: String, sceneID: String?, fromSheet: Bool = false) {
    pendingOpenProject = WindowOpenProjectRequest(project: project, sceneID: sceneID, fromSheet: fromSheet)
  }

  /// An AI's open_project: the project opened, and its timeline too when asked.
  @discardableResult
  func openFromAI(_ name: String, openTimeline: Bool = false) -> Bool {
    guard Self.names().contains(name) else { return false }
    if openTimeline { pendingOpenTimelineProject = name }
    if name != current.name { open(name) }
    atHome = false
    if openTimeline {
      NotificationCenter.default.post(name: .openTimelineRequest, object: name)
    }
    return true
  }

  // MARK: Trash

  struct TrashedProject: Identifiable, Sendable {
    var id: String { entryID }
    let entryID: String
    let name: String
    let originalName: String
    let title: String
    let deletedAt: Date
    let bytes: Int64
    var daysRemaining: Int {
      let elapsed = Calendar.current.dateComponents([.day], from: deletedAt, to: Date()).day ?? 0
      return max(0, ProjectLibrary.trashRetentionDays - elapsed)
    }
  }

  /// What a project in Trash says about itself: written inside its folder before it moves there.
  private struct TrashMeta: Codable {
    let title: String
    let deletedAt: Date
    var entryID: String? = nil
    var originalName: String? = nil
  }
  nonisolated private static let trashMetaFile = ".trash-meta.json"

  nonisolated private static func readTrashMeta(in dir: URL) -> TrashMeta? {
    readVerifiedRegularFile(at: dir.appendingPathComponent(trashMetaFile)).flatMap { try? JSONDecoder().decode(TrashMeta.self, from: $0) }
  }

  nonisolated private static func entryID(meta: TrashMeta?, dir: URL, fallbackDate: Date) -> String {
    if let id = meta?.entryID, !id.isEmpty { return id }
    let ts = Int((meta?.deletedAt ?? fallbackDate).timeIntervalSince1970)
    return "\(dir.lastPathComponent)#\(ts)"
  }

  /// Picks a folder inside `trash` that isn't taken, so moving a project to Trash never overwrites an older entry.
  nonisolated static func uniqueTrashDestination(for name: String, in trash: URL) -> URL {
    let fm = FileManager.default
    var dest = trash.appendingPathComponent(name, isDirectory: true)
    if fm.fileExists(atPath: dest.path) {
      dest = trash.appendingPathComponent("\(name)-\(UUID().uuidString.prefix(8))", isDirectory: true)
    }
    return dest
  }

  /// The folders in Trash, as real directories directly inside it.
  nonisolated private static func trashEntries() -> [(dir: URL, meta: TrashMeta?, modified: Date)] {
    guard let trash = verifiedLibrarySubdirectory(trashRoot) else { return [] }
    let items = (try? FileManager.default.contentsOfDirectory(at: trash, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])) ?? []
    return items.compactMap { dir in
      var st = stat()
      guard lstat(dir.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { return nil }
      let mod = (try? dir.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
      return (dir, readTrashMeta(in: dir), mod)
    }
  }

  /// The projects in Trash, the newest deleted first (the ones past 30 days go first).
  nonisolated static func trashedProjects() -> [TrashedProject] {
    purgeExpiredTrash()
    return trashEntries().map { e in
      TrashedProject(entryID: entryID(meta: e.meta, dir: e.dir, fallbackDate: e.modified), name: e.dir.lastPathComponent,
                     originalName: e.meta?.originalName ?? e.dir.lastPathComponent, title: e.meta?.title ?? "Untitled video",
                     deletedAt: e.meta?.deletedAt ?? e.modified, bytes: folderBytes(at: e.dir))
    }
    .sorted { $0.deletedAt > $1.deletedAt }
  }

  /// Removes one folder from Trash for good, and Edit Pilot's chats kept for its project unless a project of that name is still
  /// in the library or in Trash.
  nonisolated private static func removeTrashEntry(_ dir: URL, meta: TrashMeta?) {
    let original = meta?.originalName ?? dir.lastPathComponent
    guard (try? FileManager.default.removeItem(at: dir)) != nil else { return }
    let stillThere = FileManager.default.fileExists(atPath: base.appendingPathComponent(original).path)
      || trashEntries().contains { ($0.meta?.originalName ?? $0.dir.lastPathComponent) == original }
    if !stillThere { _ = EditPilotChatStore.purgeProject(original) }
  }

  /// Projects that have been in Trash for 30 days go for good.
  nonisolated static func purgeExpiredTrash(now: Date = Date()) {
    let cutoff = now.addingTimeInterval(-Double(trashRetentionDays) * 86_400)
    trashLock.withLock {
      for e in trashEntries() where (e.meta?.deletedAt ?? e.modified) < cutoff { removeTrashEntry(e.dir, meta: e.meta) }
    }
  }

  /// A project's folder moved into Trash, with a note of its title and when: written inside the folder first, so the
  /// folder in Trash always has it.
  private func moveToTrashFolder(_ name: String, savedTitle: String, expectedFolderIdentity: String? = nil) -> Bool {
    let fm = FileManager.default
    let now = Date()
    let meta = TrashMeta(title: savedTitle, deletedAt: now, entryID: UUID().uuidString, originalName: name)
    return Self.trashLock.withLock {
      guard let src = Self.immediateProjectDirectory(named: name) else { return false }
      var st = stat()
      guard lstat(src.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { return false }
      if let expectedFolderIdentity, Self.folderIdentity(at: src) != expectedFolderIdentity { return false }
      guard let trash = Self.verifiedOrCreateLibrarySubdirectory(Self.trashRoot) else { return false }
      let dest = Self.uniqueTrashDestination(for: name, in: trash)
      let note = src.appendingPathComponent(Self.trashMetaFile)
      do {
        try JSONEncoder().encode(meta).write(to: note, options: .atomic)
        do { try fm.moveItem(at: src, to: dest) } catch { try? fm.removeItem(at: note); throw error }
        try? fm.setAttributes([.modificationDate: now], ofItemAtPath: dest.path)
        return true
      } catch {
        NSLog("Failed to move project %@ to Trash: %@", name, String(describing: error))
        return false
      }
    }
  }

  /// Whether `name` is open in an editor window.
  func isOpenInEditor(_ name: String) -> Bool { EditorResume.isOpen(name) }

  /// Whether deleting `name` moves it to Trash, where it can be brought back for 30 days (not a blank project that was
  /// never started, nor one open in the editor).
  func canMoveToTrash(_ name: String) -> Bool {
    guard !isOpenInEditor(name) else { return false }
    let summary = summaries.first(where: { $0.name == name })
    let diskStore = name == current.name ? current : ProjectStore(name: name)
    return (summary?.started ?? false) || !diskStore.isEmpty || diskStore.hasEdit
  }

  /// After a project left the library: its page forgotten, another one opened if it was the open one.
  private func left(_ name: String, stay: Bool) {
    AnalysisRunner.shared.cancel(project: name)
    held[name] = nil
    if !stay { atHome = true }
    if name == current.name {
      if let next = summaries.first(where: { $0.name != name }) { open(next.name) } else { newProject() }
    }
    TimelineEditorHost.markOpen(name, false)
    refresh()
  }

  /// Deletes one project and opens the most recent other one, or a fresh blank project. A project that was started moves
  /// to Trash for 30 days unless `permanent`; a blank one just goes. False when it's open in an editor window, isn't the
  /// folder that was shown (`expectedFolderIdentity`), or the disk refused. `stay`: the list stays as it is.
  @discardableResult
  func delete(_ name: String, stay: Bool = false, permanent: Bool = false, expectedFolderIdentity: String? = nil) -> Bool {
    guard let dir = Self.immediateProjectDirectory(named: name), !isOpenInEditor(name) else { return false }
    if let expectedFolderIdentity, Self.folderIdentity(at: dir) != expectedFolderIdentity { return false }
    let fm = FileManager.default
    if !permanent, canMoveToTrash(name), fm.fileExists(atPath: dir.path) {
      let title = summaries.first(where: { $0.name == name })?.title ?? (name == current.name ? current : ProjectStore(name: name)).title
      guard moveToTrashFolder(name, savedTitle: title, expectedFolderIdentity: expectedFolderIdentity) else { return false }
    } else if fm.fileExists(atPath: dir.path) {
      let removed: Bool = Self.trashLock.withLock {
        if let expectedFolderIdentity, Self.folderIdentity(at: dir) != expectedFolderIdentity { return false }
        return (try? fm.removeItem(at: dir)) != nil
      }
      guard removed else { return false }
      _ = EditPilotChatStore.purgeProject(name)
    }
    left(name, stay: stay)
    return true
  }

  /// Moves a project to Trash (an AI's trash_project, the list's Move to Trash). False for one that isn't in the library
  /// or is open in an editor window.
  @discardableResult
  func trashProject(_ name: String, expectedFolderIdentity: String? = nil) -> Bool {
    guard let dir = Self.immediateProjectDirectory(named: name), Self.names().contains(name), !isOpenInEditor(name) else { return false }
    if let expectedFolderIdentity, Self.folderIdentity(at: dir) != expectedFolderIdentity { return false }
    let title = summaries.first(where: { $0.name == name })?.title ?? (name == current.name ? current : ProjectStore(name: name)).title
    guard moveToTrashFolder(name, savedTitle: title, expectedFolderIdentity: expectedFolderIdentity) else { return false }
    left(name, stay: true)
    return true
  }

  /// Brings a project back from Trash under its own name, or a new one when a project has taken it meanwhile. The name
  /// it has now, or nil when it isn't in Trash (or isn't the entry that was shown).
  func restoreFromTrashReturningName(_ name: String, expectedEntryID: String? = nil) -> String? {
    guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\\"), !name.contains("\0") else { return nil }
    let restored: String? = Self.trashLock.withLock {
      let fm = FileManager.default
      guard let trash = Self.verifiedLibrarySubdirectory(Self.trashRoot) else { return nil }
      let src = trash.appendingPathComponent(name, isDirectory: true).standardizedFileURL
      var st = stat()
      guard src.deletingLastPathComponent() == trash, lstat(src.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { return nil }
      let meta = Self.readTrashMeta(in: src)
      let mod = (try? src.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
      if let expectedEntryID, !expectedEntryID.isEmpty, Self.entryID(meta: meta, dir: src, fallbackDate: mod) != expectedEntryID { return nil }
      let original = meta?.originalName ?? name
      var target = original
      guard var dest = Self.immediateProjectDirectory(named: target) else { return nil }
      if fm.fileExists(atPath: dest.path) {
        target = Self.newProjectName()
        guard let other = Self.immediateProjectDirectory(named: target), !fm.fileExists(atPath: other.path) else { return nil }
        dest = other
        guard EditPilotChatStore.copyProjectChats(from: original, to: target) else { return nil }
      }
      do {
        try fm.moveItem(at: src, to: dest)
        try? fm.removeItem(at: dest.appendingPathComponent(Self.trashMetaFile))
        return target
      } catch {
        if target != original { _ = EditPilotChatStore.purgeProject(target) }
        return nil
      }
    }
    if restored != nil { refresh() }
    return restored
  }

  @discardableResult func restoreFromTrash(_ name: String, expectedEntryID: String? = nil) -> Bool {
    restoreFromTrashReturningName(name, expectedEntryID: expectedEntryID) != nil
  }

  /// Removes one project from Trash for good (the entry that was shown, when `expectedEntryID` is given).
  func permanentlyDeleteFromTrash(_ name: String, expectedEntryID: String? = nil) {
    guard !name.isEmpty, !name.contains("/"), !name.contains("\\"), name != ".", name != ".." else { return }
    Self.trashLock.withLock {
      for e in Self.trashEntries() where e.dir.lastPathComponent == name {
        if let expectedEntryID, Self.entryID(meta: e.meta, dir: e.dir, fallbackDate: e.modified) != expectedEntryID { continue }
        Self.removeTrashEntry(e.dir, meta: e.meta)
      }
    }
  }

  /// Empties Trash: every project in it, or only the ones that were listed when it was confirmed (`onlyEntryIDs`), so
  /// one moved there since isn't wiped with them.
  func emptyTrash(onlyEntryIDs: Set<String>? = nil) {
    Self.trashLock.withLock {
      for e in Self.trashEntries() {
        if let onlyEntryIDs, !onlyEntryIDs.contains(Self.entryID(meta: e.meta, dir: e.dir, fallbackDate: e.modified)) { continue }
        Self.removeTrashEntry(e.dir, meta: e.meta)
      }
    }
  }

  // MARK: sizes

  /// The bytes the library's projects take on disk (not Trash, not templates).
  nonisolated static func localProjectsBytes() -> Int64 {
    names().reduce(0) { $0 + folderBytes(at: root.appendingPathComponent($1, isDirectory: true)) }
  }

  nonisolated static func folderBytes(at dir: URL) -> Int64 {
    let fm = FileManager.default
    guard let e = fm.enumerator(at: dir, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]) else { return 0 }
    var total: Int64 = 0
    for case let u as URL in e {
      if let v = try? u.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), v.isRegularFile == true, let sz = v.fileSize {
        total += Int64(sz)
      }
    }
    return total
  }

  // MARK: making and opening

  /// Picks a unique copy title ("My Video Copy", "My Video Copy 2", …) without stacking "Copy Copy".
  static func duplicateTitle(for title: String, existingTitles: [String]) -> String {
    let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
    let raw = trimmed.isEmpty ? "Untitled video" : trimmed
    let base = raw.replacingOccurrences(of: #"\s+Copy(\s+\d+)?$"#, with: "", options: .regularExpression)
    let taken = Set(existingTitles.map { $0.lowercased() })
    let first = "\(base) Copy"
    if !taken.contains(first.lowercased()) { return first }
    var n = 2
    while taken.contains("\(base) Copy \(n)".lowercased()) { n += 1 }
    return "\(base) Copy \(n)"
  }

  /// Duplicates a project (its media, analysis, cutouts, edit, draft and cover; APFS makes the copy without using more
  /// disk until either changes), under a new name and a "… Copy" title, in the same folder of the list.
  @discardableResult
  func duplicate(_ sourceName: String, folders: ProjectFolders = .shared) -> String? {
    let fm = FileManager.default
    guard let sourceDir = Self.immediateProjectDirectory(named: sourceName), fm.fileExists(atPath: sourceDir.path) else { return nil }
    let newName = Self.newProjectName()
    let destDir = Self.root.appendingPathComponent(newName, isDirectory: true)
    let stagingDir = Self.root.appendingPathComponent(".copy-\(newName)-\(UUID().uuidString)", isDirectory: true)
    do {
      try Self.copyDirectorySafely(from: sourceDir, to: stagingDir)
      // what belonged to the original's moment, not the copy's
      for transient in [".importing", "renders/render-status.json", "renders/render-error.json"] {
        try? fm.removeItem(at: stagingDir.appendingPathComponent(transient))
      }
      try Self.trashLock.withLock { try fm.moveItem(at: stagingDir, to: destDir) }
    } catch {
      try? fm.removeItem(at: stagingDir)
      return nil
    }
    // a render that was cut off, and masks that didn't finish: not kept
    let chunksDir = destDir.appendingPathComponent("renders/chunks", isDirectory: true)
    for f in (try? fm.contentsOfDirectory(at: chunksDir, includingPropertiesForKeys: nil)) ?? [] where f.lastPathComponent.hasSuffix(".part.mp4") {
      try? fm.removeItem(at: f)
    }
    let cutoutsDir = destDir.appendingPathComponent("cutouts", isDirectory: true)
    if let e = fm.enumerator(at: cutoutsDir, includingPropertiesForKeys: nil) {
      for case let u as URL in e where u.pathExtension == "vamask" {
        if (try? MaskFile(u)) == nil { try? fm.removeItem(at: u) }
      }
    }

    let sourceStore = sourceName == current.name ? current : ProjectStore(name: sourceName)
    let existingTitles = Self.names().compactMap { n -> String? in
      guard n != newName else { return nil }
      if n == current.name { return current.title }
      if let s = summaries.first(where: { $0.name == n }) { return s.title }
      return ProjectStore(name: n).title
    }
    let copyStore = ProjectStore(name: newName)
    let now = Date()
    copyStore.title = Self.duplicateTitle(for: sourceStore.title, existingTitles: existingTitles)
    copyStore.created = now
    copyStore.updated = now
    copyStore.saveMeta()

    if let folderID = folders.folderID(containing: sourceName) {
      folders.move(newName, to: folderID)
    }
    refresh()
    return newName
  }

  /// A timestamp has only second precision, so two projects made in the same second could share it: a random name.
  nonisolated static func newProjectName() -> String { "p" + UUID().uuidString.lowercased() }

  /// Makes a new project without replacing the one open in other windows.
  func createProjectForScene() -> String? {
    let name = Self.newProjectName()
    guard (try? Self.createProjectDirectory(name: name)) != nil else { return nil }
    let s = ProjectStore(name: name)
    s.saveMeta()
    _ = hold(s)
    refresh()
    return name
  }

  @discardableResult
  func newProject() -> String? {
    let name = Self.newProjectName()
    guard (try? Self.createProjectDirectory(name: name)) != nil else { return nil }
    let s = ProjectStore(name: name)
    s.saveMeta()
    open(s)
    return current.name == name ? name : nil
  }

  /// Whether a project can be opened: it's a folder of the library.
  func prepareProjectForOpen(_ name: String) -> Bool {
    Self.immediateProjectDirectory(named: name).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
  }

  func open(_ name: String) {
    guard name != current.name, prepareProjectForOpen(name) else { return }
    open(held[name] ?? ProjectStore(name: name))
  }

  private func open(_ store: ProjectStore) {
    let previous = current
    current = store
    // a blank project left behind (New video, nothing added, not open anywhere) goes
    if previous.isEmptyOnDisk,
       previous.name != store.name,
       !isOpenInEditor(previous.name),
       !previous.hasEdit,
       !FileManager.default.fileExists(atPath: previous.dir.appendingPathComponent("timeline-draft.json").path),
       FrontProbe.userSceneIDs().count <= 1 {
      try? FileManager.default.removeItem(at: previous.dir)
      held[previous.name] = nil
    }
    UserDefaults.standard.set(store.name, forKey: Self.currentProjectKey)
    Exporter.shared.reset()
    Exporter.shared.loadVersions(store)
    #if DEBUG
    if ProjectLibrary.uiTestLibraryID != nil, store.hasEdit, Exporter.shared.versions.isEmpty, !TemplateQuick.justMade(store.name) {
      Task { await Exporter.shared.renderLatest(store) }
    }
    #endif
    refresh()
  }
}

extension Notification.Name {
  /// A project was made outside the list's own buttons (an AI's create_project): the list reads them again.
  static let projectsChanged = Notification.Name("vidagent.projectsChanged")
  /// An AI tool (`open_project` with `openTimeline: true`) requested opening the project's timeline editor.
  static let openTimelineRequest = Notification.Name("vidagent.openTimelineRequest")
  /// In-project media folders (`desktop-state.json`) changed outside the current view (e.g. via AI).
  static let mediaFoldersChanged = Notification.Name("vidagent.mediaFoldersChanged")
}
