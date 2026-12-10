// The video screen: your media and the rendered versions. The scissors open the timeline editor; each Save renders a
// new version, and they pile up under Rendered.
import SwiftUI
import AVKit
import PhotosUI
import VideoAgentCore

struct SimpleDesign: View {
  let store: ProjectStore
  let goHome: (() -> Void)?                 // nil in the Mac's window, where the sidebar lists the videos
  var openProject: ((String) -> Void)? = nil
  @Environment(ProjectLibrary.self) private var library
  @State private var dropping = false
  @State private var source: MediaSource?
  @State private var confirmDelete = false
  @State private var playing: URL?
  @State private var editingTimeline = false
  /// The share page after a Save in the editor (SharePage.swift), while it's up.
  @State private var sharePage: SaveShare.Ready?
  /// Edit was tapped with the share page up: the editor opens once the page has gone (openEditor).
  @State private var editorAfterPage = false
  /// ‹ or a quick action on the share page: done once the page has gone (afterSharePage).
  @State private var pageAction: SharePage.Action?
  /// Whether opening this video has looked yet at where it was left (the editor: TimelineEditorHost.wasOpen).
  @State private var reopenChecked = false
  /// The note under the scissors for someone new (FirstRun): until the editor has been opened once, or it's closed.
  @AppStorage(FirstRun.hintKey) private var editorHintSeen = false
  /// Bumped when a video's cover is drawn again, so its picture here follows.
  @State private var coverChanges = 0
  @State private var removingMedia: ImportedClip?
  @State private var inspecting: ImportedClip?           // ⋯ › View analysis
  @State private var removalFailed = false
  private struct ClipSelection: Identifiable {
    let id = UUID()
    let clips: Set<String>
  }
  @State private var backgroundSelection: ClipSelection?
  @State private var voiceSelection: ClipSelection?
  @State private var savedNote: String?
  @State private var saveProblem: String?
  /// The media shelves; the chips scroll horizontally when the pane is too narrow for them.
  @State private var mediaFilter = MediaTypeFilter.all
  /// Media folders shared with the Editor's Media Bin (`MacDesktopSessionState`).
  @State private var mediaFolders: [String: String] = [:]
  @State private var emptyMediaFolders: [String] = []
  @State private var selectedMediaFolder: String? = nil
  @State private var renamingMediaFolder: String? = nil
  @State private var renameMediaFolderDraft = ""
  @State private var clipDropTargetedFolders: Set<String> = []
  @State private var fileDropTargetedFolders: Set<String> = []
  @State private var allMediaBreadcrumbDropTargeted = false
  @State private var renaming = false
  @State private var newTitle = ""
  @FocusState private var titleFocused: Bool
  /// ⋯ › Save as template's sheet (TemplatesPage.swift), while it's up.
  @State private var savingTemplate = false
  private var exporter: Exporter { .shared }

