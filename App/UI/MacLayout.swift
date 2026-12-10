// The Mac's window, laid out like a Mac app: every project in a sidebar on the left (New project, My projects,
// Templates, Explore, then the videos, in folders when you've made any) and the open video, or one of those pages,
// beside it.
// Footage dragged in from Finder or Photos lands where it's dropped: on the open video, on a video in the sidebar, or
// anywhere else in the sidebar to start a new one. The menu bar has New Video, Add Media…, Quick Finder and the Timeline
// menu.
import SwiftUI
import UniformTypeIdentifiers

/// The window's sizes: the sidebar beside the video, and the smallest the window goes.
enum MacLayout {
  /// The narrowest window that gets the sidebar beside the video: the sidebar (270) and its hairline leave the video's
  /// page 549 points. The window never goes below it (`minimumWindow(screenHeight:screenWidth:)`).
  static let splitWidth: CGFloat = 820
  /// The sidebar layout for a window `width` points wide, unless the layout is being held while the editor or
  /// another cover is over the video's page (`held`: the layout it had as the cover came up).
  static func split(width: CGFloat, held: Bool? = nil, room: Bool = true) -> Bool {
    guard room else { return false }
    return held ?? (width >= splitWidth)
  }
  static let sidebarWidth: CGFloat = 228
  /// The smallest the Mac's window goes: wide enough for the desktop editor (Browser, Player, Inspector and the
  /// timeline), as a desktop editor's window stops at a usable size; 680 high leaves the timeline editor 647 points
  /// under the title bar's 32. It still fits a 1280 × 800 screen with the Dock showing.
  static let minimumWindow = CGSize(width: 960, height: 680)
  /// On a screen too short for that (under about 780 points, a Mac set to its largest text), as tall as leaves 100 points
  /// for the menu bar and the Dock, and never less than the 640 it was: a window taller than its screen can't be resized.
  /// On a screen too narrow for 960, 40 points less than the screen, and never narrower than the sidebar beside the
  /// video needs (`splitWidth`).
  static func minimumWindow(screenHeight: CGFloat, screenWidth: CGFloat = .infinity) -> CGSize {
    CGSize(width: max(splitWidth, min(minimumWindow.width, screenWidth - 40)),
           height: min(minimumWindow.height, max(640, screenHeight - 100)))
  }
}

/// Scene-local navigation state that `RootView` keeps for its window's `MacSplit`, so a window never jumps to another
/// window's state.
enum SceneLocalOverride: Equatable { case home, explore, project }

struct MacSplit: View {
  @Bindable var library: ProjectLibrary
  let newVideo: () -> String?
  let applyCaptions: (CaptionStyle, String?) -> String?
  @Binding var localOverride: SceneLocalOverride?
  @Binding var localProjectName: String?
  @Binding var page: MacHome                              // kept by RootView for this window
  @State private var folders = ProjectFolders.shared
  /// Use template on the Templates page: the media picker with its slots comes up (TemplateUse).
  @State private var usingTemplate: TemplateCard?
  @State private var front = FrontProbe()
  @State private var sidebarCollapsed = UserDefaults.standard.bool(forKey: "mac.sidebarCollapsed")

  private var isCollapsed: Bool { sidebarCollapsed }
  private var sidebarW: CGFloat { isCollapsed ? 68 : 228 }
  private var showingHome: Bool {
    switch localOverride {
    case .home, .explore: true
    case .project: false
    case nil: library.atHome
    }
  }
  private var activeHomePage: MacHome { localOverride == .explore ? .explore : page }
  private var activeProjectName: String {
    if let local = localProjectName, ProjectLibrary.names().contains(local) { return local }
    return library.current.name
  }
  private var activeStore: ProjectStore { library.store(activeProjectName) }

  private func openInThisWindow(_ name: String) {
    if EditorResume.focusExistingWindow(forOpenProject: name, excludingSceneID: front.sceneID) {
      return
    }
    guard library.prepareProjectForOpen(name) else { return }
    localProjectName = name
    localOverride = .project
    if FrontProbe.userSceneIDs().count <= 1 {
      library.open(name)
      library.atHome = false
    }
  }

  @discardableResult
  private func createNewInThisWindow() -> String? {
    guard let created = newVideo() else { return nil }
    localProjectName = created
    localOverride = .project
    return created
  }

  private func showHomeInThisWindow(_ homePage: MacHome) {
    library.refresh()
    page = homePage
    localOverride = homePage == .explore ? .explore : .home
    if FrontProbe.userSceneIDs().count <= 1 { library.atHome = true }
  }

