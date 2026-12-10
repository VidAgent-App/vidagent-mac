
import SwiftUI

#if !targetEnvironment(macCatalyst)
#error("VidAgent Open is a Mac app, built with Mac Catalyst. It has no iPhone or iPad interface: build it for My Mac (Mac Catalyst).")
#endif

@main
struct VidAgentApp: App {
  @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
  @State private var library = ProjectLibrary()

  init() {
    StandaloneHost.install()
    AppFolders.install()
    CaptionStyle.registerFonts()
    FontDownloads.installTextFonts()
    MyLooks.load()
    EdgeTAMModels.configure()
    EdgeMatteModels.configure()
  }

  static let mainWindow = EditorHostRuntime.mainWindowID

  var body: some Scene {
    WindowGroup(id: Self.mainWindow) {
      RootView()
        .environment(library)
        .environment(library.current)
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
    }
    .commands { MacCommands(library: library) }
    WindowGroup(MacSettingsWindow.windowTitle, id: MacSettingsWindow.id) {
      MacSettingsWindow()
        .environment(library)
    }
    .defaultSize(width: 840, height: 620)
    WindowGroup(MacAIEditWindow.windowTitle, id: MacAIEditWindow.id) {
      MacAIEditWindow()
    }
    .defaultSize(width: 420, height: 720)
    WindowGroup(id: RenderHost.id) { RenderHostView() }
  }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
  func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
  ) -> Bool {
    Updates.start()
    return true
  }

}
