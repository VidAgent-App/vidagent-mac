// Built-in updates for VidAgent Open (Updater/VAUpdater.swift, Sparkle in an AppKit plug-in):
// loaded from Contents/PlugIns at launch in Release builds; "Check for Updates…" in the app menu and Settings calls it.
// Automatic checks can be turned off in Settings › General & Performance › Updates.
import SwiftUI

enum Updates {
  private static let updater: NSObject? = {
    #if targetEnvironment(macCatalyst) && !DEBUG
    guard let url = Bundle.main.builtInPlugInsURL?.appendingPathComponent("VidAgentUpdater.bundle"),
          let bundle = Bundle(url: url), bundle.load(), let type = bundle.principalClass as? NSObject.Type else { return nil }
    return type.init()
    #else
    return nil
    #endif
  }()

  /// UserDefaults key controlling automatic update checks (default: true).
  static let autoCheckKey = "automaticUpdateChecks"
  /// UserDefaults key opting into the update feed's optional beta channel (read by VAUpdater).
  static let betaKey = "betaUpdates"

  static var automaticChecks: Bool {
    get { UserDefaults.standard.object(forKey: autoCheckKey) as? Bool ?? true }
    set {
      UserDefaults.standard.set(newValue, forKey: autoCheckKey)
      updater?.perform(NSSelectorFromString("setAutomaticChecks:"), with: NSNumber(value: newValue))
    }
  }

  static var available: Bool { updater != nil }

  static func start() {
    guard let updater else { return }
    FirstUpdate.shared.listen()
    updater.perform(NSSelectorFromString("start"))
  }

  static func check() {
    updater?.perform(NSSelectorFromString("checkForUpdates"))
  }

  static func installLater() {
    updater?.perform(NSSelectorFromString("installLater"))
  }
}

/// Progress state for a first-launch update reported by VAUpdater.
@MainActor @Observable final class FirstUpdate {
  static let shared = FirstUpdate()
  enum Stage { case downloading, installing }
  private(set) var stage: Stage?
  private(set) var version = ""

  nonisolated func listen() {
    NotificationCenter.default.addObserver(forName: Notification.Name("VAUpdaterStateChanged"), object: nil, queue: .main) { note in
      let state = note.userInfo?["state"] as? String, version = note.userInfo?["version"] as? String
      MainActor.assumeIsolated {
        let me = FirstUpdate.shared
        if let version { me.version = version }
        me.stage = state == "downloading" ? .downloading : state == "installing" ? .installing : nil
      }
    }
  }

  func later() {
    stage = nil
    Updates.installLater()
  }
}

/// Shown over the window while an initial update downloads and installs.
struct UpdateCover: View {
  private var update: FirstUpdate { .shared }

  var body: some View {
    if let stage = update.stage {
      ZStack {
        VA.bg.ignoresSafeArea()
        VStack(spacing: 14) {
          let appName = EditorHostRuntime.config.appDisplayName
          ProgressView().controlSize(.large)
          Text(stage == .installing ? "Reopening \(appName)" : "Getting the latest version")
            .font(.title2.weight(.semibold)).foregroundStyle(VA.text)
          Text(stage == .installing
               ? "The update is going in. \(appName) reopens by itself in a moment."
               : "\(appName) \(update.version) is downloading. It reopens by itself when it's ready, usually in a minute or two.")
            .font(.body).foregroundStyle(VA.dim).multilineTextAlignment(.center).frame(maxWidth: 420)
          if stage == .downloading {
            Button("Not now") { update.later() }
              .buttonStyle(.bordered).padding(.top, 6)
              .accessibilityIdentifier("updateCoverNotNow")
            Text("It installs when you quit \(appName) instead.")
              .font(.footnote).foregroundStyle(VA.dim)
          }
        }
        .padding(32)
      }
      .transition(.opacity)
      .accessibilityAddTraits(.isModal)
    }
  }
}