  @ViewBuilder
  private var projectsHomePage: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        MacProjectsHeroBanner(
          onCreateEditor: {
            if let created = createNewInThisWindow() {
              FirstRun.openInEditor(created, sceneID: front.sceneID)
            }
          },
          onExplore: { showHomeInThisWindow(.explore) }
        )
        if let extraHero = EditorHostRuntime.shared.extraProjectsHeroSection(library: library, openProject: openInThisWindow) {
          extraHero
        }
        ProjectsBrowser(library: library, open: openInThisWindow, showsTitle: true, projectFolders: folders)
      }
      .padding(24)
    }
    .background(MacTheme.windowBg.ignoresSafeArea())
  }

  @ViewBuilder
  private func detailContent(store: ProjectStore) -> some View {
    if showingHome {
      if activeHomePage == .projects {
        projectsHomePage
      } else if activeHomePage == .templates {
        ScrollView {
          TemplatesPage(use: { usingTemplate = $0 }, showsTitle: true).padding(24)
        }
        .background(MacTheme.windowBg.ignoresSafeArea())
      } else {
        ExplorePage(
          library: library,
          apply: { style, name in if let dest = applyCaptions(style, name) { openInThisWindow(dest) } }
        )
      }
    } else if let customView = EditorHostRuntime.shared.customProjectView(store: library.hold(activeStore), openProject: openInThisWindow) {
      customView
        .environment(store)
        .id("\(store.name)#\(library.opened)")
    } else {
      SimpleDesign(store: library.hold(activeStore), goHome: nil, openProject: openInThisWindow)
        .environment(store)
        .id("\(store.name)#\(library.opened)")
    }
  }

  var body: some View {
    let store = activeStore
    HStack(spacing: 0) {
      MacSidebar(library: library, folders: folders, activeProjectName: store.name,
                 openProject: openInThisWindow,
                 newVideo: createNewInThisWindow,
                 showHome: showHomeInThisWindow,
                 page: $page, localOverride: $localOverride,
                 collapsed: isCollapsed,
                 toggleCollapse: {
                   withAnimation(.snappy(duration: 0.2)) { sidebarCollapsed.toggle() }
                   UserDefaults.standard.set(sidebarCollapsed, forKey: "mac.sidebarCollapsed")
                 },
                 canTriggerShortcut: { front.key && front.front })
        .frame(width: sidebarW)
      Rectangle().fill(MacTheme.hairline).frame(width: 1).ignoresSafeArea()
      detailContent(store: store)
        .frame(maxWidth: .infinity)
    }
    .folderPrompts(folders)
    .onAppear {
      if !library.atHome && localOverride == nil {
        localProjectName = library.current.name
        localOverride = .project
      }
    }
    .onChange(of: library.opened) { _, _ in
      localProjectName = nil
      localOverride = nil
    }
    // If this window's pinned project is deleted/trashed, return cleanly to Home or the active project.
    .onChange(of: library.summaries.map(\.name)) { _, _ in
      if let local = localProjectName, !ProjectLibrary.names().contains(local) {
        localProjectName = nil
        if localOverride == .project { localOverride = .home }
      }
    }
    // a template's page asked for from a video (Save as template's Open template): only the originating window switches to Templates
    .onChange(of: TemplateShelf.shared.show, initial: true) { _, id in
      guard id != nil else { return }
      let targetScene = TemplateShelf.shared.showSceneID
      guard front.matchesTargetScene(targetScene) else { return }
      showHomeInThisWindow(.templates)
    }
    .background { FrontProbeView(probe: front) }
    .task(id: library.pendingExplore) { await consumeExploreRequest() }
    .task(id: library.windowRequest) { await consumeWindowRequest() }
    .task(id: library.pendingOpenProject) { await consumeOpenProjectRequest() }
    .templateUse($usingTemplate, library: library, sceneID: front.sceneID, onOpenProject: openInThisWindow)
  }

  private func consumeExploreRequest() async {
    guard let req = library.pendingExplore else { return }
    await Task.yield()
    guard library.pendingExplore == req, front.matchesTargetScene(req.sceneID) else { return }
    library.pendingExplore = nil
    guard front.front else { return }
    showHomeInThisWindow(.explore)
  }

  private func consumeWindowRequest() async {
    guard let req = library.windowRequest else { return }
    await Task.yield()
    guard library.windowRequest == req, front.matchesTargetScene(req.sceneID) else { return }
    guard req.fromSheet || front.front else {
      library.windowRequest = nil
      return
    }
    if let explicit = req.project {
      guard library.prepareProjectForOpen(explicit) else {
        library.windowRequest = nil
        return
      }
      if showingHome || activeProjectName != explicit {
        openInThisWindow(explicit)
      }
    } else if showingHome {
      localProjectName = activeProjectName
      localOverride = .project
    }
  }

  private func consumeOpenProjectRequest() async {
    guard let req = library.pendingOpenProject else { return }
    await Task.yield()
    guard library.pendingOpenProject == req, front.matchesTargetScene(req.sceneID) else { return }
    library.pendingOpenProject = nil
    guard (req.fromSheet || front.front), ProjectLibrary.names().contains(req.project) else { return }
    openInThisWindow(req.project)
  }
}

enum MacHome { case projects, templates, explore }

/// The video's page has the editor, the share page or a player over it (SimpleDesign): Root holds a refresh of the
/// list until they've gone.
struct PageCovered: PreferenceKey {
  static let defaultValue = false
  static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

private extension Image {
  /// A sidebar row's symbol: a narrow column at the row's leading edge, so every label starts right beside its icon
  /// and lines up with the ones above and below it (like Finder's sidebar).
  func sidebarIcon() -> some View {
    font(.system(size: 15, weight: .medium)).frame(width: 22, alignment: .center)
  }
}

/// The sidebar: the app's name up top, New project, My projects, Templates, Explore and Trash, then every project, and
/// Settings at its foot.
private struct MacSidebar: View {
  @Bindable var library: ProjectLibrary
  var folders: ProjectFolders
  var activeProjectName: String
  let openProject: (String) -> Void
  let newVideo: () -> String?
  let showHome: (MacHome) -> Void
  @Binding var page: MacHome
  @Binding var localOverride: SceneLocalOverride?
  var collapsed: Bool = false
  var toggleCollapse: (() -> Void)? = nil
  var canTriggerShortcut: () -> Bool = { true }
  @Environment(\.openWindow) private var openWindow
  @State private var showSettings = false
  @State private var showTrash = false
  @State private var trashCount = 0
  @State private var importingArchive = false
  @State private var busySidebarAction = false
  @State private var sidebarActionError: String?
  private struct PendingSidebarDelete: Equatable {
    let name: String
    let title: String
    let moveToTrash: Bool
    let folderIdentity: String?
  }
  @State private var deleting: PendingSidebarDelete?
  @State private var dropOnSidebar = false
  @State private var dropOn: String?
  @State private var dropTargetedFolders: Set<String> = []
  @State private var dropTargetedUnfiled = false
  @AppStorage("sidebarVideosOpen") private var videosOpen = true
  @AppStorage("sidebarCollapsedFolders") private var collapsedFolders = ""

