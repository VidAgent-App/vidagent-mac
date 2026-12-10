// Built-in updates for VidAgent Open, powered by Sparkle: "Check for Updates…" in the app menu, optional automatic
// checks on launch, and an update prompt when a new version is available. Because Sparkle uses AppKit, it lives in
// this native macOS plug-in bundle and App/Updates.swift loads it at runtime.
//
// The feed address and EdDSA public key are configured in the app's Info.plist (SUFeedURL, SUPublicEDKey).
import AppKit
import Sparkle

@objc(VAUpdater) final class VAUpdater: NSObject, SPUUpdaterDelegate {
  private lazy var controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)

  /// Set once this copy's first check has run its course (no update, an update installed, or one that failed part way).
  private static let firstCheckDoneKey = "updaterFirstCheckDone"
  /// User preference controlling automatic update checks (default: true).
  private static let autoCheckKey = "automaticUpdateChecks"
  /// Posted to update the first-launch progress cover in App/Updates.swift.
  private static let stateChanged = Notification.Name("VAUpdaterStateChanged")

  private var quiet = false
  private var waiting = false
  private var began = false
  private var installing = false

  private var autoChecksEnabled: Bool {
    UserDefaults.standard.object(forKey: Self.autoCheckKey) as? Bool ?? true
  }

  private func say(_ state: String, _ item: SUAppcastItem? = nil) {
    var info = ["state": state]
    if let item { info["version"] = item.displayVersionString }
    NotificationCenter.default.post(name: Self.stateChanged, object: nil, userInfo: info)
  }

  /// Includes the feed's "beta" channel when opted in via the `betaUpdates` preference.
  func allowedChannels(for updater: SPUUpdater) -> Set<String> {
    UserDefaults.standard.bool(forKey: "betaUpdates") ? ["beta"] : []
  }

  /// Starts Sparkle and, when automatic checks are enabled, checks in the background.
  @objc func start() {
    controller.startUpdater()
    let enabled = autoChecksEnabled
    controller.updater.automaticallyChecksForUpdates = enabled
    guard enabled else {
      controller.updater.automaticallyDownloadsUpdates = false
      return
    }
    quiet = !UserDefaults.standard.bool(forKey: Self.firstCheckDoneKey)
    waiting = quiet
    controller.updater.automaticallyDownloadsUpdates = quiet
    controller.updater.checkForUpdatesInBackground()
  }

  /// Applies a change to the automatic-checks setting from Settings.
  @objc func setAutomaticChecks(_ enabled: NSNumber) {
    let on = enabled.boolValue
    controller.updater.automaticallyChecksForUpdates = on
    if !on {
      controller.updater.automaticallyDownloadsUpdates = false
      quiet = false
      waiting = false
      say("idle")
    }
  }

  /// Defers installation of a downloaded first-launch update until the app quits.
  @objc func installLater() {
    waiting = false
    say("idle")
  }

  func updater(_ updater: SPUUpdater, willDownloadUpdate item: SUAppcastItem, with request: NSMutableURLRequest) {
    guard quiet else { return }
    began = true
    if waiting { say("downloading", item) }
  }

  func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
    UserDefaults.standard.set(true, forKey: Self.firstCheckDoneKey)
    guard quiet, waiting else { return false }
    installing = true
    say("installing", item)
    immediateInstallHandler()
    return true
  }

  func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
    guard quiet else { return }
    let none = (error as NSError?).map { $0.domain == SUSparkleErrorDomain && $0.code == Int(SUError.noUpdateError.rawValue) } ?? true
    if none || began { UserDefaults.standard.set(true, forKey: Self.firstCheckDoneKey) }
    updater.automaticallyDownloadsUpdates = false
    if !installing || error != nil { installing = false; say("idle") }
  }

  /// Runs an interactive update check ("Check for Updates…").
  @objc func checkForUpdates() { controller.checkForUpdates(nil) }

  /// Whether a check can start right now.
  @objc var canCheckForUpdates: Bool { controller.updater.canCheckForUpdates }
}
