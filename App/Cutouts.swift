// Remove BG's masks made ahead (VideoAgentCore's Cutout.swift), also a person effect's (Person only's, with a face track
// beside them: VideoEffectsPerson.swift), kept in the project: cutouts/<clip>/<kind>_<from>_<to>.vamask
// (times in milliseconds), and where each brush stroke goes through the clip: cutouts/<clip>/<stroke id>.vastroke.
// ProjectStore.media hands them to every render ("cutout:<clip>:<kind>:<name>", "stroke:<clip>:<id>"). Making them is
// one job at a time for the whole app (CutoutJobs), reading the clip on the device. A finished job renders the video
// again, so a version made meanwhile catches up.
import Foundation
import AVFoundation
import CoreGraphics
import CoreImage
import VideoAgentCore

enum CutoutFiles {
  struct Entry { let clip: String, kind: String, from: Double, to: Double, url: URL }

  static func folder(_ dir: URL) -> URL { dir.appendingPathComponent("cutouts") }
  private static func clipFolder(_ dir: URL, _ clip: String) -> URL {
    folder(dir).appendingPathComponent(clip.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? clip)
  }

  /// Every mask file of the project.
  static func list(_ dir: URL) -> [Entry] {
    let fm = FileManager.default
    var out: [Entry] = []
    for c in (try? fm.contentsOfDirectory(at: folder(dir), includingPropertiesForKeys: nil)) ?? [] {
      let clip = c.lastPathComponent.removingPercentEncoding ?? c.lastPathComponent
      // (and the face tracks a person effect makes beside the masks: face_<from>_<to>.vaface, PersonFaces)
      for f in (try? fm.contentsOfDirectory(at: c, includingPropertiesForKeys: nil)) ?? [] where ["vamask", PersonFaces.fileExtension].contains(f.pathExtension) {
        let parts = f.deletingPathExtension().lastPathComponent.split(separator: "_")
        guard parts.count == 3, let a = Double(parts[1]), let b = Double(parts[2]) else { continue }
        out.append(Entry(clip: clip, kind: String(parts[0]), from: a / 1000, to: b / 1000, url: f))
      }
    }
    return out
  }

  /// The masks and the brush strokes' tracks as render media (single directory pass, fast bail when no cutouts exist).
  static func media(_ dir: URL) -> [String: URL] {
    let fm = FileManager.default
    let root = folder(dir)
    guard fm.fileExists(atPath: root.path),
          let clips = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil),
          !clips.isEmpty else { return [:] }
    var out: [String: URL] = [:]
    for c in clips {
      let clip = c.lastPathComponent.removingPercentEncoding ?? c.lastPathComponent
      guard let files = try? fm.contentsOfDirectory(at: c, includingPropertiesForKeys: nil) else { continue }
      for f in files {
        let ext = f.pathExtension
        if ext == "vamask" || ext == PersonFaces.fileExtension {
          let stem = f.deletingPathExtension().lastPathComponent
          let parts = stem.split(separator: "_")
          guard parts.count == 3, Double(parts[1]) != nil, Double(parts[2]) != nil else { continue }
          let key = Cutout.mediaKey(clip: clip, kind: String(parts[0]), name: stem)
          if out[key] == nil { out[key] = f }
        } else if ext == "vastroke" {
          let raw = f.deletingPathExtension().lastPathComponent
          let strokeID = raw.removingPercentEncoding ?? raw
          out[Cutout.strokeKey(clip: clip, id: strokeID)] = f
        }
      }
    }
    return out
  }

  /// The brush strokes' tracks (StrokeTracker), cutouts/<clip>/<encoded stroke id>.vastroke: by clip, then stroke.
  static func strokeFiles(_ dir: URL) -> [String: [String: URL]] {
    let fm = FileManager.default
    var out: [String: [String: URL]] = [:]
    for c in (try? fm.contentsOfDirectory(at: folder(dir), includingPropertiesForKeys: nil)) ?? [] {
      let clip = c.lastPathComponent.removingPercentEncoding ?? c.lastPathComponent
      for f in (try? fm.contentsOfDirectory(at: c, includingPropertiesForKeys: nil)) ?? [] where f.pathExtension == "vastroke" {
        let raw = f.deletingPathExtension().lastPathComponent
        let strokeID = raw.removingPercentEncoding ?? raw
        out[clip, default: [:]][strokeID] = f
      }
    }
    return out
  }

  static func strokeURL(_ dir: URL, clip: String, id: String) -> URL {
    let c = clipFolder(dir, clip)
    try? FileManager.default.createDirectory(at: c, withIntermediateDirectories: true)
    let safe = id.isEmpty ? "stroke" : (id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "stroke")
    return c.appendingPathComponent(safe + ".vastroke")
  }

  private static func strokeMetaURL(_ dir: URL, clip: String) -> URL {
    let c = clipFolder(dir, clip)
    try? FileManager.default.createDirectory(at: c, withIntermediateDirectories: true)
    return c.appendingPathComponent("strokes-meta.json")
  }

  static func strokeFingerprint(_ s: EditDocument.Stroke) -> String {
    let enc = JSONEncoder()
    enc.outputFormatting = [.sortedKeys]
    guard let d = try? enc.encode(s) else { return s.id }
    var h: UInt64 = 14695981039346656037
    for b in d { h ^= UInt64(b); h &*= 1099511628211 }
    return String(h, radix: 16)
  }

  static func readStrokeMeta(_ dir: URL, clip: String) -> [String: String] {
    guard let d = try? Data(contentsOf: strokeMetaURL(dir, clip: clip)),
          let m = try? JSONDecoder().decode([String: String].self, from: d) else { return [:] }
    return m
  }

  static func writeStrokeMeta(_ dir: URL, clip: String, stroke: EditDocument.Stroke) {
    var m = readStrokeMeta(dir, clip: clip)
    m[stroke.id] = strokeFingerprint(stroke)
    if let d = try? JSONEncoder().encode(m) {
      try? d.write(to: strokeMetaURL(dir, clip: clip), options: .atomic)
    }
  }

  /// Whether masks of `kind` already cover the clip's source seconds from…to.
  static func covered(_ dir: URL, clip: String, kind: String, from: Double, to: Double) -> Bool {
    list(dir).contains { $0.clip == clip && $0.kind == kind && $0.from <= from + 0.05 && $0.to >= to - 0.05 }
  }

  static func url(_ dir: URL, clip: String, kind: String, from: Double, to: Double) -> URL {
    let c = clipFolder(dir, clip)
    try? FileManager.default.createDirectory(at: c, withIntermediateDirectories: true)
    return c.appendingPathComponent("\(kind)_\(Int((from * 1000).rounded()))_\(Int((to * 1000).rounded())).\(kind == PersonFaces.kind ? PersonFaces.fileExtension : "vamask")")
  }

  /// The mask files of one clip and kind, opened (the preview's).
  static func open(_ dir: URL, clip: String, kind: String) -> [MaskFile] {
    openWithURLs(dir, clip: clip, kind: kind).map(\.file)
  }

  /// The mask files of one clip and kind with their standardized file URLs (for partial-snapshot deduplication).
  static func openWithURLs(_ dir: URL, clip: String, kind: String) -> [(url: URL, file: MaskFile)] {
    list(dir)
      .filter { $0.clip == clip && $0.kind == kind && $0.url.pathExtension == "vamask" }
      .compactMap { entry in (try? MaskFile(entry.url)).map { (entry.url.standardizedFileURL, $0) } }
  }

  /// Structured per-clip summary of precomputed `.vamask` ranges and `.vastroke` motion tracks on disk: which parts of
  /// each clip have cutout and custom-brush coverage.
  static func summary(_ dir: URL) -> [String: [String: Any]] {
    let entries = list(dir).filter { $0.url.pathExtension == "vamask" }
    let strokes = strokeFiles(dir)
    let clips = Set(entries.map(\.clip)).union(strokes.keys)
    var out: [String: [String: Any]] = [:]
    let r2 = { (v: Double) in (v * 100).rounded() / 100 }
    for clip in clips.sorted() {
      let masks = entries
        .filter { $0.clip == clip }
        .sorted { ($0.kind, $0.from, $0.to) < ($1.kind, $1.from, $1.to) }
        .map { ["kind": $0.kind, "from": r2($0.from), "to": r2($0.to)] as [String: Any] }
      let tracked = (strokes[clip].map { Array($0.keys).sorted() } ?? [])
      if !masks.isEmpty || !tracked.isEmpty {
        out[clip] = ["masks": masks, "trackedStrokes": tracked]
      }
    }
    return out
  }
}