  private var videos: [ProjectLibrary.Summary] { library.summaries.filter(\.started) }
  private var showingHome: Bool {
    switch localOverride {
    case .home, .explore: true
    case .project: false
    case nil: library.atHome
    }
  }
  private var activeHomePage: MacHome { localOverride == .explore ? .explore : page }

  private func folderCollapsed(_ id: String) -> Bool { collapsedFolders.split(separator: ",").contains { $0 == id } }

  private func toggleFolder(_ id: String) {
    var ids = Set(collapsedFolders.split(separator: ",").map(String.init))
    if ids.contains(id) { ids.remove(id) } else { ids.insert(id) }
    withAnimation(.snappy) { collapsedFolders = ids.sorted().joined(separator: ",") }
  }

  var body: some View {
    VStack(alignment: collapsed ? .center : .leading, spacing: 0) {
      // (the Mac's text sizes stay fixed)
      HStack(spacing: 6) {
        if !collapsed {
          Text("VidAgent").font(.system(size: 20, weight: .bold)).foregroundStyle(VA.text)
            .lineLimit(1)
          Spacer(minLength: 0)
        }
        if let toggleCollapse {
          Button {
            guard canTriggerShortcut() else { return }
            toggleCollapse()
          } label: {
            Image(systemName: "sidebar.left")
              .font(.system(size: 16, weight: .semibold))
              .foregroundStyle(collapsed ? MacTheme.accentText : VA.dim)
              .frame(width: 32, height: 32)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityLabel(collapsed ? "Expand sidebar" : "Collapse sidebar")
          .accessibilityIdentifier("sidebar.collapse")
          .keyboardShortcut("s", modifiers: [.command, .option])
          .help(collapsed ? "Expand Sidebar (⌥⌘S)" : "Collapse Sidebar (⌥⌘S)")
        }
      }
      .padding(.horizontal, collapsed ? 8 : 14).padding(.top, 4).padding(.bottom, collapsed ? 10 : 12)

      // + New project: a new video in the timeline editor, a video from one of your templates, the example project or an
      // archive
      Menu {
        Button {
          if let created = newVideo() { FirstRun.openInEditor(created) }
        } label: { Label("New video", systemImage: "timeline.selection") }
        // a new video from one of your templates: its page, to pick one
        Button { showHome(.templates) } label: { Label("Use a template", systemImage: "rectangle.stack") }
        Divider()
        Button { createExampleProject() } label: {
          Label("Try example project", systemImage: "sparkles.tv")
        }
        .disabled(busySidebarAction)
        Button {
          importingArchive = true
        } label: {
          Label("Import archive (.vaproj)…", systemImage: "archivebox")
        }
        .disabled(busySidebarAction)
      } label: {
        Group {
          if collapsed {
            Image(systemName: "plus").font(.system(size: 18, weight: .bold))
              .frame(width: 38, height: 38)
          } else {
            Label("New project", systemImage: "plus").font(.body.weight(.semibold))
              .frame(maxWidth: .infinity).padding(.vertical, 10)
          }
        }
        .foregroundStyle(MacTheme.accentForeground)
        .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 10))
      }
      .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).padding(.horizontal, collapsed ? 10 : 14)
      .accessibilityIdentifier("create-new")

      row(selected: showingHome && activeHomePage == .projects, action: { showHome(.projects) }) {
        Image(systemName: "square.grid.2x2").sidebarIcon()
        if !collapsed { Text("My projects").font(.body.weight(.semibold)) }
      }
      .padding(.horizontal, 8).padding(.top, 12)
      .accessibilityLabel("My projects")
      // (a template's video opens in the editor: there with it)
      row(selected: showingHome && activeHomePage == .templates, action: { showHome(.templates) }) {
        Image(systemName: "rectangle.stack").sidebarIcon()
        if !collapsed { Text("Templates").font(.body.weight(.semibold)) }
      }
      .padding(.horizontal, 8)
      .accessibilityLabel("Templates")
      .accessibilityIdentifier("sidebar-templates")
      row(selected: showingHome && activeHomePage == .explore, action: { showHome(.explore) }) {
        Image(systemName: "sparkles.rectangle.stack").sidebarIcon()
        if !collapsed { Text("Explore").font(.body.weight(.semibold)) }
      }
      .padding(.horizontal, 8)
      .accessibilityLabel("Explore")

      row(selected: false, action: { trashCount = ProjectLibrary.trashedProjects().count; showTrash = true }) {
        Image(systemName: "trash").sidebarIcon()
        if !collapsed {
          Text("Trash").font(.body.weight(.semibold))
          Spacer(minLength: 0)
          if trashCount > 0 {
            Text("\(trashCount)")
              .font(.caption.weight(.bold)).monospacedDigit()
              .foregroundStyle(.red)
              .padding(.horizontal, 7).padding(.vertical, 2)
              .background(Color.red.opacity(0.14), in: Capsule())
          }
        }
      }
      .padding(.horizontal, 8)
      .accessibilityLabel(trashCount > 0 ? "Trash, \(trashCount) items" : "Trash")
      .accessibilityIdentifier("sidebar-trash")

