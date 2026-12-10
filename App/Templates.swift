// Video templates on this device: Save as template, the list, and filling one with new clips.
//
// A template is a folder of its own inside the library's folder (ProjectLibrary.root), under `Templates/`:
//
//   Templates/
//     project.json            a marker, so the folder is never taken for a blank video
//     t<uuid>/
//       template.json         VideoTemplate: title, length, shape, slots, what it carries
//       edit.json             the edit it was saved from, its footage taken out (each piece names a slot)
//       cover.jpg             its picture
//       preview.mp4           the video it was saved from, as last rendered (when there was a render)
//       media/…               copies of what it needs besides the slots: music, pictures, a sticker's own picture
//       fonts/…               the person's own font files its texts use
//
// Templates aren't videos: ProjectLibrary.names leaves the folder out, so no list of videos and no AI tool takes it for
// one. A video filled from one is an ordinary video.
//
// Saving reads the video and copies from it; nothing in it is moved, changed or deleted. Everything here runs on the
// device.
//
// A save builds the template in a staging folder of the app's own in the system's temporary directory
// (`va-tpl-staging/.saving-<id>`), a fill builds the new video in `Templates/.filling-<name>` (no list of videos sees
// either). Only when it's whole does it move into place; otherwise it's removed and nothing is left. Leftovers of one
// that was cut short (the app ended) go the next time the list is read.
import Foundation
import Observation
import AVFoundation
import Photos
import PhotosUI
import SwiftUI
import VideoAgentCore

/// A template in the list: what its tile shows.
struct TemplateItem: Identifiable, Equatable {
  let template: VideoTemplate
  /// Its folder.
  let dir: URL
  var id: String { template.id }
  var title: String { template.title }
  /// Seconds it runs.
  var duration: Double { template.duration }
  /// The slots to fill: number, seconds on screen, the footage a video needs, and whether it was a video or a photo.
  var slots: [VideoTemplate.Slot] { template.slots }
  /// Its shape, width over height.
  var aspect: Double { template.aspect }
  /// Its picture and the video to play on its page, nil without one.
  var cover: URL? { template.cover.flatMap { VideoTemplate.file($0, in: dir) }.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil } }
  var preview: URL? { template.preview.flatMap { VideoTemplate.file($0, in: dir) }.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil } }
  /// What saving it left out, in the person's words.
  var dropped: [String] { template.dropped }
}

/// What the person picked for a slot.
enum TemplateMedia: Hashable {
  /// Media already in one of their videos (`project`: its name, `id`: the clip's).
  case clip(project: String, id: String)
  /// A file (from Files, or a copy made for it).
  case file(URL)
  /// A photo or video in the Photos library, from the app's own grid.
  case asset(PHAsset)
  /// One picked in Apple's picker.
  case picked(PhotosPickerItem)
}

/// A slot and what fills it. `start`: where in a video its part starts, in seconds; nil for the suggested moment.
struct TemplatePick: Hashable {
  var slot: Int
  var media: TemplateMedia
  var start: Double?
  init(slot: Int, media: TemplateMedia, start: Double? = nil) { self.slot = slot; self.media = media; self.start = start }
}

/// What's known of something picked before it's brought in: what the picker dims by.
struct TemplateMediaInfo: Equatable {
  var photo: Bool
  /// A video's length in seconds (0 for a photo).
  var seconds: Double
}

enum TemplateError: LocalizedError, Equatable {
  case noEdit, notFound, newer, importFailed(slot: Int), couldntSave(String)
  var errorDescription: String? {
    switch self {
    case .noEdit: "This video has no edit yet. Edit it first, then save it as a template."
    case .notFound: "That template isn't on this Mac any more."
    case .newer: "This template was made with a newer version of VidAgent. Update the app to use it."
    case .importFailed(let slot): "The clip for slot \(slot) couldn't be added. Try picking it again."
    case .couldntSave(let why): "The template couldn't be saved. \(why)"
    }
  }
}

@MainActor @Observable
final class TemplateLibrary {
  static let shared = TemplateLibrary()

  /// The person's templates, the newest first.
  private(set) var templates: [TemplateItem] = []

  /// The folder's name inside the library's folder: never a video's (ProjectLibrary.names leaves it out).
  nonisolated static let folderName = "Templates"

  /// Where the templates are kept: `Templates/` in the library's folder.
  nonisolated static var root: URL { root(in: ProjectLibrary.root) }
  /// The templates folder of a videos folder.
  nonisolated static func root(in videos: URL) -> URL { videos.appendingPathComponent(folderName, isDirectory: true) }
  nonisolated static func dir(_ id: String) -> URL { root.appendingPathComponent(id, isDirectory: true) }

