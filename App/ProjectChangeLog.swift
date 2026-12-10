// Per-project edit Change Log stored as immutable snapshot files inside `<projectDir>/changelog/`.
// Each entry captures `edit.json` and `timeline-draft.json` with timestamp, device name, and summary, so users can
// inspect and restore any earlier state in 1 tap, and a restore never loses the edit it replaces.
import Foundation
import CryptoKit
import SwiftUI

enum ProjectChangeLog {
  static let folderName = "changelog"
  static let maxEntries = 40

  enum Kind: String, Codable, Sendable {
    case saved
    case beforeRestore
    case restored

    var label: String {
      switch self {
      case .saved: "Saved"
      case .beforeRestore: "Before restore"
      case .restored: "Restored"
      }
    }

    var icon: String {
      switch self {
      case .saved: "checkmark.circle.fill"
      case .beforeRestore: "clock.arrow.circlepath"
      case .restored: "arrow.uturn.backward.circle.fill"
      }
    }
  }

  struct Entry: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let createdAt: Date
    let device: String
    let kind: Kind
    let summary: String
    let fingerprint: String
    let editJSON: Data?
    let draftJSON: Data?
    let pieceCount: Int?
  }

  static func folder(in projectDir: URL) -> URL {
    projectDir.appendingPathComponent(folderName, isDirectory: true)
  }

  /// Computes a stable SHA-256 fingerprint for an edit + optional draft snapshot.
  static func fingerprint(edit: Data?, draft: Data?) -> String {
    var hasher = SHA256()
    if let edit { hasher.update(data: edit) }
    hasher.update(data: Data([0x1E]))
    if let draft { hasher.update(data: draft) }
    return hasher.finalize().prefix(12).map { String(format: "%02x", $0) }.joined()
  }

  private static func pieceCount(in editData: Data?) -> Int? {
    guard let editData,
          let obj = try? JSONSerialization.jsonObject(with: editData) as? [String: Any],
          let pieces = obj["pieces"] as? [[String: Any]] else { return nil }
    return pieces.count
  }

  private static let encoder: JSONEncoder = {
    let e = JSONEncoder()
    e.dateEncodingStrategy = .iso8601
    e.outputFormatting = [.sortedKeys]
    return e
  }()

  private static let decoder: JSONDecoder = {
    let d = JSONDecoder()
    d.dateDecodingStrategy = .iso8601
    return d
  }()

  /// Captures the current `edit.json` + `timeline-draft.json` inside `projectDir/changelog/`.
  /// Deduplicates identical consecutive snapshots so opening a project repeatedly never spams entries.
  @discardableResult
  static func record(
    projectDir: URL,
    kind: Kind,
    summary: String,
    device: String = "Mac",
    force: Bool = false
  ) -> Entry? {
    let fm = FileManager.default
    let editURL = projectDir.appendingPathComponent("edit.json")
    let draftURL = projectDir.appendingPathComponent("timeline-draft.json")
    let editData = try? Data(contentsOf: editURL)
    let draftData = try? Data(contentsOf: draftURL)
    guard editData != nil || draftData != nil else { return nil }

    let fp = fingerprint(edit: editData, draft: draftData)
    let existing = entries(in: projectDir)
    if !force, let newest = existing.first, newest.fingerprint == fp {
      return nil
    }

    let now = Date()
    let ms = Int64((now.timeIntervalSince1970 * 1000).rounded())
    let id = "\(ms)-\(UUID().uuidString.prefix(8).lowercased())"
    let entry = Entry(
      id: id,
      createdAt: now,
      device: device,
      kind: kind,
      summary: summary,
      fingerprint: fp,
      editJSON: editData,
      draftJSON: draftData,
      pieceCount: pieceCount(in: editData)
    )

    let dir = folder(in: projectDir)
    let fileName = "\(id).json"
    do {
      try fm.createDirectory(at: dir, withIntermediateDirectories: true)
      let data = try encoder.encode(entry)
      try data.write(to: dir.appendingPathComponent(fileName), options: .atomic)
      prune(in: dir, protecting: fileName)
      return entry
    } catch {
      return nil
    }
  }

  /// Lists all saved Change Log entries for `projectDir`, newest first.
  static func entries(in projectDir: URL) -> [Entry] {
    let dir = folder(in: projectDir)
    guard let files = try? FileManager.default.contentsOfDirectory(
      at: dir,
      includingPropertiesForKeys: nil,
      options: [.skipsHiddenFiles]
    ) else { return [] }
    let decoded = files
      .filter { $0.pathExtension == "json" }
      .compactMap { url -> Entry? in
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(Entry.self, from: data)
      }
    return decoded.sorted { a, b in
      if a.createdAt != b.createdAt { return a.createdAt > b.createdAt }
      return a.id > b.id
    }
  }

  /// Ensures a durable snapshot of the current `edit.json` + `timeline-draft.json` exists in `projectDir/changelog/`
  /// BEFORE a caller overwrites the current edit (a Change Log restore).
  /// Returns `true` only when no edit files exist to back up, a verified snapshot matching the current edit bytes
  /// already exists on disk, or a fresh snapshot was written atomically to disk. Returns `false` on any I/O failure.
  static func ensureSnapshot(
    projectDir: URL,
    kind: Kind,
    summary: String,
    device: String = "Mac"
  ) -> Bool {
    let fm = FileManager.default
    let editURL = projectDir.appendingPathComponent("edit.json")
    let draftURL = projectDir.appendingPathComponent("timeline-draft.json")
    let editExists = fm.fileExists(atPath: editURL.path)
    let draftExists = fm.fileExists(atPath: draftURL.path)
    if !editExists && !draftExists { return true }
    let editData: Data?
    if editExists {
      guard let data = try? Data(contentsOf: editURL) else { return false }
      editData = data
    } else {
      editData = nil
    }
    let draftData: Data?
    if draftExists {
      guard let data = try? Data(contentsOf: draftURL) else { return false }
      draftData = data
    } else {
      draftData = nil
    }
    let fp = fingerprint(edit: editData, draft: draftData)
    // Reuse an existing snapshot ONLY when it is the newest entry (index 0, safely away from `maxEntries` pruning)
    // so recording the subsequent `.restored` entry can never prune away the undo backup.
    if let newest = entries(in: projectDir).first,
       newest.fingerprint == fp, newest.editJSON == editData, newest.draftJSON == draftData {
      return true
    }
    guard let written = record(projectDir: projectDir, kind: kind, summary: summary, device: device, force: true) else {
      return false
    }
    // Verify the written snapshot file actually survived pruning and decodes back with the exact current bytes.
    let writtenURL = folder(in: projectDir).appendingPathComponent("\(written.id).json")
    guard let savedData = try? Data(contentsOf: writtenURL),
          let decoded = try? decoder.decode(Entry.self, from: savedData),
          decoded.fingerprint == fp,
          decoded.editJSON == editData,
          decoded.draftJSON == draftData else {
      return false
    }
    return true
  }

  /// Restores `entry` back into `projectDir` (`edit.json` and `timeline-draft.json`), requiring a verified reversible
  /// backup snapshot on disk BEFORE overwriting the current edit.
  static func restore(
    _ entry: Entry,
    in projectDir: URL,
    device: String = "Mac"
  ) throws {
    guard ensureSnapshot(
      projectDir: projectDir,
      kind: .beforeRestore,
      summary: "Before restoring earlier version",
      device: device
    ) else {
      throw CocoaError(.fileWriteUnknown)
    }
    let fm = FileManager.default
    let editURL = projectDir.appendingPathComponent("edit.json")
    let draftURL = projectDir.appendingPathComponent("timeline-draft.json")
    if let editData = entry.editJSON {
      try editData.write(to: editURL, options: .atomic)
    }
    if let draftData = entry.draftJSON {
      try draftData.write(to: draftURL, options: .atomic)
    } else if fm.fileExists(atPath: draftURL.path) {
      try? fm.removeItem(at: draftURL)
    }
    record(
      projectDir: projectDir,
      kind: .restored,
      summary: "Restored \(entry.summary.lowercased())",
      device: device,
      force: true
    )
  }

  private static func prune(in dir: URL, protecting protectedFile: String? = nil) {
    guard let files = try? FileManager.default.contentsOfDirectory(
      at: dir,
      includingPropertiesForKeys: nil,
      options: [.skipsHiddenFiles]
    ) else { return }
    let jsonFiles = files.filter { $0.pathExtension == "json" }
      .sorted { $0.lastPathComponent > $1.lastPathComponent }
    guard jsonFiles.count > maxEntries else { return }
    let keepBudget = protectedFile != nil ? max(0, maxEntries - 1) : maxEntries
    var keptUnprotected = 0
    for url in jsonFiles {
      if let protectedFile, url.lastPathComponent == protectedFile { continue }
      if keptUnprotected < keepBudget {
        keptUnprotected += 1
        continue
      }
      try? FileManager.default.removeItem(at: url)
    }
  }
}