      if collapsed {
        Spacer(minLength: 0)
      } else {
      // VIDEOS: click to fold the list away (remembered). New folder sits on the same row.
      HStack(spacing: 2) {
        Button { withAnimation(.snappy) { videosOpen.toggle() } } label: {
          HStack(spacing: 6) {
            Text("VIDEOS").font(.subheadline.weight(.bold))
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(videosOpen ? 0 : -90))
            Spacer()
            if !videosOpen && !videos.isEmpty { Text("\(videos.count)").font(.subheadline.weight(.semibold)) }
          }
          .foregroundStyle(VA.dim).frame(minHeight: nil).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(videosOpen ? "Hide videos" : "Show videos")
        Button { videosOpen = true; folders.beginCreate() } label: {
          Image(systemName: "folder.badge.plus").font(.system(size: 12, weight: .bold)).foregroundStyle(VA.dim)
            .frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("New folder")
        .accessibilityIdentifier("new-folder")
      }
      .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 6)
      .dropDestination(for: String.self) { items, _ in
        guard !folders.ordered.isEmpty else { return false }
        return folders.handleDrop(items, to: nil)
      }
      ScrollView {
        LazyVStack(spacing: 2) {
          if videosOpen && folders.ordered.isEmpty {
            ForEach(videos) { v in videoRow(v, indented: false) }
            if videos.isEmpty { emptyVideos }
          } else if videosOpen {
            ForEach(folders.ordered) { folder in
              folderRow(folder)
              if !folderCollapsed(folder.id) {
                let inside = folders.videos(videos, in: folder.id)
                if inside.isEmpty { emptyFolder(folder) } else { ForEach(inside) { v in videoRow(v, indented: true) } }
              }
            }
            let loose = folders.unfiled(videos)
            if !loose.isEmpty {
              Text("NO FOLDER").font(.subheadline.weight(.bold))
                .foregroundStyle(dropTargetedUnfiled ? MacTheme.accentText : VA.dim)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 4)
                .background(dropTargetedUnfiled ? MacTheme.accent.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 8))
                .overlay {
                  if dropTargetedUnfiled {
                    RoundedRectangle(cornerRadius: 8).strokeBorder(MacTheme.accent, lineWidth: 1.5)
                  }
                }
                .contentShape(Rectangle())
                .dropDestination(for: String.self) { items, _ in
                  folders.handleDrop(items, to: nil)
                } isTargeted: { targeted in
                  dropTargetedUnfiled = targeted
                }
              ForEach(loose) { v in videoRow(v, indented: false) }
            }
          }
        }
        .padding(.horizontal, 8).padding(.bottom, 20)
      }
      }
      // Settings, at the foot of the sidebar
      VStack(spacing: 8) {
        if !collapsed, let extraFooter = EditorHostRuntime.shared.extraSidebarFooter(library: library) {
          extraFooter
        }
        HStack(spacing: 8) {
          Button(action: openSettings) {
            Image(systemName: "gearshape").font(.system(size: 17, weight: .semibold)).foregroundStyle(VA.text)
              .frame(width: 38, height: 38)
              .background(MacTheme.controlBg, in: Circle())
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Settings")
          .accessibilityIdentifier("sidebar-settings")
          if !collapsed { Spacer() }
        }
      }
      .padding(collapsed ? 8 : 12)
      .overlay(alignment: .top) { Rectangle().fill(MacTheme.hairline).frame(height: 1) }
    }
    .frame(maxHeight: .infinity, alignment: .top)
    .background(MacTheme.panelBg.ignoresSafeArea())
    // footage dropped anywhere else in the sidebar starts a new video
    .mediaDrop(isTargeted: $dropOnSidebar) { urls in
      guard let created = newVideo() else { return }
      let target = library.store(created)
      for u in urls { _ = target.importFile(u) }
    }
    .overlay { if dropOnSidebar && dropOn == nil { DropHighlight(text: "Drop to start a new video") } }
    .onAppear {
      library.refresh()
      folders.sync(existing: Set(ProjectLibrary.names()))
      trashCount = ProjectLibrary.trashedProjects().count
    }
    .onChange(of: library.summaries.map(\.name)) { _, _ in
      trashCount = ProjectLibrary.trashedProjects().count
    }
    .onChange(of: folders.naming) { _, naming in if naming == .create { videosOpen = true } }
    .sheet(isPresented: $showSettings) { SettingsSheet().environment(library).macSheet(big: true) }   // its rows read the library
    .sheet(isPresented: $showTrash, onDismiss: {
      library.refresh()
      folders.sync(existing: Set(ProjectLibrary.names()))
      trashCount = ProjectLibrary.trashedProjects().count
    }) {
      NavigationStack {
        ScrollView { MacTrashList().padding(20) }
          .background(MacTheme.windowBg)
          .navigationTitle("Trash")
          .navigationBarTitleDisplayMode(.inline)
          .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showTrash = false }.fontWeight(.semibold) } }
      }
      .environment(library)
      .macSheet(big: true)
    }
    .fileImporter(
      isPresented: $importingArchive,
      allowedContentTypes: [.zip, .archive, .item],
      allowsMultipleSelection: false
    ) { result in
      guard case .success(let urls) = result, let url = urls.first else { return }
      importProjectArchive(from: url)
    }
    .alert("Project Import", isPresented: Binding(
      get: { sidebarActionError != nil },
      set: { if !$0 { sidebarActionError = nil } }
    )) {
      Button("OK", role: .cancel) { sidebarActionError = nil }
    } message: {
      Text(sidebarActionError ?? "")
    }
    .confirmationDialog(
      deleting.map { $0.moveToTrash ? "Move \($0.title) to Trash?" : "Delete \($0.title) permanently?" } ?? "Delete this video?",
      isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
      titleVisibility: .visible
    ) {
      if let d = deleting {
        Button(d.moveToTrash ? "Move to Trash" : "Delete permanently", role: .destructive) {
          defer { deleting = nil }
          guard let fid = d.folderIdentity, !library.isOpenInEditor(d.name) else { return }
          if d.moveToTrash {
            // only the recoverable Trash the dialog offered, never a permanent delete
            guard library.canMoveToTrash(d.name) else { return }
            _ = library.trashProject(d.name, expectedFolderIdentity: fid)
          } else {
            guard !library.canMoveToTrash(d.name) else { return }
            library.delete(d.name, permanent: true, expectedFolderIdentity: fid)
          }
          folders.sync(existing: Set(ProjectLibrary.names()))
          trashCount = ProjectLibrary.trashedProjects().count
        }
        Button("Cancel", role: .cancel) { deleting = nil }
      }
    } message: {
      if let d = deleting {
        if d.moveToTrash {
          Text("Moves to Trash for 30 days. You can restore it anytime from Trash in the sidebar. Your original files stay.")
        } else {
          Text("Deletes this video permanently. Your original files stay.")
        }
      }
    }
  }

  private func row<Content: View>(selected: Bool, highlighted: Bool = false, action: @escaping () -> Void, @ViewBuilder _ content: () -> Content) -> some View {
    let activeTint = MacTheme.accentText
    return Button(action: action) {
      HStack(spacing: 8) { content() }
        .foregroundStyle(selected ? activeTint : VA.text)
        .padding(.horizontal, collapsed ? 0 : 8).padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: nil, alignment: collapsed ? .center : .leading)
        .background(selected ? MacTheme.accent.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 9))
        .overlay { if highlighted { RoundedRectangle(cornerRadius: 9).strokeBorder(MacTheme.accent, lineWidth: 2) } }
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  private var emptyVideos: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("Your videos show up here. Drop footage here to start one.")
        .font(.subheadline)
        .foregroundStyle(VA.dim)
      Button { createExampleProject() } label: {
        HStack(spacing: 6) {
          if busySidebarAction {
            ProgressView().controlSize(.mini)
          } else {
            Image(systemName: "sparkles.tv").font(.system(size: 11.5, weight: .semibold))
          }
          Text(busySidebarAction ? "Creating example…" : "Try example project")
            .font(.system(size: 12, weight: .semibold))
        }
        .foregroundStyle(MacTheme.accentText)
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(MacTheme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(MacTheme.accent.opacity(0.35), lineWidth: 1))
      }
      .buttonStyle(.plain)
      .disabled(busySidebarAction)
      .accessibilityIdentifier("sidebar.exampleProject")
    }
    .padding(16)
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  /// The Mac's Settings window, brought to the front if it's open.
  private func openSettings() {
    if !MacSettingsWindow.focusExistingIfOpen() { openWindow(id: MacSettingsWindow.id) }
  }

  private func createExampleProject() {
    guard !busySidebarAction else { return }
    busySidebarAction = true
    Task {
      defer { busySidebarAction = false }
      do {
        let name = try await MacExampleProjectMaker.create(in: library)
        FirstRun.openInEditor(name)
        openProject(name)
      } catch {
        sidebarActionError = error.localizedDescription
      }
    }
  }

  private func importProjectArchive(from url: URL) {
    guard !busySidebarAction else { return }
    busySidebarAction = true
    Task {
      defer { busySidebarAction = false }
      do {
        let name = try await MacProjectArchive.importArchive(from: url, into: library)
        FirstRun.openInEditor(name)
        openProject(name)
      } catch {
        sidebarActionError = error.localizedDescription
      }
    }
  }

  private func emptyFolder(_ folder: ProjectFolders.Folder) -> some View {
    let targeted = dropTargetedFolders.contains(folder.id)
    return Text("No videos in this folder.").font(.subheadline)
      .foregroundStyle(targeted ? MacTheme.accentText : VA.dim)
      .padding(.leading, 38).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
      .background(targeted ? MacTheme.accent.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 8))
      .contentShape(Rectangle())
      .dropDestination(for: String.self) { items, _ in
        folders.handleDrop(items, to: folder.id)
      } isTargeted: { isOver in
        if isOver { dropTargetedFolders.insert(folder.id) } else { dropTargetedFolders.remove(folder.id) }
      }
      .accessibilityIdentifier("folder-empty-\(folder.name)")
  }

  private func folderRow(_ folder: ProjectFolders.Folder) -> some View {
    let open = !folderCollapsed(folder.id)
    let count = folders.videos(videos, in: folder.id).count
    let targeted = dropTargetedFolders.contains(folder.id)
    return row(selected: false, highlighted: targeted, action: { toggleFolder(folder.id) }) {
      Image(systemName: open ? "folder.fill" : "folder").sidebarIcon()
      Text(folder.name).font(.body.weight(.semibold)).lineLimit(1)
      Spacer(minLength: 0)
      if count > 0 { Text("\(count)").font(.subheadline.weight(.semibold)).foregroundStyle(VA.dim) }
      Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(VA.dim)
        .rotationEffect(.degrees(open ? 0 : -90))
    }
    .background(targeted ? MacTheme.accent.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 9))
    .dropDestination(for: String.self) { items, _ in
      folders.handleDrop(items, to: folder.id)
    } isTargeted: { isOver in
      if isOver { dropTargetedFolders.insert(folder.id) } else { dropTargetedFolders.remove(folder.id) }
    }
    .contextMenu {
      Button("Rename", systemImage: "pencil") { folders.beginRename(folder.id) }
      Button("Delete folder", systemImage: "trash", role: .destructive) { folders.beginDelete(folder) }
    }
    .accessibilityLabel("Folder \(folder.name)")
    .accessibilityIdentifier("folder-\(folder.name)")
  }

  /// One video. Indented when it sits inside a folder. Footage dropped on it still goes into that video.
  @ViewBuilder private func videoRow(_ v: ProjectLibrary.Summary, indented: Bool) -> some View {
    row(selected: !showingHome && activeProjectName == v.name, highlighted: dropOn == v.name,
        action: { openProject(v.name) }) {
      thumb(v).frame(width: 44, height: 58).clipShape(RoundedRectangle(cornerRadius: 6))
      VStack(alignment: .leading, spacing: 3) {
        Text(v.title == "Untitled video" ? "New video" : v.title).font(.body.weight(.semibold)).lineLimit(1)
        Text(detail(v)).font(.subheadline).foregroundStyle(VA.dim).lineLimit(1)
      }
      Spacer(minLength: 0)
    }
    .padding(.leading, indented ? 16 : 0)
    .draggable(ProjectFolders.dragPayload(for: v.name))
    .contextMenu {
      Button("Duplicate", systemImage: "plus.square.on.square") {
        _ = library.duplicate(v.name, folders: folders)
        folders.sync(existing: Set(ProjectLibrary.names()))
      }
      projectMoveMenu(project: v.name, folders: folders)
      let trashable = library.canMoveToTrash(v.name)
      let busy = library.isOpenInEditor(v.name)
      Button(trashable ? "Move to Trash" : "Delete permanently", systemImage: "trash", role: .destructive) {
        let fid = ProjectLibrary.immediateProjectDirectory(named: v.name).flatMap { ProjectLibrary.folderIdentity(at: $0) }
        deleting = PendingSidebarDelete(
          name: v.name,
          title: v.title,
          moveToTrash: library.canMoveToTrash(v.name),
          folderIdentity: fid
        )
      }
        .disabled(busy)
    }
    .accessibilityIdentifier("project-\(v.name)")
    .mediaDrop(isTargeted: Binding(get: { dropOn == v.name }, set: { dropOn = $0 ? v.name : (dropOn == v.name ? nil : dropOn) })) { urls in
      guard library.prepareProjectForOpen(v.name) else { return }
      openProject(v.name)
      for u in urls { _ = library.store(v.name).importFile(u) }
    }
  }

  @ViewBuilder private func thumb(_ v: ProjectLibrary.Summary) -> some View {
    if let c = v.cover { CoverPicture(url: c) }
    else if let r = v.latestRender { VideoThumb(url: r, at: 1.0) }
    else if let t = v.thumb { Thumb(url: t) }
    else { ZStack { VA.card; Image(systemName: "film").foregroundStyle(VA.dim) } }
  }

  private func detail(_ v: ProjectLibrary.Summary) -> String {
    let what = v.versions > 0 ? "\(v.versions) \(v.versions == 1 ? "version" : "versions")" : v.clips == 0 ? "No media" : "\(v.clips) \(v.clips == 1 ? "clip" : "clips")"
    return "\(what) · \(v.updated.formatted(.relative(presentation: .named)))"
  }
}