  /// Verifies (and optionally creates without following symlinks) every directory component from `ProjectLibrary.base`
  /// (or from `videos` when outside `base`, e.g. unit-test temp directories) down to the Templates folder, so a
  /// symlinked `Templates/` can never read, overwrite, or delete files outside it.
  nonisolated static func verifiedRoot(
    in videos: URL = ProjectLibrary.root,
    create: Bool = false
  ) -> URL? {
    let target = root(in: videos).standardizedFileURL
    let stdBase = ProjectLibrary.base.standardizedFileURL
    if target.path.hasPrefix(stdBase.path + "/") {
      return create
        ? ProjectLibrary.verifiedOrCreateLibrarySubdirectory(target)
        : ProjectLibrary.verifiedLibrarySubdirectory(target)
    }
    let stdVideos = videos.standardizedFileURL
    guard target.path.hasPrefix(stdVideos.path + "/") else { return nil }
    var vSt = stat()
    guard lstat(stdVideos.path, &vSt) == 0, (vSt.st_mode & S_IFMT) == S_IFDIR else { return nil }
    let rel = String(target.path.dropFirst(stdVideos.path.count + 1))
    guard !rel.isEmpty else { return nil }
    let fm = FileManager.default
    var cur = stdVideos
    for comp in rel.split(separator: "/") {
      let part = String(comp)
      guard !part.isEmpty, part != ".", part != ".." else { return nil }
      cur = cur.appendingPathComponent(part, isDirectory: true)
      var st = stat()
      if lstat(cur.path, &st) != 0 {
        guard create else { return nil }
        do { try fm.createDirectory(at: cur, withIntermediateDirectories: false) } catch { return nil }
        guard lstat(cur.path, &st) == 0 else { return nil }
      }
      guard (st.st_mode & S_IFMT) == S_IFDIR else { return nil }
    }
    let realVideos = stdVideos.resolvingSymlinksInPath().standardizedFileURL
    let expectedReal = realVideos.appendingPathComponent(rel, isDirectory: true).standardizedFileURL
    guard target.resolvingSymlinksInPath().standardizedFileURL == expectedReal else { return nil }
    return target
  }

  /// Resolves a single template directory inside the verified, non-symlink Templates folder.
  nonisolated static func verifiedTemplateDir(_ id: String, in videos: URL = ProjectLibrary.root) -> URL? {
    guard VideoTemplate.isID(id),
          let safeRoot = verifiedRoot(in: videos, create: false) else { return nil }
    let candidate = safeRoot.appendingPathComponent(id, isDirectory: true).standardizedFileURL
    guard candidate.deletingLastPathComponent() == safeRoot,
          VideoTemplate.isFolder(candidate, in: safeRoot) else { return nil }
    return candidate
  }

  /// The folders a save or a fill in this run is building now (`.saving-<id>`, `.filling-<name>`): every other one is
  /// a leftover.
  @ObservationIgnored private var working: Set<String> = []
  nonisolated static func building(_ name: String) -> Bool { name.hasPrefix(".saving-") || name.hasPrefix(".filling-") }

  init() { refresh() }

  // MARK: the list

  /// Reads the list again: whenever the screen that shows it opens, and after a save, rename or delete.
  func refresh() {
    guard let safeRoot = Self.verifiedRoot(create: false) else {
      if !templates.isEmpty { templates = [] }
      return
    }
    let realRoot = safeRoot.resolvingSymlinksInPath().standardizedFileURL
    let dirs = ((try? FileManager.default.contentsOfDirectory(at: safeRoot, includingPropertiesForKeys: nil)) ?? []).filter { d in
      var st = stat()
      return lstat(d.path, &st) == 0
        && (st.st_mode & S_IFMT) == S_IFDIR
        && d.resolvingSymlinksInPath().standardizedFileURL.deletingLastPathComponent() == realRoot
    }
    // a save or a fill cut short (the app ended): its folder goes
    for d in dirs where Self.building(d.lastPathComponent) && !working.contains(d.lastPathComponent) { try? FileManager.default.removeItem(at: d) }
    // and so does a save cut short in the temp staging folder
    if let tempStaging = ProjectLibrary.tempStagingRoot(prefix: Self.stagingPrefix, create: false) {
      let realStaging = tempStaging.resolvingSymlinksInPath().standardizedFileURL
      if let tempDirs = try? FileManager.default.contentsOfDirectory(at: tempStaging, includingPropertiesForKeys: nil) {
        for d in tempDirs where Self.building(d.lastPathComponent) && !working.contains(d.lastPathComponent) {
          var dSt = stat()
          guard lstat(d.path, &dSt) == 0,
                (dSt.st_mode & S_IFMT) == S_IFDIR,
                d.resolvingSymlinksInPath().standardizedFileURL.deletingLastPathComponent() == realStaging else { continue }
          try? FileManager.default.removeItem(at: d)
        }
      }
    }
    let found = dirs.compactMap { d -> TemplateItem? in
      guard VideoTemplate.isFolder(d, in: safeRoot), let t = Self.read(d), t.id == d.lastPathComponent else { return nil }
      return TemplateItem(template: t, dir: d)
    }
    .sorted { $0.template.created > $1.template.created }
    if found != templates { templates = found }
  }

