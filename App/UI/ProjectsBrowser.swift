// My projects: every video in the library folder on this device as a grid of cards or a list of rows (the choice is
// remembered), sorted by when it was last changed or by name, with a search once there are a few. The Mac's My
// projects page.
import SwiftUI

struct ProjectsBrowser: View {
  @Bindable var library: ProjectLibrary
  let open: (String) -> Void
  var showsTitle = false                                 // the My projects page has a title; a picker in a sheet doesn't
  var projectFolders: ProjectFolders? = nil
  var picking = false                                    // choosing a video for something (Explore › Skills): no editing
  @AppStorage("projectsLayout") private var layout = Layout.grid
  @AppStorage("projectsSort") private var sort = Sort.recent
  @AppStorage("projectsCollapsedFolders") private var collapsedFolders = ""
  @State private var query = ""
  private struct PendingLocalDelete: Equatable {
    let name: String
    let title: String
    let moveToTrash: Bool
    let folderIdentity: String?
  }
  @State private var deleting: PendingLocalDelete?
  @State private var renaming: ProjectLibrary.Summary?
  @State private var renameText = ""
  @State private var templateTarget: ProjectStore?
  @State private var savingTemplate = false
  @State private var selecting = false
  @State private var selectedProjects: Set<String> = []
  @State private var front = FrontProbe()
  @State private var confirmingBulkDeletePlan: BulkDeletePlan? = nil
  @State private var changeLogTarget: ProjectLibrary.Summary?
  @State private var dropTargetedFolders: Set<String> = []
  @State private var dropTargetedUnfiled = false

  enum Layout: String { case grid, list }
  enum Sort: String, CaseIterable, Identifiable {
    case recent, oldest, name
    var id: String { rawValue }
    var title: String { switch self { case .recent: "Recently changed"; case .oldest: "Oldest first"; case .name: "Name" } }
  }

  private var videos: [ProjectLibrary.Summary] {
    let all = library.summaries.filter(\.started).filter { item in
      let shownTitle = item.title == "Untitled video" ? "New video" : item.title
      return ExploreSearch.matches(query, [item.title, shownTitle])
    }
    switch sort {
    case .recent: return all.sorted { $0.updated > $1.updated }
    case .oldest: return all.sorted { $0.updated < $1.updated }
    case .name: return all.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
  }
  private var total: Int { library.summaries.filter(\.started).count }

  private var mainContent: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 8) {
        if showsTitle { Text("My projects").font(.title.bold()).foregroundStyle(VA.text) }
        else if selecting {
          Text(selectedProjects.isEmpty ? "Select projects" : "\(selectedProjects.count) selected")
            .font(.headline).foregroundStyle(VA.text)
        } else {
          Text("\(total) \(total == 1 ? "project" : "projects")").font(.headline).foregroundStyle(VA.text)
        }
        Spacer()
        if !picking && total > 0 {
          Button {
            withAnimation(.snappy) {
              selecting.toggle()
              if !selecting { selectedProjects.removeAll() }
            }
          } label: {
            Image(systemName: selecting ? "checkmark.circle.fill" : "checkmark.circle")
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(selecting ? MacTheme.accentForeground : VA.text)
              .frame(width: 36, height: 36)
              .background(selecting ? MacTheme.accent : MacTheme.panelBg, in: Circle())
          }
          .buttonStyle(.plain)
          .accessibilityLabel(selecting ? "Done selecting" : "Select projects")
          .accessibilityIdentifier("projects-select-toggle")
        }
        if projectFolders != nil && !picking && !selecting {
          Button { projectFolders?.beginCreate() } label: {
            Image(systemName: "folder.badge.plus").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
              .frame(width: 44, height: 44)
              .background(MacTheme.panelBg, in: Circle())
          }
          .buttonStyle(.plain)
          .accessibilityLabel("New folder")
        }
        if !selecting {
          Menu {
            Picker("Sort", selection: $sort) { ForEach(Sort.allCases) { Text($0.title).tag($0) } }
          } label: {
            Image(systemName: "arrow.up.arrow.down").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
              .frame(width: 44, height: 44)
              .background(MacTheme.panelBg, in: Circle())
          }
          .accessibilityLabel("Sort")
          layoutToggle
        }
      }
      .dynamicTypeSize(...DynamicTypeSize.xxxLarge)   // the count and its buttons stay on one row
      .dropDestination(for: String.self) { items, _ in
        guard !picking, let projectFolders, !projectFolders.folders.isEmpty else { return false }
        return projectFolders.handleDrop(items, to: nil)
      }
      if selecting {
        bulkSelectionBar
      }
      if total >= 2 { ExploreSearchField(text: $query, prompt: "Search \(total) projects") }

