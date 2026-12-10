// Final export: saves a video file to Downloads, or adds it to Photos.
import Foundation
import UIKit
import AVFoundation
import CryptoKit
import Photos
import Observation
import VideoAgentCore

struct RenderSummary { var seconds: Double; var lufs: Double; var renderSeconds: Double; var detail: String; var truePeak: Double? = nil }
struct VideoExportResult { var report: RenderSummary; var savedDescription: String }

/// One finished render of an edit, kept so the Simple screen can list every version.
struct RenderVersion: Codable, Identifiable, Equatable {
  var file: String                      // in renders/
  var created: Date
  var seconds: Double
  var withGraphics: Bool
  var editHash: String
  var quality: String?                   // ProjectStore.Quality at render time
  var label: String?                     // a named alternative (render_versions), e.g. "Oval highlights"
  var number: Int?                       // "Version 11": fixed for good, even after older versions are deleted
  var summary: String?                   // what changed from the version before
  var lufs: Double?                      // its loudness, for an export that reuses it
  var truePeak: Double?                  // its true peak (dBTP), where its edit set a loudness (audio.loudness)
  var id: String { file }
}

@MainActor @Observable
final class Exporter {
  /// Parallel chunk workers: scales with the Mac's core count, from 2 up to 4.
  static var preferredWorkers: Int {
    // Cap parallel chunk renderers at 4 on Mac to keep peak export memory (each worker holds its own Renderer,
    // AVAssetReaders, ChunkEncoder, and Metal CIContext) well below multi-GB spikes.
    return min(4, max(2, ProcessInfo.processInfo.activeProcessorCount / 4))
  }

  /// Chunked render of the current edit (VideoAgentCore ChunkedRender): unchanged chunks are reused, missing ones
  /// render in parallel across `preferredWorkers`. With a graphics page and the app on screen, each worker gets its own
  /// HyperFrames pump; otherwise the page is skipped (or, with requireGraphics, it's an error).
  /// Cancelling the calling task stops the render, its graphics captures included.
  /// `settings`: the project's settings as they were when the render's stamp was made (a change in the export settings
  /// while it renders makes the next render, not half of this one).
  /// `saving`: the person is saving the video (Export): a lack of room is refused in words; any other render that
  /// hasn't the room just doesn't start (NoRoom).
  /// `reportsEdit`: this render is of the project's edit as it is (renderVersion), so its progress, its failure and its
  /// success are the edit's (RenderRun: renders/render-status.json, render-error.json).
  /// Any other render (an alternative's, a range saved, a benchmark) leaves them alone: an option that renders says
  /// nothing about whether edit.json does.
  func renderChunked(_ store: ProjectStore, to url: URL, requireGraphics: Bool, pause: Double, document: EditDocument? = nil,
                     settings: ProjectStore.VideoSettings? = nil, saving: Bool = false, trackRangeProgress: Bool = false,
                     cancellable: Bool = false, reportsEdit: Bool = false) async throws -> (RenderSummary, Bool) {
    let settings = settings ?? store.settings
    // what a tool outside the app reads while it goes and after (RenderReports, RenderFailure): renders/render-status.json,
    // renders/render-error.json, and a line in the system log
    let run = reportsEdit ? RenderRun(project: store.dir) : nil
    if reportsEdit {
      let (projectName, fileName) = (store.dir.lastPathComponent, url.lastPathComponent)
      RenderRun.log.info("render started: \(projectName, privacy: .public) → \(fileName, privacy: .public)")
    }
    do {
      // Background version renders keep going after the calling view closes; Mac Finder Export (`cancellable: true`)
      // propagates cancellation directly so the progress chip's Cancel stops rendering immediately.
      let result: (RenderSummary, Bool)
      if cancellable {
        result = try await renderChunkedBody(store, to: url, requireGraphics: requireGraphics, pause: pause, document: document, settings: settings, saving: saving, trackRangeProgress: trackRangeProgress, run: run)
      } else {
        result = try await Task { try await self.renderChunkedBody(store, to: url, requireGraphics: requireGraphics, pause: pause, document: document, settings: settings, saving: saving, trackRangeProgress: trackRangeProgress, run: run) }.value
      }
      run?.done(file: url)
      return result
    } catch {
      run?.ended(error)
      throw error
    }
  }
  private func renderChunkedBody(_ store: ProjectStore, to url: URL, requireGraphics: Bool, pause: Double, document: EditDocument?, settings: ProjectStore.VideoSettings,
                                 saving: Bool, trackRangeProgress: Bool = false,
                                 run: RenderRun? = nil) async throws -> (RenderSummary, Bool) {
    var doc = try document ?? store.editDocument()
    // the export settings (TimelineExportSettings.swift): scaled to their resolution; at their frame rate when one was
    // chosen (the footage sampled at the middle of each output frame: frames repeat above its own rate and drop below
    // it); at their bitrate when one was chosen. Unchosen, the edit's own rate and the bitrate every render has always
    // had, so the chunks of a project nobody touched keep their keys.
    let export = settings.export(format: doc.format)
    if export.fpsChosen { doc.format.fps = export.fps }
    // the encoder asked first, off the main thread; its "no" never stops the render (only explains a failure)
    let probe = (export.width, export.height, export.fps, export.videoBitsPerSecond)
    let verdict = await Task.detached { ExportSettings.encoderVerdict(width: probe.0, height: probe.1, fps: probe.2, bitsPerSecond: probe.3) }.value
    UIApplication.shared.isIdleTimerDisabled = true   // no auto-lock mid-render
    defer { UIApplication.shared.isIdleTimerDisabled = false }
    // a text in a Google font the download hasn't reached yet: its files first, so it's drawn in it; one still missing
    // is drawn in the default font, and the render's document says so (its chunks are kept under that, not the font's)
    for name in Self.missingTextFonts(doc) { _ = await FontDownloads.fetchText(name) }
    for i in doc.texts.indices {
      // (a word's own too, so its chunks are kept under the default font, not under the one it'll be drawn in once it's here)
      if var type = doc.texts[i].typography, type.runs?.contains(where: { $0.font.map(Self.fontMissing) ?? false }) == true {
        type.runs = type.runs?.map { r in var r = r; if r.font.map(Self.fontMissing) ?? false { r.font = nil }; return r }
        doc.texts[i].typography = type
      }
      guard let name = doc.texts[i].font, Self.fontMissing(name) else { continue }
      doc.texts[i].font = nil
    }
    for (clip, strength) in store.voiceEnhancement where store.media[clip] != nil { doc.audio.voiceEnhance[clip] = strength }
    // the project's loudness target where the edit sets none (as renderEditData puts it in the edit the stamp is made from)
    if doc.audio.loudness == nil, let target = settings.loudnessTarget { doc.audio.loudness = .init(target: target) }
    // each sticker on the video fetched first, so the render has its picture (a text's fonts are the same)
    let media = await VideoCover.withStickers(doc, store.media)
    // output scale: the chosen resolution over the edit's short side (a custom size renders as is)
    let k = export.scale
    var pumps: [HFFramePump] = []
    var graphicHost: GraphicClipsHost? = nil
    let motion = try MotionPump.useForRendering(doc, requireGraphics: requireGraphics)  // motion items, or the legacy page
    let hasHTMLGraphics = doc.graphicClips.contains { $0.valid && $0.disabled != true && $0.isHTML }
    if motion || doc.graphics?.html != nil || hasHTMLGraphics {
      // pages draw at 1.25× and are scaled down; above 1080p capture at the output size so titles stay sharp
      let cs = k > 1 ? k / 1.25 : 1
      if !Platform.canDrawGraphics {
        if requireGraphics { throw RenderErrorText("This edit has graphics. " + Platform.offScreenHint) }
      } else {
        if hasHTMLGraphics {
          graphicHost = GraphicClipsHost(doc: doc, media: media, captureScale: cs, pause: pause)
        }
        if motion {
          let n = max(2, MotionPump.workers() / 2)        // the device's share of web views, split between the workers
          async let a = MotionPump.make(doc: doc, media: media, views: n, captureScale: cs, pause: pause)
          async let b = MotionPump.make(doc: doc, media: media, views: n, captureScale: cs, pause: pause)
          pumps = try await [a, b]
          HFFramePump.share(pumps)                        // the workers' views help whichever worker needs them
          HFFramePump.share(pumps.compactMap(\.companion))
          HFFramePump.share(pumps.compactMap(\.difference))
          HFFramePump.share(pumps.compactMap(\.captions))
          HFFramePump.share(pumps.compactMap(\.captionsDifference))
        } else if let page = doc.graphics?.html {
          let pages = HFPages.split(page)
          async let a = HFFramePump.make(html: pages.front, doc: doc, media: media, views: 2, captureScale: cs, pause: pause)
          async let b = HFFramePump.make(html: pages.front, doc: doc, media: media, views: 2, captureScale: cs, pause: pause)
          pumps = try await [a, b]
          if let behind = pages.behind {                 // text behind the person: its own capture, one per worker
            for p in pumps { p.companion = try await HFFramePump.make(html: behind, doc: doc, media: media, views: 1, captureScale: cs, pause: pause) }
          }
          HFFramePump.share(pumps)
          HFFramePump.share(pumps.compactMap(\.companion))
        }
      }
    }
    defer { pumps.forEach { $0.remove() }; graphicHost?.remove() }
    try Task.checkCancellation()
    // the chunks' graphics key: the legacy page's fingerprints, or the motion items' plan signatures (no timeline time
    // in them, so a chunk whose graphics didn't change is reused even after a re-cut elsewhere)
    let pageHash = String((doc.graphics?.html ?? "").hashValue, radix: 36)
    var gkeys = pumps.first?.frameKeys(pageHash: pageHash) ?? []
    if let bk = pumps.first?.companion?.frameKeys(pageHash: pageHash + "b") { gkeys = zip(gkeys, bk).map { $0 + "|b:" + $1 } }
    if let dk = pumps.first?.difference?.frameKeys(pageHash: pageHash + "d") { gkeys = zip(gkeys, dk).map { $0 + "|d:" + $1 } }
    if let ck = pumps.first?.captions?.frameKeys(pageHash: pageHash + "c") { gkeys = zip(gkeys, ck).map { $0 + "|c:" + $1 } }
    if let cdk = pumps.first?.captionsDifference?.frameKeys(pageHash: pageHash + "cd") { gkeys = zip(gkeys, cdk).map { $0 + "|cd:" + $1 } }
    let ps = pumps, behinds = pumps.map(\.companion), differences = pumps.map(\.difference)
    let captionPumps = pumps.map(\.captions), captionDiffs = pumps.map(\.captionsDifference)
    let chunkDir = store.dir.appendingPathComponent("renders/chunks")
    progress = 0
    if trackRangeProgress { rangeProgress = 0 }
    let showProgress: @Sendable (Double) -> Void = { p in
      run?.progress.update(p)
      Task { @MainActor in
        self.progress = p
        self.activeRenderProject = store.name
        if trackRangeProgress { self.rangeProgress = p }
      }
    }
    // room for what's left to render (its chunks) and the joined file, checked once the chunks already made are known
    let folder = store.dir, total = doc.duration, bps = export.videoBitsPerSecond
    let room: (Double) throws -> Void = { missing in
      // (a Save also copies the finished file into Downloads: another one its size)
      let copy = saving ? ExportSettings.estimatedBytes(seconds: total, bitsPerSecond: bps) : 0
      let need = ExportSettings.spaceNeeded(missingSeconds: missing, totalSeconds: total, bitsPerSecond: bps) + copy
      if let free = Self.freeSpace(folder), free < need { throw NoRoom(need: need, free: free) }
    }
    let workerCount = Self.preferredWorkers
    let priority: TaskPriority = .userInitiated
    // a cancelled render's frame waits end at once (HFFramePump.remove), so it can't hang holding the render lock
    let rep: ChunkedReport
    do {
    rep = try await withTaskCancellationHandler { try await Renderer.offMain(priority: priority) {
      try await ChunkedRender.render(doc, media: media, to: url, chunkDir: chunkDir, scale: k, videoBitrate: export.renderBitrate,
                                     evenSize: !settings.isCustom, hdr: settings.savesHDR, constantBitrate: export.constantBitrate, workers: workerCount,
                                     graphicsKey: { f in gkeys.isEmpty ? "" : (f < gkeys.count ? gkeys[f] : "end") },
                                     graphicsKeysIncludeMedia: !ps.isEmpty,
                                     overlayFor: { w in
                                       guard !ps.isEmpty else { return nil }
                                       let p = ps[w % ps.count]
                                       return { t in try await p.frame(at: t) }
                                     },
                                     overlayBehindFor: { w in
                                       guard !behinds.isEmpty, let b = behinds[w % behinds.count] else { return nil }
                                       return { t in try await b.frame(at: t) }
                                     },
                                     overlayDifferenceFor: { w in
                                       guard !differences.isEmpty, let d = differences[w % differences.count] else { return nil }
                                       return { t in try await d.frame(at: t) }
                                     },
                                     captionsOverlayFor: { w in
                                       guard !captionPumps.isEmpty, let c = captionPumps[w % captionPumps.count] else { return nil }
                                       return { t in try await c.frame(at: t) }
                                     },
                                     captionsDifferenceFor: { w in
                                       guard !captionDiffs.isEmpty, let cd = captionDiffs[w % captionDiffs.count] else { return nil }
                                       return { t in try await cd.frame(at: t) }
                                     },
                                     graphicClipFrameFor: { _ in
                                       guard let host = graphicHost else { return nil }
                                       return { idx, localT in try await host.frame(index: idx, localTime: localT) }
                                     },
                                     beforeRendering: room,
                                     onFailure: run.map { r -> @Sendable (RenderFailure) -> Void in { r.failed($0) } },
                                     progress: showProgress)
    } } onCancel: { Task { @MainActor in ps.forEach { $0.remove() }; graphicHost?.remove() } }
    } catch let e as NoRoom {
      throw saving ? RenderErrorText(e.message) : e          // a background render that can't fit just doesn't start
    } catch {
      // (a render that stops leaves no part of its file: Renderer and ChunkedRender remove theirs)
      if ExportSettings.isOutOfSpace(error) {
        throw RenderErrorText("There wasn't room to finish saving this video. Free up some space, or lower the bitrate or resolution in the export settings, and try again.")
      }
      if verdict == .refused, !(error is CancellationError) {
        throw RenderErrorText(Self.encoderRefusal(export))
      }
      throw error
    }
    var stats = pumps.map { "\($0.stats)" }.joined(separator: " + ")
    if FrameCache.checking && !pumps.isEmpty {        // -frameCacheCheck: what the cache served against fresh drawings
      let check = FrameCache.checkReport(pumps.flatMap(\.caches))
      FileHandle.standardError.write("[frame cache check] render: \(check)\n".data(using: .utf8)!)
      stats += " · " + check
    }
    let summary = RenderSummary(seconds: rep.seconds, lufs: rep.lufs, renderSeconds: rep.renderSeconds,
                                detail: "chunks \(rep.rendered) rendered / \(rep.reused) reused · stages \(rep.stageSeconds)" + (stats.isEmpty ? "" : " · graphics \(stats)"),
                                truePeak: rep.truePeak)
    let graphicsOk = (!hasHTMLGraphics || graphicHost != nil) && ((doc.graphics == nil && doc.motion == nil) || !pumps.isEmpty)
    return (summary, graphicsOk)
  }