  /// The template with that id, read again from the verified non-symlink Templates folder, so replacing the folder or
  /// the template's directory after listing can never point it elsewhere.
  func item(_ id: String) -> TemplateItem? {
    guard let safeDir = Self.verifiedTemplateDir(id),
          let t = Self.read(safeDir),
          t.id == id else { return nil }
    return TemplateItem(template: t, dir: safeDir)
  }

  /// Reads a direct child regular file inside `dir` using `lstat` + `O_NOFOLLOW` + `fstat` so a symlinked
  /// `template.json` or `edit.json` can never supply data from outside this template folder.
  nonisolated private static func readVerifiedRegularFile(named fileName: String, in dir: URL) -> Data? {
    guard !fileName.isEmpty,
          !fileName.contains("/"),
          !fileName.contains("\\"),
          !fileName.contains("\0") else { return nil }
    let stdDir = dir.standardizedFileURL
    var dirSt = stat()
    guard lstat(stdDir.path, &dirSt) == 0, (dirSt.st_mode & S_IFMT) == S_IFDIR else { return nil }
    let url = stdDir.appendingPathComponent(fileName, isDirectory: false).standardizedFileURL
    guard url.deletingLastPathComponent() == stdDir else { return nil }
    var st = stat()
    guard lstat(url.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return nil }
    let fd = open(url.path, O_RDONLY | O_NOFOLLOW)
    guard fd >= 0 else { return nil }
    defer { close(fd) }
    var fSt = stat()
    guard fstat(fd, &fSt) == 0, (fSt.st_mode & S_IFMT) == S_IFREG,
          fSt.st_dev == st.st_dev, fSt.st_ino == st.st_ino else { return nil }
    let fh = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
    return try? fh.readToEnd()
  }

  nonisolated static func read(_ dir: URL) -> VideoTemplate? {
    readVerifiedRegularFile(named: "template.json", in: dir).flatMap { try? ProjectStore.decoder.decode(VideoTemplate.self, from: $0) }
  }

  /// A template's edit (its footage taken out), nil when it can't be read or isn't a regular file inside `dir`.
  nonisolated static func edit(_ dir: URL) -> [String: Any]? {
    readVerifiedRegularFile(named: "edit.json", in: dir).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
  }

  /// The staging folder's name in the system's temporary directory, where a save builds its template.
  nonisolated static let stagingPrefix = "va-tpl-staging"

  /// The templates folder, made when it isn't there, with the marker that keeps it from being taken for a blank video.
  @discardableResult nonisolated static func prepareRoot(in videos: URL = ProjectLibrary.root) throws -> URL {
    guard let safeRoot = verifiedRoot(in: videos, create: true) else {
      throw CocoaError(.fileWriteNoPermission)
    }
    let top = videos.appendingPathComponent(folderName, isDirectory: true).standardizedFileURL
    var topSt = stat()
    guard lstat(top.path, &topSt) == 0, (topSt.st_mode & S_IFMT) == S_IFDIR else {
      throw CocoaError(.fileWriteNoPermission)
    }
    let marker = top.appendingPathComponent("project.json")
    var markerSt = stat()
    if lstat(marker.path, &markerSt) != 0 {
      var settings = ProjectStore.VideoSettings()
      settings.notes = "VidAgent keeps your templates in this folder."
      let meta = ProjectStore.Meta(title: "Untitled video", created: Date(), updated: Date(), settings: settings)
      try ProjectStore.encoder.encode(meta).write(to: marker, options: .atomic)
    }
    return safeRoot
  }

  // MARK: save, rename, delete

