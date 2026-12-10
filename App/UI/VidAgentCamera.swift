// The VidAgent camera: a full-screen creator camera, opened from the editor's Browser (Record Camera…). A 9:16
// preview with a rail on the left (music, background, timer, zoom, teleprompter, filters), flash, ring light,
// record, flip and quality along the bottom, and the takes in a strip underneath. → adds every take to the
// project's media, in order. The capture is CameraEngine (VidAgentCameraEngine.swift); the choices are in
// VidAgentCameraSettings.swift.
import SwiftUI
import AVFoundation
import AVKit
import PhotosUI
import UniformTypeIdentifiers
import VideoAgentCore

/// The teleprompter's script, shared between the camera and Audio › Record and kept on this device.
@MainActor @Observable
final class TeleprompterScriptStore {
  static let shared = TeleprompterScriptStore()
  private(set) var text: String

  private init() {
    text = UserDefaults.standard.string(forKey: VidAgentCameraView.scriptKey) ?? ""
  }

  var currentText: String { text }

  func setText(_ newText: String) {
    text = newText
    UserDefaults.standard.set(newText, forKey: VidAgentCameraView.scriptKey)
  }
}

struct VidAgentCameraView: View {
  /// The takes, oldest first (files in tmp), or none when closed without them.
  let done: ([URL]) -> Void

  @StateObject private var engine = CameraEngine(position: UserDefaults.standard.string(forKey: "camera.position") == "back" ? .back : .front)
  @State private var takes = CameraTakes()
  @State private var thumbs: [UUID: UIImage] = [:]
  @AppStorage("camera.position") private var savedPosition = "front"
  @AppStorage("camera.countdown") private var countdownRaw = 0
  @AppStorage("camera.limit") private var limitSeconds = 600.0
  @AppStorage("camera.look") private var lookID = "none"
  static let prompterKey = "camera.prompter"
  @AppStorage(VidAgentCameraView.prompterKey) private var prompterOn = false
  /// Where the teleprompter's script is kept (`TeleprompterScriptStore`).
  nonisolated static let scriptKey = "camera.script"
  private var scriptStore: TeleprompterScriptStore { .shared }
  private var script: String { scriptStore.currentText }
  private var scriptBinding: Binding<String> {
    Binding(
      get: { scriptStore.currentText },
      set: { scriptStore.setText($0) }
    )
  }
  @AppStorage("camera.prompterSpeed") private var prompterSpeed = 30.0
  @AppStorage("camera.prompterSize") private var prompterSize = 20.0
  /// The teleprompter's size, dragged from its bottom-right corner and kept between sessions (width 0: as wide as fits).
  @AppStorage("camera.prompterHeight") private var prompterHeight = 130.0
  @AppStorage("camera.prompterWidth") private var prompterWidth = 0.0
  @State private var resizeFrom: CGSize?                 // the size when the corner drag began
  @State private var prompterRoom = CGSize(width: 360, height: 600)   // how much space the teleprompter can have
  @State private var previewStart: Date?                 // scrolling at the set speed while the speed slider moves
  @State private var previewEnds: Task<Void, Never>?
  @State private var scriptHeight: CGFloat = 0
  @State private var background: CameraBackground = .none
  @State private var ringLight = false
  @State private var savedBrightness: CGFloat?
  @State private var panel: Panel?
  @State private var sheet: Sheet?
  @State private var countStart: Date?
  @State private var countTask: Task<Void, Never>?
  @State private var recordStart: Date?
  @State private var pickingPhoto = false
  @State private var photoItem: PhotosPickerItem?
  @State private var pickingMusic = false
  @State private var music: AVAudioPlayer?
  @State private var musicURL: URL?
  @State private var musicName: String?
  @State private var confirmClose = false
  @State private var pinchFrom: Double?
  @State private var focusPoint: CGPoint?
  @State private var focusFadeTask: Task<Void, Never>?
  @State private var prompterPaused = false
  @State private var prompterAccumulated: CGFloat = 0
  @State private var prompterResumeDate: Date?
  @State private var reviewingTake: CameraTakes.Take?
  @Environment(\.scenePhase) private var scenePhase

  private enum Panel { case zoom, quality, prompterSettings }
  private enum Sheet: String, Identifiable { case timer, filters, script; var id: String { rawValue } }

  private var countdown: CameraCountdown { CameraCountdown(rawValue: countdownRaw) ?? .none }
  private var limit: RecordingLimit { RecordingLimit(seconds: limitSeconds) }
  private var look: CameraLook { CameraLook.all.first { $0.id == lookID } ?? .none }
  private var recording: Bool { engine.recording }
  private var counting: Bool { countStart != nil }
  private var busy: Bool { recording || counting || engine.finalizing }
  private var front: Bool { engine.position == .front }
  private var ink: Color { ringLight ? .black : .white }

