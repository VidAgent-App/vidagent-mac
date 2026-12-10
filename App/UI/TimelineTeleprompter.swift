// Audio › Record's teleprompter: a see-through card over the preview with the script (⠿ to drag, × to hide, a pencil to
// edit, settings for its speed and size), toggled by the Teleprompter button. It's just your text. The
// script is the same one the VidAgent camera uses (camera.script), and it scrolls while a voice-over records.
import SwiftUI

struct TeleprompterCard: View {
  /// When recording started, for the scrolling (nil while not recording).
  let recordingStart: Date?
  let hide: () -> Void
  @Binding var run: Run?
  private var scriptStore: TeleprompterScriptStore { .shared }
  private var script: String { scriptStore.currentText }
  private var scriptBinding: Binding<String> {
    Binding(
      get: { scriptStore.currentText },
      set: { scriptStore.setText($0) }
    )
  }
  @AppStorage("camera.prompterSpeed") private var speed = 30.0
  @AppStorage("camera.prompterSize") private var size = 20.0
  @State private var offset = CGSize.zero
  @GestureState private var drag = CGSize.zero
  @State private var editing = false
  @State private var settings = false
  @State private var scriptHeight: CGFloat = 0
  @State private var paused = false
  /// In a take, after the speed has changed: how far the text had scrolled then, and when.
  struct Run { var distance: CGFloat; var since: Date }
  private let placeholder = "Enter or paste your script here"

  var body: some View {
    VStack(spacing: 0) {
      ZStack {
        Image(systemName: "circle.grid.2x2.fill").font(.system(size: 13)).foregroundStyle(.white.opacity(0.75))
          .frame(maxWidth: .infinity)
          .contentShape(Rectangle())
          .gesture(DragGesture().updating($drag) { v, s, _ in s = v.translation }
            .onEnded { v in
              let maxX: CGFloat = 420
              let maxY: CGFloat = 320
              offset.width = min(maxX, max(-maxX, offset.width + v.translation.width))
              offset.height = min(maxY, max(-maxY, offset.height + v.translation.height))
            })
          .accessibilityLabel("Move the teleprompter")
          .accessibilityIdentifier("teleprompter.handle")
        HStack {
          Spacer()
          Button(action: hide) {
            Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).frame(width: 34, height: 34)
              .background(.black.opacity(0.35), in: Circle())
          }
          .accessibilityLabel("Hide the teleprompter")
          .accessibilityIdentifier("teleprompter.hide")
        }
      }
      .padding([.top, .horizontal], 8)
      ZStack(alignment: .topLeading) {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
          .fill(VA.gold.opacity(0.16))
          .overlay(alignment: .leading) { Capsule().fill(VA.gold).frame(width: 3) }
          .frame(height: max(28, size * 1.45))
          .padding(.horizontal, 8)
          .allowsHitTesting(false)
        GeometryReader { box in
          TimelineView(.animation(minimumInterval: 1 / 30, paused: recordingStart == nil || paused)) { ctx in
            Text(script.isEmpty ? placeholder : script)
              .font(.system(size: size, weight: .semibold))
              .foregroundStyle(script.isEmpty ? .white.opacity(0.55) : .white)
              .frame(width: box.size.width, alignment: .leading)
              .fixedSize(horizontal: false, vertical: true)
              .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { scriptHeight = $0 }
              .offset(y: -scroll(at: ctx.date, boxHeight: box.size.height))
          }
          .frame(width: box.size.width, height: box.size.height, alignment: .topLeading)
          .clipped()
        }
        .padding(.horizontal, 14)
      }
      .contentShape(Rectangle())
      .onTapGesture {
        guard recordingStart != nil else { return }
        togglePause()
      }
      .accessibilityElement()
      .accessibilityLabel(script.isEmpty ? placeholder : "Script: \(script)")
      .accessibilityIdentifier("teleprompter.script")
      HStack {
        Button { editing = true } label: {
          Image(systemName: "pencil").font(.system(size: 16, weight: .medium)).foregroundStyle(.white).frame(width: 40, height: 40)
        }
        .accessibilityLabel("Edit the script")
        .accessibilityIdentifier("teleprompter.edit")
        Spacer()
        if recordingStart != nil {
          Text(paused
               ? ("Paused · Click or Space to resume")
               : ("Click or Space to pause"))
            .font(.caption2.weight(.medium)).foregroundStyle(.white.opacity(0.75))
          Spacer()
        }
        Button { settings.toggle() } label: {
          Image(systemName: "gearshape").font(.system(size: 16, weight: .medium)).foregroundStyle(.white).frame(width: 40, height: 40)
        }
        .accessibilityLabel("Teleprompter settings")
        .accessibilityIdentifier("teleprompter.settings")
      }
      .padding(.horizontal, 4)
    }
    .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
    .frame(maxWidth: 680)
    .frame(maxHeight: .infinity, alignment: .top)
    .frame(height: 300)
    .padding(.horizontal, 12)
    .offset(x: min(440, max(-440, offset.width + drag.width)),
            y: min(340, max(-340, offset.height + drag.height)))
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("teleprompter.card")
    .overlay {
      if recordingStart != nil && !editing {
        Button("") { togglePause() }
          .keyboardShortcut(.space, modifiers: [])
          .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
      }
    }
    .onChange(of: speed) { old, _ in speedChanged(from: old) }
    .onChange(of: recordingStart) { _, start in if start == nil { paused = false } }
    .sheet(isPresented: Binding(get: { editing }, set: { if !$0 { editing = false } })) {
      ScriptEditor(script: scriptBinding) { editing = false }
        .frame(minWidth: 480, minHeight: 360)
    }
    .popover(isPresented: $settings) {
      VStack(alignment: .leading, spacing: 12) {
        Text("Speed").font(.subheadline.weight(.semibold))
        Slider(value: $speed, in: 8...120).accessibilityIdentifier("teleprompter.speed")
        Text("Text size").font(.subheadline.weight(.semibold))
        Slider(value: $size, in: 14...40).accessibilityIdentifier("teleprompter.size")
      }
      .padding(16)
      .frame(width: 240)
      .presentationCompactAdaptation(.popover)
    }
  }

  private func togglePause() {
    guard let recordingStart else { return }
    let now = Date()
    if paused {
      let dist = run?.distance ?? 0
      run = Run(distance: dist, since: now)
      paused = false
    } else {
      let r = run ?? Run(distance: 0, since: recordingStart)
      run = Run(distance: r.distance + CGFloat(now.timeIntervalSince(r.since)) * speed, since: now)
      paused = true
    }
  }

  /// How far the text has scrolled by `now`: clamped to script length so it never runs infinitely past the end.
  private func scroll(at now: Date, boxHeight: CGFloat) -> CGFloat {
    guard let recordingStart else { return 0 }
    let r = run ?? Run(distance: 0, since: recordingStart)
    let raw = paused ? r.distance : r.distance + CGFloat(now.timeIntervalSince(r.since)) * speed
    let maxRun = max(0, scriptHeight - boxHeight * 0.4)
    return min(maxRun, max(0, raw))
  }

  /// The speed changed during a take: what's scrolled so far stays where it is.
  private func speedChanged(from old: Double) {
    guard let recordingStart else { return }
    let r = run ?? Run(distance: 0, since: recordingStart), now = Date()
    run = Run(distance: r.distance + CGFloat(now.timeIntervalSince(r.since)) * old, since: now)
  }
}