  static let shared = Exporter()
  var progress: Double?
  /// Which project owns the active render progress so other projects never show foreign progress bars.
  var activeRenderProject: String?
  @ObservationIgnored private var activeRenderTasks: [String: Task<Void, Never>] = [:]
  /// Project-scoped export progress (nil when another project is rendering).
  func progress(for project: String) -> Double? {
    guard let p = progress else { return nil }
    return (activeRenderProject == nil || activeRenderProject == project) ? p : nil
  }
  /// How far the Mac's Save MP4… / Export Range… file is; nil until its own render starts and after it ends. Its chip
  /// reads this, not `progress`, which whatever render holds the lock sets.
  var rangeProgress: Double?
  var last: RenderSummary?
  var latest: URL?                       // newest full render of the current edit, for the in-app player
  var versions: [RenderVersion] = []     // every kept render of this project on this device, newest first
  /// Monotonic version counter bumped on every project's version-list update so multi-window Mac views stay fresh.
  var versionsRevision: Int = 0

  /// Verifies the entire path from the owning project directory down to `renders/` with zero symlink traversal,
  /// ensuring reads, writes, and retention deletes can never escape the verified project folder.
  nonisolated static func verifiedRendersDirectory(_ renders: URL, requireExists: Bool = false) -> URL? {
    let stdRenders = renders.standardizedFileURL
    guard stdRenders.lastPathComponent == "renders" else { return nil }
    let projectDir = stdRenders.deletingLastPathComponent().standardizedFileURL
    var pSt = stat()
    guard lstat(projectDir.path, &pSt) == 0, (pSt.st_mode & S_IFMT) == S_IFDIR else { return nil }
    let realProject = projectDir.resolvingSymlinksInPath().standardizedFileURL
    let stdBase = ProjectLibrary.base.standardizedFileURL
    let realBase = stdBase.resolvingSymlinksInPath().standardizedFileURL
    if projectDir.path.hasPrefix(stdBase.path + "/") || realProject.path.hasPrefix(realBase.path + "/") {
      guard realProject.path.hasPrefix(realBase.path + "/") else { return nil }
      // Reject any symlink component between `ProjectLibrary.base` and `projectDir`.
      let rel = String(projectDir.path.dropFirst(stdBase.path.count + 1))
      var cur = stdBase
      for comp in rel.split(separator: "/") {
        cur = cur.appendingPathComponent(String(comp))
        var cSt = stat()
        guard lstat(cur.path, &cSt) == 0, (cSt.st_mode & S_IFMT) == S_IFDIR else { return nil }
      }
    }
    var rSt = stat()
    if lstat(stdRenders.path, &rSt) == 0 {
      guard (rSt.st_mode & S_IFMT) == S_IFDIR else { return nil }
      let realRenders = stdRenders.resolvingSymlinksInPath().standardizedFileURL
      let expected = realProject.appendingPathComponent("renders").standardizedFileURL
      guard realRenders == expected else { return nil }
      return realRenders
    }
    guard !requireExists else { return nil }
    return realProject.appendingPathComponent("renders").standardizedFileURL
  }

  /// Resolves a direct child file inside a verified `renders/` directory (`versions.json`, `v<n>.edit.json`, MP4s),
  /// rejecting path traversal, dot-files, symlinked `renders/` directories, and symlinked target files at every read, write, and delete.
  nonisolated static func safeVersionFileURL(_ file: String, in renders: URL) -> URL? {
    guard !file.isEmpty,
          file != ".",
          file != "..",
          !file.hasPrefix("."),
          !file.contains("/"),
          !file.contains("\\"),
          !file.contains(":"),
          !file.contains("\0") else {
      return nil
    }
    guard let realRenders = verifiedRendersDirectory(renders) else { return nil }
    let candidate = realRenders.appendingPathComponent(file).standardizedFileURL
    guard candidate.deletingLastPathComponent() == realRenders else { return nil }
    var st = stat()
    if lstat(candidate.path, &st) == 0 {
      guard (st.st_mode & S_IFMT) == S_IFREG else { return nil }
      let realCandidate = candidate.resolvingSymlinksInPath().standardizedFileURL
      guard realCandidate.deletingLastPathComponent() == realRenders else { return nil }
    }
    return candidate
  }

  /// Versions of `store` whose rendered MP4 exists on disk inside `store`'s own `renders/` folder, from its own
  /// `renders/versions.json`, so multiple open Mac windows never display or export another window's versions.
  func localVersions(for store: ProjectStore) -> [RenderVersion] {
    _ = versionsRevision
    let r = store.dir.appendingPathComponent("renders")
    if versionsStore?.name == store.name, versionsDir?.standardizedFileURL == r.standardizedFileURL { return versions }
    let fm = FileManager.default
    return Self.readVersions(r).filter {
      guard let url = Self.safeVersionFileURL($0.file, in: r) else { return false }
      return fm.fileExists(atPath: url.path)
    }
  }