  var body: some View {
    GeometryReader { geo in
      let strip: CGFloat = 64
      let availH = max(1, geo.size.height - strip)
      let ratio: CGFloat = (9.0 / 16.0)
      let w = min(geo.size.width, availH * ratio)
      let h = w / ratio
      VStack(spacing: 0) {
        stage.frame(width: w, height: h).clipped()
        takesStrip.frame(width: geo.size.width, height: strip)
        Spacer(minLength: 0)
      }
      .frame(maxWidth: .infinity)
      .onAppear { engine.setLandscapeOutput(false) }
    }
    .background((ringLight ? Color.white : Color.black).ignoresSafeArea())
    .preferredColorScheme(ringLight ? .light : .dark)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("vidagentCamera")
    .onAppear {
      UIApplication.shared.isIdleTimerDisabled = true
      engine.interrupted = { if engine.recording { stopRecording() } }
      engine.start()
      engine.setLook(look)
    }
    .onDisappear {
      UIApplication.shared.isIdleTimerDisabled = false
      countTask?.cancel()
      focusFadeTask?.cancel()
      music?.stop()
      if let musicURL { try? FileManager.default.removeItem(at: musicURL); self.musicURL = nil }
      setRingLight(false)
      engine.stop()
    }
    .onChange(of: scenePhase) { _, phase in
      if phase != .active {
        setRingLight(false)
        music?.pause()
        if engine.recording { stopRecording() }
        engine.deactivateAudioForBackground()
      } else {
        engine.resumeFromBackground()
      }
    }
    .sheet(item: $reviewingTake) { take in
      CameraTakeReviewSheet(take: take, delete: {
        reviewingTake = nil
        remove(take)
      }, close: {
        reviewingTake = nil
      })
    }
    .onChange(of: engine.elapsed) { _, e in if recording && limit.reached(e) { stopRecording() } }
    .onChange(of: engine.position) { _, p in
      savedPosition = p == .back ? "back" : "front"
      if p == .back { setRingLight(false) }
    }
    .onChange(of: lookID) { _, _ in engine.setLook(look) }
    .onChange(of: sheet) { _, s in engine.showLookThumbs(s == .filters) }
    .sheet(item: $sheet) { s in
      switch s {
      case .timer: timerSheet
      case .filters: filtersSheet
      case .script: scriptSheet
      }
    }
    .photosPicker(isPresented: $pickingPhoto, selection: $photoItem, matching: .images)
    .onChange(of: photoItem) { _, item in
      guard let item else { return }
      Task {
        if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
          background = .photo
          engine.setBackground(.photo, photo: img)
        }
        photoItem = nil
      }
    }
    .fileImporter(isPresented: $pickingMusic, allowedContentTypes: [.audio]) { r in
      if case .success(let url) = r { chooseMusic(url) }
    }
    .confirmationDialog(takes.count == 1 ? "Discard your take?" : "Discard \(takes.count) takes?", isPresented: $confirmClose, titleVisibility: .visible) {
      Button(takes.count == 1 ? "Discard take" : "Discard takes", role: .destructive) { discardAndClose() }
      Button("Keep recording", role: .cancel) {}
    }
  }

  // MARK: the stage (the 9:16 frame and everything over it)

  private var stage: some View {
    ZStack {
      switch engine.availability {
      case .noCamera: unavailable("video.slash", "No camera here", "This Mac has no camera to record with.")
          .clipShape(RoundedRectangle(cornerRadius: 18))
      case .denied: unavailable("video.slash", "VidAgent can't use the camera", "Turn on Camera in Settings › VidAgent.", settings: true)
          .clipShape(RoundedRectangle(cornerRadius: 18))
      case .starting, .ready:
        preview
        if let start = countStart {
          TimelineView(.periodic(from: start, by: 0.1)) { ctx in
            if let n = countdown.number(at: ctx.date.timeIntervalSince(start)) {
              Text("\(n)").font(.system(size: 110, weight: .bold, design: .rounded)).foregroundStyle(.white)
                .shadow(color: .black.opacity(0.35), radius: 8).contentTransition(.numericText(countsDown: true))
            }
          }
          .accessibilityIdentifier("vidagentCamera.countdown")
          .contentShape(Rectangle())
          .onTapGesture { cancelCountdown() }
        }
        if !counting { controls }
      }
    }
    .overlay(alignment: .top) {
      if !engine.stats.isEmpty {          // -cameraStats: under the top bar, out of the way of every control
        Text(engine.stats).font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundStyle(.white).multilineTextAlignment(.center)
          .padding(6).background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 8)).padding(.top, 58)
          .allowsHitTesting(false)
          .accessibilityIdentifier("vidagentCamera.stats")
      }
    }
  }

  private var preview: some View {
    GeometryReader { geo in
      let live = CameraPreview(layer: engine.display, cornerRadius: ringLight ? 0 : 18)
        .gesture(MagnifyGesture()
          .onChanged { v in
            let from = pinchFrom ?? engine.zoom
            pinchFrom = from
            let r = engine.zoomRange
            engine.setZoom(min(max(from * v.magnification, r.lowerBound), r.upperBound))
          }
          .onEnded { _ in pinchFrom = nil })
        .simultaneousGesture(SpatialTapGesture().onEnded { value in
          if panel != nil { panel = nil; return }
          let pt = value.location
          guard geo.size.width > 0, geo.size.height > 0 else { return }
          engine.focus(at: CGPoint(x: pt.x / geo.size.width, y: pt.y / geo.size.height))
          focusPoint = pt
          focusFadeTask?.cancel()
          focusFadeTask = Task {
            try? await Task.sleep(for: .seconds(1.2))
            if !Task.isCancelled { focusPoint = nil }
          }
        })
        .overlay {
          if let pt = focusPoint {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
              .strokeBorder(VA.gold, lineWidth: 1.5)
              .frame(width: 64, height: 64)
              .position(pt)
              .allowsHitTesting(false)
              .transition(.scale(scale: 1.25).combined(with: .opacity))
          }
        }
        .animation(.easeOut(duration: 0.16), value: focusPoint != nil)
      Group {
        if ringLight {
          // the ring light: the screen lights your face around an oval window
          live.mask { Ellipse().padding(.horizontal, 8).padding(.vertical, 40).blur(radius: 18) }
        } else { live }
      }
    }
  }

  private var controls: some View {
    VStack(spacing: 0) {
      topBar
      if engine.micDenied, !busy {
        Button {
          if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        } label: {
          HStack(spacing: 6) {
            Image(systemName: "mic.slash.fill").font(.caption.weight(.semibold))
            Text("Microphone off · Open Settings").font(.caption.weight(.semibold))
          }
          .foregroundStyle(.black)
          .padding(.horizontal, 12).padding(.vertical, 6)
          .background(VA.gold, in: Capsule())
        }
        .buttonStyle(.plain)
        .padding(.top, 4)
        .accessibilityIdentifier("vidagentCamera.micDenied")
      }
      if prompterOn {
        prompter.frame(maxWidth: .infinity, alignment: .leading)
          .padding(.leading, 12).padding(.trailing, busy ? 12 : 56).padding(.top, 4)
          .onGeometryChange(for: CGSize.self) { $0.size } action: { prompterRoom = CGSize(width: max(180, $0.width), height: max(180, $0.height > 40 ? $0.height : 320)) }
      }
      if panel == .prompterSettings && !busy { prompterSettings.padding(.horizontal, 16).padding(.top, 6) }
      Spacer(minLength: 0)
      if engine.zoomStops.count > 1 { zoomPill.padding(.bottom, 10) }
      bottomRow.padding(.bottom, 14)
    }
    .overlay(alignment: .trailing) { if !busy { rail.padding(.trailing, 10) } }
    .overlay(alignment: .bottomTrailing) { if panel == .quality && !busy { qualityPanel.padding(.trailing, 12).padding(.bottom, 92) } }
  }

  private var topBar: some View {
    ZStack {
      if recording {
        HStack(spacing: 6) {
          Circle().fill(.red).frame(width: 8, height: 8)
          Text(Self.clock(engine.elapsed)).font(.system(size: 14, weight: .semibold).monospacedDigit())
          if limit.seconds < RecordingLimit.range.upperBound { Text("/ \(Self.clock(limit.seconds))").font(.system(size: 14).monospacedDigit()).opacity(0.7) }
        }
        .foregroundStyle(.white).padding(.horizontal, 12).padding(.vertical, 6).background(.black.opacity(0.55), in: Capsule())
        .accessibilityIdentifier("vidagentCamera.elapsed")
      } else {
        if background != .none {
          backgroundMenu {
            Text("Change background").font(.system(size: 13, weight: .semibold)).foregroundStyle(.black)
              .padding(.horizontal, 14).padding(.vertical, 8).background(.white, in: Capsule())
          }
        }
        HStack {
          Button { close() } label: { icon("xmark", size: 18) }
            .accessibilityLabel("Close").accessibilityIdentifier("vidagentCamera.close")
          Spacer()
        }
      }
    }
    .frame(height: 44).padding(.horizontal, 12).padding(.top, 8)
  }

  private var rail: some View {
    HStack(alignment: .center, spacing: 10) {
      if panel == .zoom {
        VStack(spacing: 4) {
          ForEach(engine.zoomStops.reversed(), id: \.self) { z in
            Button { engine.setZoom(z); panel = nil } label: {
              Text(CameraZoom.label(z)).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(abs(engine.zoom - z) < 0.05 ? .black : .white)
                .frame(width: 46, height: 30)
                .background(abs(engine.zoom - z) < 0.05 ? Color.white : .clear, in: RoundedRectangle(cornerRadius: 8))
            }
          }
        }
        .padding(5).background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
      }
      VStack(spacing: 18) {
        Menu {
          Button("Choose a track…", systemImage: "music.note") { pickingMusic = true }
          if musicName != nil {
            Button("No music", systemImage: "xmark") {
              music?.stop(); music = nil; musicName = nil
              if let musicURL { try? FileManager.default.removeItem(at: musicURL); self.musicURL = nil }
            }
          }
        } label: { icon("music.note", on: musicName != nil) }
        .accessibilityLabel(musicName.map { "Music: \($0)" } ?? "Music")
        backgroundMenu { icon("person.crop.rectangle", on: background != .none) }
          .accessibilityLabel("Background")
        Button { sheet = .timer } label: { icon("timer", on: countdown != .none || limit.seconds < RecordingLimit.range.upperBound) }
          .accessibilityLabel("Timer")
        Button { panel = panel == .zoom ? nil : .zoom } label: {
          Text(CameraZoom.label(engine.zoom)).font(.system(size: 14, weight: .bold)).foregroundStyle(ink).frame(width: 34, height: 30)
        }
        .accessibilityLabel("Zoom")
        Button { engine.setStabilization(!engine.stabilization) } label: { icon("video.badge.waveform", on: engine.stabilization) }
          .accessibilityLabel(engine.stabilization ? "Stabilization on" : "Stabilization off")
          .accessibilityIdentifier("vidagentCamera.stabilization")
        Button { prompterOn.toggle(); if !prompterOn, panel == .prompterSettings { panel = nil } } label: { icon("text.alignleft", on: prompterOn) }
          .accessibilityLabel("Teleprompter")
        Button { sheet = .filters } label: { icon("camera.filters", on: look != .none) }
          .accessibilityLabel("Filters")
      }
    }
  }

  private var zoomPill: some View {
    let stops = engine.zoomStops
    let current = stops.last { $0 <= engine.zoom + 0.05 } ?? stops.first   // the stop the zoom is at (or past)
    return HStack(spacing: 2) {
      ForEach(stops, id: \.self) { z in
        let on = z == current
        Button { engine.setZoom(z) } label: {
          Text(CameraZoom.label(on ? engine.zoom : z)).font(.system(size: on ? 12 : 11, weight: .bold))
            .foregroundStyle(on ? .black : .white).frame(width: on ? 34 : 28, height: on ? 34 : 28)
            .background(on ? Color.white : .clear, in: Circle())
        }
        .accessibilityLabel("Zoom \(CameraZoom.label(z))")
      }
    }
    .padding(3).background(.black.opacity(0.4), in: Capsule())
  }

  private var bottomRow: some View {
    HStack(spacing: 0) {
      Group {
        Button { engine.setTorch(!engine.torch) } label: { icon(engine.torch ? "bolt.fill" : "bolt.slash", on: engine.torch) }
          .disabled(!engine.hasTorch || front).opacity(engine.hasTorch && !front ? 1 : 0.35)
          .accessibilityLabel("Flash")
        Button { setRingLight(!ringLight) } label: { icon("light.max", on: ringLight) }
          .disabled(!front).opacity(front ? 1 : 0.35)
          .accessibilityLabel("Ring light")
      }
      .opacity(busy ? 0 : 1).frame(maxWidth: .infinity)
      recordButton
      Group {
        Button { panel = nil; engine.flip() } label: { icon("arrow.triangle.2.circlepath", size: 20) }
          .accessibilityLabel("Flip camera")
        Button { panel = panel == .quality ? nil : .quality } label: {
          Text(engine.quality.label).font(.system(size: 11, weight: .heavy)).multilineTextAlignment(.center).lineSpacing(-2)
            .foregroundStyle(ink).frame(width: 34, height: 34)
        }
        .accessibilityLabel("Quality \(engine.quality.resolution.rawValue), \(engine.quality.fps) frames a second\(engine.quality.hdr ? ", HDR" : "")")
      }
      .opacity(busy ? 0 : 1).disabled(busy).frame(maxWidth: .infinity)
    }
    .padding(.horizontal, 8)
  }

  private var recordButton: some View {
    Button { recordTapped() } label: {
      ZStack {
        Circle().fill(.white).frame(width: 80, height: 80)
        if recording { RoundedRectangle(cornerRadius: 8).fill(Color(red: 0.78, green: 0.05, blue: 0.27)).frame(width: 30, height: 30) }
        else { Circle().fill(Color(red: 0.78, green: 0.05, blue: 0.27)).frame(width: 66, height: 66) }
      }
      .shadow(color: .black.opacity(0.2), radius: 6)
    }
    .disabled(engine.availability != .ready)
    .accessibilityLabel(recording ? "Stop recording" : "Record")
    .accessibilityIdentifier("vidagentCamera.record")
  }

  private var qualityPanel: some View {
    let o = engine.options, q = engine.quality
    let resolutions = o.resolutions, rates = o.frameRates(q.resolution)
    return VStack(alignment: .leading, spacing: 8) {
      Text("Resolution").font(.caption).foregroundStyle(.white.opacity(0.7))
      segments(CameraResolution.allCases.map { ($0.rawValue, $0 == q.resolution, resolutions.contains($0)) }) { i in
        var n = q; n.resolution = CameraResolution.allCases[i]; choose(n, keeping: .resolution)
      }
      Text("Frame rate").font(.caption).foregroundStyle(.white.opacity(0.7))
      segments(CameraQualityOptions.frameRates.map { ("\($0)", $0 == q.fps, rates.contains($0)) }) { i in
        var n = q; n.fps = CameraQualityOptions.frameRates[i]; choose(n, keeping: .fps)
      }
      Text("Color").font(.caption).foregroundStyle(.white.opacity(0.7))
      segments([("SDR", !q.hdr, true), ("HDR", q.hdr, o.hdr(q.resolution))]) { i in var n = q; n.hdr = i == 1; choose(n, keeping: .hdr) }
    }
    .padding(12).frame(width: 190).background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 16))
    .environment(\.colorScheme, .dark)
  }

  private func choose(_ q: CameraQuality, keeping: CameraQualityOptions.Choice) {
    if let f = engine.options.fitted(q, keeping: keeping), f != engine.quality { engine.setQuality(f) }
  }

  /// (title, chosen, possible): what this camera can't do stays visible, greyed out.
  private func segments(_ items: [(String, Bool, Bool)], pick: @escaping (Int) -> Void) -> some View {
    HStack(spacing: 4) {
      ForEach(Array(items.enumerated()), id: \.offset) { i, item in
        Button { pick(i) } label: {
          Text(item.0).font(.system(size: 13, weight: .semibold)).foregroundStyle(item.1 ? .black : .white)
            .frame(maxWidth: .infinity).frame(height: 28).background(item.1 ? Color.white : .clear, in: RoundedRectangle(cornerRadius: 7))
        }
        .disabled(!item.2).opacity(item.2 ? 1 : 0.35)
      }
    }
    .padding(3).background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
  }

  private func backgroundMenu<L: View>(@ViewBuilder label: () -> L) -> some View {
    Menu {
      Picker("Background", selection: Binding(get: { background }, set: { b in
        if b == .photo { pickingPhoto = true } else { background = b; engine.setBackground(b) }
      })) {
        Text("None").tag(CameraBackground.none)
        Label("Green screen", systemImage: "rectangle.fill").tag(CameraBackground.green)
        Label("Blur", systemImage: "drop").tag(CameraBackground.blur)
        Label("Photo…", systemImage: "photo").tag(CameraBackground.photo)
      }
      if background == .photo { Button("Another photo…", systemImage: "photo.on.rectangle") { pickingPhoto = true } }
    } label: { label() }
  }

  // MARK: teleprompter

  private var prompter: some View {
    VStack(alignment: .leading, spacing: 0) {
      ZStack(alignment: .topLeading) {
        // Eye-line gold reading guide band
        RoundedRectangle(cornerRadius: 6, style: .continuous)
          .fill(VA.gold.opacity(0.16))
          .overlay(alignment: .leading) {
            Capsule().fill(VA.gold).frame(width: 3)
          }
          .frame(height: max(28, prompterSize * 1.45))
          .padding(.horizontal, 8)
          .padding(.top, 12)
          .allowsHitTesting(false)
        GeometryReader { box in
          TimelineView(.animation(minimumInterval: 1 / 30, paused: (recordStart == nil || prompterPaused) && previewStart == nil)) { ctx in
            Text(script.isEmpty ? "Add your script here…" : script)
              .font(.system(size: prompterSize, weight: .semibold))
              .foregroundStyle(script.isEmpty ? .white.opacity(0.5) : .white)
              .frame(width: box.size.width, alignment: .leading)
              .fixedSize(horizontal: false, vertical: true)
              .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { scriptHeight = $0 }
              .offset(y: -scrolled(at: ctx.date, box: box.size.height))
          }
          .frame(width: box.size.width, height: box.size.height, alignment: .topLeading)
          .clipped()
        }
        .padding(.top, 14).padding(.horizontal, 14).padding(.trailing, busy ? 0 : 22)
      }
      .contentShape(Rectangle())
      .onTapGesture {
        if recording {
          togglePrompterPause()
        } else if !busy {
          sheet = .script
        }
      }
      .accessibilityElement().accessibilityLabel(script.isEmpty ? "Add your script" : "Script: \(script)").accessibilityAddTraits(.isButton)
      .accessibilityIdentifier("vidagentCamera.script")
      HStack(spacing: 8) {
        // Live mic VU dot & mini level bar
        HStack(spacing: 4) {
          Circle()
            .fill(engine.micDenied ? Color.red : (engine.audioLevel > 0.08 ? Color.green : Color.green.opacity(0.45)))
            .frame(width: 7, height: 7)
          if !engine.micDenied {
            Capsule()
              .fill(Color.green.opacity(0.85))
              .frame(width: max(4, CGFloat(engine.audioLevel) * 28), height: 4)
              .animation(.easeOut(duration: 0.08), value: engine.audioLevel)
          }
        }
        .padding(.leading, 8)
        if recording {
          Text(prompterPaused ? "Paused · Click to resume" : "Click to pause")
            .font(.caption2.weight(.medium)).foregroundStyle(.white.opacity(0.75))
          Spacer()
        } else if !busy {
          Button { panel = panel == .prompterSettings ? nil : .prompterSettings } label: {
            Image(systemName: "slider.horizontal.3").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).frame(width: 32, height: 28)
          }
          .accessibilityLabel("Teleprompter settings")
          Spacer()
          // drag the corner: bigger or smaller, both ways
          Image(systemName: "arrow.down.right.and.arrow.up.left").font(.system(size: 13, weight: .bold)).foregroundStyle(.white.opacity(0.85))
            .rotationEffect(.degrees(90))
            .frame(width: 44, height: 40).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
              .onChanged { v in
                let from = resizeFrom ?? CGSize(width: prompterWidth > 0 ? prompterWidth : prompterRoom.width, height: prompterHeight)
                if resizeFrom == nil { resizeFrom = from }
                prompterHeight = min(max(90, from.height + v.translation.height), prompterRoom.height)
                let w = min(max(180, from.width + v.translation.width), prompterRoom.width)
                prompterWidth = w >= prompterRoom.width - 4 ? 0 : w
              }
              .onEnded { _ in resizeFrom = nil })
            .accessibilityLabel("Resize teleprompter").accessibilityHint("Drag to make it bigger or smaller")
            .accessibilityIdentifier("vidagentCamera.prompterResize")
        } else {
          Spacer()
        }
      }
      .padding(.horizontal, 6).padding(.bottom, 4)
    }
    .frame(width: prompterWidth > 0 ? min(prompterWidth, prompterRoom.width) : nil, height: min(prompterHeight, prompterRoom.height))
    .background(Color(white: 0.1).opacity(0.85), in: RoundedRectangle(cornerRadius: 14))
    .overlay(alignment: .topTrailing) {
      if !busy {
        Button { prompterOn = false; if panel == .prompterSettings { panel = nil } } label: {
          Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(.white).frame(width: 34, height: 34)
        }
        .accessibilityLabel("Close teleprompter")
      }
    }
  }

  private func togglePrompterPause() {
    let now = Date()
    if prompterPaused {
      prompterResumeDate = now
      prompterPaused = false
    } else {
      if let since = prompterResumeDate ?? recordStart {
        prompterAccumulated += CGFloat(now.timeIntervalSince(since)) * prompterSpeed
      }
      prompterResumeDate = nil
      prompterPaused = true
    }
  }

  /// How far the script has scrolled: while recording, at the set speed from the take's start (clamped to script length);
  /// while the speed slider moves, the same speed as a preview, round again when the script runs out.
  private func scrolled(at now: Date, box: CGFloat) -> CGFloat {
    let maxRun = max(0, scriptHeight - box * 0.35)
    if let recordStart {
      let liveDelta: CGFloat = prompterPaused ? 0 : CGFloat(now.timeIntervalSince(prompterResumeDate ?? recordStart)) * prompterSpeed
      return min(maxRun, prompterAccumulated + liveDelta)
    }
    guard let previewStart else { return 0 }
    let d = CGFloat(now.timeIntervalSince(previewStart)) * prompterSpeed, run = max(1, scriptHeight - box * 0.3)
    return d.truncatingRemainder(dividingBy: run)
  }
  /// The speed slider moved: the preview carries on from where it is, at the new speed.
  private func speedChanged(from old: Double) {
    guard let start = previewStart, old > 0 else { return }
    previewStart = Date().addingTimeInterval(-Date().timeIntervalSince(start) * old / prompterSpeed)
  }

  /// The speed in words: slow to very fast, with its number (points a second).
  static func speedName(_ v: Double) -> String {
    let word = v < 20 ? "Slow" : v < 40 ? "Relaxed" : v < 65 ? "Normal" : v < 90 ? "Fast" : "Very fast"
    return "\(word) · \(Int(v.rounded()))"
  }

  private var prompterSettings: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Text("Teleprompter speed").font(.caption).foregroundStyle(.white.opacity(0.75))
        Spacer()
        Text(Self.speedName(prompterSpeed)).font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.75))
      }
      Slider(value: $prompterSpeed, in: 8...120) { editing in
        previewEnds?.cancel()
        if editing { if previewStart == nil { previewStart = Date() } }
        else {   // a moment more at that speed, then back to the top
          previewEnds = Task { try? await Task.sleep(for: .seconds(1.5)); if !Task.isCancelled { previewStart = nil } }
        }
      }
      .onChange(of: prompterSpeed) { old, _ in speedChanged(from: old) }
      .accessibilityIdentifier("vidagentCamera.prompterSpeed")
      Text("Text size").font(.caption).foregroundStyle(.white.opacity(0.75))
      Slider(value: $prompterSize, in: 14...40)
    }
    .tint(.white).padding(12).frame(maxWidth: 240)
    .background(Color(white: 0.15).opacity(0.9), in: RoundedRectangle(cornerRadius: 14))
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var scriptSheet: some View {
    ScriptEditor(script: scriptBinding, hint: "Add your script here…", ids: "vidagentCamera.scriptEditor") {
      sheet = nil
    }
    .presentationDetents([.large])
  }

  // MARK: sheets

  private var timerSheet: some View {
    VStack(alignment: .leading, spacing: 18) {
      ZStack {
        Text("Set recording limit").font(.headline)
        HStack { Spacer(); Button { sheet = nil } label: { Image(systemName: "checkmark").font(.headline) }.accessibilityLabel("Done") }
      }
      VStack(alignment: .leading, spacing: 4) {
        HStack {
          Text("\(Int(RecordingLimit.range.lowerBound))s").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
          Spacer()
          Text(limit.seconds >= RecordingLimit.range.upperBound ? "10 min" : Self.clock(limit.seconds)).font(.caption.weight(.semibold).monospacedDigit())
        }
        Slider(value: Binding(get: { limitSeconds }, set: { limitSeconds = RecordingLimit.clamp($0) }), in: RecordingLimit.range, step: 1)
          .accessibilityLabel("Recording limit")
      }
      Text("Countdown").font(.subheadline).foregroundStyle(.secondary)
      Picker("Countdown", selection: $countdownRaw) {
        ForEach(CameraCountdown.allCases) { Text($0.title).tag($0.rawValue) }
      }
      .pickerStyle(.segmented)
    }
    .padding(20)
    .presentationDetents([.height(250)])
    .presentationBackground(.regularMaterial)
  }

  private var filtersSheet: some View {
    VStack(spacing: 12) {
      ZStack {
        Text("Filters").font(.headline)
        HStack { Spacer(); Button { sheet = nil } label: { Image(systemName: "checkmark").font(.headline) }.accessibilityLabel("Done") }
      }
      .padding(.horizontal, 20).padding(.top, 18)
      ScrollView {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 14) {
          ForEach(CameraLook.all) { l in
            Button { lookID = l.id } label: {
              VStack(spacing: 6) {
                ZStack {
                  if l == .none {
                    RoundedRectangle(cornerRadius: 12).fill(Color(white: 0.15))
                    Image(systemName: "nosign").font(.title2).foregroundStyle(.secondary)
                  } else if let cg = engine.lookThumbs[l.id] {
                    Image(decorative: cg, scale: 1).resizable().scaledToFill()
                  } else { RoundedRectangle(cornerRadius: 12).fill(Color(white: 0.2)) }
                }
                .aspectRatio(3.0 / 4, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(l.id == lookID ? Color.white : .clear, lineWidth: 2.5) }
                Text(l.name).font(.caption).foregroundStyle(.primary).lineLimit(1)
              }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(l.name)
            .accessibilityAddTraits(l.id == lookID ? .isSelected : [])
          }
        }
        .padding(.horizontal, 16).padding(.bottom, 20)
      }
    }
    .presentationDetents([.fraction(0.55), .large])
    .presentationBackground(.regularMaterial)
    .environment(\.colorScheme, .dark)
  }

  // MARK: takes

  private var takesStrip: some View {
    HStack(spacing: 10) {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 10) {
          ForEach(takes.all) { t in
            ZStack(alignment: .topTrailing) {
              Button {
                guard !busy else { return }
                reviewingTake = t
              } label: {
                Group {
                  if let img = thumbs[t.id] { Image(uiImage: img).resizable().scaledToFill() } else { Color(white: 0.2) }
                }
                .frame(width: 34, height: 48).clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(alignment: .bottom) {
                  Text(Self.clock(t.duration)).font(.system(size: 8, weight: .bold).monospacedDigit()).foregroundStyle(.white)
                    .padding(.horizontal, 2).background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 3))
                    .padding(.bottom, 2)
                }
              }
              .buttonStyle(.plain)
              .padding(.top, 6).padding(.trailing, 6)
              .accessibilityLabel("Review take")
              Button { remove(t) } label: {
                Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.black).frame(width: 16, height: 16)
                  .background(.white, in: Circle())
              }
              .accessibilityLabel("Delete take")
            }
            .task { thumbs[t.id] = await MediaThumb.image(t.url, maxSide: 160, at: 0.2) }
          }
        }
        .padding(.leading, 14)
      }
      if !takes.isEmpty || engine.finalizing {
        Button { finish() } label: {
          Group {
            if engine.finalizing {
              ProgressView().controlSize(.small).tint(.black)
            } else {
              Image(systemName: "chevron.right").font(.system(size: 15, weight: .bold)).foregroundStyle(.black)
            }
          }
          .frame(width: 36, height: 36)
          .background(.white, in: Circle())
        }
        .disabled(busy || takes.isEmpty).opacity((busy || takes.isEmpty) ? 0.4 : 1)
        .accessibilityLabel(takes.count == 1 ? "Add take to media" : "Add \(takes.count) takes to media")
        .accessibilityIdentifier("vidagentCamera.done")
        .padding(.trailing, 14)
      }
    }
    .opacity((takes.isEmpty && !engine.finalizing) ? 0 : 1)
    .background(ringLight ? Color.white : Color(white: 0.06))
  }

  // MARK: actions

  private func recordTapped() {
    panel = nil
    if recording { stopRecording(); return }
    if counting { cancelCountdown(); return }
    guard countdown != .none else { beginRecording(); return }
    countStart = Date()
    countTask = Task {
      try? await Task.sleep(for: .seconds(countdown.rawValue))
      guard !Task.isCancelled else { return }
      countStart = nil
      beginRecording()
    }
  }

  private func cancelCountdown() {
    countTask?.cancel(); countTask = nil; countStart = nil
  }

  private func beginRecording() {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("camera-take-\(UUID().uuidString).mov")
    engine.startRecording(to: url)
    music?.currentTime = 0
    music?.play()
    prompterPaused = false
    prompterAccumulated = 0
    prompterResumeDate = nil
    recordStart = Date()
  }

  private func stopRecording() {
    music?.pause()
    recordStart = nil
    prompterPaused = false
    prompterAccumulated = 0
    prompterResumeDate = nil
    engine.stopRecording { url, duration in
      if let url { takes.add(url, duration: duration) }
    }
  }

  private func remove(_ t: CameraTakes.Take) {
    if let url = takes.remove(t.id) { try? FileManager.default.removeItem(at: url) }
    thumbs[t.id] = nil
  }

  private func finish() { done(takes.urls) }

  private func close() {
    if takes.isEmpty { done([]) } else { confirmClose = true }
  }

  private func discardAndClose() {
    for u in takes.urls { try? FileManager.default.removeItem(at: u) }
    done([])
  }

  private func chooseMusic(_ url: URL) {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    let copy = FileManager.default.temporaryDirectory.appendingPathComponent("camera-music-\(UUID().uuidString).\(url.pathExtension)")
    guard (try? FileManager.default.copyItem(at: url, to: copy)) != nil, let player = try? AVAudioPlayer(contentsOf: copy) else {
      try? FileManager.default.removeItem(at: copy)
      return
    }
    player.prepareToPlay()
    music?.stop()
    if let old = musicURL { try? FileManager.default.removeItem(at: old) }
    musicURL = copy
    music = player
    musicName = url.deletingPathExtension().lastPathComponent
  }

  /// The ring light also turns the screen all the way up, and back down after.
  private func setRingLight(_ on: Bool) {
    guard on != ringLight else { return }
    ringLight = on
    guard let screen = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.screen }).first else { return }
    if on { savedBrightness = screen.brightness; screen.brightness = 1 }
    else if let b = savedBrightness { screen.brightness = b; savedBrightness = nil }
  }

  // MARK: bits

  private func icon(_ name: String, size: CGFloat = 19, on: Bool = false) -> some View {
    Image(systemName: name).font(.system(size: size, weight: .semibold))
      .foregroundStyle(on ? Color(red: 1, green: 0.77, blue: 0) : ink)
      .shadow(color: .black.opacity(ringLight ? 0 : 0.35), radius: 3)
      .frame(width: 34, height: 34).contentShape(Rectangle())
  }

  private func unavailable(_ symbol: String, _ title: String, _ detail: String, settings: Bool = false) -> some View {
    ZStack(alignment: .topLeading) {
      Color(white: 0.08)
      VStack(spacing: 12) {
        Image(systemName: symbol).font(.system(size: 40)).foregroundStyle(.white.opacity(0.6))
        Text(title).font(.title3.weight(.semibold)).foregroundStyle(.white)
        Text(detail).font(.subheadline).foregroundStyle(.white.opacity(0.6)).multilineTextAlignment(.center)
        if settings, let url = URL(string: UIApplication.openSettingsURLString) {
          Button("Open Settings") { UIApplication.shared.open(url) }.buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black).padding(.top, 6)
        }
      }
      .padding(30).frame(maxWidth: .infinity, maxHeight: .infinity)
      .accessibilityElement(children: .combine)
      .accessibilityIdentifier("vidagentCamera.unavailable")
      Button { done([]) } label: { icon("xmark", size: 18) }
        .accessibilityLabel("Close").accessibilityIdentifier("vidagentCamera.close")
        .padding(.horizontal, 12).padding(.top, 13)
    }
  }

  static func clock(_ s: Double) -> String { String(format: "%02d:%02d", Int(s) / 60, Int(s) % 60) }
}

