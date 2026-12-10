// Audio › Record: ⊗ Delete and ✓ on top, then Teleprompter, the mic, Enhance voice and Audio effects (Delete and the last
// two grey until there's a take), over "Click, or press and hold, to record". A tap counts 3-2-1 inside the button, as the
// camera's timer does; press and hold records at once, and letting go stops it. A voice-over runs from the playhead while
// the video plays (its sound off, or the microphone would hear it), growing on the lane; stopping puts it on the lane
// where it started (TimelineEditorModel.startRecording, stopRecording). ✓ says "Recording saved" and leaves the take
// selected.
import SwiftUI

struct RecordPanel: View {
  let model: TimelineEditorModel
  /// Done with the panel (`saved`: a take was made).
  let close: (_ saved: Bool) -> Void
  /// Enhance voice for the take (the panel's tools; the take is the selected clip).
  let enhance: () -> Void
  /// Audio effects for the take (the panel's tools; the take is the selected clip).
  let effects: () -> Void
  /// Whether the teleprompter's card is showing, and its toggle.
  var teleprompter = false
  var toggleTeleprompter: () -> Void = {}
  private enum Phase: Equatable { case idle, counting(Int), recording }
  @State private var phase = Phase.idle
  /// A take was made this time the panel was opened (Delete, Enhance voice and Audio effects wake up).
  @State private var hasTake = false
  @State private var level: Float = 0
  @State private var holding = false
  @State private var pressTask: Task<Void, Never>?
  @State private var countdown: Task<Void, Never>?
  private let tick = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()
  private static let teal = Color(red: 0.07, green: 0.76, blue: 0.78)
  private var accent: Color { Self.teal }
  private var recordTint: Color { Self.teal }
  private var takeReady: Bool { hasTake && model.lastTakeClip != nil && phase == .idle }

  var body: some View {
    VStack(spacing: 8) {
      HStack {
        Button { model.deleteTake(); hasTake = false } label: {
          Label("Delete", systemImage: "xmark.circle").font(.footnote.weight(.medium))
            .foregroundStyle(takeReady ? VA.text : VA.dim)
        }
        .buttonStyle(.plain)
        .disabled(!takeReady)
        .accessibilityIdentifier("timeline.recordDelete")
        Spacer()
        Button {
          let stopped = model.stopRecording()
          close(hasTake || stopped)
        } label: {
          Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(VA.text).frame(width: 44, height: 40)
        }
        .accessibilityLabel("Done")
        .accessibilityIdentifier("timeline.recordDone")
      }
      .padding(.horizontal, 12)
      HStack(spacing: 0) {
        tool("Teleprompter", "text.alignleft", on: true, lit: teleprompter) { toggleTeleprompter() }
          .accessibilityIdentifier("timeline.recordTeleprompter")
        mic.frame(width: 110)
        tool("Enhance voice", "wand.and.stars", on: takeReady) { enhance() }
          .accessibilityIdentifier("timeline.recordEnhance")
        tool("Audio effects", "waveform.badge.magnifyingglass", on: takeReady) { effects() }
          .accessibilityIdentifier("timeline.recordEffects")
      }
      Text(phase == .recording ? TimelineEditor.clock(model.recordedSeconds) : "Click, or press and hold, to record")
        .font(.footnote.monospacedDigit()).foregroundStyle(phase == .recording ? VA.text : VA.dim)
        .accessibilityIdentifier("timeline.recordTime")
    }
    .padding(.bottom, 6)
    .frame(maxHeight: .infinity, alignment: .top)
    .background(VA.card)
    .onReceive(tick) { _ in if phase == .recording { level = model.recordLevel() } }
    .onChange(of: model.recordingFrom) { _, from in if from != nil { phase = .recording } }
    .onDisappear {
      pressTask?.cancel(); countdown?.cancel()
      model.stopRecording()
    }
  }

  private func tool(_ title: String, _ icon: String, on: Bool, lit: Bool = false, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      VStack(spacing: 5) {
        Image(systemName: icon).font(.system(size: 18))
        Text(title).font(.caption2).multilineTextAlignment(.center).lineLimit(2).fixedSize(horizontal: false, vertical: true)
      }
      .foregroundStyle(lit ? accent : on ? VA.text : VA.dim).frame(maxWidth: .infinity)
    }
    .buttonStyle(.plain)
    .disabled(!on)
  }

  private var mic: some View {
    ZStack {
      if phase == .idle {
        Circle().fill(recordTint)
        Image(systemName: "mic").font(.system(size: 24, weight: .medium)).foregroundStyle(.white)
      } else if case .counting(let n) = phase {
        Circle().strokeBorder(accent, lineWidth: 3)
        Text("\(n)").font(.system(size: 26, weight: .medium).monospacedDigit()).foregroundStyle(accent)
      } else {
        Circle().strokeBorder(recordTint, lineWidth: 3).scaleEffect(1 + CGFloat(level) * 0.1)
        Image(systemName: "mic").font(.system(size: 24, weight: .medium)).foregroundStyle(recordTint)
      }
    }
    .frame(width: 72, height: 72)
    .contentShape(Circle())
    .gesture(micGesture)
    .accessibilityElement()
    .accessibilityLabel(phase == .recording ? "Stop recording" : phase == .idle ? "Record" : "Stop the countdown")
    .accessibilityAddTraits(.isButton)
    .accessibilityAction { tapped() }
    .accessibilityIdentifier("timeline.recordButton")
  }

  /// A press of the mic: a quick one is a click, one held records until it's let go.
  private var micGesture: some Gesture {
    DragGesture(minimumDistance: 0)
      .onChanged { _ in
        guard pressTask == nil, !holding else { return }
        pressTask = Task {
          try? await Task.sleep(for: .seconds(0.35))
          guard !Task.isCancelled, phase == .idle else { return }
          holding = true
          await model.startRecording()
          if model.recordingFrom == nil { holding = false }
        }
      }
      .onEnded { _ in
        pressTask?.cancel(); pressTask = nil
        if holding { holding = false; stop() } else { tapped() }
      }
  }

  private func tapped() {
    switch phase {
    case .idle:
      phase = .counting(3)
      countdown = Task {
        for n in (1...3).reversed() {
          phase = .counting(n)
          try? await Task.sleep(for: .seconds(1))
          guard !Task.isCancelled else { return }
        }
        phase = .idle
        await model.startRecording()
      }
    case .counting:
      countdown?.cancel()
      phase = .idle
    case .recording:
      stop()
    }
  }

  private func stop() {
    let kept = model.stopRecording()                              // (let go while the prompt was up, or too short: no take)
    phase = .idle
    if kept { hasTake = true }
  }
}
