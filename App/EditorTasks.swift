// Background task tracker for the editor.
// Tracks active media imports (Photos, Files, Finder drops) per project and combines them with active Remove BG /
// feature jobs (`CutoutJobs`) and clip preparation (`ImportedClip.status`) so the header next to the player shows a
// live spinning progress pill that opens a detail popover when clicked.
import Foundation
import Observation
import VideoAgentCore

@MainActor @Observable
final class EditorTaskCenter {
  static let shared = EditorTaskCenter()

  struct ImportTask: Identifiable, Equatable {
    let id: UUID
    let projectDir: URL
    let title: String
    let total: Int
    var completed: Int = 0
    var failed: Int = 0
    var detail: String? = nil
    /// Optional intra-item fraction (0…1) when an import reports single-clip iCloud progress.
    var itemFraction: Double = 0

    var progress: Double {
      guard total > 0 else { return 0 }
      let raw = (Double(completed) + min(1, max(0, itemFraction))) / Double(total)
      return min(1, max(0, raw))
    }

    var percent: Int {
      Int((progress * 100).rounded())
    }

    var summary: String {
      if total <= 1 { return "\(title)…" }
      return "\(title) · \(completed) of \(total)"
    }
  }

  private(set) var imports: [ImportTask] = []
  @ObservationIgnored private var cancelHandlers: [UUID: @MainActor () -> Void] = [:]

  @discardableResult
  func beginImport(
    projectDir: URL,
    title: String,
    total: Int,
    onCancel: (@MainActor () -> Void)? = nil
  ) -> UUID {
    let id = UUID()
    let task = ImportTask(
      id: id,
      projectDir: projectDir.standardizedFileURL,
      title: title,
      total: max(1, total)
    )
    imports.append(task)
    if let onCancel { cancelHandlers[id] = onCancel }
    return id
  }

  func advanceImport(
    _ id: UUID,
    completed: Int? = nil,
    by delta: Int = 1,
    failed: Bool = false,
    detail: String? = nil
  ) {
    guard let idx = imports.firstIndex(where: { $0.id == id }) else { return }
    let total = imports[idx].total
    if let completed {
      imports[idx].completed = min(total, max(0, completed))
    } else {
      imports[idx].completed = min(total, imports[idx].completed + max(0, delta))
    }
    if failed { imports[idx].failed += 1 }
    imports[idx].itemFraction = 0
    if let detail, !detail.isEmpty { imports[idx].detail = detail }
  }

  func updateImportItemProgress(_ id: UUID, fraction: Double, detail: String? = nil) {
    guard let idx = imports.firstIndex(where: { $0.id == id }) else { return }
    imports[idx].itemFraction = min(1, max(0, fraction))
    if let detail, !detail.isEmpty { imports[idx].detail = detail }
  }

  func finishImport(_ id: UUID) {
    imports.removeAll { $0.id == id }
    cancelHandlers.removeValue(forKey: id)
  }

  func cancelImport(_ id: UUID) {
    let handler = cancelHandlers.removeValue(forKey: id)
    imports.removeAll { $0.id == id }
    handler?()
  }

  func canCancel(_ id: UUID) -> Bool {
    cancelHandlers[id] != nil
  }

  func activeImports(for dir: URL) -> [ImportTask] {
    let target = dir.standardizedFileURL
    return imports.filter { $0.projectDir == target }
  }

  func importSummary(for dir: URL) -> EditorTasksSummary.ImportTotals {
    let active = activeImports(for: dir)
    return EditorTasksSummary.ImportTotals(
      count: active.count,
      completed: active.reduce(0) { $0 + $1.completed },
      total: active.reduce(0) { $0 + $1.total }
    )
  }
}

/// Pure formatting and aggregation helpers for the Tasks pill and popover.
enum EditorTasksSummary {
  struct ImportTotals: Equatable {
    let count: Int
    let completed: Int
    let total: Int
  }

  struct PreparingSummary: Equatable {
    let readyCount: Int
    let totalCount: Int
    let activeCount: Int
    let progress: Double
    let currentFileName: String?
    let currentStage: String?
  }

  /// Summarizes clips currently being prepared for AI in this project; nil when preparation isn't running or all clips are ready.
  /// Idle `.queued` clips (waiting for an explicit "Prepare for AI" tap) do NOT trigger the spinning progress pill.
  @MainActor
  static func preparing(
    clips: [ImportedClip],
    isRunning: Bool = false,
    aiReady: Int? = nil,
    aiTotal: Int? = nil
  ) -> PreparingSummary? {
    let total = clips.count
    guard total > 0 else { return nil }
    var ready = 0
    var active = 0
    var hasAnalyzing = false
    var activeFractionSum = 0.0
    var firstFile: String? = nil
    var firstStage: String? = nil

    for c in clips {
      switch c.status {
      case .done, .failed:
        ready += 1
      case .queued:
        active += 1
      case .analyzing(let stage, let p):
        active += 1
        hasAnalyzing = true
        let frac = Stage(rawValue: stage).map { AnalysisRunner.fraction($0, p) } ?? min(1, max(0, p))
        activeFractionSum += frac
        if firstFile == nil {
          firstFile = c.file.lastPathComponent
          firstStage = stageText(stage)
        }
      }
    }
    guard hasAnalyzing || isRunning else { return nil }
    if active > 0 {
      let progress = min(1, max(0, (Double(ready) + activeFractionSum) / Double(total)))
      return PreparingSummary(
        readyCount: ready,
        totalCount: total,
        activeCount: active,
        progress: progress,
        currentFileName: firstFile,
        currentStage: firstStage
      )
    }
    if isRunning, let aiReady, let aiTotal, aiTotal > 0, aiReady < aiTotal {
      let remaining = aiTotal - aiReady
      let progress = min(1, max(0, Double(aiReady) / Double(aiTotal)))
      return PreparingSummary(
        readyCount: aiReady,
        totalCount: aiTotal,
        activeCount: remaining,
        progress: progress,
        currentFileName: nil,
        currentStage: "Reading for AI"
      )
    }
    return nil
  }

  /// Plain-English description for a clip preparation stage.
  static func stageText(_ stage: String) -> String {
    switch stage {
    case "probe", "starting": "Opening file"
    case "audio": "Reading audio"
    case "pauses": "Finding pauses"
    case "orientation": "Checking orientation"
    case "thumbnails": "Making previews"
    case "faces": "Finding faces"
    case "labels": "Reading labels"
    case "moments": "Finding key moments"
    case "transcript": "Transcribing speech"
    case "proxy": "Making editing copy"
    default: "Preparing"
    }
  }

  /// Label for the Player header button; nil when nothing is running.
  static func headerLabel(
    imports: ImportTotals,
    features: Int,
    preparing: PreparingSummary?
  ) -> String? {
    if imports.count > 0 && features > 0 {
      return "Tasks (\(imports.count + features))…"
    }
    if imports.count > 0 {
      if imports.total > 1 { return "Importing \(imports.completed)/\(imports.total)…" }
      return "Importing…"
    }
    if features > 0 {
      return "Applying \(features) \(features == 1 ? "feature" : "features")…"
    }
    if let p = preparing {
      if p.totalCount > 1 { return "Preparing \(p.readyCount)/\(p.totalCount)…" }
      return "Preparing media…"
    }
    return nil
  }

}