  /// Save as template: `store`'s saved edit with its footage taken out, and copies of what it needs besides (music,
  /// pictures, fonts), its cover and its newest render as the preview. The video itself is only read.
  /// `keep`: clips to carry in the template instead of making slots of them (nil: VideoTemplate.suggestedKeep).
  /// `progress`: 0…1 as its files are copied.
  @discardableResult
  /// `edit`: the edit to make it from, nil for the video's saved one (the editor passes what's on screen, unsaved changes
  /// and all; the video's own files are still only read).
  func save(from store: ProjectStore, title: String? = nil, edit given: [String: Any]? = nil, keep: Set<String>? = nil,
            progress: (@MainActor (Double) -> Void)? = nil) async throws -> TemplateItem {
    let videos = ProjectLibrary.root
    let savedEdit = store.hasEdit ? (try? Data(contentsOf: store.editURL)).flatMap({ try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }) : nil
    guard let edit = given ?? savedEdit else { throw TemplateError.noEdit }
    // made from an edit that isn't the saved one (the editor's, with unsaved changes): the video's renders and cover show
    // the saved one, so neither is used (no preview; the cover a frame of the first clip this edit shows)
    let unsaved = given.map { !Self.sameEdit($0, savedEdit) } ?? false
    progress?(0)
    let files = store.media, clips = store.clips, credits = store.credits
    // what's known of its media: from the analysis, and for what hasn't been read yet, from the file
    var media: [VideoTemplate.SourceMedia] = []
    for c in clips {
      let kind = c.kind
      if let a = store.analysis(for: c.id), a.media.width > 0, a.media.height > 0 {
        let turned = ((a.orientation?.suggestedExtraRotation ?? 0) / 90) % 2 != 0
        media.append(.init(id: c.id, kind: kind, duration: a.duration, width: turned ? a.media.height : a.media.width,
                           height: turned ? a.media.width : a.media.height, credit: credits[c.id]))
      } else {
        let p = kind == .audio ? nil : await Self.probe(files[c.id] ?? c.file)
        media.append(.init(id: c.id, kind: kind, duration: p?.seconds ?? 0, width: Int(p?.size?.width ?? 0), height: Int(p?.size?.height ?? 0), credit: credits[c.id]))
      }
    }
    let named = (title ?? store.title).trimmingCharacters(in: .whitespacesAndNewlines)
    let draft = try VideoTemplate.make(from: edit, media: media, title: named.isEmpty || named == "Untitled video" ? "Untitled template" : String(named.prefix(120)), keep: keep)
    var template = draft.template
    template.source = .init(project: store.name, title: store.title)
    if store.settings.wordCaptions {
      let look = store.settings.captionLook.flatMap { try? JSONEncoder().encode($0) }.flatMap { try? JSONDecoder().decode(JSONValue.self, from: $0) }
      template.captions = .init(style: store.settings.captionStyle, look: look)
    }

    // what to copy, each under the name that gives it the same id in a video filled from it
    struct Copy: Sendable { let from: URL, to: String }
    var copies: [Copy] = []
    for id in draft.carried {
      guard let clip = clips.first(where: { $0.id == id }) else { continue }
      let file = files[id] ?? clip.file                  // (a clip a skill remade plays as its copy)
      let ext = file.pathExtension.isEmpty ? clip.file.pathExtension : file.pathExtension
      let stem = clip.file.deletingPathExtension().lastPathComponent
      let name = "media/" + (ext.isEmpty ? stem : "\(stem).\(ext)")
      copies.append(Copy(from: file, to: name))
      template.media.append(.init(id: id, file: name, kind: clip.kind, credit: credits[id]))
    }
    for font in template.fonts { if let file = MyFonts.file(font) { copies.append(Copy(from: file, to: "fonts/\(file.lastPathComponent)")) } }
    let renders = store.dir.appendingPathComponent("renders")
    if !unsaved, let newest = Exporter.readVersions(renders).first.map({ renders.appendingPathComponent($0.file) }), FileManager.default.fileExists(atPath: newest.path) {
      template.preview = "preview." + (newest.pathExtension.isEmpty ? "mp4" : newest.pathExtension)
      copies.append(Copy(from: newest, to: template.preview!))
    }
    // its picture: the video's cover, else a frame of its first clip, else one of its render
    let firstClip = ((edit["pieces"] as? [[String: Any]])?.first?["clip"] as? String)
    let firstFrame = firstClip.flatMap { id in store.analysis.clips.first(where: { $0.id == id && !$0.thumbnails.isEmpty })?.thumbnails.first }
      .flatMap { ProjectLibrary.verifiedProjectThumbURL($0.file, in: store.dir) }
    let coverFile: URL? = unsaved ? firstFrame
      : VideoCover.picture(store.dir)
        ?? store.analysis.clips.first(where: { $0.kind != .audio && !$0.thumbnails.isEmpty })?.thumbnails.first.flatMap { ProjectLibrary.verifiedProjectThumbURL($0.file, in: store.dir) }
    if let coverFile, FileManager.default.fileExists(atPath: coverFile.path) {
      template.cover = "cover." + (coverFile.pathExtension.isEmpty ? "jpg" : coverFile.pathExtension.lowercased())
      copies.append(Copy(from: coverFile, to: template.cover!))
    }

    // Staged in the app's verified non-symlink temp staging folder (swept by `refresh()`), so the copies never land
    // anywhere else, and moved into place once whole.
    let buildingName = ".saving-\(template.id)-\(UUID().uuidString)"
    working.insert(buildingName)
    var buildingURL: URL?
    defer {
      working.remove(buildingName)
      if let b = buildingURL { try? FileManager.default.removeItem(at: b) }
    }
    let editData = try JSONSerialization.data(withJSONObject: draft.edit, options: [.sortedKeys])
    let count = Double(max(1, copies.count)), plan = copies
    let final: URL
    do {
      guard let building = ProjectLibrary.createTempStagingChild(prefix: Self.stagingPrefix, childName: buildingName) else {
        throw CocoaError(.fileWriteNoPermission)
      }
      buildingURL = building
      let fm = FileManager.default
      try fm.createDirectory(at: building.appendingPathComponent("media"), withIntermediateDirectories: false)
      try fm.createDirectory(at: building.appendingPathComponent("fonts"), withIntermediateDirectories: false)
      try await Task.detached(priority: .userInitiated) {
        let fm = FileManager.default
        for (i, c) in plan.enumerated() {
          try fm.copyItem(at: c.from, to: building.appendingPathComponent(c.to))
          let done = Double(i + 1) / count
          await MainActor.run { progress?(0.95 * done) }
        }
        try editData.write(to: building.appendingPathComponent("edit.json"), options: .atomic)
      }.value
      // (without a picture from the video: a frame of the preview)
      if template.cover == nil, let preview = template.preview,
         let frame = try? await Frames.deliveredStill(AVURLAsset(url: building.appendingPathComponent(preview)), at: min(1, template.duration / 2), maxSide: 1080),
         let jpeg = UIImage(cgImage: frame).jpegData(compressionQuality: 0.85) {
        try jpeg.write(to: building.appendingPathComponent("cover.jpg"), options: .atomic)
        template.cover = "cover.jpg"
      }
      try ProjectStore.encoder.encode(template).write(to: building.appendingPathComponent("template.json"), options: .atomic)
      let templateID = template.id
      final = try ProjectLibrary.trashLock.withLock {
        let root = try Self.prepareRoot(in: videos)
        let dest = root.appendingPathComponent(templateID, isDirectory: true)
        try FileManager.default.moveItem(at: building, to: dest)
        return dest
      }
    } catch {
      if let b = buildingURL { try? FileManager.default.removeItem(at: b) }   // (only what this call began writing)
      throw TemplateError.couldntSave(error.localizedDescription)
    }
    progress?(1)
    refresh()
    return TemplateItem(template: template, dir: final)
  }

