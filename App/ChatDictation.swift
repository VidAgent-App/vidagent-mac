// Voice-to-text for Edit Pilot's composer. Records mono AAC audio (.m4a) and writes it down on
// this device with `VideoAgentCore.Transcriber`. Temporary audio files are always deleted.
import Foundation
import AVFoundation
import Observation
import UIKit
import VideoAgentCore

extension Notification.Name {
  static let chatDictationDidStart = Notification.Name("vidagent.chatDictationDidStart")
}

/// Pure helpers for chat voice dictation, separated for unit testing.
enum ChatDictation {
  static let maxDuration: TimeInterval = 120
  static let minDuration: TimeInterval = 0.25

  /// Appends spoken text into an existing chat draft with clean spacing.
  static func append(_ spoken: String, to existing: String) -> String {
    let trimmed = spoken.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return existing }
    guard !existing.isEmpty else { return trimmed }
    if existing.last?.isWhitespace == true { return existing + trimmed }
    return existing + " " + trimmed
  }

  /// Opens the platform-appropriate Microphone privacy settings screen.
  static var microphoneSettingsURL: URL? {
    return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
  }

  static var microphonePermissionMessage: String {
    return "Turn on Microphone in System Settings › Privacy & Security › Microphone."
  }
}

/// Stateful voice recorder + transcriber attached to any AI chat composer.
@MainActor @Observable
final class ChatDictationRecorder {
  enum Phase: Equatable { case idle, starting, recording, transcribing }

  private(set) var phase: Phase = .idle
  private(set) var elapsed: TimeInterval = 0
  private(set) var level: Float = 0
  var errorMessage: String? = nil
  var permissionDenied = false

  @ObservationIgnored private var recorder: AVAudioRecorder?
  @ObservationIgnored private var recordingURL: URL?
  @ObservationIgnored private var startTask: Task<Void, Never>?
  @ObservationIgnored private var meterTask: Task<Void, Never>?
  @ObservationIgnored private var transcribeTask: Task<Void, Never>?
  @ObservationIgnored private var errorDismissTask: Task<Void, Never>?
  @ObservationIgnored private var activeCallback: (@MainActor (String) -> Void)?
  @ObservationIgnored private var savedAudioSession: (AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions)?
  @ObservationIgnored private var observers: [NSObjectProtocol] = []

  var isRecording: Bool { phase == .recording }
  var isTranscribing: Bool { phase == .transcribing }

  /// Starts recording, or stops and transcribes if recording.
  func toggle(onTranscript: @escaping @MainActor (String) -> Void) {
    clearError()
    switch phase {
    case .idle:
      beginRecording(onTranscript: onTranscript)
    case .recording:
      finishAndTranscribe()
    case .starting, .transcribing:
      break
    }
  }

  /// Cancels starting, active recording, or in-flight transcription and deletes any temporary audio file.
  func cancel() {
    startTask?.cancel()
    startTask = nil
    meterTask?.cancel()
    meterTask = nil
    transcribeTask?.cancel()
    transcribeTask = nil
    removeSessionObservers()
    recorder?.stop()
    recorder = nil
    restoreAudioSession()
    if let url = recordingURL {
      try? FileManager.default.removeItem(at: url)
      recordingURL = nil
    }
    activeCallback = nil
    elapsed = 0
    level = 0
    phase = .idle
  }

  func dismissError() {
    clearError()
    permissionDenied = false
  }

  private func beginRecording(onTranscript: @escaping @MainActor (String) -> Void) {
    guard phase == .idle else { return }
    NotificationCenter.default.post(name: .chatDictationDidStart, object: nil)
    phase = .starting
    activeCallback = onTranscript

    startTask = Task { [weak self] in
      let allowed = await AVAudioApplication.requestRecordPermission()
      guard let self, !Task.isCancelled, self.phase == .starting else { return }
      guard allowed else {
        self.phase = .idle
        self.activeCallback = nil
        self.permissionDenied = true
        self.showError(ChatDictation.microphonePermissionMessage, autoDismiss: false)
        return
      }
      self.permissionDenied = false
      self.configureAudioSession()

      let url = FileManager.default.temporaryDirectory.appendingPathComponent("chat-dictate-\(UUID().uuidString).m4a")
      let settings: [String: Any] = [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVSampleRateKey: 48_000,
        AVNumberOfChannelsKey: 1,
        AVEncoderBitRateKey: 64_000,
      ]
      guard let rec = try? AVAudioRecorder(url: url, settings: settings) else {
        try? FileManager.default.removeItem(at: url)
        self.restoreAudioSession()
        self.phase = .idle
        self.activeCallback = nil
        self.showError("Couldn't start the microphone. Try again.")
        return
      }
      rec.isMeteringEnabled = true
      guard rec.record() else {
        try? FileManager.default.removeItem(at: url)
        self.restoreAudioSession()
        self.phase = .idle
        self.activeCallback = nil
        self.showError("Couldn't start the microphone. Try again.")
        return
      }

      self.recorder = rec
      self.recordingURL = url
      self.elapsed = 0
      self.level = 0
      self.phase = .recording
      self.installSessionObservers()

      self.meterTask?.cancel()
      self.meterTask = Task { [weak self] in
        while !Task.isCancelled {
          try? await Task.sleep(for: .milliseconds(50))
          guard let self, !Task.isCancelled, self.phase == .recording, let r = self.recorder else { break }
          if !r.isRecording {
            self.finishAndTranscribe()
            break
          }
          r.updateMeters()
          self.level = max(0, min(1, (r.averagePower(forChannel: 0) + 50) / 50))
          self.elapsed = r.currentTime
          if self.elapsed >= ChatDictation.maxDuration {
            self.finishAndTranscribe()
            break
          }
        }
      }
    }
  }

