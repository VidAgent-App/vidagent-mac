// Direct Mac workspace tools for Edit Pilot & Local Connector (LocalToolGroups.swift):
// projects, project folders, 30-day Trash, in-project media folders/bins, removing/copying media,
// and importing local Mac files. They work offline, and on the project library screen when no timeline is open.
import Foundation
import UniformTypeIdentifiers
import VideoAgentCore

extension LocalTimelineBridge {
  nonisolated static let workspaceToolDefinitions: [[String: Any]] = [
    tool("list_projects", "List all VidAgent projects on this Mac (name, title, folder, clip count, whether it's open) and all project folders (including empty ones). Optional `folder` filters by folder name (or \"\" for unfiled).", properties: [
      "folder": ["type": "string", "description": "Optional folder name filter, or \"\" for unfiled projects."]
    ]),
    tool("list_folders", "List all project folders (including empty ones) with their ids, names, and the projects inside each, plus unfiled projects.", properties: [:]),
    tool("create_folder", "Create a new project folder (even empty).", properties: [
      "name": ["type": "string", "description": "Folder name."]
    ], required: ["name"]),
    tool("rename_folder", "Rename an existing project folder by current name or id.", properties: [
      "folder": ["type": "string", "description": "Current folder name or id (list_folders)."],
      "to": ["type": "string", "description": "New folder name."]
    ], required: ["folder", "to"]),
    tool("delete_folder", "Delete a project folder by name or id. All projects inside stay safely unfiled.", properties: [
      "folder": ["type": "string", "description": "Folder name or id to delete."]
    ], required: ["folder"]),
    tool("create_project", "Create a new empty project on this Mac with a title, optional prompt, and optional folder.", properties: [
      "title": ["type": "string"],
      "prompt": ["type": "string"],
      "folder": ["type": "string"]
    ], required: ["title"]),
    tool("move_project", "Move a project into a folder by name (created if missing), or pass folder \"\" to remove it from its folder.", properties: [
      "project": ["type": "string", "description": "Project name (list_projects)."],
      "folder": ["type": "string", "description": "Target folder name, or \"\" to unfile."]
    ], required: ["project", "folder"]),
    tool("move_projects", "Move multiple projects at once into a folder (created if missing) or out of folders (\"\").", properties: [
      "projects": ["type": "array", "items": ["type": "string"]],
      "folder": ["type": "string"]
    ], required: ["projects", "folder"]),
    tool("rename_project", "Rename a project's title (defaults to the open project if `project` is omitted).", properties: [
      "project": ["type": "string"],
      "title": ["type": "string"]
    ], required: ["title"]),
    tool("duplicate_project", "Duplicate a local project (clones media, edits, cutouts, cover, and keeps its folder).", properties: [
      "project": ["type": "string"],
      "title": ["type": "string", "description": "Optional custom title for the copy."]
    ]),
    tool("open_project", "Open or switch to a project in VidAgent on this Mac, optionally opening its timeline editor directly.", properties: [
      "project": ["type": "string", "description": "Project name (list_projects)."],
      "openTimeline": ["type": "boolean", "description": "When true, opens the project's timeline editor."]
    ], required: ["project"]),
    tool("trash_project", "Move a local project into 30-day Recently Deleted Trash (recoverable via restore_project; originals in Photos/Finder untouched). Requires confirm: true.", properties: [
      "project": ["type": "string"],
      "confirm": ["type": "boolean", "description": "Must be true to confirm moving this project to 30-day Trash."]
    ], required: ["project", "confirm"]),
    tool("restore_project", "Restore a trashed project from 30-day Trash back into the active project list.", properties: [
      "project": ["type": "string", "description": "Trashed project name (list_trash)."]
    ], required: ["project"]),
    tool("list_trash", "List projects currently sitting in 30-day Recently Deleted Trash.", properties: [:]),
    tool("list_media_folders", "List the in-project media folders/bins and which clips sit in each (defaults to the open project).", properties: [
      "project": ["type": "string"]
    ]),
    tool("create_media_folder", "Create an in-project media folder/bin inside the Media panel, optionally placing clips into it.", properties: [
      "name": ["type": "string"],
      "clips": ["type": "array", "items": ["type": "string"]],
      "project": ["type": "string"]
    ], required: ["name"]),
    tool("rename_media_folder", "Rename an in-project media folder/bin.", properties: [
      "folder": ["type": "string"],
      "to": ["type": "string"],
      "project": ["type": "string"]
    ], required: ["folder", "to"]),
    tool("delete_media_folder", "Delete an in-project media folder/bin while keeping all clips safely in the project (unfiled).", properties: [
      "folder": ["type": "string"],
      "project": ["type": "string"]
    ], required: ["folder"]),
    tool("move_media_to_folder", "Move one or more clips into an in-project media folder/bin (created if missing), or folder \"\" to unfile.", properties: [
      "clips": ["type": "array", "items": ["type": "string"]],
      "folder": ["type": "string"],
      "project": ["type": "string"]
    ], required: ["clips", "folder"]),
    tool("remove_media", "Remove one or more clips from a project's media library (originals in Finder/Photos are never touched). Refuses clips currently used on the timeline unless force: true. Requires confirm: true.", properties: [
      "clips": ["type": "array", "items": ["type": "string"]],
      "confirm": ["type": "boolean"],
      "force": ["type": "boolean", "description": "Set true to remove clips even if referenced in the timeline or cover."],
      "project": ["type": "string"]
    ], required: ["clips", "confirm"]),
    tool("copy_media_to_project", "Copy one or more media clips from one local project into another project on this Mac.", properties: [
      "fromProject": ["type": "string"],
      "toProject": ["type": "string"],
      "clips": ["type": "array", "items": ["type": "string"]],
      "folder": ["type": "string", "description": "Optional destination media folder name."]
    ], required: ["fromProject", "toProject", "clips"]),
    tool("import_local_file", "Import one or more local video, photo, or audio files from this Mac's user media folders (Desktop, Documents, Downloads, Movies, Music, or Volumes) into a project (copies them; never moves originals). Requires confirm: true.", properties: [
      "paths": ["type": "array", "items": ["type": "string"], "description": "Absolute local file paths on this Mac."],
      "confirm": ["type": "boolean", "description": "Must be true to confirm importing local files from disk."],
      "folder": ["type": "string", "description": "Optional in-project media folder name."],
      "project": ["type": "string"]
    ], required: ["paths", "confirm"]),
  ]

