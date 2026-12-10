// One render, as the files in its project say it (RenderReports): renders/render-status.json while it goes, and when it
// ends done (the file), failed (renders/render-error.json with where it stopped, and a line in the system log under
// com.vidagent.open › render) or stopped (cancelled).
import Foundation
import os
import VideoAgentCore

final class RenderRun: @unchecked Sendable {
  /// `log show --predicate 'subsystem == "com.vidagent.open" AND category == "render"'`
  static let log = Logger(subsystem: "com.vidagent.open", category: "render")

  let project: URL
  let progress: RenderProgressFile
  private let lock = NSLock()
  private var failure: RenderFailure?

  init(project: URL) {
    self.project = project
    progress = RenderProgressFile(project: project)
  }

  /// The renderer's own account of where it stopped (ChunkedRender's onFailure), kept for when the error reaches us.
  func failed(_ f: RenderFailure) { lock.lock(); failure = f; lock.unlock() }

  func done(file: URL) {
    RenderReports.done(project: project, file: Self.shown(file, in: project), started: progress.started)
    let name = project.lastPathComponent, made = file.lastPathComponent
    Self.log.info("render done: \(name, privacy: .public) → \(made, privacy: .public)")
  }

  func ended(_ error: Error) {
    if error is CancellationError {
      RenderReports.stopped(project: project, started: progress.started, percent: progress.percent)
      let name = project.lastPathComponent, percent = progress.percent
      Self.log.info("render stopped: \(name, privacy: .public) at \(percent)%")
      return
    }
    lock.lock(); let told = failure; lock.unlock()
    // (an error before the renderer started, a graphics page that couldn't open say: its stage is getting ready)
    var f = told ?? RenderFailure(stage: .prepare, error: error)
    if told == nil, let file = RenderFailure.fileNamed(by: error) { f.source = file.absoluteString }
    RenderReports.failed(project: project, reason: f.line, failure: f, started: progress.started, percent: progress.percent)
    let name = project.lastPathComponent, stage = f.stage.rawValue
    let time = f.time.map { String(format: "%.3f", $0) } ?? "-"
    let drawing = f.drawing.map { "\($0.kind)[\($0.index.map(String.init) ?? "-")] \($0.clip ?? "")" } ?? "-"
    let source = f.source ?? "-"
    let system = "\(f.error.domain) \(f.error.code) \(f.error.description)" + (f.error.underlying.map { " ← " + $0.map { "\($0.domain) \($0.code)" }.joined(separator: " ← ") } ?? "")
    Self.log.error("render failed: \(name, privacy: .public) stage=\(stage, privacy: .public) time=\(time, privacy: .public) drawing=\(drawing, privacy: .public) source=\(source, privacy: .public) error=\(system, privacy: .public)")
  }

  /// A file inside the project by its path there (renders/edit-….mp4), any other by its whole path.
  static func shown(_ file: URL, in project: URL) -> String {
    // (resolved: the same folder can be spelled /var and /private/var)
    let p = project.resolvingSymlinksInPath().path, f = file.resolvingSymlinksInPath().path
    return f.hasPrefix(p + "/") ? String(f.dropFirst(p.count + 1)) : f
  }
}