/// The top of My projects: Create project, straight into the timeline editor, and a card for Explore.
private struct MacProjectsHeroBanner: View {
  let onCreateEditor: () -> Void
  let onExplore: () -> Void

  @State private var hoverHero = false

  var body: some View {
    VStack(spacing: 12) {
      Button(action: onCreateEditor) {
        HStack(spacing: 12) {
          ZStack {
            RoundedRectangle(cornerRadius: 8)
              .fill(Color.black.opacity(0.14))
              .frame(width: 30, height: 30)
            Image(systemName: "plus")
              .font(.system(size: 15, weight: .bold))
              .foregroundStyle(MacTheme.accentForeground)
          }
          VStack(alignment: .leading, spacing: 1) {
            Text("Create project")
              .font(.system(size: 16, weight: .bold))
              .foregroundStyle(MacTheme.accentForeground)
            Text("Open straight into the timeline editor")
              .font(.system(size: 11.5, weight: .medium))
              .foregroundStyle(MacTheme.accentForeground.opacity(0.72))
          }
          Spacer(minLength: 0)
          Image(systemName: "arrow.right")
            .font(.system(size: 14, weight: .bold))
            .foregroundStyle(MacTheme.accentForeground.opacity(0.8))
        }
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity)
        .frame(height: 68)
        .background(
          LinearGradient(
            colors: [VA.gold, Color(red: 0.92, green: 0.72, blue: 0.24)],
            startPoint: .leading,
            endPoint: .trailing
          ),
          in: RoundedRectangle(cornerRadius: 12)
        )
        .brightness(hoverHero ? 0.03 : 0)
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.black.opacity(hoverHero ? 0.18 : 0.08), lineWidth: 1))
      }
      .buttonStyle(.plain)
      .onHover { hoverHero = $0 }
      .accessibilityIdentifier("mac.heroCreateProject")

      quickCard(title: "Explore", subtitle: ExploreSection.summary, icon: "sparkles.rectangle.stack", action: onExplore)
    }
  }

  private func quickCard(title: String, subtitle: String, icon: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: 10) {
        ZStack {
          RoundedRectangle(cornerRadius: 8)
            .fill(MacTheme.accent.opacity(0.16))
            .frame(width: 34, height: 34)
          Image(systemName: icon)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(MacTheme.accentText)
        }
        VStack(alignment: .leading, spacing: 2) {
          Text(title)
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(MacTheme.textPrimary)
            .lineLimit(1)
          Text(subtitle)
            .font(.system(size: 10.5))
            .foregroundStyle(MacTheme.textMuted)
            .lineLimit(1)
        }
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 12)
      .frame(maxWidth: .infinity)
      .frame(height: 54)
      .background(MacTheme.panelBg, in: RoundedRectangle(cornerRadius: 10))
      .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(MacTheme.subtleLine, lineWidth: 1))
    }
    .buttonStyle(.plain)
  }
}