/// Interactive project Change Log sheet letting creators browse saved snapshots and restore any earlier version.
struct ProjectChangeLogSheet: View {
  let projectName: String
  let projectTitle: String
  var insideEditor: Bool = false
  var onRestored: (() -> Void)? = nil

  @Environment(\.dismiss) private var dismiss
  @State private var entries: [ProjectChangeLog.Entry] = []
  @State private var confirmEntry: ProjectChangeLog.Entry?
  @State private var restoreError: String?

  private var projectDir: URL {
    ProjectLibrary.root.appendingPathComponent(projectName, isDirectory: true)
  }

  var body: some View {
    NavigationStack {
      Group {
        if entries.isEmpty {
          VStack(spacing: 12) {
            Image(systemName: "clock.arrow.circlepath")
              .font(.system(size: 36))
              .foregroundStyle(VA.dim)
            Text("No saved history yet")
              .font(.headline)
              .foregroundStyle(VA.text)
            Text("As you save edits, snapshots appear here so you can jump back anytime.")
              .font(.subheadline)
              .foregroundStyle(VA.dim)
              .multilineTextAlignment(.center)
              .padding(.horizontal, 24)
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(VA.bg.ignoresSafeArea())
        } else {
          ScrollView {
            LazyVStack(spacing: 10) {
              if let restoreError {
                Text(restoreError)
                  .font(.footnote)
                  .foregroundStyle(.red)
                  .frame(maxWidth: .infinity, alignment: .leading)
                  .padding(.bottom, 4)
              }
              ForEach(Array(entries.enumerated()), id: \.element.id) { idx, entry in
                entryRow(entry, isLatest: idx == 0)
              }
            }
            .padding(16)
          }
          .background(VA.bg.ignoresSafeArea())
        }
      }
      .navigationTitle("Change log")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") { dismiss() }
            .fontWeight(.semibold)
            .tint(VA.accent)
        }
      }
      .confirmationDialog(
        "Restore this version of “\(projectTitle == "Untitled video" ? "New video" : projectTitle)”?",
        isPresented: Binding(get: { confirmEntry != nil }, set: { if !$0 { confirmEntry = nil } }),
        titleVisibility: .visible,
        presenting: confirmEntry
      ) { entry in
        Button("Restore version") { performRestore(entry) }
        Button("Cancel", role: .cancel) { confirmEntry = nil }
      } message: { entry in
        Text("Your current edit is saved in the Change log first, so you can switch back anytime. Restoring from \(entry.createdAt.formatted(date: .abbreviated, time: .shortened)) (\(entry.device)).")
      }
      .onAppear { reload() }
    }
    .accessibilityIdentifier("project-change-log-sheet")
  }

  private func entryRow(_ entry: ProjectChangeLog.Entry, isLatest: Bool) -> some View {
    HStack(spacing: 12) {
      Image(systemName: entry.kind.icon)
        .font(.system(size: 16, weight: .semibold))
        .foregroundStyle(isLatest ? VA.accent : VA.dim)
        .frame(width: 34, height: 34)
        .background(isLatest ? VA.gold.opacity(0.16) : VA.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 6) {
          Text(entry.summary)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(VA.text)
            .lineLimit(1)
          if isLatest {
            Text("Current")
              .font(.caption2.weight(.bold))
              .foregroundStyle(.black)
              .padding(.horizontal, 6).padding(.vertical, 2)
              .background(VA.gold, in: Capsule())
          }
        }
        let clipsText = entry.pieceCount.map { " · \($0) \($0 == 1 ? "clip" : "clips")" } ?? ""
        Text("\(entry.createdAt.formatted(.relative(presentation: .named))) · \(entry.device)\(clipsText)")
          .font(.caption)
          .foregroundStyle(VA.dim)
          .lineLimit(1)
      }
      Spacer(minLength: 8)
      if !isLatest {
        Button("Restore") {
          confirmEntry = entry
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(VA.text)
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(VA.ink.opacity(0.08), in: Capsule())
        .buttonStyle(.plain)
        .accessibilityIdentifier("changelog-restore-\(entry.id)")
      }
    }
    .padding(12)
    .background(VA.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
  }

  private func reload() {
    entries = ProjectChangeLog.entries(in: projectDir)
  }

  private func performRestore(_ entry: ProjectChangeLog.Entry) {
    confirmEntry = nil
    restoreError = nil
    // Never overwrite disk while an active TimelineEditor holds this project open outside this sheet (e.g. from
    // Projects or another Mac window), or its next draft autosave would clobber the restored draft.
    if !insideEditor && EditorResume.isOpen(projectName) {
      restoreError = "Close the open timeline editor for this video before restoring an earlier version, or open Change log from inside that editor."
      return
    }
    do {
      try ProjectChangeLog.restore(entry, in: projectDir, device: "Mac")
      if let live = ProjectLibrary.live {
        if let targetStore = live.existingStore(named: projectName) {
          targetStore.editDocumentRevision += 1
          targetStore.editRevision += 1
        }
        live.refresh()
      }
      reload()
      onRestored?()
    } catch {
      restoreError = "Couldn't restore that version: \(error.localizedDescription)"
    }
  }
}