      if let projectFolders, !projectFolders.folders.isEmpty {
        if !query.isEmpty && videos.isEmpty { ExploreNoResults(what: "projects") }
        else { grouped(projectFolders) }
      } else if total == 0 {
        VStack(spacing: 10) {
          Image(systemName: "film.stack").font(.system(size: 34)).foregroundStyle(VA.dim)
          Text("Your projects show up here.").font(.subheadline).foregroundStyle(VA.dim)
        }
        .frame(maxWidth: .infinity).padding(.top, 60)
      } else if videos.isEmpty {
        ExploreNoResults(what: "projects")
      } else {
        videosBody(videos)
      }
    }
    .background { FrontProbeView(probe: front) }
  }

  var body: some View {
    mainContent
    .alert("Rename project", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
      TextField("Project name", text: $renameText)
      Button("Cancel", role: .cancel) { renaming = nil }
      Button("Save") {
        if let v = renaming {
          let store = v.name == library.current.name ? library.current : ProjectStore(name: v.name)
          if store.rename(renameText) { library.refresh() }
        }
        renaming = nil
      }
      .disabled(renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
    .confirmationDialog(
      confirmingBulkDeletePlan.map(bulkDeleteTitle(for:)) ?? "Remove selected videos?",
      isPresented: Binding(
        get: { confirmingBulkDeletePlan != nil },
        set: { if !$0 { confirmingBulkDeletePlan = nil } }
      ),
      titleVisibility: .visible
    ) {
      if let plan = confirmingBulkDeletePlan {
        if plan.permanentLocal.isEmpty && !plan.trashableLocal.isEmpty {
          Button("Move \(plan.trashableLocal.count) to Trash", role: .destructive) {
            performBulkDelete(localTrash: plan.trashableLocal, localPermanent: [], folderIdentities: plan.folderIdentities)
            confirmingBulkDeletePlan = nil
          }
        } else if plan.trashableLocal.isEmpty && !plan.permanentLocal.isEmpty {
          Button("Delete \(plan.permanentLocal.count) permanently", role: .destructive) {
            performBulkDelete(localTrash: [], localPermanent: plan.permanentLocal, folderIdentities: plan.folderIdentities)
            confirmingBulkDeletePlan = nil
          }
        } else {
          Button("Move \(plan.trashableLocal.count) to Trash") {
            performBulkDelete(localTrash: plan.trashableLocal, localPermanent: [], folderIdentities: plan.folderIdentities)
            confirmingBulkDeletePlan = nil
          }
          Button("Move \(plan.trashableLocal.count) to Trash & delete \(plan.permanentLocal.count) permanently", role: .destructive) {
            performBulkDelete(localTrash: plan.trashableLocal, localPermanent: plan.permanentLocal, folderIdentities: plan.folderIdentities)
            confirmingBulkDeletePlan = nil
          }
        }
        Button("Cancel", role: .cancel) { confirmingBulkDeletePlan = nil }
      }
    } message: {
      if let plan = confirmingBulkDeletePlan {
        Text(bulkDeleteMessage(for: plan))
      }
    }
    .templateSaveSheet($savingTemplate, store: templateTarget ?? library.current) { card in
      TemplateShelf.shared.requestShow(card.id, sceneID: front.sceneID)
    }
    .sheet(item: $changeLogTarget) { target in
      ProjectChangeLogSheet(projectName: target.name, projectTitle: target.title) {
        library.refresh()
      }
      .macSheet(big: true)
    }
  }

  private var bulkSelectionBar: some View {
    HStack(spacing: 10) {
      if let projectFolders, !projectFolders.folders.isEmpty {
        Menu {
          ForEach(projectFolders.ordered) { folder in
            Button(folder.name, systemImage: "folder") {
              for name in selectedProjects { projectFolders.move(name, to: folder.id) }
              selectedProjects.removeAll(); selecting = false
            }
          }
          Divider()
          Button("Remove from folder", systemImage: "folder.badge.minus") {
            for name in selectedProjects { projectFolders.move(name, to: nil) }
            selectedProjects.removeAll(); selecting = false
          }
        } label: {
          Label("Move", systemImage: "folder")
            .font(.footnote.weight(.semibold)).foregroundStyle(VA.text)
            .padding(.horizontal, 12).frame(height: 36)
            .background(VA.card, in: Capsule())
        }
        .disabled(selectedProjects.isEmpty)
      }
      Spacer()
      Button { confirmingBulkDeletePlan = bulkDeletePlan } label: {
        Label("Delete", systemImage: "trash")
          .font(.footnote.weight(.semibold)).foregroundStyle(.red)
          .padding(.horizontal, 12).frame(height: 36)
          .background(Color.red.opacity(0.14), in: Capsule())
      }
      .buttonStyle(.plain)
      .disabled(bulkDeletePlan.totalEligible == 0)
    }
  }

  private struct BulkDeletePlan {
    let trashableLocal: [String]
    let permanentLocal: [String]
    let folderIdentities: [String: String]
    let skippedCount: Int
    var totalEligible: Int { trashableLocal.count + permanentLocal.count }
  }

  private var bulkDeletePlan: BulkDeletePlan {
    let localNames = Set(library.summaries.map(\.name))
    var trashable: [String] = []
    var permanent: [String] = []
    var folderIDs: [String: String] = [:]
    var skipped = 0
    for name in selectedProjects where localNames.contains(name) {
      guard !library.isOpenInEditor(name),
            let dir = ProjectLibrary.immediateProjectDirectory(named: name),
            let fid = ProjectLibrary.folderIdentity(at: dir) else {
        skipped += 1
        continue
      }
      folderIDs[name] = fid
      if library.canMoveToTrash(name) { trashable.append(name) } else { permanent.append(name) }
    }
    return BulkDeletePlan(
      trashableLocal: trashable,
      permanentLocal: permanent,
      folderIdentities: folderIDs,
      skippedCount: skipped
    )
  }

  private func bulkDeleteTitle(for plan: BulkDeletePlan) -> String {
    if plan.permanentLocal.isEmpty {
      return "Move \(plan.trashableLocal.count) \(plan.trashableLocal.count == 1 ? "video" : "videos") to Trash?"
    }
    if plan.trashableLocal.isEmpty {
      return "Delete \(plan.permanentLocal.count) \(plan.permanentLocal.count == 1 ? "video" : "videos") permanently?"
    }
    return "Remove \(plan.totalEligible) selected videos?"
  }

  private func bulkDeleteMessage(for plan: BulkDeletePlan) -> String {
    var parts: [String] = []
    if !plan.trashableLocal.isEmpty {
      parts.append("\(plan.trashableLocal.count) \(plan.trashableLocal.count == 1 ? "video moves" : "videos move") to Trash for 30 days.")
    }
    if !plan.permanentLocal.isEmpty {
      parts.append("\(plan.permanentLocal.count) blank \(plan.permanentLocal.count == 1 ? "project is" : "projects are") deleted permanently.")
    }
    if plan.skippedCount > 0 {
      parts.append("\(plan.skippedCount) open \(plan.skippedCount == 1 ? "video was" : "videos were") skipped.")
    }
    parts.append("Your original files stay.")
    return parts.joined(separator: " ")
  }

  private func performBulkDelete(localTrash: [String], localPermanent: [String], folderIdentities: [String: String]) {
    let liveLocal = Set(library.summaries.map(\.name))
    for name in localTrash where liveLocal.contains(name) && library.canMoveToTrash(name) && !library.isOpenInEditor(name) {
      guard let fid = folderIdentities[name] else { continue }
      if library.trashProject(name, expectedFolderIdentity: fid) {
        selectedProjects.remove(name)
      }
    }
    for name in localPermanent where liveLocal.contains(name) && !library.canMoveToTrash(name) && !library.isOpenInEditor(name) {
      guard let fid = folderIdentities[name] else { continue }
      if library.delete(name, permanent: true, expectedFolderIdentity: fid) {
        selectedProjects.remove(name)
      }
    }
    projectFolders?.sync(existing: Set(ProjectLibrary.names()))
    if selectedProjects.isEmpty { selecting = false }
  }

  private func togglePicked(_ name: String) {
    if !selectedProjects.insert(name).inserted { selectedProjects.remove(name) }
  }

  /// Opens a video, straight into the timeline editor unless a video is being picked for something else.
  private func openLocal(_ v: ProjectLibrary.Summary, directToEditor: Bool = true) {
    let name = v.name
    if !picking, EditorResume.focusExistingWindow(forOpenProject: name, excludingSceneID: front.sceneID) {
      return
    }
    guard ProjectLibrary.names().contains(name) else { return }
    if directToEditor && !picking {
      FirstRun.openInEditor(name, sceneID: front.sceneID)
    }
    open(name)
  }

  /// Grid | List
  private var layoutToggle: some View {
    HStack(spacing: 0) {
      ForEach([(Layout.grid, "square.grid.2x2"), (Layout.list, "list.bullet")], id: \.0) { l, icon in
        Button { withAnimation(.snappy) { layout = l } } label: {
          Image(systemName: icon).font(.subheadline.weight(.semibold))
            .foregroundStyle(layout == l ? MacTheme.accentForeground : VA.text)
            .frame(width: 36, height: 32)
            .background(layout == l ? MacTheme.accent : .clear, in: Capsule())
            .frame(width: 44, height: 44).contentShape(Rectangle())   // the tap area Apple asks for, around the pill
        }
        .buttonStyle(.plain)
        .accessibilityLabel(l == .grid ? "Grid" : "List")
      }
    }
    .background(Capsule().fill(MacTheme.panelBg).padding(.vertical, 4))   // the pill stays its size; the taps around it count
  }

  private func deleteButton(_ v: ProjectLibrary.Summary) -> some View {
    let trashable = library.canMoveToTrash(v.name)
    let busy = library.isOpenInEditor(v.name)
    return Button(trashable ? "Move to Trash" : "Delete permanently", systemImage: "trash", role: .destructive) {
      let fid = ProjectLibrary.immediateProjectDirectory(named: v.name).flatMap { ProjectLibrary.folderIdentity(at: $0) }
      deleting = PendingLocalDelete(
        name: v.name,
        title: v.title,
        moveToTrash: library.canMoveToTrash(v.name),
        folderIdentity: fid
      )
    }
      .disabled(busy)
  }

  @ViewBuilder private func projectMenu(_ v: ProjectLibrary.Summary) -> some View {
    Button("Edit cover", systemImage: "photo.on.rectangle") {
      TimelineEditorHost.open(v.name, on: .cover)
      openLocal(v, directToEditor: true)
    }
    Button("Rename", systemImage: "pencil") {
      renameText = v.title == "Untitled video" ? "" : v.title
      renaming = v
    }
    Button("Plan & versions", systemImage: "sparkles.rectangle.stack") {
      openLocal(v, directToEditor: false)
    }
    Button("Share / Export", systemImage: "square.and.arrow.up") {
      TimelineEditorHost.open(v.name, on: .exportSettings)
      openLocal(v, directToEditor: true)
    }
    Divider()
    Button("Change log", systemImage: "clock.arrow.circlepath") {
      changeLogTarget = v
    }
    Button("Duplicate", systemImage: "plus.square.on.square") {
      _ = library.duplicate(v.name, folders: projectFolders ?? .shared)
      projectFolders?.sync(existing: Set(ProjectLibrary.names()))
    }
    if let projectFolders { projectMoveMenu(project: v.name, folders: projectFolders) }
    let candidate = v.name == library.current.name ? library.current : ProjectStore(name: v.name)
    if TemplateShelf.shared.canSave(candidate) {
      Button("Save as template", systemImage: "rectangle.stack.badge.plus") {
        templateTarget = candidate
        savingTemplate = true
      }
    }
    deleteButton(v)
  }

  /// Folders first, then any videos that aren't in one. An empty folder stays visible so it can be filled.
  @ViewBuilder private func grouped(_ folders: ProjectFolders) -> some View {
    let highlightColor = MacTheme.accentText
    VStack(alignment: .leading, spacing: 22) {
      ForEach(folders.ordered) { folder in
        let items = videos.filter { folders.folderID(containing: $0.name) == folder.id }
        let targeted = !picking && dropTargetedFolders.contains(folder.id)
        if query.isEmpty || !items.isEmpty {
          VStack(alignment: .leading, spacing: 12) {
            folderHeader(folder, folders: folders, count: items.count, targeted: targeted)
            if !folderCollapsed(folder.id) {
              if items.isEmpty {
                Text("No videos in this folder.").font(.subheadline)
                  .foregroundStyle(targeted ? highlightColor : VA.dim)
                  .frame(maxWidth: .infinity, alignment: .leading)
                  .padding(.horizontal, 12).padding(.vertical, 14)
                  .background(targeted ? highlightColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 10))
                  .overlay {
                    if targeted {
                      RoundedRectangle(cornerRadius: 10).strokeBorder(highlightColor, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    }
                  }
              } else {
                videosBody(items)
              }
            }
          }
          .padding(targeted ? 6 : 0)
          .background(targeted ? highlightColor.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 14))
          .overlay {
            if targeted {
              RoundedRectangle(cornerRadius: 14).strokeBorder(highlightColor, lineWidth: 2)
            }
          }
          .animation(.easeOut(duration: 0.12), value: targeted)
          .dropDestination(for: String.self) { dropped, _ in
            guard !picking else { return false }
            return folders.handleDrop(dropped, to: folder.id)
          } isTargeted: { isOver in
            guard !picking else { return }
            if isOver { dropTargetedFolders.insert(folder.id) } else { dropTargetedFolders.remove(folder.id) }
          }
        }
      }
      let loose = videos.filter { folders.folderID(containing: $0.name) == nil }
      if !loose.isEmpty {
        VStack(alignment: .leading, spacing: 12) {
          Text("NO FOLDER").font(.caption2.weight(.bold))
            .foregroundStyle(dropTargetedUnfiled ? highlightColor : VA.dim)
          videosBody(loose)
        }
        .padding(dropTargetedUnfiled ? 6 : 0)
        .background(dropTargetedUnfiled ? highlightColor.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 14))
        .overlay {
          if dropTargetedUnfiled {
            RoundedRectangle(cornerRadius: 14).strokeBorder(highlightColor, lineWidth: 2)
          }
        }
        .animation(.easeOut(duration: 0.12), value: dropTargetedUnfiled)
        .dropDestination(for: String.self) { dropped, _ in
          guard !picking else { return false }
          return folders.handleDrop(dropped, to: nil)
        } isTargeted: { isOver in
          guard !picking else { return }
          dropTargetedUnfiled = isOver
        }
      }
    }
  }

  private func folderCollapsed(_ id: String) -> Bool {
    query.isEmpty && collapsedFolders.split(separator: ",").contains { $0 == id }
  }

  private func toggleFolder(_ id: String) {
    var ids = Set(collapsedFolders.split(separator: ",").map(String.init))
    if !ids.insert(id).inserted { ids.remove(id) }
    withAnimation(.snappy) { collapsedFolders = ids.sorted().joined(separator: ",") }
  }

  private func folderHeader(_ folder: ProjectFolders.Folder, folders: ProjectFolders, count: Int, targeted: Bool = false) -> some View {
    HStack(spacing: 8) {
      if picking {
        folderDisclosure(folder, count: count, targeted: targeted)
      } else {
        folderDisclosure(folder, count: count, targeted: targeted).contextMenu { folderMenu(folder, folders: folders) }
      }
    }
    // Keep the disclosure and its menu as separate accessible actions.
    .accessibilityElement(children: .contain)
  }

  private func folderDisclosure(_ folder: ProjectFolders.Folder, count: Int, targeted: Bool = false) -> some View {
    Button { toggleFolder(folder.id) } label: {
      HStack(spacing: 8) {
        Image(systemName: folderCollapsed(folder.id) ? "chevron.right" : "chevron.down")
          .font(.caption.weight(.semibold)).foregroundStyle(VA.dim).frame(width: 12)
        folderTitle(folder, targeted: targeted)
        Text("\(count)").font(.caption).foregroundStyle(VA.dim)
        Spacer(minLength: 0)
      }.frame(minHeight: 44).contentShape(Rectangle())
    }
    .buttonStyle(.plain).disabled(!query.isEmpty)
    .accessibilityLabel("Folder \(folder.name)")
    .accessibilityValue(folderCollapsed(folder.id) ? "Collapsed" : "Expanded")
    .accessibilityIdentifier("page-folder-\(folder.name)")
  }

  private func folderTitle(_ folder: ProjectFolders.Folder, targeted: Bool = false) -> some View {
    Label(folder.name, systemImage: "folder.fill").font(.headline)
      .foregroundStyle(targeted ? MacTheme.accentText : VA.text)
      .lineLimit(1)
  }

  @ViewBuilder private func folderMenu(_ folder: ProjectFolders.Folder, folders: ProjectFolders) -> some View {
    Button("Rename", systemImage: "pencil") { folders.beginRename(folder.id) }
    Button("Delete folder", systemImage: "trash", role: .destructive) { folders.beginDelete(folder) }
  }

  private func options(_ video: ProjectLibrary.Summary) -> some View {
    Menu { projectMenu(video) } label: {
      Image(systemName: "ellipsis").font(.subheadline.weight(.bold)).foregroundStyle(VA.text)
        .frame(width: 36, height: 36).background(VA.card.opacity(0.95), in: Circle())
        .frame(width: 44, height: 44)
    }
    .accessibilityLabel("Options for \(video.title)")
  }

  @ViewBuilder private func videosBody(_ items: [ProjectLibrary.Summary]) -> some View {
    if layout == .grid {
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 18) {   // as many across as fit
        ForEach(items) { v in
          if picking {
            projectCard(v)
          } else {
            confirmDeletion(of: v) {
              ZStack(alignment: .topTrailing) {
                projectCard(v).contextMenu { if !selecting { projectMenu(v) } }
                if selecting {
                  selectionBadge(selectedProjects.contains(v.name)).padding(10)
                } else {
                  options(v).padding(4)
                }
              }
            }
            .accessibilityElement(children: .contain)
          }
        }
      }
    } else {
      LazyVStack(spacing: 0) {
        ForEach(items) { v in
          if !picking {
            confirmDeletion(of: v) { projectRow(v) }
          } else {
            projectRow(v)
          }
          if v.id != items.last?.id { Rectangle().fill(MacTheme.subtleLine).frame(height: 1).padding(.leading, 76) }
        }
      }
      .padding(.vertical, 4)
      .background(MacTheme.panelBg, in: RoundedRectangle(cornerRadius: 12))
    }
  }

  private var canDragProjects: Bool { projectFolders != nil && !picking }

  private func selectionBadge(_ on: Bool) -> some View {
    Image(systemName: on ? "checkmark.circle.fill" : "circle")
      .font(.system(size: 22, weight: .semibold))
      .foregroundStyle(on ? VA.gold : .white)
      .background(Circle().fill(Color.black.opacity(0.45)))
      .allowsHitTesting(false)
  }

  private func projectRow(_ video: ProjectLibrary.Summary) -> some View {
    HStack(spacing: 0) {
      Button { if selecting { togglePicked(video.name) } else { openLocal(video) } } label: {
        VideoRow(video: video)
      }
        .buttonStyle(.plain)
        .accessibilityIdentifier("project-card-\(video.title)")
        .contextMenu { if !picking && !selecting { projectMenu(video) } }
      if selecting {
        selectionBadge(selectedProjects.contains(video.name)).padding(.trailing, 12)
      }
    }
    .projectDraggable(video.name, enabled: canDragProjects && !selecting)
  }

  private func confirmDeletion<Content: View>(of video: ProjectLibrary.Summary, @ViewBuilder content: () -> Content) -> some View {
    let pending = deleting?.name == video.name ? deleting : nil
    let moveToTrash = pending?.moveToTrash ?? library.canMoveToTrash(video.name)
    return content().confirmationDialog(
      moveToTrash ? "Move \(video.title) to Trash?" : "Delete \(video.title) permanently?",
      isPresented: Binding(
        get: { deleting?.name == video.name },
        set: { if !$0 && deleting?.name == video.name { deleting = nil } }
      ),
      titleVisibility: .visible
    ) {
      Button(moveToTrash ? "Move to Trash" : "Delete permanently", role: .destructive) {
        let confirmed = deleting
        deleting = nil
        guard let confirmed,
              confirmed.name == video.name,
              let fid = confirmed.folderIdentity,
              !library.isOpenInEditor(video.name) else { return }
        if confirmed.moveToTrash {
          guard library.canMoveToTrash(video.name) else { return }
          _ = library.trashProject(video.name, expectedFolderIdentity: fid)
        } else {
          guard !library.canMoveToTrash(video.name) else { return }
          library.delete(video.name, permanent: true, expectedFolderIdentity: fid)
        }
        projectFolders?.sync(existing: Set(ProjectLibrary.names()))
      }
      Button("Cancel", role: .cancel) { deleting = nil }
    } message: {
      if moveToTrash {
        Text("Moves to Trash for 30 days. You can restore it anytime from Storage & Trash. Your original files stay.")
      } else {
        Text("Deletes this video permanently. Your original files stay.")
      }
    }
  }

  private func projectCard(_ video: ProjectLibrary.Summary) -> some View {
    Button { if selecting { togglePicked(video.name) } else { openLocal(video) } } label: {
      VideoCard(video: video)
      .overlay(alignment: .topLeading) {
        if let accessory = EditorHostRuntime.shared.projectsRowAccessory(projectName: video.name) {
          accessory
            .padding(8)
        }
      }
      .overlay(alignment: .topTrailing) {
        if selecting && selectedProjects.contains(video.name) {
          ZStack {
            RoundedRectangle(cornerRadius: 14).strokeBorder(VA.accent, lineWidth: 2.5)
            Image(systemName: "checkmark.circle.fill")
              .font(.system(size: 20, weight: .semibold))
              .foregroundStyle(Color(UIColor { $0.userInterfaceStyle == .dark ? .black : .white }), VA.accent)
              .shadow(color: .black.opacity(0.28), radius: 2, y: 1)
              .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
              .padding(8)
          }
          .allowsHitTesting(false)
        }
      }
    }
      .buttonStyle(.plain)
      .projectDraggable(video.name, enabled: canDragProjects && !selecting)
      .accessibilityIdentifier("project-card-\(video.title)")
  }
}