  private func finishAndTranscribe() {
    guard phase == .recording else { return }
    meterTask?.cancel()
    meterTask = nil
    removeSessionObservers()
    let duration = max(elapsed, recorder?.currentTime ?? 0)
    recorder?.stop()
    recorder = nil
    restoreAudioSession()
    elapsed = 0
    level = 0

    guard let url = recordingURL else {
      phase = .idle
      activeCallback = nil
      return
    }
    recordingURL = nil

    guard duration >= ChatDictation.minDuration else {
      try? FileManager.default.removeItem(at: url)
      phase = .idle
      activeCallback = nil
      return
    }

    let callback = activeCallback
    activeCallback = nil
    phase = .transcribing

    transcribeTask = Task { [weak self] in
      defer { try? FileManager.default.removeItem(at: url) }
      let result = await Self.transcribeOffMain(fileURL: url)
      guard let self, !Task.isCancelled else { return }
      self.phase = .idle
      switch result {
      case .success(let text):
        if text.isEmpty {
          self.showError("Didn't catch that — try speaking again.")
        } else {
          callback?(text)
        }
      case .failure(let msg):
        self.showError(msg)
      case .cancelled:
        break
      }
    }
  }

  private enum TranscribeOutcome: Sendable {
    case success(String)
    case failure(String)
    case cancelled
  }

  nonisolated private static func transcribeOffMain(fileURL: URL) async -> TranscribeOutcome {
    if Task.isCancelled { return .cancelled }
    if let local = await transcribeOnDevice(fileURL: fileURL) {
      return .success(local)
    }
    return Task.isCancelled ? .cancelled : .failure("Couldn't transcribe on this Mac. Try again.")
  }

  nonisolated private static func transcribeOnDevice(fileURL: URL) async -> String? {
    guard !Task.isCancelled else { return nil }
    do {
      let transcript = try await Transcriber.transcribe(fileURL, locale: .current)
      guard !Task.isCancelled else { return nil }
      return transcript.words.map(\.w).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    } catch {
      return nil
    }
  }

  private func configureAudioSession() {
    let session = AVAudioSession.sharedInstance()
    if savedAudioSession == nil {
      savedAudioSession = (session.category, session.mode, session.categoryOptions)
    }
    try? session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
    try? session.setActive(true)
  }

  private func restoreAudioSession() {
    guard let saved = savedAudioSession else { return }
    savedAudioSession = nil
    let session = AVAudioSession.sharedInstance()
    try? session.setCategory(saved.0, mode: saved.1, options: saved.2)
  }

  private func installSessionObservers() {
    removeSessionObservers()
    let center = NotificationCenter.default
    let onInterrupt = center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
      let rawType = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) ?? 0
      if AVAudioSession.InterruptionType(rawValue: rawType) == .began {
        Task { @MainActor in self?.handleRecordingInterrupted() }
      }
    }
    let onResign = center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
      Task { @MainActor in self?.handleRecordingInterrupted() }
    }
    observers = [onInterrupt, onResign]
  }

  private func removeSessionObservers() {
    let center = NotificationCenter.default
    for obs in observers { center.removeObserver(obs) }
    observers.removeAll()
  }

  private func handleRecordingInterrupted() {
    guard phase == .recording else { return }
    if elapsed >= ChatDictation.minDuration {
      finishAndTranscribe()
    } else {
      cancel()
    }
  }

  private func showError(_ message: String, autoDismiss: Bool = true) {
    errorMessage = message
    errorDismissTask?.cancel()
    errorDismissTask = nil
    guard autoDismiss else { return }
    errorDismissTask = Task { [weak self] in
      try? await Task.sleep(for: .seconds(4))
      guard let self, !Task.isCancelled else { return }
      if self.errorMessage == message { self.errorMessage = nil }
    }
  }

  private func clearError() {
    errorDismissTask?.cancel()
    errorDismissTask = nil
    errorMessage = nil
  }
}