  static let workspaceToolGuideline = "Projects, folders & media bins: manage project folders (`list_folders`, `create_folder`, `rename_folder`, `delete_folder`, `move_project`, `move_projects`), projects (`list_projects`, `create_project`, `rename_project`, `duplicate_project`, `open_project`, `trash_project`, `restore_project`, `list_trash`), in-project media folders (`list_media_folders`, `create_media_folder`, `rename_media_folder`, `delete_media_folder`, `move_media_to_folder`), and media (`remove_media`, `copy_media_to_project`, `import_local_file`)."

  /// Executes workspace/library/folder/media-bin tools. Works both when a timeline editor is open (`model != nil`)
  /// AND in library mode when no timeline editor is open (`model == nil`).
  func runWorkspaceTool(name: String, args: [String: Any], model: TimelineEditorModel?, desktop: MacEditorState?) async -> ToolOutcome? {
    switch name {
    case "list_projects": return toolWorkspaceListProjects(args: args, openProject: model?.store.name)
    case "list_folders": return toolWorkspaceListFolders()
    case "create_folder": return toolWorkspaceCreateFolder(args: args)
    case "rename_folder": return toolWorkspaceRenameFolder(args: args)
    case "delete_folder": return toolWorkspaceDeleteFolder(args: args)
    case "create_project": return toolWorkspaceCreateProject(args: args)
    case "move_project": return toolWorkspaceMoveProject(args: args)
    case "move_projects": return toolWorkspaceMoveProjects(args: args)
    case "rename_project": return toolWorkspaceRenameProject(args: args, defaultStore: model?.store)
    case "duplicate_project": return toolWorkspaceDuplicateProject(args: args, defaultStore: model?.store)
    case "open_project": return toolWorkspaceOpenProject(args: args)
    case "trash_project": return toolWorkspaceTrashProject(args: args)
    case "restore_project": return toolWorkspaceRestoreProject(args: args)
    case "list_trash": return toolWorkspaceListTrash()
    case "list_media_folders": return toolWorkspaceListMediaFolders(args: args, model: model, desktop: desktop)
    case "create_media_folder": return toolWorkspaceCreateMediaFolder(args: args, model: model, desktop: desktop)
    case "rename_media_folder": return toolWorkspaceRenameMediaFolder(args: args, model: model, desktop: desktop)
    case "delete_media_folder": return toolWorkspaceDeleteMediaFolder(args: args, model: model, desktop: desktop)
    case "move_media_to_folder": return toolWorkspaceMoveMediaToFolder(args: args, model: model, desktop: desktop)
    case "remove_media": return toolWorkspaceRemoveMedia(args: args, model: model, desktop: desktop)
    case "copy_media_to_project": return await toolWorkspaceCopyMedia(args: args, model: model, desktop: desktop)
    case "import_local_file": return await toolWorkspaceImportLocalFile(args: args, model: model, desktop: desktop)
    default: return nil
    }
  }