  /// A template's new title. False when it isn't there, or the title is empty or the same.
  @discardableResult
  /// Whether two edits are the same, leaving out the cover (the editor's live edit has none).
  nonisolated static func sameEdit(_ a: [String: Any], _ b: [String: Any]?) -> Bool {
    guard var b else { return false }
    var a = a
    a["cover"] = nil; b["cover"] = nil
    let da = try? JSONSerialization.data(withJSONObject: a, options: [.sortedKeys]), db = try? JSONSerialization.data(withJSONObject: b, options: [.sortedKeys])
    return da != nil && da == db
  }

  func rename(_ id: String, to raw: String) -> Bool {
    let title = String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
    guard !title.isEmpty,
          let dir = Self.verifiedTemplateDir(id),
          var t = Self.read(dir),
          t.title != title else { return false }
    let metaURL = dir.appendingPathComponent("template.json")
    var metaSt = stat()
    guard lstat(metaURL.path, &metaSt) == 0, (metaSt.st_mode & S_IFMT) == S_IFREG else { return false }
    t.title = title; t.updated = Date()
    guard let data = try? ProjectStore.encoder.encode(t), (try? data.write(to: metaURL, options: .atomic)) != nil else { return false }
    refresh()
    return true
  }

  /// Deletes a template: its own folder and nothing else (the video it was saved from and the videos made with it
  /// stay). Only a folder inside the verified non-symlink Templates folder holding a template under its
  /// own id is ever removed.
  @discardableResult
  func delete(_ id: String) -> Bool {
    guard let dir = Self.verifiedTemplateDir(id) else { return false }
    let gone = (try? FileManager.default.removeItem(at: dir)) != nil
    refresh()
    return gone
  }

  // MARK: picking

  /// Whether a picked video or photo can fill a slot: a photo always, a video when it's as long as the slot's footage.
  nonisolated static func fits(_ info: TemplateMediaInfo, _ slot: VideoTemplate.Slot) -> Bool { info.photo || slot.fits(videoSeconds: info.seconds) }

  /// What's known of something picked before it's brought in (nil when it can't be read: Apple's picker hands over
  /// nothing until its file is loaded).
  func info(_ media: TemplateMedia) async -> TemplateMediaInfo? {
    switch media {
    case .clip(let project, let id):
      guard let store = Self.project(project), let clip = store.clips.first(where: { $0.id == id }), clip.kind != .audio else { return nil }
      if clip.kind == .photo { return .init(photo: true, seconds: 0) }
      if let a = store.analysis(for: id), a.duration > 0 { return .init(photo: false, seconds: a.duration) }
      return await Self.probe(clip.file).map { .init(photo: $0.photo, seconds: $0.seconds) }
    case .file(let url):
      guard MediaKind.of(url) != .audio else { return nil }
      return await Self.probe(url).map { .init(photo: $0.photo, seconds: $0.seconds) }
    case .asset(let asset):
      switch asset.mediaType {
      case .image: return .init(photo: true, seconds: 0)
      case .video: return .init(photo: false, seconds: asset.duration)
      default: return nil
      }
    case .picked: return nil
    }
  }