/// Explore on the Mac: caption styles, effects, skills and sounds, filling the space beside the sidebar.
private struct ExplorePage: View {
  @Bindable var library: ProjectLibrary
  let apply: (CaptionStyle, String?) -> Void
  @State private var section = ExploreSection.offered.first ?? .skills
  private var videos: [ProjectLibrary.Summary] { library.summaries.filter(\.started) }
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        Text("Explore").font(.system(size: 26, weight: .bold)).foregroundStyle(VA.text)
        ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 8) {
          ForEach(ExploreSection.offered, id: \.self) { s in
            Button { section = s } label: {
              Text(s.title).font(.footnote.weight(.semibold))
                .foregroundStyle(section == s ? MacTheme.accentForeground : VA.text)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(section == s ? MacTheme.accent : MacTheme.panelBg, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("explore-section-\(s)")
          }
        }
        }
        .accessibilityIdentifier("exploreSections")
        switch section {
        case .skills: SkillsGallery(library: library)
        }
      }
      .padding(24)
    }
    .background(MacTheme.windowBg.ignoresSafeArea())
  }
}

// MARK: controls

extension View {
  /// The Mac's own controls (Optimize for Mac) put a grey bezel behind every button, turn switches into checkboxes and
  /// menus into pop-up buttons. VidAgent draws its own buttons, so here they're plain, toggles stay switches
  /// (the Mac's switch) and menus show just their label. Set once at the root; sheets inherit it.
  @ViewBuilder func macControls() -> some View {
    buttonStyle(.plain).toggleStyle(.switch).menuStyle(.button).menuIndicator(.hidden)
  }
}

