// Prepares imported clips in two passes (ClipAnalyzer.prepare, then readForAI). The first makes each clip ready to edit
// (its sound and pauses, which way is up, previews, the editing copy), three clips at a time, in a plain Task (a Mac
// keeps running when the person switches apps).
// The second pass reads what only the AI uses (what's said, faces, text, what's seen) once every clip is ready to edit,
// two clips at a time, in the background, and never holds anything up: the clips the AI or captions need now are read
// first (readyForAI), even while others are still being prepared.
import Foundation
import Observation
import VideoAgentCore

@MainActor @Observable
final class AnalysisRunner {
  static let shared = AnalysisRunner()

  typealias Analyzer = (URL, String, URL, @escaping @Sendable (Stage, Double) -> Void) async throws -> ClipAnalysis
  typealias Reader = (ClipAnalysis, URL, URL, @escaping @Sendable (Stage, Double) -> Void) async throws -> ClipAnalysis
  @ObservationIgnored private let analyze: Analyzer
  @ObservationIgnored private let reader: Reader
  /// Clips made ready to edit at once, and read for the AI at once.
  @ObservationIgnored let width: Int
  @ObservationIgnored let readWidth: Int
  static let defaultWidth = 3, defaultReadWidth = 2
  /// Projects actively preparing clips or reading AI metadata (observable for the Tasks pill).
  private(set) var activeProjects: Set<String> = []
  /// Projects where the user explicitly requested full-project preparation (`start`/`prepareForAI`),
  /// as opposed to scoped on-demand preparation for specific clips requested by Captions or a tool (`readyForAI`).
  @ObservationIgnored private var fullProjects: Set<String> = []
  @ObservationIgnored private var waiting: [ProjectStore] = []
  @ObservationIgnored private var running = false
  @ObservationIgnored private var cancelled = false
  @ObservationIgnored private var activePrepareTasks: [String: [UUID: Task<Bool, Never>]] = [:]
  @ObservationIgnored private var activeReadTasks: [String: [UUID: Task<Void, Never>]] = [:]
  /// Monotonic counter incremented whenever a project is cancelled so in-flight work stops publishing even if a
  /// replacement project later reuses the same folder name.
  @ObservationIgnored private var cancelledProjectGenerations: [String: Int] = [:]
  /// Stop what's running (Auto captions' Cancel): the clips being read keep what they had (`restoring`: each clip's status
  /// from before), their new readings dropped when they come.
  func cancelAll(restoring: [String: ClipStatus], in store: ProjectStore) {
    guard running, waiting.first === store else { return }     // queued behind another project: nothing of it has started
    cancelled = true
    dropping = restoring
  }
  func cancel(project name: String) {
    cancelledProjectGenerations[name, default: 0] += 1
    fullProjects.remove(name)
    if running, waiting.first?.name == name {
      cancelled = true
      if waiting.count > 1 {
        let head = waiting[0]
        waiting = [head] + waiting.dropFirst().filter { $0.name != name }
      }
    } else {
      waiting.removeAll { $0.name == name }
    }
    readers.removeAll { $0.name == name }
    wanted[name] = nil
    for k in readingNow where k.hasPrefix(name + "/") {
      droppingReads.insert(k)
    }
    if let tasks = activePrepareTasks.removeValue(forKey: name) {
      for task in tasks.values { task.cancel() }
    }
    if let tasks = activeReadTasks.removeValue(forKey: name) {
      for task in tasks.values { task.cancel() }
    }
    syncActiveProjects()
  }

  @ObservationIgnored private var dropping: [String: ClipStatus]?
  /// A cancelled read is still finishing the clips it was on: a new one has to wait for it.
  var stopping: Bool { dropping != nil }
  @ObservationIgnored private var draining = false
  @ObservationIgnored private(set) var runID = UUID()
  /// Store and project-cancel generation captured at `startNext()` schedule time so a `cancel(project:)` landing
  @ObservationIgnored private var scheduledRun: (id: UUID, store: ProjectStore, gen: Int)?