/// The masks being made, one job at a time.
@MainActor @Observable
final class CutoutJobs {
  static let shared = CutoutJobs()

  struct Job: Equatable {
    let id = UUID()
    let dir: URL, clip: String, kind: String, from: Double, to: Double
    /// Following a brush stroke through the clip, instead of making masks.
    var stroke: EditDocument.Stroke?
    /// Asked for by an effect that follows the person (VideoEffectsPerson.swift), not by Remove BG: kept out of Remove
    /// BG's panel (its progress and failures) and its cancel, and not asked for again once it's failed.
    var forEffect = false
    var hd: Bool { kind.hasPrefix("hd") }
    /// User-facing Remove BG work: Auto/HD masks (`.vamask`) and Custom removal brush tracking (`.vastroke`),
    /// excluding background person-effect jobs.
    var isRemoveBG: Bool { !forEffect && kind != PersonFaces.kind }

    static func == (lhs: Self, rhs: Self) -> Bool {
      lhs.dir == rhs.dir && lhs.clip == rhs.clip && lhs.kind == rhs.kind
        && lhs.from == rhs.from && lhs.to == rhs.to
        && lhs.stroke == rhs.stroke && lhs.forEffect == rhs.forEffect
    }
  }

  /// Active Remove BG or brush-tracking status for a project's editor pill and background render card.
  struct ActiveStatus: Equatable {
    let label: String
    /// 0…1 while this project's job is actively running; nil while queued behind another job.
    let progress: Double?
    let isStroke: Bool

    /// Plain text for the lower-left editor pill (e.g. "Following your brush… 69%", "Removing background… 42%").
    var text: String {
      guard let progress else { return label }
      let pct = Int((min(max(progress, 0), 1) * 100).rounded())
      return pct > 0 ? "\(label) \(pct)%" : label
    }
  }

  /// The job running, how far (0…1), and what it's doing ("Preparing smart removal…").
  private(set) var running: Job?
  private(set) var progress = 0.0
  private(set) var step: String?
  /// Jobs waiting.
  private(set) var queue: [Job] = []
  /// The last job that failed, and why (shown by the editor, then cleared).
  var failure: (job: Job, message: String)?
  /// Goes up as each job finishes, so the editor reopens the masks.
  private(set) var finished = 0
  /// Goes up periodically while an in-progress cutout job flushes completed frames to disk for live progressive preview.
  private(set) var partialRevision = 0
  /// Pre-loaded in-progress mask snapshot (read off-MainActor) for progressive timeline preview before 100% completion.
  @ObservationIgnored private var partialMask: (dir: URL, clip: String, kind: String, url: URL, file: MaskFile)?
  /// Monotonic run token preventing cancelled runs from resurrecting `partialMask`.
  @ObservationIgnored private var runToken: UInt64 = 0
  /// Tracked cancel flag so UI immediately drops cancelled running jobs before the detached task finishes unwinding.
  private var runningCancelled = false
  /// User-selected local Remove BG speed/quality preset (Fast / Balanced / High Quality).
  var preferredQuality: CutoutQuality = {
    switch UserDefaults.standard.string(forKey: "mac.cutoutModel") {
    case "Fast (Person)": return .fast
    case "High Quality": return .highQuality
    default: return .balanced
    }
  }()
  /// The last Remove BG job (mask or stroke track, not cancelled, failed, or effect) that finished cleanly.
  private(set) var lastCompleted: Job?
  @ObservationIgnored private var task: Task<Void, Never>?
  @ObservationIgnored private var stores: [URL: ProjectStore] = [:]
  @ObservationIgnored private var pendingWaiters: [UUID: (dir: URL, continuation: CheckedContinuation<Void, Never>)] = [:]
  /// Test hook to run a cutout/stroke job deterministically without Vision/network.
  @ObservationIgnored var runJob: (@Sendable (Job, ProjectStore, URL, Int, URL, @escaping @Sendable (String?, Double) -> Void) async throws -> Void)?
  /// Called on the main actor after a job finishes cleanly to trigger a background render.
  @ObservationIgnored var triggerRender: (ProjectStore) -> Void = { store in
    Task { await Exporter.shared.renderLatest(store) }
  }

