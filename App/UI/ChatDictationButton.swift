// The microphone button and the live recording bar for an AI chat composer (Mac Edit Pilot).
import SwiftUI

enum ChatDictationButtonStyle {
  /// Compact 30pt rounded-square button for Mac Edit Pilot (`MacEditPilotView`).
  case editPilot
}

struct ChatDictationButton: View {
  @Bindable var recorder: ChatDictationRecorder
  var style: ChatDictationButtonStyle = .editPilot
  var disabled: Bool = false
  let onTranscript: @MainActor (String) -> Void

  var body: some View {
    Group {
      switch recorder.phase {
      case .idle, .starting:
        Button {
          recorder.toggle(onTranscript: onTranscript)
        } label: {
          Image(systemName: "mic.fill")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(MacTheme.textPrimary)
            .frame(width: controlSize, height: controlSize)
            .background(MacTheme.controlBg, in: buttonShape)
        }
        .buttonStyle(.plain)
        .disabled(disabled || recorder.phase == .starting)
        .opacity(disabled ? 0.45 : 1)
        .frame(minWidth: minHitTarget, minHeight: minHitTarget)
        .contentShape(Rectangle())
        .help("Dictate with your voice")
        .accessibilityLabel("Speak message")
        .accessibilityIdentifier("chat-dictate")

      case .recording:
        // the live bar sits above or below via ChatDictationNotice, so the text field is never squeezed; this slot
        // shows just the Stop button
        Button {
          recorder.toggle(onTranscript: onTranscript)
        } label: {
          Image(systemName: "stop.fill")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: controlSize, height: controlSize)
            .background(Color.red, in: buttonShape)
        }
        .buttonStyle(.plain)
        .frame(minWidth: minHitTarget, minHeight: minHitTarget)
        .contentShape(Rectangle())
        .help("Stop and transcribe")
        .accessibilityLabel("Stop recording and transcribe")
        .accessibilityIdentifier("chat-dictate-stop")

      case .transcribing:
        HStack(spacing: 5) {
          ProgressView()
            .controlSize(.mini)
            .tint(MacTheme.accent)
        }
        .frame(width: controlSize, height: controlSize)
        .background(MacTheme.controlBg, in: buttonShape)
        .frame(minWidth: minHitTarget, minHeight: minHitTarget)
        .accessibilityLabel("Transcribing voice")
        .accessibilityIdentifier("chat-dictate-transcribing")
      }
    }
    .onChange(of: disabled) { _, isDisabled in
      if isDisabled && recorder.phase != .idle { recorder.cancel() }
    }
    .onDisappear {
      if recorder.phase != .idle { recorder.cancel() }
    }
  }

  private let controlSize: CGFloat = 30

  private var minHitTarget: CGFloat {
    controlSize
  }

  private var buttonShape: RoundedRectangle { RoundedRectangle(cornerRadius: 8) }

  static func formattedClock(_ seconds: TimeInterval) -> String {
    let total = max(0, Int(seconds))
    return String(format: "%d:%02d", total / 60, total % 60)
  }
}

/// Compact inline notice shown for live recording status (in narrow inline composers) or mic/transcription errors.
struct ChatDictationNotice: View {
  @Bindable var recorder: ChatDictationRecorder
  @Environment(\.openURL) private var openURL

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      if recorder.isRecording {
        HStack(spacing: 8) {
          Circle()
            .fill(Color.red)
            .frame(width: 7, height: 7)
          Text("Listening")
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(MacTheme.textPrimary)
            .lineLimit(1)
          HStack(spacing: 2) {
            ForEach(0..<6, id: \.self) { i in
              let pulse = 0.35 + 0.65 * abs(sin(Double(i) * 1.4 + recorder.elapsed * 7))
              let h = 4 + CGFloat(max(0.15, recorder.level)) * 10 * CGFloat(pulse)
              Capsule()
                .fill(Color.red)
                .frame(width: 2.5, height: h)
            }
          }
          .frame(height: 16)
          .accessibilityHidden(true)
          Text(ChatDictationButton.formattedClock(recorder.elapsed))
            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
            .foregroundStyle(MacTheme.textSecondary)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
          Spacer(minLength: 4)
          Button("Cancel") { recorder.cancel() }
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(MacTheme.textSecondary)
            .buttonStyle(.plain)
            .accessibilityIdentifier("chat-dictate-cancel")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.red.opacity(0.35), lineWidth: 1))
      }

      if let message = recorder.errorMessage {
        HStack(spacing: 8) {
          Image(systemName: recorder.permissionDenied ? "mic.slash.fill" : "exclamationmark.triangle.fill")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.orange)
          Text(message)
            .font(.system(size: 10.5))
            .foregroundStyle(MacTheme.textSecondary)
            .lineLimit(2)
          Spacer(minLength: 4)
          if recorder.permissionDenied, let url = ChatDictation.microphoneSettingsURL {
            Button("Open Settings") { openURL(url) }
              .font(.system(size: 10.5, weight: .semibold))
              .foregroundStyle(MacTheme.accent)
              .buttonStyle(.plain)
          }
          if recorder.permissionDenied {
            Button { recorder.dismissError() } label: {
              Image(systemName: "xmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(MacTheme.textMuted)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss")
          }
        }
        .padding(.horizontal, 4)
      }
    }
  }
}