/// A script in full: ‹, undo, redo, Apply and a count up to 3000 (just the text). For the teleprompter,
/// Text to audio and Add text's ⤢ (which shows a hint while it's empty, Apply grey until there are words).
struct ScriptEditor: View {
  @Binding var script: String
  /// Shown while the page is empty, nil for none.
  var hint: String? = nil
  /// Accessibility identifiers' prefix.
  var ids = "teleprompter"
  let close: () -> Void
  @State private var text = ""
  @State private var discard = false
  @FocusState private var focused: Bool
  @Environment(\.undoManager) private var undo
  private let limit = 3000

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 4) {
        Button { if text == script { close() } else { discard = true } } label: {
          Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold)).foregroundStyle(VA.text).frame(width: 44, height: 44)
        }
        .accessibilityLabel("Back")
        .accessibilityIdentifier("\(ids).editorBack")
        Spacer()
        Button { undo?.undo() } label: { Image(systemName: "arrow.uturn.backward").frame(width: 40, height: 40) }
          .accessibilityLabel("Undo").accessibilityIdentifier("\(ids).undo")
        Button { undo?.redo() } label: { Image(systemName: "arrow.uturn.forward").frame(width: 40, height: 40) }
          .accessibilityLabel("Redo").accessibilityIdentifier("\(ids).redo")
        let empty = hint != nil && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        Button { script = String(text.prefix(limit)); close() } label: {
          Text("Apply").font(.subheadline.weight(.semibold)).foregroundStyle(empty ? VA.dim : .black)
            .padding(.horizontal, 14).padding(.vertical, 7).background(empty ? VA.card : VA.gold, in: RoundedRectangle(cornerRadius: 7))
        }
        .disabled(empty)
        .accessibilityIdentifier("\(ids).apply")
      }
      .foregroundStyle(VA.text).padding(.horizontal, 8)
      TextEditor(text: $text)
        .focused($focused)
        .scrollContentBackground(.hidden)
        .foregroundStyle(VA.text)
        .padding(.horizontal, 10)
        .overlay(alignment: .topLeading) {
          if let hint, text.isEmpty {
            Text(hint).font(.body).foregroundStyle(VA.dim).padding(.horizontal, 15).padding(.top, 8).allowsHitTesting(false)
          }
        }
        .accessibilityIdentifier("\(ids).text")
      Text(verbatim: "\(text.count)/\(limit)").font(.caption.monospacedDigit()).foregroundStyle(text.count > limit ? .red : VA.dim)
        .frame(maxWidth: .infinity, alignment: .trailing).padding(.horizontal, 16).padding(.bottom, 6)
        .accessibilityIdentifier("\(ids).count")
    }
    .background(VA.bg.ignoresSafeArea())
    .preferredColorScheme(.dark)
    .onAppear { text = script; focused = true }
    .alert("Discard changes?", isPresented: $discard) {
      Button("Discard", role: .destructive, action: close)
      Button("Keep editing", role: .cancel) {}
    }
  }
}