  static func sameDir(_ a: URL, _ b: URL) -> Bool {
    a.standardizedFileURL == b.standardizedFileURL
  }

  /// Masks of `kind` for the clip's source seconds from…to, unless they're there or on the way (`forEffect`: an effect
  /// that follows the person asks, Job.forEffect). Waiting jobs of the same clip and kind the new one covers are dropped
  /// (a block dragged longer asks for more each step). An "hd" kind isn't made here; a project's HD masks still draw.
  func make(_ store: ProjectStore, clip: String, kind: String, from: Double, to: Double, forEffect: Bool = false) {
    guard !kind.hasPrefix("hd") || EditorHostRuntime.config.supportsRemoteCutout else { return }
    var job = Job(dir: store.dir, clip: clip, kind: kind, from: from, to: to)
    job.forEffect = forEffect
    guard !CutoutFiles.covered(store.dir, clip: clip, kind: kind, from: from, to: to),
          !(running.map { !runningCancelled && covers($0, job) } ?? false), !queue.contains(where: { covers($0, job) }),
          !(forEffect && effectFailures.contains(Self.key(job))) else { return }
    stores[store.dir.standardizedFileURL] = store
    queue.removeAll { covers(job, $0) && $0.stroke == nil && $0.forEffect == job.forEffect }
    queue.append(job)
    next()
  }
  /// An effect's jobs that failed (a clip that can't be read), by `key`: not asked for again while the app runs.
  private var effectFailures: Set<String> = []
  private static func key(_ j: Job) -> String { "\(j.dir.standardizedFileURL.path)|\(j.clip)|\(j.kind)|\(Int((j.from * 10).rounded()))|\(Int((j.to * 10).rounded()))" }

  /// Follows a brush stroke through the clip's source seconds from…to, unioning ranges across split pieces and
  /// replacing stale tracks when stroke geometry changes. A pinned stroke (`follow` false) isn't followed: a job still
  /// following it from before it was pinned is stopped.
  func track(_ store: ProjectStore, clip: String, stroke: EditDocument.Stroke, from: Double, to: Double) {
    guard stroke.follows else {
      for job in [running].compactMap({ $0 }) + queue where Self.sameDir(job.dir, store.dir) && job.clip == clip && job.stroke?.id == stroke.id {
        cancel(jobID: job.id)
      }
      return
    }
    var wantFrom = from, wantTo = to
    let url = CutoutFiles.strokeURL(store.dir, clip: clip, id: stroke.id)
    if FileManager.default.fileExists(atPath: url.path) {
      let recorded = CutoutFiles.readStrokeMeta(store.dir, clip: clip)[stroke.id]
      let matchesGeometry = recorded == nil || recorded == CutoutFiles.strokeFingerprint(stroke)
      if matchesGeometry, let existing = StrokeTrack.read(url),
         let first = existing.times.first, let last = existing.times.last {
        if first <= wantFrom + 0.12 && last >= wantTo - 0.12 { return }
        wantFrom = min(wantFrom, first)
        wantTo = max(wantTo, last)
      }
      StrokeTrack.remove(url)
    }
    let sameStroke: (Job) -> Bool = { Self.sameDir($0.dir, store.dir) && $0.clip == clip && $0.stroke?.id == stroke.id }
    if let q = queue.first(where: sameStroke) {
      if q.stroke == stroke, q.from <= wantFrom + 0.05, q.to >= wantTo - 0.05 { return }
      if q.stroke == stroke {
        wantFrom = min(wantFrom, q.from)
        wantTo = max(wantTo, q.to)
      }
      queue.removeAll(where: sameStroke)
    }
    if let r = running, sameStroke(r) {
      if r.stroke == stroke, r.from <= wantFrom + 0.05, r.to >= wantTo - 0.05 { return }
      if r.stroke == stroke {
        wantFrom = min(wantFrom, r.from)
        wantTo = max(wantTo, r.to)
      }
      task?.cancel()
    }
    let job = Job(dir: store.dir, clip: clip, kind: "stroke", from: wantFrom, to: wantTo, stroke: stroke)
    stores[store.dir.standardizedFileURL] = store
    queue.append(job)
    next()
  }

  /// Whether masks of this kind for the clip are being made or waiting.
  func pending(dir: URL, clip: String, kind: String) -> Bool {
    ([running].compactMap { $0 } + queue).contains { Self.sameDir($0.dir, dir) && $0.clip == clip && $0.kind == kind }
  }

  /// Active Remove BG status (Auto `.vamask` OR Custom removal `.vastroke`) for this project, if running or queued.
  func activeRemoveBGStatus(dir: URL) -> ActiveStatus? {
    if let r = running, !runningCancelled, Self.sameDir(r.dir, dir), r.isRemoveBG {
      let label = r.stroke != nil ? (step ?? "Following your brush…") : (step ?? "Removing background…")
      return ActiveStatus(label: label, progress: progress, isStroke: r.stroke != nil)
    }
    if let q = queue.first(where: { Self.sameDir($0.dir, dir) && $0.isRemoveBG }) {
      let label = q.stroke != nil ? "Following your brush…" : "Removing background…"
      return ActiveStatus(label: label, progress: nil, isStroke: q.stroke != nil)
    }
    return nil
  }