  /// Best moments: a pick for each slot from what the person chose, in order (fewer than the slots: they go round again,
  /// one clip filling several), each video starting where VideoTemplate.suggest puts it: from the analysis this device
  /// already has of a clip that's in one of the person's videos, else with its part in the clip's middle. Nothing is
  /// analysed here and nothing is sent anywhere.
  func suggestPicks(for id: String, media: [TemplateMedia]) async -> [TemplatePick] {
    guard let item = item(id), !media.isEmpty else { return [] }
    var known: [TemplateMedia: VideoTemplate.Candidate] = [:]
    for (k, m) in Array(Set(media)).enumerated() {
      let i = await info(m)
      var analysis: ClipAnalysis?
      if case .clip(let project, let clip) = m { analysis = Self.project(project)?.analysis(for: clip) }
      known[m] = .init(id: "m\(k)", photo: i?.photo ?? false, duration: i?.seconds ?? 0, analysis: analysis)
    }
    let filling = item.slots.enumerated().map { (slot: $0.element, clip: known[media[$0.offset % media.count]]!) }
    let moments = VideoTemplate.suggest(filling)
    return item.slots.enumerated().map { k, slot in
      TemplatePick(slot: slot.number, media: media[k % media.count], start: moments[k].start)
    }
  }

  // MARK: fill

  /// A template filled: a new, ordinary video named after it, with its own copies of the template's music and pictures
  /// and each pick brought in the way Add media brings anything in. Returns the new video's name (open it with
  /// ProjectLibrary.open). Every slot needs a pick; one clip may fill several; a photo fills any slot; a video shorter
  /// than its slot is refused (VideoTemplate.Failure.tooShort) before anything is made.
  func fill(_ id: String, picks: [TemplatePick], title: String? = nil, progress: (@MainActor (Double) -> Void)? = nil) async throws -> String {
    try await fillVideo(id, picks: picks, title: title, progress: progress).name
  }

  /// `fill`, handing back the new video itself.
  func fillVideo(_ id: String, picks: [TemplatePick], title: String? = nil,
                 progress: (@MainActor (Double) -> Void)? = nil) async throws -> ProjectStore {
    let videos = ProjectLibrary.root
    let (item, edit) = try load(id, in: videos)
    let name = ProjectLibrary.newProjectName()
    guard !ProjectLibrary.names().contains(name) else { throw TemplateError.couldntSave("A video of that name is already there.") }
    guard let final = ProjectLibrary.immediateProjectDirectory(named: name, in: videos) else {
      throw TemplateError.couldntSave("Invalid video name.")
    }
    let staging: URL
    do {
      let templateRoot = try Self.prepareRoot(in: videos)
      let dir = templateRoot.appendingPathComponent(".filling-\(name)-\(UUID().uuidString.prefix(8))", isDirectory: true)
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
      staging = dir
    } catch { throw TemplateError.couldntSave(error.localizedDescription) }
    working.insert(staging.lastPathComponent)
    defer { working.remove(staging.lastPathComponent) }
    var filled: [String: Any] = [:]
    do {
      try await check(picks, for: item)
      progress?(0)
      // made beside the templates, where no list of videos looks, and moved into place once it's whole
      let store = ProjectStore(staging: name, in: staging)
      let named = (title ?? item.title).trimmingCharacters(in: .whitespacesAndNewlines)
      store.title = named.isEmpty ? "Untitled video" : String(named.prefix(120))
      Self.dress(store, as: item.template)
      store.saveMeta()
      filled = try await bring(item, edit, picks, into: store, progress: progress)
      try ProjectLibrary.trashLock.withLock {
        try FileManager.default.moveItem(at: staging, to: final)
      }
    } catch {
      try? FileManager.default.removeItem(at: staging)    // (only what this call made)
      throw error
    }
    // in place: an ordinary video from here on (its edit saved, its clips read). Its folder is `final`: the app's live
    // copy only when that's the same folder
    let live = ProjectLibrary.live?.store(name)
    let store = live.flatMap { $0.dir.standardizedFileURL.path == final.standardizedFileURL.path ? $0 : nil } ?? ProjectStore(name: name, in: videos)
    do { try store.saveEditChecked(filled, render: false) }
    catch {
      try? FileManager.default.removeItem(at: final)
      throw TemplateError.couldntSave(error.localizedDescription)
    }
    progress?(1)
    ProjectLibrary.live?.refresh()
    NotificationCenter.default.post(name: .projectsChanged, object: nil)
    return store
  }