  init(width: Int = AnalysisRunner.defaultWidth, readWidth: Int = AnalysisRunner.defaultReadWidth,
       analyze: @escaping Analyzer = { url, id, dir, progress in
         try await ClipAnalyzer.prepare(url, id: id, into: dir, options: AnalysisRunner.options(for: dir), progress: progress)
       },
       read: @escaping Reader = { clip, url, dir, progress in
         try await ClipAnalyzer.readForAI(clip, from: url, options: AnalysisRunner.options(for: dir), progress: progress)
       }) {
    self.width = max(1, width)
    self.readWidth = max(1, readWidth)
    self.analyze = analyze
    self.reader = read
  }

  /// A project's analysis settings: the language it's spoken in, from its project.json.
  nonisolated static func options(for dir: URL) -> AnalysisOptions {
    struct Meta: Decodable { struct Settings: Decodable { var speechLanguage: String? }; var settings: Settings? }
    var o = AnalysisOptions()
    if let d = try? Data(contentsOf: dir.appendingPathComponent("project.json")),
       let id = (try? JSONDecoder().decode(Meta.self, from: d))?.settings?.speechLanguage, !id.isEmpty { o.locale = Locale(identifier: id) }
    return o
  }

  func prepareForAI(_ store: ProjectStore) {
    start(store)
  }

  /// Prepares only the specified clip IDs on demand (e.g. a clip imported by AI) without preparing unrelated clips.
  func prepareClips(_ ids: Set<String>, in store: ProjectStore) {
    guard !ids.isEmpty else { return }
    want(ids, nil, in: store)
    startWanted(store)
  }

  /// Stops active preparation and AI reading for `store`, returning any in-flight clips back to idle `.queued`.
  func cancelPreparation(for store: ProjectStore) {
    fullProjects.remove(store.name)
    wanted[store.name] = nil
    for key in readingNow where key.hasPrefix(store.name + "/") {
      droppingReads.insert(key)
    }
    readers.removeAll { $0.name == store.name }
    if running, waiting.first === store {
      var restoring: [String: ClipStatus] = [:]
      for c in store.clips {
        if case .analyzing = c.status {
          restoring[c.id] = .queued
          store.setStatus(c.id, .queued)
        }
      }
      cancelAll(restoring: restoring, in: store)
    } else {
      waiting.removeAll { $0 === store }
    }
    syncActiveProjects()
  }

  /// Whether this project currently has active clip preparation or AI reading running.
  func isPreparing(_ store: ProjectStore) -> Bool {
    activeProjects.contains(store.name) || isReading(store)
  }

  private func hasAnalyzing(in store: ProjectStore) -> Bool {
    store.clips.contains { if case .analyzing = $0.status { return true }; return false }
  }

  private func hasQueuedWork(for store: ProjectStore) -> Bool {
    if fullProjects.contains(store.name) { return !store.queued.isEmpty }
    let wantedForStore = wanted[store.name] ?? [:]
    return store.queued.contains { wantedForStore[$0.id] != nil }
  }

  private func hasReadWork(for store: ProjectStore) -> Bool {
    let wantedForStore = wanted[store.name] ?? [:]
    if store.waitingForAI.contains(where: { c in
      wantedForStore[c.id].map { need in store.analysis(for: c.id)?.pendingForAI.contains(where: need.contains) == true } == true
    }) { return true }
    if fullProjects.contains(store.name) { return !store.waitingForAI.isEmpty }
    return false
  }

  private func syncActiveProjects() {
    var active = Set<String>()
    for s in waiting where hasQueuedWork(for: s) || hasAnalyzing(in: s) { active.insert(s.name) }
    if running, let first = waiting.first, !cancelled { active.insert(first.name) }
    for s in readers where hasReadWork(for: s) || hasAnalyzing(in: s) { active.insert(s.name) }
    for k in readingNow {
      if let name = k.split(separator: "/").first { active.insert(String(name)) }
    }
    if active != activeProjects { activeProjects = active }
  }

  /// Prepares every queued clip in `store` and then reads any remaining AI stages.
  func start(_ store: ProjectStore) {
    fullProjects.insert(store.name)
    defer { readForAI(store); syncActiveProjects() }
    guard !store.queued.isEmpty else { return }
    if !waiting.contains(where: { $0 === store }) { waiting.append(store) }
    startNext()
  }

