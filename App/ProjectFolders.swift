// Folders for the project list. One level: a folder holds projects, never another folder. They live in folders.json
// beside the projects, so they stay when the app quits. Deleting a folder only removes the folder: the projects stay,
// listed outside it.
import Foundation
import Observation
import SwiftUI

@MainActor @Observable
final class ProjectFolders {
  struct Folder: Identifiable, Equatable, Codable {
    var id: String
    var name: String
  }

  /// Which naming sheet is up, if any.
  enum Naming: Equatable { case create, rename(String) }

  private(set) var folders: [Folder] = []
  /// Project directory name → folder id. Missing means the project sits outside every folder.
  private var placement: [String: String] = [:]
  var naming: Naming?
  var deleting: Folder?
  var draft = ""
  private var movingAfterCreate: String?

  private let directory: URL
  private var sequence = 0
  private var fileURL: URL { directory.appendingPathComponent("folders.json") }

  /// The folders for the projects on this device.
  static let shared = ProjectFolders(directory: ProjectLibrary.root)

  init(directory: URL) {
    self.directory = directory
    load()
  }

  /// Alphabetical, so a renamed folder lands where its name belongs.
  var ordered: [Folder] {
    folders.sorted {
      let byName = $0.name.localizedStandardCompare($1.name)
      return byName == .orderedSame ? $0.id < $1.id : byName == .orderedAscending
    }
  }

  func folderID(containing project: String) -> String? {
    guard let id = placement[project], folders.contains(where: { $0.id == id }) else { return nil }
    return id
  }

  func videos(_ videos: [ProjectLibrary.Summary], in folderID: String) -> [ProjectLibrary.Summary] {
    videos.filter { placement[$0.name] == folderID }
  }

  func unfiled(_ videos: [ProjectLibrary.Summary]) -> [ProjectLibrary.Summary] {
    videos.filter { folderID(containing: $0.name) == nil }
  }

  @discardableResult func create(name: String) -> Folder {
    let folder = Folder(id: newID(), name: cleaned(name))
    folders.append(folder)
    save()
    return folder
  }

  func rename(_ id: String, to name: String) {
    guard let i = folders.firstIndex(where: { $0.id == id }) else { return }
    folders[i].name = cleaned(name)
    save()
  }

  /// Removes the folder. Projects that were in it stay on disk and show up outside every folder.
  func delete(_ id: String) {
    folders.removeAll { $0.id == id }
    placement = placement.filter { $0.value != id }
    save()
  }

  /// `folder` nil takes the project back out. A folder id that doesn't exist does the same.
  func move(_ project: String, to folder: String?) {
    placement[project] = folder.flatMap { f in folders.contains(where: { $0.id == f }) ? f : nil }
    save()
  }

  /// Drag-and-drop payload for moving a project into or out of a folder (`"va-project:<name>"`).
  static let dragPrefix = "va-project:"
  static func dragPayload(for project: String) -> String { dragPrefix + project }
  static func parseDragPayload(_ payload: String) -> String? {
    guard payload.hasPrefix(dragPrefix) else { return nil }
    let name = String(payload.dropFirst(dragPrefix.count))
    return name.isEmpty ? nil : name
  }

  /// Moves dragged project payloads into `folderID` (or `nil` to remove from any folder).
  /// Returns `true` when at least one valid project payload was dropped; skips redundant moves when already there.
  @discardableResult
  func handleDrop(_ payloads: [String], to folderID: String?) -> Bool {
    let names = payloads.compactMap(Self.parseDragPayload)
    guard !names.isEmpty else { return false }
    let target = folderID.flatMap { id in folders.contains(where: { $0.id == id }) ? id : nil }
    var seen = Set<String>()
    for name in names where seen.insert(name).inserted {
      if self.folderID(containing: name) != target {
        move(name, to: target)
      }
    }
    return true
  }

  /// Each project's folder by the folder's name (an AI's list_projects).
  var placementByName: [String: String] {
    placement.compactMapValues { id in folders.first { $0.id == id }?.name }
  }