  /// Insert's first half (TimelineEditorModel.insertTemplate): the template filled with the picks, which are brought
  /// into `store` (the open video) with the template's music and pictures. `added`: the clips it brought in, which the
  /// caller takes out again with `discard` if it doesn't use them. Whenever it stops, it takes out what it brought in,
  /// and only that.
  func prepareInsert(_ id: String, picks: [TemplatePick], into store: ProjectStore,
                     progress: (@MainActor (Double) -> Void)? = nil) async throws -> (edit: [String: Any], added: Set<String>) {
    let videos = store.dir.deletingLastPathComponent()
    let (item, edit) = try load(id, in: videos)
    try await check(picks, for: item)
    // exactly the clips this insert's own imports made: never one that was there, nor one something else adds to the
    // video while it waits (the AI beside it, a drop), which a "clips after minus clips before" would take too
    let imports = Imports(already: Set(store.clips.map(\.id)))
    do {
      let filled = try await bring(item, edit, picks, into: store, imports: imports, progress: progress)
      return (filled, imports.made)
    } catch {
      discard(imports.made, from: store)
      throw error
    }
  }

  /// The clips one call's own imports made in a video (`bring`): each id an import of its handed back, less those the
  /// video already had.
  final class Imports {
    let already: Set<String>
    private(set) var made: Set<String> = []
    init(already: Set<String>) { self.already = already }
    func note(_ clip: ImportedClip?) { if let id = clip?.id, !already.contains(id) { made.insert(id) } }
  }

  /// The clips an insert brought into `store` and didn't use, taken out again (its own copies: nothing else).
  func discard(_ added: Set<String>, from store: ProjectStore) {
    for id in added.sorted() { store.removeClip(id, allowWhileEditorOpen: true) }
  }

  /// The template and its edit, or why it can't be used. Revalidates own-template directory confinement and reads
  /// `edit.json` without following symlinks at use time.
  func load(_ id: String, in videos: URL = ProjectLibrary.root) throws -> (TemplateItem, [String: Any]) {
    guard let safeDir = Self.verifiedTemplateDir(id, in: videos),
          let t = Self.read(safeDir),
          t.id == id else { throw TemplateError.notFound }
    let resolved = TemplateItem(template: t, dir: safeDir)
    guard resolved.template.readable else { throw TemplateError.newer }
    guard let edit = Self.edit(resolved.dir) else { throw VideoTemplate.Failure.unreadable }
    return (resolved, edit)
  }

  /// Every slot has a pick, and no video picked is known to be too short for its slot.
  func check(_ picks: [TemplatePick], for item: TemplateItem) async throws {
    for slot in item.slots {
      guard let pick = picks.first(where: { $0.slot == slot.number }) else { throw VideoTemplate.Failure.missing(slot: slot.number) }
      if let i = await info(pick.media), !i.photo, !slot.fits(videoSeconds: i.seconds) {
        throw VideoTemplate.Failure.tooShort(slot: slot.number, needs: slot.footage, has: i.seconds)
      }
    }
  }

  /// The new video's size and captions, as the template's.
  static func dress(_ store: ProjectStore, as t: VideoTemplate) {
    let sizes = ["9:16": (1080, 1920), "4:5": (1080, 1350), "1:1": (1080, 1080), "16:9": (1920, 1080)]
    if let ratio = sizes.first(where: { $0.value == (t.width, t.height) })?.key { store.settings.ratio = ratio }
    else { store.settings.ratio = "custom"; store.settings.customWidth = t.width; store.settings.customHeight = t.height }
    store.settings.shapePicked = true
    if let c = t.captions {
      store.settings.wordCaptions = true
      store.settings.pickCaptionStyle(c.style)
      store.settings.captionLook = c.look.flatMap { try? JSONEncoder().encode($0) }.flatMap { try? JSONDecoder().decode(CaptionLook.self, from: $0) }
    } else { store.settings.wordCaptions = false }
  }