  private func resolveWorkspaceStore(_ rawName: String?, defaultStore: ProjectStore?) -> ProjectStore? {
    if let raw = rawName?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
      guard ProjectLibrary.names().contains(raw) else { return nil }
      if raw == defaultStore?.name { return defaultStore }
      return ProjectLibrary.live?.store(raw) ?? ProjectStore(name: raw)
    }
    return defaultStore ?? ProjectLibrary.live?.current
  }

  private func foldersSummaryPayload() -> [[String: Any]] {
    let folders = ProjectFolders.shared
    let allNames = Set(ProjectLibrary.names())
    return folders.ordered.map { f in
      let members = allNames.filter { folders.folderID(containing: $0) == f.id }.sorted()
      return ["id": f.id, "name": f.name, "projects": members]
    }
  }

  private func toolWorkspaceListProjects(args: [String: Any], openProject: String?) -> ToolOutcome {
    let folders = ProjectFolders.shared
    let placement = folders.placementByName
    let filterFolder = args["folder"] as? String
    let iso = ISO8601DateFormatter()
    var list: [[String: Any]] = ProjectLibrary.names().map { name in
      let s = ProjectLibrary.live?.store(name) ?? ProjectStore(name: name)
      var d: [String: Any] = [
        "name": name,
        "title": s.title,
        "folder": placement[name] ?? NSNull(),
        "media": s.clips.count,
        "hasEdit": s.hasEdit,
        "updatedAt": iso.string(from: s.updated)
      ]
      if name == openProject { d["open"] = true }
      return d
    }
    if let filterFolder {
      let want = filterFolder.trimmingCharacters(in: .whitespacesAndNewlines)
      list = list.filter { item in
        let f = item["folder"] as? String
        if want.isEmpty { return f == nil }
        return f?.compare(want, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
      }
    }
    list.sort { ($0["updatedAt"] as? String ?? "") > ($1["updatedAt"] as? String ?? "") }
    return ToolOutcome(
      ok: true,
      text: Self.encodeJSON(["projects": list, "folders": foldersSummaryPayload()]),
      stepSummary: "Listed \(list.count) project\(list.count == 1 ? "" : "s")"
    )
  }

  private func toolWorkspaceListFolders() -> ToolOutcome {
    let folders = ProjectFolders.shared
    let unfiled = ProjectLibrary.names().filter { folders.folderID(containing: $0) == nil }.sorted()
    let list = foldersSummaryPayload()
    return ToolOutcome(
      ok: true,
      text: Self.encodeJSON(["folders": list, "unfiled": unfiled]),
      stepSummary: "Listed \(list.count) folder\(list.count == 1 ? "" : "s")"
    )
  }

  private func findFolder(matching ref: String) -> ProjectFolders.Folder? {
    let want = ref.trimmingCharacters(in: .whitespacesAndNewlines)
    let all = ProjectFolders.shared.folders
    return all.first(where: { $0.id == want })
      ?? all.first(where: { $0.name.compare(want, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame })
  }

  private func toolWorkspaceCreateFolder(args: [String: Any]) -> ToolOutcome {
    let name = (args["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty else { return ToolOutcome(ok: false, text: "Give the folder a name.", stepSummary: "Invalid folder name") }
    if let existing = findFolder(matching: name) {
      return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "created": false, "id": existing.id, "name": existing.name, "folders": foldersSummaryPayload()]), stepSummary: "Folder already exists")
    }
    let created = ProjectFolders.shared.create(name: name)
    return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "created": true, "id": created.id, "name": created.name, "folders": foldersSummaryPayload()]), stepSummary: "Created folder “\(created.name)”")
  }

  private func toolWorkspaceRenameFolder(args: [String: Any]) -> ToolOutcome {
    let ref = (args["folder"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let to = (args["to"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !ref.isEmpty, !to.isEmpty else { return ToolOutcome(ok: false, text: "Provide both `folder` and `to`.", stepSummary: "Invalid rename") }
    guard let target = findFolder(matching: ref) else {
      return ToolOutcome(ok: false, text: "No folder named \"\(ref)\" (check list_folders).", stepSummary: "Folder not found")
    }
    if let clash = findFolder(matching: to), clash.id != target.id {
      return ToolOutcome(ok: false, text: "A folder named \"\(clash.name)\" already exists.", stepSummary: "Folder already exists")
    }
    let oldName = target.name
    ProjectFolders.shared.rename(target.id, to: to)
    return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "id": target.id, "oldName": oldName, "name": to, "folders": foldersSummaryPayload()]), stepSummary: "Renamed folder to “\(to)”")
  }

  private func toolWorkspaceDeleteFolder(args: [String: Any]) -> ToolOutcome {
    let ref = (args["folder"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard let target = findFolder(matching: ref) else {
      return ToolOutcome(ok: false, text: "No folder named \"\(ref)\" (check list_folders).", stepSummary: "Folder not found")
    }
    ProjectFolders.shared.delete(target.id)
    return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "deleted": ["id": target.id, "name": target.name], "folders": foldersSummaryPayload()]), stepSummary: "Deleted folder “\(target.name)”")
  }

  private func toolWorkspaceCreateProject(args: [String: Any]) -> ToolOutcome {
    let title = (args["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !title.isEmpty else { return ToolOutcome(ok: false, text: "Give the project a title.", stepSummary: "Missing title") }
    let projectName = ProjectLibrary.newProjectName()
    do {
      _ = try ProjectLibrary.createProjectDirectory(name: projectName)
    } catch {
      return ToolOutcome(ok: false, text: "Couldn't create project folder: \(error.localizedDescription)", stepSummary: "Create failed")
    }
    let s = ProjectStore(name: projectName)
    s.title = String(title.prefix(120))
    if let prompt = (args["prompt"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !prompt.isEmpty {
      s.settings.prompt = prompt
    }
    s.saveMeta()
    let folder = (args["folder"] as? String).flatMap { ProjectFolders.shared.file(s.name, in: $0) }
    NotificationCenter.default.post(name: .projectsChanged, object: nil)
    return ToolOutcome(
      ok: true,
      text: Self.encodeJSON(["ok": true, "name": s.name, "title": s.title, "folder": folder ?? NSNull()]),
      stepSummary: "Created project “\(s.title)”"
    )
  }

  private func toolWorkspaceMoveProject(args: [String: Any]) -> ToolOutcome {
    let name = (args["project"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard ProjectLibrary.names().contains(name) else {
      return ToolOutcome(ok: false, text: "No project named \"\(name)\" on this Mac.", stepSummary: "Project not found")
    }
    let want = (args["folder"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    if want.isEmpty {
      ProjectFolders.shared.move(name, to: nil)
      return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "project": name, "folder": NSNull(), "folders": foldersSummaryPayload()]), stepSummary: "Removed project from folder")
    }
    let folder: String
    if let existing = findFolder(matching: want) {
      ProjectFolders.shared.move(name, to: existing.id)
      folder = existing.name
    } else {
      folder = ProjectFolders.shared.file(name, in: want) ?? want
    }
    return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "project": name, "folder": folder, "folders": foldersSummaryPayload()]), stepSummary: "Moved project to “\(folder)”")
  }

  private func toolWorkspaceMoveProjects(args: [String: Any]) -> ToolOutcome {
    guard let names = args["projects"] as? [String], !names.isEmpty else {
      return ToolOutcome(ok: false, text: "Pass `projects` to move.", stepSummary: "No projects given")
    }
    let known = Set(ProjectLibrary.names())
    let missing = names.filter { !known.contains($0) }
    guard missing.isEmpty else {
      return ToolOutcome(ok: false, text: "Unknown project(s): \(missing.joined(separator: ", ")).", stepSummary: "Project not found")
    }
    let want = (args["folder"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    var destName: String?
    var destID: String?
    if !want.isEmpty {
      let f = findFolder(matching: want) ?? ProjectFolders.shared.create(name: want)
      destID = f.id
      destName = f.name
    }
    for n in names { ProjectFolders.shared.move(n, to: destID) }
    return ToolOutcome(
      ok: true,
      text: Self.encodeJSON(["ok": true, "moved": names, "folder": destName ?? NSNull(), "folders": foldersSummaryPayload()]),
      stepSummary: destName.map { "Moved \(names.count) project(s) to “\($0)”" } ?? "Removed \(names.count) project(s) from folders"
    )
  }

  private func toolWorkspaceRenameProject(args: [String: Any], defaultStore: ProjectStore?) -> ToolOutcome {
    guard let target = resolveWorkspaceStore(args["project"] as? String, defaultStore: defaultStore) else {
      return ToolOutcome(ok: false, text: "Project not found on this Mac.", stepSummary: "Project not found")
    }
    let title = (args["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !title.isEmpty else { return ToolOutcome(ok: false, text: "Give the project a title.", stepSummary: "Missing title") }
    let oldTitle = target.title
    guard target.rename(String(title.prefix(120))) else {
      return ToolOutcome(ok: false, text: "Couldn't rename project.", stepSummary: "Rename failed")
    }
    NotificationCenter.default.post(name: .projectsChanged, object: nil)
    return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "project": target.name, "oldTitle": oldTitle, "title": target.title]), stepSummary: "Renamed project to “\(target.title)”")
  }

  private func toolWorkspaceDuplicateProject(args: [String: Any], defaultStore: ProjectStore?) -> ToolOutcome {
    guard let target = resolveWorkspaceStore(args["project"] as? String, defaultStore: defaultStore),
          let library = ProjectLibrary.live,
          let newName = library.duplicate(target.name) else {
      return ToolOutcome(ok: false, text: "Couldn't duplicate project on this Mac.", stepSummary: "Duplicate failed")
    }
    let copyStore = library.store(newName)
    if let custom = (args["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
      _ = copyStore.rename(String(custom.prefix(120)))
    }
    NotificationCenter.default.post(name: .projectsChanged, object: nil)
    return ToolOutcome(
      ok: true,
      text: Self.encodeJSON(["ok": true, "name": newName, "title": copyStore.title, "folder": ProjectFolders.shared.placementByName[newName] ?? NSNull()]),
      stepSummary: "Duplicated project as “\(copyStore.title)”"
    )
  }

  private func toolWorkspaceOpenProject(args: [String: Any]) -> ToolOutcome {
    let name = (args["project"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard ProjectLibrary.names().contains(name) else {
      return ToolOutcome(ok: false, text: "No project named \"\(name)\" on this Mac.", stepSummary: "Project not found")
    }
    let openTimeline = (args["openTimeline"] as? Bool) == true
    guard let library = ProjectLibrary.live else {
      return ToolOutcome(ok: false, text: "VidAgent's project library isn't open yet. Try again in a moment.", stepSummary: "Library not ready")
    }
    _ = library.openFromAI(name, openTimeline: openTimeline)
    return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "project": name, "openTimeline": openTimeline]), stepSummary: "Opened project \(name)")
  }

  private func toolWorkspaceTrashProject(args: [String: Any]) -> ToolOutcome {
    guard (args["confirm"] as? Bool) == true else {
      return ToolOutcome(ok: false, text: "Pass confirm: true to move this project to 30-day Trash.", stepSummary: "Confirmation required")
    }
    let name = (args["project"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    if EditorResume.open?.store.name == name {
      return ToolOutcome(ok: false, text: "Close \"\(name)\" in the timeline editor before moving it to Trash.", stepSummary: "Project is open")
    }
    guard let library = ProjectLibrary.live, library.trashProject(name) else {
      return ToolOutcome(ok: false, text: "Couldn't move project \"\(name)\" to 30-day Trash.", stepSummary: "Trash failed")
    }
    return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "project": name, "trashed": true, "recoverableDays": ProjectLibrary.trashRetentionDays]), stepSummary: "Moved project to 30-day Trash")
  }

  private func toolWorkspaceRestoreProject(args: [String: Any]) -> ToolOutcome {
    let name = (args["project"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard let library = ProjectLibrary.live, let restoredName = library.restoreFromTrashReturningName(name) else {
      return ToolOutcome(ok: false, text: "No trashed project named \"\(name)\" on this Mac.", stepSummary: "Restore failed")
    }
    let restored = library.store(restoredName)
    NotificationCenter.default.post(name: .projectsChanged, object: nil)
    return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "project": restoredName, "originalName": name, "title": restored.title, "restored": true]), stepSummary: "Restored “\(restored.title)” from Trash")
  }

  private func toolWorkspaceListTrash() -> ToolOutcome {
    let iso = ISO8601DateFormatter()
    let items: [[String: Any]] = ProjectLibrary.trashedProjects().map {
      ["name": $0.name, "title": $0.title, "deletedAt": iso.string(from: $0.deletedAt), "daysRemaining": $0.daysRemaining, "bytes": $0.bytes]
    }
    return ToolOutcome(ok: true, text: Self.encodeJSON(["trash": items]), stepSummary: "Listed \(items.count) trashed project\(items.count == 1 ? "" : "s")")
  }

  // MARK: - In-project Media Folders & Media Operations

  private func mediaFoldersState(for target: ProjectStore, model: TimelineEditorModel?, desktop: MacEditorState?) -> (map: [String: String], empty: [String]) {
    if let desktop, model?.store.name == target.name {
      return (desktop.mediaFolders, desktop.emptyMediaFolders)
    }
    let saved = MacDesktopSessionState.load(from: target.dir)
    return (saved?.mediaFolders ?? [:], saved?.emptyMediaFolders ?? [])
  }

  private func saveMediaFoldersState(for target: ProjectStore, map: [String: String], empty: [String], model: TimelineEditorModel?, desktop: MacEditorState?) {
    if let desktop, model?.store.name == target.name {
      desktop.mediaFolders = map
      desktop.emptyMediaFolders = empty
    }
    MacDesktopSessionState.updateMediaFoldersSync(in: target.dir, mediaFolders: map, emptyMediaFolders: empty)
    NotificationCenter.default.post(name: .mediaFoldersChanged, object: target.name)
  }

  private func mediaFoldersJSON(for target: ProjectStore, map: [String: String], empty: [String]) -> [String: Any] {
    let validIDs = Set(target.clips.map(\.id))
    let names = MacMediaFolders.names(assigned: map, validIDs: validIDs, empty: empty)
    let folders: [[String: Any]] = names.map { folder in
      ["name": folder, "clips": target.clips.filter { map[$0.id] == folder }.map(\.id)]
    }
    let unfiled = target.clips.filter { map[$0.id] == nil }.map(\.id)
    return ["project": target.name, "folders": folders, "unfiled": unfiled]
  }

  private func toolWorkspaceListMediaFolders(args: [String: Any], model: TimelineEditorModel?, desktop: MacEditorState?) -> ToolOutcome {
    guard let target = resolveWorkspaceStore(args["project"] as? String, defaultStore: model?.store) else {
      return ToolOutcome(ok: false, text: "Project not found on this Mac.", stepSummary: "Project not found")
    }
    let st = mediaFoldersState(for: target, model: model, desktop: desktop)
    let payload = mediaFoldersJSON(for: target, map: st.map, empty: st.empty)
    let count = (payload["folders"] as? [Any])?.count ?? 0
    return ToolOutcome(ok: true, text: Self.encodeJSON(payload), stepSummary: "Listed \(count) media folder\(count == 1 ? "" : "s")")
  }

  private func toolWorkspaceCreateMediaFolder(args: [String: Any], model: TimelineEditorModel?, desktop: MacEditorState?) -> ToolOutcome {
    guard let target = resolveWorkspaceStore(args["project"] as? String, defaultStore: model?.store) else {
      return ToolOutcome(ok: false, text: "Project not found on this Mac.", stepSummary: "Project not found")
    }
    let raw = (args["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !raw.isEmpty else { return ToolOutcome(ok: false, text: "Give the media folder a name.", stepSummary: "Invalid folder name") }
    let clean = String(raw.prefix(80))
    var (map, empty) = mediaFoldersState(for: target, model: model, desktop: desktop)
    let validIDs = Set(target.clips.map(\.id))
    let before = Set(MacMediaFolders.names(assigned: map, validIDs: validIDs, empty: empty))
    let canonical = before.first(where: { $0.compare(clean, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) ?? clean
    if let clips = args["clips"] as? [String] {
      for id in clips where validIDs.contains(id) { map[id] = canonical }
    }
    let after = Set(MacMediaFolders.names(assigned: map, validIDs: validIDs, empty: empty))
    for emptied in before where !after.contains(emptied) && !empty.contains(emptied) { empty.append(emptied) }
    if !map.values.contains(canonical) && !empty.contains(canonical) { empty.append(canonical) }
    saveMediaFoldersState(for: target, map: map, empty: empty, model: model, desktop: desktop)
    var out = mediaFoldersJSON(for: target, map: map, empty: empty)
    out["ok"] = true
    out["created"] = canonical
    return ToolOutcome(ok: true, text: Self.encodeJSON(out), stepSummary: "Created media folder “\(canonical)”")
  }

  private func toolWorkspaceRenameMediaFolder(args: [String: Any], model: TimelineEditorModel?, desktop: MacEditorState?) -> ToolOutcome {
    guard let target = resolveWorkspaceStore(args["project"] as? String, defaultStore: model?.store) else {
      return ToolOutcome(ok: false, text: "Project not found on this Mac.", stepSummary: "Project not found")
    }
    let oldRaw = (args["folder"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let newRaw = (args["to"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !oldRaw.isEmpty, !newRaw.isEmpty else { return ToolOutcome(ok: false, text: "Provide both `folder` and `to`.", stepSummary: "Invalid rename") }
    let nextName = String(newRaw.prefix(80))
    var (map, empty) = mediaFoldersState(for: target, model: model, desktop: desktop)
    let existing = MacMediaFolders.names(assigned: map, validIDs: Set(target.clips.map(\.id)), empty: empty)
    guard let matched = existing.first(where: { $0.compare(oldRaw, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) else {
      return ToolOutcome(ok: false, text: "No media folder named \"\(oldRaw)\".", stepSummary: "Media folder not found")
    }
    let canonicalTarget = existing.first(where: { $0 != matched && $0.compare(nextName, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) ?? nextName
    for (id, f) in map where f == matched { map[id] = canonicalTarget }
    if let i = empty.firstIndex(of: matched) {
      if empty.contains(canonicalTarget) || map.values.contains(canonicalTarget) { empty.remove(at: i) } else { empty[i] = canonicalTarget }
    }
    saveMediaFoldersState(for: target, map: map, empty: empty, model: model, desktop: desktop)
    var out = mediaFoldersJSON(for: target, map: map, empty: empty)
    out["ok"] = true
    out["oldName"] = matched
    out["name"] = canonicalTarget
    return ToolOutcome(ok: true, text: Self.encodeJSON(out), stepSummary: "Renamed media folder to “\(canonicalTarget)”")
  }

  private func toolWorkspaceDeleteMediaFolder(args: [String: Any], model: TimelineEditorModel?, desktop: MacEditorState?) -> ToolOutcome {
    guard let target = resolveWorkspaceStore(args["project"] as? String, defaultStore: model?.store) else {
      return ToolOutcome(ok: false, text: "Project not found on this Mac.", stepSummary: "Project not found")
    }
    let raw = (args["folder"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    var (map, empty) = mediaFoldersState(for: target, model: model, desktop: desktop)
    let existing = MacMediaFolders.names(assigned: map, validIDs: Set(target.clips.map(\.id)), empty: empty)
    guard let matched = existing.first(where: { $0.compare(raw, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) else {
      return ToolOutcome(ok: false, text: "No media folder named \"\(raw)\".", stepSummary: "Media folder not found")
    }
    for (id, f) in map where f == matched { map.removeValue(forKey: id) }
    empty.removeAll { $0 == matched }
    saveMediaFoldersState(for: target, map: map, empty: empty, model: model, desktop: desktop)
    var out = mediaFoldersJSON(for: target, map: map, empty: empty)
    out["ok"] = true
    out["deleted"] = matched
    return ToolOutcome(ok: true, text: Self.encodeJSON(out), stepSummary: "Deleted media folder “\(matched)”")
  }

  private func toolWorkspaceMoveMediaToFolder(args: [String: Any], model: TimelineEditorModel?, desktop: MacEditorState?) -> ToolOutcome {
    guard let target = resolveWorkspaceStore(args["project"] as? String, defaultStore: model?.store) else {
      return ToolOutcome(ok: false, text: "Project not found on this Mac.", stepSummary: "Project not found")
    }
    guard let clipIDs = args["clips"] as? [String], !clipIDs.isEmpty else {
      return ToolOutcome(ok: false, text: "Pass `clips` to move.", stepSummary: "No clips given")
    }
    let validIDs = Set(target.clips.map(\.id))
    let missing = clipIDs.filter { !validIDs.contains($0) }
    guard missing.isEmpty else {
      return ToolOutcome(ok: false, text: "Unknown clip(s): \(missing.joined(separator: ", ")).", stepSummary: "Clips not found")
    }
    let folder = (args["folder"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    var (map, empty) = mediaFoldersState(for: target, model: model, desktop: desktop)
    let before = Set(MacMediaFolders.names(assigned: map, validIDs: validIDs, empty: empty))
    var destCanonical: String?
    if folder.isEmpty {
      for id in clipIDs { map.removeValue(forKey: id) }
    } else {
      let clean = String(folder.prefix(80))
      let canonical = before.first(where: { $0.compare(clean, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) ?? clean
      destCanonical = canonical
      for id in clipIDs { map[id] = canonical }
      empty.removeAll { $0 == canonical }
    }
    let after = Set(MacMediaFolders.names(assigned: map, validIDs: validIDs, empty: empty))
    for emptied in before where !after.contains(emptied) && !empty.contains(emptied) { empty.append(emptied) }
    saveMediaFoldersState(for: target, map: map, empty: empty, model: model, desktop: desktop)
    var out = mediaFoldersJSON(for: target, map: map, empty: empty)
    out["ok"] = true
    out["moved"] = clipIDs
    out["folder"] = destCanonical ?? NSNull()
    return ToolOutcome(ok: true, text: Self.encodeJSON(out), stepSummary: destCanonical.map { "Moved \(clipIDs.count) clip(s) to “\($0)”" } ?? "Removed \(clipIDs.count) clip(s) from media folder")
  }

  private func toolWorkspaceRemoveMedia(args: [String: Any], model: TimelineEditorModel?, desktop: MacEditorState?) -> ToolOutcome {
    guard (args["confirm"] as? Bool) == true else {
      return ToolOutcome(ok: false, text: "Pass confirm: true to remove media clips from the project.", stepSummary: "Confirmation required")
    }
    guard let target = resolveWorkspaceStore(args["project"] as? String, defaultStore: model?.store) else {
      return ToolOutcome(ok: false, text: "Project not found on this Mac.", stepSummary: "Project not found")
    }
    guard let clipIDs = args["clips"] as? [String], !clipIDs.isEmpty else {
      return ToolOutcome(ok: false, text: "Pass `clips` to remove.", stepSummary: "No clips given")
    }
    let force = (args["force"] as? Bool) == true
    if !force {
      var used = ProjectStore.referencedClipIDs(in: target.editURL)
      let activeModel = (model?.store.name == target.name ? model : nil) ?? EditorResume.openModel(for: target.name)
      if let activeModel {
        for p in activeModel.cut.pieces where !p.isGap { used.insert(p.clip) }
        for ov in activeModel.cut.clipOverlays { used.insert(ov.clip) }
        for tr in activeModel.cut.tracks { used.insert(tr.clip) }
      }
      let referenced = clipIDs.filter { used.contains($0) }
      if !referenced.isEmpty {
        return ToolOutcome(ok: false, text: "Clip(s) currently used in the timeline or cover: \(referenced.joined(separator: ", ")). Remove them from the edit first or pass force: true.", stepSummary: "Clip in use")
      }
    }
    var liveUsed = Set<String>()
    if let activeModel = (model?.store.name == target.name ? model : nil) ?? EditorResume.openModel(for: target.name) {
      for p in activeModel.cut.pieces where !p.isGap { liveUsed.insert(p.clip) }
      for ov in activeModel.cut.clipOverlays { liveUsed.insert(ov.clip) }
      for tr in activeModel.cut.tracks { liveUsed.insert(tr.clip) }
    }
    var (map, empty) = mediaFoldersState(for: target, model: model, desktop: desktop)
    let beforeNames = Set(MacMediaFolders.names(assigned: map, validIDs: Set(target.clips.map(\.id)), empty: empty))
    var removed: [String] = [], notFound: [String] = [], failed: [String] = []
    var folderChanged = false
    for id in clipIDs {
      guard target.clips.contains(where: { $0.id == id }) else { notFound.append(id); continue }
      if target.removeClip(id, allowWhileEditorOpen: !liveUsed.contains(id)) {
        removed.append(id)
        if map.removeValue(forKey: id) != nil { folderChanged = true }
      } else {
        failed.append(id)
      }
    }
    if folderChanged {
      let afterNames = Set(MacMediaFolders.names(assigned: map, validIDs: Set(target.clips.map(\.id)), empty: empty))
      for emptied in beforeNames where !afterNames.contains(emptied) && !empty.contains(emptied) { empty.append(emptied) }
      saveMediaFoldersState(for: target, map: map, empty: empty, model: model, desktop: desktop)
    }
    let ok = failed.isEmpty && notFound.isEmpty && !removed.isEmpty
    return ToolOutcome(
      ok: ok,
      text: Self.encodeJSON(["ok": ok, "removed": removed, "notFound": notFound, "failed": failed]),
      stepSummary: "Removed \(removed.count) media item\(removed.count == 1 ? "" : "s")"
    )
  }

  private func toolWorkspaceCopyMedia(args: [String: Any], model: TimelineEditorModel?, desktop: MacEditorState?) async -> ToolOutcome {
    guard let src = resolveWorkspaceStore(args["fromProject"] as? String, defaultStore: model?.store),
          let dst = resolveWorkspaceStore(args["toProject"] as? String, defaultStore: nil) else {
      return ToolOutcome(ok: false, text: "Source or destination project not found on this Mac.", stepSummary: "Project not found")
    }
    guard let clipIDs = args["clips"] as? [String], !clipIDs.isEmpty else {
      return ToolOutcome(ok: false, text: "Pass `clips` to copy.", stepSummary: "No clips given")
    }
    let canCommitCopy: @MainActor () -> Bool = { [weak self, weak model] in
      guard let self else { return false }
      return self.isActiveToolCallAuthorized(model: model)
    }
    var copied: [[String: Any]] = [], missing: [String] = []
    for id in clipIDs {
      guard canCommitCopy() else { return Self.sessionRevokedOutcome("Session changed") }
      guard let file = src.media[id], FileManager.default.fileExists(atPath: file.path) else { missing.append(id); continue }
      if let added = await dst.adoptCopyAsync(file, byAI: true, beforeCommit: canCommitCopy) {
        guard canCommitCopy() else { return Self.sessionRevokedOutcome("Session changed") }
        if let credit = src.credits[id] { dst.credits[added.id] = credit }
        copied.append(["sourceId": id, "clip": added.id, "kind": added.kind.rawValue])
      } else if !canCommitCopy() {
        return Self.sessionRevokedOutcome("Session changed")
      }
    }
    guard canCommitCopy() else { return Self.sessionRevokedOutcome("Session changed") }
    guard !copied.isEmpty else {
      return ToolOutcome(ok: false, text: "Couldn't copy any clips\(missing.isEmpty ? "" : " (missing: \(missing.joined(separator: ", ")))").", stepSummary: "Copy failed")
    }
    dst.saveMeta()
    if let folder = (args["folder"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !folder.isEmpty {
      var (map, empty) = mediaFoldersState(for: dst, model: model, desktop: desktop)
      let existing = Set(MacMediaFolders.names(assigned: map, validIDs: Set(dst.clips.map(\.id)), empty: empty))
      let clean = String(folder.prefix(80))
      let canonical = existing.first(where: { $0.compare(clean, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) ?? clean
      for item in copied { if let cid = item["clip"] as? String { map[cid] = canonical } }
      empty.removeAll { $0 == canonical }
      saveMediaFoldersState(for: dst, map: map, empty: empty, model: model, desktop: desktop)
    }
    return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "copied": copied, "missing": missing]), stepSummary: "Copied \(copied.count) clip\(copied.count == 1 ? "" : "s")")
  }

  private func toolWorkspaceImportLocalFile(args: [String: Any], model: TimelineEditorModel?, desktop: MacEditorState?) async -> ToolOutcome {
    guard (args["confirm"] as? Bool) == true else {
      return ToolOutcome(ok: false, text: "Pass confirm: true to import local files from this Mac into the project.", stepSummary: "Confirmation required")
    }
    guard let target = resolveWorkspaceStore(args["project"] as? String, defaultStore: model?.store) else {
      return ToolOutcome(ok: false, text: "Project not found on this Mac.", stepSummary: "Project not found")
    }
    let rawPaths = (args["paths"] as? [String]) ?? ((args["path"] as? String).map { [$0] } ?? [])
    guard !rawPaths.isEmpty else { return ToolOutcome(ok: false, text: "Pass one or more local file `paths` to import.", stepSummary: "No paths given") }
    let canCommitImport: @MainActor () -> Bool = { [weak self, weak model] in
      guard let self else { return false }
      return self.isActiveToolCallAuthorized(model: model)
    }
    var imported: [[String: Any]] = [], failed: [[String: Any]] = []
    for raw in rawPaths {
      guard canCommitImport() else {
        return Self.sessionRevokedOutcome("Session changed")
      }
      switch ProjectStore.validateLocalImportPath(raw) {
      case .invalid(let reason):
        failed.append(["path": raw, "error": reason])
      case .valid(let url):
        if let added = await target.adoptCopyAsync(url, byAI: true, beforeCommit: canCommitImport) {
          guard canCommitImport() else {
            return Self.sessionRevokedOutcome("Session changed")
          }
          imported.append(["path": raw, "clip": added.id, "kind": added.kind.rawValue])
        } else if !canCommitImport() {
          return Self.sessionRevokedOutcome("Session changed")
        } else {
          failed.append(["path": raw, "error": "Couldn't copy file into project"])
        }
      }
    }
    guard isActiveToolCallAuthorized(model: model) else {
      return Self.sessionRevokedOutcome("Session changed")
    }
    guard !imported.isEmpty else {
      return ToolOutcome(ok: false, text: "Couldn't import any files (\(failed.compactMap { $0["error"] as? String }.first ?? "check paths")).", stepSummary: "Import failed")
    }
    target.saveMeta()
    if let folder = (args["folder"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !folder.isEmpty {
      var (map, empty) = mediaFoldersState(for: target, model: model, desktop: desktop)
      let existing = Set(MacMediaFolders.names(assigned: map, validIDs: Set(target.clips.map(\.id)), empty: empty))
      let clean = String(folder.prefix(80))
      let canonical = existing.first(where: { $0.compare(clean, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) ?? clean
      for item in imported { if let cid = item["clip"] as? String { map[cid] = canonical } }
      empty.removeAll { $0 == canonical }
      saveMediaFoldersState(for: target, map: map, empty: empty, model: model, desktop: desktop)
    }
    return ToolOutcome(ok: true, text: Self.encodeJSON(["ok": true, "imported": imported, "failed": failed]), stepSummary: "Imported \(imported.count) file\(imported.count == 1 ? "" : "s")")
  }
}