  /// A project into the folder with this name (any case), made first when there's none (an AI's create_project or
  /// move_project). Returns the folder's name; nil for a blank name.
  @discardableResult func file(_ project: String, in name: String) -> String? {
    guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    let want = cleaned(name)
    let folder = folders.first { $0.name.compare(want, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame } ?? create(name: want)
    move(project, to: folder.id)
    return folder.name
  }

  /// Drops placements for projects that are gone, so a deleted video doesn't linger in the file.
  func sync(existing names: Set<String>) {
    let kept = placement.filter { names.contains($0.key) }
    guard kept.count != placement.count else { return }
    placement = kept
    save()
  }

  func beginCreate(moving project: String? = nil) {
    draft = ""
    movingAfterCreate = project
    deleting = nil
    naming = .create
  }

  func beginRename(_ id: String) {
    guard let folder = folders.first(where: { $0.id == id }) else { return }
    draft = folder.name
    movingAfterCreate = nil
    deleting = nil
    naming = .rename(id)
  }

  func beginDelete(_ folder: Folder) {
    naming = nil
    movingAfterCreate = nil
    deleting = folder
  }

  func commitNaming() {
    let intent = naming, name = draft, project = movingAfterCreate
    guard intent != nil else { return }
    naming = nil
    draft = ""
    movingAfterCreate = nil
    switch intent {
    case .create:
      let folder = create(name: name)
      if let project { move(project, to: folder.id) }
    case .rename(let id): rename(id, to: name)
    case .none: break
    }
  }

  func cancelNaming() {
    naming = nil
    draft = ""
    movingAfterCreate = nil
  }

  func commitDelete() {
    let folder = deleting
    deleting = nil
    if let folder { delete(folder.id) }
  }

  private func newID() -> String {
    sequence += 1
    return "f\(Int(Date().timeIntervalSince1970 * 1000))-\(sequence)-\(UUID().uuidString.prefix(6).lowercased())"
  }

  private func cleaned(_ name: String) -> String {
    let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
    if t.isEmpty { return "Untitled folder" }
    return t.count > 80 ? String(t.prefix(80)) : t
  }

  private struct File: Codable {
    var folders: [Folder]
    var placement: [String: String]
  }

  private func load() {
    guard let data = try? Data(contentsOf: fileURL), let file = try? ProjectStore.decoder.decode(File.self, from: data) else {
      folders = []; placement = [:]; return
    }
    let ids = Set(file.folders.map(\.id))
    folders = file.folders
    placement = file.placement.filter { ids.contains($0.value) }
  }

  private func save() {
    if folders.isEmpty && placement.isEmpty {
      try? FileManager.default.removeItem(at: fileURL)
      return
    }
    try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    let file = File(folders: folders, placement: placement)
    if let data = try? ProjectStore.encoder.encode(file) { try? data.write(to: fileURL, options: .atomic) }
  }
}

/// Move a project into a folder, or back out, from a video's context menu.
@MainActor @ViewBuilder func projectMoveMenu(project: String, folders: ProjectFolders) -> some View {
  Menu("Move to Folder") {
    if folders.folderID(containing: project) != nil {
      Button("Remove from folder") { folders.move(project, to: nil) }
    }
    ForEach(folders.ordered) { folder in
      if folder.id != folders.folderID(containing: project) {
        Button(folder.name) { folders.move(project, to: folder.id) }
      }
    }
    if !folders.ordered.isEmpty { Divider() }
    Button("New folder", systemImage: "folder.badge.plus") { folders.beginCreate(moving: project) }
  }
}

/// One host for the sidebar and project browser: the naming card, and the question before deleting a folder.
struct FolderPrompts: ViewModifier {
  @Bindable var folders: ProjectFolders
  @FocusState private var nameFocused: Bool

  func body(content: Content) -> some View {
    content
      .overlay {
        if folders.naming != nil {
          ZStack {
            Color.black.opacity(0.28).ignoresSafeArea()
              .onTapGesture { folders.cancelNaming() }
            VStack(alignment: .leading, spacing: 14) {
              Text(folders.naming == .create ? "New folder" : "Rename folder").font(.headline).foregroundStyle(VA.text)
              Text(folders.naming == .create ? "Videos stay where they are until you move them in." : "The videos in it stay in this folder.")
                .font(.subheadline).foregroundStyle(VA.dim)
              TextField("Folder name", text: $folders.draft)
                .textFieldStyle(.plain).font(.body).foregroundStyle(VA.text)
                .padding(10).background(VA.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                .focused($nameFocused)
                .onSubmit { folders.commitNaming() }
                .accessibilityIdentifier("folder-name-field")
              HStack(spacing: 8) {
                Spacer()
                Button("Cancel") { folders.cancelNaming() }
                  .foregroundStyle(VA.dim).keyboardShortcut(.cancelAction)
                Button(folders.naming == .create ? "Create" : "Save") { folders.commitNaming() }
                  .foregroundStyle(.black).padding(.horizontal, 14).padding(.vertical, 8)
                  .background(VA.gold, in: Capsule())
                  .keyboardShortcut(.defaultAction)
                  .accessibilityIdentifier("folder-name-confirm")
              }
              .font(.subheadline.weight(.semibold))
            }
            .padding(20).frame(width: 340)
            .background(VA.card, in: RoundedRectangle(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(VA.line) }
          }
          .onAppear { nameFocused = true }
        }
      }
      .confirmationDialog("Delete \(folders.deleting?.name ?? "this folder")?", isPresented: Binding(
        get: { folders.deleting != nil },
        set: { if !$0 { folders.deleting = nil } }
      ), titleVisibility: .visible) {
        if let folder = folders.deleting {
          Button("Delete folder", role: .destructive) { folders.delete(folder.id); folders.deleting = nil }
        }
      } message: { Text("The videos in it stay in My projects, outside the folder.") }
      .onAppear { folders.sync(existing: Set(ProjectLibrary.names())) }
  }
}

extension View {
  func folderPrompts(_ folders: ProjectFolders) -> some View { modifier(FolderPrompts(folders: folders)) }
}