/// The engine's display layer as a view.
private struct CameraPreview: UIViewRepresentable {
  let layer: AVSampleBufferDisplayLayer
  var cornerRadius: CGFloat = 0
  func makeUIView(context: Context) -> LayerView { LayerView(layer) }
  func updateUIView(_ v: LayerView, context: Context) {
    v.layer.cornerRadius = cornerRadius
    v.layer.masksToBounds = true
  }

  final class LayerView: UIView {
    let display: AVSampleBufferDisplayLayer
    init(_ l: AVSampleBufferDisplayLayer) {
      display = l
      super.init(frame: .zero)
      backgroundColor = .black
      layer.addSublayer(l)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() {
      super.layoutSubviews()
      CATransaction.begin(); CATransaction.setDisableActions(true)
      display.frame = bounds
      CATransaction.commit()
    }
  }
}

/// Tap-to-review take preview sheet from the camera's multi-take strip.
private struct CameraTakeReviewSheet: View {
  let take: CameraTakes.Take
  let delete: () -> Void
  let close: () -> Void
  @State private var player: AVPlayer?

  var body: some View {
    NavigationStack {
      ZStack {
        Color.black.ignoresSafeArea()
        if let player {
          VideoPlayer(player: player)
            .ignoresSafeArea(edges: .bottom)
        }
      }
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Delete", role: .destructive, action: delete)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("Done", action: close)
        }
      }
      .navigationTitle("Take Preview")
      .navigationBarTitleDisplayMode(.inline)
    }
    .preferredColorScheme(.dark)
    .onAppear {
      let p = AVPlayer(url: take.url)
      player = p
      p.play()
    }
    .onDisappear {
      player?.pause()
      player = nil
    }
  }
}
