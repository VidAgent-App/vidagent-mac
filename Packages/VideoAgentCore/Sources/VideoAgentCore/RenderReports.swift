// The files a render leaves in its project for whoever follows it from outside the app (a script, an AI's tool): how
// far it is, and why it stopped.
//
// - renders/render-status.json: `state` (queued, rendering, done, failed, stopped), `percent`, `etaSeconds` and `eta`,
//   `started`, `updated`, and `file` once done or `reason` once failed. Rewritten about once a second while it renders.
// - renders/render-error.json: the last failure (RenderFailure): stage, timeline time, what was being drawn, the file,
//   the system's error. Removed when a render of the edit next succeeds.
import Foundation

public enum RenderReports {
  public enum State: String, Codable, Sendable { case queued, rendering, done, failed, stopped }

  public struct Status: Codable, Sendable, Equatable {
    public var state: State
    public var percent: Int?
    public var etaSeconds: Int?
    public var eta: Date?
    public var started: Date?
    public var updated: Date
    public var file: String?
    public var reason: String?
    public var error: String?           // where the failure's details are (renders/render-error.json)
    public init(state: State, percent: Int? = nil, etaSeconds: Int? = nil, eta: Date? = nil, started: Date? = nil, updated: Date = Date(),
                file: String? = nil, reason: String? = nil, error: String? = nil) {
      self.state = state; self.percent = percent; self.etaSeconds = etaSeconds; self.eta = eta; self.started = started
      self.updated = updated; self.file = file; self.reason = reason; self.error = error
    }
  }

  public static func statusURL(project: URL) -> URL { project.appendingPathComponent("renders/render-status.json") }
  public static func errorURL(project: URL) -> URL { project.appendingPathComponent("renders/render-error.json") }
  public static func editStatusURL(project: URL) -> URL { project.appendingPathComponent("edit-status.json") }
  static let errorPath = "renders/render-error.json"

  static let encoder: JSONEncoder = {
    let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; e.dateEncodingStrategy = .iso8601; return e
  }()
  public static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()

  public static func readStatus(project: URL) -> Status? {
    (try? Data(contentsOf: statusURL(project: project))).flatMap { try? decoder.decode(Status.self, from: $0) }
  }

  public static func write(_ s: Status, project: URL) {
    let url = statusURL(project: project)
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    if let d = try? encoder.encode(s) { try? d.write(to: url, options: .atomic) }
  }

  /// edit-status.json's render state, the rest of it as the folder watch wrote it. Nothing when there's no such file
  /// (no edit came from the folder).
  public static func markEditStatus(project: URL, render: State, reason: String? = nil, file: String? = nil, now: Date = Date()) {
    let url = editStatusURL(project: project)
    guard let d = try? Data(contentsOf: url), var o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return }
    o["render"] = render.rawValue
    o["renderAt"] = ISO8601DateFormatter().string(from: now)
    o["renderReason"] = reason
    o["renderFile"] = file
    o["renderError"] = render == .failed ? errorPath : nil
    if let out = try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys]) { try? out.write(to: url, options: .atomic) }
  }

  /// Seconds left, from how long it's taken so far: none until it's 2% in and 2 s old (the first reused chunks and the
  /// graphics' start would make a wild guess).
  public static func eta(started: Date, now: Date, progress p: Double) -> Double? {
    let spent = now.timeIntervalSince(started)
    guard p >= 0.02, p < 1, spent >= 2 else { return nil }
    return spent * (1 - p) / p
  }

  /// A render waiting its turn (the AI still working, another render first).
  public static func queued(project: URL, now: Date = Date()) {
    write(Status(state: .queued, percent: 0, updated: now), project: project)
    markEditStatus(project: project, render: .queued, now: now)
  }

  /// A render that finished: its file is the new version.
  public static func done(project: URL, file: String?, started: Date?, now: Date = Date()) {
    write(Status(state: .done, percent: 100, etaSeconds: 0, started: started, updated: now, file: file), project: project)
    try? FileManager.default.removeItem(at: errorURL(project: project))
    markEditStatus(project: project, render: .done, file: file, now: now)
  }

  /// A render that stopped with an error: render-error.json gets the details when there are any (`failure`), the status
  /// the one-line reason.
  public static func failed(project: URL, reason: String, failure: RenderFailure?, started: Date?, percent: Int?, now: Date = Date()) {
    let errorURL = errorURL(project: project)
    try? FileManager.default.createDirectory(at: errorURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    if let failure {
      try? failure.json().write(to: errorURL, options: .atomic)
    } else {
      // (an error with no stage to tell: the reason alone, so the file never says an older failure's story)
      let o: [String: Any] = ["at": ISO8601DateFormatter().string(from: now), "reason": reason]
      try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys]).write(to: errorURL, options: .atomic)
    }
    write(Status(state: .failed, percent: percent, started: started, updated: now, reason: reason, error: errorPath), project: project)
    markEditStatus(project: project, render: .failed, reason: reason, now: now)
  }

  /// A render that gave way (cancelled): it's started again, or another took its place.
  public static func stopped(project: URL, started: Date?, percent: Int?, now: Date = Date()) {
    write(Status(state: .stopped, percent: percent, started: started, updated: now), project: project)
    markEditStatus(project: project, render: .stopped, now: now)
  }

  /// Render status keys carried over when edit-status.json is rewritten for the same edit.
  public static let editStatusKeys = ["render", "renderAt", "renderReason", "renderFile", "renderError"]
}

/// renders/render-status.json while a render goes: percent and time left, written at most once a second (and at once
/// on a jump of five points or more), so a reader polling it sees it move without the render writing a file per frame.
public final class RenderProgressFile: @unchecked Sendable {
  public let project: URL
  public let started: Date
  private let lock = NSLock()
  private var lastWrite: Date = .distantPast
  private var lastPercent = -1
  public private(set) var percent = 0

  public init(project: URL, started: Date = Date()) {
    self.project = project; self.started = started
    RenderReports.write(.init(state: .rendering, percent: 0, started: started, updated: started), project: project)
    RenderReports.markEditStatus(project: project, render: .rendering, now: started)
  }

  public func update(_ progress: Double, now: Date = Date()) {
    let p = min(max(progress, 0), 1)
    let pc = Int((p * 100).rounded(.down))
    lock.lock()
    percent = pc
    guard pc != lastPercent, now.timeIntervalSince(lastWrite) >= 1 || pc - lastPercent >= 5 else { lock.unlock(); return }
    lastWrite = now; lastPercent = pc
    lock.unlock()
    let left = RenderReports.eta(started: started, now: now, progress: p)
    RenderReports.write(.init(state: .rendering, percent: pc, etaSeconds: left.map { Int($0.rounded()) }, eta: left.map { now.addingTimeInterval($0) },
                              started: started, updated: now), project: project)
  }
}