  private func skillBadge(_ skill: Skill, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: skill.badge).font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
        .frame(width: 20, height: 20).background(.black.opacity(0.7), in: Circle())
    }.buttonStyle(.plain)
  }
  /// Nothing is over this screen (the editor, a player, a sheet or question): the share page may come up.
  private var shareFree: Bool {
    !editingTimeline && playing == nil && backgroundSelection == nil && voiceSelection == nil && inspecting == nil
      && source == nil && removingMedia == nil && !renaming && renamingMediaFolder == nil && !confirmDelete && !removalFailed && saveProblem == nil && sharePage == nil
      && !savingTemplate
  }
  /// The share page, once a version a Save made is ready and the screen is free: a moment after, so the editor (or a
  /// sheet) has finished going first; taken from SaveShare then, so it stays up until it's closed.
  private func offerSharePage() {
    guard shareFree, SaveShare.shared.isReady(for: store.name) else { return }
    Task {
      try? await Task.sleep(for: .milliseconds(700))
      guard shareFree, sharePage == nil, let r = SaveShare.shared.take(for: store.name) else { return }
      savedNote = nil
      sharePage = r
      #if DEBUG       // UI tests: Edit tapped while the page slides in (a window too short for XCTest to hit by touch)
      if ProcessInfo.processInfo.arguments.contains("-uiTestEditDuringShareSlide") {
        try? await Task.sleep(for: .milliseconds(120))
        openEditor()
      }
      #endif
    }
  }
  /// Shows a brief non-blocking toast on the video screen after a Save closes the editor.
  private func showSaveBanner() {
    guard !editingTimeline, let note = SaveShare.shared.takeBanner(for: store.name) else { return }
    withAnimation { savedNote = note }
    Task {
      try? await Task.sleep(for: .seconds(2.5))
      if savedNote == note { withAnimation { savedNote = nil } }
    }
  }
  private var savedBannerOverlay: some View {
    Group {
      if let note = savedNote {
        Label(note, systemImage: "checkmark").font(.footnote.weight(.semibold)).foregroundStyle(.black)
          .padding(.horizontal, 14).padding(.vertical, 10).background(VA.gold, in: Capsule())
          .padding(.bottom, 24).transition(.opacity)
          .accessibilityElement(children: .ignore).accessibilityLabel(note)
          .accessibilityIdentifier("clipSaved")
      }
    }
    .onChange(of: SaveShare.shared.banner?.id) { showSaveBanner() }
  }
  /// Edit on a timeline (the scissors, or the note under them). With the share page up, or still sliding in, the page
  /// is put away first and the editor comes up once it has gone (its sheet's onDismiss). Presented over the sheet, the
  /// editor's cover didn't come up: the tap seemed to do nothing, and the editor jumped up later, by itself, when the
  /// page was closed.
  private func openEditor() {
    if sharePage != nil {
      editorAfterPage = true
      sharePage = nil
      // (a page asked for but not presented yet has no dismiss to wait for: the editor opens after a moment anyway)
      Task {
        try? await Task.sleep(for: .seconds(1.5))      // (past a slide in and out, so it isn't sent over a sheet still going)
        if editorAfterPage, sharePage == nil, !editingTimeline { editorAfterPage = false; editingTimeline = true }
      }
    } else {
      editingTimeline = true
    }
  }

  /// The share page's ‹ and quick actions (SharePage.Action), once the page has gone: back into the editor, into it on
  /// its export settings (TimelineEditorHost.Opening), or a new video opened in the editor on its media
  /// picker, as Home's New video.
  private func afterSharePage(_ action: SharePage.Action) {
    switch action {
    case .backToEditor:
      editingTimeline = true
    case .exportSettings:
      TimelineEditorHost.open(store.name, on: .exportSettings)
      editingTimeline = true
    case .newProject:
      let targetScene = FrontProbe.keyUserSceneID()
      if let openProject {
        guard let created = library.createProjectForScene() else { return }
        FirstRun.openInEditor(created, sceneID: targetScene)
        openProject(created)
      } else if let created = library.createProjectForScene() {
        FirstRun.openInEditor(created, sceneID: targetScene)
        if FrontProbe.userSceneIDs().count <= 1 {
          library.open(created)
          library.atHome = false
        } else {
          library.postOpenProject(created, sceneID: targetScene, fromSheet: true)
        }
      }
    }
  }

  /// The video's cover as drawn (VideoCover): its picture on the render card and its newest version.
  private var cover: URL? { _ = coverChanges; return VideoCover.picture(store.dir) }

  /// ‹, the title (rename it), ⋯ and the scissors.
  private var topBar: some View {
    HStack {
      if let goHome {
        Button(action: goHome) {
          Image(systemName: "chevron.left").font(.headline).foregroundStyle(VA.text)
            .frame(width: 38, height: 38).background(VA.card, in: Circle())
        }
        .accessibilityLabel("All projects")
      }
      Spacer()
      HStack(spacing: 8) {
      // size, quality and captions live in Plan; here, just the video itself
      Menu {
        Button(action: startRename) { Label("Rename", systemImage: "pencil") }
        // This video kept as a template to fill with other clips: once it has an edit, and where the editor is,
        // which a template's video opens in
        if TemplateShelf.shared.canSave(store) {
          Button { savingTemplate = true } label: { Label("Save as template", systemImage: "rectangle.stack.badge.plus") }
            .accessibilityIdentifier("video-save-template")
        }
        Button(role: .destructive) { confirmDelete = true } label: { Label("Delete video", systemImage: "trash") }
      } label: {
        Image(systemName: "ellipsis").font(.system(size: 16, weight: .semibold)).foregroundStyle(VA.text)
          .frame(width: 38, height: 38).background(VA.card, in: Circle())
      }
      .accessibilityLabel("Video options")
      .accessibilityIdentifier("videoOptions")
      .confirmationDialog("Delete \"\(store.title)\"?", isPresented: $confirmDelete, titleVisibility: .visible) {
        Button("Delete video", role: .destructive) { library.delete(store.name) }
        Button("Cancel", role: .cancel) {}
      } message: { Text("Removes the clips you added, the edit and every rendered version from VidAgent. Your originals in Photos aren't touched.") }
      // a new video too: the editor opens on its media end to end (or the media picker), and Save makes its first edit
      Button { openEditor() } label: {
        Image(systemName: "scissors").font(.system(size: 15, weight: .semibold)).foregroundStyle(VA.text)
          .frame(width: 38, height: 38).background(VA.card, in: Circle())
      }
      .accessibilityLabel("Edit on a timeline")
      .accessibilityIdentifier("editTimeline")
      .overlay(alignment: .topTrailing) {           // someone new: what this button is (FirstRun)
      }
      }
    }
    .overlay {   // double-click to rename
      Group {
        if renaming {
          TextField("Video name", text: $newTitle)
            .textFieldStyle(.plain).multilineTextAlignment(.center)
            .font(.system(size: 17, weight: .semibold)).foregroundStyle(VA.text).tint(VA.gold)
            .focused($titleFocused)
            .onSubmit(finishRename)
            .onKeyPress(.escape) { renaming = false; return .handled }
            .padding(.horizontal, 12).padding(.vertical, 5)
            .background(VA.card, in: Capsule()).overlay(Capsule().strokeBorder(VA.gold.opacity(0.6)))
        } else {
          Text(store.title == "Untitled video" ? "New video" : store.title).font(.headline).foregroundStyle(VA.text)
            .lineLimit(1)
            .contentShape(Rectangle())
            .onTapGesture(count: 2, perform: startRename)
        }
      }
      .padding(.leading, goHome == nil ? 100 : 66).padding(.trailing, 100)
      .onChange(of: titleFocused) { _, focused in if !focused && renaming { finishRename() } }   // clicking away saves
    }
    .padding(.horizontal, 16).padding(.top, 6)
    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)   // the video's top bar grows less, so its title and buttons fit
    .zIndex(1)                                      // (the scissors note hangs over what's below)
  }

  /// The page itself with its pickers, drops, sheets and the share page.
  private var page: some View {
    VStack(spacing: 0) {
      topBar

      if store.clips.isEmpty && mediaFolderNames.isEmpty && store.importing == 0 && !store.settings.noMedia { empty } else { content }
    }
    .frame(maxWidth: .infinity)
    .mediaSources($source) { m in
      Task { await add(m) }
    }
    // footage dragged in from Finder or Photos joins this video. The target is the whole pane:
    // a new video only draws a hint in the center, and a drop would otherwise land on that cluster alone.
    .modifier(MacFullDropArea())
    .mediaDrop(isTargeted: $dropping) { urls in Task { await add(.files(urls)) } }
    .overlay { if dropping && fileDropTargetedFolders.isEmpty { DropHighlight(text: "Drop to add to this video") } }
    .animation(.easeOut(duration: 0.15), value: dropping)
    // the menu bar: Add Media… (⌘O) — consumed strictly by the targeted frontmost window,
    // plus scene-bound FirstRun editor launches so another Mac window cannot steal a card click.
    .modifier(SimpleDesignMenuRequestModifier(
      library: library,
      projectName: store.name,
      source: $source,
      editingTimeline: $editingTimeline,
      reopenChecked: $reopenChecked
    ))
    .sheet(item: $backgroundSelection) { selection in
      RemoveBackgroundSheet(library: library, project: store.name, clipIDs: selection.clips).macSheet(big: true)
    }
    .sheet(item: $voiceSelection) { selection in
      VoiceEnhanceSheet(library: library, project: store.name, clipIDs: selection.clips).macSheet(big: true)
    }
    // Open template, once the sheet has gone: home's Templates page shows it (TemplateShelf.show)
    .templateSaveSheet($savingTemplate, store: store) { card in
      TemplateShelf.shared.requestShow(card.id)
      library.refresh()
      library.atHome = true
    }
    .alert("Couldn’t download", isPresented: Binding(get: { saveProblem != nil }, set: { if !$0 { saveProblem = nil } })) {
      Button("OK", role: .cancel) { saveProblem = nil }
    } message: { Text(saveProblem ?? "Please try again.") }
    .overlay(alignment: .bottom) { savedBannerOverlay }
    .fullScreenCover(item: $playing) { url in MediaViewer(url: url) }
    // the version the timeline editor's Save made, ready: the share page (SharePage.swift), when nothing else is over this screen
    .sheet(item: $sharePage, onDismiss: {
      if editorAfterPage { editorAfterPage = false; editingTimeline = true }
      else if let action = pageAction { pageAction = nil; afterSharePage(action) }
    }) { ready in
      SharePage(ready: ready, title: store.title, cover: cover, close: { sharePage = nil }) { action in
        pageAction = action
        sharePage = nil
      }
        .presentationDetents([.large])
        .macSheet(big: true)
    }
    .onChange(of: SaveShare.shared.isReady(for: store.name)) { offerSharePage() }
    .onChange(of: shareFree) { offerSharePage() }
  }

  /// The page with the timeline editor over it and what opening and closing the editor does.
  private var pageWithEditor: some View {
    page
    .onAppear { offerSharePage(); showSaveBanner(); reloadMediaFolders() }
    .onChange(of: store.dir, initial: true) { _, _ in
      selectedMediaFolder = nil
      reloadMediaFolders()
      if library.pendingOpenTimelineProject == store.name {
        library.pendingOpenTimelineProject = nil
        editingTimeline = true
      }
    }
    .modifier(ProjectAIEventsModifier(projectName: store.name, onMediaFoldersChanged: reloadMediaFolders, onOpenTimeline: {
      if library.pendingOpenTimelineProject == store.name { library.pendingOpenTimelineProject = nil }
      editingTimeline = true
    }))
    .onChange(of: selectedMediaFolder) { _, _ in
      clipDropTargetedFolders.removeAll()
      fileDropTargetedFolders.removeAll()
      allMediaBreadcrumbDropTargeted = false
    }
    // a full-screen cover doesn't take the app's text-size cap (VidAgentApp): the editor gets its own
    // (this page under the editor out of VoiceOver's and a UI test's reach while it's up: AccessibilityModal)
    .fullScreenCover(isPresented: $editingTimeline) { TimelineEditorHost(store: store).dynamicTypeSize(...DynamicTypeSize.accessibility3).background(AccessibilityModal()) }
    // while the editor, the share page or a player is up (or one is about to come back), Root holds a refresh of the
    // video list until it has gone
    .preference(key: PageCovered.self, value: editingTimeline || sharePage != nil || editorAfterPage || pageAction != nil || playing != nil)
    #if DEBUG
    .task { if ProcessInfo.processInfo.arguments.contains("-openTimeline") { editingTimeline = true } }   // test runs
    #endif
    // the scissors note, once the screen has settled (not when it opened straight into the editor), until the editor
    // has been opened once
    .task {
      return
    }
    .onChange(of: editingTimeline) { _, open in
      if open { editorHintSeen = true; editorAfterPage = false } else { editorClosed() }
    }
  }

  var body: some View {
    pageWithEditor
    .sheet(item: $inspecting) { c in
      if let a = store.analysis(for: c.id) { ClipAnalysisView(clip: c, analysis: a).presentationDetents([.large]).macSheet(big: true) }
    }
    .alert("Remove media from this project?", isPresented: Binding(get: { removingMedia != nil }, set: { if !$0 { removingMedia = nil } }), presenting: removingMedia) { clip in
      Button("Cancel", role: .cancel) { removingMedia = nil }
      Button("Remove from project", role: .destructive) {
        guard !EditorResume.isOpen(store.name) else {
          removalFailed = true
          removingMedia = nil
          return
        }
        let removed = store.removeClip(clip.id)
        removalFailed = !removed
        if removed && mediaFolders[clip.id] != nil {
          keepingEmptiedMediaFolders { mediaFolders.removeValue(forKey: clip.id) }
          saveMediaFolders()
        }
        removingMedia = nil
      }
    } message: { clip in
      let remade = store.hasEdit ? " Edits using this media will need to be remade." : ""
      Text("The imported copy of \(clip.file.lastPathComponent) will be deleted. Your original in Photos or Files and rendered videos stay untouched.\(remade)")
    }
    .alert("Couldn't remove media", isPresented: $removalFailed) {
      Button("OK", role: .cancel) { }
    } message: {
      Text(EditorResume.isOpen(store.name)
        ? "This project is open in a timeline editor. Close the editor before removing media."
        : "The file couldn't be deleted. It is still in your project. Try again.")
    }
    .alert("Rename Folder", isPresented: Binding(get: { renamingMediaFolder != nil }, set: { if !$0 { renamingMediaFolder = nil } })) {
      TextField("Folder name", text: $renameMediaFolderDraft)
      Button("Cancel", role: .cancel) { renamingMediaFolder = nil }
      Button("Save") {
        if let old = renamingMediaFolder { renameMediaFolder(old, to: renameMediaFolderDraft) }
        renamingMediaFolder = nil
      }
    }
  }

  /// The editor has gone: a Discard of a video just made from a template is honoured, and Save says it saved.
  private func editorClosed() {
    reloadMediaFolders()
    if let discard = TemplateQuick.takeDiscard(store) {
      // Discard on a video made a moment ago from a template, never saved: it goes again, and the
      // template's page shows. Only when the video is still just as the fill made it (TemplateQuick.mayDelete); in
      // any doubt it stays, on its own page, and a line says so (TemplateQuickEdit.swift)
      if discard.delete {
        TemplateShelf.shared.requestShow(discard.template)
        library.delete(store.name)
      } else {
        let note = "Kept in Projects: this video had changes"
        withAnimation { savedNote = note }
        Task { try? await Task.sleep(for: .seconds(3.5)); if savedNote == note { withAnimation { savedNote = nil } } }
      }
    }
    else if TemplateShelf.shared.show != nil {
      if let goHome { goHome() } else { library.refresh(); library.atHome = true }
    }   // Save as template's Open template
    else { showSaveBanner() }
  }

  /// Download in a clip's menu: a copy goes to Downloads/VidAgent. A short note says where it went.
  private func download(_ c: ImportedClip) {
    let shelf = MediaShelf.of(c.file), photo = shelf == .photo
    Task {
      do { savedNote = try await Exporter.shared.saveMedia(c.file, photo: photo) }
      catch { saveProblem = error.localizedDescription; return }
      try? await Task.sleep(for: .seconds(2))
      withAnimation { savedNote = nil }
    }
  }

  /// The name is edited inline, in place of the title.
  private func startRename() {
    newTitle = store.title == "Untitled video" ? "" : store.title
    renaming = true
    DispatchQueue.main.async { titleFocused = true }
  }
  private func finishRename() {
    if store.rename(newTitle) { library.refresh() }
    renaming = false
  }

  /// The video pane fills the space it's given, and every pixel of it is a drop target. A new video draws
  /// just a hint in the center; those are the only opaque pixels, so without this a drop lands on that cluster and
  /// nowhere else (the edges miss). The hint stays where it is.
  private struct MacFullDropArea: ViewModifier {
    func body(content: Content) -> some View {
      content.frame(maxWidth: .infinity, maxHeight: .infinity).background(VA.bg).contentShape(Rectangle())
    }
  }

  /// Imports the picks (analysed right away on this device). When inside a media folder (or dropped
  /// straight onto one), newly added clips join that folder so the Media tab and Editor Media Bin stay in sync.
  private func add(_ m: NewMedia, to explicitFolder: String? = nil) async {
    let targetFolder = explicitFolder ?? (shownTab == .media ? selectedMediaFolder : nil)
    let before = Set(store.clips.map(\.id))
    switch m {
    case .picked(let items):
      let taskID = EditorTaskCenter.shared.beginImport(projectDir: store.dir, title: "Importing from Photos", total: items.count)
      defer { EditorTaskCenter.shared.finishImport(taskID) }
      await ProjectStore.inBatches(items) { item in
        let c = await store.importMovie(item)
        EditorTaskCenter.shared.advanceImport(taskID, failed: c == nil, detail: c?.file.lastPathComponent)
      }
    case .files(let urls):
      let taskID = EditorTaskCenter.shared.beginImport(projectDir: store.dir, title: "Importing files", total: urls.count)
      defer { EditorTaskCenter.shared.finishImport(taskID) }
      _ = await store.importFilesOffMain(urls.map { (url: $0, folder: nil) }) { done, name in
        Task { @MainActor in
          EditorTaskCenter.shared.advanceImport(taskID, completed: done, detail: name)
        }
      }
    case .made(let url, let prefix): _ = store.adoptMade(url, prefix: prefix)
    }
    if let targetFolder {
      let addedIDs = store.clips.map(\.id).filter { !before.contains($0) }
      if !addedIDs.isEmpty {
        for id in addedIDs { mediaFolders[id] = targetFolder }
        saveMediaFolders()
      }
    }
  }

  private var empty: some View {
    VStack(spacing: 18) {
      Spacer()
      Image(systemName: "film.stack").font(.system(size: 40)).foregroundStyle(VA.accent)
      Text("Choose your media").font(.title.bold()).foregroundStyle(VA.text)
      Text("Add videos, photos or a voice recording,\nthen cut them on the timeline.").font(.subheadline).foregroundStyle(VA.dim).multilineTextAlignment(.center)
      AddMediaMenu(choose: { source = $0 }) {
        Label("Add media", systemImage: "plus").font(.headline).foregroundStyle(VA.onText)
          .padding(.horizontal, 26).padding(.vertical, 14).background(VA.text, in: Capsule())
      }
      .padding(.top, 6)
      // a video made from pictures, a voice-over or text: straight to the Plan, media can still be added later
      Button {
        store.settings.noMedia = true; store.saveMeta()
        withAnimation(.snappy) { tab = .plan }
      } label: {
        Text("Continue without media").font(.subheadline.weight(.semibold)).foregroundStyle(VA.dim)
          .padding(.horizontal, 16).padding(.vertical, 8).contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      // the language it's spoken in, before the media is read (SpeechLanguageMenu): set here, it applies to everything added
      HStack(spacing: 8) {
        Text("Spoken in").font(.subheadline).foregroundStyle(VA.dim)
        SpeechLanguageMenu(id: Binding(get: { store.settings.speechLanguage }, set: { store.settings.speechLanguage = $0; store.saveMeta() }))
      }
      .padding(.top, 4)
      Spacer(); Spacer()
    }
    .frame(maxWidth: .infinity)
  }

  enum Tab: Hashable { case plan, media, rendered }
  @State private var tab: Tab?
  @Namespace private var pill
  private var shownTab: Tab {
    tab ?? (shownVersions.isEmpty ? .plan : .rendered)
  }
  /// Rendered's versions, newest first: the ones whose video is in this project's own folder (never another window's
  /// active exporter state).
  private var shownVersions: [RenderVersion] { exporter.localVersions(for: store) }

  @ViewBuilder private var content: some View { tabbedContent }

  private var tabbedContent: some View {
    VStack(spacing: 12) {
      slider.padding(.horizontal, 16).padding(.top, 10)
      if phase != nil || exporter.renderFailure(store.name) != nil { statusCard.padding(.horizontal, 16) }
      else if let line = aiReadingLine { line.padding(.horizontal, 16) }
      TabView(selection: Binding(get: { shownTab }, set: { tab = $0 })) {
        ScrollView {
          PlanTab(store: store, source: $source, showMedia: { withAnimation(.snappy) { tab = .media } })
            .padding(16)
            .frame(maxWidth: .infinity)
            .frame(maxWidth: .infinity)
        }
          .tag(Tab.plan).accessibilityIdentifier("project-plan-scroll")
        ScrollView { mediaGrid.padding(16) }.tag(Tab.media)
        ScrollView {
          renderedList.padding(16)
            .frame(maxWidth: .infinity)
            .frame(maxWidth: .infinity)
        }.tag(Tab.rendered)

      }
      .tabViewStyle(.page(indexDisplayMode: .never))
    }
    // a finished render jumps to Rendered
    .onChange(of: shownVersions.first?.id) { old, new in if new != nil, new != old { withAnimation { tab = .rendered } } }
  }

  /// Media | Rendered, a sliding pill (swiping the pages moves it too)
  private var slider: some View {
    HStack(spacing: 0) {
      ForEach([(Tab.plan, "Plan", 0), (Tab.media, "Media", store.userClips.count), (Tab.rendered, "Rendered", shownVersions.count)], id: \.0) { t, title, n in
        Button { withAnimation(.snappy) { tab = t } } label: {
          HStack(spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold))
            if n > 0 { Text("\(n)").font(.caption.weight(.bold)).foregroundStyle(shownTab == t ? VA.onText.opacity(0.55) : VA.dim) }
          }
          .foregroundStyle(shownTab == t ? VA.onText : VA.text)
          .frame(maxWidth: .infinity).padding(.vertical, 9)
          .background { if shownTab == t { Capsule().fill(VA.text).matchedGeometryEffect(id: "pill", in: pill) } }
          .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("project-tab-\(t)")
      }
    }
    .padding(4).background(VA.card, in: Capsule())
    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)   // Plan / Media / Rendered stay one word each
    .animation(.snappy, value: shownTab)
  }

  private var mediaFolderNames: [String] {
    let validIDs = Set(store.userClips.map(\.id))
    return MacMediaFolders.names(assigned: mediaFolders, validIDs: validIDs, empty: emptyMediaFolders)
  }

  /// The selected shelf filters the same way on every device, using the file's actual media type, and respects the
  /// open media folder (matching the Editor's Media Bin).
  private var shownClips: [ImportedClip] {
    let typed = mediaFilter.clips(in: store.userClips)
    if let folder = selectedMediaFolder {
      return typed.filter { mediaFolders[$0.id] == folder }
    }
    return typed.filter { mediaFolders[$0.id] == nil }
  }

  private func reloadMediaFolders() {
    let saved = MacDesktopSessionState.load(from: store.dir)
    mediaFolders = saved?.mediaFolders ?? [:]
    emptyMediaFolders = saved?.emptyMediaFolders ?? []
    selectedMediaFolder = MacMediaFolders.openFolder(selectedMediaFolder, existing: mediaFolderNames)
  }

  private func saveMediaFolders() {
    MacDesktopSessionState.updateMediaFoldersSync(in: store.dir, mediaFolders: mediaFolders, emptyMediaFolders: emptyMediaFolders)
  }

  private func keepingEmptiedMediaFolders(_ change: () -> Void) {
    let before = mediaFolderNames
    change()
    let after = Set(mediaFolderNames)
    for name in before where !after.contains(name) {
      emptyMediaFolders.append(name)
    }
  }

  private func nextMediaFolderName() -> String {
    let existing = Set(mediaFolderNames)
    var n = 1
    while existing.contains("Folder \(n)") { n += 1 }
    return "Folder \(n)"
  }

  private func createEmptyMediaFolder() {
    let folderName = nextMediaFolderName()
    emptyMediaFolders.append(folderName)
    saveMediaFolders()
    renameMediaFolderDraft = folderName
    renamingMediaFolder = folderName
  }

  private func createMediaFolder(withClipID id: String) {
    let folderName = nextMediaFolderName()
    keepingEmptiedMediaFolders { mediaFolders[id] = folderName }
    saveMediaFolders()
    selectedMediaFolder = folderName
  }

  private func moveClip(_ id: String, toMediaFolder folderName: String) {
    guard mediaFolders[id] != folderName else { return }
    keepingEmptiedMediaFolders { mediaFolders[id] = folderName }
    saveMediaFolders()
    selectedMediaFolder = MacMediaFolders.openFolder(selectedMediaFolder, existing: mediaFolderNames)
  }

  private func removeClipFromMediaFolder(_ id: String) {
    guard mediaFolders[id] != nil else { return }
    keepingEmptiedMediaFolders { mediaFolders.removeValue(forKey: id) }
    saveMediaFolders()
    selectedMediaFolder = MacMediaFolders.openFolder(selectedMediaFolder, existing: mediaFolderNames)
  }

  private func renameMediaFolder(_ oldName: String, to newName: String) {
    let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed != oldName else { return }
    let nameTaken = mediaFolderNames.contains(trimmed)
    for (id, folder) in mediaFolders where folder == oldName {
      mediaFolders[id] = trimmed
    }
    if let kept = emptyMediaFolders.firstIndex(of: oldName) {
      if nameTaken { emptyMediaFolders.remove(at: kept) } else { emptyMediaFolders[kept] = trimmed }
    }
    if selectedMediaFolder == oldName { selectedMediaFolder = trimmed }
    saveMediaFolders()
  }

  private func deleteMediaFolder(_ folderName: String) {
    for (id, folder) in mediaFolders where folder == folderName {
      mediaFolders.removeValue(forKey: id)
    }
    emptyMediaFolders.removeAll { $0 == folderName }
    if selectedMediaFolder == folderName { selectedMediaFolder = nil }
    saveMediaFolders()
  }

  private func isMediaFolderDropTargeted(_ name: String) -> Bool {
    clipDropTargetedFolders.contains(name) || fileDropTargetedFolders.contains(name)
  }

  private func dropClipsOntoMediaFolder(_ payloads: [String], folderName: String) -> Bool {
    let validIDs = Set(store.clips.map(\.id))
    let ids = MacMediaFolders.dropClipIDs(payloads: payloads, selected: [], validIDs: validIDs)
    guard !ids.isEmpty else { return false }
    let toMove = ids.filter { mediaFolders[$0] != folderName }
    guard !toMove.isEmpty else { return true }
    keepingEmptiedMediaFolders {
      for id in toMove { mediaFolders[id] = folderName }
    }
    saveMediaFolders()
    selectedMediaFolder = MacMediaFolders.openFolder(selectedMediaFolder, existing: mediaFolderNames)
    return true
  }

  private func dropClipsOutOfMediaFolder(_ payloads: [String]) -> Bool {
    guard selectedMediaFolder != nil else { return false }
    let validIDs = Set(store.clips.map(\.id))
    let ids = MacMediaFolders.dropClipIDs(payloads: payloads, selected: [], validIDs: validIDs)
    guard !ids.isEmpty else { return false }
    let toMove = ids.filter { mediaFolders[$0] != nil }
    guard !toMove.isEmpty else { return true }
    keepingEmptiedMediaFolders {
      for id in toMove { mediaFolders.removeValue(forKey: id) }
    }
    saveMediaFolders()
    selectedMediaFolder = MacMediaFolders.openFolder(selectedMediaFolder, existing: mediaFolderNames)
    return true
  }

  /// The same gold chips Explore uses, scrollable so all five shelves fit in a narrow pane.
  private var mediaTypeBar: some View {
    HStack(spacing: 8) {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 6) {
          ForEach(MediaTypeFilter.allCases) { f in
            let on = mediaFilter == f
            Button { withAnimation(.snappy) { mediaFilter = f } } label: {
              Text(f.rawValue).font(.footnote.weight(.semibold))
                .foregroundStyle(on ? Color.black : VA.text)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .frame(minHeight: 0)
                .background(on ? VA.gold : VA.card, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Show \(f.rawValue)")
            .accessibilityIdentifier("mediaFilter.\(f.rawValue)")
            .accessibilityAddTraits(on ? .isSelected : AccessibilityTraits())
          }
        }
      }
      .fixedSize(horizontal: false, vertical: true)
      .accessibilityLabel("Media types")
      .accessibilityIdentifier("media-filters")

      if selectedMediaFolder == nil {
        Button { createEmptyMediaFolder() } label: {
          Image(systemName: "folder.badge.plus").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
            .frame(width: 34, height: 34)
            .background(VA.card, in: Circle())
        }
        .buttonStyle(.plain)
        .help("New Folder")
        .accessibilityLabel("New media folder")
        .accessibilityIdentifier("media.newFolder")
      }
    }
  }

  @ViewBuilder private var mediaFolderBreadcrumb: some View {
    if let folder = selectedMediaFolder {
      let highlight = MacTheme.accent
      HStack(spacing: 6) {
        Button {
          withAnimation(.snappy) { selectedMediaFolder = nil }
        } label: {
          HStack(spacing: 4) {
            Image(systemName: "chevron.left").font(.caption.weight(.bold))
            Text("All").font(.subheadline.weight(.semibold))
          }
          .foregroundStyle(allMediaBreadcrumbDropTargeted ? highlight : VA.dim)
          .padding(.horizontal, 8).padding(.vertical, 5)
          .background(allMediaBreadcrumbDropTargeted ? highlight.opacity(0.18) : VA.card, in: Capsule())
          .overlay {
            if allMediaBreadcrumbDropTargeted {
              Capsule().strokeBorder(highlight, lineWidth: 1.5)
            }
          }
        }
        .buttonStyle(.plain)
        .dropDestination(for: String.self) { items, _ in
          dropClipsOutOfMediaFolder(items)
        } isTargeted: { targeted in
          allMediaBreadcrumbDropTargeted = targeted && selectedMediaFolder != nil
        }
        .accessibilityIdentifier("media.breadcrumb.all")

        Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(VA.dim)
        Label(folder, systemImage: "folder.fill")
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(VA.text)
          .lineLimit(1)
        Spacer(minLength: 4)
        Menu {
          Button("Rename…", systemImage: "pencil") {
            renameMediaFolderDraft = folder
            renamingMediaFolder = folder
          }
          Divider()
          Button("Delete Folder", systemImage: "trash", role: .destructive) { deleteMediaFolder(folder) }
        } label: {
          Image(systemName: "ellipsis.circle").font(.title3).foregroundStyle(VA.dim)
            .frame(width: 32, height: 32)
        }
        .accessibilityLabel("Options for folder \(folder)")
      }
    }
  }

  private func mediaFolderCard(name: String, count: Int) -> some View {
    let targeted = isMediaFolderDropTargeted(name)
    let highlight = MacTheme.accent
    return ZStack(alignment: .topTrailing) {
      Button {
        withAnimation(.snappy) { selectedMediaFolder = name }
      } label: {
        Color.clear.aspectRatio(9.0 / 16, contentMode: .fit)
          .background(targeted ? highlight.opacity(0.18) : VA.card, in: RoundedRectangle(cornerRadius: 12))
          .overlay {
            VStack(spacing: 8) {
              Image(systemName: "folder.fill")
                .font(.system(size: 36, weight: .regular))
                .foregroundStyle(Color(red: 0.90, green: 0.76, blue: 0.22))
                .scaleEffect(targeted ? 1.08 : 1.0)
              Text(name)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(targeted ? highlight : VA.text)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 6)
            }
          }
          .overlay(
            RoundedRectangle(cornerRadius: 12)
              .strokeBorder(targeted ? highlight : VA.line, lineWidth: targeted ? 2 : 1)
          )
          .overlay(alignment: .bottomLeading) {
            Text("\(count)")
              .font(.system(size: 11, weight: .semibold).monospacedDigit())
              .foregroundStyle(VA.text)
              .padding(.horizontal, 6).padding(.vertical, 2)
              .background(.black.opacity(0.55), in: Capsule())
              .padding(6)
          }
          .clipShape(RoundedRectangle(cornerRadius: 12))
          .contentShape(RoundedRectangle(cornerRadius: 12))
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Folder \(name), \(count) \(count == 1 ? "item" : "items")")
      .accessibilityIdentifier("mediaFolder.\(name)")

      Menu {
        Button("Open Folder", systemImage: "folder") { withAnimation(.snappy) { selectedMediaFolder = name } }
        Button("Rename…", systemImage: "pencil") {
          renameMediaFolderDraft = name
          renamingMediaFolder = name
        }
        Divider()
        Button("Delete Folder", systemImage: "trash", role: .destructive) { deleteMediaFolder(name) }
      } label: {
        Image(systemName: "ellipsis").font(.system(size: 14, weight: .bold))
          .foregroundStyle(.white).frame(width: 32, height: 32)
          .background(.black.opacity(0.65), in: Circle()).padding(4)
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Options for folder \(name)")
    }
    .animation(.easeOut(duration: 0.12), value: targeted)
    .dropDestination(for: String.self) { items, _ in
      dropClipsOntoMediaFolder(items, folderName: name)
    } isTargeted: { isOver in
      if isOver { clipDropTargetedFolders.insert(name) } else { clipDropTargetedFolders.remove(name) }
    }
    .mediaDrop(isTargeted: Binding(
      get: { fileDropTargetedFolders.contains(name) },
      set: { isOver in
        if isOver { fileDropTargetedFolders.insert(name) } else { fileDropTargetedFolders.remove(name) }
      }
    )) { urls in
      Task { await add(.files(urls), to: name) }
    }
    .contextMenu {
      Button("Open Folder", systemImage: "folder") { withAnimation(.snappy) { selectedMediaFolder = name } }
      Button("Rename…", systemImage: "pencil") {
        renameMediaFolderDraft = name
        renamingMediaFolder = name
      }
      Divider()
      Button("Delete Folder", systemImage: "trash", role: .destructive) { deleteMediaFolder(name) }
    }
  }

  private var mediaGrid: some View {
    let folders = mediaFolderNames
    let showFoldersAtRoot = selectedMediaFolder == nil && !folders.isEmpty
    let typedClips = mediaFilter.clips(in: store.userClips)
    return VStack(alignment: .leading, spacing: 14) {
      mediaTypeBar
      mediaFolderBreadcrumb
      if selectedMediaFolder != nil, shownClips.isEmpty, store.importing == 0 {
        Text(mediaFilter == .all ? "This folder is empty." : "Nothing in \(mediaFilter.rawValue) in this folder.")
          .font(.subheadline).foregroundStyle(VA.dim)
          .frame(maxWidth: .infinity).padding(.vertical, 12)
      } else if mediaFilter != .all, shownClips.isEmpty, !showFoldersAtRoot, store.importing == 0 {
        Text("Nothing in \(mediaFilter.rawValue).")
          .font(.subheadline).foregroundStyle(VA.dim)
          .frame(maxWidth: .infinity).padding(.vertical, 28)
      }
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 10)], spacing: 10) {
        // the + leads the grid, so adding more never means scrolling past everything already here
        AddMediaMenu(choose: { source = $0 }) {
          RoundedRectangle(cornerRadius: 12).strokeBorder(VA.ink.opacity(0.25), style: StrokeStyle(lineWidth: 1.5, dash: [5]))
            .aspectRatio(9.0 / 16, contentMode: .fit)
            .overlay { Image(systemName: "plus").font(.title2).foregroundStyle(VA.text.opacity(0.8)) }
        }
        .accessibilityLabel("Add media")
        if showFoldersAtRoot {
          ForEach(folders, id: \.self) { name in
            mediaFolderCard(name: name, count: typedClips.filter { mediaFolders[$0.id] == name }.count)
          }
        }
        ForEach(shownClips) { c in
          ZStack(alignment: .topTrailing) {
          Button { playing = c.file } label: {
            Color.clear.aspectRatio(9.0 / 16, contentMode: .fit)
              .overlay { MediaThumb(url: c.file) }
              .overlay(alignment: .bottomLeading) {
                HStack(spacing: 4) {
                  if case .analyzing = c.status { ProgressView().scaleEffect(0.6).tint(VA.text) }
                  if case .failed = c.status { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                  if c.kind == .photo { Image(systemName: "photo") }
                  else if let d = store.analysis(for: c.id)?.duration { Text(MediaLength.time(d)) }
                }
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(VA.text).padding(6).shadow(radius: 2)
              }
              .overlay(alignment: .topLeading) {
                if store.settings.inspiration.contains(where: { $0.id == c.id }) {
                  Text("Inspiration").font(.caption2.weight(.semibold)).foregroundStyle(.white)
                    .padding(4).background(.black.opacity(0.65), in: Capsule()).padding(4)
                }
              }
              .clipShape(RoundedRectangle(cornerRadius: 12))
              .contentShape(RoundedRectangle(cornerRadius: 12))
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("clipTile.\(c.id)")
          Menu {
            if let made = store.remade[c.id] {
              // a remade copy: which of the two the video uses
              if store.swaps[made.from] == c.id {
                Button { try? store.use(nil, for: made.from) } label: { Label("Use the original instead", systemImage: "arrow.uturn.backward") }
              } else {
                Button { try? store.use(c.id, for: made.from) } label: { Label("Use this in the video", systemImage: "arrow.triangle.swap") }
              }
            } else {
              if Skill.removeBackground.offers(c) {
                Button { backgroundSelection = ClipSelection(clips: [c.id]) } label: {
                  Label(Skill.removeBackground.applied(c.id, in: store) ? "Edit background" : "Remove background", systemImage: "person.crop.rectangle")
                }
              }
              if Skill.voiceEnhance.offers(c) {
                Button { voiceSelection = ClipSelection(clips: [c.id]) } label: {
                  Label(Skill.voiceEnhance.applied(c.id, in: store) ? "Edit voice" : "Enhance voice", systemImage: "waveform")
                }
              }
            }
            Button { playing = c.file } label: { Label(store.remade[c.id] == nil ? "View original" : "View", systemImage: "play") }
            if store.analysis(for: c.id) != nil {
              Button { inspecting = c } label: { Label("View analysis", systemImage: "waveform.and.magnifyingglass") }
                .accessibilityIdentifier("clipAnalysis.\(c.id)")
            }
            Button { download(c) } label: { Label("Download", systemImage: "square.and.arrow.down") }
              .accessibilityIdentifier("clipDownload.\(c.id)")
            Divider()
            Button { createMediaFolder(withClipID: c.id) } label: { Label("New Folder with Item", systemImage: "folder.badge.plus") }
            let targetFolders = folders.filter { $0 != mediaFolders[c.id] }
            if !targetFolders.isEmpty {
              Menu("Move to Folder") {
                ForEach(targetFolders, id: \.self) { folderName in
                  Button(folderName) { moveClip(c.id, toMediaFolder: folderName) }
                }
              }
            }
            if mediaFolders[c.id] != nil {
              Button { removeClipFromMediaFolder(c.id) } label: { Label("Remove from Folder", systemImage: "folder.badge.minus") }
            }
            Divider()
            Button(role: .destructive) { removingMedia = c } label: { Label("Remove from project", systemImage: "trash") }
              .accessibilityIdentifier("clipRemove.\(c.id)")
          } label: {
            Image(systemName: "ellipsis").font(.system(size: 14, weight: .bold))
              .foregroundStyle(.white).frame(width: 32, height: 32)
              .background(.black.opacity(0.65), in: Circle()).padding(4)
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Options for \(c.id)")
          .accessibilityIdentifier("clipOptions.\(c.id)")
          }
          .draggable("va-clip:\(c.id)")
          // what's applied to the clip: tap a badge to change it
          .overlay(alignment: .topLeading) {
            if let made = store.remade[c.id] {
              Text(store.swaps[made.from] == c.id ? "Remade · in use" : "Remade")
                .font(.system(size: 9, weight: .semibold)).foregroundStyle(.black)
                .padding(4).background(VA.gold, in: Capsule()).padding(4)
                .accessibilityIdentifier("clipRemade.\(c.id)")
            }
          }
          .overlay(alignment: .bottomTrailing) {
            // the skills in what the video uses for this clip; on a copy, the skill that made it. Tap to change it.
            let original = store.remade[c.id]?.from ?? c.id
            HStack(spacing: 4) {
              if store.remade[c.id]?.skill == Skill.removeBackground.rawValue
                  || (store.remade[c.id] == nil && Skill.removeBackground.applied(c.id, in: store)) {
                skillBadge(.removeBackground) { backgroundSelection = ClipSelection(clips: [original]) }
                  .accessibilityLabel("Background changed").accessibilityIdentifier("clipBackground.\(c.id)")
              }
              if store.remade[c.id]?.skill == Skill.voiceEnhance.rawValue
                  || (store.remade[c.id] == nil && Skill.voiceEnhance.applied(c.id, in: store)) {
                skillBadge(.voiceEnhance) { voiceSelection = ClipSelection(clips: [original]) }
                  .accessibilityLabel("Voice enhanced").accessibilityIdentifier("clipVoice.\(c.id)")
              }
            }
            .padding(4)
          }
        }
        ForEach(0..<store.importing, id: \.self) { _ in
          RoundedRectangle(cornerRadius: 12).fill(VA.card).aspectRatio(9.0 / 16, contentMode: .fit).overlay { ProgressView().tint(VA.text) }
        }
      }
    }
  }

  private var renderedList: some View {
    VStack(alignment: .leading, spacing: 12) {
      if shownVersions.isEmpty {
        let busy = exporter.progress(for: store.name) != nil || exporter.isWaitingForCutout(store.name) || CutoutJobs.shared.hasActiveRemoveBGJob(dir: store.dir)
        VStack(spacing: 12) {
          Image(systemName: "play.rectangle.on.rectangle").font(.system(size: 30)).foregroundStyle(VA.dim)
          Text(busy ? "Your first version shows up here when it's done." : "Nothing rendered yet.")
            .font(.subheadline).foregroundStyle(VA.dim).multilineTextAlignment(.center)
          if store.hasEdit, !busy {
            Button { Task { await exporter.renderLatest(store) } } label: {
              Label("Render video", systemImage: "film")
                .font(.subheadline.weight(.semibold)).foregroundStyle(.black)
                .padding(.horizontal, 18).padding(.vertical, 10)
                .background(VA.gold, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("project-render-now")
          }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 40)
      }
      let shown = shownVersions
      ForEach(Array(shown.enumerated()), id: \.element.id) { i, v in
        let n = v.number ?? (shown.count - i)
        // the newest version is the video as it is now: its picture is the cover, and its cover goes to Photos with it
        VersionRow(version: v, number: n, url: exporter.url(of: v, in: store), play: { playing = $0 },
                   editOnTimeline: i == 0 ? { openEditor() } : nil,
                   cover: i == 0 ? cover : nil)
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: Notification.Name.projectsChanged)) { _ in coverChanges += 1 }
  }

  /// What's happening, in order: clips importing → footage being analysed on this device → rendering.
  private var phase: (title: String, detail: String, progress: Double?)? {
    let n = store.clips.count
    let ready = store.clips.filter { if case .done = $0.status { true } else if case .failed = $0.status { true } else { false } }.count
    if store.importing > 0 {
      let summary = EditorTaskCenter.shared.importSummary(for: store.dir)
      if summary.total > 1 {
        let frac = Double(summary.completed) / Double(summary.total)
        return ("Adding your clips", "Importing \(summary.completed) of \(summary.total)", frac)
      }
      return ("Adding your clips", "Copying \(store.importing) from Photos", nil)
    }
    // clips being made ready to edit on this device (two at a time): the first one's step, and how far they all are
    let preparing = store.clips.compactMap { c -> (ImportedClip, String, Double)? in
      guard case .analyzing(let stage, let p) = c.status else { return nil }
      return (c, stage, Stage(rawValue: stage).map { AnalysisRunner.fraction($0, p) } ?? 0)
    }
    if let first = preparing.first {
      let (c, stage, _) = first
      let within = preparing.reduce(0) { $0 + $1.2 }
      return ("Preparing your clips", "\(c.file.lastPathComponent) · \(Self.stepText(stage))\(n > 1 ? " · \(ready) of \(n) ready to edit" : "")",
              (Double(ready) + within) / Double(max(n, 1)))
    }
    if ready < n && AnalysisRunner.shared.isPreparing(store) { return ("Preparing for AI", "Starting · \(ready) of \(n) ready", nil) }
    if let p = exporter.progress(for: store.name) { return ("Rendering your video", "On this Mac", p) }
    if let active = CutoutJobs.shared.activeRemoveBGStatus(dir: store.dir) {
      let title = active.isStroke ? "Following your brush…" : "Finishing cutout…"
      let detail = exporter.isWaitingForCutout(store.name)
        ? "Rendering starts right after"
        : (active.isStroke || active.label == "Removing background…" ? "On this Mac" : active.label)
      return (title, detail, active.progress)
    }
    if exporter.isWaitingForCutout(store.name) { return ("Finishing cutout…", "On this Mac", nil) }
    return nil
  }

  /// Every clip ready to edit, and the AI's readings of them still coming in the background (AnalysisRunner's second
  /// pass): a quiet line while it runs, never holding anything up.
  private var aiReadingLine: AnyView? {
    let n = store.clips.filter { if case .failed = $0.status { false } else { true } }.count
    let left = store.waitingForAI.count
    guard left > 0, n > 0, AnalysisRunner.shared.isReading(store), store.clips.allSatisfy({ if case .queued = $0.status { false } else if case .analyzing = $0.status { false } else { true } }) else { return nil }
    return AnyView(HStack(spacing: 8) {
      ProgressView().scaleEffect(0.6).tint(VA.dim)
      Text("Ready to edit · Getting your clips ready for the AI · \(n - left) of \(n)")
        .font(.caption).foregroundStyle(VA.dim).lineLimit(1).minimumScaleFactor(0.8)
      Spacer(minLength: 0)
    }
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("project-ai-reading"))
  }

  /// A preparation step in plain words.
  static func stepText(_ stage: String) -> String {
    switch stage {
    case "probe", "starting": "Opening the file"
    case "audio": "Reading the sound"
    case "pauses": "Finding pauses"
    case "orientation": "Checking which way is up"
    case "thumbnails": "Making previews"
    case "faces": "Finding faces"
    case "labels": "Reading labels and text"
    case "moments": "Finding the key moments"
    case "transcript": "Transcribing what's said"
    case "proxy": "Making an editing copy"
    default: "Working"
    }
  }

  @ViewBuilder private var statusCard: some View {
    if let phase {
      HStack(spacing: 12) {
        if (exporter.progress(for: store.name) != nil || exporter.isWaitingForCutout(store.name)), let cover {
          CoverPicture(url: cover).frame(width: 36, height: 64).clipShape(RoundedRectangle(cornerRadius: 6))
        } else {
          ProgressView().tint(VA.gold)
        }
        VStack(alignment: .leading, spacing: 3) {
          HStack {
            Text(phase.title).font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
            if let p = phase.progress { Spacer(); Text("\(Int(p * 100))%").font(.footnote.weight(.semibold).monospacedDigit()).foregroundStyle(VA.accent) }
          }
          Text(phase.detail).font(.footnote).foregroundStyle(VA.dim).lineLimit(2)
          if let p = phase.progress { ProgressView(value: min(max(p, 0), 1)).tint(VA.gold).padding(.top, 4) }
        }
        Spacer()
      }
      .padding(14).background(VA.card, in: RoundedRectangle(cornerRadius: 16))
    } else if let why = exporter.renderFailure(store.name) {
      // the newest version couldn't be made (a Save's, Edit Pilot's or the edit's at opening): said here, never left silent
      HStack(spacing: 12) {
        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        VStack(alignment: .leading, spacing: 3) {
          Text("Your latest changes couldn't be made into a video").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
          Text(why).font(.footnote).foregroundStyle(VA.dim).lineLimit(3).textSelection(.enabled)
        }
        Spacer()
        Button("Try again") { Task { await exporter.renderLatest(store) } }.font(.footnote.weight(.semibold)).foregroundStyle(VA.accent)
          .accessibilityIdentifier("project-render-retry")
      }
      .padding(14).background(VA.card, in: RoundedRectangle(cornerRadius: 16))
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("project-render-failed")
    }
  }

}

/// One rendered version: frame, "Version N", length, when; tap plays, the button saves a copy.
struct VersionRow: View {
  let version: RenderVersion
  let number: Int
  let url: URL?
  let play: (URL) -> Void
  var editOnTimeline: (() -> Void)? = nil  // scissors icon on the newest version: opens the edit directly on the timeline
  /// The video's cover, on its newest version: the row's picture, and saved to Photos with the video.
  var cover: URL? = nil
  @State private var photoSave = PhotoSave()

  var body: some View {
    HStack(spacing: 12) {
      Button { if let url { play(url) } } label: {
        Color.clear.frame(width: 64, height: 112)
          .overlay { if let cover { CoverPicture(url: cover) } else if let url { VideoThumb(url: url, at: 1.0) } }
          .overlay { Image(systemName: "play.fill").foregroundStyle(Color.white.opacity(0.9)).shadow(radius: 3) }
          .clipShape(RoundedRectangle(cornerRadius: 10))
      }
      .accessibilityIdentifier("version.play.\(number)")
      // drag a version out (to Finder, the desktop, Messages…) as a video file
      .onDrag {
        guard let url, let p = NSItemProvider(contentsOf: url) else { return NSItemProvider() }
        p.suggestedName = "Version \(number)"
        return p
      }
      VStack(alignment: .leading, spacing: 4) {
        Text("Version \(number)" + (version.label.map { " · \($0)" } ?? "")).font(.headline).foregroundStyle(VA.text).lineLimit(1)
        Text("\(MediaLength.time(version.seconds)) · \(version.created.formatted(.relative(presentation: .named)))")
          .font(.footnote).foregroundStyle(VA.dim)
        if let q = version.quality.flatMap(ProjectStore.Quality.init(rawValue:)), q != .standard { Text(q.title).font(.caption.weight(.semibold)).foregroundStyle(VA.accent) }
        if !version.withGraphics { Text("Without graphics").font(.caption).foregroundStyle(.orange) }
        if let s = version.summary { Text(s).font(.caption).foregroundStyle(VA.text.opacity(0.75)).lineLimit(2) }
      }
      Spacer(minLength: 4)
      VStack(spacing: editOnTimeline != nil ? 6 : 10) {
        if let editOnTimeline {
          Button(action: editOnTimeline) {
            Image(systemName: "scissors").font(.system(size: 14, weight: .semibold)).foregroundStyle(.black)
              .frame(width: 34, height: 34).background(VA.gold, in: Circle())
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Edit on timeline")
          .accessibilityIdentifier("version.editTimeline")
        }
        Button {
          guard let url else { return }
          Task { await photoSave.save(url, cover: cover) }
        } label: {
          Image(systemName: photoSave.saved ? "checkmark" : "square.and.arrow.down").font(.system(size: 15, weight: .semibold)).foregroundStyle(VA.text)
            .frame(width: editOnTimeline != nil ? 34 : 38, height: editOnTimeline != nil ? 34 : 38).background(VA.ink.opacity(0.12), in: Circle())
        }
        .disabled(photoSave.saving || url == nil)
        .accessibilityLabel((photoSave.saving ? "Saving video" : photoSave.saved ? "Saved to Downloads/VidAgent Open" + (photoSave.withCover ? ", with its cover" : "") : "Save video to Downloads"))
        .help("Save a video file in Downloads/VidAgent Open")
        .alert("Couldn’t save video", isPresented: Binding(get: { photoSave.problem != nil }, set: { if !$0 { photoSave.problem = nil } })) {
          Button("OK", role: .cancel) { photoSave.problem = nil }
        } message: { Text(photoSave.problem ?? "Please try again.") }
      }
    }
    .padding(10).background(VA.card, in: RoundedRectangle(cornerRadius: 16))
  }
}

/// A frame from a movie, loaded off the main thread.
struct VideoThumb: View {
  let url: URL
  var at: Double = 0.3
  @State private var image: UIImage?
  var body: some View {
    // the picture fills the space it's given and is cut to it, in size and taps too: filled, a wide picture runs far
    // past a tall tile, and the overflow sat on top of the tiles beside it, opening them and covering their ••• menus
    Rectangle().fill(VA.ink.opacity(0.08))
      .overlay { if let image { Image(uiImage: image).resizable().scaledToFill().allowsHitTesting(false) } }
      .clipped()
      .contentShape(Rectangle())
      .task(id: url) { image = await MediaThumb.image(url, at: at) }
  }
}

/// All media, or one of the four shelves. Matching uses `MediaShelf`, which reads the file.
enum MediaTypeFilter: String, CaseIterable, Identifiable {
  case all = "All"
  case audio = "Audio"
  case video = "Video"
  case photos = "Photos"
  case other = "Other"
  var id: String { rawValue }

  func clips(in clips: [ImportedClip]) -> [ImportedClip] {
    self == .all ? clips : clips.filter { matches(MediaShelf.of($0.file)) }
  }

  func matches(_ shelf: MediaShelf) -> Bool {
    switch self {
    case .all: true
    case .audio: shelf == .audio
    case .video: shelf == .video
    case .photos: shelf == .photo
    case .other: shelf == .other
    }
  }
}

extension URL: @retroactive Identifiable { public var id: String { absoluteString } }

/// The system share sheet for one file (Save to Files, AirDrop, Messages), shown over whatever is on screen.
/// Presented directly: inside a SwiftUI sheet, Close leaves the empty sheet behind.
@MainActor enum ShareSheet {
  /// `done`: the sheet closed, true when it went somewhere (an app took it, it was saved or sent).
  static func present(_ url: URL, items extra: [Any] = [], done: ((Bool) -> Void)? = nil) {
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
    guard var shown = scene?.keyWindow?.rootViewController else { done?(false); return }
    while let next = shown.presentedViewController { shown = next }
    let share = UIActivityViewController(activityItems: [url] + extra, applicationActivities: nil)
    share.completionWithItemsHandler = { _, completed, _, _ in done?(completed) }
    share.popoverPresentationController?.sourceView = shown.view
    share.popoverPresentationController?.sourceRect = CGRect(x: shown.view.bounds.midX, y: shown.view.bounds.midY, width: 0, height: 0)
    shown.present(share, animated: true)
  }
}

private struct ProjectAIEventsModifier: ViewModifier {
  let projectName: String
  let onMediaFoldersChanged: () -> Void
  let onOpenTimeline: () -> Void

  func body(content: Content) -> some View {
    content
      .onReceive(NotificationCenter.default.publisher(for: .mediaFoldersChanged)) { note in
        guard (note.object as? String) == nil || (note.object as? String) == projectName else { return }
        onMediaFoldersChanged()
      }
      .onReceive(NotificationCenter.default.publisher(for: .openTimelineRequest)) { note in
        guard (note.object as? String) == projectName else { return }
        onOpenTimeline()
      }
  }
}

private struct SimpleDesignMenuRequestModifier: ViewModifier {
  let library: ProjectLibrary
  let projectName: String
  @Binding var source: MediaSource?
  @Binding var editingTimeline: Bool
  @Binding var reopenChecked: Bool
  @State private var front = FrontProbe()
  @State private var attachedSceneID: String?

  func body(content: Content) -> some View {
    content
      .background { FrontProbeView(probe: front, onSceneChange: { attachedSceneID = $0 }) }
      .task(id: "\(projectName)#\(attachedSceneID ?? "")") {
        guard !reopenChecked else { return }
        // In multi-window sessions, wait until `FrontProbeView` attaches to its UIWindowScene before consuming per-scene FirstRun launches.
        let sid = attachedSceneID ?? front.sceneID
        if sid == nil && FrontProbe.userSceneIDs().count > 1 { return }
        await Task.yield()
        guard !reopenChecked else { return }
        let resolvedSid = attachedSceneID ?? front.sceneID
        if resolvedSid == nil && FrontProbe.userSceneIDs().count > 1 { return }
        reopenChecked = true
        if FirstRun.takeEditor(projectName, sceneID: resolvedSid) || TimelineEditorHost.wasOpen(projectName) {
          editingTimeline = true
        }
      }
      .task(id: library.windowRequest) {
        guard let req = library.windowRequest else { return }
        await Task.yield()
        guard library.windowRequest == req, front.matchesTargetScene(req.sceneID) else { return }
        if let targetProject = req.project, targetProject != projectName { return }
        library.windowRequest = nil
        guard req.fromSheet || front.front else { return }
        switch req.action {
        case .addMedia: source = .files
        }
      }
  }
}