  /// Resolves the rendered MP4 URL strictly inside `store`'s own `renders/` directory.
  func url(of v: RenderVersion, in store: ProjectStore) -> URL {
    let renders = store.dir.appendingPathComponent("renders")
    return Self.safeVersionFileURL(v.file, in: renders) ?? renders.appendingPathComponent(".invalid-version")
  }
  @ObservationIgnored private var versionsDir: URL?
  static let keepVersions = 10

  /// Loads the project's version list (renders/versions.json); called when a project opens.
  func loadVersions(_ store: ProjectStore) {
    versionsStore = store
    let r = store.dir.appendingPathComponent("renders")
    versionsDir = r
    var list = Self.readVersions(r)
    // versions from before numbers were kept: number them oldest first, once
    if list.contains(where: { $0.number == nil }) {
      var n = list.compactMap(\.number).max() ?? 0
      for i in list.indices.reversed() where list[i].number == nil { n += 1; list[i].number = n }
      if let dst = Self.safeVersionFileURL("versions.json", in: r),
         let d = try? ProjectStore.encoder.encode(list) { try? d.write(to: dst, options: .atomic) }
      Self.setNext(n + 1, renders: r)
    }
    setVersions(list, renders: r, latest: true)
    // renders from before edits were kept: the newest one was made from the edit in latest-edit.json, so it keeps that
    if let safeRenders = Self.verifiedRendersDirectory(r, requireExists: true) {
      let have = (try? FileManager.default.contentsOfDirectory(atPath: safeRenders.path))?.contains { $0.hasSuffix(".edit.json") } ?? false
      if !have, let v = versions.first(where: { $0.label == nil }), let n = v.number,
         let latestURL = Self.safeVersionFileURL("latest-edit.json", in: r),
         let editURL = Self.safeVersionFileURL("v\(n).edit.json", in: r),
         let stamp = try? Data(contentsOf: latestURL) {
        let edit = stamp.range(of: Data("\nquality=".utf8)).map { stamp[..<$0.lowerBound] } ?? stamp
        try? Data(edit).write(to: editURL, options: .atomic)
      }
    }
  }

  /// The open project's list from its whole version list: `versions` the ones whose video is here. The newest version
  /// is the one the player shows, only when its video is here (an older one isn't the video as it is).
  /// `latest`: as the project opens; never when a version is added, whose render sets it itself (a labeled alternative
  /// is newest in the list without being the edit as it is).
  private func setVersions(_ list: [RenderVersion], renders r: URL, latest setLatest: Bool = false) {
    let fm = FileManager.default
    let safeList = list.filter { Self.safeVersionFileURL($0.file, in: r) != nil }
    versions = safeList.filter {
      guard let url = Self.safeVersionFileURL($0.file, in: r) else { return false }
      return fm.fileExists(atPath: url.path)
    }
    if setLatest {
      latest = safeList.first.flatMap { v in
        versions.first == v ? Self.safeVersionFileURL(v.file, in: r) : nil
      }
    }
    versionsRevision &+= 1
  }

  /// The next version number for a project (kept in renders/next-version, so numbers never repeat).
  private static func nextNumber(renders: URL, after existing: [RenderVersion]) -> Int {
    let f = safeVersionFileURL("next-version", in: renders)
    let stored = f.flatMap { try? String(contentsOf: $0, encoding: .utf8) }.flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 1
    let n = max(stored, (existing.compactMap(\.number).max() ?? 0) + 1)
    setNext(n + 1, renders: renders)
    return n
  }
  private static func setNext(_ n: Int, renders: URL) {
    guard let f = safeVersionFileURL("next-version", in: renders) else { return }
    try? String(n).write(to: f, atomically: true, encoding: .utf8)
  }

  static func readVersions(_ renders: URL) -> [RenderVersion] {
    guard let versionsURL = safeVersionFileURL("versions.json", in: renders) else { return [] }
    let decoded = (try? Data(contentsOf: versionsURL))
      .flatMap { try? ProjectStore.decoder.decode([RenderVersion].self, from: $0) } ?? []
    return decoded.filter { safeVersionFileURL($0.file, in: renders) != nil }
  }
  static func writeVersions(_ list: [RenderVersion], renders: URL) {
    guard let versionsURL = safeVersionFileURL("versions.json", in: renders) else { return }
    let safeList = list.filter { safeVersionFileURL($0.file, in: renders) != nil }
    if let d = try? ProjectStore.encoder.encode(safeList) { try? d.write(to: versionsURL, options: .atomic) }
  }

  func url(of v: RenderVersion) -> URL? { versionsDir.flatMap { Self.safeVersionFileURL(v.file, in: $0) } }