  /// Number of active/queued Remove BG jobs for `dir` WITHOUT reading `progress` (avoids 30Hz view invalidations when popover is closed).
  func activeRemoveBGJobCount(dir: URL) -> Int {
    var count = 0
    if let r = running, !runningCancelled, Self.sameDir(r.dir, dir), r.isRemoveBG {
      count += 1
    }
    count += queue.filter { Self.sameDir($0.dir, dir) && $0.isRemoveBG }.count
    return count
  }

  /// Whether a Remove BG mask or brush-tracking job (excluding effect jobs) is running or waiting for this project.
  func hasActiveRemoveBGJob(dir: URL) -> Bool {
    activeRemoveBGJobCount(dir: dir) > 0
  }

  /// Whether a Custom removal brush-tracking job is running or waiting for this project.
  func hasActiveStrokeJob(dir: URL) -> Bool {
    let activeRun: [Job] = (running.flatMap { runningCancelled ? nil : $0 }).map { [$0] } ?? []
    return (activeRun + queue).contains { Self.sameDir($0.dir, dir) && $0.stroke != nil && !$0.forEffect }
  }

  /// Waits until no Remove BG or brush-tracking jobs remain running or queued for `dir`.
  /// Returns immediately when `dir` has no pending jobs (never waits on unrelated projects).
  /// Respects caller cancellation without cancelling the background cutout worker itself.
  func awaitPendingJobs(for dir: URL) async {
    let target = dir.standardizedFileURL
    while !Task.isCancelled && hasActiveRemoveBGJob(dir: target) {
      let id = UUID()
      await withTaskCancellationHandler {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
          if Task.isCancelled || !hasActiveRemoveBGJob(dir: target) {
            continuation.resume()
          } else {
            pendingWaiters[id] = (dir: target, continuation: continuation)
          }
        }
      } onCancel: {
        Task { @MainActor [weak self] in
          self?.resumeWaiter(id: id)
        }
      }
    }
  }

  private func resumeWaiter(id: UUID) {
    guard let entry = pendingWaiters.removeValue(forKey: id) else { return }
    entry.continuation.resume()
  }

  private func notifyWaiters() {
    let readyIDs = pendingWaiters.compactMap { id, entry in
      hasActiveRemoveBGJob(dir: entry.dir) ? nil : id
    }
    for id in readyIDs {
      resumeWaiter(id: id)
    }
  }

  /// Stops making masks for the clip of this kind (the person chose something else). An effect's own jobs carry on.
  func cancel(dir: URL, clip: String, kind: String? = nil) {
    queue.removeAll { Self.sameDir($0.dir, dir) && $0.clip == clip && (kind == nil || $0.kind == kind) && !$0.forEffect }
    if let r = running, Self.sameDir(r.dir, dir), r.clip == clip, kind == nil || r.kind == kind, !r.forEffect {
      runningCancelled = true
      runToken &+= 1
      if partialMask != nil {
        partialMask = nil
        partialRevision &+= 1
      }
      task?.cancel()
    }
    notifyWaiters()
  }

  /// Cancels any active or queued Remove BG job for `dir` (used by the desktop Player top-left cancel `×` button).
  func cancelActiveRemoveBG(dir: URL) {
    queue.removeAll { Self.sameDir($0.dir, dir) && $0.isRemoveBG }
    if let r = running, Self.sameDir(r.dir, dir), r.isRemoveBG {
      runningCancelled = true
      runToken &+= 1
      if partialMask != nil {
        partialMask = nil
        partialRevision &+= 1
      }
      task?.cancel()
    }
    notifyWaiters()
  }

  /// Clears cached masks for `(clip, kind)` and regenerates them (e.g. when the user changes Remove BG model/quality).
  func remake(_ store: ProjectStore, clip: String, kind: String, from: Double, to: Double) {
    cancel(dir: store.dir, clip: clip, kind: kind)
    for entry in CutoutFiles.list(store.dir) where entry.clip == clip && entry.kind == kind && entry.url.pathExtension == "vamask" {
      try? FileManager.default.removeItem(at: entry.url)
    }
    make(store, clip: clip, kind: kind, from: from, to: to)
  }

  /// Returns an open `MaskFile` backed by already-flushed frames of the active in-progress job for progressive timeline preview.
  func livePartialMask(dir: URL, clip: String, kind: String, excluding existingURLs: Set<URL> = []) -> MaskFile? {
    guard let p = partialMask,
          Self.sameDir(p.dir, dir),
          p.clip == clip,
          p.kind == kind,
          !existingURLs.contains(p.url.standardizedFileURL) else { return nil }
    return p.file
  }

  /// Cancels one exact running or queued Remove BG job by its unique `Job.id` (never cancelling sibling queued or running jobs).
  func cancel(jobID: UUID) {
    queue.removeAll { $0.id == jobID }
    if let r = running, r.id == jobID, !r.forEffect {
      runningCancelled = true
      runToken &+= 1
      if partialMask != nil {
        partialMask = nil
        partialRevision &+= 1
      }
      task?.cancel()
    }
    notifyWaiters()
  }

  /// Detailed active or queued Remove BG job info for the desktop Player header progress popover.
  struct ActiveJobInfo: Identifiable, Equatable {
    let id: UUID
    let clip: String
    let kind: String
    let featureName: String
    /// 0…1 while actively running; nil while waiting in queue.
    let progress: Double?
    let isStroke: Bool
  }

  /// All active and queued Remove BG jobs for `dir` (running job first, followed by queued jobs).
  func activeRemoveBGJobs(dir: URL) -> [ActiveJobInfo] {
    var out: [ActiveJobInfo] = []
    if let r = running, !runningCancelled, Self.sameDir(r.dir, dir), r.isRemoveBG {
      let name = r.stroke != nil ? "Custom removal" : (r.hd ? "HD removal" : "Auto removal")
      out.append(ActiveJobInfo(
        id: r.id,
        clip: r.clip,
        kind: r.kind,
        featureName: name,
        progress: progress,
        isStroke: r.stroke != nil
      ))
    }
    for q in queue where Self.sameDir(q.dir, dir) && q.isRemoveBG {
      let name = q.stroke != nil ? "Custom removal" : (q.hd ? "HD removal" : "Auto removal")
      out.append(ActiveJobInfo(
        id: q.id,
        clip: q.clip,
        kind: q.kind,
        featureName: name,
        progress: nil,
        isStroke: q.stroke != nil
      ))
    }
    return out
  }

  /// Active progress (0…1) and stroke flag if a Remove BG job is currently running for `clip` in `dir`.
  func runningClipStatus(dir: URL, clip: String) -> (progress: Double, isStroke: Bool)? {
    guard let r = running, !runningCancelled, Self.sameDir(r.dir, dir), r.clip == clip, r.isRemoveBG else { return nil }
    return (progress, r.stroke != nil)
  }

  /// Active progress (0…1) if a Remove BG job is currently running for `clip` in `dir` (for timeline clip progress badge).
  func runningClipProgress(dir: URL, clip: String) -> Double? {
    runningClipStatus(dir: dir, clip: clip)?.progress
  }

  private func covers(_ a: Job, _ b: Job) -> Bool {
    Self.sameDir(a.dir, b.dir) && a.clip == b.clip && a.kind == b.kind && a.from <= b.from + 0.05 && a.to >= b.to - 0.05
  }

  private func next() {
    guard running == nil, !queue.isEmpty else { notifyWaiters(); return }
    let job = queue.removeFirst()
    guard let store = stores[job.dir.standardizedFileURL], let file = store.media[job.clip] else { next(); return }
    running = job; runningCancelled = false; runToken &+= 1; progress = 0; step = job.stroke != nil ? "Following your brush…" : nil
    let myToken = runToken
    let rotate = (try? store.editDocument(data: Data(contentsOf: store.editURL)))?.clips[job.clip]?.rotate ?? 0
    let out = job.stroke.map { CutoutFiles.strokeURL(job.dir, clip: job.clip, id: $0.id) }
      ?? CutoutFiles.url(job.dir, clip: job.clip, kind: job.kind, from: job.from, to: job.to)
    let report: @Sendable (Double) -> Void = { [weak self] v in
      Task { @MainActor in
        guard let me = self, me.runToken == myToken, !me.runningCancelled else { return }
        me.progress = v
      }
    }
    let reportStep: @Sendable (String?, Double) -> Void = { [weak self] s, v in
      Task { @MainActor in
        guard let me = self, me.runToken == myToken, !me.runningCancelled else { return }
        if let s { me.step = s }
        me.progress = v
      }
    }
    let reportPartial: @Sendable (MaskFile.Index) -> Void = { [weak self] snap in
      // Read flushed bytes off the MainActor so multi-minute clips never stall the UI thread.
      guard !Task.isCancelled, let loaded = try? MaskFile(partialURL: out, index: snap) else { return }
      nonisolated(unsafe) let fileRef = loaded
      Task { @MainActor in
        guard let me = self, me.runToken == myToken, !me.runningCancelled else { return }
        me.partialMask = (dir: job.dir, clip: job.clip, kind: job.kind, url: out, file: fileRef)
        me.partialRevision &+= 1
      }
    }
    let quality = preferredQuality
    let customRunner = runJob
    let durSec = max(0, job.to - job.from)
    let isStreamingStroke = job.stroke != nil && max(0.1, durSec) > StrokeTracker.streamingDurationThreshold
    task = Task.detached(priority: .userInitiated) { [weak self] in
      var problem: String?
      var cancelled = false
      do {
        if let customRunner {
          try await customRunner(job, store, file, rotate, out, reportStep)
          if let stroke = job.stroke {
            CutoutFiles.writeStrokeMeta(job.dir, clip: job.clip, stroke: stroke)
          }
        } else {
          let person = job.kind.hasSuffix("-person")
          if job.kind == PersonFaces.kind {
            // a face track beside the masks, for a person effect (VideoEffectsPerson.swift)
            try await PersonFaces.make(file, from: job.from, to: job.to, rotate: rotate, out: out, progress: report)
          } else if let stroke = job.stroke {
            if stroke.reshapes {
              if EdgeTAMModels.supported && !EdgeTAMModels.shared.ready {
                _ = await EdgeTAMModels.shared.ensureReady { p in
                  reportStep("Preparing smart tracking…", p)
                }
                try Task.checkCancellation()
                reportStep("Following your brush…", 0)
              }
            }
            try await StrokeTracker.track(file, from: job.from, to: job.to, rotate: rotate, stroke: stroke, progress: report).write(out)
            CutoutFiles.writeStrokeMeta(job.dir, clip: job.clip, stroke: stroke)
          } else if job.hd {
            let handled = try await EditorHostRuntime.shared.performRemoteCutout(
              store: store,
              file: file,
              clip: job.clip,
              kind: job.kind,
              from: job.from,
              to: job.to,
              rotate: rotate,
              out: out,
              progress: reportStep
            )
            if !handled {
              throw NSError(domain: "Cutouts", code: 1, userInfo: [NSLocalizedDescriptionKey: "Remote HD cutout is not available in this build."])
            }
          } else {
            try await EditorHostRuntime.shared.prepareOnDeviceCutout(quality: quality, progress: reportStep)
            try await CutoutMaker.make(file, from: job.from, to: job.to, rotate: rotate, person: person,
                                       quality: quality, out: out, onPartial: reportPartial, progress: report)
          }
        }
      } catch is CancellationError {
        cancelled = true
      } catch {
        problem = error.localizedDescription
      }
      if cancelled || Task.isCancelled {
        cancelled = true
        if job.stroke != nil { StrokeTrack.remove(out) } else { try? FileManager.default.removeItem(at: out) }
      }
      await MainActor.run {
        guard let me = self else { return }
        let wasCancelled = cancelled || me.runningCancelled
        if wasCancelled {
          if job.stroke != nil { StrokeTrack.remove(out) } else { try? FileManager.default.removeItem(at: out) }
        } else if let problem {
          if job.forEffect { me.effectFailures.insert(Self.key(job)) } else { me.failure = (job, problem) }
        }
        me.lastCompleted = (!wasCancelled && problem == nil && job.isRemoveBG) ? job : nil
        me.partialMask = nil
        me.running = nil; me.runningCancelled = false; me.task = nil; me.step = nil; me.progress = 0
        me.finished += 1
        me.next()
        me.notifyWaiters()
        if !wasCancelled && problem == nil {
          me.triggerRender(store)
        }
      }
    }
  }

}