  /// Scoped on-demand start used by `readyForAI` so Captions or an AI tool only prepares the exact clips it needs
  /// without triggering full-project preparation of unrelated clips.
  private func startWanted(_ store: ProjectStore) {
    defer { readForAI(store); syncActiveProjects() }
    guard hasQueuedWork(for: store) else { return }
    if !waiting.contains(where: { $0 === store }) { waiting.append(store) }
    startNext()
  }

  private func startNext() {
    guard !running else { syncActiveProjects(); return }
    waiting.removeAll { !hasQueuedWork(for: $0) }
    guard let store = waiting.first else { syncActiveProjects(); return }
    running = true
    cancelled = false
    dropping = nil
    runID = UUID()
    let id = runID
    scheduledRun = (id: id, store: store, gen: cancelledProjectGenerations[store.name] ?? 0)
    syncActiveProjects()
    Task { await run(id: id) }
  }

  /// A run that starts late must not finish (or cancel) another run.
  private func run(id: UUID) async {
    guard running, runID == id, !draining else { return }
    let scheduled = scheduledRun?.id == id ? scheduledRun : nil
    let drained = scheduled?.store ?? waiting.first
    let drainedGen = scheduled?.gen ?? (drained.map { cancelledProjectGenerations[$0.name] ?? 0 } ?? 0)
    let cancelledBeforeStart = drained.map { (cancelledProjectGenerations[$0.name] ?? 0) != drainedGen } ?? false
    if let drained, !cancelledBeforeStart { _ = await drain(store: drained, startGen: drainedGen) }
    dropping = nil                                      // whether or not it had a clip to drop, that run is over
    guard runID == id else { return }
    let wasCancelledForDeletion = drained.map { (cancelledProjectGenerations[$0.name] ?? 0) != drainedGen } ?? false
    if let drained, wasCancelledForDeletion {
      // Remove ONLY the cancelled store instance so a freshly restored/reopened ProjectStore with the same name stays queued.
      waiting.removeAll { $0 === drained }
    }
    if scheduledRun?.id == id { scheduledRun = nil }
    running = false
    if let drained, !hasQueuedWork(for: drained) {
      waiting.removeAll { $0 === drained }
      if fullProjects.contains(drained.name), drained.waitingForAI.isEmpty, !isReading(drained) {
        fullProjects.remove(drained.name)
      }
    }
    startNext()                                         // includes projects opened/imported while the previous one ran
    if let drained, !wasCancelledForDeletion,
       fullProjects.contains(drained.name) || !(wanted[drained.name]?.isEmpty ?? true) {
      readForAI(drained)                                // every clip ready to edit: the AI's readings next
    }
    pumpReads()
    syncActiveProjects()
  }

  /// How many clips to prepare at once now: one while a clip is being read for the AI (the AI asked for it: they share
  /// the memory).
  private var allowedWidth: Int {
    if !readingNow.isEmpty { return 1 }
    return width
  }

  /// Makes the queued clips ready to edit, `width` at a time; returns false if it was cancelled first.
  private func drain(store: ProjectStore, startGen: Int) async -> Bool {
    guard !draining else { return true }
    draining = true
    defer { draining = false }
    var stopped = false
    await withTaskGroup(of: Bool.self) { group in
      var active = 0
      while true {
        if cancelled || (cancelledProjectGenerations[store.name] ?? 0) != startGen { stopped = true }
        let wantedForStore = wanted[store.name] ?? [:]
        let allowAllQueued = fullProjects.contains(store.name)
        if !stopped, active < allowedWidth,
           let clip = store.queued.first(where: { wantedForStore[$0.id] != nil }) ?? (allowAllQueued ? store.queued.first : nil) {
          guard begin(clip, in: store) else { continue }
          active += 1
          let token = UUID()
          let childTask = Task { await self.prepare(clip, in: store, cancelGeneration: startGen) }
          activePrepareTasks[store.name, default: [:]][token] = childTask
          group.addTask {
            let ok = await childTask.value
            await MainActor.run { self.activePrepareTasks[store.name]?.removeValue(forKey: token) }
            return ok
          }
          continue
        }
        guard active > 0, let ok = await group.next() else { break }
        active -= 1
        if !ok { stopped = true }
      }
    }
    if (cancelledProjectGenerations[store.name] ?? 0) != startGen {
      // Remove ONLY the cancelled store instance so a newly reopened store for a restored project is never dropped.
      waiting.removeAll { $0 === store }
      return false
    }
    if stopped || cancelled { return false }
    return true
  }