private extension View {
  @ViewBuilder func projectDraggable(_ name: String, enabled: Bool) -> some View {
    if enabled {
      self.draggable(ProjectFolders.dragPayload(for: name))
    } else {
      self
    }
  }
}

/// A video as a list row: its picture, title, what's in it and when it changed.
struct VideoRow: View {
  let video: ProjectLibrary.Summary
  var body: some View {
    HStack(spacing: 12) {
      Group {
        if let c = video.cover { CoverPicture(url: c) }
        else if let r = video.latestRender { VideoThumb(url: r, at: 1.0) }
        else if let t = video.thumb { Thumb(url: t) }
        else { ZStack { VA.ink.opacity(0.06); Image(systemName: "film").foregroundStyle(VA.dim) } }
      }
      .frame(width: 48, height: 64).clipShape(RoundedRectangle(cornerRadius: 8))
      VStack(alignment: .leading, spacing: 3) {
        Text(video.title == "Untitled video" ? "New video" : video.title).font(.subheadline.weight(.semibold)).foregroundStyle(VA.text).lineLimit(1)
        Text(detail).font(.caption).foregroundStyle(VA.dim).lineLimit(1)
      }
      Spacer(minLength: 8)
      Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(VA.dim)
    }
    .padding(.horizontal, 12).padding(.vertical, 8)
    .contentShape(Rectangle())
  }
  private var detail: String {
    let what = video.versions > 0 ? "\(video.versions) \(video.versions == 1 ? "version" : "versions")" : video.clips == 0 ? "No media" : "\(video.clips) \(video.clips == 1 ? "clip" : "clips")"
    return "\(what) · \(video.updated.formatted(.relative(presentation: .named)))"
  }
}