extension View {
  /// A sheet sized like a Mac sheet (the default form sheet is too small for VidAgent's sheets), with the Mac
  /// controls (a sheet doesn't inherit them); `big` for the ones with a lot in them (the caption picker, a caption
  /// style).
  @ViewBuilder func macSheet(big: Bool = false, short: Bool = false) -> some View {
    frame(minWidth: big ? 760 : 540, idealWidth: big ? 860 : 580,
          minHeight: big ? 640 : short ? 380 : 560, idealHeight: big ? 760 : short ? 420 : 680)
      .macControls()
      .presentationSizing(.fitted)
      .modifier(EscapeCloses())
  }
}

/// Esc closes a sheet (as well as its Done or Cancel button).
private struct EscapeCloses: ViewModifier {
  @Environment(\.dismiss) private var dismiss
  func body(content: Content) -> some View {
    content.background {
      Button("Close") { dismiss() }.keyboardShortcut(.cancelAction).opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
    }
  }
}

// MARK: drag and drop

/// The gold outline and label shown while footage is dragged over a place that takes it.
struct DropHighlight: View {
  let text: String
  var body: some View {
    let accent = MacTheme.accent
    RoundedRectangle(cornerRadius: 16).strokeBorder(accent, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
      .background(accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
      .overlay {
        Label(text, systemImage: "square.and.arrow.down").font(.headline).foregroundStyle(MacTheme.accentForeground)
          .padding(.horizontal, 16).padding(.vertical, 10).background(accent, in: Capsule())
      }
      .padding(8)
      .allowsHitTesting(false)
      .transition(.opacity)
  }
}

extension View {
  /// Takes videos, photos and audio dragged in (from Finder, Photos or another app): each is copied to a temporary
  /// file first (the dragged file is only readable during the drop), then handed over on the main actor.
  func mediaDrop(isTargeted: Binding<Bool>, perform: @escaping @MainActor ([URL]) -> Void) -> some View {
    onDrop(of: MediaDrop.types, isTargeted: isTargeted) { providers in
      guard !EditorHostRuntime.shared.isMenuLocked else { return false }
      let sessionToken = EditorHostRuntime.shared.captureSessionToken()
      Task { @MainActor in
        let urls = await MediaDrop.files(from: providers)
        guard !urls.isEmpty else { return }
        guard EditorHostRuntime.shared.isSessionValid(sessionToken) else {
          for u in urls { try? FileManager.default.removeItem(at: u.deletingLastPathComponent()) }
          return
        }
        perform(urls)
      }
      return true
    }
  }
}

enum MediaDrop {
  static let types: [UTType] = [.movie, .image, .audio, .fileURL]

  static func files(from providers: [NSItemProvider]) async -> [URL] {
    await filesCounted(from: providers).urls
  }

  /// The footage among what was dropped, and how many of the dropped items weren't footage (the editor says so).
  static func filesCounted(from providers: [NSItemProvider]) async -> (urls: [URL], skipped: Int) {
    var out: [URL] = [], skipped = 0
    for p in providers { if let u = await file(from: p) { out.append(u) } else { skipped += 1 } }
    return (out, skipped)
  }

  private static func file(from p: NSItemProvider) async -> URL? {
    // a Finder file: its URL (checked to be footage), else the data in whichever media type it offers
    if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
       let url = await withCheckedContinuation({ (c: CheckedContinuation<URL?, Never>) in
         _ = p.loadObject(ofClass: URL.self) { u, _ in c.resume(returning: u) }
       }),
       let type = UTType(filenameExtension: url.pathExtension), [.movie, .image, .audio].contains(where: type.conforms(to:)) {
      return copy(url)
    }
    guard let type = [UTType.movie, .image, .audio].first(where: { p.hasItemConformingToTypeIdentifier($0.identifier) }) else { return nil }
    return await withCheckedContinuation { c in
      _ = p.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, _ in c.resume(returning: url.flatMap(copy)) }
    }
  }

  /// A copy in a temporary staging folder (named like the original), which the import then copies into the video.
  private static func copy(_ url: URL) -> URL? {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    guard let dir = ProjectLibrary.createTempStagingChild(
      prefix: "va-drop-staging",
      childName: UUID().uuidString.lowercased()
    ) else { return nil }
    let dest = dir.appendingPathComponent(url.lastPathComponent)
    do { try FileManager.default.copyItem(at: url, to: dest); return dest } catch { print("drop: \(error)"); try? FileManager.default.removeItem(at: dir); return nil }
  }
}

// MARK: menu bar

/// What the menu bar asks the open video to do (Add Media…); the video screen acts on it and clears it.
enum MacRequest: Equatable { case addMedia }

struct MacCommands: Commands {
  let library: ProjectLibrary
  @Environment(\.openWindow) private var openWindow
  private enum TargetScene { case none, scene(String), newWindow }
  private func resolveTargetScene() -> TargetScene {
    if let key = FrontProbe.keyUserSceneID() { return .scene(key) }
    let scenes = FrontProbe.userSceneIDs()
    if scenes.isEmpty { return .newWindow }
    if scenes.count == 1 { return .scene(scenes[0]) }
    return .none
  }
  private func ensureMainWindow() {
    if !RenderHost.hasUserWindow { openWindow(id: EditorHostRuntime.mainWindowID) }
  }
  var body: some Commands {
    let menuLocked = EditorHostRuntime.shared.isMenuLocked
    let editorInKey = TimelineMenu.shared.hasKeyEditor && !menuLocked
    let recording = MacKeybindsStore.shared.isRecordingShortcut
    let importBinding = MacKeybindsStore.shared.binding(for: .importMedia)
    let importShortcut: KeyboardShortcut? = (!recording && !((TimelineMenu.shared.typing || TypingKeys.typing) && importBinding.conflictsWithTyping))
      ? importBinding.keyboardShortcut : nil
    CommandGroup(after: .appInfo) {
      if Updates.available {
        Button("Check for Updates…") { Updates.check() }
      }
    }
    CommandGroup(replacing: .appSettings) {
      Button("Settings…") {
        guard !menuLocked else { return }
        if !MacSettingsWindow.focusExistingIfOpen() {
          openWindow(id: MacSettingsWindow.id)
        }
      }
      .keyboardShortcut((recording || menuLocked) ? nil : KeyboardShortcut(",", modifiers: .command))
      .disabled(menuLocked)
    }
    CommandGroup(replacing: .newItem) {
      Button("New Video") {
        guard !editorInKey else { return }
        switch resolveTargetScene() {
        case .none: return
        case .newWindow:
          ensureMainWindow()
          if library.newProject() != nil {
            library.atHome = false
          }
        case .scene(let id):
          if let created = library.createProjectForScene() {
            library.postOpenProject(created, sceneID: id)
          }
        }
      }
        .keyboardShortcut(recording ? nil : KeyboardShortcut("n", modifiers: .command)).disabled(menuLocked || editorInKey)
      Button("New Folder") { ensureMainWindow(); ProjectFolders.shared.beginCreate() }
        .keyboardShortcut(recording ? nil : KeyboardShortcut("n", modifiers: [.command, .shift])).disabled(menuLocked)
      Button(editorInKey ? "Import Media…" : "Add Media…") {
        if editorInKey {
          _ = TimelineMenu.shared.importMedia()
          return
        }
        switch resolveTargetScene() {
        case .none: return
        case .newWindow:
          ensureMainWindow()
          library.atHome = false
          library.postRequest(.addMedia, sceneID: nil)
        case .scene(let id):
          library.postRequest(.addMedia, sceneID: id)
        }
      }
        .keyboardShortcut(importShortcut)
        .disabled(menuLocked || (editorInKey && !TimelineMenu.shared.canImportMedia))
    }
    CommandGroup(after: .newItem) { FileMenuItems(menu: TimelineMenu.shared, locked: menuLocked) }
    CommandMenu("Video") {
      Button("Quick Finder") { _ = TimelineMenu.shared.openQuickFinder() }
        .keyboardShortcut((recording || menuLocked) ? nil : KeyboardShortcut("k", modifiers: .command)).disabled(menuLocked || !editorInKey || !TimelineMenu.shared.canOpenQuickFinder)
      Button("Explore") {
        guard !menuLocked, !editorInKey else { return }
        switch resolveTargetScene() {
        case .none: return
        case .newWindow:
          ensureMainWindow()
          library.postExplore(sceneID: nil)
        case .scene(let id):
          library.postExplore(sceneID: id)
        }
      }
        .keyboardShortcut((recording || menuLocked) ? nil : KeyboardShortcut("e", modifiers: [.command, .shift])).disabled(menuLocked || editorInKey)
    }
    // the open timeline's keys, each beside its command (TimelineMenu.swift)
    CommandGroup(after: .toolbar) {
      let canView = !menuLocked && !recording && TimelineMenu.shared.canToggleDesktopView
      let canSplit = !menuLocked && !recording && TimelineMenu.shared.canToggleVerticalSplit
      Button("Toggle Media Browser") {
        _ = TimelineMenu.shared.toggleBrowser()
      }
        .keyboardShortcut(canView ? KeyboardShortcut("1", modifiers: [.command, .option]) : nil)
        .disabled(!canView)
      Button("Vertical 50/50 Split") {
        _ = TimelineMenu.shared.toggleVerticalSplit()
      }
        .keyboardShortcut(canSplit ? KeyboardShortcut("2", modifiers: [.command, .option]) : nil)
        .disabled(!canSplit)
      Button("Toggle Inspector") {
        _ = TimelineMenu.shared.toggleInspector()
      }
        .keyboardShortcut(canView ? KeyboardShortcut("3", modifiers: [.command, .option]) : nil)
        .disabled(!canView)
      Divider()
      Button("Toggle 9:16 Safe Zones") {
        _ = TimelineMenu.shared.toggleSafeZones()
      }
        .disabled(!canView)
      Button("Toggle Audio Meters") {
        _ = TimelineMenu.shared.toggleMeters()
      }
        .disabled(!canView)
      Button("Video Scopes") {
        _ = TimelineMenu.shared.run(.toggleScopes)
      }
        .disabled(!canView)
    }
    CommandMenu("Timeline") { TimelineMenuItems(menu: TimelineMenu.shared, locked: menuLocked) }
    // Undo, Redo, Copy and Paste that reach the timeline too (TimelineMenu.swift: the system's kept their keys from it)
    CommandGroup(replacing: .undoRedo) { EditMenuItems(locked: menuLocked) }
    CommandGroup(replacing: .pasteboard) { PasteboardMenuItems(locked: menuLocked) }
  }
}