  /// Takes a clip off the queue to prepare it; false when it's set aside instead (it got the app killed twice while being
  /// prepared: it's set aside rather than crashing every launch).
  private func begin(_ clip: ImportedClip, in store: ProjectStore) -> Bool {
    let tries = "analyzeTries:\(store.name)/\(clip.id)"
    let attempt = UserDefaults.standard.integer(forKey: tries) + 1
    if attempt > 2 {
      UserDefaults.standard.removeObject(forKey: tries)
      store.setStatus(clip.id, .failed("VidAgent couldn't prepare this clip on this Mac."))
      return false
    }
    UserDefaults.standard.set(attempt, forKey: tries)
    store.setStatus(clip.id, .analyzing("starting", 0))
    return true
  }

  /// Verifies that `dir` still exists on disk as a real non-symlink directory with the same inode identity (must be
  /// called under `ProjectLibrary.trashLock` before publishing staged analysis files).
  nonisolated private static func isVerifiedLiveProjectDir(_ dir: URL, expectedFolderIdentity: String?) -> Bool {
    let stdDir = dir.standardizedFileURL
    var st = stat()
    guard lstat(stdDir.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { return false }
    guard let expectedFolderIdentity, !expectedFolderIdentity.isEmpty,
          ProjectLibrary.folderIdentity(at: stdDir) == expectedFolderIdentity else {
      return false
    }
    return true
  }

  /// Publishes staged `thumbs/` and `proxies/` artifacts into an already-verified live `projectDir` without ever
  /// creating intermediate parent directories or following symlinks, and verifies every artifact referenced by
  /// `result` exists cleanly on disk (must be called under `ProjectLibrary.trashLock`).
  nonisolated private static func publishStagedArtifacts(from stagingDir: URL, to projectDir: URL, expecting result: ClipAnalysis) -> Bool {
    let fm = FileManager.default
    let realProject = projectDir.resolvingSymlinksInPath().standardizedFileURL
    for sub in ["thumbs", "proxies"] {
      let srcSub = stagingDir.appendingPathComponent(sub, isDirectory: true)
      var srcSubSt = stat()
      guard lstat(srcSub.path, &srcSubSt) == 0, (srcSubSt.st_mode & S_IFMT) == S_IFDIR else { continue }
      let files: [URL]
      do {
        files = try fm.contentsOfDirectory(at: srcSub, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
      } catch {
        return false
      }
      guard !files.isEmpty else { continue }
      let dstSub = projectDir.appendingPathComponent(sub, isDirectory: true).standardizedFileURL
      var dstSubSt = stat()
      if lstat(dstSub.path, &dstSubSt) == 0 {
        guard (dstSubSt.st_mode & S_IFMT) == S_IFDIR,
              dstSub.resolvingSymlinksInPath().standardizedFileURL.deletingLastPathComponent() == realProject else {
          return false
        }
      } else {
        do {
          try fm.createDirectory(at: dstSub, withIntermediateDirectories: false)
        } catch {
          return false
        }
      }
      let realDstSub = dstSub.resolvingSymlinksInPath().standardizedFileURL
      for file in files {
        let name = file.lastPathComponent
        guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/"), !name.contains("\\"), !name.contains("\0") else { continue }
        var fSt = stat()
        guard lstat(file.path, &fSt) == 0, (fSt.st_mode & S_IFMT) == S_IFREG else { continue }
        let target = dstSub.appendingPathComponent(name, isDirectory: false).standardizedFileURL
        guard target.deletingLastPathComponent() == dstSub else { return false }
        var tSt = stat()
        if lstat(target.path, &tSt) == 0 {
          guard (tSt.st_mode & S_IFMT) == S_IFREG,
                target.resolvingSymlinksInPath().standardizedFileURL.deletingLastPathComponent() == realDstSub else {
            return false
          }
          try? fm.removeItem(at: target)
        }
        do {
          try fm.moveItem(at: file, to: target)
        } catch {
          return false
        }
      }
    }
    for thumb in result.thumbnails {
      guard ProjectLibrary.verifiedProjectThumbURL(thumb.file, in: projectDir) != nil else { return false }
    }
    if let proxy = result.proxy {
      guard ProjectLibrary.verifiedProjectProxyURL(proxy, in: projectDir) != nil else { return false }
    }
    return true
  }

  /// Stable `(device, inode)` identity of a regular non-symlink source file so analysis cannot publish thumbnails or
  /// proxies for a clip whose media file was removed or replaced during preparation.
  nonisolated private static func regularFileIdentity(at url: URL) -> String? {
    var st = stat()
    guard lstat(url.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return nil }
    return "\(st.st_dev):\(st.st_ino)"
  }

  /// One clip made ready to edit. False when its reading was dropped (Cancel) or the project was trashed/deleted.
  private func prepare(_ clip: ImportedClip, in store: ProjectStore, cancelGeneration: Int) async -> Bool {
    let tries = "analyzeTries:\(store.name)/\(clip.id)"
    defer { UserDefaults.standard.removeObject(forKey: tries) }
    let startFID = ProjectLibrary.folderIdentity(at: store.dir)
    let startSourceID = Self.regularFileIdentity(at: clip.file)
    guard !Task.isCancelled,
          (cancelledProjectGenerations[store.name] ?? 0) == cancelGeneration,
          Self.isVerifiedLiveProjectDir(store.dir, expectedFolderIdentity: startFID),
          store.clips.contains(where: { $0.id == clip.id && $0.file.standardizedFileURL == clip.file.standardizedFileURL }) else {
      return false
    }
    // Stage analyzer output inside the app's verified temp staging folder so `ClipAnalyzer.prepare` can never recreate
    // a trashed/deleted project dir.
    let storeDir = store.dir
    guard let stagingDir: URL = ProjectLibrary.trashLock.withLock({
      guard Self.isVerifiedLiveProjectDir(storeDir, expectedFolderIdentity: startFID),
            let root = ProjectLibrary.tempStagingRoot(prefix: "va-analyze-staging", create: true) else {
        return nil
      }
      let dir = root.appendingPathComponent("job-\(UUID().uuidString)", isDirectory: true)
      do {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        return dir
      } catch {
        return nil
      }
    }) else {
      return false
    }
    defer { try? FileManager.default.removeItem(at: stagingDir) }
    for metaName in ["project.json"] {
      let src = store.dir.appendingPathComponent(metaName)
      var st = stat()
      if lstat(src.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG {
        try? FileManager.default.copyItem(at: src, to: stagingDir.appendingPathComponent(metaName))
      }
    }
    do {
      let id = clip.id
      let result = try await analyze(clip.file, id, stagingDir) { stage, p in
        FileHandle.standardError.write("[analyze] \(id) \(stage.rawValue) \(Int(p * 100))% · \(MemoryUse.footprintMB) MB used, \(MemoryUse.availableMB) MB left\n".data(using: .utf8)!)
        Task { @MainActor in
          // only while it's being prepared: reports are sent unordered, and one that lands after the clip has finished
          // set it back to preparing for good, so Save (which waits for every clip to be done) sat out its whole wait
          guard !Task.isCancelled,
                (self.cancelledProjectGenerations[store.name] ?? 0) == cancelGeneration,
                case .analyzing? = store.clips.first(where: { $0.id == id })?.status else { return }
          store.setStatus(id, .analyzing(stage.rawValue, p))
        }
      }
      guard !Task.isCancelled, (cancelledProjectGenerations[store.name] ?? 0) == cancelGeneration else {
        return false
      }
      if let before = dropping?[clip.id] { store.setStatus(clip.id, before); return false }
      // Revalidate clip membership in `store.clips` BEFORE publishing staged artifacts so removing a clip during
      // preparation never installs orphaned thumbnails or playable proxies into the project folder.
      guard let liveClip = store.clips.first(where: { $0.id == clip.id }),
            liveClip.file.standardizedFileURL == clip.file.standardizedFileURL else {
        return false
      }
      enum PublishOutcome { case notLive, publishFailed, ok }
      let publishOutcome: PublishOutcome = ProjectLibrary.trashLock.withLock {
        guard Self.isVerifiedLiveProjectDir(store.dir, expectedFolderIdentity: startFID) else {
          return .notLive
        }
        if let startSourceID {
          guard Self.regularFileIdentity(at: clip.file) == startSourceID else { return .notLive }
        }
        return Self.publishStagedArtifacts(from: stagingDir, to: store.dir, expecting: result) ? .ok : .publishFailed
      }
      switch publishOutcome {
      case .notLive:
        return false
      case .publishFailed:
        store.setStatus(clip.id, .failed("VidAgent couldn't save prepared files for this clip."))
        return true
      case .ok:
        break
      }
      store.save(result)
      if wanted[store.name]?[clip.id] != nil { readForAI(store) }     // the AI is waiting for this one
    } catch {
      guard !Task.isCancelled, (cancelledProjectGenerations[store.name] ?? 0) == cancelGeneration else {
        return false
      }
      if let before = dropping?[clip.id] { store.setStatus(clip.id, before); return false }
      let stillLive = ProjectLibrary.trashLock.withLock {
        Self.isVerifiedLiveProjectDir(store.dir, expectedFolderIdentity: startFID)
      }
      if stillLive { store.setStatus(clip.id, .failed(error.localizedDescription)) }
    }
    return true
  }

  /// How far through being made ready to edit a clip is at this step.
  static func fraction(_ stage: Stage, _ p: Double) -> Double {
    let steps = Stage.forEditing
    let i = Double(steps.firstIndex(of: stage) ?? steps.count - 1)
    return min(1, (i + min(max(p, 0), 1)) / Double(steps.count))
  }

  // MARK: The second pass: for the AI

  /// Projects with clips to read for the AI, oldest first.
  @ObservationIgnored private var readers: [ProjectStore] = []
  /// Clips the AI or captions need now, by project, with the readings they need: read before the rest (only those
  /// readings, the others later), even while other clips are still being prepared.
  @ObservationIgnored private var wanted: [String: [String: Set<Stage>]] = [:]
  private func want(_ ids: Set<String>, _ need: Set<Stage>?, in store: ProjectStore) {
    for id in ids { wanted[store.name, default: [:]][id, default: []].formUnion(need ?? Set(Stage.forAI)) }
  }
  /// "project/clip" being read now.
  private(set) var readingNow: Set<String> = []
  /// Reads whose answer is dropped when it comes (put back as they were meanwhile, or asked for again).
  @ObservationIgnored private var droppingReads: Set<String> = []
  @ObservationIgnored private var readLoopRunning = false
  private static func key(_ store: ProjectStore, _ id: String) -> String { "\(store.name)/\(id)" }
  /// Clips are being made ready to edit (or are about to be): the AI's readings wait for them.
  private var preparing: Bool { running || waiting.contains { hasQueuedWork(for: $0) } }

  /// Reads the project's clips still waiting for the AI, in the background, once every clip is ready to edit.
  func readForAI(_ store: ProjectStore) {
    let hasWork = hasReadWork(for: store) || hasQueuedWork(for: store) || hasAnalyzing(in: store)
    if let i = readers.firstIndex(where: { $0.name == store.name }) {
      // the same project opened again (a new store for it): read into the one that's asking, unless the other is mid-read
      if readers[i] !== store, !isReading(readers[i]) { readers[i] = store }
    } else if hasWork {
      readers.append(store)
    }
    pumpReads()
    syncActiveProjects()
  }

  /// The AI (or captions) needs these clips' readings (nil: all the project's; `need`: only these readings, nil all of
  /// them): they're read before the rest, and this returns once each has them (or failed), `timeout` passes, `stop` says
  /// so or the task is cancelled. `progress` hears how many of them are ready. True when all are.
  @discardableResult
  func readyForAI(_ ids: Set<String>? = nil, need: Set<Stage>? = nil, in store: ProjectStore, timeout: Duration = .seconds(90),
                  stop: () -> Bool = { false }, progress: (Int, Int) -> Void = { _, _ in }) async -> Bool {
    let want = ids ?? Set(store.clips.map(\.id))
    func missing() -> Set<String> { want.filter { !store.isReadyForAI($0, need: need) } }
    let first = missing()
    progress(want.count - first.count, want.count)
    if first.isEmpty { return true }
    self.want(first, need, in: store)
    startWanted(store)                                 // (only requested clips are prepared and read unless full prep was started)
    let deadline = ContinuousClock.now + timeout
    while true {
      try? await Task.sleep(for: .milliseconds(200))
      let m = missing()
      progress(want.count - m.count, want.count)
      if m.isEmpty { return true }
      if stop() || Task.isCancelled || ContinuousClock.now >= deadline { return false }
      if !readLoopRunning { readForAI(store) }
    }
  }

  /// Reads these clips' `stages` for the AI again, before the rest (Auto captions in another language: what's said).
  func reread(_ ids: Set<String>, _ stages: [Stage], in store: ProjectStore) {
    for id in ids where readingNow.contains(Self.key(store, id)) { droppingReads.insert(Self.key(store, id)) }
    store.markForAI(ids, stages)
    want(ids, Set(stages), in: store)
    readForAI(store)
  }

  /// Auto captions' Cancel: what's being read of these clips is dropped when it comes (they're put back as they were).
  func dropReads(_ ids: Set<String>, in store: ProjectStore) {
    for id in ids where readingNow.contains(Self.key(store, id)) { droppingReads.insert(Self.key(store, id)) }
    for id in ids { wanted[store.name]?[id] = nil }
  }

  /// Whether this project's clips are being read for the AI now.
  func isReading(_ store: ProjectStore) -> Bool { readingNow.contains { $0.hasPrefix(store.name + "/") } }

  private func pumpReads() {
    guard !readLoopRunning else { return }
    readLoopRunning = true
    Task { await readLoop() }
  }

  private func readLoop() async {
    await withTaskGroup(of: Void.self) { group in
      var active = 0
      while true {
        if active < readWidth, let next = nextRead() {
          let (store, clip) = next
          let projectGen = cancelledProjectGenerations[store.name] ?? 0
          readingNow.insert(Self.key(store, clip.id))
          syncActiveProjects()
          active += 1
          let token = UUID()
          let childTask = Task { await self.read(clip, in: store, cancelGeneration: projectGen) }
          activeReadTasks[store.name, default: [:]][token] = childTask
          group.addTask {
            await childTask.value
            await MainActor.run { self.activeReadTasks[store.name]?.removeValue(forKey: token) }
          }
          continue
        }
        guard active > 0 else { break }
        await group.next()
        active -= 1
      }
    }
    readLoopRunning = false
    syncActiveProjects()
  }

  /// The next clip to read: one the AI is waiting for first, then (once no clip is being prepared) the rest in order
  /// for projects where full AI preparation was explicitly requested.
  private func nextRead() -> (ProjectStore, ImportedClip)? {
    readers.removeAll { r in
      let fid = ProjectLibrary.folderIdentity(at: r.dir)
      if !Self.isVerifiedLiveProjectDir(r.dir, expectedFolderIdentity: fid) { return true }
      let done = !hasReadWork(for: r) && !hasQueuedWork(for: r) && !hasAnalyzing(in: r) && !isReading(r)
      if done && fullProjects.contains(r.name) && r.clips.allSatisfy({ r.isReadyForAI($0.id) }) {
        fullProjects.remove(r.name)
      }
      return done
    }
    for store in readers {
      let want = wanted[store.name] ?? [:]
      if let c = store.waitingForAI.first(where: { c in
        !readingNow.contains(Self.key(store, c.id)) && want[c.id].map { need in store.analysis(for: c.id)?.pendingForAI.contains(where: need.contains) == true } == true
      }) { return (store, c) }
    }
    guard !preparing else { return nil }
    for store in readers where fullProjects.contains(store.name) {
      if let c = store.waitingForAI.first(where: { !readingNow.contains(Self.key(store, $0.id)) }) { return (store, c) }
    }
    return nil
  }

  /// Drops an invalid/trashed store from `readers` so `readLoop` never re-selects it in a tight loop.
  private func pruneInvalidReader(_ store: ProjectStore) {
    readers.removeAll { $0 === store }
    if !readers.contains(where: { $0.name == store.name }) {
      wanted[store.name] = nil
    }
  }

  /// One clip read for the AI, merged into its analysis. A clip whose reading fails, or got the
  /// app killed twice, is given up on, so the AI goes on with what's there rather than waiting for it.
  private func read(_ clip: ImportedClip, in store: ProjectStore, cancelGeneration: Int) async {
    let key = Self.key(store, clip.id)
    defer {
      readingNow.remove(key)
      if let need = wanted[store.name]?[clip.id], store.isReadyForAI(clip.id, need: need) { wanted[store.name]?[clip.id] = nil }
      if fullProjects.contains(store.name), !hasQueuedWork(for: store), store.waitingForAI.isEmpty, !isReading(store) {
        fullProjects.remove(store.name)
      }
      syncActiveProjects()
    }
    let startFID = ProjectLibrary.folderIdentity(at: store.dir)
    guard !Task.isCancelled,
          (cancelledProjectGenerations[store.name] ?? 0) == cancelGeneration,
          Self.isVerifiedLiveProjectDir(store.dir, expectedFolderIdentity: startFID) else {
      pruneInvalidReader(store)
      return
    }
    guard var before = store.analysis(for: clip.id), !before.readyForAI else { return }
    // asked for only some readings (captions: what's said): just those now, the rest later
    var stages = before.pendingForAI
    if let need = wanted[store.name]?[clip.id] {
      let only = stages.filter(need.contains)
      if !only.isEmpty { stages = only }
    }
    before.aiPending = stages.map(\.rawValue)
    let tries = "readTries:\(key)"
    let attempt = UserDefaults.standard.integer(forKey: tries) + 1
    if attempt > 2 { UserDefaults.standard.removeObject(forKey: tries); store.giveUpForAI(clip.id); return }
    UserDefaults.standard.set(attempt, forKey: tries)
    defer { UserDefaults.standard.removeObject(forKey: tries) }
    do {
      let id = clip.id
      let r = try await reader(before, clip.file, store.dir) { stage, p in
        FileHandle.standardError.write("[read for AI] \(id) \(stage.rawValue) \(Int(p * 100))% · \(MemoryUse.footprintMB) MB used, \(MemoryUse.availableMB) MB left\n".data(using: .utf8)!)
      }
      if droppingReads.remove(key) != nil || Task.isCancelled || (cancelledProjectGenerations[store.name] ?? 0) != cancelGeneration { return }
      let stillLive = ProjectLibrary.trashLock.withLock {
        Self.isVerifiedLiveProjectDir(store.dir, expectedFolderIdentity: startFID)
      }
      guard stillLive else { pruneInvalidReader(store); return }
      store.saveForAI(r, stages: stages)
    } catch {
      if droppingReads.remove(key) != nil || Task.isCancelled || (cancelledProjectGenerations[store.name] ?? 0) != cancelGeneration { return }
      FileHandle.standardError.write("[read for AI] \(clip.id) failed: \(error)\n".data(using: .utf8)!)
      let stillLive = ProjectLibrary.trashLock.withLock {
        Self.isVerifiedLiveProjectDir(store.dir, expectedFolderIdentity: startFID)
      }
      if stillLive { store.giveUpForAI(clip.id) } else { pruneInvalidReader(store) }
    }
  }
}

/// How much memory the app uses and how much the system still allows (for the analysis log).
enum MemoryUse {
  static var footprintMB: Int {
    var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let r = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
    return r == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : -1
  }
  static var availableMB: Int { Int(os_proc_available_memory() / 1_048_576) }
}