  /// A finished render becomes a version of the project it was made for. That may not be the open project any
  /// more (you switched while it rendered), so its list is read from that project's folder.
  private func addVersion(_ v: RenderVersion, store: ProjectStore, edit: Data?) {
    let renders = store.dir.appendingPathComponent("renders")
    let open = store.name == versionsStore?.name
    // the whole list from the folder
    var list = Self.readVersions(renders)
    var v = v
    // a re-render of the same edit (e.g. now with its graphics) replaces that version (same number) instead of adding one
    v.number = list.first { $0.editHash == v.editHash }?.number ?? Self.nextNumber(renders: renders, after: list)
    v.summary = list.first { $0.editHash == v.editHash }?.summary
    // the edit it was made from stays (renders/v<n>.edit.json), so the version can be described, compared or restored
    if let edit, let n = v.number {
      if let editURL = Self.safeVersionFileURL("v\(n).edit.json", in: renders) {
        try? edit.write(to: editURL, options: .atomic)
      }
    }
    #if DEBUG
    // dev scripts: -copyRenders puts each finished render in ~/Downloads/VidAgent renders (the Mac test build may
    // write there), so a developer or an AI agent can check the actual file
    if ProcessInfo.processInfo.arguments.contains("-copyRenders"), let n = v.number {
      let out = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0].appendingPathComponent("VidAgent renders")
      try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
      let dest = out.appendingPathComponent("\(store.name)-v\(n).mp4")
      try? FileManager.default.removeItem(at: dest)
      try? FileManager.default.copyItem(at: renders.appendingPathComponent(v.file), to: dest)
    }
    #endif
    let fm = FileManager.default
    func drop(_ old: RenderVersion) {
      guard let file = Self.safeVersionFileURL(old.file, in: renders) else { return }
      if fm.fileExists(atPath: file.path) { try? fm.removeItem(at: file) }
    }
    for old in list where old.editHash == v.editHash && old.file != v.file { drop(old) }
    list.removeAll { $0.editHash == v.editHash }
    list.insert(v, at: 0)
    for old in list.dropFirst(Self.keepVersions) { drop(old) }
    list = Array(list.prefix(Self.keepVersions))
    Self.writeVersions(list, renders: renders)
    if open { setVersions(list, renders: renders) } else { versionsRevision &+= 1 }
  }
  @ObservationIgnored private weak var versionsStore: ProjectStore?

  /// Include renderer revisions so reopening an old edit cannot reuse audio made before the mute fix (5), a video whose
  /// faded clips, texts and stickers were saved too dark (6: Framing.fadeVersion 2), or one whose HDR clips' first frames
  /// were saved pale, or one saved in ordinary colour before HDR footage was saved in HDR by default (8: the export
  /// settings' HDR switch; an edit with no HDR footage keeps its chunks), or one saved in HDR before a text's glow and
  /// Crystal Prism's rainbow were drawn for HDR (9: Renderer.hdrVersion 3; only chunks of HDR saves draw again), or one
  /// whose sound was levelled to -14 LUFS before each sound kept its own level (10: the chunks stay,
  /// the sound is made again), or one whose Dissolves eased in and out, or one whose sound was saved as one mix on both
  /// sides, or one saved in HDR before Rec. 709 SDR became the default (13: default color space is Rec. 709 SDR; an edit
  /// with no HDR footage keeps its chunks). A text whose Google font isn't on the device is drawn in the default font:
  /// those fonts are named, so the render made once they're here is a new one rather than the fallback's.
  static func renderStamp(edit: Data, quality: String, media: [String: URL] = [:]) -> Data {
    let edit = withoutCover(edit)
    let doc = try? EditDocument.decode(edit)
    let sources = doc.map { MediaFingerprint.referencedMedia($0, media: media) } ?? media
    let missing = missingTextFonts(doc), stickers = missingStickers(doc), looks = MyLooks.missing(in: edit).sorted()
    // (a font of the person's own: which file, so one replaced or removed makes a new render)
    let mine = Set((doc?.texts ?? []).flatMap { [$0.font] + ($0.typography?.runs ?? []).map(\.font) }.compactMap { $0 }).compactMap { name in MyFonts.stamp(name).map { "\(name):\($0)" } }.sorted()
    var stamp = edit + Data("\nquality=\(quality)\nrenderer=13\nmedia=\(MediaFingerprint.key(sources))".utf8)
    if !missing.isEmpty { stamp += Data("\nfontsMissing=\(missing.joined(separator: ","))".utf8) }
    if !mine.isEmpty { stamp += Data("\nmyFonts=\(mine.joined(separator: ","))".utf8) }
    if !stickers.isEmpty { stamp += Data("\nstickersMissing=\(stickers.joined(separator: ","))".utf8) }
    if !looks.isEmpty { stamp += Data("\nlooksMissing=\(looks.joined(separator: ","))".utf8) }
    // (a look of theirs drawn by one of our filters' names: which file, so the render made while ours was drawn by it
    // goes; edits without one keep their stamps)
    let theirs = MyLooks.theirsByOurNames(in: edit)
    if !theirs.isEmpty { stamp += Data("\nmyLooks=\(theirs.joined(separator: ","))".utf8) }
    // a sped-up clip's Motion blur smears by its movement on screen: a video saved before with one is made again (one
    // without keeps its stamp)
    if fastMotionBlur(doc) { stamp += Data("\nmotionBlur=onScreen".utf8) }
    // filter blocks are drawn over the video's effects: a video saved before with one is made again (its chunks' keys
    // moved with it; one without keeps its stamp)
    if doc?.filterBlocks.isEmpty == false { stamp += Data("\nfilterBlocks=over".utf8) }
    return stamp
  }

  /// Whether a piece or a video overlay with Motion blur plays faster than normal anywhere.
  static func fastMotionBlur(_ doc: EditDocument?) -> Bool {
    guard let doc else { return false }
    return doc.pieces.contains { MotionBlurs.drawn($0.motionBlur) && MotionBlurs.fast(rate: $0.rate, curve: $0.curved) }
      || doc.clipOverlays.contains { MotionBlurs.drawn($0.motionBlur) && MotionBlurs.fast(rate: $0.rate, curve: $0.curved) }
  }

  /// The edit without its cover (VideoCover) and its clips' and sounds' beat marks (BeatMarks): none is in the video, so
  /// saving one doesn't make the render out of date.
  /// Written the way the app writes every edit (keys sorted), so an edit written another way (by hand, a test's) doesn't
  /// count as another edit once a cover is put in it; the app's own edits come out byte for byte, so their stamps stay.
  nonisolated static func withoutCover(_ edit: Data) -> Data {
    guard var o = (try? JSONSerialization.jsonObject(with: edit)) as? [String: Any] else { return edit }
    o.removeValue(forKey: "cover")
    if let pieces = o["pieces"] as? [[String: Any]], pieces.contains(where: { $0["beatMarks"] != nil }) {
      o["pieces"] = pieces.map { var p = $0; p.removeValue(forKey: "beatMarks"); return p }
    }
    // (and a sound's on the audio lane: TrackBeats)
    if var audio = o["audio"] as? [String: Any], let tracks = audio["tracks"] as? [[String: Any]], tracks.contains(where: { $0["beatMarks"] != nil }) {
      audio["tracks"] = tracks.map { var t = $0; t.removeValue(forKey: "beatMarks"); return t }
      o["audio"] = audio
    }
    // (and a video overlay's: ClipOverlayBeats)
    if let overlays = o["clipOverlays"] as? [[String: Any]], overlays.contains(where: { $0["beatMarks"] != nil }) {
      o["clipOverlays"] = overlays.map { var c = $0; c.removeValue(forKey: "beatMarks"); return c }
    }
    return (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])) ?? edit
  }

  /// A text font neither in the app nor downloaded here (drawn in the default one).
  nonisolated static func fontMissing(_ name: String) -> Bool { !Graphics.textFonts.contains(where: { $0.name == name }) && !FontDownloads.hasText(name) }

  /// The Google fonts an edit's texts use that aren't all on the device: none of it (drawn in the default font) or
  /// only some scripts (other letters fall back).
  nonisolated static func missingTextFonts(_ doc: EditDocument?) -> [String] {
    Set((doc?.texts ?? []).flatMap { [$0.font] + ($0.typography?.runs ?? []).map(\.font) }.compactMap { $0 }).filter { name in
      !Graphics.textFonts.contains { $0.name == name } && !(FontDownloads.hasText(name) && FontDownloads.textComplete(name))
    }.sorted()
  }

  /// The stickers on the video not yet on this device: a render without one isn't the render with it.
  nonisolated static func missingStickers(_ doc: EditDocument?) -> [String] {
    Set((doc?.overlays ?? []).map(\.image)).filter { $0.hasPrefix("https") && !VideoCover.stickerKept($0) }.sorted()
  }

  /// Fetches the Google fonts an edit's texts use that the download hasn't reached, and its stickers, before its render stamp is made.
  static func fetchTextFonts(_ edit: Data) async {
    let doc = try? EditDocument.decode(edit)
    for name in missingTextFonts(doc) { _ = await FontDownloads.fetchText(name) }
    for image in missingStickers(doc) { _ = await VideoCover.stickerFile(image) }
  }

  /// A filename sort can pick option-*.mp4 ahead of the current edit and export the wrong video after reopening. The
  /// stamp the newest render in `renders` was made with (latest-edit.json), when it's this edit's. nil: render it.
  static func currentStamp(renders: URL, stamp data: Data) -> Data? {
    guard let prev = try? Data(contentsOf: renders.appendingPathComponent("latest-edit.json")), prev == data else { return nil }
    return prev
  }

  private static func cachedCurrentRender(in renders: URL, stamp: Data) -> URL? {
    let versions = readVersions(renders)
    let hash = SHA256.hash(data: stamp).prefix(8).map { String(format: "%02x", $0) }.joined()
    if let current = versions.first(where: { $0.editHash == hash && FileManager.default.fileExists(atPath: renders.appendingPathComponent($0.file).path) }) {
      return renders.appendingPathComponent(current.file)
    }
    // Only a library predating version metadata can use the legacy filename fallback, and never an alternative.
    guard versions.isEmpty else { return nil }
    return (try? FileManager.default.contentsOfDirectory(at: renders, includingPropertiesForKeys: nil))?
      .filter { $0.pathExtension == "mp4" && $0.lastPathComponent.hasPrefix("edit-") }
      .sorted { $0.lastPathComponent < $1.lastPathComponent }.last
  }

  var latestIncludesGraphics = true      // false when the edit's HyperFrames layer was skipped (app was in background)
  var error: String?
  /// Why the newest version of a video couldn't be made, by its project's name: the video's screen says so in plain words
  /// (renderLatest).
  private(set) var renderFailures: [String: String] = [:]
  func renderFailure(_ project: String) -> String? { renderFailures[project] }
  /// Cutout job queue this exporter waits on before stamping and rendering (overridable in unit tests).
  @ObservationIgnored var cutoutJobs: CutoutJobs = .shared
  /// Ref-counted projects whose render/export is waiting for active Remove BG or brush-tracking jobs to finish.
  private var cutoutWaitCounts: [String: Int] = [:]
  var hasCutoutWaitProjects: Bool { !cutoutWaitCounts.isEmpty }
  func isWaitingForCutout(_ project: String) -> Bool { (cutoutWaitCounts[project] ?? 0) > 0 }
  private func beginCutoutWait(_ project: String) { cutoutWaitCounts[project, default: 0] += 1 }
  private func endCutoutWait(_ project: String) {
    let next = (cutoutWaitCounts[project] ?? 0) - 1
    if next > 0 { cutoutWaitCounts[project] = next } else { cutoutWaitCounts.removeValue(forKey: project) }
  }
  /// A render's failure in words a person can read: the renderer's and the app's own messages are written that way; a
  /// system error (the encoder's "-11800", say) isn't, so it's said plainly and kept for the log.
  static func plainFailure(_ error: Error) -> String {
    if error is RenderError || error is RenderErrorText { return error.localizedDescription }
    return "Something went wrong while making the video on this Mac. Try again; if it happens again, change the last thing you edited."
  }
  @ObservationIgnored private var latestEdit: Data?

  /// Renders the current edit at full size so it can be watched in the app. Runs whenever a new edit is saved (and at
  /// launch); skips if the newest render already matches edit.json.
  func renderLatest(_ store: ProjectStore) async {
    func log(_ m: String) { FileHandle.standardError.write("[latest] \(m)\n".data(using: .utf8)!) }
    #if DEBUG
    // -uiTestNoAutoRender (the speed checks): the edit isn't rendered by itself, so
    // nothing but the editor is working while the editor is timed (a person's video is rendered before they open it)
    if ProcessInfo.processInfo.arguments.contains("-uiTestNoAutoRender") { log("not rendered: -uiTestNoAutoRender"); return }
    #endif
    log("requested (busy: \(progress != nil), active: \(UIApplication.shared.applicationState == .active))")
    if latestQueued.contains(store.name) { return }   // one queued run is enough: it reads edit.json when it starts
    latestQueued.insert(store.name)
    // (renders/render-status.json: waiting its turn; every way out below says how it ended)
    RenderReports.queued(project: store.dir)
    // Wait for any active Remove BG / brush-tracking jobs for this project before stamping and rendering,
    // so Save never exports a frozen static mask as Version 1.
    if cutoutJobs.hasActiveRemoveBGJob(dir: store.dir) {
      log("waiting for cutout jobs to finish")
      beginCutoutWait(store.name)
      defer { endCutoutWait(store.name) }
      await cutoutJobs.awaitPendingJobs(for: store.dir)
      if Task.isCancelled {
        latestQueued.remove(store.name)
        RenderReports.stopped(project: store.dir, started: nil, percent: nil)
        log("cancelled while waiting for cutout jobs")
        return
      }
    }
    await acquire(); defer { release() }
    latestQueued.remove(store.name)
    let isOpen = { store.name == self.versionsStore?.name }
    // at launch this runs a moment before the system marks the app active; give it a few seconds so the HyperFrames layer
    // isn't skipped for no reason
    for _ in 0..<20 where !Platform.canDrawGraphics { try? await Task.sleep(for: .milliseconds(250)) }
    let renders = store.dir.appendingPathComponent("renders")
    // the share page (SharePage.swift): a Save in the editor whose edit this run reads (edit.json written since the
    // Save began) is this run's to answer, whichever way it ends (a version, the edit's version already there,
    // nothing), and stops waiting when it does
    let written = (try? FileManager.default.attributesOfItem(atPath: store.editURL.path)[.modificationDate] as? Date) ?? .distantPast   // (not resourceValues: a URL caches them)
    defer { SaveShare.shared.renderEnded(store.name, editWritten: written) }
    func made(_ file: URL) {
      let number = Self.readVersions(renders).first { $0.file == file.lastPathComponent }?.number
      SaveShare.shared.versionMade(store.name, file: file, number: number, editWritten: written, active: UIApplication.shared.applicationState == .active)
    }
    // the edit plus the render quality: changing quality in Settings re-renders the same edit
    guard let rawEdit = try? Data(contentsOf: store.editURL) else {
      RenderReports.failed(project: store.dir, reason: "edit.json couldn't be read", failure: nil, started: nil, percent: nil)
      return
    }
    let edit: Data
    // (with its captions made here when it has them on and none made yet: RenderCaptions)
    do { edit = RenderCaptions.filled(try store.renderEditData(rawEdit), store: store) } catch {
      renderFailures[store.name] = "This video's edit couldn't be read."
      log("failed: the edit couldn't be read: \(error)")
      RenderReports.failed(project: store.dir, reason: "This video's edit couldn't be read: \(error.localizedDescription)",
                           failure: RenderFailure(stage: .prepare, error: error), started: nil, percent: nil)
      return
    }
    if let doc = try? store.editDocument(data: edit), doc.duration <= 0 {
      renderFailures[store.name] = nil
      log("skipped: empty timeline (0 s)")
      RenderReports.done(project: store.dir, file: nil, started: nil)
      return
    }
    await Self.fetchTextFonts(edit)
    let settings = store.settings
    let data = Self.renderStamp(edit: edit, quality: settings.renderKey, media: store.media)
    if latest == nil || latestEdit == nil || !isOpen(), let prev = Self.currentStamp(renders: renders, stamp: data),
       let file = Self.cachedCurrentRender(in: renders, stamp: prev),
       // made without its graphics (the app was hidden) while they can be drawn now: render it again
       !(Self.readVersions(renders).first(where: { $0.file == file.lastPathComponent })?.withGraphics == false && Platform.canDrawGraphics) {
      renderFailures[store.name] = nil                 // (the edit is back to one that rendered)
      if isOpen() {
        latest = file; latestEdit = data
        latestIncludesGraphics = Self.readVersions(renders).first(where: { $0.file == file.lastPathComponent })?.withGraphics ?? true
      }
      if !(isOpen() ? versions : Self.readVersions(renders)).contains(where: { $0.file == file.lastPathComponent }) {   // rendered before versions were kept
        let secs = (try? await AVURLAsset(url: file).load(.duration).seconds) ?? 0
        let made = (try? file.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
        addVersion(.init(file: file.lastPathComponent, created: made, seconds: secs, withGraphics: true,
                         editHash: SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined(), quality: settings.quality), store: store, edit: edit)
      }
      made(file)                                             // (a Save of an edit already rendered: that version is it)
      RenderReports.done(project: store.dir, file: RenderRun.shown(file, in: store.dir), started: nil)   // (rendered before: that file)
      return
    }
    // (the edit is back to the one showing: an older failure's card goes)
    guard !isOpen() || data != latestEdit else {
      renderFailures[store.name] = nil
      if let latest { made(latest) }
      RenderReports.done(project: store.dir, file: latest.map { RenderRun.shown($0, in: store.dir) }, started: nil)
      return
    }
    error = nil
    renderFailures[store.name] = nil
    activeRenderProject = store.name
    let renderJob = Task { @MainActor in
      do {
        // HyperFrames graphics if the app is on screen now; if it leaves mid-render the render pauses until it's back
        log("rendering")
        let (report, file) = try await renderVersion(store, edit: edit, stamp: data, requireGraphics: false, settings: settings, cancellable: true)
        made(file)
        log("done in \(report.renderSeconds) s · \(report.detail)")
      } catch let e as NoRoom {
        // no room: it renders when there is; the video's screen says why there's no new version meanwhile
        // (renders/render-status.json says so too: renderChunked wrote it failed, with this reason)
        renderFailures[store.name] = e.message
        log("not started: \(e.message)")
      } catch {
        self.error = error.localizedDescription
        // (a render that gave way or was cancelled isn't a failure)
        if !(error is CancellationError) { renderFailures[store.name] = Self.plainFailure(error) }
        log("failed: \(error)")
      }
    }
    activeRenderTasks[store.name] = renderJob
    await renderJob.value
    activeRenderTasks.removeValue(forKey: store.name)
    progress = nil
    if activeRenderProject == store.name { activeRenderProject = nil }
  }

  /// Renders the current edit (`edit`, its render stamp `data`) as a new version in renders/ and makes it the in-app
  /// render. The in-app render and export both render through here, so an export is also its edit's version: the
  /// in-app render that follows an export finds the edit already rendered.
  private func renderVersion(_ store: ProjectStore, edit: Data, stamp data: Data, requireGraphics: Bool, settings: ProjectStore.VideoSettings, saving: Bool = false, cancellable: Bool = false) async throws -> (RenderSummary, URL) {
    let renders = store.dir.appendingPathComponent("renders")
    try FileManager.default.createDirectory(at: renders, withIntermediateDirectories: true)
    let url = renders.appendingPathComponent("edit-\(Int(Date().timeIntervalSince1970)).mp4")
    // the document of the edit this version is stamped with (its captions made here included: RenderCaptions), not
    // edit.json read again, which may have changed since
    let (report, withGraphics) = try await renderChunked(store, to: url, requireGraphics: requireGraphics, pause: 1800,
                                                         document: try store.editDocument(data: edit), settings: settings, saving: saving, cancellable: cancellable, reportsEdit: true)
    addVersion(.init(file: url.lastPathComponent, created: Date(), seconds: report.seconds, withGraphics: withGraphics,
                     editHash: SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined(), quality: settings.quality,
                     lufs: report.lufs, truePeak: report.truePeak), store: store, edit: edit)
    renderFailures[store.name] = nil                   // (a version made, by any path: an older failure's card goes)
    // clear partial files from renders that were cut short (names: the system spells the same path /var and /private/var)
    let kept = Set(Self.readVersions(renders).map(\.file))
    if let safeRenders = Self.verifiedRendersDirectory(renders, requireExists: true) {
      for f in (try? FileManager.default.contentsOfDirectory(at: safeRenders, includingPropertiesForKeys: nil)) ?? []
      where f.pathExtension == "mp4" && f.lastPathComponent.hasPrefix("edit-") && !kept.contains(f.lastPathComponent) {
        if let safeFile = Self.safeVersionFileURL(f.lastPathComponent, in: renders) {
          try? FileManager.default.removeItem(at: safeFile)
        }
      }
    }
    if store.name == versionsStore?.name { latest = url; latestEdit = data; last = report; latestIncludesGraphics = withGraphics }
    if let latestEditURL = Self.safeVersionFileURL("latest-edit.json", in: renders) {
      try? data.write(to: latestEditURL)
    }
    // a new cut: VidAgent's default cover is made for it (or the cover drawn again), so the video's picture is its cover
    Task { await VideoCover.refresh(store) }
    return (report, url)
  }

  /// The kept render of the edit with render stamp `data`, made with its graphics: the in-app render, or (after a
  /// relaunch, before the in-app render has looked) the version renders/latest-edit.json says matches.
  private func keptRender(_ store: ProjectStore, stamp data: Data) -> URL? {
    let renders = store.dir.appendingPathComponent("renders")
    if store.name == versionsStore?.name, let latest, data == latestEdit, latestIncludesGraphics,
       latest.deletingLastPathComponent().standardizedFileURL == renders.standardizedFileURL,
       FileManager.default.fileExists(atPath: latest.path) { return latest }
    return Self.keptRender(renders: renders, stamp: data)
  }

  /// The version in `renders` made from the edit with render stamp `data`, with its graphics, when it's the newest
  /// render (renders/latest-edit.json holds that stamp).
  static func keptRender(renders: URL, stamp data: Data) -> URL? {
    guard let current = currentStamp(renders: renders, stamp: data), let file = cachedCurrentRender(in: renders, stamp: current),
          readVersions(renders).first(where: { $0.file == file.lastPathComponent })?.withGraphics == true else { return nil }
    return file
  }

  /// What an export of a kept render reports: this session's report of it, or its version's length and
  /// loudness.
  private func keptSummary(_ file: URL, renders: URL) async -> RenderSummary {
    if file == latest, let last { return last }
    let v = Self.readVersions(renders).first { $0.file == file.lastPathComponent }
    var lufs = v?.lufs
    if lufs == nil, let samples = try? await AudioDecoder.decodeMonoOwnLevel(AVURLAsset(url: file), sampleRate: 48_000).samples {   // (a stereo file at its own level)
      lufs = (Loudness.integrated([samples, samples]) * 10).rounded() / 10
    }
    var seconds = v?.seconds
    if seconds == nil { seconds = try? await AVURLAsset(url: file).load(.duration).seconds }
    return RenderSummary(seconds: seconds ?? 0, lufs: lufs ?? -70, renderSeconds: 0,
                         detail: "already rendered" + (v?.number.map { " as version \($0)" } ?? ""), truePeak: v?.truePeak)
  }

  // Renders run one at a time (the in-app render, render_versions, export): they share the chunk folder, and the
  // in-app render's cleanup must never see another render's half-written file.
  @ObservationIgnored private(set) var lockHeld = false   // (read by the desktop's Clear Cache, which waits for a render)
  @ObservationIgnored private var lockWaiters: [(id: UUID, wake: CheckedContinuation<Void, Never>)] = []
  /// Waiters whose caller cancelled while they queued: they wake without the lock (acquireOrCancel).
  @ObservationIgnored private var lockLeavers: Set<UUID> = []
  @ObservationIgnored private var latestQueued: Set<String> = []
  // (acquire, acquireOrCancel and release aren't private only so a test can hold the lock as another render would)
  func acquire() async {
    if !lockHeld { lockHeld = true; return }
    await withCheckedContinuation { lockWaiters.append((id: UUID(), wake: $0)) }
  }
  /// acquire() for a render its caller can cancel (the Mac's Save MP4…): cancelled while another render holds the lock,
  /// it leaves the queue at once and throws, holding nothing.
  func acquireOrCancel() async throws {
    try Task.checkCancellation()
    if !lockHeld { lockHeld = true; return }
    let id = UUID()
    await withTaskCancellationHandler {
      await withCheckedContinuation { lockWaiters.append((id: id, wake: $0)) }
    } onCancel: {
      Task { @MainActor in
        guard let i = self.lockWaiters.firstIndex(where: { $0.id == id }) else { return }   // (already handed the lock)
        self.lockLeavers.insert(id)
        self.lockWaiters.remove(at: i).wake.resume()
      }
    }
    if lockLeavers.remove(id) != nil { throw CancellationError() }   // left the queue: the lock was never this one's
    if Task.isCancelled { release(); throw CancellationError() }     // handed the lock just as Cancel was pressed
  }
  func release() { if lockWaiters.isEmpty { lockHeld = false } else { lockWaiters.removeFirst().wake.resume() } }

  /// Another project opened: forget this one's render.
  func reset() { latest = nil; latestEdit = nil; last = nil; error = nil; latestIncludesGraphics = true; versions = []; versionsDir = nil; versionsStore = nil; versionsRevision &+= 1 }

  /// Back on screen: an edit whose graphics were skipped while backgrounded gets its full render now.
  func appBecameActive(_ store: ProjectStore) async {
    if !latestIncludesGraphics { forget(); await renderLatest(store) }
  }

  /// Next renderLatest renders even if the edit didn't change.
  func forget() { latestEdit = nil }

  /// A durable copy outside the render-version cache. Mac exports never request Photos access.
  /// `cover`: the video's cover (VideoCover), saved beside it as a picture.
  func saveVideo(_ url: URL, name: String? = nil, cover: URL? = nil) async throws -> String {
    let downloads = try FileManager.default.url(for: .downloadsDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    let folder = downloads.appendingPathComponent("VidAgent Open", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let base = Self.fileBase(name ?? url.deletingPathExtension().lastPathComponent)
    let file = "\(base)-\(UUID().uuidString.prefix(8)).\(url.pathExtension.isEmpty ? "mp4" : url.pathExtension)"
    let destination = folder.appendingPathComponent(file)
    let coverFile = destination.deletingPathExtension().lastPathComponent + " cover.jpg"
    // the video is the save; its cover beside it is a bonus that can't fail it
    let withCover = try await Task.detached(priority: .userInitiated) { () -> Bool in
      try FileManager.default.copyItem(at: url, to: destination)
      guard let cover else { return false }
      return (try? FileManager.default.copyItem(at: cover, to: folder.appendingPathComponent(coverFile))) != nil
    }.value
    // Keep the user's home directory out of AI responses and project history.
    return "Saved video file: Downloads/VidAgent Open/\(file)" + (withCover ? ", and its cover: Downloads/VidAgent Open/\(coverFile)" : "")
  }

  /// Saves an exported non-main file (cover image, GIF, audio M4A, or graphic) to Downloads/VidAgent Open
  /// (never exposing home path).
  func saveExportedFile(_ url: URL, name: String, ext: String, toPhotos: Bool = false, photo: Bool = false) async throws -> String {
    let cleanExt = ext.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
    let base = Self.fileBase(name)
    let file = "\(base)-\(UUID().uuidString.prefix(8)).\(cleanExt)"
    let downloads = try FileManager.default.url(for: .downloadsDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    let folder = downloads.appendingPathComponent("VidAgent Open", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let destination = folder.appendingPathComponent(file)
    try await Task.detached(priority: .userInitiated) {
      try FileManager.default.copyItem(at: url, to: destination)
    }.value
    return "Downloads/VidAgent Open/\(file)"
  }

  /// Renders and saves an In/Out `[from, to]` sub-range of the project as an MP4 by delegating to `videoRangeFile`
  /// (which handles disk-space checks, encoder verdict, active cutout waits, font fallbacks, and export settings).
  func exportRange(_ store: ProjectStore, from: Double, to: Double) async throws -> VideoExportResult {
    let doc = try store.editDocument()
    guard doc.duration > 0 else { throw RenderErrorText("The timeline is empty — add at least one clip before exporting.") }
    let lo = max(0, min(from, doc.duration))
    let hi = max(lo, min(to, doc.duration))
    guard hi - lo >= 0.05 else { throw RenderErrorText("Export range must be at least 0.05 s long within the video's duration.") }
    let (url, summary) = try await videoRangeFile(store, document: doc, from: lo, to: hi)
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let saved = try await saveVideo(url, name: "\(store.title) (\(Int(lo))-\(Int(hi))s)", cover: nil)
    return VideoExportResult(report: summary, savedDescription: saved)
  }

  /// A name a file can have, from a video's title: no slashes, colons or control characters, no dots or spaces at its
  /// ends, at most 60 characters, "Video" when nothing is left.
  nonisolated static func fileBase(_ name: String) -> String {
    let invalid = CharacterSet(charactersIn: "/:\\").union(.controlCharacters)
    let cleaned = name.components(separatedBy: invalid).joined(separator: "-").trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
    return cleaned.isEmpty ? "Video" : String(cleaned.unicodeScalars.prefix(60))
  }

  // MARK: sound only

  /// Save only the sound: the mix of `document` (the edit as it is in the editor, used as given; nil: the saved edit) as
  /// an M4A in a folder of its own in tmp, named for the video, for the system's save sheet (the caller removes the
  /// folder once it's handed over). The same mix a render of the video carries (SoundExport), made in seconds. It only
  /// reads the sources: nothing in renders/ is touched, so the video's kept render, its stamp (`renderStamp`,
  /// latest-edit.json), its versions and its chunks stay as they are; and it doesn't take the render lock, so it neither
  /// waits for a render nor holds one up.
  func soundFile(_ store: ProjectStore, document: EditDocument? = nil) async throws -> (url: URL, report: SoundExport.Report) {
    var doc = try document ?? store.editDocument()
    // the saved edit takes a Reduce noise strength kept the older way, as a render of it does; the editor's own
    // document is the cut's to decide (it opened with those strengths, and may have changed them since)
    if document == nil { for (clip, strength) in store.voiceEnhancement where store.media[clip] != nil { doc.audio.voiceEnhance[clip] = strength } }
    // the project's loudness target where the edit sets none, as the video's sound has it
    if doc.audio.loudness == nil, let target = store.settings.loudnessTarget { doc.audio.loudness = .init(target: target) }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sound-only-\(UUID().uuidString)", isDirectory: true)
    let need = SoundExport.spaceNeeded(seconds: doc.duration)
    if let free = Self.freeSpace(FileManager.default.temporaryDirectory), free < need { throw RenderErrorText(Self.noRoomForSound(need: need, free: free)) }
    Self.clearOldSoundFolders()
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appendingPathComponent(Self.fileBase(store.title) + ".m4a")
    let media = store.media, edit = doc
    do {
      let report = try await Renderer.offMain { try await SoundExport.write(edit, media: media, to: url) }
      return (url, report)
    } catch {
      try? FileManager.default.removeItem(at: folder)
      if ExportSettings.isOutOfSpace(error) { throw RenderErrorText("There wasn't room to save this sound. Free up some space and try again.") }
      throw error
    }
  }
  /// Sound files an earlier run left in tmp (the app was closed with the save sheet up): those over an hour old go.
  nonisolated static func clearOldSoundFolders(olderThan age: TimeInterval = 3600) {
    let tmp = FileManager.default.temporaryDirectory
    for folder in (try? FileManager.default.contentsOfDirectory(at: tmp, includingPropertiesForKeys: [.creationDateKey])) ?? []
    where folder.lastPathComponent.hasPrefix("sound-only-") {
      guard let made = try? folder.resourceValues(forKeys: [.creationDateKey]).creationDate, Date().timeIntervalSince(made) > age else { continue }
      try? FileManager.default.removeItem(at: folder)
    }
  }
  nonisolated static func noRoomForSound(need: Int64, free: Int64) -> String {
    "There isn't room to save this sound: it needs about \(SoundExport.sizeText(need)) free and this Mac has \(SoundExport.sizeText(free)). Free up some space and try again."
  }
  /// The panel's warning with Sound only picked: only when the sound file wouldn't fit. Save still tries.
  nonisolated static func soundWarning(seconds: Double) -> String? {
    guard seconds > 0 else { return nil }
    let need = SoundExport.spaceNeeded(seconds: seconds)
    guard let free = freeSpace(FileManager.default.temporaryDirectory), free < need else { return nil }
    return "There may not be room: this needs about \(SoundExport.sizeText(need)) free and this Mac has \(SoundExport.sizeText(free))."
  }

  // MARK: GIF

  /// Save as a GIF: `document` (the edit as it is in the editor) rendered as the video is, by the same renderer with its
  /// graphics, at the GIF's size and frame rate with no sound (and at most its first `GIFExport.longestSeconds`), then
  /// its frames written into an animated GIF named for the video, in a folder of its own in tmp (the caller removes it
  /// once the GIF is saved and shared). It takes the render lock, so it waits for a render already going rather than
  /// racing it; nothing in renders/ is touched, so the video's versions, its kept render and its chunks stay as they are.
  func gifFile(_ store: ProjectStore, document: EditDocument, gif: GIFExport, from: Double? = nil, to: Double? = nil) async throws -> (url: URL, report: GIFExport.Report) {
    await acquire(); defer { release() }
    var doc = gif.prepared(document)
    guard doc.duration > 0 else { throw RenderErrorText("Add a clip to make a GIF.") }
    let lo = max(0, min(from ?? 0, doc.duration))
    let maxHi = min(doc.duration, lo + GIFExport.longestSeconds)
    let hi = to.map { max(lo, min($0, maxHi)) } ?? maxHi
    guard hi - lo >= 0.05 else { throw RenderErrorText("GIF range must be at least 0.05 s long.") }
    // its texts' fonts first, as the video's render has them; a font still missing is drawn in the default one
    for name in Self.missingTextFonts(doc) { _ = await FontDownloads.fetchText(name) }
    for i in doc.texts.indices {
      // (a word's own too, so its chunks are kept under the default font, not under the one it'll be drawn in once it's here)
      if var type = doc.texts[i].typography, type.runs?.contains(where: { $0.font.map(Self.fontMissing) ?? false }) == true {
        type.runs = type.runs?.map { r in var r = r; if r.font.map(Self.fontMissing) ?? false { r.font = nil }; return r }
        doc.texts[i].typography = type
      }
      guard let name = doc.texts[i].font, Self.fontMissing(name) else { continue }
      doc.texts[i].font = nil
    }
    let tmp = FileManager.default.temporaryDirectory
    Self.clearOldFolders(prefix: "gif-")
    let o = gif.output(width: doc.format.width, height: doc.format.height)
    let need = gif.estimatedBytes(seconds: doc.duration, width: doc.format.width, height: doc.format.height) * 3 + 50_000_000
    if let free = Self.freeSpace(tmp), free < need {
      throw RenderErrorText("There isn't room to make this GIF: it needs about \(ExportSettings.sizeText(need)) free and this Mac has \(ExportSettings.sizeText(free)). Free up some space, or pick a smaller size.")
    }
    let folder = tmp.appendingPathComponent("gif-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    UIApplication.shared.isIdleTimerDisabled = true            // no auto-lock mid-render, as the video's render has it
    defer { UIApplication.shared.isIdleTimerDisabled = false }
    do {
      let drawn = doc.motion != nil || doc.graphics != nil || doc.hasHTMLGraphics
      let media = await VideoCover.withStickers(doc, store.media)
      let (r, hf) = try await EditRendering.renderer(doc, media: media, requireGraphics: drawn)
      defer { hf?.remove(); progress = nil }
      let video = folder.appendingPathComponent("frames.mp4")
      var options = gif.options(for: doc)
      options.from = lo
      options.to = hi
      _ = try await Renderer.offMain { try await r.render(to: video, options: options) { p in Task { @MainActor in self.progress = p * 0.85 } } }
      let url = folder.appendingPathComponent(Self.fileBase(store.title) + ".gif")
      let fps = gif.fps
      let report = try await Renderer.offMain { try await GIFExport.write(video: video, to: url, fps: fps) }
      try? FileManager.default.removeItem(at: video)
      if report.width != o.width || report.height != o.height {
        FileHandle.standardError.write("[gif] made \(report.width)x\(report.height), expected \(o.width)x\(o.height)\n".data(using: .utf8)!)
      }
      return (url, report)
    } catch {
      try? FileManager.default.removeItem(at: folder)
      if ExportSettings.isOutOfSpace(error) { throw RenderErrorText("There wasn't room to make this GIF. Free up some space and try again.") }
      throw error
    }
  }

  /// A made GIF kept in Downloads/VidAgent.
  func saveGIF(_ url: URL) async throws -> String {
    return try await saveMedia(url, photo: true)
  }

  /// Renders a standalone MP4 file for `[from, to]` (or full duration when `from == 0 && to == nil`) into a temp folder
  /// for Mac desktop Export. Waits for pending Remove BG cutouts, fetches missing stickers/fonts/looks, checks free disk
  /// space and encoder limits up front, and reuses 2-worker `ChunkedRender` (with 3s chunk caching) on full-timeline exports.
  /// `settings`: export settings for this file only; the project's own otherwise. `pause`: how long a whole-video render
  /// waits for the window to come back while it draws graphics.
  func videoRangeFile(_ store: ProjectStore, document: EditDocument, from: Double = 0, to: Double? = nil, editData: Data? = nil,
                      settings chosen: ProjectStore.VideoSettings? = nil, pause: Double = 1800) async throws -> (url: URL, summary: RenderSummary) {
    // Wait for any active Remove BG / brush-tracking jobs before rendering so Export never writes a missing cutout.
    if cutoutJobs.hasActiveRemoveBGJob(dir: store.dir) {
      beginCutoutWait(store.name)
      defer { endCutoutWait(store.name) }
      await cutoutJobs.awaitPendingJobs(for: store.dir)
      try Task.checkCancellation()
    }
    // (while another render holds the lock this waits where Cancel still reaches it, and shows nothing of that render)
    rangeProgress = nil
    try await acquireOrCancel(); defer { release() }
    var doc = document
    guard doc.duration > 0 else { throw RenderErrorText("Add a clip before exporting.") }
    let settings = chosen ?? store.settings
    // the project's loudness target where the edit sets none (as every render of the video has it)
    if doc.audio.loudness == nil, let target = settings.loudnessTarget { doc.audio.loudness = .init(target: target) }
    let export = settings.export(format: doc.format)
    let lo = max(0, min(doc.duration, from))
    let hi = to.map { max(lo + 0.05, min(doc.duration, $0)) }
    let isFullTimeline = lo <= 0.001 && (hi == nil || hi! >= doc.duration - 0.001)
    let tmp = FileManager.default.temporaryDirectory
    Self.clearOldFolders(prefix: "range-mp4-")
    let folder = tmp.appendingPathComponent("range-mp4-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appendingPathComponent(Self.fileBase(store.title) + ".mp4")
    if isFullTimeline {
      defer { progress = nil; rangeProgress = nil }
      let drawn = doc.motion != nil || doc.graphics != nil || doc.hasHTMLGraphics
      // Fast path: if `renders/` already holds a matching finished MP4 for this exact edit and settings, clone it
      // via APFS copy-on-write (~10 ms) instead of re-running chunk hashing, voice mixing, and muxing.
      let sortedEncoder = JSONEncoder()
      sortedEncoder.outputFormatting = [.sortedKeys]
      if let rawEdit = editData ?? (try? sortedEncoder.encode(doc)),
         let normalizedEdit = try? store.renderEditData(rawEdit) {
        let filledEdit = RenderCaptions.filled(normalizedEdit, store: store)
        // Fetch any missing fonts/stickers/looks before stamping so a prior transient download failure can recover.
        await Self.fetchTextFonts(filledEdit)
        try Task.checkCancellation()
        let stamp = Self.renderStamp(edit: filledEdit, quality: settings.renderKey, media: store.media)
        let renders = store.dir.appendingPathComponent("renders")
        if let prev = Self.currentStamp(renders: renders, stamp: stamp),
           let cached = Self.cachedCurrentRender(in: renders, stamp: prev),
           !(drawn && Self.readVersions(renders).first(where: { $0.file == cached.lastPathComponent })?.withGraphics == false) {
          do {
            let tCopy = Date()
            try? FileManager.default.removeItem(at: url)
            try FileManager.default.copyItem(at: cached, to: url)
            let existing = Self.readVersions(renders).first(where: { $0.file == cached.lastPathComponent })
            let elapsed = (Date().timeIntervalSince(tCopy) * 100).rounded() / 100
            let summary = RenderSummary(seconds: existing?.seconds ?? doc.duration, lufs: existing?.lufs ?? -14,
                                        renderSeconds: elapsed, detail: "reused cached render", truePeak: existing?.truePeak)
            progress = 1
            rangeProgress = 1
            return (url, summary)
          } catch {
            try? FileManager.default.removeItem(at: url)
          }
        }
      }
      do {
        let (summary, _) = try await renderChunked(
          store,
          to: url,
          requireGraphics: drawn,
          pause: pause,
          document: doc,
          settings: settings,
          saving: true,
          trackRangeProgress: true,
          cancellable: true
        )
        return (url, summary)
      } catch {
        try? FileManager.default.removeItem(at: folder)
        throw error
      }
    }

    if export.fpsChosen { doc.format.fps = export.fps }
    let probe = (export.width, export.height, export.fps, export.videoBitsPerSecond)
    let verdict = await Task.detached { ExportSettings.encoderVerdict(width: probe.0, height: probe.1, fps: probe.2, bitsPerSecond: probe.3) }.value
    let rangeSeconds = max(0.05, (hi ?? doc.duration) - lo)
    let need = ExportSettings.spaceNeeded(missingSeconds: rangeSeconds, totalSeconds: rangeSeconds, bitsPerSecond: export.videoBitsPerSecond)
    if let free = Self.freeSpace(tmp), free < need {
      try? FileManager.default.removeItem(at: folder)
      throw RenderErrorText(NoRoom(need: need, free: free).message)
    }
    for name in Self.missingTextFonts(doc) { _ = await FontDownloads.fetchText(name) }
    let media = await VideoCover.withStickers(doc, store.media)
    for i in doc.texts.indices {
      if var type = doc.texts[i].typography, type.runs?.contains(where: { $0.font.map(Self.fontMissing) ?? false }) == true {
        type.runs = type.runs?.map { r in var r = r; if r.font.map(Self.fontMissing) ?? false { r.font = nil }; return r }
        doc.texts[i].typography = type
      }
      guard let name = doc.texts[i].font, Self.fontMissing(name) else { continue }
      doc.texts[i].font = nil
    }
    UIApplication.shared.isIdleTimerDisabled = true
    defer { UIApplication.shared.isIdleTimerDisabled = false }
    do {
      let drawn = doc.motion != nil || doc.graphics != nil || doc.hasHTMLGraphics
      let (r, hf) = try await EditRendering.renderer(doc, media: media, requireGraphics: drawn)
      defer { hf?.remove(); progress = nil; rangeProgress = nil }
      var ro = RenderOptions()
      ro.scale = export.scale
      ro.from = lo
      ro.to = hi
      ro.videoBitrate = export.renderBitrate
      ro.constantBitrate = export.constantBitrate
      ro.evenSize = !settings.isCustom
      ro.hdr = settings.savesHDR
      let report = try await Renderer.offMain {
        try await r.render(to: url, options: ro) { p in Task { @MainActor in self.progress = p; self.rangeProgress = p } }
      }
      let summary = RenderSummary(seconds: report.seconds, lufs: report.lufs, renderSeconds: report.renderSeconds, detail: "range export", truePeak: report.truePeak)
      return (url, summary)
    } catch {
      try? FileManager.default.removeItem(at: folder)
      if ExportSettings.isOutOfSpace(error) {
        throw RenderErrorText("There wasn't enough free space to export this video. Free up some space or lower the bitrate/resolution and try again.")
      }
      if verdict == .refused, !(error is CancellationError) {
        throw RenderErrorText(Self.encoderRefusal(export))
      }
      throw error
    }
  }

  /// Adopts a finished full-timeline Mac desktop MP4 into `renders/` as the current project version when it matches
  /// `edit.json` byte-for-byte (ignoring cover and beat marks), so saving `edit.json` on Mac Export doesn't immediately
  /// re-render the exact same video a second time. Returns `true` when `renders/` now holds a matching version.
  @discardableResult
  func adoptDesktopExportVersion(_ store: ProjectStore, renderedFile: URL, summary: RenderSummary, renderedEditData: Data) -> Bool {
    let fm = FileManager.default
    guard fm.fileExists(atPath: renderedFile.path),
          let rawEdit = try? Data(contentsOf: store.editURL),
          let renderedNormalized = try? store.renderEditData(renderedEditData),
          let diskRenderEdit = try? store.renderEditData(rawEdit) else { return false }
    let edit = RenderCaptions.filled(diskRenderEdit, store: store)
    guard Self.withoutCover(renderedNormalized) == Self.withoutCover(edit) else { return false }
    let settings = store.settings
    let data = Self.renderStamp(edit: edit, quality: settings.renderKey, media: store.media)
    let renders = store.dir.appendingPathComponent("renders")
    if let prev = Self.currentStamp(renders: renders, stamp: data),
       Self.cachedCurrentRender(in: renders, stamp: prev) != nil {
      return true
    }
    do {
      try fm.createDirectory(at: renders, withIntermediateDirectories: true)
      var stamp = Int(Date().timeIntervalSince1970)
      var url = renders.appendingPathComponent("edit-\(stamp).mp4")
      while fm.fileExists(atPath: url.path) {
        stamp += 1
        url = renders.appendingPathComponent("edit-\(stamp).mp4")
      }
      try fm.copyItem(at: renderedFile, to: url)
      addVersion(.init(
        file: url.lastPathComponent,
        created: Date(),
        seconds: summary.seconds,
        withGraphics: true,
        editHash: SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined(),
        quality: settings.quality,
        lufs: summary.lufs,
        truePeak: summary.truePeak
      ), store: store, edit: edit)
      renderFailures[store.name] = nil
      let kept = Set(Self.readVersions(renders).map(\.file))
      if let safeRenders = Self.verifiedRendersDirectory(renders, requireExists: true) {
        for f in (try? fm.contentsOfDirectory(at: safeRenders, includingPropertiesForKeys: nil)) ?? []
        where f.pathExtension == "mp4" && f.lastPathComponent.hasPrefix("edit-") && !kept.contains(f.lastPathComponent) {
          if let safeFile = Self.safeVersionFileURL(f.lastPathComponent, in: renders) {
            try? fm.removeItem(at: safeFile)
          }
        }
      }
      if store.name == versionsStore?.name {
        latest = url; latestEdit = data; last = summary; latestIncludesGraphics = true
      }
      if let latestEditURL = Self.safeVersionFileURL("latest-edit.json", in: renders) {
        try? data.write(to: latestEditURL)
      }
      Task { await VideoCover.refresh(store) }
      return true
    } catch {
      return false
    }
  }

  /// Folders an earlier run left in tmp (the app was closed before they were cleared): those over an hour old go.
  nonisolated static func clearOldFolders(prefix: String, olderThan age: TimeInterval = 3600) {
    let tmp = FileManager.default.temporaryDirectory
    for folder in (try? FileManager.default.contentsOfDirectory(at: tmp, includingPropertiesForKeys: [.creationDateKey])) ?? []
    where folder.lastPathComponent.hasPrefix(prefix) {
      guard let made = try? folder.resourceValues(forKeys: [.creationDateKey]).creationDate, Date().timeIntervalSince(made) > age else { continue }
      try? FileManager.default.removeItem(at: folder)
    }
  }

  /// A project's imported file, as it is: copied to Downloads/VidAgent Open, keeping its type.
  func saveMedia(_ url: URL, photo: Bool) async throws -> String {
    let downloads = try FileManager.default.url(for: .downloadsDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    let folder = downloads.appendingPathComponent("VidAgent Open", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let ext = url.pathExtension.isEmpty ? "" : ".\(url.pathExtension)"
    let file = "\(url.deletingPathExtension().lastPathComponent)-\(UUID().uuidString.prefix(8))\(ext)"
    try await Task.detached(priority: .userInitiated) {
      try FileManager.default.copyItem(at: url, to: folder.appendingPathComponent(file))
    }.value
    return "Saved to Downloads/VidAgent Open"
  }

  /// `cover`: a picture to add right before the video (its cover), so they sit side by side.
  func saveToPhotos(_ url: URL, photo: Bool = false, cover: URL? = nil, kept: String = "Your rendered video remains in VidAgent.") async throws {
    // performChanges does not request access. Ask only for adding the finished video,
    // never for read access to the person's existing photo library.
    var access = PHPhotoLibrary.authorizationStatus(for: .addOnly)
    if access == .notDetermined {
      access = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
    }
    guard access == .authorized || access == .limited else {
      let settings = "System Settings > Privacy & Security > Photos"
      throw RenderErrorText("VidAgent needs permission to add it to Photos. Allow access in \(settings), then try saving again. \(kept)")
    }
    try await PHPhotoLibrary.shared().performChanges {
      if let cover { PHAssetCreationRequest.creationRequestForAssetFromImage(atFileURL: cover) }
      if photo { PHAssetCreationRequest.creationRequestForAssetFromImage(atFileURL: url) }
      else { PHAssetCreationRequest.creationRequestForAssetFromVideo(atFileURL: url) }
    }
  }

  /// The edit's graphics alone (captions, titles, cards, text) at their times, as a see-through MOV (HEVC with
  /// alpha), for people who finish their video in another editor. Saved where a video export goes.
  func exportGraphics(_ store: ProjectStore) async throws -> String {
    await acquire(); defer { release() }
    var doc = try DeviceTools.graphicsOnly(try store.editDocument(), "graphics")
    // its texts' Google fonts, as for a whole video's export (Renderer draws one that isn't here in the default font)
    for name in Self.missingTextFonts(doc) { _ = await FontDownloads.fetchText(name) }
    let drawn = doc.motion != nil || doc.graphics != nil || doc.hasHTMLGraphics
    guard drawn || !doc.texts.isEmpty else { throw RenderErrorText("This video has no graphics or captions to export.") }
    doc.background = "#00000000"
    let (r, hf) = try await EditRendering.renderer(doc, media: store.media, requireGraphics: drawn)
    defer { hf?.remove(); progress = nil }
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("graphics-\(UUID().uuidString).mov")
    defer { try? FileManager.default.removeItem(at: url) }
    var o = RenderOptions(); o.alpha = true; o.audio = false
    _ = try await Renderer.offMain { try await r.render(to: url, options: o) { p in Task { @MainActor in self.progress = p } } }
    return try await saveVideo(url, name: "\(store.title) graphics")
  }

  func export(_ store: ProjectStore) async throws -> VideoExportResult {
    if cutoutJobs.hasActiveRemoveBGJob(dir: store.dir) {
      beginCutoutWait(store.name)
      defer { endCutoutWait(store.name) }
      await cutoutJobs.awaitPendingJobs(for: store.dir)
      try Task.checkCancellation()
    }
    await acquire(); defer { release() }
    let edit = RenderCaptions.filled(try store.renderEditData(try Data(contentsOf: store.editURL)), store: store)
    await Self.fetchTextFonts(edit)
    let settings = store.settings
    let data = Self.renderStamp(edit: edit, quality: settings.renderKey, media: store.media)
    // the render of this exact edit (with its graphics) is already the final file
    if let kept = keptRender(store, stamp: data) {
      let report = await keptSummary(kept, renders: store.dir.appendingPathComponent("renders"))
      return VideoExportResult(report: report, savedDescription: try await saveFinished(kept, store))
    }
    defer { progress = nil }
    let (report, url) = try await renderVersion(store, edit: edit, stamp: data, requireGraphics: true, settings: settings, saving: true)
    return VideoExportResult(report: report, savedDescription: try await saveFinished(url, store))
  }

  /// Not enough free space for a render: a Save says so in words; a render in the background just doesn't start.
  struct NoRoom: LocalizedError {
    var need: Int64, free: Int64
    var errorDescription: String? { message }
    var message: String {
      "There isn't room to save this video: it needs about \(ExportSettings.sizeText(need)) free and this Mac has \(ExportSettings.sizeText(free)). Free up some space, or lower the bitrate or resolution in the export settings."
    }
  }
  /// The free space where the project is (the plain figure when the "important usage" one is 0).
  nonisolated static func freeSpace(_ folder: URL) -> Int64? {
    let values = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
    let important = values?.volumeAvailableCapacityForImportantUsage ?? 0
    let free = important > 0 ? important : values?.volumeAvailableCapacity.map(Int64.init) ?? 0
    return free > 0 ? free : nil
  }
  nonisolated static func encoderRefusal(_ e: ExportSettings) -> String {
    "This Mac couldn't save a video \(e.width) × \(e.height) at \(e.fps) frames a second. Pick a lower resolution or frame rate in the export settings."
  }
  /// A warning for the export settings panel, worked out off the main thread: the encoder said no, or the whole render
  /// (as if nothing were rendered yet) wouldn't fit. A warning only: Save still tries.
  nonisolated static func exportWarning(seconds: Double, export: ExportSettings, folder: URL) -> String? {
    guard seconds > 0 else { return nil }
    if ExportSettings.encoderVerdict(width: export.width, height: export.height, fps: export.fps, bitsPerSecond: export.videoBitsPerSecond) == .refused {
      return "This Mac may not be able to save a video \(export.width) × \(export.height) at \(export.fps) frames a second. Save will still try."
    }
    let need = ExportSettings.spaceNeeded(missingSeconds: seconds, totalSeconds: seconds, bitsPerSecond: export.videoBitsPerSecond)
    if let free = freeSpace(folder), free < need {
      return "There may not be room: this needs up to \(ExportSettings.sizeText(need)) free and this Mac has \(ExportSettings.sizeText(free))."
    }
    return nil
  }

  /// The finished render copied to Downloads/VidAgent, with room for the copy checked first and a full disk
  /// said in words. The render stays in VidAgent as its version either way, so saving again reuses it.
  private func saveFinished(_ url: URL, _ store: ProjectStore) async throws -> String {
    let size = Int64((try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0)
    let need = size + 20_000_000
    if let free = Self.freeSpace(store.dir), free < need {
      throw RenderErrorText(NoRoom(need: need, free: free).message + " The video is rendered and kept in VidAgent: saving again uses it.")
    }
    do { return try await saveVideo(url, name: store.title, cover: await currentCover(store)) }
    catch where ExportSettings.isOutOfSpace(error) {
      throw RenderErrorText("There wasn't room to save a copy of this video. Free up some space and save again: the video is rendered and kept in VidAgent, so it won't render again.")
    }
  }

  /// The video's cover picture as it is now: drawn again first if it's out of date (a render just made a new cut, the
  /// AI changed the cover), so an export saves the cover the app shows, not the one before.
  private func currentCover(_ store: ProjectStore) async -> URL? {
    await VideoCover.refresh(store)
    return VideoCover.picture(store.dir)
  }
}