  /// The template's own media and the picks brought into `store`, and the template's edit filled with them, naming
  /// each by the id it has there.
  /// `imports`: where each import's own clip is noted, as it's made (an insert takes exactly those out again if it stops).
  func bring(_ item: TemplateItem, _ edit: [String: Any], _ picks: [TemplatePick], into store: ProjectStore,
             imports: Imports? = nil, progress: (@MainActor (Double) -> Void)? = nil) async throws -> [String: Any] {
    var edit = edit
    // its music and pictures first, each under its own name: in a new video that's the id the edit names it by; in a
    // video that already has one of that name it gets another, and the edit follows
    var renamed: [String: String] = [:]
    for m in item.template.media {
      guard let file = VideoTemplate.file(m.file, in: item.dir), FileManager.default.fileExists(atPath: file.path) else { continue }
      let added = store.importFile(file)
      imports?.note(added)
      guard let added else { continue }
      if added.id != m.id { renamed[m.id] = added.id }
      if let credit = m.credit { store.credits[added.id] = credit }
    }
    if item.template.media.contains(where: { $0.credit != nil }) { store.saveMeta() }
    if !renamed.isEmpty { edit = VideoTemplate.renamed(edit, renamed) }
    // the person's own fonts it uses, where this device doesn't have them
    for font in item.template.fonts where !font.contains("/") && MyFonts.file(font) == nil {
      for ext in ["ttf", "otf"] {
        guard let file = VideoTemplate.file("fonts/\(font).\(ext)", in: item.dir) else { continue }
        if FileManager.default.fileExists(atPath: file.path) { _ = try? MyFonts.shared.add(file); break }
      }
    }
    // each thing picked once, however many slots it fills
    var brought: [TemplateMedia: (clip: ImportedClip, probe: Probe)] = [:]
    let wanted = picks.filter { p in item.slots.contains { $0.number == p.slot } }
    let distinct = Array(Set(wanted.map(\.media))), count = Double(max(1, distinct.count))
    for (k, m) in distinct.enumerated() {
      let slot = wanted.first { $0.media == m }?.slot ?? 0
      let got = await bringIn(m, to: store)
      imports?.note(got)                                 // (noted before it's checked: one that can't be used is still this call's)
      guard let clip = got, clip.kind != .audio, let probe = await Self.probe(clip.file) else { throw TemplateError.importFailed(slot: slot) }
      brought[m] = (clip, probe)
      progress?(0.95 * Double(k + 1) / count)
    }
    // where each starts: as picked, else its suggested moment
    var suggested: [Int: Double] = [:]
    if wanted.contains(where: { $0.start == nil }) {
      let filling = item.slots.compactMap { s -> (slot: VideoTemplate.Slot, clip: VideoTemplate.Candidate)? in
        guard let p = wanted.first(where: { $0.slot == s.number }), let b = brought[p.media] else { return nil }
        var analysis = store.analysis(for: b.clip.id)
        if analysis == nil, case .clip(let project, let clip) = p.media { analysis = Self.project(project)?.analysis(for: clip) }
        return (s, .init(id: b.clip.id, photo: b.probe.photo, duration: b.probe.seconds, analysis: analysis))
      }
      for m in VideoTemplate.suggest(filling) { suggested[m.slot] = m.start }
    }
    let fills = wanted.compactMap { p -> VideoTemplate.Fill? in
      guard let b = brought[p.media] else { return nil }
      return .init(slot: p.slot, clip: b.clip.id, photo: b.probe.photo, start: p.start ?? suggested[p.slot] ?? 0, duration: b.probe.seconds,
                   width: Int(b.probe.size?.width ?? 0), height: Int(b.probe.size?.height ?? 0))
    }
    return try item.template.fill(edit, with: fills)
  }

  /// One pick in `store`'s media: there already, or brought in as Add media brings it.
  private func bringIn(_ media: TemplateMedia, to store: ProjectStore) async -> ImportedClip? {
    switch media {
    case .clip(let project, let id):
      if project == store.name { return store.clips.first { $0.id == id } }
      guard let file = Self.project(project)?.clips.first(where: { $0.id == id })?.file else { return nil }
      return store.importFile(file)
    case .file(let url): return store.importFile(url)
    case .asset(let asset): return await store.importAsset(asset)
    case .picked(let item): return await store.importMovie(item)
    }
  }

  /// One of the person's videos by name, to read its media from: the app's one live copy of it (the open one, or the
  /// one its page holds), so a clip added since is there. Nil when there's no such video.
  static func project(_ name: String) -> ProjectStore? {
    guard ProjectLibrary.names().contains(name) else { return nil }
    return ProjectLibrary.live?.store(name) ?? ProjectStore(name: name)
  }

  /// What a file is, read from the file itself: a photo or a video, how long, and its picture's size the right way up.
  struct Probe: Equatable { var photo: Bool; var seconds: Double; var size: CGSize? }
  nonisolated static func probe(_ url: URL) async -> Probe? {
    switch MediaKind.of(url) {
    case .audio: return nil
    case .photo: return Probe(photo: true, seconds: 0, size: PhotoLoader.size(url))
    case .video:
      let asset = AVURLAsset(url: url)
      guard let seconds = try? await asset.load(.duration).seconds, seconds.isFinite, seconds > 0 else { return nil }
      var size: CGSize?
      if let track = try? await asset.loadTracks(withMediaType: .video).first, let (n, xf) = try? await track.load(.naturalSize, .preferredTransform) {
        let r = CGRect(origin: .zero, size: n).applying(xf)
        size = CGSize(width: abs(r.width).rounded(), height: abs(r.height).rounded())
      }
      return Probe(photo: false, seconds: seconds, size: size)
    }
  }
}
