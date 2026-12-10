// Keeps macOS from slowing VidAgent down while it works on a video (a render, a cut-out being made): an activity that
// holds off App Nap while something is going, and for a short while after.
import AVFoundation
import Foundation
import Observation

@MainActor @Observable
final class WorkActivity {
  static let shared = WorkActivity()

  /// Whether something is being worked on now (set by the app).
  @ObservationIgnored var working: () -> Bool = { false }

  private(set) var busy = false
  @ObservationIgnored private var timer: Timer?
  @ObservationIgnored private var lastBusy = Date.distantPast
  @ObservationIgnored private var activity: NSObjectProtocol?
  static let linger: TimeInterval = 15      // held briefly after the last sign of work

  /// Called once at launch: starts watching.
  func start() {
    guard timer == nil else { return }
    timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
  }

  private func tick() {
    if working() { lastBusy = Date() }
    let shouldBeBusy = Date().timeIntervalSince(lastBusy) < Self.linger
    guard shouldBeBusy != busy else { return }
    busy = shouldBeBusy
    if busy {
      activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Editing and rendering a video")
    } else {
      if let a = activity { ProcessInfo.processInfo.endActivity(a); activity = nil }
      try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
  }
}
