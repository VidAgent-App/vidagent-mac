// Standalone open-source host for VidAgent Open.
// Custom distributions exclude this file and install their own EditorHost implementation at app startup.
import Foundation

@MainActor
final class StandaloneHost: EditorHost {
  static func install() {
    EditorHostRuntime.configure { cfg in
      cfg.appDisplayName = "VidAgent Open"
      cfg.projectsFolderName = "VidAgent Open"
      cfg.supportDirectoryOverride = nil
      cfg.supportsBetaUpdates = false
      cfg.supportsRemoteCutout = false
    }
    EditorHostRuntime.shared = StandaloneHost()
  }
}