/// Renders a visual side-by-side diagnostic preview and structured JSON summary of a clip's active Remove BG mask and
/// hand-painted Custom removal brush strokes (`inspect_cutout` MCP tool, and the projects folder's inspect_cutout
/// request, which passes `withMask`: a third panel, the mask itself, white where kept, between the two).
enum CutoutInspector {
  private static let ciContext = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, .cacheIntermediates: false])
  private static let maskContext = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .cacheIntermediates: false])

  @MainActor
  static func inspect(_ args: [String: Any], store: ProjectStore, overrideDoc: EditDocument? = nil) async throws -> (image: CGImage, info: [String: Any]) {
    let doc = overrideDoc ?? (try? store.editDocument())
    let withMask = args["withMask"] as? Bool == true
    let pieceIndex = args["piece"] as? Int
    let overlayIndex = args["overlay"] as? Int
    var requestedClip = (args["clip"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    if requestedClip?.isEmpty == true { requestedClip = nil }

    var targetLabel = "clip"
    var look: EditDocument.ClipBackground?
    var defaultAt: Double?
    var backwards = false

    if let i = pieceIndex {
      guard let pieces = doc?.pieces, pieces.indices.contains(i) else {
        throw DeviceTools.ToolError(errorDescription: "no piece at index \(i) in the current edit")
      }
      let p = pieces[i]
      requestedClip = p.clip
      targetLabel = "piece \(i)"
      look = p.background
      defaultAt = p.background?.strokes?.first?.t ?? ((p.in + p.out) / 2)
      backwards = p.reverse == true && p.curve == nil && p.velocity == nil
    } else if let j = overlayIndex {
      let overlays = doc?.clipOverlays ?? []
      guard overlays.indices.contains(j) else {
        throw DeviceTools.ToolError(errorDescription: "no clipOverlay at index \(j) in the current edit")
      }
      let o = overlays[j]
      requestedClip = o.clip
      targetLabel = "clipOverlay \(j)"
      look = o.background
      defaultAt = o.background?.strokes?.first?.t ?? ((o.in + o.out) / 2)
      backwards = o.reverse == true && o.curve == nil && o.velocity == nil
    } else if let cid = requestedClip {
      if let pieces = doc?.pieces,
         let i = pieces.firstIndex(where: { $0.clip == cid && $0.background != nil }) ?? pieces.firstIndex(where: { $0.clip == cid }) {
        let p = pieces[i]
        targetLabel = "piece \(i)"
        look = p.background
        defaultAt = p.background?.strokes?.first?.t ?? ((p.in + p.out) / 2)
        backwards = p.reverse == true && p.curve == nil && p.velocity == nil
      } else if let overlays = doc?.clipOverlays,
                let j = overlays.firstIndex(where: { $0.clip == cid && $0.background != nil }) ?? overlays.firstIndex(where: { $0.clip == cid }) {
        let o = overlays[j]
        targetLabel = "clipOverlay \(j)"
        look = o.background
        defaultAt = o.background?.strokes?.first?.t ?? ((o.in + o.out) / 2)
        backwards = o.reverse == true && o.curve == nil && o.velocity == nil
      }
    }

    guard let clipID = requestedClip, let clipItem = store.clips.first(where: { $0.id == clipID }) else {
      throw DeviceTools.ToolError(errorDescription: "give a valid clip id, piece index, or overlay index")
    }
    let analysis = store.analysis(for: clipID)
    let kind = analysis?.kind ?? clipItem.kind
    guard kind != .audio else {
      throw DeviceTools.ToolError(errorDescription: "\(clipID) is audio; it has no cutout mask")
    }

    let duration = max(0, analysis?.duration ?? 0)
    let rawAt = (args["at"] as? Double) ?? (args["at"] as? Int).map(Double.init) ?? defaultAt ?? (kind == .photo ? 0 : duration / 2)
    let at = kind == .photo ? 0 : min(max(0, rawAt), max(0, duration > 0.05 ? duration - 0.05 : duration))
    let extraRot = doc?.clips[clipID]?.rotate ?? 0

    let frameCG: CGImage
    if kind == .photo {
      guard let img = PhotoLoader.load(clipItem.file, maxSide: 720) else {
        throw DeviceTools.ToolError(errorDescription: "couldn't decode photo \(clipID)")
      }
      frameCG = img
    } else {
      guard let img = try? await Frames.deliveredStill(AVURLAsset(url: clipItem.file), at: at, maxSide: 720, extraRotation: extraRot) else {
        throw DeviceTools.ToolError(errorDescription: "couldn't decode frame of \(clipID) at \(String(format: "%.2f", at)) s")
      }
      frameCG = img
    }

    let dir = store.dir
    let media = store.media
    let editForRender = doc ?? EditDocument()
    let effectiveLook = look ?? EditDocument.ClipBackground(background: "#000000")
    let hasExplicitLook = look != nil
    let strokes = look?.strokes ?? []
    let strokeMap = CutoutFiles.strokeFiles(dir)[clipID] ?? [:]
    let cachedEntries = CutoutFiles.list(dir).filter { $0.clip == clipID && $0.url.pathExtension == "vamask" }

    let rendered = try await Task.detached(priority: .userInitiated) { () throws -> (CGImage, Double, String) in
      let ciFrame = CIImage(cgImage: frameCG)
      let e = ciFrame.extent
      let w = max(1, Int(e.width.rounded())), h = max(1, Int(e.height.rounded()))
      let track: (String) -> StrokeTrack? = { id in
        guard kind != .photo, let u = strokeMap[id] else { return nil }
        return StrokeTrack.read(u)
      }

      var maskCI: CIImage?
      var maskSource = "none"

      if let explicit = look, explicit.off == true {
        maskCI = CIImage(color: .white).cropped(to: e)
        maskSource = "off"
      } else if Cutout.isCustom(effectiveLook) {
        if let cm = Cutout.customMask(effectiveLook, frame: e, at: at, track: track) {
          maskCI = cm
          maskSource = "custom-strokes"
        } else {
          maskCI = CIImage(color: .white).cropped(to: e)
          maskSource = "custom-empty"
        }
      } else {
        let candidateKinds = [Cutout.kind(effectiveLook), Cutout.kind(hd: false, person: effectiveLook.subject == "person")]
        var foundCached: CIImage?
        for k in candidateKinds where foundCached == nil {
          for mf in CutoutFiles.open(dir, clip: clipID, kind: k) {
            if let img = mf.image(at: at, backwards: backwards) {
              let me = img.extent
              foundCached = img.transformed(
                by: CGAffineTransform(translationX: -me.minX, y: -me.minY)
                  .concatenating(CGAffineTransform(scaleX: e.width / me.width, y: e.height / me.height))
                  .concatenating(CGAffineTransform(translationX: e.minX, y: e.minY))
              ).cropped(to: e)
              maskSource = "vamask:\(k)"
              break
            }
          }
        }
        if let foundCached {
          maskCI = Cutout.brushed(Cutout.refined(foundCached, effectiveLook), strokes: strokes, at: at, track: track)
        } else {
          let renderer = Renderer(editForRender, media: media)
          if let live = renderer.stillMask(of: ciFrame, look: effectiveLook), live.extent.width > 0, live.extent.height > 0 {
            let me = live.extent
            let fit = live.transformed(
              by: CGAffineTransform(translationX: -me.minX, y: -me.minY)
                .concatenating(CGAffineTransform(scaleX: e.width / me.width, y: e.height / me.height))
                .concatenating(CGAffineTransform(translationX: e.minX, y: e.minY))
            ).cropped(to: e)
            maskCI = Cutout.brushed(Cutout.refined(fit, effectiveLook), strokes: strokes, at: at, track: track)
            maskSource = "live-vision"
          } else if !strokes.isEmpty {
            let base = CIImage(color: .black).cropped(to: e)
            maskCI = Cutout.brushed(base, strokes: strokes, at: at, track: track)
            maskSource = "strokes-only"
          }
        }
      }

      let finalMask = (maskCI ?? CIImage(color: .black).cropped(to: e)).cropped(to: e)
      var maskBytes = [UInt8](repeating: 0, count: w * h)
      maskBytes.withUnsafeMutableBytes { buf in
        if let base = buf.baseAddress {
          Self.maskContext.render(finalMask, toBitmap: base, rowBytes: w, bounds: e, format: .L8, colorSpace: nil)
        }
      }
      let sum = maskBytes.reduce(0) { $0 + Int($1) }
      let keptPercent = (Double(sum) / Double(max(1, w * h) * 255) * 1000).rounded() / 10

      // Left panel: dimmed source frame + warm highlight where kept + painted stroke trajectories overlaid.
      let dimmed = ciFrame.applyingFilter("CIColorMatrix", parameters: [
        "inputRVector": CIVector(x: 0.28, y: 0, z: 0, w: 0),
        "inputGVector": CIVector(x: 0, y: 0.28, z: 0, w: 0),
        "inputBVector": CIVector(x: 0, y: 0, z: 0.30, w: 0),
        "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)
      ]).cropped(to: e)
      let highlighted = ciFrame.applyingFilter("CIColorMatrix", parameters: [
        "inputRVector": CIVector(x: 1.0, y: 0, z: 0, w: 0),
        "inputGVector": CIVector(x: 0, y: 0.82, z: 0, w: 0),
        "inputBVector": CIVector(x: 0, y: 0, z: 0.82, w: 0),
        "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
        "inputBiasVector": CIVector(x: 0.08, y: 0, z: 0, w: 0)
      ]).applyingFilter("CIColorClamp").cropped(to: e)
      let leftCI = highlighted.applyingFilter("CIBlendWithMask", parameters: [
        kCIInputBackgroundImageKey: dimmed,
        kCIInputMaskImageKey: finalMask
      ]).cropped(to: e)

      // Right panel: cutout composited over a dark checkerboard so transparent edges and holes stand out clearly.
      let checker = CIFilter(name: "CICheckerboardGenerator", parameters: [
        "inputCenter": CIVector(x: 0, y: 0),
        "inputColor0": CIColor(red: 0.13, green: 0.13, blue: 0.16, alpha: 1),
        "inputColor1": CIColor(red: 0.24, green: 0.24, blue: 0.28, alpha: 1),
        "inputWidth": 18,
        "inputSharpness": 1
      ])!.outputImage!.cropped(to: e)
      let rightCI = ciFrame.applyingFilter("CIBlendWithMask", parameters: [
        kCIInputBackgroundImageKey: checker,
        kCIInputMaskImageKey: finalMask
      ]).cropped(to: e)

      guard let leftCG = Self.ciContext.createCGImage(leftCI, from: e),
            let rightCG = Self.ciContext.createCGImage(rightCI, from: e) else {
        throw DeviceTools.ToolError(errorDescription: "couldn't render cutout preview")
      }
      // (withMask) the mask itself as a picture: white kept, black taken away
      let maskCG = withMask ? Self.ciContext.createCGImage(finalMask.composited(over: CIImage(color: .black).cropped(to: e)), from: e) : nil
      if withMask && maskCG == nil { throw DeviceTools.ToolError(errorDescription: "couldn't render cutout preview") }

      let panels = withMask ? 3 : 2
      let gap = 8
      let scale = min(1.0, (withMask ? 2160.0 : 1200.0) / Double(w * panels + gap * (panels - 1)))
      let pw = max(1, Int((Double(w) * scale).rounded()))
      let ph = max(1, Int((Double(h) * scale).rounded()))
      let totalW = pw * panels + gap * (panels - 1)
      guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
            let ctx = CGContext(
              data: nil, width: totalW, height: ph, bitsPerComponent: 8, bytesPerRow: 0,
              space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
        throw DeviceTools.ToolError(errorDescription: "couldn't allocate cutout preview canvas")
      }
      ctx.setFillColor(red: 0.07, green: 0.07, blue: 0.09, alpha: 1)
      ctx.fill(CGRect(x: 0, y: 0, width: totalW, height: ph))
      ctx.draw(leftCG, in: CGRect(x: 0, y: 0, width: pw, height: ph))
      if let maskCG { ctx.draw(maskCG, in: CGRect(x: pw + gap, y: 0, width: pw, height: ph)) }
      ctx.draw(rightCG, in: CGRect(x: (pw + gap) * (panels - 1), y: 0, width: pw, height: ph))

      // Overlay brush stroke paths on the left panel (top-left origin: green = keep, red = erase).
      if !strokes.isEmpty {
        ctx.saveGState()
        ctx.translateBy(x: 0, y: CGFloat(ph))
        ctx.scaleBy(x: 1, y: -1)
        ctx.clip(to: CGRect(x: 0, y: 0, width: pw, height: ph))
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        for s in strokes {
          let followed = s.follows ? track(s.id) : nil       // (a pinned one stays where it was painted)
          let place = followed?.place(at: at) ?? .still
          func placedPoint(_ raw: [Double]) -> CGPoint? {
            guard raw.count >= 2 else { return nil }
            var px = raw[0] * Double(pw), py = raw[1] * Double(ph)
            if let c = place.center, place.scale != 1 || place.turn != 0 {
              let cx = c.x * Double(pw), cy = c.y * Double(ph)
              let rad = place.turn * .pi / 180
              let cs = cos(rad) * place.scale, sn = sin(rad) * place.scale
              let dx = px - cx, dy = py - cy
              px = cx + cs * dx - sn * dy
              py = cy + sn * dx + cs * dy
            }
            px += place.offset.x * Double(pw)
            py += place.offset.y * Double(ph)
            return CGPoint(x: px, y: py)
          }
          let isErase = s.erase == true
          if isErase {
            ctx.setStrokeColor(red: 0.96, green: 0.26, blue: 0.24, alpha: 0.92)
          } else {
            ctx.setStrokeColor(red: 0.16, green: 0.84, blue: 0.42, alpha: 0.92)
          }
          if s.reshapes, let found = followed?.shape(at: at) {
            ctx.setLineWidth(2.5)
            for loop in found.loops {
              let pts = loop.compactMap { $0.count >= 2 ? CGPoint(x: $0[0] * Double(pw), y: $0[1] * Double(ph)) : nil }
              guard pts.count > 2 else { continue }
              ctx.addLines(between: pts)
              ctx.closePath()
              ctx.strokePath()
            }
          } else if let fill = s.fill, !fill.isEmpty {
            ctx.setLineWidth(2.5)
            for loop in fill {
              let pts = loop.compactMap(placedPoint)
              guard pts.count > 2 else { continue }
              ctx.addLines(between: pts)
              ctx.closePath()
              ctx.strokePath()
            }
          } else {
            ctx.setLineWidth(max(2.5, min(18, s.size * place.scale * Double(pw) * 0.35)))
            let pts = s.points.compactMap(placedPoint)
            if let first = pts.first {
              if pts.count == 1 {
                let r = max(3.0, s.size * place.scale * Double(pw) / 2)
                ctx.strokeEllipse(in: CGRect(x: first.x - r, y: first.y - r, width: r * 2, height: r * 2))
              } else {
                ctx.addLines(between: pts)
                ctx.strokePath()
              }
            }
          }
        }
        ctx.restoreGState()
      }

      guard let combined = ctx.makeImage() else {
        throw DeviceTools.ToolError(errorDescription: "couldn't finalize cutout preview image")
      }
      return (combined, keptPercent, maskSource)
    }.value

    let r2 = { (v: Double) in (v * 100).rounded() / 100 }
    let mode: String = {
      guard let look else { return "preview-auto" }
      if look.off == true { return "off" }
      return Cutout.kind(look)
    }()
    let strokeItems: [[String: Any]] = strokes.enumerated().map { idx, s in
      var item: [String: Any] = [
        "index": idx,
        "id": s.id,
        "t": r2(s.t),
        "mode": s.erase == true ? "erase" : "keep",
        // an exact outline (a fill with no scribble), Quick brush's snapped outline, or a brush stroke
        "kind": s.isOutline ? "outline" : (s.fill?.isEmpty == false) ? "quick" : "brush",
        "size": (s.size * 1000).rounded() / 1000,
        "pointCount": s.isOutline ? (s.fill ?? []).reduce(0, { $0 + $1.count }) : s.points.count,
        // (a photo's and a pinned stroke's have nothing to follow: nothing to wait for)
        "tracked": kind == .photo || !s.follows ? true : (strokeMap[s.id] != nil)
      ]
      if !s.follows { item["pinned"] = true }
      return item
    }
    var info: [String: Any] = [
      "clip": clipID,
      "kind": kind.rawValue,
      "target": targetLabel,
      "at": r2(at),
      "size": [frameCG.width, frameCG.height],
      "configuredInEdit": hasExplicitLook,
      "mode": mode,
      "maskSource": rendered.2,
      "keptPercent": rendered.1,
      "strokes": strokeItems,
      "cachedMasks": cachedEntries.map { ["kind": $0.kind, "from": r2($0.from), "to": r2($0.to)] },
      "trackedStrokeCount": strokeMap.count,
      "panels": withMask
        ? "left = source frame (kept area bright, removed area dimmed, green = keep brush, red = erase brush); middle = the mask (white kept, black removed); right = resulting cutout over dark checkerboard"
        : "left = source frame (kept area bright, removed area dimmed, green = keep brush, red = erase brush); right = resulting cutout over dark checkerboard"
    ]
    if let look, !Cutout.isCustom(look), look.off != true {
      info["refine"] = [
        "feather": look.feather ?? 0,
        "expand": look.expand ?? 0,
        "invert": look.invert == true
      ]
    }
    return (rendered.0, info)
  }
}
