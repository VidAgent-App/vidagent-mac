// The app's root: the home screen (every video) or the open video, in one window with a sidebar beside the page
// (MacSplit).
import SwiftUI

struct RootView: View {
  @Environment(ProjectLibrary.self) private var library
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.openWindow) private var openWindow
  /// Debug builds: -uiPreview is the UI checks' launch (made-up footage).
  #if DEBUG
  static let uiPreview = ProcessInfo.processInfo.arguments.contains("-uiPreview")
  #else
  static let uiPreview = false
  #endif

  var body: some View {
    main
      .task { if !Self.uiPreview, FontDownloads.catalog != nil { FontDownloads.shared.start() } }   // the catalogue's fonts, quietly, picked up again each launch
      .macControls()
      .overlay {
        ZStack {
          if let hostOverlay = EditorHostRuntime.shared.rootOverlay(library: library) {
            hostOverlay
          }
          UpdateCover()
        }
      }
      .onAppear(perform: shapeMacWindow)
  }

  /// Mac: the window opens wide (sidebar and video side by side) the first time (macOS remembers it after that), can
  /// be resized down to MacLayout.minimumWindow, and has a plain title bar with no title text.
  private func shapeMacWindow() {
    RenderHost.registerMainWindowOpener { openWindow(id: EditorHostRuntime.mainWindowID) }
    Task { @MainActor in                                       // the render window (RenderHost), unless it came back with the app
      try? await Task.sleep(for: .milliseconds(1200))
      RenderHost.openIfNeeded { openWindow(id: RenderHost.id) }
    }
    Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(400))          // the window has to be on screen to be resized
      guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
        .first(where: { $0.title != RenderHost.title && $0.windows.contains { $0 !== RenderHost.window } }) else { return }
      scene.sizeRestrictions?.minimumSize = MacLayout.minimumWindow(screenHeight: scene.screen.bounds.height, screenWidth: scene.screen.bounds.width)
      scene.titlebar?.titleVisibility = .hidden
      scene.titlebar?.toolbar = nil
      let key = "macWindowShaped.v5"
      #if DEBUG
      let forceWide = ProcessInfo.processInfo.arguments.contains("-projectsRoot")
      #else
      let forceWide = false
      #endif
      if !forceWide {
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
      }
      let screen = scene.screen.bounds.size                  // Mac points (Optimize for Mac: no iPad scaling)
      let h = min(860, screen.height - 120), w = min(1280, screen.width - 120)
      scene.requestGeometryUpdate(.Mac(systemFrame: CGRect(x: (screen.width - w) / 2, y: 40, width: w, height: h))) { _ in
        if !forceWide { UserDefaults.standard.set(false, forKey: key) }          // try again next launch
      }
    }
  }

  /// Explore › Caption styles: a caption look onto a video, or a new one. Returns the actual destination project ID on success.
  /// In multi-window sessions, stays strictly scoped to the initiating window without changing `library.current` or `library.atHome`.
  @discardableResult
  private func applyCaptions(_ style: CaptionStyle, _ name: String?) -> String? {
    let multiWindow = FrontProbe.userSceneIDs().count > 1
    let dest: String
    if let name {
      guard library.prepareProjectForOpen(name) else { return nil }
      if !multiWindow {
        library.open(name)
        guard library.current.name == name else { return nil }
      }
      dest = name
    } else {
      guard let created = (multiWindow ? library.createProjectForScene() : library.newProject()) else { return nil }
      dest = created
    }
    let store = library.store(dest)
    store.settings.wordCaptions = true
    store.settings.pickCaptionStyle(style.id)
    store.saveMeta()
    if !multiWindow { library.atHome = false }
    return dest
  }

  @State private var pendingLibraryRefresh = false
  @State private var mainFront = FrontProbe()
  @State private var localCompactOverride: SceneLocalOverride?
  @State private var compactProjectName: String?
  @State private var sceneHomePage: MacHome = .projects
  private var isMultiWindow: Bool { FrontProbe.userSceneIDs().count > 1 }
  /// The page has nothing over it any more: a refresh of the list that waited for that happens now.
  private func pageCovered(_ covered: Bool) {
    guard !covered, pendingLibraryRefresh else { return }
    pendingLibraryRefresh = false
    library.refresh()
  }
  @State private var pageIsCovered = false

  private var mainStage: some View {
    ZStack {
      VA.bg.ignoresSafeArea(.container)
      MacSplit(library: library, newVideo: {
        let multiWindow = FrontProbe.userSceneIDs().count > 1
        guard let created = (multiWindow ? library.createProjectForScene() : library.newProject()) else { return nil }
        if !multiWindow { library.atHome = false }
        return created
      },
               applyCaptions: applyCaptions,
               localOverride: $localCompactOverride, localProjectName: $compactProjectName,
               page: $sceneHomePage)
    }
    .background { FrontProbeView(probe: mainFront) }
    .onChange(of: library.opened) { _, _ in
      compactProjectName = nil
      localCompactOverride = nil
      sceneHomePage = .projects
    }
    .onChange(of: library.current.name) { _, _ in
      if !isMultiWindow, localCompactOverride == .explore { localCompactOverride = nil }
    }
    .onPreferenceChange(PageCovered.self) { covered in
      MainActor.assumeIsolated { pageIsCovered = covered; pageCovered(covered) }
    }
    .animation(nil, value: library.atHome)
    .onChange(of: library.current.updated) { _, _ in
      if pageIsCovered { pendingLibraryRefresh = true } else { library.refresh() }
    }
    .onReceive(NotificationCenter.default.publisher(for: .projectsChanged)) { _ in library.refresh() }   // an AI made one
    .onChange(of: Exporter.shared.versions) { _, _ in library.refresh() }
    .onAppear {
      Appearance.apply()
      if !EditorHostRuntime.shared.isMenuLocked {
        LocalConnection.shared.startIfEnabled()
        LocalConnector.shared.startLibraryBridgeIfNeeded()
      }
      library.refresh()
    }
    .background(VA.bg.ignoresSafeArea())
  }


  /// Home (every video) or the open video's page.
  var main: some View {
    mainStage
    .onChange(of: scenePhase) { _, p in
      if p == .active {
        Task { await Exporter.shared.appBecameActive(library.current) }
      }
      if p == .background { library.refresh() }
    }
    #if DEBUG
    .overlay(alignment: .topLeading) { RenderInfoProbe() }   // UI tests (-uiTestRenderInfo): the newest render's size and rate
    #endif
    .task { await library.startup.run { await startSession() } }
  }


  /// App-wide startup belongs to the library, not each restored SwiftUI window.
  private func startSession() async {
    WorkActivity.shared.working = { Exporter.shared.progress != nil || Exporter.shared.hasCutoutWaitProjects }
    WorkActivity.shared.start()
    let store = library.current
    #if DEBUG
    let args = ProcessInfo.processInfo.arguments
    if let i = args.firstIndex(of: "-quality"), i + 1 < args.count, ProjectStore.Quality(rawValue: args[i + 1]) != nil {   // test: render quality
      store.settings.quality = args[i + 1]; store.settings.qualityPicked = true; store.settings.qualityAutoMatched = nil; store.saveMeta()
    }
    // tests: the export settings' frame rate and bitrate ("-" for unset)
    for (flag, path) in [("-exportFPS", \ProjectStore.VideoSettings.exportFPS), ("-exportMbps", \ProjectStore.VideoSettings.exportMbps)] {
      if let i = args.firstIndex(of: flag), i + 1 < args.count { store.settings[keyPath: path] = Int(args[i + 1]); store.saveMeta() }
    }
    // tests: the export settings' HDR switch ("on" or "off")
    if let i = args.firstIndex(of: "-exportHDR"), i + 1 < args.count {
      store.settings.exportHDR = args[i + 1] == "on" ? true : (args[i + 1] == "off" ? false : nil)
      store.saveMeta()
    }
    #endif
    Exporter.shared.loadVersions(store)
    // Opening the app starts no render: only a save, an AI's edit, or a fresh UI-test fixture does.
    #if DEBUG
    if ProjectLibrary.uiTestLibraryID != nil, store.hasEdit, Exporter.shared.versions.isEmpty {
      Task { await Exporter.shared.renderLatest(store) }
    }
    if args.contains("-project") { library.atHome = false }   // test runs open the video
    if args.contains("-newVideo") { library.newProject(); library.atHome = false }
    if ProjectLibrary.uiTestLibraryID != nil, args.contains("-uiTestSeedMedia") {
      let original = ProjectLibrary.root.appendingPathComponent("test-original.png")
      if !FileManager.default.fileExists(atPath: original.path) {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 80, height: 80)).image { ctx in
          UIColor.systemBlue.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 80, height: 80))
        }
        try? image.pngData()?.write(to: original)
        library.newProject(); library.current.title = "Media removal check"
        _ = library.current.importFile(original)
      }
      library.atHome = false
    }
    // -importFiles <path,path…> [-title <name>] makes a new video with those files.
    if let i = args.firstIndex(of: "-importFiles"), i + 1 < args.count {
      library.newProject(); library.atHome = false
      if let j = args.firstIndex(of: "-title"), j + 1 < args.count { library.current.title = args[j + 1]; library.current.saveMeta() }
      for p in args[i + 1].split(separator: ",") { _ = library.current.importFile(URL(fileURLWithPath: (String(p) as NSString).expandingTildeInPath)) }
    }
    #endif
  }
}

#if DEBUG
#endif
